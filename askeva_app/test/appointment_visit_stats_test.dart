import 'package:askeva_app/api/appointment_activity.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Visit Statistics come from the server stats, as on the web', () {
    final v = appointmentVisitStats(
      {
        'createdAt': '2026-12-18T06:00:00.000Z',
        'appointmentDate': '2026-12-19',
        'department': 'Test 1',
        'manager': 'testl',
        'notes': [],
      },
      {'totalVisits': 5, 'completed': 1, 'rescheduled': 2, 'lastVisitDate': '2026-12-18'},
    );
    expect(v.totalVisits, 5);
    expect(v.completed, 1);
    expect(v.rescheduled, 2);
    expect(v.totalNotes, 0);
    expect(v.firstVisit, '18/12/2026');
    expect(v.lastVisit, '12/18/2026');
    expect(v.departments, ['Test 1']);
    expect(v.managers, ['testl']);
  });

  test('no stats: zeros and N/A, never made-up numbers', () {
    final v = appointmentVisitStats({'appointmentDate': '2026-12-19', 'notes': [{}, {}]}, const {});
    expect(v.totalVisits, 0);
    expect(v.completed, 0);
    expect(v.rescheduled, 0);
    expect(v.totalNotes, 2);
    expect(v.firstVisit, '19/12/2026');
    expect(v.lastVisit, 'N/A');
    expect(v.departments, isEmpty);
    expect(v.managers, isEmpty);
  });
}
