import 'package:askeva_app/api/app_scope.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/shell/app_nav.dart';
import 'package:askeva_app/shell/app_sidebar.dart';
import 'package:askeva_app/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('opening the drawer scrolls the current page’s item into view', (t) async {
    SharedPreferences.setMockInitialValues({});
    t.view.physicalSize = const Size(390, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final session = Session()
      ..token = 't'
      ..role = 'client';
    await t.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: AppScope(
        services: AppServices(session),
        child: Scaffold(drawer: AppSidebar(current: AppRoute.settings, onSelect: (_) {}, onLogout: () {}), body: const SizedBox()),
      ),
    ));
    t.state<ScaffoldState>(find.byType(Scaffold)).openDrawer();
    for (var i = 0; i < 30; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
    while (t.takeException() != null) {}
    final item = find.text(AppRoute.settings.label).last;
    final y = t.getRect(item);
    expect(y.top >= 0 && y.bottom <= 640, isTrue, reason: 'Settings item at $y');
  });
}
