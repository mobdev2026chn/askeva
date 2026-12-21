import 'package:flutter/material.dart';
import '../api/app_scope.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import '../widgets/dashboard_sheets.dart' show appToast;
import '../widgets/common.dart';
import '../widgets/proto_ui.dart';
import '../widgets/skeleton.dart';

class SlaPoliciesScreen extends StatefulWidget {
  const SlaPoliciesScreen({super.key});

  @override
  State<SlaPoliciesScreen> createState() => _SlaPoliciesScreenState();
}

// Priority colours (the prototype's TPRI palette).
const _critical = Color(0xFFA33415);
const _high = Color(0xFFA3470E);
const _medium = Color(0xFF1D4FB8);
const _low = Color(0xFF44A019);

class _SlaPoliciesScreenState extends State<SlaPoliciesScreen> {
  bool _loading = false;
  List<Map<String, dynamic>> _policies = [];
  List<Map<String, dynamic>> _departments = [];
  final Map<String, bool> _expanded = {};

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    if (!mounted) return;
    setState(() => _loading = true);
    try {
      final repo = AppScope.of(context).ticketing;
      final policies = await repo.fetchSlaPolicies();
      debugPrint('SLA POLICIES DATA FROM API: $policies');
      final depts = await repo.fetchAllDepartments();
      if (mounted) {
        setState(() {
          _policies = policies;
          _departments = depts;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        _snack('Failed to load SLA Policies: $e', err: true);
      }
    }
  }

  void _snack(String m, {bool err = false}) {
    appToast(context, m);
  }

  /// As on the web: the switch asks first and only changes after "Yes".
  Future<void> _toggleStatus(Map<String, dynamic> policy) async {
    final id = (policy['id'] ?? policy['_id'] ?? '').toString();
    final active = policy['active'] == true;
    final repo = AppScope.of(context).ticketing;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => _ProtoDialog(
        title: active ? 'Deactivate SLA Policy' : 'Activate SLA Policy',
        text: 'Are you sure you want to ${active ? 'deactivate' : 'activate'} this SLA policy?',
        okLabel: 'Yes',
        cancelLabel: 'No',
        danger: active,
        onCancel: () => Navigator.of(ctx).pop(false),
        onOk: () => Navigator.of(ctx).pop(true),
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await repo.toggleSlaPolicyStatus(id);
      if (!mounted) return;
      _snack('SLA policy ${active ? 'deactivated' : 'activated'} successfully');
      _loadData();
    } catch (e) {
      if (mounted) _snack('Failed to update policy status', err: true);
    }
  }

  Future<void> _deletePolicy(Map<String, dynamic> policy) async {
    final id = policy['id'] ?? policy['_id'] ?? '';
    final name = policy['name'] ?? 'Policy';
    final repo = AppScope.of(context).ticketing;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => _ProtoDialog(
        title: 'Delete SLA Policy',
        text: 'Are you sure you want to delete SLA policy "$name"?',
        okLabel: 'Delete',
        onCancel: () => Navigator.of(ctx).pop(false),
        onOk: () => Navigator.of(ctx).pop(true),
      ),
    );
    if (confirm != true) return;

    try {
      await repo.deleteSlaPolicy(id);
      _snack('SLA policy deleted successfully');
      _loadData();
    } catch (e) {
      _snack('Failed to delete SLA policy: $e', err: true);
    }
  }

  String _fmtDate(dynamic v) {
    if (v == null) return 'N/A';
    final d = DateTime.tryParse(v.toString());
    if (d == null) return v.toString();
    return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
  }

  /// `.cstat`: priority name in its colour, then the FR / Res targets.
  Widget _priorityMiniCard(String priority, Color color, dynamic frTime, dynamic frUnit, dynamic resTime, dynamic resUnit) {
    final frText = frTime != null ? '$frTime ${frUnit ?? "mins"}' : 'N/A';
    final resText = resTime != null ? '$resTime ${resUnit ?? "mins"}' : 'N/A';

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.surface2,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(priority, style: AppText.sans(size: 16, weight: FontWeight.w700, color: color)),
          const SizedBox(height: 2),
          Text('FR: $frText', style: ProtoText.t3()),
          const SizedBox(height: 2),
          Text('Res: $resText', style: ProtoText.t3()),
        ],
      ),
    );
  }

  void _showActionsSheet(Map<String, dynamic> policy) {
    final name = policy['name']?.toString() ?? 'SLA Policy';

    Widget action(IconData icon, String label, VoidCallback onTap, {bool danger = false}) => InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(children: [
              ProtoTile(icon, size: 38, pal: danger ? (AppColors.dangerBg, AppColors.danger) : (AppColors.surface3, AppColors.ink)),
              const SizedBox(width: 12),
              Expanded(child: Text(label, style: AppText.sans(size: 14, weight: FontWeight.w700, color: danger ? AppColors.danger : AppColors.ink))),
            ]),
          ),
        );

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _ProtoSheet(
        title: name,
        onClose: () => Navigator.of(ctx).pop(),
        children: [
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            action(Icons.edit_outlined, 'Edit policy', () {
              Navigator.of(ctx).pop();
              _showFormModal(policy);
            }),
            action(Icons.delete_outline_rounded, 'Delete policy', () {
              Navigator.of(ctx).pop();
              _deletePolicy(policy);
            }, danger: true),
          ]),
        ],
      ),
    );
  }

  void _showFormModal([Map<String, dynamic>? policy]) {
    final nameCtrl = TextEditingController(text: policy?['name']?.toString() ?? '');
    final descCtrl = TextEditingController(text: policy?['description']?.toString() ?? '');
    String? selDept = policy?['department']?.toString();
    bool active = policy?['active'] ?? true;

    String normalizeTime(dynamic v) {
      if (v == null) return '';
      return v.toString().trim();
    }

    String normalizeUnit(dynamic v) {
      if (v == null) return '';
      final s = v.toString().trim().toLowerCase();
      if (s.contains('minute')) return 'minutes';
      if (s.contains('hour')) return 'hours';
      if (s.contains('day')) return 'days';
      return '';
    }

    // Priorities
    final times = <String, TextEditingController>{
      'criticalFirstResponseTime': TextEditingController(text: normalizeTime(policy?['criticalFirstResponseTime'])),
      'criticalResolutionTime': TextEditingController(text: normalizeTime(policy?['criticalResolutionTime'] ?? policy?['criticalResponseTime'] ?? policy?['responseTime'])),
      'highFirstResponseTime': TextEditingController(text: normalizeTime(policy?['highFirstResponseTime'])),
      'highResolutionTime': TextEditingController(text: normalizeTime(policy?['highResolutionTime'] ?? policy?['highResponseTime'])),
      'mediumFirstResponseTime': TextEditingController(text: normalizeTime(policy?['mediumFirstResponseTime'])),
      'mediumResolutionTime': TextEditingController(text: normalizeTime(policy?['mediumResolutionTime'] ?? policy?['mediumResponseTime'] ?? policy?['resolutionTime'])),
      'lowFirstResponseTime': TextEditingController(text: normalizeTime(policy?['lowFirstResponseTime'])),
      'lowResolutionTime': TextEditingController(text: normalizeTime(policy?['lowResolutionTime'] ?? policy?['lowResponseTime'])),
    };

    final units = <String, String>{
      'criticalFirstResponseTimeUnit': normalizeUnit(policy?['criticalFirstResponseTimeUnit'] ?? policy?['criticalFirstResponseUnit']),
      'criticalResolutionTimeUnit': normalizeUnit(policy?['criticalResolutionTimeUnit'] ?? policy?['criticalResolutionUnit'] ?? policy?['criticalResponseTimeUnit'] ?? policy?['responseTimeUnit']),
      'highFirstResponseTimeUnit': normalizeUnit(policy?['highFirstResponseTimeUnit'] ?? policy?['highFirstResponseUnit']),
      'highResolutionTimeUnit': normalizeUnit(policy?['highResolutionTimeUnit'] ?? policy?['highResolutionUnit'] ?? policy?['highResponseTimeUnit']),
      'mediumFirstResponseTimeUnit': normalizeUnit(policy?['mediumFirstResponseTimeUnit'] ?? policy?['mediumFirstResponseUnit']),
      'mediumResolutionTimeUnit': normalizeUnit(policy?['mediumResolutionTimeUnit'] ?? policy?['mediumResolutionUnit'] ?? policy?['mediumResponseTimeUnit'] ?? policy?['resolutionTimeUnit']),
      'lowFirstResponseTimeUnit': normalizeUnit(policy?['lowFirstResponseTimeUnit'] ?? policy?['lowFirstResponseUnit']),
      'lowResolutionTimeUnit': normalizeUnit(policy?['lowResolutionTimeUnit'] ?? policy?['lowResolutionUnit'] ?? policy?['lowResponseTimeUnit']),
    };

    bool saving = false;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setSt) {
        Widget label(String text, {bool required = false}) => _fieldLabel(text, required: required);

        Widget fieldInput(TextEditingController ctrl, {String hint = '', TextInputType? kbd}) => TextField(
              controller: ctrl,
              keyboardType: kbd,
              style: _inputText,
              decoration: _inputDeco(hint),
            );

        Widget unitDropdown(String key, ValueChanged<String?> onChanged) => _SelectBox(
              width: 112,
              child: DropdownButton<String>(
                value: ['minutes', 'hours', 'days'].contains(units[key]) ? units[key] : null,
                hint: Text('Unit', style: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink3)),
                isExpanded: true,
                icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 18, color: AppColors.ink3),
                items: const [
                  DropdownMenuItem(value: 'minutes', child: Text('Minutes')),
                  DropdownMenuItem(value: 'hours', child: Text('Hours')),
                  DropdownMenuItem(value: 'days', child: Text('Days')),
                ],
                style: _inputText,
                onChanged: onChanged,
              ),
            );

        Widget priorityCard(String title, Color color, String frTimeKey, String frUnitKey, String resTimeKey, String resUnitKey) => Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.surface2,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(title, style: AppText.display(size: 15, weight: FontWeight.w700, color: color, letterSpacing: -0.2)),
                  const SizedBox(height: 10),
                  label('First Response Time', required: true),
                  Row(children: [
                    Expanded(child: fieldInput(times[frTimeKey]!, hint: 'First Response Time', kbd: TextInputType.number)),
                    const SizedBox(width: 10),
                    unitDropdown(frUnitKey, (v) => setSt(() => units[frUnitKey] = v ?? 'hours')),
                  ]),
                  const SizedBox(height: 12),
                  label('Resolution Time', required: true),
                  Row(children: [
                    Expanded(child: fieldInput(times[resTimeKey]!, hint: 'Resolution Time', kbd: TextInputType.number)),
                    const SizedBox(width: 10),
                    unitDropdown(resUnitKey, (v) => setSt(() => units[resUnitKey] = v ?? 'days')),
                  ]),
                ],
              ),
            );

        return _ProtoSheet(
          height: MediaQuery.of(ctx).size.height * 0.88,
          title: policy == null ? 'Create New SLA Policy' : 'Edit SLA Policy',
          onClose: () => Navigator.of(ctx).pop(),
          children: [
            // Policy Name
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              label('Policy Name', required: true),
              fieldInput(nameCtrl, hint: 'Enter policy name'),
            ]),

            // Description
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              label('Description'),
              TextField(
                controller: descCtrl,
                maxLines: 3,
                style: _inputText,
                decoration: _inputDeco('Enter policy description (optional)'),
              ),
            ]),

            // Department
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              label('Department', required: true),
              _SelectBox(
                child: Builder(
                  builder: (context) {
                    final deptNames = _departments.map((d) => (d['name'] ?? '').toString()).toSet().toList();
                    if (selDept != null && !deptNames.contains(selDept)) {
                      deptNames.add(selDept!);
                    }
                    return DropdownButton<String>(
                      value: selDept,
                      hint: Text('Select department', style: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink3)),
                      isExpanded: true,
                      icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 18, color: AppColors.ink3),
                      style: _inputText,
                      items: deptNames.map((name) => DropdownMenuItem(value: name, child: Text(name))).toList(),
                      onChanged: (v) => setSt(() => selDept = v),
                    );
                  }
                ),
              ),
            ]),

            // Time Configuration
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('TIME CONFIGURATION', style: ProtoText.t3().copyWith(fontWeight: FontWeight.w800, letterSpacing: 0.5)),
              const SizedBox(height: 4),
              Text('Priority Resolution Times', style: AppText.display(size: 16, weight: FontWeight.w700, letterSpacing: -0.2)),
            ]),

            // Priority Cards
            priorityCard('Critical Priority', _critical, 'criticalFirstResponseTime', 'criticalFirstResponseTimeUnit', 'criticalResolutionTime', 'criticalResolutionTimeUnit'),
            priorityCard('High Priority', _high, 'highFirstResponseTime', 'highFirstResponseTimeUnit', 'highResolutionTime', 'highResolutionTimeUnit'),
            priorityCard('Medium Priority', _medium, 'mediumFirstResponseTime', 'mediumFirstResponseTimeUnit', 'mediumResolutionTime', 'mediumResolutionTimeUnit'),
            priorityCard('Low Priority', _low, 'lowFirstResponseTime', 'lowFirstResponseTimeUnit', 'lowResolutionTime', 'lowResolutionTimeUnit'),

            // Status Toggle Section
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Status', style: AppText.sans(size: 13.5, weight: FontWeight.w700, color: AppColors.ink)),
                      const SizedBox(height: 2),
                      Text(
                        active ? 'ON' : 'OFF',
                        style: ProtoText.t3(color: active ? AppColors.evaGreenDark : AppColors.ink3).copyWith(fontWeight: FontWeight.w800),
                      ),
                    ]),
                  ),
                  ProtoSwitch(
                    value: active,
                    onChanged: (val) => setSt(() => active = val),
                  ),
                ],
              ),
            ),

            // Create / Save + Cancel
            ProtoButton(
              policy == null ? 'Create' : 'Save',
              icon: Icons.check_rounded,
              block: true,
              busy: saving,
              onTap: saving ? null : () async {
                final name = nameCtrl.text.trim();
                final desc = descCtrl.text.trim();

                if (name.isEmpty || selDept == null) {
                  _snack('Policy Name and Department are required', err: true);
                  return;
                }

                final payload = <String, dynamic>{
                  'name': name,
                  'description': desc,
                  'department': selDept,
                  'active': active,
                };

                for (final k in times.keys) {
                  final valStr = times[k]!.text.trim();
                  if (valStr.isEmpty) {
                    _snack('All priority targets are required', err: true);
                    return;
                  }
                  final parsed = int.tryParse(valStr);
                  if (parsed == null || parsed <= 0) {
                    _snack('Targets must be positive numbers', err: true);
                    return;
                  }
                  payload[k] = parsed;
                }

                for (final k in units.keys) {
                  payload[k] = units[k];
                }

                setSt(() => saving = true);
                try {
                  final repo = AppScope.of(context).ticketing;
                  if (policy == null) {
                    await repo.createSlaPolicy(payload);
                    _snack('SLA policy created successfully');
                  } else {
                    final id = policy['id'] ?? policy['_id'] ?? '';
                    await repo.updateSlaPolicy(id, payload);
                    _snack('SLA policy updated successfully');
                  }
                  if (ctx.mounted) Navigator.of(ctx).pop();
                  _loadData();
                } catch (e) {
                  _snack('Failed to save SLA policy: $e', err: true);
                  setSt(() => saving = false);
                }
              },
            ),
            ProtoButton.soft('Cancel', block: true, onTap: () => Navigator.of(ctx).pop()),
          ],
        );
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    return _SubPage(
      title: 'SLA Policies',
      onBack: () => Navigator.of(context).pop(),
      onTab: (i) {
        if (i != 2) {
          Navigator.of(context).pop(i);
        }
      },
      child: _loading
          ? const SkeletonCards(count: 4, padding: EdgeInsets.fromLTRB(16, 10, 16, 16))
          : RefreshIndicator(
              onRefresh: _loadData,
              color: AppColors.evaGreen,
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 30),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Add Policy: in the page, right-aligned above the
                    // policies (as on the web), not in the header.
                    Align(
                      alignment: Alignment.centerRight,
                      child: ProtoButton('Add Policy', icon: Icons.add_rounded, small: true, onTap: () => _showFormModal()),
                    ),
                    const SizedBox(height: 12),
                    // Policies List
                    if (_policies.isEmpty)
                      const ProtoEmptyState(icon: Icons.timer_outlined, title: 'No SLA Policies found')
                    else
                      ListView.builder(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        padding: EdgeInsets.zero,
                        itemCount: _policies.length,
                        itemBuilder: (ctx, i) {
                          final p = _policies[i];
                          final id = p['id'] ?? p['_id'] ?? '';
                          final active = p['active'] == true;
                          final name = p['name']?.toString() ?? 'SLA Policy';
                          final isExpanded = _expanded[id] == true;

                          return Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: AppCard(
                              padding: const EdgeInsets.all(14),
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Row(children: [
                                  _SnoBadge(i + 1),
                                  Expanded(
                                    child: Text(
                                      name,
                                      style: AppText.sans(size: 16, weight: FontWeight.w700, color: AppColors.ink),
                                    ),
                                  ),
                                  IconButton(
                                    onPressed: () => _showActionsSheet(p),
                                    tooltip: 'Policy actions',
                                    constraints: const BoxConstraints.tightFor(width: 36, height: 36),
                                    padding: EdgeInsets.zero,
                                    icon: const Icon(Icons.more_vert_rounded, size: 18, color: AppColors.ink3),
                                  ),
                                ]),
                                const SizedBox(height: 8),
                                Row(children: [
                                  ProtoPill((p['department'] ?? 'General').toString(), pal: ProtoPal.blue),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      p['description']?.toString() ?? 'No description',
                                      style: ProtoText.t3(),
                                    ),
                                  ),
                                ]),
                                const SizedBox(height: 8),
                                Text(
                                  'Created ${_fmtDate(p['createdAt'] ?? p['created'])} · Updated ${_fmtDate(p['updatedAt'] ?? p['updated'])}',
                                  style: ProtoText.t3(),
                                ),
                                const SizedBox(height: 8),
                                Row(children: [
                                  Expanded(
                                    child: Text(active ? 'Active' : 'Inactive', style: AppText.sans(size: 16, weight: FontWeight.w600, color: AppColors.ink)),
                                  ),
                                  ProtoSwitch(
                                    value: active,
                                    onChanged: (_) => _toggleStatus(p),
                                  ),
                                ]),
                                const SizedBox(height: 8),

                                // Collapsible priority times section
                                GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () {
                                    setState(() {
                                      final current = _expanded[id] ?? false;
                                      _expanded[id] = !current;
                                    });
                                  },
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 2),
                                    child: Text(
                                      isExpanded ? 'Hide Priority Details' : 'Show Priority Details',
                                      style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: AppColors.evaGreenDark),
                                    ),
                                  ),
                                ),
                                if (isExpanded) ...[
                                  const SizedBox(height: 8),
                                  Column(
                                    children: [
                                      Row(
                                        children: [
                                          Expanded(
                                            child: _priorityMiniCard(
                                              'Critical',
                                              _critical,
                                              p['criticalFirstResponseTime'],
                                              p['criticalFirstResponseTimeUnit'] ?? p['criticalFirstResponseUnit'],
                                              p['criticalResolutionTime'] ?? p['criticalResponseTime'] ?? p['responseTime'],
                                              p['criticalResolutionTimeUnit'] ?? p['criticalResponseTimeUnit'] ?? p['responseTimeUnit'],
                                            ),
                                          ),
                                          const SizedBox(width: 12),
                                          Expanded(
                                            child: _priorityMiniCard(
                                              'High',
                                              _high,
                                              p['highFirstResponseTime'],
                                              p['highFirstResponseTimeUnit'] ?? p['highFirstResponseUnit'],
                                              p['highResolutionTime'] ?? p['highResponseTime'],
                                              p['highResolutionTimeUnit'] ?? p['highResponseTimeUnit'],
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 12),
                                      Row(
                                        children: [
                                          Expanded(
                                            child: _priorityMiniCard(
                                              'Medium',
                                              _medium,
                                              p['mediumFirstResponseTime'],
                                              p['mediumFirstResponseTimeUnit'] ?? p['mediumFirstResponseUnit'],
                                              p['mediumResolutionTime'] ?? p['mediumResponseTime'] ?? p['resolutionTime'],
                                              p['mediumResolutionTimeUnit'] ?? p['mediumResponseTimeUnit'] ?? p['resolutionTimeUnit'],
                                            ),
                                          ),
                                          const SizedBox(width: 12),
                                          Expanded(
                                            child: _priorityMiniCard(
                                              'Low',
                                              _low,
                                              p['lowFirstResponseTime'],
                                              p['lowFirstResponseTimeUnit'] ?? p['lowFirstResponseUnit'],
                                              p['lowResolutionTime'] ?? p['lowResponseTime'],
                                              p['lowResolutionTimeUnit'] ?? p['lowResponseTimeUnit'],
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ],
                              ]),
                            ),
                          );
                        },
                      ),
                  ],
                ),
              ),
            ),
    );
  }

}

/// `.sno`: a small paper badge with the row number.
class _SnoBadge extends StatelessWidget {
  final int n;
  const _SnoBadge(this.n);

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

/// A `.selwrap` select: the input box with a dropdown inside.
class _SelectBox extends StatelessWidget {
  final Widget child;
  final double? width;
  const _SelectBox({required this.child, this.width});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 48,
      width: width,
      padding: const EdgeInsets.only(left: 14, right: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.line, width: 1.5),
      ),
      child: DropdownButtonHideUnderline(child: child),
    );
  }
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

/// `.field>span`: 12px bold label with a red asterisk when required.
Widget _fieldLabel(String text, {bool required = false}) => Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text.rich(TextSpan(children: [
        TextSpan(text: text, style: AppText.sans(size: 12, weight: FontWeight.w700, color: AppColors.ink2)),
        if (required) TextSpan(text: ' *', style: AppText.sans(size: 12, weight: FontWeight.w700, color: AppColors.danger)),
      ])),
    );

/// `.input`: white, 14 radius, 1.5px hairline, green when focused.
InputDecoration _inputDeco(String hint, {Widget? prefixIcon, bool dense = false}) {
  OutlineInputBorder b(Color c) => OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: c, width: 1.5));
  return InputDecoration(
    isDense: true,
    hintText: hint,
    hintStyle: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink3),
    prefixIcon: prefixIcon,
    filled: true,
    fillColor: Colors.white,
    counterText: '',
    contentPadding: EdgeInsets.symmetric(horizontal: 14, vertical: dense ? 11 : 14),
    border: b(AppColors.line),
    enabledBorder: b(AppColors.line),
    disabledBorder: b(AppColors.line),
    focusedBorder: b(AppColors.evaGreen),
  );
}

TextStyle get _inputText => AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink);

/// `.bsheet`: white sheet, 28 top radius, grab handle, title + close square.
class _ProtoSheet extends StatelessWidget {
  final String title;
  final List<Widget> children;
  final VoidCallback? onClose;
  final double? height;
  const _ProtoSheet({required this.title, required this.children, this.onClose, this.height});

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    return Container(
      height: height,
      constraints: BoxConstraints(maxHeight: mq.size.height * 0.88),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        boxShadow: [BoxShadow(color: Color(0x3309180E), blurRadius: 40, offset: Offset(0, -12))],
      ),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const ProtoSheetHandle(),
        ProtoSheetHeader(title, onClose: onClose),
        Flexible(
          fit: height == null ? FlexFit.loose : FlexFit.tight,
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

/// `confirmBox()`: a centred card — title, text, soft Cancel + OK on the right.
class _ProtoDialog extends StatelessWidget {
  final String title;
  final String text;
  final String okLabel;
  final String cancelLabel;
  /// A red OK button (delete, deactivate); green otherwise.
  final bool danger;
  final VoidCallback onCancel;
  final VoidCallback onOk;
  const _ProtoDialog({
    required this.title,
    required this.text,
    required this.okLabel,
    this.cancelLabel = 'Cancel',
    this.danger = true,
    required this.onCancel,
    required this.onOk,
  });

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
