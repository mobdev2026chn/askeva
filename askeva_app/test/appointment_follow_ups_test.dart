import 'package:askeva_app/api/appointment_follow_ups.dart';
import 'package:flutter_test/flutter_test.dart';

List<String> _vars(Map<String, dynamic> t) => (t['vars'] as List? ?? const []).cast<String>();

void main() {
  test('only New Booking and Reschedule Booking have follow-ups', () {
    expect(appointmentCardHasFollowUps('New Booking'), isTrue);
    expect(appointmentCardHasFollowUps('Reschedule Booking'), isTrue);
    expect(appointmentCardHasFollowUps('Appointment Completion'), isFalse);
  });

  test('starts at 1 day / 1 hour, reads saved delays, saves the web way', () {
    final f1 = appointmentFollowUpFrom('followUp1', null);
    final f2 = appointmentFollowUpFrom('followUp2', null);
    expect((f1.delayType, f1.delayValue, f1.enabled), ('days', 1, false));
    expect((f2.delayType, f2.delayValue), ('hours', 1));
    final saved = appointmentFollowUpFrom('followUp1', {
      'enabled': true,
      'delay': '3 days',
      'template': {'id': 't1'},
      'variables': {'1': 'name'},
    });
    expect((saved.delayType, saved.delayValue), ('days', 3));
    expect(saved.toJson(), {
      'template': {'id': 't1'},
      'variables': {'1': 'name'},
      'fileUrl': '',
      'fileList': [],
      'delay': '3 days',
      'enabled': true,
    });
  });

  test('Follow-up 2 can only be before Follow-up 1, as on the web', () {
    final f1 = appointmentFollowUpFrom('followUp1', {'delay': '2 days'});
    final f2 = appointmentFollowUpFrom('followUp2', null);
    expect(appointmentFollowUpDelayValues(f1, 'days', f1), [1, 2, 3, 4, 5]);
    expect(appointmentFollowUpDelayValues(f1, 'hours', f1), hasLength(23));
    expect(appointmentFollowUpDelayTypes(f2, f1), ['days', 'hours']);
    expect(appointmentFollowUpDelayValues(f2, 'days', f1), [1]);
    expect(appointmentFollowUpDelayValues(f2, 'hours', f1), hasLength(23));
    final short = appointmentFollowUpFrom('followUp1', {'delay': '3 hours'});
    expect(appointmentFollowUpDelayTypes(f2, short), ['hours']);
    expect(appointmentFollowUpDelayValues(f2, 'hours', short), [1, 2]);
    expect(appointmentFollowUpDelayTypes(f2, appointmentFollowUpFrom('followUp1', {'delay': '1 hour'})), isEmpty);
  });

  test('the web checks, with its messages', () {
    final f1 = appointmentFollowUpFrom('followUp1', null)..enabled = true;
    final f2 = appointmentFollowUpFrom('followUp2', null);
    expect(appointmentFollowUpsError([f1, f2], _vars), 'Please select a template for Follow-up 1!');
    f1.template = {'id': 't', 'vars': ['1'], 'headerType': 'IMAGE'};
    expect(appointmentFollowUpsError([f1, f2], _vars), 'Please map 1 to an appointment field in followUp1!');
    f1.variables['1'] = 'name';
    expect(appointmentFollowUpsError([f1, f2], _vars), 'Please upload a image file for followUp1!');
    f1.fileUrl = 'https://cdn/x.jpg';
    expect(appointmentFollowUpsError([f1, f2], _vars), isNull);
  });
}
