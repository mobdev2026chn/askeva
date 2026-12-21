import 'package:askeva_app/api/ticket_web_rules.dart';
import 'package:flutter_test/flutter_test.dart';

// Activity Logs show the same data as the web.

void main() {
  test('titles, colours and time as on the web', () {
    expect(activityLogTitle('TICKET_VIEWED'), 'Ticket Viewed');
    expect(activityLogTitle('SLA_BREACHED'), 'SLA Breached');
    expect(activityLogTitle('FIRST_RESPONSE_BREACHED'), 'FIRST_RESPONSE_BREACHED');
    expect(activityLogColor('SLA_BREACHED'), 'red');
    expect(activityLogColor('FIRST_RESPONSE_BREACHED'), 'default');
    expect(webDateTimeText(DateTime(2026, 12, 15, 16, 22, 2)), '12/15/2026, 4:22:02 PM');
    expect(webDateTimeText(DateTime(2026, 1, 5, 0, 7, 9)), '1/5/2026, 12:07:09 AM');
  });

  test('Ticket Viewed: View Details with each field', () {
    final s = activityLogSections({
      'action': 'TICKET_VIEWED',
      'details': {'ticketId': 'TK046', 'ticketTitle': 'tset'},
    });
    expect(s.map((e) => e.label), ['View Details']);
    expect(s.first.rows, [
      ['TicketId:', 'TK046'],
      ['TicketTitle:', 'tset'],
    ]);
  });

  test('SLA Breached: breach details and View Details', () {
    final s = activityLogSections({
      'action': 'SLA_BREACHED',
      'details': {'slaPolicy': 'hi', 'priority': 'critical', 'createdAt': '2026-11-24T07:17:03Z'},
    });
    expect(s.map((e) => e.label), ['View SLA Breach Details', 'View Details']);
    expect(s.first.rows.first.first, '\u26A0\uFE0F SLA Resolution Time Exceeded');
    expect(s.first.rows.any((r) => r[0] == 'SLA Policy:' && r[1] == 'hi'), isTrue);
  });

  test('status change is a table; no details means no sections', () {
    final s = activityLogSections({
      'action': 'STATUS_CHANGED',
      'details': {'previousStatus': 'Assigned', 'newStatus': 'In Progress'},
    });
    expect(s.map((e) => e.label), ['View Status Change Details']);
    expect(s.first.tableHead, ['Field', 'Previous Value', 'New Value', 'Reason']);
    expect(s.first.rows.single, ['Status', 'Assigned', 'In Progress', 'No reason provided']);
    expect(activityLogSections({'action': 'FIRST_RESPONSE_BREACHED'}), isEmpty);
    final p = activityLogSections({
      'action': 'PROPERTIES_UPDATED',
      'details': {'previousProperties': {'priority': 'Low'}, 'newProperties': {'priority': 'High'}},
    });
    expect(p.map((e) => e.label), ['View Property Change Details']);
    expect(p.first.rows.single, ['Priority', 'Low', 'High']);
  });
}
