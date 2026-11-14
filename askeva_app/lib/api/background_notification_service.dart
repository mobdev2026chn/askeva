import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';

import 'api_config.dart';
import 'chat_notifier.dart';
import 'dto.dart';
import 'local_notification_service.dart';

const String kBackgroundNotificationTaskKey = 'askeva_background_notification_task';
const String kBackgroundFetchNotificationsName = 'askeva_fetch_notifications';
const String kOneOffNotificationTaskKey = 'askeva_oneoff_notification_task';

@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    WidgetsFlutterBinding.ensureInitialized();
    try {
      await BackgroundNotificationService.pollUnreadNotificationsInBackground();
    } catch (e) {
      debugPrint('[BackgroundNotificationService] Workmanager task error: $e');
    }
    return Future.value(true);
  });
}

class BackgroundNotificationService with WidgetsBindingObserver {
  static bool _initialized = false;
  static final BackgroundNotificationService instance = BackgroundNotificationService._();
  BackgroundNotificationService._();

  /// Initialize WorkManager and register periodic background task
  static Future<void> init() async {
    if (_initialized) return;
    // iOS would need BGTaskScheduler identifiers in Info.plist and AppDelegate
    // registration, and even then runs refresh only when the OS decides to.
    // Closed-app alerts on iOS need APNs push instead.
    if (defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await Workmanager().initialize(
        callbackDispatcher,
        isInDebugMode: false,
      );

      await Workmanager().registerPeriodicTask(
        kBackgroundNotificationTaskKey,
        kBackgroundFetchNotificationsName,
        frequency: const Duration(minutes: 15),
        existingWorkPolicy: ExistingPeriodicWorkPolicy.replace,
      );

      WidgetsBinding.instance.addObserver(instance);
      _initialized = true;
    } catch (e) {
      debugPrint('[BackgroundNotificationService] init error: $e');
    }
  }

  static const _kAppInForeground = 'app_in_foreground';

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      SharedPreferences.getInstance().then((p) => p.setBool(_kAppInForeground, true));
    }
    if (state == AppLifecycleState.paused || state == AppLifecycleState.detached) {
      SharedPreferences.getInstance().then((p) => p.setBool(_kAppInForeground, false));
      // Schedule an immediate one-off background check when app is minimized or closed
      scheduleOneOffCheck();
    }
  }

  /// Schedule a one-off task to run right after app is minimized/closed
  static Future<void> scheduleOneOffCheck() async {
    try {
      await Workmanager().registerOneOffTask(
        '${kOneOffNotificationTaskKey}_${DateTime.now().millisecondsSinceEpoch}',
        kBackgroundFetchNotificationsName,
        initialDelay: const Duration(seconds: 10),
        existingWorkPolicy: ExistingWorkPolicy.append,
      );
    } catch (e) {
      debugPrint('[BackgroundNotificationService] Schedule one-off check error: $e');
    }
  }

  static const _kChatSignatures = 'chat_bg_signatures';

  /// New unread chat messages since the last check, for when the app's live
  /// socket isn't running (app closed). Muted chats and messages the live
  /// socket already alerted are skipped; nothing is raised while the app is
  /// open, and the first run only records the current state.
  static Future<void> _pollChats(SharedPreferences prefs, String token, String email) async {
    final res = await http.get(
      Uri.parse('${ApiConfig.apiV1}/chat/session/0/50/live/null'),
      headers: {'Content-Type': 'application/json', 'Authorization': 'Bearer $token'},
    ).timeout(const Duration(seconds: 12));
    if (res.statusCode != 200) return;

    final body = jsonDecode(res.body);
    final data = body is Map ? body['data'] : null;
    final rooms = body is List
        ? body
        : (body is Map ? (body['rooms'] ?? (data is List ? data : (data is Map ? data['rooms'] : null))) : null);
    if (rooms is! List) return;

    final rawSigs = prefs.getString(_kChatSignatures);
    final firstRun = rawSigs == null;
    final prevSigs = firstRun ? <String, dynamic>{} : (jsonDecode(rawSigs) as Map).cast<String, dynamic>();
    final rawNotified = prefs.getString(ChatNotifier.lastNotifiedKey);
    final lastNotified = rawNotified == null ? <String, dynamic>{} : (jsonDecode(rawNotified) as Map).cast<String, dynamic>();
    final appOpen = prefs.getBool(_kAppInForeground) ?? false;
    final muted = prefs.getStringList('muted_numbers') ?? const [];

    final nextSigs = <String, String>{};
    for (final item in rooms.whereType<Map>()) {
      final room = ChatRoomDto.fromJson(item.cast<String, dynamic>());
      final digits = room.userNumber.replaceAll(RegExp(r'\D'), '');
      if (digits.isEmpty) continue;
      final key = digits.length > 10 ? digits.substring(digits.length - 10) : digits;
      final sig = '${room.updatedAt?.millisecondsSinceEpoch}|${room.lastMsg}';
      nextSigs[key] = sig;

      final unread = room.unread > 0 || !room.lastMessageRead;
      if (firstRun || appOpen || !unread || prevSigs[key] == sig) continue;
      if (lastNotified[key] == room.lastMsg) continue;
      if (muted.any((m) => ChatNotifier.sameNumber(m, room.userNumber))) continue;

      await LocalNotificationService.showNotification(
        id: ChatNotifier.notificationId(room.userNumber),
        title: room.userName,
        body: room.lastMsg.isNotEmpty ? room.lastMsg : 'New message',
        email: email,
        payload: ChatNotifier.chatPayload(room.userNumber, room.userName),
      );
      await ChatNotifier.rememberNotified(room.userNumber, room.lastMsg);
    }
    await prefs.setString(_kChatSignatures, jsonEncode(nextSigs));
  }

  /// Task executed in background isolate when app is closed or minimized
  static Future<void> pollUnreadNotificationsInBackground() async {
    final prefs = await SharedPreferences.getInstance();
    // Pick up mutes / app state the UI isolate saved since this isolate's cache.
    await prefs.reload();
    final token = prefs.getString('auth_token');
    if (token == null || token.isEmpty) return;

    final email = prefs.getString('auth_email') ?? 'global';

    try {
      await _pollChats(prefs, token, email);
    } catch (e) {
      debugPrint('[BackgroundNotificationService] Chat poll error: $e');
    }

    // While the app is open, GlobalNotificationPoller raises these.
    if (prefs.getBool(_kAppInForeground) ?? false) return;

    final rawNotified = prefs.getStringList('notified_bg_ids') ?? [];
    final notifiedSet = Set<String>.from(rawNotified);

    // Only the active host: the bearer token is issued by that backend and
    // must never be sent to a different environment.
    final url = '${ApiConfig.apiV1}/users/notifications?isRead=false&limit=20';

    try {
      final uri = Uri.parse(url);
      final response = await http.get(
        uri,
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
      ).timeout(const Duration(seconds: 12));

      if (response.statusCode != 200) return;

      final dynamic data = jsonDecode(response.body);
      List items = [];
      if (data is List) {
        items = data;
      } else if (data is Map && data['data'] is List) {
        items = data['data'];
      }

      bool updatedNotified = false;
      for (final item in items) {
        if (item is! Map) continue;
        // Same id, title and wording as the foreground poller, so one record
        // never shows up as two differently titled notifications.
        final n = NotificationDto.fromJson(item.cast<String, dynamic>());
        if (n.id.isEmpty || notifiedSet.contains(n.id)) continue;
        notifiedSet.add(n.id);
        updatedNotified = true;

        await LocalNotificationService.showNotification(
          id: n.id.hashCode.abs() % 2147483647,
          title: n.title,
          body: n.body,
          email: email,
        );
      }

      if (updatedNotified) {
        await prefs.setStringList('notified_bg_ids', notifiedSet.toList());
      }
    } catch (e) {
      debugPrint('[BackgroundNotificationService] Poll error on $url: $e');
    }
  }
}
