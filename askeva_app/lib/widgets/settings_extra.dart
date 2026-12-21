import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../api/app_scope.dart';
import '../api/auth_repository.dart' show AuthRepository;
import '../api/profile_photo_cache.dart' show profilePhotoUrlOf;
import '../shell/app_nav.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import 'common.dart';
import 'dashboard_sheets.dart';
import 'media_viewer.dart' show MediaKind, openMedia, saveBytesToDownloads;
import 'profile_photo.dart';
import 'proto_ui.dart';
import 'skeleton.dart';

/// App-wide dark-mode flag. The shell binds MaterialApp.themeMode to this.
final ValueNotifier<bool> kDarkMode = ValueNotifier<bool>(false);

// ---------------------------------------------------------------------------
// Shared back-bar scaffold for settings sub-pages.
// ---------------------------------------------------------------------------

/// The prototype's sub-page (`appbar({back:true})`): the green header bar
/// with a back arrow and the page below it on the page background. With
/// [tabs], the page curves up over the header and the tabs sit at its top
/// (`.hdr + .ltabs`).
class SettingsSubScaffold extends StatelessWidget {
  final String title;
  final Widget body;
  final Widget? fab;
  final Widget? tabs;
  const SettingsSubScaffold({super.key, required this.title, required this.body, this.fab, this.tabs});

  @override
  Widget build(BuildContext context) {
    final inferred = HeaderArtKind.fromTitle(title);
    final header = GreenHeaderBar(
      title: title,
      headerArt: inferred == HeaderArtKind.standard ? HeaderArtKind.settings : inferred,
      leading: GlassIconButton(icon: Icons.arrow_back_rounded, onTap: () => Navigator.of(context).pop(), tooltip: 'Back'),
      overlap: tabs != null,
    );
    final page = MediaQuery.removePadding(context: context, removeTop: true, child: body);
    return Scaffold(
      backgroundColor: AppColors.surface2,
      floatingActionButton: fab,
      body: Column(
        children: [
          header,
          Expanded(
            child: tabs == null
                ? page
                : Transform.translate(
                    offset: const Offset(0, -22),
                    child: Container(
                      decoration: const BoxDecoration(
                        color: AppColors.surface2,
                        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
                      ),
                      clipBehavior: Clip.antiAlias,
                      padding: const EdgeInsets.only(top: 18),
                      child: Column(
                        children: [
                          tabs!,
                          Expanded(child: page),
                        ],
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

/// `.sno`: the small grey serial-number pill.
class _SNo extends StatelessWidget {
  final String text;
  const _SNo(this.text);
  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(minWidth: 26),
    height: 26,
    padding: const EdgeInsets.symmetric(horizontal: 6),
    alignment: Alignment.center,
    decoration: BoxDecoration(color: AppColors.surface3, borderRadius: BorderRadius.circular(999)),
    child: Text(
      text,
      style: AppText.sans(size: 11, weight: FontWeight.w800, color: AppColors.ink),
    ),
  );
}

/// `.card`: white, r20, hairline, faint shadow.
BoxDecoration _cardDeco({Color color = Colors.white, Color border = const Color(0xFFE9EFE6)}) => BoxDecoration(
  color: color,
  borderRadius: BorderRadius.circular(20),
  border: Border.all(color: border),
  boxShadow: const [BoxShadow(color: Color(0x0A15231A), blurRadius: 2, offset: Offset(0, 1))],
);

/// `fmtPhone`: "+91 98765 43210" for a 12-digit Indian number, else as given.
String _fmtPhone(String raw) {
  final d = raw.replaceAll(RegExp(r'\D'), '');
  if (d.length == 12 && d.startsWith('91')) return '+91 ${d.substring(2, 7)} ${d.substring(7)}';
  return raw;
}

/// `.av`: round paper avatar with initials in the heading font.
Widget _roundAvatar(String name, double size) {
  final w = name.trim().split(RegExp(r'\s+')).where((x) => RegExp(r'[A-Za-z]').hasMatch(x)).toList();
  final ini = w.isEmpty ? '' : (w[0][0] + (w.length > 1 ? w[1][0] : '')).toUpperCase();
  return Container(
    width: size,
    height: size,
    alignment: Alignment.center,
    decoration: const BoxDecoration(color: AppColors.surface3, shape: BoxShape.circle),
    child: ini.isEmpty
        ? Icon(Icons.person_outline_rounded, size: size * 0.5, color: AppColors.ink)
        : Text(
            ini,
            style: AppText.display(size: (size * 0.36).roundToDouble() - 1, weight: FontWeight.w600, color: AppColors.ink),
          ),
  );
}

/// `.input`: 48px white box, r14, 1.5px hairline, green when focused.
InputDecoration _protoInput(String hint, {Widget? suffix, String? counter}) => InputDecoration(
  hintText: hint,
  hintStyle: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink3),
  isDense: true,
  filled: true,
  fillColor: Colors.white,
  counterText: counter,
  suffixIcon: suffix,
  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
  enabledBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(14),
    borderSide: const BorderSide(color: AppColors.line, width: 1.5),
  ),
  focusedBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(14),
    borderSide: const BorderSide(color: AppColors.evaGreen, width: 1.5),
  ),
  border: OutlineInputBorder(
    borderRadius: BorderRadius.circular(14),
    borderSide: const BorderSide(color: AppColors.line, width: 1.5),
  ),
);

/// Sheet heading of the new UI (`.bs-head`) with the grab handle above it.
Widget _sheetTop(BuildContext context, String title, {String? sub}) => Column(
  mainAxisSize: MainAxisSize.min,
  crossAxisAlignment: CrossAxisAlignment.start,
  children: [
    const ProtoSheetHandle(),
    ProtoSheetHeader(title, onClose: () => Navigator.of(context).pop()),
    if (sub != null && sub.isNotEmpty)
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
        child: Text(
          sub,
          style: AppText.sans(size: 12.5, weight: FontWeight.w500, color: AppColors.ink3),
        ),
      ),
  ],
);

void _snack(BuildContext c, String m, {bool isError = false}) => appToast(c, m, isError: isError);

String _toCamelCase(String text) {
  final cleaned = text.replaceAll(RegExp(r'[^a-zA-Z0-9\s_]'), ' ');
  final parts = cleaned.split(RegExp(r'\s+')).where((s) => s.isNotEmpty).toList();
  if (parts.isEmpty) return '';
  final buffer = StringBuffer(parts[0].toLowerCase());
  for (int i = 1; i < parts.length; i++) {
    final part = parts[i];
    if (part.isNotEmpty) {
      buffer.write(part[0].toUpperCase() + part.substring(1).toLowerCase());
    }
  }
  return buffer.toString();
}

// ---------------------------------------------------------------------------
// Agents & Roles (RBAC)
// ---------------------------------------------------------------------------

typedef RoleRecord = ({String id, String name, String description, bool active, Map<String, dynamic> permissions});

class AgentsRolesScreen extends StatefulWidget {
  const AgentsRolesScreen({super.key});
  @override
  State<AgentsRolesScreen> createState() => _AgentsRolesScreenState();
}

class _AgentsRolesScreenState extends State<AgentsRolesScreen> {
  int _tab = 0; // Agents / Role Configuration
  bool _loading = true;

  List<
    ({
      String id,
      String name,
      String email,
      String role,
      String mobile,
      String password,
      bool active,
      bool locked,
      bool chatAgent,
      bool leads,
      bool appointment,
      bool ticketing,
      bool partialAccess,
      bool intervenedOpen,
    })
  >
  _agents = [];

  List<RoleRecord> _roles = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final repo = AppScope.of(context).agents;
    try {
      final a = await repo.fetchAgents();
      final r = await repo.fetchRoles();
      if (!mounted) return;
      setState(() {
        // Matches web's Settings > Agents table exactly: it filters out
        // `role === "superadmin"` (confirmed via the live web bundle:
        // `G.data.filter(Se=>Se.role!=="superadmin")`), so the account
        // owner never appears in this list on web either.
        _agents = a.where((m) => (m['role'] ?? '').toString().toLowerCase().trim() != 'superadmin').map((m) {
          final typeListRaw = m['type'] ?? m['types'] ?? m['agentTypes'] ?? m['moduleTypes'];
          List<String> typeList = [];
          if (typeListRaw is List) {
            typeList = typeListRaw.map((e) => e.toString().toLowerCase().trim()).toList();
          } else if (typeListRaw is String) {
            typeList = [typeListRaw.toLowerCase().trim()];
          }
          final agentType = m['agentType'] is Map ? m['agentType'] as Map : const {};

          final hasChat = typeList.any((t) => t.contains('chat')) || agentType['chatAgent'] == true || agentType['chatAgent'] == 'true';
          final hasLeads = typeList.any((t) => t.contains('lead')) || agentType['leads'] == true || agentType['leads'] == 'true';
          final hasAppt =
              typeList.any((t) => t.contains('appointment') || t.contains('booking')) || agentType['appointment'] == true || agentType['appointment'] == 'true';
          final hasTicket = typeList.any((t) => t.contains('ticket')) || agentType['ticketing'] == true || agentType['ticketing'] == 'true';

          final lockRaw = m['lock'] ?? m['locked'] ?? m['isLocked'] ?? m['loginRestricted'] ?? m['lockUser'];
          final isLocked = lockRaw == true || lockRaw == 1 || lockRaw.toString().toLowerCase() == 'true' || lockRaw.toString().toLowerCase() == 'locked';

          return (
            id: (m['_id'] ?? m['id'] ?? '').toString(),
            name: (m['username'] ?? m['name'] ?? 'Agent').toString(),
            email: (m['email'] ?? '').toString(),
            role: (m['role'] ?? 'agent').toString(),
            mobile: (m['mobilenumber'] ?? m['mobile'] ?? '').toString(),
            // GET /agents/agents returns each agent's password; the web shows
            // it view-only behind an eye toggle.
            password: (m['password'] ?? '').toString(),
            active: (m['status'] ?? m['active'] ?? true) != false,
            locked: isLocked,
            chatAgent: hasChat,
            leads: hasLeads,
            appointment: hasAppt,
            ticketing: hasTicket,
            partialAccess: m['partialAccess'] == true || m['partialAccess'] == 'true',
            intervenedOpen: m['IntevenedOpen'] == true || m['IntevenedOpen'] == 'true',
          );
        }).toList();

        _roles = r.map((m) {
          final Map<String, dynamic> perms = m['permissions'] is Map ? Map<String, dynamic>.from(m['permissions'] as Map) : const {};
          return (
            id: (m['_id'] ?? m['id'] ?? '').toString(),
            name: (m['role_name'] ?? m['name'] ?? 'Role').toString(),
            description: (m['description'] ?? '').toString(),
            active: (m['status'] ?? true) != false,
            permissions: perms,
          );
        }).toList();
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SettingsSubScaffold(
      title: 'Agents',
      tabs: AppTabBar(tabs: const ['Agents', 'Role Configuration'], selected: _tab, onChanged: (i) => setState(() => _tab = i)),
      body: _loading ? const SkeletonCards(count: 5, padding: EdgeInsets.fromLTRB(16, 12, 16, 24)) : (_tab == 0 ? _agentsList() : _rolesList()),
    );
  }

  Widget _agentTypeBadge(String label, Color color) {
    // Every agent type is the prototype's green pill.
    return ProtoPill(label);
  }

  void _toggleAgentAt(int i) {
    final a = _agents[i];
    setState(() {
      _agents[i] = (
        id: a.id,
        name: a.name,
        email: a.email,
        role: a.role,
        mobile: a.mobile,
        password: a.password,
        active: !a.active,
        locked: a.locked,
        chatAgent: a.chatAgent,
        leads: a.leads,
        appointment: a.appointment,
        ticketing: a.ticketing,
        partialAccess: a.partialAccess,
        intervenedOpen: a.intervenedOpen,
      );
    });
    if (a.id.isNotEmpty) {
      AppScope.of(context).agents
          .toggleAgent(a.id)
          .then((_) {
            if (mounted) _load();
          })
          .catchError((_) {
            // Revert on failure
            if (mounted) _load();
          });
    }
  }

  Widget _agentsList() => ListView(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
    children: [
      for (var i = 0; i < _agents.length; i++)
        Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(14),
          decoration: _cardDeco(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  _SNo('${i + 1}'),
                  const SizedBox(width: 8),
                  _roundAvatar(_agents[i].name, 36),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(
                            _agents[i].name,
                            style: AppText.sans(size: 14, weight: FontWeight.w800, color: AppColors.ink),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (_agents[i].locked) ...[const SizedBox(width: 8), const ProtoPill('Locked', pal: ProtoPal.red, icon: Icons.lock_rounded)],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  _toggle(_agents[i].active, () => _toggleAgentAt(i)),
                  const SizedBox(width: 2),
                  SizedBox(
                    width: 36,
                    height: 36,
                    child: IconButton(
                      icon: const Icon(Icons.more_vert_rounded, color: AppColors.ink3, size: 18),
                      onPressed: () => _showAgentActions(_agents[i]),
                      splashRadius: 18,
                      padding: EdgeInsets.zero,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              ProtoKV('Email', value: _agents[i].email),
              ProtoKV('Mobile', value: _agents[i].mobile.isNotEmpty ? _fmtPhone(_agents[i].mobile) : '—'),
              ProtoKV('Role', value: _agents[i].role),
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      'Type:',
                      style: AppText.sans(size: 11, weight: FontWeight.w800, color: AppColors.ink3),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        if (_agents[i].chatAgent) _agentTypeBadge('Chat Agent', const Color(0xFF3B82F6)),
                        if (_agents[i].leads) _agentTypeBadge('Leads', const Color(0xFF10B981)),
                        if (_agents[i].appointment) _agentTypeBadge('Appointment', const Color(0xFFF59E0B)),
                        if (_agents[i].ticketing) _agentTypeBadge('Ticketing', const Color(0xFFEF4444)),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
    ],
  );

  Widget _rolesList() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: _cardDeco(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Role Access Management',
                style: AppText.display(size: 16, weight: FontWeight.w700, letterSpacing: -0.3, color: AppColors.ink),
              ),
              const SizedBox(height: 10),
              Text('${_roles.length} roles · 65 permissions available', style: ProtoText.t3()),
            ],
          ),
        ),
        const SizedBox(height: 12),
        for (var i = 0; i < _roles.length; i++) ...[_roleCard(i, _roles[i]), const SizedBox(height: 12)],
      ],
    );
  }

  /// `.switch`: 52×30 grey / green track (dimmed when not tappable).
  Widget _toggle(bool on, VoidCallback? onTap) => Opacity(
    opacity: onTap == null ? 0.5 : 1,
    child: ProtoSwitch(value: on, onChanged: onTap == null ? null : (_) => onTap()),
  );

  void _showAgentActions(dynamic agent) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return Container(
          decoration: const BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
          ),
          padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).padding.bottom + 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _sheetTop(ctx, agent.name),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
                child: Text(agent.email, style: ProtoText.t3()),
              ),
              const SizedBox(height: 6),
              _actionRow(Icons.badge_outlined, 'User Credentials', () {
                Navigator.of(ctx).pop();
                _showUserCredentials(agent);
              }),
              _actionRow(Icons.edit_outlined, 'Edit', () {
                Navigator.of(ctx).pop();
                _showCreateEditAgent(editingAgent: agent);
              }),
              _actionRow(Icons.lock_outline_rounded, 'Change Password', () {
                Navigator.of(ctx).pop();
                _showChangePassword(agent);
              }),
              _actionRow(agent.locked ? Icons.lock_open_rounded : Icons.lock_person_outlined, agent.locked ? 'Unlock User' : 'Lock User', () {
                Navigator.of(ctx).pop();
                _confirmLockToggle(agent);
              }),
              _actionRow(Icons.delete_outline_rounded, 'Delete', () {
                Navigator.of(ctx).pop();
                _confirmDelete(agent);
              }, isDestructive: true),
            ],
          ),
        );
      },
    );
  }

  Widget _actionRow(IconData icon, String label, VoidCallback onTap, {bool isDestructive = false}) {
    final fg = isDestructive ? AppColors.danger : AppColors.ink;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        child: Row(
          children: [
            ProtoTile(icon, size: 38, pal: (isDestructive ? AppColors.dangerBg : AppColors.surface3, fg)),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                style: AppText.sans(size: 14, weight: FontWeight.w800, color: fg),
              ),
            ),
            Icon(Icons.chevron_right_rounded, size: 18, color: isDestructive ? AppColors.danger : AppColors.ink3),
          ],
        ),
      ),
    );
  }

  void _showUserCredentials(dynamic agent) {
    final String password = agent.password;
    bool showPassword = false;
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          Widget row(String label, String value, {Widget? trailing}) {
            return Padding(
              padding: EdgeInsets.symmetric(vertical: trailing != null ? 0 : 10),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    label,
                    style: AppText.poppins(size: 13.5, weight: FontWeight.w600, color: AppColors.ink3),
                  ),
                  const SizedBox(width: 12),
                  Flexible(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            value,
                            textAlign: TextAlign.right,
                            style: AppText.poppins(size: 14, weight: FontWeight.w800, color: AppColors.ink),
                          ),
                        ),
                        ?trailing,
                      ],
                    ),
                  ),
                ],
              ),
            );
          }

          return Container(
            decoration: const BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
            ),
            padding: EdgeInsets.fromLTRB(20, 16, 20, MediaQuery.of(ctx).padding.bottom + 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 42,
                    height: 5,
                    decoration: BoxDecoration(color: const Color(0xFFD5DDD1), borderRadius: BorderRadius.circular(999)),
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  'User Credentials',
                  style: AppText.display(size: 20, weight: FontWeight.w700, letterSpacing: -0.4, color: AppColors.ink),
                ),
                const SizedBox(height: 12),
                const Divider(color: AppColors.line),
                row('Email', agent.email),
                if (password.isEmpty)
                  row('Password', '—')
                else
                  row(
                    'Password',
                    showPassword ? password : '••••••••',
                    trailing: IconButton(
                      onPressed: () => setSheet(() => showPassword = !showPassword),
                      tooltip: showPassword ? 'Hide password' : 'Show password',
                      visualDensity: VisualDensity.compact,
                      icon: Icon(showPassword ? Icons.visibility_outlined : Icons.visibility_off_outlined, size: 20, color: AppColors.evaGreenDeep),
                    ),
                  ),
                row('Mobile', agent.mobile.isNotEmpty ? agent.mobile : '—'),
                row('Role', agent.role),
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton(
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: 'https://my.askeva.io/login?email=${agent.email}')).then((_) {
                        Navigator.of(ctx).pop();
                        _snack(context, 'Login link copied to clipboard');
                      });
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.evaGreen,
                      foregroundColor: Colors.white,
                      shape: const StadiumBorder(),
                      elevation: 0,
                    ),
                    child: Text(
                      'Copy login link',
                      style: AppText.poppins(size: 14.5, weight: FontWeight.w800, color: Colors.white),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  void _confirmDelete(dynamic agent) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          'Delete Agent',
          style: AppText.display(size: 19, weight: FontWeight.w700, letterSpacing: -0.4, color: AppColors.danger),
        ),
        content: Text(
          'Are you sure you want to delete agent "${agent.name}"? This action cannot be undone.',
          style: AppText.poppins(size: 13.5, weight: FontWeight.w600, color: AppColors.ink2),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(
              'Cancel',
              style: AppText.poppins(size: 14, weight: FontWeight.w800, color: AppColors.ink3),
            ),
          ),
          TextButton(
            onPressed: () async {
              Navigator.of(ctx).pop();
              setState(() => _loading = true);
              try {
                await AppScope.of(context).agents.deleteAgent(agent.id);
                _snack(context, 'Agent deleted successfully');
                _load();
              } catch (e) {
                _snack(context, 'Failed to delete agent: $e', isError: true);
                setState(() => _loading = false);
              }
            },
            child: Text(
              'Delete',
              style: AppText.poppins(size: 14, weight: FontWeight.w800, color: AppColors.danger),
            ),
          ),
        ],
      ),
    );
  }

  /// Web parity: "Lock User" / "Unlock User" confirmation. A locked agent
  /// cannot log in ("Account login restricted by Admin").
  void _confirmLockToggle(dynamic agent) {
    final bool lock = !(agent.locked as bool);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            Icon(lock ? Icons.lock_person_outlined : Icons.lock_open_rounded, size: 20, color: lock ? AppColors.danger : AppColors.evaGreenDeep),
            const SizedBox(width: 8),
            Text(
              lock ? 'Lock User' : 'Unlock User',
              style: AppText.poppins(size: 16, weight: FontWeight.w800, color: AppColors.ink),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Are you sure you want to ${lock ? 'lock' : 'unlock'} ${agent.name}?',
              style: AppText.poppins(size: 13.5, weight: FontWeight.w600, color: AppColors.ink2),
            ),
            const SizedBox(height: 10),
            Text(
              lock ? 'Locking this user will prevent them from logging in to the system.' : 'Unlocking this user will restore their access to the system.',
              style: AppText.poppins(size: 12.5, weight: FontWeight.w500, color: AppColors.ink3),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(
              'Cancel',
              style: AppText.poppins(size: 14, weight: FontWeight.w800, color: AppColors.ink3),
            ),
          ),
          ElevatedButton(
            onPressed: () async {
              Navigator.of(ctx).pop();
              setState(() => _loading = true);
              try {
                await AppScope.of(context).agents.setAgentLock(agent.id, lock);
                _snack(context, lock ? 'Agent locked — login restricted' : 'Agent unlocked — access restored');
                _load();
              } catch (e) {
                _snack(context, 'Failed to ${lock ? 'lock' : 'unlock'} agent: $e', isError: true);
                setState(() => _loading = false);
              }
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: lock ? AppColors.danger : AppColors.evaGreen,
              foregroundColor: Colors.white,
              elevation: 0,
              shape: const StadiumBorder(),
            ),
            child: Text(
              lock ? 'Lock' : 'Unlock',
              style: AppText.poppins(size: 14, weight: FontWeight.w800, color: Colors.white),
            ),
          ),
        ],
      ),
    );
  }

  void _showChangePassword(dynamic agent) {
    final newCtrl = TextEditingController();
    final confirmCtrl = TextEditingController();
    bool showNew = false;
    bool showConfirm = false;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setSt) {
          return Container(
            decoration: const BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
            ),
            padding: EdgeInsets.fromLTRB(20, 16, 20, MediaQuery.of(ctx).viewInsets.bottom + MediaQuery.of(ctx).padding.bottom + 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 42,
                    height: 5,
                    decoration: BoxDecoration(color: AppColors.surface3, borderRadius: BorderRadius.circular(3)),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Change Password',
                      style: AppText.display(size: 20, weight: FontWeight.w700, letterSpacing: -0.4, color: AppColors.ink),
                    ),
                    Text(
                      agent.name.toString(),
                      style: AppText.poppins(size: 14, weight: FontWeight.w800, color: AppColors.ink3),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                const Divider(color: AppColors.line),
                const SizedBox(height: 12),
                Text(
                  'New Password',
                  style: AppText.poppins(size: 13, weight: FontWeight.w700, color: AppColors.ink2),
                ),
                const SizedBox(height: 6),
                TextField(
                  controller: newCtrl,
                  obscureText: !showNew,
                  style: AppText.poppins(size: 14, weight: FontWeight.w600, color: AppColors.ink),
                  decoration: InputDecoration(
                    hintText: 'Enter new password',
                    prefixIcon: const Icon(Icons.lock_outline_rounded, color: AppColors.ink3, size: 20),
                    suffixIcon: IconButton(
                      icon: Icon(showNew ? Icons.visibility_outlined : Icons.visibility_off_outlined, color: AppColors.ink3, size: 20),
                      onPressed: () => setSt(() => showNew = !showNew),
                    ),
                    filled: true,
                    fillColor: AppColors.surface2,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: AppColors.line),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: const BorderSide(color: AppColors.evaGreen, width: 1.5),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  'Confirm Password',
                  style: AppText.poppins(size: 13, weight: FontWeight.w700, color: AppColors.ink2),
                ),
                const SizedBox(height: 6),
                TextField(
                  controller: confirmCtrl,
                  obscureText: !showConfirm,
                  style: AppText.poppins(size: 14, weight: FontWeight.w600, color: AppColors.ink),
                  decoration: InputDecoration(
                    hintText: 'Re-enter password',
                    prefixIcon: const Icon(Icons.lock_outline_rounded, color: AppColors.ink3, size: 20),
                    suffixIcon: IconButton(
                      icon: Icon(showConfirm ? Icons.visibility_outlined : Icons.visibility_off_outlined, color: AppColors.ink3, size: 20),
                      onPressed: () => setSt(() => showConfirm = !showConfirm),
                    ),
                    filled: true,
                    fillColor: AppColors.surface2,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: AppColors.line),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: const BorderSide(color: AppColors.evaGreen, width: 1.5),
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton(
                    onPressed: () async {
                      final newPass = newCtrl.text.trim();
                      final confirmPass = confirmCtrl.text.trim();

                      if (newPass.isEmpty || confirmPass.isEmpty) {
                        _snack(context, 'Please fill all required fields', isError: true);
                        return;
                      }
                      if (newPass != confirmPass) {
                        _snack(context, 'Passwords do not match', isError: true);
                        return;
                      }
                      if (newPass.length < 8) {
                        _snack(context, 'Password must be at least 8 characters', isError: true);
                        return;
                      }

                      Navigator.of(ctx).pop();
                      setState(() => _loading = true);
                      try {
                        await AppScope.of(context).agents.changeAgentPassword({'email': agent.email, 'newPassword': newPass, 'password': newPass});
                        _snack(context, 'Password updated successfully');
                        _load();
                      } catch (e) {
                        _snack(context, 'Failed to update password: $e', isError: true);
                        setState(() => _loading = false);
                      }
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.evaGreen,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: const StadiumBorder(),
                    ),
                    child: Text(
                      'Update password',
                      style: AppText.poppins(size: 14.5, weight: FontWeight.w800, color: Colors.white),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  void _showCreateEditAgent({dynamic editingAgent}) {
    final isEdit = editingAgent != null;
    final nameCtrl = TextEditingController(text: isEdit ? editingAgent.name : '');
    final emailCtrl = TextEditingController(text: isEdit ? editingAgent.email : '');
    final passCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();

    String countryCode = '91';
    if (isEdit) {
      final mobile = editingAgent.mobile.toString().trim();
      if (mobile.startsWith('+')) {
        // Has explicit + prefix
        final normalized = mobile.substring(1);
        bool found = false;
        for (final cc in CountryCodesHelper.countryLengths.keys) {
          final ccStr = cc.toString();
          if (normalized.startsWith(ccStr)) {
            countryCode = ccStr;
            phoneCtrl.text = normalized.substring(ccStr.length);
            found = true;
            break;
          }
        }
        if (!found) {
          countryCode = '91';
          phoneCtrl.text = mobile.replaceFirst(RegExp(r'^\+\d{1,3}'), '');
        }
      } else if (mobile.length > 10) {
        // Raw digits with country code prepended
        bool found = false;
        for (final cc in CountryCodesHelper.countryLengths.keys) {
          final ccStr = cc.toString();
          if (mobile.startsWith(ccStr)) {
            countryCode = ccStr;
            phoneCtrl.text = mobile.substring(ccStr.length);
            found = true;
            break;
          }
        }
        if (!found) {
          countryCode = '91';
          phoneCtrl.text = mobile;
        }
      } else {
        countryCode = '91';
        phoneCtrl.text = mobile;
      }
    }

    String selectedRole = '';
    if (isEdit) {
      final rawRole = editingAgent.role.toString();
      // First try to find matching display name from loaded roles list
      final matchedRole = _roles.where((r) {
        return r.name.toLowerCase() == rawRole.toLowerCase();
      }).firstOrNull;
      if (matchedRole != null) {
        selectedRole = matchedRole.name; // Use exact name from API
      } else {
        // Core role normalization fallback
        if (rawRole.toLowerCase() == 'admin') {
          selectedRole = 'Admin';
        } else if (rawRole.toLowerCase() == 'superagent') {
          selectedRole = 'Super Agent';
        } else if (rawRole.toLowerCase() == 'agent') {
          selectedRole = 'Agent';
        } else {
          selectedRole = rawRole; // Use as-is (e.g. 'Test Agent')
        }
      }
    }

    bool partialAccess = isEdit ? editingAgent.partialAccess : false;
    bool chatAgent = isEdit ? editingAgent.chatAgent : true;
    bool leads = isEdit ? editingAgent.leads : false;
    bool appointment = isEdit ? editingAgent.appointment : false;
    bool ticketing = isEdit ? editingAgent.ticketing : false;

    bool showPass = false;
    bool saving = false;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setSt) {
          Widget field(
            String label,
            TextEditingController ctrl,
            IconData icon, {
            bool obscure = false,
            bool isRequired = false,
            String hint = '',
            Widget? suffix,
          }) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        label,
                        style: AppText.poppins(size: 13, weight: FontWeight.w700, color: AppColors.ink2),
                      ),
                      if (isRequired)
                        Text(
                          ' *',
                          style: AppText.poppins(size: 13, weight: FontWeight.w700, color: AppColors.danger),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  TextField(
                    controller: ctrl,
                    obscureText: obscure,
                    style: AppText.poppins(size: 14, weight: FontWeight.w600, color: AppColors.ink),
                    decoration: InputDecoration(
                      hintText: hint,
                      filled: true,
                      fillColor: AppColors.surface2,
                      prefixIcon: Icon(icon, color: AppColors.ink3, size: 20),
                      suffixIcon: suffix,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: AppColors.line),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: const BorderSide(color: AppColors.evaGreen, width: 1.5),
                      ),
                    ),
                  ),
                ],
              ),
            );
          }

          Widget roleField(String label, String value, VoidCallback onTap) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        label,
                        style: AppText.poppins(size: 13, weight: FontWeight.w700, color: AppColors.ink2),
                      ),
                      Text(
                        ' *',
                        style: AppText.poppins(size: 13, weight: FontWeight.w700, color: AppColors.danger),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  InkWell(
                    onTap: onTap,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                      decoration: BoxDecoration(
                        color: AppColors.surface2,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppColors.line),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            children: [
                              const Icon(Icons.badge_outlined, color: AppColors.ink3, size: 20),
                              const SizedBox(width: 12),
                              Text(
                                value.isEmpty ? 'Select role' : value,
                                style: AppText.poppins(size: 14, weight: FontWeight.w600, color: value.isEmpty ? AppColors.ink3 : AppColors.ink),
                              ),
                            ],
                          ),
                          const Icon(Icons.keyboard_arrow_down_rounded, color: AppColors.ink3, size: 20),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            );
          }

          return Container(
            height: MediaQuery.of(ctx).size.height * 0.85,
            decoration: const BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
            ),
            padding: EdgeInsets.fromLTRB(20, 16, 20, MediaQuery.of(ctx).viewInsets.bottom + MediaQuery.of(ctx).padding.bottom + 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 42,
                    height: 5,
                    decoration: BoxDecoration(color: const Color(0xFFD5DDD1), borderRadius: BorderRadius.circular(999)),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      isEdit ? 'Edit Agent' : 'Create New Agent',
                      style: AppText.display(size: 20, weight: FontWeight.w700, letterSpacing: -0.4, color: AppColors.ink),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, color: AppColors.ink3),
                      onPressed: () => Navigator.of(ctx).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        field('Name', nameCtrl, Icons.person_outline_rounded, isRequired: true, hint: 'Enter name'),
                        field('Email', emailCtrl, Icons.mail_outline_rounded, isRequired: true, hint: 'Enter email'),
                        field(
                          'Password',
                          passCtrl,
                          Icons.lock_outline_rounded,
                          obscure: !showPass,
                          isRequired: !isEdit,
                          hint: isEdit ? 'Leave blank to keep' : 'Enter password',
                          suffix: IconButton(
                            icon: Icon(showPass ? Icons.visibility_outlined : Icons.visibility_off_outlined, color: AppColors.ink3, size: 20),
                            onPressed: () => setSt(() => showPass = !showPass),
                          ),
                        ),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(
                                  'Mobile Number',
                                  style: AppText.poppins(size: 13, weight: FontWeight.w700, color: AppColors.ink2),
                                ),
                                Text(
                                  ' *',
                                  style: AppText.poppins(size: 13, weight: FontWeight.w700, color: AppColors.danger),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Row(
                              children: [
                                Expanded(
                                  flex: 2,
                                  child: InkWell(
                                    onTap: () {
                                      showSharedCountryCodePicker(context, countryCode, (val) {
                                        setSt(() => countryCode = val);
                                      });
                                    },
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                                      decoration: BoxDecoration(
                                        color: AppColors.surface2,
                                        borderRadius: BorderRadius.circular(12),
                                        border: Border.all(color: AppColors.line),
                                      ),
                                      child: Row(
                                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                        children: [
                                          Text(
                                            '+$countryCode',
                                            style: AppText.poppins(size: 14, weight: FontWeight.w700, color: AppColors.ink),
                                          ),
                                          const Icon(Icons.keyboard_arrow_down_rounded, size: 18, color: AppColors.ink3),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  flex: 3,
                                  child: Builder(
                                    builder: (_) {
                                      final int codeVal = int.tryParse(countryCode) ?? 91;
                                      final int maxDigits = CountryCodesHelper.countryLengths[codeVal] ?? 10;
                                      return TextField(
                                        controller: phoneCtrl,
                                        keyboardType: TextInputType.number,
                                        maxLength: maxDigits,
                                        inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(maxDigits)],
                                        style: AppText.poppins(size: 14, weight: FontWeight.w600, color: AppColors.ink),
                                        decoration: InputDecoration(
                                          hintText: 'Enter $maxDigits digit number',
                                          counterText: '',
                                          filled: true,
                                          fillColor: AppColors.surface2,
                                          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                                          enabledBorder: OutlineInputBorder(
                                            borderRadius: BorderRadius.circular(12),
                                            borderSide: const BorderSide(color: AppColors.line),
                                          ),
                                          focusedBorder: OutlineInputBorder(
                                            borderRadius: BorderRadius.circular(14),
                                            borderSide: const BorderSide(color: AppColors.evaGreen, width: 1.5),
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        roleField('Role', selectedRole, () {
                          _showRolePicker(selectedRole, (newVal) => setSt(() => selectedRole = newVal));
                        }),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Checkbox(value: partialAccess, activeColor: AppColors.evaGreen, onChanged: (val) => setSt(() => partialAccess = val ?? false)),
                            Text(
                              'Partial Access',
                              style: AppText.poppins(size: 13.5, weight: FontWeight.w600, color: AppColors.ink),
                            ),
                            const SizedBox(width: 6),
                            const Icon(Icons.help_outline_rounded, color: AppColors.evaGreen, size: 16),
                          ],
                        ),
                        // Type toggles: only shown in Edit mode, matching web dashboard behaviour
                        if (isEdit) ...[
                          const SizedBox(height: 16),
                          Row(
                            children: [
                              Text(
                                'Type',
                                style: AppText.poppins(size: 13, weight: FontWeight.w700, color: AppColors.ink2),
                              ),
                              Text(
                                ' *',
                                style: AppText.poppins(size: 13, weight: FontWeight.w700, color: AppColors.danger),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Type configuration is view-only in edit mode',
                            style: AppText.poppins(size: 12, weight: FontWeight.w500, color: AppColors.ink4).copyWith(fontStyle: FontStyle.italic),
                          ),
                          const SizedBox(height: 10),
                          // Ticketing toggle row
                          _typeToggleRow('Ticketing', ticketing, null),
                          const SizedBox(height: 8),
                          _typeToggleRow('Appointment', appointment, null),
                          const SizedBox(height: 8),
                          _typeToggleRow('Leads', leads, null),
                          const SizedBox(height: 8),
                          _typeToggleRow('Chat Agent', chatAgent, null),
                        ],
                        const SizedBox(height: 24),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton(
                                onPressed: () => Navigator.of(ctx).pop(),
                                style: OutlinedButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(vertical: 14),
                                  shape: const StadiumBorder(),
                                  side: const BorderSide(color: AppColors.line),
                                ),
                                child: Text(
                                  'Cancel',
                                  style: AppText.poppins(size: 14, weight: FontWeight.w800, color: AppColors.ink2),
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: ElevatedButton.icon(
                                onPressed: saving
                                    ? null
                                    : () async {
                                        final name = nameCtrl.text.trim();
                                        final email = emailCtrl.text.trim();
                                        final password = passCtrl.text.trim();
                                        final phone = phoneCtrl.text.trim();

                                        if (name.isEmpty || email.isEmpty || phone.isEmpty || selectedRole.isEmpty || (!isEdit && password.isEmpty)) {
                                          _snack(context, 'Please fill all required fields', isError: true);
                                          return;
                                        }

                                        final int codeVal = int.tryParse(countryCode) ?? 91;
                                        final int expectedDigits = CountryCodesHelper.countryLengths[codeVal] ?? 10;

                                        if (phone.length != expectedDigits) {
                                          _snack(context, 'Mobile number must be exactly $expectedDigits digits for +$countryCode', isError: true);
                                          return;
                                        }

                                        final cleanPhone = countryCode + phone;

                                        // Role is sent as-is from the picker (role_name from API).
                                        // Core roles stored as lowercase on the server; custom roles stored as-is.
                                        String roleToSend = selectedRole;
                                        if (roleToSend == 'Admin') {
                                          roleToSend = 'admin';
                                        } else if (roleToSend == 'Super Agent') {
                                          roleToSend = 'superagent';
                                        } else if (roleToSend == 'Agent') {
                                          roleToSend = 'agent';
                                        }
                                        // All other roles (Test Agent, Ticketing Engineer, Protocol Officer, etc.)
                                        // are sent as-is since they match the server's stored role_name.

                                        setSt(() => saving = true);
                                        try {
                                          final repo = AppScope.of(context).agents;
                                          final body = {
                                            'name': name,
                                            'email': email,
                                            'mobilenumber': cleanPhone,
                                            'role': roleToSend,
                                            'agentType': {'chatAgent': chatAgent, 'leads': leads, 'appointment': appointment, 'ticketing': ticketing},
                                            'partialAccess': partialAccess,
                                            'IntevenedOpen': false,
                                          };

                                          if (isEdit) {
                                            body['agentId'] = editingAgent.id;
                                            if (password.isNotEmpty) {
                                              body['password'] = password;
                                            }
                                            await repo.updateAgent(body);
                                          } else {
                                            body['password'] = password;
                                            await repo.createAgent(body);
                                          }

                                          if (ctx.mounted) Navigator.of(ctx).pop();
                                          _snack(context, isEdit ? 'Agent updated successfully' : 'Agent created successfully');
                                          _load();
                                        } catch (e) {
                                          setSt(() => saving = false);
                                          _snack(context, 'Failed to save agent: $e', isError: true);
                                        }
                                      },
                                icon: const Icon(Icons.check_rounded, color: Colors.white, size: 16),
                                label: Text(
                                  isEdit ? 'Save' : 'Create',
                                  style: AppText.poppins(size: 14, weight: FontWeight.w800, color: Colors.white),
                                ),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: AppColors.evaGreen,
                                  padding: const EdgeInsets.symmetric(vertical: 14),
                                  shape: const StadiumBorder(),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  void _showRolePicker(String current, ValueChanged<String> onSelected) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        // Always show core system roles first, then append custom roles from API
        // Core roles exist on every account (Admin, Super Agent, Agent) but the
        // /v1/users/agentroles endpoint only returns CUSTOM roles, not the core ones.
        const coreRoles = ['Admin', 'Super Agent', 'Agent'];
        final rolesToUse = <String>[...coreRoles];
        for (final r in _roles) {
          final alreadyAdded = coreRoles.any((c) => c.toLowerCase() == r.name.toLowerCase());
          if (!alreadyAdded) {
            rolesToUse.add(r.name);
          }
        }

        return DraggableScrollableSheet(
          initialChildSize: 0.5,
          minChildSize: 0.35,
          maxChildSize: 0.85,
          expand: false,
          builder: (_, scrollController) => Container(
            decoration: const BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
            ),
            padding: EdgeInsets.fromLTRB(20, 16, 20, MediaQuery.of(ctx).padding.bottom + 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 42,
                    height: 5,
                    decoration: BoxDecoration(color: const Color(0xFFD5DDD1), borderRadius: BorderRadius.circular(999)),
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  'Select role',
                  style: AppText.display(size: 20, weight: FontWeight.w700, letterSpacing: -0.4, color: AppColors.ink),
                ),
                const SizedBox(height: 12),
                const Divider(color: AppColors.line),
                const SizedBox(height: 8),
                Expanded(
                  child: ListView.builder(
                    controller: scrollController,
                    itemCount: rolesToUse.length,
                    itemBuilder: (context, index) {
                      final roleName = rolesToUse[index];
                      final isSelected = roleName.toLowerCase() == current.toLowerCase();
                      return GestureDetector(
                        onTap: () {
                          onSelected(roleName);
                          Navigator.of(ctx).pop();
                        },
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                          decoration: BoxDecoration(
                            color: isSelected ? AppColors.evaGreen50 : AppColors.surface2,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: isSelected ? AppColors.evaGreen200 : AppColors.line),
                          ),
                          child: Text(
                            roleName,
                            style: AppText.poppins(
                              size: 14,
                              weight: isSelected ? FontWeight.w800 : FontWeight.w700,
                              color: isSelected ? AppColors.evaGreenDeep : AppColors.ink,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Toggle row used in Edit Agent for agent type — matches the web dashboard
  /// Edit Agent dialog which shows each type as a labelled Switch row.
  Widget _typeToggleRow(String label, bool active, ValueChanged<bool>? onChanged) {
    final disabled = onChanged == null;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.surface2,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: active ? (disabled ? AppColors.evaGreen200.withValues(alpha: 0.5) : AppColors.evaGreen200) : AppColors.line),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: AppText.poppins(
              size: 14,
              weight: FontWeight.w700,
              color: active ? (disabled ? AppColors.evaGreenDeep.withValues(alpha: 0.6) : AppColors.evaGreenDeep) : AppColors.ink3,
            ),
          ),
          _toggle(active, disabled ? null : () => onChanged(!active)),
        ],
      ),
    );
  }

  bool _isCoreRole(String roleName) {
    final name = roleName.toLowerCase();
    return name == 'admin' || name == 'superagent' || name == 'super agent' || name == 'agent' || name == 'chat agent';
  }

  String _roleDescription(dynamic role) {
    if (role.description.isNotEmpty) return role.description;
    final name = role.name.toLowerCase();
    if (name == 'admin') return 'Full access to all modules';
    if (name == 'agent') return 'Handle chats, leads & tickets';
    if (name == 'chat agent') return 'Chat support only';
    return '';
  }

  Widget _roleCard(int index, dynamic role) {
    final isCore = _isCoreRole(role.name);
    final desc = _roleDescription(role);

    int permCount = 0;
    role.permissions.forEach((key, val) {
      if (val is List) {
        permCount += val.length;
      } else if (val is Map) {
        val.forEach((k, v) {
          if (v == true) permCount++;
        });
      }
    });

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: _cardDeco(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _SNo('${index + 1}'),
              const SizedBox(width: 8),
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        role.name,
                        style: AppText.sans(size: 14, weight: FontWeight.w800, color: AppColors.ink),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (isCore) ...[const SizedBox(width: 8), const ProtoPill('core', pal: ProtoPal.blue)],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              _toggle(role.active, () async {
                setState(() {
                  _roles[index] = (id: role.id, name: role.name, description: role.description, active: !role.active, permissions: role.permissions);
                });
                try {
                  await AppScope.of(context).agents.updateRole(role.id, {'role_name': role.name, 'status': !role.active});
                  _snack(context, 'Role status updated successfully');
                  _load();
                } catch (e) {
                  _snack(context, 'Failed to update status: $e', isError: true);
                }
              }),
            ],
          ),
          if (desc.isNotEmpty) ...[const SizedBox(height: 8), Text(desc, style: ProtoText.t2())],
          const SizedBox(height: 8),
          Row(
            children: [
              ProtoPill('$permCount ${permCount == 1 ? 'permission' : 'permissions'}'),
              const Spacer(),
              ProtoButton.outline(
                'Edit',
                icon: Icons.edit_outlined,
                small: true,
                onTap: () => _showCreateEditRole(editingRole: role),
              ),
              const SizedBox(width: 4),
              SizedBox(
                width: 36,
                height: 36,
                child: IconButton(
                  icon: Icon(Icons.delete_outline_rounded, color: isCore ? AppColors.line : AppColors.danger, size: 18),
                  onPressed: isCore ? null : () => _confirmDeleteRole(role),
                  splashRadius: 18,
                  padding: EdgeInsets.zero,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _confirmDeleteRole(RoleRecord role) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          'Delete Role',
          style: AppText.display(size: 19, weight: FontWeight.w700, letterSpacing: -0.4, color: AppColors.danger),
        ),
        content: Text(
          'Are you sure you want to delete role "${role.name}"? This action cannot be undone.',
          style: AppText.poppins(size: 13.5, weight: FontWeight.w600, color: AppColors.ink2),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(
              'Cancel',
              style: AppText.poppins(size: 14, weight: FontWeight.w800, color: AppColors.ink3),
            ),
          ),
          TextButton(
            onPressed: () async {
              Navigator.of(ctx).pop();
              setState(() => _loading = true);
              try {
                await AppScope.of(context).agents.deleteRole(role.id);
                _snack(context, 'Role deleted successfully');
                _load();
              } catch (e) {
                _snack(context, 'Failed to delete role: $e', isError: true);
                setState(() => _loading = false);
              }
            },
            child: Text(
              'Delete',
              style: AppText.poppins(size: 14, weight: FontWeight.w800, color: AppColors.danger),
            ),
          ),
        ],
      ),
    );
  }

  void _showCreateEditRole({RoleRecord? editingRole}) {
    final isEdit = editingRole != null;
    final nameCtrl = TextEditingController(text: isEdit ? editingRole.name : '');
    final descCtrl = TextEditingController(text: isEdit ? editingRole.description : '');
    bool roleStatus = isEdit ? editingRole.active : true;

    final Map<String, List<String>> selectedPerms = {};
    if (isEdit) {
      editingRole.permissions.forEach((key, val) {
        final keyStr = key.toString();
        final moduleKey = (keyStr == 'flows') ? 'whatsappFlows' : keyStr;

        if (val is Map) {
          final Map<String, dynamic> flags = Map<String, dynamic>.from(val);
          final List<String> possiblePerms = [];
          for (final item in permItems) {
            for (final sub in item.subModules) {
              if (sub.moduleKey == moduleKey) {
                possiblePerms.addAll(sub.permissions);
              }
            }
          }

          final List<String> selectedList = [];
          for (final perm in possiblePerms) {
            final camelKey = _toCamelCase(perm);
            if (flags[camelKey] == true) {
              selectedList.add(perm);
            }
          }
          if (selectedList.isNotEmpty) {
            selectedPerms[moduleKey] = selectedList;
          }
        }
      });
    }

    final Set<String> expandedCards = {};
    bool saving = false;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setSt) {
          int totalSelected = selectedPerms.values.fold(0, (sum, list) => sum + list.length);
          final totalPermissionsCount = permItems.fold<int>(0, (sum, item) {
            return sum + item.subModules.fold<int>(0, (subSum, sub) => subSum + sub.permissions.length);
          });

          bool isModuleSelected(PermItem item) {
            int moduleTotal = item.subModules.fold(0, (sum, sub) => sum + sub.permissions.length);
            int moduleSelected = item.subModules.fold(0, (sum, sub) {
              final list = selectedPerms[sub.moduleKey] ?? [];
              return sum + list.length;
            });
            return moduleSelected == moduleTotal;
          }

          bool isGlobalAllSelected = totalSelected == totalPermissionsCount;

          return Container(
            height: MediaQuery.of(ctx).size.height * 0.9,
            decoration: const BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
            ),
            padding: EdgeInsets.fromLTRB(20, 16, 20, MediaQuery.of(ctx).viewInsets.bottom + MediaQuery.of(ctx).padding.bottom + 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 42,
                    height: 5,
                    decoration: BoxDecoration(color: const Color(0xFFD5DDD1), borderRadius: BorderRadius.circular(999)),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      isEdit ? 'Edit Role' : 'Create New Role',
                      style: AppText.display(size: 20, weight: FontWeight.w700, letterSpacing: -0.4, color: AppColors.ink),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, color: AppColors.ink3),
                      onPressed: () => Navigator.of(ctx).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              'Role Name',
                              style: AppText.poppins(size: 13, weight: FontWeight.w700, color: AppColors.ink2),
                            ),
                            Text(
                              ' *',
                              style: AppText.poppins(size: 13, weight: FontWeight.w700, color: AppColors.danger),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        TextField(
                          controller: nameCtrl,
                          style: AppText.poppins(size: 14, weight: FontWeight.w600, color: AppColors.ink),
                          decoration: InputDecoration(
                            hintText: 'e.g. Supervisor',
                            filled: true,
                            fillColor: AppColors.surface2,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: const BorderSide(color: AppColors.line),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14),
                              borderSide: const BorderSide(color: AppColors.evaGreen, width: 1.5),
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          'Description',
                          style: AppText.poppins(size: 13, weight: FontWeight.w700, color: AppColors.ink2),
                        ),
                        const SizedBox(height: 6),
                        TextField(
                          controller: descCtrl,
                          maxLines: 2,
                          style: AppText.poppins(size: 14, weight: FontWeight.w600, color: AppColors.ink),
                          decoration: InputDecoration(
                            hintText: 'Short description',
                            filled: true,
                            fillColor: AppColors.surface2,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: const BorderSide(color: AppColors.line),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14),
                              borderSide: const BorderSide(color: AppColors.evaGreen, width: 1.5),
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                          decoration: BoxDecoration(
                            color: AppColors.surface2,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: AppColors.line),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Status',
                                    style: AppText.poppins(size: 14, weight: FontWeight.w700, color: AppColors.ink),
                                  ),
                                  Text(
                                    roleStatus ? 'Active' : 'Inactive',
                                    style: AppText.poppins(size: 12, weight: FontWeight.w600, color: AppColors.ink3),
                                  ),
                                ],
                              ),
                              _toggle(roleStatus, () => setSt(() => roleStatus = !roleStatus)),
                            ],
                          ),
                        ),
                        const SizedBox(height: 20),
                        Text(
                          'Module Permissions',
                          style: AppText.poppins(size: 15.5, weight: FontWeight.w800, color: AppColors.ink),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          'Configure access levels for each system module · $totalSelected of $totalPermissionsCount selected',
                          style: AppText.poppins(size: 12.5, weight: FontWeight.w600, color: AppColors.ink3),
                        ),
                        const SizedBox(height: 12),
                        Container(
                          margin: const EdgeInsets.only(bottom: 12),
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF1F8E9),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: const Color(0xFFC5E1A5)),
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 38,
                                height: 38,
                                decoration: const BoxDecoration(color: Color(0xFFE8F5E9), shape: BoxShape.circle),
                                child: const Icon(Icons.security_rounded, color: Color(0xFF558B2F), size: 20),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'All permissions',
                                      style: AppText.poppins(size: 14.5, weight: FontWeight.w800, color: AppColors.ink),
                                    ),
                                    Text(
                                      'Enable or disable every permission at once',
                                      style: AppText.poppins(size: 12, weight: FontWeight.w600, color: AppColors.ink3),
                                    ),
                                  ],
                                ),
                              ),
                              _toggle(isGlobalAllSelected, () {
                                setSt(() {
                                  if (isGlobalAllSelected) {
                                    selectedPerms.clear();
                                  } else {
                                    for (final item in permItems) {
                                      for (final sub in item.subModules) {
                                        selectedPerms[sub.moduleKey] = [...sub.permissions];
                                      }
                                    }
                                  }
                                });
                              }),
                            ],
                          ),
                        ),
                        for (final item in permItems) ...[
                          _moduleCard(item, selectedPerms, expandedCards, isModuleSelected(item), setSt),
                          const SizedBox(height: 10),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.of(ctx).pop(),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: const StadiumBorder(),
                          side: const BorderSide(color: AppColors.line),
                        ),
                        child: Text(
                          'Cancel',
                          style: AppText.poppins(size: 14, weight: FontWeight.w800, color: AppColors.ink2),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: saving
                            ? null
                            : () async {
                                final name = nameCtrl.text.trim();
                                final desc = descCtrl.text.trim();

                                if (name.isEmpty) {
                                  _snack(context, 'Please enter role name', isError: true);
                                  return;
                                }

                                setSt(() => saving = true);
                                try {
                                  final repo = AppScope.of(context).agents;
                                  final Map<String, dynamic> permissionsPayload = isEdit ? Map<String, dynamic>.from(editingRole.permissions) : {};

                                  for (final item in permItems) {
                                    for (final sub in item.subModules) {
                                      final moduleKey = sub.moduleKey;
                                      final Map<String, dynamic> moduleFlags = permissionsPayload.containsKey(moduleKey)
                                          ? Map<String, dynamic>.from(permissionsPayload[moduleKey] as Map)
                                          : {};

                                      final List<String> selectedList = selectedPerms[moduleKey] ?? [];
                                      for (final perm in sub.permissions) {
                                        final camelKey = _toCamelCase(perm);
                                        moduleFlags[camelKey] = selectedList.contains(perm);
                                      }
                                      permissionsPayload[moduleKey] = moduleFlags;
                                    }
                                  }

                                  if (permissionsPayload.containsKey('whatsappFlows')) {
                                    permissionsPayload['flows'] = permissionsPayload['whatsappFlows'];
                                  }

                                  final payload = {'role_name': name, 'description': desc, 'status': roleStatus, 'permissions': permissionsPayload};

                                  if (isEdit) {
                                    await repo.updateRole(editingRole.id, payload);
                                    _snack(context, 'Role updated successfully');
                                  } else {
                                    await repo.createRole(payload);
                                    _snack(context, 'Role created successfully');
                                  }

                                  if (ctx.mounted) Navigator.of(ctx).pop();
                                  _load();
                                } catch (e) {
                                  setSt(() => saving = false);
                                  _snack(context, 'Failed to save role: $e', isError: true);
                                }
                              },
                        icon: const Icon(Icons.save_outlined, color: Colors.white, size: 16),
                        label: Text(
                          isEdit ? 'Save Role' : 'Create Role',
                          style: AppText.poppins(size: 14, weight: FontWeight.w800, color: Colors.white),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.evaGreen,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: const StadiumBorder(),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _moduleCard(PermItem item, Map<String, List<String>> selectedPerms, Set<String> expandedCards, bool isAllSelected, StateSetter setSt) {
    final isExpanded = expandedCards.contains(item.key);
    int totalPerms = item.subModules.fold(0, (sum, sub) => sum + sub.permissions.length);
    int selectedCount = item.subModules.fold(0, (sum, sub) {
      final list = selectedPerms[sub.moduleKey] ?? [];
      return sum + list.length;
    });

    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: () => setSt(() {
              if (isExpanded) {
                expandedCards.remove(item.key);
              } else {
                expandedCards.add(item.key);
              }
            }),
            borderRadius: BorderRadius.circular(16),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: const BoxDecoration(color: AppColors.surface2, shape: BoxShape.circle),
                    child: Icon(item.icon, color: AppColors.evaGreenDeep, size: 18),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.label,
                          style: AppText.poppins(size: 14.5, weight: FontWeight.w800, color: AppColors.ink),
                        ),
                        Text(
                          '$selectedCount of $totalPerms permissions selected',
                          style: AppText.poppins(size: 11.5, weight: FontWeight.w600, color: AppColors.ink3),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Select All',
                        style: AppText.poppins(size: 11.5, weight: FontWeight.w600, color: AppColors.ink3),
                      ),
                      const SizedBox(width: 6),
                      _toggle(isAllSelected, () {
                        setSt(() {
                          if (isAllSelected) {
                            for (final sub in item.subModules) {
                              selectedPerms.remove(sub.moduleKey);
                            }
                          } else {
                            for (final sub in item.subModules) {
                              selectedPerms[sub.moduleKey] = [...sub.permissions];
                            }
                          }
                        });
                      }),
                      const SizedBox(width: 8),
                      Icon(isExpanded ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded, color: AppColors.ink3, size: 20),
                    ],
                  ),
                ],
              ),
            ),
          ),
          if (isExpanded) ...[
            const Divider(color: AppColors.line, height: 1),
            Container(
              color: AppColors.surface2,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final sub in item.subModules) ...[
                    if (item.isGroup) ...[
                      Padding(
                        padding: const EdgeInsets.only(top: 8, bottom: 6),
                        child: Text(
                          sub.moduleLabel,
                          style: AppText.poppins(size: 12.5, weight: FontWeight.w800, color: AppColors.evaGreenDeep),
                        ),
                      ),
                    ],
                    for (final perm in sub.permissions) ...[_permissionToggleRow(sub.moduleKey, perm, selectedPerms, setSt), const SizedBox(height: 6)],
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _permissionToggleRow(String moduleKey, String perm, Map<String, List<String>> selectedPerms, StateSetter setSt) {
    final list = selectedPerms[moduleKey] ?? [];
    final active = list.contains(perm);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.line),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(
              perm,
              style: AppText.poppins(size: 13, weight: FontWeight.w600, color: AppColors.ink),
            ),
          ),
          _toggle(active, () {
            setSt(() {
              final currentList = selectedPerms[moduleKey] ?? [];
              if (active) {
                selectedPerms[moduleKey] = currentList.where((p) => p != perm).toList();
              } else {
                selectedPerms[moduleKey] = [...currentList, perm];
              }
            });
          }),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Securities / 2FA
// ---------------------------------------------------------------------------

/// Older app versions kept 2FA only on the phone (`twofa_*` prefs), which no
/// login ever checked against the server. Drops that leftover data and
/// reports whether this account had it switched on.
Future<bool> consumeLegacyLocal2fa(String? email) async {
  final prefs = await SharedPreferences.getInstance();
  var wasEnabled = false;
  for (final id in {email ?? 'global', 'global'}) {
    wasEnabled = wasEnabled || (prefs.getBool('twofa_enabled_$id') ?? false);
    for (final key in const ['enabled', 'device', 'secret', 'added', 'backups']) {
      await prefs.remove('twofa_${key}_$id');
    }
  }
  return wasEnabled;
}

/// Settings › Securities — authenticator-app 2FA kept on the server, exactly
/// as my.askeva.io's Securities page: /2fa-status lists the authenticators
/// (up to 2 enabled), /setup-2fa + /verify-2fa add one, and the login
/// screen then asks for a code whenever the server says `requires2FA`.
class SecurityScreen extends StatefulWidget {
  const SecurityScreen({super.key});
  @override
  State<SecurityScreen> createState() => _SecurityScreenState();
}

class _SecurityScreenState extends State<SecurityScreen> {
  bool _loadingStatus = true;
  bool _busy = false;
  List<Map<String, dynamic>> _authenticators = const [];
  bool _adding = false; // wizard opened from the enabled view
  int _step = 0; // 0 device, 1 scan, 2 verify
  final _deviceCtrl = TextEditingController();
  final _otpControllers = List.generate(6, (_) => TextEditingController());
  final _otpNodes = List.generate(6, (_) => FocusNode());

  // The setup in progress, as returned by /setup-2fa.
  String _deviceName = '';
  String _secret = '';
  String _qrCode = '';
  String _authenticatorId = '';
  String? _otpError;

  List<Map<String, dynamic>> get _enabledAuths => _authenticators.where((a) => a['enabled'] == true).toList();
  List<Map<String, dynamic>> get _disabledAuths => _authenticators.where((a) => a['enabled'] != true).toList();
  bool get _enabled => _enabledAuths.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _loadStatus();
    _deviceCtrl.addListener(() {
      setState(() {});
    });
  }

  @override
  void dispose() {
    _deviceCtrl.dispose();
    for (final c in _otpControllers) {
      c.dispose();
    }
    for (final n in _otpNodes) {
      n.dispose();
    }
    super.dispose();
  }

  Future<void> _loadStatus() async {
    try {
      final list = await AppScope.of(context).auth.fetchAuthenticators();
      if (mounted) setState(() => _authenticators = list);
    } catch (e) {
      if (mounted) _snack(context, 'Could not load 2FA settings: $e', isError: true);
    } finally {
      if (mounted) setState(() => _loadingStatus = false);
    }
  }

  /// Runs a server action with the busy flag set; failures surface as a toast.
  Future<void> _act(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } catch (e) {
      if (mounted) _snack(context, e.toString(), isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _resetWizard() {
    _step = 0;
    _deviceCtrl.clear();
    _deviceName = '';
    _secret = '';
    _qrCode = '';
    _authenticatorId = '';
    _otpError = null;
    for (final c in _otpControllers) {
      c.clear();
    }
  }

  void _startAdding() {
    if (_enabledAuths.length >= 2) {
      _snack(context, 'You can only have up to 2 authenticators enabled.');
      return;
    }
    setState(() {
      _adding = true;
      _resetWizard();
    });
  }

  /// Abandons the wizard; a setup already started on the server is cleaned up.
  Future<void> _cancelSetup() async {
    final id = _authenticatorId;
    if (id.isNotEmpty) {
      try {
        await AppScope.of(context).auth.cleanupIncompleteAuth(id);
        if (mounted) _snack(context, 'Setup cancelled successfully');
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      _adding = false;
      _resetWizard();
    });
    _loadStatus();
  }

  Future<void> _startSetup() async {
    final name = _deviceCtrl.text.trim();
    if (name.isEmpty) {
      _snack(context, 'Please enter a device name', isError: true);
      return;
    }
    await _act(() async {
      final res = await AppScope.of(context).auth.setup2fa(name);
      if (!mounted) return;
      setState(() {
        _deviceName = name;
        _qrCode = '${res['qrCode'] ?? ''}';
        _secret = '${res['secret'] ?? ''}';
        _authenticatorId = '${res['authenticatorId'] ?? ''}';
        _step = 1;
      });
      _snack(context, 'New authenticator setup initiated');
    });
  }

  void _toVerifyStep() {
    setState(() {
      _step = 2;
      _otpError = null;
      for (final c in _otpControllers) {
        c.clear();
      }
    });
    Future.delayed(const Duration(milliseconds: 100), () {
      if (mounted && _otpNodes[0].canRequestFocus) {
        _otpNodes[0].requestFocus();
      }
    });
  }

  Future<void> _verifyAndEnable() async {
    final code = _otpControllers.map((c) => c.text).join();
    if (code.length != 6) {
      setState(() => _otpError = 'Please enter a valid 6-digit code');
      return;
    }
    setState(() {
      _busy = true;
      _otpError = null;
    });
    try {
      final res = await AppScope.of(context).auth.verify2fa(code, _authenticatorId);
      if (!mounted) return;
      final name = '${res['deviceName'] ?? _deviceName}';
      final codes = AuthRepository.backupCodeList(res['backupCodes']);
      _snack(context, 'Authenticator "$name" enabled successfully!');
      setState(() {
        _adding = false;
        _resetWizard();
      });
      if (codes.isNotEmpty) _showBackupCodesSheet(name, codes);
      await _loadStatus();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _otpError = e.toString().isEmpty ? 'Invalid verification code' : e.toString();
        for (final c in _otpControllers) {
          c.clear();
        }
      });
      _otpNodes[0].requestFocus();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _confirm(String title, String body, String action, {bool danger = false}) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          title,
          style: AppText.display(size: 19, weight: FontWeight.w700, letterSpacing: -0.4, color: danger ? AppColors.danger : AppColors.ink),
        ),
        content: Text(
          body,
          style: AppText.poppins(size: 13.5, weight: FontWeight.w600, color: AppColors.ink2),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(
              'Keep',
              style: AppText.poppins(size: 14, weight: FontWeight.w800, color: AppColors.ink3),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(
              action,
              style: AppText.poppins(size: 14, weight: FontWeight.w800, color: danger ? AppColors.danger : AppColors.evaGreenDeep),
            ),
          ),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _disable(Map<String, dynamic> a) async {
    final name = '${a['deviceName'] ?? ''}';
    if (!await _confirm('Disable Authenticator', 'Are you sure you want to disable "$name"?', 'Disable', danger: true)) return;
    if (!mounted) return;
    await _act(() async {
      await AppScope.of(context).auth.disable2fa('${a['id']}');
      if (mounted) _snack(context, 'Authenticator "$name" disabled successfully!');
      await _loadStatus();
    });
  }

  Future<void> _remove(Map<String, dynamic> a) async {
    final name = '${a['deviceName'] ?? ''}';
    if (!await _confirm('Remove Authenticator', 'Are you sure you want to remove "$name"? This cannot be undone.', 'Remove', danger: true)) {
      return;
    }
    if (!mounted) return;
    await _act(() async {
      await AppScope.of(context).auth.removeAuthenticator('${a['id']}');
      if (mounted) _snack(context, 'Authenticator "$name" removed successfully!');
      await _loadStatus();
    });
  }

  Future<void> _regenerateBackupCodes(Map<String, dynamic> a) async {
    final name = '${a['deviceName'] ?? ''}';
    if (!await _confirm('Generate New Backup Codes', 'This will invalidate all existing backup codes. Continue?', 'Generate')) return;
    if (!mounted) return;
    await _act(() async {
      final codes = await AppScope.of(context).auth.generateBackupCodes('${a['id']}');
      if (!mounted) return;
      _showBackupCodesSheet(name, codes);
      _snack(context, 'New backup codes generated for "$name"');
      await _loadStatus();
    });
  }

  void _viewBackupCodes(Map<String, dynamic> a) {
    final raw = a['backupCodes'];
    final used = <String>{
      if (raw is List)
        for (final e in raw)
          if (e is Map && e['used'] == true) '${e['code']}',
    };
    _showBackupCodesSheet('${a['deviceName'] ?? ''}', AuthRepository.backupCodeList(raw), used: used);
  }

  String _formatSecret(String s) {
    if (s.isEmpty) return '';
    final chunks = <String>[];
    for (int i = 0; i < s.length; i += 4) {
      final end = (i + 4 < s.length) ? i + 4 : s.length;
      chunks.add(s.substring(i, end));
    }
    return chunks.join(' ');
  }

  String _formatDate(dynamic raw) {
    final d = DateTime.tryParse('${raw ?? ''}')?.toLocal();
    if (d == null) return '—';
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${months[d.month - 1]} ${d.day}, ${d.year}';
  }

  /// `qrCode` from /setup-2fa is an image URL — normally a base64 data URL.
  Widget _qrImage() {
    const broken = Icon(Icons.broken_image_outlined, color: AppColors.danger);
    if (_qrCode.startsWith('data:')) {
      try {
        return Image.memory(base64Decode(_qrCode.substring(_qrCode.indexOf(',') + 1)), fit: BoxFit.cover);
      } catch (_) {
        return broken;
      }
    }
    if (_qrCode.isEmpty) return broken;
    return Image.network(
      _qrCode,
      fit: BoxFit.cover,
      loadingBuilder: (context, child, loadingProgress) {
        if (loadingProgress == null) return child;
        return const Center(child: CircularProgressIndicator(color: AppColors.evaGreen, strokeWidth: 2));
      },
      errorBuilder: (context, error, stackTrace) => broken,
    );
  }

  void _showBackupCodesSheet(String deviceName, List<String> codes, {Set<String> used = const {}}) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        decoration: const BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
        ),
        padding: EdgeInsets.fromLTRB(20, 18, 20, MediaQuery.of(ctx).viewInsets.bottom + MediaQuery.of(ctx).padding.bottom + 20),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: const BoxDecoration(color: AppColors.evaGreen, shape: BoxShape.circle),
                    child: const Icon(Icons.verified_user_rounded, color: Colors.white, size: 18),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Backup Codes - ${deviceName.isEmpty ? 'New Authenticator' : deviceName}',
                          style: AppText.poppins(size: 15, weight: FontWeight.w800, color: AppColors.ink),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          "Keep these one-time codes safe — they're your secure fallback access.",
                          style: AppText.poppins(size: 11, weight: FontWeight.w600, color: AppColors.ink3),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    icon: const Icon(Icons.close_rounded, size: 20, color: AppColors.ink4),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFFDE7),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFFFF59D)),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.warning_amber_rounded, color: Color(0xFFFBC02D), size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Important: Save these backup codes!',
                            style: AppText.poppins(size: 12.5, weight: FontWeight.w800, color: AppColors.ink),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'These codes can be used to access your account if you lose your authenticator device. Each code can only be used once.',
                            style: AppText.poppins(size: 11.5, weight: FontWeight.w600, color: AppColors.ink3, height: 1.4),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                  childAspectRatio: 3.4,
                ),
                itemCount: codes.length,
                itemBuilder: (context, idx) {
                  final code = codes[idx];
                  final isUsed = used.contains(code);
                  return Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: AppColors.line),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            code,
                            style: AppText.poppins(
                              size: 12,
                              weight: FontWeight.w700,
                              color: isUsed ? AppColors.ink4 : AppColors.ink,
                            ).copyWith(decoration: isUsed ? TextDecoration.lineThrough : null),
                          ),
                        ),
                        GestureDetector(
                          onTap: () {
                            Clipboard.setData(ClipboardData(text: code));
                            _snack(context, 'Code copied');
                          },
                          child: const Icon(Icons.copy_rounded, color: AppColors.ink4, size: 14),
                        ),
                      ],
                    ),
                  );
                },
              ),
              const SizedBox(height: 18),
              Text(
                'Instructions',
                style: AppText.poppins(size: 14, weight: FontWeight.w800, color: AppColors.ink),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  const Icon(Icons.lock_outline_rounded, color: AppColors.evaGreenDeep, size: 16),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Store these codes in a secure location.',
                      style: AppText.poppins(size: 12.5, weight: FontWeight.w600, color: AppColors.ink2),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: codes.join('\n')));
                        _snack(context, 'Backup codes downloaded (copied to clipboard)');
                      },
                      icon: const Icon(Icons.download_rounded, size: 15, color: AppColors.ink2),
                      label: Text(
                        'Download',
                        style: AppText.poppins(size: 12, weight: FontWeight.w800, color: AppColors.ink2),
                      ),
                      style: OutlinedButton.styleFrom(
                        side: const BorderSide(color: AppColors.line),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: const StadiumBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: codes.join('\n')));
                        _snack(context, 'All backup codes copied');
                      },
                      icon: const Icon(Icons.copy_all_rounded, size: 15, color: AppColors.ink2),
                      label: Text(
                        'Copy All',
                        style: AppText.poppins(size: 12, weight: FontWeight.w800, color: AppColors.ink2),
                      ),
                      style: OutlinedButton.styleFrom(
                        side: const BorderSide(color: AppColors.line),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: const StadiumBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: () => Navigator.of(ctx).pop(),
                      icon: const Icon(Icons.check_circle_outline_rounded, size: 15, color: Colors.white),
                      label: Text(
                        'Done',
                        style: AppText.poppins(size: 12, weight: FontWeight.w800, color: Colors.white),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.evaGreen,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: const StadiumBorder(),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final on = _enabled;
    return SettingsSubScaffold(
      title: 'Securities',
      body: _loadingStatus
          ? const SkeletonCards(count: 3, padding: EdgeInsets.fromLTRB(16, 14, 16, 16))
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
                  child: Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: on ? const [Color(0xFFF1FBE7), Color(0xFFF5FBEE)] : const [Color(0xFFFFF6E0), Color(0xFFFFFBF0)],
                      ),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: const Color(0xFFE9EFE6)),
                    ),
                    child: Row(
                      children: [
                        ProtoTile(Icons.shield_outlined, size: 46, pal: (on ? AppColors.evaGreen : const Color(0xFFF59E0B), Colors.white)),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Two-Factor Authentication',
                                style: AppText.display(size: 16, weight: FontWeight.w700, letterSpacing: -0.3, color: AppColors.ink),
                              ),
                              const SizedBox(height: 3),
                              ProtoPill('● ${on ? 'Enabled' : 'Not Enabled'}', pal: (Colors.white, on ? AppColors.evaGreenDark : const Color(0xFF8A5A00))),
                              const SizedBox(height: 3),
                              Text(
                                on ? 'Add an extra layer of security to your account' : 'Your account is not yet protected — enable 2FA to stay secure',
                                style: ProtoText.t3(),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Expanded(child: _enabled && !_adding ? _enabledView() : _wizardView()),
              ],
            ),
    );
  }

  /// A white `.card` (padding 16) used by every block on this page.
  Widget _secCard(List<Widget> children) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(16),
    decoration: _cardDeco(),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
  );

  Widget _secTitle(String t, {double size = 16}) => Text(
    t,
    style: AppText.display(size: size, weight: FontWeight.w700, letterSpacing: -0.3, color: AppColors.ink),
  );

  Widget _enabledView() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 40),
      children: [
        Row(
          children: [
            Expanded(child: _secTitle('Enabled Authenticators')),
            if (_enabledAuths.length < 2) ProtoButton.soft('Add Authenticator', icon: Icons.add_rounded, small: true, onTap: _busy ? null : _startAdding),
          ],
        ),
        const SizedBox(height: 12),
        for (final a in _enabledAuths) ...[_authenticatorCard(a), const SizedBox(height: 12)],
        ..._disabledSection(),
      ],
    );
  }

  Widget _authenticatorCard(Map<String, dynamic> a) {
    final raw = a['backupCodes'];
    final total = raw is List ? raw.length : 0;
    final remaining = raw is List ? raw.where((e) => !(e is Map && e['used'] == true)).length : 0;
    final lastUsed = a['lastUsed'];
    return _secCard([
      Row(
        children: [
          const ProtoTile(Icons.smartphone_rounded, size: 40),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '${a['deviceName'] ?? ''}',
              style: AppText.sans(size: 14, weight: FontWeight.w800, color: AppColors.ink),
            ),
          ),
          const ProtoPill('✓ Active'),
        ],
      ),
      const SizedBox(height: 10),
      Row(
        children: [
          Expanded(child: _infoCell(Icons.calendar_today_rounded, 'Added date', Text(_formatDate(a['setupAt']), style: _infoValue))),
          const SizedBox(width: 12),
          Expanded(child: _infoCell(Icons.key_rounded, 'Backup codes', Text('$remaining/$total available', style: _infoValue))),
        ],
      ),
      if (lastUsed != null && '$lastUsed'.isNotEmpty) ...[
        const SizedBox(height: 10),
        Row(
          children: [
            const Icon(Icons.history_rounded, size: 13, color: AppColors.ink3),
            const SizedBox(width: 4),
            Text('Last used: ${_formatDate(lastUsed)}', style: ProtoText.t3()),
          ],
        ),
      ],
      const SizedBox(height: 10),
      Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          ProtoButton.outline('View Backup Codes', icon: Icons.visibility_outlined, small: true, onTap: _busy ? null : () => _viewBackupCodes(a)),
          ProtoButton.outline('Generate New Codes', icon: Icons.refresh_rounded, small: true, onTap: _busy ? null : () => _regenerateBackupCodes(a)),
          ProtoButton.danger('Disable', icon: Icons.block_rounded, small: true, onTap: _busy ? null : () => _disable(a)),
        ],
      ),
    ]);
  }

  TextStyle get _infoValue => AppText.sans(size: 13, weight: FontWeight.w800, color: AppColors.ink);

  /// `.cstat`: a page-coloured tile with a small label over a bold value.
  Widget _infoCell(IconData icon, String label, Widget value) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: AppColors.surface2, borderRadius: BorderRadius.circular(14)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 13, color: AppColors.ink3),
              const SizedBox(width: 4),
              Flexible(child: Text(label, style: ProtoText.t3())),
            ],
          ),
          const SizedBox(height: 2),
          value,
        ],
      ),
    );
  }

  /// Disabled (or never-verified) authenticators — the web page offers only Remove.
  List<Widget> _disabledSection() {
    final disabled = _disabledAuths;
    if (disabled.isEmpty) return const [];
    return [
      const SizedBox(height: 4),
      _secTitle('Disabled Authenticators'),
      const SizedBox(height: 10),
      for (final a in disabled) ...[
        Container(
          padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
          decoration: _cardDeco(),
          child: Row(
            children: [
              const ProtoTile(Icons.lock_open_rounded, size: 38, pal: ProtoPal.grey),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  '${a['deviceName'] ?? ''}',
                  style: AppText.sans(size: 14, weight: FontWeight.w800, color: AppColors.ink2),
                ),
              ),
              IconButton(
                onPressed: _busy ? null : () => _remove(a),
                icon: const Icon(Icons.delete_outline_rounded, color: AppColors.danger, size: 18),
                tooltip: 'Remove Authenticator',
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
      ],
    ];
  }

  /// `.steps`: three numbered circles joined by short lines, labels under.
  Widget _wizardView() {
    Widget dot(int i) {
      final on = i <= _step;
      return Container(
        width: 30,
        height: 30,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: on ? AppColors.evaGreen : Colors.white,
          shape: BoxShape.circle,
          border: Border.all(color: on ? AppColors.evaGreen : AppColors.line, width: 2),
        ),
        child: i < _step
            ? const Icon(Icons.check_rounded, size: 14, color: Colors.white)
            : Text(
                '${i + 1}',
                style: AppText.sans(size: 12, weight: FontWeight.w800, color: on ? Colors.white : AppColors.ink3),
              ),
      );
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var i = 0; i < 3; i++) ...[if (i > 0) Container(width: 34, height: 2, color: i <= _step ? AppColors.evaGreen : AppColors.line), dot(i)],
                ],
              ),
              const SizedBox(height: 12),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    for (var i = 0; i < 3; i++)
                      Text(
                        i == 0 ? 'Device Name' : (i == 1 ? 'Scan QR' : 'Verify'),
                        style: AppText.sans(size: 11, weight: FontWeight.w800, color: AppColors.ink3),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 40), child: _stepBody()),
        ),
      ],
    );
  }

  Widget _fieldLabel(String t, {bool required = false}) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Text.rich(
      TextSpan(
        style: AppText.sans(size: 12, weight: FontWeight.w800, color: AppColors.ink2),
        children: [
          TextSpan(text: t),
          if (required)
            const TextSpan(
              text: ' *',
              style: TextStyle(color: AppColors.danger),
            ),
        ],
      ),
    ),
  );

  Widget _stepBody() {
    if (_step == 0) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _secCard([
            _secTitle('Setup New Authenticator'),
            const SizedBox(height: 10),
            _fieldLabel('Device Name', required: true),
            TextField(
              controller: _deviceCtrl,
              style: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink),
              decoration: _protoInput('e.g., Google Auth on iPhone'),
            ),
            const SizedBox(height: 6),
            Text('Give this authenticator a descriptive name to identify it later.', style: ProtoText.t3()),
            const SizedBox(height: 12),
            ProtoButton(
              'Generate Secret & QR',
              icon: Icons.qr_code_2_rounded,
              block: true,
              busy: _busy,
              onTap: _deviceCtrl.text.trim().isEmpty || _busy ? null : _startSetup,
            ),
            if (_adding) ...[
              const SizedBox(height: 8),
              Center(
                child: TextButton(
                  onPressed: _busy ? null : _cancelSetup,
                  child: Text(
                    'Cancel',
                    style: AppText.sans(size: 12.5, weight: FontWeight.w800, color: AppColors.ink3),
                  ),
                ),
              ),
            ],
          ]),
          if (!_enabled) ...[const SizedBox(height: 12), ..._disabledSection()],
          _stepperGuide(),
          _supportedApps(),
          const SizedBox(height: 24),
        ],
      );
    } else if (_step == 1) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: _cardDeco(),
            child: Column(
              children: [
                Align(alignment: Alignment.centerLeft, child: _secTitle('Scan QR Code')),
                const SizedBox(height: 12),
                Center(
                  child: Container(
                    width: 160,
                    height: 160,
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppColors.line),
                    ),
                    child: _qrImage(),
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  'or enter the key manually',
                  style: AppText.poppins(size: 12, weight: FontWeight.w700, color: AppColors.ink3),
                ),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.surface2,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppColors.line),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          _formatSecret(_secret),
                          style: AppText.poppins(size: 12.5, weight: FontWeight.w700, color: AppColors.ink),
                        ),
                      ),
                      const SizedBox(width: 8),
                      GestureDetector(
                        onTap: () {
                          Clipboard.setData(ClipboardData(text: _secret));
                          _snack(context, 'Secret key copied');
                        },
                        child: const Icon(Icons.copy_rounded, color: AppColors.evaGreenDeep, size: 16),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'Open your authenticator app, add an account, and scan this QR (or type the key). A 6-digit code will appear.',
                  style: AppText.poppins(size: 11.5, weight: FontWeight.w600, color: AppColors.ink3),
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Expanded(child: ProtoButton.soft('Cancel', block: true, onTap: _busy ? null : _cancelSetup)),
                    const SizedBox(width: 8),
                    Expanded(child: ProtoButton('Continue', block: true, onTap: _busy ? null : _toVerifyStep)),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
        ],
      );
    } else {
      final otpComplete = _otpControllers.every((c) => c.text.isNotEmpty);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: _cardDeco(),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _secTitle('Verify'),
                const SizedBox(height: 10),
                Text(
                  'Enter the 6-digit code shown in your authenticator app for $_deviceName.',
                  style: AppText.poppins(size: 12, weight: FontWeight.w600, color: AppColors.ink3),
                ),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: List.generate(6, (i) {
                    return SizedBox(
                      width: 44,
                      height: 52,
                      child: TextField(
                        controller: _otpControllers[i],
                        focusNode: _otpNodes[i],
                        textAlign: TextAlign.center,
                        keyboardType: TextInputType.number,
                        maxLength: 1,
                        style: AppText.poppins(size: 20, weight: FontWeight.w800, color: AppColors.ink),
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                        decoration: InputDecoration(
                          counterText: '',
                          filled: true,
                          fillColor: AppColors.surface2,
                          contentPadding: EdgeInsets.zero,
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: const BorderSide(color: AppColors.line),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: const BorderSide(color: AppColors.evaGreen, width: 1.6),
                          ),
                        ),
                        onChanged: (v) {
                          if (v.isNotEmpty) {
                            if (i < 5) {
                              _otpNodes[i + 1].requestFocus();
                            } else {
                              FocusScope.of(context).unfocus();
                              _verifyAndEnable();
                            }
                          }
                          if (v.isEmpty && i > 0) {
                            _otpNodes[i - 1].requestFocus();
                          }
                          setState(() {});
                        },
                      ),
                    );
                  }),
                ),
                if (_otpError != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    _otpError!,
                    style: AppText.poppins(size: 12, weight: FontWeight.w700, color: AppColors.danger),
                  ),
                ],
                const SizedBox(height: 20),
                Row(
                  children: [
                    Expanded(child: ProtoButton.soft('Back', block: true, onTap: _busy ? null : () => setState(() => _step = 1))),
                    const SizedBox(width: 8),
                    Expanded(
                      child: ProtoButton(
                        'Verify & Enable',
                        icon: Icons.shield_outlined,
                        block: true,
                        busy: _busy,
                        onTap: otpComplete && !_busy ? _verifyAndEnable : null,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
        ],
      );
    }
  }

  Widget _stepperGuide() {
    final guides = [
      (Icons.edit_outlined, '1. Name It', 'Choose a friendly name for your authenticator device.'),
      (Icons.qr_code_2_rounded, '2. Scan QR Code', 'Open your authenticator app and scan the QR code shown.'),
      (Icons.key_rounded, '3. Manual Entry', 'Alternatively, enter the secret key manually into your app.'),
      (Icons.check_circle_outline_rounded, '4. Verify', 'Enter the 6-digit code from your authenticator app to verify.'),
      (Icons.list_alt_rounded, '5. Save Backup Codes', 'Download or copy your backup codes and keep them secure.'),
    ];

    Widget cell((IconData, String, String) g) => Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: AppColors.surface2, borderRadius: BorderRadius.circular(14)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ProtoTile(g.$1, size: 32, radius: 999),
          const SizedBox(height: 6),
          Text(
            g.$2,
            style: AppText.sans(size: 12, weight: FontWeight.w800, color: AppColors.ink),
          ),
          const SizedBox(height: 2),
          Text(g.$3, style: ProtoText.t3()),
        ],
      ),
    );

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: _secCard([
        Text(
          'Setup Guide',
          style: AppText.sans(size: 14, weight: FontWeight.w800, color: AppColors.ink),
        ),
        const SizedBox(height: 10),
        for (var r = 0; r < guides.length; r += 2) ...[
          if (r > 0) const SizedBox(height: 12),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: cell(guides[r])),
                const SizedBox(width: 12),
                Expanded(child: r + 1 < guides.length ? cell(guides[r + 1]) : const SizedBox()),
              ],
            ),
          ),
        ],
      ]),
    );
  }

  Widget _supportedApps() {
    const apps = ['Google Authenticator', 'Microsoft Authenticator', 'Authy', 'Duo Mobile', 'Any TOTP-Compatible App'];
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: _secCard([
        Text(
          'Supported Authenticator Apps',
          style: AppText.sans(size: 14, weight: FontWeight.w800, color: AppColors.ink),
        ),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, children: [for (final a in apps) ProtoPill(a, pal: ProtoPal.grey)]),
      ]),
    );
  }
}

// ---------------------------------------------------------------------------
// QR Code generator
// ---------------------------------------------------------------------------

/// The page numbers User Attributes shows: up to five, round [current].
List<int> attributePageWindow(int current, int total) {
  if (total <= 5) return [for (var p = 1; p <= total; p++) p];
  var start = (current - 2).clamp(1, total - 4);
  return [for (var p = start; p < start + 5; p++) p];
}

class QrCodeScreen extends StatefulWidget {
  final AppNav nav;
  const QrCodeScreen({super.key, required this.nav});
  @override
  State<QrCodeScreen> createState() => _QrCodeScreenState();
}

class _QrCodeScreenState extends State<QrCodeScreen> {
  // Empty: the QR carries only what the user types (as on the web).
  final _msgCtrl = TextEditingController();
  String _format = 'PNG';
  bool _loading = true;
  bool _generating = false;
  List<Map<String, dynamic>> _qrCodes = [];

  String? _newQrCodeUrl;
  String? _newDeepLinkUrl;
  String _newQrMessage = ''; // the message of the QR on show (the box is cleared after Generate)

  @override
  void initState() {
    super.initState();
    _loadHistory();
  }

  @override
  void dispose() {
    _msgCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadHistory() async {
    setState(() => _loading = true);
    try {
      final res = await AppScope.of(context).agents.fetchQrCodes();
      if (!mounted) return;
      setState(() {
        _qrCodes = res;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _qrCodes = [];
        _loading = false;
      });
    }
  }

  String _formatDateString(String dateStr) {
    try {
      final dt = DateTime.parse(dateStr).toLocal();
      final day = dt.day.toString().padLeft(2, '0');
      final month = dt.month.toString().padLeft(2, '0');
      final year = dt.year;
      final hour24 = dt.hour;
      final ampm = hour24 >= 12 ? 'PM' : 'AM';
      final hour12 = hour24 % 12 == 0 ? 12 : hour24 % 12;
      final min = dt.minute.toString().padLeft(2, '0');
      return '$day-$month-$year $hour12:$min $ampm';
    } catch (_) {
      return dateStr;
    }
  }

  Future<void> _generateQrCode() async {
    final msg = _msgCtrl.text.trim();
    if (msg.isEmpty) {
      _snack(context, 'Please enter a message', isError: true);
      return;
    }

    Map<String, dynamic>? existing;
    for (final item in _qrCodes) {
      final itemMsg = (item['prefilledMessage'] ?? '').toString().trim();
      if (itemMsg.toLowerCase() == msg.toLowerCase()) {
        existing = item;
        break;
      }
    }

    if (existing != null) {
      setState(() {
        _newQrCodeUrl = (existing?['qrCodeUrl'] ?? '').toString();
        _newDeepLinkUrl = (existing?['deepLinkUrl'] ?? '').toString();
        _newQrMessage = (existing?['prefilledMessage'] ?? msg).toString();
        _generating = false;
      });
      _snack(context, 'Prefilled message already exists. Showing the existing QR code.');
      return;
    }

    setState(() => _generating = true);
    try {
      final res = await AppScope.of(context).agents.createQrCode({'prefilledMessage': msg, 'generateQrImage': _format});
      setState(() {
        _newQrCodeUrl = res['qr_image_url'];
        _newDeepLinkUrl = res['deep_link_url'];
        _newQrMessage = msg;
        _generating = false;
      });
      // Generated: empty the box for the next message.
      _msgCtrl.clear();
      _loadHistory();
      _snack(context, 'QR Code generated successfully');
    } catch (e) {
      setState(() => _generating = false);
      _snack(context, 'Failed to generate QR Code: $e', isError: true);
    }
  }

  /// Saves the QR image to Downloads as `whatsapp_qr_code.<format>`, as
  /// the web names it.
  Future<void> _downloadQrCode(String url) async {
    if (url.isEmpty) {
      _snack(context, 'Failed to download QR code.', isError: true);
      return;
    }
    try {
      final resp = await http.get(Uri.parse(url));
      if (resp.statusCode < 200 || resp.statusCode >= 300 || resp.bodyBytes.isEmpty) throw Exception('HTTP ${resp.statusCode}');
      final lower = url.toLowerCase().split('?').first;
      final ext = lower.endsWith('.svg') ? 'svg' : (lower.endsWith('.jpg') || lower.endsWith('.jpeg') ? 'jpg' : _format.toLowerCase());
      final saved = await saveBytesToDownloads(resp.bodyBytes, 'whatsapp_qr_code.$ext');
      if (mounted) _snack(context, 'QR code downloaded. Saved to ${saved.place}');
    } catch (_) {
      if (mounted) _snack(context, 'Failed to download QR code.', isError: true);
    }
  }

  /// Copy: the QR's WhatsApp link, as on the web.
  Future<void> _copyQrLink(String link) async {
    if (link.isEmpty) {
      _snack(context, 'Failed to copy link.', isError: true);
      return;
    }
    await Clipboard.setData(ClipboardData(text: link));
    if (mounted) _snack(context, 'Link copied to clipboard!');
  }

  /// View: the QR image full screen (pinch to zoom).
  void _viewQrCode(String url) {
    if (url.isEmpty) return;
    // Download lives in QR Code History, not in the view.
    openMedia(context, url, kind: MediaKind.image, fileName: 'whatsapp_qr_code.${_format.toLowerCase()}', showDownload: false);
  }

  void _showEditQrCodeDialog(Map<String, dynamic> item) {
    final editCtrl = TextEditingController(text: item['prefilledMessage'] ?? '');
    bool saving = false;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setSt) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text(
            'Edit Message',
            style: AppText.display(size: 19, weight: FontWeight.w700, letterSpacing: -0.4, color: AppColors.ink),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    'Edit Message',
                    style: AppText.poppins(size: 13, weight: FontWeight.w700, color: AppColors.ink2),
                  ),
                  Text(
                    ' *',
                    style: AppText.poppins(size: 13, weight: FontWeight.w700, color: AppColors.danger),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              TextField(
                controller: editCtrl,
                maxLines: 4,
                maxLength: 140,
                style: AppText.poppins(size: 14, weight: FontWeight.w600, color: AppColors.ink),
                decoration: InputDecoration(
                  hintText: 'Enter new message',
                  filled: true,
                  fillColor: AppColors.surface2,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(color: AppColors.line),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: const BorderSide(color: AppColors.evaGreen, width: 1.5),
                  ),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(
                'Cancel',
                style: AppText.poppins(size: 14, weight: FontWeight.w800, color: AppColors.ink3),
              ),
            ),
            TextButton(
              onPressed: saving
                  ? null
                  : () async {
                      final updated = editCtrl.text.trim();
                      if (updated.isEmpty) {
                        _snack(context, 'Message cannot be empty', isError: true);
                        return;
                      }

                      setSt(() => saving = true);
                      try {
                        await AppScope.of(context).agents.editQrCode(item['_id'] ?? '', {'prefilledMessage': updated});
                        _snack(context, 'QR Code updated successfully');
                        Navigator.of(ctx).pop();
                        _loadHistory();
                      } catch (e) {
                        setSt(() => saving = false);
                        _snack(context, 'Failed to update QR Code: $e', isError: true);
                      }
                    },
              child: Text(
                'Update',
                style: AppText.poppins(size: 14, weight: FontWeight.w800, color: AppColors.evaGreenDeep),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _confirmDeleteQrCode(Map<String, dynamic> item) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          'Delete Confirmation',
          style: AppText.display(size: 19, weight: FontWeight.w700, letterSpacing: -0.4, color: AppColors.danger),
        ),
        content: Text(
          'Are you sure you want to delete this QR Code?',
          style: AppText.poppins(size: 13.5, weight: FontWeight.w600, color: AppColors.ink2),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(
              'Cancel',
              style: AppText.poppins(size: 14, weight: FontWeight.w800, color: AppColors.ink3),
            ),
          ),
          TextButton(
            onPressed: () async {
              Navigator.of(ctx).pop();
              setState(() => _loading = true);
              try {
                await AppScope.of(context).agents.deleteQrCode(item['_id'] ?? '');
                _snack(context, 'QR Code deleted successfully');
                _loadHistory();
              } catch (e) {
                _snack(context, 'Failed to delete QR Code: $e', isError: true);
                setState(() => _loading = false);
              }
            },
            child: Text(
              'Delete',
              style: AppText.poppins(size: 14, weight: FontWeight.w800, color: AppColors.danger),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    TextStyle label() => AppText.sans(size: 12, weight: FontWeight.w800, color: AppColors.ink2);
    Widget secTitle(String t) => Text(
      t,
      style: AppText.display(size: 16, weight: FontWeight.w700, letterSpacing: -0.3, color: AppColors.ink),
    );
    return SettingsSubScaffold(
      title: 'QR Code',
      body: _loading && _qrCodes.isEmpty
          ? const SkeletonView(
              padding: EdgeInsets.fromLTRB(16, 16, 16, 30),
              children: [
                SkeletonForm(fields: 2, padding: EdgeInsets.zero),
                SizedBox(height: 24),
                SkeletonStats(count: 4, padding: EdgeInsets.zero),
              ],
            )
          : RefreshIndicator(
              onRefresh: _loadHistory,
              color: AppColors.evaGreen,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 30),
                children: [
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: _cardDeco(),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        secTitle('Generate WhatsApp QR Code'),
                        const SizedBox(height: 10),
                        Text.rich(
                          TextSpan(
                            style: label(),
                            children: const [
                              TextSpan(text: 'Enter Message'),
                              TextSpan(
                                text: ' *',
                                style: TextStyle(color: AppColors.danger),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 6),
                        TextField(
                          controller: _msgCtrl,
                          maxLength: 140,
                          minLines: 3,
                          maxLines: 3,
                          style: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink, height: 1.45),
                          decoration: _protoInput(
                            'Enter message for QR',
                          ).copyWith(counterStyle: label(), contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12)),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          'Select Format',
                          style: AppText.sans(size: 11, weight: FontWeight.w800, color: AppColors.ink3),
                        ),
                        const SizedBox(height: 10),
                        // `.segmini`: PNG / SVG.
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(3),
                          decoration: BoxDecoration(color: AppColors.surface3, borderRadius: BorderRadius.circular(12)),
                          child: Row(
                            children: [
                              for (final fmt in const ['PNG', 'SVG'])
                                GestureDetector(
                                  onTap: () => setState(() => _format = fmt),
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 200),
                                    height: 30,
                                    constraints: const BoxConstraints(minWidth: 34),
                                    padding: const EdgeInsets.symmetric(horizontal: 10),
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: _format == fmt ? Colors.white : Colors.transparent,
                                      borderRadius: BorderRadius.circular(9),
                                      boxShadow: _format == fmt ? const [BoxShadow(color: Color(0x1F15231A), blurRadius: 4, offset: Offset(0, 1))] : null,
                                    ),
                                    child: Text(
                                      fmt,
                                      style: AppText.sans(size: 11.5, weight: FontWeight.w800, color: _format == fmt ? AppColors.ink : AppColors.ink3),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),
                        ProtoButton(
                          'Generate QR Code',
                          icon: Icons.qr_code_2_rounded,
                          block: true,
                          busy: _generating,
                          onTap: _generating ? null : _generateQrCode,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (_newQrCodeUrl != null) ...[
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: _cardDeco(),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Align(alignment: Alignment.centerLeft, child: secTitle('Generated QR Code')),
                          const SizedBox(height: 10),
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
                            child: GestureDetector(
                              onTap: () => _viewQrCode(_newQrCodeUrl!),
                              child: Image.network(
                                _newQrCodeUrl!,
                                width: 170,
                                height: 170,
                                fit: BoxFit.contain,
                                errorBuilder: (_, _, _) => const Icon(Icons.qr_code_2_rounded, size: 100, color: AppColors.ink4),
                              ),
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(_newQrMessage, style: ProtoText.t2(), textAlign: TextAlign.center),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(
                                child: ProtoButton.outline(
                                  'View',
                                  icon: Icons.visibility_outlined,
                                  small: true,
                                  block: true,
                                  onTap: () => _viewQrCode(_newQrCodeUrl!),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: ProtoButton.outline(
                                  'Copy',
                                  icon: Icons.copy_rounded,
                                  small: true,
                                  block: true,
                                  onTap: () => _copyQrLink(_newDeepLinkUrl ?? ''),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: ProtoButton.soft(
                                  'Clear',
                                  icon: Icons.close_rounded,
                                  small: true,
                                  block: true,
                                  onTap: () {
                                    setState(() {
                                      _newQrCodeUrl = null;
                                      _newDeepLinkUrl = null;
                                      _newQrMessage = '';
                                    });
                                  },
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  Padding(padding: const EdgeInsets.only(top: 4, bottom: 12), child: secTitle('QR Code History')),
                  if (_qrCodes.isEmpty)
                    const ProtoEmptyState(icon: Icons.qr_code_2_rounded, title: 'No QR codes generated yet')
                  else
                    Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [for (final item in _qrCodes) SizedBox(width: (MediaQuery.of(context).size.width - 44) / 2, child: _historyCard(item))],
                    ),
                ],
              ),
            ),
    );
  }

  Widget _historyCard(Map<String, dynamic> item) {
    final msg = (item['prefilledMessage'] ?? '').toString();
    final dateStr = (item['createdAt'] ?? '').toString();
    final formattedDate = _formatDateString(dateStr);
    final qrUrl = (item['qrCodeUrl'] ?? '').toString();
    final deepLink = (item['deepLinkUrl'] ?? '').toString();

    // Five icons share the card's width, so the row fits any phone.
    Widget ibtn(IconData icon, VoidCallback onTap, {bool danger = false}) => Expanded(
      child: SizedBox(
        height: 34,
        child: IconButton(
          onPressed: onTap,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 0, minHeight: 34),
          splashRadius: 18,
          icon: Icon(icon, size: 18, color: danger ? AppColors.danger : AppColors.ink3),
        ),
      ),
    );

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: _cardDeco(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
              child: GestureDetector(
                onTap: () => _viewQrCode(qrUrl),
                child: Image.network(
                  qrUrl,
                  width: 96,
                  height: 96,
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) => const Icon(Icons.qr_code_2_rounded, size: 80, color: AppColors.ink),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          RichText(
            text: TextSpan(
              style: AppText.sans(size: 11.5, weight: FontWeight.w500, color: AppColors.ink),
              children: [
                TextSpan(
                  text: 'Message: ',
                  style: AppText.sans(size: 11.5, weight: FontWeight.w800, color: AppColors.ink),
                ),
                TextSpan(text: msg),
              ],
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 8),
          RichText(
            text: TextSpan(
              style: ProtoText.t3(),
              children: [
                TextSpan(
                  text: 'Created: ',
                  style: AppText.sans(size: 11, weight: FontWeight.w800, color: AppColors.ink3),
                ),
                TextSpan(text: formattedDate),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              ibtn(Icons.visibility_outlined, () => _viewQrCode(qrUrl)),
              ibtn(Icons.copy_rounded, () => _copyQrLink(deepLink)),
              ibtn(Icons.download_rounded, () => _downloadQrCode(qrUrl)),
              ibtn(Icons.edit_outlined, () => _showEditQrCodeDialog(item)),
              ibtn(Icons.delete_outline_rounded, () => _confirmDeleteQrCode(item), danger: true),
            ],
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// User Attributes CRUD
// ---------------------------------------------------------------------------

class UserAttributesScreen extends StatefulWidget {
  const UserAttributesScreen({super.key});
  @override
  State<UserAttributesScreen> createState() => _UserAttributesScreenState();
}

class _UserAttributesScreenState extends State<UserAttributesScreen> {
  final _searchCtrl = TextEditingController();
  String _query = '';
  bool _loading = true;
  List<Map<String, dynamic>> _attrs = [];
  int _currentPage = 1;
  int _pageSize = 10;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    setState(() => _loading = true);
    try {
      final list = await AppScope.of(context).agents.fetchUserAttributes();
      setState(() {
        _attrs = list;
        _loading = false;
      });
    } catch (e) {
      setState(() => _loading = false);
      _snack(context, 'Failed to load user attributes: $e', isError: true);
    }
  }

  String _formatAttrText(dynamic text) {
    if (text == null) return '';
    final s = text.toString();
    if (s.isEmpty) return '';
    if (s.startsWith('\$')) return s;
    return '\$$s';
  }

  void _showCreateEditAttributeDialog(Map<String, dynamic>? existing) {
    final isEdit = existing != null;

    String cleanText(dynamic text) {
      if (text == null) return '';
      final s = text.toString();
      if (s.startsWith('\$')) return s.substring(1);
      return s;
    }

    final nameCtrl = TextEditingController(text: isEdit ? cleanText(existing['key']) : '');
    final valCtrl = TextEditingController(text: isEdit ? cleanText(existing['val']) : '');
    bool saving = false;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setSt) => Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
          child: Container(
            decoration: const BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
            ),
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 20),
                    decoration: BoxDecoration(color: AppColors.surface3, borderRadius: BorderRadius.circular(2)),
                  ),
                ),
                Text(
                  isEdit ? 'Edit Attribute' : 'Create User Attribute',
                  style: AppText.poppins(size: 18, weight: FontWeight.w800, color: AppColors.ink),
                ),
                const SizedBox(height: 20),
                Row(
                  children: [
                    Text(
                      'Name',
                      style: AppText.poppins(size: 13.5, weight: FontWeight.w700, color: AppColors.ink2),
                    ),
                    Text(
                      ' *',
                      style: AppText.poppins(size: 13.5, weight: FontWeight.w700, color: AppColors.danger),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: nameCtrl,
                  enabled: !isEdit,
                  style: AppText.poppins(size: 14, weight: FontWeight.w600, color: isEdit ? AppColors.ink3 : AppColors.ink),
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.local_offer_outlined, color: AppColors.ink3, size: 18),
                    hintText: 'Name',
                    filled: true,
                    fillColor: isEdit ? AppColors.surface3 : AppColors.surface2,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: AppColors.line),
                    ),
                    disabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: AppColors.line),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: const BorderSide(color: AppColors.evaGreen, width: 1.5),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'Value (Optional)',
                  style: AppText.poppins(size: 13.5, weight: FontWeight.w700, color: AppColors.ink2),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: valCtrl,
                  autofocus: isEdit,
                  style: AppText.poppins(size: 14, weight: FontWeight.w600, color: AppColors.ink),
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.edit_outlined, color: AppColors.ink3, size: 18),
                    hintText: 'Value',
                    filled: true,
                    fillColor: AppColors.surface2,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: AppColors.line),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: const BorderSide(color: AppColors.evaGreen, width: 1.5),
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.of(ctx).pop(),
                        style: OutlinedButton.styleFrom(
                          side: const BorderSide(color: AppColors.line),
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: const StadiumBorder(),
                        ),
                        child: Text(
                          'Cancel',
                          style: AppText.poppins(size: 14, weight: FontWeight.w800, color: AppColors.ink2),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: ElevatedButton(
                        onPressed: saving
                            ? null
                            : () async {
                                var name = nameCtrl.text.trim();
                                var val = valCtrl.text.trim();
                                if (name.isEmpty) {
                                  _snack(context, 'Name cannot be empty', isError: true);
                                  return;
                                }

                                if (name.startsWith('\$')) name = name.substring(1);
                                if (val.startsWith('\$')) val = val.substring(1);

                                setSt(() => saving = true);
                                try {
                                  if (isEdit) {
                                    await AppScope.of(context).agents.updateUserAttribute({'key': name, 'value': val});
                                    _snack(context, 'Attribute updated successfully');
                                  } else {
                                    await AppScope.of(context).agents.createUserAttribute({'attrName': name, 'attrValue': val});
                                    _snack(context, 'Attribute created successfully');
                                  }
                                  Navigator.of(ctx).pop();
                                  _loadData();
                                } catch (e) {
                                  setSt(() => saving = false);
                                  _snack(context, 'Failed to save attribute: $e', isError: true);
                                }
                              },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.evaGreen,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: const StadiumBorder(),
                        ),
                        child: saving
                            ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                            : Text(
                                'OK',
                                style: AppText.poppins(size: 14, weight: FontWeight.w800, color: Colors.white),
                              ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _confirmDeleteAttribute(Map<String, dynamic> item) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          'Confirmation',
          style: AppText.display(size: 19, weight: FontWeight.w700, letterSpacing: -0.4, color: AppColors.danger),
        ),
        content: Text(
          'Are you sure you want to delete this attribute !!!',
          style: AppText.poppins(size: 13.5, weight: FontWeight.w600, color: AppColors.ink2),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(
              'Cancel',
              style: AppText.poppins(size: 14, weight: FontWeight.w800, color: AppColors.ink3),
            ),
          ),
          TextButton(
            onPressed: () async {
              Navigator.of(ctx).pop();
              setState(() => _loading = true);
              try {
                await AppScope.of(context).agents.deleteUserAttribute(item['key'] ?? '');
                _snack(context, 'User deleted successfully!');
                _loadData();
              } catch (e) {
                _snack(context, 'Failed to delete attribute: $e', isError: true);
                setState(() => _loading = false);
              }
            },
            child: Text(
              'OK',
              style: AppText.poppins(size: 14, weight: FontWeight.w800, color: AppColors.danger),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _query.isEmpty
        ? _attrs
        : _attrs
              .where(
                (a) =>
                    (a['key'] ?? '').toString().toLowerCase().contains(_query.toLowerCase()) ||
                    (a['val'] ?? '').toString().toLowerCase().contains(_query.toLowerCase()),
              )
              .toList();

    final totalPages = (filtered.length / _pageSize).ceil();
    final actualTotalPages = totalPages == 0 ? 1 : totalPages;
    if (_currentPage > actualTotalPages) {
      _currentPage = actualTotalPages;
    }

    final startIndex = (_currentPage - 1) * _pageSize;
    final endIndex = startIndex + _pageSize > filtered.length ? filtered.length : startIndex + _pageSize;
    final pageList = filtered.isEmpty ? <Map<String, dynamic>>[] : filtered.sublist(startIndex, endIndex);

    return SettingsSubScaffold(
      title: 'User Attributes',
      body: _loading && _attrs.isEmpty
          ? const SkeletonTable(rows: 10, columns: 4, padding: EdgeInsets.fromLTRB(16, 14, 16, 16))
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
                  child: Text(
                    'Manage User Attributes',
                    style: AppText.display(size: 16, weight: FontWeight.w700, letterSpacing: -0.3, color: AppColors.ink),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: ProtoSearchBox(
                          controller: _searchCtrl,
                          hint: 'Search by name or value',
                          onChanged: (v) => setState(() {
                            _query = v;
                            _currentPage = 1;
                          }),
                        ),
                      ),
                      const SizedBox(width: 8),
                      ProtoButton('Create', icon: Icons.add_rounded, small: true, onTap: () => _showCreateEditAttributeDialog(null)),
                    ],
                  ),
                ),
                Flexible(
                  child: Container(
                    margin: const EdgeInsets.symmetric(horizontal: 16),
                    decoration: _cardDeco(),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(6, 8, 6, 8),
                          child: Row(
                            children: [
                              SizedBox(width: 44, child: Text('S.No', style: _thStyle)),
                              Expanded(flex: 3, child: Text('Name', style: _thStyle)),
                              Expanded(flex: 3, child: Text('Value', style: _thStyle)),
                              SizedBox(width: 86, child: Text('Actions', style: _thStyle)),
                            ],
                          ),
                        ),
                        const Divider(height: 1, color: AppColors.line),
                        Flexible(
                          child: RefreshIndicator(
                            onRefresh: _loadData,
                            color: AppColors.evaGreen,
                            child: ListView.builder(
                              shrinkWrap: true,
                              padding: EdgeInsets.zero,
                              physics: const AlwaysScrollableScrollPhysics(),
                              itemCount: pageList.length,
                              itemBuilder: (context, index) {
                                final a = pageList[index];
                                final sNo = startIndex + index + 1;

                                return Container(
                                  padding: const EdgeInsets.fromLTRB(6, 10, 6, 10),
                                  decoration: const BoxDecoration(
                                    border: Border(bottom: BorderSide(color: AppColors.line2)),
                                  ),
                                  child: Row(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      SizedBox(
                                        width: 44,
                                        child: Text(
                                          '$sNo',
                                          style: AppText.sans(size: 12, weight: FontWeight.w500, color: AppColors.ink),
                                        ),
                                      ),
                                      Expanded(
                                        flex: 3,
                                        child: Text(
                                          _formatAttrText(a['key']),
                                          style: AppText.sans(size: 12, weight: FontWeight.w800, color: AppColors.ink),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      Expanded(
                                        flex: 3,
                                        child: Text(
                                          _formatAttrText(a['val']),
                                          style: AppText.mono(size: 11.5, color: AppColors.ink),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      SizedBox(
                                        width: 86,
                                        child: Row(
                                          children: [
                                            _attrBtn(Icons.edit_outlined, AppColors.ink3, () => _showCreateEditAttributeDialog(a)),
                                            const SizedBox(width: 2),
                                            _attrBtn(Icons.delete_outline_rounded, AppColors.danger, () => _confirmDeleteAttribute(a)),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              // At most five page numbers, round the current one, so
                              // the row fits the phone and every number can be tapped.
                              Expanded(
                                child: SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  child: Row(
                                    children: [
                                      _attrBtn(Icons.chevron_left_rounded, AppColors.ink3, _currentPage > 1 ? () => setState(() => _currentPage--) : null),
                                      const SizedBox(width: 4),
                                      for (final p in attributePageWindow(_currentPage, actualTotalPages)) ...[
                                        GestureDetector(
                                          onTap: () => setState(() => _currentPage = p),
                                          child: Container(
                                            constraints: const BoxConstraints(minWidth: 32),
                                            height: 32,
                                            alignment: Alignment.center,
                                            decoration: BoxDecoration(
                                              color: _currentPage == p ? AppColors.ink : Colors.white,
                                              borderRadius: BorderRadius.circular(10),
                                              border: Border.all(color: _currentPage == p ? AppColors.ink : AppColors.line),
                                            ),
                                            child: Text(
                                              '$p',
                                              style: AppText.sans(size: 12, weight: FontWeight.w800, color: _currentPage == p ? Colors.white : AppColors.ink),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 4),
                                      ],
                                      _attrBtn(
                                        Icons.chevron_right_rounded,
                                        AppColors.ink3,
                                        _currentPage < actualTotalPages ? () => setState(() => _currentPage++) : null,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              PopupMenuButton<int>(
                                tooltip: 'Rows per page',
                                initialValue: _pageSize,
                                color: Colors.white,
                                onSelected: (v) => setState(() {
                                  _pageSize = v;
                                  _currentPage = 1;
                                }),
                                itemBuilder: (_) => [
                                  for (final n in const [10, 20, 50, 100]) PopupMenuItem(value: n, child: Text('$n / page')),
                                ],
                                child: Container(
                                  height: 30,
                                  padding: const EdgeInsets.symmetric(horizontal: 12),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(color: AppColors.line),
                                  ),
                                  child: Row(
                                    children: [
                                      Text(
                                        '$_pageSize / page',
                                        style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: AppColors.ink2),
                                      ),
                                      const SizedBox(width: 6),
                                      const Icon(Icons.keyboard_arrow_down_rounded, color: AppColors.ink2, size: 14),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 20),
              ],
            ),
    );
  }

  TextStyle get _thStyle => AppText.sans(size: 11, weight: FontWeight.w800, color: AppColors.ink3);

  /// `.ibtn`: 36px round, transparent.
  Widget _attrBtn(IconData icon, Color color, VoidCallback? onTap) => SizedBox(
    width: 36,
    height: 36,
    child: IconButton(
      onPressed: onTap,
      padding: EdgeInsets.zero,
      splashRadius: 18,
      icon: Icon(icon, size: 18, color: onTap == null ? color.withValues(alpha: 0.35) : color),
    ),
  );
}

// ---------------------------------------------------------------------------
// Login Activity
// ---------------------------------------------------------------------------

class LoginActivityScreen extends StatefulWidget {
  const LoginActivityScreen({super.key});

  @override
  State<LoginActivityScreen> createState() => _LoginActivityScreenState();
}

class _LoginActivityScreenState extends State<LoginActivityScreen> {
  bool _loading = true;
  List<Map<String, dynamic>> _activity = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final list = await AppScope.of(context).auth.fetchLoginActivity();
      if (mounted) {
        setState(() {
          _activity = list.take(10).toList();
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _formatWebDate(dynamic raw) {
    if (raw == null || raw.toString().isEmpty) {
      return '';
    }
    final s = raw.toString();
    if (s.contains('/') && (s.contains('am') || s.contains('pm') || s.contains('AM') || s.contains('PM'))) {
      return s.toLowerCase();
    }
    final dt = DateTime.tryParse(s);
    if (dt != null) {
      final day = dt.day.toString().padLeft(2, '0');
      final month = dt.month.toString().padLeft(2, '0');
      final year = dt.year;
      final hour12 = (dt.hour % 12 == 0) ? 12 : (dt.hour % 12);
      final hourStr = hour12.toString().padLeft(2, '0');
      final minStr = dt.minute.toString().padLeft(2, '0');
      final secStr = dt.second.toString().padLeft(2, '0');
      final ampm = (dt.hour >= 12) ? 'pm' : 'am';
      return '$day/$month/$year, $hourStr:$minStr:$secStr $ampm';
    }
    return s;
  }

  /// The account's WhatsApp profile picture, as the web shows beside each
  /// login; the username's first letter when there is none.
  Widget _loginAvatar(BuildContext context) {
    final session = AppScope.sessionOf(context);
    final url = profilePhotoUrlOf(session.profile) ?? session.rememberedPhotoUrl;
    final name = (session.username ?? session.profile?['username'] ?? '').toString().trim();
    final fallback = Container(
      color: AppColors.evaGreen50,
      alignment: Alignment.center,
      child: Text(
        name.isEmpty ? '' : name[0].toUpperCase(),
        style: AppText.display(size: 17, weight: FontWeight.w700, color: AppColors.evaGreenDark),
      ),
    );
    return Container(
      width: 44,
      height: 44,
      clipBehavior: Clip.antiAlias,
      decoration: const BoxDecoration(shape: BoxShape.circle, color: Colors.white),
      child: url != null && url.isNotEmpty ? ProfilePhoto(url: url, width: 44, height: 44, fit: BoxFit.cover, fallback: fallback) : fallback,
    );
  }

  @override
  Widget build(BuildContext context) {
    return SettingsSubScaffold(
      title: 'Login Activity',
      body: _loading
          ? const SkeletonList(itemCount: 8, avatarSize: 36, lines: 3, trailing: false, padding: EdgeInsets.only(top: 16))
          : RefreshIndicator(
              onRefresh: _load,
              color: AppColors.evaGreen,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                children: [
                  if (_activity.isEmpty)
                    const ProtoEmptyState(icon: Icons.history_rounded, title: 'No login activity recorded')
                  else
                    for (int i = 0; i < _activity.length; i++)
                      Builder(
                        builder: (context) {
                          final item = _activity[i];
                          final rawDate = (item['date'] ?? item['createdAt'] ?? item['loginTime'] ?? item['timestamp'] ?? '').toString();
                          final ip = (item['ip'] ?? item['ipAddress'] ?? item['ip_address'] ?? 'Unknown IP').toString();
                          final device = (item['device'] ?? item['deviceInfo'] ?? item['userAgent'] ?? 'Desktop, Unknown, Unknown').toString();

                          return Container(
                            margin: const EdgeInsets.only(bottom: 10),
                            padding: const EdgeInsets.all(14),
                            decoration: _cardDeco(),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _loginAvatar(context),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        _formatWebDate(rawDate),
                                        style: AppText.sans(size: 14, weight: FontWeight.w800, color: AppColors.ink),
                                      ),
                                      const SizedBox(height: 3),
                                      Text('IP Address: $ip', style: ProtoText.t3()),
                                      const SizedBox(height: 3),
                                      Text('Device: $device', style: ProtoText.t3()),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                ],
              ),
            ),
    );
  }
}

// ---------------------------------------------------------------------------
// Appearance (dark mode + density)
// ---------------------------------------------------------------------------

class AppearanceScreen extends StatefulWidget {
  const AppearanceScreen({super.key});
  @override
  State<AppearanceScreen> createState() => _AppearanceScreenState();
}

class _AppearanceScreenState extends State<AppearanceScreen> {
  bool _compact = false;

  @override
  Widget build(BuildContext context) {
    return SettingsSubScaffold(
      title: 'Appearance',
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        children: [
          AppCard(
            child: ValueListenableBuilder<bool>(
              valueListenable: kDarkMode,
              builder: (_, dark, _) => Row(
                children: [
                  const TintIcon(icon: Icons.dark_mode_outlined),
                  const SizedBox(width: 13),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Dark mode',
                          style: AppText.poppins(size: 14.5, weight: FontWeight.w700, color: AppColors.ink),
                        ),
                        Text(
                          'Use a dark theme across the app',
                          style: AppText.poppins(size: 12, weight: FontWeight.w600, color: AppColors.ink3),
                        ),
                      ],
                    ),
                  ),
                  Switch.adaptive(value: dark, onChanged: (v) => kDarkMode.value = v, activeTrackColor: AppColors.evaGreen, activeThumbColor: Colors.white),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          AppCard(
            child: Row(
              children: [
                const TintIcon(icon: Icons.density_medium_rounded),
                const SizedBox(width: 13),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Compact density',
                        style: AppText.poppins(size: 14.5, weight: FontWeight.w700, color: AppColors.ink),
                      ),
                      Text(
                        'Tighter spacing in lists',
                        style: AppText.poppins(size: 12, weight: FontWeight.w600, color: AppColors.ink3),
                      ),
                    ],
                  ),
                ),
                Switch.adaptive(
                  value: _compact,
                  onChanged: (v) => setState(() => _compact = v),
                  activeTrackColor: AppColors.evaGreen,
                  activeThumbColor: Colors.white,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class PermItem {
  final String key;
  final String label;
  final IconData icon;
  final bool isGroup;
  final List<({String moduleKey, String moduleLabel, List<String> permissions})> subModules;

  const PermItem({required this.key, required this.label, required this.icon, required this.isGroup, required this.subModules});
}

final List<PermItem> permItems = [
  PermItem(
    key: 'dashboard',
    label: 'Dashboard',
    icon: Icons.grid_view_rounded,
    isGroup: false,
    subModules: [
      (moduleKey: 'dashboard', moduleLabel: 'Dashboard', permissions: ['Full Access']),
    ],
  ),
  PermItem(
    key: 'compose',
    label: 'Compose Message',
    icon: Icons.send_rounded,
    isGroup: false,
    subModules: [
      (moduleKey: 'compose', moduleLabel: 'Compose Message', permissions: ['Full Access', 'Only Schedule']),
    ],
  ),
  PermItem(
    key: 'chat',
    label: 'Chat',
    icon: Icons.chat_bubble_outline_rounded,
    isGroup: false,
    subModules: [
      (
        moduleKey: 'chat',
        moduleLabel: 'Chat',
        permissions: ['Live chat - Global Access', 'Live Chat - Self Assigned', 'History - Global Access', 'History - Self Assigned'],
      ),
    ],
  ),
  PermItem(
    key: 'contact-group',
    label: 'Contact',
    icon: Icons.people_alt_rounded,
    isGroup: true,
    subModules: [
      (moduleKey: 'contacts', moduleLabel: 'Contacts', permissions: ['Full access', 'View Only', 'Create and View']),
      (moduleKey: 'uiContacts', moduleLabel: 'UI Contacts', permissions: ['Full Access']),
      (moduleKey: 'optOut', moduleLabel: 'Opt-out', permissions: ['Full Access']),
    ],
  ),
  PermItem(
    key: 'template',
    label: 'Manage Template',
    icon: Icons.description_rounded,
    isGroup: false,
    subModules: [
      (moduleKey: 'template', moduleLabel: 'Manage Template', permissions: ['Full Access', 'Creation and View Access', 'View Only Access']),
    ],
  ),
  PermItem(
    key: 'report-group',
    label: 'Report',
    icon: Icons.bar_chart_rounded,
    isGroup: true,
    subModules: [
      (moduleKey: 'broadcastLogs', moduleLabel: 'Broadcast Logs', permissions: ['Full Access', 'View Only Access']),
      (moduleKey: 'apiLogs', moduleLabel: 'API Logs', permissions: ['Full Access', 'View Only Access']),
      (moduleKey: 'scheduleLogs', moduleLabel: 'Schedule Logs', permissions: ['Full Access', 'View Only Access']),
    ],
  ),
  PermItem(
    key: 'flow',
    label: 'Flow',
    icon: Icons.fork_right_rounded,
    isGroup: false,
    subModules: [
      (moduleKey: 'flow', moduleLabel: 'Flow', permissions: ['Full Access']),
    ],
  ),
  PermItem(
    key: 'chatbot',
    label: 'Chatbot Builder',
    icon: Icons.memory_rounded,
    isGroup: false,
    subModules: [
      (moduleKey: 'chatbot', moduleLabel: 'Chatbot Builder', permissions: ['Full Access', 'View Only Access']),
    ],
  ),
  PermItem(
    key: 'aiAgent',
    label: 'AI Agent',
    icon: Icons.flash_on_rounded,
    isGroup: false,
    subModules: [
      (moduleKey: 'aiAgent', moduleLabel: 'AI Agent', permissions: ['Full Access', 'View Only Access']),
    ],
  ),
  PermItem(
    key: 'catalog-group',
    label: 'Catalog',
    icon: Icons.menu_book_rounded,
    isGroup: true,
    subModules: [
      (moduleKey: 'catalogs', moduleLabel: 'Catalogs', permissions: ['Full Access']),
      (moduleKey: 'orders', moduleLabel: 'Orders', permissions: ['Full Access', 'View Only Access']),
      (moduleKey: 'coupons', moduleLabel: 'Coupons', permissions: ['Full Access', 'View Only Access', 'Create and View']),
    ],
  ),
  PermItem(
    key: 'payment-group',
    label: 'Payment',
    icon: Icons.credit_card_rounded,
    isGroup: true,
    subModules: [
      (moduleKey: 'transactions', moduleLabel: 'Transactions', permissions: ['Full Access']),
      (moduleKey: 'paymentConfiguration', moduleLabel: 'Configuration', permissions: ['Full Access', 'View Only Access']),
      (moduleKey: 'paymentNotification', moduleLabel: 'Payment Notification', permissions: ['Full Access']),
    ],
  ),
  PermItem(
    key: 'integration',
    label: 'Integration',
    icon: Icons.link_rounded,
    isGroup: false,
    subModules: [
      (moduleKey: 'integration', moduleLabel: 'Integration', permissions: ['Full Access']),
    ],
  ),
  PermItem(
    key: 'leads-group',
    label: 'Leads',
    icon: Icons.track_changes_rounded,
    isGroup: true,
    subModules: [
      (moduleKey: 'leadsDashboard', moduleLabel: 'Dashboard', permissions: ['Full Access', 'Self Assigned']),
      (moduleKey: 'leadsMain', moduleLabel: 'Leads', permissions: ['Full Access', 'Self Assigned', 'View Only Access']),
      (moduleKey: 'leadsConfigurations', moduleLabel: 'Configurations', permissions: ['Full Access', 'View Only Access']),
    ],
  ),
  PermItem(
    key: 'customer',
    label: 'Customer',
    icon: Icons.person_rounded,
    isGroup: false,
    subModules: [
      (moduleKey: 'customer', moduleLabel: 'Customer', permissions: ['Full Access', 'Self Assigned']),
    ],
  ),
  PermItem(
    key: 'appointments-group',
    label: 'Appointments',
    icon: Icons.calendar_today_rounded,
    isGroup: true,
    subModules: [
      (moduleKey: 'appointmentsDashboard', moduleLabel: 'Dashboard', permissions: ['Full Access', 'Self Assigned']),
      (moduleKey: 'bookings', moduleLabel: 'Bookings', permissions: ['Full Access', 'Self Assigned', 'View Only Access']),
      (moduleKey: 'appointmentsConfiguration', moduleLabel: 'Configuration', permissions: ['Full Access', 'View Only Access']),
      (moduleKey: 'appointmentsPayments', moduleLabel: 'Payments', permissions: ['Full Access']),
    ],
  ),
  PermItem(
    key: 'tickets-group',
    label: 'Tickets',
    icon: Icons.assignment_rounded,
    isGroup: true,
    subModules: [
      (moduleKey: 'ticketsDashboard', moduleLabel: 'Dashboard', permissions: ['Full Access', 'Self Assigned']),
      (moduleKey: 'ticketsMain', moduleLabel: 'Tickets', permissions: ['Full Access', 'Self Assigned', 'View Only Access']),
      (moduleKey: 'ticketSettings', moduleLabel: 'Ticket Settings', permissions: ['Full Access', 'View Only Access']),
    ],
  ),
  PermItem(
    key: 'billing',
    label: 'Billing',
    icon: Icons.attach_money_rounded,
    isGroup: false,
    subModules: [
      (moduleKey: 'billing', moduleLabel: 'Billing', permissions: ['Full Access']),
    ],
  ),
  PermItem(
    key: 'whatsappFlows',
    label: 'Whatsapp Flows',
    icon: Icons.alt_route_rounded,
    isGroup: false,
    subModules: [
      (moduleKey: 'whatsappFlows', moduleLabel: 'Whatsapp Flows', permissions: ['Full Access', 'Creation and View Access', 'View Only Access']),
    ],
  ),
  PermItem(
    key: 'settings-group',
    label: 'Settings',
    icon: Icons.settings_rounded,
    isGroup: true,
    subModules: [
      (moduleKey: 'agentSetting', moduleLabel: 'Agent Settings', permissions: ['Full Access', 'View Only Access']),
      (moduleKey: 'apiSettings', moduleLabel: 'API Settings', permissions: ['Full Access', 'View Only Access']),
      (moduleKey: 'qrCode', moduleLabel: 'QR Code', permissions: ['Full Access', 'View Only Access']),
      (moduleKey: 'userAttributes', moduleLabel: 'User Attributes', permissions: ['Full Access', 'View Only Access']),
    ],
  ),
];
