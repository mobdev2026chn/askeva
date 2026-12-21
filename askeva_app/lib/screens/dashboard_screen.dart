import 'dart:async';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/app_scope.dart';
import '../api/auth_repository.dart';
import 'notification_settings_screen.dart';
import 'profile_screen.dart';
import '../shell/app_nav.dart';
import '../shell/app_sidebar.dart';
import '../theme/app_assets.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import '../widgets/account_alerts.dart';
import '../widgets/common.dart';
import '../widgets/dashboard_sheets.dart';
import '../widgets/date_range_sheet.dart';
import '../widgets/profile_photo.dart';
import '../widgets/skeleton.dart';
import '../widgets/trend_chart.dart';

/// Live wallet balance, shared so the Add Fund flow can bump it on success.
final ValueNotifier<double> kWalletBalance = ValueNotifier<double>(0);

/// Messaging-tier daily message limit (mirrors the web `calculateTierLimit`).
/// Returns null for the unlimited tier_4.
int? tierMsgLimit(String tier) {
  switch (tier) {
    case 'tier_0':
      return 250;
    case 'tier_1':
      return 1000;
    case 'tier_2':
      return 10000;
    case 'tier_3':
      return 100000;
    case 'tier_4':
      return null;
  }
  return 100000;
}

/// The main "Dashboard" (`#app-home`): WABA account status, wallet balance,
/// message-limit gauge + plan, conversation totals, and broadcast / API
/// message summaries with trend charts. Mirrors the AskEva design 1:1.
class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  int _refreshId = 0;
  Timer? _notificationPollTimer;
  final Set<String> _seenNotificationIds = {};
  bool _isFirstPoll = true;
  UserPlan? _userPlan;

  @override
  void initState() {
    super.initState();
    _fetchInitialUnread();
    _startNotificationPolling();
  }

  void _startNotificationPolling() {
    _notificationPollTimer?.cancel();
    _notificationPollTimer = Timer.periodic(const Duration(seconds: 10), (_) => _pollNotifications());
  }

  Future<void> _pollNotifications() async {
    if (!mounted) return;
    try {
      final s = AppScope.of(context);
      final unreadList = await s.notifications.fetchNotifications(isRead: false, limit: 20);
      final count = await s.notifications.fetchUnreadCount();
      if (!mounted) return;

      kNotificationUnreadCount.value = count;

      if (_isFirstPoll) {
        _isFirstPoll = false;
        try {
          final prefs = await SharedPreferences.getInstance();
          final stored = prefs.getStringList('seen_notification_ids') ?? [];
          _seenNotificationIds.addAll(stored);
        } catch (_) {}

        for (final n in unreadList) {
          _seenNotificationIds.add(n.id);
        }
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setStringList('seen_notification_ids', _seenNotificationIds.toList());
        } catch (_) {}
        return;
      }

      bool newSeen = false;
      for (final n in unreadList) {
        if (!_seenNotificationIds.contains(n.id)) {
          _seenNotificationIds.add(n.id);
          newSeen = true;
          dispatchNotificationAlert(
            context,
            title: n.title.isNotEmpty ? n.title : 'New Notification',
            message: n.body,
          );
        }
      }

      if (newSeen) {
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setStringList('seen_notification_ids', _seenNotificationIds.toList());
        } catch (_) {}
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _notificationPollTimer?.cancel();
    super.dispose();
  }

  Future<void> _fetchInitialUnread() async {
    try {
      final s = AppScope.of(context);
      await Future.wait([
        s.notifications.fetchUnreadCount().then((count) => kNotificationUnreadCount.value = count).catchError((_, __) => 0),
        refreshUnreadChatsCount(context).catchError((_, __) {}),
        s.leads.fetchLeads(limit: 1).then((leadsPage) => kTotalLeadsCount.value = leadsPage.total).catchError((_, __) => 0),
      ]);
    } catch (_) {}
  }

  Future<void> _handleRefresh() async {
    // Like reloading the web dashboard: low-balance and plan-expiry popups.
    unawaited(showAccountAlerts(context));
    try {
      final s = AppScope.of(context);
      await Future.wait([
        s.auth.fetchProfile().catchError((_, __) => <String, dynamic>{}),
        _loadUserPlan(),
        _fetchInitialUnread(),
      ]);
    } catch (_) {}
    if (mounted) {
      setState(() {
        _refreshId++;
      });
    }
  }

  /// "Good morning, Arjun" above the title (`.heyebrow.soft`), from the
  /// signed-in user's name.
  static String _greeting(String name) {
    final h = DateTime.now().hour;
    final part = h < 12 ? 'Good morning' : (h < 17 ? 'Good afternoon' : 'Good evening');
    final first = name.trim().split(RegExp(r'\s+')).first;
    return first.isEmpty ? part : '$part, $first';
  }

  @override
  Widget build(BuildContext context) {
    final nav = AppNav.of(context);
    final session = AppScope.sessionOf(context);
    final name = session.username ?? 'there';
    final p = session.profile ?? const <String, dynamic>{};
    return GreenHeaderScaffold(
      title: 'Dashboard',
      eyebrow: _greeting(name),
      tuck: true,
      onMenu: nav.openDrawer,
      actions: [
        Stack(
          clipBehavior: Clip.none,
          children: [
            GlassIconButton(
              icon: Icons.notifications_none_rounded,
              tooltip: 'Notifications',
              onTap: () => showNotificationsPanel(context),
            ),
            ValueListenableBuilder<int>(
              valueListenable: kNotificationUnreadCount,
              builder: (context, count, _) {
                if (count == 0) return const SizedBox.shrink();
                // `.hbadge.red`: red pill, white figure, white ring.
                return Positioned(
                  right: 2,
                  top: 3,
                  child: IgnorePointer(
                    child: Container(
                      height: 20,
                      constraints: const BoxConstraints(minWidth: 20),
                      padding: const EdgeInsets.symmetric(horizontal: 5),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: const Color(0xFFEF4444),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: Colors.white, width: 2),
                      ),
                      child: Text('$count', style: _sans(10, w: 800, color: Colors.white, height: 1)),
                    ),
                  ),
                );
              },
            ),
          ],
        ),
        const SizedBox(width: 4),
        const DashboardProfileAvatar(),
      ],
      sheet: RefreshIndicator(
        color: AppColors.evaGreenDeep,
        onRefresh: _handleRefresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
          children: [
            _wabaCard(p),
            const SizedBox(height: 14),
            _balance(context, name, nav),
            const SizedBox(height: 14),
            _greenRow(context, nav, p),
            const SizedBox(height: 14),
            _TotalConversationCard(key: ValueKey('total_conv_$_refreshId')),
            const SizedBox(height: 14),
            _SummaryCard(
              key: ValueKey('broadcast_$_refreshId'),
              title: 'Overview Summary of Broadcast Message',
              isApi: false,
            ),
            const SizedBox(height: 14),
            _SummaryCard(
              key: ValueKey('api_$_refreshId'),
              title: 'Overview Summary of API Message',
              isApi: true,
            ),
          ],
        ),
      ),
    );
  }

  // ---------------- WABA account status ----------------
  Widget _wabaCard(Map<String, dynamic> p) {
    final waba = (p['business_whatsapp'] ?? p['businessWhatsapp'] ?? p['wabaNumber'] ?? p['phone'] ?? '').toString();
    final isLive = (p['connectionStatus'] ?? p['connection_status'] ?? 'active').toString().toLowerCase() == 'active';
    final quality = (p['qualityRating'] ?? 'GREEN').toString();
    final qualityLabel = quality.isEmpty ? 'Green' : '${quality[0].toUpperCase()}${quality.substring(1).toLowerCase()}';
    final isGreen = quality.toUpperCase() == 'GREEN';
    final tier = (p['tier'] ?? 'tier_3').toString();
    final limit = tierMsgLimit(tier);
    final tierText = limit == null ? 'Unlimited' : '$limit';
    // A page-coloured cell: white icon tile, small label, bold value.
    Widget item(IconData icon, String k, String v, {Color? dot}) {
      return Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(color: AppColors.surface2, borderRadius: BorderRadius.circular(14)),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
              child: Icon(icon, size: 17, color: AppColors.evaGreenDeep),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(k, maxLines: 1, overflow: TextOverflow.ellipsis, style: _sans(10.5, color: AppColors.ink3)),
                  const SizedBox(height: 1),
                  Row(
                    children: [
                      if (dot != null) ...[
                        _Dot(color: dot, live: true),
                        const SizedBox(width: 6),
                      ],
                      Flexible(
                        child: Text(v, maxLines: 1, overflow: TextOverflow.ellipsis, style: _sans(13, w: 700)),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFE9EFE6)),
        boxShadow: const [BoxShadow(color: Color(0x1A15231A), blurRadius: 32, offset: Offset(0, 12))],
      ),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(child: item(Icons.phone_outlined, 'WABA Number', waba)),
              const SizedBox(width: 10),
              Expanded(child: item(Icons.bolt_outlined, 'Status', isLive ? 'Live' : 'Offline')),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: item(Icons.outlined_flag_rounded, 'Quality Rating', qualityLabel,
                    dot: isGreen ? AppColors.evaGreen : AppColors.warning),
              ),
              const SizedBox(width: 10),
              Expanded(child: item(Icons.layers_outlined, 'Messaging Tier', tierText)),
            ],
          ),
        ],
      ),
    );
  }

  // ---------------- balance / greeting ----------------
  Widget _balance(BuildContext context, String name, AppNav nav) {
    // `.wallet`: white, radius 24, a soft drop shadow.
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(24),
        boxShadow: const [
          BoxShadow(color: Color(0x1F15231A), blurRadius: 32, offset: Offset(0, 12)),
          BoxShadow(color: Color(0x0F15231A), blurRadius: 2, offset: Offset(0, 1)),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: AppColors.evaGreen50, borderRadius: BorderRadius.circular(12)),
            child: const Icon(Icons.account_balance_wallet_outlined, size: 21, color: AppColors.evaGreen),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Hello, $name!', maxLines: 1, overflow: TextOverflow.ellipsis, style: _sans(13, w: 600)),
                const SizedBox(height: 2),
                _BalanceText(key: ValueKey('bal_$_refreshId')),
              ],
            ),
          ),
          const SizedBox(width: 12),
          // Add Fund shows on iOS too: see kInAppPayments.
          _GradientButton(
            label: 'Add Fund',
            icon: Icons.add_rounded,
            onTap: () => showAddFundSheet(
              context,
              onCredit: (amt) => kWalletBalance.value = kWalletBalance.value + amt,
              toast: nav.toast,
            ),
          ),
        ],
      ),
    );
  }

  Widget _greenRow(BuildContext context, AppNav nav, Map<String, dynamic> p) {
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: _MessageLimitCard(key: ValueKey('limit_$_refreshId'))),
          const SizedBox(width: 12),
          Expanded(child: _planCard(context, nav, p)),
        ],
      ),
    );
  }

  bool _initialDataLoaded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_initialDataLoaded) {
      _initialDataLoaded = true;
      _loadDashboardInitialData();
    }
  }

  Future<void> _loadDashboardInitialData() async {
    try {
      final s = AppScope.of(context);
      await Future.wait([
        s.auth.fetchProfile().catchError((_, __) => <String, dynamic>{}),
        _loadUserPlan(),
        _fetchInitialUnread(),
      ]);
      if (mounted) setState(() {});
    } catch (_) {}
  }

  Future<void> _loadUserPlan() async {
    try {
      final plan = await AppScope.of(context).auth.fetchUserPlan();
      if (mounted) {
        setState(() {
          _userPlan = plan;
        });
      }
    } catch (_) {}
  }

  Widget _planCard(BuildContext context, AppNav nav, Map<String, dynamic> p) {
    final sess = AppScope.of(context).session;
    final profilePlan = (p['plan'] is Map) ? (p['plan'] as Map).cast<String, dynamic>() : const <String, dynamic>{};
    final rawName = (_userPlan?.name ?? profilePlan['name'] ?? 'ecommerce').toString();
    final planName = rawName.toUpperCase();
    final rawValidity = (_userPlan?.validity ?? profilePlan['validity'] ?? '').toString();
    // An Ecommerce plan bought on a finite term (monthly/quarterly/half-
    // yearly) must still show its real expiry date, same as Enterprises —
    // only the actual "unlimited" validity value means no expiry date.
    final isUnlimited = rawValidity.toLowerCase() == 'unlimited' || rawName.toLowerCase().contains('unlimited') || sess.isEcommerceUnlimited;
    final isHighestUnlimited = isUnlimited;

    String formattedValidity = rawValidity;
    if (rawValidity.isNotEmpty && !rawValidity.contains('/')) {
      final dt = DateTime.tryParse(rawValidity);
      if (dt != null) {
        final dayStr = dt.day.toString().padLeft(2, '0');
        final monthStr = dt.month.toString().padLeft(2, '0');
        formattedValidity = '$dayStr/$monthStr/${dt.year}';
      }
    }
    final validText = isUnlimited
        ? 'Validity: Unlimited'
        : (formattedValidity.isNotEmpty ? 'Valid until: $formattedValidity' : 'Valid until: —');
    return _greenSurface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Current Plan', style: _sans(11.5, w: 600, color: Colors.white.withValues(alpha: 0.85), shadows: _onGreen)),
          const SizedBox(height: 8),
          Text(planName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.display(size: 19, weight: FontWeight.w700, color: Colors.white, letterSpacing: 0.3).copyWith(shadows: _onGreen)),
          const SizedBox(height: 8),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              validText,
              maxLines: 1,
              style: _sans(11, color: Colors.white.withValues(alpha: 0.9), shadows: _onGreen),
            ),
          ),
          const Spacer(),
          if (!isHighestUnlimited) ...[
            // shown on iOS too: see kInAppPayments
            const SizedBox(height: 8),
            Material(
              color: Colors.white,
              borderRadius: BorderRadius.circular(999),
              child: InkWell(
                borderRadius: BorderRadius.circular(999),
                onTap: () async {
                  kProfileInitialTab = ProfileTab.subscription;
                  nav.goTo(AppRoute.profile);
                  if (mounted) {
                    try {
                      await AppScope.of(context).auth.fetchProfile();
                      setState(() {});
                    } catch (_) {}
                  }
                },
                child: Container(
                  width: double.infinity,
                  height: 36,
                  alignment: Alignment.center,
                  child: Text('Renew Now', style: _sans(12.5, w: 700, color: AppColors.evaGreenDark)),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

}

/// Text in the app's text font at the prototype's CSS weight. (AppText.sans
/// draws every weight one step lighter, so 700 is asked for as w800.)
TextStyle _sans(double size, {int w = 400, Color color = AppColors.ink, double? height, double? letterSpacing, List<Shadow>? shadows}) =>
    AppText.sans(
      size: size,
      weight: w >= 700 ? FontWeight.w800 : (w == 600 ? FontWeight.w700 : (w == 500 ? FontWeight.w500 : FontWeight.w400)),
      color: color,
      height: height,
      letterSpacing: letterSpacing,
    ).copyWith(shadows: shadows);

/// The soft shadow under white text on green.
const List<Shadow> _onGreen = [Shadow(color: Color(0x47235A0C), blurRadius: 2, offset: Offset(0, 1))];

/// `.btn.primary.sm`: the gradient pill with a glow (Add Fund).
class _GradientButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  const _GradientButton({required this.label, this.icon, this.onTap});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 44,
      decoration: BoxDecoration(
        gradient: AppColors.buttonGradient,
        borderRadius: BorderRadius.circular(999),
        boxShadow: const [BoxShadow(color: Color(0x4D56C221), blurRadius: 18, offset: Offset(0, 8))],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 18, color: Colors.white, shadows: _onGreen),
                  const SizedBox(width: 6),
                ],
                Text(label, style: _sans(12.5, w: 700, color: Colors.white, shadows: _onGreen)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// `.xbtn`: a 40px white square with a hairline (the ⋮ period menus).
class _MoreBox extends StatelessWidget {
  const _MoreBox();
  @override
  Widget build(BuildContext context) {
    return Container(
      width: 40,
      height: 40,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.line),
      ),
      child: const Icon(Icons.more_vert_rounded, size: 19, color: AppColors.ink2),
    );
  }
}

/// A `.pmenu` row: the label, and a check on the chosen one.
PopupMenuItem<T> _menuItem<T>(T value, String label, bool checked) {
  return PopupMenuItem<T>(
    value: value,
    height: 44,
    padding: const EdgeInsets.symmetric(horizontal: 18),
    child: Row(
      children: [
        Expanded(child: Text(label, style: _sans(13.5, w: 600))),
        if (checked) const Icon(Icons.check_rounded, size: 17, color: AppColors.evaGreenDeep),
      ],
    ),
  );
}

/// A ⋮ period menu shaped like the prototype's `.pmenu`.
Widget _periodMenu<T>({required List<PopupMenuEntry<T>> Function(BuildContext) itemBuilder, required ValueChanged<T> onSelected}) {
  return PopupMenuButton<T>(
    tooltip: 'Choose period',
    position: PopupMenuPosition.under,
    offset: const Offset(0, 6),
    color: AppColors.surface,
    elevation: 10,
    shadowColor: const Color(0x5509180E),
    constraints: const BoxConstraints(minWidth: 200),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    onSelected: onSelected,
    itemBuilder: itemBuilder,
    child: const _MoreBox(),
  );
}

/// Green gradient surface shared by the Message Limit + Current Plan cards
/// (`.gcard`).
Widget _greenSurface({required Widget child, EdgeInsetsGeometry? padding}) {
  return Container(
    constraints: const BoxConstraints(minHeight: 170),
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      gradient: AppColors.evaGradient,
      borderRadius: BorderRadius.circular(22),
      boxShadow: const [BoxShadow(color: Color(0x4056C221), blurRadius: 24, offset: Offset(0, 10))],
    ),
    child: Stack(
      children: [
        // Lime glow in the top-right corner (--gradBar).
        const Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: Alignment(1, -1),
                radius: 1.1,
                colors: [Color(0x66D6FF78), Color(0x00D6FF78)],
                stops: [0, 0.55],
              ),
            ),
          ),
        ),
        Padding(padding: padding ?? const EdgeInsets.all(14), child: child),
      ],
    ),
  );
}

/// Message Limit card — mirrors the web dashboard with TEMPLATE and SERVICE
/// consumption gauges side by side.
class _MessageLimitCard extends StatefulWidget {
  const _MessageLimitCard({super.key});
  @override
  State<_MessageLimitCard> createState() => _MessageLimitCardState();
}

class _MessageLimitCardState extends State<_MessageLimitCard> with AutomaticKeepAliveClientMixin {
  int? _templateConsumed;
  int? _templateLimit;
  int? _serviceConsumed;
  int _serviceLimit = 1000;

  bool _loaded = false;

  @override
  bool get wantKeepAlive => true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_loaded) {
      _loaded = true;
      _load();
    }
  }

  Future<void> _load() async {
    try {
      final auth = AppScope.of(context).auth;
      final session = AppScope.sessionOf(context);

      final results = await Future.wait([
        auth.fetchTierLimitConsumption().catchError((e) {
          debugPrint('Error fetchTierLimitConsumption: $e');
          return 0;
        }),
        auth.fetchUserAttr().catchError((e) {
          debugPrint('Error fetchUserAttr: $e');
          return <String, dynamic>{};
        }),
        auth.fetchTotalConversation(filter: '0').catchError((e) {
          debugPrint('Error fetchTotalConversation: $e');
          return <String, dynamic>{};
        }),
      ]);

      final consumed = results[0] as int;
      final userAttr = results[1] as Map<String, dynamic>;
      final todayConvo = results[2] as Map<String, dynamic>;

      if (!mounted) return;

      // 1. Template Tier Limit (Tier 3 = 100000)
      final profileTier = session.profile?['tier']?.toString();
      final attrTier = userAttr['tier']?.toString();
      final activeTier = attrTier ?? profileTier ?? 'tier_3';
      final limit = tierMsgLimit(activeTier);

      // 2. Template Consumed
      int templateUsed = consumed;
      if (templateUsed <= 0) {
        final v = todayConvo['business'] ?? todayConvo['total'];
        final n = (v is num) ? v.toInt() : int.tryParse('$v');
        if (n != null && n > 0) templateUsed = n;
      }

      // 3. Service Consumed & Limit (Web defaults limit to 1000)
      final rawService = userAttr['ServiceCount'] ??
          userAttr['serviceCount'] ??
          userAttr['service_count'] ??
          session.profile?['ServiceCount'] ??
          session.profile?['serviceCount'];
      final serviceUsed = (rawService is num) ? rawService.toInt() : int.tryParse('$rawService') ?? 0;

      final rawServiceLimit = userAttr['ServiceLimit'] ?? userAttr['serviceLimit'];
      final sLimit = (rawServiceLimit is num) ? rawServiceLimit.toInt() : int.tryParse('$rawServiceLimit') ?? 1000;

      setState(() {
        _templateConsumed = templateUsed;
        _templateLimit = limit;
        _serviceConsumed = serviceUsed;
        _serviceLimit = sLimit;
      });
    } catch (e) {
      debugPrint('Error in _MessageLimitCardState._load: $e');
    }
  }

  /// Mirrors web calculatePercentage: 1-decimal rounding, a non-zero value that
  /// rounds to 0 shows as 0.1, capped at 100.
  double _percent(int current, int total) {
    if (current <= 0 || total <= 0) return 0;
    final pct = (current / total) * 100;
    final rounded = (pct * 10).round() / 10;
    if (rounded == 0 && pct > 0) return 0.1;
    return rounded > 100 ? 100 : rounded;
  }

  String _formatPct(double pct) {
    if (pct == 0) return '0%';
    if (pct == 0.1) return '0.1%';
    return '${pct.toStringAsFixed(pct.truncateToDouble() == pct ? 0 : 1)}%';
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final tUsed = _templateConsumed ?? 0;
    final tLimit = _templateLimit;
    final tLimitStr = tLimit == null ? 'Unlimited' : '$tLimit';
    final tPct = tLimit == null ? 0.0 : _percent(tUsed, tLimit);
    final tPctStr = _formatPct(tPct);

    final sUsed = _serviceConsumed ?? 0;
    final sLimit = _serviceLimit;
    final sPct = _percent(sUsed, sLimit);
    final sPctStr = _formatPct(sPct);

    // One gauge column: ring with the percentage, label, used / limit.
    Widget gauge(String label, double pct, String pctStr, String usage) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircleGauge(percent: pct, label: pctStr, size: 58, strokeWidth: 6),
          const SizedBox(height: 4),
          Text(label, style: _sans(9.5, w: 800, color: Colors.white, letterSpacing: 0.4, shadows: _onGreen)),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(usage, style: _sans(9.5, color: Colors.white.withValues(alpha: 0.85), shadows: _onGreen)),
          ),
        ],
      );
    }

    return _greenSurface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text('Message Limit', style: _sans(13, w: 700, color: Colors.white, shadows: _onGreen))),
              const Icon(Icons.chat_bubble_outline_rounded, size: 16, color: Colors.white, shadows: _onGreen),
            ],
          ),
          const SizedBox(height: 8),
          Expanded(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Flexible(child: gauge('TEMPLATE', tPct, tPctStr, '$tUsed / $tLimitStr')),
                const SizedBox(width: 4),
                Flexible(child: gauge('SERVICE', sPct, sPctStr, '$sUsed / $sLimit')),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// White card with a header row (title + optional [action]) — `.card` with
/// the title in the heading font.
Widget _dashCard({required String title, required Widget child, Widget? action, Widget? badge}) {
  return Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: const Color(0xFFE9EFE6)),
      boxShadow: const [BoxShadow(color: Color(0x0A15231A), blurRadius: 2, offset: Offset(0, 1))],
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Text(title, style: AppText.display(size: 16, weight: FontWeight.w600, color: AppColors.ink, height: 1.25)),
            ),
            if (badge != null) ...[const SizedBox(width: 8), badge],
            const SizedBox(width: 8),
            action ?? const _MoreBox(),
          ],
        ),
        const SizedBox(height: 12),
        child,
      ],
    ),
  );
}

/// Broadcast / API summary card, wired to the live chart endpoints
/// (GET /v1/combinedBroadcastScheduleChart | /apiBroadcastChart?startDate=&endDate=).
/// The 3-dot menu (Today / Last 7 days / Last 28 days) and the date-range
/// picker change the queried window and refetch; the stat pills show the
/// summed Sent/Delivered/Read, the chart and axis the per-day series.
class _SummaryCard extends StatefulWidget {
  final String title;
  final bool isApi; // false = broadcast, true = API message
  const _SummaryCard({super.key, required this.title, required this.isApi});

  @override
  State<_SummaryCard> createState() => _SummaryCardState();
}

class _SummaryCardState extends State<_SummaryCard> with AutomaticKeepAliveClientMixin {
  static const _periods = ['Today', 'Last 7 days', 'Last 28 days'];

  String _period = 'Last 7 days';
  DateTimeRange? _range;
  MessageChart? _data;
  bool _loading = false;
  String? _error;
  bool _loaded = false;

  @override
  bool get wantKeepAlive => true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_loaded) {
      _loaded = true;
      _load();
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final auth = AppScope.of(context).auth;
      final now = DateTime.now();
      final fmt = (DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

      late String startStr;
      late String endStr;

      if (_range != null) {
        startStr = fmt(_range!.start);
        endStr = fmt(_range!.end);
      } else if (_period == 'Today') {
        startStr = fmt(now);
        endStr = fmt(now);
      } else if (_period == 'Last 28 days') {
        startStr = fmt(now.subtract(const Duration(days: 28)));
        endStr = fmt(now);
      } else {
        // Default: Last 7 days, matching web moment().subtract(7, "days")
        startStr = fmt(now.subtract(const Duration(days: 7)));
        endStr = fmt(now);
      }

      final data = widget.isApi
          ? await auth.fetchApiBroadcastChart(startDate: startStr, endDate: endStr)
          : await auth.fetchBroadcastChart(startDate: startStr, endDate: endStr);

      if (mounted) {
        setState(() {
          _data = data;
          _loading = false;
          _error = null;
        });
      }
    } catch (e) {
      final errStr = e.toString().toLowerCase();
      if (errStr.contains('expired') || errStr.contains('401') || errStr.contains('unauthorized')) {
        if (mounted) {
          try {
            AppScope.of(context).client.handleSessionExpired();
          } catch (_) {}
        }
      }
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.toString();
        });
      }
    }
  }

  String _reportLabel() {
    if (_range != null) {
      final s = _range!.start, e = _range!.end;
      const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
      final txt = '${s.day} ${m[s.month - 1]}${e != s ? ' – ${e.day} ${m[e.month - 1]}' : ''}';
      return '$txt Report';
    }
    if (_period == 'Today') return 'Today Report';
    if (_period == 'Last 28 days') return 'Last 28 days Report';
    return 'Last 7 days Report';
  }

  String _fmt(num n) {
    final s = (n.round()).toString();
    final b = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
      b.write(s[i]);
    }
    return b.toString();
  }

  Future<void> _pickRange() async {
    final now = DateTime.now();
    final r = await showAppDateRangePicker(
      context,
      initialRange: _range,
      firstDate: DateTime(now.year - 2),
      lastDate: now,
      // Clear goes back to the Last 7 days report.
      onClear: () {
        if (!mounted) return;
        setState(() {
          _range = null;
          _period = 'Last 7 days';
        });
        _load();
      },
    );
    if (r != null) {
      setState(() {
        _range = r;
      });
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final d = _data;
    final hasRange = _range != null;
    return _dashCard(
      title: widget.title,
      action: _periodMenu<String>(
        onSelected: (p) {
          setState(() {
            _period = p;
            _range = null;
          });
          _load();
        },
        itemBuilder: (_) => [
          for (final p in _periods) _menuItem(p, p, p == _period && _range == null),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: _pill(Icons.check_rounded, _fmt(d?.sent ?? 0), 'Sent')),
              const SizedBox(width: 8),
              Expanded(child: _pill(Icons.done_all_rounded, _fmt(d?.delivered ?? 0), 'Delivered')),
              const SizedBox(width: 8),
              Expanded(child: _pill(Icons.visibility_outlined, _fmt(d?.read ?? 0), 'Read')),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(child: Text(_reportLabel(), style: _sans(13, w: 700))),
              // The picked range shows in the label; a ⋮ period clears it.
              // `.calbtn`: tinted square, gradient when a range is set.
              Tooltip(
                message: 'Choose dates',
                child: GestureDetector(
                  onTap: _pickRange,
                  child: Container(
                    width: 38,
                    height: 38,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: hasRange ? null : AppColors.evaGreen50,
                      gradient: hasRange ? AppColors.buttonGradient : null,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(Icons.calendar_today_outlined, size: 17, color: hasRange ? Colors.white : AppColors.evaGreenDeep),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              _legend(kTrendSentColor, 'Sent'),
              const SizedBox(width: 14),
              _legend(kTrendDeliveredColor, 'Delivered'),
              const SizedBox(width: 14),
              _legend(kTrendReadColor, 'Read'),
            ],
          ),
          const SizedBox(height: 12),
          if (_loading && _data == null)
            const SizedBox(height: 190, child: SkeletonView(children: [SkeletonBox(height: 190, radius: 12)]))
          else if (_data == null && _error != null)
            SizedBox(
              height: 190,
              child: Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text('Failed to load chart data', style: _sans(12.5, color: AppColors.ink3)),
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: _load,
                      child: Text('Retry', style: _sans(12.5, w: 700, color: AppColors.evaGreenDark)),
                    ),
                  ],
                ),
              ),
            )
          else
            TrendChart(
              sentValues: d?.sentDaily ?? const <int>[],
              deliveredValues: d?.deliveredDaily ?? const <int>[],
              readValues: d?.readDaily ?? const <int>[],
              dates: d?.labels ?? const <String>[],
              labels: d?.labels,
            ),
        ],
      ),
    );
  }

  /// `.statpill`: page-coloured tile — round tinted icon, number, label.
  Widget _pill(IconData icon, String n, String k) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: AppColors.surface2, borderRadius: BorderRadius.circular(16)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 30,
            height: 30,
            alignment: Alignment.center,
            decoration: const BoxDecoration(color: AppColors.evaGreen50, shape: BoxShape.circle),
            child: Icon(icon, size: 15, color: AppColors.evaGreenDeep),
          ),
          const SizedBox(height: 4),
          Text(n, maxLines: 1, overflow: TextOverflow.ellipsis, style: _num(17)),
          const SizedBox(height: 4),
          Text(k, maxLines: 1, overflow: TextOverflow.ellipsis, style: _sans(11, color: AppColors.ink3)),
        ],
      ),
    );
  }

  Widget _legend(Color color, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(width: 10, height: 10, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3))),
        const SizedBox(width: 6),
        Text(label, style: _sans(11, w: 600, color: AppColors.ink2)),
      ],
    );
  }
}

/// `.num`: the heading font, bold and tight.
TextStyle _num(double size, {Color color = AppColors.ink}) =>
    AppText.display(size: size, weight: FontWeight.w700, color: color, letterSpacing: -0.4, height: 1.15);

/// Total Conversation — loads from GET /v1/users/totalConversations/3 (All),
/// falling back to the design's placeholder figures.
class _TotalConversationCard extends StatefulWidget {
  const _TotalConversationCard({super.key});
  @override
  State<_TotalConversationCard> createState() => _TotalConversationCardState();
}

class _TotalConversationCardState extends State<_TotalConversationCard> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  // (label, filter key) — mirrors the web TotalStatus dropdown.
  static const _periods = [
    ('Today', '0'),
    ('Last 7 Days', '1'),
    ('Last 28 Days', '2'),
    ('All', '3'),
  ];

  String _filter = '3'; // All

  // (value, label, emphasised)
  List<(String, String, bool)> _stats = const [
    ('5,644', 'Marketing', false),
    ('278', 'Authentication', false),
    ('5,638', 'Utility', false),
    ('939', 'User initiated', false),
    ('11,560', 'Business initiated', false),
    ('12,499', 'Total', true),
  ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  static String _fmt(num n) {
    final s = n.round().toString();
    final b = StringBuffer();
    for (int i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
      b.write(s[i]);
    }
    return b.toString();
  }

  num _pick(Map<String, dynamic> m, List<String> keys) {
    for (final k in keys) {
      final v = m[k] ?? (m['data'] is Map ? m['data'][k] : null);
      if (v is num) return v;
      final p = num.tryParse('$v');
      if (p != null) return p;
    }
    return 0;
  }

  Future<void> _load() async {
    try {
      final m = await AppScope.of(context).auth.fetchTotalConversation(filter: _filter);
      if (!mounted || m.isEmpty) return;
      final marketing = _pick(m, ['marketing', 'marketingCount']);
      final auth = _pick(m, ['authentication', 'auth', 'authenticationCount']);
      final utility = _pick(m, ['utility', 'utilityCount']);
      final userInit = _pick(m, ['user', 'userInitiated', 'user_initiated', 'userInitiatedCount']);
      final bizInit = _pick(m, ['business', 'businessInitiated', 'business_initiated', 'businessInitiatedCount']);
      final total = _pick(m, ['total', 'totalConversation', 'totalCount']);
      final totalVal = total > 0 ? total : (marketing + auth + utility);
      setState(() {
        _stats = [
          (_fmt(marketing), 'Marketing', false),
          (_fmt(auth), 'Authentication', false),
          (_fmt(utility), 'Utility', false),
          (_fmt(userInit), 'User initiated', false),
          (_fmt(bizInit), 'Business initiated', false),
          (_fmt(totalVal), 'Total', true),
        ];
      });
    } catch (_) {/* keep fallback */}
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    // The chosen period, shown as a pill beside the title.
    final periodLabel = _periods.firstWhere((p) => p.$2 == _filter, orElse: () => _periods.last).$1;
    return _dashCard(
      title: 'Total Conversation',
      badge: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(color: AppColors.surface2, borderRadius: BorderRadius.circular(999)),
        child: Text(periodLabel, style: _sans(10.5, w: 800, color: AppColors.ink2)),
      ),
      action: _periodMenu<String>(
        onSelected: (f) {
          if (f == _filter) return;
          setState(() => _filter = f);
          _load();
        },
        itemBuilder: (_) => [
          for (final p in _periods) _menuItem(p.$2, p.$1, p.$2 == _filter),
        ],
      ),
      child: Column(
        children: [
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: _statItem(_stats[0])),
                const SizedBox(width: 8),
                Expanded(child: _statItem(_stats[1])),
                const SizedBox(width: 8),
                Expanded(child: _statItem(_stats[2])),
              ],
            ),
          ),
          const SizedBox(height: 8),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: _statItem(_stats[3])),
                const SizedBox(width: 8),
                Expanded(child: _statItem(_stats[4])),
                const SizedBox(width: 8),
                Expanded(child: _statItem(_stats[5])),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// `.cstat`: page-coloured tile, number over label; the Total is tinted.
  Widget _statItem((String, String, bool) s) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: s.$3 ? AppColors.evaGreen50 : AppColors.surface2,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(s.$1, maxLines: 1, style: _num(18, color: s.$3 ? AppColors.evaGreenDark : AppColors.ink)),
          ),
          const SizedBox(height: 2),
          Text(s.$2, style: _sans(10.5, color: AppColors.ink3, height: 1.25)),
        ],
      ),
    );
  }
}

/// Wallet balance — loads from GET /v1/users/getUserBalance, falling back to
/// the design's placeholder until the live value arrives.
class _BalanceText extends StatefulWidget {
  const _BalanceText({super.key});
  @override
  State<_BalanceText> createState() => _BalanceTextState();
}

class _BalanceTextState extends State<_BalanceText> {
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final bal = await AppScope.of(context).auth.fetchBalance();
      if (mounted && bal != null) kWalletBalance.value = bal;
    } catch (_) {/* keep current value */}
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<double>(
      valueListenable: kWalletBalance,
      builder: (_, bal, _) => Text('INR ${_inrAmount(bal)}', style: _num(26)),
    );
  }

  /// 2421.36 → "2,421.36" (Indian digit grouping, two decimals).
  static String _inrAmount(double v) {
    final fixed = v.abs().toStringAsFixed(2);
    final whole = fixed.substring(0, fixed.length - 3);
    final b = StringBuffer();
    for (var i = 0; i < whole.length; i++) {
      final left = whole.length - i;
      if (i > 0 && (left == 3 || (left > 3 && (left - 3) % 2 == 0))) b.write(',');
      b.write(whole[i]);
    }
    return '${v < 0 ? '-' : ''}$b${fixed.substring(fixed.length - 3)}';
  }
}

class _Dot extends StatefulWidget {
  final Color color;
  final bool live;
  const _Dot({required this.color, this.live = false});

  @override
  State<_Dot> createState() => _DotState();
}

class _DotState extends State<_Dot> with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _anim;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    _anim = Tween<double>(begin: 0.2, end: 1.0).animate(
      CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut),
    );
    if (widget.live) _ctrl.repeat(reverse: true);
  }

  @override
  void didUpdateWidget(_Dot old) {
    super.didUpdateWidget(old);
    if (widget.live && !old.live) {
      _ctrl.repeat(reverse: true);
    } else if (!widget.live && old.live) {
      _ctrl.stop();
      _ctrl.value = 1.0;
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.live) {
      return Container(
        width: 8,
        height: 8,
        decoration: BoxDecoration(color: widget.color, shape: BoxShape.circle),
      );
    }
    // `.qdot`: a 9px dot with a soft pulsing ring.
    return AnimatedBuilder(
      animation: _anim,
      builder: (_, __) => Container(
        width: 9,
        height: 9,
        decoration: BoxDecoration(
          color: widget.color,
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(
              color: widget.color.withValues(alpha: (1 - _anim.value) * 0.45),
              spreadRadius: 4 * _anim.value,
            ),
          ],
        ),
      ),
    );
  }
}

/// Circular profile avatar button displayed exclusively on the Dashboard header.
/// Fits the user's profile image edge-to-edge (BoxFit.cover) with no empty space.
class DashboardProfileAvatar extends StatelessWidget {
  const DashboardProfileAvatar({super.key});

  @override
  Widget build(BuildContext context) {
    final session = AppScope.sessionOf(context);
    final profile = session.profile;
    // Until the profile loads after login, this user's photo from last time.
    final imgUrlRaw = (profile?['profile_picture_url'] ?? profile?['whatsAppDisplayImage'] ?? session.rememberedPhotoUrl)?.toString().trim();
    final bool isLogoUrl = imgUrlRaw != null &&
        (imgUrlRaw.toLowerCase().contains('askeva') ||
            imgUrlRaw.toLowerCase().contains('logo') ||
            imgUrlRaw.toLowerCase().contains('brand'));
    final imgUrl = (imgUrlRaw != null && imgUrlRaw.isNotEmpty && imgUrlRaw.startsWith('http')) ? imgUrlRaw : null;

    // No photo: the user's initial in green on a white circle, as in the
    // new UI's header.
    final who = (session.username ?? profile?['name'] ?? profile?['username'] ?? '').toString().trim();
    final initial = who.isEmpty ? '' : who[0].toUpperCase();
    final Widget fallback = initial.isEmpty
        ? Transform.scale(
            scale: 0.9,
            child: Image.asset(AppAssets.logoWhite, fit: BoxFit.cover, color: AppColors.evaGreen),
          )
        : Center(
            child: Text(initial, style: AppText.display(size: 15, weight: FontWeight.w700, color: AppColors.evaGreen)),
          );

    return Tooltip(
      message: 'Profile',
      child: GestureDetector(
        onTap: () => AppNav.of(context).goTo(AppRoute.profile),
        child: Container(
          width: 44,
          height: 44,
          decoration: const BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.white,
            boxShadow: [BoxShadow(color: Color(0x2E235A0C), blurRadius: 12, offset: Offset(0, 4))],
          ),
          clipBehavior: Clip.antiAlias,
          child: (imgUrl != null && !isLogoUrl)
              ? Transform.scale(
                  scale: 1.25,
                  child: ProfilePhoto(
                    url: imgUrl,
                    width: 44,
                    height: 44,
                    fit: BoxFit.cover,
                    alignment: Alignment.center,
                    fallback: fallback,
                  ),
                )
              : fallback,
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// CircleGauge – 360-degree circular progress gauge for Message Limit (Template/Service)
// ─────────────────────────────────────────────────────────────────────────────

class CircleGauge extends StatelessWidget {
  final double percent; // 0.0 – 100.0
  final String label;
  final double size;
  final double strokeWidth;

  const CircleGauge({
    super.key,
    required this.percent,
    required this.label,
    this.size = 46,
    this.strokeWidth = 4.5,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          CustomPaint(
            size: Size(size, size),
            painter: _CircleGaugePainter(
              percent: (percent / 100).clamp(0.0, 1.0),
              strokeWidth: strokeWidth,
            ),
          ),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Text(label, style: _sans(10, w: 700, color: Colors.white, shadows: _onGreen)),
            ),
          ),
        ],
      ),
    );
  }
}

class _CircleGaugePainter extends CustomPainter {
  final double percent;
  final double strokeWidth;
  const _CircleGaugePainter({required this.percent, required this.strokeWidth});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (size.width - strokeWidth) / 2;

    // Track (`gauge()`: translucent white ring, lime progress).
    final trackPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.22)
      ..strokeWidth = strokeWidth
      ..style = PaintingStyle.stroke;
    canvas.drawCircle(center, radius, trackPaint);

    // Progress arc from 12 o'clock (-pi / 2)
    if (percent >= 1.0) {
      final progressPaint = Paint()
        ..color = AppColors.evaLimeGlow
        ..strokeWidth = strokeWidth
        ..style = PaintingStyle.stroke;
      canvas.drawCircle(center, radius, progressPaint);
    } else if (percent > 0) {
      final progressPaint = Paint()
        ..color = AppColors.evaLimeGlow
        ..strokeWidth = strokeWidth
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round;
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        -3.141592653589793 / 2,
        2 * 3.141592653589793 * percent,
        false,
        progressPaint,
      );
    }
  }

  @override
  bool shouldRepaint(_CircleGaugePainter o) => o.percent != percent || o.strokeWidth != strokeWidth;
}

// ─────────────────────────────────────────────────────────────────────────────
// SemiGauge – semi-circle progress arc for the Message Limit card
// ─────────────────────────────────────────────────────────────────────────────

class SemiGauge extends StatelessWidget {
  final double percent; // 0.0 – 1.0
  final String centerLabel;

  const SemiGauge({super.key, required this.percent, required this.centerLabel});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 120,
      height: 72,
      child: CustomPaint(
        painter: _SemiGaugePainter(percent.clamp(0.0, 1.0)),
        child: Align(
          alignment: const Alignment(0, 1.2),
          child: Text(
            centerLabel,
            style: AppText.poppins(size: 14, weight: FontWeight.w700, color: Colors.white),
          ),
        ),
      ),
    );
  }
}

class _SemiGaugePainter extends CustomPainter {
  final double percent;
  const _SemiGaugePainter(this.percent);

  @override
  void paint(Canvas canvas, Size size) {
    const strokeW = 10.0;
    final rect = Rect.fromLTWH(
      strokeW / 2,
      strokeW / 2,
      size.width - strokeW,
      (size.height - strokeW / 2) * 2,
    );
    // Track arc
    canvas.drawArc(rect, 3.14159, 3.14159, false,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.25)
        ..strokeWidth = strokeW
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round);
    // Progress arc
    if (percent > 0) {
      canvas.drawArc(rect, 3.14159, 3.14159 * percent, false,
        Paint()
          ..color = Colors.white
          ..strokeWidth = strokeW
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round);
    }
  }

  @override
  bool shouldRepaint(_SemiGaugePainter o) => o.percent != percent;
}
