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

// Leads › Settings › Quick Reply › ✏️: the edit is saved (PUT the reply's
// _id with {title, message}, as the web) and the list shows the new text.
void main() {
  testWidgets('editing a quick reply saves and shows the change', (t) async {
    SharedPreferences.setMockInitialValues({});
    await t.binding.setSurfaceSize(const Size(390, 900));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final replies = [
      {'_id': 'q1', 'title': 'test', 'message': 'test'},
      {'_id': 'q2', 'title': 'test', 'message': 'test'},
    ];
    final puts = <String, Map<String, dynamic>>{};
    final putHeaders = <Map<String, String>>[];
    final toasts = <String>[];

    await http.runWithClient(() async {
      await t.pumpWidget(AppScope(
        // A signed-in session has room/user ids; the quick-reply calls must
        // still go out with the web's headers only.
        services: AppServices(Session()
          ..roomId = 'room-1'
          ..userId = 'user-1'),
        child: MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: AppNav(current: AppRoute.dashboard, goTo: (_) {}, openDrawer: () {}, toast: toasts.add, child: const LeadsScreen()),
          ),
        ),
      ));
      await _settle(t);
      await t.tap(find.descendant(of: find.byType(AppTabBar), matching: find.text('Settings')));
      await _settle(t);
      final chip = find.text('Quick Reply');
      await t.ensureVisible(chip.first);
      await t.tap(chip.first);
      await _settle(t);

      await t.tap(find.byTooltip('Edit').first);
      await _settle(t, 6);
      expect(find.text('Edit Quick Reply'), findsOneWidget);
      final fields = find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField));
      await t.enterText(fields.at(0), 'Greeting');
      await t.enterText(fields.at(1), 'Hello there!');
      await t.tap(find.text('Save changes'));
      await _settle(t, 12);

      expect(puts.keys, ['q1']);
      expect(puts['q1'], {'title': 'Greeting', 'message': 'Hello there!'});
      // With the app's extra headers the server said "Quick reply not found".
      expect(putHeaders.single.keys.map((k) => k.toLowerCase()), isNot(contains('x-room-id')));
      expect(putHeaders.single.keys.map((k) => k.toLowerCase()), isNot(contains('x-user-id')));
      expect(find.text('Greeting'), findsOneWidget, reason: 'the list shows the edit');
      expect(find.text('Hello there!'), findsOneWidget);
      expect(toasts, contains('Quick reply updated successfully'));
    }, () => MockClient((req) async {
          final path = req.url.path;
          if (path.contains('/lead-configuration/quick-replies')) {
            if (req.method == 'PUT') {
              final id = path.split('/').last;
              final body = (jsonDecode(req.body) as Map).cast<String, dynamic>();
              puts[id] = body;
              putHeaders.add(req.headers);
              final i = replies.indexWhere((r) => r['_id'] == id);
              replies[i] = {'_id': id, ...body};
              return http.Response(jsonEncode({'success': true}), 200);
            }
            return http.Response(jsonEncode({'success': true, 'data': replies}), 200);
          }
          return http.Response('{}', 200);
        }));
    while (t.takeException() != null) {}
    await t.pump(const Duration(seconds: 4));
  });
}
