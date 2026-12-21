import 'package:flutter/material.dart';
import '../api/app_scope.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import '../widgets/common.dart';
import '../widgets/proto_ui.dart';
import '../widgets/skeleton.dart';
import '../widgets/dashboard_sheets.dart' show appToast;

class DepartmentsScreen extends StatefulWidget {
  const DepartmentsScreen({super.key});

  @override
  State<DepartmentsScreen> createState() => _DepartmentsScreenState();
}

class _DepartmentsScreenState extends State<DepartmentsScreen> {
  bool _loading = false;
  List<Map<String, dynamic>> _departments = [];
  int _currentPage = 1;
  static const int _pageSize = 10;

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
      final data = await repo.fetchAllDepartments();
      if (mounted) {
        setState(() {
          _departments = data;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        _snack('Failed to load departments: $e', err: true);
      }
    }
  }

  void _snack(String m, {bool err = false}) {
    appToast(context, m);
  }

  Future<void> _deleteDept(Map<String, dynamic> dept) async {
    final id = dept['id'] ?? dept['_id'] ?? '';
    final name = dept['name'] ?? 'Department';
    final repo = AppScope.of(context).ticketing;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => _ProtoDialog(
        title: 'Delete Department',
        text: 'Are you sure you want to delete department "$name"?',
        okLabel: 'Delete',
        onCancel: () => Navigator.of(ctx).pop(false),
        onOk: () => Navigator.of(ctx).pop(true),
      ),
    );
    if (confirm != true) return;

    try {
      await repo.deleteDepartment(id);
      _snack('Department deleted successfully');
      _loadData();
    } catch (e) {
      _snack('Failed to delete department: $e', err: true);
    }
  }

  String _fmtDate(dynamic v) {
    if (v == null) return 'N/A';
    final d = DateTime.tryParse(v.toString());
    if (d == null) return v.toString();

    // Format to "MMM dd, yyyy" e.g. "Oct 22, 2025"
    final months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec'
    ];
    return '${months[d.month - 1]} ${d.day.toString().padLeft(2, '0')}, ${d.year}';
  }

  void _showAddDialog() {
    final nameCtrl = TextEditingController();
    bool saving = false;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setSt) {
        return _ProtoSheet(
          title: 'Add New Department',
          onClose: () => Navigator.of(ctx).pop(),
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _fieldLabel('Department Name', required: true),
                TextField(
                  controller: nameCtrl,
                  maxLength: 50,
                  style: _inputText,
                  decoration: _inputDeco('Enter department name [e.g. Sales, Support, Tech...]'),
                  onChanged: (_) => setSt(() {}),
                ),
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.centerRight,
                  child: Text('${nameCtrl.text.length}/50', style: ProtoText.t3()),
                ),
              ],
            ),
            ProtoButton(
              'Add Department',
              block: true,
              busy: saving,
              onTap: saving
                  ? null
                  : () async {
                      final name = nameCtrl.text.trim();
                      if (name.isEmpty) {
                        _snack('Department Name is required', err: true);
                        return;
                      }
                      setSt(() => saving = true);
                      try {
                        await AppScope.of(context)
                            .ticketing
                            .createDepartment({'name': name});
                        _snack('Department created successfully');
                        if (ctx.mounted) Navigator.of(ctx).pop();
                        _loadData();
                      } catch (e) {
                        _snack('Failed to create department: $e', err: true);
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
    // Computations
    final totalDepts = _departments.length;
    final totalAgents = _departments.fold<int>(0, (sum, d) {
      final cnt = int.tryParse(d['agentsCount']?.toString() ?? '0') ?? 0;
      return sum + cnt;
    });

    final totalPages = (totalDepts / _pageSize).ceil();
    final startIdx = (_currentPage - 1) * _pageSize;
    final endIdx = startIdx + _pageSize > totalDepts
        ? totalDepts
        : startIdx + _pageSize;
    final pagedList = totalDepts > 0
        ? _departments.sublist(startIdx, endIdx)
        : <Map<String, dynamic>>[];

    final th = AppText.sans(size: 11, weight: FontWeight.w700, color: AppColors.ink3);

    Widget pageBtn({required Widget child, VoidCallback? onTap, bool active = false}) => GestureDetector(
          onTap: onTap,
          child: Container(
            height: 30,
            constraints: const BoxConstraints(minWidth: 30),
            margin: const EdgeInsets.only(left: 6),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: active ? AppColors.evaGreen50 : Colors.white,
              border: Border.all(color: active ? AppColors.evaGreen200 : AppColors.line),
              borderRadius: BorderRadius.circular(10),
            ),
            child: child,
          ),
        );

    return _SubPage(
      title: 'Department Configuration',
      onBack: () => Navigator.of(context).pop(),
      onTab: (i) {
        if (i != 2) {
          Navigator.of(context).pop(i);
        }
      },
      child: _loading
          ? const SkeletonTable(rows: 8, columns: 3, padding: EdgeInsets.fromLTRB(16, 10, 16, 16))
          : SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 30),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Department Management card
                  AppCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Department Management',
                            style: AppText.display(size: 16, weight: FontWeight.w700, letterSpacing: -0.2)),
                        const SizedBox(height: 10),
                        Wrap(spacing: 8, runSpacing: 8, children: [
                          ProtoPill('$totalDepts departments', pal: ProtoPal.blue),
                          ProtoPill('$totalAgents total agents', pal: ProtoPal.green),
                        ]),
                        const SizedBox(height: 10),

                        // Refresh and Add Department Buttons
                        Row(
                          children: [
                            ProtoButton.outline('Refresh', icon: Icons.refresh_rounded, small: true, onTap: _loadData),
                            const SizedBox(width: 8),
                            Flexible(child: ProtoButton('Add Department', icon: Icons.add_rounded, small: true, onTap: _showAddDialog)),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Departments table
                  AppCard(
                    padding: EdgeInsets.zero,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Table Headers
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                          decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
                          child: Row(
                            children: [
                              Expanded(flex: 5, child: Text('Department', style: th)),
                              Expanded(flex: 3, child: Text('Agents', style: th)),
                              const Expanded(flex: 3, child: SizedBox()),
                            ],
                          ),
                        ),

                        // Department Rows
                        if (totalDepts == 0)
                          const ProtoEmptyState(icon: Icons.apartment_rounded, title: 'No departments found.')
                        else
                          ...pagedList.map((dept) {
                            final count = int.tryParse(
                                    dept['agentsCount']?.toString() ??
                                        '0') ??
                                0;
                            final canDelete = count == 0;
                            return Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
                              decoration: const BoxDecoration(
                                border: Border(bottom: BorderSide(color: AppColors.line2)),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    flex: 5,
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                            dept['name']?.toString() ??
                                                'Department',
                                            style: AppText.sans(size: 12, weight: FontWeight.w700, color: AppColors.ink)),
                                        const SizedBox(height: 2),
                                        Text(
                                            _fmtDate(dept['createdAt'] ??
                                                dept['created']),
                                            style: ProtoText.t3()),
                                      ],
                                    ),
                                  ),
                                  Expanded(
                                    flex: 3,
                                    child: Align(
                                      alignment: Alignment.centerLeft,
                                      child: Container(
                                        constraints: const BoxConstraints(minWidth: 26),
                                        height: 26,
                                        padding: const EdgeInsets.symmetric(horizontal: 6),
                                        decoration: BoxDecoration(
                                          color: count > 0 ? const Color(0xFFFBF1D8) : AppColors.evaGreen50,
                                          borderRadius: BorderRadius.circular(999),
                                        ),
                                        child: Center(
                                          widthFactor: 1,
                                          child: Text(
                                          '$count',
                                          style: AppText.sans(
                                              size: 11,
                                              weight: FontWeight.w800,
                                              color: count > 0 ? const Color(0xFF8A5A00) : AppColors.evaGreenDark),
                                        ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  Expanded(
                                    flex: 3,
                                    child: Align(
                                      alignment: Alignment.centerLeft,
                                      child: SizedBox(
                                        height: 32,
                                        child: FittedBox(
                                          child: ProtoButton.danger(
                                            'Delete',
                                            small: true,
                                            onTap: canDelete
                                                ? () => _deleteDept(dept)
                                                : null,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          }),

                        // Pagination row
                        if (totalPages > 1)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  '${startIdx + 1}-$endIdx of $totalDepts',
                                  style: ProtoText.t3(),
                                ),
                                Row(
                                  children: [
                                    pageBtn(
                                      onTap: _currentPage > 1
                                          ? () => setState(() => _currentPage--)
                                          : null,
                                      child: Icon(Icons.chevron_left_rounded,
                                          size: 18,
                                          color: _currentPage > 1
                                              ? AppColors.ink2
                                              : AppColors.ink4),
                                    ),
                                    ...List.generate(totalPages, (index) {
                                      final pg = index + 1;
                                      final active = pg == _currentPage;
                                      return pageBtn(
                                        onTap: () =>
                                            setState(() => _currentPage = pg),
                                        active: active,
                                        child: Text(
                                          '$pg',
                                          style: AppText.sans(
                                              size: 12,
                                              weight: FontWeight.w700,
                                              color: active
                                                  ? AppColors.evaGreenDark
                                                  : AppColors.ink2),
                                        ),
                                      );
                                    }),
                                    pageBtn(
                                      onTap: _currentPage < totalPages
                                          ? () => setState(() => _currentPage++)
                                          : null,
                                      child: Icon(Icons.chevron_right_rounded,
                                          size: 18,
                                          color: _currentPage < totalPages
                                              ? AppColors.ink2
                                              : AppColors.ink4),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Disclaimer
                  Text(
                    'Departments are used to categorize and assign tickets. Departments with agents assigned cannot be deleted.',
                    style: ProtoText.t3().copyWith(height: 1.4),
                  ),
                ],
              ),
            ),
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
  const _ProtoSheet({required this.title, required this.children, this.onClose});

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    return Container(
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
  final VoidCallback onCancel;
  final VoidCallback onOk;
  const _ProtoDialog({required this.title, required this.text, required this.okLabel, required this.onCancel, required this.onOk});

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
              ProtoButton.soft('Cancel', small: true, onTap: onCancel),
              const SizedBox(width: 8),
              ProtoButton.danger(okLabel, small: true, onTap: onOk),
            ]),
          ]),
        ),
      ),
    );
  }
}
