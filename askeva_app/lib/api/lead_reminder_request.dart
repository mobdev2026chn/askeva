/// The web's rules for setting a lead reminder.
///
/// The server sends a reminder to the WhatsApp number in `sendTo`, using the
/// Leads Business Alert template. Without that number it has nowhere to send
/// it, and the reminder stays "Pending" for ever.
library;

String _s(Object? v) => (v ?? '').toString().trim();

/// The agent's mobile number as the agents list gives it (`mobilenumber` on
/// the web), or '' when it has none.
String leadAgentMobile(Map<String, dynamic> agent) {
  for (final k in ['mobilenumber', 'mobileNumber', 'mobile', 'phone', 'phoneNumber']) {
    final v = _s(agent[k]);
    if (v.isNotEmpty) return v;
  }
  return '';
}

/// The agents-list entry for [nameOrEmail]: matched by email first (the web
/// stores the email), then by the name the app shows.
Map<String, dynamic>? findLeadAgent(
  String nameOrEmail,
  List<Map<String, dynamic>> agents,
  String Function(Map<String, dynamic>) displayName,
) {
  final want = nameOrEmail.trim().toLowerCase();
  if (want.isEmpty) return null;
  for (final a in agents) {
    if (_s(a['email']).toLowerCase() == want) return a;
  }
  for (final a in agents) {
    if (displayName(a).trim().toLowerCase() == want) return a;
  }
  return null;
}

/// The agent's email, which is what the web saves in `assigned`; [nameOrEmail]
/// itself when the agent isn't in the list.
String leadAgentEmail(
  String nameOrEmail,
  List<Map<String, dynamic>> agents,
  String Function(Map<String, dynamic>) displayName,
) {
  final a = findLeadAgent(nameOrEmail, agents, displayName);
  final email = a == null ? '' : _s(a['email']);
  return email.isNotEmpty ? email : nameOrEmail.trim();
}

/// `YYYY-MM-DD HH:mm:ss` in the phone's local time, as the web sends it.
String leadReminderDate(DateTime when) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${when.year}-${two(when.month)}-${two(when.day)} '
      '${two(when.hour)}:${two(when.minute)}:${two(when.second)}';
}

/// Exactly the web's POST /lead-configuration/leads/{id}/reminders body.
Map<String, dynamic> leadReminderBody({
  required String description,
  required DateTime when,
  required String agentEmail,
  required String sendTo,
}) =>
    {
      'description': description,
      'date': leadReminderDate(when),
      'assigned': agentEmail,
      'sendTo': sendTo,
      'isNotified': false,
    };

/// As on the web, reminders need the Business Alert turned on: it is the
/// message the reminder is sent with. [alerts] is GET /lead-configuration/alerts.
bool leadBusinessAlertOn(Map<String, dynamic> alerts) {
  final b = alerts['businessAlert'];
  if (b is! Map) return false;
  final v = b['active'];
  return v == true || v?.toString().toLowerCase() == 'true';
}

const kReminderNeedsBusinessAlert = 'Business Alert configuration is required to create reminders. '
    'Please go to Lead Configuration → Reminders → Business Alert and turn on the alert first';

/// Whether the Business Alert has a template saved. Reminders are sent with
/// it: without one the server leaves them Pending or fails them with
/// "Missing required job data: mobileNumber or templateId".
bool leadBusinessAlertHasTemplate(Map<String, dynamic> alerts) {
  final b = alerts['businessAlert'];
  if (b is! Map) return false;
  final t = b['template'];
  return t is Map && '${t['_id'] ?? t['templateId'] ?? t['id'] ?? ''}'.isNotEmpty;
}

const kReminderNeedsBusinessTemplate = 'The Business Alert has no template, so this reminder could not be sent. '
    'Go to Lead Configuration → Reminders → Business Alert, select a template and save it first.';

/// The agent whose chat a new or reassigned lead goes to, as the web picks
/// it: the agent with this [email], only when they are an `agent` with Leads
/// access (never a superadmin). Null when the chat is not handed over.
String? leadChatAgentId(String email, List<Map<String, dynamic>> agents) {
  if (email.trim().isEmpty) return null;
  final a = agents.where((x) => '${x['email'] ?? ''}' == email).firstOrNull;
  if (a == null) return null;
  final type = a['agentType'];
  if (a['role'] != 'agent' || !(type is Map && type['leads'] == true)) return null;
  final id = '${a['_id'] ?? a['id'] ?? ''}';
  return id.isEmpty ? null : id;
}
