import 'api_client.dart';
import 'dto.dart';

/// Shared recipient resolution for Business Alerts (tickets, leads, appointments).
///
/// Agent records from GET /v1/agents/agents keep the display name in
/// `username` and the WhatsApp number (country code included) in
/// `mobilenumber` — the fields the alert senders previously never read, so
/// the assigned agent was never found.

String agentNameOf(Map a) =>
    (a['username'] ?? a['name'] ?? a['displayName'] ?? '').toString().trim();

String agentMobileOf(Map a) =>
    (a['mobilenumber'] ?? a['mobileNumber'] ?? a['mobile'] ?? a['phone'] ?? a['contactNumber'] ?? '')
        .toString()
        .trim();

/// Finds an active agent by username / name / email / id.
Future<Map<String, dynamic>?> findAgent(ApiClient client, String assigned) async {
  final key = assigned.trim().toLowerCase();
  if (key.isEmpty) return null;
  try {
    final res = await client.get('/agents/agents', query: {'activeOnly': 'true'});
    final raw = (res is Map && res['data'] is List) ? res['data'] as List : (res is List ? res : const []);
    for (final a in raw.whereType<Map>()) {
      final candidates = [
        a['username'], a['name'], a['displayName'], a['email'], a['_id'], a['id'], a['agentId'],
      ];
      if (candidates.any((c) => c != null && c.toString().trim().toLowerCase() == key)) {
        return a.cast<String, dynamic>();
      }
    }
  } catch (_) {}
  return null;
}

/// Who receives a Business Alert: the number saved on the alert config (if
/// any) plus the assigned agent's own number, de-duplicated, as `+<digits>`.
/// Falls back to the signed-in user's number when neither resolves.
Future<List<String>> resolveBusinessAlertRecipients(
  ApiClient client, {
  String configured = '',
  String agentMobile = '',
  String assigned = '',
}) async {
  final out = <String>[];
  bool add(String raw) {
    final digits = formatCleanMobileNumber(raw);
    if (digits.length < 8) return false;
    final r = '+$digits';
    if (!out.contains(r)) out.add(r);
    return true;
  }

  add(configured);

  if (!add(agentMobile)) {
    if (RegExp(r'^\+?[\d\s-]{10,}$').hasMatch(assigned.trim())) {
      add(assigned);
    } else {
      final agent = await findAgent(client, assigned);
      if (agent != null) add(agentMobileOf(agent));
    }
  }

  if (out.isEmpty) {
    try {
      final res = await client.get('/users/profile');
      if (res is Map) {
        final u = (res['data'] is Map) ? res['data'] as Map : res;
        add((u['mobilenumber'] ?? u['mobile'] ?? u['phone'] ?? u['contactNumber'] ?? '').toString());
      }
    } catch (_) {}
  }
  return out;
}
