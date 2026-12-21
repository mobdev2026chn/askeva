import 'dart:convert';

import 'package:askeva_app/api/app_scope.dart';
import 'package:askeva_app/api/dto.dart';
import 'package:askeva_app/api/lead_phone_match.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/screens/conversation_screen.dart';
import 'package:askeva_app/shell/app_nav.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

LeadDto _lead(Map<String, dynamic> j) => LeadDto.fromJson({'_id': 'l1', 'name': 'Navi', ...j});

/// Opens the chat with [number], answering the leads search with [leads],
/// then opens the ⋮ menu. Returns the leads searches the screen made.
Future<List<String>> _openMenu(WidgetTester t, String number, List<Map<String, dynamic>> leads) async {
  final searches = <String>[];
  await http.runWithClient(() async {
    await t.pumpWidget(MaterialApp(
      home: AppScope(
        services: AppServices(Session()),
        child: AppNav(
          current: AppRoute.dashboard,
          goTo: (_) {},
          openDrawer: () {},
          toast: (_) {},
          child: ConversationScreen(name: 'Navi', number: number),
        ),
      ),
    ));
    for (var i = 0; i < 15; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump(const Duration(milliseconds: 50));
    }
  }, () => MockClient((req) async {
        if (req.url.path.endsWith('/lead-configuration/leads')) {
          final q = req.url.queryParameters['q'] ?? '';
          searches.add(q);
          final hits = leads.where((l) => '${l['countryCode'] ?? ''}${l['mobile']}'.contains(q)).toList();
          return http.Response(jsonEncode({'data': hits, 'total': hits.length}), 200);
        }
        return http.Response('{}', 200);
      }));
  while (t.takeException() != null) {}
  await t.tap(find.byIcon(Icons.more_vert_rounded));
  await t.pump();
  await t.pump(const Duration(milliseconds: 400));
  return searches;
}

// Chats › ⋮: "Add to Leads" is offered only for contacts that aren't a lead
// yet — the same test the Profile sheet's "Lead Status" uses. Before, a lead
// saved as 91 + 9360474181 wasn't recognised for chat 919360474181.
void main() {
  group('leadMatchesPhone', () {
    test('country code + mobile is the chat number', () {
      expect(leadMatchesPhone(_lead({'countryCode': '91', 'mobile': '9360474181'}), '919360474181'), isTrue);
      expect(leadMatchesPhone(_lead({'countryCode': '+91', 'mobile': '93604 74181'}), '+91 93604 74181'), isTrue);
    });

    test('a lead saved with the full number, or fullMobile, matches', () {
      expect(leadMatchesPhone(_lead({'mobile': '919360474181'}), '919360474181'), isTrue);
      expect(leadMatchesPhone(_lead({'countryCode': '', 'mobile': '9360474181', 'fullMobile': '919360474181'}), '919360474181'), isTrue);
    });

    test('other numbers do not match', () {
      expect(leadMatchesPhone(_lead({'countryCode': '91', 'mobile': '9360474182'}), '919360474181'), isFalse);
      expect(leadMatchesPhone(_lead({'countryCode': '91', 'mobile': ''}), '919360474181'), isFalse);
      expect(leadMatchesPhone(_lead({'countryCode': '91', 'mobile': '9360474181'}), ''), isFalse);
    });

    test('search uses the last 10 digits', () {
      expect(leadSearchDigits('+91 93604 74181'), '9360474181');
      expect(leadSearchDigits('9360474181'), '9360474181');
    });
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    // The chat's voice recorder (record plugin).
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('com.llfbandit.record/messages'), (_) async => null);
  });

  testWidgets('a contact that is already a lead has no "Add to Leads"', (t) async {
    await t.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final searches = await _openMenu(t, '919360474181', [
      {'_id': 'l1', 'name': 'Navi', 'countryCode': '91', 'mobile': '9360474181', 'status': 'New Lead'},
    ]);
    expect(searches, contains('9360474181'), reason: 'found by its last 10 digits');
    expect(find.text('Labels'), findsOneWidget, reason: 'the menu is open');
    expect(find.text('Add to Leads'), findsNothing);
    await t.pump(const Duration(seconds: 4));
  });

  testWidgets('a contact that is not a lead still gets "Add to Leads"', (t) async {
    await t.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await _openMenu(t, '919360474181', [
      {'_id': 'l2', 'name': 'Someone else', 'countryCode': '91', 'mobile': '9000000000', 'status': 'New Lead'},
    ]);
    expect(find.text('Labels'), findsOneWidget, reason: 'the menu is open');
    expect(find.text('Add to Leads'), findsOneWidget);
    await t.pump(const Duration(seconds: 4));
  });
}
