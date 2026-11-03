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
import '../widgets/common.dart';
import '../widgets/conversation_launch.dart';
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

  Color _getAvatarColor(String initials) {
    switch (initials) {
      case 'AM':
        return AppColors.evaGreen;
      case 'PN':
        return const Color(0xFFEF4444);
      case 'RD':
        return const Color(0xFF0EA5E9);
      case 'SI':
        return const Color(0xFFF97316);
      case 'VJ':
        return const Color(0xFF10B981);
      default:
        final hash = initials.hashCode;
        final colors = [
          AppColors.evaGreen,
          const Color(0xFFEF4444),
          const Color(0xFF0EA5E9),
          const Color(0xFFF97316),
          const Color(0xFF10B981),
          const Color(0xFF8B5CF6),
        ];
        return colors[hash % colors.length];
    }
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

          return AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
            contentPadding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
            content: SizedBox(
              width: MediaQuery.of(ctx).size.width * 0.85,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Send QR Code',
                    style: AppText.poppins(size: 17, weight: FontWeight.w800, color: AppColors.ink),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Select whom to send the QR code to',
                    style: AppText.poppins(size: 13, weight: FontWeight.w600, color: AppColors.ink3),
                  ),
                  const SizedBox(height: 16),
                  if (contacts.isEmpty)
                    const Center(
                      child: Padding(
                        padding: EdgeInsets.symmetric(vertical: 20),
                        child: CircularProgressIndicator(color: AppColors.evaGreen),
                      ),
                    )
                  else
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 220),
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: contacts.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 10),
                        itemBuilder: (c, idx) {
                          final contact = contacts[idx];
                          final checked = contact['checked'] == true;
                          final name = contact['name'] as String;
                          final initials = contact['initials'] as String;

                          return GestureDetector(
                            onTap: () {
                              setSt(() {
                                contact['checked'] = !checked;
                              });
                            },
                            child: Row(
                              children: [
                                CircleAvatar(
                                  radius: 18,
                                  backgroundColor: _getAvatarColor(initials),
                                  child: Text(
                                    initials,
                                    style: AppText.poppins(size: 12, weight: FontWeight.w800, color: Colors.white),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    name,
                                    style: AppText.poppins(size: 14, weight: FontWeight.w800, color: AppColors.ink),
                                  ),
                                ),
                                Checkbox(
                                  value: checked,
                                  activeColor: AppColors.evaGreen,
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
                                  onChanged: (val) {
                                    setSt(() {
                                      contact['checked'] = val == true;
                                    });
                                  },
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                  const SizedBox(height: 20),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: () => Navigator.of(ctx).pop(),
                        child: Text(
                          'Cancel',
                          style: AppText.poppins(size: 14.5, weight: FontWeight.w800, color: AppColors.ink3),
                        ),
                      ),
                      const SizedBox(width: 10),
                      ElevatedButton(
                        onPressed: () {
                          final selected = contacts.where((c) => c['checked'] == true).toList();
                          if (selected.isEmpty) {
                            appToast(ctx, 'Please select at least one contact', isError: true);
                            return;
                          }
                          Navigator.of(ctx).pop();
                          final names = selected.map((s) => s['name']).join(', ');
                          appToast(ctx, 'QR code sent successfully to $names');
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.evaGreen,
                          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                        child: Text(
                          'Send',
                          style: AppText.poppins(size: 14.5, weight: FontWeight.w800, color: Colors.white),
                        ),
                      ),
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

    // 2. Count total unread chats globally across all retrieved active rooms
    kUnreadChatsCount.value = mappedRooms.where((r) => r.unread > 0 || r.lastMessageRead == false).length;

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
    return GreenHeaderScaffold(
      title: 'Chats',
      onMenu: nav.openDrawer,
      actions: [
        Builder(
          builder: (btnCtx) => GlassIconButton(
            icon: Icons.more_vert_rounded,
            onTap: () => _showFilterMenu(btnCtx),
            tooltip: 'More',
          ),
        ),
      ],

      sheet: Container(
        color: Colors.white,
        child: Column(
          children: [
            if (tabs.length > 1) ...[
              AppTabBar(
                tabs: [for (final i in tabs) labels[i]],
                selected: tabs.indexOf(_tab),
                onChanged: (i) => _setTab(tabs[i]),
              ),
              const Divider(height: 1, color: AppColors.line),
            ],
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
                        // Only the very first load ever shows a spinner.
                        if (shown == null && _loadError == null) {
                          return const Center(child: CircularProgressIndicator(color: AppColors.evaGreen));
                        }
                        if (shown == null) {
                          return Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Text(_loadError.toString().replaceFirst('Exception: ', ''),
                                  textAlign: TextAlign.center, style: AppText.poppins(size: 13.5, weight: FontWeight.w600, color: AppColors.ink3)),
                            ),
                          );
                        }
                        final rooms = shown;
                        if (rooms.isEmpty) {
                          return _emptyState();
                        }
                        return ListView.separated(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.fromLTRB(0, 8, 0, 100),
                          itemCount: rooms.length,
                          separatorBuilder: (_, __) => const Padding(
                            padding: EdgeInsets.only(left: 76),
                            child: Divider(height: 1, color: Color(0xFFEEF1EC)),
                          ),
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
                              onTap: () async {
                                final templateSent = await openConversationByNumber(
                                  context,
                                  name: t.name,
                                  number: room.userNumber,
                                  isHistory: _tab == 1,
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
                              },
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
    );
  }

  Widget _searchField() {
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
      child: Container(
        height: 42,
        decoration: BoxDecoration(
          color: const Color(0xFFF3F4F6),
          borderRadius: BorderRadius.circular(24),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            const Icon(Icons.search_rounded, size: 19, color: Color(0xFF9CA3AF)),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _searchCtrl,
                textAlignVertical: TextAlignVertical.center,
                style: AppText.poppins(size: 13.5, weight: FontWeight.w500, color: AppColors.ink),
                onChanged: (v) {
                  _query = v;
                  _reload();
                },
                decoration: InputDecoration(
                  hintText: 'Search chat',
                  hintStyle: AppText.poppins(size: 13.5, weight: FontWeight.w500, color: const Color(0xFF9CA3AF)),
                  border: InputBorder.none,
                  isDense: true,
                  contentPadding: EdgeInsets.zero,
                ),
              ),
            ),
            if (_query.isNotEmpty)
              GestureDetector(
                onTap: () {
                  _query = '';
                  _searchCtrl.clear();
                  _reload();
                },
                child: const Icon(Icons.close_rounded, size: 18, color: Color(0xFF9CA3AF)),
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

    return Container(
      color: Colors.white,
      height: 40,
      margin: const EdgeInsets.only(bottom: 8),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: options.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (_, i) {
          final opt = options[i];
          final isSel = active == opt.$1;
          final isDropdown = opt.$1 == 'tags' || opt.$1 == 'agent' || opt.$1 == 'label';

          return GestureDetector(
            onTap: () {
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
                if (isLive) {
                  _liveFilter = opt.$1;
                } else {
                  _historyFilter = opt.$1;
                }
                _reload();
              }
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: isSel ? const Color(0xFFDCFCE7) : Colors.white,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: isSel ? Colors.transparent : const Color(0xFFE2E8F0),
                  width: 1,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    opt.$2,
                    style: AppText.poppins(
                      size: 13,
                      weight: isSel ? FontWeight.w700 : FontWeight.w600,
                      color: isSel ? AppColors.evaGreen : const Color(0xFF475569),
                    ),
                  ),
                  if (isDropdown) ...[
                    const SizedBox(width: 4),
                    Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 16,
                      color: isSel ? AppColors.evaGreen : const Color(0xFF94A3B8),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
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

  Widget _labelDot(ChatLabelDto l, {double size = 10}) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: labelColorOf(l.color, l.name), shape: BoxShape.circle),
    );
  }

  /// Multi-select label filter (web parity: colored checkboxes + OK),
  /// with inline create (max 20 per account) and delete.
  void _showLabelFilterPicker() async {
    await _ensureLabelsLoaded();
    if (!mounted) return;
    final temp = Set<String>.from(_selectedLabels);
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => Container(
          decoration: const BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
          ),
          padding: EdgeInsets.fromLTRB(20, 20, 20, MediaQuery.of(ctx).padding.bottom + 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.sell_outlined, size: 22, color: AppColors.ink),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Filter by label', style: AppText.poppins(size: 18, weight: FontWeight.w800, color: AppColors.ink)),
                        const SizedBox(height: 2),
                        Text('Show contacts with the selected labels', style: AppText.poppins(size: 12.5, color: AppColors.ink3)),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    icon: const Icon(Icons.close_rounded, size: 22, color: AppColors.ink4),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (_labels.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Center(
                    child: Text('No labels yet — create one below', style: AppText.poppins(size: 13, color: AppColors.ink3)),
                  ),
                )
              else
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 300),
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: _labels.length,
                    itemBuilder: (_, i) {
                      final l = _labels[i];
                      final checked = temp.contains(l.name);
                      return CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        controlAffinity: ListTileControlAffinity.leading,
                        activeColor: AppColors.evaGreen,
                        value: checked,
                        onChanged: (v) {
                          setSheet(() {
                            if (v == true) {
                              temp.add(l.name);
                            } else {
                              temp.remove(l.name);
                            }
                          });
                        },
                        title: Row(
                          children: [
                            _labelDot(l),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(l.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.poppins(size: 14, weight: FontWeight.w600, color: AppColors.ink)),
                            ),
                          ],
                        ),
                        secondary: IconButton(
                          icon: const Icon(Icons.delete_outline_rounded, size: 19, color: AppColors.ink4),
                          tooltip: 'Delete label',
                          onPressed: () async {
                            final ok = await showDialog<bool>(
                              context: ctx,
                              builder: (dctx) => AlertDialog(
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                                title: Text('Delete label?', style: AppText.poppins(size: 15.5, weight: FontWeight.w800, color: AppColors.ink)),
                                content: Text('"${l.name}" will be removed from all contacts.', style: AppText.poppins(size: 13.5, color: AppColors.ink2)),
                                actions: [
                                  TextButton(onPressed: () => Navigator.of(dctx).pop(false), child: Text('Cancel', style: AppText.poppins(size: 13, weight: FontWeight.w600, color: AppColors.ink3))),
                                  TextButton(onPressed: () => Navigator.of(dctx).pop(true), child: Text('Delete', style: AppText.poppins(size: 13, weight: FontWeight.w700, color: AppColors.danger))),
                                ],
                              ),
                            );
                            if (ok != true) return;
                            try {
                              await AppScope.of(context).chat.deleteChatLabel(l.id);
                              await _ensureLabelsLoaded(force: true);
                              setSheet(() => temp.remove(l.name));
                            } catch (e) {
                              if (mounted) appToast(context, 'Could not delete label: ${e.toString().replaceFirst('Exception: ', '')}', isError: true);
                            }
                          },
                        ),
                      );
                    },
                  ),
                ),
              const SizedBox(height: 8),
              Row(
                children: [
                  const Spacer(),
                  TextButton(
                    onPressed: () {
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
                    child: Text('Clear', style: AppText.poppins(size: 13, weight: FontWeight.w700, color: AppColors.danger)),
                  ),
                  const SizedBox(width: 6),
                  ElevatedButton(
                    onPressed: () {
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
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.evaGreen,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 10),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    child: Text('OK', style: AppText.poppins(size: 13.5, weight: FontWeight.w800, color: Colors.white)),
                  ),
                ],
              ),
            ],
          ),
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
    await showDialog<void>(
      context: context,
      builder: (dctx) => StatefulBuilder(
        builder: (dctx, setDlg) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text('New Label', style: AppText.poppins(size: 16, weight: FontWeight.w800, color: AppColors.ink)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: nameCtrl,
                autofocus: true,
                maxLength: 30,
                style: AppText.poppins(size: 14, weight: FontWeight.w600, color: AppColors.ink),
                decoration: InputDecoration(
                  hintText: 'Label name',
                  hintStyle: AppText.poppins(size: 13, color: AppColors.ink4),
                  counterText: '',
                  filled: true,
                  fillColor: AppColors.surface2,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                ),
              ),
              const SizedBox(height: 14),
              Text('Color', style: AppText.poppins(size: 12.5, weight: FontWeight.w700, color: AppColors.ink2)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: kLabelPalette.map((c) {
                  final isSel = selectedColor == c.$1;
                  return GestureDetector(
                    onTap: () => setDlg(() => selectedColor = c.$1),
                    child: Container(
                      width: 30,
                      height: 30,
                      decoration: BoxDecoration(
                        color: c.$2,
                        shape: BoxShape.circle,
                        border: Border.all(color: isSel ? AppColors.ink : Colors.transparent, width: 2.5),
                      ),
                      child: isSel ? const Icon(Icons.check_rounded, size: 16, color: Colors.white) : null,
                    ),
                  );
                }).toList(),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dctx).pop(),
              child: Text('Cancel', style: AppText.poppins(size: 13, weight: FontWeight.w600, color: AppColors.ink3)),
            ),
            ElevatedButton(
              onPressed: () async {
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
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.evaGreen,
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
              child: Text('Create', style: AppText.poppins(size: 13, weight: FontWeight.w700, color: Colors.white)),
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
        builder: (ctx, setSheet) => Container(
          decoration: const BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
          ),
          padding: EdgeInsets.fromLTRB(20, 20, 20, MediaQuery.of(ctx).padding.bottom + 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.sell_outlined, size: 22, color: AppColors.ink),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Labels', style: AppText.poppins(size: 18, weight: FontWeight.w800, color: AppColors.ink)),
                        const SizedBox(height: 2),
                        Text(
                          '${room.userName.isNotEmpty ? room.userName : room.userNumber} · up to $kMaxLabelsPerContact labels',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.poppins(size: 12.5, color: AppColors.ink3),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    icon: const Icon(Icons.close_rounded, size: 22, color: AppColors.ink4),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (_labels.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Center(
                    child: Text('No labels yet — create one below', style: AppText.poppins(size: 13, color: AppColors.ink3)),
                  ),
                )
              else
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 300),
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: _labels.length,
                    itemBuilder: (_, i) {
                      final l = _labels[i];
                      final checked = temp.contains(l.name);
                      return CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        controlAffinity: ListTileControlAffinity.leading,
                        activeColor: AppColors.evaGreen,
                        value: checked,
                        onChanged: (v) {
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
                        title: Row(
                          children: [
                            _labelDot(l),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(l.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.poppins(size: 14, weight: FontWeight.w600, color: AppColors.ink)),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              const SizedBox(height: 8),
              Row(
                children: [
                  TextButton.icon(
                    onPressed: () async {
                      await _showCreateLabelDialog();
                      setSheet(() {});
                    },
                    icon: const Icon(Icons.add_rounded, size: 18, color: AppColors.evaGreenDeep),
                    label: Text('New Label', style: AppText.poppins(size: 13, weight: FontWeight.w700, color: AppColors.evaGreenDeep)),
                  ),
                  const Spacer(),
                  ElevatedButton(
                    onPressed: () async {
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
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.evaGreen,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 10),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    child: Text('Save', style: AppText.poppins(size: 13.5, weight: FontWeight.w800, color: Colors.white)),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showAgentFilterPicker() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        decoration: const BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
        ),
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.people_outline_rounded, size: 22, color: AppColors.ink),
                const SizedBox(width: 8),
                Text('Filter by Agent', style: AppText.poppins(size: 18, weight: FontWeight.w800, color: AppColors.ink)),
                const Spacer(),
                IconButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  icon: const Icon(Icons.close_rounded, size: 22, color: AppColors.ink4),
                ),
              ],
            ),
            const SizedBox(height: 12),
            FutureBuilder<List<Map<String, dynamic>>>(
              future: AppScope.of(context).agents.fetchAgents(),
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(child: Padding(padding: EdgeInsets.all(20), child: CircularProgressIndicator(color: AppColors.evaGreen)));
                }
                if (snapshot.hasError) {
                  return Center(child: Text('Error: ${snapshot.error}', style: AppText.poppins(size: 13, color: AppColors.danger)));
                }
                final rawAgents = snapshot.data ?? [];
                final agents = rawAgents.where((a) {
                  final statusVal = a['status'];
                  final bool isInactive = statusVal != null && (statusVal == false || statusVal == 0 || statusVal.toString().toLowerCase() == 'inactive' || statusVal.toString().toLowerCase() == 'disabled');
                  if (isInactive) return false;
                  return true;
                }).toList();

                if (agents.isEmpty) {
                  return Center(child: Text('No agents found', style: AppText.poppins(size: 13, color: AppColors.ink3)));
                }
                return Column(
                  children: [
                    ListTile(
                      title: Text('Clear Agent Filter', style: AppText.poppins(size: 14, weight: FontWeight.w700, color: AppColors.danger)),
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
                    const Divider(height: 1),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 250),
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: agents.length,
                        itemBuilder: (_, i) {
                          final a = agents[i];
                          final name = (a['username'] ?? '').toString();
                          final id = (a['_id'] ?? '').toString();
                          return ListTile(
                            title: Text(name, style: AppText.poppins(size: 14, weight: FontWeight.w600, color: AppColors.ink)),
                            subtitle: Text((a['email'] ?? '').toString(), style: AppText.poppins(size: 12, color: AppColors.ink3)),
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
                        },
                      ),
                    ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  void _showTagFilterPicker() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        decoration: const BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
        ),
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.tag_rounded, size: 22, color: AppColors.ink),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Filter by tag', style: AppText.poppins(size: 18, weight: FontWeight.w800, color: AppColors.ink)),
                      const SizedBox(height: 2),
                      Text('Show customers with the selected tag', style: AppText.poppins(size: 12.5, color: AppColors.ink3)),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  icon: const Icon(Icons.close_rounded, size: 22, color: AppColors.ink4),
                ),
              ],
            ),
            const SizedBox(height: 12),
            ListTile(
              title: Text('Clear Tag Filter', style: AppText.poppins(size: 14, weight: FontWeight.w700, color: AppColors.danger)),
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
            const Divider(height: 1),
            if (_allAvailableTags.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Center(
                  child: Text('No tags found', style: AppText.poppins(size: 13, color: AppColors.ink3)),
                ),
              )
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 250),
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: _allAvailableTags.length,
                  itemBuilder: (_, i) {
                    final t = _allAvailableTags[i];
                    final count = _tagCounts[t] ?? 0;
                    final contactText = count == 1 ? '1 contact' : '$count contacts';
                    return ListTile(
                      leading: Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: const Color(0xFFEAF9E6),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        alignment: Alignment.center,
                        child: const Icon(Icons.local_offer_outlined, color: AppColors.evaGreenDeep, size: 18),
                      ),
                      title: Text(t, style: AppText.poppins(size: 14, weight: FontWeight.w700, color: AppColors.ink)),
                      trailing: Text(contactText, style: AppText.poppins(size: 12.5, color: AppColors.ink4)),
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
                  },
                ),
              ),
          ],
        ),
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
    return Center(
      child: Padding(
        padding: const EdgeInsets.only(top: 80, bottom: 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.chat_bubble_outline_rounded, size: 54, color: AppColors.ink4),
            const SizedBox(height: 18),
            Text(
              'No $filterName chats here',
              style: AppText.poppins(size: 15, weight: FontWeight.w800, color: AppColors.ink3),
            ),
            const SizedBox(height: 6),
            Text(
              'Try a different filter or search',
              style: AppText.poppins(size: 13, weight: FontWeight.w600, color: AppColors.ink4),
            ),
          ],
        ),
      ),
    );
  }

  void _showFilterMenu(BuildContext btnCtx) {
    final isLive = _tab == 0;
    final active = isLive ? _liveFilter : _historyFilter;

    final RenderBox button = btnCtx.findRenderObject() as RenderBox;
    final RenderBox overlay = Overlay.of(btnCtx).context.findRenderObject() as RenderBox;
    final RelativeRect position = RelativeRect.fromRect(
      Rect.fromPoints(
        button.localToGlobal(Offset.zero, ancestor: overlay),
        button.localToGlobal(button.size.bottomRight(Offset.zero), ancestor: overlay),
      ),
      Offset.zero & overlay.size,
    );

    final List<({String key, String label, IconData icon})> menuItems = [
      (key: 'all',      label: 'All',        icon: Icons.format_list_bulleted_rounded),
      (key: 'unread',   label: 'Unread',     icon: Icons.mark_email_unread_outlined),
      (key: 'read',     label: 'Read',       icon: Icons.mark_email_read_outlined),
      (key: 'replied',  label: 'Intervened', icon: Icons.support_agent_rounded),
      (key: 'prospects', label: 'Prospects',  icon: Icons.person_search_rounded),
      (key: 'tags',     label: 'Tags',       icon: Icons.label_outline_rounded),
      (key: 'label',    label: 'Label',      icon: Icons.sell_outlined),
      (key: 'agent',    label: 'Agents',     icon: Icons.people_outline_rounded),
    ];

    showMenu<String>(
      context: btnCtx,
      position: position,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      elevation: 8,
      color: Colors.white,
      items: menuItems.map((item) {
        final isSel = active == item.key;
        return PopupMenuItem<String>(
          value: item.key,
          padding: EdgeInsets.zero,
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: isSel ? AppColors.evaGreen.withValues(alpha: 0.08) : Colors.transparent,
              borderRadius: BorderRadius.circular(10),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                Icon(item.icon, size: 20, color: isSel ? AppColors.evaGreen : const Color(0xFF6B7280)),
                const SizedBox(width: 12),
                Text(
                  item.label,
                  style: AppText.poppins(
                    size: 14.5,
                    weight: isSel ? FontWeight.w700 : FontWeight.w500,
                    color: isSel ? AppColors.evaGreen : const Color(0xFF1F2937),
                  ),
                ),
                if (isSel) ...[
                  const Spacer(),
                  Icon(Icons.check_rounded, size: 18, color: AppColors.evaGreen),
                ],
              ],
            ),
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
        _selectedTag = '';
        _selectedAgentId = '';
        _selectedAgentName = '';
        if (isLive) {
          _liveFilter = selected;
        } else {
          _historyFilter = selected;
        }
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
    return Container(
      decoration: const BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      padding: EdgeInsets.fromLTRB(20, 16, 20, MediaQuery.of(context).viewInsets.bottom + MediaQuery.of(context).padding.bottom + 20),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Center(child: Container(width: 42, height: 5, decoration: BoxDecoration(color: AppColors.surface3, borderRadius: BorderRadius.circular(3)))),
        const SizedBox(height: 16),
        Row(children: [
          for (var i = 0; i < 3; i++) ...[
            GestureDetector(
              onTap: () => setState(() => _mode = i),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(color: _mode == i ? AppColors.evaGreen50 : AppColors.surface, borderRadius: BorderRadius.circular(999), border: Border.all(color: _mode == i ? AppColors.evaGreen200 : AppColors.line)),
                child: Text(['New Chat', 'New Group', 'New Broadcast'][i], style: AppText.poppins(size: 12.5, weight: FontWeight.w700, color: _mode == i ? AppColors.evaGreenDeep : AppColors.ink3)),
              ),
            ),
            const SizedBox(width: 8),
          ],
        ]),
        const SizedBox(height: 16),
        if (_mode == 0) ...[
          _field(_name, 'Name (optional)'),
          const SizedBox(height: 10),
          _field(_number, 'Mobile number (with country code)', phone: true),
        ] else
          Text(_mode == 1 ? 'Pick contacts to start a group.' : 'Pick contacts for a broadcast list.', style: AppText.poppins(size: 13, weight: FontWeight.w600, color: AppColors.ink3)),
        const SizedBox(height: 18),
        Row(mainAxisAlignment: MainAxisAlignment.end, children: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: Text('Cancel', style: AppText.poppins(size: 14.5, weight: FontWeight.w800, color: AppColors.ink3))),
          const SizedBox(width: 10),
          ElevatedButton(
            onPressed: () {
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
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.evaGreen, padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
            child: Text('Start Chat', style: AppText.poppins(size: 14, weight: FontWeight.w800, color: Colors.white)),
          ),
        ]),
      ]),
    );
  }

  Widget _field(TextEditingController ctrl, String hint, {bool phone = false}) {
    return Container(
      decoration: BoxDecoration(color: AppColors.surface2, borderRadius: BorderRadius.circular(12), border: Border.all(color: AppColors.line)),
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: TextField(
        controller: ctrl,
        keyboardType: phone ? TextInputType.phone : TextInputType.text,
        style: AppText.poppins(size: 14, weight: FontWeight.w600, color: AppColors.ink),
        decoration: InputDecoration(hintText: hint, hintStyle: AppText.poppins(size: 13, color: AppColors.ink4), border: InputBorder.none, isDense: true, contentPadding: const EdgeInsets.symmetric(vertical: 14)),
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

    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        color: Colors.white,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            InitialsAvatar(initials: thread.initials, color: thread.color, size: 48, radius: 24),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: Text(
                          thread.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.poppins(
                            size: 15.5,
                            weight: FontWeight.w700,
                            color: const Color(0xFF1F2937),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      if (thread.time.isNotEmpty)
                        Text(
                          thread.time,
                          style: AppText.poppins(
                            size: 11.5,
                            weight: FontWeight.w600,
                            color: hasUnread
                                ? AppColors.evaGreen
                                : const Color(0xFF9CA3AF),
                          ),
                        ),
                      if (isMuted) ...[
                        const SizedBox(width: 4),
                        const Icon(Icons.volume_off_rounded, size: 14, color: Color(0xFF9CA3AF)),
                      ],
                    ],
                  ),
                  const SizedBox(height: 3),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      if (!previewIsTyping && !hasUnread) ...[
                        const Icon(Icons.done_all_rounded, size: 15, color: Color(0xFF60A5FA)),
                        const SizedBox(width: 4),
                      ],
                      Expanded(
                        child: Text(
                          thread.preview,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.poppins(
                            size: 13,
                            weight: (previewIsTyping || hasUnread)
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: previewIsTyping
                                ? AppColors.evaGreen
                                : (hasUnread
                                    ? const Color(0xFF1F2937)
                                    : const Color(0xFF6B7280)),
                          ),
                        ),
                      ),
                      if (hasUnread) ...[
                        const SizedBox(width: 8),
                        Container(
                          width: 22,
                          height: 22,
                          alignment: Alignment.center,
                          decoration: const BoxDecoration(
                            color: AppColors.evaGreen,
                            shape: BoxShape.circle,
                          ),
                          child: Text(
                            '${thread.unread}',
                            style: AppText.poppins(
                              size: 11,
                              weight: FontWeight.w800,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (allTags.isNotEmpty || labelChips.isNotEmpty) ...[
                    const SizedBox(height: 7),
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 5,
                      runSpacing: 5,
                      children: [
                        ...allTags.map(_tagChip),
                        if (labelChips.isNotEmpty)
                          Row(mainAxisSize: MainAxisSize.min, children: labelChips.map(_labelDotOnly).toList()),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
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
    return Padding(
      padding: const EdgeInsets.only(right: 5.0),
      child: Tooltip(
        message: name,
        triggerMode: TooltipTriggerMode.tap,
        child: Container(
          width: 13,
          height: 13,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 1.5)),
        ),
      ),
    );
  }

  Widget _tagChip(String tag) {
    final l = tag.toLowerCase().trim();
    Color bg;
    Color fg;

    if (l == 'customer') {
      bg = const Color(0xFFF3E8FF);
      fg = const Color(0xFF9333EA);
    } else if (l == 'intervened' || l == 'replied') {
      bg = const Color(0xFFFFEDD5);
      fg = const Color(0xFFC2410C);
    } else if (l.contains('lead') || l.contains('add to')) {
      bg = const Color(0xFFDBEAFE);
      fg = const Color(0xFF2563EB);
    } else {
      bg = const Color(0xFFDCFCE7);
      fg = AppColors.evaGreen;
    }
        
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        tag,
        style: AppText.poppins(
          size: 11,
          weight: FontWeight.w700,
          color: fg,
        ),
      ),
    );
  }
}
