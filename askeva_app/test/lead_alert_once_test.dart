import 'dart:convert';

import 'package:askeva_app/api/app_scope.dart';
import 'package:askeva_app/api/leads_repository.dart';
import 'package:askeva_app/api/api_client.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/theme/app_theme.dart';
import 'package:askeva_app/widgets/leads_extra.dart';
import 'package:askeva_app/widgets/proto_ui.dart' show ProtoSwitch;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Sheet 4 bugs 074–076: a new lead's alerts are sent once, by the server, as
// on the web. The app used to ask the server to send them and then send the
// templates again itself, which delivered each alert twice and logged the
// app's own malformed sends as failures in Broadcast Logs.

Future<void> _settle(WidgetTester t, [int rounds = 10]) async {
  for (var i = 0; i < rounds; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await t.pump(const Duration(milliseconds: 50));
  }
  while (t.takeException() != null) {}
}

/// Records every request; alerts are configured and ON, so any client-side
/// send would show up here.
MockClient _server(List<http.Request> log) => MockClient((req) async {
      log.add(req);
      final path = req.url.path;
      if (path.endsWith('/lead-configuration/alerts')) {
        return http.Response(jsonEncode({
          'data': {
            'newLeadCreationAlert': {'active': true, 'template': {'name': 'welcome', 'language': 'en'}},
            'businessAlert': {'active': true, 'template': {'name': 'agent_alert', 'language': 'en'}},
          },
        }), 200);
      }
      if (path.endsWith('/lead-configuration') && req.method == 'GET') {
        return http.Response(jsonEncode({
          'data': {
            'leadFields': [
              {'fieldName': 'Name', 'fieldKey': 'name', 'fieldType': 'input', 'displayInTable': true, 'mandatory': true, 'order': 1},
              {'fieldName': 'Mobile', 'fieldKey': 'mobile', 'fieldType': 'input', 'displayInTable': true, 'mandatory': false, 'order': 2},
              // Hidden here so the form needs only a name and a mobile.
              {'fieldName': 'Source', 'fieldKey': 'source', 'fieldType': 'select', 'displayInTable': false, 'order': 3},
            ],
          },
        }), 200);
      }
      if (path.endsWith('/lead-configuration/leads') && req.method == 'POST') {
        return http.Response(jsonEncode({'data': {'_id': 'new1', ...jsonDecode(req.body) as Map}}), 201);
      }
      return http.Response('{}', 200);
    });

bool _isTemplateSend(http.Request r) => r.method == 'POST' && !r.url.path.endsWith('/lead-configuration/leads');

Future<void> _openNew(WidgetTester t) async {
  await t.pumpWidget(AppScope(
    services: AppServices(Session()),
    child: MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showLeadForm(context, companies: const [], sources: const [], agents: const []),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  ));
  await t.tap(find.text('open'));
  await _settle(t, 15);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('createLead posts once, with only the web\'s sendAlert, and sends no templates itself', () async {
    final log = <http.Request>[];
    await http.runWithClient(() async {
      final repo = LeadsRepository(ApiClient(Session()), Session());
      await repo.createLead({'name': 'Navi', 'countryCode': '91', 'mobile': '9360474181'}, sendAlert: true);
      await repo.createLead({'name': 'Chat', 'countryCode': '91', 'mobile': '9360474182'});
    }, () => _server(log));

    final posts = log.where((r) => r.method == 'POST').toList();
    expect(posts, hasLength(2), reason: 'one request per lead, nothing else');
    expect(log.where(_isTemplateSend), isEmpty);
    expect(log.where((r) => r.url.path.endsWith('/lead-configuration/alerts')), isEmpty, reason: 'the app no longer reads alerts to send them');

    final first = jsonDecode(posts[0].body) as Map;
    expect(first['sendAlert'], true);
    for (final k in ['send_alert', 'sendNewLeadAlert', 'isAlertEnabled']) {
      expect(first.containsKey(k), isFalse, reason: '$k is not something the web sends');
    }
    final second = jsonDecode(posts[1].body) as Map;
    expect(second.containsKey('sendAlert'), isFalse, reason: 'like the web\'s chat "Add to Leads"');
  });

  testWidgets('New Lead: the web\'s send-alert option, off by default, decides sendAlert', (t) async {
    await t.binding.setSurfaceSize(const Size(390, 1800));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final log = <http.Request>[];
    await http.runWithClient(() async {
      await _openNew(t);
      expect(find.text('Send new lead alert message to this lead'), findsOneWidget);
      expect(find.text('This will send a welcome message to the new lead using your configured template'), findsOneWidget);
      final sw = find.byType(ProtoSwitch);
      expect(t.widget<ProtoSwitch>(sw).value, isFalse);

      await t.enterText(find.widgetWithText(TextField, 'Enter Name'), 'Navi');
      await t.enterText(find.widgetWithText(TextField, 'Enter mobile number'), '9360474181');
      await t.tap(sw);
      await t.pump();
      expect(t.widget<ProtoSwitch>(sw).value, isTrue);
      await t.tap(find.text('Create Lead'));
      await _settle(t, 15);
    }, () => _server(log));

    final posts = log.where((r) => r.method == 'POST').toList();
    expect(posts, hasLength(1));
    expect(posts.single.url.path, endsWith('/lead-configuration/leads'));
    expect((jsonDecode(posts.single.body) as Map)['sendAlert'], true);
    // The web's defaults for a new lead.
    expect((jsonDecode(posts.single.body) as Map)['status'], 'New Lead');
    expect((jsonDecode(posts.single.body) as Map)['source'], 'Website');
    expect(log.where(_isTemplateSend), isEmpty);
    await t.pump(const Duration(seconds: 4));
  });
}
