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

// Leads › Settings › Reminders has the web's third alert: "Converted as
// Customer Alert", which messages the lead when they become a customer.
void main() {
  test('Reminders list the web\'s three alerts in its order', () {
    expect(kLeadReminderAlerts.map((a) => a.key), ['businessAlert', 'newLeadCreationAlert', 'convertedCustomerAlert']);
    final conv = kLeadReminderAlerts.last;
    expect(conv.title, 'Converted as Customer Alert');
    expect(conv.description, 'Automatically message the lead when they are converted to a customer.');
    expect(conv.recipient, 'Primary Contact');
  });

  testWidgets('Converted as Customer Alert loads, saves and keeps the others apart', (t) async {
    SharedPreferences.setMockInitialValues({});
    await t.binding.setSurfaceSize(const Size(390, 2000));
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

      expect(find.text('Business Alert'), findsOneWidget);
      expect(find.text('New Lead Creation Alert'), findsOneWidget);
      expect(find.text('Converted as Customer Alert'), findsOneWidget);
      expect(find.text('Automatically message the lead when they are converted to a customer.'), findsOneWidget);

      // Cards appear in the web's order.
      final y1 = t.getTopLeft(find.text('Business Alert')).dy;
      final y2 = t.getTopLeft(find.text('New Lead Creation Alert')).dy;
      final y3 = t.getTopLeft(find.text('Converted as Customer Alert')).dy;
      expect(y1 < y2 && y2 < y3, isTrue);

      // Open only the third card.
      final configure = find.text('Configure templates & follow-ups ›');
      expect(configure, findsNWidgets(3));
      await t.tap(configure.at(2));
      await _settle(t, 4);

      expect(find.textContaining('Primary Contact'), findsOneWidget, reason: 'only the open card shows its recipient');
      expect(find.text('Change Template'), findsOneWidget, reason: 'the saved converted-customer template loaded');
      expect(find.textContaining('customer_welcome'), findsWidgets);

      await t.tap(find.text('Save'));
      await _settle(t, 6);

      expect(saved, hasLength(1));
      expect(saved.single['alertType'], 'convertedCustomerAlert');
      final body = (saved.single['alertData'] as Map).cast<String, dynamic>();
      expect(body['templateId'], 't2');
      expect(body['templateName'], 'customer_welcome');
      expect(body['recipientType'], 'primary_contact');
      expect((body['formData'] as Map).containsKey('agentPhone'), isFalse, reason: 'only the Business Alert clears the agent number');
    }, () => MockClient((req) async {
          final path = req.url.path;
          if (path.endsWith('/templates/approved')) {
            return http.Response(jsonEncode({
              'data': [
                {'id': 't1', 'name': 'lead_alert', 'category': 'UTILITY', 'status': 'APPROVED', 'message': 'A new lead is waiting.'},
                {'id': 't2', 'name': 'customer_welcome', 'category': 'UTILITY', 'status': 'APPROVED', 'message': 'Welcome aboard!'},
              ],
            }), 200);
          }
          if (path.endsWith('/lead-configuration/alerts')) {
            if (req.method == 'GET') {
              return http.Response(jsonEncode({
                'data': {
                  'businessAlert': {'active': true, 'templateId': 't1', 'templateName': 'lead_alert'},
                  'convertedCustomerAlert': {'active': true, 'templateId': 't2', 'templateName': 'customer_welcome'},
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
