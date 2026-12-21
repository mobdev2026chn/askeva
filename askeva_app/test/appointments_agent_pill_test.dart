import 'dart:convert';

import 'package:askeva_app/api/app_scope.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/screens/appointments_screen.dart';
import 'package:askeva_app/shell/app_nav.dart';
import 'package:askeva_app/theme/app_theme.dart';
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

// Appointments: the "All Agents" filter in the header is on the Dashboard
// only, not on Bookings or Payments.
void main() {
  testWidgets('agent filter shows on the Dashboard only', (t) async {
    SharedPreferences.setMockInitialValues({});
    await t.binding.setSurfaceSize(const Size(390, 900));
    addTearDown(() => t.binding.setSurfaceSize(null));

    await http.runWithClient(() async {
      await t.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: AppScope(
            services: AppServices(Session()),
            child: AppNav(
              current: AppRoute.appointments,
              goTo: (_) {},
              openDrawer: () {},
              toast: (_) {},
              child: const AppointmentsScreen(),
            ),
          ),
        ),
      ));
      await _settle(t, 15);
      expect(find.text('All Agents'), findsOneWidget, reason: 'Dashboard has the agent filter');

      await t.tap(find.text('Bookings'));
      await _settle(t, 10);
      expect(find.text('All Agents'), findsNothing);

      await t.tap(find.text('Payments'));
      await _settle(t, 10);
      expect(find.text('All Agents'), findsNothing);

      await t.tap(find.text('Dashboard'));
      await _settle(t, 10);
      expect(find.text('All Agents'), findsOneWidget);
    }, () => MockClient((req) async {
          final path = req.url.path;
          if (path.endsWith('/booking-configuration/appointments')) return http.Response(jsonEncode({'data': []}), 200);
          if (path.endsWith('/agents')) return http.Response(jsonEncode({'data': []}), 200);
          return http.Response('{}', 200);
        }));
    while (t.takeException() != null) {}
    await t.pump(const Duration(seconds: 4));
  });
}
