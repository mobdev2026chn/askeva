import 'package:askeva_app/api/chat_repository.dart';
import 'package:askeva_app/screens/contacts_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('parseBlockedContactsCsv', () {
    test('parses CountryCode,Mobile header and normalizes + and prefixed numbers', () {
      const csv = '\uFEFFCountryCode,Mobile\n'
          '+91,98765 43210\n'
          '91,919751311110\n'
          '1,(415) 555-1234\n';
      expect(parseBlockedContactsCsv(csv), [
        {'countryCode': '91', 'mobile': '9876543210'},
        {'countryCode': '91', 'mobile': '9751311110'},
        {'countryCode': '1', 'mobile': '4155551234'},
      ]);
    });

    test('parses Name,Mobile and multi-column headers without misreading name as countryCode', () {
      const nameMobile = 'Name,Mobile\n'
          '"Doe, John",919876543210\n'
          'Alice,9876543211\n';
      expect(parseBlockedContactsCsv(nameMobile), [
        {'countryCode': '91', 'mobile': '9876543210'},
        {'countryCode': '91', 'mobile': '9876543211'},
      ]);

      const fullExport = 'S.No,Contact Name,Country Code,Phone Number\n'
          '1,Accountant,91,9751311110\n'
          '2,Bob,+44,7700900123\n';
      expect(parseBlockedContactsCsv(fullExport), [
        {'countryCode': '91', 'mobile': '9751311110'},
        {'countryCode': '44', 'mobile': '7700900123'},
      ]);
    });

    test('parses single-column and headerless CSVs, deduplicates, and skips invalid rows', () {
      const singleCol = 'mobile\n9876543210\n9876543210\n12345\n';
      expect(parseBlockedContactsCsv(singleCol), [
        {'countryCode': '91', 'mobile': '9876543210'},
      ]);

      const headerless = 'John;9876543210\n+91;9751311110\n9876543212\n';
      expect(parseBlockedContactsCsv(headerless), [
        {'countryCode': '91', 'mobile': '9876543210'},
        {'countryCode': '91', 'mobile': '9751311110'},
        {'countryCode': '91', 'mobile': '9876543212'},
      ]);
    });
  });

  group('BulkBlockResult.fromResponse', () {
    test('reads explicit counts and failure flags across response shapes', () {
      final ok = BulkBlockResult.fromResponse({
        'success': true,
        'data': {'blockedCount': 5, 'failedCount': 1},
        'message': '5 blocked',
      });
      expect(ok.success, isTrue);
      expect(ok.blockedCount, 5);
      expect(ok.failedCount, 1);
      expect(ok.message, '5 blocked');

      final zero = BulkBlockResult.fromResponse({
        'status': false,
        'modifiedCount': 0,
        'message': 'No users matched',
      });
      expect(zero.success, isFalse);
      expect(zero.blockedCount, 0);
      expect(zero.message, 'No users matched');

      final ambiguous = BulkBlockResult.fromResponse({'message': 'OK'});
      expect(ambiguous.success, isTrue);
      expect(ambiguous.blockedCount, isNull);
    });
  });
}
