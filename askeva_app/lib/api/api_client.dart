import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

import '../main.dart';
import '../screens/login_screen.dart';
import '../widgets/dashboard_sheets.dart' show appToast;
import '../widgets/password_dialogs.dart';
import 'api_config.dart';
import 'session.dart';

/// Generates the `X-UUID` / `X-Timestamp` / `X-API-Key` headers the backend
/// requires on `POST /v1/users/login` (and only that endpoint — other public
/// endpoints like OTP/reset-password don't need it). Reverse-engineered from
/// the web app's bundle: a per-request UUID v4 + millisecond timestamp,
/// HMAC-SHA256-signed (hex) with a fixed shared secret, matching exactly
/// what my.askeva.io's own client sends.
class LoginAuthHeaders {
  LoginAuthHeaders._();

  static const String _sharedSecret = 'bb019d319d8b7bf8c3e31bd12f4b598c289516cd1486355ab67076cabcffe4c7';

  static String _randomUuidV4() {
    final rand = Random.secure();
    final bytes = List<int>.generate(16, (_) => rand.nextInt(256));
    bytes[6] = (bytes[6] & 0x0F) | 0x40; // version 4
    bytes[8] = (bytes[8] & 0x3F) | 0x80; // variant 10
    String hex(int start, int end) => bytes.sublist(start, end).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex(0, 4)}-${hex(4, 6)}-${hex(6, 8)}-${hex(8, 10)}-${hex(10, 16)}';
  }

  static Future<Map<String, String>> generate() async {
    final uuid = _randomUuidV4();
    final timestamp = DateTime.now().millisecondsSinceEpoch.toString();
    final message = '$uuid|$timestamp';
    // The web client HMAC-signs using the secret's raw UTF-8 text bytes
    // (not the hex-decoded bytes) as the key — must match exactly.
    final hmac = Hmac(sha256, utf8.encode(_sharedSecret));
    final signature = hmac.convert(utf8.encode(message)).toString();
    return {
      'X-UUID': uuid,
      'X-Timestamp': timestamp,
      'X-API-Key': signature,
    };
  }
}

class ApiException implements Exception {
  final String message;
  final int? statusCode;

  /// Machine-readable `code` from the error body (e.g. `PASSWORD_EXPIRED`).
  final String? code;
  ApiException(this.message, {this.statusCode, this.code});
  @override
  String toString() => message;
}

/// Thin HTTP wrapper that injects the bearer token and normalises errors.
/// All repositories go through this so auth + base URL are handled once.
class ApiClient {
  final Session session;
  ApiClient(this.session);

  static bool _isRedirectingToLogin = false;
  static bool _isShowingPasswordExpired = false;

  /// Clears stored authentication session and immediately redirects to LoginScreen.
  void handleSessionExpired() {
    try {
      session.clear();
    } catch (_) {}

    if (_isRedirectingToLogin) return;
    _isRedirectingToLogin = true;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      final nav = navigatorKey.currentState;
      if (nav != null) {
        nav.pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const LoginScreen()),
          (route) => false,
        );
        final ctx = navigatorKey.currentContext;
        if (ctx != null) appToast(ctx, 'Your session has expired. Please log in again.', isError: true);
      }
      Future.delayed(const Duration(seconds: 3), () {
        _isRedirectingToLogin = false;
      });
    });
  }

  /// The web app's response handling: a 401 `TOKEN_INVALID` / `NO_TOKEN` on
  /// a signed-in request ends the session, a 403 `PASSWORD_EXPIRED` asks for
  /// a new password. Anything else (a wrong password on login, a permission
  /// refusal) is only an error for the caller. Returns true when the session
  /// was ended.
  bool _handleAuthFailure(int status, String? code, {required bool auth}) {
    final hasSession = auth && session.token != null && session.token!.isNotEmpty;
    if (!hasSession) return false;
    if (status == 401 && (code == 'TOKEN_INVALID' || code == 'NO_TOKEN')) {
      handleSessionExpired();
      return true;
    }
    if (status == 403 && code == 'PASSWORD_EXPIRED') _handlePasswordExpired();
    return false;
  }

  static String? _errorCode(String body) {
    try {
      final b = jsonDecode(body);
      return b is Map ? b['code']?.toString() : null;
    } catch (_) {
      return null;
    }
  }

  /// Masks credentials in a request body before it is debug-printed.
  static String? _redact(String? body) => body?.replaceAllMapped(
        RegExp(r'"(password|oldPassword|newPassword|confirmPassword|otp|twoFactorToken|backupCode)":"[^"]*"'),
        (m) => '"${m[1]}":"***"',
      );

  /// 403 `PASSWORD_EXPIRED` — like the web app, block the app behind a
  /// password-update dialog instead of signing the user out. Skipped while
  /// the forgot-password "Set a New Password" dialog is pending, as on web.
  void _handlePasswordExpired() {
    if (_isShowingPasswordExpired || session.isForgetPassword) return;
    _isShowingPasswordExpired = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final ctx = navigatorKey.currentContext;
      if (ctx != null) await showPasswordExpiredDialog(ctx);
      _isShowingPasswordExpired = false;
    });
  }

  Map<String, String> _headers({bool auth = true, bool json = true, Map<String, String>? extraHeaders}) {
    final t = session.token;
    return {
      if (json) 'Content-Type': 'application/json',
      'Cache-Control': 'no-cache, no-store, must-revalidate',
      'Pragma': 'no-cache',
      if (auth && t != null && t.isNotEmpty) ...{
        'Authorization': 'Bearer $t',
        'x-access-token': t,
        'token': t,
      },
      if (session.roomId != null && session.roomId!.isNotEmpty) 'x-room-id': session.roomId!,
      if (session.userId != null && session.userId!.isNotEmpty) 'x-user-id': session.userId!,
      if (extraHeaders != null) ...extraHeaders,
    };
  }

  Uri _uri(String path, [Map<String, dynamic>? query]) {
    final base = path.startsWith('http') ? path : '${ApiConfig.apiV1}$path';
    final uri = Uri.parse(base);
    if (query == null || query.isEmpty) return uri;
    return uri.replace(queryParameters: {
      ...uri.queryParameters,
      ...query.map((k, v) => MapEntry(k, '$v')),
    });
  }

  Future<dynamic> get(String path, {Map<String, dynamic>? query, bool auth = true}) =>
      _send('GET', path, query: query, auth: auth);

  Future<dynamic> post(String path, {Object? body, bool auth = true, Map<String, String>? extraHeaders}) =>
      _send('POST', path, body: body, auth: auth, extraHeaders: extraHeaders);

  Future<dynamic> patch(String path, {Object? body, bool auth = true}) =>
      _send('PATCH', path, body: body, auth: auth);

  Future<dynamic> put(String path, {Object? body, bool auth = true}) =>
      _send('PUT', path, body: body, auth: auth);

  Future<dynamic> delete(String path, {Object? body, Map<String, dynamic>? query, bool auth = true}) =>
      _send('DELETE', path, body: body, query: query, auth: auth);

  /// POST that returns the raw response body instead of decoded JSON — used for
  /// /payments/addWallet, which returns the gateway HTML page.
  Future<String> postText(String path, {Object? body, bool auth = true}) async {
    final uri = _uri(path);
    final resp = await http.post(uri, headers: _headers(auth: auth), body: body == null ? null : jsonEncode(body));
    if (kDebugMode) debugPrint('API POST(text) $uri -> ${resp.statusCode}');
    if (resp.statusCode >= 200 && resp.statusCode < 300) return resp.body;
    _handleAuthFailure(resp.statusCode, _errorCode(resp.body), auth: auth);
    var msg = 'Request failed (${resp.statusCode})';
    try {
      final b = jsonDecode(resp.body);
      final m = b is Map ? (b['message'] ?? b['msg'] ?? b['error']) : null;
      if (m is String && m.isNotEmpty) msg = m;
    } catch (_) {}
    throw ApiException(msg, statusCode: resp.statusCode);
  }

  /// Multipart upload of [bytes] under form field [field]; returns decoded JSON.
  Future<dynamic> uploadFile(
    String path, {
    required String field,
    required List<int> bytes,
    required String filename,
    String? contentType,
    bool auth = true,
  }) async {
    final uri = _uri(path);
    final req = http.MultipartRequest('POST', uri);
    if (auth && session.token != null) req.headers['Authorization'] = 'Bearer ${session.token}';
    final mf = http.MultipartFile.fromBytes(
      field,
      bytes,
      filename: filename,
      contentType: contentType != null ? MediaType.parse(contentType) : null,
    );
    req.files.add(mf);
    final resp = await http.Response.fromStream(await req.send());
    if (kDebugMode) debugPrint('API UPLOAD $uri -> ${resp.statusCode} body=${resp.body.length > 200 ? resp.body.substring(0, 200) : resp.body}');
    if (resp.statusCode >= 200 && resp.statusCode < 300) {
      return resp.body.isEmpty ? null : jsonDecode(resp.body);
    }
    _handleAuthFailure(resp.statusCode, _errorCode(resp.body), auth: auth);
    throw ApiException('Upload failed (${resp.statusCode}): ${resp.body}', statusCode: resp.statusCode);
  }

  Future<dynamic> _send(
    String method,
    String path, {
    Object? body,
    Map<String, dynamic>? query,
    bool auth = true,
    Map<String, String>? extraHeaders,
  }) async {
    if (auth && session.token != null && session.token!.isNotEmpty && session.isSessionExpired) {
      handleSessionExpired();
      throw ApiException('Session expired. Please sign in again.', statusCode: 401);
    }
    final uri = _uri(path, query);
    try {
      final headers = _headers(auth: auth, extraHeaders: extraHeaders);
      final encoded = body == null ? null : jsonEncode(body);
      late http.Response resp;
      switch (method) {
        case 'GET':
          resp = await http.get(uri, headers: headers);
        case 'POST':
          resp = await http.post(uri, headers: headers, body: encoded);
        case 'PATCH':
          resp = await http.patch(uri, headers: headers, body: encoded);
        case 'PUT':
          resp = await http.put(uri, headers: headers, body: encoded);
        case 'DELETE':
          resp = await http.delete(uri, headers: headers, body: encoded);
      }

      if (kDebugMode) {
        debugPrint('API $method $uri -> ${resp.statusCode}\nRequest: ${_redact(encoded)}\nResponse: ${resp.body}');
      }

      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        if (resp.body.isEmpty) return null;
        return jsonDecode(resp.body);
      }

      String msg = 'Request failed (${resp.statusCode})';
      String? code;
      try {
        final b = jsonDecode(resp.body);
        if (b is Map) {
          final errObj = b['error'];
          if (errObj is Map && errObj['msg'] != null) {
            msg = errObj['msg'].toString();
          } else if (errObj is String && errObj.isNotEmpty) {
            msg = errObj;
          } else if ((b['message'] ?? b['msg']) != null) {
            msg = (b['message'] ?? b['msg']).toString();
          }
          code = b['code']?.toString();
        }
      } catch (_) {}

      if (_handleAuthFailure(resp.statusCode, code, auth: auth)) {
        throw ApiException('Session expired. Please sign in again.', statusCode: 401, code: code);
      }

      throw ApiException(msg, statusCode: resp.statusCode, code: code);
    } on ApiException {
      rethrow;
    } catch (e) {
      final err = e.toString();
      debugPrint('ApiClient error ($uri): $err');
      if (err.contains('SocketException') ||
          err.contains('Connection refused') ||
          err.contains('Failed host lookup')) {
        throw ApiException('Server unreachable (${uri.host}). Please check your internet connection.');
      }
      throw ApiException(err.replaceFirst('Exception: ', ''));
    }
  }
}
