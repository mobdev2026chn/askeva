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

String _day(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

Map<String, dynamic> _apt(String id, String name, DateTime day) => {
      '_id': id,
      'appointmentNo': id,
      'name': name,
      'appointmentDate': _day(day),
      'timing': '10:00 - 10:15',
      'manager': 'admin',
      'status': 'pending',
    };

// Appointments › Bookings › Appointments: the date strip opens on today, so
// only today's appointments show, as on the web.
void main() {
  testWidgets('the list starts on today\'s appointments', (t) async {
    SharedPreferences.setMockInitialValues({});
    await t.binding.setSurfaceSize(const Size(390, 1200));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final now = DateTime.now();
    final other = now.add(const Duration(days: 2));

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
      await t.tap(find.text('Bookings'));
      await _settle(t, 10);
      await t.tap(find.text('Appointments').last);
      await _settle(t, 10);

      // Opens on today.
      expect(find.text('Today One'), findsOneWidget);
      expect(find.text('Today Two'), findsOneWidget);
      expect(find.text('Later Visit'), findsNothing, reason: 'not today');

      // Strip off: every appointment.
      final toggle = find.byIcon(Icons.calendar_today_outlined).first;
      await t.tap(toggle);
      await _settle(t, 6);
      expect(find.text('Later Visit'), findsOneWidget);
      expect(find.text('Today One'), findsOneWidget);

      // Strip on again: back to today.
      await t.tap(toggle);
      await _settle(t, 6);
      expect(find.text('Later Visit'), findsNothing);
      expect(find.text('Today One'), findsOneWidget);
    }, () => MockClient((req) async {
          final path = req.url.path;
          if (path.endsWith('/booking-configuration/appointments')) {
            return http.Response(jsonEncode({
              'data': [_apt('A1', 'Today One', now), _apt('A2', 'Today Two', now), _apt('A3', 'Later Visit', other)],
            }), 200);
          }
          if (path.endsWith('/agents')) return http.Response(jsonEncode({'data': []}), 200);
          return http.Response('{}', 200);
        }));
    while (t.takeException() != null) {}
    await t.pump(const Duration(seconds: 4));
  });
}
