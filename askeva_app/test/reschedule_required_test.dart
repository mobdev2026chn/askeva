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

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    // The Notes tab's voice recorder.
    TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('com.llfbandit.record/messages'), (_) async => null);
  });

  testWidgets('Reschedule: nothing is saved without date, time and reason', (t) async {
    await t.binding.setSurfaceSize(const Size(390, 2400));
    addTearDown(() => t.binding.setSurfaceSize(null));
    var saves = 0;
    await http.runWithClient(() async {
      await t.pumpWidget(AppScope(
        services: AppServices(Session()),
        child: const MaterialApp(home: AppointmentDetailScreen(id: 'apt-1')),
      ));
      await _settle(t);
      final tab = find.text('Reschedule').first;
      await t.ensureVisible(tab);
      await t.pump(const Duration(milliseconds: 100));
      await t.tap(tab);
      await _settle(t);

      expect(find.text('Select date & time'), findsOneWidget, reason: 'starts empty');
      final save = find.text('Save Reschedule');
      await t.ensureVisible(save);
      await t.pump(const Duration(milliseconds: 100));
      await t.tap(save);
      await _settle(t);
    }, () => MockClient((req) async {
          if (req.url.path.endsWith('/reschedule')) saves++;
          if (req.url.path.endsWith('/booking-configuration/appointments/apt-1')) {
            return http.Response(jsonEncode({
              'data': {
                '_id': 'apt-1', 'name': 'Saran', 'mobile': '919876543210', 'status': 'rescheduled',
                'appointmentDate': '2026-12-18', 'timing': '13:00 - 14:00',
                'rescheduleHistory': [
                  {'description': 'test', 'timestamp': '2026-12-18T05:36:00.000Z'},
                ],
              },
            }), 200);
          }
          return http.Response('[]', 200);
        }));
    while (t.takeException() != null) {}

    expect(saves, 0);
    expect(find.text('Please select appointment date!'), findsWidgets);
    expect(find.text('Please input reschedule description!'), findsWidgets);
    expect(find.text('test'), findsOneWidget, reason: 'history shows its own description');
    await t.pump(const Duration(seconds: 4)); // let the toast close
    while (t.takeException() != null) {}
  });
}
