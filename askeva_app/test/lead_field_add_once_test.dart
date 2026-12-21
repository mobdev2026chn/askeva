import 'dart:convert';

import 'package:askeva_app/api/app_scope.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/shell/app_nav.dart';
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

// Leads › Settings › Configuration › Lead Fields › Add: one submission makes
// one field. Tapping Add again while it saves does nothing, and — as on the
// web — a name that already exists is refused ("Field already exists").
void main() {
  test('customLeadFieldKey matches the web\'s key', () {
    expect(customLeadFieldKey('testingggg'), 'custom_testingggg');
    expect(customLeadFieldKey('  Lead Rating  '), 'custom_lead_rating');
    expect(customLeadFieldKey('Pin   Code'), 'custom_pin_code');
  });

  testWidgets('Dropdown field: one Add, one field', (t) async {
    SharedPreferences.setMockInitialValues({});
    await t.binding.setSurfaceSize(const Size(390, 1400));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final created = <Map<String, dynamic>>[];
    final toasts = <String>[];
    final fields = <Map<String, dynamic>>[
      {'fieldKey': 'name', 'fieldName': 'Name', 'fieldType': 'input', 'displayInTable': true, 'mandatory': true},
    ];

    await http.runWithClient(() async {
      await t.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: AppScope(
            services: AppServices(Session()),
            child: AppNav(
              current: AppRoute.dashboard,
              goTo: (_) {},
              openDrawer: () {},
              toast: toasts.add,
              child: const LeadsSettingsView(tab: 1),
            ),
          ),
        ),
      ));
      await _settle(t, 15);

      await t.enterText(find.widgetWithText(TextField, 'Custom field name'), 'testingggg');
      await t.tap(find.text('Input').first); // the type picker, above the list
      await _settle(t, 4);
      await t.tap(find.text('Dropdown').last);
      await _settle(t, 4);

      // Two quick taps while the first is still saving.
      await t.tap(find.text('Add'));
      await t.pump();
      await t.tap(find.text('Add'), warnIfMissed: false);
      await _settle(t, 15);

      expect(created, hasLength(1));
      expect(created.single['fieldName'], 'testingggg');
      expect(created.single['fieldType'], 'select');
      expect(created.single['options'], isEmpty);
      expect(toasts, contains('Custom field added successfully'));
      expect(find.text('testingggg'), findsOneWidget);

      // The same name again: refused, nothing sent.
      await t.enterText(find.widgetWithText(TextField, 'Custom field name'), 'Testingggg ');
      await t.tap(find.text('Add'));
      await _settle(t, 6);
      expect(created, hasLength(1));
      expect(toasts.last, 'Field already exists');
      expect(find.text('testingggg'), findsOneWidget);
    }, () => MockClient((req) async {
          final path = req.url.path;
          if (req.method == 'POST' && path.endsWith('/lead-configuration/fields')) {
            // A slow save, so a second tap lands while it's in flight.
            await Future<void>.delayed(const Duration(milliseconds: 150));
            final body = (jsonDecode(req.body) as Map).cast<String, dynamic>();
            created.add(body);
            fields.add({...body, 'fieldKey': customLeadFieldKey(body['fieldName'].toString())});
            return http.Response('{"success":true}', 200);
          }
          if (path.endsWith('/lead-configuration')) {
            return http.Response(jsonEncode({'data': {'leadFields': fields}}), 200);
          }
          return http.Response('{}', 200);
        }));
    while (t.takeException() != null) {}
    await t.pump(const Duration(seconds: 4));
  });
}
