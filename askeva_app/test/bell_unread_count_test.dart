import 'package:askeva_app/api/dto.dart';
import 'package:askeva_app/api/notifications_repository.dart';
import 'package:flutter_test/flutter_test.dart';

NotificationDto _n(String id, {String? agentEmail, bool isRead = false}) => NotificationDto.fromJson({
      '_id': id,
      'type': 'lead',
      'isRead': isRead,
      'agentEmail': ?agentEmail,
    });

void main() {
  final unread = [
    _n('1'),
    _n('2', agentEmail: 'asha@shop.in'),
    _n('3', agentEmail: 'ravi@shop.in'),
    _n('4', agentEmail: 'ASHA@shop.in'),
  ];

  group('bellUnreadCount (the web header badge)', () {
    test('the account owner counts every unread notification', () {
      expect(NotificationsRepository.bellUnreadCount(unread, role: 'client', email: 'owner@shop.in'), 4);
    });

    test("an agent counts unassigned ones and their own, not another agent's", () {
      expect(NotificationsRepository.bellUnreadCount(unread, role: 'agent', email: 'asha@shop.in'), 3);
    });

    test('a role without an email counts everything, as on the web', () {
      expect(NotificationsRepository.bellUnreadCount(unread, role: 'agent', email: null), 4);
    });

    test('read ones never count', () {
      expect(NotificationsRepository.bellUnreadCount([_n('5', isRead: true), _n('6')], role: 'client'), 1);
    });
  });
}
