import 'dart:convert';

import 'package:askeva_app/api/app_scope.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/screens/contacts_screen.dart';
import 'package:askeva_app/shell/app_nav.dart';
import 'package:askeva_app/theme/app_theme.dart';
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

/// Opens Contacts › Opt-out with the server answering [unsubscribed] and
/// [blocked] (null: that endpoint fails).
Future<void> _openOptOut(WidgetTester t, {required List<Map<String, dynamic>> unsubscribed, List<Map<String, dynamic>>? blocked}) async {
  await t.binding.setSurfaceSize(const Size(430, 900));
  addTearDown(() => t.binding.setSurfaceSize(null));
  await http.runWithClient(() async {
    await t.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(
        body: AppScope(
          services: AppServices(Session()),
          child: AppNav(current: AppRoute.dashboard, goTo: (_) {}, openDrawer: () {}, toast: (_) {}, child: const ContactsScreen()),
        ),
      ),
    ));
    await _settle(t);
    await t.tap(find.text('Opt-out'));
    await _settle(t);
  }, () => MockClient((req) async {
        if (req.url.path.endsWith('/users/unsubscribed')) return http.Response(jsonEncode({'data': unsubscribed}), 200);
        if (req.url.path.endsWith('/users/blocked-contacts')) {
          return blocked == null ? http.Response('{"message":"Not found"}', 404) : http.Response(jsonEncode({'data': blocked}), 200);
        }
        return http.Response('{}', 200);
      }));
}

// Contacts › Opt-out › Blocked lists what the web's Blocked tab lists
// (GET /users/blocked-contacts). It used to pick blocked contacts out of the
// unsubscribed list, so a contact blocked without unsubscribing never showed.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('blocked contacts come from the blocked list', (t) async {
    await _openOptOut(t, unsubscribed: [
      {'profileName': 'Ravi', 'contactNumber': '919000000001', 'unsubscribed': true, 'isBlocked': false},
    ], blocked: [
      {'profileName': 'Akash', 'contactNumber': '917994032756', 'lastMessageTime': '2026-11-24T06:30:00.000Z'},
    ]);

    // Unsubscribed tab: unchanged.
    expect(find.text('1 unsubscribed'), findsOneWidget);
    expect(find.text('Ravi'), findsOneWidget);
    expect(find.text('Akash'), findsNothing);

    await t.tap(find.text('Blocked'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    expect(find.text('1 blocked'), findsOneWidget);
    expect(find.text('Akash'), findsOneWidget);
    expect(find.textContaining('917994032756'), findsWidgets);
    expect(find.text('Ravi'), findsNothing);
    await t.pump(const Duration(seconds: 4));
  });

  testWidgets('if the blocked list fails, blocked ones in the unsubscribed list still show', (t) async {
    await _openOptOut(t, unsubscribed: [
      {'profileName': 'Ravi', 'contactNumber': '919000000001', 'unsubscribed': true, 'isBlocked': false},
      {'profileName': 'Meena', 'contactNumber': '919000000002', 'unsubscribed': true, 'isBlocked': true},
    ]);
    expect(find.text('1 unsubscribed'), findsOneWidget);
    await t.tap(find.text('Blocked'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    expect(find.text('1 blocked'), findsOneWidget);
    expect(find.text('Meena'), findsOneWidget);
    await t.pump(const Duration(seconds: 4));
  });
}
