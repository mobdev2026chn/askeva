import 'dart:convert';

import 'package:askeva_app/api/app_scope.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/theme/app_theme.dart';
import 'package:askeva_app/widgets/leads_sheets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _settle(WidgetTester t, [int rounds = 10]) async {
  for (var i = 0; i < rounds; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await t.pump(const Duration(milliseconds: 50));
  }
  while (t.takeException() != null) {}
}

// Leads › Settings › Reminders › Business Alert: only the template is set,
// as on the web. The alert goes to whichever agent the lead is assigned to,
// so there's no agent picker and no phone number box.
void main() {
  testWidgets('Business Alert: template only, no agent or number', (t) async {
    SharedPreferences.setMockInitialValues({});
    await t.binding.setSurfaceSize(const Size(390, 1400));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final saved = <Map<String, dynamic>>[];

    await http.runWithClient(() async {
      await t.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: AppScope(
            services: AppServices(Session()),
            child: const LeadsSettingsView(),
          ),
        ),
      ));
      await _settle(t, 15);

      await t.tap(find.text('Configure templates & follow-ups ›').first);
      await _settle(t, 4);

      expect(find.text('Select Agent *'), findsNothing);
      expect(find.text('Assigned Agent (Dynamic)'), findsNothing);
      expect(find.text('e.g. +91 9876543210'), findsNothing);
      expect(find.textContaining('Agent Contact Number'), findsOneWidget, reason: 'the web\'s read-only recipient line');
      expect(find.text('Change Template'), findsOneWidget, reason: 'the saved template loaded');

      await t.tap(find.text('Save'));
      await _settle(t, 6);

      expect(saved, hasLength(1));
      expect(saved.single['alertType'], 'businessAlert');
      final body = (saved.single['alertData'] as Map).cast<String, dynamic>();
      expect(body['templateId'], 't1');
      expect(body.containsKey('recipientNumber'), isFalse);
      expect(body.containsKey('agent'), isFalse);
      final formData = body['formData'] as Map;
      expect(formData['agentPhone'], '');
      expect(formData.containsKey('recipientNumber'), isFalse);
      expect(formData.containsKey('agent'), isFalse);
    }, () => MockClient((req) async {
          final path = req.url.path;
          if (path.endsWith('/templates/approved')) {
            return http.Response(jsonEncode({
              'data': [
                {'id': 't1', 'name': 'lead_alert', 'category': 'UTILITY', 'status': 'APPROVED', 'message': 'A new lead is waiting.'},
              ],
            }), 200);
          }
          if (path.endsWith('/lead-configuration/alerts')) {
            if (req.method == 'GET') {
              // Saved earlier by the app with a fixed number.
              return http.Response(jsonEncode({
                'data': {
                  'businessAlert': {'active': true, 'templateId': 't1', 'templateName': 'lead_alert', 'agent': 'custom', 'recipientNumber': '919999999999'},
                },
              }), 200);
            }
            saved.add((jsonDecode(req.body) as Map).cast<String, dynamic>());
            return http.Response('{"success":true}', 200);
          }
          return http.Response('{}', 200);
        }));
    while (t.takeException() != null) {}
    await t.pump(const Duration(seconds: 4));
  });
}
