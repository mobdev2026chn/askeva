import 'package:flutter/foundation.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import 'api_config.dart';

/// Real-time WebSocket connection to the active environment's Socket.io server ([ApiConfig.socketUrl]).
/// Dispatches incoming WhatsApp messages instantly to active screens without waiting for polling.
class SocketService {
  static final SocketService _instance = SocketService._internal();
  factory SocketService() => _instance;
  SocketService._internal();

  io.Socket? _socket;
  String? _currentRoomId;
  final Set<void Function(dynamic)> _handlers = {};

  io.Socket? get socket => _socket;
  bool get connected => _socket?.connected ?? false;

  void init(String? roomId) {
    if (roomId == null || roomId.isEmpty) {
      if (kDebugMode) debugPrint('[SocketService] No roomId provided, cannot connect.');
      return;
    }
    _currentRoomId = roomId;

    if (_socket != null && _socket!.connected) {
      _joinRoom(roomId);
      return;
    }

    if (_socket != null) {
      _socket!.disconnect();
      _socket = null;
    }

    final url = ApiConfig.socketUrl;
    if (kDebugMode) debugPrint('[SocketService] Connecting to $url for room: $roomId');

    _socket = io.io(
      url,
      io.OptionBuilder()
          .setPath('/socket.io/')
          .setTransports(['websocket', 'polling'])
          .enableReconnection()
          .setReconnectionDelay(1000)
          .setReconnectionAttempts(10)
          .disableAutoConnect()
          .build(),
    );

    _socket!.onConnect((_) {
      if (kDebugMode) debugPrint('[SocketService] Connected to $url');
      if (_currentRoomId != null) {
        _joinRoom(_currentRoomId!);
      }
    });

    _socket!.onDisconnect((_) {
      if (kDebugMode) debugPrint('[SocketService] Disconnected');
    });

    _socket!.onConnectError((err) {
      // No cross-environment fallback: rooms belong to the active backend, so
      // retry the same host via the reconnection policy above.
      if (kDebugMode) debugPrint('[SocketService] Connection error on $url: $err');
    });

    _socket!.on('message', (data) {
      if (kDebugMode) debugPrint('[SocketService] Real-time message received: $data');
      for (final handler in _handlers.toList()) {
        try {
          handler(data);
        } catch (e) {
          if (kDebugMode) debugPrint('[SocketService] Handler callback error: $e');
        }
      }
    });

    _socket!.connect();
  }

  void _joinRoom(String roomId) {
    if (_socket != null && _socket!.connected) {
      if (kDebugMode) debugPrint('[SocketService] Joining room: $roomId');
      _socket!.emit('joinRoom', {'roomId': roomId});
    }
  }

  void leaveRoom(String roomId) {
    if (_socket != null && _socket!.connected) {
      if (kDebugMode) debugPrint('[SocketService] Leaving room: $roomId');
      _socket!.emit('leaveRoom', {'roomId': roomId});
    }
  }

  void onMessage(void Function(dynamic) handler) {
    _handlers.add(handler);
  }

  void offMessage(void Function(dynamic) handler) {
    _handlers.remove(handler);
  }

  void disconnect() {
    _handlers.clear();
    _socket?.disconnect();
    _socket = null;
  }
}
