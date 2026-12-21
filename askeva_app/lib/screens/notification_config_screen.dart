import 'package:flutter/material.dart';
import '../api/app_scope.dart';
import '../api/dto.dart';
import '../api/ticketing_repository.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import '../widgets/common.dart';
import '../widgets/proto_ui.dart';
import '../widgets/dashboard_sheets.dart' show appToast, showAppSheet;
import '../widgets/leads_sheets.dart' show SelectTemplateBottomSheet;
import '../widgets/skeleton.dart';

class NotificationConfigScreen extends StatefulWidget {
  const NotificationConfigScreen({super.key});

  @override
  State<NotificationConfigScreen> createState() =>
      _NotificationConfigScreenState();
}

class _NotificationConfigScreenState extends State<NotificationConfigScreen> {
  static const _events = [
    _EventInfo('Ticket Assigned', Icons.assignment_ind_outlined,
        hasUserAlert: true),
    _EventInfo('Ticket Awaiting for Customer', Icons.hourglass_top_outlined,
        hasUserAlert: true),
    _EventInfo('Ticket Pending', Icons.pending_actions_outlined,
        hasUserAlert: true),
    _EventInfo('Ticket In Progress', Icons.autorenew_outlined,
        hasUserAlert: true),
    _EventInfo('Ticket Completed', Icons.check_circle_outline,
        hasUserAlert: true),
    _EventInfo('Ticket Reopened', Icons.refresh_outlined, hasUserAlert: true),
    _EventInfo('Agent Response Delay', Icons.timer_off_outlined,
        hasUserAlert: false),
    _EventInfo('Ticket Resolve Time', Icons.alarm_outlined,
        hasUserAlert: false),
  ];

  _EventInfo _selected = _events[0];
  int _refreshCount = 0;

  Future<void> _handleRefresh() async {
    setState(() {
      _refreshCount++;
    });
    await Future.delayed(const Duration(milliseconds: 800));
  }

  @override
  Widget build(BuildContext context) {
    return _SubPage(
      title: 'Notification Configuration',
      onBack: () => Navigator.of(context).pop(),
      onTab: (i) {
        if (i != 2) {
          Navigator.of(context).pop(i);
        }
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Event chips
          _buildPills(),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _handleRefresh,
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 30),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Notification Cards Stacked (no TabBar)
                    _NotificationFormCard(
                      key: ValueKey('${_selected.title}-businessAlert-$_refreshCount'),
                      event: _selected,
                      alertType: 'businessAlert',
                    ),
                    if (_selected.hasUserAlert) ...[
                      const SizedBox(height: 12),
                      _NotificationFormCard(
                        key: ValueKey('${_selected.title}-userAlert-$_refreshCount'),
                        event: _selected,
                        alertType: 'userAlert',
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPills() {
    return ProtoChipRow(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
      chips: _events.map((e) {
        final sel = e == _selected;
        return ProtoChip(
          label: e.title,
          selected: sel,
          onTap: () => setState(() => _selected = e),
        );
      }).toList(),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
//  _NotificationFormCard  — a stateful card representing one configuration
// ─────────────────────────────────────────────────────────────────────────────

class _NotificationFormCard extends StatefulWidget {
  final _EventInfo event;
  final String alertType; // 'businessAlert' | 'userAlert'
  const _NotificationFormCard({super.key, required this.event, required this.alertType});

  @override
  State<_NotificationFormCard> createState() => _NotificationFormCardState();
}

class _NotificationFormCardState extends State<_NotificationFormCard> {
  bool _loading = true;
  bool _saving = false;

  List<TemplateDto> _templates = [];
  TemplateDto? _tpl;
  Map<String, String> _map = {};
  bool _enabled = true;

  @override
  void dispose() {
    super.dispose();
  }

  String get _apiEventType =>
      widget.event.title == 'Ticket Completed'
          ? 'Ticket Resolved'
          : widget.event.title;

  static const _fields = [
    ('customerName', 'Customer Name'),
    ('mobileNumber', 'Customer Mobile'),
    ('custom_field_1759410270994', 'Customer Email'),
    ('department_field', 'Department'),
    ('subject', 'Subject'),
    ('status', 'Ticket Status'),
    ('source', 'Ticket Source'),
    ('ticketId', 'Ticket ID'),
    ('priority', 'Ticket Priority'),
    ('assignedTo', 'Assignee Name'),
    ('reason', 'On change Reason'),
  ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final scope = AppScope.of(context);
    try {
      final results = await Future.wait([
        scope.compose.fetchApprovedTemplates(),
        scope.ticketing.fetchReminderConfiguration(_apiEventType),
      ]);
      final tpls = results[0] as List<TemplateDto>;
      final cfg = results[1] as Map<String, dynamic>;

      TemplateDto? found;
      Map<String, String> mappings = {};
      bool enabled = true;

      final ac = TicketingRepository.resolveAlertConfig(cfg, widget.alertType);
      if (ac != null) {
        enabled = ac['enabled'] != false && ac['active'] != false && ac['isAlertEnabled'] != false && ac['isBusinessAlertEnabled'] != false;
        final tpl = ac['template'];
        final tid = (ac['templateId'] ?? ac['id'] ?? ac['_id'] ?? (tpl is Map ? tpl['_id'] ?? tpl['id'] : null) ?? '').toString();
        final tname = (ac['templateName'] ?? ac['name'] ?? (tpl is Map ? tpl['name'] : tpl) ?? '').toString();
        found = tpls.cast<TemplateDto?>().firstWhere(
            (t) => (tid.isNotEmpty && t!.id == tid) ||
                   (tname.isNotEmpty && (t!.name.toLowerCase() == tname.toLowerCase() || t.name.replaceAll('_', '').toLowerCase() == tname.replaceAll('_', '').toLowerCase())),
            orElse: () => null);
        final rawMap = ac['variableMappings'] ?? ac['mappings'] ?? ac['variables'] ?? ac['variableMapping'];
        if (rawMap is Map) {
          mappings = Map<String, String>.from(
            rawMap.map((k, v) => MapEntry(k.toString(), v.toString())),
          );
        }
      }

      if (found == null && tpls.isNotEmpty) {
        found = tpls.cast<TemplateDto?>().firstWhere(
          (t) => t!.name.toLowerCase().contains('ticket') ||
                 t.name.toLowerCase().contains('assign') ||
                 t.name.toLowerCase().contains('support'),
          orElse: () => tpls.first,
        );
        if (found != null && mappings.isEmpty) {
          for (final v in found.variables) {
            mappings[v] = _defaultFieldForVariable(v);
          }
        }
      }

      if (mounted) {
        setState(() {
          _templates = tpls;
          _tpl = found;
          _map = mappings;
          _enabled = enabled;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _defaultFieldForVariable(String v) {
    final vl = v.toLowerCase();
    if (vl == '1' || vl.contains('name') || vl.contains('customer')) return 'customerName';
    if (vl == '2' || vl.contains('id') || vl.contains('ticket')) return 'ticketId';
    if (vl == '3' || vl.contains('status')) return 'status';
    if (vl == '4' || vl.contains('agent') || vl.contains('assign')) return 'assignedTo';
    if (vl == '5' || vl.contains('subject')) return 'subject';
    if (vl.contains('mobile') || vl.contains('phone')) return 'mobileNumber';
    if (vl.contains('email')) return 'custom_field_1759410270994';
    if (vl.contains('dept') || vl.contains('department')) return 'department_field';
    if (vl.contains('priority')) return 'priority';
    if (vl.contains('source')) return 'source';
    return _fields.first.$1;
  }

  /// Only this card's alert key is sent — saving the User Alert used to also
  /// write its template into `businessAlert`, clobbering the agent alert.
  Map<String, dynamic> _savePayload(Map<String, dynamic> configData) => {
        'eventType': _apiEventType,
        'alertType': widget.alertType,
        'configData': configData,
        widget.alertType: configData,
        if (widget.alertType == 'businessAlert') 'reminderConfiguration': configData,
      };

  Future<void> _save() async {
    if (_tpl == null) {
      appToast(context, 'Please select a WhatsApp template first', isError: true);
      return;
    }
    for (final v in _tpl!.variables) {
      if ((_map[v] ?? '').isEmpty) {
        appToast(context, 'Please map the variable "$v"', isError: true);
        return;
      }
    }
    setState(() => _saving = true);
    final scope = AppScope.of(context);
    try {
      final configData = {
        'templateId': _tpl!.id,
        'templateName': _tpl!.name,
        'templateType': '',
        'headerType': _tpl!.headerType,
        'message': _tpl!.message,
        'variableMappings': _map,
        'fileUrl': '',
        'enabled': _enabled,
        'active': _enabled,
        'isAlertEnabled': _enabled,
        'isBusinessAlertEnabled': _enabled,
        'actions': _tpl!.actions,
      };

      await scope.ticketing.saveReminderConfiguration(_savePayload(configData));
      if (mounted) appToast(context, 'Configuration saved successfully', isSuccess: true);
    } catch (e) {
      if (mounted) appToast(context, 'Failed to save: $e', isError: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _toggleEnabled(bool value) async {
    if (!value && _enabled) {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => _ProtoDialog(
          title: 'Confirm Change',
          text: 'Are you sure you want to turn OFF this alert?',
          cancelLabel: 'No',
          okLabel: 'Yes',
          danger: false,
          onCancel: () => Navigator.pop(ctx, false),
          onOk: () => Navigator.pop(ctx, true),
        ),
      );
      if (confirm != true) return;
    }

    final prev = _enabled;
    setState(() => _enabled = value);

    if (!mounted) return;
    final scope = AppScope.of(context);

    try {
      final configData = {
        'enabled': _enabled,
        'active': _enabled,
        'isAlertEnabled': _enabled,
        'isBusinessAlertEnabled': _enabled,
        if (_tpl != null) ...{
          'templateId': _tpl!.id,
          'templateName': _tpl!.name,
          'templateType': '',
          'headerType': _tpl!.headerType,
          'message': _tpl!.message,
          'variableMappings': _map,
          'fileUrl': '',
          'actions': _tpl!.actions,
        },
      };

      await scope.ticketing.saveReminderConfiguration(_savePayload(configData));
      if (mounted) appToast(context, '${widget.alertType == "businessAlert" ? "Business Alert" : "User Alert"} is now ${value ? "ON" : "OFF"}', isSuccess: true);
    } catch (e) {
      if (mounted) setState(() => _enabled = prev);
    }
  }

  Future<void> _reset() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => _ProtoDialog(
        title: 'Reset Configuration',
        text: 'Reset the ${widget.alertType == "businessAlert" ? "Business" : "User"} Alert? This cannot be undone.',
        okLabel: 'Yes, Reset',
        onCancel: () => Navigator.pop(context, false),
        onOk: () => Navigator.pop(context, true),
      ),
    );
    if (ok != true || !mounted) return;
    final scope = AppScope.of(context);
    try {
      await scope.ticketing
          .resetReminderConfiguration(_apiEventType, widget.alertType);
      setState(() {
        _tpl = null;
        _map = {};
        _enabled = true;
      });
      if (mounted) appToast(context, 'Configuration reset successfully');
    } catch (e) {
      if (mounted) appToast(context, 'Failed to reset: $e', isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const SkeletonCards(count: 1, lines: 3, padding: EdgeInsets.zero);
    }

    final isUser = widget.alertType == 'userAlert';
    final cardTitle =
        '${widget.event.title} - ${isUser ? "User Alert" : "Business Alert"}';

    return AppCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header Row with Switch
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              ProtoTile(widget.event.icon, size: 40),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(cardTitle, style: AppText.sans(size: 16, weight: FontWeight.w700, color: AppColors.ink)),
                  const SizedBox(height: 2),
                  Text(isUser ? 'Notify the customer on this ticket event' : 'Notify your team on this ticket event', style: ProtoText.t3()),
                ]),
              ),
              const SizedBox(width: 10),
              ProtoSwitch(
                value: _enabled,
                onChanged: (_) => _toggleEnabled(!_enabled),
              ),
            ],
          ),
          const SizedBox(height: 10),

          // Configuration (page-coloured inner card)
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.surface2,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: AppColors.line2),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Select Template
                Row(children: [
                  Expanded(
                    child: Text.rich(TextSpan(children: [
                      TextSpan(text: 'Select Template', style: AppText.sans(size: 16, weight: FontWeight.w700, color: AppColors.ink)),
                      TextSpan(text: ' *', style: AppText.sans(size: 16, weight: FontWeight.w700, color: AppColors.danger)),
                    ])),
                  ),
                  ProtoButton.outline(_tpl != null ? 'Change Template' : 'Select Template', small: true, onTap: _showPicker),
                ]),

                if (_tpl != null) ...[
                  const SizedBox(height: 10),
                  _buildPreview(),
                  if (_tpl!.variables.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    _buildMappings(),
                  ],
                ],

                const SizedBox(height: 10),
                // Buttons
                Row(
                  children: [
                    Expanded(
                      child: Material(
                        color: Colors.transparent,
                        shape: const StadiumBorder(),
                        child: InkWell(
                          customBorder: const StadiumBorder(),
                          onTap: _reset,
                          child: Container(
                            height: 48,
                            alignment: Alignment.center,
                            child: Text('Reset', style: AppText.sans(size: 14, weight: FontWeight.w700, color: AppColors.danger)),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: ProtoButton(
                        _saving ? 'Saving…' : 'Save Configuration',
                        block: true,
                        busy: _saving,
                        onTap: _saving ? null : _save,
                      ),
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

  Future<void> _showPicker() async {
    List<TemplateDto> tpls = _templates;
    if (tpls.isEmpty) {
      try {
        tpls = await AppScope.of(context).compose.fetchApprovedTemplates();
        if (mounted) setState(() => _templates = tpls);
      } catch (_) {}
    }
    if (!mounted) return;
    final picked = await showAppSheet<TemplateDto>(
      context,
      SelectTemplateBottomSheet(templates: tpls),
    );
    if (picked != null) {
      _onTemplateSelected(picked);
    }
  }

  void _onTemplateSelected(TemplateDto t) {
    setState(() {
      _tpl = t;
      final prev = _map;
      _map = {for (final v in t.variables) v: prev[v] ?? ''};
    });
  }

  Widget _buildPreview() {
    final t = _tpl!;
    final typeColor = switch (t.category.toLowerCase()) {
      'marketing' => const Color(0xFF1D4FB8),
      'utility' => const Color(0xFF1D4FB8),
      _ => AppColors.ink3,
    };
    final label = ProtoText.t3();
    final value = ProtoText.t3(color: AppColors.ink).copyWith(fontWeight: FontWeight.w800);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.line2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ProtoPill(t.name, pal: ProtoPal.green),
          const SizedBox(height: 6),
          // Type + Header row
          Row(
            children: [
              Text('Type: ', style: label),
              Text(t.category.toUpperCase(), style: value.copyWith(color: typeColor)),
              const Spacer(),
              Text('Header: ', style: label),
              Text(t.headerType.toLowerCase(), style: value),
            ],
          ),
          const SizedBox(height: 6),
          Text('Message:', style: label),
          const SizedBox(height: 4),
          // Message body
          Text(t.message,
              style: AppText.sans(
                  size: 12.5,
                  weight: FontWeight.w500,
                  color: AppColors.ink,
                  height: 1.5)),
          // Variables line
          if (t.variables.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text.rich(
              TextSpan(children: [
                TextSpan(text: 'Variables: ', style: label),
                TextSpan(text: t.variables.join(', '), style: value),
              ]),
            ),
          ],
          // Actions line
          if (t.actionsLabel.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text.rich(
              TextSpan(children: [
                TextSpan(text: 'Actions: ', style: label),
                TextSpan(text: t.actionsLabel, style: value),
              ]),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildMappings() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Variable Mappings', style: AppText.sans(size: 16, weight: FontWeight.w700, color: AppColors.ink)),
        const SizedBox(height: 10),
        ..._tpl!.variables
            .map((v) => _mapRow(v)),
      ],
    );
  }

  Widget _mapRow(String variable) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          SizedBox(
            width: 64,
            child: Text('{{$variable}} :',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppText.mono(size: 12.5, color: AppColors.ink)),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Container(
              height: 48,
              padding: const EdgeInsets.only(left: 14, right: 10),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppColors.line, width: 1.5),
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  value: (_map[variable]?.isEmpty ?? true)
                      ? null
                      : _map[variable],
                  isExpanded: true,
                  icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 18, color: AppColors.ink3),
                  hint: Text('Select field…', style: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink3)),
                  dropdownColor: AppColors.surface,
                  borderRadius: BorderRadius.circular(14),
                  items: _fields
                      .map((f) => DropdownMenuItem(
                            value: f.$1,
                            child: Text(f.$2, style: _inputText),
                          ))
                      .toList(),
                  onChanged: (val) {
                    if (val == null) return;
                    setState(() => _map[variable] = val);
                  },
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EventInfo {
  final String title;
  final IconData icon;
  final bool hasUserAlert;
  const _EventInfo(this.title, this.icon, {required this.hasUserAlert});
}

// ── Prototype sub-page kit (private copy per file; presentation only) ──────

/// The new UI's settings sub-page: a back-arrow header with the page title,
/// then the page-coloured sheet with the Ticketing tabs (Settings selected).
class _SubPage extends StatelessWidget {
  final String title;
  final VoidCallback onBack;
  final ValueChanged<int> onTab;
  final Widget child;
  const _SubPage({required this.title, required this.onBack, required this.onTab, required this.child});

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    return Scaffold(
      backgroundColor: AppColors.surface2,
      body: Column(children: [
        GreenHeaderBar(
          // Where this page sits, above its name.
          eyebrow: 'Ticketing › Settings',
          title: title,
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

TextStyle get _inputText => AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink);

/// `confirmBox()`: a centred card — title, text, soft Cancel + OK on the right.
class _ProtoDialog extends StatelessWidget {
  final String title;
  final String text;
  final String okLabel;
  final String cancelLabel;
  final bool danger;
  final VoidCallback onCancel;
  final VoidCallback onOk;
  const _ProtoDialog({required this.title, required this.text, required this.okLabel, this.cancelLabel = 'Cancel', this.danger = true, required this.onCancel, required this.onOk});

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 340),
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: AppText.display(size: 19, weight: FontWeight.w700, letterSpacing: -0.4, color: AppColors.ink)),
            const SizedBox(height: 12),
            Text(text, style: AppText.sans(size: 12.5, weight: FontWeight.w500, color: AppColors.ink2, height: 1.5)),
            const SizedBox(height: 18),
            Row(mainAxisAlignment: MainAxisAlignment.end, children: [
              ProtoButton.soft(cancelLabel, small: true, onTap: onCancel),
              const SizedBox(width: 8),
              danger ? ProtoButton.danger(okLabel, small: true, onTap: onOk) : ProtoButton(okLabel, small: true, onTap: onOk),
            ]),
          ]),
        ),
      ),
    );
  }
}
