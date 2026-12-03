import 'package:askeva_app/screens/conversation_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('templateButtonVars', () {
    test('a link button with {{1}} needs its value, keyed by button index', () {
      expect(
        templateButtonVars({
          'actions': [
            {'type': 'phone', 'value': '+919999999999'},
            {'type': 'url', 'text': 'go to', 'url': 'https://example.com/track/{{1}}'},
          ],
        }),
        ['{{1}}_action_1'],
      );
    });

    test('a fixed link button needs nothing', () {
      expect(templateButtonVars({'actions': [{'type': 'url', 'url': 'https://example.com'}]}), isEmpty);
    });

    test('a coupon button needs the coupon code', () {
      expect(templateButtonVars({'actions': [{'type': 'coupon'}]}), ['Coupon code']);
    });

    test('no actions', () {
      expect(templateButtonVars({'message': 'Hi'}), isEmpty);
    });
  });
}
