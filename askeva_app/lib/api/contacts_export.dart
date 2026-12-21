/// Contacts › Export, in the same format as my.askeva.io's export.
library;

import 'dto.dart';

/// The web's "Export Contacts" columns, in its order and with its headers.
const kContactsExportColumns = ['SNo', 'contactName', 'countryCode', 'phoneNumber', 'tags', 'groups', 'isBlocked'];

String _digits(Object? v) => (v ?? '').toString().replaceAll(RegExp(r'\D'), '');

/// The number without its country code. Contacts saved before the server
/// kept `phoneNumber` separately only have the full `contactNumber`, so the
/// country code is taken off that instead of leaving the column empty.
String _phoneNumber(ContactDto c, String countryCode) {
  final saved = (c.customAttributes['phoneNumber'] ?? '').toString().trim();
  if (saved.isNotEmpty) return saved;
  final full = _digits(c.contactNumber);
  final cc = _digits(countryCode);
  if (cc.isNotEmpty && full.length > cc.length && full.startsWith(cc)) return full.substring(cc.length);
  return full;
}

bool _isTrue(Object? v) => v == true || v.toString().toLowerCase() == 'true';

String _cell(Object? v) => '"${(v ?? '').toString().replaceAll('"', '""')}"';

/// All the given contacts as the web's CSV: S.No, name, country code, number,
/// tags, groups and blocked (Yes/No) — nothing else. System fields
/// (createdAt, updatedAt…) and the account's attribute keys used to be dumped
/// here as extra columns.
String contactsExportCsv(List<ContactDto> contacts) {
  final rows = <String>[kContactsExportColumns.join(',')];
  for (var i = 0; i < contacts.length; i++) {
    final c = contacts[i];
    final cc = (c.customAttributes['countryCode'] ?? '').toString().trim();
    rows.add([
      '${i + 1}',
      c.contactName,
      cc,
      _phoneNumber(c, cc),
      c.tags.join(', '),
      c.groups.join(', '),
      _isTrue(c.customAttributes['isBlocked']) ? 'Yes' : 'No',
    ].map(_cell).join(','));
  }
  return rows.join('\n');
}

String _plainCell(Object? v) {
  final s = (v ?? '').toString();
  return RegExp(r'[",\r\n]').hasMatch(s) ? '"${s.replaceAll('"', '""')}"' : s;
}

/// Opt-Out › Unsubscribed / Blocked › Export, as the web writes it: S.No,
/// Name ("-" when there is none), Mobile number, and Date & Time in local
/// time as dd/MM/yyyy hh:mm AM/PM ("N/A" when there is none). [nameOf]
/// gives the name to write; by default the WhatsApp profile name.
String optOutContactsCsv(List<UnsubscribedContactDto> contacts, {String Function(UnsubscribedContactDto c)? nameOf}) {
  String two(int n) => n.toString().padLeft(2, '0');
  String when(DateTime? d) {
    if (d == null) return 'N/A';
    final l = d.toLocal();
    final h12 = l.hour % 12 == 0 ? 12 : l.hour % 12;
    return '${two(l.day)}/${two(l.month)}/${l.year} ${two(h12)}:${two(l.minute)} ${l.hour < 12 ? 'AM' : 'PM'}';
  }

  final rows = <String>['S.No,Name,Mobile number,Date & Time'];
  for (var i = 0; i < contacts.length; i++) {
    final c = contacts[i];
    final name = (nameOf?.call(c) ?? c.profileName).trim();
    rows.add([i + 1, name.isEmpty ? '-' : name, c.contactNumber, when(c.lastMessageTime)].map(_plainCell).join(','));
  }
  return rows.join('\n');
}

/// blocked_contacts_2026-12-10.csv / unsubscribed_contacts_2026-12-10.csv
String optOutExportFileName({required bool blocked, DateTime? now}) {
  final d = now ?? DateTime.now();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${blocked ? 'blocked' : 'unsubscribed'}_contacts_${d.year}-${two(d.month)}-${two(d.day)}.csv';
}

/// Fields the web leaves out of a single contact's export: its id, the
/// number split into parts (the full number is already there), and stray
/// keys some accounts' data carries.
const _singleExportSkip = {'_id', 'id', '__v', 'countryCode', 'CA', 'hyy', 'value', 'hi', 'hey', 'Parvez', 'phoneNumber'};

final _isoDate = RegExp(r'^\d{4}-\d{2}-\d{2}(T[\d:.Z]+)?$');

String _singleValue(Object? v) {
  if (v == null) return '';
  if (v is bool) return v ? 'Yes' : 'No';
  if (v is List) return v.map((e) => e is Map ? (e['label'] ?? e['name'] ?? '') : e).join(' | ');
  final s = v.toString();
  if (_isoDate.hasMatch(s.trim())) {
    final d = DateTime.tryParse(s.trim());
    if (d != null) {
      final l = d.toLocal();
      String two(int n) => n.toString().padLeft(2, '0');
      return '${two(l.day)}/${two(l.month)}/${l.year} ${two(l.hour)}:${two(l.minute)}:${two(l.second)}';
    }
  }
  return s;
}

/// One contact (the "Export" action on a contact) as the web writes it:
/// every field that has a value, minus the ones above, with dates readable.
String contactExportCsv(Map<String, dynamic> contact) {
  final keys = [
    for (final e in contact.entries)
      if (!_singleExportSkip.contains(e.key) && e.value != null && e.value is! Map) e.key,
  ];
  return '${keys.join(',')}\n${keys.map((k) => _cell(_singleValue(contact[k]))).join(',')}';
}
