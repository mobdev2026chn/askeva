import 'dart:convert';

import 'package:askeva_app/api/app_scope.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/screens/leads_screen.dart';
import 'package:askeva_app/shell/app_nav.dart';
import 'package:askeva_app/theme/app_theme.dart';
import 'package:askeva_app/widgets/common.dart' show AppTabBar;
import 'package:askeva_app/widgets/leads_extra.dart' show importWizardTitles;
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

const _customersSub = 'Upload a CSV file to import your contacts as customers';
const _leadsSub = 'Upload a CSV file to import your contacts as leads';

Future<void> _openLeads(WidgetTester t) async {
  await t.pumpWidget(MaterialApp(
    theme: AppTheme.light,
    home: Scaffold(
      body: AppScope(
        services: AppServices(Session()),
        child: AppNav(current: AppRoute.dashboard, goTo: (_) {}, openDrawer: () {}, toast: (_) {}, child: const LeadsScreen()),
      ),
    ),
  ));
  await _settle(t);
  await t.tap(find.descendant(of: find.byType(AppTabBar), matching: find.text('Leads')));
  await _settle(t);
}

MockClient _server() => MockClient((req) async {
      if (req.url.path.endsWith('/lead-configuration/leads')) {
        return http.Response(jsonEncode({
          'data': [
            {'_id': 'l1', 'name': 'Madhan', 'mobile': '7904532349', 'status': 'Converted', 'isConverted': true},
          ],
          'total': 1,
        }), 200);
      }
      return http.Response('{}', 200);
    });

// Leads › Companies opens the import window titled "Import Customers", the
// web's wording; the Leads tab's Import keeps "Import Leads".
void main() {
  test('titles', () {
    expect(importWizardTitles(asCustomers: true), ('Import Customers', _customersSub));
    expect(importWizardTitles(asCustomers: false), ('Import Leads', _leadsSub));
  });

  testWidgets('Companies › Import Customers opens "Import Customers"', (t) async {
    SharedPreferences.setMockInitialValues({});
    await t.binding.setSurfaceSize(const Size(430, 900));
    addTearDown(() => t.binding.setSurfaceSize(null));

    await http.runWithClient(() async {
      await _openLeads(t);
      await t.tap(find.text('Companies'));
      await _settle(t);
      // The sample file moved off the toolbar into the window.
      expect(find.text('Sample CSV'), findsNothing);
      await t.tap(find.text('Import Customers'));
      await _settle(t);

      expect(find.text(_customersSub), findsOneWidget);
      expect(find.text('Import Leads'), findsNothing);
      expect(find.text(_leadsSub), findsNothing);
      // The toolbar button plus the window's title and heading.
      expect(find.text('Import Customers'), findsAtLeastNWidgets(2));
      expect(find.text('Select File'), findsOneWidget);
      expect(find.text('Sample CSV File'), findsOneWidget);
    }, _server);
    while (t.takeException() != null) {}
    await t.pump(const Duration(seconds: 4));
  });

  testWidgets('Customers toolbar has no Sample CSV', (t) async {
    SharedPreferences.setMockInitialValues({});
    await t.binding.setSurfaceSize(const Size(430, 900));
    addTearDown(() => t.binding.setSurfaceSize(null));

    await http.runWithClient(() async {
      await _openLeads(t);
      await t.tap(find.text('Customers'));
      await _settle(t);
      expect(find.text('Import Customers'), findsOneWidget);
      expect(find.text('Sample CSV'), findsNothing);
    }, _server);
    while (t.takeException() != null) {}
    await t.pump(const Duration(seconds: 4));
  });

  testWidgets('Leads › Import still opens "Import Leads"', (t) async {
    SharedPreferences.setMockInitialValues({});
    await t.binding.setSurfaceSize(const Size(430, 900));
    addTearDown(() => t.binding.setSurfaceSize(null));

    await http.runWithClient(() async {
      await _openLeads(t);
      await t.tap(find.text('Import'));
      await _settle(t);

      expect(find.text(_leadsSub), findsOneWidget);
      expect(find.text('Import Leads'), findsAtLeastNWidgets(1));
      expect(find.text(_customersSub), findsNothing);
      // The web's Leads import has no sample button; the Leads toolbar keeps its own.
      expect(find.text('Sample CSV File'), findsNothing);
      expect(find.text('Sample CSV'), findsOneWidget);
    }, _server);
    while (t.takeException() != null) {}
    await t.pump(const Duration(seconds: 4));
  });
}
