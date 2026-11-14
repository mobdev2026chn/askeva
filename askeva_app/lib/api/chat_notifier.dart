import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'dto.dart';
import 'local_notification_service.dart';
import 'session.dart';
import 'socket_service.dart';

/// Phone notifications for incoming WhatsApp chat messages, app-wide.
///
/// The web plays its chime on the socket `message` event for every message
/// not sent by the system; here that same event raises a notification — for
/// customer messages only, never for a muted chat, and not for the
/// conversation that is open on screen (it handles its own alerts).
class ChatNotifier {
  ChatNotifier._();

  /// Number of the conversation currently open, set by ConversationScreen.
  static String? openConversation;

  static Session? _session;
  static String? _room;
  static final List<String> _seen = [];

  /// Last notified message text per contact, shared with the background
  /// check so it doesn't alert the same message twice.
  static const lastNotifiedKey = 'chat_last_notified';

  /// Follows the session: listens on its socket room while signed in, stops
  /// on logout.
  static void start(Session session) {
    if (!identical(_session, session)) {
      _session?.removeListener(_sync);
      _session = session;
      session.addListener(_sync);
    }
    _sync();
  }

  static void _sync() {
    final s = _session;
    if (s == null) return;
    final room = s.roomId;
    if (s.isAuthenticated && room != null && room.isNotEmpty) {
      if (_room != room) {
        if (_room != null) SocketService().leaveRoom(_room!);
        SocketService().init(room);
        _room = room;
      }
      SocketService().onMessage(_onMessage);
    } else if (_room != null) {
      SocketService().offMessage(_onMessage);
      SocketService().leaveRoom(_room!);
      _room = null;
    }
  }

  static String _last10(String n) {
    final d = n.replaceAll(RegExp(r'\D'), '');
    return d.length > 10 ? d.substring(d.length - 10) : d;
  }

  static bool sameNumber(String a, String b) {
    final x = _last10(a);
    return x.isNotEmpty && x == _last10(b);
  }

  /// One notification per contact, so new messages replace the previous one
  /// and opening the chat can clear it.
  static int notificationId(String number) => _last10(number).hashCode.abs() % 2147483647;

  /// Whether the chat's Mute option is on (`muted_numbers`).
  static Future<bool> isMuted(String number) async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getStringList('muted_numbers') ?? const []).any((m) => sameNumber(m, number));
  }

  static String preview(MessageDto msg) {
    if (msg.text.trim().isNotEmpty) return msg.text.trim();
    return switch (msg.type.toLowerCase()) {
      'image' => '📷 Photo',
      'video' => '🎥 Video',
      'audio' || 'voice' => '🎤 Audio',
      'document' || 'file' => '📄 Document',
      'location' => '📍 Location',
      'sticker' => 'Sticker',
      _ => 'New message',
    };
  }

  /// Notification payload that opens [number]'s chat when tapped.
  static String chatPayload(String number, String name) => jsonEncode({'chat': number, 'name': name});

  /// The chat a tapped notification's payload points to, if any.
  static ({String number, String name})? chatFromPayload(String? payload) {
    if (payload == null) return null;
    try {
      final m = jsonDecode(payload);
      final number = m is Map ? '${m['chat'] ?? ''}' : '';
      if (number.isEmpty) return null;
      final name = '${m['name'] ?? ''}'.trim();
      return (number: number, name: name.isEmpty ? number : name);
    } catch (_) {
      return null;
    }
  }

  static Future<void> rememberNotified(String number, String text) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(lastNotifiedKey);
    final map = raw == null ? <String, dynamic>{} : (jsonDecode(raw) as Map).cast<String, dynamic>();
    map[_last10(number)] = text;
    await prefs.setString(lastNotifiedKey, jsonEncode(map));
  }

  static Future<void> _onMessage(dynamic payload) async {
    try {
      if (payload is! Map) return;
      final data = payload['messageData'] is Map
          ? (payload['messageData'] as Map).cast<String, dynamic>()
          : payload.cast<String, dynamic>();
      // Customer messages carry fromNumber; agent / bot / system replies are outgoing.
      final number = (payload['fromNumber'] ?? data['fromNumber'] ?? '').toString();
      final msg = MessageDto.fromJson(data);
      if (msg.outgoing || _last10(number).isEmpty) return;

      final key = (data['_id'] ?? data['id'] ?? data['messageId'] ?? data['wamid'] ?? '$number|${msg.text}|${data['timestamp']}').toString();
      if (_seen.contains(key)) return;
      _seen.add(key);
      if (_seen.length > 200) _seen.removeAt(0);

      final open = openConversation;
      if (open != null && sameNumber(open, number)) return;
      if (await isMuted(number)) return;

      final name = (payload['userName'] ?? payload['profileName'] ?? data['profileName'] ?? data['userName'] ?? data['contactName'] ?? '')
          .toString()
          .trim();
      final body = preview(msg);
      await LocalNotificationService.showNotification(
        id: notificationId(number),
        title: name.isNotEmpty ? name : number,
        body: body,
        email: _session?.email,
        payload: chatPayload(number, name),
      );
      await rememberNotified(number, body);
    } catch (_) {}
  }
}
