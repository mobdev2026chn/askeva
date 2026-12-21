import 'package:flutter/foundation.dart';
import 'api_client.dart';
import 'api_config.dart';
import 'compose_retrigger.dart';
import 'session.dart';


String normalizeChartDate(String raw, [int? fallbackYear]) {
  final clean = raw.trim();
  if (clean.isEmpty) return clean;

  final dt = DateTime.tryParse(clean);
  if (dt != null) {
    final local = clean.contains('T') || clean.contains('Z') ? dt.toLocal() : dt;
    return '${local.year}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')}';
  }

  var s = clean.split('T')[0].split(' ')[0];
  final delim = s.contains('/') ? '/' : (s.contains('-') ? '-' : null);
  if (delim != null) {
    final p = s.split(delim);
    if (p.length == 3) {
      if (p[0].length == 4) {
        return '${p[0]}-${p[1].padLeft(2, '0')}-${p[2].padLeft(2, '0')}';
      } else {
        final year = p[2].length == 2 ? '20${p[2]}' : p[2];
        return '$year-${p[1].padLeft(2, '0')}-${p[0].padLeft(2, '0')}';
      }
    } else if (p.length == 2) {
      final y = fallbackYear ?? DateTime.now().year;
      return '$y-${p[1].padLeft(2, '0')}-${p[0].padLeft(2, '0')}';
    }
  }
  return s;
}

class BroadcastChartPoint {
  final String date;
  final int sent;
  final int delivered;
  final int read;

  BroadcastChartPoint({
    required this.date,
    required this.sent,
    required this.delivered,
    required this.read,
  });

  factory BroadcastChartPoint.fromJson(Map<String, dynamic> json, [int? defaultYear]) {
    String rawDate = '';
    if (json['date'] != null) {
      rawDate = json['date'].toString();
    } else if (json['day'] != null) {
      rawDate = json['day'].toString();
    } else if (json['_id'] != null) {
      if (json['_id'] is Map) {
        final m = json['_id'] as Map;
        final d = (m['day'] ?? m['d'] ?? '').toString().padLeft(2, '0');
        final mo = (m['month'] ?? m['m'] ?? '').toString().padLeft(2, '0');
        final y = (m['year'] ?? m['y'] ?? defaultYear ?? DateTime.now().year).toString();
        if (d.isNotEmpty && mo.isNotEmpty) {
          rawDate = '$y-$mo-$d';
        }
      } else {
        rawDate = json['_id'].toString();
      }
    }

    final normalized = normalizeChartDate(rawDate, defaultYear);

    return BroadcastChartPoint(
      date: normalized,
      sent: int.tryParse((json['sent'] ?? json['sentCount'] ?? json['sent_count'] ?? 0).toString()) ?? 0,
      delivered: int.tryParse((json['delivered'] ?? json['deliveredCount'] ?? json['delivered_count'] ?? 0).toString()) ?? 0,
      read: int.tryParse((json['read'] ?? json['readCount'] ?? json['read_count'] ?? 0).toString()) ?? 0,
    );
  }
}

class BroadcastCampaign {
  final String id;
  final String campaignName;
  final String publishedTime;
  final int submitted;
  final int failedUsers;
  final int sent;
  final int delivered;
  final int read;
  final int replied;
  final String status;
  final String? templateMessage;
  final bool? reTriggerEnabled;
  final String wabaNumber;
  final String templateCategory;
  final String templateName;

  BroadcastCampaign({
    required this.id,
    required this.campaignName,
    required this.publishedTime,
    required this.submitted,
    required this.failedUsers,
    required this.sent,
    required this.delivered,
    required this.read,
    required this.replied,
    required this.status,
    this.templateMessage,
    this.reTriggerEnabled,
    this.wabaNumber = '',
    this.templateCategory = '',
    this.templateName = '',
  });

  String get formattedPublishedTime {
    if (publishedTime.isEmpty || publishedTime == '—' || publishedTime == 'null') return '—';
    final parsed = DateTime.tryParse(publishedTime);
    if (parsed != null) {
      final local = parsed.toLocal();
      final dd = local.day.toString().padLeft(2, '0');
      final mm = local.month.toString().padLeft(2, '0');
      final yyyy = local.year;
      final hour12 = local.hour % 12 == 0 ? 12 : local.hour % 12;
      final hh = hour12.toString().padLeft(2, '0');
      final min = local.minute.toString().padLeft(2, '0');
      final amPm = local.hour >= 12 ? 'PM' : 'AM';
      return '$dd/$mm/$yyyy $hh:$min $amPm';
    }
    if (publishedTime.contains('T')) {
      try {
        final parts = publishedTime.split('T');
        final dParts = parts[0].split('-');
        final timeClean = parts[1].replaceAll('Z', '').split('.')[0];
        final tParts = timeClean.split(':');
        if (dParts.length == 3 && tParts.length >= 2) {
          final year = dParts[0];
          final month = dParts[1].padLeft(2, '0');
          final day = dParts[2].padLeft(2, '0');
          int hour = int.tryParse(tParts[0]) ?? 0;
          final minute = tParts[1].padLeft(2, '0');
          final amPm = hour >= 12 ? 'PM' : 'AM';
          final hour12 = (hour % 12 == 0 ? 12 : hour % 12).toString().padLeft(2, '0');
          return '$day/$month/$year $hour12:$minute $amPm';
        }
      } catch (_) {}
    }
    return publishedTime;
  }

  factory BroadcastCampaign.fromJson(Map<String, dynamic> json, [int index = 1]) {
    bool? parsedReTrigger;
    if (json.containsKey('reTriggerEnabled')) {
      parsedReTrigger = json['reTriggerEnabled'] == true;
    } else if (json.containsKey('isReTriggerEnabled')) {
      parsedReTrigger = json['isReTriggerEnabled'] == true;
    } else if (json.containsKey('reTrigger')) {
      parsedReTrigger = json['reTrigger'] == true;
    } else if (json.containsKey('reTriggerable')) {
      parsedReTrigger = json['reTriggerable'] == true;
    }

    final rawId = (json['_id'] ?? json['id'] ?? json['campaignId'] ?? '$index').toString().trim();
    String idStr = rawId;
    if (idStr.startsWith('{') && idStr.contains('campaignId')) {
      final match = RegExp(r'campaignId[:\s"]+([^,}]+)').firstMatch(idStr);
      if (match != null && match.group(1) != null) {
        idStr = match.group(1)!.trim().replaceAll('"', '').replaceAll("'", "");
      }
    }

    // A candidate may be a nested object (e.g. campaign: {campaignId: ...});
    // pull the name out of it rather than stringifying the whole Map.
    String nameOf(dynamic v) {
      if (v == null) return '';
      if (v is Map) {
        return (v['campaignName'] ?? v['campaign_name'] ?? v['name'] ?? v['campaignId'] ?? v['title'] ?? '').toString().trim();
      }
      final s = v.toString().trim();
      if (s.isEmpty || s == 'null' || s == 'undefined') return '';
      if (s.startsWith('{') && s.contains('campaignId')) {
        final match = RegExp(r'campaignId[:\s"]+([^,}]+)').firstMatch(s);
        if (match != null && match.group(1) != null) {
          return match.group(1)!.trim().replaceAll('"', '').replaceAll("'", "");
        }
      }
      return s;
    }

    String rawName = [
      json['campaignName'],
      json['campaign_name'],
      json['name'],
      json['campaign'],
      json['templateName'],
      json['template_name'],
      json['broadcastName'],
      json['broadcast_name'],
      json['title'],
      json['subject'],
      json['label'],
      json['type'],
      json['action'],
      json['category'],
    ].map(nameOf).firstWhere((s) => s.isNotEmpty, orElse: () => '');

    String parsedName = rawName;
    if (parsedName.startsWith('{') && parsedName.contains('campaignId')) {
      final match = RegExp(r'campaignId[:\s"]+([^,}]+)').firstMatch(parsedName);
      if (match != null && match.group(1) != null) {
        parsedName = match.group(1)!.trim().replaceAll('"', '').replaceAll("'", "");
      }
    }

    if (parsedName.isEmpty || parsedName == 'null' || parsedName == 'undefined') {
      if (idStr.isNotEmpty && (idStr.contains('-') || idStr.toLowerCase().contains('send') || idStr.toLowerCase().contains('camp'))) {
        parsedName = idStr;
      } else if (idStr.length >= 5 && !idStr.startsWith('c') && !idStr.startsWith('s') && !idStr.startsWith('api') && RegExp(r'^\d+$').hasMatch(idStr)) {
        parsedName = 'CAMP-${idStr.substring(idStr.length - 5).toUpperCase()}';
      } else if (idStr.isNotEmpty) {
        parsedName = idStr;
      } else {
        parsedName = 'Campaign #$index';
      }
    }

    final sentVal = int.tryParse((json['sent'] ?? 0).toString()) ?? 0;
    final failedVal = int.tryParse((json['failedUsers'] ?? json['failed'] ?? 0).toString()) ?? 0;
    final rawSubmitted = int.tryParse((json['submitted'] ?? json['total'] ?? 0).toString()) ?? 0;
    final submittedVal = rawSubmitted > 0 ? rawSubmitted : (sentVal + failedVal);

    final templateMap = json['template'] is Map ? (json['template'] as Map).cast<String, dynamic>() : null;

    return BroadcastCampaign(
      id: idStr,
      campaignName: parsedName,
      publishedTime: (json['publishedTime'] ?? json['createdAt'] ?? json['date'] ?? '').toString(),
      submitted: submittedVal,
      failedUsers: failedVal,
      sent: sentVal,
      delivered: int.tryParse((json['delivered'] ?? 0).toString()) ?? 0,
      read: int.tryParse((json['read'] ?? 0).toString()) ?? 0,
      replied: int.tryParse((json['replied'] ?? 0).toString()) ?? 0,
      status: (json['status'] ?? 'Completed').toString(),
      templateMessage: json['message'] ?? json['templateContent'] ?? json['body'],
      reTriggerEnabled: parsedReTrigger,
      wabaNumber: (json['wabaNumber'] ?? json['waba_number'] ?? json['business_whatsapp'] ?? json['businessWhatsapp'] ?? json['from'] ?? '').toString().trim(),
      templateCategory: (json['templateCategory'] ?? json['template_category'] ?? templateMap?['category'] ?? json['category'] ?? '').toString().trim(),
      templateName: (json['templateName'] ?? json['template_name'] ?? templateMap?['name'] ?? templateMap?['templateName'] ?? '').toString().trim(),
    );
  }
}

class CampaignDetailRecord {
  final String sno;
  final String mobileNumber;
  final bool failed;
  final bool sent;
  final bool delivered;
  final bool read;
  final bool replied;
  final String publishDate;
  final String reason;
  final String? message;

  /// The sent message as the server stored it (`data`): a `template` map for
  /// template broadcasts, otherwise a WhatsApp message (`type`, `text`,
  /// `image`, `interactive`...). The log preview draws it like the web does.
  final Map<String, dynamic> data;
  final String wabaNumber;
  final String templateCategory;
  final String templateName;
  final String countryCode;
  final String mobileOnly;

  /// The server's own status word (`data.status`: sent, delivered, read,
  /// failed…), as the web's report prints it.
  final String rawStatus;

  /// The contact's reply to the broadcast (`reply`), for the report's
  /// Reply column.
  final String replyText;

  CampaignDetailRecord({
    required this.sno,
    required this.mobileNumber,
    required this.failed,
    required this.sent,
    required this.delivered,
    required this.read,
    required this.replied,
    required this.publishDate,
    required this.reason,
    this.message,
    this.data = const {},
    this.wabaNumber = '',
    this.templateCategory = '',
    this.templateName = '',
    this.countryCode = '',
    this.mobileOnly = '',
    this.rawStatus = '',
    this.replyText = '',
  });

  /// The report's Status cell: the server's word when it has one (the web
  /// prints it as is, e.g. "read"), otherwise the stage in lower case.
  String get reportStatus => rawStatus.isNotEmpty ? rawStatus : stage.toLowerCase();

  /// Furthest delivery stage reached — the single column the web log table ticks.
  String get stage => failed
      ? 'Failed'
      : replied
          ? 'Replied'
          : read
              ? 'Read'
              : delivered
                  ? 'Delivered'
                  : sent
                      ? 'Sent'
                      : '';

  String get formattedPublishDate {
    if (publishDate.isEmpty || publishDate == '—' || publishDate == 'null') return '—';
    final parsed = DateTime.tryParse(publishDate);
    if (parsed != null) {
      final local = parsed.toLocal();
      final dd = local.day.toString().padLeft(2, '0');
      final mm = local.month.toString().padLeft(2, '0');
      final yyyy = local.year;
      final hour12 = local.hour % 12 == 0 ? 12 : local.hour % 12;
      final hh = hour12.toString().padLeft(2, '0');
      final min = local.minute.toString().padLeft(2, '0');
      final amPm = local.hour >= 12 ? 'PM' : 'AM';
      return '$dd/$mm/$yyyy $hh:$min $amPm';
    }
    if (publishDate.contains('T')) {
      try {
        final parts = publishDate.split('T');
        final dParts = parts[0].split('-');
        final timeClean = parts[1].replaceAll('Z', '').split('.')[0];
        final tParts = timeClean.split(':');
        if (dParts.length == 3 && tParts.length >= 2) {
          final year = dParts[0];
          final month = dParts[1].padLeft(2, '0');
          final day = dParts[2].padLeft(2, '0');
          int hour = int.tryParse(tParts[0]) ?? 0;
          final minute = tParts[1].padLeft(2, '0');
          final amPm = hour >= 12 ? 'PM' : 'AM';
          final hour12 = (hour % 12 == 0 ? 12 : hour % 12).toString().padLeft(2, '0');
          return '$day/$month/$year $hour12:$minute $amPm';
        }
      } catch (_) {}
    }
    return publishDate;
  }

  factory CampaignDetailRecord.fromJson(Map<String, dynamic> json, int index) {
    // Real shape confirmed via the live web bundle (GET
    // /v1/users/campaignInfo/{campaignId}/{offset}/{limit}/{number}):
    // each recipient record is `{ to, reply, data: { to, status, error,
    // createdAt, type, text/image/document/video... } }` — delivery status
    // lives under `data.status` (single enum: sent/delivered/read/failed),
    // not top-level booleans.
    final data = json['data'] is Map ? (json['data'] as Map).cast<String, dynamic>() : const <String, dynamic>{};
    final status = (data['status'] ?? json['status'] ?? json['deliveryStatus'] ?? '').toString().toLowerCase().trim();
    final isFailed = data['failed'] == true || json['failed'] == true || status == 'failed' || status == 'error' || status == 'undelivered';
    final isRead = !isFailed && (data['read'] == true || json['read'] == true || status == 'read');
    final isDelivered = !isFailed && (isRead || data['delivered'] == true || json['delivered'] == true || status == 'delivered');
    final isSent = !isFailed && (isDelivered || data['sent'] == true || json['sent'] == true || status == 'sent' || status == 'submitted');

    final errorField = data['error'] ?? json['error'] ?? json['reason'];
    final reasonText = errorField is Map ? (errorField['title'] ?? errorField['message'] ?? '').toString() : (errorField ?? '').toString();

    final replyField = json['reply'];
    final replyText = replyField is Map
        ? (replyField['text'] is Map ? (replyField['text'] as Map)['body'] : (replyField['text'] ?? replyField['body'] ?? replyField['message']))?.toString() ?? ''
        : (replyField is String ? replyField : '');
    final isReplied = !isFailed && (replyField != null && replyField.toString().trim().isNotEmpty || json['replied'] == true || status == 'replied');

    String messageText(Map<String, dynamic> d) {
      switch ((d['type'] ?? '').toString()) {
        case 'text':
          return (d['text'] is Map ? (d['text'] as Map)['body'] : null)?.toString() ?? '';
        case 'image':
          return (d['image'] is Map ? (d['image'] as Map)['caption'] : null)?.toString() ?? '';
        case 'document':
          return (d['document'] is Map ? (d['document'] as Map)['caption'] : null)?.toString() ?? '';
        case 'video':
          return (d['video'] is Map ? (d['video'] as Map)['caption'] : null)?.toString() ?? '';
        default:
          return '';
      }
    }

    final templateMap = data['template'] is Map ? (data['template'] as Map).cast<String, dynamic>() : null;
    final contactNo = (data['to'] ?? json['to'] ?? json['contactNumber'] ?? json['mobileNumber'] ?? json['phone'] ?? json['number'] ?? '').toString().trim();

    return CampaignDetailRecord(
      sno: '$index',
      mobileNumber: contactNo,
      failed: isFailed,
      sent: isSent,
      delivered: isDelivered,
      read: isRead,
      replied: isReplied,
      publishDate: (data['createdAt'] ?? json['publishDate'] ?? json['createdAt'] ?? json['time'] ?? '').toString(),
      reason: reasonText,
      message: data.isNotEmpty ? (messageText(data).isNotEmpty ? messageText(data) : null) : json['message']?.toString(),
      data: data,
      wabaNumber: (json['wabaNumber'] ?? json['waba_number'] ?? data['wabaNumber'] ?? data['from'] ?? json['from'] ?? '').toString().trim(),
      templateCategory: (templateMap?['category'] ?? data['templateCategory'] ?? json['templateCategory'] ?? json['category'] ?? data['category'] ?? '').toString().trim(),
      templateName: (templateMap?['name'] ?? templateMap?['templateName'] ?? data['templateName'] ?? json['templateName'] ?? '').toString().trim(),
      countryCode: (json['countryCode'] ?? json['country_code'] ?? data['countryCode'] ?? '').toString().trim(),
      mobileOnly: (json['mobile'] ?? data['mobile'] ?? '').toString().trim(),
      rawStatus: status,
      replyText: replyText.trim(),
    );
  }
}

class ReportsRepository {
  final ApiClient client;
  final Session session;

  ReportsRepository(this.client, this.session);

  List<Map<String, dynamic>> _extractList(dynamic res) {
    if (res is Map) {
      final direct = res['data'] ??
          res['campaigns'] ??
          res['logs'] ??
          res['schedules'] ??
          res['scheduleLogs'] ??
          res['scheduledLogs'] ??
          res['records'] ??
          res['result'] ??
          res['broadcast'] ??
          res['report'] ??
          res['list'] ??
          res['docs'] ??
          res['rows'] ??
          res['items'] ??
          res['campaign'];
      if (direct is List) return direct.whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
      if (direct is Map) {
        final nested = direct['data'] ??
            direct['logs'] ??
            direct['schedules'] ??
            direct['scheduleLogs'] ??
            direct['scheduledLogs'] ??
            direct['campaigns'] ??
            direct['records'] ??
            direct['list'] ??
            direct['docs'] ??
            direct['rows'] ??
            direct['items'] ??
            direct['result'];
        if (nested is List) return nested.whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
      }
      if (res['docs'] is List) return (res['docs'] as List).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
      if (res['rows'] is List) return (res['rows'] as List).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
      if (res['items'] is List) return (res['items'] as List).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
    }
    if (res is List) return res.whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
    return const [];
  }

  /// Generates a continuous daily sequence from startDate to endDate and maps
  /// backend chart points onto their exact dates (with 0s for missing days),
  /// matching the web dashboard delivery chart behavior.
  List<BroadcastChartPoint> _fillDateRange({
    required List<BroadcastChartPoint> rawPoints,
    required DateTime startDate,
    required DateTime endDate,
  }) {
    final pointMap = <String, BroadcastChartPoint>{};
    for (final p in rawPoints) {
      if (p.date.isNotEmpty) {
        pointMap[p.date] = p;
      }
    }

    final start = DateTime(startDate.year, startDate.month, startDate.day);
    final end = DateTime(endDate.year, endDate.month, endDate.day);

    if (start.isAfter(end)) {
      final sorted = List<BroadcastChartPoint>.from(rawPoints);
      sorted.sort((a, b) => a.date.compareTo(b.date));
      return sorted;
    }

    final result = <BroadcastChartPoint>[];
    var curr = start;
    while (!curr.isAfter(end)) {
      final yyyy = curr.year.toString();
      final mm = curr.month.toString().padLeft(2, '0');
      final dd = curr.day.toString().padLeft(2, '0');

      final keyYmd = '$yyyy-$mm-$dd';
      final keyDmySlash = '$dd/$mm/$yyyy';
      final keyDmSlash = '$dd/$mm';
      final keyDmyDash = '$dd-$mm-$yyyy';
      final keyDmDash = '$dd-$mm';

      final matched = pointMap[keyYmd] ??
          pointMap[keyDmySlash] ??
          pointMap[keyDmSlash] ??
          pointMap[keyDmyDash] ??
          pointMap[keyDmDash];

      if (matched != null) {
        result.add(BroadcastChartPoint(
          date: keyYmd,
          sent: matched.sent,
          delivered: matched.delivered,
          read: matched.read,
        ));
      } else {
        result.add(BroadcastChartPoint(
          date: keyYmd,
          sent: 0,
          delivered: 0,
          read: 0,
        ));
      }
      curr = curr.add(const Duration(days: 1));
    }

    return result;
  }

  /// GET /v1/broadcastChart?startDate=YYYY-MM-DD&endDate=YYYY-MM-DD
  Future<List<BroadcastChartPoint>> fetchBroadcastChartData({DateTime? startDate, DateTime? endDate}) async {
    final start = startDate ?? DateTime.now().subtract(const Duration(days: 7));
    final end = endDate ?? DateTime.now();
    final fmt = (DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

    final query = <String, dynamic>{
      'startDate': fmt(start),
      'endDate': fmt(end),
    };

    // Verified live on web: Broadcast logs calls /users/broadcastChart.
    final paths = [
      '/users/broadcastChart',
      '${ApiConfig.baseUrl}/v1/users/broadcastChart',
      '/broadcastChart',
      '${ApiConfig.baseUrl}/v1/broadcastChart',
      '/users/combinedBroadcastScheduleChart',
      '/combinedBroadcastScheduleChart',
      '/templates/broadcastChartData',
      '/templates/broadcast-chart-data',
    ];

    for (final path in paths) {
      try {
        final res = await client.get(path, query: query).timeout(const Duration(seconds: 10));
        final raw = _extractList(res);
        if (raw.isNotEmpty) {
          final list = raw.map((item) => BroadcastChartPoint.fromJson(item, start.year)).toList();
          return _fillDateRange(rawPoints: list, startDate: start, endDate: end);
        }
      } catch (e) {
        if (kDebugMode) debugPrint('[ReportsRepository] broadcastChartData path $path failed: $e');
      }
    }

    return _fillDateRange(rawPoints: const [], startDate: start, endDate: end);
  }

  DateTime? _parseDate(String dateStr) {
    if (dateStr.isEmpty) return null;
    final dt = DateTime.tryParse(dateStr);
    if (dt != null) return dt;
    try {
      final parts = dateStr.split(' ');
      final dParts = parts[0].split('/');
      if (dParts.length == 3) {
        final day = int.parse(dParts[0]);
        final month = int.parse(dParts[1]);
        final year = int.parse(dParts[2]);
        var hour = 0;
        var minute = 0;
        if (parts.length >= 2) {
          final tParts = parts[1].split(':');
          if (tParts.length >= 2) {
            hour = int.parse(tParts[0]);
            minute = int.parse(tParts[1]);
          }
        }
        if (parts.length >= 3 && parts[2].toUpperCase() == 'PM' && hour < 12) {
          hour += 12;
        } else if (parts.length >= 3 && parts[2].toUpperCase() == 'AM' && hour == 12) {
          hour = 0;
        }
        return DateTime(year, month, day, hour, minute);
      }
    } catch (_) {}
    return null;
  }

  /// Broadcast Logs: every campaign except the ones that came from a schedule,
  /// which belong to Schedule Reports instead. [startDate]/[endDate] narrow
  /// the list on the server, as my.askeva.io does (last 7 days by default).
  Future<List<BroadcastCampaign>> fetchBroadcastCampaigns({DateTime? startDate, DateTime? endDate}) async {
    final res = await Future.wait([
      _fetchAllCampaigns(startDate: startDate, endDate: endDate),
      _fetchScheduledCampaignIds(),
    ]);
    final all = res[0] as List<BroadcastCampaign>;
    final scheduledIds = res[1] as Set<String>;
    return all.where((c) => !_isScheduled(c, scheduledIds)).toList();
  }

  /// Schedules name their campaign by campaignId (e.g. CAMP-41735), which a
  /// campaign record carries as its id or only as its name.
  static bool _isScheduled(BroadcastCampaign c, Set<String> scheduledIds) =>
      scheduledIds.contains(c.id) || scheduledIds.contains(c.campaignName);

  /// `startDate`/`endDate` query (YYYY-MM-DD) for the report lists, or none
  /// when either end is missing — as the web's `GetAllCampains` builds it.
  static Map<String, dynamic>? reportDateQuery(DateTime? startDate, DateTime? endDate) {
    if (startDate == null || endDate == null) return null;
    String fmt(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    return {'startDate': fmt(startDate), 'endDate': fmt(endDate)};
  }

  /// GET /v1/users/campaigns (my.askeva.io's `GetAllCampains`) — broadcast
  /// and scheduled campaigns alike, with `?startDate=&endDate=` when given.
  /// Older candidate paths follow. Returns [] when the server answers with no
  /// campaigns and throws when no path answers at all; it never makes
  /// campaigns up.
  Future<List<BroadcastCampaign>> _fetchAllCampaigns({DateTime? startDate, DateTime? endDate}) async {
    final query = reportDateQuery(startDate, endDate);
    final paths = [
      '/users/campaigns',
      '/campaigns',
      '${ApiConfig.baseUrl}/v1/campaigns',
      '/users/broadcast-logs',
      '/broadcast-logs',
      '/reports/broadcast-logs',
      '/lead-configuration/broadcast-logs',
      '/templates/campaigns',
      '/templates/broadcast-logs',
      '${ApiConfig.baseUrl}/v1/users/campaigns',
    ];

    var answered = false;
    Object? lastError;
    for (final path in paths) {
      try {
        final res = await client.get(path, query: query).timeout(const Duration(seconds: 30));
        answered = true;
        final raw = _extractList(res);
        if (raw.isNotEmpty) {
          final list = raw.asMap().entries.map((e) => BroadcastCampaign.fromJson(e.value, e.key + 1)).toList();
          list.sort((a, b) {
            final dtA = _parseDate(a.publishedTime);
            final dtB = _parseDate(b.publishedTime);
            if (dtA != null && dtB != null) return dtB.compareTo(dtA);
            return 0;
          });
          return list;
        }
      } catch (e) {
        lastError = e;
        if (kDebugMode) debugPrint('[ReportsRepository] fetchBroadcastCampaigns path $path failed: $e');
      }
    }
    if (answered) return [];
    throw lastError ?? ApiException('Could not load campaigns');
  }

  /// GET /v1/apiBroadcastChart?startDate=YYYY-MM-DD&endDate=YYYY-MM-DD
  Future<List<BroadcastChartPoint>> fetchApiBroadcastChartData({DateTime? startDate, DateTime? endDate}) async {
    final start = startDate ?? DateTime.now().subtract(const Duration(days: 7));
    final end = endDate ?? DateTime.now();
    final fmt = (DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

    final query = <String, dynamic>{
      'startDate': fmt(start),
      'endDate': fmt(end),
    };

    // Verified live: served under /users/apiBroadcastChart (bare path 404s).
    final paths = [
      '/users/apiBroadcastChart',
      '${ApiConfig.baseUrl}/v1/users/apiBroadcastChart',
      '/apiBroadcastChart',
      '/templates/apiBroadcastChartData',
    ];

    for (final path in paths) {
      try {
        final res = await client.get(path, query: query).timeout(const Duration(seconds: 10));
        final raw = _extractList(res);
        if (raw.isNotEmpty) {
          final list = raw.map((item) => BroadcastChartPoint.fromJson(item, start.year)).toList();
          return _fillDateRange(rawPoints: list, startDate: start, endDate: end);
        }
      } catch (e) {
        if (kDebugMode) debugPrint('[ReportsRepository] fetchApiBroadcastChartData path $path failed: $e');
      }
    }

    return _fillDateRange(rawPoints: const [], startDate: start, endDate: end);
  }

  /// GET /v1/users/apiBroadcastReport?startDate=&endDate= (the web's
  /// `GetAllApiCampaigns`)  or  GET /v1/templates/apiBroadcastReport
  Future<List<BroadcastCampaign>> fetchApiLogsCampaigns({DateTime? startDate, DateTime? endDate}) async {
    final query = reportDateQuery(startDate, endDate);
    final paths = [
      '/users/apiBroadcastReport',
      '${ApiConfig.baseUrl}/v1/users/apiBroadcastReport',
      '/users/api-logs',
      '/templates/apiBroadcastReport',
      '/templates/api-logs',
    ];

    var answered = false;
    Object? lastError;
    for (final path in paths) {
      try {
        final res = await client.get(path, query: query).timeout(const Duration(seconds: 30));
        answered = true;
        final raw = _extractList(res);
        if (raw.isNotEmpty) {
          return raw.asMap().entries.map((e) => BroadcastCampaign.fromJson(e.value, e.key + 1)).toList();
        }
      } catch (e) {
        lastError = e;
        if (kDebugMode) debugPrint('[ReportsRepository] fetchApiLogsCampaigns path $path failed: $e');
      }
    }
    if (answered) return [];
    throw lastError ?? ApiException('Could not load API logs');
  }

  /// Fetch detailed phone list for a campaign in API logs / Broadcast logs.
  /// Endpoint confirmed via the live web bundle's `GetCampaignData` RTK
  /// query (`useGetCampaignDataQuery`, on the `UserApisV2` slice, baseUrl
  /// `/v1/users`): `GET /campaignInfo/{id}/{offset}/{limit}/{number}
  /// ?startDate=...&endDate=...`, returning the recipient array directly
  /// (no wrapper). `number` is the optional phone-number search filter —
  /// `null` when unset, matching web's `number:i||null`.
  Future<List<CampaignDetailRecord>> fetchCampaignDetails(String campaignId, [String? campaignName]) async {
    return _fetchCampaignInfoPages(campaignId, campaignName: campaignName, maxPages: 1);
  }

  /// Fetches every page of recipient records for [campaignId] from
  /// `GET /v1/users/campaignInfo/{id}/{offset}/{limit}/null`, falling back
  /// to [campaignName] if [campaignId] yields no records.
  Future<List<CampaignDetailRecord>> fetchAllCampaignDetails(
    String campaignId, {
    String? campaignName,
  }) async {
    return _fetchCampaignInfoPages(campaignId, campaignName: campaignName, maxPages: 50);
  }

  Future<List<CampaignDetailRecord>> _fetchCampaignInfoPages(
    String campaignId, {
    String? campaignName,
    required int maxPages,
  }) async {
    const pageLimit = 1000;

    Future<List<Map<String, dynamic>>> fetchForKey(String key) async {
      final all = <Map<String, dynamic>>[];
      String? prevPageFirstSig;
      for (var page = 0; page < maxPages; page++) {
        final offset = page * pageLimit;
        try {
          final res = await client
              .get('/users/campaignInfo/${Uri.encodeComponent(key)}/$offset/$pageLimit/null')
              .timeout(const Duration(seconds: 20));
          final raw = _extractList(res);
          if (raw.isEmpty) break;
          final firstSig = '${raw.first['to'] ?? raw.first['data']?['to'] ?? ''}|${raw.first['createdAt'] ?? raw.first['data']?['createdAt'] ?? ''}|${raw.length}';
          if (page > 0 && firstSig == prevPageFirstSig) break;
          prevPageFirstSig = firstSig;
          all.addAll(raw);
          if (raw.length < pageLimit) break;
        } catch (_) {
          break;
        }
      }
      return all;
    }

    var raw = await fetchForKey(campaignId);
    if (raw.isEmpty && campaignName != null && campaignName.isNotEmpty && campaignName != campaignId) {
      raw = await fetchForKey(campaignName);
    }
    if (raw.isEmpty) return [];
    return raw.asMap().entries.map((e) => CampaignDetailRecord.fromJson(e.value, e.key + 1)).toList();
  }

  /// The campaign's report CSV as the server builds it for my.askeva.io's
  /// Download Report (GET /users/exportCampaign?campaignIdof=…), with the
  /// web's columns (including Reply). Tries the campaign id, then its name,
  /// the same keys [fetchAllCampaignDetails] uses. Returns null when the
  /// server gives no CSV with at least one row.
  Future<String?> fetchServerCampaignReportCsv(BroadcastCampaign campaign) async {
    final keys = <String>{campaign.id.trim(), campaign.campaignName.trim()}..removeWhere((k) => k.isEmpty);
    for (final key in keys) {
      try {
        final body = await client.getText('/users/exportCampaign', query: {'campaignIdof': key}).timeout(const Duration(seconds: 60));
        if (isCsvWithRows(body)) return body;
      } catch (_) {}
    }
    return null;
  }

  /// The tab's whole report as the server builds it for my.askeva.io (with
  /// the Reply column): POST /users/globalcampaignreport (Broadcast),
  /// /users/globalapilogsreport (API) or /users/globalschedulecampaignreport
  /// (Schedule), with the campaigns in the date range. Null when the server
  /// gives no CSV with at least one row; the app then builds the CSV itself.
  Future<String?> fetchServerOverallReportCsv({
    required int tab,
    required List<BroadcastCampaign> campaigns,
    required DateTime start,
    required DateTime end,
  }) async {
    final ids = [for (final c in campaigns) if (c.id.trim().isNotEmpty) c.id.trim()];
    if (ids.isEmpty) return null;
    String day(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    final path = switch (tab) {
      1 => '/users/globalapilogsreport',
      2 => '/users/globalschedulecampaignreport',
      _ => '/users/globalcampaignreport',
    };
    try {
      final body = await client.postText(path, body: {
        'startDate': day(start),
        'endDate': day(end),
        'campaignIds': ids,
        'reportType': 'detailed',
      }).timeout(const Duration(seconds: 90));
      if (isCsvWithRows(body)) return body;
    } catch (e) {
      if (kDebugMode) debugPrint('[ReportsRepository] $path failed: $e');
    }
    return null;
  }

  /// True when [body] looks like a CSV (not a JSON error) with a header and
  /// at least one data row.
  static bool isCsvWithRows(String body) {
    final text = body.trim();
    if (text.isEmpty || text.startsWith('{') || text.startsWith('[') || text.startsWith('<')) return false;
    final lines = text.split(RegExp(r'\r?\n')).where((l) => l.trim().isNotEmpty);
    return lines.length >= 2 && lines.first.contains(',');
  }

  /// Fetches per-recipient detail records across all [campaigns] in bounded
  /// batches so overall CSV downloads match the web app's full report.
  Future<List<({BroadcastCampaign campaign, CampaignDetailRecord record})>> fetchOverallReportEntries(
    List<BroadcastCampaign> campaigns, {
    void Function(int completed, int total)? onProgress,
  }) async {
    if (campaigns.isEmpty) return const [];
    final perCampaign = List<List<CampaignDetailRecord>>.filled(campaigns.length, const []);
    var completed = 0;
    const batchSize = 5;

    for (var start = 0; start < campaigns.length; start += batchSize) {
      final end = (start + batchSize).clamp(0, campaigns.length);
      await Future.wait([
        for (var i = start; i < end; i++)
          () async {
            final c = campaigns[i];
            perCampaign[i] = await fetchAllCampaignDetails(c.id, campaignName: c.campaignName);
            completed++;
            onProgress?.call(completed, campaigns.length);
          }(),
      ]);
    }

    final rows = <({BroadcastCampaign campaign, CampaignDetailRecord record})>[];
    for (var i = 0; i < campaigns.length; i++) {
      final c = campaigns[i];
      for (final r in perCampaign[i]) {
        rows.add((campaign: c, record: r));
      }
    }
    return rows;
  }

  /// GET /v1/scheduleChart?startDate=YYYY-MM-DD&endDate=YYYY-MM-DD
  Future<List<BroadcastChartPoint>> fetchScheduleChartData({DateTime? startDate, DateTime? endDate}) async {
    final start = startDate ?? DateTime.now().subtract(const Duration(days: 7));
    final end = endDate ?? DateTime.now();
    final fmt = (DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

    final query = <String, dynamic>{
      'startDate': fmt(start),
      'endDate': fmt(end),
    };

    final paths = [
      '/users/scheduleChart',
      '${ApiConfig.baseUrl}/v1/users/scheduleChart',
      '/scheduleChart',
      '${ApiConfig.baseUrl}/v1/scheduleChart',
      '/users/combinedBroadcastScheduleChart',
      '/templates/scheduleChartData',
    ];

    for (final path in paths) {
      try {
        final res = await client.get(path, query: query).timeout(const Duration(seconds: 10));
        final raw = _extractList(res);
        if (raw.isNotEmpty) {
          final list = raw.map((item) => BroadcastChartPoint.fromJson(item, start.year)).toList();
          return _fillDateRange(rawPoints: list, startDate: start, endDate: end);
        }
      } catch (e) {
        if (kDebugMode) debugPrint('[ReportsRepository] fetchScheduleChartData path $path failed: $e');
      }
    }

    return _fillDateRange(rawPoints: const [], startDate: start, endDate: end);
  }

  /// Returns the set of campaignIds that came from GET
  /// /v1/templates/getSchedules/:offset/:limit/:groups, excluding cancelled
  /// ones — matches the web app's `GetAllSchedules` query exactly (the same
  /// endpoint `fetchScheduleLogs` uses for the Schedule Logs sub-tab).
  Future<Set<String>> _fetchScheduledCampaignIds() async {
    final paths = [
      '/templates/getSchedules/0/1000/',
      '/templates/getSchedules/0/1000',
      '/templates/getSchedules/0/500/',
    ];
    for (final path in paths) {
      try {
        final res = await client.get(path).timeout(const Duration(seconds: 10));
        final raw = _extractList(res);
        if (raw.isNotEmpty) {
          return raw
              .where((m) => (m['status'] ?? '').toString().toLowerCase() != 'cancelled')
              .map((m) => (m['campaignId'] ?? m['_id'] ?? m['id'] ?? '').toString())
              .where((s) => s.isNotEmpty)
              .toSet();
        }
      } catch (e) {
        if (kDebugMode) debugPrint('[ReportsRepository] _fetchScheduledCampaignIds $path failed: $e');
      }
    }
    return {};
  }

  /// "Schedule Reports" on the web app is NOT its own record set — it's the
  /// full campaign list, narrowed down to only the
  /// campaigns that originated from a schedule (GET
  /// /v1/templates/getSchedules/..., excluding cancelled). Reusing the raw
  /// "all campaigns" list without that filter — which is what the old
  /// guessed candidate paths here ended up doing — made this tab show the
  /// exact same data as Broadcast Logs. Like the web, it loads every campaign
  /// and leaves the date range to the screen.
  Future<List<BroadcastCampaign>> fetchScheduleCampaigns() async {
    final scheduledIds = await _fetchScheduledCampaignIds();
    if (scheduledIds.isEmpty) return [];
    final allCampaigns = await _fetchAllCampaigns();
    return allCampaigns.where((c) => _isScheduled(c, scheduledIds)).toList();
  }

  /// Reports › Trigger (Duplicate, Read, Delivered, Replied, Failed): POST
  /// /v1/users/triggerStatus {value, item}, as my.askeva.io's
  /// `triggerStatus` mutation. The reply lists the contacts to send to again.
  Future<ComposeRetrigger> triggerStatus(String campaignId, String value) async {
    final res = await client.post('/users/triggerStatus', body: {'value': value, 'item': campaignId});
    return ComposeRetrigger.fromResponse(res, value: value, campaignId: campaignId);
  }

  /// GET /v1/templates/getSchedules/:offset/:limit/:groups (Matches web app `NP` TemplateApisV2 `GetAllSchedules`)
  Future<List<ScheduleLogItem>> fetchScheduleLogs() async {
    final paths = [
      '/templates/getSchedules/0/100/',
      '/templates/getSchedules/0/100',
      '/templates/getSchedules/0/50/',
      '/templates/getSchedules/0/50',
      '/templates/getSchedules/0/10/',
      '/templates/getSchedules/0/10',
      '/templates/getSchedules',
      '${ApiConfig.baseUrl}/v1/templates/getSchedules/0/100/',
      '${ApiConfig.baseUrl}/v1/templates/getSchedules/0/100',
      '${ApiConfig.baseUrl}/v1/templates/getSchedules/0/10/',
      '${ApiConfig.baseUrl}/v1/templates/getSchedules/0/10',
      '/templates/scheduleLogs',
      '/templates/schedule-logs',
      '/users/scheduleLogs',
      '/users/schedule-logs',
      '/campaigns/schedule-logs',
      '/campaigns?isScheduled=true',
      '/campaigns?type=schedule',
      '/templates/scheduled',
      '/reports/schedule-logs',
      '/reports/scheduleLogs',
    ];

    bool hasApiAnswered = false;

    for (final path in paths) {
      // 1. Try with pagination query params (standard for web API)
      try {
        final res = await client.get(path, query: {'page': '1', 'limit': '100', 'ofset': '0'}).timeout(const Duration(seconds: 8));
        hasApiAnswered = true;
        final raw = _extractList(res);
        if (raw.isNotEmpty) {
          final list = raw.asMap().entries.map((e) => ScheduleLogItem.fromJson(e.value, e.key + 1)).toList();
          list.sort((a, b) {
            final dtA = _parseDate(a.scheduledTime) ?? _parseDate(a.createdAt);
            final dtB = _parseDate(b.scheduledTime) ?? _parseDate(b.createdAt);
            if (dtA != null && dtB != null) return dtB.compareTo(dtA);
            return 0;
          });
          return list;
        }
      } catch (e) {
        if (kDebugMode) debugPrint('[ReportsRepository] fetchScheduleLogs $path (with query) failed: $e');
      }

      // 2. Try raw endpoint path
      try {
        final res = await client.get(path).timeout(const Duration(seconds: 8));
        hasApiAnswered = true;
        final raw = _extractList(res);
        if (raw.isNotEmpty) {
          final list = raw.asMap().entries.map((e) => ScheduleLogItem.fromJson(e.value, e.key + 1)).toList();
          list.sort((a, b) {
            final dtA = _parseDate(a.scheduledTime) ?? _parseDate(a.createdAt);
            final dtB = _parseDate(b.scheduledTime) ?? _parseDate(b.createdAt);
            if (dtA != null && dtB != null) return dtB.compareTo(dtA);
            return 0;
          });
          return list;
        }
      } catch (e) {
        if (kDebugMode) debugPrint('[ReportsRepository] fetchScheduleLogs $path failed: $e');
      }
    }

    // If the backend responded with 200 OK but returned an empty list,
    // honor the real server data — do NOT overwrite with outdated fake mock records!
    if (hasApiAnswered) {
      return <ScheduleLogItem>[];
    }

    return <ScheduleLogItem>[];
  }

  /// Reschedule an item on the AskEva backend (matching web app mutation `reSchedule`)
  Future<void> rescheduleLog(ScheduleLogItem item, String newDateTime, String timezone) async {
    final body = {
      'campaignId': item.campaignName,
      'newDateTime': newDateTime,
      'timeZone': timezone,
    };
    final paths = [
      '/templates/campaign/${item.campaignName}/reschedule',
      '/templates/campaign/${item.id}/reschedule',
      '${ApiConfig.baseUrl}/v1/templates/campaign/${item.campaignName}/reschedule',
      '${ApiConfig.baseUrl}/v1/templates/campaign/${item.id}/reschedule',
    ];
    for (final path in paths) {
      try {
        await client.post(path, body: body);
        return;
      } catch (_) {}
    }
  }

  /// Cancel a scheduled campaign on the AskEva backend (matching web app mutation `cancelSchedule`)
  Future<void> cancelScheduleLog(ScheduleLogItem item) async {
    final body = {
      'campaignId': item.campaignName,
    };
    final paths = [
      '/templates/campaign/${item.campaignName}/cancel',
      '/templates/campaign/${item.id}/cancel',
      '${ApiConfig.baseUrl}/v1/templates/campaign/${item.campaignName}/cancel',
      '${ApiConfig.baseUrl}/v1/templates/campaign/${item.id}/cancel',
    ];
    for (final path in paths) {
      try {
        await client.post(path, body: body);
        return;
      } catch (_) {}
    }
  }

  /// Update Schedule Log item on web backend API
  Future<void> updateScheduleLog(ScheduleLogItem item) async {
    // First try the web app's direct reschedule endpoint
    try {
      await rescheduleLog(item, item.scheduledTime, item.timezone);
    } catch (_) {}

    final bodyData = {
      'id': item.id,
      '_id': item.id,
      'campaignId': item.campaignName,
      'campaignName': item.campaignName,
      'phoneNumber': item.phoneNumber,
      'phone': item.phoneNumber,
      'timezone': item.timezone,
      'scheduledTime': item.scheduledTime,
      'scheduleTime': item.scheduledTime,
      'type': item.type,
      'status': item.status,
      if (session.userId != null && session.userId!.isNotEmpty) 'userId': session.userId,
    };

    final paths = [
      '${ApiConfig.baseUrl}/templates/scheduleLogs/update',
      '${ApiConfig.baseUrl}/templates/scheduleLogs/${item.id}',
      '${ApiConfig.baseUrl}/v1/templates/scheduleLogs/update',
      '${ApiConfig.baseUrl}/v1/templates/scheduleLogs/${item.id}',
      '/templates/scheduleLogs/update',
      '/templates/scheduleLogs/${item.id}',
      '/templates/schedule-logs/update',
      '/templates/schedule-logs/${item.id}',
      '/templates/scheduleLogs',
      '/templates/schedule-logs',
    ];

    for (final path in paths) {
      try {
        await client.put(path, body: bodyData);
      } catch (_) {}
      try {
        await client.post(path, body: bodyData);
      } catch (_) {}
    }
  }

  static String _csvCell(Object? v) {
    final s = (v ?? '').toString();
    return '"${s.replaceAll('"', '""')}"';
  }

  /// Splits a contact number into `(countryCode, mobileNumber)` for report CSVs.
  static (String, String) splitReportPhone(
    String contactNumber, {
    String explicitCc = '',
    String explicitMobile = '',
  }) {
    final ccClean = explicitCc.replaceAll(RegExp(r'\D'), '');
    final mobClean = explicitMobile.replaceAll(RegExp(r'\D'), '');
    final fullDigits = contactNumber.replaceAll(RegExp(r'\D'), '');

    if (ccClean.isNotEmpty && mobClean.isNotEmpty) {
      return (ccClean, mobClean);
    }
    if (ccClean.isNotEmpty && fullDigits.isNotEmpty) {
      final mob = (fullDigits.startsWith(ccClean) && fullDigits.length > ccClean.length)
          ? fullDigits.substring(ccClean.length)
          : fullDigits;
      return (ccClean, mob);
    }
    if (fullDigits.startsWith('91') && fullDigits.length == 12) {
      return ('91', fullDigits.substring(2));
    }
    if (fullDigits.startsWith('1') && fullDigits.length == 11) {
      return ('1', fullDigits.substring(1));
    }
    if (fullDigits.length > 10) {
      final splitAt = fullDigits.length - 10;
      return (fullDigits.substring(0, splitAt), fullDigits.substring(splitAt));
    }
    return ('', fullDigits.isNotEmpty ? fullDigits : contactNumber.trim());
  }

  String _formatReportTimestamp(String raw) {
    final dt = _parseDate(raw);
    if (dt == null) return raw;
    final local = dt.isUtc ? dt.toLocal() : dt;
    String two(int n) => n.toString().padLeft(2, '0');
    final h12 = local.hour % 12 == 0 ? 12 : local.hour % 12;
    return '${two(local.day)}/${two(local.month)}/${local.year} ${two(h12)}:${two(local.minute)} ${local.hour < 12 ? 'AM' : 'PM'}';
  }

  /// Export CSV string matching the web app's overall per-recipient report
  /// (`BroadcastReport - ...`): WABA Number, Template Category/Name, Contact
  /// Number, Country Code, Mobile Number, Campaign Id, Published Time, Status, Reason.
  String generateOverallCsvReport(
    List<({BroadcastCampaign campaign, CampaignDetailRecord record})> rows, {
    String? defaultWabaNumber,
  }) {
    final profileWaba = (defaultWabaNumber ??
            session.profile?['business_whatsapp'] ??
            session.profile?['businessWhatsapp'] ??
            session.profile?['wabaNumber'] ??
            session.profile?['phone'] ??
            '')
        .toString()
        .trim();

    final buffer = StringBuffer();
    buffer.writeln(
      'S. No,WABA Number,Template Category,Template Name,Contact Number,Country Code,Mobile Number,Campaign Id,Published Time,Status,Reason,Reply',
    );
    for (var i = 0; i < rows.length; i++) {
      final c = rows[i].campaign;
      final r = rows[i].record;
      final waba = r.wabaNumber.isNotEmpty
          ? r.wabaNumber
          : (c.wabaNumber.isNotEmpty ? c.wabaNumber : profileWaba);
      final category = r.templateCategory.isNotEmpty ? r.templateCategory : c.templateCategory;
      final tplName = r.templateName.isNotEmpty ? r.templateName : c.templateName;
      final contact = r.mobileNumber;
      final (cc, mobile) = splitReportPhone(
        contact,
        explicitCc: r.countryCode,
        explicitMobile: r.mobileOnly,
      );
      final rawTime = r.publishDate.isNotEmpty ? r.publishDate : c.publishedTime;
      final published = _formatReportTimestamp(rawTime);

      buffer.writeln([
        i + 1,
        _csvCell(waba),
        _csvCell(category),
        _csvCell(tplName),
        _csvCell(contact),
        _csvCell(cc),
        _csvCell(mobile),
        _csvCell(c.campaignName),
        _csvCell(published),
        _csvCell(r.reportStatus),
        _csvCell(r.reason),
        _csvCell(r.replyText),
      ].join(','));
    }
    return buffer.toString();
  }

  /// Export CSV string for Broadcast Reports (summary fallback)
  String generateCsvReport(List<BroadcastCampaign> campaigns) {
    final buffer = StringBuffer();
    buffer.writeln('S.No,Campaign Name,Published Time,Submitted,Failed Users,Sent,Delivered,Read,Replied,Status');
    for (var i = 0; i < campaigns.length; i++) {
      final c = campaigns[i];
      buffer.writeln('${i + 1},${_csvCell(c.campaignName)},${_csvCell(c.publishedTime)},${c.submitted},${c.failedUsers},${c.sent},${c.delivered},${c.read},${c.replied},${_csvCell(c.status)}');
    }
    return buffer.toString();
  }

  /// Per-contact log of one campaign, matching the web app's Download Report
  /// columns (`S. No`, `WABA Number`, `Template Category`, `Template Name`,
  /// `Contact Number`, `Country Code`, `Mobile Number`, `Campaign Id`,
  /// `Published Time`, `Status`, `Reason`).
  String generateDetailCsvReport(
    List<CampaignDetailRecord> records, {
    BroadcastCampaign? campaign,
  }) {
    final parent = campaign ??
        BroadcastCampaign(
          id: '',
          campaignName: '',
          publishedTime: '',
          submitted: records.length,
          failedUsers: 0,
          sent: 0,
          delivered: 0,
          read: 0,
          replied: 0,
          status: '',
        );
    return generateOverallCsvReport([
      for (final r in records) (campaign: parent, record: r),
    ]);
  }
}

class ScheduleLogItem {
  final String id;
  final String campaignName;
  final String phoneNumber;
  final String timezone;
  final String scheduledTime;
  final String createdAt;
  final String type;
  final String status;
  final String csvFileName;
  final String csvFileUrl;
  final int totalContacts;
  final String body;
  final String method; // 'csv' | 'group' | '' (single recipient)
  final List<String> groups;

  ScheduleLogItem({
    required this.id,
    required this.campaignName,
    this.phoneNumber = '919840272300',
    this.timezone = 'Asia/Kolkata (India)',
    required this.scheduledTime,
    required this.createdAt,
    this.type = 'template',
    required this.status,
    this.csvFileName = '',
    this.csvFileUrl = '',
    this.totalContacts = 0,
    this.body = '',
    this.method = '',
    this.groups = const [],
  });

  factory ScheduleLogItem.fromJson(Map<String, dynamic> json, [int index = 1]) {
    final scheduleDetails = json['scheduleDetails'] is Map ? json['scheduleDetails'] as Map : null;
    final idStr = (json['_id'] ?? json['id'] ?? json['campaignId'] ?? '$index').toString().trim();

    String nameOf(dynamic v) {
      if (v == null) return '';
      if (v is Map) {
        return (v['campaignName'] ?? v['campaign_name'] ?? v['name'] ?? v['campaignId'] ?? v['title'] ?? '').toString().trim();
      }
      final s = v.toString().trim();
      return (s == 'null' || s == 'undefined') ? '' : s;
    }

    // In web app, the table column is { title: "Campaign Name", dataIndex: "campaignId" }
    String rawName = [
      nameOf(json['campaignId']),
      nameOf(json['campaignName']),
      nameOf(json['campaign_name']),
      nameOf(json['name']),
      nameOf(json['campaign']),
      nameOf(json['templateName']),
      nameOf(json['template_name']),
      nameOf(json['broadcastName']),
      nameOf(json['broadcast_name']),
      nameOf(json['title']),
      nameOf(json['subject']),
      nameOf(json['label']),
    ].firstWhere((s) => s.isNotEmpty, orElse: () => '');

    String parsedName = rawName;
    if (parsedName.startsWith('{') && parsedName.contains('campaignId:')) {
      final m = RegExp(r'campaignId:\s*([^\},]+)').firstMatch(parsedName);
      if (m != null) parsedName = m.group(1)?.trim() ?? parsedName;
    }

    if (parsedName.isEmpty || parsedName == 'null' || parsedName == 'undefined') {
      if (idStr.isNotEmpty && (idStr.contains('-') || idStr.toLowerCase().contains('send') || idStr.toLowerCase().contains('camp'))) {
        parsedName = idStr;
      } else if (idStr.length >= 5 && !idStr.startsWith('s') && RegExp(r'^\d+$').hasMatch(idStr)) {
        parsedName = 'CAMP-${idStr.substring(idStr.length - 5).toUpperCase()}';
      } else if (idStr.isNotEmpty) {
        parsedName = idStr;
      } else {
        parsedName = 'CAMP-$index';
      }
    }

    String fmtDate(dynamic raw) {
      if (raw == null) return '';
      final s = raw.toString().trim();
      if (s.isEmpty || s == 'null') return '';
      final dt = DateTime.tryParse(s);
      if (dt != null) {
        final local = dt.toLocal();
        final dd = local.day.toString().padLeft(2, '0');
        final mm = local.month.toString().padLeft(2, '0');
        final yyyy = local.year;
        final hour12 = local.hour % 12 == 0 ? 12 : local.hour % 12;
        final hh = hour12.toString().padLeft(2, '0');
        final min = local.minute.toString().padLeft(2, '0');
        final amPm = local.hour >= 12 ? 'PM' : 'AM';
        return '$dd/$mm/$yyyy $hh:$min $amPm';
      }
      return s;
    }

    final rawScheduled = scheduleDetails?['scheduledAt'] ??
        json['scheduledTime'] ??
        json['scheduleTime'] ??
        json['scheduledAt'] ??
        json['time'] ??
        json['scheduleDate'];
    final rawCreated = json['createdAt'] ?? json['created_at'] ?? json['date'] ?? json['publishedTime'];
    final rawTimezone = scheduleDetails?['timeZone'] ??
        json['scheduledTimeZone'] ??
        json['timezone'] ??
        json['tz'] ??
        'Asia/Kolkata (India)';

    final rawPhone = json['data'] is Map
        ? (json['data']['to'] ?? json['data']['phoneNumber'] ?? json['data']['phone'] ?? json['data']['mobile'])
        : (json['phoneNumber'] ?? json['userNumber'] ?? json['phone'] ?? json['mobile'] ?? json['to'] ?? json['toNumber']);

    final rawStatus = (json['status'] ?? json['state'] ?? 'Scheduled').toString().trim();
    String normalizedStatus = rawStatus;
    final lowerStatus = rawStatus.toLowerCase();
    if (lowerStatus == 'sent' || lowerStatus == 'completed' || lowerStatus == 'success' || lowerStatus == 'done') {
      normalizedStatus = 'Sent';
    } else if (lowerStatus == 'scheduled' || lowerStatus == 'pending' || lowerStatus == 'in progress' || lowerStatus == 'queued') {
      normalizedStatus = 'Scheduled';
    } else if (lowerStatus == 'cancelled' || lowerStatus == 'canceled') {
      normalizedStatus = 'Cancelled';
    } else if (lowerStatus == 'failed' || lowerStatus == 'error') {
      normalizedStatus = 'Failed';
    }

    // The web client (app.askeva.net) reads the CSV/group/body/contact-count
    // fields from a nested `request` object, not top-level or `data` — e.g.
    // `request.csv` (a stored path, displayed as just the text after the
    // last "-"), `request.totalValidContacts`, `request.template.message`.
    // `method` ("csv" | "group" | otherwise a single number) decides which
    // of CSV File / Group / Phone Number the web shows in that row.
    final request = json['request'] is Map ? (json['request'] as Map).cast<String, dynamic>() : null;
    final template = request?['template'] is Map ? (request!['template'] as Map).cast<String, dynamic>() : null;
    final rawMethod = (json['method'] ?? '').toString().trim().toLowerCase();

    final rawCsvPath = (request?['csv'] ?? json['csv'])?.toString() ?? '';
    final csvDisplayName = rawCsvPath.isNotEmpty ? rawCsvPath.split('-').last : '';
    final rawCsvUrl = (json['data'] is Map
            ? (json['data']['csvFileUrl'] ?? json['data']['fileUrl'] ?? json['data']['csvUrl'])
            : null) ??
        json['csvFileUrl'] ??
        json['fileUrl'] ??
        json['csvUrl'] ??
        json['url'];

    final rawTotalContacts = request?['totalValidContacts'] ??
        (json['data'] is Map ? (json['data']['totalContacts'] ?? json['data']['contactCount']) : null) ??
        json['totalContacts'] ??
        json['contactCount'] ??
        json['recipientCount'];

    final rawBody = template?['message'] ??
        (json['data'] is Map ? (json['data']['body'] ?? json['data']['message']) : null) ??
        json['body'] ??
        json['message'];

    final rawType = (json['data'] is Map ? json['data']['type'] : null) ?? template?['type'] ?? json['type'];
    final rawGroups = request?['groups'];
    final groupsList = rawGroups is List ? rawGroups.map((g) => g.toString()).where((g) => g.isNotEmpty).toList() : <String>[];

    return ScheduleLogItem(
      id: idStr,
      campaignName: parsedName,
      phoneNumber: (rawPhone ?? '919840272300').toString(),
      timezone: rawTimezone.toString(),
      scheduledTime: fmtDate(rawScheduled).isNotEmpty ? fmtDate(rawScheduled) : (rawScheduled?.toString() ?? '20/07/2026 10:25 AM'),
      createdAt: fmtDate(rawCreated).isNotEmpty ? fmtDate(rawCreated) : (rawCreated?.toString() ?? '20/07/2026 10:23 AM'),
      type: (rawType ?? 'template').toString(),
      status: normalizedStatus,
      method: rawMethod,
      groups: groupsList,
      csvFileName: csvDisplayName,
      csvFileUrl: (rawCsvUrl ?? '').toString().trim(),
      totalContacts: (rawTotalContacts is num) ? rawTotalContacts.toInt() : (int.tryParse(rawTotalContacts?.toString() ?? '') ?? 0),
      body: (rawBody ?? '').toString().trim(),
    );
  }
}
