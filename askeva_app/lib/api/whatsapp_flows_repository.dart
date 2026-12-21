import 'dart:convert';
import 'api_client.dart';
import 'session.dart';

class WabaStatusDto {
  final String wabaNumber;
  final String status;
  final String quality;
  final String tier;

  WabaStatusDto({
    required this.wabaNumber,
    required this.status,
    required this.quality,
    required this.tier,
  });

  factory WabaStatusDto.fromJson(Map<String, dynamic> json) {
    return WabaStatusDto(
      wabaNumber: (json['wabaNumber'] ?? json['waba_number'] ?? json['phoneNumber'] ?? '919751311186').toString(),
      status: (json['status'] ?? 'Live').toString(),
      quality: (json['quality'] ?? 'GREEN').toString(),
      tier: (json['tier'] ?? 'tier_3: MSG_100000 LIMIT').toString(),
    );
  }
}

class WhatsAppFlowDto {
  final String id;
  final int sNo;
  final String name;
  final String status; // 'PUBLISHED', 'DRAFT', 'DEPRECATED'
  final int responsesCount;
  final DateTime? createdAt;

  WhatsAppFlowDto({
    required this.id,
    required this.sNo,
    required this.name,
    required this.status,
    required this.responsesCount,
    this.createdAt,
  });

  factory WhatsAppFlowDto.fromJson(Map<String, dynamic> json, int index) {
    return WhatsAppFlowDto(
      id: (json['id'] ?? json['_id'] ?? 'flow_$index').toString(),
      sNo: (json['sNo'] ?? json['s_no'] ?? (index + 1)) is int ? (json['sNo'] ?? json['s_no'] ?? (index + 1)) : int.tryParse((json['sNo'] ?? json['s_no'] ?? '').toString()) ?? (index + 1),
      name: (json['name'] ?? json['flowName'] ?? json['flow_name'] ?? 'Unnamed Flow').toString(),
      status: (json['status'] ?? 'PUBLISHED').toString().toUpperCase(),
      responsesCount: (json['responsesCount'] ?? json['responses_count'] ?? json['responses'] ?? 0) is int
          ? (json['responsesCount'] ?? json['responses_count'] ?? json['responses'] ?? 0)
          : int.tryParse((json['responsesCount'] ?? json['responses_count'] ?? json['responses'] ?? '').toString()) ?? 0,
      createdAt: json['createdAt'] != null ? DateTime.tryParse(json['createdAt'].toString()) : null,
    );
  }
}

/// Parses the many timestamp shapes the backend may emit: ISO strings,
/// epoch seconds/milliseconds, Mongo extended JSON ({$date: ...}), and
/// 'DD/MM/YYYY hh:mm AM' style strings.
DateTime? _parseAnyDate(dynamic raw) => parseFlowDate(raw);

/// The same parser, for other screens that show a flow's response time.
DateTime? parseFlowDate(dynamic raw) {
  if (raw == null) return null;
  if (raw is DateTime) return raw;
  if (raw is Map) return parseFlowDate(raw[r'$date'] ?? raw['date'] ?? raw['value']);
  if (raw is num) {
    final n = raw.toInt();
    if (n <= 0) return null;
    return DateTime.fromMillisecondsSinceEpoch(n > 100000000000 ? n : n * 1000);
  }
  final s = raw.toString().trim();
  if (s.isEmpty) return null;
  final direct = DateTime.tryParse(s);
  if (direct != null) return direct;
  final asNum = int.tryParse(s);
  if (asNum != null && asNum > 0) {
    return DateTime.fromMillisecondsSinceEpoch(asNum > 100000000000 ? asNum : asNum * 1000);
  }
  // DD/MM/YYYY [hh:mm[:ss]] [AM/PM]  or  DD MMM YYYY, hh:mm AM
  final dmy = RegExp(r'^(\d{1,2})[/-](\d{1,2})[/-](\d{4})(?:[ ,]+(\d{1,2}):(\d{2})(?::(\d{2}))?\s*(AM|PM)?)?', caseSensitive: false).firstMatch(s);
  if (dmy != null) {
    int hour = int.tryParse(dmy.group(4) ?? '') ?? 0;
    final min = int.tryParse(dmy.group(5) ?? '') ?? 0;
    final sec = int.tryParse(dmy.group(6) ?? '') ?? 0;
    final amPm = dmy.group(7)?.toUpperCase();
    if (amPm == 'PM' && hour < 12) hour += 12;
    if (amPm == 'AM' && hour == 12) hour = 0;
    return DateTime(int.parse(dmy.group(3)!), int.parse(dmy.group(2)!), int.parse(dmy.group(1)!), hour, min, sec);
  }
  const months = {'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6, 'jul': 7, 'aug': 8, 'sep': 9, 'oct': 10, 'nov': 11, 'dec': 12};
  final dMonY = RegExp(r'^(\d{1,2})\s+([A-Za-z]{3})\w*\s+(\d{4})(?:[ ,]+(\d{1,2}):(\d{2})\s*(AM|PM)?)?', caseSensitive: false).firstMatch(s);
  if (dMonY != null) {
    final mon = months[dMonY.group(2)!.toLowerCase()];
    if (mon != null) {
      int hour = int.tryParse(dMonY.group(4) ?? '') ?? 0;
      final min = int.tryParse(dMonY.group(5) ?? '') ?? 0;
      final amPm = dMonY.group(6)?.toUpperCase();
      if (amPm == 'PM' && hour < 12) hour += 12;
      if (amPm == 'AM' && hour == 12) hour = 0;
      return DateTime(int.parse(dMonY.group(3)!), mon, int.parse(dMonY.group(1)!), hour, min);
    }
  }
  return null;
}

String _formatResponseDate(DateTime dt) {
  final local = dt.toLocal();
  final months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final monthStr = months[local.month - 1];
  final hour12 = local.hour == 0 ? 12 : (local.hour > 12 ? local.hour - 12 : local.hour);
  final ampm = local.hour >= 12 ? 'PM' : 'AM';
  final minStr = local.minute.toString().padLeft(2, '0');
  return '${local.day.toString().padLeft(2, '0')} $monthStr ${local.year}, ${hour12.toString().padLeft(2, '0')}:$minStr $ampm';
}

class WhatsAppFlowResponseDto {
  final String id;
  final int sNo;
  final String userNumber;
  final String flowName;
  final String responseTime;
  final String? name;
  final String? address;
  final String? contactNumber;
  final Map<String, dynamic> responseData;
  final DateTime? parsedTime;

  WhatsAppFlowResponseDto({
    required this.id,
    required this.sNo,
    required this.userNumber,
    required this.flowName,
    required this.responseTime,
    this.name,
    this.address,
    this.contactNumber,
    required this.responseData,
    this.parsedTime,
  });

  WhatsAppFlowResponseDto copyWithSNo(int newSNo) => WhatsAppFlowResponseDto(
        id: id,
        sNo: newSNo,
        userNumber: userNumber,
        flowName: flowName,
        responseTime: responseTime,
        name: name,
        address: address,
        contactNumber: contactNumber,
        responseData: responseData,
        parsedTime: parsedTime,
      );

  factory WhatsAppFlowResponseDto.fromJson(Map<String, dynamic> json, int index) {
    Map<String, dynamic> rawData = (json['responseData'] is Map)
        ? (json['responseData'] as Map).cast<String, dynamic>()
        : (json['data'] is Map)
            ? (json['data'] as Map).cast<String, dynamic>()
            : (json['response'] is Map)
                ? (json['response'] as Map).cast<String, dynamic>()
                : Map<String, dynamic>.from(json);

    // Automatically unpack nested 'response' map or JSON string if present
    if (rawData.containsKey('response') && rawData['response'] != null) {
      final respObj = rawData['response'];
      if (respObj is Map) {
        rawData = Map<String, dynamic>.from(respObj.map((k, v) => MapEntry(k.toString(), v)));
      } else if (respObj is String && respObj.trim().startsWith('{')) {
        try {
          final decoded = jsonDecode(respObj);
          if (decoded is Map) {
            rawData = Map<String, dynamic>.from(decoded.map((k, v) => MapEntry(k.toString(), v)));
          }
        } catch (_) {}
      }
    }

    // Web contract (GET /whatsapp-flows/responses):
    //   { response: { userNumber, ...answers }, flowToken, responsedTime }
    // The web's Flow Name column is `flowToken` and Response Time is
    // `responsedTime` (sic); the other keys below are fallbacks only.
    final webShape = json.containsKey('flowToken') || json.containsKey('responsedTime');

    // Extract Flow Name with comprehensive key & nested Map fallbacks matching Web API
    String extractedFlowName = '';
    if (json['flowToken'] != null && json['flowToken'].toString().trim().isNotEmpty) {
      extractedFlowName = json['flowToken'].toString().trim();
    } else if (json['flowName'] != null && json['flowName'].toString().trim().isNotEmpty) {
      extractedFlowName = json['flowName'].toString().trim();
    } else if (json['flow_name'] != null && json['flow_name'].toString().trim().isNotEmpty) {
      extractedFlowName = json['flow_name'].toString().trim();
    } else if (json['flow'] is Map && (json['flow'] as Map)['name'] != null) {
      extractedFlowName = (json['flow'] as Map)['name'].toString().trim();
    } else if (json['flow'] is Map && (json['flow'] as Map)['title'] != null) {
      extractedFlowName = (json['flow'] as Map)['title'].toString().trim();
    } else if (json['flow_details'] is Map && (json['flow_details'] as Map)['name'] != null) {
      extractedFlowName = (json['flow_details'] as Map)['name'].toString().trim();
    } else if (json['flow_details'] is Map && (json['flow_details'] as Map)['title'] != null) {
      extractedFlowName = (json['flow_details'] as Map)['title'].toString().trim();
    } else if (json['flowTitle'] != null && json['flowTitle'].toString().trim().isNotEmpty) {
      extractedFlowName = json['flowTitle'].toString().trim();
    } else if (json['flow_title'] != null && json['flow_title'].toString().trim().isNotEmpty) {
      extractedFlowName = json['flow_title'].toString().trim();
    } else if (json['flow'] is String && json['flow'].toString().trim().isNotEmpty) {
      extractedFlowName = json['flow'].toString().trim();
    } else if (json['flowId'] != null && json['flowId'].toString().trim().isNotEmpty) {
      extractedFlowName = json['flowId'].toString().trim();
    } else if (json['flow_id'] != null && json['flow_id'].toString().trim().isNotEmpty) {
      extractedFlowName = json['flow_id'].toString().trim();
    } else if (rawData['flowName'] != null && rawData['flowName'].toString().trim().isNotEmpty) {
      extractedFlowName = rawData['flowName'].toString().trim();
    } else if (rawData['flow_name'] != null && rawData['flow_name'].toString().trim().isNotEmpty) {
      extractedFlowName = rawData['flow_name'].toString().trim();
    } else if (rawData['Flow Name'] != null && rawData['Flow Name'].toString().trim().isNotEmpty) {
      extractedFlowName = rawData['Flow Name'].toString().trim();
    } else if (rawData['flow'] is Map && (rawData['flow'] as Map)['name'] != null) {
      extractedFlowName = (rawData['flow'] as Map)['name'].toString().trim();
    } else if (rawData['flow'] is String && rawData['flow'].toString().trim().isNotEmpty) {
      extractedFlowName = rawData['flow'].toString().trim();
    } else if (json['flowname'] != null && json['flowname'].toString().trim().isNotEmpty) {
      extractedFlowName = json['flowname'].toString().trim();
    } else if (json['FlowName'] != null && json['FlowName'].toString().trim().isNotEmpty) {
      extractedFlowName = json['FlowName'].toString().trim();
    } else if (rawData['flowname'] != null && rawData['flowname'].toString().trim().isNotEmpty) {
      extractedFlowName = rawData['flowname'].toString().trim();
    } else if (json['name'] != null && json['name'].toString().trim().isNotEmpty) {
      extractedFlowName = json['name'].toString().trim();
    }

    if (extractedFlowName.isEmpty || extractedFlowName.toLowerCase() == 'details') {
      final fallbackName = (json['title'] ?? rawData['title'] ?? rawData['screen_name'])?.toString().trim();
      // Never invent a flow name — an unknown name renders as a dash,
      // matching how the web handles missing data.
      extractedFlowName = (fallbackName != null && fallbackName.isNotEmpty) ? fallbackName : '—';
    }

    // Extract Response Time with comprehensive key fallbacks and date parsing
    // (ISO, epoch, Mongo {$date}, DD/MM/YYYY..., 'DD MMM YYYY, hh:mm AM').
    // In the web shape only `responsedTime` counts — when it's empty the web
    // shows "No Response Time" rather than the record's created/updated date.
    final rawTime = webShape
        ? json['responsedTime']
        : json['responseTime'] ??
        json['response_time'] ??
        json['respondedAt'] ??
        json['submittedAt'] ??
        json['submitted_at'] ??
        json['createdAt'] ??
        json['created_at'] ??
        json['timestamp'] ??
        json['time'] ??
        json['date'] ??
        json['updatedAt'] ??
        json['updated_at'] ??
        rawData['responseTime'] ??
        rawData['response_time'] ??
        rawData['Response Time'] ??
        rawData['createdAt'] ??
        rawData['created_at'] ??
        rawData['timestamp'] ??
        rawData['time'] ??
        rawData['date'];

    final DateTime? parsedTime = _parseAnyDate(rawTime);
    String extractedResponseTime;
    if (parsedTime != null) {
      extractedResponseTime = _formatResponseDate(parsedTime);
    } else {
      final str = (rawTime ?? '').toString().trim();
      // Never fabricate a timestamp — show the raw value, else the web's label.
      extractedResponseTime = (str.isNotEmpty && str != 'null' && !str.startsWith('{')) ? str : 'No Response Time';
    }

    // The response details table must show only the contact's answers, not
    // the row's own metadata (ids, numbers, timestamps already shown in the
    // dedicated columns).
    const metaKeys = {
      '_id', 'id', '__v', 'sNo', 's_no',
      'flowName', 'flow_name', 'flowname', 'FlowName', 'flowId', 'flow_id', 'flowTitle', 'flow_title',
      'flowToken', 'flow_token',
      'userNumber', 'user_number', 'phoneNumber',
      'responseTime', 'response_time', 'responsedTime', 'respondedAt', 'submittedAt', 'submitted_at',
      'createdAt', 'created_at', 'updatedAt', 'updated_at', 'timestamp',
      'roomId', 'userId', 'user_id', 'tenantId',
    };
    final details = Map<String, dynamic>.from(rawData)..removeWhere((k, v) => metaKeys.contains(k));

    return WhatsAppFlowResponseDto(
      id: (json['id'] ?? json['_id'] ?? 'resp_$index').toString(),
      sNo: (json['sNo'] ?? json['s_no'] ?? (index + 1)) is int ? (json['sNo'] ?? json['s_no'] ?? (index + 1)) : int.tryParse((json['sNo'] ?? json['s_no'] ?? '').toString()) ?? (index + 1),
      userNumber: ((json['response'] is Map ? (json['response'] as Map)['userNumber'] : null) ??
              json['userNumber'] ?? json['user_number'] ?? json['phoneNumber'] ?? json['mobile'] ??
              rawData['userNumber'] ?? rawData['User Number'] ?? rawData['mobile'] ?? '')
          .toString(),
      flowName: extractedFlowName,
      responseTime: extractedResponseTime,
      name: (json['name'] ?? rawData['name'] ?? rawData['Name'])?.toString(),
      address: (json['address'] ?? json['Address'] ?? rawData['Address'])?.toString(),
      contactNumber: (json['contactNumber'] ?? json['contact_number'] ?? rawData['contactNumber'] ?? rawData['Contact number'])?.toString(),
      responseData: details.isNotEmpty ? details : rawData,
      parsedTime: parsedTime,
    );
  }
}

class WhatsAppFlowsRepository {
  final ApiClient client;
  final Session session;

  WhatsAppFlowsRepository(this.client, this.session);

  /// Fetch WABA Live Status Summary metrics
  Future<WabaStatusDto> fetchWabaStatus() async {
    try {
      final res = await client.get('/whatsapp-flows/status');
      if (res is Map) {
        return WabaStatusDto.fromJson(res.cast<String, dynamic>());
      }
    } catch (_) {}
    return WabaStatusDto(
      wabaNumber: '919751311186',
      status: 'Live',
      quality: 'GREEN',
      tier: 'tier_3: MSG_100000 LIMIT',
    );
  }

  /// Recursively finds the first list of row maps in a response payload,
  /// tolerating shapes like {data: [...]}, {flows: [...]}, {data: {flows: [...]}}
  /// or {data: {data: [...]}}. Falls back to scanning every value for a list
  /// of row maps so an unanticipated envelope key still parses.
  static List? _findRowList(dynamic res, [int depth = 0]) {
    if (res is List) return res;
    if (res is Map && depth < 3) {
      for (final key in ['data', 'flows', 'responses', 'result', 'docs', 'list', 'items', 'records']) {
        final found = _findRowList(res[key], depth + 1);
        if (found != null) return found;
      }
      // Generic sweep: any value holding a list of maps is treated as the rows.
      for (final v in res.values) {
        if (v is List && v.whereType<Map>().isNotEmpty) return v;
      }
      for (final v in res.values) {
        if (v is Map) {
          final found = _findRowList(v, depth + 1);
          if (found != null && found.whereType<Map>().isNotEmpty) return found;
        }
      }
    }
    return null;
  }

  /// Fetch WhatsApp Flows list with optional query and status filter.
  /// Returns exactly what the backend reports - no mock fallback - so the
  /// list always mirrors my.askeva.io.
  Future<List<WhatsAppFlowDto>> fetchFlows({String? query, String? status}) async {
    List<WhatsAppFlowDto> results = [];

    dynamic res;
    try {
      res = await client.get('/whatsapp-flows/', query: {
        if (query != null && query.isNotEmpty) 'q': query,
        if (status != null && status.isNotEmpty && status != 'all') 'status': status,
      });
    } catch (_) {
      res = await client.get('/whatsapp-flows', query: {
        if (query != null && query.isNotEmpty) 'q': query,
        if (status != null && status.isNotEmpty && status != 'all') 'status': status,
      });
    }

    final list = _findRowList(res);
    if (list != null) {
      results = list
          .whereType<Map>()
          .toList()
          .asMap()
          .entries
          .map((e) => WhatsAppFlowDto.fromJson(e.value.cast<String, dynamic>(), e.key))
          .toList();
    }

    if (status != null && status.isNotEmpty && status != 'all') {
      results = results.where((f) => f.status.toUpperCase() == status.toUpperCase()).toList();
    }

    if (query != null && query.trim().isNotEmpty) {
      final q = query.toLowerCase().trim();
      results = results.where((f) => f.name.toLowerCase().contains(q) || f.status.toLowerCase().contains(q)).toList();
    }

    return results;
  }


  List<WhatsAppFlowResponseDto> _parseResponses(dynamic res) {
    final list = _findRowList(res);
    if (list == null) return const [];
    return list
        .whereType<Map>()
        .toList()
        .asMap()
        .entries
        .map((e) => WhatsAppFlowResponseDto.fromJson(e.value.cast<String, dynamic>(), e.key))
        .toList();
  }

  /// Fetch Flow Responses (all or flow-specific). Mirrors the backend
  /// exactly - no mock fallback, so responses always match my.askeva.io.
  /// Flow-specific routes are tried by id and by name; if none exist, the
  /// global response list is filtered client-side (still real data).
  Future<List<WhatsAppFlowResponseDto>> fetchResponses({String? flowName, String? flowId, String? query}) async {
    List<WhatsAppFlowResponseDto> results = [];
    final q = {if (query != null && query.isNotEmpty) 'q': query};

    final hasFlow = (flowName != null && flowName.isNotEmpty) || (flowId != null && flowId.isNotEmpty);
    Object? lastErr;
    bool parsed = false;

    if (hasFlow) {
      final idEnc = (flowId != null && flowId.isNotEmpty) ? Uri.encodeComponent(flowId) : null;
      final nameEnc = (flowName != null && flowName.isNotEmpty) ? Uri.encodeComponent(flowName) : null;
      // The web asks for a flow's responses by its name.
      final flowPaths = <String>[
        if (nameEnc != null) '/whatsapp-flows/$nameEnc/responses',
        if (idEnc != null && idEnc != nameEnc) '/whatsapp-flows/$idEnc/responses',
        if (nameEnc != null) '/whatsapp-flows/responses/$nameEnc',
        if (idEnc != null) '/whatsapp-flows/responses/$idEnc',
      ];
      for (final p in flowPaths) {
        try {
          final res = await client.get(p, query: q);
          final found = _parseResponses(res);
          parsed = true;
          if (found.isNotEmpty) {
            results = found;
            break;
          }
        } catch (e) {
          lastErr = e;
        }
      }
      // Flow routes unavailable or empty: filter the global list by flow.
      if (results.isEmpty) {
        try {
          final res = await client.get('/whatsapp-flows/responses', query: q);
          final all = _parseResponses(res);
          parsed = true;
          final fn = (flowName ?? '').toLowerCase().trim();
          results = all.where((r) {
            final rn = r.flowName.toLowerCase().trim();
            return (fn.isNotEmpty && (rn == fn || rn.contains(fn) || fn.contains(rn))) ||
                (flowId != null && flowId.isNotEmpty && r.responseData['flowId']?.toString() == flowId);
          }).toList();
        } catch (e) {
          lastErr = e;
        }
      }
      if (!parsed && lastErr != null) throw lastErr;
    } else {
      final res = await client.get('/whatsapp-flows/responses', query: q);
      // Web's All Responses skips rows that carry no user number.
      results = _parseResponses(res).where((r) => r.userNumber.trim().isNotEmpty).toList();
    }

    if (query != null && query.trim().isNotEmpty) {
      final q = query.toLowerCase().trim();
      results = results.where((r) =>
          r.flowName.toLowerCase().contains(q) ||
          r.userNumber.toLowerCase().contains(q) ||
          (r.name != null && r.name!.toLowerCase().contains(q)) ||
          (r.address != null && r.address!.toLowerCase().contains(q)) ||
          (r.contactNumber != null && r.contactNumber!.toLowerCase().contains(q))).toList();
    }

    // Keep the server's order, as the web does — re-sorting by a guessed
    // timestamp put re-submitted (updated) responses in the wrong place.
    // S.No is resequenced to match.
    return results.asMap().entries.map((e) => e.value.copyWithSNo(e.key + 1)).toList();
  }

  /// Create a new WhatsApp Flow. Throws when the backend rejects it, so the
  /// UI never reports a success the web wouldn't show.
  Future<WhatsAppFlowDto> createFlow({required String name, required String status}) async {
    final body = {
      'name': name,
      'status': status.toUpperCase(),
      'categories': ['OTHER'],
    };
    final res = await client.post('/whatsapp-flows', body: body);
    final map = (res is Map)
        ? ((res['data'] is Map) ? (res['data'] as Map).cast<String, dynamic>() : res.cast<String, dynamic>())
        : <String, dynamic>{};
    return WhatsAppFlowDto.fromJson(map.isNotEmpty ? map : {'name': name, 'status': status.toUpperCase()}, 0);
  }

  /// Update WhatsApp Flow Status (e.g., DRAFT -> PUBLISHED -> DEPRECATED).
  Future<void> updateFlowStatus(String flowId, String newStatus) async {
    await client.patch('/whatsapp-flows/${Uri.encodeComponent(flowId)}', body: {'status': newStatus.toUpperCase()});
  }

  /// Delete or deprecate WhatsApp Flow.
  Future<void> deleteFlow(String flowId) async {
    await client.delete('/whatsapp-flows/${Uri.encodeComponent(flowId)}');
  }
}
