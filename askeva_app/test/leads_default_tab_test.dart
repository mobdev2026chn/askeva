import 'package:askeva_app/api/app_scope.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/screens/leads_screen.dart';
import 'package:askeva_app/shell/app_nav.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Opening Leads lands on its Dashboard; someone without the Dashboard (a
// leads agent) lands on the Leads list instead.
void main() {
  Future<void> open(WidgetTester t, Session session) async {
    SharedPreferences.setMockInitialValues({});
    await t.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await http.runWithClient(() async {
      await t.pumpWidget(AppScope(
        services: AppServices(session),
        child: MaterialApp(
          home: AppNav(current: AppRoute.leads, goTo: (_) {}, openDrawer: () {}, toast: (_) {}, child: const Scaffold(body: LeadsScreen())),
        ),
      ));
      for (var i = 0; i < 15; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await t.pump(const Duration(milliseconds: 50));
      }
    }, () => MockClient((_) async => http.Response('[]', 200)));
    while (t.takeException() != null) {}
  }

  testWidgets('Leads opens on the Dashboard', (t) async {
    await open(t, Session());
    expect(find.text('Overview'), findsOneWidget);
    expect(find.text('Performance'), findsOneWidget);
    expect(find.text('Companies'), findsNothing);
    await t.pump(const Duration(seconds: 4)); // toasts time out
  });

  testWidgets('a leads agent, who has no Dashboard, opens on the Leads list', (t) async {
    final session = Session()..userRole = {'role': 'agent', 'agentType': {'leads': true}};
    await open(t, session);
    expect(find.text('Overview'), findsNothing);
    expect(find.text('Companies'), findsOneWidget);
    await t.pump(const Duration(seconds: 4));
  });
}
