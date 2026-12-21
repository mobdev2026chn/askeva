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

// Leads › Settings › Configuration › Lead Fields: the delete button on a
// custom field asks first, and the field is removed only after "Delete".
void main() {
  testWidgets('deleting a lead field asks for confirmation first', (t) async {
    SharedPreferences.setMockInitialValues({});
    await t.binding.setSurfaceSize(const Size(390, 1400));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final deleted = <String>[];
    final toasts = <String>[];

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
      expect(find.text('Id'), findsOneWidget, reason: 'the custom field is listed');

      // Cancel: nothing is deleted.
      await t.tap(find.byTooltip('Delete field'));
      await _settle(t, 4);
      expect(find.text('Delete Field'), findsOneWidget);
      expect(find.textContaining('"Id"'), findsOneWidget);
      await t.tap(find.text('Cancel'));
      await _settle(t); // past the dialog's close
      expect(find.text('Delete Field'), findsNothing);
      expect(deleted, isEmpty);

      // Delete: now it's removed.
      await t.tap(find.byTooltip('Delete field'));
      await _settle(t, 4);
      await t.tap(find.text('Delete'));
      await _settle(t);
      expect(deleted, ['custom_id']);
      expect(toasts, contains('Field removed successfully'));
    }, () => MockClient((req) async {
          final path = req.url.path;
          if (req.method == 'DELETE' && path.contains('/lead-configuration/fields/')) {
            deleted.add(Uri.decodeComponent(path.split('/').last));
            return http.Response('{"success":true}', 200);
          }
          if (path.endsWith('/lead-configuration')) {
            return http.Response(jsonEncode({
              'data': {
                'leadFields': [
                  {'fieldKey': 'name', 'fieldName': 'Name', 'fieldType': 'input', 'displayInTable': true, 'mandatory': true},
                  {'fieldKey': 'custom_id', 'fieldName': 'Id', 'fieldType': 'input', 'displayInTable': true, 'mandatory': true},
                ],
              },
            }), 200);
          }
          return http.Response('{}', 200);
        }));
    while (t.takeException() != null) {}
    await t.pump(const Duration(seconds: 4));
  });
}
