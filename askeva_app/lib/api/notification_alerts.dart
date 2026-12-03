import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:shared_preferences/shared_preferences.dart';

import 'dto.dart';

/// Decides which unread notifications get a phone alert. Shared by the
/// foreground poller and the background task, which both fetch only the
/// newest 20 unread.
///
/// Reading one in the app lets an older unread notification slide into that
/// window. It isn't new, so besides the ids already alerted, this keeps the
/// newest creation time seen and alerts only for notifications created after
/// it.
class NotificationAlerts {
  static const _kIds = 'notified_bg_ids';
  static const _kSeenUntil = 'notified_until_ms';
  static const _maxIds = 500;

  /// Marks [unread] as seen without alerting (app start, sign-in).
  static Future<void> seed(SharedPreferences prefs, List<NotificationDto> unread) async {
    await prefs.reload(); // the background task may have written since
    await _save(prefs, pick(unread, _ids(prefs), prefs.getInt(_kSeenUntil), seedOnly: true));
  }

  /// The notifications in [unread] that are actually new; all of [unread] is
  /// marked as seen.
  static Future<List<NotificationDto>> takeNew(SharedPreferences prefs, List<NotificationDto> unread) async {
    await prefs.reload();
    final result = pick(unread, _ids(prefs), prefs.getInt(_kSeenUntil));
    await _save(prefs, result);
    return result.alert;
  }

  static Set<String> _ids(SharedPreferences prefs) => (prefs.getStringList(_kIds) ?? const []).toSet();

  static Future<void> _save(SharedPreferences prefs, AlertPick r) async {
    if (!r.changed) return;
    final ids = r.ids.toList();
    // Oldest first, so trimming keeps the most recent ids; anything older is
    // already behind the seen-until time.
    await prefs.setStringList(_kIds, ids.length > _maxIds ? ids.sublist(ids.length - _maxIds) : ids);
    if (r.seenUntil != null) await prefs.setInt(_kSeenUntil, r.seenUntil!);
  }

  @visibleForTesting
  static AlertPick pick(List<NotificationDto> unread, Set<String> ids, int? seenUntil, {bool seedOnly = false}) {
    final alert = <NotificationDto>[];
    var newest = seenUntil;
    var changed = false;
    for (final n in unread) {
      if (n.id.isEmpty) continue;
      final at = n.createdAt?.millisecondsSinceEpoch;
      if (at != null && (newest == null || at > newest)) {
        newest = at;
        changed = true;
      }
      if (!ids.add(n.id)) continue;
      changed = true;
      if (seedOnly) continue;
      // Created no later than something already seen: an older notification
      // that slid into the newest-20 window, not a new one.
      if (seenUntil != null && at != null && at <= seenUntil) continue;
      alert.add(n);
    }
    return AlertPick(alert: alert, ids: ids, seenUntil: newest, changed: changed);
  }
}

class AlertPick {
  final List<NotificationDto> alert;
  final Set<String> ids;
  final int? seenUntil;
  final bool changed;

  const AlertPick({required this.alert, required this.ids, required this.seenUntil, required this.changed});
}
