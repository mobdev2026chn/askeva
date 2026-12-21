import 'dart:convert';

import 'package:askeva_app/api/app_scope.dart';
import 'package:askeva_app/api/dto.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/screens/appointments_screen.dart';
import 'package:askeva_app/screens/leads_screen.dart';
import 'package:askeva_app/shell/app_nav.dart';
import 'package:askeva_app/theme/app_theme.dart';
import 'package:askeva_app/widgets/appointment_sheets.dart' show bookingFormOrder;
import 'package:askeva_app/widgets/common.dart' show AppTabBar;
import 'package:askeva_app/widgets/dashboard_sheets.dart' show kNotificationUnreadCount;
import 'package:askeva_app/widgets/leads_extra.dart' show formSelect;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Sheet 4 bugs 069–073, 077 and 078.

Future<void> _settle(WidgetTester t, [int rounds = 10]) async {
  for (var i = 0; i < rounds; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await t.pump(const Duration(milliseconds: 50));
  }
  while (t.takeException() != null) {}
}

Widget _app(Widget child, AppRoute route) => MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(
        body: AppScope(
          services: AppServices(Session()),
          child: AppNav(current: route, goTo: (_) {}, openDrawer: () {}, toast: (_) {}, child: child),
        ),
      ),
    );

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('078: New Appointment follows the Booking Form order, payment last', () {
    final order = bookingFormOrder([
      {'fieldKey': 'mobile'},
      {'fieldKey': 'name'},
      {'fieldKey': 'payment'},
      {'fieldKey': 'custom_book'},
      {'fieldKey': 'department'},
      {'fieldKey': 'bio', 'displayInForm': false},
      {'fieldKey': 'age'},
    ]);
    expect(order.take(4), ['mobile', 'name', 'custom_book', 'department']);
    expect(order, isNot(contains('bio')), reason: 'switched off in the Booking Form');
    expect(order.last, 'payment');
    for (final k in ['manager', 'appointmentDate', 'timing']) {
      expect(order, contains(k), reason: '$k is always needed to book');
    }
  });

  testWidgets('071: an empty dropdown still opens and says "No data"', (t) async {
    String? picked;
    await t.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 300,
            child: formSelect<String>(value: null, placeholder: 'Select Product', options: const [], onChanged: (v) => picked = v),
          ),
        ),
      ),
    ));
    await t.tap(find.text('Select Product'));
    await t.pumpAndSettle();
    expect(find.text('No data'), findsOneWidget);
    await t.tap(find.text('No data'));
    await t.pumpAndSettle();
    expect(picked, isNull);
  });

  testWidgets('072 + 073: converted leads can\'t be dragged in Kanban; the bell opens notifications', (t) async {
    await t.binding.setSurfaceSize(const Size(430, 1400));
    addTearDown(() => t.binding.setSurfaceSize(null));
    kNotificationUnreadCount.value = 5;
    addTearDown(() => kNotificationUnreadCount.value = 0);

    await http.runWithClient(() async {
      await t.pumpWidget(_app(const LeadsScreen(), AppRoute.leads));
      await _settle(t);

      // 073: the red count sits over the bell; tapping it opens the panel.
      // The badge ignores taps, so this lands on the bell beneath it.
      await t.tap(find.text('5'), warnIfMissed: false);
      await _settle(t);
      expect(find.text('Mark all read'), findsWidgets);
      await t.tapAt(const Offset(10, 1390));
      await _settle(t);

      // 072
      await t.tap(find.descendant(of: find.byType(AppTabBar), matching: find.text('Leads')));
      await _settle(t);
      await t.tap(find.byTooltip('Kanban View'));
      await _settle(t);
      Finder card(String name) => find.ancestor(of: find.text(name), matching: find.byType(Draggable<LeadDto>));
      expect(card('Open Lead'), findsWidgets);
      expect(card('Bought Lead'), findsNothing, reason: 'a converted lead is not draggable');
    }, () => MockClient((req) async {
          if (req.url.path.endsWith('/lead-configuration/leads')) {
            return http.Response(jsonEncode({
              'data': [
                {'_id': 'a', 'name': 'Open Lead', 'mobile': '9000000001', 'status': 'New Lead'},
                {'_id': 'b', 'name': 'Bought Lead', 'mobile': '9000000002', 'status': 'Hot', 'isConverted': true},
              ],
              'total': 2,
            }), 200);
          }
          return http.Response('{}', 200);
        }));
    await t.pump(const Duration(seconds: 4));
  });

  testWidgets('069 + 070 + 077: department status and Action column; web alert templates load', (t) async {
    await t.binding.setSurfaceSize(const Size(430, 1600));
    addTearDown(() => t.binding.setSurfaceSize(null));

    await http.runWithClient(() async {
      await t.pumpWidget(_app(const AppointmentsScreen(), AppRoute.appointments));
      await _settle(t, 15);
      await t.tap(find.descendant(of: find.byType(AppTabBar), matching: find.text('Settings')));
      await _settle(t, 15);

      // 077: New Booking's saved template shows when the card is opened.
      await t.tap(find.text('Configure templates & follow-ups').first);
      await _settle(t, 10);
      expect(find.text('booking_confirmed'), findsOneWidget);
      expect(find.text('Change Template'), findsOneWidget);

      // 069 + 070
      await t.tap(find.text('Departments'));
      await _settle(t, 10);
      expect(find.text('Action'), findsOneWidget);
      expect(find.text('In Use'), findsNWidgets(2));
      expect(find.text('Not Used'), findsOneWidget);
      final buttons = t.widgetList<IconButton>(find.widgetWithIcon(IconButton, Icons.delete_outline_rounded)).toList();
      expect(buttons, hasLength(3));
      expect(buttons.where((b) => b.onPressed == null), hasLength(2), reason: 'in-use departments can\'t be deleted');
    }, () => MockClient((req) async {
          final path = req.url.path;
          if (path.endsWith('/booking-configuration/notifications/New%20Booking') || path.endsWith('/booking-configuration/notifications/New Booking')) {
            if (req.url.queryParameters['type'] == 'user') {
              return http.Response(jsonEncode({
                'data': {
                  'cardType': 'New Booking',
                  'preliminaryMessage': {
                    'template': {'id': 't1', 'name': 'booking_confirmed', 'category': 'UTILITY', 'language': 'en', 'components': []},
                    'variables': {},
                  },
                },
              }), 200);
            }
          }
          if (path.endsWith('/booking-configuration')) {
            return http.Response(jsonEncode({
              'data': {
                'departmentOptions': ['General', 'Dental', 'Spare'],
                'departmentInUse': {'General': true, 'Dental': true, 'Spare': false},
              },
            }), 200);
          }
          return http.Response('{}', 200);
        }));
    await t.pump(const Duration(seconds: 4));
  });
}
