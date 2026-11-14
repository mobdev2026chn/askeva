import 'package:flutter_test/flutter_test.dart';

import 'package:askeva_app/api/dto.dart';

void main() {
  test('words the message by notificationType when type is only the module', () {
    final n = NotificationDto.fromJson({
      '_id': 'n1',
      'type': 'appointment',
      'notificationType': 'appointment_created',
      'appointmentNo': 'A0000041',
      'name': 'Madhan',
    });
    expect(n.title, 'Appointment Notification');
    expect(n.body, 'Appointment A0000041 scheduled with Madhan');
    expect(n.type, 'appointment', reason: 'grouping still follows type');
  });

  test('falls back to type when there is no notificationType', () {
    final n = NotificationDto.fromJson({
      '_id': 'n2',
      'type': 'lead_updated',
      'leadName': 'Madhan',
      'mobile': '917904532349',
      'changedFields': ['status'],
      'status': 'Customer',
    });
    expect(n.title, 'Lead Notification');
    expect(n.body, 'Lead Madhan (917904532349) was updated. Fields changed: status (Status: Customer)');
  });

  test('keeps the generic text only when nothing describes the event', () {
    final n = NotificationDto.fromJson({'_id': 'n3', 'type': 'appointment'});
    expect(n.body, 'A recent system event occurred');
  });
}
