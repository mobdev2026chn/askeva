import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';

import '../api/app_scope.dart';
import '../api/dto.dart';
import '../api/lead_follow_ups.dart';
import '../data/models.dart' show LeadStatusX;
import '../screens/lead_detail_screen.dart';
import '../shell/app_nav.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import 'common.dart';
import 'dashboard_sheets.dart' show appToast, showAppSheet;
import 'leads_extra.dart';
import 'proto_ui.dart';
import 'skeleton.dart';

// ---------------------------------------------------------------------------
// Lead Filters sheet  (returns the chosen LeadFilter, or LeadFilter.empty on Clear)
// ---------------------------------------------------------------------------

Future<LeadFilter?> showLeadFilters(
  BuildContext context, {
  required LeadFilter current,
  required List<String> sources,
  required List<String> companies,
  required List<String> agents,
}) {
  return showModalBottomSheet<LeadFilter>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _LeadFiltersSheet(current: current, sources: sources, companies: companies, agents: agents),
  );
}

class _LeadFiltersSheet extends StatefulWidget {
  final LeadFilter current;
  final List<String> sources, companies, agents;
  const _LeadFiltersSheet({required this.current, required this.sources, required this.companies, required this.agents});
  @override
  State<_LeadFiltersSheet> createState() => _LeadFiltersSheetState();
}

class _LeadFiltersSheetState extends State<_LeadFiltersSheet> {
  late LeadFilter _f = widget.current;

  @override
  Widget build(BuildContext context) {
    // formSheet('Filters'): date-range chip, time-period chips, four selects,
    // then Apply (primary) and Clear All (soft, red text).
    return Container(
      decoration: protoSheetDecoration,
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.88),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const ProtoSheetHandle(),
          ProtoSheetHeader('Filters', onClose: () => Navigator.of(context).pop()),
          Flexible(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(20, 12, 20, MediaQuery.of(context).padding.bottom + 28),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  GestureDetector(
                    onTap: () async {
                      final picked = await showModalBottomSheet<List<DateTime>>(
                        context: context,
                        backgroundColor: Colors.transparent,
                        builder: (ctx) => CustomDateRangePicker(initialRange: _f.dateRange),
                      );
                      if (picked != null && picked.length == 2) {
                        setState(() => _f = _f.copyWith(dateRange: picked));
                      }
                    },
                    child: _FullChip(
                      icon: Icons.calendar_today_outlined,
                      selected: _f.dateRange != null,
                      label: _f.dateRange == null
                          ? 'Start date → End date'
                          : '${_f.dateRange![0].day}/${_f.dateRange![0].month}/${_f.dateRange![0].year} → ${_f.dateRange![1].day}/${_f.dateRange![1].month}/${_f.dateRange![1].year}',
                    ),
                  ),
                  formLabel('Time Period'),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final v in const ['All time', 'Today', 'Last 7 days', 'Last 30 days'])
                        ProtoChip(
                          label: v,
                          selected: _f.timePeriod == v,
                          onTap: () => setState(() {
                            _f = _f.copyWith(timePeriod: v);
                            if (v != 'All time') _f = _f.copyWith(dateRange: null);
                          }),
                        ),
                    ],
                  ),
                  formLabel('Company'),
                  formSelect<String>(
                    value: _f.company,
                    placeholder: 'All Companies',
                    options: [
                      ('All Companies', 'All Companies'),
                      for (final c in widget.companies) (c, c)
                    ],
                    onChanged: (v) => setState(() => _f = _f.copyWith(company: v == 'All Companies' ? null : v)),
                  ),
                  formLabel('Assigned To'),
                  formSelect<String>(
                    value: _f.assigned,
                    placeholder: 'All Agents',
                    options: [
                      ('All Agents', 'All Agents'),
                      for (final a in widget.agents) (a, a)
                    ],
                    onChanged: (v) => setState(() => _f = _f.copyWith(assigned: v == 'All Agents' ? null : v)),
                  ),
                  formLabel('Lead Source'),
                  formSelect<String>(
                    value: _f.source,
                    placeholder: 'All Sources',
                    options: [
                      ('All Sources', 'All Sources'),
                      for (final s in widget.sources) (s, s)
                    ],
                    onChanged: (v) => setState(() => _f = _f.copyWith(source: v == 'All Sources' ? null : v)),
                  ),
                  formLabel('Lead Status'),
                  formSelect<String>(
                    value: _f.status,
                    placeholder: 'All Status',
                    options: [
                      ('All Status', 'All Status'),
                      for (final s in kLeadStatuses) (s, s)
                    ],
                    onChanged: (v) => setState(() => _f = _f.copyWith(status: v == 'All Status' ? null : v)),
                  ),
                  const SizedBox(height: 20),
                  ProtoButton('Apply Filters', block: true, onTap: () => Navigator.of(context).pop(_f)),
                  const SizedBox(height: 14),
                  _SoftDangerButton('Clear All', onTap: () => Navigator.of(context).pop(LeadFilter.empty)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A full-width `.chip` with its content centred (the filter sheet's date range).
class _FullChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  const _FullChip({required this.icon, required this.label, this.selected = false});

  @override
  Widget build(BuildContext context) {
    final fg = selected ? Colors.white : AppColors.ink2;
    return Container(
      height: 34,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: selected ? null : Colors.white,
        gradient: selected ? AppColors.buttonGradient : null,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: selected ? Colors.transparent : AppColors.line),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 15, color: fg),
        const SizedBox(width: 6),
        Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.sans(size: 12.5, weight: FontWeight.w600, color: fg))),
      ]),
    );
  }
}

/// `.btn.soft.block` with red text (Clear All).
class _SoftDangerButton extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;
  final bool small;
  const _SoftDangerButton(this.label, {this.onTap, this.small = false});

  @override
  Widget build(BuildContext context) => Material(
        color: AppColors.surface2,
        shape: const StadiumBorder(),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: SizedBox(
            height: small ? 38 : 48,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: small ? 14 : 18),
              child: Center(
                widthFactor: small ? 1 : null,
                child: Text(label, style: AppText.sans(size: small ? 12.5 : 14, weight: FontWeight.w700, color: AppColors.danger)),
              ),
            ),
          ),
        ),
      );
}

// ---------------------------------------------------------------------------
// Lead actions sheet
// ---------------------------------------------------------------------------

Future<void> showLeadActions(
  BuildContext context,
  LeadDto lead, {
  VoidCallback? onChanged,
  List<String> companies = const [],
  List<String> sources = const [],
  List<String> agents = const [],
}) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _LeadActionsSheet(lead: lead, onChanged: onChanged, companies: companies, sources: sources, agents: agents),
  );
}

class _LeadActionsSheet extends StatelessWidget {
  final LeadDto lead;
  final VoidCallback? onChanged;
  final List<String> companies, sources, agents;
  const _LeadActionsSheet({required this.lead, this.onChanged, required this.companies, required this.sources, required this.agents});

  Future<void> _convert(BuildContext context) async {
    final leads = AppScope.of(context).leads;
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

    try {
      await leads.convertLead(lead.id);
      if (context.mounted) {
        appToast(context, 'Converted to customer');
        Navigator.of(context).pop();
      }
      onChanged?.call();
    } catch (e) {
      if (context.mounted) {
        appToast(context, e.toString().replaceFirst('Exception: ', 'Failed to convert: '));
      }
    }
  }

  Future<void> _delete(BuildContext context) async {
    final leads = AppScope.of(context).leads;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => protoConfirmDialog(
        title: 'Delete lead',
        text: 'Delete this lead permanently? This cannot be undone.',
        cancelLabel: 'Cancel',
        onCancel: () => Navigator.of(ctx).pop(false),
        okLabel: 'Delete',
        onOk: () => Navigator.of(ctx).pop(true),
        danger: true,
      ),
    );
    if (ok != true) return;

    try {
      await leads.deleteLead(lead.id);
      if (context.mounted) {
        appToast(context, 'Lead deleted');
        Navigator.of(context).pop();
      }
      onChanged?.call();
    } catch (e) {
      if (context.mounted) {
        appToast(context, e.toString().replaceFirst('Exception: ', 'Failed to delete: '));
      }
    }
  }

  void _handle(BuildContext context, String label) {
    Navigator.of(context).pop();
    switch (label) {
      case 'Call':
        final phone = lead.mobile.replaceAll(RegExp(r'[^\d\+]'), '');
        if (phone.isNotEmpty) {
          try {
            final uri = Uri.parse('tel:$phone');
            launchUrl(uri);
          } catch (_) {}
        } else {
          appToast(context, 'No mobile number configured for this lead', isError: true);
        }
      case 'Reminders':
        showReminderSheet(context, lead, agents: agents);
      case 'Profile':
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => LeadDetailScreen(lead: lead)));
      case 'Send Template':
        showTemplateSheet(context, lead);
      case 'Notes':
        showNotesSheet(context, lead);
      case 'Activity Logs':
        showActivityLogs(context, lead);
      case 'Call Logs':
        showCallLogs(context, lead);
    }
  }

  @override
  Widget build(BuildContext context) {
    final display = lead.name.isEmpty ? (lead.mobile.isEmpty ? 'Unknown' : lead.mobile) : lead.name;
    final actions = <(IconData, String, Color, Color)>[
      // Profile first, as asked.
      (Icons.person_outline_rounded, 'Profile', const Color(0xFF3B82F6), const Color(0xFFE7F0FE)),
      (Icons.call_outlined, 'Call', AppColors.evaGreenDark, AppColors.evaGreen50),
      (Icons.schedule_rounded, 'Reminders', const Color(0xFFF5A623), const Color(0xFFFDF3E0)),
      (Icons.send_outlined, 'Send Template', const Color(0xFF7C5CFC), const Color(0xFFEEEAFE)),
      (Icons.sticky_note_2_outlined, 'Notes', const Color(0xFFE5489B), const Color(0xFFFCE7F2)),
      (Icons.timeline_rounded, 'Activity Logs', const Color(0xFF1E9BB0), const Color(0xFFE2F4F7)),
      (Icons.call_outlined, 'Call Logs', AppColors.evaGreenDark, AppColors.evaGreen50),
    ];
    return Container(
      decoration: protoSheetDecoration,
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.88),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const ProtoSheetHandle(),
          ProtoSheetHeader('Lead actions', onClose: () => Navigator.of(context).pop()),
          Flexible(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(20, 6, 20, MediaQuery.of(context).padding.bottom + 28),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Align(
                    alignment: Alignment.centerRight,
                    child: Material(
                      color: AppColors.evaGreen50,
                      shape: const StadiumBorder(),
                      child: InkWell(
                        customBorder: const StadiumBorder(),
                        onTap: () {
                          Navigator.of(context).pop();
                          showLeadForm(context, lead: lead, companies: companies, sources: sources, agents: agents).then((ok) {
                            if (ok == true) onChanged?.call();
                          });
                        },
                        child: Container(
                          height: 30,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            const Icon(Icons.edit_outlined, size: 14, color: AppColors.evaGreenDark),
                            const SizedBox(width: 4),
                            Text('Edit', style: AppText.sans(size: 11, weight: FontWeight.w800, color: AppColors.evaGreenDark)),
                          ]),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(children: [
                    InitialsAvatar(initials: _initials(display), color: avatarColorFor(display), size: 48, radius: 24),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(display, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.sans(size: 15, weight: FontWeight.w700, color: AppColors.ink)),
                        const SizedBox(height: 3),
                        Row(children: [
                          const Icon(Icons.call_outlined, size: 14, color: AppColors.ink3),
                          const SizedBox(width: 3),
                          Text(lead.mobile.isEmpty ? '—' : lead.mobile, style: ProtoText.t3()),
                        ]),
                      ]),
                    ),
                    const SizedBox(width: 8),
                    ProtoPill(lead.status.label.toUpperCase(), pal: (lead.status.bg, lead.status.fg), dot: true),
                  ]),
                  const SizedBox(height: 14),
                  // `.grid3` of `.tilebig` actions
                  GridView.count(
                    crossAxisCount: 3,
                    shrinkWrap: true,
                    padding: EdgeInsets.zero,
                    physics: const NeverScrollableScrollPhysics(),
                    mainAxisSpacing: 8,
                    crossAxisSpacing: 8,
                    childAspectRatio: 1.3,
                    children: actions.map((a) {
                      return InkWell(
                        borderRadius: BorderRadius.circular(16),
                        onTap: () => _handle(context, a.$2),
                        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                          ProtoTile(a.$1, size: 46, radius: 15, pal: (a.$4, a.$3)),
                          const SizedBox(height: 6),
                          Text(a.$2, textAlign: TextAlign.center, maxLines: 1, style: AppText.sans(size: 11.5, weight: FontWeight.w600, color: AppColors.ink)),
                        ]),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 14),
                  lead.isConverted
                      ? const ProtoButton.soft('Already a customer', icon: Icons.check_circle_outline_rounded, block: true)
                      : ProtoButton('Convert as customer', icon: Icons.check_circle_outline_rounded, block: true, onTap: () => _convert(context)),
                  const SizedBox(height: 14),
                  Material(
                    color: Colors.white,
                    shape: const StadiumBorder(side: BorderSide(color: AppColors.danger, width: 1.5)),
                    child: InkWell(
                      customBorder: const StadiumBorder(),
                      onTap: () => _delete(context),
                      child: SizedBox(
                        height: 48,
                        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                          const Icon(Icons.delete_outline_rounded, size: 18, color: AppColors.danger),
                          const SizedBox(width: 8),
                          Text('Delete lead', style: AppText.sans(size: 14, weight: FontWeight.w700, color: AppColors.danger)),
                        ]),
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
}

Future<void> showTemplateSheet(BuildContext context, LeadDto lead) {
  return showAppSheet(
    context,
    _SendTemplateSheet(lead: lead),
  );
}

class _AdditionalRecipientInput {
  final TextEditingController nameCtrl = TextEditingController();
  String countryCode = '91';
  final TextEditingController mobileCtrl = TextEditingController();
  bool createAsLead = false;

  void dispose() {
    nameCtrl.dispose();
    mobileCtrl.dispose();
  }
}

class _SendTemplateSheet extends StatefulWidget {
  final LeadDto lead;
  const _SendTemplateSheet({required this.lead});
  @override
  State<_SendTemplateSheet> createState() => _SendTemplateSheetState();
}

class _SendTemplateSheetState extends State<_SendTemplateSheet> {
  TemplateDto? _selectedTemplate;
  List<TemplateDto> _allTemplates = [];
  bool _loadingTemplates = true;
  bool _sending = false;

  final Map<String, TextEditingController> _varControllers = {};
  final TextEditingController _fileUrlCtrl = TextEditingController();
  final List<_AdditionalRecipientInput> _additionalRecipients = [];

  @override
  void initState() {
    super.initState();
    _loadTemplates();
  }

  @override
  void dispose() {
    for (final ctrl in _varControllers.values) {
      ctrl.dispose();
    }
    _fileUrlCtrl.dispose();
    for (final r in _additionalRecipients) {
      r.dispose();
    }
    super.dispose();
  }

  Future<void> _loadTemplates() async {
    try {
      final list = await AppScope.of(context).compose.fetchApprovedTemplates();
      if (mounted) {
        setState(() {
          _allTemplates = list;
          _loadingTemplates = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _loadingTemplates = false);
      }
    }
  }

  TextEditingController _getVarController(String key) {
    if (!_varControllers.containsKey(key)) {
      _varControllers[key] = TextEditingController();
    }
    return _varControllers[key]!;
  }

  void _reset() {
    setState(() {
      _selectedTemplate = null;
      _varControllers.clear();
      _fileUrlCtrl.clear();
      for (final r in _additionalRecipients) {
        r.dispose();
      }
      _additionalRecipients.clear();
    });
  }

  Future<void> _send() async {
    if (_selectedTemplate == null) {
      appToast(context, 'Please select a template');
      return;
    }

    final Map<String, String> variables = {};
    for (final v in _selectedTemplate!.variables) {
      final ctrl = _varControllers[v];
      final val = ctrl?.text.trim() ?? '';
      if (val.isEmpty) {
        appToast(context, 'Please fill: $v');
        return;
      }
      variables[v] = val;
    }

    if (_selectedTemplate!.needsMedia && _fileUrlCtrl.text.trim().isEmpty) {
      appToast(context, 'Please enter ${_selectedTemplate!.headerType} URL');
      return;
    }

    final List<Map<String, dynamic>> validAdditional = [];
    for (final r in _additionalRecipients) {
      final name = r.nameCtrl.text.trim();
      final mobile = r.mobileCtrl.text.trim();
      if (mobile.isEmpty) {
        appToast(context, 'Please enter mobile number for all additional recipients');
        return;
      }
      if (mobile.length < 7) {
        appToast(context, 'Please enter a valid mobile number');
        return;
      }
      validAdditional.add({
        'name': name.isEmpty ? 'Additional Contact' : name,
        'countryCode': r.countryCode,
        'mobile': mobile,
        'createAsLead': r.createAsLead,
      });
    }

    setState(() => _sending = true);

    var cleanMobile = widget.lead.mobile.replaceAll(RegExp(r'[^\d]'), '').trim();
    var cleanCc = widget.lead.countryCode.replaceAll(RegExp(r'[^\d]'), '').trim();
    if (cleanCc.isEmpty) cleanCc = '91';

    if (cleanCc == '91' && cleanMobile.startsWith('9191') && cleanMobile.length >= 12) {
      cleanMobile = cleanMobile.substring(4);
    } else if (cleanMobile.startsWith(cleanCc + cleanCc) && cleanMobile.length >= (cleanCc.length * 2 + 6)) {
      cleanMobile = cleanMobile.substring(cleanCc.length * 2);
    } else if (cleanCc == '91' && cleanMobile.startsWith('91') && cleanMobile.length >= 11 && cleanMobile.length <= 13) {
      cleanMobile = cleanMobile.substring(2);
    } else if (cleanMobile.startsWith(cleanCc) && cleanMobile.length >= (cleanCc.length + 6)) {
      cleanMobile = cleanMobile.substring(cleanCc.length);
    }

    final body = {
      'templateId': _selectedTemplate!.id,
      'recipientData': {
        'name': widget.lead.name.isEmpty ? 'Primary Contact' : widget.lead.name,
        'countryCode': cleanCc,
        'mobile': cleanMobile,
        'leadId': widget.lead.id,
      },
      'variableValues': variables,
      'fileUrl': _fileUrlCtrl.text.trim(),
      'headerType': _selectedTemplate!.headerType,
      'additionalRecipients': validAdditional,
    };

    try {
      final res = await AppScope.of(context).leads.sendTemplateMessage(body);
      if (!mounted) return;
      if (res['success'] == true) {
        final successCount = res['data']?['success'] ?? (1 + validAdditional.length);
        final totalCount = res['data']?['total'] ?? (1 + validAdditional.length);
        final successNum = int.tryParse(successCount.toString()) ?? 0;
        if (successNum <= 0) {
          // The backend accepted the request but delivered to nobody —
          // typically a blocked or unsubscribed contact. Never report this
          // as a success.
          _showSendBlockedDialog(res.toString());
        } else {
          appToast(context, 'Template sent to $successCount of $totalCount recipient(s) successfully!', isSuccess: true);
          Navigator.of(context).pop();
        }
      } else {
        final msg = (res['message'] ?? 'Failed to send template').toString();
        if (_mentionsBlockedOrUnsubscribed(msg)) {
          _showSendBlockedDialog(msg);
        } else {
          appToast(context, msg, isError: true);
        }
      }
    } catch (e) {
      if (mounted) {
        final msg = e.toString().replaceFirst('Exception: ', '');
        if (_mentionsBlockedOrUnsubscribed(msg)) {
          _showSendBlockedDialog(msg);
        } else {
          appToast(context, msg, isError: true);
        }
      }
    } finally {
      if (mounted) {
        setState(() => _sending = false);
      }
    }
  }

  bool _mentionsBlockedOrUnsubscribed(String text) {
    final t = text.toLowerCase();
    return t.contains('block') || t.contains('unsubscrib') || t.contains('opt-out') || t.contains('optout') || t.contains('opted out');
  }

  void _showSendBlockedDialog(String rawResponse) {
    final knownReason = _mentionsBlockedOrUnsubscribed(rawResponse);
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: Row(
          children: [
            const Icon(Icons.block_rounded, color: AppColors.danger, size: 22),
            const SizedBox(width: 8),
            Expanded(child: Text('Template not sent', style: AppText.display(size: 19, weight: FontWeight.w700, letterSpacing: -0.4, color: AppColors.ink))),
          ],
        ),
        content: Text(
          knownReason
              ? 'Contact is blocked or unsubscribed.'
              : 'The message could not be delivered. The contact may be blocked or unsubscribed.',
          style: AppText.sans(size: 12.5, weight: FontWeight.w500, color: AppColors.ink2, height: 1.5),
        ),
        actions: [
          ProtoButton('OK', small: true, onTap: () => Navigator.of(ctx).pop()),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loadingTemplates) {
      return sheetScaffold(
        context,
        title: 'Send Template',
        icon: Icons.cloud_upload_outlined,
        fullBleed: true,
        body: const SizedBox(
          height: 200,
          child: SkeletonForm(fields: 3, button: false, padding: EdgeInsets.symmetric(horizontal: 20)),
        ),
      );
    }

    final totalRecipients = 1 + _additionalRecipients.length;

    return sheetScaffold(
      context,
      title: 'Send Template',
      icon: Icons.cloud_upload_outlined,
      fullBleed: true,
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 6, 20, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: ProtoButton(
                    'Select Template',
                    icon: Icons.description_outlined,
                    onTap: () async {
                      final picked = await showAppSheet<TemplateDto>(
                        context,
                        SelectTemplateBottomSheet(templates: _allTemplates),
                      );
                      if (picked != null) {
                        setState(() {
                          _selectedTemplate = picked;
                          _varControllers.clear();
                          _fileUrlCtrl.clear();
                        });
                      }
                    },
                  ),
                ),
                if (widget.lead.statusRaw.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  ProtoPill('Status: ${widget.lead.statusRaw}', pal: ProtoPal.grey),
                ],
              ],
            ),
            if (_selectedTemplate != null) ...[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.evaGreen50,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: AppColors.evaGreen200),
                ),
                child: Text.rich(
                  TextSpan(children: [
                    TextSpan(text: 'Selected: ', style: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink)),
                    TextSpan(text: _selectedTemplate!.name, style: AppText.mono(size: 13, weight: FontWeight.w700, color: AppColors.ink)),
                  ]),
                ),
              ),
              if (_selectedTemplate!.variables.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text('Template Variables', style: AppText.sans(size: 15, weight: FontWeight.w700, color: AppColors.ink)),
                const SizedBox(height: 12),
                for (final v in _selectedTemplate!.variables) ...[
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: formInput(
                      _getVarController(v),
                      hint: 'Enter value for $v',
                    ),
                  ),
                ],
              ],
              if (_selectedTemplate!.needsMedia) ...[
                formLabel('Header ${firstLetterCapital(_selectedTemplate!.headerType)} URL'),
                formInput(
                  _fileUrlCtrl,
                  hint: 'Enter ${_selectedTemplate!.headerType} URL',
                ),
              ],
            ],

            formLabel('Primary Mobile Number'),
            AbsorbPointer(
              child: Container(
                height: 48,
                alignment: Alignment.centerLeft,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  color: AppColors.surface2,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppColors.line, width: 1.5),
                ),
                child: Text(
                  widget.lead.countryCode.isNotEmpty
                      ? '+${widget.lead.countryCode} ${widget.lead.mobile}'
                      : widget.lead.mobile,
                  style: protoInputText,
                ),
              ),
            ),

            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(child: Text('Additional Recipients', style: AppText.sans(size: 15, weight: FontWeight.w700, color: AppColors.ink))),
                if (_additionalRecipients.length < 3)
                  GestureDetector(
                    onTap: () {
                      setState(() {
                        _additionalRecipients.add(_AdditionalRecipientInput());
                      });
                    },
                    child: Text('+ Add Recipient', style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: AppColors.evaGreenDark)),
                  ),
              ],
            ),
            const SizedBox(height: 12),

            for (int i = 0; i < _additionalRecipients.length; i++) ...[
              Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: AppColors.line2),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(child: Text('Recipient ${i + 1}', style: AppText.sans(size: 11, weight: FontWeight.w700, color: AppColors.ink3))),
                        IconButton(
                          tooltip: 'Remove',
                          visualDensity: VisualDensity.compact,
                          onPressed: () {
                            setState(() {
                              _additionalRecipients[i].dispose();
                              _additionalRecipients.removeAt(i);
                            });
                          },
                          icon: const Icon(Icons.delete_outline_rounded, color: AppColors.ink3, size: 18),
                        ),
                      ],
                    ),
                    formInput(
                      _additionalRecipients[i].nameCtrl,
                      hint: 'Name',
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        SizedBox(
                          width: 120,
                          child: formCountryCodeSelect(
                            code: _additionalRecipients[i].countryCode,
                            onChanged: (v) => setState(() => _additionalRecipients[i].countryCode = v),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: formInput(
                            _additionalRecipients[i].mobileCtrl,
                            hint: 'Mobile Number',
                            keyboard: TextInputType.phone,
                            formatters: [FilteringTextInputFormatter.digitsOnly],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    GestureDetector(
                      onTap: () => setState(() => _additionalRecipients[i].createAsLead = !_additionalRecipients[i].createAsLead),
                      child: Row(
                        children: [
                          Icon(
                            _additionalRecipients[i].createAsLead
                                ? Icons.check_box_rounded
                                : Icons.check_box_outline_blank_rounded,
                            size: 20,
                            color: _additionalRecipients[i].createAsLead ? AppColors.evaGreen : const Color(0xFFC9D2C6),
                          ),
                          const SizedBox(width: 8),
                          Text('Create as Lead', style: AppText.sans(size: 14, weight: FontWeight.w600, color: AppColors.ink)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 2),
          ],
        ),
      ),
      footer: Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 2 + MediaQuery.of(context).padding.bottom),
        child: Row(
          children: [
            Expanded(
              flex: 5,
              child: ProtoButton.soft('Reset', onTap: _reset),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 7,
              child: ProtoButton(
                _sending ? 'Sending...' : 'Send to ($totalRecipients)',
                icon: Icons.send_rounded,
                busy: _sending,
                onTap: _sending ? () {} : _send,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class SelectTemplateBottomSheet extends StatefulWidget {
  final List<TemplateDto> templates;
  const SelectTemplateBottomSheet({super.key, required this.templates});
  State<SelectTemplateBottomSheet> createState() => _SelectTemplateBottomSheetState();
}

class _SelectTemplateBottomSheetState extends State<SelectTemplateBottomSheet> {
  String _category = 'ALL';
  String _searchQuery = '';
  final _searchCtrl = TextEditingController();
  List<TemplateDto> _fetchedTemplates = [];
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _fetchedTemplates = widget.templates;
    _searchCtrl.addListener(() {
      setState(() {
        _searchQuery = _searchCtrl.text;
      });
    });
    if (_fetchedTemplates.isEmpty) {
      _loadTemplates();
    }
  }

  Future<void> _loadTemplates() async {
    setState(() => _loading = true);
    try {
      final composeRepo = AppScope.of(context).compose;
      final tpls = await composeRepo.fetchApprovedTemplates();
      if (mounted) {
        setState(() {
          _fetchedTemplates = tpls;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _fetchedTemplates.where((t) {
      if (_category != 'ALL' && !t.category.toUpperCase().contains(_category)) return false;
      if (_searchQuery.isNotEmpty) {
        return t.name.toLowerCase().contains(_searchQuery.toLowerCase()) ||
            t.message.toLowerCase().contains(_searchQuery.toLowerCase());
      }
      return true;
    }).toList();
    int countFor(String value) => value == 'ALL' ? _fetchedTemplates.length : _fetchedTemplates.where((t) => t.category.toUpperCase().contains(value)).length;

    return sheetScaffold(
      context,
      title: 'Select template',
      icon: Icons.article_outlined,
      fullBleed: true,
      body: SizedBox(
        height: MediaQuery.of(context).size.height * 0.7,
        child: Column(
          children: [
            // `.ltabs` with a count pill on each tab
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  _tab('All', 'ALL', countFor('ALL')),
                  _tab('Marketing', 'MARKETING', countFor('MARKETING')),
                  _tab('Utility', 'UTILITY', countFor('UTILITY')),
                  _tab('Authentication', 'AUTHENTICATION', countFor('AUTHENTICATION')),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: ProtoSearchBox(controller: _searchCtrl, hint: 'Search templates...'),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: _loading
                  ? const SkeletonCards(count: 4, lines: 1, chips: false, padding: EdgeInsets.symmetric(horizontal: 20))
                  : filtered.isEmpty
                      ? const ProtoEmptyState(icon: Icons.description_outlined, title: 'No templates found')
                      : ListView.builder(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          itemCount: filtered.length,
                          itemBuilder: (ctx, index) {
                            final t = filtered[index];
                            IconData icon = Icons.text_fields_rounded;
                            String typeLabel = t.headerType.toUpperCase();
                            if (t.headerType.toLowerCase() == 'image') {
                              icon = Icons.image_outlined;
                            } else if (t.headerType.toLowerCase() == 'video') {
                              icon = Icons.videocam_outlined;
                            } else if (t.headerType.toLowerCase() == 'file' || t.headerType.toLowerCase() == 'document') {
                              icon = Icons.description_outlined;
                            }

                            // `.opt`: a bordered option row
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: Material(
                                color: Colors.white,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(18),
                                  side: const BorderSide(color: AppColors.line, width: 1.5),
                                ),
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(18),
                                  onTap: () => Navigator.of(context).pop(t),
                                  child: Padding(
                                    padding: const EdgeInsets.all(14),
                                    child: Row(
                                      children: [
                                        ProtoTile(icon, size: 42, pal: (AppColors.evaGreen50, AppColors.evaGreen)),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Text(t.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.mono(size: 12, weight: FontWeight.w700, color: AppColors.ink)),
                                              const SizedBox(height: 3),
                                              Text(t.message, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.sans(size: 11.5, weight: FontWeight.w500, color: AppColors.ink2)),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Column(
                                          crossAxisAlignment: CrossAxisAlignment.end,
                                          children: [
                                            ProtoPill(typeLabel, pal: ProtoPal.grey),
                                            const SizedBox(height: 6),
                                            Container(
                                              width: 30,
                                              height: 30,
                                              decoration: const BoxDecoration(color: AppColors.evaGreen, shape: BoxShape.circle),
                                              child: const Icon(Icons.chevron_right_rounded, color: Colors.white, size: 18),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tab(String label, String value, int count) {
    final active = _category == value;
    return GestureDetector(
      onTap: () => setState(() => _category = value),
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.only(left: 4, right: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 6),
            Row(mainAxisSize: MainAxisSize.min, children: [
              Text(
                label,
                style: AppText.display(size: 14, weight: FontWeight.w600, letterSpacing: -0.2, color: active ? AppColors.ink : AppColors.ink4),
              ),
              const SizedBox(width: 5),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(color: AppColors.surface2, borderRadius: BorderRadius.circular(999)),
                child: Text('$count', style: AppText.sans(size: 10.5, weight: FontWeight.w800, color: AppColors.ink2)),
              ),
            ]),
            const SizedBox(height: 7),
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              height: 3,
              width: active ? 28 : 0,
              decoration: BoxDecoration(color: AppColors.evaGreen, borderRadius: BorderRadius.circular(3)),
            ),
            const SizedBox(height: 6),
          ],
        ),
      ),
    );
  }
}

String firstLetterCapital(String str) {
  if (str.isEmpty) return '';
  return str[0].toUpperCase() + str.substring(1);
}

// ---------------------------------------------------------------------------
// Leads → Settings (Reminders / Configuration / Webhooks / Quick Reply)
// ---------------------------------------------------------------------------

/// The key the server gives a custom lead field named [name] — the web's
/// `custom_${name.trim().toLowerCase().replace(/\s+/g, "_")}`.
String customLeadFieldKey(String name) => 'custom_${name.trim().toLowerCase().replaceAll(RegExp(r'\s+'), '_')}';

/// A quick reply's id, as the web uses it (`_id`). The server can send it
/// as a plain string or as a raw database id `{"$oid": "…"}`; reading the
/// latter with toString() gave "{$oid: …}", so edits went to the wrong address.
String quickReplyId(Map<String, dynamic> q) {
  final raw = q['_id'] ?? q['id'];
  if (raw is Map) return (raw['\$oid'] ?? raw['_id'] ?? raw['id'] ?? '').toString().trim();
  return (raw ?? '').toString().trim();
}

/// The web's built-in lead statuses. They can't be removed from the Status list.
const List<String> kBuiltInLeadStatuses = ['New Lead', 'Hot', 'Warm', 'Cold', 'Invalid'];
bool isBuiltInLeadStatus(String fieldKey, String option) => fieldKey == 'status' && kBuiltInLeadStatuses.contains(option);

/// Leads › Settings › Reminders: the web's three alerts, in its order.
typedef LeadReminderAlert = ({String key, String title, String description, String recipient, IconData icon});
const List<LeadReminderAlert> kLeadReminderAlerts = [
  (
    key: 'businessAlert',
    title: 'Business Alert',
    description: 'Track and manage all new leads in your system with real-time updates.',
    recipient: 'Agent Contact Number',
    icon: Icons.calendar_today_outlined,
  ),
  (
    key: 'newLeadCreationAlert',
    title: 'New Lead Creation Alert',
    description: 'Monitor lead progression and send automated updates.',
    recipient: 'Primary Contact',
    icon: Icons.notifications_none_rounded,
  ),
  (
    key: 'convertedCustomerAlert',
    title: 'Converted as Customer Alert',
    description: 'Automatically message the lead when they are converted to a customer.',
    recipient: 'Primary Contact',
    icon: Icons.event_available_outlined,
  ),
];

/// One reminder alert's settings on screen.
class _AlertSlot {
  bool active = false;
  TemplateDto? template;
  Map<String, String> mappings = {};
  bool expanded = false;
  bool saving = false;
  /// New Lead Creation Alert only: its three follow-ups, as on the web.
  List<LeadFollowUp> followUps = leadFollowUpsFrom(null);

  /// The alert exactly as the server last returned it. Turning the alert on
  /// or off, or saving it, sends this back with the changes on top, so parts
  /// set on the web (follow-ups, files, variable values) aren't wiped.
  Map<String, dynamic> stored = {};
}

/// The template as an alert stores it. The web saves the whole approved
/// template (its language, components and so on, which the server needs to
/// send the WhatsApp message); the app used to save only a few fields of it,
/// so alerts set up in the app were never delivered.
Map<String, dynamic> leadAlertTemplate(TemplateDto tpl) => {
      'id': tpl.id,
      'name': tpl.name,
      'headerType': tpl.headerType,
      'category': tpl.category,
      'message': tpl.message,
      ...tpl.raw,
    };

/// An alert is ON only when the server says `active: true`, as on the web:
/// a missing setting means OFF.
bool leadAlertIsOn(Object? raw) {
  if (raw is! Map) return false;
  final v = raw['active'];
  return v == true || v?.toString().toLowerCase() == 'true';
}

/// The stored alert without the server's own bookkeeping, ready to be sent
/// back as `alertData`. For the Business Alert it also drops the fixed agent
/// and number older app builds saved: as on the web, that alert always goes
/// to the lead's assigned agent.
Map<String, dynamic> _alertDataBase(Map<String, dynamic> stored, {bool business = false}) {
  final data = Map<String, dynamic>.from(stored)..remove('_id')..remove('__v');
  if (business) {
    data..remove('agent')..remove('recipientNumber');
    final form = data['formData'];
    if (form is Map) {
      data['formData'] = Map<String, dynamic>.from(form)..remove('agent')..remove('recipientNumber');
    }
  }
  return data;
}

class LeadsSettingsView extends StatefulWidget {
  final int tab;
  final ValueChanged<int>? onChanged;
  const LeadsSettingsView({super.key, this.tab = 0, this.onChanged});
  @override
  State<LeadsSettingsView> createState() => _LeadsSettingsViewState();
}

class _LeadsSettingsViewState extends State<LeadsSettingsView> {
  List<TemplateDto> _approvedTemplates = [];

  // Reminders: the web's three alerts, each with its own template and state.
  final Map<String, _AlertSlot> _alertSlots = {
    for (final a in kLeadReminderAlerts) a.key: _AlertSlot(),
  };
  _AlertSlot _slot(String alertType) => _alertSlots[_alertKey(alertType)]!;
  static String _alertKey(String alertType) => alertType == 'reminderConfiguration' ? 'businessAlert' : alertType;

  // Configuration — loaded from GET /lead-configuration (leadFields array)
  List<Map<String, dynamic>> _leadFields = [];
  bool _cfgAdding = false; // an Add is in flight: further taps are ignored
  bool _cfgLoading = false;
  int _cfgSubTab = 0; // 0 = Lead Fields, 1 = Dropdown Fields
  String _cfgSearch = '';
  // add-field controls
  final TextEditingController _cfgNameCtrl = TextEditingController();
  String _cfgFieldType = 'input'; // input | textarea | select
  // per-dropdown add-option input controllers (keyed by fieldKey)
  final Map<String, TextEditingController> _optionCtrl = {};

  // Real quick replies: (id, title, message). Loaded from /lead-configuration/quick-replies.
  List<({String id, String title, String message})> _quickReplies = [];

  // Webhook state
  String _webhookUrl = '';
  bool _webhookEditMode = false;
  String _webhookEventType = 'All'; // 'All' | 'Custom'
  Map<String, bool> _webhookEvents = {
    'leadCreation': true,
    'leadUpdation': true,
    'leadDeletion': true,
    'convertedToCustomer': true,
  };
  List<Map<String, String>> _webhookHeaders = [{'key': '', 'value': ''}];
  bool _webhookTesting = false;

  // Assignment mode state
  String _assignmentMode = 'manual';
  bool _assignmentLoading = false;

  @override
  void dispose() {
    _cfgNameCtrl.dispose();
    for (final c in _optionCtrl.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadConfig());
  }

  Future<void> _loadConfig() async {
    final repo = AppScope.of(context).leads;
    final composeRepo = AppScope.of(context).compose;

    // Assignment mode
    try {
      final mode = await repo.fetchAssignmentMode();
      if (mounted) {
        setState(() => _assignmentMode = (mode == 'round_robin') ? 'round_robin' : 'manual');
      }
    } catch (_) {
      if (mounted) {
        setState(() => _assignmentMode = 'manual');
      }
    }

    // Quick replies
    try {
      final qr = await repo.fetchQuickReplies();
      if (mounted) {
        setState(() => _quickReplies = qr.map((q) => (
          id: quickReplyId(q),
          title: (q['title'] ?? '').toString(),
          message: (q['message'] ?? '').toString(),
        )).toList());
      }
    } catch (_) {}

    // Webhook
    try {
      final wh = await repo.fetchWebhook();
      if (mounted) {
        setState(() {
          _webhookUrl = (wh['url'] ?? '').toString();
          _webhookEventType = (wh['eventType'] ?? 'All').toString();
          if (wh['events'] is Map) {
            final ev = wh['events'] as Map;
            _webhookEvents = {
              'leadCreation': ev['leadCreation'] == true,
              'leadUpdation': ev['leadUpdation'] == true,
              'leadDeletion': ev['leadDeletion'] == true,
              'convertedToCustomer': ev['convertedToCustomer'] == true,
            };
          }
          if (wh['headerParameters'] is List) {
            final headers = (wh['headerParameters'] as List).whereType<Map>().map((h) => {
              'key': (h['key'] ?? '').toString(),
              'value': (h['value'] ?? '').toString(),
            }).toList();
            _webhookHeaders = headers.isEmpty ? [{'key': '', 'value': ''}] : headers;
          }
        });
      }
    } catch (_) {}

    // Templates & Alerts
    try {
      final results = await Future.wait([
        composeRepo.fetchApprovedTemplates().catchError((_) => <TemplateDto>[]),
        repo.fetchAlerts().catchError((_) => <String, dynamic>{}),
      ]);
      final tpls = results[0] as List<TemplateDto>;
      final al = results[1] as Map<String, dynamic>;

      if (mounted) {
        setState(() {
          _approvedTemplates = tpls;
          for (final a in kLeadReminderAlerts) {
            // Read the same entry the web reads: alerts.<key>.
            final raw = al[a.key];
            final slot = _alertSlots[a.key]!;
            slot
              ..active = false
              ..template = null
              ..mappings = {}
              ..stored = {}
              ..followUps = leadFollowUpsFrom(null);
            if (raw is! Map || raw.isEmpty) continue;
            slot.stored = Map<String, dynamic>.from(raw);
            slot.followUps = leadFollowUpsFrom(raw);
            slot.active = leadAlertIsOn(raw);
            final tid = (raw['templateId'] ?? raw['id'] ?? (raw['template'] is Map ? (raw['template']['id'] ?? raw['template']['_id']) : '') ?? '').toString();
            final tname = (raw['templateName'] ?? (raw['template'] is Map ? raw['template']['name'] : raw['template']) ?? '').toString();
            slot.template = tpls.cast<TemplateDto?>().firstWhere(
              (t) => (tid.isNotEmpty && t!.id == tid) || (tname.isNotEmpty && t!.name == tname),
              orElse: () => null,
            );
            // Saved on the web with a template no longer in the list: still
            // show it as the alert's template.
            if (slot.template == null && raw['template'] is Map && '${raw['template']['name'] ?? ''}'.isNotEmpty) {
              slot.template = TemplateDto.fromJson(Map<String, dynamic>.from(raw['template'] as Map));
            }
            final rawMap = raw['variableMappings'] ?? raw['formData']?['variableMappings'];
            if (rawMap is Map) {
              slot.mappings = Map<String, String>.from(rawMap.map((k, v) => MapEntry(k.toString(), v.toString())));
            }
          }
        });
      }
    } catch (_) {}

    // Lead fields (for Configuration tab)
    await _reloadFields();
  }

  Future<void> _reloadFields() async {
    if (!mounted) return;
    setState(() => _cfgLoading = true);
    try {
      final fields = await AppScope.of(context).leads.fetchLeadFields();
      if (mounted) setState(() => _leadFields = fields);
    } catch (_) {} finally {
      if (mounted) setState(() => _cfgLoading = false);
    }
  }

  /// Turning an alert on or off asks first, both ways, as on the web; then a
  /// message says it worked, or the switch goes back if saving failed.
  Future<void> _toggleAlert(String alertType, bool active) async {
    final slot = _slot(alertType);
    if (slot.active == active) return;
    // An alert switched on with no template has nothing to send: the server
    // then quietly sends nothing. Ask for the template first.
    if (active && slot.template == null && slot.stored['template'] == null) {
      AppNav.of(context).toast('Please select a template first');
      return;
    }

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => protoConfirmDialog(
        title: 'Confirm Change',
        text: 'Are you sure you want to turn ${active ? 'ON' : 'OFF'} this alert?',
        cancelLabel: 'No',
        onCancel: () => Navigator.pop(ctx, false),
        okLabel: 'Yes',
        onOk: () => Navigator.pop(ctx, true),
      ),
    );
    if (confirm != true || !mounted) return;

    setState(() => slot.active = active);

    final tpl = slot.template;
    final map = slot.mappings;
    final title = kLeadReminderAlerts.firstWhere((a) => a.key == _alertKey(alertType)).title;
    final nav = AppNav.of(context);

    final repo = AppScope.of(context).leads;
    // Only the switch changes: everything else stays as it was saved.
    final data = _alertDataBase(slot.stored, business: _alertKey(alertType) == 'businessAlert')
      ..['active'] = active
      ..['enabled'] = active;
    if (slot.stored.containsKey('status')) data['status'] = active ? 'active' : 'inactive';
    final storedTpl = slot.stored['template'];
    if (tpl != null && storedTpl == null) {
      data['template'] = leadAlertTemplate(tpl);
      data['formData'] = {'selectedVariableValuesObj': <String, dynamic>{}, 'fileUrl': '', 'variableMappings': map};
      data['variableMappings'] = map;
    } else if (tpl != null && tpl.raw['language'] != null && storedTpl is Map && storedTpl['language'] == null && '${storedTpl['id'] ?? storedTpl['_id'] ?? ''}' == tpl.id) {
      // An alert saved by an older app build holds a cut-down template the
      // server can't send with: store the whole one, as the web does.
      data['template'] = leadAlertTemplate(tpl);
    }

    // As on the web, switching the New Lead Creation Alert also sends its
    // follow-ups.
    if (_alertKey(alertType) == 'newLeadCreationAlert') {
      data['followUps'] = [for (final f in slot.followUps) f.toJson()];
    }
    try {
      await repo.saveAlert(alertType, data);
    } catch (_) {
      if (mounted) setState(() => slot.active = !active);
      nav.toast('Failed to ${active ? 'activate' : 'deactivate'} $title');
      return;
    }
    slot.stored = data;
    nav.toast('$title ${active ? 'activated' : 'deactivated'} successfully!');
    await _confirmAlertSaved(alertType, title);
  }

  /// Reads the alerts back after a change, as the web does, so the switch
  /// shows what the server really kept. If it didn't keep the change, say so
  /// now instead of the switch quietly flipping back later.
  Future<void> _confirmAlertSaved(String alertType, String title) async {
    final slot = _slot(alertType);
    final wanted = slot.active;
    Map<String, dynamic> al;
    try {
      al = await AppScope.of(context).leads.fetchAlerts();
    } catch (_) {
      return; // Can't check right now; keep what the user chose.
    }
    if (!mounted) return;
    final raw = al[_alertKey(alertType)];
    final kept = leadAlertIsOn(raw);
    setState(() {
      slot.active = kept;
      slot.stored = raw is Map ? Map<String, dynamic>.from(raw) : {};
    });
    if (kept != wanted) {
      appToast(context, "Couldn't save $title: the server kept it ${kept ? 'ON' : 'OFF'}. Please try again.", isError: true);
    }
  }

  Future<void> _saveAlertConfig(String alertType) async {
    final isBiz = _alertKey(alertType) == 'businessAlert';
    final slot = _slot(alertType);
    final tpl = slot.template;
    final map = slot.mappings;
    final active = slot.active;

    if (tpl == null) {
      appToast(context, 'Please select a template first', isError: true);
      return;
    }

    for (final v in tpl.variables) {
      if ((map[v] ?? '').isEmpty) {
        appToast(context, 'Please map variable "$v"', isError: true);
        return;
      }
    }

    final isNewLead = _alertKey(alertType) == 'newLeadCreationAlert';
    if (isNewLead) {
      final err = leadFollowUpsError(slot.followUps, (t) => TemplateDto.fromJson(t).variables);
      if (err != null) {
        appToast(context, err, isError: true);
        return;
      }
    }

    setState(() => slot.saving = true);

    final base = _alertDataBase(slot.stored, business: isBiz);
    final storedForm = base['formData'];
    try {
      await AppScope.of(context).leads.saveAlert(alertType, {
        ...base,
        'active': active,
        'enabled': active,
        'status': active ? 'active' : 'inactive',
        'recipientType': isBiz ? 'agent' : 'primary_contact',
        'templateName': tpl.name,
        'templateId': tpl.id,
        'template': leadAlertTemplate(tpl),
        'formData': {
          // The web's form fields, which the server reads when it sends.
          'selectedVariableValuesObj': <String, dynamic>{},
          'fileUrl': '',
          if (storedForm is Map) ...Map<String, dynamic>.from(storedForm),
          'variableMappings': map,
          'templateName': tpl.name,
          'templateId': tpl.id,
          // As on the web: no fixed number — the alert goes to whichever
          // agent the lead is assigned to.
          if (isBiz) 'agentPhone': '',
        },
        'variableMappings': map,
        if (isNewLead) 'followUps': [for (final f in slot.followUps) f.toJson()],
      });
      if (mounted) appToast(context, 'Alert configuration saved successfully');
      if (mounted) {
        final title = kLeadReminderAlerts.firstWhere((a) => a.key == _alertKey(alertType)).title;
        await _confirmAlertSaved(alertType, title);
      }
    } catch (e) {
      if (mounted) appToast(context, 'Failed to save alert: ${e.toString().replaceFirst('Exception: ', '')}', isError: true);
    } finally {
      if (mounted) setState(() => slot.saving = false);
    }
  }

  Future<void> _resetAlertConfig(String alertType) async {
    final slot = _slot(alertType);
    final alertName = kLeadReminderAlerts.firstWhere((a) => a.key == _alertKey(alertType)).title;

    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => protoConfirmDialog(
        title: 'Reset Configuration',
        text: 'Reset $alertName? This will clear the selected template and settings.',
        cancelLabel: 'Cancel',
        onCancel: () => Navigator.pop(context, false),
        okLabel: 'Yes, Reset',
        onOk: () => Navigator.pop(context, true),
        danger: true,
      ),
    );
    if (ok != true || !mounted) return;

    try {
      await AppScope.of(context).leads.deleteAlert(alertType);
      if (mounted) {
        setState(() {
          // As on the web: with its settings cleared, the alert is OFF.
          slot
            ..template = null
            ..mappings = {}
            ..stored = {}
            ..followUps = leadFollowUpsFrom(null)
            ..active = false;
        });
        appToast(context, 'Configuration reset successfully');
      }
    } catch (e) {
      if (mounted) appToast(context, 'Failed to reset: $e', isError: true);
    }
  }

  // ---- Follow-ups (New Lead Creation Alert), as on the web ----

  Widget _followUpsSection(List<LeadFollowUp> all) {
    return Column(
      key: const ValueKey('lead-follow-ups'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Follow-ups', style: AppText.sans(size: 15, weight: FontWeight.w700, color: AppColors.ink)),
        const SizedBox(height: 4),
        Text(
          'Counted from the lead creation date. Hours = hours after creation. Days = days after creation, '
          'sent at the selected time (e.g. 2 days at 10:00 AM on a lead created on the 27th is sent on the 29th at 10:00 AM). '
          'Sent only for leads created with "Send new lead alert message" checked.',
          style: ProtoText.t3().copyWith(height: 1.4),
        ),
        for (final f in all) ...[const SizedBox(height: 10), _followUpCard(all, f)],
      ],
    );
  }

  Widget _followUpCard(List<LeadFollowUp> all, LeadFollowUp f) {
    final canEnable = leadFollowUpCanEnable(all, f.no);
    final tpl = f.template == null ? null : TemplateDto.fromJson(f.template!);
    final types = leadFollowUpDelayTypes(all, f.no);
    final label = AppText.sans(size: 12.5, weight: FontWeight.w700, color: AppColors.ink2);
    return Container(
      key: ValueKey('follow-up-${f.no}'),
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: AppColors.line2)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Text('Follow-up ${f.no}', style: AppText.sans(size: 14, weight: FontWeight.w700, color: AppColors.ink)),
            const SizedBox(width: 8),
            Opacity(
              opacity: f.enabled || canEnable ? 1 : 0.45,
              child: ProtoSwitch(
                value: f.enabled,
                onChanged: f.enabled || canEnable ? (v) => setState(() => setLeadFollowUpEnabled(all, f.no, v)) : null,
              ),
            ),
            const Spacer(),
            ProtoButton.outline(tpl == null ? 'Select Template' : 'Change', small: true, onTap: () => _pickFollowUpTemplate(f)),
          ]),
          if (!f.enabled && !canEnable)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('Set up Follow-up ${f.no - 1} first', style: ProtoText.t3()),
            ),
          const SizedBox(height: 8),
          Text.rich(
            tpl == null
                ? TextSpan(text: 'No template selected', style: ProtoText.t3())
                : TextSpan(children: [
                    TextSpan(text: '${tpl.name}: ', style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: AppColors.ink)),
                    TextSpan(text: tpl.message, style: AppText.sans(size: 12.5, weight: FontWeight.w500, color: AppColors.ink2)),
                  ]),
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
          ),
          if (tpl != null && '${f.template?['category'] ?? f.template?['type'] ?? tpl.category}'.toUpperCase() == 'MARKETING') ...[
            const SizedBox(height: 6),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Icon(Icons.warning_amber_rounded, size: 16, color: Color(0xFFD97706)),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Marketing template: WhatsApp limits marketing messages per person, so this follow-up may not be delivered. Use a Utility template.',
                  style: AppText.sans(size: 12, weight: FontWeight.w600, color: const Color(0xFFB45309)),
                ),
              ),
            ]),
          ],
          if (f.enabled && f.needsFile) ...[
            const SizedBox(height: 10),
            Row(children: [
              ProtoButton.outline('Upload ${f.headerType} *', small: true, icon: Icons.upload_rounded, onTap: () => _uploadFollowUpFile(f)),
              const SizedBox(width: 8),
              if (f.fileUrl.isNotEmpty)
                Expanded(child: Text('✓ File uploaded successfully', style: AppText.sans(size: 12, weight: FontWeight.w600, color: AppColors.evaGreenDark))),
            ]),
          ],
          if (f.enabled && tpl != null)
            for (final v in tpl.variables)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(children: [
                  SizedBox(width: 64, child: Text('{{$v}} :', style: AppText.mono(size: 12.5, color: AppColors.ink))),
                  const SizedBox(width: 8),
                  Expanded(
                    child: formSelect<String>(
                      value: (f.mappings[v] ?? '').isNotEmpty ? f.mappings[v] : null,
                      placeholder: 'Select lead field to map',
                      options: _kLeadVariableOptions,
                      onChanged: (val) => setState(() => f.mappings[v] = val),
                    ),
                  ),
                ]),
              ),
          if (f.enabled) ...[
            const SizedBox(height: 10),
            Text('Delay Type', style: label),
            const SizedBox(height: 4),
            formSelect<String>(
              value: f.delayType,
              placeholder: 'Select delay type',
              options: [for (final t in types) (t, t == 'days' ? 'Days' : 'Hours')],
              onChanged: (t) => setState(() => setLeadFollowUpDelayType(all, f.no, t)),
            ),
            if (f.delayType == 'hours') ...[
              const SizedBox(height: 8),
              Text('Delay Value', style: label),
              const SizedBox(height: 4),
              formSelect<int>(
                value: f.delayValue,
                placeholder: 'Select hours',
                options: [for (var h = 1; h <= 23; h++) (h, '$h hour${h == 1 ? '' : 's'}')],
                onChanged: (h) => setState(() => f.delayValue = h),
              ),
            ],
            if (f.delayType == 'days') ...[
              const SizedBox(height: 8),
              Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Days', style: label),
                    const SizedBox(height: 4),
                    formSelect<int>(
                      value: f.delayValue,
                      placeholder: 'Days',
                      options: [for (var d = 1; d <= 30; d++) (d, '$d')],
                      onChanged: (d) => setState(() => f.delayValue = d),
                    ),
                  ]),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Time', style: label),
                    const SizedBox(height: 4),
                    ProtoButton.outline(
                      (f.time ?? '').isEmpty ? 'Select time' : _followUpTimeText(f.time!),
                      small: true,
                      icon: Icons.schedule_rounded,
                      onTap: () => _pickFollowUpTime(f),
                    ),
                  ]),
                ),
              ]),
            ],
          ],
        ],
      ),
    );
  }

  static String _followUpTimeText(String hhmm) {
    final p = hhmm.split(':').map((x) => int.tryParse(x) ?? 0).toList();
    final h = p[0], m = p.length > 1 ? p[1] : 0;
    return '${h % 12 == 0 ? 12 : h % 12}:${m.toString().padLeft(2, '0')} ${h < 12 ? 'AM' : 'PM'}';
  }

  Future<void> _pickFollowUpTemplate(LeadFollowUp f) async {
    final picked = await showAppSheet<TemplateDto>(context, SelectTemplateBottomSheet(templates: _approvedTemplates));
    if (picked == null || !mounted) return;
    setState(() {
      final prev = f.mappings;
      final changed = '${f.template?['id'] ?? f.template?['_id'] ?? ''}' != picked.id;
      f
        ..template = leadAlertTemplate(picked)
        ..mappings = {for (final v in picked.variables) v: prev[v] ?? ''};
      if (changed) {
        f
          ..fileUrl = ''
          ..fileList = [];
      }
    });
  }

  Future<void> _pickFollowUpTime(LeadFollowUp f) async {
    final p = (f.time ?? '10:00').split(':').map((x) => int.tryParse(x) ?? 0).toList();
    final t = await showTimePicker(context: context, initialTime: TimeOfDay(hour: p[0], minute: p.length > 1 ? p[1] : 0));
    if (t == null || !mounted) return;
    setState(() => f.time = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}');
  }

  /// The template's header file, uploaded where the web uploads it.
  Future<void> _uploadFollowUpFile(LeadFollowUp f) async {
    final type = switch (f.headerType) { 'image' => FileType.image, 'video' => FileType.video, _ => FileType.any };
    final res = await FilePicker.platform.pickFiles(type: type, withData: true);
    final file = res?.files.single;
    if (file == null || file.bytes == null || !mounted) return;
    final compose = AppScope.of(context).compose;
    try {
      final url = await compose.uploadMedia(file.bytes!, file.name);
      if (!mounted) return;
      if (url == null || url.isEmpty) throw Exception('no file URL');
      setState(() {
        f
          ..fileUrl = url
          ..fileList = [
            {'uid': '-1', 'name': file.name, 'status': 'done', 'url': url}
          ];
      });
      appToast(context, '${file.name} file uploaded successfully.', isSuccess: true);
    } catch (_) {
      if (mounted) appToast(context, '${file.name} file upload failed.', isError: true);
    }
  }

  Future<void> _selectTemplateForAlert(String alertType) async {
    final slot = _slot(alertType);
    final picked = await showAppSheet<TemplateDto>(
      context,
      SelectTemplateBottomSheet(templates: _approvedTemplates),
    );
    if (picked != null && mounted) {
      setState(() {
        final prevMap = slot.mappings;
        slot
          ..template = picked
          ..mappings = {for (final v in picked.variables) v: prevMap[v] ?? ''};
      });
    }
  }

  Future<void> _setAssignmentMode(String mode) async {
    if (_assignmentMode == mode && !_assignmentLoading) return;
    setState(() {
      _assignmentMode = mode;
      _assignmentLoading = true;
    });
    try {
      await AppScope.of(context).leads.saveAssignmentMode(mode);
      if (mounted) {
        appToast(
          context,
          mode == 'round_robin'
              ? 'Round Robin assignment mode activated'
              : 'Manual assignment mode activated',
        );
      }
    } catch (e) {
      if (mounted) appToast(context, 'Failed to save assignment mode: $e');
    } finally {
      if (mounted) setState(() => _assignmentLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return _body();
  }

  Widget _body() {
    switch (widget.tab) {
      case 0:
        return _reminders();
      case 1:
        return _configuration();
      case 2:
        return _webhooks();
      case 3:
        return _quickReply();
      case 4:
        return _assignmentModeView();
      default:
        return const SizedBox.shrink();
    }
  }

  Widget _reminders() => ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        children: [
          for (final a in kLeadReminderAlerts) ...[
            if (a != kLeadReminderAlerts.first) const SizedBox(height: 12),
            _alertCard(
              icon: a.icon,
              title: a.title,
              desc: a.description,
              recipientLabel: a.recipient,
              value: _alertSlots[a.key]!.active,
              onChanged: (v) => _toggleAlert(a.key, v),
              template: _alertSlots[a.key]!.template,
              variableMappings: _alertSlots[a.key]!.mappings,
              onSelectTemplate: () => _selectTemplateForAlert(a.key),
              onSave: () => _saveAlertConfig(a.key),
              onReset: () => _resetAlertConfig(a.key),
              isSaving: _alertSlots[a.key]!.saving,
              expanded: _alertSlots[a.key]!.expanded,
              onToggleExpand: () => setState(() => _alertSlots[a.key]!.expanded = !_alertSlots[a.key]!.expanded),
              extra: a.key == 'newLeadCreationAlert' ? _followUpsSection(_alertSlots[a.key]!.followUps) : null,
            ),
          ],
        ],
      );

  // ---- Configuration ----
  Widget _configuration() {
    // sub-tab selector (`segTabs` → text tabs)
    Widget subTabBar = Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: Row(children: [
        _cfgTabPill('Lead Fields', 0),
        const SizedBox(width: 18),
        _cfgTabPill('Dropdown Fields', 1),
      ]),
    );

    if (_cfgLoading) {
      return Column(children: [
        subTabBar,
        const Expanded(child: SkeletonList(avatarSize: 24, padding: EdgeInsets.only(top: 12))),
      ]);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        subTabBar,
        const SizedBox(height: 12),
        Expanded(child: _cfgSubTab == 0 ? _leadFieldsTab() : _dropdownFieldsTab()),
      ],
    );
  }

  Widget _cfgTabPill(String label, int i) {
    final active = _cfgSubTab == i;
    return GestureDetector(
      onTap: () => setState(() => _cfgSubTab = i),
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

  // ---- Lead Fields sub-tab ----
  Widget _leadFieldsTab() {
    final q = _cfgSearch.toLowerCase();
    final visible = _leadFields.where((f) {
      final name = (f['fieldName'] ?? f['name'] ?? '').toString();
      return q.isEmpty || name.toLowerCase().contains(q);
    }).toList();

    return Column(
      children: [
        // Search + Add row
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(children: [
            // Search
            ProtoSearchBox(hint: 'Search fields...', onChanged: (v) => setState(() => _cfgSearch = v)),
            const SizedBox(height: 12),
            // Custom field name + type + Add
            Row(children: [
              Expanded(
                child: TextField(
                  controller: _cfgNameCtrl,
                  style: protoInputText,
                  decoration: protoInputDecoration(hint: 'Custom field name'),
                ),
              ),
              const SizedBox(width: 8),
              // Type selector (`select.input`)
              Container(
                width: 120,
                height: 48,
                padding: const EdgeInsets.only(left: 14, right: 8),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: AppColors.line, width: 1.5)),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    value: _cfgFieldType,
                    isExpanded: true,
                    items: const [
                      DropdownMenuItem(value: 'input', child: Text('Input')),
                      DropdownMenuItem(value: 'textarea', child: Text('Textarea')),
                      DropdownMenuItem(value: 'select', child: Text('Dropdown')),
                    ],
                    onChanged: (v) { if (v != null) setState(() => _cfgFieldType = v); },
                    style: protoInputText,
                    borderRadius: BorderRadius.circular(14),
                    icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 20, color: AppColors.ink3),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              ProtoButton('Add', icon: Icons.add_rounded, small: true, busy: _cfgAdding, onTap: _cfgAdding ? null : _addCustomField),
            ]),
          ]),
        ),
        const SizedBox(height: 12),
        // Hint
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Align(alignment: Alignment.centerLeft, child: Text('Input — e.g. Name, Email, Phone Number.', style: ProtoText.t3())),
        ),
        const SizedBox(height: 12),
        // Fields list
        Expanded(
          child: visible.isEmpty
              ? const ProtoEmptyState(icon: Icons.list_rounded, title: 'No fields found')
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                  itemCount: visible.length,
                  separatorBuilder: (c, idx) => const SizedBox(height: 12),
                  itemBuilder: (c, idx) => _apiFieldRow(visible[idx], idx),
                ),
        ),
      ],
    );
  }

  Widget _apiFieldRow(Map<String, dynamic> f, int displayIdx) {
    final key = (f['fieldKey'] ?? '').toString();
    final name = (f['fieldName'] ?? f['name'] ?? key).toString();
    final type = (f['fieldType'] ?? 'input').toString();
    final display = f['displayInTable'] == true;
    final mandatory = f['mandatory'] == true;
    final isCustom = key.startsWith('custom_');
    // Always-mandatory keys
    const alwaysMandatory = {'name', 'status', 'source', 'assigned', 'countryCode', 'mobile'};
    final locked = alwaysMandatory.contains(key);
    final small = AppText.sans(size: 10, weight: FontWeight.w500, color: AppColors.ink3);

    return AppCard(
      padding: const EdgeInsets.all(12),
      child: Row(children: [
        // `.sno` index badge
        Container(
          width: 26, height: 26,
          alignment: Alignment.center,
          decoration: const BoxDecoration(color: AppColors.surface3, shape: BoxShape.circle),
          child: Text('${displayIdx + 1}', style: AppText.sans(size: 11, weight: FontWeight.w800, color: AppColors.ink)),
        ),
        const SizedBox(width: 18),
        // Name + type badge
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.sans(size: 15, weight: FontWeight.w700, color: AppColors.ink)),
          const SizedBox(height: 4),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            decoration: BoxDecoration(
              color: type == 'select' ? ProtoPal.green.$1 : ProtoPal.grey.$1,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(type == 'select' ? 'Dropdown' : _capitalize(type), style: AppText.sans(size: 10.5, weight: FontWeight.w800, color: type == 'select' ? ProtoPal.green.$2 : ProtoPal.grey.$2)),
          ),
        ])),
        const SizedBox(width: 10),
        // Display toggle
        Column(mainAxisSize: MainAxisSize.min, children: [
          Text('Display', style: small),
          const SizedBox(height: 2),
          ProtoSwitch(value: display, onChanged: locked ? null : (v) => _toggleFieldDisplay(key, f, v)),
        ]),
        const SizedBox(width: 10),
        // Required toggle
        Column(mainAxisSize: MainAxisSize.min, children: [
          Text('Required', style: small),
          const SizedBox(height: 2),
          ProtoSwitch(value: mandatory || locked, onChanged: (locked || !display) ? null : (v) => _toggleFieldMandatory(key, f, v)),
        ]),
        // Delete (custom fields only)
        if (isCustom) ...[
          const SizedBox(width: 2),
          IconButton(
            onPressed: () => _deleteCustomField(key, name),
            tooltip: 'Delete field',
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.delete_outline_rounded, size: 18, color: AppColors.danger),
          ),
        ],
      ]),
    );
  }

  Future<void> _toggleFieldDisplay(String key, Map<String, dynamic> f, bool newVal) async {
    // Optimistic update
    setState(() => f['displayInTable'] = newVal);
    try {
      await AppScope.of(context).leads.updateField(key, {'displayInTable': newVal});
    } catch (e) {
      setState(() => f['displayInTable'] = !newVal);
      if (mounted) AppNav.of(context).toast('Failed to update field');
    }
  }

  Future<void> _toggleFieldMandatory(String key, Map<String, dynamic> f, bool newVal) async {
    setState(() => f['mandatory'] = newVal);
    try {
      await AppScope.of(context).leads.updateField(key, {'mandatory': newVal});
    } catch (e) {
      setState(() => f['mandatory'] = !newVal);
      if (mounted) AppNav.of(context).toast('Failed to update field');
    }
  }

  /// Adds a custom lead field — once per submission. A second tap while
  /// saving is ignored, and (as on the web) a field whose key already exists
  /// is refused, so one Add never leaves two identical fields.
  Future<void> _addCustomField() async {
    if (_cfgAdding) return;
    final name = _cfgNameCtrl.text.trim();
    if (name.isEmpty) {
      AppNav.of(context).toast('Please enter a field name');
      return;
    }
    final key = customLeadFieldKey(name);
    if (_leadFields.any((f) => (f['fieldKey'] ?? '').toString() == key)) {
      AppNav.of(context).toast('Field already exists');
      return;
    }
    setState(() => _cfgAdding = true);
    try {
      await AppScope.of(context).leads.createField({
        'fieldName': name,
        'fieldType': _cfgFieldType,
        'mandatory': false,
        'displayInTable': true,
        if (_cfgFieldType == 'select') 'options': <String>[],
      });
      _cfgNameCtrl.clear();
      setState(() => _cfgFieldType = 'input');
      await _reloadFields();
      if (mounted) AppNav.of(context).toast('Custom field added successfully');
    } catch (e) {
      if (mounted) AppNav.of(context).toast(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _cfgAdding = false);
    }
  }

  /// Deletes a custom lead field, but only once the user confirms (as the
  /// web's Lead Fields table does).
  Future<void> _deleteCustomField(String key, String name) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => protoConfirmDialog(
        title: 'Delete Field',
        text: 'Are you sure you want to delete the field "$name"? This action cannot be undone.',
        cancelLabel: 'Cancel',
        onCancel: () => Navigator.of(ctx).pop(false),
        okLabel: 'Delete',
        onOk: () => Navigator.of(ctx).pop(true),
        danger: true,
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await AppScope.of(context).leads.deleteField(key);
      await _reloadFields();
      if (mounted) AppNav.of(context).toast('Field removed successfully');
    } catch (e) {
      if (mounted) AppNav.of(context).toast(e.toString().replaceFirst('Exception: ', ''));
    }
  }

  String _capitalize(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

  // ---- Dropdown Fields sub-tab ----
  Widget _dropdownFieldsTab() {
    // Only fields with type == 'select'
    final dropdowns = _leadFields.where((f) => (f['fieldType'] ?? '').toString() == 'select').toList();

    if (dropdowns.isEmpty) {
      return const ProtoEmptyState(icon: Icons.list_rounded, title: 'No dropdown fields found');
    }

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
      itemCount: dropdowns.length,
      separatorBuilder: (c, idx) => const SizedBox(height: 12),
      itemBuilder: (c, idx) {
        final f = dropdowns[idx];
        final key = (f['fieldKey'] ?? '').toString();
        final name = (f['fieldName'] ?? key).toString();
        final opts = ((f['options'] as List?) ?? []).map((o) => o.toString()).toList();
        _optionCtrl.putIfAbsent(key, () => TextEditingController());
        return _dropdownFieldCard(f, key, name, opts);
      },
    );
  }

  Widget _dropdownFieldCard(Map<String, dynamic> f, String key, String name, List<String> opts) {
    return AppCard(
      padding: const EdgeInsets.all(14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        // Header row
        Row(children: [
          Expanded(child: Text(name, style: AppText.sans(size: 15, weight: FontWeight.w700, color: AppColors.ink))),
          const ProtoPill('Dropdown', pal: ProtoPal.green),
        ]),
        const SizedBox(height: 10),
        // Options chips (`.rchip`)
        if (opts.isEmpty)
          Text('No options yet', style: ProtoText.t3())
        else
          Wrap(spacing: 8, runSpacing: 8, children: opts.map((opt) {
            return Container(
              height: 28,
              padding: const EdgeInsets.fromLTRB(10, 0, 4, 0),
              decoration: BoxDecoration(color: AppColors.surface2, borderRadius: BorderRadius.circular(999), border: Border.all(color: AppColors.line)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(opt, style: AppText.sans(size: 11.5, weight: FontWeight.w600, color: AppColors.ink)),
                const SizedBox(width: 3),
                Builder(builder: (_) {
                  // Built-in statuses can't be removed: the web greys out their delete button.
                  final builtIn = isBuiltInLeadStatus(key, opt);
                  return Semantics(
                    button: true,
                    label: builtIn ? 'Built-in statuses cannot be deleted' : 'Remove $opt',
                    child: InkWell(
                      onTap: builtIn
                          ? () => AppNav.of(context).toast('Built-in statuses cannot be deleted')
                          : () => _removeDropdownOption(f, key, opt),
                      customBorder: const CircleBorder(),
                      child: Padding(
                        padding: const EdgeInsets.all(2),
                        child: Icon(Icons.close_rounded, size: 14, color: AppColors.ink.withValues(alpha: builtIn ? 0.25 : 0.7)),
                      ),
                    ),
                  );
                }),
              ]),
            );
          }).toList()),
        const SizedBox(height: 10),
        // Add option row
        Row(children: [
          Expanded(
            child: TextField(
              controller: _optionCtrl[key],
              style: protoInputText,
              decoration: protoInputDecoration(hint: 'Add option...'),
            ),
          ),
          const SizedBox(width: 8),
          ProtoButton('Add', small: true, onTap: () => _addDropdownOption(f, key)),
        ]),
      ]),
    );
  }

  Future<void> _addDropdownOption(Map<String, dynamic> f, String key) async {
    final ctrl = _optionCtrl[key];
    final newOpt = ctrl?.text.trim() ?? '';
    if (newOpt.isEmpty) return;
    final current = ((f['options'] as List?) ?? []).map((o) => o.toString()).toList();
    if (current.contains(newOpt)) {
      AppNav.of(context).toast('Option already exists');
      return;
    }
    final updated = [...current, newOpt];
    setState(() {
      f['options'] = updated;
      ctrl?.clear();
    });
    try {
      await AppScope.of(context).leads.updateField(key, {'options': updated});
    } catch (e) {
      setState(() => f['options'] = current);
      if (mounted) AppNav.of(context).toast(e.toString().replaceFirst('Exception: ', ''));
    }
  }

  /// Removes a dropdown option only after the user confirms, as on the web.
  Future<void> _removeDropdownOption(Map<String, dynamic> f, String key, String opt) async {
    final isStatus = key == 'status';
    if (isBuiltInLeadStatus(key, opt)) {
      AppNav.of(context).toast('"$opt" is a built-in status and cannot be deleted.');
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => protoConfirmDialog(
        title: 'Are you sure you want to delete "$opt"?',
        text: isStatus
            ? 'This action cannot be undone. Deletion will be blocked if any lead currently uses this status.'
            : 'This action cannot be undone.',
        cancelLabel: 'Cancel',
        onCancel: () => Navigator.of(ctx).pop(false),
        okLabel: 'Yes, delete it',
        onOk: () => Navigator.of(ctx).pop(true),
        danger: true,
      ),
    );
    if (ok != true || !mounted) return;
    final leads = AppScope.of(context).leads;
    final nav = AppNav.of(context);
    final current = ((f['options'] as List?) ?? []).map((o) => o.toString()).toList();
    final updated = current.where((o) => o != opt).toList();
    try {
      if (isStatus) {
        // The web's status endpoint, so the server can refuse a status in use.
        final remaining = await leads.deleteStatusOption(opt);
        if (mounted) setState(() => f['options'] = remaining ?? updated);
        nav.toast('Status "$opt" deleted successfully');
      } else {
        await leads.updateField(key, {'options': updated});
        if (mounted) setState(() => f['options'] = updated);
        nav.toast('Option deleted successfully');
      }
    } catch (e) {
      final msg = e.toString().replaceFirst('Exception: ', '').trim();
      nav.toast(msg.isEmpty ? 'Failed to delete option' : msg);
    }
  }

  // ---- Webhooks ----
  Widget _webhooks() {
    final samplePayload = const JsonEncoder.withIndent('  ').convert({
      'event': 'lead_created',
      'timestamp': '2026-06-05T12:34:56Z',
      'data': {
        'leadId': '507f1f77bcf86cd799439011',
        'name': 'John Doe',
        'email': 'john@example.com',
        'mobile': '1234567890',
        'company': 'Example Corp',
        'status': 'New Lead',
      },
    });

    Widget req(String label) => Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text.rich(TextSpan(children: [
            TextSpan(text: label, style: AppText.sans(size: 12, weight: FontWeight.w700, color: AppColors.ink2)),
            TextSpan(text: ' *', style: AppText.sans(size: 12, weight: FontWeight.w700, color: AppColors.danger)),
          ])),
        );

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      children: [
        AppCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Webhook Configuration', style: ProtoText.h2(17)),
              const SizedBox(height: 12),
              // ── URL ──────────────────────────────────────
              req('Webhook URL'),
              _webhookEditMode
                  ? TextField(
                      controller: TextEditingController(text: _webhookUrl)
                        ..selection = TextSelection.collapsed(offset: _webhookUrl.length),
                      onChanged: (v) => setState(() => _webhookUrl = v),
                      style: protoInputText,
                      decoration: protoInputDecoration(hint: 'https://api.example.com/webhook'),
                    )
                  : Container(
                      height: 48,
                      alignment: Alignment.centerLeft,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      decoration: BoxDecoration(color: AppColors.surface2, borderRadius: BorderRadius.circular(14), border: Border.all(color: AppColors.line, width: 1.5)),
                      child: Text(
                        _webhookUrl.isEmpty ? 'Not configured' : _webhookUrl,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: protoInputText,
                      ),
                    ),

              const SizedBox(height: 12),

              // ── Events dropdown ───────────────────────────
              req('Events'),
              Container(
                height: 48,
                padding: const EdgeInsets.only(left: 14, right: 8),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppColors.line, width: 1.5),
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    value: _webhookEventType,
                    isExpanded: true,
                    items: const [
                      DropdownMenuItem(value: 'All', child: Text('All')),
                      DropdownMenuItem(value: 'Custom', child: Text('Custom')),
                    ],
                    onChanged: _webhookEditMode ? (v) {
                      if (v != null) { setState(() {
                        _webhookEventType = v;
                        if (v == 'All') {
                          _webhookEvents = {
                            'leadCreation': true,
                            'leadUpdation': true,
                            'leadDeletion': true,
                            'convertedToCustomer': true,
                          };
                        }
                      }); }
                    } : null,
                    style: protoInputText,
                    borderRadius: BorderRadius.circular(14),
                    icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 20, color: AppColors.ink3),
                    disabledHint: Text(_webhookEventType, style: protoInputText),
                  ),
                ),
              ),

              // ── Custom events checkboxes ───────────────────
              if (_webhookEditMode && _webhookEventType == 'Custom') ...[
                const SizedBox(height: 12),
                Text('Select Events', style: AppText.sans(size: 15, weight: FontWeight.w700, color: AppColors.ink)),
                const SizedBox(height: 4),
                for (final entry in [
                  ('leadCreation', 'Lead Creation'),
                  ('leadUpdation', 'Lead Updation'),
                  ('leadDeletion', 'Lead Deletion'),
                  ('convertedToCustomer', 'Converted to Customer'),
                ])
                  Row(children: [
                    Checkbox(
                      value: _webhookEvents[entry.$1] ?? false,
                      activeColor: AppColors.evaGreen,
                      side: const BorderSide(color: Color(0xFFC9D2C6), width: 1.5),
                      visualDensity: VisualDensity.compact,
                      onChanged: (v) => setState(() => _webhookEvents[entry.$1] = v ?? false),
                    ),
                    Text(entry.$2, style: AppText.sans(size: 14, weight: FontWeight.w600, color: AppColors.ink)),
                  ]),
              ],

              const SizedBox(height: 12),

              // ── Header Parameters ─────────────────────────
              Row(children: [
                Expanded(child: Text('Header Parameters (Optional)', style: AppText.sans(size: 15, weight: FontWeight.w700, color: AppColors.ink))),
                if (_webhookEditMode)
                  GestureDetector(
                    onTap: () => setState(() => _webhookHeaders.add({'key': '', 'value': ''})),
                    child: const ProtoPill('Add', icon: Icons.add_rounded, pal: (AppColors.evaGreen50, AppColors.evaGreenDark)),
                  ),
              ]),
              const SizedBox(height: 12),
              for (var i = 0; i < _webhookHeaders.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(children: [
                    Expanded(
                      child: TextField(
                        readOnly: !_webhookEditMode,
                        controller: TextEditingController(text: _webhookHeaders[i]['key'])
                          ..selection = TextSelection.collapsed(offset: (_webhookHeaders[i]['key'] ?? '').length),
                        onChanged: (v) => setState(() => _webhookHeaders[i]['key'] = v),
                        style: protoInputText,
                        decoration: protoInputDecoration(hint: 'Header Key'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        readOnly: !_webhookEditMode,
                        controller: TextEditingController(text: _webhookHeaders[i]['value'])
                          ..selection = TextSelection.collapsed(offset: (_webhookHeaders[i]['value'] ?? '').length),
                        onChanged: (v) => setState(() => _webhookHeaders[i]['value'] = v),
                        style: protoInputText,
                        decoration: protoInputDecoration(hint: 'Header Value'),
                      ),
                    ),
                    if (_webhookEditMode && _webhookHeaders.length > 1) ...[
                      const SizedBox(width: 4),
                      IconButton(
                        onPressed: () => setState(() => _webhookHeaders.removeAt(i)),
                        tooltip: 'Remove header',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.close_rounded, size: 16, color: AppColors.danger),
                      ),
                    ],
                  ]),
                ),

              const SizedBox(height: 4),

              // ── Sample Payload (`.codebox`) ──────────────────
              Text('Sample Payload', style: AppText.sans(size: 15, weight: FontWeight.w700, color: AppColors.ink)),
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.ink,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Text(samplePayload, style: AppText.mono(size: 10.5, color: AppColors.evaLimeGlow, height: 1.5)),
                ),
              ),

              const SizedBox(height: 12),

              // ── Action buttons ────────────────────────────
              Wrap(spacing: 8, runSpacing: 8, children: [
                // Edit / Save
                _webhookEditMode
                    ? ProtoButton('Save', small: true, onTap: _saveWebhook)
                    : ProtoButton('Edit', small: true, onTap: () => setState(() => _webhookEditMode = true)),
                // Test
                ProtoButton.outline('Test Webhook', small: true, busy: _webhookTesting, onTap: _webhookTesting ? null : _testWebhook),
                // Reset
                _SoftDangerButton(
                  'Reset',
                  small: true,
                  onTap: () => setState(() {
                    _webhookUrl = '';
                    _webhookEventType = 'All';
                    _webhookEvents = {'leadCreation': true, 'leadUpdation': true, 'leadDeletion': true, 'convertedToCustomer': true};
                    _webhookHeaders = [{'key': '', 'value': ''}];
                    _webhookEditMode = true;
                  }),
                ),
              ]),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _saveWebhook() async {
    if (_webhookUrl.trim().isEmpty) {
      AppNav.of(context).toast('Please enter a webhook URL');
      return;
    }
    final validHeaders = _webhookHeaders.where((h) => (h['key'] ?? '').isNotEmpty && (h['value'] ?? '').isNotEmpty).toList();
    final nav = AppNav.of(context);
    try {
      await AppScope.of(context).leads.saveWebhook({
        'url': _webhookUrl.trim(),
        'eventType': _webhookEventType,
        'events': _webhookEventType == 'All'
            ? {'leadCreation': true, 'leadUpdation': true, 'leadDeletion': true, 'convertedToCustomer': true}
            : Map<String, dynamic>.from(_webhookEvents),
        'headerParameters': validHeaders,
      });
      if (mounted) setState(() => _webhookEditMode = false);
      nav.toast('Webhook configuration saved');
    } catch (e) {
      nav.toast(e.toString().replaceFirst('Exception: ', ''));
    }
  }

  Future<void> _testWebhook() async {
    if (_webhookUrl.trim().isEmpty) {
      AppNav.of(context).toast('Please configure a webhook URL first');
      return;
    }
    final nav = AppNav.of(context);
    setState(() => _webhookTesting = true);
    try {
      await AppScope.of(context).leads.testWebhook();
      nav.toast('Webhook test successful!');
    } catch (e) {
      nav.toast('Webhook test failed');
    } finally {
      if (mounted) setState(() => _webhookTesting = false);
    }
  }

  // ---- Quick Reply ----
  Widget _quickReply() => Column(
        children: [
          // Header bar
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            child: Row(children: [
              Expanded(child: Text('Quick Reply', style: ProtoText.h2(17))),
              ProtoButton('Add', icon: Icons.add_rounded, small: true, onTap: () => _showQuickReplyModal()),
            ]),
          ),
          const SizedBox(height: 10),
          Expanded(
            child: _quickReplies.isEmpty
                ? const ProtoEmptyState(icon: Icons.bolt_rounded, title: 'No quick replies yet')
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                    itemCount: _quickReplies.length,
                    separatorBuilder: (ctx2, idx) => const SizedBox(height: 10),
                    itemBuilder: (_, i) {
                      final q = _quickReplies[i];
                      return AppCard(
                        padding: const EdgeInsets.all(12),
                        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          const ProtoTile(Icons.schedule_rounded, size: 38, pal: (Color(0xFFFFF6ED), Color(0xFFE28A37))),
                          const SizedBox(width: 10),
                          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(q.title, style: AppText.sans(size: 15, weight: FontWeight.w700, color: AppColors.ink)),
                            if (q.message.isNotEmpty) ...[
                              const SizedBox(height: 3),
                              Text(q.message, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.sans(size: 12, weight: FontWeight.w500, color: AppColors.ink2)),
                            ],
                          ])),
                          const SizedBox(width: 4),
                          // Edit
                          IconButton(
                            onPressed: () => _showQuickReplyModal(existing: q),
                            tooltip: 'Edit',
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.edit_outlined, size: 18, color: AppColors.ink3),
                          ),
                          // Delete
                          IconButton(
                            tooltip: 'Delete',
                            visualDensity: VisualDensity.compact,
                            onPressed: () async {
                              final ok = await showDialog<bool>(
                                context: context,
                                builder: (ctx) => protoConfirmDialog(
                                  title: 'Delete Quick Reply',
                                  text: 'Are you sure you want to delete this quick reply? This cannot be undone.',
                                  cancelLabel: 'Cancel',
                                  onCancel: () => Navigator.of(ctx).pop(false),
                                  okLabel: 'Delete',
                                  onOk: () => Navigator.of(ctx).pop(true),
                                  danger: true,
                                ),
                              );
                              if (ok != true) return;
                              try {
                                if (q.id.isNotEmpty) await AppScope.of(context).leads.deleteQuickReply(q.id);
                                await _loadConfig();
                              } catch (e) {
                                if (mounted) AppNav.of(context).toast(e.toString().replaceFirst('Exception: ', ''));
                              }
                            },
                            icon: const Icon(Icons.delete_outline_rounded, size: 18, color: AppColors.danger),
                          ),
                        ]),
                      );
                    },
                  ),
          ),
        ],
      );

  Future<void> _showQuickReplyModal({({String id, String title, String message})? existing}) async {
    final titleCtrl = TextEditingController(text: existing?.title ?? '');
    final msgCtrl = TextEditingController(text: existing?.message ?? '');
    final isEdit = existing != null;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: Text(isEdit ? 'Edit Quick Reply' : 'Add Quick Reply', style: AppText.display(size: 19, weight: FontWeight.w700, color: AppColors.ink)),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text.rich(TextSpan(children: [
            TextSpan(text: 'Title', style: AppText.sans(size: 12, weight: FontWeight.w700, color: AppColors.ink2)),
            TextSpan(text: ' *', style: AppText.sans(size: 12, weight: FontWeight.w700, color: AppColors.danger)),
          ])),
          const SizedBox(height: 6),
          TextField(
            controller: titleCtrl,
            autofocus: true,
            style: protoInputText,
            decoration: protoInputDecoration(hint: 'Enter quick reply title'),
          ),
          const SizedBox(height: 14),
          Text.rich(TextSpan(children: [
            TextSpan(text: 'Message', style: AppText.sans(size: 12, weight: FontWeight.w700, color: AppColors.ink2)),
            TextSpan(text: ' *', style: AppText.sans(size: 12, weight: FontWeight.w700, color: AppColors.danger)),
          ])),
          const SizedBox(height: 6),
          TextField(
            controller: msgCtrl,
            maxLines: 4,
            style: protoInputText,
            decoration: protoInputDecoration(hint: 'Enter quick reply message'),
          ),
        ]),
        actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
        actions: [
          ProtoButton.soft('Cancel', small: true, onTap: () => Navigator.of(ctx).pop()),
          ProtoButton(
            isEdit ? 'Save changes' : 'Add reply',
            small: true,
            onTap: () async {
              final t = titleCtrl.text.trim();
              final m = msgCtrl.text.trim();
              if (t.isEmpty || m.isEmpty) {
                AppNav.of(context).toast('Title and message are required');
                return;
              }
              // Editing must update the reply it opened — never quietly add
              // a new one in its place.
              if (isEdit && existing.id.isEmpty) {
                AppNav.of(context).toast("Couldn't update this quick reply. Refresh and try again.");
                return;
              }
              Navigator.of(ctx).pop();
              final repo = AppScope.of(context).leads;
              try {
                if (isEdit) {
                  await repo.updateQuickReply(existing.id, t, m);
                } else {
                  await repo.createQuickReply(t, m);
                }
                await _loadConfig();
                if (mounted) AppNav.of(context).toast(isEdit ? 'Quick reply updated successfully' : 'Quick reply added successfully');
              } catch (e) {
                if (mounted) AppNav.of(context).toast(e.toString().replaceFirst('Exception: ', ''));
              }
            },
          ),
        ],
      ),
    );
  }


  Widget _alertCard({
    required IconData icon,
    required String title,
    required String desc,
    required String recipientLabel,
    required bool value,
    required ValueChanged<bool> onChanged,
    required TemplateDto? template,
    required Map<String, String> variableMappings,
    required VoidCallback onSelectTemplate,
    required VoidCallback onSave,
    required VoidCallback onReset,
    required bool isSaving,
    bool expanded = false,
    VoidCallback? onToggleExpand,
    Widget? extra,
  }) {
    final bold = AppText.sans(size: 15, weight: FontWeight.w700, color: AppColors.ink);
    return AppCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            ProtoTile(icon, size: 40, pal: (AppColors.evaGreen50, AppColors.evaGreen)),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: AppText.sans(size: 16, weight: FontWeight.w700, color: AppColors.ink)),
                const SizedBox(height: 2),
                Text(desc, style: ProtoText.t3()),
              ]),
            ),
            const SizedBox(width: 10),
            ProtoSwitch(value: value, onChanged: onChanged),
          ]),
          // Switched on with nothing to send: the server sends no message.
          if (value && template == null) ...[
            const SizedBox(height: 8),
            Row(children: [
              const Icon(Icons.warning_amber_rounded, size: 16, color: Color(0xFFD97706)),
              const SizedBox(width: 6),
              Expanded(
                child: Text('No template selected: this alert will not be sent until you select a template and save.',
                    style: AppText.sans(size: 12, weight: FontWeight.w600, color: const Color(0xFFB45309))),
              ),
            ]),
          ],
          const SizedBox(height: 10),
          GestureDetector(
            onTap: onToggleExpand,
            child: Text('Configure templates & follow-ups ›', style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: AppColors.evaGreenDark)),
          ),
          if (expanded) ...[
            const SizedBox(height: 10),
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
                  Text.rich(
                    TextSpan(
                      style: ProtoText.t2(),
                      children: [
                        const TextSpan(text: 'Recipient Number: '),
                        TextSpan(
                          text: recipientLabel,
                          style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: AppColors.ink2),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(child: Text('Select Template *', style: bold)),
                      const SizedBox(width: 8),
                      ProtoButton.outline(
                        template == null ? 'Select Template' : 'Change Template',
                        small: true,
                        onTap: onSelectTemplate,
                      ),
                    ],
                  ),
                  if (template != null) ...[
                    const SizedBox(height: 10),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: AppColors.line2),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ProtoPill(template.name, pal: ProtoPal.green),
                          const SizedBox(height: 6),
                          Text(template.category.toUpperCase(), style: ProtoText.t3()),
                          // WhatsApp caps marketing messages per person and
                          // drops the rest ("…healthy ecosystem engagement").
                          if (template.category.toUpperCase() == 'MARKETING') ...[
                            const SizedBox(height: 6),
                            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              const Icon(Icons.warning_amber_rounded, size: 16, color: Color(0xFFD97706)),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  'Marketing template: WhatsApp limits marketing messages per person, so some alerts may not be delivered. Use a Utility template for alerts.',
                                  style: AppText.sans(size: 12, weight: FontWeight.w600, color: const Color(0xFFB45309)),
                                ),
                              ),
                            ]),
                          ],
                          const SizedBox(height: 6),
                          Text(
                            template.message,
                            style: AppText.sans(size: 12.5, weight: FontWeight.w500, color: AppColors.ink, height: 1.4),
                          ),
                        ],
                      ),
                    ),
                    if (template.variables.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Text('Variable Mappings', style: bold),
                      const SizedBox(height: 10),
                      for (final v in template.variables) ...[
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 64,
                                child: Text(
                                  '{{$v}} :',
                                  style: AppText.mono(size: 12.5, color: AppColors.ink),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: formSelect<String>(
                                  value: (variableMappings[v] ?? '').isNotEmpty ? variableMappings[v] : null,
                                  placeholder: 'Select lead variable',
                                  options: _kLeadVariableOptions,
                                  onChanged: (val) {
                                    setState(() {
                                      variableMappings[v] = val;
                                    });
                                  },
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ],
                  if (extra != null) ...[const SizedBox(height: 14), extra],
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(child: _SoftDangerButton('Reset', onTap: onReset)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: ProtoButton(
                          isSaving ? 'Saving...' : 'Save',
                          onTap: isSaving ? null : onSave,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _assignmentModeView() {
    final isManual = _assignmentMode == 'manual';
    final isRoundRobin = _assignmentMode == 'round_robin';

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      children: [
        AppCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Lead Assignment Mode', style: ProtoText.h2(17)),
              const SizedBox(height: 10),
              Text(
                'Choose how incoming leads are assigned to agents. Only one mode can be active at a time.',
                style: ProtoText.t2().copyWith(height: 1.45),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        // Manual Mode Card
        _assignmentOptionCard(
          title: 'Manual Mode',
          description: 'Agents are assigned manually from the lead detail or during import. No automatic distribution.',
          isActive: isManual,
          onTap: () => _setAssignmentMode('manual'),
          onChanged: (v) => _setAssignmentMode(v ? 'manual' : 'round_robin'),
        ),
        const SizedBox(height: 12),
        // Round Robin Method Card
        _assignmentOptionCard(
          title: 'Round Robin Method',
          description: 'All leads are automatically distributed evenly across all eligible agents (excludes superadmin). Agents must have Leads access enabled.',
          isActive: isRoundRobin,
          onTap: () => _setAssignmentMode('round_robin'),
          onChanged: (v) => _setAssignmentMode(v ? 'round_robin' : 'manual'),
        ),
      ],
    );
  }

  Widget _assignmentOptionCard({
    required String title,
    required String description,
    required bool isActive,
    required VoidCallback onTap,
    required ValueChanged<bool> onChanged,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: EdgeInsets.all(isActive ? 13 : 14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isActive ? AppColors.evaGreen : AppColors.line2,
            width: isActive ? 2 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: AppText.sans(size: 16, weight: FontWeight.w700, color: AppColors.ink),
                  ),
                ),
                if (isActive) ...[
                  const ProtoPill('Active', pal: ProtoPal.green),
                  const SizedBox(width: 8),
                ],
                ProtoSwitch(value: isActive, onChanged: onChanged),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              description,
              style: ProtoText.t2().copyWith(height: 1.45),
            ),
          ],
        ),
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

/// The lead fields a template variable can be filled from.
const List<(String, String)> _kLeadVariableOptions = [
  ('name', 'Lead Name'),
  ('mobile', 'Mobile Number'),
  ('email', 'Email Address'),
  ('company', 'Company'),
  ('status', 'Lead Status'),
  ('source', 'Lead Source'),
  ('position', 'Position'),
  ('address', 'Address'),
  ('city', 'City'),
  ('country', 'Country'),
];
