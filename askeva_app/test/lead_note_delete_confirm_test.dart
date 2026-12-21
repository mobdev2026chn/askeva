import 'dart:convert';

import 'package:askeva_app/api/app_scope.dart';
import 'package:askeva_app/api/dto.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/theme/app_theme.dart';
import 'package:askeva_app/widgets/leads_extra.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

// Deleting a lead note asks first; it is deleted only after "Yes".
void main() {
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('com.llfbandit.record/messages'), (_) async => null);
  });

  testWidgets('note delete needs a Yes', (t) async {
    SharedPreferences.setMockInitialValues({});
    await t.binding.setSurfaceSize(const Size(390, 1600));
    addTearDown(() => t.binding.setSurfaceSize(null));
    var deletes = 0;

    await http.runWithClient(() async {
      final lead = LeadDto.fromJson({'_id': 'l1', 'name': 'Navi', 'mobile': '9360474181', 'status': 'New Lead'});
      await t.pumpWidget(AppScope(
        services: AppServices(Session()),
        child: MaterialApp(
          theme: AppTheme.light,
          home: Builder(builder: (c) => Scaffold(body: Center(child: TextButton(onPressed: () => showNotesSheet(c, lead), child: const Text('open'))))),
        ),
      ));
      await t.tap(find.text('open'));
      await _settle(t);

      final bin = find.byTooltip('Delete note');
      expect(bin, findsWidgets);
      // Press the bin (its own handler; the test layout tucks it under the sheet edge).
      void pressBin() => t.widget<IconButton>(find.ancestor(of: bin.first, matching: find.byType(IconButton)).first).onPressed!();
      pressBin();
      await _settle(t, 6);
      expect(find.text('Are you sure to delete this note?'), findsOneWidget);
      await t.tap(find.text('No'));
      await _settle(t, 6);
      expect(deletes, 0, reason: 'No keeps the note');

      pressBin();
      await _settle(t, 6);
      await t.tap(find.text('Yes'));
      await _settle(t, 6);
      expect(deletes, 1, reason: 'Yes deletes it');
    }, () => MockClient((req) async {
          if (req.method == 'DELETE' && req.url.path.contains('/notes/')) {
            deletes++;
            return http.Response('{}', 200);
          }
          if (req.url.path.endsWith('/leads/l1/notes')) {
            return http.Response(jsonEncode({
              'data': [
                {'_id': 'n1', 'type': 'text', 'content': 'test', 'createdAt': '2026-12-09T09:16:00Z'},
              ],
            }), 200);
          }
          return http.Response('{}', 200);
        }));
    while (t.takeException() != null) {}
    await t.pump(const Duration(seconds: 4));
  });
}
