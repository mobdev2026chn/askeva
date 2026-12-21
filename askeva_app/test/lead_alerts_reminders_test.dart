import 'package:askeva_app/api/dto.dart';
import 'package:askeva_app/api/lead_reminder_request.dart';
import 'package:askeva_app/widgets/leads_sheets.dart' show leadAlertTemplate;
import 'package:flutter_test/flutter_test.dart';

String _name(Map<String, dynamic> a) => (a['name'] ?? '').toString();

void main() {
  final agents = [
    {'name': 'Eshan', 'email': 'eshan@x.com', 'mobilenumber': '919876543210'},
    {'name': 'Kavya', 'email': 'kavya@x.com'},
  ];

  test('reminder sends the agent email and number, as on the web', () {
    final a = findLeadAgent('Eshan', agents, _name)!;
    final body = leadReminderBody(
      description: 'Call back',
      when: DateTime(2026, 12, 18, 9, 5),
      agentEmail: leadAgentEmail('Eshan', agents, _name),
      sendTo: leadAgentMobile(a),
    );
    expect(body, {
      'description': 'Call back',
      'date': '2026-12-18 09:05:00',
      'assigned': 'eshan@x.com',
      'sendTo': '919876543210',
      'isNotified': false,
    });
    expect(leadAgentMobile(findLeadAgent('kavya@x.com', agents, _name)!), '');
  });

  test('reminders need the Business Alert on', () {
    expect(leadBusinessAlertOn({}), isFalse);
    expect(leadBusinessAlertOn({'businessAlert': {'active': false}}), isFalse);
    expect(leadBusinessAlertOn({'businessAlert': {'active': true}}), isTrue);
  });

  test('alerts store the whole template, as on the web', () {
    final tpl = TemplateDto.fromJson({
      '_id': 't1',
      'name': 'new_lead',
      'language': 'en_US',
      'category': 'MARKETING',
      'message': 'Hi {{1}}',
      'components': [
        {'type': 'BODY', 'text': 'Hi {{1}}'}
      ],
    });
    final t = leadAlertTemplate(tpl);
    expect(t['language'], 'en_US');
    expect(t['components'], isA<List>());
    expect(t['name'], 'new_lead');
  });

  test('reminders need the Business Alert to hold a template', () {
    // As stored live on 2026-12-19: switched on, but no template.
    expect(leadBusinessAlertHasTemplate({'businessAlert': {'active': true, 'enabled': true, 'formData': {'variableMappings': {}}}}), isFalse);
    expect(leadBusinessAlertHasTemplate({'businessAlert': {'active': true, 'template': {'_id': '67e2b0480c8fdd0b3efb77a7'}}}), isTrue);
  });

  test('a new lead\'s chat goes to its agent only when the web would', () {
    final agents = [
      {'_id': 'a1', 'email': 'adminvicky@gmail.com', 'role': 'agent', 'agentType': {'leads': true}},
      {'_id': 'a2', 'email': 'boss@x.com', 'role': 'superadmin', 'agentType': {'leads': true}},
      {'_id': 'a3', 'email': 'sales@x.com', 'role': 'agent', 'agentType': {'leads': false}},
    ];
    expect(leadChatAgentId('adminvicky@gmail.com', agents), 'a1');
    expect(leadChatAgentId('boss@x.com', agents), isNull);
    expect(leadChatAgentId('sales@x.com', agents), isNull);
    expect(leadChatAgentId('', agents), isNull);
  });
}
