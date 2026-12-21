import 'dart:convert';

import 'package:askeva_app/api/app_scope.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/screens/leads_screen.dart';
import 'package:askeva_app/shell/app_nav.dart';
import 'package:askeva_app/theme/app_theme.dart';
import 'package:askeva_app/widgets/common.dart' show AppTabBar;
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

Future<void> _tap(WidgetTester t, Finder f) async {
  await t.ensureVisible(f);
  await t.tap(f);
  await _settle(t, 4);
}

// Leads › tick 2+ › Bulk Update, as on the web: emails to assign, the
// account's own statuses (minus "New Lead"), status locked until an assignee,
// an Update Summary, and {status, assigned, assignedAgent} saved per lead.
void main() {
  testWidgets('Bulk Update matches the web', (t) async {
    SharedPreferences.setMockInitialValues({});
    await t.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final puts = <String, Map<String, dynamic>>{};
    final chatAssigns = <Map<String, dynamic>>[];

    await http.runWithClient(() async {
      await t.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: AppScope(
            services: AppServices(Session()),
            child: AppNav(current: AppRoute.dashboard, goTo: (_) {}, openDrawer: () {}, toast: (_) {}, child: const LeadsScreen()),
          ),
        ),
      ));
      await _settle(t);
      await t.tap(find.descendant(of: find.byType(AppTabBar), matching: find.text('Leads')));
      await _settle(t);

      // Checkboxes are always there; one pick already shows Bulk Update.
      expect(find.text('Select'), findsNothing);
      await _tap(t, find.byKey(const ValueKey('lead-check-l1')));
      expect(find.text('1 selected'), findsOneWidget);
      expect(find.text('Bulk Update'), findsOneWidget);
      await _tap(t, find.byKey(const ValueKey('lead-check-l2')));
      expect(find.text('2 selected'), findsOneWidget);
      await _tap(t, find.text('Bulk Update'));

      expect(find.text('Bulk Update - 2 Leads Selected'), findsOneWidget);
      expect(find.text('Change Assigned To'), findsOneWidget);
      expect(find.text('Select assigned person (required)'), findsOneWidget);
      // Status is shown but locked until an assignee is chosen.
      expect(find.text('Update Status:'), findsOneWidget);
      expect(find.text('First select an assignee'), findsOneWidget);
      expect(find.text('Please select an assignee first to enable status update'), findsOneWidget);
      expect(find.textContaining('No updates selected'), findsOneWidget);
      await _tap(t, find.byKey(const ValueKey('bulk-status')));
      expect(find.text('Contacted'), findsNothing);

      // Assignees are emails, like the web.
      await _tap(t, find.text('Select assigned person (required)'));
      await _tap(t, find.text('asha@example.com'));
      expect(find.text('Select new status (optional)'), findsOneWidget);
      expect(find.textContaining('Assigned status', findRichText: true), findsOneWidget);

      // Statuses come from Lead Settings, without "New Lead".
      await _tap(t, find.byKey(const ValueKey('bulk-status')));
      expect(find.text('New'), findsOneWidget);
      expect(find.text('Contacted'), findsOneWidget);
      expect(find.descendant(of: find.byType(BottomSheet), matching: find.text('New Lead')), findsNothing);
      await _tap(t, find.text('Contacted'));
      expect(find.textContaining('will be updated to', findRichText: true), findsOneWidget);

      await _tap(t, find.text('Apply Changes'));
      await _settle(t, 10);
      expect(puts.keys.toSet(), {'l1', 'l2'});
      for (final body in puts.values) {
        expect(body['status'], 'Contacted');
        expect(body['assigned'], 'asha@example.com');
        expect(body['assignedAgent'], 'asha@example.com');
        expect(body.containsKey('assignedTo'), isFalse);
      }
      // The lead's chat goes to the agent too, as on the web.
      expect(chatAssigns.map((b) => b['userNumber']).toSet(), {'919360474181', '919360474182'});
      expect(chatAssigns.first['agentIds'], ['a1']);
    }, () => MockClient((req) async {
          final path = req.url.path;
          if (req.method == 'PUT' && path.contains('/lead-configuration/leads/')) {
            puts[path.split('/').last] = (jsonDecode(req.body) as Map).cast<String, dynamic>();
            return http.Response('{}', 200);
          }
          if (path.endsWith('/assignagent')) {
            chatAssigns.add((jsonDecode(req.body) as Map).cast<String, dynamic>());
            return http.Response('{}', 200);
          }
          if (path.endsWith('/lead-configuration/leads')) {
            return http.Response(jsonEncode({
              'data': [
                {'_id': 'l1', 'name': 'Navi', 'countryCode': '91', 'mobile': '9360474181', 'fullMobile': '919360474181', 'status': 'New Lead'},
                {'_id': 'l2', 'name': 'Ravi', 'countryCode': '91', 'mobile': '9360474182', 'fullMobile': '919360474182', 'status': 'New Lead'},
              ],
              'total': 2,
            }), 200);
          }
          if (path.endsWith('/lead-configuration')) {
            return http.Response(jsonEncode({
              'data': {
                'leadFields': [
                  {'fieldKey': 'status', 'fieldName': 'Status', 'options': ['New Lead', 'New', 'Contacted']},
                ],
              },
            }), 200);
          }
          if (path.endsWith('/agents')) {
            return http.Response(jsonEncode({
              'data': [
                {'_id': 'a1', 'name': 'Asha', 'email': 'asha@example.com', 'role': 'agent', 'agentType': {'leads': true}, 'status': 'Active', 'active': true},
              ],
            }), 200);
          }
          return http.Response('{}', 200);
        }));
    while (t.takeException() != null) {}
    await t.pump(const Duration(seconds: 4));
  });

  testWidgets('Row ⋮ shows Edit, Send Template, Delete; header box picks the page', (t) async {
    SharedPreferences.setMockInitialValues({});
    await t.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => t.binding.setSurfaceSize(null));

    await http.runWithClient(() async {
      await t.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: AppScope(
            services: AppServices(Session()),
            child: AppNav(current: AppRoute.dashboard, goTo: (_) {}, openDrawer: () {}, toast: (_) {}, child: const LeadsScreen()),
          ),
        ),
      ));
      await _settle(t);
      await t.tap(find.descendant(of: find.byType(AppTabBar), matching: find.text('Leads')));
      await _settle(t);

      // The Action column is pinned on screen, no sideways scroll needed.
      final menu = find.byKey(const ValueKey('lead-actions-l1'));
      expect(menu, findsOneWidget);
      expect(t.getRect(menu).right, lessThanOrEqualTo(390));
      await t.tap(menu);
      await _settle(t, 12);
      expect(find.text('Edit'), findsOneWidget);
      expect(find.text('Send Template'), findsOneWidget);
      expect(find.text('Delete'), findsOneWidget);
      await t.tap(find.text('Delete'));
      await _settle(t, 12);
      expect(find.text('Are you sure you want to delete this lead?'), findsOneWidget);
      await _tap(t, find.text('No, cancel'));

      // Header checkbox selects every lead on the page; ✕ clears.
      await _tap(t, find.byKey(const ValueKey('lead-check-all')));
      expect(find.text('2 selected'), findsOneWidget);
      expect(find.text('Bulk Update'), findsOneWidget);
      await _tap(t, find.byKey(const ValueKey('leads-clear-selection')));
      expect(find.textContaining('selected'), findsNothing);
    }, () => MockClient((req) async {
          if (req.url.path.endsWith('/lead-configuration/leads')) {
            return http.Response(jsonEncode({
              'data': [
                {'_id': 'l1', 'name': 'Navi', 'countryCode': '91', 'mobile': '9360474181', 'status': 'New Lead'},
                {'_id': 'l2', 'name': 'Ravi', 'countryCode': '91', 'mobile': '9360474182', 'status': 'New Lead'},
              ],
              'total': 2,
            }), 200);
          }
          return http.Response('{}', 200);
        }));
    while (t.takeException() != null) {}
    await t.pump(const Duration(seconds: 4));
  });
}
