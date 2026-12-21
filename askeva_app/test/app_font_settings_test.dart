import 'package:askeva_app/api/app_scope.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/screens/settings_screen.dart';
import 'package:askeva_app/shell/app_nav.dart';
import 'package:askeva_app/theme/app_fonts.dart';
import 'package:askeva_app/theme/app_typography.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppFonts.notifier.value = AppFontPair.manrope;
  });

  test('AppFonts.set and load persist and update AppText dynamically', () async {
    expect(AppFonts.current, AppFontPair.manrope);
    expect(AppText.sans().fontFamily, 'Manrope');

    await AppFonts.set(AppFontPair.sora);
    expect(AppFonts.current, AppFontPair.sora);
    expect(AppText.sans().fontFamily, 'Inter');
    expect(AppText.display().fontFamily, 'Sora');
    expect(AppText.screenTitle.fontFamily, 'Sora');

    AppFonts.notifier.value = AppFontPair.manrope;
    await AppFonts.load();
    expect(AppFonts.current, AppFontPair.sora);
  });

  testWidgets('SettingsScreen shows App Font above Logout and switches font on tap', (tester) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final services = AppServices(Session());
    await tester.pumpWidget(
      AppScope(
        services: services,
        child: AppNav(
          current: AppRoute.settings,
          goTo: (_) {},
          openDrawer: () {},
          toast: (_) {},
          child: const MaterialApp(
            home: Scaffold(body: SettingsScreen()),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    final appFontFinder = find.text('App Font');
    final logoutFinder = find.text('Logout');
    expect(appFontFinder, findsOneWidget);
    expect(logoutFinder, findsOneWidget);
    expect(
      tester.getTopLeft(appFontFinder).dy,
      lessThan(tester.getTopLeft(logoutFinder).dy),
    );

    await tester.ensureVisible(appFontFinder);
    await tester.tap(appFontFinder);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Outfit'), findsOneWidget);
    await tester.tap(find.text('Outfit'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(AppFonts.current, AppFontPair.outfit);
    expect(find.text('Outfit · Headings & Body'), findsOneWidget);

    // Let the 3s toast banner auto-dismiss cleanly before test teardown.
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('Tapping a font rebuilds live screens immediately on click', (tester) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final services = AppServices(Session());
    await tester.pumpWidget(
      _FontRebuildHost(
        child: AppScope(
          services: services,
          child: AppNav(
            current: AppRoute.settings,
            goTo: (_) {},
            openDrawer: () {},
            toast: (_) {},
            child: const MaterialApp(
              home: Scaffold(body: SettingsScreen()),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    expect(
      tester.widget<Text>(find.text('Settings')).style?.fontFamily,
      'Manrope',
    );
    expect(
      tester.widget<Text>(find.text('App Font')).style?.fontFamily,
      'Manrope',
    );

    final appFontFinder = find.text('App Font');
    await tester.ensureVisible(appFontFinder);
    await tester.tap(appFontFinder);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    await tester.tap(find.text('Outfit'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(AppFonts.current, AppFontPair.outfit);
    expect(
      tester.widget<Text>(find.text('Settings')).style?.fontFamily,
      'Outfit',
    );
    expect(
      tester.widget<Text>(find.text('App Font')).style?.fontFamily,
      'Outfit',
    );

    await tester.pump(const Duration(seconds: 4));
  });
}

class _FontRebuildHost extends StatefulWidget {
  const _FontRebuildHost({required this.child});

  final Widget child;

  @override
  State<_FontRebuildHost> createState() => _FontRebuildHostState();
}

class _FontRebuildHostState extends State<_FontRebuildHost> {
  @override
  void initState() {
    super.initState();
    AppFonts.notifier.addListener(_onFontChanged);
  }

  @override
  void dispose() {
    AppFonts.notifier.removeListener(_onFontChanged);
    super.dispose();
  }

  void _onFontChanged() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      void visit(Element element) {
        element.markNeedsBuild();
        element.visitChildren(visit);
      }

      (context as Element).visitChildren(visit);
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
