import 'app_scope.dart';

/// Creating a lead from a chat — the chat's ⋮ "Add to Leads" and the
/// Profile's Lead Status "Add to Leads" — saved the way the web's Live Chat
/// saves it: source "Chat-Sync", today's lead date, a "Created from WhatsApp
/// contact" description, the contact's email, company and tags, and a round
/// robin agent when auto-assign is on.

/// The web's split of a chat number into (country code, mobile): the last 10
/// digits are the mobile, the 1–3 before them the country code; a number of
/// 10 digits or fewer is an Indian mobile.
(String, String) splitChatNumber(String number) {
  final c = number.replaceAll(RegExp(r'\D'), '');
  if (c.length > 10) {
    final m = RegExp(r'^(\d{1,3})(\d{10})$').firstMatch(c);
    if (m != null) return (m.group(1)!, m.group(2)!);
    return (c.substring(0, c.length - 10), c.substring(c.length - 10));
  }
  return ('91', c);
}

/// The agents the web rotates new chat leads through: active leads agents
/// with an email, never the superadmin.
List<Map<String, dynamic>> chatLeadAgents(List<Map<String, dynamic>> agents) => agents.where((a) {
      final type = a['agentType'];
      return a['role']?.toString() != 'superadmin' &&
          type is Map &&
          type['leads'] == true &&
          a['active'] == true &&
          (a['email']?.toString().trim() ?? '').isNotEmpty;
    }).toList();

/// The lead the web creates for chat [number]. [name] is the chat's display
/// name; [contact] the contact record (`searchByNumber(...)['contact']`).
Map<String, dynamic> chatLeadBody({
  required String name,
  required String number,
  Map<String, dynamic>? contact,
  String? assignee,
  DateTime? now,
}) {
  final digits = number.replaceAll(RegExp(r'\D'), '');
  final (cc, mobile) = splitChatNumber(digits);
  String text(Object? v) => v?.toString().trim() ?? '';

  // The web's order: WhatsApp profile name, then the saved contact name,
  // then the number. A chat with no name shows its number as its name.
  final shown = text(name);
  final hasName = shown.isNotEmpty && shown.replaceAll(RegExp(r'\D'), '') != digits;
  final contactName = text(contact?['contactName'] ?? contact?['name']);
  final leadName = hasName ? shown : (contactName.isNotEmpty ? contactName : digits);

  final rawTags = contact?['tags'];
  final tags = rawTags is List
      ? rawTags
          .map((t) => t is Map ? text(t['name'] ?? t['tag'] ?? t['label']) : text(t))
          .where((t) => t.isNotEmpty)
          .toList()
      : <String>[];

  final agent = assignee?.trim() ?? '';
  return {
    'name': leadName,
    'countryCode': cc,
    'mobile': mobile,
    'fullMobile': digits,
    'email': text(contact?['email']),
    'company': text(contact?['company']),
    'status': 'New Lead',
    'source': 'Chat-Sync',
    'position': '',
    'product': '',
    'address': '',
    'website': '',
    'city': '',
    'leadValue': 0,
    'country': '',
    'leadDate': (now ?? DateTime.now()).toUtc().toIso8601String(),
    'description': 'Created from WhatsApp contact: ${hasName ? shown : digits}',
    'tags': tags,
    'assigned': agent,
    'assignedAgent': agent,
  };
}

int _chatLeadTurn = 0;

/// Saves chat [number] as a lead, as the web does. Pass [contact] when it's
/// already loaded; otherwise it's looked up. Throws when the save fails.
Future<void> createLeadFromChat(
  AppServices services, {
  required String name,
  required String number,
  Map<String, dynamic>? contact,
}) async {
  if (contact == null) {
    try {
      final c = (await services.contacts.searchByNumber(number))?['contact'];
      if (c is Map) contact = c.cast<String, dynamic>();
    } catch (_) {}
  }

  String? assignee;
  try {
    if (await services.leads.fetchAssignmentMode() == 'round_robin') {
      final pool = chatLeadAgents(await services.agents.fetchAgents());
      if (pool.isNotEmpty) {
        assignee = pool[_chatLeadTurn % pool.length]['email'].toString();
        _chatLeadTurn++;
      }
    }
  } catch (_) {}

  await services.leads.createLead(chatLeadBody(name: name, number: number, contact: contact, assignee: assignee));
}
