/// The web's Follow-ups of the Leads "New Lead Creation Alert".
///
/// Up to three messages sent after a lead is created (only for leads created
/// with "Send new lead alert message" ticked). Each is sent N hours after
/// creation, or N days after it at a set time of day. They are stored inside
/// the alert as `followUps`.
library;

class LeadFollowUp {
  final int no;
  bool enabled;
  /// 'hours' or 'days'.
  String? delayType;
  int? delayValue;
  /// 'HH:mm', for days.
  String? time;
  /// The whole template, as the web stores it.
  Map<String, dynamic>? template;
  Map<String, String> mappings;
  String fileUrl;
  /// The rest of the stored form (kept as it was), and the web's file list.
  Map<String, dynamic> formData;
  List fileList;

  LeadFollowUp(
    this.no, {
    this.enabled = false,
    this.delayType,
    this.delayValue,
    this.time,
    this.template,
    Map<String, String>? mappings,
    this.fileUrl = '',
    Map<String, dynamic>? formData,
    List? fileList,
  })  : mappings = mappings ?? {},
        formData = formData ?? {},
        fileList = fileList ?? [];

  String get headerType => '${template?['headerType'] ?? ''}'.toLowerCase();

  /// The template asks for a file (an image, video or document header).
  bool get needsFile =>
      template != null &&
      const ['image', 'video', 'file', 'document'].contains(headerType) &&
      '${template?['headerContent'] ?? ''}'.trim().isNotEmpty;

  /// As the web sends it inside `followUps`.
  Map<String, dynamic> toJson() => {
        'followUpNo': no,
        'enabled': enabled,
        'template': template,
        'delayType': delayType,
        'delayValue': delayValue,
        'time': time,
        'formData': {
          'selectedVariableValuesObj': <String, dynamic>{},
          ...formData,
          'fileUrl': fileUrl,
          'variableMappings': mappings,
        },
        'fileList': fileList,
      };
}

int? _int(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}');

/// The three follow-ups saved in [alert] (the stored New Lead Creation Alert).
List<LeadFollowUp> leadFollowUpsFrom(Object? alert) {
  final saved = <int, Map>{};
  final list = alert is Map ? alert['followUps'] : null;
  if (list is List) {
    for (final f in list.whereType<Map>()) {
      final n = _int(f['followUpNo']);
      if (n != null && n >= 1 && n <= 3) saved[n] = f;
    }
  }
  return [
    for (final n in [1, 2, 3])
      () {
        final f = saved[n];
        if (f == null) return LeadFollowUp(n);
        final form = f['formData'] is Map ? Map<String, dynamic>.from(f['formData'] as Map) : <String, dynamic>{};
        final maps = form['variableMappings'];
        final type = '${f['delayType'] ?? ''}';
        final time = '${f['time'] ?? ''}';
        return LeadFollowUp(
          n,
          enabled: f['enabled'] == true,
          delayType: type == 'hours' || type == 'days' ? type : null,
          delayValue: _int(f['delayValue']),
          time: time.isEmpty ? null : time,
          template: f['template'] is Map ? Map<String, dynamic>.from(f['template'] as Map) : null,
          mappings: maps is Map ? {for (final e in maps.entries) '${e.key}': '${e.value ?? ''}'} : {},
          fileUrl: '${form['fileUrl'] ?? ''}',
          formData: form,
          fileList: f['fileList'] is List ? List.from(f['fileList'] as List) : [],
        );
      }(),
  ];
}

/// Complete enough for the next follow-up to be turned on.
bool leadFollowUpReady(LeadFollowUp f) =>
    f.enabled &&
    f.template != null &&
    f.delayType != null &&
    (f.delayValue ?? 0) > 0 &&
    (f.delayType == 'hours' || (f.time ?? '').isNotEmpty);

/// Follow-up [no] can be turned on only when the one before it is ready.
bool leadFollowUpCanEnable(List<LeadFollowUp> all, int no) => no == 1 || leadFollowUpReady(all[no - 2]);

/// Turning one off also turns off the ones after it.
void setLeadFollowUpEnabled(List<LeadFollowUp> all, int no, bool on) {
  all[no - 1].enabled = on;
  if (!on) {
    for (final f in all.where((f) => f.no > no)) {
      f.enabled = false;
    }
  }
}

/// After a follow-up set in days, the next ones can only be in days too.
List<String> leadFollowUpDelayTypes(List<LeadFollowUp> all, int no) {
  for (var n = no - 1; n >= 1; n--) {
    final f = all[n - 1];
    if (f.enabled && f.delayType != null) return f.delayType == 'days' ? const ['days'] : const ['days', 'hours'];
  }
  return const ['days', 'hours'];
}

/// Changing the delay type clears the value and time; choosing days also
/// clears any later follow-up set in hours.
void setLeadFollowUpDelayType(List<LeadFollowUp> all, int no, String type) {
  all[no - 1]
    ..delayType = type
    ..delayValue = null
    ..time = null;
  if (type == 'days') {
    for (final g in all.where((g) => g.no > no && g.delayType == 'hours')) {
      g
        ..delayType = null
        ..delayValue = null
        ..time = null;
    }
  }
}

int _minutes(LeadFollowUp f) {
  if (f.delayType == 'hours') return (f.delayValue ?? 0) * 60;
  final parts = (f.time ?? '0:0').split(':').map((p) => int.tryParse(p) ?? 0).toList();
  return (f.delayValue ?? 0) * 1440 + parts[0] * 60 + (parts.length > 1 ? parts[1] : 0);
}

/// `2 hours` / `1 day at 10:00 AM`, as the web words it.
String leadFollowUpLabel(LeadFollowUp f) {
  final v = f.delayValue ?? 0;
  if (f.delayType == 'hours') return '$v hour${v == 1 ? '' : 's'}';
  final parts = (f.time ?? '0:0').split(':').map((p) => int.tryParse(p) ?? 0).toList();
  final h = parts[0], m = parts.length > 1 ? parts[1] : 0;
  final h12 = h % 12 == 0 ? 12 : h % 12;
  return '$v day${v == 1 ? '' : 's'} at $h12:${m.toString().padLeft(2, '0')} ${h < 12 ? 'AM' : 'PM'}';
}

/// The web's check before saving: the first problem, worded as the web
/// words it, or null when every turned-on follow-up is complete.
/// [variablesOf] gives a template's variables.
String? leadFollowUpsError(List<LeadFollowUp> all, List<String> Function(Map<String, dynamic>) variablesOf) {
  ({String type, int minutes, int no, String label})? prev;
  for (final f in all) {
    if (!f.enabled) continue;
    String err(String m) => 'Follow-up ${f.no}: $m';
    if (f.no > 1 && !all[f.no - 2].enabled) return err('Please set up Follow-up ${f.no - 1} first.');
    final tpl = f.template;
    if (tpl == null) return err('No template selected. Please choose a template.');
    if (f.delayType == null) return err('Please choose a Delay Type (Days or Hours).');
    if (f.delayType == 'hours' && (f.delayValue ?? 0) <= 0) return err('Please choose how many hours after lead creation.');
    if (f.delayType == 'days') {
      if ((f.delayValue ?? 0) <= 0) return err('Please enter the number of days after lead creation.');
      if ((f.time ?? '').isEmpty) return err('Please select the time of day.');
    }
    if (f.needsFile && f.fileUrl.trim().isEmpty) return err('Please upload the ${f.headerType} file for this template.');
    for (final v in variablesOf(tpl)) {
      if ((f.mappings[v] ?? '').isEmpty) return err('Please map the template variable "$v" to a lead field.');
    }
    final mins = _minutes(f);
    final p = prev;
    if (p != null && p.type == f.delayType && mins <= p.minutes) {
      return err('It is set to ${leadFollowUpLabel(f)}, which is not later than Follow-up ${p.no} (${p.label}). '
          'Each follow-up must be scheduled after the previous one.');
    }
    prev = (type: f.delayType!, minutes: mins, no: f.no, label: leadFollowUpLabel(f));
  }
  return null;
}
