import 'dart:convert';

import 'package:askeva_app/api/app_scope.dart';
import 'package:askeva_app/api/dto.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/screens/lead_detail_screen.dart';
import 'package:askeva_app/theme/app_theme.dart';
import 'package:askeva_app/widgets/list_pager.dart';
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

/// Scrolls the screen's list until [f] is built, then taps it.
Future<void> _tapIn(WidgetTester t, Finder f) async {
  await t.scrollUntilVisible(f, 300, scrollable: find.byType(Scrollable).first);
  await t.pump();
  await t.tap(f);
  await _settle(t);
}

// Customer Details › Appointments and Ticketing are paged like the web's
// tables: 10 a page, page numbers, and a page-size menu.
void main() {
  group('pager maths', () {
    test('page count and slices', () {
      expect(pagerPageCount(0, 10), 1);
      expect(pagerPageCount(43, 10), 5);
      expect(pagerPageCount(40, 10), 4);
      final items = List.generate(23, (i) => i);
      expect(pageSlice(items, 1, 10), List.generate(10, (i) => i));
      expect(pageSlice(items, 3, 10), [20, 21, 22]);
      expect(pageSlice(items, 9, 10), [20, 21, 22], reason: 'past the end: the last page');
    });

    test('page buttons collapse with ellipses', () {
      expect(pagerPages(1, 5), [1, 2, 3, 4, 5]);
      expect(pagerPages(1, 12), [1, 2, 3, 4, 5, null, 12]);
      expect(pagerPages(6, 12), [1, null, 5, 6, 7, null, 12]);
      expect(pagerPages(12, 12), [1, null, 8, 9, 10, 11, 12]);
    });
  });

  testWidgets('appointments and tickets page 10 at a time', (t) async {
    SharedPreferences.setMockInitialValues({});
    await t.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final lead = LeadDto.fromJson({'_id': 'l1', 'name': 'Madhan', 'mobile': '7904532349', 'countryCode': '91'});

    await http.runWithClient(() async {
      await t.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: AppScope(services: AppServices(Session()), child: CustomerDetailScreen(lead: lead)),
      ));
      await _settle(t);

      // 23 appointments: page 1 of 3.
      expect(find.text('Appointments (23)'), findsOneWidget);
      expect(find.text('A0000001'), findsOneWidget);
      expect(find.text('A0000011'), findsNothing);
      await t.scrollUntilVisible(find.text('Showing 1–10 of 23 appointments'), 300, scrollable: find.byType(Scrollable).first);
      expect(find.text('10 / page'), findsOneWidget);

      // Page 3 has the last three.
      await _tapIn(t, find.text('3'));
      await t.scrollUntilVisible(find.text('Showing 21–23 of 23 appointments'), 300, scrollable: find.byType(Scrollable).first);
      expect(find.text('A0000001'), findsNothing);

      // 20 a page: two pages, back on page 1.
      await _tapIn(t, find.text('10 / page'));
      await t.tap(find.text('20 / page').last);
      await _settle(t);
      await t.scrollUntilVisible(find.text('Showing 1–20 of 23 appointments'), 300, scrollable: find.byType(Scrollable).first);

      // Ticketing has its own pages.
      await t.scrollUntilVisible(find.text('Ticketing (12)'), -300, scrollable: find.byType(Scrollable).first);
      await t.tap(find.text('Ticketing (12)'));
      await _settle(t);
      await t.scrollUntilVisible(find.text('Showing 1–10 of 12 tickets'), 300, scrollable: find.byType(Scrollable).first);
      await _tapIn(t, find.byTooltip('Next page'));
      await t.scrollUntilVisible(find.text('Showing 11–12 of 12 tickets'), 300, scrollable: find.byType(Scrollable).first);
    }, () => MockClient((req) async {
          if (req.url.path.endsWith('/booking-configuration/appointments')) {
            return http.Response(jsonEncode({
              'data': [
                for (var i = 1; i <= 23; i++)
                  {'_id': 'a$i', 'appointmentNo': 'A${i.toString().padLeft(7, '0')}', 'name': 'Madhan', 'mobile': '917904532349', 'status': 'current'},
              ],
            }), 200);
          }
          if (req.url.path.endsWith('/ticketing/')) {
            return http.Response(jsonEncode({
              'data': [
                for (var i = 1; i <= 12; i++) {'_id': 't$i', 'ticketId': 'TKT-$i', 'customer': 'Madhan', 'mobile': '917904532349', 'subject': 'Issue $i'},
              ],
            }), 200);
          }
          return http.Response('{}', 200);
        }));
    while (t.takeException() != null) {}
    await t.pump(const Duration(seconds: 4));
  });
}
