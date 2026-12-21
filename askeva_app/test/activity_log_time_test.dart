import 'dart:convert';

import 'package:askeva_app/api/app_scope.dart';
import 'package:askeva_app/api/dto.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/widgets/leads_extra.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Lead › Activity logs shows when each activity happened — date and time,
// in the phone's time zone — like my.askeva.io, not just the date.
void main() {
  testWidgets('each activity shows its date and local time', (t) async {
    SharedPreferences.setMockInitialValues({});
    await t.binding.setSurfaceSize(const Size(390, 1200));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final at = DateTime.utc(2026, 12, 9, 10, 50, 31);
    final lead = LeadDto.fromJson({'_id': 'lead-1', 'name': 'Madhan', 'mobile': '9876543210'});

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
            return http.Response(jsonEncode({
              'data': [
                {'_id': 'a1', 'action': 'field_updated', 'description': 'Lead field "email" changed', 'user': 'System', 'createdAt': at.toIso8601String()},
              ],
            }), 200);
          }
          return http.Response('[]', 200);
        }));
    while (t.takeException() != null) {}

    final l = at.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    final expected = 'System · ${two(l.day)}-${two(l.month)}-${l.year} ${two(l.hour)}:${two(l.minute)}:${two(l.second)}';
    expect(find.text(expected), findsOneWidget, reason: 'e.g. 16:20:31 in India for 10:50:31 UTC');
  });
}
