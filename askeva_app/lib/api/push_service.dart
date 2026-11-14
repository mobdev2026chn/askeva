import 'dart:convert';
import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import 'app_scope.dart';
import 'local_notification_service.dart';

/// Firebase push notifications on iOS, so alerts arrive while the app is
/// closed — the notification poller and chat socket only run while it's open,
/// and iOS has no equivalent of Android's Workmanager polling.
///
/// The backend already pushes to `users.fcmToken` (the lead app registers the
/// same way); this keeps that field pointing at this device for the signed-in
/// user and clears it on sign-out.
class PushService {
  static AppServices? _services;
  static String? _fcmToken;
  static String? _registeredFor; // auth token the FCM token was sent with

  static Future<void> init(AppServices services) async {
    if (!Platform.isIOS) return;
    try {
      await Firebase.initializeApp();
    } catch (e) {
      // Missing ios/Runner/GoogleService-Info.plist — push stays off.
      if (kDebugMode) debugPrint('[PushService] Firebase not configured: $e');
      return;
    }
    _services = services;
    final messaging = FirebaseMessaging.instance;

    await messaging.requestPermission(alert: true, badge: true, sound: true);
    // While the app is open the poller already shows each notification, so
    // don't let iOS show the push copy as well.
    await messaging.setForegroundNotificationPresentationOptions(alert: false, badge: true, sound: false);

    FirebaseMessaging.onMessageOpenedApp.listen(_openTapped);
    final initial = await messaging.getInitialMessage();
    if (initial != null) _openTapped(initial);

    // Deliberately the classic registration token, not register()'s
    // installation ID: the backend sends with admin.messaging().send({token}),
    // and the lead app registers the same kind of token.
    // ignore: deprecated_member_use
    messaging.onTokenRefresh.listen((t) {
      _fcmToken = t;
      _registeredFor = null;
      _sync();
    });
    services.session.addListener(_sync);

    // The FCM token is only issued once APNs has given the device its token,
    // which can lag a moment behind launch.
    for (var i = 0; i < 10 && await messaging.getAPNSToken() == null; i++) {
      await Future.delayed(const Duration(milliseconds: 500));
    }
    try {
      // ignore: deprecated_member_use
      _fcmToken = await messaging.getToken();
    } catch (e) {
      if (kDebugMode) debugPrint('[PushService] getToken failed: $e');
    }
    _sync();
  }

  /// Registers the token after sign-in and clears it on sign-out.
  static Future<void> _sync() async {
    final services = _services;
    final fcmToken = _fcmToken;
    if (services == null || fcmToken == null) return;
    final session = services.session;
    final authToken = session.isAuthenticated ? session.token : null;
    if (authToken == _registeredFor) return;

    final previous = _registeredFor;
    _registeredFor = authToken;
    try {
      if (authToken != null) {
        await services.client.post('/users/fcm-token', body: {'fcmToken': fcmToken});
      } else if (previous != null) {
        // The session is already cleared, so authenticate with the old token.
        await services.client.post('/users/fcm-token',
            body: {'fcmToken': null}, auth: false, extraHeaders: {'Authorization': 'Bearer $previous'});
      }
    } catch (e) {
      if (_registeredFor == authToken) _registeredFor = previous; // retry on next change
      if (kDebugMode) debugPrint('[PushService] token sync failed: $e');
    }
  }

  /// Hands the push's data to the app shell, which opens a chat when the
  /// payload names one (same path as tapped local notifications).
  static void _openTapped(RemoteMessage message) {
    if (message.data.isEmpty) return;
    LocalNotificationService.tapped.value = jsonEncode(message.data);
  }
}
