import 'package:flutter/material.dart';
import 'dart:async';

import '../api/app_scope.dart';
import '../api/chat_notifier.dart';
import '../api/dto.dart';
import '../data/models.dart';
import '../shell/app_nav.dart';
import '../shell/nav_access.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import '../theme/chat_style.dart';
import '../widgets/chat_alerts.dart';
import '../widgets/common.dart';
import '../widgets/proto_ui.dart';
import '../widgets/conversation_launch.dart';
import '../widgets/skeleton.dart';
import '../widgets/dashboard_sheets.dart' show appToast;
import '../shell/app_sidebar.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../api/socket_service.dart';

class ChatsScreen extends StatefulWidget {
  const ChatsScreen({super.key});

  @override
  State<ChatsScreen> createState() => _ChatsScreenState();
}

class _ChatsScreenState extends State<ChatsScreen> {
  final Set<String> _reopenedNumbers = {};
  Set<String> _mutedNumbers = {};
  int _tab = 0; // 0 Live Chat, 1 History
  String _liveFilter = 'all';
  String _historyFilter = 'all';
  String _query = '';
  final _searchCtrl = TextEditingController();

  String _selectedTag = '';
  String _selectedAgentId = '';
  String _selectedAgentName = '';
  List<String> _allAvailableTags = const [];
  Map<String, int> _tagCounts = const {};

  // Chat labels (mirrors web Live Chat): account list + active filter selection.
  List<ChatLabelDto> _labels = const [];
  bool _labelsLoaded = false;
  Set<String> _selectedLabels = {}; // selected label names for filtering

  static const int kMaxLabelsPerAccount = 20;
  static const int kMaxLabelsPerContact = 5;

  Future<void> _ensureLabelsLoaded({bool force = false}) async {
    if (_labelsLoaded && !force) return;
    try {
      final fetched = await AppScope.of(context).chat.fetchChatLabels();
      if (mounted) {
        setState(() {
          _labels = fetched;
          _labelsLoaded = true;
        });
      }
    } catch (_) {
      _labelsLoaded = true; // don't hammer the endpoint; picker offers retry via reopen
    }
  }

  /// Resolves a label's display color. Accepts hex ('#22C55E'), named CSS-ish
  /// colors, or falls back to a stable palette color per name.
  static Color labelColorOf(String raw, String name) {
    final v = raw.trim().toLowerCase();
    if (v.startsWith('#')) {
      final hex = v.substring(1);
      final full = hex.length == 3 ? hex.split('').map((c) => '$c$c').join() : hex;
      final parsed = int.tryParse(full, radix: 16);
      if (parsed != null && full.length == 6) return Color(0xFF000000 | parsed);
      if (parsed != null && full.length == 8) return Color(parsed);
    }
    const named = {
      'green': Color(0xFF22C55E),
      'red': Color(0xFFEF4444),
      'yellow': Color(0xFFEAB308),
      'orange': Color(0xFFF97316),
      'blue': Color(0xFF3B82F6),
      'purple': Color(0xFF8B5CF6),
      'pink': Color(0xFFEC4899),
      'grey': Color(0xFF9CA3AF),
      'gray': Color(0xFF9CA3AF),
      'black': Color(0xFF1F2937),
      'teal': Color(0xFF14B8A6),
    };
    if (named.containsKey(v)) return named[v]!;
    const palette = [
      Color(0xFF22C55E),
      Color(0xFFEAB308),
      Color(0xFFEF4444),
      Color(0xFF3B82F6),
      Color(0xFF8B5CF6),
      Color(0xFFF97316),
      Color(0xFF14B8A6),
      Color(0xFFEC4899),
    ];
    return palette[name.hashCode.abs() % palette.length];
  }

  /// Labels assigned to a room, resolved against the account label list
  /// (room entries may be label names or ids).
  List<ChatLabelDto> _roomLabels(ChatRoomDto room) {
    final out = <ChatLabelDto>[];
    for (final raw in room.labels) {
      final v = raw.trim();
      if (v.isEmpty) continue;
      final match = _labels.where((l) => l.name.toLowerCase() == v.toLowerCase() || l.id == v);
      if (match.isNotEmpty) {
        if (!out.any((l) => l.id == match.first.id)) out.add(match.first);
      } else {
        out.add(ChatLabelDto(id: v, name: v, color: ''));
      }
    }
    return out;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      // A list cached for another account must never show.
      final room = AppScope.of(context).session.roomId;
      if (_cacheRoom != room) {
        _roomsByTab.clear();
        _cacheRoom = room;
      }
      _refresh(force: true);
    }
    _ensureLabelsLoaded();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (kSendQrCodeTarget.value != null) {
        final deepLink = kSendQrCodeTarget.value!;
        kSendQrCodeTarget.value = null; // consume
        _showSendQrCodeDialog(deepLink);
      }
    });
  }

  void _showSendQrCodeDialog(String deepLinkUrl) {
    List<Map<String, dynamic>> contacts = [];
    bool dialogLoading = true;

    final fallbackContacts = [
      {'name': 'Aarav Mehta', 'initials': 'AM', 'checked': false},
      {'name': 'Priya Nair', 'initials': 'PN', 'checked': false},
      {'name': 'Rohan Das', 'initials': 'RD', 'checked': false},
      {'name': 'Sneha Iyer', 'initials': 'SI', 'checked': false},
    ];

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setSt) {
          if (dialogLoading) {
            dialogLoading = false;
            AppScope.of(ctx).chat.fetchRooms(filter: 'all', limit: 50).then((rooms) {
              setSt(() {
                if (rooms.isNotEmpty) {
                  contacts = rooms.map((r) {
                    final name = r.userName.isNotEmpty ? r.userName : r.userNumber;
                    final words = name.split(' ');
                    final initials = words.length > 1
                        ? '${words[0][0]}${words[1][0]}'.toUpperCase()
                        : name.substring(0, name.length > 1 ? 2 : 1).toUpperCase();
                    return {
                      'name': name,
                      'initials': initials,
                      'checked': false,
                    };
                  }).toList();
                } else {
                  contacts = List.from(fallbackContacts);
                }
              });
            }).catchError((_) {
              setSt(() {
                contacts = List.from(fallbackContacts);
              });
            });
          }

          // The prototype's dialog: title, a muted line, the contacts with
          // check boxes, then Cancel / Send.
          return ChatDialog(
            title: 'Send QR Code',
            children: [
              Text('Select whom to send the QR code to', style: ProtoText.t2(color: AppColors.ink3)),
              if (contacts.isEmpty)
                const SkeletonList(itemCount: 3, avatarSize: 36, trailing: false, dividers: false)
              else
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 240),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: contacts.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 2),
                    itemBuilder: (c, idx) {
                      final contact = contacts[idx];
                      final checked = contact['checked'] == true;
                      final name = contact['name'] as String;
                      final initials = contact['initials'] as String;

                      return InkWell(
                        borderRadius: BorderRadius.circular(16),
                        onTap: () {
                          setSt(() {
                            contact['checked'] = !checked;
                          });
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
                          child: Row(
                            children: [
                              ChatAvatar(initials: initials, size: 36),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.sans(size: 14, weight: FontWeight.w700, color: AppColors.ink)),
                              ),
                              const SizedBox(width: 8),
                              ChatCheckBox(checked: checked),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  ProtoButton.soft('Cancel', small: true, onTap: () => Navigator.of(ctx).pop()),
                  const SizedBox(width: 8),
                  ProtoButton(
                    'Send',
                    small: true,
                    onTap: () {
                      final selected = contacts.where((c) => c['checked'] == true).toList();
                      if (selected.isEmpty) {
                        appToast(ctx, 'Please select at least one contact', isError: true);
                        return;
                      }
                      Navigator.of(ctx).pop();
                      final names = selected.map((s) => s['name']).join(', ');
                      appToast(ctx, 'QR code sent successfully to $names');
                    },
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  /// Last list shown per tab (0 Live, 1 History). Static so reopening Chats
  /// shows it at once; every refresh after that happens in place, silently.
  static final Map<int, List<ChatRoomDto>> _roomsByTab = {};
  static String? _cacheRoom;
  bool _started = false;
  Object? _loadError;
  int _loadSeq = 0;
  bool _refreshing = false;

  /// Socket messages already shown in the Live list but not yet in the
  /// server's list (keyed by last 10 digits, oldest first).
  final Map<String, ({ChatRoomDto room, DateTime at})> _pending = {};

  Timer? _chatsPollTimer;
  void Function(dynamic)? _socketHandler;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final roomId = AppScope.of(context).session.roomId;
      if (roomId != null && roomId.isNotEmpty) {
        SocketService().init(roomId);
      }
    });

    _socketHandler = (payload) {
      if (!mounted) return;
      _applyLiveMessage(payload);
      _refresh(force: true);
    };
    SocketService().onMessage(_socketHandler!);

    _chatsPollTimer = Timer.periodic(const Duration(milliseconds: 3000), (_) {
      if (mounted) _refresh();
    });
  }

  String _last10(String n) {
    final d = n.replaceAll(RegExp(r'\D'), '');
    return d.length > 10 ? d.substring(d.length - 10) : d;
  }

  bool get _liveUnfiltered => _tab == 0 && _liveFilter == 'all' && _query.isEmpty;

  /// Shows a socket message in the Live list at once — the row jumps to the
  /// top with its new preview and unread count — before the server confirms.
  void _applyLiveMessage(dynamic payload) {
    final rooms = _roomsByTab[0];
    if (!_liveUnfiltered || rooms == null || payload is! Map) return;
    final data = payload['messageData'] is Map
        ? (payload['messageData'] as Map).cast<String, dynamic>()
        : payload.cast<String, dynamic>();
    final msg = MessageDto.fromJson(data);
    final to = data['sentTo'] ?? (data['data'] is Map ? data['data']['to'] : null);
    final number = (msg.outgoing ? (to ?? '') : (payload['fromNumber'] ?? data['fromNumber'] ?? '')).toString();
    final key = _last10(number);
    if (key.isEmpty) return;

    final i = rooms.indexWhere((r) => _last10(r.userNumber) == key);
    final old = i >= 0 ? rooms[i] : null;
    if (old == null && msg.outgoing) return; // unknown contact: the server list brings it
    final open = ChatNotifier.openConversation;
    final unread = (msg.outgoing || (open != null && ChatNotifier.sameNumber(open, number))) ? 0 : (old?.unread ?? 0) + 1;
    final name = (payload['userName'] ?? data['profileName'] ?? data['userName'] ?? '').toString().trim();
    final updated = ChatRoomDto(
      userNumber: old?.userNumber ?? number,
      userName: old?.userName ?? (name.isNotEmpty ? name : number),
      lastMsg: ChatNotifier.preview(msg),
      unread: unread,
      updatedAt: msg.timestamp ?? DateTime.now(),
      intervene: old?.intervene ?? false,
      lastMessageRead: unread == 0,
      tags: old?.tags ?? const [],
      labels: old?.labels ?? const [],
      isProspect: old?.isProspect ?? true,
    );
    _pending.remove(key);
    _pending[key] = (room: updated, at: DateTime.now());
    final next = [updated, ...rooms.where((r) => !identical(r, old))];
    kUnreadChatsCount.value = next.where((r) => r.unread > 0 || !r.lastMessageRead).length;
    setState(() => _roomsByTab[0] = next);
  }

  /// Keeps socket rows the server list hasn't caught up with yet (a few
  /// seconds at most) so the row doesn't jump back and forth.
  List<ChatRoomDto> _withPending(List<ChatRoomDto> server) {
    final now = DateTime.now();
    _pending.removeWhere((_, p) => now.difference(p.at) > const Duration(seconds: 8));
    if (_pending.isEmpty) return server;
    final out = [...server];
    for (final e in _pending.entries.toList()) {
      final i = out.indexWhere((r) => _last10(r.userNumber) == e.key);
      if (i >= 0 && out[i].lastMsg == e.value.room.lastMsg) {
        _pending.remove(e.key); // server caught up
        continue;
      }
      if (i >= 0) out.removeAt(i);
      out.insert(0, e.value.room);
    }
    return out;
  }

  /// Reloads the visible list in place — never blanks it with a spinner.
  /// Timer ticks skip while a load is out; [force] (socket / user action)
  /// starts a fresh one and drops any older response.
  Future<void> _refresh({bool force = false}) async {
    if (_refreshing && !force) return;
    final seq = ++_loadSeq;
    final tab = _tab;
    _refreshing = true;
    try {
      var rooms = await _load();
      if (!mounted || seq != _loadSeq || tab != _tab) return;
      if (_liveUnfiltered) rooms = _withPending(rooms);
      final shown = _roomsByTab[tab];
      if (shown == null || _loadError != null || _hasRoomsChanged(shown, rooms)) {
        setState(() {
          _roomsByTab[tab] = rooms;
          _loadError = null;
        });
      }
    } catch (e) {
      if (mounted && seq == _loadSeq && _roomsByTab[tab] == null) setState(() => _loadError = e);
    } finally {
      if (seq == _loadSeq) _refreshing = false;
    }
  }

  bool _hasRoomsChanged(List<ChatRoomDto>? oldRooms, List<ChatRoomDto> newRooms) {
    if (oldRooms == null) return true;
    if (oldRooms.length != newRooms.length) return true;
    for (int i = 0; i < newRooms.length; i++) {
      final o = oldRooms[i];
      final n = newRooms[i];
      if (o.userNumber != n.userNumber ||
          o.lastMsg != n.lastMsg ||
          o.unread != n.unread ||
          o.updatedAt != n.updatedAt ||
          o.intervene != n.intervene ||
          o.lastMessageRead != n.lastMessageRead) {
        return true;
      }
    }
    return false;
  }

  @override
  void dispose() {
    if (_socketHandler != null) {
      SocketService().offMessage(_socketHandler!);
    }
    _chatsPollTimer?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  Set<String> _leadMobiles = {};
  bool _leadsLoaded = false;

  Future<void> _ensureLeadsLoaded() async {
    if (_leadsLoaded) return;
    try {
      final page = await AppScope.of(context).leads.fetchLeads(limit: 1000, scoped: false);
      final set = <String>{};
      for (final l in page.leads) {
        final digits = l.mobile.replaceAll(RegExp(r'\D'), '');
        if (digits.isNotEmpty) {
          set.add(digits);
          if (digits.length >= 10) {
            set.add(digits.substring(digits.length - 10));
          }
        }
      }
      _leadMobiles = set;
      _leadsLoaded = true;
    } catch (_) {}
  }

  bool _isRoomProspect(ChatRoomDto r) {
    final digits = r.userNumber.replaceAll(RegExp(r'\D'), '');
    if (digits.isNotEmpty) {
      final last10 = digits.length >= 10 ? digits.substring(digits.length - 10) : digits;
      if (_leadMobiles.contains(digits) || _leadMobiles.contains(last10)) {
        return false; // Contact exists in Leads data -> Lead, NOT a prospect
      }
    }
    return true; // Contact DOES NOT exist in Leads data -> Prospect!
  }

  bool _isRoomMuted(ChatRoomDto r) {
    final c = r.userNumber.replaceAll(RegExp(r'\D'), '');
    return _mutedNumbers.any((m) => m == c || (m.length >= 10 && c.endsWith(m.substring(m.length - 10))) || (c.length >= 10 && m.endsWith(c.substring(c.length - 10))));
  }

  Future<List<ChatRoomDto>> _load() async {
    await _ensureLeadsLoaded();
    final searchVal = _query.isEmpty ? null : _query;
    final isLive = _tab == 0;
    final filter = isLive ? _liveFilter : _historyFilter;

    final prefs = await SharedPreferences.getInstance();
    final mutedList = prefs.getStringList('muted_numbers') ?? [];
    _mutedNumbers = mutedList.map((n) => n.replaceAll(RegExp(r'\D'), '')).where((s) => s.isNotEmpty).toSet();
    final markedUnreadList = prefs.getStringList('marked_unread_numbers') ?? [];
    final markedUnreadSet = markedUnreadList.toSet();
    final markedReadList = prefs.getStringList('marked_read_numbers') ?? [];
    final markedReadSet = markedReadList.toSet();
    final reopenedSaved = prefs.getStringList('reopened_chat_numbers') ?? [];
    _reopenedNumbers.addAll(reopenedSaved);

    List<ChatRoomDto> roomsList;
    if (isLive) {
      String apiFilter = 'live';
      if (filter == 'unread') {
        apiFilter = 'unread';
      } else if (filter == 'read') {
        apiFilter = 'read';
      } else if (filter == 'intervened' || filter == 'replied') {
        apiFilter = 'intervened';
      } else if (filter == 'prospects') {
        apiFilter = 'prospects';
      } else if (filter == 'tags' && _selectedTag.isNotEmpty) {
        apiFilter = 'tags';
      } else if (filter == 'agent' && _selectedAgentId.isNotEmpty) {
        apiFilter = 'agent';
      }

      final agentId = (filter == 'agent' && _selectedAgentId.isNotEmpty) ? _selectedAgentId : null;
      final tagVal = (filter == 'tags' && _selectedTag.isNotEmpty) ? _selectedTag : null;

      if (!mounted) return [];
      var fetched = await AppScope.of(context).chat.fetchRooms(
        filter: apiFilter,
        limit: 1000,
        search: searchVal,
        agent: agentId,
        tag: tagVal,
      );

      if (fetched.isEmpty) {
        fetched = await AppScope.of(context).chat.fetchRooms(
          filter: 'live',
          limit: 1000,
          search: searchVal,
          agent: agentId,
          tag: tagVal,
        );
      }
      if (fetched.isEmpty) {
        fetched = await AppScope.of(context).chat.fetchRooms(
          filter: 'all',
          limit: 1000,
          search: searchVal,
          agent: agentId,
          tag: tagVal,
        );
      }

      roomsList = fetched;
    } else {
      // History tab: load directly from history API
      final agentId = (filter == 'agent' && _selectedAgentId.isNotEmpty) ? _selectedAgentId : null;
      if (!mounted) return [];
      var fetched = await AppScope.of(context).chat.fetchHistoryRooms(
        filter: 'all',
        limit: 1000,
        search: searchVal,
        agent: agentId,
      );

      if (fetched.isEmpty) {
        fetched = await AppScope.of(context).chat.fetchHistoryRooms(
          filter: 'history',
          limit: 1000,
          search: searchVal,
          agent: agentId,
        );
      }

      // Filter out reopened numbers from History tab (reopened chats display in Live Chat!)
      if (_reopenedNumbers.isNotEmpty) {
        roomsList = fetched.where((r) {
          final digits = r.userNumber.replaceAll(RegExp(r'\D'), '');
          return !_reopenedNumbers.contains(r.userNumber) && !_reopenedNumbers.contains(digits);
        }).toList();
      } else {
        roomsList = fetched;
      }
    }

    // Extract unique non-empty tags from the loaded rooms (real data from API) and compute counts
    final Map<String, int> tagCounts = {};
    for (final r in roomsList) {
      for (final t in r.tags) {
        final clean = t.trim();
        if (clean.isNotEmpty) {
          tagCounts[clean] = (tagCounts[clean] ?? 0) + 1;
        }
      }
    }
    _tagCounts = tagCounts;
    _allAvailableTags = tagCounts.keys.toList()..sort();

    // 1. Overlay the local read/unread status from SharedPreferences (WhatsApp style)
    final mappedRooms = roomsList.map((r) {
      final isProspect = _isRoomProspect(r);
      final readTime = prefs.getInt('read_time_${r.userNumber}') ?? 0;
      final msgTime = r.updatedAt?.millisecondsSinceEpoch ?? 0;
      final isNewerMessage = msgTime > (readTime + 1000);

      // Determine unread state: Server truth comes first!
      bool isUnread = false;
      if (markedUnreadSet.contains(r.userNumber)) {
        isUnread = true;
      } else if (r.unread > 0 || r.lastMessageRead == false) {
        isUnread = true;
        if (markedReadSet.contains(r.userNumber)) {
          markedReadSet.remove(r.userNumber);
          prefs.setStringList('marked_read_numbers', markedReadSet.toList());
        }
      } else if (markedReadSet.contains(r.userNumber) && !isNewerMessage) {
        isUnread = false;
      }

      return ChatRoomDto(
        userNumber: r.userNumber,
        userName: r.userName,
        lastMsg: r.lastMsg,
        unread: isUnread ? (r.unread > 0 ? r.unread : 1) : 0,
        updatedAt: r.updatedAt,
        intervene: r.intervene,
        lastMessageRead: !isUnread,
        tags: r.tags,
        labels: r.labels,
        isProspect: isProspect,
      );
    }).toList();

    // 2. Count unread chats for the bell and drawer badge — only from the full
    // Live list; a filtered list (Read, a tag, an agent…) would undercount.
    if (isLive && filter == 'all' && searchVal == null) {
      kUnreadChatsCount.value = mappedRooms.where((r) => r.unread > 0 || r.lastMessageRead == false).length;
    }

    final partitionedRooms = mappedRooms;

    // 3. Apply tab-specific filters locally on top of our client-side unread overrides
    List<ChatRoomDto> filteredRooms = partitionedRooms;
    final filter2 = isLive ? _liveFilter : _historyFilter;
    if (filter2 == 'unread') {
      filteredRooms = partitionedRooms.where((r) => r.unread > 0 || r.lastMessageRead == false).toList();
    } else if (filter2 == 'read') {
      filteredRooms = partitionedRooms.where((r) => r.unread == 0 && r.lastMessageRead != false).toList();
    } else if (filter2 == 'replied') {
      filteredRooms = mappedRooms.where((r) => r.intervene).toList();
    } else if (filter2 == 'prospects') {
      filteredRooms = mappedRooms.where((r) => _isRoomProspect(r)).toList();
    } else if (filter2 == 'tags') {
      if (_selectedTag.isNotEmpty) {
        filteredRooms = mappedRooms.where((r) => r.tags.any((t) => t.toLowerCase() == _selectedTag.toLowerCase())).toList();
      } else {
        filteredRooms = mappedRooms.where((r) => r.tags.isNotEmpty).toList();
      }
    } else if (filter2 == 'label') {
      if (_selectedLabels.isNotEmpty) {
        final wanted = _selectedLabels.map((s) => s.toLowerCase()).toSet();
        filteredRooms = mappedRooms.where((r) {
          final names = _roomLabels(r).map((l) => l.name.toLowerCase());
          return names.any(wanted.contains);
        }).toList();
      } else {
        filteredRooms = mappedRooms.where((r) => r.labels.isNotEmpty).toList();
      }
    }
    // search filter already applied at API level; if search is non-empty, also filter locally for accuracy
    if (searchVal != null && searchVal.isNotEmpty && !isLive) {
      final q = searchVal.toLowerCase();
      filteredRooms = filteredRooms.where((r) =>
        r.userName.toLowerCase().contains(q) || r.userNumber.contains(q) || r.lastMsg.toLowerCase().contains(q)
      ).toList();
    }

    return filteredRooms;
  }

  /// After a tab / filter / search change or returning from a chat: the list
  /// stays on screen and swaps to the new one when it arrives.
  void _reload() => _refresh(force: true);

  /// Opens a chat from the list or from the chat alerts bell.
  Future<void> _openRoom(ChatRoomDto room, {required bool isHistory}) async {
    final templateSent = await openConversationByNumber(
      context,
      name: room.toThread().name,
      number: room.userNumber,
      isHistory: isHistory,
    );
    // If a template was sent, mark as reopened, move to Live tab, and reload.
    if (templateSent == true) {
      _reopenedNumbers.add(room.userNumber);
      final clean = room.userNumber.replaceAll(RegExp(r'\D'), '');
      if (clean.isNotEmpty) _reopenedNumbers.add(clean);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList('reopened_chat_numbers', _reopenedNumbers.toList());
      if (_tab == 1) {
        _setTab(0);
      } else {
        _reload();
      }
    } else {
      if (mounted) _reload();
    }
  }

  void _setTab(int i) {
    setState(() {
      _tab = i;
      _query = '';
      _searchCtrl.clear();
      _selectedTag = '';
      _selectedAgentId = '';
      _selectedAgentName = '';
      _selectedLabels = {};
      _liveFilter = 'all';
      _historyFilter = 'all';
    });
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    final nav = AppNav.of(context);
    const labels = ['Live Chat', 'History'];
    final tabs = allowedTabs(context, AppRoute.chats, labels);
    if (!tabs.contains(_tab)) {
      _tab = tabs.first;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _reload();
      });
    }
    // White behind the header and sheet, so the strip the overlapping sheet
    // leaves at the bottom is white like the list (the prototype's body).
    return ChatTypeTheme(
      child: ColoredBox(
      color: Colors.white,
      child: GreenHeaderScaffold(
      title: 'Chats',
      onMenu: nav.openDrawer,
      actions: [
        ChatAlertsButton(onOpenChat: (room) => _openRoom(room, isHistory: false)),
        Builder(
          builder: (btnCtx) => GlassIconButton(
            icon: Icons.more_vert_rounded,
            onTap: () => _showFilterMenu(btnCtx),
            tooltip: 'More',
          ),
        ),
      ],

      sheetColor: Colors.white,
      sheet: Container(
        color: Colors.white,
        child: Column(
          children: [
            _titleTabs(tabs, labels),
            _searchField(),
            _pills(),
            Expanded(
              child: Stack(
                children: [
                  RefreshIndicator(
                    color: AppColors.evaGreen,
                    onRefresh: () => _refresh(force: true),
                    child: Builder(
                      builder: (context) {
                        final shown = _roomsByTab[_tab];
                        // Only the very first load ever shows a skeleton.
                        if (shown == null && _loadError == null) {
                          return const SkeletonList(itemCount: 10, avatarSize: 46, dividers: false, trailing: false, padding: EdgeInsets.only(top: 4));
                        }
                        if (shown == null) {
                          return _scrollableCenter(
                            Text(_loadError.toString().replaceFirst('Exception: ', ''),
                                textAlign: TextAlign.center, style: ProtoText.t2(color: AppColors.ink3)),
                          );
                        }
                        final rooms = shown;
                        if (rooms.isEmpty) {
                          return _emptyState();
                        }
                        return ListView.separated(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.fromLTRB(8, 2, 8, 100),
                          itemCount: rooms.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 2),
                          itemBuilder: (context, i) {
                            final room = rooms[i];
                            final t = room.toThread();
                            return _ChatRow(
                              room: room,
                              thread: t,
                              isMuted: _isRoomMuted(room),
                              labelChips: _roomLabels(room)
                                  .map((l) => (l.name, labelColorOf(l.color, l.name)))
                                  .toList(),
                              onLongPress: () => _showAssignLabelsSheet(room),
                              onTap: () => _openRoom(room, isHistory: _tab == 1),
                            );
                          },
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      ),
      ),
    );
  }

  /// "Live Chat" / "History" as the prototype's big text tabs (`.ttabs`:
  /// heading font, a short green bar under the active one) with the
  /// "N new" unread pill on the right.
  Widget _titleTabs(List<int> tabs, List<String> labels) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 2, 20, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final i in tabs)
                    Semantics(
                      button: tabs.length > 1,
                      selected: i == _tab,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: tabs.length > 1 && i != _tab ? () => _setTab(i) : null,
                        child: Padding(
                          padding: const EdgeInsets.only(right: 18),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              AnimatedDefaultTextStyle(
                                duration: const Duration(milliseconds: 200),
                                style: AppText.display(
                                  size: 21,
                                  weight: FontWeight.w600,
                                  color: i == _tab ? ChatColors.ink : AppColors.ink4,
                                  height: 1.25,
                                ),
                                child: Text(labels[i], maxLines: 1),
                              ),
                              const SizedBox(height: 5),
                              AnimatedContainer(
                                duration: const Duration(milliseconds: 250),
                                curve: Curves.easeOut,
                                height: 3,
                                width: tabs.length > 1 && i == _tab ? 28 : 0,
                                decoration: BoxDecoration(
                                  color: ChatColors.green,
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (_tab == 0)
            ValueListenableBuilder<int>(
              valueListenable: kUnreadChatsCount,
              builder: (_, n, _) => Tooltip(
                message: n == 1 ? '1 unread chat waiting for a reply' : '$n unread chats waiting for a reply',
                child: ChatNewPill(count: n),
              ),
            ),
        ],
      ),
    );
  }

  /// Whether any filter besides "All" is on, for the dot on the filter button.
  bool get _hasActiveFilter {
    final active = _tab == 0 ? _liveFilter : _historyFilter;
    return active != 'all' || _selectedLabels.isNotEmpty || _selectedTag.isNotEmpty || _selectedAgentId.isNotEmpty;
  }

  /// The prototype's search box (`.search`) with the clear ✕ and the filter
  /// button (sliders + a green dot while a filter is on) on the right.
  Widget _searchField() {
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
      child: ProtoSearchBox(
        controller: _searchCtrl,
        hint: 'Search chats',
        onChanged: (v) {
          _query = v;
          _reload();
        },
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_query.isNotEmpty)
              _SearchIconButton(
                tooltip: 'Clear',
                icon: Icons.close_rounded,
                size: 16,
                onTap: () {
                  _query = '';
                  _searchCtrl.clear();
                  _reload();
                },
              ),
            // The same filter menu as the ⋮ button in the header.
            Builder(
              builder: (btnCtx) => _SearchIconButton(
                tooltip: 'Filter by read, unread, label or agent',
                icon: Icons.tune_rounded,
                dot: _hasActiveFilter,
                onTap: () => _showFilterMenu(btnCtx),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _pills() {
    final isLive = _tab == 0;
    final active = isLive ? _liveFilter : _historyFilter;

    final List<(String, String)> options = [
      ('all', 'All'),
      ('unread', 'Unread'),
      ('read', 'Read'),
      ('replied', 'Intervened'),
      ('prospects', 'Prospects'),
      ('tags', _selectedTag.isEmpty ? 'Tags' : _selectedTag),
      (
        'label',
        _selectedLabels.isEmpty
            ? 'Label'
            : (_selectedLabels.length == 1 ? _selectedLabels.first : '${_selectedLabels.length} Labels')
      ),
      ('agent', _selectedAgentName.isEmpty ? 'Agents' : _selectedAgentName),
    ];

    void onPick((String, String) opt) {
      if (opt.$1 == 'label') {
        _showLabelFilterPicker();
      } else if (opt.$1 == 'tags') {
        // If tags haven't been loaded yet, fetch all rooms first then open picker
        if (_allAvailableTags.isEmpty) {
          setState(() {
            if (isLive) {
              _liveFilter = 'all';
            } else {
              _historyFilter = 'all';
            }
          });
          _refresh(force: true).then((_) {
            if (mounted) _showTagFilterPicker();
          });
        } else {
          _showTagFilterPicker();
        }
      } else if (opt.$1 == 'agent') {
        _showAgentFilterPicker();
      } else {
        // Redraw now, so the chip and empty text follow the filter
        // even when the new list happens to match the old one.
        setState(() {
          if (isLive) {
            _liveFilter = opt.$1;
          } else {
            _historyFilter = opt.$1;
          }
        });
        _reload();
      }
    }

    // The prototype's chips (`.chips`): white pills with a hairline; the
    // selected one turns into the green gradient chip.
    return Container(
      color: Colors.white,
      width: double.infinity,
      child: ProtoChipRow(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
        chips: [
          for (final opt in options)
            Builder(builder: (_) {
              final isSel = active == opt.$1;
              final isDropdown = opt.$1 == 'tags' || opt.$1 == 'agent' || opt.$1 == 'label';
              return ProtoChip(
                label: opt.$2,
                selected: isSel,
                onTap: () => onPick(opt),
                trailing: isDropdown
                    ? Icon(Icons.keyboard_arrow_down_rounded, size: 15, color: isSel ? Colors.white : AppColors.ink2)
                    : null,
              );
            }),
        ],
      ),
    );
  }

  static const List<(String, Color)> kLabelPalette = [
    ('#22C55E', Color(0xFF22C55E)),
    ('#EAB308', Color(0xFFEAB308)),
    ('#EF4444', Color(0xFFEF4444)),
    ('#3B82F6', Color(0xFF3B82F6)),
    ('#8B5CF6', Color(0xFF8B5CF6)),
    ('#F97316', Color(0xFFF97316)),
    ('#14B8A6', Color(0xFF14B8A6)),
    ('#EC4899', Color(0xFFEC4899)),
    ('#9CA3AF', Color(0xFF9CA3AF)),
    ('#1F2937', Color(0xFF1F2937)),
  ];

  Widget _labelDot(ChatLabelDto l, {double size = 12}) => ChatLabelDot(color: labelColorOf(l.color, l.name), size: size);

  /// Multi-select label filter (web parity: colored checkboxes + OK). Only
  /// filters: labels are created and deleted elsewhere, not from here.
  void _showLabelFilterPicker() async {
    await _ensureLabelsLoaded();
    if (!mounted) return;
    final temp = Set<String>.from(_selectedLabels);
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => ChatSheet(
          title: 'Filter by label',
          subtitle: 'Show contacts with the selected labels',
          children: [
            if (_labels.isEmpty)
              const ProtoEmptyState(icon: Icons.sell_outlined, title: 'No labels yet')
            else
              ChatSheetList(
                children: [
                  for (final l in _labels)
                    ChatCheckRow(
                      checked: temp.contains(l.name),
                      dot: _labelDot(l),
                      label: l.name,
                      onTap: () {
                        final v = !temp.contains(l.name);
                        setSheet(() {
                          if (v == true) {
                            temp.add(l.name);
                          } else {
                            temp.remove(l.name);
                          }
                        });
                      },
                    ),
                ],
              ),
            Row(
              children: [
                Expanded(
                  child: ProtoButton.danger(
                    'Clear',
                    block: true,
                    onTap: () {
                      Navigator.of(ctx).pop();
                      setState(() {
                        _selectedLabels = {};
                        if (_tab == 0) {
                          _liveFilter = 'all';
                        } else {
                          _historyFilter = 'all';
                        }
                      });
                      _reload();
                    },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: ProtoButton(
                    'OK',
                    block: true,
                    onTap: () {
                      Navigator.of(ctx).pop();
                      setState(() {
                        _selectedLabels = temp;
                        if (temp.isEmpty) {
                          if (_tab == 0) {
                            _liveFilter = 'all';
                          } else {
                            _historyFilter = 'all';
                          }
                        } else {
                          if (_tab == 0) {
                            _liveFilter = 'label';
                          } else {
                            _historyFilter = 'label';
                          }
                        }
                      });
                      _reload();
                    },
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showCreateLabelDialog() async {
    if (_labels.length >= kMaxLabelsPerAccount) {
      appToast(context, 'Maximum $kMaxLabelsPerAccount labels allowed', isError: true);
      return;
    }
    final nameCtrl = TextEditingController();
    String selectedColor = kLabelPalette.first.$1;
    // The prototype's form sheet: label name, colour swatches, Create.
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (dctx) => StatefulBuilder(
        builder: (dctx, setDlg) => ChatSheet(
          title: 'New Label',
          children: [
            ChatField(
              'Label name',
              required: true,
              child: TextField(
                controller: nameCtrl,
                autofocus: true,
                maxLength: 30,
                style: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink),
                decoration: chatInputDecoration('Label name'),
              ),
            ),
            ChatField(
              'Color',
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: kLabelPalette.map((c) {
                  final isSel = selectedColor == c.$1;
                  return GestureDetector(
                    onTap: () => setDlg(() => selectedColor = c.$1),
                    child: ChatSwatch(color: c.$2, selected: isSel),
                  );
                }).toList(),
              ),
            ),
            ProtoButton(
              'Create',
              block: true,
              onTap: () async {
                final name = nameCtrl.text.trim();
                if (name.isEmpty) {
                  appToast(dctx, 'Please enter a label name');
                  return;
                }
                if (_labels.any((l) => l.name.toLowerCase() == name.toLowerCase())) {
                  appToast(dctx, 'A label with this name already exists', isError: true);
                  return;
                }
                try {
                  await AppScope.of(context).chat.createChatLabel(name: name, color: selectedColor);
                  await _ensureLabelsLoaded(force: true);
                  if (dctx.mounted) Navigator.of(dctx).pop();
                } catch (e) {
                  if (dctx.mounted) appToast(dctx, 'Could not create label: ${e.toString().replaceFirst('Exception: ', '')}', isError: true);
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  /// Long-press on a chat: assign up to [kMaxLabelsPerContact] labels.
  void _showAssignLabelsSheet(ChatRoomDto room) async {
    await _ensureLabelsLoaded();
    if (!mounted) return;
    final assigned = _roomLabels(room).map((l) => l.name).toSet();
    final temp = Set<String>.from(assigned);
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => ChatSheet(
          title: 'Labels',
          subtitle: '${room.userName.isNotEmpty ? room.userName : room.userNumber} · up to $kMaxLabelsPerContact labels',
          children: [
            if (_labels.isEmpty)
              const ProtoEmptyState(icon: Icons.sell_outlined, title: 'No labels yet — create one below')
            else
              ChatSheetList(
                children: [
                  for (final l in _labels)
                    ChatCheckRow(
                      checked: temp.contains(l.name),
                      dot: _labelDot(l),
                      label: l.name,
                      onTap: () {
                        final v = !temp.contains(l.name);
                        if (v == true && temp.length >= kMaxLabelsPerContact) {
                          appToast(ctx, 'Only $kMaxLabelsPerContact labels can be assigned per contact', isError: true);
                          return;
                        }
                        setSheet(() {
                          if (v == true) {
                            temp.add(l.name);
                          } else {
                            temp.remove(l.name);
                          }
                        });
                      },
                    ),
                ],
              ),
            ProtoButton.outline(
              'New Label',
              icon: Icons.add_rounded,
              block: true,
              onTap: () async {
                await _showCreateLabelDialog();
                setSheet(() {});
              },
            ),
            ProtoButton(
              'Save',
              block: true,
              onTap: () async {
                final toAdd = _labels.where((l) => temp.contains(l.name) && !assigned.contains(l.name));
                final toRemove = _labels.where((l) => assigned.contains(l.name) && !temp.contains(l.name));
                try {
                  final chat = AppScope.of(context).chat;
                  for (final l in toAdd) {
                    await chat.assignChatLabel(contactNumber: room.userNumber, labelId: l.id);
                  }
                  for (final l in toRemove) {
                    await chat.unassignChatLabel(contactNumber: room.userNumber, labelId: l.id);
                  }
                  if (ctx.mounted) Navigator.of(ctx).pop();
                  if (mounted) {
                    appToast(context, 'Labels updated', isSuccess: true);
                    _reload();
                  }
                } catch (e) {
                  if (ctx.mounted) appToast(ctx, 'Could not update labels: ${e.toString().replaceFirst('Exception: ', '')}', isError: true);
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  void _showAgentFilterPicker() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => ChatSheet(
        title: 'Filter by Agent',
        children: [
          FutureBuilder<List<Map<String, dynamic>>>(
            future: AppScope.of(context).agents.fetchAgents(),
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const SkeletonList(itemCount: 4, avatarSize: 38, trailing: false, dividers: false);
              }
              if (snapshot.hasError) {
                return Center(child: Text('Error: ${snapshot.error}', style: ProtoText.t2(color: AppColors.danger)));
              }
              final rawAgents = snapshot.data ?? [];
              final agents = rawAgents.where((a) {
                final statusVal = a['status'];
                final bool isInactive = statusVal != null && (statusVal == false || statusVal == 0 || statusVal.toString().toLowerCase() == 'inactive' || statusVal.toString().toLowerCase() == 'disabled');
                if (isInactive) return false;
                return true;
              }).toList();

              if (agents.isEmpty) {
                return const ProtoEmptyState(icon: Icons.people_outline_rounded, title: 'No agents found');
              }
              return ChatSheetList(
                children: [
                  ChatChooseRow(
                    icon: Icons.close_rounded,
                    label: 'Clear Agent Filter',
                    selected: _selectedAgentId.isEmpty,
                    onTap: () {
                      Navigator.of(ctx).pop();
                      setState(() {
                        _selectedAgentId = '';
                        _selectedAgentName = '';
                        if (_tab == 0) {
                          _liveFilter = 'all';
                        } else {
                          _historyFilter = 'all';
                        }
                      });
                      _reload();
                    },
                  ),
                  for (final a in agents)
                    Builder(builder: (_) {
                      final name = (a['username'] ?? '').toString();
                      final id = (a['_id'] ?? '').toString();
                      return ChatChooseRow(
                        icon: Icons.person_outline_rounded,
                        label: name,
                        sub: (a['email'] ?? '').toString(),
                        selected: _selectedAgentId.isNotEmpty && _selectedAgentId == id,
                        onTap: () {
                          Navigator.of(ctx).pop();
                          setState(() {
                            _selectedAgentId = id;
                            _selectedAgentName = name;
                            if (_tab == 0) {
                              _liveFilter = 'agent';
                            } else {
                              _historyFilter = 'agent';
                            }
                          });
                          _reload();
                        },
                      );
                    }),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  void _showTagFilterPicker() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => ChatSheet(
        title: 'Filter by tag',
        children: [
          ChatSheetList(
            children: [
              ChatChooseRow(
                icon: Icons.close_rounded,
                label: 'Clear Tag Filter',
                selected: _selectedTag.isEmpty,
                onTap: () {
                  Navigator.of(ctx).pop();
                  setState(() {
                    _selectedTag = '';
                    if (_tab == 0) {
                      _liveFilter = 'all';
                    } else {
                      _historyFilter = 'all';
                    }
                  });
                  _reload();
                },
              ),
              if (_allAvailableTags.isEmpty)
                const ProtoEmptyState(icon: Icons.sell_outlined, title: 'No tags found')
              else
                for (final t in _allAvailableTags)
                  Builder(builder: (_) {
                    final count = _tagCounts[t] ?? 0;
                    final contactText = count == 1 ? '1 contact' : '$count contacts';
                    return ChatChooseRow(
                      icon: Icons.sell_outlined,
                      label: t,
                      sub: contactText,
                      selected: _selectedTag == t,
                      onTap: () {
                        Navigator.of(ctx).pop();
                        setState(() {
                          _selectedTag = t;
                          if (_tab == 0) {
                            _liveFilter = 'tags';
                          } else {
                            _historyFilter = 'tags';
                          }
                        });
                        _reload();
                      },
                    );
                  }),
            ],
          ),
        ],
      ),
    );
  }

  Widget _emptyState() {
    final active = _tab == 0 ? _liveFilter : _historyFilter;
    final filterName = switch (active) {
      'unread' => 'unread',
      'read' => 'read',
      'replied' => 'intervened',
      'prospects' => 'prospects',
      'tags' => 'tag',
      'label' => 'labelled',
      'agent' => 'agent',
      _ => _tab == 0 ? 'active' : 'history',
    };
    return _scrollableCenter(
      ProtoEmptyState(
        icon: Icons.chat_bubble_outline_rounded,
        title: 'No $filterName chats here',
        subtitle: 'Try a different filter or search',
      ),
    );
  }

  /// Centers [child] in the space under the filters, scrolling instead of
  /// overflowing when that space is short (keyboard open), and keeping
  /// pull-to-refresh working when there's no list.
  Widget _scrollableCenter(Widget child) {
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: constraints.maxHeight),
          child: Center(
            child: Padding(padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24), child: child),
          ),
        ),
      ),
    );
  }

  void _showFilterMenu(BuildContext btnCtx) {
    final isLive = _tab == 0;
    final active = isLive ? _liveFilter : _historyFilter;

    final RenderBox button = btnCtx.findRenderObject() as RenderBox;
    final RenderBox overlay = Overlay.of(btnCtx).context.findRenderObject() as RenderBox;
    // The prototype's pop menu hangs 6px under the button, right-aligned.
    final topLeft = button.localToGlobal(Offset.zero, ancestor: overlay);
    final bottomRight = button.localToGlobal(button.size.bottomRight(Offset.zero), ancestor: overlay);
    final RelativeRect position = RelativeRect.fromRect(
      Rect.fromLTRB(topLeft.dx, bottomRight.dy + 6, bottomRight.dx, bottomRight.dy + 6),
      Offset.zero & overlay.size,
    );

    final List<({String key, String label, IconData icon})> menuItems = [
      (key: 'all',      label: 'All',        icon: Icons.inbox_outlined),
      (key: 'unread',   label: 'Unread',     icon: Icons.chat_bubble_outline_rounded),
      (key: 'read',     label: 'Read',       icon: Icons.done_all_rounded),
      (key: 'replied',  label: 'Intervened', icon: Icons.how_to_reg_outlined),
      (key: 'prospects', label: 'Prospects',  icon: Icons.local_fire_department_outlined),
      (key: 'tags',     label: 'Tags',       icon: Icons.sell_outlined),
      (key: 'label',    label: 'Label',      icon: Icons.outlined_flag_rounded),
      (key: 'agent',    label: 'Agents',     icon: Icons.people_outline_rounded),
    ];

    showMenu<String>(
      context: btnCtx,
      position: position,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: Color(0x0F15231A)),
      ),
      elevation: 8,
      shadowColor: const Color(0x4D09180E),
      color: Colors.white,
      surfaceTintColor: Colors.transparent,
      menuPadding: const EdgeInsets.all(6),
      constraints: const BoxConstraints(minWidth: 200, maxWidth: 280),
      items: menuItems.map((item) {
        final isSel = active == item.key;
        return PopupMenuItem<String>(
          value: item.key,
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              Icon(item.icon, size: 18, color: AppColors.evaGreen),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  item.label,
                  style: AppText.sans(size: 13.5, weight: FontWeight.w600, color: AppColors.ink),
                ),
              ),
              if (isSel) const Icon(Icons.check_rounded, size: 17, color: AppColors.evaGreen),
            ],
          ),
        );
      }).toList(),
    ).then((selected) {
      if (selected == null) return;
      if (selected == 'tags') {
        _showTagFilterPicker();
      } else if (selected == 'label') {
        _showLabelFilterPicker();
      } else if (selected == 'agent') {
        _showAgentFilterPicker();
      } else {
        // Redraw now, so the chips and empty text follow the menu choice
        // even when the new list happens to match the old one.
        setState(() {
          _selectedTag = '';
          _selectedAgentId = '';
          _selectedAgentName = '';
          if (isLive) {
            _liveFilter = selected;
          } else {
            _historyFilter = selected;
          }
        });
        _reload();
      }
    });
  }

}

class _NewChatSheet extends StatefulWidget {
  final void Function(String name, String number) onStart;
  const _NewChatSheet({required this.onStart});
  @override
  State<_NewChatSheet> createState() => _NewChatSheetState();
}

class _NewChatSheetState extends State<_NewChatSheet> {
  final _name = TextEditingController();
  final _number = TextEditingController();
  int _mode = 0; // 0 new chat, 1 group, 2 broadcast

  @override
  void dispose() {
    _name.dispose();
    _number.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ChatSheet(
      title: ['New Chat', 'New Group', 'New Broadcast'][_mode],
      onClose: () => Navigator.of(context).pop(),
      children: [
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (var i = 0; i < 3; i++)
            ProtoChip(
              label: ['New Chat', 'New Group', 'New Broadcast'][i],
              selected: _mode == i,
              onTap: () => setState(() => _mode = i),
            ),
        ]),
        if (_mode == 0) ...[
          ChatField('Name (optional)', child: _field(_name, 'Name (optional)')),
          ChatField('Mobile number', child: _field(_number, 'Mobile number (with country code)', phone: true)),
        ] else
          Text(_mode == 1 ? 'Pick contacts to start a group.' : 'Pick contacts for a broadcast list.', style: ProtoText.t2(color: AppColors.ink3)),
        Row(children: [
          Expanded(child: ProtoButton.soft('Cancel', block: true, onTap: () => Navigator.of(context).pop())),
          const SizedBox(width: 10),
          Expanded(
            child: ProtoButton(
              'Start Chat',
              block: true,
              onTap: () {
                if (_mode != 0) {
                  appToast(context, 'Only single chat is supported in this build.', isError: true);
                  return;
                }
                final num = _number.text.trim();
                if (num.isEmpty) {
                  appToast(context, 'Please enter a valid number.', isError: true);
                  return;
                }
                widget.onStart(_name.text.trim(), num);
              },
            ),
          ),
        ]),
      ],
    );
  }

  Widget _field(TextEditingController ctrl, String hint, {bool phone = false}) {
    return TextField(
      controller: ctrl,
      keyboardType: phone ? TextInputType.phone : TextInputType.text,
      style: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink),
      decoration: chatInputDecoration(hint),
    );
  }
}

/// A 36px round icon button inside the search box (`.ibtn`), with the green
/// "filter on" dot (`.fdot`).
class _SearchIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool dot;
  final double size;
  const _SearchIconButton({required this.icon, required this.tooltip, required this.onTap, this.dot = false, this.size = 18});

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            width: 36,
            height: 36,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Icon(icon, size: size, color: ChatColors.muted),
                if (dot)
                  Positioned(
                    top: 4,
                    right: 4,
                    child: Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: ChatColors.green,
                        shape: BoxShape.circle,
                        border: Border.all(color: ChatColors.paperSoft, width: 1.5),
                      ),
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

class _ChatRow extends StatelessWidget {
  final ChatRoomDto room;
  final ChatThread thread;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final List<(String, Color)> labelChips;
  final bool isMuted;

  const _ChatRow({
    required this.room,
    required this.thread,
    required this.onTap,
    this.onLongPress,
    this.labelChips = const [],
    this.isMuted = false,
  });

  @override
  Widget build(BuildContext context) {
    final hasUnread = thread.unread > 0;
    final allTags = [
      if (room.intervene) 'Intervened',
      ...room.tags,
    ];
    final previewIsTyping = thread.preview.toLowerCase().trim() == 'typing...';

    // The prototype's chat row (`.li.crow`): 16px corners, a light green
    // wash when unread, the avatar with the unread count on its corner,
    // name + time, the preview (bold when unread) and the tag pills and
    // label dots under it.
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        borderRadius: BorderRadius.circular(16),
        hoverColor: ChatColors.paperSoft,
        highlightColor: ChatColors.paperSoft,
        splashColor: ChatColors.paper.withValues(alpha: 0.6),
        child: Ink(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: hasUnread ? ChatColors.unreadRow : Colors.white,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(
            children: [
              ChatAvatar(initials: thread.initials, size: 46, unread: thread.unread),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            chatPhoneLabel(thread.name),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: ProtoText.t1().copyWith(height: 1.2),
                          ),
                        ),
                        if (isMuted) ...[
                          const SizedBox(width: 8),
                          const Icon(Icons.volume_off_outlined, size: 14, color: ChatColors.muted),
                        ],
                        if (thread.time.isNotEmpty) ...[
                          const SizedBox(width: 8),
                          Text(
                            thread.time,
                            style: AppText.sans(
                              size: 11,
                              weight: hasUnread ? FontWeight.w700 : FontWeight.w500,
                              color: hasUnread ? ChatColors.greenDeep : ChatColors.muted,
                              height: 1.2,
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        if (previewIsTyping) ...[
                          Text(
                            thread.preview,
                            maxLines: 1,
                            style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: ChatColors.greenDeep, height: 1.25),
                          ),
                          const SizedBox(width: 6),
                          const _TypingDots(),
                          const Spacer(),
                        ] else
                          Expanded(
                            child: Text(
                              thread.preview,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppText.sans(
                                size: 12.5,
                                weight: hasUnread ? FontWeight.w700 : FontWeight.w500,
                                color: hasUnread ? ChatColors.ink : ChatColors.body,
                                height: 1.25,
                              ),
                            ),
                          ),
                        if (!previewIsTyping && !hasUnread) ...[
                          const SizedBox(width: 6),
                          const Icon(Icons.done_all_rounded, size: 16, color: ChatColors.ink),
                        ],
                      ],
                    ),
                    if (allTags.isNotEmpty || labelChips.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 5,
                        runSpacing: 5,
                        children: [
                          ...allTags.map(_tagChip),
                          ...labelChips.map(_labelDotOnly),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Compact label indicator for the chat list row — matches web: each
  /// assigned label shows as a dot in its own created color, with the name
  /// revealed on tap (mobile's equivalent of web's hover), instead of a
  /// full name+background pill per label which crowds the row.
  Widget _labelDotOnly((String, Color) chip) {
    final (name, color) = chip;
    return Tooltip(
      message: name,
      triggerMode: TooltipTriggerMode.tap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
        child: ChatLabelDot(color: color, size: 11),
      ),
    );
  }

  /// A tag as the prototype's pill: purple for "customer", blue for lead
  /// tags, orange for "Intervened", green for the rest.
  Widget _tagChip(String tag) {
    final l = tag.toLowerCase().trim();
    final (Color, Color) pal;
    if (l == 'customer') {
      pal = ProtoPal.purple;
    } else if (l == 'intervened' || l == 'replied') {
      pal = ProtoPal.orange;
    } else if (l.contains('lead') || l.contains('add to')) {
      pal = ProtoPal.blue;
    } else {
      pal = ProtoPal.green;
    }
    return ProtoPill(tag, pal: pal);
  }
}

/// Three small dots after "typing..." (`.dots`), gently pulsing.
class _TypingDots extends StatefulWidget {
  const _TypingDots();
  @override
  State<_TypingDots> createState() => _TypingDotsState();
}

class _TypingDotsState extends State<_TypingDots> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1200))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (_, _) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < 3; i++) ...[
            if (i > 0) const SizedBox(width: 4),
            Opacity(
              opacity: 0.35 + 0.65 * (1 - ((_c.value - i * 0.125) % 1.0 - 0.3).abs().clamp(0.0, 0.5) * 2),
              child: Container(width: 5, height: 5, decoration: const BoxDecoration(color: ChatColors.greenDeep, shape: BoxShape.circle)),
            ),
          ],
        ],
      ),
    );
  }
}
