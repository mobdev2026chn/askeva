import 'package:askeva_app/theme/app_fonts.dart';
import 'package:askeva_app/theme/app_typography.dart';
import 'package:askeva_app/theme/chat_style.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('chatPhoneLabel (display only)', () {
    test('groups an Indian number like the Live Chat design', () {
      expect(chatPhoneLabel('919003145672'), '+91 90031 45672');
      expect(chatPhoneLabel('+919003145672'), '+91 90031 45672');
    });
    test('other numbers just get a plus', () {
      expect(chatPhoneLabel('14155550123'), '+14155550123');
    });
    test('names and short codes are left alone', () {
      expect(chatPhoneLabel('Sneha Reddy'), 'Sneha Reddy');
      expect(chatPhoneLabel('12345'), '12345');
      expect(chatPhoneLabel(''), '');
    });
  });

  test('chat text uses the app text font, a step lighter than the Poppins weights', () {
    final s = AppText.chat(weight: FontWeight.w800);
    expect(s.fontFamily, AppFonts.sans);
    expect(s.fontWeight, FontWeight.w700);
    expect(AppText.chat(weight: FontWeight.w400).fontWeight, FontWeight.w400);
    expect(AppText.serif().fontFamily, AppFonts.display);
    expect(AppText.mono().fontFamily, 'SpaceMono');
  });

  testWidgets('ChatAvatar: initials in the heading font, a person icon for numbers, unread badge on the corner', (t) async {
    await t.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: Column(children: [
          ChatAvatar(initials: 'SR', unread: 3),
          ChatAvatar(initials: '91'),
        ]),
      ),
    ));
    final initials = t.widget<Text>(find.text('SR'));
    expect(initials.style?.fontFamily, AppFonts.display);
    expect(find.text('3'), findsOneWidget);
    expect(find.text('91'), findsNothing);
    expect(find.byIcon(Icons.person_outline_rounded), findsOneWidget);
  });

  testWidgets('ChatNewPill shows the unread count', (t) async {
    await t.pumpWidget(const MaterialApp(home: Scaffold(body: ChatNewPill(count: 9))));
    expect(find.text('9 new'), findsOneWidget);
  });
}
