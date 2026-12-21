import 'dart:convert';
import 'dto.dart';

// The ticketing rules of the web app (my.askeva.io), so the app lists,
// counts and offers exactly what the web does.

/// Ticket statuses as the web stores and shows them. "Complete" (never
/// "Completed" or "Resolved").
const List<String> kTicketStatuses = ['Assigned', 'Awaiting Customer Response', 'In Progress', 'Pending', 'Complete', 'Reopened'];

/// The web's filter priorities, highest first.
const List<String> kTicketPriorities = ['Critical', 'High', 'Medium', 'Low'];

/// Kanban columns (group by status), in the web's order.
const List<String> kTicketKanbanColumns = kTicketStatuses;

/// Complete in the web's tab counts: "complete" or "completed", any case.
bool isTicketComplete(String status) {
  final l = status.trim().toLowerCase();
  return l == 'complete' || l == 'completed';
}

/// The statuses a person can move a ticket to (Update Status, in the list
/// and in the ticket): a Complete (or legacy Closed) ticket can only be
/// Reopened; any other ticket can go to Awaiting Customer Response, In
/// Progress or Complete. Assigned and Pending are never chosen by hand.
List<String> ticketStatusChoices(String current) {
  final l = current.trim().toLowerCase();
  if (l == 'complete' || l == 'completed' || l == 'closed') return const ['Reopened'];
  return const ['Awaiting Customer Response', 'In Progress', 'Complete'];
}

/// Bulk Update's status choices: Reopened when every selected ticket is
/// Complete, otherwise In Progress, Awaiting Customer Response or Complete.
List<String> bulkStatusChoices(Iterable<TicketDto> tickets) =>
    tickets.isNotEmpty && tickets.every((t) => isTicketComplete(t.status))
        ? const ['Reopened']
        : const ['In Progress', 'Awaiting Customer Response', 'Complete'];

/// The web's list tabs.
enum TicketTab { open, all, starred, spam, feedback }

/// Tab counts, from the list after search and filters: Open is every
/// non-spam ticket that isn't Complete, All every non-spam ticket, Starred
/// every starred one and Spam every spam one.
({int open, int all, int starred, int spam}) ticketTabCounts(List<TicketDto> tickets) => (
      open: tickets.where((t) => !t.isSpam && !isTicketComplete(t.status)).length,
      all: tickets.where((t) => !t.isSpam).length,
      starred: tickets.where((t) => t.isStarred).length,
      spam: tickets.where((t) => t.isSpam).length,
    );

/// The tickets a tab lists. In Kanban View the Open tab shows every
/// non-spam ticket, Complete included, as on the web.
List<TicketDto> ticketsForTab(List<TicketDto> tickets, TicketTab tab, {bool kanban = false}) => switch (tab) {
      TicketTab.open => tickets.where((t) => !t.isSpam && (kanban || !isTicketComplete(t.status))).toList(),
      TicketTab.all => tickets.where((t) => !t.isSpam).toList(),
      TicketTab.starred => tickets.where((t) => t.isStarred).toList(),
      TicketTab.spam => tickets.where((t) => t.isSpam).toList(),
      TicketTab.feedback => const [],
    };

/// The web's search: customer name, subject, ticket ID, assigned agent,
/// mobile number, priority or status containing the text, any case.
bool ticketMatchesSearch(TicketDto t, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return true;
  return [t.customer, t.subject, t.id, t.agent, t.mobile, t.priority, t.status].any((v) => v.toLowerCase().contains(q));
}

List<String> _uniqueSorted(Iterable<String> values) {
  final out = {for (final v in values) if (v.trim().isNotEmpty) v.trim()}.toList()..sort();
  return out;
}

/// Filter › Department: every department the loaded tickets have.
List<String> ticketDepartmentOptions(List<TicketDto> tickets) => _uniqueSorted(tickets.map((t) => t.department));

/// Filter › Agent: everyone the loaded tickets are assigned to.
List<String> ticketAgentOptions(List<TicketDto> tickets) => _uniqueSorted(tickets.map((t) => t.agent));

/// Each mobile number once, in the order first seen (Bulk Update).
List<String> uniqueTicketMobiles(Iterable<TicketDto> tickets) => [
      ...{for (final t in tickets) if (t.mobile.trim().isNotEmpty) t.mobile.trim()},
    ];

/// Kanban (group by status): each column holds the tickets whose status is
/// exactly that column's.
Map<String, List<TicketDto>> ticketKanbanGroups(List<TicketDto> tickets) => {
      for (final c in kTicketKanbanColumns) c: tickets.where((t) => t.status == c).toList(),
    };

/// Why a Kanban drop from [from] to [to] isn't allowed, or null when it is.
String? kanbanMoveError(String from, String to) {
  if (isTicketComplete(from) && to != 'Reopened') return 'Completed tickets can only be moved to Reopened.';
  if (to == 'Reopened' && !isTicketComplete(from)) return 'Reopen can be only accepted from completed tickets.';
  if (to == 'Assigned') return 'You cannot change the status back to Assigned.';
  if (to == 'Pending') return 'You cannot change the status Pending, it is an automation process';
  return null;
}

// ── Create Ticket form ──────────────────────────────────────────────────────

/// The web's form fields when the server has none configured.
const List<Map<String, dynamic>> kDefaultTicketingFields = [
  {'fieldKey': 'department_field', 'fieldName': 'Select Department', 'fieldType': 'select', 'mandatory': true, 'placeholder': 'Select department', 'isStatic': true},
  {'fieldKey': 'description', 'fieldName': 'Description', 'fieldType': 'textarea', 'mandatory': true, 'isStatic': true},
  {'fieldKey': 'subject', 'fieldName': 'Subject', 'fieldType': 'textarea', 'mandatory': true, 'isStatic': true},
  {'fieldKey': 'document', 'fieldName': 'Document', 'fieldType': 'document', 'mandatory': false, 'isStatic': true},
];

/// `ticketingFields` from GET /ticketing/settings/configuration, in the
/// server's order (the order Ticket Form drag and drop saves).
List<Map<String, dynamic>> ticketingFieldsOf(Map<String, dynamic> config) {
  final raw = config['ticketingFields'] ?? (config['data'] is Map ? (config['data'] as Map)['ticketingFields'] : null);
  if (raw is List && raw.isNotEmpty) {
    return [for (final f in raw) if (f is Map) f.cast<String, dynamic>()];
  }
  return [for (final f in kDefaultTicketingFields) Map<String, dynamic>.from(f)];
}

/// The fields the create form draws itself, in its first three rows.
const Set<String> kTicketFormFixedKeys = {'department_field', 'assignedTo', 'priority', 'customerName', 'mobileNumber', 'mobileCountryCode', 'companyName'};

/// The rest of the create form, as on the web: every field shown in the
/// form (not hidden in Ticket Form) other than the fixed ones, in the
/// configured order: Description, Subject, Document and custom fields.
List<Map<String, dynamic>> ticketFormExtraFields(List<Map<String, dynamic>> fields) => [
      for (final f in fields)
        if (f['displayInForm'] != false && !kTicketFormFixedKeys.contains((f['fieldKey'] ?? '').toString()) && (f['fieldKey'] ?? '').toString().isNotEmpty) f,
    ];

/// A field's options as text (`["A","B"]` or `[{label,value}]`).
List<String> ticketFieldOptions(Map<String, dynamic> field) {
  final raw = field['options'];
  if (raw is! List) return const [];
  return [
    for (final o in raw)
      if (o is Map) (o['label'] ?? o['value'] ?? '').toString() else o.toString(),
  ].where((o) => o.trim().isNotEmpty).toList();
}

// ── Agents and departments ──────────────────────────────────────────────────

/// The departments an agent handles tickets for: `config.ticketing.department`
/// and `config.ticketing.departments`.
List<String> agentTicketingDepartments(Map<String, dynamic> agent) {
  final cfg = agent['config'];
  final t = cfg is Map ? cfg['ticketing'] : null;
  if (t is! Map) return const [];
  return {
    if ((t['department'] ?? '').toString().trim().isNotEmpty) t['department'].toString().trim(),
    if (t['departments'] is List)
      for (final d in t['departments'] as List)
        if (d.toString().trim().isNotEmpty) d.toString().trim(),
  }.toList();
}

/// A ticketing agent: switched on for Ticketing with a ticketing setup.
bool isTicketingAgent(Map<String, dynamic> a) {
  final type = a['agentType'];
  final cfg = a['config'];
  return type is Map && type['ticketing'] == true && cfg is Map && cfg['ticketing'] is Map;
}

String agentUsername(Map<String, dynamic> a) => (a['username'] ?? a['name'] ?? '').toString();

/// Departments with an active SLA policy (Switch Agent and the create form
/// offer only these).
List<String> activeSlaDepartments(List<Map<String, dynamic>> policies) => [
      ...{
        for (final p in policies)
          if (p['active'] == true && (p['department'] ?? '').toString().trim().isNotEmpty) p['department'].toString().trim(),
      },
    ];

/// The owner and admins see every agent; anyone else only themselves.
List<Map<String, dynamic>> _visibleAgents(List<Map<String, dynamic>> agents, String? role, String? email) {
  final r = (role ?? '').trim().toLowerCase();
  if (role == null || r == 'client' || r == 'admin') return agents;
  final me = (email ?? '').trim().toLowerCase();
  return agents.where((a) => me.isNotEmpty && (a['email'] ?? '').toString().trim().toLowerCase() == me).toList();
}

/// Create Ticket › Department: the departments of the ticketing agents
/// that also have an active SLA policy.
List<String> createTicketDepartments(List<Map<String, dynamic>> agents, List<String> slaDepartments, {String? role, String? email}) {
  final sla = slaDepartments.toSet();
  return [
    ...{
      for (final a in _visibleAgents(agents, role, email))
        if (isTicketingAgent(a))
          for (final d in agentTicketingDepartments(a))
            if (sla.contains(d)) d,
    },
  ];
}

/// The ticketing agents who handle [department] (Create Ticket › Assign To
/// and Switch Agent › Select Agent).
List<Map<String, dynamic>> ticketAgentsForDepartment(List<Map<String, dynamic>> agents, String department, {String? role, String? email}) => [
      for (final a in _visibleAgents(agents, role, email))
        if (isTicketingAgent(a) && agentTicketingDepartments(a).contains(department) && agentUsername(a).isNotEmpty) a,
    ];

// ── Send Template picker ────────────────────────────────────────────────────

/// The picker's category tabs (the template's `type`), Marketing first.
const List<String> kTemplateCategoryTabs = ['Marketing', 'Utility', 'Authentication'];

/// The picker's media filters (the template's header type).
const List<String> kTemplateMediaFilters = ['All', 'Text', 'Image', 'File', 'Video'];

/// Whether [t] is listed under the category [tab]; Marketing also takes
/// templates of no known category.
bool templateInCategoryTab(TemplateDto t, String tab) {
  final c = t.category.trim().toLowerCase();
  return switch (tab) {
    'Utility' => c == 'utility',
    'Authentication' => c == 'authentication',
    _ => c != 'utility' && c != 'authentication',
  };
}

/// Whether [t] has the header [media] (All takes every template).
bool templateHasMedia(TemplateDto t, String media) {
  final h = t.headerType.trim().toLowerCase();
  return switch (media) {
    'Text' => h == 'text' || h.isEmpty || h == 'none',
    'Image' => h == 'image',
    'File' => h == 'file' || h == 'document',
    'Video' => h == 'video',
    _ => true,
  };
}

/// Carousel and catalog templates can't be sent from a ticket.
bool templateSendableFromTicket(TemplateDto t) {
  final s = t.subType.trim().toLowerCase();
  return !t.isCarousel && s != 'catalog' && s != 'mpm';
}

/// The templates the picker shows: in the tab, with the media, whose name
/// contains [query]; newest first.
List<TemplateDto> ticketTemplatePickerList(List<TemplateDto> all, {required String tab, required String media, String query = ''}) {
  final q = query.trim().toLowerCase();
  final list = all
      .where((t) => templateInCategoryTab(t, tab) && templateHasMedia(t, media) && (q.isEmpty || t.name.toLowerCase().contains(q)))
      .toList();
  list.sort((a, b) => (b.createdAt ?? DateTime(0)).compareTo(a.createdAt ?? DateTime(0)));
  return list;
}

// ── Ticket Notes ────────────────────────────────────────────────────────────

/// The web's Ticket Notes types, in its order.
const List<String> kTicketNoteTypes = ['text', 'audio', 'image', 'video', 'document'];

/// Text notes hold at most this many characters.
const int kTicketTextNoteMax = 200;

/// Which files each Ticket Notes type takes and how big they may be.
const Map<String, ({List<String> extensions, int maxMb})> kTicketNoteFileRules = {
  'image': (extensions: ['jpg', 'jpeg', 'png', 'gif', 'bmp', 'webp'], maxMb: 5),
  'video': (extensions: ['mp4', 'avi', 'mov', 'wmv', 'flv', 'webm', 'mkv'], maxMb: 50),
  'audio': (extensions: ['mp3', 'wav', 'aac', 'ogg', 'm4a', 'flac', 'wma'], maxMb: 10),
  'document': (extensions: ['pdf', 'doc', 'docx', 'xls', 'xlsx', 'txt', 'ppt', 'pptx'], maxMb: 10),
};

/// Why [fileName] ([sizeBytes] long) can't be a [type] note, in the web's
/// words, or null when it can.
String? ticketNoteFileError(String type, String fileName, int sizeBytes) {
  final rule = kTicketNoteFileRules[type];
  if (rule == null) return null;
  final dot = fileName.lastIndexOf('.');
  final ext = dot < 0 ? '' : fileName.substring(dot + 1).trim().toLowerCase();
  if (!rule.extensions.contains(ext)) return 'Invalid file type. Allowed: ${rule.extensions.join(',')}';
  if (sizeBytes > rule.maxMb * 1024 * 1024) return '$fileName exceeds ${rule.maxMb}MB limit';
  return null;
}

/// The body of POST /ticketing/tickets/{_id}/notes, as the web sends it.
Map<String, dynamic> ticketNoteBody(
  String type, {
  String? text,
  String? url,
  String? fileName,
  int? size,
  String? mime,
  bool recorded = false,
}) {
  if (type == 'text') return {'type': 'text', 'content': (text ?? '').trim()};
  if (type == 'audio' && recorded) return {'type': 'audio', 'audioData': url, 'audioSource': 'record'};
  final media = [
    {'name': fileName ?? 'file', 'type': mime ?? type, 'size': size ?? 0, 'url': url},
  ];
  if (type == 'audio') return {'type': 'audio', 'mediaData': media, 'audioData': url, 'audioSource': 'upload'};
  return {'type': type, 'mediaData': media};
}

/// The text a picked video note puts in the reply box: its description,
/// else its content, else its title. Never the video's link.
String videoNoteReplyText(Map<String, dynamic> note) {
  for (final k in ['description', 'content', 'title']) {
    final v = (note[k] ?? '').toString().trim();
    if (v.isNotEmpty) return v;
  }
  return '';
}

/// The text a picked quick reply puts in the reply box.
String quickReplyText(Map<String, dynamic> reply) {
  for (final k in ['message', 'content', 'text', 'reply', 'title']) {
    final v = (reply[k] ?? '').toString().trim();
    if (v.isNotEmpty) return v;
  }
  return '';
}

// ── SLA ─────────────────────────────────────────────────────────────────────

/// The SLA policy for the ticket's department (`department_field`), any case.
Map<String, dynamic>? slaPolicyForDepartment(List<Map<String, dynamic>> policies, String department) {
  final d = department.trim().toLowerCase();
  if (d.isEmpty) return null;
  for (final p in policies) {
    if ((p['department'] ?? '').toString().trim().toLowerCase() == d) return p;
  }
  return null;
}

Duration _unitDuration(num amount, String unit) {
  final u = unit.trim().toLowerCase();
  if (u.startsWith('day')) return Duration(milliseconds: (amount * 86400000).round());
  if (u.startsWith('hour')) return Duration(milliseconds: (amount * 3600000).round());
  return Duration(milliseconds: (amount * 60000).round());
}

/// "3 minutes" — a target as the web writes it, or null when not set.
String? slaTargetText(Map<String, dynamic> ticket, Map<String, dynamic>? policy, {required bool firstResponse, String? priority}) {
  final tr = ticket['slaTracking'];
  final key = firstResponse ? 'firstResponseTime' : 'resolutionTime';
  if (tr is Map && tr[key] != null && tr[key].toString().isNotEmpty) {
    return '${tr[key]} ${(tr['${key}Unit'] ?? 'minutes')}';
  }
  if (policy == null) return null;
  final p = (priority ?? ticket['priority'] ?? 'medium').toString().trim().toLowerCase();
  final base = '${p.isEmpty ? 'medium' : p}${firstResponse ? 'FirstResponse' : 'Resolution'}Time';
  final v = policy[base];
  if (v == null || v.toString().isEmpty) return null;
  return '$v ${(policy['${base}Unit'] ?? 'minutes')}';
}

/// The resolution target as a duration (for the countdown's progress bar).
Duration? slaResolutionDuration(Map<String, dynamic> ticket, Map<String, dynamic>? policy) {
  final tr = ticket['slaTracking'];
  if (tr is Map && tr['resolutionTime'] is num) {
    return _unitDuration(tr['resolutionTime'] as num, (tr['resolutionTimeUnit'] ?? 'minutes').toString());
  }
  if (policy == null) return null;
  final p = (ticket['priority'] ?? 'medium').toString().trim().toLowerCase();
  final v = num.tryParse('${policy['${p}ResolutionTime'] ?? ''}');
  if (v == null) return null;
  return _unitDuration(v, (policy['${p}ResolutionTimeUnit'] ?? 'minutes').toString());
}

DateTime? _date(dynamic v) {
  if (v == null) return null;
  if (v is num) return DateTime.fromMillisecondsSinceEpoch(v.toInt());
  return DateTime.tryParse(v.toString());
}

/// Time left before the SLA is breached, as on the web: while the timer is
/// paused, the balance it kept; otherwise the due date minus now (negative
/// once breached). Null when it can't be worked out.
Duration? slaRemaining(Map<String, dynamic> ticket, Map<String, dynamic>? policy, DateTime now) {
  final tr = ticket['slaTracking'] is Map ? (ticket['slaTracking'] as Map).cast<String, dynamic>() : const <String, dynamic>{};
  if (tr['isTimerPaused'] == true && tr['remainingBalanceTime'] is num) {
    return Duration(milliseconds: (tr['remainingBalanceTime'] as num).toInt());
  }
  final due = _date(ticket['dueDate']);
  if (due != null) return due.difference(now);
  final res = slaResolutionDuration(ticket, policy);
  if (res == null) return null;
  final status = (ticket['status'] ?? '').toString();
  final started = _date(tr['timerStartedAt']);
  if (status == 'Assigned' && started != null) return res - now.difference(started);
  if (status == 'Reopened') {
    final s = _date(tr['slaEffectiveStart']) ?? started;
    if (s != null) return res - now.difference(s);
  }
  final created = _date(ticket['createdDate'] ?? ticket['createdAt']);
  if (created == null) return null;
  final paused = Duration(milliseconds: (num.tryParse('${tr['accumulatedPausedTime'] ?? 0}') ?? 0).toInt());
  return res - (now.difference(created) - paused);
}

/// The ticket's first-response state, worked out as the web does:
/// `achieved`, `pending` (with the time left) or `missed`; null when there's
/// no target to measure against. [logs] are the ticket's activity logs.
({String status, Duration? remaining, String target})? firstResponseState(
  Map<String, dynamic> ticket,
  Map<String, dynamic>? policy,
  List<Map<String, dynamic>> logs,
  DateTime now,
) {
  final tr = ticket['slaTracking'] is Map ? (ticket['slaTracking'] as Map).cast<String, dynamic>() : const <String, dynamic>{};
  String targetOf(dynamic v, dynamic unit) => '${v ?? 1} ${unit ?? 'minutes'}';
  if (tr['firstResponseBreachedAt'] != null) {
    return (status: 'missed', remaining: null, target: targetOf(tr['firstResponseTime'], tr['firstResponseTimeUnit']));
  }
  final dueRaw = _date(tr['firstResponseDue']);
  if (dueRaw == null) {
    // No due time yet: the policy's target for the priority, from creation.
    if (policy == null) return null;
    final p = (ticket['priority'] ?? 'medium').toString().trim().toLowerCase();
    final key = const {'low', 'high', 'critical'}.contains(p) ? p : 'medium';
    final v = num.tryParse('${policy['${key}FirstResponseTime'] ?? ''}');
    final unit = (policy['${key}FirstResponseTimeUnit'] ?? 'minutes').toString();
    final created = _date(ticket['createdDate'] ?? ticket['createdAt']);
    if (v == null || created == null) return null;
    final left = created.add(_unitDuration(v, unit)).difference(now);
    return (status: left > Duration.zero ? 'pending' : 'missed', remaining: left.isNegative ? Duration.zero : left, target: '$v $unit');
  }
  final target = targetOf(tr['firstResponseTime'], tr['firstResponseTimeUnit']);
  if (tr['firstResponseMet'] == true || '${ticket['FirstresponTrigger']}' == 'true') {
    return (status: 'achieved', remaining: null, target: target);
  }
  final left = dueRaw.difference(now);
  final open = (status: left > Duration.zero ? 'pending' : 'missed', remaining: left.isNegative ? Duration.zero : left, target: target);
  final start = _date(tr['slaEffectiveStart'] ?? tr['timerStartedAt'] ?? ticket['createdDate'] ?? ticket['createdAt']);
  const notAResponse = {'Reopened', 'Pending', 'Awaiting Customer Response'};
  DateTime? logTime(Map<String, dynamic> l) => _date(l['timestamp'] ?? l['createdAt']);
  String newStatusOf(Map<String, dynamic> l) => l['details'] is Map ? '${(l['details'] as Map)['newStatus'] ?? ''}' : '';
  bool respondedAfter(DateTime after) => logs.any((l) {
        final at = logTime(l);
        return l['action'] == 'STATUS_CHANGED' &&
            at != null &&
            at.isAfter(after) &&
            (start == null || at.isAfter(start)) &&
            !at.isAfter(dueRaw) &&
            !notAResponse.contains(newStatusOf(l));
      });
  if (ticket['status'] == 'Reopened') {
    final reopen = logs.reversed.where((l) => l['action'] == 'STATUS_CHANGED' && newStatusOf(l) == 'Reopened').firstOrNull;
    final at = reopen == null ? null : logTime(reopen);
    if (at != null && respondedAfter(at)) return (status: 'achieved', remaining: null, target: target);
    return open;
  }
  if (start != null && respondedAfter(start)) return (status: 'achieved', remaining: null, target: target);
  return open;
}

/// Days, hours, minutes and seconds of a countdown, two digits each.
({String days, String hours, String mins, String secs}) slaClock(Duration left) {
  final d = left.isNegative ? Duration.zero : left;
  String two(int n) => n.toString().padLeft(2, '0');
  return (
    days: two(d.inDays),
    hours: two(d.inHours % 24),
    mins: two(d.inMinutes % 60),
    secs: two(d.inSeconds % 60),
  );
}

// ── Activity Logs ───────────────────────────────────────────────────────────

/// A date as the web's `toLocaleString()` shows it: `12/15/2026, 4:22:02 PM`.
String webDateTimeText(DateTime d) {
  final l = d.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  final h = l.hour % 12 == 0 ? 12 : l.hour % 12;
  return '${l.month}/${l.day}/${l.year}, $h:${two(l.minute)}:${two(l.second)} ${l.hour < 12 ? 'AM' : 'PM'}';
}

/// The web's title for a log's action; unknown actions show as they are
/// (e.g. FIRST_RESPONSE_BREACHED).
String activityLogTitle(String action) => const {
      'TICKET_CREATED': 'Ticket Created',
      'TICKET_UPDATED': 'Ticket Updated',
      'TICKET_VIEWED': 'Ticket Viewed',
      'STATUS_CHANGED': 'Status Changed',
      'PROPERTIES_UPDATED': 'Properties Updated',
      'NOTE_ADDED': 'Note Added',
      'REPLY_ADDED': 'Reply Added',
      'EMAIL_REPLY_SENT': 'Email Reply Sent',
      'TEMPLATE_SENT': 'Template Sent',
      'TEMPLATE_DELETED': 'Template Deleted',
      'SLA_BREACHED': 'SLA Breached',
    }[action] ??
    action;

/// The web's timeline colour name for an action.
String activityLogColor(String action) => switch (action) {
      'TICKET_CREATED' => 'green',
      'TICKET_UPDATED' || 'EMAIL_REPLY_SENT' => 'blue',
      'TICKET_VIEWED' => 'geekblue',
      'STATUS_CHANGED' => 'orange',
      'PROPERTIES_UPDATED' => 'purple',
      'NOTE_ADDED' => 'cyan',
      'REPLY_ADDED' => 'lime',
      'TEMPLATE_SENT' => 'volcano',
      'TEMPLATE_DELETED' || 'SLA_BREACHED' => 'red',
      _ => 'default',
    };

/// One collapsible part of a log ("View … Details"): a table (status and
/// property changes) or label/value lines.
typedef ActivityLogSection = ({String label, List<String>? tableHead, List<List<String>> rows});

String _logValue(dynamic v) => v == null ? 'N/A' : (v is Map || v is List ? _json(v) : '$v');

String _json(dynamic v) {
  try {
    return const JsonEncoder().convert(v);
  } catch (_) {
    return '$v';
  }
}

bool _looksLikeDate(dynamic v) => v is String && RegExp(r'^\d{4}-\d{2}-\d{2}T').hasMatch(v) && DateTime.tryParse(v) != null;

/// The "View … Details" sections the web shows under a log, in its order.
List<ActivityLogSection> activityLogSections(Map<String, dynamic> log) {
  final action = '${log['action'] ?? ''}';
  final d = log['details'] is Map ? (log['details'] as Map).cast<String, dynamic>() : null;
  if (d == null) return const [];
  final changeLog = d.containsKey('previousStatus') || d.containsKey('previousProperties');
  final isNote = action == 'NOTE_ADDED';
  final isTemplate = action == 'TEMPLATE_SENT' || action == 'TEMPLATE_DELETED';
  final isStatus = action == 'STATUS_CHANGED';
  final isReply = action == 'REPLY_ADDED' || action == 'EMAIL_REPLY_SENT';
  final out = <ActivityLogSection>[];
  if (isStatus) {
    out.add((
      label: 'View Status Change Details',
      tableHead: const ['Field', 'Previous Value', 'New Value', 'Reason'],
      rows: [
        ['Status', _logValue(d['previousStatus']), _logValue(d['newStatus']), '${d['reason'] ?? ''}'.isEmpty ? 'No reason provided' : '${d['reason']}'],
      ],
    ));
  }
  if (changeLog && d['previousProperties'] is Map) {
    final prev = d['previousProperties'] as Map;
    final next = d['newProperties'] is Map ? d['newProperties'] as Map : const {};
    out.add((
      label: 'View Property Change Details',
      tableHead: const ['Field', 'Previous Value', 'New Value'],
      rows: [
        for (final k in prev.keys)
          ['$k'.isEmpty ? '$k' : '$k'[0].toUpperCase() + '$k'.substring(1), _logValue(prev[k]), _logValue(next[k])],
      ],
    ));
  }
  String preview(dynamic c) {
    final s = '${c ?? ''}';
    return s.length > 100 ? '${s.substring(0, 100)}...' : s;
  }

  if (isNote) {
    out.add((
      label: 'View Note Details',
      tableHead: null,
      rows: [
        ['Note:', '${d['content'] ?? ''}'],
        if ('${d['noteContent'] ?? ''}'.isNotEmpty) ['Content Preview:', preview(d['noteContent'])],
        if (d['hasVideoNote'] == true) ['Includes Video Note:', 'Yes'],
      ],
    ));
  }
  if (isTemplate) {
    out.add((
      label: 'View Template Details',
      tableHead: null,
      rows: [
        ['Template Name:', '${d['templateName'] ?? ''}'],
        ['Mobile Number:', '${d['mobileNumber'] ?? ''}'],
        ['Status:', '${d['status'] ?? ''}'],
        if (action == 'TEMPLATE_DELETED') ['Action:', 'Template Deleted'],
      ],
    ));
  }
  if (isReply) {
    out.add((
      label: 'View Reply Details',
      tableHead: null,
      rows: [
        ['Type:', action == 'EMAIL_REPLY_SENT' ? 'Email Reply' : 'Internal Reply'],
        if ('${d['to'] ?? ''}'.isNotEmpty) ['To:', '${d['to']}'],
        if ('${d['subject'] ?? ''}'.isNotEmpty) ['Subject:', '${d['subject']}'],
        if ('${d['content'] ?? ''}'.isNotEmpty) ['Content Preview:', preview(d['content'])],
        if (d['hasVideoNote'] == true) ['Includes Video Note:', 'Yes'],
      ],
    ));
  }
  if (action == 'SLA_BREACHED') {
    final created = DateTime.tryParse('${d['createdAt'] ?? ''}');
    out.add((
      label: 'View SLA Breach Details',
      tableHead: null,
      rows: [
        ['\u26A0\uFE0F SLA Resolution Time Exceeded', ''],
        ['SLA Policy:', '${d['slaPolicy'] ?? ''}'],
        ['Target Resolution Time:', '${d['targetResolutionTime'] ?? ''}'],
        ['Priority:', '${d['priority'] ?? ''}'],
        ['Department:', '${d['department'] ?? ''}'],
        ['Total Paused Time:', '${d['totalPausedTime'] ?? ''}'],
        ['Created:', created == null ? 'Invalid Date' : webDateTimeText(created)],
      ],
    ));
  }
  if (!changeLog && !isNote && !isTemplate && !isStatus && !isReply) {
    out.add((
      label: 'View Details',
      tableHead: null,
      rows: [
        for (final e in d.entries)
          [
            '${e.key.isEmpty ? e.key : e.key[0].toUpperCase() + e.key.substring(1)}:',
            _looksLikeDate(e.value) ? webDateTimeText(DateTime.parse(e.value as String)) : _logValue(e.value),
          ],
      ],
    ));
  }
  return out;
}
