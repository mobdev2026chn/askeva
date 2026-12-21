import 'package:askeva_app/screens/detail_screens.dart' show appointmentDateTime12h, rescheduleHistoryRows;
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Reschedule History shows the entry description, date and time, as on the web', () {
    final t = DateTime(2026, 12, 18, 11, 6);
    final rows = rescheduleHistoryRows([
      {'description': 'test', 'timestamp': t.toUtc().toIso8601String()},
      {'description': '', 'timestamp': 'bad'},
    ]);
    expect(rows[0], ('test', '18/12/2026', '11:06 am'));
    expect(rows[1], ('-', '-', '-'));
    expect(rescheduleHistoryRows(null), isEmpty);
  });

  test('appointment times show AM/PM, as on the web', () {
    expect(appointmentDateTime12h(DateTime(2026, 12, 18, 13, 20)), '18/12/2026 01:20 PM');
    expect(appointmentDateTime12h(DateTime(2026, 12, 18, 0, 5)), '18/12/2026 12:05 AM');
    expect(appointmentDateTime12h(DateTime(2026, 12, 18, 12, 0)), '18/12/2026 12:00 PM');
  });
}
