/// The web's rules for an appointment's Activity Logs.
library;

String _s(Object? v) => (v ?? '').toString().trim();

/// The web lists the logs oldest first: the server sends them newest first.
List<Map<String, dynamic>> appointmentLogsWebOrder(List<Map<String, dynamic>> logs) => logs.reversed.toList();

/// `DD/MM/YYYY` for a date the web formats (its previous date), or the value
/// as it came.
String _ddmmyyyy(String raw) {
  final d = DateTime.tryParse(raw);
  if (d == null) return raw;
  final l = raw.contains('T') ? d.toLocal() : d;
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(l.day)}/${two(l.month)}/${l.year}';
}

/// What a note log says, as on the web: a text note's own words, otherwise
/// its kind ("image", "audio"…). [notes] is the appointment's notes.
String _noteText(Map<String, dynamic> log, Map<String, dynamic> meta, List notes) {
  final type = _s(meta['noteType']);
  final id = _s(meta['noteId']);
  if (type.isEmpty || id.isEmpty) return _s(log['description']);
  if (type != 'text') return type;
  for (final n in notes) {
    if (n is Map && _s(n['_id']) == id) {
      final c = _s(n['content']);
      if (c.isNotEmpty) return c;
    }
  }
  final preview = _s(meta['contentPreview']);
  return preview.isNotEmpty ? preview : _s(log['description']);
}

/// The "View Details" rows the web shows for [log], one list per section;
/// empty when the web shows none (no metadata, or another kind of log).
List<List<(String, String)>> appointmentLogDetails(Map<String, dynamic> log, {List notes = const []}) {
  final meta = log['metadata'] ?? log['meta'];
  if (meta is! Map || meta.isEmpty) return const [];
  final m = Map<String, dynamic>.from(meta);
  final action = _s(log['action']);
  final out = <List<(String, String)>>[];
  if (action.contains('reschedule')) {
    out.add([
      ('From', '${_ddmmyyyy(_s(m['previousDate']))} ${_s(m['previousTiming'])}'.trim()),
      ('To', '${_s(m['newDate'])} ${_s(m['newTiming'])}'.trim()),
      ('Reason', _s(m['reason']).isEmpty ? 'Not specified' : _s(m['reason'])),
    ]);
  }
  if (action.contains('complete')) {
    out.add([
      ('Completed by', _s(m['completedBy'])),
      ('Previous Status', _s(m['previousStatus'])),
      ('Description', _s(m['description']).isEmpty ? 'Not specified' : _s(m['description'])),
    ]);
  }
  if (action.contains('note')) {
    final isText = _s(m['noteType']) == 'text';
    out.add([
      ('Note', '${_noteText(log, m, notes)}${isText ? '' : ' note added'}'),
      ('Added by', _s(m['addedBy']).isEmpty ? 'Unknown' : _s(m['addedBy'])),
    ]);
  }
  if (action.contains('created')) {
    out.add([
      ('Date', _s(m['appointmentDate'])),
      ('Timing', _s(m['timing'])),
      ('Department', _s(m['department'])),
    ]);
  }
  return out;
}

/// The Profile tab's Visit Statistics, worked out as the web does: the
/// counts and the last visit come from `/appointments/stats-by-mobile`
/// ([stats]), the notes, departments, manager and first visit from the
/// appointment itself.
({
  int totalVisits,
  int completed,
  int rescheduled,
  int totalNotes,
  String firstVisit,
  String lastVisit,
  List<String> departments,
  List<String> managers,
}) appointmentVisitStats(Map<String, dynamic> appointment, Map<String, dynamic> stats) {
  int n(dynamic v) => v is num ? v.toInt() : (int.tryParse('${v ?? ''}') ?? 0);
  String two(int v) => v.toString().padLeft(2, '0');
  DateTime? date(dynamic v) {
    final s = '${v ?? ''}'.trim();
    if (s.isEmpty) return null;
    final d = DateTime.tryParse(s);
    if (d == null) return null;
    // A plain "YYYY-MM-DD" is a calendar day; a full timestamp is shown in
    // the phone's time, as the browser does.
    return s.length <= 10 ? d : d.toLocal();
  }

  final notes = appointment['notes'];
  final first = date(appointment['createdAt']) ?? date(appointment['appointmentDate']);
  final last = date(stats['lastVisitDate']);
  List<String> one(dynamic v) => ['${v ?? ''}'.trim()].where((s) => s.isNotEmpty).toList();
  return (
    totalVisits: n(stats['totalVisits']),
    completed: n(stats['completed']),
    rescheduled: n(stats['rescheduled']),
    totalNotes: notes is List ? notes.length : 0,
    // First Visit as DD/MM/YYYY; Last Visit as the browser's own date text
    // (M/D/YYYY), exactly as the web shows them.
    firstVisit: first == null ? 'N/A' : '${two(first.day)}/${two(first.month)}/${first.year}',
    lastVisit: last == null ? 'N/A' : '${last.month}/${last.day}/${last.year}',
    departments: one(appointment['department']),
    managers: one(appointment['manager']),
  );
}
