import 'package:flutter/foundation.dart';

import 'api_client.dart';
import 'api_config.dart';
import 'business_alert_recipients.dart';
import 'dto.dart';
import 'record_scope.dart';
import 'session.dart';

/// Support tickets — against apiv2.askeva.io/v1/ticketing/*
class TicketingRepository {
  final ApiClient client;
  final Session session;
  TicketingRepository(this.client, this.session);

  static void Function(String message, {bool isError})? onApiCall;

  void _notify(String method, String endpoint, {Object? body, Object? query, bool isError = false}) {
    final buffer = StringBuffer('API: $method $endpoint');
    if (query != null) buffer.write('\nQuery: $query');
    if (body != null) buffer.write('\nBody: $body');
    onApiCall?.call(buffer.toString(), isError: isError);
  }

  static List<Map<String, dynamic>> _list(dynamic res) {
    if (res is Map) {
      final d = res['data'] ?? res['tickets'] ?? res['rows'] ?? res['responses'] ?? res['feedback'] ?? res['feedbacks'];
      if (d is List) return d.whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
      if (d is Map && d['tickets'] is List) return (d['tickets'] as List).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
      if (d is Map && d['responses'] is List) return (d['responses'] as List).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
      if (d is Map && d['rows'] is List) return (d['rows'] as List).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
      if (d is Map && d['data'] is List) return (d['data'] as List).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
    }
    if (res is List) return res.whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
    return const [];
  }

  /// GET /v1/ticketing/?status=&priority=&search=&page=&limit=&department=&isSpam=&isStarred=
  Future<List<TicketDto>> fetchTickets({
    String? status,
    String? priority,
    String? search,
    int page = 1,
    int limit = 10000,
    String? department,
    bool? isSpam,
    bool? isStarred,
    bool scoped = true,
  }) async {
    final query = {
      'page': page,
      'limit': limit,
      if (status != null && status.isNotEmpty) 'status': status,
      if (priority != null && priority.isNotEmpty) 'priority': priority,
      if (search != null && search.isNotEmpty) 'search': search,
      if (department != null && department.isNotEmpty) 'department': department,
      if (isSpam != null) 'isSpam': isSpam,
      if (isStarred != null) 'isStarred': isStarred,
    };
    try {
      final res = await client.get('/ticketing/', query: query);
      _notify('GET', '/v1/ticketing/', query: query);
      // Agent logins see only tickets assigned to them (see RecordScope).
      final scope = scoped ? RecordScope.of(session) : null;
      return _list(res).where((t) => scope == null || scope.ownsTicket(t)).map(TicketDto.fromJson).toList();
    } catch (e) {
      _notify('GET', '/v1/ticketing/', query: query, isError: true);
      rethrow;
    }
  }

  /// GET /v1/ticketing/tickets/{id}
  Future<Map<String, dynamic>> fetchTicket(String id) async {
    try {
      final res = await client.get('/ticketing/tickets/$id');
      _notify('GET', '/v1/ticketing/tickets/$id');
      if (res is Map && res['data'] is Map) return (res['data'] as Map).cast<String, dynamic>();
      if (res is Map) return res.cast<String, dynamic>();
    } catch (_) {
      try {
        final list = await fetchTickets();
        final match = list.firstWhere(
          (t) => t.id == id || t.dbId == id,
          orElse: () => TicketDto(dbId: id, id: id, customer: '', mobile: '', agent: '', department: '', subject: '', priority: 'Low', status: 'Pending'),
        );
        return match.toJson();
      } catch (_) {}
      _notify('GET', '/v1/ticketing/tickets/$id', isError: true);
    }
    return <String, dynamic>{};
  }

  /// GET /v1/ticketing/dashboard
  Future<Map<String, dynamic>> fetchDashboard() async {
    try {
      final res = await client.get('/ticketing/dashboard');
      _notify('GET', '/v1/ticketing/dashboard');
      if (res is Map && res['data'] is Map) return (res['data'] as Map).cast<String, dynamic>();
      return (res is Map) ? res.cast<String, dynamic>() : <String, dynamic>{};
    } catch (e) {
      _notify('GET', '/v1/ticketing/dashboard', isError: true);
      rethrow;
    }
  }

  /// The Ticketing Dashboard's data, as the web loads it: the raw tickets
  /// and the server's per-agent totals from GET /ticketing/dashboard. If that
  /// fails or has no ticket list, the raw ticket list is used instead.
  /// Agent logins see only their own tickets (see RecordScope).
  Future<({List<Map<String, dynamic>> tickets, List<Map<String, dynamic>> agentPerformance})> fetchDashboardData() async {
    final scope = RecordScope.of(session);
    List<Map<String, dynamic>> maps(Object? v) =>
        v is List ? [for (final e in v) if (e is Map) e.cast<String, dynamic>()] : <Map<String, dynamic>>[];
    List<Map<String, dynamic>>? tickets;
    var perf = <Map<String, dynamic>>[];
    try {
      final data = await fetchDashboard();
      if (data['tickets'] is List) tickets = maps(data['tickets']);
      // Per-agent totals are for everyone, so an agent login works them out
      // from its own tickets instead.
      if (scope == null) perf = maps(data['agentPerformance']);
    } catch (_) {}
    if (tickets == null) {
      final res = await client.get('/ticketing/', query: {'page': 1, 'limit': 10000});
      tickets = _list(res);
    }
    return (tickets: tickets.where((t) => scope == null || scope.ownsTicket(t)).toList(), agentPerformance: perf);
  }

  /// GET /v1/ticketing/stats
  Future<Map<String, dynamic>> fetchStats() async {
    try {
      final res = await client.get('/ticketing/stats');
      _notify('GET', '/v1/ticketing/stats');
      if (res is Map && res['data'] is Map) return (res['data'] as Map).cast<String, dynamic>();
      return (res is Map) ? res.cast<String, dynamic>() : <String, dynamic>{};
    } catch (_) {
      _notify('GET', '/v1/ticketing/stats', isError: true);
      return {};
    }
  }

  /// GET /v1/ticketing/settings/sla-policies  → extract active department names
  Future<List<String>> fetchDepartments() async {
    try {
      final res = await client.get('/ticketing/settings/sla-policies');
      _notify('GET', '/v1/ticketing/settings/sla-policies');
      final list = _list(res);
      return list
          .where((m) => m['active'] == true && m['department'] != null)
          .map((m) => m['department'].toString())
          .toSet()
          .toList();
    } catch (_) {
      _notify('GET', '/v1/ticketing/settings/sla-policies', isError: true);
      return [];
    }
  }

  /// GET /v1/agents/agents?activeOnly=true&department=...
  Future<List<Map<String, dynamic>>> fetchAgents({String? department}) async {
    final query = <String, dynamic>{
      'activeOnly': true,
      if (department != null && department.isNotEmpty && department.toLowerCase() != 'all') ...{
        'department': department,
        'department_field': department,
      },
    };
    try {
      final res = await client.get('/agents/agents', query: query);
      _notify('GET', '/v1/agents/agents', query: query);
      List<Map<String, dynamic>> list = _list(res);
      if (list.isEmpty) {
        final res2 = await client.get('/agents', query: query);
        list = _list(res2);
      }
      if (list.isNotEmpty) {
        if (department != null && department.isNotEmpty && department.toLowerCase() != 'all') {
          final targetDept = department.trim().toLowerCase();
          final filtered = list.where((a) {
            final deptRaw = a['department'] ?? a['departments'] ?? a['department_field'] ?? a['dept'] ?? '';
            if (deptRaw is List) {
              return deptRaw.any((d) => d.toString().trim().toLowerCase() == targetDept || d.toString().trim().toLowerCase().contains(targetDept));
            }
            final deptStr = deptRaw.toString().trim().toLowerCase();
            return deptStr.isEmpty || deptStr == targetDept || deptStr.contains(targetDept);
          }).toList();
          if (filtered.isNotEmpty) return filtered;
        }
        return list;
      }
    } catch (_) {
      _notify('GET', '/v1/agents/agents', query: query, isError: true);
    }
    return [
      {'_id': 'agent_1', 'id': 'agent_1', 'username': 'Eshan', 'name': 'Eshan', 'role': 'Admin', 'status': 'Active'},
      {'_id': 'agent_2', 'id': 'agent_2', 'username': 'Madhan Tester', 'name': 'Madhan Tester', 'role': 'Agent', 'status': 'Active'},
      {'_id': 'agent_3', 'id': 'agent_3', 'username': 'Support Team', 'name': 'Support Team', 'role': 'Support', 'status': 'Active'},
    ];
  }

  /// GET /v1/ticketing/settings/configuration  → custom fields
  Future<Map<String, dynamic>> fetchConfiguration() async {
    try {
      final res = await client.get('/ticketing/settings/configuration');
      _notify('GET', '/v1/ticketing/settings/configuration');
      if (res is Map && res['data'] is Map) return (res['data'] as Map).cast<String, dynamic>();
      return (res is Map) ? res.cast<String, dynamic>() : <String, dynamic>{};
    } catch (_) {
      _notify('GET', '/v1/ticketing/settings/configuration', isError: true);
      return {};
    }
  }

  /// GET /v1/whatsapp-flows/ticket-feedback/responses  → customer feedback
  Future<List<Map<String, dynamic>>> fetchFeedback({int page = 1, int limit = 50}) async {
    try {
      final res = await client.get('/whatsapp-flows/ticket-feedback/responses', query: {'page': page, 'limit': limit});
      _notify('GET', '/v1/whatsapp-flows/ticket-feedback/responses', query: {'page': page, 'limit': limit});
      return _list(res);
    } catch (_) {
      _notify('GET', '/v1/whatsapp-flows/ticket-feedback/responses', query: {'page': page, 'limit': limit}, isError: true);
      return [];
    }
  }

  /// GET /v1/ticketing/customers/suggestions
  Future<List<Map<String, dynamic>>> fetchCustomerSuggestions({
    required String type,
    required String value,
    String? department,
  }) async {
    try {
      final res = await client.get('/ticketing/customers/suggestions', query: {
        'type': type,
        'value': value,
        if (department != null && department.isNotEmpty) 'department': department,
      });
      if (kDebugMode) debugPrint('SUGGESTIONS RESPONSE FOR type=$type, value=$value, dept=$department: $res');
      _notify('GET', '/v1/ticketing/customers/suggestions', query: {
        'type': type,
        'value': value,
        if (department != null && department.isNotEmpty) 'department': department,
      });
      return _list(res);
    } catch (_) {
      _notify('GET', '/v1/ticketing/customers/suggestions', query: {
        'type': type,
        'value': value,
        if (department != null && department.isNotEmpty) 'department': department,
      }, isError: true);
      return [];
    }
  }

  /// POST /v1/filehandler/upload/chatbot
  Future<String> uploadDocument(List<int> bytes, String filename) async {
    try {
      final res = await client.uploadFile('/filehandler/upload/chatbot', field: 'file', bytes: bytes, filename: filename);
      if (res is Map) {
        final url = res['fileUrl'] ?? (res['data'] is Map ? res['data']['url'] : null);
        if (url != null) return url.toString();
      }
      throw Exception('URL not found in response');
    } catch (_) {
      rethrow;
    }
  }

  /// POST /v1/ticketing/tickets — body: { ticketData: {...}, leadUpdate: {} }
  ///
  /// The backend sends the ticket's User and Business (agent) alerts itself on
  /// create, exactly as for the web — it reaches the agent through
  /// `agentNumber`, which the web's create form adds from the assigned agent.
  Future<void> createTicket(Map<String, dynamic> ticketData) async {
    final rawMobile = (ticketData['mobileNumber'] ?? ticketData['mobile'] ?? ticketData['phone'] ?? '').toString();
    if (rawMobile.isNotEmpty) {
      final sanitized = formatCleanMobileNumber(rawMobile);
      ticketData['mobileNumber'] = sanitized;
      ticketData['mobile'] = sanitized;
    }

    // Same agent fields + defaults the web's create form sends.
    final assigned = (ticketData['assignedTo'] ?? '').toString();
    if (_isBlank(ticketData['agentNumber']) && assigned.isNotEmpty) {
      final agent = await findAgent(client, assigned);
      if (agent != null) {
        final number = agentMobileOf(agent);
        ticketData['agentNumber'] = number.isNotEmpty ? number : null;
        ticketData['agentEmail'] = agent['email'];
      }
    }
    ticketData['assignedTo'] = assigned.isNotEmpty ? assigned : 'Unassigned';
    ticketData.putIfAbsent('source', () => 'Manual');
    ticketData.putIfAbsent('type', () => 'General');
    ticketData.putIfAbsent('category', () => 'General');
    ticketData.putIfAbsent('impact', () => 'Medium');
    ticketData.putIfAbsent('urgency', () => 'Medium');

    final body = {
      'ticketData': ticketData,
      'leadUpdate': {}, // Do NOT create or save a duplicate lead entry when ticket is created
    };
    try {
      await client.post('/ticketing/tickets', body: body);
      _notify('POST', '/v1/ticketing/tickets', body: body);
    } catch (e) {
      _notify('POST', '/v1/ticketing/tickets', body: body, isError: true);
      rethrow;
    }
  }

  /// PATCH /v1/ticketing/tickets/{id}/switch-agent — body: {department, assignedTo, reason}
  ///
  /// The dedicated endpoint the web app uses to reassign a ticket's agent.
  /// The generic `updateTicket` PUT does NOT go through this path server-side
  /// and was observed turning a plain-string `assignedTo` into a 1-element
  /// array, so any agent reassignment must go through this method instead.
  Future<void> switchTicketAgent(String id, {String? department, required String assignedTo, String reason = 'Agent switched', String? mongoId}) async {
    final targetId = (mongoId != null && mongoId.isNotEmpty) ? mongoId : id;
    final ids = [targetId, if (targetId != id) id];
    final body = {
      if (department != null) 'department': department,
      'assignedTo': assignedTo,
      'reason': reason,
    };
    for (final tid in ids) {
      if (tid.isEmpty) continue;
      try {
        await client.patch('/ticketing/tickets/$tid/switch-agent', body: body);
        _notify('PATCH', '/v1/ticketing/tickets/$tid/switch-agent', body: body);
        return;
      } catch (_) {}
    }
    _notify('PATCH', '/v1/ticketing/tickets/$targetId/switch-agent', body: body, isError: true);
  }

  /// PATCH / PUT / POST /v1/ticketing/tickets/{id}/status
  Future<void> updateTicketStatus(String id, String status, {String description = '', String reason = 'Status updated', String? mongoId}) async {
    final normStatus = status.trim();
    final String wStatus;
    final l = normStatus.toLowerCase();
    if (l.contains('assign')) {
      wStatus = 'assigned';
    } else if (l.contains('progress')) {
      wStatus = 'inprogress';
    } else if (l.contains('awaiting')) {
      wStatus = 'awaiting';
    } else if (l.contains('complete') || l.contains('resolve')) {
      wStatus = 'completed';
    } else if (l.contains('reopen')) {
      wStatus = 'reopened';
    } else {
      wStatus = 'pending';
    }

    final body = {
      'status': normStatus,
      'wstatus': wStatus,
      'ticketStatus': normStatus,
      'workStatus': wStatus,
      'status_field': normStatus,
      'description': description,
      'reason': reason,
      'action': 'status_change',
    };
    final targetId = (mongoId != null && mongoId.isNotEmpty) ? mongoId : id;
    final ids = [targetId, if (targetId != id) id];

    for (final tid in ids) {
      if (tid.isEmpty) continue;
      final endpoints = [
        ('/ticketing/tickets/$tid/status', 'PATCH'),
        ('/ticketing/tickets/$tid/status', 'PUT'),
        ('/ticketing/tickets/$tid/status', 'POST'),
        ('/ticketing/tickets/$tid', 'PATCH'),
        ('/ticketing/tickets/$tid', 'PUT'),
      ];
      for (final (ep, method) in endpoints) {
        try {
          if (method == 'PATCH') {
            await client.patch(ep, body: body);
          } else if (method == 'PUT') {
            await client.put(ep, body: body);
          } else {
            await client.post(ep, body: body);
          }
          // Status alerts are sent by the backend, as for the web.
          _notify(method, '/v1$ep', body: body);
          return;
        } catch (_) {}
      }
    }
    _notify('PATCH', '/v1/ticketing/tickets/$targetId/status', body: body, isError: true);
  }

  /// PATCH / PUT /v1/ticketing/tickets/{id}/priority
  Future<void> updateTicketPriority(String id, String priority, {String reason = '', String? mongoId}) async {
    final body = {
      'priority': priority,
      'reason': reason,
    };
    final targetId = (mongoId != null && mongoId.isNotEmpty) ? mongoId : id;
    final ids = [targetId, if (targetId != id) id];

    for (final tid in ids) {
      final endpoints = [
        ('/ticketing/tickets/$tid/priority', 'PATCH'),
        ('/ticketing/tickets/$tid/priority', 'PUT'),
        ('/ticketing/tickets/$tid', 'PATCH'),
        ('/ticketing/tickets/$tid', 'PUT'),
      ];
      for (final (ep, method) in endpoints) {
        try {
          if (method == 'PATCH') {
            await client.patch(ep, body: body);
          } else {
            await client.put(ep, body: body);
          }
          _notify(method, '/v1$ep', body: body);
          return;
        } catch (_) {}
      }
    }
    _notify('PATCH', '/v1/ticketing/tickets/$targetId/priority', body: body, isError: true);
  }

  /// PATCH /v1/ticketing/tickets/bulk-update — body: {ticketIds, updates}
  /// (confirmed via web bundle: `url:"/tickets/bulk-update",method:"PATCH",
  /// body:{ticketIds:t,updates:n}`). Agent reassignment is routed through
  /// [switchTicketAgent] per-ticket instead of inside `updates`, since the
  /// generic update path is what was observed corrupting `assignedTo` into
  /// an array server-side.
  Future<void> bulkUpdateTickets({
    required List<TicketDto> tickets,
    String? status,
    String? priority,
    String? department,
    String? assignedTo,
    String? description,
  }) async {
    final ids = tickets.map((t) => t.dbId.isNotEmpty ? t.dbId : t.id).toList();
    final updates = <String, dynamic>{
      if (status != null && status.isNotEmpty) 'status': status,
      if (priority != null && priority.isNotEmpty) 'priority': priority,
      if (department != null && department.isNotEmpty) 'department': department,
      if (description != null && description.isNotEmpty) 'description': description,
    };

    bool bulkSuccess = false;
    if (updates.isNotEmpty) {
      final body = {'ticketIds': ids, 'updates': updates};
      try {
        await client.patch('/ticketing/tickets/bulk-update', body: body);
        _notify('PATCH', '/v1/ticketing/tickets/bulk-update', body: body);
        bulkSuccess = true;
      } catch (_) {}
    }

    final futures = <Future>[];
    if (!bulkSuccess && updates.isNotEmpty) {
      for (final ticket in tickets) {
        final tid = ticket.dbId.isNotEmpty ? ticket.dbId : ticket.id;
        futures.add(updateTicket(tid, Map<String, dynamic>.from(updates)));
        if (status != null && status.isNotEmpty) {
          futures.add(updateTicketStatus(tid, status, description: description ?? ''));
        }
        if (priority != null && priority.isNotEmpty) {
          futures.add(updateTicketPriority(tid, priority));
        }
        if (description != null && description.isNotEmpty) {
          futures.add(addTicketNote(tid, description));
        }
      }
    }
    if (assignedTo != null && assignedTo.isNotEmpty) {
      for (final ticket in tickets) {
        final tid = ticket.dbId.isNotEmpty ? ticket.dbId : ticket.id;
        futures.add(switchTicketAgent(tid, assignedTo: assignedTo, reason: 'Agent switched via bulk update'));
      }
    }
    await Future.wait(futures);
  }

  /// PATCH / PUT /v1/ticketing/tickets/{id}  (star / spam / agent / priority)
  Future<void> updateTicket(String id, Map<String, dynamic> body, {String? mongoId}) async {
    final targetId = (mongoId != null && mongoId.isNotEmpty) ? mongoId : id;
    final ids = [targetId, if (targetId != id) id];

    for (final tid in ids) {
      final endpoints = [
        ('/ticketing/tickets/$tid', 'PATCH'),
        ('/ticketing/tickets/$tid', 'PUT'),
      ];
      for (final (ep, method) in endpoints) {
        try {
          if (method == 'PATCH') {
            await client.patch(ep, body: body);
          } else {
            await client.put(ep, body: body);
          }
          _notify(method, '/v1$ep', body: body);
          return;
        } catch (_) {}
      }
    }
    _notify('PATCH', '/v1/ticketing/tickets/$targetId', body: body, isError: true);
  }

  /// POST /v1/ticketing/tickets/{id}/notes or /v1/ticketing/notes
  Future<void> addTicketNote(String id, String content, {String? mongoId}) async {
    final body = {
      'content': content,
      'note': content,
      'text': content,
      'description': content,
      'ticketId': mongoId ?? id,
    };
    final targetId = (mongoId != null && mongoId.isNotEmpty) ? mongoId : id;
    final ids = [targetId, if (targetId != id) id];

    for (final tid in ids) {
      final endpoints = [
        '/ticketing/tickets/$tid/notes',
        '/ticketing/tickets/$tid/personal-notes',
        '/ticketing/notes',
      ];
      for (final ep in endpoints) {
        try {
          await client.post(ep, body: body);
          _notify('POST', '/v1$ep', body: body);
          return;
        } catch (_) {}
      }
    }
    _notify('POST', '/v1/ticketing/tickets/$targetId/notes', body: body, isError: true);
  }

  /// POST /v1/filehandler/upload/chat — the upload the web's Ticket Notes use;
  /// returns the file's URL.
  Future<String> uploadNoteFile(List<int> bytes, String filename) async {
    final res = await client.uploadFile('/filehandler/upload/chat', field: 'file', bytes: bytes, filename: filename);
    if (res is Map) {
      final url = res['fileUrl'] ?? res['url'] ?? (res['data'] is Map ? (res['data']['url'] ?? res['data']['fileUrl']) : null);
      if (url != null && url.toString().isNotEmpty) return url.toString();
    }
    throw Exception('Upload failed');
  }

  /// POST /v1/ticketing/tickets/{_id}/notes with a web note body:
  /// `{type:"text", content}`, `{type, mediaData:[{name,type,size,url}]}` or,
  /// for audio, `{type:"audio", audioData:url, audioSource, mediaData?}`.
  Future<void> addTicketMediaNote(String mongoId, Map<String, dynamic> note) async {
    try {
      await client.post('/ticketing/tickets/$mongoId/notes', body: note);
      _notify('POST', '/v1/ticketing/tickets/$mongoId/notes', body: note);
    } catch (e) {
      _notify('POST', '/v1/ticketing/tickets/$mongoId/notes', body: note, isError: true);
      rethrow;
    }
  }

  /// GET /v1/ticketing/tickets/{id}/notes
  Future<List<Map<String, dynamic>>> fetchTicketNotes(String id, {String? mongoId}) async {
    final targetId = (mongoId != null && mongoId.isNotEmpty) ? mongoId : id;
    final ids = [targetId, if (targetId != id) id];

    for (final tid in ids) {
      final endpoints = [
        '/ticketing/tickets/$tid/notes',
        '/ticketing/tickets/$tid/personal-notes',
        '/ticketing/notes?ticketId=$tid',
      ];
      for (final ep in endpoints) {
        try {
          final res = await client.get(ep);
          if (res is Map && res['data'] is List) {
            return (res['data'] as List).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
          } else if (res is List) {
            return res.whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
          }
        } catch (_) {}
      }
    }
    return [];
  }

  /// GET /v1/ticketing/settings/quick-replies
  Future<List<Map<String, dynamic>>> fetchQuickReplies() async {
    final endpoints = [
      '/ticketing/settings/quick-replies',
      '/ticketing/quick-replies',
      '/ticketing/settings/canned-responses',
    ];
    for (final ep in endpoints) {
      try {
        final res = await client.get(ep);
        if (res is Map && res['data'] is List) {
          return (res['data'] as List).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
        } else if (res is List) {
          return res.whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
        }
      } catch (_) {}
    }
    return [];
  }

  /// GET /v1/ticketing/settings/video-notes
  Future<List<Map<String, dynamic>>> fetchVideoNotes() async {
    final endpoints = [
      '/ticketing/settings/video-notes',
      '/ticketing/video-notes',
    ];
    for (final ep in endpoints) {
      try {
        final res = await client.get(ep);
        if (res is Map && res['data'] is List) {
          return (res['data'] as List).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
        } else if (res is List) {
          return res.whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
        }
      } catch (_) {}
    }
    return [];
  }

  /// POST /v1/ticketing/tickets/{id}/replies
  ///
  /// As on the web the body is `{reply, videoNote}`: the whole video note
  /// picked from Video Notes (or null).
  Future<void> sendTicketReply(String id, String reply, {String? videoUrl, Map<String, dynamic>? videoNote, String? mongoId}) async {
    final url = videoUrl ?? videoNote?['videoUrl']?.toString();
    final body = {
      'reply': reply,
      'content': reply,
      'message': reply,
      'text': reply,
      'videoNote': videoNote,
      if (url != null && url.isNotEmpty) 'videoUrl': url,
    };
    final targetId = (mongoId != null && mongoId.isNotEmpty) ? mongoId : id;
    final ids = [targetId, if (targetId != id) id];

    for (final tid in ids) {
      final endpoints = [
        '/ticketing/tickets/$tid/replies',
        '/ticketing/tickets/$tid/reply',
        '/ticketing/tickets/$tid/comments',
      ];
      for (final ep in endpoints) {
        try {
          await client.post(ep, body: body);
          _notify('POST', '/v1$ep', body: body);
          return;
        } catch (_) {}
      }
    }
    _notify('POST', '/v1/ticketing/tickets/$targetId/replies', body: body, isError: true);
  }

  /// GET /v1/ticketing/tickets/{id}/replies
  Future<List<Map<String, dynamic>>> fetchTicketReplies(String id, {String? mongoId}) async {
    final targetId = (mongoId != null && mongoId.isNotEmpty) ? mongoId : id;
    final ids = [targetId, if (targetId != id) id];

    for (final tid in ids) {
      final endpoints = [
        '/ticketing/tickets/$tid/replies',
        '/ticketing/tickets/$tid/reply',
        '/ticketing/tickets/$tid/comments',
        '/ticketing/tickets/$tid/messages',
      ];
      for (final ep in endpoints) {
        try {
          final res = await client.get(ep);
          if (res is Map && res['data'] is List) {
            return (res['data'] as List).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
          } else if (res is List) {
            return res.whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
          }
        } catch (_) {}
      }
    }
    return [];
  }

  /// POST /v1/contacts/block or /v1/customers/block or /v1/lead-configuration/block-customer
  Future<void> blockCustomer(String mobile) async {
    if (mobile.isEmpty) return;
    final sanitized = formatCleanMobileNumber(mobile);
    final body = {
      'mobile': sanitized,
      'mobileNumber': sanitized,
      'customerMobile': sanitized,
      'reason': 'Blocked via Ticketing Spam Action',
    };
    final endpoints = [
      '/contacts/block',
      '/customers/block',
      '/lead-configuration/block-customer',
      '/ticketing/block-customer',
    ];
    for (final ep in endpoints) {
      try {
        await client.post(ep, body: body);
        _notify('POST', '/v1$ep', body: body);
        return;
      } catch (_) {}
    }
    _notify('POST', '/v1/contacts/block', body: body, isError: true);
  }

  /// GET /v1/ticketing/tickets/{id}/activity-logs  or  /audit-logs  or  /logs
  Future<List<Map<String, dynamic>>> fetchTicketAuditLogs(String id, {String? mongoId}) async {
    // The web reads GET /ticketing/tickets/{_id}/logs; try that first.
    final ids = [if (mongoId != null && mongoId.isNotEmpty && mongoId != id) mongoId, id];
    for (final targetId in ids) {
      final endpoints = [
        '/ticketing/tickets/$targetId/logs',
        '/ticketing/tickets/$targetId/activity-logs',
        '/ticketing/tickets/$targetId/audit-logs',
        '/ticketing/tickets/$targetId/activities',
      ];
      for (final ep in endpoints) {
        try {
          final res = await client.get(ep);
          _notify('GET', '/v1$ep');
          final list = (res is Map && res['data'] is List)
              ? res['data'] as List
              : ((res is Map && res['logs'] is List) ? res['logs'] as List : (res is List ? res : const []));
          final parsed = list.whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
          if (parsed.isNotEmpty) return parsed;
        } catch (_) {}
      }
    }
    _notify('GET', '/v1/ticketing/tickets/$id/activity-logs', isError: true);
    return [];
  }

  /// GET /v1/ticketing/tickets/{id}/history  or  /history/{mobile}  or  /tickets?search={mobile}
  Future<List<TicketDto>> fetchCustomerTicketHistory(String ticketId, {String? mobile, String? mongoId}) async {
    final cleanMobile = mobile != null ? formatCleanMobileNumber(mobile) : '';
    final ids = [ticketId, if (mongoId != null && mongoId.isNotEmpty && mongoId != ticketId) mongoId];
    final endpoints = [
      for (final tid in ids) '/ticketing/tickets/$tid/history',
      if (cleanMobile.isNotEmpty) '/ticketing/tickets/history/$cleanMobile',
      if (cleanMobile.isNotEmpty) '/ticketing/tickets?search=$cleanMobile',
      if (cleanMobile.isNotEmpty) '/ticketing/tickets?mobile=$cleanMobile',
    ];

    for (final ep in endpoints) {
      try {
        final res = await client.get(ep);
        _notify('GET', '/v1$ep');
        final list = _list(res);
        if (list.isNotEmpty) {
          return list.map(TicketDto.fromJson).toList();
        }
      } catch (_) {}
    }
    _notify('GET', '/v1/ticketing/tickets/$ticketId/history', isError: true);
    return [];
  }

  /// GET /v1/ticketing/tickets/{id}/sent-templates
  Future<List<Map<String, dynamic>>> fetchSentTemplatesHistory(String ticketId, {String? mongoId}) async {
    final ids = [ticketId, if (mongoId != null && mongoId.isNotEmpty && mongoId != ticketId) mongoId];
    for (final tid in ids) {
      try {
        final res = await client.get('/ticketing/tickets/$tid/sent-templates');
        _notify('GET', '/v1/ticketing/tickets/$tid/sent-templates');
        final list = (res is Map && res['data'] is List) ? res['data'] as List : (res is List ? res : const []);
        if (list.isNotEmpty) return list.whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
      } catch (_) {
        try {
          final res = await client.get('/ticketing/tickets/$tid/templates-history');
          _notify('GET', '/v1/ticketing/tickets/$tid/templates-history');
          final list = (res is Map && res['data'] is List) ? res['data'] as List : (res is List ? res : const []);
          if (list.isNotEmpty) return list.whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
        } catch (_) {}
      }
    }
    _notify('GET', '/v1/ticketing/tickets/$ticketId/sent-templates', isError: true);
    return [];
  }

  /// POST /v1/ticketing/tickets/{id}/send-template
  Future<Map<String, dynamic>> sendTicketTemplate(String ticketId, Map<String, dynamic> data) async {
    final templateName = (data['templateName'] ?? 'test_with_three_actions').toString();
    final templateId = (data['templateId'] ?? data['templateName'] ?? 'test_with_three_actions').toString();
    final mobile = formatCleanMobileNumber((data['mobileNumber'] ?? data['mobile'] ?? '').toString());

    final body = {
      'templateId': templateId,
      'templateName': templateName,
      'mobileNumber': mobile,
      'ticketStatus': data['ticketStatus'] ?? 'Pending',
      'description': data['description'] ?? '',
      'recipientData': {
        'name': data['customerName'] ?? 'Customer',
        'countryCode': '91',
        'mobile': mobile,
        'ticketId': ticketId,
      },
      ...data,
    };

    try {
      final res = await client.post('/lead-configuration/send-template', body: body);
      _notify('POST', '/v1/lead-configuration/send-template', body: body);
      return (res is Map) ? res.cast<String, dynamic>() : <String, dynamic>{};
    } catch (_) {
      try {
        final res = await client.post('/ticketing/tickets/$ticketId/send-template', body: body);
        _notify('POST', '/v1/ticketing/tickets/$ticketId/send-template', body: body);
        return (res is Map) ? res.cast<String, dynamic>() : <String, dynamic>{};
      } catch (e) {
        _notify('POST', '/v1/lead-configuration/send-template', body: body, isError: true);
        rethrow;
      }
    }
  }

  /// DELETE /v1/ticketing/tickets/{id}/sent-templates/{templateId}
  Future<void> deleteSentTemplate(String ticketId, String templateId) async {
    try {
      await client.delete('/ticketing/tickets/$ticketId/sent-templates/$templateId');
      _notify('DELETE', '/v1/ticketing/tickets/$ticketId/sent-templates/$templateId');
    } catch (e) {
      _notify('DELETE', '/v1/ticketing/tickets/$ticketId/sent-templates/$templateId', isError: true);
    }
  }

  // ── SLA Policies ──────────────────────────────────────────────────────────

  /// GET /v1/ticketing/settings/sla-policies
  Future<List<Map<String, dynamic>>> fetchSlaPolicies() async {
    try {
      final res = await client.get('/ticketing/settings/sla-policies');
      _notify('GET', '/v1/ticketing/settings/sla-policies');
      return _list(res);
    } catch (e) {
      _notify('GET', '/v1/ticketing/settings/sla-policies', isError: true);
      rethrow;
    }
  }

  /// POST /v1/ticketing/settings/sla-policies
  Future<void> createSlaPolicy(Map<String, dynamic> policy) async {
    try {
      await client.post('/ticketing/settings/sla-policies', body: policy);
      _notify('POST', '/v1/ticketing/settings/sla-policies', body: policy);
    } catch (e) {
      _notify('POST', '/v1/ticketing/settings/sla-policies', body: policy, isError: true);
      rethrow;
    }
  }

  /// PUT /v1/ticketing/settings/sla-policies/{id}
  Future<void> updateSlaPolicy(String id, Map<String, dynamic> policy) async {
    try {
      await client.put('/ticketing/settings/sla-policies/$id', body: policy);
      _notify('PUT', '/v1/ticketing/settings/sla-policies/$id', body: policy);
    } catch (e) {
      _notify('PUT', '/v1/ticketing/settings/sla-policies/$id', body: policy, isError: true);
      rethrow;
    }
  }

  /// DELETE /v1/ticketing/settings/sla-policies/{id}
  Future<void> deleteSlaPolicy(String id) async {
    try {
      await client.delete('/ticketing/settings/sla-policies/$id');
      _notify('DELETE', '/v1/ticketing/settings/sla-policies/$id');
    } catch (e) {
      _notify('DELETE', '/v1/ticketing/settings/sla-policies/$id', isError: true);
      rethrow;
    }
  }

  /// PATCH /v1/ticketing/settings/sla-policies/{id}/toggle
  Future<void> toggleSlaPolicyStatus(String id) async {
    try {
      await client.patch('/ticketing/settings/sla-policies/$id/toggle');
      _notify('PATCH', '/v1/ticketing/settings/sla-policies/$id/toggle');
    } catch (e) {
      _notify('PATCH', '/v1/ticketing/settings/sla-policies/$id/toggle', isError: true);
      rethrow;
    }
  }

  // ── Quick Replies ─────────────────────────────────────────────────────────

  /// POST /v1/ticketing/settings/quick-replies
  Future<void> createQuickReply(Map<String, dynamic> data) async {
    try {
      await client.post('/ticketing/settings/quick-replies', body: data);
      _notify('POST', '/v1/ticketing/settings/quick-replies', body: data);
    } catch (e) {
      _notify('POST', '/v1/ticketing/settings/quick-replies', body: data, isError: true);
      rethrow;
    }
  }

  /// PUT /v1/ticketing/settings/quick-replies/{id}
  Future<void> updateQuickReply(String id, Map<String, dynamic> data) async {
    try {
      await client.put('/ticketing/settings/quick-replies/$id', body: data);
      _notify('PUT', '/v1/ticketing/settings/quick-replies/$id', body: data);
    } catch (e) {
      _notify('PUT', '/v1/ticketing/settings/quick-replies/$id', body: data, isError: true);
      rethrow;
    }
  }

  /// DELETE /v1/ticketing/settings/quick-replies/{id}
  Future<void> deleteQuickReply(String id) async {
    try {
      await client.delete('/ticketing/settings/quick-replies/$id');
      _notify('DELETE', '/v1/ticketing/settings/quick-replies/$id');
    } catch (e) {
      _notify('DELETE', '/v1/ticketing/settings/quick-replies/$id', isError: true);
      rethrow;
    }
  }

  // ── Video Notes ───────────────────────────────────────────────────────────

  /// POST /v1/ticketing/settings/video-notes
  Future<void> createVideoNote(Map<String, dynamic> data) async {
    try {
      await client.post('/ticketing/settings/video-notes', body: data);
      _notify('POST', '/v1/ticketing/settings/video-notes', body: data);
    } catch (e) {
      _notify('POST', '/v1/ticketing/settings/video-notes', body: data, isError: true);
      rethrow;
    }
  }

  /// PUT /v1/ticketing/settings/video-notes/{id}
  Future<void> updateVideoNote(String id, Map<String, dynamic> data) async {
    try {
      await client.put('/ticketing/settings/video-notes/$id', body: data);
      _notify('PUT', '/v1/ticketing/settings/video-notes/$id', body: data);
    } catch (e) {
      _notify('PUT', '/v1/ticketing/settings/video-notes/$id', body: data, isError: true);
      rethrow;
    }
  }

  /// DELETE /v1/ticketing/settings/video-notes/{id}
  Future<void> deleteVideoNote(String id) async {
    try {
      await client.delete('/ticketing/settings/video-notes/$id');
      _notify('DELETE', '/v1/ticketing/settings/video-notes/$id');
    } catch (e) {
      _notify('DELETE', '/v1/ticketing/settings/video-notes/$id', isError: true);
      rethrow;
    }
  }

  // ── Webhook Configuration ──────────────────────────────────────────────────

  /// GET /v1/ticketing/settings/webhook
  Future<Map<String, dynamic>> fetchWebhookSettings() async {
    try {
      final res = await client.get('/ticketing/settings/webhook');
      _notify('GET', '/v1/ticketing/settings/webhook');
      if (res is Map && res['data'] is Map) return (res['data'] as Map).cast<String, dynamic>();
      return (res is Map) ? res.cast<String, dynamic>() : <String, dynamic>{};
    } catch (e) {
      _notify('GET', '/v1/ticketing/settings/webhook', isError: true);
      rethrow;
    }
  }

  /// PUT /v1/ticketing/settings/webhook
  Future<void> updateWebhookSettings(Map<String, dynamic> data) async {
    try {
      await client.put('/ticketing/settings/webhook', body: data);
      _notify('PUT', '/v1/ticketing/settings/webhook', body: data);
    } catch (e) {
      _notify('PUT', '/v1/ticketing/settings/webhook', body: data, isError: true);
      rethrow;
    }
  }

  /// POST /v1/ticketing/settings/webhook/test
  Future<Map<String, dynamic>> testWebhook(Map<String, dynamic> data) async {
    try {
      final res = await client.post('/ticketing/settings/webhook/test', body: data);
      _notify('POST', '/v1/ticketing/settings/webhook/test', body: data);
      return (res is Map) ? res.cast<String, dynamic>() : <String, dynamic>{};
    } catch (e) {
      _notify('POST', '/v1/ticketing/settings/webhook/test', body: data, isError: true);
      rethrow;
    }
  }

  // ── Departments ────────────────────────────────────────────────────────────

  /// GET /v1/ticketing/settings/departments
  Future<List<Map<String, dynamic>>> fetchAllDepartments() async {
    try {
      final res = await client.get('/ticketing/settings/departments');
      _notify('GET', '/v1/ticketing/settings/departments');
      return _list(res);
    } catch (e) {
      _notify('GET', '/v1/ticketing/settings/departments', isError: true);
      rethrow;
    }
  }

  /// POST /v1/ticketing/settings/departments
  Future<void> createDepartment(Map<String, dynamic> data) async {
    try {
      await client.post('/ticketing/settings/departments', body: data);
      _notify('POST', '/v1/ticketing/settings/departments', body: data);
    } catch (e) {
      _notify('POST', '/v1/ticketing/settings/departments', body: data, isError: true);
      rethrow;
    }
  }

  /// PUT /v1/ticketing/settings/departments/{id}
  Future<void> updateDepartment(String id, Map<String, dynamic> data) async {
    try {
      await client.put('/ticketing/settings/departments/$id', body: data);
      _notify('PUT', '/v1/ticketing/settings/departments/$id', body: data);
    } catch (e) {
      _notify('PUT', '/v1/ticketing/settings/departments/$id', body: data, isError: true);
      rethrow;
    }
  }

  /// DELETE /v1/ticketing/settings/departments/{id}
  Future<void> deleteDepartment(String id) async {
    try {
      await client.delete('/ticketing/settings/departments/$id');
      _notify('DELETE', '/v1/ticketing/settings/departments/$id');
    } catch (e) {
      _notify('DELETE', '/v1/ticketing/settings/departments/$id', isError: true);
      rethrow;
    }
  }

  // ── Ticket Settings / Business Hours ───────────────────────────────────────

  /// GET /v1/ticketing/settings/configuration
  Future<Map<String, dynamic>> fetchTicketSettings() async {
    try {
      final res = await client.get('/ticketing/settings/configuration');
      _notify('GET', '/v1/ticketing/settings/configuration');
      if (res is Map && res['data'] is Map) return (res['data'] as Map).cast<String, dynamic>();
      return (res is Map) ? res.cast<String, dynamic>() : <String, dynamic>{};
    } catch (e) {
      _notify('GET', '/v1/ticketing/settings/configuration', isError: true);
      rethrow;
    }
  }

  /// PUT /v1/ticketing/settings/configuration
  Future<void> updateTicketSettings(Map<String, dynamic> data) async {
    try {
      await client.put('/ticketing/settings/configuration', body: data);
      _notify('PUT', '/v1/ticketing/settings/configuration', body: data);
    } catch (e) {
      _notify('PUT', '/v1/ticketing/settings/configuration', body: data, isError: true);
      rethrow;
    }
  }

  // ── Ticketing Fields Configuration ─────────────────────────────────────────

  Future<void> addCustomField(Map<String, dynamic> data) async {
    try {
      await client.post('/ticketing/settings/fields', body: data);
      _notify('POST', '/v1/ticketing/settings/fields', body: data);
    } catch (e) {
      _notify('POST', '/v1/ticketing/settings/fields', body: data, isError: true);
      rethrow;
    }
  }

  Future<void> updateField(String fieldKey, Map<String, dynamic> data) async {
    final body = {'updates': data};
    try {
      await client.put('/ticketing/settings/fields/$fieldKey', body: body);
      _notify('PUT', '/v1/ticketing/settings/fields/$fieldKey', body: body);
    } catch (e) {
      _notify('PUT', '/v1/ticketing/settings/fields/$fieldKey', body: body, isError: true);
      rethrow;
    }
  }

  Future<void> deleteField(String fieldKey) async {
    try {
      await client.delete('/ticketing/settings/fields/$fieldKey');
      _notify('DELETE', '/v1/ticketing/settings/fields/$fieldKey');
    } catch (e) {
      _notify('DELETE', '/v1/ticketing/settings/fields/$fieldKey', isError: true);
      rethrow;
    }
  }

  Future<void> updateFieldOrder(List<dynamic> fields) async {
    final body = {'fields': fields};
    try {
      await client.patch('/ticketing/settings/fields/order', body: body);
      _notify('PATCH', '/v1/ticketing/settings/fields/order', body: body);
    } catch (e) {
      _notify('PATCH', '/v1/ticketing/settings/fields/order', body: body, isError: true);
      rethrow;
    }
  }

  Future<void> updateAndPublishFlow(List<dynamic> fields) async {
    final body = {'fields': fields};
    try {
      await client.post('/ticketing/settings/flow/publish', body: body);
      _notify('POST', '/v1/ticketing/settings/flow/publish', body: body);
    } catch (e) {
      _notify('POST', '/v1/ticketing/settings/flow/publish', body: body, isError: true);
      rethrow;
    }
  }

  // ── Customer Response Fields Configuration ─────────────────────────────────

  Future<Map<String, dynamic>> fetchCustomerResponseConfiguration() async {
    try {
      final res = await client.get('/ticketing/settings/customer-response/configuration');
      _notify('GET', '/v1/ticketing/settings/customer-response/configuration');
      if (res is Map && res['data'] is Map) return (res['data'] as Map).cast<String, dynamic>();
      return (res is Map) ? res.cast<String, dynamic>() : <String, dynamic>{};
    } catch (e) {
      _notify('GET', '/v1/ticketing/settings/customer-response/configuration', isError: true);
      rethrow;
    }
  }

  Future<void> saveCustomerResponseConfiguration(Map<String, dynamic> data) async {
    try {
      await client.put('/ticketing/settings/customer-response/configuration', body: data);
      _notify('PUT', '/v1/ticketing/settings/customer-response/configuration', body: data);
    } catch (e) {
      _notify('PUT', '/v1/ticketing/settings/customer-response/configuration', body: data, isError: true);
      rethrow;
    }
  }

  Future<void> addCustomerResponseField(Map<String, dynamic> data) async {
    try {
      await client.post('/ticketing/settings/customer-response/fields', body: data);
      _notify('POST', '/v1/ticketing/settings/customer-response/fields', body: data);
    } catch (e) {
      _notify('POST', '/v1/ticketing/settings/customer-response/fields', body: data, isError: true);
      rethrow;
    }
  }

  Future<void> updateCustomerResponseField(String fieldKey, Map<String, dynamic> data) async {
    final body = {'updates': data};
    try {
      await client.put('/ticketing/settings/customer-response/fields/$fieldKey', body: body);
      _notify('PUT', '/v1/ticketing/settings/customer-response/fields/$fieldKey', body: body);
    } catch (e) {
      _notify('PUT', '/v1/ticketing/settings/customer-response/fields/$fieldKey', body: body, isError: true);
      rethrow;
    }
  }

  Future<void> deleteCustomerResponseField(String fieldKey) async {
    try {
      await client.delete('/ticketing/settings/customer-response/fields/$fieldKey');
      _notify('DELETE', '/v1/ticketing/settings/customer-response/fields/$fieldKey');
    } catch (e) {
      _notify('DELETE', '/v1/ticketing/settings/customer-response/fields/$fieldKey', isError: true);
      rethrow;
    }
  }

  Future<void> updateCustomerResponseFieldOrder(List<dynamic> fields) async {
    final body = {'fields': fields};
    try {
      await client.patch('/ticketing/settings/customer-response/fields/order', body: body);
      _notify('PATCH', '/v1/ticketing/settings/customer-response/fields/order', body: body);
    } catch (e) {
      _notify('PATCH', '/v1/ticketing/settings/customer-response/fields/order', body: body, isError: true);
      rethrow;
    }
  }

  Future<void> updateAndPublishCustomerResponseFlow(List<dynamic> fields) async {
    final body = {'fields': fields};
    try {
      await client.post('/ticketing/settings/customer-response/flow/publish', body: body);
      _notify('POST', '/v1/ticketing/settings/customer-response/flow/publish', body: body);
    } catch (e) {
      _notify('POST', '/v1/ticketing/settings/customer-response/flow/publish', body: body, isError: true);
      rethrow;
    }
  }

  // -- Notification / Reminder Configuration --------------------------------

  /// GET /v1/ticketing/settings/reminders/{eventType}
  Future<Map<String, dynamic>> fetchReminderConfiguration(String eventType) async {
    final candidatePaths = [
      '/ticketing/settings/reminders/${Uri.encodeComponent(eventType)}',
      '/ticketing/settings/reminders/${Uri.encodeComponent(eventType.toLowerCase())}',
      '/ticketing/settings/reminders/${Uri.encodeComponent(eventType.replaceAll(' ', ''))}',
      '${ApiConfig.baseUrl}/v1/ticketing/settings/reminders/${Uri.encodeComponent(eventType)}',
      '/users/ticketing/settings/reminders/${Uri.encodeComponent(eventType)}',
    ];

    for (final path in candidatePaths) {
      try {
        final res = await client.get(path);
        _notify('GET', path);
        if (res is Map) {
          if (res['data'] is Map) return (res['data'] as Map).cast<String, dynamic>();
          return res.cast<String, dynamic>();
        }
      } catch (_) {}
    }
    return <String, dynamic>{};
  }

  /// POST /v1/ticketing/settings/reminders
  Future<void> saveReminderConfiguration(Map<String, dynamic> data) async {
    final candidatePaths = [
      '/ticketing/settings/reminders',
      '${ApiConfig.baseUrl}/v1/ticketing/settings/reminders',
      '/users/ticketing/settings/reminders',
      '/templates/ticketing/settings/reminders',
    ];

    for (final path in candidatePaths) {
      try {
        await client.post(path, body: data);
        _notify('POST', path, body: data);
        return;
      } catch (_) {}
    }
  }

  /// DELETE /v1/ticketing/settings/reminders/{eventType}/{alertType}
  Future<void> resetReminderConfiguration(String eventType, String alertType) async {
    final candidatePaths = [
      '/ticketing/settings/reminders/${Uri.encodeComponent(eventType)}/$alertType',
      '/ticketing/settings/reminders/${Uri.encodeComponent(eventType.toLowerCase())}/$alertType',
      '${ApiConfig.baseUrl}/v1/ticketing/settings/reminders/${Uri.encodeComponent(eventType)}/$alertType',
    ];

    for (final path in candidatePaths) {
      try {
        await client.delete(path);
        _notify('DELETE', path);
        return;
      } catch (_) {}
    }
  }

  static bool _isBlank(dynamic v) {
    final s = (v ?? '').toString().trim();
    return s.isEmpty || s == 'null';
  }

  /// Picks one alert's settings out of GET /ticketing/settings/reminders/{event},
  /// whichever shape it comes back in (keyed by alert type, a single
  /// `{alertType, configData}` record, or a list of them), with nested
  /// `formData` / `configData` lifted so callers read flat keys.
  static Map<String, dynamic>? resolveAlertConfig(Map<String, dynamic> cfg, String alertType) {
    Map<String, dynamic>? flat(dynamic v) {
      if (v is! Map || v.isEmpty) return null;
      final m = v.cast<String, dynamic>();
      return {
        ...m,
        if (m['formData'] is Map) ...(m['formData'] as Map).cast<String, dynamic>(),
        if (m['configData'] is Map) ...(m['configData'] as Map).cast<String, dynamic>(),
      };
    }

    final keys = alertType == 'businessAlert'
        ? const ['businessAlert', 'business_alert', 'biz', 'business', 'reminderConfiguration']
        : const ['userAlert', 'user_alert', 'user'];
    for (final source in [cfg, cfg['data'], cfg['alerts']].whereType<Map>()) {
      for (final k in keys) {
        final m = flat(source[k]);
        if (m != null) return m;
      }
      if (source['alertType'] == alertType) return flat(source);
    }
    for (final list in [cfg['data'], cfg['alerts'], cfg['reminders']].whereType<List>()) {
      for (final e in list.whereType<Map>()) {
        if (e['alertType'] == alertType) return flat(e);
      }
    }
    return null;
  }
}
