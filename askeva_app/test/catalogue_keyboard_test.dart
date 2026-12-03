import 'package:askeva_app/api/app_scope.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/screens/conversation_screen.dart';
import 'package:askeva_app/shell/app_nav.dart';
import 'package:askeva_app/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

final _overflowRe = RegExp(r'overflowed by ([\d.]+) pixels');

/// Overflows of a real size (the test font's placeholder glyphs cause
/// absurd ~100,000px ones elsewhere; see overflow_test.dart).
List<double> _genuineOverflows(WidgetTester t) {
  final out = <double>[];
  for (var ex = t.takeException(); ex != null; ex = t.takeException()) {
    for (final m in _overflowRe.allMatches(ex.toString())) {
      final px = double.parse(m.group(1)!);
      if (px <= 1000) out.add(px);
    }
  }
  return out;
}

void main() {
  testWidgets('Catalogue steps aside for the keyboard instead of overflowing', (t) async {
    await t.binding.setSurfaceSize(const Size(360, 720));
    addTearDown(() => t.binding.setSurfaceSize(null));
    addTearDown(t.view.resetViewInsets);

    await t.pumpWidget(MaterialApp(
      theme: AppTheme.light.copyWith(textTheme: AppTheme.light.textTheme.apply(fontFamily: 'Poppins')),
      home: AppScope(
        services: AppServices(Session()),
        child: AppNav(
          current: AppRoute.dashboard,
          goTo: (_) {},
          openDrawer: () {},
          toast: (_) {},
          // Opens with the Catalogue up: without a network the chat counts
          // as closed, so the paperclip that normally opens it isn't shown.
          child: const ConversationScreen(name: 'Aarav Mehta', number: '917012998877', debugShowCatalogue: true),
        ),
      ),
    ));
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    expect(find.text('Drag a product into the chat, or tap + to build an order'), findsOneWidget);
    expect(_genuineOverflows(t), isEmpty, reason: 'Catalogue open, no keyboard');

    // Keyboard up (300 logical px), as when tapping the message box.
    t.view.viewInsets = FakeViewPadding(bottom: 300 * t.view.devicePixelRatio);
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    expect(_genuineOverflows(t), isEmpty, reason: 'Catalogue open, keyboard up');
    expect(find.text('Drag a product into the chat, or tap + to build an order'), findsNothing);

    // Keyboard down: the Catalogue comes back.
    t.view.resetViewInsets();
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    expect(find.text('Drag a product into the chat, or tap + to build an order'), findsOneWidget);
    expect(_genuineOverflows(t), isEmpty, reason: 'Catalogue back after keyboard');
  });
}
