import 'dart:io';

import 'package:askeva_app/api/app_scope.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/screens/contacts_screen.dart';
import 'package:askeva_app/screens/leads_screen.dart';
import 'package:askeva_app/shell/app_nav.dart';
import 'package:askeva_app/theme/app_theme.dart';
import 'package:askeva_app/widgets/common.dart' show AppTabBar;
import 'package:askeva_app/widgets/media_viewer.dart' show kSampleContactsCsvUrl;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The phone's folders, pointed at a temp folder so the test never writes
/// into this computer's real Downloads.
class _FakePaths extends PathProviderPlatform {
  final String root;
  _FakePaths(this.root);
  @override
  Future<String?> getTemporaryPath() async => '$root/tmp';
  @override
  Future<String?> getDownloadsPath() async => '$root/downloads';
  @override
  Future<String?> getApplicationDocumentsPath() async => '$root/docs';
}

const _sample = 'contactName,countryCode,phoneNumber\n';

/// Taps [label] ("Sample CSV") on [screen]. Returns the URLs handed to the browser
/// (url_launcher) and the files that ended up in Downloads.
Future<(List<String>, List<String>)> _tapSample(WidgetTester t, Widget screen, Directory root, {Future<void> Function()? before, String label = 'Sample CSV'}) async {
  final launched = <String>[];
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/url_launcher'), (call) async {
    launched.add('${(call.arguments as Map?)?['url']}');
    return true;
  });
  await t.binding.setSurfaceSize(const Size(430, 900));
  addTearDown(() => t.binding.setSurfaceSize(null));

  await http.runWithClient(() async {
    await t.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      // The app shell puts every screen on a Scaffold.
      home: Scaffold(
        body: AppScope(
          services: AppServices(Session()),
          child: AppNav(current: AppRoute.dashboard, goTo: (_) {}, openDrawer: () {}, toast: (_) {}, child: screen),
        ),
      ),
    ));
    for (var i = 0; i < 10; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump(const Duration(milliseconds: 50));
    }
    while (t.takeException() != null) {}
    if (before != null) await before();
    final button = find.text(label).first;
    await t.ensureVisible(button);
    await t.tap(button);
    for (var i = 0; i < 20; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump(const Duration(milliseconds: 50));
    }
  }, () => MockClient((req) async {
        if (req.url.toString() == kSampleContactsCsvUrl) return http.Response(_sample, 200);
        return http.Response('{}', 200);
      }));
  while (t.takeException() != null) {}
  await t.pump(const Duration(seconds: 4));

  final downloads = Directory('${root.path}/downloads');
  final files = downloads.existsSync() ? downloads.listSync().whereType<File>().map((f) => f.path.split(RegExp(r'[/\\]')).last).toList() : <String>[];
  return (launched, files);
}

// Contacts / Leads › "Sample CSV" saves the file to Downloads from inside the
// app. It used to hand the link to the browser, which jumped to its
// Downloads page.
void main() {
  late Directory root;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    root = Directory.systemTemp.createTempSync('askeva_sample_csv_');
    Directory('${root.path}/downloads').createSync(); // a phone's Downloads always exists
    PathProviderPlatform.instance = _FakePaths(root.path);
  });
  tearDown(() => root.deleteSync(recursive: true));

  testWidgets('Contacts: saved in the app, browser not opened', (t) async {
    final (launched, files) = await _tapSample(t, const ContactsScreen(), root);
    expect(launched, isEmpty);
    expect(files, ['Samplecontact.csv']);
    expect(File('${root.path}/downloads/Samplecontact.csv').readAsStringSync(), _sample);
  });

  testWidgets('Leads: saved in the app, browser not opened', (t) async {
    final (launched, files) = await _tapSample(t, const LeadsScreen(), root, before: () async {
      // Leads opens on its Dashboard; "Sample CSV" is on the Leads tab.
      await t.tap(find.descendant(of: find.byType(AppTabBar), matching: find.text('Leads')));
      for (var i = 0; i < 5; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await t.pump(const Duration(milliseconds: 50));
      }
      while (t.takeException() != null) {}
    });
    expect(launched, isEmpty);
    expect(files, ['Samplecontact.csv']);
  });

  // Leads › Companies: the sample sits inside the Import Customers window,
  // beside Select File, as on the web.
  testWidgets('Import Customers window: saved in the app, browser not opened', (t) async {
    Future<void> settle() async {
      for (var i = 0; i < 5; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await t.pump(const Duration(milliseconds: 50));
      }
      while (t.takeException() != null) {}
    }

    final (launched, files) = await _tapSample(t, const LeadsScreen(), root, label: 'Sample CSV File', before: () async {
      await t.tap(find.descendant(of: find.byType(AppTabBar), matching: find.text('Leads')));
      await settle();
      await t.tap(find.text('Companies'));
      await settle();
      await t.tap(find.text('Import Customers'));
      await settle();
    });
    expect(launched, isEmpty);
    expect(files, ['Samplecontact.csv']);
    expect(File('${root.path}/downloads/Samplecontact.csv').readAsStringSync(), _sample);
  });
}
