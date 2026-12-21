import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api/app_scope.dart';
import '../api/dto.dart';
import '../shell/app_nav.dart';
import '../shell/nav_access.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import '../widgets/common.dart';
import '../widgets/dashboard_sheets.dart' show appToast, showAppSheet;
import '../widgets/date_range_sheet.dart';
import '../widgets/proto_ui.dart';
import '../widgets/skeleton.dart';
import 'catalog_orders_screen.dart' show ExportOptionsBottomSheet, saveExportFile;


/// Top-level Payments module screen matching my.askeva.io/payments.
class PaymentsScreen extends StatefulWidget {
  const PaymentsScreen({super.key});

  @override
  State<PaymentsScreen> createState() => _PaymentsScreenState();
}

class _PaymentsScreenState extends State<PaymentsScreen> with SingleTickerProviderStateMixin {
  late TabController _tabController;
  int _currentTab = 0;

  // Transactions State
  List<PaymentTransactionDto> _transactions = [];
  bool _loadingTxns = true;
  String _searchQuery = '';
  String _paymentTypeFilter = 'All Payment';
  String _statusFilter = 'All Status';
  DateTimeRange? _dateRange;

  // Configurations State
  int _configSubTab = 0; // 0 = Whatsapp Pay, 1 = Payment Link
  List<WhatsappPayConfigDto> _whatsappConfigs = [];
  List<PaymentLinkConfigDto> _linkConfigs = [];
  bool _loadingConfigs = true;

  // Payment Notification State
  PaymentNotificationConfigDto _notifConfig = PaymentNotificationConfigDto();
  bool _loadingNotif = true;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    _tabController.addListener(() {
      if (_tabController.indexIsChanging) return;
      setState(() => _currentTab = _tabController.index);
    });
    _loadAllData();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadAllData() async {
    await Future.wait([
      _loadTransactions(),
      _loadConfigs(),
      _loadNotificationSettings(),
    ]);
  }

  /// Loads every transaction (or every one in the picked date range), like the web.
  /// Type / status / search filters and the summary cards work on this full list.
  Future<void> _loadTransactions() async {
    try {
      final repo = AppScope.of(context).payments;
      final txs = await repo.fetchWhatsappPayTransactions(
        from: _dateRange?.start,
        to: _dateRange?.end,
      );
      if (mounted) {
        setState(() {
          _transactions = txs;
          _loadingTxns = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _transactions = [];
          _loadingTxns = false;
        });
        appToast(context, 'Could not load payment transactions. Pull down to retry.', isError: true);
      }
    }
  }

  Future<void> _loadConfigs() async {
    try {
      final repo = AppScope.of(context).payments;
      final wa = await repo.fetchWhatsappPayConfigs();
      final lnk = await repo.fetchPaymentLinkConfigs();
      if (mounted) {
        setState(() {
          _whatsappConfigs = wa;
          _linkConfigs = lnk;
          _loadingConfigs = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loadingConfigs = false);
    }
  }

  Future<void> _loadNotificationSettings() async {
    try {
      final repo = AppScope.of(context).payments;
      final n = await repo.fetchNotificationSettings();
      if (mounted) {
        setState(() {
          _notifConfig = n;
          _loadingNotif = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loadingNotif = false);
    }
  }

  Future<void> _exportTransactionsCsv() async {
    final filtered = _getFilteredTransactions();
    final result = await showAppSheet<Map<String, String>>(
      context,
      ExportOptionsBottomSheet(
        totalCount: _transactions.length,
        filteredCount: filtered.length,
      ),
    );

    if (result == null || !mounted) return;

    final format = result['format'] ?? 'CSV';
    final txList = filtered; // Always export current filtered view

    final now = DateTime.now();
    final dateStr = '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final filename = 'transactions_$dateStr.${format.toLowerCase()}';

    String content = '';
    if (format == 'JSON') {
      final jsonList = txList.map((t) => t.toJson()).toList();
      content = const JsonEncoder.withIndent('  ').convert(jsonList);
    } else {
      final buffer = StringBuffer();
      buffer.writeln('S.No,Transaction ID,Order ID,Payment Type,Recipient,Status,Amount,Method,Timestamp');
      for (int i = 0; i < txList.length; i++) {
        final t = txList[i];
        final ts = t.createdAt != null ? _formatDate(t.createdAt!) : '';
        buffer.writeln('${i + 1},"${t.transactionId}","${t.orderId}","${t.paymentType}","${t.recipientId}","${t.status}",${t.amount},"${t.method}","$ts"');
      }
      content = buffer.toString();
    }

    await saveExportFile(context: context, filename: filename, content: content);
  }

  String _formatDate(DateTime d) {
    final dd = d.day.toString().padLeft(2, '0');
    final mm = d.month.toString().padLeft(2, '0');
    final yy = d.year.toString().substring(2);
    final hh = (d.hour > 12 ? d.hour - 12 : (d.hour == 0 ? 12 : d.hour)).toString().padLeft(2, '0');
    final min = d.minute.toString().padLeft(2, '0');
    final ampm = d.hour >= 12 ? 'pm' : 'am';
    return '$dd/$mm/$yy, $hh:$min $ampm';
  }

  List<PaymentTransactionDto> _getFilteredTransactions() {
    final q = _searchQuery.toLowerCase().trim();
    final start = _dateRange != null ? DateTime(_dateRange!.start.year, _dateRange!.start.month, _dateRange!.start.day, 0, 0, 0) : null;
    final end = _dateRange != null ? DateTime(_dateRange!.end.year, _dateRange!.end.month, _dateRange!.end.day, 23, 59, 59) : null;

    // Same rules as my.askeva.io/payments: type comes from the order ID prefix
    // (set by the repository), status is the server's success / failed / pending.
    return _transactions.where((t) {
      // 1. Payment Type Filter
      if (_paymentTypeFilter != 'All Payment' && _paymentTypeFilter != 'All') {
        if (t.paymentType != _paymentTypeFilter) return false;
      }

      // 2. Status Filter
      if (_statusFilter != 'All Status' && _statusFilter != 'All') {
        if (t.status.toLowerCase().trim() != _statusFilter.toLowerCase()) return false;
      }

      // 3. Date Range Filter
      if (start != null && end != null && t.createdAt != null) {
        if (t.createdAt!.isBefore(start) || t.createdAt!.isAfter(end)) {
          return false;
        }
      }

      // 4. Text Search Query (web: Order ID, Trans ID, Phone)
      if (q.isNotEmpty) {
        final match = t.orderId.toLowerCase().contains(q) ||
            t.transactionId.toLowerCase().contains(q) ||
            t.recipientId.toLowerCase().contains(q);
        if (!match) return false;
      }

      return true;
    }).toList();
  }


  @override
  Widget build(BuildContext context) {
    final nav = AppNav.of(context);
    const labels = ['Transactions', 'Payment Notification', 'Configurations'];
    final tabs = allowedTabs(context, AppRoute.payments, labels);
    if (!tabs.contains(_currentTab)) _currentTab = tabs.first;

    return GreenHeaderScaffold(
      title: 'Payments',
      onMenu: nav.openDrawer,
      actions: [
        GlassIconButton(
          icon: Icons.refresh_rounded,
          tooltip: 'Refresh Data',
          onTap: () {
            appToast(context, 'Refreshing payments data...');
            _loadAllData();
          },
        ),
      ],
      // Tab order matches my.askeva.io/payments: Transactions, Payment
      // Notification, Configurations — text tabs on the sheet (`.seg` there).
      sheet: Column(
        children: [
          if (tabs.length > 1)
            AppTabBar(
              tabs: [for (final i in tabs) labels[i]],
              selected: tabs.indexOf(_currentTab),
              onChanged: (pos) {
                final i = tabs[pos];
                setState(() {
                  _currentTab = i;
                  _tabController.animateTo(i);
                });
              },
            ),
          Expanded(
            child: IndexedStack(
              index: _currentTab,
              children: [
                _buildTransactionsTab(),
                _buildNotificationTab(),
                _buildConfigurationsTab(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ===========================================================================
  // TAB 1: TRANSACTIONS TAB
  // ===========================================================================

  Widget _buildTransactionsTab() {
    if (_loadingTxns) {
      // Metric cards, the search & filters card, then transaction cards.
      return const SkeletonView(
        padding: EdgeInsets.fromLTRB(16, 14, 16, 0),
        children: [
          SkeletonStats(count: 2, padding: EdgeInsets.zero),
          SizedBox(height: 16),
          SkeletonBox(height: 150, radius: 16),
          SizedBox(height: 16),
          SkeletonCards(count: 4, lines: 0, padding: EdgeInsets.zero),
        ],
      );
    }

    final filtered = _getFilteredTransactions();

    // Summary cards mirror the web app exactly: they're computed from the
    // currently filtered list (`p` in the web bundle) — every filter
    // (Status, Payment Type, search, date range) narrows both the table
    // and these cards together. Confirmed from the live web bundle:
    // `["success","failed","pending"].map(s => p.filter(t => t.status
    // === s).length)` and `p.filter(t => t.status === "success")
    // .reduce((sum,t) => sum + t.amount, 0)`, where `p` is the state set
    // from the same filter function that builds the table rows.
    double displayRevenue = 0.0;
    int displaySuccess = 0;
    int displayFailed = 0;
    int displayPending = 0;

    for (final t in filtered) {
      switch (t.status.toLowerCase().trim()) {
        case 'success':
          displayRevenue += t.amount;
          displaySuccess++;
        case 'failed':
          displayFailed++;
        case 'pending':
          displayPending++;
      }
    }

    return RefreshIndicator(
      color: AppColors.evaGreen,
      onRefresh: _loadTransactions,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 90),
        children: [
          // 1. Metric cards (a sideways-scrolling row of 150px cards)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            child: Row(
              children: [
                _metricCard(title: 'INR ${displayRevenue.toStringAsFixed(2)}', subtitle: 'Total revenue'),
                const SizedBox(width: 10),
                _metricCard(title: '$displaySuccess', subtitle: 'Order success'),
                const SizedBox(width: 10),
                _metricCard(title: '$displayFailed', subtitle: 'Order failed'),
                const SizedBox(width: 10),
                _metricCard(title: '$displayPending', subtitle: 'Order pending'),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // 2. Search & filters card
          Container(
            padding: const EdgeInsets.all(12),
            decoration: _payCard(),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ProtoSearchBox(
                  hint: 'Search Order ID, Trans ID, Phone...',
                  onChanged: (v) => setState(() => _searchQuery = v),
                  trailing: _searchQuery.isNotEmpty
                      ? GestureDetector(
                          onTap: () => setState(() => _searchQuery = ''),
                          child: const Icon(Icons.close_rounded, size: 16, color: AppColors.ink3),
                        )
                      : null,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _dropdownPill(
                      label: _paymentTypeFilter,
                      isSelected: _paymentTypeFilter != 'All Payment' && _paymentTypeFilter != 'All',
                      onTap: (details) => _pickPaymentTypeFilter(details),
                    ),
                    _dropdownPill(
                      label: _statusFilter,
                      isSelected: _statusFilter != 'All Status' && _statusFilter != 'All',
                      onTap: (details) => _pickStatusFilter(details),
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        GestureDetector(
                          onTap: () async {
                            final range = await showAppDateRangePicker(
                              context,
                              initialRange: _dateRange,
                              firstDate: DateTime(2023),
                              lastDate: DateTime.now().add(const Duration(days: 365)),
                            );
                            if (range != null) {
                              setState(() => _dateRange = range);
                              _loadTransactions();
                            }
                          },
                          child: _chipBox(
                            on: _dateRange != null,
                            children: [
                              Icon(Icons.calendar_today_outlined, size: 14, color: _dateRange != null ? Colors.white : AppColors.ink2),
                              const SizedBox(width: 6),
                              Text(
                                _dateRange == null
                                    ? 'Start Date   End Date'
                                    : '${_dateRange!.start.day.toString().padLeft(2, '0')}/${_dateRange!.start.month.toString().padLeft(2, '0')}/${_dateRange!.start.year} - ${_dateRange!.end.day.toString().padLeft(2, '0')}/${_dateRange!.end.month.toString().padLeft(2, '0')}/${_dateRange!.end.year}',
                                style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: _dateRange != null ? Colors.white : AppColors.ink2),
                              ),
                            ],
                          ),
                        ),
                        if (_dateRange != null)
                          SizedBox(
                            width: 36,
                            height: 36,
                            child: IconButton(
                              padding: EdgeInsets.zero,
                              tooltip: 'Clear dates',
                              onPressed: () {
                                setState(() => _dateRange = null);
                                _loadTransactions();
                              },
                              icon: const Icon(Icons.close_rounded, size: 16, color: AppColors.ink3),
                            ),
                          ),
                      ],
                    ),
                    ProtoButton.outline('Export', icon: Icons.download_rounded, small: true, onTap: _exportTransactionsCsv),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // 3. Column heads
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Row(
              children: [
                SizedBox(width: 46, child: Text('S.No', style: _headStyle)),
                Expanded(child: Text('Recipient / Order ID', style: _headStyle)),
                Text('Amount', style: _headStyle),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // 4. Transactions
          if (filtered.isEmpty)
            const ProtoEmptyState(
              icon: Icons.receipt_long_outlined,
              title: 'No payment transactions found',
              subtitle: 'Try updating your search query or filters.',
            )
          else
            ...filtered.asMap().entries.map((entry) {
              final idx = entry.key;
              final t = entry.value;
              return Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: _transactionCard(idx + 1, t),
              );
            }),
        ],
      ),
    );
  }

  TextStyle get _headStyle => AppText.sans(size: 11, weight: FontWeight.w800, color: AppColors.ink3);

  Widget _metricCard({
    required String title,
    required String subtitle,
  }) {
    return Container(
      width: 150,
      padding: const EdgeInsets.all(14),
      decoration: _payCard(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: ProtoText.num(19)),
          Text(subtitle, style: ProtoText.t3()),
        ],
      ),
    );
  }

  /// `.chip` look (34px pill), green when [on].
  Widget _chipBox({required List<Widget> children, bool on = false}) {
    return Container(
      height: 34,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: on ? null : Colors.white,
        gradient: on ? AppColors.buttonGradient : null,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: on ? Colors.transparent : AppColors.line),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: children),
    );
  }

  Widget _dropdownPill({
    required String label,
    required Function(TapDownDetails details) onTap,
    bool isSelected = false,
  }) {
    final fg = isSelected ? Colors.white : AppColors.ink2;
    return GestureDetector(
      onTapDown: onTap,
      child: _chipBox(
        on: isSelected,
        children: [
          Text(label, style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: fg)),
          const SizedBox(width: 6),
          Icon(Icons.keyboard_arrow_down_rounded, size: 14, color: fg),
        ],
      ),
    );
  }

  Widget _transactionCard(int index, PaymentTransactionDto t) {
    final isSuccess = t.status.toLowerCase() == 'success' || t.status.toLowerCase() == 'paid';
    final isFailed = t.status.toLowerCase() == 'failed';
    final pal = isSuccess ? ProtoPal.green : (isFailed ? ProtoPal.red : ProtoPal.amber);

    final dateStr = t.createdAt != null ? _formatDate(t.createdAt!) : '';

    return Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: const BorderSide(color: Color(0xFFE9EFE6))),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _showTransactionDetails(t),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  _SNo('$index'),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('+${t.recipientId}', style: AppText.sans(size: 14.5, weight: FontWeight.w800, color: AppColors.ink)),
                        Text(t.orderId, style: AppText.mono(size: 10.5, color: AppColors.ink3)),
                      ],
                    ),
                  ),
                  Text(
                    '₹${t.amount.toStringAsFixed(t.amount.truncateToDouble() == t.amount ? 0 : 2)}',
                    style: ProtoText.num(15),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  ProtoPill(t.paymentType, pal: ProtoPal.blue),
                  const SizedBox(width: 6),
                  Icon(_getMethodIcon(t.method), size: 14, color: AppColors.ink3),
                  const SizedBox(width: 4),
                  Expanded(child: Text(t.method.toUpperCase(), overflow: TextOverflow.ellipsis, style: ProtoText.t3())),
                  ProtoPill(isSuccess ? 'Success' : (isFailed ? 'Failed' : 'Pending'), pal: pal),
                ],
              ),
              if (dateStr.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(dateStr, style: ProtoText.t3()),
              ],
            ],
          ),
        ),
      ),
    );
  }

  IconData _getMethodIcon(String method) {
    switch (method.toLowerCase()) {
      case 'upi':
        return Icons.qr_code_2_rounded;
      case 'card':
        return Icons.credit_card_rounded;
      case 'wallet':
        return Icons.account_balance_wallet_rounded;
      case 'netbanking':
        return Icons.account_balance_rounded;
      default:
        return Icons.payments_rounded;
    }
  }

  void _pickPaymentTypeFilter(TapDownDetails details) async {
    final opts = ['All Payment', 'WHATSAPP PAY', 'NOTIFY PAYMENT', 'CATALOG', 'AICATALOG', 'OTHERS'];
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final position = RelativeRect.fromRect(
      details.globalPosition & const Size(40, 40),
      Offset.zero & overlay.size,
    );

    final selected = await showMenu<String>(
      context: context,
      position: position,
      color: Colors.white,
      elevation: 8,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      items: opts.map((opt) {
        final active = _paymentTypeFilter == opt;
        final displayLabel = opt == 'All Payment' ? 'All' : opt;
        return PopupMenuItem<String>(
          value: opt,
          height: 40,
          padding: EdgeInsets.zero,
          child: Container(
            width: 170,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            color: active ? const Color(0xFFE5E7EB) : Colors.transparent,
            child: Text(
              displayLabel,
              style: AppText.poppins(
                size: 12.5,
                weight: FontWeight.w800,
                color: AppColors.ink,
              ),
            ),
          ),
        );
      }).toList(),
    );

    // Filters apply to the loaded list (as on the web) — no refetch.
    if (selected != null && selected != _paymentTypeFilter) {
      setState(() => _paymentTypeFilter = selected);
    }
  }

  void _pickStatusFilter(TapDownDetails details) async {
    final opts = ['All Status', 'PENDING', 'SUCCESS', 'FAILED'];
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final position = RelativeRect.fromRect(
      details.globalPosition & const Size(40, 40),
      Offset.zero & overlay.size,
    );

    final selected = await showMenu<String>(
      context: context,
      position: position,
      color: Colors.white,
      elevation: 8,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      items: opts.map((opt) {
        final active = _statusFilter == opt;
        final displayLabel = opt == 'All Status' ? 'All' : opt;
        return PopupMenuItem<String>(
          value: opt,
          height: 40,
          padding: EdgeInsets.zero,
          child: Container(
            width: 160,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            color: active ? const Color(0xFFE5E7EB) : Colors.transparent,
            child: Text(
              displayLabel,
              style: AppText.poppins(
                size: 12.5,
                weight: FontWeight.w800,
                color: AppColors.ink,
              ),
            ),
          ),
        );
      }).toList(),
    );

    if (selected != null && selected != _statusFilter) {
      setState(() => _statusFilter = selected);
    }
  }

  void _showTransactionDetails(PaymentTransactionDto t) {
    showAppSheet(
      context,
      _TransactionDetailSheet(transaction: t),
    );
  }



  // ===========================================================================
  // TAB 2: CONFIGURATIONS TAB
  // ===========================================================================

  Widget _buildConfigurationsTab() {
    if (_loadingConfigs) {
      // Sub-tab selector, section title, then configuration cards.
      return const SkeletonView(
        padding: EdgeInsets.fromLTRB(16, 16, 16, 0),
        children: [
          SkeletonBox(height: 46, radius: 12),
          SizedBox(height: 18),
          Align(alignment: Alignment.centerLeft, child: SkeletonBox(width: 150, height: 15)),
          SizedBox(height: 14),
          SkeletonCards(count: 3, lines: 0, chips: false, padding: EdgeInsets.zero),
        ],
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 90),
      children: [
        // Sub-tabs (`.seg` → text tabs with a short green bar)
        Row(
          children: [
            _subTabButton(label: 'Whatsapp Pay', active: _configSubTab == 0, onTap: () => setState(() => _configSubTab = 0)),
            const SizedBox(width: 18),
            _subTabButton(label: 'Payment Link', active: _configSubTab == 1, onTap: () => setState(() => _configSubTab = 1)),
          ],
        ),
        const SizedBox(height: 12),

        if (_configSubTab == 0) _buildWhatsappPaySection() else _buildPaymentLinkSection(),
      ],
    );
  }

  Widget _subTabButton({required String label, required bool active, required VoidCallback onTap}) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: AppText.display(size: 14, weight: FontWeight.w600, letterSpacing: -0.2, color: active ? AppColors.ink : AppColors.ink4),
            ),
            const SizedBox(height: 9),
            AnimatedContainer(
              duration: const Duration(milliseconds: 250),
              height: 3,
              width: active ? 28 : 0,
              decoration: BoxDecoration(color: AppColors.evaGreen, borderRadius: BorderRadius.circular(3)),
            ),
            const SizedBox(height: 3),
          ],
        ),
      ),
    );
  }

  Widget _sectionTitle(String t) =>
      Text(t, style: AppText.display(size: 17, weight: FontWeight.w700, letterSpacing: -0.4, color: AppColors.ink));

  Widget _buildWhatsappPaySection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionTitle('Whatsapp Pay Setup'),
        const SizedBox(height: 12),

        if (_whatsappConfigs.isEmpty)
          const ProtoEmptyState(icon: Icons.credit_card_rounded, title: 'No Whatsapp Pay configurations found')
        else
          ..._whatsappConfigs.asMap().entries.map((entry) {
            final idx = entry.key;
            final cfg = entry.value;
            return Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(14),
              decoration: _payCard(),
              child: Column(
                children: [
                  Row(
                    children: [
                      _SNo('${idx + 1}'),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              cfg.name,
                              style: AppText.sans(size: 15, weight: FontWeight.w800, color: AppColors.ink),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text('Provider: ${cfg.provider}', style: ProtoText.t3(), overflow: TextOverflow.ellipsis),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      ProtoPill(cfg.inUse ? 'Active' : 'Inactive', pal: cfg.inUse ? ProtoPal.green : ProtoPal.grey),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(child: Text('In Use', style: AppText.sans(size: 15, weight: FontWeight.w700, color: AppColors.ink))),
                      ProtoSwitch(
                        value: cfg.inUse,
                        onChanged: (val) async {
                          if (!val && cfg.inUse) {
                            final activeCount = _whatsappConfigs.where((c) => c.inUse).length;
                            if (activeCount <= 1) {
                              appToast(context, 'Atleast one configuration should be in use', isError: true);
                              setState(() {});
                              return;
                            }
                          }
                          setState(() {
                            for (var i = 0; i < _whatsappConfigs.length; i++) {
                              final c = _whatsappConfigs[i];
                              final active = (c.id == cfg.id) ? val : (val ? false : c.inUse);
                              _whatsappConfigs[i] = WhatsappPayConfigDto(
                                id: c.id,
                                name: c.name,
                                provider: c.provider,
                                status: active ? 'Active' : 'Inactive',
                                inUse: active,
                                keyId: c.keyId,
                                keySecret: c.keySecret,
                                createdAt: c.createdAt,
                              );
                            }
                          });
                          final repo = AppScope.of(context).payments;
                          await repo.toggleWhatsappPayInUse(cfg.id, val);
                          if (mounted) {
                            appToast(context, val ? 'Configuration marked as In Use' : 'Configuration toggled off', isSuccess: val);
                          }
                        },
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        width: 36,
                        height: 36,
                        child: IconButton(
                          icon: const Icon(Icons.delete_outline_rounded, size: 20, color: AppColors.danger),
                          padding: EdgeInsets.zero,
                          tooltip: 'Delete configuration',
                          onPressed: () => _confirmDeleteWhatsappConfig(cfg),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            );
          }),
      ],
    );
  }

  Widget _buildPaymentLinkSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionTitle('Payment Link Gateway'),
        const SizedBox(height: 12),

        if (_linkConfigs.isEmpty)
          const ProtoEmptyState(icon: Icons.inbox_outlined, title: 'No Payment Link configurations')
        else
          ..._linkConfigs.asMap().entries.map((entry) {
            final idx = entry.key;
            final cfg = entry.value;
            return Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(14),
              decoration: _payCard(),
              child: Row(
                children: [
                  _SNo('${idx + 1}'),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(cfg.provider, style: AppText.sans(size: 15, weight: FontWeight.w800, color: AppColors.ink)),
                        const SizedBox(height: 2),
                        Text('Key ID: ${cfg.keyId.isEmpty ? "N/A" : cfg.keyId}', style: AppText.mono(size: 10.5, color: AppColors.ink3)),
                        const SizedBox(height: 2),
                        Text('Key Secret: ••••••••', style: ProtoText.t3()),
                      ],
                    ),
                  ),
                  SizedBox(
                    width: 36,
                    height: 36,
                    child: IconButton(
                      icon: const Icon(Icons.delete_outline_rounded, size: 20, color: AppColors.danger),
                      padding: EdgeInsets.zero,
                      tooltip: 'Delete gateway',
                      onPressed: () => _confirmDeleteLinkConfig(cfg),
                    ),
                  ),
                ],
              ),
            );
          }),
      ],
    );
  }

  void _showAddWhatsappConfigSheet() {
    showAppSheet(context, _AddWhatsappConfigSheet(onSaved: _loadConfigs));
  }

  void _showAddPaymentLinkSheet() {
    showAppSheet(context, _AddPaymentLinkSheet(onSaved: _loadConfigs));
  }

  void _confirmDeleteWhatsappConfig(WhatsappPayConfigDto cfg) {
    if (_whatsappConfigs.length <= 1) {
      appToast(context, 'Cannot delete this config (minimum 1 is required!)', isError: true);
      return;
    }
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete Configuration?', style: AppText.display(size: 19, weight: FontWeight.w700, letterSpacing: -0.4)),
        content: Text('Are you sure you want to delete "${cfg.name}"?', style: AppText.poppins(size: 13)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(
            onPressed: () async {
              Navigator.pop(ctx);
              final repo = AppScope.of(context).payments;
              await repo.deleteWhatsappPayConfig(cfg.id);
              appToast(context, 'Configuration deleted');
              _loadConfigs();
            },
            child: const Text('Delete', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
  }

  void _confirmDeleteLinkConfig(PaymentLinkConfigDto cfg) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete Payment Link?', style: AppText.display(size: 19, weight: FontWeight.w700, letterSpacing: -0.4)),
        content: Text('Are you sure you want to delete gateway "${cfg.provider}"?', style: AppText.poppins(size: 13)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(
            onPressed: () async {
              Navigator.pop(ctx);
              final repo = AppScope.of(context).payments;
              await repo.deletePaymentLinkConfig(cfg.id);
              appToast(context, 'Payment link key deleted');
              _loadConfigs();
            },
            child: const Text('Delete', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
  }

  // ===========================================================================
  // TAB 3: PAYMENT NOTIFICATION TAB
  // ===========================================================================

  Widget _buildNotificationTab() {
    return const _PaymentNotificationSection();
  }

}

// -----------------------------------------------------------------------------
// HELPER SHEETS & MODALS
// -----------------------------------------------------------------------------

class _FilterPickerSheet extends StatelessWidget {
  final String title;
  final List<String> options;
  final String selected;
  final ValueChanged<String> onSelected;

  const _FilterPickerSheet({
    required this.title,
    required this.options,
    required this.selected,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: AppText.poppins(size: 16, weight: FontWeight.w800, color: AppColors.ink)),
        const SizedBox(height: 14),
        ...options.map((opt) {
          final active = selected == opt;
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: GestureDetector(
              onTap: () {
                onSelected(opt);
                Navigator.pop(context);
              },
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                decoration: BoxDecoration(
                  color: active ? AppColors.evaGreen50 : Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: active ? AppColors.evaGreen : AppColors.line, width: active ? 1.5 : 1),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      opt,
                      style: AppText.poppins(size: 13.5, weight: active ? FontWeight.w700 : FontWeight.w600, color: active ? AppColors.evaGreenDeep : AppColors.ink),
                    ),
                    if (active) const Icon(Icons.check_rounded, size: 18, color: AppColors.evaGreenDeep),
                  ],
                ),
              ),
            ),
          );
        }),
      ],
    );
  }
}

class _TransactionDetailSheet extends StatelessWidget {
  final PaymentTransactionDto transaction;
  const _TransactionDetailSheet({required this.transaction});

  @override
  Widget build(BuildContext context) {
    final t = transaction;
    final isSuccess = t.status.toLowerCase() == 'success' || t.status.toLowerCase() == 'paid';
    final isFailed = t.status.toLowerCase() == 'failed';
    final pal = isSuccess ? ProtoPal.green : (isFailed ? ProtoPal.red : ProtoPal.amber);
    final rows = <Widget>[
      _detailRow('Transaction ID', t.transactionId, copyable: true, context: context),
      _detailRow('Order ID', t.orderId, copyable: true, context: context),
      _detailRow('Payment Type', t.paymentType),
      _detailRow('Recipient', '+${t.recipientId}', copyable: true, context: context),
      _detailRow('Amount', '₹${t.amount.toStringAsFixed(2)}'),
      _detailRow('Payment Method', t.method.toUpperCase(), last: t.createdAt == null),
      if (t.createdAt != null) _detailRow('Date & Time', t.createdAt.toString(), last: true),
    ];

    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text('Transaction Details',
                    style: AppText.display(size: 20, weight: FontWeight.w700, letterSpacing: -0.4, color: AppColors.ink)),
              ),
              ProtoIconButton(Icons.close_rounded, onTap: () => Navigator.of(context).maybePop()),
            ],
          ),
          const SizedBox(height: 4),
          ProtoPill(isSuccess ? 'Success' : (isFailed ? 'Failed' : 'Pending'), pal: pal),
          const SizedBox(height: 12),
          ...rows,
          const SizedBox(height: 12),
          ProtoButton(
            'Resend Payment Notification',
            icon: Icons.send_rounded,
            block: true,
            onTap: () async {
              final scope = AppScope.of(context);
              await scope.payments.notifyPayment({
                'recipient': t.recipientId,
                'orderId': t.orderId,
                'amount': t.amount,
                'status': t.status,
              });
              if (context.mounted) {
                Navigator.pop(context);
                appToast(context, 'Payment notification resent to +${t.recipientId}');
              }
            },
          ),
        ],
      ),
    );
  }

  /// `kv()`: muted label, bold value on the right, hairline under.
  Widget _detailRow(String label, String value, {bool copyable = false, BuildContext? context, bool last = false}) {
    return Container(
      padding: EdgeInsets.symmetric(vertical: copyable ? 4 : 10),
      decoration: BoxDecoration(border: last ? null : const Border(bottom: BorderSide(color: AppColors.line2))),
      child: Row(
        children: [
          Text(label, style: AppText.sans(size: 13, weight: FontWeight.w500, color: AppColors.ink3)),
          const SizedBox(width: 12),
          Expanded(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Flexible(
                  child: Text(
                    value,
                    textAlign: TextAlign.right,
                    overflow: TextOverflow.ellipsis,
                    style: copyable
                        ? AppText.mono(size: 11, weight: FontWeight.w700, color: AppColors.ink)
                        : AppText.sans(size: 13, weight: FontWeight.w800, color: AppColors.ink),
                  ),
                ),
                if (copyable && context != null) ...[
                  const SizedBox(width: 6),
                  SizedBox(
                    width: 36,
                    height: 36,
                    child: IconButton(
                      padding: EdgeInsets.zero,
                      tooltip: 'Copy $label',
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: value));
                        appToast(context, 'Copied $label');
                      },
                      icon: const Icon(Icons.copy_rounded, size: 14, color: AppColors.ink3),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _AddWhatsappConfigSheet extends StatefulWidget {
  final VoidCallback onSaved;
  const _AddWhatsappConfigSheet({required this.onSaved});

  @override
  State<_AddWhatsappConfigSheet> createState() => _AddWhatsappConfigSheetState();
}

class _AddWhatsappConfigSheetState extends State<_AddWhatsappConfigSheet> {
  final _nameCtrl = TextEditingController(text: 'askeva_payments');
  String _selectedProvider = 'Razorpay';
  bool _isConfigured = false;
  final _keyIdCtrl = TextEditingController();
  final _keySecretCtrl = TextEditingController();
  bool _inUse = true;

  @override
  Widget build(BuildContext context) {
    final canSave = _isConfigured && _nameCtrl.text.trim().isNotEmpty;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Center(
          child: Container(
            width: 36,
            height: 4,
            margin: const EdgeInsets.only(bottom: 12),
            decoration: BoxDecoration(
              color: AppColors.line,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
        Text('Payment Gateways', style: AppText.display(size: 20, weight: FontWeight.w700, letterSpacing: -0.4, color: AppColors.ink)),
        const SizedBox(height: 3),
        Text('You can set up multiple payment configurations', style: AppText.poppins(size: 12, weight: FontWeight.w500, color: AppColors.ink4)),
        const SizedBox(height: 18),

        // Dual Gateway Cards: Razorpay & Payu
        Row(
          children: [
            Expanded(
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: _selectedProvider == 'Razorpay' && _isConfigured ? AppColors.evaGreen : AppColors.line.withValues(alpha: 0.8),
                    width: _selectedProvider == 'Razorpay' && _isConfigured ? 2 : 1,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.04),
                      blurRadius: 10,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Column(
                  children: [
                    Text('Razorpay', style: AppText.poppins(size: 14, weight: FontWeight.w800, color: AppColors.ink)),
                    const SizedBox(height: 10),
                    Container(
                      width: 38,
                      height: 38,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: const Color(0xFF0C2340),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Icon(Icons.bolt_rounded, color: Color(0xFF0284C7), size: 24),
                    ),
                    const SizedBox(height: 12),
                    ElevatedButton(
                      onPressed: () {
                        setState(() {
                          _selectedProvider = 'Razorpay';
                          _isConfigured = true;
                        });
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _selectedProvider == 'Razorpay' && _isConfigured ? AppColors.evaGreenDeep : AppColors.evaGreen,
                        elevation: 0,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                      ),
                      child: Text(
                        _selectedProvider == 'Razorpay' && _isConfigured ? 'Configured' : 'Configure',
                        style: AppText.poppins(size: 11.5, weight: FontWeight.w700, color: Colors.white),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: _selectedProvider == 'Payu' && _isConfigured ? AppColors.evaGreen : AppColors.line.withValues(alpha: 0.8),
                    width: _selectedProvider == 'Payu' && _isConfigured ? 2 : 1,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.04),
                      blurRadius: 10,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Column(
                  children: [
                    Text('Payu', style: AppText.poppins(size: 14, weight: FontWeight.w800, color: AppColors.ink)),
                    const SizedBox(height: 10),
                    Container(
                      width: 38,
                      height: 38,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: const Color(0xFF0F3D3E),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text('U', style: AppText.poppins(size: 22, weight: FontWeight.w900, color: Colors.white)),
                    ),
                    const SizedBox(height: 12),
                    ElevatedButton(
                      onPressed: () {
                        setState(() {
                          _selectedProvider = 'Payu';
                          _isConfigured = true;
                        });
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _selectedProvider == 'Payu' && _isConfigured ? AppColors.evaGreenDeep : AppColors.evaGreen,
                        elevation: 0,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                      ),
                      child: Text(
                        _selectedProvider == 'Payu' && _isConfigured ? 'Configured' : 'Configure',
                        style: AppText.poppins(size: 11.5, weight: FontWeight.w700, color: Colors.white),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),

        // Revealed fields on Configure click
        if (_isConfigured) ...[
          _inputField('Payment Configuration name', _nameCtrl, hint: 'payment configuration name'),
          const SizedBox(height: 12),
          _inputField('Key ID (Optional)', _keyIdCtrl, hint: 'rzp_live_...'),
          const SizedBox(height: 12),
          _inputField('Key Secret (Optional)', _keySecretCtrl, hint: '••••••••', obscure: true),
          const SizedBox(height: 10),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            activeColor: AppColors.evaGreen,
            title: Text('Set as Active In Use', style: AppText.poppins(size: 13, weight: FontWeight.w700)),
            value: _inUse,
            onChanged: (v) => setState(() => _inUse = v),
          ),
          const SizedBox(height: 16),
        ],

        // Footer Action Buttons
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            OutlinedButton(
              onPressed: () => Navigator.pop(context),
              style: OutlinedButton.styleFrom(
                side: BorderSide.none,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              ),
              child: Text('Cancel', style: AppText.poppins(size: 13, weight: FontWeight.w600, color: AppColors.ink3)),
            ),
            const SizedBox(width: 8),
            ElevatedButton(
              onPressed: canSave
                  ? () async {
                      final repo = AppScope.of(context).payments;
                      await repo.createWhatsappPayConfig(
                        name: _nameCtrl.text.trim(),
                        provider: _selectedProvider,
                        keyId: _keyIdCtrl.text.trim(),
                        keySecret: _keySecretCtrl.text.trim(),
                        inUse: _inUse,
                      );
                      if (context.mounted) {
                        Navigator.pop(context);
                        widget.onSaved();
                        appToast(context, 'Configuration created successfully!');
                      }
                    }
                  : null,
              style: ElevatedButton.styleFrom(
                backgroundColor: canSave ? AppColors.evaGreen : const Color(0xFFE5E7EB),
                disabledBackgroundColor: const Color(0xFFE5E7EB),
                elevation: 0,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
              ),
              child: Text(
                'Create',
                style: AppText.poppins(
                  size: 13,
                  weight: FontWeight.w700,
                  color: canSave ? Colors.white : const Color(0xFF9CA3AF),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _inputField(String label, TextEditingController controller, {String hint = '', bool obscure = false}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: AppText.poppins(size: 12.5, weight: FontWeight.w700, color: AppColors.ink)),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          obscureText: obscure,
          style: AppText.poppins(size: 13, weight: FontWeight.w600),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: AppText.poppins(size: 12.5, color: AppColors.ink4),
            filled: true,
            fillColor: AppColors.surface,
            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: AppColors.line)),
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: AppColors.line)),
            focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: AppColors.evaGreen)),
          ),
        ),
      ],
    );
  }
}

class _AddPaymentLinkSheet extends StatefulWidget {
  final VoidCallback onSaved;
  const _AddPaymentLinkSheet({required this.onSaved});

  @override
  State<_AddPaymentLinkSheet> createState() => _AddPaymentLinkSheetState();
}

class _AddPaymentLinkSheetState extends State<_AddPaymentLinkSheet> {
  final String _provider = 'Razorpay';
  bool _isConfigured = false;
  final _keyIdCtrl = TextEditingController();
  final _keySecretCtrl = TextEditingController();

  @override
  Widget build(BuildContext context) {
    final canCreate = _isConfigured && _keyIdCtrl.text.trim().isNotEmpty && _keySecretCtrl.text.trim().isNotEmpty;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Center(
          child: Container(
            width: 36,
            height: 4,
            margin: const EdgeInsets.only(bottom: 12),
            decoration: BoxDecoration(
              color: AppColors.line,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
        Text('Payment Links', style: AppText.display(size: 20, weight: FontWeight.w700, letterSpacing: -0.4, color: AppColors.ink)),
        const SizedBox(height: 3),
        Text('You can set up multiple payment configurations', style: AppText.poppins(size: 12, weight: FontWeight.w500, color: AppColors.ink4)),
        const SizedBox(height: 18),

        // Provider Card Widget
        Center(
          child: Container(
            width: 170,
            padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.line.withValues(alpha: 0.8)),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.04),
                  blurRadius: 10,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(_provider, style: AppText.poppins(size: 14.5, weight: FontWeight.w800, color: AppColors.ink)),
                const SizedBox(height: 12),
                // Stylized Razorpay icon chip
                Container(
                  width: 38,
                  height: 38,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: const Color(0xFF0C2340),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(Icons.bolt_rounded, color: Color(0xFF0284C7), size: 24),
                ),
                const SizedBox(height: 14),
                ElevatedButton(
                  onPressed: () {
                    setState(() => _isConfigured = true);
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.evaGreen,
                    elevation: 0,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                    minimumSize: const Size(100, 34),
                  ),
                  child: Text('Configure', style: AppText.poppins(size: 12, weight: FontWeight.w700, color: Colors.white)),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 20),

        // Form Input Fields (Revealed when Configure is clicked)
        if (_isConfigured) ...[
          _inputField('Razorpay Key Id', _keyIdCtrl, hint: 'Key Id'),
          const SizedBox(height: 12),
          _inputField('Razorpay Key Secret', _keySecretCtrl, hint: 'Key Secret', obscure: true),
          const SizedBox(height: 20),
        ],

        // Footer Action Buttons: Cancel & Create
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            OutlinedButton(
              onPressed: () => Navigator.pop(context),
              style: OutlinedButton.styleFrom(
                side: BorderSide.none,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              ),
              child: Text('Cancel', style: AppText.poppins(size: 13, weight: FontWeight.w600, color: AppColors.ink3)),
            ),
            const SizedBox(width: 8),
            ElevatedButton(
              onPressed: canCreate
                  ? () async {
                      final repo = AppScope.of(context).payments;
                      await repo.createPaymentLinkConfig(
                        provider: _provider,
                        keyId: _keyIdCtrl.text.trim(),
                        keySecret: _keySecretCtrl.text.trim(),
                      );
                      if (context.mounted) {
                        Navigator.pop(context);
                        widget.onSaved();
                        appToast(context, 'Payment Link key added successfully!');
                      }
                    }
                  : null,
              style: ElevatedButton.styleFrom(
                backgroundColor: canCreate ? AppColors.evaGreen : const Color(0xFFE5E7EB),
                disabledBackgroundColor: const Color(0xFFE5E7EB),
                elevation: 0,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
              ),
              child: Text(
                'Create',
                style: AppText.poppins(
                  size: 13,
                  weight: FontWeight.w700,
                  color: canCreate ? Colors.white : const Color(0xFF9CA3AF),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _inputField(String label, TextEditingController controller, {String hint = '', bool obscure = false}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: AppText.poppins(size: 12.5, weight: FontWeight.w700, color: AppColors.ink)),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          obscureText: obscure,
          onChanged: (_) => setState(() {}),
          style: AppText.poppins(size: 13, weight: FontWeight.w600),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: AppText.poppins(size: 12.5, color: AppColors.ink4),
            filled: true,
            fillColor: Colors.white,
            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: AppColors.line)),
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: AppColors.line)),
            focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: AppColors.evaGreen)),
          ),
        ),
      ],
    );
  }
}


// -----------------------------------------------------------------------------
// PAYMENT NOTIFICATION SECTION (Matching my.askeva.io/payments Payment Notification Tab)
// -----------------------------------------------------------------------------

class _ProductItem {
  final TextEditingController nameCtrl = TextEditingController();
  final TextEditingController priceCtrl = TextEditingController();
  final TextEditingController qtyCtrl = TextEditingController(text: '1');

  double get price => double.tryParse(priceCtrl.text) ?? 0.0;
  int get qty => int.tryParse(qtyCtrl.text) ?? 1;
  double get total => price * qty;

  void dispose() {
    nameCtrl.dispose();
    priceCtrl.dispose();
    qtyCtrl.dispose();
  }
}

class _PaymentNotificationSection extends StatefulWidget {
  const _PaymentNotificationSection();

  @override
  State<_PaymentNotificationSection> createState() => _PaymentNotificationSectionState();
}

class _PaymentNotificationSectionState extends State<_PaymentNotificationSection> {
  bool _collapsed = false;

  final _mobileCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  final _discountCtrl = TextEditingController();
  final _shippingCtrl = TextEditingController();
  final _taxCtrl = TextEditingController();

  final List<_ProductItem> _products = [];
  List<PaymentTransactionDto> _notifyHistory = [];
  bool _loadingHistory = true;
  int _currentPage = 1;
  static const int _itemsPerPage = 10;
  bool _isAscending = false;
  int _sortColumnIndex = 7;

  @override
  void initState() {
    super.initState();
    _products.add(_ProductItem());
    _loadNotifyHistory();
  }

  @override
  void dispose() {
    _mobileCtrl.dispose();
    _descCtrl.dispose();
    _discountCtrl.dispose();
    _shippingCtrl.dispose();
    _taxCtrl.dispose();
    for (final p in _products) {
      p.dispose();
    }
    super.dispose();
  }

  Future<void> _loadNotifyHistory() async {
    try {
      final repo = AppScope.of(context).payments;
      var txs = await repo.fetchWhatsappPayTransactions();
      if (txs.isEmpty) {
        txs = [];
      }
      if (mounted) {
        setState(() {
          _notifyHistory = txs;
          _applySort();
          _loadingHistory = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _notifyHistory = [];
          _applySort();
          _loadingHistory = false;
        });
      }
    }
  }

  void _applySort() {
    _notifyHistory.sort((a, b) {
      if (_sortColumnIndex == 7 || _sortColumnIndex == 0) {
        final dA = a.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
        final dB = b.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
        return _isAscending ? dA.compareTo(dB) : dB.compareTo(dA);
      } else if (_sortColumnIndex == 5) {
        return _isAscending ? a.amount.compareTo(b.amount) : b.amount.compareTo(a.amount);
      }
      return 0;
    });
  }

  double get _subtotal => _products.fold(0.0, (sum, p) => sum + p.total);
  double get _discount => double.tryParse(_discountCtrl.text) ?? 0.0;
  double get _shipping => double.tryParse(_shippingCtrl.text) ?? 0.0;
  double get _taxRate => double.tryParse(_taxCtrl.text) ?? 0.0;
  double get _taxAmount => (_subtotal - _discount > 0) ? (_subtotal - _discount) * (_taxRate / 100) : 0.0;
  double get _totalAmount => (_subtotal - _discount + _shipping + _taxAmount).clamp(0.0, double.infinity);

  void _addProductRow() {
    setState(() {
      _products.add(_ProductItem());
    });
  }

  void _removeProductRow(int index) {
    if (_products.length <= 1) return;
    setState(() {
      final item = _products.removeAt(index);
      item.dispose();
    });
  }

  Future<void> _submitNotifyPayment() async {
    final mob = _mobileCtrl.text.trim();
    if (mob.isEmpty) {
      appToast(context, 'Please enter country code & Mobile number');
      return;
    }

    final productList = _products
        .where((p) => p.nameCtrl.text.trim().isNotEmpty)
        .map((p) => {
          'name': p.nameCtrl.text.trim(),
          'price': p.price,
          'quantity': p.qty,
        })
        .toList();

    // If no named products, include at least one placeholder
    if (productList.isEmpty) {
      productList.add({'name': 'Payment', 'price': _totalAmount, 'quantity': 1});
    }

    final afterDiscount = _subtotal - _discount;
    final taxAmount = afterDiscount > 0 ? afterDiscount * (_taxRate / 100) : 0.0;

    // Payload matches backend controller expectations (same as web app & lead project)
    final payload = {
      'userNumber': mob,
      'products': productList,
      'shippingPrice': _shipping,
      'taxRate': _taxRate,
      'taxAmount': taxAmount,
      'totalAmount': _totalAmount,
      'discount': _discount,
      'description': _descCtrl.text.trim().isNotEmpty
          ? _descCtrl.text.trim()
          : 'Please complete your payment to proceed',
    };

    try {
      final repo = AppScope.of(context).payments;
      await repo.notifyPayment(payload);
    } catch (_) {}

    // Add new notification record locally
    final newTx = PaymentTransactionDto(
      id: 'np_${DateTime.now().millisecondsSinceEpoch}',
      transactionId: 'PENDING',
      orderId: 'NPMR${DateTime.now().millisecondsSinceEpoch.toString().substring(5)}',
      paymentType: 'NOTIFY PAYMENT',
      recipientId: mob,
      status: 'pending',
      amount: _totalAmount > 0 ? _totalAmount : 105.0,
      method: 'UPI',
      createdAt: DateTime.now(),
    );

    setState(() {
      _notifyHistory.insert(0, newTx);
      _mobileCtrl.clear();
      _descCtrl.clear();
      _discountCtrl.clear();
      _shippingCtrl.clear();
      _taxCtrl.clear();
      _products.clear();
      _products.add(_ProductItem());
    });

    if (mounted) {
      appToast(context, '⚡ Payment notification link sent to +$mob', isSuccess: true);
    }
  }

  String _formatDate(DateTime d) {
    final dd = d.day.toString().padLeft(2, '0');
    final mm = d.month.toString().padLeft(2, '0');
    final yy = d.year.toString().substring(2);
    final hh = (d.hour > 12 ? d.hour - 12 : (d.hour == 0 ? 12 : d.hour)).toString().padLeft(2, '0');
    final min = d.minute.toString().padLeft(2, '0');
    final ampm = d.hour >= 12 ? 'pm' : 'am';
    return '$dd/$mm/$yy, $hh:$min $ampm';
  }

  @override
  Widget build(BuildContext context) {
    TextStyle label() => AppText.sans(size: 12, weight: FontWeight.w800, color: AppColors.ink2);
    Widget field(String l, Widget input) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [Text(l, style: label()), const SizedBox(height: 6), input],
        );
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 90),
      children: [
        // 1. Payment Notification form card
        Container(
          padding: const EdgeInsets.all(16),
          decoration: _payCard(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text('Payment Notification',
                        style: AppText.display(size: 17, weight: FontWeight.w700, letterSpacing: -0.4, color: AppColors.ink)),
                  ),
                  GestureDetector(
                    onTap: () => setState(() => _collapsed = !_collapsed),
                    child: Text(_collapsed ? 'Expand' : 'Collapse',
                        style: AppText.sans(size: 12.5, weight: FontWeight.w800, color: AppColors.evaGreenDark)),
                  ),
                ],
              ),

              if (_collapsed) ...[
                const SizedBox(height: 12),
                Text(
                  "Click 'Expand' to show the Payment notification form.",
                  style: ProtoText.t3(),
                ),
              ] else ...[
                const SizedBox(height: 12),

                field(
                  'Mobile Number',
                  TextField(
                    controller: _mobileCtrl,
                    keyboardType: TextInputType.phone,
                    onChanged: (_) => setState(() {}),
                    style: _inputText,
                    decoration: _miniInputDeco('Enter country code & Mobile no'),
                  ),
                ),
                const SizedBox(height: 12),

                // Products: one page-coloured card each
                ..._products.asMap().entries.map((entry) {
                  final idx = entry.key;
                  final p = entry.value;
                  return Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(10),
                    decoration: _payCard(color: AppColors.surface2),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(child: Text('Product ${idx + 1}', style: AppText.sans(size: 11, weight: FontWeight.w800, color: AppColors.ink3))),
                            if (_products.length > 1)
                              SizedBox(
                                width: 28,
                                height: 28,
                                child: IconButton(
                                  padding: EdgeInsets.zero,
                                  tooltip: 'Remove product',
                                  onPressed: () => _removeProductRow(idx),
                                  icon: const Icon(Icons.close_rounded, size: 16, color: AppColors.danger),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: p.nameCtrl,
                          onChanged: (_) => setState(() {}),
                          style: _inputText,
                          decoration: _miniInputDeco('Product Name'),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: p.priceCtrl,
                                keyboardType: TextInputType.number,
                                onChanged: (_) => setState(() {}),
                                style: _inputText,
                                decoration: _miniInputDeco('Price'),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: TextField(
                                controller: p.qtyCtrl,
                                keyboardType: TextInputType.number,
                                onChanged: (_) => setState(() {}),
                                style: _inputText,
                                decoration: _miniInputDeco('1'),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text.rich(TextSpan(style: ProtoText.t3(), children: [
                          const TextSpan(text: 'Total '),
                          TextSpan(text: '₹${p.total.toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.w700)),
                        ])),
                      ],
                    ),
                  );
                }),

                Row(
                  children: [
                    ProtoButton.outline('Add Product', icon: Icons.add_rounded, small: true, onTap: _addProductRow),
                    const Spacer(),
                    Text.rich(TextSpan(style: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink), children: [
                      const TextSpan(text: 'Subtotal: '),
                      TextSpan(text: '₹${_subtotal.toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.w700)),
                    ])),
                  ],
                ),
                const SizedBox(height: 12),

                // Description
                Row(
                  children: [
                    Expanded(child: Text('Description', style: label())),
                    Text('${_descCtrl.text.length} / 72', style: ProtoText.t3().copyWith(fontWeight: FontWeight.w700)),
                  ],
                ),
                const SizedBox(height: 6),
                TextField(
                  controller: _descCtrl,
                  maxLength: 72,
                  minLines: 2,
                  maxLines: 3,
                  onChanged: (_) => setState(() {}),
                  style: _inputText,
                  decoration: _miniInputDeco('Enter description for all products(optional)').copyWith(counterText: ''),
                ),
                const SizedBox(height: 12),

                // Discount, Shipping, Tax
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: field(
                        'Discount (₹)',
                        TextField(
                          controller: _discountCtrl,
                          keyboardType: TextInputType.number,
                          onChanged: (_) => setState(() {}),
                          style: _inputText,
                          decoration: _miniInputDeco('Enter discount amount'),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: field(
                        'Shipping Price',
                        TextField(
                          controller: _shippingCtrl,
                          keyboardType: TextInputType.number,
                          onChanged: (_) => setState(() {}),
                          style: _inputText,
                          decoration: _miniInputDeco('Enter shipping price'),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: field(
                        'Tax Rate (%)',
                        TextField(
                          controller: _taxCtrl,
                          keyboardType: TextInputType.number,
                          onChanged: (_) => setState(() {}),
                          style: _inputText,
                          decoration: _miniInputDeco('Enter tax rate'),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                // Total Amount & Notify Payment
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Total Amount: ₹${_totalAmount.toStringAsFixed(2)}',
                        style: AppText.sans(size: 15, weight: FontWeight.w800, color: AppColors.ink),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 8),
                    ProtoButton('Notify Payment', icon: Icons.bolt_rounded, small: true, onTap: _submitNotifyPayment),
                  ],
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),

        // 2. Notification log history
        Row(
          children: [
            Expanded(
              child: Text('Notification Log History',
                  style: AppText.display(size: 17, weight: FontWeight.w700, letterSpacing: -0.4, color: AppColors.ink)),
            ),
            Text('${_notifyHistory.length} Total Records', style: ProtoText.t3()),
          ],
        ),
        const SizedBox(height: 12),

        if (_loadingHistory)
          const SkeletonTable(rows: 5, columns: 4, padding: EdgeInsets.zero)
        else if (_notifyHistory.isEmpty)
          const ProtoEmptyState(icon: Icons.receipt_long_outlined, title: 'No payment notifications sent yet')
        else ...[
          // Sideways-scrolling table (`.tbl` in a card)
          Container(
            decoration: _payCard(),
            clipBehavior: Clip.antiAlias,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                headingRowHeight: 42,
                dataRowMinHeight: 48,
                dataRowMaxHeight: 52,
                columnSpacing: 16,
                horizontalMargin: 12,
                dividerThickness: 1,
                sortColumnIndex: _sortColumnIndex,
                sortAscending: _isAscending,
                columns: [
                  DataColumn(
                    label: Text('S.No', style: _th),
                    onSort: (colIdx, ascending) {
                      setState(() {
                        _sortColumnIndex = colIdx;
                        _isAscending = ascending;
                        _applySort();
                      });
                    },
                  ),
                  DataColumn(label: Text('Transaction ID', style: _th)),
                  DataColumn(label: Text('Order ID', style: _th)),
                  DataColumn(label: Text('Recipient', style: _th)),
                  DataColumn(label: Text('Status', style: _th)),
                  DataColumn(
                    label: Text('Amount', style: _th),
                    onSort: (colIdx, ascending) {
                      setState(() {
                        _sortColumnIndex = colIdx;
                        _isAscending = ascending;
                        _applySort();
                      });
                    },
                  ),
                  DataColumn(label: Text('Method', style: _th)),
                  DataColumn(
                    label: Text('Timestamp', style: _th),
                    onSort: (colIdx, ascending) {
                      setState(() {
                        _sortColumnIndex = colIdx;
                        _isAscending = ascending;
                        _applySort();
                      });
                    },
                  ),
                ],
                rows: _notifyHistory
                    .skip((_currentPage - 1) * _itemsPerPage)
                    .take(_itemsPerPage)
                    .toList()
                    .asMap()
                    .entries
                    .map((entry) {
                  final pageIdx = (_currentPage - 1) * _itemsPerPage + entry.key + 1;
                  final t = entry.value;
                  final dateStr = t.createdAt != null ? _formatDate(t.createdAt!) : 'N/A';
                  final td = AppText.sans(size: 12, weight: FontWeight.w500, color: AppColors.ink);

                  return DataRow(
                    cells: [
                      DataCell(Text('$pageIdx', style: td)),
                      DataCell(Text(t.transactionId, style: AppText.mono(size: 11, color: AppColors.ink))),
                      DataCell(Text(t.orderId, style: AppText.mono(size: 11, color: AppColors.ink))),
                      DataCell(Text(t.recipientId, style: td)),
                      DataCell(_buildStatusBadge(t.status)),
                      DataCell(Text('₹${t.amount.toStringAsFixed(t.amount.truncateToDouble() == t.amount ? 0 : 2)}', style: td)),
                      DataCell(Text(t.method, style: td)),
                      DataCell(Text(dateStr, style: td)),
                    ],
                  );
                }).toList(),
              ),
            ),
          ),
          const SizedBox(height: 12),

          // Page numbers (`.pgnum`)
          Builder(
            builder: (ctx) {
              final totalPages = (_notifyHistory.length / _itemsPerPage).ceil().clamp(1, 99);
              return Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconButton(
                    icon: const Icon(Icons.chevron_left_rounded, size: 20),
                    onPressed: _currentPage > 1 ? () => setState(() => _currentPage--) : null,
                  ),
                  ...List.generate(totalPages, (i) {
                    final pageNum = i + 1;
                    final isSelected = pageNum == _currentPage;
                    return GestureDetector(
                      onTap: () => setState(() => _currentPage = pageNum),
                      child: Container(
                        margin: const EdgeInsets.symmetric(horizontal: 2),
                        constraints: const BoxConstraints(minWidth: 32),
                        height: 32,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: isSelected ? AppColors.ink : Colors.white,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: isSelected ? AppColors.ink : AppColors.line),
                        ),
                        child: Text(
                          '$pageNum',
                          style: AppText.sans(size: 12, weight: FontWeight.w800, color: isSelected ? Colors.white : AppColors.ink),
                        ),
                      ),
                    );
                  }),
                  IconButton(
                    icon: const Icon(Icons.chevron_right_rounded, size: 20),
                    onPressed: _currentPage < totalPages ? () => setState(() => _currentPage++) : null,
                  ),
                ],
              );
            },
          ),
        ],
      ],
    );
  }

  TextStyle get _th => AppText.sans(size: 11, weight: FontWeight.w800, color: AppColors.ink3);
  TextStyle get _inputText => AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink);

  /// `.input`: 48px white box, r14, 1.5px hairline, green when focused.
  InputDecoration _miniInputDeco(String hint) {
    return InputDecoration(
      hintText: hint,
      hintStyle: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink3),
      isDense: true,
      filled: true,
      fillColor: Colors.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: AppColors.line, width: 1.5)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: AppColors.line, width: 1.5)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: AppColors.evaGreen, width: 1.5)),
    );
  }

  Widget _buildStatusBadge(String statusStr) {
    final s = statusStr.toLowerCase();
    final isSuccess = s == 'success' || s == 'completed' || s == 'paid';
    final isFailed = s == 'failed' || s == 'rejected';
    final label = isSuccess ? 'Success' : (isFailed ? 'Failed' : 'Pending');
    return ProtoPill(label, pal: isSuccess ? ProtoPal.green : (isFailed ? ProtoPal.red : ProtoPal.amber));
  }
}



// ---------------------------------------------------------------------------
// New-UI pieces (prototype `.card`, `.sno`).
// ---------------------------------------------------------------------------

/// `.card`: white, r20, hairline, faint shadow.
BoxDecoration _payCard({Color color = Colors.white, Color border = const Color(0xFFE9EFE6)}) => BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: border),
      boxShadow: const [BoxShadow(color: Color(0x0A15231A), blurRadius: 2, offset: Offset(0, 1))],
    );

/// `.sno`: the grey serial pill.
class _SNo extends StatelessWidget {
  final String text;
  const _SNo(this.text);
  @override
  Widget build(BuildContext context) => Container(
        constraints: const BoxConstraints(minWidth: 26),
        height: 26,
        margin: const EdgeInsets.only(right: 8),
        padding: const EdgeInsets.symmetric(horizontal: 6),
        alignment: Alignment.center,
        decoration: BoxDecoration(color: AppColors.surface3, borderRadius: BorderRadius.circular(999)),
        child: Text(text, style: AppText.sans(size: 11, weight: FontWeight.w800, color: AppColors.ink)),
      );
}
