import 'dart:convert';

import 'package:askeva_app/api/api_client.dart';
import 'package:askeva_app/api/compose_retrigger.dart';
import 'package:askeva_app/api/reports_repository.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/shell/nav_access.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

// Reports › Trigger, as on my.askeva.io: POST /users/triggerStatus
// {value, item}, then Compose Message sends to those contacts again.
void main() {
  group('ComposeRetrigger', () {
    test('reads the trigger reply', () {
      final r = ComposeRetrigger.fromResponse({
        'data': [
          {'data': {'to': '916383000001', 'status': 'read'}},
          {'data': {'to': '916383000002'}},
          {'data': {}},
          'junk',
        ],
        'groups': ['retrigger-CAMP-88489'],
        'attributesMap': {'name': 'Name'},
        'requestPayload': {'value': 'read', 'item': 'CAMP-88489'},
      }, value: 'read', campaignId: 'CAMP-88489');
      expect(r.numbers, ['916383000001', '916383000002']);
      expect(r.groups, ['retrigger-CAMP-88489']);
      expect(r.csv, isNull);
      expect(r.attributesMap, {'name': 'Name'});
      expect(r.label, 'Read');
      expect(r.payload, {'flag': true, 'type': 'read', 'prevCampaignId': 'CAMP-88489'});
    });

    test('falls back to what was sent; no groups means none', () {
      final r = ComposeRetrigger.fromResponse({'data': [], 'csv': 'https://files/x.csv'}, value: 'failed', campaignId: 'CAMP-1');
      expect(r.numbers, isEmpty);
      expect(r.groups, isNull);
      expect(r.csv, 'https://files/x.csv');
      expect(r.payload, {'flag': true, 'type': 'failed', 'prevCampaignId': 'CAMP-1'});
      expect(ComposeRetrigger.fromResponse('oops', value: 'read', campaignId: 'X').numbers, isEmpty);
    });

    test("the web's Broadcast Logs rule: chat / notify / send campaigns can't be re-triggered", () {
      expect(ComposeRetrigger.canRetrigger('CAMP-88489'), isTrue);
      expect(ComposeRetrigger.canRetrigger('lead-campaign'), isTrue);
      expect(ComposeRetrigger.canRetrigger('service-send-dec-26'), isFalse);
      expect(ComposeRetrigger.canRetrigger('chat-send'), isFalse);
      expect(ComposeRetrigger.canRetrigger('Live-Chat-1'), isFalse);
      expect(ComposeRetrigger.canRetrigger('order-notify'), isFalse);
    });

    test('templates with {{variables}} are not offered', () {
      expect(ComposeRetrigger.templateAllowed('Hello there'), isTrue);
      expect(ComposeRetrigger.templateAllowed('Hi {{1}}, your order'), isFalse);
      expect(ComposeRetrigger.templateAllowed('Hi {{ name }}'), isFalse);
    });
  });

  test("NavAccess.canCreate follows the web's canCreate", () {
    Session withPerms(Map<String, dynamic>? perms) => Session()..userRole = {'role': 'staff', 'permissions': ?perms};
    expect(NavAccess.canCreate(Session(), 'broadcastLogs'), isTrue); // no role loaded
    expect(NavAccess.canCreate(withPerms({}), 'broadcastLogs'), isTrue); // no permissions = full
    expect(NavAccess.canCreate(withPerms({'broadcastLogs': {'fullAccess': true}}), 'broadcastLogs'), isTrue);
    expect(NavAccess.canCreate(withPerms({'broadcastLogs': {'createAndView': true}}), 'broadcastLogs'), isTrue);
    expect(NavAccess.canCreate(withPerms({'scheduleLogs': {'onlySchedule': true}}), 'scheduleLogs'), isTrue);
    expect(NavAccess.canCreate(withPerms({'broadcastLogs': {'viewOnlyAccess': true}}), 'broadcastLogs'), isFalse);
    expect(NavAccess.canCreate(withPerms({'dashboard': {'fullAccess': true}}), 'broadcastLogs'), isFalse);
  });

  test('triggerStatus posts {value, item} to /users/triggerStatus', () async {
    late http.Request sent;
    final client = MockClient((req) async {
      sent = req;
      return http.Response(jsonEncode({'data': [{'data': {'to': '911234567890'}}]}), 200);
    });
    await http.runWithClient(() async {
      final session = Session();
      final r = await ReportsRepository(ApiClient(session), session).triggerStatus('CAMP-88489', 'delivered');
      expect(sent.method, 'POST');
      expect(sent.url.path, endsWith('/v1/users/triggerStatus'));
      expect(jsonDecode(sent.body), {'value': 'delivered', 'item': 'CAMP-88489'});
      expect(r.numbers, ['911234567890']);
      expect(r.type, 'delivered');
    }, () => client);
  });

  group('campaign lists never show made-up campaigns', () {
    Future<T> withServer<T>(Future<http.Response> Function(http.Request) handler, Future<T> Function(ReportsRepository) body) =>
        http.runWithClient(() {
          final session = Session();
          return body(ReportsRepository(ApiClient(session), session));
        }, () => MockClient(handler));

    test('Broadcast Logs: an empty answer is an empty list', () async {
      final list = await withServer((req) async => http.Response('[]', 200), (repo) => repo.fetchBroadcastCampaigns());
      expect(list, isEmpty);
    });

    test('Broadcast Logs: asks /users/campaigns first (the web endpoint)', () async {
      final asked = <String>[];
      final list = await withServer((req) async {
        asked.add(req.url.path);
        if (req.url.path.endsWith('/users/campaigns')) {
          return http.Response(jsonEncode([
            {'_id': 'CAMP-88489', 'publishedTime': '2026-12-09T06:33:00.000Z', 'tagetUsers': 1, 'status': 'Completed'},
          ]), 200);
        }
        return http.Response('[]', 200);
      }, (repo) => repo.fetchBroadcastCampaigns());
      expect(asked.first, endsWith('/v1/users/campaigns'));
      expect(list.map((c) => c.id), ['CAMP-88489']);
    });

    test('Broadcast Logs: when nothing answers, it reports the error', () async {
      await expectLater(
        withServer((req) async => http.Response('{"message":"Server down"}', 500), (repo) => repo.fetchBroadcastCampaigns()),
        throwsA(isA<ApiException>()),
      );
    });

    test('API Logs and Schedule Reports: empty answers are empty lists', () async {
      expect(await withServer((req) async => http.Response('[]', 200), (repo) => repo.fetchApiLogsCampaigns()), isEmpty);
      expect(await withServer((req) async => http.Response('[]', 200), (repo) => repo.fetchScheduleCampaigns()), isEmpty);
    });
  });
}
