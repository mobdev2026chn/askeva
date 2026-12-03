import 'package:askeva_app/api/app_scope.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/theme/app_theme.dart';
import 'package:askeva_app/widgets/conversation_profile_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // Profile Details › Payments on an iPhone with the number pad up (the
  // screenshot: Tax Rate focused, Send Payment Link hidden under the keys).
  testWidgets('Send Payment Link can be scrolled above the keyboard, and a tap puts the keyboard away', (t) async {
    await t.binding.setSurfaceSize(const Size(390, 760));
    addTearDown(() => t.binding.setSurfaceSize(null));
    addTearDown(t.view.resetViewInsets);

    // As in the app, the services sit above MaterialApp, so dialogs see them.
    await t.pumpWidget(AppScope(
      services: AppServices(Session()),
      child: MaterialApp(
        theme: AppTheme.light,
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => showConversationProfile(context, name: 'Madhan', number: '917904532349'),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    ));
    await t.tap(find.text('open'));
    // The profile loads fail without a network; the panel then shows its
    // sections. (It has looping animations, so no pumpAndSettle.)
    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    for (var i = 0; i < 100 && find.text('Payments').evaluate().isEmpty; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Payments'), findsOneWidget, reason: 'the panel finished loading');
    await settle();
    t.takeException(); // network errors from the failed loads

    final list = find.ancestor(of: find.text('Payments'), matching: find.byType(Scrollable)).first;
    await t.dragUntilVisible(find.text('Payments'), list, const Offset(0, -200));
    await settle();
    await t.tap(find.text('Payments'));
    await settle();

    // The number pad opens (~300pt on an iPhone).
    final dpr = t.view.devicePixelRatio;
    t.view.viewInsets = FakeViewPadding(bottom: 300 * dpr);
    await settle();
    const keyboardTop = 760.0 - 300;

    final send = find.text('Send Payment Link');
    for (var i = 0; i < 40 && (send.evaluate().isEmpty || t.getRect(send).bottom > keyboardTop); i++) {
      await t.drag(list, const Offset(0, -120));
      await settle();
    }
    expect(t.getRect(send).bottom, lessThanOrEqualTo(keyboardTop),
        reason: 'the button must be reachable above the keyboard, not stuck underneath it');

    // Focus a field that's on screen, then tap blank space: the keyboard goes away.
    bool editing() => FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<EditableText>() != null;
    final listTop = t.getRect(list).top;
    Iterable<Element> onScreen() => find.byType(TextField).evaluate().where((e) {
          final r = t.getRect(find.byElementPredicate((x) => x == e));
          return r.top > listTop + 10 && r.bottom < keyboardTop;
        }).toList();
    for (var i = 0; i < 8 && onScreen().isEmpty; i++) {
      await t.drag(list, const Offset(0, 80));
      await settle();
    }
    final visible = onScreen();
    expect(visible, isNotEmpty, reason: 'a payment field is on screen above the keyboard');
    await t.tap(find.byElementPredicate((x) => x == visible.first));
    await t.pump();
    expect(editing(), isTrue);
    final header = t.getRect(find.text('Profile Details'));
    await t.tapAt(Offset(header.right + 40, header.center.dy));
    await t.pump();
    expect(editing(), isFalse, reason: 'a tap on blank space closes the number pad (it has no Done key)');
  });
}
