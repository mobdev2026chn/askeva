import 'package:askeva_app/screens/appointments_screen.dart' show appointmentFeedbackTime, feedbackAppointmentNo;
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('feedback time is shown in the phone time, never made up', () {
    final utc = DateTime.utc(2026, 12, 9, 9, 18);
    expect(appointmentFeedbackTime({'responsedTime': utc.toIso8601String()}), utc.toLocal());
    expect(appointmentFeedbackTime({'responsedTime': utc.millisecondsSinceEpoch ~/ 1000}), utc.toLocal(), reason: 'epoch seconds');
    expect(appointmentFeedbackTime({'createdAt': utc.toIso8601String()}), utc.toLocal());
    expect(appointmentFeedbackTime({}), isNull);
  });

  test('appointment number: the flow sends it as AppointmentNo', () {
    // As the live server sends it (2026-12-19).
    expect(feedbackAppointmentNo({'response': {'userNumber': '917904532349', 'AppointmentNo': 'A0000044', 'Feedback': 'Test'}}), 'A0000044');
    expect(feedbackAppointmentNo({'response': {'appointment_no': 'A1'}}), 'A1');
    expect(feedbackAppointmentNo({'appointmentNo': 'A2', 'response': {}}), 'A2');
    expect(feedbackAppointmentNo({'response': {'Feedback': 'x'}}), '');
  });
}
