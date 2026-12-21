import 'package:flutter/material.dart';

import '../api/app_scope.dart';
import '../api/dto.dart';
import '../api/lead_custom_fields.dart';
import '../data/models.dart' show LeadStatusX;
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../theme/app_typography.dart';
import '../widgets/common.dart';
import '../widgets/list_pager.dart';
import '../widgets/conversation_launch.dart';
import '../widgets/dashboard_sheets.dart' show appToast, kNotificationUnreadCount;
import '../widgets/leads_extra.dart';
import '../widgets/leads_sheets.dart';
import '../widgets/proto_ui.dart';
import '../widgets/skeleton.dart';
import 'catalog_orders_screen.dart' show saveExportFile;
import 'detail_screens.dart';

//// Shared back-header scaffold for detail screens: the new UI's green
/// header bar (back, title, actions) over the page background.
class _DetailScaffold extends StatelessWidget {
  final String title;
  final Widget body;
  final Widget? bottom;
  final List<Widget>? actions;
  const _DetailScaffold({
    required this.title,
    required this.body,
    this.bottom,
    this.actions,
  });

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    return AnnotatedRegion(
      value: AppTheme.statusLight,
      child: Scaffold(
        backgroundColor: AppColors.surface2,
        body: Column(
          children: [
            GreenHeaderBar(
              title: title,
              headerArt: HeaderArtKind.leads,
              overlap: false,
              leading: GlassIconButton(icon: Icons.arrow_back_rounded, tooltip: 'Back', onTap: () => Navigator.of(context).pop()),
              actions: actions ?? const [],
            ),
            Expanded(
              child: MediaQuery(
                data: mq.copyWith(padding: mq.padding.copyWith(top: 0)),
                child: body,
              ),
            ),
            if (bottom != null) bottom!,
          ],
        ),
      ),
    );
  }
}

/// `card()` with a heading and `kv()` rows (hairline between rows).
class _KvCard extends StatelessWidget {
  final String title;
  final List<(String, String?, Widget?)> rows;
  const _KvCard({required this.title, required this.rows});

  @override
  Widget build(BuildContext context) {
    return AppCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: AppText.display(size: 15, weight: FontWeight.w700, letterSpacing: -0.4, color: AppColors.ink)),
          const SizedBox(height: 4),
          for (var i = 0; i < rows.length; i++)
            ProtoKV(rows[i].$1, value: rows[i].$2, valueWidget: rows[i].$3, last: i == rows.length - 1),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Lead Details
// ---------------------------------------------------------------------------

/// Description History as the web downloads it: `S.No,Date & Time,Description`,
/// the time local as YYYY-MM-DD HH:mm:ss, the description quoted.
String descriptionHistoryCsv(List<Map<String, dynamic>> history) {
  String two(int n) => n.toString().padLeft(2, '0');
  String when(Map<String, dynamic> h) {
    final d = DateTime.tryParse(h['createdAt']?.toString() ?? '')?.toLocal();
    if (d == null) return (h['dateTime'] ?? '').toString();
    return '${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}:${two(d.second)}';
  }

  return [
    'S.No,Date & Time,Description',
    for (var i = 0; i < history.length; i++)
      '${i + 1},${when(history[i])},"${(history[i]['description'] ?? '').toString().replaceAll('"', '""')}"',
  ].join('\n');
}

/// `Description_History_<lead name>.csv`, safe to use as a file name.
String descriptionHistoryFileName(String leadName) {
  final safe = leadName.trim().replaceAll(RegExp(r'[\\/:*?"<>|\r\n]+'), '_');
  return safe.isEmpty ? 'Description_History.csv' : 'Description_History_$safe.csv';
}

class LeadDetailScreen extends StatefulWidget {
  final LeadDto lead;
  const LeadDetailScreen({super.key, required this.lead});

  @override
  State<LeadDetailScreen> createState() => _LeadDetailScreenState();
}

class _LeadDetailScreenState extends State<LeadDetailScreen> {
  late LeadDto _currentLead;
  /// GET /lead-configuration leadFields — names the lead's custom fields.
  List<Map<String, dynamic>> _leadFields = const [];
  List<Map<String, dynamic>> _auditLogs = [];
  bool _loadingLogs = true;
  bool _isLoading = false;
  bool _openingChat = false;

  @override
  void initState() {
    super.initState();
    _currentLead = widget.lead;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _reloadLead();
      _loadLeadFields();
      _loadLogs();
      _markLeadNotificationsRead();
    });
  }

  Future<void> _markLeadNotificationsRead() async {
    try {
      final s = AppScope.of(context);
      final unread = await s.notifications.fetchNotifications(isRead: false, limit: 100);
      final leadId = _currentLead.id;
      final leadName = _currentLead.name.toLowerCase().trim();

      bool markedAny = false;
      for (final n in unread) {
        final d = n.data;
        final notifLeadId = (d['leadId'] ?? d['id'] ?? d['_id'] ?? '').toString();
        final matchesId = notifLeadId.isNotEmpty && notifLeadId == leadId;
        final matchesName = leadName.isNotEmpty &&
            (n.title.toLowerCase().contains(leadName) || n.body.toLowerCase().contains(leadName));
        final isLeadType = n.type.toLowerCase().contains('lead') || n.id.contains('lead');

        if (isLeadType && (matchesId || matchesName)) {
          await s.notifications.markAsRead(n.id);
          markedAny = true;
        }
      }

      if (markedAny && mounted) {
        final newCount = await s.notifications.fetchUnreadCount();
        kNotificationUnreadCount.value = newCount;
      }
    } catch (_) {}
  }

  Future<void> _reloadLead() async {
    try {
      final updated = await AppScope.of(context).leads.fetchLead(_currentLead.id);
      if (mounted) {
        setState(() {
          _currentLead = updated;
        });
      }
    } catch (_) {}
  }

  Future<void> _loadLeadFields() async {
    try {
      final fields = await AppScope.of(context).leads.fetchLeadFields();
      if (mounted) setState(() => _leadFields = fields);
    } catch (_) {}
  }

  Future<void> _downloadDescriptionHistory(List<Map<String, dynamic>> history) async {
    if (history.isEmpty) {
      appToast(context, 'No records available to download');
      return;
    }
    await saveExportFile(
      context: context,
      filename: descriptionHistoryFileName(_currentLead.name),
      content: descriptionHistoryCsv(history),
      savedLabel: 'Description history saved',
    );
  }

  Future<void> _loadLogs() async {
    try {
      final logs = await AppScope.of(context).leads.fetchAuditLogs(_currentLead.id);
      if (mounted) {
        setState(() {
          _auditLogs = logs;
          _loadingLogs = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _loadingLogs = false);
      }
    }
  }

  List<Map<String, dynamic>> _getDescriptionHistory() {
    final list = <Map<String, dynamic>>[];
    
    // 1. Collect all description updates from audit logs
    final descriptionUpdates = _auditLogs.where((log) {
      final meta = log['metadata'];
      return log['action'] == 'field_updated' && meta is Map && meta['field'] == 'description';
    }).map((log) {
      final meta = log['metadata'] as Map;
      return {
        'id': log['_id']?.toString() ?? '',
        'dateTime': _formatDateTime(log['createdAt']),
        'description': meta['newValue']?.toString() ?? '',
        'createdAt': log['createdAt']?.toString() ?? '',
        'type': 'update',
      };
    }).toList();

    // 2. Find earliest update to check for oldValue
    final sortedUpdates = List<Map<String, dynamic>>.from(descriptionUpdates);
    sortedUpdates.sort((a, b) {
      final ad = DateTime.tryParse(a['createdAt']?.toString() ?? '') ?? DateTime(0);
      final bd = DateTime.tryParse(b['createdAt']?.toString() ?? '') ?? DateTime(0);
      return ad.compareTo(bd);
    });

    final earliestUpdate = sortedUpdates.isNotEmpty ? sortedUpdates.first : null;
    if (earliestUpdate != null) {
      final firstAuditLog = _auditLogs.firstWhere(
        (log) => log['_id']?.toString() == earliestUpdate['id']?.toString(),
        orElse: () => <String, dynamic>{},
      );
      final meta = firstAuditLog['metadata'];
      final oldValue = (meta is Map ? meta['oldValue'] : null)?.toString();
      if (oldValue != null && oldValue.trim().isNotEmpty) {
        list.add({
          'id': 'initial-${_currentLead.id}',
          'dateTime': _formatDateTime(_currentLead.createdAt),
          'description': oldValue,
          'createdAt': _currentLead.createdAt?.toIso8601String() ?? '',
          'type': 'initial',
        });
      }
    }

    // 3. Fallback: if no oldValue found, use the lead's current description
    if (list.isEmpty && _currentLead.description.trim().isNotEmpty) {
      list.add({
        'id': 'initial-${_currentLead.id}',
        'dateTime': _formatDateTime(_currentLead.createdAt),
        'description': _currentLead.description,
        'createdAt': _currentLead.createdAt?.toIso8601String() ?? '',
        'type': 'initial',
      });
    }

    // 4. Add all updates
    list.addAll(descriptionUpdates);

    // 5. Sort by createdAt (oldest first)
    list.sort((a, b) {
      final ad = DateTime.tryParse(a['createdAt']?.toString() ?? '') ?? DateTime(0);
      final bd = DateTime.tryParse(b['createdAt']?.toString() ?? '') ?? DateTime(0);
      return ad.compareTo(bd);
    });

    return list;
  }

  String _formatDateTime(dynamic dtVal) {
    if (dtVal == null) return '—';
    try {
      // The server sends UTC ("…Z"); show it in the phone's time zone.
      final dt = (dtVal is DateTime ? dtVal : DateTime.parse(dtVal.toString())).toLocal();
      return '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')} ${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    } catch (_) {
      return dtVal.toString();
    }
  }

  bool _mobileMatches(String a, String b) {
    final da = a.replaceAll(RegExp(r'\D'), '');
    final db = b.replaceAll(RegExp(r'\D'), '');
    if (da.isEmpty || db.isEmpty) return false;
    final tailA = da.length > 10 ? da.substring(da.length - 10) : da;
    final tailB = db.length > 10 ? db.substring(db.length - 10) : db;
    return tailA == tailB;
  }

  /// Opens the shared WhatsApp conversation UI for this lead's number,
  /// matching the web "Access Chat" tab: looks the number up in the Live and
  /// History chat buckets first so the conversation screen shows the correct
  /// Intervene (live/ongoing) or Send Template (history/24h-expired) action.
  Future<void> _openAccessChat() async {
    final number = _currentLead.mobile.trim();
    if (number.isEmpty) {
      appToast(context, 'No mobile number available for this lead', isError: true);
      return;
    }
    final display = _currentLead.name.isEmpty ? number : _currentLead.name;

    setState(() => _openingChat = true);
    bool isHistory = false;
    try {
      final chat = AppScope.of(context).chat;
      final liveRooms = await chat.fetchRooms(filter: 'live', search: number);
      final inLive = liveRooms.any((r) => _mobileMatches(r.userNumber, number));
      if (!inLive) {
        final historyRooms = await chat.fetchHistoryRooms(search: number);
        isHistory = historyRooms.any((r) => _mobileMatches(r.userNumber, number));
      }
    } catch (_) {
      // If the lookup fails, fall back to live — ConversationScreen's own
      // 24h-window check still decides correctly off message history.
    }

    if (!mounted) return;
    setState(() => _openingChat = false);
    await openConversationByNumber(context, name: display, number: number, isHistory: isHistory);
  }

  @override
  Widget build(BuildContext context) {
    final display = _currentLead.name.isEmpty ? (_currentLead.mobile.isEmpty ? 'Unknown' : _currentLead.mobile) : _currentLead.name;
    final st = _currentLead.status;
    final customFields = leadCustomFieldValues(_leadFields, _currentLead.rawJson);
    final statusPill = ProtoPill(st.label.toUpperCase(), pal: (st.bg, st.fg), dot: true);
    return _DetailScaffold(
      title: 'Profile Details',
      actions: [
        _openingChat
            ? const SizedBox(width: 44, height: 44, child: Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))))
            : GlassIconButton(icon: Icons.chat_bubble_outline_rounded, tooltip: 'Access Chat', onTap: _openAccessChat),
      ],
      bottom: Container(
        decoration: const BoxDecoration(
          color: AppColors.surface,
          border: Border(top: BorderSide(color: AppColors.line2)),
        ),
        padding: EdgeInsets.fromLTRB(16, 12, 16, MediaQuery.of(context).padding.bottom + 18),
        child: Row(
          children: [
            Expanded(
              flex: 2,
              child: ProtoButton(
                'Convert as customer',
                busy: _isLoading,
                onTap: _isLoading ? null : () async {
                  final ok = await showDialog<bool>(
                    context: context,
                    builder: (ctx) => protoConfirmDialog(
                      title: 'Convert to Customer',
                      text: 'Are you sure you want to convert this lead to a customer? This will also remove the current agent assignment.',
                      cancelLabel: 'Cancel',
                      onCancel: () => Navigator.of(ctx).pop(false),
                      okLabel: 'Convert',
                      onOk: () => Navigator.of(ctx).pop(true),
                    ),
                  );
                  if (ok != true) return;
                  setState(() => _isLoading = true);
                  try {
                    await AppScope.of(context).leads.convertLead(_currentLead.id);
                    if (!mounted) return;
                    appToast(context, 'Converted to customer', isSuccess: true);
                    Navigator.of(context).pop(true);
                  } catch (e) {
                    if (!mounted) return;
                    appToast(context, e.toString().replaceFirst('Exception: ', ''), isError: true);
                  } finally {
                    if (mounted) setState(() => _isLoading = false);
                  }
                },
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: ProtoButton.outline(
                'Edit lead',
                onTap: () {
                  showLeadForm(
                    context,
                    lead: _currentLead,
                    companies: const [],
                    sources: const [],
                    agents: const [],
                  ).then((ok) {
                    if (ok == true) {
                      _reloadLead();
                      _loadLogs();
                    }
                  });
                },
              ),
            ),
          ],
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        children: [
          Row(
            children: [
              InitialsAvatar(initials: _initials(display), color: avatarColorFor(display), size: 52, radius: 26),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(display, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.display(size: 19, weight: FontWeight.w700, letterSpacing: -0.4, color: AppColors.ink)),
                    const SizedBox(height: 4),
                    // the prototype's pill spans the name column
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                      decoration: BoxDecoration(color: st.bg, borderRadius: BorderRadius.circular(999)),
                      child: Row(children: [
                        Container(width: 6, height: 6, decoration: BoxDecoration(color: st.fg, shape: BoxShape.circle)),
                        const SizedBox(width: 4),
                        Text(st.label.toUpperCase(), style: AppText.sans(size: 10.5, weight: FontWeight.w800, color: st.fg)),
                      ]),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Access Chat (same conversation UI as Chats: Intervene for live
          // chats, Send Template for history/expired ones)
          AppCard(
            padding: const EdgeInsets.all(14),
            onTap: _openingChat ? null : _openAccessChat,
            child: Row(
              children: [
                const ProtoTile(Icons.chat_bubble_outline_rounded, size: 38, pal: (AppColors.evaGreen50, AppColors.evaGreen)),
                const SizedBox(width: 10),
                Expanded(
                  child: Text('Access Chat', style: AppText.sans(size: 15, weight: FontWeight.w700, color: AppColors.ink)),
                ),
                if (_openingChat)
                  const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.evaGreen))
                else
                  const Icon(Icons.chevron_right_rounded, size: 18, color: AppColors.ink3),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // 1. Basic Information
          _KvCard(title: 'Basic Information', rows: [
            ('Name', _currentLead.name.isEmpty ? '—' : _currentLead.name, null),
            ('Mobile', _currentLead.mobile.isEmpty ? '—' : (_currentLead.countryCode.isNotEmpty ? '+${_currentLead.countryCode} ${_currentLead.mobile}' : _currentLead.mobile), null),
            if (_currentLead.company.isNotEmpty) ('Company', _currentLead.company, null),
            if (_currentLead.email.isNotEmpty) ('Email', _currentLead.email, null),
            if (_currentLead.website.isNotEmpty) ('Website', _currentLead.website, null),
            if (_currentLead.tags.isNotEmpty) ('Tags', _currentLead.tags.join(', '), null),
          ]),
          const SizedBox(height: 12),

          // 2. Lead Details
          _KvCard(title: 'Lead Details', rows: [
            ('Created At', _formatDateTime(_currentLead.createdAt), null),
            ('Source', _currentLead.source.isEmpty ? 'User Initiated - Whatsapp' : _currentLead.source, null),
            ('Status', null, statusPill),
            ('Assigned', _currentLead.assignedTo ?? 'Unassigned', null),
            if (_currentLead.position.isNotEmpty) ('Product', _currentLead.position, null),
            if (_currentLead.value != null) ('Lead Value', '₹${_currentLead.value!.toInt()}', null),
          ]),
          const SizedBox(height: 12),

          // 3. Additional Information
          _KvCard(title: 'Additional Information', rows: [
            ('Description', _currentLead.description.isEmpty ? '—' : _currentLead.description, null),
            if (_currentLead.address.isNotEmpty) ('Address', _currentLead.address, null),
            if (_currentLead.country.isNotEmpty) ('Country', _currentLead.country, null),
            if (_currentLead.city.isNotEmpty) ('City', _currentLead.city, null),
          ]),
          const SizedBox(height: 12),

          // 4. Custom Fields — only when the lead has values, as on the web
          if (customFields.isNotEmpty) ...[
            _KvCard(title: 'Custom Fields', rows: [
              for (final f in customFields) (f.name, f.value, null),
            ]),
            const SizedBox(height: 12),
          ],

          // 5. Description History
          Builder(
            builder: (context) {
              final history = _getDescriptionHistory();
              return AppCard(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text('Description History', style: AppText.display(size: 15, weight: FontWeight.w700, letterSpacing: -0.4, color: AppColors.ink)),
                        ),
                        Tooltip(
                          message: 'Download Description History',
                          child: Material(
                            color: AppColors.evaGreen50,
                            shape: const CircleBorder(),
                            child: InkWell(
                              onTap: () => _downloadDescriptionHistory(history),
                              customBorder: const CircleBorder(),
                              child: const SizedBox(width: 36, height: 36, child: Icon(Icons.download_rounded, size: 18, color: AppColors.evaGreen)),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    if (history.isEmpty)
                      Text('No description changes recorded', style: ProtoText.t3())
                    else
                      for (int i = 0; i < history.length; i++)
                        Container(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          decoration: BoxDecoration(
                            border: i == history.length - 1 ? null : const Border(bottom: BorderSide(color: AppColors.line2)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('S.No: ${i + 1} · ${history[i]['dateTime'] ?? '—'}', style: AppText.sans(size: 13, weight: FontWeight.w500, color: AppColors.ink3)),
                              const SizedBox(height: 2),
                              Text(history[i]['description'] ?? '—', style: AppText.sans(size: 13, weight: FontWeight.w500, color: AppColors.ink)),
                            ],
                          ),
                        ),
                  ],
                ),
              );
            }
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Customer Details
// ---------------------------------------------------------------------------

class CustomerDetailScreen extends StatefulWidget {
  final LeadDto lead;
  const CustomerDetailScreen({super.key, required this.lead});

  @override
  State<CustomerDetailScreen> createState() => _CustomerDetailScreenState();
}

class _CustomerDetailScreenState extends State<CustomerDetailScreen> {
  int _tab = 0; // 0: Appointments, 1: Ticketing
  bool _loading = true;
  List<AppointmentDto> _appointments = [];
  List<TicketDto> _tickets = [];

  // Pages, as the web's tables: 10 a page to start, per tab.
  int _aptPage = 1;
  int _aptPageSize = 10;
  int _tktPage = 1;
  int _tktPageSize = 10;
  final _tabsKey = GlobalKey();

  /// Changes page (or page size) and brings the list's top back into view,
  /// so the new page is read from its first card.
  void _turnPage(VoidCallback change) {
    setState(change);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _tabsKey.currentContext;
      if (ctx != null && ctx.mounted) Scrollable.ensureVisible(ctx, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
    });
  }

  @override
  void initState() {
    super.initState();
    _loadCustomerData();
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

  Future<void> _loadCustomerData() async {
    if (!mounted) return;
    setState(() => _loading = true);
    try {
      final scope = AppScope.of(context);
      final c = widget.lead;
      final nameLower = c.name.trim().toLowerCase();
      final emailLower = c.email.trim().toLowerCase();

      final allAppointments = await scope.appointments.fetchAppointments().catchError((_) => <AppointmentDto>[]);
      final allTickets = await scope.ticketing.fetchTickets().catchError((_) => <TicketDto>[]);

      final customerApts = allAppointments.where((apt) {
        if (_mobileMatches(apt.mobile, c.mobile)) return true;
        if (nameLower.isNotEmpty && apt.name.trim().toLowerCase() == nameLower) return true;
        return false;
      }).toList();

      final customerTkts = allTickets.where((t) {
        if (_mobileMatches(t.mobile, c.mobile)) return true;
        if (nameLower.isNotEmpty && t.customer.trim().toLowerCase() == nameLower) return true;
        if (emailLower.isNotEmpty && (t.customer.trim().toLowerCase() == emailLower || t.subject.trim().toLowerCase().contains(emailLower))) return true;
        return false;
      }).toList();

      if (mounted) {
        setState(() {
          _appointments = customerApts;
          _tickets = customerTkts;
          _aptPage = _aptPage.clamp(1, pagerPageCount(customerApts.length, _aptPageSize));
          _tktPage = _tktPage.clamp(1, pagerPageCount(customerTkts.length, _tktPageSize));
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.lead;
    final name = c.name.isEmpty ? 'Unknown' : c.name;
    String conv(DateTime? d) => d == null ? '—' : '${d.day.toString().padLeft(2, '0')}-${d.month.toString().padLeft(2, '0')}-${d.year} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    Widget pair(Widget a, Widget b) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: a), const SizedBox(width: 10), Expanded(child: b)]);

    return _DetailScaffold(
      title: 'Customer Details',
      actions: [
        GlassIconButton(
          icon: Icons.sync_rounded,
          tooltip: 'Refresh',
          onTap: () {
            _loadCustomerData();
            appToast(context, 'Refreshing customer details...');
          },
        ),
      ],
      body: RefreshIndicator(
        color: AppColors.evaGreen,
        onRefresh: () async {
          await _loadCustomerData();
          if (mounted) appToast(context, 'Customer data refreshed');
        },
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
          children: [
            // Customer Details Info Card (`.grid2` of label / value)
            AppCard(
              padding: const EdgeInsets.all(14),
              child: Column(
                children: [
                  pair(_kv('Name', name), _kv('Company', c.company.isEmpty ? 'N/A' : c.company)),
                  const SizedBox(height: 10),
                  pair(_kv('Email', c.email.isEmpty ? 'N/A' : c.email), _kv('Mobile', c.mobile.isEmpty ? 'N/A' : '+91 ${c.mobile}')),
                  const SizedBox(height: 10),
                  pair(_kv('Conversion Date', conv(c.createdAt)), _kv('Lead Closed By', c.assignedTo ?? 'Unassigned')),
                  const SizedBox(height: 10),
                  pair(
                    _kv('Source', c.source.isEmpty ? 'Chat-Sync' : c.source),
                    _kv('Status', '', statusChild: Text('✓ Converted', style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: AppColors.evaGreenDark))),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // Tabs: Appointments & Ticketing (`.ltabs`)
            SingleChildScrollView(
              key: _tabsKey,
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: Row(children: [
                _tabBtn('Appointments (${_appointments.length})', 0),
                const SizedBox(width: 18),
                _tabBtn('Ticketing (${_tickets.length})', 1),
              ]),
            ),
            const SizedBox(height: 12),

            // Content Area
            if (_loading)
              const SkeletonCards(count: 3, padding: EdgeInsets.zero)
            else if (_tab == 0) ...[
              if (_appointments.isEmpty)
                const ProtoEmptyState(icon: Icons.calendar_today_outlined, title: 'No appointments for this customer.')
              else ...[
                ...pageSlice(_appointments, _aptPage, _aptPageSize).map(_appointmentCard),
                ListPager(
                  total: _appointments.length,
                  page: _aptPage,
                  pageSize: _aptPageSize,
                  noun: 'appointments',
                  onPage: (p) => _turnPage(() => _aptPage = p),
                  onPageSize: (n) => _turnPage(() {
                    _aptPageSize = n;
                    _aptPage = 1;
                  }),
                ),
              ],
            ] else ...[
              if (_tickets.isEmpty)
                const ProtoEmptyState(icon: Icons.confirmation_number_outlined, title: 'No tickets for this customer.')
              else ...[
                ...pageSlice(_tickets, _tktPage, _tktPageSize).map(_ticketCard),
                ListPager(
                  total: _tickets.length,
                  page: _tktPage,
                  pageSize: _tktPageSize,
                  noun: 'tickets',
                  onPage: (p) => _turnPage(() => _tktPage = p),
                  onPageSize: (n) => _turnPage(() {
                    _tktPageSize = n;
                    _tktPage = 1;
                  }),
                ),
              ],
            ],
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

    final isPrepaid = apt.payment.toLowerCase() == 'prepaid';

    // `apptCardMini`
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: AppCard(
        padding: const EdgeInsets.all(12),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => AppointmentDetailScreen(
              id: apt.id,
              code: code,
              patient: apt.name.isEmpty ? widget.lead.name : apt.name,
              mobile: apt.mobile.isEmpty ? widget.lead.mobile : apt.mobile,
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
                  child: Text(
                    apt.name.isEmpty ? widget.lead.name : apt.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.sans(size: 15, weight: FontWeight.w700, color: AppColors.ink),
                  ),
                ),
                const SizedBox(width: 8),
                ProtoPill(statusText, pal: statusPal),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '${apt.department.isEmpty ? 'Consultation' : apt.department} · ${_formatDate(apt.scheduledAt)} · ${apt.timing.isEmpty ? '15 mins' : apt.timing}',
              style: ProtoText.t3(),
            ),
            if (apt.payment.isNotEmpty || apt.agent.isNotEmpty) ...[
              const SizedBox(height: 4),
              Row(
                children: [
                  if (apt.agent.isNotEmpty)
                    Expanded(child: Text('Manager: ${apt.agent}', maxLines: 1, overflow: TextOverflow.ellipsis, style: ProtoText.t3()))
                  else
                    const Spacer(),
                  if (apt.payment.isNotEmpty) ProtoPill(apt.payment, pal: isPrepaid ? ProtoPal.green : ProtoPal.amber),
                ],
              ),
            ],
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

    // `ticketCardMini`
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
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
                  child: Text(
                    t.customer.isEmpty ? widget.lead.name : t.customer,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.sans(size: 15, weight: FontWeight.w700, color: AppColors.ink),
                  ),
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
            const SizedBox(height: 2),
            Text('${_formatDate(t.createdAt)} · Assigned: ${t.agent.isEmpty ? 'Unassigned' : t.agent}', style: ProtoText.t3()),
          ],
        ),
      ),
    );
  }

  Widget _kv(String k, String v, {Widget? statusChild}) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(k, style: ProtoText.t3()),
          const SizedBox(height: 2),
          if (statusChild != null) statusChild else Text(v, style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: AppColors.ink)),
        ],
      );

  Widget _tabBtn(String label, int i) {
    final active = _tab == i;
    return GestureDetector(
      onTap: () => setState(() => _tab = i),
      behavior: HitTestBehavior.opaque,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 6),
          Text(label, style: AppText.display(size: 14, weight: FontWeight.w600, letterSpacing: -0.2, color: active ? AppColors.ink : AppColors.ink4)),
          const SizedBox(height: 7),
          AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            height: 3,
            width: active ? 28 : 0,
            decoration: BoxDecoration(color: AppColors.evaGreen, borderRadius: BorderRadius.circular(3)),
          ),
          const SizedBox(height: 3),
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
