/// Finding the lead that belongs to a chat, by its WhatsApp number.
///
/// A lead stores its number in parts (`countryCode` 91, `mobile` 9360474181,
/// sometimes `fullMobile` 919360474181) while a chat is known by the full
/// number, often with formatting. The chat's "Add to Leads" menu and the
/// Profile sheet's "Lead Status" use the same test, so the menu never offers
/// to add a contact the Profile already shows as a lead.
library;

import 'dto.dart';

String _digits(Object? v) => (v ?? '').toString().replaceAll(RegExp(r'\D'), '');

/// What to search the leads list for: the number's last 10 digits, which
/// match a lead whether or not it was saved with its country code.
String leadSearchDigits(String number) {
  final d = _digits(number);
  return d.length > 10 ? d.substring(d.length - 10) : d;
}

/// Whether [lead] is the contact with WhatsApp number [number]: its full
/// mobile, mobile, or country code + mobile is that number (as the web
/// checks), or — for numbers of 10+ digits — it ends in the same last 10.
bool leadMatchesPhone(LeadDto lead, String number) {
  final chat = _digits(number);
  if (chat.isEmpty) return false;
  final mobile = _digits(lead.mobile);
  if (mobile.isEmpty) return false;
  final full = '${_digits(lead.countryCode)}$mobile';
  final fullMobile = _digits(lead.rawJson?['fullMobile']);
  if (mobile == chat || full == chat || (fullMobile.isNotEmpty && fullMobile == chat)) return true;
  if (chat.length < 10) return false;
  final last10 = leadSearchDigits(chat);
  return mobile.endsWith(last10) || full.endsWith(last10);
}
