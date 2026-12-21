import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

/// The profile photo's link from the profile, as every screen reads it:
/// `profile_picture_url`, else `whatsAppDisplayImage`. Null when there is no
/// usable web link.
String? profilePhotoUrlOf(Map<String, dynamic>? profile) {
  final raw = (profile?['profile_picture_url'] ?? profile?['whatsAppDisplayImage'])?.toString().trim();
  if (raw == null || raw.isEmpty || !raw.startsWith('http')) return null;
  return raw;
}

/// Keeps the profile photo on the phone, so it shows at once after login and
/// every time the app opens instead of downloading again each time (a
/// browser's cache does the same for the web).
class ProfilePhotoCache {
  ProfilePhotoCache._();

  static final Map<String, Uint8List> _memory = {};
  static final Map<String, Future<Uint8List?>> _inFlight = {};

  /// Tests point this at a temporary folder.
  @visibleForTesting
  static Directory? debugDirectory;

  @visibleForTesting
  static void debugReset() {
    _memory.clear();
    _inFlight.clear();
  }

  /// WhatsApp signs its picture links with a query that changes from one
  /// fetch to the next; the picture itself is the host and path.
  static String keyFor(String url) {
    final u = Uri.tryParse(url);
    final stable = (u == null || u.host.isEmpty) ? url : '${u.host}${u.path}';
    return sha1.convert(utf8.encode(stable)).toString();
  }

  /// The photo if it's already in memory, without waiting.
  static Uint8List? peek(String url) => _memory[keyFor(url)];

  static Future<File?> _fileFor(String key) async {
    try {
      var dir = debugDirectory;
      if (dir == null) {
        final base = await getApplicationSupportDirectory();
        dir = Directory('${base.path}${Platform.pathSeparator}profile_photos');
      }
      if (!await dir.exists()) await dir.create(recursive: true);
      return File('${dir.path}${Platform.pathSeparator}$key');
    } catch (_) {
      return null; // No storage (e.g. tests): memory only.
    }
  }

  /// Reads a kept photo into memory, without downloading. Used at app start
  /// so the first frame can already show it.
  static Future<void> warm(String url) async {
    final key = keyFor(url);
    if (_memory.containsKey(key)) return;
    final file = await _fileFor(key);
    try {
      if (file != null && await file.exists()) {
        final bytes = await file.readAsBytes();
        if (bytes.isNotEmpty) _memory[key] = bytes;
      }
    } catch (_) {}
  }

  /// The photo's bytes: from memory, else from the phone, else downloaded
  /// (and kept). Null if it can't be had right now.
  static Future<Uint8List?> load(String url) {
    final key = keyFor(url);
    final hit = _memory[key];
    if (hit != null) return SynchronousFuture<Uint8List?>(hit);
    return _inFlight[key] ??= _load(url, key).whenComplete(() {
      _inFlight.remove(key);
    });
  }

  static Future<Uint8List?> _load(String url, String key) async {
    await warm(url);
    final kept = _memory[key];
    if (kept != null) return kept;
    try {
      final res = await http.get(Uri.parse(url));
      if (res.statusCode != 200 || res.bodyBytes.isEmpty) return null;
      final bytes = res.bodyBytes;
      _memory[key] = bytes;
      final file = await _fileFor(key);
      if (file != null) {
        try {
          await file.writeAsBytes(bytes, flush: true);
        } catch (_) {}
      }
      return bytes;
    } catch (_) {
      return null;
    }
  }

  /// Forgets a kept photo, e.g. one that turned out not to be a picture.
  static Future<void> evict(String url) async {
    final key = keyFor(url);
    _memory.remove(key);
    final file = await _fileFor(key);
    try {
      if (file != null && await file.exists()) await file.delete();
    } catch (_) {}
  }
}
