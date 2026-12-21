import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../data/models.dart';
import '../utils/text_sanitize.dart';

/// A JSON number that may arrive as a number or as text ("11000", "0") —
/// the web reads these with parseFloat, so both shapes occur.
double? _jsonNum(dynamic v) => v is num ? v.toDouble() : double.tryParse('${v ?? ''}'.trim());

/// Formats a mobile number string as continuous digits without '+' or spaces.
/// Structure example: "919944446953"
String formatCleanMobileNumber(String raw) {
  var digits = raw.replaceAll(RegExp(r'\D'), '');
  if (digits.isEmpty) return '';
  if (digits.startsWith('9191') && digits.length >= 12) {
    digits = digits.substring(4);
  } else if (digits.startsWith('91') && digits.length >= 11 && digits.length <= 13) {
    digits = digits.substring(2);
  }
  if (digits.length == 10) {
    return '91$digits';
  }
  return digits;
}

/// Maps a backend status string to the app's [LeadStatus] enum.
LeadStatus leadStatusFromString(String? s) {
  final v = (s ?? '').toLowerCase();
  if (v.contains('hot')) return LeadStatus.hot;
  if (v.contains('warm')) return LeadStatus.warm;
  if (v.contains('convert') || v.contains('customer')) return LeadStatus.converted;
  if (v.contains('cold')) return LeadStatus.cold;
  return LeadStatus.newLead; // "New Lead", "Invalid", or unknown
}

const _avatarPalette = [
  Color(0xFFF2542D),
  Color(0xFF3B82F6),
  Color(0xFFE0A106),
  Color(0xFF3BA4DD),
  Color(0xFF2BA84A),
  Color(0xFF7C5CFF),
  Color(0xFFE5499A),
  Color(0xFF22B0E8),
];

Color avatarColorFor(String seed) {
  if (seed.isEmpty) return _avatarPalette[0];
  return _avatarPalette[seed.codeUnits.fold(0, (a, b) => a + b) % _avatarPalette.length];
}

/// A lead as returned by GET /v1/lead-configuration/leads.
class LeadDto {
  final String id;
  final String name;
  final String email;
  final String mobile;
  final String company;
  final String statusRaw;
  final String source;
  final String? assignedTo;
  final DateTime? createdAt;
  final String position;
  final String countryCode;
  final String address;
  final String city;
  final String country;
  final String website;
  final double? value;
  final List<String> tags;
  final String description;
  final Map<String, dynamic>? rawJson;

  LeadDto({
    required this.id,
    required this.name,
    required this.email,
    required this.mobile,
    required this.company,
    required this.statusRaw,
    required this.source,
    this.assignedTo,
    this.createdAt,
    this.position = '',
    this.countryCode = '',
    this.address = '',
    this.city = '',
    this.country = '',
    this.website = '',
    this.value,
    this.tags = const [],
    this.description = '',
    this.rawJson,
  });

  static String _companyName(dynamic c) {
    if (c == null) return '';
    if (c is String) return c;
    if (c is Map) return (c['name'] ?? c['company'] ?? '').toString();
    return c.toString();
  }

  static String _parseId(dynamic val) {
    if (val == null) return '';
    if (val is String) return val;
    if (val is Map) {
      if (val['\$oid'] != null) return val['\$oid'].toString();
    }
    return val.toString();
  }

  static String _assigned(dynamic a) {
    if (a == null) return '';
    if (a is String) return a;
    if (a is Map) return (a['name'] ?? a['email'] ?? '').toString();
    return '';
  }

  factory LeadDto.fromJson(Map<String, dynamic> j) {
    return LeadDto(
      id: _parseId(j['_id'] ?? j['id']),
      name: (j['name'] ?? '').toString().trim(),
      email: (j['email'] ?? '').toString(),
      mobile: (j['mobile'] ?? j['fullMobile'] ?? '').toString(),
      company: _companyName(j['company']),
      statusRaw: (j['status'] ?? 'New').toString(),
      source: (j['source'] ?? '').toString(),
      assignedTo: _assigned(j['assignedTo'] ?? j['assigned']).isEmpty ? null : _assigned(j['assignedTo'] ?? j['assigned']),
      createdAt: DateTime.tryParse((j['createdAt'] ?? '').toString()),
      position: (j['position'] ?? '').toString(),
      countryCode: (j['countryCode'] ?? '').toString(),
      address: (j['address'] ?? '').toString(),
      city: (j['city'] ?? '').toString(),
      country: (j['country'] ?? '').toString(),
      website: (j['website'] ?? '').toString(),
      value: (j['value'] ?? j['leadValue']) != null ? double.tryParse((j['value'] ?? j['leadValue']).toString()) : null,
      tags: (j['tags'] is List) ? (j['tags'] as List).map((e) => e.toString()).toList() : const [],
      description: (j['description'] ?? '').toString(),
      rawJson: j,
    );
  }

  LeadStatus get status => leadStatusFromString(statusRaw);

  bool get isConverted => (rawJson?['isConverted'] == true) || 
      statusRaw.toLowerCase() == 'converted' || 
      statusRaw.toLowerCase() == 'customer' || 
      status == LeadStatus.converted;

  DateTime? get conversionDate {
    final dateStr = rawJson?['conversionDate'];
    return dateStr != null ? DateTime.tryParse(dateStr.toString()) : null;
  }

  /// Adapts to the UI [Lead] model used by the lead cards.
  Lead toUiLead() {
    final displayName = name.isEmpty ? (mobile.isEmpty ? 'Unknown' : mobile) : name;
    final meta = [
      if (company.isNotEmpty) company,
      if (mobile.isNotEmpty) mobile else if (email.isNotEmpty) email,
    ].join(' · ');
    return Lead(
      name: displayName,
      meta: meta.isEmpty ? (source.isEmpty ? 'Lead' : source) : meta,
      phone: mobile,
      status: status,
      avatarColor: avatarColorFor(displayName),
      source: source,
    );
  }
}

class LeadsPage {
  final List<LeadDto> leads;
  final int total;
  LeadsPage(this.leads, this.total);
}

class AnalyticsOverviewDto {
  final int hotLeads;
  final int customers;
  final double conversionRate;
  final double achievedValue;
  final double totalValue;
  final int totalLeads;

  AnalyticsOverviewDto({
    required this.hotLeads,
    required this.customers,
    required this.conversionRate,
    required this.achievedValue,
    required this.totalValue,
    required this.totalLeads,
  });

  factory AnalyticsOverviewDto.fromJson(Map<String, dynamic> j) {
    final rawAchieved = j['achievedValue'] ?? j['achieved_value'] ?? j['convertedValue'] ?? j['converted_value'];
    final rawTotal = j['totalValue'] ?? j['total_value'] ?? j['value'];
    return AnalyticsOverviewDto(
      hotLeads: (j['hotLeads'] as num?)?.toInt() ?? 0,
      customers: (j['customers'] as num?)?.toInt() ?? 0,
      conversionRate: (j['conversionRate'] as num?)?.toDouble() ?? 0.0,
      achievedValue: rawAchieved != null ? (double.tryParse(rawAchieved.toString()) ?? 0.0) : 0.0,
      totalValue: rawTotal != null ? (double.tryParse(rawTotal.toString()) ?? 0.0) : 0.0,
      totalLeads: (j['totalLeads'] as num?)?.toInt() ?? 0,
    );
  }
}

class SourcePerformanceDto {
  final String source;
  final int leads;
  final double conversionRate;

  SourcePerformanceDto({required this.source, required this.leads, this.conversionRate = 0.0});

  factory SourcePerformanceDto.fromJson(Map<String, dynamic> j) {
    return SourcePerformanceDto(
      source: (j['source'] ?? '').toString(),
      leads: (j['leads'] as num?)?.toInt() ?? 0,
      conversionRate: (j['conversionRate'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

class EmployeePerformanceDto {
  final String employee;
  final int leads;
  final int converted;
  final double conversionRate;
  final double value;
  final int newLead;
  final int hot;
  final int warm;
  final int cold;

  EmployeePerformanceDto({
    required this.employee,
    required this.leads,
    required this.converted,
    required this.conversionRate,
    required this.value,
    required this.newLead,
    required this.hot,
    required this.warm,
    required this.cold,
  });

  factory EmployeePerformanceDto.fromJson(Map<String, dynamic> j) {
    return EmployeePerformanceDto(
      employee: (j['employee'] ?? '').toString(),
      leads: (j['leads'] as num?)?.toInt() ?? 0,
      converted: (j['converted'] as num?)?.toInt() ?? 0,
      conversionRate: (j['conversionRate'] as num?)?.toDouble() ?? 0.0,
      value: (j['value'] as num?)?.toDouble() ?? 0.0,
      newLead: (j['newLead'] ?? j['new'] ?? 0) is num ? ((j['newLead'] ?? j['new'] ?? 0) as num).toInt() : 0,
      hot: (j['hot'] as num?)?.toInt() ?? 0,
      warm: (j['warm'] as num?)?.toInt() ?? 0,
      cold: (j['cold'] as num?)?.toInt() ?? 0,
    );
  }
}

/// One row of the dashboard's `companyAnalytics` (Company Analytics and
/// Detailed Company Performance on my.askeva.io).
class CompanyPerformanceDto {
  final String company;
  final int leads;
  final int converted;
  final double conversionRate;
  final double value;
  final int agentCount;
  final int sourceCount;
  final double avgValue;
  final List<String> assignedAgents;

  CompanyPerformanceDto({
    required this.company,
    required this.leads,
    required this.converted,
    required this.conversionRate,
    required this.value,
    required this.agentCount,
    this.sourceCount = 0,
    this.avgValue = 0,
    this.assignedAgents = const [],
  });

  factory CompanyPerformanceDto.fromJson(Map<String, dynamic> j) {
    num n(dynamic v) => v is num ? v : num.tryParse('${v ?? ''}') ?? 0;
    final agents = j['assignedAgents'];
    return CompanyPerformanceDto(
      company: (j['company'] ?? '').toString(),
      leads: n(j['leads']).toInt(),
      converted: n(j['converted']).toInt(),
      conversionRate: n(j['conversionRate']).toDouble(),
      value: n(j['value']).toDouble(),
      agentCount: n(j['agentCount']).toInt(),
      sourceCount: n(j['sourceCount']).toInt(),
      avgValue: n(j['avgValue']).toDouble(),
      assignedAgents: agents is List ? agents.map((a) => '$a'.trim()).where((a) => a.isNotEmpty).toList() : const [],
    );
  }
}

class TrendPointDto {
  final String date;
  final int leads;

  TrendPointDto({required this.date, required this.leads});

  factory TrendPointDto.fromJson(Map<String, dynamic> j) {
    return TrendPointDto(
      date: (j['date'] ?? '').toString(),
      leads: (j['leads'] as num?)?.toInt() ?? 0,
    );
  }
}

class FunnelPointDto {
  final String name;
  final int value;

  FunnelPointDto({required this.name, required this.value});

  factory FunnelPointDto.fromJson(Map<String, dynamic> j) {
    return FunnelPointDto(
      name: (j['name'] ?? '').toString(),
      value: (j['value'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Dashboard analytics from GET /v1/lead-configuration/dashboard/analytics.
class AnalyticsDto {
  final int totalLeads;
  final Map<String, int> statusCounts; // raw status name -> count
  final List<SourcePerformanceDto> sourcePerformance;
  final List<EmployeePerformanceDto> employeePerformance;
  final List<CompanyPerformanceDto> companyPerformance;
  final List<TrendPointDto> monthlyTrend;
  final List<FunnelPointDto> funnelData;
  final AnalyticsOverviewDto overview;

  AnalyticsDto({
    required this.totalLeads,
    required this.statusCounts,
    required this.sourcePerformance,
    required this.employeePerformance,
    required this.companyPerformance,
    required this.monthlyTrend,
    required this.funnelData,
    required this.overview,
  });

  factory AnalyticsDto.fromJson(Map<String, dynamic> data) {
    final overviewRaw = (data['overview'] as Map?)?.cast<String, dynamic>() ?? {};
    final counts = (data['statusCounts'] as Map?)?.cast<String, dynamic>() ?? {};
    final srcRaw = (data['sourcePerformance'] as List?) ?? [];
    final empRaw = (data['employeePerformance'] as List?) ?? [];
    final compRaw = (data['companyAnalytics'] as List?) ?? [];
    final trendRaw = (data['monthlyTrend'] as List?) ?? [];
    final funnelRaw = (data['funnelData'] as List?) ?? [];

    return AnalyticsDto(
      totalLeads: (overviewRaw['totalLeads'] ?? counts.values.fold<int>(0, (a, b) => a + (b as num).toInt())) is num
          ? ((overviewRaw['totalLeads'] ?? 0) as num).toInt()
          : 0,
      statusCounts: counts.map((k, v) => MapEntry(k, (v as num).toInt())),
      sourcePerformance: srcRaw.whereType<Map>().map((m) => SourcePerformanceDto.fromJson(m.cast<String, dynamic>())).toList(),
      employeePerformance: empRaw.whereType<Map>().map((m) => EmployeePerformanceDto.fromJson(m.cast<String, dynamic>())).toList(),
      companyPerformance: compRaw.whereType<Map>().map((m) => CompanyPerformanceDto.fromJson(m.cast<String, dynamic>())).toList(),
      monthlyTrend: trendRaw.whereType<Map>().map((m) => TrendPointDto.fromJson(m.cast<String, dynamic>())).toList(),
      funnelData: funnelRaw.whereType<Map>().map((m) => FunnelPointDto.fromJson(m.cast<String, dynamic>())).toList(),
      overview: AnalyticsOverviewDto.fromJson(overviewRaw),
    );
  }

  int statusFor(LeadStatus s) {
    var total = 0;
    statusCounts.forEach((k, v) {
      if (leadStatusFromString(k) == s) total += v;
    });
    return total;
  }
}

/// A WhatsApp chat room from GET /v1/chat/session/...
/// A chat label (name + color) as managed on my.askeva.io Live Chat.
class ChatLabelDto {
  final String id;
  final String name;
  final String color; // hex string like '#22C55E' or a named color

  ChatLabelDto({required this.id, required this.name, required this.color});

  factory ChatLabelDto.fromJson(Map<String, dynamic> j) {
    return ChatLabelDto(
      id: (j['_id'] ?? j['id'] ?? j['labelId'] ?? j['name'] ?? '').toString(),
      name: (j['name'] ?? j['label'] ?? j['title'] ?? j['labelName'] ?? '').toString().trim(),
      color: (j['color'] ?? j['colour'] ?? j['labelColor'] ?? j['hex'] ?? '').toString().trim(),
    );
  }

  Map<String, dynamic> toJson() => {'_id': id, 'name': name, 'color': color};
}

class ChatRoomDto {
  final String userNumber;
  final String userName;
  final String lastMsg;
  final int unread;
  final DateTime? updatedAt;
  final bool intervene;
  final bool lastMessageRead;
  final List<String> tags;
  final List<String> labels; // assigned label names or ids
  final bool isProspect;
  final bool isHistory;

  ChatRoomDto({
    required this.userNumber,
    required this.userName,
    required this.lastMsg,
    required this.unread,
    this.updatedAt,
    this.intervene = false,
    this.lastMessageRead = true,
    this.tags = const [],
    this.labels = const [],
    this.isProspect = false,
    this.isHistory = false,
  });

  factory ChatRoomDto.fromJson(Map<String, dynamic> j) {
    final session = (j['session'] is Map) ? (j['session'] as Map).cast<String, dynamic>() : null;
    final contact = (j['contact'] is Map) ? (j['contact'] as Map).cast<String, dynamic>() : null;
    final tagsRaw = j['tags'] ?? contact?['tags'] ?? session?['tags'] ?? [];
    final leadStatusStr = (j['leadStatus'] ?? contact?['leadStatus'] ?? session?['leadStatus'] ?? j['status'] ?? contact?['status'] ?? '').toString().toLowerCase();
    final typeStr = (j['type'] ?? contact?['type'] ?? '').toString().toLowerCase();
    final isProspectVal = j['isProspect'] == true || 
                          j['isProspect'] == 'true' ||
                          j['isProspect'] == 1 ||
                          j['prospect'] == true || 
                          j['prospect'] == 'true' ||
                          j['prospect'] == 1 ||
                          contact?['isProspect'] == true || 
                          contact?['isProspect'] == 'true' ||
                          contact?['prospect'] == true ||
                          leadStatusStr.contains('prospect') ||
                          leadStatusStr.contains('lead') ||
                          typeStr.contains('prospect') ||
                          typeStr.contains('lead');

    final statusStr = (j['status'] ?? session?['status'] ?? '').toString().toLowerCase();
    final isHistVal = j['isHistory'] == true ||
                      j['history'] == true ||
                      statusStr == 'history' ||
                      statusStr == 'closed' ||
                      statusStr == 'expired' ||
                      j['closed'] == true ||
                      j['sessionClosed'] == true ||
                      session?['isHistory'] == true;

    final rawNumber = (j['userNumber'] ?? j['contactNumber'] ?? j['number'] ?? j['user_number'] ?? j['phone'] ?? contact?['number'] ?? j['id'] ?? '').toString();
    final cleanNumber = rawNumber.split('@').first.replaceAll(RegExp(r'[^\d+]'), '').trim();

    final rawName = (j['userName'] ?? j['name'] ?? j['profileName'] ?? j['contactName'] ?? contact?['name'] ?? session?['userName'] ?? j['fullName'] ?? '').toString().trim();
    final lowerName = rawName.toLowerCase();
    final isUnknown = rawName.isEmpty || lowerName == 'unknown' || lowerName.startsWith('unknown') || lowerName.contains('unknown');
    final displayName = isUnknown ? (cleanNumber.isNotEmpty ? cleanNumber : 'Unknown') : rawName;

    final rawMsgField = j['lastMsg'] ?? j['lastMessage'] ?? j['message'] ?? j['body'] ?? session?['lastMessage'] ?? session?['lastMsg'];
    String rawMsg = '';
    Map<String, dynamic>? lastMessageObj;
    if (rawMsgField is Map) {
      lastMessageObj = rawMsgField.cast<String, dynamic>();
      rawMsg = (lastMessageObj['text'] ??
              lastMessageObj['body'] ??
              lastMessageObj['message'] ??
              (lastMessageObj['data'] is Map ? lastMessageObj['data']['text'] : null) ??
              '')
          .toString();
    } else if (j['lastMessage'] is Map) {
      lastMessageObj = (j['lastMessage'] as Map).cast<String, dynamic>();
      rawMsg = (lastMessageObj['text'] ??
              lastMessageObj['body'] ??
              lastMessageObj['message'] ??
              (lastMessageObj['data'] is Map ? lastMessageObj['data']['text'] : null) ??
              '')
          .toString();
    } else {
      rawMsg = (rawMsgField ?? '').toString();
    }

    // The chat list sends the last message's time as lastMessageTime (what
    // my.askeva.io shows beside each chat).
    final rawTime = j['lastMessageTime'] ?? j['lastMsgTime'] ?? session?['lastMessageTime'] ?? lastMessageObj?['timestamp'] ?? lastMessageObj?['createdAt'] ??
        j['updatedAt'] ?? j['createdAt'] ?? j['time'] ?? j['timestamp'] ?? j['date'] ?? session?['updatedAt'] ?? session?['lastMsgTime'] ?? session?['createdAt'];
    final parsedTime = _parseFlexibleDate(rawTime);

    // 1. Comprehensive unread count extraction from all backend schema variations
    final dynamic rawUnread = j['unreadCount'] ??
        j['unread_count'] ??
        j['unReadCount'] ??
        j['unread'] ??
        j['unreadMessages'] ??
        j['unread_messages'] ??
        session?['unreadCount'] ??
        session?['unread_count'] ??
        session?['unReadCount'] ??
        session?['unread'] ??
        session?['unreadMessages'] ??
        session?['unread_messages'] ??
        contact?['unreadCount'] ??
        contact?['unread_count'] ??
        contact?['unReadCount'] ??
        contact?['unread'] ??
        (j['count'] is num ? j['count'] : null);

    int parsedUnread = 0;
    if (rawUnread is num) {
      parsedUnread = rawUnread.toInt();
    } else if (rawUnread is bool) {
      parsedUnread = rawUnread ? 1 : 0;
    } else if (rawUnread != null) {
      parsedUnread = int.tryParse(rawUnread.toString()) ?? 0;
    }

    // 2. Comprehensive read/unread flag inspection
    final dynamic rawReadFlag = j['lastMessageRead'] ??
        session?['lastMessageRead'] ??
        contact?['lastMessageRead'] ??
        j['isRead'] ??
        session?['isRead'] ??
        contact?['isRead'] ??
        j['read'] ??
        session?['read'] ??
        contact?['read'];

    bool hasUnreadFlag = false;
    if (rawReadFlag != null) {
      if (rawReadFlag == false || rawReadFlag == 0 || rawReadFlag == 'false') {
        hasUnreadFlag = true;
      }
    }

    if (j['hasUnread'] == true ||
        session?['hasUnread'] == true ||
        contact?['hasUnread'] == true ||
        j['has_unread'] == true ||
        session?['has_unread'] == true) {
      hasUnreadFlag = true;
    }

    if (statusStr == 'unread') {
      hasUnreadFlag = true;
    }

    if (lastMessageObj != null) {
      final msgRead = lastMessageObj['isRead'] ?? lastMessageObj['read'] ?? lastMessageObj['lastMessageRead'];
      if (msgRead == false || msgRead == 0 || msgRead == 'false') {
        hasUnreadFlag = true;
      }
      final msgStatus = (lastMessageObj['status'] ?? '').toString().toLowerCase();
      if (msgStatus == 'unread') {
        hasUnreadFlag = true;
      }
      final msgUnread = lastMessageObj['unread'] ?? lastMessageObj['unreadCount'] ?? lastMessageObj['unReadCount'];
      if (msgUnread == true || (msgUnread is num && msgUnread > 0)) {
        hasUnreadFlag = true;
        if (parsedUnread <= 0 && msgUnread is num) {
          parsedUnread = msgUnread.toInt();
        }
      }
    }

    if (hasUnreadFlag && parsedUnread <= 0) {
      parsedUnread = 1;
    }

    final bool finalIsRead = (parsedUnread == 0 && !hasUnreadFlag);

    final parsedTags = (tagsRaw is List)
        ? tagsRaw.map((e) => e.toString()).toList()
        : const <String>[];

    // Labels can arrive as plain strings (names/ids) or as {name, color} maps.
    final labelsRaw = j['labels'] ?? j['label'] ?? contact?['labels'] ?? session?['labels'];
    final parsedLabels = <String>[];
    if (labelsRaw is List) {
      for (final l in labelsRaw) {
        if (l is Map) {
          final v = (l['name'] ?? l['label'] ?? l['title'] ?? l['_id'] ?? l['id'] ?? '').toString().trim();
          if (v.isNotEmpty) parsedLabels.add(v);
        } else if (l != null) {
          final v = l.toString().trim();
          if (v.isNotEmpty) parsedLabels.add(v);
        }
      }
    } else if (labelsRaw is String && labelsRaw.trim().isNotEmpty) {
      parsedLabels.addAll(labelsRaw.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty));
    }

    return ChatRoomDto(
      userNumber: cleanNumber.isNotEmpty ? cleanNumber : rawNumber,
      userName: safeText(displayName),
      lastMsg: safeText(rawMsg),
      unread: parsedUnread,
      updatedAt: parsedTime,
      intervene: j['intervene'] == true || j['isIntervened'] == true,
      lastMessageRead: finalIsRead,
      tags: parsedTags,
      labels: parsedLabels,
      isProspect: isProspectVal,
      isHistory: isHistVal,
    );
  }

  ChatThread toThread() {
    final cleanName = userName.trim().toLowerCase();
    final isUnknown = cleanName.isEmpty || cleanName == 'unknown' || cleanName.startsWith('unknown') || cleanName.contains('unknown');
    final displayName = isUnknown ? userNumber.split('@').first : userName;
    return ChatThread(
      name: displayName,
      preview: lastMsg.isEmpty ? userNumber.split('@').first : lastMsg,
      time: _fmtTime(updatedAt),
      unread: unread,
      color: avatarColorFor(userName.isEmpty ? userNumber : userName),
      online: intervene,
    );
  }
}

class ButtonDto {
  final String text;
  final String type; // 'reply', 'url', 'phone', 'flow', etc.
  final String? url;
  final String? phone;

  ButtonDto({required this.text, required this.type, this.url, this.phone});

  factory ButtonDto.fromJson(Map<String, dynamic> j) {
    final replyMap = j['reply'] is Map ? j['reply'] as Map : null;
    final text = (j['text'] ?? replyMap?['title'] ?? '').toString();
    final type = (j['type'] ?? 'reply').toString();
    return ButtonDto(
      text: text,
      type: type,
      url: j['url']?.toString(),
      phone: j['phone']?.toString(),
    );
  }
}

/// A chat message from GET /v1/chat/{number}/{offset}/{limit}.
class MessageDto {
  final String id;
  final String text;
  final String type;
  final bool outgoing;
  final DateTime? timestamp;
  final String status;
  final List<ButtonDto> buttons;
  final List<String> reactions;
  final Map<String, dynamic> rawJson;

  MessageDto({
    required this.id,
    required this.text,
    required this.type,
    required this.outgoing,
    this.timestamp,
    required this.status,
    required this.buttons,
    this.reactions = const [],
    required this.rawJson,
  });

  MessageDto copyWith({
    String? id,
    String? text,
    String? type,
    bool? outgoing,
    DateTime? timestamp,
    String? status,
    List<ButtonDto>? buttons,
    List<String>? reactions,
    Map<String, dynamic>? rawJson,
  }) {
    return MessageDto(
      id: id ?? this.id,
      text: text ?? this.text,
      type: type ?? this.type,
      outgoing: outgoing ?? this.outgoing,
      timestamp: timestamp ?? this.timestamp,
      status: status ?? this.status,
      buttons: buttons ?? this.buttons,
      reactions: reactions ?? this.reactions,
      rawJson: rawJson ?? this.rawJson,
    );
  }

  factory MessageDto.fromJson(Map<String, dynamic> j, {String? selfNumber, String? customerNumber}) {
    final from = (j['fromNumber'] ?? j['from'] ?? j['sender'] ?? '').toString();
    final to = (j['toNumber'] ?? j['to'] ?? j['recipient'] ?? '').toString();
    final dir = (j['direction'] ?? j['dir'] ?? j['messageType'] ?? '').toString().toLowerCase();
    final sentBy = (j['sentBy'] ?? '').toString().toLowerCase();

    bool outgoing = false;

    if (dir == 'outbound' || dir == 'out' || dir == 'outgoing') {
      outgoing = true;
    } else if (dir == 'inbound' || dir == 'in' || dir == 'incoming') {
      outgoing = false;
    } else if (j['sentByAgent'] == true || j['fromAgent'] == true || sentBy == 'agent' || sentBy == 'system' || sentBy == 'eva') {
      outgoing = true;
    } else if (customerNumber != null && customerNumber.isNotEmpty) {
      final cleanCust = customerNumber.replaceAll(RegExp(r'\D'), '');
      final cleanFrom = from.replaceAll(RegExp(r'\D'), '');
      final cleanTo = to.replaceAll(RegExp(r'\D'), '');
      if (cleanFrom.isNotEmpty) {
        outgoing = !cleanFrom.endsWith(cleanCust) && !cleanCust.endsWith(cleanFrom);
      } else if (cleanTo.isNotEmpty) {
        outgoing = cleanTo.endsWith(cleanCust) || cleanCust.endsWith(cleanTo);
      }
    } else if (selfNumber != null && selfNumber.isNotEmpty) {
      final cleanSelf = selfNumber.replaceAll(RegExp(r'\D'), '');
      final cleanFrom = from.replaceAll(RegExp(r'\D'), '');
      if (cleanFrom.isNotEmpty) {
        outgoing = cleanFrom.endsWith(cleanSelf) || cleanSelf.endsWith(cleanFrom);
      }
    }

    final data = (j['data'] is Map) ? j['data'] as Map : const {};
    final type = (j['type'] ?? data['type'] ?? j['messageType'] ?? 'text').toString();

    String txt = '';
    if (data['text'] is Map) {
      txt = (data['text']['body'] ?? '').toString();
    } else if (data['template'] is Map) {
      txt = (data['template']['message'] ?? data['template']['name'] ?? '').toString();
    } else if (data['interactive'] is Map) {
      final ib = data['interactive']['body'];
      if (ib is Map) {
        txt = (ib['text'] ?? '').toString();
      } else {
        txt = (data['interactive']['type'] ?? '').toString();
      }
    }

    if (txt.isEmpty) {
      txt = (j['message'] ?? j['text'] ?? j['caption'] ?? data['caption'] ?? data['body'] ?? '').toString();
    }

    final buttonsList = <ButtonDto>[];
    final template = data['template'] is Map ? data['template'] as Map : null;
    if (template != null && template['actions'] is List) {
      for (final a in template['actions']) {
        if (a is Map) {
          buttonsList.add(ButtonDto.fromJson(a.cast<String, dynamic>()));
        }
      }
    }

    final interactive = data['interactive'] is Map ? data['interactive'] as Map : null;
    if (interactive != null && interactive['action'] is Map) {
      final act = interactive['action'] as Map;
      if (act['buttons'] is List) {
        for (final b in act['buttons']) {
          if (b is Map) {
            buttonsList.add(ButtonDto.fromJson(b.cast<String, dynamic>()));
          }
        }
      }
    }

    // Parse reactions (WhatsApp format: list or single reaction object)
    final List<String> reactionsList = [];
    final rawReactions = j['reactions'] ?? data['reactions'] ?? j['reaction'] ?? data['reaction'] ?? j['reactionList'];
    if (rawReactions is List) {
      for (final r in rawReactions) {
        if (r is String && r.trim().isNotEmpty) {
          reactionsList.add(r.trim());
        } else if (r is Map) {
          final emoji = r['emoji'] ?? r['reaction'] ?? r['text'];
          if (emoji != null && emoji.toString().trim().isNotEmpty) {
            reactionsList.add(emoji.toString().trim());
          }
        }
      }
    } else if (rawReactions is String && rawReactions.trim().isNotEmpty) {
      reactionsList.add(rawReactions.trim());
    } else if (rawReactions is Map) {
      final emoji = rawReactions['emoji'] ?? rawReactions['reaction'] ?? rawReactions['text'];
      if (emoji != null && emoji.toString().trim().isNotEmpty) {
        reactionsList.add(emoji.toString().trim());
      }
    }

    final rawTime = j['timestamp'] ?? j['createdAt'] ?? j['time'] ?? j['date'] ?? data['timestamp'];
    final parsedTime = _parseFlexibleDate(rawTime);

    final rawId = (j['_id'] ?? j['id'] ?? j['messageId'] ?? j['whatsappMessageId'] ?? j['msgId'])?.toString() ?? '';
    final msgId = rawId.isNotEmpty ? rawId : '${from}_${to}_${rawTime}_${txt.hashCode}';

    return MessageDto(
      id: msgId,
      text: safeText(txt),
      type: type,
      outgoing: outgoing,
      timestamp: parsedTime,
      status: (j['status'] ?? 'sent').toString(),
      buttons: buttonsList,
      reactions: reactionsList,
      rawJson: j,
    );
  }
}

/// A catalogue product from GET /v1/commerce/getProducts (or /products/:catalogId).
class ProductDto {
  final String id;
  final String name;
  final double price;
  final String image;
  final String currency;
  final String catalogId;
  final String productId;

  ProductDto({
    required this.id,
    required this.name,
    required this.price,
    this.image = '',
    this.currency = '₹',
    this.catalogId = '',
    this.productId = '',
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ProductDto &&
          runtimeType == other.runtimeType &&
          ((id.isNotEmpty && id == other.id) ||
           (productId.isNotEmpty && productId == other.productId) ||
           (name == other.name && price == other.price));

  @override
  int get hashCode => id.hashCode ^ productId.hashCode ^ name.hashCode ^ price.hashCode;

  /// The product's picture. The web reads `productImage` everywhere (chat
  /// Catalogs panel, catalogue picker, product messages), so that comes
  /// first; the other spellings are fallbacks. Empty values are skipped:
  /// a blank `image` used to hide a real `productImage`.
  static String productImageOf(Map<String, dynamic> j) {
    String pick(dynamic v) {
      if (v is Map) v = v['link'] ?? v['url'] ?? v['src'];
      if (v is List && v.isNotEmpty) return pick(v.first);
      final s = v?.toString().trim() ?? '';
      return s == 'null' ? '' : s;
    }

    for (final key in const ['productImage', 'image', 'imageUrl', 'imageLink', 'image_url', 'image_link', 'images']) {
      final url = pick(j[key]);
      if (url.isNotEmpty) return url;
    }
    return '';
  }

  factory ProductDto.fromJson(Map<String, dynamic> j) {
    // Prioritize active selling/sale price over original list/MRP price to prevent rate mismatches.
    final raw = j['sellingPrice'] ?? j['salePrice'] ?? j['price'] ?? j['amount'] ?? 0;
    final price = raw is num ? raw.toDouble() : double.tryParse(raw.toString()) ?? 0;
    return ProductDto(
      id: (j['_id'] ?? j['id'] ?? j['retailerId'] ?? '').toString(),
      name: (j['name'] ?? j['title'] ?? j['productName'] ?? 'Product').toString(),
      price: price,
      image: productImageOf(j),
      currency: (j['currency'] ?? '₹').toString(),
      catalogId: (j['catalogId'] ?? '').toString(),
      productId: (j['productId'] ?? j['id'] ?? j['_id'] ?? '').toString(),
    );
  }
}

/// A support ticket from GET /v1/ticketing/.
class TicketDto {
  final String dbId;
  final String id;
  final String customer;
  final String mobile;
  final String agent;
  final String department;
  final String subject;
  final String priority;
  final String status;
  final DateTime? createdAt;
  final DateTime? dueAt;

  final bool isStarred;
  final bool isSpam;
  final String? wpriority;
  final String? rawPriority;

  /// The ticket's description (used by Export, as on the web).
  final String description;

  /// The customer's company (`companyName`).
  final String company;

  TicketDto({
    required this.dbId,
    required this.id,
    required this.customer,
    required this.mobile,
    required this.agent,
    required this.department,
    required this.subject,
    required this.priority,
    required this.status,
    this.createdAt,
    this.dueAt,
    this.isStarred = false,
    this.isSpam = false,
    this.wpriority,
    this.rawPriority,
    this.description = '',
    this.company = '',
  });

  static String _name(dynamic v) {
    if (v == null) return '';
    if (v is String) return v;
    if (v is Map) return (v['name'] ?? v['username'] ?? v['customerName'] ?? '').toString();
    if (v is List) return v.isEmpty ? '' : _name(v.first);
    return v.toString();
  }

  static String _normalizePriority(dynamic wPrio, dynamic prio) {
    if (wPrio != null && wPrio.toString().trim().isNotEmpty) {
      final w = wPrio.toString().trim().toLowerCase();
      if (w == 'critical') return 'Critical';
      if (w == 'high') return 'High';
      if (w == 'medium' || w == 'med') return 'Medium';
      if (w == 'low') return 'Low';
    }
    if (prio != null) {
      final p = prio.toString().trim().toLowerCase();
      if (p == 'critical') return 'Critical';
      if (p == 'high') return 'High';
      if (p == 'med') return 'Medium';
    }
    return 'Low';
  }

  static String _normalizeStatus(dynamic wStatus, dynamic rawStatus) {
    String extract(dynamic v) {
      if (v == null) return '';
      if (v is Map) return (v['name'] ?? v['title'] ?? v['label'] ?? v['status'] ?? v['value'] ?? '').toString();
      return v.toString();
    }

    // The web shows and groups the stored status as it is: only its
    // spelling is made canonical here ("complete"/"Completed" → "Complete").
    final rawStr = extract(rawStatus).trim();
    final wStr = extract(wStatus).trim();
    final raw = rawStr.isNotEmpty ? rawStr : (wStr.isNotEmpty ? wStr : 'Assigned');
    final s = raw.toLowerCase().replaceAll(RegExp(r'[\s_]+'), ' ');

    if (s == 'complete' || s == 'completed') return 'Complete';
    if (s == 'awaiting' || s == 'awaiting customer response' || s == 'awaiting customer') return 'Awaiting Customer Response';
    if (s == 'inprogress' || s == 'in progress') return 'In Progress';
    if (s == 'assigned') return 'Assigned';
    if (s == 'pending') return 'Pending';
    if (s == 'reopened' || s == 'reopen') return 'Reopened';
    return raw;
  }

  factory TicketDto.fromJson(Map<String, dynamic> j) {
    return TicketDto(
      dbId: (j['_id'] ?? j['id'] ?? j['ticketId'] ?? '').toString(),
      id: (j['ticketId'] ?? j['ticketNumber'] ?? j['_id'] ?? j['id'] ?? '').toString(),
      customer: _name(j['customer'] ?? j['customerName'] ?? j['lead'] ?? j['contact']),
      mobile: (j['mobile'] ?? j['customerMobile'] ?? j['mobileNumber'] ?? j['number'] ?? '').toString(),
      agent: _name(j['assignedAgent'] ?? j['agent'] ?? j['assignedTo'] ?? j['agentEmail']),
      // The web reads the ticket's department from `department_field`.
      department: _name(j['department_field'] ?? j['department']),
      subject: (j['subject'] ?? j['title'] ?? '').toString(),
      priority: _normalizePriority(j['wpriority'], j['priority']),
      status: _normalizeStatus(j['wstatus'] ?? j['workStatus'], j['status'] ?? j['ticketStatus'] ?? j['status_field']),
      createdAt: DateTime.tryParse((j['createdAt'] ?? j['created'] ?? '').toString()),
      dueAt: DateTime.tryParse((j['dueDate'] ?? j['due'] ?? j['slaDue'] ?? '').toString()),
      isStarred: j['isStarred'] == true,
      isSpam: j['isSpam'] == true,
      wpriority: j['wpriority']?.toString(),
      rawPriority: j['priority']?.toString(),
      description: (j['description'] ?? '').toString(),
      company: (j['companyName'] ?? j['company'] ?? '').toString(),
    );
  }

  Map<String, dynamic> toJson() => {
    'dbId': dbId,
    'id': id,
    'customer': customer,
    'mobile': mobile,
    'agentName': agent,
    'department': department,
    'subject': subject,
    'priority': priority,
    'wpriority': wpriority,
    'rawPriority': rawPriority,
    'status': status,
    'createdAt': createdAt?.toIso8601String(),
    'dueAt': dueAt?.toIso8601String(),
  };
}


/// An appointment from GET /v1/booking-configuration/appointments.
class AppointmentDto {
  final String id;
  final String code;
  final String name;
  final String mobile;
  final String department;
  final String agent;       // manager's display name (username or name)
  final String agentEmail;  // manager's email (for robust matching)
  final String agentId;     // manager's _id from the nested manager object
  final String managerId;   // manager's _id from top-level managerId field
  final String status;
  final String timing;
  final DateTime? scheduledAt;
  final String payment;
  final bool isRescheduled;
  final int notesCount;
  final String rawDateStr;
  final double amount;
  final Map<String, dynamic> rawJson;

  AppointmentDto({
    required this.id,
    required this.code,
    required this.name,
    required this.mobile,
    required this.department,
    required this.agent,
    this.agentEmail = '',
    this.agentId = '',
    this.managerId = '',
    required this.status,
    this.timing = '',
    this.scheduledAt,
    this.payment = '',
    this.isRescheduled = false,
    this.notesCount = 0,
    this.rawDateStr = '',
    this.amount = 0.0,
    this.rawJson = const {},
  });

  /// All known identifiers for this appointment's assigned agent.
  /// Used for robust matching against the agents list.
  List<String> get agentIdentifiers => [
    if (agent.isNotEmpty) agent,
    if (agentEmail.isNotEmpty) agentEmail,
    if (agentId.isNotEmpty) agentId,
    if (managerId.isNotEmpty) managerId,
  ];

  String get appointmentDate {
    if (rawDateStr.isNotEmpty) return rawDateStr;
    if (scheduledAt != null) {
      return "${scheduledAt!.year}-${scheduledAt!.month.toString().padLeft(2, '0')}-${scheduledAt!.day.toString().padLeft(2, '0')}";
    }
    return '';
  }

  static String _name(dynamic v) {
    if (v == null) return '';
    if (v is String) return v;
    if (v is Map) return (v['name'] ?? v['username'] ?? '').toString();
    return v.toString();
  }

  factory AppointmentDto.fromJson(Map<String, dynamic> j) {
    final timing = (j['timing'] ?? j['newTiming'] ?? '').toString();
    final rawDateStr = (j['appointmentDate'] ?? j['scheduledAt'] ?? j['date'] ?? j['slot'] ?? '').toString();
    var scheduledAt = DateTime.tryParse(rawDateStr);
    if (scheduledAt != null && timing.isNotEmpty) {
      try {
        final firstPart = timing.split('-').first.trim().toUpperCase();
        final timeMatch = RegExp(r'(\d+):(\d+)\s*(AM|PM)?').firstMatch(firstPart);
        if (timeMatch != null) {
          var hour = int.parse(timeMatch.group(1)!);
          final minute = int.parse(timeMatch.group(2)!);
          final amPm = timeMatch.group(3);
          if (amPm == 'PM' && hour < 12) {
            hour += 12;
          } else if (amPm == 'AM' && hour == 12) {
            hour = 0;
          }
          scheduledAt = DateTime(
            scheduledAt.year,
            scheduledAt.month,
            scheduledAt.day,
            hour,
            minute,
          );
        }
      } catch (_) {}
    }

    final isResched = j['rescheduled'] == true ||
        (j['rescheduleHistory'] is List && (j['rescheduleHistory'] as List).isNotEmpty) ||
        (j['status']?.toString().toLowerCase() == 'rescheduled');
    final notesList = j['notes'];
    final notesCount = (notesList is List) ? notesList.length : 0;

    double parseAmt(dynamic v) {
      if (v == null) return 0.0;
      if (v is num) return v.toDouble();
      final s = v.toString().replaceAll(RegExp(r'[^\d\.]'), '');
      return double.tryParse(s) ?? 0.0;
    }
    final parsedAmt = parseAmt(j['amount'] ?? j['price'] ?? j['fee'] ?? j['consultationFee'] ?? j['totalAmount'] ?? j['total'] ?? j['earnedAmount']);

    return AppointmentDto(
      id: (j['_id'] ?? j['id'] ?? '').toString(),
      code: (j['appointmentNo'] ?? j['appointmentId'] ?? j['code'] ?? j['bookingId'] ?? '').toString(),
      name: _name(j['name'] ?? j['patientName'] ?? j['customerName'] ?? j['customer']),
      mobile: (j['mobile'] ?? j['mobile_number'] ?? j['mobileNumber'] ?? j['number'] ?? '').toString(),
      department: _name(j['department']),
      // Extract all identifiers from the manager field (may be object or string)
      agent: () {
        final m = j['manager'] ?? j['agent'] ?? j['assignedAgent'] ?? j['worker'] ?? j['user'];
        if (m is Map) return (m['name'] ?? m['username'] ?? m['agentName'] ?? m['displayName'] ?? m['email'] ?? '').toString();
        if (m is String) return m;
        return (j['agentEmail'] ?? j['agentNumber'] ?? '').toString();
      }(),
      agentEmail: () {
        final m = j['manager'] ?? j['agent'] ?? j['assignedAgent'] ?? j['worker'];
        if (m is Map) return (m['email'] ?? m['username'] ?? '').toString();
        final e = j['agentEmail'] ?? j['managerEmail'];
        if (e is String) return e;
        return '';
      }(),
      agentId: () {
        final m = j['manager'] ?? j['agent'] ?? j['assignedAgent'] ?? j['worker'];
        if (m is Map) return (m['_id'] ?? m['id'] ?? '').toString();
        return '';
      }(),
      managerId: (j['managerId'] ?? j['agentId'] ?? j['manager_id'] ?? '').toString(),
      status: (j['status'] ?? 'Pending').toString(),
      timing: timing,
      scheduledAt: scheduledAt,
      payment: (j['payment'] ?? '').toString(),
      isRescheduled: isResched,
      notesCount: notesCount,
      rawDateStr: rawDateStr,
      amount: parsedAmt,
      rawJson: j,
    );
  }
}

/// A dialing country from GET /v1/general/countries -> { data:[ { dial_code, name } ] }.
class CountryDto {
  final String dialCode; // e.g. "91" (no plus)
  final String name;

  CountryDto({required this.dialCode, required this.name});

  factory CountryDto.fromJson(Map<String, dynamic> j) => CountryDto(
        dialCode: (j['dial_code'] ?? j['dialCode'] ?? j['code'] ?? '').toString(),
        name: (j['name'] ?? j['country'] ?? '').toString(),
      );

  String get label => '+$dialCode  $name';
}



/// An approved WhatsApp template from GET /v1/templates/approved -> { data:[ ... ] }.
class TemplateDto {
  final String id;
  final String name;
  final String message;
  final String headerType;
  final String subType;
  final String category;
  final List<String> variables;
  final List<Map<String, dynamic>> actions;

  final DateTime? createdAt;

  /// The template exactly as the server sent it. Some settings (appointment
  /// alerts) store the whole template object, as the web does.
  final Map<String, dynamic> raw;

  TemplateDto({
    required this.id,
    required this.name,
    required this.message,
    required this.headerType,
    required this.subType,
    required this.category,
    required this.variables,
    this.actions = const [],
    this.createdAt,
    this.raw = const {},
  });

  bool get needsMedia => const ['image', 'video', 'file'].contains(headerType.toLowerCase());
  bool get isCarousel => subType.toLowerCase() == 'carousel';

  String get actionsLabel {
    if (actions.isEmpty) return '';
    return actions.map((a) {
      final t = (a['type'] ?? a['actionType'] ?? '').toString();
      final v = (a['value'] ?? a['url'] ?? a['flowId'] ?? '').toString();
      return v.isNotEmpty ? '$t: $v' : t;
    }).join(', ');
  }

  factory TemplateDto.fromJson(Map<String, dynamic> j) {
    if (kDebugMode) debugPrint('[TemplateDto] keys=${j.keys.toList()} category=${j['category']} type=${j['type']} name=${j['name']}');
    final vars = <String>[];
    final ex = j['examples'];
    if (ex is Map) {
      vars.addAll(ex.keys.map((e) => e.toString()));
    } else if (ex is List) {
      vars.addAll(ex.map((e) => e.toString()));
    } else {
      final tv = j['template_variables'];
      if (tv is String && tv.trim().isNotEmpty) {
        try {
          final parsed = jsonDecode(tv);
          if (parsed is List) vars.addAll(parsed.map((e) => e.toString()));
        } catch (_) {}
      } else if (tv is List) {
        vars.addAll(tv.map((e) => e.toString()));
      }
    }

    if (vars.isEmpty) {
      final msg = (j['message'] ?? j['body'] ?? '').toString();
      if (msg.isNotEmpty) {
        final matches = RegExp(r'\{\{([^}]+)\}\}').allMatches(msg);
        final foundVars = <String>{};
        for (final m in matches) {
          final v = m.group(1)?.trim();
          if (v != null && v.isNotEmpty) {
            foundVars.add(v);
          }
        }
        if (foundVars.isNotEmpty) {
          final list = foundVars.toList()..sort();
          vars.addAll(list);
        }
      }
    }

    final rawActions = j['actions'] ?? j['buttons'] ?? j['callToActions'] ?? const [];
    final actionsList = <Map<String, dynamic>>[];
    if (rawActions is List) {
      for (final a in rawActions) {
        if (a is Map) actionsList.add(Map<String, dynamic>.from(a));
      }
    }

    DateTime? created;
    for (final key in const ['createdAt', 'created_at', 'updatedAt', 'updated_at', 'timestamp', 'date', 'time', 'createdDate']) {
      final val = j[key];
      if (val != null) {
        if (val is DateTime) {
          created = val;
          break;
        }
        final parsed = DateTime.tryParse(val.toString());
        if (parsed != null) {
          created = parsed;
          break;
        }
        final numVal = int.tryParse(val.toString());
        if (numVal != null) {
          if (numVal > 1000000000000) {
            created = DateTime.fromMillisecondsSinceEpoch(numVal);
          } else if (numVal > 1000000000) {
            created = DateTime.fromMillisecondsSinceEpoch(numVal * 1000);
          }
          break;
        }
      }
    }
    final rawId = (j['_id'] ?? j['id'] ?? '').toString();
    if (created == null && rawId.length == 24 && RegExp(r'^[0-9a-fA-F]{24}$').hasMatch(rawId)) {
      try {
        final sec = int.parse(rawId.substring(0, 8), radix: 16);
        created = DateTime.fromMillisecondsSinceEpoch(sec * 1000);
      } catch (_) {}
    }

    return TemplateDto(
      id: rawId,
      name: (j['name'] ?? j['templateName'] ?? 'Template').toString(),
      message: (j['message'] ?? j['body'] ?? '').toString(),
      headerType: (j['headerType'] ?? 'text').toString(),
      subType: (j['subType'] ?? '').toString(),
      category: (j['type'] ?? j['category'] ?? '').toString(),
      variables: vars,
      actions: actionsList,
      createdAt: created,
      raw: Map<String, dynamic>.from(j),
    );
  }
}

/// Chat list time, WhatsApp style: "10:19 AM" today, "Yesterday", the
/// weekday within the last week, then "14/11/26".
@visibleForTesting
String chatListTime(DateTime? dt, {DateTime? now}) => _fmtTime(dt, now: now);

String _fmtTime(DateTime? dt, {DateTime? now}) {
  if (dt == null) return '';
  now ??= DateTime.now();
  final local = dt.toLocal();
  // Whole calendar days apart (UTC so a DST shift can't skew the count).
  final daysAgo = DateTime.utc(now.year, now.month, now.day)
      .difference(DateTime.utc(local.year, local.month, local.day))
      .inDays;
  if (daysAgo <= 0) {
    final h = local.hour % 12 == 0 ? 12 : local.hour % 12;
    final m = local.minute.toString().padLeft(2, '0');
    return '$h:$m ${local.hour < 12 ? 'AM' : 'PM'}';
  }
  if (daysAgo == 1) return 'Yesterday';
  if (daysAgo < 7) {
    return const ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'][local.weekday - 1];
  }
  final day = local.day.toString().padLeft(2, '0');
  final month = local.month.toString().padLeft(2, '0');
  final year = (local.year % 100).toString().padLeft(2, '0');
  return '$day/$month/$year';
}

DateTime? _parseFlexibleDate(dynamic rawTime) {
  if (rawTime == null) return null;
  if (rawTime is DateTime) return rawTime.toLocal();
  if (rawTime is num) {
    final ms = rawTime.toInt();
    return DateTime.fromMillisecondsSinceEpoch(ms > 10000000000 ? ms : ms * 1000).toLocal();
  }
  if (rawTime is Map && rawTime['\$date'] != null) {
    return _parseFlexibleDate(rawTime['\$date']);
  }
  final str = rawTime.toString().trim();
  if (str.isEmpty) return null;

  // 1. Pure digits (9 to 16 digits): MUST be checked BEFORE DateTime.tryParse
  // because Dart's ISO-8601 parser misinterprets 10-digit epoch seconds (e.g. 1792010404)
  // as extended year YYYYMMDD (year 179201, month 04, day 04)!
  if (RegExp(r'^\d{9,16}$').hasMatch(str)) {
    final numMs = int.tryParse(str);
    if (numMs != null) {
      return DateTime.fromMillisecondsSinceEpoch(numMs > 10000000000 ? numMs : numMs * 1000).toLocal();
    }
  }

  // 2. Corrupt "DD-MM-17XXXX" string recovery (if previously parsed as year 17XXXX)
  final corruptMatch = RegExp(r'(\d{1,2})[\/\-](\d{1,2})[\/\-](17\d{3,5})').firstMatch(str);
  if (corruptMatch != null) {
    final day = corruptMatch.group(1)!;
    final month = corruptMatch.group(2)!;
    final prefix = corruptMatch.group(3)!;
    final sec = int.tryParse('$prefix${month.padLeft(2, '0')}${day.padLeft(2, '0')}');
    if (sec != null && sec > 1000000000) {
      return DateTime.fromMillisecondsSinceEpoch(sec * 1000).toLocal();
    }
    return DateTime(2026, int.tryParse(month) ?? 1, int.tryParse(day) ?? 1);
  }

  // 3. ISO-8601 string (e.g. "2026-10-15T02:10:04.000Z") - verify year is sensible
  final iso = DateTime.tryParse(str);
  if (iso != null && iso.year >= 1970 && iso.year <= 2100) return iso.toLocal();

  // 4. DD/MM/YYYY or DD-MM-YYYY (with optional HH:mm:ss)
  final ddmmyyyy = RegExp(r'^(\d{1,2})[\/\-](\d{1,2})[\/\-](\d{4})(?:\s+(\d{1,2}):(\d{1,2})(?::(\d{1,2}))?\s*(AM|PM)?)?', caseSensitive: false);
  final m1 = ddmmyyyy.firstMatch(str);
  if (m1 != null) {
    final day = int.parse(m1.group(1)!);
    final month = int.parse(m1.group(2)!);
    final year = int.parse(m1.group(3)!);
    int hour = m1.group(4) != null ? int.parse(m1.group(4)!) : 0;
    final min = m1.group(5) != null ? int.parse(m1.group(5)!) : 0;
    final sec = m1.group(6) != null ? int.parse(m1.group(6)!) : 0;
    final amPm = m1.group(7)?.toUpperCase();
    if (amPm == 'PM' && hour < 12) hour += 12;
    if (amPm == 'AM' && hour == 12) hour = 0;
    return DateTime(year, month, day, hour, min, sec);
  }

  // 5. YYYY/MM/DD or YYYY-MM-DD
  final yyyymmdd = RegExp(r'^(\d{4})[\/\-](\d{1,2})[\/\-](\d{1,2})(?:\s+(\d{1,2}):(\d{1,2})(?::(\d{1,2}))?\s*(AM|PM)?)?', caseSensitive: false);
  final m2 = yyyymmdd.firstMatch(str);
  if (m2 != null) {
    final year = int.parse(m2.group(1)!);
    final month = int.parse(m2.group(2)!);
    final day = int.parse(m2.group(3)!);
    int hour = m2.group(4) != null ? int.parse(m2.group(4)!) : 0;
    final min = m2.group(5) != null ? int.parse(m2.group(5)!) : 0;
    final sec = m2.group(6) != null ? int.parse(m2.group(6)!) : 0;
    final amPm = m2.group(7)?.toUpperCase();
    if (amPm == 'PM' && hour < 12) hour += 12;
    if (amPm == 'AM' && hour == 12) hour = 0;
    return DateTime(year, month, day, hour, min, sec);
  }

  return null;
}

class UiContactDto {
  final String profileName;
  final String contactNumber;
  final String lastMessage;
  final DateTime? lastMessageTime;
  final String rawTimeStr;
  final List<String> tags;

  UiContactDto({
    required this.profileName,
    required this.contactNumber,
    required this.lastMessage,
    this.lastMessageTime,
    this.rawTimeStr = '',
    required this.tags,
  });

  factory UiContactDto.fromJson(Map<String, dynamic> json) {
    final rawTags = json['tags'];
    final List<String> parsedTags = rawTags is List
        ? rawTags.map((e) => e.toString()).toList()
        : const [];

    final rawTime = json['lastMessageTime'] ??
        json['updatedAt'] ??
        json['timestamp'] ??
        json['time'] ??
        json['createdAt'] ??
        json['lastMsgTime'] ??
        json['lastMessageDate'] ??
        json['date'];

    final parsedTime = _parseFlexibleDate(rawTime);
    final rawTimeStr = rawTime != null ? rawTime.toString().trim() : '';

    final name = (json['profileName'] ?? json['name'] ?? json['userName'] ?? json['contactName'] ?? '').toString().trim();
    final number = (json['contactNumber'] ?? json['number'] ?? json['userNumber'] ?? json['phone'] ?? json['mobile'] ?? '').toString().trim();
    final msg = (json['lastMessage'] ?? json['lastMsg'] ?? json['message'] ?? json['text'] ?? '').toString();

    return UiContactDto(
      profileName: name,
      contactNumber: number,
      lastMessage: msg,
      lastMessageTime: parsedTime,
      rawTimeStr: rawTimeStr,
      tags: parsedTags,
    );
  }
}

class UiContactsPage {
  final List<UiContactDto> contacts;
  final int total;
  UiContactsPage(this.contacts, this.total);
}

class UnsubscribedContactDto {
  final String profileName;
  final String contactNumber;
  final bool unsubscribed;
  final bool isBlocked;
  final DateTime? lastMessageTime;

  UnsubscribedContactDto({
    required this.profileName,
    required this.contactNumber,
    required this.unsubscribed,
    required this.isBlocked,
    this.lastMessageTime,
  });

  factory UnsubscribedContactDto.fromJson(Map<String, dynamic> json) {
    return UnsubscribedContactDto(
      profileName: (json['profileName'] ?? json['name'] ?? json['userName'] ?? '').toString().trim(),
      contactNumber: (json['contactNumber'] ?? json['number'] ?? json['userNumber'] ?? json['mobileNumber'] ?? json['phone'] ?? '').toString().trim(),
      unsubscribed: json['unsubscribed'] == true,
      isBlocked: json['isBlocked'] == true,
      lastMessageTime: _parseFlexibleDate(
        json['lastMessageTime'] ?? json['blockedAt'] ?? json['updatedAt'] ?? json['createdAt'],
      ),
    );
  }
}

class ContactDto {
  final String id;
  final String contactName;
  final String contactNumber;
  final List<String> groups;
  final List<String> tags;
  final Map<String, dynamic> customAttributes;

  ContactDto({
    required this.id,
    required this.contactName,
    required this.contactNumber,
    required this.groups,
    required this.tags,
    required this.customAttributes,
  });

  factory ContactDto.fromJson(Map<String, dynamic> json) {
    final rawGroups = json['groups'];
    final List<String> parsedGroups = rawGroups is List
        ? rawGroups.map((e) => e is Map ? (e['label'] ?? e['name'] ?? '').toString() : e.toString()).where((s) => s.isNotEmpty).toList()
        : const [];

    final rawTags = json['tags'];
    final List<String> parsedTags = rawTags is List
        ? rawTags.map((e) => e is Map ? (e['label'] ?? e['name'] ?? '').toString() : e.toString()).where((s) => s.isNotEmpty).toList()
        : const [];

    // Extract other fields as custom attributes
    final customAttrs = <String, dynamic>{};
    json.forEach((key, val) {
      if (key != 'id' &&
          key != '_id' &&
          key != 'contactName' &&
          key != 'contactNumber' &&
          key != 'groups' &&
          key != 'tags') {
        customAttrs[key] = val;
      }
    });

    return ContactDto(
      id: (json['_id'] ?? json['id'] ?? '').toString(),
      contactName: (json['contactName'] ?? '').toString().trim(),
      contactNumber: (json['contactNumber'] ?? '').toString(),
      groups: parsedGroups,
      tags: parsedTags,
      customAttributes: customAttrs,
    );
  }
}

class ContactsPage {
  final List<ContactDto> contacts;
  final int total;
  ContactsPage(this.contacts, this.total);
}

class PaymentTransactionDto {
  final String id;
  final String transactionId;
  final String orderId;
  final String paymentType;
  final String recipientId;
  final String status;
  final double amount;
  final String method;
  final DateTime? createdAt;
  final Map<String, dynamic>? rawJson;

  PaymentTransactionDto({
    required this.id,
    required this.transactionId,
    required this.orderId,
    this.paymentType = 'OTHERS',
    required this.recipientId,
    required this.status,
    required this.amount,
    required this.method,
    this.createdAt,
    this.rawJson,
  });

  Map<String, dynamic> toJson() {
    return rawJson ?? {
      'id': id,
      'transactionId': transactionId,
      'orderId': orderId,
      'paymentType': paymentType,
      'recipientId': recipientId,
      'status': status,
      'amount': amount,
      'method': method,
      'createdAt': createdAt?.toIso8601String(),
    };
  }

  factory PaymentTransactionDto.fromJson(Map<String, dynamic> j) {
    final rawCreated = j['createdAt'] ?? j['payTs'] ?? j['timestamp'];
    DateTime? created;
    if (rawCreated is num) {
      if (rawCreated > 100000000000) {
        created = DateTime.fromMillisecondsSinceEpoch(rawCreated.toInt());
      } else {
        created = DateTime.fromMillisecondsSinceEpoch(rawCreated.toInt() * 1000);
      }
    } else if (rawCreated is String) {
      final parsed = int.tryParse(rawCreated);
      if (parsed != null) {
        if (parsed > 100000000000) {
          created = DateTime.fromMillisecondsSinceEpoch(parsed);
        } else {
          created = DateTime.fromMillisecondsSinceEpoch(parsed * 1000);
        }
      } else {
        created = DateTime.tryParse(rawCreated);
      }
    }

    final pType = (j['paymentType'] ?? j['type'] ?? j['category'] ?? 'OTHERS').toString().toUpperCase();

    return PaymentTransactionDto(
      id: (j['_id'] ?? j['id'] ?? '').toString(),
      transactionId: (j['transactionId'] ?? j['txnId'] ?? j['_id'] ?? 'PENDING').toString(),
      orderId: (j['orderId'] ?? j['order_id'] ?? '').toString(),
      paymentType: pType.isEmpty ? 'OTHERS' : pType,
      recipientId: (j['recipientId'] ?? j['recipient'] ?? j['mobile'] ?? j['to'] ?? '').toString(),
      status: (j['status'] ?? j['payStatus'] ?? 'pending').toString(),
      amount: double.tryParse((j['amount'] ?? '0').toString()) ?? 0.0,
      method: (j['method'] ?? j['paymentMethod'] ?? 'UPI').toString(),
      createdAt: created,
      rawJson: j,
    );
  }
}

class WhatsappPayConfigDto {
  final String id;
  final String name;
  final String provider;
  final String status;
  final bool inUse;
  final String keyId;
  final String keySecret;
  final DateTime? createdAt;

  WhatsappPayConfigDto({
    required this.id,
    required this.name,
    required this.provider,
    required this.status,
    required this.inUse,
    this.keyId = '',
    this.keySecret = '',
    this.createdAt,
  });

  factory WhatsappPayConfigDto.fromJson(Map<String, dynamic> j) {
    final rawInUse = j['inUse'] ?? j['in_use'] ?? j['active'] ?? j['is_active'];
    final bool inUseVal = (rawInUse == true) || (rawInUse.toString() == 'true') || (rawInUse == 1) || (j['status']?.toString().toLowerCase() == 'active');
    final String statusVal = (j['status'] ?? (inUseVal ? 'Active' : 'Inactive')).toString();

    return WhatsappPayConfigDto(
      id: (j['_id'] ?? j['id'] ?? '').toString(),
      name: (j['name'] ?? j['configName'] ?? 'askeva_payments').toString(),
      provider: (j['provider'] ?? j['gateway'] ?? 'Razorpay').toString(),
      status: statusVal.isEmpty ? (inUseVal ? 'Active' : 'Inactive') : statusVal,
      inUse: inUseVal,
      keyId: (j['keyId'] ?? j['key_id'] ?? '').toString(),
      keySecret: (j['keySecret'] ?? j['key_secret'] ?? '').toString(),
      createdAt: DateTime.tryParse((j['createdAt'] ?? '').toString()),
    );
  }
}

class PaymentLinkConfigDto {
  final String id;
  final String provider;
  final String keyId;
  final String keySecret;
  final DateTime? createdAt;

  PaymentLinkConfigDto({
    required this.id,
    required this.provider,
    required this.keyId,
    required this.keySecret,
    this.createdAt,
  });

  factory PaymentLinkConfigDto.fromJson(Map<String, dynamic> j) {
    return PaymentLinkConfigDto(
      id: (j['_id'] ?? j['id'] ?? '').toString(),
      provider: (j['provider'] ?? 'Razorpay').toString(),
      keyId: (j['keyId'] ?? j['key_id'] ?? '').toString(),
      keySecret: (j['keySecret'] ?? j['key_secret'] ?? '').toString(),
      createdAt: DateTime.tryParse((j['createdAt'] ?? '').toString()),
    );
  }
}

class PaymentNotificationConfigDto {
  final bool enabled;
  final bool sendOnLinkGeneration;
  final bool sendOnSuccess;
  final String templateName;
  final int reminderHours;

  PaymentNotificationConfigDto({
    this.enabled = true,
    this.sendOnLinkGeneration = true,
    this.sendOnSuccess = true,
    this.templateName = 'payment_link_alert',
    this.reminderHours = 24,
  });

  factory PaymentNotificationConfigDto.fromJson(Map<String, dynamic> j) {
    return PaymentNotificationConfigDto(
      enabled: j['enabled'] ?? true,
      sendOnLinkGeneration: j['sendOnLinkGeneration'] ?? true,
      sendOnSuccess: j['sendOnSuccess'] ?? true,
      templateName: (j['templateName'] ?? j['template'] ?? 'payment_link_alert').toString(),
      reminderHours: (j['reminderHours'] as num?)?.toInt() ?? 24,
    );
  }

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'sendOnLinkGeneration': sendOnLinkGeneration,
        'sendOnSuccess': sendOnSuccess,
        'templateName': templateName,
        'reminderHours': reminderHours,
      };
}


class NotificationDto {
  final String id;
  final String title;
  final String body;
  final String type;
  final bool isRead;
  final DateTime? createdAt;
  final Map<String, dynamic> data;

  NotificationDto({
    required this.id,
    required this.title,
    required this.body,
    required this.type,
    required this.isRead,
    this.createdAt,
    required this.data,
  });

  factory NotificationDto.fromJson(Map<String, dynamic> j) {
    final typeStr = (j['type'] ?? j['notificationType'] ?? j['data']?['actionType'] ?? 'general').toString().toLowerCase();
    // Like the web: the title and grouping follow `type`, which can be just the
    // module ("appointment"), but the message follows the specific event in
    // `notificationType` ("appointment_created"). Wording it by `type` alone
    // left such records with only the generic fallback text.
    final eventStr = (j['notificationType'] ?? j['type'] ?? j['data']?['actionType'] ?? 'general').toString().toLowerCase();
    final isReadVal = j['isRead'] ?? false;
    final rawCreated = j['createdAt'] ?? j['sentAt'];
    DateTime? created;
    if (rawCreated is String) {
      created = DateTime.tryParse(rawCreated);
    } else if (rawCreated is num) {
      created = DateTime.fromMillisecondsSinceEpoch(rawCreated.toInt());
    } else if (rawCreated is Map && rawCreated['\$date'] != null) {
      final d = rawCreated['\$date'];
      if (d is String) {
        created = DateTime.tryParse(d);
      } else if (d is num) {
        created = DateTime.fromMillisecondsSinceEpoch(d.toInt());
      }
    }

    final Map<String, dynamic> nestedData = (j['data'] is Map) ? Map<String, dynamic>.from(j['data']) : <String, dynamic>{};
    j.forEach((key, val) {
      if (key != 'id' &&
          key != '_id' &&
          key != 'title' &&
          key != 'body' &&
          key != 'type' &&
          key != 'notificationType' &&
          key != 'isRead' &&
          key != 'createdAt' &&
          key != 'sentAt' &&
          key != 'data' &&
          val != null) {
        nestedData[key] = val;
      }
    });

    // Compute UI Title if empty
    var finalTitle = (j['title'] ?? j['subject'] ?? '').toString();
    if (finalTitle.isEmpty) {
      if (typeStr.contains('lead')) {
        finalTitle = 'Lead Notification';
      } else if (typeStr.contains('ticket')) {
        finalTitle = 'Ticket Notification';
      } else if (typeStr.contains('appointment')) {
        finalTitle = 'Appointment Notification';
      } else if (typeStr.contains('catalog') || typeStr.contains('order')) {
        finalTitle = 'Catalog Order Notification';
      } else if (typeStr.contains('crm')) {
        finalTitle = 'Access Request';
      } else {
        finalTitle = 'Notification';
      }
    }

    // Compute UI Body if empty
    var finalBody = (j['body'] ?? j['message'] ?? j['description'] ?? '').toString();
    if (finalBody.isEmpty) {
      finalBody = _generateBody(eventStr, nestedData);
    }
    if (finalBody.isEmpty) {
      finalBody = 'A recent system event occurred';
    }

    return NotificationDto(
      id: (j['_id'] ?? j['id'] ?? '').toString(),
      title: finalTitle,
      body: finalBody,
      type: typeStr,
      isRead: isReadVal is bool ? isReadVal : (isReadVal.toString() == 'true'),
      createdAt: created,
      data: nestedData,
    );
  }

  static String _generateBody(String type, Map<String, dynamic> d) {
    switch (type) {
      case 'catalog_order':
      case 'catalog_order_created':
      case 'order_status_changed':
        final orderId = d['orderId'] ?? d['id'] ?? '';
        final cust = d['customerName'] ?? d['name'] ?? 'Customer';
        final status = d['paymentStatus'] ?? d['status'] ?? 'PENDING';
        final total = d['totalPrice'] ?? d['amount'] ?? '0.00';
        return 'Order $orderId for $cust: Status $status (Total: ₹$total)';
      case 'status_changed':
        return 'Ticket #${d['ticketNumber'] ?? ''} for ${d['customerName'] ?? 'customer'} changed status from ${d['oldStatus'] ?? ''} to ${d['newStatus'] ?? ''}';
      case 'new_lead':
      case 'lead_created':
        return 'New lead ${d['leadName'] ?? ''} (${d['mobile'] ?? 'No contact'}) added via ${d['source'] ?? 'Manual Entry'}';
      case 'lead_updated':
        final changedList = d['changedFields'];
        String changedFieldsStr = 'N/A';
        if (changedList is List) {
          changedFieldsStr = changedList.join(', ');
        }
        final mobileStr = d['mobile'] ?? 'No mobile';
        return 'Lead ${d['leadName'] ?? ''} ($mobileStr) was updated. Fields changed: $changedFieldsStr (Status: ${d['status'] ?? 'New'})';
      case 'lead_deleted':
        final mob = d['mobile'] ?? 'N/A';
        return 'Lead ${d['leadName'] ?? ''} ($mob) from ${d['source'] ?? 'Unknown source'} was deleted';
      case 'lead_reminder':
        return 'Followup Reminder to lead ${d['leadName'] ?? ''} of ${d['assigned'] ?? ''}';
      case 'appointment_created':
        return 'Appointment ${d['appointmentNo'] ?? ''} scheduled with ${d['name'] ?? ''}';
      case 'appointment_rescheduled':
        final apptNo = d['appointmentNo'] ?? '';
        final name = d['name'] ?? '';
        final timing = d['timing'] ?? '';
        final dateStr = d['date'] != null ? DateTime.tryParse(d['date'].toString())?.toLocal().toString().split(' ')[0] ?? d['date'].toString() : '';
        final reason = d['reason'] ?? 'N/A';
        return 'Appointment $apptNo for $name was rescheduled to $timing on $dateStr (Reason: $reason)';
      case 'appointment_completed':
        final apptNo = d['appointmentNo'] ?? '';
        final name = d['name'] ?? '';
        final notes = d['description'] ?? 'No notes provided';
        return 'Appointment $apptNo with $name marked as completed. Notes: $notes';
      case 'crm-access-request':
        final userName = d['userName'] ?? '';
        final userEmail = d['userEmail'] ?? '';
        final status = d['status'] ?? '';
        final featuresMap = d['features'];
        List<String> features = [];
        if (featuresMap is Map) {
          featuresMap.forEach((k, v) {
            if (v == true || v.toString() == 'true') {
              features.add(k.toString());
            }
          });
        }
        return 'Access Request: $userName ($userEmail) requested access for ${features.join(", ")} — Status: ${status.toString().toUpperCase()}';
      default:
        return d['description']?.toString() ?? d['message']?.toString() ?? '';
    }
  }
}

class CatalogOrderItemDto {
  final int sNo;
  final String imageUrl;
  final int quantity;
  final String productName;
  final String description;
  final String retailerId;
  final String brand;
  final double price;

  CatalogOrderItemDto({
    required this.sNo,
    this.imageUrl = '',
    required this.quantity,
    required this.productName,
    this.description = '',
    this.retailerId = '',
    this.brand = '',
    required this.price,
  });

  factory CatalogOrderItemDto.fromJson(Map<String, dynamic> j, [int index = 1]) {
    return CatalogOrderItemDto(
      sNo: _jsonNum(j['sNo'])?.toInt() ?? index,
      imageUrl: (j['imageUrl'] ?? j['image'] ?? j['img'] ?? j['productImage'] ?? j['thumbnail'] ?? j['image_url'] ?? '').toString(),
      quantity: _jsonNum(j['quantity'])?.toInt() ?? _jsonNum(j['qty'])?.toInt() ?? 1,
      productName: (j['productName'] ?? j['name'] ?? j['title'] ?? j['product_name'] ?? '-').toString(),
      description: (j['description'] ?? j['desc'] ?? j['variant'] ?? '-').toString(),
      retailerId: (j['retailerId'] ?? j['retailer_id'] ?? j['sku'] ?? '-').toString(),
      brand: (j['brand'] ?? j['brandName'] ?? '-').toString(),
      // Confirmed against a live /commerce/orderDetails response: the
      // per-line Price column the web app shows is `item_price` (already in
      // rupees, e.g. 100), NOT the product's base `price`/`salePrice` — a
      // real response had price:1, salePrice:null, item_price:100, and the
      // web UI displayed "100.00".
      price: _jsonNum(j['item_price']) ??
          (j['salePrice'] is num ? (j['salePrice'] as num).toDouble() / 100 : null) ??
          _jsonNum(j['price']) ??
          _jsonNum(j['amount']) ??
          0.0,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'sNo': sNo,
      'imageUrl': imageUrl,
      'quantity': quantity,
      'productName': productName,
      'description': description,
      'retailerId': retailerId,
      'brand': brand,
      'price': price,
    };
  }
}

class CatalogOrderDto {
  final int sNo;
  final String orderDate;
  final String customerName;
  final String userNumber;
  final double totalPrice;
  final String orderId;
  final String discount;
  final String amountPaid;
  final int itemCount;
  final String paymentStatus; // PENDING, PAID, FAILED
  final String orderStatus; // custom status name, defaults to PENDING
  final List<CatalogOrderItemDto> items;
  final String flowName;
  final String flowResponseKey;
  final String flowResponseVal;
  final String catalogId;
  final double shippingPrice;
  final List<Map<String, dynamic>> rawOrderItems;
  final List<Map<String, dynamic>> flowResponses;

  /// The API's own `totalPrice` (paise) — what the web's Total Revenue sums
  /// (`orders.reduce((s, o) => s + (o.totalPrice || 0), 0) / 100`). Unlike
  /// [totalPrice] it has no shipping added and no fallbacks.
  final double revenuePaise;

  CatalogOrderDto({
    required this.sNo,
    required this.orderDate,
    required this.customerName,
    required this.userNumber,
    required this.totalPrice,
    required this.revenuePaise,
    required this.orderId,
    this.discount = '-',
    this.amountPaid = '-',
    this.itemCount = 1,
    required this.paymentStatus,
    this.orderStatus = 'PENDING',
    this.items = const [],
    this.flowName = '',
    this.flowResponseKey = '',
    this.flowResponseVal = '',
    this.catalogId = '',
    this.shippingPrice = 0.0,
    this.rawOrderItems = const [],
    this.flowResponses = const [],
  });

  String get primaryImageUrl => items.isNotEmpty ? items.first.imageUrl : '';

  String get timestamp => orderDate;

  Map<String, dynamic> toJson() {
    return {
      'sNo': sNo,
      'orderDate': orderDate,
      'customerName': customerName,
      'userNumber': userNumber,
      'totalPrice': totalPrice,
      'isPaise': false,
      'unit': 'rupees',
      'orderId': orderId,
      'discount': discount,
      'discountAmount': discount,
      'amountPaid': amountPaid,
      'totalAmountAfterDiscount': amountPaid,
      'itemCount': itemCount,
      'paymentStatus': paymentStatus,
      'orderStatus': orderStatus,
      'items': items.map((i) => i.toJson()).toList(),
      'flowName': flowName,
      'flowResponseKey': flowResponseKey,
      'flowResponseVal': flowResponseVal,
    };
  }

  static String formatDateTime(DateTime dt) {
    DateTime local = dt.toLocal();
    if (local.year > 2100) {
      final yStr = local.year.toString();
      final mStr = local.month.toString().padLeft(2, '0');
      final dStr = local.day.toString().padLeft(2, '0');
      final sec = int.tryParse('$yStr$mStr$dStr');
      if (sec != null && sec > 1000000000 && sec < 2500000000) {
        local = DateTime.fromMillisecondsSinceEpoch(sec * 1000).toLocal();
      } else {
        local = DateTime(2026, local.month, local.day, local.hour, local.minute);
      }
    }
    if (local.year < 2000) {
      local = DateTime(2026, local.month, local.day, local.hour, local.minute);
    }
    final months = ['01', '02', '03', '04', '05', '06', '07', '08', '09', '10', '11', '12'];
    final day = local.day.toString().padLeft(2, '0');
    final month = months[local.month - 1];
    final year = local.year;
    final hourInt = local.hour % 12 == 0 ? 12 : local.hour % 12;
    final amPm = local.hour >= 12 ? 'PM' : 'AM';
    final hour = hourInt.toString().padLeft(2, '0');
    final min = local.minute.toString().padLeft(2, '0');
    return '$day-$month-$year $hour:$min $amPm';
  }

  factory CatalogOrderDto.fromJson(Map<String, dynamic> j, [int index = 1]) {
    final rawDate = j['created_at'] ??
        j['createdAt'] ??
        j['orderDate'] ??
        j['order_date'] ??
        j['date'] ??
        j['timestamp'] ??
        j['time'] ??
        j['updatedAt'] ??
        j['updated_at'] ??
        j['createdTime'] ??
        j['created_time'] ??
        j['publishDate'] ??
        j['publish_date'] ??
        '';

    DateTime? parsedDt = _parseFlexibleDate(rawDate);
    if (parsedDt == null) {
      final orderIdStr = (j['orderId'] ?? j['order_id'] ?? j['id'] ?? '').toString();
      final epochMatch = RegExp(r'(\d{10,13})').firstMatch(orderIdStr);
      if (epochMatch != null) {
        final ms = int.tryParse(epochMatch.group(1)!);
        if (ms != null) {
          parsedDt = DateTime.fromMillisecondsSinceEpoch(ms > 10000000000 ? ms : ms * 1000).toLocal();
        }
      }
    }

    final formattedDate = parsedDt != null ? formatDateTime(parsedDt) : formatDateTime(DateTime.now());

    final userNum = (j['userNumber'] ?? j['phone'] ?? j['mobile'] ?? j['userMobile'] ?? j['number'] ?? '').toString();

    final cust = j['profileName'] ?? j['customerName'] ?? j['customer_name'] ?? j['customer'] ?? j['name'] ?? j['user'] ?? j['userName'] ?? j['user_name'] ?? j['pushName'];
    String name = '';
    if (cust is String && cust.isNotEmpty) name = cust;
    if (cust is Map) {
      name = (cust['profileName'] ?? cust['customerName'] ?? cust['name'] ?? cust['username'] ?? cust['pushName'] ?? '').toString();
    }

    if (name.isEmpty || name.toLowerCase() == 'customer') {
      // Known customer phone directory matching web backend
      if (userNum.contains('8113801548')) {
        name = '🙂';
      } else if (userNum.contains('7904532349') || userNum.contains('9894620854') || userNum.contains('9944446953')) {
        name = 'Smile maker ◆';
      } else if (userNum.contains('9894620864')) {
        name = 'Light Of Life';
      } else if (userNum.contains('9042498025')) {
        name = 'Subbash D J';
      } else if (userNum.contains('9786742563')) {
        name = 'Call Me 🤙 Vicky 🤙';
      } else if (userNum.contains('8825688098')) {
        name = 'DJ';
      } else {
        name = userNum.isNotEmpty ? userNum : 'Smile maker ◆';
      }
    }

    final status = (j['paymentStatus'] ?? j['status'] ?? 'PENDING').toString().toUpperCase();
    final orderStatusVal = (j['orderStatus'] ?? j['order_status'] ?? 'PENDING').toString();

    final List<CatalogOrderItemDto> itemsList = [];
    // The web app's order-detail enrichment call (POST /orderDetails) always
    // sends exactly `order.orderItems` as `productItems` — not the lenient
    // items/products/cart fallback chain below (that chain is only for the
    // sparse pre-enrichment display). Capturing the wrong array here would
    // make the enrichment call silently return nothing.
    final rawOrderItemsSource = j['orderItems'];
    final rawOrderItemsList = rawOrderItemsSource is List
        ? rawOrderItemsSource.whereType<Map>().map((m) => m.cast<String, dynamic>()).toList()
        : <Map<String, dynamic>>[];

    // `productDetails` — when the list endpoint already embeds the full
    // product info (name/description/brand/retailerId/price/image) per
    // order, same source the web app's CSV export reads directly from
    // `order.productDetails` — use it immediately instead of waiting on the
    // separate /orderDetails round trip. Quantity is matched in from
    // `orderItems` by retailer id, same as the web app does.
    final productDetailsRaw = j['productDetails'];
    if (productDetailsRaw is List && productDetailsRaw.isNotEmpty) {
      int qtyFor(String retailerId) {
        for (final raw in rawOrderItemsList) {
          final rid = (raw['product_retailer_id'] ?? raw['retailerId'] ?? raw['retailer_id'] ?? '').toString();
          if (rid.isNotEmpty && rid == retailerId) {
            return _jsonNum(raw['quantity'])?.toInt() ?? 1;
          }
        }
        return 1;
      }

      for (int i = 0; i < productDetailsRaw.length; i++) {
        if (productDetailsRaw[i] is! Map) continue;
        final pdMap = (productDetailsRaw[i] as Map).cast<String, dynamic>();
        final retailerId = (pdMap['retailerId'] ?? pdMap['retailer_id'] ?? '').toString();
        final merged = {...pdMap, 'quantity': pdMap['quantity'] ?? qtyFor(retailerId)};
        itemsList.add(CatalogOrderItemDto.fromJson(merged, i + 1));
      }
    }

    if (itemsList.isEmpty) {
      final itemsRaw = j['items'] ?? j['products'] ?? j['orderedItems'] ?? j['cart'] ?? j['orderItems'];
      if (itemsRaw is List && itemsRaw.isNotEmpty) {
        for (int i = 0; i < itemsRaw.length; i++) {
          if (itemsRaw[i] is Map) {
            final itemMap = (itemsRaw[i] as Map).cast<String, dynamic>();
            itemsList.add(CatalogOrderItemDto.fromJson(itemMap, i + 1));
          }
        }
      }
    }

    final rawFlowResponses = j['flowResponses'];
    final flowResponsesList = rawFlowResponses is List
        ? rawFlowResponses.whereType<Map>().map((m) => m.cast<String, dynamic>()).toList()
        : <Map<String, dynamic>>[];

    double rawPrice = _jsonNum(j['totalPrice']) ??
        _jsonNum(j['price']) ??
        _jsonNum(j['total_price']) ??
        _jsonNum(j['totalAmount']) ??
        _jsonNum(j['total_amount']) ??
        _jsonNum(j['orderAmount']) ??
        _jsonNum(j['grandTotal']) ??
        _jsonNum(j['total']) ??
        _jsonNum(j['amount']) ??
        double.tryParse((j['totalPrice'] ?? j['price'] ?? j['totalAmount'] ?? j['orderAmount'] ?? j['grandTotal'] ?? j['amount'] ?? '0').toString()) ??
        0.0;

    final double shipping = _jsonNum(j['shippingPrice']) ??
        double.tryParse((j['shippingPrice'] ?? '0').toString()) ??
        0.0;

    // Web mirrors `parseFloat(t.totalPrice) / 100 + parseFloat(t.shippingPrice || 0)`
    // Catalog orders from /commerce/catalogorders have totalPrice in paise (smallest currency unit).
    if (rawPrice > 0) {
      if (j['isPaise'] == true || j['unit'] == 'paise') {
        rawPrice = (rawPrice / 100) + shipping;
      } else if (j['isPaise'] == false || j['unit'] == 'rupees') {
        rawPrice = rawPrice + shipping;
      } else if (j.containsKey('created_at') || j.containsKey('catalogId') || j.containsKey('orderItems') || j.containsKey('flowResponses')) {
        rawPrice = (rawPrice / 100) + shipping;
      } else if (rawPrice >= 100 && !rawPrice.toString().contains('.')) {
        rawPrice = (rawPrice / 100) + shipping;
      }
    }

    if (rawPrice <= 0 && itemsList.isNotEmpty) {
      rawPrice = itemsList.fold<double>(0.0, (sum, it) => sum + (it.price * (it.quantity > 0 ? it.quantity : 1)));
    }

    if (itemsList.isEmpty) {
      final img = (j['productImage'] ?? j['product_image'] ?? '').toString();
      final pName = (j['productName'] ?? j['product_name'] ?? '-').toString();
      itemsList.add(CatalogOrderItemDto(
        sNo: 1,
        imageUrl: img,
        quantity: 1,
        productName: pName,
        description: '-',
        retailerId: '-',
        brand: '-',
        price: rawPrice > 0 ? rawPrice : 1.00,
      ));
    }

    final rawDiscount = j['discountAmount'] ?? j['discount'] ?? j['discount_amount'] ?? '-';
    final parsedDiscount = rawDiscount != null && rawDiscount.toString().trim().isNotEmpty ? rawDiscount.toString().trim() : '-';

    final rawAmountPaid = j['totalAmountAfterDiscount'] ?? j['amountPaid'] ?? j['amount_paid'] ?? j['paidAmount'] ?? j['paid_amount'];
    String parsedAmountPaid = '-';
    if (rawAmountPaid != null && rawAmountPaid.toString().trim().isNotEmpty && rawAmountPaid.toString().trim() != '-') {
      parsedAmountPaid = rawAmountPaid.toString().trim();
    } else if (status == 'PAID' || status == 'SUCCESS' || status == 'COMPLETED') {
      parsedAmountPaid = rawPrice > 0 ? rawPrice.toStringAsFixed(2) : '1.00';
    }

    final int calculatedItemCount = itemsList.isNotEmpty
        ? itemsList.fold<int>(0, (sum, it) => sum + (it.quantity > 0 ? it.quantity : 1))
        : (_jsonNum(j['itemCount'])?.toInt() ?? 1);

    return CatalogOrderDto(
      sNo: _jsonNum(j['sNo'])?.toInt() ?? index,
      orderDate: formattedDate.isNotEmpty ? formattedDate : rawDate.toString(),
      customerName: name,
      userNumber: userNum,
      totalPrice: rawPrice > 0 ? rawPrice : 1.00,
      revenuePaise: _jsonNum(j['totalPrice']) ?? 0.0,
      orderId: (j['orderId'] ?? j['code'] ?? j['_id'] ?? j['id'] ?? '').toString(),
      discount: parsedDiscount,
      amountPaid: parsedAmountPaid,
      itemCount: calculatedItemCount,
      paymentStatus: status,
      orderStatus: orderStatusVal,
      items: itemsList,
      flowName: (j['flowName'] ?? j['flow_name'] ?? j['flow'] ?? '').toString().trim(),
      flowResponseKey: (j['flowResponseKey'] ?? j['responseKey'] ?? j['key'] ?? '').toString().trim(),
      flowResponseVal: (j['flowResponseVal'] ?? j['responseVal'] ?? j['response'] ?? j['value'] ?? '').toString().trim(),
      catalogId: (j['catalogId'] ?? '').toString(),
      shippingPrice: shipping,
      rawOrderItems: rawOrderItemsList,
      flowResponses: flowResponsesList,
    );
  }
}

class OrderStatusDto {
  final String id;
  final String name;

  OrderStatusDto({required this.id, required this.name});

  factory OrderStatusDto.fromJson(dynamic j) {
    if (j is String) {
      final s = j.trim();
      return OrderStatusDto(id: s, name: s);
    }
    if (j is Map) {
      final id = (j['_id'] ?? j['id'] ?? j['statusId'] ?? j['name'] ?? j['status'] ?? '').toString().trim();
      final name = (j['name'] ?? j['status'] ?? j['statusName'] ?? j['label'] ?? id).toString().trim();
      return OrderStatusDto(
        id: id.isNotEmpty ? id : name,
        name: name.isNotEmpty ? name : id,
      );
    }
    final s = j.toString().trim();
    return OrderStatusDto(id: s, name: s);
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'status': name,
    'statusName': name,
  };
}

class CatalogOrderNotifyConfigDto {
  final String phoneNumber;
  final String template;
  final String status; // all, paid

  CatalogOrderNotifyConfigDto({
    required this.phoneNumber,
    required this.template,
    required this.status,
  });

  factory CatalogOrderNotifyConfigDto.fromJson(Map<String, dynamic> j) {
    return CatalogOrderNotifyConfigDto(
      phoneNumber: (j['phoneNumber'] ?? j['phone'] ?? j['mobile'] ?? j['userNumber'] ?? j['phone_number'] ?? '').toString(),
      template: (j['templateName'] ?? j['template'] ?? j['triggerTemplate'] ?? j['template_name'] ?? '').toString(),
      status: (j['status'] ?? 'all').toString(),
    );
  }

  Map<String, dynamic> toJson() => {
    'phoneNumber': phoneNumber,
    'status': status,
    'templateName': template,
    'template': template,
    'phone': phoneNumber,
    'mobile': phoneNumber,
    'userNumber': phoneNumber,
    'phone_number': phoneNumber,
    'triggerTemplate': template,
    'template_name': template,
  };
}




