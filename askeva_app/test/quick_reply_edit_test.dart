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

/// Opens Leads › Settings › Quick Reply against a server holding [replies]
/// (as sent by the server). Records every quick-reply request into [reqs].
Future<void> _open(WidgetTester t, List<String> toasts) async {
  await t.pumpWidget(MaterialApp(
    theme: AppTheme.light,
    home: Scaffold(
      body: AppScope(
        services: AppServices(Session()),
        child: AppNav(current: AppRoute.dashboard, goTo: (_) {}, openDrawer: () {}, toast: toasts.add, child: const LeadsSettingsView(tab: 3)),
      ),
    ),
  ));
  await _settle(t, 15);
}

MockClient _server(List<Map<String, dynamic>> replies, List<String> reqs) => MockClient((req) async {
      final path = req.url.path;
      if (!path.contains('/quick-replies')) return http.Response('{}', 200);
      reqs.add('${req.method} ${req.url.path}');
      if (req.method == 'PUT') {
        final id = Uri.decodeComponent(path.split('/').last);
        final b = jsonDecode(req.body) as Map;
        final i = replies.indexWhere((r) => (r['_id'] is Map ? r['_id'][r'$oid'] : r['_id']) == id);
        if (i < 0) return http.Response(jsonEncode({'message': 'Quick reply not found'}), 404);
        replies[i] = {...replies[i], 'title': b['title'], 'message': b['message']};
        return http.Response(jsonEncode({'success': true}), 200);
      }
      if (req.method == 'POST') {
        final b = (jsonDecode(req.body) as Map).cast<String, dynamic>();
        replies.add({'_id': 'new${replies.length}', ...b});
        return http.Response(jsonEncode({'success': true}), 200);
      }
      return http.Response(jsonEncode({'success': true, 'data': replies}), 200);
    });

Future<void> _editFirst(WidgetTester t, String title, String message) async {
  await t.tap(find.byTooltip('Edit').first);
  await _settle(t, 6);
  await t.enterText(find.byType(TextField).at(0), title);
  await t.enterText(find.byType(TextField).at(1), message);
  await t.pump();
  await t.tap(find.text('Save changes'));
  await _settle(t, 15);
}

// Leads › Settings › Quick Reply › Edit saves the change to the same reply,
// as on the web (PUT /quick-replies/{_id}). The server can send the id as a
// raw database id {"$oid": …}; the app read that as "{$oid: …}" and the edit
// never reached the reply.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('quickReplyId reads every id form', () {
    expect(quickReplyId({'_id': '64a1'}), '64a1');
    expect(quickReplyId({'_id': {r'$oid': '64a1'}}), '64a1');
    expect(quickReplyId({'id': '64a1'}), '64a1');
    expect(quickReplyId({'title': 'no id'}), '');
  });

  testWidgets('edit a reply whose id is {"\$oid": …}: updated in place', (t) async {
    await t.binding.setSurfaceSize(const Size(390, 900));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final toasts = <String>[];
    final reqs = <String>[];
    final replies = <Map<String, dynamic>>[
      {'_id': {r'$oid': '64a1f1a2b3c4d5e6f7a8b9c0'}, 'title': 'test', 'message': 'test'},
    ];
    await http.runWithClient(() async {
      await _open(t, toasts);
      await _editFirst(t, 'Greeting', 'Hello, how can we help?');

      expect(reqs, contains('PUT /v1/lead-configuration/quick-replies/64a1f1a2b3c4d5e6f7a8b9c0'));
      expect(reqs.where((r) => r.startsWith('POST')), isEmpty, reason: 'an edit never adds a new reply');
      expect(replies, hasLength(1));
      expect(find.text('Greeting'), findsOneWidget);
      expect(find.text('Hello, how can we help?'), findsOneWidget);
      expect(find.text('test'), findsNothing);
      expect(toasts, contains('Quick reply updated successfully'));
    }, () => _server(replies, reqs));
    while (t.takeException() != null) {}
    await t.pump(const Duration(seconds: 4));
  });

  testWidgets('a reply without an id is not duplicated by Edit', (t) async {
    await t.binding.setSurfaceSize(const Size(390, 900));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final toasts = <String>[];
    final reqs = <String>[];
    final replies = <Map<String, dynamic>>[
      {'title': 'test', 'message': 'test'},
    ];
    await http.runWithClient(() async {
      await _open(t, toasts);
      await _editFirst(t, 'Greeting', 'Hi');

      expect(reqs.where((r) => r != 'GET /v1/lead-configuration/quick-replies'), isEmpty);
      expect(replies, hasLength(1));
      expect(toasts.last, "Couldn't update this quick reply. Refresh and try again.");
    }, () => _server(replies, reqs));
    while (t.takeException() != null) {}
    await t.pump(const Duration(seconds: 4));
  });

  testWidgets('empty title or message: asks for both, saves nothing', (t) async {
    await t.binding.setSurfaceSize(const Size(390, 900));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final toasts = <String>[];
    final reqs = <String>[];
    final replies = <Map<String, dynamic>>[
      {'_id': 'q1', 'title': 'test', 'message': 'test'},
    ];
    await http.runWithClient(() async {
      await _open(t, toasts);
      await _editFirst(t, '', 'Hi');
      expect(toasts.last, 'Title and message are required');
      expect(find.text('Save changes'), findsOneWidget, reason: 'the dialog stays open');
      expect(reqs.where((r) => r.startsWith('PUT')), isEmpty);
    }, () => _server(replies, reqs));
    while (t.takeException() != null) {}
    await t.pump(const Duration(seconds: 4));
  });
}
