// Ticketing Dashboard figures, computed the way my.askeva.io's
// Ticketing Dashboard computes them, from the raw tickets of
// GET /ticketing/dashboard (`data.tickets`) and its `data.agentPerformance`.
//
// Every rule here mirrors the web exactly: statuses and priorities are
// compared case-sensitively ("Complete", "medium"), dates are the ticket's own
// fields (createdDate, assignedDate, completedDate…), and nothing is invented
// when a list is empty.

import 'package:flutter/material.dart' show DateTimeRange;

/// A ticket's raw field as text ('' when missing).
String _str(Object? v) {
  if (v == null) return '';
  if (v is Map) return (v['name'] ?? v['username'] ?? v['email'] ?? '').toString();
  return v.toString();
}

/// Parses a ticket date the way moment does for the web (ISO strings and
/// epoch numbers); null when missing or unreadable.
DateTime? ticketDate(Object? raw) {
  if (raw == null) return null;
  if (raw is num) return DateTime.fromMillisecondsSinceEpoch(raw.toInt());
  final s = raw.toString().trim();
  if (s.isEmpty) return null;
  final d = DateTime.tryParse(s);
  if (d != null) return d;
  final n = int.tryParse(s);
  if (n != null) return DateTime.fromMillisecondsSinceEpoch(n);
  return null;
}

DateTime? _created(Map t) => ticketDate(t['createdDate'] ?? t['createdAt']);

String _status(Map t) => _str(t['status']);

/// The web's "Assigned Person": the ticket's raw `assignedTo`.
String ticketAssignee(Map t) => _str(t['assignedTo']).trim();

/// The tickets the Overview uses: all of them, or, with a date range, those
/// created from the start of its first day to the end of its last day.
List<Map<String, dynamic>> ticketsInRange(List<Map<String, dynamic>> tickets, DateTimeRange? range) {
  if (range == null) return tickets;
  final start = DateTime(range.start.year, range.start.month, range.start.day);
  final end = DateTime(range.end.year, range.end.month, range.end.day, 23, 59, 59, 999);
  return tickets.where((t) {
    final d = _created(t);
    if (d == null) return false;
    return !d.isBefore(start) && !d.isAfter(end);
  }).toList();
}

/// The Overview's stat cards (web `R`): exact status matches.
class TicketOverviewCounts {
  final int total, assigned, inProgress, awaiting, pending, completed, reopened;
  const TicketOverviewCounts({
    required this.total,
    required this.assigned,
    required this.inProgress,
    required this.awaiting,
    required this.pending,
    required this.completed,
    required this.reopened,
  });

  factory TicketOverviewCounts.of(List<Map<String, dynamic>> tickets) {
    int n(String status) => tickets.where((t) => _status(t) == status).length;
    return TicketOverviewCounts(
      total: tickets.length,
      assigned: n('Assigned'),
      inProgress: n('In Progress'),
      awaiting: n('Awaiting Customer Response'),
      pending: n('Pending'),
      completed: n('Complete'),
      reopened: n('Reopened'),
    );
  }
}

/// Priority Distribution donut (web: "Critical", "High", "medium", "Low").
Map<String, int> ticketPriorityCounts(List<Map<String, dynamic>> tickets) {
  int n(String p) => tickets.where((t) => _str(t['priority']) == p).length;
  return {'Critical': n('Critical'), 'High': n('High'), 'Medium': n('medium'), 'Low': n('Low')};
}

/// One Department Breakdown row.
class TicketDepartmentRow {
  final String name;
  final int total, completed;
  const TicketDepartmentRow(this.name, this.total, this.completed);
  int get opened => total - completed;
  int get rate => total > 0 ? (completed / total * 100).round() : 0;
}

/// Department Breakdown: grouped by `department_field` ("Unassigned" when
/// blank), in the order departments first appear.
List<TicketDepartmentRow> ticketDepartmentBreakdown(List<Map<String, dynamic>> tickets) {
  final totals = <String, int>{};
  final done = <String, int>{};
  for (final t in tickets) {
    final d = _str(t['department_field']);
    final name = d.isEmpty ? 'Unassigned' : d;
    totals[name] = (totals[name] ?? 0) + 1;
    if (_status(t) == 'Complete') done[name] = (done[name] ?? 0) + 1;
  }
  return [for (final e in totals.entries) TicketDepartmentRow(e.key, e.value, done[e.key] ?? 0)];
}

/// One agent (or the "Others" group) in the Agent Performance chart.
class TicketAgentStat {
  final String agent;
  final int total, completed, open;
  final double rate;
  final bool isGrouped;
  const TicketAgentStat(this.agent, this.total, this.completed, this.open, this.rate, {this.isGrouped = false});
}

/// The web's number reader for agentPerformance values.
int _num(Object? v) {
  if (v is List) return v.isEmpty ? 0 : _num(v.first);
  if (v is num) return v.toInt();
  if (v is Map) {
    // `total || count || value || 0`: the first value that isn't empty or 0.
    for (final k in const ['total', 'count', 'value']) {
      final x = v[k];
      if (x == null || x == 0 || x == '' || x == false) continue;
      return x is num ? x.toInt() : (int.tryParse(x.toString()) ?? 0);
    }
    return 0;
  }
  return int.tryParse((v ?? '').toString()) ?? 0;
}

double _rate(int completed, int total) {
  if (total <= 0) return 0;
  return double.parse((completed / total * 100).toStringAsFixed(1));
}

/// The chart keeps the top [kTopAgents] agents that have at least
/// [kTopAgentMinTickets] tickets; everyone else is summed under "Others".
const kTopAgents = 5;
const kTopAgentMinTickets = 10;

/// Agent Performance chart and Completion Rates (web `F.performanceData`).
List<TicketAgentStat> ticketAgentChart(List<Map<String, dynamic>> tickets, List<Map<String, dynamic>> agentPerformance) {
  final all = <TicketAgentStat>[];
  if (agentPerformance.isNotEmpty) {
    for (final a in agentPerformance) {
      final name = _str(a['_id']).isNotEmpty ? _str(a['_id']) : (_str(a['agent']).isNotEmpty ? _str(a['agent']) : 'Unknown');
      final total = _num(a['totalTickets']);
      final completed = _num(a['completedTickets']);
      all.add(TicketAgentStat(name, total, completed, total - completed, _rate(completed, total)));
    }
  } else {
    final names = <String>{for (final t in tickets) ticketAssignee(t)}..remove('');
    for (final name in names) {
      final mine = tickets.where((t) => ticketAssignee(t) == name).toList();
      final completed = mine.where((t) => _status(t) == 'Complete').length;
      all.add(TicketAgentStat(name, mine.length, completed, mine.length - completed, _rate(completed, mine.length)));
    }
  }
  final active = all.where((a) => a.total > 0 || a.completed > 0 || a.open > 0).toList();
  // A stable sort, most tickets first (JavaScript's sort keeps ties in order).
  final indexed = [for (var i = 0; i < active.length; i++) (i, active[i])]
    ..sort((x, y) {
      final c = y.$2.total.compareTo(x.$2.total);
      return c != 0 ? c : x.$1.compareTo(y.$1);
    });
  final sorted = [for (final e in indexed) e.$2];

  final top = <TicketAgentStat>[];
  final rest = <TicketAgentStat>[];
  for (var i = 0; i < sorted.length; i++) {
    (i < kTopAgents && sorted[i].total >= kTopAgentMinTickets ? top : rest).add(sorted[i]);
  }
  if (rest.isNotEmpty) {
    final total = rest.fold<int>(0, (s, a) => s + a.total);
    final completed = rest.fold<int>(0, (s, a) => s + a.completed);
    final open = rest.fold<int>(0, (s, a) => s + a.open);
    top.add(TicketAgentStat('Others', total, completed, open, _rate(completed, total), isGrouped: true));
  }
  return top;
}

/// One row of the Agent Performance Summary table (web `G`).
class TicketAgentSummary {
  final String agent;
  final int total, completed;
  final String latestCreated, nearestDue, latestAssigned, avgDuration, latestCompleted;
  const TicketAgentSummary({
    required this.agent,
    required this.total,
    required this.completed,
    required this.latestCreated,
    required this.nearestDue,
    required this.latestAssigned,
    required this.avgDuration,
    required this.latestCompleted,
  });
}

String _two(int n) => n.toString().padLeft(2, '0');

/// "DD/MM/YYYY HH:mm" in the phone's local time, as on the web.
String formatTicketDateTime(DateTime? d) {
  if (d == null) return 'N/A';
  final l = d.toLocal();
  return '${_two(l.day)}/${_two(l.month)}/${l.year} ${_two(l.hour)}:${_two(l.minute)}';
}

/// The web's duration text: "1d 2h 3m", "2h 3m" or "3m".
String formatTicketDuration(double minutes) {
  final days = (minutes / 1440).floor();
  final hours = ((minutes % 1440) / 60).floor();
  final mins = (minutes % 60).round();
  if (days > 0) return '${days}d ${hours}h ${mins}m';
  if (hours > 0) return '${hours}h ${mins}m';
  return '${mins}m';
}

DateTime? _latest(Iterable<DateTime?> ds) {
  DateTime? best;
  for (final d in ds) {
    if (d != null && (best == null || d.isAfter(best))) best = d;
  }
  return best;
}

DateTime? _earliest(Iterable<DateTime?> ds) {
  DateTime? best;
  for (final d in ds) {
    if (d != null && (best == null || d.isBefore(best))) best = d;
  }
  return best;
}

/// Agent Performance Summary: one row for every assigned person, over all
/// tickets (the web's table ignores the Overview's date range).
List<TicketAgentSummary> ticketAgentSummaries(List<Map<String, dynamic>> tickets) {
  final names = <String>{for (final t in tickets) ticketAssignee(t)}..remove('');
  return [
    for (final name in names)
      () {
        final mine = tickets.where((t) => ticketAssignee(t) == name).toList();
        final created = mine.map(_created).whereType<DateTime>().toList();
        final assignedRaw = mine
            .map((t) => ticketDate(t['assignedDate'] ?? t['assigned_date'] ?? t['updatedDate'] ?? t['updated_at']))
            .whereType<DateTime>()
            .toList();
        final assigned = assignedRaw.isNotEmpty ? assignedRaw : created;
        final completedDates = mine.map((t) => ticketDate(t['completedDate'] ?? t['completed_date'])).whereType<DateTime>().toList();

        // Average time from assignment (or creation) to completion.
        final done = mine.where((t) {
          final s = _status(t).toLowerCase();
          final hasStart = t['createdDate'] != null || t['assignedDate'] != null || t['updatedDate'] != null;
          final hasEnd = (t['completedDate'] ?? t['completed_date']) != null;
          return (s == 'complete' || s == 'completed') && hasStart && hasEnd;
        }).toList();
        var avg = 'N/A';
        if (done.isNotEmpty) {
          var sum = 0;
          for (final t in done) {
            final start = ticketDate(t['assignedDate'] ?? t['createdDate'] ?? t['updatedDate']);
            final end = ticketDate(t['completedDate'] ?? t['completed_date']);
            if (start == null || end == null) continue;
            final m = end.difference(start).inMinutes;
            if (m > 0) sum += m;
          }
          avg = formatTicketDuration(sum / done.length);
        }

        return TicketAgentSummary(
          agent: name,
          total: mine.length,
          completed: mine.where((t) => _status(t) == 'Complete').length,
          latestCreated: formatTicketDateTime(_latest(created)),
          nearestDue: formatTicketDateTime(_earliest(mine.map((t) => ticketDate(t['dueDate'])))),
          latestAssigned: formatTicketDateTime(_latest(assigned)),
          avgDuration: avg,
          latestCompleted: formatTicketDateTime(_latest(completedDates)),
        );
      }(),
  ];
}

/// Ticket Trends periods, as in the web's ⋮ menu.
enum TicketTrendPeriod { today, last7Days, last28Days }

extension TicketTrendPeriodLabel on TicketTrendPeriod {
  String get label => switch (this) {
        TicketTrendPeriod.today => 'Today',
        TicketTrendPeriod.last7Days => 'Last 7 Days',
        TicketTrendPeriod.last28Days => 'Last 28 Days',
      };
}

/// The series of the Ticket Trends chart, in the web's legend order.
const kTicketTrendSeries = ['Total Tickets', 'Assigned', 'In Progress', 'Awaiting Customer', 'Reopened', 'Pending', 'Completed'];

/// One point on the Ticket Trends chart: an hour, a day or a week.
class TicketTrendPoint {
  final String label;
  final DateTime start, end;

  /// Count per series name in [kTicketTrendSeries].
  final Map<String, int> counts;
  const TicketTrendPoint(this.label, this.start, this.end, this.counts);
  int get total => counts['Total Tickets'] ?? 0;
}

/// Sunday 00:00 of [d]'s week (moment's default week start).
DateTime _startOfWeek(DateTime d) {
  final day = DateTime(d.year, d.month, d.day);
  return day.subtract(Duration(days: day.weekday % 7));
}

/// Ticket Trends Over Time (web `D` labels and `L` series). Each status is
/// counted on the date the web uses for it: Assigned by assignedDate, In
/// Progress / Awaiting / Reopened by updatedDate, Pending by createdDate and
/// Completed by completedDate (each falling back to createdDate as on the web).
List<TicketTrendPoint> ticketTrends(List<Map<String, dynamic>> tickets, TicketTrendPeriod period, {DateTime? now}) {
  final n = now ?? DateTime.now();
  final today = DateTime(n.year, n.month, n.day);
  final buckets = <(String, DateTime, DateTime)>[];
  switch (period) {
    case TicketTrendPeriod.today:
      for (var h = 0; h < 24; h++) {
        buckets.add(('${_two(h)}:00', DateTime(n.year, n.month, n.day, h), DateTime(n.year, n.month, n.day, h + 1)));
      }
    case TicketTrendPeriod.last7Days:
      for (var i = 0; i < 7; i++) {
        final day = DateTime(today.year, today.month, today.day - (6 - i));
        buckets.add(('${_two(day.day)}/${_two(day.month)}', day, DateTime(day.year, day.month, day.day + 1)));
      }
    case TicketTrendPeriod.last28Days:
      final thisWeek = _startOfWeek(today);
      for (var i = 0; i < 4; i++) {
        final start = DateTime(thisWeek.year, thisWeek.month, thisWeek.day - 7 * (3 - i));
        buckets.add(('Week ${i + 1} (${_two(start.day)}/${_two(start.month)})', start, DateTime(start.year, start.month, start.day + 7)));
      }
  }

  bool inside(DateTime? d, DateTime a, DateTime b) => d != null && !d.isBefore(a) && d.isBefore(b);

  return [
    for (final (label, a, b) in buckets)
      TicketTrendPoint(label, a, b, {
        'Total Tickets': tickets.where((t) => inside(_created(t), a, b)).length,
        'Assigned': tickets.where((t) => _status(t) == 'Assigned' && inside(ticketDate(t['assignedDate']) ?? _created(t), a, b)).length,
        'In Progress': tickets.where((t) => _status(t) == 'In Progress' && inside(ticketDate(t['updatedDate']) ?? _created(t), a, b)).length,
        'Awaiting Customer':
            tickets.where((t) => _status(t) == 'Awaiting Customer Response' && inside(ticketDate(t['updatedDate']) ?? _created(t), a, b)).length,
        'Reopened': tickets.where((t) => _status(t) == 'Reopened' && inside(ticketDate(t['updatedDate']) ?? _created(t), a, b)).length,
        'Pending': tickets.where((t) => _status(t) == 'Pending' && inside(_created(t), a, b)).length,
        'Completed': tickets.where((t) => _status(t) == 'Complete' && inside(ticketDate(t['completedDate']), a, b)).length,
      }),
  ];
}
