import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:record/record.dart';
import 'package:path_provider/path_provider.dart';
import '../widgets/mic_permission.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:audioplayers/audioplayers.dart' show AudioPlayer, UrlSource;
import '../api/app_scope.dart';
import '../api/note_upload_rules.dart';
import '../api/appointment_activity.dart';
import '../api/notes_order.dart';
import '../api/ticket_web_rules.dart';
import '../api/ticket_print.dart' show ticketActivityLogText, ticketActivityLogFileName;
import '../api/dto.dart';
import '../theme/app_colors.dart';
import '../theme/app_fonts.dart';
import '../theme/app_theme.dart';
import '../theme/app_typography.dart';
import '../widgets/common.dart';
import '../widgets/conversation_launch.dart';
import '../widgets/dashboard_sheets.dart' show appToast;
import '../widgets/note_media_preview.dart';
import 'conversation_screen.dart' show VoiceMessagePlayer;
import '../widgets/media_viewer.dart' show MediaKind, downloadMedia, openMedia, saveBytesToDownloads;
import '../widgets/proto_ui.dart';
import '../widgets/skeleton.dart';

// ---------------------------------------------------------------------------
// New-UI building blocks for the appointment and ticket detail screens,
// following the prototype (AskEVA-New-UI-Prototype.html › core.js /
// styles.css). Presentation only: every callback comes from the screen.
// ---------------------------------------------------------------------------

/// The gradient header bar with a back button (`appbar({ back: true })`).
Widget _backHeader(BuildContext context, String title, {Widget? trailing}) {
  return GreenHeaderBar(
    title: title,
    leading: GlassIconButton(icon: Icons.arrow_back_rounded, tooltip: 'Back', onTap: () => Navigator.of(context).pop()),
    actions: [?trailing],
    overlap: false,
  );
}

/// The prototype's text tabs (`.ltabs`): heading font, muted when inactive,
/// a short green bar under the active one.
Widget _tabRow(List<String> tabs, int selected, ValueChanged<int> onChanged) =>
    _LineTabs(tabs: tabs, selected: selected, onChanged: onChanged);

class _LineTabs extends StatefulWidget {
  final List<String> tabs;
  final int selected;
  final ValueChanged<int> onChanged;
  const _LineTabs({required this.tabs, required this.selected, required this.onChanged});

  @override
  State<_LineTabs> createState() => _LineTabsState();
}

class _LineTabsState extends State<_LineTabs> {
  late List<GlobalKey> _keys = [for (final _ in widget.tabs) GlobalKey()];

  @override
  void didUpdateWidget(covariant _LineTabs old) {
    super.didUpdateWidget(old);
    if (old.tabs.length != widget.tabs.length) _keys = [for (final _ in widget.tabs) GlobalKey()];
    if (old.selected != widget.selected) _reveal();
  }

  // Scrolls the active tab into view (like `scrollIntoView({ inline: 'nearest' })`).
  void _reveal() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || widget.selected < 0 || widget.selected >= _keys.length) return;
      final ctx = _keys[widget.selected].currentContext;
      if (ctx == null) return;
      const d = Duration(milliseconds: 250);
      Scrollable.ensureVisible(ctx, duration: d, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
      Scrollable.ensureVisible(ctx, duration: d, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart);
    });
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 18),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (var i = 0; i < widget.tabs.length; i++)
              GestureDetector(
                key: _keys[i],
                behavior: HitTestBehavior.opaque,
                onTap: () => widget.onChanged(i),
                child: Padding(
                  padding: EdgeInsets.only(right: i == widget.tabs.length - 1 ? 0 : 18),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: 6),
                      AnimatedDefaultTextStyle(
                        duration: const Duration(milliseconds: 200),
                        style: AppText.display(
                          size: 14,
                          weight: FontWeight.w600,
                          letterSpacing: -0.2,
                          color: i == widget.selected ? AppColors.ink : AppColors.ink4,
                        ),
                        child: Text(widget.tabs[i], maxLines: 1),
                      ),
                      const SizedBox(height: 6),
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 250),
                        curve: Curves.easeOut,
                        width: i == widget.selected ? 28 : 0,
                        height: 3,
                        decoration: BoxDecoration(color: AppColors.evaGreen, borderRadius: BorderRadius.circular(3)),
                      ),
                      const SizedBox(height: 3),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// `.card`: white, r20, hairline border and the faintest shadow.
BoxDecoration _cardDeco({Color color = Colors.white}) => BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: const Color(0xFFE9EFE6)),
      boxShadow: const [BoxShadow(color: Color(0x0A15231A), blurRadius: 2, offset: Offset(0, 1))],
    );

/// `card()`: a `.card` with 16px padding and its children 10px apart.
class _PCard extends StatelessWidget {
  final List<Widget> children;
  final EdgeInsetsGeometry padding;
  final double gap;
  final Color color;
  const _PCard({required this.children, this.padding = const EdgeInsets.all(16), this.gap = 10, this.color = Colors.white});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: padding,
      clipBehavior: padding == EdgeInsets.zero ? Clip.antiAlias : Clip.none,
      decoration: _cardDeco(color: color),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: gap, children: children),
    );
  }
}

/// Card heading in the display font (`<b style="font-family:var(--display)">`).
Widget _h(String t, {double size = 16}) => Text(t, style: AppText.display(size: size, weight: FontWeight.w700, letterSpacing: -0.4));

/// A plain bold heading (`<b>`).
Widget _b(String t, {double size = 16}) => Text(t, style: AppText.sans(size: size, weight: FontWeight.w800, color: AppColors.ink));

/// `.t3`: small muted text.
Widget _t3(String t, {double size = 11}) => Text(t, style: AppText.sans(size: size, weight: FontWeight.w500, color: AppColors.ink3));

/// `.mono`: code-like text (ticket IDs, template names).
TextStyle _mono(double size) => TextStyle(fontFamily: AppFonts.mono, fontSize: size, color: AppColors.ink);

/// `.field`: a 12px bold label 6px above its input. A required field shows a
/// red `*` — in front (the in-card forms) or after it ([starAfter], the sheet
/// forms); [trailing] sits on the right of the label.
Widget _field(String label, Widget input, {bool required = false, bool starAfter = false, Widget? trailing}) {
  final star = TextSpan(text: starAfter ? ' *' : '* ', style: const TextStyle(color: AppColors.danger));
  return Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 6,
    children: [
      Row(children: [
        Expanded(
          child: Text.rich(
            TextSpan(children: [
              if (required && !starAfter) star,
              TextSpan(text: label),
              if (required && starAfter) star,
            ]),
            style: AppText.sans(size: 12, weight: FontWeight.w800, color: AppColors.ink2),
          ),
        ),
        ?trailing,
      ]),
      input,
    ],
  );
}

/// `.input` text style.
TextStyle get _inputText => AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink);

OutlineInputBorder _inputBorder(Color c) =>
    OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: c, width: 1.5));

/// `.input`: r14, 1.5px hairline, white; green border when focused.
InputDecoration _inputDeco(String hint, {Widget? prefixIcon}) => InputDecoration(
      hintText: hint,
      hintStyle: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink3),
      prefixIcon: prefixIcon,
      filled: true,
      fillColor: Colors.white,
      isDense: true,
      counterText: '',
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: _inputBorder(AppColors.line),
      enabledBorder: _inputBorder(AppColors.line),
      disabledBorder: _inputBorder(AppColors.line),
      focusedBorder: _inputBorder(AppColors.evaGreen),
    );

/// A read-only `.input` (page-coloured unless [background] is given).
Widget _staticInput(String text, {Widget? trailing, Color background = AppColors.surface2}) => Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.line, width: 1.5),
      ),
      child: Row(children: [
        Expanded(child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: _inputText)),
        ?trailing,
      ]),
    );

/// `.autherr` used as a notice: tinted box with 12.5px semibold text
/// (blue by default).
Widget _noticeBox({required List<Widget> children, (Color, Color) pal = (const Color(0xFFE8F1FD), const Color(0xFF1D4FB8))}) {
  return Container(
    width: double.infinity,
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    decoration: BoxDecoration(color: pal.$1, borderRadius: BorderRadius.circular(12)),
    child: DefaultTextStyle.merge(
      style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: pal.$2, height: 1.4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 4, children: children),
    ),
  );
}

/// `.cstat`: a page-coloured stat box — value over label, or label over value.
Widget _cstat(String value, String label, {bool labelFirst = false}) {
  final v = Text(value,
      maxLines: labelFirst ? 2 : 1,
      overflow: TextOverflow.ellipsis,
      style: AppText.sans(size: labelFirst ? 12 : 19, weight: FontWeight.w800, color: AppColors.ink));
  return Container(
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(color: AppColors.surface2, borderRadius: BorderRadius.circular(14)),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 2,
      children: labelFirst ? [_t3(label), v] : [v, _t3(label)],
    ),
  );
}

/// Star rating in the prototype's gold, the rest in grey.
Widget _stars(int n, {double size = 16}) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < 5; i++)
          Icon(Icons.star_rounded, size: size, color: i < n ? const Color(0xFFF5B829) : const Color(0xFFD2DACF)),
      ],
    );

/// `.tbl`: muted 11px header cells over a line, 12px rows over hairlines.
Widget _tbl(List<String> head, List<List<Widget>> rows, {Map<int, TableColumnWidth>? widths}) {
  return Table(
    columnWidths: widths,
    defaultVerticalAlignment: TableCellVerticalAlignment.top,
    children: [
      TableRow(
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
        children: [
          for (final h in head)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
              child: Text(h, style: AppText.sans(size: 11, weight: FontWeight.w800, color: AppColors.ink3)),
            ),
        ],
      ),
      for (final r in rows)
        TableRow(
          decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line2))),
          children: [
            for (final c in r) Padding(padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10), child: c),
          ],
        ),
    ],
  );
}

Widget _td(String t) => Text(t, style: AppText.sans(size: 12, weight: FontWeight.w500, color: AppColors.ink));

/// `.ibtn`: a 36px round, transparent icon button.
class _IBtn extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onTap;
  final Color color;
  final String? tooltip;
  const _IBtn(this.icon, {this.onTap, this.color = AppColors.ink3, this.tooltip});

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: onTap,
      tooltip: tooltip,
      icon: Icon(icon, size: 18, color: color),
      constraints: const BoxConstraints.tightFor(width: 36, height: 36),
      padding: EdgeInsets.zero,
      splashRadius: 18,
    );
  }
}

/// `.av`: a circle with the initials in the heading font.
class _Avatar extends StatelessWidget {
  final String name;
  final double size;
  final (Color, Color) pal;
  const _Avatar({required this.name, this.size = 46, this.pal = (AppColors.surface3, AppColors.ink)});

  @override
  Widget build(BuildContext context) {
    final w = name.trim().split(RegExp(r'\s+')).where((x) => RegExp(r'[A-Za-z]').hasMatch(x)).toList();
    final ini = w.isEmpty ? '' : (w[0][0] + (w.length > 1 ? w[1][0] : '')).toUpperCase();
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: pal.$1, shape: BoxShape.circle),
      child: ini.isEmpty
          ? Icon(Icons.person_outline_rounded, size: size * 0.46, color: pal.$2)
          : Text(ini, style: AppText.display(size: size >= 50 ? 15.5 : (size * 0.36 - 1).roundToDouble(), weight: FontWeight.w700, color: pal.$2)),
    );
  }
}

/// A `.btn` whose label may wrap to two lines (the prototype's half-width
/// buttons do). Primary gradient by default, or flat [colors] (bg, fg).
class _WrapButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  final (Color, Color)? colors;
  const _WrapButton(this.label, {this.icon, this.onTap, this.colors});

  static const _onGreen = [Shadow(color: Color(0x40235A0C), blurRadius: 1, offset: Offset(0, 1))];

  @override
  Widget build(BuildContext context) {
    final primary = colors == null;
    final fg = colors?.$2 ?? Colors.white;
    return Container(
      constraints: const BoxConstraints(minHeight: 48),
      decoration: BoxDecoration(
        color: colors?.$1,
        gradient: primary ? AppColors.buttonGradient : null,
        borderRadius: BorderRadius.circular(999),
        boxShadow: primary ? const [BoxShadow(color: Color(0x4D56C221), blurRadius: 18, offset: Offset(0, 8))] : null,
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (icon != null) ...[Icon(icon, size: 18, color: fg, shadows: primary ? _onGreen : null), const SizedBox(width: 8)],
                Flexible(
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    style: AppText.sans(size: 14, weight: FontWeight.w800, color: fg, height: 1.2).copyWith(shadows: primary ? _onGreen : null),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// `.dropzone`: dashed page-coloured box (min 84px tall).
class _DropZone extends StatelessWidget {
  final Widget child;
  final VoidCallback? onTap;
  const _DropZone({required this.child, this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: CustomPaint(
        painter: const _DashPainter(),
        child: Container(
          constraints: const BoxConstraints(minHeight: 84),
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          alignment: Alignment.center,
          decoration: BoxDecoration(color: AppColors.surface2, borderRadius: BorderRadius.circular(16)),
          child: child,
        ),
      ),
    );
  }
}

class _DashPainter extends CustomPainter {
  const _DashPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFFC9D2C6)
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;
    final path = Path()..addRRect(RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(16)));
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

/// `.bsheet` decoration: white with 28px top corners and a soft shadow.
const BoxDecoration _sheetDeco = BoxDecoration(
  color: Colors.white,
  borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
  boxShadow: [BoxShadow(color: Color(0x3309180E), blurRadius: 40, offset: Offset(0, -12))],
);

/// `sheet()`: grab handle, display-font title with the close square, and a
/// scrolling body (padding 12/20/28, 14px gaps). Max 88% of the screen.
class _ProtoSheet extends StatelessWidget {
  final String title;
  final List<Widget> children;
  final bool tall;
  const _ProtoSheet({required this.title, required this.children, this.tall = false});

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final maxH = mq.size.height * 0.88;
    return Padding(
      padding: EdgeInsets.only(bottom: mq.viewInsets.bottom),
      child: Container(
        constraints: BoxConstraints(maxHeight: maxH, minHeight: tall ? maxH : 0),
        decoration: _sheetDeco,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const ProtoSheetHandle(),
            ProtoSheetHeader(title),
            Flexible(
              fit: tall ? FlexFit.tight : FlexFit.loose,
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(20, 12, 20, 28 + mq.padding.bottom),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 14, children: children),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// `chooseSheet()` row (`.li`): paper icon tile, label (+ muted sub), check when selected.
class _ChooseRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String? sub;
  final bool selected;
  final VoidCallback onTap;
  const _ChooseRow({required this.icon, required this.label, this.sub, this.selected = false, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              ProtoTile(icon, size: 38, pal: (AppColors.surface3, AppColors.ink)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.sans(size: 14, weight: FontWeight.w800, color: AppColors.ink)),
                    if (sub != null && sub!.isNotEmpty) Text(sub!, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.sans(size: 11, weight: FontWeight.w500, color: AppColors.ink3)),
                  ],
                ),
              ),
              if (selected) const Icon(Icons.check_rounded, size: 18, color: AppColors.ink),
            ],
          ),
        ),
      ),
    );
  }
}

/// Ticket status colours (`TSTP`).
(Color, Color) _tStatusPal(String s) => switch (s.toLowerCase().trim()) {
      'pending' => (const Color(0xFFFBF1D8), const Color(0xFF8A5A00)),
      'assigned' => (const Color(0xFFF1ECFB), const Color(0xFF5B3FA8)),
      'in progress' || 'inprogress' => (const Color(0xFFF5EBE0), const Color(0xFF7A4A1D)),
      'awaiting customer response' => (const Color(0xFFE5EEFD), const Color(0xFF1D4FB8)),
      'complete' || 'completed' || 'resolved' => (const Color(0xFFF1FBE7), const Color(0xFF44A019)),
      'reopened' => (const Color(0xFFF3E8FF), const Color(0xFF7E22CE)),
      _ => ProtoPal.grey,
    };

/// Ticket priority colours (`TPRI`).
(Color, Color) _tPriorityPal(String p) => switch (p.toLowerCase().trim()) {
      'critical' => ProtoPal.red,
      'high' => ProtoPal.orange,
      'medium' => ProtoPal.blue,
      'low' => ProtoPal.green,
      _ => ProtoPal.grey,
    };

// ---------------------------------------------------------------------------
// Appointment detail
// ---------------------------------------------------------------------------

class _AppointmentTab {
  final String label;
  _AppointmentTab(this.label);
}

class AppointmentDetailScreen extends StatefulWidget {
  final String id;
  final String code;
  final String patient;
  final String mobile;
  const AppointmentDetailScreen({
    super.key,
    this.id = '',
    this.code = 'A0000018',
    this.patient = 'muks',
    this.mobile = '7338855669',
  });

  @override
  State<AppointmentDetailScreen> createState() => _AppointmentDetailScreenState();
}

class _AppointmentDetailScreenState extends State<AppointmentDetailScreen> {
  String _selectedTabLabel = 'Appointment Details'; // Details first
  // Reschedule starts with no date or time, as on the web: true once the
  // user picks a new date there.
  bool _rsPicked = false;
  // Set once Save Reschedule is tapped: empty fields then show the web's
  // red message under them.
  bool _rsTried = false;

  void _openTab(String label) => setState(() {
        if (label == 'Reschedule' && _selectedTabLabel != 'Reschedule') {
          _rsPicked = false;
          _rsTried = false;
          _rescheduleReasonController.clear();
        }
        _selectedTabLabel = label;
      });
  String _status = 'Pending';
  List<Map<String, dynamic>> _notes = [];
  bool _savingNote = false;
  String _selectedNoteType = 'text';

  // Audio specific states
  String _audioOption = 'record'; // 'record' or 'upload'
  bool _recording = false;
  int _recordingDuration = 0;
  Timer? _recordingTimer;
  String? _recordedPath;
  final AudioRecorder _audioRecorder = AudioRecorder();

  // File upload specific states
  bool _uploadingFile = false;
  String? _uploadedFileUrl;
  String? _fileName;
  int? _fileSize;

  final List<(String, IconData)> _noteTypes = const [
    ('text', Icons.chat_bubble_outline_rounded),
    ('audio', Icons.mic_none_rounded),
    ('image', Icons.image_outlined),
    ('video', Icons.videocam_outlined),
    ('document', Icons.description_outlined),
  ];
  Map<String, dynamic>? _rawDetails;
  bool _loading = false;
  List<Map<String, dynamic>> _feedbackResponses = [];
  bool _loadingFeedback = false;

  // Form Fields & Controllers for Edit State
  final _nameController = TextEditingController();
  final _ageController = TextEditingController();
  final _emailController = TextEditingController();
  final _mobileController = TextEditingController();
  final _descController = TextEditingController();
  final _bioController = TextEditingController();
  final _rescheduleReasonController = TextEditingController();
  final _completionNotesController = TextEditingController();
  final _noteInputController = TextEditingController();

  DateTime? _dob;
  String? _selectedDept;
  Map<String, dynamic>? _selectedAgentObj;
  int _day = 0;
  int _slot = -1;
  int _mode = 0; // 0: Virtual, 1: Manual
  int _payType = 0; // 0: Prepaid, 1: Postpaid

  // Configuration and Pickers Lists
  List<Map<String, dynamic>> _allAgents = [];
  List<String> _departments = [];
  List<CountryDto> _countries = [];
  CountryDto? _selectedCountry;

  List<Map<String, dynamic>> _auditLogs = [];
  bool _loadingAuditLogs = false;
  Map<String, int> _bookedSlotCounts = {};
  bool _loadingOccupiedSlots = false;
  final Set<int> _expandedLogIndices = {};
  bool _isEditing = false;
  Map<String, dynamic>? _profileStats;
  bool _loadingProfileStats = false;

  late List<(String, String, DateTime)> _days;

  @override
  void initState() {
    super.initState();
    _days = List.generate(7, (i) {
      final d = DateTime.now().add(Duration(days: i));
      final weekday = switch (d.weekday) {
        DateTime.monday => 'MON',
        DateTime.tuesday => 'TUE',
        DateTime.wednesday => 'WED',
        DateTime.thursday => 'THU',
        DateTime.friday => 'FRI',
        DateTime.saturday => 'SAT',
        _ => 'SUN',
      };
      return (weekday, d.day.toString(), d);
    });
    _initData();
  }

  @override
  void dispose() {
    _nameController.dispose();
    _ageController.dispose();
    _emailController.dispose();
    _mobileController.dispose();
    _descController.dispose();
    _bioController.dispose();
    _rescheduleReasonController.dispose();
    _completionNotesController.dispose();
    _noteInputController.dispose();
    _recordingTimer?.cancel();
    _audioRecorder.dispose();
    super.dispose();
  }

  Future<void> _initData() async {
    await _loadConfigs();
    await _loadDetails();
  }

  Future<void> _loadConfigs() async {
    try {
      final scope = AppScope.of(context);
      final agentsList = await scope.agents.fetchAgents();
      final config = await scope.appointments.fetchBookingConfiguration();
      final countriesList = await scope.compose.fetchCountries().catchError((_) => <CountryDto>[]);

      final activeAgents = agentsList.where((a) => (a['status'] ?? a['active'] ?? true) != false).toList();
      final depts = (config['departments'] as List?)?.map((e) => e.toString()).toList() ?? [];

      CountryDto? defaultCountry;
      if (countriesList.isNotEmpty) {
        defaultCountry = countriesList.firstWhere(
          (c) => c.dialCode == '91',
          orElse: () => countriesList.first,
        );
      }

      if (mounted) {
        setState(() {
          _allAgents = activeAgents;
          _departments = depts;
          _countries = countriesList;
          _selectedCountry = defaultCountry;
        });
      }
    } catch (_) {}
  }

  Future<void> _loadDetails() async {
    if (widget.id.isEmpty) return;
    setState(() => _loading = true);
    try {
      final data = await AppScope.of(context).appointments.fetchAppointment(widget.id);
      if (mounted) {
        setState(() {
          _rawDetails = data;
          _nameController.text = (data['name'] ?? '').toString();
          _ageController.text = (data['age'] ?? '').toString();
          _emailController.text = (data['email'] ?? '').toString();

          final rawMobile = (data['mobile'] ?? '').toString();
          _parseMobile(rawMobile);

          _descController.text = (data['description'] ?? '').toString();
          _bioController.text = (data['bio'] ?? '').toString();
          _selectedDept = data['department']?.toString();
          final rawMgr = data['manager'] ?? data['agentName'] ?? data['userName'] ?? data['assignedTo'] ?? data['agent'];
          final managerStr = rawMgr is Map ? (rawMgr['username'] ?? rawMgr['name'] ?? '') : rawMgr?.toString();

          if (managerStr != null && managerStr.toString().trim().isNotEmpty) {
            final cleanMgr = managerStr.toString().trim();
            if (_allAgents.isNotEmpty) {
              _selectedAgentObj = _allAgents.firstWhere(
                (a) => (a['username'] ?? a['name']) == cleanMgr,
                orElse: () => <String, dynamic>{'name': cleanMgr, 'username': cleanMgr, 'id': data['managerId']},
              );
            } else {
              _selectedAgentObj = <String, dynamic>{'name': cleanMgr, 'username': cleanMgr, 'id': data['managerId']};
            }
          }

          final dobStr = data['dob']?.toString();
          if (dobStr != null && dobStr.isNotEmpty) {
            _dob = DateTime.tryParse(dobStr);
          }

          final dateStr = data['appointmentDate']?.toString();
          if (dateStr != null && dateStr.isNotEmpty) {
            final parsedDate = DateTime.tryParse(dateStr);
            if (parsedDate != null) {
              final idx = _days.indexWhere((d) =>
                  d.$3.year == parsedDate.year &&
                  d.$3.month == parsedDate.month &&
                  d.$3.day == parsedDate.day);
              if (idx != -1) {
                _day = idx;
              }
            }
          }

          final timingVal = data['timing']?.toString();
          if (timingVal != null && timingVal.isNotEmpty) {
            final slots = _activeSlots;
            final idx = slots.indexOf(timingVal);
            if (idx != -1) {
              _slot = idx;
            }
          }

          _mode = (data['mode']?.toString().toLowerCase() == 'virtual') ? 0 : 1;
          _payType = (data['payment']?.toString().toLowerCase() == 'prepaid') ? 0 : 1;

          final rawStatus = data['status']?.toString() ?? 'Pending';
          if (rawStatus.isNotEmpty) {
            _status = rawStatus[0].toUpperCase() + rawStatus.substring(1);
          }

          final notesList = data['notes'] as List?;
          if (notesList != null) {
            // Newest first, like the web's Notes History.
            _notes = notesNewestFirst(notesList.whereType<Map>().map((m) => m.cast<String, dynamic>()));
          } else {
            _notes = [];
          }

          _loading = false;
        });

        _loadOccupiedSlots();
        _loadAuditLogs();
        _loadStatsByMobile();
        _loadFeedbackResponses();
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _parseMobile(String rawMobile) {
    if (rawMobile.isEmpty) return;
    for (final c in _countries) {
      final dial = _cleanDial(c.dialCode);
      if (rawMobile.startsWith('+$dial')) {
        _selectedCountry = c;
        _mobileController.text = rawMobile.substring(dial.length + 1);
        return;
      } else if (rawMobile.startsWith(dial)) {
        _selectedCountry = c;
        _mobileController.text = rawMobile.substring(dial.length);
        return;
      }
    }
    if (rawMobile.startsWith('+91')) {
      _mobileController.text = rawMobile.substring(3);
    } else if (rawMobile.startsWith('91')) {
      _mobileController.text = rawMobile.substring(2);
    } else {
      _mobileController.text = rawMobile;
    }
  }

  Future<void> _loadOccupiedSlots() async {
    if (_selectedAgentObj == null) return;
    setState(() => _loadingOccupiedSlots = true);
    try {
      final agentId = _selectedAgentObj!['_id'] ?? _selectedAgentObj!['id'] ?? '';
      final date = _days[_day].$3;
      final dateStr = "${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}";
      final appointments = await AppScope.of(context).appointments.fetchAppointmentsByAgentAndDate(
        agentId: agentId.toString(),
        date: dateStr,
      );
      final counts = <String, int>{};
      for (final apt in appointments) {
        final timing = apt['timing']?.toString();
        if (timing != null) {
          counts[timing] = (counts[timing] ?? 0) + 1;
        }
      }
      if (mounted) {
        setState(() {
          _bookedSlotCounts = counts;
          _loadingOccupiedSlots = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loadingOccupiedSlots = false);
    }
  }

  Future<void> _loadAuditLogs() async {
    if (widget.id.isEmpty) return;
    setState(() => _loadingAuditLogs = true);
    try {
      final logs = await AppScope.of(context).appointments.fetchAuditLogs(widget.id);
      if (mounted) {
        setState(() {
          _auditLogs = logs;
          _loadingAuditLogs = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loadingAuditLogs = false);
    }
  }

  String _fmtDateDisplay(dynamic raw) {
    if (raw == null) return 'N/A';
    final s = raw.toString().trim();
    if (s.isEmpty || s == 'N/A' || s == '—' || s == '-') return 'N/A';

    DateTime? dt = DateTime.tryParse(s);
    if (dt != null && dt.year >= 2000 && dt.year <= 2100) {
      final local = dt.toLocal();
      return "${local.day.toString().padLeft(2, '0')}/${local.month.toString().padLeft(2, '0')}/${local.year}";
    }

    final ymdMatch = RegExp(r'^(\d{4})[-/](\d{1,2})[-/](\d{1,2})').firstMatch(s);
    if (ymdMatch != null) {
      final y = ymdMatch.group(1)!;
      final m = ymdMatch.group(2)!.padLeft(2, '0');
      final d = ymdMatch.group(3)!.padLeft(2, '0');
      return "$d/$m/$y";
    }

    final dmyMatch = RegExp(r'^(\d{1,2})[-/](\d{1,2})[-/](\d{4})').firstMatch(s);
    if (dmyMatch != null) {
      final d = dmyMatch.group(1)!.padLeft(2, '0');
      final m = dmyMatch.group(2)!.padLeft(2, '0');
      final y = dmyMatch.group(3)!;
      return "$d/$m/$y";
    }

    return s;
  }

  /// Visit Statistics, as on the web: the counts and the last visit from
  /// the server's stats for this mobile number, the rest from the
  /// appointment itself.
  Future<void> _loadStatsByMobile() async {
    final mob = _rawDetails?['mobile']?.toString() ?? widget.mobile;
    setState(() => _loadingProfileStats = true);
    var stats = <String, dynamic>{};
    if (mob.isNotEmpty) {
      try {
        stats = await AppScope.of(context).appointments.fetchStatsByMobile(mob);
      } catch (_) {}
    }
    if (!mounted) return;
    final v = appointmentVisitStats(_rawDetails ?? const {}, stats);
    setState(() {
      _profileStats = {
        'totalVisits': v.totalVisits,
        'completed': v.completed,
        'rescheduled': v.rescheduled,
        'totalNotes': v.totalNotes,
        'firstVisitDate': v.firstVisit,
        'lastVisitDate': v.lastVisit,
        'departments': v.departments,
        'managers': v.managers,
      };
      _loadingProfileStats = false;
    });
  }

  Future<void> _loadFeedbackResponses() async {
    setState(() => _loadingFeedback = true);
    try {
      final res = await AppScope.of(context).appointments.fetchFeedbackResponses();
      if (mounted) {
        setState(() {
          _feedbackResponses = res;
          _loadingFeedback = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _loadingFeedback = false);
      }
    }
  }

  List<Map<String, dynamic>> get _filteredFeedbacks {
    if (_feedbackResponses.isEmpty) return [];
    final mobile = _rawDetails?['mobile']?.toString() ?? widget.mobile;
    if (mobile.isEmpty) return [];

    final cleanMobile = mobile.replaceAll(RegExp(r'\D'), '');
    final normalizedMobile = cleanMobile.replaceFirst(RegExp(r'^91'), '');

    return _feedbackResponses.where((item) {
      final resp = item['response'] as Map?;
      if (resp == null) return false;
      final userNumVal = resp['userNumber']?.toString() ?? '';
      if (userNumVal.isEmpty) return false;

      final cleanUserNum = userNumVal.replaceAll(RegExp(r'\D'), '');
      final normalizedUserNumber = cleanUserNum.replaceFirst(RegExp(r'^91'), '');

      return cleanUserNum == cleanMobile ||
          cleanUserNum == normalizedMobile ||
          normalizedUserNumber == normalizedMobile ||
          '91$normalizedUserNumber' == cleanMobile ||
          '91$normalizedMobile' == cleanUserNum;
    }).toList();
  }

  List<String> get _activeSlots {
    if (_selectedAgentObj != null) {
      final config = _selectedAgentObj!['config'];
      if (config is Map) {
        final appointment = config['appointment'];
        if (appointment is Map) {
          final slotsVal = appointment['calculatedSlots'];
          if (slotsVal is List) {
            final result = <String>[];
            for (final item in slotsVal) {
              if (item is Map && item['slot'] != null) {
                result.add(item['slot'].toString());
              } else if (item != null) {
                result.add(item.toString());
              }
            }
            if (result.isNotEmpty) return result;
          }
        }
      }
    }
    return const [
      '9:00 AM - 9:15 AM', '9:15 AM - 9:30 AM', '9:30 AM - 9:45 AM', '9:45 AM - 10:00 AM',
      '10:00 AM - 10:15 AM', '10:15 AM - 10:30 AM', '10:30 AM - 10:45 AM', '10:45 AM - 11:00 AM',
      '11:00 AM - 11:15 AM', '11:15 AM - 11:30 AM', '11:30 AM - 11:45 AM', '11:45 AM - 12:00 PM',
      '12:00 PM - 12:15 PM', '12:15 PM - 12:30 PM', '12:30 PM - 12:45 PM', '12:45 PM - 1:00 PM',
      '1:00 PM - 1:15 PM', '1:15 PM - 1:30 PM', '1:30 PM - 1:45 PM', '1:45 PM - 2:00 PM',
      '2:00 PM - 2:15 PM', '2:15 PM - 2:30 PM', '2:30 PM - 2:45 PM', '2:45 PM - 3:00 PM',
      '3:00 PM - 3:15 PM', '3:15 PM - 3:30 PM', '3:30 PM - 3:45 PM', '3:45 PM - 4:00 PM',
      '4:00 PM - 4:15 PM', '4:15 PM - 4:30 PM', '4:30 PM - 4:45 PM', '4:45 PM - 5:00 PM',
      '5:00 PM - 5:15 PM', '5:15 PM - 5:30 PM', '5:30 PM - 5:45 PM', '5:45 PM - 6:00 PM',
      '6:00 PM - 6:15 PM', '6:15 PM - 6:30 PM', '6:30 PM - 6:45 PM', '6:45 PM - 7:00 PM'
    ];
  }

  String get _assignedAgentName {
    if (_selectedAgentObj != null) {
      final name = (_selectedAgentObj!['username'] ?? _selectedAgentObj!['name'] ?? '').toString();
      if (name.isNotEmpty) return name;
    }
    if (_rawDetails != null) {
      final m = _rawDetails!['manager'] ??
                _rawDetails!['agentName'] ??
                _rawDetails!['userName'] ??
                _rawDetails!['assignedTo'] ??
                _rawDetails!['agent'];
      if (m is Map) {
        final name = (m['username'] ?? m['name'] ?? m['agentName'] ?? '').toString();
        if (name.isNotEmpty) return name;
      } else if (m != null && m.toString().trim().isNotEmpty) {
        return m.toString().trim();
      }
    }
    return '—';
  }

  int get _maxOccupancy {
    if (_selectedAgentObj != null) {
      final config = _selectedAgentObj!['config'];
      if (config is Map) {
        final appointment = config['appointment'];
        if (appointment is Map) {
          final occVal = appointment['occupancyPerSlot'];
          if (occVal is num) {
            return occVal.toInt();
          }
        }
      }
    }
    return 1;
  }

  bool _isSlotPast(String slotStr, DateTime selectedDate) {
    final now = DateTime.now();
    final isToday = selectedDate.year == now.year &&
                    selectedDate.month == now.month &&
                    selectedDate.day == now.day;
    if (!isToday) return false;

    if (selectedDate.isBefore(DateTime(now.year, now.month, now.day))) {
      return true;
    }
    try {
      final startPart = slotStr.split('-').first.trim();
      final isPm = startPart.toLowerCase().contains('pm');
      final isAm = startPart.toLowerCase().contains('am');
      final cleanTime = startPart.replaceAll(RegExp(r'[a-zA-Z]'), '').trim();
      final timeParts = cleanTime.split(':');
      int hr = int.parse(timeParts[0]);
      int min = int.parse(timeParts[1]);

      if (isPm && hr != 12) hr += 12;
      if (isAm && hr == 12) hr = 0;

      final slotTime = DateTime(now.year, now.month, now.day, hr, min);
      return now.isAfter(slotTime);
    } catch (_) {
      return false;
    }
  }

  void _snack(String m) => appToast(context, m);



  Widget _fieldError(String text) => Padding(
        padding: const EdgeInsets.only(top: 6, left: 4),
        child: Text(text, style: AppText.sans(size: 12, weight: FontWeight.w500, color: AppColors.danger)),
      );

  Future<void> _submitReschedule() async {
    // All three are required, with the web's messages.
    setState(() => _rsTried = true);
    if (!_rsPicked) {
      _snack('Please select appointment date!');
      return;
    }
    if (_slot < 0) {
      _snack('Please select timing!');
      return;
    }
    if (_rescheduleReasonController.text.trim().isEmpty) {
      _snack('Please input reschedule description!');
      return;
    }
    final date = _days[_day].$3;
    final dateStr = "${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}";
    final timingVal = _activeSlots[_slot];

    try {
      await AppScope.of(context).appointments.rescheduleAppointment(widget.id, {
        'appointmentDate': dateStr,
        'timing': timingVal,
        'reason': _rescheduleReasonController.text.trim(),
      });
      _snack('Appointment rescheduled');
      _loadDetails();
      setState(() => _selectedTabLabel = 'Appointment Details'); // go back to Details
    } catch (e) {
      _snack('Failed to reschedule: $e');
    }
  }

  Future<void> _submitComplete() async {
    final desc = _completionNotesController.text.trim();
    if (desc.isEmpty) {
      _snack('Completion notes are required');
      return;
    }
    try {
      await AppScope.of(context).appointments.completeAppointment(widget.id, {
        'description': desc,
      });
      _snack('Appointment completed');
      _loadDetails();
      setState(() => _selectedTabLabel = 'Appointment Details'); // go back to Details
    } catch (e) {
      _snack('Failed to complete appointment: $e');
    }
  }

  Future<void> _saveDetails() async {
    if (_nameController.text.trim().isEmpty) {
      _snack('Enter the customer name');
      return;
    }
    final dial = _cleanDial(_selectedCountry?.dialCode);
    final rawMobile = _mobileController.text.trim();
    if (rawMobile.isEmpty) {
      _snack('Enter mobile number');
      return;
    }

    final date = _days[_day].$3;
    final dateStr = "${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}";
    final timingVal = _slot >= 0 ? _activeSlots[_slot] : '';

    final body = <String, dynamic>{
      'name': _nameController.text.trim(),
      'mobile': '+$dial${rawMobile.replaceAll(RegExp(r'\D'), '')}',
      'email': _emailController.text.trim(),
      'age': _ageController.text.trim(),
      if (_dob != null) 'dob': "${_dob!.year}-${_dob!.month.toString().padLeft(2, '0')}-${_dob!.day.toString().padLeft(2, '0')}",
      'department': _selectedDept,
      'manager': _selectedAgentObj?['username'] ?? _selectedAgentObj?['name'] ?? '',
      'managerId': _selectedAgentObj?['_id'] ?? _selectedAgentObj?['id'] ?? '',
      'appointmentDate': dateStr,
      'timing': timingVal,
      'mode': _mode == 0 ? 'Virtual' : 'Manual',
      'payment': _payType == 0 ? 'prepaid' : 'postpaid',
      'description': _descController.text.trim(),
      'bio': _bioController.text.trim(),
    };

    try {
      await AppScope.of(context).appointments.updateAppointment(widget.id, body);
      _snack('Appointment details updated');
      setState(() {
        _isEditing = false;
      });
      _loadDetails();
    } catch (e) {
      _snack('Failed to update details: $e');
    }
  }

  void _changeType(String type) {
    if (_recording) {
      _cancelRecording();
    }
    setState(() {
      _selectedNoteType = type;
      _uploadedFileUrl = null;
      _fileName = null;
      _fileSize = null;
      _recordedPath = null;
      _recordingDuration = 0;
      _noteInputController.clear();
    });
  }

  Future<void> _pickFile(String type) async {
    // The web's Add Note rules (formats and size limits), shared with Lead Notes.
    final allowedExtensions = kNoteUploadRules[type]?.extensions ?? const <String>[];

    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: allowedExtensions,
      );

      if (result == null || result.files.isEmpty) return;

      final file = result.files.first;
      final path = file.path;
      if (path == null) return;

      final error = noteUploadError(type, file.name, file.size);
      if (error != null) {
        _snack(error);
        return;
      }

      setState(() {
        _uploadingFile = true;
        _fileName = file.name;
        _fileSize = file.size;
        _uploadedFileUrl = null;
      });

      final bytes = await File(path).readAsBytes();
      final url = await AppScope.of(context).compose.uploadMedia(bytes, file.name);

      if (url != null) {
        setState(() {
          _uploadedFileUrl = url;
          _uploadingFile = false;
        });
        _snack('File uploaded successfully!');
      } else {
        setState(() {
          _uploadingFile = false;
          _fileName = null;
          _fileSize = null;
        });
        _snack('File upload failed.');
      }
    } catch (e) {
      setState(() {
        _uploadingFile = false;
        _fileName = null;
        _fileSize = null;
      });
      _snack('Error picking/uploading file: $e');
    }
  }

  Future<void> _startRecording() async {
    try {
      if (!await ensureMicPermission(context, _audioRecorder)) return;

      final tempDir = await getTemporaryDirectory();
      final path = '${tempDir.path}/audio_note_${DateTime.now().millisecondsSinceEpoch}.m4a';

      await _audioRecorder.start(
        const RecordConfig(encoder: AudioEncoder.aacLc),
        path: path,
      );

      setState(() {
        _recording = true;
        _recordingDuration = 0;
        _recordedPath = null;
      });

      _recordingTimer?.cancel();
      _recordingTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (mounted) {
          setState(() {
            _recordingDuration++;
          });
        }
      });
    } catch (e) {
      _snack('Failed to start recording: $e');
    }
  }

  Future<void> _stopRecording() async {
    try {
      _recordingTimer?.cancel();
      final path = await _audioRecorder.stop();
      setState(() {
        _recording = false;
        _recordedPath = path;
      });
    } catch (e) {
      _snack('Failed to stop recording: $e');
    }
  }

  Future<void> _cancelRecording() async {
    try {
      _recordingTimer?.cancel();
      await _audioRecorder.stop();
      setState(() {
        _recording = false;
        _recordingDuration = 0;
        _recordedPath = null;
      });
    } catch (e) {
      _snack('Failed to cancel recording: $e');
    }
  }

  String _formatDuration(int seconds) {
    final min = (seconds ~/ 60).toString().padLeft(2, '0');
    final sec = (seconds % 60).toString().padLeft(2, '0');
    return '$min:$sec';
  }

  Color _getTypeColor(String type) {
    switch (type.toLowerCase()) {
      case 'text':
        return const Color(0xFF1D4FB8);
      case 'audio':
        return const Color(0xFF44A019);
      case 'image':
        return const Color(0xFFA3470E);
      case 'video':
        return const Color(0xFF5B3FA8);
      default:
        return const Color(0xFF155F86);
    }
  }

  Future<void> _submitNote() async {
    setState(() => _savingNote = true);

    Map<String, dynamic> noteData = {
      'type': _selectedNoteType,
      'timestamp': DateTime.now().millisecondsSinceEpoch,
      'createdAt': DateTime.now().toIso8601String(),
    };

    try {
      if (_selectedNoteType == 'text') {
        final val = _noteInputController.text.trim();
        if (val.isEmpty) {
          _snack('Please enter note content');
          setState(() => _savingNote = false);
          return;
        }
        noteData['content'] = val;
      } else if (_selectedNoteType == 'audio') {
        if (_audioOption == 'record') {
          if (_recordedPath == null) {
            _snack('Please record audio first');
            setState(() => _savingNote = false);
            return;
          }
          final bytes = await File(_recordedPath!).readAsBytes();
          final url = await AppScope.of(context).compose.uploadMedia(bytes, 'recorded_audio_${DateTime.now().millisecondsSinceEpoch}.m4a');
          if (url == null) {
            throw Exception('Failed to upload recorded audio');
          }
          noteData['audioData'] = url;
          noteData['audioSource'] = 'record';
        } else {
          if (_uploadedFileUrl == null) {
            _snack('Please upload audio file first');
            setState(() => _savingNote = false);
            return;
          }
          noteData['audioData'] = _uploadedFileUrl;
          noteData['audioSource'] = 'upload';
          noteData['mediaData'] = [
            {
              'name': _fileName ?? 'audio_file',
              'type': 'audio/${_fileName?.split('.').last ?? 'wav'}',
              'size': _fileSize,
              'url': _uploadedFileUrl,
            }
          ];
        }
      } else {
        if (_uploadedFileUrl == null) {
          _snack('Please select and upload a file first');
          setState(() => _savingNote = false);
          return;
        }
        noteData['mediaData'] = [
          {
            'name': _fileName ?? 'file',
            'type': '${_selectedNoteType}/${_fileName?.split('.').last ?? 'bin'}',
            'size': _fileSize,
            'url': _uploadedFileUrl,
          }
        ];
      }

      final mongoId = _rawDetails?['_id']?.toString() ?? _rawDetails?['id']?.toString();
      await AppScope.of(context).appointments.addAppointmentNote(widget.id, noteData, mongoId: mongoId);
      _noteInputController.clear();
      final savedType = _selectedNoteType;
      // Shown at once with the signed-in user as the author (the server
      // saves it the same way); without it the note read "by System".
      final session = AppScope.of(context).session;
      setState(() {
        _notes.insert(0, {
          ...noteData,
          'createdBy': (session.email ?? '').isNotEmpty ? session.email : session.username,
          'createdAt': noteData['createdAt'] ?? DateTime.now().toIso8601String(),
        });
        _recordedPath = null;
        _uploadedFileUrl = null;
        _fileName = null;
        _fileSize = null;
        _selectedNoteType = 'text';
      });
      _snack('${savedType[0].toUpperCase() + savedType.substring(1)} note added successfully!');
      _loadDetails();
    } catch (e) {
      _snack('Failed to add note: $e');
    } finally {
      setState(() => _savingNote = false);
    }
  }

  Future<void> _confirm(String title, String msg, VoidCallback onYes) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title, style: AppText.poppins(size: 16, weight: FontWeight.w800, color: AppColors.ink)),
        content: Text(msg, style: AppText.poppins(size: 13.5, weight: FontWeight.w500, color: AppColors.ink2)),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: Text('Confirm', style: AppText.poppins(size: 13.5, weight: FontWeight.w800, color: AppColors.danger))),
        ],
      ),
    );
    if (ok == true) onYes();
  }

  String _cleanDial(String? dial) {
    if (dial == null) return '91';
    return dial.replaceAll(RegExp(r'\D'), '');
  }

  void _pickCountry() {
    if (_countries.isEmpty) return;
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => Container(
        decoration: const BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Select Country', style: AppText.poppins(size: 15.5, weight: FontWeight.w800, color: AppColors.ink)),
            const SizedBox(height: 12),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: _countries.length,
                itemBuilder: (context, index) {
                  final c = _countries[index];
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(c.name, style: AppText.poppins(size: 14, weight: FontWeight.w600, color: AppColors.ink)),
                    leading: Text('+${_cleanDial(c.dialCode)}', style: AppText.poppins(size: 14, weight: FontWeight.w700, color: AppColors.evaGreenDeep)),
                    trailing: _selectedCountry == c ? const Icon(Icons.check_rounded, color: AppColors.evaGreen) : null,
                    onTap: () {
                      setState(() {
                        _selectedCountry = c;
                      });
                      Navigator.of(context).pop();
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _pickDepartment() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => Container(
        decoration: const BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 28),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Select Department', style: AppText.poppins(size: 15.5, weight: FontWeight.w800, color: AppColors.ink)),
          const SizedBox(height: 8),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                children: [
                  for (final d in _departments)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(d, style: AppText.poppins(size: 14, weight: FontWeight.w600, color: AppColors.ink)),
                      trailing: _selectedDept == d ? const Icon(Icons.check_rounded, color: AppColors.evaGreen) : null,
                      onTap: () {
                        setState(() {
                          _selectedDept = d;
                          final deptAgents = _allAgents.where((a) => _agentDept(a) == d).toList();
                          _selectedAgentObj = deptAgents.isNotEmpty ? deptAgents.first : null;
                          _slot = -1; // Reset slot
                        });
                        Navigator.of(context).pop();
                        _loadOccupiedSlots();
                      },
                    ),
                ],
              ),
            ),
          ),
        ]),
      ),
    );
  }

  void _pickAgent() {
    if (_selectedDept == null) {
      appToast(context, 'Please select a department first', isError: true);
      return;
    }
    final deptAgents = _allAgents.where((a) => _agentDept(a) == _selectedDept).toList();
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => Container(
        decoration: const BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 28),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Select Agent', style: AppText.poppins(size: 15.5, weight: FontWeight.w800, color: AppColors.ink)),
          const SizedBox(height: 8),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                children: [
                  for (final a in deptAgents)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text((a['username'] ?? a['name'] ?? '').toString(), style: AppText.poppins(size: 14, weight: FontWeight.w600, color: AppColors.ink)),
                      trailing: _selectedAgentObj == a ? const Icon(Icons.check_rounded, color: AppColors.evaGreen) : null,
                      onTap: () {
                        setState(() {
                          _selectedAgentObj = a;
                          _slot = -1; // Reset slot
                        });
                        Navigator.of(context).pop();
                        _loadOccupiedSlots();
                      },
                    ),
                ],
              ),
            ),
          ),
        ]),
      ),
    );
  }

  Future<void> _pickDob() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _dob ?? DateTime.now().subtract(const Duration(days: 365 * 30)),
      firstDate: DateTime(1900),
      lastDate: DateTime.now(),
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: const ColorScheme.light(
              primary: AppColors.evaGreenDeep,
              onPrimary: Colors.white,
              onSurface: AppColors.ink,
            ),
          ),
          child: child!,
        );
      },
    );
    if (picked != null) {
      setState(() {
        _dob = picked;
        final now = DateTime.now();
        int age = now.year - picked.year;
        if (now.month < picked.month || (now.month == picked.month && now.day < picked.day)) {
          age--;
        }
        _ageController.text = age.toString();
      });
    }
  }

  String _agentDept(Map<String, dynamic> agent) {
    final c = agent['config'];
    if (c is Map) {
      final appointment = c['appointment'];
      if (appointment is Map) {
        return appointment['department']?.toString() ?? '';
      }
    }
    return '';
  }

  bool get _isDoneOrInactive {
    final s = _status.toLowerCase();
    return s == 'completed' || s == 'cancelled';
  }

  @override
  Widget build(BuildContext context) {
    final tabItems = [
      _AppointmentTab('Appointment Details'),
      if (!_isDoneOrInactive) _AppointmentTab('Complete'),
      if (!_isDoneOrInactive) _AppointmentTab('Reschedule'),
      _AppointmentTab('Activity Logs'),
      _AppointmentTab('Profile'),
      _AppointmentTab('Notes'),
      _AppointmentTab('Feedback'),
    ];

    return AnnotatedRegion(
      value: AppTheme.statusLight,
      child: Scaffold(
        backgroundColor: AppColors.surface2,
        body: Column(
          children: [
            _backHeader(context, 'Appointment ${widget.code}'),
            _hero(),
            _appointmentTabRow(tabItems, _selectedTabLabel, _openTab),
            Expanded(child: switch (_selectedTabLabel) {
              'Complete' => _completeTab(),
              'Reschedule' => _rescheduleTab(),
              'Activity Logs' => _activityTab(),
              'Profile' => _profileTab(),
              'Notes' => _notesTab(),
              'Feedback' => _feedbackTab(),
              _ => _detailsTab(),
            }),
          ],
        ),
      ),
    );
  }

  /// Status label + pill colours (`AST`): current shows as "Pending".
  (String, (Color, Color)) get _statusPill => switch (_status.toLowerCase()) {
        'completed' => ('Completed', ProtoPal.green),
        'cancelled' => ('Cancelled', ProtoPal.red),
        'rescheduled' => ('Rescheduled', ProtoPal.orange),
        'current' => ('Pending', ProtoPal.amber),
        _ => (_status, ProtoPal.amber),
      };

  Widget _appointmentTabRow(List<_AppointmentTab> tabs, String selected, ValueChanged<String> onChanged) {
    return _tabRow(
      [for (final t in tabs) t.label],
      tabs.indexWhere((t) => t.label == selected),
      (i) => onChanged(tabs[i].label),
    );
  }

  /// The patient strip under the header: blue initials circle, name, number · ID, status pill.
  Widget _hero() {
    final st = _statusPill;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
      child: Row(children: [
        _Avatar(name: widget.patient, size: 52, pal: ProtoPal.blue),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 3, children: [
            Text(widget.patient, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.display(size: 18, weight: FontWeight.w700, letterSpacing: -0.4)),
            _t3('${widget.mobile} · ${widget.code}'),
          ]),
        ),
        const SizedBox(width: 8),
        ProtoPill(st.$1, pal: _status.toLowerCase() == 'rescheduled' ? ProtoPal.blue : st.$2),
      ]),
    );
  }

  Widget _detailsTab() {
    if (_loading) {
      return const SkeletonDetail(avatar: false, rows: 10);
    }

    final isCompletedStatus = _status == 'Completed';
    Map<String, dynamic>? completionLog;
    if (isCompletedStatus) {
      for (final log in _auditLogs) {
        final act = log['action']?.toString().toLowerCase() ?? '';
        final desc = log['description']?.toString().toLowerCase() ?? '';
        if (act.contains('complete') || desc.contains('complete')) {
          completionLog = log;
          break;
        }
      }
    }

    final createdAtRaw = _rawDetails?['createdAt']?.toString() ?? '';
    String formattedCreated = '—';
    if (createdAtRaw.isNotEmpty) {
      DateTime? parsed = DateTime.tryParse(createdAtRaw);
      if (parsed != null) {
        if (!createdAtRaw.endsWith('Z') && !createdAtRaw.contains('+') && createdAtRaw.contains('T')) {
          parsed = DateTime.tryParse('${createdAtRaw}Z')?.toLocal() ?? parsed.toLocal();
        } else {
          parsed = parsed.toLocal();
        }
        formattedCreated = appointmentDateTime12h(parsed);
      } else {
        formattedCreated = createdAtRaw;
      }
    }

    // Format appointmentDate and dob to match web display (DD/MM/YYYY)
    final dateRaw = _rawDetails?['appointmentDate']?.toString() ?? '';
    final dateStr = (dateRaw.isNotEmpty && dateRaw != 'N/A') ? _fmtDateDisplay(dateRaw) : '—';
    final timing = _rawDetails?['timing']?.toString() ?? '';
    final mode = _rawDetails?['mode']?.toString() ?? 'Manual';
    final payType = _rawDetails?['payment']?.toString() ?? 'Postpaid';
    final email = _rawDetails?['email']?.toString() ?? '—';
    final age = _rawDetails?['age']?.toString() ?? '—';
    final dobRaw = _rawDetails?['dob']?.toString() ?? '';
    final dob = (dobRaw.isNotEmpty && dobRaw != 'N/A') ? _fmtDateDisplay(dobRaw) : '—';
    final description = _rawDetails?['description']?.toString() ?? '—';
    final bio = _rawDetails?['bio']?.toString() ?? '—';
    final department = _selectedDept ?? 'Diagnostics';
    final agent = _assignedAgentName;

    final st = _statusPill;

    return ListView(
      padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(context).padding.bottom + 24),
      children: [
        // Overview Header Card
        _PCard(
          children: [
            _h('${widget.patient}\'s Appointment Details'),
            ProtoKV('Created At', value: formattedCreated),
            ProtoKV('ID', value: widget.code),
            ProtoKV('User', value: agent),
            ProtoKV('Department', value: department),
            ProtoKV('Status', valueWidget: ProtoPill(st.$1, pal: st.$2)),
            if (isCompletedStatus) ...[
              ProtoKV('Description', value: description),
              ProtoKV('Completed On', value: _fmtLogDate(completionLog?['createdAt'])),
              ProtoKV(
                'Completed By',
                value: completionLog?['createdBy']?.toString() ??
                    completionLog?['user']?['name']?.toString() ??
                    completionLog?['user']?.toString() ??
                    'Eshan',
              ),
              ProtoKV('Remarks', value: completionLog?['description']?.toString() ?? 'test', last: true),
            ] else
              ProtoKV('Description', value: description, last: true),
          ],
        ),
        const SizedBox(height: 12),

        // Main Details Card (Read-Only)
        _PCard(
          children: [
            _h('📝 Appointment Details'),
            _readOnlyRow(Icons.person_outline_rounded, 'Name', widget.patient),
            _readOnlyRow(Icons.info_outline_rounded, 'Age', age),
            _readOnlyRow(Icons.call_outlined, 'Mobile', widget.mobile),
            _readOnlyRow(Icons.mail_outline_rounded, 'Email', email),
            _readOnlyRow(Icons.calendar_today_outlined, 'DOB', dob),
            _readOnlyRow(Icons.apartment_rounded, 'Department', department),
            _readOnlyRow(Icons.how_to_reg_outlined, 'Select User', agent),
            _readOnlyRow(Icons.calendar_today_outlined, 'Appointment Date', dateStr),
            _readOnlyRow(Icons.schedule_rounded, 'Appointment Timing', timing),
            _readOnlyRow(Icons.credit_card_rounded, 'Payment Type', payType),
            _readOnlyRow(Icons.sticky_note_2_outlined, 'Description', description),
            _readOnlyRow(Icons.insert_drive_file_outlined, 'Bio', bio),
            _readOnlyRow(Icons.desktop_windows_outlined, 'Appointment mode', mode),
          ],
        ),

        if (!_isEditing && !_isDoneOrInactive) ...[
          const SizedBox(height: 12),
          // Bottom quick action buttons to reschedule/complete
          Row(
            children: [
              Expanded(
                child: _WrapButton(
                  'Reschedule Appointment',
                  colors: (const Color(0xFFFDEEE0), const Color(0xFFA3470E)),
                  onTap: () => _openTab('Reschedule'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _WrapButton('Mark as Complete', icon: Icons.check_rounded, onTap: () => setState(() => _selectedTabLabel = 'Complete')),
              ),
            ],
          ),
        ]
      ],
    );
  }

  /// A read-only detail row: paper icon tile, muted label, bold value on the right.
  Widget _readOnlyRow(IconData icon, String label, String value) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line2))),
      child: Row(
        children: [
          Container(
            width: 30,
            height: 30,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: AppColors.surface3, borderRadius: BorderRadius.circular(10)),
            child: Icon(icon, size: 15, color: AppColors.ink),
          ),
          const SizedBox(width: 10),
          _t3(label),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              value.isNotEmpty ? value : '—',
              textAlign: TextAlign.right,
              style: AppText.sans(size: 12.5, weight: FontWeight.w800, color: AppColors.ink),
            ),
          ),
        ],
      ),
    );
  }

  Widget _label(String t) => Padding(
        padding: const EdgeInsets.only(top: 16, bottom: 8),
        child: Text(t, style: AppText.poppins(size: 12.5, weight: FontWeight.w700, color: AppColors.ink3)),
      );

  Widget _input(
    String hint, {
    IconData? icon,
    int maxLines = 1,
    TextEditingController? controller,
    TextInputType? keyboardType,
    List<TextInputFormatter>? inputFormatters,
  }) {
    return TextField(
      controller: controller,
      maxLines: maxLines,
      keyboardType: keyboardType,
      inputFormatters: inputFormatters,
      style: _inputText,
      decoration: _inputDeco(hint, prefixIcon: icon == null ? null : Icon(icon, size: 18, color: AppColors.ink3)),
    );
  }

  Widget _selectRow(IconData? icon, String title, {String? sub, String? avatar}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      decoration: BoxDecoration(color: AppColors.surface2, borderRadius: BorderRadius.circular(12), border: Border.all(color: AppColors.line)),
      child: Row(
        children: [
          if (avatar != null)
            Container(width: 34, height: 34, alignment: Alignment.center, decoration: BoxDecoration(color: AppColors.evaGreen, borderRadius: BorderRadius.circular(10)), child: Text(avatar, style: AppText.poppins(size: 13, weight: FontWeight.w800, color: Colors.white)))
          else
            Container(width: 34, height: 34, alignment: Alignment.center, decoration: BoxDecoration(color: AppColors.evaGreen50, borderRadius: BorderRadius.circular(10)), child: Icon(icon ?? Icons.home_outlined, size: 18, color: AppColors.evaGreenDeep)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: AppText.poppins(size: 14.5, weight: FontWeight.w700, color: AppColors.ink)),
                if (sub != null) Text(sub, style: AppText.poppins(size: 11.5, weight: FontWeight.w600, color: AppColors.ink3)),
              ],
            ),
          ),
          const Icon(Icons.chevron_right_rounded, size: 20, color: AppColors.ink3),
        ],
      ),
    );
  }

  Widget _toggle(List<String> items, int sel, ValueChanged<int> onChanged) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: AppColors.surface2, borderRadius: BorderRadius.circular(999), border: Border.all(color: AppColors.line)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: List.generate(items.length, (i) {
          final active = sel == i;
          return GestureDetector(
            onTap: () => onChanged(i),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 9),
              decoration: BoxDecoration(color: active ? AppColors.evaGreen50 : Colors.transparent, borderRadius: BorderRadius.circular(999), border: Border.all(color: active ? AppColors.evaGreen : Colors.transparent)),
              child: Text(items[i], style: AppText.poppins(size: 13, weight: FontWeight.w700, color: active ? AppColors.evaGreenDeep : AppColors.ink3)),
            ),
          );
        }),
      ),
    );
  }

  Widget _payCard(IconData icon, String label, int i) {
    final active = _payType == i;
    return GestureDetector(
      onTap: () => setState(() => _payType = i),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 15),
        decoration: BoxDecoration(color: active ? AppColors.evaGreen50 : AppColors.surface, borderRadius: BorderRadius.circular(13), border: Border.all(color: active ? AppColors.evaGreen : AppColors.line)),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 18, color: active ? AppColors.evaGreenDeep : AppColors.ink3),
            const SizedBox(width: 8),
            Text(label, style: AppText.poppins(size: 14, weight: FontWeight.w700, color: active ? AppColors.evaGreenDeep : AppColors.ink2)),
          ],
        ),
      ),
    );
  }

  /// The appointment summary card shown above the Complete / Reschedule forms.
  Widget _overviewCard(String agent, String department) {
    final st = _statusPill;
    return _PCard(
      children: [
        _h('${widget.patient}\'s Appointment Details'),
        ProtoKV('ID', value: widget.code),
        ProtoKV('User', value: agent),
        ProtoKV('Department', value: department),
        ProtoKV('Status', valueWidget: ProtoPill(st.$1, pal: st.$2), last: true),
      ],
    );
  }

  /// `histTable()`: a card with a S.No. / Description / Date table, or a muted line.
  Widget _historyCard(String title, List<(String, String)> rows, String empty) {
    return _PCard(
      children: [
        _b(title),
        if (rows.isEmpty)
          _t3(empty)
        else
          _tbl(
            const ['S.No.', 'Description', 'Update Date/Time'],
            [
              for (var i = 0; i < rows.length; i++) [_td('${i + 1}'), _td(rows[i].$1), _td(rows[i].$2)],
            ],
            widths: const {0: FixedColumnWidth(48), 1: FlexColumnWidth(3), 2: FlexColumnWidth(2)},
          ),
      ],
    );
  }

  Widget _completeTab() {
    final department = _selectedDept ?? 'Diagnostics';
    final agent = _assignedAgentName;
    
    // Filters completion logs from audit logs
    final completionLogs = _auditLogs.where((log) => 
      log['action']?.toString().toLowerCase().contains('complete') == true ||
      log['description']?.toString().toLowerCase().contains('complete') == true
    ).toList();

    return ListView(
      padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(context).padding.bottom + 24),
      children: [
        // Overview Card
        _overviewCard(agent, department),
        const SizedBox(height: 12),

        // Complete Form Card
        _PCard(
          children: [
            _h('Complete appointment'),
            _t3('Mark this appointment as completed and collect payment.'),
            _field(
              'Completion Notes/Description',
              required: true,
              _input('Enter completion notes and details about the appointment outcome', maxLines: 4, controller: _completionNotesController),
            ),
            Row(children: [
              Expanded(
                flex: 10,
                child: ProtoButton.soft('Cancel', onTap: () => setState(() => _selectedTabLabel = 'Appointment Details')),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 14,
                child: _WrapButton('Mark as Complete', icon: Icons.check_rounded, onTap: _submitComplete),
              ),
            ]),
          ],
        ),
        const SizedBox(height: 12),

        // Completion History Card
        _historyCard(
          '✓ Completion History',
          [
            for (final log in completionLogs)
              (log['description']?.toString() ?? 'Completed', _fmtLogDate(log['createdAt']?.toString())),
          ],
          'No completion history available',
        ),
      ],
    );
  }

  String _fmtLogDate(dynamic raw) {
    if (raw == null) return '—';
    final str = raw.toString().trim();
    if (str.isEmpty) return '—';
    DateTime? d = DateTime.tryParse(str);
    if (d == null) return str;
    if (!str.endsWith('Z') && !str.contains('+') && str.contains('T')) {
      d = DateTime.tryParse('${str}Z')?.toLocal() ?? d.toLocal();
    } else {
      d = d.toLocal();
    }
    return appointmentDateTime12h(d);
  }

  Future<void> _pickRescheduleDateTime() async {
    final pickedDate = await showDatePicker(
      context: context,
      initialDate: _days[_day].$3,
      firstDate: DateTime.now(),
      lastDate: DateTime.now().add(const Duration(days: 90)),
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: const ColorScheme.light(
              primary: AppColors.evaGreenDeep,
              onPrimary: Colors.white,
              onSurface: AppColors.ink,
            ),
          ),
          child: child!,
        );
      },
    );
    if (pickedDate == null) return;

    int newDayIdx = _days.indexWhere((d) =>
        d.$3.year == pickedDate.year &&
        d.$3.month == pickedDate.month &&
        d.$3.day == pickedDate.day);
    if (newDayIdx == -1) {
      final weekday = switch (pickedDate.weekday) {
        DateTime.monday => 'MON',
        DateTime.tuesday => 'TUE',
        DateTime.wednesday => 'WED',
        DateTime.thursday => 'THU',
        DateTime.friday => 'FRI',
        DateTime.saturday => 'SAT',
        _ => 'SUN',
      };
      _days.add((weekday, pickedDate.day.toString(), pickedDate));
      newDayIdx = _days.length - 1;
    }

    setState(() {
      _day = newDayIdx;
      _slot = -1;
      _rsPicked = true;
    });

    await _loadOccupiedSlots();

    if (!mounted) return;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => StatefulBuilder(
        builder: (ctx, setModalState) => _ProtoSheet(
          title: 'Select Time Slot',
          tall: true,
          children: [
            _field(
              'Date',
              _staticInput(
                "${pickedDate.day.toString().padLeft(2, '0')}/${pickedDate.month.toString().padLeft(2, '0')}/${pickedDate.year}",
                trailing: const Icon(Icons.calendar_today_outlined, size: 16, color: AppColors.ink3),
                background: Colors.white,
              ),
            ),
            // `.slots`: two columns of `.slot` buttons.
            LayoutBuilder(
              builder: (context, box) {
                final w = (box.maxWidth - 8) / 2;
                return Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: List.generate(_activeSlots.length, (i) {
                    final slotStr = _activeSlots[i];
                    final isPast = _isSlotPast(slotStr, pickedDate);
                    final bookedCount = _bookedSlotCounts[slotStr] ?? 0;
                    final maxOccupancy = _maxOccupancy;
                    final isFull = bookedCount >= maxOccupancy;
                    final isOccupied = isPast || isFull;
                    final active = _slot == i;
                    return GestureDetector(
                      onTap: isOccupied
                          ? null
                          : () {
                              setState(() => _slot = i);
                              setModalState(() {});
                              Navigator.of(ctx).pop();
                            },
                      child: Opacity(
                        opacity: isOccupied ? 0.45 : 1,
                        child: Container(
                          width: w,
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: active ? const Color(0xFFF5FBEE) : Colors.white,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: active ? AppColors.evaGreen : AppColors.line, width: 1.5),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 2,
                            children: [
                              Text(
                                slotStr,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppText.sans(size: 11.5, weight: FontWeight.w800, color: AppColors.ink)
                                    .copyWith(decoration: isOccupied ? TextDecoration.lineThrough : null),
                              ),
                              Text(
                                isPast ? 'Past' : (isFull ? 'Full' : '$bookedCount/$maxOccupancy'),
                                style: AppText.sans(size: 10, weight: FontWeight.w700, color: isFull && !isPast ? AppColors.danger : AppColors.ink3),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  }),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _rescheduleTab() {
    final department = _selectedDept ?? 'Diagnostics';
    final agent = _assignedAgentName;

    final hasSelection = _rsPicked && _slot >= 0;
    final date = _days[_day].$3;
    final dateStr = "${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}";
    final timingVal = hasSelection ? _activeSlots[_slot] : '';
    final displayStr = hasSelection
        ? "$dateStr · $timingVal"
        : (_rsPicked ? '$dateStr · Select time slot' : 'Select date & time');
    final dateError = !_rsTried
        ? null
        : (!_rsPicked ? 'Please select appointment date!' : (_slot < 0 ? 'Please select timing!' : null));
    final reasonError = _rsTried && _rescheduleReasonController.text.trim().isEmpty
        ? 'Please input reschedule description!'
        : null;

    final history = rescheduleHistoryRows(_rawDetails?['rescheduleHistory']);

    return ListView(
      padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(context).padding.bottom + 24),
      children: [
        // Overview Card
        _overviewCard(agent, department),
        const SizedBox(height: 12),

        // Reschedule Form Card
        _PCard(
          children: [
            _h('Reschedule Appointment'),
            _field(
              'New Appointment Date & Time',
              required: true,
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Material(
                    color: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: BorderSide(color: dateError != null ? AppColors.danger : AppColors.line, width: 1.5),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: _pickRescheduleDateTime,
                      child: Container(
                        height: 48,
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                displayStr,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppText.sans(size: hasSelection ? 14 : 11, weight: FontWeight.w500, color: hasSelection ? AppColors.ink : AppColors.ink3),
                              ),
                            ),
                            const Icon(Icons.calendar_today_outlined, size: 16, color: AppColors.ink3),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (dateError != null) _fieldError(dateError),
                ],
              ),
            ),
            _field(
              'Reschedule Reason/Description',
              required: true,
              trailing: _t3('${_rescheduleReasonController.text.length}/500'),
              TextField(
                controller: _rescheduleReasonController,
                minLines: 3,
                maxLines: 4,
                maxLength: 500,
                onChanged: (_) => setState(() {}),
                style: _inputText,
                decoration: _inputDeco('Enter reason for rescheduling').copyWith(
                  errorText: reasonError,
                  errorBorder: _inputBorder(AppColors.danger),
                  focusedErrorBorder: _inputBorder(AppColors.danger),
                ),
              ),
            ),
            Row(children: [
              Expanded(
                flex: 10,
                child: ProtoButton.soft('Cancel', onTap: () => setState(() => _selectedTabLabel = 'Appointment Details')),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 14,
                child: ProtoButton('Save Reschedule', onTap: _submitReschedule),
              ),
            ]),
          ],
        ),
        const SizedBox(height: 12),

        // Reschedule History: the appointment's own list, as on the web.
        _PCard(
          children: [
            _b('🕒 Reschedule History'),
            if (history.isEmpty)
              _t3('No reschedule history available')
            else
              _tbl(
                const ['S.No.', 'Description', 'Update Date', 'Update Time'],
                [
                  for (var i = 0; i < history.length; i++)
                    [_td('${i + 1}'), _td(history[i].$1), _td(history[i].$2), _td(history[i].$3)],
                ],
                widths: const {0: FixedColumnWidth(48), 1: FlexColumnWidth(3), 2: FlexColumnWidth(2), 3: FlexColumnWidth(2)},
              ),
          ],
        ),
      ],
    );
  }

  Widget _activityTab() {
    if (_loadingAuditLogs) {
      return const SkeletonList(itemCount: 6, avatarSize: 12, trailing: false, dividers: false, padding: EdgeInsets.symmetric(vertical: 8));
    }
    return ListView(
      padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(context).padding.bottom + 24),
      children: [
        _PCard(
          children: [
            _h('Appointment Activity Timeline'),
            if (_auditLogs.isEmpty)
              const ProtoEmptyState(icon: Icons.history_rounded, title: 'No audit logs available')
            else
              Builder(builder: (_) {
                // Oldest first, as on the web.
                final logs = appointmentLogsWebOrder(_auditLogs);
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < logs.length; i++)
                      _activityTimelineItem(logs[i], i, _expandedLogIndices.contains(i), i == logs.length - 1),
                  ],
                );
              }),
          ],
        ),
      ],
    );
  }

  /// One log as the web shows it: a green dot on the timeline, the
  /// description, the activity and time, and "View Details" with the rows
  /// the web lists for that kind of log.
  Widget _activityTimelineItem(Map<String, dynamic> log, int index, bool isExpanded, bool isLast) {
    final title = (log['description'] ?? log['action'] ?? '').toString();
    final activity = (log['activity'] ?? '').toString();
    final created = DateTime.tryParse((log['createdAt'] ?? '').toString());
    final when = created == null ? '' : webDateTimeText(created);
    final notes = _rawDetails?['notes'];
    final sections = appointmentLogDetails(log, notes: notes is List ? notes : const []);

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 20,
            child: Column(
              children: [
                const SizedBox(height: 3),
                Container(
                  width: 11,
                  height: 11,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white,
                    border: Border.all(color: AppColors.evaGreen, width: 2),
                  ),
                ),
                if (!isLast) Expanded(child: Container(width: 1.5, color: AppColors.line2)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: isLast ? 0 : 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(title, style: AppText.sans(size: 13.5, weight: FontWeight.w600, color: AppColors.ink)),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Expanded(child: _t3(activity)),
                      if (when.isNotEmpty) _t3(when),
                    ],
                  ),
                  if (sections.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    InkWell(
                      onTap: () => setState(() {
                        if (isExpanded) {
                          _expandedLogIndices.remove(index);
                        } else {
                          _expandedLogIndices.add(index);
                        }
                      }),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(isExpanded ? Icons.keyboard_arrow_down_rounded : Icons.keyboard_arrow_right_rounded,
                                size: 18, color: AppColors.ink2),
                            const SizedBox(width: 4),
                            Text('View Details', style: AppText.sans(size: 13, weight: FontWeight.w600, color: AppColors.ink2)),
                          ],
                        ),
                      ),
                    ),
                    if (isExpanded)
                      for (final rows in sections)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(22, 2, 0, 6),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              for (final r in rows)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 6),
                                  child: Text.rich(
                                    TextSpan(children: [
                                      TextSpan(text: '${r.$1}: ', style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: AppColors.ink)),
                                      TextSpan(text: r.$2, style: AppText.sans(size: 12.5, weight: FontWeight.w500, color: AppColors.ink)),
                                    ]),
                                  ),
                                ),
                            ],
                          ),
                        ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _profileTab() {
    if (_loadingProfileStats) {
      return const SkeletonView(
        padding: EdgeInsets.all(16),
        children: [
          SkeletonDetail(rows: 3, padding: EdgeInsets.zero),
          SizedBox(height: 14),
          SkeletonStats(padding: EdgeInsets.zero),
          SizedBox(height: 14),
          SkeletonCards(count: 2, chips: false, padding: EdgeInsets.zero),
        ],
      );
    }

    final age = _rawDetails?['age']?.toString() ?? '—';

    final totalVisits = _profileStats?['totalVisits'] ?? 0;
    final completed = _profileStats?['completed'] ?? 0;
    final rescheduled = _profileStats?['rescheduled'] ?? 0;
    final totalNotes = _profileStats?['totalNotes'] ?? 0;

    final firstVisit = _profileStats?['firstVisitDate']?.toString() ?? 'N/A';
    final lastVisit = _profileStats?['lastVisitDate']?.toString() ?? 'N/A';

    final currentVisitRaw = _rawDetails?['appointmentDate']?.toString() ?? _profileStats?['currentVisitDate']?.toString();
    final currentVisit = _fmtDateDisplay(currentVisitRaw);

    final deptsRaw = _profileStats?['departments'];
    final depts = deptsRaw is List ? deptsRaw.map((e) => e.toString()).toList() : const <String>[];

    final mgrsRaw = _profileStats?['managers'];
    final mgrs = mgrsRaw is List ? mgrsRaw.map((e) => e.toString()).toList() : const <String>[];

    final st = _statusPill;

    return ListView(
      padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(context).padding.bottom + 24),
      children: [
        // 1. Profile Overview Card
        _PCard(
          children: [
            _h('Profile Overview'),
            Row(
              children: [
                _Avatar(name: widget.patient, size: 46),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 4,
                    children: [
                      Text(widget.patient, style: AppText.sans(size: 16, weight: FontWeight.w800, color: AppColors.ink)),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          ProtoPill(widget.mobile, pal: ProtoPal.grey, icon: Icons.call_rounded),
                          ProtoPill('Age: $age', pal: ProtoPal.grey),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 12),

        // 2. Visit Statistics
        _b('Visit Statistics'),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(child: _cstat('$totalVisits', 'Total Visits')),
            const SizedBox(width: 12),
            Expanded(child: _cstat('$completed', 'Completed')),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(child: _cstat('$rescheduled', 'Rescheduled')),
            const SizedBox(width: 12),
            Expanded(child: _cstat('$totalNotes', 'Total Notes')),
          ],
        ),
        const SizedBox(height: 12),

        // 3. Visit Timeline Card
        _PCard(
          children: [
            _b('Visit Timeline'),
            ProtoKV('First Visit', value: firstVisit),
            ProtoKV(
              'Last Visit',
              valueWidget: Text(lastVisit,
                  textAlign: TextAlign.right,
                  style: AppText.sans(size: 13, weight: FontWeight.w800, color: lastVisit == 'N/A' ? AppColors.ink3 : AppColors.ink)),
            ),
            ProtoKV('Current Visit', value: currentVisit, last: true),
          ],
        ),
        const SizedBox(height: 12),

        // 4. Service Details Card
        _PCard(
          children: [
            _b('Service Details'),
            _t3('Departments Visited'),
            if (depts.isEmpty) _t3('No departments') else Wrap(spacing: 8, runSpacing: 8, children: [for (final d in depts) ProtoPill(d, pal: ProtoPal.blue)]),
            _t3('Managers Interacted'),
            if (mgrs.isEmpty) _t3('No managers') else Wrap(spacing: 8, runSpacing: 8, children: [for (final m in mgrs) ProtoPill(m, pal: ProtoPal.green)]),
          ],
        ),
        const SizedBox(height: 12),

        // 5. Current Appointment Details Card
        _PCard(
          children: [
            Row(
              children: [
                Expanded(child: _b('Current Appointment Details')),
                const SizedBox(width: 8),
                ProtoPill(st.$1, pal: st.$2),
              ],
            ),
            _t3('#1 ${widget.code}'),
            Row(
              children: [
                Expanded(child: _cstat(currentVisit, 'Date', labelFirst: true)),
                const SizedBox(width: 8),
                Expanded(child: _cstat(_rawDetails?['timing']?.toString() ?? 'N/A', 'Timing', labelFirst: true)),
              ],
            ),
            Row(
              children: [
                Expanded(child: _cstat(_selectedDept ?? 'Diagnostics', 'Department', labelFirst: true)),
                const SizedBox(width: 8),
                Expanded(child: _cstat(_assignedAgentName, 'Manager', labelFirst: true)),
              ],
            ),
          ],
        ),
      ],
    );
  }

  Widget _notesTab() {
    return ListView(
      padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(context).padding.bottom + 24),
      children: [
        // 1. Add Note Card
        _PCard(
          children: [
            _h('Appointment Notes'),
            _b('Add New Note'),
            _t3('Select Note Type'),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: _noteTypes.map((t) {
                return ProtoChip(
                  label: t.$1[0].toUpperCase() + t.$1.substring(1),
                  selected: _selectedNoteType == t.$1,
                  onTap: () => _changeType(t.$1),
                );
              }).toList(),
            ),
            _buildNoteInputSection(),
            ProtoButton(
              _savingNote ? 'Adding Note...' : 'Add Note',
              block: true,
              busy: _savingNote,
              onTap: _savingNote ? null : _submitNote,
            ),
          ],
        ),
        const SizedBox(height: 12),

        // 2. Notes History Card
        _PCard(
          children: [
            _b('Notes History'),
            if (_notes.isEmpty)
              _t3('No notes added yet')
            else
              for (var i = 0; i < _notes.length; i++)
                Builder(builder: (_) {
                  final n = _notes[i];
                  final type = (n['type'] ?? 'text').toString();
                  final typeColor = _getTypeColor(type);
                  final dateTimeStr = _fmtLogDate(n['createdAt'] ?? n['timestamp']?.toString());
                  final createdBy = noteAuthor(n);

                  return Container(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    decoration: BoxDecoration(
                      border: i == _notes.length - 1 ? null : const Border(bottom: BorderSide(color: AppColors.line2)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 4,
                      children: [
                        Row(
                          children: [
                            ProtoPill(type.toUpperCase(), pal: (typeColor.withValues(alpha: 0.12), typeColor)),
                            const SizedBox(width: 6),
                            Expanded(child: _t3('by $createdBy · $dateTimeStr')),
                          ],
                        ),
                        _buildNoteContentWidget(n),
                      ],
                    ),
                  );
                }),
          ],
        ),
      ],
    );
  }

  Widget _buildNoteInputSection() {
    if (_selectedNoteType == 'text') {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _noteInputController,
            minLines: 3,
            maxLines: 4,
            maxLength: 200,
            style: _inputText,
            decoration: _inputDeco('Add a note about this appointment'),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 4),
          Align(alignment: Alignment.centerRight, child: _t3('${_noteInputController.text.length}/200')),
        ],
      );
    }

    if (_selectedNoteType == 'audio') {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ProtoChip(label: 'Record Audio', icon: Icons.mic_none_rounded, selected: _audioOption == 'record', onTap: () => setState(() => _audioOption = 'record')),
              ProtoChip(label: 'Upload Audio', icon: Icons.upload_rounded, selected: _audioOption == 'upload', onTap: () => setState(() => _audioOption = 'upload')),
            ],
          ),
          if (_audioOption == 'record') ...[
            if (_recording) ...[
              Container(
                padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
                decoration: BoxDecoration(
                  color: AppColors.dangerBg,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.fiber_manual_record, color: AppColors.danger, size: 14),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Recording... ${_formatDuration(_recordingDuration)}',
                        style: AppText.sans(size: 12.5, weight: FontWeight.w800, color: AppColors.danger),
                      ),
                    ),
                    ProtoButton.soft('Cancel', small: true, onTap: _cancelRecording),
                    const SizedBox(width: 6),
                    ProtoButton.danger('Stop', icon: Icons.stop_rounded, small: true, onTap: _stopRecording),
                  ],
                ),
              ),
            ] else if (_recordedPath != null) ...[
              Container(
                padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
                decoration: BoxDecoration(
                  color: const Color(0xFFF5FBEE),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: AppColors.evaGreen, width: 1.5),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.play_circle_fill_rounded, color: AppColors.evaGreen, size: 24),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Audio recorded successfully', style: AppText.sans(size: 12.5, weight: FontWeight.w800, color: AppColors.ink)),
                          _t3('Format: M4A'),
                        ],
                      ),
                    ),
                    _IBtn(Icons.close_rounded, tooltip: 'Remove', onTap: () => setState(() => _recordedPath = null)),
                  ],
                ),
              ),
            ] else ...[
              ProtoButton.outline('Start Recording', icon: Icons.mic_none_rounded, block: true, onTap: _startRecording),
            ],
          ] else ...[
            _buildFileSelectorZone('audio'),
          ],
        ],
      );
    }

    return _buildFileSelectorZone(_selectedNoteType);
  }

  Widget _buildFileSelectorZone(String type) {
    String label = 'Choose file';
    String acceptedText = 'Accepted formats';
    IconData icon = Icons.upload_file_rounded;

    if (type == 'image') {
      label = 'Choose image file';
      acceptedText = kNoteUploadRules['image']!.hint;
      icon = Icons.image_outlined;
    } else if (type == 'video') {
      label = 'Choose video file';
      acceptedText = kNoteUploadRules['video']!.hint;
      icon = Icons.videocam_outlined;
    } else if (type == 'document') {
      label = 'Choose document file';
      acceptedText = kNoteUploadRules['document']!.hint;
      icon = Icons.description_outlined;
    } else if (type == 'audio') {
      label = 'Choose audio file';
      acceptedText = kNoteUploadRules['audio']!.hint;
      icon = Icons.mic_none_rounded;
    }

    if (_uploadingFile) {
      return _DropZone(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(color: AppColors.evaGreen, strokeWidth: 2)),
            const SizedBox(height: 6),
            Text('Uploading ${_fileName ?? 'file'}...', style: AppText.sans(size: 12.5, weight: FontWeight.w500, color: AppColors.ink3)),
          ],
        ),
      );
    }

    if (_uploadedFileUrl != null) {
      // `.dropzone.has`: solid green border on the tint.
      return Container(
        padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
        decoration: BoxDecoration(
          color: const Color(0xFFF5FBEE),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.evaGreen, width: 1.5),
        ),
        child: Row(
          children: [
            Icon(icon, color: AppColors.ink, size: 22),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_fileName ?? 'Uploaded file', maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.sans(size: 12.5, weight: FontWeight.w800, color: AppColors.ink)),
                  if (_fileSize != null) _t3('${(_fileSize! / 1024).toStringAsFixed(1)} KB'),
                ],
              ),
            ),
            _IBtn(
              Icons.close_rounded,
              tooltip: 'Remove',
              onTap: () {
                setState(() {
                  _uploadedFileUrl = null;
                  _fileName = null;
                  _fileSize = null;
                });
              },
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _DropZone(
          onTap: () => _pickFile(type),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.cloud_upload_outlined, color: AppColors.ink3, size: 22),
              const SizedBox(height: 6),
              Text(label, style: AppText.sans(size: 12.5, weight: FontWeight.w500, color: AppColors.ink3)),
            ],
          ),
        ),
        const SizedBox(height: 6),
        _t3(acceptedText),
      ],
    );
  }

  Widget _buildNoteContentWidget(Map<String, dynamic> n) {
    final type = (n['type'] ?? 'text').toString().toLowerCase();
    if (type == 'text') {
      return Text(
        n['content']?.toString() ?? n['text']?.toString() ?? '',
        style: AppText.sans(size: 13, weight: FontWeight.w500, color: AppColors.ink),
      );
    } else if (type == 'audio') {
      // Plays right here, like the Lead notes — no browser.
      final raw = n['audioData'];
      final audioUrl = (raw is Map ? (raw['fileUrl'] ?? raw['url'] ?? '') : (raw ?? '')).toString();
      return LayoutBuilder(
        builder: (context, c) => VoiceMessagePlayer(key: ValueKey(audioUrl), url: audioUrl, width: c.maxWidth.clamp(0.0, 280.0)),
      );
    }
    // Image, video or document: previewed inside the app, not in a browser.
    // Every file of the note; a video plays right here, as on the web.
    return NoteMediaPreview.allFromNote(n, inline: true);
  }

  String _formatFeedbackKey(String key) {
    if (key.isEmpty) return '';
    final spaced = key.replaceAllMapped(RegExp(r'([A-Z])'), (Match m) => ' ${m[1]}');
    return spaced[0].toUpperCase() + spaced.substring(1).trim();
  }

  Widget _buildFeedbackFields(Map<String, dynamic> response) {
    final fields = <Widget>[];

    // Sort keys so Rating & Experience come first, and userNumber is ignored
    final keys = response.keys.where((k) => k != 'userNumber').toList();

    for (final k in keys) {
      final value = response[k]?.toString() ?? '';
      if (value.isEmpty) continue;

      final label = _formatFeedbackKey(k);

      if (k.toLowerCase().contains('rating') || k.toLowerCase().contains('star')) {
        final stars = int.tryParse(value) ?? 0;
        fields.add(ProtoKV(
          label,
          valueWidget: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _stars(stars, size: 15),
              const SizedBox(width: 4),
              Text('($value)', style: AppText.sans(size: 13, weight: FontWeight.w800, color: AppColors.ink)),
            ],
          ),
        ));
      } else if (k.toLowerCase().contains('experience')) {
        final lowerVal = value.toLowerCase();
        final pal = (lowerVal == 'good' || lowerVal == 'excellent' || lowerVal == 'yes')
            ? ProtoPal.green
            : (lowerVal == 'bad' || lowerVal == 'no')
                ? ProtoPal.red
                : ProtoPal.blue;
        fields.add(ProtoKV(label, valueWidget: ProtoPill(value.toUpperCase(), pal: pal)));
      } else {
        fields.add(ProtoKV(label, value: value));
      }
    }
    if (fields.isNotEmpty && fields.last is ProtoKV) {
      final lastKv = fields.removeLast() as ProtoKV;
      fields.add(ProtoKV(lastKv.label, value: lastKv.value, valueWidget: lastKv.valueWidget, last: true));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: fields,
    );
  }

  Widget _feedbackTab() {
    final patientName = _rawDetails?['name']?.toString() ?? 'Customer';
    final appointmentNo = _rawDetails?['appointmentNo']?.toString() ?? 'N/A';
    final mobile = _rawDetails?['mobile']?.toString() ?? widget.mobile;

    final feedbacks = _filteredFeedbacks;

    return ListView(
      padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(context).padding.bottom + 24),
      children: [
        if (!_loadingFeedback && feedbacks.isEmpty)
          // `.autherr` in blue: nothing matched this appointment's number.
          _noticeBox(
            children: [
              Text('No Feedback Found', style: AppText.sans(size: 12.5, weight: FontWeight.w800, color: const Color(0xFF1D4FB8))),
              const Text('No feedback responses found for:'),
              Text('• Appointment: $appointmentNo  • Patient: $patientName  • Mobile: $mobile'),
              const Text('Note: Feedback is matched using the mobile number registered with this appointment.'),
            ],
          )
        else
          _PCard(
            children: [
              _h('Feedback for $patientName'),
              _t3('Appointment: $appointmentNo · Mobile: $mobile'),
              if (_loadingFeedback)
                const SkeletonCards(count: 2, header: false, lines: 3, chips: false, padding: EdgeInsets.zero)
              else
                for (var idx = 0; idx < feedbacks.length; idx++)
                  Builder(builder: (_) {
                    final item = feedbacks[idx];
                    final responseData = item['response'] as Map? ?? {};
                    final responsedTime = item['responsedTime']?.toString();
                    final formattedTime = _fmtLogDate(responsedTime);

                    return _PCard(
                      color: AppColors.surface2,
                      padding: const EdgeInsets.all(12),
                      gap: 0,
                      children: [
                        Row(
                          children: [
                            Expanded(child: _t3('S.No: ${idx + 1}')),
                            _t3(formattedTime),
                          ],
                        ),
                        _buildFeedbackFields(responseData.cast<String, dynamic>()),
                      ],
                    );
                  }),
            ],
          ),
      ],
    );
  }
}

// --------------------------------// ---------------------------------------------------------------------------
// Ticket detail
// ---------------------------------------------------------------------------

class TicketDetailScreen extends StatefulWidget {
  final String id;
  final String subject;
  final String agent;
  final String status;
  final String priority;
  const TicketDetailScreen({
    super.key,
    required this.id,
    this.subject = '',
    this.agent = '',
    this.status = 'Pending',
    this.priority = 'Low',
  });

  @override
  State<TicketDetailScreen> createState() => _TicketDetailScreenState();
}

class _TicketDetailScreenState extends State<TicketDetailScreen> {
  int _tab = 0; // 0: Ticket Details, 1: Ticket Notes, 2: Send Template, 3: Activity Logs, 4: Ticket History, 5: Call Logs
  bool _loading = true;
  Map<String, dynamic>? _ticketData;

  late String _status = widget.status;
  late String _agent = widget.agent;
  late String _subject = widget.subject;
  late String _priority = widget.priority;
  String _customer = '';
  String _mobile = '';
  String _email = '';
  String _department = '';
  String _source = 'Manual';
  String _company = '';
  String _description = '';

  List<Map<String, dynamic>> _notes = [];
  List<Map<String, dynamic>> _availableAgents = [];
  List<Map<String, dynamic>> _slaPolicies = [];
  /// The video note picked from Video Notes, sent with the reply.
  Map<String, dynamic>? _selectedVideoNote;
  bool _sendingNote = false;
  List<TicketDto> _customerTicketHistory = [];
  List<Map<String, dynamic>> _quickRepliesList = [];
  List<Map<String, dynamic>> _videoNotesList = [];
  List<Map<String, dynamic>> _activityLogs = [];
  List<Map<String, dynamic>> _sentTemplatesHistory = [];
  Map<String, dynamic>? _ticketFeedback; // null = no feedback available

  final List<({bool agent, String text})> _replies = [];
  final _reply = TextEditingController();
  final _templateDescController = TextEditingController();
  String? _selectedTemplateName;
  String? _selectedTemplateId;

  Timer? _slaTimer;

  @override
  void initState() {
    super.initState();
    _loadTicketDetails();
    _slaTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _slaTimer?.cancel();
    _reply.dispose();
    _templateDescController.dispose();
    super.dispose();
  }

  void _snack(String m, {bool isError = false}) => appToast(context, m, isError: isError);

  // Status / priority colours of the new UI (TSTP / TPRI).
  Color get _statusColor => _tStatusPal(_status).$2;

  Color get _priorityColor => _tPriorityPal(_priority).$2;

  String _formatDate(DateTime? d) {
    if (d == null) return '—';
    return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  }

  Future<void> _loadTicketDetails() async {
    if (!mounted) return;
    setState(() => _loading = true);
    try {
      final scope = AppScope.of(context);
      final data = await scope.ticketing.fetchTicket(widget.id).catchError((_) => <String, dynamic>{});
      final agentsList = await scope.ticketing.fetchAgents().catchError((_) => <Map<String, dynamic>>[]);
      final qReplies = await scope.ticketing.fetchQuickReplies().catchError((_) => <Map<String, dynamic>>[]);
      final vNotes = await scope.ticketing.fetchVideoNotes().catchError((_) => <Map<String, dynamic>>[]);
      final mongoId = (data['_id'] ?? data['id'] ?? '').toString();
      final auditLogs = await scope.ticketing.fetchTicketAuditLogs(widget.id, mongoId: mongoId).catchError((_) => <Map<String, dynamic>>[]);
      final sentTemplates = await scope.ticketing.fetchSentTemplatesHistory(widget.id, mongoId: mongoId).catchError((_) => <Map<String, dynamic>>[]);
      final fetchedNotes = await scope.ticketing.fetchTicketNotes(widget.id, mongoId: mongoId).catchError((_) => <Map<String, dynamic>>[]);
      final fetchedReplies = await scope.ticketing.fetchTicketReplies(widget.id, mongoId: mongoId).catchError((_) => <Map<String, dynamic>>[]);
      final slaPolicies = await scope.ticketing.fetchSlaPolicies().catchError((_) => <Map<String, dynamic>>[]);
      // Load feedback and find the one matching this ticket
      final allFeedbacks = await scope.ticketing.fetchFeedback(limit: 200).catchError((_) => <Map<String, dynamic>>[]);
      final mobileClean = ((data['mobileNumber'] ?? data['mobile'] ?? data['customerMobile'] ?? '').toString()).replaceAll(RegExp(r'\D'), '');
      Map<String, dynamic>? matchedFeedback;
      for (final fb in allFeedbacks) {
        final fbTicketId = (fb['ticketId'] ?? fb['ticket_id'] ?? '').toString();
        final fbMobile = (fb['userNumber'] ?? fb['mobile'] ?? (fb['response'] is Map ? (fb['response'] as Map)['userNumber'] ?? '' : '') ?? '').toString().replaceAll(RegExp(r'\D'), '');
        if (fbTicketId == widget.id || fbTicketId == mongoId) { matchedFeedback = fb; break; }
        if (mobileClean.isNotEmpty && fbMobile.isNotEmpty && (fbMobile == mobileClean || fbMobile.endsWith(mobileClean) || mobileClean.endsWith(fbMobile))) { matchedFeedback = fb; break; }
      }

      if (mounted) {
        setState(() {
          _ticketData = data;
          if (data.isNotEmpty) {
            _status = (data['status'] ?? widget.status).toString();
            _agent = (data['agent'] ?? data['assignedTo'] ?? data['agentName'] ?? widget.agent).toString();
            _subject = (data['subject'] ?? data['title'] ?? widget.subject).toString();
            _priority = (data['priority'] ?? widget.priority).toString();
            _customer = (data['customerName'] ?? data['customer'] ?? data['name'] ?? '').toString();
            _mobile = (data['mobileNumber'] ?? data['mobile'] ?? data['customerMobile'] ?? data['number'] ?? '').toString();
            _email = (data['email'] ?? data['customerEmail'] ?? '').toString();
            // The web shows the ticket's department_field.
            _department = (data['department_field'] ?? data['department'] ?? '').toString();
            _source = (data['source'] ?? 'Manual').toString();
            _company = (data['companyName'] ?? data['company'] ?? '').toString();
            _description = (data['description'] ?? data['issue'] ?? '').toString();

            // Use fetchedNotes as single source of truth (from /notes API).
            // Fall back to data['notes'] embedded in ticket only if API returns nothing.
            if (fetchedNotes.isNotEmpty) {
              _notes = notesNewestFirst(fetchedNotes);
            } else if (data['notes'] is List) {
              _notes = notesNewestFirst((data['notes'] as List).whereType<Map>().map((m) => m.cast<String, dynamic>()));
            } else {
              _notes = [];
            }
          }
          if (agentsList.isNotEmpty) _availableAgents = agentsList;
          _slaPolicies = slaPolicies;
          _quickRepliesList = qReplies;
          _videoNotesList = vNotes;
          _ticketFeedback = matchedFeedback;
          if (fetchedReplies.isNotEmpty) {
            _replies.clear();
            _replies.addAll(fetchedReplies.map((m) {
              final isAgent = (m['type'] ?? m['sender'] ?? m['user'] ?? '').toString().toLowerCase().contains('agent') ||
                  (m['user'] ?? '').toString().contains('@') ||
                  m['agent'] == true;
              final text = (m['reply'] ?? m['text'] ?? m['content'] ?? m['message'] ?? '').toString();
              return (agent: isAgent, text: text);
            }));
          }
          if (auditLogs.isNotEmpty) {
            _activityLogs = auditLogs;
            final templateSentLogs = auditLogs.where((m) => (m['action'] ?? '').toString().toUpperCase() == 'TEMPLATE_SENT').toList();
            if (templateSentLogs.isNotEmpty) {
              _sentTemplatesHistory = templateSentLogs.map((m) {
                final det = (m['details'] is Map) ? (m['details'] as Map).cast<String, dynamic>() : <String, dynamic>{};
                return {
                  'id': m['_id'] ?? m['id'] ?? 'st_${DateTime.now().millisecondsSinceEpoch}',
                  'mobileNumber': det['mobileNumber'] ?? _mobile,
                  'ticketStatus': det['status'] ?? _status,
                  'description': m['description'] ?? 'Template sent',
                  'templateName': det['templateName'] ?? 'test_with_three_actions',
                  'date': _formatDate(DateTime.tryParse((m['createdAt'] ?? '').toString())),
                };
              }).toList();
            }
          }
          if (sentTemplates.isNotEmpty) _sentTemplatesHistory = sentTemplates;
          _loading = false;
        });
      }

      _loadTicketHistory();
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadTicketHistory() async {
    try {
      final scope = AppScope.of(context);
      final fetched = await scope.ticketing.fetchCustomerTicketHistory(widget.id, mobile: _mobile).catchError((_) => <TicketDto>[]);
      if (fetched.isNotEmpty) {
        if (mounted) setState(() => _customerTicketHistory = fetched);
        return;
      }

      final allTickets = await scope.ticketing.fetchTickets().catchError((_) => <TicketDto>[]);
      final mobileClean = _mobile.replaceAll(RegExp(r'\D'), '');
      final history = allTickets.where((t) {
        final tMobile = t.mobile.replaceAll(RegExp(r'\D'), '');
        if (mobileClean.isNotEmpty && tMobile.isNotEmpty && (tMobile == mobileClean || tMobile.endsWith(mobileClean) || mobileClean.endsWith(tMobile))) return true;
        if (_customer.isNotEmpty && t.customer.toLowerCase().trim() == _customer.toLowerCase().trim()) return true;
        return false;
      }).toList();

      if (mounted) {
        setState(() => _customerTicketHistory = history);
      }
    } catch (_) {}
  }

  /// PATCH /tickets/{_id}/status {status, reason}, as the web's Change Status.
  Future<void> _updateTicketStatusBackend(String newStatus, String reason) async {
    final mongoId = _ticketData?['_id']?.toString();
    try {
      await AppScope.of(context).ticketing.updateTicketStatus(widget.id, newStatus, description: reason, reason: reason, mongoId: mongoId);
      if (!mounted) return;
      setState(() => _status = newStatus);
      _snack('Status updated to $newStatus');
      _loadTicketDetails();
    } catch (e) {
      if (mounted) _snack('Failed to update status', isError: true);
    }
  }

  /// PATCH /tickets/{ticketId}/switch-agent {department, assignedTo, reason}.
  Future<void> _switchAgentBackend(String department, String newAgent) async {
    final mongoId = _ticketData?['_id']?.toString();
    try {
      await AppScope.of(context).ticketing.switchTicketAgent(
        widget.id,
        department: department,
        assignedTo: newAgent,
        reason: 'Agent switched via ticket detail page',
        mongoId: mongoId,
      );
      if (!mounted) return;
      setState(() {
        _agent = newAgent;
        _department = department;
        _status = 'Assigned';
      });
      _snack('Agent switched successfully! SLA has been reset and status set to Assigned.');
      _loadTicketDetails();
    } catch (e) {
      if (mounted) _snack('Failed to switch agent', isError: true);
    }
  }

  /// POST /tickets/{_id}/notes with the web's note body (text, audio, image,
  /// video or document). Returns whether it was saved.
  Future<bool> _addTicketNote(Map<String, dynamic> note) async {
    final mongoId = (_ticketData?['_id'] ?? _ticketData?['id'] ?? '').toString();
    if (mongoId.isEmpty) {
      _snack('Ticket is still loading. Please try again.', isError: true);
      return false;
    }
    setState(() => _sendingNote = true);
    try {
      await AppScope.of(context).ticketing.addTicketMediaNote(mongoId, note);
      if (!mounted) return true;
      final type = (note['type'] ?? 'text').toString();
      // Shown at once with the signed-in user as the author, as the server
      // saves it; without it the new note read "by System".
      final session = AppScope.of(context).session;
      setState(() => _notes.insert(0, {
            ...note,
            'createdBy': (session.email ?? '').isNotEmpty ? session.email : session.username,
            'createdAt': DateTime.now().toIso8601String(),
          }));
      _snack('${type[0].toUpperCase()}${type.substring(1)} note added successfully!');
      return true;
    } catch (_) {
      if (mounted) _snack('Failed to add note', isError: true);
      return false;
    } finally {
      if (mounted) setState(() => _sendingNote = false);
    }
  }

  Future<void> _makeCall() async {
    if (_mobile.isEmpty) {
      _snack('No mobile number available for call', isError: true);
      return;
    }
    final url = Uri.parse('tel:$_mobile');
    try {
      if (await canLaunchUrl(url)) {
        await launchUrl(url);
      } else {
        _snack('Calling $_mobile…');
      }
    } catch (_) {
      _snack('Calling $_mobile…');
    }
  }

  void _openAccessChat() {
    if (_mobile.isEmpty) {
      _snack('No mobile number available for live chat', isError: true);
      return;
    }
    openConversationByNumber(context, name: _customer.isEmpty ? 'Customer' : _customer, number: _mobile);
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion(
      value: AppTheme.statusLight,
      child: Scaffold(
        backgroundColor: AppColors.surface2,
        body: Column(
          children: [
            _backHeader(
              context,
              widget.id,
            ),
            _header(),
            // The web's tabs, in its order.
            _tabRow(
              const ['Ticket Details', 'Ticket Notes', 'Send Template', 'Activity Logs', 'Ticket History', 'Call Logs'],
              _tab,
              (i) => setState(() => _tab = i),
            ),
            Expanded(
              child: _loading
                  ? const SkeletonView(
                      padding: EdgeInsets.fromLTRB(16, 16, 16, 24),
                      children: [
                        SkeletonDetail(avatar: false, rows: 5, padding: EdgeInsets.zero),
                        SizedBox(height: 12),
                        SkeletonCards(count: 2, chips: false, padding: EdgeInsets.zero),
                      ],
                    )
                  : switch (_tab) {
                      1 => _notesTab(),
                      2 => _sendTemplate(),
                      3 => _activity(),
                      4 => _history(),
                      5 => _callLogs(),
                      _ => _details(),
                    },
            ),
          ],
        ),
      ),
    );
  }

  /// The pinned summary card above the tabs (`kv` rows).
  Widget _header() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
      child: _PCard(
        children: [
          ProtoKV('Ticket ID', value: widget.id),
          if (_subject.isNotEmpty) ProtoKV('Subject', value: _subject),
          ProtoKV('Agent', value: _agent.isEmpty ? 'Unassigned' : _agent),
          ProtoKV(
            'Status',
            valueWidget: Text(_status, textAlign: TextAlign.right, style: AppText.sans(size: 13, weight: FontWeight.w800, color: _statusColor)),
          ),
          ProtoKV(
            'Priority',
            last: true,
            valueWidget: Text(_priority, textAlign: TextAlign.right, style: AppText.sans(size: 13, weight: FontWeight.w800, color: _priorityColor)),
          ),
        ],
      ),
    );
  }

  /// Format an ISO date string into a human-readable form (local helper for this screen)
  String _ticketFmtDate(String? raw) {
    if (raw == null || raw.isEmpty) return '';
    final dt = DateTime.tryParse(raw);
    if (dt == null) return '';
    final local = dt.toLocal();
    final h = local.hour % 12 == 0 ? 12 : local.hour % 12;
    final m = local.minute.toString().padLeft(2, '0');
    final ampm = local.hour >= 12 ? 'PM' : 'AM';
    const months = ['Jan','Feb','Mar','Apr','May','Jun','Jul','Aug','Sep','Oct','Nov','Dec'];
    return '${local.day} ${months[local.month - 1]} ${local.year} $h:$m $ampm';
  }

  /// Build feedback response field widgets (local helper for this screen)
  Widget _ticketFeedbackFields(Map<String, dynamic> response) {
    final keys = response.keys.where((k) => k != 'userNumber').toList();
    final rows = <(String, String)>[];
    for (final k in keys) {
      final value = response[k]?.toString() ?? '';
      if (value.isEmpty) continue;
      final label = k.replaceAllMapped(RegExp(r'([A-Z])'), (m) => ' ${m[1]}');
      final labelFmt = label[0].toUpperCase() + label.substring(1).trim();
      if (k.toLowerCase().contains('rating') || k.toLowerCase().contains('star')) continue; // shown separately
      rows.add((labelFmt, value));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < rows.length; i++) ProtoKV(rows[i].$1, value: rows[i].$2, last: i == rows.length - 1),
      ],
    );
  }

  /// Quick Replies, as on the web: each reply's title and message; a tap
  /// puts its message in the reply box.
  void _showQuickRepliesMenu() {
    final list = _quickRepliesList;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) => _ProtoSheet(
        title: 'Quick Replies',
        children: [
          if (list.isEmpty) _t3('No quick replies found'),
          for (final m in list)
            Builder(builder: (_) {
              final text = quickReplyText(m);
              final title = (m['title'] ?? m['name'] ?? '').toString().trim();
              return _ChooseRow(
                icon: Icons.bolt_rounded,
                label: title.isNotEmpty ? title : text,
                sub: title.isNotEmpty && title != text ? text : null,
                onTap: () {
                  setState(() => _reply.text = text);
                  Navigator.of(sheetCtx).pop();
                },
              );
            }),
        ],
      ),
    );
  }

  /// Video Notes, as on the web: each note's title and description; a tap
  /// puts its description (never the video's link) in the reply box and
  /// keeps the note to send with the reply. It can be removed again.
  void _showVideoNotesMenu() {
    final list = _videoNotesList;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) => _ProtoSheet(
        title: 'Video Notes',
        children: [
          if (list.isEmpty) _t3('No video notes found'),
          for (final m in list)
            Builder(builder: (_) {
              final title = (m['title'] ?? m['name'] ?? 'Video Note').toString();
              final description = (m['description'] ?? '').toString().trim();
              return _ChooseRow(
                icon: Icons.videocam_outlined,
                label: title,
                sub: description.isNotEmpty ? description : null,
                selected: identical(_selectedVideoNote, m),
                onTap: () {
                  setState(() {
                    _reply.text = videoNoteReplyText(m);
                    _selectedVideoNote = m;
                  });
                  Navigator.of(sheetCtx).pop();
                },
              );
            }),
        ],
      ),
    );
  }

  /// "Selected Video Note: {title}" with Remove, under the reply box.
  Widget _selectedVideoNoteCard() {
    final note = _selectedVideoNote!;
    final title = (note['title'] ?? note['name'] ?? 'Video Note').toString();
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
      decoration: BoxDecoration(
        color: const Color(0xFFF5FBEE),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.evaGreen200),
      ),
      child: Row(children: [
        const Icon(Icons.videocam_outlined, size: 18, color: AppColors.evaGreenDark),
        const SizedBox(width: 8),
        Expanded(
          child: Text.rich(
            TextSpan(children: [
              TextSpan(text: 'Selected Video Note: ', style: AppText.sans(size: 12.5, weight: FontWeight.w800, color: AppColors.ink)),
              TextSpan(text: title, style: AppText.sans(size: 12.5, weight: FontWeight.w600, color: AppColors.ink2)),
            ]),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        TextButton(
          onPressed: () => setState(() => _selectedVideoNote = null),
          child: Text('Remove', style: AppText.sans(size: 12.5, weight: FontWeight.w800, color: AppColors.danger)),
        ),
      ]),
    );
  }

  Widget _actionChip(IconData icon, String label, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          color: AppColors.evaGreen50,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AppColors.evaGreen200),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: AppColors.evaGreenDeep),
            const SizedBox(width: 6),
            Text(
              label,
              style: AppText.poppins(size: 12.5, weight: FontWeight.w700, color: AppColors.evaGreenDeep),
            ),
          ],
        ),
      ),
    );
  }

  Widget _infoCard(String title, IconData icon, List<(String, String)> rows) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 17, color: AppColors.evaGreenDeep),
              const SizedBox(width: 8),
              Text(title, style: AppText.poppins(size: 14, weight: FontWeight.w800, color: AppColors.ink)),
            ],
          ),
          const SizedBox(height: 10),
          const Divider(height: 1, color: AppColors.line),
          const SizedBox(height: 8),
          for (final r in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: r.$1.isEmpty
                  ? Text(r.$2, style: AppText.poppins(size: 12.5, weight: FontWeight.w500, color: AppColors.ink2, height: 1.4))
                  : Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: 110,
                          child: Text(r.$1, style: AppText.poppins(size: 12.5, weight: FontWeight.w600, color: AppColors.ink3)),
                        ),
                        Expanded(
                          child: Text(
                            r.$2.isEmpty ? '—' : r.$2,
                            style: AppText.poppins(size: 12.5, weight: FontWeight.w700, color: AppColors.ink),
                          ),
                        ),
                      ],
                    ),
            ),
        ],
      ),
    );
  }

  Widget _details() {
    final canSend = _reply.text.trim().isNotEmpty;
    final name = _customer.trim().isEmpty ? 'Unknown' : _customer.trim();
    return RefreshIndicator(
      color: AppColors.evaGreen,
      onRefresh: _loadTicketDetails,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(context).padding.bottom + 24),
        children: [
          // 1. Contact Information (the web's left-hand card)
          _PCard(
            children: [
              _h('Contact Information', size: 15),
              Row(children: [
                CircleAvatar(
                  radius: 20,
                  backgroundColor: AppColors.evaGreen50,
                  child: Text(name[0].toUpperCase(), style: AppText.sans(size: 16, weight: FontWeight.w800, color: AppColors.evaGreenDark)),
                ),
                const SizedBox(width: 12),
                Expanded(child: Text(name, style: AppText.sans(size: 15, weight: FontWeight.w800, color: AppColors.ink))),
              ]),
              ProtoKV('Phone', value: _mobile.isEmpty ? 'N/A' : _mobile, last: true),
            ],
          ),
          const SizedBox(height: 12),

          // 2. Ticket Properties
          _PCard(
            children: [
              _h('Ticket Properties', size: 15),
              ProtoKV('Ticket ID', value: widget.id),
              ProtoKV('Priority', valueWidget: ProtoPill(_priority, pal: _tPriorityPal(_priority))),
              ProtoKV('Department', value: _department.isEmpty ? 'N/A' : _department),
              ProtoKV('Agent', value: _agent.isEmpty ? 'N/A' : _agent),
              ProtoKV('Source', value: _source.isEmpty ? 'N/A' : _source),
              ProtoKV('Company', value: _company.isEmpty ? 'N/A' : _company, last: true),
            ],
          ),
          const SizedBox(height: 12),

          // 3. SLA Information
          _slaInformationCard(),
          const SizedBox(height: 12),

          // 4. Description
          _PCard(
            children: [
              _b('Description:'),
              Text(
                _description.isEmpty ? 'N/A' : _description,
                style: AppText.sans(size: 12.5, weight: FontWeight.w500, color: AppColors.ink2, height: 1.4),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Update Status: the web's choices for the current status; picking
          // one asks for the reason first.
          _field(
            'Update Status',
            Container(
              height: 48,
              padding: const EdgeInsets.only(left: 14, right: 10),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppColors.line, width: 1.5),
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  isExpanded: true,
                  icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 20, color: AppColors.ink3),
                  borderRadius: BorderRadius.circular(16),
                  value: null,
                  hint: Text(_status, style: _inputText),
                  items: ticketStatusChoices(_status)
                      .map((s) => DropdownMenuItem(value: s, child: Text(s, style: _inputText)))
                      .toList(),
                  onChanged: (val) {
                    if (val != null) _openChangeStatusDialog(val);
                  },
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),

          // Action buttons (`.grid2` of small primary buttons)
          Row(
            children: [
              Expanded(child: ProtoButton('Add Note', icon: Icons.sticky_note_2_outlined, small: true, onTap: _openAddNoteDialog)),
              const SizedBox(width: 12),
              Expanded(child: ProtoButton('Switch Agent', icon: Icons.group_outlined, small: true, onTap: _openSwitchAgentSheet)),
            ],
          ),
          const SizedBox(height: 12),
          // Access Chat is the one way into the chat, as on the web.
          Row(
            children: [
              Expanded(child: ProtoButton('Access Chat', icon: Icons.chat_bubble_outline_rounded, small: true, onTap: _openAccessChat)),
              const SizedBox(width: 12),
              Expanded(child: ProtoButton('Call', icon: Icons.call_outlined, small: true, onTap: _makeCall)),
            ],
          ),
          const SizedBox(height: 12),

          // Conversation thread (`.tbub`)
          if (_replies.isNotEmpty) ...[
            for (final r in _replies)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Align(
                  alignment: r.agent ? Alignment.centerRight : Alignment.centerLeft,
                  child: FractionallySizedBox(
                    widthFactor: 0.86,
                    alignment: r.agent ? Alignment.centerRight : Alignment.centerLeft,
                    child: Align(
                      alignment: r.agent ? Alignment.centerRight : Alignment.centerLeft,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: r.agent ? AppColors.evaGreen50 : Colors.white,
                          border: r.agent ? null : Border.all(color: AppColors.line2),
                          borderRadius: BorderRadius.only(
                            topLeft: const Radius.circular(16),
                            topRight: const Radius.circular(16),
                            bottomLeft: Radius.circular(r.agent ? 16 : 4),
                            bottomRight: Radius.circular(r.agent ? 4 : 16),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          spacing: 4,
                          children: [
                            Text(
                              r.agent ? 'Agent' : name,
                              style: AppText.sans(size: 11, weight: FontWeight.w800, color: AppColors.ink3),
                            ),
                            Text(r.text, style: AppText.sans(size: 13, weight: FontWeight.w500, color: AppColors.ink, height: 1.45)),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            const SizedBox(height: 4),
          ],

          // Add Reply
          _PCard(
            children: [
              _b('Add Reply'),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ProtoButton.outline('Quick Replies', icon: Icons.bolt_rounded, small: true, onTap: _showQuickRepliesMenu),
                  ProtoButton.outline('Video Notes', icon: Icons.videocam_outlined, small: true, onTap: _showVideoNotesMenu),
                ],
              ),
              TextField(
                controller: _reply,
                minLines: 3,
                maxLines: 4,
                style: _inputText,
                onChanged: (_) => setState(() {}),
                decoration: _inputDeco('Type your reply here...'),
              ),
              if (_selectedVideoNote != null) _selectedVideoNoteCard(),
              Opacity(
                opacity: canSend ? 1 : 0.6,
                child: ProtoButton(
                  'Send Reply',
                  icon: Icons.send_outlined,
                  block: true,
                  onTap: () async {
                    final text = _reply.text.trim();
                    if (text.isEmpty) return;
                    final videoNote = _selectedVideoNote;
                    final mongoId = _ticketData?['_id']?.toString();
                    final repo = AppScope.of(context).ticketing;
                    setState(() {
                      _replies.add((agent: true, text: text));
                      _reply.clear();
                      _selectedVideoNote = null;
                    });
                    try {
                      await repo.sendTicketReply(widget.id, text, videoNote: videoNote, mongoId: mongoId);
                      if (mounted) _snack('Reply sent successfully!');
                    } catch (_) {
                      if (mounted) _snack('Failed to send reply', isError: true);
                    }
                  },
                ),
              ),
            ],
          ),

          // Customer Feedback Card — only shown if feedback data exists
          if (_ticketFeedback != null) ...[
            const SizedBox(height: 12),
            Builder(builder: (_) {
              final fb = _ticketFeedback!;
              final responseData = (fb['response'] is Map)
                  ? (fb['response'] as Map).cast<String, dynamic>()
                  : <String, dynamic>{};
              // Extract rating from response fields
              final ratingEntry = responseData.entries.where((e) =>
                e.key.toLowerCase().contains('rating') || e.key.toLowerCase().contains('star')).firstOrNull;
              final ratingVal = int.tryParse(ratingEntry?.value?.toString() ?? '') ?? 0;
              final respondedAt = _ticketFmtDate((fb['responsedTime'] ?? fb['createdAt'] ?? '').toString());

              return _PCard(
                children: [
                  Row(
                    children: [
                      Expanded(child: _b('Customer Feedback')),
                      if (respondedAt.isNotEmpty) _t3(respondedAt),
                    ],
                  ),
                  if (ratingVal > 0) ...[
                    _stars(ratingVal, size: 18),
                    Text('$ratingVal / 5', style: AppText.sans(size: 14, weight: FontWeight.w800, color: AppColors.ink)),
                  ],
                  _ticketFeedbackFields(responseData),
                ],
              );
            }),
          ],
        ],
      ),
    );
  }

  /// SLA Information, as on the web: the policy of the ticket's department,
  /// a live countdown to the due date (Days, Hours, Mins, Secs, ticking each
  /// second) with a progress bar, and the first-response state.
  Widget _slaInformationCard() {
    final ticket = {...?_ticketData, 'status': _status, 'department_field': _department};
    final policy = slaPolicyForDepartment(_slaPolicies, _department);
    final tr = ticket['slaTracking'] is Map ? (ticket['slaTracking'] as Map).cast<String, dynamic>() : const <String, dynamic>{};
    final now = DateTime.now();
    final done = isTicketComplete(_status) || _status.toLowerCase() == 'closed';
    final paused = tr['isTimerPaused'] == true && tr['remainingBalanceTime'] != null;
    final remaining = slaRemaining(ticket, policy, now);
    final resolution = slaResolutionDuration(ticket, policy);
    final dueAt = DateTime.tryParse('${ticket['dueDate'] ?? ''}')?.toLocal();
    final fr = firstResponseState(ticket, policy, _activityLogs, now);

    String two(int n) => n.toString().padLeft(2, '0');
    String enIn(DateTime d) {
      const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
      final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
      return '${two(d.day)} ${months[d.month - 1]} ${d.year}, ${two(h)}:${two(d.minute)} ${d.hour < 12 ? 'am' : 'pm'}';
    }

    const red = (Color(0xFFFDECEC), Color(0xFFC62828));
    const amber = (Color(0xFFFBF1D8), Color(0xFF8A5A00));
    const green = (Color(0xFFF1FBE7), Color(0xFF2E7D16));
    const blue = (Color(0xFFE5EEFD), Color(0xFF1D4FB8));

    Widget clock(Duration left, (Color, Color) pal, {bool secs = true}) {
      final c = slaClock(left);
      Widget box(String v, String l) => Expanded(
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 8),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10), border: Border.all(color: pal.$2.withValues(alpha: 0.25))),
              child: Column(children: [
                Text(v, style: AppText.sans(size: 18, weight: FontWeight.w800, color: pal.$2)),
                Text(l, style: AppText.sans(size: 10.5, weight: FontWeight.w600, color: AppColors.ink3)),
              ]),
            ),
          );
      return Row(spacing: 6, children: [
        box(c.days, 'Days'),
        box(c.hours, 'Hours'),
        box(c.mins, 'Mins'),
        if (secs) box(c.secs, 'Secs'),
      ]);
    }

    Widget banner((Color, Color) pal, List<Widget> children) => Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: pal.$1, borderRadius: BorderRadius.circular(14)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 6, children: children),
        );
    Text line(String s, (Color, Color) pal, {bool bold = false}) =>
        Text(s, style: AppText.sans(size: bold ? 13 : 12, weight: bold ? FontWeight.w800 : FontWeight.w500, color: pal.$2, letterSpacing: bold ? 0.3 : 0));

    final Widget timer;
    if (done) {
      final breached = tr['slaBreached'] == true;
      final over = Duration(milliseconds: (num.tryParse('${tr['breachAmount'] ?? 0}') ?? 0).toInt());
      final completed = DateTime.tryParse('${ticket['completedDate'] ?? ''}')?.toLocal();
      timer = banner(breached ? red : green, [
        line(breached ? 'SLA BREACHED !' : 'Ticket Resolved - SLA Met !', breached ? red : green, bold: true),
        line(breached ? 'Ticket completed after SLA deadline' : 'Status: $_status', breached ? red : green),
        if (breached) line('Overdue by: ${over.inHours}h ${over.inMinutes % 60}m', red),
        if (completed != null) line('Completed: ${enIn(completed)}', breached ? red : green),
      ]);
    } else if (paused) {
      timer = banner(amber, [
        line('⏸️ Timer Paused', amber, bold: true),
        line('Awaiting Customer Response', amber),
        clock(remaining ?? Duration.zero, amber, secs: false),
        line('⏳ Time will resume when work continues', amber),
      ]);
    } else if (remaining == null) {
      timer = banner(blue, [line('SLA timer not available for this ticket', blue)]);
    } else if (remaining <= Duration.zero) {
      timer = banner(red, [
        line('SLA BREACHED !', red, bold: true),
        line('Immediate escalation required', red),
        line('Due date exceeded - Please complete urgently', red),
      ]);
    } else if (_status == 'Reopened') {
      timer = banner(blue, [
        clock(remaining, blue),
        line('🔄 TICKET REOPENED - FRESH SLA TIMER STARTED', blue, bold: true),
        if (dueAt != null) line('Due: ${enIn(dueAt)}', blue),
      ]);
    } else {
      final share = resolution == null || resolution.inMilliseconds <= 0
          ? 1.0
          : (remaining.inMilliseconds / resolution.inMilliseconds).clamp(0.0, 1.0);
      final pal = share <= 0.10 ? red : (share <= 0.30 ? amber : green);
      final caption = share <= 0.10
          ? '🚨 URGENT - Immediate Action Required'
          : (share <= 0.30 ? '⚡ Action Required Soon' : '✓ Within SLA Target');
      timer = banner(pal, [
        clock(remaining, pal),
        ClipRRect(
          borderRadius: BorderRadius.circular(99),
          child: LinearProgressIndicator(value: share, minHeight: 6, color: pal.$2, backgroundColor: Colors.white),
        ),
        line(caption, pal, bold: true),
        if (dueAt != null) line('Due: ${enIn(dueAt)}', pal),
      ]);
    }

    // The web's first-response box: a blue countdown (Hours only when an
    // hour or more is left), "Great Job !" once answered in time, or
    // "You Missed It!" when the time ran out.
    const frBlue = Color(0xFF1890FF);
    const frBorder = Color(0xFF91D5FF);
    Widget frCentered(Color bg, Color border, List<Widget> children) => Container(
          key: const ValueKey('first-response-box'),
          width: double.infinity,
          margin: const EdgeInsets.only(top: 6),
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 10),
          decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12), border: Border.all(color: border, width: 2)),
          child: Column(mainAxisSize: MainAxisSize.min, children: children),
        );
    Widget frUnit(String value, String label) => Expanded(
          child: Container(
            padding: const EdgeInsets.fromLTRB(4, 10, 4, 8),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: frBorder),
              boxShadow: const [BoxShadow(color: Color(0x14000000), blurRadius: 8, offset: Offset(0, 2))],
            ),
            child: Column(children: [
              Text(value, style: const TextStyle(fontFamily: 'monospace', fontSize: 22, fontWeight: FontWeight.bold, color: frBlue, height: 1)),
              const SizedBox(height: 4),
              Text(label.toUpperCase(), style: AppText.sans(size: 9, weight: FontWeight.w600, color: const Color(0xFF8C8C8C), letterSpacing: 0.5)),
            ]),
          ),
        );
    final Widget? frBox = fr == null
        ? null
        : switch (fr.status) {
            'achieved' => frCentered(const Color(0xFFF6FFED), const Color(0xFFF6FFED), [
                const Icon(Icons.star_rounded, size: 40, color: Color(0xFFFFC107)),
                const SizedBox(height: 4),
                Text('Great Job !', style: AppText.sans(size: 13, weight: FontWeight.w700, color: AppColors.evaGreen)),
                const SizedBox(height: 2),
                Text('First response within SLA target', textAlign: TextAlign.center, style: AppText.sans(size: 12, weight: FontWeight.w600, color: AppColors.evaGreen)),
              ]),
            'missed' => frCentered(const Color(0xFFFFF2F0), const Color(0xFFFFCCC7), [
                const Icon(Icons.error_outline_rounded, size: 40, color: Color(0xFFFF4D4F)),
                const SizedBox(height: 4),
                Text('You Missed It!', style: AppText.sans(size: 16, weight: FontWeight.w700, color: const Color(0xFFFF4D4F))),
                const SizedBox(height: 2),
                Text('First response time exceeded!', textAlign: TextAlign.center, style: AppText.sans(size: 12, weight: FontWeight.w600, color: const Color(0xFFFF4D4F))),
              ]),
            _ => Builder(builder: (_) {
                final left = fr.remaining ?? Duration.zero;
                return frCentered(const Color(0xFFE6F7FF), frBorder, [
                  Text(
                    _status == 'Reopened' ? '⏱️ First Response Timer (Reopened)' : '⏱️ First Response timer',
                    textAlign: TextAlign.center,
                    style: AppText.sans(size: 14, weight: FontWeight.w600, color: frBlue),
                  ),
                  const SizedBox(height: 8),
                  Row(spacing: 8, children: [
                    if (left.inSeconds >= 3600) frUnit(two(left.inHours), 'Hours'),
                    frUnit(two(left.inMinutes % 60), 'Mins'),
                    frUnit(two(left.inSeconds % 60), 'Secs'),
                  ]),
                ]);
              }),
          };

    return _PCard(
      children: [
        _h('SLA Information', size: 15),
        if (policy == null)
          _t3('No SLA policy found for department: ${_department.isEmpty ? 'N/A' : _department}')
        else
          _t3('Policy: ${(policy['name'] ?? policy['policyName'] ?? '').toString()}'),
        timer,
        ProtoKV('Resolution Target', value: slaTargetText(ticket, policy, firstResponse: false) ?? 'Not Set'),
        ProtoKV('First Response', value: fr?.target ?? slaTargetText(ticket, policy, firstResponse: true) ?? 'Not Set', last: frBox == null),
        ?frBox,
      ],
    );
  }

  /// Notes live in the Ticket Notes tab, as on the web.
  void _openAddNoteDialog() => setState(() => _tab = 1);

  /// Download Logs, as on the web: the ticket's activity logs as a .txt file
  /// in Downloads.
  Future<void> _downloadLogs() async {
    try {
      final ticket = {
        ...?_ticketData,
        'ticketId': _ticketData?['ticketId'] ?? widget.id,
        'subject': _subject,
        'customerName': _customer,
        'status': _status,
      };
      final text = ticketActivityLogText(ticket, _activityLogs);
      final saved = await saveBytesToDownloads(utf8.encode(text), ticketActivityLogFileName('${ticket['ticketId']}', DateTime.now()));
      _snack('Activity logs downloaded successfully! Saved to ${saved.place}');
    } catch (_) {
      _snack('Failed to download activity logs', isError: true);
    }
  }

  /// "Change Status": the new status (the web's choices) and a required
  /// reason, then PATCH /tickets/{_id}/status.
  void _openChangeStatusDialog(String picked) {
    final choices = isTicketComplete(_status) ? const ['Reopened'] : const ['In Progress', 'Awaiting Customer Response', 'Complete'];
    var status = choices.contains(picked) ? picked : choices.first;
    final reasonCtrl = TextEditingController();
    String? error;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => _ProtoSheet(
          title: 'Change Status',
          children: [
            _field(
              'New Status:',
              Container(
                height: 48,
                padding: const EdgeInsets.only(left: 14, right: 10),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: AppColors.line, width: 1.5)),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    isExpanded: true,
                    value: status,
                    borderRadius: BorderRadius.circular(16),
                    icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 20, color: AppColors.ink3),
                    items: [for (final s in choices) DropdownMenuItem(value: s, child: Text(s, style: _inputText))],
                    onChanged: (v) => setD(() => status = v ?? status),
                  ),
                ),
              ),
            ),
            _field(
              'Reason for Change:',
              TextField(
                controller: reasonCtrl,
                minLines: 3,
                maxLines: 4,
                style: _inputText,
                onChanged: (_) => setD(() => error = null),
                decoration: _inputDeco('Enter the reason for this change'),
              ),
              required: true,
              starAfter: true,
            ),
            if (error != null) Text(error!, style: AppText.sans(size: 12, weight: FontWeight.w600, color: AppColors.danger)),
            ProtoButton(
              'Update Status',
              block: true,
              onTap: () {
                final reason = reasonCtrl.text.trim();
                if (reason.isEmpty) {
                  setD(() => error = 'Please provide a reason for status change');
                  return;
                }
                Navigator.of(ctx).pop();
                _updateTicketStatusBackend(status, reason);
              },
            ),
            ProtoButton.soft('Cancel', block: true, onTap: () => Navigator.of(ctx).pop()),
          ],
        ),
      ),
    );
  }

  /// "Switch Agent for Ticket": a department first (those with an active SLA
  /// policy), then an agent of that department, as on the web.
  void _openSwitchAgentSheet() {
    if (isTicketComplete(_status) || _status.toLowerCase() == 'closed') {
      _snack('Completed tickets cannot be reassigned', isError: true);
      return;
    }
    final departments = activeSlaDepartments(_slaPolicies);
    String? dept;
    String? agent;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setD) {
        final agents = dept == null ? const <Map<String, dynamic>>[] : ticketAgentsForDepartment(_availableAgents, dept!);
        Widget select(String hint, List<String> items, String? value, ValueChanged<String?>? onChanged) => Container(
              height: 48,
              padding: const EdgeInsets.only(left: 14, right: 10),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: AppColors.line, width: 1.5)),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  isExpanded: true,
                  value: value,
                  hint: Text(hint, style: _inputText.copyWith(color: AppColors.ink3)),
                  borderRadius: BorderRadius.circular(16),
                  icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 20, color: AppColors.ink3),
                  items: [for (final s in items) DropdownMenuItem(value: s, child: Text(s, style: _inputText))],
                  onChanged: onChanged,
                ),
              ),
            );
        return _ProtoSheet(
          title: 'Switch Agent for Ticket ${widget.id}',
          children: [
            _field(
              'Select Department:',
              select(departments.isEmpty ? 'No departments with active SLA found' : 'Select department', departments, dept,
                  departments.isEmpty ? null : (v) => setD(() { dept = v; agent = null; })),
              required: true,
              starAfter: true,
            ),
            _field(
              'Select Agent:',
              select(dept == null ? 'Select department first' : 'Select agent', agents.map(agentUsername).toList(), agent,
                  dept == null || agents.isEmpty ? null : (v) => setD(() => agent = v)),
              required: true,
              starAfter: true,
            ),
            if (dept != null && agents.isEmpty)
              _t3('⚠️ No agents available for "$dept" department. Make sure agents are assigned to this department in their configuration.'),
            Opacity(
              opacity: dept != null && agent != null ? 1 : 0.5,
              child: ProtoButton(
                'Switch Agent',
                block: true,
                onTap: dept == null || agent == null
                    ? null
                    : () {
                        Navigator.of(ctx).pop();
                        _switchAgentBackend(dept!, agent!);
                      },
              ),
            ),
            ProtoButton.soft('Cancel', block: true, onTap: () => Navigator.of(ctx).pop()),
          ],
        );
      }),
    );
  }

  // ---------------------------------------------------------------------------
  // Tab 1: Ticket Notes
  // ---------------------------------------------------------------------------
  Widget _notesTab() {
    String two(int n) => n.toString().padLeft(2, '0');
    String when(Map<String, dynamic> n) {
      final raw = n['createdAt'] ?? n['timestamp'];
      final d = raw is num ? DateTime.fromMillisecondsSinceEpoch(raw.toInt()) : DateTime.tryParse('${raw ?? ''}');
      if (d == null) return '';
      final l = d.toLocal();
      return '${two(l.day)}/${two(l.month)}/${l.year} ${two(l.hour)}:${two(l.minute)}';
    }

    return ListView(
      padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(context).padding.bottom + 24),
      children: [
        _PCard(
          children: [
            _h('Ticket Notes', size: 15),
            _TicketNoteComposer(busy: _sendingNote, onSubmit: _addTicketNote),
          ],
        ),
        const SizedBox(height: 12),
        _PCard(
          children: [
            _b('Notes History'),
            if (_notes.isEmpty)
              _t3('No notes added yet')
            else
              for (var i = 0; i < _notes.length; i++)
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  decoration: BoxDecoration(
                    border: i == _notes.length - 1 ? null : const Border(bottom: BorderSide(color: AppColors.line2)),
                  ),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 6, children: [
                    Row(children: [
                      ProtoPill((_notes[i]['type'] ?? 'text').toString().toUpperCase(), pal: ProtoPal.grey),
                      const Spacer(),
                      _t3('${when(_notes[i])}  by ${noteAuthor(_notes[i])}'),
                    ]),
                    _TicketNoteContent(note: _notes[i]),
                  ]),
                ),
          ],
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Tab 2: Send Template
  // ---------------------------------------------------------------------------
  Widget _sendTemplate() {
    final customerMobileDisplay = _mobile.isNotEmpty
        ? formatCleanMobileNumber(_mobile)
        : (_ticketData?['mobileNumber'] ?? _ticketData?['mobile'] ?? _ticketData?['customerMobile'] ?? '').toString();

    final sentList = _sentTemplatesHistory.isNotEmpty
        ? _sentTemplatesHistory
        : (_selectedTemplateName != null
            ? <Map<String, dynamic>>[
                {
                  'id': 'st_1',
                  'mobileNumber': customerMobileDisplay.isEmpty ? '919944446953' : customerMobileDisplay,
                  'ticketStatus': _status,
                  'description': _templateDescController.text.trim().isEmpty ? 'DDD' : _templateDescController.text.trim(),
                  'templateName': _selectedTemplateName ?? 'test_with_three_actions',
                  'date': '21/07/2026 17:30:35',
                }
              ]
            : <Map<String, dynamic>>[]);

    return ListView(
      padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(context).padding.bottom + 24),
      children: [
        _PCard(
          children: [
            _field(
              'Mobile Number',
              _staticInput(customerMobileDisplay.isEmpty ? '919944446953' : customerMobileDisplay),
            ),
            ProtoButton.outline(
              _selectedTemplateName ?? 'Select Template',
              icon: Icons.description_outlined,
              block: true,
              onTap: _showSelectTemplateSheet,
            ),
            _field(
              'Description:',
              TextField(
                controller: _templateDescController,
                minLines: 3,
                maxLines: 5,
                style: _inputText,
                decoration: _inputDeco('Enter description for this template'),
              ),
            ),
            Row(
              children: [
                Expanded(
                  child: ProtoButton.soft(
                    'Reset',
                    onTap: () {
                      setState(() {
                        _selectedTemplateName = null;
                        _selectedTemplateId = null;
                        _templateDescController.clear();
                      });
                      _snack('Form reset');
                    },
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: ProtoButton(
                    'Send Template',
                    onTap: () async {
                      final targetMobile = customerMobileDisplay.isEmpty ? '919944446953' : formatCleanMobileNumber(customerMobileDisplay);
                      final desc = _templateDescController.text.trim();
                      final template = _selectedTemplateName ?? 'test_with_three_actions';
                      final templateId = _selectedTemplateId ?? template;

                      final payload = {
                        'templateId': templateId,
                        'templateName': template,
                        'mobileNumber': targetMobile,
                        'ticketStatus': _status,
                        'description': desc.isEmpty ? 'DDD' : desc,
                        'recipientData': {
                          'name': _customer.isEmpty ? 'Customer' : _customer,
                          'countryCode': '91',
                          'mobile': targetMobile,
                          'ticketId': widget.id,
                        },
                      };

                      try {
                        await AppScope.of(context).ticketing.sendTicketTemplate(widget.id, payload);
                      } catch (_) {
                        try {
                          await AppScope.of(context).leads.sendTemplateMessage(payload);
                        } catch (_) {}
                      }

                      setState(() {
                        _sentTemplatesHistory.insert(0, {
                          'id': 'st_${DateTime.now().millisecondsSinceEpoch}',
                          'mobileNumber': targetMobile,
                          'ticketStatus': _status,
                          'description': desc.isEmpty ? 'DDD' : desc,
                          'templateName': template,
                          'date': '${DateTime.now().day}/${DateTime.now().month}/${DateTime.now().year} ${DateTime.now().hour}:${DateTime.now().minute.toString().padLeft(2, '0')}:${DateTime.now().second.toString().padLeft(2, '0')}',
                        });
                      });

                      _snack('Template "$template" sent to $targetMobile');
                    },
                  ),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 12),

        // Sent Templates History Section
        _b('Sent Templates History'),
        const SizedBox(height: 12),
        if (sentList.isEmpty)
          _t3('No templates sent yet')
        else
          _PCard(
            padding: EdgeInsets.zero,
            children: [
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SizedBox(
                  width: 640,
                  child: _tbl(
                    const ['S.No.', 'Mobile Number', 'Ticket Status', 'Description', 'Template Name', 'Date', 'Action'],
                    [
                      for (final entry in sentList.asMap().entries)
                        [
                          _td('${entry.key + 1}'),
                          _td((entry.value['mobileNumber'] ?? customerMobileDisplay).toString()),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: ProtoPill((entry.value['ticketStatus'] ?? _status).toString(), pal: _tStatusPal((entry.value['ticketStatus'] ?? _status).toString())),
                          ),
                          _td((entry.value['description'] ?? '').toString()),
                          Text((entry.value['templateName'] ?? 'template').toString(), style: _mono(11)),
                          _td((entry.value['date'] ?? '21/07/2026 17:30:35').toString()),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: _IBtn(
                              Icons.delete_outline_rounded,
                              color: AppColors.danger,
                              tooltip: 'Delete',
                              onTap: () async {
                                final idx = entry.key;
                                final item = entry.value;
                                try {
                                  await AppScope.of(context).ticketing.deleteSentTemplate(widget.id, (item['id'] ?? '').toString());
                                } catch (_) {}
                                setState(() {
                                  _sentTemplatesHistory.removeAt(idx);
                                });
                                _snack('Template record deleted');
                              },
                            ),
                          ),
                        ],
                    ],
                    widths: const {
                      0: FixedColumnWidth(44),
                      1: FixedColumnWidth(104),
                      2: FixedColumnWidth(110),
                      3: FlexColumnWidth(),
                      4: FixedColumnWidth(120),
                      5: FixedColumnWidth(90),
                      6: FixedColumnWidth(56),
                    },
                  ),
                ),
              ),
            ],
          ),
      ],
    );
  }

  /// The web's template picker: Marketing / Utility / Authentication tabs,
  /// All / Text / Image / File / Video filters and a name search.
  void _showSelectTemplateSheet() async {
    List<TemplateDto> templates = [];
    try {
      templates = await AppScope.of(context).compose.fetchApprovedTemplates();
    } catch (_) {}
    if (!mounted) return;
    // The Free plan hides carousel templates, as on the web.
    if (AppScope.sessionOf(context).planName == 'free') {
      templates = templates.where((t) => !t.isCarousel).toList();
    }

    var tab = kTemplateCategoryTabs.first;
    var media = kTemplateMediaFilters.first;
    final search = TextEditingController();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) => StatefulBuilder(builder: (sheetCtx, setS) {
        final list = ticketTemplatePickerList(templates, tab: tab, media: media, query: search.text);
        IconData iconOf(TemplateDto t) => switch (t.headerType.trim().toLowerCase()) {
              'image' => Icons.image_outlined,
              'video' => Icons.play_arrow_outlined,
              'file' || 'document' => Icons.insert_drive_file_outlined,
              _ => Icons.description_outlined,
            };
        return _ProtoSheet(
          title: 'Select Template',
          children: [
            // Category tabs
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                for (final c in kTemplateCategoryTabs) ...[
                  ProtoChip(label: c, selected: tab == c, onTap: () => setS(() => tab = c)),
                  const SizedBox(width: 8),
                ],
              ]),
            ),
            // Search Template
            TextField(
              controller: search,
              style: _inputText,
              onChanged: (_) => setS(() {}),
              decoration: _inputDeco('Search Template').copyWith(prefixIcon: const Icon(Icons.search_rounded, size: 18, color: AppColors.ink3)),
            ),
            // Media type
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                for (final m in kTemplateMediaFilters) ...[
                  ProtoChip(label: m, selected: media == m, onTap: () => setS(() => media = m)),
                  const SizedBox(width: 8),
                ],
              ]),
            ),
            if (list.isEmpty)
              Padding(padding: const EdgeInsets.symmetric(vertical: 16), child: Center(child: _t3('No Template Available!')))
            else
              for (final t in list)
                _ChooseRow(
                  icon: iconOf(t),
                  label: t.name,
                  sub: t.message.isEmpty ? null : t.message,
                  selected: _selectedTemplateId == t.id,
                  onTap: () {
                    if (!templateSendableFromTicket(t)) {
                      _snack("Carousel/catalog templates can't be sent from this tab yet. Please pick a text, image, video or file template.", isError: true);
                      return;
                    }
                    setState(() {
                      _selectedTemplateName = t.name;
                      _selectedTemplateId = t.id;
                      _templateDescController.text = 'Template: ${t.name} sent to customer for ticket ${widget.id}';
                    });
                    Navigator.of(sheetCtx).pop();
                  },
                ),
          ],
        );
      }),
    );
  }

  // ---------------------------------------------------------------------------
  // Tab 3: Activity Logs
  // ---------------------------------------------------------------------------

  Widget _activity() {
    // As on the web: each log's title, user and time, a dot coloured by its
    // action, and its "View … Details" sections, which open in place.
    const palette = {
      'green': Color(0xFF52C41A),
      'blue': Color(0xFF1677FF),
      'geekblue': Color(0xFF2F54EB),
      'orange': Color(0xFFFA8C16),
      'purple': Color(0xFF722ED1),
      'cyan': Color(0xFF13C2C2),
      'lime': Color(0xFFA0D911),
      'volcano': Color(0xFFFA541C),
      'red': Color(0xFFFF4D4F),
    };
    IconData iconOf(String a) => switch (a) {
          'TICKET_CREATED' => Icons.add_rounded,
          'TICKET_UPDATED' => Icons.edit_outlined,
          'TICKET_VIEWED' => Icons.visibility_outlined,
          'STATUS_CHANGED' => Icons.sync_rounded,
          'PROPERTIES_UPDATED' => Icons.tune_rounded,
          'NOTE_ADDED' => Icons.sticky_note_2_outlined,
          'REPLY_ADDED' || 'EMAIL_REPLY_SENT' => Icons.chat_bubble_outline_rounded,
          'TEMPLATE_SENT' || 'TEMPLATE_DELETED' => Icons.send_outlined,
          _ => Icons.schedule_rounded,
        };

    return ListView(
      padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(context).padding.bottom + 24),
      children: [
        Row(
          children: [
            Expanded(child: _h('Activity Logs')),
            const SizedBox(width: 8),
            ProtoButton.outline('Download Logs', icon: Icons.download_rounded, small: true, onTap: _downloadLogs),
          ],
        ),
        const SizedBox(height: 12),
        if (_activityLogs.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 30),
            child: Center(child: _t3('No activity logs found for this ticket.')),
          ),
        for (var i = 0; i < _activityLogs.length; i++)
          Builder(builder: (_) {
            final m = _activityLogs[i];
            final action = '${m['action'] ?? ''}';
            final color = palette[activityLogColor(action)] ?? AppColors.ink3;
            final when = DateTime.tryParse('${m['timestamp'] ?? m['createdAt'] ?? ''}');
            final isLast = i == _activityLogs.length - 1;
            return IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Column(children: [
                    Container(
                      width: 22,
                      height: 22,
                      margin: const EdgeInsets.only(top: 2),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(color: Colors.white, shape: BoxShape.circle, border: Border.all(color: color, width: 1.5)),
                      child: Icon(iconOf(action), size: 13, color: color),
                    ),
                    if (!isLast) Expanded(child: Container(width: 2, margin: const EdgeInsets.symmetric(vertical: 4), color: AppColors.line)),
                  ]),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(activityLogTitle(action), style: AppText.sans(size: 13.5, weight: FontWeight.w800, color: AppColors.ink)),
                          const SizedBox(height: 3),
                          Row(children: [
                            Expanded(child: Text('${m['user'] ?? ''}', style: ProtoText.t3())),
                            const SizedBox(width: 8),
                            Text(when == null ? 'Invalid Date' : webDateTimeText(when), style: ProtoText.t3()),
                          ]),
                          for (final s in activityLogSections(m)) _ActivityLogSectionTile(section: s),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            );
          }),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Tab 4: Ticket History
  // ---------------------------------------------------------------------------
  /// Ticket History's eye: that ticket's own details, on its Ticket Details
  /// tab, as the web's "View Ticket Details" does.
  void _openHistoryTicket(TicketDto t) {
    if (t.id == widget.id) {
      setState(() => _tab = 0);
      return;
    }
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => TicketDetailScreen(id: t.id, subject: t.subject, agent: t.agent, status: t.status, priority: t.priority),
    ));
  }

  Widget _history() {
    // Newest first, as on the web.
    final list = [..._customerTicketHistory]
      ..sort((a, b) => (b.createdAt ?? DateTime(0)).compareTo(a.createdAt ?? DateTime(0)));

    return ListView(
      padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(context).padding.bottom + 24),
      children: [
        Row(
          children: [
            Expanded(child: _h('Ticket History (${list.length} tickets)')),
            const SizedBox(width: 8),
            ProtoButton.outline('Refresh', icon: Icons.refresh_rounded, small: true, onTap: _loadTicketHistory),
          ],
        ),
        const SizedBox(height: 12),
        if (list.isEmpty)
          _t3('No previous tickets found for this customer')
        else
        _PCard(
          padding: EdgeInsets.zero,
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: 800,
                child: _tbl(
                  const ['S.No.', 'Ticket ID', 'Department', 'Status', 'Priority', 'Assigned To', 'Description', 'Actions'],
                  [
                    for (final entry in list.asMap().entries)
                      [
                        _td('${entry.key + 1}'),
                        Text(entry.value.id, style: _mono(11)),
                        _td(entry.value.department.isEmpty ? 'N/A' : entry.value.department),
                        // A status longer than its cell shrinks to fit instead of
                        // running into Priority.
                        Align(
                          alignment: Alignment.centerLeft,
                          child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: ProtoPill(entry.value.status, pal: _tStatusPal(entry.value.status))),
                        ),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: ProtoPill(entry.value.priority, pal: _tPriorityPal(entry.value.priority))),
                        ),
                        _td(entry.value.agent.isEmpty ? 'N/A' : entry.value.agent),
                        _td(entry.value.description.isNotEmpty ? entry.value.description : entry.value.subject),
                        Align(
                          alignment: Alignment.centerLeft,
                          // "View Ticket Details": opens that ticket.
                          child: _IBtn(Icons.visibility_outlined, tooltip: 'View Ticket Details', onTap: () => _openHistoryTicket(entry.value)),
                        ),
                      ],
                  ],
                  widths: const {
                    0: FixedColumnWidth(48),
                    1: FixedColumnWidth(78),
                    2: FixedColumnWidth(96),
                    // Wide enough for "Awaiting Customer Response".
                    3: FixedColumnWidth(190),
                    4: FixedColumnWidth(84),
                    5: FixedColumnWidth(96),
                    6: FlexColumnWidth(),
                    7: FixedColumnWidth(60),
                  },
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        _t3('1-${list.length} of ${list.length} tickets'),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Tab 5: Call Logs
  // ---------------------------------------------------------------------------
  Widget _callLogs() {
    return ListView(
      padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(context).padding.bottom + 24),
      children: [
        ProtoEmptyState(
          icon: Icons.call_outlined,
          title: 'No call logs found for ticket: ${widget.id}',
          subtitle: '(Only showing calls specifically for this ticket)',
          action: ProtoButton('Call Customer', icon: Icons.call_outlined, small: true, onTap: _makeCall),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Ticket Notes: the web's note types (Text, Audio, Image, Video, Document)
// ---------------------------------------------------------------------------

/// "Select Note Type:" and the input for it. Files upload straight away (to
/// /filehandler/upload/chat) and can be removed again before the note is
/// added; switching type with unsaved content asks first.
class _TicketNoteComposer extends StatefulWidget {
  final bool busy;
  final Future<bool> Function(Map<String, dynamic> note) onSubmit;
  const _TicketNoteComposer({required this.busy, required this.onSubmit});

  @override
  State<_TicketNoteComposer> createState() => _TicketNoteComposerState();
}

class _TicketNoteComposerState extends State<_TicketNoteComposer> {
  String _type = 'text';
  final _text = TextEditingController();
  String _audioOption = 'record';
  final AudioRecorder _recorder = AudioRecorder();
  bool _recording = false;
  int _seconds = 0;
  Timer? _timer;
  String? _recordedPath;
  bool _uploading = false;
  bool _saving = false;
  String? _url;
  String? _fileName;
  int? _fileSize;

  bool get _hasContent => _text.text.trim().isNotEmpty || _recordedPath != null || _url != null || _recording;
  String get _typeLabel => '${_type[0].toUpperCase()}${_type.substring(1)}';

  @override
  void dispose() {
    _timer?.cancel();
    _recorder.dispose();
    _text.dispose();
    super.dispose();
  }

  void _clear() {
    _text.clear();
    _recordedPath = null;
    _url = null;
    _fileName = null;
    _fileSize = null;
    _seconds = 0;
  }

  Future<void> _switchType(String type) async {
    if (type == _type) return;
    if (_hasContent) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text('Clear Current Data?', style: AppText.sans(size: 16, weight: FontWeight.w800, color: AppColors.ink)),
          content: Text('You have unsaved content. Switching the note type will clear it. Do you want to continue?',
              style: AppText.sans(size: 13.5, weight: FontWeight.w500, color: AppColors.ink2)),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text('Yes, Clear Data', style: AppText.sans(size: 13.5, weight: FontWeight.w800, color: AppColors.danger)),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }
    if (_recording) await _stopRecording(keep: false);
    if (!mounted) return;
    setState(() {
      _type = type;
      _clear();
    });
  }

  Future<void> _pickFile() async {
    final rule = kTicketNoteFileRules[_type];
    if (rule == null) return;
    final repo = AppScope.of(context).ticketing;
    try {
      final res = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: rule.extensions);
      final f = res?.files.firstOrNull;
      if (f == null || !mounted) return;
      final error = ticketNoteFileError(_type, f.name, f.size);
      if (error != null) {
        appToast(context, error, isError: true);
        return;
      }
      setState(() {
        _uploading = true;
        _fileName = f.name;
        _fileSize = f.size;
        _url = null;
      });
      final bytes = f.bytes ?? await File(f.path!).readAsBytes();
      final url = await repo.uploadNoteFile(bytes, f.name);
      if (!mounted) return;
      setState(() {
        _url = url;
        _uploading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _uploading = false;
        _fileName = null;
        _fileSize = null;
      });
      appToast(context, 'File upload failed. Please try again.', isError: true);
    }
  }

  Future<void> _startRecording() async {
    try {
      if (!await ensureMicPermission(context, _recorder)) return;
      final dir = await getTemporaryDirectory();
      final path = '${dir.path}/audio-note-${DateTime.now().millisecondsSinceEpoch}.m4a';
      await _recorder.start(const RecordConfig(encoder: AudioEncoder.aacLc), path: path);
      if (!mounted) return;
      setState(() {
        _recording = true;
        _seconds = 0;
        _recordedPath = null;
      });
      _timer?.cancel();
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() => _seconds++);
      });
    } catch (_) {
      if (mounted) appToast(context, 'Could not start recording', isError: true);
    }
  }

  Future<void> _stopRecording({bool keep = true}) async {
    _timer?.cancel();
    try {
      final path = await _recorder.stop();
      if (!mounted) return;
      setState(() {
        _recording = false;
        _recordedPath = keep ? path : null;
      });
    } catch (_) {
      if (mounted) setState(() => _recording = false);
    }
  }

  String get _mime {
    final ext = (_fileName ?? '').split('.').last.toLowerCase();
    return '${_type == 'document' ? 'application' : _type}/$ext';
  }

  Future<void> _submit() async {
    Map<String, dynamic> note;
    if (_type == 'text') {
      if (_text.text.trim().isEmpty) {
        appToast(context, 'Please enter a note', isError: true);
        return;
      }
      note = ticketNoteBody('text', text: _text.text);
    } else if (_type == 'audio' && _audioOption == 'record') {
      if (_recordedPath == null) {
        appToast(context, 'Please record audio first', isError: true);
        return;
      }
      final repo = AppScope.of(context).ticketing;
      setState(() => _saving = true);
      try {
        final bytes = await File(_recordedPath!).readAsBytes();
        final url = await repo.uploadNoteFile(bytes, 'audio-note-${DateTime.now().millisecondsSinceEpoch}.m4a');
        note = ticketNoteBody('audio', url: url, recorded: true);
      } catch (_) {
        if (mounted) {
          setState(() => _saving = false);
          appToast(context, 'Audio upload failed. Please try again.', isError: true);
        }
        return;
      }
    } else {
      if (_url == null) {
        appToast(context, 'Please upload a file first', isError: true);
        return;
      }
      note = ticketNoteBody(_type, url: _url, fileName: _fileName, size: _fileSize, mime: _mime);
    }
    setState(() => _saving = true);
    final ok = await widget.onSubmit(note);
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (ok) _clear();
    });
  }

  Widget _uploadZone() {
    final rule = kTicketNoteFileRules[_type]!;
    if (_uploading) {
      return _DropZone(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(color: AppColors.evaGreen, strokeWidth: 2)),
          const SizedBox(height: 6),
          Text('Uploading ${_fileName ?? 'file'}...', style: AppText.sans(size: 12.5, weight: FontWeight.w500, color: AppColors.ink3)),
        ]),
      );
    }
    if (_url != null) {
      return Container(
        padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
        decoration: BoxDecoration(
          color: const Color(0xFFF5FBEE),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.evaGreen, width: 1.5),
        ),
        child: Row(children: [
          const Icon(Icons.insert_drive_file_outlined, color: AppColors.ink, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_fileName ?? 'Uploaded file', maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.sans(size: 12.5, weight: FontWeight.w800, color: AppColors.ink)),
              if (_fileSize != null) _t3('${(_fileSize! / (1024 * 1024)).toStringAsFixed(2)} MB'),
            ]),
          ),
          // Remove the attachment before adding the note.
          _IBtn(Icons.close_rounded, tooltip: 'Remove', onTap: () => setState(() {
            _url = null;
            _fileName = null;
            _fileSize = null;
          })),
        ]),
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _DropZone(
        onTap: _pickFile,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.cloud_upload_outlined, color: AppColors.ink3, size: 22),
          const SizedBox(height: 6),
          Text('Upload $_typeLabel', style: AppText.sans(size: 12.5, weight: FontWeight.w500, color: AppColors.ink3)),
        ]),
      ),
      const SizedBox(height: 6),
      _t3('Accepted: ${rule.extensions.map((e) => e.toUpperCase()).join(', ')} (max ${rule.maxMb}MB)'),
    ]);
  }

  Widget _input() {
    if (_type == 'text') {
      return TextField(
        controller: _text,
        minLines: 3,
        maxLines: 4,
        maxLength: kTicketTextNoteMax,
        style: _inputText,
        onChanged: (_) => setState(() {}),
        decoration: _inputDeco('Add a note about this ticket'),
      );
    }
    if (_type != 'audio') return _uploadZone();
    String mmss(int s) => '${(s ~/ 60).toString().padLeft(2, '0')}:${(s % 60).toString().padLeft(2, '0')}';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 10, children: [
      Wrap(spacing: 8, runSpacing: 8, children: [
        ProtoChip(label: 'Record Audio', icon: Icons.mic_none_rounded, selected: _audioOption == 'record', onTap: _recording ? null : () => setState(() => _audioOption = 'record')),
        ProtoChip(label: 'Upload Audio File', icon: Icons.upload_rounded, selected: _audioOption == 'upload', onTap: _recording ? null : () => setState(() => _audioOption = 'upload')),
      ]),
      if (_audioOption == 'upload')
        _uploadZone()
      else if (_recording)
        Container(
          padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
          decoration: BoxDecoration(color: AppColors.dangerBg, borderRadius: BorderRadius.circular(14)),
          child: Row(children: [
            const Icon(Icons.fiber_manual_record, color: AppColors.danger, size: 14),
            const SizedBox(width: 6),
            Expanded(child: Text('Recording... ${mmss(_seconds)}', style: AppText.sans(size: 12.5, weight: FontWeight.w800, color: AppColors.danger))),
            ProtoButton.danger('Stop Recording', icon: Icons.stop_rounded, small: true, onTap: _stopRecording),
          ]),
        )
      else if (_recordedPath != null)
        Container(
          padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
          decoration: BoxDecoration(
            color: const Color(0xFFF5FBEE),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.evaGreen, width: 1.5),
          ),
          child: Row(children: [
            const Icon(Icons.graphic_eq_rounded, color: AppColors.evaGreen, size: 22),
            const SizedBox(width: 8),
            Expanded(child: Text('Audio recorded (${mmss(_seconds)})', style: AppText.sans(size: 12.5, weight: FontWeight.w800, color: AppColors.ink))),
            _IBtn(Icons.close_rounded, tooltip: 'Remove', onTap: () => setState(() {
              _recordedPath = null;
              _seconds = 0;
            })),
          ]),
        )
      else
        ProtoButton.outline('Start Recording', icon: Icons.mic_none_rounded, block: true, onTap: _startRecording),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final busy = widget.busy || _saving || _uploading;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 12, children: [
      _t3('Select Note Type:'),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final t in kTicketNoteTypes)
          ProtoChip(label: '${t[0].toUpperCase()}${t.substring(1)}', selected: _type == t, onTap: () => _switchType(t)),
      ]),
      _input(),
      ProtoButton(
        busy ? 'Adding Note...' : 'Add $_typeLabel Note',
        block: true,
        busy: busy,
        onTap: busy || _recording ? null : _submit,
      ),
    ]);
  }
}

/// A note in Notes History, drawn by type as on the web: text, an audio
/// player, image thumbnails, videos and document cards.
class _TicketNoteContent extends StatefulWidget {
  final Map<String, dynamic> note;
  const _TicketNoteContent({required this.note});

  @override
  State<_TicketNoteContent> createState() => _TicketNoteContentState();
}

class _TicketNoteContentState extends State<_TicketNoteContent> {
  AudioPlayer? _player;
  bool _playing = false;

  @override
  void dispose() {
    _player?.dispose();
    super.dispose();
  }

  List<Map<String, dynamic>> get _media => [
        for (final m in (widget.note['mediaData'] is List ? widget.note['mediaData'] as List : const []))
          if (m is Map) m.cast<String, dynamic>(),
      ];

  Future<void> _toggleAudio(String url) async {
    try {
      if (_playing) {
        await _player?.pause();
        if (mounted) setState(() => _playing = false);
        return;
      }
      if (_player == null) {
        _player = AudioPlayer();
        _player!.onPlayerComplete.listen((_) {
          if (mounted) setState(() => _playing = false);
        });
      }
      await _player!.play(UrlSource(url));
      if (mounted) setState(() => _playing = true);
    } catch (_) {
      if (mounted) appToast(context, 'Could not play this audio', isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final n = widget.note;
    final type = (n['type'] ?? 'text').toString().toLowerCase();
    final media = _media;
    switch (type) {
      case 'audio':
        final url = (n['audioData'] ?? (media.isNotEmpty ? media.first['url'] : null) ?? '').toString();
        return Row(children: [
          ProtoButton.outline(
            _playing ? 'Pause Audio' : 'Play Audio',
            icon: _playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
            small: true,
            onTap: url.isEmpty ? null : () => _toggleAudio(url),
          ),
          const SizedBox(width: 8),
          ProtoPill(n['audioSource'] == 'record' ? 'Recorded' : 'Uploaded', pal: ProtoPal.grey),
        ]);
      case 'image':
        return Wrap(spacing: 8, runSpacing: 8, children: [
          for (final m in media)
            GestureDetector(
              onTap: () => openMedia(context, '${m['url'] ?? ''}', kind: MediaKind.image, fileName: '${m['name'] ?? ''}'),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.network('${m['url'] ?? ''}', width: 100, height: 75, fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => Container(width: 100, height: 75, color: AppColors.surface2, child: const Icon(Icons.broken_image_outlined, color: AppColors.ink3))),
              ),
            ),
        ]);
      case 'video':
        return Wrap(spacing: 8, runSpacing: 8, children: [
          for (final m in media)
            GestureDetector(
              onTap: () => openMedia(context, '${m['url'] ?? ''}', kind: MediaKind.video, fileName: '${m['name'] ?? ''}'),
              child: Container(
                width: 200,
                height: 112,
                decoration: BoxDecoration(color: AppColors.ink, borderRadius: BorderRadius.circular(10)),
                child: Stack(alignment: Alignment.center, children: [
                  const Icon(Icons.play_circle_fill_rounded, color: Colors.white, size: 38),
                  Positioned(
                    left: 8,
                    right: 8,
                    bottom: 6,
                    child: Text('${m['name'] ?? 'Video'}', maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.sans(size: 11, weight: FontWeight.w600, color: Colors.white)),
                  ),
                ]),
              ),
            ),
        ]);
      case 'document':
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 6, children: [
          for (final m in media)
            Container(
              padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
              decoration: BoxDecoration(color: AppColors.surface2, borderRadius: BorderRadius.circular(12)),
              child: Row(children: [
                const Icon(Icons.description_outlined, size: 20, color: AppColors.ink2),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${m['name'] ?? 'Document'}', maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: AppColors.ink)),
                    if (m['size'] is num) _t3('${((m['size'] as num) / (1024 * 1024)).toStringAsFixed(2)} MB'),
                  ]),
                ),
                TextButton(
                  onPressed: () => downloadMedia(context, '${m['url'] ?? ''}', fileName: '${m['name'] ?? ''}'),
                  child: Text('Download', style: AppText.sans(size: 12.5, weight: FontWeight.w800, color: AppColors.evaGreenDark)),
                ),
              ]),
            ),
        ]);
      default:
        return Text(
          (n['content'] ?? n['text'] ?? n['note'] ?? '').toString(),
          style: AppText.sans(size: 13, weight: FontWeight.w500, color: AppColors.ink, height: 1.4),
        );
    }
  }
}

/// One "View … Details" line of an activity log: tap to open or close its
/// table or label/value lines, as the web's collapse does.
class _ActivityLogSectionTile extends StatefulWidget {
  final ActivityLogSection section;
  const _ActivityLogSectionTile({required this.section});

  @override
  State<_ActivityLogSectionTile> createState() => _ActivityLogSectionTileState();
}

class _ActivityLogSectionTileState extends State<_ActivityLogSectionTile> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final s = widget.section;
    final cell = AppText.sans(size: 12, weight: FontWeight.w500, color: AppColors.ink2);
    final head = AppText.sans(size: 12, weight: FontWeight.w800, color: AppColors.ink);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          onTap: () => setState(() => _open = !_open),
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 7),
            child: Row(children: [
              AnimatedRotation(
                turns: _open ? 0.25 : 0,
                duration: const Duration(milliseconds: 180),
                child: const Icon(Icons.chevron_right_rounded, size: 18, color: AppColors.ink2),
              ),
              const SizedBox(width: 6),
              Flexible(child: Text(s.label, style: AppText.sans(size: 12.5, weight: FontWeight.w600, color: AppColors.ink))),
            ]),
          ),
        ),
        if (_open)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(left: 6, bottom: 4),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: AppColors.surface2, borderRadius: BorderRadius.circular(10), border: Border.all(color: AppColors.line2)),
            child: s.tableHead != null
                ? SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Table(
                      defaultColumnWidth: const IntrinsicColumnWidth(),
                      border: TableBorder(horizontalInside: BorderSide(color: AppColors.line2)),
                      children: [
                        TableRow(children: [for (final h in s.tableHead!) Padding(padding: const EdgeInsets.fromLTRB(0, 4, 16, 6), child: Text(h, style: head))]),
                        for (final r in s.rows)
                          TableRow(children: [for (final c in r) Padding(padding: const EdgeInsets.fromLTRB(0, 6, 16, 6), child: Text(c, style: cell))]),
                      ],
                    ),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final r in s.rows)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: Text.rich(TextSpan(children: [
                            TextSpan(text: r[0], style: head),
                            if (r.length > 1 && r[1].isNotEmpty) TextSpan(text: ' ${r[1]}', style: cell),
                          ])),
                        ),
                    ],
                  ),
          ),
      ],
    );
  }
}

/// The web's Reschedule History rows from the appointment's
/// `rescheduleHistory`: (description, DD/MM/YYYY, hh:mm am).
List<(String, String, String)> rescheduleHistoryRows(Object? raw) {
  if (raw is! List) return const [];
  String two(int n) => n.toString().padLeft(2, '0');
  final out = <(String, String, String)>[];
  for (final e in raw) {
    if (e is! Map) continue;
    final desc = (e['description'] ?? e['reason'] ?? '').toString().trim();
    final ts = (e['timestamp'] ?? e['updatedAt'] ?? e['createdAt'] ?? '').toString().trim();
    final d = DateTime.tryParse(ts)?.toLocal();
    var date = '-', time = '-';
    if (d != null) {
      date = '${two(d.day)}/${two(d.month)}/${d.year}';
      final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
      time = '${two(h)}:${two(d.minute)} ${d.hour < 12 ? 'am' : 'pm'}';
    }
    out.add((desc.isEmpty ? '-' : desc, date, time));
  }
  return out;
}

/// `DD/MM/YYYY hh:mm AM`, as the web shows appointment times
/// (for example 18/12/2026 01:20 PM).
String appointmentDateTime12h(DateTime d) {
  String two(int n) => n.toString().padLeft(2, '0');
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  return '${two(d.day)}/${two(d.month)}/${d.year} ${two(h)}:${two(d.minute)} ${d.hour < 12 ? 'AM' : 'PM'}';
}
