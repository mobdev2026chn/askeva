import 'dart:convert';

import 'package:askeva_app/api/app_scope.dart';
import 'package:askeva_app/api/dto.dart';
import 'package:askeva_app/api/lead_activity.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/widgets/leads_extra.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

String _local(DateTime utc) {
  final l = utc.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(l.day)}-${two(l.month)}-${l.year} ${two(l.hour)}:${two(l.minute)}:${two(l.second)}';
}

// Lead › Activity logs reads like my.askeva.io's "Lead Activity History":
// latest first, a count, and "View Details" for every field change (also from
// empty), note and reminder, with readable values.
void main() {
  group('leadActivity helpers', () {
    test('kind follows the web colours', () {
      expect(leadActivityKind('lead_created'), LeadActivityKind.created);
      expect(leadActivityKind('note_deleted'), LeadActivityKind.deleted);
      expect(leadActivityKind('reminder_added'), LeadActivityKind.added);
      expect(leadActivityKind('field_updated'), LeadActivityKind.other);
      expect(leadActivityKind(null), LeadActivityKind.other);
    });

    test('a field set for the first time is still a field change', () {
      expect(isLeadFieldChange({'metadata': {'field': 'notes', 'oldValue': null, 'newValue': 'hi'}}), isTrue);
      expect(isLeadFieldChange({'metadata': {'field': 'notes', 'newValue': 'hi'}}), isFalse);
      expect(isLeadFieldChange({'description': 'x'}), isFalse);
    });

    test('values read clearly', () {
      expect(leadActivityValue(null), '—');
      expect(leadActivityValue(''), '—');
      expect(leadActivityValue(true), 'Yes');
      expect(leadActivityValue(false), 'No');
      expect(leadActivityValue(['a', 'b']), 'a, b');
      expect(leadActivityValue([]), '—');
      expect(leadActivityValue({'k': 1}), '{"k":1}');
      expect(leadActivityValue('Hot'), 'Hot');
      final at = DateTime.utc(2026, 12, 9, 10, 50, 31);
      expect(leadActivityValue(at.toIso8601String()), _local(at));
      expect(leadActivityValue('2026-12-09'), '2026-12-09', reason: 'a plain date is left as typed');
    });
  });

  testWidgets('latest first, with a count and web-like details', (t) async {
    SharedPreferences.setMockInitialValues({});
    await t.binding.setSurfaceSize(const Size(390, 1400));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final lead = LeadDto.fromJson({'_id': 'lead-1', 'name': 'Madhan', 'mobile': '9876543210'});
    final due = DateTime.utc(2026, 12, 12, 4, 30);

    await http.runWithClient(() async {
      await t.pumpWidget(AppScope(
        services: AppServices(Session()),
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(onPressed: () => showActivityLogs(context, lead), child: const Text('open')),
            ),
          ),
        ),
      ));
      await t.tap(find.text('open'));
      for (var i = 0; i < 15; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await t.pump(const Duration(milliseconds: 50));
      }
    }, () => MockClient((req) async {
          if (req.url.path.endsWith('/lead-configuration/leads/lead-1/audit-logs')) {
            // The server lists the oldest first.
            return http.Response(jsonEncode({
              'data': [
                {'_id': 'a1', 'action': 'lead_created', 'description': 'Lead created', 'user': 'Admin', 'createdAt': '2026-12-01T05:00:00.000Z'},
                {
                  '_id': 'a2',
                  'action': 'field_updated',
                  'description': 'Lead field "sendAlert" changed',
                  'user': 'Admin',
                  'createdAt': '2026-12-02T05:00:00.000Z',
                  'metadata': {'field': 'sendAlert', 'oldValue': null, 'newValue': true},
                },
                {
                  '_id': 'a3',
                  'action': 'reminder_added',
                  'description': 'Reminder added',
                  'user': 'Admin',
                  'createdAt': '2026-12-03T05:00:00.000Z',
                  'metadata': {'to': 'Madhan', 'dueDate': due.toIso8601String(), 'notes': 'Call back'},
                },
              ],
            }), 200);
          }
          return http.Response('[]', 200);
        }));
    while (t.takeException() != null) {}

    expect(find.text('Lead Activity History (3)'), findsOneWidget);

    // Latest first: reminder, then the field change, then "Lead created".
    final yReminder = t.getTopLeft(find.text('Reminder added')).dy;
    final yField = t.getTopLeft(find.text('Lead field "sendAlert" changed')).dy;
    final yCreated = t.getTopLeft(find.text('Lead created')).dy;
    expect(yReminder < yField && yField < yCreated, isTrue, reason: 'newest activity on top, like the web');

    // Both the reminder and the field change (set from empty) have details;
    // "Lead created" has none.
    expect(find.text('View Details'), findsNWidgets(2));

    await t.tap(find.text('View Details').first); // the reminder
    await t.pump();
    expect(find.text('Reminder To'), findsOneWidget);
    expect(find.text('Madhan'), findsOneWidget);
    expect(find.text('Reminder Date'), findsOneWidget);
    expect(find.text(_local(due)), findsOneWidget);
    expect(find.text('Call back'), findsOneWidget);

    await t.tap(find.text('View Details')); // the field change
    await t.pump();
    expect(find.text('Field'), findsOneWidget);
    expect(find.text('sendAlert'), findsOneWidget);
    expect(find.text('Old Value'), findsOneWidget);
    expect(find.text('—'), findsOneWidget);
    expect(find.text('Updated Value'), findsOneWidget);
    expect(find.text('Yes'), findsOneWidget);
    expect(find.text('Hide Details'), findsNWidgets(2));
    await t.pump(const Duration(seconds: 4));
  });
}
