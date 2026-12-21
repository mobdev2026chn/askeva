import 'dart:convert';

import 'package:askeva_app/api/api_client.dart';
import 'package:askeva_app/api/reports_repository.dart';
import 'package:askeva_app/api/session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

// The campaign Download Report saves the server's CSV, as my.askeva.io does
// (GET /users/exportCampaign?campaignIdof=…), so it has the web's columns,
// including Reply.
void main() {
  const serverCsv = 'S. No.,WABA Number,Template Category,Template Name,Contact Number,Country Code,Mobile Number,'
      'Campaign Id,Published Time,Status,Reply\n'
      '1,918220229889,MARKETING,draft_check,916383000000,91,6383000000,CAMP-88489,09-12-2026 11:58,read,Yes ✅ interested\n';

  BroadcastCampaign campaign(String id, String name) => BroadcastCampaign(
        id: id,
        campaignName: name,
        publishedTime: '',
        submitted: 1,
        failedUsers: 0,
        sent: 1,
        delivered: 1,
        read: 1,
        replied: 1,
        status: 'Completed',
      );

  test('isCsvWithRows accepts a CSV with rows only', () {
    expect(ReportsRepository.isCsvWithRows(serverCsv), isTrue);
    expect(ReportsRepository.isCsvWithRows('S. No.,Status,Reply\n'), isFalse); // header only
    expect(ReportsRepository.isCsvWithRows('{"error":true,"msg":"No data"}'), isFalse);
    expect(ReportsRepository.isCsvWithRows('<html>Not found</html>'), isFalse);
    expect(ReportsRepository.isCsvWithRows(''), isFalse);
  });

  test('downloads the server CSV for the campaign id, as the web does', () async {
    final asked = <String>[];
    final client = MockClient((req) async {
      expect(req.url.path, endsWith('/users/exportCampaign'));
      final key = req.url.queryParameters['campaignIdof']!;
      asked.add(key);
      return key == 'CAMP-88489'
          ? http.Response.bytes(utf8.encode(serverCsv), 200, headers: {'content-type': 'text/csv'})
          : http.Response('{"error":true}', 200);
    });
    await http.runWithClient(() async {
      final session = Session();
      final repo = ReportsRepository(ApiClient(session), session);

      // id first; the name is tried when the id gives nothing.
      expect(await repo.fetchServerCampaignReportCsv(campaign('CAMP-88489', 'CAMP-88489')), serverCsv);
      expect(asked, ['CAMP-88489']);
      asked.clear();
      final csv = await repo.fetchServerCampaignReportCsv(campaign('64f0c0ffee', 'CAMP-88489'));
      expect(asked, ['64f0c0ffee', 'CAMP-88489']);
      expect(csv, contains(',Reply\n'));
      expect(csv, contains('Yes ✅ interested')); // UTF-8 kept

      // Nothing usable from the server: null, so the app falls back to its own CSV.
      expect(await repo.fetchServerCampaignReportCsv(campaign('nope', 'nope')), isNull);
    }, () => client);
  });
}

