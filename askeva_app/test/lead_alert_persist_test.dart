import 'dart:convert';

import 'package:askeva_app/api/app_scope.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/screens/leads_screen.dart';
import 'package:askeva_app/shell/app_nav.dart';
import 'package:askeva_app/theme/app_theme.dart';
import 'package:askeva_app/widgets/common.dart' show AppTabBar;
import 'package:askeva_app/widgets/leads_sheets.dart';
import 'package:askeva_app/widgets/proto_ui.dart';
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

// Leads › Settings › Reminders: an alert's ON/OFF is saved the web's way and
// is still the same after leaving Settings and coming back.
void main() {
  testWidgets('alert ON/OFF is kept when switching tabs', (t) async {
    SharedPreferences.setMockInitialValues({});
    await t.binding.setSurfaceSize(const Size(430, 1400));
    addTearDown(() => t.binding.setSurfaceSize(null));

    final toasts = <String>[];
    final saved = <Map<String, dynamic>>[];
    var serverIgnoresSaves = false;
    // A fake server that keeps what was saved, like the real one.
    final store = <String, dynamic>{
      // Set up on the web: a template, follow-ups and a file, currently OFF.
      'newLeadCreationAlert': {
        '_id': 'a2',
        'active': false,
        'template': {'id': 't1', 'name': 'lead_alert'},
        'formData': {'variableMappings': {'1': 'name'}, 'mobileNumber': ''},
        'fileList': [{'url': 'https://cdn.example/brochure.pdf'}],
        'followUps': [{'followUpNo': 1, 'enabled': true, 'template': {'id': 't9'}}],
      },
      // An old leftover entry the web never reads.
      'reminderConfiguration': {'active': true},
    };

    await http.runWithClient(() async {
      await t.pumpWidget(AppScope(
        services: AppServices(Session()),
        child: MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: AppNav(current: AppRoute.dashboard, goTo: (_) {}, openDrawer: () {}, toast: toasts.add, child: const LeadsScreen()),
          ),
        ),
      ));
      await _settle(t);

      Future<void> openTab(String name) async {
        await t.tap(find.descendant(of: find.byType(AppTabBar), matching: find.text(name)));
        await _settle(t, 15);
      }

      Finder alertSwitch(int i) => find.descendant(of: find.byType(LeadsSettingsView), matching: find.byType(ProtoSwitch)).at(i);
      bool isOn(int i) => t.widget<ProtoSwitch>(alertSwitch(i)).value;
      Future<void> toggle(int i) async {
        await t.tap(alertSwitch(i));
        await _settle(t, 4);
        await t.tap(find.text('Yes'));
        await _settle(t);
      }

      await openTab('Settings');
      expect(find.text('New Lead Creation Alert'), findsOneWidget);
      // As on the web: only alerts.<key>.active == true is ON.
      expect(isOn(0), isFalse, reason: 'Business Alert has no saved setting, so it is OFF (the old leftover entry is ignored)');
      expect(isOn(1), isFalse);
      expect(isOn(2), isFalse);

      // New Lead Creation Alert has the web's three follow-ups; the one set
      // on the web is ON, the next can be turned on only once it is ready.
      await t.tap(find.text('Configure templates & follow-ups ›').at(1));
      await _settle(t, 4);
      expect(find.text('Follow-ups'), findsOneWidget);
      for (final n in [1, 2, 3]) {
        expect(find.text('Follow-up $n'), findsOneWidget);
      }
      expect(find.text('Set up Follow-up 2 first'), findsOneWidget);
      await t.tap(find.text('Configure templates & follow-ups ›').at(1));
      await _settle(t, 4);

      // Turn New Lead Creation Alert ON.
      await toggle(1);
      expect(isOn(1), isTrue);
      expect(toasts, contains('New Lead Creation Alert activated successfully!'));

      // The web's request, with everything set on the web kept as it was.
      final req = saved.last;
      expect(req.keys.toSet(), {'alertType', 'alertData'});
      expect(req['alertType'], 'newLeadCreationAlert');
      final data = req['alertData'] as Map;
      expect(data['active'], isTrue);
      expect(data['template'], {'id': 't1', 'name': 'lead_alert'});
      expect(data['formData'], {'variableMappings': {'1': 'name'}, 'mobileNumber': ''});
      expect(data['fileList'], hasLength(1));
      // As on the web: all three follow-ups, the one set on the web kept.
      expect(data['followUps'], hasLength(3));
      expect((data['followUps'] as List).first, containsPair('enabled', true));
      expect((data['followUps'] as List).first['template'], {'id': 't9'});
      expect(data.containsKey('_id'), isFalse);

      // Leave Settings and come back: still ON.
      await openTab('Leads');
      expect(find.byType(LeadsSettingsView), findsNothing);
      await openTab('Settings');
      expect(isOn(1), isTrue, reason: 'New Lead Creation Alert must stay ON after switching tabs');
      expect(isOn(0), isFalse);

      // And OFF stays OFF.
      await toggle(1);
      expect(isOn(1), isFalse);
      await openTab('Dashboard');
      await openTab('Settings');
      expect(isOn(1), isFalse);

      // If the server doesn't keep a change, the app says so straight away
      // and shows what the server has, instead of flipping later.
      // An alert with no template can't be switched on: it would send nothing.
      await t.tap(alertSwitch(0));
      await _settle(t, 4);
      expect(find.text('Yes'), findsNothing);
      expect(isOn(0), isFalse);
      expect(toasts, contains('Please select a template first'));

      serverIgnoresSaves = true;
      await toggle(1);
      expect(isOn(1), isFalse);
      expect(find.textContaining("Couldn't save New Lead Creation Alert: the server kept it OFF"), findsOneWidget);
    }, () => MockClient((req) async {
          final path = req.url.path;
          if (path.endsWith('/lead-configuration/alerts')) {
            if (req.method == 'GET') return http.Response(jsonEncode({'success': true, 'data': store}), 200);
            if (req.method == 'PUT') {
              final body = (jsonDecode(req.body) as Map).cast<String, dynamic>();
              saved.add(body);
              if (!serverIgnoresSaves) store[body['alertType'] as String] = body['alertData'];
              return http.Response('{"success":true}', 200);
            }
          }
          return http.Response('{}', 200);
        }));
    while (t.takeException() != null) {}
    await t.pump(const Duration(seconds: 4));
  });
}
