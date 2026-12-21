import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:askeva_app/api/app_scope.dart';
import 'package:askeva_app/api/dto.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/screens/lead_detail_screen.dart';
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

// Lead Profile › Description History has the web's Download button: a CSV of
// S.No, Date & Time and Description named Description_History_<lead>.csv.
void main() {
  String two(int n) => n.toString().padLeft(2, '0');
  String local(DateTime utc) {
    final d = utc.toLocal();
    return '${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}:${two(d.second)}';
  }

  test('descriptionHistoryCsv matches the web export', () {
    final a = DateTime.utc(2026, 12, 9, 7, 32, 5);
    final b = DateTime.utc(2026, 12, 9, 9, 1, 0);
    final csv = descriptionHistoryCsv([
      {'createdAt': a.toIso8601String(), 'dateTime': 'x', 'description': 'Synced from WhatsApp contact: Madhan'},
      {'createdAt': b.toIso8601String(), 'dateTime': 'x', 'description': 'Said "call later", busy'},
    ]);
    expect(
      csv,
      'S.No,Date & Time,Description\n'
      '1,${local(a)},"Synced from WhatsApp contact: Madhan"\n'
      '2,${local(b)},"Said ""call later"", busy"',
    );
    expect(descriptionHistoryCsv([]), 'S.No,Date & Time,Description');
  });

  test('descriptionHistoryFileName', () {
    expect(descriptionHistoryFileName('Madhan'), 'Description_History_Madhan.csv');
    expect(descriptionHistoryFileName('A/B: C'), 'Description_History_A_B_ C.csv');
    expect(descriptionHistoryFileName('  '), 'Description_History.csv');
  });

  Future<void> openDetail(WidgetTester t, Map<String, dynamic> json) async {
    SharedPreferences.setMockInitialValues({});
    await t.binding.setSurfaceSize(const Size(390, 2000));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await http.runWithClient(() async {
      await t.pumpWidget(AppScope(
        services: AppServices(Session()),
        child: MaterialApp(home: LeadDetailScreen(lead: LeadDto.fromJson(json))),
      ));
      for (var i = 0; i < 15; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await t.pump(const Duration(milliseconds: 50));
      }
    }, () => MockClient((req) async {
          if (req.url.path.endsWith('/lead-configuration/leads/lead-1')) return http.Response(jsonEncode({'data': json}), 200);
          return http.Response('[]', 200);
        }));
    while (t.takeException() != null) {}
  }

  Future<void> tapDownload(WidgetTester t) async {
    await t.tap(find.byTooltip('Download Description History'));
    for (var i = 0; i < 10; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('Download saves the history as CSV', (t) async {
    final dir = Directory.systemTemp.createTempSync('desc_hist');
    addTearDown(() => dir.deleteSync(recursive: true));
    final picker = _FakePicker(dir.path);
    FilePicker.platform = picker;
    PathProviderPlatform.instance = _FakePaths(dir.path);

    final created = DateTime.utc(2026, 12, 9, 7, 32, 0);
    await openDetail(t, {
      '_id': 'lead-1',
      'name': 'Madhan',
      'mobile': '9876543210',
      'countryCode': '91',
      'status': 'New Lead',
      'description': 'Synced from WhatsApp contact: Madhan',
      'createdAt': created.toIso8601String(),
    });
    expect(find.byTooltip('Download Description History'), findsOneWidget);

    await tapDownload(t);
    expect(_saved(dir.path).name, 'Description_History_Madhan.csv');
    expect(
      _saved(dir.path).text,
      'S.No,Date & Time,Description\n1,${local(created)},"Synced from WhatsApp contact: Madhan"',
    );
    expect(find.text('Description history saved: Description_History_Madhan.csv'), findsOneWidget);
    await t.pump(const Duration(seconds: 4));
  });

  testWidgets('no history → the web\'s warning, nothing saved', (t) async {
    final picker = _FakePicker(Directory.systemTemp.path);
    FilePicker.platform = picker;
    await openDetail(t, {
      '_id': 'lead-1',
      'name': 'Madhan',
      'mobile': '9876543210',
      'countryCode': '91',
      'status': 'New Lead',
      'createdAt': '2026-12-09T07:32:00.000Z',
    });
    expect(find.text('No description changes recorded'), findsOneWidget);

    await tapDownload(t);
    expect(find.text('No records available to download'), findsOneWidget);
    expect(picker.fileName, isNull);
    await t.pump(const Duration(seconds: 4));
  });
}
