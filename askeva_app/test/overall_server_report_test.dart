import 'dart:convert';

import 'package:askeva_app/api/api_client.dart';
import 'package:askeva_app/api/reports_repository.dart';
import 'package:askeva_app/api/session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

// The Delivery Chart's Download Report asks the server for the web's report
// (with the Reply column); the app-built CSV is only a fallback and has a
// Reply column too.
void main() {
  BroadcastCampaign camp(String id) => BroadcastCampaign(
        id: id,
        campaignName: id,
        publishedTime: '',
        submitted: 1,
        failedUsers: 0,
        sent: 1,
        delivered: 1,
        read: 1,
        replied: 1,
        status: 'Completed',
      );

  const csv = 'S. No,WABA Number,Status,Reason,Reply\n1,917000000000,read,,Yes please\n';

  test('posts the campaigns and dates to the tab\'s report and keeps the CSV', () async {
    final calls = <(String, Map)>[];
    final client = MockClient((req) async {
      calls.add((req.url.path, jsonDecode(req.body) as Map));
      return http.Response.bytes(utf8.encode(csv), 200, headers: {'content-type': 'text/csv'});
    });
    await http.runWithClient(() async {
      final session = Session();
      final repo = ReportsRepository(ApiClient(session), session);
      final got = await repo.fetchServerOverallReportCsv(
        tab: 0,
        campaigns: [camp('c1'), camp('c2')],
        start: DateTime(2026, 12, 9),
        end: DateTime(2026, 12, 16),
      );
      expect(got, csv);
      expect(calls.single.$1, endsWith('/users/globalcampaignreport'));
      expect(calls.single.$2, {
        'startDate': '2026-12-09',
        'endDate': '2026-12-16',
        'campaignIds': ['c1', 'c2'],
        'reportType': 'detailed',
      });

      calls.clear();
      await repo.fetchServerOverallReportCsv(tab: 1, campaigns: [camp('a')], start: DateTime(2026), end: DateTime(2026));
      expect(calls.single.$1, endsWith('/users/globalapilogsreport'));
      calls.clear();
      await repo.fetchServerOverallReportCsv(tab: 2, campaigns: [camp('s')], start: DateTime(2026), end: DateTime(2026));
      expect(calls.single.$1, endsWith('/users/globalschedulecampaignreport'));
    }, () => client);
  });

  test('no CSV from the server gives null, so the app builds it', () async {
    final client = MockClient((req) async => http.Response('{"error":true,"msg":"No data"}', 200));
    await http.runWithClient(() async {
      final session = Session();
      final repo = ReportsRepository(ApiClient(session), session);
      expect(
        await repo.fetchServerOverallReportCsv(tab: 0, campaigns: [camp('c1')], start: DateTime(2026), end: DateTime(2026)),
        isNull,
      );
    }, () => client);
  });

  test('app-built report has the Reply column, web status words and dates', () {
    final session = Session();
    final repo = ReportsRepository(ApiClient(session), session);
    final rec = CampaignDetailRecord.fromJson({
      'to': '919790000000',
      'reply': 'Yes please',
      'data': {'to': '919790000000', 'status': 'read', 'createdAt': DateTime(2026, 12, 16, 16, 5).toIso8601String()},
    }, 1);
    final lines = repo.generateOverallCsvReport([(campaign: camp('service-send'), record: rec)]).trim().split('\n');
    expect(lines[0], endsWith(',Status,Reason,Reply'));
    expect(lines[1], contains('"16/12/2026 04:05 PM","read","","Yes please"'));
  });
}
