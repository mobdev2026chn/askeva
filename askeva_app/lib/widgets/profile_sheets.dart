import 'dart:async';

import 'package:flutter/material.dart';

import '../api/api_client.dart' show ApiException;
import '../api/app_scope.dart';
import '../screens/payment_webview_screen.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import 'dashboard_sheets.dart' show appToast;
import 'proto_ui.dart';

/// Web subscription catalog (subscription.js `plans`) — per-term INR prices.
const Map<String, Map<int, int>> kPlanPrices = {
  'standard': {3: 2850, 6: 4950, 12: 8388},
  'enterprises': {3: 5250, 6: 9300, 12: 15588},
  'ecommerce': {3: 8100, 6: 14400, 12: 23988},
};

/// Plan tier level + marketing description (mirrors RateLimitModal `plans`).
const Map<String, ({int level, String desc, bool popular})> kPlanMeta = {
  'standard': (level: 1, desc: 'Basic Chatbot Solution For Small Scale Business', popular: false),
  'enterprises': (level: 2, desc: 'Advanced Custom Chatbot Solution For Enterprises Business', popular: false),
  'ecommerce': (level: 3, desc: 'Advanced Ecommerce Chatbot Solution For Ecom Business', popular: true),
};

/// Feature comparison rows: (name, standard, enterprises, ecommerce) — a bool
/// (✓/−) or a string count. Mirrors RateLimitModal `features`.
const List<(String, Object, Object, Object)> kPlanFeatures = [
  ('Broadcast & Analytics', true, true, true),
  ('Chat (Live, History & Intervene)', true, true, true),
  ('Nodes Chatbot', '2', '5', '7'),
  ('APIs Documentation', true, true, true),
  ('Notify Me', true, true, true),
  ('Agents & Attributes', true, true, true),
  ('APIs + Web hooks', false, true, true),
  ('Schedule Campaign', false, true, true),
  ('Carousel', false, true, true),
  ('Questionnaire Flow', false, true, true),
  ('Whatsapp Forms', false, true, true),
  ('Catalogue Flow', false, false, true),
  ('Whatsapp Payments', false, false, true),
  ('Order Management, Agents & Attributes', false, false, true),
];

String _termLabel(String period) => switch (period) {
      '3month' => '3 Months',
      '6month' => '6 Months',
      _ => 'Yearly',
    };
int _termMonthsOf(String period) => switch (period) { '3month' => 3, '6month' => 6, _ => 12 };
String _cap(String s) => s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';

const _renewMonths = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// Thousands-grouped INR, e.g. 23988 -> "₹23,988".
String inr(num v) {
  final s = v.round().toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return '₹$b';
}

/// Port of web getPlanPrice(name, validity, startDate): unlimited -> yearly
/// price; a date validity -> 3/6/12-month price by span; else the 3-month price.
int planPriceValue(String name, String validity, String startDate) {
  final table = kPlanPrices[name.toLowerCase()];
  if (table == null) return 0;
  if (validity.toLowerCase() == 'unlimited') return table[12]!;
  if (validity.contains('-')) {
    final start = DateTime.tryParse(startDate);
    final end = DateTime.tryParse(validity);
    if (start != null && end != null) {
      final days = end.difference(start).inDays;
      final mth = (days / 30.4).round();
      if (mth >= 12) return table[12]!;
      if (mth >= 6) return table[6]!;
      return table[3]!;
    }
  }
  return table[3]!;
}

/// Completes once any online payment started from the sheet has left the
/// gateway, so the caller can refresh the plan afterwards.
Future<void> showRenewPlanSheet(BuildContext context, {String planName = 'ecommerce'}) async {
  final payment = await showModalBottomSheet<Future<void>>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _RenewPlanSheet(planName: planName),
  );
  await payment;
}

class _RenewPlanSheet extends StatefulWidget {
  final String planName;
  const _RenewPlanSheet({required this.planName});
  @override
  State<_RenewPlanSheet> createState() => _RenewPlanSheetState();
}

class _RenewPlanSheetState extends State<_RenewPlanSheet> with _PlanPayment<_RenewPlanSheet> {
  int _option = 2; // 3 / 6 / 12 months
  int _method = 1; // Wallet / Online

  static const _termMonths = [3, 6, 12];
  // The web's billing period for each of _termMonths.
  static const _terms = ['3month', '6month', 'yearly'];

  /// Catalog key of the plan being bought; unknown names show (and pay) ecommerce.
  String get _planKey {
    final n = widget.planName.toLowerCase();
    return kPlanPrices.containsKey(n) ? n : 'ecommerce';
  }

  String get _planTitle => _cap(_planKey);

  @override
  String get currentPlan => AppScope.of(context).session.planName;

  // The sheet also serves upgrades (e.g. Standard → Enterprises from Catalog).
  @override
  bool get isRenewal => _planKey == currentPlan;

  /// Per-term options computed from the real catalog (savings vs the 3-month
  /// monthly rate), so totals match the web exactly (e.g. ecommerce 12mo ₹23,988).
  List<({String months, String perMo, String total, String? save})> get _options {
    final table = kPlanPrices[_planKey]!;
    final base = table[3]! / 3; // 3-month monthly rate = baseline
    return [
      for (final t in _termMonths)
        () {
          final total = table[t]!;
          final perMo = (total / t).round();
          final savePct = ((1 - perMo / base) * 100).round();
          final saved = (base * t - total).round();
          return (
            months: '$t Months',
            perMo: savePct > 0 ? '${inr(perMo)}/mo · save $savePct%' : '${inr(perMo)}/mo',
            total: inr(total),
            save: saved > 0 ? 'save ${inr(saved)}' : null,
          );
        }(),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final total = _options[_option].total;
    final now = DateTime.now();
    final exp = DateTime(now.year, now.month + _termMonths[_option], now.day);
    final newExpiry = '${exp.day} ${_renewMonths[exp.month - 1]} ${exp.year}';
    return Container(
      decoration: const BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).padding.bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const ProtoSheetHandle(),
          ProtoSheetHeader('Renew $_planTitle', onClose: () => Navigator.of(context).pop()),
          Flexible(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
              shrinkWrap: true,
              children: [
                Text('Extend your current plan — your tier and features stay the same.', style: _t3),
                const SizedBox(height: 12),
                for (final (i, o) in _options.indexed) ...[
                  _optionRow(i, o.months, o.perMo, o.total, o.save),
                  const SizedBox(height: 12),
                ],
                // Total payable / New expiry (`kv` rows on a page-coloured card)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppColors.surface2,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: const Color(0xFFE9EFE6)),
                  ),
                  child: Column(
                    children: [
                      _kv('Total payable', total),
                      _kv('New expiry', newExpiry, last: true),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Text('Payment Method', style: _h(17)),
                const SizedBox(height: 12),
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: _methodCard(0, Icons.account_balance_wallet_outlined, 'Wallet', 'Use AskEva balance')),
                      const SizedBox(width: 12),
                      Expanded(child: _methodCard(1, Icons.credit_card_rounded, 'Online Payment', 'Card / Netbanking')),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(20, 0, 20, MediaQuery.of(context).padding.bottom + 16),
            child: ProtoButton(
              'Pay $total & Renew',
              icon: Icons.lock_outline_rounded,
              block: true,
              onTap: _busy
                  ? null
                  : () {
                      final term = _terms[_option];
                      _method == 0 ? _payWallet(_planKey, term) : _payOnline(_planKey, term);
                    },
            ),
          ),
        ],
      ),
    );
  }

  Widget _kv(String k, String v, {bool last = false}) => Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(border: last ? null : const Border(bottom: BorderSide(color: AppColors.line2))),
        child: Row(
          children: [
            Expanded(child: Text(k, style: AppText.sans(size: 13, weight: FontWeight.w500, color: AppColors.ink3))),
            Text(v, style: AppText.sans(size: 13, weight: FontWeight.w800, color: AppColors.ink)),
          ],
        ),
      );

  /// `.opt`: radio, months + per-month line, the price; the 12-month option
  /// carries the lime "BEST VALUE" tag.
  Widget _optionRow(int i, String months, String perMo, String total, String? save) {
    final active = _option == i;
    final best = i == _termMonths.length - 1;
    return GestureDetector(
      onTap: () => setState(() => _option = i),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            padding: const EdgeInsets.all(14),
            decoration: _optDeco(active),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _Radio(active),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(months, style: AppText.sans(size: 14, weight: FontWeight.w800, color: AppColors.ink)),
                      const SizedBox(height: 2),
                      Text(perMo, maxLines: 1, overflow: TextOverflow.ellipsis, style: _t3),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(total, style: AppText.display(size: 14, weight: FontWeight.w600, color: AppColors.ink)),
                    if (save != null) Text(save, style: AppText.sans(size: 10.5, weight: FontWeight.w800, color: AppColors.evaGreenDark)),
                  ],
                ),
              ],
            ),
          ),
          if (best)
            const Positioned(
              top: -9,
              right: 12,
              child: _Tag('BEST VALUE', bg: AppColors.evaLimeGlow, fg: AppColors.ink),
            ),
        ],
      ),
    );
  }

  Widget _methodCard(int i, IconData icon, String title, String sub) {
    final active = _method == i;
    return GestureDetector(
      onTap: () => setState(() => _method = i),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.all(14),
        decoration: _optDeco(active),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 20, color: AppColors.ink),
            const SizedBox(height: 6),
            Text(title, style: AppText.sans(size: 14, weight: FontWeight.w800, color: AppColors.ink)),
            const SizedBox(height: 6),
            Text(sub, style: _t3),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// New-UI pieces shared by the renew and plans sheets (`.opt`, `.radio`, tags).
// ---------------------------------------------------------------------------

TextStyle get _t3 => AppText.sans(size: 11.5, weight: FontWeight.w500, color: AppColors.ink3);
TextStyle _h(double size) => AppText.display(size: size, weight: FontWeight.w700, letterSpacing: -0.4, color: AppColors.ink);

/// `.opt` / `.opt.on`: 1.5px hairline, r18; selected = green edge, tint, ring.
BoxDecoration _optDeco(bool on) => BoxDecoration(
      color: on ? const Color(0xFFF5FBEE) : Colors.white,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: on ? AppColors.evaGreen : AppColors.line, width: 1.5),
      boxShadow: on ? const [BoxShadow(color: Color(0x2456C221), spreadRadius: 3)] : null,
    );

/// `.radio`: a 20px ring, filled centre when on.
class _Radio extends StatelessWidget {
  final bool on;
  const _Radio(this.on);
  @override
  Widget build(BuildContext context) => Container(
        width: 20,
        height: 20,
        margin: const EdgeInsets.only(top: 2),
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: on ? AppColors.evaGreen : const Color(0xFFC9C4B5), width: 2),
        ),
        child: on ? const DecoratedBox(decoration: BoxDecoration(color: AppColors.evaGreen, shape: BoxShape.circle)) : null,
      );
}

/// A small pill tag pinned over a card's top edge ("BEST VALUE", "RECOMMENDED").
class _Tag extends StatelessWidget {
  final String text;
  final Color bg;
  final Color fg;
  const _Tag(this.text, {required this.bg, required this.fg});
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
        child: Text(text, style: AppText.sans(size: 9.5, weight: FontWeight.w800, color: fg)),
      );
}

// ---------------------------------------------------------------------------
// Plans sheet ("Check other plans") — ports the web RateLimitModal: term tabs,
// the available plan card(s), a feature comparison table, and Pay with
// Wallet / Pay Online (POST /users/paywallet and /users/pay-online).
// ---------------------------------------------------------------------------

/// [currentPlan] / [validity] / [startDate] come from the live user plan;
/// renewal shows the current tier and above, upgrade shows strictly higher.
/// Completes once any online payment has left the gateway.
Future<void> showPlansSheet(
  BuildContext context, {
  required String currentPlan,
  required String validity,
  required String startDate,
  required void Function(String) toast,
  bool isRenewal = true,
}) async {
  final payment = await showModalBottomSheet<Future<void>>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _PlansSheet(
      currentPlan: currentPlan,
      validity: validity,
      startDate: startDate,
      toast: toast,
      isRenewal: isRenewal,
    ),
  );
  await payment;
}

class _PlansSheet extends StatefulWidget {
  final String currentPlan, validity, startDate;
  final void Function(String) toast;
  final bool isRenewal;
  const _PlansSheet({
    required this.currentPlan,
    required this.validity,
    required this.startDate,
    required this.toast,
    required this.isRenewal,
  });
  @override
  State<_PlansSheet> createState() => _PlansSheetState();
}

class _PlansSheetState extends State<_PlansSheet> with _PlanPayment<_PlansSheet> {
  String _term = '3month';
  String? _selected;

  @override
  bool get isRenewal => widget.isRenewal;

  @override
  String get currentPlan => widget.currentPlan;

  @override
  void notifyClosed(BuildContext pageContext, String message) => widget.toast(message);

  int _level(String name) => kPlanMeta[name.toLowerCase()]?.level ?? 0;

  /// Web getPlansToShow: renewal -> level >= current; upgrade -> level > current.
  List<String> get _plans {
    const order = ['standard', 'enterprises', 'ecommerce'];
    final cur = _level(widget.currentPlan);
    final list = order.where((p) {
      final l = _level(p);
      return widget.isRenewal ? (cur == 0 || l >= cur) : l > cur;
    }).toList();
    return list;
  }

  @override
  void initState() {
    super.initState();
    final p = _plans;
    if (p.length == 1) _selected = p.first; // single option → preselect
  }

  bool get _topTierAlready => !widget.isRenewal && _plans.isEmpty;

  @override
  Widget build(BuildContext context) {
    final plans = _plans;
    final enabled = _selected != null && !_busy;
    return Container(
      decoration: const BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.88),
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).padding.bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const ProtoSheetHandle(),
          ProtoSheetHeader(widget.isRenewal ? 'Renew Your Plan' : 'Choose a Plan', onClose: () => Navigator.of(context).pop()),
          Flexible(
            child: _topTierAlready
                ? const Padding(
                    padding: EdgeInsets.fromLTRB(16, 0, 16, 16),
                    child: ProtoEmptyState(
                      icon: Icons.workspace_premium_rounded,
                      title: "You're on our top plan",
                      subtitle: 'Contact support@askeva.io for customized solutions and plan adjustments.',
                    ),
                  )
                : ListView(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                    shrinkWrap: true,
                    children: [
                      _termTabs(),
                      const SizedBox(height: 12),
                      for (final p in plans) ...[_planCard(p), const SizedBox(height: 12)],
                      Row(children: [
                        Expanded(
                          child: ProtoButton.outline('Pay with Wallet',
                              icon: Icons.account_balance_wallet_outlined, block: true, onTap: enabled ? () => _payWallet(_selected!, _term) : null),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: ProtoButton('Pay Online',
                              icon: Icons.credit_card_rounded, block: true, onTap: enabled ? () => _payOnline(_selected!, _term) : null),
                        ),
                      ]),
                      const SizedBox(height: 12),
                      Text('Compare features', style: _h(15)),
                      const SizedBox(height: 12),
                      _featuresTable(plans),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  /// Term tabs (`segTabs` → text tabs with a short green bar).
  Widget _termTabs() {
    return Row(
      children: [
        for (final t in const ['3month', '6month', 'yearly']) ...[
          GestureDetector(
            onTap: () => setState(() => _term = t),
            behavior: HitTestBehavior.opaque,
            child: Padding(
              padding: const EdgeInsets.only(top: 6, right: 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_termLabel(t),
                      style: AppText.display(size: 14, weight: FontWeight.w600, letterSpacing: -0.2, color: _term == t ? AppColors.ink : AppColors.ink4)),
                  const SizedBox(height: 9),
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 250),
                    height: 3,
                    width: _term == t ? 28 : 0,
                    decoration: BoxDecoration(color: AppColors.evaGreen, borderRadius: BorderRadius.circular(3)),
                  ),
                  const SizedBox(height: 3),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  /// `.opt`: radio + plan name (+ "Current"), the description and the price;
  /// the popular plan carries the green "RECOMMENDED" tag.
  Widget _planCard(String name) {
    final meta = kPlanMeta[name]!;
    final price = kPlanPrices[name]![_termMonthsOf(_term)]!;
    final sel = _selected == name;
    final per = _term == 'yearly' ? 'year' : _termLabel(_term).toLowerCase();
    return GestureDetector(
      onTap: () => setState(() => _selected = name),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: _optDeco(sel).copyWith(
              border: Border.all(color: sel || meta.popular ? AppColors.evaGreen : AppColors.line, width: 1.5),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  _Radio(sel),
                  const SizedBox(width: 8),
                  Expanded(child: Text(_cap(name), style: AppText.sans(size: 15, weight: FontWeight.w800, color: AppColors.ink))),
                  if (name == widget.currentPlan.toLowerCase()) const ProtoPill('Current'),
                ]),
                const SizedBox(height: 6),
                Text(meta.desc, style: _t3),
                const SizedBox(height: 6),
                Text.rich(TextSpan(children: [
                  TextSpan(text: inr(price), style: AppText.display(size: 21, weight: FontWeight.w600, letterSpacing: -0.2, color: AppColors.ink)),
                  TextSpan(text: ' / $per', style: _t3),
                ])),
              ],
            ),
          ),
          if (meta.popular)
            const Positioned(
              top: -9,
              right: 12,
              child: _Tag('RECOMMENDED', bg: AppColors.evaGreen, fg: Colors.white),
            ),
        ],
      ),
    );
  }

  Widget _featuresTable(List<String> plans) {
    // The feature value column for a plan name.
    Object valFor(String planName, (String, Object, Object, Object) f) =>
        switch (planName) { 'standard' => f.$2, 'enterprises' => f.$3, _ => f.$4 };
    final show = _selected != null ? [_selected!] : plans;
    final th = AppText.sans(size: 11, weight: FontWeight.w800, color: AppColors.ink3);
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: const Color(0xFFE9EFE6)),
        borderRadius: BorderRadius.circular(20),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Container(
            decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
            child: Row(children: [
              Expanded(flex: 5, child: Padding(padding: const EdgeInsets.fromLTRB(12, 12, 6, 10), child: Text('Features', style: th))),
              for (final p in show)
                Expanded(flex: 3, child: Padding(padding: const EdgeInsets.fromLTRB(4, 12, 4, 10), child: FittedBox(fit: BoxFit.scaleDown, child: Text(_cap(p), maxLines: 1, style: th)))),
            ]),
          ),
          for (final (i, f) in kPlanFeatures.indexed)
            Container(
              decoration: BoxDecoration(
                border: i == kPlanFeatures.length - 1 ? null : const Border(bottom: BorderSide(color: AppColors.line2)),
              ),
              child: Row(
                children: [
                  Expanded(
                    flex: 5,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
                      child: Text(f.$1, style: AppText.sans(size: 12, weight: FontWeight.w500, color: AppColors.ink)),
                    ),
                  ),
                  for (final p in show)
                    Expanded(
                      flex: 3,
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Builder(builder: (_) {
                          final v = valFor(p, f);
                          if (v is bool) {
                            return v
                                ? const Icon(Icons.check_rounded, size: 16, color: AppColors.evaGreen)
                                : Text('−', textAlign: TextAlign.center, style: _t3);
                          }
                          return Text('$v', textAlign: TextAlign.center, style: AppText.sans(size: 12, weight: FontWeight.w800, color: AppColors.ink));
                        }),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

}

/// Pay with Wallet / Pay Online for a plan term — the web RateLimitModal
/// (POST /users/paywallet and /users/pay-online), shared by the Renew Plan and
/// Plans sheets. An online payment closes the sheet with the gateway visit as
/// its result, so whoever opened the sheet can wait for it.
mixin _PlanPayment<T extends StatefulWidget> on State<T> {
  bool _busy = false;

  /// Renewing the current plan, as opposed to moving to another one.
  bool get isRenewal;
  String get currentPlan;

  /// Feedback once the sheet has closed, on the page underneath.
  void notifyClosed(BuildContext pageContext, String message) => appToast(pageContext, message);

  Future<void> _refreshPlan(BuildContext context) async {
    final auth = AppScope.of(context).auth;
    try {
      await auth.fetchProfile();
      await auth.fetchUserPlan();
    } catch (_) {}
  }

  Future<bool> _confirm(String body) async {
    final ok = await showDialog<bool>(
      context: context,
      // `.dlg`: r24, heading font title, soft Cancel and primary Confirm.
      builder: (dctx) => Dialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        insetPadding: const EdgeInsets.symmetric(horizontal: 24),
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(isRenewal ? 'Confirm Renewal' : 'Confirm Upgrade', style: _h(19)),
              const SizedBox(height: 12),
              Text(body, style: AppText.sans(size: 12.5, weight: FontWeight.w500, color: AppColors.ink2, height: 1.5)),
              const SizedBox(height: 18),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  ProtoButton.soft('Cancel', small: true, onTap: () => Navigator.of(dctx).pop(false)),
                  const SizedBox(width: 8),
                  ProtoButton('Confirm', small: true, onTap: () => Navigator.of(dctx).pop(true)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    return ok ?? false;
  }

  /// [term] is the web billing period: '3month', '6month' or 'yearly'.
  Future<void> _payWallet(String name, String term) async {
    final price = kPlanPrices[name]![_termMonthsOf(term)]!;
    if (!await _confirm('${isRenewal ? 'Renew' : 'Upgrade to'} the $name plan for ${_termLabel(term)}?\n\nAmount: ${inr(price)} (from wallet)\n\nThe wallet amount cannot be reverted.')) return;
    if (!mounted) return;
    setState(() => _busy = true);
    try {
      final res = await AppScope.of(context).payments.payWithWallet(
            planName: name,
            price: price,
            billingPeriod: term,
            isSamePlan: name.toLowerCase() == currentPlan.toLowerCase(),
          );
      if (!mounted) return;
      final ok = res['success'] == true;
      if (ok) await _refreshPlan(context);
      if (!mounted) return;
      final navigator = Navigator.of(context);
      navigator.pop();
      notifyClosed(navigator.context, ok ? (res['message']?.toString() ?? 'Plan ${isRenewal ? 'renewed' : 'upgraded'} successfully') : (res['message']?.toString() ?? 'Payment failed'));
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        appToast(context, e is ApiException ? e.message : 'Payment failed. Please try again.');
      }
    }
  }

  Future<void> _payOnline(String name, String term) async {
    final base = kPlanPrices[name]![_termMonthsOf(term)]!;
    // Same amounts as the web: 2.5% gateway charge, then 18% GST on plan + charge.
    final gateway = double.parse((base * 0.025).toStringAsFixed(2));
    final gst = double.parse(((base + gateway) * 0.18).toStringAsFixed(2));
    final total = double.parse((base + gateway + gst).toStringAsFixed(2));
    if (!await _confirm('${isRenewal ? 'Renew' : 'Upgrade to'} the $name plan for ${_termLabel(term)}?\n\nPlan Amount: ${inr(base)}\nGateway Charges: ${inr(gateway)}\nGST (18%): ${inr(gst)}\nTotal to Pay: ${inr(total)}\n\nYou will be redirected to the PayU gateway.')) return;
    if (!mounted) return;
    setState(() => _busy = true);
    try {
      final html = await AppScope.of(context).payments.payOnline(
            planName: name,
            price: base,
            billingPeriod: term,
            gatewayCharges: gateway,
            gstAmount: gst,
            displayGst: gst,
            totalWithGst: total,
            isSamePlan: name.toLowerCase() == currentPlan.toLowerCase(),
          );
      // The web checks the same: the gateway page carries a payment_post form.
      if (!html.contains('payment_post')) throw ApiException('No payment form received from server');
      if (!mounted) return;
      final navigator = Navigator.of(context);
      final pageContext = navigator.context;
      final visit = Completer<void>();
      navigator.pop(visit.future);
      visit.complete(_visitGateway(pageContext, html));
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        appToast(context, e is ApiException ? e.message : 'Failed to initialize payment. Please try again.');
      }
    }
  }

  Future<void> _visitGateway(BuildContext pageContext, String html) async {
    final opened = await openGatewayInApp(pageContext, html, title: isRenewal ? 'Renew Plan' : 'Upgrade Plan');
    // PayU confirms the payment to the backend; pick up the new plan.
    if (opened && pageContext.mounted) await _refreshPlan(pageContext);
    if (pageContext.mounted) {
      notifyClosed(pageContext, opened ? 'Payment window closed' : 'Could not open the payment page. Please try again.');
    }
  }
}
