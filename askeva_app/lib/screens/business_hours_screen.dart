import 'package:flutter/material.dart';
import '../api/app_scope.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import '../widgets/dashboard_sheets.dart' show appToast;
import '../widgets/common.dart';
import '../widgets/proto_ui.dart';
import '../widgets/skeleton.dart';

class BusinessHoursScreen extends StatefulWidget {
  const BusinessHoursScreen({super.key});

  @override
  State<BusinessHoursScreen> createState() => _BusinessHoursScreenState();
}

class _BusinessHoursScreenState extends State<BusinessHoursScreen> {
  bool _loading = false;
  bool _saving = false;
  String _timezone = 'America/New_York';

  // State structure for each day
  final Map<String, Map<String, dynamic>> _days = {
    'monday': {'enabled': true, 'start': '09:00', 'end': '18:00', 'breaks': []},
    'tuesday': {'enabled': true, 'start': '09:00', 'end': '18:00', 'breaks': []},
    'wednesday': {'enabled': true, 'start': '09:00', 'end': '18:00', 'breaks': []},
    'thursday': {'enabled': true, 'start': '09:00', 'end': '18:00', 'breaks': []},
    'friday': {'enabled': true, 'start': '09:00', 'end': '18:00', 'breaks': []},
    'saturday': {'enabled': false, 'start': '10:00', 'end': '16:00', 'breaks': []},
    'sunday': {'enabled': false, 'start': '10:00', 'end': '16:00', 'breaks': []},
  };

  final List<String> _timezones = [
    'America/New_York',
    'America/Chicago',
    'America/Denver',
    'America/Los_Angeles',
    'Europe/London',
    'Europe/Paris',
    'Asia/Tokyo',
    'Australia/Sydney',
  ];

  final Map<String, String> _dayLabels = {
    'monday': 'Monday',
    'tuesday': 'Tuesday',
    'wednesday': 'Wednesday',
    'thursday': 'Thursday',
    'friday': 'Friday',
    'saturday': 'Saturday',
    'sunday': 'Sunday',
  };

  @override
  void initState() {
    super.initState();
    _loadSettings();
  }

  Future<void> _loadSettings() async {
    if (!mounted) return;
    setState(() => _loading = true);
    try {
      final repo = AppScope.of(context).ticketing;
      final settings = await repo.fetchTicketSettings();

      if (mounted) {
        setState(() {
          if (settings.containsKey('timezone')) {
            _timezone = settings['timezone'].toString();
          }

          // Parse businessHours from settings if exists
          final bh = settings['businessHours'] ?? settings['workingHours'];
          if (bh is Map) {
            bh.forEach((key, val) {
              final dayKey = key.toString().toLowerCase();
              // handle both mon/monday
              final targetDayKey = _days.keys.firstWhere(
                (d) => d == dayKey || d.startsWith(dayKey),
                orElse: () => '',
              );

              if (targetDayKey.isNotEmpty && val is Map) {
                _days[targetDayKey] = {
                  'enabled': val['enabled'] ?? val['open'] ?? false,
                  'start': val['start']?.toString() ?? '09:00',
                  'end': val['end']?.toString() ?? '18:00',
                  'breaks': val['breaks'] is List ? val['breaks'] : [],
                };
              }
            });
          }
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        _snack('Failed to load settings: $e', err: true);
      }
    }
  }

  void _snack(String m, {bool err = false}) {
    appToast(context, m);
  }

  String _calculateWorkingHours(String day) {
    final d = _days[day]!;
    if (d['enabled'] != true) return 'Closed';
    try {
      final startParts = d['start'].toString().split(':');
      final endParts = d['end'].toString().split(':');
      final sMin = int.parse(startParts[0]) * 60 + int.parse(startParts[1]);
      final eMin = int.parse(endParts[0]) * 60 + int.parse(endParts[1]);

      int breakMin = 0;
      final brks = d['breaks'] as List;
      for (final b in brks) {
        if (b is Map) {
          final bsParts = b['start'].toString().split(':');
          final beParts = b['end'].toString().split(':');
          final bsMin = int.parse(bsParts[0]) * 60 + int.parse(bsParts[1]);
          final beMin = int.parse(beParts[0]) * 60 + int.parse(beParts[1]);
          if (beMin > bsMin) breakMin += (beMin - bsMin);
        }
      }

      final totalMin = (eMin - sMin) - breakMin;
      if (totalMin <= 0) return 'Closed';
      final h = totalMin ~/ 60;
      final m = totalMin % 60;
      return m > 0 ? '${h}h ${m}m' : '${h}h';
    } catch (_) {
      return 'Closed';
    }
  }

  TimeOfDay _parseTime(String tStr) {
    try {
      final parts = tStr.split(':');
      return TimeOfDay(hour: int.parse(parts[0]), minute: int.parse(parts[1]));
    } catch (_) {
      return const TimeOfDay(hour: 9, minute: 0);
    }
  }

  String _formatTimeOfDay(TimeOfDay t) {
    final hour = t.hourOfPeriod == 0 ? 12 : t.hourOfPeriod;
    final period = t.period == DayPeriod.am ? 'AM' : 'PM';
    return '${hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')} $period';
  }

  String _formatTimeOfDay24(TimeOfDay t) {
    return '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  }

  Future<void> _pickTime(String day, String field) async {
    final d = _days[day]!;
    final curr = _parseTime(d[field].toString());
    final picked = await showTimePicker(
      context: context,
      initialTime: curr,
      builder: (ctx, child) => Theme(
        data: Theme.of(context).copyWith(
          colorScheme: const ColorScheme.light(
            primary: AppColors.evaGreen,
            onPrimary: Colors.white,
            onSurface: AppColors.ink,
          ),
        ),
        child: child!,
      ),
    );
    if (picked != null) {
      setState(() {
        d[field] = _formatTimeOfDay24(picked);
      });
    }
  }

  void _showTimezoneSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _ProtoSheet(
        title: 'Timezone',
        onClose: () => Navigator.of(ctx).pop(),
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: _timezones.map((tz) {
              final selected = _timezone == tz;
              return InkWell(
                onTap: () {
                  setState(() => _timezone = tz);
                  Navigator.of(ctx).pop();
                },
                borderRadius: BorderRadius.circular(16),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(children: [
                    const ProtoTile(Icons.public_rounded, size: 38, pal: (AppColors.surface3, AppColors.ink)),
                    const SizedBox(width: 12),
                    Expanded(child: Text(tz, style: AppText.sans(size: 14, weight: FontWeight.w700, color: AppColors.ink))),
                    if (selected) const Icon(Icons.check_rounded, size: 20, color: AppColors.ink),
                  ]),
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  void _showBreaksModal(String day) {
    final d = _days[day]!;
    final dayLabel = _dayLabels[day]!;

    // Create a copy of the breaks list
    final List draft = List.from(d['breaks']?.map((x) => Map<String, dynamic>.from(x)) ?? []);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setSt) {
        return _ProtoSheet(
          title: 'Configure Breaks',
          onClose: () => Navigator.of(ctx).pop(),
          children: [
            Transform.translate(offset: const Offset(0, -8), child: Text(dayLabel, style: ProtoText.t3())),
            if (draft.isEmpty)
              Text('No breaks added yet.', style: ProtoText.t3())
            else
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: List.generate(draft.length, (i) {
                  final b = draft[i];
                  final startT = _parseTime(b['start'].toString());
                  final endT = _parseTime(b['end'].toString());

                  Future<void> pickBreakTime(String field) async {
                    final current = _parseTime(b[field].toString());
                    final picked = await showTimePicker(
                      context: context,
                      initialTime: current,
                      builder: (ctx, child) => Theme(
                        data: Theme.of(context).copyWith(
                          colorScheme: const ColorScheme.light(primary: AppColors.evaGreen),
                        ),
                        child: child!,
                      ),
                    );
                    if (picked != null) {
                      setSt(() {
                        b[field] = _formatTimeOfDay24(picked);
                      });
                    }
                  }

                  final timeStyle = AppText.sans(size: 14, weight: FontWeight.w600, color: AppColors.ink);
                  return Container(
                    margin: EdgeInsets.only(top: i == 0 ? 0 : 10),
                    padding: const EdgeInsets.only(left: 12, right: 4, top: 4, bottom: 4),
                    decoration: BoxDecoration(color: AppColors.surface2, borderRadius: BorderRadius.circular(16)),
                    child: Row(children: [
                      GestureDetector(
                        onTap: () => pickBreakTime('start'),
                        child: Text(_formatTimeOfDay(startT), style: timeStyle),
                      ),
                      Text('  to  ', style: timeStyle),
                      GestureDetector(
                        onTap: () => pickBreakTime('end'),
                        child: Text(_formatTimeOfDay(endT), style: timeStyle),
                      ),
                      const Spacer(),
                      IconButton(
                        onPressed: () => setSt(() => draft.removeAt(i)),
                        tooltip: 'Delete break',
                        icon: const Icon(Icons.delete_outline_rounded, size: 18, color: AppColors.ink3),
                      ),
                    ]),
                  );
                }),
              ),
            Row(children: [
              Expanded(
                child: ProtoButton.outline(
                  'Add Break',
                  icon: Icons.add_rounded,
                  block: true,
                  onTap: () => setSt(() => draft.add({'start': '13:00', 'end': '14:00'})),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ProtoButton(
                  'Save breaks',
                  block: true,
                  onTap: () {
                    setState(() {
                      d['breaks'] = draft;
                    });
                    Navigator.of(ctx).pop();
                    _snack('Breaks saved');
                  },
                ),
              ),
            ]),
          ],
        );
      }),
    );
  }
  Future<void> _saveAll() async {
    final repo = AppScope.of(context).ticketing;
    setState(() => _saving = true);
    try {
      final payload = {
        'timezone': _timezone,
        'businessHours': _days,
      };

      await repo.updateTicketSettings(payload);
      if (!mounted) return;
      _snack('Business hours saved successfully');
      Navigator.of(context).pop();
    } catch (e) {
      _snack('Failed to save business hours: $e', err: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }
  @override
  Widget build(BuildContext context) {
    Widget timeField(String label, String dayKey, String field) => Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _fieldLabel(label),
            GestureDetector(
              onTap: () => _pickTime(dayKey, field),
              child: Container(
                height: 48,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppColors.line, width: 1.5),
                ),
                child: Row(children: [
                  Expanded(
                    child: Text(_formatTimeOfDay(_parseTime(_days[dayKey]![field])),
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: _inputText),
                  ),
                  const Icon(Icons.schedule_rounded, size: 17, color: AppColors.ink),
                ]),
              ),
            ),
          ]),
        );

    return _SubPage(
      title: 'Business Hours',
      onBack: () => Navigator.of(context).pop(),
      onTab: (i) {
        if (i != 2) {
          Navigator.of(context).pop(i);
        }
      },
      floatingActionButton: _loading
          ? null
          : _SaveFab(
              label: 'Save All',
              busy: _saving,
              onTap: _saving ? null : _saveAll,
            ),
      child: _loading
          ? const SkeletonForm(fields: 6, button: false, padding: EdgeInsets.fromLTRB(16, 10, 16, 16))
          : SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 90),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AppCard(
                    child: Row(children: [
                      Expanded(
                        child: Text('Working Hours', style: AppText.display(size: 16, weight: FontWeight.w700, letterSpacing: -0.2)),
                      ),
                      ProtoChip(
                        label: _timezone,
                        icon: Icons.public_rounded,
                        onTap: _showTimezoneSheet,
                      ),
                    ]),
                  ),
                  ..._days.keys.map((dayKey) {
                    final dayVal = _days[dayKey]!;
                    final isOpen = dayVal['enabled'] == true;
                    final hoursStr = _calculateWorkingHours(dayKey);

                    return Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: AppCard(
                        padding: const EdgeInsets.all(14),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          Row(children: [
                            Expanded(
                              child: Text(_dayLabels[dayKey]!, style: AppText.sans(size: 16, weight: FontWeight.w700, color: AppColors.ink)),
                            ),
                            Text(hoursStr, style: ProtoText.t3()),
                            const SizedBox(width: 10),
                            Text(isOpen ? 'Open' : 'Closed', style: ProtoText.t3()),
                            const SizedBox(width: 6),
                            ProtoSwitch(
                              value: isOpen,
                              onChanged: (v) => setState(() => dayVal['enabled'] = v),
                            ),
                          ]),
                          if (isOpen) ...[
                            const SizedBox(height: 10),
                            Row(children: [
                              timeField('Start Time', dayKey, 'start'),
                              const SizedBox(width: 8),
                              timeField('End Time', dayKey, 'end'),
                            ]),
                            const SizedBox(height: 10),
                            Row(children: [
                              Expanded(
                                child: Text(
                                  dayVal['breaks'].length > 0 ? 'Breaks: ${dayVal['breaks'].length} configured' : 'Breaks: No breaks configured',
                                  style: ProtoText.t3(),
                                ),
                              ),
                              ProtoButton.outline(
                                'Configure Breaks',
                                small: true,
                                onTap: () => _showBreaksModal(dayKey),
                              ),
                            ]),
                          ],
                        ]),
                      ),
                    );
                  }),
                ],
              ),
            ),
    );
  }

}

/// `.fab`: the gradient "Save All" pill; a spinner replaces the icon while saving.
class _SaveFab extends StatelessWidget {
  final String label;
  final bool busy;
  final VoidCallback? onTap;
  const _SaveFab({required this.label, required this.busy, required this.onTap});

  @override
  Widget build(BuildContext context) {
    const shadow = [Shadow(color: Color(0x40235A0C), blurRadius: 1, offset: Offset(0, 1))];
    return Container(
      height: 56,
      decoration: BoxDecoration(
        gradient: AppColors.buttonGradient,
        borderRadius: BorderRadius.circular(20),
        boxShadow: const [BoxShadow(color: Color(0x6656C221), blurRadius: 28, offset: Offset(0, 14))],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (busy)
                const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
              else
                const Icon(Icons.check_rounded, size: 20, color: Colors.white, shadows: shadow),
              const SizedBox(width: 8),
              Text(label, style: AppText.sans(size: 14, weight: FontWeight.w700, color: Colors.white).copyWith(shadows: shadow)),
            ]),
          ),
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
  final Widget? floatingActionButton;
  final Widget child;
  const _SubPage({required this.title, required this.onBack, required this.onTab, this.floatingActionButton, required this.child});

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    return Scaffold(
      backgroundColor: AppColors.surface2,
      floatingActionButton: floatingActionButton,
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

/// `.input` text: 14px, ink.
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

