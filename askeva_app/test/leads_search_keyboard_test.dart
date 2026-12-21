import 'dart:async';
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

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 10; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await t.pump(const Duration(milliseconds: 50));
  }
  while (t.takeException() != null) {}
}

const _leads = [
  {'_id': 'l1', 'name': 'test', 'mobile': '6374095193', 'status': 'New Lead', 'source': 'Referral'},
  {'_id': 'l2', 'name': 'Madhan', 'mobile': '7904532349', 'status': 'Hot'},
];

// Typing in Leads › Leads search must not close the keyboard: the search
// reloads the list from the server, and while it loads the old list (with
// the search box) stays on screen instead of a loading skeleton.
void main() {
  testWidgets('search box keeps focus and keyboard while results load', (t) async {
    SharedPreferences.setMockInitialValues({});
    await t.binding.setSurfaceSize(const Size(430, 900));
    addTearDown(() => t.binding.setSurfaceSize(null));

    // Searches wait on this until the test releases them.
    var gate = Completer<void>();
    final queries = <String>[];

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
      expect(find.text('2 leads'), findsOneWidget);

      final field = find.byType(EditableText);
      expect(field, findsOneWidget);
      await t.showKeyboard(field);
      final editState = t.state<EditableTextState>(field);

      // Type one character at a time, the way a user does, without tapping
      // the box again between characters.
      for (final text in ['6', '63', '637']) {
        t.testTextInput.enterText(text);
        await t.pump();
        // Past the 400 ms debounce: the search request is now in flight.
        await t.pump(const Duration(milliseconds: 450));
        await _settle(t);

        expect(find.byType(EditableText), findsOneWidget, reason: 'search box removed while "$text" loads');
        expect(t.state<EditableTextState>(find.byType(EditableText)), same(editState),
            reason: 'search box rebuilt while "$text" loads');
        expect(editState.widget.focusNode.hasFocus, isTrue, reason: 'focus lost while "$text" loads');
        expect(t.testTextInput.isVisible, isTrue, reason: 'keyboard closed while "$text" loads');
        expect(t.testTextInput.hasAnyClients, isTrue);

        gate.complete();
        gate = Completer<void>();
        await _settle(t);
        expect(editState.widget.focusNode.hasFocus, isTrue, reason: 'focus lost after "$text" results');
        expect(t.testTextInput.isVisible, isTrue, reason: 'keyboard closed after "$text" results');
      }

      expect(queries.last, '637');
      expect(find.text('1 leads'), findsOneWidget);
      expect(find.text('test'), findsOneWidget);
      expect(find.text('Madhan'), findsNothing);
      expect(find.byType(EditableText), findsOneWidget);
      expect(t.state<EditableTextState>(find.byType(EditableText)).textEditingValue.text, '637');
    }, () => MockClient((req) async {
          if (req.url.path.endsWith('/lead-configuration/leads')) {
            final q = req.url.queryParameters['q'] ?? '';
            if (q.isNotEmpty) {
              queries.add(q);
              await gate.future;
            }
            final rows = _leads.where((l) => q.isEmpty || (l['mobile'] as String).contains(q)).toList();
            return http.Response(jsonEncode({'data': rows, 'total': rows.length}), 200);
          }
          return http.Response('{}', 200);
        }));
    while (t.takeException() != null) {}
    await t.pump(const Duration(seconds: 4));
  });
}
