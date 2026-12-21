/// Lead reminder status, worked out the way my.askeva.io's
/// Lead Details › Reminders table does it.
library;

enum LeadReminderStatus { pending, completed, failed, cancelled }

extension LeadReminderStatusX on LeadReminderStatus {
  String get label => switch (this) {
        LeadReminderStatus.pending => 'Pending',
        LeadReminderStatus.completed => 'Completed',
        LeadReminderStatus.failed => 'Failed',
        LeadReminderStatus.cancelled => 'Cancelled',
      };
}

/// Unknown or missing values show as Pending, as on the web.
LeadReminderStatus parseLeadReminderStatus(Object? raw) => switch (raw?.toString().trim().toLowerCase()) {
      'completed' => LeadReminderStatus.completed,
      'failed' => LeadReminderStatus.failed,
      'cancelled' => LeadReminderStatus.cancelled,
      _ => LeadReminderStatus.pending,
    };

bool _truthy(Object? v) => v != null && v != false && v != '' && v != 0;

/// The lead's reminders with `status` and `error` filled in, newest first.
///
/// [statusData] is the `data` of GET /lead-configuration/reminders/status:
/// `{upcomingReminders, overdueReminders, recentActivity}`, whose entries
/// carry a `reminderId`, `status` and `error`. A reminder takes the status
/// of its entry there; without one it is Completed once notified, otherwise
/// Pending.
List<Map<String, dynamic>> withLeadReminderStatus(
  List<Map<String, dynamic>> reminders,
  Map<String, dynamic>? statusData,
) {
  final byId = <String, Map>{};
  if (statusData != null) {
    for (final key in const ['upcomingReminders', 'overdueReminders', 'recentActivity']) {
      final list = statusData[key];
      if (list is! List) continue;
      for (final e in list.whereType<Map>()) {
        final id = (e['reminderId'] ?? '').toString();
        if (id.isNotEmpty) byId[id] = e;
      }
    }
  }

  final out = <Map<String, dynamic>>[];
  for (final r in reminders) {
    final entry = byId[(r['reminderId'] ?? '').toString()];
    final status = _truthy(entry?['status'])
        ? entry!['status'].toString()
        : (r['isNotified'] == true ? 'completed' : 'pending');
    final error = _truthy(entry?['error']) ? entry!['error'] : r['error'];
    out.add({...r, 'status': status, 'error': error});
  }

  int when(Map<String, dynamic> r) {
    final created = r['createdAt'];
    final raw = _truthy(created) ? created : r['date'];
    return DateTime.tryParse((raw ?? '').toString())?.millisecondsSinceEpoch ?? 0;
  }

  // Newest first; ties keep the server's order.
  final idx = List.generate(out.length, (i) => i)
    ..sort((a, b) {
      final c = when(out[b]).compareTo(when(out[a]));
      return c != 0 ? c : a.compareTo(b);
    });
  return [for (final i in idx) out[i]];
}

/// What the web's status tooltip says when delivery went wrong, else null.
String? leadReminderErrorText(Object? error) {
  if (!_truthy(error)) return null;
  if (error is Map) {
    final text = error['title'] ?? error['message'];
    return 'Error: ${_truthy(text) ? text : 'Delivery failed'}';
  }
  if (error is String) return 'Error: $error';
  return 'Error: Delivery failed';
}
