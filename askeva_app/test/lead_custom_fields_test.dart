import 'dart:convert';

import 'package:askeva_app/api/app_scope.dart';
import 'package:askeva_app/api/dto.dart';
import 'package:askeva_app/api/lead_custom_fields.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/screens/lead_detail_screen.dart';
import 'package:askeva_app/widgets/leads_extra.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Lead Profile › Custom Fields: like my.askeva.io, a lead's custom values
// (top-level `custom_…` keys named by GET /lead-configuration) are listed in
// their own section, and the Edit Lead form reads/writes those same keys.
void main() {
  final leadFields = [
    {'fieldName': 'Name', 'fieldKey': 'name', 'fieldType': 'input', 'displayInTable': true, 'mandatory': true},
    {'fieldName': 'Mobile', 'fieldKey': 'mobile', 'fieldType': 'input', 'displayInTable': true, 'mandatory': true},
    {'fieldName': 'Source', 'fieldKey': 'source', 'fieldType': 'select', 'displayInTable': true, 'mandatory': false, 'options': ['Website']},
    {'fieldName': 'Membership', 'fieldKey': 'custom_field_1759410270001', 'fieldType': 'input', 'displayInTable': true, 'mandatory': false},
    {'fieldName': 'Customer Email', 'fieldKey': 'custom_field_1759410270002', 'fieldType': 'input', 'displayInTable': true, 'mandatory': false},
    {'fieldName': 'Referral Code', 'fieldKey': 'custom_field_1759410270003', 'fieldType': 'input', 'displayInTable': false, 'mandatory': false},
  ];

  Map<String, dynamic> leadJson({Map<String, dynamic> extra = const {}}) => {
        '_id': 'lead-1',
        'name': 'Asha',
        'mobile': '9876543210',
        'countryCode': '91',
        'status': 'New Lead',
        'source': 'Website',
        'createdAt': '2026-12-09T07:06:00.000Z',
        ...extra,
      };

  test('leadCustomFieldValues keeps filled custom_ fields in configuration order', () {
    final values = leadCustomFieldValues(leadFields, {
      'name': 'Asha',
      'custom_field_1759410270003': 'REF42',
      'custom_field_1759410270001': 'Gold',
      'custom_field_1759410270002': '',
    });
    expect(values.map((v) => (v.name, v.value)), [('Membership', 'Gold'), ('Referral Code', 'REF42')]);
    expect(leadCustomFieldValues(leadFields, {'custom_field_1759410270001': null}), isEmpty);
    expect(leadCustomFieldValues(leadFields, {'custom_field_1759410270001': ['a', 'b']}).single.value, 'a, b');
    expect(leadCustomFieldValues(leadFields, null), isEmpty);
  });

  Future<void> openDetail(WidgetTester t, Map<String, dynamic> json) async {
    SharedPreferences.setMockInitialValues({});
    await t.binding.setSurfaceSize(const Size(390, 2000));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await http.runWithClient(() async {
      await t.pumpWidget(AppScope(
        services: AppServices(Session()),
        child: MaterialApp(home: LeadDetailScreen(lead: LeadDto.fromJson(json))),
      ));
      for (var i = 0; i < 15; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await t.pump(const Duration(milliseconds: 50));
      }
    }, () => MockClient((req) async {
          if (req.url.path.endsWith('/lead-configuration/leads/lead-1')) return http.Response(jsonEncode({'data': json}), 200);
          if (req.url.path.endsWith('/lead-configuration')) return http.Response(jsonEncode({'data': {'leadFields': leadFields}}), 200);
          return http.Response('[]', 200);
        }));
    while (t.takeException() != null) {}
  }

  testWidgets('Profile Details shows the Custom Fields section', (t) async {
    await openDetail(t, leadJson(extra: {
      'custom_field_1759410270001': 'Gold',
      'custom_field_1759410270002': 'asha@example.com',
      'custom_field_1759410270003': '',
    }));
    expect(find.text('Custom Fields'), findsOneWidget);
    expect(find.text('Membership'), findsOneWidget);
    expect(find.text('Gold'), findsOneWidget);
    expect(find.text('Customer Email'), findsOneWidget);
    expect(find.text('asha@example.com'), findsOneWidget);
    expect(find.text('Referral Code'), findsNothing, reason: 'empty values are left out, as on the web');
    // Sits between Additional Information and Description History.
    double y(String s) => t.getTopLeft(find.text(s)).dy;
    expect(y('Additional Information') < y('Custom Fields'), isTrue);
    expect(y('Custom Fields') < y('Description History'), isTrue);
  });

  testWidgets('no custom values → no Custom Fields section', (t) async {
    await openDetail(t, leadJson());
    expect(find.text('Custom Fields'), findsNothing);
    expect(find.text('Description History'), findsOneWidget);
  });

  testWidgets('Edit Lead loads and saves custom values under their fieldKey', (t) async {
    SharedPreferences.setMockInitialValues({});
    await t.binding.setSurfaceSize(const Size(390, 2400));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final lead = LeadDto.fromJson(leadJson(extra: {'custom_field_1759410270001': 'Gold', 'assignedTo': 'Ravi'}));
    Map<String, dynamic>? sent;
    final client = MockClient((req) async {
      if (req.method == 'PUT' && req.url.path.endsWith('/lead-configuration/leads/lead-1')) {
        sent = (jsonDecode(req.body) as Map).cast<String, dynamic>();
        return http.Response(jsonEncode({'data': leadJson()}), 200);
      }
      if (req.url.path.endsWith('/lead-configuration')) return http.Response(jsonEncode({'data': {'leadFields': leadFields}}), 200);
      return http.Response('[]', 200);
    });
    await http.runWithClient(() async {
      await t.pumpWidget(AppScope(
        services: AppServices(Session()),
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showLeadForm(context, lead: lead, companies: const [], sources: const ['Website'], agents: const []),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ));
      await t.tap(find.text('open'));
      for (var i = 0; i < 20; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await t.pump(const Duration(milliseconds: 50));
      }

      final membership = find.widgetWithText(TextField, 'Gold');
      expect(membership, findsOneWidget, reason: "the web's saved value is prefilled");
      await t.enterText(membership, 'Platinum');
      await t.pump();

      final save = find.text('Save Changes');
      await t.ensureVisible(save);
      await t.pump();
      await t.tap(save);
      for (var i = 0; i < 20; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await t.pump(const Duration(milliseconds: 50));
      }
    }, () => client);
    await t.pump(const Duration(seconds: 4));
    while (t.takeException() != null) {}

    expect(sent, isNotNull, reason: 'the lead was saved');
    expect(sent!['custom_field_1759410270001'], 'Platinum');
    expect(sent!.keys.where((k) => k.startsWith('cf_')), isEmpty, reason: 'no app-only keys');
  });
}
