import 'api_client.dart';
import 'dto.dart';
import 'session.dart';

/// Contacts groups + per-contact update/tags + number lookup, against
/// apiv2.askeva.io/v1/contacts/* (mirrors the web app's chat_service contacts calls).
/// Note: the backend has no "list all contacts" GET — the Contacts list is
/// derived from the leads API; these endpoints cover groups + per-contact ops.
class ContactsRepository {
  final ApiClient client;
  final Session session;
  ContactsRepository(this.client, this.session);

  /// GET /v1/contacts/groups -> { data:[ { _id, name, count } ] }
  Future<List<Map<String, dynamic>>> fetchGroups() async {
    final res = await client.get('/contacts/groups');
    final list = (res is Map && res['data'] is List) ? res['data'] as List : (res is List ? res : const []);
    return list.whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
  }

  /// POST /v1/contacts/groups  { name }
  Future<void> createGroup(String name) async {
    await client.post('/contacts/groups', body: {'name': name});
  }

  /// DELETE /v1/contacts/groups  { id }
  Future<void> deleteGroup(String id) async {
    await client.delete('/contacts/groups', body: {'id': id});
  }

  // ── Manage Groups actions, the same calls my.askeva.io makes ──────────────
  // The web identifies a group by its name in these calls.

  /// PATCH /v1/contacts/groups/:name  { id: name, newName }
  Future<void> renameGroupByName(String name, String newName) async {
    await client.patch('/contacts/groups/${Uri.encodeComponent(name)}', body: {'id': name, 'newName': newName});
  }

  /// DELETE /v1/contacts/groups/:name  { id: name }
  Future<void> deleteGroupByName(String name) async {
    await client.delete('/contacts/groups/${Uri.encodeComponent(name)}', body: {'id': name});
  }

  /// POST /v1/contacts/moveGroup  { currentGroup, newGroup }: moves the
  /// contacts of [currentGroup] into [newGroup].
  Future<void> moveGroup({required String currentGroup, required String newGroup}) async {
    await client.post('/contacts/moveGroup', body: {'currentGroup': currentGroup, 'newGroup': newGroup});
  }

  /// POST /v1/contacts/copyGroup  { currentGroup, sourceGroup }: copies the
  /// contacts of [sourceGroup] into [currentGroup]. Returns the server reply.
  Future<Map<String, dynamic>> copyGroup({required String currentGroup, required String sourceGroup}) async {
    final res = await client.post('/contacts/copyGroup', body: {'currentGroup': currentGroup, 'sourceGroup': sourceGroup});
    return res is Map ? res.cast<String, dynamic>() : <String, dynamic>{};
  }

  /// POST /v1/contacts/groupsByName  { group } -> { data: [contact, …] }:
  /// every contact in a group, for Export.
  Future<List<Map<String, dynamic>>> fetchContactsInGroup(String group) async {
    final res = await client.post('/contacts/groupsByName', body: {'group': group});
    final list = (res is Map && res['data'] is List) ? res['data'] as List : (res is List ? res : const []);
    return list.whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
  }

  /// GET /v1/drip-marketing/workflows → group → name of the active drip
  /// campaign using it. The web won't rename, move or delete such a group.
  Future<Map<String, String>> fetchDripLockedGroups() async {
    final res = await client.get('/drip-marketing/workflows');
    final list = (res is Map && res['data'] is List) ? res['data'] as List : (res is List ? res : const []);
    final locks = <String, String>{};
    for (final w in list.whereType<Map>()) {
      if (w['status'] != 'active' || w['isCompleted'] == true) continue;
      final trigger = (w['nodes'] as List? ?? const []).whereType<Map>().where((n) => n['type'] == 'trigger').firstOrNull;
      final data = trigger?['data'];
      if (data is! Map || data['contactSourceType'] != 'existing_group') continue;
      final name = (w['name'] ?? w['workflowId'] ?? 'an active drip campaign').toString();
      for (final g in (data['selectedContactGroupIds'] as List? ?? const [])) {
        if (g != null) locks.putIfAbsent(g.toString(), () => name);
      }
    }
    return locks;
  }

  /// POST /v1/contacts/searchByNumber  { contactNumber }
  Future<Map<String, dynamic>?> searchByNumber(String number) async {
    final res = await client.post('/contacts/searchByNumber', body: {'contactNumber': number});
    if (res is Map) {
      final map = res.cast<String, dynamic>();
      if (map.containsKey('contact') || map.containsKey('session')) {
        return map;
      }
      if (map['data'] is Map) {
        return (map['data'] as Map).cast<String, dynamic>();
      }
      return map;
    }
    return null;
  }

  /// PATCH /v1/contacts/id/{id}  (full contact update)
  Future<void> updateContact(String id, Map<String, dynamic> body) async {
    await client.patch('/contacts/id/$id', body: {
      ...body,
      'id': id,
    });
  }

  /// PATCH /v1/contacts/id/{id}/tags  { tag }
  Future<void> updateTags(String id, List<String> tags) async {
    await client.patch('/contacts/id/$id/tags', body: {'tag': tags});
  }

  /// GET /v1/users/uicontacts
  Future<UiContactsPage> fetchUiContacts({
    int limit = 10,
    int offset = 0,
    String? search,
    DateTime? startDate,
    DateTime? endDate,
  }) async {
    final query = {
      'limit': limit,
      'offset': offset,
      if (search != null && search.isNotEmpty) 'search': search,
      // As the web sends them: plain days (YYYY-MM-DD), both ends included.
      // Midnight timestamps made a one-day range empty.
      if (startDate != null) 'startDate': _day(startDate),
      if (endDate != null) 'endDate': _day(endDate),
    };
    final res = await client.get('/users/uicontacts', query: query);
    final map = (res is Map) ? res.cast<String, dynamic>() : <String, dynamic>{};
    final list = (map['data'] as List?) ?? const [];
    final contacts = list.whereType<Map>().map((m) => UiContactDto.fromJson(m.cast<String, dynamic>())).toList();
    final total = (map['total'] as num?)?.toInt() ?? contacts.length;
    return UiContactsPage(contacts, total);
  }

  /// GET /v1/users/allAicontacts?search&startDate&endDate: every UI contact
  /// matching the filters, for Export (the web's call).
  Future<List<Map<String, dynamic>>> fetchAllUiContacts({String? search, DateTime? startDate, DateTime? endDate}) async {
    final res = await client.get('/users/allAicontacts', query: {
      if (search != null && search.isNotEmpty) 'search': search,
      if (startDate != null) 'startDate': _day(startDate),
      if (endDate != null) 'endDate': _day(endDate),
    });
    final list = res is List ? res : (res is Map && res['data'] is List ? res['data'] as List : const []);
    return list.whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
  }

  static String _day(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  /// GET /v1/users/unsubscribed
  Future<List<UnsubscribedContactDto>> fetchUnsubscribedContacts() async {
    final res = await client.get('/users/unsubscribed');
    final map = (res is Map) ? res.cast<String, dynamic>() : <String, dynamic>{};
    final list = (map['data'] as List?) ?? (res is List ? res : const []);
    return list.whereType<Map>().map((m) => UnsubscribedContactDto.fromJson(m.cast<String, dynamic>())).toList();
  }

  /// GET /v1/users/blocked-contacts: what my.askeva.io's Opt-Out › Blocked
  /// tab lists. Every entry is blocked, whether or not it carries the flag.
  Future<List<UnsubscribedContactDto>> fetchBlockedContacts() async {
    final res = await client.get('/users/blocked-contacts');
    final map = (res is Map) ? res.cast<String, dynamic>() : <String, dynamic>{};
    final list = (map['data'] as List?) ?? (res is List ? res : const []);
    return list.whereType<Map>().map((m) => UnsubscribedContactDto.fromJson({...m.cast<String, dynamic>(), 'isBlocked': true})).toList();
  }

  /// Both Opt-Out lists, as the web's two tabs show them: the unsubscribed
  /// contacts that aren't blocked (from /users/unsubscribed), then every
  /// blocked contact (from /users/blocked-contacts). Blocked contacts used to
  /// be picked out of the unsubscribed list, which leaves out anyone who was
  /// blocked without unsubscribing. If the blocked list can't be loaded, the
  /// blocked contacts in the unsubscribed list are used, as before.
  Future<List<UnsubscribedContactDto>> fetchOptOutContacts() async {
    final results = await Future.wait<List<UnsubscribedContactDto>?>([
      fetchUnsubscribedContacts(),
      fetchBlockedContacts().then<List<UnsubscribedContactDto>?>((l) => l, onError: (_) => null),
    ]);
    final unsubscribed = results[0]!;
    final blocked = results[1];
    if (blocked == null) return unsubscribed;
    return [...unsubscribed.where((c) => !c.isBlocked), ...blocked];
  }

  /// POST /v1/users/addTag
  Future<void> addUiTag(String contactNumber, String tag) async {
    await client.post('/users/addTag', body: {
      'contactnumber': contactNumber,
      'tag': tag,
    });
  }

  /// POST /v1/users/deleteTag
  Future<void> deleteUiTag(String contactNumber, String tag) async {
    await client.post('/users/deleteTag', body: {
      'contactnumber': contactNumber,
      'tag': tag,
    });
  }

  /// POST /v1/contacts/addToGroup  { contactIds, groupName }
  Future<void> addToGroup({required List<String> contactIds, required String groupName}) async {
    await client.post('/contacts/addToGroup', body: {
      'contactIds': contactIds,
      'groupName': groupName,
    });
  }

  /// GET /v1/contacts/search
  Future<ContactsPage> fetchContacts({
    int limit = 10,
    int offset = 0,
    String? search,
    String searchType = 'all',
  }) async {
    final query = {
      'limit': limit,
      'offset': offset,
      if (search != null && search.isNotEmpty) 'search': search,
      'searchType': searchType,
    };
    final res = await client.get('/contacts/search', query: query);
    final map = (res is Map) ? res.cast<String, dynamic>() : <String, dynamic>{};
    final list = (map['data'] as List?) ?? const [];
    final contacts = list.whereType<Map>().map((m) => ContactDto.fromJson(m.cast<String, dynamic>())).toList();
    final total = (map['total'] as num?)?.toInt() ?? contacts.length;
    return ContactsPage(contacts, total);
  }

  /// POST /v1/contacts/
  Future<void> createContact(Map<String, dynamic> body) async {
    await client.post('/contacts/', body: body);
  }

  /// DELETE /v1/contacts/id/{id}
  Future<void> deleteContact(String id) async {
    await client.delete('/contacts/id/$id');
  }

  /// POST /v1/contacts/moveContact
  Future<void> moveContactToGroup({
    required String contactId,
    required List<String> currentGroups,
    required String targetGroup,
  }) async {
    await client.post('/contacts/moveContact', body: {
      'contactId': contactId,
      'currentGroups': currentGroups,
      'targetGroup': targetGroup,
    });
  }

  /// POST /v1/contacts/copyContact
  Future<void> copyContact({
    required String contactId,
    required List<String> currentGroups,
    required String targetGroup,
  }) async {
    await client.post('/contacts/copyContact', body: {
      'contactId': contactId,
      'currentGroups': currentGroups,
      'targetGroup': targetGroup,
    });
  }

  /// POST /v1/contacts/exportOneContact
  Future<Map<String, dynamic>> exportOneContact(String id) async {
    final res = await client.post('/contacts/exportOneContact', body: {'id': id});
    if (res is Map && res['data'] is Map) {
      return (res['data'] as Map).cast<String, dynamic>();
    }
    if (res is Map) {
      return res.cast<String, dynamic>();
    }
    return <String, dynamic>{};
  }

  /// POST /v1/contacts/bulk or /v1/contacts/import -> import bulk contacts with required groups
  Future<Map<String, dynamic>> importContacts({
    required List<Map<String, dynamic>> contacts,
    required List<String> groups,
  }) async {
    final body = {
      'contacts': contacts,
      'groups': groups,
    };
    try {
      final res = await client.post('/contacts/bulk', body: body);
      return (res is Map) ? res.cast<String, dynamic>() : <String, dynamic>{};
    } catch (_) {
      try {
        final res = await client.post('/contacts/import', body: body);
        return (res is Map) ? res.cast<String, dynamic>() : <String, dynamic>{};
      } catch (_) {
        int success = 0;
        for (final c in contacts) {
          try {
            await createContact(c);
            success++;
          } catch (_) {}
        }
        return {'imported': success, 'total': contacts.length};
      }
    }
  }
}

