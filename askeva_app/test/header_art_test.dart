import 'package:askeva_app/widgets/common.dart';
import 'package:askeva_app/widgets/header_art.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('HeaderArtKind.fromTitle maps all top-level and module titles', () {
    expect(HeaderArtKind.fromTitle('Dashboard'), HeaderArtKind.dashboard);
    expect(HeaderArtKind.fromTitle('Notifications'), HeaderArtKind.notifications);
    expect(HeaderArtKind.fromTitle('Notification Config'), HeaderArtKind.settings);
    expect(HeaderArtKind.fromTitle('Compose Message'), HeaderArtKind.compose);
    expect(HeaderArtKind.fromTitle('Chats'), HeaderArtKind.chats);
    expect(HeaderArtKind.fromTitle('Media, Docs & Links'), HeaderArtKind.chats);
    expect(HeaderArtKind.fromTitle('Quick Replies'), HeaderArtKind.chats);
    expect(HeaderArtKind.fromTitle('Video Notes'), HeaderArtKind.chats);
    expect(HeaderArtKind.fromTitle('Contacts'), HeaderArtKind.contacts);
    expect(HeaderArtKind.fromTitle('Reports'), HeaderArtKind.reports);
    expect(HeaderArtKind.fromTitle('WhatsApp Flows'), HeaderArtKind.flows);
    expect(HeaderArtKind.fromTitle('Catalog & Orders'), HeaderArtKind.catalog);
    expect(HeaderArtKind.fromTitle('Payments'), HeaderArtKind.payments);
    expect(HeaderArtKind.fromTitle('Leads'), HeaderArtKind.leads);
    expect(HeaderArtKind.fromTitle('Company'), HeaderArtKind.leads);
    expect(HeaderArtKind.fromTitle('Appointments'), HeaderArtKind.appointments);
    expect(HeaderArtKind.fromTitle('Ticketing'), HeaderArtKind.ticketing);
    expect(HeaderArtKind.fromTitle('SLA Policies'), HeaderArtKind.ticketing);
    expect(HeaderArtKind.fromTitle('Settings'), HeaderArtKind.settings);
    expect(HeaderArtKind.fromTitle('Business Hours'), HeaderArtKind.settings);
    expect(HeaderArtKind.fromTitle('Profile'), HeaderArtKind.profile);
    expect(HeaderArtKind.fromTitle('Custom Screen'), HeaderArtKind.standard);
  });

  testWidgets('GreenHeaderScaffold renders diagonal stripes and every header watermark cleanly', (tester) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    for (final kind in HeaderArtKind.values) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GreenHeaderScaffold(
              title: 'Compose Message',
              headerArt: kind,
              onMenu: () {},
              sheet: const SizedBox.expand(),
            ),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
      expect(find.byType(HeaderStripes), findsOneWidget);
      final artFinder = find.byType(HeaderWatermarkArt);
      expect(artFinder, findsOneWidget);
      expect(tester.widget<HeaderWatermarkArt>(artFinder).kind, kind);
    }

    // Verify artIn entrance and artFloat up/down motion actually move the art.
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GreenHeaderScaffold(
            title: 'Compose Message',
            headerArt: HeaderArtKind.compose,
            onMenu: () {},
            sheet: const SizedBox.expand(),
          ),
        ),
      ),
    );
    double artDy() {
      final t = tester.widget<Transform>(
        find.descendant(
          of: find.byType(HeaderWatermarkArt),
          matching: find.byType(Transform),
        ).first,
      );
      return t.transform.getTranslation().y;
    }

    final dyStart = artDy();
    await tester.pump(const Duration(milliseconds: 800));
    final dyAfterIn = artDy();
    await tester.pump(const Duration(milliseconds: 1600));
    final dyPeakFloat = artDy();
    await tester.pump(const Duration(milliseconds: 2400));
    final dyReturnFloat = artDy();
    expect(dyStart, greaterThan(dyAfterIn));
    expect(dyPeakFloat, lessThan(dyAfterIn - 4.0));
    expect(dyReturnFloat, greaterThan(dyPeakFloat + 4.0));
  });
}
