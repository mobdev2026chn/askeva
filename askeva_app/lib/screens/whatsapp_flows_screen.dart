import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api/app_scope.dart';
import '../api/whatsapp_flows_repository.dart';
import '../shell/app_nav.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import '../widgets/async_view.dart';
import '../widgets/common.dart';
import '../widgets/dashboard_sheets.dart';
import '../widgets/profile_sheets.dart' show showRenewPlanSheet;
import '../widgets/proto_ui.dart';
import '../widgets/skeleton.dart';

class WhatsAppFlowsScreen extends StatefulWidget {
  const WhatsAppFlowsScreen({super.key});

  @override
  State<WhatsAppFlowsScreen> createState() => _WhatsAppFlowsScreenState();
}

class _WhatsAppFlowsScreenState extends State<WhatsAppFlowsScreen> {
  int _selectedTab = 0; // 0: Flows, 1: Responses
  String? _selectedStatus = 'all'; // 'all', 'DRAFT', 'PUBLISHED', 'DEPRECATED'
  String _flowsQuery = '';
  String _responsesQuery = '';

  final _flowsSearchCtrl = TextEditingController();
  final _responsesSearchCtrl = TextEditingController();

  Future<WabaStatusDto>? _wabaStatusFuture;
  Future<List<WhatsAppFlowDto>>? _flowsFuture;
  Future<List<WhatsAppFlowResponseDto>>? _responsesFuture;

  // Selected flow for flow-specific response view
  WhatsAppFlowDto? _activeFlowForResponses;

  int _flowsCurrentPage = 1;
  final int _itemsPerPage = 10;
  int _responsesCurrentPage = 1;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reloadAll();
  }

  void _reloadAll() {
    final repo = AppScope.of(context).whatsappFlows;
    _wabaStatusFuture = repo.fetchWabaStatus();
    _reloadFlows();
    _reloadResponses();
  }

  void _reloadFlows() {
    final repo = AppScope.of(context).whatsappFlows;
    setState(() {
      _flowsFuture = repo.fetchFlows(query: _flowsQuery, status: _selectedStatus);
    });
  }

  void _reloadResponses() {
    final repo = AppScope.of(context).whatsappFlows;
    setState(() {
      _responsesFuture = repo.fetchResponses(
        flowName: _activeFlowForResponses?.name,
        flowId: _activeFlowForResponses?.id,
        query: _responsesQuery,
      );
    });
  }

  void _openResponsesForFlow(WhatsAppFlowDto flow) {
    _showFlowResponsesDialog(flow);
  }

  void _showFlowResponsesDialog(WhatsAppFlowDto flow) {
    final repo = AppScope.of(context).whatsappFlows;
    final future = repo.fetchResponses(flowName: flow.name, flowId: flow.id);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return _ProtoSheet(
          title: flow.name,
          maxHeightFactor: 0.88,
          expand: true,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // File tile, response count and Export CSV.
              Row(
                children: [
                  const ProtoTile(Icons.description_outlined, size: 36, pal: (AppColors.evaGreen50, AppColors.evaGreen)),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      '${flow.responsesCount} Response${flow.responsesCount == 1 ? '' : 's'}',
                      style: ProtoText.t3(),
                    ),
                  ),
                  ProtoButton.outline(
                    'Export CSV',
                    icon: Icons.file_download_outlined,
                    small: true,
                    onTap: () async {
                      final repo = AppScope.of(context).whatsappFlows;
                      final list = await repo.fetchResponses(flowName: flow.name, flowId: flow.id);
                      await _downloadResponsesAsCsv(flow.name, list);
                    },
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Expanded(
                child: AsyncView<List<WhatsAppFlowResponseDto>>(
                  future: future,
                  onRetry: () => _reloadResponses(),
                  loading: const SkeletonTable(rows: 8, columns: 4, padding: EdgeInsets.zero),
                  builder: (responses) {
                    // Real API data only — an empty flow shows an empty state,
                    // never sample rows.
                    if (responses.isEmpty) {
                      return const Align(
                        alignment: Alignment.topCenter,
                        child: ProtoEmptyState(icon: Icons.inbox_outlined, title: 'No responses for this flow yet'),
                      );
                    }
                    final displayResponses = responses;

                    return SingleChildScrollView(
                      child: _buildDynamicFlowDataTable(displayResponses),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  void _clearActiveFlowResponses() {
    setState(() {
      _activeFlowForResponses = null;
      _responsesQuery = '';
      _responsesSearchCtrl.clear();
      _responsesCurrentPage = 1;
    });
    _reloadResponses();
  }

  @override
  Widget build(BuildContext context) {
    final nav = AppNav.of(context);
    final session = AppScope.of(context).session;

    if (session.isStandardPlan) {
      return GreenHeaderScaffold(
        title: 'WhatsApp Flows',
        onMenu: nav.openDrawer,
        sheet: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Container(
              padding: const EdgeInsets.fromLTRB(20, 28, 20, 22),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: const Color(0xFFE9EFE6)),
                boxShadow: AppColors.shadowXs,
              ),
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
                    child: const Icon(Icons.alt_route_rounded, size: 26, color: AppColors.evaGreen),
                  ),
                  const SizedBox(height: 14),
                  ProtoPill('STANDARD PLAN RESTRICTION', pal: (AppColors.evaGreen50, AppColors.evaGreenDark)),
                  const SizedBox(height: 10),
                  Text(
                    'WhatsApp Flows Unavailable',
                    style: AppText.display(size: 19, weight: FontWeight.w700, letterSpacing: -0.4),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'WhatsApp Flows are not included in your current Standard Plan. Upgrade to Enterprise or Ecommerce plan to build dynamic flow forms and collect user input.',
                    style: AppText.sans(size: 12.5, weight: FontWeight.w500, color: AppColors.ink3, height: 1.45),
                    textAlign: TextAlign.center,
                  ),
                  if (kInAppPayments) ...[
                    const SizedBox(height: 20),
                    ProtoButton(
                      'Renew Now',
                      icon: Icons.upgrade_rounded,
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

    return GreenHeaderScaffold(
      title: 'WhatsApp Flows',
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
                        color: const Color(0xFFE5484D),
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
      // Flows / Responses: text tabs at the top of the sheet.
      sheet: Column(
        children: [
          AppTabBar(
            tabs: const ['Flows', 'Responses'],
            selected: _selectedTab,
            onChanged: (i) {
              setState(() {
                _selectedTab = i;
              });
            },
          ),
          const Divider(height: 1, thickness: 1, color: AppColors.line2),
          Expanded(
            child: RefreshIndicator(
              color: AppColors.evaGreen,
              onRefresh: () async => _reloadAll(),
              child: _selectedTab == 0 ? _flowsView() : _responsesView(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _wabaStatusBar() {
    return FutureBuilder<WabaStatusDto>(
      future: _wabaStatusFuture,
      builder: (context, snapshot) {
        final waba = snapshot.data ??
            WabaStatusDto(
              wabaNumber: '919751311186',
              status: 'Live',
              quality: 'GREEN',
              tier: 'tier_3: MSG_100000 LIMIT',
            );

        return Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: Colors.white.withValues(alpha: 0.26)),
          ),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                const Icon(Icons.verified_outlined, size: 16, color: Colors.white),
                const SizedBox(width: 6),
                Text('WABA Number: ${waba.wabaNumber}', style: AppText.poppins(size: 12, weight: FontWeight.w700, color: Colors.white)),
                const SizedBox(width: 14),
                Container(width: 1, height: 14, color: Colors.white.withValues(alpha: 0.4)),
                const SizedBox(width: 14),
                const Icon(Icons.power_settings_new_rounded, size: 16, color: Color(0xFF69F0AE)),
                const SizedBox(width: 4),
                Text('Status: ', style: AppText.poppins(size: 12, weight: FontWeight.w500, color: Colors.white.withValues(alpha: 0.9))),
                Text(waba.status, style: AppText.poppins(size: 12, weight: FontWeight.w800, color: Colors.white)),
                const SizedBox(width: 14),
                Container(width: 1, height: 14, color: Colors.white.withValues(alpha: 0.4)),
                const SizedBox(width: 14),
                const Icon(Icons.flag_outlined, size: 16, color: Colors.white),
                const SizedBox(width: 4),
                Text('Quality: ', style: AppText.poppins(size: 12, weight: FontWeight.w500, color: Colors.white.withValues(alpha: 0.9))),
                Container(
                  width: 9,
                  height: 9,
                  decoration: const BoxDecoration(color: Color(0xFF69F0AE), shape: BoxShape.circle),
                ),
                const SizedBox(width: 4),
                Text(waba.quality, style: AppText.poppins(size: 12, weight: FontWeight.w800, color: Colors.white)),
                const SizedBox(width: 14),
                Container(width: 1, height: 14, color: Colors.white.withValues(alpha: 0.4)),
                const SizedBox(width: 14),
                const Icon(Icons.forum_outlined, size: 16, color: Colors.white),
                const SizedBox(width: 6),
                Text(waba.tier, style: AppText.poppins(size: 12, weight: FontWeight.w700, color: Colors.white)),
              ],
            ),
          ),
        );
      },
    );
  }

  // ==========================================
  // TAB 0: FLOWS LIST VIEW
  // ==========================================
  Widget _flowsView() {
    return AsyncView<List<WhatsAppFlowDto>>(
      future: _flowsFuture,
      onRetry: _reloadFlows,
      // Search and status filter, then the flows table.
      loading: const SkeletonView(
        padding: EdgeInsets.fromLTRB(16, 16, 16, 24),
        children: [
          Row(children: [
            Expanded(child: SkeletonBox(height: 46, radius: 14)),
            SizedBox(width: 8),
            SkeletonBox(width: 130, height: 34, radius: 999),
          ]),
          SizedBox(height: 12),
          SkeletonTable(rows: 8, columns: 4, padding: EdgeInsets.zero),
        ],
      ),
      builder: (flows) {
        // Smooth client-side search filtering without triggering loading spinners on every keypress
        final filteredFlows = flows.where((flow) {
          if (_flowsQuery.trim().isNotEmpty) {
            final q = _flowsQuery.trim().toLowerCase();
            return flow.name.toLowerCase().contains(q) || flow.id.toLowerCase().contains(q);
          }
          return true;
        }).toList();

        final totalCount = filteredFlows.length;
        final totalPages = (totalCount / _itemsPerPage).ceil().clamp(1, 999);
        if (_flowsCurrentPage > totalPages) _flowsCurrentPage = totalPages;

        final startIndex = (_flowsCurrentPage - 1) * _itemsPerPage;
        final endIndex = (startIndex + _itemsPerPage).clamp(0, totalCount);
        final pageFlows = filteredFlows.sublist(startIndex.clamp(0, totalCount), endIndex);

        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
          children: [
            // Search box and the status filter chip.
            Row(
              children: [
                Expanded(
                  child: ProtoSearchBox(
                    controller: _flowsSearchCtrl,
                    hint: 'Search here',
                    onChanged: (val) {
                      setState(() {
                        _flowsQuery = val;
                        _flowsCurrentPage = 1;
                      });
                    },
                  ),
                ),
                const SizedBox(width: 8),
                _statusFilterDropdown(),
              ],
            ),
            const SizedBox(height: 12),

            // The flows table (`.card.scrollx > .tbl`).
            _ProtoTable(
              minWidth: 520,
              tightFirst: true,
              headers: const ['S.No', 'Flow name', 'Status', 'Responses'],
              rows: [
                for (final flow in pageFlows)
                  [
                    Text('${flow.sNo}', style: _cellText),
                    Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                      Text(flow.name, style: _mono(11.5, weight: FontWeight.w700)),
                      if (flow.id.isNotEmpty && !flow.id.startsWith('flow_'))
                        Text(flow.id, style: ProtoText.t3()),
                    ]),
                    _statusPill(flow.status),
                    GestureDetector(
                      onTap: () => _openResponsesForFlow(flow),
                      child: Text(
                        'show responses',
                        style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: AppColors.evaGreenDark)
                            .copyWith(decoration: TextDecoration.underline, decorationColor: AppColors.evaGreenDark),
                      ),
                    ),
                  ],
              ],
              // No Action column in the app: publishing and deleting flows happen on the web.
            ),
            const SizedBox(height: 12),

            // Pagination Controls
            _paginationBar(
              currentPage: _flowsCurrentPage,
              totalPages: totalPages,
              totalItems: totalCount,
              onPageChanged: (page) => setState(() => _flowsCurrentPage = page),
            ),
          ],
        );
      },
    );
  }

  Widget _flowCardItem(WhatsAppFlowDto flow) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.line),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppColors.evaGreen.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text('#${flow.sNo}', style: AppText.poppins(size: 12, weight: FontWeight.w800, color: AppColors.evaGreenDeep)),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    flow.name,
                    style: AppText.poppins(size: 14.5, weight: FontWeight.w700, color: AppColors.ink),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 6),
                // Status Color Segregation Badge in Top Right Corner!
                _statusPill(flow.status),
                _flowActionMenu(flow),
              ],
            ),
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 10),
              child: Divider(height: 1, color: AppColors.line),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    const Icon(Icons.forum_outlined, size: 16, color: AppColors.ink3),
                    const SizedBox(width: 6),
                    Text('Responses: ', style: AppText.poppins(size: 12.5, weight: FontWeight.w500, color: AppColors.ink3)),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: AppColors.line),
                      ),
                      child: Text('${flow.responsesCount}', style: AppText.poppins(size: 12, weight: FontWeight.w800, color: AppColors.ink)),
                    ),
                  ],
                ),
                InkWell(
                  onTap: () => _openResponsesForFlow(flow),
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: AppColors.evaGreen.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: AppColors.evaGreen.withValues(alpha: 0.3)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('show responses', style: AppText.poppins(size: 12.5, weight: FontWeight.w700, color: AppColors.evaGreenDeep)),
                        const SizedBox(width: 4),
                        const Icon(Icons.arrow_forward_rounded, size: 14, color: AppColors.evaGreenDeep),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _statusFilterDropdown() {
    final statusLabel = switch (_selectedStatus) {
      'DRAFT' => 'DRAFT',
      'PUBLISHED' => 'PUBLISHED',
      'DEPRECATED' => 'DEPRECATED',
      _ => 'Select Status',
    };
    final active = statusLabel != 'Select Status';

    PopupMenuItem<String> item(String value, String label, bool checked) => PopupMenuItem<String>(
          value: value,
          height: 44,
          child: Row(
            children: [
              Expanded(child: Text(label, style: AppText.sans(size: 13.5, weight: FontWeight.w600, color: AppColors.ink))),
              if (checked) const Icon(Icons.check_rounded, size: 16, color: AppColors.evaGreen),
            ],
          ),
        );

    return PopupMenuButton<String>(
      position: PopupMenuPosition.under,
      offset: const Offset(0, 6),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      color: Colors.white,
      surfaceTintColor: Colors.transparent,
      elevation: 10,
      shadowColor: const Color(0x5509180E),
      constraints: const BoxConstraints(minWidth: 200),
      onSelected: (val) {
        setState(() {
          _selectedStatus = val;
          _flowsCurrentPage = 1;
        });
        _reloadFlows();
      },
      itemBuilder: (context) => [
        item('all', 'Select Status', _selectedStatus == 'all' || _selectedStatus == null),
        item('DRAFT', 'DRAFT', _selectedStatus == 'DRAFT'),
        item('PUBLISHED', 'PUBLISHED', _selectedStatus == 'PUBLISHED'),
        item('DEPRECATED', 'DEPRECATED', _selectedStatus == 'DEPRECATED'),
      ],
      // `.chip`: white pill, green gradient once a status is picked.
      child: IgnorePointer(
        child: ProtoChip(
          label: statusLabel,
          selected: active,
          trailing: Icon(Icons.keyboard_arrow_down_rounded, size: 16, color: active ? Colors.white : AppColors.ink2),
        ),
      ),
    );
  }

  /// `.pill` in the flows colours: green Published, amber Draft, grey Deprecated.
  Widget _statusPill(String status) {
    final (Color, Color) pal = switch (status.toUpperCase()) {
      'PUBLISHED' => (const Color(0xFFE8F8EE), const Color(0xFF1BA950)),
      'DRAFT' => (const Color(0xFFFFF5E6), const Color(0xFFB36B00)),
      _ => (const Color(0xFFEFEFEF), const Color(0xFF5E5E5E)),
    };
    return ProtoPill(status.toUpperCase(), pal: pal);
  }

  static TextStyle get _cellText => AppText.sans(size: 12, weight: FontWeight.w500, color: AppColors.ink);

  static TextStyle _mono(double size, {FontWeight weight = FontWeight.w400, Color color = AppColors.ink}) =>
      TextStyle(fontFamily: 'SpaceMono', fontSize: size, fontWeight: weight, color: color);

  Widget _flowActionMenu(WhatsAppFlowDto flow) {
    return PopupMenuButton<String>(
      icon: const Icon(Icons.more_vert_rounded, size: 20, color: AppColors.ink3),
      onSelected: (val) async {
        final repo = AppScope.of(context).whatsappFlows;
        try {
          if (val == 'publish') {
            await repo.updateFlowStatus(flow.id, 'PUBLISHED');
            if (mounted) appToast(context, 'Flow "${flow.name}" status updated to PUBLISHED', isSuccess: true);
            _reloadFlows();
          } else if (val == 'copy') {
            if (mounted) appToast(context, 'Flow "${flow.name}" copied successfully', isSuccess: true);
            _reloadFlows();
          } else if (val == 'deprecate') {
            await repo.updateFlowStatus(flow.id, 'DEPRECATED');
            if (mounted) appToast(context, 'Flow "${flow.name}" status updated to DEPRECATED', isSuccess: true);
            _reloadFlows();
          } else if (val == 'delete') {
            await repo.deleteFlow(flow.id);
            if (mounted) appToast(context, 'Flow "${flow.name}" deleted', isSuccess: true);
            _reloadFlows();
          }
        } catch (e) {
          if (mounted) appToast(context, e.toString().replaceFirst('Exception: ', ''), isError: true);
        }
      },
      itemBuilder: (ctx) {
        if (flow.status == 'DRAFT') {
          return [
            PopupMenuItem(
              value: 'publish',
              child: Row(
                children: [
                  const Icon(Icons.publish_rounded, size: 16, color: AppColors.evaGreenDeep),
                  const SizedBox(width: 8),
                  Text('Publish', style: AppText.poppins(size: 13, weight: FontWeight.w600, color: AppColors.ink)),
                ],
              ),
            ),
            PopupMenuItem(
              value: 'delete',
              child: Row(
                children: [
                  const Icon(Icons.delete_outline_rounded, size: 16, color: AppColors.danger),
                  const SizedBox(width: 8),
                  Text('Delete', style: AppText.poppins(size: 13, weight: FontWeight.w600, color: AppColors.danger)),
                ],
              ),
            ),
          ];
        } else if (flow.status == 'PUBLISHED') {
          return [
            PopupMenuItem(
              value: 'copy',
              child: Row(
                children: [
                  const Icon(Icons.copy_rounded, size: 16, color: AppColors.ink2),
                  const SizedBox(width: 8),
                  Text('Copy', style: AppText.poppins(size: 13, weight: FontWeight.w600, color: AppColors.ink)),
                ],
              ),
            ),
            PopupMenuItem(
              value: 'deprecate',
              child: Row(
                children: [
                  const Icon(Icons.delete_outline_rounded, size: 16, color: AppColors.danger),
                  const SizedBox(width: 8),
                  Text('Deprecate', style: AppText.poppins(size: 13, weight: FontWeight.w600, color: AppColors.danger)),
                ],
              ),
            ),
          ];
        } else {
          // DEPRECATED or other status
          return [
            PopupMenuItem(
              value: 'copy',
              child: Row(
                children: [
                  const Icon(Icons.copy_rounded, size: 16, color: AppColors.ink2),
                  const SizedBox(width: 8),
                  Text('Copy', style: AppText.poppins(size: 13, weight: FontWeight.w600, color: AppColors.ink)),
                ],
              ),
            ),
            PopupMenuItem(
              value: 'delete',
              child: Row(
                children: [
                  const Icon(Icons.delete_outline_rounded, size: 16, color: AppColors.danger),
                  const SizedBox(width: 8),
                  Text('Delete', style: AppText.poppins(size: 13, weight: FontWeight.w600, color: AppColors.danger)),
                ],
              ),
            ),
          ];
        }
      },
    );
  }

  // ==========================================
  // TAB 1: RESPONSES VIEW (ALL & PER FLOW)
  // ==========================================
  Widget _responsesView() {
    return AsyncView<List<WhatsAppFlowResponseDto>>(
      future: _responsesFuture,
      onRetry: _reloadResponses,
      // Title and search box, then the responses table.
      loading: const SkeletonView(
        padding: EdgeInsets.fromLTRB(16, 16, 16, 24),
        children: [
          SkeletonBox(width: 140, height: 16),
          SizedBox(height: 12),
          SkeletonBox(height: 46, radius: 14),
          SizedBox(height: 12),
          SkeletonTable(rows: 8, columns: 4, padding: EdgeInsets.zero),
        ],
      ),
      builder: (responses) {
        // Smooth client-side search filtering without triggering loading spinners on every keypress
        final filteredResponses = responses.where((r) {
          if (_responsesQuery.trim().isNotEmpty) {
            final q = _responsesQuery.trim().toLowerCase();
            final matchesUser = r.userNumber.toLowerCase().contains(q);
            final matchesFlow = r.flowName.toLowerCase().contains(q);
            final matchesName = r.name?.toLowerCase().contains(q) ?? false;
            final matchesData = r.responseData.values.any((v) => v.toString().toLowerCase().contains(q));
            return matchesUser || matchesFlow || matchesName || matchesData;
          }
          return true;
        }).toList();

        final totalCount = filteredResponses.length;
        final totalPages = (totalCount / _itemsPerPage).ceil().clamp(1, 999);
        if (_responsesCurrentPage > totalPages) _responsesCurrentPage = totalPages;

        final startIndex = (_responsesCurrentPage - 1) * _itemsPerPage;
        final endIndex = (startIndex + _itemsPerPage).clamp(0, totalCount);
        final pageResponses = filteredResponses.sublist(startIndex.clamp(0, totalCount), endIndex);

        final isFlowSpecific = _activeFlowForResponses != null;

        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
          children: [
            // Sub-header for Flow Specific View
            if (isFlowSpecific) ...[
              Row(
                children: [
                  ProtoChip(
                    label: 'All Flows',
                    icon: Icons.arrow_back_rounded,
                    onTap: _clearActiveFlowResponses,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _activeFlowForResponses!.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: ProtoText.h2(17),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
            ],

            // Top header: title, then the search box (and Download for one flow)
            if (!isFlowSpecific) ...[
              Text('All Responses', style: ProtoText.h2(17)),
              const SizedBox(height: 12),
            ],
            Row(
              children: [
                Expanded(
                  child: ProtoSearchBox(
                    controller: _responsesSearchCtrl,
                    hint: isFlowSpecific ? 'Search responses..' : 'Search responses...',
                    onChanged: (val) {
                      setState(() {
                        _responsesQuery = val;
                        _responsesCurrentPage = 1;
                      });
                    },
                  ),
                ),
                if (isFlowSpecific) ...[
                  const SizedBox(width: 8),
                  // Download button
                  ProtoButton(
                    'Download',
                    icon: Icons.file_download_outlined,
                    small: true,
                    onTap: () => _downloadResponsesAsCsv(
                      _activeFlowForResponses!.name,
                      filteredResponses,
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 12),

            // Responses View (Empty state or Table View)
            if (responses.isEmpty)
              const ProtoEmptyState(
                icon: Icons.inbox_outlined,
                title: 'No Response to Show',
                subtitle: 'No data is available for the selected flow. Please check back later or adjust your selection.',
              )
            else
              isFlowSpecific
                  ? _buildDynamicFlowDataTable(pageResponses)
                  : _buildAllResponsesTable(pageResponses, startIndex),
            const SizedBox(height: 12),

            // Pagination Controls
            _paginationBar(
              currentPage: _responsesCurrentPage,
              totalPages: totalPages,
              totalItems: totalCount,
              onPageChanged: (page) => setState(() => _responsesCurrentPage = page),
            ),
          ],
        );
      },
    );
  }

  Widget _responseCardItem(WhatsAppFlowResponseDto response, bool isFlowSpecific) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.line),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          onTap: () => _showResponseDetailsModal(response),
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: AppColors.evaGreen.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        response.flowName,
                        style: AppText.poppins(size: 12, weight: FontWeight.w800, color: AppColors.evaGreenDeep),
                      ),
                    ),
                    Row(
                      children: [
                        const Icon(Icons.access_time_rounded, size: 13, color: AppColors.ink3),
                        const SizedBox(width: 4),
                        Text(
                          response.responseTime,
                          style: AppText.poppins(
                            size: 12,
                            weight: FontWeight.w600,
                            color: response.responseTime.contains('No') ? AppColors.danger : AppColors.ink3,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Container(
                      width: 32,
                      height: 32,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        shape: BoxShape.circle,
                        border: Border.all(color: AppColors.line),
                      ),
                      child: const Icon(Icons.person_outline_rounded, size: 16, color: AppColors.evaGreenDeep),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(response.userNumber, style: AppText.poppins(size: 14, weight: FontWeight.w800, color: AppColors.ink)),
                    ),
                    const Icon(Icons.chevron_right_rounded, size: 20, color: AppColors.evaGreen),
                  ],
                ),
                if (response.responseData.isNotEmpty) ...[
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Divider(height: 1, color: AppColors.line),
                  ),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppColors.line.withValues(alpha: 0.6)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: response.responseData.entries.map((entry) {
                        final valStr = '${entry.value}';
                        final isPhoto = entry.key.toLowerCase().contains('photo') || valStr.startsWith('View');
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                flex: 4,
                                child: Text(
                                  '${entry.key}:',
                                  style: AppText.poppins(size: 12, weight: FontWeight.w700, color: AppColors.ink2),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                flex: 5,
                                child: isPhoto
                                    ? Text(
                                        valStr,
                                        style: AppText.poppins(size: 12.5, weight: FontWeight.w700, color: AppColors.evaGreen)
                                            .copyWith(decoration: TextDecoration.underline),
                                      )
                                    : Text(
                                        valStr,
                                        style: AppText.poppins(size: 12.5, weight: FontWeight.w600, color: AppColors.ink),
                                      ),
                              ),
                            ],
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
  // ==========================================
  // CSV DOWNLOAD
  // ==========================================
  Future<void> _downloadResponsesAsCsv(String flowName, List<WhatsAppFlowResponseDto> responses) async {
    try {
      // Collect all unique column keys
      final List<String> keys = [];
      for (final r in responses) {
        Map<String, dynamic> data = Map<String, dynamic>.from(r.responseData);
        // Unpack nested response
        if (data.containsKey('response') && data['response'] is Map) {
          data = Map<String, dynamic>.from((data['response'] as Map).map((k, v) => MapEntry(k.toString(), v)));
        }
        for (final k in data.keys) {
          if (!keys.contains(k)) keys.add(k);
        }
      }
      if (keys.isEmpty) keys.addAll(['userNumber', 'flowName', 'responseTime']);

      // Ensure userNumber first, Response Time last
      if (keys.contains('userNumber')) { keys.remove('userNumber'); keys.insert(0, 'userNumber'); }
      if (keys.contains('Response Time')) { keys.remove('Response Time'); keys.add('Response Time'); }

      // Build CSV content
      String escapeCsv(String s) => '"${s.replaceAll('"', '""')}"';
      final buffer = StringBuffer();
      buffer.writeln(keys.map(escapeCsv).join(','));
      for (final r in responses) {
        Map<String, dynamic> data = Map<String, dynamic>.from(r.responseData);
        if (data.containsKey('response') && data['response'] is Map) {
          data = Map<String, dynamic>.from((data['response'] as Map).map((k, v) => MapEntry(k.toString(), v)));
        }
        buffer.writeln(keys.map((k) {
          final val = data[k]?.toString() ?? (k == 'userNumber' ? r.userNumber : k == 'responseTime' ? r.responseTime : '');
          return escapeCsv(val);
        }).join(','));
      }

      final safeFlowName = flowName.replaceAll(RegExp(r'[^\w\s-]'), '_').replaceAll(' ', '_');
      final defaultFileName = '${safeFlowName}_responses.csv';
      final Uint8List csvBytes = Uint8List.fromList(utf8.encode(buffer.toString()));

      String? savePath;

      // 1. Open native system Save File / File Picker dialog to let user choose device save location
      try {
        savePath = await FilePicker.platform.saveFile(
          dialogTitle: 'Select location to save responses CSV',
          fileName: defaultFileName,
          type: FileType.custom,
          allowedExtensions: ['csv'],
          bytes: csvBytes,
        );
      } catch (_) {}

      // 2. If saveFile returned null or is unsupported on mobile platform, try Directory Picker
      if (savePath == null) {
        try {
          final selectedDir = await FilePicker.platform.getDirectoryPath(
            dialogTitle: 'Select folder to save CSV',
          );
          if (selectedDir != null && selectedDir.isNotEmpty) {
            savePath = '$selectedDir/$defaultFileName';
            final file = File(savePath);
            await file.writeAsBytes(csvBytes);
          }
        } catch (_) {}
      } else {
        final file = File(savePath);
        if (!file.existsSync() || file.lengthSync() == 0) {
          await file.writeAsBytes(csvBytes);
        }
      }

      // 3. Direct Fallback to Downloads folder if picker was cancelled or unavailable
      if (savePath == null) {
        Directory? dir;
        if (Platform.isAndroid) {
          dir = Directory('/storage/emulated/0/Download');
          if (!dir.existsSync()) dir = await getExternalStorageDirectory();
        } else if (Platform.isIOS || Platform.isMacOS) {
          dir = await getApplicationDocumentsDirectory();
        } else {
          dir = await getDownloadsDirectory() ?? await getApplicationDocumentsDirectory();
        }
        if (dir != null) {
          final timestamp = DateTime.now().toIso8601String().replaceAll(RegExp(r'[:\-.]'), '_').substring(0, 19);
          savePath = '${dir.path}/${safeFlowName}_responses_$timestamp.csv';
          final file = File(savePath);
          await file.writeAsBytes(csvBytes);
        }
      }

      if (savePath != null && savePath.isNotEmpty && mounted) {
        final fileNameOnly = savePath.split(RegExp(r'[/\\]')).last;
        appToast(context, 'Saved responses CSV: $fileNameOnly', isSuccess: true);
      }
    } catch (e) {
      if (mounted) appToast(context, 'Download failed: $e', isSuccess: false);
    }
  }

  Widget _buildAllResponsesTable(List<WhatsAppFlowResponseDto> responses, int startIndex) {
    return _ProtoTable(
      minWidth: 560,
      zebra: true,
      tightFirst: true,
      tightLast: true,
      headers: const ['S.No', 'User Number', 'Flow Name', 'Response Time', 'Action'],
      rows: [
        for (final entry in responses.asMap().entries)
          [
            Text('${startIndex + entry.key + 1}', style: _cellText),
            Text(entry.value.userNumber.isNotEmpty ? entry.value.userNumber : '—', style: AppText.sans(size: 12, weight: FontWeight.w700, color: AppColors.ink)),
            Text(entry.value.flowName.isNotEmpty ? entry.value.flowName : '—', style: _mono(11)),
            Text(entry.value.responseTime.isNotEmpty ? entry.value.responseTime : '—', style: _cellText),
            Tooltip(
              message: 'View Responses',
              child: GestureDetector(
                onTap: () => _showResponseDetailsModal(entry.value),
                child: Container(
                  width: 32,
                  height: 32,
                  alignment: Alignment.center,
                  decoration: const BoxDecoration(color: AppColors.evaGreen50, shape: BoxShape.circle),
                  child: const Icon(Icons.remove_red_eye_outlined, size: 16, color: AppColors.evaGreen),
                ),
              ),
            ),
          ],
      ],
    );
  }

  Widget _buildDynamicFlowDataTable(List<WhatsAppFlowResponseDto> responses) {
    final List<Map<String, dynamic>> processedDataList = responses.map((r) {
      Map<String, dynamic> data = Map<String, dynamic>.from(r.responseData);
      if (data.containsKey('response') && data['response'] != null) {
        final respObj = data['response'];
        if (respObj is Map) {
          data = Map<String, dynamic>.from(respObj.map((k, v) => MapEntry(k.toString(), v)));
        } else if (respObj is String && respObj.trim().startsWith('{')) {
          try {
            final decoded = jsonDecode(respObj);
            if (decoded is Map) {
              data = Map<String, dynamic>.from(decoded.map((k, v) => MapEntry(k.toString(), v)));
            }
          } catch (_) {}
        }
      }
      if (!data.containsKey('userNumber') && r.userNumber.isNotEmpty) {
        data['userNumber'] = r.userNumber;
      }
      if (!data.containsKey('Response Time') && r.responseTime.isNotEmpty) {
        data['Response Time'] = r.responseTime;
      }
      return data;
    }).toList();

    final List<String> dynamicKeys = [];
    for (var data in processedDataList) {
      for (var k in data.keys) {
        if (k != 'id' && k != '_id' && k != 'sNo' && k != 's_no' && k != 'flowName' && k != 'flow_name' && !dynamicKeys.contains(k)) {
          dynamicKeys.add(k);
        }
      }
    }
    if (dynamicKeys.isEmpty) {
      dynamicKeys.addAll(['userNumber', 'Flow Name', 'name', 'Address', 'Contact number', 'Response Time']);
    } else {
      if (dynamicKeys.contains('userNumber')) {
        dynamicKeys.remove('userNumber');
        dynamicKeys.insert(0, 'userNumber');
      }
      if (!dynamicKeys.contains('Flow Name') && !dynamicKeys.contains('flowName')) {
        dynamicKeys.insert(1, 'Flow Name');
      }
      if (dynamicKeys.contains('Response Time')) {
        dynamicKeys.remove('Response Time');
        dynamicKeys.add('Response Time');
      }
    }

    return _ProtoTable(
      minWidth: 300.0 + dynamicKeys.length * 110,
      headers: [for (final k in dynamicKeys) k == 'userNumber' ? 'User Number' : (k == 'flowName' ? 'Flow Name' : k)],
      onRowTap: [for (final r in responses) () => _showResponseDetailsModal(r)],
      rows: [
        for (final entry in responses.asMap().entries)
          [
            for (final k in dynamicKeys)
              () {
                final r = entry.value;
                final data = processedDataList[entry.key];
                final val = (k == 'Flow Name' || k == 'flowName')
                    ? r.flowName
                    : (k == 'userNumber' ? r.userNumber : (data[k] ?? r.responseData[k] ?? '—'));
                final valStr = '$val';
                final isUrl = valStr.startsWith('http://') || valStr.startsWith('https://');
                final isPhoto = k.toLowerCase().contains('photo') || isUrl;
                if (isPhoto && valStr != '-' && valStr != '—') {
                  return GestureDetector(
                    onTap: () async {
                      final uri = Uri.tryParse(valStr);
                      if (uri != null && await canLaunchUrl(uri)) {
                        await launchUrl(uri, mode: LaunchMode.externalApplication);
                      }
                    },
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.link_rounded, size: 14, color: AppColors.evaGreenDark),
                        const SizedBox(width: 4),
                        Text(
                          isUrl ? 'View 1' : valStr,
                          style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: AppColors.evaGreenDark),
                        ),
                      ],
                    ),
                  );
                }
                if (k == 'Flow Name' || k == 'flowName') return Text(valStr, style: _mono(11));
                return Text(
                  valStr,
                  style: AppText.sans(
                    size: 12,
                    weight: k == 'userNumber' ? FontWeight.w700 : FontWeight.w500,
                    color: AppColors.ink,
                  ),
                );
              }(),
          ],
      ],
    );
  }

  // ==========================================
  // PAGINATION COMPONENT
  // ==========================================
  /// The prototype's number pager: arrows, page squares (the current one
  /// ink-filled) and the "10 / page" chip.
  Widget _paginationBar({
    required int currentPage,
    required int totalPages,
    required int totalItems,
    required ValueChanged<int> onPageChanged,
  }) {
    List<int> pagesToDisplay = [];
    if (totalPages <= 7) {
      pagesToDisplay = List.generate(totalPages, (i) => i + 1);
    } else {
      if (currentPage <= 4) {
        pagesToDisplay = [1, 2, 3, 4, 5];
      } else if (currentPage >= totalPages - 3) {
        pagesToDisplay = [totalPages - 4, totalPages - 3, totalPages - 2, totalPages - 1, totalPages];
      } else {
        pagesToDisplay = [currentPage - 2, currentPage - 1, currentPage, currentPage + 1, currentPage + 2];
      }
    }

    final bool showFirstEllipsis = pagesToDisplay.first > 1;
    final bool showLastEllipsis = pagesToDisplay.last < totalPages;

    Widget arrow(IconData icon, VoidCallback? onTap) => Opacity(
          opacity: onTap == null ? 0.35 : 1,
          child: IconButton(
            onPressed: onTap,
            icon: Icon(icon, size: 16, color: AppColors.ink3),
            disabledColor: AppColors.ink3,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 36, height: 36),
            style: IconButton.styleFrom(shape: const CircleBorder()),
          ),
        );
    Widget dots() => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text('...', style: AppText.sans(size: 13, weight: FontWeight.w600, color: AppColors.ink3)),
        );

    return Center(
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            arrow(Icons.arrow_back_rounded, currentPage > 1 ? () => onPageChanged(currentPage - 1) : null),
            if (showFirstEllipsis) ...[
              _pageButton(page: 1, isSelected: currentPage == 1, onPageChanged: onPageChanged),
              if (pagesToDisplay.first > 2) dots(),
            ],
            for (final p in pagesToDisplay)
              _pageButton(page: p, isSelected: currentPage == p, onPageChanged: onPageChanged),
            if (showLastEllipsis) ...[
              if (pagesToDisplay.last < totalPages - 1) dots(),
              _pageButton(page: totalPages, isSelected: currentPage == totalPages, onPageChanged: onPageChanged),
            ],
            arrow(Icons.chevron_right_rounded, currentPage < totalPages ? () => onPageChanged(currentPage + 1) : null),
            const SizedBox(width: 10),
            Container(
              height: 30,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: AppColors.line),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('10 / page', style: AppText.sans(size: 12.5, weight: FontWeight.w600, color: AppColors.ink2)),
                  const SizedBox(width: 6),
                  const Icon(Icons.keyboard_arrow_down_rounded, size: 14, color: AppColors.ink2),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// `.pgnum`: a 32px rounded square; the current page is ink-filled.
  Widget _pageButton({required int page, required bool isSelected, required ValueChanged<int> onPageChanged}) {
    return GestureDetector(
      onTap: () => onPageChanged(page),
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 2),
        constraints: const BoxConstraints(minWidth: 32),
        height: 32,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: isSelected ? AppColors.ink : AppColors.surface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: isSelected ? AppColors.ink : AppColors.line),
        ),
        child: Text(
          '$page',
          style: AppText.sans(size: 12, weight: FontWeight.w700, color: isSelected ? Colors.white : AppColors.ink),
        ),
      ),
    );
  }

  // ==========================================
  // RESPONSE DETAILS MODAL / BOTTOM SHEET
  // ==========================================

  /// One row of the Response Details table: a narrow S.No column, and Field
  /// and Value sharing the rest of the width (Value gets more).
  Widget _responseRow({required Widget sno, required Widget field, required Widget value, Color? color}) {
    return Container(
      color: color,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 34, child: sno),
          const SizedBox(width: 6),
          Expanded(flex: 2, child: field),
          const SizedBox(width: 6),
          Expanded(flex: 4, child: value),
        ],
      ),
    );
  }

  void _showResponseDetailsModal(WhatsAppFlowResponseDto response) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return _ProtoSheet(
          title: 'Response Details',
          maxHeightFactor: 0.85,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Flow and user, on a page-coloured card.
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.surface2,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: const Color(0xFFE9EFE6)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _infoLine(Icons.check_circle_outline_rounded, 'Flow Name: ', response.flowName),
                    const SizedBox(height: 4),
                    _infoLine(Icons.person_outline_rounded, 'User: ', response.userNumber),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              // Full-width table: the header stays put while the answers
              // scroll, and long answers wrap instead of being cut off.
              Flexible(
                child: Container(
                  width: double.infinity,
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: const Color(0xFFE9EFE6)),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _responseRow(
                        sno: Text('S.No', style: _headText),
                        field: Text('Field', style: _headText),
                        value: Text('Value', style: _headText),
                      ),
                      const Divider(height: 1, thickness: 1, color: AppColors.line),
                      if (response.responseData.isEmpty)
                        const ProtoEmptyState(icon: Icons.inbox_outlined, title: 'No answers in this response.')
                      else
                        Flexible(
                          child: ListView.separated(
                            shrinkWrap: true,
                            padding: EdgeInsets.zero,
                            itemCount: response.responseData.length,
                            separatorBuilder: (_, _) => const Divider(height: 1, thickness: 1, color: AppColors.line2),
                            itemBuilder: (_, i) {
                              final entry = response.responseData.entries.elementAt(i);
                              final valStr = '${entry.value}';
                              final isUrl = valStr.startsWith('http://') || valStr.startsWith('https://');
                              return _responseRow(
                                sno: Text('${i + 1}', style: _cellText),
                                field: Text(entry.key, style: AppText.sans(size: 12, weight: FontWeight.w700, color: AppColors.ink)),
                                value: isUrl
                                    ? GestureDetector(
                                        onTap: () async {
                                          final uri = Uri.tryParse(valStr);
                                          if (uri != null && await canLaunchUrl(uri)) {
                                            await launchUrl(uri, mode: LaunchMode.externalApplication);
                                          }
                                        },
                                        child: Text.rich(
                                          TextSpan(children: [
                                            const WidgetSpan(
                                              alignment: PlaceholderAlignment.middle,
                                              child: Padding(
                                                padding: EdgeInsets.only(right: 4),
                                                child: Icon(Icons.link_rounded, size: 14, color: AppColors.evaGreenDark),
                                              ),
                                            ),
                                            TextSpan(text: valStr),
                                          ]),
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: AppColors.evaGreenDark),
                                        ),
                                      )
                                    : Text(valStr, style: _cellText),
                              );
                            },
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

  static TextStyle get _headText => AppText.sans(size: 11, weight: FontWeight.w700, color: AppColors.ink3);

  /// `.t2` line with a small icon: "Flow Name: **appointment_flow**".
  Widget _infoLine(IconData icon, String label, String value) => Row(
        children: [
          Icon(icon, size: 14, color: AppColors.ink2),
          const SizedBox(width: 6),
          Expanded(
            child: Text.rich(
              TextSpan(children: [
                TextSpan(text: label),
                TextSpan(text: value, style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.ink)),
              ]),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.sans(size: 12.5, weight: FontWeight.w500, color: AppColors.ink2),
            ),
          ),
        ],
      );

  Widget _detailRow(String label, String value, {IconData? icon}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          if (icon != null) ...[
            Icon(icon, size: 16, color: AppColors.evaGreen),
            const SizedBox(width: 8),
          ],
          SizedBox(width: 120, child: Text(label, style: AppText.poppins(size: 12.5, weight: FontWeight.w600, color: AppColors.ink3))),
          Expanded(child: Text(value, style: AppText.poppins(size: 13, weight: FontWeight.w700, color: AppColors.ink))),
        ],
      ),
    );
  }

  // ==========================================
  // CREATE FLOW DIALOG
  // ==========================================
  void _openCreateFlowDialog() {
    final nameCtrl = TextEditingController();
    String selectedStatus = 'PUBLISHED';

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDlgState) {
            return AlertDialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
              title: Text('Create WhatsApp Flow', style: AppText.poppins(size: 18, weight: FontWeight.w800, color: AppColors.ink)),
              content: SizedBox(
                width: 340,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Flow Name', style: AppText.poppins(size: 13, weight: FontWeight.w700, color: AppColors.ink2)),
                    const SizedBox(height: 6),
                    TextField(
                      controller: nameCtrl,
                      decoration: InputDecoration(
                        hintText: 'e.g. appointment_flow_2',
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text('Status', style: AppText.poppins(size: 13, weight: FontWeight.w700, color: AppColors.ink2)),
                    const SizedBox(height: 6),
                    DropdownButtonFormField<String>(
                      value: selectedStatus,
                      decoration: InputDecoration(
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      items: const [
                        DropdownMenuItem(value: 'PUBLISHED', child: Text('PUBLISHED')),
                        DropdownMenuItem(value: 'DRAFT', child: Text('DRAFT')),
                      ],
                      onChanged: (val) {
                        if (val != null) setDlgState(() => selectedStatus = val);
                      },
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: Text('Cancel', style: AppText.poppins(size: 13.5, weight: FontWeight.w700, color: AppColors.ink2)),
                ),
                ElevatedButton(
                  onPressed: () async {
                    final name = nameCtrl.text.trim();
                    if (name.isEmpty) return;
                    Navigator.of(ctx).pop();

                    final repo = AppScope.of(context).whatsappFlows;
                    try {
                      await repo.createFlow(name: name, status: selectedStatus);
                      if (mounted) {
                        appToast(context, 'Successfully created WhatsApp Flow "$name"', isSuccess: true);
                        _reloadFlows();
                      }
                    } catch (e) {
                      if (mounted) appToast(context, 'Could not create flow: ${e.toString().replaceFirst('Exception: ', '')}', isError: true);
                    }
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.evaGreen,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  child: Text('Create Flow', style: AppText.poppins(size: 13.5, weight: FontWeight.w800, color: Colors.white)),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _showFlowJsonModal(WhatsAppFlowDto flow) {
    final sampleSchema = {
      "version": "3.0",
      "flow_name": flow.name,
      "status": flow.status,
      "screens": [
        {
          "id": "APPOINTMENT_FORM",
          "title": flow.name,
          "terminal": true,
          "layout": {
            "type": "SingleColumnLayout",
            "children": [
              {"type": "TextInput", "name": "userNumber", "label": "User Number", "required": true},
              {"type": "TextInput", "name": "name", "label": "Full Name", "required": true},
              {"type": "TextInput", "name": "Address", "label": "Address", "required": false},
              {"type": "TextInput", "name": "Contact number", "label": "Contact Number", "required": true},
              {"type": "Footer", "label": "Submit Response", "on-click-action": {"name": "complete"}}
            ]
          }
        }
      ]
    };

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Text('Flow Schema JSON (${flow.name})', style: AppText.poppins(size: 16, weight: FontWeight.w800, color: AppColors.ink)),
        content: Container(
          width: 360,
          constraints: const BoxConstraints(maxHeight: 300),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFF1E1E1E),
            borderRadius: BorderRadius.circular(10),
          ),
          child: SingleChildScrollView(
            child: SelectableText(
              const JsonEncoder.withIndent('  ').convert(sampleSchema),
              style: const TextStyle(fontFamily: 'monospace', fontSize: 11.5, color: Color(0xFF4EC9B0)),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text('Close', style: AppText.poppins(size: 13.5, weight: FontWeight.w700, color: AppColors.ink2)),
          ),
        ],
      ),
    );
  }
}

/// A bottom sheet in the new UI (`.bsheet`): white, 28px top corners, the
/// grab handle, the title with the close square, then [child].
/// [expand] makes it the full [maxHeightFactor] tall (for scrolling tables).
class _ProtoSheet extends StatelessWidget {
  final String title;
  final Widget child;
  final double maxHeightFactor;
  final bool expand;
  const _ProtoSheet({required this.title, required this.child, this.maxHeightFactor = 0.88, this.expand = false});

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final maxH = mq.size.height * maxHeightFactor;
    return Container(
      constraints: BoxConstraints(maxHeight: maxH),
      height: expand ? maxH : null,
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        boxShadow: [BoxShadow(color: Color(0x3309180E), blurRadius: 40, offset: Offset(0, -12))],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const ProtoSheetHandle(),
          ProtoSheetHeader(title),
          Flexible(
            child: Padding(
              // Clear of the phone's gesture bar / home indicator.
              padding: EdgeInsets.fromLTRB(20, 12, 20, 20 + mq.padding.bottom),
              child: child,
            ),
          ),
        ],
      ),
    );
  }
}

/// `.card.scrollx > .tbl`: a white card holding a hairline table with a
/// muted header row; it scrolls sideways when narrower than [minWidth].
class _ProtoTable extends StatelessWidget {
  final List<String> headers;
  final List<List<Widget>> rows;
  final double minWidth;
  final bool zebra;
  final List<VoidCallback?>? onRowTap;

  /// Keep the first column (S.No) to its content; the rest share the spare width.
  final bool tightFirst;
  /// Keep the last column (Action) to its content, so no empty space
  /// trails the table.
  final bool tightLast;
  const _ProtoTable({required this.headers, required this.rows, this.minWidth = 0, this.zebra = false, this.onRowTap, this.tightFirst = false, this.tightLast = false});

  @override
  Widget build(BuildContext context) {
    final head = AppText.sans(size: 11, weight: FontWeight.w700, color: AppColors.ink3);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFE9EFE6)),
        boxShadow: AppColors.shadowXs,
      ),
      child: LayoutBuilder(builder: (context, box) {
        final width = math.max(box.maxWidth, minWidth);
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: width),
            child: IntrinsicWidth(
              child: Table(
                defaultColumnWidth: const IntrinsicColumnWidth(flex: 1),
                columnWidths: {
                  if (tightFirst) 0: const IntrinsicColumnWidth(),
                  if (tightLast) headers.length - 1: const IntrinsicColumnWidth(),
                },
                defaultVerticalAlignment: TableCellVerticalAlignment.top,
                children: [
                  TableRow(
                    decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
                    children: [
                      for (final h in headers)
                        Padding(padding: const EdgeInsets.fromLTRB(6, 9, 6, 9), child: Text(h, maxLines: 1, softWrap: false, style: head)),
                    ],
                  ),
                  for (var i = 0; i < rows.length; i++)
                    TableRow(
                      decoration: BoxDecoration(
                        color: zebra && i.isOdd ? const Color(0xFFFBFDFC) : null,
                        border: i == rows.length - 1 ? null : const Border(bottom: BorderSide(color: AppColors.line2)),
                      ),
                      children: [
                        for (final cell in rows[i])
                          onRowTap != null && i < onRowTap!.length && onRowTap![i] != null
                              ? TableRowInkWell(onTap: onRowTap![i], child: _pad(cell))
                              : _pad(cell),
                      ],
                    ),
                ],
              ),
            ),
          ),
        );
      }),
    );
  }

  // Cells keep to one line (the table scrolls sideways instead).
  static Widget _pad(Widget cell) => Padding(
        padding: const EdgeInsets.fromLTRB(6, 10, 6, 10),
        child: Align(
          alignment: AlignmentDirectional.topStart,
          heightFactor: 1,
          child: DefaultTextStyle.merge(softWrap: false, child: cell),
        ),
      );
}
