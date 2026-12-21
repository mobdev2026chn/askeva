import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api/app_scope.dart';
import '../api/compose_retrigger.dart';
import '../api/dto.dart';
import '../shell/app_nav.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import '../widgets/common.dart';
import '../widgets/dashboard_sheets.dart' show showAppSheet, appToast, showAddFundSheet;
import '../widgets/leads_extra.dart' show formSelect;
import '../widgets/proto_ui.dart';
import '../widgets/skeleton.dart';
import 'dashboard_screen.dart' show kWalletBalance;

/// Schedule timezones (label, IANA zone). The backend stores the IANA zone in
/// `scheduleData.timeZone`; the label is just for display. India first to match
/// the web default.
const _timezones = <(String, String)>[
  ('(GMT+5:30) India Standard Time', 'Asia/Kolkata'),
  ('(GMT+4:00) Gulf Standard Time', 'Asia/Dubai'),
  ('(GMT+8:00) Singapore Time', 'Asia/Singapore'),
  ('(GMT+0:00) Coordinated Universal Time', 'UTC'),
  ('(GMT+0:00) Greenwich Mean Time', 'Europe/London'),
  ('(GMT+1:00) Central European Time', 'Europe/Paris'),
  ('(GMT+5:00) Pakistan Standard Time', 'Asia/Karachi'),
  ('(GMT+6:00) Bangladesh Standard Time', 'Asia/Dhaka'),
  ('(GMT+7:00) Indochina Time', 'Asia/Bangkok'),
  ('(GMT+9:00) Japan Standard Time', 'Asia/Tokyo'),
  ('(GMT+10:00) Australian Eastern Time', 'Australia/Sydney'),
  ('(GMT+3:00) East Africa Time', 'Africa/Nairobi'),
  ('(GMT+2:00) South Africa Standard Time', 'Africa/Johannesburg'),
  ('(GMT-5:00) Eastern Time (US & Canada)', 'America/New_York'),
  ('(GMT-6:00) Central Time (US & Canada)', 'America/Chicago'),
  ('(GMT-7:00) Mountain Time (US & Canada)', 'America/Denver'),
  ('(GMT-8:00) Pacific Time (US & Canada)', 'America/Los_Angeles'),
];

/// One-shot hand-off from Reports › Trigger: set it just before navigating to
/// Compose Message; the screen takes and clears it when it opens.
ComposeRetrigger? kComposeRetrigger;

/// Compose Message (`Single MSG / Group / CSV`) wired to the live broadcast
/// API — mirrors my.askeva.io's Compose page (askeva-react Compose/index.jsx).
class ComposeScreen extends StatefulWidget {
  const ComposeScreen({super.key});
  @override
  State<ComposeScreen> createState() => _ComposeScreenState();
}

class _ComposeScreenState extends State<ComposeScreen> {
  int _tab = 0; // 0 Single, 1 Group, 2 CSV

  /// Re-trigger mode (from Reports › Trigger): the template goes to these
  /// contacts again, so the number fields are hidden, as on the web.
  ComposeRetrigger? _retrigger;

  @override
  void initState() {
    super.initState();
    _retrigger = kComposeRetrigger;
    kComposeRetrigger = null;
  }
  final _mobile = TextEditingController();
  final _campaign = TextEditingController(text: 'CAMP-${DateTime.now().millisecondsSinceEpoch % 100000}');

  // Reference data loaded from the backend.
  bool _loading = true;
  List<CountryDto> _countries = const [];
  List<TemplateDto> _templates = const [];
  List<String> _groupOptions = const [];
  List<String> _attributes = const [];

  // Selection state.
  String? _cc; // selected dial code, e.g. "91"
  TemplateDto? _template;
  final Map<String, String> _vars = {}; // template variable -> value / attribute / column
  final List<String> _groups = []; // selected contact-group names

  // Header media (image/video/file templates).
  String? _mediaUrl;
  String? _mediaName;
  bool _uploadingMedia = false;

  // CTA URL Dynamic — the fill-in value for a template's URL button whose
  // link ends in a variable placeholder (e.g. https://askeva.io/{{1}}).
  final _ctaUrl = TextEditingController();

  /// True when the current template has a URL call-to-action button whose
  /// value contains a `{{n}}` placeholder — mirrors the web app's "CTA URL
  /// Dynamic" field, which only appears for that kind of button.
  bool get _hasDynamicCtaUrl => _ctaUrlFieldKey != null;

  /// The exact body key the backend expects for the CTA URL fill-in value —
  /// confirmed from the web app's source: `{{1}}_action_${actionIndex}`,
  /// merged into the same variables object as the template's own `{{n}}`
  /// body placeholders (not a separate top-level field).
  String? get _ctaUrlFieldKey {
    final t = _template;
    if (t == null) return null;
    for (var i = 0; i < t.actions.length; i++) {
      final a = t.actions[i];
      final type = (a['type'] ?? a['actionType'] ?? '').toString().toLowerCase();
      final url = (a['url'] ?? a['value'] ?? '').toString();
      if (type == 'url' && url.contains('{{1}}')) return '{{1}}_action_$i';
    }
    return null;
  }

  // CSV tab.
  String? _csvUrl;
  String? _csvName;
  List<String> _csvCols = const [];
  String? _csvCcCol;
  String? _csvMobileCol;
  bool _uploadingCsv = false;

  bool _sending = false;

  // Schedule ("Send Now" by default).
  bool _scheduled = false;
  DateTime? _scheduleAt;
  String _tzZone = 'Asia/Kolkata';
  String _tzLabel = _timezones.first.$1;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loading) _loadAll();
  }

  @override
  void dispose() {
    _mobile.dispose();
    _campaign.dispose();
    _ctaUrl.dispose();
    super.dispose();
  }

  Future<void> _loadAll() async {
    final repo = AppScope.of(context).compose;
    // Best-effort: a single failing endpoint shouldn't blank the whole screen.
    final countries = await repo.fetchCountries().catchError((_) => <CountryDto>[]);
    final templates = await repo.fetchApprovedTemplates().catchError((_) => <TemplateDto>[]);
    final groups = await repo.fetchContactGroups().catchError((_) => <String>[]);
    final attrs = await repo.fetchUserAttributes().catchError((_) => <String>[]);
    if (!mounted) return;
    setState(() {
      _countries = countries;
      _templates = templates;
      _groupOptions = groups;
      _attributes = attrs;
      if (_cc == null && countries.isNotEmpty) {
        final hasIndia = countries.any((c) => c.dialCode == '91');
        _cc = hasIndia ? '91' : countries.first.dialCode;
      }
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final nav = AppNav.of(context);
    return GreenHeaderScaffold(
      title: 'Compose Message',
      onMenu: nav.openDrawer,
      sheet: _loading
          // The compose form card: number, template and campaign fields, then Send.
          ? const SkeletonView(
              padding: EdgeInsets.fromLTRB(16, 16, 16, 30),
              children: [
                AppCard(padding: EdgeInsets.all(16), child: SkeletonForm(fields: 3, padding: EdgeInsets.zero)),
              ],
            )
          : Column(
              children: [
                AppTabBar(
                  tabs: const ['Single MSG'],
                  selected: _tab,
                  onChanged: (i) => setState(() => _tab = i),
                ),
                const Divider(height: 1, thickness: 1, color: AppColors.line2),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 30),
                    children: [
                      switch (_tab) {
                        0 => _single(),
                        // 1 => _group(), // Hidden per user requirement
                        // 2 => _csv(), // CSV tab hidden per user requirement
                        _ => _single(),
                      }
                    ],
                  ),
                ),
              ],
            ),
    );
  }

  // ---------------- tabs ----------------
  Widget _single() {
    return AppCard(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (_retrigger != null)
          _retriggerBanner(_retrigger!)
        else ...[
          Row(children: [
            SizedBox(width: 115, child: _label('Country Code')),
            const SizedBox(width: 10),
            Expanded(child: _label('Mobile Number')),
          ]),
          Row(children: [
            SizedBox(width: 115, child: _ccPicker()),
            const SizedBox(width: 10),
            Expanded(child: _input(_mobile, 'Enter mobile number', keyboard: TextInputType.phone, maxLength: _getMaxLengthForCountryCode(_cc), formatters: [FilteringTextInputFormatter.digitsOnly])),
          ]),
        ],
        const SizedBox(height: 16),
        _templatePicker(),
        _variableInputs(),
        _mediaUpload(),
        _ctaUrlInput(),
        const SizedBox(height: 16),
        _label('Campaign Name'),
        _campaignField(),
        const SizedBox(height: 16),
        _actions(),
      ]),
    );
  }

  Widget _group() {
    return AppCard(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _label('Select from Contact Groups:'),
        _groupPicker(),
        const SizedBox(height: 16),
        _templatePicker(),
        _variableInputs(),
        _mediaUpload(),
        _ctaUrlInput(),
        const SizedBox(height: 16),
        _label('Campaign Name'),
        _campaignField(),
        const SizedBox(height: 16),
        _actions(),
      ]),
    );
  }

  Widget _csv() {
    return Column(children: [
      AppCard(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            alignment: Alignment.center,
            decoration: BoxDecoration(color: AppColors.evaGreen50, borderRadius: BorderRadius.circular(14)),
            child: Text('Upload CSV only, Max file size : 32 MB', style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: AppColors.evaGreenDark)),
          ),
          const SizedBox(height: 16),
          _label('Choose File'),
          _Dropzone(
            onTap: _uploadingCsv ? null : _pickCsv,
            filled: _csvUrl != null,
            child: _uploadingCsv
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.2, color: AppColors.evaGreen))
                : Column(mainAxisSize: MainAxisSize.min, children: [
                    Icon(_csvUrl != null ? Icons.description_outlined : Icons.file_upload_outlined, size: 22, color: _csvUrl != null ? AppColors.ink : AppColors.ink3),
                    const SizedBox(height: 6),
                    Text(
                      _csvName ?? 'Upload',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.sans(size: 12.5, weight: _csvUrl != null ? FontWeight.w700 : FontWeight.w500, color: _csvUrl != null ? AppColors.ink : AppColors.ink3),
                    ),
                  ]),
          ),
          if (_csvCols.isNotEmpty) ...[
            const SizedBox(height: 16),
            _label('Country Code Column:'),
            formSelect<String>(value: _csvCcCol, placeholder: 'Select column', options: [for (final c in _csvCols) (c, c)], onChanged: (v) => setState(() => _csvCcCol = v)),
            const SizedBox(height: 16),
            _label('Mobile Number Column:'),
            formSelect<String>(value: _csvMobileCol, placeholder: 'Select column', options: [for (final c in _csvCols) (c, c)], onChanged: (v) => setState(() => _csvMobileCol = v)),
          ] else if (_csvUrl != null)
            Padding(padding: const EdgeInsets.only(top: 8), child: Text('No columns detected in this CSV.', style: ProtoText.t3()))
          else
            Padding(padding: const EdgeInsets.only(top: 8), child: Text('Upload a CSV to map the country-code and mobile columns.', style: ProtoText.t3())),
        ]),
      ),
      const SizedBox(height: 12),
      AppCard(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _templatePicker(),
          _variableInputs(),
          _mediaUpload(),
          _ctaUrlInput(),
          const SizedBox(height: 16),
          _label('Campaign Name'),
          _campaignField(),
          const SizedBox(height: 16),
          _actions(),
        ]),
      ),
    ]);
  }

  // ---------------- pickers ----------------
  Widget _ccPicker() => GestureDetector(
        onTap: _pickCountry,
        child: Container(
          height: 48,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: _inputBox,
          child: Row(children: [Expanded(child: Text(_ccLabel(), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.sans(size: 14, weight: FontWeight.w500, color: _cc == null ? AppColors.ink3 : AppColors.ink))), const Icon(Icons.keyboard_arrow_down_rounded, size: 18, color: AppColors.ink3)]),
        ),
      );

  String _ccLabel() {
    if (_cc == null || _cc!.isEmpty) return 'Select';
    return '+$_cc';
  }

  void _pickCountry() {
    if (_countries.isEmpty) return appToast(context, 'Country list unavailable');
    final search = TextEditingController();
    showAppSheet(context, StatefulBuilder(builder: (ctx, setSt) {
      final q = search.text.toLowerCase();
      final list = _countries.where((c) => c.name.toLowerCase().contains(q) || c.dialCode.contains(q)).toList();
      return _sheet(
        ctx,
        title: 'Country Code',
        body: SizedBox(
          height: MediaQuery.of(ctx).size.height * 0.5,
          child: Column(children: [
            _searchBox(search, 'Search country or code', onChanged: (_) => setSt(() {}), autofocus: true),
            const SizedBox(height: 8),
            Expanded(
              child: ListView(
                padding: EdgeInsets.zero,
                children: [
                  for (final c in list)
                    _OptionRow(
                      title: c.name,
                      selected: c.dialCode == _cc,
                      trailing: Text('+${c.dialCode}', style: AppText.sans(size: 12, weight: FontWeight.w700, color: AppColors.ink2)),
                      onTap: () {
                        setState(() {
                          _cc = c.dialCode;
                          final maxLen = _getMaxLengthForCountryCode(_cc);
                          if (maxLen != null && _mobile.text.length > maxLen) {
                            _mobile.text = _mobile.text.substring(0, maxLen);
                          }
                        });
                        Navigator.of(ctx).pop();
                      },
                    ),
                ],
              ),
            ),
          ]),
        ),
      );
    }));
  }

  Widget _groupPicker() {
    final hint = _groups.isEmpty ? 'Please select' : _groups.join(', ');
    return GestureDetector(
      onTap: _pickGroups,
      child: Container(
        height: 48,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: _inputBox,
        child: Row(children: [Expanded(child: Text(hint, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.sans(size: 14, weight: FontWeight.w500, color: _groups.isEmpty ? AppColors.ink3 : AppColors.ink))), const Icon(Icons.keyboard_arrow_down_rounded, size: 18, color: AppColors.ink3)]),
      ),
    );
  }

  void _pickGroups() {
    if (_groupOptions.isEmpty) return appToast(context, 'No contact groups found');
    final searchCtrl = TextEditingController();
    showAppSheet(context, StatefulBuilder(builder: (ctx, setSt) {
      final q = searchCtrl.text.toLowerCase().trim();
      final filteredGroups = q.isEmpty
          ? _groupOptions
          : _groupOptions.where((g) => g.toLowerCase().contains(q)).toList();

      return _sheet(
        ctx,
        title: 'Contact Groups',
        body: SizedBox(
          height: MediaQuery.of(ctx).size.height * 0.55,
          child: Column(
            children: [
              _searchBox(searchCtrl, 'Search contact group...', onChanged: (_) => setSt(() {})),
              const SizedBox(height: 8),
              Expanded(
                child: filteredGroups.isEmpty
                    ? const Center(child: ProtoEmptyState(icon: Icons.search_rounded, title: 'No groups found'))
                    : ListView(
                        padding: EdgeInsets.zero,
                        children: [
                          for (final g in filteredGroups)
                            CheckboxListTile(
                              value: _groups.contains(g),
                              activeColor: AppColors.evaGreen,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                              checkboxShape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
                              side: const BorderSide(color: Color(0xFFC9C4B5), width: 2),
                              controlAffinity: ListTileControlAffinity.leading,
                              title: Text(g, style: AppText.sans(size: 14, weight: FontWeight.w700, color: AppColors.ink)),
                              onChanged: (v) {
                                setState(() => v == true ? _groups.add(g) : _groups.remove(g));
                                setSt(() {});
                              },
                            ),
                        ],
                      ),
              ),
            ],
          ),
        ),
        footer: ProtoButton('Done (${_groups.length})', block: true, onTap: () => Navigator.of(ctx).pop()),
      );
    }));
  }

  /// Re-trigger mode: the web's note "The selected template has been
  /// initiated for N numbers.", with where they came from. The close button
  /// leaves re-trigger mode for a normal single send.
  Widget _retriggerBanner(ComposeRetrigger r) {
    final n = r.numbers.length;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
      decoration: BoxDecoration(color: AppColors.evaGreen50, borderRadius: BorderRadius.circular(14)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Padding(padding: EdgeInsets.only(top: 1), child: Icon(Icons.replay_rounded, size: 18, color: AppColors.evaGreenDark)),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text.rich(
              TextSpan(children: [
                const TextSpan(text: 'The selected template has been initiated for '),
                TextSpan(text: '$n', style: const TextStyle(fontWeight: FontWeight.w800)),
                TextSpan(text: n == 1 ? ' number.' : ' numbers.'),
              ]),
              style: AppText.sans(size: 12.5, weight: FontWeight.w600, color: AppColors.evaGreenDark, height: 1.35),
            ),
            const SizedBox(height: 3),
            Text('Re-trigger · ${r.label} · from ${r.prevCampaignId}', style: AppText.sans(size: 11, weight: FontWeight.w500, color: AppColors.ink3)),
          ]),
        ),
        GestureDetector(
          onTap: _sending ? null : () => setState(() => _retrigger = null),
          child: const SizedBox(width: 36, height: 30, child: Icon(Icons.close_rounded, size: 16, color: AppColors.evaGreenDark)),
        ),
      ]),
    );
  }

  Widget _templatePicker() {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _label('Message Content'),
      GestureDetector(
        onTap: _pickTemplate,
        child: _template == null
            ? _Dropzone(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.cloud_upload_outlined, size: 24, color: AppColors.ink3),
                  const SizedBox(height: 6),
                  Text('Click here to select template', style: AppText.sans(size: 12.5, weight: FontWeight.w500, color: AppColors.ink3).copyWith(fontStyle: FontStyle.italic)),
                ]),
              )
            : Container(
                width: double.infinity,
                decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: AppColors.line, width: 1.5)),
                // Tapping the box re-opens the template picker.
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                      decoration: BoxDecoration(color: AppColors.evaGreen50, borderRadius: BorderRadius.circular(999)),
                      child: Text(_template!.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.sans(size: 10.5, weight: FontWeight.w800, color: AppColors.evaGreenDark)),
                    ),
                    const SizedBox(height: 8),
                    Text(_template!.message.isEmpty ? '[${_template!.headerType} template]' : _template!.message, style: AppText.sans(size: 12.5, weight: FontWeight.w500, color: AppColors.ink2, height: 1.4)),
                  ]),
                ),
              ),
      ),
    ]);
  }

  void _pickTemplate() {
    if (_templates.isEmpty) return appToast(context, 'No approved templates available');
    final search = TextEditingController();
    int activeTab = 0; // 0=Marketing, 1=Utility, 2=Authentication
    const tabs = ['Marketing', 'Utility', 'Authentication'];

    // Type filter, as in the web's template picker (All, Text, Image, File,
    // Video, Carousel). Opens on All each time. Carousel is offered only
    // above the Standard plan; on the Free plan carousel templates are
    // hidden altogether.
    var typeFilter = 'All';
    final session = AppScope.sessionOf(context);
    final freePlan = session.planName == 'free';
    final typeFilters = <(String, IconData)>[
      ('All', Icons.grid_view_rounded),
      ('Text', Icons.title_rounded),
      ('Image', Icons.image_outlined),
      ('File', Icons.description_outlined),
      ('Video', Icons.videocam_outlined),
      if (!freePlan && !session.isStandardPlan) ('Carousel', Icons.view_column_outlined),
    ];
    // A re-trigger can't fill per-contact variables, so (as on the web)
    // templates with {{variables}} aren't offered.
    final templates = _templates
        .where((t) => !(freePlan && t.isCarousel))
        .where((t) => _retrigger == null || ComposeRetrigger.templateAllowed(t.message))
        .toList();
    bool matchType(TemplateDto t) {
      final ht = t.headerType.trim().toLowerCase();
      final st = t.subType.trim().toLowerCase();
      return switch (typeFilter) {
        'Text' => ht == 'text' && st != 'catalog' && st != 'mpm',
        'Image' => ht == 'image',
        'File' => ht == 'file',
        'Video' => ht == 'video',
        'Carousel' => st == 'carousel',
        _ => true,
      };
    }

    // Helper: normalise API category string for comparison
    String normCat(String c) => c.trim().toLowerCase();

    showAppSheet(context, StatefulBuilder(builder: (ctx, setSt) {
      final q = search.text.toLowerCase();

      // Count per tab (for badges)
      int count(int tabIdx) {
        return templates.where((t) {
          final cat = normCat(t.category);
          if (tabIdx == 0) return cat == 'marketing' || (cat != 'utility' && cat != 'authentication');
          if (tabIdx == 1) return cat == 'utility';
          return cat == 'authentication';
        }).length;
      }

      final list = templates.where((t) {
        final cat = normCat(t.category);
        final bool matchCat;
        if (activeTab == 0) {
          // Marketing tab: show MARKETING + any unrecognised/empty category
          matchCat = cat == 'marketing' || (cat != 'utility' && cat != 'authentication');
        } else if (activeTab == 1) {
          matchCat = cat == 'utility';
        } else {
          matchCat = cat == 'authentication';
        }
        final matchQ = q.isEmpty || t.name.toLowerCase().contains(q) || t.message.toLowerCase().contains(q);
        return matchCat && matchQ && matchType(t);
      }).toList();

      return _sheet(
        ctx,
        title: 'Select template',
        body: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          // Category tabs (text tabs with a count pill)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              for (int i = 0; i < tabs.length; i++) ...[
                GestureDetector(
                  onTap: () => setSt(() => activeTab = i),
                  behavior: HitTestBehavior.opaque,
                  child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(mainAxisSize: MainAxisSize.min, children: [
                      Text(
                        tabs[i],
                        style: AppText.display(size: 14, weight: FontWeight.w600, letterSpacing: -0.2, color: activeTab == i ? AppColors.ink : AppColors.ink4),
                      ),
                      const SizedBox(width: 5),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(color: AppColors.surface2, borderRadius: BorderRadius.circular(99)),
                        child: Text('${count(i)}', style: AppText.sans(size: 10.5, weight: FontWeight.w800, color: AppColors.ink2)),
                      ),
                    ]),
                    const SizedBox(height: 7),
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      height: 3,
                      width: activeTab == i ? 28 : 0,
                      decoration: BoxDecoration(color: AppColors.evaGreen, borderRadius: BorderRadius.circular(3)),
                    ),
                    const SizedBox(height: 3),
                  ]),
                ),
                if (i < tabs.length - 1) const SizedBox(width: 18),
              ],
            ]),
          ),
          const SizedBox(height: 12),

          // Search bar
          _searchBox(search, 'Search templates...', onChanged: (_) => setSt(() {})),
          const SizedBox(height: 10),

          // Type filter chips
          ProtoChipRow(
            padding: EdgeInsets.zero,
            chips: [
              for (final (label, icon) in typeFilters)
                ProtoChip(label: label, icon: icon, selected: typeFilter == label, onTap: () => setSt(() => typeFilter = label)),
            ],
          ),
          const SizedBox(height: 12),

          // Template list
          SizedBox(
            height: MediaQuery.of(ctx).size.height * 0.52,
            child: list.isEmpty
                ? const Center(child: ProtoEmptyState(icon: Icons.description_outlined, title: 'No templates found'))
                : ListView.separated(
                    padding: const EdgeInsets.only(bottom: 24),
                    itemCount: list.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (_, i) {
                      final t = list[i];
                      final ht = t.headerType.toLowerCase();
                      final st = t.subType.trim().toLowerCase();
                      final catalog = st == 'catalog' || st == 'mpm';
                      final IconData typeIcon = ht == 'image'
                          ? Icons.image_outlined
                          : ht == 'video'
                              ? Icons.play_arrow_outlined
                              : ht == 'file' || ht == 'document'
                                  ? Icons.insert_drive_file_outlined
                                  : t.isCarousel
                                      ? Icons.view_column_outlined
                                      : catalog
                                          ? Icons.shopping_bag_outlined
                                          : Icons.description_outlined;
                      final typeLabel = ht == 'image'
                          ? 'Image'
                          : ht == 'video'
                              ? 'Video'
                              : ht == 'file' || ht == 'document'
                                  ? 'File'
                                  : t.isCarousel
                                      ? 'Carousel'
                                      : catalog
                                          ? 'Catalog'
                                          : 'Text';

                      return GestureDetector(
                        onTap: () {
                          _selectTemplate(t);
                          Navigator.of(ctx).pop();
                        },
                        child: Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: AppColors.surface,
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(color: AppColors.line, width: 1.5),
                          ),
                          child: Row(children: [
                            ProtoTile(typeIcon, size: 42, pal: (AppColors.evaGreen50, AppColors.evaGreen)),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Text(
                                  t.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontFamily: 'SpaceMono', fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.ink),
                                ),
                                if (t.message.isNotEmpty) ...[
                                  const SizedBox(height: 3),
                                  Text(
                                    t.message,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppText.sans(size: 11.5, weight: FontWeight.w500, color: AppColors.ink2),
                                  ),
                                ],
                              ]),
                            ),
                            const SizedBox(width: 10),
                            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                              ProtoPill(typeLabel, pal: ProtoPal.grey),
                              const SizedBox(height: 6),
                              Container(
                                width: 30,
                                height: 30,
                                decoration: const BoxDecoration(color: AppColors.evaGreen, shape: BoxShape.circle),
                                child: const Icon(Icons.chevron_right_rounded, size: 18, color: Colors.white),
                              ),
                            ]),
                          ]),
                        ),
                      );
                    },
                  ),
          ),
        ]),
      );
    }));
  }

  void _selectTemplate(TemplateDto t) {
    setState(() {
      _template = t;
      _vars
        ..clear()
        ..addEntries(t.variables.map((v) => MapEntry(v, '')));
      _mediaUrl = null;
      _mediaName = null;
    });
  }

  /// Per-variable inputs: free text for single sends; attribute / column
  /// mapping for group / CSV sends.
  Widget _variableInputs() {
    final t = _template;
    if (t == null || t.variables.isEmpty) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SizedBox(height: 16),
      _label(_tab == 0 ? 'Template Variables' : 'Map Variables'),
      for (final v in t.variables) ...[
        Padding(padding: const EdgeInsets.only(bottom: 4), child: Text(v, style: AppText.sans(size: 11, weight: FontWeight.w700, color: AppColors.ink3))),
        if (_tab == 0)
          TextField(
            onChanged: (val) => _vars[v] = val,
            style: _inputText,
            decoration: _fieldDecoration('Enter value for $v'),
          )
        else
          GestureDetector(
            onTap: (_tab == 2 && _csvCols.isEmpty)
                ? () => appToast(context, 'Please upload a CSV file first to populate columns')
                : null,
            child: formSelect<String>(
              value: _vars[v]?.isEmpty ?? true ? null : _vars[v],
              placeholder: _tab == 1 ? 'Select attribute' : 'Select column',
              options: [for (final o in (_tab == 1 ? _attributes : _csvCols)) (o, o)],
              onChanged: (val) => setState(() => _vars[v] = val),
            ),
          ),
        const SizedBox(height: 10),
      ],
    ]);
  }

  Widget _mediaUpload() {
    final t = _template;
    if (t == null || !t.needsMedia) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SizedBox(height: 16),
      _label('Header ${t.headerType[0].toUpperCase()}${t.headerType.substring(1)}'),
      GestureDetector(
        onTap: _uploadingMedia ? null : _pickMedia,
        child: Container(
          width: double.infinity,
          height: 48,
          padding: const EdgeInsets.symmetric(horizontal: 18),
          decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(999), border: Border.all(color: AppColors.evaGreen, width: 1.5)),
          child: Row(children: [
            if (_uploadingMedia)
              const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2, color: AppColors.evaGreen))
            else
              Icon(_mediaUrl != null ? Icons.check_circle_outline_rounded : Icons.attach_file_rounded, size: 18, color: AppColors.evaGreenDark),
            const SizedBox(width: 8),
            Flexible(child: Text(_uploadingMedia ? 'Uploading…' : (_mediaName ?? 'Upload ${t.headerType}'), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.sans(size: 14, weight: FontWeight.w700, color: AppColors.evaGreenDark))),
          ]),
        ),
      ),
    ]);
  }

  Widget _ctaUrlInput() {
    if (!_hasDynamicCtaUrl) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SizedBox(height: 16),
      _label('CTA URL Dynamic'),
      _input(_ctaUrl, 'Enter the dynamic part of the button URL'),
    ]);
  }

  // ---------------- uploads ----------------
  Future<void> _pickMedia() async {
    final t = _template;
    if (t == null) return;
    final headerType = t.headerType.toLowerCase();
    final ext = switch (headerType) {
      'image' => ['jpg', 'jpeg', 'png'],
      'video' => ['mp4', 'mov', 'mpeg', '3gp'],
      _ => ['pdf', 'doc', 'docx'],
    };
    final repo = AppScope.of(context).compose;
    final res = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ext, withData: true);
    if (res == null || res.files.isEmpty) return;
    final f = res.files.first;

    final sizeInBytes = f.size;
    if (headerType == 'image' && sizeInBytes > 5 * 1024 * 1024) {
      if (mounted) appToast(context, 'Image size must be below 5MB', isError: true);
      return;
    } else if (headerType == 'video' && sizeInBytes > 16 * 1024 * 1024) {
      if (mounted) appToast(context, 'Video size must be below 16MB', isError: true);
      return;
    } else if (headerType != 'image' && headerType != 'video' && sizeInBytes > 16 * 1024 * 1024) {
      if (mounted) appToast(context, 'Document size must be below 16MB', isError: true);
      return;
    }

    if (f.bytes == null) return;

    setState(() => _uploadingMedia = true);
    try {
      final url = await repo.uploadMedia(f.bytes!, f.name);
      if (url == null || url.isEmpty) throw Exception('Upload failed');
      if (mounted) setState(() { _mediaUrl = url; _mediaName = f.name; });
    } catch (e) {
      if (mounted) appToast(context, e.toString().replaceFirst('Exception: ', ''), isError: true);
    } finally {
      if (mounted) setState(() => _uploadingMedia = false);
    }
  }

  List<String> _parseCsvHeadersLocally(Uint8List bytes) {
    try {
      final text = utf8.decode(bytes);
      final lines = text.split(RegExp(r'\r?\n'));
      String firstLine = '';
      for (final l in lines) {
        if (l.trim().isNotEmpty) {
          firstLine = l.trim();
          break;
        }
      }
      if (firstLine.isEmpty) return [];
      return firstLine
          .split(RegExp(r'[,;]'))
          .map((c) {
            var s = c.trim();
            if ((s.startsWith('"') && s.endsWith('"')) || (s.startsWith("'") && s.endsWith("'"))) {
              s = s.substring(1, s.length - 1).trim();
            }
            return s;
          })
          .where((s) => s.isNotEmpty)
          .toList();
    } catch (_) {
      return [];
    }
  }

  String? _autoDetectCol(List<String> cols, List<String> keywords) {
    for (final col in cols) {
      final lower = col.toLowerCase();
      for (final kw in keywords) {
        if (lower.contains(kw)) return col;
      }
    }
    return cols.isNotEmpty ? cols.first : null;
  }

  Future<void> _pickCsv() async {
    final repo = AppScope.of(context).compose;

    final res = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['csv'],
      allowMultiple: false,
      withData: true,
    );

    if (res == null || res.files.isEmpty) return;
    final f = res.files.first;

    final ext = (f.extension ?? f.name.split('.').last).toLowerCase().trim();
    if (ext != 'csv') {
      if (mounted) appToast(context, 'Please select a .csv file');
      return;
    }

    Uint8List? bytes = f.bytes;
    if (bytes == null) {
      final path = f.path;
      if (path == null) {
        if (mounted) appToast(context, 'Could not read file. Try again.');
        return;
      }
      try {
        bytes = await File(path).readAsBytes();
      } catch (_) {
        if (mounted) appToast(context, 'Could not read file. Try again.');
        return;
      }
    }

    final fileName = f.name.endsWith('.csv') ? f.name : '${f.name}.csv';

    // Parse headers locally first for instant, guaranteed offline fallback
    final localCols = _parseCsvHeadersLocally(bytes);

    setState(() {
      _uploadingCsv = true;
      _csvUrl = null;
      _csvCols = localCols;
      _csvName = '$fileName · ${localCols.length} columns';
      _csvCcCol = _autoDetectCol(localCols, ['country', 'cc', 'dial', 'code']);
      _csvMobileCol = _autoDetectCol(localCols, ['mobile', 'phone', 'number', 'contact']);
    });

    try {
      final url = await repo.uploadCsv(bytes, fileName);
      if (url == null || url.isEmpty) throw Exception('Upload failed — server returned no URL');
      
      List<String> cols = const [];
      try {
        cols = await repo.fetchCsvHeaders(url);
      } catch (_) {}

      final finalCols = cols.isNotEmpty ? cols : localCols;
      if (mounted) {
        setState(() {
          _csvUrl = url;
          _csvCols = finalCols;
          _csvName = '$fileName · ${finalCols.length} columns';
          _csvCcCol ??= _autoDetectCol(finalCols, ['country', 'cc', 'dial', 'code']);
          _csvMobileCol ??= _autoDetectCol(finalCols, ['mobile', 'phone', 'number', 'contact']);
        });
      }
    } catch (e) {
      if (mounted) {
        if (_csvCols.isEmpty) {
          setState(() { _csvUrl = null; _csvName = null; });
          appToast(context, e.toString().replaceFirst('Exception: ', ''));
        }
      }
    } finally {
      if (mounted) setState(() => _uploadingCsv = false);
    }
  }

  bool _validatePhoneNumber(String cc, String number) {
    final digits = number.trim();
    if (digits.isEmpty) {
      appToast(context, 'Enter a mobile number');
      return false;
    }

    if (cc == '91') {
      if (digits.length != 10) {
        appToast(context, 'India mobile number must be exactly 10 digits');
        return false;
      }
      if (!RegExp(r'^[6-9]\d{9}$').hasMatch(digits)) {
        appToast(context, 'India mobile number must start with 6, 7, 8, or 9');
        return false;
      }
    } else if (cc == '1') {
      if (digits.length != 10) {
        appToast(context, 'US/Canada mobile number must be exactly 10 digits');
        return false;
      }
    } else if (cc == '44') {
      if (digits.length != 10) {
        appToast(context, 'UK mobile number must be exactly 10 digits (excluding leading 0)');
        return false;
      }
    } else if (cc == '971') {
      if (digits.length != 9) {
        appToast(context, 'UAE mobile number must be exactly 9 digits (excluding leading 0)');
        return false;
      }
    } else if (cc == '966') {
      if (digits.length != 9) {
        appToast(context, 'Saudi Arabia mobile number must be exactly 9 digits');
        return false;
      }
    } else if (cc == '974') {
      if (digits.length != 8) {
        appToast(context, 'Qatar mobile number must be exactly 8 digits');
        return false;
      }
    } else if (cc == '968') {
      if (digits.length != 8) {
        appToast(context, 'Oman mobile number must be exactly 8 digits');
        return false;
      }
    } else if (cc == '973') {
      if (digits.length != 8) {
        appToast(context, 'Bahrain mobile number must be exactly 8 digits');
        return false;
      }
    } else if (cc == '65') {
      if (digits.length != 8) {
        appToast(context, 'Singapore mobile number must be exactly 8 digits');
        return false;
      }
    } else if (cc == '60') {
      if (digits.length < 9 || digits.length > 10) {
        appToast(context, 'Malaysia mobile number must be 9 or 10 digits');
        return false;
      }
    } else if (cc == '61') {
      if (digits.length != 9) {
        appToast(context, 'Australia mobile number must be exactly 9 digits (excluding leading 0)');
        return false;
      }
    } else {
      if (digits.length < 7 || digits.length > 15) {
        appToast(context, 'Mobile number must be between 7 and 15 digits');
        return false;
      }
    }
    return true;
  }

  // ---------------- send ----------------
  Future<void> _send() async {
    final t = _template;
    if (t == null) return appToast(context, 'Select a template');
    if (t.isCarousel) return appToast(context, 'Carousel templates aren\'t supported here yet');
    final campaign = _campaign.text.trim();
    if (campaign.isEmpty) return appToast(context, 'Enter a campaign name');
    if (t.needsMedia && (_mediaUrl == null || _mediaUrl!.isEmpty)) return appToast(context, 'Upload the ${t.headerType} header first');
    if (_hasDynamicCtaUrl && _ctaUrl.text.trim().isEmpty) return appToast(context, 'Please provide a value for CTA Url dynamic');
    if (_scheduled) {
      if (_scheduleAt == null) return appToast(context, 'Pick a schedule date & time');
      if (!_scheduleAt!.isAfter(DateTime.now().subtract(const Duration(minutes: 1)))) {
        return appToast(context, 'Select a future date & time');
      }
    }

    final header = t.needsMedia ? _mediaUrl! : t.message;
    final retrigger = _retrigger;
    if (retrigger != null) return _sendRetrigger(t, retrigger, campaign, header);

    final String method;
    final Map<String, dynamic> body;
    final Map<String, dynamic> attributesMap;

    if (_tab == 0) {
      method = 'single';
      if (_cc == null) return appToast(context, 'Select a country code');
      final mobile = _mobile.text.trim();
      if (!_validatePhoneNumber(_cc!, mobile)) return;
      for (final v in t.variables) {
        if ((_vars[v] ?? '').trim().isEmpty) return appToast(context, '$v is required');
      }
      attributesMap = Map<String, dynamic>.from(_vars);
      // Matches the web app's Compose submit body exactly (traced from its
      // chunk bundle) — scheduling is signaled purely by `scheduleData`
      // having a non-empty timeZone/dateAndTime; sending extra top-level
      // flags like `scheduled`/`isScheduled`/`trigger` that the backend
      // doesn't expect on a single send was causing the request to be
      // rejected, which is why "Schedule" failed here before.
      body = {
        'countryCode': _cc,
        'contactNumber': '$_cc$mobile',
        'method': 'single',
        ..._vars,
        if (_hasDynamicCtaUrl) _ctaUrlFieldKey!: _ctaUrl.text.trim(),
        'campaignId': campaign,
        'scheduleData': _scheduleData(),
        'header': header,
        'cards': const [],
      };
    } else if (_tab == 1) {
      method = 'group';
      if (_groups.isEmpty) return appToast(context, 'Select at least one contact group');
      for (final v in t.variables) {
        if ((_vars[v] ?? '').isEmpty) return appToast(context, 'Map an attribute for $v');
      }
      attributesMap = Map<String, dynamic>.from(_vars);
      if (_hasDynamicCtaUrl) attributesMap[_ctaUrlFieldKey!] = _ctaUrl.text.trim();
      body = {
        'method': 'group',
        'groups': _groups,
        'attributesMap': attributesMap,
        'header': header,
        'campaignId': campaign,
        'scheduleData': _scheduleData(),
        'cards': const [],
        'retrigger': {'flag': false, 'type': '', 'prevCampaignId': ''},
      };
    } else {
      method = 'csv';
      if (_csvUrl == null) return appToast(context, 'Upload a CSV file');
      if (_csvCcCol == null) return appToast(context, 'Select the country-code column');
      if (_csvMobileCol == null) return appToast(context, 'Select the mobile-number column');
      for (final v in t.variables) {
        if ((_vars[v] ?? '').isEmpty) return appToast(context, 'Map a column for $v');
      }
      attributesMap = {
        ..._vars,
        if (_hasDynamicCtaUrl) _ctaUrlFieldKey!: _ctaUrl.text.trim(),
        'countryCode': _csvCcCol,
        'phoneNumber': _csvMobileCol,
        'mobileNumber': _csvMobileCol,
        'contactNumber': _csvMobileCol,
      };
      body = {
        'method': 'csv',
        'groups': const [],
        'attributesMap': attributesMap,
        'filename': _csvUrl,
        'header': header,
        'campaignId': campaign,
        'scheduleData': _scheduleData(),
        'cards': const [],
        'retrigger': {'flag': false, 'type': '', 'prevCampaignId': ''},
      };
    }

    setState(() => _sending = true);
    try {
      final repo = AppScope.of(context).compose;
      // Duplicate-campaign guard (mirrors the web flow before broadcasting).
      await repo.checkCampaign(
        campaignId: campaign,
        templateId: t.id,
        filename: _csvUrl,
        method: method,
        attributesMap: attributesMap,
        groups: _tab == 1 ? _groups : const [],
        trigger: _scheduled,
      );
      await repo.sendBroadcast(t.id, body);
      if (!mounted) return;
      appToast(context, _scheduled ? 'Message scheduled successfully' : 'Campaign sent — processing in Meta\'s queue. Report updates in a few minutes.', isSuccess: true);
      _clear(silent: true);
      if (Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (mounted) appToast(context, e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// Re-trigger send, as my.askeva.io does it: the campaign check runs on the
  /// contacts' numbers (`trigger: true`), then the template goes to the
  /// group (or CSV file) the trigger reply named, with
  /// `retrigger: {flag, type, prevCampaignId}`. A low wallet asks first.
  Future<void> _sendRetrigger(TemplateDto t, ComposeRetrigger r, String campaign, String header) async {
    final groups = r.groups ?? r.numbers;
    final csv = r.csv;
    final method = csv != null ? 'csv' : 'group';
    if (method == 'group' && groups.isEmpty) return appToast(context, 'Choose Contact Groups');
    final attributesMap = <String, dynamic>{
      ...(r.attributesMap ?? _vars),
      if (_hasDynamicCtaUrl) _ctaUrlFieldKey!: _ctaUrl.text.trim(),
    };
    final body = <String, dynamic>{
      'method': method,
      'groups': groups,
      'attributesMap': attributesMap,
      'filename': ?csv,
      'header': header,
      'campaignId': campaign,
      'scheduleData': _scheduleData(),
      'cards': const [],
      'retrigger': r.payload,
    };

    setState(() => _sending = true);
    try {
      final repo = AppScope.of(context).compose;
      final check = await repo.checkCampaign(
        campaignId: campaign,
        templateId: t.id,
        filename: _csvUrl,
        method: 'group',
        attributesMap: Map<String, dynamic>.from(_vars),
        groups: r.numbers,
        trigger: true,
      );
      if (!mounted) return;
      if (!_scheduled && _isLowBalance(check)) {
        final proceed = await _lowBalanceDialog();
        if (!proceed || !mounted) return;
      }
      await repo.sendBroadcast(t.id, body);
      if (!mounted) return;
      appToast(context, _scheduled ? 'Message scheduled successfully' : 'Campaign sent — processing in Meta\'s queue. Report updates in a few minutes.', isSuccess: true);
      _clear(silent: true);
    } catch (e) {
      if (mounted) appToast(context, e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// The web's check before a group/CSV send: the campaign check's
  /// `estimatedCost` above `walletBalance`.
  static bool _isLowBalance(dynamic check) {
    if (check is! Map) return false;
    final cost = double.tryParse('${check['estimatedCost']}');
    final balance = double.tryParse('${check['walletBalance']}');
    return cost != null && balance != null && cost > balance;
  }

  /// The web's "Low wallet balance" prompt: Add Wallet or Proceed. True to send.
  Future<bool> _lowBalanceDialog() async {
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 25, vertical: 24),
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(Icons.warning_amber_rounded, size: 22, color: ProtoPal.amber.$2),
              const SizedBox(width: 8),
              Expanded(child: Text('Low wallet balance', style: AppText.display(size: 19, weight: FontWeight.w700, letterSpacing: -0.4))),
            ]),
            const SizedBox(height: 10),
            Text(
              'Your wallet balance is low for sending this full set of contacts, so some messages may fail with an insufficient balance error. Would you like to proceed?',
              style: AppText.sans(size: 13, weight: FontWeight.w500, color: AppColors.ink2, height: 1.45),
            ),
            const SizedBox(height: 18),
            Row(mainAxisAlignment: MainAxisAlignment.end, children: [
              ProtoButton.soft('Add Wallet', small: true, onTap: () => Navigator.of(ctx).pop('add')),
              const SizedBox(width: 8),
              ProtoButton('Proceed', small: true, onTap: () => Navigator.of(ctx).pop('proceed')),
            ]),
          ]),
        ),
      ),
    );
    if (choice == 'add' && mounted) {
      await showAddFundSheet(
        context,
        onCredit: (amt) => kWalletBalance.value = kWalletBalance.value + amt,
        toast: (m) => appToast(context, m),
      );
    }
    return choice == 'proceed';
  }

  Future<bool> _confirmScheduleDialog({
    required String campaignName,
    required String method,
    required DateTime scheduleAt,
    required String tzLabel,
  }) async {
    final months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final dateStr = '${scheduleAt.day} ${months[scheduleAt.month - 1]} ${scheduleAt.year}';
    final h = scheduleAt.hour % 12 == 0 ? 12 : scheduleAt.hour % 12;
    final m = scheduleAt.minute.toString().padLeft(2, '0');
    final timeStr = '$h:$m ${scheduleAt.hour < 12 ? 'AM' : 'PM'}';
    final recipientStr = _retrigger != null
        ? 'Re-trigger (${_retrigger!.label}): ${_retrigger!.numbers.length} numbers from ${_retrigger!.prevCampaignId}'
        : method == 'single'
        ? 'Single recipient ($_cc ${_mobile.text.trim()})'
        : method == 'group'
            ? 'Group broadcast (${_groups.join(', ')})'
            : 'CSV file contacts (${_csvName ?? 'uploaded file'})';

    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) {
        return Dialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          insetPadding: const EdgeInsets.symmetric(horizontal: 25, vertical: 24),
          child: Padding(
            padding: const EdgeInsets.all(22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Confirm Schedule', style: AppText.display(size: 19, weight: FontWeight.w700, letterSpacing: -0.4)),
                const SizedBox(height: 6),
                Text('Review schedule details before publishing', style: ProtoText.t3()),
                const SizedBox(height: 8),
                ProtoKV('Campaign', value: campaignName),
                ProtoKV('Scheduled Date', value: '$dateStr at $timeStr'),
                ProtoKV('Time Zone', value: tzLabel),
                ProtoKV('Recipients', value: recipientStr, last: true),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    ProtoButton.soft('Cancel', small: true, onTap: () => Navigator.of(ctx).pop(false)),
                    const SizedBox(width: 8),
                    Flexible(child: ProtoButton('Confirm & Schedule', small: true, onTap: () => Navigator.of(ctx).pop(true))),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
    return result ?? false;
  }

  /// `scheduleData` payload: populated only when scheduling, matching the web's
  /// `{ timeZone: <IANA>, dateAndTime: "YYYY-MM-DDTHH:MM" }` (empty for Send Now).
  Map<String, String> _scheduleData() {
    if (!_scheduled || _scheduleAt == null) return const {'timeZone': '', 'dateAndTime': ''};
    final d = _scheduleAt!;
    String two(int n) => n.toString().padLeft(2, '0');
    final dt = '${d.year}-${two(d.month)}-${two(d.day)}T${two(d.hour)}:${two(d.minute)}:00';
    return {'timeZone': _tzZone, 'dateAndTime': dt};
  }

  bool _validateFormForSchedule() {
    final t = _template;
    if (t == null) {
      appToast(context, 'Select a template before scheduling', isError: true);
      return false;
    }
    if (t.isCarousel) {
      appToast(context, 'Carousel templates aren\'t supported here yet', isError: true);
      return false;
    }
    final campaign = _campaign.text.trim();
    if (campaign.isEmpty) {
      appToast(context, 'Enter a campaign name', isError: true);
      return false;
    }
    if (t.needsMedia && (_mediaUrl == null || _mediaUrl!.isEmpty)) {
      appToast(context, 'Upload the ${t.headerType} header first', isError: true);
      return false;
    }
    if (_hasDynamicCtaUrl && _ctaUrl.text.trim().isEmpty) {
      appToast(context, 'Please provide a value for CTA Url dynamic', isError: true);
      return false;
    }

    // Re-trigger: the contacts come from the trigger, not the number fields.
    if (_retrigger != null) return true;

    if (_tab == 0) {
      if (_cc == null) {
        appToast(context, 'Select a country code', isError: true);
        return false;
      }
      final mobile = _mobile.text.trim();
      if (!_validatePhoneNumber(_cc!, mobile)) return false;
      for (final v in t.variables) {
        if ((_vars[v] ?? '').trim().isEmpty) {
          appToast(context, '$v is required', isError: true);
          return false;
        }
      }
    } else if (_tab == 1) {
      if (_groups.isEmpty) {
        appToast(context, 'Select at least one contact group', isError: true);
        return false;
      }
      for (final v in t.variables) {
        if ((_vars[v] ?? '').isEmpty) {
          appToast(context, 'Map an attribute for $v', isError: true);
          return false;
        }
      }
    } else {
      if (_csvUrl == null) {
        appToast(context, 'Upload a CSV file', isError: true);
        return false;
      }
      if (_csvCcCol == null) {
        appToast(context, 'Select the country-code column', isError: true);
        return false;
      }
      if (_csvMobileCol == null) {
        appToast(context, 'Select the mobile-number column', isError: true);
        return false;
      }
      for (final v in t.variables) {
        if ((_vars[v] ?? '').isEmpty) {
          appToast(context, 'Map a column for $v', isError: true);
          return false;
        }
      }
    }
    return true;
  }

  void _openScheduleSheet() {
    final now = DateTime.now();
    // Days before today can't be picked, as on my.askeva.io (`disabledDate:
    // a < today.startOf('day')`); an earlier pick that has since passed opens
    // on today instead.
    final today = DateUtils.dateOnly(now);
    var date = _scheduleAt == null || _scheduleAt!.isBefore(today) ? now : _scheduleAt!;
    var time = _scheduleAt != null
        ? TimeOfDay(hour: _scheduleAt!.hour, minute: _scheduleAt!.minute)
        : TimeOfDay.now();
    var zone = _tzZone;
    var zoneLabel = _tzLabel;
    showAppSheet(context, StatefulBuilder(builder: (ctx, setSt) {
      DateTime combined() => DateTime(date.year, date.month, date.day, time.hour, time.minute);
      return _sheet(
        ctx,
        title: 'Schedule message',
        body: SizedBox(
          height: MediaQuery.of(ctx).size.height * 0.62,
          child: SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Theme(
                data: _calendarTheme(ctx),
                child: CalendarDatePicker(
                  initialDate: date,
                  firstDate: today,
                  lastDate: now.add(const Duration(days: 365)),
                  onDateChanged: (d) => setSt(() => date = d),
                ),
              ),
              const SizedBox(height: 4),
              _schedTile(Icons.access_time_rounded, 'Time', time.format(ctx), () async {
                final picked = await showTimePicker(context: ctx, initialTime: time);
                if (picked != null) setSt(() => time = picked);
              }),
              const SizedBox(height: 12),
              _schedTile(Icons.public_rounded, 'Time zone', zoneLabel, () {
                _pickTimezone(ctx, (label, z) => setSt(() { zoneLabel = label; zone = z; }));
              }),
              const SizedBox(height: 8),
            ]),
          ),
        ),
        footer: Row(children: [
          Expanded(
            child: ProtoButton.soft('Cancel', block: true, onTap: () => Navigator.of(ctx).pop()),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: ProtoButton(
              'Set',
              block: true,
              onTap: () async {
                final when = combined();
                if (!when.isAfter(DateTime.now().subtract(const Duration(minutes: 1)))) {
                  appToast(ctx, 'Select a future date & time', isError: true);
                  return;
                }
                if (!_validateFormForSchedule()) return;
                final confirmed = await _confirmScheduleDialog(
                  campaignName: _campaign.text.trim(),
                  method: _tab == 0 ? 'single' : (_tab == 1 ? 'group' : 'csv'),
                  scheduleAt: when,
                  tzLabel: zoneLabel,
                );
                if (confirmed == true) {
                  setState(() {
                    _scheduled = true;
                    _scheduleAt = when;
                    _tzZone = zone;
                    _tzLabel = zoneLabel;
                  });
                  if (ctx.mounted) Navigator.of(ctx).pop();
                  _send();
                }
              },
            ),
          ),
        ]),
      );
    }));
  }

  /// The prototype's inline calendar (`.dgrid`): bold day numbers in round
  /// cells, the chosen day filled green, past days faded.
  ThemeData _calendarTheme(BuildContext ctx) {
    final base = Theme.of(ctx);
    return base.copyWith(
      colorScheme: base.colorScheme.copyWith(primary: AppColors.evaGreen, onPrimary: Colors.white, onSurface: AppColors.ink, onSurfaceVariant: AppColors.ink3),
      textTheme: base.textTheme.copyWith(titleSmall: AppText.display(size: 16, weight: FontWeight.w700, letterSpacing: -0.3)),
      datePickerTheme: DatePickerThemeData(
        weekdayStyle: AppText.sans(size: 11, weight: FontWeight.w700, color: AppColors.ink3),
        dayStyle: AppText.sans(size: 13, weight: FontWeight.w600),
        dayShape: const WidgetStatePropertyAll(CircleBorder()),
        dayForegroundColor: WidgetStateProperty.resolveWith((s) {
          if (s.contains(WidgetState.selected)) return Colors.white;
          if (s.contains(WidgetState.disabled)) return const Color(0xFFC9C4B5);
          return AppColors.ink;
        }),
        dayBackgroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? AppColors.evaGreen : null),
        todayForegroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? Colors.white : AppColors.ink),
        todayBackgroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? AppColors.evaGreen : null),
        todayBorder: const BorderSide(color: AppColors.evaGreen, width: 2),
        dayOverlayColor: WidgetStatePropertyAll(AppColors.evaGreen.withValues(alpha: 0.12)),
      ),
    );
  }

  /// `.tilebtn`: tinted icon tile, small label over the value, chevron.
  Widget _schedTile(IconData icon, String label, String value, VoidCallback onTap) => GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: AppColors.line, width: 1.5)),
          child: Row(children: [
            ProtoTile(icon, size: 38, pal: (AppColors.evaGreen50, AppColors.evaGreen)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(label, style: ProtoText.t3()),
                const SizedBox(height: 1),
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.sans(size: 14, weight: FontWeight.w700, color: AppColors.ink),
                ),
              ]),
            ),
            const SizedBox(width: 4),
            const Icon(Icons.chevron_right_rounded, size: 18, color: AppColors.ink3),
          ]),
        ),
      );

  void _pickTimezone(BuildContext sheetCtx, void Function(String label, String zone) onPick) {
    final search = TextEditingController();
    showAppSheet(sheetCtx, StatefulBuilder(builder: (ctx, setSt) {
      final q = search.text.toLowerCase();
      final list = _timezones.where((t) => t.$1.toLowerCase().contains(q) || t.$2.toLowerCase().contains(q)).toList();
      return _sheet(
        ctx,
        title: 'Time zone',
        body: SizedBox(
          height: MediaQuery.of(ctx).size.height * 0.5,
          child: Column(children: [
            _searchBox(search, 'Search', onChanged: (_) => setSt(() {}), autofocus: true),
            const SizedBox(height: 8),
            Expanded(
              child: ListView(
                padding: EdgeInsets.zero,
                children: [
                  for (final t in list)
                    _OptionRow(
                      title: t.$1,
                      onTap: () {
                        onPick(t.$1, t.$2);
                        Navigator.of(ctx).pop();
                      },
                    ),
                ],
              ),
            ),
          ]),
        ),
      );
    }));
  }

  void _clear({bool silent = false}) {
    setState(() {
      _retrigger = null;
      _scheduled = false;
      _scheduleAt = null;
      _tzZone = 'Asia/Kolkata';
      _tzLabel = _timezones.first.$1;
      _mobile.clear();
      final hasIndia = _countries.any((c) => c.dialCode == '91');
      _cc = hasIndia ? '91' : (_countries.isNotEmpty ? _countries.first.dialCode : null);
      _template = null;
      _vars.clear();
      _groups.clear();
      _mediaUrl = null;
      _mediaName = null;
      _csvUrl = null;
      _csvName = null;
      _csvCols = const [];
      _csvCcCol = null;
      _csvMobileCol = null;
      _ctaUrl.clear();
      _campaign.text = 'CAMP-${DateTime.now().millisecondsSinceEpoch % 100000}';
    });
    if (!silent) appToast(context, 'Cleared');
  }

  // ---------------- shared ----------------
  /// `.field > span`: the small bold label above a field.
  Widget _label(String text) => Padding(padding: const EdgeInsets.only(bottom: 6), child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.sans(size: 12, weight: FontWeight.w700, color: AppColors.ink2)));

  /// `.input`: white, 48px, 14 radius, 1.5px hairline.
  static final BoxDecoration _inputBox = BoxDecoration(
    color: AppColors.surface,
    borderRadius: BorderRadius.circular(14),
    border: Border.all(color: AppColors.line, width: 1.5),
  );

  static TextStyle get _inputText => AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink);

  InputDecoration _fieldDecoration(String hint) => InputDecoration(
        hintText: hint,
        hintStyle: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink3),
        filled: true,
        fillColor: AppColors.surface,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: AppColors.line, width: 1.5)),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: AppColors.evaGreen, width: 1.5)),
      );

  Widget _campaignField() => TextField(
        controller: _campaign,
        maxLength: 50,
        style: _inputText,
        decoration: _fieldDecoration('Enter the campaign name').copyWith(counterText: ''),
      );

  /// A bottom sheet's body (inside [showAppSheet]): the prototype's
  /// `.bs-head` — title in the heading font and the close square — then
  /// the content and an optional footer.
  Widget _sheet(BuildContext ctx, {required String title, required Widget body, Widget? footer}) {
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Row(children: [
          Expanded(
            child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.display(size: 20, weight: FontWeight.w700, letterSpacing: -0.4)),
          ),
          ProtoIconButton(Icons.close_rounded, onTap: () => Navigator.of(ctx).maybePop()),
        ]),
      ),
      Flexible(child: body),
      if (footer != null) ...[const SizedBox(height: 14), footer],
    ]);
  }

  /// `.search`: page-coloured 46px box with a search icon.
  Widget _searchBox(TextEditingController c, String hint, {ValueChanged<String>? onChanged, bool autofocus = false}) => Container(
        height: 46,
        padding: const EdgeInsets.only(left: 14, right: 12),
        decoration: BoxDecoration(color: AppColors.surface2, borderRadius: BorderRadius.circular(14), border: Border.all(color: const Color(0xFFE1E8DE))),
        child: Row(children: [
          const Icon(Icons.search_rounded, size: 18, color: AppColors.ink3),
          const SizedBox(width: 9),
          Expanded(
            child: TextField(
              controller: c,
              autofocus: autofocus,
              onChanged: onChanged,
              style: AppText.sans(size: 13.5, weight: FontWeight.w500, color: AppColors.ink),
              decoration: InputDecoration(
                isDense: true,
                hintText: hint,
                hintStyle: AppText.sans(size: 13.5, weight: FontWeight.w500, color: AppColors.ink3),
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                filled: false,
                contentPadding: EdgeInsets.zero,
              ),
            ),
          ),
        ]),
      );

  int? _getMaxLengthForCountryCode(String? cc) {
    if (cc == null) return null;
    switch (cc) {
      case '91': // India
      case '1':  // US / Canada
      case '44': // UK
        return 10;
      case '971': // UAE
      case '966': // Saudi Arabia
      case '61':  // Australia
        return 9;
      case '974': // Qatar
      case '968': // Oman
      case '973': // Bahrain
      case '65':  // Singapore
        return 8;
      case '60':  // Malaysia
        return 10;
      default:
        return 15;
    }
  }

  Widget _input(TextEditingController c, String hint, {TextInputType? keyboard, List<TextInputFormatter>? formatters, int? maxLength}) => TextField(
        controller: c,
        keyboardType: keyboard,
        inputFormatters: formatters,
        maxLength: maxLength,
        style: _inputText,
        decoration: _fieldDecoration(hint).copyWith(counterText: ''),
      );

  Widget _actions() {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (_scheduled && _scheduleAt != null) ...[
        // `.schedbanner`: amber note with the chosen time and a remove button.
        Container(
          width: double.infinity,
          margin: const EdgeInsets.only(bottom: 16),
          padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
          decoration: BoxDecoration(color: ProtoPal.amber.$1, borderRadius: BorderRadius.circular(14)),
          child: Row(children: [
            Icon(Icons.schedule_rounded, size: 18, color: ProtoPal.amber.$2),
            const SizedBox(width: 12),
            Expanded(child: Text('Scheduled for ${_fmtSchedule(_scheduleAt!)} · $_tzLabel', style: AppText.sans(size: 12.5, weight: FontWeight.w600, color: ProtoPal.amber.$2))),
            GestureDetector(
              onTap: () => setState(() { _scheduled = false; _scheduleAt = null; }),
              child: SizedBox(width: 36, height: 36, child: Icon(Icons.close_rounded, size: 16, color: ProtoPal.amber.$2)),
            ),
          ]),
        ),
      ],
      Row(children: [
        Expanded(
          child: ProtoButton.danger('Clear', block: true, onTap: _sending ? null : _clear),
        ),
        const SizedBox(width: 10),
        Expanded(
          flex: 2,
          // `.splitbtn`: one green pill — Send Now on the left, the send
          // options caret on the right behind a faint divider.
          child: Container(
            height: 48,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              gradient: AppColors.buttonGradient,
              borderRadius: BorderRadius.circular(999),
              boxShadow: const [BoxShadow(color: Color(0x5256C221), blurRadius: 16, offset: Offset(0, 6))],
            ),
            child: Row(children: [
              Expanded(
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    onTap: _sending ? null : _send,
                    child: Center(
                      child: _sending
                          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white))
                          : Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                              Icon(_scheduled ? Icons.schedule_rounded : Icons.send_outlined, size: 18, color: Colors.white, shadows: _onGreen),
                              const SizedBox(width: 8),
                              Flexible(child: Text(_scheduled ? 'Schedule' : 'Send Now', maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.sans(size: 14, weight: FontWeight.w700, color: Colors.white).copyWith(shadows: _onGreen))),
                            ]),
                    ),
                  ),
                ),
              ),
              Container(width: 1, color: Colors.white.withValues(alpha: 0.3)),
              PopupMenuButton<String>(
                enabled: !_sending,
                padding: EdgeInsets.zero,
                position: PopupMenuPosition.under,
                offset: const Offset(0, 8),
                color: AppColors.surface,
                surfaceTintColor: Colors.transparent,
                elevation: 10,
                shadowColor: const Color(0x5509180E),
                constraints: const BoxConstraints(minWidth: 200),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                onSelected: (v) {
                  if (v == 'now') {
                    setState(() { _scheduled = false; _scheduleAt = null; });
                  } else if (v == 'schedule') {
                    if (AppScope.sessionOf(context).isScheduleCampaignBlocked) {
                      appToast(context, 'Schedule Campaign is not available on the Standard plan. Please upgrade to use this feature.');
                      return;
                    }
                    _openScheduleSheet();
                  }
                },
                itemBuilder: (_) => [
                  _sendOption('now', Icons.send_outlined, 'Send Now'),
                  _sendOption(
                    'schedule',
                    Icons.schedule_rounded,
                    'Schedule for later',
                    disabled: AppScope.sessionOf(context).isScheduleCampaignBlocked,
                  ),
                ],
                child: const SizedBox(
                  width: 46,
                  height: 48,
                  child: Icon(Icons.keyboard_arrow_down_rounded, color: Colors.white, size: 20, shadows: _onGreen),
                ),
              ),
            ]),
          ),
        ),
      ]),
    ]);
  }

  static const _onGreen = [Shadow(color: Color(0x40235A0C), blurRadius: 1, offset: Offset(0, 1))];

  /// `.pmi`: a popup-menu row — green icon, bold label, a lock when not on the plan.
  PopupMenuItem<String> _sendOption(String v, IconData icon, String label, {bool disabled = false}) => PopupMenuItem(
        value: v,
        enabled: !disabled,
        height: 44,
        child: Opacity(
          opacity: disabled ? 0.5 : 1,
          child: Row(children: [
            Icon(icon, size: 18, color: disabled ? AppColors.ink3 : AppColors.evaGreen),
            const SizedBox(width: 10),
            Expanded(child: Text(label, style: AppText.sans(size: 13.5, weight: FontWeight.w600, color: AppColors.ink))),
            if (disabled) ...[
              const SizedBox(width: 8),
              const Icon(Icons.lock_outline_rounded, size: 14, color: AppColors.ink3),
            ],
          ]),
        ),
      );

  String _fmtSchedule(DateTime d) {
    String two(int n) => n.toString().padLeft(2, '0');
    final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
    const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${d.day} ${m[d.month - 1]}, $h:${two(d.minute)} ${d.hour < 12 ? 'AM' : 'PM'}';
  }
}

/// `.dropzone`: a dashed, page-coloured box (84px min) — template picker and
/// CSV upload. [filled] gives it the solid green "file chosen" border.
class _Dropzone extends StatelessWidget {
  final Widget child;
  final VoidCallback? onTap;
  final bool filled;
  const _Dropzone({required this.child, this.onTap, this.filled = false});

  @override
  Widget build(BuildContext context) {
    final box = Container(
      width: double.infinity,
      constraints: const BoxConstraints(minHeight: 84),
      padding: const EdgeInsets.all(12),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: filled ? const Color(0xFFF5FBEE) : AppColors.surface2,
        borderRadius: BorderRadius.circular(16),
        border: filled ? Border.all(color: AppColors.evaGreen, width: 1.5) : null,
      ),
      child: child,
    );
    return GestureDetector(
      onTap: onTap,
      child: filled ? box : CustomPaint(foregroundPainter: _DashedBorder(), child: box),
    );
  }
}

class _DashedBorder extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFFC9D2C6)
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;
    final rrect = RRect.fromRectAndRadius((Offset.zero & size).deflate(0.75), const Radius.circular(16));
    for (final metric in (Path()..addRRect(rrect)).computeMetrics()) {
      var d = 0.0;
      while (d < metric.length) {
        canvas.drawPath(metric.extractPath(d, d + 5), paint);
        d += 9;
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// `.li` in a choose sheet: a title, an optional right-hand label and a
/// check on the current choice.
class _OptionRow extends StatelessWidget {
  final String title;
  final Widget? trailing;
  final bool selected;
  final VoidCallback onTap;
  const _OptionRow({required this.title, this.trailing, this.selected = false, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(children: [
            Expanded(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.sans(size: 14, weight: FontWeight.w700, color: AppColors.ink))),
            if (trailing != null) ...[const SizedBox(width: 10), trailing!],
            if (selected) ...[const SizedBox(width: 10), const Icon(Icons.check_rounded, size: 18, color: AppColors.evaGreen)],
          ]),
        ),
      ),
    );
  }
}
