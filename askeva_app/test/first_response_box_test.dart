import 'dart:convert';

import 'package:askeva_app/api/app_scope.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/screens/detail_screens.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 15; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await t.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _open(WidgetTester t, Map<String, dynamic> tracking, {String status = 'Open'}) async {
  t.view.physicalSize = const Size(390, 3000);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final now = DateTime.now().toUtc();
  await http.runWithClient(() async {
    await t.pumpWidget(AppScope(
      services: AppServices(Session()),
      child: const MaterialApp(home: TicketDetailScreen(id: 'TK1')),
    ));
    await _settle(t);
  }, () => MockClient((req) async {
        if (req.url.path.endsWith('/ticketing/tickets/TK1')) {
          return http.Response(jsonEncode({
            'data': {
              '_id': 'm1', 'ticketId': 'TK1', 'title': 'tset', 'status': status, 'priority': 'Medium',
              'createdDate': now.subtract(const Duration(minutes: 5)).toIso8601String(),
              'slaTracking': {'firstResponseTime': 30, 'firstResponseTimeUnit': 'minutes', ...tracking},
            },
          }), 200);
        }
        return http.Response(jsonEncode({'data': []}), 200);
      }));
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('com.llfbandit.record/messages'), (_) async => null);
  });

  testWidgets('pending: the web\'s blue timer with Mins and Secs cells', (t) async {
    final due = DateTime.now().toUtc().add(const Duration(minutes: 25));
    await _open(t, {'firstResponseDue': due.toIso8601String()});
    expect(find.byKey(const ValueKey('first-response-box')), findsOneWidget);
    expect(find.text('⏱️ First Response timer'), findsOneWidget);
    expect(find.text('MINS'), findsOneWidget);
    expect(find.text('SECS'), findsOneWidget);
    expect(find.text('HOURS'), findsNothing, reason: 'under an hour left');
    expect(find.text('30 minutes'), findsWidgets, reason: 'First Response target row');
  });

  testWidgets('pending with an hour or more left adds Hours', (t) async {
    final due = DateTime.now().toUtc().add(const Duration(hours: 2));
    await _open(t, {'firstResponseDue': due.toIso8601String()});
    expect(find.text('HOURS'), findsOneWidget);
  });

  testWidgets('achieved and missed boxes use the web wording', (t) async {
    final due = DateTime.now().toUtc().add(const Duration(minutes: 25));
    await _open(t, {'firstResponseDue': due.toIso8601String(), 'firstResponseMet': true});
    expect(find.text('Great Job !'), findsOneWidget);
    expect(find.text('First response within SLA target'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await _open(t, {'firstResponseDue': due.toIso8601String(), 'firstResponseBreachedAt': '2026-12-18T05:00:00Z'});
    expect(find.text('You Missed It!'), findsOneWidget);
    expect(find.text('First response time exceeded!'), findsOneWidget);
  });
}
