import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../widgets/dashboard_sheets.dart' show kNotificationUnreadCount;
import 'app_scope.dart';
import 'local_notification_service.dart';
import 'notification_alerts.dart';

class GlobalNotificationPoller {
  static Timer? _timer;
  static bool _running = false;
  static bool _isFirstRun = true;

  static Future<void> start(AppServices services) async {
    if (_running) return;
    _running = true;
    _isFirstRun = true;

    await _poll(services);
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 4), (_) => _poll(services));
  }

  static void stop() {
    _timer?.cancel();
    _timer = null;
    _running = false;
    _isFirstRun = true;
  }

  static Future<void> _poll(AppServices services) async {
    if (!services.session.isAuthenticated) return;
    try {
      final unreadList = await services.notifications.fetchNotifications(isRead: false, limit: 20);
      final count = await services.notifications.fetchUnreadCount();

      kNotificationUnreadCount.value = count;

      final prefs = await SharedPreferences.getInstance();
      if (_isFirstRun) {
        _isFirstRun = false;
        // On login/app start, notifications that are already unread don't
        // raise phone alerts.
        await NotificationAlerts.seed(prefs, unreadList);
        return;
      }

      final email = services.session.email ?? 'global';
      for (final n in await NotificationAlerts.takeNew(prefs, unreadList)) {
        final title = n.title.trim().isNotEmpty ? n.title.trim() : 'Lead Notification';
        final body = n.body.trim().isNotEmpty ? n.body.trim() : 'New notification received';

        await LocalNotificationService.showNotification(
          id: n.id.hashCode.abs() % 2147483647,
          title: title,
          body: body,
          email: email,
        );
      }
    } catch (e) {
      debugPrint('[GlobalNotificationPoller] Poll error: $e');
    }
  }
}
