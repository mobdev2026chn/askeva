import 'dart:convert';
import 'package:open_filex/open_filex.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../api/app_scope.dart';
import '../api/compose_retrigger.dart';
import '../api/reports_repository.dart';
import '../shell/app_nav.dart';
import '../shell/nav_access.dart';
import '../theme/app_assets.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import '../widgets/broadcast_message_preview.dart';
import '../widgets/common.dart';
import '../widgets/dashboard_sheets.dart' show appToast, showAppSheet;
import '../widgets/date_range_sheet.dart';
import '../widgets/media_viewer.dart' show saveBytesToDownloads;
import '../widgets/proto_ui.dart';
import '../widgets/skeleton.dart';
import '../widgets/trend_chart.dart';
import 'compose_screen.dart' show kComposeRetrigger;

class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key});

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  late int _activeTab; // 0 = Broadcast Logs, 1 = API Logs, 2 = Schedule Logs
  int _scheduleSubTab = 0; // 0 = Schedule Reports, 1 = Schedule Logs

  // Date Range state: the picked range, or null for the default below.
  DateTimeRange? _dateRange;

  /// What the reports show: the picked range, else my.askeva.io's default of
  /// the last 7 days (today − 7 through today), for the chart and the lists.
  DateTimeRange get _effectiveRange {
    if (_dateRange != null) return _dateRange!;
    final today = DateUtils.dateOnly(DateTime.now());
    return DateTimeRange(start: today.subtract(const Duration(days: 7)), end: today);
  }

  // Data states
  bool _loading = true;
  List<BroadcastChartPoint> _chartPoints = [];
  List<BroadcastCampaign> _broadcastCampaigns = [];
  List<BroadcastCampaign> _apiCampaigns = [];
  List<BroadcastCampaign> _scheduleCampaigns = [];
  List<ScheduleLogItem> _scheduleLogs = [];

  // Detail view state for API Logs / Campaign detail view
  BroadcastCampaign? _selectedCampaign;
  String _selectedCampaignTab = 'Broadcast';
  List<CampaignDetailRecord> _campaignDetails = [];
  bool _loadingDetails = false;
  bool _downloadingReport = false;
  String _searchQuery = '';

  // Pagination state
  int _currentPage = 1;
  int _pageSize = 10;
  final ScrollController _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _activeTab = kReportsSelectedTab.value;
    kReportsSelectedTab.addListener(_onTabNotifierChange);
    _loadData();
  }

  @override
  void dispose() {
    kReportsSelectedTab.removeListener(_onTabNotifierChange);
    _scrollController.dispose();
    super.dispose();
  }

  /// Single source of truth for the active tab's label, used by both the
  /// green app-bar title and the in-page breadcrumb so they always match.
  String get _tabLabel {
    if (_selectedCampaign != null) return _selectedCampaignTab;
    if (_activeTab == 0) return 'Broadcast';
    if (_activeTab == 1) return 'API Logs';
    return _scheduleSubTab == 0 ? 'Schedule Reports' : 'Schedule Logs';
  }

  void _onTabNotifierChange() {
    if (mounted && _activeTab != kReportsSelectedTab.value) {
      setState(() {
        _activeTab = kReportsSelectedTab.value;
        _selectedCampaign = null;
        _searchQuery = '';
        _currentPage = 1;
      });
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(0.0);
      }
      _loadData();
    }
  }

  Future<void> _loadData() async {
    setState(() => _loading = true);
    final repo = AppScope.of(context).reports;

    try {
      final range = _effectiveRange;
      final startDate = range.start;
      final endDate = range.end;

      if (_activeTab == 0) {
        final res = await Future.wait([
          repo.fetchBroadcastChartData(startDate: startDate, endDate: endDate),
          repo.fetchBroadcastCampaigns(startDate: startDate, endDate: endDate),
        ]);
        if (mounted) {
          setState(() {
            _chartPoints = res[0] as List<BroadcastChartPoint>;
            _broadcastCampaigns = res[1] as List<BroadcastCampaign>;
          });
        }
      } else if (_activeTab == 1) {
        final res = await Future.wait([
          repo.fetchApiBroadcastChartData(startDate: startDate, endDate: endDate),
          repo.fetchApiLogsCampaigns(startDate: startDate, endDate: endDate),
        ]);
        if (mounted) {
          setState(() {
            _chartPoints = res[0] as List<BroadcastChartPoint>;
            _apiCampaigns = res[1] as List<BroadcastCampaign>;
          });
        }
      } else if (_activeTab == 2) {
        final res = await Future.wait([
          repo.fetchScheduleChartData(startDate: startDate, endDate: endDate),
          repo.fetchScheduleCampaigns(),
          repo.fetchScheduleLogs(),
        ]);
        if (mounted) {
          setState(() {
            _chartPoints = res[0] as List<BroadcastChartPoint>;
            _scheduleCampaigns = res[1] as List<BroadcastCampaign>;
            _scheduleLogs = res[2] as List<ScheduleLogItem>;
          });
        }
      }
    } catch (e) {
      if (mounted) appToast(context, 'Failed to load report data: $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _selectDateRange() async {
    final picked = await showAppDateRangePicker(
      context,
      initialRange: _dateRange,
      firstDate: DateTime(2024, 1, 1),
      lastDate: DateTime.now(),
    );

    if (picked != null && mounted) {
      setState(() {
        _dateRange = picked;
        _currentPage = 1;
      });
      _loadData();
    }
  }

  Future<void> _downloadReport() async {
    if (_downloadingReport) return;
    final repo = AppScope.of(context).reports;
    final now = DateTime.now();
    final isoStamp = now.toIso8601String().split('.').first.replaceAll(':', '-');

    // Detail view: the per-contact log of the open campaign (paginated in full),
    // formatted identically to the web app's report export.
    final campaign = _selectedCampaign;
    if (campaign != null) {
      setState(() => _downloadingReport = true);
      try {
        final safeName = campaign.campaignName.replaceAll(RegExp(r'[^\w-]+'), '_');
        // Same file as the web's Download Report: the server's CSV (with the
        // Reply column). The CSV built here is only a fallback.
        final serverCsv = await repo.fetchServerCampaignReportCsv(campaign);
        if (!mounted) return;
        if (serverCsv != null) {
          await _saveCsv(serverCsv, '${safeName}_Report-$isoStamp.csv');
          return;
        }
        var details = _campaignDetails;
        if (details.isEmpty || campaign.submitted > details.length) {
          final full = await repo.fetchAllCampaignDetails(campaign.id, campaignName: campaign.campaignName);
          if (full.isNotEmpty) details = full;
        }
        if (!mounted) return;
        if (details.isEmpty) {
          appToast(context, 'No log records available to download.');
          return;
        }
        await _saveCsv(
          repo.generateDetailCsvReport(details, campaign: campaign),
          '${safeName}_Report-$isoStamp.csv',
        );
      } finally {
        if (mounted) setState(() => _downloadingReport = false);
      }
      return;
    }

    final currentList = _activeTab == 0
        ? _broadcastCampaigns
        : (_activeTab == 1 ? _apiCampaigns : _scheduleCampaigns);
    final targetCampaigns = filterCampaignsByDateRange(currentList, _effectiveRange);
    if (targetCampaigns.isEmpty) {
      appToast(
        context,
        _dateRange != null
            ? 'No campaign records available in the selected date range.'
            : 'No campaign records available for the last 7 days.',
      );
      return;
    }

    setState(() => _downloadingReport = true);
    appToast(
      context,
      'Preparing report for ${targetCampaigns.length} campaign${targetCampaigns.length == 1 ? '' : 's'}...',
    );

    try {
      final prefix = _activeTab == 0
          ? 'BroadcastReport'
          : (_activeTab == 1 ? 'APIReport' : 'ScheduleReport');
      // The web's report, built by the server (with the Reply column).
      final range = _effectiveRange;
      final serverCsv = await repo.fetchServerOverallReportCsv(
        tab: _activeTab,
        campaigns: targetCampaigns,
        start: range.start,
        end: range.end,
      );
      if (!mounted) return;
      if (serverCsv != null) {
        await _saveCsv(serverCsv, '$prefix-$isoStamp.csv');
        return;
      }

      final entries = await repo.fetchOverallReportEntries(targetCampaigns);
      if (!mounted) return;
      if (entries.isNotEmpty) {
        await _saveCsv(repo.generateOverallCsvReport(entries), '$prefix-$isoStamp.csv');
      } else {
        await _saveCsv(repo.generateCsvReport(targetCampaigns), '$prefix-$isoStamp.csv');
      }
    } catch (e) {
      if (mounted) appToast(context, 'Failed to download report: $e', isError: true);
    } finally {
      if (mounted) setState(() => _downloadingReport = false);
    }
  }

  Future<void> _saveCsv(String csvContent, String fileName) async {
    try {
      // Same saver as the app's other downloads: Downloads when the phone
      // allows it, otherwise the app's own folder. The BOM lets Excel read
      // the file as UTF-8.
      final saved = await saveBytesToDownloads(utf8.encode(csvContent.startsWith('\uFEFF') ? csvContent : '\uFEFF$csvContent'), fileName);
      if (mounted) {
        appToast(context, 'Report saved to ${saved.place}: ${saved.file.uri.pathSegments.last}', isSuccess: true);
        await OpenFilex.open(saved.file.path);
      }
    } catch (e) {
      if (mounted) {
        appToast(context, 'Failed to save CSV report: $e');
      }
    }
  }

  void _openCampaignDetails(BroadcastCampaign campaign, [String? sourceTab]) async {
    setState(() {
      _selectedCampaign = campaign;
      _selectedCampaignTab = sourceTab ??
          (_activeTab == 0
              ? 'Broadcast'
              : (_activeTab == 1
                  ? 'API Logs'
                  : (_scheduleSubTab == 0 ? 'Schedule Reports' : 'Schedule Logs')));
      _loadingDetails = true;
      _searchQuery = '';
    });

    final repo = AppScope.of(context).reports;
    final details = await repo.fetchCampaignDetails(campaign.id, campaign.campaignName);

    if (mounted) {
      setState(() {
        _campaignDetails = details;
        _loadingDetails = false;
      });
    }
  }

  /// Campaign whose Trigger request is in flight.
  String? _triggeringId;

  /// Trigger: asks the server for the campaign's contacts with that status
  /// (POST /users/triggerStatus) and opens Compose Message to send to them
  /// again, as my.askeva.io does.
  Future<void> _runTrigger(BroadcastCampaign c, String value) async {
    if (_triggeringId != null) return;
    final nav = AppNav.of(context);
    final reports = AppScope.of(context).reports;
    setState(() => _triggeringId = c.id);
    try {
      final r = await reports.triggerStatus(c.id, value);
      if (!mounted) return;
      if (r.numbers.isEmpty) {
        appToast(context, 'No contacts to re-trigger for ${r.label}.');
        return;
      }
      kComposeRetrigger = r;
      nav.goTo(AppRoute.compose);
    } catch (e) {
      final msg = e.toString().replaceFirst('Exception: ', '').trim();
      if (mounted) appToast(context, msg.isEmpty ? 'Something went wrong!' : msg, isError: true);
    } finally {
      if (mounted) setState(() => _triggeringId = null);
    }
  }

  /// The web's Trigger column: a round edit button with Duplicate, Read,
  /// Delivered, Replied and Failed. On Broadcast Logs it is off for chat /
  /// notification / API-send campaigns; on both tabs it needs create access.
  Widget _triggerButton(BroadcastCampaign c, {required String permKey, required bool nameRule}) {
    final blockedByName = nameRule && !ComposeRetrigger.canRetrigger(c.id);
    final allowed = !blockedByName && NavAccess.canCreate(AppScope.sessionOf(context), permKey);
    final busy = _triggeringId == c.id;
    final circle = Container(
      width: 32,
      height: 32,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: allowed ? AppColors.buttonGradient : null,
        color: allowed ? null : AppColors.surface3,
      ),
      child: busy
          ? const Padding(padding: EdgeInsets.all(9), child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
          : Icon(Icons.edit_outlined, size: 16, color: allowed ? Colors.white : AppColors.ink4),
    );
    if (!allowed) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => appToast(context, blockedByName ? "This can't be re-triggered" : "You don't have access to re-trigger campaigns"),
        child: circle,
      );
    }
    PopupMenuItem<String> item(String value, IconData icon, String label, {bool danger = false}) => PopupMenuItem(
          value: value,
          height: 44,
          child: Row(children: [
            Icon(icon, size: 18, color: danger ? AppColors.danger : AppColors.evaGreen),
            const SizedBox(width: 10),
            Text(label, style: AppText.sans(size: 13.5, weight: FontWeight.w700, color: danger ? AppColors.danger : AppColors.ink)),
          ]),
        );
    return PopupMenuButton<String>(
      enabled: !busy && _triggeringId == null,
      tooltip: 'Trigger',
      padding: EdgeInsets.zero,
      position: PopupMenuPosition.under,
      offset: const Offset(0, 6),
      color: AppColors.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 10,
      shadowColor: const Color(0x5509180E),
      constraints: const BoxConstraints(minWidth: 170),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      onSelected: (v) => _runTrigger(c, v),
      itemBuilder: (_) => [
        item('duplicate', Icons.copy_rounded, 'Duplicate'),
        item('read', Icons.done_all_rounded, 'Read'),
        item('delivered', Icons.check_circle_outline_rounded, 'Delivered'),
        item('replied', Icons.reply_rounded, 'Replied'),
        const PopupMenuDivider(height: 8),
        item('failed', Icons.cancel_outlined, 'Failed', danger: true),
      ],
      child: circle,
    );
  }

  static const _tabLabels = ['Broadcast Logs', 'API Logs', 'Schedule Logs'];

  @override
  Widget build(BuildContext context) {
    final nav = AppNav.of(context);
    final mq = MediaQuery.of(context);
    final bottomPad = mq.padding.bottom;
    final tabs = allowedTabs(context, AppRoute.reports, _tabLabels);
    if (!tabs.contains(_activeTab)) {
      _activeTab = tabs.first;
      _selectedCampaign = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _loadData();
      });
    }

    // Campaign detail: a plain bar (back, "Tab > Campaign", bell) over the page.
    if (_selectedCampaign != null) {
      return ColoredBox(
        color: AppColors.surface2,
        child: Column(
          children: [
            _ReportsBar(
              leading: GlassIconButton(
                icon: Icons.arrow_back_rounded,
                onTap: () => setState(() => _selectedCampaign = null),
                tooltip: 'Back',
              ),
              title: GestureDetector(
                onTap: () => setState(() => _selectedCampaign = null),
                child: Text(
                  '$_tabLabel > ${_selectedCampaign!.campaignName}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.display(size: 23, weight: FontWeight.w700, color: Colors.white, letterSpacing: -0.6, height: 1.1)
                      .copyWith(shadows: GlassIconButton.onGreenShadow),
                ),
              ),
              actions: [
                GlassIconButton(
                  icon: Icons.notifications_none_rounded,
                  onTap: () {},
                  tooltip: 'Notifications',
                ),
              ],
            ),
            Expanded(
              child: MediaQuery(
                data: mq.copyWith(padding: mq.padding.copyWith(top: 0, bottom: bottomPad)),
                child: _buildCampaignDetailView(),
              ),
            ),
          ],
        ),
      );
    }

    return GreenHeaderScaffold(
      title: 'Reports',
      onMenu: nav.openDrawer,
      actions: [
        GlassIconButton(
          icon: Icons.notifications_none_rounded,
          onTap: () {},
          tooltip: 'Notifications',
        ),
      ],
      // Broadcast / API / Schedule Logs as text tabs at the top of the sheet;
      // Schedule Logs adds its two sub-tabs as chips.
      sheet: Column(
        children: [
          if (tabs.length > 1)
            AppTabBar(
              tabs: [for (final t in tabs) _tabLabels[t]],
              selected: tabs.indexOf(_activeTab),
              onChanged: (pos) {
                final i = tabs[pos];
                if (_activeTab != i) {
                  setState(() {
                    _activeTab = i;
                    _selectedCampaign = null;
                    _searchQuery = '';
                    _currentPage = 1;
                  });
                  if (_scrollController.hasClients) {
                    _scrollController.jumpTo(0.0);
                  }
                  _loadData();
                }
              },
            ),
          if (_activeTab == 2)
            SizedBox(
              width: double.infinity,
              child: ProtoChipRow(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
              chips: [
                for (final (i, label) in const ['Schedule Reports', 'Schedule Logs'].indexed)
                  ProtoChip(
                    label: label,
                    selected: _scheduleSubTab == i,
                    onTap: () {
                      if (_scheduleSubTab != i) {
                        setState(() {
                          _scheduleSubTab = i;
                          _selectedCampaign = null;
                          _searchQuery = '';
                          _currentPage = 1;
                        });
                        if (_scrollController.hasClients) {
                          _scrollController.jumpTo(0.0);
                        }
                      }
                    },
                  ),
              ],
              ),
            ),
          const Divider(height: 1, thickness: 1, color: AppColors.line2),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _loadData,
              color: AppColors.evaGreen,
              child: ListView(
                controller: _scrollController,
                padding: EdgeInsets.fromLTRB(16, 14, 16, bottomPad + 16),
                children: [
                  // `.crumb`: Reports › <tab>
                  Text('Reports › $_tabLabel', style: _crumb),
                  const SizedBox(height: 12),
                  if (_activeTab == 2)
                    _buildScheduleLogsView()
                  else ...[
                    _buildChartCard(),
                    const SizedBox(height: 12),
                    _buildCampaignsTableCard(),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  static TextStyle get _crumb => AppText.sans(size: 11.5, weight: FontWeight.w700, color: AppColors.ink3);

  /// `.card`: white, 20 radius, hairline border and a whisper of shadow.
  static final BoxDecoration _card = BoxDecoration(
    color: Colors.white,
    borderRadius: BorderRadius.circular(20),
    border: Border.all(color: const Color(0xFFE9EFE6)),
    boxShadow: AppColors.shadowXs,
  );

  /// The prototype's status colours: green done, red failed, grey cancelled, amber otherwise.
  static (Color, Color) _statusPal(String status) {
    final s = status.toLowerCase().trim();
    if (s == 'completed' || s == 'sent') return ProtoPal.green;
    if (s == 'failed') return ProtoPal.red;
    if (s == 'cancelled' || s == 'canceled') return ProtoPal.grey;
    return ProtoPal.amber;
  }

  /// `.sno`: the paper-coloured serial-number bubble.
  Widget _sno(int n) => Container(
        constraints: const BoxConstraints(minWidth: 26),
        height: 26,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        alignment: Alignment.center,
        decoration: BoxDecoration(color: AppColors.surface3, borderRadius: BorderRadius.circular(999)),
        child: Text('$n', style: AppText.sans(size: 11, weight: FontWeight.w800, color: AppColors.ink)),
      );

  Widget _wabaChip(IconData icon, String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withValues(alpha: 0.3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: Colors.white),
          const SizedBox(width: 5),
          Text(text, style: AppText.poppins(size: 11, weight: FontWeight.w600, color: Colors.white)),
        ],
      ),
    );
  }

  Widget _subTab(int index, String label, IconData icon) {
    final active = _activeTab == index;
    return Expanded(
      child: GestureDetector(
        onTap: () {
          if (_activeTab != index) {
            setState(() {
              _activeTab = index;
              _selectedCampaign = null;
            });
            _loadData();
          }
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          margin: const EdgeInsets.symmetric(horizontal: 2),
          padding: const EdgeInsets.symmetric(vertical: 9),
          decoration: BoxDecoration(
            color: active ? AppColors.evaGreen : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            boxShadow: active
                ? [
                    BoxShadow(
                      color: AppColors.evaGreen.withValues(alpha: 0.25),
                      blurRadius: 6,
                      offset: const Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 15, color: active ? Colors.white : AppColors.ink2),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  style: AppText.poppins(
                    size: 12.5,
                    weight: active ? FontWeight.w700 : FontWeight.w600,
                    color: active ? Colors.white : AppColors.ink2,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildChartCard() {
    const monthAbbr = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final rangeLabel = _dateRange == null
        ? 'Start date → End date'
        : '${_dateRange!.start.day} ${monthAbbr[_dateRange!.start.month - 1]}${_dateRange!.end != _dateRange!.start ? ' – ${_dateRange!.end.day} ${monthAbbr[_dateRange!.end.month - 1]}' : ''}';

    // Real API data only — the chart auto-scales its Y-axis from the values,
    // like the web chart. No synthesized placeholder curves or pinned scales.
    final sentPts = _chartPoints.map((p) => p.sent.toDouble()).toList();
    final delPts = _chartPoints.map((p) => p.delivered.toDouble()).toList();
    final readPts = _chartPoints.map((p) => p.read.toDouble()).toList();
    final dates = _chartPoints.map((p) => p.date).toList();

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: _card,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Title, with Download Report as an icon at the card's top right.
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  _dateRange == null ? 'Delivery Chart for last 7 Days Report' : 'Delivery Chart ($rangeLabel)',
                  style: AppText.display(size: 16, weight: FontWeight.w700, letterSpacing: -0.3),
                ),
              ),
              const SizedBox(width: 8),
              _DownloadIconBtn(busy: _downloadingReport, onTap: _downloadReport),
            ],
          ),
          const SizedBox(height: 12),
          // Date-range chip (with a clear button once set).
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ProtoChip(
                label: rangeLabel,
                icon: Icons.calendar_today_outlined,
                selected: _dateRange != null,
                onTap: _selectDateRange,
              ),
              if (_dateRange != null)
                _IBtn(
                  icon: Icons.close_rounded,
                  tooltip: 'Clear dates',
                  onTap: () {
                    setState(() {
                      _dateRange = null;
                      _currentPage = 1;
                    });
                    _loadData();
                  },
                ),
            ],
          ),
          const SizedBox(height: 12),

          // `.legend`: small rounded squares in the series colours.
          Row(
            children: [
              _legendDot(const Color(0xFF177A36), 'Sent'),
              const SizedBox(width: 14),
              _legendDot(const Color(0xFF3CC23F), 'Delivered'),
              const SizedBox(width: 14),
              _legendDot(const Color(0xFF85D653), 'Read'),
            ],
          ),
          const SizedBox(height: 12),

          // Delivery Area Chart (TrendChart)
          if (_loading)
            const SizedBox(height: 150, child: SkeletonView(children: [SkeletonBox(height: 150, radius: 12)]))
          else if (sentPts.isEmpty)
            SizedBox(height: 150, child: Center(child: Text('No chart data available', style: ProtoText.t2(color: AppColors.ink3))))
          else
            TrendChart(
              sentValues: sentPts,
              deliveredValues: delPts,
              readValues: readPts,
              dates: dates,
            ),
        ],
      ),
    );
  }

  Widget _legendDot(Color color, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(width: 10, height: 10, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3))),
        const SizedBox(width: 6),
        Text(label, style: AppText.sans(size: 11, weight: FontWeight.w600, color: AppColors.ink2)),
      ],
    );
  }

  /// `.pager`: "Showing a - b of n" and the page-size chip, then first /
  /// previous / "Page x of y" / next / last.
  Widget _buildPaginationBar(int totalRecords, int totalPages, int currentPage) {
    if (totalRecords == 0) return const SizedBox.shrink();
    final startNum = (totalRecords == 0) ? 0 : (currentPage - 1) * _pageSize + 1;
    final endNum = (currentPage * _pageSize).clamp(0, totalRecords);

    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 6, 2, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('Showing $startNum - $endNum of $totalRecords', style: ProtoText.t3()),
              const Spacer(),
              PopupMenuButton<int>(
                position: PopupMenuPosition.under,
                offset: const Offset(0, 6),
                color: Colors.white,
                surfaceTintColor: Colors.transparent,
                elevation: 10,
                shadowColor: const Color(0x5509180E),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                onSelected: (val) {
                  if (val != _pageSize) {
                    setState(() {
                      _pageSize = val;
                      _currentPage = 1;
                    });
                  }
                },
                itemBuilder: (_) => const [10, 20, 50].map((size) {
                  return PopupMenuItem<int>(
                    value: size,
                    height: 44,
                    child: Row(children: [
                      Expanded(child: Text('$size / page', style: AppText.sans(size: 13.5, weight: FontWeight.w600, color: AppColors.ink))),
                      if (size == _pageSize) const Icon(Icons.check_rounded, size: 16, color: AppColors.evaGreen),
                    ]),
                  );
                }).toList(),
                child: Container(
                  height: 30,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(999), border: Border.all(color: AppColors.line)),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Text('$_pageSize / page', style: AppText.sans(size: 12.5, weight: FontWeight.w600, color: AppColors.ink2)),
                    const SizedBox(width: 6),
                    const Icon(Icons.keyboard_arrow_down_rounded, size: 14, color: AppColors.ink2),
                  ]),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _IBtn(icon: Icons.arrow_back_rounded, size: 14, tooltip: 'First page', onTap: currentPage > 1 ? () => setState(() => _currentPage = 1) : null),
              const SizedBox(width: 2),
              _IBtn(icon: Icons.chevron_left_rounded, size: 16, tooltip: 'Previous page', onTap: currentPage > 1 ? () => setState(() => _currentPage--) : null),
              const SizedBox(width: 2),
              Text('Page $currentPage of $totalPages', style: ProtoText.t3()),
              const SizedBox(width: 2),
              _IBtn(icon: Icons.chevron_right_rounded, size: 16, tooltip: 'Next page', onTap: currentPage < totalPages ? () => setState(() => _currentPage++) : null),
              const SizedBox(width: 2),
              _IBtn(icon: Icons.arrow_forward_rounded, size: 14, tooltip: 'Last page', onTap: currentPage < totalPages ? () => setState(() => _currentPage = totalPages) : null),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCampaignsTableCard() {
    final List<BroadcastCampaign> campaigns;
    final String title;
    final String sourceTab;
    if (_activeTab == 0) {
      campaigns = _broadcastCampaigns;
      title = 'Broadcast Campaigns';
      sourceTab = 'Broadcast';
    } else if (_activeTab == 1) {
      campaigns = _apiCampaigns;
      title = 'API Campaigns Log';
      sourceTab = 'API Logs';
    } else {
      campaigns = _scheduleCampaigns;
      title = 'Schedule Reports';
      sourceTab = 'Schedule Reports';
    }

    // Server lists already come narrowed to the range; Schedule Reports (all
    // campaigns, as on the web) are narrowed here.
    final dateFiltered = filterCampaignsByDateRange(campaigns, _effectiveRange);
    final filtered = dateFiltered
        .where((c) => c.campaignName.toLowerCase().contains(_searchQuery.toLowerCase()))
        .toList();

    final totalRecords = filtered.length;
    final totalPages = (totalRecords / _pageSize).ceil().clamp(1, 9999);
    final currentPage = _currentPage.clamp(1, totalPages);
    final startIndex = (currentPage - 1) * _pageSize;
    final endIndex = (startIndex + _pageSize).clamp(0, totalRecords);
    final pagedItems = (startIndex < totalRecords) ? filtered.sublist(startIndex, endIndex) : <BroadcastCampaign>[];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text(title, style: ProtoText.h2(17))),
            Text('$totalRecords records', style: ProtoText.t3()),
          ],
        ),
        const SizedBox(height: 12),

        // Search Field
        ProtoSearchBox(
          hint: 'Search campaign name...',
          onChanged: (val) {
            setState(() {
              _searchQuery = val;
              _currentPage = 1;
            });
          },
        ),
        const SizedBox(height: 12),

        if (_loading)
          const SkeletonCards(count: 4, lines: 0, padding: EdgeInsets.zero)
        else if (filtered.isEmpty)
          ProtoEmptyState(
            icon: Icons.bar_chart_rounded,
            title: _searchQuery.isNotEmpty
                ? 'No campaigns found.'
                : _dateRange != null
                    ? 'No campaigns found in this date range.'
                    : 'No campaigns found in the last 7 days.',
          )
        else ...[
          ListView.builder(
            padding: EdgeInsets.zero,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: pagedItems.length,
            itemBuilder: (ctx, index) {
              final item = pagedItems[index];
              final sno = startIndex + index + 1;
              return _buildCampaignCard(sno, item, sourceTab);
            },
          ),
          _buildPaginationBar(totalRecords, totalPages, currentPage),
        ],
      ],
    );
  }

  Widget _buildCampaignCard(int sno, BroadcastCampaign c, [String sourceTab = 'Broadcast']) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: _card,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: () => _openCampaignDetails(c, sourceTab),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // S.No, campaign name and status
                Row(
                  children: [
                    _sno(sno),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        c.campaignName,
                        style: AppText.sans(size: 14, weight: FontWeight.w700, color: AppColors.evaGreenDark),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 8),
                    ProtoPill(c.status, pal: _statusPal(c.status)),
                    // Trigger, as on the web: Broadcast Logs and Schedule Reports (not API Logs).
                    if (sourceTab == 'Broadcast' || sourceTab == 'Schedule Reports') ...[
                      const SizedBox(width: 8),
                      _triggerButton(
                        c,
                        permKey: sourceTab == 'Broadcast' ? 'broadcastLogs' : 'scheduleLogs',
                        nameRule: sourceTab == 'Broadcast',
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Icon(Icons.access_time_rounded, size: 14, color: AppColors.ink3),
                    const SizedBox(width: 3),
                    Expanded(
                      child: Text('Published: ${c.formattedPublishedTime}', style: ProtoText.t3()),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                // `.mpill`s: label and bold count; Failed turns red when non-zero.
                Wrap(
                  spacing: 5,
                  runSpacing: 5,
                  children: [
                    _metricBadge('Submitted', c.submitted),
                    _metricBadge('Failed', c.failedUsers, bad: c.failedUsers > 0),
                    _metricBadge('Sent', c.sent),
                    _metricBadge('Delivered', c.delivered),
                    _metricBadge('Read', c.read),
                    _metricBadge('Replied', c.replied),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _metricBadge(String label, int value, {bool bad = false}) {
    final fg = bad ? AppColors.danger : AppColors.ink2;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: bad ? AppColors.dangerBg : AppColors.surface2,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text.rich(
        TextSpan(children: [
          TextSpan(text: '$label: '),
          TextSpan(text: '$value', style: const TextStyle(fontWeight: FontWeight.w800)),
        ]),
        style: AppText.sans(size: 10.5, weight: FontWeight.w500, color: fg),
      ),
    );
  }

  Widget _buildScheduleLogsView() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_scheduleSubTab == 0) ...[
          _buildChartCard(),
          const SizedBox(height: 16),
          _buildCampaignsTableCard(),
        ] else
          _buildScheduleLogsListCard(),
      ],
    );
  }

  void _openEditScheduleModal(ScheduleLogItem item) async {
    // Only "Scheduled" logs can be edited or cancelled. Sent/Cancelled/Failed logs open in read-only "View" mode.
    final isReadOnly = item.status.toLowerCase() != 'scheduled' && item.status.toLowerCase() != 'pending';
    final updated = await showAppSheet<ScheduleLogItem>(
      context,
      EditScheduleModalSheet(item: item, readOnly: isReadOnly),
    );
    if (updated != null && mounted) {
      setState(() {
        final idx = _scheduleLogs.indexWhere((s) => s.id == item.id);
        if (idx != -1) {
          _scheduleLogs[idx] = updated;
        }
      });
      _loadData();
    }
  }

  Widget _buildScheduleLogsListCard() {
    final filtered = _scheduleLogs.where((s) {
      if (_searchQuery.isEmpty) return true;
      final q = _searchQuery.toLowerCase();
      return s.campaignName.toLowerCase().contains(q) ||
          s.phoneNumber.toLowerCase().contains(q) ||
          s.status.toLowerCase().contains(q);
    }).toList();

    final totalRecords = filtered.length;
    final totalPages = (totalRecords / _pageSize).ceil().clamp(1, 9999);
    final currentPage = _currentPage.clamp(1, totalPages);
    final startIndex = (currentPage - 1) * _pageSize;
    final endIndex = (startIndex + _pageSize).clamp(0, totalRecords);
    final pagedItems = (startIndex < totalRecords) ? filtered.sublist(startIndex, endIndex) : <ScheduleLogItem>[];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text('Schedule Logs', style: ProtoText.h2(17))),
            Text('$totalRecords records', style: ProtoText.t3()),
          ],
        ),
        const SizedBox(height: 12),

        // Search Input
        ProtoSearchBox(
          hint: 'Search campaign name, phone, status...',
          onChanged: (val) => setState(() {
            _searchQuery = val.trim();
            _currentPage = 1;
          }),
          trailing: _searchQuery.isNotEmpty
              ? GestureDetector(
                  onTap: () => setState(() {
                    _searchQuery = '';
                    _currentPage = 1;
                  }),
                  child: const Icon(Icons.close_rounded, size: 16, color: AppColors.ink3),
                )
              : null,
        ),
        const SizedBox(height: 12),

        if (_loading)
          const SkeletonCards(count: 4, lines: 2, chips: false, padding: EdgeInsets.zero)
        else if (filtered.isEmpty)
          ProtoEmptyState(
            icon: _searchQuery.isNotEmpty ? Icons.search_rounded : Icons.schedule_rounded,
            title: _searchQuery.isNotEmpty ? 'No matching schedule logs' : 'No schedule logs found',
            subtitle: _searchQuery.isNotEmpty ? 'Try a different search term.' : 'There are currently no scheduled campaigns in this account.',
          )
        else ...[
          ListView.builder(
            padding: EdgeInsets.zero,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: pagedItems.length,
            itemBuilder: (ctx, index) {
              final item = pagedItems[index];
              final sno = startIndex + index + 1;
              final lower = item.status.toLowerCase();
              final isSent = lower == 'sent' || lower == 'completed';
              final isScheduled = lower == 'scheduled' || lower == 'pending' || lower == 'queued';
              final isCancelled = lower == 'cancelled' || lower == 'canceled';

              final (Color, Color) statusPal = isSent
                  ? ProtoPal.green
                  : isScheduled
                      ? ProtoPal.amber
                      : isCancelled
                          ? ProtoPal.grey
                          : ProtoPal.red;

              final canEdit = isScheduled;

              return Container(
                margin: const EdgeInsets.only(bottom: 10),
                decoration: _card,
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        _sno(sno),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            item.campaignName,
                            style: AppText.sans(size: 14, weight: FontWeight.w700, color: AppColors.ink),
                          ),
                        ),
                        const SizedBox(width: 8),
                        ProtoPill(item.status, pal: statusPal),
                        const SizedBox(width: 6),
                        Tooltip(
                          message: canEdit ? 'Edit Schedule Time & Timezone' : 'View Schedule Details',
                          child: _PillBtn(
                            label: canEdit ? 'Edit' : 'View',
                            icon: canEdit ? Icons.edit_outlined : Icons.visibility_outlined,
                            primary: canEdit,
                            onTap: () => _openEditScheduleModal(item),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    // Two `.cstat` boxes: Scheduled Time and Created At.
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: _cstat('Scheduled Time', item.scheduledTime)),
                        const SizedBox(width: 8),
                        Expanded(child: _cstat('Created At', item.createdAt)),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
          _buildPaginationBar(totalRecords, totalPages, currentPage),
        ],
      ],
    );
  }

  Widget _cstat(String label, String value) => Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: AppColors.surface2, borderRadius: BorderRadius.circular(14)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: ProtoText.t3()),
            const SizedBox(height: 2),
            Text(value, style: AppText.sans(size: 12, weight: FontWeight.w700, color: AppColors.ink)),
          ],
        ),
      );

  // Web broadcast-logs detail table: (header, width) per column.
  static const _logCols = <(String, double)>[
    ('S.No.', 56),
    ('Mobile Number', 136),
    ('Failed', 68),
    ('Sent', 60),
    ('Delivered', 88),
    ('Read', 60),
    ('Replied', 76),
    ('Reason', 72),
    ('Actions', 76),
  ];
  static final double _logTableWidth = _logCols.fold(0.0, (sum, col) => sum + col.$2);
  static const _logStages = ['Failed', 'Sent', 'Delivered', 'Read', 'Replied'];

  // Detailed phone log view for a selected campaign — mirrors the web's
  // Broadcast-Logs detail table (one tick per row in its delivery-stage column).
  Widget _buildCampaignDetailView() {
    final c = _selectedCampaign!;
    final q = _searchQuery.toLowerCase().trim();
    final rows = q.isEmpty
        ? _campaignDetails
        : _campaignDetails
            .where((r) =>
                r.mobileNumber.toLowerCase().contains(q) ||
                r.formattedPublishDate.toLowerCase().contains(q) ||
                r.reason.toLowerCase().contains(q))
            .toList();

    final tabLabel = _tabLabel;
    final link = AppText.sans(size: 11.5, weight: FontWeight.w700, color: AppColors.evaGreenDark);

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(context).padding.bottom + 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
        // `.crumb` with links back: Reports › <tab> › <campaign>
        Row(
          children: [
            GestureDetector(
              onTap: () => setState(() => _selectedCampaign = null),
              child: Text('Reports', style: link),
            ),
            Text(' › ', style: _crumb),
            GestureDetector(
              onTap: () => setState(() => _selectedCampaign = null),
              child: Text(tabLabel, style: link),
            ),
            Text(' › ', style: _crumb),
            Expanded(
              child: Text(
                c.campaignName,
                style: _crumb,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),

        // Back, and Download Report as an icon on the right.
        Row(
          children: [
            ProtoButton.soft('Back', icon: Icons.arrow_back_rounded, small: true, onTap: () => setState(() => _selectedCampaign = null)),
            const Spacer(),
            _DownloadIconBtn(busy: _downloadingReport, onTap: _downloadReport),
          ],
        ),
        const SizedBox(height: 12),
        ProtoSearchBox(
          hint: 'Search Contact',
          onChanged: (val) => setState(() => _searchQuery = val),
        ),
        const SizedBox(height: 12),

        // Web log table — scrolls sideways on phones, header stays put
        Flexible(
          child: Container(
            clipBehavior: Clip.antiAlias,
            decoration: _card,
            child: LayoutBuilder(
              builder: (ctx, box) {
                final scale = box.maxWidth > _logTableWidth ? box.maxWidth / _logTableWidth : 1.0;
                final widths = [for (final col in _logCols) col.$2 * scale];

                if (_loadingDetails || rows.isEmpty) {
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: _buildLogHeader(widths),
                      ),
                      if (_loadingDetails)
                        // Log rows under the real header, shaped like the table's cells.
                        Flexible(
                          child: SkeletonView(children: [
                            for (var r = 0; r < 10; r++) ...[
                              if (r > 0) const Divider(height: 1, thickness: 1, color: AppColors.line2),
                              Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
                                child: Row(children: [
                                  for (var c = 0; c < 5; c++) ...[
                                    if (c > 0) const SizedBox(width: 14),
                                    Expanded(child: SkeletonBox(widthFactor: (r + c) % 3 == 0 ? 0.5 : 0.8, height: 10)),
                                  ],
                                ]),
                              ),
                            ],
                          ]),
                        )
                      else
                        Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text('No log records found.', style: ProtoText.t3()),
                        ),
                    ],
                  );
                }

                return SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SizedBox(
                    width: _logTableWidth * scale,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _buildLogHeader(widths),
                        Flexible(
                          child: ListView.separated(
                            shrinkWrap: true,
                            padding: EdgeInsets.zero,
                            itemCount: rows.length,
                            separatorBuilder: (_, _) => const Divider(height: 1, thickness: 1, color: AppColors.line2),
                            itemBuilder: (_, i) => _buildLogRow(c, rows[i], i + 1, widths),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        ],
      ),
    );
  }

  Widget _logCell(double width, Widget child, {bool center = false}) => SizedBox(
        width: width,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Align(alignment: center ? Alignment.center : Alignment.centerLeft, child: child),
        ),
      );

  Widget _buildLogHeader(List<double> widths) {
    return Container(
      height: 40,
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: AppColors.line)),
      ),
      child: Row(
        children: [
          for (var i = 0; i < _logCols.length; i++)
            _logCell(
              widths[i],
              Text(_logCols[i].$1,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.sans(size: 11, weight: FontWeight.w700, color: AppColors.ink3)),
            ),
        ],
      ),
    );
  }

  Widget _buildLogRow(BroadcastCampaign c, CampaignDetailRecord rec, int sno, List<double> widths) {
    final stage = rec.stage;
    return InkWell(
      onTap: () => _showPhonePreviewModal(context, c, rec),
      child: SizedBox(
        height: 56,
        child: Row(
          children: [
            _logCell(widths[0], Text('$sno', style: AppText.sans(size: 12, weight: FontWeight.w500, color: AppColors.ink))),
            _logCell(
              widths[1],
              Text(rec.mobileNumber,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.sans(size: 12, weight: FontWeight.w700, color: AppColors.ink)),
            ),
            for (var s = 0; s < _logStages.length; s++)
              _logCell(
                widths[2 + s],
                stage == _logStages[s]
                    ? Icon(Icons.check_rounded, size: 18, color: _logStages[s] == 'Failed' ? const Color(0xFFDC2626) : AppColors.evaGreen)
                    : const SizedBox.shrink(),
              ),
            _logCell(
              widths[7],
              rec.failed
                  ? Tooltip(
                      message: rec.reason.isNotEmpty ? rec.reason : 'Failed to send message',
                      triggerMode: TooltipTriggerMode.tap,
                      showDuration: const Duration(seconds: 4),
                      child: const SizedBox(
                        width: 36,
                        height: 36,
                        child: Icon(Icons.info_outline_rounded, size: 16, color: Color(0xFFDC2626)),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            _logCell(
              widths[8],
              _IBtn(
                icon: Icons.visibility_outlined,
                tooltip: 'Preview message',
                onTap: () => _showPhonePreviewModal(context, c, rec),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showPhonePreviewModal(BuildContext context, BroadcastCampaign campaign, CampaignDetailRecord record) {
    final fallbackText = (record.message ?? '').isNotEmpty ? record.message : campaign.templateMessage;
    final (Color, Color) statusPal = record.failed
        ? ProtoPal.red
        : record.read
            ? (const Color(0xFFE0F5F2), const Color(0xFF0E8779))
            : ProtoPal.green;
    final statusLabel = record.failed
        ? 'Failed'
        : record.read
            ? 'Read'
            : record.delivered
                ? 'Delivered'
                : 'Sent';

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return Container(
          height: MediaQuery.of(ctx).size.height * 0.82,
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Handle bar & header
              const ProtoSheetHandle(),
              ProtoSheetHeader('Message Preview', onClose: () => Navigator.of(ctx).pop()),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
                child: Text('Campaign: ${campaign.campaignName}', style: ProtoText.t3()),
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 28),
                  child: Column(
                    children: [
                      // `.phonemock`: a dark phone with a notch around a WhatsApp chat.
                      Container(
                        width: 290,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: AppColors.ink,
                          borderRadius: BorderRadius.circular(34),
                          boxShadow: const [BoxShadow(color: Color(0x4D09180E), blurRadius: 40, offset: Offset(0, 18))],
                        ),
                        child: Stack(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(24),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  // WhatsApp Header
                                  Container(
                                    padding: const EdgeInsets.fromLTRB(10, 22, 10, 10),
                                    color: const Color(0xFF075E54),
                                    child: Row(
                                      children: [
                                        const Icon(Icons.arrow_back_rounded, size: 16, color: Colors.white),
                                        const SizedBox(width: 8),
                                        Container(
                                          width: 32,
                                          height: 32,
                                          alignment: Alignment.center,
                                          decoration: const BoxDecoration(color: AppColors.surface3, shape: BoxShape.circle),
                                          child: const Icon(Icons.person_outline_rounded, size: 16, color: AppColors.ink),
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                record.mobileNumber,
                                                style: AppText.sans(size: 12, weight: FontWeight.w700, color: Colors.white),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                              Text('WhatsApp Business', style: AppText.sans(size: 10, weight: FontWeight.w500, color: Colors.white.withValues(alpha: 0.85))),
                                            ],
                                          ),
                                        ),
                                        const Icon(Icons.more_vert_rounded, size: 16, color: Colors.white),
                                      ],
                                    ),
                                  ),
                                  // WhatsApp Message Canvas (`.wall`)
                                  Container(
                                    width: double.infinity,
                                    decoration: const BoxDecoration(
                                      color: AppColors.waBg,
                                      image: DecorationImage(
                                        image: AssetImage(AppAssets.chatBgLight),
                                        repeat: ImageRepeat.repeat,
                                        alignment: Alignment.topCenter,
                                        scale: 640 / 460,
                                        colorFilter: ColorFilter.mode(AppColors.waBg, BlendMode.multiply),
                                      ),
                                    ),
                                    child: Container(
                                      color: const Color(0x6BEFEAE2),
                                      padding: const EdgeInsets.all(12),
                                      constraints: const BoxConstraints(minHeight: 200),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          // Date Badge
                                          Center(
                                            child: Container(
                                              margin: const EdgeInsets.fromLTRB(0, 6, 0, 10),
                                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                                              decoration: BoxDecoration(
                                                color: Colors.white,
                                                borderRadius: BorderRadius.circular(999),
                                                boxShadow: const [BoxShadow(color: Color(0x0F000000), blurRadius: 1, offset: Offset(0, 1))],
                                              ),
                                              child: Text('TODAY', style: AppText.sans(size: 11, weight: FontWeight.w500, color: AppColors.ink3)),
                                            ),
                                          ),
                                          // Message Bubble
                                          Align(
                                            alignment: Alignment.centerLeft,
                                            child: Container(
                                              constraints: const BoxConstraints(maxWidth: 230),
                                              padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
                                              decoration: BoxDecoration(
                                                color: Colors.white,
                                                borderRadius: const BorderRadius.only(
                                                  topLeft: Radius.circular(14),
                                                  topRight: Radius.circular(14),
                                                  bottomRight: Radius.circular(14),
                                                  bottomLeft: Radius.circular(4),
                                                ),
                                                boxShadow: const [BoxShadow(color: Color(0x14000000), blurRadius: 2, offset: Offset(0, 1))],
                                              ),
                                              child: Column(
                                                crossAxisAlignment: CrossAxisAlignment.end,
                                                children: [
                                                  BroadcastMessagePreview(data: record.data, fallbackText: fallbackText),
                                                  const SizedBox(height: 4),
                                                  Row(
                                                    mainAxisSize: MainAxisSize.min,
                                                    children: [
                                                      Text(
                                                        record.formattedPublishDate.split(' ').skip(1).join(' '),
                                                        style: AppText.sans(size: 10, color: AppColors.ink3),
                                                      ),
                                                      const SizedBox(width: 4),
                                                      Icon(
                                                        record.read || record.delivered ? Icons.done_all_rounded : Icons.check_rounded,
                                                        size: 13,
                                                        color: record.read ? AppColors.waTickBlue : AppColors.ink3,
                                                      ),
                                                    ],
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  // Bottom WhatsApp Input Bar Mockup
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                    color: const Color(0xFFF0F0F0),
                                    child: Row(
                                      children: [
                                        const Icon(Icons.sentiment_satisfied_alt_outlined, size: 16, color: AppColors.ink3),
                                        const SizedBox(width: 8),
                                        Expanded(child: Text('Message', style: AppText.sans(size: 12, color: AppColors.ink3))),
                                        const Icon(Icons.attach_file_rounded, size: 16, color: AppColors.ink3),
                                        const SizedBox(width: 8),
                                        const Icon(Icons.camera_alt_outlined, size: 16, color: AppColors.ink3),
                                        const SizedBox(width: 8),
                                        Container(
                                          width: 30,
                                          height: 30,
                                          alignment: Alignment.center,
                                          decoration: const BoxDecoration(color: AppColors.evaGreen, shape: BoxShape.circle),
                                          child: const Icon(Icons.mic_none_rounded, size: 14, color: Colors.white),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            // The notch.
                            Align(
                              alignment: Alignment.topCenter,
                              child: Container(
                                width: 90,
                                height: 16,
                                decoration: const BoxDecoration(
                                  color: AppColors.ink,
                                  borderRadius: BorderRadius.vertical(bottom: Radius.circular(12)),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),

                      const SizedBox(height: 14),

                      // Recipient Details card
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(14),
                        decoration: _card,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(child: Text('Recipient Details', style: AppText.display(size: 15, weight: FontWeight.w700, letterSpacing: -0.3))),
                                ProtoPill(statusLabel, pal: statusPal),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                const Icon(Icons.phone_iphone_rounded, size: 14, color: AppColors.ink2),
                                const SizedBox(width: 4),
                                Text(record.mobileNumber, style: ProtoText.t2()),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                const Icon(Icons.access_time_rounded, size: 14, color: AppColors.ink2),
                                const SizedBox(width: 4),
                                Text(record.formattedPublishDate, style: ProtoText.t2()),
                              ],
                            ),
                            if (record.failed && record.reason.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              // `.autherr`: the failure reason on a red tint.
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                decoration: BoxDecoration(
                                  color: AppColors.dangerBg,
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Text.rich(
                                  TextSpan(children: [
                                    const TextSpan(text: 'Failure Reason: ', style: TextStyle(fontWeight: FontWeight.w800)),
                                    TextSpan(text: record.reason),
                                  ]),
                                  style: AppText.sans(size: 12.5, weight: FontWeight.w600, color: AppColors.danger),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _DeliveryChartPainter extends CustomPainter {
  final List<BroadcastChartPoint> points;
  _DeliveryChartPainter({required this.points});

  @override
  void paint(Canvas canvas, Size size) {
    if (points.isEmpty) return;

    final paintLine = Paint()
      ..color = const Color(0xFF3DC838)
      ..strokeWidth = 2.5
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    final paintFill = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          const Color(0xFF3DC838).withValues(alpha: 0.35),
          const Color(0xFF3DC838).withValues(alpha: 0.02),
        ],
      ).createShader(Rect.fromLTWH(0, 0, size.width, size.height));

    final maxVal = points.map((p) => p.sent).reduce((a, b) => a > b ? a : b).clamp(5, 100);
    final dx = size.width / (points.length - 1 == 0 ? 1 : points.length - 1);

    final path = Path();
    final fillPath = Path();

    for (var i = 0; i < points.length; i++) {
      final x = i * dx;
      final y = size.height - (points[i].sent / maxVal * (size.height - 20));

      if (i == 0) {
        path.moveTo(x, y);
        fillPath.moveTo(x, size.height);
        fillPath.lineTo(x, y);
      } else {
        path.lineTo(x, y);
        fillPath.lineTo(x, y);
      }

      // Draw point dots
      final dotPaint = Paint()..color = const Color(0xFF3DC838);
      canvas.drawCircle(Offset(x, y), 4, dotPaint);
    }

    fillPath.lineTo(size.width, size.height);
    fillPath.close();

    canvas.drawPath(fillPath, paintFill);
    canvas.drawPath(path, paintLine);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}

// ─────────────────────────────────────────────────────────────────────────────
// Edit Schedule Modal Sheet (Matches Web Dashboard my.askeva.io/schedule-logs)
// ─────────────────────────────────────────────────────────────────────────────

class EditScheduleModalSheet extends StatefulWidget {
  final ScheduleLogItem item;
  final bool readOnly;
  const EditScheduleModalSheet({super.key, required this.item, this.readOnly = false});

  @override
  State<EditScheduleModalSheet> createState() => _EditScheduleModalSheetState();
}

class _EditScheduleModalSheetState extends State<EditScheduleModalSheet> {
  late String _selectedTimezone;
  late TextEditingController _scheduleTimeCtrl;

  final List<String> _timezones = [
    'Asia/Kolkata (India)',
    'UTC',
    'America/New_York',
    'Asia/Dubai',
    'Europe/London',
    'Asia/Singapore',
  ];

  @override
  void initState() {
    super.initState();
    _selectedTimezone = widget.item.timezone.isNotEmpty ? widget.item.timezone : 'Asia/Kolkata (India)';
    _scheduleTimeCtrl = TextEditingController(text: widget.item.scheduledTime);
  }

  @override
  void dispose() {
    _scheduleTimeCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickDateTime() async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: now,
      firstDate: DateTime(2024),
      lastDate: DateTime(2030),
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: const ColorScheme.light(primary: AppColors.evaGreen),
          ),
          child: child!,
        );
      },
    );
    if (date == null || !mounted) return;

    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.now(),
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: const ColorScheme.light(primary: AppColors.evaGreen),
          ),
          child: child!,
        );
      },
    );
    if (time == null || !mounted) return;

    final dt = DateTime(date.year, date.month, date.day, time.hour, time.minute);
    final hour = time.hourOfPeriod == 0 ? 12 : time.hourOfPeriod;
    final period = time.period == DayPeriod.am ? 'AM' : 'PM';
    final formatted = "${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')} $hour:${dt.minute.toString().padLeft(2, '0')} $period";

    setState(() {
      _scheduleTimeCtrl.text = formatted;
    });
  }

  void _cancelSchedule() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 25, vertical: 24),
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Cancel Schedule', style: AppText.display(size: 19, weight: FontWeight.w700, letterSpacing: -0.4)),
              const SizedBox(height: 12),
              Text('Are you sure you want to cancel this schedule?', style: AppText.sans(size: 12.5, weight: FontWeight.w500, color: AppColors.ink2, height: 1.5)),
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  ProtoButton.soft('No', small: true, onTap: () => Navigator.pop(ctx, false)),
                  const SizedBox(width: 8),
                  ProtoButton.danger('Yes, Cancel', small: true, onTap: () => Navigator.pop(ctx, true)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (confirm != true || !mounted) return;

    try {
      final scope = AppScope.of(context);
      await scope.reports.cancelScheduleLog(widget.item);
      if (mounted) {
        appToast(context, 'Campaign cancelled successfully', isSuccess: true);
        final cancelled = ScheduleLogItem(
          id: widget.item.id,
          campaignName: widget.item.campaignName,
          phoneNumber: widget.item.phoneNumber,
          timezone: widget.item.timezone,
          scheduledTime: widget.item.scheduledTime,
          createdAt: widget.item.createdAt,
          type: widget.item.type,
          status: 'Cancelled',
        );
        Navigator.pop(context, cancelled);
      }
    } catch (e) {
      if (mounted) appToast(context, 'Failed to cancel schedule: $e');
    }
  }

  void _saveSchedule() async {
    final updatedItem = ScheduleLogItem(
      id: widget.item.id,
      campaignName: widget.item.campaignName,
      phoneNumber: widget.item.phoneNumber,
      timezone: _selectedTimezone,
      scheduledTime: _scheduleTimeCtrl.text.trim(),
      createdAt: widget.item.createdAt,
      type: widget.item.type,
      status: widget.item.status,
      csvFileName: widget.item.csvFileName,
      csvFileUrl: widget.item.csvFileUrl,
      totalContacts: widget.item.totalContacts,
      body: widget.item.body,
      method: widget.item.method,
      groups: widget.item.groups,
    );

    try {
      final scope = AppScope.of(context);
      await scope.reports.updateScheduleLog(updatedItem);
      if (mounted) {
        appToast(context, 'Schedule updated successfully!', isSuccess: true);
        Navigator.pop(context, updatedItem);
      }
    } catch (e) {
      if (mounted) {
        appToast(context, 'Failed to update schedule: $e');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // `.bs-head`: title and the close square.
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.readOnly ? 'View Schedule' : 'Edit Schedule',
                  style: AppText.display(size: 20, weight: FontWeight.w700, letterSpacing: -0.4),
                ),
              ),
              ProtoIconButton(Icons.close_rounded, onTap: () => Navigator.pop(context)),
            ],
          ),
          const SizedBox(height: 14),

          // Campaign ID (Readonly)
          _fieldLabel('Campaign ID'),
          _readOnlyField(widget.item.campaignName),
          const SizedBox(height: 14),

          // CSV File / Group / Phone Number — matches the web's exact
          // branch: `method` decides which of the three this schedule used.
          if (widget.item.method == 'csv') ...[
            _fieldLabel('CSV File'),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(child: _readOnlyField(widget.item.csvFileName)),
                const SizedBox(width: 8),
                ProtoButton(
                  'Export',
                  icon: Icons.file_download_outlined,
                  small: true,
                  onTap: () async {
                    final url = widget.item.csvFileUrl;
                    if (url.isEmpty) {
                      appToast(context, 'No downloadable file available for this schedule', isError: true);
                      return;
                    }
                    final uri = Uri.tryParse(url);
                    if (uri == null || !await launchUrl(uri, mode: LaunchMode.externalApplication)) {
                      if (context.mounted) appToast(context, 'Could not open the CSV file', isError: true);
                    }
                  },
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text('Total Contacts: ${widget.item.totalContacts}', style: ProtoText.t3()),
            const SizedBox(height: 14),
          ] else if (widget.item.method == 'group') ...[
            _fieldLabel('Group'),
            _readOnlyField(widget.item.groups.isNotEmpty ? widget.item.groups.join(', ') : 'N/A'),
            const SizedBox(height: 6),
            Text('Total Contacts: ${widget.item.totalContacts}', style: ProtoText.t3()),
            const SizedBox(height: 14),
          ] else ...[
            _fieldLabel('Phone Number'),
            _readOnlyField(widget.item.phoneNumber),
            const SizedBox(height: 14),
          ],

          // * Timezone (dropdown when editing, read-only when viewing)
          if (widget.readOnly) ...[
            _fieldLabel('Timezone'),
            _readOnlyField(_selectedTimezone),
          ] else ...[
            _requiredFieldLabel('Timezone'),
            Container(
              height: 48,
              padding: const EdgeInsets.only(left: 14, right: 8),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppColors.line, width: 1.5),
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  value: _timezones.contains(_selectedTimezone) ? _selectedTimezone : _timezones.first,
                  isExpanded: true,
                  icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 18, color: AppColors.ink3),
                  borderRadius: BorderRadius.circular(16),
                  dropdownColor: Colors.white,
                  style: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink),
                  onChanged: (val) {
                    if (val != null) setState(() => _selectedTimezone = val);
                  },
                  items: _timezones.map((tz) {
                    return DropdownMenuItem<String>(
                      value: tz,
                      child: Text(tz),
                    );
                  }).toList(),
                ),
              ),
            ),
          ],
          const SizedBox(height: 14),

          // * Schedule Time (picker when editing, read-only when viewing)
          if (widget.readOnly) ...[
            _fieldLabel('Schedule Time'),
            _readOnlyField(_scheduleTimeCtrl.text),
          ] else ...[
            _requiredFieldLabel('Schedule Time'),
            TextField(
              controller: _scheduleTimeCtrl,
              readOnly: true,
              onTap: _pickDateTime,
              style: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink),
              decoration: InputDecoration(
                isDense: true,
                suffixIcon: IconButton(
                  icon: const Icon(Icons.calendar_month_outlined, size: 18, color: AppColors.ink),
                  onPressed: _pickDateTime,
                ),
                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                filled: true,
                fillColor: AppColors.surface,
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: const BorderSide(color: AppColors.line, width: 1.5),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: const BorderSide(color: AppColors.evaGreen, width: 1.5),
                ),
              ),
            ),
          ],
          const SizedBox(height: 14),

          // Type (Readonly)
          _fieldLabel('Type'),
          _readOnlyField(widget.item.type),
          const SizedBox(height: 14),

          // Body (Readonly)
          if (widget.item.body.isNotEmpty) ...[
            _fieldLabel('Body'),
            _readOnlyField(widget.item.body),
            const SizedBox(height: 14),
          ],

          // Status (Readonly)
          _fieldLabel('Status'),
          _readOnlyField(widget.item.status),
          const SizedBox(height: 18),

          // Actions: Cancel Schedule (outlined red), then Close and Re-Schedule.
          if (!widget.readOnly) ...[
            SizedBox(
              height: 48,
              child: OutlinedButton(
                onPressed: _cancelSchedule,
                style: OutlinedButton.styleFrom(
                  backgroundColor: Colors.white,
                  side: const BorderSide(color: AppColors.danger, width: 1.5),
                  shape: const StadiumBorder(),
                ),
                child: Text('Cancel Schedule', style: AppText.sans(size: 14, weight: FontWeight.w700, color: AppColors.danger)),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(child: ProtoButton.soft('Close', block: true, onTap: () => Navigator.pop(context))),
                const SizedBox(width: 8),
                Expanded(child: ProtoButton('Re-Schedule', block: true, onTap: _saveSchedule)),
              ],
            ),
          ] else
            ProtoButton.soft('Close', block: true, onTap: () => Navigator.pop(context)),
        ],
      ),
    );
  }

  /// `.field > span`: the small bold label above a field.
  Widget _fieldLabel(String label) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(label, style: AppText.sans(size: 12, weight: FontWeight.w700, color: AppColors.ink2)),
    );
  }

  /// A label with the red `*` after it (`.req`).
  Widget _requiredFieldLabel(String label) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(text: label),
            const TextSpan(text: ' *', style: TextStyle(color: AppColors.danger)),
          ],
        ),
        style: AppText.sans(size: 12, weight: FontWeight.w700, color: AppColors.ink2),
      ),
    );
  }

  /// A static field: an input box on the page colour.
  Widget _readOnlyField(String value) {
    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(minHeight: 48),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      alignment: Alignment.centerLeft,
      decoration: BoxDecoration(
        color: AppColors.surface2,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.line, width: 1.5),
      ),
      child: Text(value, style: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink)),
    );
  }
}

/// The bar above a report (`.hdr` without a sheet): the gradient with its
/// lime glow, rounded bottom corners, [leading], a [title] widget and [actions].
class _ReportsBar extends StatelessWidget {
  final Widget leading;
  final Widget title;
  final List<Widget> actions;
  const _ReportsBar({required this.leading, required this.title, this.actions = const []});

  @override
  Widget build(BuildContext context) {
    final topPad = MediaQuery.of(context).padding.top;
    return Container(
      width: double.infinity,
      clipBehavior: Clip.antiAlias,
      decoration: const BoxDecoration(
        gradient: AppColors.evaGradient,
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(30)),
        boxShadow: [BoxShadow(color: Color(0x3D56C221), blurRadius: 30, offset: Offset(0, 12))],
      ),
      child: Stack(
        children: [
          const Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: Alignment(1, -1),
                  radius: 1.15,
                  colors: [Color(0x80D6FF78), Color(0x00D6FF78)],
                  stops: [0, 0.55],
                ),
              ),
            ),
          ),
          const Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: Alignment(-1, 1),
                  radius: 1.2,
                  colors: [Color(0x1AFFFFFF), Color(0x00FFFFFF)],
                  stops: [0, 0.6],
                ),
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(6, topPad + 6, 8, 22),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 46),
              child: Row(
                children: [
                  leading,
                  const SizedBox(width: 12),
                  Expanded(child: title),
                  ...actions.expand((a) => [const SizedBox(width: 4), a]),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// `.ibtn`: a 36px round, borderless icon button (muted; faded when disabled).
/// Download Report as a 38px green-tint icon button; a spinner while the
/// file downloads.
class _DownloadIconBtn extends StatelessWidget {
  final bool busy;
  final VoidCallback onTap;
  const _DownloadIconBtn({required this.busy, required this.onTap});

  @override
  Widget build(BuildContext context) => Tooltip(
        message: 'Download Report',
        child: Material(
          color: AppColors.evaGreen50,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: const BorderSide(color: AppColors.evaGreen200)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: busy ? null : onTap,
            child: SizedBox(
              width: 38,
              height: 38,
              child: Center(
                child: busy
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.evaGreen))
                    : const Icon(Icons.file_download_outlined, size: 20, color: AppColors.evaGreenDark),
              ),
            ),
          ),
        ),
      );
}

class _IBtn extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onTap;
  final String? tooltip;
  final double size;
  const _IBtn({required this.icon, this.onTap, this.tooltip, this.size = 16});

  @override
  Widget build(BuildContext context) {
    final btn = Opacity(
      opacity: onTap == null ? 0.35 : 1,
      child: Material(
        color: Colors.transparent,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(width: 36, height: 36, child: Icon(icon, size: size, color: AppColors.ink3)),
        ),
      ),
    );
    return tooltip == null ? btn : Tooltip(message: tooltip!, child: btn);
  }
}

/// A 32px pill button (schedule logs' Edit / View): green primary or soft.
class _PillBtn extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool primary;
  final VoidCallback onTap;
  const _PillBtn({required this.label, required this.icon, required this.primary, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final fg = primary ? Colors.white : AppColors.ink;
    return Container(
      height: 32,
      decoration: BoxDecoration(
        gradient: primary ? AppColors.buttonGradient : null,
        color: primary ? null : AppColors.surface2,
        borderRadius: BorderRadius.circular(999),
        boxShadow: primary ? const [BoxShadow(color: Color(0x4D56C221), blurRadius: 18, offset: Offset(0, 8))] : null,
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, size: 14, color: fg),
              const SizedBox(width: 8),
              Text(label, style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: fg)),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Filters [campaigns] inclusively by [range] on local calendar day.
List<BroadcastCampaign> filterCampaignsByDateRange(
  List<BroadcastCampaign> campaigns,
  DateTimeRange? range,
) {
  if (range == null) return campaigns;
  final start = DateTime(range.start.year, range.start.month, range.start.day);
  final end = DateTime(range.end.year, range.end.month, range.end.day);

  DateTime? parsePublished(String raw) {
    final s = raw.trim();
    if (s.isEmpty) return null;
    if (RegExp(r'^\d{9,16}$').hasMatch(s)) {
      final n = int.tryParse(s);
      if (n != null) {
        return DateTime.fromMillisecondsSinceEpoch(n > 10000000000 ? n : n * 1000).toLocal();
      }
    }
    final iso = DateTime.tryParse(s);
    if (iso != null && iso.year >= 1970 && iso.year <= 2100) {
      return iso.toLocal();
    }
    final datePart = s.split(RegExp(r'[\sT]')).first;
    final dmy = RegExp(r'^(\d{1,2})[\/\-](\d{1,2})[\/\-](\d{4})$').firstMatch(datePart);
    if (dmy != null) {
      final d = int.tryParse(dmy.group(1)!);
      final m = int.tryParse(dmy.group(2)!);
      final y = int.tryParse(dmy.group(3)!);
      if (d != null && m != null && y != null) return DateTime(y, m, d);
    }
    final ymd = RegExp(r'^(\d{4})[\/\-](\d{1,2})[\/\-](\d{1,2})$').firstMatch(datePart);
    if (ymd != null) {
      final y = int.tryParse(ymd.group(1)!);
      final m = int.tryParse(ymd.group(2)!);
      final d = int.tryParse(ymd.group(3)!);
      if (d != null && m != null && y != null) return DateTime(y, m, d);
    }
    return null;
  }

  return campaigns.where((c) {
    final dt = parsePublished(c.publishedTime);
    if (dt == null) return false;
    final day = DateTime(dt.year, dt.month, dt.day);
    return !day.isBefore(start) && !day.isAfter(end);
  }).toList();
}
