import 'dart:convert';

import 'package:askeva_app/api/app_scope.dart';
import 'package:askeva_app/api/dto.dart';
import 'package:askeva_app/api/notifications_repository.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/theme/app_theme.dart';
import 'package:askeva_app/widgets/dashboard_sheets.dart';
import 'package:askeva_app/widgets/proto_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _n(String id, String type, {bool read = false, String? agent, int minsAgo = 5}) => {
      '_id': id,
      'type': type,
      'message': 'm $id',
      'isRead': read,
      if (agent != null) 'agentEmail': agent,
      'createdAt': DateTime.now().toUtc().subtract(Duration(minutes: minsAgo)).toIso8601String(),
    };

// Read and unread notifications of each kind.
final _data = [
  _n('l1', 'lead_created'),
  _n('l2', 'lead_updated', agent: 'agent@x.com'),
  _n('l3', 'lead_deleted', read: true),
  _n('t1', 'ticket_created', agent: 'agent@x.com'),
  _n('s1', 'status_changed'), // only under All, as on the web
  _n('a1', 'appointment_created'),
  _n('a2', 'appointment_rescheduled', read: true, minsAgo: 60 * 24 * 40),
  _n('g1', 'general', read: true),
];

// Notifications has the web's four tabs, and each badge counts that tab's
// unread notifications, as on the web.
void main() {
  List<NotificationDto> dtos() => _data.map(NotificationDto.fromJson).toList();

  test('tab badges count unread notifications, as on the web', () {
    final all = dtos();
    expect(notificationTabBadge(all, 0), 5);
    expect(notificationTabBadge(all, 1), 1, reason: 'status_changed is not a ticket tab item');
    expect(notificationTabBadge(all, 2), 2);
    expect(notificationTabBadge(all, 3), 1);
  });

  test('agents see only notifications addressed to them; owner and admins see all', () {
    final all = dtos();
    expect(notificationsPageScope(all, role: 'client', email: 'owner@x.com'), hasLength(8));
    expect(notificationsPageScope(all, role: 'admin', email: 'admin@x.com'), hasLength(8));
    final mine = notificationsPageScope(all, role: 'agent', email: 'Agent@X.com');
    expect(mine.map((n) => n.id), ['l2', 't1']);
  });

  testWidgets('Notifications tabs match the web, with unread badges', (t) async {
    SharedPreferences.setMockInitialValues({});
    await t.binding.setSurfaceSize(const Size(360, 720));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final session = Session()..role = 'client';
    final queries = <Map<String, String>>[];

    await http.runWithClient(() async {
      await t.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: AppScope(services: AppServices(session), child: const NotificationsScreen()),
      ));
      for (var i = 0; i < 12; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await t.pump(const Duration(milliseconds: 50));
      }

      for (final tab in ['All Notifications', 'Tickets', 'Leads', 'Appointments']) {
        expect(find.text(tab), findsOneWidget, reason: '"$tab" is a web tab');
      }
      expect(find.text('Catalog Orders'), findsNothing);

      String? badge(String label) => t.widget<ProtoChip>(find.widgetWithText(ProtoChip, label)).count;
      expect(badge('All Notifications'), '5');
      expect(badge('Tickets'), '1');
      expect(badge('Leads'), '2');
      expect(badge('Appointments'), '1');

      // The newest 200, read or not, as the web loads them.
      final list = queries.where((q) => q['limit'] == '200').toList();
      expect(list, isNotEmpty);
      expect(list.first.containsKey('isRead'), isFalse);
    }, () => MockClient((req) async {
          if (req.url.path.endsWith('/users/notifications')) {
            queries.add(req.url.queryParameters);
            return http.Response(jsonEncode({'data': _data}), 200);
          }
          return http.Response('{}', 200);
        }));
    while (t.takeException() != null) {}
    await t.pump(const Duration(seconds: 4));
  });
}
