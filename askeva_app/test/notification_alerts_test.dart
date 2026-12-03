import 'package:flutter_test/flutter_test.dart';

import 'package:askeva_app/api/dto.dart';
import 'package:askeva_app/api/notification_alerts.dart';

NotificationDto _n(int i) => NotificationDto(
      id: 'n$i',
      title: 'Lead Notification',
      body: 'test $i',
      type: 'lead_created',
      isRead: false,
      createdAt: DateTime.utc(2026, 11, 4).add(Duration(minutes: i)),
      data: const {},
    );

/// The newest [limit] unread, newest first — what the API returns.
List<NotificationDto> _window(List<int> unread, {int limit = 20}) =>
    ([...unread]..sort((a, b) => b.compareTo(a))).take(limit).map(_n).toList();

void main() {
  test('reading one does not alert for the older one that slides in', () {
    final unread = List.generate(27, (i) => i + 1); // 27 unread, like the report
    final seeded = NotificationAlerts.pick(_window(unread), <String>{}, null, seedOnly: true);
    expect(seeded.alert, isEmpty);

    // Read notification 27 in the app: notification 7 enters the window.
    unread.remove(27);
    final next = NotificationAlerts.pick(_window(unread), seeded.ids, seeded.seenUntil);
    expect(next.alert, isEmpty);
    expect(next.ids, contains('n7'));
  });

  test('alerts once for a notification created after the newest seen', () {
    final unread = List.generate(27, (i) => i + 1);
    final seeded = NotificationAlerts.pick(_window(unread), <String>{}, null, seedOnly: true);

    unread.add(40);
    final first = NotificationAlerts.pick(_window(unread), seeded.ids, seeded.seenUntil);
    expect(first.alert.map((n) => n.id), ['n40']);

    final again = NotificationAlerts.pick(_window(unread), first.ids, first.seenUntil);
    expect(again.alert, isEmpty);
    expect(again.changed, isFalse, reason: 'nothing new to save');
  });

  test('alerts for several new notifications arriving together', () {
    final seeded = NotificationAlerts.pick(_window([1, 2, 3]), <String>{}, null, seedOnly: true);
    final next = NotificationAlerts.pick(_window([1, 2, 3, 4, 5]), seeded.ids, seeded.seenUntil);
    expect(next.alert.map((n) => n.id), ['n5', 'n4']);
  });

  test('with nothing unread at start, anything that appears is new', () {
    final seeded = NotificationAlerts.pick(const [], <String>{}, null, seedOnly: true);
    expect(seeded.seenUntil, isNull);
    final next = NotificationAlerts.pick(_window([9]), seeded.ids, seeded.seenUntil);
    expect(next.alert.map((n) => n.id), ['n9']);
  });
}
