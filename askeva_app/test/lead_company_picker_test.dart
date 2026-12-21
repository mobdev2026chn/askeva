import 'dart:convert';

import 'package:askeva_app/api/app_scope.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/theme/app_theme.dart';
import 'package:askeva_app/widgets/leads_extra.dart';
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

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('company sheet: typing a new name offers to add it, above the nav bar', (t) async {
    t.view.physicalSize = const Size(390, 2400);
    addTearDown(t.view.resetPhysicalSize);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetDevicePixelRatio);
    t.view.padding = const FakeViewPadding(bottom: 48); // the phone navigation bar
    t.view.viewPadding = const FakeViewPadding(bottom: 48);
    addTearDown(t.view.resetViewPadding);
    addTearDown(t.view.resetPadding);

    await http.runWithClient(() async {
      await t.pumpWidget(AppScope(
        services: AppServices(Session()),
        child: MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showLeadForm(context, companies: const ['AskEva'], sources: const [], agents: const []),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ));
      await t.tap(find.text('open'));
      await _settle(t, 15);

      await t.tap(find.widgetWithText(TextField, 'Select or search company'));
      await _settle(t, 4);
      expect(find.text('Select or Add Company'), findsOneWidget);
      expect(find.text('AskEva'), findsWidgets);
      expect(find.byKey(const ValueKey('company-add-new')), findsNothing);

      await t.enterText(find.widgetWithText(TextField, 'Search or type a new company name'), 'Tunepath');
      await _settle(t, 2);
      expect(find.text('Add "Tunepath"'), findsOneWidget);
      // The add row sits above the navigation bar.
      final bottom = t.getBottomLeft(find.byKey(const ValueKey('company-add-new'))).dy;
      expect(bottom, lessThan(2400 - 48));

      await t.tap(find.byKey(const ValueKey('company-add-new')));
      for (var i = 0; i < 4; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await t.pump(const Duration(milliseconds: 100));
      }
      final err = t.takeException();
      expect(err, isNull, reason: '$err');
      expect(find.text('Select or Add Company'), findsNothing);
      expect(find.widgetWithText(TextField, 'Tunepath'), findsOneWidget);
    }, () => MockClient((req) async => http.Response(jsonEncode({}), 200)));
    while (t.takeException() != null) {}
    await t.pump(const Duration(seconds: 4));
  });
}
