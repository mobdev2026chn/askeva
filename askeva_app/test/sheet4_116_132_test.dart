import 'package:askeva_app/api/ticket_print.dart';
import 'package:askeva_app/widgets/settings_extra.dart' show attributePageWindow;
import 'package:flutter_test/flutter_test.dart';

// Sheet 4 bugs 121 (Download Logs), 125 (Print Ticket) and 132 (User
// Attributes page numbers).

void main() {
  test('125 print shows the web’s fields in its order', () {
    final f = ticketPrintFields({
      'ticketId': 'TK-1',
      'customerName': 'Asha',
      'department_field': 'Sales',
      'slaTracking': {'resolutionTime': 3, 'resolutionTimeUnit': 'hours', 'slaBreached': true, 'totalActiveTime': 60},
    });
    expect(f.first, ('Ticket ID', 'TK-1'));
    expect(f.map((e) => e.$1).toList(), [
      'Ticket ID', 'Customer Name', 'Mobile Number', 'Department', 'Assigned To', 'Priority', 'Status', 'Source', 'Description',
      'Created Date', 'Due Date', 'Completed Date', 'SLA Policy', 'SLA Resolution Time', 'SLA Breached', 'SLA Total Active Time', 'SLA Total Paused Time',
    ]);
    final m = {for (final (k, v) in f) k: v};
    expect(m['Department'], 'Sales');
    expect(m['Mobile Number'], '-');
    expect(m['SLA Resolution Time'], '3 hours');
    expect(m['SLA Breached'], 'Yes');
    expect(m['SLA Total Paused Time'], '0 seconds');
  });

  test('125 the PDF builds', () async {
    final bytes = await ticketPrintPdf({'ticketId': 'TK-1'});
    expect(String.fromCharCodes(bytes.take(4)), '%PDF');
  });

  test('121 activity log text and file name, as on the web', () {
    final text = ticketActivityLogText({'ticketId': 'TK-9', 'subject': '', 'customerName': 'Ravi', 'status': 'Complete'}, [
      {'action': 'NOTE_ADDED', 'user': 'b', 'timestamp': '2026-06-01T10:00:00Z', 'details': {'noteId': 'n1', 'noteContent': 'hi'}},
      {'action': 'STATUS_CHANGED', 'user': 'a', 'timestamp': '2026-06-01T09:00:00Z', 'details': {'previousStatus': 'Assigned', 'newStatus': 'Complete'}},
    ]);
    expect(text, startsWith('Ticket ID: TK-9\nSubject: N/A\nCustomer: Ravi\nStatus: Complete\n'));
    expect(text, contains('ACTIVITY LOGS'));
    expect(text.indexOf('Log #1'), lessThan(text.indexOf('Action: Status Changed')));
    expect(text, contains('| Status               | Assigned             | Complete             | No reason  |'));
    expect(text, contains('Action: Note Added'));
    expect(text, contains('  Content: hi'));
    expect(ticketActivityLogText({'ticketId': 'X'}, const []), contains('No activity logs found for this ticket.'));
    expect(ticketActivityLogFileName('TK-9', DateTime(2026, 3, 4, 5, 6)), 'TK-9_activity_logs_2026-03-04_05-06.txt');
  });

  test('132 page numbers: at most five, round the current page', () {
    expect(attributePageWindow(1, 3), [1, 2, 3]);
    expect(attributePageWindow(1, 6), [1, 2, 3, 4, 5]);
    expect(attributePageWindow(4, 6), [2, 3, 4, 5, 6]);
    expect(attributePageWindow(6, 6), [2, 3, 4, 5, 6]);
    expect(attributePageWindow(5, 9), [3, 4, 5, 6, 7]);
  });
}
