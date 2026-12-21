import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show OverflowBoxFit;
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'dart:async';
import 'package:record/record.dart';
import 'mic_permission.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api/agents_repository.dart';
import '../api/app_scope.dart';
import '../api/dto.dart';
import '../api/lead_activity.dart';
import '../api/lead_custom_fields.dart';
import '../api/lead_reminder_request.dart';
import '../api/lead_reminder_status.dart';
import '../api/note_upload_rules.dart';
import '../api/notes_order.dart';
import '../data/models.dart';
import '../screens/conversation_screen.dart' show VoiceMessagePlayer;
import '../shell/app_nav.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import 'common.dart';
import 'note_media_preview.dart';
import 'media_viewer.dart' show openMedia, MediaKind, downloadMedia, kSampleContactsCsvUrl;
import 'proto_ui.dart';
import 'dashboard_sheets.dart' show showAppSheet, appToast;
import 'skeleton.dart';

// Built-in lead statuses (mirrors the design's dropdown-driven set).
const List<String> kLeadStatuses = ['New', 'Hot', 'Warm', 'Cold', 'Customer'];

/// Extracts the human-readable display name of an agent, prioritizing name over email.
String getAgentDisplayName(Map<String, dynamic> a) {
  // Try all common name fields the backend may use
  for (final key in ['name', 'agentName', 'fullName', 'displayName', 'username']) {
    final v = (a[key] ?? '').toString().trim();
    if (v.isNotEmpty && !v.contains('@')) return v;
  }
  // Try firstName + lastName combo
  final first = (a['firstName'] ?? a['first_name'] ?? '').toString().trim();
  final last = (a['lastName'] ?? a['last_name'] ?? '').toString().trim();
  if (first.isNotEmpty || last.isNotEmpty) return '$first $last'.trim();
  // Fall back to username even if it looks like an email, then bare email
  final username = (a['username'] ?? '').toString().trim();
  if (username.isNotEmpty) return username;
  return (a['email'] ?? '').toString().trim();
}

/// Helper to determine whether an agent has permission to access/be assigned to Leads.
/// Checks status, role, type array badges (e.g. ["Leads", "Chat Agent"]), permissions map, and explicit flags.
bool isLeadPermittedAgent(Map<String, dynamic> a) {
  return AgentsRepository.isAgentPermittedForModule(a, 'leads');
}

// ---------------------------------------------------------------------------
// Filter model
// ---------------------------------------------------------------------------

class LeadFilter {
  final String? status;
  final String? source;
  final String? company;
  final String? assigned;
  final String? industry;
  final String timePeriod;
  final List<DateTime>? dateRange;

  const LeadFilter({
    this.status,
    this.source,
    this.company,
    this.assigned,
    this.industry,
    this.timePeriod = 'All time',
    this.dateRange,
  });

  static const empty = LeadFilter();

  int get activeCount => [status, source, company, assigned, industry].where((e) => e != null).length + 
      (timePeriod != 'All time' ? 1 : 0) + 
      (dateRange != null ? 1 : 0);

  bool matches(LeadDto l) {
    if (status != null && l.status.label.toLowerCase() != status!.toLowerCase()) return false;
    if (source != null && l.source != source) return false;
    if (company != null && l.company != company) return false;
    if (assigned != null && (l.assignedTo ?? 'Unassigned') != assigned) return false;

    if (dateRange != null && dateRange!.length == 2) {
      if (l.createdAt == null) return false;
      final start = DateTime(dateRange![0].year, dateRange![0].month, dateRange![0].day);
      final end = DateTime(dateRange![1].year, dateRange![1].month, dateRange![1].day, 23, 59, 59);
      if (l.createdAt!.isBefore(start) || l.createdAt!.isAfter(end)) return false;
    }

    if (timePeriod != 'All time') {
      if (l.createdAt == null) return false;
      final now = DateTime.now();
      final limit = switch (timePeriod) {
        'Today' => DateTime(now.year, now.month, now.day),
        'Last 7 days' => now.subtract(const Duration(days: 7)),
        'Last 30 days' => now.subtract(const Duration(days: 30)),
        'Last 90 days' => now.subtract(const Duration(days: 90)),
        _ => DateTime(1970),
      };
      if (l.createdAt!.isBefore(limit)) return false;
    }
    return true;
  }

  LeadFilter copyWith({
    Object? status = _u,
    Object? source = _u,
    Object? company = _u,
    Object? assigned = _u,
    Object? industry = _u,
    String? timePeriod,
    Object? dateRange = _u,
  }) {
    return LeadFilter(
      status: status == _u ? this.status : status as String?,
      source: source == _u ? this.source : source as String?,
      company: company == _u ? this.company : company as String?,
      assigned: assigned == _u ? this.assigned : assigned as String?,
      industry: industry == _u ? this.industry : industry as String?,
      timePeriod: timePeriod ?? this.timePeriod,
      dateRange: dateRange == _u ? this.dateRange : dateRange as List<DateTime>?,
    );
  }
}

const Object _u = Object();

// ---------------------------------------------------------------------------
// Shared sheet primitives
// ---------------------------------------------------------------------------

/// The new UI's bottom-sheet head (`.bs-head`): the title in the heading font
/// and a square close button. [icon] is kept for callers; the new design
/// shows no icon in sheet heads.
///
/// [fullBleed] lets the sheet use the full width of [showAppSheet] (whose
/// own 20px side padding would otherwise add to the body's), so header and
/// body sit 20px from the edges like the prototype.
Widget sheetScaffold(BuildContext context, {required String title, required IconData icon, required Widget body, Widget? footer, bool fullBleed = false}) {
  final content = SafeArea(
    top: false,
    bottom: true,
    child: Padding(
      padding: EdgeInsets.only(bottom: footer == null ? 14.0 : 16.0),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
            child: Row(children: [
              Expanded(
                child: Text(title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.display(size: 20, weight: FontWeight.w700, letterSpacing: -0.4, color: AppColors.ink)),
              ),
              const SizedBox(width: 10),
              ProtoIconButton(Icons.close_rounded, tooltip: 'Close', onTap: () => Navigator.of(context).maybePop()),
            ]),
          ),
          Flexible(child: body),
          if (footer != null) ...[
            const SizedBox(height: 12),
            footer,
          ],
        ],
      ),
    ),
  );
  if (!fullBleed) return content;
  return LayoutBuilder(
    builder: (context, c) => OverflowBox(
      fit: OverflowBoxFit.deferToChild,
      minWidth: c.maxWidth + 40,
      maxWidth: c.maxWidth + 40,
      child: content,
    ),
  );
}

/// `.field>span`: a small bold label above a form control.
Widget formLabel(String t) {
  final style = AppText.sans(size: 12, weight: FontWeight.w700, color: AppColors.ink2);
  final required = t.endsWith(' *');
  return Padding(
    padding: const EdgeInsets.only(bottom: 6, top: 14),
    child: required
        ? Text.rich(TextSpan(children: [
            TextSpan(text: t.substring(0, t.length - 2), style: style),
            TextSpan(text: ' *', style: style.copyWith(color: AppColors.danger)),
          ]))
        : Text(t, style: style),
  );
}

/// `.input`: 48px white field, 14px corners, 1.5px hairline (green when focused).
InputDecoration protoInputDecoration({String? hint, Widget? prefixIcon, Widget? suffixIcon, bool filled = true, Color fill = Colors.white, EdgeInsetsGeometry? contentPadding}) => InputDecoration(
      hintText: hint,
      hintStyle: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink3),
      filled: filled,
      fillColor: fill,
      isDense: true,
      prefixIcon: prefixIcon,
      suffixIcon: suffixIcon,
      contentPadding: contentPadding ?? const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: AppColors.line, width: 1.5)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: AppColors.line, width: 1.5)),
      disabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: AppColors.line, width: 1.5)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: AppColors.evaGreen, width: 1.5)),
    );

/// Text style inside `.input`.
TextStyle get protoInputText => AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink);

Widget formInput(TextEditingController c, {String? hint, TextInputType? keyboard, int maxLines = 1, List<TextInputFormatter>? formatters, ValueChanged<String>? onChanged}) => TextField(
      controller: c,
      keyboardType: keyboard,
      maxLines: maxLines,
      inputFormatters: formatters,
      onChanged: onChanged,
      style: protoInputText,
      decoration: protoInputDecoration(hint: hint),
    );

Widget formSelect<T>({required T? value, required String placeholder, required List<(T, String)> options, required ValueChanged<T> onChanged}) {
  return Builder(builder: (context) {
    final label = value == null ? placeholder : (options.where((o) => o.$1 == value).isEmpty ? placeholder : options.firstWhere((o) => o.$1 == value).$2);
    return PopupMenuButton<T>(
      onSelected: onChanged,
      position: PopupMenuPosition.under,
      constraints: const BoxConstraints(maxHeight: 360),
      color: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      // With nothing to choose (e.g. no products set up) it still opens and
      // says "No data", as the web's dropdowns do, instead of ignoring the tap.
      itemBuilder: (_) => options.isEmpty
          ? [
              PopupMenuItem<T>(
                enabled: false,
                height: 84,
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.inbox_outlined, size: 28, color: AppColors.ink4),
                      const SizedBox(height: 6),
                      Text('No data', style: AppText.sans(size: 13, weight: FontWeight.w500, color: AppColors.ink3)),
                    ],
                  ),
                ),
              ),
            ]
          : [for (final o in options) PopupMenuItem(value: o.$1, child: Text(o.$2, style: protoInputText))],
      child: _ProtoSelectBox(label: label, placeholder: value == null),
    );
  });
}

/// A phone country-code select (digits only, e.g. `91`) that opens the
/// searchable list of every country, like the web's searchable dropdown.
Widget formCountryCodeSelect({required String code, required ValueChanged<String> onChanged}) {
  return Builder(builder: (context) {
    final name = CountryCodesHelper.countryNames[int.tryParse(code)];
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => showSharedCountryCodePicker(context, code, onChanged),
      child: _ProtoSelectBox(label: name == null ? '+$code' : '+$code $name'),
    );
  });
}

/// The closed look of a `select.input`: value (or muted placeholder) and a chevron.
class _ProtoSelectBox extends StatelessWidget {
  final String label;
  final bool placeholder;
  const _ProtoSelectBox({required this.label, this.placeholder = false});

  @override
  Widget build(BuildContext context) => Container(
        height: 48,
        padding: const EdgeInsets.only(left: 14, right: 12),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: AppColors.line, width: 1.5)),
        child: Row(children: [
          Expanded(
            child: Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppText.sans(size: 14, weight: FontWeight.w500, color: placeholder ? AppColors.ink3 : AppColors.ink)),
          ),
          const SizedBox(width: 8),
          const Icon(Icons.keyboard_arrow_down_rounded, size: 20, color: AppColors.ink3),
        ]),
      );
}

/// `.bsheet`: white, 28px top corners, a soft upward shadow.
const BoxDecoration protoSheetDecoration = BoxDecoration(
  color: AppColors.surface,
  borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
  boxShadow: [BoxShadow(color: Color(0x3309180E), blurRadius: 40, offset: Offset(0, -12))],
);

/// The new UI's confirm dialog (`confirmBox`): a heading-font title, the
/// message, then a soft cancel and a primary (or danger) action on the right.
Widget protoConfirmDialog({
  required String title,
  required String text,
  required String cancelLabel,
  required VoidCallback onCancel,
  required String okLabel,
  required VoidCallback onOk,
  bool danger = false,
}) =>
    Dialog(
      backgroundColor: AppColors.surface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 25),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 340),
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: AppText.display(size: 19, weight: FontWeight.w700, letterSpacing: -0.4, color: AppColors.ink)),
              const SizedBox(height: 12),
              Text(text, style: AppText.sans(size: 12.5, weight: FontWeight.w500, color: AppColors.ink2, height: 1.5)),
              const SizedBox(height: 18),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  ProtoButton.soft(cancelLabel, small: true, onTap: onCancel),
                  const SizedBox(width: 8),
                  danger ? ProtoButton.danger(okLabel, small: true, onTap: onOk) : ProtoButton(okLabel, small: true, onTap: onOk),
                ],
              ),
            ],
          ),
        ),
      ),
    );

/// `.btn.primary.block` at the foot of a sheet.
Widget primaryButton(BuildContext context, String label, VoidCallback onTap, {IconData? icon}) => Padding(
      padding: EdgeInsets.fromLTRB(20, 14, 20, 14 + MediaQuery.of(context).padding.bottom),
      child: ProtoButton(label, icon: icon, block: true, onTap: onTap),
    );

// ---------------------------------------------------------------------------
// New / Edit Lead form
// ---------------------------------------------------------------------------

/// Lead Source when Lead Settings lists none — my.askeva.io's own fallback.
const kWebDefaultLeadSources = ['Website', 'Referral', 'Social Media'];

/// The Lead Source choices, as on my.askeva.io: the sources configured in
/// Lead Settings (else the web's three), plus [current] — the lead's own
/// source — when it isn't one of them, so editing keeps it.
List<String> leadSourceOptions(List<String> configured, String? current) {
  final list = [...(configured.isNotEmpty ? configured : kWebDefaultLeadSources)];
  final c = current?.trim() ?? '';
  if (c.isNotEmpty && !list.contains(c)) list.add(c);
  return list;
}

Future<bool?> showLeadForm(
  BuildContext context, {
  LeadDto? lead,
  required List<String> companies,
  required List<String> sources,
  required List<String> agents,
}) =>
    showAppSheet<bool>(context, _LeadForm(lead: lead, companies: companies, sources: sources, agents: agents));

/// The Add / Edit Lead form's field order, as on the web's "Add New Lead":
/// Source, Assigned, Status and Tags first, then Name, Company, Mobile (the
/// country code sits with it), Email, and the rest. Fields the app doesn't
/// know (custom fields) follow in their configured order.
List<Map<String, dynamic>> orderLeadFormFields(List<Map<String, dynamic>> fields) {
  int rank(Map<String, dynamic> f) {
    final n = (f['fieldName'] ?? f['name'] ?? f['fieldKey'] ?? '').toString().toLowerCase().trim();
    const order = [
      ['source', 'lead source'],
      ['assigned', 'assigned to', 'assignee', 'agent'],
      ['status', 'lead status'],
      ['tags', 'tag'],
      ['name', 'full name', 'lead name'],
      ['company', 'company name'],
      ['country code', 'countrycode', 'country_code'],
      ['mobile', 'mobile number', 'phone'],
      ['email', 'email address', 'email id'],
      ['position', 'designation', 'job title'],
      ['product', 'products'],
      ['address'],
      ['website'],
      ['city'],
      ['lead value', 'leadvalue'],
      ['country'],
      ['description'],
    ];
    for (var i = 0; i < order.length; i++) {
      if (order[i].contains(n)) return i;
    }
    return order.length;
  }

  int configured(Map<String, dynamic> f) => int.tryParse('${f['order'] ?? f['sortOrder'] ?? ''}') ?? 99;

  final indexed = [for (var i = 0; i < fields.length; i++) (i, fields[i])];
  indexed.sort((a, b) {
    final r = rank(a.$2).compareTo(rank(b.$2));
    if (r != 0) return r;
    final o = configured(a.$2).compareTo(configured(b.$2));
    return o != 0 ? o : a.$1.compareTo(b.$1);
  });
  return [for (final e in indexed) e.$2];
}

class _LeadForm extends StatefulWidget {
  final LeadDto? lead;
  final List<String> companies, sources, agents;
  const _LeadForm({this.lead, required this.companies, required this.sources, required this.agents});
  @override
  State<_LeadForm> createState() => _LeadFormState();
}

class _LeadFormState extends State<_LeadForm> {
  final Map<String, TextEditingController> _controllers = {};
  final Map<String, String?> _dropdownValues = {};
  final List<String> _tags = [];
  final TextEditingController _tagInputCtrl = TextEditingController();
  List<Map<String, dynamic>> _fields = [];
  bool _loadingFields = true;
  bool _saving = false;
  /// The web's "Send new lead alert message to this lead" (off by default).
  bool _newLeadAlert = false;

  List<String> _dynamicAgents = [];
  List<Map<String, dynamic>> _rawAgentsList = [];
  List<String> _dynamicCompanies = [];
  List<String> _dynamicSources = [];

  bool get _isEdit => widget.lead != null && widget.lead!.id.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _initBuiltinControllers();
    _loadFields();
  }

  void _initBuiltinControllers() {
    final builtins = [
      ('Name', 'name'),
      ('Company', 'company'),
      ('Email', 'email'),
      ('Position', 'position'),
      ('Mobile', 'mobile'),
      ('Address', 'address'),
      ('City', 'city'),
      ('Country', 'country'),
      ('Website', 'website'),
      ('Lead Value', 'value'),
      ('Description', 'description'),
    ];
    for (final b in builtins) {
      final key = b.$2;
      if (!_controllers.containsKey(key)) {
        _controllers[key] = TextEditingController(text: getInitialValue(b.$1, key));
      }
    }
    _dropdownValues['countryCode'] = (widget.lead?.countryCode.isNotEmpty == true) ? widget.lead!.countryCode : '+91';
    // A new lead starts as "New Lead", as on the web.
    _dropdownValues['status'] = (widget.lead?.statusRaw.isNotEmpty == true) ? widget.lead!.statusRaw : 'New Lead';
    _dropdownValues['source'] = (widget.lead?.source.isNotEmpty == true) ? widget.lead!.source : null;
    _dropdownValues['assigned'] = widget.lead?.assignedTo;
    _dropdownValues['company'] = (widget.lead?.company.isNotEmpty == true) ? widget.lead!.company : null;
  }

  String getFieldJsonKey(String fieldName) {
    final fn = fieldName.trim().toLowerCase();
    if (fn == 'name' || fn == 'full name' || fn == 'contact name' || fn == 'lead name') return 'name';
    if (fn == 'company' || fn == 'company name' || fn == 'organization' || fn == 'org') return 'company';
    if (fn == 'email' || fn == 'email address') return 'email';
    if (fn == 'status' || fn == 'lead status') return 'status';
    if (fn == 'source' || fn == 'lead source') return 'source';
    if (fn.contains('assign')) return 'assigned';
    if (fn == 'position' || fn == 'role' || fn == 'designation' || fn == 'job title' || fn == 'title') return 'position';
    if (fn.contains('country code') || fn == 'countrycode' || fn == 'country_code') return 'countryCode';
    if (fn == 'mobile' || fn == 'phone' || fn == 'whatsapp' || fn == 'contact' || fn == 'mobile number' || fn == 'phone number') return 'mobile';
    if (fn == 'address' || fn == 'full address' || fn == 'street address') return 'address';
    if (fn == 'city') return 'city';
    if (fn == 'country') return 'country';
    if (fn == 'website' || fn == 'web' || fn == 'website url') return 'website';
    if (fn.contains('value')) return 'value';
    if (fn == 'tags') return 'tags';
    if (fn == 'description' || fn == 'notes' || fn == 'note') return 'description';

    return 'cf_${fn.replaceAll(RegExp(r'[^a-z0-9]+'), '_').replaceAll(RegExp(r'^_+|_+$'), '')}';
  }

  /// JSON key a configured field is stored under. Custom fields use their
  /// `fieldKey` (`custom_...`), as the web does; built-ins map by name.
  String _keyOf(Map<String, dynamic> f) {
    final fieldKey = (f['fieldKey'] ?? '').toString();
    if (isLeadCustomFieldKey(fieldKey)) return fieldKey;
    return getFieldJsonKey((f['fieldName'] ?? f['name'] ?? '').toString());
  }

  String getInitialValue(String fieldName, String key) {
    if (widget.lead == null) return '';
    final l = widget.lead!;
    if (isLeadCustomFieldKey(key)) {
      // Older app builds saved custom values under a name-derived `cf_` key.
      final legacy = getFieldJsonKey(fieldName);
      final raw = l.rawJson ?? const <String, dynamic>{};
      final v = raw[key] ?? (legacy.startsWith('cf_') ? raw[legacy] : null);
      return v?.toString() ?? '';
    }
    final nameLower = fieldName.trim().toLowerCase();
    final keyLower = key.trim().toLowerCase();

    if (keyLower == 'name' || nameLower == 'name' || nameLower == 'full name' || nameLower == 'lead name') return l.name;
    if (keyLower == 'company' || nameLower == 'company' || nameLower == 'company name' || nameLower == 'organization') return l.company;
    if (keyLower == 'email' || nameLower == 'email' || nameLower == 'email address') return l.email;
    if (keyLower == 'status' || nameLower == 'status' || nameLower == 'lead status') return l.statusRaw.isNotEmpty ? l.statusRaw : 'New';
    if (keyLower == 'source' || nameLower == 'source' || nameLower == 'lead source') return l.source;
    if (keyLower.contains('assign') || nameLower.contains('assign')) return l.assignedTo ?? '';
    if (keyLower == 'position' || nameLower == 'position' || nameLower == 'role' || nameLower == 'designation' || nameLower == 'job title' || nameLower == 'title') return l.position;
    if (keyLower == 'countrycode' || keyLower == 'country_code' || nameLower.contains('country code')) {
      final code = l.countryCode.isNotEmpty ? l.countryCode : '+91';
      final clean = code.replaceAll('+', '').trim();
      return clean.isNotEmpty ? '+$clean' : '+91';
    }
    if (keyLower == 'mobile' || keyLower == 'phone' || nameLower == 'mobile' || nameLower == 'phone' || nameLower == 'mobile number' || nameLower == 'phone number' || nameLower == 'whatsapp') return l.mobile;
    if (keyLower == 'address' || nameLower == 'address' || nameLower == 'full address') return l.address;
    if (keyLower == 'city' || nameLower == 'city') return l.city;
    if (keyLower == 'country' || nameLower == 'country') return l.country;
    if (keyLower == 'website' || nameLower == 'website' || nameLower == 'web') return l.website;
    if (keyLower == 'value' || nameLower.contains('value')) return l.value?.toString() ?? '';
    if (keyLower == 'description' || nameLower == 'description' || nameLower == 'notes' || nameLower == 'note') return l.description;

    return l.rawJson?[key]?.toString() ?? l.rawJson?[fieldName]?.toString() ?? '';
  }

  List<Map<String, dynamic>> _defaultFallbackFields() => [
    {'fieldName': 'Name', 'fieldKey': 'name', 'fieldType': 'input', 'displayInTable': true, 'mandatory': true},
    {'fieldName': 'Company', 'fieldKey': 'company', 'fieldType': 'input', 'displayInTable': true, 'mandatory': false},
    {'fieldName': 'Email', 'fieldKey': 'email', 'fieldType': 'input', 'displayInTable': true, 'mandatory': false},
    {'fieldName': 'Position', 'fieldKey': 'position', 'fieldType': 'input', 'displayInTable': true, 'mandatory': false},
    {'fieldName': 'Mobile', 'fieldKey': 'mobile', 'fieldType': 'input', 'displayInTable': true, 'mandatory': true},
    {'fieldName': 'Country Code', 'fieldKey': 'countryCode', 'fieldType': 'select', 'displayInTable': true, 'mandatory': true, 'options': ['+91', '+1', '+44', '+971', '+61', '+65']},
    {'fieldName': 'Address', 'fieldKey': 'address', 'fieldType': 'input', 'displayInTable': true, 'mandatory': false},
    {'fieldName': 'City', 'fieldKey': 'city', 'fieldType': 'input', 'displayInTable': true, 'mandatory': false},
    {'fieldName': 'Country', 'fieldKey': 'country', 'fieldType': 'input', 'displayInTable': true, 'mandatory': false},
    {'fieldName': 'Website', 'fieldKey': 'website', 'fieldType': 'input', 'displayInTable': true, 'mandatory': false},
    {'fieldName': 'Source', 'fieldKey': 'source', 'fieldType': 'select', 'displayInTable': true, 'mandatory': true, 'options': kWebDefaultLeadSources},
    {'fieldName': 'Status', 'fieldKey': 'status', 'fieldType': 'select', 'displayInTable': true, 'mandatory': true, 'options': ['New', 'Contacted', 'Qualified', 'Lost']},
    {'fieldName': 'Assigned', 'fieldKey': 'assigned', 'fieldType': 'select', 'displayInTable': true, 'mandatory': false},
    {'fieldName': 'Description', 'fieldKey': 'description', 'fieldType': 'textarea', 'displayInTable': true, 'mandatory': false},
  ];

  List<Map<String, dynamic>> _reorderFields(List<Map<String, dynamic>> fields) => orderLeadFormFields(fields);

  Future<void> _loadFields() async {
    List<Map<String, dynamic>> res = [];
    try {
      res = await AppScope.of(context).leads.fetchLeadFields();
    } catch (_) {}

    if (res.isEmpty) {
      res = _defaultFallbackFields();
    }

    res = _reorderFields(res);

    if (!mounted) return;
      
    // Load agents dynamically (ONLY Lead-accessed active agents)
    List<String> agentsList = [];
    try {
      final agentsRepo = AppScope.of(context).agents;
      final agentsData = await agentsRepo.fetchAgents();
      _rawAgentsList = agentsData;

      for (final a in agentsData) {
        final agentName = getAgentDisplayName(a);
        if (agentName.isEmpty) continue;

        if (isLeadPermittedAgent(a)) {
          if (!agentsList.contains(agentName)) {
            agentsList.add(agentName);
          }
        }
      }

      if (widget.lead?.assignedTo != null && widget.lead!.assignedTo!.isNotEmpty) {
        if (!agentsList.contains(widget.lead!.assignedTo!)) {
          agentsList.insert(0, widget.lead!.assignedTo!);
        }
      }
    } catch (_) {}
    
    // Load companies and sources dynamically from leadFields options
    List<String> companiesList = [];
    try {
      Map<String, dynamic>? companyField;
      for (final e in res) {
        final keyStr = (e['fieldKey'] ?? e['fieldName'] ?? e['name'] ?? '').toString().toLowerCase();
        if (keyStr == 'company') {
          companyField = e;
          break;
        }
      }
      if (companyField != null) {
        companiesList = (companyField['options'] as List?)?.map((e) => e.toString()).toList() ?? [];
      }
    } catch (_) {}
    
    List<String> sourcesList = [];
    try {
      Map<String, dynamic>? sourceField;
      for (final e in res) {
        final keyStr = (e['fieldKey'] ?? e['fieldName'] ?? e['name'] ?? '').toString().toLowerCase();
        if (keyStr == 'source') {
          sourceField = e;
          break;
        }
      }
      if (sourceField != null) {
        sourcesList = (sourceField['options'] as List?)?.map((e) => e.toString()).toList() ?? [];
      }
    } catch (_) {}

    if (mounted) {
      setState(() {
        _fields = res;
        _dynamicAgents = agentsList;
        _dynamicCompanies = companiesList;
        _dynamicSources = sourcesList;
        for (final f in _fields) {
          final name = (f['fieldName'] ?? f['name'] ?? '').toString();
          if (name.isEmpty) continue;
          final key = _keyOf(f);
          final type = (f['fieldType'] ?? 'input').toString().toLowerCase();

          final initial = getInitialValue(name, key);
          if (type == 'select' || type == 'dropdown') {
            if (initial.isNotEmpty) {
              _dropdownValues[key] = initial;
            }
          } else {
            if (!_controllers.containsKey(key)) {
              _controllers[key] = TextEditingController(text: initial);
            } else if (initial.isNotEmpty && _controllers[key]!.text.isEmpty) {
              _controllers[key]!.text = initial;
            }
          }
        }

        if (widget.lead != null && widget.lead!.tags.isNotEmpty) {
          _tags.addAll(widget.lead!.tags);
        }

        final ccVal = _dropdownValues['countryCode'];
        if (ccVal == null || ccVal.isEmpty || ccVal == 'Code' || !ccVal.startsWith('+')) {
          final clean = (ccVal ?? '91').replaceAll('+', '').trim();
          _dropdownValues['countryCode'] = clean.isNotEmpty ? '+$clean' : '+91';
        }
        if (_dropdownValues['status'] == null || _dropdownValues['status']!.isEmpty) {
          _dropdownValues['status'] = 'New Lead';
        }

        _loadingFields = false;
      });
    }
  }

  @override
  void dispose() {
    for (final ctrl in _controllers.values) {
      ctrl.dispose();
    }
    _tagInputCtrl.dispose();
    super.dispose();
  }

  bool _isFieldShown(String name) {
    final f = _fields.firstWhere((e) => (e['fieldName'] ?? e['name'] ?? '') == name, orElse: () => const {});
    if (f.isEmpty) return true;
    return f['displayInTable'] == true;
  }

  bool _isFieldRequired(String name) {
    final search = name.trim().toLowerCase();
    if (search == 'country code' || search == 'countrycode' || search == 'country_code') return true;
    final f = _fields.firstWhere(
      (e) => (e['fieldName'] ?? e['name'] ?? e['fieldKey'] ?? '').toString().trim().toLowerCase() == search,
      orElse: () => const {},
    );
    if (f.isNotEmpty) {
      return f['mandatory'] == true || f['isMandatory'] == true || f['required'] == true;
    }
    if (search == 'website' || search == 'website url' || search == 'web') return false;
    return false;
  }

  Future<void> _save() async {
    final nameVal = _controllers['name']?.text.trim() ?? '';
    final mobileVal = _controllers['mobile']?.text.trim() ?? '';
    final codeVal = _dropdownValues['countryCode'] ?? '';
    final assignedVal = _dropdownValues['assigned'] ?? '';
    final statusVal = _dropdownValues['status'] ?? '';
    final sourceVal = _dropdownValues['source'] ?? '';
    final descVal = _controllers['description']?.text.trim() ?? '';

    if (_isFieldShown('Name') && _isFieldRequired('Name') && nameVal.isEmpty) {
      appToast(context, 'Enter the lead name');
      return;
    }
    if (_isFieldShown('Description') && _isFieldRequired('Description') && descVal.isEmpty) {
      appToast(context, 'Enter the description');
      return;
    }
    if (_isFieldShown('Mobile')) {
      if (_isFieldRequired('Mobile') && mobileVal.isEmpty) {
        appToast(context, 'Enter a valid mobile number');
        return;
      }
      if (mobileVal.isNotEmpty) {
        String digitsOnly = mobileVal.replaceAll(RegExp(r'[^\d]'), '');
        // Auto-sanitize country code prefixes if concatenated into mobile string
        if (codeVal == '+91' && digitsOnly.length == 12 && digitsOnly.startsWith('91')) {
          digitsOnly = digitsOnly.substring(2);
          _controllers['mobile']?.text = digitsOnly;
        } else if (codeVal == '+1' && digitsOnly.length == 11 && digitsOnly.startsWith('1')) {
          digitsOnly = digitsOnly.substring(1);
          _controllers['mobile']?.text = digitsOnly;
        } else if (codeVal == '+44' && digitsOnly.length == 12 && digitsOnly.startsWith('44')) {
          digitsOnly = digitsOnly.substring(2);
          _controllers['mobile']?.text = digitsOnly;
        } else if (codeVal == '+971' && digitsOnly.length == 12 && digitsOnly.startsWith('971')) {
          digitsOnly = digitsOnly.substring(3);
          _controllers['mobile']?.text = digitsOnly;
        } else if (codeVal == '+61' && digitsOnly.length == 11 && digitsOnly.startsWith('61')) {
          digitsOnly = digitsOnly.substring(2);
          _controllers['mobile']?.text = digitsOnly;
        } else if (codeVal == '+65' && digitsOnly.length == 10 && digitsOnly.startsWith('65')) {
          digitsOnly = digitsOnly.substring(2);
          _controllers['mobile']?.text = digitsOnly;
        }

        if (codeVal == '+91' && digitsOnly.length != 10) {
          appToast(context, 'Enter a valid 10-digit mobile number for India');
          return;
        } else if (codeVal == '+1' && digitsOnly.length != 10) {
          appToast(context, 'Enter a valid 10-digit mobile number for USA');
          return;
        } else if (codeVal == '+44' && (digitsOnly.length < 10 || digitsOnly.length > 11)) {
          appToast(context, 'Enter a valid 10 or 11-digit mobile number for UK');
          return;
        } else if (codeVal == '+971' && digitsOnly.length != 9) {
          appToast(context, 'Enter a valid 9-digit mobile number for UAE');
          return;
        } else if (codeVal == '+61' && digitsOnly.length != 9) {
          appToast(context, 'Enter a valid 9-digit mobile number for Australia');
          return;
        } else if (codeVal == '+65' && digitsOnly.length != 8) {
          appToast(context, 'Enter a valid 8-digit mobile number for Singapore');
          return;
        } else if (digitsOnly.length < 7 || digitsOnly.length > 15) {
          appToast(context, 'Enter a valid mobile number (7-15 digits)');
          return;
        }
      }
    }
    if (_isFieldShown('Assigned') && _isFieldRequired('Assigned') && assignedVal.isEmpty) {
      appToast(context, 'Select an assigned person');
      return;
    }
    if (assignedVal.isEmpty && statusVal != 'New' && statusVal != 'New Lead' && statusVal.isNotEmpty) {
      appToast(context, 'Assign an agent before setting a status');
      return;
    }
    if (_isFieldShown('Status') && _isFieldRequired('Status') && statusVal.isEmpty) {
      appToast(context, 'Select a status');
      return;
    }
    if (_isFieldShown('Source') && sourceVal.isEmpty) {
      appToast(context, 'Select a source');
      return;
    }
    if (_isFieldShown('Country Code') && _isFieldRequired('Country Code') && codeVal.isEmpty) {
      appToast(context, 'Select a country code');
      return;
    }

    final builtinsMapping = [
      ('Website', 'website', 'website URL'),
      ('Email', 'email', 'email address'),
      ('Company', 'company', 'company'),
      ('Position', 'position', 'position'),
      ('Address', 'address', 'address'),
      ('City', 'city', 'city'),
      ('Lead Value', 'value', 'lead value'),
      ('Country', 'country', 'country'),
      ('Description', 'description', 'description'),
    ];

    for (final opt in builtinsMapping) {
      final fName = opt.$1;
      final fKey = opt.$2;
      final label = opt.$3;
      if (_isFieldShown(fName) && _isFieldRequired(fName)) {
        final compText = _controllers['company']?.text.trim() ?? '';
        final val = fKey == 'company' ? (compText.isNotEmpty ? compText : _dropdownValues['company']) : _controllers[fKey]?.text.trim();
        if (val == null || val.isEmpty) {
          appToast(context, 'Enter $label');
          return;
        }
      }
    }

    for (final f in _fields) {
      final isMandatory = f['mandatory'] == true || f['isMandatory'] == true || f['required'] == true;
      if (!isMandatory) continue;
      final name = (f['fieldName'] ?? f['name'] ?? '').toString();
      final key = _keyOf(f);
      final isSelect = (f['fieldType'] ?? '') == 'select';
      final val = isSelect ? _dropdownValues[key] : _controllers[key]?.text.trim();
      if (val == null || val.isEmpty) {
        appToast(context, 'Please enter $name');
        return;
      }
    }

    AppNav? nav;
    try {
      nav = AppNav.of(context);
    } catch (_) {}
    final repo = AppScope.of(context).leads;
    final navigator = Navigator.of(context);
    setState(() => _saving = true);

    final rawCc = codeVal.replaceAll('+', '').trim();
    var cleanCode = rawCc.isEmpty ? '91' : rawCc;
    var digitsOnly = mobileVal.replaceAll(RegExp(r'[^\d]'), '').trim();

    if (cleanCode == '91') {
      if (digitsOnly.startsWith('9191') && digitsOnly.length >= 14) {
        digitsOnly = digitsOnly.substring(4);
      } else if (digitsOnly.startsWith('91') && digitsOnly.length >= 11 && digitsOnly.length <= 13) {
        digitsOnly = digitsOnly.substring(2);
      }
    }

    final assignedEmail = leadAgentEmail(assignedVal, _rawAgentsList, getAgentDisplayName);
    final body = <String, dynamic>{
      'name': nameVal,
      'mobile': digitsOnly,
      'status': statusVal.isEmpty ? 'New Lead' : statusVal,
      'countryCode': cleanCode,
      // The web's defaults for a new lead: source "Website".
      if (sourceVal.isNotEmpty) 'source': sourceVal else if (!_isEdit) 'source': 'Website',
      // As on the web: the agent's email, in both fields. The server sends
      // the Business Alert to this agent; a display name matched no one.
      if (assignedVal.isNotEmpty) 'assigned': assignedEmail,
      if (assignedVal.isNotEmpty) 'assignedAgent': assignedEmail,
      if (!_isEdit) 'isConverted': false,
    };

    void setVal(String fieldName, String key, dynamic value) {
      if (_isFieldShown(fieldName)) {
        if (value != null) body[key] = value;
      } else if (widget.lead != null) {
        final oldVal = widget.lead!.rawJson?[key];
        if (oldVal != null) body[key] = oldVal;
      }
    }

    final companyText = _controllers['company']?.text.trim() ?? '';
    final companyVal = companyText.isNotEmpty ? companyText : _dropdownValues['company'];
    setVal('Company', 'company', companyVal);
    setVal('Position', 'position', _controllers['position']?.text.trim());
    setVal('Email', 'email', _controllers['email']?.text.trim());
    setVal('Address', 'address', _controllers['address']?.text.trim());
    setVal('Website', 'website', _controllers['website']?.text.trim());
    setVal('City', 'city', _controllers['city']?.text.trim());
    final valText = _controllers['value']?.text.trim() ?? _controllers['leadValue']?.text.trim() ?? '';
    final parsedVal = valText.isNotEmpty ? double.tryParse(valText) : null;
    if (parsedVal != null) {
      body['value'] = parsedVal;
      body['leadValue'] = parsedVal;
      body['lead_value'] = parsedVal;
    } else if (widget.lead != null && widget.lead!.value != null) {
      final oldVal = widget.lead!.value;
      body['value'] = oldVal;
      body['leadValue'] = oldVal;
      body['lead_value'] = oldVal;
    }
    setVal('Country', 'country', _controllers['country']?.text.trim());
    setVal('Description', 'description', _controllers['description']?.text.trim());
    setVal('Tags', 'tags', _tags);

    const builtins = ["Name", "Full Name", "Company", "Company Name", "Email", "Status", "Source", "Assigned", "Position", "Designation", "Job Title", "Role", "Country Code", "Mobile", "Mobile Number", "Phone", "Product", "Address", "City", "Country", "Website", "Lead Value", "Tags", "Description"];
    for (final f in _fields) {
      final name = (f['fieldName'] ?? f['name'] ?? '').toString();
      final key = _keyOf(f);
      if (!isLeadCustomFieldKey(key) && builtins.contains(name)) continue;
      final isSelect = (f['fieldType'] ?? '') == 'select';
      final val = isSelect ? _dropdownValues[key] : _controllers[key]?.text.trim();
      
      if (f['displayInTable'] == true) {
        if (val != null) body[key] = val;
      } else if (widget.lead != null) {
        final oldVal = widget.lead!.rawJson?[key];
        if (oldVal != null) body[key] = oldVal;
      }
    }

    try {
      if (_isEdit) {
        await repo.updateLead(widget.lead!.id, body);
        appToast(context, 'Lead updated successfully!', isSuccess: true);
      } else {
        await repo.createLead(body, sendAlert: _newLeadAlert);
        if (!mounted) return;
        // As the web does next: give the new lead's WhatsApp chat to its
        // agent (agents with Leads access only, never a superadmin).
        final chatAgentId = leadChatAgentId(assignedEmail, _rawAgentsList);
        final fullMobile = '${body['countryCode'] ?? ''}${body['mobile'] ?? ''}'.replaceAll(RegExp(r'\D'), '');
        if (chatAgentId != null && (body['mobile'] ?? '').toString().isNotEmpty) {
          try {
            await AppScope.of(context).chat.assignAgents(fullMobile, [chatAgentId]);
          } catch (_) {}
          if (!mounted) return;
        }
        appToast(context, 'Lead created successfully!', isSuccess: true);
        if (_newLeadAlert && (body['mobile'] ?? '').toString().isNotEmpty) appToast(context, 'New lead alert sent!', isSuccess: true);
      }
      if (!mounted) return;
      navigator.pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      final errMsg = e.toString().replaceFirst('Exception: ', '');
      if (nav != null) {
        nav.toast(errMsg);
      } else {
        appToast(context, errMsg);
      }
    }
  }

  final List<(String, String)> kCountryCodes = const [
    ('+91', '+91 (India)'),
    ('+1', '+1 (USA)'),
    ('+44', '+44 (UK)'),
    ('+971', '+971 (UAE)'),
    ('+61', '+61 (Australia)'),
    ('+65', '+65 (Singapore)'),
  ];

  void _showCompanyPickerModal(BuildContext context, List<String> compOpts, TextEditingController companyCtrl) {
    final searchCtrl = TextEditingController();
    List<String> filteredOpts = List.from(compOpts);

    // Picks [val], adding it to the list first when it is new.
    void choose(BuildContext ctx, String val, {bool isNew = false}) {
      setState(() {
        if (isNew && !_dynamicCompanies.contains(val) && !widget.companies.contains(val)) {
          _dynamicCompanies.add(val);
        }
        companyCtrl.text = val;
        _dropdownValues['company'] = val;
      });
      Navigator.of(ctx).pop();
      if (isNew) appToast(context, 'Company "$val" added', isSuccess: true);
    }

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) {
          final mq = MediaQuery.of(ctx);
          final typed = searchCtrl.text.trim();
          // Typing a name that isn't in the list offers to add it, so search
          // and add share one box.
          final canAdd = typed.isNotEmpty && !compOpts.any((c) => c.toLowerCase() == typed.toLowerCase());
          return Container(
            // Clear of the keyboard and of the phone's navigation bar.
            padding: EdgeInsets.only(bottom: mq.viewInsets.bottom + mq.viewPadding.bottom + 16),
            constraints: BoxConstraints(maxHeight: mq.size.height * 0.85),
            decoration: protoSheetDecoration,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const ProtoSheetHandle(),
                ProtoSheetHeader('Select or Add Company', onClose: () => Navigator.of(ctx).pop()),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
                  child: ProtoSearchBox(
                    controller: searchCtrl,
                    hint: 'Search or type a new company name',
                    onChanged: (q) {
                      setSt(() {
                        final query = q.trim().toLowerCase();
                        filteredOpts = compOpts.where((c) => c.toLowerCase().contains(query)).toList();
                      });
                    },
                  ),
                ),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                    children: [
                      if (canAdd)
                        Material(
                          key: const ValueKey('company-add-new'),
                          color: AppColors.evaGreen.withValues(alpha: 0.08),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                            side: BorderSide(color: AppColors.evaGreen.withValues(alpha: 0.35)),
                          ),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(12),
                            onTap: () => choose(ctx, typed, isNew: true),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                              child: Row(
                                children: [
                                  Container(
                                    width: 30,
                                    height: 30,
                                    decoration: const BoxDecoration(color: AppColors.evaGreen, shape: BoxShape.circle),
                                    child: const Icon(Icons.add_rounded, color: Colors.white, size: 18),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text('Add "$typed"', maxLines: 1, overflow: TextOverflow.ellipsis,
                                            style: AppText.sans(size: 14, weight: FontWeight.w700, color: AppColors.evaGreenDeep)),
                                        Text('New company', style: ProtoText.t3()),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      if (canAdd && filteredOpts.isNotEmpty) const SizedBox(height: 8),
                      for (var i = 0; i < filteredOpts.length; i++) ...[
                        if (i > 0) const Divider(height: 1, color: AppColors.line2),
                        ListTile(
                          dense: true,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                          leading: const Icon(Icons.business_rounded, size: 18, color: AppColors.ink3),
                          minLeadingWidth: 20,
                          title: Text(filteredOpts[i], style: AppText.sans(size: 14, weight: FontWeight.w600, color: AppColors.ink)),
                          trailing: companyCtrl.text == filteredOpts[i]
                              ? const Icon(Icons.check_circle_rounded, color: AppColors.evaGreen, size: 18)
                              : null,
                          onTap: () => choose(ctx, filteredOpts[i]),
                        ),
                      ],
                      if (filteredOpts.isEmpty && !canAdd)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 20),
                          child: Center(
                            child: Text(
                              compOpts.isEmpty ? 'No companies yet. Type a name above to add one.' : 'No matching company found',
                              textAlign: TextAlign.center,
                              style: ProtoText.t3(),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  void _filterAgentsByDepartment(String? dept) {
    if (dept == null || dept.trim().isEmpty) {
      final allNames = _rawAgentsList
          .where((a) => isLeadPermittedAgent(a))
          .map((a) => getAgentDisplayName(a))
          .where((n) => n.isNotEmpty)
          .toSet()
          .toList();
      _dynamicAgents = allNames;
      return;
    }

    final target = dept.trim().toLowerCase();
    final matched = _rawAgentsList.where((a) {
      final deptRaw = a['department'] ?? a['departments'] ?? a['department_field'] ?? a['dept'] ?? '';
      if (deptRaw is List) {
        return deptRaw.any((d) => d.toString().trim().toLowerCase() == target || d.toString().trim().toLowerCase().contains(target));
      }
      final str = deptRaw.toString().trim().toLowerCase();
      return str.isNotEmpty && (str == target || str.contains(target));
    }).toList();

    final names = matched
        .where((a) => isLeadPermittedAgent(a))
        .map((a) => getAgentDisplayName(a))
        .where((n) => n.isNotEmpty)
        .toSet()
        .toList();

    _dynamicAgents = names;
    if (_dropdownValues['assigned'] != null && !names.contains(_dropdownValues['assigned'])) {
      _dropdownValues['assigned'] = null;
    }
  }

  Widget _buildFieldWidget(Map<String, dynamic> f) {
    final name = (f['fieldName'] ?? f['name'] ?? '').toString();
    if (name.isEmpty) return const SizedBox.shrink();
    final key = _keyOf(f);
    final type = (f['fieldType'] ?? 'input').toString().toLowerCase();
    final display = f['displayInTable'] == true;
    final mandatory = f['mandatory'] == true;

    if (!display) return const SizedBox.shrink();

    if (name == 'Country Code') {
      if (_isFieldShown('Mobile')) {
        return const SizedBox.shrink();
      }
      final rawCc = (_dropdownValues[key] ?? '+91').toString().replaceAll('+', '').trim();
      final currentCc = rawCc.isNotEmpty ? '+$rawCc' : '+91';
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          formLabel('$name${mandatory ? " *" : ""}'),
          formSelect<String>(
            value: currentCc,
            placeholder: '+91',
            options: kCountryCodes,
            onChanged: (v) => setState(() => _dropdownValues[key] = v),
          ),
        ],
      );
    }

    if (name == 'Mobile') {
      final showCode = _isFieldShown('Country Code');
      final rawCc = (_dropdownValues['countryCode'] ?? '+91').toString().replaceAll('+', '').trim();
      final currentCc = rawCc.isNotEmpty ? '+$rawCc' : '+91';
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          formLabel('$name${mandatory ? " *" : ""}'),
          if (showCode)
            Row(
              children: [
                Expanded(
                  flex: 2,
                  child: formSelect<String>(
                    value: currentCc,
                    placeholder: '+91',
                    options: kCountryCodes,
                    onChanged: (v) => setState(() => _dropdownValues['countryCode'] = v),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 5,
                  child: formInput(
                    _controllers['mobile']!,
                    hint: 'Enter mobile number',
                    keyboard: TextInputType.phone,
                    formatters: [FilteringTextInputFormatter.digitsOnly],
                  ),
                ),
              ],
            )
          else
            formInput(
              _controllers['mobile']!,
              hint: 'Enter mobile number',
              keyboard: TextInputType.phone,
              formatters: [FilteringTextInputFormatter.digitsOnly],
            ),
        ],
      );
    }

    if (name == 'Status') {
      final isConverted = widget.lead != null && (widget.lead!.isConverted || widget.lead!.statusRaw.toLowerCase() == 'customer' || widget.lead!.statusRaw.toLowerCase() == 'converted');
      final currentStatus = widget.lead?.statusRaw ?? '';
      final isCurrentlyNew = currentStatus.isEmpty || currentStatus.toLowerCase() == 'new' || currentStatus.toLowerCase() == 'new lead';
      final hasAssignee = _dropdownValues['assigned'] != null && _dropdownValues['assigned']!.isNotEmpty;
      // As on the web, status is chosen only once the lead is assigned:
      // until then it stays hidden (and saves as New). A converted lead
      // still shows its locked status.
      if (!hasAssignee && !isConverted) return const SizedBox.shrink();

      final statusField = _fields.firstWhere((e) => (e['fieldName'] ?? e['name'] ?? '') == 'Status', orElse: () => const {});
      final List<String> rawOptions = (statusField['options'] as List?)?.map((e) => e.toString()).toList() ?? const ['New', 'Hot', 'Warm', 'Cold', 'Customer'];

      List<String> statusOptions;
      if (isConverted) {
        statusOptions = const ['Customer'];
      } else if (!isCurrentlyNew) {
        statusOptions = rawOptions.where((s) => s.toLowerCase() != 'new' && s.toLowerCase() != 'new lead').toList();
      } else {
        statusOptions = rawOptions;
      }

      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          formLabel('$name${mandatory ? " *" : ""}'),
          if (isConverted)
            Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 4),
              child: Container(
                height: 48,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  color: AppColors.surface2,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppColors.line, width: 1.5),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.lock_outline_rounded, size: 15, color: AppColors.ink3),
                    const SizedBox(width: 6),
                    Text(
                      'Customer (Converted - Locked)',
                      style: protoInputText,
                    ),
                  ],
                ),
              ),
            )
          else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final s in statusOptions)
                  ProtoChip(
                    label: s,
                    selected: _dropdownValues['status'] == s,
                    onTap: () => setState(() => _dropdownValues['status'] = s),
                  ),
              ],
            ),
        ],
      );
    }

    if (name == 'Assigned') {
      final list = _dynamicAgents.isNotEmpty ? _dynamicAgents : widget.agents;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          formLabel('Assigned To${mandatory ? " *" : ""}'),
          formSelect<String>(
            value: _dropdownValues['assigned'],
            placeholder: 'Select agent',
            options: [for (final a in list) (a, a)],
            onChanged: (v) {
              setState(() {
                _dropdownValues['assigned'] = v;
                if (v.isEmpty) {
                  _dropdownValues['status'] = 'New Lead';
                }
              });
            },
          ),
        ],
      );
    }

    if (name == 'Source') {
      // The configured sources (or the web's three), nothing app-only.
      final currentSource = _dropdownValues['source'] ?? widget.lead?.source ?? '';
      final list = leadSourceOptions(_dynamicSources, currentSource);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          formLabel('Lead Source *'),
          formSelect<String>(
            value: currentSource.isEmpty ? null : currentSource,
            placeholder: 'Select source',
            options: [for (final s in list) (s, s)],
            onChanged: (v) => setState(() => _dropdownValues['source'] = v),
          ),
        ],
      );
    }

    if (name == 'Company') {
      final List<String> compOpts = List<String>.from(_dynamicCompanies.isNotEmpty ? _dynamicCompanies : widget.companies);
      final companyCtrl = _controllers['company'] ??= TextEditingController(text: getInitialValue(name, key));

      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          formLabel('$name${mandatory ? " *" : ""}'),
          TextField(
            controller: companyCtrl,
            style: protoInputText,
            decoration: protoInputDecoration(
              hint: 'Select or search company',
              suffixIcon: IconButton(
                icon: const Icon(Icons.keyboard_arrow_down_rounded, color: AppColors.ink3, size: 20),
                onPressed: () => _showCompanyPickerModal(context, compOpts, companyCtrl),
              ),
            ),
            onTap: () => _showCompanyPickerModal(context, compOpts, companyCtrl),
          ),
        ],
      );
    }

    if (name == 'Tags') {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          formLabel('$name${mandatory ? " *" : ""}'),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _tagInputCtrl,
                  style: protoInputText,
                  decoration: protoInputDecoration(hint: 'Add tag'),
                  onSubmitted: (val) {
                    final t = val.trim();
                    if (t.isNotEmpty && !_tags.contains(t)) {
                      setState(() {
                        _tags.add(t);
                        _tagInputCtrl.clear();
                      });
                    }
                  },
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                onPressed: () {
                  final t = _tagInputCtrl.text.trim();
                  if (t.isNotEmpty && !_tags.contains(t)) {
                    setState(() {
                      _tags.add(t);
                      _tagInputCtrl.clear();
                    });
                  }
                },
                tooltip: 'Add tag',
                icon: const Icon(Icons.add_circle_outline_rounded, color: AppColors.evaGreen),
              ),
            ],
          ),
          if (_tags.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: _tags.map((t) => Container(
                height: 28,
                padding: const EdgeInsets.fromLTRB(10, 0, 4, 0),
                decoration: BoxDecoration(color: AppColors.evaGreen50, borderRadius: BorderRadius.circular(999), border: Border.all(color: AppColors.evaGreen200)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Text(t, style: AppText.sans(size: 11.5, weight: FontWeight.w600, color: AppColors.evaGreenDark)),
                  const SizedBox(width: 3),
                  InkWell(
                    onTap: () => setState(() => _tags.remove(t)),
                    customBorder: const CircleBorder(),
                    child: const Padding(padding: EdgeInsets.all(2), child: Icon(Icons.close_rounded, size: 14, color: AppColors.evaGreenDark)),
                  ),
                ]),
              )).toList(),
            ),
          ],
        ],
      );
    }

    if (type == 'select' || type == 'dropdown') {
      final opts = ((f['options'] as List?) ?? []).map((e) => e.toString()).toList();
      final isDeptField = name.toLowerCase().contains('department');
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          formLabel('$name${mandatory ? " *" : ""}'),
          formSelect<String>(
            value: _dropdownValues[key],
            placeholder: 'Select $name',
            options: [for (final o in opts) (o, o)],
            onChanged: (v) {
              setState(() {
                _dropdownValues[key] = v;
                if (isDeptField) {
                  _filterAgentsByDepartment(v);
                }
              });
            },
          ),
        ],
      );
    }

    if (type == 'textarea') {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          formLabel('$name${mandatory ? " *" : ""}'),
          formInput(_controllers[key] ??= TextEditingController(text: getInitialValue(name, key)), hint: 'Enter $name', maxLines: 3),
        ],
      );
    }

    if (type == 'date') {
      final dateCtrl = _controllers[key] ??= TextEditingController(text: getInitialValue(name, key));
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          formLabel('$name${mandatory ? " *" : ""}'),
          GestureDetector(
            onTap: () async {
              final initialDate = DateTime.tryParse(dateCtrl.text) ?? DateTime.now();
              final picked = await showDatePicker(
                context: context,
                initialDate: initialDate,
                firstDate: DateTime(1900),
                lastDate: DateTime(2100),
              );
              if (picked != null) {
                setState(() {
                  dateCtrl.text = "${picked.year}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}";
                });
              }
            },
            child: AbsorbPointer(
              child: formInput(dateCtrl, hint: 'YYYY-MM-DD'),
            ),
          ),
        ],
      );
    }

    TextInputType? keyboard;
    List<TextInputFormatter>? formatters;
    if (name == 'Email') {
      keyboard = TextInputType.emailAddress;
    } else if (name == 'Lead Value' || type == 'number') {
      keyboard = TextInputType.number;
      formatters = [FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d*'))];
    } else if (key == 'name') {
      // Name fields only allow letters and spaces — no digits or special characters.
      formatters = [FilteringTextInputFormatter.allow(RegExp(r"[a-zA-Z\s]"))];
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        formLabel('$name${mandatory ? " *" : ""}'),
        formInput(
          _controllers[key] ??= TextEditingController(text: getInitialValue(name, key)),
          hint: 'Enter $name',
          keyboard: keyboard,
          formatters: formatters,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loadingFields) {
      return sheetScaffold(
        context,
        fullBleed: true,
        title: _isEdit ? 'Edit Lead' : 'New Lead',
        icon: Icons.person_add_alt_1_rounded,
        body: const SizedBox(
          height: 200,
          child: SkeletonForm(fields: 3, button: false, padding: EdgeInsets.symmetric(horizontal: 20)),
        ),
      );
    }

    return sheetScaffold(
      context,
      fullBleed: true,
      title: _isEdit ? 'Edit Lead' : 'New Lead',
      icon: Icons.person_add_alt_1_rounded,
      body: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final f in _fields)
              _buildFieldWidget(f),
            // New leads only, as on the web: the server sends the lead the
            // New Lead Creation Alert template when this is on.
            if (!_isEdit) ...[
              const SizedBox(height: 14),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Send new lead alert message to this lead', style: AppText.sans(size: 13.5, weight: FontWeight.w700, color: AppColors.ink)),
                      const SizedBox(height: 4),
                      Text('This will send a welcome message to the new lead using your configured template', style: AppText.sans(size: 12, weight: FontWeight.w500, color: AppColors.ink3)),
                    ]),
                  ),
                  const SizedBox(width: 10),
                  ProtoSwitch(value: _newLeadAlert, onChanged: (_) => setState(() => _newLeadAlert = !_newLeadAlert)),
                ]),
              ),
            ],
          ],
        ),
      ),
      footer: primaryButton(context, _saving ? 'Saving…' : (_isEdit ? 'Save Changes' : 'Create Lead'), _saving ? () {} : _save),
    );
  }
}

// ---------------------------------------------------------------------------
// Reminders
// ---------------------------------------------------------------------------

Future<void> showReminderSheet(BuildContext context, LeadDto lead, {required List<String> agents}) => showAppSheet(context, _ReminderSheet(lead: lead, agents: agents));

class _ReminderSheet extends StatefulWidget {
  final LeadDto lead;
  final List<String> agents;
  const _ReminderSheet({required this.lead, required this.agents});
  @override
  State<_ReminderSheet> createState() => _ReminderSheetState();
}

class _ReminderSheetState extends State<_ReminderSheet> {
  final _desc = TextEditingController();
  DateTime? _when;
  String? _agent;
  List<Map<String, dynamic>> _list = [];
  List<Map<String, dynamic>> _quickReplies = [];
  bool _loading = true;
  // The agents list (for each agent's email and number) and whether the
  // Business Alert is on: a reminder needs both, as on the web.
  List<Map<String, dynamic>> _agentRecords = [];
  bool? _businessAlertOn;
  bool? _businessAlertHasTemplate;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _desc.dispose();
    super.dispose();
  }

  List<String> _dynamicAgents = [];

  Future<void> _load() async {
    try {
      final leadsRepo = AppScope.of(context).leads;
      final agentsRepo = AppScope.of(context).agents;

      final results = await Future.wait([
        leadsRepo.fetchLeadReminders(widget.lead.id),
        leadsRepo.fetchQuickReplies(),
        agentsRepo.fetchLeadAgents().catchError((_) => <Map<String, dynamic>>[]),
        agentsRepo.fetchRoles().catchError((_) => <Map<String, dynamic>>[]),
        // The web's Status column; without it, status falls back to isNotified.
        leadsRepo.fetchRemindersStatus().catchError((_) => null),
        leadsRepo.fetchAlerts().then<Map<String, dynamic>?>((a) => a).catchError((_) => null),
      ]);
      final alerts = results[5] as Map<String, dynamic>?;

      final List<Map<String, dynamic>> agentsData = (results[2] as List).cast<Map<String, dynamic>>();

      final List<String> loadedAgents = [];
      for (final a in agentsData) {
        final agentName = getAgentDisplayName(a);
        if (agentName.isEmpty) continue;

        if (isLeadPermittedAgent(a)) {
          if (!loadedAgents.contains(agentName)) {
            loadedAgents.add(agentName);
          }
        }
      }

      final bool isMockList = widget.agents.length == 4 && widget.agents.contains('Kavya Reddy');
      final List<String> filteredPassedAgents = widget.agents.where((agentName) {
        final match = agentsData.firstWhere(
          (a) => getAgentDisplayName(a) == agentName || (a['email'] ?? '').toString().trim() == agentName,
          orElse: () => <String, dynamic>{},
        );
        if (match.isNotEmpty) return isLeadPermittedAgent(match);
        return true;
      }).toList();

      final List<String> finalAgentList = loadedAgents.isNotEmpty
          ? loadedAgents
          : ((filteredPassedAgents.isNotEmpty && !isMockList) ? filteredPassedAgents : loadedAgents);

      // Default "Set reminder to" to the lead's own assigned agent, matching
      // the web app, instead of leaving it on the empty placeholder — only
      // when that agent is actually present in the selectable list, so the
      // dropdown never gets a value that isn't one of its items. The Leads
      // table's "Assigned" column (and `lead.assignedTo`) holds the agent's
      // EMAIL, not their display name, so matching only by display name
      // (as before) never found a hit — resolve by email first, falling
      // back to a direct name match for any caller that does pass a name.
      final assignedTo = (widget.lead.assignedTo ?? '').trim().toLowerCase();
      String? defaultAgent;
      if (assignedTo.isNotEmpty) {
        for (final a in agentsData) {
          final email = (a['email'] ?? '').toString().trim().toLowerCase();
          if (email.isNotEmpty && email == assignedTo) {
            final displayName = getAgentDisplayName(a);
            if (finalAgentList.contains(displayName)) defaultAgent = displayName;
            break;
          }
        }
        if (defaultAgent == null) {
          for (final a in finalAgentList) {
            if (a.toLowerCase() == assignedTo) {
              defaultAgent = a;
              break;
            }
          }
        }
      }

      if (mounted) {
        setState(() {
          _list = withLeadReminderStatus(results[0] as List<Map<String, dynamic>>, results[4] as Map<String, dynamic>?);
          _quickReplies = results[1] as List<Map<String, dynamic>>;
          _dynamicAgents = finalAgentList;
          _agentRecords = agentsData;
          if (alerts != null) {
            _businessAlertOn = leadBusinessAlertOn(alerts);
            _businessAlertHasTemplate = leadBusinessAlertHasTemplate(alerts);
          }
          _agent ??= defaultAgent;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        appToast(context, 'Failed to load data: ${e.toString().replaceFirst('Exception: ', '')}');
      }
    }
  }

  Future<void> _pick() async {
    final d = await showDatePicker(context: context, firstDate: DateTime.now(), lastDate: DateTime.now().add(const Duration(days: 365)), initialDate: DateTime.now());
    if (d == null || !mounted) return;
    final t = await showTimePicker(context: context, initialTime: TimeOfDay.now());
    if (!mounted) return;
    setState(() => _when = DateTime(d.year, d.month, d.day, t?.hour ?? 9, t?.minute ?? 0));
  }

  bool get _hasAssignee => (widget.lead.assignedTo ?? '').trim().isNotEmpty;

  Future<void> _add() async {
    if (!_hasAssignee) {
      appToast(context, 'Please assign an agent to this lead before setting a reminder', isError: true);
      return;
    }
    final description = _desc.text.trim();
    if (description.isEmpty) {
      appToast(context, 'Enter a reminder description');
      return;
    }
    if (_when == null) {
      appToast(context, 'Pick a date & time');
      return;
    }
    // As on the web: no reminder until the Business Alert is on, because
    // that is the message the reminder is sent with.
    if (_businessAlertOn == false) {
      appToast(context, kReminderNeedsBusinessAlert, isError: true);
      return;
    }
    if (_businessAlertHasTemplate == false) {
      appToast(context, kReminderNeedsBusinessTemplate, isError: true);
      return;
    }
    final chosenAgent = (_agent != null && _agent!.trim().isNotEmpty)
        ? _agent!.trim()
        : widget.lead.assignedTo!.trim();
    // The web saves the agent's email and sends the reminder to that agent's
    // WhatsApp number (`sendTo`); without the number it stays Pending.
    final agent = findLeadAgent(chosenAgent, _agentRecords, getAgentDisplayName);
    final email = leadAgentEmail(chosenAgent, _agentRecords, getAgentDisplayName);
    final sendTo = agent == null ? '' : leadAgentMobile(agent);
    if (sendTo.isEmpty) {
      appToast(context, 'This agent has no mobile number, so the reminder cannot be sent. Add one in Agents first.', isError: true);
      return;
    }

    setState(() => _loading = true);
    try {
      final body = leadReminderBody(
        description: description,
        when: DateTime(_when!.year, _when!.month, _when!.day, _when!.hour, _when!.minute),
        agentEmail: email,
        sendTo: sendTo,
      );
      await AppScope.of(context).leads.addLeadReminder(widget.lead.id, body);
      _desc.clear();
      _when = null;
      _agent = null;
      await _load();
      appToast(context, 'Reminder set');
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        appToast(context, 'Failed to set reminder: ${e.toString().replaceFirst('Exception: ', '')}');
      }
    }
  }

  /// The web's Status tag: Pending / Completed / Failed / Cancelled; tap it
  /// to read a delivery error.
  Widget _reminderStatusPill(Map<String, dynamic> r) {
    final status = parseLeadReminderStatus(r['status']);
    final pill = ProtoPill(status.label, pal: switch (status) {
      LeadReminderStatus.pending => ProtoPal.orange,
      LeadReminderStatus.completed => ProtoPal.green,
      LeadReminderStatus.failed => ProtoPal.red,
      LeadReminderStatus.cancelled => ProtoPal.grey,
    });
    final error = leadReminderErrorText(r['error']);
    if (error == null) return pill;
    return Tooltip(message: error, triggerMode: TooltipTriggerMode.tap, child: pill);
  }

  String _getReminderAgentStr(Map<String, dynamic> r) {
    final val = r['assigned'] ?? r['assignedTo'] ?? r['agent'] ?? r['agentName'] ?? r['assigned_to'] ?? r['agent_name'];
    if (val is Map) {
      final name = (val['name'] ?? val['displayName'] ?? val['email'] ?? val['user'] ?? '').toString().trim();
      if (name.isNotEmpty) return name;
    }
    final str = val?.toString().trim() ?? '';
    if (str.isNotEmpty && str != 'null') return str;
    final leadAssigned = (widget.lead.assignedTo ?? '').trim();
    if (leadAssigned.isNotEmpty && leadAssigned != 'null') return leadAssigned;
    try {
      final sessionUser = (AppScope.of(context).session.username ?? '').trim();
      if (sessionUser.isNotEmpty && sessionUser != 'null') return sessionUser;
    } catch (_) {}
    return 'Unassigned';
  }

  @override
  Widget build(BuildContext context) {
    String fmt(DateTime d) => '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year} · ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    return sheetScaffold(
      context,
      fullBleed: true,
      title: 'Set New Reminder',
      icon: Icons.alarm_rounded,
      body: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: _loading
            ? const SizedBox(
                height: 200,
                child: SkeletonForm(fields: 3, button: false, padding: EdgeInsets.zero),
              )
            : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (!_hasAssignee)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(
                      'Please assign a person to this lead before setting a reminder',
                      style: AppText.sans(size: 11.5, weight: FontWeight.w600, color: AppColors.danger),
                    ),
                  ),
                AnimatedOpacity(
                  opacity: _hasAssignee ? 1.0 : 0.5,
                  duration: const Duration(milliseconds: 150),
                  child: IgnorePointer(
                    ignoring: !_hasAssignee,
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                formLabel('Description *'),
                formInput(_desc, hint: 'Follow up with ${widget.lead.name}…', maxLines: 4),
                formLabel('Quick Replies'),
                formSelect<String>(
                  value: null,
                  placeholder: 'Select a quick reply to insert in description...',
                  options: [
                    if (_quickReplies.isNotEmpty)
                      for (final r in _quickReplies)
                        (r['message']?.toString() ?? r['title']?.toString() ?? '', r['title']?.toString() ?? '')
                    else
                      for (final q in ['Call back', 'Send quotation', 'Follow up', 'Demo'])
                        (q, q)
                  ],
                  onChanged: (val) {
                    if (val != null && val.isNotEmpty) {
                      setState(() {
                        final currentValue = _desc.text;
                        final newValue = currentValue.isNotEmpty
                            ? '$currentValue\n\n--- Additional points ---\n$val'
                            : val;
                        _desc.text = newValue;
                      });
                    }
                  },
                ),
                formLabel('Date & Time *'),
                GestureDetector(
                  onTap: _pick,
                  child: Container(
                    height: 48,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppColors.line, width: 1.5),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            _when == null ? 'mm/dd/yyyy --:-- --' : fmt(_when!),
                            style: AppText.sans(size: 14, weight: FontWeight.w500, color: _when == null ? AppColors.ink2 : AppColors.ink),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const Icon(Icons.calendar_month_outlined, size: 18, color: AppColors.ink2),
                      ],
                    ),
                  ),
                ),
                formLabel('Set reminder to *'),
                formSelect<String>(
                  value: _agent,
                  placeholder: 'Select an agent',
                  options: [for (final a in (_dynamicAgents.isNotEmpty ? _dynamicAgents : widget.agents)) (a, a)],
                  onChanged: (v) => setState(() => _agent = v),
                ),
                    ]),
                  ),
                ),
                const SizedBox(height: 14),
                Text('Reminders', style: AppText.sans(size: 16, weight: FontWeight.w700, color: AppColors.ink)),
                const SizedBox(height: 14),
                if (_list.isEmpty)
                  Text('No reminders found', style: ProtoText.t3())
                else
                  for (var i = 0; i < _list.length; i++)
                    Builder(
                      builder: (context) {
                        final r = _list[i];
                        final desc = r['description']?.toString() ?? r['notes']?.toString() ?? '—';
                        final dateStr = r['date']?.toString() ?? '';
                        final agentStr = _getReminderAgentStr(r);
                        String displayDate = dateStr;
                        final dt = DateTime.tryParse(dateStr)?.toLocal();
                        if (dt != null) {
                          displayDate = fmt(dt);
                        }

                        return Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: AppCard(
                            padding: const EdgeInsets.all(10),
                            child: Row(
                              children: [
                                const ProtoTile(Icons.schedule_rounded, size: 34, pal: (Color(0xFFFDF3E0), Color(0xFFF5A623))),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(desc, style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: AppColors.ink)),
                                      const SizedBox(height: 2),
                                      Text('$displayDate · ${agentStr.isNotEmpty ? "Assigned to $agentStr" : "Unassigned"}', style: ProtoText.t3()),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                _reminderStatusPill(r),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
              ]),
      ),
      footer: primaryButton(context, 'Add Reminder', _loading ? () {} : _add),
    );
  }
}

// ---------------------------------------------------------------------------
// Notes (wired to /leads/{id}/notes)
// ---------------------------------------------------------------------------

Future<void> showNotesSheet(BuildContext context, LeadDto lead) => showAppSheet(context, _NotesSheet(lead: lead));

class _NotesSheet extends StatefulWidget {
  final LeadDto lead;
  const _NotesSheet({required this.lead});
  @override
  State<_NotesSheet> createState() => _NotesSheetState();
}

class _NotesSheetState extends State<_NotesSheet> {
  final _note = TextEditingController();
  List<Map<String, dynamic>> _notes = [];
  bool _loading = true;
  bool _saving = false;
  String _selectedType = 'text';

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

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _note.dispose();
    _recordingTimer?.cancel();
    _audioRecorder.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final n = await AppScope.of(context).leads.fetchLeadNotes(widget.lead.id);
      if (mounted) {
        setState(() {
          _notes = notesNewestFirst(n); // newest first, like the web
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _changeType(String type) {
    if (_recording) {
      _cancelRecording();
    }
    setState(() {
      _selectedType = type;
      _uploadedFileUrl = null;
      _fileName = null;
      _fileSize = null;
      _recordedPath = null;
      _recordingDuration = 0;
      _note.clear();
    });
  }

  Future<void> _pickFile(String type) async {
    // The web's Add Note rules (formats and size limits), see note_upload_rules.dart.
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
        if (mounted) appToast(context, error, isError: true);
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
        if (mounted) appToast(context, 'File uploaded successfully!', isSuccess: true);
      } else {
        setState(() {
          _uploadingFile = false;
          _fileName = null;
          _fileSize = null;
        });
        if (mounted) appToast(context, 'File upload failed.', isError: true);
      }
    } catch (e) {
      setState(() {
        _uploadingFile = false;
        _fileName = null;
        _fileSize = null;
      });
      if (mounted) appToast(context, 'Error picking/uploading file: $e', isError: true);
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
      appToast(context, 'Failed to start recording: $e', isError: true);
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
      appToast(context, 'Failed to stop recording: $e', isError: true);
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
      appToast(context, 'Failed to cancel recording: $e', isError: true);
    }
  }

  Future<void> _add() async {
    setState(() => _saving = true);

    Map<String, dynamic> noteData = {
      'type': _selectedType,
      'timestamp': DateTime.now().millisecondsSinceEpoch,
      'createdAt': DateTime.now().toIso8601String(),
    };

    try {
      if (_selectedType == 'text') {
        final val = _note.text.trim();
        if (val.isEmpty) {
          appToast(context, 'Please enter note content');
          setState(() => _saving = false);
          return;
        }
        noteData['content'] = val;
      } else if (_selectedType == 'audio') {
        if (_audioOption == 'record') {
          if (_recordedPath == null) {
            appToast(context, 'Please record audio first', isError: true);
            setState(() => _saving = false);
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
            appToast(context, 'Please upload audio file first', isError: true);
            setState(() => _saving = false);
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
          appToast(context, 'Please select and upload a file first', isError: true);
          setState(() => _saving = false);
          return;
        }
        noteData['mediaData'] = [
          {
            'name': _fileName ?? 'file',
            'type': '${_selectedType}/${_fileName?.split('.').last ?? 'bin'}',
            'size': _fileSize,
            'url': _uploadedFileUrl,
          }
        ];
      }

      await AppScope.of(context).leads.addLeadNote(widget.lead.id, noteData);
      _note.clear();
      setState(() {
        _recordedPath = null;
        _uploadedFileUrl = null;
        _fileName = null;
        _fileSize = null;
      });
      appToast(context, '${_selectedType[0].toUpperCase() + _selectedType.substring(1)} note added successfully!', isSuccess: true);
      await _load();
    } catch (e) {
      if (mounted) appToast(context, e.toString().replaceFirst('Exception: ', ''), isError: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _deleteNote(dynamic noteId) async {
    if (noteId == null) return;
    // Ask first, as the web does; delete only on Yes.
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => protoConfirmDialog(
        title: 'Delete Note',
        text: 'Are you sure to delete this note?',
        cancelLabel: 'No',
        onCancel: () => Navigator.of(ctx).pop(false),
        okLabel: 'Yes',
        onOk: () => Navigator.of(ctx).pop(true),
        danger: true,
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await AppScope.of(context).leads.deleteLeadNote(widget.lead.id, noteId.toString());
      appToast(context, 'Note deleted successfully!', isSuccess: true);
      await _load();
    } catch (e) {
      if (mounted) appToast(context, e.toString().replaceFirst('Exception: ', ''), isError: true);
    }
  }

  Future<void> _clearAllNotes() async {
    if (_notes.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => protoConfirmDialog(
        title: 'Clear All Notes',
        text: 'Are you sure you want to clear all notes for this lead?',
        cancelLabel: 'Cancel',
        onCancel: () => Navigator.of(ctx).pop(false),
        okLabel: 'Clear All',
        onOk: () => Navigator.of(ctx).pop(true),
        danger: true,
      ),
    );

    if (confirmed != true) return;

    setState(() => _loading = true);
    try {
      final noteIds = _notes.map((n) => (n['id'] ?? n['_id'] ?? '').toString()).where((id) => id.isNotEmpty).toList();
      if (noteIds.isNotEmpty) {
        await AppScope.of(context).leads.bulkDeleteLeadNotes(widget.lead.id, noteIds);
        appToast(context, 'All notes cleared successfully!', isSuccess: true);
      }
      await _load();
    } catch (e) {
      if (mounted) appToast(context, e.toString().replaceFirst('Exception: ', ''), isError: true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _formatDateTime(dynamic raw) {
    if (raw == null) return '';
    try {
      final dt = DateTime.parse(raw.toString()).toLocal(); // UTC from the server
      return '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')} ${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    } catch (_) {
      return raw.toString();
    }
  }

  String _formatDuration(int seconds) {
    final m = (seconds ~/ 60).toString().padLeft(2, '0');
    final s = (seconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }


  Widget _buildNoteContentWidget(Map<String, dynamic> n) {
    final type = (n['type'] ?? 'text').toString().toLowerCase();
    if (type == 'text') {
      return Text(
        (n['content'] ?? n['note'] ?? n['text'] ?? '').toString(),
        style: AppText.sans(size: 13, weight: FontWeight.w500, color: AppColors.ink, height: 1.4),
      );
    } else if (type == 'audio') {
      // A URL, an inline data URI, or {fileUrl}/{url} — as the web reads it.
      final raw = n['audioData'];
      final audioUrl = (raw is Map ? (raw['fileUrl'] ?? raw['url'] ?? '') : (raw ?? '')).toString();
      final audioSource = (n['audioSource'] ?? 'record').toString();
      // Plays right here, like the web's Play Audio — no browser, no download.
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(audioSource == 'record' ? 'Recorded Audio' : 'Uploaded Audio', style: ProtoText.t3()),
          const SizedBox(height: 6),
          LayoutBuilder(
            builder: (context, c) => VoiceMessagePlayer(
              key: ValueKey(audioUrl),
              url: audioUrl,
              width: c.maxWidth.clamp(0.0, 280.0),
            ),
          ),
        ],
      );
    }
    // Image, video or document: previewed inside the app, not in a browser.
    return NoteMediaPreview.fromNote(n);
  }

  Widget _buildFileSelectorZone(String type) {
    String fileLabel = '';
    String acceptedText = '';
    IconData fileIcon = Icons.upload_file_rounded;

    if (type == 'image') {
      fileLabel = 'Choose image file';
      acceptedText = kNoteUploadRules['image']!.hint;
      fileIcon = Icons.image_outlined;
    } else if (type == 'video') {
      fileLabel = 'Choose video file';
      acceptedText = kNoteUploadRules['video']!.hint;
      fileIcon = Icons.videocam_outlined;
    } else if (type == 'document') {
      fileLabel = 'Choose document file';
      acceptedText = kNoteUploadRules['document']!.hint;
      fileIcon = Icons.description_outlined;
    } else if (type == 'audio') {
      fileLabel = 'Choose audio file';
      acceptedText = kNoteUploadRules['audio']!.hint;
      fileIcon = Icons.mic_none_rounded;
    }

    if (_uploadingFile) {
      return Container(
        height: 84,
        width: double.infinity,
        decoration: BoxDecoration(
          color: AppColors.surface2,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFFC9D2C6), width: 1.5),
        ),
        alignment: Alignment.center,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(color: AppColors.evaGreen, strokeWidth: 2),
            ),
            const SizedBox(height: 8),
            Text(
              'Uploading ${_fileName ?? 'file'}...',
              style: AppText.sans(size: 12.5, weight: FontWeight.w500, color: AppColors.ink3),
            ),
          ],
        ),
      );
    }

    if (_uploadedFileUrl != null) {
      return Container(
        padding: const EdgeInsets.fromLTRB(14, 10, 4, 10),
        decoration: BoxDecoration(
          color: const Color(0xFFF5FBEE),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.evaGreen, width: 1.5),
        ),
        child: Row(
          children: [
            Icon(fileIcon, color: AppColors.ink, size: 24),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_fileName ?? 'Uploaded file', maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: AppColors.ink)),
                  if (_fileSize != null)
                    Text('${(_fileSize! / 1024).toStringAsFixed(1)} KB', style: ProtoText.t3()),
                ],
              ),
            ),
            IconButton(
              onPressed: () {
                setState(() {
                  _uploadedFileUrl = null;
                  _fileName = null;
                  _fileSize = null;
                });
              },
              icon: const Icon(Icons.close_rounded, color: AppColors.ink3),
            ),
          ],
        ),
      );
    }

    return _ProtoDropzone(
      icon: Icons.cloud_upload_outlined,
      label: fileLabel,
      hint: acceptedText,
      onTap: () => _pickFile(type),
    );
  }

  Widget _buildInputSection() {
    if (_selectedType == 'text') {
      return formInput(
        _note,
        hint: 'Enter your note here...',
        maxLines: 3,
      );
    }

    if (_selectedType == 'audio') {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Choose Audio Option:', style: AppText.sans(size: 12, weight: FontWeight.w700, color: AppColors.ink2)),
          const SizedBox(height: 6),
          Row(
            children: [
              InkWell(
                onTap: () {
                  if (!_recording) setState(() => _audioOption = 'record');
                },
                child: Row(
                  children: [
                    Radio<String>(
                      value: 'record',
                      groupValue: _audioOption,
                      activeColor: AppColors.evaGreen,
                      onChanged: _recording ? null : (val) => setState(() => _audioOption = val!),
                    ),
                    Text('Record Audio', style: AppText.sans(size: 13, weight: FontWeight.w600, color: AppColors.ink)),
                  ],
                ),
              ),
              const SizedBox(width: 20),
              InkWell(
                onTap: () {
                  if (!_recording) setState(() => _audioOption = 'upload');
                },
                child: Row(
                  children: [
                    Radio<String>(
                      value: 'upload',
                      groupValue: _audioOption,
                      activeColor: AppColors.evaGreen,
                      onChanged: _recording ? null : (val) => setState(() => _audioOption = val!),
                    ),
                    Text('Upload Audio File', style: AppText.sans(size: 13, weight: FontWeight.w600, color: AppColors.ink)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (_audioOption == 'record') ...[
            if (_recording) ...[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: AppColors.surface2,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.line),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.fiber_manual_record, color: AppColors.danger, size: 18),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Rec... ${_formatDuration(_recordingDuration)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.poppins(size: 12.5, weight: FontWeight.w700, color: AppColors.danger),
                      ),
                    ),
                    const SizedBox(width: 4),
                    TextButton(
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: _cancelRecording,
                      child: Text('Cancel', style: AppText.poppins(size: 12.5, color: AppColors.ink3)),
                    ),
                    const SizedBox(width: 6),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.danger,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: _stopRecording,
                      icon: const Icon(Icons.stop, size: 14),
                      label: Text('Stop', style: AppText.poppins(size: 12, weight: FontWeight.bold)),
                    ),
                  ],
                ),
              )
            ] else if (_recordedPath != null) ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.evaGreen50,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.evaGreen200),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.play_circle_fill_rounded, color: AppColors.evaGreenDeep, size: 24),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Audio recorded successfully', style: AppText.poppins(size: 12.5, weight: FontWeight.w700, color: AppColors.evaGreenDeep)),
                          Text('Format: M4A', style: AppText.poppins(size: 11, color: AppColors.ink3)),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => setState(() => _recordedPath = null),
                      icon: const Icon(Icons.close_rounded, color: AppColors.ink3),
                    ),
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

    return _buildFileSelectorZone(_selectedType);
  }

  @override
  Widget build(BuildContext context) {
    (Color, Color) pal(String type) => switch (type.toLowerCase()) {
          'text' => ProtoPal.blue,
          'audio' => ProtoPal.green,
          'image' => ProtoPal.orange,
          'video' => ProtoPal.purple,
          'document' => ProtoPal.sky,
          _ => ProtoPal.grey,
        };
    return sheetScaffold(
      context,
      fullBleed: true,
      title: 'Add New Note',
      icon: Icons.description_outlined,
      body: SizedBox(
        height: MediaQuery.of(context).size.height * 0.6,
        child: CustomScrollView(
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Note Type Selector
                    Text('Select Note Type', style: AppText.sans(size: 16, weight: FontWeight.w700, color: AppColors.ink)),
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final t in _noteTypes)
                          ProtoChip(
                            label: t.$1[0].toUpperCase() + t.$1.substring(1),
                            selected: _selectedType == t.$1,
                            onTap: () => _changeType(t.$1),
                          ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    _buildInputSection(),
                    const SizedBox(height: 14),
                    ProtoButton(
                      _saving ? 'Adding...' : 'Add Note',
                      block: true,
                      busy: _saving,
                      onTap: _saving ? () {} : _add,
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'All Notes (${_notes.length})',
                            style: AppText.sans(size: 16, weight: FontWeight.w700, color: AppColors.ink),
                          ),
                        ),
                        if (_notes.isNotEmpty)
                          GestureDetector(
                            onTap: _clearAllNotes,
                            child: Text(
                              'Clear All Notes',
                              style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: AppColors.danger),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 14),
                  ],
                ),
              ),
            ),
            if (_loading)
              const SliverToBoxAdapter(child: SkeletonCards(count: 4, lines: 1, chips: false, padding: EdgeInsets.symmetric(horizontal: 20)))
            else if (_notes.isEmpty)
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                sliver: SliverToBoxAdapter(child: Text('No notes found', style: ProtoText.t3())),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                sliver: SliverList.builder(
                  itemCount: _notes.length,
                  itemBuilder: (ctx, index) {
                    final n = _notes[index];
                    final type = (n['type'] ?? 'text').toString();
                    final dateTimeStr = _formatDateTime(n['createdAt'] ?? n['date']);

                    return Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: AppCard(
                        padding: const EdgeInsets.all(12),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // `.sno`
                            Container(
                              constraints: const BoxConstraints(minWidth: 26),
                              height: 26,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(color: AppColors.surface3, borderRadius: BorderRadius.circular(999)),
                              child: Text('${index + 1}', style: AppText.sans(size: 11, weight: FontWeight.w800, color: AppColors.ink)),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      ProtoPill(type.toUpperCase(), pal: pal(type)),
                                      const SizedBox(width: 6),
                                      Flexible(child: Text(dateTimeStr, maxLines: 1, overflow: TextOverflow.ellipsis, style: ProtoText.t3())),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  _buildNoteContentWidget(n),
                                ],
                              ),
                            ),
                            IconButton(
                              onPressed: () => _deleteNote(n['id'] ?? n['_id']),
                              tooltip: 'Delete note',
                              visualDensity: VisualDensity.compact,
                              icon: const Icon(Icons.delete_outline_rounded, color: AppColors.ink3, size: 18),
                            ),
                          ],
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
}

/// `.dropzone`: a dashed, page-coloured tap area for picking a file.
class _ProtoDropzone extends StatelessWidget {
  final IconData icon;
  final String label;
  final String? hint;
  final VoidCallback? onTap;
  const _ProtoDropzone({required this.icon, required this.label, this.hint, this.onTap});

  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: onTap,
        child: CustomPaint(
          painter: _DashPainter(),
          child: Container(
            width: double.infinity,
            constraints: const BoxConstraints(minHeight: 84),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: AppColors.surface2, borderRadius: BorderRadius.circular(16)),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 24, color: AppColors.ink3),
                const SizedBox(height: 6),
                Text(label, textAlign: TextAlign.center, style: AppText.sans(size: 12.5, weight: FontWeight.w500, color: AppColors.ink3)),
                if (hint != null) ...[
                  const SizedBox(height: 6),
                  Text(hint!, textAlign: TextAlign.center, style: ProtoText.t3()),
                ],
              ],
            ),
          ),
        ),
      );
}

class _DashPainter extends CustomPainter {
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
        canvas.drawPath(metric.extractPath(dist, dist + 6), paint);
        dist += 10;
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

// ---------------------------------------------------------------------------
// Activity logs (wired to /leads/{id}/audit-logs)
// ---------------------------------------------------------------------------

Future<void> showActivityLogs(BuildContext context, LeadDto lead) => showAppSheet(context, _ActivityLogs(lead: lead));

class _ActivityLogs extends StatefulWidget {
  final LeadDto lead;
  const _ActivityLogs({required this.lead});
  @override
  State<_ActivityLogs> createState() => _ActivityLogsState();
}

class _ActivityLogsState extends State<_ActivityLogs> {
  List<Map<String, dynamic>> _logs = [];
  bool _loading = true;
  final Set<String> _expandedLogIds = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final l = await AppScope.of(context).leads.fetchAuditLogs(widget.lead.id);
      if (mounted) {
        setState(() {
          // The web lists the audit log reversed: the latest activity first.
          _logs = l.reversed.toList();
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// When the activity happened, in local time with the time of day, as the
  /// web shows it (e.g. 09-12-2026 16:20:31).
  String _formatLogTime(dynamic raw) {
    if (raw == null) return '';
    try {
      final dt = DateTime.parse(raw.toString()).toLocal(); // UTC from the server
      String two(int n) => n.toString().padLeft(2, '0');
      return '${two(dt.day)}-${two(dt.month)}-${dt.year} ${two(dt.hour)}:${two(dt.minute)}:${two(dt.second)}';
    } catch (_) {
      return raw.toString();
    }
  }

  /// The web's colour per action, with an icon to match.
  static (IconData, (Color, Color)) _kindLook(LeadActivityKind kind) => switch (kind) {
        LeadActivityKind.created => (Icons.person_add_alt_1_outlined, ProtoPal.green),
        LeadActivityKind.added => (Icons.add_rounded, ProtoPal.blue),
        LeadActivityKind.deleted => (Icons.delete_outline_rounded, ProtoPal.red),
        LeadActivityKind.other => (Icons.edit_outlined, ProtoPal.grey),
      };

  Widget _buildDetailRow(String label, String value) {
    // `kv()`: muted label left, bold value right
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: AppText.sans(size: 13, weight: FontWeight.w500, color: AppColors.ink3)),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: AppText.sans(size: 13, weight: FontWeight.w700, color: AppColors.ink),
            ),
          ),
        ],
      ),
    );
  }

  /// A note's file, opened inside the app like the web shows it in the page:
  /// photos as thumbnails, audio playable here, video and documents in the
  /// in-app viewer.
  Widget _buildMediaItem(String type, dynamic media) {
    if (media is! Map) return const SizedBox.shrink();
    final name = (media['name'] ?? 'File').toString();
    final url = (media['url'] ?? media['fileUrl'] ?? '').toString();

    if (type == 'audio' && url.isNotEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, c) => VoiceMessagePlayer(key: ValueKey(url), url: url, width: c.maxWidth.clamp(0.0, 280.0)),
          ),
          const SizedBox(height: 2),
          Text(name, style: ProtoText.t3()),
        ],
      );
    }

    if (type == 'image' && url.isNotEmpty) {
      return GestureDetector(
        onTap: () => openMedia(context, url, kind: MediaKind.image, fileName: name),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Image.network(
            url,
            width: 96,
            height: 72,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => Container(
              width: 96,
              height: 72,
              color: AppColors.surface3,
              child: const Icon(Icons.image_not_supported_outlined, color: AppColors.ink4),
            ),
          ),
        ),
      );
    }

    final isVideo = type == 'video';
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.line2),
      ),
      child: Row(
        children: [
          Icon(isVideo ? Icons.videocam_outlined : Icons.insert_drive_file_outlined, color: AppColors.ink2, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.sans(size: 12, weight: FontWeight.w700, color: AppColors.ink),
            ),
          ),
          const SizedBox(width: 8),
          if (url.isNotEmpty)
            GestureDetector(
              onTap: () => openMedia(context, url, kind: isVideo ? MediaKind.video : MediaKind.document, fileName: name),
              child: Text(isVideo ? 'Play' : 'Download', style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: AppColors.evaGreenDark)),
            ),
        ],
      ),
    );
  }

  /// "View Details", as on the web: the field's old and new value, the
  /// note's type, text and files, or who and when a reminder is for.
  Widget _buildExpandedDetails(Map<String, dynamic> log) {
    final metadata = log['metadata'] is Map ? log['metadata'] as Map : const {};
    const divider = Divider(height: 16, color: AppColors.line2);

    if (isLeadFieldChange(log)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildDetailRow('Field', leadActivityValue(metadata['field'])),
          divider,
          _buildDetailRow('Old Value', leadActivityValue(metadata['oldValue'])),
          divider,
          _buildDetailRow('Updated Value', leadActivityValue(metadata['newValue'])),
        ],
      );
    }

    if (isLeadNoteActivity(log)) {
      final noteType = (metadata['noteType'] ?? 'text').toString().toLowerCase();
      final media = metadata['mediaData'] is List ? metadata['mediaData'] as List : const [];
      final recordedAudio = noteType == 'audio' && metadata['audioSource'] == 'record';
      final recordedUrl = (metadata['audioData'] is Map ? metadata['audioData']['fileUrl'] : metadata['audioData'])?.toString() ?? '';
      final preview = (metadata['contentPreview'] ?? '').toString().trim();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildDetailRow('Type', noteType.isEmpty ? '—' : noteType[0].toUpperCase() + noteType.substring(1)),
          if (noteType == 'text' && preview.isNotEmpty) ...[
            divider,
            Text('Content', style: AppText.sans(size: 13, weight: FontWeight.w500, color: AppColors.ink3)),
            const SizedBox(height: 2),
            Text(preview, style: AppText.sans(size: 13, weight: FontWeight.w500, color: AppColors.ink)),
          ],
          if (recordedAudio && recordedUrl.isNotEmpty) ...[
            const SizedBox(height: 8),
            _buildMediaItem('audio', {'url': recordedUrl, 'name': 'Recorded audio'}),
          ],
          if (!recordedAudio && media.isNotEmpty) ...[
            const SizedBox(height: 8),
            if (noteType == 'image')
              Wrap(spacing: 8, runSpacing: 8, children: [for (final m in media) _buildMediaItem('image', m)])
            else
              for (final m in media) ...[
                _buildMediaItem(noteType, m),
                const SizedBox(height: 6),
              ],
          ],
        ],
      );
    }

    if (isLeadReminderActivity(log)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildDetailRow('Reminder To', leadActivityValue(metadata['to'])),
          divider,
          _buildDetailRow('Reminder Date', leadActivityValue(metadata['dueDate'])),
          if (leadActivityValue(metadata['notes']) != '—') ...[
            divider,
            _buildDetailRow('Notes', leadActivityValue(metadata['notes'])),
          ],
        ],
      );
    }

    return const SizedBox.shrink();
  }

  @override
  Widget build(BuildContext context) {
    final displayName = widget.lead.name.isEmpty ? (widget.lead.mobile.isEmpty ? 'Unknown' : widget.lead.mobile) : widget.lead.name;
    return sheetScaffold(
      context,
      fullBleed: true,
      title: 'Activity logs · $displayName',
      icon: Icons.timeline_rounded,
      body: SizedBox(
        height: MediaQuery.of(context).size.height * 0.6,
        child: _loading
            ? const SkeletonCards(count: 5, lines: 1, chips: false, padding: EdgeInsets.symmetric(horizontal: 20, vertical: 8))
            : _logs.isEmpty
                ? const ProtoEmptyState(icon: Icons.timeline_rounded, title: 'No activity recorded')
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                    itemCount: _logs.length + 1,
                    itemBuilder: (_, i) {
                      if (i == 0) {
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Text(
                            'Lead Activity History (${_logs.length})',
                            style: AppText.sans(size: 14, weight: FontWeight.w700, color: AppColors.ink),
                          ),
                        );
                      }
                      final log = _logs[i - 1];
                      final logId = (log['id'] ?? log['_id'] ?? '$i').toString();
                      final isExpanded = _expandedLogIds.contains(logId);
                      final dateStr = _formatLogTime(log['createdAt'] ?? log['date']);
                      final hasDetails = isLeadFieldChange(log) || isLeadNoteActivity(log) || isLeadReminderActivity(log);
                      final user = (log['user'] ?? 'System').toString();
                      final (icon, pal) = _kindLook(leadActivityKind(log['action']));

                      return Padding(
                        padding: const EdgeInsets.only(bottom: 14),
                        child: AppCard(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Container(
                                    width: 34,
                                    height: 34,
                                    decoration: BoxDecoration(color: pal.$1, shape: BoxShape.circle),
                                    child: Icon(icon, color: pal.$2, size: 16),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          (log['description'] ?? '').toString(),
                                          style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: AppColors.ink),
                                        ),
                                        const SizedBox(height: 1),
                                        Text(
                                          dateStr.isEmpty ? user : '$user · $dateStr',
                                          style: ProtoText.t3(),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              if (hasDetails) ...[
                                const SizedBox(height: 6),
                                GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () {
                                    setState(() {
                                      if (isExpanded) {
                                        _expandedLogIds.remove(logId);
                                      } else {
                                        _expandedLogIds.add(logId);
                                      }
                                    });
                                  },
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(isExpanded ? Icons.arrow_drop_up_rounded : Icons.arrow_drop_down_rounded, size: 18, color: AppColors.evaGreenDark),
                                      Text(
                                        isExpanded ? 'Hide Details' : 'View Details',
                                        style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: AppColors.evaGreenDark),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                              if (hasDetails && isExpanded) ...[
                                const SizedBox(height: 6),
                                Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(color: AppColors.surface2, borderRadius: BorderRadius.circular(12)),
                                  child: _buildExpandedDetails(log),
                                ),
                              ],
                            ],
                          ),
                        ),
                      );
                    },
                  ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Call logs + full-screen call
// ---------------------------------------------------------------------------

Future<void> showCallLogs(BuildContext context, LeadDto lead) => showAppSheet(context, _CallLogs(lead: lead));

class _CallLogs extends StatefulWidget {
  final LeadDto lead;
  const _CallLogs({required this.lead});
  @override
  State<_CallLogs> createState() => _CallLogsState();
}

class _CallLogsState extends State<_CallLogs> {
  List<Map<String, dynamic>> _calls = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final allCalls = await AppScope.of(context).chat.fetchCallLogs(limit: 100);
      final leadPhone = widget.lead.mobile.replaceAll(RegExp(r'[\s\-\(\)]'), '');

      final filtered = allCalls.where((c) {
        final from = (c['callFrom'] ?? c['from'] ?? '').toString().replaceAll(RegExp(r'[\s\-\(\)]'), '');
        final to = (c['callTo'] ?? c['to'] ?? '').toString().replaceAll(RegExp(r'[\s\-\(\)]'), '');
        final dial = (c['dialWhomNumber'] ?? '').toString().replaceAll(RegExp(r'[\s\-\(\)]'), '');
        return from.contains(leadPhone) || to.contains(leadPhone) || dial.contains(leadPhone) ||
            leadPhone.contains(from) || leadPhone.contains(to) || leadPhone.contains(dial);
      }).toList();

      if (mounted) {
        setState(() {
          _calls = filtered;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _formatCallDateFriendly(dynamic raw) {
    if (raw == null) return '';
    try {
      final dt = DateTime.parse(raw.toString()).toLocal(); // UTC from the server
      final now = DateTime.now();
      final diff = now.difference(dt);
      if (diff.inDays == 0 && dt.day == now.day) {
        return 'Today';
      } else if (diff.inDays == 1 || (diff.inDays == 0 && dt.day != now.day)) {
        return 'Yesterday';
      } else if (diff.inDays < 7) {
        return '${diff.inDays} days ago';
      } else {
        return '${dt.day.toString().padLeft(2, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.year}';
      }
    } catch (_) {
      return raw.toString().split('T').first;
    }
  }

  String _formatCallDuration(int totalSecs) {
    if (totalSecs <= 0) return '0 sec';
    final m = totalSecs ~/ 60;
    final s = totalSecs % 60;
    if (m > 0) {
      return '$m min $s sec';
    }
    return '$s sec';
  }

  Future<void> _playRecording(String url) async {
    if (url.isEmpty) return;
    try {
      final uri = Uri.parse(url);
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      } else {
        if (mounted) appToast(context, 'Could not open URL: $url', isError: true);
      }
    } catch (e) {
      if (mounted) appToast(context, 'Error opening URL: $e', isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final displayName = widget.lead.name.isEmpty ? (widget.lead.mobile.isEmpty ? 'Unknown' : widget.lead.mobile) : widget.lead.name;
    return sheetScaffold(
      context,
      fullBleed: true,
      title: 'Call logs · $displayName',
      icon: Icons.call_made_rounded,
      body: SizedBox(
        height: MediaQuery.of(context).size.height * 0.55,
        child: _loading
            ? const SkeletonList(itemCount: 7, avatarSize: 36, padding: EdgeInsets.symmetric(horizontal: 20, vertical: 8))
            : _calls.isEmpty
                ? const ProtoEmptyState(icon: Icons.call_outlined, title: 'No call logs found for this lead')
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                    itemCount: _calls.length,
                    itemBuilder: (_, i) {
                      final c = _calls[i];
                      final direction = (c['direction'] ?? c['type'] ?? 'outbound').toString().toLowerCase();
                      final status = (c['callStatus'] ?? c['status'] ?? '').toString().toLowerCase();
                      final durationSec = int.tryParse((c['callDuration'] ?? c['duration'] ?? '0').toString()) ?? 0;
                      final recUrl = c['recordingUrl']?.toString() ?? c['fullCallData']?['RecordingUrl']?.toString() ?? '';

                      String title = 'Outgoing call';
                      IconData icon = Icons.call_outlined;
                      Color iconColor = AppColors.evaGreen;

                      if (status == 'missed' || status == 'no-answer' || status == 'failed') {
                        title = 'Missed call';
                        icon = Icons.call_missed_rounded;
                        iconColor = const Color(0xFFDC2626);
                      } else if (direction == 'inbound' || direction == 'incoming') {
                        title = 'Incoming call';
                        icon = Icons.call_received_rounded;
                        iconColor = const Color(0xFF2563EB);
                      }

                      final subtitle = durationSec > 0
                          ? _formatCallDuration(durationSec)
                          : (c['callFrom'] ?? c['from'] ?? widget.lead.mobile).toString();
                      final when = _formatCallDateFriendly(c['createdAt'] ?? c['date']);

                      // `.li` with a hairline
                      return Container(
                        margin: const EdgeInsets.only(bottom: 14),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AppColors.surface,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: AppColors.line2),
                        ),
                        child: Row(
                          children: [
                            ProtoTile(icon, size: 38, pal: (AppColors.surface2, iconColor)),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    title,
                                    style: AppText.sans(size: 14, weight: FontWeight.w700, color: iconColor),
                                  ),
                                  const SizedBox(height: 1),
                                  Text(
                                    when.isEmpty ? subtitle : '$subtitle · $when',
                                    style: ProtoText.t3(),
                                  ),
                                ],
                              ),
                            ),
                            if (recUrl.isNotEmpty) ...[
                              const SizedBox(width: 8),
                              GestureDetector(
                                onTap: () => _playRecording(recUrl),
                                child: Text(
                                  '▶ Recording',
                                  style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: AppColors.evaGreenDark),
                                ),
                              ),
                            ],
                          ],
                        ),
                      );
                    },
                  ),
      ),
    );
  }
}

void openCallScreen(BuildContext context, LeadDto lead) {
  Navigator.of(context).push(MaterialPageRoute(fullscreenDialog: true, builder: (_) => _CallScreen(lead: lead)));
}

class _CallScreen extends StatefulWidget {
  final LeadDto lead;
  const _CallScreen({required this.lead});
  @override
  State<_CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<_CallScreen> {
  bool _mute = false, _speaker = false, _hold = false;
  int _secs = 0;
  late final _ticker = Stream.periodic(const Duration(seconds: 1), (i) => i + 1);

  @override
  void initState() {
    super.initState();
    _dialNative();
  }

  Future<void> _dialNative() async {
    final phone = widget.lead.mobile.replaceAll(RegExp(r'[^\d\+]'), '');
    if (phone.isNotEmpty) {
      try {
        final uri = Uri.parse('tel:$phone');
        if (await canLaunchUrl(uri)) {
          await launchUrl(uri);
        }
      } catch (_) {}
    }
  }

  @override
  Widget build(BuildContext context) {
    final display = widget.lead.name.isEmpty ? widget.lead.mobile : widget.lead.name;
    String fmt(int s) => '${(s ~/ 60).toString().padLeft(2, '0')}:${(s % 60).toString().padLeft(2, '0')}';
    return Scaffold(
      backgroundColor: AppColors.evaGreenDeep,
      body: SafeArea(
        child: StreamBuilder<int>(
          stream: _ticker,
          builder: (_, snap) {
            _secs = snap.data ?? 0;
            return Column(children: [
              const SizedBox(height: 50),
              InitialsAvatar(initials: _initials(display), color: Colors.white24, size: 110, radius: 55),
              const SizedBox(height: 22),
              Text(display, style: AppText.poppins(size: 24, weight: FontWeight.w800, color: Colors.white)),
              const SizedBox(height: 6),
              Text(_hold ? 'On hold' : fmt(_secs), style: AppText.poppins(size: 15, weight: FontWeight.w600, color: Colors.white70)),
              const Spacer(),
              Wrap(spacing: 28, runSpacing: 24, alignment: WrapAlignment.center, children: [
                _ctl(_mute ? Icons.mic_off_rounded : Icons.mic_rounded, 'Mute', _mute, () => setState(() => _mute = !_mute)),
                _ctl(Icons.dialpad_rounded, 'Keypad', false, () {}),
                _ctl(_speaker ? Icons.volume_up_rounded : Icons.volume_down_rounded, 'Speaker', _speaker, () => setState(() => _speaker = !_speaker)),
                _ctl(Icons.pause_rounded, 'Hold', _hold, () => setState(() => _hold = !_hold)),
                _ctl(Icons.chat_rounded, 'WhatsApp', false, () async {
                  final phone = widget.lead.mobile.replaceAll(RegExp(r'[^\d\+]'), '');
                  if (phone.isNotEmpty) {
                    final cleanPhone = phone.replaceAll('+', '');
                    final url = 'https://wa.me/$cleanPhone';
                    try {
                      final uri = Uri.parse(url);
                      if (await canLaunchUrl(uri)) {
                        await launchUrl(uri, mode: LaunchMode.externalApplication);
                      }
                    } catch (_) {}
                  }
                }),
              ]),
              const SizedBox(height: 40),
              GestureDetector(
                onTap: () => Navigator.of(context).pop(),
                child: Container(width: 70, height: 70, alignment: Alignment.center, decoration: const BoxDecoration(color: AppColors.danger, shape: BoxShape.circle), child: const Icon(Icons.call_end_rounded, size: 32, color: Colors.white)),
              ),
              const SizedBox(height: 40),
            ]);
          },
        ),
      ),
    );
  }

  Widget _ctl(IconData icon, String label, bool active, VoidCallback onTap) => GestureDetector(
        onTap: onTap,
        child: SizedBox(
          width: 72,
          child: Column(children: [
            Container(width: 60, height: 60, alignment: Alignment.center, decoration: BoxDecoration(color: active ? Colors.white : Colors.white24, shape: BoxShape.circle), child: Icon(icon, size: 26, color: active ? AppColors.evaGreenDeep : Colors.white)),
            const SizedBox(height: 7),
            Text(label, style: AppText.poppins(size: 12, weight: FontWeight.w600, color: Colors.white70)),
          ]),
        ),
      );
}

// ---------------------------------------------------------------------------
// Import wizard (Upload -> Map -> Preview -> Import) + business-card scanner
// ---------------------------------------------------------------------------

/// Leads › Import, or with [asCustomers] the "Import Customers" of
/// Companies and Customers: as on the web, every row is then saved as a
/// customer (status Converted unless the file gives one, marked converted,
/// converted today), so it shows under Companies and Customers.
Future<void> showImportWizard(BuildContext context, {VoidCallback? onDone, bool asCustomers = false}) =>
    showAppSheet(context, _ImportWizard(onDone: onDone, asCustomers: asCustomers));

/// The import window's heading and its line under the file picker.
(String, String) importWizardTitles({required bool asCustomers}) => asCustomers
    ? ('Import Customers', 'Upload a CSV file to import your contacts as customers')
    : ('Import Leads', 'Upload a CSV file to import your contacts as leads');

class _ImportWizard extends StatefulWidget {
  final VoidCallback? onDone;
  final bool asCustomers;
  const _ImportWizard({this.onDone, this.asCustomers = false});
  @override
  State<_ImportWizard> createState() => _ImportWizardState();
}

class _ImportWizardState extends State<_ImportWizard> {
  int _step = 0; // 0: Upload, 1: Map fields, 2: Preview & Duplicates, 3: Import Complete
  bool _fileChosen = false;
  String _fileName = '';
  
  List<List<String>> _parsedRows = [];
  List<String> _headers = [];
  
  Map<String, String> _fieldMapping = {};
  List<Map<String, dynamic>> _allFields = [];

  bool _checkEmail = true;
  bool _checkName = false;
  bool _sendAlertMessage = false;

  int _previewTab = 0; // 0: Unique Records, 1: Duplicates
  String _duplicateAction = 'skip'; // 'skip', 'overwrite', 'include_all'
  int _duplicatePage = 1;
  static const int _pageSize = 5;

  bool _loading = false;
  List<LeadDto> _existingLeads = [];

  int _totalParsedCount = 0;
  int _successCount = 0;
  int _failedCount = 0;
  int _duplicateCount = 0;

  String _assignmentMode = 'manual';
  List<String> _agentNames = [];

  static const _steps = ['Upload File', 'Map Fields', 'Preview & Handle Duplicates', 'Import'];

  @override
  void initState() {
    super.initState();
    _loadFields();
  }

  Future<void> _loadFields() async {
    try {
      final repo = AppScope.of(context).leads;
      try {
        final mode = await repo.fetchAssignmentMode();
        final agentsList = await AppScope.of(context).agents.fetchAgents();
        final names = agentsList
            .where((a) => isLeadPermittedAgent(a) && (a['role'] ?? '').toString().toLowerCase() != 'superadmin')
            .map((a) => getAgentDisplayName(a))
            .where((s) => s.isNotEmpty)
            .toList();
        _assignmentMode = mode;
        _agentNames = names;
      } catch (_) {}

      final custom = await repo.fetchLeadFields();
      final List<Map<String, dynamic>> fields = [
        // importRequired = true only for the 3 identity fields needed to create a lead.
        // Form-mandatory fields (source, status, description, assigned) from the backend
        // config are NOT required during CSV import — the CSV may not have those columns.
        {'key': 'name', 'label': 'Name', 'required': true, 'importRequired': true},
        {'key': 'mobile', 'label': 'Mobile', 'required': true, 'importRequired': true},
        {'key': 'countryCode', 'label': 'Country Code', 'required': true, 'importRequired': true},
        {'key': 'email', 'label': 'Email', 'required': false, 'importRequired': false},
        {'key': 'company', 'label': 'Company', 'required': false, 'importRequired': false},
        {'key': 'position', 'label': 'Position', 'required': false, 'importRequired': false},
        {'key': 'address', 'label': 'Address', 'required': false, 'importRequired': false},
        {'key': 'city', 'label': 'City', 'required': false, 'importRequired': false},
        {'key': 'country', 'label': 'Country', 'required': false, 'importRequired': false},
        {'key': 'website', 'label': 'Website', 'required': false, 'importRequired': false},
        {'key': 'leadValue', 'label': 'Lead Value', 'required': false, 'importRequired': false},
        {'key': 'description', 'label': 'Description', 'required': false, 'importRequired': false},
        {'key': 'source', 'label': 'Source', 'required': false, 'importRequired': false},
        {'key': 'status', 'label': 'Status', 'required': false, 'importRequired': false},
        {'key': 'assigned', 'label': 'Assigned', 'required': false, 'importRequired': false},
        {'key': 'product', 'label': 'Product', 'required': false, 'importRequired': false},
      ];
      for (final f in custom) {
        final key = (f['fieldKey'] ?? '').toString();
        final label = (f['fieldName'] ?? '').toString();
        final isMandatory = f['mandatory'] == true || f['isMandatory'] == true || f['required'] == true;
        final idx = fields.indexWhere((element) => element['key'] == key || element['label'].toString().toLowerCase() == label.toLowerCase());
        if (idx >= 0) {
          if (isMandatory) {
            fields[idx]['required'] = true;
            // Do NOT set importRequired = true for form-level mandatory fields.
            // Only the 3 identity fields (name, mobile, countryCode) block import.
          }
        } else if (key.startsWith('custom_')) {
          fields.add({
            'key': key,
            'label': label,
            'required': isMandatory,
            'importRequired': false, // Custom form fields are never import-blocking
          });
        }
      }
      if (mounted) {
        setState(() {
          _allFields = fields;
        });
      }

    } catch (_) {}
  }

  Future<void> _runDuplicateDetection() async {
    setState(() => _loading = true);
    try {
      final repo = AppScope.of(context).leads;
      final page = await repo.fetchLeads(limit: 5000, scoped: false);
      if (mounted) {
        setState(() {
          _existingLeads = page.leads;
        });
      }
    } catch (_) {} finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _autoMapHeaders() {
    for (final header in _headers) {
      final lowerHeader = header.toLowerCase().trim();
      final matched = _allFields.firstWhere(
        (f) {
          final lowerLabel = f['label'].toString().toLowerCase().trim();
          final lowerKey = f['key'].toString().toLowerCase().trim();
          if (lowerHeader == 'country_code' || lowerHeader == 'countrycode' || lowerHeader == 'code') {
            return lowerKey == 'countrycode' || lowerLabel.contains('country code');
          }
          if (lowerHeader == 'country') {
            return lowerKey == 'country' && !lowerHeader.contains('code');
          }
          return lowerHeader == lowerLabel || lowerHeader == lowerKey ||
              lowerHeader.contains(lowerLabel) || lowerLabel.contains(lowerHeader) ||
              lowerHeader.contains(lowerKey) || lowerKey.contains(lowerHeader);
        },
        orElse: () => <String, dynamic>{},
      );
      if (matched.isNotEmpty) {
        _fieldMapping[header] = matched['key'].toString();
      }
    }
  }

  List<List<String>> _parseCsv(String content) {
    final List<List<String>> results = [];
    List<String> currentRow = [];
    final buffer = StringBuffer();
    bool inQuotes = false;
    
    final hasComma = content.contains(',');
    final hasSemicolon = content.contains(';');
    final delimiter = (hasSemicolon && !hasComma) ? ';' : ',';

    int i = 0;
    while (i < content.length) {
      final char = content[i];
      
      if (char == '"') {
        if (inQuotes && i + 1 < content.length && content[i + 1] == '"') {
          buffer.write('"');
          i++;
        } else {
          inQuotes = !inQuotes;
        }
      } else if (char == delimiter && !inQuotes) {
        currentRow.add(buffer.toString().trim());
        buffer.clear();
      } else if ((char == '\n' || char == '\r') && !inQuotes) {
        currentRow.add(buffer.toString().trim());
        buffer.clear();
        
        if (currentRow.isNotEmpty && currentRow.any((e) => e.isNotEmpty)) {
          results.add(List<String>.from(currentRow));
        }
        currentRow.clear();
        
        if (char == '\r' && i + 1 < content.length && content[i + 1] == '\n') {
          i++;
        }
      } else {
        buffer.write(char);
      }
      i++;
    }
    
    if (buffer.isNotEmpty || currentRow.isNotEmpty) {
      currentRow.add(buffer.toString().trim());
      if (currentRow.isNotEmpty && currentRow.any((e) => e.isNotEmpty)) {
        results.add(currentRow);
      }
    }
    
    return results;
  }

  Future<void> _pickFile() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.any,
        withData: true,
      );
      if (result != null && result.files.isNotEmpty) {
        final file = result.files.first;
        if (!file.name.toLowerCase().endsWith('.csv')) {
          appToast(context, 'Please select a CSV file (.csv)', isError: true);
          return;
        }
        String content = '';
        if (file.bytes != null) {
          content = utf8.decode(file.bytes!, allowMalformed: true);
        } else if (file.path != null) {
          final f = File(file.path!);
          content = await f.readAsString();
        }
        if (content.startsWith('\uFEFF')) {
          content = content.substring(1);
        }
        final rows = _parseCsv(content);
        if (rows.isEmpty) {
          appToast(context, 'CSV file is empty', isError: true);
          return;
        }
        setState(() {
          _parsedRows = rows;
          _headers = rows.first;
          _fileName = file.name;
          _fileChosen = true;
          
          _fieldMapping = {};
          for (final h in _headers) {
            _fieldMapping[h] = '';
          }
          _autoMapHeaders();
        });
      }
    } catch (e) {
      appToast(context, 'Error reading file: $e', isError: true);
    }
  }

  List<Map<String, dynamic>> _buildLeadsToImport() {
    if (_parsedRows.length <= 1) return [];

    final mappingIndices = <String, int>{};
    for (final entry in _fieldMapping.entries) {
      final csvHeader = entry.key;
      final targetField = entry.value;
      if (targetField.isNotEmpty) {
        final idx = _headers.indexOf(csvHeader);
        if (idx >= 0) {
          mappingIndices[targetField] = idx;
        }
      }
    }

    final List<Map<String, dynamic>> list = [];
    for (int i = 1; i < _parsedRows.length; i++) {
      final row = _parsedRows[i];
      final Map<String, dynamic> lead = {};
      
      for (final entry in mappingIndices.entries) {
        final fieldKey = entry.key;
        final idx = entry.value;
        if (idx < row.length) {
          lead[fieldKey] = row[idx].toString().trim();
        }
      }

      final name = lead['name']?.toString() ?? '';
      final rawMobile = lead['mobile']?.toString() ?? '';
      if (name.isEmpty && rawMobile.isEmpty) continue;

      final cleanMobile = rawMobile.replaceAll(RegExp(r'\D'), '');
      
      var cleanCountryCode = lead['countryCode']?.toString().trim() ?? '';
      if (cleanCountryCode.isNotEmpty) {
        final hasPlus = cleanCountryCode.startsWith('+');
        cleanCountryCode = cleanCountryCode.replaceAll(RegExp(r'\D'), '');
        if (hasPlus) {
          cleanCountryCode = '+$cleanCountryCode';
        }
      }

      lead['name'] = name;
      lead['mobile'] = cleanMobile;
      if (cleanCountryCode.isNotEmpty) {
        lead['countryCode'] = cleanCountryCode;
      } else {
        lead['countryCode'] = '91'; // Default to 91 matching web
      }

      final asCustomer = widget.asCustomers;
      lead['status'] = (lead['status']?.toString().isNotEmpty == true) ? lead['status'] : (asCustomer ? 'Converted' : 'New Lead');
      lead['source'] = (lead['source']?.toString().isNotEmpty == true) ? lead['source'] : 'Import';
      lead['isConverted'] = asCustomer;
      if (asCustomer) lead['conversionDate'] = DateTime.now().toUtc().toIso8601String();
      lead['tags'] = [];
      lead['description'] = lead['description']?.toString() ?? '';
      lead['notes'] = '';

      final mappedAssigned = (lead['assigned'] ?? lead['assignedTo'])?.toString().trim();
      if (_assignmentMode == 'round_robin') {
        if (mappedAssigned != null && mappedAssigned.isNotEmpty) {
          lead['assigned'] = mappedAssigned;
          lead['assignedTo'] = mappedAssigned;
        } else if (_agentNames.isNotEmpty) {
          final assignedAgent = _agentNames[list.length % _agentNames.length];
          lead['assigned'] = assignedAgent;
          lead['assignedTo'] = assignedAgent;
        }
      } else {
        if (mappedAssigned != null && mappedAssigned.isNotEmpty) {
          lead['assigned'] = mappedAssigned;
          lead['assignedTo'] = mappedAssigned;
        } else {
          lead['assigned'] = null;
          lead['assignedTo'] = null;
        }
      }

      list.add(lead);
    }
    return list;
  }

  bool _isDuplicate(Map<String, dynamic> lead) {
    final mob = (lead['mobile'] ?? '').toString().replaceAll(RegExp(r'\D'), '');
    final email = (lead['email'] ?? '').toString().trim().toLowerCase();
    final name = (lead['name'] ?? '').toString().trim().toLowerCase();

    for (final ex in _existingLeads) {
      final exMob = ex.mobile.replaceAll(RegExp(r'\D'), '');
      if (mob.isNotEmpty && exMob.isNotEmpty) {
        final mobLast10 = mob.length >= 10 ? mob.substring(mob.length - 10) : mob;
        final exMobLast10 = exMob.length >= 10 ? exMob.substring(exMob.length - 10) : exMob;
        if (mobLast10 == exMobLast10) return true;
      }
      if (_checkEmail && email.isNotEmpty && ex.email.trim().toLowerCase() == email) {
        return true;
      }
      if (_checkName && name.isNotEmpty && ex.name.trim().toLowerCase() == name) {
        return true;
      }
    }
    return false;
  }

  ({List<Map<String, dynamic>> unique, List<Map<String, dynamic>> duplicates}) _categorizeLeads() {
    final all = _buildLeadsToImport();
    final List<Map<String, dynamic>> unique = [];
    final List<Map<String, dynamic>> duplicates = [];

    for (final l in all) {
      if (_isDuplicate(l)) {
        duplicates.add(l);
      } else {
        unique.add(l);
      }
    }
    return (unique: unique, duplicates: duplicates);
  }

  Future<void> _exportDuplicates(List<Map<String, dynamic>> duplicates) async {
    if (duplicates.isEmpty) return;
    final csvHeader = 'Country Code,Mobile,Name,Email,Company\n';
    final csvRows = duplicates.map((d) {
      final cc = d['countryCode'] ?? '91';
      final mob = d['mobile'] ?? '';
      final name = d['name'] ?? '';
      final email = d['email'] ?? '';
      final comp = d['company'] ?? '';
      return '"$cc","$mob","$name","$email","$comp"';
    }).join('\n');
    final csvContent = csvHeader + csvRows;
    final bytes = Uint8List.fromList(utf8.encode(csvContent));
    try {
      final path = await FilePicker.platform.saveFile(
        dialogTitle: 'Export Duplicates CSV',
        fileName: 'duplicates_export.csv',
        type: FileType.custom,
        allowedExtensions: ['csv'],
        bytes: bytes,
      );
      if (path != null && mounted) {
        appToast(context, 'Duplicates exported successfully to $path');
      }
    } catch (e) {
      if (mounted) appToast(context, 'Error exporting duplicates: $e', isError: true);
    }
  }

  Future<void> _performImport() async {
    setState(() => _loading = true);
    try {
      final repo = AppScope.of(context).leads;
      final categorized = _categorizeLeads();

      List<Map<String, dynamic>> leadsToImport;
      if (_duplicateAction == 'skip') {
        leadsToImport = categorized.unique;
      } else if (_duplicateAction == 'overwrite') {
        leadsToImport = categorized.unique;
      } else {
        leadsToImport = [...categorized.unique, ...categorized.duplicates];
      }

      _totalParsedCount = _buildLeadsToImport().length;
      _duplicateCount = categorized.duplicates.length;

      final res = await repo.bulkCreateLeads(
        leadsToImport,
        duplicateAction: _duplicateAction == 'overwrite' ? 'update' : (_duplicateAction == 'skip' ? 'skip' : 'create'),
        assignmentMode: _assignmentMode,
        sendAlert: _sendAlertMessage,
      );

      _successCount = res['imported'] ?? leadsToImport.length;
      _failedCount = res['failed'] ?? 0;
      if (mounted) {
        setState(() {
          _step = 3;
        });
      }
    } catch (e) {
      if (mounted) appToast(context, 'Import failed: $e', isError: true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final categorized = _categorizeLeads();
    final int toImportCount = _duplicateAction == 'skip'
        ? categorized.unique.length
        : categorized.unique.length + categorized.duplicates.length;

    return sheetScaffold(
      context,
      fullBleed: true,
      title: importWizardTitles(asCustomers: widget.asCustomers).$1,
      icon: Icons.download_rounded,
      body: SizedBox(
        height: MediaQuery.of(context).size.height * 0.68,
        child: Column(children: [
          // `.steps`: numbered circles joined by short lines
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              for (var i = 0; i < _steps.length; i++) ...[
                Container(
                  width: 30,
                  height: 30,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: i <= _step ? AppColors.evaGreen : Colors.white,
                    shape: BoxShape.circle,
                    border: Border.all(color: i <= _step ? AppColors.evaGreen : AppColors.line, width: 2),
                  ),
                  child: Text('${i + 1}', style: AppText.sans(size: 12, weight: FontWeight.w800, color: i <= _step ? Colors.white : AppColors.ink3)),
                ),
                if (i != _steps.length - 1) Container(width: 34, height: 2, color: AppColors.line),
              ],
            ]),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator(color: AppColors.evaGreen))
                : SingleChildScrollView(padding: const EdgeInsets.symmetric(horizontal: 20), child: _stepBody(categorized)),
          ),
        ]),
      ),
      footer: _step == 3
          ? const SizedBox.shrink()
          : Padding(
              padding: EdgeInsets.fromLTRB(20, 2, 20, 2 + MediaQuery.of(context).padding.bottom),
              child: Row(
                children: [
                  if (_step > 0 && _step < 3) ...[
                    Expanded(
                      flex: 5,
                      child: ProtoButton.soft('Back', onTap: () => setState(() => _step--)),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    flex: _step == 2 ? 7 : 5,
                    child: ProtoButton(
                      _step == 2 ? 'Import $toImportCount Contacts' : 'Continue',
                      onTap: _next,
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  Widget _stepBody(({List<Map<String, dynamic>> unique, List<Map<String, dynamic>> duplicates}) categorized) {
    final bold = AppText.sans(size: 15, weight: FontWeight.w700, color: AppColors.ink);
    Widget toggleRow(String label, bool value, ValueChanged<bool>? onChanged) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(children: [
            Expanded(child: Text(label, style: AppText.sans(size: 13.5, weight: FontWeight.w700, color: AppColors.ink))),
            ProtoSwitch(value: value, onChanged: onChanged),
          ]),
        );
    switch (_step) {
      case 0:
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Column(
              children: [
                const ProtoTile(Icons.description_outlined, size: 56, radius: 18, pal: (AppColors.evaGreen50, AppColors.evaGreen)),
                const SizedBox(height: 8),
                Text(importWizardTitles(asCustomers: widget.asCustomers).$1, style: AppText.display(size: 18, weight: FontWeight.w700, color: AppColors.ink)),
                const SizedBox(height: 8),
                Text(
                  importWizardTitles(asCustomers: widget.asCustomers).$2,
                  textAlign: TextAlign.center,
                  style: ProtoText.t3(),
                ),
                const SizedBox(height: 8),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ProtoButton.outline(_fileChosen ? _fileName : 'Select File', icon: Icons.file_upload_outlined, onTap: _pickFile),
                    // The web's Import Customers window offers the sample file
                    // right beside Select File.
                    if (widget.asCustomers)
                      ProtoButton.outline('Sample CSV File', icon: Icons.file_download_outlined,
                          onTap: () => downloadMedia(context, kSampleContactsCsvUrl, fileName: 'Samplecontact.csv')),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          AppCard(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Duplicate Detection Settings', style: bold),
                const SizedBox(height: 10),
                Text('Check for duplicates based on:', style: ProtoText.t3()),
                const SizedBox(height: 10),
                toggleRow('Mobile Number (Required)', true, null),
                const SizedBox(height: 10),
                toggleRow('Email Address', _checkEmail, (_) => setState(() => _checkEmail = !_checkEmail)),
                const SizedBox(height: 10),
                toggleRow('Name', _checkName, (_) => setState(() => _checkName = !_checkName)),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ]);

      case 1: // Map Fields step with mandatory column validation
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Map CSV columns to lead fields. Mandatory fields (*) must be mapped.',
              style: ProtoText.t2(),
            ),
            const SizedBox(height: 14),
            for (final header in _headers) ...[
              Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: AppCard(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(header, style: bold),
                      const SizedBox(height: 6),
                      Text(
                        'Sample: ${_parsedRows.length > 1 && _headers.indexOf(header) < _parsedRows[1].length ? _parsedRows[1][_headers.indexOf(header)] : "-"}',
                        style: ProtoText.t3(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 6),
                      Text('Map to', style: AppText.sans(size: 12, weight: FontWeight.w700, color: AppColors.ink2)),
                      const SizedBox(height: 6),
                      formSelect<String>(
                        value: _fieldMapping[header] == '' ? null : _fieldMapping[header],
                        placeholder: 'Select field',
                        options: [
                          ('', "Don't import"),
                          for (final f in _allFields)
                            (
                              f['key'].toString(),
                              '${f['label']}${f['required'] == true ? " *" : ""}'
                            ),
                        ],
                        onChanged: (v) {
                          setState(() {
                            _fieldMapping[header] = v;
                          });
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        );

      case 2: // Preview & Handle Duplicates step (Matches Screenshots 1 & 2!)
        final uniqueList = categorized.unique;
        final duplicateList = categorized.duplicates;
        final totalPages = (duplicateList.length / _pageSize).ceil();
        final pagedDuplicates = duplicateList.skip((_duplicatePage - 1) * _pageSize).take(_pageSize).toList();
        final th = AppText.sans(size: 11, weight: FontWeight.w700, color: AppColors.ink3);
        final td = AppText.sans(size: 12, weight: FontWeight.w500, color: AppColors.ink);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Preview Data', style: AppText.display(size: 18, weight: FontWeight.w700, color: AppColors.ink)),
            const SizedBox(height: 14),
            Text(
              'Review the mapped data before importing. Duplicates have been detected and separated.',
              style: ProtoText.t3(),
            ),
            const SizedBox(height: 14),

            // Tab chips: Unique Records (N) | Duplicates (M)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ProtoChip(label: '✓ Unique Records (${uniqueList.length})', selected: _previewTab == 0, onTap: () => setState(() => _previewTab = 0)),
                ProtoChip(label: '⚠ Duplicates (${duplicateList.length})', selected: _previewTab == 1, onTap: () => setState(() => _previewTab = 1)),
              ],
            ),
            const SizedBox(height: 14),

            if (_previewTab == 0) ...[
              // Unique Records Tab
              if (uniqueList.isEmpty) ...[
                const ProtoEmptyState(icon: Icons.inbox_outlined, title: 'No data'),
              ] else ...[
                for (final r in uniqueList.take(10))
                  Container(
                    margin: const EdgeInsets.only(bottom: 14),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(16)),
                    child: Row(children: [
                      InitialsAvatar(initials: _initials(r['name'] ?? ''), color: avatarColorFor(r['name'] ?? ''), size: 46, radius: 23),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(r['name'] ?? '', style: AppText.sans(size: 15, weight: FontWeight.w700, color: AppColors.ink)),
                          Text('+${r['countryCode']} ${r['mobile']} ${r['email'] != null ? "· ${r['email']}" : ""}', style: ProtoText.t3()),
                        ]),
                      ),
                    ]),
                  ),
              ],
            ] else ...[
              // Duplicates Tab (Screenshot 2!)
              if (duplicateList.isEmpty) ...[
                const ProtoEmptyState(icon: Icons.check_circle_outline_rounded, title: 'No duplicate records found!'),
              ] else ...[
                // Amber notice (`.autherr`)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFBF1D8),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Found ${duplicateList.length} duplicate records', style: AppText.sans(size: 12.5, weight: FontWeight.w600, color: const Color(0xFF7A5304))),
                      Text('These records match existing leads based on the duplicate check criteria.', style: AppText.sans(size: 12.5, weight: FontWeight.w600, color: const Color(0xFF7A5304))),
                    ],
                  ),
                ),
                const SizedBox(height: 14),

                // Duplicate Actions Section: Header Row + Full-Width Dropdown Select
                Row(
                  children: [
                    Expanded(child: Text('Duplicate Action', style: bold)),
                    ProtoButton.outline('Export Duplicates', small: true, onTap: () => _exportDuplicates(duplicateList)),
                  ],
                ),
                const SizedBox(height: 14),
                formSelect<String>(
                  value: _duplicateAction,
                  placeholder: 'Select Action',
                  options: const [
                    ('skip', 'Skip Duplicates'),
                    ('overwrite', 'Overwrite Existing'),
                    ('include_all', 'Import All (Include Duplicates)'),
                  ],
                  onChanged: (v) {
                    if (v != null) setState(() => _duplicateAction = v);
                  },
                ),
                const SizedBox(height: 14),

                // Table of duplicates (`.tbl` in a card)
                AppCard(
                  padding: EdgeInsets.zero,
                  child: Column(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
                        child: Row(
                          children: [
                            SizedBox(width: 45, child: Text('Code', style: th)),
                            SizedBox(width: 95, child: Text('Mobile', style: th)),
                            Expanded(child: Text('Name', style: th)),
                            SizedBox(width: 82, child: Text('Status', style: th)),
                          ],
                        ),
                      ),
                      for (final item in pagedDuplicates)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
                          decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line2))),
                          child: Row(
                            children: [
                              SizedBox(width: 45, child: Text('${item['countryCode']}', style: td)),
                              SizedBox(width: 95, child: Text('${item['mobile']}', style: td)),
                              Expanded(child: Text('${item['name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: td)),
                              const SizedBox(
                                width: 82,
                                child: Align(alignment: Alignment.centerLeft, child: ProtoPill('Duplicate', pal: ProtoPal.amber)),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                if (totalPages > 1) ...[
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton(
                        onPressed: _duplicatePage > 1 ? () => setState(() => _duplicatePage--) : null,
                        icon: const Icon(Icons.chevron_left_rounded, size: 18),
                      ),
                      for (int p = 1; p <= totalPages; p++) ...[
                        GestureDetector(
                          onTap: () => setState(() => _duplicatePage = p),
                          child: Container(
                            margin: const EdgeInsets.symmetric(horizontal: 3),
                            constraints: const BoxConstraints(minWidth: 32),
                            height: 32,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: _duplicatePage == p ? AppColors.ink : Colors.white,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: _duplicatePage == p ? AppColors.ink : AppColors.line),
                            ),
                            child: Text('$p', style: AppText.sans(size: 12, weight: FontWeight.w700, color: _duplicatePage == p ? Colors.white : AppColors.ink)),
                          ),
                        ),
                      ],
                      IconButton(
                        onPressed: _duplicatePage < totalPages ? () => setState(() => _duplicatePage++) : null,
                        icon: const Icon(Icons.chevron_right_rounded, size: 18),
                      ),
                    ],
                  ),
                ],
              ],
            ],

            const SizedBox(height: 14),
            // Send Alert Message checkbox (tinted card)
            GestureDetector(
              onTap: () => setState(() => _sendAlertMessage = !_sendAlertMessage),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: AppColors.evaGreen50, borderRadius: BorderRadius.circular(20), border: Border.all(color: AppColors.evaGreen200)),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      _sendAlertMessage ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                      color: _sendAlertMessage ? AppColors.evaGreen : const Color(0xFFC9D2C6),
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Send new lead alert message for imported contacts', style: AppText.sans(size: 14, weight: FontWeight.w600, color: AppColors.ink)),
                          const SizedBox(height: 2),
                          Text('This will trigger notifications for each successfully imported lead', style: ProtoText.t3()),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],
        );

      default: // Step 3: Import Complete (Screenshot 3!)
        return Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Import Complete', textAlign: TextAlign.center, style: AppText.display(size: 19, weight: FontWeight.w700, color: AppColors.ink)),
              const SizedBox(height: 14),

              // 4 Stat Metric Cards (Total | Success | Failed | Duplicates)
              Row(
                children: [
                  Expanded(child: _statCard('Total', '$_totalParsedCount', ProtoPal.grey.$2, ProtoPal.grey.$1)),
                  const SizedBox(width: 12),
                  Expanded(child: _statCard('Success', '$_successCount', ProtoPal.green.$2, ProtoPal.green.$1)),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(child: _statCard('Failed', '$_failedCount', ProtoPal.red.$2, ProtoPal.red.$1)),
                  const SizedBox(width: 12),
                  Expanded(child: _statCard('Duplicates', '$_duplicateCount', ProtoPal.amber.$2, ProtoPal.amber.$1)),
                ],
              ),
              const SizedBox(height: 14),
              ProtoButton(
                'Close',
                block: true,
                onTap: () {
                  Navigator.of(context).pop();
                  widget.onDone?.call();
                },
              ),
            ],
          ),
        );
    }
  }

  /// `.cstat` tinted with the stat's colour.
  Widget _statCard(String label, String value, Color color, [Color? bg]) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: bg ?? AppColors.surface2,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(value, style: ProtoText.num(21, color: color)),
          const SizedBox(height: 2),
          Text(label, style: ProtoText.t3()),
        ],
      ),
    );
  }

  Future<void> _next() async {
    if (_step == 0) {
      if (!_fileChosen) {
        appToast(context, 'Choose a CSV file first', isError: true);
        return;
      }
      _runDuplicateDetection();
      setState(() => _step = 1);
      return;
    }

    if (_step == 1) {
      // Only block import if the 3 identity fields (name, mobile, countryCode) are unmapped.
      // Form-level mandatory fields (description, source, status, assigned, etc.) are NOT
      // required during import — the CSV may simply not contain those columns.
      final missingRequired = <String>[];
      final mappedTargetFields = _fieldMapping.values.where((v) => v.isNotEmpty).toSet();

      for (final f in _allFields) {
        final isImportRequired = f['importRequired'] == true;
        if (isImportRequired) {
          final key = f['key'].toString();
          final label = f['label'].toString();
          if (!mappedTargetFields.contains(key)) {
            missingRequired.add('$label *');
          }
        }
      }

      if (missingRequired.isNotEmpty) {
        appToast(context, 'Please map mandatory fields: ${missingRequired.join(", ")}', isError: true);
        return;
      }

      await _runDuplicateDetection();
      setState(() => _step = 2);
      return;
    }

    if (_step == 2) {
      await _performImport();
      return;
    }

    if (_step == 3) {
      Navigator.of(context).pop();
      widget.onDone?.call();
    }
  }
}

Future<void> showCardScanner(BuildContext context, {required List<String> companies, required List<String> sources, required List<String> agents}) => showAppSheet(context, _CardScanner(companies: companies, sources: sources, agents: agents));

class _CardScanner extends StatefulWidget {
  final List<String> companies, sources, agents;
  const _CardScanner({required this.companies, required this.sources, required this.agents});
  @override
  State<_CardScanner> createState() => _CardScannerState();
}

class _CardScannerState extends State<_CardScanner> {
  bool _scanning = false;

  Future<void> _scan() async {
    setState(() => _scanning = true);
    await Future.delayed(const Duration(milliseconds: 1000));
    if (!mounted) return;
    Navigator.of(context).pop();

    final scannedLead = LeadDto(
      id: '',
      name: 'Scanned Contact',
      email: '',
      mobile: '',
      countryCode: '+91',
      company: '',
      position: '',
      statusRaw: 'New',
      source: 'Business Card',
      createdAt: DateTime.now(),
    );

    // OCR-simulated prefill -> open the lead form with extracted values.
    showLeadForm(
      context,
      lead: scannedLead,
      companies: widget.companies,
      sources: ['Business Card', ...widget.sources],
      agents: widget.agents,
    );
  }

  @override
  Widget build(BuildContext context) {
    return sheetScaffold(
      context,
      fullBleed: true,
      title: 'Scan Business Card',
      icon: Icons.document_scanner_rounded,
      body: Padding(
        padding: const EdgeInsets.fromLTRB(20, 6, 20, 16),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          AspectRatio(
            aspectRatio: 1.6,
            child: Container(
              decoration: BoxDecoration(color: AppColors.ink, borderRadius: BorderRadius.circular(16)),
              child: Stack(alignment: Alignment.center, children: [
                if (_scanning)
                  const CircularProgressIndicator(color: AppColors.evaLimeGlow)
                else
                  const Icon(Icons.credit_card_rounded, size: 44, color: Colors.white30),
                // alignment frame
                Padding(padding: const EdgeInsets.all(22), child: Container(decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), border: Border.all(color: AppColors.evaLimeGlow, width: 2)))),
              ]),
            ),
          ),
          const SizedBox(height: 14),
          Text(_scanning ? 'Reading card…' : 'Align the card inside the frame', style: AppText.poppins(size: 13, weight: FontWeight.w600, color: AppColors.ink2)),
        ]),
      ),
      footer: primaryButton(context, _scanning ? 'Scanning…' : 'Capture', _scanning ? () {} : _scan, icon: Icons.camera_alt_rounded),
    );
  }
}

String _initials(String name) {
  final parts = name.trim().split(RegExp(r'\s+'));
  if (parts.isEmpty || parts.first.isEmpty) return '?';
  if (parts.length == 1) return parts.first.characters.first.toUpperCase();
  return (parts.first.characters.first + parts.last.characters.first).toUpperCase();
}

class CustomDateRangePicker extends StatefulWidget {
  final List<DateTime>? initialRange;
  const CustomDateRangePicker({super.key, this.initialRange});

  @override
  State<CustomDateRangePicker> createState() => CustomDateRangePickerState();
}

class CustomDateRangePickerState extends State<CustomDateRangePicker> {
  DateTime? _start;
  DateTime? _end;
  late DateTime _currentMonth;

  @override
  void initState() {
    super.initState();
    if (widget.initialRange != null && widget.initialRange!.length == 2) {
      _start = widget.initialRange![0];
      _end = widget.initialRange![1];
    }
    _currentMonth = _start ?? DateTime.now();
  }

  void _onDayTapped(DateTime day) {
    setState(() {
      if (_start == null || (_start != null && _end != null)) {
        _start = day;
        _end = null;
      } else {
        if (day.isBefore(_start!)) {
          _start = day;
        } else {
          _end = day;
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final firstDay = DateTime(_currentMonth.year, _currentMonth.month, 1);
    final daysInMonth = DateTime(_currentMonth.year, _currentMonth.month + 1, 0).day;
    final startOffset = firstDay.weekday % 7; 
    final totalCells = startOffset + daysInMonth;
    // `.drpill`: a start / end date pill; the one being picked is green.
    Widget pill(String text, bool on) => Expanded(
          child: Container(
            height: 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: on ? const Color(0xFFF5FBEE) : Colors.white,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: on ? AppColors.evaGreen : AppColors.line, width: 1.5),
            ),
            child: Text(text, style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: on ? AppColors.evaGreenDark : AppColors.ink2)),
          ),
        );

    return Container(
      decoration: protoSheetDecoration,
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).padding.bottom + 20),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
          const ProtoSheetHandle(),
          ProtoSheetHeader('Select date range', onClose: () => Navigator.of(context).pop()),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
          Row(
            children: [
              pill(_start == null ? 'Start date' : '${_start!.day}/${_start!.month}/${_start!.year}', _start != null && _end == null),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 8),
                child: Icon(Icons.chevron_right_rounded, size: 16, color: AppColors.ink3),
              ),
              pill(_end == null ? 'End date' : '${_end!.day}/${_end!.month}/${_end!.year}', false),
            ],
          ),
          const SizedBox(height: 18),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              ProtoIconButton(
                Icons.arrow_back_rounded,
                tooltip: 'Previous month',
                onTap: () => setState(() => _currentMonth = DateTime(_currentMonth.year, _currentMonth.month - 1)),
              ),
              Text(
                '${_monthName(_currentMonth.month)} ${_currentMonth.year}',
                style: AppText.display(size: 16, weight: FontWeight.w700, color: AppColors.ink),
              ),
              ProtoIconButton(
                Icons.chevron_right_rounded,
                tooltip: 'Next month',
                onTap: () => setState(() => _currentMonth = DateTime(_currentMonth.year, _currentMonth.month + 1)),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              for (final w in const ['Su', 'Mo', 'Tu', 'We', 'Th', 'Fr', 'Sa'])
                Expanded(child: Center(child: Text(w, style: AppText.sans(size: 11, weight: FontWeight.w700, color: AppColors.ink3)))),
            ],
          ),
          const SizedBox(height: 4),
          GridView.builder(
            shrinkWrap: true,
            padding: EdgeInsets.zero,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: totalCells,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 7,
              mainAxisExtent: 44,
            ),
            itemBuilder: (ctx, i) {
              if (i < startOffset) return const SizedBox();
              final dayNum = i - startOffset + 1;
              final dayDate = DateTime(_currentMonth.year, _currentMonth.month, dayNum);

              final isStart = _start != null && _isSameDay(dayDate, _start!);
              final isEnd = _end != null && _isSameDay(dayDate, _end!);
              final isBetween = _start != null && _end != null && dayDate.isAfter(_start!) && dayDate.isBefore(_end!);

              Color? bg;
              Color textCol = AppColors.ink;

              if (isStart || isEnd) {
                bg = AppColors.evaGreen;
                textCol = Colors.white;
              } else if (isBetween) {
                bg = AppColors.evaGreen50;
              }

              return GestureDetector(
                onTap: () => _onDayTapped(dayDate),
                child: Center(
                  child: Container(
                    width: 40,
                    height: 40,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: bg,
                      shape: (isStart || isEnd) ? BoxShape.circle : BoxShape.rectangle,
                      borderRadius: (isStart || isEnd) ? null : BorderRadius.circular(10),
                    ),
                    child: Text(
                      '$dayNum',
                      style: AppText.sans(size: 13, weight: FontWeight.w600, color: textCol),
                    ),
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: ProtoButton.soft(
                  'Clear',
                  onTap: () {
                    setState(() {
                      _start = null;
                      _end = null;
                    });
                  },
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: ProtoButton(
                  'Apply',
                  onTap: () {
                    if (_start != null && _end != null) {
                      Navigator.of(context).pop([_start!, _end!]);
                    } else if (_start != null) {
                      Navigator.of(context).pop([_start!, _start!]);
                    } else {
                      Navigator.of(context).pop();
                    }
                  },
                ),
              ),
            ],
          ),
              ],
            ),
          ),
        ],
      ),
    ),
    );
  }

  bool _isSameDay(DateTime a, DateTime b) {
    return a.year == b.year && a.month == b.month && a.day == b.day;
  }

  String _monthName(int m) {
    return const [
      '',
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December'
    ][m];
  }
}
