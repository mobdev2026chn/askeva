import 'dart:convert';

import 'package:askeva_app/api/app_scope.dart';
import 'package:askeva_app/api/dto.dart';
import 'package:askeva_app/api/lead_reminder_status.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/widgets/common.dart' show AppCard;
import 'package:askeva_app/widgets/leads_extra.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Lead › Reminders shows each reminder's Status like my.askeva.io: the
// status from GET /lead-configuration/reminders/status by reminderId, else
// Completed once notified, else Pending — newest first.
void main() {
  Map<String, dynamic> rem(String id, {bool notified = false, required String createdAt, String desc = 'x'}) => {
        '_id': 'mongo-$id',
        'reminderId': id,
        'description': desc,
        'date': '2026-12-09 18:10:00',
        'assigned': 'Madhan',
        'isNotified': notified,
        'createdAt': createdAt,
      };

  test('without the status feed: Completed once notified, else Pending', () {
    final out = withLeadReminderStatus([
      rem('a', notified: true, createdAt: '2026-12-01T10:00:00Z'),
      rem('b', createdAt: '2026-12-09T10:00:00Z'),
    ], null);
    expect(out.map((r) => (r['reminderId'], r['status'])), [('b', 'pending'), ('a', 'completed')], reason: 'newest first');
  });

  test('the status feed wins, matched by reminderId', () {
    final out = withLeadReminderStatus([
      rem('a', createdAt: '2026-12-09T10:00:00Z'),
      rem('b', notified: true, createdAt: '2026-12-08T10:00:00Z'),
      rem('c', createdAt: '2026-12-07T10:00:00Z'),
      rem('d', createdAt: '2026-12-06T10:00:00Z'),
    ], {
      'upcomingReminders': [
        {'reminderId': 'a', 'status': 'pending'},
      ],
      'overdueReminders': [
        {'reminderId': 'c', 'status': 'pending'},
      ],
      'recentActivity': [
        {'reminderId': 'c', 'status': 'failed', 'error': {'message': 'Template paused'}},
        {'reminderId': 'd', 'status': 'cancelled'},
      ],
    });
    expect(out.map((r) => r['status']), ['pending', 'completed', 'failed', 'cancelled']);
    expect(leadReminderErrorText(out[2]['error']), 'Error: Template paused');
    expect(leadReminderErrorText(out[0]['error']), isNull);
  });

  test('labels and error text', () {
    expect(parseLeadReminderStatus('completed').label, 'Completed');
    expect(parseLeadReminderStatus('FAILED').label, 'Failed');
    expect(parseLeadReminderStatus('cancelled').label, 'Cancelled');
    expect(parseLeadReminderStatus('overdue').label, 'Pending', reason: 'unknown → Pending, as on the web');
    expect(parseLeadReminderStatus(null).label, 'Pending');
    expect(leadReminderErrorText({'title': 'Bad number'}), 'Error: Bad number');
    expect(leadReminderErrorText({}), 'Error: Delivery failed');
    expect(leadReminderErrorText('timeout'), 'Error: timeout');
  });

  testWidgets('the Reminders list shows each status', (t) async {
    SharedPreferences.setMockInitialValues({});
    await t.binding.setSurfaceSize(const Size(390, 1800));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final lead = LeadDto.fromJson({'_id': 'lead-1', 'name': 'Kannadiyar', 'mobile': '9876543210', 'assignedTo': 'testw123@gmail.com'});
    final client = MockClient((req) async {
      final path = req.url.path;
      if (path.endsWith('/lead-configuration/leads/lead-1/reminders')) {
        return http.Response(jsonEncode({
          'data': [
            rem('r1', createdAt: '2026-12-09T12:00:00Z', desc: 'Call back about pricing'),
            rem('r2', notified: true, createdAt: '2026-12-08T12:00:00Z', desc: 'Send brochure'),
            rem('r3', createdAt: '2026-12-07T12:00:00Z', desc: 'Follow up demo'),
            rem('r4', createdAt: '2026-12-06T12:00:00Z', desc: 'Old idea'),
          ],
        }), 200);
      }
      if (path.endsWith('/lead-configuration/reminders/status')) {
        return http.Response(jsonEncode({
          'data': {
            'upcomingReminders': [
              {'reminderId': 'r1', 'status': 'pending'},
            ],
            'overdueReminders': [],
            'recentActivity': [
              {'reminderId': 'r3', 'status': 'failed', 'error': {'message': 'Template paused'}},
              {'reminderId': 'r4', 'status': 'cancelled'},
            ],
          },
        }), 200);
      }
      return http.Response('[]', 200);
    });

    await http.runWithClient(() async {
      await t.pumpWidget(AppScope(
        services: AppServices(Session()),
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(onPressed: () => showReminderSheet(context, lead, agents: const []), child: const Text('open')),
            ),
          ),
        ),
      ));
      await t.tap(find.text('open'));
      for (var i = 0; i < 20; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await t.pump(const Duration(milliseconds: 50));
      }
    }, () => client);
    while (t.takeException() != null) {}

    double y(String s) => t.getTopLeft(find.text(s)).dy;
    expect(y('Call back about pricing') < y('Send brochure'), isTrue, reason: 'newest first');
    expect(y('Send brochure') < y('Follow up demo'), isTrue);

    for (final (desc, label) in [
      ('Call back about pricing', 'Pending'),
      ('Send brochure', 'Completed'),
      ('Follow up demo', 'Failed'),
      ('Old idea', 'Cancelled'),
    ]) {
      final card = find.ancestor(of: find.text(desc), matching: find.byType(AppCard)).first;
      expect(find.descendant(of: card, matching: find.text(label)), findsOneWidget, reason: '$desc → $label');
    }

    await t.tap(find.text('Failed'));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('Error: Template paused'), findsOneWidget, reason: 'tap the tag to read the error');
    await t.pump(const Duration(seconds: 4));
  });
}
