import 'dart:convert';

import 'package:askeva_app/api/app_scope.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/theme/app_theme.dart';
import 'package:askeva_app/widgets/appointment_sheets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A form label: its text, with or without the red " *" of a required field.
Finder _label(String text) => find.byWidgetPredicate((w) {
      if (w is! RichText) return false;
      final plain = w.text.toPlainText();
      return plain == text || plain == "$text *";
    });

Future<void> _settle(WidgetTester t, [int rounds = 10]) async {
  for (var i = 0; i < rounds; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await t.pump(const Duration(milliseconds: 50));
  }
  while (t.takeException() != null) {}
}

// Booking Settings fields: two built-in ones plus custom ones of every type.
final _fields = <Map<String, dynamic>>[
  {'fieldKey': 'name', 'fieldName': 'Name', 'fieldType': 'input', 'displayInForm': true},
  {'fieldKey': 'description', 'fieldName': 'Description', 'fieldType': 'textarea', 'displayInForm': true},
  {'fieldKey': 'a_b', 'fieldName': 'A / B', 'fieldType': 'checkbox', 'options': ['Test 1', 'Test 2', 'Test 3'], 'displayInForm': true},
  {'fieldKey': 'test', 'fieldName': 'test', 'fieldType': 'input', 'placeholder': 'Enter test', 'displayInForm': true},
  {'fieldKey': 'book', 'fieldName': 'book', 'fieldType': 'input', 'mandatory': true, 'displayInForm': true},
  {'fieldKey': 'plan', 'fieldName': 'Plan', 'fieldType': 'select', 'options': ['Gold', 'Silver'], 'displayInForm': true},
  {'fieldKey': 'visit', 'fieldName': 'Visit', 'fieldType': 'radio', 'options': ['First', 'Follow-up'], 'displayInForm': true},
  {'fieldKey': 'count', 'fieldName': 'Count', 'fieldType': 'number', 'displayInForm': true},
  {'fieldKey': 'secret', 'fieldName': 'Secret', 'fieldType': 'input', 'displayInForm': false},
];

// Appointments › New appointment shows the custom fields from Booking Settings
// and saves their answers, as on the web.
void main() {
  test('custom fields are the form fields the sheet doesn\'t draw itself', () {
    expect(customBookingFormFields(_fields).map((f) => f['fieldKey']), ['a_b', 'test', 'book', 'plan', 'visit', 'count']);
    expect(bookingFieldKind('checkbox'), 'checkbox');
    expect(bookingFieldKind('MultipleChoice'), 'checkbox');
    expect(bookingFieldKind('radio'), 'radio');
    expect(bookingFieldKind('select'), 'select');
    expect(bookingFieldKind('textarea'), 'textarea');
    expect(bookingFieldKind('number'), 'number');
    expect(bookingFieldKind('date'), 'date');
    expect(bookingFieldKind('input'), 'text');
    expect(bookingFieldKind(null), 'text');
  });

  testWidgets('custom fields show, are required when set so, and are saved', (t) async {
    SharedPreferences.setMockInitialValues({});
    // A tall phone, so the whole form is built without scrolling.
    t.view.physicalSize = const Size(390, 4200);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    final created = <Map<String, dynamic>>[];

    await http.runWithClient(() async {
      // As in the app, AppScope sits above MaterialApp, so the sheet's route sees it.
      await t.pumpWidget(AppScope(
        services: AppServices(Session()),
        child: MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: TextButton(onPressed: () => showNewAppointmentSheet(ctx), child: const Text('Open')),
              ),
            ),
          ),
        ),
      ));
      await t.tap(find.text('Open'));
      await _settle(t, 20);

      // Every custom field shown in the form, by type; the hidden one isn't.
      for (final label in ['A / B', 'test', 'book', 'Plan', 'Visit', 'Count']) {
        expect(_label(label), findsOneWidget, reason: '"$label" is a custom field');
      }
      expect(_label('Secret'), findsNothing, reason: 'not shown in the form');
      expect(_label('book').evaluate().single.widget, isA<RichText>());
      expect((_label('book').evaluate().single.widget as RichText).text.toPlainText(), 'book *', reason: 'required');
      for (final o in ['Test 1', 'Test 2', 'Test 3', 'First', 'Follow-up']) {
        expect(find.text(o), findsOneWidget);
      }

      // The built-in details.
      await t.enterText(find.widgetWithText(TextField, 'Search existing customer or enter name'), 'Ravi');
      await t.enterText(find.widgetWithText(TextField, 'Enter mobile number'), '9876543210');
      await _settle(t, 4);
      await t.tap(find.text('Select Department'));
      await _settle(t, 6);
      await t.tap(find.text('General').last);
      await _settle(t, 6);
      await t.tap(find.text('TMRW'));
      await _settle(t, 6);
      await t.tap(find.text('10:00 - 10:15'));
      await _settle(t, 2);

      // Custom answers.
      await t.tap(find.text('Test 3'));
      await t.tap(find.text('Test 1'));
      await t.enterText(find.widgetWithText(TextField, 'Enter test'), 'hello');
      await t.tap(find.text('Follow-up'));
      await t.enterText(find.widgetWithText(TextField, 'Enter count'), '3');
      await t.tap(find.text('Select Plan'));
      await _settle(t, 6);
      await t.tap(find.text('Gold'));
      await _settle(t, 6);

      // "book" is required.
      await t.tap(find.text('Create Appointment'));
      await _settle(t, 4);
      expect(find.text('Please input the book!'), findsOneWidget);
      expect(created, isEmpty);

      await t.enterText(find.widgetWithText(TextField, 'Enter book'), 'Novel');
      await t.pump(const Duration(seconds: 4)); // let the message go
      await _settle(t, 2);
      await t.tap(find.text('Create Appointment'));
      await _settle(t, 8);

      expect(created, hasLength(1));
      final body = created.single;
      expect(body['name'], 'Ravi');
      expect(body['a_b'], ['Test 1', 'Test 3'], reason: 'checkbox answers as a list, in the configured order');
      expect(body['test'], 'hello');
      expect(body['book'], 'Novel');
      expect(body['plan'], 'Gold');
      expect(body['visit'], 'Follow-up');
      expect(body['count'], 3);
      expect(body.containsKey('secret'), isFalse);
    }, () => MockClient((req) async {
          final path = req.url.path;
          if (req.method == 'POST' && path.endsWith('/booking-configuration/appointments')) {
            created.add((jsonDecode(req.body) as Map).cast<String, dynamic>());
            return http.Response('{"success":true}', 200);
          }
          if (path.endsWith('/booking-configuration')) {
            return http.Response(jsonEncode({'data': {'bookingFields': _fields}}), 200);
          }
          if (path.endsWith('/agents')) {
            return http.Response(jsonEncode({
              'data': [
                {
                  '_id': 'ag1',
                  'username': 'admin',
                  'email': 'admin@x.com',
                  'role': 'admin',
                  'config': {
                    'appointment': {
                      'department': 'General',
                      'occupancyPerSlot': 2,
                      'calculatedSlots': [
                        {'slot': '10:00 - 10:15'},
                        {'slot': '10:15 - 10:30'},
                      ],
                    },
                  },
                },
              ],
            }), 200);
          }
          if (path.endsWith('/general/countries')) {
            return http.Response(jsonEncode({'data': [{'name': 'India', 'dial_code': '91', 'code': 'IN'}]}), 200);
          }
          return http.Response('{}', 200);
        }));
    while (t.takeException() != null) {}
    await t.pump(const Duration(seconds: 4));
  });
}
