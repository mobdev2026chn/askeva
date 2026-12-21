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

Finder _removeBtn(String opt) => find.bySemanticsLabel('Remove $opt');

// Leads › Settings › Configuration › Dropdown Fields: removing an option asks
// first, and it's removed only after "Yes, delete it", as on the web.
void main() {
  test('built-in statuses are the web\'s five', () {
    expect(kBuiltInLeadStatuses, ['New Lead', 'Hot', 'Warm', 'Cold', 'Invalid']);
    expect(isBuiltInLeadStatus('status', 'Hot'), isTrue);
    expect(isBuiltInLeadStatus('status', 'test'), isFalse);
    expect(isBuiltInLeadStatus('source', 'Hot'), isFalse, reason: 'only the Status list has built-ins');
  });

  testWidgets('removing a dropdown option needs confirmation', (t) async {
    SharedPreferences.setMockInitialValues({});
    await t.binding.setSurfaceSize(const Size(390, 1400));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final semantics = t.ensureSemantics();
    final fieldUpdates = <String, Object?>{};
    final statusDeletes = <String>[];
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
      await t.tap(find.text('Dropdown Fields'));
      await _settle(t, 4);
      expect(find.text('Referral'), findsOneWidget);

      // Cancel keeps the option and saves nothing.
      await t.tap(_removeBtn('Referral'));
      await _settle(t, 4);
      expect(find.text('Are you sure you want to delete "Referral"?'), findsOneWidget);
      expect(find.text('This action cannot be undone.'), findsOneWidget);
      expect(find.text('Yes, delete it'), findsOneWidget);
      await t.tap(find.text('Cancel'));
      await _settle(t);
      expect(find.text('Yes, delete it'), findsNothing);
      expect(find.text('Referral'), findsOneWidget);
      expect(fieldUpdates, isEmpty);

      // Yes, delete it: the option goes.
      await t.tap(_removeBtn('Referral'));
      await _settle(t, 4);
      await t.tap(find.text('Yes, delete it'));
      await _settle(t);
      expect(fieldUpdates['source'], ['Website', 'Social Media']);
      expect(find.text('Referral'), findsNothing);
      expect(toasts, contains('Option deleted successfully'));

      // A built-in status can't be removed: no popup, nothing sent.
      await t.pump(const Duration(seconds: 4));
      await _settle(t, 4);
      expect(_removeBtn('Hot'), findsNothing);
      await t.tap(find.bySemanticsLabel('Built-in statuses cannot be deleted').first);
      await _settle(t, 4);
      expect(find.text('Yes, delete it'), findsNothing);
      expect(toasts, contains('Built-in statuses cannot be deleted'));

      // A custom status goes through the web's status endpoint.
      await t.tap(_removeBtn('test'));
      await _settle(t, 4);
      expect(find.textContaining('blocked if any lead currently uses this status'), findsOneWidget);
      await t.tap(find.text('Yes, delete it'));
      await _settle(t);
      expect(statusDeletes, ['test']);
      expect(fieldUpdates.containsKey('status'), isFalse);
      expect(find.text('test'), findsNothing);
      expect(toasts, contains('Status "test" deleted successfully'));
    }, () => MockClient((req) async {
          final path = req.url.path;
          if (req.method == 'DELETE' && path.contains('/lead-configuration/options/status/')) {
            statusDeletes.add(Uri.decodeComponent(path.split('/').last));
            return http.Response(jsonEncode({
              'data': {'options': ['New Lead', 'Hot', 'Warm']},
            }), 200);
          }
          if (req.method == 'PUT' && path.contains('/lead-configuration/fields/')) {
            fieldUpdates[Uri.decodeComponent(path.split('/').last)] = (jsonDecode(req.body) as Map)['options'];
            return http.Response('{"success":true}', 200);
          }
          if (path.endsWith('/lead-configuration')) {
            return http.Response(jsonEncode({
              'data': {
                'leadFields': [
                  {'fieldKey': 'status', 'fieldName': 'Status', 'fieldType': 'select', 'options': ['New Lead', 'Hot', 'Warm', 'test']},
                  {'fieldKey': 'source', 'fieldName': 'Source', 'fieldType': 'select', 'options': ['Website', 'Referral', 'Social Media']},
                ],
              },
            }), 200);
          }
          return http.Response('{}', 200);
        }));
    while (t.takeException() != null) {}
    await t.pump(const Duration(seconds: 4));
    semantics.dispose();
  });
}
