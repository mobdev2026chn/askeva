import 'package:askeva_app/screens/ticketing_screen.dart' show ticketSettingsMatching;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('settings search matches title or description, each card once', () {
    const all = [
      (Icons.timer_outlined, 'SLA Policies', 'Set response and resolution time policies'),
      (Icons.link_rounded, 'Webhook Configuration', 'Configure webhook endpoints'),
      (Icons.timer_outlined, 'SLA Policies', 'Set response and resolution time policies'),
      (Icons.schedule_rounded, 'Business Hours', 'Set your business hours and working days'),
    ];
    expect(ticketSettingsMatching(all, 'sla').map((e) => e.$2), ['SLA Policies']);
    expect(ticketSettingsMatching(all, ' WORKING ').map((e) => e.$2), ['Business Hours']);
    expect(ticketSettingsMatching(all, 'configur').map((e) => e.$2), ['Webhook Configuration']);
    expect(ticketSettingsMatching(all, 'zzz'), isEmpty);
  });
}
