import 'dart:convert';

import 'package:askeva_app/api/app_scope.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/widgets/leads_extra.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

// New Lead › Lead Source lists what my.askeva.io lists: the sources set in
// Lead Settings (or the web's Website / Referral / Social Media) — no
// app-only "Manual", and no preset "Business Card".
void main() {
  test('leadSourceOptions', () {
    expect(leadSourceOptions(['Website', 'Referral', 'Social Media'], null), ['Website', 'Referral', 'Social Media']);
    expect(leadSourceOptions([], ''), kWebDefaultLeadSources);
    expect(leadSourceOptions(['Website'], 'Business Card'), ['Website', 'Business Card'], reason: "an existing lead keeps its own source");
    expect(leadSourceOptions(['Website'], 'Website'), ['Website']);
  });

  Future<void> openForm(WidgetTester t, {required List<String> configured}) async {
    SharedPreferences.setMockInitialValues({});
    await t.binding.setSurfaceSize(const Size(390, 1400));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final client = MockClient((req) async {
      if (req.url.path.endsWith('/lead-configuration')) {
        return http.Response(jsonEncode({
          'data': {
            'leadFields': [
              {'fieldName': 'Name', 'fieldKey': 'name', 'fieldType': 'input', 'displayInTable': true, 'mandatory': true},
              {'fieldName': 'Source', 'fieldKey': 'source', 'fieldType': 'select', 'displayInTable': true, 'mandatory': false, 'options': configured},
            ],
          },
        }), 200);
      }
      return http.Response('[]', 200);
    });
    await http.runWithClient(() async {
      await t.pumpWidget(AppScope(
        services: AppServices(Session()),
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showLeadForm(context, companies: const [], sources: const ['Import', 'Manual'], agents: const []),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ));
      await t.tap(find.text('open'));
      for (var i = 0; i < 20; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await t.pump(const Duration(milliseconds: 50));
      }
    }, () => client);
    while (t.takeException() != null) {}
  }

  testWidgets('New Lead: the configured sources only, nothing preselected', (t) async {
    await openForm(t, configured: ['Website', 'Referral', 'Social Media']);
    expect(find.text('Lead Source *'), findsOneWidget);
    expect(find.text('Select source'), findsOneWidget, reason: 'no preset source');

    await t.tap(find.text('Select source'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    final items = t.widgetList<PopupMenuItem<String>>(find.byType(PopupMenuItem<String>)).map((i) => i.value).toList();
    expect(items, ['Website', 'Referral', 'Social Media']);
  });

  testWidgets("New Lead: no sources in Lead Settings → the web's three", (t) async {
    await openForm(t, configured: []);
    await t.tap(find.text('Select source'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    final items = t.widgetList<PopupMenuItem<String>>(find.byType(PopupMenuItem<String>)).map((i) => i.value).toList();
    expect(items, kWebDefaultLeadSources);
  });
}
