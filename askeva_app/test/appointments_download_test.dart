import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:askeva_app/api/app_scope.dart';
import 'package:askeva_app/api/appointments_export.dart';
import 'package:askeva_app/api/dto.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/screens/appointments_screen.dart';
import 'package:askeva_app/shell/app_nav.dart';
import 'package:askeva_app/theme/app_theme.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The phone's Downloads, pointed at a temp folder for the test.
class _FakePaths extends PathProviderPlatform {
  final String root;
  _FakePaths(this.root);
  @override
  Future<String?> getDownloadsPath() async => root;
  @override
  Future<String?> getApplicationDocumentsPath() async => root;
  @override
  Future<String?> getTemporaryPath() async => root;
}

/// The CSV the app saved into [dir]: its name and text (UTF-8 mark removed).
({String? name, String text}) _saved(String dir) {
  final files = Directory(dir).listSync().whereType<File>().toList();
  if (files.isEmpty) return (name: null, text: '');
  final f = files.first;
  final text = utf8.decode(f.readAsBytesSync());
  return (name: f.uri.pathSegments.last, text: text.startsWith('\uFEFF') ? text.substring(1) : text);
}


/// Stands in for the system save dialog and records what it was handed.
class _FakePicker extends FilePicker {
  final String dir;
  String? fileName;
  Uint8List? bytes;
  _FakePicker(this.dir);

  @override
  Future<String?> saveFile({
    String? dialogTitle,
    String? fileName,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Uint8List? bytes,
    bool lockParentWindow = false,
  }) async {
    this.fileName = fileName;
    this.bytes = bytes;
    return '$dir${Platform.pathSeparator}$fileName';
  }
}

final _errors = <String>[];

Future<void> _settle(WidgetTester t, [int rounds = 10]) async {
  for (var i = 0; i < rounds; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await t.pump(const Duration(milliseconds: 50));
  }
  for (Object? e = t.takeException(); e != null; e = t.takeException()) {
    _errors.add(e.toString().split("\n").first);
  }
}

String _two(int n) => n.toString().padLeft(2, '0');
String _localDate(DateTime utc, {bool time = false}) {
  final l = utc.toLocal();
  final d = '${_two(l.day)}/${_two(l.month)}/${l.year}';
  return time ? '$d ${_two(l.hour)}:${_two(l.minute)}' : d;
}

final _apt1 = <String, dynamic>{
  '_id': 'a1',
  'appointmentNo': 'A0000065',
  'name': 'Madhan, K',
  'age': 31,
  'dob': '1995-03-04T00:00:00.000Z',
  'mobile': '919360474181',
  'appointmentDate': '2026-12-07T00:00:00.000Z',
  'timing': '18:30 - 18:45',
  'manager': 'alpha',
  'department': 'Cardiology',
  'payment': 'prepaid',
  'status': 'pending',
  'createdAt': '2026-12-06T09:15:00.000Z',
};
final _apt2 = <String, dynamic>{
  '_id': 'a2',
  'appointmentNo': 'A0000066',
  'name': 'Said "hi"',
  'mobileNumber': '9876543210',
  'appointmentDate': '2026-12-08T00:00:00.000Z',
  'timing': '10:00 - 10:15',
  'manager': 'test1',
  'status': 'completed',
};

// Appointments › Bookings has the web's "Download Appointments" button, and
// Filter › User lists the same users as the web.
void main() {
  test('appointmentsCsv matches the web export', () {
    final csv = appointmentsCsv([AppointmentDto.fromJson(_apt1), AppointmentDto.fromJson(_apt2)]);
    final lines = csv.split('\n');
    expect(lines, hasLength(3));
    expect(lines[0],
        '"S.No.","ID","Name","Age","DOB","Mobile","Appointment Date","Appointment Timing","Agent Name","Department","Payment","Status","Created At"');
    expect(lines[1], [
      '1', 'A0000065', 'Madhan, K', '31',
      _localDate(DateTime.utc(1995, 3, 4)), '919360474181', _localDate(DateTime.utc(2026, 12, 7)),
      '18:30 - 18:45', 'alpha', 'Cardiology', 'prepaid', 'pending',
      _localDate(DateTime.utc(2026, 12, 6, 9, 15), time: true),
    ].map((v) => '"$v"').join(','));
    expect(lines[2], [
      '2', 'A0000066', 'Said ""hi""', '', '', '9876543210', _localDate(DateTime.utc(2026, 12, 8)),
      '10:00 - 10:15', 'test1', '', '', 'completed', '',
    ].map((v) => '"$v"').join(','));
  });

  test('file name is appointments_<tab>_<date>.csv', () {
    expect(appointmentsExportFilename('Current', DateTime(2026, 12, 11)), 'appointments_current_2026-12-11.csv');
    expect(appointmentsExportFilename('Feedbacks', DateTime(2026, 1, 5)), 'appointments_feedbacks_2026-01-05.csv');
  });

  test('Filter › User lists only agents with an appointment setup, as on the web', () {
    final names = appointmentFilterUserNames([
      {'username': 'AskEVA', 'role': 'superadmin', 'agentType': {'appointment': false}},
      {'username': 'admin', 'agentType': {'appointment': true}, 'config': {'appointment': {'department': 'General'}}},
      {'username': 'Test 7', 'agentType': {'appointment': true}},
      {'username': 'alpha', 'agentType': {'appointment': true}, 'config': {'appointment': {}}},
      {'username': 'maza', 'status': false, 'agentType': {'appointment': true}, 'config': {'appointment': {}}},
      {'username': 'test1', 'agentType': {'appointment': true}, 'config': {'appointment': {'department': 'Dental'}}},
      {'username': 'admin', 'agentType': {'appointment': true}, 'config': {'appointment': {}}},
    ]);
    expect(names, ['admin', 'alpha', 'test1']);
  });

  testWidgets('Download saves every appointment as the web file', (t) async {
    SharedPreferences.setMockInitialValues({});
    await t.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => t.binding.setSurfaceSize(null));
    // Real file I/O has to run outside the test's fake clock.
    final dir = (await t.runAsync(() => Directory.systemTemp.createTemp('apt_dl')))!;
    addTearDown(() => dir.delete(recursive: true));
    final picker = _FakePicker(dir.path);
    FilePicker.platform = picker;
    PathProviderPlatform.instance = _FakePaths(dir.path);
    final queries = <Map<String, String>>[];

    await http.runWithClient(() async {
      await t.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: AppScope(
            services: AppServices(Session()),
            child: AppNav(
              current: AppRoute.appointments,
              goTo: (_) {},
              openDrawer: () {},
              toast: (_) {},
              child: const AppointmentsScreen(),
            ),
          ),
        ),
      ));
      await _settle(t, 15);
      await t.tap(find.text('Bookings'));
      await _settle(t, 10);
      await t.tap(find.text('Appointments').last);
      await _settle(t, 10);

      queries.clear();
      await t.tap(find.byTooltip('Download Appointments'));
      await _settle(t, 15);

      // The web downloads all appointments, so no date range is sent.
      expect(queries, isNotEmpty);
      expect(queries.last.containsKey('startDate'), isFalse);
      expect(queries.last.containsKey('endDate'), isFalse);

      final today = DateTime.now();
      expect(_saved(dir.path).name, 'appointments_current_${today.year}-${_two(today.month)}-${_two(today.day)}.csv');
      final csv = _saved(dir.path).text;
      expect(csv.split('\n'), hasLength(3));
      expect(csv, contains('"A0000065"'));
      expect(csv, contains('"A0000066"'));
      expect(_errors, isEmpty, reason: 'the Bookings toolbar fits a 360px phone');
    }, () => MockClient((req) async {
          final path = req.url.path;
          if (path.endsWith('/booking-configuration/appointments')) {
            queries.add(req.url.queryParameters);
            return http.Response(jsonEncode({'data': [_apt1, _apt2]}), 200);
          }
          if (path.endsWith('/agents')) {
            return http.Response(jsonEncode({'data': []}), 200);
          }
          return http.Response('{}', 200);
        }));
    while (t.takeException() != null) {}
    await t.pump(const Duration(seconds: 4));
  });
}
