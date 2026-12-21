import 'dart:async';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/material.dart';

import '../api/app_scope.dart';
import '../api/auth_repository.dart' show UserPlan, WalletStatus;
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';

/// The account popups my.askeva.io shows on every page load, shown here at
/// app start and on Dashboard pull-to-refresh:
/// - a low wallet balance (under ₹500 on a paid, non-trial plan), or the lock
///   reason when the account is locked;
/// - "Plan Expiry Warning" when the plan ends within 20 days and no next plan
///   is lined up.
///
/// Returns the wallet status it fetched (null if that failed).
Future<WalletStatus?> showAccountAlerts(BuildContext context) async {
  final auth = AppScope.of(context).auth;
  WalletStatus? wallet;
  UserPlan? plan;
  // A failed fetch just skips the alerts that need it, never a false alarm.
  await Future.wait([
    () async {
      try {
        wallet = await auth.fetchWalletStatus();
      } catch (_) {}
    }(),
    () async {
      try {
        plan = await auth.fetchUserPlan();
      } catch (_) {}
    }(),
  ]);
  if (context.mounted) {
    final alerts = accountAlerts(wallet: wallet, plan: plan, now: DateTime.now());
    if (alerts.isNotEmpty) _AlertsOverlay.show(context, alerts);
  }
  return wallet;
}

enum AccountAlertKind { lowBalance, locked, planExpiry }

class AccountAlert {
  final AccountAlertKind kind;
  final String message;
  const AccountAlert(this.kind, this.message);
}

/// Which popups to show; the same rules as the web app.
@visibleForTesting
List<AccountAlert> accountAlerts({WalletStatus? wallet, UserPlan? plan, required DateTime now}) {
  final alerts = <AccountAlert>[];

  // Plan expiry comes first: the web shows it on top and keeps it until closed.
  final validity = DateTime.tryParse(plan?.validity ?? '')?.toLocal();
  if (plan?.nextPlan == null && validity != null) {
    final days = DateTime.utc(validity.year, validity.month, validity.day)
        .difference(DateTime.utc(now.year, now.month, now.day))
        .inDays;
    if (days > 0 && days <= 20) {
      alerts.add(AccountAlert(AccountAlertKind.planExpiry,
          'Your plan will expire in $days ${days == 1 ? 'day' : 'days'}. Renew soon!'));
    }
  }

  if (wallet != null) {
    final paidPlan = (plan?.hasPlan ?? false) && !plan!.name!.toLowerCase().contains('trial');
    if (wallet.locked) {
      alerts.add(AccountAlert(AccountAlertKind.locked,
          'Your account is locked and the balance is frozen${wallet.reason.isEmpty ? '.' : ': ${wallet.reason}'}'));
    } else if (paidPlan && wallet.balance != null && wallet.balance! < 500) {
      alerts.add(const AccountAlert(AccountAlertKind.lowBalance, 'Wallet balance is low. Recharge the wallet ASAP.'));
    }
  }
  return alerts;
}

/// The popups, stacked under the status bar. Each has a close button; the
/// wallet ones also go away on their own after a few seconds, while the plan
/// expiry warning stays until closed, as on the web.
class _AlertsOverlay extends StatefulWidget {
  final List<AccountAlert> alerts;
  final VoidCallback onDone;
  const _AlertsOverlay({required this.alerts, required this.onDone});

  static OverlayEntry? _entry;

  static void show(BuildContext context, List<AccountAlert> alerts) {
    // A refresh replaces the popups instead of stacking a second set.
    _entry?.remove();
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => _AlertsOverlay(
        alerts: alerts,
        onDone: () {
          if (entry.mounted) entry.remove();
          if (_entry == entry) _entry = null;
        },
      ),
    );
    _entry = entry;
    Overlay.of(context, rootOverlay: true).insert(entry);
  }

  @override
  State<_AlertsOverlay> createState() => _AlertsOverlayState();
}

class _AlertsOverlayState extends State<_AlertsOverlay> with SingleTickerProviderStateMixin {
  late final AnimationController _anim = AnimationController(vsync: this, duration: const Duration(milliseconds: 320))
    ..forward();
  late final List<AccountAlert> _shown = [...widget.alerts];
  Timer? _autoClose;

  @override
  void initState() {
    super.initState();
    _autoClose = Timer(const Duration(seconds: 5), () {
      for (final a in [..._shown]) {
        if (a.kind != AccountAlertKind.planExpiry) _close(a);
      }
    });
  }

  @override
  void dispose() {
    _autoClose?.cancel();
    _anim.dispose();
    super.dispose();
  }

  void _close(AccountAlert alert) {
    if (!mounted) return;
    if (_shown.length > 1) {
      setState(() => _shown.remove(alert));
    } else {
      _anim.reverse().then((_) => widget.onDone());
    }
  }

  @override
  Widget build(BuildContext context) {
    final curve = CurvedAnimation(parent: _anim, curve: Curves.easeOutCubic);
    // `.alertstack`: just under the status bar, 12px in from the sides.
    return Positioned(
      top: MediaQuery.of(context).padding.top + 2,
      left: 12,
      right: 12,
      child: FadeTransition(
        opacity: curve,
        child: SlideTransition(
          position: Tween(begin: const Offset(0, -0.4), end: Offset.zero).animate(curve),
          child: Material(
            color: Colors.transparent,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final a in _shown) ...[
                  if (a != _shown.first) const SizedBox(height: 8),
                  _AlertCard(alert: a, onClose: () => _close(a)),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// `.acard`: a white card with the alert's icon, its text and a close
/// button. Plan expiry has a red heading; the lock is red, low balance amber.
class _AlertCard extends StatelessWidget {
  final AccountAlert alert;
  final VoidCallback onClose;
  const _AlertCard({required this.alert, required this.onClose});

  static TextStyle _sans(double size, {int w = 400, Color color = AppColors.ink2}) => AppText.sans(
        size: size,
        weight: w >= 700 ? FontWeight.w800 : (w == 600 ? FontWeight.w700 : FontWeight.w400),
        color: color,
        height: 1.4,
      );

  @override
  Widget build(BuildContext context) {
    final expiry = alert.kind == AccountAlertKind.planExpiry;
    final iconColor = alert.kind == AccountAlertKind.lowBalance ? const Color(0xFF8A5A00) : AppColors.danger;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        boxShadow: const [BoxShadow(color: Color(0x3809180E), blurRadius: 34, offset: Offset(0, 14))],
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(
            switch (alert.kind) {
              AccountAlertKind.planExpiry => Icons.error_outline_rounded,
              AccountAlertKind.locked => Icons.lock_outline_rounded,
              AccountAlertKind.lowBalance => Icons.account_balance_wallet_outlined,
            },
            size: 18,
            color: iconColor,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (expiry) ...[
                Text('Plan Expiry Warning', style: _sans(13, w: 700, color: AppColors.danger)),
                const SizedBox(height: 2),
              ],
              Text(alert.message, style: _sans(12.5)),
            ],
          ),
        ),
        const SizedBox(width: 4),
        // `.ibtn`: a round, borderless close.
        SizedBox(
          width: 36,
          height: 36,
          child: Material(
            color: Colors.transparent,
            shape: const CircleBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(onTap: onClose, child: const Icon(Icons.close_rounded, size: 17, color: AppColors.ink3)),
          ),
        ),
      ]),
    );
  }
}
