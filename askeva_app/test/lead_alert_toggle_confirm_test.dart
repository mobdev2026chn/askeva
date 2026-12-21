import 'dart:convert';

import 'package:askeva_app/api/app_scope.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/shell/app_nav.dart';
import 'package:askeva_app/theme/app_theme.dart';
import 'package:askeva_app/widgets/leads_sheets.dart';
import 'package:askeva_app/widgets/proto_ui.dart';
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

// Leads › Settings › Reminders: turning an alert ON asks first too, as on the
// web, and a message confirms each change.
void main() {
  testWidgets('alerts ask before turning on and off', (t) async {
    SharedPreferences.setMockInitialValues({});
    await t.binding.setSurfaceSize(const Size(390, 1400));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final saved = <Map<String, dynamic>>[];
    final toasts = <String>[];
    var failSaves = false;
    // A fake server that keeps what was saved, like the real one.
    final store = <String, dynamic>{
      'businessAlert': {'active': false, 'template': {'_id': 't1', 'name': 'biz_alert'}},
    };

    await http.runWithClient(() async {
      await t.pumpWidget(AppScope(
        services: AppServices(Session()),
        child: MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: AppNav(
              current: AppRoute.dashboard,
              goTo: (_) {},
              openDrawer: () {},
              toast: toasts.add,
              child: const LeadsSettingsView(),
            ),
          ),
        ),
      ));
      await _settle(t, 15);

      // Business Alert starts OFF (saved that way).
      final bizSwitch = find.byType(ProtoSwitch).first;
      bool bizOn() => t.widget<ProtoSwitch>(bizSwitch).value;
      expect(bizOn(), isFalse);

      // Turning ON asks first; "No" leaves it off and saves nothing.
      await t.tap(bizSwitch);
      await _settle(t, 4);
      expect(find.text('Confirm Change'), findsOneWidget);
      expect(find.text('Are you sure you want to turn ON this alert?'), findsOneWidget);
      await t.tap(find.text('No'));
      await _settle(t);
      expect(bizOn(), isFalse);
      expect(saved, isEmpty);

      // "Yes" turns it on, saves, and says so.
      await t.tap(bizSwitch);
      await _settle(t, 4);
      await t.tap(find.text('Yes'));
      await _settle(t);
      expect(bizOn(), isTrue);
      expect(saved.last['alertData']['active'], isTrue);
      expect(toasts, contains('Business Alert activated successfully!'));

      // Turning OFF asks too.
      await t.tap(bizSwitch);
      await _settle(t, 4);
      expect(find.text('Are you sure you want to turn OFF this alert?'), findsOneWidget);
      await t.tap(find.text('Yes'));
      await _settle(t);
      expect(bizOn(), isFalse);
      expect(saved.last['alertData']['active'], isFalse);
      expect(toasts, contains('Business Alert deactivated successfully!'));

      // If saving fails, the switch goes back and says so.
      failSaves = true;
      await t.tap(bizSwitch);
      await _settle(t, 4);
      await t.tap(find.text('Yes'));
      await _settle(t);
      expect(bizOn(), isFalse);
      expect(toasts, contains('Failed to activate Business Alert'));
    }, () => MockClient((req) async {
          final path = req.url.path;
          // Every way the app saves an alert fails while [failSaves] is on.
          if (failSaves && req.method != 'GET' && path.contains('/lead-configuration/alerts')) {
            return http.Response('{"message":"down"}', 500);
          }
          if (path.endsWith('/lead-configuration/alerts')) {
            if (req.method == 'GET') {
              return http.Response(jsonEncode({'data': store}), 200);
            }
            final body = (jsonDecode(req.body) as Map).cast<String, dynamic>();
            saved.add(body);
            store[body['alertType'] as String] = body['alertData'];
            return http.Response('{"success":true}', 200);
          }
          return http.Response('{}', 200);
        }));
    while (t.takeException() != null) {}
    await t.pump(const Duration(seconds: 4));
  });
}
