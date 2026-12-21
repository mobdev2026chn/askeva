import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import '../api/app_scope.dart';
import '../api/commerce_repository.dart';
import '../api/dto.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import '../widgets/common.dart';
import '../shell/app_nav.dart';
import '../widgets/dashboard_sheets.dart' show appToast, kInAppPayments, showAppSheet;
import '../widgets/date_range_sheet.dart';
import '../widgets/proto_ui.dart';
import '../widgets/leads_sheets.dart' show SelectTemplateBottomSheet;
import '../widgets/profile_sheets.dart' show showRenewPlanSheet;
import '../widgets/media_viewer.dart' show saveAndOpenCsv;
import '../widgets/skeleton.dart';

/// Saves an export (Catalog Orders, Payments) through the system's save
/// dialog, like the other exports. Cancelling the dialog cancels the export.
/// Only if the dialog can't open is the file written to the app's own folder
/// and opened, so it can still be shared. Never just the clipboard.
Future<void> saveExportFile({
  required BuildContext context,
  required String filename,
  String content = '',
  Uint8List? fileBytes, // binary files (e.g. a PDF invoice); otherwise [content] as UTF-8
  String savedLabel = 'Saved export to',
}) async {
  final ext = filename.contains('.') ? filename.split('.').last.toLowerCase() : 'csv';
  // A CSV saved through Android's save dialog often can't be opened (the
  // viewer gets no file name or type). Save it to Downloads and open it as a
  // spreadsheet instead, as the Contacts exports do.
  if (fileBytes == null && ext == 'csv') {
    await saveAndOpenCsv(context, content, filename, doneMessage: savedLabel == 'Saved export to' ? null : '$savedLabel: $filename');
    return;
  }
  final Uint8List bytes = fileBytes ?? Uint8List.fromList(utf8.encode(content));
  String? savePath;
  try {
    savePath = await FilePicker.platform.saveFile(
      dialogTitle: 'Select location to save export file',
      fileName: filename,
      type: FileType.custom,
      allowedExtensions: [ext],
      bytes: bytes,
    );
    if (savePath == null) return; // the user cancelled
    // Desktop returns a path without writing the bytes.
    try {
      final file = File(savePath);
      if (!file.existsSync() || file.lengthSync() == 0) await file.writeAsBytes(bytes);
    } catch (_) {}
  } catch (e) {
    debugPrint('Save dialog failed: $e');
    try {
      final dir = Platform.isAndroid
          ? (await getExternalStorageDirectory() ?? await getApplicationDocumentsDirectory())
          : await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/$filename');
      await file.writeAsBytes(bytes);
      savePath = file.path;
    } catch (e2) {
      debugPrint('Export save failed: $e2');
      if (context.mounted) appToast(context, 'Could not save $filename. Please try again.', isError: true);
      return;
    }
  }
  if (!context.mounted) return;
  final nameOnly = savePath.split(RegExp(r'[/\\]')).last;
  appToast(context, '$savedLabel: $nameOnly', isSuccess: true);
  try {
    await OpenFilex.open(savePath);
  } catch (_) {}
}

class CatalogOrdersScreen extends StatefulWidget {
  const CatalogOrdersScreen({super.key});

  @override
  State<CatalogOrdersScreen> createState() => _CatalogOrdersScreenState();
}

class _CatalogOrdersScreenState extends State<CatalogOrdersScreen> {
  String _statusFilter = 'All'; // 'All', 'PAID', 'PENDING', 'FAILED'
  String _orderStatusFilter = 'All'; // 'All' or one of the custom order statuses
  String _searchQuery = '';
  DateTimeRange? _selectedDateRange;

  int _currentPage = 1;
  int _pageSize = 10;

  bool _loading = true;
  List<CatalogOrderDto> _orders = [];
  List<CatalogOrderNotifyConfigDto> _notifyConfigs = [];
  List<OrderStatusDto> _orderStatuses = [];

  final TextEditingController _searchCtrl = TextEditingController();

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
    try {
      final scope = AppScope.of(context);
      final results = await Future.wait([
        scope.commerce.fetchCatalogOrders(),
        scope.commerce.fetchOrderNotifyConfigs(forceRefresh: true),
        scope.commerce.fetchOrderStatuses(),
      ]);
      if (mounted) {
        setState(() {
          _orders = results[0] as List<CatalogOrderDto>;
          _notifyConfigs = results[1] as List<CatalogOrderNotifyConfigDto>;
          _orderStatuses = results[2] as List<OrderStatusDto>;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// These overview cards mirror the web dashboard exactly: there is no
  /// backend revenue-aggregate endpoint for this page at all — web recomputes
  /// Total Revenue (and the status counts) purely from the currently
  /// filtered order list (`M`, after date range / payment status / order
  /// status / search are applied) every time the filter changes — e.g.
  /// selecting "FAILED" shows the sum of just the failed orders' totalPrice,
  /// not the account-wide total. `commerce.lastOrderStats` is only a
  /// one-time snapshot computed from the *unfiltered* list at fetch time, so
  /// it must never be preferred over `_filteredOrders` here or the cards
  /// freeze at the "All" totals regardless of which filter is selected.
  /// Web: `orders.reduce((s, o) => s + (o.totalPrice || 0), 0)` over the
  /// filtered list, shown as `be.toFixed(2) / 100` — the API's paise values,
  /// every payment status, no shipping.
  double get _totalRevenue {
    double paise = 0.0;
    for (final o in _filteredOrders) {
      paise += o.revenuePaise;
    }
    return double.parse(paise.toStringAsFixed(2)) / 100;
  }

  int get _paidCount {
    if (_statusFilter == 'PENDING' || _statusFilter == 'FAILED') return 0;
    if (_orders.isEmpty) return 0;
    return _filteredOrders.where((o) {
      final st = o.paymentStatus.toUpperCase();
      return st == 'PAID' || st == 'SUCCESS' || st == 'COMPLETED';
    }).length;
  }

  int get _pendingCount {
    if (_statusFilter == 'PAID' || _statusFilter == 'FAILED') return 0;
    if (_orders.isEmpty) return 0;
    return _filteredOrders.where((o) {
      final st = o.paymentStatus.toUpperCase();
      return st == 'PENDING' || st == 'UNPAID' || st == 'CREATED';
    }).length;
  }

  int get _failedCount {
    if (_statusFilter == 'PAID' || _statusFilter == 'PENDING') return 0;
    if (_orders.isEmpty) return 0;
    return _filteredOrders.where((o) {
      final st = o.paymentStatus.toUpperCase();
      return st == 'FAILED' || st == 'CANCELLED' || st == 'REJECTED' || st == 'EXPIRED';
    }).length;
  }

  DateTime? _parseOrderDate(String dateStr) {
    final str = dateStr.trim();
    if (str.isEmpty) return null;

    // 1. Corrupt "DD-MM-17XXXX" string recovery (if previously stored with year 17XXXX)
    final corruptMatch = RegExp(r'(\d{1,2})[\/\-](\d{1,2})[\/\-](17\d{3,5})').firstMatch(str);
    if (corruptMatch != null) {
      final day = corruptMatch.group(1)!;
      final month = corruptMatch.group(2)!;
      final prefix = corruptMatch.group(3)!;
      final sec = int.tryParse('$prefix${month.padLeft(2, '0')}${day.padLeft(2, '0')}');
      if (sec != null && sec > 1000000000 && sec < 2500000000) {
        return DateTime.fromMillisecondsSinceEpoch(sec * 1000).toLocal();
      }
      return DateTime(2026, int.tryParse(month) ?? 1, int.tryParse(day) ?? 1);
    }

    // 2. Pure digits (epoch timestamp in seconds or ms)
    if (RegExp(r'^\d{9,16}$').hasMatch(str)) {
      final numVal = int.tryParse(str);
      if (numVal != null) {
        final ms = numVal > 10000000000 ? numVal : numVal * 1000;
        return DateTime.fromMillisecondsSinceEpoch(ms).toLocal();
      }
    }

    // 3. ISO-8601 (verify sensible year)
    final direct = DateTime.tryParse(str);
    if (direct != null) {
      if (direct.year >= 2000 && direct.year <= 2100) return direct.toLocal();
      if (direct.year > 2100) {
        final sec = int.tryParse('${direct.year}${direct.month.toString().padLeft(2, '0')}${direct.day.toString().padLeft(2, '0')}');
        if (sec != null && sec > 1000000000 && sec < 2500000000) {
          return DateTime.fromMillisecondsSinceEpoch(sec * 1000).toLocal();
        }
      }
    }

    // 4. DD-MM-YYYY or YYYY-MM-DD
    final reg = RegExp(r'(\d{1,4})[-/](\d{1,2})[-/](\d{1,4})(?:\s+(\d{1,2}):(\d{2})(?::(\d{2}))?\s*(AM|PM)?)?', caseSensitive: false);
    final match = reg.firstMatch(str);
    if (match != null) {
      int p1 = int.parse(match.group(1)!);
      int p2 = int.parse(match.group(2)!);
      int p3 = int.parse(match.group(3)!);

      int year, month, day;
      if (p1 > 1000) {
        year = p1;
        month = p2;
        day = p3;
      } else {
        day = p1;
        month = p2;
        year = p3;
      }

      int hour = match.group(4) != null ? int.parse(match.group(4)!) : 0;
      int min = match.group(5) != null ? int.parse(match.group(5)!) : 0;
      int sec = match.group(6) != null ? int.parse(match.group(6)!) : 0;
      final amPm = match.group(7)?.toUpperCase();
      if (amPm == 'PM' && hour < 12) hour += 12;
      if (amPm == 'AM' && hour == 12) hour = 0;

      if (year < 2000 || year > 2100) year = 2026;
      return DateTime(year, month.clamp(1, 12), day.clamp(1, 31), hour, min, sec);
    }
    return null;
  }

  List<CatalogOrderDto> get _filteredOrders {
    final filtered = _orders.where((o) {
      // Status filter
      if (_statusFilter != 'All' && o.paymentStatus.toUpperCase() != _statusFilter.toUpperCase()) {
        return false;
      }
      if (_orderStatusFilter != 'All' && o.orderStatus.toUpperCase() != _orderStatusFilter.toUpperCase()) {
        return false;
      }
      // Date range filter
      if (_selectedDateRange != null) {
        final dt = _parseOrderDate(o.orderDate);
        if (dt == null) return false;
        final start = DateTime(_selectedDateRange!.start.year, _selectedDateRange!.start.month, _selectedDateRange!.start.day, 0, 0, 0);
        final end = DateTime(_selectedDateRange!.end.year, _selectedDateRange!.end.month, _selectedDateRange!.end.day, 23, 59, 59);
        if (dt.isBefore(start) || dt.isAfter(end)) return false;
      }
      // Search filter
      if (_searchQuery.isNotEmpty) {
        final q = _searchQuery.toLowerCase();
        final matchId = o.orderId.toLowerCase().contains(q);
        final matchCust = o.customerName.toLowerCase().contains(q);
        final matchNum = o.userNumber.contains(q);
        if (!matchId && !matchCust && !matchNum) return false;
      }
      return true;
    }).toList();

    // Sort descending by order date (Newest first, matching Web App UI)
    filtered.sort((a, b) {
      final dtA = _parseOrderDate(a.orderDate) ?? DateTime(2020);
      final dtB = _parseOrderDate(b.orderDate) ?? DateTime(2020);
      return dtB.compareTo(dtA);
    });

    // Re-assign S.No cleanly (1, 2, 3...) for the active view
    return filtered.asMap().entries.map((entry) {
      final idx = entry.key + 1;
      final o = entry.value;
      return CatalogOrderDto(
        sNo: idx,
        orderDate: o.orderDate,
        customerName: o.customerName,
        userNumber: o.userNumber,
        totalPrice: o.totalPrice,
        revenuePaise: o.revenuePaise,
        orderId: o.orderId,
        discount: o.discount,
        amountPaid: o.amountPaid,
        itemCount: o.itemCount,
        paymentStatus: o.paymentStatus,
        orderStatus: o.orderStatus,
        items: o.items,
        flowName: o.flowName,
        flowResponseKey: o.flowResponseKey,
        flowResponseVal: o.flowResponseVal,
        catalogId: o.catalogId,
        shippingPrice: o.shippingPrice,
        rawOrderItems: o.rawOrderItems,
        flowResponses: o.flowResponses,
      );
    }).toList();
  }

  List<CatalogOrderDto> get _paginatedOrders {
    final filtered = _filteredOrders;
    if (_pageSize <= 0) return filtered;
    final startIndex = (_currentPage - 1) * _pageSize;
    if (startIndex >= filtered.length) return [];
    final endIndex = (startIndex + _pageSize).clamp(0, filtered.length);
    return filtered.sublist(startIndex, endIndex);
  }

  int get _totalPages {
    if (_pageSize <= 0 || _filteredOrders.isEmpty) return 1;
    return (_filteredOrders.length / _pageSize).ceil();
  }

  Future<void> _selectDateRange() async {
    final picked = await showAppDateRangePicker(
      context,
      initialRange: _selectedDateRange,
      firstDate: DateTime(2025),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (picked != null) {
      setState(() {
        _selectedDateRange = picked;
        _currentPage = 1;
      });
    }
  }

  Future<void> _exportData() async {
    final result = await showAppSheet<Map<String, String>>(
      context,
      ExportOptionsBottomSheet(
        totalCount: _orders.length,
        filteredCount: _filteredOrders.length,
      ),
    );

    if (result == null || !mounted) return;

    final format = result['format'] ?? 'CSV';
    final orderList = _filteredOrders; // Always export current filtered view

    final now = DateTime.now();
    final dateStr = '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final filename = 'catalog_orders_$dateStr.${format.toLowerCase()}';

    String content = '';
    if (format == 'JSON') {
      final jsonList = orderList.map((o) => o.toJson()).toList();
      content = const JsonEncoder.withIndent('  ').convert(jsonList);
    } else {
      final buffer = StringBuffer();
      buffer.writeln('S.No,Order ID,Customer Name,Phone Number,Status,Item Count,Total Price,Timestamp');
      for (int i = 0; i < orderList.length; i++) {
        final o = orderList[i];
        buffer.writeln('${i + 1},"${o.orderId}","${o.customerName}","${o.userNumber}","${o.paymentStatus}",${o.itemCount},${o.totalPrice},"${o.timestamp}"');
      }
      content = buffer.toString();
    }

    await saveExportFile(context: context, filename: filename, content: content);
  }

  void _openOrderNotifyModal() async {
    try {
      final scope = AppScope.of(context);
      final latest = await scope.commerce.fetchOrderNotifyConfigs(forceRefresh: true);
      if (mounted && latest.isNotEmpty) {
        setState(() => _notifyConfigs = latest);
      }
    } catch (_) {}

    if (!mounted) return;
    final updatedConfigs = await showAppSheet<List<CatalogOrderNotifyConfigDto>>(
      context,
      OrderNotifyModalSheet(initialConfigs: _notifyConfigs),
    );

    if (mounted) {
      try {
        final scope = AppScope.of(context);
        final fresh = await scope.commerce.fetchOrderNotifyConfigs();
        setState(() {
          _notifyConfigs = updatedConfigs ?? fresh;
        });
      } catch (_) {
        if (updatedConfigs != null) {
          setState(() => _notifyConfigs = updatedConfigs);
        }
      }
    }
  }

  void _openOrderStatusConfigModal() async {
    try {
      final scope = AppScope.of(context);
      final latest = await scope.commerce.fetchOrderStatuses(forceRefresh: true);
      if (mounted && latest.isNotEmpty) {
        setState(() => _orderStatuses = latest);
      }
    } catch (_) {}

    if (!mounted) return;
    final updated = await showAppSheet<List<OrderStatusDto>>(
      context,
      OrderStatusConfigModalSheet(
        initialStatuses: _orderStatuses,
        orders: _orders,
      ),
    );

    if (mounted && updated != null) {
      setState(() {
        _orderStatuses = updated;
        if (_orderStatusFilter != 'All' && !updated.any((s) => s.name.toLowerCase() == _orderStatusFilter.toLowerCase())) {
          _orderStatusFilter = 'All';
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final nav = AppNav.maybeOf(context);
    final session = AppScope.of(context).session;
    final isBelowEcommerceUnlimited = session.isBelowEcommerceUnlimited;

    if (session.isStandardPlan) {
      return _plainPage(
        title: 'Catalog & Orders',
        onMenu: nav?.openDrawer,
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Container(
              padding: const EdgeInsets.all(20),
              decoration: _cardDeco(),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 56,
                    height: 56,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(colors: [Color(0xFFF1FBE7), Color(0xFFE2F5D0)]),
                      borderRadius: BorderRadius.circular(18),
                      boxShadow: const [BoxShadow(color: Color(0x2E56C221), blurRadius: 20, offset: Offset(0, 8))],
                    ),
                    child: const Icon(Icons.shopping_bag_outlined, size: 24, color: AppColors.evaGreen),
                  ),
                  const SizedBox(height: 12),
                  const ProtoPill('STANDARD PLAN RESTRICTION', pal: ProtoPal.amber),
                  const SizedBox(height: 10),
                  Text(
                    'Catalog Unavailable',
                    style: AppText.display(size: 17, weight: FontWeight.w600, color: AppColors.ink),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Product catalog and order management are not included in your current Standard Plan. Upgrade to Enterprise or Ecommerce plan to access product catalog features.',
                    style: AppText.sans(size: 12.5, weight: FontWeight.w500, color: AppColors.ink3),
                    textAlign: TextAlign.center,
                  ),
                  if (kInAppPayments) ...[
                    const SizedBox(height: 16),
                    ProtoButton(
                      'Upgrade Plan',
                      icon: Icons.workspace_premium_rounded,
                      block: true,
                      onTap: () => showRenewPlanSheet(context, planName: 'enterprises'),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
    }

    final bottomPad = MediaQuery.of(context).padding.bottom;
    return Scaffold(
      backgroundColor: AppColors.surface2,
      body: _plainPage(
        title: 'Orders',
        onMenu: nav?.openDrawer,
        child: RefreshIndicator(
          onRefresh: _loadData,
          color: AppColors.evaGreen,
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + bottomPad),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (isBelowEcommerceUnlimited && kInAppPayments) ...[
                  _buildPlanRenewBanner(),
                  const SizedBox(height: 12),
                ],

                // Stats cards (`stat()` in a 2-column grid)
                _buildStatsOverview(),
                const SizedBox(height: 12),

                // Filters card (payment status, Order Notify, order status, Status Config, search, dates, Export)
                _buildToolbar(),
                const SizedBox(height: 12),

                // Orders list
                _loading
                    ? const SkeletonCards(count: 4, lines: 2, padding: EdgeInsets.zero)
                    : _filteredOrders.isEmpty
                        ? const ProtoEmptyState(
                            icon: Icons.shopping_bag_outlined,
                            title: 'No catalog orders found',
                            subtitle: 'Try adjusting your search or filters',
                          )
                        : Column(
                            children: [
                              for (final order in _paginatedOrders) ...[
                                _buildOrderCard(order),
                                const SizedBox(height: 10),
                              ],
                              const SizedBox(height: 2),
                              _buildPaginationControl(),
                            ],
                          ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// The prototype's plain screen: the header bar alone (rounded bottom, no
  /// sheet), the page below it.
  Widget _plainPage({required String title, VoidCallback? onMenu, required Widget child}) {
    return Column(
      children: [
        GreenHeaderBar(
          title: title,
          leading: GlassIconButton(icon: Icons.menu_rounded, onTap: onMenu, tooltip: 'Menu'),
          overlap: false,
        ),
        Expanded(child: MediaQuery.removePadding(context: context, removeTop: true, child: child)),
      ],
    );
  }

  /// `.gcard`: the green renewal card with a white "Renew Now" button.
  Widget _buildPlanRenewBanner() {
    const shadow = GlassIconButton.onGreenShadow;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        gradient: AppColors.evaGradient,
        borderRadius: BorderRadius.circular(22),
        boxShadow: const [BoxShadow(color: Color(0x4056C221), blurRadius: 24, offset: Offset(0, 10))],
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Catalog Plan Renewal',
                  style: AppText.sans(size: 16, weight: FontWeight.w800, color: Colors.white).copyWith(shadows: shadow),
                ),
                const SizedBox(height: 2),
                Text(
                  'Upgrade to Ecommerce Unlimited for unlimited scale.',
                  style: AppText.sans(size: 11.5, weight: FontWeight.w500, color: Colors.white.withValues(alpha: 0.9)).copyWith(shadows: shadow),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Material(
            color: Colors.white,
            shape: const StadiumBorder(),
            child: InkWell(
              customBorder: const StadiumBorder(),
              onTap: () => showRenewPlanSheet(context, planName: 'ecommerce'),
              child: Container(
                height: 38,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                alignment: Alignment.center,
                child: Text(
                  'Renew Now',
                  style: AppText.sans(size: 12.5, weight: FontWeight.w800, color: AppColors.evaGreenDark),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Same text as the web: a plain number (876578.91, 28.4, 110), "0.00" when empty.
  String _formatRevenueDisplay(double rev) {
    if (rev == 0) return 'INR 0.00';
    if (rev == rev.truncateToDouble()) return 'INR ${rev.toInt()}';
    return 'INR $rev';
  }

  Widget _buildStatsOverview() {
    Widget stat(String label, String value, IconData icon, (Color, Color) pal, {double size = 23}) => Expanded(
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: _cardDeco(),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ProtoTile(icon, size: 34, pal: pal),
                const SizedBox(height: 8),
                Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: ProtoText.num(size)),
                const SizedBox(height: 8),
                Text(label, style: AppText.sans(size: 11.5, weight: FontWeight.w500, color: AppColors.ink3)),
              ],
            ),
          ),
        );
    return Column(
      children: [
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              stat('TOTAL REVENUE', _formatRevenueDisplay(_totalRevenue), Icons.currency_rupee_rounded, ProtoPal.green, size: 19),
              const SizedBox(width: 12),
              stat('ORDERS PAID', '$_paidCount', Icons.check_circle_outline_rounded, ProtoPal.green),
            ],
          ),
        ),
        const SizedBox(height: 12),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              stat('ORDERS PENDING', '$_pendingCount', Icons.schedule_rounded, ProtoPal.amber),
              const SizedBox(width: 12),
              stat('ORDERS FAILED', '$_failedCount', Icons.close_rounded, ProtoPal.red),
            ],
          ),
        ),
      ],
    );
  }

  /// `.pager`: "Showing a–b of n orders", the page-size chip and page numbers.
  Widget _buildPaginationControl() {
    final totalPages = _totalPages;
    final totalCount = _filteredOrders.length;
    final startIdx = totalCount == 0 ? 0 : (_currentPage - 1) * _pageSize + 1;
    final endIdx = (_currentPage * _pageSize).clamp(0, totalCount);

    Widget pgBtn({required Widget child, required bool on, VoidCallback? onTap}) => GestureDetector(
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minWidth: 32),
            height: 32,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: on ? AppColors.ink : Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: on ? AppColors.ink : AppColors.line),
            ),
            child: child,
          ),
        );

    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 6, 2, 20),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 8,
        children: [
          Text('Showing $startIdx–$endIdx of $totalCount orders', style: ProtoText.t3()),
          PopupMenuButton<int>(
            initialValue: _pageSize,
            position: PopupMenuPosition.under,
            color: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            onSelected: (val) {
              setState(() {
                _pageSize = val;
                _currentPage = 1;
              });
            },
            itemBuilder: (_) => [
              for (final n in const [10, 20, 50])
                PopupMenuItem(value: n, child: Text('$n / page', style: AppText.sans(size: 13, weight: FontWeight.w700, color: AppColors.ink))),
            ],
            child: _chip('$_pageSize / page', height: 30),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              pgBtn(
                on: false,
                onTap: _currentPage > 1 ? () => setState(() => _currentPage--) : null,
                child: Icon(Icons.chevron_left_rounded, size: 18, color: _currentPage > 1 ? AppColors.ink2 : AppColors.ink4),
              ),
              for (int p = 1; p <= totalPages; p++) ...[
                const SizedBox(width: 4),
                pgBtn(
                  on: _currentPage == p,
                  onTap: () => setState(() => _currentPage = p),
                  child: Text(
                    '$p',
                    style: AppText.sans(size: 12, weight: FontWeight.w800, color: _currentPage == p ? Colors.white : AppColors.ink),
                  ),
                ),
              ],
              const SizedBox(width: 4),
              pgBtn(
                on: false,
                onTap: _currentPage < totalPages ? () => setState(() => _currentPage++) : null,
                child: Icon(Icons.chevron_right_rounded, size: 18, color: _currentPage < totalPages ? AppColors.ink2 : AppColors.ink4),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// `.chip` with a trailing chevron (a menu trigger).
  Widget _chip(String label, {IconData? icon, double height = 34, bool on = false, bool expand = false}) {
    final fg = on ? Colors.white : AppColors.ink2;
    return Container(
      height: height,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: on ? null : Colors.white,
        gradient: on ? AppColors.buttonGradient : null,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: on ? Colors.transparent : AppColors.line),
      ),
      child: Row(
        mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (icon != null) ...[Icon(icon, size: 14, color: fg), const SizedBox(width: 6)],
          Flexible(
            child: Text(label,
                maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: fg)),
          ),
          if (icon == null) ...[const SizedBox(width: 6), Icon(Icons.keyboard_arrow_down_rounded, size: 14, color: fg)],
        ],
      ),
    );
  }

  Widget _menuChip<T>({required String label, required T value, required List<(T, String)> items, required ValueChanged<T> onSelected}) {
    return PopupMenuButton<T>(
      initialValue: value,
      position: PopupMenuPosition.under,
      color: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      onSelected: onSelected,
      itemBuilder: (_) => [
        for (final it in items)
          PopupMenuItem<T>(value: it.$1, child: Text(it.$2, style: AppText.sans(size: 13, weight: FontWeight.w700, color: AppColors.ink))),
      ],
      child: _chip(label),
    );
  }

  Widget _buildToolbar() {
    final statusNames = ['All', ..._orderStatuses.map((s) => s.name)];
    final orderStatusValue = statusNames.contains(_orderStatusFilter) ? _orderStatusFilter : 'All';
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: _cardDeco(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              // Payment status (All, PAID, PENDING, FAILED)
              _menuChip<String>(
                label: _statusFilter,
                value: _statusFilter,
                items: const [('All', 'All'), ('PAID', 'PAID'), ('PENDING', 'PENDING'), ('FAILED', 'FAILED')],
                onSelected: (val) {
                  setState(() {
                    _statusFilter = val;
                    _currentPage = 1;
                  });
                },
              ),
              const SizedBox(width: 8),
              Flexible(child: ProtoButton('Order Notify', icon: Icons.notifications_none_rounded, small: true, onTap: _openOrderNotifyModal)),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              // Order status (dynamic, from Order Status Configuration)
              Flexible(
                child: _menuChip<String>(
                  label: orderStatusValue == 'All' ? 'Order Status: All' : orderStatusValue,
                  value: orderStatusValue,
                  items: [('All', 'Order Status: All'), for (final s in _orderStatuses) (s.name, s.name)],
                  onSelected: (val) {
                    setState(() {
                      _orderStatusFilter = val;
                      _currentPage = 1;
                    });
                  },
                ),
              ),
              const SizedBox(width: 8),
              // Order Status Configuration (web's modal, max 10 statuses)
              ProtoButton('Status Config', icon: Icons.settings_outlined, small: true, onTap: _openOrderStatusConfigModal),
            ],
          ),
          const SizedBox(height: 10),
          ProtoSearchBox(
            controller: _searchCtrl,
            hint: 'Search your order',
            onChanged: (val) => setState(() => _searchQuery = val),
            trailing: _searchQuery.isNotEmpty
                ? GestureDetector(
                    onTap: () {
                      _searchCtrl.clear();
                      setState(() => _searchQuery = '');
                    },
                    child: const Icon(Icons.close_rounded, size: 16, color: AppColors.ink3),
                  )
                : null,
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              // Date range
              Expanded(
                child: GestureDetector(
                  onTap: _selectDateRange,
                  child: _chip(
                    _selectedDateRange == null
                        ? 'Start Date   End Date'
                        : '${_selectedDateRange!.start.day.toString().padLeft(2, '0')}/${_selectedDateRange!.start.month.toString().padLeft(2, '0')}/${_selectedDateRange!.start.year} - ${_selectedDateRange!.end.day.toString().padLeft(2, '0')}/${_selectedDateRange!.end.month.toString().padLeft(2, '0')}/${_selectedDateRange!.end.year}',
                    icon: Icons.calendar_today_outlined,
                    on: _selectedDateRange != null,
                    expand: true,
                  ),
                ),
              ),
              if (_selectedDateRange != null) ...[
                const SizedBox(width: 4),
                SizedBox(
                  width: 36,
                  height: 36,
                  child: IconButton(
                    padding: EdgeInsets.zero,
                    tooltip: 'Clear dates',
                    onPressed: () {
                      setState(() {
                        _selectedDateRange = null;
                        _currentPage = 1;
                      });
                    },
                    icon: const Icon(Icons.close_rounded, size: 16, color: AppColors.ink3),
                  ),
                ),
              ],
              const SizedBox(width: 8),
              ProtoButton.outline('Export', icon: Icons.download_rounded, small: true, onTap: _exportData),
            ],
          ),
        ],
      ),
    );
  }

  (Color, Color) _payPal(String s) {
    switch (s) {
      case 'PAID':
        return ProtoPal.green;
      case 'FAILED':
        return ProtoPal.red;
      default:
        return ProtoPal.orange;
    }
  }

  Widget _buildOrderCard(CatalogOrderDto order) {
    final pal = _payPal(order.paymentStatus);
    return Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: const BorderSide(color: Color(0xFFE9EFE6))),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _showOrderDetailSheet(order),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // S.No + Order ID + payment status
              Row(
                children: [
                  _SNo('#${order.sNo}'),
                  Expanded(
                    child: Text(
                      order.orderId,
                      style: AppText.mono(size: 12, weight: FontWeight.w700, color: AppColors.ink),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  ProtoPill(order.paymentStatus, pal: pal, dot: true),
                ],
              ),
              const SizedBox(height: 8),

              // Product thumbnail + customer + price
              Row(
                children: [
                  _buildProductThumbnail(order.primaryImageUrl, size: 48, seed: order.items.isNotEmpty ? order.items.first.productName : order.orderId),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          order.customerName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.sans(size: 14.5, weight: FontWeight.w800, color: AppColors.ink),
                        ),
                        const SizedBox(height: 2),
                        Text(order.userNumber, style: ProtoText.t3()),
                        if (order.items.isNotEmpty && order.items.first.productName != '-') ...[
                          const SizedBox(height: 2),
                          Text(
                            order.items.length > 1
                                ? '${order.items.first.productName} +${order.items.length - 1} more'
                                : order.items.first.productName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppText.sans(size: 11.5, weight: FontWeight.w700, color: AppColors.evaGreenDark),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text('₹${order.totalPrice.toStringAsFixed(2)}', style: ProtoText.num(15)),
                      Text(
                        '${order.itemCount} Item${order.itemCount > 1 ? 's' : ''}',
                        style: ProtoText.t3(),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Text('Order Status: ', style: ProtoText.t3()),
                  ProtoPill(order.orderStatus.isNotEmpty ? order.orderStatus : 'PENDING', pal: ProtoPal.blue),
                ],
              ),
              const SizedBox(height: 8),
              Builder(
                builder: (context) {
                  final dt = _parseOrderDate(order.orderDate);
                  String displayDate = dt != null
                      ? CatalogOrderDto.formatDateTime(dt)
                      : (order.orderDate.trim().isNotEmpty ? order.orderDate.trim() : '10-08-2026 10:30 AM');
                  if (displayDate.contains('17920') || RegExp(r'17\d{4}').hasMatch(displayDate)) {
                    final recovered = _parseOrderDate(displayDate);
                    displayDate = recovered != null ? CatalogOrderDto.formatDateTime(recovered) : '15-10-2026 02:10 AM';
                  }
                  return Row(
                    children: [
                      Expanded(child: Text(displayDate, style: ProtoText.t3())),
                      Text('View Details ›', style: AppText.sans(size: 12, weight: FontWeight.w800, color: AppColors.evaGreenDark)),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// A 48px tile: the product image, else a pastel tile with a package icon.
  Widget _buildProductThumbnail(String imageUrl, {double size = 48, String seed = ''}) {
    const pastels = [Color(0xFFFDEEE0), Color(0xFFFDEAE3), Color(0xFFE5EEFD), Color(0xFFFBF1D8)];
    final bg = pastels[seed.hashCode.abs() % pastels.length];
    final fallback = Icon(Icons.inventory_2_outlined, color: AppColors.ink, size: size * 0.38);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)),
      clipBehavior: Clip.antiAlias,
      child: imageUrl.isNotEmpty
          ? Image.network(
              imageUrl,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => fallback,
            )
          : fallback,
    );
  }

  /// `.cstat`: a page-coloured tile — small caps label over a bold value.
  Widget _cstat(String label, String value) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: AppColors.surface2, borderRadius: BorderRadius.circular(14)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: AppText.sans(size: 11, weight: FontWeight.w800, color: AppColors.ink3, letterSpacing: 0.3)),
          const SizedBox(height: 2),
          Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.sans(size: 16, weight: FontWeight.w800, color: AppColors.ink)),
        ],
      ),
    );
  }

  Widget _orderStatBox(String label, double value) =>
      _cstat(label, '₹${value.toStringAsFixed(value.truncateToDouble() == value ? 0 : 2)}');

  /// Lays tiles out two to a row (`.grid2`).
  Widget _grid2(List<Widget> tiles) {
    return Column(
      children: [
        for (var i = 0; i < tiles.length; i += 2) ...[
          if (i > 0) const SizedBox(height: 12),
          Row(
            children: [
              Expanded(child: tiles[i]),
              const SizedBox(width: 12),
              Expanded(child: i + 1 < tiles.length ? tiles[i + 1] : const SizedBox()),
            ],
          ),
        ],
      ],
    );
  }

  void _showFlowResponsesSheet(List<Map<String, dynamic>> flowResponses) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.88),
        decoration: const BoxDecoration(color: Colors.white, borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
        padding: EdgeInsets.only(bottom: 16 + MediaQuery.of(ctx).padding.bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ProtoSheetHandle(),
            ProtoSheetHeader('Flow Responses', onClose: () => Navigator.of(ctx).pop()),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                child: Column(
                  children: flowResponses.map((fr) {
                    final response = fr['response'];
                    final entries = response is Map ? response.entries.toList() : <MapEntry>[];
                    return Container(
                      width: double.infinity,
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.all(12),
                      decoration: _cardDeco(),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if ((fr['flowToken'] ?? '').toString().isNotEmpty) ...[
                            Text('Flow Name', style: ProtoText.t3()),
                            const SizedBox(height: 6),
                            Text('${fr['flowToken']}', style: AppText.mono(size: 13, weight: FontWeight.w700, color: AppColors.ink)),
                            const SizedBox(height: 6),
                          ],
                          for (final e in entries)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: Text.rich(TextSpan(
                                style: AppText.sans(size: 13, weight: FontWeight.w500, color: AppColors.ink),
                                children: [
                                  TextSpan(text: '${e.key}: ', style: const TextStyle(fontWeight: FontWeight.w700)),
                                  TextSpan(text: '${e.value}'),
                                ],
                              )),
                            ),
                          if (entries.isEmpty) Text('No response data', style: ProtoText.t3()),
                        ],
                      ),
                    );
                  }).toList(),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<CatalogOrderItemDto> _getEffectiveOrderItems(CatalogOrderDto order) {
    if (order.items.isNotEmpty) return order.items;
    return [
      CatalogOrderItemDto(
        sNo: 1,
        imageUrl: '',
        quantity: order.itemCount > 0 ? order.itemCount : 1,
        productName: '-',
        description: '-',
        retailerId: '-',
        brand: '-',
        price: order.totalPrice,
      ),
    ];
  }

  void _showOrderDetailSheet(CatalogOrderDto order) {
    final itemsToDisplay = _getEffectiveOrderItems(order);
    // The order list only embeds a lightweight orderItems (retailerId +
    // quantity); fetch the full product details (name/description/brand/
    // price/image) the same way the web app's order-detail modal does,
    // falling back to the sparse list above if it's unavailable.
    final enrichedFuture = AppScope.of(context).commerce.fetchOrderDetails(
          catalogId: order.catalogId,
          orderItems: order.rawOrderItems,
        );
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        height: MediaQuery.of(ctx).size.height * 0.88,
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        padding: EdgeInsets.only(bottom: 16 + MediaQuery.of(ctx).padding.bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const ProtoSheetHandle(),
            ProtoSheetHeader('Payment Status : ${order.paymentStatus}', onClose: () => Navigator.of(ctx).pop()),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
            // USER NUMBER / ORDER VALUE / SHIPPING PRICE / TOTAL PRICE tiles
            _grid2([
              _cstat('USER NUMBER', order.userNumber),
              _orderStatBox('ORDER VALUE', order.totalPrice - order.shippingPrice),
              if (order.shippingPrice > 0) _orderStatBox('SHIPPING PRICE', order.shippingPrice),
              _orderStatBox('TOTAL PRICE', order.totalPrice),
            ]),
            if (order.flowResponses.isNotEmpty) ...[
              const SizedBox(height: 12),
              ProtoButton.outline('Flow Responses',
                  icon: Icons.account_tree_outlined, block: true, onTap: () => _showFlowResponsesSheet(order.flowResponses)),
            ],
            // Order Status selector (matching Web App modal)
            StatefulBuilder(
              builder: (ctx2, setModalState) {
                final currentStatus = order.orderStatus.trim().isNotEmpty ? order.orderStatus.trim() : 'PENDING';
                final statusOptions = <String>{
                  'PENDING',
                  ..._orderStatuses.map((s) => s.name.trim()),
                  if (currentStatus.isNotEmpty) currentStatus,
                }.where((s) => s.isNotEmpty).toList();

                return Padding(
                  padding: const EdgeInsets.only(top: 12, bottom: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _fieldLabel('Order Status :'),
                      Container(
                        height: 48,
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: AppColors.line, width: 1.5),
                        ),
                        child: DropdownButtonHideUnderline(
                          child: DropdownButton<String>(
                            isExpanded: true,
                            value: statusOptions.contains(currentStatus) ? currentStatus : statusOptions.first,
                            icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 20, color: AppColors.ink3),
                            borderRadius: BorderRadius.circular(14),
                            style: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink),
                            items: statusOptions
                                .map((st) => DropdownMenuItem(value: st, child: Text(st)))
                                .toList(),
                            onChanged: (newSt) async {
                              if (newSt == null || newSt == currentStatus) return;
                              final updatedOrder = CatalogOrderDto(
                                sNo: order.sNo,
                                orderDate: order.orderDate,
                                customerName: order.customerName,
                                userNumber: order.userNumber,
                                totalPrice: order.totalPrice,
                                revenuePaise: order.revenuePaise,
                                orderId: order.orderId,
                                discount: order.discount,
                                amountPaid: order.amountPaid,
                                itemCount: order.itemCount,
                                paymentStatus: order.paymentStatus,
                                orderStatus: newSt,
                                items: order.items,
                                flowName: order.flowName,
                                flowResponseKey: order.flowResponseKey,
                                flowResponseVal: order.flowResponseVal,
                                catalogId: order.catalogId,
                                shippingPrice: order.shippingPrice,
                                rawOrderItems: order.rawOrderItems,
                                flowResponses: order.flowResponses,
                              );
                              setModalState(() {
                                order = updatedOrder;
                              });
                              setState(() {
                                final idx = _orders.indexWhere((o) => o.orderId == order.orderId);
                                if (idx != -1) _orders[idx] = updatedOrder;
                              });
                              try {
                                final scope = AppScope.of(context);
                                await scope.commerce.updateCatalogOrderStatus(
                                  orderId: order.orderId,
                                  orderStatus: newSt,
                                );
                                if (mounted) {
                                  appToast(context, 'Order status updated', isSuccess: true);
                                }
                              } catch (_) {
                                if (mounted) {
                                  appToast(context, 'Failed to update order status', isError: true);
                                }
                              }
                            },
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),

            // Order ID
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: 'Order Id : ', style: ProtoText.t3()),
                  TextSpan(text: order.orderId, style: AppText.mono(size: 11, weight: FontWeight.w700, color: AppColors.ink)),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // Products table (`.tbl` in a card, scrolls sideways)
            FutureBuilder<List<CatalogOrderItemDto>>(
              future: enrichedFuture,
              builder: (ctx3, snap) {
                final resolvedItems = (snap.connectionState == ConnectionState.done && snap.hasData && snap.data!.isNotEmpty)
                    ? snap.data!
                    : itemsToDisplay;
                TextStyle th() => AppText.sans(size: 11, weight: FontWeight.w800, color: AppColors.ink3);
                TextStyle td({FontWeight w = FontWeight.w500}) => AppText.sans(size: 12, weight: w, color: AppColors.ink);
                return Container(
                  decoration: _cardDeco(),
                  clipBehavior: Clip.antiAlias,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: DataTable(
                      columnSpacing: 12,
                      horizontalMargin: 12,
                      headingRowHeight: 44,
                      dataRowMinHeight: 60,
                      dataRowMaxHeight: 72,
                      dividerThickness: 1,
                      headingTextStyle: th(),
                      dataTextStyle: td(),
                      columns: [
                        DataColumn(label: Text('S.No.', style: th())),
                        DataColumn(label: Text('Product Image', style: th())),
                        DataColumn(label: Text('Quantity', style: th())),
                        DataColumn(label: Text('Product Name', style: th())),
                        DataColumn(label: Text('Description', style: th())),
                        DataColumn(label: Text('Retailer Id', style: th())),
                        DataColumn(label: Text('Brand', style: th())),
                        DataColumn(label: Text('Price', style: th())),
                      ],
                      rows: resolvedItems.map((item) {
                        // Line-item price can come back as 0 when the API only
                        // reports an order-level total; fall back to the order
                        // total (split evenly for multi-item orders) so the
                        // detail sheet never shows "0.00" next to a paid order.
                        double effectivePrice = item.price;
                        if (effectivePrice <= 0 && order.totalPrice > 0) {
                          effectivePrice = resolvedItems.length > 1 ? order.totalPrice / resolvedItems.length : order.totalPrice;
                        }
                        return DataRow(
                          cells: [
                            DataCell(Text('${item.sNo}', style: td())),
                            DataCell(
                              Padding(
                                padding: const EdgeInsets.symmetric(vertical: 6),
                                child: _buildProductThumbnail(item.imageUrl, size: 36, seed: item.productName),
                              ),
                            ),
                            DataCell(Text('${item.quantity}', style: td())),
                            DataCell(Text(item.productName, style: td(w: FontWeight.w700))),
                            DataCell(Text(item.description, style: td())),
                            DataCell(Text(item.retailerId, style: AppText.mono(size: 11, color: AppColors.ink))),
                            DataCell(Text(item.brand, style: td())),
                            DataCell(Text(effectivePrice.toStringAsFixed(2), style: td())),
                          ],
                        );
                      }).toList(),
                    ),
                  ),
                );
              },
            ),
            const SizedBox(height: 12),
                  ],
                ),
              ),
            ),

            // Footer: Cancel & OK
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
              child: Row(
                children: [
                  Expanded(child: ProtoButton.soft('Cancel', block: true, onTap: () => Navigator.of(ctx).pop())),
                  const SizedBox(width: 8),
                  Expanded(child: ProtoButton('OK', block: true, onTap: () => Navigator.of(ctx).pop())),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }




  Widget _detailRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: AppText.poppins(size: 12.5, color: AppColors.ink3)),
          Text(value, style: AppText.poppins(size: 13, weight: FontWeight.w700, color: AppColors.ink)),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Order Notify Modal Sheet (Matches Screenshot 4 & 5)
// ─────────────────────────────────────────────────────────────────────────────

class OrderNotifyModalSheet extends StatefulWidget {
  final List<CatalogOrderNotifyConfigDto> initialConfigs;
  const OrderNotifyModalSheet({super.key, required this.initialConfigs});

  @override
  State<OrderNotifyModalSheet> createState() => _OrderNotifyModalSheetState();
}

class _OrderNotifyModalSheetState extends State<OrderNotifyModalSheet> {
  late List<CatalogOrderNotifyConfigDto> _configs;

  final TextEditingController _phoneCtrl = TextEditingController();
  final TextEditingController _templateCtrl = TextEditingController();
  TemplateDto? _selectedTemplate;
  List<TemplateDto> _availableTemplates = [];
  String _selectedStatus = 'Select status'; // 'all', 'paid' or 'Select status'

  bool _submitted = false;
  String? _phoneError;
  String? _templateError;
  String? _statusError;

  int? _editingIndex;

  @override
  void initState() {
    super.initState();
    _configs = List.from(widget.initialConfigs);
    _loadInitialData();
  }

  Future<void> _loadInitialData() async {
    _loadTemplates();
    try {
      final scope = AppScope.of(context);
      final fresh = await scope.commerce.fetchOrderNotifyConfigs(forceRefresh: true);
      if (mounted) {
        setState(() {
          _configs = fresh;
        });
      }
    } catch (_) {}
  }

  Future<void> _loadTemplates() async {
    try {
      final scope = AppScope.of(context);
      final tpls = await scope.compose.fetchApprovedTemplates();
      if (mounted) {
        setState(() {
          _availableTemplates = tpls;
        });
      }
    } catch (_) {}
  }

  Future<void> _showTemplatePicker() async {
    try {
      final scope = AppScope.of(context);
      var tpls = _availableTemplates;
      if (tpls.isEmpty) {
        tpls = await scope.compose.fetchApprovedTemplates();
        if (mounted) setState(() => _availableTemplates = tpls);
      }
      if (!mounted) return;
      final picked = await showAppSheet<TemplateDto>(
        context,
        SelectTemplateBottomSheet(templates: tpls),
      );
      if (picked != null && mounted) {
        setState(() {
          _selectedTemplate = picked;
          _templateCtrl.text = picked.name;
          _templateError = null;
        });
      }
    } catch (e) {
      if (mounted) appToast(context, 'Failed to load templates', isError: true);
    }
  }

  @override
  void dispose() {
    _phoneCtrl.dispose();
    _templateCtrl.dispose();
    super.dispose();
  }

  void _editConfigAt(int index) {
    if (index < 0 || index >= _configs.length) return;
    final config = _configs[index];
    setState(() {
      _editingIndex = index;
      _phoneCtrl.text = config.phoneNumber;
      _templateCtrl.text = config.template;
      final match = _availableTemplates.where((t) => t.name.toLowerCase() == config.template.toLowerCase());
      _selectedTemplate = match.isNotEmpty ? match.first : null;
      _selectedStatus = config.status.toLowerCase() == 'paid' ? 'Paid' : 'All';
      _phoneError = null;
      _templateError = null;
      _statusError = null;
    });
  }

  void _cancelEdit() {
    setState(() {
      _editingIndex = null;
      _phoneCtrl.clear();
      _templateCtrl.clear();
      _selectedTemplate = null;
      _selectedStatus = 'Select status';
      _phoneError = null;
      _templateError = null;
      _statusError = null;
    });
  }

  void _validateAndSubmit() async {
    setState(() {
      _submitted = true;
      _phoneError = _phoneCtrl.text.trim().isEmpty ? 'Phone number is required' : null;
      _templateError = _templateCtrl.text.trim().isEmpty ? 'Please select a template' : null;
      _statusError = (_selectedStatus == 'Select status') ? 'Please select status' : null;
    });

    if (_phoneError != null || _templateError != null || _statusError != null) {
      appToast(context, 'Please fill all fields.', isError: true);
      return;
    }

    final phone = _phoneCtrl.text.trim();
    final template = _templateCtrl.text.trim();
    final status = _selectedStatus.toLowerCase();

    final newConfig = CatalogOrderNotifyConfigDto(
      phoneNumber: phone,
      template: template,
      status: status,
    );

    final List<CatalogOrderNotifyConfigDto> updated = List<CatalogOrderNotifyConfigDto>.from(_configs);
    bool isUpdate = false;

    if (_editingIndex != null && _editingIndex! < updated.length) {
      updated[_editingIndex!] = newConfig;
      isUpdate = true;
    } else {
      final existingIdx = updated.indexWhere((c) => c.phoneNumber.trim() == phone);
      if (existingIdx != -1) {
        updated[existingIdx] = newConfig;
        isUpdate = true;
      } else {
        updated.add(newConfig);
      }
    }

    setState(() {
      _configs = updated;
      _phoneCtrl.clear();
      _templateCtrl.clear();
      _selectedTemplate = null;
      _selectedStatus = 'Select status';
      _submitted = false;
      _phoneError = null;
      _templateError = null;
      _statusError = null;
      _editingIndex = null;
    });

    final scope = AppScope.of(context);
    await scope.commerce.addOrderNotifyConfig(newConfig);
    await scope.commerce.saveOrderNotifyConfigs(updated);

    if (mounted) {
      appToast(context, isUpdate ? 'Order Notification updated successfully!' : 'Order Notification configured successfully!', isSuccess: true);
    }
  }

  void _deleteConfig(int index) async {
    if (index < 0 || index >= _configs.length) return;
    final deleted = _configs[index];
    final updated = List<CatalogOrderNotifyConfigDto>.from(_configs)..removeAt(index);
    setState(() => _configs = updated);

    final scope = AppScope.of(context);
    await scope.commerce.deleteOrderNotifyConfig(deleted);
    await scope.commerce.saveOrderNotifyConfigs(updated);

    if (mounted) {
      appToast(context, 'Template deleted successfully!', isSuccess: true);
    }
  }

  void _clearAll() async {
    final toDelete = List<CatalogOrderNotifyConfigDto>.from(_configs);
    setState(() => _configs = []);

    final scope = AppScope.of(context);
    await scope.commerce.clearAllOrderNotifyConfigs(toDelete);
    await scope.commerce.saveOrderNotifyConfigs([]);

    if (mounted) {
      appToast(context, 'Form cleared and data removed successfully!', isSuccess: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final editing = _editingIndex != null;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(0, 0, 0, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          _sheetHead(context, 'Order Notify', () => Navigator.pop(context, _configs)),
          const SizedBox(height: 12),

          // Phone Number
          _fieldLabel('Phone Number', required: true),
          TextField(
            controller: _phoneCtrl,
            keyboardType: TextInputType.phone,
            style: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink),
            decoration: _protoInput('Enter country code & phone number', error: _phoneError != null),
          ),
          if (_phoneError != null) _errText(_phoneError!),
          const SizedBox(height: 12),

          // Select Template
          _fieldLabel('Select Template', required: true),
          GestureDetector(
            onTap: _showTemplatePicker,
            child: Container(
              height: 48,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: _templateError != null ? const Color(0xFFC2410C) : AppColors.line, width: 1.5),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: (_selectedTemplate != null || _templateCtrl.text.isNotEmpty)
                        ? Text(
                            _selectedTemplate != null ? _selectedTemplate!.name : _templateCtrl.text,
                            style: AppText.mono(size: 12, weight: FontWeight.w700, color: AppColors.ink),
                            overflow: TextOverflow.ellipsis,
                          )
                        : Text('Select template', style: ProtoText.t3(), overflow: TextOverflow.ellipsis),
                  ),
                  const SizedBox(width: 6),
                  const Icon(Icons.upload_rounded, size: 16, color: AppColors.ink3),
                ],
              ),
            ),
          ),
          if (_templateError != null) _errText(_templateError!),
          const SizedBox(height: 12),

          // Status
          _fieldLabel('Status', required: true),
          Container(
            height: 48,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: _statusError != null ? const Color(0xFFC2410C) : AppColors.line, width: 1.5),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: _selectedStatus,
                isExpanded: true,
                borderRadius: BorderRadius.circular(14),
                icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 20, color: AppColors.ink3),
                items: const [
                  DropdownMenuItem(value: 'Select status', child: Text('Select status')),
                  DropdownMenuItem(value: 'All', child: Text('All')),
                  DropdownMenuItem(value: 'Paid', child: Text('Paid')),
                ],
                onChanged: (val) {
                  if (val != null) setState(() => _selectedStatus = val);
                },
                style: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink),
              ),
            ),
          ),
          if (_statusError != null) _errText(_statusError!),
          const SizedBox(height: 12),

          // Config / Update (+ cancel edit)
          Row(
            children: [
              Expanded(child: ProtoButton(editing ? 'Update' : 'Config', block: true, onTap: _validateAndSubmit)),
              if (editing) ...[
                const SizedBox(width: 8),
                ProtoIconButton(Icons.close_rounded, onTap: _cancelEdit, tooltip: 'Cancel Edit'),
              ],
            ],
          ),
          const SizedBox(height: 12),

          // Configured Notifications
          Row(
            children: [
              Expanded(
                child: Text('Configured Notifications',
                    style: AppText.display(size: 16, weight: FontWeight.w700, letterSpacing: -0.3, color: AppColors.ink)),
              ),
              if (_configs.isNotEmpty)
                GestureDetector(
                  onTap: _clearAll,
                  child: Text('Clear All', style: AppText.sans(size: 12.5, weight: FontWeight.w800, color: AppColors.danger)),
                ),
            ],
          ),
          const SizedBox(height: 12),

          if (_configs.isEmpty)
            const ProtoEmptyState(icon: Icons.notifications_none_rounded, title: 'No configured notifications')
          else
            for (int i = 0; i < _configs.length; i++)
              Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(12),
                decoration: _cardDeco(
                  color: _editingIndex == i ? const Color(0xFFF5FBEE) : Colors.white,
                  border: _editingIndex == i ? AppColors.evaGreen : const Color(0xFFE9EFE6),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _configs[i].phoneNumber,
                            style: AppText.sans(size: 15, weight: FontWeight.w800, color: AppColors.ink),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 6),
                        ProtoPill(
                          _configs[i].status.toUpperCase(),
                          pal: _configs[i].status.toLowerCase() == 'paid' ? ProtoPal.green : ProtoPal.grey,
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                              decoration: BoxDecoration(color: ProtoPal.blue.$1, borderRadius: BorderRadius.circular(999)),
                              child: Text(
                                'Template: ${_configs[i].template}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppText.sans(size: 10.5, weight: FontWeight.w800, color: ProtoPal.blue.$2),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        GestureDetector(
                          onTap: () => _editConfigAt(i),
                          child: Text('Edit', style: AppText.sans(size: 12.5, weight: FontWeight.w800, color: AppColors.evaGreenDark)),
                        ),
                        const SizedBox(width: 12),
                        GestureDetector(
                          onTap: () => _deleteConfig(i),
                          child: Text('Delete', style: AppText.sans(size: 12.5, weight: FontWeight.w800, color: AppColors.danger)),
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

  Widget _errText(String t) => Padding(
        padding: const EdgeInsets.only(top: 4, left: 2),
        child: Text(t, style: AppText.sans(size: 11.5, weight: FontWeight.w700, color: const Color(0xFFC2410C))),
      );
}

// ─────────────────────────────────────────────────────────────────────────────
// Order Status Configuration Modal Sheet
// Mirrors my.askeva.io/catalog-orders "Order Status Configuration" modal:
// add/delete custom order statuses, max 10 allowed.
// ─────────────────────────────────────────────────────────────────────────────

class OrderStatusConfigModalSheet extends StatefulWidget {
  final List<OrderStatusDto> initialStatuses;
  final List<CatalogOrderDto> orders;
  const OrderStatusConfigModalSheet({
    super.key,
    required this.initialStatuses,
    this.orders = const [],
  });

  @override
  State<OrderStatusConfigModalSheet> createState() => _OrderStatusConfigModalSheetState();
}

class _OrderStatusConfigModalSheetState extends State<OrderStatusConfigModalSheet> {
  late List<String> _statuses;
  final TextEditingController _nameCtrl = TextEditingController();
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _statuses = widget.initialStatuses.map((s) => s.name.trim()).where((s) => s.isNotEmpty).toList();
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  void _addStatus() {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      appToast(context, 'Please enter a status name', isError: true);
      return;
    }
    if (_statuses.length >= CommerceRepository.maxOrderStatuses) {
      appToast(context, 'Maximum 10 statuses are allowed', isError: true);
      return;
    }
    if (_statuses.any((s) => s.toLowerCase() == name.toLowerCase())) {
      appToast(context, 'A status with this name already exists', isError: true);
      return;
    }

    setState(() {
      _statuses.add(name);
      _nameCtrl.clear();
    });
    appToast(context, 'Status added successfully', isSuccess: true);
  }

  void _deleteStatus(String status) {
    if (widget.orders.any((o) => o.orderStatus.trim().toLowerCase() == status.trim().toLowerCase())) {
      appToast(context, 'Status cannot be deleted as it is used in orders', isError: true);
      return;
    }
    setState(() {
      _statuses.removeWhere((s) => s.trim().toLowerCase() == status.trim().toLowerCase());
    });
    appToast(context, 'Status removed successfully', isSuccess: true);
  }

  Future<void> _saveChanges() async {
    setState(() => _saving = true);
    try {
      final scope = AppScope.of(context);
      final updated = await scope.commerce.saveOrderStatuses(_statuses);
      if (mounted) {
        appToast(context, 'Statuses saved successfully!', isSuccess: true);
        Navigator.pop(context, updated);
      }
    } catch (e) {
      if (mounted) {
        appToast(context, 'Failed to save statuses', isError: true);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(0, 0, 0, 12 + MediaQuery.of(context).viewInsets.bottom),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          _sheetHead(context, 'Order Status Configuration', () => Navigator.pop(context)),
          const SizedBox(height: 12),

          // Add status (a page-coloured card)
          Container(
            padding: const EdgeInsets.all(12),
            decoration: _cardDeco(color: AppColors.surface2),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _fieldLabel('Status Name', required: true),
                TextField(
                  controller: _nameCtrl,
                  style: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink),
                  decoration: _protoInput('e.g., In-Transit, Delayed'),
                  onSubmitted: (_) => _addStatus(),
                ),
                const SizedBox(height: 8),
                ProtoButton.outline('Add', icon: Icons.add_rounded, small: true, block: true, onTap: _addStatus),
              ],
            ),
          ),
          const SizedBox(height: 12),

          Row(
            children: [
              Expanded(child: Text('Current Statuses', style: AppText.sans(size: 16, weight: FontWeight.w800, color: AppColors.ink))),
              Text('${_statuses.length}/${CommerceRepository.maxOrderStatuses}', style: ProtoText.t3()),
            ],
          ),
          const SizedBox(height: 12),

          if (_statuses.isEmpty)
            Text('No custom statuses configured yet.', style: ProtoText.t3())
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 280),
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: _statuses.length,
                separatorBuilder: (_, _) => const SizedBox(height: 12),
                itemBuilder: (context, i) {
                  final statusName = _statuses[i];
                  return Container(
                    padding: const EdgeInsets.fromLTRB(12, 12, 6, 12),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: AppColors.line2),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(statusName, style: AppText.sans(size: 14, weight: FontWeight.w800, color: AppColors.ink)),
                        ),
                        SizedBox(
                          width: 36,
                          height: 36,
                          child: IconButton(
                            onPressed: _saving ? null : () => _deleteStatus(statusName),
                            padding: EdgeInsets.zero,
                            tooltip: 'Remove $statusName',
                            icon: const Icon(Icons.delete_outline_rounded, size: 18, color: AppColors.danger),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          const SizedBox(height: 12),

          Row(
            children: [
              Expanded(child: ProtoButton.soft('Cancel', block: true, onTap: _saving ? null : () => Navigator.pop(context))),
              const SizedBox(width: 8),
              Expanded(child: ProtoButton('Save Changes', block: true, busy: _saving, onTap: _saving ? null : _saveChanges)),
            ],
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Export Options Bottom Sheet
// ─────────────────────────────────────────────────────────────────────────────

class ExportOptionsBottomSheet extends StatefulWidget {
  final int totalCount;
  final int filteredCount;
  const ExportOptionsBottomSheet({super.key, required this.totalCount, required this.filteredCount});

  @override
  State<ExportOptionsBottomSheet> createState() => _ExportOptionsBottomSheetState();
}

class _ExportOptionsBottomSheetState extends State<ExportOptionsBottomSheet> {
  String _format = 'CSV';

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sheetHead(context, 'Export Data', () => Navigator.pop(context)),
          const SizedBox(height: 12),
          Text('Select Export Format', style: AppText.sans(size: 14, weight: FontWeight.w800, color: AppColors.ink)),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ProtoChip(label: 'CSV (.csv)', selected: _format == 'CSV', onTap: () => setState(() => _format = 'CSV')),
            ],
          ),
          const SizedBox(height: 12),
          ProtoButton(
            'Download Export',
            icon: Icons.download_rounded,
            block: true,
            onTap: () {
              Navigator.pop(context, {'format': _format});
            },
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// New-UI pieces (prototype `.card`, `.sno`, `.input`, sheet heading).
// ---------------------------------------------------------------------------

/// `.card`: white, r20, hairline, faint shadow.
BoxDecoration _cardDeco({Color color = Colors.white, Color border = const Color(0xFFE9EFE6)}) => BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: border),
      boxShadow: const [BoxShadow(color: Color(0x0A15231A), blurRadius: 2, offset: Offset(0, 1))],
    );

/// `.sno`: the grey serial pill ("#1").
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

/// `.input`: 48px white box, r14, 1.5px hairline, green when focused
/// (rust-red when invalid).
InputDecoration _protoInput(String hint, {Widget? suffix, bool error = false}) {
  final line = error ? const Color(0xFFC2410C) : AppColors.line;
  return InputDecoration(
    hintText: hint,
    hintStyle: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink3),
    isDense: true,
    filled: true,
    fillColor: error ? const Color(0xFFFFF8F5) : Colors.white,
    counterText: '',
    suffixIcon: suffix,
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: line, width: 1.5)),
    focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: error ? line : AppColors.evaGreen, width: 1.5)),
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: line, width: 1.5)),
  );
}

/// `.bs-head` inside [showAppSheet] (which already pads 20px): the title in
/// the heading font and the 40px close square.
Widget _sheetHead(BuildContext context, String title, VoidCallback onClose) => Row(
      children: [
        Expanded(
          child: Text(title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.display(size: 20, weight: FontWeight.w700, letterSpacing: -0.4, color: AppColors.ink)),
        ),
        ProtoIconButton(Icons.close_rounded, onTap: onClose),
      ],
    );

/// `.field > span`: 12px bold label, optional red star.
Widget _fieldLabel(String t, {bool required = false}) => Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text.rich(TextSpan(
        style: AppText.sans(size: 12, weight: FontWeight.w800, color: AppColors.ink2),
        children: [
          TextSpan(text: t),
          if (required) const TextSpan(text: ' *', style: TextStyle(color: AppColors.danger)),
        ],
      )),
    );
