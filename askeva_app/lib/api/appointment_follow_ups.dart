/// The web's Follow-up 1 and Follow-up 2 of the appointment alerts (New
/// Booking and Reschedule Booking, User and Business). Each is a message
/// with its own template, sent a set number of days or hours before the
/// appointment; Follow-up 2 must come closer to it than Follow-up 1.
library;

/// The two cards that have follow-ups, as on the web.
bool appointmentCardHasFollowUps(String card) => card == 'New Booking' || card == 'Reschedule Booking';

class AppointmentFollowUp {
  /// 'followUp1' or 'followUp2', the key the web saves it under.
  final String key;
  bool enabled;
  /// 'days' or 'hours'.
  String delayType;
  int delayValue;
  Map<String, dynamic>? template;
  Map<String, String> variables;
  String fileUrl;
  List fileList;

  AppointmentFollowUp(
    this.key, {
    this.enabled = false,
    required this.delayType,
    required this.delayValue,
    this.template,
    Map<String, String>? variables,
    this.fileUrl = '',
    List? fileList,
  })  : variables = variables ?? {},
        fileList = fileList ?? [];

  String get label => key == 'followUp1' ? 'Follow-up 1' : 'Follow-up 2';

  /// `1 day`, `3 days`, `1 hour`…, as the web stores it.
  String get delay => '$delayValue ${delayType == 'days' ? (delayValue == 1 ? 'day' : 'days') : (delayValue == 1 ? 'hour' : 'hours')}';

  int get totalHours => delayType == 'days' ? delayValue * 24 : delayValue;

  String get headerType => '${template?['headerType'] ?? ''}'.toLowerCase();

  bool get needsFile => const ['image', 'video', 'file'].contains(headerType);

  /// What the web saves for an enabled follow-up (it saves null when off).
  Map<String, dynamic> toJson() => {
        'template': template,
        'variables': variables,
        'fileUrl': fileUrl,
        'fileList': fileList,
        'delay': delay,
        'enabled': enabled,
      };
}

/// [saved] is the alert's `followUp1` / `followUp2`; when nothing is saved
/// the web starts Follow-up 1 at 1 day and Follow-up 2 at 1 hour.
AppointmentFollowUp appointmentFollowUpFrom(String key, Object? saved) {
  final f = saved is Map ? saved : const {};
  final delay = '${f['delay'] ?? (key == 'followUp1' ? '1 day' : '1 hour')}';
  final m = RegExp(r'(\d+)\s*(day|days|hour|hours)', caseSensitive: false).firstMatch(delay);
  final vars = f['variables'];
  return AppointmentFollowUp(
    key,
    enabled: f['enabled'] == true,
    delayType: m == null ? 'days' : (m.group(2)!.toLowerCase().contains('day') ? 'days' : 'hours'),
    delayValue: m == null ? 1 : int.parse(m.group(1)!),
    template: f['template'] is Map ? Map<String, dynamic>.from(f['template'] as Map) : null,
    variables: vars is Map ? {for (final e in vars.entries) '${e.key}': '${e.value ?? ''}'} : {},
    fileUrl: '${f['fileUrl'] ?? ''}',
    fileList: f['fileList'] is List ? List.from(f['fileList'] as List) : [],
  );
}

/// Delay types the web offers. Follow-up 2 only offers what stays before
/// Follow-up 1: Days when Follow-up 1 is more than a day, Hours when it is
/// more than an hour.
List<String> appointmentFollowUpDelayTypes(AppointmentFollowUp f, AppointmentFollowUp first) {
  if (f.key == 'followUp1') return const ['days', 'hours'];
  final h = first.totalHours;
  return [if (h > 24) 'days', if (h > 1) 'hours'];
}

/// Delay values the web offers: Follow-up 1 is 1–5 days or 1–23 hours;
/// Follow-up 2 is less than Follow-up 1.
List<int> appointmentFollowUpDelayValues(AppointmentFollowUp f, String type, AppointmentFollowUp first) {
  if (f.key == 'followUp1') return [for (var i = 1; i <= (type == 'days' ? 5 : 23); i++) i];
  final h = first.totalHours;
  final n = type == 'days' ? h ~/ 24 - 1 : (h - 1 > 23 ? 23 : h - 1);
  return [for (var i = 1; i <= n; i++) i];
}

/// `1 day`, `2 hours`, for the pickers.
String appointmentDelayText(int v, String type) =>
    '$v ${type == 'days' ? (v == 1 ? 'day' : 'days') : (v == 1 ? 'hour' : 'hours')}';

/// The web's check for the turned-on follow-ups: the first problem, worded
/// as the web words it, or null. [variablesOf] gives a template's variables.
String? appointmentFollowUpsError(List<AppointmentFollowUp> all, List<String> Function(Map<String, dynamic>) variablesOf) {
  for (final f in all) {
    if (f.enabled && f.template == null) return 'Please select a template for ${f.label}!';
  }
  for (final f in all) {
    if (!f.enabled) continue;
    for (final v in variablesOf(f.template!)) {
      if ((f.variables[v] ?? '').isEmpty) return 'Please map $v to an appointment field in ${f.key}!';
    }
    if (f.needsFile && f.fileUrl.isEmpty) return 'Please upload a ${f.headerType} file for ${f.key}!';
  }
  return null;
}
