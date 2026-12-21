import 'dart:convert';

import 'package:askeva_app/api/app_scope.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/shell/app_nav.dart';
import 'package:askeva_app/theme/app_theme.dart';
import 'package:askeva_app/widgets/settings_extra.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _settle(WidgetTester t, [int rounds = 10]) async {
  for (var i = 0; i < rounds; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await t.pump(const Duration(milliseconds: 50));
  }
}

// Settings › QR Code: the history row fits a narrow phone, Generate empties
// the message box, and Download is only in QR Code History.
void main() {
  testWidgets('history fits, box clears after Generate, no Download on the new QR', (t) async {
    SharedPreferences.setMockInitialValues({});
    await t.binding.setSurfaceSize(const Size(360, 1400));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final history = <Map<String, dynamic>>[
      {'_id': 'h1', 'prefilledMessage': 'Hi there', 'qrCodeUrl': '', 'deepLinkUrl': 'https://wa.me/1', 'createdAt': '2026-12-16T10:00:00Z'},
    ];
    final created = <Map>[];

    await http.runWithClient(() async {
      final nav = AppNav(current: AppRoute.dashboard, goTo: (_) {}, openDrawer: () {}, toast: (_) {}, child: const SizedBox());
      await t.pumpWidget(AppScope(
        services: AppServices(Session()),
        child: MaterialApp(theme: AppTheme.light, home: QrCodeScreen(nav: nav)),
      ));
      await _settle(t);
      expect(t.takeException(), isNull, reason: 'the history row must not overflow at 360 wide');

      await t.enterText(find.byType(TextField).first, 'Book a demo');
      final gen = find.text('Generate QR Code');
      await t.ensureVisible(gen);
      await t.tap(gen);
      await _settle(t, 12);
      expect(t.takeException(), isNull);

      expect(created.single['prefilledMessage'], 'Book a demo');
      expect((t.widget<TextField>(find.byType(TextField).first)).controller!.text, isEmpty, reason: 'box is cleared');
      expect(find.text('Generated QR Code'), findsOneWidget);
      expect(find.text('Book a demo'), findsWidgets, reason: 'the card still shows its message');
      expect(find.text('Download'), findsNothing, reason: 'Download stays in history only');
      expect(find.byIcon(Icons.download_rounded), findsWidgets, reason: 'history keeps its Download icon');
    }, () => MockClient((req) async {
          final p = req.url.path;
          if (p.endsWith('/users/createQrCode')) {
            final body = jsonDecode(req.body) as Map;
            created.add(body);
            history.insert(0, {'_id': 'n1', 'prefilledMessage': body['prefilledMessage'], 'qrCodeUrl': '', 'deepLinkUrl': 'https://wa.me/2', 'createdAt': '2026-12-16T11:00:00Z'});
            return http.Response(jsonEncode({'qr_image_url': 'https://x/q.png', 'deep_link_url': 'https://wa.me/2'}), 200);
          }
          if (p.endsWith('/users/qrCode')) return http.Response(jsonEncode({'qr_codes': history}), 200);
          return http.Response('{}', 200);
        }));
    await t.pump(const Duration(seconds: 4));
  });
}
