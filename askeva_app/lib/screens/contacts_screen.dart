import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';

import '../api/app_scope.dart';
import '../api/chat_repository.dart';
import '../api/contacts_export.dart';
import 'catalog_orders_screen.dart' show saveExportFile;
import '../api/dto.dart';
import '../shell/app_nav.dart';
import '../shell/nav_access.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import '../widgets/async_view.dart';
import '../widgets/common.dart';
import '../widgets/conversation_launch.dart';
import '../widgets/dashboard_sheets.dart' show showAppSheet, appToast;
import '../widgets/proto_ui.dart';
import '../widgets/date_range_sheet.dart';
import '../widgets/media_viewer.dart' show downloadMedia, kSampleContactsCsvUrl, saveAndOpenCsv;
import '../widgets/skeleton.dart';
import 'group_contacts_screen.dart';



class ContactsScreen extends StatefulWidget {
  const ContactsScreen({super.key});

  @override
  State<ContactsScreen> createState() => _ContactsScreenState();
}

class _ContactsScreenState extends State<ContactsScreen> {
  Future<ContactsPage>? _contactsFuture;
  Future<UiContactsPage>? _uiContactsFuture;
  Future<List<UnsubscribedContactDto>>? _unsubFuture;
  int _tab = 0; // 0 Contacts, 1 UI-Contacts, 2 Opt-out

  // Shared interactive state.
  String _query = '';
  final TextEditingController _searchCtrl = TextEditingController();
  String _filter = 'All';
  String? _selectedSubFilter;
  bool _selectMode = false;
  final Set<String> _selected = {};
  final Map<String, String> _groupIds = {};
  final List<String> _groups = ['Test', 'test', 'test5', 'utility', 'vk', 'mukhil'];
  final Map<String, int> _groupCounts = {};
  List<String> _customAttributeKeys = [];

  bool _groupsLoaded = false;

  // UI-Contacts date filter state
  DateTime? _uiStartDate;
  DateTime? _uiEndDate;

  // Opt-out date filters, one per sub-tab (as the web's two tabs)
  DateTime? _unsubStartDate;
  DateTime? _unsubEndDate;
  DateTime? _blockedStartDate;
  DateTime? _blockedEndDate;

  // Phone-number → contact name cache (populated when Contacts tab loads)
  final Map<String, String> _numberToName = {};

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_tab == 0 && _contactsFuture == null) _reloadContacts();
    if (_tab == 1 && _uiContactsFuture == null) _reloadUi();
    if (_tab == 2 && _unsubFuture == null) _reloadUnsub();

    if (!_groupsLoaded) {
      _groupsLoaded = true;
      _loadGroups();

      AppScope.of(context).agents.fetchUserAttributes().then((attrs) {
        final keys = attrs.map((e) => e['key'].toString()).toList();
        if (mounted) {
          setState(() {
            _customAttributeKeys = keys;
          });
        }
      }).catchError((_) {});
    }
  }

  /// Loads the groups with their ids and contact counts. Also used to refresh
  /// after a Manage Groups action.
  Future<void> _loadGroups() async {
    try {
      final g = await AppScope.of(context).contacts.fetchGroups();
      final names = <String>[];
      final ids = <String, String>{};
      final counts = <String, int>{};
      for (final m in g) {
        final name = (m['name'] ?? m['groupName'] ?? '').toString().trim();
        final id = (m['_id'] ?? m['id'] ?? '').toString();
        final count = (m['totalContacts'] ?? m['count'] ?? 0) as num;
        if (name.isNotEmpty) {
          names.add(name);
          if (id.isNotEmpty) ids[name] = id;
          counts[name] = count.toInt();
        }
      }
      if (mounted) {
        setState(() {
          _groups..clear()..addAll(names);
          _groupIds..clear()..addAll(ids);
          _groupCounts..clear()..addAll(counts);
          // A renamed or deleted group can't stay the selected filter chip.
          if (_filter == 'Groups' && _selectedSubFilter != null && !_groups.contains(_selectedSubFilter)) {
            _selectedSubFilter = null;
          }
        });
      }
    } catch (_) {}
  }

  void _reloadContacts() {
    final future = AppScope.of(context).contacts.fetchContacts(limit: 100);
    future.then((page) {
      if (!mounted) return;
      final lookup = <String, String>{};
      for (final c in page.contacts) {
        if (c.contactName.isNotEmpty && c.contactNumber.isNotEmpty) {
          lookup[c.contactNumber] = c.contactName;
          if (c.contactNumber.length > 10) {
            lookup[c.contactNumber.substring(c.contactNumber.length - 10)] = c.contactName;
          }
        }
      }
      setState(() {
        _numberToName
          ..clear()
          ..addAll(lookup);
      });
    }).catchError((_) {});
    setState(() {
      _contactsFuture = future;
    });
  }

  void _reloadUi({DateTime? startDate, DateTime? endDate}) {
    setState(() {
      _uiContactsFuture = AppScope.of(context).contacts.fetchUiContacts(
        limit: 200,
        search: _query.isNotEmpty ? _query : null,
        startDate: startDate ?? _uiStartDate,
        endDate: endDate ?? _uiEndDate,
      );
    });
  }

  void _reloadUnsub() {
    setState(() {
      _unsubFuture = AppScope.of(context).contacts.fetchOptOutContacts();
    });
  }

  void _setTab(int i) {
    setState(() {
      _tab = i;
      _query = ''; // Reset query on tab swap
      _searchCtrl.clear();
      if (i == 0 && _contactsFuture == null) _reloadContacts();
      if (i == 1 && _uiContactsFuture == null) _reloadUi();
      if (i == 2 && _unsubFuture == null) _reloadUnsub();
    });
  }

  @override
  Widget build(BuildContext context) {
    final nav = AppNav.of(context);
    const labels = ['Contacts', 'UI-Contacts', 'Opt-out'];
    final tabs = allowedTabs(context, AppRoute.contacts, const ['Contacts', 'UI Contacts', 'Opt-Out']);
    if (!tabs.contains(_tab)) {
      _tab = tabs.first;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _setTab(_tab);
      });
    }
    return GreenHeaderScaffold(
      title: 'Contacts',
      onMenu: nav.openDrawer,
      sheet: Column(
        children: [
          if (tabs.length > 1) ...[
            AppTabBar(
              tabs: [for (final i in tabs) labels[i]],
              selected: tabs.indexOf(_tab),
              onChanged: (i) => _setTab(tabs[i]),
            ),
            const Divider(height: 1, thickness: 1, color: AppColors.line2),
          ],
          Expanded(
            child: RefreshIndicator(
              color: AppColors.evaGreen,
              onRefresh: () async {
                if (_tab == 0) _reloadContacts();
                if (_tab == 1) _reloadUi();
                if (_tab == 2) _reloadUnsub();
              },
              child: _buildTabContent(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTabContent() {
    switch (_tab) {
      case 0:
        return AsyncView<ContactsPage>(
          future: _contactsFuture,
          onRetry: _reloadContacts,
          loading: const SkeletonList(avatarSize: 46, lines: 3, dividers: false, padding: EdgeInsets.only(top: 8)),
          builder: _contactsTab,
        );
      case 1:
        return AsyncView<UiContactsPage>(
          future: _uiContactsFuture,
          onRetry: _reloadUi,
          loading: const SkeletonCards(lines: 2, chips: false),
          builder: _uiContactsTab,
        );
      case 2:
      default:
        return AsyncView<List<UnsubscribedContactDto>>(
          future: _unsubFuture,
          onRetry: _reloadUnsub,
          loading: const SkeletonList(lines: 3, dividers: false, padding: EdgeInsets.only(top: 8)),
          builder: _optOutTab,
        );
    }
  }

  // ---------------- Contacts tab ----------------
  Widget _contactsTab(ContactsPage page) {
    final all = page.contacts;
    final q = _query.toLowerCase();
    final filtered = all.where((c) {
      final name = c.contactName.toLowerCase();
      final number = c.contactNumber.toLowerCase();

      String company = '';
      c.customAttributes.forEach((k, v) {
        final keyLower = k.toLowerCase();
        if (keyLower == 'company' || keyLower == 'businessname' || keyLower == 'business_name') {
          if (v != null) company = v.toString().toLowerCase();
        }
      });

      if (_filter == 'Groups') {
        if (c.groups.isEmpty) return false;
        if (_selectedSubFilter != null && !c.groups.contains(_selectedSubFilter)) return false;
        // The Groups filter searches group names only, like Number searches numbers.
        if (q.isNotEmpty && !c.groups.any((g) => g.toLowerCase().contains(q))) return false;
        return true;
      }

      if (_filter == 'Tags') {
        if (c.tags.isEmpty) return false;
        if (_selectedSubFilter != null && !c.tags.contains(_selectedSubFilter)) return false;
        if (q.isNotEmpty && !c.tags.any((t) => t.toLowerCase().contains(q))) return false;
        return true;
      }

      if (_filter == 'Number') {
        if (q.isNotEmpty && !number.contains(q)) return false;
        return true;
      }

      // Default: 'All'
      if (q.isEmpty) return true;
      if (name.contains(q)) return true;
      if (number.contains(q)) return true;
      if (c.groups.any((g) => g.toLowerCase().contains(q))) return true;
      if (c.tags.any((t) => t.toLowerCase().contains(q))) return true;
      if (company.isNotEmpty && company.contains(q)) return true;
      return false;
    }).toList();

    return Stack(
      children: [
        ListView(
          padding: EdgeInsets.fromLTRB(16, 16, 16, _selectMode ? 110 : 30),
          children: [
            Row(children: [
              _filterDropdown(),
              const SizedBox(width: 8),
              Expanded(
                child: _searchField(switch (_filter) {
                  'Groups' => 'Search group name...',
                  'Tags' => 'Search tag...',
                  'Number' => 'Search number...',
                  _ => 'Search...',
                }),
              ),
            ]),
            if (_filter == 'Groups' && _groups.isNotEmpty) ...[
              const SizedBox(height: 12),
              ProtoChipRow(
                padding: EdgeInsets.zero,
                chips: [
                  ProtoChip(label: 'All Groups', selected: _selectedSubFilter == null, onTap: () => setState(() => _selectedSubFilter = null)),
                  for (final g in _groups)
                    ProtoChip(label: g, selected: _selectedSubFilter == g, onTap: () => setState(() => _selectedSubFilter = g)),
                ],
              ),
            ],
            if (_filter == 'Tags') ...[
              Builder(
                builder: (context) {
                  final allTags = all.expand((c) => c.tags).toSet().toList();
                  return Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: ProtoChipRow(
                      padding: EdgeInsets.zero,
                      chips: [
                        ProtoChip(label: 'All Tagged', selected: _selectedSubFilter == null, onTap: () => setState(() => _selectedSubFilter = null)),
                        for (final t in allTags)
                          ProtoChip(label: '#$t', selected: _selectedSubFilter == t, onTap: () => setState(() => _selectedSubFilter = t)),
                      ],
                    ),
                  );
                },
              ),
            ],
            const SizedBox(height: 12),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              child: Row(children: [
                ProtoButton('Add Contact', icon: Icons.add_rounded, small: true, onTap: _addContact),
                const SizedBox(width: 8),
                ProtoButton.outline('Manage Groups', small: true, onTap: _manageGroups),
                const SizedBox(width: 8),
                ProtoButton.outline('Import', icon: Icons.file_upload_outlined, small: true, onTap: () => showContactImportWizard(context, groups: _groups, customAttributeKeys: _customAttributeKeys, onDone: () { _reloadContacts(); _snack('Contacts imported successfully'); })),
                const SizedBox(width: 8),
                ProtoButton.outline('Export', icon: Icons.file_download_outlined, small: true, onTap: () => _exportBulk(filtered)),
                const SizedBox(width: 8),
                ProtoButton.outline('Sample CSV', small: true, onTap: _downloadSampleCsv),
              ]),
            ),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(child: Text('${filtered.length} contacts', style: _countStyle)),
              _selectPill(filtered),
            ]),
            const SizedBox(height: 12),
            for (final c in filtered) _apiCard(c),
          ],
        ),
        if (_selectMode) Positioned(left: 0, right: 0, bottom: 0, child: _bulkBar(filtered)),
      ],
    );
  }

  static TextStyle get _countStyle => AppText.sans(size: 15, weight: FontWeight.w700, color: AppColors.ink);

  Widget _apiCard(ContactDto c) {
    final display = safeText(c.contactName.isEmpty ? c.contactNumber : c.contactName);
    final id = c.id;
    final selected = _selected.contains(id);

    // Extract company name if present in custom attributes
    String? company;
    c.customAttributes.forEach((k, v) {
      final keyLower = k.toLowerCase();
      if (keyLower == 'company' || keyLower == 'businessname' || keyLower == 'business_name') {
        if (v != null && v.toString().trim().isNotEmpty) {
          company = v.toString().trim();
        }
      }
    });

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: _Card(
        padding: const EdgeInsets.all(12),
        onTap: _selectMode 
            ? () => setState(() => selected ? _selected.remove(id) : _selected.add(id)) 
            : () => _editContact(c),
        onLongPress: _selectMode ? null : () => _showContactActions(c),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (_selectMode) ...[Padding(padding: const EdgeInsets.only(top: 12), child: _CheckBox(selected)), const SizedBox(width: 12)],
          InitialsAvatar(initials: _initials(display), color: AppColors.evaGreen, size: 46, radius: 23),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(display, maxLines: 1, overflow: TextOverflow.ellipsis, style: ProtoText.t1()),
              if (c.contactNumber.isNotEmpty) ...[const SizedBox(height: 4), Text(c.contactNumber, style: AppText.sans(size: 12, weight: FontWeight.w500, color: AppColors.ink3))],
              if (c.groups.isNotEmpty || c.tags.isNotEmpty) ...[
                const SizedBox(height: 4),
                Wrap(
                  spacing: 5,
                  runSpacing: 5,
                  children: [
                    for (final g in c.groups) _Tag(g),
                    for (final t in c.tags) _Tag(t, hash: true),
                  ],
                ),
              ],
              if (company != null) ...[
                const SizedBox(height: 4),
                Text('Company: $company', style: ProtoText.t3()),
              ],
            ]),
          ),
          if (!_selectMode) ...[
            const SizedBox(width: 8),
            GestureDetector(
              onTap: () => _showContactActions(c),
              child: const ProtoTile(Icons.edit_outlined, size: 38, pal: (AppColors.evaGreen50, AppColors.evaGreen)),
            ),
          ],
        ]),
      ),
    );
  }

  void _showContactActions(ContactDto c) {
    final name = c.contactName.isEmpty ? c.contactNumber : c.contactName;
    Widget action(IconData icon, String label, VoidCallback onTap, {bool danger = false}) => InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Row(children: [
              ProtoTile(icon, size: 38, pal: danger ? (AppColors.dangerBg, AppColors.danger) : (AppColors.surface3, AppColors.ink)),
              const SizedBox(width: 12),
              Text(label, style: AppText.sans(size: 14, weight: FontWeight.w600, color: danger ? AppColors.danger : AppColors.ink)),
            ]),
          ),
        );
    showAppSheet(
      context,
      _sheetBody(
        context,
        title: name,
        body: Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              action(Icons.edit_outlined, 'Edit', () {
                Navigator.of(context).pop();
                _editContact(c);
              }),
              action(Icons.chevron_right_rounded, 'Move', () {
                Navigator.of(context).pop();
                _moveToGroup(c);
              }),
              action(Icons.copy_rounded, 'Copy', () {
                Navigator.of(context).pop();
                _copyToGroup(c);
              }),
              action(Icons.file_download_outlined, 'Export', () {
                Navigator.of(context).pop();
                _exportContactSingle(c);
              }),
              action(Icons.delete_outline_rounded, 'Delete', () {
                Navigator.of(context).pop();
                _deleteContactConfirm(c);
              }, danger: true),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _exportContactSingle(ContactDto c) async {
    final name = c.contactName.isEmpty ? c.contactNumber : c.contactName;
    _snack('Exporting contact $name...');
    try {
      final response = await AppScope.of(context).contacts.exportOneContact(c.id);
      final csvString = contactExportCsv(response);

      if (!mounted) return;
      await saveAndOpenCsv(context, csvString, '${response['contactName'] ?? 'contact'}_export.csv');
    } catch (e) {
      if (mounted) _snack('Failed to export: $e');
    }
  }

  Future<void> _exportBulk(List<ContactDto> contacts) async {
    if (contacts.isEmpty) {
      _snack('No contacts to export');
      return;
    }
    _snack('Preparing export for ${contacts.length} contacts...');
    try {
      final csvString = contactsExportCsv(contacts);
      if (!mounted) return;
      await saveAndOpenCsv(context, csvString, 'contacts_export.csv');
    } catch (e) {
      if (mounted) _snack('Export failed: $e');
    }
  }

  /// Saves the sample file straight to Downloads from inside the app,
  /// instead of handing the link to the browser (which opened its Downloads
  /// page).
  void _downloadSampleCsv() => downloadMedia(context, kSampleContactsCsvUrl, fileName: 'Samplecontact.csv');

  /// As on the web: copy the contact into a group it isn't in yet.
  Future<void> _copyToGroup(ContactDto c) async {
    final repo = AppScope.of(context).contacts;
    final name = c.contactName.isEmpty ? c.contactNumber : c.contactName;
    final g = await _showGroupSelectSheet(
      title: 'Copy Contact',
      subtitle: name,
      actionLabel: 'Copy',
      exclude: c.groups,
      allowNew: false,
    );
    if (g == null || !mounted) return;
    try {
      await repo.copyContact(contactId: c.id, currentGroups: c.groups, targetGroup: g);
      if (!mounted) return;
      _snack('Contact copied successfully!');
      _reloadContacts();
      _loadGroups();
    } catch (e) {
      if (mounted) _snack(e.toString().isNotEmpty ? e.toString() : 'Failed to copy contact. Please try again.');
    }
  }

  void _deleteContactConfirm(ContactDto c) {
    final name = c.contactName.isEmpty ? c.contactNumber : c.contactName;
    showDialog(
      context: context,
      builder: (ctx) => _ProtoDialog(
        title: 'Delete contact?',
        message: '“$name” will be permanently removed.',
        actions: [
          ProtoButton.soft('Cancel', small: true, onTap: () => Navigator.of(ctx).pop()),
          ProtoButton.danger(
            'Delete',
            small: true,
            onTap: () {
              Navigator.of(ctx).pop();
              _snack('Deleting contact...');
              AppScope.of(context).contacts.deleteContact(c.id).then((_) {
                if (mounted) {
                  _snack('$name deleted successfully');
                  _reloadContacts();
                }
              }).catchError((e) {
                if (mounted) _snack('Failed to delete: $e');
              });
            },
          ),
        ],
      ),
    );
  }



  void _bulkDeleteConfirm(List<ContactDto> contactsList) {
    final selectedContacts = contactsList.where((c) => _selected.contains(c.id)).toList();
    final count = selectedContacts.isNotEmpty ? selectedContacts.length : _selected.length;
    if (count == 0) return;

    showDialog(
      context: context,
      builder: (ctx) => _ProtoDialog(
        title: 'Delete $count contacts?',
        message: '$count selected contact${count > 1 ? 's' : ''} will be permanently removed.',
        actions: [
          ProtoButton.soft('Cancel', small: true, onTap: () => Navigator.of(ctx).pop()),
          ProtoButton.danger(
            'Delete',
            small: true,
            onTap: () async {
              Navigator.of(ctx).pop();
              _snack('Deleting $count contacts...');
              final repo = AppScope.of(context).contacts;
              final idsToDelete = _selected.toList();
              int deletedCount = 0;
              for (final id in idsToDelete) {
                try {
                  await repo.deleteContact(id);
                  deletedCount++;
                } catch (e) {
                  debugPrint('[Contacts] Error deleting contact $id: $e');
                }
              }
              if (mounted) {
                setState(() {
                  _selectMode = false;
                  _selected.clear();
                });
                _snack('$deletedCount contacts deleted successfully');
                _reloadContacts();
              }
            },
          ),
        ],
      ),
    );
  }

  void _exportBulkSelected(List<ContactDto> contactsList) {
    final selectedContacts = contactsList.where((c) => _selected.contains(c.id)).toList();
    if (selectedContacts.isNotEmpty) {
      _exportBulk(selectedContacts);
    } else {
      _snack('No contacts selected');
    }
  }

  /// `.bulkbar`: the dark floating bar in select mode — count, Add to
  /// Group, export, delete and close.
  Widget _bulkBar([List<ContactDto> contactsList = const []]) {
    final enabled = _selected.isNotEmpty;
    Widget ibtn(IconData icon, Color color, VoidCallback? onTap) => Opacity(
          opacity: onTap == null ? 0.4 : 1,
          child: Material(
            color: Colors.transparent,
            shape: const CircleBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              child: SizedBox(width: 36, height: 36, child: Icon(icon, size: 18, color: color)),
            ),
          ),
        );
    return SafeArea(
      top: false,
      child: Container(
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 14),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: AppColors.ink,
          borderRadius: BorderRadius.circular(20),
          boxShadow: const [BoxShadow(color: Color(0x5909180E), blurRadius: 30, offset: Offset(0, 14))],
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                '${_selected.length} selected',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppText.sans(size: 15, weight: FontWeight.w700, color: Colors.white),
              ),
            ),
            ProtoButton('Add to Group', small: true, onTap: enabled ? () => _showAddToGroupSheet(contactsList) : null),
            const SizedBox(width: 6),
            ibtn(Icons.file_download_outlined, Colors.white, enabled ? () => _exportBulkSelected(contactsList) : null),
            ibtn(Icons.delete_outline_rounded, const Color(0xFFFF9C7A), enabled ? () => _bulkDeleteConfirm(contactsList) : null),
            ibtn(Icons.close_rounded, Colors.white, () {
              setState(() {
                _selectMode = false;
                _selected.clear();
              });
            }),
          ],
        ),
      ),
    );
  }

  /// As on the web: every UI contact matching the search and dates, saved as
  /// a CSV with the web's columns and file name.
  Future<void> _exportUiContacts() async {
    final repo = AppScope.of(context).contacts;
    final start = _uiStartDate, end = _uiEndDate;
    final ranged = start != null && end != null;
    final List<Map<String, dynamic>> rows;
    try {
      rows = await repo.fetchAllUiContacts(search: _query.trim(), startDate: ranged ? start : null, endDate: ranged ? end : null);
    } catch (e) {
      if (mounted) _snack(e.toString().isNotEmpty ? e.toString() : 'Failed to fetch contacts for export');
      return;
    }
    if (!mounted) return;
    if (rows.isEmpty) {
      _snack('No contacts available for export');
      return;
    }
    String two(int n) => n.toString().padLeft(2, '0');
    String day(DateTime d) => '${d.year}-${two(d.month)}-${two(d.day)}';
    String? time(Object v) {
      final ms = v is num ? v.toInt() : int.tryParse('$v');
      final d = ms != null ? DateTime.fromMillisecondsSinceEpoch(ms) : DateTime.tryParse('$v')?.toLocal();
      if (d == null) return null;
      return '${two(d.day)}/${two(d.month)}/${d.year} ${two(d.hour)}:${two(d.minute)}:${two(d.second)}';
    }

    const keys = ['contactNumber', 'profileName', 'lastMessageTime', 'lastMessage', 'tags'];
    final lines = ['S.No,${keys.join(',')}'];
    for (var i = 0; i < rows.length; i++) {
      final cells = keys.map((k) {
        Object? v = rows[i][k];
        if (v is List && v.length == 1) v = v.first;
        if (k == 'lastMessageTime' && v != null && !RegExp(r'^\d{2}/\d{2}/\d{4}').hasMatch('$v')) v = time(v) ?? v;
        if (k == 'tags' && v is List) v = v.join('; ');
        return '"${(v ?? '').toString().replaceAll('"', '""')}"';
      });
      lines.add('${i + 1},${cells.join(',')}');
    }
    try {
      if (!mounted) return;
      await saveAndOpenCsv(
        context,
        lines.join('\n'),
        ranged ? 'UI-contacts-${day(start)}-to-${day(end)}.csv' : 'UI-contacts.csv',
        doneMessage: '${rows.length} ${ranged ? 'filtered' : 'all'} contacts exported successfully',
      );
    } catch (e) {
      if (mounted) _snack('Export failed: $e');
    }
  }

  // ---------------- UI-Contacts tab ----------------
  Widget _uiContactsTab(UiContactsPage page) {
    final q = _query.toLowerCase();
    final contacts = page.contacts.where((c) {
      final display = c.profileName.isNotEmpty ? c.profileName : c.contactNumber;
      if (q.isEmpty) return true;
      if (display.toLowerCase().contains(q)) return true;
      if (c.contactNumber.contains(q)) return true;
      if (c.lastMessage.toLowerCase().contains(q)) return true;
      if (c.tags.any((t) => t.toLowerCase().contains(q))) return true;
      return false;
    }).toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 30),
      children: [
        _searchField('Search tag / name / number'),
        const SizedBox(height: 12),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Flexible(child: _dateRangePill()),
          const SizedBox(width: 8),
          ProtoButton('Export', icon: Icons.file_download_outlined, small: true, onTap: _exportUiContacts),
        ]),
        const SizedBox(height: 12),
        Text.rich(TextSpan(style: AppText.sans(size: 12.5, weight: FontWeight.w500, color: AppColors.ink2), children: [
          TextSpan(text: '${page.total}', style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.ink)),
          const TextSpan(text: ' contacts · user-initiated · '),
          TextSpan(text: 'auto-synced to Leads', style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: AppColors.evaGreenDark)),
        ])),
        const SizedBox(height: 12),
        for (var i = 0; i < contacts.length; i++) ...[
          Builder(
            builder: (context) {
              final c = contacts[i];
              final display = safeText(c.profileName.isNotEmpty ? c.profileName : (c.contactNumber.isNotEmpty ? c.contactNumber : 'Unknown'));
              final sno = i + 1;
              final formattedTime = c.lastMessageTime != null ? _stamp(c.lastMessageTime) : (c.rawTimeStr.isNotEmpty ? c.rawTimeStr : 'N/A');

              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _Card(
                  padding: const EdgeInsets.all(14),
                  onTap: () => openConversationByNumber(context, name: display, number: c.contactNumber),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Header Row: S.No + Avatar + Name + Mobile Number
                      Row(
                        children: [
                          Text('#$sno', style: AppText.sans(size: 11, weight: FontWeight.w800, color: AppColors.ink3)),
                          const SizedBox(width: 12),
                          InitialsAvatar(initials: _initials(display), color: AppColors.evaGreen, size: 46, radius: 23),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(display, maxLines: 1, overflow: TextOverflow.ellipsis, style: ProtoText.t1()),
                                if (c.contactNumber.isNotEmpty)
                                  Row(
                                    children: [
                                      const Icon(Icons.phone_outlined, size: 14, color: AppColors.evaGreenDark),
                                      const SizedBox(width: 3),
                                      Flexible(
                                        child: Text(
                                          c.contactNumber,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: AppText.sans(size: 12, weight: FontWeight.w600, color: AppColors.evaGreenDark),
                                        ),
                                      ),
                                    ],
                                  ),
                              ],
                            ),
                          ),
                          const Icon(Icons.chevron_right_rounded, size: 18, color: AppColors.ink3),
                        ],
                      ),
                      const SizedBox(height: 10),
                      const Divider(height: 1, thickness: 1, color: AppColors.line2),

                      // Last Message Time (kv)
                      ProtoKV('Last Message Time:', value: formattedTime.isNotEmpty ? formattedTime : 'N/A'),

                      // Last Message (label over text)
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line2))),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Last Message:', style: AppText.sans(size: 13, weight: FontWeight.w500, color: AppColors.ink3)),
                            const SizedBox(height: 4),
                            Text(
                              c.lastMessage.isNotEmpty ? safeText(c.lastMessage) : '—',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: AppText.sans(size: 13, weight: FontWeight.w500, color: AppColors.ink),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),

                      // Tags: tap one to remove it, or add a new one.
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text('Tags:', style: ProtoText.t3()),
                          ...c.tags.map((t) => GestureDetector(
                            onTap: () => _deleteUiTag(c, t),
                            child: ProtoPill('#$t', pal: (AppColors.surface2, AppColors.ink2)),
                          )),
                          GestureDetector(onTap: () => _addUiTag(c), child: _addTagChip()),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ],
      ],
    );
  }

  Future<void> _pickUiDateRange() async {
    final now = DateTime.now();
    final range = await showAppDateRangePicker(
      context,
      initialRange: (_uiStartDate != null && _uiEndDate != null)
          ? DateTimeRange(start: _uiStartDate!, end: _uiEndDate!)
          : null,
      firstDate: DateTime(2023),
      lastDate: now,
    );
    if (range != null && mounted) {
      setState(() {
        _uiStartDate = range.start;
        _uiEndDate = range.end;
      });
      _reloadUi(startDate: range.start, endDate: range.end);
    }
  }

  DateTime? get _optStart => _optSub == 1 ? _blockedStartDate : _unsubStartDate;
  DateTime? get _optEnd => _optSub == 1 ? _blockedEndDate : _unsubEndDate;
  bool get _optHasDateFilter => _optStart != null && _optEnd != null;

  /// Sets the current Opt-out sub-tab's date range (null, null clears it).
  void _setOptDateRange(DateTime? start, DateTime? end) {
    setState(() {
      if (_optSub == 1) {
        _blockedStartDate = start;
        _blockedEndDate = end;
        _blockSelected.clear();
        _blockSelectMode = false;
      } else {
        _unsubStartDate = start;
        _unsubEndDate = end;
      }
    });
  }

  Future<void> _pickOptDateRange() async {
    final range = await showAppDateRangePicker(
      context,
      initialRange: _optHasDateFilter ? DateTimeRange(start: _optStart!, end: _optEnd!) : null,
      firstDate: DateTime(2000),
      lastDate: DateTime.now(),
    );
    if (range != null && mounted) _setOptDateRange(range.start, range.end);
  }

  /// The name shown for an opt-out contact: its WhatsApp profile name, else
  /// the name it's saved under in Contacts ('' when neither).
  String _optOutName(UnsubscribedContactDto c) {
    if (c.profileName.isNotEmpty) return c.profileName;
    final n = c.contactNumber;
    return _numberToName[n] ?? (n.length > 10 ? _numberToName[n.substring(n.length - 10)] : null) ?? '';
  }

  /// Export, as on the web: the contacts listed (after search and date
  /// filter) as S.No, Name, Mobile number, Date & Time.
  Future<void> _exportOptOut(List<UnsubscribedContactDto> list, {required bool blocked}) async {
    if (list.isEmpty) {
      _snack('No contacts to export');
      return;
    }
    await saveExportFile(
      context: context,
      filename: optOutExportFileName(blocked: blocked),
      content: optOutContactsCsv(list, nameOf: _optOutName),
      savedLabel: blocked ? 'Blocked contacts saved' : 'Unsubscribed contacts saved',
    );
  }

  // ---------------- Opt-out tab ----------------
  int _optSub = 0;
  // Bulk-unblock state (Blocked sub-tab)
  bool _blockSelectMode = false;
  final Set<String> _blockSelected = {};
  bool _uploadingBlockedCsv = false;
  Widget _optOutTab(List<UnsubscribedContactDto> allUnsubscribed) {
    final isBlocked = _optSub == 1;
    // Like the web: the sub-tab's contacts, narrowed by its date range (on
    // the last message time) and by name or number.
    final q = _query.trim().toLowerCase();
    final list = allUnsubscribed
        .where((c) => isBlocked ? c.isBlocked : (c.unsubscribed && !c.isBlocked))
        .where((c) => matchesBlockedDateRange(c.lastMessageTime, _optStart, _optEnd))
        .where((c) => q.isEmpty || c.contactNumber.toLowerCase().contains(q) || _optOutName(c).toLowerCase().contains(q))
        .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // ── Sub-tab row (text tabs) ──────────────────────────────────
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 0),
          child: Row(children: [
            _subTab('Unsubscribed', 0),
            const SizedBox(width: 18),
            _subTab('Blocked', 1),
          ]),
        ),

        // ── Search, date range and Export (both sub-tabs, as on the web) ──
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
          child: ProtoSearchBox(
            controller: _searchCtrl,
            hint: 'Search by name or phone number',
            onChanged: (v) => setState(() {
              _query = v;
              _blockSelected.clear(); // the web clears the selection too
            }),
            trailing: _query.isNotEmpty
                ? GestureDetector(
                    onTap: () => setState(() {
                      _query = '';
                      _searchCtrl.clear();
                      _blockSelected.clear();
                    }),
                    child: const SizedBox(width: 28, height: 36, child: Icon(Icons.close_rounded, size: 16, color: AppColors.ink3)),
                  )
                : null,
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
          child: Row(children: [
            Expanded(child: _optDateRangePill()),
            const SizedBox(width: 8),
            ProtoButton.outline(
              'Export',
              icon: Icons.file_download_outlined,
              small: true,
              onTap: () => _exportOptOut(list, blocked: isBlocked),
            ),
          ]),
        ),

        // ── Upload CSV + Bulk Unblock (only in Blocked sub-tab) ───────
        if (isBlocked)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            child: Row(children: [
              ProtoButton.outline(
                _uploadingBlockedCsv ? 'Uploading...' : 'Upload CSV',
                icon: Icons.file_upload_outlined,
                small: true,
                busy: _uploadingBlockedCsv,
                onTap: _uploadingBlockedCsv ? null : _uploadBlockedCsv,
              ),
              const SizedBox(width: 8),
              ProtoButton(
                'Bulk Unblock (${_blockSelected.length})',
                small: true,
                onTap: _blockSelected.isEmpty ? null : _doBulkUnblock,
              ),
            ]),
          ),

        // ── Count + Select-all / Cancel row ─────────────────────────
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
          child: Row(children: [
            Expanded(
              child: Text(
                '${list.length} ${isBlocked ? 'blocked' : 'unsubscribed'}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _countStyle,
              ),
            ),
            if (isBlocked && _blockSelectMode) ...[
              Text('${_blockSelected.length} selected', style: ProtoText.t3()),
              const SizedBox(width: 8),
            ],
            if (isBlocked && list.isNotEmpty) ...[
              if (_blockSelectMode) ...[
                // Select all / Deselect all
                GestureDetector(
                  onTap: () => setState(() {
                    if (_blockSelected.length == list.length) {
                      _blockSelected.clear();
                    } else {
                      _blockSelected
                        ..clear()
                        ..addAll(list.map((c) => c.contactNumber));
                    }
                  }),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    child: Text(
                      _blockSelected.length == list.length && list.isNotEmpty
                          ? 'Deselect all'
                          : 'Select all',
                      style: _linkStyle,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                // Cancel
                ProtoChip(
                  label: 'Cancel',
                  icon: Icons.close_rounded,
                  onTap: () => setState(() {
                    _blockSelectMode = false;
                    _blockSelected.clear();
                  }),
                ),
              ] else
                // Select
                ProtoChip(
                  label: 'Select',
                  icon: Icons.check_rounded,
                  onTap: () => setState(() {
                    _blockSelectMode = true;
                  }),
                ),
            ],
          ]),
        ),

        // ── List ─────────────────────────────────────────────────────
        Expanded(
          child: list.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: ProtoEmptyState(
                      icon: Icons.chat_bubble_outline_rounded,
                      title: q.isNotEmpty
                          ? 'No matching contacts'
                          : _optHasDateFilter
                              ? 'No ${isBlocked ? 'blocked' : 'unsubscribed'} contacts in this date range'
                              : (isBlocked ? 'No blocked contacts' : 'No unsubscribed contacts'),
                      subtitle: q.isNotEmpty
                          ? 'Try a different name or number.'
                          : _optHasDateFilter
                              ? 'Try adjusting or clearing the date range filter.'
                              : isBlocked
                                  ? 'Contacts you block appear here and cannot message you.'
                                  : 'Contacts who opt out of messages appear here and are skipped by Compose.',
                    ),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 30),
                  children: [
                    for (final c in list) _unsubCard(c, list),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _optDateRangePill() {
    final hasFilter = _optHasDateFilter;
    String fmt(DateTime d) => '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
    final label = hasFilter ? '${fmt(_optStart!)} → ${fmt(_optEnd!)}' : 'Date range';
    return Row(
      children: [
        Flexible(
          child: ProtoChip(
            label: label,
            icon: Icons.calendar_today_outlined,
            selected: hasFilter,
            onTap: _pickOptDateRange,
          ),
        ),
        if (hasFilter) _iconActionBtn(Icons.close_rounded, AppColors.ink3, () => _setOptDateRange(null, null)),
      ],
    );
  }

  static TextStyle get _linkStyle => AppText.sans(size: 12.5, weight: FontWeight.w700, color: AppColors.evaGreenDark);

  Widget _unsubCard(UnsubscribedContactDto c, [List<UnsubscribedContactDto>? list]) {
    final hasName = c.profileName.isNotEmpty;
    // Prefer backend profileName → fallback to contacts-list name → fallback to number
    final resolvedName = safeText(hasName
        ? c.profileName
        : (_numberToName[c.contactNumber] ??
           (c.contactNumber.length > 10
               ? _numberToName[c.contactNumber.substring(c.contactNumber.length - 10)]
               : null) ??
           c.contactNumber));
    final hasResolvedName = resolvedName != c.contactNumber;
    final avatarLabel = hasResolvedName
        ? _initials(resolvedName)
        : (c.contactNumber.length >= 2 ? c.contactNumber.substring(0, 2) : c.contactNumber);

    final isBlocked = _optSub == 1;
    final isSelected = _blockSelected.contains(c.contactNumber);
    // "number · date" under the name, as one muted line.
    final sub = [
      if (hasResolvedName && c.contactNumber.isNotEmpty) c.contactNumber,
      if (c.lastMessageTime != null) _stamp(c.lastMessageTime),
    ].join(' · ');

    return GestureDetector(
      onTap: isBlocked
          ? () => setState(() {
                _blockSelectMode = true;
                if (isSelected) {
                  _blockSelected.remove(c.contactNumber);
                } else {
                  _blockSelected.add(c.contactNumber);
                }
              })
          : null,
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(12),
        decoration: _cardDeco,
        child: Row(children: [
          // Checkbox (only in Blocked sub-tab when select mode is active)
          if (isBlocked && _blockSelectMode) ...[
            GestureDetector(
              onTap: () => setState(() {
                _blockSelectMode = true;
                if (isSelected) {
                  _blockSelected.remove(c.contactNumber);
                } else {
                  _blockSelected.add(c.contactNumber);
                }
              }),
              child: _CheckBox(isSelected),
            ),
            const SizedBox(width: 12),
          ],
          // Digits-only labels (no name) show as text, like the prototype's "91".
          _avatar(avatarLabel),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  resolvedName,
                  style: ProtoText.t1(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if (sub.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(sub, style: ProtoText.t3()),
                  ),
              ],
            ),
          ),
          if (isBlocked) ...[
            const SizedBox(width: 8),
            _SmallPillButton(label: 'Unblock', onTap: () => _unblock(c.contactNumber)),
          ],
        ]),
      ),
    );
  }

  /// `.av`: a 46px paper circle with the initials in the heading font.
  Widget _avatar(String label) => Container(
        width: 46,
        height: 46,
        alignment: Alignment.center,
        decoration: const BoxDecoration(color: AppColors.surface3, shape: BoxShape.circle),
        child: Text(label.toUpperCase(), maxLines: 1, style: AppText.display(size: 15.5, weight: FontWeight.w700, color: AppColors.ink)),
      );

  /// Opt-out's Unsubscribed / Blocked: the prototype's text tabs.
  Widget _subTab(String label, int i) {
    final active = _optSub == i;
    return GestureDetector(
      onTap: () => setState(() {
        _optSub = i;
        _blockSelected.clear();
        _blockSelectMode = false;
        _query = '';
        _searchCtrl.clear();
      }),
      behavior: HitTestBehavior.opaque,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const SizedBox(height: 6),
        Text(label, style: AppText.display(size: 14, weight: FontWeight.w600, letterSpacing: -0.2, color: active ? AppColors.ink : AppColors.ink4)),
        const SizedBox(height: 7),
        AnimatedContainer(
          duration: const Duration(milliseconds: 250),
          height: 3,
          width: active ? 28 : 0,
          decoration: BoxDecoration(color: AppColors.evaGreen, borderRadius: BorderRadius.circular(3)),
        ),
        const SizedBox(height: 3),
      ]),
    );
  }

  // ---------------- actions ----------------
  void _snack(String m) => appToast(context, m);

  void _addContact() {
    showAppSheet(
      context,
      _ContactForm(
        groups: _groups,
        customAttributeKeys: _customAttributeKeys,
        onSave: (data) {
          final reqBody = <String, dynamic>{
            'countryCode': data['countryCode'],
            'phoneNumber': data['mobile'],
            'contactNumber': '${data['countryCode']}${data['mobile']}',
            'contactName': data['name'],
            'groups': data['groups'],
            'tags': data['tags'],
            ...Map<String, dynamic>.from(data['customAttributes'] ?? const {}),
          };
          AppScope.of(context).contacts.createContact(reqBody).then((_) {
            _reloadContacts();
            _snack('Contact created successfully');
          }).catchError((e) {
            _snack('Failed to create contact: $e');
          });
        },
      ),
    );
  }

  void _editContact(ContactDto c) {
    showAppSheet(
      context,
      _ContactForm(
        groups: _groups,
        customAttributeKeys: _customAttributeKeys,
        existing: c,
        onSave: (data) {
          final reqBody = <String, dynamic>{
            'countryCode': data['countryCode'],
            'phoneNumber': data['mobile'],
            'contactNumber': '${data['countryCode']}${data['mobile']}',
            'contactName': data['name'],
            'groups': data['groups'],
            'tags': data['tags'],
            ...Map<String, dynamic>.from(data['customAttributes'] ?? const {}),
          };
          AppScope.of(context).contacts.updateContact(c.id, {
            'contact': reqBody,
          }).then((_) {
            _reloadContacts();
            _snack('Contact updated successfully');
          }).catchError((e) {
            _snack('Failed to update contact: $e');
          });
        },
      ),
    );
  }

  void _manageGroups() {
    final searchCtrl = TextEditingController();
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setStateSheet) {
          final q = searchCtrl.text.toLowerCase().trim();
          final filteredGroups = _groups.where((g) => g.toLowerCase().contains(q)).toList();
          return _SheetFrame(
            title: 'Manage Groups',
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: ProtoSearchBox(
                        controller: searchCtrl,
                        hint: 'Search group...',
                        onChanged: (_) => setStateSheet(() {}),
                        trailing: searchCtrl.text.isNotEmpty
                            ? GestureDetector(
                                onTap: () {
                                  searchCtrl.clear();
                                  setStateSheet(() {});
                                },
                                child: const Icon(Icons.close_rounded, size: 16, color: AppColors.ink3),
                              )
                            : null,
                      ),
                    ),
                    const SizedBox(width: 8),
                    ProtoButton(
                      'New',
                      icon: Icons.add_rounded,
                      small: true,
                      onTap: () async {
                        final contactsRepo = AppScope.of(context).contacts;
                        final name = await _prompt('Group name');
                        if (name == null || name.trim().isEmpty) return;
                        final g = name.trim();
                        if (!mounted) return;
                        setState(() {
                          _groups.add(g);
                          _groupCounts[g] = 0;
                        });
                        setStateSheet(() {});
                        contactsRepo.createGroup(g).then((_) {
                          contactsRepo.fetchGroups().then((groupsList) {
                            for (final m in groupsList) {
                              final gn = (m['name'] ?? m['groupName'] ?? '').toString();
                              final gi = (m['_id'] ?? m['id'] ?? '').toString();
                              if (gn == g && gi.isNotEmpty) {
                                if (mounted) _groupIds[g] = gi;
                              }
                            }
                          }).catchError((_) {});
                        }).catchError((_) {});
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.4),
                  child: filteredGroups.isEmpty
                      ? const ProtoEmptyState(icon: Icons.group_outlined, title: 'No groups found')
                      : ListView(
                          shrinkWrap: true,
                          padding: EdgeInsets.zero,
                          children: [
                            for (final g in filteredGroups)
                              // Tapping a group shows its contacts, as on the web.
                              InkWell(
                                key: Key('group-row-$g'),
                                borderRadius: BorderRadius.circular(12),
                                onTap: () => _openGroupContacts(g),
                                child: Padding(
                                padding: const EdgeInsets.all(12),
                                child: Row(
                                  children: [
                                    const ProtoTile(Icons.group_outlined, size: 38, pal: (AppColors.surface3, AppColors.ink)),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(g, maxLines: 1, overflow: TextOverflow.ellipsis, style: ProtoText.t1().copyWith(fontSize: 14)),
                                          Text(
                                            '${_groupCounts[g] ?? 0} ${(_groupCounts[g] ?? 0) == 1 ? 'contact' : 'contacts'} · Tap to view',
                                            style: ProtoText.t3(),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const Icon(Icons.chevron_right_rounded, size: 20, color: AppColors.ink3),
                                    const SizedBox(width: 8),
                                    // Like the web's green action button: opens
                                    // Edit / Move / Copy / Export / Delete.
                                    GestureDetector(
                                      onTap: () => _showGroupActions(g, refresh: () {
                                        if (context.mounted) setStateSheet(() {});
                                      }),
                                      child: const ProtoTile(Icons.edit_outlined, size: 38, pal: (AppColors.evaGreen50, AppColors.evaGreen)),
                                    ),
                                  ],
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

  /// Opens "Contacts in {group}" (the web's /contacts/manage-groups/:group).
  void _openGroupContacts(String group) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => GroupContactsScreen(group: group, attributeKeys: List.of(_customAttributeKeys)),
    ));
  }

  // ---------------- Manage Groups actions (as on my.askeva.io) ----------------

  /// A group's actions, like the web's menu: Edit, Move, Copy, Export, Delete.
  /// [refresh] redraws the Manage Groups sheet after a change.
  void _showGroupActions(String group, {required VoidCallback refresh}) {
    Widget action(IconData icon, String label, Future<void> Function() run, {bool danger = false}) => InkWell(
          onTap: () {
            Navigator.of(context).pop();
            run().whenComplete(refresh);
          },
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Row(children: [
              ProtoTile(icon, size: 38, pal: danger ? (AppColors.dangerBg, AppColors.danger) : (AppColors.surface3, AppColors.ink)),
              const SizedBox(width: 12),
              Text(label, style: AppText.sans(size: 14, weight: FontWeight.w600, color: danger ? AppColors.danger : AppColors.ink)),
            ]),
          ),
        );
    showAppSheet(
      context,
      _sheetBody(
        context,
        title: group,
        body: Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              action(Icons.edit_outlined, 'Edit', () => _renameGroup(group)),
              action(Icons.open_with_rounded, 'Move', () => _moveGroup(group)),
              action(Icons.copy_rounded, 'Copy', () => _copyIntoGroup(group)),
              action(Icons.file_upload_outlined, 'Export', () => _exportGroup(group)),
              action(Icons.delete_outline_rounded, 'Delete', () => _deleteGroup(group), danger: true),
            ],
          ),
        ),
      ),
    );
  }

  /// Like the web, a group used by an active drip campaign can't be renamed,
  /// moved or deleted. If the campaigns can't be loaded, the action goes ahead.
  Future<bool> _dripLocked(String group, String until) async {
    final Map<String, String> locks;
    try {
      locks = await AppScope.of(context).contacts.fetchDripLockedGroups();
    } catch (_) {
      return false;
    }
    final campaign = locks[group] ?? locks[_groupIds[group] ?? group];
    if (campaign == null) return false;
    if (mounted) {
      _snack('Group "$group" is currently being used by the active drip campaign "$campaign". '
          'Stop or complete that campaign $until.');
    }
    return true;
  }

  /// After a group change: reload the groups (names, counts) and the contacts.
  Future<void> _afterGroupChange() async {
    if (!mounted) return;
    _reloadContacts();
    await _loadGroups();
  }

  Future<void> _renameGroup(String group) async {
    final repo = AppScope.of(context).contacts;
    if (await _dripLocked(group, 'before renaming') || !mounted) return;
    final name = await _prompt('Edit Group', initialText: group);
    final newName = name?.trim() ?? '';
    if (newName.isEmpty || newName == group || !mounted) return;
    if (newName.length > 30) {
      _snack('Group name can be at most 30 characters');
      return;
    }
    try {
      await repo.renameGroupByName(group, newName);
      if (!mounted) return;
      _snack('Edited the group successfully');
      await _afterGroupChange();
    } catch (e) {
      if (mounted) _snack(e.toString());
    }
  }

  /// Moves this group's contacts into another group.
  Future<void> _moveGroup(String group) async {
    final repo = AppScope.of(context).contacts;
    if (await _dripLocked(group, 'before modifying group membership') || !mounted) return;
    final target = await _showGroupSelectSheet(
      title: 'Move Group',
      subtitle: 'Current group: $group. Select a group to move to.',
      actionLabel: 'Move',
      exclude: [group],
      allowNew: false,
    );
    if (target == null || !mounted) return;
    try {
      await repo.moveGroup(currentGroup: group, newGroup: target);
      if (!mounted) return;
      _snack('Moved group $group to $target successfully!');
      await _afterGroupChange();
    } catch (e) {
      if (mounted) _snack(e.toString());
    }
  }

  /// Copies another group's contacts into this group.
  Future<void> _copyIntoGroup(String group) async {
    final repo = AppScope.of(context).contacts;
    final source = await _showGroupSelectSheet(
      title: 'Copy Contacts to $group',
      subtitle: 'Copy contacts from:',
      actionLabel: 'Copy',
      exclude: [group],
      allowNew: false,
    );
    if (source == null || !mounted) return;
    try {
      final res = await repo.copyGroup(currentGroup: group, sourceGroup: source);
      if (!mounted) return;
      final message = res['message']?.toString();
      if (res['success'] == false) {
        _snack(message ?? 'Failed to copy contacts!');
        return;
      }
      _snack(message ?? 'Contacts copied successfully!');
      await _afterGroupChange();
    } catch (e) {
      if (mounted) _snack(e.toString());
    }
  }

  /// Saves the group's contacts as a CSV with the web's columns.
  Future<void> _exportGroup(String group) async {
    final repo = AppScope.of(context).contacts;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => _ProtoDialog(
        title: 'Confirm Export',
        message: 'Are you sure you want to export contacts from the group "$group"?',
        actions: [
          ProtoButton.soft('Cancel', small: true, onTap: () => Navigator.of(ctx).pop(false)),
          ProtoButton('Yes, Export', small: true, onTap: () => Navigator.of(ctx).pop(true)),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      final contacts = await repo.fetchContactsInGroup(group);
      if (!mounted) return;
      if (contacts.isEmpty) {
        _snack('No contacts found in group "$group"');
        return;
      }
      String cell(Object? v) => '"${(v ?? '').toString().replaceAll('"', '""')}"';
      String date(Object? v) {
        final d = DateTime.tryParse(v?.toString() ?? '')?.toLocal();
        if (d == null) return '';
        return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
      }

      final lines = ['Name,Country Code,Contact Number,Group,UserName,Blocked Status,Created At'];
      for (final c in contacts) {
        final groups = c['groups'];
        lines.add([
          c['contactName'],
          c['countryCode'],
          c['contactNumber'],
          groups is List ? groups.join(', ') : groups,
          c['UserName'],
          c['isBlocked'] == true ? 'Yes' : 'No',
          date(c['createdAt']),
        ].map(cell).join(','));
      }
      final safeName = group.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
      if (!mounted) return;
      await saveAndOpenCsv(context, lines.join('\n'), '$safeName-contacts.csv', doneMessage: 'Contacts from "$group" exported successfully!');
    } catch (e) {
      if (mounted) _snack('Export failed: $e');
    }
  }

  Future<void> _deleteGroup(String group) async {
    final repo = AppScope.of(context).contacts;
    if (await _dripLocked(group, 'first') || !mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => _ProtoDialog(
        title: 'Delete Confirmation',
        message: 'Are you sure you want to delete the group "$group"?',
        actions: [
          ProtoButton.soft('Cancel', small: true, onTap: () => Navigator.of(ctx).pop(false)),
          ProtoButton.danger('Delete', small: true, onTap: () => Navigator.of(ctx).pop(true)),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await repo.deleteGroupByName(group);
      if (!mounted) return;
      _snack('Deleted group successfully');
      await _afterGroupChange();
    } catch (e) {
      if (mounted) _snack(e.toString());
    }
  }

  /// `.ibtn`: a 36px round, borderless icon button.
  Widget _iconActionBtn(IconData icon, Color color, VoidCallback onTap) => Material(
        color: Colors.transparent,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(width: 36, height: 36, child: Icon(icon, size: 16, color: color)),
        ),
      );

  /// Picks one group. [subtitle] replaces the "N contacts selected" line,
  /// [exclude] hides groups (the contact's own groups, or the group itself in
  /// Manage Groups) and [allowNew] shows the New button. With [fromGroups]
  /// (a contact's Move, as on the web) the sheet first lists the contact's
  /// current groups to move it out of; the ticks are kept in that set.
  Future<String?> _showGroupSelectSheet({
    required String title,
    required String actionLabel,
    int selectedCount = 0,
    String? subtitle,
    Iterable<String> exclude = const [],
    Set<String>? fromGroups,
    bool allowNew = true,
  }) async {
    String? localSelectedGroup;
    final excluded = exclude.toSet();
    final List<String> localGroups = _groups.where((g) => !excluded.contains(g)).toList();
    final currentGroups = fromGroups?.toList() ?? const <String>[];
    final searchCtrl = TextEditingController();

    return showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) {
          final q = searchCtrl.text.toLowerCase().trim();
          final filteredGroups = localGroups.where((g) => g.toLowerCase().contains(q)).toList();

          return _SheetFrame(
            title: title,
            subtitle: subtitle ?? '$selectedCount contact${selectedCount > 1 ? 's' : ''} selected',
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (fromGroups != null && currentGroups.isNotEmpty) ...[
                  Text('Current groups', style: ProtoText.t3().copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final g in currentGroups)
                        ProtoChip(
                          label: g,
                          selected: fromGroups.contains(g),
                          onTap: () => setSt(() => fromGroups.contains(g) ? fromGroups.remove(g) : fromGroups.add(g)),
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Text('Available groups', style: ProtoText.t3().copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 8),
                ],
                // Search Bar + New Group Button
                Row(
                  children: [
                    Expanded(
                      child: ProtoSearchBox(
                        controller: searchCtrl,
                        hint: 'Search group name...',
                        onChanged: (_) => setSt(() {}),
                        trailing: searchCtrl.text.isNotEmpty
                            ? GestureDetector(
                                onTap: () {
                                  searchCtrl.clear();
                                  setSt(() {});
                                },
                                child: const Icon(Icons.close_rounded, size: 16, color: AppColors.ink3),
                              )
                            : null,
                      ),
                    ),
                    if (allowNew) ...[
                    const SizedBox(width: 8),
                    ProtoButton.soft(
                      'New',
                      icon: Icons.add_rounded,
                      small: true,
                      onTap: () async {
                        final repo = AppScope.of(context).contacts;
                        final name = await _prompt('New group name');
                        if (name != null && name.trim().isNotEmpty) {
                          final trimmed = name.trim();
                          setSt(() {
                            if (!localGroups.contains(trimmed)) {
                              localGroups.add(trimmed);
                            }
                            localSelectedGroup = trimmed;
                          });
                          if (mounted) {
                            setState(() {
                              _groups.add(trimmed);
                              _groupCounts[trimmed] = 0;
                            });
                          }
                          repo.createGroup(trimmed).catchError((_) {});
                        }
                      },
                    ),
                    ],
                  ],
                ),
                const SizedBox(height: 12),

                // Searchable list (`.li` rows)
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.4),
                  child: filteredGroups.isEmpty
                      ? const ProtoEmptyState(icon: Icons.search_rounded, title: 'No groups found')
                      : ListView.separated(
                          shrinkWrap: true,
                          padding: EdgeInsets.zero,
                          itemCount: filteredGroups.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 2),
                          itemBuilder: (ctx, i) {
                            final g = filteredGroups[i];
                            final isSelected = localSelectedGroup == g;
                            final count = _groupCounts[g] ?? 0;
                            return GestureDetector(
                              onTap: () => setSt(() => localSelectedGroup = g),
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 150),
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: isSelected ? AppColors.evaGreen50 : Colors.white,
                                  borderRadius: BorderRadius.circular(16),
                                ),
                                child: Row(
                                  children: [
                                    ProtoTile(
                                      Icons.group_outlined,
                                      size: 38,
                                      pal: isSelected ? (Colors.white, AppColors.evaGreen) : (AppColors.surface3, AppColors.ink),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            g,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: ProtoText.t1(color: isSelected ? AppColors.evaGreenDark : AppColors.ink).copyWith(fontSize: 14),
                                          ),
                                          Text('$count contact${count == 1 ? '' : 's'}', style: ProtoText.t3()),
                                        ],
                                      ),
                                    ),
                                    if (isSelected) const Icon(Icons.check_rounded, size: 18, color: AppColors.evaGreen),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                ),
                const SizedBox(height: 14),

                // Action Buttons
                Row(
                  children: [
                    Expanded(
                      child: ProtoButton.soft('Cancel', block: true, onTap: () => Navigator.of(ctx).pop()),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: ProtoButton(
                        actionLabel,
                        block: true,
                        // As on the web: tapping without a group says so.
                        onTap: () => localSelectedGroup == null
                            ? appToast(ctx, 'Please select a group to ${actionLabel.toLowerCase()} to.')
                            : Navigator.of(ctx).pop(localSelectedGroup),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  void _showAddToGroupSheet(List<ContactDto> contactsList) {
    // Groups every selected contact is already in aren't offered (with one
    // contact selected: its current groups).
    final picked = contactsList.where((c) => _selected.contains(c.id)).toList();
    final inAll = picked.isEmpty
        ? <String>{}
        : picked.skip(1).fold<Set<String>>({...picked.first.groups}, (acc, c) => acc..retainAll(c.groups));
    _showGroupSelectSheet(
      title: 'Add to group',
      actionLabel: 'Add',
      selectedCount: _selected.length,
      exclude: inAll,
    ).then((g) {
      if (g != null && mounted) {
        final selectedIds = _selected.toList();
        setState(() {
          _groupCounts[g] = (_groupCounts[g] ?? 0) + selectedIds.length;
          _selectMode = false;
          _selected.clear();
        });
        _snack('Adding contacts to $g...');
        AppScope.of(context).contacts.addToGroup(
          contactIds: selectedIds,
          groupName: g,
        ).then((_) {
          if (mounted) _snack('Added contacts to $g successfully');
          if (mounted) _reloadContacts();
        }).catchError((e) {
          if (mounted) _snack(e.toString());
        });
      }
    });
  }

  /// As on the web: pick which of the contact's current groups to move it
  /// out of (all ticked), and a group it isn't in yet to move it to.
  Future<void> _moveToGroup(ContactDto c) async {
    final repo = AppScope.of(context).contacts;
    final name = c.contactName.isEmpty ? c.contactNumber : c.contactName;
    final from = {...c.groups};
    final g = await _showGroupSelectSheet(
      title: 'Move Contact',
      subtitle: name,
      actionLabel: 'Move',
      exclude: c.groups,
      fromGroups: from,
      allowNew: false,
    );
    if (g == null || !mounted) return;
    try {
      await repo.moveContactToGroup(contactId: c.id, currentGroups: from.toList(), targetGroup: g);
      if (!mounted) return;
      _snack('Contact moved successfully!');
      _reloadContacts();
      _loadGroups();
    } catch (e) {
      if (mounted) _snack(e.toString().isNotEmpty ? e.toString() : 'Failed to move contact. Please try again.');
    }
  }

  Future<void> _addUiTag(UiContactDto c) async {
    final t = await _prompt('Add tag');
    if (t == null || t.trim().isEmpty) return;
    if (!mounted) return;
    try {
      await AppScope.of(context).contacts.addUiTag(c.contactNumber, t.trim());
      if (!mounted) return;
      _snack('Tag #${t.trim()} added successfully');
      _reloadUi();
    } catch (e) {
      if (mounted) _snack(e.toString());
    }
  }

  Future<void> _deleteUiTag(UiContactDto c, String tag) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => _ProtoDialog(
        title: 'Delete tag',
        message: 'Are you sure you want to remove tag "#$tag" from ${c.profileName}?',
        actions: [
          ProtoButton.soft('Cancel', small: true, onTap: () => Navigator.of(ctx).pop(false)),
          ProtoButton.danger('Delete', small: true, onTap: () => Navigator.of(ctx).pop(true)),
        ],
      ),
    );
    if (confirm != true) return;
    if (!mounted) return;
    try {
      await AppScope.of(context).contacts.deleteUiTag(c.contactNumber, tag);
      if (!mounted) return;
      _snack('Tag #$tag removed successfully');
      _reloadUi();
    } catch (e) {
      if (mounted) _snack(e.toString());
    }
  }

  Future<void> _unblock(String number) async {
    try {
      await AppScope.of(context).chat.blockUser(number, block: false);
      setState(() {
        _blockSelected.remove(number);
        if (_blockSelected.isEmpty) _blockSelectMode = false;
      });
      _snack('User unblocked successfully');
      _reloadUnsub();
    } catch (e) {
      _snack(e.toString());
    }
  }

  Future<void> _doBulkUnblock() async {
    if (_blockSelected.isEmpty) return;
    final numbers = _blockSelected.toList();
    int success = 0;
    for (final number in numbers) {
      try {
        await AppScope.of(context).chat.blockUser(number, block: false);
        success++;
      } catch (_) {}
    }
    setState(() {
      _blockSelected.clear();
      _blockSelectMode = false;
    });
    _snack('$success contact${success == 1 ? '' : 's'} unblocked successfully');
    _reloadUnsub();
  }

  Future<void> _uploadBlockedCsv() async {
    if (_uploadingBlockedCsv) return;
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['csv'],
      withData: true,
    );
    if (result == null || result.files.isEmpty) return;

    final picked = result.files.first;
    Uint8List? bytes = picked.bytes;
    if (bytes == null && picked.path != null) {
      try {
        bytes = await File(picked.path!).readAsBytes();
      } catch (_) {}
    }
    if (bytes == null) {
      if (mounted) appToast(context, 'Could not read CSV file', isError: true);
      return;
    }

    final csvText = utf8.decode(bytes, allowMalformed: true);
    final contacts = parseBlockedContactsCsv(csvText);
    if (contacts.isEmpty) {
      if (mounted) {
        appToast(
          context,
          'No valid mobile numbers found in CSV. Use columns like CountryCode, Mobile or Mobile.',
          isError: true,
        );
      }
      return;
    }

    if (!mounted) return;
    setState(() => _uploadingBlockedCsv = true);
    _snack('Blocking ${contacts.length} contact${contacts.length == 1 ? '' : 's'}...');

    final chatRepo = AppScope.of(context).chat;
    final contactsRepo = AppScope.of(context).contacts;

    String normKey(String number) {
      final d = number.replaceAll(RegExp(r'\D'), '');
      return d.length > 10 ? d.substring(d.length - 10) : d;
    }

    try {
      Set<String> beforeBlocked = {};
      try {
        final current = await (_unsubFuture ?? contactsRepo.fetchOptOutContacts());
        beforeBlocked = current.where((c) => c.isBlocked).map((c) => normKey(c.contactNumber)).toSet();
      } catch (_) {}

      final targetKeys = {
        for (final c in contacts) normKey('${c['countryCode']}${c['mobile']}'),
      };
      final newTargets = contacts
          .where((c) => !beforeBlocked.contains(normKey('${c['countryCode']}${c['mobile']}')))
          .toList();

      if (newTargets.isEmpty) {
        if (mounted) {
          appToast(context, 'All ${contacts.length} contacts are already blocked');
        }
        return;
      }

      BulkBlockResult? bulkRes;
      Object? bulkErr;
      try {
        bulkRes = await chatRepo.bulkBlock(contacts);
      } catch (e) {
        bulkErr = e;
      }

      if (!mounted) return;

      var blockedCount = 0;
      List<UnsubscribedContactDto>? refreshed;

      if (bulkRes != null && bulkRes.success && (bulkRes.blockedCount == null || bulkRes.blockedCount! > 0)) {
        try {
          refreshed = await contactsRepo.fetchOptOutContacts();
          final afterBlocked = refreshed.where((c) => c.isBlocked).map((c) => normKey(c.contactNumber)).toSet();
          final newlyAdded = targetKeys.difference(beforeBlocked).intersection(afterBlocked).length;
          if (newlyAdded > 0) {
            blockedCount = bulkRes.blockedCount != null && bulkRes.blockedCount! > newlyAdded
                ? bulkRes.blockedCount!
                : newlyAdded;
          } else if (bulkRes.blockedCount != null && bulkRes.blockedCount! > 0) {
            blockedCount = bulkRes.blockedCount!;
          }
        } catch (_) {
          blockedCount = bulkRes.blockedCount ?? 0;
        }
      }

      // Fall back to per-contact PATCH /chat/blockuser if /chat/bulk-block
      // failed, returned 0 blocked, or did not persist any new blocked numbers.
      if (blockedCount == 0) {
        int fallbackSuccess = 0;
        Object? lastFallbackErr;
        const batchSize = 5;
        for (var i = 0; i < newTargets.length; i += batchSize) {
          final batch = newTargets.skip(i).take(batchSize);
          await Future.wait(batch.map((c) async {
            final fullNumber = '${c['countryCode']}${c['mobile']}';
            try {
              await chatRepo.blockUser(fullNumber, block: true);
              fallbackSuccess++;
            } catch (e) {
              lastFallbackErr = e;
            }
          }));
        }
        blockedCount = fallbackSuccess;
        try {
          refreshed = await contactsRepo.fetchOptOutContacts();
        } catch (_) {}
        if (blockedCount == 0 && bulkErr == null && bulkRes?.message == null && lastFallbackErr != null) {
          bulkErr = lastFallbackErr;
        }
      }

      if (!mounted) return;
      if (refreshed != null) {
        setState(() {
          _unsubFuture = Future.value(refreshed);
          _blockSelected.clear();
          _blockSelectMode = false;
        });
      } else {
        _reloadUnsub();
      }

      if (blockedCount > 0) {
        appToast(
          context,
          '$blockedCount contact${blockedCount == 1 ? '' : 's'} blocked successfully',
          isSuccess: true,
        );
      } else {
        final msg = (bulkRes?.message?.isNotEmpty == true)
            ? bulkRes!.message!
            : (bulkErr != null ? '$bulkErr' : 'No contacts were blocked. Please check the CSV numbers and try again.');
        appToast(context, msg, isError: true);
      }
    } catch (e) {
      if (mounted) appToast(context, 'Bulk block failed: $e', isError: true);
    } finally {
      if (mounted) setState(() => _uploadingBlockedCsv = false);
    }
  }

  Future<String?> _prompt(String title, {String? initialText}) {
    final c = TextEditingController(text: initialText);
    return showDialog<String>(
      context: context,
      builder: (ctx) => _ProtoDialog(
        title: title,
        body: TextField(controller: c, autofocus: true, style: _formInputText, decoration: _formDecoration(null)),
        actions: [
          ProtoButton.soft('Cancel', small: true, onTap: () => Navigator.of(ctx).pop()),
          ProtoButton('Save', small: true, onTap: () => Navigator.of(ctx).pop(c.text)),
        ],
      ),
    );
  }

  // ---------------- shared widgets ----------------
  /// The search-type filter as a `.chip` with a chevron (All / Groups / Tags / Number).
  Widget _filterDropdown() => PopupMenuButton<String>(
        onSelected: (v) => setState(() {
          _filter = v;
          _selectedSubFilter = null;
        }),
        position: PopupMenuPosition.under,
        offset: const Offset(0, 6),
        color: AppColors.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 10,
        shadowColor: const Color(0x5509180E),
        constraints: const BoxConstraints(minWidth: 200),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        itemBuilder: (_) => [
          for (final f in const ['All', 'Groups', 'Tags', 'Number'])
            PopupMenuItem(
              value: f,
              height: 44,
              child: Row(children: [
                Expanded(child: Text(f, style: AppText.sans(size: 13.5, weight: FontWeight.w600, color: AppColors.ink))),
                if (_filter == f) const Icon(Icons.check_rounded, size: 16, color: AppColors.evaGreen),
              ]),
            ),
        ],
        child: IgnorePointer(
          child: ProtoChip(
            label: _filter,
            trailing: const Icon(Icons.keyboard_arrow_down_rounded, size: 16, color: AppColors.ink2),
          ),
        ),
      );

  Widget _searchField(String hint) => ProtoSearchBox(
        controller: _searchCtrl,
        hint: hint,
        onChanged: (v) => setState(() => _query = v),
        trailing: _query.isNotEmpty
            ? GestureDetector(
                onTap: () => setState(() {
                  _query = '';
                  _searchCtrl.clear();
                }),
                child: const SizedBox(width: 28, height: 36, child: Icon(Icons.close_rounded, size: 16, color: AppColors.ink3)),
              )
            : null,
      );

  Widget _selectPill(List<ContactDto> filtered) {
    if (_selectMode) {
      final allSelected = _selected.length == filtered.length;
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          GestureDetector(
            onTap: () {
              setState(() {
                if (allSelected) {
                  _selected.clear();
                } else {
                  _selected.clear();
                  _selected.addAll(filtered.map((e) => e.id));
                }
              });
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
              child: Text(allSelected ? 'Deselect all' : 'Select all', style: _linkStyle),
            ),
          ),
          const SizedBox(width: 8),
          ProtoChip(
            label: 'Cancel',
            icon: Icons.close_rounded,
            onTap: () => setState(() { _selectMode = false; _selected.clear(); }),
          ),
        ],
      );
    } else {
      return ProtoChip(
        label: 'Select',
        icon: Icons.check_rounded,
        onTap: () => setState(() => _selectMode = true),
      );
    }
  }

  /// The UI-Contacts date range as a `.chip` (green once set) with a clear button.
  Widget _dateRangePill() {
    final hasFilter = _uiStartDate != null && _uiEndDate != null;
    String label;
    if (hasFilter) {
      String fmt(DateTime d) => '${d.day.toString().padLeft(2,'0')}/${d.month.toString().padLeft(2,'0')}/${d.year}';
      label = '${fmt(_uiStartDate!)} → ${fmt(_uiEndDate!)}';
    } else {
      label = 'Start date → End date';
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: GestureDetector(
            onTap: () => _pickUiDateRange(),
            child: ProtoChip(label: label, icon: Icons.calendar_today_outlined, selected: hasFilter),
          ),
        ),
        if (hasFilter)
          _iconActionBtn(Icons.close_rounded, AppColors.ink3, () {
            setState(() { _uiStartDate = null; _uiEndDate = null; });
            _reloadUi();
          }),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Add / Edit contact form
// ---------------------------------------------------------------------------

class _ContactForm extends StatefulWidget {
  final List<String> groups;
  final List<String> customAttributeKeys;
  final ContactDto? existing;
  final void Function(Map<String, dynamic> data) onSave;
  const _ContactForm({
    required this.groups,
    required this.customAttributeKeys,
    this.existing,
    required this.onSave,
  });

  @override
  State<_ContactForm> createState() => _ContactFormState();
}

class _ContactFormState extends State<_ContactForm> {
  late final _name = TextEditingController(text: widget.existing?.contactName ?? '');
  late final _mobile = TextEditingController(text: widget.existing?.contactNumber ?? '');
  
  List<CountryDto> _countries = [];
  bool _initializedCC = false;
  String _countryCode = '91';

  /// The mobile number's digit count for the picked country (India 10), from
  /// the same table the web uses; null for a code it doesn't list.
  int? get _requiredDigits => CountryCodesHelper.countryLengths[int.tryParse(_countryCode)];

  late final List<String> _formGroups = List<String>.from(widget.groups);
  // A new contact starts with no group: the field shows "Select group(s)..."
  // until one is picked. Editing keeps the contact's own groups.
  late final Set<String> _selectedGroups = Set<String>.from(widget.existing?.groups ?? const <String>[]);

  late final List<String> _allTags = {
    'premium', 'Vbc', 'test', 'vip',
    ...?widget.existing?.tags,
  }.toList();
  late final Set<String> _selectedTags = Set<String>.from(widget.existing?.tags ?? []);

  final Map<String, TextEditingController> _attrControllers = {};

  @override
  void initState() {
    super.initState();
    // Initialize custom attributes controllers from the backend schema ONLY
    for (final k in widget.customAttributeKeys) {
      dynamic val;
      if (widget.existing != null) {
        val = widget.existing!.customAttributes[k] ?? widget.existing!.customAttributes[k.toLowerCase()];
      }
      _attrControllers[k] = TextEditingController(text: val?.toString() ?? '');
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_countries.isEmpty) {
      AppScope.of(context).compose.fetchCountries().then((c) {
        if (mounted) {
          setState(() => _countries = c);
          _initCountryAndMobile();
        }
      }).catchError((_) {});
    } else {
      _initCountryAndMobile();
    }
  }

  void _initCountryAndMobile() {
    if (_initializedCC || _countries.isEmpty) return;
    _initializedCC = true;
    String mobile = widget.existing?.contactNumber ?? '';
    for (final c in _countries) {
      if (mobile.startsWith(c.dialCode) && mobile.length > c.dialCode.length) {
        setState(() {
          _countryCode = c.dialCode;
          _mobile.text = mobile.substring(c.dialCode.length);
        });
        break;
      }
    }
  }

  final _groupFilterController = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    _mobile.dispose();
    _groupFilterController.dispose();
    for (final c in _attrControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<String?> _promptDialog(String title, String hint) async {
    final controller = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => _ProtoDialog(
        title: title,
        body: TextField(controller: controller, autofocus: true, style: _formInputText, decoration: _formDecoration(hint)),
        actions: [
          ProtoButton.soft('Cancel', small: true, onTap: () => Navigator.of(ctx).pop()),
          ProtoButton('Add', small: true, onTap: () => Navigator.of(ctx).pop(controller.text)),
        ],
      ),
    );
  }

  Future<void> _addNewGroup() async {
    final name = await _promptDialog('New Group', 'Enter group name');
    if (name != null && name.trim().isNotEmpty) {
      final trimmed = name.trim();
      setState(() {
        if (!_formGroups.contains(trimmed)) {
          _formGroups.add(trimmed);
        }
        _selectedGroups.add(trimmed);
      });
    }
  }

  Future<void> _addNewTag() async {
    final name = await _promptDialog('New Tag', 'Enter tag name');
    if (name != null && name.trim().isNotEmpty) {
      final trimmed = name.trim();
      setState(() {
        if (!_allTags.contains(trimmed)) {
          _allTags.add(trimmed);
        }
        _selectedTags.add(trimmed);
      });
    }
  }

  Widget _groupDropdownPicker() {
    final selectedList = _selectedGroups.toList();
    final label = selectedList.isEmpty
        ? 'Select group(s)...'
        : (selectedList.length == 1 ? selectedList.first : '${selectedList.first} (+${selectedList.length - 1} more)');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        GestureDetector(
          onTap: _showGroupDropdownSheet,
          child: Container(
            height: 48,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: _formBox(active: selectedList.isNotEmpty),
            child: Row(
              children: [
                Icon(Icons.group_outlined, size: 18, color: selectedList.isNotEmpty ? AppColors.evaGreen : AppColors.ink3),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.sans(size: 14, weight: FontWeight.w500, color: selectedList.isNotEmpty ? AppColors.ink : AppColors.ink3),
                  ),
                ),
                const Icon(Icons.keyboard_arrow_down_rounded, size: 18, color: AppColors.ink3),
              ],
            ),
          ),
        ),
        if (selectedList.isNotEmpty) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final g in selectedList)
                ProtoChip(
                  label: g,
                  selected: true,
                  trailing: GestureDetector(
                    onTap: () => setState(() => _selectedGroups.remove(g)),
                    child: const Icon(Icons.close_rounded, size: 14, color: Colors.white),
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }

  void _showGroupDropdownSheet() {
    final searchCtrl = TextEditingController();
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) {
          final q = searchCtrl.text.toLowerCase().trim();
          final filtered = _formGroups.where((g) => g.toLowerCase().contains(q)).toList();
          final viewInsets = MediaQuery.of(ctx).viewInsets.bottom;
          final maxListHeight = ((MediaQuery.of(ctx).size.height - viewInsets - 180) * 0.4).clamp(100.0, 260.0);

          return _SheetFrame(
            title: 'Select Groups',
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ProtoSearchBox(
                    controller: searchCtrl,
                    hint: 'Search groups...',
                    onChanged: (_) => setSt(() {}),
                  ),
                  const SizedBox(height: 12),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: maxListHeight),
                    child: filtered.isEmpty
                        ? Padding(
                            padding: const EdgeInsets.symmetric(vertical: 20),
                            child: Center(
                              child: Text('No matching groups', style: ProtoText.t2(color: AppColors.ink3)),
                            ),
                          )
                        : ListView.separated(
                            shrinkWrap: true,
                            padding: EdgeInsets.zero,
                            itemCount: filtered.length,
                            separatorBuilder: (_, __) => const SizedBox(height: 2),
                            itemBuilder: (ctx, i) {
                              final g = filtered[i];
                              final isSel = _selectedGroups.contains(g);
                              return Material(
                                color: isSel ? AppColors.evaGreen50 : Colors.transparent,
                                borderRadius: BorderRadius.circular(16),
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(16),
                                  onTap: () {
                                    setState(() {
                                      if (_selectedGroups.contains(g)) {
                                        _selectedGroups.remove(g);
                                      } else {
                                        _selectedGroups.add(g);
                                      }
                                    });
                                    setSt(() {});
                                  },
                                  child: Padding(
                                    padding: const EdgeInsets.all(12),
                                    child: Row(children: [
                                      _CheckBox(isSel),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Text(
                                          g,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: ProtoText.t1(color: isSel ? AppColors.evaGreenDark : AppColors.ink).copyWith(fontSize: 14),
                                        ),
                                      ),
                                    ]),
                                  ),
                                ),
                              );
                            },
                          ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: ProtoButton.outline(
                          'New Group',
                          icon: Icons.add_rounded,
                          block: true,
                          onTap: () async {
                            await _addNewGroup();
                            setSt(() {});
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(child: ProtoButton('Done', block: true, onTap: () => Navigator.of(ctx).pop())),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _ccPicker() {
    return GestureDetector(
      onTap: _pickCountry,
      child: Container(
        height: 48,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: _formBox(),
        child: Row(
          children: [
            Expanded(
              child: Text(
                _ccLabel(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _formInputText,
              ),
            ),
            const Icon(Icons.keyboard_arrow_down_rounded, size: 18, color: AppColors.ink3),
          ],
        ),
      ),
    );
  }

  String _ccLabel() {
    if (_countryCode.isEmpty) return 'Select';
    final c = _countries.where((c) => c.dialCode == _countryCode);
    return c.isEmpty ? '+$_countryCode' : '+$_countryCode ${c.first.name}';
  }

  void _pickCountry() {
    if (_countries.isEmpty) return;
    final search = TextEditingController();
    showAppSheet(context, StatefulBuilder(builder: (ctx, setSt) {
      final q = search.text.toLowerCase();
      final list = _countries.where((c) => c.name.toLowerCase().contains(q) || c.dialCode.contains(q)).toList();
      return _sheetBody(
        ctx,
        title: 'Country Code',
        body: SizedBox(
          height: MediaQuery.of(ctx).size.height * 0.5,
          child: Column(children: [
            _AutofocusSearch(controller: search, hint: 'Search country or code', onChanged: (_) => setSt(() {})),
            const SizedBox(height: 8),
            Expanded(
              child: ListView(
                padding: EdgeInsets.zero,
                children: [
                  for (final c in list)
                    InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: () {
                        setState(() {
                          _countryCode = c.dialCode;
                          // A number longer than the new country allows is cleared, as on the web.
                          final max = _requiredDigits;
                          if (max != null && _mobile.text.length > max) _mobile.clear();
                        });
                        Navigator.of(ctx).pop();
                      },
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Row(children: [
                          Expanded(child: Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: ProtoText.t1().copyWith(fontSize: 14))),
                          const SizedBox(width: 10),
                          Text('+${c.dialCode}', style: AppText.sans(size: 12, weight: FontWeight.w700, color: AppColors.ink2)),
                          if (c.dialCode == _countryCode) ...[
                            const SizedBox(width: 10),
                            const Icon(Icons.check_rounded, size: 18, color: AppColors.evaGreen),
                          ],
                        ]),
                      ),
                    ),
                ],
              ),
            ),
          ]),
        ),
      );
    }));
  }

  void _save() {
    if (_name.text.trim().isEmpty) {
      appToast(context, 'Enter the contact name');
      return;
    }
    if (_mobile.text.trim().isEmpty) {
      appToast(context, 'Enter the mobile number');
      return;
    }
    // Same rule as the web: the number must have the country's digit count.
    final digits = _mobile.text.trim();
    final required = _requiredDigits;
    if (!RegExp(r'^\d+$').hasMatch(digits) ||
        (required != null ? digits.length != required : digits.length < 4 || digits.length > 15)) {
      appToast(context, required != null ? 'Phone number must be $required digits.' : 'Enter a valid mobile number');
      return;
    }
    if (_selectedGroups.isEmpty) {
      appToast(context, 'Please select at least one group');
      return;
    }

    final customAttrs = <String, dynamic>{};
    for (final entry in _attrControllers.entries) {
      customAttrs[entry.key] = entry.value.text.trim();
    }

    widget.onSave({
      'name': _name.text.trim(),
      'countryCode': _countryCode,
      'mobile': _mobile.text.trim(),
      'groups': _selectedGroups.toList(),
      'tags': _selectedTags.toList(),
      'customAttributes': customAttrs,
    });
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return _sheetBody(
      context,
      title: widget.existing != null ? 'Edit Contact' : 'Add Contact',
      body: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _formLabel('Group * (select one or more)', first: true),
            _groupDropdownPicker(),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 3,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _formLabel('Country Code *'),
                      _ccPicker(),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 4,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _formLabel('Mobile Number *'),
                      _formInput(
                        _mobile,
                        // The country code is picked separately; the field takes
                        // only the country's digit count, as on the web.
                        hint: 'X' * (_requiredDigits ?? 10),
                        keyboard: TextInputType.phone,
                        formatters: [
                          FilteringTextInputFormatter.digitsOnly,
                          if (_requiredDigits != null) LengthLimitingTextInputFormatter(_requiredDigits),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
            _formLabel('Contact Name *'),
            _formInput(_name, hint: 'Contact name'),
            _formLabel('Tags'),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final t in _allTags)
                  ProtoChip(
                    label: t,
                    selected: _selectedTags.contains(t),
                    onTap: () => setState(() {
                      if (_selectedTags.contains(t)) {
                        _selectedTags.remove(t);
                      } else {
                        _selectedTags.add(t);
                      }
                    }),
                  ),
                GestureDetector(
                  onTap: _addNewTag,
                  child: Container(
                    height: 34,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      color: AppColors.evaGreen50,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.add_rounded, size: 15, color: AppColors.evaGreenDark),
                        const SizedBox(width: 6),
                        Text('New tag', style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: AppColors.evaGreenDark)),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            if (_attrControllers.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text(
                'CUSTOM ATTRIBUTES',
                style: AppText.sans(size: 11, weight: FontWeight.w800, color: AppColors.ink3, letterSpacing: 0.4),
              ),
              for (final entry in _attrControllers.entries) ...[
                _formLabel(entry.key),
                _formInput(entry.value, hint: 'Enter ${entry.key}'),
              ],
            ],
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: ProtoButton.soft('Cancel', block: true, onTap: () => Navigator.of(context).pop()),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: ProtoButton('Save changes', block: true, onTap: _save),
                ),
              ],
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}



// ---------------------------------------------------------------------------
// shared bits
// ---------------------------------------------------------------------------

/// `.pill`: a group (green) or a #tag (grey).
class _Tag extends StatelessWidget {
  final String text;
  final bool hash;
  final VoidCallback? onDelete;
  const _Tag(this.text, {this.hash = false, this.onDelete});
  @override
  Widget build(BuildContext context) {
    final (Color, Color) pal = hash ? ProtoPal.grey : ProtoPal.green;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(color: pal.$1, borderRadius: BorderRadius.circular(999)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(hash ? '#$text' : text, maxLines: 1, style: AppText.sans(size: 10.5, weight: FontWeight.w800, color: pal.$2)),
          if (onDelete != null) ...[
            const SizedBox(width: 4),
            GestureDetector(
              onTap: onDelete,
              child: Icon(Icons.close_rounded, size: 10, color: pal.$2),
            ),
          ],
        ],
      ),
    );
  }
}

/// The tint "+ Add Tag" pill.
Widget _addTagChip() => Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: AppColors.evaGreen50,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.add_rounded, size: 14, color: AppColors.evaGreenDark),
          const SizedBox(width: 4),
          Text('Add Tag', style: AppText.sans(size: 10.5, weight: FontWeight.w800, color: AppColors.evaGreenDark)),
        ],
      ),
    );

String _initials(String name) {
  final parts = name.trim().split(RegExp(r'\s+'));
  if (parts.isEmpty || parts.first.isEmpty) return '?';
  if (parts.length == 1) return parts.first.characters.first.toUpperCase();
  return (parts.first.characters.first + parts.last.characters.first).toUpperCase();
}

/// Parses CSV text into normalized `{countryCode, mobile}` entries for blocking.
/// Supports headered (`CountryCode, Mobile`, `Name, Mobile`, `Mobile`, etc.) and
/// headerless CSVs, `,` or `;` delimiters, quoted cells, and `+91` / prefixed numbers.
List<Map<String, String>> parseBlockedContactsCsv(String csvText) {
  final cleaned = csvText.replaceAll('\uFEFF', '');
  final lines = cleaned.split(RegExp(r'\r?\n')).where((l) => l.trim().isNotEmpty).toList();
  if (lines.isEmpty) return const [];

  final delimiter = !lines.first.contains(',') && lines.first.contains(';') ? ';' : ',';

  List<String> splitRow(String line) {
    final out = <String>[];
    final buf = StringBuffer();
    var inQuotes = false;
    for (var i = 0; i < line.length; i++) {
      final ch = line[i];
      if (ch == '"') {
        if (inQuotes && i + 1 < line.length && line[i + 1] == '"') {
          buf.write('"');
          i++;
        } else {
          inQuotes = !inQuotes;
        }
      } else if (ch == delimiter && !inQuotes) {
        out.add(buf.toString().trim());
        buf.clear();
      } else {
        buf.write(ch);
      }
    }
    out.add(buf.toString().trim());
    return out;
  }

  final rows = lines.map(splitRow).toList();
  if (rows.isEmpty) return const [];

  final hasHeader = !rows.first.any((c) => c.replaceAll(RegExp(r'\D'), '').length >= 7);
  int ccCol = -1;
  int mobileCol = -1;

  if (hasHeader) {
    for (var i = 0; i < rows.first.length; i++) {
      final h = rows.first[i].toLowerCase().replaceAll(RegExp(r'[\s_\-]'), '');
      if (ccCol == -1 &&
          (h == 'cc' || h == 'code' || h == 'countrycode' || h == 'dialcode' || h.contains('country') || h.contains('dial'))) {
        ccCol = i;
        continue;
      }
      if (mobileCol == -1 &&
          !h.contains('name') &&
          !h.contains('country') &&
          (h == 'mobile' ||
              h == 'phone' ||
              h == 'number' ||
              h == 'contact' ||
              h.contains('mobile') ||
              h.contains('phone') ||
              h.contains('whatsapp') ||
              h.contains('number'))) {
        mobileCol = i;
      }
    }
  }

  final seen = <String>{};
  final contacts = <Map<String, String>>[];

  for (final row in hasHeader ? rows.skip(1) : rows) {
    if (row.isEmpty) continue;

    String rawMobile = '';
    String rawCc = '';

    if (mobileCol != -1) {
      rawMobile = mobileCol < row.length ? row[mobileCol] : '';
      rawCc = (ccCol != -1 && ccCol < row.length) ? row[ccCol] : '';
    } else if (row.length == 1) {
      rawMobile = row[0];
    } else {
      var bestIdx = -1;
      var bestDigits = 0;
      for (var i = 0; i < row.length; i++) {
        final dLen = row[i].replaceAll(RegExp(r'\D'), '').length;
        if (dLen > bestDigits) {
          bestDigits = dLen;
          bestIdx = i;
        }
      }
      if (bestIdx == -1 || bestDigits < 7) continue;
      rawMobile = row[bestIdx];

      if (ccCol != -1 && ccCol < row.length) {
        rawCc = row[ccCol];
      } else {
        for (var i = 0; i < row.length; i++) {
          if (i == bestIdx) continue;
          final cell = row[i].trim();
          if (RegExp(r'^\+?\d{1,4}$').hasMatch(cell)) {
            rawCc = cell;
            break;
          }
        }
      }
    }

    var mobileDigits = rawMobile.replaceAll(RegExp(r'\D'), '');
    final ccDigits = rawCc.replaceAll(RegExp(r'\D'), '');
    if (mobileDigits.length < 7 || mobileDigits.length > 15) continue;

    late String cc;
    late String mobile;
    if (ccDigits.isEmpty) {
      if (mobileDigits.startsWith('91') && mobileDigits.length == 12) {
        cc = '91';
        mobile = mobileDigits.substring(2);
      } else if (mobileDigits.startsWith('1') && mobileDigits.length == 11) {
        cc = '1';
        mobile = mobileDigits.substring(1);
      } else {
        cc = '91';
        mobile = mobileDigits;
      }
    } else {
      cc = ccDigits;
      if (mobileDigits.startsWith(cc + cc) && mobileDigits.length >= cc.length * 2 + 7) {
        mobile = mobileDigits.substring(cc.length * 2);
      } else if (mobileDigits.startsWith(cc) && mobileDigits.length >= cc.length + 7) {
        mobile = mobileDigits.substring(cc.length);
      } else {
        mobile = mobileDigits;
      }
    }

    if (mobile.length < 7) continue;
    final full = '$cc$mobile';
    if (seen.add(full)) {
      contacts.add({'countryCode': cc, 'mobile': mobile});
    }
  }

  return contacts;
}

/// Inclusive local-date range match used by the Blocked contacts date filter.
bool matchesBlockedDateRange(DateTime? timestamp, DateTime? startDate, DateTime? endDate) {
  if (startDate == null || endDate == null) return true;
  if (timestamp == null) return false;
  final day = timestamp.toLocal();
  final date = DateTime(day.year, day.month, day.day);
  final start = DateTime(startDate.year, startDate.month, startDate.day);
  final end = DateTime(endDate.year, endDate.month, endDate.day);
  return !date.isBefore(start) && !date.isAfter(end);
}

String _stamp(DateTime? d) {
  if (d == null) return '';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(d.day)}/${two(d.month)}/${d.year} ${two(d.hour)}:${two(d.minute)}:${two(d.second)}';
}

void showContactImportWizard(
  BuildContext context, {
  required List<String> groups,
  required List<String> customAttributeKeys,
  VoidCallback? onDone,
}) {
  showAppSheet(
    context,
    _ContactImportWizard(
      groups: groups,
      customAttributeKeys: customAttributeKeys,
      onDone: onDone,
    ),
  );
}

class _ContactImportWizard extends StatefulWidget {
  final List<String> groups;
  final List<String> customAttributeKeys;
  final VoidCallback? onDone;

  const _ContactImportWizard({
    required this.groups,
    required this.customAttributeKeys,
    this.onDone,
  });

  @override
  State<_ContactImportWizard> createState() => _ContactImportWizardState();
}

class _ContactImportWizardState extends State<_ContactImportWizard> {
  late final List<String> _availableGroups = List<String>.from(widget.groups);
  final Set<String> _selectedGroups = {};

  bool _fileChosen = false;
  String _fileName = '';
  List<List<String>> _parsedRows = [];
  List<String> _headers = [];

  String? _nameCol;
  String? _ccCol;
  String? _mobileCol;
  final Map<String, String?> _customAttrMapping = {};

  bool _importing = false;
  int _step = 0; // 0: Upload & Group, 1: Column Mapping, 2: Done

  Future<void> _pickCsvFile() async {
    try {
      final res = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['csv'],
        withData: true,
      );
      if (res == null || res.files.isEmpty) return;
      final file = res.files.first;

      Uint8List? bytes = file.bytes;
      if (bytes == null && file.path != null) {
        bytes = await File(file.path!).readAsBytes();
      }
      if (bytes == null) {
        if (mounted) appToast(context, 'Could not read file');
        return;
      }

      final content = utf8.decode(bytes, allowMalformed: true).replaceAll('\uFEFF', '');
      final lines = content.split(RegExp(r'\r?\n')).where((l) => l.trim().isNotEmpty).toList();
      final List<List<String>> rows = lines.map((l) {
        return l.split(RegExp(r'[,;]')).map((c) {
          var s = c.trim();
          if ((s.startsWith('"') && s.endsWith('"')) || (s.startsWith("'") && s.endsWith("'"))) {
            s = s.substring(1, s.length - 1).trim();
          }
          return s;
        }).toList();
      }).toList();

      if (rows.isEmpty || rows.first.isEmpty) {
        if (mounted) appToast(context, 'No columns found in CSV');
        return;
      }

      final List<String> headers = rows.first;
      if (mounted) {
        setState(() {
          _parsedRows = rows;
          _headers = headers;
          _fileName = file.name;
          _fileChosen = true;
          _autoMapColumns(headers);
        });
      }
    } catch (e) {
      if (mounted) appToast(context, 'Failed to read CSV: $e');
    }
  }

  void _autoMapColumns(List<String> headers) {
    String? findCol(List<String> keywords) {
      for (final h in headers) {
        final lower = h.toLowerCase();
        for (final kw in keywords) {
          if (lower.contains(kw)) return h;
        }
      }
      return null;
    }

    _nameCol = findCol(['name', 'full name', 'contact name', 'person']);
    _ccCol = findCol(['country', 'cc', 'dial', 'code']);
    _mobileCol = findCol(['mobile', 'phone', 'number', 'contact']);

    for (final attr in widget.customAttributeKeys) {
      final match = findCol([attr.toLowerCase()]);
      if (match != null) _customAttrMapping[attr] = match;
    }
  }

  void _proceedToMapping() {
    if (_selectedGroups.isEmpty) {
      appToast(context, 'Group is required. Please select at least one group.', isError: true);
      return;
    }
    if (!_fileChosen) {
      appToast(context, 'Choose a CSV file first', isError: true);
      return;
    }
    setState(() => _step = 1);
  }

  Future<void> _performImport() async {
    if (_nameCol == null || _nameCol!.isEmpty) {
      appToast(context, 'Please select the Contact Name column', isError: true);
      return;
    }
    if (_mobileCol == null || _mobileCol!.isEmpty) {
      appToast(context, 'Please select the Mobile Number column', isError: true);
      return;
    }

    final nameIdx = _headers.indexOf(_nameCol!);
    final mobileIdx = _headers.indexOf(_mobileCol!);
    final ccIdx = _ccCol != null ? _headers.indexOf(_ccCol!) : -1;

    final attrIndices = <String, int>{};
    _customAttrMapping.forEach((attrKey, colName) {
      if (colName != null && colName.isNotEmpty) {
        final idx = _headers.indexOf(colName);
        if (idx != -1) attrIndices[attrKey] = idx;
      }
    });

    final contactsList = <Map<String, dynamic>>[];
    for (var i = 1; i < _parsedRows.length; i++) {
      final row = _parsedRows[i];
      if (row.length <= nameIdx || row.length <= mobileIdx) continue;

      final name = row[nameIdx].trim();
      final mobileRaw = row[mobileIdx].replaceAll(RegExp(r'\D'), '').trim();
      if (name.isEmpty && mobileRaw.isEmpty) continue;

      String cc = '91';
      if (ccIdx != -1 && ccIdx < row.length) {
        final rawCc = row[ccIdx].replaceAll(RegExp(r'\D'), '').trim();
        if (rawCc.isNotEmpty) cc = rawCc;
      }

      final customAttrs = <String, dynamic>{};
      attrIndices.forEach((attrKey, idx) {
        if (idx < row.length) customAttrs[attrKey] = row[idx].trim();
      });

      contactsList.add({
        'countryCode': cc,
        'phoneNumber': mobileRaw,
        'contactNumber': '$cc$mobileRaw',
        'contactName': name,
        'groups': _selectedGroups.toList(),
        ...customAttrs,
      });
    }

    if (contactsList.isEmpty) {
      appToast(context, 'No valid contact rows found in CSV', isError: true);
      return;
    }

    setState(() => _importing = true);
    try {
      final repo = AppScope.of(context).contacts;
      await repo.importContacts(
        contacts: contactsList,
        groups: _selectedGroups.toList(),
      );
      if (!mounted) return;
      setState(() {
        _importing = false;
        _step = 2;
      });
    } catch (e) {
      if (mounted) {
        setState(() => _importing = false);
        appToast(context, e.toString().replaceFirst('Exception: ', ''), isError: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return _sheetBody(
      context,
      title: 'Import Contact',
      body: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.65),
        child: SingleChildScrollView(
          child: _step == 0
              ? _buildStep0Upload()
              : _step == 1
                  ? _buildStep1Mapping()
                  : _buildStep2Done(),
        ),
      ),
      footer: _step == 0
          ? ProtoButton('Next: Map Columns', icon: Icons.arrow_forward_rounded, block: true, onTap: _proceedToMapping)
          : _step == 1
              ? ProtoButton(_importing ? 'Importing...' : 'Import to Contacts', icon: Icons.check_circle_outline_rounded, block: true, busy: _importing, onTap: _importing ? () {} : _performImport)
              : ProtoButton('Done', icon: Icons.check_rounded, block: true, onTap: () {
                  Navigator.of(context).pop();
                  widget.onDone?.call();
                }),
    );
  }

  Widget _buildStep0Upload() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _formLabel('Group * (select at least one group)', first: true),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final g in _availableGroups)
              ProtoChip(
                label: g,
                selected: _selectedGroups.contains(g),
                onTap: () => setState(() {
                  if (_selectedGroups.contains(g)) {
                    _selectedGroups.remove(g);
                  } else {
                    _selectedGroups.add(g);
                  }
                }),
              ),
          ],
        ),
        _formLabel('Choose CSV File *'),
        _Dropzone(
          onTap: _pickCsvFile,
          filled: _fileChosen,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(_fileChosen ? Icons.description_outlined : Icons.file_upload_outlined, size: 22, color: _fileChosen ? AppColors.ink : AppColors.ink3),
              const SizedBox(height: 6),
              Text.rich(
                _fileChosen
                    ? TextSpan(children: [
                        TextSpan(text: _fileName, style: const TextStyle(fontWeight: FontWeight.w700)),
                        TextSpan(text: ' (${_parsedRows.length - 1} rows)'),
                      ])
                    : const TextSpan(text: 'Upload CSV File'),
                textAlign: TextAlign.center,
                style: AppText.sans(size: 12.5, weight: FontWeight.w500, color: _fileChosen ? AppColors.ink : AppColors.ink3),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildStep1Mapping() {
    final colOptions = [('', "Don't map"), for (final h in _headers) (h, h)];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Map CSV columns to Contact fields. Required fields (*) must be mapped.',
          style: AppText.sans(size: 12.5, weight: FontWeight.w500, color: AppColors.ink2, height: 1.4),
        ),
        _formLabel('Contact Name *'),
        _formSelect<String>(
          value: _nameCol,
          placeholder: 'Select column',
          options: colOptions,
          onChanged: (v) => setState(() => _nameCol = v),
        ),
        _formLabel('Country Code *'),
        _formSelect<String>(
          value: _ccCol,
          placeholder: 'Select column (default +91)',
          options: colOptions,
          onChanged: (v) => setState(() => _ccCol = v),
        ),
        _formLabel('Mobile Number *'),
        _formSelect<String>(
          value: _mobileCol,
          placeholder: 'Select column',
          options: colOptions,
          onChanged: (v) => setState(() => _mobileCol = v),
        ),
        if (widget.customAttributeKeys.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text('CUSTOM ATTRIBUTES', style: AppText.sans(size: 11, weight: FontWeight.w800, color: AppColors.ink3, letterSpacing: 0.4)),
          for (final attr in widget.customAttributeKeys) ...[
            _formLabel(attr),
            _formSelect<String>(
              value: _customAttrMapping[attr],
              placeholder: 'Select column',
              options: colOptions,
              onChanged: (v) => setState(() => _customAttrMapping[attr] = v),
            ),
          ],
        ],
      ],
    );
  }

  Widget _buildStep2Done() {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 40),
      child: Center(
        child: Column(
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: const BoxDecoration(color: AppColors.evaGreen50, shape: BoxShape.circle),
              child: const Icon(Icons.check_rounded, size: 34, color: AppColors.evaGreen),
            ),
            const SizedBox(height: 10),
            Text('Contacts Imported Successfully!', textAlign: TextAlign.center, style: AppText.display(size: 19, weight: FontWeight.w700, letterSpacing: -0.4)),
            const SizedBox(height: 6),
            Text('Imported into ${_selectedGroups.join(', ')}', textAlign: TextAlign.center, style: ProtoText.t3()),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// New-UI building blocks for this screen (presentation only)
// ---------------------------------------------------------------------------

/// `.card` (contacts list): white, 20 radius, hairline border, whisper shadow.
final BoxDecoration _cardDeco = BoxDecoration(
  color: Colors.white,
  borderRadius: BorderRadius.circular(20),
  border: Border.all(color: const Color(0xFFE9EFE6)),
  boxShadow: AppColors.shadowXs,
);

/// A tappable `.card` (tap / long-press like the old [AppCard]).
class _Card extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  const _Card({required this.child, this.padding = const EdgeInsets.all(14), this.onTap, this.onLongPress});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: _cardDeco,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          borderRadius: BorderRadius.circular(20),
          child: Padding(padding: padding, child: child),
        ),
      ),
    );
  }
}

/// `.check`: a 22px rounded box; green with a white tick when on.
class _CheckBox extends StatelessWidget {
  final bool on;
  const _CheckBox(this.on);

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      width: 22,
      height: 22,
      decoration: BoxDecoration(
        color: on ? AppColors.evaGreen : Colors.white,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: on ? AppColors.evaGreen : const Color(0xFFC9C4B5), width: 2),
      ),
      child: on ? const Icon(Icons.check_rounded, size: 14, color: Colors.white) : null,
    );
  }
}

/// A 32px green pill button (Unblock).
class _SmallPillButton extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  const _SmallPillButton({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 32,
      decoration: BoxDecoration(
        gradient: AppColors.buttonGradient,
        borderRadius: BorderRadius.circular(999),
        boxShadow: const [BoxShadow(color: Color(0x4D56C221), blurRadius: 18, offset: Offset(0, 8))],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Center(
              widthFactor: 1,
              child: Text(
                label,
                style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: Colors.white)
                    .copyWith(shadows: const [Shadow(color: Color(0x40235A0C), blurRadius: 1, offset: Offset(0, 1))]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A `.search` box whose field takes focus as soon as it is shown.
class _AutofocusSearch extends StatelessWidget {
  final TextEditingController controller;
  final String hint;
  final ValueChanged<String>? onChanged;
  const _AutofocusSearch({required this.controller, required this.hint, this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 46,
      padding: const EdgeInsets.only(left: 14, right: 12),
      decoration: BoxDecoration(
        color: AppColors.surface2,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE1E8DE)),
      ),
      child: Row(children: [
        const Icon(Icons.search_rounded, size: 18, color: AppColors.ink3),
        const SizedBox(width: 9),
        Expanded(
          child: TextField(
            controller: controller,
            autofocus: true,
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
  }
}

/// A sheet's content inside [showAppSheet] (which already draws the white
/// sheet and its handle): the `.bs-head` title with the close square, then
/// [body] and an optional [footer].
Widget _sheetBody(BuildContext context, {required String title, required Widget body, Widget? footer}) {
  return Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Row(children: [
          Expanded(
            child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.display(size: 20, weight: FontWeight.w700, letterSpacing: -0.4)),
          ),
          ProtoIconButton(Icons.close_rounded, onTap: () => Navigator.of(context).maybePop()),
        ]),
      ),
      Flexible(child: body),
      if (footer != null) ...[const SizedBox(height: 14), footer],
    ],
  );
}

/// A whole bottom sheet (`.bsheet`) for [showModalBottomSheet]: white, 28px
/// top corners, the grab handle, the title (and an optional muted line under
/// it) with the close square, then [child]. Lifts above the keyboard.
class _SheetFrame extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget child;
  const _SheetFrame({required this.title, this.subtitle, required this.child});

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
      padding: EdgeInsets.only(bottom: mq.viewInsets.bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const ProtoSheetHandle(),
          ProtoSheetHeader(title),
          if (subtitle != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
              child: Text(subtitle!, style: AppText.sans(size: 12.5, weight: FontWeight.w500, color: AppColors.ink3)),
            ),
          Flexible(
            child: Padding(
              padding: EdgeInsets.fromLTRB(20, 12, 20, 24 + mq.padding.bottom),
              child: child,
            ),
          ),
        ],
      ),
    );
  }
}

/// `.dlg`: a centred white card — title in the heading font, a message or
/// a field, and right-aligned small buttons.
class _ProtoDialog extends StatelessWidget {
  final String title;
  final String? message;
  final Widget? body;
  final List<Widget> actions;
  const _ProtoDialog({required this.title, this.message, this.body, required this.actions});

  @override
  Widget build(BuildContext context) {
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
            Text(title, style: AppText.display(size: 19, weight: FontWeight.w700, letterSpacing: -0.4)),
            if (message != null) ...[
              const SizedBox(height: 12),
              Text(message!, style: AppText.sans(size: 12.5, weight: FontWeight.w500, color: AppColors.ink2, height: 1.5)),
            ],
            if (body != null) ...[const SizedBox(height: 12), body!],
            const SizedBox(height: 18),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                for (var i = 0; i < actions.length; i++) ...[if (i > 0) const SizedBox(width: 8), actions[i]],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// `.dropzone`: a dashed, page-coloured box; solid green once a file is chosen.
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

// ── form fields (`.field`, `.input`) ──

/// `.field > span`: 12px bold label; a trailing " *" is drawn red (`.req`).
Widget _formLabel(String t, {bool first = false}) {
  final req = t.contains(' *');
  final style = AppText.sans(size: 12, weight: FontWeight.w700, color: AppColors.ink2);
  return Padding(
    padding: EdgeInsets.only(bottom: 6, top: first ? 4 : 14),
    child: req
        ? Text.rich(
            TextSpan(children: [
              TextSpan(text: t.substring(0, t.indexOf(' *'))),
              const TextSpan(text: ' *', style: TextStyle(color: AppColors.danger)),
              TextSpan(text: t.substring(t.indexOf(' *') + 2)),
            ]),
            style: style,
          )
        : Text(t, style: style),
  );
}

final TextStyle _formInputText = AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink);

BoxDecoration _formBox({bool active = false}) => BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: active ? AppColors.evaGreen : AppColors.line, width: 1.5),
    );

InputDecoration _formDecoration(String? hint) => InputDecoration(
      hintText: hint,
      hintStyle: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink3),
      filled: true,
      fillColor: Colors.white,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: AppColors.line, width: 1.5)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: AppColors.line, width: 1.5)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: AppColors.evaGreen, width: 1.5)),
    );

Widget _formInput(TextEditingController c, {String? hint, TextInputType? keyboard, int maxLines = 1, List<TextInputFormatter>? formatters, ValueChanged<String>? onChanged}) => TextField(
      controller: c,
      keyboardType: keyboard,
      maxLines: maxLines,
      inputFormatters: formatters,
      onChanged: onChanged,
      style: _formInputText,
      decoration: _formDecoration(hint),
    );

/// A select field: the `.input` box with a chevron, opening the option menu.
Widget _formSelect<T>({required T? value, required String placeholder, required List<(T, String)> options, required ValueChanged<T> onChanged}) {
  return Builder(builder: (context) {
    final label = value == null ? placeholder : (options.where((o) => o.$1 == value).isEmpty ? placeholder : options.firstWhere((o) => o.$1 == value).$2);
    return PopupMenuButton<T>(
      onSelected: onChanged,
      position: PopupMenuPosition.under,
      constraints: const BoxConstraints(maxHeight: 360),
      color: AppColors.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 10,
      shadowColor: const Color(0x5509180E),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      itemBuilder: (_) => [
        for (final o in options)
          PopupMenuItem(
            value: o.$1,
            height: 42,
            child: Row(children: [
              Expanded(child: Text(o.$2, style: AppText.sans(size: 13.5, weight: FontWeight.w600, color: o.$1 == value ? AppColors.evaGreenDark : AppColors.ink))),
              if (o.$1 == value) const Icon(Icons.check_rounded, size: 16, color: AppColors.evaGreen),
            ]),
          ),
      ],
      child: Container(
        height: 48,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: _formBox(),
        child: Row(children: [
          Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.sans(size: 14, weight: FontWeight.w500, color: value == null ? AppColors.ink3 : AppColors.ink))),
          const Icon(Icons.keyboard_arrow_down_rounded, size: 18, color: AppColors.ink3),
        ]),
      ),
    );
  });
}
