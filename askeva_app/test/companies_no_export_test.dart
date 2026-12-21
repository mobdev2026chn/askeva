import 'dart:convert';

import 'package:askeva_app/api/app_scope.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/screens/leads_screen.dart';
import 'package:askeva_app/shell/app_nav.dart';
import 'package:askeva_app/theme/app_theme.dart';
import 'package:askeva_app/widgets/common.dart' show AppTabBar;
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

// Leads › Companies has the web's tools only (Import Customers, refresh) —
// no Export, which the web doesn't offer there. Leads and Customers keep it.
void main() {
  testWidgets('Companies has no Export; Customers still does', (t) async {
    SharedPreferences.setMockInitialValues({});
    await t.binding.setSurfaceSize(const Size(430, 900));
    addTearDown(() => t.binding.setSurfaceSize(null));

    await http.runWithClient(() async {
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

      await t.tap(find.text('Companies'));
      await _settle(t);
      expect(find.text('Search companies'), findsOneWidget);
      expect(find.text('Import Customers'), findsOneWidget);
      expect(find.text('Export'), findsNothing);

      await t.tap(find.text('Customers'));
      await _settle(t);
      expect(find.text('Export'), findsOneWidget);
    }, () => MockClient((req) async {
          if (req.url.path.endsWith('/lead-configuration/leads')) {
            return http.Response(jsonEncode({
              'data': [
                {'_id': 'l1', 'name': 'Madhan', 'mobile': '7904532349', 'status': 'Converted', 'isConverted': true},
              ],
              'total': 1,
            }), 200);
          }
          return http.Response('{}', 200);
        }));
    while (t.takeException() != null) {}
    await t.pump(const Duration(seconds: 4));
  });
}
