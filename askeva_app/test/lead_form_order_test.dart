import 'dart:convert';

import 'package:askeva_app/api/app_scope.dart';
import 'package:askeva_app/api/dto.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/theme/app_theme.dart';
import 'package:askeva_app/widgets/leads_extra.dart';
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

MockClient _server() => MockClient((req) async {
      if (req.url.path.endsWith('/agents')) {
        return http.Response(jsonEncode({
          'data': [
            {'_id': 'a1', 'name': 'Asha', 'email': 'asha@example.com', 'role': 'admin', 'status': 'Active', 'active': true},
          ],
        }), 200);
      }
      return http.Response('{}', 200);
    });

/// Opens the lead form (new, or editing [lead]) and lets it load.
Future<void> _open(WidgetTester t, {LeadDto? lead}) async {
  await t.pumpWidget(AppScope(
    services: AppServices(Session()),
    child: MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showLeadForm(context, lead: lead, companies: const [], sources: const [], agents: const []),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  ));
  await t.tap(find.text('open'));
  await _settle(t, 15);
}

double _y(WidgetTester t, Pattern label) => t.getTopLeft(find.textContaining(label).first).dy;

// Leads › New Lead follows the web's "Add New Lead" order — Source, Assigned
// To, Status, then Name, Company, Mobile, Email — and Status shows only once
// the lead is assigned to someone.
void main() {
  test('orderLeadFormFields: the web\'s order, custom fields after', () {
    Map<String, dynamic> f(String name, [int? order]) => {'fieldName': name, 'order': ?order};
    final ordered = orderLeadFormFields([
      f('Description'), f('Custom B', 2), f('Email'), f('City'), f('Mobile'), f('Name'), f('Status'),
      f('Custom A', 1), f('Website'), f('Company'), f('Country Code'), f('Tags'), f('Assigned'),
      f('Position'), f('Source'), f('Address'), f('Country'), f('Lead Value'), f('Product'), f('Custom C'),
    ]);
    expect(ordered.map((e) => e['fieldName']), [
      'Source', 'Assigned', 'Status', 'Tags', 'Name', 'Company', 'Country Code', 'Mobile', 'Email',
      'Position', 'Product', 'Address', 'Website', 'City', 'Lead Value', 'Country', 'Description',
      'Custom A', 'Custom B', 'Custom C',
    ]);
  });

  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('New Lead: Source, Assigned To, then Name…; Status after assigning', (t) async {
    await t.binding.setSurfaceSize(const Size(390, 2400)); // the whole form on screen
    addTearDown(() => t.binding.setSurfaceSize(null));

    await http.runWithClient(() async {
      await _open(t);

      final source = _y(t, RegExp(r'^(Lead )?Source'));
      final assigned = _y(t, RegExp(r'^Assigned To'));
      final name = _y(t, RegExp(r'^Name'));
      final company = _y(t, RegExp(r'^Company'));
      final mobile = _y(t, RegExp(r'^Mobile'));
      final email = _y(t, RegExp(r'^Email'));
      final position = _y(t, RegExp(r'^Position'));
      expect(source, lessThan(assigned));
      expect(assigned, lessThan(name));
      expect(name, lessThan(company));
      expect(company, lessThan(mobile));
      expect(mobile, lessThan(email));
      expect(email, lessThan(position));

      // No assignee yet: no Status at all (not even greyed out).
      expect(find.textContaining(RegExp(r'^Status')), findsNothing);
      expect(find.text('Contacted'), findsNothing);
      expect(find.textContaining('Please assign a person'), findsNothing);

      // Assign someone: Status appears, between Assigned To and Name.
      await t.tap(find.text('Select agent'));
      await _settle(t, 4);
      await t.tap(find.text('Asha').last);
      await _settle(t, 4);
      expect(find.textContaining(RegExp(r'^Status')), findsOneWidget);
      expect(find.text('Contacted'), findsOneWidget);
      final status = _y(t, RegExp(r'^Status'));
      expect(status, greaterThan(_y(t, RegExp(r'^Assigned To'))));
      expect(status, lessThan(_y(t, RegExp(r'^Name'))));
    }, _server);
    while (t.takeException() != null) {}
    await t.pump(const Duration(seconds: 4));
  });

  testWidgets('Edit Lead: an assigned lead shows its Status', (t) async {
    await t.binding.setSurfaceSize(const Size(390, 2400));
    addTearDown(() => t.binding.setSurfaceSize(null));

    await http.runWithClient(() async {
      await _open(t, lead: LeadDto.fromJson({
        '_id': 'l1',
        'name': 'Navi',
        'countryCode': '91',
        'mobile': '9360474181',
        'status': 'Contacted',
        'assigned': 'Asha',
        'assignedTo': 'Asha',
      }));
      expect(find.textContaining(RegExp(r'^Status')), findsOneWidget);
    }, _server);
    while (t.takeException() != null) {}
    await t.pump(const Duration(seconds: 4));
  });
}
