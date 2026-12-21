import 'package:askeva_app/api/app_scope.dart';
import 'package:askeva_app/api/dto.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/widgets/common.dart' show CountryCodesHelper;
import 'package:askeva_app/widgets/leads_sheets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Send Template › Additional Recipients: the country code lists every
// country (searchable, India first) like my.askeva.io — not just six.
void main() {
  test('the country list has every country, India first, then A–Z', () {
    final list = CountryCodesHelper.countryCodesList;
    expect(list.length, greaterThan(190));
    expect(list.first['code'], '91');
    expect(list[1]['name'], 'Afghanistan');
    expect(list.map((c) => c['code']), containsAll(['1', '44', '971', '61', '65', '355', '880', '27']));
  });

  testWidgets('a recipient can pick any country code', (t) async {
    SharedPreferences.setMockInitialValues({});
    await t.binding.setSurfaceSize(const Size(390, 900));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final lead = LeadDto.fromJson({'_id': 'lead-1', 'name': 'Kannadiyar', 'mobile': '7904532349', 'countryCode': '91'});

    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await t.pump(const Duration(milliseconds: 50));
      }
    }

    await http.runWithClient(() async {
      await t.pumpWidget(AppScope(
        services: AppServices(Session()),
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(onPressed: () => showTemplateSheet(context, lead), child: const Text('open')),
            ),
          ),
        ),
      ));
      await t.tap(find.text('open'));
      await settle();

      await t.tap(find.text('+ Add Recipient'));
      await settle();
      expect(find.text('+91 India'), findsOneWidget, reason: 'defaults to India');

      await t.tap(find.text('+91 India'));
      await settle();
      expect(find.text('Select Country Code'), findsOneWidget);
      expect(find.text('+93 (Afghanistan)'), findsOneWidget, reason: 'the full list, not six codes');

      await t.enterText(find.widgetWithText(TextField, 'Search country or code...'), 'alban');
      await settle();
      await t.tap(find.text('+355 (Albania)'));
      await settle();
    }, () => MockClient((_) async => http.Response('[]', 200)));
    while (t.takeException() != null) {}

    expect(find.text('Select Country Code'), findsNothing);
    expect(find.text('+355 Albania'), findsOneWidget);
  });
}
