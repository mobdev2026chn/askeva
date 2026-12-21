import 'package:askeva_app/api/app_scope.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/screens/login_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// The eye shows the password's state, as on my.askeva.io: slashed while it's
// hidden, open while it's visible.
void main() {
  testWidgets('Login: the eye matches whether the password is shown', (t) async {
    SharedPreferences.setMockInitialValues({});
    await t.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(AppScope(
      services: AppServices(Session()),
      child: const MaterialApp(home: LoginScreen()),
    ));
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    while (t.takeException() != null) {}

    final password = find.widgetWithText(TextField, 'Enter your password');
    bool obscured() => t.widget<EditableText>(find.descendant(of: password, matching: find.byType(EditableText))).obscureText;
    final eye = find.descendant(of: password, matching: find.byWidgetPredicate((w) => w is Icon && (w.icon == Icons.visibility_outlined || w.icon == Icons.visibility_off_outlined)));

    expect(obscured(), isTrue);
    expect(t.widget<Icon>(eye).icon, Icons.visibility_off_outlined, reason: 'hidden password → slashed eye');

    await t.tap(eye);
    await t.pump();
    expect(obscured(), isFalse);
    expect(t.widget<Icon>(eye).icon, Icons.visibility_outlined, reason: 'visible password → open eye');

    await t.tap(eye);
    await t.pump();
    expect(obscured(), isTrue);
    expect(t.widget<Icon>(eye).icon, Icons.visibility_off_outlined);
  });
}
