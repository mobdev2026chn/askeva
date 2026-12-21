import 'dart:convert';

import 'package:askeva_app/api/app_scope.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/screens/group_contacts_screen.dart';
import 'package:askeva_app/theme/app_theme.dart';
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
  while (t.takeException() != null) {}
}

// Contacts › Manage Groups › a group: its contacts, loaded with the web's
// POST /contacts/groupsByName {group}, in the web's columns.
void main() {
  test('reads numbers and attributes the way the web table shows them', () {
    expect(groupContactNumber({'contactNumber': '9751311181', 'countryCode': '+91'}), '919751311181');
    expect(groupContactNumber({'contactNumber': '919751311181', 'countryCode': '91'}), '919751311181');
    expect(groupContactValue({'doctor': 'Ravi'}, 'doctor'), 'Ravi');
    expect(groupContactValue({'attributes': {'mode': 'UPI'}}, 'mode'), 'UPI');
    expect(groupContactValue({}, 'mode'), '');
  });

  testWidgets('shows the group\'s contacts with groups, tags and attributes', (t) async {
    SharedPreferences.setMockInitialValues({});
    final asked = <Map>[];
    await http.runWithClient(() async {
      await t.pumpWidget(AppScope(
        services: AppServices(Session()),
        child: MaterialApp(
          theme: AppTheme.light,
          home: const GroupContactsScreen(group: 'test', attributeKeys: ['doctor']),
        ),
      ));
      await _settle(t);
      expect(asked.single, {'group': 'test'});
      expect(find.text('Contacts in test'), findsOneWidget);
      expect(find.text('2 contacts'), findsOneWidget);
      expect(find.text('SWITCH OFF'), findsOneWidget);
      expect(find.text('919751311181'), findsOneWidget);
      expect(find.text('Test 1'), findsNWidgets(2));
      expect(find.text('doctor'), findsOneWidget);
      expect(find.text('Dr. Rao'), findsOneWidget);
    }, () => MockClient((req) async {
          if (req.url.path.endsWith('/contacts/groupsByName')) {
            asked.add(jsonDecode(req.body) as Map);
            return http.Response(
                jsonEncode({
                  'data': [
                    {'contactName': 'SWITCH OFF', 'contactNumber': '919751311181', 'groups': ['test'], 'tags': ['Test 1']},
                    {'contactName': 'RANDOM', 'contactNumber': '919043724025', 'groups': ['test'], 'tags': ['Test 1'], 'doctor': 'Dr. Rao'},
                  ]
                }),
                200);
          }
          return http.Response('{}', 200);
        }));
  });
}
