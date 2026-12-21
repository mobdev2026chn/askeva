import 'dart:convert';

import 'package:askeva_app/api/app_scope.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/screens/leads_screen.dart';
import 'package:askeva_app/shell/app_nav.dart';
import 'package:askeva_app/theme/app_theme.dart';
import 'package:askeva_app/widgets/common.dart' show AppTabBar;
import 'package:askeva_app/widgets/leads_table.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Sheet 4 bug 089: Leads › Leads offers Table View and Kanban View, as on the
// web, instead of a card list. The table's columns follow Lead Settings ›
// Lead Fields › "Display in Table", and it shows 10 leads a page.

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 10; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await t.pump(const Duration(milliseconds: 50));
  }
  while (t.takeException() != null) {}
}

final _fields = [
  {'fieldName': 'Name', 'fieldKey': 'name', 'displayInTable': true},
  {'fieldName': 'Mobile', 'fieldKey': 'mobile', 'displayInTable': true},
  {'fieldName': 'Company', 'fieldKey': 'company', 'displayInTable': false},
  {'fieldName': 'Source', 'fieldKey': 'source', 'displayInTable': true},
  {'fieldName': 'Assigned To', 'fieldKey': 'assigned', 'displayInTable': true},
  {'fieldName': 'Email', 'fieldKey': 'email', 'displayInTable': false},
  {'fieldName': 'Budget', 'fieldKey': 'custom_field_1', 'displayInTable': true},
];

final _leads = [
  for (var i = 1; i <= 12; i++)
    {
      '_id': 'l$i',
      'name': 'Lead $i',
      'countryCode': '91',
      'mobile': '90000000${i.toString().padLeft(2, '0')}',
      'fullMobile': '9190000000${i.toString().padLeft(2, '0')}',
      'status': i == 2 ? 'Hot' : 'New Lead',
      'isConverted': i == 3,
      'source': 'Referral',
      'assigned': 'admin@askeva.io',
      'email': 'lead$i@example.com',
      'custom_field_1': i == 1 ? '5000' : '',
      'createdAt': DateTime.utc(2026, 12, 9, 4, 30).toIso8601String(),
    },
];

void main() {
  test('columns follow "Display in Table", in the web\'s order', () {
    final cols = leadTableColumns(_fields).map((c) => c.title).toList();
    expect(cols, ['S.No', 'Name', 'Mobile', 'Status', 'Source', 'Assigned', 'Created At', 'Updated At', 'Budget']);
    // Without a configuration, the main contact columns.
    expect(leadTableColumns(const []).map((c) => c.title),
        ['S.No', 'Name', 'Mobile', 'Company', 'Status', 'Source', 'Assigned', 'Email', 'Created At', 'Updated At']);
  });

  testWidgets('Leads opens in Table View with 10 a page, and switches to Kanban View', (t) async {
    SharedPreferences.setMockInitialValues({});
    await t.binding.setSurfaceSize(const Size(430, 2400));
    addTearDown(() => t.binding.setSurfaceSize(null));

    await http.runWithClient(() async {
      await t.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: AppScope(
            services: AppServices(Session()),
            child: AppNav(current: AppRoute.leads, goTo: (_) {}, openDrawer: () {}, toast: (_) {}, child: const LeadsScreen()),
          ),
        ),
      ));
      await _settle(t);
      await t.tap(find.descendant(of: find.byType(AppTabBar), matching: find.text('Leads')));
      await _settle(t);

      expect(find.byType(LeadsTable), findsOneWidget);
      for (final h in ['S.No', 'Name', 'Mobile', 'Status', 'Source', 'Assigned', 'Created At', 'Updated At', 'Budget']) {
        expect(find.descendant(of: find.byType(LeadsTable), matching: find.text(h)), findsOneWidget, reason: '$h header');
      }
      expect(find.descendant(of: find.byType(LeadsTable), matching: find.text('Email')), findsNothing);
      expect(find.descendant(of: find.byType(LeadsTable), matching: find.text('Company')), findsNothing);

      // Page 1: leads 1–10, full mobile, the web's status text and date.
      expect(find.text('Lead 1'), findsOneWidget);
      expect(find.text('Lead 10'), findsOneWidget);
      expect(find.text('Lead 11'), findsNothing);
      expect(find.text('919000000001'), findsOneWidget);
      expect(find.text('Converted'), findsOneWidget);
      expect(find.text('Hot'), findsWidgets);
      expect(find.text('5000'), findsOneWidget);
      expect(find.text(leadTableDate('2026-12-09T04:30:00.000Z')), findsNWidgets(10));
      expect(find.textContaining('Showing 1–10 of 12'), findsOneWidget);

      // Page 2: the rest, numbered on from 11.
      await t.tap(find.text('2').last);
      await _settle(t);
      expect(find.text('Lead 11'), findsOneWidget);
      expect(find.text('Lead 1'), findsNothing);
      expect(find.descendant(of: find.byType(LeadsTable), matching: find.text('11')), findsOneWidget);

      // Kanban View replaces the table; Table View brings it back.
      await t.tap(find.byTooltip('Kanban View'));
      await _settle(t);
      expect(find.byType(LeadsTable), findsNothing);
      await t.tap(find.byTooltip('Table View'));
      await _settle(t);
      expect(find.byType(LeadsTable), findsOneWidget);
    }, () => MockClient((req) async {
          if (req.url.path.endsWith('/lead-configuration/leads')) {
            return http.Response(jsonEncode({'data': _leads, 'total': _leads.length}), 200);
          }
          if (req.url.path.endsWith('/lead-configuration')) {
            return http.Response(jsonEncode({'data': {'leadFields': _fields}}), 200);
          }
          return http.Response('{}', 200);
        }));
    while (t.takeException() != null) {}
    await t.pump(const Duration(seconds: 4));
  });
}
