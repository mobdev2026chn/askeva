import 'dart:convert';

import 'package:askeva_app/api/app_scope.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/api/whatsapp_display_name.dart';
import 'package:askeva_app/screens/profile_screen.dart';
import 'package:askeva_app/shell/app_nav.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Profile › WhatsApp Display Name, as on my.askeva.io: shows the name and its
// review status, edits it (PATCH /users/profile/display-name) after a
// confirm, and looks up a pending change.
void main() {
  group('WhatsAppDisplayName', () {
    test('reads the reply, wrapped or not', () {
      final d = WhatsAppDisplayName.fromJson({'displayName': ' Tunepath Technologies ', 'nameStatus': 'APPROVED', 'hasMetaToken': true});
      expect(d.displayName, 'Tunepath Technologies');
      expect(d.nameStatus, 'APPROVED');
      expect(d.hasMetaToken, isTrue);
      expect(WhatsAppDisplayName.fromJson({'data': {'displayName': 'X', 'nameStatus': 'PENDING'}}).displayName, 'X');
      expect(WhatsAppDisplayName.fromJson('oops').displayName, isEmpty);
      expect(WhatsAppDisplayName.fromJson({'displayName': 'Y'}).hasMetaToken, isFalse);
    });

    test("status label and colour follow the web's", () {
      expect(WhatsAppDisplayName.statusLabel('available_without_review'), 'AVAILABLE WITHOUT REVIEW');
      expect(WhatsAppDisplayName.tone('APPROVED'), DisplayNameTone.approved);
      expect(WhatsAppDisplayName.tone('verified'), DisplayNameTone.approved);
      expect(WhatsAppDisplayName.tone('AVAILABLE_WITHOUT_REVIEW'), DisplayNameTone.approved);
      expect(WhatsAppDisplayName.tone('DECLINED'), DisplayNameTone.declined);
      expect(WhatsAppDisplayName.tone('PENDING_REVIEW'), DisplayNameTone.pending);
      expect(WhatsAppDisplayName.tone(''), DisplayNameTone.pending);
    });

    test('a pending request', () {
      final r = DisplayNameRequest.fromJson({'newDisplayName': 'Tunepath Tech', 'newNameStatus': 'PENDING_REVIEW'});
      expect(r.isPending, isTrue);
      expect(r.newNameStatus, 'PENDING_REVIEW');
      expect(DisplayNameRequest.fromJson({}).isPending, isFalse);
    });
  });

  testWidgets('Profile › edit the WhatsApp display name and view its status', (t) async {
    SharedPreferences.setMockInitialValues({});
    await t.binding.setSurfaceSize(const Size(390, 1600));
    addTearDown(() => t.binding.setSurfaceSize(null));

    final patched = <Object?>[];
    var displayName = 'Tunepath Technologies';
    final client = MockClient((req) async {
      final p = req.url.path;
      if (p.endsWith('/users/profile/display-name/status')) {
        return http.Response(jsonEncode({'newDisplayName': 'Tunepath Tech', 'newNameStatus': 'PENDING_REVIEW'}), 200);
      }
      if (p.endsWith('/users/profile/display-name')) {
        if (req.method == 'PATCH') {
          patched.add(jsonDecode(req.body));
          displayName = (jsonDecode(req.body) as Map)['displayName'] as String;
          return http.Response(jsonEncode({'message': 'Submitted'}), 200);
        }
        return http.Response(jsonEncode({'displayName': displayName, 'nameStatus': 'APPROVED', 'hasMetaToken': true}), 200);
      }
      if (p.endsWith('/users/profile')) return http.Response(jsonEncode({'name': 'Eshan', 'email': 'owner@example.com'}), 200);
      if (p.endsWith('/userattr')) {
        return http.Response(jsonEncode({'data': {'username': 'Eshan', 'businessWhatsappNumber': '917200440497'}}), 200);
      }
      return http.Response('[]', 200);
    });

    Future<void> pumpFor(int frames) async {
      for (var i = 0; i < frames; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await t.pump(const Duration(milliseconds: 50));
      }
    }

    await http.runWithClient(() async {
      await t.pumpWidget(AppScope(
        services: AppServices(Session()),
        child: MaterialApp(
          home: AppNav(
            current: AppRoute.profile,
            goTo: (_) {},
            openDrawer: () {},
            toast: (_) {},
            child: const Scaffold(body: ProfileScreen()),
          ),
        ),
      ));
      await pumpFor(30);
      while (t.takeException() != null) {}

      expect(find.text('WhatsApp Display Name'), findsOneWidget);
      expect(find.text('Tunepath Technologies'), findsOneWidget);
      expect(find.text('APPROVED'), findsOneWidget);

      // Status lookup (the account has a Meta token).
      await t.tap(find.byIcon(Icons.sync_rounded));
      await pumpFor(10);
      expect(find.text('Display Name Status'), findsOneWidget);
      expect(find.text('Tunepath Tech'), findsOneWidget);
      expect(find.text('PENDING REVIEW'), findsOneWidget);
      await t.tap(find.descendant(of: find.byType(AlertDialog), matching: find.byIcon(Icons.close_rounded)));
      await pumpFor(10);

      // Edit: an empty name is refused, then a new one is confirmed and sent.
      final editButton = find.descendant(
        of: find.ancestor(of: find.text('WhatsApp Display Name'), matching: find.byType(Column)).first,
        matching: find.byIcon(Icons.edit_outlined),
      );
      await t.tap(editButton);
      await pumpFor(10);
      expect(find.text('Edit Display Name'), findsOneWidget);
      final field = find.descendant(of: find.byType(BottomSheet), matching: find.byType(TextField));
      await t.enterText(field, '   ');
      await t.tap(find.text('Save'));
      await pumpFor(5);
      expect(find.text('Confirm Display Name'), findsNothing);
      expect(patched, isEmpty);

      await t.enterText(field, '  Tunepath AI ');
      await t.tap(find.text('Save'));
      await pumpFor(10);
      expect(find.text('Confirm Display Name'), findsOneWidget);
      expect(find.text('Tunepath AI'), findsOneWidget);
      await t.tap(find.text('OK'));
      await pumpFor(20);
      while (t.takeException() != null) {}

      expect(patched, [
        {'displayName': 'Tunepath AI'},
      ]);
      expect(find.text('Edit Display Name'), findsNothing);
      expect(find.text('Tunepath AI'), findsOneWidget, reason: 'the card reloads the name');
      await t.pump(const Duration(seconds: 4)); // let the toasts time out
    }, () => client);
  });
}
