import 'dart:convert';

import 'package:askeva_app/api/app_scope.dart';
import 'package:askeva_app/api/chat_lead.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/screens/conversation_screen.dart';
import 'package:askeva_app/shell/app_nav.dart';
import 'package:askeva_app/widgets/conversation_profile_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _contact = {
  'contactName': 'Navi K',
  'email': 'navi@example.com',
  'company': 'Acme',
  'tags': ['vip', 'hot'],
};

const _agents = [
  {'name': 'Owner', 'email': 'owner@example.com', 'role': 'superadmin', 'active': true, 'agentType': {'leads': true}},
  {'name': 'Asha', 'email': 'asha@example.com', 'role': 'agent', 'active': true, 'agentType': {'leads': true}},
  {'name': 'Off', 'email': 'off@example.com', 'role': 'agent', 'active': false, 'agentType': {'leads': true}},
  {'name': 'Chat only', 'email': 'chat@example.com', 'role': 'agent', 'active': true, 'agentType': {'chatAgent': true}},
];

/// The server: no existing lead, the contact above, round robin on. Records
/// every lead the app creates into [created].
MockClient _server(List<Map<String, dynamic>> created) => MockClient((req) async {
      final path = req.url.path;
      if (path.endsWith('/lead-configuration/leads')) {
        if (req.method == 'POST') {
          created.add((jsonDecode(req.body) as Map).cast<String, dynamic>());
          return http.Response(jsonEncode({'data': {'_id': 'new'}}), 200);
        }
        return http.Response(jsonEncode({'data': [], 'total': 0}), 200);
      }
      if (path.endsWith('/contacts/searchByNumber')) return http.Response(jsonEncode({'contact': _contact}), 200);
      if (path.endsWith('/lead-configuration')) {
        return http.Response(jsonEncode({'data': {'assignmentMode': {'roundRobin': true}}}), 200);
      }
      if (path.endsWith('/agents')) return http.Response(jsonEncode({'data': _agents}), 200);
      return http.Response('{}', 200);
    });

Future<void> _settle(WidgetTester t, [int rounds = 15]) async {
  for (var i = 0; i < rounds; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await t.pump(const Duration(milliseconds: 50));
  }
  while (t.takeException() != null) {}
}

void _expectChatSyncLead(Map<String, dynamic> lead) {
  expect(lead['source'], 'Chat-Sync');
  expect(lead['status'], 'New Lead');
  expect(lead['name'], 'Navi');
  expect(lead['countryCode'], '91');
  expect(lead['mobile'], '9360474181');
  expect(lead['fullMobile'], '919360474181');
  expect(lead['email'], 'navi@example.com');
  expect(lead['company'], 'Acme');
  expect(lead['tags'], ['vip', 'hot']);
  expect(lead['description'], 'Created from WhatsApp contact: Navi');
  expect(DateTime.tryParse('${lead['leadDate']}'), isNotNull);
  // Round robin: the first active leads agent, never the superadmin.
  expect(lead['assigned'], 'asha@example.com');
  expect(lead['assignedAgent'], 'asha@example.com');
}

// A lead created from a chat — ⋮ "Add to Leads" or the Profile's Lead Status
// "Add to Leads" — is saved the way the web's Live Chat saves it, with source
// "Chat-Sync". Before, the app saved only name, number and status, so the
// Leads list showed no source for it.
void main() {
  group('splitChatNumber (the web\'s split)', () {
    test('country code + 10-digit mobile', () {
      expect(splitChatNumber('919360474181'), ('91', '9360474181'));
      expect(splitChatNumber('+91 93604 74181'), ('91', '9360474181'));
      expect(splitChatNumber('14155550123'), ('1', '4155550123'));
      expect(splitChatNumber('9719360474181'), ('971', '9360474181'));
    });

    test('10 digits or fewer is an Indian mobile', () {
      expect(splitChatNumber('9360474181'), ('91', '9360474181'));
      expect(splitChatNumber('9198765432'), ('91', '9198765432'));
    });
  });

  group('chatLeadBody', () {
    test('matches the web\'s chat lead', () {
      final b = chatLeadBody(
        name: 'Navi',
        number: '919360474181',
        contact: _contact,
        assignee: 'asha@example.com',
        now: DateTime.utc(2026, 12, 11, 4, 30),
      );
      expect(b['leadDate'], '2026-12-11T04:30:00.000Z');
      expect(b['leadValue'], 0);
      _expectChatSyncLead(b);
    });

    test('no chat name: the contact name, then the number', () {
      expect(chatLeadBody(name: '', number: '919360474181', contact: _contact)['name'], 'Navi K');
      expect(chatLeadBody(name: '+91 93604 74181', number: '919360474181', contact: _contact)['name'], 'Navi K');
      final bare = chatLeadBody(name: '', number: '919360474181');
      expect(bare['name'], '919360474181');
      expect(bare['description'], 'Created from WhatsApp contact: 919360474181');
      expect(bare['email'], '');
      expect(bare['tags'], isEmpty);
      expect(bare['assigned'], '');
    });

    test('tag objects become their names', () {
      final b = chatLeadBody(name: 'Navi', number: '919360474181', contact: {
        'tags': [
          {'name': 'vip'},
          'hot',
          '',
        ],
      });
      expect(b['tags'], ['vip', 'hot']);
    });
  });

  test('chatLeadAgents: active leads agents with an email, not the superadmin', () {
    expect(chatLeadAgents(_agents.map((a) => Map<String, dynamic>.from(a)).toList()).map((a) => a['email']), ['asha@example.com']);
  });

  test('a 10-digit mobile starting with 91 keeps all its digits', () async {
    final created = <Map<String, dynamic>>[];
    await http.runWithClient(() async {
      final leads = AppServices(Session()).leads;
      await leads.createLead({'name': 'A', 'countryCode': '91', 'mobile': '9198765432'}, sendAlert: false);
      await leads.createLead({'name': 'B', 'countryCode': '91', 'mobile': '919198765432'}, sendAlert: false);
      await leads.createLead({'name': 'C', 'countryCode': '91', 'mobile': '9360474181'}, sendAlert: false);
    }, () => _server(created));
    expect(created.map((l) => l['mobile']), ['9198765432', '9198765432', '9360474181']);
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    // The chat's voice recorder (record plugin).
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('com.llfbandit.record/messages'), (_) async => null);
  });

  testWidgets('chat ⋮ "Add to Leads" saves source Chat-Sync', (t) async {
    await t.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final created = <Map<String, dynamic>>[];

    await http.runWithClient(() async {
      await t.pumpWidget(MaterialApp(
        home: AppScope(
          services: AppServices(Session()),
          child: AppNav(
            current: AppRoute.dashboard,
            goTo: (_) {},
            openDrawer: () {},
            toast: (_) {},
            child: const ConversationScreen(name: 'Navi', number: '919360474181'),
          ),
        ),
      ));
      await _settle(t);
      await t.tap(find.byIcon(Icons.more_vert_rounded));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      await t.tap(find.text('Add to Leads'));
      await _settle(t);

      expect(created, hasLength(1));
      _expectChatSyncLead(created.single);

      // Now a lead: the menu no longer offers it. (Wait out the toast — 3s,
      // then a 300ms slide — which sits over the ⋮ button.)
      await t.pump(const Duration(seconds: 4));
      await t.pump(const Duration(milliseconds: 500));
      await t.pump(const Duration(milliseconds: 500));
      await t.tap(find.byIcon(Icons.more_vert_rounded));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(find.text('Labels'), findsOneWidget, reason: 'the menu is open');
      expect(find.text('Add to Leads'), findsNothing);
    }, () => _server(created));
    while (t.takeException() != null) {}
    await t.pump(const Duration(seconds: 4));
  });

  testWidgets('Profile › Lead Status "Add to Leads" creates the lead', (t) async {
    await t.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final created = <Map<String, dynamic>>[];

    await http.runWithClient(() async {
      // As in the app, AppScope sits above the navigator the sheet opens on.
      await t.pumpWidget(AppScope(
        services: AppServices(Session()),
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showConversationProfile(context, name: 'Navi', number: '919360474181'),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ));
      await t.tap(find.text('open'));
      await _settle(t, 25);
      // Lead Status sits in the Status Details section.
      await t.ensureVisible(find.text('Status Details'));
      await t.tap(find.text('Status Details'));
      await _settle(t, 5);

      final pill = find.text('Add to Leads');
      expect(pill, findsOneWidget);
      await t.ensureVisible(pill);
      await t.tap(pill);
      await _settle(t);

      expect(created, hasLength(1));
      _expectChatSyncLead(created.single);
      expect(find.text('Add to Leads'), findsNothing);
      expect(find.text('New Lead'), findsOneWidget);
    }, () => _server(created));
    while (t.takeException() != null) {}
    await t.pump(const Duration(seconds: 4));
  });
}
