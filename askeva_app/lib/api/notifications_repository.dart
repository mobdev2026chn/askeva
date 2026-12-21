import 'package:flutter/foundation.dart' show visibleForTesting;

import 'api_client.dart';
import 'dto.dart';
import 'session.dart';

/// The web Notifications page's rules, so both show the same lists and counts.
///
/// Who sees what: the account owner ("client") and admins see every
/// notification; anyone else only those addressed to them (`agentEmail`).
List<NotificationDto> notificationsPageScope(List<NotificationDto> all, {String? role, String? email}) {
  final r = (role ?? '').trim().toLowerCase();
  final me = (email ?? '').trim().toLowerCase();
  if (r.isEmpty || r == 'client' || r == 'admin' || me.isEmpty) return all;
  return all.where((n) => (n.data['agentEmail'] ?? '').toString().trim().toLowerCase() == me).toList();
}

/// The web's tabs by `type`: 0 All Notifications, 1 Tickets, 2 Leads, 3 Appointments.
bool notificationInTab(NotificationDto n, int tab) {
  final t = n.type.toLowerCase();
  return switch (tab) {
    1 => t.contains('ticket'),
    2 => t.contains('lead'),
    3 => t.contains('appointment'),
    _ => true,
  };
}

/// A tab's badge, as on the web: how many of its notifications are unread.
/// The status and date filters don't change it.
int notificationTabBadge(List<NotificationDto> scoped, int tab) =>
    scoped.where((n) => !n.isRead && notificationInTab(n, tab)).length;

class NotificationsRepository {
  final ApiClient client;
  final Session session;
  NotificationsRepository(this.client, this.session);

  /// GET /v1/users/notifications?page={page}&limit={limit}&type={type}&isRead={isRead}
  Future<List<NotificationDto>> fetchNotifications({
    int page = 1,
    int limit = 200,
    String? type,
    bool? isRead,
  }) async {
    final Map<String, dynamic> query = {
      'page': page,
      'limit': limit,
    };
    if (type != null) query['type'] = type;
    if (isRead != null) query['isRead'] = isRead;

    final res = await client.get('/users/notifications', query: query);
    if (res is List) {
      return res.whereType<Map>().map((m) => NotificationDto.fromJson(m.cast<String, dynamic>())).toList();
    }
    if (res is Map) {
      final data = res['data'];
      if (data is List) {
        return data.whereType<Map>().map((m) => NotificationDto.fromJson(m.cast<String, dynamic>())).toList();
      }
    }
    return const [];
  }

  /// The bell's number, worked out as the web header does it. The web fetches
  /// /notifications/unread/count but doesn't show it: its badge counts the
  /// newest 50 unread notifications, which for anyone but the account owner
  /// are only those meant for them. Using the endpoint's total made the app
  /// and web disagree.
  Future<int> fetchUnreadCount() async {
    final unread = await fetchNotifications(isRead: false, limit: 50);
    return bellUnreadCount(unread, role: session.role, email: session.email);
  }

  /// The web header's rule: role "client" (the account owner) counts every
  /// unread notification; other roles with an email count those with no
  /// `agentEmail` or their own.
  @visibleForTesting
  static int bellUnreadCount(List<NotificationDto> unread, {String? role, String? email}) {
    final me = (email ?? '').trim().toLowerCase();
    Iterable<NotificationDto> mine = unread;
    if (role != 'client' && me.isNotEmpty) {
      mine = unread.where((n) {
        final agent = (n.data['agentEmail'] ?? '').toString().trim().toLowerCase();
        return agent.isEmpty || agent == me;
      });
    }
    return mine.where((n) => !n.isRead).length;
  }

  /// PATCH /v1/users/notifications/{id}/read
  Future<void> markAsRead(String id) async {
    await client.patch('/users/notifications/$id/read');
  }

  /// PATCH /v1/users/notifications/read-all
  Future<void> markAllAsRead() async {
    await client.patch('/users/notifications/read-all');
  }

  /// DELETE /v1/users/notifications/{id}
  Future<void> deleteNotification(String id) async {
    await client.delete('/users/notifications/$id');
  }

  /// DELETE /v1/users/notifications
  Future<void> clearAllNotifications() async {
    await client.delete('/users/notifications');
  }
}
