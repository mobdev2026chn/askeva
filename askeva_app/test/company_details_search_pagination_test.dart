import 'dart:convert';

import 'package:askeva_app/api/app_scope.dart';
import 'package:askeva_app/api/dto.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/screens/leads_screen.dart';
import 'package:askeva_app/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 10; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await t.pump(const Duration(milliseconds: 50));
  }
  while (t.takeException() != null) {}
}

Finder get _list => find.byType(Scrollable).last;

Future<void> _see(WidgetTester t, Finder f) => t.scrollUntilVisible(f, 300, scrollable: _list);

// Company Details: Customers, Appointments and Ticketing each have a search
// box and pages (10 a page, with page numbers and a page-size menu).
void main() {
  testWidgets('each tab searches and pages on its own', (t) async {
    SharedPreferences.setMockInitialValues({});
    await t.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final leads = [
      for (var i = 1; i <= 14; i++)
        LeadDto.fromJson({'_id': 'l$i', 'name': i == 7 ? 'Madhan' : 'Customer $i', 'email': 'c$i@test.com', 'mobile': '90000000${i.toString().padLeft(2, '0')}', 'status': 'Converted', 'isConverted': true}),
    ];

    await http.runWithClient(() async {
      await t.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: AppScope(services: AppServices(Session()), child: CompanyCustomersScreen(company: 'No Company', leads: leads)),
      ));
      await _settle(t);

      // Customers: 14 → two pages.
      expect(find.text('Search customers'), findsOneWidget);
      await _see(t, find.text('Showing 1–10 of 14 customers'));
      await t.tap(find.text('2'));
      await _settle(t);
      await _see(t, find.text('Showing 11–14 of 14 customers'));

      // Search by name (and back to page 1).
      await t.enterText(find.byType(TextField), 'madhan');
      await _settle(t);
      expect(find.text('Madhan'), findsOneWidget);
      await _see(t, find.text('Showing 1–1 of 1 customers'));
      // …or by email.
      await t.enterText(find.byType(TextField), 'c12@test');
      await _settle(t);
      expect(find.text('Customer 12'), findsOneWidget);
      await t.enterText(find.byType(TextField), 'nobody');
      await _settle(t);
      expect(find.text('No matching customers'), findsOneWidget);

      // Appointments: its own search box, empty to start.
      await t.tap(find.text('Appointments (12)'));
      await _settle(t);
      expect(find.text('Search appointments'), findsOneWidget);
      await _see(t, find.text('Showing 1–10 of 12 appointments'));
      await t.enterText(find.byType(TextField), 'A0000011');
      await _settle(t);
      await _see(t, find.text('Showing 1–1 of 1 appointments'));

      // Ticketing: 21 tickets → 3 pages; 50 a page shows all.
      await t.tap(find.text('Ticketing (21)'));
      await _settle(t);
      expect(find.text('Search tickets'), findsOneWidget);
      await _see(t, find.text('Showing 1–10 of 21 tickets'));
      await t.tap(find.text('10 / page'));
      await _settle(t);
      await t.tap(find.text('50 / page').last);
      await _settle(t);
      await _see(t, find.text('Showing 1–21 of 21 tickets'));

      // Back on Customers, its search is still there.
      await t.drag(_list, const Offset(0, 3000));
      await t.tap(find.text('Customers (14)'));
      await _settle(t);
      expect(find.text('No matching customers'), findsOneWidget);
    }, () => MockClient((req) async {
          if (req.url.path.endsWith('/booking-configuration/appointments')) {
            return http.Response(jsonEncode({
              'data': [
                for (var i = 1; i <= 12; i++)
                  {'_id': 'a$i', 'appointmentNo': 'A${i.toString().padLeft(7, '0')}', 'name': 'Customer 1', 'mobile': '9000000001', 'status': 'current'},
              ],
            }), 200);
          }
          if (req.url.path.endsWith('/ticketing/')) {
            return http.Response(jsonEncode({
              'data': [
                for (var i = 1; i <= 21; i++) {'_id': 't$i', 'ticketId': 'TKT-$i', 'customer': 'Customer 2', 'mobile': '9000000002', 'subject': 'Issue $i'},
              ],
            }), 200);
          }
          return http.Response('{}', 200);
        }));
    while (t.takeException() != null) {}
    await t.pump(const Duration(seconds: 4));
  });
}
