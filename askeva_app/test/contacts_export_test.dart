import 'package:askeva_app/api/contacts_export.dart';
import 'package:askeva_app/api/dto.dart';
import 'package:flutter_test/flutter_test.dart';

// Contacts › Export writes the web's columns only — not every field the
// server keeps (createdAt, the account's attribute keys 1/2/10/PinCode, …).
void main() {
  ContactDto contact(Map<String, dynamic> j) => ContactDto.fromJson(j);

  test('bulk export has exactly the web columns', () {
    final csv = contactsExportCsv([
      contact({
        '_id': 'c1',
        'contactName': 'Navi "N"',
        'contactNumber': '919360474181',
        'countryCode': '91',
        'phoneNumber': '9360474181',
        'groups': ['new', 'vip'],
        'tags': ['hot'],
        'isBlocked': false,
        // Fields that must not become columns:
        '1': 'x',
        '2': 'y',
        '10': 'z',
        'PinCode': '600001',
        'createdAt': '2026-11-15T05:00:08.000Z',
        'updatedAt': '2026-12-01T11:01:45.000Z',
        'roomId': 'r1',
        '__v': 0,
      }),
      contact({
        '_id': 'c2',
        'contactName': 'Old contact',
        'contactNumber': '971501234567',
        'countryCode': '971',
        'isBlocked': true,
      }),
    ]);
    final lines = csv.split('\n');
    expect(lines.first, 'SNo,contactName,countryCode,phoneNumber,tags,groups,isBlocked');
    expect(lines[1], '"1","Navi ""N""","91","9360474181","hot","new, vip","No"');
    expect(lines[2], '"2","Old contact","971","501234567","","","Yes"',
        reason: 'a contact without phoneNumber gets it from its full number');
    expect(lines, hasLength(3));
    for (final junk in ['PinCode', 'createdAt', 'updatedAt', 'roomId', '__v']) {
      expect(lines.first.contains(junk), isFalse, reason: '$junk is not a column');
    }
  });

  test('one contact export leaves out ids and split numbers, dates readable', () {
    final csv = contactExportCsv({
      '_id': 'c1',
      '__v': 0,
      'contactName': 'Navi',
      'contactNumber': '919360474181',
      'countryCode': '91',
      'phoneNumber': '9360474181',
      'CA': 'x',
      'groups': ['new', 'vip'],
      'isBlocked': false,
      'email': null,
      'createdAt': '2026-11-15T05:00:08.000Z',
    });
    final lines = csv.split('\n');
    expect(lines.first, 'contactName,contactNumber,groups,isBlocked,createdAt');
    final l = DateTime.utc(2026, 11, 15, 5, 0, 8).toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    expect(lines[1], '"Navi","919360474181","new | vip","No","${two(l.day)}/${two(l.month)}/${l.year} ${two(l.hour)}:${two(l.minute)}:${two(l.second)}"');
  });
}
