import 'package:flutter/material.dart';

import '../api/app_scope.dart';
import '../theme/app_colors.dart';
import '../widgets/common.dart';
import '../widgets/proto_ui.dart';

/// A contact's value for [key]: the field itself, or the same key inside
/// the contact's attribute map, as the web's group table reads it.
String groupContactValue(Map<String, dynamic> c, String key) {
  Object? v = c[key];
  for (final bag in ['attributes', 'customAttributes', 'userAttributes']) {
    if (v != null && v.toString().trim().isNotEmpty) break;
    final m = c[bag];
    if (m is Map) v = m[key];
  }
  if (v == null || v is Map || v is List) return '';
  return v.toString().trim();
}

/// The number the web shows: the country code in front when the stored
/// number is only the local part.
String groupContactNumber(Map<String, dynamic> c) {
  final number = (c['contactNumber'] ?? c['mobileNumber'] ?? '').toString().trim();
  final cc = (c['countryCode'] ?? '').toString().replaceAll(RegExp(r'\D'), '');
  if (cc.isNotEmpty && number.isNotEmpty && number.length <= 10) return '$cc$number';
  return number;
}

List<String> _labels(Object? raw) {
  if (raw is List) {
    return raw.map((e) => e is Map ? (e['label'] ?? e['name'] ?? '').toString() : e.toString()).where((s) => s.trim().isNotEmpty).toList();
  }
  final s = raw?.toString().trim() ?? '';
  return s.isEmpty ? const [] : [s];
}

/// Contacts › Manage Groups › a group: every contact in it, in the web's
/// columns (S.No, Contact Name, Mobile Number, Group Name, Tags, then the
/// account's user attributes).
class GroupContactsScreen extends StatefulWidget {
  final String group;
  final List<String> attributeKeys;

  const GroupContactsScreen({super.key, required this.group, this.attributeKeys = const []});

  @override
  State<GroupContactsScreen> createState() => _GroupContactsScreenState();
}

class _GroupContactsScreenState extends State<GroupContactsScreen> {
  List<Map<String, dynamic>>? _contacts;
  String? _error;
  bool _started = false;

  static const double _wNo = 48, _wName = 150, _wNumber = 130, _wGroup = 130, _wTags = 130, _wAttr = 120;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _load();
    }
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final list = await AppScope.of(context).contacts.fetchContactsInGroup(widget.group);
      if (mounted) setState(() => _contacts = list);
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not load the contacts of "${widget.group}".');
    }
  }

  double get _tableWidth => _wNo + _wName + _wNumber + _wGroup + _wTags + _wAttr * widget.attributeKeys.length + 24;

  @override
  Widget build(BuildContext context) {
    final contacts = _contacts;
    return Scaffold(
      backgroundColor: AppColors.surface2,
      body: Column(
        children: [
          GreenHeaderBar(
            eyebrow: 'Contacts › Manage Groups',
            title: 'Contacts in ${widget.group}',
            leading: GlassIconButton(icon: Icons.arrow_back_rounded, tooltip: 'Back', onTap: () => Navigator.of(context).maybePop()),
          ),
          Expanded(
            child: _error != null
                ? ProtoEmptyState(
                    icon: Icons.error_outline_rounded,
                    title: _error!,
                    action: ProtoButton('Retry', small: true, onTap: _load),
                  )
                : contacts == null
                ? const Center(child: CircularProgressIndicator(color: AppColors.evaGreen))
                : contacts.isEmpty
                ? const ProtoEmptyState(icon: Icons.group_outlined, title: 'No contacts in this group')
                : _table(contacts),
          ),
        ],
      ),
    );
  }

  Widget _table(List<Map<String, dynamic>> contacts) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 8),
            child: Text('${contacts.length} ${contacts.length == 1 ? 'contact' : 'contacts'}', key: const Key('group-contacts-count'), style: ProtoText.t2()),
          ),
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppColors.line),
              ),
              clipBehavior: Clip.antiAlias,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SizedBox(
                  width: _tableWidth,
                  child: Column(
                    children: [
                      _row(
                        header: true,
                        cells: [
                          _text('S.No', _wNo, header: true),
                          _text('Contact Name', _wName, header: true),
                          _text('Mobile Number', _wNumber, header: true),
                          _text('Group Name', _wGroup, header: true),
                          _text('Tags', _wTags, header: true),
                          for (final k in widget.attributeKeys) _text(k, _wAttr, header: true),
                        ],
                      ),
                      Expanded(
                        child: RefreshIndicator(
                          color: AppColors.evaGreen,
                          onRefresh: _load,
                          child: ListView.builder(
                            physics: const AlwaysScrollableScrollPhysics(),
                            padding: EdgeInsets.only(bottom: 16 + MediaQuery.of(context).padding.bottom),
                            itemCount: contacts.length,
                            itemBuilder: (_, i) {
                              final c = contacts[i];
                              final name = (c['contactName'] ?? '').toString().trim();
                              return _row(
                                cells: [
                                  _text('${i + 1}', _wNo),
                                  _text(name.isEmpty ? '-' : name, _wName, bold: true),
                                  _text(groupContactNumber(c), _wNumber),
                                  _chips(_labels(c['groups']), _wGroup),
                                  _chips(_labels(c['tags']), _wTags),
                                  for (final k in widget.attributeKeys) _text(groupContactValue(c, k), _wAttr),
                                ],
                              );
                            },
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _row({required List<Widget> cells, bool header = false}) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12),
    constraints: const BoxConstraints(minHeight: 48),
    decoration: BoxDecoration(
      color: header ? AppColors.surface3 : null,
      border: const Border(bottom: BorderSide(color: AppColors.line)),
    ),
    child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: cells),
  );

  Widget _text(String s, double w, {bool header = false, bool bold = false}) => SizedBox(
    width: w,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
      child: Text(
        s,
        maxLines: header ? 2 : 3,
        overflow: TextOverflow.ellipsis,
        style: header ? ProtoText.t2(color: AppColors.ink).copyWith(fontWeight: FontWeight.w700) : ProtoText.t2(color: bold ? AppColors.ink : AppColors.ink2),
      ),
    ),
  );

  Widget _chips(List<String> items, double w) => SizedBox(
    width: w,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
      child: items.isEmpty ? Text('', style: ProtoText.t2()) : Wrap(spacing: 4, runSpacing: 4, children: [for (final t in items) ProtoPill(t)]),
    ),
  );
}
