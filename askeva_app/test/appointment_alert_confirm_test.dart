import 'package:askeva_app/screens/appointments_screen.dart';
import 'package:flutter_test/flutter_test.dart';

// Appointments › Settings › Alerts: switching an alert asks first, in the
// web's words.
void main() {
  test('User Alerts ask without "alert", Business Alerts with it', () {
    expect(appointmentAlertConfirmText(userAlerts: true, title: 'New Booking', enable: false), 'Are you sure you want to disable New Booking?');
    expect(appointmentAlertConfirmText(userAlerts: true, title: 'Appointment Completion', enable: true), 'Are you sure you want to enable Appointment Completion?');
    expect(appointmentAlertConfirmText(userAlerts: false, title: 'Reschedule Booking', enable: true), 'Are you sure you want to enable Reschedule Booking alert?');
  });
}
