import 'package:flutter/material.dart';

import '../api/dto.dart';
import '../api/lead_custom_fields.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import 'proto_ui.dart';

/// One column of the Leads table.
class LeadTableColumn {
  final String key;
  final String title;
  final double width;
  const LeadTableColumn(this.key, this.title, this.width);
}

/// The columns the web's Leads table shows, in its order. Most of them follow
/// the "Display in Table" switch of Lead Settings › Lead Fields; S.No,
/// Status, Created At and Updated At always show. Without a configuration
/// (it couldn't be loaded) the main contact columns are shown.
List<LeadTableColumn> leadTableColumns(List<Map<String, dynamic>> leadFields) {
  final shown = <String, bool>{
    for (final f in leadFields) (f['fieldKey'] ?? '').toString(): f['displayInTable'] == true,
  };
  if (leadFields.isEmpty) {
    for (final k in const ['name', 'mobile', 'company', 'source', 'assigned', 'email']) {
      shown[k] = true;
    }
  }
  bool on(String key) => shown[key] == true;
  return [
    const LeadTableColumn('serial', 'S.No', 52),
    if (on('name')) const LeadTableColumn('name', 'Name', 150),
    if (on('mobile')) const LeadTableColumn('mobile', 'Mobile', 130),
    if (on('company')) const LeadTableColumn('company', 'Company', 140),
    const LeadTableColumn('status', 'Status', 120),
    if (on('source')) const LeadTableColumn('source', 'Source', 130),
    if (on('assigned')) const LeadTableColumn('assigned', 'Assigned', 150),
    if (on('email')) const LeadTableColumn('email', 'Email', 190),
    const LeadTableColumn('createdAt', 'Created At', 130),
    const LeadTableColumn('updatedAt', 'Updated At', 130),
    if (on('product')) const LeadTableColumn('product', 'Product', 130),
    if (on('address')) const LeadTableColumn('address', 'Address', 180),
    if (on('city')) const LeadTableColumn('city', 'City', 120),
    if (on('country')) const LeadTableColumn('country', 'Country', 120),
    if (on('website')) const LeadTableColumn('website', 'Website', 170),
    if (on('leadValue')) const LeadTableColumn('leadValue', 'Lead Value', 110),
    if (on('tags')) const LeadTableColumn('tags', 'Tags', 170),
    if (on('description')) const LeadTableColumn('description', 'Description', 190),
    for (final f in leadFields)
      if (isLeadCustomFieldKey((f['fieldKey'] ?? '').toString()) && f['displayInTable'] == true)
        LeadTableColumn(
          (f['fieldKey'] ?? '').toString(),
          (f['fieldName'] ?? '').toString().trim().isEmpty ? (f['fieldKey'] ?? '').toString() : (f['fieldName'] ?? '').toString().trim(),
          150,
        ),
  ];
}

/// Whether the Name column shows the lead's position under the name (the
/// web does when Position is set to "Display in Table").
bool leadTableShowsPosition(List<Map<String, dynamic>> leadFields) =>
    leadFields.any((f) => f['fieldKey'] == 'position' && f['displayInTable'] == true);

String _two(int n) => n.toString().padLeft(2, '0');

/// "DD-MM-YYYY HH:mm" in the phone's local time, as the web's table shows.
String leadTableDate(Object? raw) {
  final d = raw is DateTime ? raw : DateTime.tryParse((raw ?? '').toString());
  if (d == null) return '-';
  final l = d.toLocal();
  return '${_two(l.day)}-${_two(l.month)}-${l.year} ${_two(l.hour)}:${_two(l.minute)}';
}

/// The web's status tag colours (blue, gold, red, green, grey, purple).
(Color, Color) leadTableStatusPal(String status) => switch (status) {
      'New Lead' => (const Color(0xFFE6F4FF), const Color(0xFF0958D9)),
      'Warm' => (const Color(0xFFFFFBE6), const Color(0xFFD48806)),
      'Hot' => (const Color(0xFFFFF1F0), const Color(0xFFCF1322)),
      'Cold' => (const Color(0xFFF6FFED), const Color(0xFF389E0D)),
      'Invalid' => (const Color(0xFFF0F0F0), const Color(0xFF595959)),
      'Converted' => (const Color(0xFFF9F0FF), const Color(0xFF531DAB)),
      _ => (AppColors.surface3, AppColors.ink2),
    };

/// A cell's text, '-' when empty (as on the web).
String leadTableText(LeadDto l, String key) {
  final raw = l.rawJson ?? const <String, dynamic>{};
  String or(String v) => v.trim().isEmpty ? '-' : v.trim();
  String rawText(Object? v) {
    if (v == null || v == false) return '';
    if (v is List) return v.map((e) => e.toString()).join(', ');
    if (v is Map) return (v['name'] ?? v['label'] ?? v['value'] ?? '').toString();
    return v.toString();
  }

  switch (key) {
    case 'name':
      return or(l.name);
    case 'mobile':
      final full = rawText(raw['fullMobile']);
      if (full.isNotEmpty) return full;
      return or('${l.countryCode}${l.mobile}');
    case 'company':
      return or(l.company);
    case 'source':
      return or(l.source);
    case 'assigned':
      return or(l.assignedTo ?? '');
    case 'email':
      return or(l.email);
    case 'createdAt':
      return leadTableDate(raw['createdAt'] ?? l.createdAt);
    case 'updatedAt':
      return leadTableDate(raw['updatedAt']);
    case 'address':
      return or(l.address);
    case 'city':
      return or(l.city);
    case 'country':
      return or(l.country);
    case 'website':
      return or(l.website);
    case 'leadValue':
      final v = raw['leadValue'] ?? raw['value'];
      final t = rawText(v);
      return t.isEmpty || t == '0' ? '-' : t;
    case 'tags':
      return l.tags.isEmpty ? '-' : l.tags.join(', ');
    case 'description':
      return or(l.description);
    default:
      return or(rawText(raw[key]));
  }
}

/// The Leads list as a table, like the web's Table View: a header row and
/// one row per lead, scrolling sideways when the columns don't fit. Tapping a
/// row opens the lead's actions; in select mode it ticks the row instead.
class LeadsTable extends StatelessWidget {
  final List<LeadDto> leads;
  final List<LeadTableColumn> columns;

  /// The number shown in S.No for the first row (the page's offset + 1).
  final int firstSerial;

  /// The status text to show (e.g. "Converted" for a converted lead).
  final String Function(LeadDto) statusOf;
  final bool showPosition;
  final Set<String> selected;
  final ValueChanged<LeadDto> onTap;
  final ValueChanged<LeadDto> onToggle;

  /// The header checkbox: true selects every lead on this page, false clears them.
  final ValueChanged<bool>? onToggleAll;

  /// The row's ⋮ menu, as on the web: 'Edit', 'Send Template' or 'Delete'.
  final void Function(LeadDto lead, String action)? onAction;
  final bool canDelete;

  const LeadsTable({
    super.key,
    required this.leads,
    required this.columns,
    required this.statusOf,
    required this.onTap,
    required this.onToggle,
    this.onToggleAll,
    this.onAction,
    this.canDelete = true,
    this.firstSerial = 1,
    this.showPosition = false,
    this.selected = const {},
  });

  static const double _checkW = 44;
  static const double _actionW = 58;
  static const double _headH = 40;
  static const double _rowH = 60;

  @override
  Widget build(BuildContext context) {
    final tableW = columns.fold<double>(_checkW, (s, c) => s + c.width);
    final td = AppText.sans(size: 12, weight: FontWeight.w500, color: AppColors.ink);
    final th = AppText.sans(size: 11, weight: FontWeight.w700, color: AppColors.ink3);
    final allOn = leads.isNotEmpty && leads.every((l) => selected.contains(l.id));
    final someOn = leads.any((l) => selected.contains(l.id));
    // Once something is picked, tapping a row picks it too (like a mail app).
    final picking = selected.isNotEmpty;
    Widget cell(double w, Widget child) => SizedBox(width: w, child: Padding(padding: const EdgeInsets.symmetric(horizontal: 6), child: child));

    Widget value(LeadDto l, LeadTableColumn c, int index) {
      switch (c.key) {
        case 'serial':
          return Text('${firstSerial + index}', style: td);
        case 'name':
          final position = l.position.trim();
          return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(leadTableText(l, 'name'), maxLines: 2, overflow: TextOverflow.ellipsis, style: td.copyWith(fontWeight: FontWeight.w700)),
            if (showPosition && position.isNotEmpty)
              Text(position, maxLines: 1, overflow: TextOverflow.ellipsis, style: ProtoText.t3()),
          ]);
        case 'company':
          return Text(leadTableText(l, 'company'),
              maxLines: 2, overflow: TextOverflow.ellipsis, style: td.copyWith(color: const Color(0xFF1EA433), fontWeight: FontWeight.w700));
        case 'status':
          final s = statusOf(l);
          return Align(alignment: Alignment.centerLeft, child: ProtoPill(s.isEmpty ? '-' : s, pal: leadTableStatusPal(s)));
        default:
          return Text(leadTableText(l, c.key), maxLines: 2, overflow: TextOverflow.ellipsis, style: td);
      }
    }

    BoxDecoration rowDeco(int i) => BoxDecoration(
          color: selected.contains(leads[i].id) ? AppColors.evaGreen50 : Colors.white,
          border: i == leads.length - 1 ? null : const Border(bottom: BorderSide(color: AppColors.line2)),
        );
    const headDeco = BoxDecoration(color: AppColors.surface2, border: Border(bottom: BorderSide(color: AppColors.line)));

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.line2),
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: tableW,
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Container(
                  height: _headH,
                  decoration: headDeco,
                  child: Row(children: [
                    SizedBox(
                      width: _checkW,
                      child: GestureDetector(
                        key: const ValueKey('lead-check-all'),
                        behavior: HitTestBehavior.opaque,
                        onTap: leads.isEmpty || onToggleAll == null ? null : () => onToggleAll!(!allOn),
                        child: Center(child: _Check(on: allOn, partial: someOn && !allOn)),
                      ),
                    ),
                    for (final c in columns) cell(c.width, Text(c.title, maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: th)),
                  ]),
                ),
                for (var i = 0; i < leads.length; i++)
                  InkWell(
                    key: ValueKey('lead-row-${leads[i].id}'),
                    onTap: () => picking ? onToggle(leads[i]) : onTap(leads[i]),
                    onLongPress: () => onToggle(leads[i]),
                    child: Container(
                      height: _rowH,
                      decoration: rowDeco(i),
                      child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
                        SizedBox(
                          width: _checkW,
                          height: _rowH,
                          child: GestureDetector(
                            key: ValueKey('lead-check-${leads[i].id}'),
                            behavior: HitTestBehavior.opaque,
                            onTap: () => onToggle(leads[i]),
                            child: Center(child: _Check(on: selected.contains(leads[i].id))),
                          ),
                        ),
                        for (final c in columns) cell(c.width, value(leads[i], c, i)),
                      ]),
                    ),
                  ),
              ]),
            ),
          ),
        ),
        // Action stays pinned on the right while the columns scroll, as on the web.
        Container(
          width: _actionW,
          decoration: const BoxDecoration(
            border: Border(left: BorderSide(color: AppColors.line2)),
            boxShadow: [BoxShadow(color: Color(0x1415231A), blurRadius: 8, offset: Offset(-3, 0))],
          ),
          child: Column(children: [
            Container(
              height: _headH,
              width: _actionW,
              alignment: Alignment.center,
              decoration: headDeco,
              child: Text('Action', maxLines: 1, softWrap: false, style: th),
            ),
            for (var i = 0; i < leads.length; i++)
              Container(
                height: _rowH,
                width: _actionW,
                alignment: Alignment.center,
                decoration: rowDeco(i),
                child: _LeadRowMenu(
                  key: ValueKey('lead-actions-${leads[i].id}'),
                  canDelete: canDelete,
                  onSelected: onAction == null ? null : (a) => onAction!(leads[i], a),
                ),
              ),
          ]),
        ),
      ]),
    );
  }
}

/// The row's ⋮ menu: Edit, Send Template, Delete (red), as on the web.
class _LeadRowMenu extends StatelessWidget {
  final bool canDelete;
  final ValueChanged<String>? onSelected;
  const _LeadRowMenu({super.key, required this.canDelete, this.onSelected});

  @override
  Widget build(BuildContext context) {
    PopupMenuItem<String> item(String label, IconData icon, {Color color = AppColors.ink, bool enabled = true}) => PopupMenuItem<String>(
          value: label,
          enabled: enabled,
          height: 42,
          child: Row(children: [
            Icon(icon, size: 17, color: enabled ? color : AppColors.ink4),
            const SizedBox(width: 10),
            Text(label, style: AppText.sans(size: 13.5, weight: FontWeight.w600, color: enabled ? color : AppColors.ink4)),
          ]),
        );
    return PopupMenuButton<String>(
      tooltip: 'Actions',
      enabled: onSelected != null,
      onSelected: onSelected,
      color: Colors.white,
      elevation: 6,
      position: PopupMenuPosition.under,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      itemBuilder: (_) => [
        item('Edit', Icons.edit_outlined),
        item('Send Template', Icons.send_outlined),
        item('Delete', Icons.delete_outline_rounded, color: AppColors.danger, enabled: canDelete),
      ],
      child: Container(
        width: 34,
        height: 34,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: AppColors.surface2, borderRadius: BorderRadius.circular(10)),
        child: const Icon(Icons.more_vert_rounded, size: 18, color: AppColors.ink2),
      ),
    );
  }
}

class _Check extends StatelessWidget {
  final bool on;
  final bool partial;
  const _Check({required this.on, this.partial = false});

  @override
  Widget build(BuildContext context) {
    final filled = on || partial;
    return Container(
      width: 20,
      height: 20,
      decoration: BoxDecoration(
        color: filled ? AppColors.evaGreen : Colors.white,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: filled ? AppColors.evaGreen : const Color(0xFFC9C4B5), width: 2),
      ),
      child: on
          ? const Icon(Icons.check_rounded, size: 13, color: Colors.white)
          : partial
              ? const Icon(Icons.remove_rounded, size: 13, color: Colors.white)
              : null,
    );
  }
}
