import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/app_scope.dart';
import '../api/session.dart';
import '../screens/dashboard_screen.dart' show kWalletBalance;
import '../theme/app_assets.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import '../widgets/common.dart' show GlassIconButton;
import '../widgets/eva_brand.dart';
import '../widgets/header_art.dart' show HeaderStripes;
import 'app_nav.dart';
import 'nav_access.dart';

final ValueNotifier<int> kUnreadChatsCount = ValueNotifier<int>(0);
final ValueNotifier<int> kTotalLeadsCount = ValueNotifier<int>(0);

Future<void> refreshUnreadChatsCount(BuildContext context) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final markedRead = (prefs.getStringList('marked_read_numbers') ?? []).toSet();
    final markedUnread = (prefs.getStringList('marked_unread_numbers') ?? []).toSet();
    final s = AppScope.of(context);
    final rooms = await s.chat.fetchRooms(filter: 'all', limit: 100);
    final count = rooms.where((r) {
      if (markedRead.contains(r.userNumber)) return false;
      if (markedUnread.contains(r.userNumber)) return true;
      return r.unread > 0 || r.lastMessageRead == false;
    }).length;
    kUnreadChatsCount.value = count;
  } catch (_) {}
}

/// Left navigation drawer (`#sidebar` / `.sidebar`). Ported 1:1 from the
/// LMS design (`app-shell.css`): a green-gradient brand header with the
/// logo chip + workspace name, a flat nav list (Leads is a plain item with
/// a count badge — not an expandable group), and a red logout foot.
class AppSidebar extends StatelessWidget {
  final AppRoute current;
  final void Function(AppRoute) onSelect;
  final VoidCallback onLogout;

  const AppSidebar({super.key, required this.current, required this.onSelect, required this.onLogout});

  // Nav order mirrors the design's `.side-nav` (matching web app).
  static const order = [
    AppRoute.dashboard,
    AppRoute.compose,
    AppRoute.chats,
    AppRoute.contacts,
    AppRoute.reports,
    AppRoute.whatsappFlows,
    AppRoute.catalog,
    AppRoute.payments,
    AppRoute.leads,
    AppRoute.appointments,
    AppRoute.ticketing,
    AppRoute.settings,
  ];

  // Getter for backward compatibility in case they are queried elsewhere
  int get _chatsBadge => kUnreadChatsCount.value;
  int get _leadsBadge => kTotalLeadsCount.value;

  /// Whether [route] shows in the drawer (and may be opened) for this user.
  static bool hasAccess(Session session, AppRoute route) {
    // 0. Plan subscription restrictions — matches app.askeva.net's sidebar
    // disable logic exactly: Standard blocks WhatsApp Flows, Payments and
    // Catalog; Enterprises blocks only Payments and Catalog.
    if (route == AppRoute.whatsappFlows && session.isWhatsappFlowsBlocked) {
      return false;
    }
    if (route == AppRoute.catalog && session.isCatalogBlocked) {
      return false;
    }
    if (route == AppRoute.payments && session.isPaymentsBlocked) {
      return false;
    }

    // Profile is always reachable. Dashboard is its own permission module on
    // the web ('dashboard' key), so for restricted users it is resolved below
    // against their grants like any other module.
    if (route == AppRoute.profile) {
      return true;
    }

    // The web builds its sidebar from GET /users/userrole; once that has
    // loaded it is the only source of truth. The heuristics below are just a
    // fallback for when it couldn't be fetched.
    final access = NavAccess.of(session);
    if (access.loaded) return access.showsRoute(route);

    final rawP = session.profile ?? {};
    final Map<String, dynamic> p = (rawP['user'] is Map)
        ? (rawP['user'] as Map).cast<String, dynamic>()
        : ((rawP['data'] is Map && (rawP['data'] as Map)['user'] is Map)
              ? ((rawP['data'] as Map)['user'] as Map).cast<String, dynamic>()
              : ((rawP['data'] is Map) ? (rawP['data'] as Map).cast<String, dynamic>() : rawP.cast<String, dynamic>()));

    final role = (session.role ?? p['role'] ?? p['role_name'] ?? p['userType'] ?? p['user_type'] ?? rawP['role'] ?? '').toString().trim().toLowerCase();

    // Admins / Main Users / Owners / SuperAdmins / Superagents always have full unrestricted access to all drawer menu options
    if (role == 'superadmin' || role == 'admin' || role == 'owner' || role == 'superagent' || role == 'administrator' || role == 'main_user') {
      return true;
    }

    // Settings is restricted for regular Agents / Subagents / Staff
    if (route == AppRoute.settings && (role == 'agent' || role == 'subagent' || role == 'staff' || role == 'agentrole')) {
      final permsObj = p['permissions'] ?? p['modulePermissions'] ?? p['rolePermissions'];
      if (permsObj == null) return false;
    }

    // 1. Inspect `type` / `types` / `agentTypes` / `moduleTypes` / `assignedModules` / `allowedModules` / `modules`
    dynamic typesRaw =
        p['type'] ??
        p['types'] ??
        p['agentTypes'] ??
        p['moduleTypes'] ??
        p['agentType'] ??
        p['assignedModules'] ??
        p['allowedModules'] ??
        p['modules'] ??
        rawP['type'] ??
        rawP['types'] ??
        rawP['agentTypes'] ??
        rawP['modules'];
    if (typesRaw == null && rawP['data'] is Map) {
      final d = rawP['data'] as Map;
      typesRaw =
          d['type'] ?? d['types'] ?? d['agentTypes'] ?? d['moduleTypes'] ?? d['agentType'] ?? d['assignedModules'] ?? d['allowedModules'] ?? d['modules'];
    }

    List<String> types = [];
    if (typesRaw is List) {
      types = typesRaw.map((e) => e.toString().toLowerCase().trim()).toList();
    } else if (typesRaw is String && typesRaw.trim().isNotEmpty) {
      types = typesRaw.split(',').map((e) => e.toLowerCase().trim()).toList();
    } else if (typesRaw is Map) {
      for (final entry in typesRaw.entries) {
        if (entry.value == true || entry.value == 1 || entry.value.toString().toLowerCase() == 'true') {
          types.add(entry.key.toString().toLowerCase().trim());
        }
      }
    }

    if (types.isNotEmpty) {
      // Each sidebar entry maps 1:1 to its own web permission module —
      // a 'chat' grant must not surface Compose or Contacts, matching the
      // web sidebar (my.askeva.io) for restricted agents.
      final hasDashboard = types.any((t) => t.contains('dashboard'));
      final hasChat = types.any((t) => t.contains('chat') || t.contains('inbox'));
      final hasCompose = types.any((t) => t.contains('compose'));
      final hasLeads = types.any((t) => t.contains('lead'));
      final hasAppointments = types.any((t) => t.contains('appointment') || t.contains('booking') || t.contains('calendar'));
      final hasTicketing = types.any((t) => t.contains('ticket'));
      final hasCatalog = types.any((t) => t.contains('catalog') || t.contains('order') || t.contains('commerce'));
      final hasFlows = types.any((t) => t.contains('flow'));
      final hasReports = types.any((t) => t.contains('report') || t.contains('log') || t.contains('analytics'));
      final hasPayments = types.any((t) => t.contains('payment') || t.contains('billing') || t.contains('fund'));
      final hasContacts = types.any((t) => t.contains('contact'));

      switch (route) {
        case AppRoute.dashboard:
          return hasDashboard;
        case AppRoute.chats:
          return hasChat;
        case AppRoute.compose:
          return hasCompose;
        case AppRoute.contacts:
          return hasContacts;
        case AppRoute.leads:
          return hasLeads;
        case AppRoute.appointments:
          return hasAppointments;
        case AppRoute.ticketing:
          return hasTicketing;
        case AppRoute.catalog:
          return hasCatalog;
        case AppRoute.payments:
          return hasPayments;
        case AppRoute.whatsappFlows:
          return hasFlows;
        case AppRoute.reports:
          return hasReports;
        case AppRoute.settings:
          return false;
        default:
          return true;
      }
    }

    // 2. Inspect permissions dictionary object
    dynamic permsObj = p['permissions'] ?? p['modulePermissions'] ?? p['rolePermissions'] ?? p['modules'] ?? p['access'] ?? rawP['permissions'];
    if (permsObj == null && rawP['data'] is Map) {
      final d = rawP['data'] as Map;
      permsObj = d['permissions'] ?? d['modulePermissions'] ?? d['rolePermissions'] ?? d['modules'];
    }

    Map<String, dynamic> perms = {};
    if (permsObj is Map) {
      perms = permsObj.cast<String, dynamic>();
    } else if (permsObj is List) {
      for (final item in permsObj) {
        if (item is String) perms[item.toLowerCase()] = true;
        if (item is Map && item['name'] != null) perms[item['name'].toString().toLowerCase()] = item['access'] ?? true;
      }
    }

    bool checkKey(List<String> keys) {
      for (final k in keys) {
        if (perms.containsKey(k)) {
          final val = perms[k];
          // Role permissions are { flag: bool } per module; all-false is no access.
          if (val is Map) {
            if (val.values.any((v) => v == true)) return true;
            continue;
          }
          if (val != null && val != false && val.toString() != '[]' && val.toString() != '{}' && val.toString() != 'false' && val.toString() != 'null') {
            return true;
          }
        }
      }
      return false;
    }

    if (perms.isNotEmpty) {
      switch (route) {
        case AppRoute.dashboard:
          return checkKey(['dashboard']);
        case AppRoute.whatsappFlows:
          return checkKey(['whatsappFlows', 'whatsapp_flows', 'flows', 'flow']);
        case AppRoute.compose:
          return checkKey(['compose']);
        case AppRoute.contacts:
          return checkKey(['contacts', 'uiContacts']);
        case AppRoute.chats:
          return checkKey(['chat', 'chats']);
        case AppRoute.catalog:
          return checkKey(['catalogs', 'orders', 'coupons', 'catalog']);
        case AppRoute.payments:
          return checkKey(['transactions', 'paymentConfiguration', 'paymentNotification', 'payments', 'payment']);
        case AppRoute.leads:
          return checkKey(['leadsMain', 'leadsDashboard', 'leadsConfigurations', 'leads', 'lead']);
        case AppRoute.appointments:
          return checkKey([
            'appointmentsDashboard',
            'bookings',
            'appointmentsConfiguration',
            'appointmentsPayments',
            'appointments',
            'appointment',
            'calendar',
          ]);
        case AppRoute.ticketing:
          return checkKey(['ticketsDashboard', 'ticketsMain', 'ticketSettings', 'tickets', 'ticketing', 'ticket']);
        case AppRoute.reports:
          return checkKey(['broadcastLogs', 'apiLogs', 'scheduleLogs', 'reports', 'report']);
        case AppRoute.settings:
          return checkKey(['agentSetting', 'apiSettings', 'qrCode', 'userAttributes', 'settings', 'agentRoles', 'roleAccess']);
        case AppRoute.profile:
          return true;
      }
    }

    // 3. Fallback for agent accounts whose profile carries no permission data:
    // mirror the web's default agent sidebar (Chat, Leads, Appointments,
    // Ticketing only — no Dashboard, Compose or Contacts).
    if (role == 'agent' || role == 'subagent' || role == 'staff' || role == 'agentrole') {
      switch (route) {
        case AppRoute.chats:
        case AppRoute.leads:
        case AppRoute.appointments:
        case AppRoute.ticketing:
          return true;
        default:
          return false;
      }
    }

    return true;
  }

  // The new UI groups the menu (`.dgroup`).
  static const _groups = <(String, List<AppRoute>)>[
    ('Workspace', [AppRoute.dashboard, AppRoute.compose, AppRoute.chats, AppRoute.contacts, AppRoute.reports]),
    ('Commerce', [AppRoute.whatsappFlows, AppRoute.catalog, AppRoute.payments]),
    ('CRM & Support', [AppRoute.leads, AppRoute.appointments, AppRoute.ticketing]),
    ('Admin', [AppRoute.settings]),
  ];

  // Modules marked NEW in the menu, as before.
  static const _newRoutes = {AppRoute.whatsappFlows, AppRoute.payments, AppRoute.leads, AppRoute.appointments, AppRoute.ticketing, AppRoute.settings};

  @override
  Widget build(BuildContext context) {
    refreshUnreadChatsCount(context);
    final mq = MediaQuery.of(context);
    final session = AppScope.sessionOf(context);
    final profile = session.profile;
    final userName = (profile?['name'] ?? profile?['username'] ?? session.username ?? 'User').toString();
    final firstLetter = userName.trim().isNotEmpty ? userName.trim()[0].toUpperCase() : 'U';
    final role = (session.role ?? '').toLowerCase();
    final roleLabel = role.contains('agent') ? 'Agent' : 'Admin';
    final company = (profile?['company'] ?? profile?['companyName'] ?? profile?['business_name'] ?? session.email ?? '').toString();

    // Plan pill: only what the profile already holds.
    final planObj = profile?['plan'];
    final planName = planObj is Map ? (planObj['name'] ?? '').toString().trim() : '';

    final visibleRoutes = order.where((route) => hasAccess(session, route)).toSet();
    final access = NavAccess.of(session);

    return Drawer(
      backgroundColor: AppColors.surface,
      width: mq.size.width * 0.86 < 318 ? mq.size.width * 0.86 : 318,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.horizontal(right: Radius.circular(32))),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Hero (.dhero, the lighter version): logo, close, the account row
          // and the wallet / plan pills.
          Container(
            clipBehavior: Clip.antiAlias,
            decoration: const BoxDecoration(gradient: AppColors.evaGradient),
            child: Stack(
              children: [
                const Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: RadialGradient(center: Alignment(1, -1), radius: 1.15, colors: [Color(0x80D6FF78), Color(0x00D6FF78)], stops: [0, 0.55]),
                    ),
                  ),
                ),
                // The same hairline stripes as the other green headers.
                const Positioned.fill(child: HeaderStripes()),
                Padding(
                  padding: EdgeInsets.fromLTRB(16, mq.padding.top + 6, 16, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // One row: logo │ account (→ Profile) │ close, so the
                      // header has no empty stretch beside the logo.
                      Row(
                        children: [
                          Image.asset(AppAssets.logoWhite, height: 36, fit: BoxFit.contain),
                          Container(width: 1, height: 30, margin: const EdgeInsets.symmetric(horizontal: 12), color: Colors.white.withValues(alpha: 0.35)),
                          Expanded(
                            child: Material(
                              color: Colors.transparent,
                              child: InkWell(
                                borderRadius: BorderRadius.circular(14),
                                onTap: () => onSelect(AppRoute.profile),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(vertical: 4),
                                  child: Row(
                                    children: [
                                      Stack(
                                        clipBehavior: Clip.none,
                                        children: [
                                          Container(
                                            width: 34,
                                            height: 34,
                                            alignment: Alignment.center,
                                            decoration: const BoxDecoration(
                                              color: Colors.white,
                                              shape: BoxShape.circle,
                                              boxShadow: [BoxShadow(color: Color(0x2E235A0C), blurRadius: 12, offset: Offset(0, 4))],
                                            ),
                                            child: Text(
                                              firstLetter,
                                              style: AppText.display(size: 15, weight: FontWeight.w700, color: AppColors.evaGreen),
                                            ),
                                          ),
                                          Positioned(
                                            right: -2,
                                            bottom: -2,
                                            child: Container(
                                              width: 12,
                                              height: 12,
                                              decoration: BoxDecoration(
                                                color: AppColors.evaLimeGlow,
                                                shape: BoxShape.circle,
                                                border: Border.all(color: Colors.white, width: 2.2),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(width: 9),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              userName,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: AppText.sans(
                                                size: 14,
                                                weight: FontWeight.w800,
                                                color: Colors.white,
                                              ).copyWith(shadows: GlassIconButton.onGreenShadow),
                                            ),
                                            Text(
                                              company.isEmpty ? roleLabel : '$roleLabel · $company',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: AppText.sans(
                                                size: 11,
                                                weight: FontWeight.w500,
                                                color: Colors.white.withValues(alpha: 0.86),
                                              ).copyWith(shadows: GlassIconButton.onGreenShadow),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                          // Plain close icon (`.dhero .xbtn`, no card), its
                          // edge lined up with the 16px margin.
                          Transform.translate(
                            offset: const Offset(7, 0),
                            child: Material(
                              color: Colors.transparent,
                              shape: const CircleBorder(),
                              child: InkWell(
                                customBorder: const CircleBorder(),
                                onTap: () => Navigator.of(context).maybePop(),
                                child: const SizedBox(
                                  width: 36,
                                  height: 36,
                                  child: Icon(Icons.close_rounded, size: 22, color: Colors.white, shadows: GlassIconButton.onGreenShadow),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      ValueListenableBuilder<double>(
                        valueListenable: kWalletBalance,
                        builder: (_, balance, _) {
                          final pills = <Widget>[
                            if (balance > 0) _heroPill(Icons.account_balance_wallet_outlined, '₹${_money(balance)}'),
                            if (planName.isNotEmpty)
                              // Only the plan's name (no days left).
                              _heroPill(Icons.layers_outlined, _titleCase(planName)),
                          ];
                          if (pills.isEmpty) return const SizedBox.shrink();
                          // The pills share the full width, so the header has
                          // no empty space on the right.
                          return Row(
                            children: [
                              for (var i = 0; i < pills.length; i++) ...[
                                if (i > 0) const SizedBox(width: 6),
                                Expanded(child: pills[i]),
                              ],
                            ],
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          // Nav items, grouped (.dgroup / .ditem).
          Expanded(
            // Every item is built (not lazily), so the current page's item
            // can scroll itself into view however far down it is.
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(12, 2, 12, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (group, routes) in _groups)
                    if (routes.any(visibleRoutes.contains)) ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 14, 12, 6),
                        child: Text(
                          group.toUpperCase(),
                          style: AppText.sans(size: 9.5, weight: FontWeight.w800, color: AppColors.ink3, letterSpacing: 1.5),
                        ),
                      ),
                      for (final route in routes.where(visibleRoutes.contains))
                        _item(
                          route,
                          badgeNotifier: switch (route) {
                            AppRoute.chats => kUnreadChatsCount,
                            _ => null,
                          },
                          onLocked: access.isCrmLocked(route)
                              ? () => AppNav.maybeOf(context)?.toast('${route.label} is not enabled for your workspace. Request access from your admin.')
                              : null,
                        ),
                    ],
                ],
              ),
            ),
          ),
          // Foot (.dfoot): the Eva card and Logout.
          Container(
            decoration: const BoxDecoration(
              border: Border(top: BorderSide(color: AppColors.line2)),
            ),
            padding: EdgeInsets.fromLTRB(16, 12, 16, 12 + mq.padding.bottom),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(colors: [Color(0xFFF3FBEA), Color(0xFFF7FBF5)]),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: const Color(0xFFE3F2D4)),
                  ),
                  child: Row(
                    children: [
                      const EvaMascot(size: 40),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            FutureBuilder<PackageInfo>(
                              future: PackageInfo.fromPlatform(),
                              builder: (_, snap) => Text(
                                snap.hasData ? 'AskEva v${snap.data!.version}' : 'AskEva',
                                style: AppText.sans(size: 12, weight: FontWeight.w800, color: AppColors.ink),
                              ),
                            ),
                            Text(
                              'Official WhatsApp Business Solution Provider',
                              style: AppText.sans(size: 11, weight: FontWeight.w500, color: AppColors.ink3),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                _logoutButton(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// `.dpill`: 26px translucent white pill with an icon.
  Widget _heroPill(IconData icon, String text) => Container(
    height: 28,
    alignment: Alignment.center,
    padding: const EdgeInsets.symmetric(horizontal: 10),
    decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.18), borderRadius: BorderRadius.circular(999)),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: Colors.white),
        const SizedBox(width: 5),
        Flexible(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppText.sans(size: 11.5, weight: FontWeight.w700, color: Colors.white).copyWith(shadows: GlassIconButton.onGreenShadow),
          ),
        ),
      ],
    ),
  );

  static String _titleCase(String s) => s.isEmpty ? s : s.split(' ').map((w) => w.isEmpty ? w : w[0].toUpperCase() + w.substring(1).toLowerCase()).join(' ');

  /// 3628.5 → "3,628.50" (Indian grouping, as the prototype shows money).
  static String _money(double v) {
    final fixed = v.toStringAsFixed(2);
    final parts = fixed.split('.');
    var whole = parts[0];
    final neg = whole.startsWith('-');
    if (neg) whole = whole.substring(1);
    String grouped;
    if (whole.length <= 3) {
      grouped = whole;
    } else {
      final last3 = whole.substring(whole.length - 3);
      var rest = whole.substring(0, whole.length - 3);
      final out = <String>[];
      while (rest.length > 2) {
        out.insert(0, rest.substring(rest.length - 2));
        rest = rest.substring(0, rest.length - 2);
      }
      if (rest.isNotEmpty) out.insert(0, rest);
      grouped = '${out.join(',')},$last3';
    }
    return '${neg ? '-' : ''}$grouped.${parts[1]}';
  }

  /// [onLocked] set → shown greyed out like the web, and tapping explains why.
  Widget _item(AppRoute route, {ValueNotifier<int>? badgeNotifier, VoidCallback? onLocked}) {
    final active = current == route;
    final fg = active ? Colors.white : AppColors.ink2;
    final tile = Opacity(
      opacity: onLocked != null ? 0.7 : 1,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 1),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: onLocked ?? () => onSelect(route),
            child: Ink(
              height: 48,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                gradient: active ? AppColors.buttonGradient : null,
                borderRadius: BorderRadius.circular(16),
                boxShadow: active ? const [BoxShadow(color: Color(0x4D56C221), blurRadius: 20, offset: Offset(0, 10))] : null,
              ),
              child: Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: active ? Colors.white.withValues(alpha: 0.18) : AppColors.surface2,
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: Icon(route.icon, size: 18, color: active ? Colors.white : AppColors.evaGreen),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      route.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.sans(size: 14, weight: FontWeight.w700, color: fg),
                    ),
                  ),
                  if (badgeNotifier != null)
                    ValueListenableBuilder<int>(
                      valueListenable: badgeNotifier,
                      builder: (_, count, __) => count <= 0 ? const SizedBox.shrink() : _badge(count, active),
                    ),
                  if (_newRoutes.contains(route)) ...[
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(colors: [Color(0xFFC8FF4A), Color(0xFFB4EE3A)]),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        'NEW',
                        style: AppText.sans(size: 9, weight: FontWeight.w800, color: const Color(0xFF0B3D18), letterSpacing: 0.8),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
    // The current page's item scrolls into view when the drawer opens.
    return active ? _ActiveNavReveal(child: tile) : tile;
  }

  Widget _badge(int count, bool onActive) {
    return Container(
      constraints: const BoxConstraints(minWidth: 24),
      height: 22,
      padding: const EdgeInsets.symmetric(horizontal: 7),
      alignment: Alignment.center,
      decoration: BoxDecoration(color: onActive ? AppColors.evaLimeGlow : AppColors.evaGreen, borderRadius: const BorderRadius.all(Radius.circular(999))),
      child: Text(
        count > 99 ? '99+' : '$count',
        style: AppText.sans(size: 10.5, weight: FontWeight.w800, color: onActive ? AppColors.ink : Colors.white),
      ),
    );
  }

  /// The new UI's danger button (`.btn.danger.block`).
  Widget _logoutButton() {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onLogout,
        child: Ink(
          height: 48,
          decoration: BoxDecoration(color: AppColors.dangerBg, borderRadius: BorderRadius.circular(999)),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.logout_rounded, color: AppColors.danger, size: 18),
              const SizedBox(width: 8),
              Text(
                'Logout',
                style: AppText.sans(size: 14, weight: FontWeight.w800, color: AppColors.danger),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Wraps the current page's menu item: when the drawer opens, scrolls it
/// into view if it is down the list, then nudges it sideways once so the eye
/// finds it.
class _ActiveNavReveal extends StatefulWidget {
  final Widget child;
  const _ActiveNavReveal({required this.child});

  @override
  State<_ActiveNavReveal> createState() => _ActiveNavRevealState();
}

class _ActiveNavRevealState extends State<_ActiveNavReveal> with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 650));
  late final Animation<double> _dx = TweenSequence<double>([
    TweenSequenceItem(tween: Tween<double>(begin: 0, end: 10).chain(CurveTween(curve: Curves.easeOut)), weight: 35),
    TweenSequenceItem(tween: Tween<double>(begin: 10, end: 0).chain(CurveTween(curve: Curves.elasticOut)), weight: 65),
  ]).animate(_ctrl);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final box = context.findRenderObject();
      final scrollable = Scrollable.maybeOf(context);
      if (box is RenderBox && scrollable != null) {
        final viewport = scrollable.context.findRenderObject();
        if (viewport is RenderBox) {
          final top = box.localToGlobal(Offset.zero, ancestor: viewport).dy;
          final hidden = top < 0 || top + box.size.height > viewport.size.height;
          if (hidden) {
            await Scrollable.ensureVisible(context, alignment: 0.5, duration: const Duration(milliseconds: 450), curve: Curves.easeOutCubic);
          }
        }
      }
      if (mounted) _ctrl.forward(from: 0);
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _dx,
    builder: (_, child) => Transform.translate(offset: Offset(_dx.value, 0), child: child),
    child: widget.child,
  );
}
