/// Lead › Activity logs, read the way my.askeva.io's "Lead Activity History"
/// timeline reads the audit log.
library;

import 'dart:convert';

/// The web colours each entry by its action: created (green), deleted (red),
/// added (blue), anything else (grey).
enum LeadActivityKind { created, added, deleted, other }

LeadActivityKind leadActivityKind(Object? action) {
  final a = (action ?? '').toString();
  if (a == 'lead_created') return LeadActivityKind.created;
  if (a.contains('delete')) return LeadActivityKind.deleted;
  if (a.contains('add')) return LeadActivityKind.added;
  return LeadActivityKind.other;
}

bool _truthy(Object? v) => v != null && v != false && v != '' && v != 0;

Map? _meta(Map log) => log['metadata'] is Map ? log['metadata'] as Map : null;

/// A field change has an old and a new value — either may be empty (e.g. a
/// field set for the first time), as on the web.
bool isLeadFieldChange(Map log) {
  final m = _meta(log);
  return m != null && m.containsKey('oldValue') && m.containsKey('newValue');
}

bool isLeadNoteActivity(Map log) {
  final m = _meta(log);
  return (log['action'] ?? '').toString().contains('note') && m != null && (_truthy(m['contentPreview']) || _truthy(m['noteType']));
}

bool isLeadReminderActivity(Map log) {
  final m = _meta(log);
  return (log['action'] ?? '').toString().contains('reminder') && m != null && (_truthy(m['dueDate']) || _truthy(m['notes']));
}

final _isoDateTime = RegExp(r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}');

/// A logged value as readable text: lists joined, objects as JSON (as the
/// web does), yes/no for switches, ISO timestamps in local time, and "—"
/// for nothing.
String leadActivityValue(Object? v) {
  if (v == null) return '—';
  if (v is bool) return v ? 'Yes' : 'No';
  if (v is List) {
    final parts = v.map(leadActivityValue).where((s) => s != '—').toList();
    return parts.isEmpty ? '—' : parts.join(', ');
  }
  if (v is Map) return v.isEmpty ? '—' : jsonEncode(v);
  final text = v.toString().trim();
  if (text.isEmpty) return '—';
  if (_isoDateTime.hasMatch(text)) {
    final d = DateTime.tryParse(text);
    if (d != null) {
      final l = d.toLocal();
      String two(int n) => n.toString().padLeft(2, '0');
      return '${two(l.day)}-${two(l.month)}-${l.year} ${two(l.hour)}:${two(l.minute)}:${two(l.second)}';
    }
  }
  return text;
}
