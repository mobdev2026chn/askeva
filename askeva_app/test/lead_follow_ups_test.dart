import 'package:askeva_app/api/lead_follow_ups.dart';
import 'package:flutter_test/flutter_test.dart';

List<String> _vars(Map<String, dynamic> t) => (t['vars'] as List? ?? const []).cast<String>();

void main() {
  test('reads the saved follow-ups and writes them back the web way', () {
    final all = leadFollowUpsFrom({
      'followUps': [
        {
          'followUpNo': 2,
          'enabled': true,
          'delayType': 'days',
          'delayValue': 2,
          'time': '10:00',
          'template': {'id': 't2'},
          'formData': {'variableMappings': {'1': 'name'}, 'fileUrl': ''},
        },
      ],
    });
    expect(all.map((f) => f.no), [1, 2, 3]);
    expect(all[0].enabled, isFalse);
    final j = all[1].toJson();
    expect(j['followUpNo'], 2);
    expect(j['delayType'], 'days');
    expect(j['time'], '10:00');
    expect((j['formData'] as Map)['variableMappings'], {'1': 'name'});
    expect(j['fileList'], isEmpty);
  });

  test('turning on needs the previous one ready; off turns off the later ones', () {
    final all = leadFollowUpsFrom(null);
    expect(leadFollowUpCanEnable(all, 1), isTrue);
    expect(leadFollowUpCanEnable(all, 2), isFalse);
    all[0]
      ..enabled = true
      ..template = {'id': 't'}
      ..delayType = 'hours'
      ..delayValue = 2;
    expect(leadFollowUpCanEnable(all, 2), isTrue);
    all[1].enabled = true;
    setLeadFollowUpEnabled(all, 1, false);
    expect(all[1].enabled, isFalse);
  });

  test('after a follow-up in days, later ones are days only', () {
    final all = leadFollowUpsFrom(null);
    all[0].enabled = true;
    all[2].delayType = 'hours';
    setLeadFollowUpDelayType(all, 1, 'days');
    expect(leadFollowUpDelayTypes(all, 2), ['days']);
    expect(all[2].delayType, isNull, reason: 'a later hours follow-up is cleared');
  });

  test('the web checks, with its messages', () {
    final all = leadFollowUpsFrom(null);
    expect(leadFollowUpsError(all, _vars), isNull, reason: 'none turned on');
    all[0].enabled = true;
    expect(leadFollowUpsError(all, _vars), 'Follow-up 1: No template selected. Please choose a template.');
    all[0].template = {'id': 't', 'vars': ['1']};
    expect(leadFollowUpsError(all, _vars), 'Follow-up 1: Please choose a Delay Type (Days or Hours).');
    all[0]
      ..delayType = 'days'
      ..delayValue = 1;
    expect(leadFollowUpsError(all, _vars), 'Follow-up 1: Please select the time of day.');
    all[0].time = '10:00';
    expect(leadFollowUpsError(all, _vars), 'Follow-up 1: Please map the template variable "1" to a lead field.');
    all[0].mappings['1'] = 'name';
    expect(leadFollowUpsError(all, _vars), isNull);
    all[1]
      ..enabled = true
      ..template = {'id': 't'}
      ..delayType = 'days'
      ..delayValue = 1
      ..time = '09:00';
    expect(
      leadFollowUpsError(all, _vars),
      'Follow-up 2: It is set to 1 day at 9:00 AM, which is not later than Follow-up 1 (1 day at 10:00 AM). '
      'Each follow-up must be scheduled after the previous one.',
    );
    all[1].time = '18:30';
    expect(leadFollowUpsError(all, _vars), isNull);
    expect(leadFollowUpLabel(all[1]), '1 day at 6:30 PM');
  });
}
