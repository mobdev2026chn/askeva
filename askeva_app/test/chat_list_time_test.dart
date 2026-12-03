import 'package:flutter_test/flutter_test.dart';

import 'package:askeva_app/api/dto.dart';

void main() {
  // Monday 16 Nov 2026, 10:19 AM local time.
  final now = DateTime(2026, 11, 16, 10, 19);

  test('formats chat list times like WhatsApp', () {
    expect(chatListTime(DateTime(2026, 11, 16, 9, 5), now: now), '9:05 AM');
    expect(chatListTime(DateTime(2026, 11, 16, 0, 30), now: now), '12:30 AM');
    expect(chatListTime(DateTime(2026, 11, 15, 23, 59), now: now), 'Yesterday');
    expect(chatListTime(DateTime(2026, 11, 14, 18, 0), now: now), 'Saturday');
    expect(chatListTime(DateTime(2026, 11, 10, 11, 0), now: now), 'Tuesday');
    // Last Monday is a week ago: a date, not "Monday" (which reads as today).
    expect(chatListTime(DateTime(2026, 11, 9, 23, 0), now: now), '09/11/26');
    expect(chatListTime(DateTime(2025, 3, 4, 8, 0), now: now), '04/03/25');
    expect(chatListTime(null, now: now), '');
  });

  test('reads the chat time from lastMessageTime like the web app', () {
    final room = ChatRoomDto.fromJson({
      'contactNumber': '919025027831',
      'userName': 'HR Team',
      'lastMessage': '*Job Application Details*',
      'lastMessageTime': '2026-11-16T04:49:00.000Z',
    });
    expect(room.updatedAt, DateTime.parse('2026-11-16T04:49:00.000Z').toLocal());
  });
}
