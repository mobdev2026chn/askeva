/// Notes newest first, the way my.askeva.io lists Lead and Appointment notes.
library;

/// When a note was added: `createdAt`, else `timestamp` (ISO text or epoch
/// milliseconds), else null.
DateTime? _addedAt(Map<String, dynamic> n) {
  for (final v in [n['createdAt'], n['timestamp']]) {
    if (v == null) continue;
    if (v is num) return DateTime.fromMillisecondsSinceEpoch(v.toInt(), isUtc: true);
    final text = v.toString().trim();
    final ms = int.tryParse(text);
    if (ms != null) return DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
    final parsed = DateTime.tryParse(text);
    if (parsed != null) return parsed;
  }
  return null;
}

/// [notes] with the most recently added first. Undated notes go last; notes
/// added at the same moment keep their original order.
List<Map<String, dynamic>> notesNewestFirst(Iterable<Map<String, dynamic>> notes) {
  final list = notes.toList();
  final keys = [for (final n in list) _addedAt(n)?.millisecondsSinceEpoch];
  final idx = List.generate(list.length, (i) => i)
    ..sort((a, b) {
      final ka = keys[a], kb = keys[b];
      if (ka != kb) {
        if (ka == null) return 1;
        if (kb == null) return -1;
        return kb.compareTo(ka);
      }
      return a.compareTo(b);
    });
  return [for (final i in idx) list[i]];
}

/// The "by …" of a note, as the web prints it (`createdBy || author ||
/// "System"`): blank values are skipped, and an author object gives its
/// email or name.
String noteAuthor(Map<String, dynamic> note) {
  for (final key in const ['createdBy', 'author']) {
    final v = note[key];
    final s = v is Map ? (v['email'] ?? v['name'] ?? v['username'] ?? '').toString().trim() : (v ?? '').toString().trim();
    if (s.isNotEmpty) return s;
  }
  return 'System';
}
