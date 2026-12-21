import 'package:askeva_app/api/api_client.dart';
import 'package:askeva_app/api/reports_repository.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/screens/reports_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ReportsRepository.splitReportPhone', () {
    test('splits 91-prefixed and 1-prefixed numbers cleanly', () {
      expect(ReportsRepository.splitReportPhone('919994282745'), ('91', '9994282745'));
      expect(ReportsRepository.splitReportPhone('14155551234'), ('1', '4155551234'));
      expect(ReportsRepository.splitReportPhone('919876543210', explicitCc: '+91'), ('91', '9876543210'));
    });
  });

  group('ReportsRepository.generateOverallCsvReport', () {
    test('outputs webapp columns with WABA, template category/name, split phone, campaign, timestamp, status, reason', () {
      final session = Session()..profile = {'business_whatsapp': '918220229889'};
      final repo = ReportsRepository(ApiClient(session), session);

      final campaign = BroadcastCampaign(
        id: 'camp-1',
        campaignName: 'Ask Eva - Live Only Female DMIC & KDM (22-11-26)',
        publishedTime: '2026-11-22T11:45:00.000Z',
        submitted: 2,
        failedUsers: 1,
        sent: 1,
        delivered: 1,
        read: 0,
        replied: 0,
        status: 'Completed',
      );

      final rec1 = CampaignDetailRecord.fromJson({
        'to': '919994282745',
        'data': {
          'to': '919994282745',
          'status': 'delivered',
          'createdAt': '2026-11-22T11:45:05.000Z',
          'template': {
            'name': 'marketing_camp_new',
            'category': 'MARKETING',
          },
        },
      }, 1);

      final rec2 = CampaignDetailRecord.fromJson({
        'to': '919976322190',
        'data': {
          'to': '919976322190',
          'status': 'failed',
          'error': {'message': 'Message "undeliverable", retry later'},
          'createdAt': '2026-11-22T11:45:06.000Z',
          'template': {
            'name': 'marketing_camp_new',
            'category': 'MARKETING',
          },
        },
      }, 2);

      final csv = repo.generateOverallCsvReport([
        (campaign: campaign, record: rec1),
        (campaign: campaign, record: rec2),
      ]);

      final lines = csv.trim().split('\n');
      expect(lines.length, 3);
      expect(
        lines[0],
        'S. No,WABA Number,Template Category,Template Name,Contact Number,Country Code,Mobile Number,Campaign Id,Published Time,Status,Reason,Reply',
      );
      expect(lines[1], contains('"918220229889","MARKETING","marketing_camp_new","919994282745","91","9994282745","Ask Eva - Live Only Female DMIC & KDM (22-11-26)"'));
      expect(lines[1], contains('"delivered","",""'));
      expect(lines[2], contains('"failed","Message ""undeliverable"", retry later",""'));

      final detailCsv = repo.generateDetailCsvReport([rec1, rec2], campaign: campaign);
      expect(detailCsv, csv);
    });
  });

  group('filterCampaignsByDateRange', () {
    test('filters campaigns inclusively by local calendar date', () {
      final c1 = BroadcastCampaign(
        id: '1',
        campaignName: 'Dec 5',
        publishedTime: '2026-12-05T07:30:02.239Z',
        submitted: 10,
        failedUsers: 0,
        sent: 10,
        delivered: 10,
        read: 8,
        replied: 0,
        status: 'Completed',
      );
      final c2 = BroadcastCampaign(
        id: '2',
        campaignName: 'Nov 27',
        publishedTime: '27/11/2026 02:15 PM',
        submitted: 5,
        failedUsers: 1,
        sent: 4,
        delivered: 4,
        read: 3,
        replied: 0,
        status: 'Completed',
      );

      final c3 = BroadcastCampaign(
        id: '3',
        campaignName: 'Dec 3 Dash',
        publishedTime: '03-12-2026 17:10:00',
        submitted: 2,
        failedUsers: 0,
        sent: 2,
        delivered: 2,
        read: 1,
        replied: 0,
        status: 'Completed',
      );
      final c4 = BroadcastCampaign(
        id: '4',
        campaignName: 'Dec 4 Epoch',
        publishedTime: '${DateTime(2026, 12, 4, 12, 0).millisecondsSinceEpoch}',
        submitted: 3,
        failedUsers: 0,
        sent: 3,
        delivered: 3,
        read: 2,
        replied: 0,
        status: 'Completed',
      );

      expect(filterCampaignsByDateRange([c1, c2, c3, c4], null), [c1, c2, c3, c4]);
      expect(
        filterCampaignsByDateRange(
          [c1, c2, c3, c4],
          DateTimeRange(start: DateTime(2026, 12, 3), end: DateTime(2026, 12, 4)),
        ),
        [c3, c4],
      );
      expect(
        filterCampaignsByDateRange(
          [c1, c2, c3, c4],
          DateTimeRange(start: DateTime(2026, 11, 27), end: DateTime(2026, 11, 27)),
        ),
        [c2],
      );
    });
  });
}
