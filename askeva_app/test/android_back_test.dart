import 'package:askeva_app/api/app_scope.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/shell/app_nav.dart';
import 'package:askeva_app/shell/app_shell.dart';
import 'package:askeva_app/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // Ask_Eva-228: Android Back on any module closed the app; it should return
  // to the Dashboard, and only Back from the Dashboard leaves the app.
  testWidgets('Back goes to the Dashboard first, then leaves the app', (t) async {
    final systemCalls = <String>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      systemCalls.add(call.method);
      return null;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

    await t.pumpWidget(AppScope(
      services: AppServices(Session()),
      child: MaterialApp(theme: AppTheme.light, home: const AppShell()),
    ));
    await t.pump(const Duration(milliseconds: 300));

    AppRoute current() => t.widget<AppNav>(find.byType(AppNav)).current;
    void drain() {
      while (t.takeException() != null) {} // offline loads / test-font overflow noise
    }

    drain();
    expect(current(), AppRoute.dashboard);

    t.widget<AppNav>(find.byType(AppNav)).goTo(AppRoute.contacts);
    await t.pump(const Duration(milliseconds: 300));
    drain();
    expect(current(), AppRoute.contacts);

    await t.binding.handlePopRoute(); // Android Back
    await t.pump(const Duration(milliseconds: 300));
    drain();
    expect(current(), AppRoute.dashboard, reason: 'Back from a module returns to the Dashboard');
    expect(systemCalls, isNot(contains('SystemNavigator.pop')), reason: 'the app must stay open');

    await t.binding.handlePopRoute(); // Back again, on the Dashboard
    await t.pump(const Duration(milliseconds: 300));
    drain();
    expect(systemCalls, contains('SystemNavigator.pop'), reason: 'Back from the Dashboard leaves the app');
  });
}
