import 'dart:convert';

import 'package:askeva_app/api/api_client.dart';
import 'package:askeva_app/api/app_scope.dart';
import 'package:askeva_app/api/reports_repository.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/screens/reports_screen.dart';
import 'package:askeva_app/shell/app_nav.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Reports open on the last 7 days (today − 7 through today), as on
// my.askeva.io, instead of every campaign ever sent.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  String ymd(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  test("reportDateQuery is the web's ?startDate=&endDate=", () {
    expect(ReportsRepository.reportDateQuery(DateTime(2026, 12, 2), DateTime(2026, 12, 9)),
        {'startDate': '2026-12-02', 'endDate': '2026-12-09'});
    expect(ReportsRepository.reportDateQuery(null, DateTime(2026, 12, 9)), isNull);
  });

  test('Broadcast and API Logs send the range to the server', () async {
    final asked = <Uri>[];
    await http.runWithClient(() async {
      final session = Session();
      final repo = ReportsRepository(ApiClient(session), session);
      await repo.fetchBroadcastCampaigns(startDate: DateTime(2026, 12, 2), endDate: DateTime(2026, 12, 9));
      await repo.fetchApiLogsCampaigns(startDate: DateTime(2026, 12, 2), endDate: DateTime(2026, 12, 9));
    }, () => MockClient((req) async {
      asked.add(req.url);
      return http.Response('[]', 200);
    }));
    final campaigns = asked.firstWhere((u) => u.path.endsWith('/v1/users/campaigns'));
    expect(campaigns.queryParameters, {'startDate': '2026-12-02', 'endDate': '2026-12-09'});
    final api = asked.firstWhere((u) => u.path.endsWith('/v1/users/apiBroadcastReport'));
    expect(api.queryParameters, {'startDate': '2026-12-02', 'endDate': '2026-12-09'});
  });

  testWidgets('Broadcast Logs open on the last 7 days', (t) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    Uri? campaignsAsked;
    final client = MockClient((req) async {
      if (req.url.path.endsWith('/v1/users/campaigns')) {
        campaignsAsked = req.url;
        // A server that ignores the range still can't show old campaigns.
        return http.Response(jsonEncode([
          {'_id': 'CAMP-NEW', 'campaignName': 'Fresh campaign', 'publishedTime': now.subtract(const Duration(days: 1)).toUtc().toIso8601String(), 'status': 'Completed'},
          {'_id': 'CAMP-OLD', 'campaignName': 'Old campaign', 'publishedTime': now.subtract(const Duration(days: 30)).toUtc().toIso8601String(), 'status': 'Completed'},
        ]), 200);
      }
      return http.Response('[]', 200);
    });

    await http.runWithClient(() async {
      await t.pumpWidget(AppScope(
        services: AppServices(Session()),
        child: MaterialApp(
          home: AppNav(
            current: AppRoute.reports,
            goTo: (_) {},
            openDrawer: () {},
            toast: (_) {},
            child: const Scaffold(body: ReportsScreen()),
          ),
        ),
      ));
      for (var i = 0; i < 30; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await t.pump(const Duration(milliseconds: 50));
      }
    }, () => client);
    while (t.takeException() != null) {} // test-font overflow noise

    expect(campaignsAsked?.queryParameters, {
      'startDate': ymd(today.subtract(const Duration(days: 7))),
      'endDate': ymd(today),
    });
    expect(find.textContaining('Delivery Chart for last 7 Days Report'), findsOneWidget);
    expect(find.textContaining('Fresh campaign'), findsWidgets);
    expect(find.textContaining('Old campaign'), findsNothing);
  });
}
