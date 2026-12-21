import 'dart:convert';

import 'package:askeva_app/api/app_scope.dart';
import 'package:askeva_app/api/dto.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/screens/lead_detail_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Lead Profile Details › Created At: the server's UTC time ("…07:06Z") is
// shown in the phone's time zone (12:36 in India), not as UTC.
void main() {
  String fmt(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

  testWidgets('Created At is in local time', (t) async {
    SharedPreferences.setMockInitialValues({});
    await t.binding.setSurfaceSize(const Size(390, 1600));
    addTearDown(() => t.binding.setSurfaceSize(null));

    final json = {
      '_id': 'lead-1',
      'name': '916374095193',
      'mobile': '6374095193',
      'countryCode': '91',
      'status': 'New Lead',
      'source': 'Chat-Sync',
      'createdAt': '2026-12-09T07:06:00.000Z',
    };
    final lead = LeadDto.fromJson(json);
    final utc = DateTime.utc(2026, 12, 9, 7, 6);
    expect(lead.createdAt, utc);

    await http.runWithClient(() async {
      await t.pumpWidget(AppScope(
        services: AppServices(Session()),
        child: MaterialApp(home: LeadDetailScreen(lead: lead)),
      ));
      for (var i = 0; i < 15; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await t.pump(const Duration(milliseconds: 50));
      }
    }, () => MockClient((req) async {
          // The screen reloads the lead on open.
          if (req.url.path.endsWith('/lead-configuration/leads/lead-1')) return http.Response(jsonEncode({'data': json}), 200);
          return http.Response('[]', 200);
        }));
    while (t.takeException() != null) {}

    expect(find.text(fmt(utc.toLocal())), findsWidgets, reason: 'local time, e.g. 2026-12-09 12:36 in India');
    if (utc.toLocal().timeZoneOffset != Duration.zero) {
      expect(find.text('2026-12-09 07:06'), findsNothing, reason: 'not the raw UTC time');
    }
  });
}
