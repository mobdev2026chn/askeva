import 'package:askeva_app/api/auth_repository.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Login Activity rows follow the web: first 10, time, IP, device', () {
    final at = DateTime(2026, 12, 19, 16, 18, 10);
    final rows = loginHistoryEntries({
      'loginHistory': [
        for (var i = 0; i < 12; i++)
          {
            'timestamp': at.toUtc().toIso8601String(),
            'ipAddress': '::1',
            'deviceInfo': {'type': 'Desktop', 'os': 'Windows', 'browser': 'Chrome'},
          },
      ],
    });
    expect(rows, hasLength(10));
    expect(rows.first['date'], '19/12/2026, 04:18:10 pm');
    expect(rows.first['ip'], '::1');
    expect(rows.first['device'], 'Desktop, Windows, Chrome');
  });

  test('no history: an empty list, not sample rows', () {
    expect(loginHistoryEntries({'loginHistory': []}), isEmpty);
    expect(loginHistoryEntries(null), isEmpty);
  });
}
