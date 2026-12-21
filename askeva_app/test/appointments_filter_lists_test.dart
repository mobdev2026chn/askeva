import 'package:askeva_app/screens/appointments_screen.dart';
import 'package:flutter_test/flutter_test.dart';

// Bookings › Filter Appointments: User and Department come from the agents
// set up for appointments, as my.askeva.io builds them; Payment Type is
// Prepaid / Postpaid.
void main() {
  final agents = <Map<String, dynamic>>[
    {'username': 'AskEVA', 'email': 'owner@x.com', 'agentType': {'appointment': false}, 'config': {'appointment': {'department': 'Hidden'}}},
    {'username': 'admin', 'email': 'admin@x.com', 'agentType': {'appointment': true}, 'config': {'appointment': {'department': 'wewe'}}},
    {'username': 'Test 7', 'agentType': {'appointment': true}},
    {'username': 'alpha', 'email': 'alpha@x.com', 'agentType': {'appointment': true}, 'config': {'appointment': {'department': 'gg'}}},
    {'username': 'beta', 'agentType': {'appointment': true}, 'config': {'appointment': {'department': 'wewe'}}},
    {'username': 'off', 'status': false, 'agentType': {'appointment': true}, 'config': {'appointment': {'department': 'Old'}}},
    {'username': 'nodept', 'agentType': {'appointment': true}, 'config': {'appointment': {}}},
  ];

  test('Department lists the agents\' appointment departments, once each, in order', () {
    expect(appointmentFilterDepartmentNames(agents), ['wewe', 'gg']);
  });

  test('a client or admin login sees every agent; others only themselves', () {
    expect(appointmentFilterAgentsFor(agents, role: 'Admin', email: 'x'), agents);
    expect(appointmentFilterAgentsFor(agents, role: 'client'), agents);
    final mine = appointmentFilterAgentsFor(agents, role: 'agent', email: 'ALPHA@x.com');
    expect(appointmentFilterUserNames(mine), ['alpha']);
    expect(appointmentFilterDepartmentNames(mine), ['gg']);
    expect(appointmentFilterAgentsFor(agents, role: 'agent'), isEmpty);
  });
}
