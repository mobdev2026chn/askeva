import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:askeva_app/api/app_scope.dart';
import 'package:askeva_app/api/contacts_export.dart';
import 'package:askeva_app/api/dto.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/screens/contacts_screen.dart';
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

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 10; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await t.pump(const Duration(milliseconds: 50));
  }
  while (t.takeException() != null) {}
}

String _local12(DateTime utc) {
  final l = utc.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  final h = l.hour % 12 == 0 ? 12 : l.hour % 12;
  return '${two(l.day)}/${two(l.month)}/${l.year} ${two(h)}:${two(l.minute)} ${l.hour < 12 ? 'AM' : 'PM'}';
}

// Contacts › Opt-out has the web's search, date range and Export on both
// sub-tabs (Unsubscribed had none of them).
void main() {
  test('export CSV matches the web', () {
    final at = DateTime.utc(2026, 12, 9, 11, 30, 59);
    final csv = optOutContactsCsv([
      UnsubscribedContactDto(profileName: 'Navi', contactNumber: '919360474181', unsubscribed: true, isBlocked: false, lastMessageTime: at),
      UnsubscribedContactDto(profileName: '', contactNumber: '919000000001', unsubscribed: true, isBlocked: false),
      UnsubscribedContactDto(profileName: 'Shah, R', contactNumber: '919000000002', unsubscribed: true, isBlocked: false),
    ]);
    expect(csv.split('\n'), [
      'S.No,Name,Mobile number,Date & Time',
      '1,Navi,919360474181,${_local12(at)}',
      '2,-,919000000001,N/A',
      '3,"Shah, R",919000000002,N/A',
    ]);
    expect(optOutExportFileName(blocked: false, now: DateTime(2026, 12, 10)), 'unsubscribed_contacts_2026-12-10.csv');
    expect(optOutExportFileName(blocked: true, now: DateTime(2026, 1, 5)), 'blocked_contacts_2026-01-05.csv');
  });

  testWidgets('Unsubscribed: search narrows the list and Export saves what is listed', (t) async {
    SharedPreferences.setMockInitialValues({});
    await t.binding.setSurfaceSize(const Size(430, 900));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final dir = Directory.systemTemp.createTempSync('askeva_optout_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final picker = _FakePicker(dir.path);
    FilePicker.platform = picker;
    PathProviderPlatform.instance = _FakePaths(dir.path);

    await http.runWithClient(() async {
      await t.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: AppScope(
            services: AppServices(Session()),
            child: AppNav(current: AppRoute.dashboard, goTo: (_) {}, openDrawer: () {}, toast: (_) {}, child: const ContactsScreen()),
          ),
        ),
      ));
      await _settle(t);
      await t.tap(find.text('Opt-out'));
      await _settle(t);

      expect(find.text('2 unsubscribed'), findsOneWidget);
      expect(find.text('Search by name or phone number'), findsOneWidget);
      expect(find.text('Date range'), findsOneWidget);
      expect(find.text('Export'), findsOneWidget);

      // By name…
      await t.enterText(find.byType(TextField).first, 'navi');
      await t.pump();
      expect(find.text('1 unsubscribed'), findsOneWidget);
      expect(find.text('Navi'), findsOneWidget);
      expect(find.text('Ravi Kumar'), findsNothing);

      // …and by number.
      await t.enterText(find.byType(TextField).first, '9000000001');
      await t.pump();
      expect(find.text('1 unsubscribed'), findsOneWidget);
      expect(find.text('Ravi Kumar'), findsOneWidget);

      // Export saves the listed contact only.
      await t.tap(find.text('Export'));
      await _settle(t);

      // Nothing matches: a clear empty state.
      await t.enterText(find.byType(TextField).first, 'zzz');
      await t.pump();
      expect(find.text('No matching contacts'), findsOneWidget);
    }, () => MockClient((req) async {
          if (req.url.path.endsWith('/users/unsubscribed')) {
            return http.Response(jsonEncode({
              'data': [
                {'profileName': 'Navi', 'contactNumber': '919360474181', 'unsubscribed': true, 'isBlocked': false, 'lastMessageTime': '2026-12-09T11:30:59.000Z'},
                {'profileName': 'Ravi Kumar', 'contactNumber': '919000000001', 'unsubscribed': true, 'isBlocked': false},
              ],
            }), 200);
          }
          if (req.url.path.endsWith('/users/blocked-contacts')) return http.Response(jsonEncode({'data': []}), 200);
          return http.Response('{}', 200);
        }));
    while (t.takeException() != null) {}

    expect(_saved(dir.path).name, matches(RegExp(r'^unsubscribed_contacts_\d{4}-\d{2}-\d{2}\.csv$')));
    expect(_saved(dir.path).text.split('\n'), ['S.No,Name,Mobile number,Date & Time', '1,Ravi Kumar,919000000001,N/A']);
    await t.pump(const Duration(seconds: 4));
  });
}
