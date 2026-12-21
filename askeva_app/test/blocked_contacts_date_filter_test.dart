import 'package:askeva_app/api/dto.dart';
import 'package:askeva_app/screens/contacts_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('UnsubscribedContactDto.fromJson', () {
    test('parses ISO UTC timestamps to local time', () {
      final dto = UnsubscribedContactDto.fromJson({
        'profileName': 'Test User',
        'contactNumber': '919751311110',
        'unsubscribed': false,
        'isBlocked': true,
        'lastMessageTime': '2026-12-03T05:10:11.000Z',
      });
      expect(dto.isBlocked, isTrue);
      expect(dto.lastMessageTime, DateTime.parse('2026-12-03T05:10:11.000Z').toLocal());
      expect(dto.lastMessageTime?.isUtc, isFalse);
    });

    test('falls back to blockedAt and supports epoch timestamps', () {
      final fromBlockedAt = UnsubscribedContactDto.fromJson({
        'contactNumber': '919751311110',
        'isBlocked': true,
        'blockedAt': '2026-12-01T10:00:00.000Z',
      });
      expect(fromBlockedAt.lastMessageTime, DateTime.parse('2026-12-01T10:00:00.000Z').toLocal());

      final fromEpochSec = UnsubscribedContactDto.fromJson({
        'contactNumber': '919751311110',
        'isBlocked': true,
        'lastMessageTime': 1796274611,
      });
      expect(
        fromEpochSec.lastMessageTime,
        DateTime.fromMillisecondsSinceEpoch(1796274611 * 1000).toLocal(),
      );
    });
  });

  group('matchesBlockedDateRange', () {
    test('returns true when no date range is selected', () {
      expect(matchesBlockedDateRange(null, null, null), isTrue);
      expect(matchesBlockedDateRange(DateTime(2026, 12, 3), null, null), isTrue);
    });

    test('excludes null timestamps when a date range is active', () {
      final start = DateTime(2026, 12, 1);
      final end = DateTime(2026, 12, 5);
      expect(matchesBlockedDateRange(null, start, end), isFalse);
    });

    test('matches start, end, and single-day ranges inclusively by local date', () {
      final start = DateTime(2026, 12, 1);
      final end = DateTime(2026, 12, 3);

      expect(matchesBlockedDateRange(DateTime(2026, 11, 30, 23, 59, 59), start, end), isFalse);
      expect(matchesBlockedDateRange(DateTime(2026, 12, 1, 0, 0, 0), start, end), isTrue);
      expect(matchesBlockedDateRange(DateTime(2026, 12, 2, 14, 30), start, end), isTrue);
      expect(matchesBlockedDateRange(DateTime(2026, 12, 3, 23, 59, 59), start, end), isTrue);
      expect(matchesBlockedDateRange(DateTime(2026, 12, 4, 0, 0, 0), start, end), isFalse);

      // Single-day filter
      final single = DateTime(2026, 12, 3);
      expect(matchesBlockedDateRange(DateTime(2026, 12, 3, 5, 10, 11), single, single), isTrue);
      expect(matchesBlockedDateRange(DateTime(2026, 12, 2, 23, 59, 59), single, single), isFalse);
    });
  });
}
