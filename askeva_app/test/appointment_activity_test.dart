import 'package:askeva_app/api/appointment_activity.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('logs are listed oldest first, as on the web', () {
    final logs = appointmentLogsWebOrder([
      {'description': 'completed'},
      {'description': 'created'},
    ]);
    expect(logs.map((l) => l['description']), ['created', 'completed']);
  });

  test('View Details rows follow the web', () {
    expect(
      appointmentLogDetails({
        'action': 'appointment_created',
        'metadata': {'appointmentDate': '2026-09-24', 'timing': '15:15 - 15:30', 'department': 'test'},
      }),
      [
        [('Date', '2026-09-24'), ('Timing', '15:15 - 15:30'), ('Department', 'test')]
      ],
    );
    expect(
      appointmentLogDetails({
        'action': 'appointment_completed',
        'metadata': {'completedBy': 'AskEVA', 'previousStatus': 'current', 'description': 'eer'},
      }),
      [
        [('Completed by', 'AskEVA'), ('Previous Status', 'current'), ('Description', 'eer')]
      ],
    );
    expect(
      appointmentLogDetails({
        'action': 'appointment_rescheduled',
        'metadata': {'previousDate': '2026-12-18', 'previousTiming': '12:00 - 13:00', 'newDate': '2026-12-19', 'newTiming': '13:00 - 14:00'},
      }),
      [
        [('From', '18/12/2026 12:00 - 13:00'), ('To', '2026-12-19 13:00 - 14:00'), ('Reason', 'Not specified')]
      ],
    );
    expect(
      appointmentLogDetails(
        {
          'action': 'note_added',
          'description': 'Note added',
          'metadata': {'noteType': 'text', 'noteId': 'n1', 'addedBy': 'Eshan'},
        },
        notes: [
          {'_id': 'n1', 'content': 'call tomorrow'}
        ],
      ),
      [
        [('Note', 'call tomorrow'), ('Added by', 'Eshan')]
      ],
    );
    expect(
      appointmentLogDetails({
        'action': 'note_added',
        'metadata': {'noteType': 'image', 'noteId': 'n2'},
      }).single.first,
      ('Note', 'image note added'),
    );
    expect(appointmentLogDetails({'action': 'appointment_created'}), isEmpty, reason: 'no metadata, no details');
  });
}
