import 'dto.dart';

/// The web's "Download Appointments" file (Appointments › Bookings).
///
/// Same 13 columns, same order and same date formats as the web. Every cell
/// is quoted, so names with commas stay in one column.
const List<String> kAppointmentExportHeaders = [
  'S.No.',
  'ID',
  'Name',
  'Age',
  'DOB',
  'Mobile',
  'Appointment Date',
  'Appointment Timing',
  'Agent Name',
  'Department',
  'Payment',
  'Status',
  'Created At',
];

String appointmentsCsv(List<AppointmentDto> appointments) {
  final rows = <List<String>>[
    kAppointmentExportHeaders,
    for (var i = 0; i < appointments.length; i++) _row(i + 1, appointments[i]),
  ];
  return rows.map((r) => r.map(_cell).join(',')).join('\n');
}

/// `appointments_<tab>_<YYYY-MM-DD>.csv`, e.g. appointments_current_2026-12-11.csv.
String appointmentsExportFilename(String tab, DateTime now) {
  final key = tab.trim().toLowerCase();
  return 'appointments_${key.isEmpty ? 'current' : key}_${now.year}-${_two(now.month)}-${_two(now.day)}.csv';
}

List<String> _row(int sno, AppointmentDto a) {
  final j = a.rawJson;
  String text(Object? v) => v == null ? '' : v.toString();
  final rawMobile = j['mobile'] ?? j['mobileNumber'];
  return [
    '$sno',
    text(j['appointmentNo'] ?? (a.code.isEmpty ? null : a.code)),
    text(j['name'] is String ? j['name'] : (a.name.isEmpty ? null : a.name)),
    text(j['age']),
    _date(j['dob']),
    text(rawMobile ?? (a.mobile.isEmpty ? null : a.mobile)),
    _date(j['appointmentDate']),
    text(j['timing'] ?? (a.timing.isEmpty ? null : a.timing)),
    a.agent,
    text(j['department'] is String ? j['department'] : (a.department.isEmpty ? null : a.department)),
    text(j['payment']),
    text(j['status']),
    _date(j['createdAt'], withTime: true),
  ];
}

/// DD/MM/YYYY (plus HH:mm) in the phone's local time, as the web shows it.
/// Text that isn't a date is kept as it is.
String _date(Object? v, {bool withTime = false}) {
  if (v == null) return '';
  final s = v.toString().trim();
  if (s.isEmpty) return '';
  final d = DateTime.tryParse(s);
  if (d == null) return s;
  final l = d.isUtc ? d.toLocal() : d;
  final date = '${_two(l.day)}/${_two(l.month)}/${l.year}';
  return withTime ? '$date ${_two(l.hour)}:${_two(l.minute)}' : date;
}

String _two(int n) => n.toString().padLeft(2, '0');

String _cell(String v) => '"${v.replaceAll('"', '""')}"';
