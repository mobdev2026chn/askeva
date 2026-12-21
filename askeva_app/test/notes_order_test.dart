import 'dart:convert';

import 'package:askeva_app/api/app_scope.dart';
import 'package:askeva_app/api/dto.dart';
import 'package:askeva_app/api/notes_order.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/screens/detail_screens.dart';
import 'package:askeva_app/widgets/leads_extra.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Lead and Appointment Notes list the most recently added note first, like
// my.askeva.io, and Appointment Notes take the same files as the web (no CSV).
void main() {
  test('notesNewestFirst', () {
    final out = notesNewestFirst([
      {'id': 'old', 'createdAt': '2026-12-09T09:16:00Z'},
      {'id': 'undated'},
      {'id': 'new', 'createdAt': '2026-12-09T09:24:00Z'},
      {'id': 'ms', 'timestamp': DateTime.utc(2026, 12, 9, 9, 20).millisecondsSinceEpoch},
      {'id': 'mid', 'createdAt': '2026-12-09T09:21:00Z'},
    ]);
    expect(out.map((n) => n['id']), ['new', 'mid', 'ms', 'old', 'undated']);
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    // Both Notes screens hold a voice recorder (the record plugin).
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('com.llfbandit.record/messages'), (_) async => null);
  });

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 15; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  /// The order the three notes appear in while scrolling down from the top
  /// (the lists build lazily, so older notes only exist once scrolled to).
  Future<List<String>> orderSeen(WidgetTester t) async {
    const names = ['latest note', 'second note', 'first note'];
    final seen = <String>[];
    void record() {
      final now = [
        for (final n in names)
          if (!seen.contains(n) && find.text(n).evaluate().isNotEmpty) n,
      ]..sort((a, b) => t.getTopLeft(find.text(a)).dy.compareTo(t.getTopLeft(find.text(b)).dy));
      seen.addAll(now);
    }

    final listEl = t.element(find.ancestor(of: find.text('latest note'), matching: find.byType(Scrollable)).first);
    final list = find.byElementPredicate((e) => e == listEl);
    record();
    for (var i = 0; i < 20 && seen.length < names.length; i++) {
      await t.drag(list, const Offset(0, -120));
      await t.pump(const Duration(milliseconds: 100));
      record();
    }
    return seen;
  }

  // The server sends notes oldest first.
  final serverNotes = [
    {'_id': 'n1', 'type': 'text', 'content': 'first note', 'createdAt': '2026-12-09T09:16:00Z'},
    {'_id': 'n2', 'type': 'text', 'content': 'second note', 'createdAt': '2026-12-09T09:17:00Z'},
    {'_id': 'n3', 'type': 'text', 'content': 'latest note', 'createdAt': '2026-12-09T09:24:00Z'},
  ];

  testWidgets('Lead Notes: newest first', (t) async {
    await t.binding.setSurfaceSize(const Size(390, 1800));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final lead = LeadDto.fromJson({'_id': 'lead-1', 'name': 'Kannadiyar', 'mobile': '9876543210'});
    await http.runWithClient(() async {
      await t.pumpWidget(AppScope(
        services: AppServices(Session()),
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(onPressed: () => showNotesSheet(context, lead), child: const Text('open')),
            ),
          ),
        ),
      ));
      await t.tap(find.text('open'));
      await settle(t);
    }, () => MockClient((req) async {
          if (req.url.path.endsWith('/lead-configuration/leads/lead-1/notes')) return http.Response(jsonEncode({'data': serverNotes}), 200);
          return http.Response('[]', 200);
        }));
    while (t.takeException() != null) {}

    expect(await orderSeen(t), ['latest note', 'second note', 'first note']);
  });

  testWidgets('Appointment Notes: newest first, web document formats', (t) async {
    await t.binding.setSurfaceSize(const Size(390, 2400));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await http.runWithClient(() async {
      await t.pumpWidget(AppScope(
        services: AppServices(Session()),
        child: const MaterialApp(home: AppointmentDetailScreen(id: 'apt-1')),
      ));
      await settle(t);
      final tab = find.text('Notes').first;
      await t.ensureVisible(tab);
      await t.pump(const Duration(milliseconds: 100));
      await t.tap(tab);
      await settle(t);
    }, () => MockClient((req) async {
          if (req.url.path.endsWith('/booking-configuration/appointments/apt-1')) {
            return http.Response(jsonEncode({'data': {'_id': 'apt-1', 'name': 'Madhan', 'mobile': '919876543210', 'status': 'Pending', 'notes': serverNotes}}), 200);
          }
          return http.Response('[]', 200);
        }));
    while (t.takeException() != null) {}

    expect(await orderSeen(t), ['latest note', 'second note', 'first note']);

    final doc = find.text('Document');
    await t.ensureVisible(doc);
    await t.pump(const Duration(milliseconds: 100));
    await t.tap(doc);
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('Accepted: PDF, Word, Excel, PPT or TXT (max 10MB)'), findsOneWidget, reason: 'no CSV, as on the web');
  });
}
