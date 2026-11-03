import 'session.dart';

/// Agent logins see only the leads, tickets and bookings assigned to them.
///
/// Mirrors the web: full data only for `!!loginData.plan || role === "admin"`
/// (the account owner, or an agent given the admin role); every other login
/// is limited to its own records — e.g. the web Leads page keeps leads whose
/// `assigned` / `assignedAgent` is the signed-in email.
class RecordScope {
  RecordScope._(this._me);

  /// The signed-in user's identifiers (email, username, id), lowercased.
  final Set<String> _me;

  static const _fullAccessRoles = {'admin', 'client', 'superadmin', 'owner', 'main_user', 'administrator'};

  /// Null when this login sees all records (or its role isn't known yet).
  static RecordScope? of(Session session) {
    final ur = session.userRole;
    if (ur == null) return null;
    final role = (ur['role'] ?? '').toString().trim().toLowerCase();
    if (role.isEmpty || _fullAccessRoles.contains(role)) return null;
    final plan = session.profile?['plan'];
    if (plan is Map && plan.isNotEmpty) return null; // account owner

    final me = <String>{
      for (final v in [session.email, session.username, session.userId, ur['email'], ur['username'], ur['_id'], ur['id']])
        if (v != null && v.toString().trim().isNotEmpty) v.toString().trim().toLowerCase(),
    };
    return me.isEmpty ? null : RecordScope._(me);
  }

  bool _isMe(dynamic v) {
    if (v == null) return false;
    if (v is List) return v.any(_isMe);
    if (v is Map) return [v['_id'], v['id'], v['email'], v['username'], v['name']].any(_isMe);
    final s = v.toString().trim().toLowerCase();
    if (s.startsWith('[') && s.endsWith(']')) {
      return s.substring(1, s.length - 1).split(',').any((p) => _me.contains(p.trim()));
    }
    return _me.contains(s);
  }

  bool ownsLead(Map j) => _isMe(j['assigned']) || _isMe(j['assignedAgent']) || _isMe(j['assignedTo']);

  bool ownsTicket(Map j) =>
      _isMe(j['assignedTo']) || _isMe(j['assignedAgent']) || _isMe(j['agentEmail']) || _isMe(j['agentId']) || _isMe(j['agent']);

  bool ownsAppointment(Map j) =>
      _isMe(j['managerId']) || _isMe(j['manager']) || _isMe(j['agentEmail']) || _isMe(j['agentId']) || _isMe(j['agent']);
}
