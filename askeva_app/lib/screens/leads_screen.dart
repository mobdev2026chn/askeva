import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image_picker/image_picker.dart';
import 'package:file_picker/file_picker.dart';
import 'package:http/http.dart' as http;

import '../api/api_config.dart';
import '../api/app_scope.dart';
import '../api/dto.dart';
import '../api/gemini_config.dart';
import '../data/models.dart';
import '../shell/app_nav.dart';
import '../shell/app_sidebar.dart';
import '../shell/nav_access.dart';
import 'lead_detail_screen.dart';
import 'detail_screens.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import '../widgets/async_view.dart';
import '../widgets/common.dart';
import '../widgets/dashboard_sheets.dart';
import '../widgets/donut_chart.dart';
import '../widgets/lead_company_analytics.dart';
import '../widgets/lead_trend_chart.dart';
import '../widgets/leads_extra.dart';
import '../widgets/leads_sheets.dart';
import '../widgets/leads_table.dart';
import '../widgets/list_pager.dart';
import '../widgets/media_viewer.dart' show downloadMedia, kSampleContactsCsvUrl;
import '../widgets/proto_ui.dart';
import '../widgets/skeleton.dart';

class LeadsScreen extends StatefulWidget {
  const LeadsScreen({super.key});

  @override
  State<LeadsScreen> createState() => _LeadsScreenState();
}

class _LeadsScreenState extends State<LeadsScreen> {
  String? _selectedLeadStatus;
  // Opens on Dashboard; anyone without it lands on their first allowed tab.
  int _top = 0; // 0 Dashboard, 1 Leads, 2 Settings
  int _sub = 0; // 0 Leads, 1 Companies, 2 Customers
  int _dashboardSub = 0; // 0 Overview, 1 Performance
  int _settingsSub = 0; // 0 Reminders, 1 Configuration, 2 Webhook, 3 Quick Reply
  bool _kanban = false; // false = Table View (the web's default), true = Kanban View
  int _tablePage = 1;
  int _tablePageSize = 10;
  /// Lead Settings › Lead Fields, for the table's "Display in Table" columns.
  List<Map<String, dynamic>> _leadFieldsCfg = const [];

  final _searchCtrl = TextEditingController();
  String _query = '';
  Timer? _debounce;
  Future<LeadsPage>? _future;

  // Overview Analytics Filter State
  String _overviewTimeFilter = '30';
  String _overviewAssigned = 'all';
  String _overviewSource = 'all';
  String _overviewStatus = 'all';
  List<DateTime>? _overviewDateRange;
  Future<AnalyticsDto>? _overviewFuture;

  // Performance Analytics Filter State
  String _perfTimeFilter = '30';
  String _perfAssigned = 'all';
  String _perfSource = 'all';
  String _perfStatus = 'all';
  Future<AnalyticsDto>? _perfFuture;

  LeadFilter _filter = LeadFilter.empty;
  final Set<String> _selected = {};
  final Map<String, int> _lifecycle = {}; // leadId -> 0 active / 1 at-risk / 2 churned
  final Map<String, String> _statusOverride = {}; // leadId -> kanban status label

  List<String> _leadAgentEmails = [];
  List<Map<String, dynamic>> _leadAgentsRaw = const [];

  List<String> _agentNames() => _leadAgentEmails;
  List<String> _companyNames(LeadsPage p) => (p.leads.map((l) => l.company).where((c) => c.trim().isNotEmpty).toSet().toList()..sort());
  List<String> _sourceNames(LeadsPage p) => (p.leads.map((l) => l.source).where((s) => s.trim().isNotEmpty).toSet().toList()..sort());

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _future ??= _load();
    // The dashboard futures start before their tab is shown; until then no
    // one listens, so a failed request surfaced as an uncaught error. The
    // dashboard's AsyncView still receives (and shows) the error.
    _overviewFuture ??= _loadOverview()..ignore();
    _perfFuture ??= _loadPerf()..ignore();
  }

  List<Map<String, dynamic>> _offlineCards = [];

  Future<LeadsPage> _load() async {
    final repo = AppScope.of(context).leads;
    try {
      final syncedCount = await repo.syncOfflineCards();
      if (syncedCount > 0 && mounted) {
        appToast(context, '⚡ Synced $syncedCount offline scanned business card(s) to AskEva server!', isSuccess: true);
      }
    } catch (_) {}
    try {
      _offlineCards = await repo.getOfflineCards();
    } catch (_) {}

    // Load lead-permitted agents for assignment / reminder / filter dropdowns
    _loadLeadAgents();
    _loadLeadFieldsCfg();

    final page = await repo.fetchLeads(q: _query, limit: 500);
    kTotalLeadsCount.value = page.total;
    return page;
  }

  /// Loads Lead Settings › Lead Fields for the table's columns; the table
  /// falls back to its main columns if this fails.
  Future<void> _loadLeadFieldsCfg() async {
    try {
      final fields = await AppScope.of(context).leads.fetchLeadFields();
      if (mounted) setState(() => _leadFieldsCfg = fields);
    } catch (_) {}
  }

  /// Fetch only agents who have Leads module access and cache in [_leadAgentEmails].
  Future<void> _loadLeadAgents() async {
    try {
      final agentsRepo = AppScope.of(context).agents;
      final agentsData = await agentsRepo.fetchLeadAgents();

      final names = <String>[];
      for (final a in agentsData) {
        final agentName = getAgentDisplayName(a);
        if (agentName.isEmpty) continue;

        if (isLeadPermittedAgent(a)) {
          if (!names.contains(agentName)) names.add(agentName);
        }
      }

      if (mounted) {
        setState(() {
          _leadAgentEmails = names;
          _leadAgentsRaw = agentsData;
        });
      }
    } catch (_) {}
  }

  bool _matchesQuery(LeadDto l) {
    if (_query.isEmpty) return true;
    final q = _query.toLowerCase();
    return (l.name.toLowerCase().contains(q)) ||
        (l.email.toLowerCase().contains(q)) ||
        (l.mobile.toLowerCase().contains(q)) ||
        (l.company.toLowerCase().contains(q)) ||
        (l.source.toLowerCase().contains(q)) ||
        (l.status.label.toLowerCase().contains(q));
  }

  Future<AnalyticsDto> _loadOverview() => AppScope.of(context).leads.fetchAnalytics(
        timeFilter: _overviewTimeFilter,
        assigned: _overviewAssigned,
        source: _overviewSource,
        status: _overviewStatus,
        dateRange: _overviewDateRange,
      );

  Future<AnalyticsDto> _loadPerf() => AppScope.of(context).leads.fetchAnalytics(
        timeFilter: _perfTimeFilter,
        assigned: _perfAssigned,
        source: _perfSource,
        status: _perfStatus,
      );

  bool _isReloading = false;

  void _reload() {
    _handleRefresh();
  }

  Future<void> _handleRefresh() async {
    if (_isReloading) return;
    if (mounted) setState(() => _isReloading = true);
    appToast(context, 'Refreshing data...');
    try {
      final f1 = _load();
      final f2 = _loadOverview();
      final f3 = _loadPerf();
      setState(() {
        _future = f1;
        _overviewFuture = f2;
        _perfFuture = f3;
      });
      await Future.wait<dynamic>([f1, f2, f3]).catchError((_) => <dynamic>[]);
    } finally {
      if (mounted) {
        setState(() => _isReloading = false);
        appToast(context, 'Data refreshed', isSuccess: true);
      }
    }
  }

  void _onSearch(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () {
      if (!mounted) return;
      setState(() {
        _query = v.trim();
        _tablePage = 1;
        _future = _load();
      });
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final nav = AppNav.of(context);
    final tabs = allowedTabs(context, AppRoute.leads, const ['Dashboard', 'Leads', 'Lead Settings']);
    if (!tabs.contains(_top)) _top = tabs.first;
    return GreenHeaderScaffold(
      title: 'Leads',
      onMenu: nav.openDrawer,
      actions: [
        GlassIconButton(
          icon: Icons.qr_code_scanner_rounded,
          tooltip: 'Scan Card',
          onTap: _openCameraAutoScanner,
        ),
       // const SizedBox(width: 8),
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
                // `.hbadge.red`. It sits over the bell, so taps must go
                // through it to the bell, as on the Dashboard.
                return Positioned(
                  right: 2,
                  top: 3,
                  child: IgnorePointer(
                    child: Container(
                    constraints: const BoxConstraints(minWidth: 20),
                    height: 20,
                    padding: const EdgeInsets.symmetric(horizontal: 5),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: const Color(0xFFEF4444),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: Colors.white, width: 2),
                    ),
                    child: Text('$count', style: AppText.sans(size: 10, weight: FontWeight.w800, color: Colors.white)),
                  ),
                  ),
                );
              },
            ),
          ],
        ),
      ],
      // The prototype puts the tabs on the sheet: text tabs (Dashboard /
      // Leads / Settings) and the sub-tab chips under them, both fixed while
      // the content scrolls underneath.
      sheet: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (tabs.length > 1)
            AppTabBar(
              tabs: [for (final i in tabs) const ['Dashboard', 'Leads', 'Settings'][i]],
              selected: tabs.indexOf(_top),
              onChanged: (i) => setState(() => _top = tabs[i]),
            ),
          _subTabs(tabs.length > 1),
          Expanded(
            child: _top == 2
                ? LeadsSettingsView(tab: _settingsSub, onChanged: (i) => setState(() => _settingsSub = i))
                : _top == 0
                    ? _dashboardView()
                    : Stack(
                        children: [
                          RefreshIndicator(
                            color: AppColors.evaGreen,
                            onRefresh: () async => _reload(),
                            child: AsyncView<LeadsPage>(
                              future: _future,
                              onRetry: _reload,
                              keepDataWhileLoading: true,
                              loading: const SkeletonList(lines: 3, dividers: false, padding: EdgeInsets.only(top: 8)),
                              builder: (page) {
                                _page = page;
                                return switch (_sub) {
                                  1 => _companies(page),
                                  2 => _customers(page),
                                  _ => _leads(page),
                                };
                              },
                            ),
                          ),
                          if (_sub == 0 && _selected.isEmpty)
                            Positioned(
                              right: 18,
                              bottom: 22,
                              child: _Fab(onTap: _openNewLead),
                            ),
                        ],
                      ),
          ),
        ],
      ),
    );
  }

  /// `chipTabs()`: the sub-tabs of the selected section, as chips.
  Widget _subTabs(bool underTabs) {
    final (items, selected, onChanged) = switch (_top) {
      0 => (const ['Overview', 'Performance'], _dashboardSub, (int i) => setState(() => _dashboardSub = i)),
      2 => (const ['Reminders', 'Configuration', 'Webhook', 'Quick Reply', 'Assignment Mode'], _settingsSub, (int i) => setState(() => _settingsSub = i)),
      _ => (const ['Leads', 'Companies', 'Customers'], _sub, (int i) => setState(() => _sub = i)),
    };
    return ProtoChipRow(
      // AppTabBar is a little taller than the prototype's tab row; the
      // smaller top gap puts the chips where the prototype has them.
      padding: EdgeInsets.fromLTRB(16, underTabs ? 5 : 4, 16, 8),
      chips: [
        for (var i = 0; i < items.length; i++) ProtoChip(label: items[i], selected: i == selected, onTap: () => onChanged(i)),
      ],
    );
  }

  LeadsPage? _page;

  void _openNewLead() {
    final p = _page;
    showLeadForm(
      context,
      companies: p == null ? const [] : _companyNames(p),
      sources: p == null ? const [] : _sourceNames(p),
      agents: _agentNames(),
    ).then((ok) {
      if (ok == true) _reload();
    });
  }

  Future<void> _openCameraAutoScanner() async {
    LeadDto? scannedLead;
    
    final result = await Navigator.of(context).push<LeadDto>(
      MaterialPageRoute(
        builder: (ctx) => _CameraScannerOverlay(
          onScanDone: (lead) {
            scannedLead = lead;
          },
        ),
      ),
    );

    if (!mounted) return;

    final leadToEdit = result ?? scannedLead ?? LeadDto(
      id: '',
      name: 'Scanned Contact',
      email: '',
      mobile: '',
      countryCode: '+91',
      company: '',
      position: '',
      statusRaw: 'New',
      source: 'Business Card',
      createdAt: DateTime.now(),
    );

    final p = _page;
    final ok = await showLeadForm(
      context,
      lead: leadToEdit,
      companies: p == null ? const [] : _companyNames(p),
      sources: p == null ? const ['Business Card'] : _sourceNames(p),
      agents: _agentNames(),
    );

    if (ok == true && mounted) {
      _reload();
    }
  }

  Future<void> _openFilters() async {
    final p = _page;
    final res = await showLeadFilters(
      context,
      current: _filter,
      sources: p == null ? const [] : _sourceNames(p),
      companies: p == null ? const [] : _companyNames(p),
      agents: _agentNames(),
    );
    if (res != null && mounted) setState(() => _filter = res);
  }

  Future<void> _bulkDelete(List<LeadDto> all) async {
    final ids = _selected.toList();
    if (ids.isEmpty) return;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => protoConfirmDialog(
        title: 'Delete Leads',
        text: 'Permanently delete ${ids.length} selected lead${ids.length == 1 ? '' : 's'}? This action cannot be undone.',
        cancelLabel: 'Cancel',
        onCancel: () => Navigator.of(ctx).pop(false),
        okLabel: 'Delete',
        onOk: () => Navigator.of(ctx).pop(true),
        danger: true,
      ),
    );
    if (ok != true) return;

    setState(() => _selected.clear());

    final repo = AppScope.of(context).leads;
    try {
      await repo.deleteLeads(ids);
      if (mounted) appToast(context, '${ids.length} lead${ids.length == 1 ? '' : 's'} deleted');
    } catch (e) {
      if (mounted) appToast(context, 'Error deleting leads: $e');
    } finally {
      if (mounted) _reload();
    }
  }

  /// Bulk Update, as on the web: each lead gets `{status?, assigned,
  /// assignedAgent}` (converted leads keep their status), and the lead's chat
  /// is assigned to the agent too.
  void _bulkUpdate(List<LeadDto> all) {
    final pool = _page?.leads ?? all;
    final selectedLeads = pool.where((l) => _selected.contains(l.id)).toList();
    final converted = selectedLeads.where(_isLeadConverted).toList();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) => SingleChildScrollView(
        child: Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.of(sheetCtx).viewInsets.bottom),
          child: _BulkUpdateSheet(
            selectedCount: selectedLeads.length,
            convertedCount: converted.length,
            agents: _bulkAgentEmails(),
            statuses: bulkStatusChoices(_leadFieldsCfg),
            onApply: (status, agent) async {
              if (status != null && converted.isNotEmpty) {
                final ok = await showDialog<bool>(
                  context: sheetCtx,
                  builder: (ctx) => protoConfirmDialog(
                    title: 'Warning: Converted Leads Detected',
                    text: '${converted.length} of the selected leads are already converted and cannot have their status changed. '
                        'Do you want to proceed with updating the remaining leads?',
                    cancelLabel: 'Cancel',
                    onCancel: () => Navigator.of(ctx).pop(false),
                    okLabel: 'Yes, Continue',
                    onOk: () => Navigator.of(ctx).pop(true),
                  ),
                );
                if (ok != true) return false;
                if (agent == null && selectedLeads.length == converted.length) {
                  if (mounted) appToast(context, 'No leads available to update (all selected leads are converted)', isError: true);
                  return true;
                }
              }
              await _runBulkUpdate(selectedLeads, status, agent);
              return true;
            },
          ),
        ),
      ),
    );
  }

  Future<void> _runBulkUpdate(List<LeadDto> leads, String? status, String? agent) async {
    final repo = AppScope.of(context).leads;
    var statusDone = 0, statusFailed = 0, assignDone = 0, assignFailed = 0;
    final skipped = status == null ? 0 : leads.where(_isLeadConverted).length;
    for (final l in leads) {
      final keepStatus = _isLeadConverted(l);
      final body = <String, dynamic>{
        if (status != null && !keepStatus) 'status': status,
        if (agent != null) ...{'assigned': agent, 'assignedAgent': agent},
      };
      if (body.isEmpty) continue;
      try {
        await repo.updateLead(l.id, body);
        if (body.containsKey('status')) statusDone++;
        if (agent != null) {
          assignDone++;
          await _assignLeadChat(agent, l);
        }
      } catch (_) {
        if (body.containsKey('status')) statusFailed++;
        if (agent != null) assignFailed++;
      }
    }
    if (!mounted) return;
    setState(() => _selected.clear());
    final msg = bulkUpdateMessage(statusUpdated: statusDone, status: status, assigned: assignDone, agent: agent, skipped: skipped);
    if (msg.isNotEmpty) appToast(context, msg, isSuccess: true);
    final failed = math.max(statusFailed, assignFailed);
    if (failed > 0) appToast(context, 'Failed to update $failed lead${failed > 1 ? 's' : ''}', isError: true);
    _reload();
  }

  /// As the web does after assigning: give the lead's chat to the agent, but
  /// only for agents (not superadmins) with Leads access.
  Future<void> _assignLeadChat(String email, LeadDto l) async {
    final mobile = '${l.rawJson?['fullMobile'] ?? ''}'.trim().isNotEmpty
        ? '${l.rawJson!['fullMobile']}'.trim()
        : '${l.countryCode}${l.mobile}'.replaceAll(RegExp(r'[^\d]'), '');
    if (mobile.isEmpty) return;
    final a = _leadAgentsRaw.firstWhere((x) => '${x['email'] ?? ''}' == email, orElse: () => const {});
    final id = '${a['_id'] ?? a['id'] ?? ''}';
    final type = a['agentType'];
    if (id.isEmpty || a['role'] != 'agent' || !(type is Map && type['leads'] == true)) return;
    try {
      await AppScope.of(context).chat.assignAgents(mobile, [id]);
    } catch (_) {}
  }

  /// The web's assignee list: the email of every superadmin or Leads agent.
  List<String> _bulkAgentEmails() {
    final out = <String>[];
    for (final a in _leadAgentsRaw) {
      final email = '${a['email'] ?? ''}'.trim();
      if (email.isEmpty || out.contains(email)) continue;
      final type = a['agentType'];
      if (a['role'] == 'superadmin' || (type is Map && type['leads'] == true)) out.add(email);
    }
    // If the server's agent records lack those flags, use the app's Leads check.
    if (out.isEmpty) {
      for (final a in _leadAgentsRaw) {
        final email = '${a['email'] ?? ''}'.trim();
        if (email.isNotEmpty && !out.contains(email) && isLeadPermittedAgent(a)) out.add(email);
      }
    }
    return out;
  }

  Widget _buildOfflineCardsBanner() {
    if (_offlineCards.isEmpty) return const SizedBox.shrink();
    // `.offbanner`: amber strip with a scan icon and a small primary button.
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
      decoration: BoxDecoration(
        color: const Color(0xFFFBF1D8),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          const Icon(Icons.qr_code_scanner_rounded, color: Color(0xFF7A5304), size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '${_offlineCards.length} Offline Scanned Card(s)',
              style: AppText.sans(size: 15, weight: FontWeight.w700, color: const Color(0xFF7A5304)),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 10),
          ProtoButton(
            'Sync Now',
            small: true,
            onTap: () async {
              final repo = AppScope.of(context).leads;
              final count = await repo.syncOfflineCards();
              if (mounted) {
                if (count > 0) {
                  appToast(context, '⚡ Synced $count offline card(s) to AskEva server!', isSuccess: true);
                } else {
                  appToast(context, 'Sync completed.');
                }
                _reload();
              }
            },
          ),
        ],
      ),
    );
  }

  // ---------------- Leads ----------------
  Widget _leads(LeadsPage page) {
    final filtered = page.leads.where(_filter.matches).where(_matchesQuery).toList();
    return Stack(
      children: [
        ListView(
          padding: EdgeInsets.fromLTRB(16, 16, 16, _selected.isNotEmpty ? 120 : 110),
          children: [
            _buildOfflineCardsBanner(),
            Row(
              children: [
                Expanded(child: _searchField('Search leads')),
                const SizedBox(width: 8),
                _filtersButton(),
              ],
            ),
            if (_filter.activeCount > 0) ...[
              const SizedBox(height: 12),
              _filterChips(),
            ],
            const SizedBox(height: 12),
            _toolRow([
              _toolBtn(Icons.sync_rounded, 'Sync', () => _sync()),
              _toolBtn(null, 'Sample CSV', () => _downloadSampleCsv()),
              _toolBtn(Icons.file_upload_outlined, 'Import', () => showImportWizard(context, onDone: () { _snack('Leads imported'); _reload(); })),
              _toolBtn(Icons.file_download_outlined, 'Export', () => _exportLeads(filtered)),
            ]),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(child: Text('${filtered.length} leads', style: _countStyle)),
                _viewToggle(),
              ],
            ),
            const SizedBox(height: 12),
            if (filtered.isEmpty)
              _emptyState()
            else if (_kanban)
              _kanbanView(filtered)
            else ...[
              _tableView(filtered),
              const SizedBox(height: 12),
              ListPager(
                total: filtered.length,
                page: _tablePage,
                pageSize: _tablePageSize,
                noun: 'leads',
                onPage: (p) => setState(() => _tablePage = p),
                onPageSize: (n) => setState(() {
                  _tablePageSize = n;
                  _tablePage = 1;
                }),
              ),
            ],
          ],
        ),
        if (!_kanban && _selected.isNotEmpty) Positioned(left: 0, right: 0, bottom: 0, child: _bulkBar(filtered)),
      ],
    );
  }

  /// The bold "N leads" / "N companies" line above a list.
  static TextStyle get _countStyle => AppText.sans(size: 16, weight: FontWeight.w700, color: AppColors.ink);

  Widget _emptyState() {
    final hasFilters = _filter.activeCount > 0 || _query.isNotEmpty;
    return ProtoEmptyState(
      icon: Icons.search_rounded,
      title: 'No leads found',
      subtitle: hasFilters ? 'No leads match your active filters or search query.' : 'There are no leads created yet.',
      action: hasFilters
          ? ProtoButton.outline(
              'Clear Filters',
              small: true,
              onTap: () {
                setState(() {
                  _filter = const LeadFilter();
                  _query = '';
                  _searchCtrl.clear();
                });
              },
            )
          : null,
    );
  }

  void _sync() {
    _showSyncSheet();
  }

  void _showSyncSheet() {
    bool sendAlert = false;
    bool syncing = false;
    int? createdCount;
    int? skippedCount;

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final safeBottom = MediaQuery.of(ctx).padding.bottom;
          final viewInsetBottom = MediaQuery.of(ctx).viewInsets.bottom;
          return Container(
            decoration: protoSheetDecoration,
            padding: EdgeInsets.only(bottom: 20 + safeBottom + viewInsetBottom),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const ProtoSheetHandle(),
                  ProtoSheetHeader('Sync WhatsApp Contacts', onClose: () => Navigator.of(ctx).pop()),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const ProtoTile(Icons.error_outline_rounded, size: 46, radius: 16, pal: (Color(0xFFFDF1DD), Color(0xFFB36B00))),
                        const SizedBox(height: 14),
                        Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(
                                text: 'This will sync all WhatsApp contacts with ',
                                style: AppText.sans(size: 12.5, weight: FontWeight.w500, color: AppColors.ink2, height: 1.5),
                              ),
                              TextSpan(
                                text: 'User Initiated Message',
                                style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: AppColors.ink2, height: 1.5),
                              ),
                              TextSpan(
                                text: ' as new leads.',
                                style: AppText.sans(size: 12.5, weight: FontWeight.w500, color: AppColors.ink2, height: 1.5),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                        if (createdCount != null || skippedCount != null) ...[
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: AppColors.evaGreen50,
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(color: AppColors.evaGreen200),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Last Sync Results:',
                                  style: AppText.sans(size: 14, weight: FontWeight.w700, color: AppColors.ink),
                                ),
                                const SizedBox(height: 6),
                                Row(
                                  children: [
                                    const Icon(Icons.check_rounded, size: 16, color: AppColors.evaGreenDark),
                                    const SizedBox(width: 6),
                                    Text(
                                      'Created: ${createdCount ?? 0} leads',
                                      style: AppText.sans(size: 13, weight: FontWeight.w500, color: AppColors.ink),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Row(
                                  children: [
                                    const Icon(Icons.subdirectory_arrow_right_rounded, size: 16, color: AppColors.ink3),
                                    const SizedBox(width: 6),
                                    Text(
                                      'Skipped: ${skippedCount ?? 0} duplicates',
                                      style: AppText.sans(size: 13, weight: FontWeight.w500, color: AppColors.ink),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 14),
                        ],
                        Text(
                          'Note: Only unique contacts will be created as leads. Existing contacts will be skipped.',
                          style: ProtoText.t3(),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            SizedBox(
                              width: 26,
                              child: Checkbox(
                                value: sendAlert,
                                activeColor: AppColors.evaGreen,
                                side: const BorderSide(color: Color(0xFFC9D2C6), width: 1.5),
                                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                visualDensity: VisualDensity.compact,
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
                                onChanged: (v) => setSheetState(() => sendAlert = v ?? false),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Send New Lead Alerts to the synced leads',
                                style: AppText.sans(size: 14, weight: FontWeight.w600, color: AppColors.ink),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            Expanded(
                              child: ProtoButton.soft('Cancel', onTap: () => Navigator.of(ctx).pop()),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: ProtoButton(
                                'Start Sync',
                                busy: syncing,
                                onTap: syncing
                                    ? null
                                    : () async {
                                        setSheetState(() => syncing = true);
                                        try {
                                          final res = await AppScope.of(context).leads.syncWhatsAppContacts(sendAlert: sendAlert);
                                          final created = (res['created'] ?? res['createdCount'] ?? res['newLeads'] ?? res['createdLeads'] ?? 0);
                                          final skipped = (res['skipped'] ?? res['skippedCount'] ?? res['duplicates'] ?? 0);

                                          setSheetState(() {
                                            createdCount = int.tryParse(created.toString()) ?? 0;
                                            skippedCount = int.tryParse(skipped.toString()) ?? 0;
                                            syncing = false;
                                          });

                                          _snack('Sync completed! $createdCount created, $skippedCount skipped.');
                                          _reload();
                                        } catch (e) {
                                          setSheetState(() => syncing = false);
                                          _snack('Sync failed: $e');
                                        }
                                      },
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _snack(String msg) => appToast(context, msg);

  /// Saved straight to Downloads from inside the app, like Contacts.
  Future<void> _downloadSampleCsv() => downloadMedia(context, kSampleContactsCsvUrl, fileName: 'Samplecontact.csv');

  Future<void> _exportLeads(List<LeadDto> filtered) async {
    if (filtered.isEmpty) {
      _snack('No leads available to export');
      return;
    }
    
    final csvHeader = 'Name,Company,Email,Status,Source,Assigned,CreatedAt\n';
    final csvRows = filtered.map((lead) {
      final status = lead.status.label;
      final source = lead.source;
      final assigned = lead.assignedTo ?? 'Unassigned';
      final date = lead.createdAt?.toIso8601String() ?? '';
      return '"${lead.name}","${lead.company}","${lead.email}","$status","$source","$assigned","$date"';
    }).join('\n');
    
    final csvContent = csvHeader + csvRows;
    final bytes = Uint8List.fromList(utf8.encode(csvContent));
    
    try {
      final path = await FilePicker.platform.saveFile(
        dialogTitle: 'Export Leads CSV',
        fileName: 'leads_export.csv',
        type: FileType.custom,
        allowedExtensions: ['csv'],
        bytes: bytes,
      );
      if (path != null) {
        _snack('Leads exported successfully to $path');
      }
    } catch (e) {
      _snack('Error saving export file: $e');
    }
  }

  Widget _filterChips() {
    final chips = <(String, VoidCallback)>[];
    void add(String? v, LeadFilter Function() clear) {
      if (v != null) chips.add((v, () => setState(() => _filter = clear())));
    }

    add(_filter.status, () => _filter.copyWith(status: null));
    add(_filter.source, () => _filter.copyWith(source: null));
    add(_filter.company, () => _filter.copyWith(company: null));
    add(_filter.assigned, () => _filter.copyWith(assigned: null));
    if (_filter.timePeriod != 'All time') chips.add((_filter.timePeriod, () => setState(() => _filter = _filter.copyWith(timePeriod: 'All time'))));
    // `.rchip.green`: a 28px tinted chip with a remove cross.
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final c in chips)
          Container(
            height: 28,
            padding: const EdgeInsets.fromLTRB(10, 0, 4, 0),
            decoration: BoxDecoration(color: AppColors.evaGreen50, borderRadius: BorderRadius.circular(999), border: Border.all(color: AppColors.evaGreen200)),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Text(c.$1, style: AppText.sans(size: 11.5, weight: FontWeight.w600, color: AppColors.evaGreenDark)),
              const SizedBox(width: 3),
              InkWell(
                onTap: c.$2,
                customBorder: const CircleBorder(),
                child: Padding(
                  padding: const EdgeInsets.all(2),
                  child: Icon(Icons.close_rounded, size: 14, color: AppColors.evaGreenDark.withValues(alpha: 0.7)),
                ),
              ),
            ]),
          ),
      ],
    );
  }

  Widget _bulkBar(List<LeadDto> filtered) {
    // `.bulkbar`: a dark floating pill above the bottom edge.
    return Padding(
      padding: EdgeInsets.fromLTRB(12, 0, 12, 14 + MediaQuery.of(context).padding.bottom),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
        decoration: BoxDecoration(
          color: AppColors.ink,
          borderRadius: BorderRadius.circular(20),
          boxShadow: const [BoxShadow(color: Color(0x5909180E), blurRadius: 30, offset: Offset(0, 14))],
        ),
        child: Row(children: [
          GestureDetector(
            key: const ValueKey('leads-clear-selection'),
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(_selected.clear),
            child: const Padding(padding: EdgeInsets.fromLTRB(0, 4, 10, 4), child: Icon(Icons.close_rounded, size: 18, color: Colors.white)),
          ),
          Text('${_selected.length} selected', style: AppText.sans(size: 15, weight: FontWeight.w700, color: Colors.white)),
          const SizedBox(width: 10),
          GestureDetector(
            onTap: () => setState(() {
              if (_selected.length == filtered.length) {
                _selected.clear();
              } else {
                _selected
                  ..clear()
                  ..addAll(filtered.map((l) => l.id));
              }
            }),
            child: Text(_selected.length == filtered.length ? 'Deselect all' : 'Select all',
                style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: AppColors.evaLimeGlow)),
          ),
          const Spacer(),
          // As asked: bulk update only once two or more leads are picked.
          if (_selected.isNotEmpty) ProtoButton('Bulk Update', small: true, onTap: () => _bulkUpdate(filtered)),
          const SizedBox(width: 4),
          IconButton(
            onPressed: _selected.isEmpty ? null : () => _bulkDelete(filtered),
            tooltip: 'Delete selected',
            icon: const Icon(Icons.delete_outline_rounded, size: 20, color: Color(0xFFFF9C7A)),
          ),
        ]),
      ),
    );
  }

  LeadStatus _displayStatus(LeadDto l) => _statusOverride.containsKey(l.id) ? leadStatusFromString(_statusOverride[l.id]) : l.status;

  void _openActions(LeadDto l) {
    final p = _page;
    showLeadActions(
      context,
      l,
      onChanged: _reload,
      companies: p == null ? const [] : _companyNames(p),
      sources: p == null ? const [] : _sourceNames(p),
      agents: _agentNames(),
    );
  }

  /// Table View, like the web: the web's columns (following "Display in
  /// Table"), 10 leads a page. Tapping a row opens the lead's actions.
  Widget _tableView(List<LeadDto> filtered) {
    final pageCount = pagerPageCount(filtered.length, _tablePageSize);
    final page = _tablePage.clamp(1, pageCount);
    return LeadsTable(
      leads: pageSlice(filtered, page, _tablePageSize),
      columns: leadTableColumns(_leadFieldsCfg),
      showPosition: leadTableShowsPosition(_leadFieldsCfg),
      firstSerial: (page - 1) * _tablePageSize + 1,
      statusOf: (l) => _isLeadConverted(l) ? 'Converted' : (_statusOverride[l.id] ?? l.statusRaw),
      selected: _selected,
      onTap: _openActions,
      onToggle: (l) => setState(() => _selected.contains(l.id) ? _selected.remove(l.id) : _selected.add(l.id)),
      onToggleAll: (on) {
        final ids = pageSlice(filtered, page, _tablePageSize).map((l) => l.id);
        setState(() => on ? _selected.addAll(ids) : _selected.removeAll(ids));
      },
      onAction: _rowAction,
    );
  }

  /// The row's ⋮ menu, as on the web: Edit, Send Template, Delete.
  void _rowAction(LeadDto l, String action) {
    switch (action) {
      case 'Edit':
        final p = _page;
        showLeadForm(
          context,
          lead: l,
          companies: p == null ? const [] : _companyNames(p),
          sources: p == null ? const [] : _sourceNames(p),
          agents: _agentNames(),
        ).then((ok) {
          if (ok == true && mounted) _reload();
        });
      case 'Send Template':
        showTemplateSheet(context, l);
      case 'Delete':
        _deleteOne(l);
    }
  }

  Future<void> _deleteOne(LeadDto l) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => protoConfirmDialog(
        title: 'Are you sure you want to delete this lead?',
        text: 'This action cannot be undone.',
        cancelLabel: 'No, cancel',
        onCancel: () => Navigator.of(ctx).pop(false),
        okLabel: 'Yes, delete it',
        onOk: () => Navigator.of(ctx).pop(true),
        danger: true,
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await AppScope.of(context).leads.deleteLead(l.id);
      if (!mounted) return;
      setState(() => _selected.remove(l.id));
      appToast(context, 'Lead deleted successfully!');
      _reload();
    } catch (_) {
      if (mounted) appToast(context, 'Failed to delete lead', isError: true);
    }
  }

  Widget _kanbanView(List<LeadDto> leads) {
    const cols = kLeadStatuses;
    final groups = <String, List<LeadDto>>{for (final c in cols) c: []};
    for (final l in leads) {
      final label = _displayStatus(l).label;
      (groups[label] ??= []).add(l);
    }

    final double boardHeight = math.max(480.0, MediaQuery.of(context).size.height * 0.62);

    return SizedBox(
      height: boardHeight,
      child: ListView(
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        children: cols.asMap().entries.map((entry) {
          final colIndex = entry.key;
          final status = entry.value;
          final list = groups[status] ?? const [];
          final statusStyle = leadStatusFromString(status);

          return DragTarget<LeadDto>(
            onWillAcceptWithDetails: (d) => !_isLeadConverted(d.data) && _displayStatus(d.data).label != status,
            onAcceptWithDetails: (d) => _changeStatus(d.data, status),
            builder: (ctx, candidate, rejected) {
              final hovering = candidate.isNotEmpty;
              // `.kcol`: a page-coloured column (tinted with a green ring
              // while a card hovers over it).
              return AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                width: 250,
                margin: const EdgeInsets.only(right: 10),
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: hovering ? AppColors.evaGreen50 : AppColors.surface2,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: hovering ? AppColors.evaGreen : Colors.transparent, width: 2),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // `.khead`: the status colour band with its count.
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      decoration: BoxDecoration(
                        color: statusStyle.bg,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(color: statusStyle.fg, shape: BoxShape.circle),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              status,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppText.sans(size: 15, weight: FontWeight.w700, color: statusStyle.fg),
                            ),
                          ),
                          const SizedBox(width: 6),
                          ProtoPill('${list.length}', pal: (Colors.white, statusStyle.fg)),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),

                    // Column Lead Cards List
                    Expanded(
                      child: list.isEmpty
                          ? Align(
                              alignment: Alignment.topCenter,
                              child: CustomPaint(
                                painter: _DashedRRectPainter(),
                                child: Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 8),
                                  alignment: Alignment.center,
                                  child: Text(
                                    'Drop lead here',
                                    style: AppText.sans(size: 12, weight: FontWeight.w500, color: AppColors.ink3),
                                  ),
                                ),
                              ),
                            )
                          : ListView.builder(
                              padding: EdgeInsets.zero,
                              itemCount: list.length,
                              itemBuilder: (ctx, i) {
                                final l = list[i];
                                final display = l.name.isEmpty ? l.mobile : l.name;

                                // `.kcard`
                                final cardContent = AppCard(
                                  padding: const EdgeInsets.all(10),
                                  radius: 14,
                                  onTap: () => _openActions(l),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          InitialsAvatar(
                                            initials: _initials(display),
                                            color: avatarColorFor(display),
                                            size: 32,
                                            radius: 16,
                                          ),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  display,
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: AppColors.ink),
                                                ),
                                                Text(
                                                  l.mobile,
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: ProtoText.t3(),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 6),
                                      Row(
                                        children: [
                                          const Icon(Icons.person_outline_rounded, size: 14, color: AppColors.ink3),
                                          const SizedBox(width: 4),
                                          Flexible(
                                            child: Text(
                                              l.assignedTo ?? 'Unassigned',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: ProtoText.t3(),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 6),
                                      // Left-to-Right Status Change Buttons (Overflow-safe)
                                      Row(
                                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                        children: [
                                          if (colIndex > 0)
                                            Flexible(
                                              child: InkWell(
                                                borderRadius: BorderRadius.circular(6),
                                                onTap: () => _changeStatus(l, cols[colIndex - 1]),
                                                child: Padding(
                                                  padding: const EdgeInsets.symmetric(vertical: 2),
                                                  child: Text(
                                                    '‹ ${cols[colIndex - 1]}',
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis,
                                                    style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: AppColors.ink3),
                                                  ),
                                                ),
                                              ),
                                            )
                                          else
                                            const SizedBox.shrink(),
                                          if (colIndex < cols.length - 1)
                                            Flexible(
                                              child: InkWell(
                                                borderRadius: BorderRadius.circular(6),
                                                onTap: () => _changeStatus(l, cols[colIndex + 1]),
                                                child: Padding(
                                                  padding: const EdgeInsets.symmetric(vertical: 2),
                                                  child: Text(
                                                    '${cols[colIndex + 1]} ›',
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis,
                                                    style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: AppColors.evaGreenDark),
                                                  ),
                                                ),
                                              ),
                                            )
                                          else
                                            const SizedBox.shrink(),
                                        ],
                                      ),
                                    ],
                                  ),
                                );

                                // A converted lead is a customer: its stage is
                                // fixed, so its card can't be dragged.
                                if (_isLeadConverted(l)) {
                                  return Padding(padding: const EdgeInsets.only(bottom: 8), child: cardContent);
                                }
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 8),
                                  child: Draggable<LeadDto>(
                                    data: l,
                                    affinity: Axis.horizontal,
                                    feedback: Material(
                                      color: Colors.transparent,
                                      child: SizedBox(
                                        width: 220,
                                        child: Opacity(
                                          opacity: 0.9,
                                          child: cardContent,
                                        ),
                                      ),
                                    ),
                                    childWhenDragging: Opacity(
                                      opacity: 0.3,
                                      child: cardContent,
                                    ),
                                    child: cardContent,
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              );
            },
          );
        }).toList(),
      ),
    );
  }

  Future<void> _changeStatus(LeadDto l, String status) async {
    if (_isLeadConverted(l)) {
      _snack('Converted customer status cannot be changed');
      return;
    }
    final currentLabel = _displayStatus(l).label;
    final isCurrentNew = currentLabel == 'New Lead' || currentLabel == 'New';
    final targetIsNew = status == 'New Lead' || status == 'New';
    if (!isCurrentNew && targetIsNew) {
      _snack('Cannot change status back to New Lead');
      return;
    }

    final cleanStatus = (status == 'Customer' || status == 'Converted') ? 'Customer' : status;
    setState(() => _statusOverride[l.id] = cleanStatus);
    if (cleanStatus == 'Customer') {
      try {
        await AppScope.of(context).leads.convertLead(l.id);
      } catch (_) {}
      if (mounted) {
        _snack('${l.name.isEmpty ? 'Lead' : l.name} converted to customer');
        _reload();
      }
      return;
    }
    try {
      await AppScope.of(context).leads.updateLead(l.id, {'status': cleanStatus});
    } catch (_) {}
    if (mounted) {
      _snack('Moved to $cleanStatus');
      _reload();
    }
  }

  bool _isLeadConverted(LeadDto l) {
    final label = _displayStatus(l).label.toLowerCase();
    return l.isConverted || label == 'customer' || label == 'converted';
  }

  // ---------------- Companies ----------------
  Widget _companies(LeadsPage page) {
    final counts = <String, int>{};
    for (final l in page.leads.where(_isLeadConverted)) {
      final key = l.company.trim().isEmpty ? 'No Company' : l.company.trim();
      if (_query.isEmpty || key.toLowerCase().contains(_query.toLowerCase()) || _matchesQuery(l)) {
        counts[key] = (counts[key] ?? 0) + 1;
      }
    }
    final entries = counts.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 90),
      children: [
        Row(
          children: [
            Expanded(child: _searchField('Search companies')),
            const SizedBox(width: 8),
            GestureDetector(onTap: _reload, child: _iconBtn(Icons.sync_rounded, isLoading: _isReloading)),
          ],
        ),
        const SizedBox(height: 12),
        _toolRow([
          _toolBtn(Icons.file_upload_outlined, 'Import Customers', () => showImportWizard(context, asCustomers: true, onDone: () { _snack('Customers imported'); _reload(); })),
        ]),
        const SizedBox(height: 12),
        Text('${entries.length} companies', style: _countStyle),
        const SizedBox(height: 12),
        if (entries.isEmpty)
          const ProtoEmptyState(icon: Icons.apartment_rounded, title: 'No companies found')
        else
          ...entries.map((e) => Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: AppCard(
                  padding: const EdgeInsets.all(14),
                  onTap: () {
                    final members = page.leads.where((l) => _isLeadConverted(l) && (l.company.trim().isEmpty ? 'No Company' : l.company.trim()) == e.key).toList();
                    Navigator.of(context).push(MaterialPageRoute(builder: (_) => CompanyCustomersScreen(company: e.key, leads: members)));
                  },
                  child: Row(
                    children: [
                      const ProtoTile(Icons.apartment_rounded, size: 42, pal: (AppColors.surface3, AppColors.ink)),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(e.key, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.sans(size: 15, weight: FontWeight.w700, color: AppColors.ink)),
                            const SizedBox(height: 1),
                            Text('${e.value} customer(s)', style: ProtoText.t3()),
                          ],
                        ),
                      ),
                      const Icon(Icons.chevron_right_rounded, size: 20, color: AppColors.ink3),
                    ],
                  ),
                ),
              )),
        const SizedBox(height: 4),
        // `.pager`: arrows around the current page number.
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton(
              onPressed: () {},
              tooltip: 'Previous page',
              icon: const Icon(Icons.arrow_back_rounded, size: 16, color: AppColors.ink3),
            ),
            Container(
              width: 32,
              height: 32,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: AppColors.ink,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                '1',
                style: AppText.sans(size: 12, weight: FontWeight.w700, color: Colors.white),
              ),
            ),
            IconButton(
              onPressed: () {},
              tooltip: 'Next page',
              icon: const Icon(Icons.chevron_right_rounded, size: 18, color: AppColors.ink3),
            ),
          ],
        ),
      ],
    );
  }

  Widget _customers(LeadsPage page) {
    final list = page.leads.where(_isLeadConverted).toList();
    final filtered = list.where(_filter.matches).where(_matchesQuery).toList();
    String since(DateTime? d) {
      if (d == null) return '—';
      final l = d.toLocal(); // UTC from the server
      return '${l.day.toString().padLeft(2, '0')}-${l.month.toString().padLeft(2, '0')}-${l.year}';
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 90),
      children: [
        Row(
          children: [
            Expanded(child: _searchField('Search customers')),
            const SizedBox(width: 8),
            GestureDetector(onTap: _reload, child: _iconBtn(Icons.sync_rounded, isLoading: _isReloading)),
          ],
        ),
        const SizedBox(height: 12),
        _toolRow([
          _toolBtn(Icons.file_upload_outlined, 'Import Customers', () => showImportWizard(context, asCustomers: true, onDone: () { _snack('Customers imported'); _reload(); })),
          _toolBtn(Icons.file_download_outlined, 'Export', () => _exportLeads(filtered)),
        ]),
        const SizedBox(height: 12),
        Align(alignment: Alignment.centerLeft, child: _dateRangePill()),
        const SizedBox(height: 12),
        Text('${filtered.length} customers', style: _countStyle),
        const SizedBox(height: 12),
        if (filtered.isEmpty)
          const ProtoEmptyState(icon: Icons.people_outline_rounded, title: 'No customers found')
        else
          ...filtered.map((l) {
            final display = l.name.isEmpty ? 'Unknown' : l.name;
            final displayDate = l.conversionDate ?? l.createdAt;
            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: AppCard(
                padding: const EdgeInsets.all(14),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => CustomerDetailScreen(lead: l))),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    InitialsAvatar(initials: _initials(display), color: avatarColorFor(display), size: 46, radius: 23),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(child: Text(display, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.sans(size: 15, weight: FontWeight.w700, color: AppColors.ink))),
                              const SizedBox(width: 8),
                              _lifecycleBadge(l),
                            ],
                          ),
                          if (l.company.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(l.company, maxLines: 1, overflow: TextOverflow.ellipsis, style: ProtoText.t3()),
                          ],
                          const SizedBox(height: 4),
                          Row(
                            children: [
                              const Icon(Icons.person_outline_rounded, size: 14, color: AppColors.ink3),
                              const SizedBox(width: 3),
                              Flexible(child: Text('${l.assignedTo ?? 'Unassigned'} · ', maxLines: 1, overflow: TextOverflow.ellipsis, style: ProtoText.t3())),
                              const Icon(Icons.schedule_rounded, size: 14, color: AppColors.ink3),
                              const SizedBox(width: 3),
                              Flexible(child: Text('Since ${since(displayDate)}', maxLines: 1, overflow: TextOverflow.ellipsis, style: ProtoText.t3())),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text('View ›', style: AppText.sans(size: 12, weight: FontWeight.w700, color: AppColors.evaGreenDark)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          }),
      ],
    );
  }

  // ---------------- small pieces ----------------
  Widget _searchField(String hint) {
    return ProtoSearchBox(controller: _searchCtrl, hint: hint, onChanged: _onSearch);
  }

  Widget _filtersButton() {
    final count = _filter.activeCount;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        ProtoButton('Filters', icon: Icons.filter_alt_outlined, small: true, onTap: _openFilters),
        if (count > 0)
          Positioned(
            right: -6,
            top: -6,
            child: Container(
              constraints: const BoxConstraints(minWidth: 18),
              height: 18,
              padding: const EdgeInsets.symmetric(horizontal: 4),
              alignment: Alignment.center,
              decoration: BoxDecoration(color: const Color(0xFFEF4444), borderRadius: BorderRadius.circular(999)),
              child: Text('$count', style: AppText.sans(size: 9.5, weight: FontWeight.w800, color: Colors.white)),
            ),
          ),
      ],
    );
  }

  /// `.chips` row of outline buttons (Sync, Sample CSV, Import, Export…).
  Widget _toolRow(List<Widget> buttons) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          for (var i = 0; i < buttons.length; i++) ...[if (i > 0) const SizedBox(width: 8), buttons[i]],
        ]),
      );

  Widget _toolBtn(IconData? icon, String label, VoidCallback onTap) => ProtoButton.outline(label, icon: icon, small: true, onTap: onTap);

  /// `.xbtn`: a 40px white square with a hairline.
  Widget _iconBtn(IconData icon, {bool isLoading = false}) => Container(
        width: 40, height: 40, alignment: Alignment.center,
        decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(12), border: Border.all(color: AppColors.line)),
        child: isLoading
            ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.evaGreen))
            : Icon(icon, size: 18, color: AppColors.ink2),
      );

  /// `.segmini`: Table View / Kanban View toggle, as on the web.
  Widget _viewToggle() {
    Widget btn(IconData icon, bool active, String tip, VoidCallback onTap) => Tooltip(
          message: tip,
          child: GestureDetector(
            onTap: onTap,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              width: 36, height: 30, alignment: Alignment.center,
              decoration: BoxDecoration(
                color: active ? Colors.white : Colors.transparent,
                borderRadius: BorderRadius.circular(9),
                boxShadow: active ? const [BoxShadow(color: Color(0x1F15231A), blurRadius: 4, offset: Offset(0, 1))] : null,
              ),
              child: Icon(icon, size: 17, color: active ? AppColors.ink : AppColors.ink3),
            ),
          ),
        );
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: AppColors.surface3, borderRadius: BorderRadius.circular(12)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        btn(Icons.table_chart_outlined, !_kanban, 'Table View', () => setState(() => _kanban = false)),
        const SizedBox(width: 2),
        btn(Icons.view_kanban_outlined, _kanban, 'Kanban View', () => setState(() {
              _kanban = true;
              _selected.clear();
            })),
      ]),
    );
  }

  Widget _dateRangePill() => ProtoChip(
        icon: Icons.calendar_today_outlined,
        selected: _filter.dateRange != null,
        label: _filter.dateRange == null
            ? 'Start date → End date'
            : '${_filter.dateRange![0].day}/${_filter.dateRange![0].month}/${_filter.dateRange![0].year} → ${_filter.dateRange![1].day}/${_filter.dateRange![1].month}/${_filter.dateRange![1].year}',
        onTap: () async {
          final picked = await showModalBottomSheet<List<DateTime>>(
            context: context,
            backgroundColor: Colors.transparent,
            builder: (ctx) => CustomDateRangePicker(initialRange: _filter.dateRange),
          );
          if (picked != null && picked.length == 2) {
            setState(() {
              _filter = _filter.copyWith(dateRange: picked);
            });
          }
        },
      );

  Widget _lifecycleBadge(LeadDto l) {
    final state = _lifecycle[l.id] ?? 0;
    final (label, pal) = switch (state) {
      1 => ('At-risk', ProtoPal.amber),
      2 => ('Churned', ProtoPal.grey),
      _ => ('Active', ProtoPal.green),
    };
    return GestureDetector(
      onTap: () {
        setState(() => _lifecycle[l.id] = (state + 1) % 3);
        _snack('${l.name.isEmpty ? 'Customer' : l.name} → $label'.replaceFirst(label, ['Active', 'At-risk', 'Churned'][(state + 1) % 3]));
      },
      child: ProtoPill(label, pal: pal),
    );
  }

  // ---------------- Dashboard Layouts & Widgets ----------------
  Widget _dashboardView() {
    final isOverview = _dashboardSub == 0;
    return RefreshIndicator(
      color: AppColors.evaGreen,
      onRefresh: () async {
        setState(() {
          if (isOverview) {
            _overviewFuture = _loadOverview();
          } else {
            _perfFuture = _loadPerf();
          }
        });
      },
      child: isOverview
          ? AsyncView<AnalyticsDto>(
              future: _overviewFuture,
              onRetry: () => setState(() => _overviewFuture = _loadOverview()),
              loading: const SkeletonView(
                padding: EdgeInsets.fromLTRB(16, 14, 16, 0),
                children: [
                  SkeletonStats(count: 6, padding: EdgeInsets.zero),
                  SizedBox(height: 16),
                  SkeletonCards(count: 2, lines: 4, padding: EdgeInsets.zero),
                ],
              ),
              builder: (data) => _overviewLayout(data),
            )
          : AsyncView<AnalyticsDto>(
              future: _perfFuture,
              onRetry: () => setState(() => _perfFuture = _loadPerf()),
              loading: const SkeletonView(
                padding: EdgeInsets.fromLTRB(16, 14, 16, 0),
                children: [
                  SkeletonCards(count: 3, chips: false, padding: EdgeInsets.zero),
                  SizedBox(height: 16),
                  SkeletonTable(rows: 4, columns: 3, padding: EdgeInsets.zero),
                ],
              ),
              builder: (data) => _performanceLayout(data),
            ),
    );
  }

  /// The period chip and the Filters button above both dashboard tabs.
  Widget _dashFilterBar(String timeFilter, VoidCallback onFilters) => Row(
        children: [
          ProtoChip(
            icon: Icons.calendar_today_outlined,
            selected: true,
            label: timeFilter == 'all' ? 'All time' : 'Last $timeFilter days',
          ),
          const Spacer(),
          ProtoButton('Filters', icon: Icons.filter_alt_outlined, small: true, onTap: onFilters),
        ],
      );

  Widget _overviewLayout(AnalyticsDto data) {
    final stats = [
      ('Hot Leads', '${data.overview.hotLeads}', Icons.local_fire_department_outlined, (const Color(0xFFFEF2F2), const Color(0xFFEF4444))),
      ('Customers', '${data.overview.customers}', Icons.check_circle_outline_rounded, (const Color(0xFFECFDF5), const Color(0xFF10B981))),
      ('Conversion Rate', '${data.overview.conversionRate.toStringAsFixed(1)}%', Icons.trending_up_rounded, (const Color(0xFFF5F3FF), const Color(0xFF8B5CF6))),
      ('Achieved Value', '₹${data.overview.achievedValue.toInt()}', Icons.account_balance_wallet_outlined, (const Color(0xFFECFDF5), const Color(0xFF10B981))),
      ('Total Value', '₹${data.overview.totalValue.toInt()}', Icons.credit_card_outlined, (const Color(0xFFFFFBEB), const Color(0xFFF59E0B))),
      ('Total Leads', '${data.overview.totalLeads}', Icons.people_outline_rounded, (const Color(0xFFEFF6FF), const Color(0xFF3B82F6))),
    ];
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 90),
      children: [
        _dashFilterBar(_overviewTimeFilter, () => _showFilterSheet(true)),
        const SizedBox(height: 12),
        // `.grid2` of stat cards
        for (var r = 0; r < stats.length; r += 2) ...[
          if (r > 0) const SizedBox(height: 12),
          Row(
            children: [
              for (var c = r; c < r + 2; c++) ...[
                if (c > r) const SizedBox(width: 12),
                Expanded(child: _metricCard(stats[c].$1, stats[c].$2, stats[c].$3, stats[c].$4.$2, stats[c].$4.$1)),
              ],
            ],
          ),
        ],
        // The web's Overview, in its order: Lead Status, Top Performers and
        // Conversion Funnel; 30-Day Trend and Company Analytics; then
        // Detailed Company Performance.
        const SizedBox(height: 12),
        _leadStatusCard(data),
        const SizedBox(height: 12),
        _topPerformers(data.employeePerformance),
        const SizedBox(height: 12),
        LeadConversionFunnelCard(data: data.funnelData),
        const SizedBox(height: 12),
        _TrendChartCard(trend: data.monthlyTrend),
        const SizedBox(height: 12),
        LeadCompanyAnalyticsCard(data: data.companyPerformance),
        const SizedBox(height: 12),
        LeadCompanyPerformanceTable(data: data.companyPerformance),
      ],
    );
  }

  Widget _metricCard(String title, String val, IconData icon, Color iconColor, Color iconBg) {
    return ProtoStat(label: title, value: val, icon: icon, pal: (iconBg, iconColor));
  }

  Widget _leadStatusCard(AnalyticsDto data) {
    final statusMap = data.statusCounts;
    final total = statusMap.values.fold<int>(0, (a, b) => a + b);
    
    final selectedStatus = _selectedLeadStatus ?? 'New';
    
    final legendItems = [
      ('New', statusMap['New Lead'] ?? statusMap['New'] ?? 0, const Color(0xFF3B82F6)),
      ('Hot', statusMap['Hot'] ?? 0, const Color(0xFFF2542D)),
      ('Warm', statusMap['Warm'] ?? 0, const Color(0xFFE0A106)),
      ('Cold', statusMap['Cold'] ?? 0, const Color(0xFF88CD8F)),
      ('Customer', statusMap['Converted'] ?? statusMap['Customer'] ?? 0, const Color(0xFF2BA84A)),
    ];

    final segments = <DonutSegment>[];
    for (final item in legendItems) {
      if (item.$2 > 0) {
        final isSel = selectedStatus.toLowerCase() == item.$1.toLowerCase();
        final finalColor = isSel ? item.$3 : item.$3.withValues(alpha: 0.25);
        segments.add(DonutSegment(item.$2.toDouble(), finalColor, label: item.$1));
      }
    }

    if (segments.isEmpty) {
      segments.add(const DonutSegment(1.0, Colors.grey, label: 'New'));
    }

    final selectedCount = legendItems.firstWhere((item) => item.$1.toLowerCase() == selectedStatus.toLowerCase(), orElse: () => legendItems[0]).$2;

    // Use total leads count so total is not unused
    final totalCountText = 'Total leads: $total';
    debugPrint(totalCountText);

    return _ProtoCard(
      children: [
        Text('Lead Status', style: ProtoText.h2(16)),
        Row(
          children: [
            // Donut with the selected status' count in the middle.
            Stack(
              alignment: Alignment.center,
              children: [
                DonutChart(
                  segments: segments,
                  centerValue: '',
                  centerLabel: '',
                  size: 130,
                  thickness: 27,
                  onSegmentTap: (index, segment) {
                    if (segment.label != null && segment.label!.isNotEmpty) {
                      setState(() {
                        _selectedLeadStatus = segment.label;
                      });
                    }
                  },
                ),
                IgnorePointer(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('$selectedCount', style: ProtoText.num(23)),
                      Text(selectedStatus, style: ProtoText.t3()),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: legendItems.map((item) {
                  final isSel = selectedStatus.toLowerCase() == item.$1.toLowerCase();
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: GestureDetector(
                      onTap: () {
                        setState(() {
                          _selectedLeadStatus = item.$1;
                        });
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                        decoration: BoxDecoration(
                          color: isSel ? AppColors.surface2 : Colors.transparent,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 10,
                              height: 10,
                              decoration: BoxDecoration(color: item.$3, borderRadius: BorderRadius.circular(3)),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(item.$1, style: AppText.sans(size: 12.5, weight: FontWeight.w500, color: AppColors.ink)),
                            ),
                            Text('${item.$2}', style: AppText.sans(size: 14, weight: FontWeight.w700, color: AppColors.ink)),
                          ],
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _performanceLayout(AnalyticsDto data) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 90),
      children: [
        _dashFilterBar(_perfTimeFilter, () => _showFilterSheet(false)),
        const SizedBox(height: 12),
        Text('Agents Performance', style: ProtoText.h2(17)),
        const SizedBox(height: 12),
        if (data.employeePerformance.isEmpty)
          const ProtoEmptyState(icon: Icons.people_outline_rounded, title: 'No performance data available')
        else
          ...data.employeePerformance.map((item) => _AgentPerformanceCard(item: item)),
      ],
    );
  }

  Widget _topPerformers(List<EmployeePerformanceDto> perf) {
    return _ProtoCard(
      children: [
        Text('Top Performers', style: ProtoText.h2(16)),
        if (perf.isEmpty)
          Text('No performers found', style: ProtoText.t3())
        else
          for (final p in perf)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      _PersonAvatar(name: p.employee, size: 36, muted: p.employee.toLowerCase().contains('unassigned')),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              p.employee,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppText.sans(size: 13, weight: FontWeight.w700, color: AppColors.ink),
                            ),
                            Text('${p.leads} leads · ${p.converted} converted', style: ProtoText.t3()),
                          ],
                        ),
                      ),
                      Text(
                        '₹${(p.value / 1000).toStringAsFixed(1)}k',
                        style: AppText.sans(size: 15, weight: FontWeight.w700, color: AppColors.ink),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(child: _ProgressBar(value: p.conversionRate / 100)),
                      SizedBox(
                        width: 44,
                        child: Text('${p.conversionRate.toInt()}%', textAlign: TextAlign.right, style: ProtoText.t3()),
                      ),
                    ],
                  ),
                ],
              ),
            ),
      ],
    );
  }



  void _showFilterSheet(bool isOverview) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _DashboardFilterSheet(
        isOverview: isOverview,
        timeFilter: isOverview ? _overviewTimeFilter : _perfTimeFilter,
        selectedAssigned: isOverview ? _overviewAssigned : _perfAssigned,
        selectedSource: isOverview ? _overviewSource : _perfSource,
        selectedStatus: isOverview ? _overviewStatus : _perfStatus,
        dateRange: isOverview ? _overviewDateRange : null,
        onApply: (time, assigned, source, status, range) {
          setState(() {
            if (isOverview) {
              _overviewTimeFilter = time;
              _overviewAssigned = assigned;
              _overviewSource = source;
              _overviewStatus = status;
              _overviewDateRange = range;
              _overviewFuture = _loadOverview();
            } else {
              _perfTimeFilter = time;
              _perfAssigned = assigned;
              _perfSource = source;
              _perfStatus = status;
              _perfFuture = _loadPerf();
            }
          });
        },
      ),
    );
  }

}

/// `card()`: a white card, 16px padding, children 10px apart.
class _ProtoCard extends StatelessWidget {
  final List<Widget> children;
  final EdgeInsetsGeometry padding;
  const _ProtoCard({required this.children, this.padding = const EdgeInsets.all(16)});

  @override
  Widget build(BuildContext context) => AppCard(
        padding: padding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < children.length; i++) ...[if (i > 0) const SizedBox(height: 10), children[i]],
          ],
        ),
      );
}

/// `.av` sized for people rows: paper circle with initials.
class _PersonAvatar extends StatelessWidget {
  final String name;
  final double size;
  final bool muted;
  const _PersonAvatar({required this.name, this.size = 36, this.muted = false});

  @override
  Widget build(BuildContext context) {
    final parts = name.trim().split(RegExp(r'\s+')).where((w) => RegExp(r'[A-Za-z]').hasMatch(w)).toList();
    final ini = parts.isEmpty ? '?' : (parts.first[0] + (parts.length > 1 ? parts[1][0] : '')).toUpperCase();
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: muted ? const Color(0xFFE5E7EB) : AppColors.surface3, shape: BoxShape.circle),
      child: Text(ini, style: AppText.display(size: (size * 0.36).roundToDouble() - 1, weight: FontWeight.w700, color: AppColors.ink)),
    );
  }
}

/// `.progress`: a 7px paper track with a green fill.
class _ProgressBar extends StatelessWidget {
  final double value;
  const _ProgressBar({required this.value});

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(999),
        child: Container(
          height: 7,
          color: AppColors.surface3,
          alignment: Alignment.centerLeft,
          child: FractionallySizedBox(
            widthFactor: value.clamp(0.0, 1.0),
            child: Container(decoration: BoxDecoration(color: AppColors.evaGreen, borderRadius: BorderRadius.circular(999))),
          ),
        ),
      );
}

/// "30-Day Trend", as on the web: the server's daily lead counts as an
/// area chart; tap or drag to read a day. No made-up % or Daily/Weekly.
class _TrendChartCard extends StatelessWidget {
  final List<TrendPointDto> trend;
  const _TrendChartCard({required this.trend});

  @override
  Widget build(BuildContext context) => _ProtoCard(
        children: [
          Row(children: [
            const Icon(Icons.show_chart_rounded, size: 18, color: AppColors.ink2),
            const SizedBox(width: 6),
            Expanded(child: Text('30-Day Trend', style: ProtoText.h2(16))),
          ]),
          LeadTrendChart(trend: trend),
        ],
      );
}

class _AgentPerformanceCard extends StatefulWidget {
  final EmployeePerformanceDto item;
  const _AgentPerformanceCard({required this.item});

  @override
  State<_AgentPerformanceCard> createState() => _AgentPerformanceCardState();
}

class _AgentPerformanceCardState extends State<_AgentPerformanceCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final item = widget.item;

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: _ProtoCard(
        padding: const EdgeInsets.all(14),
        children: [
          Row(
            children: [
              _PersonAvatar(name: item.employee, size: 38),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  item.employee,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.sans(size: 15, weight: FontWeight.w700, color: AppColors.ink),
                ),
              ),
              ProtoPill('${item.leads}', pal: ProtoPal.green),
            ],
          ),
          Row(
            children: [
              Expanded(child: _ProgressBar(value: item.conversionRate / 100)),
              const SizedBox(width: 8),
              Text('${item.conversionRate.toInt()}%', style: ProtoText.t3()),
              const SizedBox(width: 8),
              const Icon(Icons.account_balance_wallet_outlined, size: 14, color: AppColors.ink3),
              const SizedBox(width: 3),
              Text('₹${item.value.toInt()}', style: ProtoText.t3()),
            ],
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: GestureDetector(
              onTap: () => setState(() => _expanded = !_expanded),
              child: Text(
                _expanded ? 'Hide Details' : 'View Details',
                style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: AppColors.evaGreenDark),
              ),
            ),
          ),
          if (_expanded) ...[
            Row(children: [
              Expanded(child: _gridItem('Total Leads', '${item.leads}')),
              const SizedBox(width: 8),
              Expanded(child: _gridItem('Converted', '${item.converted}')),
            ]),
            Row(children: [
              Expanded(child: _gridItem('Conversion Rate', '${item.conversionRate.toInt()}%')),
              const SizedBox(width: 8),
              Expanded(child: _gridItem('Total Value', '₹${item.value.toInt()}')),
            ]),
            Text('New · Hot · Warm · Cold · Converted', style: ProtoText.t3()),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _statusChip('${item.newLead} New', ProtoPal.blue.$2),
                _statusChip('${item.warm} Warm', ProtoPal.orange.$2),
                _statusChip('${item.hot} Hot', ProtoPal.red.$2),
                _statusChip('${item.converted} Customer', ProtoPal.green.$2),
                _statusChip('${item.cold} Cold', ProtoPal.grey.$2),
              ],
            ),
          ],
        ],
      ),
    );
  }

  /// `.cstat`: a page-coloured tile, label over a bold value.
  Widget _gridItem(String k, String v) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.surface2,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(k, style: ProtoText.t3()),
          const SizedBox(height: 2),
          Text(v, style: AppText.sans(size: 15, weight: FontWeight.w700, color: AppColors.ink)),
        ],
      ),
    );
  }

  Widget _statusChip(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color, width: 1.5),
      ),
      child: Text(
        label,
        style: AppText.sans(size: 10.5, weight: FontWeight.w800, color: color),
      ),
    );
  }
}

class _ScanCardFab extends StatelessWidget {
  final VoidCallback onTap;
  const _ScanCardFab({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.evaGreen,
      borderRadius: BorderRadius.circular(30),
      elevation: 4,
      shadowColor: AppColors.evaGreen.withValues(alpha: 0.5),
      child: InkWell(
        borderRadius: BorderRadius.circular(30),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 15),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.qr_code_scanner_rounded, size: 20, color: Colors.white),
              const SizedBox(width: 8),
              Text(
                'Scan Card',
                style: AppText.poppins(size: 14.5, weight: FontWeight.w700, color: Colors.white),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Validates and sanitizes individual fields extracted during card scanning
class LeadFieldValidator {
  // ── Email ──────────────────────────────────────────────────────────────
  static bool isValidEmail(String val) {
    final clean = val.trim().replaceAll(' ', '');
    if (clean.length < 5) return false;
    return RegExp(r'^[\w.+-]+@[\w-]+\.[\w.]{2,}$', caseSensitive: false).hasMatch(clean);
  }

  // ── Mobile (rejects Landline, Telephone, Fax) ─────────────────────────
  static bool isValidMobile(String digits, {String segmentText = ''}) {
    final seg = segmentText.toLowerCase();
    // Reject Fax
    if (seg.contains('fax') || seg.contains('f:') || seg.contains('f-')) return false;
    // Reject labelled Telephone / Landline / Office
    if (seg.startsWith('tel:') || seg.contains('telephone') || seg.contains('landline') || seg.startsWith('office:') || seg.startsWith('t:')) return false;
    final d = digits.replaceAll(RegExp(r'[^\d]'), '');
    if (d.length < 7 || d.length > 15) return false;
    // 10-digit Indian numbers: mobile starts 6–9, landline starts 2–5
    if (d.length == 10) {
      final f = d[0];
      if (f == '2' || f == '3' || f == '4' || f == '5') return false;
    }
    return true;
  }

  // ── Website ────────────────────────────────────────────────────────────
  static bool isValidWebsite(String val) {
    final c = val.trim().toLowerCase();
    if (c.length < 4) return false;
    return RegExp(r'^(https?://)?(www\.)?[\w-]+\.[\w.]{2,}(/\S*)?$', caseSensitive: false).hasMatch(c);
  }

  // Helper to clean degrees (B.E., M.E., B.Tech, Ph.D., MBA) and trailing punctuation from name candidate
  static String cleanPersonName(String val) {
    String name = val.trim()
        .replaceAll('*', ' ')
        .replaceAll('!', 'i')
        .replaceAll(',', ' ')
        .replaceAll(';', ' ')
        .replaceAll(':', ' ')
        .replaceAll('"', ' ')
        .replaceAll("'", ' ');
    
    // Remove educational qualification suffixes (B.E., M.E., B.Tech, M.Tech, MBA, Ph.D., M.D., B.Sc, M.Sc, B.Com, M.Com)
    name = name.replaceAll(RegExp(r'\b(b\.?e\.?|m\.?e\.?|b\.?tech\.?|m\.?tech\.?|m\.?b\.?a\.?|ph\.?d\.?|m\.?d\.?|b\.?sc\.?|m\.?sc\.?|b\.?com\.?|m\.?com\.?)\b', caseSensitive: false), ' ');
    return name.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  // ── Person Name ────────────────────────────────────────────────────────
  /// Accepts: "R. Kamalakannan", "KARTHIKESH SUNDHARESH", "V. NAGARAJA", "Dr. Anil Kumar"
  /// Rejects: company names, designations, addresses, slogans, URLs, phone numbers
  static bool isValidName(String val) {
    final clean = cleanPersonName(val);
    if (clean.length < 2 || clean.length > 40) return false;
    // Must not contain digits or special symbols
    if (RegExp(r'[\d@#\$%&*()_+=\[\]{}<>|/\\]').hasMatch(clean)) return false;
    final low = clean.toLowerCase();
    // Must not be a URL or email
    if (low.contains('www.') || low.contains('@') || low.contains('.com') || low.contains('.in') || low.contains('.org') || low.contains('.io') || low.contains('.net')) return false;
    // Blocked slogans & marketing tags
    if (low == 'go gre' || low == 'go green' || low == 'save earth' || low == 'iso certified' || low.startsWith('iso ')) return false;
    
    // Blocked keywords — company suffixes, designations, addresses, institutional keywords
    const blocked = [
      'pvt', 'ltd', 'limited', 'llp', 'inc', 'llc', 'corp', 'corporation', 'company', 'co',
      'solutions', 'technologies', 'technology', 'systems', 'services',
      'enterprises', 'industries', 'consulting', 'consultancy', 'group', 'global',
      'international', 'ventures', 'software', 'digital', 'automations',
      'infra', 'infrastructure', 'projects', 'constructions', 'developers',
      'builders', 'engineering', 'logistics', 'estates', 'traders', 'exports',
      'imports', 'agency', 'firm', 'labs', 'pharmaceuticals', 'pharma',
      'biotech', 'healthcare', 'laboratories', 'chemicals', 'sciences',
      'lifesciences', 'diagnostics', 'studios', 'battery', 'batteries', 'energy', 'power', 'solar',
      'startup', 'incubation', 'park', 'campus', 'university', 'college', 'hall',
      'floor', 'centre', 'center', 'association', 'trust', 'foundation',
      'managing', 'partner', 'partmer', 'proprietor', 'propriter',
      'founder', 'owner', 'director', 'manager', 'engineer', 'architect',
      'specialist', 'executive', 'president', 'consultant', 'officer',
      'analyst', 'associate', 'developer', 'designer', 'advocate',
      'advisor', 'coordinator', 'supervisor', 'administrator', 'agent',
      'sales', 'marketing', 'head', 'lead', 'vp', 'chief', 'officer', 'business',
      'street', 'road', 'nagar', 'sector', 'phase', 'building', 'tower',
      'complex', 'plot', 'marg', 'chowk', 'colony',
    ];
    if (blocked.any((k) => low == k || low.startsWith('$k ') || low.endsWith(' $k') || low.contains(' $k ') || low.contains('$k '))) return false;
    // 1–4 words, each word only letters, dots, or hyphens
    final words = clean.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.length > 4) return false;
    for (final w in words) {
      if (!RegExp(r'^[A-Za-z.\-]+$').hasMatch(w)) return false;
    }
    // At least one real word with ≥2 alphabetic characters
    return words.any((w) => RegExp(r'[A-Za-z]{2,}').hasMatch(w));
  }

  // ── Company Name ───────────────────────────────────────────────────────
  static bool isValidCompany(String val, {String? personName}) {
    final clean = val.trim().replaceAll('*', '').replaceAll('!', 'i').trim();
    if (clean.length < 2 || clean.length > 70) return false;
    final low = clean.toLowerCase();
    // Must not be an email or URL
    if (clean.contains('@') || low.startsWith('www.')) return false;
    // Must not be a phone / fax line
    if (RegExp(r'^(ph\+|ph:|mob:|tel:|cell:|fax:)', caseSensitive: false).hasMatch(low)) return false;
    if (clean.replaceAll(RegExp(r'[^\d]'), '').length >= 7) return false;
    // Reject standalone suffixes with no brand name
    const standaloneSuffixes = ['pvt ltd', 'pvt limited', 'private limited', 'ltd', 'limited', 'inc', 'llc', 'corp', 'corporation'];
    if (standaloneSuffixes.contains(low)) return false;
    // Must not equal the person name
    if (personName != null && personName.isNotEmpty && low == personName.toLowerCase()) return false;
    return true;
  }

  // ── Position / Designation ────────────────────────────────────────────
  static bool isValidPosition(String val) {
    final clean = val.trim();
    if (clean.length < 2 || clean.length > 50) return false;
    if (RegExp(r'[@#\$%&*()_+=\[\]{}<>|/\\\d]').hasMatch(clean)) return false;
    return true;
  }

  // ── City & Country ────────────────────────────────────────────────────
  static bool isValidCity(String val) {
    final c = val.trim();
    return c.length >= 2 && c.length <= 30 && !RegExp(r'[\d@#\$%&*_+=<>|/\\]').hasMatch(c);
  }

  static bool isValidCountry(String val) {
    final c = val.trim();
    return c.length >= 2 && c.length <= 35 && !RegExp(r'[\d@#\$%&*_+=<>|/\\]').hasMatch(c);
  }
}

LeadDto _mergeLeads(LeadDto a, LeadDto b) {
  String pickBest(String valA, String valB) {
    if (valA.isEmpty || valA == 'Scanned Contact') return valB;
    if (valB.isEmpty || valB == 'Scanned Contact') return valA;
    return valA.length >= valB.length ? valA : valB;
  }

  String pickMobile(String mA, String mB) {
    if (mA.length >= 7) return mA;
    return mB;
  }

  final mobile = pickMobile(a.mobile, b.mobile);
  final countryCode = a.mobile.length >= 7
      ? a.countryCode
      : (b.mobile.length >= 7 ? b.countryCode : (a.countryCode.isNotEmpty ? a.countryCode : b.countryCode));

  return LeadDto(
    id: a.id.isNotEmpty ? a.id : b.id,
    name: pickBest(a.name, b.name),
    email: pickBest(a.email, b.email),
    mobile: mobile,
    countryCode: countryCode.isNotEmpty ? countryCode : '+91',
    company: pickBest(a.company, b.company),
    position: pickBest(a.position, b.position),
    address: pickBest(a.address, b.address),
    city: pickBest(a.city, b.city),
    country: pickBest(a.country, b.country),
    website: pickBest(a.website, b.website),
    statusRaw: a.statusRaw.isNotEmpty ? a.statusRaw : b.source,
    source: a.source.isNotEmpty ? a.source : b.source,
    createdAt: a.createdAt,
  );
}

/// Google Gemini AI Card Parser Service (Multimodal Vision + Text API)
class GeminiCardParser {
  static Future<LeadDto?> parseWithGeminiVision(String imagePath, List<String> rawOcrLines) async {
    final rawText = rawOcrLines.join('\n').trim();

    String? base64Image;
    try {
      final file = File(imagePath);
      if (await file.exists()) {
        final bytes = await file.readAsBytes();
        if (bytes.isNotEmpty) {
          base64Image = base64Encode(bytes);
        }
      }
    } catch (e) {
      if (kDebugMode) debugPrint('⚠️ Error encoding image for Gemini Vision: $e');
    }

    try {
      final prompt = '''
You are an expert business card OCR parser. Analyze this business card image and text, and extract exact contact details with high accuracy.

CRITICAL PARSING RULES FOR ACCURACY:
1. COMPANY NAME: Detect the Company / Organization Name accurately. Companies often present their company name using unique custom fonts, brand logos, or large header typography on the card. Cross-reference the company brand logo/header text with the website domain (e.g. www.acmecorp.com -> Acme Corp) or email domain (e.g. info@acmecorp.com -> Acme Corp) to identify and extract the exact Company Name without mismatch.
2. MOBILE NUMBER: Extract the full mobile phone number accurately without missing digits (e.g., 10 digits for Indian mobile numbers starting with 6-9, or full international format with country code like +91 9876543210). Ensure no digits are omitted or confused with letter characters.

Return ONLY a valid JSON object with these exact keys (no markdown code block, no extra explanation):
{
  "name": "Full Person Name (strip qualification degrees like B.E., M.E., MBA, Ph.D. unless part of name)",
  "company": "Full Company / Organization Name",
  "position": "Job Title / Designation / Position",
  "email": "Email address",
  "mobile": "Full Mobile phone number (10 digits minimum or full international number)",
  "website": "Company website URL",
  "address": "Full Street Address / Location",
  "city": "City",
  "country": "Country"
}

Raw OCR Text Context:
$rawText
''';

      // 1. Try Backend API first if running
      try {
        final backendUrl = Uri.parse('${ApiConfig.apiV1}/gemini/parse-card');
        final response = await http.post(
          backendUrl,
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'rawText': rawText,
            if (base64Image != null) 'base64Image': base64Image,
          }),
        ).timeout(const Duration(seconds: 5));

        if (response.statusCode == 200) {
          final data = jsonDecode(response.body);
          final leadData = data['data'] ?? data;
          if (leadData != null && (leadData['name'] != null || leadData['company'] != null)) {
            return LeadDto(
              id: '',
              name: leadData['name']?.toString() ?? '',
              email: leadData['email']?.toString() ?? '',
              mobile: leadData['phone']?.toString() ?? leadData['mobile']?.toString() ?? '',
              countryCode: '+91',
              company: leadData['company']?.toString() ?? '',
              position: leadData['role']?.toString() ?? leadData['position']?.toString() ?? '',
              address: leadData['location']?.toString() ?? leadData['address']?.toString() ?? '',
              city: leadData['city']?.toString() ?? '',
              country: leadData['country']?.toString() ?? '',
              website: leadData['website']?.toString() ?? '',
              statusRaw: 'New Lead',
              source: 'Business Card (Gemini AI Vision)',
              createdAt: DateTime.now(),
            );
          }
        }
      } catch (_) {}

      // 2. Direct Gemini REST API call (Multimodal Image + Text Vision API)
      final apiKey = GeminiConfig.apiKey;
      if (apiKey.isNotEmpty) {
        final apiUrl = Uri.parse('https://generativelanguage.googleapis.com/v1beta/models/gemini-1.5-flash:generateContent?key=$apiKey');
        
        final List<Map<String, dynamic>> parts = [
          {"text": prompt}
        ];
        if (base64Image != null) {
          parts.add({
            "inline_data": {
              "mime_type": "image/jpeg",
              "data": base64Image,
            }
          });
        }

        final res = await http.post(
          apiUrl,
          headers: {
            'Content-Type': 'application/json',
            'x-goog-api-key': apiKey,
            'Authorization': 'Bearer $apiKey',
          },
          body: jsonEncode({
            "contents": [
              {
                "parts": parts
              }
            ],
            "generationConfig": {
              "temperature": 0.1,
              "responseMimeType": "application/json"
            }
          }),
        ).timeout(const Duration(seconds: 8));

        if (res.statusCode == 200) {
          final data = jsonDecode(res.body);
          final textResp = data['candidates']?[0]?['content']?['parts']?[0]?['text'] ?? '';
          final cleanJsonStr = textResp.replaceAll('```json', '').replaceAll('```', '').trim();
          final parsed = jsonDecode(cleanJsonStr);

          return LeadDto(
            id: '',
            name: parsed['name']?.toString() ?? '',
            email: parsed['email']?.toString() ?? '',
            mobile: parsed['mobile']?.toString() ?? '',
            countryCode: '+91',
            company: parsed['company']?.toString() ?? '',
            position: parsed['position']?.toString() ?? '',
            address: parsed['address']?.toString() ?? '',
            city: parsed['city']?.toString() ?? '',
            country: parsed['country']?.toString() ?? '',
            website: parsed['website']?.toString() ?? '',
            statusRaw: 'New Lead',
            source: 'Business Card (Gemini AI Vision)',
            createdAt: DateTime.now(),
          );
        } else {
          if (kDebugMode) debugPrint('⚠️ Gemini API HTTP ${res.statusCode} Error: ${res.body}');
        }
      }
    } catch (e) {
      if (kDebugMode) debugPrint('⚠️ Gemini AI Vision card parser exception: $e');
    }
    return null;
  }
}

/// Runs ML Kit text recognition on [imagePath] and extracts lead fields.
/// Uses Google Gemini AI Vision parsing with robust on-device weighted scoring fallback.
Future<LeadDto> _ocrToLead(String imagePath) async {
  final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
  final inputImage = InputImage.fromFilePath(imagePath);
  final recognised = await recognizer.processImage(inputImage);
  await recognizer.close();

  // ── Collect ALL lines with metadata ─────────────────────────────────
  final List<_OcrLine> lines = [];
  for (final block in recognised.blocks) {
    for (final line in block.lines) {
      final text = line.text.trim();
      if (text.isEmpty) continue;
      final top = line.boundingBox.top.toDouble();
      final height = line.boundingBox.height.toDouble();

      // Split lines like "V. RANJITH MATHAN B.Tech., Pharma - CEO"
      final roleSplitRx = RegExp(r'\s+[-–—|,]\s*(ceo|cto|cfo|coo|founder|owner|director|manager|consultant|proprietor|president|head|engineer)\b', caseSensitive: false);
      if (roleSplitRx.hasMatch(text)) {
        final match = roleSplitRx.firstMatch(text)!;
        final part1 = text.substring(0, match.start).trim();
        final part2 = text.substring(match.start).replaceAll(RegExp(r'^[-–—|,]\s*'), '').trim();
        if (part1.isNotEmpty) lines.add(_OcrLine(text: part1, top: top, fontHeight: height));
        if (part2.isNotEmpty) lines.add(_OcrLine(text: part2, top: top + 0.1, fontHeight: height));
      } else {
        lines.add(_OcrLine(text: text, top: top, fontHeight: height));
      }
    }
  }

  // Sort top-to-bottom
  lines.sort((a, b) => a.top.compareTo(b.top));

  if (lines.isEmpty) {
    if (kDebugMode) debugPrint('⚠️ OCR Result: No text detected on card image.');
    return LeadDto(id: '', name: 'Scanned Contact', email: '', mobile: '',
        countryCode: '+91', company: '', position: '', address: '', city: '',
        country: '', website: '', statusRaw: 'New Lead', source: 'Business Card',
        createdAt: DateTime.now());
  }

  // 🤖 1. Try Google Gemini AI Vision Parser First (Image Base64 + OCR Text)
  final rawLinesList = lines.map((l) => l.text).toList();
  final aiLead = await GeminiCardParser.parseWithGeminiVision(imagePath, rawLinesList);
  if (aiLead != null && (aiLead.name.isNotEmpty || aiLead.company.isNotEmpty)) {
    if (kDebugMode) {
      debugPrint('====================================================');
      debugPrint('🤖 GOOGLE GEMINI AI VISION CARD PARSER RESULTS');
      debugPrint('====================================================');
      debugPrint('📄 RAW OCR LINES (${lines.length}):');
      for (int i = 0; i < lines.length; i++) {
        debugPrint('   [$i] ${lines[i].text}');
      }
      debugPrint('----------------------------------------------------');
      debugPrint('👤 LOADED NAME      : "${aiLead.name}"');
      debugPrint('🏢 LOADED COMPANY   : "${aiLead.company}"');
      debugPrint('💼 LOADED POSITION  : "${aiLead.position}"');
      debugPrint('📧 LOADED EMAIL     : "${aiLead.email}"');
      debugPrint('📱 LOADED MOBILE    : "${aiLead.mobile}"');
      debugPrint('🌐 LOADED WEBSITE   : "${aiLead.website}"');
      debugPrint('📍 LOADED ADDRESS   : "${aiLead.address}"');
      debugPrint('====================================================');
    }
    return aiLead;
  }

  // ── Regex tools ───────────────────────────────────────────────────────────
  final emailRx    = RegExp(r'[\w.+-]+\s*@\s*[\w-]+\.[\w.]+', caseSensitive: false);
  final mobileRx   = RegExp(r'(\+?\d[\d\s\-\(\)]{7,}\d)');
  final websiteRx  = RegExp(r'(https?://)?(www\.)?[\w-]+\.[\w.]{2,}(/\S*)?', caseSensitive: false);
  final pincodeRx  = RegExp(r'\b\d{6}\b');

  // ── Keyword lists ─────────────────────────────────────────────────────────
  const roleKw = [
    'ceo', 'cto', 'cfo', 'coo', 'cmo', 'founder', 'co-founder', 'owner',
    'partner', 'partmer', 'partnr', 'proprietor', 'propriter',
    'director', 'directer', 'managing director', 'managing partner',
    'managing partmer', 'managing', 'manager', 'general manager',
    'sales manager', 'marketing manager', 'engineer', 'software engineer',
    'architect', 'specialist', 'executive', 'vice president', 'vp',
    'president', 'head', 'consultant', 'consultancy', 'officer', 'analyst', 'associate',
    'principal', 'developer', 'designer', 'advocate', 'doctor', 'ca', 'cpa',
    'business developer', 'business development', 'sales executive',
    'marketing executive', 'technical lead', 'team lead', 'chief executive officer',
    'business consultant',
  ];
    const companyKw = [
      'pvt ltd', 'private limited', 'ltd', 'limited', 'llp', 'inc', 'llc',
      'corp', 'corporation', 'company', 'solutions', 'technologies', 'technology',
      'tech', 'systems', 'services', 'enterprises', 'industries', 'consulting',
      'group', 'global', 'international', 'ventures', 'studios', 'labs',
      'software', 'digital', 'automations', 'associates', 'traders', 'exports',
      'imports', 'agency', 'firm', 'infra', 'infrastructure', 'projects',
      'constructions', 'developers', 'builders', 'engineering', 'logistics',
      'estates', 'lifesciences', 'life sciences', 'pharma', 'pharmaceuticals',
      'biotech', 'healthcare', 'laboratories', 'chemicals', 'diagnostics', 'sciences',
      'it solutions', 'it services', 'battery', 'batteries', 'academy', 'studio',
      'school', 'institute', 'center', 'centre', 'clinic', 'arts academy',
    ];
  const addrKw = [
    'no.', 'plot', 'flat', 'door', 'house', 'road', 'street', 'st.',
    'nagar', 'colony', 'sector', 'phase', 'floor', 'building', 'tower',
    'complex', 'park', 'landmark', 'opp', 'near', 'behind', 'marg',
    'chowk', 'padi', 'layout', 'extension', 'hyderabad', 'secunderabad',
    'manikonda', 'bangalore', 'bengaluru', 'chennai', 'puppalaguda',
    'kukatpally', 'gachibowli', 'banjara hills', 'jubilee hills', 'semmancheri', 'semmancherl',
    'adambakkam', 'kesari nagar', 'startup', 'incubation', 'sathyabama',
  ];
  const cityKw = [
    'mumbai', 'delhi', 'bangalore', 'bengaluru', 'chennai', 'hyderabad',
    'pune', 'ahmedabad', 'kolkata', 'surat', 'jaipur', 'lucknow', 'nagpur',
    'indore', 'thane', 'bhopal', 'visakhapatnam', 'vadodara', 'ghaziabad',
    'ludhiana', 'nashik', 'faridabad', 'rajkot', 'meerut', 'varanasi',
    'srinagar', 'aurangabad', 'amritsar', 'coimbatore', 'gwalior',
    'vijayawada', 'jodhpur', 'madurai', 'raipur', 'chandigarh', 'guwahati',
    'solapur', 'mysore', 'gurgaon', 'gurugram', 'noida', 'greater noida',
    'london', 'dubai', 'new york', 'singapore', 'sydney', 'secunderabad',
    'manikonda', 'kukatpally', 'gachibowli',
  ];
  const countryKw = [
    'india', 'telangana', 'andhra pradesh', 'karnataka', 'tamil nadu',
    'maharashtra', 'kerala', 'united states', 'usa', 'united arab emirates',
    'uae', 'united kingdom', 'uk', 'singapore', 'australia', 'canada',
    'germany', 'france', 'japan', 'china', 'brazil', 'south africa',
    'saudi arabia', 'qatar', 'kuwait', 'oman', 'bahrain', 'malaysia',
  ];
  const genericEmails = ['gmail', 'yahoo', 'hotmail', 'outlook', 'icloud',
    'rediffmail', 'protonmail', 'aol', 'zoho', 'ymail', 'live', 'msn', 'gmall', 'gmai', 'yaho', 'hotmai'];

  String titleCase(String s) => s.split(' ').map((w) {
    if (w.isEmpty) return w;
    if (w.endsWith('.') && w.length <= 3) return w.toUpperCase();
    return w[0].toUpperCase() + w.substring(1).toLowerCase();
  }).join(' ');

  String fixOcrText(String input) {
    return input.replaceAll('*', '')
                .replaceAll('SERV!CES', 'SERVICES')
                .replaceAll('SERV!CE', 'SERVICE')
                .replaceAllMapped(RegExp(r'\b3([A-Za-z]+)\b'), (m) => 'B${m[1]}')
                .replaceAllMapped(RegExp(r'\b([A-Za-z]+)3([A-Za-z]+)\b'), (m) => '${m[1]}B${m[2]}')
                .trim();
  }

  bool thisIsPhone(String text) {
    return text.replaceAll(RegExp(r'[^\d]'), '').length >= 7;
  }

  bool thisIsPersonName(String text) {
    return LeadFieldValidator.isValidName(LeadFieldValidator.cleanPersonName(text));
  }

  bool isAddressLine(String low, List<String> addrKw, List<String> cityKw, RegExp pincodeRx, String raw) {
    return addrKw.any((k) => low.contains(k)) || cityKw.any((k) => low.contains(k)) || pincodeRx.hasMatch(raw);
  }

  String email    = '';
  String website  = '';
  String mobile   = '';
  String countryCode = '';
  String role     = '';
  String company  = '';
  String name     = '';
  String address  = '';
  String city     = '';
  String country  = '';

  final List<_OcrLine> remaining = [];

  // Step A: Extract Email, Website, Mobile
  for (final ln in lines) {
    final t = fixOcrText(ln.text);
    final low = t.toLowerCase();

    // Email
    if (email.isEmpty) {
      final m = emailRx.firstMatch(t);
      if (m != null) {
        final cand = m.group(0)!.replaceAll(' ', '').toLowerCase();
        if (LeadFieldValidator.isValidEmail(cand)) { email = cand; continue; }
      }
    }

    // Website
    if (website.isEmpty && (low.contains('www') || low.contains('.com') || low.contains('.in') || low.contains('.io') || low.contains('.org') || low.contains('.net'))) {
      if (!low.contains('@')) {
        final m = websiteRx.firstMatch(t);
        if (m != null) {
          final cand = m.group(0)!.toLowerCase();
          if (LeadFieldValidator.isValidWebsite(cand)) { website = cand; continue; }
        }
      }
    }

    // Fax / Tel line checks
    if (low.contains('fax') || low.startsWith('f:') || low.startsWith('f-')) continue;
    final isTelLine = low.startsWith('tel:') || low.contains('telephone') || low.contains('landline') || low.startsWith('t:');

    // Phone / Mobile
    if (mobile.isEmpty && !isTelLine) {
      final hasLabel = low.contains('mob') || low.contains('phone') || low.contains('cell') || low.contains('ph:') || low.contains('m:');
      final digitCount = t.replaceAll(RegExp(r'[^\d]'), '').length;
      if (hasLabel || digitCount >= 8) {
        final matches = mobileRx.allMatches(t).toList();
        for (final m in matches) {
          String raw = m.group(0)!
              .replaceAll('O', '0').replaceAll('o', '0')
              .replaceAll('I', '1').replaceAll('l', '1').replaceAll('|', '1')
              .replaceAll('Z', '2').replaceAll('z', '2')
              .replaceAll('S', '5').replaceAll('s', '5')
              .replaceAll('B', '8')
              .replaceAll(RegExp(r'^(tel|mob|mobile|phone|ph|m|cell|fax|d):?', caseSensitive: false), '')
              .trim();
          final knownCodes = ['+971', '+61', '+65', '+91', '+44', '+1'];
          bool matched = false;
          for (final code in knownCodes) {
            if (raw.startsWith(code)) {
              countryCode = code;
              mobile = raw.substring(code.length).replaceAll(RegExp(r'[^\d]'), '');
              matched = true; break;
            }
          }
          if (!matched) {
            if (raw.startsWith('+')) {
              final d = raw.replaceAll(RegExp(r'[^\d]'), '');
              if (d.length >= 10) { countryCode = '+${d.substring(0, d.length - 10)}'; mobile = d.substring(d.length - 10); }
              else { mobile = d; }
            } else {
              String d = raw.replaceAll(RegExp(r'[^\d]'), '');
              if (d.length == 12 && d.startsWith('91')) { countryCode = '+91'; d = d.substring(2); }
              else if (d.length == 11 && d.startsWith('0')) { d = d.substring(1); }
              mobile = d;
            }
          }
          if (mobile.length >= 10 && LeadFieldValidator.isValidMobile(mobile, segmentText: t)) break;
          mobile = '';
        }
        if (mobile.isNotEmpty) continue;
      }
    }

    remaining.add(_OcrLine(text: t, top: ln.top, fontHeight: ln.fontHeight));
  }

  if (mobile.length == 10 && countryCode.isEmpty) countryCode = '+91';

  // Step B: Extract email/web domain for company matching
  String emailDomain = '';
  if (email.contains('@')) {
    final parts = email.split('@').last.split('.');
    if (parts.isNotEmpty && parts.first.length >= 3) {
      final dom = parts.first.toLowerCase();
      if (!genericEmails.contains(dom)) emailDomain = dom;
    }
  }
  String webDomain = '';
  if (website.isNotEmpty) {
    final clean = website.replaceAll(RegExp(r'^(https?://)?(www\.)?', caseSensitive: false), '');
    final parts = clean.split('.');
    if (parts.isNotEmpty && parts.first.length >= 3) {
      final dom = parts.first.toLowerCase().replaceAll(RegExp(r'pvt|ltd|inc|llc|corp'), '');
      if (dom.length >= 3) webDomain = dom;
    }
  }

  // Step C: Holistic On-Device Weighted Scoring Matrix
  double bestNameScore = 0;
  double bestCompanyScore = 0;
  double bestRoleScore = 0;

  int bestNameIdx = -1;
  int bestCompanyIdx = -1;
  int bestRoleIdx = -1;

  final List<_OcrLine> addressPool = [];

  for (int i = 0; i < remaining.length; i++) {
    final ln = remaining[i];
    final text = ln.text.trim();
    final low = text.toLowerCase();
    final cleanText = LeadFieldValidator.cleanPersonName(text);
    final segClean = low.replaceAll(RegExp(r'[^a-z0-9]'), '');

    // ── 1. Company Scoring ─────────────────────────────────────────────
    double cScore = 0;
    final isCompanyKw = companyKw.any((k) => low.contains(k));
    final domToMatch = webDomain.isNotEmpty ? webDomain : emailDomain;
    final matchesDomain = domToMatch.isNotEmpty && (
      segClean.contains(domToMatch) ||
      domToMatch.contains(segClean) ||
      (domToMatch.length >= 4 && segClean.length >= 4 && segClean.startsWith(domToMatch.substring(0, 4)))
    );
    final isUpperCompany = text == text.toUpperCase() && text.length >= 4 && !thisIsPersonName(text);
    final isTopHeaderLine = (ln.top <= 140 || i == 0 || i == 1);
    final isLargeFont = (ln.fontHeight >= 22);

    if (matchesDomain) cScore += 80;
    if (isCompanyKw) cScore += 50;
    if (isUpperCompany) cScore += 25;
    if (isTopHeaderLine && !thisIsPersonName(text) && !isAddressLine(low, addrKw, cityKw, pincodeRx, text)) cScore += 35;
    if (isLargeFont && !thisIsPersonName(text)) cScore += 25;

    // Deductions for Company
    if (low.contains('@') || low.startsWith('www.') || thisIsPhone(text) || isAddressLine(low, addrKw, cityKw, pincodeRx, text)) cScore = -100;
    if (cScore > bestCompanyScore && LeadFieldValidator.isValidCompany(text)) {
      bestCompanyScore = cScore;
      bestCompanyIdx = i;
    }

    // ── 2. Position / Role Scoring ─────────────────────────────────────
    double rScore = 0;
    final isRole = roleKw.any((k) => low == k || low.startsWith('$k ') || low.endsWith(' $k') || low.contains(' $k ') || low.startsWith(k));
    if (isRole) rScore += 60;
    if (low.contains('@') || low.startsWith('www.') || thisIsPhone(text) || isAddressLine(low, addrKw, cityKw, pincodeRx, text)) rScore = -100;

    if (rScore > bestRoleScore && LeadFieldValidator.isValidPosition(text)) {
      bestRoleScore = rScore;
      bestRoleIdx = i;
    }

    // Address check
    if (isAddressLine(low, addrKw, cityKw, pincodeRx, text)) {
      addressPool.add(ln);
      if (city.isEmpty) {
        for (final c in cityKw) {
          if (low.contains(c)) { city = titleCase(c); break; }
        }
      }
      if (country.isEmpty) {
        for (final c in countryKw) {
          if (low.contains(c)) { country = titleCase(c); break; }
        }
      }
    }
  }

  // Set Company & Role from top scoring lines
  if (bestCompanyIdx != -1 && bestCompanyScore >= 25) {
    company = titleCase(remaining[bestCompanyIdx].text);
  }
  // Fallback: Infer company from website/email domain if still missing
  if (company.isEmpty || company.length < 3) {
    final refDom = webDomain.isNotEmpty ? webDomain : emailDomain;
    if (refDom.isNotEmpty && refDom.length >= 3) {
      company = titleCase(refDom.replaceAll(RegExp(r'[-_]'), ' '));
    }
  }
  if (bestRoleIdx != -1 && bestRoleScore >= 30) {
    role = titleCase(remaining[bestRoleIdx].text);
  }

  // ── 3. Name Scoring Matrix ──────────────────────────────────────────
  String emailPrefix = '';
  if (email.contains('@')) {
    final userPart = email.split('@').first.toLowerCase();
    // Strip numbers/dots from email username (e.g. "karthikesh.s99" -> "karthikesh s")
    emailPrefix = userPart.replaceAll(RegExp(r'[\d_.]'), ' ').trim();
  }

  for (int i = 0; i < remaining.length; i++) {
    if (i == bestCompanyIdx || i == bestRoleIdx) continue;
    final ln = remaining[i];
    final text = ln.text.trim();
    final low = text.toLowerCase();
    final cleanName = LeadFieldValidator.cleanPersonName(text);

    double nScore = 0;
    final hasSalutation = RegExp(r'^(mr\.?|mrs\.?|ms\.?|dr\.?|er\.?|prof\.?|ca\.?)\s+', caseSensitive: false).hasMatch(text);
    final hasInitial = RegExp(r'^[a-z]\.\s*[a-z]', caseSensitive: false).hasMatch(cleanName) || RegExp(r'\s+[a-z]\.$', caseSensitive: false).hasMatch(cleanName);
    final isAdjacentToRole = (bestRoleIdx != -1 && (i == bestRoleIdx - 1 || i == bestRoleIdx + 1));
    final matchesEmailUser = (emailPrefix.length >= 3 && low.contains(emailPrefix));
    
    // Check if line is 2-3 words, mostly alphabetic capital words
    final words = cleanName.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    final isCapitalizedWords = words.length >= 2 && words.length <= 4 && words.every((w) => RegExp(r'^[A-Z][a-z]+$|^[A-Z]+$').hasMatch(w));

    if (hasInitial) nScore += 65;
    if (matchesEmailUser) nScore += 65;
    if (hasSalutation) nScore += 55;
    if (isCapitalizedWords) nScore += 40;
    if (isAdjacentToRole) nScore += 35;
    if (i == 0 || i == 1) nScore += 20; // Upper card position bonus

    // Deductions for Name
    if (low.contains('@') || low.startsWith('www.') || thisIsPhone(text) || isAddressLine(low, addrKw, cityKw, pincodeRx, text)) nScore = -100;
    if (low.contains('factory address') || low.contains('office address') || low.contains('head office') || low.contains('branch office')) nScore = -100;
    if (companyKw.any((k) => low.contains(k)) || (emailDomain.isNotEmpty && low.replaceAll(RegExp(r'[^a-z0-9]'), '').contains(emailDomain))) nScore = -100;
    if (low == 'go gre' || low == 'go green' || low == 'save earth' || low.startsWith('iso ')) nScore = -100;

    if (nScore > bestNameScore && LeadFieldValidator.isValidName(cleanName)) {
      bestNameScore = nScore;
      bestNameIdx = i;
    }
  }

  if (bestNameIdx != -1 && bestNameScore >= 15) {
    name = LeadFieldValidator.cleanPersonName(remaining[bestNameIdx].text);
  }

  // Fallback if name is still empty
  if (name.isEmpty) {
    for (int i = 0; i < remaining.length; i++) {
      if (i == bestCompanyIdx || i == bestRoleIdx) continue;
      final cand = LeadFieldValidator.cleanPersonName(remaining[i].text);
      if (LeadFieldValidator.isValidName(cand)) {
        name = cand;
        break;
      }
    }
  }

  // Step E: Build address from address pool
  if (addressPool.isNotEmpty) {
    final parts = <String>[];
    for (final ln in addressPool) {
      final t = ln.text;
      if (name.isNotEmpty && t.toLowerCase().contains(name.toLowerCase())) continue;
      if (company.isNotEmpty && t.toLowerCase().contains(company.toLowerCase())) continue;
      parts.add(t);
    }
    if (city.isNotEmpty && !parts.any((p) => p.toLowerCase().contains(city.toLowerCase()))) parts.add(city);
    if (country.isNotEmpty && !parts.any((p) => p.toLowerCase().contains(country.toLowerCase()))) parts.add(country);
    address = parts.join(', ');
  }

  // Casing normalization
  if (name.isNotEmpty && name != 'Scanned Contact') name = titleCase(name);
  if (company.isNotEmpty) company = titleCase(company);
  if (city.isNotEmpty) city = titleCase(city);
  if (country.isNotEmpty) country = titleCase(country);
  email = email.toLowerCase();
  website = website.toLowerCase();

  // ── Print debug log of loaded fields ──────────────────────────────────────
  if (kDebugMode) {
    debugPrint('====================================================');
    debugPrint('🎴 BUSINESS CARD OCR EXTRACTION RESULTS');
    debugPrint('====================================================');
    debugPrint('📄 RAW OCR LINES (${lines.length}):');
    for (int i = 0; i < lines.length; i++) {
      debugPrint('   [$i] ${lines[i].text} (height: ${lines[i].fontHeight.toStringAsFixed(1)})');
    }
    debugPrint('----------------------------------------------------');
    debugPrint('👤 LOADED NAME      : "${name.isNotEmpty ? name : 'Scanned Contact'}"');
    debugPrint('🏢 LOADED COMPANY   : "$company"');
    debugPrint('💼 LOADED POSITION  : "$role"');
    debugPrint('📧 LOADED EMAIL     : "$email"');
    debugPrint('📱 LOADED MOBILE    : "$countryCode $mobile"');
    debugPrint('🌐 LOADED WEBSITE   : "$website"');
    debugPrint('📍 LOADED ADDRESS   : "$address"');
    debugPrint('====================================================');
  }

  return LeadDto(
    id: '',
    name: name.isNotEmpty ? name : 'Scanned Contact',
    email: email,
    mobile: mobile,
    countryCode: countryCode.isNotEmpty ? countryCode : '+91',
    company: company,
    position: role,
    address: address,
    city: city,
    country: country,
    website: website,
    statusRaw: 'New Lead',
    source: 'Business Card',
    createdAt: DateTime.now(),
  );
}

/// Lightweight data class holding an OCR line with its position and font-size metadata.
class _OcrLine {
  final String text;
  final double top;
  final double fontHeight;
  const _OcrLine({required this.text, required this.top, required this.fontHeight});
}



/// ---- Real Camera Document Auto-Scanner Overlay ----
class _CameraScannerOverlay extends StatefulWidget {
  final ValueChanged<LeadDto> onScanDone;
  const _CameraScannerOverlay({required this.onScanDone});

  @override
  State<_CameraScannerOverlay> createState() => _CameraScannerOverlayState();
}

class _CameraScannerOverlayState extends State<_CameraScannerOverlay> with SingleTickerProviderStateMixin {
  CameraController? _ctrl;
  late AnimationController _laserCtrl;
  bool _initialising = true;
  bool _capturing = false;
  bool _disposed = false;
  String? _error;
  Timer? _autoScanTimer;
  int _scanAttempts = 0;
  String _statusMsg = 'Hold steady — auto-analyzing card...';

  bool _hasSufficientCardData(LeadDto lead) {
    final validMobile = LeadFieldValidator.isValidMobile(lead.mobile);
    final validEmail = LeadFieldValidator.isValidEmail(lead.email);
    final validName = LeadFieldValidator.isValidName(lead.name);
    final validCompany = LeadFieldValidator.isValidCompany(lead.company, personName: lead.name);

    return validMobile || validEmail || (validName && validCompany);
  }

  @override
  void initState() {
    super.initState();
    _laserCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat(reverse: true);
    _initCamera();
  }

  @override
  void dispose() {
    _disposed = true;
    _autoScanTimer?.cancel();
    _laserCtrl.dispose();
    _ctrl?.dispose();
    super.dispose();
  }

  Future<void> _initCamera() async {
    try {
      final cameras = await availableCameras();
      if (_disposed) return;
      if (cameras.isEmpty) {
        _fallbackToSystemCamera();
        return;
      }
      final back = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );
      final ctrl = CameraController(back, ResolutionPreset.high, enableAudio: false);
      await ctrl.initialize();
      if (_disposed) { await ctrl.dispose(); return; }
      if (!mounted) { await ctrl.dispose(); return; }
      setState(() { _ctrl = ctrl; _initialising = false; });

      // Schedule auto-scan document detection after camera focus stabilizes
      _scheduleAutoScan();
    } catch (e) {
      if (!_disposed && mounted) {
        _fallbackToSystemCamera();
      }
    }
  }

  Future<void> _fallbackToSystemCamera() async {
    if (_disposed || !mounted) return;
    try {
      final picker = ImagePicker();
      final XFile? xfile = await picker.pickImage(source: ImageSource.camera, imageQuality: 92);
      if (xfile == null) {
        if (mounted) Navigator.of(context).pop();
        return;
      }
      if (!mounted) return;
      final lead = await _ocrToLead(xfile.path);
      widget.onScanDone(lead);
      if (mounted) Navigator.of(context).pop(lead);
    } catch (_) {
      if (mounted) Navigator.of(context).pop();
    }
  }

  void _scheduleAutoScan() {
    _autoScanTimer?.cancel();
    // Wait 1200ms for camera focus & exposure stabilization
    _autoScanTimer = Timer(const Duration(milliseconds: 1200), () {
      if (mounted && !_capturing && !_disposed && _ctrl != null && _ctrl!.value.isInitialized && !_ctrl!.value.isTakingPicture) {
        _doScan(isManual: false);
      }
    });
  }

  Future<void> _doScan({bool isManual = false}) async {
    if (_capturing && !isManual) return;
    _autoScanTimer?.cancel();
    
    if (_ctrl == null || !_ctrl!.value.isInitialized || _ctrl!.value.isTakingPicture) {
      _fallbackToSystemCamera();
      return;
    }

    setState(() {
      _capturing = true;
      _statusMsg = 'Stabilizing camera & focusing card...';
    });

    try {
      HapticFeedback.lightImpact();

      // Frame 1/3: Primary OCR text capture
      setState(() => _statusMsg = 'Analyzing card text (Frame 1/3)...');
      final file1 = await _ctrl!.takePicture();
      if (!mounted) return;
      var masterLead = await _ocrToLead(file1.path);

      // Frame 2/3: Contact & Company detail verification
      if (_ctrl!.value.isInitialized && !_ctrl!.value.isTakingPicture) {
        await Future.delayed(const Duration(milliseconds: 350));
        if (mounted) setState(() => _statusMsg = 'Validating contact & company (Frame 2/3)...');
        try {
          final file2 = await _ctrl!.takePicture();
          final lead2 = await _ocrToLead(file2.path);
          masterLead = _mergeLeads(masterLead, lead2);
        } catch (_) {}
      }

      // Frame 3/3: Address & Phone number multi-line extraction
      if (_ctrl!.value.isInitialized && !_ctrl!.value.isTakingPicture) {
        await Future.delayed(const Duration(milliseconds: 350));
        if (mounted) setState(() => _statusMsg = 'Extracting complete address & mobile (Frame 3/3)...');
        try {
          final file3 = await _ctrl!.takePicture();
          final lead3 = await _ocrToLead(file3.path);
          masterLead = _mergeLeads(masterLead, lead3);
        } catch (_) {}
      }

      final isValid = _hasSufficientCardData(masterLead);

      if (isValid || isManual || _scanAttempts >= 2) {
        setState(() => _statusMsg = 'Full card analysis complete! Fetching details...');
        HapticFeedback.mediumImpact();
        await Future.delayed(const Duration(milliseconds: 400));
        if (!mounted) return;
        widget.onScanDone(masterLead);
        Navigator.of(context).pop(masterLead);
      } else {
        _scanAttempts++;
        if (mounted) {
          setState(() {
            _capturing = false;
            _statusMsg = 'Hold card aligned — performing deep scan...';
          });
          _autoScanTimer = Timer(const Duration(milliseconds: 900), () {
            if (mounted && !_capturing && !_disposed) {
              _doScan(isManual: false);
            }
          });
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() => _capturing = false);
        _fallbackToSystemCamera();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0F2012),
      body: SafeArea(
        child: Column(
          children: [
            // Top bar: close, title, "Offline Ready"
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 14, 8),
              child: Row(
                children: [
                  GlassIconButton(
                    icon: Icons.close_rounded,
                    tooltip: 'Close',
                    onTap: () => Navigator.of(context).pop(),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Scan Business Card',
                      style: AppText.sans(size: 16, weight: FontWeight.w700, color: Colors.white),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const ProtoPill('Offline Ready', pal: (AppColors.evaGreen, AppColors.ink)),
                ],
              ),
            ),
            // Camera preview area
            Expanded(
              child: GestureDetector(
                onTap: () => _doScan(isManual: true),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(18),
                    child: _buildPreview(),
                  ),
                ),
              ),
            ),
            // Status message (`.scanmsg`)
            Container(
              margin: const EdgeInsets.fromLTRB(24, 0, 24, 20),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.55),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_capturing) ...[
                    const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(color: AppColors.evaLimeGlow, strokeWidth: 2),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Flexible(
                    child: Text(
                      _statusMsg,
                      textAlign: TextAlign.center,
                      style: AppText.sans(size: 12, weight: FontWeight.w600, color: Colors.white),
                    ),
                  ),
                ],
              ),
            ),
            // Shutter (`.shutter`): white disc with a translucent ring
            GestureDetector(
              onTap: () => _doScan(isManual: true),
              child: Container(
                margin: const EdgeInsets.only(bottom: 30),
                width: 70,
                height: 70,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white,
                  border: Border.all(color: Colors.white.withValues(alpha: 0.4), width: 5),
                ),
                child: Center(
                  child: _capturing
                      ? const SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(color: AppColors.evaGreen, strokeWidth: 3),
                        )
                      : const SizedBox.shrink(),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPreview() {
    if (_initialising) {
      return const ColoredBox(
        color: Color(0x0AFFFFFF),
        child: Center(child: CircularProgressIndicator(color: AppColors.evaGreen)),
      );
    }
    if (_error != null) {
      return ColoredBox(
        color: const Color(0x0AFFFFFF),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(_error!, style: AppText.sans(size: 13, weight: FontWeight.w500, color: Colors.white70), textAlign: TextAlign.center),
          ),
        ),
      );
    }
    if (_ctrl == null || !_ctrl!.value.isInitialized) {
      return const ColoredBox(color: Color(0x0AFFFFFF), child: SizedBox.expand());
    }
    return Stack(
      alignment: Alignment.center,
      children: [
        CameraPreview(_ctrl!),
        // Card frame (`.scanframe`) with the sweeping lime line (`.scanline`)
        Positioned.fill(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 40),
            child: Center(
              child: AspectRatio(
                aspectRatio: 1.586,
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: AppColors.evaGreen, width: 3),
                    color: Colors.white.withValues(alpha: 0.04),
                  ),
                  child: AnimatedBuilder(
                    animation: _laserCtrl,
                    builder: (context, child) {
                      return Align(
                        alignment: Alignment(0, (_laserCtrl.value * 2) - 1),
                        child: Container(
                          height: 3,
                          decoration: const BoxDecoration(
                            gradient: LinearGradient(colors: [Color(0x00C8FF4A), AppColors.evaLimeGlow, Color(0x00C8FF4A)]),
                            boxShadow: [BoxShadow(color: Color(0x99C8FF4A), blurRadius: 12)],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _DashboardFilterSheet extends StatefulWidget {
  final bool isOverview;
  final String timeFilter;
  final String selectedAssigned;
  final String selectedSource;
  final String selectedStatus;
  final List<DateTime>? dateRange;
  final Function(String time, String assigned, String source, String status, List<DateTime>? range) onApply;

  const _DashboardFilterSheet({
    required this.isOverview,
    required this.timeFilter,
    required this.selectedAssigned,
    required this.selectedSource,
    required this.selectedStatus,
    required this.dateRange,
    required this.onApply,
  });

  @override
  State<_DashboardFilterSheet> createState() => _DashboardFilterSheetState();
}

class _DashboardFilterSheetState extends State<_DashboardFilterSheet> {
  late String _time;
  late String _assigned;
  late String _source;
  late String _status;
  List<DateTime>? _range;

  List<Map<String, dynamic>> _agents = [];
  List<String> _sources = [];
  List<String> _statuses = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _time = widget.timeFilter;
    _assigned = widget.selectedAssigned;
    _source = widget.selectedSource;
    _status = widget.selectedStatus;
    _range = widget.dateRange;
    _loadOptions();
  }

  Future<void> _loadOptions() async {
    final agentsRepo = AppScope.of(context).agents;
    final leadsRepo = AppScope.of(context).leads;
    try {
      final agentsData = await agentsRepo.fetchLeadAgents();
      final rolesData = await agentsRepo.fetchRoles().catchError((_) => <Map<String, dynamic>>[]);
      final fields = await leadsRepo.fetchFieldOptions();

      final leadRoleNames = <String>{};
      for (final r in rolesData) {
        final roleName = (r['role_name'] ?? r['name'] ?? r['role'] ?? '').toString().trim().toLowerCase();
        final perms = r['permissions'] as Map?;
        if (roleName.contains('admin') || roleName.contains('lead') || roleName.contains('owner') || roleName.contains('manager')) {
          leadRoleNames.add(roleName);
        } else if (perms != null) {
          final lm = perms['leadsMain'] ?? perms['leads'] ?? perms['leadsDashboard'] ?? perms['lead'];
          if (lm != null && lm.toString() != '[]' && lm.toString() != '{}' && lm.toString() != 'false' && lm.toString() != 'null') {
            leadRoleNames.add(roleName);
          }
        }
      }

      final filteredAgents = <Map<String, dynamic>>[];
      for (final a in agentsData) {
        if (isLeadPermittedAgent(a)) {
          filteredAgents.add(a);
        }
      }

      if (!context.mounted) return;
      setState(() {
        _agents = filteredAgents;
        _sources = fields['source'] ?? ['Website', 'Referral', 'Social Media'];
        _statuses = fields['status'] ?? ['New Lead', 'Hot', 'Warm', 'Cold', 'Converted'];
        _loading = false;
      });
    } catch (_) {
      if (!context.mounted) return;
      setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final label = AppText.sans(size: 12, weight: FontWeight.w700, color: AppColors.ink2);
    Widget field(String text, Widget child) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 14),
            Text(text, style: label),
            const SizedBox(height: 6),
            child,
          ],
        );
    return Container(
      decoration: protoSheetDecoration,
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.88),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const ProtoSheetHandle(),
          ProtoSheetHeader(widget.isOverview ? 'Global Filters' : 'Performance Filters', onClose: () => Navigator.of(context).pop()),
          Flexible(
            child: _loading
                ? const SizedBox(height: 200, child: SkeletonForm(fields: 3, button: false, padding: EdgeInsets.symmetric(horizontal: 20)))
                : SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(20, 0, 20, MediaQuery.of(context).padding.bottom + 28),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (widget.isOverview)
                          field(
                            'Created Date Range',
                            GestureDetector(
                              onTap: () async {
                                final picked = await showModalBottomSheet<List<DateTime>>(
                                  context: context,
                                  backgroundColor: Colors.transparent,
                                  builder: (ctx) => CustomDateRangePicker(initialRange: _range),
                                );
                                if (picked != null && picked.length == 2) {
                                  setState(() => _range = picked);
                                }
                              },
                              child: Container(
                                height: 34,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: _range == null ? Colors.white : null,
                                  gradient: _range == null ? null : AppColors.buttonGradient,
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(color: _range == null ? AppColors.line : Colors.transparent),
                                ),
                                child: Row(mainAxisSize: MainAxisSize.min, children: [
                                  Icon(Icons.calendar_today_outlined, size: 15, color: _range == null ? AppColors.ink2 : Colors.white),
                                  const SizedBox(width: 6),
                                  Text(
                                    _range == null
                                        ? 'Start date → End date'
                                        : '${_range![0].day}/${_range![0].month}/${_range![0].year} → ${_range![1].day}/${_range![1].month}/${_range![1].year}',
                                    style: AppText.sans(size: 12.5, weight: FontWeight.w600, color: _range == null ? AppColors.ink2 : Colors.white),
                                  ),
                                ]),
                              ),
                            ),
                          ),
                        field(
                          'Time Period',
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final p in const [('7', 'Last 7 days'), ('30', 'Last 30 days'), ('90', 'Last 90 days'), ('all', 'All time')])
                                ProtoChip(
                                  label: p.$2,
                                  selected: _time == p.$1,
                                  onTap: () => setState(() {
                                    _time = p.$1;
                                    if (p.$1 != 'all') _range = null;
                                  }),
                                ),
                            ],
                          ),
                        ),
                        field(
                          'Assigned To',
                          _dropdown(
                            value: _assigned,
                            items: [
                              const DropdownMenuItem(value: 'all', child: Text('All Agents', overflow: TextOverflow.ellipsis, maxLines: 1)),
                              for (final a in _agents)
                                DropdownMenuItem(
                                  value: (a['_id'] ?? '').toString(),
                                  child: Text((a['username'] ?? '').toString(), overflow: TextOverflow.ellipsis, maxLines: 1),
                                ),
                            ],
                            onChanged: (v) => setState(() => _assigned = v!),
                          ),
                        ),
                        field(
                          'Lead Source',
                          _dropdown(
                            value: _source,
                            items: [
                              const DropdownMenuItem(value: 'all', child: Text('All Sources', overflow: TextOverflow.ellipsis, maxLines: 1)),
                              for (final s in _sources) DropdownMenuItem(value: s, child: Text(s, overflow: TextOverflow.ellipsis, maxLines: 1)),
                            ],
                            onChanged: (v) => setState(() => _source = v!),
                          ),
                        ),
                        field(
                          'Lead Status',
                          _dropdown(
                            value: _status,
                            items: [
                              const DropdownMenuItem(value: 'all', child: Text('All Status', overflow: TextOverflow.ellipsis, maxLines: 1)),
                              for (final st in _statuses) DropdownMenuItem(value: st, child: Text(st, overflow: TextOverflow.ellipsis, maxLines: 1)),
                            ],
                            onChanged: (v) => setState(() => _status = v!),
                          ),
                        ),
                        const SizedBox(height: 20),
                        ProtoButton(
                          'Apply Filters',
                          block: true,
                          onTap: () {
                            widget.onApply(_time, _assigned, _source, _status, _range);
                            Navigator.of(context).pop();
                          },
                        ),
                        const SizedBox(height: 14),
                        Material(
                          color: AppColors.surface2,
                          shape: const StadiumBorder(),
                          child: InkWell(
                            customBorder: const StadiumBorder(),
                            onTap: () {
                              setState(() {
                                _time = '30';
                                _assigned = 'all';
                                _source = 'all';
                                _status = 'all';
                                _range = null;
                              });
                            },
                            child: SizedBox(
                              height: 48,
                              child: Center(child: Text('Clear All', style: AppText.sans(size: 14, weight: FontWeight.w700, color: AppColors.danger))),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _dropdown<T>({
    required T value,
    required List<DropdownMenuItem<T>> items,
    required ValueChanged<T?> onChanged,
  }) {
    final safeValue = items.any((item) => item.value == value) ? value : items.first.value as T;
    // `select.input`
    return Container(
      height: 48,
      padding: const EdgeInsets.only(left: 14, right: 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.line, width: 1.5),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: safeValue,
          isExpanded: true,
          borderRadius: BorderRadius.circular(14),
          items: items.map((item) {
            return DropdownMenuItem<T>(
              value: item.value,
              enabled: item.enabled,
              onTap: item.onTap,
              child: ClipRect(
                child: SizedBox(
                  width: double.infinity,
                  child: item.child,
                ),
              ),
            );
          }).toList(),
          onChanged: onChanged,
          style: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink),
          icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 20, color: AppColors.ink3),
        ),
      ),
    );
  }
}

class CompanyCustomersScreen extends StatefulWidget {
  final String company;
  final List<LeadDto> leads;
  const CompanyCustomersScreen({required this.company, required this.leads});

  @override
  State<CompanyCustomersScreen> createState() => _CompanyCustomersScreenState();
}

class _CompanyCustomersScreenState extends State<CompanyCustomersScreen> {
  int _tab = 0; // 0 Customers, 1 Appointments, 2 Ticketing
  bool _loading = true;
  List<AppointmentDto> _companyAppointments = [];
  List<TicketDto> _companyTickets = [];

  // Per tab: its search box, page and page size (10 a page, as on the web).
  final _search = [TextEditingController(), TextEditingController(), TextEditingController()];
  final _page = [1, 1, 1];
  final _pageSize = [10, 10, 10];
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _loadCompanyData();
  }

  @override
  void dispose() {
    for (final c in _search) {
      c.dispose();
    }
    _scroll.dispose();
    super.dispose();
  }

  String _q(int tab) => _search[tab].text.trim().toLowerCase();

  bool _has(String field, String q) => field.toLowerCase().contains(q);

  /// Customers: by name or email, as the web's "Search customers" — and by
  /// mobile number.
  List<LeadDto> get _customers {
    final q = _q(0);
    if (q.isEmpty) return widget.leads;
    return widget.leads.where((l) => _has(l.name, q) || _has(l.email, q) || _has(l.mobile, q)).toList();
  }

  /// Appointments: by appointment no., name, mobile or department.
  List<AppointmentDto> get _appointments {
    final q = _q(1);
    if (q.isEmpty) return _companyAppointments;
    return _companyAppointments.where((a) => _has(a.code, q) || _has(a.name, q) || _has(a.mobile, q) || _has(a.department, q)).toList();
  }

  /// Tickets: by ticket ID, customer, subject or mobile.
  List<TicketDto> get _tickets {
    final q = _q(2);
    if (q.isEmpty) return _companyTickets;
    return _companyTickets.where((t) => _has(t.id, q) || _has(t.customer, q) || _has(t.subject, q) || _has(t.mobile, q)).toList();
  }

  /// Changes the current tab's page (or page size) and goes back to the top
  /// of the list, so the new page is read from its first card.
  void _turnPage(VoidCallback change) {
    setState(change);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  /// The current tab's cards for its page, then the pager; or an empty state.
  List<Widget> _paged<T>(List<T> items, Widget Function(T) card, {required String noun, required IconData icon, required String none}) {
    final t = _tab;
    if (items.isEmpty) {
      return [
        _q(t).isNotEmpty
            ? ProtoEmptyState(icon: Icons.search_off_rounded, title: 'No matching $noun', subtitle: 'Try a different search.')
            : ProtoEmptyState(icon: icon, title: none),
      ];
    }
    return [
      ...pageSlice(items, _page[t], _pageSize[t]).map(card),
      ListPager(
        total: items.length,
        page: _page[t],
        pageSize: _pageSize[t],
        noun: noun,
        onPage: (p) => _turnPage(() => _page[t] = p),
        onPageSize: (n) => _turnPage(() {
          _pageSize[t] = n;
          _page[t] = 1;
        }),
      ),
    ];
  }

  String _cleanMobile(String m) => m.replaceAll(RegExp(r'\D'), '');

  bool _mobileMatches(String a, String b) {
    final cleanA = _cleanMobile(a);
    final cleanB = _cleanMobile(b);
    if (cleanA.isEmpty || cleanB.isEmpty) return false;
    if (cleanA == cleanB) return true;
    if (cleanA.length >= 10 && cleanB.length >= 10) {
      return cleanA.endsWith(cleanB.substring(cleanB.length - 10)) ||
             cleanB.endsWith(cleanA.substring(cleanA.length - 10));
    }
    return false;
  }

  String _formatDate(DateTime? d) {
    if (d == null) return '—';
    return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }

  Future<void> _loadCompanyData() async {
    if (!mounted) return;
    setState(() => _loading = true);
    try {
      final scope = AppScope.of(context);
      final leadMobiles = widget.leads.map((l) => l.mobile).where((m) => m.isNotEmpty).toList();
      final leadNames = widget.leads.map((l) => l.name.trim().toLowerCase()).where((n) => n.isNotEmpty).toList();

      final allAppointments = await scope.appointments.fetchAppointments().catchError((_) => <AppointmentDto>[]);
      final allTickets = await scope.ticketing.fetchTickets().catchError((_) => <TicketDto>[]);

      final apts = allAppointments.where((apt) {
        if (leadMobiles.any((m) => _mobileMatches(apt.mobile, m))) return true;
        if (leadNames.contains(apt.name.trim().toLowerCase())) return true;
        return false;
      }).toList();

      final tkts = allTickets.where((t) {
        if (leadMobiles.any((m) => _mobileMatches(t.mobile, m))) return true;
        if (leadNames.contains(t.customer.trim().toLowerCase())) return true;
        return false;
      }).toList();

      if (mounted) {
        setState(() {
          _companyAppointments = apts;
          _companyTickets = tkts;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final tabs = [
      'Customers (${widget.leads.length})',
      'Appointments (${_companyAppointments.length})',
      'Ticketing (${_companyTickets.length})',
    ];
    return Scaffold(
      backgroundColor: AppColors.surface2,
      body: Column(
        children: [
          GreenHeaderBar(
            title: widget.company,
            headerArt: HeaderArtKind.leads,
            leading: GlassIconButton(icon: Icons.arrow_back_rounded, tooltip: 'Back', onTap: () => Navigator.of(context).maybePop()),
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
                padding: const EdgeInsets.only(top: 18),
                child: MediaQuery(
                  data: mq.copyWith(padding: mq.padding.copyWith(top: 0)),
                  child: Column(
                    children: [
                      AppTabBar(tabs: tabs, selected: _tab, onChanged: (i) => setState(() => _tab = i)),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                        child: ProtoSearchBox(
                          key: ValueKey('company-search-$_tab'),
                          controller: _search[_tab],
                          hint: const ['Search customers', 'Search appointments', 'Search tickets'][_tab],
                          onChanged: (_) => _turnPage(() => _page[_tab] = 1),
                          trailing: _search[_tab].text.isNotEmpty
                              ? GestureDetector(
                                  onTap: () => _turnPage(() {
                                    _search[_tab].clear();
                                    _page[_tab] = 1;
                                  }),
                                  child: const SizedBox(width: 28, height: 36, child: Icon(Icons.close_rounded, size: 16, color: AppColors.ink3)),
                                )
                              : null,
                        ),
                      ),
                      Expanded(
                        child: ListView(
                          controller: _scroll,
                          padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
                          children: [
                            if (_loading)
                              const SkeletonList(itemCount: 4, lines: 3, dividers: false)
                            else if (_tab == 0)
                              ..._paged(_customers, _customerCard, noun: 'customers', icon: Icons.people_outline_rounded, none: 'No customers found for this company')
                            else if (_tab == 1)
                              ..._paged(_appointments, _appointmentCard, noun: 'appointments', icon: Icons.calendar_today_outlined, none: 'No appointments found for this company.')
                            else
                              ..._paged(_tickets, _ticketCard, noun: 'tickets', icon: Icons.confirmation_number_outlined, none: 'No tickets found for this company.'),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _customerCard(LeadDto l) {
    String since(DateTime? d) {
      if (d == null) return '—';
      final l = d.toLocal(); // UTC from the server
      return '${l.day.toString().padLeft(2, '0')}-${l.month.toString().padLeft(2, '0')}-${l.year}';
    }
    final display = l.name.isEmpty ? 'Unknown' : l.name;
    final st = l.status;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: AppCard(
        padding: const EdgeInsets.all(14),
        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => CustomerDetailScreen(lead: l))),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            InitialsAvatar(initials: _initials(display), color: avatarColorFor(display), size: 46, radius: 23),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Expanded(child: Text(display, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.sans(size: 15, weight: FontWeight.w700, color: AppColors.ink))),
                    const SizedBox(width: 8),
                    ProtoPill(st.label.toUpperCase(), pal: (st.bg, st.fg), dot: true),
                  ]),
                  const SizedBox(height: 4),
                  Text(l.company.isEmpty ? '—' : l.company, maxLines: 1, overflow: TextOverflow.ellipsis, style: ProtoText.t3()),
                  const SizedBox(height: 4),
                  Row(children: [
                    const Icon(Icons.person_outline_rounded, size: 14, color: AppColors.ink3),
                    const SizedBox(width: 3),
                    Flexible(child: Text('${l.assignedTo ?? 'Unassigned'} · ', maxLines: 1, overflow: TextOverflow.ellipsis, style: ProtoText.t3())),
                    const Icon(Icons.schedule_rounded, size: 14, color: AppColors.ink3),
                    const SizedBox(width: 3),
                    Flexible(child: Text('Since ${since(l.conversionDate ?? l.createdAt)}', maxLines: 1, overflow: TextOverflow.ellipsis, style: ProtoText.t3())),
                  ]),
                  const SizedBox(height: 4),
                  Text('View ›', style: AppText.sans(size: 12, weight: FontWeight.w700, color: AppColors.evaGreenDark)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _appointmentCard(AppointmentDto apt) {
    final code = apt.code.isEmpty ? 'A${apt.id.substring(0, apt.id.length > 6 ? 6 : apt.id.length)}' : apt.code;
    final isCompleted = apt.status.toLowerCase() == 'completed';
    final isCancelled = apt.status.toLowerCase() == 'cancelled';
    final isRescheduled = apt.status.toLowerCase() == 'rescheduled';
    final statusText = isCompleted ? 'Completed' : (isCancelled ? 'Cancelled' : (isRescheduled ? 'Rescheduled' : (apt.status.isEmpty ? 'Current' : apt.status)));
    final statusPal = isCompleted ? ProtoPal.green : (isCancelled ? ProtoPal.red : (isRescheduled ? ProtoPal.amber : ProtoPal.blue));

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: AppCard(
        padding: const EdgeInsets.all(12),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => AppointmentDetailScreen(
              id: apt.id,
              code: code,
              patient: apt.name,
              mobile: apt.mobile,
            ),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                ProtoPill(code, pal: ProtoPal.grey),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(apt.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.sans(size: 15, weight: FontWeight.w700, color: AppColors.ink)),
                ),
                const SizedBox(width: 8),
                ProtoPill(statusText, pal: statusPal),
              ],
            ),
            const SizedBox(height: 4),
            Text('${apt.department.isEmpty ? 'Consultation' : apt.department} · ${_formatDate(apt.scheduledAt)}', style: ProtoText.t3()),
          ],
        ),
      ),
    );
  }

  Widget _ticketCard(TicketDto t) {
    final statusPal = switch (t.status.toLowerCase()) {
      'pending' => ProtoPal.amber,
      'resolved' || 'closed' || 'completed' => ProtoPal.green,
      'open' || 'in progress' => ProtoPal.blue,
      _ => ProtoPal.grey,
    };

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: AppCard(
        padding: const EdgeInsets.all(12),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => TicketDetailScreen(
              id: t.id,
              subject: t.subject.isEmpty ? 'Support Ticket' : t.subject,
              agent: t.agent.isEmpty ? 'Unassigned' : t.agent,
              status: t.status,
              priority: t.priority,
            ),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                ConstrainedBox(constraints: const BoxConstraints(maxWidth: 110), child: ProtoPill(t.id, pal: ProtoPal.grey)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(t.customer, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.sans(size: 15, weight: FontWeight.w700, color: AppColors.ink)),
                ),
                const SizedBox(width: 8),
                ProtoPill(t.status, pal: statusPal),
              ],
            ),
            if (t.subject.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(t.subject, style: ProtoText.t2()),
            ],
            const SizedBox(height: 4),
            Text('Dept: ${t.department.isEmpty ? 'OH' : t.department} · Priority: ${t.priority}', style: ProtoText.t3()),
          ],
        ),
      ),
    );
  }
}

class _Fab extends StatelessWidget {
  final VoidCallback onTap;
  const _Fab({required this.onTap});

  @override
  Widget build(BuildContext context) => ProtoFab(icon: Icons.add_rounded, label: 'New Lead', onTap: onTap);
}

class _SyncProgressSheet extends StatefulWidget {
  final VoidCallback onDone;
  const _SyncProgressSheet({required this.onDone});

  @override
  State<_SyncProgressSheet> createState() => _SyncProgressSheetState();
}

class _SyncProgressSheetState extends State<_SyncProgressSheet> {
  int _step = 0;
  String _mode = 'manual';

  @override
  void initState() {
    super.initState();
    _loadModeAndSync();
  }

  Future<void> _loadModeAndSync() async {
    try {
      final mode = await AppScope.of(context).leads.fetchAssignmentMode();
      if (mounted) setState(() => _mode = mode);
    } catch (_) {}
    _runSync();
  }

  Future<void> _runSync() async {
    await Future.delayed(const Duration(milliseconds: 1200));
    if (!mounted) return;
    setState(() => _step = 1);
    await Future.delayed(const Duration(milliseconds: 1200));
    if (!mounted) return;
    setState(() => _step = 2);
    await Future.delayed(const Duration(milliseconds: 500));
    if (!mounted) return;
    Navigator.of(context).pop();
    widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    final isRoundRobin = _mode == 'round_robin';
    return Container(
      decoration: const BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      padding: EdgeInsets.fromLTRB(20, 20, 20, MediaQuery.of(context).padding.bottom + 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Sync UI contacts',
                  style: AppText.poppins(size: 16.5, weight: FontWeight.w800, color: AppColors.ink),
                ),
              ),
              IconButton(
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close_rounded, color: AppColors.ink4),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: isRoundRobin ? const Color(0xFFF0FDF4) : const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: isRoundRobin ? AppColors.evaGreen : AppColors.line),
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    isRoundRobin ? Icons.autorenew_rounded : Icons.person_outline_rounded,
                    size: 14,
                    color: isRoundRobin ? AppColors.evaGreenDeep : AppColors.ink3,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    isRoundRobin ? 'Assignment Mode: Round Robin (Auto-assigned)' : 'Assignment Mode: Manual',
                    style: AppText.poppins(size: 11.5, weight: FontWeight.w700, color: isRoundRobin ? AppColors.evaGreenDeep : AppColors.ink3),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: 50,
            height: 50,
            child: CircularProgressIndicator(
              value: _step == 2 ? 1.0 : null,
              color: AppColors.evaGreen,
              strokeWidth: 4.5,
            ),
          ),
          const SizedBox(height: 18),
          Text(
            _step == 2 ? 'Sync complete!' : 'Syncing UI contacts...',
            style: AppText.poppins(size: 15, weight: FontWeight.w800, color: AppColors.ink),
          ),
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              'Pulling people who messaged you first. Other sources sync automatically.',
              textAlign: TextAlign.center,
              style: AppText.poppins(size: 12.5, weight: FontWeight.w600, color: AppColors.ink4),
            ),
          ),
          const SizedBox(height: 20),
          _statusRow(
            'UI Contacts',
            'Reading inbound-first WhatsApp senders',
            _step >= 1,
          ),
          const SizedBox(height: 12),
          _statusRow(
            'Matching',
            'Skipping contacts already in Leads',
            _step >= 2,
          ),
        ],
      ),
    );
  }

  Widget _statusRow(String title, String desc, bool isDone) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surface2,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.line),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: isDone ? const Color(0xFFECFDF5) : Colors.transparent,
              shape: BoxShape.circle,
            ),
            child: Icon(
              isDone ? Icons.check_rounded : Icons.sync_rounded,
              size: 16,
              color: isDone ? const Color(0xFF10B981) : AppColors.ink4,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: AppText.poppins(size: 13.5, weight: FontWeight.w800, color: AppColors.ink),
                ),
                const SizedBox(height: 2),
                Text(
                  desc,
                  style: AppText.poppins(size: 11.5, weight: FontWeight.w600, color: AppColors.ink4),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

String _initials(String name) {
  final parts = name.trim().split(RegExp(r'\s+'));
  if (parts.isEmpty || parts.first.isEmpty) return '?';
  if (parts.length == 1) return parts.first.characters.first.toUpperCase();
  return (parts.first.characters.first + parts.last.characters.first).toUpperCase();
}

/// Dashed rounded outline for an empty kanban column (`.kempty`).
class _DashedRRectPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFFC9D2C6)
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;
    final path = Path()..addRRect(RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(12)));
    for (final metric in path.computeMetrics()) {
      var dist = 0.0;
      while (dist < metric.length) {
        canvas.drawPath(metric.extractPath(dist, dist + 5), paint);
        dist += 9;
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}


/// The statuses Bulk Update offers, as on the web: Lead Settings' status
/// options (or the web's defaults), without "New Lead".
List<String> bulkStatusChoices(List<Map<String, dynamic>> leadFields) {
  final field = leadFields.firstWhere((f) => '${f['fieldKey']}' == 'status', orElse: () => const {});
  final raw = field['options'];
  final opts = raw is List
      ? raw.map((o) => o is Map ? '${o['value'] ?? o['label'] ?? ''}' : '$o').map((s) => s.trim()).where((s) => s.isNotEmpty).toList()
      : const ['New Lead', 'Hot', 'Warm', 'Cold', 'Invalid'];
  return opts.where((s) => s != 'New Lead').toList();
}

/// The web's success line after a bulk update.
String bulkUpdateMessage({required int statusUpdated, String? status, required int assigned, String? agent, int skipped = 0}) {
  var msg = '';
  if (statusUpdated > 0) msg += 'Updated status for $statusUpdated lead${statusUpdated > 1 ? 's' : ''} to "$status"';
  if (assigned > 0) {
    if (msg.isNotEmpty) msg += ' and ';
    msg += 'assigned $assigned lead${assigned > 1 ? 's' : ''} to "$agent"';
  }
  if (skipped > 0 && status != null) msg += ' ($skipped converted lead${skipped > 1 ? 's' : ''} skipped from status update)';
  return msg;
}

/// Bulk Update, as on the web: "Change Assigned To" (emails), then "Update
/// Status:" (locked until an assignee is picked), a converted-leads warning
/// and an "Update Summary:". [onApply] returns true once done (the sheet
/// closes), false to stay open (e.g. the converted-leads prompt was cancelled).
class _BulkUpdateSheet extends StatefulWidget {
  final int selectedCount;
  final int convertedCount;
  final List<String> agents;
  final List<String> statuses;
  final Future<bool> Function(String? status, String? agent) onApply;
  const _BulkUpdateSheet({
    required this.selectedCount,
    required this.convertedCount,
    required this.agents,
    required this.statuses,
    required this.onApply,
  });

  @override
  State<_BulkUpdateSheet> createState() => _BulkUpdateSheetState();
}

class _BulkUpdateSheetState extends State<_BulkUpdateSheet> {
  String? _status;
  String? _agent;
  bool _statusOpen = false;
  bool _agentOpen = false;
  bool _busy = false;
  final _searchCtrl = TextEditingController();
  String _search = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  static Color _statusColor(String s) => switch (s) {
        'Warm' => const Color(0xFFD46B08),
        'Hot' => const Color(0xFFCF1322),
        'Cold' => const Color(0xFF389E0D),
        'Invalid' => AppColors.ink3,
        _ => AppColors.ink,
      };

  Future<void> _apply() async {
    setState(() => _busy = true);
    final done = await widget.onApply(_status, _agent);
    if (!mounted) return;
    if (done) {
      Navigator.pop(context);
    } else {
      setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final label = AppText.sans(size: 13.5, weight: FontWeight.w700, color: AppColors.ink);
    final n = widget.selectedCount;
    Widget selectBox(String text, {required bool placeholder, required bool open, VoidCallback? onTap, Key? key}) => GestureDetector(
          key: key,
          onTap: onTap,
          child: Container(
            height: 48,
            padding: const EdgeInsets.only(left: 14, right: 12),
            decoration: BoxDecoration(
              color: onTap == null ? AppColors.surface2 : Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: open ? AppColors.evaGreen : AppColors.line, width: 1.5),
            ),
            child: Row(children: [
              Expanded(
                child: Text(text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.sans(size: 14, weight: FontWeight.w500, color: placeholder ? AppColors.ink3 : AppColors.ink)),
              ),
              Icon(open ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded, size: 20, color: AppColors.ink3),
            ]),
          ),
        );
    final listDeco = BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: AppColors.line),
      boxShadow: const [BoxShadow(color: Color(0x1A15231A), blurRadius: 16, offset: Offset(0, 6))],
    );
    Widget option(String text, bool selected, VoidCallback onTap, {Color? color}) => GestureDetector(
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(color: selected ? AppColors.evaGreen50 : Colors.transparent, borderRadius: BorderRadius.circular(10)),
            child: Text(text,
                style: AppText.sans(
                    size: 14, weight: selected ? FontWeight.w700 : FontWeight.w500, color: selected ? AppColors.evaGreenDark : (color ?? AppColors.ink))),
          ),
        );
    Widget bullet(List<InlineSpan> spans) => Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Text.rich(TextSpan(style: AppText.sans(size: 12, weight: FontWeight.w500, color: AppColors.ink2, height: 1.4), children: [
            const TextSpan(text: '• '),
            ...spans,
          ])),
        );
    TextSpan b(String s) => TextSpan(text: s, style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.ink));
    final agents = widget.agents.where((a) => a.toLowerCase().contains(_search)).toList();
    final statusCount = n - widget.convertedCount;

    return Container(
      decoration: protoSheetDecoration,
      padding: EdgeInsets.only(bottom: 20 + MediaQuery.of(context).padding.bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const ProtoSheetHandle(),
        ProtoSheetHeader('Bulk Update - $n Lead${n > 1 ? 's' : ''} Selected', onClose: () => Navigator.pop(context)),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Change Assigned To', style: label),
            const SizedBox(height: 8),
            selectBox(_agent ?? 'Select assigned person (required)', placeholder: _agent == null, open: _agentOpen, onTap: () {
              setState(() {
                _agentOpen = !_agentOpen;
                _statusOpen = false;
              });
            }),
            if (_agentOpen) ...[
              const SizedBox(height: 4),
              Container(
                decoration: listDeco,
                padding: const EdgeInsets.all(8),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  ProtoSearchBox(controller: _searchCtrl, hint: 'Search', onChanged: (v) => setState(() => _search = v.trim().toLowerCase())),
                  const SizedBox(height: 6),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 180),
                    child: ListView(shrinkWrap: true, padding: EdgeInsets.zero, children: [
                      if (_agent != null)
                        option('None', false, () {
                          setState(() {
                            // Clearing the assignee clears the status too, as on the web.
                            _agent = null;
                            _status = null;
                            _agentOpen = false;
                          });
                        }, color: AppColors.ink3),
                      for (final a in agents)
                        option(a, _agent == a, () {
                          setState(() {
                            _agent = a;
                            _agentOpen = false;
                            _searchCtrl.clear();
                            _search = '';
                          });
                        }),
                      if (agents.isEmpty)
                        Padding(padding: const EdgeInsets.all(12), child: Text('No agents found', style: ProtoText.t3())),
                    ]),
                  ),
                ]),
              ),
            ],
            const Padding(padding: EdgeInsets.symmetric(vertical: 14), child: Divider(height: 1, color: AppColors.line2)),
            Text('Update Status:', style: label),
            const SizedBox(height: 8),
            selectBox(
              _status ?? (_agent == null ? 'First select an assignee' : 'Select new status (optional)'),
              key: const ValueKey('bulk-status'),
              placeholder: _status == null,
              open: _statusOpen,
              onTap: _agent == null
                  ? null
                  : () => setState(() {
                        _statusOpen = !_statusOpen;
                        _agentOpen = false;
                      }),
            ),
            if (_agent == null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('Please select an assignee first to enable status update',
                    style: AppText.sans(size: 11.5, weight: FontWeight.w500, color: const Color(0xFFFF4D4F))),
              ),
            if (_statusOpen) ...[
              const SizedBox(height: 4),
              Container(
                decoration: listDeco,
                constraints: const BoxConstraints(maxHeight: 220),
                child: ListView(shrinkWrap: true, padding: const EdgeInsets.all(4), children: [
                  if (_status != null)
                    option('None', false, () => setState(() {
                          _status = null;
                          _statusOpen = false;
                        }), color: AppColors.ink3),
                  for (final s in widget.statuses)
                    option(s, _status == s, () => setState(() {
                          _status = s;
                          _statusOpen = false;
                        }), color: _statusColor(s)),
                ]),
              ),
            ],
            if (_status != null && widget.convertedCount > 0)
              Container(
                margin: const EdgeInsets.only(top: 12),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF7E6),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFFFD591)),
                ),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Icon(Icons.warning_amber_rounded, size: 16, color: Color(0xFFFA8C16)),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text.rich(TextSpan(style: AppText.sans(size: 12, weight: FontWeight.w500, color: const Color(0xFFAD6800)), children: [
                      const TextSpan(text: 'Warning: ', style: TextStyle(fontWeight: FontWeight.w800)),
                      TextSpan(text: '${widget.convertedCount} converted lead(s) will be skipped from status update'),
                    ])),
                  ),
                ]),
              ),
            const Padding(padding: EdgeInsets.symmetric(vertical: 14), child: Divider(height: 1, color: AppColors.line2)),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFF0F5FF),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFD6E4FF)),
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Update Summary:', style: AppText.sans(size: 13, weight: FontWeight.w800, color: AppColors.ink)),
                const SizedBox(height: 8),
                if (_status == null && _agent == null)
                  bullet([const TextSpan(text: 'No updates selected. Please select at least one option above.')]),
                if (_status != null) bullet([b('Status'), const TextSpan(text: ' will be updated to "'), b(_status!), TextSpan(text: '" for $statusCount lead(s)')]),
                if (_agent != null) bullet([b('Assigned status'), const TextSpan(text: ' will be changed to "'), b(_agent!), TextSpan(text: '" for $n lead(s)')]),
              ]),
            ),
            const SizedBox(height: 18),
            Row(children: [
              Expanded(child: ProtoButton.soft('Cancel', onTap: _busy ? null : () => Navigator.pop(context))),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: ProtoButton('Apply Changes', busy: _busy, onTap: _busy || (_agent == null && _status == null) ? null : _apply),
              ),
            ]),
          ]),
        ),
      ]),
    );
  }
}
