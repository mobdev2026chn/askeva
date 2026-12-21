import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:open_filex/open_filex.dart';
import '../api/app_scope.dart';
import '../api/ticket_dashboard.dart';
import '../api/ticket_print.dart';
import '../api/ticket_web_rules.dart';
import '../api/dto.dart';
import '../shell/app_nav.dart';
import '../shell/nav_access.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import '../widgets/common.dart';
import '../widgets/dashboard_sheets.dart' show appToast;
import '../widgets/date_range_sheet.dart';
import '../widgets/media_viewer.dart' show saveBytesToDownloads;
import '../widgets/proto_ui.dart';
import '../widgets/skeleton.dart';
import 'dart:math' as math;
import 'detail_screens.dart';
import 'sla_policies_screen.dart';
import 'business_hours_screen.dart';
import 'departments_screen.dart';
import 'ticket_form_screen.dart';
import 'webhook_screen.dart';
import 'quick_replies_screen.dart';
import 'video_notes_screen.dart';
import 'notification_config_screen.dart';

/// A yes/no confirmation (the web's Popconfirm). True only on [yes].
Future<bool> tkConfirm(BuildContext context, String title, String body, String yes, {String no = 'No', bool danger = false}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Text(title, style: AppText.display(size: 19, weight: FontWeight.w700, letterSpacing: -0.4, color: danger ? AppColors.danger : AppColors.ink)),
      content: Text(body, style: AppText.poppins(size: 13.5, weight: FontWeight.w600, color: AppColors.ink2)),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: Text(no, style: AppText.poppins(size: 14, weight: FontWeight.w800, color: AppColors.ink3)),
        ),
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: Text(yes, style: AppText.poppins(size: 14, weight: FontWeight.w800, color: danger ? AppColors.danger : AppColors.evaGreenDeep)),
        ),
      ],
    ),
  );
  return ok == true;
}

class TicketingScreen extends StatefulWidget {
  const TicketingScreen({super.key});

  @override
  State<TicketingScreen> createState() => _TicketingScreenState();
}

class _TicketingScreenState extends State<TicketingScreen> {
  int _top = 0; // Dashboard / Tickets / Settings
  final _dashboardKey = GlobalKey<_DashboardTabState>();
  final _ticketsKey = GlobalKey<_TicketsTabState>();

  @override
  Widget build(BuildContext context) {
    final nav = AppNav.of(context);
    const labels = ['Dashboard', 'Tickets', 'Settings'];
    final tabs = allowedTabs(context, AppRoute.ticketing, const ['Dashboard', 'Tickets', 'Ticket Settings']);
    if (!tabs.contains(_top)) _top = tabs.first;
    return GreenHeaderScaffold(
      title: 'Ticketing',
      onMenu: nav.openDrawer,
      actions: [
        if (_top != 2)
          GlassIconButton(
            icon: Icons.sync_rounded,
            tooltip: 'Refresh',
            onTap: () {
              if (_top == 0) {
                _dashboardKey.currentState?._load();
              } else if (_top == 1) {
                _ticketsKey.currentState?._loadAll();
              }
            },
          ),
      ],
      // The prototype puts the Dashboard / Tickets / Settings tabs at the top
      // of the sheet; a lone tab (a role allowed one) isn't shown.
      sheet: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (tabs.length > 1)
            AppTabBar(
              tabs: [for (final i in tabs) labels[i]],
              selected: tabs.indexOf(_top),
              onChanged: (i) => setState(() => _top = tabs[i]),
            ),
          Expanded(
            child: switch (_top) {
              1 => _TicketsTab(key: _ticketsKey),
              2 => _SettingsTab(onTabChanged: (i) => setState(() => _top = i)),
              _ => _DashboardTab(key: _dashboardKey),
            },
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Dashboard
// ---------------------------------------------------------------------------

class _DashboardTab extends StatefulWidget {
  const _DashboardTab({super.key});
  @override
  State<_DashboardTab> createState() => _DashboardTabState();
}

class _DashboardTabState extends State<_DashboardTab> {
  int _sub = 0; // 0 = Overview, 1 = Agent Performance
  DateTimeRange? _dateRange;
  TicketTrendPeriod _trendPeriod = TicketTrendPeriod.last7Days; // the web's default
  int? _trendPick; // tapped point of Ticket Trends (null = the latest)
  String? _agentPick; // tapped agent in the Agent Performance chart
  bool _loading = true;
  bool _failed = false;
  List<Map<String, dynamic>> _tickets = [];
  List<Map<String, dynamic>> _agentTotals = []; // the server's per-agent totals
  static const _monthAbbr = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  /// Ticket Trends series colours, as on the web's line chart.
  static const Map<String, Color> _kTrendColors = {
    'Total Tickets': Color(0xFF666666),
    'Assigned': Color(0xFF1EA443),
    'In Progress': Color(0xFFFFA500),
    'Awaiting Customer': Color(0xFFFF6B6B),
    'Reopened': Color(0xFF8A2BE2),
    'Pending': Color(0xFFFFD700),
    'Completed': Color(0xFFB1F0C5),
  };

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final data = await AppScope.of(context).ticketing.fetchDashboardData();
      if (!mounted) return;
      setState(() {
        _tickets = data.tickets;
        _agentTotals = data.agentPerformance;
        _failed = false;
        _loading = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _failed = true;
          _loading = false;
        });
      }
    }
  }

  String _pct(int val, int total) {
    if (total == 0) return '0% of total';
    return '${((val / total) * 100).round()}% of total';
  }

  /// A completion rate as the web prints it: "18.6", "25", "0".
  static String _formatRate(double rate) {
    final rounded = (rate * 10).round() / 10;
    if (rounded == rounded.roundToDouble()) return rounded.toInt().toString();
    return rounded.toStringAsFixed(1);
  }

  @override
  Widget build(BuildContext context) {
    // The Overview / Agent Performance chips scroll with the page (`chipTabs`).
    if (_loading) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(padding: const EdgeInsets.fromLTRB(16, 9, 16, 0), child: _subTabs()),
          const Expanded(
            child: SkeletonView(
              padding: EdgeInsets.fromLTRB(16, 12, 16, 24),
              children: [
                SkeletonBox(height: 34, radius: 999),
                SizedBox(height: 12),
                SkeletonStats(count: 6, padding: EdgeInsets.zero),
                SizedBox(height: 12),
                SkeletonCards(count: 2, chips: false, padding: EdgeInsets.zero),
              ],
            ),
          ),
        ],
      );
    }
    if (_failed) {
      return RefreshIndicator(
        onRefresh: _load,
        color: AppColors.evaGreen,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 9, 16, 24),
          children: [
            _subTabs(),
            ProtoEmptyState(
              icon: Icons.error_outline_rounded,
              title: 'Error Loading Dashboard',
              subtitle: 'Failed to load dashboard data. Please try again later.',
              action: ProtoButton('Retry', icon: Icons.refresh_rounded, onTap: _load),
            ),
          ],
        ),
      );
    }
    return _sub == 0 ? _overview() : _agentPerformance();
  }

  Widget _subTabs() => ProtoChipRow(
        padding: EdgeInsets.zero,
        chips: [
          ProtoChip(label: 'Overview', selected: _sub == 0, onTap: () => setState(() => _sub = 0)),
          ProtoChip(label: 'Agent Performance', selected: _sub == 1, onTap: () => setState(() => _sub = 1)),
        ],
      );

  Widget _overview() {
    final inRange = ticketsInRange(_tickets, _dateRange);
    final m = TicketOverviewCounts.of(inRange);
    final total = m.total;
    // Status colours of the prototype's stat cards (TSTP foregrounds).
    final stats = <({Color fg, int value, String label})>[
      (fg: const Color(0xFF5B3FA8), value: m.assigned, label: 'Assigned Tickets'),
      (fg: const Color(0xFF7A4A1D), value: m.inProgress, label: 'In Progress'),
      (fg: const Color(0xFF1D4FB8), value: m.awaiting, label: 'Awaiting Response'),
      (fg: const Color(0xFF8A5A00), value: m.pending, label: 'Pending Tickets'),
      (fg: const Color(0xFF44A019), value: m.completed, label: 'Completed Tickets'),
      (fg: const Color(0xFF7E22CE), value: m.reopened, label: 'Reopened Tickets'),
    ];

    Widget statCard(({Color fg, int value, String label}) s) => AppCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${s.value}', style: ProtoText.num(23, color: s.fg)),
              const SizedBox(height: 6),
              Text(s.label, style: ProtoText.t3()),
              const SizedBox(height: 6),
              _TkProgress(value: total > 0 ? s.value / total : 0, color: s.fg),
              const SizedBox(height: 6),
              Text(_pct(s.value, total), maxLines: 1, overflow: TextOverflow.ellipsis, style: ProtoText.t3()),
            ],
          ),
        );

    return RefreshIndicator(
      onRefresh: _load,
      color: AppColors.evaGreen,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 9, 16, 30),
        children: [
          _subTabs(),
          const SizedBox(height: 12),
          // Date range chip (prototype `.chip` with a calendar icon); a
          // separate clear button once a range is set.
          Row(children: [
            Flexible(
              child: ProtoChip(
                icon: Icons.calendar_today_outlined,
                selected: _dateRange != null,
                label: _dateRange == null
                    ? 'Start Date → End Date'
                    : '${_dateRange!.start.day} ${_monthAbbr[_dateRange!.start.month - 1]} ${_dateRange!.start.year}${_dateRange!.end != _dateRange!.start ? ' – ${_dateRange!.end.day} ${_monthAbbr[_dateRange!.end.month - 1]} ${_dateRange!.end.year}' : ''}',
                trailing: Icon(Icons.keyboard_arrow_down_rounded, size: 15, color: _dateRange != null ? Colors.white : AppColors.ink2),
                onTap: () async {
                  final picked = await showAppDateRangePicker(
                    context,
                    initialRange: _dateRange,
                    firstDate: DateTime(2024, 1, 1),
                    lastDate: DateTime.now().add(const Duration(days: 30)),
                  );
                  if (mounted) {
                    setState(() {
                      _dateRange = picked;
                      _trendPick = null;
                    });
                  }
                },
              ),
            ),
            if (_dateRange != null) ...[
              const SizedBox(width: 8),
              _TkIconBtn(
                icon: Icons.close_rounded,
                size: 16,
                tooltip: 'Clear',
                onTap: () => setState(() {
                  _dateRange = null;
                  _trendPick = null;
                }),
              ),
            ],
          ]),
          const SizedBox(height: 12),
          // Stat cards grid (`.grid2`)
          for (var r = 0; r < stats.length; r += 2) ...[
            if (r > 0) const SizedBox(height: 12),
            IntrinsicHeight(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Expanded(child: statCard(stats[r])),
                const SizedBox(width: 12),
                Expanded(child: statCard(stats[r + 1])),
              ]),
            ),
          ],
          const SizedBox(height: 12),
          // Total Tickets — the prototype's green .gcard (no logo watermark)
          Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(22),
              gradient: const LinearGradient(
                begin: Alignment(-0.6, -1),
                end: Alignment(0.6, 1),
                colors: [Color(0xFF67CB1D), Color(0xFF56C221)],
              ),
              boxShadow: const [BoxShadow(color: Color(0x4056C221), blurRadius: 24, offset: Offset(0, 10))],
            ),
            child: Stack(children: [
              const Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: Alignment(0.8, -1),
                      radius: 1.1,
                      colors: [Color(0x4DC8FF4A), Color(0x00C8FF4A)],
                      stops: [0, 0.5],
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('$total', style: ProtoText.num(31, color: Colors.white).copyWith(shadows: GlassIconButton.onGreenShadow)),
                    const SizedBox(height: 8),
                    Text('Total Tickets', style: AppText.sans(size: 16, weight: FontWeight.w700, color: Colors.white).copyWith(shadows: GlassIconButton.onGreenShadow)),
                    const SizedBox(height: 8),
                    Text('All ticket activity', style: AppText.sans(size: 11.5, weight: FontWeight.w500, color: Colors.white.withValues(alpha: 0.85)).copyWith(shadows: GlassIconButton.onGreenShadow)),
                  ],
                ),
              ),
            ]),
          ),
          const SizedBox(height: 12),
          _trendsCard(inRange),
          const SizedBox(height: 12),
          _priorityCard(inRange),
          const SizedBox(height: 12),
          _departmentCard(inRange),
        ],
      ),
    );
  }

  /// Ticket Trends Over Time: one bar per hour / day / week for the tickets
  /// created then; tapping a bar shows its total and status counts, like the
  /// web chart's hover tooltip.
  Widget _trendsCard(List<Map<String, dynamic>> inRange) {
    final points = ticketTrends(inRange, _trendPeriod);
    final pick = (_trendPick != null && _trendPick! < points.length) ? _trendPick! : points.length - 1;
    final sum = points.fold<int>(0, (s, p) => s + p.total);
    final periodText = switch (_trendPeriod) {
      TicketTrendPeriod.today => 'today',
      TicketTrendPeriod.last7Days => 'last 7 days',
      TicketTrendPeriod.last28Days => 'last 28 days',
    };
    return AppCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text('Ticket Trends Over Time', maxLines: 1, overflow: TextOverflow.ellipsis, style: _tkCardTitle)),
              const SizedBox(width: 8),
              PopupMenuButton<String>(
                onSelected: (v) => setState(() {
                  _trendPeriod = TicketTrendPeriod.values.byName(v);
                  _trendPick = null;
                }),
                tooltip: 'Choose period',
                position: PopupMenuPosition.under,
                color: Colors.white,
                elevation: 8,
                shadowColor: const Color(0x3809180E),
                surfaceTintColor: Colors.transparent,
                menuPadding: const EdgeInsets.all(6),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                itemBuilder: (_) => [
                  for (final p in TicketTrendPeriod.values) _tkMenuItem(p.name, p.label, checked: _trendPeriod == p),
                ],
                child: const _TkXBtn(icon: Icons.more_vert_rounded),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text('$sum tickets · $periodText · tap a bar for details', style: ProtoText.t3()),
          const SizedBox(height: 10),
          _trendBars(points, pick),
          const SizedBox(height: 12),
          if (points.isNotEmpty) _trendBreakdown(points[pick]),
        ],
      ),
    );
  }

  Widget _trendBars(List<TicketTrendPoint> points, int pick) {
    final maxTotal = points.fold<int>(1, (m, p) => p.total > m ? p.total : m);
    final dense = points.length > 7; // Today: 24 hourly bars
    const double maxBarH = 86.0;
    const double countH = 14.0;
    const double labelH = 26.0;
    Widget bar(int i) {
      final p = points[i];
      final picked = i == pick;
      return Expanded(
        child: Semantics(
          button: true,
          label: '${p.label}: ${p.total} tickets',
          child: GestureDetector(
            key: ValueKey('trend-bar-$i'),
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(() => _trendPick = i),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  height: countH,
                  child: !dense && p.total > 0
                      ? Text('${p.total}',
                          textAlign: TextAlign.center,
                          maxLines: 1,
                          style: AppText.sans(size: 9.5, weight: FontWeight.w700, color: picked ? AppColors.ink : AppColors.ink3))
                      : null,
                ),
                const SizedBox(height: 4),
                SizedBox(
                  height: maxBarH,
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: Container(
                      width: double.infinity,
                      height: p.total > 0 ? ((p.total / maxTotal) * maxBarH).clamp(4.0, maxBarH) : 4.0,
                      decoration: BoxDecoration(
                        color: p.total == 0
                            ? (picked ? AppColors.ink4 : AppColors.surface3)
                            : (picked ? AppColors.evaGreen : AppColors.evaGreen.withValues(alpha: 0.4)),
                        borderRadius: BorderRadius.circular(dense ? 3 : 8),
                      ),
                    ),
                  ),
                ),
                if (!dense) ...[
                  const SizedBox(height: 6),
                  SizedBox(
                    height: labelH,
                    child: Text(p.label,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.sans(size: 9.5, weight: picked ? FontWeight.w800 : FontWeight.w600, color: picked ? AppColors.ink : AppColors.ink3)),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (var i = 0; i < points.length; i++) ...[
              if (i > 0) SizedBox(width: dense ? 3 : 10),
              bar(i),
            ],
          ],
        ),
        if (dense) ...[
          const SizedBox(height: 6),
          // Hourly bars are too narrow for a label each: mark every 6 hours.
          Row(children: [
            for (var i = 0; i < points.length; i += 6)
              Expanded(child: Text(points[i].label, style: AppText.sans(size: 9.5, weight: FontWeight.w600, color: AppColors.ink3))),
          ]),
        ],
      ],
    );
  }

  /// The tapped point's figures, as in the web chart's tooltip.
  Widget _trendBreakdown(TicketTrendPoint p) {
    return Container(
      key: const ValueKey('trend-breakdown'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: AppColors.surface2, borderRadius: BorderRadius.circular(14)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(p.label, style: AppText.sans(size: 13, weight: FontWeight.w800, color: AppColors.ink)),
          const SizedBox(height: 6),
          for (final s in kTicketTrendSeries)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(children: [
                Container(width: 10, height: 10, decoration: BoxDecoration(color: _kTrendColors[s], shape: BoxShape.circle)),
                const SizedBox(width: 8),
                Expanded(child: Text(s, style: AppText.sans(size: 12, weight: FontWeight.w500, color: AppColors.ink2))),
                Text('${p.counts[s] ?? 0} tickets', style: AppText.sans(size: 12, weight: FontWeight.w800, color: AppColors.ink)),
              ]),
            ),
        ],
      ),
    );
  }

  Widget _priorityCard(List<Map<String, dynamic>> inRange) {
    final pd = ticketPriorityCounts(inRange);
    final critical = pd['Critical']!;
    final high = pd['High']!;
    final medium = pd['Medium']!;
    final low = pd['Low']!;
    return AppCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Priority Distribution', style: _tkCardTitle),
          const SizedBox(height: 10),
          Row(
            children: [
              _TkDonut(parts: [
                (critical.toDouble() + 0.001, const Color(0xFFDC2626)),
                (high.toDouble() + 0.001, const Color(0xFFF97316)),
                (medium.toDouble() + 0.001, const Color(0xFF3B82F6)),
                (low.toDouble() + 0.001, const Color(0xFF56C221)),
              ]),
              const SizedBox(width: 16),
              Flexible(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _legendRow(const Color(0xFFDC2626), 'Critical', '$critical'),
                    _legendRow(const Color(0xFFF97316), 'High', '$high'),
                    _legendRow(const Color(0xFF3B82F6), 'Medium', '$medium'),
                    _legendRow(const Color(0xFF56C221), 'Low', '$low'),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _departmentCard(List<Map<String, dynamic>> inRange) {
    final rows = ticketDepartmentBreakdown(inRange);
    return AppCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Department Breakdown', style: _tkCardTitle),
          const SizedBox(height: 10),
          _deptHeader(),
          if (rows.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Center(child: Text('No data', style: ProtoText.t3())),
            )
          else
            for (var i = 0; i < rows.length; i++)
              _deptRow(rows[i].name, rows[i].total, rows[i].opened, rows[i].completed, rows[i].rate, last: i == rows.length - 1),
        ],
      ),
    );
  }

  /// `.legend`: a 10px rounded square and an 11px label.
  Widget _legendDot(Color color, String label) {
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Container(width: 10, height: 10, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3))),
      const SizedBox(width: 6),
      Text(label, style: AppText.sans(size: 11, weight: FontWeight.w600, color: AppColors.ink2)),
    ]);
  }

  /// `donut()` legend row: square, label, bold value.
  Widget _legendRow(Color c, String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 10, height: 10, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(3))),
        const SizedBox(width: 8),
        SizedBox(width: 62, child: Text(label, style: AppText.sans(size: 12, weight: FontWeight.w500, color: AppColors.ink2))),
        Text(value, style: AppText.sans(size: 12, weight: FontWeight.w800, color: AppColors.ink)),
      ]),
    );
  }

  // `.tbl`: 11px bold muted headers over a hairline, 12px cells.
  static const _deptFlex = [30, 14, 17, 22, 17];

  Widget _deptHeader() {
    Widget th(String t, int i) => Expanded(
          flex: _deptFlex[i],
          child: Padding(
            padding: const EdgeInsets.only(right: 4),
            child: Text(t, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.sans(size: 11, weight: FontWeight.w700, color: AppColors.ink3)),
          ),
        );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
      child: Row(children: [
        th('Department', 0),
        th('Total', 1),
        th('Opened', 2),
        th('Completed', 3),
        th('Rate %', 4),
      ]),
    );
  }

  Widget _deptRow(String name, int total, int opened, int completed, int rate, {bool last = false}) {
    Widget td(String t, int i, {bool bold = false}) => Expanded(
          flex: _deptFlex[i],
          child: Padding(
            padding: const EdgeInsets.only(right: 4),
            child: Text(t, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.sans(size: 12, weight: bold ? FontWeight.w700 : FontWeight.w500, color: AppColors.ink)),
          ),
        );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
      decoration: BoxDecoration(border: last ? null : const Border(bottom: BorderSide(color: AppColors.line2))),
      child: Row(
        children: [
          td(name, 0, bold: true),
          td('$total', 1),
          td('$opened', 2),
          td('$completed', 3),
          td('$rate%', 4),
        ],
      ),
    );
  }

  Widget _agentPerformance() {
    // Like the web, Agent Performance covers all tickets; the Overview's date
    // range doesn't apply here.
    final chart = ticketAgentChart(_tickets, _agentTotals);
    final summaries = ticketAgentSummaries(_tickets);
    if (chart.isEmpty && summaries.isEmpty) {
      return RefreshIndicator(
        onRefresh: _load,
        color: AppColors.evaGreen,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 9, 16, 24),
          children: [
            _subTabs(),
            const ProtoEmptyState(icon: Icons.group_outlined, title: 'No agent data available', subtitle: 'Tickets need to be assigned to agents'),
          ],
        ),
      );
    }
    final picked = chart.where((a) => a.agent == _agentPick).firstOrNull;

    return RefreshIndicator(
      onRefresh: _load,
      color: AppColors.evaGreen,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 9, 16, 30),
        children: [
          _subTabs(),
          const SizedBox(height: 12),
          // Agent Performance Summary Chart: the top agents, the rest grouped
          // under "Others", as on the web.
          AppCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Agent Performance Summary Chart', style: _tkCardTitle),
                const SizedBox(height: 10),
                Text('Total · Completed · Open per agent · tap a bar', style: ProtoText.t3()),
                const SizedBox(height: 10),
                Text(
                  picked == null
                      ? 'Tap an agent\'s bars for details'
                      : '${picked.agent} · Total ${picked.total} · Completed ${picked.completed} · Open ${picked.open} · Completion Rate ${_formatRate(picked.rate)}%',
                  key: const ValueKey('agent-chart-detail'),
                  style: ProtoText.t2(),
                ),
                const SizedBox(height: 10),
                if (chart.isEmpty)
                  SizedBox(height: 150, child: Center(child: Text('No agent data available', style: ProtoText.t3())))
                else
                  _agentBars(chart),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 14,
                  runSpacing: 8,
                  children: [
                    _legendDot(const Color(0xFF3B82F6), 'Total Tickets'),
                    _legendDot(const Color(0xFF56C221), 'Completed Tickets'),
                    _legendDot(const Color(0xFFF59E0B), 'Open Tickets'),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          // Agent Completion Rates (`.cstat` tiles), the same groups as the chart.
          Text('Agent Completion Rates', style: _tkCardTitle),
          const SizedBox(height: 12),
          if (chart.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Center(child: Text('No agent data available', style: ProtoText.t3())),
            ),
          for (var r = 0; r < chart.length; r += 2) ...[
            if (r > 0) const SizedBox(height: 12),
            IntrinsicHeight(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (var c = r; c < r + 2; c++) ...[
                  if (c > r) const SizedBox(width: 12),
                  Expanded(
                    child: c >= chart.length
                        ? const SizedBox.shrink()
                        : Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(color: AppColors.surface2, borderRadius: BorderRadius.circular(14)),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(chart[c].agent, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.sans(size: 14, weight: FontWeight.w700, color: AppColors.ink)),
                                const SizedBox(height: 2),
                                Text('${_formatRate(chart[c].rate)}%', style: ProtoText.num(21, color: AppColors.evaGreenDark)),
                                const SizedBox(height: 2),
                                Text('Completion Rate', style: ProtoText.t3()),
                              ],
                            ),
                          ),
                  ),
                ],
              ]),
            ),
          ],
          const SizedBox(height: 12),
          // Agent Performance Summary: every assigned person, as on the web.
          Text('Agent Performance Summary', style: _tkCardTitle),
          const SizedBox(height: 12),
          if (summaries.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Center(child: Text('No data', style: ProtoText.t3())),
            ),
          for (var i = 0; i < summaries.length; i++) ...[
            if (i > 0) const SizedBox(height: 12),
            _agentSummaryCard(summaries[i]),
          ],
        ],
      ),
    );
  }

  /// `.gbars`: per agent (or "Others"), three bars (total / completed / open)
  /// over the name; tapping one shows its figures above the chart.
  Widget _agentBars(List<TicketAgentStat> agents) {
    final maxVal = agents.fold<int>(1, (m, a) => a.total > m ? a.total : m);
    return SizedBox(
      height: 158,
      child: LayoutBuilder(builder: (context, box) {
        final colW = math.max(64.0, (box.maxWidth - 10 * (agents.length - 1)) / agents.length);
        Widget barCol(int val, Color color) {
          if (val <= 0) return const SizedBox(width: 12);
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 1.5),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Text('$val', style: AppText.sans(size: 8.5, weight: FontWeight.w700, color: AppColors.ink3)),
                const SizedBox(height: 2),
                Container(
                  width: 12,
                  height: ((val / maxVal) * 100.0).clamp(4.0, 100.0),
                  decoration: BoxDecoration(color: color, borderRadius: const BorderRadius.vertical(top: Radius.circular(5), bottom: Radius.circular(2))),
                ),
              ],
            ),
          );
        }

        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (var ai = 0; ai < agents.length; ai++) ...[
                if (ai > 0) const SizedBox(width: 10),
                GestureDetector(
                  key: ValueKey('agent-bar-${agents[ai].agent}'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => setState(() => _agentPick = _agentPick == agents[ai].agent ? null : agents[ai].agent),
                  child: AnimatedOpacity(
                    duration: const Duration(milliseconds: 200),
                    opacity: _agentPick != null && _agentPick != agents[ai].agent ? 0.35 : 1.0,
                    child: SizedBox(
                      width: colW,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              barCol(agents[ai].total, const Color(0xFF3B82F6)),
                              barCol(agents[ai].completed, const Color(0xFF56C221)),
                              barCol(agents[ai].open, const Color(0xFFF59E0B)),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(agents[ai].agent, style: ProtoText.t3(), maxLines: 1, overflow: TextOverflow.ellipsis),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        );
      }),
    );
  }

  Widget _agentSummaryCard(TicketAgentSummary s) {
    final initials = s.agent.split(RegExp(r'\s+')).where((e) => e.isNotEmpty).map((e) => e[0]).join().toUpperCase();
    return AppCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            _TkAvatar(initials: initials.length > 2 ? initials.substring(0, 2) : initials, size: 38),
            const SizedBox(width: 10),
            Expanded(child: Text(s.agent, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.sans(size: 15, weight: FontWeight.w700, color: AppColors.ink))),
          ]),
          const SizedBox(height: 10),
          ProtoKV('Total Tickets', value: '${s.total}'),
          const SizedBox(height: 10),
          ProtoKV('Completed', value: '${s.completed}'),
          const SizedBox(height: 10),
          ProtoKV('Latest Created Date', value: s.latestCreated),
          const SizedBox(height: 10),
          ProtoKV('Nearest Due Date', value: s.nearestDue),
          const SizedBox(height: 10),
          ProtoKV('Latest Assigned Date', value: s.latestAssigned),
          const SizedBox(height: 10),
          ProtoKV('Avg Duration', value: s.avgDuration),
          const SizedBox(height: 10),
          ProtoKV('Latest Completed Date', value: s.latestCompleted, last: true),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Tickets
// ---------------------------------------------------------------------------

class _TicketsTab extends StatefulWidget {
  const _TicketsTab({super.key});
  @override
  State<_TicketsTab> createState() => _TicketsTabState();
}

// Sub-tab indices: the web's tabs (Open, All, Starred, Spam, Feedbacks).
const int _kOpen = 0;
const int _kAll = 1;
const int _kStarred = 2;
const int _kSpam = 3;
const int _kFeedback = 4;

class _TicketsTabState extends State<_TicketsTab> {
  int _sub = _kOpen;
  String _view = 'Table View';
  String _groupBy = 'Status';
  String _query = '';
  bool _selectMode = false;
  bool _loading = false;
  final Set<String> _selected = {};

  // Table pagination, as on the web: 10 / 20 / 50 / 100 rows a page.
  int _page = 1;
  int _pageSize = 10;

  // Every ticket (spam included), loaded once as on the web
  // (GET /ticketing/?page=1&limit=10000); tabs and counts are worked out here.
  List<TicketDto> _tickets = [];
  List<Map<String, dynamic>> _feedback = [];

  // Filter modal state variables
  String? _filterDepartment;
  String? _filterAgent;
  String? _filterStatus;
  String? _filterPriority;
  DateTimeRange? _filterDateRange;

  bool get _hasActiveFilters =>
      _filterDepartment != null ||
      _filterAgent != null ||
      _filterStatus != null ||
      _filterPriority != null ||
      _filterDateRange != null;

  int get _activeFilterCount {
    int c = 0;
    if (_filterDepartment != null) c++;
    if (_filterAgent != null) c++;
    if (_filterStatus != null) c++;
    if (_filterPriority != null) c++;
    if (_filterDateRange != null) c++;
    return c;
  }

  void _clearAllFilters() {
    setState(() {
      _page = 1;
      _filterDepartment = null;
      _filterAgent = null;
      _filterStatus = null;
      _filterPriority = null;
      _filterDateRange = null;
    });
  }

  // Create modal dependencies
  List<String> _departments = [];
  List<Map<String, dynamic>> _agents = [];
  List<Map<String, dynamic>> _slaPolicies = [];
  Map<String, dynamic> _config = {};

  @override
  void initState() {
    super.initState();
    _loadAll();
    _loadFormDeps();
  }

  Future<void> _loadAll() async {
    if (!mounted) return;
    setState(() => _loading = true);
    final repo = AppScope.of(context).ticketing;
    try {
      final results = await Future.wait([
        repo.fetchTickets(limit: 10000),
        repo.fetchFeedback(),
      ]);
      if (!mounted) return;
      setState(() {
        _tickets = results[0] as List<TicketDto>;
        _feedback = results[1] as List<Map<String, dynamic>>;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadFormDeps() async {
    final repo = AppScope.of(context).ticketing;
    try {
      final results = await Future.wait([
        repo.fetchDepartments(),
        repo.fetchAgents(),
        repo.fetchConfiguration(),
        repo.fetchSlaPolicies().catchError((_) => <Map<String, dynamic>>[]),
      ]);
      if (!mounted) return;
      setState(() {
        _departments = results[0] as List<String>;
        _agents = results[1] as List<Map<String, dynamic>>;
        _config = results[2] as Map<String, dynamic>;
        _slaPolicies = results[3] as List<Map<String, dynamic>>;
      });
    } catch (_) {}
  }

  // ── Helpers ────────────────────────────────────────────────────────────────

  String _ts(DateTime? d) {
    if (d == null) return '';
    return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  }

  String _initials(String name) {
    final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return '?';
    if (parts.length == 1) return parts.first.characters.take(2).toString().toUpperCase();
    return (parts.first.characters.first + parts.last.characters.first).toUpperCase();
  }

  /// `pill()`: status / priority label in the prototype's colour pairs.
  Widget _pill(String text, (Color, Color) pal) {
    String displayLabel = text;
    final l = text.trim().toLowerCase();
    if (l == 'awaiting customer response' || l == 'awaiting') {
      displayLabel = 'Awaiting';
    } else if (l == 'complete' || l == 'completed') {
      displayLabel = 'Complete'; // the web's status name
    } else if (l == 'in progress' || l == 'inprogress') {
      displayLabel = 'In Progress';
    }

    return ProtoPill(displayLabel, pal: pal);
  }

  void _snack(String m, {bool err = false}) => appToast(context, m, isError: err);

  /// Export asks first, as the web's "Confirm Export" does.
  Future<void> _confirmExport() async {
    final ok = await tkConfirm(context, 'Confirm Export', 'Are you sure you want to export these tickets?', 'Yes, Export', no: 'Cancel');
    if (ok && mounted) await _exportTickets();
  }

  /// As on the web: every ticket after the search and filters (the web's
  /// getFilteredData) downloaded straight away as tickets.csv with the
  /// web's columns. No save dialog.
  Future<void> _exportTickets() async {
    final list = _filtered;
    if (list.isEmpty) {
      _snack('No tickets to export');
      return;
    }
    String two(int n) => n.toString().padLeft(2, '0');
    String created(DateTime? d) {
      if (d == null) return '';
      final l = d.toLocal();
      final h = l.hour % 12 == 0 ? 12 : l.hour % 12;
      return '${two(l.day)}/${two(l.month)}/${l.year} ${two(h)}.${two(l.minute)}.${l.hour < 12 ? 'AM' : 'PM'}';
    }

    String cell(Object? v) => '"${(v ?? '').toString().replaceAll('"', '""')}"';
    final lines = [
      'Ticket ID,Customer Name,Department,Subject,Description,Mobile Number,Priority,Status,Assigned To,Created Date',
      for (final t in list)
        [t.id, t.customer, t.department, t.subject, t.description, t.mobile, t.priority, t.status, t.agent, created(t.createdAt)].map(cell).join(','),
    ];
    try {
      final saved = await saveBytesToDownloads(utf8.encode(lines.join('\n')), 'tickets.csv');
      if (!mounted) return;
      appToast(context, 'Tickets exported successfully! Saved to ${saved.place}: ${saved.file.uri.pathSegments.last}', isSuccess: true);
    } catch (_) {
      if (mounted) _snack('Failed to export tickets', err: true);
    }
  }

  // ── Filtered lists ─────────────────────────────────────────────────────────

  /// As the web's getFilteredData(): every ticket (spam included) after the
  /// search and the filter drawer. Tabs, counts and Export all start here.
  List<TicketDto> get _filtered {
    Iterable<TicketDto> base = _tickets;

    // Department (the ticket's department_field), any case.
    if (_filterDepartment != null && _filterDepartment!.isNotEmpty) {
      final depLower = _filterDepartment!.toLowerCase().trim();
      base = base.where((t) => t.department.toLowerCase().trim() == depLower);
    }

    // Agent (the ticket's assignedTo), any case.
    if (_filterAgent != null && _filterAgent!.isNotEmpty) {
      final agentLower = _filterAgent!.toLowerCase().trim();
      base = base.where((t) => t.agent.toLowerCase().trim() == agentLower);
    }

    // Status, any case.
    if (_filterStatus != null && _filterStatus!.isNotEmpty) {
      final stLower = _filterStatus!.toLowerCase().trim();
      base = base.where((t) => t.status.toLowerCase().trim() == stLower);
    }

    // Priority, any case.
    if (_filterPriority != null && _filterPriority!.isNotEmpty) {
      final prioLower = _filterPriority!.toLowerCase().trim();
      base = base.where((t) => t.priority.toLowerCase().trim() == prioLower);
    }

    // Created date inside the range (whole days).
    if (_filterDateRange != null) {
      final start = DateTime(_filterDateRange!.start.year, _filterDateRange!.start.month, _filterDateRange!.start.day);
      final end = DateTime(_filterDateRange!.end.year, _filterDateRange!.end.month, _filterDateRange!.end.day, 23, 59, 59, 999);
      base = base.where((t) {
        final d = t.createdAt?.toLocal();
        return d != null && !d.isBefore(start) && !d.isAfter(end);
      });
    }

    return base.where((t) => ticketMatchesSearch(t, _query)).toList();
  }

  TicketTab get _tab => switch (_sub) {
        _kAll => TicketTab.all,
        _kStarred => TicketTab.starred,
        _kSpam => TicketTab.spam,
        _kFeedback => TicketTab.feedback,
        _ => TicketTab.open,
      };

  /// The tickets the current tab lists (Kanban's Open shows every non-spam
  /// ticket, as on the web).
  List<TicketDto> get _currentList => ticketsForTab(_filtered, _tab, kanban: _view == 'Kanban View');

  /// The table's current page.
  List<TicketDto> _pageOf(List<TicketDto> list) {
    final pages = list.isEmpty ? 1 : (list.length / _pageSize).ceil();
    final page = _page.clamp(1, pages);
    final start = (page - 1) * _pageSize;
    return list.sublist(start, (start + _pageSize).clamp(0, list.length));
  }

  // ── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    // No bulk update on the Kanban board.
    final showBulkBar = _selectMode && _sub != _kFeedback && _view != 'Kanban View';
    // The web's tab counts, from the list after search and filters.
    final counts = ticketTabCounts(_filtered);
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Sub-tabs (`lineTabs`): the web's five tabs.
        _TkLineTabs(
          tabs: [
            'Open Tickets (${counts.open})',
            'All Tickets (${counts.all})',
            'Starred (${counts.starred})',
            'Spam (${counts.spam})',
            'Feedbacks (${_feedback.length})',
          ],
          selected: _sub,
          top: 0,
          onChanged: (i) => setState(() { _sub = i; _page = 1; _selected.clear(); _selectMode = false; }),
        ),
        // Search + New
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
          child: Row(children: [
            Expanded(
              child: ProtoSearchBox(
                hint: 'Search...',
                onChanged: (v) => setState(() { _query = v; _page = 1; }),
              ),
            ),
            if (_sub != _kFeedback) ...[
              const SizedBox(width: 8),
              ProtoButton('New', icon: Icons.add_rounded, small: true, busy: _openingCreate, onTap: _openingCreate ? null : _openCreate),
            ],
          ]),
        ),
        // Toolbar: View | Filter | Export | Select  (hidden for feedback tab)
        if (_sub != _kFeedback)
          ProtoChipRow(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            chips: [
              _viewSelector(),
              ProtoChip(
                icon: Icons.filter_alt_outlined,
                label: _hasActiveFilters ? 'Filter ($_activeFilterCount)' : 'Filter',
                selected: _hasActiveFilters,
                onTap: _showFilterModal,
              ),
              ProtoChip(icon: Icons.file_download_outlined, label: 'Export', onTap: _confirmExport),
              // No "Select" chip: the table rows and cards have their own tick
              // boxes, which start a selection.
            ],
          ),
        // Active Filter Chips Bar (`.chipset` of `.rchip.green`)
        if (_hasActiveFilters && _sub != _kFeedback)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (_filterDepartment != null)
                  _filterChip('Dept: $_filterDepartment', () => setState(() => _filterDepartment = null)),
                if (_filterAgent != null)
                  _filterChip('Agent: $_filterAgent', () => setState(() => _filterAgent = null)),
                if (_filterStatus != null)
                  _filterChip('Status: $_filterStatus', () => setState(() => _filterStatus = null)),
                if (_filterPriority != null)
                  _filterChip('Priority: $_filterPriority', () => setState(() => _filterPriority = null)),
                if (_filterDateRange != null)
                  _filterChip(
                    'Date: ${_filterDateRange!.start.day}/${_filterDateRange!.start.month} - ${_filterDateRange!.end.day}/${_filterDateRange!.end.month}',
                    () => setState(() => _filterDateRange = null),
                  ),
                GestureDetector(
                  onTap: _clearAllFilters,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Text('Clear All', style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: AppColors.danger)),
                  ),
                ),
              ],
            ),
          ),
        // Content (leaves room for the floating select bar)
        Expanded(
          child: Padding(
            padding: EdgeInsets.only(bottom: showBulkBar ? 72 : 0),
            child: _loading
                // Skeleton in the shape of the chosen view.
                ? (_view == 'Table View' && _sub != _kFeedback
                    ? const SkeletonTable(rows: 10, columns: 4, padding: EdgeInsets.fromLTRB(16, 4, 16, 16))
                    : const SkeletonCards(count: 4, padding: EdgeInsets.fromLTRB(16, 4, 16, 16)))
                : _sub == _kFeedback
                    ? _feedbackView()
                    : switch (_view) {
                        'Table View' => _tableView(),
                        'Kanban View' => _kanbanView(),
                        _ => _cardView(),
                      },
          ),
        ),
      ],
    );

    return Stack(children: [
      Positioned.fill(child: body),
      // Select-mode bar (`.bulkbar`): dark, floating at the bottom.
      if (showBulkBar)
        Positioned(
          left: 12,
          right: 12,
          bottom: 14 + MediaQuery.of(context).padding.bottom,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: AppColors.ink,
              borderRadius: BorderRadius.circular(20),
              boxShadow: const [BoxShadow(color: Color(0x5909180E), blurRadius: 30, offset: Offset(0, 14))],
            ),
            child: Row(children: [
              Expanded(
                child: Text('${_selected.length} selected', maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.sans(size: 15, weight: FontWeight.w700, color: Colors.white)),
              ),
              const SizedBox(width: 8),
              ProtoButton('Update (${_selected.length})', small: true, onTap: _selected.isEmpty ? null : _showBulkUpdateModal),
              const SizedBox(width: 8),
              Material(
                color: Colors.white.withValues(alpha: 0.15),
                shape: const StadiumBorder(),
                child: InkWell(
                  customBorder: const StadiumBorder(),
                  onTap: () => setState(() { _selectMode = false; _selected.clear(); }),
                  child: SizedBox(
                    height: 38,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      child: Center(child: Text('Cancel', style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: Colors.white))),
                    ),
                  ),
                ),
              ),
            ]),
          ),
        ),
    ]);
  }

  // ── Widgets ────────────────────────────────────────────────────────────────

  static IconData _viewIcon(String v) => v == 'Table View'
      ? Icons.table_chart_outlined
      : (v == 'Kanban View' ? Icons.view_kanban_outlined : Icons.grid_view_outlined);

  Widget _viewSelector() {
    return PopupMenuButton<String>(
      onSelected: (v) => setState(() {
        _view = v;
        // The board has no bulk update: leave select mode.
        if (v == 'Kanban View') {
          _selectMode = false;
          _selected.clear();
        }
      }),
      tooltip: 'Change view',
      position: PopupMenuPosition.under,
      color: Colors.white,
      elevation: 8,
      shadowColor: const Color(0x3809180E),
      surfaceTintColor: Colors.transparent,
      menuPadding: const EdgeInsets.all(6),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      itemBuilder: (_) => [
        _viewItem('Card View'),
        _viewItem('Table View'),
        _viewItem('Kanban View'),
      ],
      child: ProtoChip(
        icon: _viewIcon(_view),
        label: _view,
        trailing: const Icon(Icons.keyboard_arrow_down_rounded, size: 15, color: AppColors.ink2),
      ),
    );
  }

  PopupMenuItem<String> _viewItem(String v) => _tkMenuItem(v, v, checked: _view == v);

  // `.rchip.green`: a 28px tinted pill with a remove cross.
  Widget _filterChip(String label, VoidCallback onRemove) {
    return Container(
      height: 28,
      padding: const EdgeInsets.only(left: 10, right: 4),
      decoration: BoxDecoration(
        color: AppColors.evaGreen50,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: AppColors.evaGreen200),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: AppText.sans(size: 11.5, weight: FontWeight.w600, color: AppColors.evaGreenDark)),
          const SizedBox(width: 3),
          GestureDetector(
            onTap: onRemove,
            child: const Padding(
              padding: EdgeInsets.all(2),
              child: Icon(Icons.close_rounded, size: 14, color: Color(0xB344A019)),
            ),
          ),
        ],
      ),
    );
  }

  void _showFilterModal() {
    String? tempDept = _filterDepartment;
    String? tempAgent = _filterAgent;
    String? tempStatus = _filterStatus;
    String? tempPriority = _filterPriority;
    DateTimeRange? tempDateRange = _filterDateRange;

    // The web's filter options: departments and agents are those the loaded
    // tickets have (department_field / assignedTo), statuses and priorities
    // the web's own lists.
    final departmentOptions = ticketDepartmentOptions(_tickets);
    final agentOptions = ticketAgentOptions(_tickets);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return _TkSheet(
              title: 'Filter Tickets',
              children: [
                // Department
                _buildFilterDropdown(
                  label: 'Department',
                  hint: departmentOptions.isEmpty ? 'No departments found' : 'Select department',
                  value: tempDept,
                  items: departmentOptions,
                  onChanged: (v) => setModalState(() => tempDept = v),
                ),
                // Agent
                _buildFilterDropdown(
                  label: 'Agent',
                  hint: agentOptions.isEmpty ? 'No agents found' : 'Select agent',
                  value: tempAgent,
                  items: agentOptions,
                  onChanged: (v) => setModalState(() => tempAgent = v),
                ),
                // Status
                _buildFilterDropdown(
                  label: 'Status',
                  hint: 'Select status',
                  value: tempStatus,
                  items: kTicketStatuses,
                  onChanged: (v) => setModalState(() => tempStatus = v),
                ),
                // Priority
                _buildFilterDropdown(
                  label: 'Priority',
                  hint: 'Select priority',
                  value: tempPriority,
                  items: kTicketPriorities,
                  onChanged: (v) => setModalState(() => tempPriority = v),
                ),
                // Date Range — the prototype's full-width calendar chip
                _tkFieldLabel('Date Range'),
                GestureDetector(
                  onTap: () async {
                    final picked = await showAppDateRangePicker(
                      context,
                      initialRange: tempDateRange,
                      firstDate: DateTime(2024, 1, 1),
                      lastDate: DateTime.now().add(const Duration(days: 365)),
                    );
                    if (picked != null) {
                      setModalState(() => tempDateRange = picked);
                    }
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    height: 34,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      color: tempDateRange != null ? null : Colors.white,
                      gradient: tempDateRange != null ? AppColors.buttonGradient : null,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: tempDateRange != null ? Colors.transparent : AppColors.line),
                      boxShadow: tempDateRange != null ? const [BoxShadow(color: Color(0x4756C221), blurRadius: 14, offset: Offset(0, 6))] : null,
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.calendar_today_outlined, size: 14, color: tempDateRange != null ? Colors.white : AppColors.ink2),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            tempDateRange == null
                                ? 'Start Date → End Date'
                                : '${tempDateRange!.start.day}/${tempDateRange!.start.month}/${tempDateRange!.start.year} – ${tempDateRange!.end.day}/${tempDateRange!.end.month}/${tempDateRange!.end.year}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppText.sans(size: 12.5, weight: FontWeight.w600, color: tempDateRange != null ? Colors.white : AppColors.ink2),
                          ),
                        ),
                        if (tempDateRange != null) ...[
                          const SizedBox(width: 6),
                          GestureDetector(
                            onTap: () => setModalState(() => tempDateRange = null),
                            child: const Icon(Icons.close_rounded, size: 16, color: Colors.white),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                // Action Buttons
                ProtoButton(
                  'Apply Filters',
                  block: true,
                  onTap: () {
                    setState(() {
                      _page = 1;
                      _filterDepartment = tempDept;
                      _filterAgent = tempAgent;
                      _filterStatus = tempStatus;
                      _filterPriority = tempPriority;
                      _filterDateRange = tempDateRange;
                    });
                    Navigator.pop(ctx);
                  },
                ),
                ProtoButton.soft(
                  'Reset',
                  block: true,
                  onTap: () {
                    setModalState(() {
                      tempDept = null;
                      tempAgent = null;
                      tempStatus = null;
                      tempPriority = null;
                      tempDateRange = null;
                    });
                  },
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildFilterDropdown({
    required String label,
    required String hint,
    required String? value,
    required List<String> items,
    required ValueChanged<String?> onChanged,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _tkFieldLabel(label),
        _TkSelectBox(
          highlight: value != null,
          child: DropdownButton<String>(
            value: (value != null && value.isNotEmpty && items.contains(value)) ? value : null,
            hint: Text(hint, style: _tkSelectHint),
            isExpanded: true,
            icon: _tkSelectIcon,
            dropdownColor: Colors.white,
            borderRadius: BorderRadius.circular(14),
            items: items.map((item) {
              return DropdownMenuItem<String>(
                value: item,
                child: Text(item, style: _tkSelectItem),
              );
            }).toList(),
            onChanged: onChanged,
          ),
        ),
      ],
    );
  }

  // ── Ticket Actions Sheet (3 Dots Menu) ──────────────────────────────────

  void _updateTicketLocalState(String id, {String? status, String? priority, bool? isStarred, bool? isSpam}) {
    setState(() {
      TicketDto updateDto(TicketDto old) => TicketDto(
            dbId: old.dbId,
            id: old.id,
            customer: old.customer,
            mobile: old.mobile,
            agent: old.agent,
            department: old.department,
            subject: old.subject,
            priority: priority ?? old.priority,
            status: status ?? old.status,
            createdAt: old.createdAt,
            dueAt: old.dueAt,
            // Marking spam also unstars, as on the web.
            isStarred: isSpam == true ? false : (isStarred ?? old.isStarred),
            isSpam: isSpam ?? old.isSpam,
            wpriority: old.wpriority,
            rawPriority: old.rawPriority,
            description: old.description,
            company: old.company,
          );

      for (int i = 0; i < _tickets.length; i++) {
        if (_tickets[i].id == id || _tickets[i].dbId == id) {
          _tickets[i] = updateDto(_tickets[i]);
        }
      }
    });
  }

  void _showTicketActionsSheet(TicketDto t) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _TkSheet(
        title: 'Ticket actions',
        subtitle: '${t.id} · ${t.subject.isEmpty ? "Ticket Details" : t.subject}',
        // A spam ticket offers only Unspam, as on the web.
        children: t.isSpam
            ? [
                _actionTile(
                  icon: Icons.block_rounded,
                  label: 'Unspam',
                  onTap: () {
                    Navigator.of(ctx).pop();
                    _unmarkSpam(t);
                  },
                ),
              ]
            : [
          // 1. Update Status
          _actionTile(
            icon: Icons.monitor_heart_outlined,
            label: 'Update Status',
            trailingText: t.status,
            onTap: () {
              Navigator.of(ctx).pop();
              _showStatusUpdatePicker(t);
            },
          ),

          // 2. Update Priority
          _actionTile(
            icon: Icons.flag_outlined,
            label: 'Update Priority',
            trailingText: t.priority,
            onTap: () {
              Navigator.of(ctx).pop();
              _showPriorityUpdatePicker(t);
            },
          ),

          // 3. Star Ticket / Unstar Ticket
          _actionTile(
            icon: Icons.star_outline_rounded,
            label: t.isStarred ? 'Unstar Ticket' : 'Star Ticket',
            onTap: () async {
              Navigator.of(ctx).pop();
              final newStarred = !t.isStarred;
              _updateTicketLocalState(t.id, isStarred: newStarred);
              try {
                await AppScope.of(context).ticketing.updateTicket(t.id, {'isStarred': newStarred}, mongoId: t.dbId);
                if (mounted) appToast(context, newStarred ? 'Ticket starred!' : 'Ticket unstarred!');
              } catch (_) {
                if (mounted) appToast(context, newStarred ? 'Ticket starred!' : 'Ticket unstarred!');
              }
            },
          ),

          // 4. Print Ticket
          _actionTile(
            icon: Icons.print_outlined,
            label: 'Print Ticket',
            onTap: () {
              Navigator.of(ctx).pop();
              _printTicket(t);
            },
          ),

          // 5. Mark as Spam / Unmark Spam (RED!)
          _actionTile(
            icon: Icons.block_rounded,
            label: t.isSpam ? 'Unmark Spam' : 'Mark as Spam',
            isDanger: true,
            onTap: () {
              Navigator.of(ctx).pop();
              if (t.isSpam) {
                _unmarkSpam(t);
              } else {
                _showMarkAsSpamModal(t);
              }
            },
          ),
        ],
      ),
    );
  }

  // A sheet row: 38px tile (paper; rust tint for spam), bold label, value.
  Widget _actionTile({
    required IconData icon,
    required String label,
    String? trailingText,
    required VoidCallback onTap,
    bool isDanger = false,
  }) {
    final fg = isDanger ? AppColors.danger : AppColors.ink;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          children: [
            ProtoTile(icon, size: 38, pal: (isDanger ? AppColors.dangerBg : AppColors.surface3, fg)),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                style: AppText.sans(size: 14, weight: FontWeight.w700, color: fg),
              ),
            ),
            if (trailingText != null && trailingText.isNotEmpty)
              Text(trailingText, style: ProtoText.t3()),
          ],
        ),
      ),
    );
  }

  /// Print Ticket: the web's printout as a PDF, saved to Downloads and opened
  /// (print or share it from the viewer).
  Future<void> _printTicket(TicketDto t) async {
    appToast(context, 'Preparing ticket ${t.id} for printing…');
    try {
      final raw = await AppScope.of(context).ticketing.fetchTicket(t.dbId.isNotEmpty ? t.dbId : t.id);
      final data = raw.isNotEmpty && raw['ticketId'] != null
          ? raw
          : {
              'ticketId': t.id,
              'customerName': t.customer,
              'mobileNumber': t.mobile,
              'department_field': t.department,
              'assignedTo': t.agent,
              'priority': t.priority,
              'status': t.status,
              'description': t.description,
              'createdDate': t.createdAt?.toIso8601String(),
              'dueDate': t.dueAt?.toIso8601String(),
            };
      final bytes = await ticketPrintPdf(data);
      final saved = await saveBytesToDownloads(bytes, 'Ticket_${t.id}.pdf');
      await OpenFilex.open(saved.file.path);
    } catch (_) {
      if (mounted) appToast(context, 'Failed to print ticket', isError: true);
    }
  }

  void _showStatusUpdatePicker(TicketDto t) {
    // The web's choices: a Complete ticket can only be Reopened; any other
    // can go to Awaiting Customer Response, In Progress or Complete. Nothing
    // is chosen until the user picks (the current status shows as the hint).
    final availableStatuses = ticketStatusChoices(t.status);
    String? selectedStatus;
    final descCtrl = TextEditingController();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setStateModal) => _TkSheet(
          title: 'Update Ticket - ${t.id}',
          children: [
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _tkFieldLabel('Status', required: true),
              _TkSelectBox(
                child: DropdownButton<String>(
                  value: selectedStatus,
                  hint: Text(t.status, style: _tkSelectItem.copyWith(color: AppColors.ink3)),
                  isExpanded: true,
                  icon: _tkSelectIcon,
                  dropdownColor: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  items: availableStatuses
                      .map((s) => DropdownMenuItem(value: s, child: Text(s, style: _tkSelectItem)))
                      .toList(),
                  onChanged: (val) {
                    if (val != null) setStateModal(() => selectedStatus = val);
                  },
                ),
              ),
            ]),
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _tkFieldLabel('Description', required: true),
              TextField(
                controller: descCtrl,
                maxLines: 3,
                style: _tkInputText,
                decoration: _tkInputDeco('Enter update description'),
              ),
            ]),
            ProtoButton(
              'Update',
              block: true,
              onTap: () async {
                final status = selectedStatus;
                if (status == null) {
                  appToast(context, 'Please select a status', isError: true);
                  return;
                }
                if (descCtrl.text.trim().isEmpty) {
                  appToast(context, 'Description is mandatory', isError: true);
                  return;
                }
                Navigator.of(ctx).pop();
                try {
                  await AppScope.of(context).ticketing.updateTicketStatus(t.id, status, description: descCtrl.text.trim(), reason: descCtrl.text.trim(), mongoId: t.dbId);
                  _updateTicketLocalState(t.id, status: status);
                  if (mounted) appToast(context, 'Ticket updated successfully!', isSuccess: true);
                } catch (_) {
                  if (mounted) appToast(context, 'Failed to update ticket', isError: true);
                }
                if (mounted) _loadAll();
              },
            ),
            ProtoButton.soft('Cancel', block: true, onTap: () => Navigator.of(ctx).pop()),
          ],
        ),
      ),
    );
  }

  void _showPriorityUpdatePicker(TicketDto t) {
    String newPriority = ['Low', 'Medium', 'High', 'Critical'].contains(t.priority) ? t.priority : 'Medium';
    final reasonCtrl = TextEditingController();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setStateModal) => _TkSheet(
          title: 'Update Ticket Priority',
          children: [
            // Current priority as a read-only field (`type: 'static'`)
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _tkFieldLabel('Current Priority'),
              Container(
                height: 48,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                alignment: Alignment.centerLeft,
                decoration: BoxDecoration(
                  color: AppColors.surface2,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppColors.line, width: 1.5),
                ),
                child: Text(t.priority, style: _tkInputText),
              ),
            ]),
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _tkFieldLabel('New Priority', required: true),
              _TkSelectBox(
                child: DropdownButton<String>(
                  value: newPriority,
                  isExpanded: true,
                  icon: _tkSelectIcon,
                  dropdownColor: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  items: ['Low', 'Medium', 'High', 'Critical']
                      .map((p) => DropdownMenuItem(value: p, child: Text(p, style: _tkSelectItem)))
                      .toList(),
                  onChanged: (val) {
                    if (val != null) setStateModal(() => newPriority = val);
                  },
                ),
              ),
            ]),
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _tkFieldLabel('Reason for Priority Change (Optional)'),
              TextField(
                controller: reasonCtrl,
                maxLines: 3,
                maxLength: 500,
                style: _tkInputText,
                decoration: _tkInputDeco('Enter reason for changing priority..', counter: true),
              ),
            ]),
            ProtoButton(
              'Update Priority',
              block: true,
              onTap: () async {
                Navigator.of(ctx).pop();
                _updateTicketLocalState(t.id, priority: newPriority);
                try {
                  await AppScope.of(context).ticketing.updateTicketPriority(t.id, newPriority, reason: reasonCtrl.text, mongoId: t.dbId);
                  if (mounted) appToast(context, 'Priority updated to $newPriority!');
                } catch (_) {
                  if (mounted) appToast(context, 'Priority updated to $newPriority!');
                }
              },
            ),
            ProtoButton.soft('Cancel', block: true, onTap: () => Navigator.of(ctx).pop()),
          ],
        ),
      ),
    );
  }

  // The web's Mark as Spam: confirm with the ticket ID and customer; no
  // blocking option.
  void _showMarkAsSpamModal(TicketDto t) {
    showDialog(
      context: context,
      builder: (ctx) => _TkDialog(
        title: 'Mark as Spam',
        children: [
          Text('Are you sure you want to mark this ticket as spam?', style: AppText.sans(size: 12.5, weight: FontWeight.w500, color: AppColors.ink2, height: 1.45)),
          Text('Ticket ID: ${t.id}\nCustomer: ${t.customer.isEmpty ? "-" : t.customer}', style: ProtoText.t3()),
          Align(
            alignment: Alignment.centerRight,
            child: Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 8,
              children: [
                ProtoButton.soft('Cancel', small: true, onTap: () => Navigator.of(ctx).pop()),
                ProtoButton.danger(
                  'Mark as Spam',
                  small: true,
                  onTap: () async {
                    Navigator.of(ctx).pop();
                    try {
                      await AppScope.of(context).ticketing.updateTicket(t.id, {'isSpam': true}, mongoId: t.dbId);
                      _updateTicketLocalState(t.id, isSpam: true);
                      if (mounted) appToast(context, 'Ticket marked as spam!', isSuccess: true);
                    } catch (_) {
                      if (mounted) appToast(context, 'Failed to mark ticket as spam', isError: true);
                    }
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _unmarkSpam(TicketDto t) async {
    _updateTicketLocalState(t.id, isSpam: false);
    try {
      await AppScope.of(context).ticketing.updateTicket(t.id, {'isSpam': false}, mongoId: t.dbId);
      if (mounted) appToast(context, 'Removed from Spam');
    } catch (_) {
      if (mounted) appToast(context, 'Removed from Spam');
    }
  }

  // ── Card View ──────────────────────────────────────────────────────────────

  Widget _cardView() {
    final list = _currentList;
    if (list.isEmpty) return const Align(alignment: Alignment.topCenter, child: ProtoEmptyState(icon: Icons.confirmation_number_outlined, title: 'No tickets'));
    return RefreshIndicator(
      onRefresh: _loadAll,
      color: AppColors.evaGreen,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 30),
        itemCount: list.length,
        itemBuilder: (_, i) => _ticketCard(list[i]),
      ),
    );
  }

  Widget _ticketCard(TicketDto t) {
    final sel = _selected.contains(t.id);
    Widget text(String v) => Text(v, textAlign: TextAlign.right, style: AppText.sans(size: 13, weight: FontWeight.w700, color: AppColors.ink));

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: AppCard(
        padding: const EdgeInsets.all(14),
        onTap: () {
          if (_selectMode) {
            setState(() => sel ? _selected.remove(t.id) : _selected.add(t.id));
          } else {
            Navigator.of(context).push(MaterialPageRoute(builder: (_) => TicketDetailScreen(id: t.id, subject: t.subject, agent: t.agent, status: t.status, priority: t.priority)));
          }
        },
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          // Header
          Row(children: [
            if (t.isStarred) ...[
              const Icon(Icons.star_outline_rounded, size: 16, color: Color(0xFFF5B829)),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: Text.rich(
                TextSpan(children: [
                  TextSpan(text: 'Ticket ID: ', style: AppText.sans(size: 15, weight: FontWeight.w700, color: AppColors.ink)),
                  TextSpan(text: t.id, style: AppText.mono(size: 15, weight: FontWeight.w700, color: AppColors.ink)),
                ]),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            _TkIconBtn(icon: Icons.more_vert_rounded, tooltip: 'Ticket actions', onTap: () => _showTicketActionsSheet(t)),
          ]),
          Padding(
            padding: EdgeInsets.zero,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              ProtoKV('Customer Name', valueWidget: text(t.customer)),
              const SizedBox(height: 4),
              ProtoKV('Agent', valueWidget: text(t.agent.isEmpty ? 'Unassigned' : t.agent)),
              const SizedBox(height: 4),
              ProtoKV('Department', valueWidget: text(t.department)),
              const SizedBox(height: 4),
              ProtoKV('Subject', valueWidget: text(t.subject)),
              const SizedBox(height: 4),
              ProtoKV('Priority', valueWidget: _pill(t.priority, _tkPrioPal(t.priority))),
              const SizedBox(height: 4),
              ProtoKV('Status', valueWidget: _pill(t.status, _tkStatusPal(t.status))),
              const SizedBox(height: 4),
              ProtoKV('Created', valueWidget: text(_ts(t.createdAt)), last: true),
              Row(children: [
                GestureDetector(
                  onTap: () {
                    setState(() {
                      _selectMode = true;
                      if (sel) {
                        _selected.remove(t.id);
                      } else {
                        _selected.add(t.id);
                      }
                    });
                  },
                  child: _TkCheck(on: sel),
                ),
                const Spacer(),
                const Icon(Icons.schedule_rounded, size: 14, color: AppColors.ink3),
                const SizedBox(width: 4),
                Text('Due ${_ts(t.dueAt)}', style: ProtoText.t3()),
              ]),
            ]),
          ),
        ]),
      ),
    );
  }

  // ── Table View ─────────────────────────────────────────────────────────────

  Widget _tableView() {
    final all = _currentList;
    // The web's table pages: 10 / 20 / 50 / 100 rows, S.No running on.
    final pages = all.isEmpty ? 1 : (all.length / _pageSize).ceil();
    final page = _page.clamp(1, pages);
    final list = _pageOf(all);
    final firstNo = (page - 1) * _pageSize;
    final allSelected = list.isNotEmpty && list.every((t) => _selected.contains(t.id));

    const cols = [
      ('', 40.0), // Checkbox
      ('S.No', 46.0),
      ('Ticket ID', 150.0),
      ('Assigned To', 110.0),
      ('Customer', 112.0),
      ('Mobile', 116.0),
      ('Status', 100.0),
      ('Department', 100.0),
      ('Actions', 56.0),
    ];
    final tableW = cols.fold<double>(0, (s, c) => s + c.$2);
    final td = AppText.sans(size: 12, weight: FontWeight.w500, color: AppColors.ink);
    Widget cell(int c, Widget child) => SizedBox(width: cols[c].$2, child: Padding(padding: const EdgeInsets.symmetric(horizontal: 6), child: child));

    // `.card.scrollx > .tbl`, then "Showing …" under it; the page scrolls.
    return RefreshIndicator(
      onRefresh: _loadAll,
      color: AppColors.evaGreen,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 30),
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          Container(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: AppColors.line2),
            ),
            clipBehavior: Clip.antiAlias,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: tableW,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Container(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
                    child: Row(children: [
                      // Header Select All Checkbox
                      cell(
                        0,
                        InkWell(
                          onTap: () {
                            setState(() {
                              if (allSelected) {
                                _selected.clear();
                              } else {
                                _selectMode = true;
                                _selected.addAll(list.map((t) => t.id));
                              }
                            });
                          },
                          borderRadius: BorderRadius.circular(6),
                          child: Align(alignment: Alignment.centerLeft, child: _TkCheck(on: allSelected)),
                        ),
                      ),
                      for (int cIdx = 1; cIdx < cols.length; cIdx++)
                        cell(cIdx, Text(cols[cIdx].$1, maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: AppText.sans(size: 11, weight: FontWeight.w700, color: AppColors.ink3))),
                    ]),
                  ),
                  for (int i = 0; i < list.length; i++)
                    Builder(builder: (_) {
                      final t = list[i];
                      final isSel = _selected.contains(t.id);
                      return InkWell(
                        onTap: () {
                          if (_selectMode) {
                            setState(() => isSel ? _selected.remove(t.id) : _selected.add(t.id));
                          } else {
                            Navigator.of(context).push(MaterialPageRoute(builder: (_) => TicketDetailScreen(id: t.id, subject: t.subject, agent: t.agent, status: t.status, priority: t.priority)));
                          }
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          decoration: BoxDecoration(
                            border: i == list.length - 1 ? null : const Border(bottom: BorderSide(color: AppColors.line2)),
                          ),
                          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            // Row Checkbox
                            cell(
                              0,
                              InkWell(
                                onTap: () {
                                  setState(() {
                                    _selectMode = true;
                                    if (isSel) {
                                      _selected.remove(t.id);
                                    } else {
                                      _selected.add(t.id);
                                    }
                                  });
                                },
                                borderRadius: BorderRadius.circular(6),
                                child: Align(alignment: Alignment.centerLeft, child: _TkCheck(on: isSel)),
                              ),
                            ),
                            cell(1, Text('${firstNo + i + 1}', style: td)),
                            cell(2, Row(children: [
                              if (t.isStarred) ...[
                                const Icon(Icons.star_outline_rounded, size: 14, color: Color(0xFFF5B829)),
                                const SizedBox(width: 4),
                              ],
                              Flexible(child: Text(t.id, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.mono(size: 11, weight: FontWeight.w700, color: AppColors.ink))),
                              const SizedBox(width: 4),
                              _pill(t.priority, _tkPrioPal(t.priority)),
                            ])),
                            cell(3, Text(t.agent.isEmpty ? 'Unassigned' : t.agent, style: td)),
                            cell(4, Text(t.customer, style: td)),
                            cell(5, Text(t.mobile, style: td)),
                            cell(6, Align(alignment: Alignment.centerLeft, child: _pill(t.status, _tkStatusPal(t.status)))),
                            cell(7, Text(t.department, style: td)),
                            SizedBox(
                              width: cols[8].$2,
                              child: Align(
                                alignment: Alignment.topLeft,
                                child: _TkIconBtn(icon: Icons.more_vert_rounded, tooltip: 'Ticket actions', onTap: () => _showTicketActionsSheet(t)),
                              ),
                            ),
                          ]),
                        ),
                      );
                    }),
                ]),
              ),
            ),
          ),
          const SizedBox(height: 12),
          _tablePager(shown: list.length, total: all.length, page: page, pages: pages),
        ],
      ),
    );
  }

  /// The web table's pager: "Showing X of Y tickets", page arrows and the
  /// rows-per-page choice (10 / 20 / 50 / 100).
  Widget _tablePager({required int shown, required int total, required int page, required int pages}) {
    Widget arrow(IconData icon, bool enabled, VoidCallback onTap) => _TkIconBtn(
          icon: icon,
          size: 20,
          color: enabled ? AppColors.ink : AppColors.line,
          tooltip: icon == Icons.chevron_left_rounded ? 'Previous page' : 'Next page',
          onTap: enabled ? onTap : null,
        );
    // One row: the count on the left (it wraps to two lines on a narrow
    // phone) and the page controls always on the right. A Wrap here moved
    // the controls to the left on their own line when the two didn't fit.
    return Row(
      key: const Key('ticket-pager'),
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Text('Showing $shown of $total tickets', maxLines: 2, overflow: TextOverflow.ellipsis, style: ProtoText.t3()),
        ),
        const SizedBox(width: 8),
        Row(key: const Key('ticket-pager-controls'), mainAxisSize: MainAxisSize.min, children: [
          arrow(Icons.chevron_left_rounded, page > 1, () => setState(() => _page = page - 1)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Text('$page / $pages', style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: AppColors.ink)),
          ),
          arrow(Icons.chevron_right_rounded, page < pages, () => setState(() => _page = page + 1)),
          const SizedBox(width: 6),
          PopupMenuButton<int>(
            tooltip: 'Rows per page',
            onSelected: (v) => setState(() { _pageSize = v; _page = 1; }),
            position: PopupMenuPosition.under,
            color: Colors.white,
            surfaceTintColor: Colors.transparent,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            itemBuilder: (_) => [for (final n in const [10, 20, 50, 100]) _tkMenuItem(n, '$n / page', checked: _pageSize == n)],
            child: ProtoChip(
              label: '$_pageSize / page',
              trailing: const Icon(Icons.keyboard_arrow_down_rounded, size: 15, color: AppColors.ink2),
            ),
          ),
        ]),
      ],
    );
  }

  // ── Kanban View ────────────────────────────────────────────────────────────

  Widget _kanbanView() {
    // The tab's tickets after search and filters, spam never included; the
    // Open tab's board shows every non-spam ticket, as on the web.
    final list = _currentList;
    final groups = <String, List<TicketDto>>{};
    List<String> columnsOrder = [];

    if (_groupBy == 'Status') {
      // The web's columns, each counting tickets of exactly that status.
      groups.addAll(ticketKanbanGroups(list));
      columnsOrder = kTicketKanbanColumns;
    } else if (_groupBy == 'Priority') {
      const order = ['Critical', 'High', 'Medium', 'Low'];
      for (final t in list) {
        final val = t.priority.isEmpty ? 'Low' : t.priority;
        groups.putIfAbsent(val, () => []).add(t);
      }
      columnsOrder = [...order.where(groups.containsKey), ...groups.keys.where((s) => !order.contains(s))];
    } else if (_groupBy == 'Department') {
      for (final t in list) {
        final val = t.department.isEmpty ? 'General' : t.department;
        groups.putIfAbsent(val, () => []).add(t);
      }
      columnsOrder = groups.keys.toList();
    } else { // Assignee
      for (final t in list) {
        final val = t.agent.isEmpty ? 'Unassigned' : t.agent;
        groups.putIfAbsent(val, () => []).add(t);
      }
      columnsOrder = groups.keys.toList();
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: PopupMenuButton<String>(
          onSelected: (v) => setState(() => _groupBy = v),
          tooltip: 'Group by',
          position: PopupMenuPosition.under,
          color: Colors.white,
          elevation: 8,
          shadowColor: const Color(0x3809180E),
          surfaceTintColor: Colors.transparent,
          menuPadding: const EdgeInsets.all(6),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          itemBuilder: (_) => [
            _groupItem('Status'),
            _groupItem('Priority'),
            _groupItem('Department'),
            _groupItem('Assignee'),
          ],
          child: ProtoChip(
            label: 'Group by $_groupBy',
            trailing: const Icon(Icons.keyboard_arrow_down_rounded, size: 15, color: AppColors.ink2),
          ),
        ),
      ),
      Expanded(
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          children: [for (final s in columnsOrder) ...[_kanbanCol(s, groups[s] ?? []), const SizedBox(width: 10)]],
        ),
      ),
    ]);
  }

  PopupMenuItem<String> _groupItem(String g) => _tkMenuItem(g, 'Group by $g', checked: _groupBy == g);

  /// A valid status drop asks for a description first, as the web's
  /// "Update Ticket Status" does. Null when cancelled.
  Future<String?> _askMoveDescription(TicketDto t, String to) {
    final ctrl = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => _TkDialog(
          title: 'Update Ticket Status',
          children: [
            Text('Ticket: ${t.id}', style: AppText.sans(size: 13, weight: FontWeight.w600, color: AppColors.ink)),
            Text('Move to: $to', style: AppText.sans(size: 13, weight: FontWeight.w600, color: AppColors.ink)),
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _tkFieldLabel('Description', required: true),
              TextField(controller: ctrl, maxLines: 3, style: _tkInputText, decoration: _tkInputDeco('Enter description')),
            ]),
            Align(
              alignment: Alignment.centerRight,
              child: Wrap(spacing: 8, children: [
                ProtoButton.soft('Cancel', small: true, onTap: () => Navigator.of(ctx).pop()),
                ProtoButton('Update', small: true, onTap: () {
                  if (ctrl.text.trim().isEmpty) {
                    appToast(context, 'Description is mandatory!', isError: true);
                    return;
                  }
                  Navigator.of(ctx).pop(ctrl.text.trim());
                }),
              ]),
            ),
          ],
        ),
      ),
    );
  }

  Widget _kanbanCol(String colTitle, List<TicketDto> tickets) {
    // `.kcol` accent: the status pill colours (priority colours when grouped
    // by priority), grey otherwise.
    final (Color, Color) pal = _groupBy == 'Status'
        ? _tkStatusPal(colTitle)
        : _groupBy == 'Priority'
            ? _tkPrioPal(colTitle)
            : ProtoPal.grey;

    return DragTarget<TicketDto>(
      onWillAcceptWithDetails: (details) {
        final ticket = details.data;
        if (_groupBy == 'Status') return ticket.status != colTitle;
        if (_groupBy == 'Priority') return ticket.priority.toLowerCase() != colTitle.toLowerCase();
        if (_groupBy == 'Department') return ticket.department.toLowerCase() != colTitle.toLowerCase();
        return ticket.agent.toLowerCase() != colTitle.toLowerCase();
      },
      onAcceptWithDetails: (details) async {
        final ticket = details.data;
        String description = '';
        if (_groupBy == 'Status') {
          // The web's drag rules, with its messages.
          final error = kanbanMoveError(ticket.status, colTitle);
          if (error != null) {
            _snack(error, err: true);
            return;
          }
          final d = await _askMoveDescription(ticket, colTitle);
          if (d == null || !mounted) return;
          description = d;
        }
        // Optimistic local state update
        setState(() {
          _tickets = _tickets.map((item) {
            if (item.id == ticket.id || item.dbId == ticket.dbId) {
              return TicketDto(
                dbId: item.dbId,
                id: item.id,
                customer: item.customer,
                mobile: item.mobile,
                agent: _groupBy == 'Assignee' ? (colTitle == 'Unassigned' ? '' : colTitle) : item.agent,
                department: _groupBy == 'Department' ? colTitle : item.department,
                subject: item.subject,
                priority: _groupBy == 'Priority' ? colTitle : item.priority,
                status: _groupBy == 'Status' ? colTitle : item.status,
                createdAt: item.createdAt,
                dueAt: item.dueAt,
                isStarred: item.isStarred,
                isSpam: item.isSpam,
                wpriority: item.wpriority,
                rawPriority: item.rawPriority,
                description: item.description,
                company: item.company,
              );
            }
            return item;
          }).toList();
        });
        try {
          if (_groupBy == 'Status') {
            await AppScope.of(context).ticketing.updateTicketStatus(ticket.id, colTitle, description: description, reason: description, mongoId: ticket.dbId);
          } else if (_groupBy == 'Priority') {
            await AppScope.of(context).ticketing.updateTicket(ticket.dbId, {'priority': colTitle});
          } else if (_groupBy == 'Department') {
            await AppScope.of(context).ticketing.updateTicket(ticket.dbId, {'department_field': colTitle});
          } else { // Assignee
            await AppScope.of(context).ticketing.switchTicketAgent(
              ticket.dbId,
              assignedTo: colTitle == 'Unassigned' ? 'Unassigned' : colTitle,
              reason: 'Agent switched via ticket board',
            );
          }
          _snack('Ticket updated successfully');
          _loadAll();
        } catch (e) {
          _snack('Failed to update ticket: $e', err: true);
          _loadAll();
        }
      },
      builder: (context, candidateData, rejectedData) {
        final isOver = candidateData.isNotEmpty;
        // The drop area stays the full height of the board; the visible
        // `.kcol` wraps its cards (at least 200px) as in the prototype.
        return SizedBox(
          width: 250,
          child: LayoutBuilder(builder: (context, box) {
            final maxH = box.maxHeight;
            return Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: math.min(200.0, maxH), maxHeight: maxH),
                child: Container(
                  foregroundDecoration: isOver
                      ? BoxDecoration(borderRadius: BorderRadius.circular(18), border: Border.all(color: AppColors.evaGreen, width: 2))
                      : null,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(18),
                    child: Container(
                      decoration: BoxDecoration(
                        color: isOver ? AppColors.evaGreen50 : AppColors.surface2,
                        border: Border(left: BorderSide(color: pal.$2, width: 4)),
                      ),
                      padding: const EdgeInsets.all(8),
                      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        // `.khead`
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          decoration: BoxDecoration(color: pal.$1, borderRadius: BorderRadius.circular(12)),
                          child: Row(children: [
                            Expanded(child: Text(colTitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.sans(size: 12, weight: FontWeight.w700, color: pal.$2))),
                            const SizedBox(width: 6),
                            ProtoPill('${tickets.length}', pal: (Colors.white, pal.$2)),
                          ]),
                        ),
                        const SizedBox(height: 8),
                        Flexible(
                          child: RefreshIndicator(
                            onRefresh: _loadAll,
                            color: AppColors.evaGreen,
                            child: ListView(
                              shrinkWrap: true,
                              padding: EdgeInsets.zero,
                              physics: const AlwaysScrollableScrollPhysics(),
                              children: tickets.isEmpty
                                  ? [
                                      _TkDashedBox(
                                        radius: 12,
                                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 20),
                                        child: Text('No tickets', textAlign: TextAlign.center, style: AppText.sans(size: 12, weight: FontWeight.w500, color: AppColors.ink3)),
                                      ),
                                    ]
                                  : tickets.map(_kanbanCard).toList(),
                            ),
                          ),
                        ),
                      ]),
                    ),
                  ),
                ),
              ),
            );
          }),
        );
      },
    );
  }

  Widget _kanbanCard(TicketDto t) {
    return LongPressDraggable<TicketDto>(
      data: t,
      feedback: Material(
        color: Colors.transparent,
        child: Opacity(
          opacity: 0.9,
          child: SizedBox(
            width: 230,
            child: _kanbanCardContent(t),
          ),
        ),
      ),
      childWhenDragging: Opacity(
        opacity: 0.4,
        child: _kanbanCardContent(t),
      ),
      child: _kanbanCardContent(t),
    );
  }

  // `.kcard`: white, 14 radius, hairline; id row, customer, pills, due time.
  Widget _kanbanCardContent(TicketDto t) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: AppCard(
          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => TicketDetailScreen(id: t.id, subject: t.subject, agent: t.agent, status: t.status, priority: t.priority))),
          padding: const EdgeInsets.all(10),
          radius: 14,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            // No selection box on the board: bulk update is for Table and Card views.
            Row(children: [
              if (t.isStarred) ...[
                const Icon(Icons.star_outline_rounded, size: 14, color: Color(0xFFF5B829)),
                const SizedBox(width: 6),
              ],
              Expanded(
                child: Text(
                  t.id,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.mono(size: 11.5, weight: FontWeight.w700, color: AppColors.ink),
                ),
              ),
              SizedBox(
                width: 28,
                height: 28,
                child: _TkIconBtn(icon: Icons.more_vert_rounded, size: 14, tooltip: 'Ticket actions', onTap: () => _showTicketActionsSheet(t)),
              ),
            ]),
            const SizedBox(height: 6),
            Row(children: [
              _TkAvatar(initials: _initials(t.customer), size: 28),
              const SizedBox(width: 8),
              Expanded(child: Text(t.customer, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.sans(size: 12, weight: FontWeight.w700, color: AppColors.ink))),
            ]),
            const SizedBox(height: 6),
            Wrap(spacing: 4, runSpacing: 4, children: [
              _pill(t.status, _tkStatusPal(t.status)),
              _pill(t.priority, _tkPrioPal(t.priority)),
            ]),
            const SizedBox(height: 6),
            Row(children: [
              const Icon(Icons.schedule_rounded, size: 14, color: AppColors.ink3),
              const SizedBox(width: 4),
              Expanded(child: Text(_ts(t.dueAt), maxLines: 1, overflow: TextOverflow.ellipsis, style: ProtoText.t3())),
            ]),
          ]),
        ),
      );

  // ── Feedback View ──────────────────────────────────────────────────────────

  Widget _feedbackView() {
    String getVal(Map<String, dynamic> fb, String key) {
      if (fb[key] != null) return fb[key].toString();
      for (final entry in fb.entries) {
        if (entry.key.toLowerCase() == key.toLowerCase() && entry.value != null) {
          return entry.value.toString();
        }
      }
      final nested = fb['response'];
      if (nested is Map) {
        if (nested[key] != null) return nested[key].toString();
        for (final entry in nested.entries) {
          if (entry.key.toLowerCase() == key.toLowerCase() && entry.value != null) {
            return entry.value.toString();
          }
        }
      }
      return '';
    }

    final q = _query.toLowerCase().trim();
    final filtered = q.isEmpty
        ? _feedback
        : _feedback.where((fb) {
            final ticketId = getVal(fb, 'TicketId').toLowerCase();
            final name = getVal(fb, 'name').toLowerCase();
            final mobile = getVal(fb, 'userNumber').toLowerCase();
            final service = getVal(fb, 'service').toLowerCase();
            final desc = getVal(fb, 'customerDescription').toLowerCase();
            return ticketId.contains(q) || name.contains(q) || mobile.contains(q) || service.contains(q) || desc.contains(q);
          }).toList();

    if (filtered.isEmpty) {
      return Align(
        alignment: Alignment.topCenter,
        child: ProtoEmptyState(
          icon: Icons.star_outline_rounded,
          title: q.isEmpty ? 'No feedback responses' : 'No matching feedback found',
        ),
      );
    }

    String fmtDate(dynamic v) {
      if (v == null || v.toString().isEmpty) return '—';
      final d = DateTime.tryParse(v.toString());
      if (d == null) return v.toString();
      return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')} ${d.hour < 12 ? 'AM' : 'PM'}';
    }
    String str(dynamic v) => (v == null || v.toString().trim().isEmpty) ? '—' : v.toString();
    int rating(dynamic v) => (num.tryParse(v?.toString() ?? '') ?? 0).toInt().clamp(0, 5);

    return RefreshIndicator(
      onRefresh: _loadAll,
      color: AppColors.evaGreen,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 30),
        children: [
          Text('All Feedback Responses', style: _tkCardTitle),
          const SizedBox(height: 12),
          for (int i = 0; i < filtered.length; i++) ...[
            AppCard(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  _TkSno(i + 1),
                  Expanded(child: Text(str(getVal(filtered[i], 'TicketId')), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.mono(size: 14, weight: FontWeight.w700, color: AppColors.ink))),
                  // Star rating
                  Row(mainAxisSize: MainAxisSize.min, children: List.generate(5, (j) {
                    final active = j < rating(getVal(filtered[i], 'rating'));
                    return Icon(
                      Icons.star_rounded,
                      size: 14,
                      color: active ? const Color(0xFFF5B829) : const Color(0xFFD2DACF),
                    );
                  })),
                ]),
                const SizedBox(height: 10),
                _fbRow('Responded', fmtDate(getVal(filtered[i], 'respondedTime'))),
                const SizedBox(height: 10),
                _fbRow('User', str(getVal(filtered[i], 'userNumber'))),
                const SizedBox(height: 10),
                _fbRow('Name', str(getVal(filtered[i], 'name'))),
                const SizedBox(height: 10),
                _fbRow('Service', str(getVal(filtered[i], 'service'))),
                const SizedBox(height: 10),
                _fbRow('Description', str(getVal(filtered[i], 'customerDescription')), last: true),
              ]),
            ),
            const SizedBox(height: 12),
          ],
          Text('Total ${filtered.length} feedback responses', style: ProtoText.t3()),
        ],
      ),
    );
  }

  Widget _fbRow(String k, String v, {bool last = false}) => ProtoKV(k, value: v, last: last);

  // ── Bulk Update Tickets Modal ───────────────────────────────────────────────

  void _showBulkUpdateModal() {
    final selectedTickets = _tickets.where((t) => _selected.contains(t.id) || _selected.contains(t.dbId)).toList();
    if (selectedTickets.isEmpty) return;

    // Each number once, as on the web.
    final mobileNumbers = uniqueTicketMobiles(selectedTickets);
    final mobileStr = mobileNumbers.isNotEmpty ? mobileNumbers.join(', ') : '—';
    // The web's choices: Reopened when every ticket is Complete, otherwise
    // In Progress, Awaiting Customer Response or Complete.
    final statusChoices = bulkStatusChoices(selectedTickets);

    String? selStatus;
    String? selPriority;
    String? selDept;
    String? selAgent;
    final descCtrl = TextEditingController();
    bool submitting = false;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) {
          final agentList = selDept == null
              ? _agents
              : _agents.where((a) {
                  final cfg = (a['config'] is Map ? a['config'] : null)?['ticketing'];
                  if (cfg == null) return false;
                  final d = cfg['department'];
                  final ds = cfg['departments'];
                  if (d is String && d == selDept) return true;
                  if (ds is List && ds.contains(selDept)) return true;
                  return false;
                }).toList();

          Widget label(String text) => _tkFieldLabel(text);

          Widget dropdown(String hint, List<String> opts, String? sel, ValueChanged<String?> onChanged) => _TkSelectBox(
                child: DropdownButton<String>(
                  value: sel,
                  hint: Text(hint, style: _tkSelectHint),
                  isExpanded: true,
                  icon: _tkSelectIcon,
                  dropdownColor: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  items: opts.map((o) => DropdownMenuItem(value: o, child: Text(o, style: _tkSelectItem))).toList(),
                  onChanged: onChanged,
                ),
              );

          Widget field(String lbl, Widget child) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [label(lbl), child]);

          return _TkSheet(
            title: 'Bulk Update Tickets',
            tall: true,
            children: [
              // Summary card (`intro`)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.surface2,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: AppColors.line2),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Updating ${selectedTickets.length} tickets', style: AppText.sans(size: 14, weight: FontWeight.w700, color: AppColors.ink)),
                    const SizedBox(height: 4),
                    Text('Mobile Numbers:\n$mobileStr', style: ProtoText.t3()),
                  ],
                ),
              ),

              // Bulk description
              field('Bulk description', TextField(
                controller: descCtrl,
                maxLines: 3,
                style: _tkInputText,
                decoration: _tkInputDeco('Type your response to all selected tickets..'),
              )),

              // Status
              field('Status', dropdown('Select status', statusChoices, selStatus, (v) => setSt(() => selStatus = v))),

              // Priority
              field('Priority', dropdown('Select priority', const ['Low', 'Medium', 'High', 'Critical'], selPriority, (v) => setSt(() => selPriority = v))),

              // Agent Change Section
              Text('Agent Change', style: _tkCardTitle.copyWith(fontSize: 15)),
              field('Department', dropdown('Select department', _departments.isEmpty ? ['Loading...'] : _departments, selDept, (v) {
                setSt(() {
                  selDept = v;
                  selAgent = null;
                });
              })),
              if (selDept != null)
                field('Agent', dropdown(
                  agentList.isEmpty ? 'No agents' : 'Select agent',
                  agentList.map((a) => (a['username'] ?? a['name'] ?? '').toString()).toList(),
                  selAgent,
                  agentList.isEmpty ? (v) {} : (v) => setSt(() => selAgent = v),
                )),

              // Submit (`.btn.primary.block`) and Cancel
              ProtoButton(
                'Apply Updates',
                icon: Icons.check_rounded,
                block: true,
                busy: submitting,
                onTap: submitting ? null : () async {
                  final descText = descCtrl.text.trim();
                  if (selStatus == null && selPriority == null && selDept == null && selAgent == null && descText.isEmpty) {
                    _snack('Please select at least one field to update', err: true);
                    return;
                  }

                  setSt(() => submitting = true);
                  try {
                    await AppScope.of(context).ticketing.bulkUpdateTickets(
                      tickets: selectedTickets,
                      status: selStatus,
                      priority: selPriority,
                      department: selDept,
                      assignedTo: selAgent,
                      description: descText,
                    );
                    if (ctx.mounted) Navigator.of(ctx).pop();
                    _snack('Bulk updated ${selectedTickets.length} tickets successfully!');
                    setState(() {
                      _selectMode = false;
                      _selected.clear();
                    });
                    _loadAll();
                  } catch (_) {
                    _snack('Failed to bulk update tickets', err: true);
                    setSt(() => submitting = false);
                  }
                },
              ),
              ProtoButton.soft('Cancel', block: true, onTap: () => Navigator.of(ctx).pop()),
            ],
          );
        },
      ),
    );
  }

  // ── Create New Ticket Modal ────────────────────────────────────────────────

  bool _openingCreate = false;

  /// Reloads the form's setup first (fields, departments, agents, SLA), so
  /// a field just added in Ticket Form shows up, as on the web.
  Future<void> _openCreate() async {
    setState(() => _openingCreate = true);
    await _loadFormDeps();
    if (!mounted) return;
    setState(() => _openingCreate = false);
    _showCreateModal();
  }

  void _showCreateModal() {
    // form state
    String? selDept;
    String? selAgent;
    String selPriority = '';
    final customerCtrl = TextEditingController();
    final mobileCtrl = TextEditingController();
    final companyCtrl = TextEditingController();
    String countryCode = '+91';
    bool submitting = false;

    // validation states
    String? errDept;
    String? errAgent;
    String? errPriority;
    String? errCustomer;
    String? errMobile;
    final Map<String, String> errCustom = {};

    // As on the web: the form's fields come from Ticket Form Configuration
    // (GET /ticketing/settings/configuration → ticketingFields), those shown
    // in the form, in the configured order. Department, Assign To, Priority,
    // Customer Name, Mobile Number and Company Name come first; then every
    // other field (Description, Subject, Document and any added field).
    final allFields = ticketingFieldsOf(_config);
    final deptField = allFields.where((f) => f['fieldKey'] == 'department_field').firstOrNull;
    final deptLabel = (deptField?['fieldName'] ?? 'Department').toString();
    final deptHint = (deptField?['placeholder'] ?? 'Select department').toString();
    final extraFields = ticketFormExtraFields(allFields);
    String keyOf(Map<String, dynamic> f) => (f['fieldKey'] ?? '').toString();
    String nameOf(Map<String, dynamic> f) => (f['fieldName'] ?? keyOf(f)).toString();
    String typeOf(Map<String, dynamic> f) => (f['fieldType'] ?? 'text').toString().toLowerCase();
    final textCtrls = <String, TextEditingController>{
      for (final f in extraFields)
        if (!const {'select', 'dropdown', 'radio', 'checkbox', 'date', 'document'}.contains(typeOf(f))) keyOf(f): TextEditingController(),
    };
    final choiceValues = <String, String?>{}; // select / dropdown / radio
    final checkValues = <String, Set<String>>{}; // checkbox
    final dateValues = <String, DateTime?>{}; // date
    final docFiles = <String, PlatformFile?>{}; // document (one file each)

    // Departments of the ticketing agents that have an active SLA policy
    // (a non-admin sees only their own); Assign To lists that department's
    // ticketing agents.
    final session = AppScope.of(context).session;
    final formDepartments = createTicketDepartments(_agents, activeSlaDepartments(_slaPolicies), role: session.role, email: session.email);
    List<Map<String, dynamic>> agentsForDept(String? dept) =>
        dept == null || dept.isEmpty ? const [] : ticketAgentsForDepartment(_agents, dept, role: session.role, email: session.email);

    List<Map<String, dynamic>> suggestions = [];
    bool loadingSuggestions = false;
    bool hasFetchedInitial = false;
    bool showSuggestionsOverlay = false;
    String? selCustomerName;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setSt) {
        final agentList = agentsForDept(selDept);

        if (!hasFetchedInitial) {
          hasFetchedInitial = true;
          Future.microtask(() async {
            setSt(() => loadingSuggestions = true);
            try {
              final results = await AppScope.of(context).ticketing.fetchCustomerSuggestions(
                type: 'name',
                value: '',
                department: selDept,
              );
              setSt(() {
                suggestions = results;
                loadingSuggestions = false;
              });
            } catch (_) {
              setSt(() => loadingSuggestions = false);
            }
          });
        }

        // Customer suggestions are loaded and filtered department-wise from the API

        Widget label(String text, {bool required = false}) => _tkFieldLabel(text, required: required);

        Widget errorLabel(String? err) => _tkFieldError(err);

        Widget dropdown(String hint, List<String> opts, String? sel, ValueChanged<String?>? onChanged, {String? error}) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _TkSelectBox(
                  error: error != null,
                  child: DropdownButton<String>(
                    value: sel,
                    hint: Text(hint, style: _tkSelectHint),
                    isExpanded: true,
                    icon: _tkSelectIcon,
                    dropdownColor: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    items: opts.map((o) => DropdownMenuItem(value: o, child: Text(o, style: _tkSelectItem))).toList(),
                    onChanged: onChanged,
                  ),
                ),
                errorLabel(error),
              ],
            );

        Widget textField(
          String hint,
          TextEditingController ctrl, {
          TextInputType? kbd,
          int? maxLines,
          int? maxLen,
          ValueChanged<String>? onChange,
          VoidCallback? onTap,
          String? error,
          List<TextInputFormatter>? inputFormatters,
        }) =>
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: ctrl,
                  keyboardType: kbd,
                  maxLines: maxLines ?? 1,
                  maxLength: maxLen,
                  onChanged: onChange,
                  onTap: onTap,
                  inputFormatters: inputFormatters,
                  style: _tkInputText,
                  decoration: _tkInputDeco(hint, error: error != null).copyWith(
                    suffixIcon: maxLen == null
                        ? null
                        : Padding(
                            padding: const EdgeInsets.only(right: 14),
                            child: Text('${ctrl.text.length}/$maxLen', style: ProtoText.t3()),
                          ),
                    suffixIconConstraints: const BoxConstraints(minWidth: 0, minHeight: 0),
                  ),
                ),
                errorLabel(error),
              ],
            );

        Widget section(String lbl, Widget child, {bool req = false}) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [label(lbl, required: req), child],
            );

        // A configured field, drawn by its type as the web's form does.
        Widget fieldInput(Map<String, dynamic> f) {
          final key = keyOf(f);
          final type = typeOf(f);
          final placeholder = (f['placeholder'] ?? '').toString();
          final err = errCustom[key];
          void changed() => setSt(() => errCustom.remove(key));
          final maxLen = key == 'subject' ? 75 : (f['maxLength'] is num ? (f['maxLength'] as num).toInt() : null);
          switch (type) {
            case 'select':
            case 'dropdown':
            case 'radio':
              return dropdown(
                placeholder.isNotEmpty ? placeholder : 'Select ${nameOf(f).toLowerCase()}',
                ticketFieldOptions(f),
                choiceValues[key],
                (v) => setSt(() { choiceValues[key] = v; errCustom.remove(key); }),
                error: err,
              );
            case 'checkbox':
              final chosen = checkValues.putIfAbsent(key, () => <String>{});
              return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final o in ticketFieldOptions(f))
                    ProtoChip(
                      label: o,
                      selected: chosen.contains(o),
                      onTap: () => setSt(() {
                        chosen.contains(o) ? chosen.remove(o) : chosen.add(o);
                        errCustom.remove(key);
                      }),
                    ),
                ]),
                errorLabel(err),
              ]);
            case 'date':
              final d = dateValues[key];
              String two(int n) => n.toString().padLeft(2, '0');
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                GestureDetector(
                  onTap: () async {
                    final picked = await showDatePicker(context: ctx, initialDate: d ?? DateTime.now(), firstDate: DateTime(2000), lastDate: DateTime(2100));
                    if (picked != null) setSt(() { dateValues[key] = picked; errCustom.remove(key); });
                  },
                  child: _TkSelectBox(
                    error: err != null,
                    child: SizedBox(
                      height: 46,
                      child: Row(children: [
                        Expanded(child: Text(d == null ? (placeholder.isNotEmpty ? placeholder : 'DD/MM/YYYY') : '${two(d.day)}/${two(d.month)}/${d.year}', style: d == null ? _tkSelectHint : _tkSelectItem)),
                        const Icon(Icons.calendar_today_outlined, size: 16, color: AppColors.ink3),
                      ]),
                    ),
                  ),
                ),
                errorLabel(err),
              ]);
            case 'document':
              final file = docFiles[key];
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (file == null)
                  _TkDropzone(
                    onTap: () async {
                      try {
                        final result = await FilePicker.platform.pickFiles(
                          type: FileType.custom,
                          allowedExtensions: const ['jpg', 'jpeg', 'png', 'pdf', 'doc', 'docx', 'txt'],
                        );
                        final picked = result?.files.firstOrNull;
                        if (picked == null) return;
                        if (!const ['jpg', 'jpeg', 'png', 'pdf', 'doc', 'docx', 'txt'].contains((picked.extension ?? '').toLowerCase())) {
                          _snack('Only JPG, PNG, PDF, Word, and text files are allowed!', err: true);
                          return;
                        }
                        setSt(() { docFiles[key] = picked; errCustom.remove(key); });
                      } catch (_) {
                        _snack('Failed to select file', err: true);
                      }
                    },
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(Icons.file_upload_outlined, size: 22, color: AppColors.ink3),
                      const SizedBox(height: 6),
                      Text('Upload File · JPG, PNG, PDF, Word or text', textAlign: TextAlign.center, style: AppText.sans(size: 12.5, weight: FontWeight.w500, color: AppColors.ink3)),
                    ]),
                  )
                else
                  Container(
                    padding: const EdgeInsets.only(left: 12, right: 4, top: 2, bottom: 2),
                    decoration: BoxDecoration(color: AppColors.surface2, borderRadius: BorderRadius.circular(14)),
                    child: Row(children: [
                      const Icon(Icons.insert_drive_file_outlined, size: 16, color: AppColors.ink3),
                      const SizedBox(width: 8),
                      Expanded(child: Text(file.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.sans(size: 12.5, weight: FontWeight.w600, color: AppColors.ink))),
                      Text('${(file.size / 1024).toStringAsFixed(1)} KB', style: ProtoText.t3()),
                      _TkIconBtn(icon: Icons.delete_outline_rounded, color: AppColors.danger, tooltip: 'Remove', onTap: () => setSt(() => docFiles[key] = null)),
                    ]),
                  ),
                errorLabel(err),
              ]);
            case 'textarea':
              return textField(
                placeholder.isNotEmpty ? placeholder : 'Enter ${nameOf(f)}',
                textCtrls[key]!,
                maxLines: f['rows'] is num ? (f['rows'] as num).toInt() : 4,
                maxLen: maxLen,
                onChange: (_) => changed(),
                error: err,
              );
            default: // text, textinput, email, number and anything else
              return textField(
                placeholder.isNotEmpty ? placeholder : 'Enter ${nameOf(f)}',
                textCtrls[key]!,
                kbd: type == 'number' ? TextInputType.number : (type == 'email' ? TextInputType.emailAddress : null),
                maxLen: maxLen,
                onChange: (_) => changed(),
                error: err,
              );
          }
        }

        return _TkSheet(
          title: 'Create New Ticket',
          tall: true,
          children: [
            // Department (label and hint from the department field's setup)
            section(deptLabel, dropdown(
              formDepartments.isEmpty ? 'No departments found' : deptHint, formDepartments, selDept,
              (v) async {
                setSt(() {
                  selDept = v;
                  selAgent = null;
                  selCustomerName = null;
                  customerCtrl.clear();
                  mobileCtrl.clear();
                  companyCtrl.clear();
                  errDept = null;
                  suggestions = [];
                });
                if (v != null && v.isNotEmpty) {
                  setSt(() => loadingSuggestions = true);
                  try {
                    final results = await AppScope.of(context).ticketing.fetchCustomerSuggestions(
                      type: 'name',
                      value: '',
                      department: v,
                    );
                    setSt(() {
                      suggestions = results;
                      loadingSuggestions = false;
                    });
                  } catch (_) {
                    setSt(() => loadingSuggestions = false);
                  }
                }
              },
              error: errDept,
            ), req: true),
            // Assign To — always shown; disabled until a department is chosen.
            section('Assign To', dropdown(
              selDept == null
                  ? 'Select department first'
                  : (agentList.isEmpty ? 'No assignees found for this department' : 'Select assignee'),
              agentList.map(agentUsername).toList(),
              selAgent,
              selDept == null || agentList.isEmpty ? null : (v) => setSt(() { selAgent = v; errAgent = null; }),
              error: errAgent,
            ), req: true),
            // Priority (`type: 'chips'`)
            section('Priority', Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final p in const ['Low', 'Medium', 'High', 'Critical'])
                    ProtoChip(
                      label: p,
                      selected: selPriority == p,
                      onTap: () => setSt(() { selPriority = p; errPriority = null; }),
                    ),
                ]),
                errorLabel(errPriority),
              ],
            ), req: true),
            // Customer Name with Autocomplete Suggestions Overlay (matching Web App)
            section('Customer Name', Builder(builder: (context) {
              final q = customerCtrl.text.toLowerCase().trim();
              final filteredSuggestions = q.isEmpty
                  ? suggestions
                  : suggestions.where((item) {
                      final n = (item['name'] ?? item['customerName'] ?? '').toString().toLowerCase();
                      final m = (item['mobileNumber'] ?? item['fullMobile'] ?? item['mobile'] ?? '').toString().toLowerCase();
                      final c = (item['company'] ?? '').toString().toLowerCase();
                      return n.contains(q) || m.contains(q) || c.contains(q);
                    }).toList();

              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  textField(
                    'Enter customer name',
                    customerCtrl,
                    onChange: (v) async {
                      setSt(() {
                        errCustomer = null;
                        showSuggestionsOverlay = true;
                      });
                      try {
                        final results = await AppScope.of(context).ticketing.fetchCustomerSuggestions(
                          type: 'name',
                          value: v.trim(),
                          department: selDept,
                        );
                        if (ctx.mounted) {
                          setSt(() {
                            suggestions = results;
                          });
                        }
                      } catch (_) {}
                    },
                    onTap: () {
                      if (suggestions.isNotEmpty) {
                        setSt(() => showSuggestionsOverlay = true);
                      }
                    },
                    error: errCustomer,
                  ),
                  if (showSuggestionsOverlay && filteredSuggestions.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Container(
                      constraints: const BoxConstraints(maxHeight: 220),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        boxShadow: const [
                          BoxShadow(color: Color(0x3809180E), blurRadius: 40, offset: Offset(0, 16)),
                          BoxShadow(color: Color(0x0F15231A), spreadRadius: 1),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(16),
                        child: ListView.separated(
                          shrinkWrap: true,
                          padding: const EdgeInsets.all(6),
                          itemCount: filteredSuggestions.length,
                          separatorBuilder: (_, _) => const Divider(height: 1, color: AppColors.line2),
                          itemBuilder: (context, index) {
                            final item = filteredSuggestions[index];
                            final name = (item['name'] ?? item['customerName'] ?? '').toString();
                            final mobileVal = (item['mobileNumber'] ?? item['fullMobile'] ?? item['mobile'] ?? '').toString();
                            final companyVal = (item['company'] ?? '').toString();

                            return Material(
                              color: Colors.transparent,
                              child: InkWell(
                                borderRadius: BorderRadius.circular(10),
                                onTap: () {
                                  setSt(() {
                                    customerCtrl.text = name;
                                    if (mobileVal.isNotEmpty) {
                                      if (mobileVal.startsWith('+91')) {
                                        mobileCtrl.text = mobileVal.substring(3).trim();
                                        countryCode = '+91';
                                      } else if (mobileVal.startsWith('91') && mobileVal.length > 10) {
                                        mobileCtrl.text = mobileVal.substring(2).trim();
                                        countryCode = '+91';
                                      } else {
                                        mobileCtrl.text = mobileVal;
                                      }
                                    } else {
                                      mobileCtrl.text = '';
                                    }
                                    if (companyVal.isNotEmpty) {
                                      companyCtrl.text = companyVal;
                                    } else {
                                      companyCtrl.text = '';
                                    }
                                    errCustomer = null;
                                    errMobile = null;
                                    showSuggestionsOverlay = false;
                                  });
                                },
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        name,
                                        style: AppText.sans(size: 13.5, weight: FontWeight.w600, color: AppColors.ink),
                                      ),
                                      if (mobileVal.isNotEmpty || companyVal.isNotEmpty) ...[
                                        const SizedBox(height: 2),
                                        Row(
                                          children: [
                                            if (mobileVal.isNotEmpty)
                                              Text(mobileVal, style: ProtoText.t3()),
                                            if (mobileVal.isNotEmpty && companyVal.isNotEmpty)
                                              Text('  •  ', style: ProtoText.t3()),
                                            if (companyVal.isNotEmpty)
                                              Expanded(
                                                child: Text(
                                                  companyVal,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: ProtoText.t3(color: AppColors.evaGreenDark),
                                                ),
                                              ),
                                          ],
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ],
                ],
              );
            }), req: true),
            // Mobile Number
            section('Mobile Number', Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  constraints: const BoxConstraints(minHeight: 48),
                  decoration: BoxDecoration(
                    color: errMobile != null ? const Color(0xFFFFF8F5) : Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: errMobile != null ? const Color(0xFFC2410C) : AppColors.line, width: 1.5),
                  ),
                  child: Row(children: [
                    // Country code
                    Container(
                      padding: const EdgeInsets.only(left: 14, right: 8),
                      decoration: const BoxDecoration(border: Border(right: BorderSide(color: AppColors.line))),
                      child: Row(children: [
                        Text(countryCode, style: AppText.sans(size: 14, weight: FontWeight.w700, color: AppColors.ink)),
                        const Icon(Icons.keyboard_arrow_down_rounded, size: 18, color: AppColors.ink3),
                      ]),
                    ),
                    Expanded(child: TextField(
                      controller: mobileCtrl,
                      keyboardType: TextInputType.phone,
                      style: _tkInputText,
                      onChanged: (_) => setSt(() { errMobile = null; }),
                      decoration: InputDecoration(isDense: true, border: InputBorder.none, enabledBorder: InputBorder.none, focusedBorder: InputBorder.none, filled: false, contentPadding: const EdgeInsets.all(14), hintText: 'Enter mobile number', hintStyle: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink3)),
                    )),
                  ]),
                ),
                errorLabel(errMobile),
              ],
            ), req: true),
            // Company Name
            section('Company Name', textField('Enter company name', companyCtrl)),
            // Every other field shown in the form, in the configured order.
            for (final f in extraFields) section(nameOf(f), fieldInput(f), req: f['mandatory'] == true),
            // Submit (`.btn.primary.block`) and Cancel
            ProtoButton(
              'Create Ticket',
              icon: Icons.check_rounded,
              block: true,
              busy: submitting,
              onTap: submitting ? null : () async {
                // validation
                bool hasError = false;
                setSt(() {
                  errDept = selDept == null ? 'Please select ${deptLabel.toLowerCase()}' : null;
                  errAgent = selAgent == null ? 'Please assign to any agent!' : null;
                  errPriority = selPriority.isEmpty ? 'Please select priority' : null;
                  errCustomer = customerCtrl.text.trim().isEmpty ? 'Customer Name is required' : null;

                  final mVal = mobileCtrl.text.trim();
                  if (mVal.isEmpty) {
                    errMobile = 'Mobile number is required';
                  } else if (mVal.length != 10 || int.tryParse(mVal) == null) {
                    errMobile = 'Please enter a valid 10-digit mobile number';
                  } else {
                    errMobile = null;
                  }

                  errCustom.clear();
                  for (final f in extraFields) {
                    if (f['mandatory'] != true) continue;
                    final key = keyOf(f);
                    final type = typeOf(f);
                    final empty = switch (type) {
                      'select' || 'dropdown' || 'radio' => (choiceValues[key] ?? '').isEmpty,
                      'checkbox' => (checkValues[key] ?? const <String>{}).isEmpty,
                      'date' => dateValues[key] == null,
                      'document' => docFiles[key] == null,
                      _ => (textCtrls[key]?.text.trim() ?? '').isEmpty,
                    };
                    if (empty) {
                      final verb = switch (type) {
                        'document' => 'upload',
                        'select' || 'dropdown' || 'radio' || 'checkbox' || 'date' => 'select',
                        _ => 'enter',
                      };
                      errCustom[key] = 'Please $verb ${nameOf(f).toLowerCase()}';
                    }
                  }

                  hasError = errDept != null ||
                      errAgent != null ||
                      errPriority != null ||
                      errCustomer != null ||
                      errMobile != null ||
                      errCustom.isNotEmpty;
                });

                if (hasError) {
                  _snack('Please correct form validation errors', err: true);
                  return;
                }

                setSt(() => submitting = true);
                final repo = AppScope.of(context).ticketing;
                try {
                  // Each field's value under its fieldKey, as the web sends it;
                  // a document is uploaded first and its URL sent.
                  final values = <String, dynamic>{};
                  for (final f in extraFields) {
                    final key = keyOf(f);
                    switch (typeOf(f)) {
                      case 'select':
                      case 'dropdown':
                      case 'radio':
                        if (choiceValues[key] != null) values[key] = choiceValues[key];
                      case 'checkbox':
                        if ((checkValues[key] ?? const <String>{}).isNotEmpty) values[key] = checkValues[key]!.toList();
                      case 'date':
                        if (dateValues[key] != null) values[key] = dateValues[key]!.toUtc().toIso8601String();
                      case 'document':
                        final file = docFiles[key];
                        if (file != null) {
                          final bytes = file.bytes ?? await File(file.path!).readAsBytes();
                          values[key] = await repo.uploadDocument(bytes, file.name);
                        }
                      default:
                        final v = textCtrls[key]?.text.trim() ?? '';
                        if (v.isNotEmpty) values[key] = v;
                    }
                  }

                  final cleanMobile = formatCleanMobileNumber('${countryCode.replaceAll("+", "")}${mobileCtrl.text.trim()}');
                  // As on the web: the backend sends the agent's Business Alert to agentNumber.
                  final agentObj = _agents.where((a) => agentUsername(a) == selAgent).firstOrNull;
                  await repo.createTicket({
                    ...values,
                    'department_field': selDept,
                    'assignedTo': selAgent,
                    if (agentObj?['mobilenumber'] != null) 'agentNumber': agentObj!['mobilenumber'].toString(),
                    if (agentObj?['email'] != null) 'agentEmail': agentObj!['email'].toString(),
                    'priority': selPriority,
                    'customerName': customerCtrl.text.trim(),
                    'mobileNumber': cleanMobile,
                    'companyName': companyCtrl.text.trim(),
                    'dueDate': '',
                  });
                  if (ctx.mounted) Navigator.of(ctx).pop();
                  _snack('Ticket created successfully!');
                  _loadAll();
                } catch (e) {
                  _snack('Failed to create ticket', err: true);
                  setSt(() => submitting = false);
                }
              },
            ),
            ProtoButton.soft('Cancel', block: true, onTap: () => Navigator.of(ctx).pop()),
          ],
        );
      }),
    );
  }
}


// ---------------------------------------------------------------------------
// Settings
// ---------------------------------------------------------------------------

class _SettingsTab extends StatefulWidget {
  final ValueChanged<int>? onTabChanged;
  const _SettingsTab({this.onTabChanged});

  @override
  State<_SettingsTab> createState() => _SettingsTabState();
}

/// The settings cards a search matches: title or description containing the
/// text, any case, each card once (some show under two sections).
List<(IconData, String, String)> ticketSettingsMatching(List<(IconData, String, String)> all, String query) {
  final q = query.trim().toLowerCase();
  final seen = <String>{};
  return [
    for (final it in all)
      if ((it.$2.toLowerCase().contains(q) || it.$3.toLowerCase().contains(q)) && seen.add(it.$2)) it,
  ];
}

class _SettingsTabState extends State<_SettingsTab> {
  final _searchCtrl = TextEditingController();
  String _query = '';

  ValueChanged<int>? get onTabChanged => widget.onTabChanged;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  static const List<(String, List<(IconData, String, String)>)> _sections = [
    ('Recent', [
      (Icons.timer_outlined, 'SLA Policies', 'Set response and resolution time policies'),
      (Icons.bolt_rounded, 'Quick Reply Configuration', 'Set up quick reply templates for faster responses'),
      (Icons.link_rounded, 'Webhook Configuration', 'Configure webhook endpoints for real-time events'),
    ]),
    ('General', [
      (Icons.apartment_rounded, 'Department Configuration', 'Customize Departments and properties'),
      (Icons.description_outlined, 'Ticket Form', 'Customize Flows and properties'),
      (Icons.schedule_rounded, 'Business Hours', 'Set your business hours and working days'),
    ]),
    ('Notification', [
      // The web's card title (its page is still "Notification Configuration").
      (Icons.notifications_none_rounded, 'Alerts Configuration', 'Configure automated notifications for ticket events'),
      (Icons.link_rounded, 'Webhook Configuration', 'Configure webhook endpoints for real-time events'),
    ]),
    ('Communication', [
      (Icons.bolt_rounded, 'Quick Reply Configuration', 'Set up quick reply templates for faster responses'),
      (Icons.videocam_outlined, 'Video Note Configuration', 'Configure video note templates and settings'),
    ]),
    ('Ticket Management', [
      (Icons.timer_outlined, 'SLA Policies', 'Set response and resolution time policies'),
    ]),
  ];

  @override
  Widget build(BuildContext context) {
    final searching = _query.trim().isNotEmpty;
    final results = searching ? ticketSettingsMatching([for (final s in _sections) ...s.$2], _query) : const <(IconData, String, String)>[];
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 9, 16, 30),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        ProtoSearchBox(
          controller: _searchCtrl,
          hint: 'Search settings',
          onChanged: (v) => setState(() => _query = v),
          trailing: searching
              ? GestureDetector(
                  onTap: () => setState(() {
                    _searchCtrl.clear();
                    _query = '';
                  }),
                  child: const Icon(Icons.close_rounded, size: 18, color: AppColors.ink3),
                )
              : null,
        ),
        if (searching)
          results.isEmpty
              ? Padding(
                  padding: const EdgeInsets.only(top: 40),
                  child: ProtoEmptyState(icon: Icons.search_off_rounded, title: 'No settings found for "$_query"'),
                )
              : _section(context, 'Search Results', results)
        else
          for (final s in _sections) _section(context, s.$1, s.$2),
      ],
    );
  }

  Widget _tileBody(BuildContext context, (IconData, String, String) it, {required VoidCallback? onTap}) => AppCard(
        padding: const EdgeInsets.all(14),
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ProtoTile(it.$1, size: 38, pal: (AppColors.evaGreen50, AppColors.evaGreen)),
            const SizedBox(height: 8),
            Text(it.$2, style: AppText.sans(size: 13, weight: FontWeight.w700, color: AppColors.ink, height: 1.3)),
            const SizedBox(height: 8),
            Text(it.$3, style: AppText.sans(size: 11, weight: FontWeight.w500, color: AppColors.evaGreenDark, height: 1.35)),
          ],
        ),
      );

  Widget _section(BuildContext context, String title, List<(IconData, String, String)> items) {
    // Business Hours is "Coming Soon" on the web: faded, a ribbon, no tap.
    bool comingSoon((IconData, String, String) it) => it.$2 == 'Business Hours';
    Widget ribbon() => Positioned(
          top: 14,
          right: -34,
          child: Transform.rotate(
            angle: 0.785398,
            child: Container(
              width: 130,
              padding: const EdgeInsets.symmetric(vertical: 3),
              alignment: Alignment.center,
              decoration: const BoxDecoration(gradient: LinearGradient(colors: [Color(0xFF36C070), Color(0xFF43AD22)])),
              child: Text('COMING SOON', style: AppText.sans(size: 8.5, weight: FontWeight.w800, color: Colors.white, letterSpacing: 0.8)),
            ),
          ),
        );
    Widget tile((IconData, String, String) it) => comingSoon(it)
        ? ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: Stack(fit: StackFit.passthrough, children: [
              Opacity(opacity: 0.55, child: IgnorePointer(child: _tileBody(context, it, onTap: null))),
              ribbon(),
            ]),
          )
        : _tileBody(context, it, onTap: () async {
            final Widget screen = switch (it.$2) {
              'SLA Policies' => const SlaPoliciesScreen(),
              'Business Hours' => const BusinessHoursScreen(),
              'Department Configuration' => const DepartmentsScreen(),
              'Ticket Form' => const TicketFormScreen(),
              'Webhook Configuration' => const WebhookScreen(),
              'Quick Reply Configuration' => const QuickRepliesScreen(),
              'Video Note Configuration' => const VideoNotesScreen(),
              'Alerts Configuration' => const NotificationConfigScreen(),
              _ => _TicketSettingDetail(title: it.$2, subtitle: it.$3, icon: it.$1),
            };
            final res = await Navigator.of(context).push<int>(MaterialPageRoute(builder: (_) => screen));
            if (res != null && onTabChanged != null) {
              onTabChanged!(res);
            }
          });

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(0, 14, 0, 14),
          child: Text(title.toUpperCase(), style: AppText.sans(size: 11, weight: FontWeight.w800, color: AppColors.ink3, letterSpacing: 0.5)),
        ),
        // `.grid2`: two equal columns, 12px gaps; a row's cards share a height.
        for (var r = 0; r < items.length; r += 2) ...[
          if (r > 0) const SizedBox(height: 12),
          IntrinsicHeight(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Expanded(child: tile(items[r])),
              const SizedBox(width: 12),
              Expanded(child: r + 1 < items.length ? tile(items[r + 1]) : const SizedBox.shrink()),
            ]),
          ),
        ],
      ],
    );
  }
}

/// Generic ticketing-settings sub-screen (SLA, Departments, Business Hours, etc.)
/// with a back bar and an editable list — mirrors the design's settings detail.
class _TicketSettingDetail extends StatefulWidget {
  final String title, subtitle;
  final IconData icon;
  const _TicketSettingDetail({required this.title, required this.subtitle, required this.icon});
  @override
  State<_TicketSettingDetail> createState() => _TicketSettingDetailState();
}

class _TicketSettingDetailState extends State<_TicketSettingDetail> {
  late final List<String> _items = switch (widget.title) {
    'SLA Policies' => ['Critical · FR 1h · Res 8h', 'High · FR 4h · Res 24h', 'Medium · FR 8h · Res 48h', 'Low · FR 24h · Res 72h'],
    'Department Configuration' => ['Support L1 · 3 agents', 'Finance · 2 agents', 'Operations · 1 agent'],
    'Business Hours' => ['Mon–Fri · 9:00 – 18:00', 'Sat · 10:00 – 14:00', 'Sun · Closed'],
    'Quick Reply Configuration' => ['Thanks for reaching out!', 'We are looking into this.', 'Your ticket has been resolved.'],
    'Video Note Configuration' => ['Welcome walkthrough', 'How-to: track your order'],
    'Notification Configuration' => ['New ticket → agent', 'SLA breach → manager', 'Resolved → customer'],
    'Ticket Form' => ['Subject (required)', 'Customer (required)', 'Department', 'Priority', 'Description'],
    _ => ['Endpoint URL', 'Events', 'Secret'],
  };

  void _snack(String m) => appToast(context, m);

  Future<void> _add() async {
    final c = TextEditingController();
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: Text('Add to ${widget.title}', style: AppText.display(size: 19, weight: FontWeight.w700, letterSpacing: -0.4, color: AppColors.ink)),
        content: TextField(controller: c, autofocus: true, style: _tkInputText, decoration: _tkInputDeco('')),
        actions: [
          ProtoButton.soft('Cancel', small: true, onTap: () => Navigator.of(ctx).pop()),
          ProtoButton('Add', small: true, onTap: () => Navigator.of(ctx).pop(c.text)),
        ],
      ),
    );
    if (v != null && v.trim().isNotEmpty) setState(() => _items.add(v.trim()));
  }
  @override
  Widget build(BuildContext context) {
    return _TkSubPage(
      title: widget.title,
      onBack: () => Navigator.of(context).pop(),
      onTab: (i) {
        if (i != 2) {
          Navigator.of(context).pop();
        }
      },
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 30),
        children: [
          Row(children: [
            ProtoTile(widget.icon, size: 38, pal: (AppColors.evaGreen50, AppColors.evaGreen)),
            const SizedBox(width: 12),
            Expanded(child: Text(widget.subtitle, maxLines: 2, overflow: TextOverflow.ellipsis, style: ProtoText.t2())),
          ]),
          const SizedBox(height: 12),
          AppCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < _items.length; i++)
                  Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: AppColors.surface2, borderRadius: BorderRadius.circular(16)),
                    child: Row(children: [
                      Expanded(child: Text(_items[i], style: AppText.sans(size: 13.5, weight: FontWeight.w600, color: AppColors.ink))),
                      _TkIconBtn(icon: Icons.delete_outline_rounded, size: 18, tooltip: 'Delete', onTap: () => setState(() => _items.removeAt(i))),
                    ]),
                  ),
                const SizedBox(height: 6),
                Row(children: [
                  Expanded(child: ProtoButton.outline('Add', icon: Icons.add_rounded, block: true, onTap: _add)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: ProtoButton('Save', block: true, onTap: () {
                      _snack('${widget.title} saved');
                      Navigator.of(context).pop();
                    }),
                  ),
                ]),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Prototype building blocks used only by this screen
// ---------------------------------------------------------------------------

/// Card headings: the heading font, 16px bold.
TextStyle get _tkCardTitle => AppText.display(size: 16, weight: FontWeight.w700, letterSpacing: -0.3, color: AppColors.ink);

/// `TSTP`: ticket status pills (background, foreground).
(Color, Color) _tkStatusPal(String s) {
  final l = s.toLowerCase().trim();
  if (l == 'pending') return (const Color(0xFFFBF1D8), const Color(0xFF8A5A00));
  if (l == 'assigned') return (const Color(0xFFF1ECFB), const Color(0xFF5B3FA8));
  if (l == 'in progress' || l == 'inprogress') return (const Color(0xFFF5EBE0), const Color(0xFF7A4A1D));
  if (l == 'awaiting' || l == 'awaiting customer response') return (const Color(0xFFE5EEFD), const Color(0xFF1D4FB8));
  if (l == 'complete' || l == 'completed' || l == 'resolved') return (const Color(0xFFF1FBE7), const Color(0xFF44A019));
  if (l == 'reopened') return (const Color(0xFFF3E8FF), const Color(0xFF7E22CE));
  return ProtoPal.grey;
}

/// `TPRI`: Critical red, High orange, Medium blue, Low green.
(Color, Color) _tkPrioPal(String p) => switch (p.toLowerCase()) {
      'critical' => ProtoPal.red,
      'high' => ProtoPal.orange,
      'medium' => ProtoPal.blue,
      _ => ProtoPal.green,
    };

/// `.progress` (6px): a paper track with a rounded fill.
class _TkProgress extends StatelessWidget {
  final double value;
  final Color color;
  const _TkProgress({required this.value, this.color = AppColors.evaGreen});

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(999),
      child: SizedBox(
        height: 6,
        width: double.infinity,
        child: Stack(children: [
          const Positioned.fill(child: ColoredBox(color: AppColors.surface3)),
          FractionallySizedBox(
            widthFactor: value.isNaN ? 0 : value.clamp(0.0, 1.0),
            heightFactor: 1,
            child: DecoratedBox(decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(999))),
          ),
        ]),
      ),
    );
  }
}

/// `.ibtn`: a 36px round, borderless icon button in the muted colour.
class _TkIconBtn extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onTap;
  final double size;
  final Color color;
  final String? tooltip;
  const _TkIconBtn({required this.icon, this.onTap, this.size = 16, this.color = AppColors.ink3, this.tooltip});

  @override
  Widget build(BuildContext context) {
    final btn = Material(
      color: Colors.transparent,
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(width: 36, height: 36, child: Icon(icon, size: size, color: color)),
      ),
    );
    return tooltip == null ? btn : Tooltip(message: tooltip!, child: btn);
  }
}

/// `.xbtn` look (40px white square, hairline) — the tap is handled by the parent.
class _TkXBtn extends StatelessWidget {
  final IconData icon;
  const _TkXBtn({required this.icon});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 40,
      height: 40,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: AppColors.line)),
      child: Icon(icon, size: 18, color: AppColors.ink2),
    );
  }
}

/// `.pmi`: a popup-menu row — optional icon, label, green tick when chosen.
PopupMenuItem<T> _tkMenuItem<T>(T value, String label, {bool checked = false, IconData? icon}) => PopupMenuItem<T>(
      value: value,
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(children: [
        if (icon != null) ...[Icon(icon, size: 18, color: AppColors.ink), const SizedBox(width: 10)],
        Expanded(child: Text(label, style: AppText.sans(size: 13.5, weight: FontWeight.w600, color: AppColors.ink))),
        if (checked) ...[const SizedBox(width: 10), const Icon(Icons.check_rounded, size: 16, color: AppColors.evaGreen)],
      ]),
    );

/// `donut()`: a 120px ring (inner 58%), no gaps.
class _TkDonut extends StatelessWidget {
  final List<(double, Color)> parts;
  const _TkDonut({required this.parts});

  @override
  Widget build(BuildContext context) => SizedBox(width: 120, height: 120, child: CustomPaint(painter: _TkDonutPainter(parts)));
}

class _TkDonutPainter extends CustomPainter {
  final List<(double, Color)> parts;
  _TkDonutPainter(this.parts);

  @override
  void paint(Canvas canvas, Size size) {
    final total = parts.fold<double>(0, (a, p) => a + p.$1);
    if (total <= 0) return;
    final thickness = size.width / 2 * 0.42;
    final rect = Rect.fromLTWH(thickness / 2, thickness / 2, size.width - thickness, size.height - thickness);
    var start = -math.pi / 2;
    for (final p in parts) {
      final sweep = p.$1 / total * 2 * math.pi;
      canvas.drawArc(rect, start, sweep, false, Paint()
        ..color = p.$2
        ..style = PaintingStyle.stroke
        ..strokeWidth = thickness);
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(covariant _TkDonutPainter old) => old.parts != parts;
}

/// `avatar()`: initials on a paper circle in the heading font.
class _TkAvatar extends StatelessWidget {
  final String initials;
  final double size;
  const _TkAvatar({required this.initials, this.size = 46});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: const BoxDecoration(color: AppColors.surface3, shape: BoxShape.circle),
      child: initials.isEmpty
          ? Icon(Icons.person_outline_rounded, size: size * 0.48, color: AppColors.ink)
          : Text(initials, maxLines: 1, style: AppText.display(size: (size * 0.36).roundToDouble() - 1, weight: FontWeight.w700, color: AppColors.ink)),
    );
  }
}

/// `.check`: a 22px rounded box; green with a white tick when on.
class _TkCheck extends StatelessWidget {
  final bool on;
  final double size = 22;
  const _TkCheck({required this.on});

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: on ? AppColors.evaGreen : Colors.white,
        borderRadius: BorderRadius.circular(size * 0.32),
        border: Border.all(color: on ? AppColors.evaGreen : const Color(0xFFC9C4B5), width: 2),
      ),
      child: on ? Icon(Icons.check_rounded, size: size * 0.64, color: Colors.white) : null,
    );
  }
}

/// `lineTabs` below the main tabs: heading font 14px, muted until active,
/// a short green bar under the active one.
class _TkLineTabs extends StatelessWidget {
  final List<String> tabs;
  final int selected;
  final ValueChanged<int> onChanged;
  final double top;
  const _TkLineTabs({required this.tabs, required this.selected, required this.onChanged, this.top = 6});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 18),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (var i = 0; i < tabs.length; i++)
              GestureDetector(
                onTap: () => onChanged(i),
                behavior: HitTestBehavior.opaque,
                child: Padding(
                  padding: EdgeInsets.only(right: i == tabs.length - 1 ? 0 : 18),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(height: top),
                      AnimatedDefaultTextStyle(
                        duration: const Duration(milliseconds: 200),
                        style: AppText.display(size: 14, weight: FontWeight.w600, letterSpacing: -0.2, color: i == selected ? AppColors.ink : AppColors.ink4),
                        child: Text(tabs[i], maxLines: 1),
                      ),
                      const SizedBox(height: 6),
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 250),
                        curve: Curves.easeOut,
                        height: 3,
                        width: i == selected ? 28 : 0,
                        decoration: BoxDecoration(color: AppColors.evaGreen, borderRadius: BorderRadius.circular(3)),
                      ),
                      const SizedBox(height: 3),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// `.bsheet`: white, 28 top radius, grab handle, title + close square, and a
/// scrolling body (20px sides, 14px gaps).
class _TkSheet extends StatelessWidget {
  final String title;
  final String? subtitle;
  final List<Widget> children;
  final bool tall;
  const _TkSheet({required this.title, required this.children, this.subtitle, this.tall = false});

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    return Container(
      height: tall ? mq.size.height * 0.88 : null,
      constraints: BoxConstraints(maxHeight: mq.size.height * 0.88),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        boxShadow: [BoxShadow(color: Color(0x3309180E), blurRadius: 40, offset: Offset(0, -12))],
      ),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const ProtoSheetHandle(),
        ProtoSheetHeader(title),
        if (subtitle != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
            child: Text(subtitle!, maxLines: 2, overflow: TextOverflow.ellipsis, style: ProtoText.t3()),
          ),
        Flexible(
          fit: tall ? FlexFit.tight : FlexFit.loose,
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(20, 12, 20, 28 + mq.viewInsets.bottom + mq.padding.bottom),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (var i = 0; i < children.length; i++) ...[if (i > 0) const SizedBox(height: 14), children[i]],
            ]),
          ),
        ),
      ]),
    );
  }
}

/// `.field>span`: 12px bold label with a red asterisk when required.
Widget _tkFieldLabel(String text, {bool required = false}) => Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text.rich(TextSpan(children: [
        TextSpan(text: text, style: AppText.sans(size: 12, weight: FontWeight.w700, color: AppColors.ink2)),
        if (required) TextSpan(text: ' *', style: AppText.sans(size: 12, weight: FontWeight.w700, color: AppColors.danger)),
      ])),
    );

/// `.input`: white, 14 radius, 1.5px hairline (green when focused, rust on error).
InputDecoration _tkInputDeco(String hint, {bool error = false, bool dense = false, bool counter = false}) {
  OutlineInputBorder b(Color c) => OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: c, width: 1.5));
  return InputDecoration(
    isDense: true,
    hintText: hint,
    hintStyle: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink3),
    filled: true,
    fillColor: error ? const Color(0xFFFFF8F5) : Colors.white,
    counterText: counter ? null : '',
    counterStyle: AppText.sans(size: 11, weight: FontWeight.w500, color: AppColors.ink3),
    contentPadding: EdgeInsets.symmetric(horizontal: 14, vertical: dense ? 11 : 14),
    border: b(error ? const Color(0xFFC2410C) : AppColors.line),
    enabledBorder: b(error ? const Color(0xFFC2410C) : AppColors.line),
    disabledBorder: b(AppColors.line),
    focusedBorder: b(error ? const Color(0xFFC2410C) : AppColors.evaGreen),
  );
}

TextStyle get _tkInputText => AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink);

/// `.err` under a field.
Widget _tkFieldError(String? err) {
  if (err == null) return const SizedBox.shrink();
  return Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Text(err, style: AppText.sans(size: 11.5, weight: FontWeight.w600, color: const Color(0xFFC2410C))),
  );
}

/// A `select.input` look around a [DropdownButton]: 48px, 14 radius,
/// 1.5px hairline and the chevron on the right.
class _TkSelectBox extends StatelessWidget {
  final Widget child;
  final bool error;
  final bool highlight;
  const _TkSelectBox({required this.child, this.error = false, this.highlight = false});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 48,
      padding: const EdgeInsets.only(left: 14, right: 10),
      alignment: Alignment.centerLeft,
      decoration: BoxDecoration(
        color: error ? const Color(0xFFFFF8F5) : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: error ? const Color(0xFFC2410C) : (highlight ? AppColors.evaGreen : AppColors.line), width: 1.5),
      ),
      child: DropdownButtonHideUnderline(child: child),
    );
  }
}

const _tkSelectIcon = Icon(Icons.keyboard_arrow_down_rounded, size: 20, color: AppColors.ink3);
TextStyle get _tkSelectHint => AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink);
TextStyle get _tkSelectItem => AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink);

/// `.dlg`: a centred white card (24 radius, 22 padding).
class _TkDialog extends StatelessWidget {
  final String title;
  final List<Widget> children;
  const _TkDialog({required this.title, required this.children});

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 340),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(22),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: AppText.display(size: 19, weight: FontWeight.w700, letterSpacing: -0.4, color: AppColors.ink)),
            for (final c in children) ...[const SizedBox(height: 12), c],
          ]),
        ),
      ),
    );
  }
}

/// A Ticketing › Settings sub-page: the header with a back arrow and the
/// page title, and the sheet with the Dashboard / Tickets / Settings tabs.
class _TkSubPage extends StatelessWidget {
  final String title;
  final VoidCallback onBack;
  final ValueChanged<int> onTab;
  final Widget child;
  const _TkSubPage({required this.title, required this.onBack, required this.onTab, required this.child});

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    return Scaffold(
      backgroundColor: AppColors.surface2,
      body: Column(children: [
        GreenHeaderBar(
          title: title,
          headerArt: HeaderArtKind.ticketing,
          leading: GlassIconButton(icon: Icons.arrow_back_rounded, tooltip: 'Back', onTap: onBack),
        ),
        Expanded(
          child: Transform.translate(
            offset: const Offset(0, -22),
            child: Container(
              decoration: const BoxDecoration(
                color: AppColors.surface2,
                borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
              ),
              clipBehavior: Clip.antiAlias,
              child: MediaQuery(
                data: mq.copyWith(padding: mq.padding.copyWith(top: 0)),
                child: Padding(
                  padding: const EdgeInsets.only(top: 18),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    AppTabBar(tabs: const ['Dashboard', 'Tickets', 'Settings'], selected: 2, onChanged: onTab),
                    Expanded(child: child),
                  ]),
                ),
              ),
            ),
          ),
        ),
      ]),
    );
  }
}

/// `.sno`: a 26px paper badge with a bold serial number.
class _TkSno extends StatelessWidget {
  final int n;
  const _TkSno(this.n);

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minWidth: 26),
      height: 26,
      margin: const EdgeInsets.only(right: 8),
      padding: const EdgeInsets.symmetric(horizontal: 6),
      alignment: Alignment.center,
      decoration: BoxDecoration(color: AppColors.surface3, borderRadius: BorderRadius.circular(999)),
      child: Text('$n', style: AppText.sans(size: 11, weight: FontWeight.w800, color: AppColors.ink)),
    );
  }
}

/// A box with a 1.5px dashed #C9D2C6 outline on the page colour
/// (`.kempty`, `.dropzone`).
class _TkDashedBox extends StatelessWidget {
  final Widget child;
  final double radius;
  final EdgeInsetsGeometry padding;
  final double? minHeight;
  const _TkDashedBox({required this.child, this.radius = 16, this.padding = const EdgeInsets.all(12), this.minHeight});

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      foregroundPainter: _TkDashPainter(radius),
      child: Container(
        constraints: BoxConstraints(minHeight: minHeight ?? 0),
        padding: padding,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: AppColors.surface2, borderRadius: BorderRadius.circular(radius)),
        child: child,
      ),
    );
  }
}

class _TkDashPainter extends CustomPainter {
  final double radius;
  _TkDashPainter(this.radius);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFFC9D2C6)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    final path = Path()..addRRect(RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)).deflate(0.75));
    for (final m in path.computeMetrics()) {
      var d = 0.0;
      while (d < m.length) {
        canvas.drawPath(m.extractPath(d, math.min(d + 5, m.length)), paint);
        d += 9;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _TkDashPainter old) => old.radius != radius;
}

/// `.dropzone`: an 84px dashed box that opens the file picker.
class _TkDropzone extends StatelessWidget {
  final VoidCallback onTap;
  final Widget child;
  const _TkDropzone({required this.onTap, required this.child});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: _TkDashedBox(minHeight: 84, child: child),
      ),
    );
  }
}
