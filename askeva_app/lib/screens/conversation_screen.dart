import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:record/record.dart';
import '../widgets/mic_permission.dart';
import 'package:path_provider/path_provider.dart';
import 'dart:async';
import 'package:url_launcher/url_launcher.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:open_filex/open_filex.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:crypto/crypto.dart' show md5;
import 'package:http/http.dart' as http;

import '../api/app_scope.dart';
import '../api/commerce_repository.dart';
import '../api/dto.dart';
import '../api/chat_notifier.dart';
import '../api/local_notification_service.dart';
import '../api/ogg_opus.dart';
import '../theme/app_assets.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import '../widgets/common.dart';
import '../widgets/conversation_profile_sheet.dart';
import '../widgets/dashboard_sheets.dart' show appToast, kInAppPayments;
import '../widgets/media_viewer.dart';
import '../widgets/skeleton.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../shell/app_sidebar.dart' show kUnreadChatsCount, refreshUnreadChatsCount;
import 'payment_webview_screen.dart';
import '../api/socket_service.dart';

/// 'image', 'video' or 'file' when an approved template's header is media
/// that has to be uploaded before sending (the web's "Upload image" step),
/// else ''.
@visibleForTesting
String templateMediaKind(Map<String, dynamic> t) {
  String kind(String v) => switch (v.toLowerCase()) {
        'image' => 'image',
        'video' => 'video',
        'file' || 'document' => 'file',
        _ => '',
      };
  final fromHeaderType = kind((t['headerType'] ?? '').toString());
  if (fromHeaderType.isNotEmpty) return fromHeaderType;
  final comps = t['components'];
  if (comps is List) {
    for (final c in comps) {
      if (c is Map && c['type'] == 'HEADER') return kind((c['format'] ?? '').toString());
    }
  }
  return '';
}

/// Fields a template's buttons need before sending, as the web live chat
/// asks for them: the `{{1}}` part of a link button
/// (`{{1}}_action_<button index>`) and a coupon button's "Coupon code".
/// Without them WhatsApp gets a broken link ("Website unavailable" on tap).
@visibleForTesting
List<String> templateButtonVars(Map<String, dynamic> t) {
  final out = <String>[];
  final actions = t['actions'];
  if (actions is! List) return out;
  for (var i = 0; i < actions.length; i++) {
    final a = actions[i];
    if (a is! Map) continue;
    final type = (a['type'] ?? '').toString().toLowerCase();
    if (type == 'url' && (a['url'] ?? '').toString().contains('{{1}}')) out.add('{{1}}_action_$i');
    if (type == 'coupon' && !out.contains('Coupon code')) out.add('Coupon code');
  }
  return out;
}

/// An order item's own picture, as the web reads it (`image.link`), or ''.
@visibleForTesting
String orderItemImage(Map item) {
  for (final v in [item['image'], item['image_url'], item['imageUrl']]) {
    final url = (v is Map ? (v['link'] ?? v['url'] ?? '') : (v ?? '')).toString().trim();
    if (url.isNotEmpty && url != 'null') return url;
  }
  return '';
}

/// WhatsApp-style conversation surface backed by the live chat API.
class ConversationScreen extends StatefulWidget {
  final String name;
  final String number;
  final bool isHistory;

  /// Opens with the Catalogue panel showing (tests only).
  @visibleForTesting
  final bool debugShowCatalogue;

  const ConversationScreen({
    super.key,
    required this.name,
    required this.number,
    this.isHistory = false,
    this.debugShowCatalogue = false,
  });

  @override
  State<ConversationScreen> createState() => _ConversationScreenState();
}

class _SearchOccurrence {
  final MessageDto message;
  final int occurrenceInMsg;
  final int globalIndex;

  const _SearchOccurrence({
    required this.message,
    required this.occurrenceInMsg,
    required this.globalIndex,
  });
}

class _ConversationScreenState extends State<ConversationScreen> with WidgetsBindingObserver {
  AppLifecycleState _lifecycleState = AppLifecycleState.resumed;
  final Set<String> _seenMessageIds = {};
  int get _notificationId => ChatNotifier.notificationId(widget.number);

  Future<List<MessageDto>>? _future;
  final _input = TextEditingController();
  final _searchCtrl = TextEditingController();
  final _scrollController = ScrollController();
  bool _sending = false;
  bool _isPolling = false;
  void Function(dynamic)? _socketHandler;
  bool _aiHandling = true; // AI is auto-handling until the agent intervenes
  bool _manuallyIntervened = false;
  bool _templateSent = false;
  bool _searching = false;
  String _searchQ = '';
  int _searchMatchIndex = 0;
  List<_SearchOccurrence> _searchOccurrences = const [];
  bool _muted = false;
  bool _showEmoji = false;
  bool _needsScrollToBottom = true;
  bool _showScrollToBottomBtn = false;
  int _unreadSinceScrollUp = 0;
  bool _isLead = false;
  bool _isBlocked = false;
  bool _isUnsubscribed = false;
  final List<MessageDto> _extra = []; // locally-appended (sent attachments etc.)
  String? _reactingMessageId;
  static const List<String> _quickReactions = ['👍', '😄', '❤️', '😂', '😮', '🙏'];
  String _selectedTemplateCategory = 'Marketing';
  String _searchTemplateQuery = '';
  late bool _showCatalogue = widget.debugShowCatalogue;
  List<ProductDto> _catalogProducts = [];
  Map<ProductDto, int> _draftOrderProducts = {};
  String? _topError;

  bool _recording = false;
  bool _recordingPaused = false;
  final AudioRecorder _audioRecorder = AudioRecorder();
  int _recordingDuration = 0;
  Timer? _recordingTimer;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _future ??= _load();
  }

  List<MessageDto> _messages = const [];

  Future<List<MessageDto>> _load() {
    if (widget.number.isEmpty) return Future.value(<MessageDto>[]);

    // Fetch catalog products robustly with fallback (matches CatalogueSheet)
    _loadCatalogProducts();

    // Mark chat as read locally in SharedPreferences
    SharedPreferences.getInstance().then((prefs) {
      final unreadList = prefs.getStringList('marked_unread_numbers') ?? [];
      if (unreadList.contains(widget.number)) {
        unreadList.remove(widget.number);
        prefs.setStringList('marked_unread_numbers', unreadList);
      }
      final readList = prefs.getStringList('marked_read_numbers') ?? [];
      if (!readList.contains(widget.number)) {
        readList.add(widget.number);
        prefs.setStringList('marked_read_numbers', readList);
      }
      prefs.setInt('read_time_${widget.number}', DateTime.now().millisecondsSinceEpoch);
    }).catchError((_) {});
    if (!_markedReadOnOpen) {
      _markedReadOnOpen = true;
      _markReadOnServer();
    }

    // Check if user is a lead
    AppScope.of(context).leads.fetchLeads(q: widget.number, scoped: false).then((page) {
      final exists = page.leads.any((l) => l.mobile == widget.number);
      if (mounted) {
        setState(() => _isLead = exists);
      }
    }).catchError((_) {});

    // Check if user is blocked or unsubscribed. The unsubscribed-contacts
    // list is a paginated bulk endpoint and can miss a contact that was
    // just blocked elsewhere (web, or another device), so it's combined
    // with a direct single-contact lookup — confirmed via the live web
    // bundle that the chat header reads `selectedContactData.blocked`
    // directly off the contact object, which is the single source of
    // truth web itself uses to show the "This contact is Blocked" banner.
    AppScope.of(context).contacts.fetchUnsubscribedContacts().then((list) {
      final numClean = widget.number.replaceAll(RegExp(r'\D'), '');
      UnsubscribedContactDto? matched;
      for (final c in list) {
        final cNum = c.contactNumber.replaceAll(RegExp(r'\D'), '');
        if (cNum.isNotEmpty && (cNum == numClean || (cNum.length >= 10 && numClean.endsWith(cNum.substring(cNum.length - 10))) || (numClean.length >= 10 && cNum.endsWith(numClean.substring(numClean.length - 10))))) {
          matched = c;
          break;
        }
      }
      if (mounted) {
        setState(() {
          if (matched != null) {
            _isBlocked = matched.isBlocked;
            _isUnsubscribed = matched.unsubscribed && !matched.isBlocked;
          } else {
            _isBlocked = false;
            _isUnsubscribed = false;
          }
        });
      }
    }).catchError((_) {});
    AppScope.of(context).contacts.searchByNumber(widget.number).then((details) {
      if (details == null || !mounted) return;
      bool? asBool(dynamic v) => v is bool ? v : (v == null ? null : v.toString().toLowerCase() == 'true');
      final contactObj = details['contact'] is Map ? (details['contact'] as Map) : null;
      final sessionObj = details['session'] is Map ? (details['session'] as Map) : null;
      final blocked = asBool(details['blocked']) ??
          asBool(details['isBlocked']) ??
          asBool(contactObj?['blocked']) ??
          asBool(contactObj?['isBlocked']) ??
          asBool(sessionObj?['blocked']) ??
          asBool(sessionObj?['isBlocked']);
      if (blocked == true && !_isBlocked) {
        setState(() {
          _isBlocked = true;
          _isUnsubscribed = false;
        });
      }
    }).catchError((_) {});

    final chat = AppScope.of(context).chat;
    final f = chat.fetchMessages(widget.number, limit: 1000);
    f.then((m) {
      if (mounted) {
        final sorted = List<MessageDto>.from(m)..sort((a, b) {
          final ta = a.timestamp ?? DateTime(0);
          final tb = b.timestamp ?? DateTime(0);
          return ta.compareTo(tb);
        });
        for (final msg in sorted) {
          _seenMessageIds.add(msg.id);
        }
        setState(() {
          _messages = sorted;
          // This is the authoritative full-history fetch for opening the
          // chat — always re-stick to the latest message, even if an
          // earlier background poll already consumed `_needsScrollToBottom`
          // for a smaller/stale batch (that race previously left the view
          // sitting on older messages instead of the true bottom).
          _needsScrollToBottom = true;
        });
        _scrollToBottom(force: true);
      }
    }).catchError((_) {});
    // Live agent-intervene status: intervened == agent has taken over from Eva.
    chat.fetchInterveneStatus(widget.number).then((intervened) {
      if (mounted) {
        setState(() {
          if (_manuallyIntervened) {
            _aiHandling = false;
          } else {
            _aiHandling = !intervened;
            if (intervened) {
              _manuallyIntervened = true;
            }
          }
        });
      }
    }).catchError((_) {});
    return f;
  }

  /// Marks this chat read on the server (as the web does on opening it), then
  /// refreshes the unread badges, which follow the server's read state.
  bool _markedReadOnOpen = false;

  Future<void> _markReadOnServer() async {
    if (widget.number.isEmpty) return;
    final chat = AppScope.of(context).chat;
    try {
      await chat.markRead(widget.number);
    } catch (e) {
      if (kDebugMode) debugPrint('[ConversationScreen] markread failed: $e');
    }
    if (mounted) refreshUnreadChatsCount(context);
  }

  void _reload() {
    _needsScrollToBottom = true;
    setState(() { _future = _load(); });
    _scrollToBottom(force: true);
  }

  /// Contact details, from the header's avatar or name.
  Future<void> _openContactProfile() async {
    await showConversationProfile(context, name: widget.name, number: widget.number, sessionClosed: _sessionClosed);
    if (mounted) {
      await _checkMuted();
      _reload();
    }
  }

  // The message list is reversed: offset 0 is the latest message.
  bool get _isNearBottom {
    if (!_scrollController.hasClients) return true;
    final pos = _scrollController.position;
    return pos.pixels <= pos.minScrollExtent + 120;
  }

  void _onScroll() {
    if (_failedMessageOverlay != null) {
      _failedMessageOverlay?.remove();
      _failedMessageOverlay = null;
    }
    if (!_scrollController.hasClients) return;
    final nearBottom = _isNearBottom;
    if (nearBottom && _showScrollToBottomBtn) {
      setState(() {
        _showScrollToBottomBtn = false;
        _unreadSinceScrollUp = 0;
      });
    } else if (!nearBottom && !_showScrollToBottomBtn) {
      setState(() {
        _showScrollToBottomBtn = true;
      });
    }
  }

  /// Back to the latest message. The list is reversed, so that is offset 0 and
  /// stays put while images/videos/audio above it finish loading and grow.
  void _scrollToBottom({bool animate = false, bool force = false}) {
    if (!force && !_isNearBottom) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      final bottom = _scrollController.position.minScrollExtent;
      if (animate) {
        _scrollController.animateTo(bottom, duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
      } else {
        _scrollController.jumpTo(bottom);
      }
    });
  }

  void _updateSearchOccurrences(String query) {
    final trimmed = query.trim().toLowerCase();
    if (trimmed.isEmpty) {
      setState(() {
        _searchOccurrences = const [];
        _searchMatchIndex = 0;
      });
      return;
    }

    final activeMsgs = _messages.isNotEmpty ? _messages : const <MessageDto>[];
    final currentMsgs = [...activeMsgs, ..._extra].where((m) => m.type != 'dayBreakFlag').toList();

    final list = <_SearchOccurrence>[];
    int global = 0;
    for (final m in currentMsgs) {
      String searchBody = m.text;
      if (searchBody.isEmpty) {
        final data = m.rawJson['data'];
        if (data is Map) {
          final interactive = data['interactive'];
          if (interactive is Map && interactive['body'] is Map) {
            searchBody = (interactive['body']['text'] ?? '').toString();
          }
        }
      }

      // 1. In body text
      final countInText = _countOccurrences(searchBody, trimmed);
      for (int i = 0; i < countInText; i++) {
        list.add(_SearchOccurrence(message: m, occurrenceInMsg: i, globalIndex: global++));
      }

      // 2. In buttons
      int btnOcc = countInText;
      for (final btn in m.buttons) {
        final countInBtn = _countOccurrences(btn.text, trimmed);
        for (int i = 0; i < countInBtn; i++) {
          list.add(_SearchOccurrence(message: m, occurrenceInMsg: btnOcc++, globalIndex: global++));
        }
      }

      // 3. In filename
      final fName = _getFileName(m);
      if (fName.isNotEmpty && fName != searchBody) {
        final countInFile = _countOccurrences(fName, trimmed);
        for (int i = 0; i < countInFile; i++) {
          list.add(_SearchOccurrence(message: m, occurrenceInMsg: btnOcc++, globalIndex: global++));
        }
      }
    }

    setState(() {
      _searchOccurrences = list;
      if (_searchMatchIndex >= list.length) {
        _searchMatchIndex = 0;
      }
    });

    if (list.isNotEmpty && _searchMatchIndex < list.length) {
      _needsScrollToBottom = false;
      _scrollToSearchOccurrence(currentMsgs, list[_searchMatchIndex]);
    }
  }

  int _countOccurrences(String text, String q) {
    if (text.isEmpty || q.isEmpty) return 0;
    final lower = text.toLowerCase();
    int count = 0;
    int idx = lower.indexOf(q);
    while (idx != -1) {
      count++;
      idx = lower.indexOf(q, idx + q.length);
    }
    return count;
  }

  void _nextSearchMatch() {
    if (_searchOccurrences.isEmpty) return;
    setState(() {
      _searchMatchIndex = (_searchMatchIndex + 1) % _searchOccurrences.length;
    });
    final activeMsgs = _messages.isNotEmpty ? _messages : const <MessageDto>[];
    final currentMsgs = [...activeMsgs, ..._extra].where((m) => m.type != 'dayBreakFlag').toList();
    _needsScrollToBottom = false;
    _scrollToSearchOccurrence(currentMsgs, _searchOccurrences[_searchMatchIndex]);
  }

  void _prevSearchMatch() {
    if (_searchOccurrences.isEmpty) return;
    setState(() {
      _searchMatchIndex = (_searchMatchIndex - 1 + _searchOccurrences.length) % _searchOccurrences.length;
    });
    final activeMsgs = _messages.isNotEmpty ? _messages : const <MessageDto>[];
    final currentMsgs = [...activeMsgs, ..._extra].where((m) => m.type != 'dayBreakFlag').toList();
    _needsScrollToBottom = false;
    _scrollToSearchOccurrence(currentMsgs, _searchOccurrences[_searchMatchIndex]);
  }

  void _exitSearch() {
    setState(() {
      _searching = false;
      _searchQ = '';
      _searchMatchIndex = 0;
      _searchOccurrences = const [];
      _searchCtrl.clear();
    });
  }

  void _scrollToSearchOccurrence(List<MessageDto> msgs, _SearchOccurrence occ) {
    int targetIndex = msgs.indexOf(occ.message);
    if (targetIndex == -1) {
      targetIndex = msgs.indexWhere((m) => m.id == occ.message.id);
    }
    if (targetIndex != -1 && _scrollController.hasClients) {
      final total = msgs.length;
      final max = _scrollController.position.maxScrollExtent;
      // Offsets count up from the latest message (reversed list).
      final fromLatest = total - 1 - targetIndex;
      final targetOffset = (total > 1 ? (fromLatest / (total - 1)) * max : 0.0).clamp(0.0, max);
      _scrollController.animateTo(
        targetOffset,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
      );
    }
  }

  Widget _highlightText(
    String text,
    String query,
    TextStyle defaultStyle, {
    MessageDto? message,
    int? maxLines,
    TextOverflow? overflow,
  }) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      return Text(text, style: defaultStyle, maxLines: maxLines, overflow: overflow);
    }
    final q = trimmed.toLowerCase();
    final lower = text.toLowerCase();
    if (!lower.contains(q)) {
      return Text(text, style: defaultStyle, maxLines: maxLines, overflow: overflow);
    }

    final spans = <TextSpan>[];
    int start = 0;
    int index = lower.indexOf(q, start);
    int matchCountInText = 0;

    // Check if this message is the currently active match
    final activeOcc = (_searchOccurrences.isNotEmpty &&
            _searchMatchIndex >= 0 &&
            _searchMatchIndex < _searchOccurrences.length)
        ? _searchOccurrences[_searchMatchIndex]
        : null;
    final isActiveMessage = (activeOcc != null && message != null && activeOcc.message.id == message.id);
    final activeIndexInMsg = isActiveMessage ? activeOcc.occurrenceInMsg : -1;

    final normalHighlightStyle = defaultStyle.copyWith(
      backgroundColor: const Color(0xFFFEF08A),
      color: const Color(0xFF0F172A),
      fontWeight: FontWeight.w800,
    );

    final activeHighlightStyle = defaultStyle.copyWith(
      backgroundColor: const Color(0xFFF59E0B),
      color: Colors.white,
      fontWeight: FontWeight.w900,
    );

    while (index != -1) {
      if (index > start) {
        spans.add(TextSpan(text: text.substring(start, index), style: defaultStyle));
      }
      final isCurrentActive = (matchCountInText == activeIndexInMsg);
      spans.add(TextSpan(
        text: text.substring(index, index + q.length),
        style: isCurrentActive ? activeHighlightStyle : normalHighlightStyle,
      ));
      matchCountInText++;
      start = index + q.length;
      index = lower.indexOf(q, start);
    }

    if (start < text.length) {
      spans.add(TextSpan(text: text.substring(start), style: defaultStyle));
    }

    return RichText(
      maxLines: maxLines,
      overflow: overflow ?? TextOverflow.clip,
      text: TextSpan(children: spans),
    );
  }

  /// The 24-hour WhatsApp service window: if the last customer message is
  /// older than a day (or if viewing History), the session is closed and only a template can re-open it.
  bool get _sessionClosed {
    // Once a template is sent OR agent has intervened, the session is re-opened locally.
    if (_manuallyIntervened || _templateSent) return false;
    // History chats are always treated as closed (matches web /chat/history behavior).
    if (widget.isHistory) return true;
    // While the bot is actively handling the chat (Live Chat), it is never "closed".
    if (_aiHandling) return false;
    DateTime? lastIncoming;
    for (final m in _messages) {
      if (m.outgoing || m.timestamp == null) continue;
      if (lastIncoming == null || m.timestamp!.isAfter(lastIncoming)) lastIncoming = m.timestamp;
    }
    if (lastIncoming == null) return false;
    return DateTime.now().difference(lastIncoming) > const Duration(hours: 24);
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty || widget.number.isEmpty) return;
    setState(() => _sending = true);
    try {
      await AppScope.of(context).chat.sendText(widget.number, text);
      _input.clear();
      _reload();
    } catch (e) {
      if (mounted) {
        appToast(context, e.toString().replaceFirst('Exception: ', ''), isError: true);
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Timer? _pollTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ChatNotifier.openConversation = widget.number;
    LocalNotificationService.cancel(_notificationId);
    _checkMuted();
    _scrollController.addListener(_onScroll);
    _initSocket();
    _pollTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      if (mounted) _silentPollMessages();
    });
  }

  Future<void> _checkMuted() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final list = prefs.getStringList('muted_numbers') ?? [];
      final clean = widget.number.replaceAll(RegExp(r'\D'), '');
      final isM = list.any((n) {
        final c = n.replaceAll(RegExp(r'\D'), '');
        return c.isNotEmpty && (c == clean || (c.length >= 10 && clean.endsWith(c.substring(c.length - 10))) || (clean.length >= 10 && c.endsWith(clean.substring(clean.length - 10))));
      });
      if (mounted) setState(() => _muted = isM);
    } catch (_) {}
  }

  Future<void> _toggleMute() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final list = prefs.getStringList('muted_numbers') ?? [];
      final clean = widget.number.replaceAll(RegExp(r'\D'), '');

      list.removeWhere((n) {
        final c = n.replaceAll(RegExp(r'\D'), '');
        return c.isNotEmpty && (c == clean || (c.length >= 10 && clean.endsWith(c.substring(c.length - 10))) || (clean.length >= 10 && c.endsWith(clean.substring(clean.length - 10))));
      });

      final newMuted = !_muted;
      if (newMuted) {
        list.add(widget.number);
        if (clean.isNotEmpty && clean != widget.number) {
          list.add(clean);
        }
      }
      await prefs.setStringList('muted_numbers', list);
      if (mounted) {
        setState(() => _muted = newMuted);
        _snack(newMuted ? 'Notifications muted for ${widget.name}' : 'Notifications unmuted for ${widget.name}');
      }
    } catch (_) {
      _snack('Failed to update mute status');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _lifecycleState = state;
    if (state == AppLifecycleState.resumed) {
      // Clear any notification for this active conversation when returning to foreground
      LocalNotificationService.cancel(_notificationId);
    }
  }

  void _initSocket() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final roomId = AppScope.of(context).session.roomId;
      if (roomId != null && roomId.isNotEmpty) {
        SocketService().init(roomId);
      }
    });

    _socketHandler = (payload) {
      if (!mounted) return;
      try {
        final messageData = (payload is Map && payload['messageData'] is Map)
            ? payload['messageData'] as Map
            : (payload is Map ? payload : null);
        if (messageData == null) return;

        final fromNum = (payload is Map ? payload['fromNumber'] : null)?.toString() ?? '';
        final sentTo = messageData['sentTo']?.toString() ?? '';
        final dataTo = (messageData['data'] is Map ? messageData['data']['to'] : null)?.toString() ?? '';
        final sender = (messageData['sender'] ?? messageData['fromNumber'] ?? messageData['from'])?.toString() ?? '';

        final candidates = [fromNum, sentTo, dataTo, sender];
        final cleanTarget = widget.number.replaceAll(RegExp(r'\D'), '');

        final matches = candidates.any((c) {
          final cleanC = c.replaceAll(RegExp(r'\D'), '');
          return cleanC.isNotEmpty &&
              cleanTarget.isNotEmpty &&
              (cleanC == cleanTarget || cleanTarget.endsWith(cleanC) || cleanC.endsWith(cleanTarget));
        });

        if (matches) {
          if (kDebugMode) debugPrint('[ConversationScreen] Live socket message matched ${widget.number}, updating instantly');
          // Show the customer's message right away; the poll below then swaps
          // in the server's copy. (Own sends are already on screen, so their
          // socket echo is left to the poll to avoid a duplicate bubble.)
          final live = MessageDto.fromJson(messageData.cast<String, dynamic>(), customerNumber: widget.number);
          if (!live.outgoing && _messages.isNotEmpty && !_messages.any((m) => m.id == live.id)) {
            setState(() {
              _messages = [..._messages, live];
              if (_isNearBottom) {
                _needsScrollToBottom = true;
              } else {
                _unreadSinceScrollUp += 1;
              }
            });
            if (_isNearBottom) _scrollToBottom(animate: true, force: true);
          }
          _silentPollMessages(force: true);
        }
      } catch (e) {
        if (kDebugMode) debugPrint('[ConversationScreen] Socket handler error: $e');
      }
    };
    SocketService().onMessage(_socketHandler!);
  }

  Future<void> _silentPollMessages({bool force = false}) async {
    if (widget.number.isEmpty || _sending) return;
    if (_isPolling && !force) return;
    _isPolling = true;
    try {
      final chat = AppScope.of(context).chat;
      final m = await chat.fetchMessages(widget.number, limit: 1000);
      if (mounted && m.isNotEmpty) {
        final sorted = List<MessageDto>.from(m)..sort((a, b) {
          final ta = a.timestamp ?? DateTime(0);
          final tb = b.timestamp ?? DateTime(0);
          return ta.compareTo(tb);
        });

        final oldLen = _messages.length;
        final oldIds = _messages.map((e) => e.id).toSet();
        final newIds = sorted.map((e) => e.id).toSet();
        final hasNew = oldLen != sorted.length ||
            !oldIds.containsAll(newIds) ||
            (_messages.isNotEmpty && _messages.last.id != sorted.last.id);

        final newIncoming = sorted.where((m) => !m.outgoing && !_seenMessageIds.contains(m.id)).toList();
        for (final msg in sorted) {
          _seenMessageIds.add(msg.id);
        }

        if (newIncoming.isNotEmpty && _messages.isNotEmpty && _lifecycleState == AppLifecycleState.resumed) {
          // Arrived while the user has this chat open: it's read, so the
          // server shouldn't count it as unread.
          _markReadOnServer();
        }
        if (newIncoming.isNotEmpty && _messages.isNotEmpty) {
          // If this chat is muted by the user, suppress all sounds and notifications.
          // Read it fresh: it may have been toggled from the contact profile sheet.
          _muted = await ChatNotifier.isMuted(widget.number);
          if (!mounted) return;
          if (!_muted) {
            final email = AppScope.of(context).session.email ?? 'global';
            final prefs = await SharedPreferences.getInstance();
            final soundsEnabled = prefs.getBool('in_app_sounds_enabled_$email') ?? true;
            if (soundsEnabled) {
              try {
                SystemSound.play(SystemSoundType.click);
                HapticFeedback.lightImpact();
              } catch (_) {}
            }
            // When the user is actively inside the Live Chat screen in foreground (resumed),
            // DO NOT fire a system status bar notification.
            // Only show system bar notification if the app is currently minimized / in background.
            if (_lifecycleState != AppLifecycleState.resumed) {
              final latest = newIncoming.last;
              final body = latest.text.isNotEmpty ? latest.text : 'New message received';
              LocalNotificationService.showNotification(
                id: _notificationId,
                title: widget.name,
                body: body,
                email: email,
                payload: ChatNotifier.chatPayload(widget.number, widget.name),
              );
              ChatNotifier.rememberNotified(widget.number, body);
            }
          }
        }

        final shouldScroll = _isNearBottom || _messages.isEmpty || force;

        if (hasNew || _messages.isEmpty) {
          setState(() {
            _messages = sorted;
            if (shouldScroll) {
              _needsScrollToBottom = true;
              _unreadSinceScrollUp = 0;
            } else {
              _unreadSinceScrollUp += 1;
            }
          });
          if (shouldScroll) {
            _scrollToBottom(animate: true, force: true);
          }
          if (_searching && _searchQ.isNotEmpty) {
            _updateSearchOccurrences(_searchQ);
          }
        }
      }

      // Keep intervene state synced with server
      final intervened = await chat.fetchInterveneStatus(widget.number);
      if (mounted) {
        setState(() {
          if (_manuallyIntervened) {
            _aiHandling = false;
          } else {
            _aiHandling = !intervened;
            if (intervened) {
              _manuallyIntervened = true;
            }
          }
        });
      }
    } catch (_) {
    } finally {
      _isPolling = false;
    }
  }

  @override
  void dispose() {
    _failedMessageOverlay?.remove();
    _failedMessageOverlay = null;
    WidgetsBinding.instance.removeObserver(this);
    if (ChatNotifier.openConversation == widget.number) ChatNotifier.openConversation = null;
    LocalNotificationService.cancel(_notificationId);
    _scrollController.removeListener(_onScroll);
    if (_socketHandler != null) {
      SocketService().offMessage(_socketHandler!);
    }
    _pollTimer?.cancel();
    _input.dispose();
    _searchCtrl.dispose();
    _scrollController.dispose();
    _audioRecorder.dispose();
    _recordingTimer?.cancel();
    super.dispose();
  }


  @override
  Widget build(BuildContext context) {
    final topPad = MediaQuery.of(context).padding.top;
    // Read here, above the Scaffold: it resizes its body for the keyboard and
    // reports a zero keyboard height to everything inside it.
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    final color = avatarColorFor(widget.name);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (_searching) {
          _exitSearch();
          return;
        }
        Navigator.of(context).pop(_templateSent || _manuallyIntervened);
      },
      child: Scaffold(
        backgroundColor: AppColors.waBg,
        body: DragTarget<ProductDto>(
          onWillAcceptWithDetails: (details) => true,
          onAcceptWithDetails: (details) {
            _sendCatalogProduct(details.data);
          },
          builder: (context, candidateData, rejectedData) {
            return Column(
              children: [
                Container(
                  padding: EdgeInsets.fromLTRB(4, topPad + 6, 8, 10),
                  decoration: const BoxDecoration(gradient: AppColors.evaGradient),
                  child: _searching
                      ? Row(
                          children: [
                            IconButton(
                              onPressed: _exitSearch,
                              icon: const Icon(Icons.arrow_back_rounded, color: Colors.white, size: 24),
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                            ),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Container(
                                height: 40,
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border.all(color: const Color(0xFFE2E8F0), width: 1),
                                  boxShadow: const [
                                    BoxShadow(
                                      color: Color(0x14000000),
                                      blurRadius: 4,
                                      offset: Offset(0, 1.5),
                                    ),
                                  ],
                                ),
                                padding: const EdgeInsets.symmetric(horizontal: 10),
                                child: Row(
                                  children: [
                                    const Icon(Icons.search_rounded, size: 18, color: Color(0xFF64748B)),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: TextField(
                                        controller: _searchCtrl,
                                        autofocus: true,
                                        onSubmitted: (_) => _nextSearchMatch(),
                                        style: AppText.poppins(size: 13.5, weight: FontWeight.w600, color: const Color(0xFF0F172A)),
                                        decoration: InputDecoration(
                                          isDense: true,
                                          contentPadding: EdgeInsets.zero,
                                          border: InputBorder.none,
                                          hintText: 'Search chat',
                                          hintStyle: AppText.poppins(size: 13.5, weight: FontWeight.w500, color: const Color(0xFF94A3B8)),
                                        ),
                                        onChanged: (v) {
                                          _searchQ = v;
                                          _updateSearchOccurrences(v);
                                        },
                                      ),
                                    ),
                                    if (_searchQ.isNotEmpty) ...[
                                      GestureDetector(
                                        behavior: HitTestBehavior.opaque,
                                        onTap: () {
                                          _searchCtrl.clear();
                                          _searchQ = '';
                                          _updateSearchOccurrences('');
                                        },
                                        child: const Padding(
                                          padding: EdgeInsets.symmetric(horizontal: 4),
                                          child: Icon(Icons.close_rounded, size: 16, color: Color(0xFF94A3B8)),
                                        ),
                                      ),
                                      GestureDetector(
                                        behavior: HitTestBehavior.opaque,
                                        onTap: _searchOccurrences.isEmpty ? null : _prevSearchMatch,
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(horizontal: 2),
                                          child: Icon(
                                            Icons.keyboard_arrow_up_rounded,
                                            size: 20,
                                            color: _searchOccurrences.isEmpty ? const Color(0xFFCBD5E1) : const Color(0xFF475569),
                                          ),
                                        ),
                                      ),
                                      GestureDetector(
                                        behavior: HitTestBehavior.opaque,
                                        onTap: _searchOccurrences.isEmpty ? null : _nextSearchMatch,
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(horizontal: 2),
                                          child: Icon(
                                            Icons.keyboard_arrow_down_rounded,
                                            size: 20,
                                            color: _searchOccurrences.isEmpty ? const Color(0xFFCBD5E1) : const Color(0xFF475569),
                                          ),
                                        ),
                                      ),
                                      Padding(
                                        padding: const EdgeInsets.symmetric(horizontal: 4),
                                        child: Text(
                                          _searchOccurrences.isNotEmpty ? '${_searchMatchIndex + 1}/${_searchOccurrences.length}' : '0/0',
                                          style: AppText.poppins(
                                            size: 11,
                                            weight: FontWeight.w700,
                                            color: _searchOccurrences.isNotEmpty ? const Color(0xFF475569) : const Color(0xFF94A3B8),
                                          ),
                                        ),
                                      ),
                                      Container(
                                        width: 1,
                                        height: 16,
                                        color: const Color(0xFFE2E8F0),
                                        margin: const EdgeInsets.symmetric(horizontal: 4),
                                      ),
                                    ],
                                    GestureDetector(
                                      behavior: HitTestBehavior.opaque,
                                      onTap: _exitSearch,
                                      child: const Padding(
                                        padding: EdgeInsets.only(left: 4, right: 2),
                                        child: Icon(Icons.close_rounded, size: 18, color: Color(0xFF64748B)),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        )
                      : Row(
                          children: [
                            IconButton(onPressed: () => Navigator.of(context).pop(_templateSent || _manuallyIntervened), icon: const Icon(Icons.chevron_left_rounded, color: Colors.white, size: 28)),
                            GestureDetector(
                              onTap: _openContactProfile,
                              child: InitialsAvatar(initials: _initials(widget.name), color: color, size: 40, radius: 20),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: GestureDetector(
                                onTap: _openContactProfile,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Flexible(
                                          child: Text(widget.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.poppins(size: 16, weight: FontWeight.w700, color: Colors.white)),
                                        ),
                                        if (_muted) ...[
                                          const SizedBox(width: 6),
                                          const Icon(Icons.volume_off_rounded, size: 16, color: Colors.white70),
                                        ],
                                      ],
                                    ),
                                    if (widget.number.isNotEmpty && widget.number != widget.name)
                                      Text(
                                        widget.number.startsWith('+') ? widget.number : '+${widget.number}',
                                        style: AppText.poppins(size: 12, weight: FontWeight.w500, color: Colors.white.withValues(alpha: 0.9)),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                            IconButton(
                              onPressed: () {
                                setState(() {
                                  _searching = true;
                                  _searchMatchIndex = 0;
                                });
                                if (_searchQ.isNotEmpty) {
                                  _updateSearchOccurrences(_searchQ);
                                }
                              },
                              icon: const Icon(Icons.search_rounded, color: Colors.white, size: 22),
                            ),
                            _headerMenu(),
                          ],
                        ),
                ),
                Expanded(
                  child: Container(
                    decoration: const BoxDecoration(
                      image: DecorationImage(
                        image: AssetImage(AppAssets.chatBgLight),
                        fit: BoxFit.cover,
                        opacity: 0.5,
                      ),
                    ),
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: FutureBuilder<List<MessageDto>>(
                            future: _future,
                            builder: (context, snap) {
                              if (snap.connectionState == ConnectionState.waiting && _messages.isEmpty) {
                                // Anchored to the bottom like the reversed message list:
                                // sized to its bubbles and clipped at the top when taller.
                                return const ClipRect(
                                  child: OverflowBox(
                                    alignment: Alignment.bottomCenter,
                                    minHeight: 0,
                                    maxHeight: double.infinity,
                                    child: SkeletonChat(count: 12, padding: EdgeInsets.symmetric(horizontal: 12, vertical: 14)),
                                  ),
                                );
                              }
                              if (snap.hasError && _messages.isEmpty) {
                                return Center(
                                  child: Padding(
                                    padding: const EdgeInsets.all(24),
                                    child: Text(snap.error.toString().replaceFirst('Exception: ', ''),
                                        textAlign: TextAlign.center, style: AppText.poppins(size: 13.5, weight: FontWeight.w600, color: AppColors.ink3)),
                                  ),
                                );
                              }
                              final activeMsgs = _messages.isNotEmpty ? _messages : (snap.data ?? const <MessageDto>[]);
                              var msgs = [...activeMsgs, ..._extra]
                                  .where((m) => m.type != 'dayBreakFlag')
                                  .toList();
                              if (msgs.isEmpty) {
                                return Center(child: Text('No messages yet', style: AppText.poppins(size: 14, weight: FontWeight.w600, color: AppColors.ink3)));
                              }
                              if (msgs.isNotEmpty && _needsScrollToBottom) {
                                _needsScrollToBottom = false;
                                _scrollToBottom();
                              }
                              return RefreshIndicator(
                                onRefresh: () async {
                                  _reload();
                                  await _future;
                                },
                                color: AppColors.evaGreen,
                                child: GestureDetector(
                                  behavior: HitTestBehavior.translucent,
                                  onTap: () {
                                    if (_reactingMessageId != null) {
                                      setState(() => _reactingMessageId = null);
                                    }
                                  },
                                  // Reversed so the chat opens on, and stays anchored to, the
                                  // latest message like WhatsApp; children are newest-first.
                                  child: ListView(
                                    controller: _scrollController,
                                    reverse: true,
                                    physics: const AlwaysScrollableScrollPhysics(),
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                                    children: _withSeparators(msgs).reversed.toList(),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                        if (_topError != null)
                          Positioned(
                            top: 10,
                            left: 0,
                            right: 0,
                            child: _topErrorCard(),
                          ),
                        if (_showScrollToBottomBtn)
                          Positioned(
                            bottom: 16,
                            right: 16,
                            child: GestureDetector(
                              onTap: () {
                                _scrollToBottom(force: true, animate: true);
                                setState(() {
                                  _showScrollToBottomBtn = false;
                                  _unreadSinceScrollUp = 0;
                                });
                              },
                              child: Container(
                                width: 42,
                                height: 42,
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  shape: BoxShape.circle,
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black.withValues(alpha: 0.18),
                                      blurRadius: 8,
                                      offset: const Offset(0, 3),
                                    ),
                                  ],
                                ),
                                child: Stack(
                                  alignment: Alignment.center,
                                  clipBehavior: Clip.none,
                                  children: [
                                    const Icon(Icons.keyboard_double_arrow_down_rounded, color: AppColors.evaGreenDeep, size: 24),
                                    if (_unreadSinceScrollUp > 0)
                                      Positioned(
                                        top: -4,
                                        right: -4,
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                                          decoration: const BoxDecoration(
                                            color: AppColors.evaGreen,
                                            shape: BoxShape.circle,
                                          ),
                                          child: Text(
                                            _unreadSinceScrollUp > 9 ? '9+' : '$_unreadSinceScrollUp',
                                            style: AppText.poppins(size: 9.5, weight: FontWeight.w700, color: Colors.white),
                                          ),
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
                if (_isBlocked)
                  _blockedBanner()
                else if (_isUnsubscribed)
                  _unsubscribedBanner()
                else if (_sessionClosed)
                  _sendTemplateBar()
                else if (_aiHandling)
                  _aiBar()
                else if (_draftOrderProducts.isNotEmpty)
                  _newOrderDrawer()
                else ...[
                  if (_showEmoji) _emojiPicker(),
                  _inputBar(),
                  _closeBar(),
                ],
                if (_showCatalogue)
                  // Steps aside while the keyboard is up (like WhatsApp's
                  // panels) and comes back with its catalog filter kept.
                  Visibility(
                    visible: !keyboardOpen,
                    maintainState: true,
                    child: _CatalogueSheet(
                      onSendProduct: _sendCatalogProduct,
                      onClose: () => setState(() => _showCatalogue = false),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  // AI-handling state: full-width green Intervene pill.
  Widget _aiBar() {
    final bottomPad = MediaQuery.of(context).padding.bottom;
    return Container(
      width: double.infinity,
      color: AppColors.waBg,
      padding: EdgeInsets.fromLTRB(16, 10, 16, bottomPad + 10),
      child: GestureDetector(
        onTap: () {
          setState(() {
            _aiHandling = false;
            _manuallyIntervened = true;
          });
          AppScope.of(context).chat.setIntervene(widget.number, true).catchError((_) {});
        },
        child: Container(
          height: 52,
          decoration: BoxDecoration(
            gradient: AppColors.evaGradient,
            borderRadius: BorderRadius.circular(30),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.support_agent_rounded, color: Colors.white, size: 20),
              const SizedBox(width: 10),
              Text('Intervene', style: AppText.poppins(size: 15, weight: FontWeight.w800, color: Colors.white)),
              const SizedBox(width: 6),
              const Icon(Icons.arrow_forward_rounded, color: Colors.white, size: 18),
            ],
          ),
        ),
      ),
    );
  }

  // After intervene: compact "X Close" pill that hands back to Eva.
  Widget _closeBar() {
    final bottomPad = MediaQuery.of(context).padding.bottom;
    return Container(
      width: double.infinity,
      color: AppColors.waBg,
      padding: EdgeInsets.fromLTRB(16, 4, 16, bottomPad + 8),
      child: Center(
        child: GestureDetector(
          onTap: _handleClose,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 9),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: AppColors.line, width: 1.2),
              boxShadow: [
                BoxShadow(color: Colors.black.withValues(alpha: 0.06), blurRadius: 6, offset: const Offset(0, 2)),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.close_rounded, size: 16, color: AppColors.ink2),
                const SizedBox(width: 6),
                Text('Close', style: AppText.poppins(size: 13.5, weight: FontWeight.w700, color: AppColors.ink2)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _newOrderDrawer() {
    final bottomPad = MediaQuery.of(context).padding.bottom;
    final totalItems = _draftOrderProducts.values.fold(0, (sum, q) => sum + q);
    final itemsText = totalItems == 1 ? '1 item' : '$totalItems items';
    final double subtotal = _draftOrderProducts.entries.fold(0.0, (sum, entry) => sum + (entry.key.price * entry.value));

    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
        boxShadow: [
          BoxShadow(color: Color(0x14000000), blurRadius: 6, offset: Offset(0, -2)),
        ],
      ),
      padding: EdgeInsets.fromLTRB(16, 16, 16, bottomPad + 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: const BoxDecoration(color: Color(0xFFE8FDF0), shape: BoxShape.circle),
                child: const Icon(Icons.shopping_bag_outlined, color: AppColors.evaGreenDeep, size: 16),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('New order', style: AppText.poppins(size: 14.5, weight: FontWeight.w800, color: AppColors.ink)),
                    Text('$itemsText · Tunepath Technologies', style: AppText.poppins(size: 12, color: AppColors.ink3)),
                  ],
                ),
              ),
              GestureDetector(
                onTap: _clearDraftOrder,
                child: Text('Clear', style: AppText.poppins(size: 13, weight: FontWeight.w700, color: AppColors.ink3)),
              ),
            ],
          ),
          const SizedBox(height: 16),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 180),
            child: ListView(
              shrinkWrap: true,
              children: _draftOrderProducts.entries.map((entry) {
                final p = entry.key;
                final qty = entry.value;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: AppColors.evaGreen50,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: p.image.isNotEmpty
                            ? ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: Image.network(p.image, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const Icon(Icons.shopping_bag_outlined, color: AppColors.evaGreenDeep, size: 20)),
                              )
                            : const Icon(Icons.shopping_bag_outlined, color: AppColors.evaGreenDeep, size: 20),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(p.name, style: AppText.poppins(size: 13.5, weight: FontWeight.w700, color: AppColors.ink)),
                      ),
                      Row(
                        children: [
                          GestureDetector(
                            onTap: () => _updateDraftQty(p, -1),
                            child: Container(
                              padding: const EdgeInsets.all(4),
                              decoration: BoxDecoration(
                                border: Border.all(color: AppColors.line),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: const Icon(Icons.remove, size: 12, color: AppColors.ink),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            child: Text('$qty', style: AppText.poppins(size: 13, weight: FontWeight.w700, color: AppColors.ink)),
                          ),
                          GestureDetector(
                            onTap: () => _updateDraftQty(p, 1),
                            child: Container(
                              padding: const EdgeInsets.all(4),
                              decoration: BoxDecoration(
                                border: Border.all(color: AppColors.line),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: const Icon(Icons.add, size: 12, color: AppColors.ink),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(width: 16),
                      Text('₹${(p.price * qty).toStringAsFixed(0)}', style: AppText.poppins(size: 13.5, weight: FontWeight.w700, color: AppColors.ink)),
                    ],
                  ),
                );
              }).toList(),
            ),
          ),
          const Divider(height: 1, color: AppColors.line),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Subtotal ₹${subtotal.toStringAsFixed(0)}', style: AppText.poppins(size: 14, weight: FontWeight.w800, color: AppColors.ink)),
              ElevatedButton.icon(
                onPressed: _sendDraftOrder,
                icon: const Icon(Icons.send_rounded, color: Colors.white, size: 14),
                label: Text('Send order', style: AppText.poppins(size: 13, weight: FontWeight.w800, color: Colors.white)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.evaGreen,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _handleClose() async {
    final session = AppScope.of(context).chat.session;
    final isAgent = session.role == 'agent';

    if (isAgent) {
      final choice = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text('Close Conversation', style: AppText.poppins(size: 15.5, weight: FontWeight.w800, color: AppColors.ink)),
          content: Text('Do you want to just close the chat or close and move to admin?', style: AppText.poppins(size: 13.5, weight: FontWeight.w500, color: AppColors.ink2)),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop('cancel'),
              child: Text('Cancel', style: AppText.poppins(size: 13.5, weight: FontWeight.w700, color: AppColors.ink3)),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop('close'),
              child: Text('Close', style: AppText.poppins(size: 13.5, weight: FontWeight.w700, color: AppColors.evaGreenDeep)),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop('admin'),
              child: Text('Close and Move to Admin', style: AppText.poppins(size: 13.5, weight: FontWeight.w700, color: AppColors.danger)),
            ),
          ],
        ),
      );

      if (choice == 'close') {
        setState(() {
          _aiHandling = true;
          _manuallyIntervened = false;
        });
        await AppScope.of(context).chat.setIntervene(widget.number, false).catchError((_) {});
      } else if (choice == 'admin') {
        setState(() {
          _aiHandling = true;
          _manuallyIntervened = false;
        });
        await AppScope.of(context).chat.closeConversation(widget.number).catchError((_) {});
      }
    } else {
      setState(() {
        _aiHandling = true;
        _manuallyIntervened = false;
      });
      await AppScope.of(context).chat.setIntervene(widget.number, false).catchError((_) {});
    }
  }

  Widget _emojiPicker() {
    const emojis = ['😀', '😁', '😂', '🤣', '😊', '😍', '😎', '🤩', '👍', '🙏', '🔥', '🎉', '❤️', '✅', '👏', '🙌', '💯', '😅', '🤝', '📦', '💳', '📍', '⏰', '⭐'];
    return Container(
      height: 200,
      color: AppColors.surface,
      child: GridView.count(
        crossAxisCount: 8,
        padding: const EdgeInsets.all(8),
        children: [
          for (final e in emojis)
            GestureDetector(
              onTap: () => setState(() => _input.text = _input.text + e),
              child: Center(child: Text(e, style: const TextStyle(fontSize: 24))),
            ),
        ],
      ),
    );
  }

  Widget _sendTemplateBar() {
    return Container(
      width: double.infinity,
      color: AppColors.surface,
      padding: EdgeInsets.fromLTRB(16, 14, 16, MediaQuery.of(context).padding.bottom + 14),
      child: Column(
        children: [
          Text('Chat Conversation closed!', style: AppText.poppins(size: 14, weight: FontWeight.w800, color: AppColors.ink)),
          const SizedBox(height: 4),
          Text('Please send a template to initiate a chat conversation',
              textAlign: TextAlign.center, style: AppText.poppins(size: 12.5, weight: FontWeight.w500, color: AppColors.ink3)),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            height: 50,
            child: DecoratedBox(
              decoration: BoxDecoration(gradient: AppColors.evaGradient, borderRadius: BorderRadius.circular(13)),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(13),
                  onTap: _pickTemplate,
                  child: Center(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.cloud_upload_outlined, size: 19, color: Colors.white),
                        const SizedBox(width: 8),
                        Text('Send Template', style: AppText.poppins(size: 15, weight: FontWeight.w800, color: Colors.white)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _inputBar() {
    if (_recording) {
      final mins = _recordingDuration ~/ 60;
      final secs = _recordingDuration % 60;
      final timerStr = '$mins:${secs.toString().padLeft(2, '0')}';

      return Container(
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
        color: AppColors.waBg,
        child: Row(
          children: [
            // Delete / cancel
            GestureDetector(
              onTap: _cancelRecording,
              child: Container(
                width: 40,
                height: 40,
                alignment: Alignment.center,
                decoration: const BoxDecoration(color: Color(0xFFEF5350), shape: BoxShape.circle),
                child: const Icon(Icons.delete_outline_rounded, color: Colors.white, size: 20),
              ),
            ),
            const SizedBox(width: 8),
            // Recording pill
            Expanded(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(24)),
                child: Row(
                  children: [
                    if (!_recordingPaused) const _BlinkingRedDot() else const Icon(Icons.mic_off_rounded, size: 14, color: AppColors.ink3),
                    const SizedBox(width: 8),
                    Text(
                      timerStr,
                      style: AppText.poppins(size: 15, weight: FontWeight.w700, color: AppColors.ink),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _recordingPaused ? 'Paused' : 'Recording…',
                        style: AppText.poppins(size: 13, weight: FontWeight.w500, color: AppColors.ink3),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    // Pause / Resume toggle
                    GestureDetector(
                      onTap: _togglePauseRecording,
                      child: Container(
                        width: 32,
                        height: 32,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: AppColors.evaGreen.withValues(alpha: 0.12),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          _recordingPaused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                          size: 20,
                          color: AppColors.evaGreenDeep,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 8),
            // Send button
            GestureDetector(
              onTap: _stopAndSendRecording,
              child: Container(
                width: 48,
                height: 48,
                alignment: Alignment.center,
                decoration: const BoxDecoration(color: AppColors.evaGreen, shape: BoxShape.circle),
                child: const Icon(Icons.send_rounded, color: Colors.white, size: 22),
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
      color: AppColors.waBg,
      child: Row(
        children: [
          Expanded(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(24)),
              child: Row(
                children: [
                  GestureDetector(
                    onTap: () => setState(() => _showEmoji = !_showEmoji),
                    child: Icon(_showEmoji ? Icons.keyboard_rounded : Icons.emoji_emotions_outlined, color: AppColors.ink4, size: 22),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _input,
                      minLines: 1,
                      maxLines: 4,
                      onChanged: (_) => setState(() {}),
                      onTap: () => setState(() => _showEmoji = false),
                      onSubmitted: (_) => _send(),
                      style: AppText.poppins(size: 15, weight: FontWeight.w500, color: AppColors.ink),
                      decoration: InputDecoration(
                        isDense: true,
                        border: InputBorder.none,
                        hintText: 'Message',
                        hintStyle: AppText.poppins(size: 15, weight: FontWeight.w500, color: AppColors.ink4),
                      ),
                    ),
                  ),
                  GestureDetector(
                    onTap: _openAttachments,
                    child: const Icon(Icons.attach_file_rounded, color: AppColors.ink4, size: 21),
                  ),
                  const SizedBox(width: 12),
                  GestureDetector(
                    onTap: _captureAndSendCameraPhoto,
                    child: const Icon(Icons.camera_alt_outlined, color: AppColors.ink4, size: 21),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          GestureDetector(
            onTap: _sending
                ? null
                : (_input.text.trim().isEmpty ? _startRecording : _send),
            child: Container(
              width: 48,
              height: 48,
              alignment: Alignment.center,
              decoration: const BoxDecoration(color: AppColors.evaGreen, shape: BoxShape.circle),
              child: _sending
                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white))
                  : Icon(_input.text.trim().isEmpty ? Icons.mic_rounded : Icons.send_rounded, color: Colors.white, size: 22),
            ),
          ),
        ],
      ),
    );
  }

  String _formatChatHistory() {
    final buffer = StringBuffer();
    buffer.writeln('========================================');
    buffer.writeln('Chat History with: ${widget.name}');
    buffer.writeln('Phone Number: ${widget.number}');
    buffer.writeln('Export Date: ${DateTime.now().toLocal()}');
    buffer.writeln('========================================\n');

    for (final m in _messages) {
      final time = m.timestamp != null ? m.timestamp!.toLocal().toString() : 'N/A';
      final sender = m.outgoing ? 'Agent' : widget.name;
      buffer.writeln('[$time] $sender: ${m.text}');
    }
    return buffer.toString();
  }

  Future<void> _handleDownload(String format) async {
    try {
      final history = _formatChatHistory();
      await Clipboard.setData(ClipboardData(text: history));
      
      Directory? downloadDir;
      if (Platform.isAndroid) {
        final publicDownload = Directory('/storage/emulated/0/Download');
        if (await publicDownload.exists()) {
          downloadDir = publicDownload;
        } else {
          downloadDir = await getDownloadsDirectory();
        }
      } else if (!Platform.isIOS) {
        downloadDir = await getDownloadsDirectory();
      }
      // On iOS the Documents folder is what the Files app shows under AskEva.
      downloadDir ??= await getApplicationDocumentsDirectory();
      final savedWhere = Platform.isIOS ? 'Files › AskEva' : downloadDir.path;
      
      final sanitizedNumber = widget.number.replaceAll(RegExp(r'[^0-9]'), '');
      
      if (format == '.TXT') {
        final file = File("${downloadDir.path}/chat_$sanitizedNumber.txt");
        await file.writeAsString(history);
        _snack('Saved to $savedWhere: ${file.uri.pathSegments.last}');
        
        try {
          await OpenFilex.open(file.path);
        } catch (e) {
          debugPrint('OpenFilex failed: $e');
          try {
            final fileUri = Uri.file(file.path);
            if (await canLaunchUrl(fileUri)) {
              await launchUrl(fileUri);
            }
          } catch (_) {}
        }
      } else if (format == '.PDF') {
        final pdf = pw.Document();
        final lines = history.split('\n');
        
        pdf.addPage(
          pw.MultiPage(
            pageFormat: PdfPageFormat.a4,
            margin: const pw.EdgeInsets.all(32),
            build: (pw.Context context) {
              return [
                pw.Header(
                  level: 0,
                  child: pw.Text('Chat Export with ${widget.name}', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 16)),
                ),
                pw.SizedBox(height: 10),
                ...lines.map((line) {
                  final cleanLine = line.replaceAll(RegExp(r'[^\u0000-\uFFFF]'), '');
                  return pw.Paragraph(
                    text: cleanLine,
                    style: pw.TextStyle(fontSize: 10),
                    margin: const pw.EdgeInsets.symmetric(vertical: 2),
                  );
                }),
              ];
            },
          ),
        );
        
        final file = File("${downloadDir.path}/chat_$sanitizedNumber.pdf");
        await file.writeAsBytes(await pdf.save());
        _snack('Saved to $savedWhere: ${file.uri.pathSegments.last}');
        
        try {
          await OpenFilex.open(file.path);
        } catch (e) {
          debugPrint('OpenFilex failed: $e');
          try {
            final fileUri = Uri.file(file.path);
            if (await canLaunchUrl(fileUri)) {
              await launchUrl(fileUri);
            }
          } catch (_) {}
        }
      }
    } catch (e) {
      _snack('Failed to export: $e');
    }
  }

  void _showDownloadDialog() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: const Text('Download chat', style: TextStyle(fontWeight: FontWeight.w800)),
        content: Text(
          'Export your conversation with ${widget.name} — includes name, phone, timestamps, sender type and full message history.',
          style: AppText.poppins(size: 14, color: AppColors.ink3, height: 1.4),
        ),
        actionsPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
        actions: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              TextButton(
                onPressed: () {
                  Navigator.of(ctx).pop();
                  _handleDownload('.TXT');
                },
                child: Text('Download\n.TXT', textAlign: TextAlign.center, style: AppText.poppins(size: 15, weight: FontWeight.w800, color: const Color(0xFF757575))),
              ),
              TextButton(
                onPressed: () {
                  Navigator.of(ctx).pop();
                  _handleDownload('.PDF');
                },
                child: Text('Download\n.PDF', textAlign: TextAlign.center, style: AppText.poppins(size: 15, weight: FontWeight.w800, color: const Color(0xFF1E7036))),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _toggleBlockUser(bool block) async {
    try {
      _snack(block ? 'Blocking contact...' : 'Unblocking contact...');
      await AppScope.of(context).chat.blockUser(widget.number, block: block);
      if (mounted) {
        setState(() {
          _isBlocked = block;
          if (block) _isUnsubscribed = false;
        });
        _snack(block ? 'Contact blocked' : 'Contact unblocked');
      }
    } catch (e) {
      if (mounted) _snack('Action failed: $e');
    }
  }

  void _showBlockDialog() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: Text('Block ${widget.name}?', style: AppText.poppins(size: 16, weight: FontWeight.w800, color: AppColors.ink)),
        content: Text(
          'Blocked contacts will no longer be able to message you. You can unblock them anytime.',
          style: AppText.poppins(size: 14, color: AppColors.ink3, height: 1.4),
        ),
        actionsPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text('Cancel', style: AppText.poppins(size: 15, weight: FontWeight.w800, color: const Color(0xFF757575))),
          ),
          const SizedBox(width: 8),
          TextButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              _toggleBlockUser(true);
            },
            child: Text('Block', style: AppText.poppins(size: 15, weight: FontWeight.w800, color: const Color(0xFFD32F2F))),
          ),
        ],
      ),
    );
  }

  Widget _blockedBanner() {
    final bottomPad = MediaQuery.of(context).padding.bottom;
    return Container(
      width: double.infinity,
      color: const Color(0xFFFFF0F0),
      padding: EdgeInsets.fromLTRB(16, 12, 16, bottomPad + 12),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.block_rounded, size: 18, color: AppColors.danger),
          const SizedBox(width: 8),
          Text(
            'You blocked this contact',
            style: AppText.poppins(size: 13.5, weight: FontWeight.w700, color: AppColors.ink),
          ),
          const SizedBox(width: 14),
          GestureDetector(
            onTap: () => _toggleBlockUser(false),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              decoration: BoxDecoration(
                color: AppColors.evaGreen,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Text(
                'Unblock',
                style: AppText.poppins(size: 12.5, weight: FontWeight.w700, color: Colors.white),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _unsubscribedBanner() {
    final bottomPad = MediaQuery.of(context).padding.bottom;
    return Container(
      width: double.infinity,
      color: Colors.white,
      padding: EdgeInsets.fromLTRB(16, 14, 16, bottomPad + 14),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: Color(0xFFF0F0F0))),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.person_off_outlined, size: 19, color: Color(0xFFE53935)),
          const SizedBox(width: 8),
          Text(
            'This User Unsubscribed your Business',
            style: AppText.poppins(
              size: 13.5,
              weight: FontWeight.w600,
              color: const Color(0xFFE53935),
            ),
          ),
        ],
      ),
    );
  }

  Widget _headerMenu() {
    return PopupMenuButton<String>(
      icon: const Icon(Icons.more_vert_rounded, color: Colors.white, size: 22),
      color: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      onSelected: (v) {
        switch (v) {
          case 'mute':
          case 'unmute':
            _toggleMute();
          case 'lead':
            AppScope.of(context).leads.createLead({
              'name': widget.name,
              'mobile': widget.number,
              'status': 'New Lead',
              'isConverted': false,
            }).then((_) {
              setState(() => _isLead = true);
              _snack('Added to Leads');
            }).catchError((e) {
              _snack('$e'.replaceFirst('Exception: ', ''));
            });
          case 'labels':
            () async {
              await showConversationProfile(
                context,
                name: widget.name,
                number: widget.number,
                sessionClosed: _sessionClosed,
              );
              if (mounted) {
                await _checkMuted();
                _reload();
              }
            }();
          case 'unread':
            () async {
              try {
                final prefs = await SharedPreferences.getInstance();
                final list = prefs.getStringList('marked_unread_numbers') ?? [];
                if (!list.contains(widget.number)) {
                  list.add(widget.number);
                  await prefs.setStringList('marked_unread_numbers', list);
                  // Immediately bump the sidebar badge count
                  kUnreadChatsCount.value = kUnreadChatsCount.value + 1;
                }
                if (mounted) Navigator.of(context).pop();
              } catch (e) {
                _snack('Failed to mark as unread');
              }
            }();
          case 'export':
            _showDownloadDialog();
          case 'block':
            _showBlockDialog();
          case 'unblock':
            _toggleBlockUser(false);
        }
      },
      itemBuilder: (_) => [
        _mi(_muted ? 'unmute' : 'mute', _muted ? Icons.notifications_active_outlined : Icons.notifications_off_outlined, _muted ? 'Unmute' : 'Mute'),
        if (!_isLead)
          _mi('lead', Icons.person_add_alt_1_outlined, 'Add to Leads'),
        _mi('labels', Icons.label_outline_rounded, 'Labels'),
        _mi('unread', Icons.mail_outline_rounded, 'Mark as unread'),
        _mi('export', Icons.download_rounded, 'Download chat'),
        const PopupMenuDivider(height: 1),
        if (_isBlocked)
          _mi('unblock', Icons.check_circle_outline_rounded, 'Unblock', isDanger: false)
        else
          _mi('block', Icons.block_rounded, 'Block', isDanger: true),
      ],
    );
  }

  PopupMenuItem<String> _mi(String v, IconData icon, String label, {bool isDanger = false}) => PopupMenuItem(
        value: v,
        child: Row(
          children: [
            Icon(icon, size: 18, color: isDanger ? AppColors.danger : AppColors.ink2),
            const SizedBox(width: 12),
            Text(
              label,
              style: AppText.poppins(
                size: 13.5,
                weight: FontWeight.w600,
                color: isDanger ? AppColors.danger : AppColors.ink,
              ),
            ),
          ],
        ),
      );

  void _snack(String m) => appToast(context, m);

  // Interleave day separators + an E2E note before the first message.
  List<Widget> _withSeparators(List<MessageDto> msgs) {
    final out = <Widget>[_e2eBanner()];
    String? lastDay;
    for (final m in msgs) {
      final day = _dayKey(m.timestamp);
      if (day != lastDay) {
        out.add(_dayPill(day));
        lastDay = day;
      }
      out.add(_bubble(m));
    }
    return out;
  }

  String _dayKey(DateTime? dt) {
    if (dt == null) return 'Today';
    final d = dt.toLocal();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final that = DateTime(d.year, d.month, d.day);
    final diff = today.difference(that).inDays;
    if (diff == 0) return 'Today';
    if (diff == 1) return 'Yesterday';
    const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${d.day} ${m[d.month - 1]} ${d.year}';
  }

  Widget _dayPill(String label) => Center(
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 8),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          decoration: BoxDecoration(color: const Color(0xFFD7E7DB), borderRadius: BorderRadius.circular(8)),
          child: Text(label, style: AppText.poppins(size: 11.5, weight: FontWeight.w700, color: AppColors.ink2)),
        ),
      );

  Widget _e2eBanner() => Center(
        child: Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(color: const Color(0xFFFDF6D8), borderRadius: BorderRadius.circular(8)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.lock_rounded, size: 12, color: Color(0xFF8A7B2E)),
            const SizedBox(width: 6),
            Flexible(child: Text('Messages are end-to-end encrypted', textAlign: TextAlign.center, style: AppText.poppins(size: 11, weight: FontWeight.w600, color: const Color(0xFF8A7B2E)))),
          ]),
        ),
      );

  void _openAttachments() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => _AttachmentSheet(
        onCatalogue: () {
          Navigator.of(context).pop();
          _openCatalogue();
        },
        onPick: (type, label) {
          Navigator.of(context).pop();
          if (type == 'template') {
            _pickTemplate();
            return;
          }
          if (type == 'text') {
            _pickQuickReply();
            return;
          }
          _pickAndUploadAttachment(type, label);
        },
      ),
    );
  }

  Future<void> _pickAndUploadAttachment(String type, String label) async {
    try {
      List<int> fileBytes;
      String filename;
      String contentType;

      if (type == 'image' || type == 'video') {
        final picker = ImagePicker();
        final XFile? file = type == 'image'
            ? await picker.pickImage(source: ImageSource.gallery)
            : await picker.pickVideo(source: ImageSource.gallery);
        
        if (file == null) return;
        final sizeInBytes = await file.length();
        if (type == 'image' && sizeInBytes > 5 * 1024 * 1024) {
          _snack('Image size must be below 5MB');
          return;
        } else if (type == 'video' && sizeInBytes > 16 * 1024 * 1024) {
          _snack('Video size must be below 16MB');
          return;
        }

        fileBytes = await file.readAsBytes();
        filename = file.name;
        contentType = type == 'image' ? 'image/jpeg' : 'video/mp4';
      } else {
        final FilePickerResult? res = await FilePicker.platform.pickFiles(
          type: type == 'audio'
              ? FileType.audio
              : FileType.any,
        );

        if (res == null || res.files.isEmpty) {
          return;
        }

        final file = res.files.first;
        final sizeInBytes = file.size;

        if (type == 'audio' && sizeInBytes > 16 * 1024 * 1024) {
          _snack('Audio size must be below 16MB');
          return;
        } else if (type != 'audio' && sizeInBytes > 16 * 1024 * 1024) {
          _snack('Document size must be below 16MB');
          return;
        }

        final bytes = file.bytes;
        final path = file.path;
        
        if (bytes != null) {
          fileBytes = bytes;
        } else if (path != null) {
          fileBytes = await File(path).readAsBytes();
        } else {
          throw Exception('Could not read file data');
        }
        filename = file.name;
        contentType = file.extension != null ? 'application/${file.extension}' : 'application/octet-stream';
      }

      setState(() => _sending = true);
      _snack('Uploading $label...');

      final chat = AppScope.of(context).chat;
      final fileUrl = await chat.uploadChatFile(
        fileBytes,
        filename,
        contentType,
      );

      if (fileUrl.isEmpty) {
        throw Exception('Failed to get file URL from server');
      }

      _snack('Sending $label...');
      await chat.sendAttachment(
        widget.number,
        type,
        fileUrl,
        filename: filename,
      );

      _reload();
      _snack('$label sent successfully!');
    } catch (e) {
      _snack('Failed to send attachment: $e');
    } finally {
      setState(() => _sending = false);
    }
  }

  Future<void> _startRecording() async {
    try {
      if (!await ensureMicPermission(context, _audioRecorder)) return;

      final tempDir = await getTemporaryDirectory();
      // Matches web's recorder exactly (MediaRecorder with mimeType
      // "audio/ogg; codecs=opus", numberOfAudioChannels:1, desiredSampRate:
      // 16000) — WhatsApp's actual voice-note spec. Recording as AAC/M4A
      // and declaring it as audio/mp4 uploaded fine as a generic audio file
      // but the backend's voice-note upload path only accepts OGG/Opus,
      // which is why every mobile-recorded clip failed with "Media upload
      // error" while web-recorded ones (already OGG/Opus) went through.
      // iOS can only record Opus into CAF; both platforms' files are rebuilt
      // as proper Ogg Opus before upload (see toOggOpus).
      final ext = Platform.isIOS ? 'caf' : 'ogg';
      final path = '${tempDir.path}/audio_${DateTime.now().millisecondsSinceEpoch}.$ext';

      await _audioRecorder.start(
        const RecordConfig(encoder: AudioEncoder.opus, sampleRate: 16000, numChannels: 1),
        path: path,
      );

      setState(() {
        _recording = true;
        _recordingDuration = 0;
      });

      _recordingTimer?.cancel();
      _recordingTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (mounted && !_recordingPaused) {
          setState(() {
            _recordingDuration++;
          });
        }
      });
    } catch (e) {
      _snack('Failed to start recording: $e');
    }
  }

  Future<void> _togglePauseRecording() async {
    try {
      if (_recordingPaused) {
        await _audioRecorder.resume();
        setState(() => _recordingPaused = false);
      } else {
        await _audioRecorder.pause();
        setState(() => _recordingPaused = true);
      }
    } catch (e) {
      _snack('Pause/resume failed: $e');
    }
  }

  Future<void> _cancelRecording() async {
    try {
      _recordingTimer?.cancel();
      await _audioRecorder.stop();
      setState(() {
        _recording = false;
        _recordingPaused = false;
        _recordingDuration = 0;
      });
    } catch (e) {
      _snack('Failed to cancel recording: $e');
    }
  }

  Future<void> _stopAndSendRecording() async {
    try {
      _recordingTimer?.cancel();
      final path = await _audioRecorder.stop();
      setState(() {
        _recording = false;
        _recordingPaused = false;
      });

      if (path == null) {
        _snack('Recording failed');
        return;
      }

      final file = File(path);
      if (!await file.exists()) {
        _snack('Recording file not found');
        return;
      }

      final sizeInBytes = await file.length();
      if (sizeInBytes > 16 * 1024 * 1024) {
        _snack('Audio size must be below 16MB');
        return;
      }

      final bytes = toOggOpus(await file.readAsBytes());
      final filename = path.split('/').last.replaceFirst(RegExp(r'\.\w+$'), '.ogg');

      setState(() => _sending = true);
      _snack('Uploading voice note...');

      final chat = AppScope.of(context).chat;
      final fileUrl = await chat.uploadChatFile(
        bytes,
        filename,
        'audio/ogg; codecs=opus',
      );

      if (fileUrl.isEmpty) {
        throw Exception('Failed to upload audio file');
      }

      _snack('Sending voice note...');
      await chat.sendAttachment(
        widget.number,
        'audio',
        fileUrl,
        filename: filename,
      );

      _reload();
      _snack('Voice note sent successfully!');
    } catch (e) {
      _snack('Failed to send recording: $e');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _captureAndSendCameraPhoto() async {
    try {
      final ImagePicker picker = ImagePicker();
      final XFile? photo = await picker.pickImage(source: ImageSource.camera);
      if (photo == null) return;
      
      final sizeInBytes = await photo.length();
      if (sizeInBytes > 5 * 1024 * 1024) {
        _snack('Image size must be below 5MB');
        return;
      }

      final bytes = await photo.readAsBytes();
      
      setState(() => _sending = true);
      _snack('Uploading photo...');

      final chat = AppScope.of(context).chat;
      final fileUrl = await chat.uploadChatFile(
        bytes,
        photo.name,
        'image/jpeg',
      );

      if (fileUrl.isEmpty) {
        throw Exception('Failed to get file URL from server');
      }

      _snack('Sending photo...');
      await chat.sendAttachment(
        widget.number,
        'image',
        fileUrl,
        filename: photo.name,
      );

      _reload();
      _snack('Photo sent successfully!');
    } catch (e) {
      _snack('Failed to capture photo: $e');
    } finally {
      setState(() => _sending = false);
    }
  }

  void _pickQuickReply() {
    final chat = AppScope.of(context).chat;
    String activeTab = 'All';

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) => StatefulBuilder(
        builder: (context, setSheetState) {
          return Container(
            decoration: const BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
            padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(sheetCtx).padding.bottom + 20),
            constraints: BoxConstraints(maxHeight: MediaQuery.of(sheetCtx).size.height * 0.7),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(child: Container(width: 42, height: 5, decoration: BoxDecoration(color: AppColors.surface3, borderRadius: BorderRadius.circular(3)))),
                const SizedBox(height: 16),
                Text('Quick replies', style: AppText.poppins(size: 17, weight: FontWeight.w800, color: AppColors.ink)),
                Text('Tap to send instantly', style: AppText.poppins(size: 12, weight: FontWeight.w500, color: AppColors.ink3)),
                const SizedBox(height: 14),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: ['All', 'Text', 'Image', 'File', 'Video'].map((tab) {
                      final isSel = activeTab == tab;
                      return Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Text(tab),
                          selected: isSel,
                          onSelected: (_) {
                            setSheetState(() {
                              activeTab = tab;
                            });
                          },
                          labelStyle: AppText.poppins(
                            size: 13,
                            weight: isSel ? FontWeight.w700 : FontWeight.w500,
                            color: isSel ? Colors.white : AppColors.ink2,
                          ),
                          selectedColor: AppColors.evaGreen,
                          backgroundColor: const Color(0xFFF3F4F6),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                          side: BorderSide.none,
                          showCheckmark: false,
                        ),
                      );
                    }).toList(),
                  ),
                ),
                const SizedBox(height: 16),
                InkWell(
                  onTap: () async {
                    final res = await showDialog<Map<String, String>>(
                      context: context,
                      builder: (ctx) {
                        final titleCtrl = TextEditingController();
                        final msgCtrl = TextEditingController();
                        return AlertDialog(
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                          title: Text('Add quick reply', style: AppText.poppins(size: 15.5, weight: FontWeight.w800, color: AppColors.ink)),
                          content: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              TextField(
                                controller: titleCtrl,
                                decoration: const InputDecoration(labelText: 'Title (shortcut)'),
                              ),
                              const SizedBox(height: 10),
                              TextField(
                                controller: msgCtrl,
                                decoration: const InputDecoration(labelText: 'Message text'),
                              ),
                            ],
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.of(ctx).pop(),
                              child: const Text('Cancel'),
                            ),
                            TextButton(
                              onPressed: () {
                                if (titleCtrl.text.isNotEmpty && msgCtrl.text.isNotEmpty) {
                                  Navigator.of(ctx).pop({'title': titleCtrl.text, 'message': msgCtrl.text});
                                }
                              },
                              child: const Text('Add'),
                            ),
                          ],
                        );
                      },
                    );
                    if (res != null) {
                      try {
                        await chat.client.post('/chat/quick-reply', body: res);
                        _snack('Quick reply added');
                        Navigator.of(sheetCtx).pop();
                        _pickQuickReply();
                      } catch (e) {
                        _snack('Failed to save quick reply: $e');
                      }
                    }
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFE8FDF0),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppColors.evaGreen.withValues(alpha: 0.2)),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 32, height: 32,
                          decoration: const BoxDecoration(color: Color(0xFFFFF6ED), shape: BoxShape.circle),
                          alignment: Alignment.center,
                          child: const Icon(Icons.add_rounded, color: Color(0xFFE28A37), size: 18),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Add quick reply', style: AppText.poppins(size: 13.5, weight: FontWeight.w800, color: AppColors.ink)),
                              Text('Create one for this chat', style: AppText.poppins(size: 11.5, color: AppColors.ink3)),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Flexible(
                  child: FutureBuilder<List<Map<String, dynamic>>>(
                    future: chat.fetchQuickReplies(),
                    builder: (ctx, snap) {
                      if (snap.connectionState == ConnectionState.waiting) {
                        return const SkeletonList(itemCount: 4, avatarSize: 40, trailing: false, dividers: false);
                      }
                      var replies = snap.data ?? const [];
                      if (replies.isEmpty) {
                        replies = [
                          {'title': 'Greeting', 'message': 'Hi! 👋 Thanks for messaging us. How can I help you today?', 'type': 'text'},
                          {'title': 'One moment', 'message': 'Sure — give me a moment while I check that for you.', 'type': 'text'},
                          {'title': 'Anything else', 'message': 'Is there anything else I can help you with?', 'type': 'text'},
                          {'title': 'Thanks', 'message': 'Thank you for reaching out! Have a great day. 🙌', 'type': 'text'},
                        ];
                      }

                      final filtered = replies.where((r) {
                        if (activeTab == 'All') return true;
                        final type = (r['type'] ?? 'text').toString().toLowerCase();
                        if (activeTab == 'Text' && type == 'text') return true;
                        if (activeTab == 'Image' && type == 'image') return true;
                        if (activeTab == 'File' && (type == 'file' || type == 'document')) return true;
                        if (activeTab == 'Video' && type == 'video') return true;
                        return false;
                      }).toList();

                      if (filtered.isEmpty) {
                        return Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text(
                              'No quick replies found for "$activeTab"',
                              style: AppText.poppins(size: 13.5, weight: FontWeight.w600, color: AppColors.ink4),
                            ),
                          ),
                        );
                      }

                      return ListView.separated(
                        shrinkWrap: true,
                        itemCount: filtered.length,
                        separatorBuilder: (context, index) => const SizedBox(height: 10),
                        itemBuilder: (context, idx) {
                          final rep = filtered[idx];
                          final title = rep['title'] ?? rep['shortcut'] ?? 'Shortcut';
                          final text = rep['content'] ?? rep['message'] ?? rep['text'] ?? '';
                          return ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: Container(
                              width: 40, height: 40,
                              decoration: const BoxDecoration(color: Color(0xFFFFF6ED), shape: BoxShape.circle),
                              alignment: Alignment.center,
                              child: const Icon(Icons.schedule_rounded, color: Color(0xFFE28A37), size: 20),
                            ),
                            title: Text(title.toString(), style: AppText.poppins(size: 13.5, weight: FontWeight.w800, color: AppColors.ink)),
                            subtitle: Text(text.toString(), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.poppins(size: 12, color: AppColors.ink3)),
                            onTap: () async {
                              Navigator.of(sheetCtx).pop();
                              try {
                                setState(() => _sending = true);
                                final qType = (rep['type'] ?? 'text').toString().toLowerCase();
                                final qContent = (rep['content'] ?? rep['message'] ?? rep['text'] ?? '').toString();
                                if (qType == 'text') {
                                  await chat.sendText(widget.number, qContent);
                                } else {
                                  final link = (rep['fileUrl'] ?? rep['link'] ?? '').toString();
                                  await chat.sendAttachment(
                                    widget.number,
                                    qType,
                                    link,
                                    filename: title.toString(),
                                    caption: qContent,
                                  );
                                }
                                _reload();
                              } catch (e) {
                                _snack(e.toString());
                              } finally {
                                setState(() => _sending = false);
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
          );
        },
      ),
    );
  }

  List<String> _extractVariables(String text) {
    final List<String> vars = [];
    int start = text.indexOf('{{');
    while (start != -1) {
      final end = text.indexOf('}}', start);
      if (end == -1) break;
      final variable = text.substring(start + 2, end).trim();
      if (variable.isNotEmpty && !vars.contains(variable)) {
        vars.add(variable);
      }
      start = text.indexOf('{{', end);
    }
    return vars;
  }

  List<InlineSpan> _buildPreviewSpans(String bodyText, Map<String, String> values) {
    final List<InlineSpan> spans = [];
    int start = 0;
    final reg = RegExp(r'\{\{([^}]+)\}\}');
    final matches = reg.allMatches(bodyText);
    for (final m in matches) {
      if (m.start > start) {
        spans.add(TextSpan(
          text: bodyText.substring(start, m.start),
          style: AppText.poppins(size: 13, color: AppColors.ink),
        ));
      }
      final varName = m.group(1)!.trim();
      final userVal = values[varName] ?? '';
      spans.add(TextSpan(
        text: userVal.isNotEmpty ? userVal : '{{$varName}}',
        style: AppText.poppins(
          size: 13,
          weight: FontWeight.w700,
          color: AppColors.evaGreenDeep,
        ),
      ));
      start = m.end;
    }
    if (start < bodyText.length) {
      spans.add(TextSpan(
        text: bodyText.substring(start),
        style: AppText.poppins(size: 13, color: AppColors.ink),
      ));
    }
    return spans;
  }

  /// What the user labels a template field by: body variables as `{{name}}`,
  /// plus the button fields from [templateButtonVars].
  static String _templateVarLabel(String v) {
    if (v.startsWith('{{1}}_action_')) return 'Button link';
    if (v == 'Coupon code') return 'Coupon code';
    return '{{$v}}';
  }

  /// A template's body text, from Meta's `components` or the flat `message`.
  String _templateBodyText(Map<String, dynamic> t) {
    final comps = t['components'];
    if (comps is List) {
      for (final c in comps) {
        if (c is Map && c['type'] == 'BODY') return (c['text'] ?? '').toString();
      }
      return '';
    }
    return (t['message'] ?? t['text'] ?? '').toString();
  }

  static String _mediaKindLabel(String kind) => switch (kind) {
        'image' => 'image',
        'video' => 'video',
        _ => 'document',
      };

  /// Picks a header file for a media template and uploads it, like the web
  /// live chat's "Upload image". [onUploading] runs once a file is chosen.
  /// Returns null if the user cancelled or the file was too big.
  Future<({String url, String name})?> _uploadTemplateMedia(String kind, {required VoidCallback onUploading}) async {
    final chat = AppScope.of(context).chat;
    List<int> bytes;
    String name;
    String contentType;
    if (kind == 'image' || kind == 'video') {
      final picker = ImagePicker();
      final file = kind == 'image'
          ? await picker.pickImage(source: ImageSource.gallery)
          : await picker.pickVideo(source: ImageSource.gallery);
      if (file == null) return null;
      final size = await file.length();
      if (kind == 'image' && size > 5 * 1024 * 1024) {
        _snack('Image size must be below 5MB');
        return null;
      }
      if (kind == 'video' && size > 16 * 1024 * 1024) {
        _snack('Video size must be below 16MB');
        return null;
      }
      onUploading();
      bytes = await file.readAsBytes();
      name = file.name;
      final lower = name.toLowerCase();
      contentType = kind == 'image'
          ? (lower.endsWith('.png') ? 'image/png' : 'image/jpeg')
          : (lower.endsWith('.mov') ? 'video/quicktime' : lower.endsWith('.3gp') ? 'video/3gpp' : 'video/mp4');
    } else {
      final res = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: const ['pdf', 'doc', 'docx'], withData: true);
      if (res == null || res.files.isEmpty) return null;
      final f = res.files.first;
      if (f.size > 16 * 1024 * 1024) {
        _snack('Document size must be below 16MB');
        return null;
      }
      onUploading();
      bytes = f.bytes ?? (f.path != null ? await File(f.path!).readAsBytes() : (throw Exception('Could not read the file')));
      name = f.name;
      contentType = switch ((f.extension ?? '').toLowerCase()) {
        'pdf' => 'application/pdf',
        'doc' => 'application/msword',
        'docx' => 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
        _ => 'application/octet-stream',
      };
    }
    final url = await chat.uploadChatFile(bytes, name, contentType);
    if (url.isEmpty) throw Exception('Upload failed. Please try again.');
    return (url: url, name: name);
  }

  /// Sends template [id] to this chat. [header] is the uploaded file's URL for
  /// image/video/document templates, else the template text, as the web
  /// live chat sends it.
  Future<void> _sendChatTemplate(String id, String header, Map<String, String> vars) async {
    final chat = AppScope.of(context).chat;
    try {
      setState(() => _sending = true);
      final rawNumber = widget.number.split('@').first.replaceAll(RegExp(r'\D'), '');
      String countryCode = '91';
      String mobile = rawNumber;
      if (rawNumber.startsWith('91') && rawNumber.length == 12) {
        countryCode = '91';
        mobile = rawNumber.substring(2);
      } else if (rawNumber.startsWith('1') && rawNumber.length == 11) {
        countryCode = '1';
        mobile = rawNumber.substring(1);
      } else if (rawNumber.length == 10) {
        countryCode = '91';
        mobile = rawNumber;
      }

      final reqBody = {
        'countryCode': countryCode,
        'contactNumber': mobile,
        'mobile': mobile,
        'toNumber': rawNumber.length == 10 ? '91$mobile' : rawNumber,
        'fullMobile': rawNumber.length == 10 ? '91$mobile' : rawNumber,
        'method': 'single',
        'campaignId': 'chat-send',
        'header': header,
        'templateId': id,
        ...vars,
        if (vars['Coupon code'] != null) 'coupon_code': vars['Coupon code'],
      };

      await chat.sendTemplate(id, reqBody);

      // Persist reopened number locally
      final prefs = await SharedPreferences.getInstance();
      final reopened = prefs.getStringList('reopened_chat_numbers') ?? [];
      if (!reopened.contains(widget.number)) {
        reopened.add(widget.number);
        if (mobile.isNotEmpty && !reopened.contains(mobile)) reopened.add(mobile);
        await prefs.setStringList('reopened_chat_numbers', reopened);
      }

      if (mounted) {
        setState(() {
          _templateSent = true;
          _aiHandling = true;
          _manuallyIntervened = true;
        });
      }
      _reload();
      _snack('Template sent successfully');
    } catch (e) {
      _snack(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _pickTemplate() {
    final chat = AppScope.of(context).chat;
    String _sheetMode = 'list'; // 'list' or 'variables' (variables and/or header media)
    Map<String, dynamic>? _activeTemplate;
    Map<String, String> _variableValues = {};
    String _selectedVariable = '';
    String? mediaUrl; // uploaded header file, for image/video/document templates
    String mediaName = '';
    bool uploadingMedia = false;
    final templatesFuture = chat.fetchApprovedTemplates();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) => StatefulBuilder(
        builder: (context, setSheetState) {
          // Sit above the keyboard, no taller than the space left beside it.
          final media = MediaQuery.of(context);
          final keyboard = media.viewInsets.bottom;
          final room = media.size.height - keyboard - media.padding.top - 16;
          final active = _activeTemplate;
          final activeBody = active == null ? '' : _templateBodyText(active);
          final activeVars = active == null ? const <String>[] : {..._extractVariables(activeBody), ...templateButtonVars(active)}.toList();
          final activeMedia = active == null ? '' : templateMediaKind(active);
          final mediaLabel = _mediaKindLabel(activeMedia);
          return Container(
            margin: EdgeInsets.only(bottom: keyboard),
            decoration: const BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
            padding: EdgeInsets.fromLTRB(16, 16, 16, keyboard > 0 ? 16 : media.padding.bottom + 20),
            constraints: BoxConstraints(maxHeight: room < media.size.height * 0.8 ? room : media.size.height * 0.8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(child: Container(width: 42, height: 5, decoration: BoxDecoration(color: AppColors.surface3, borderRadius: BorderRadius.circular(3)))),
                const SizedBox(height: 16),
                if (_sheetMode == 'variables') ...[
                  Row(
                    children: [
                      GestureDetector(
                        onTap: () {
                          setSheetState(() {
                            _sheetMode = 'list';
                          });
                        },
                        child: Container(
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(color: AppColors.surface2, shape: BoxShape.circle),
                          child: const Icon(Icons.arrow_back_rounded, size: 18, color: AppColors.ink),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Text(activeVars.isEmpty ? 'Add $mediaLabel' : 'Fill variables', style: AppText.poppins(size: 16.5, weight: FontWeight.w800, color: AppColors.ink)),
                      const Spacer(),
                      GestureDetector(
                        onTap: () => Navigator.of(sheetCtx).pop(),
                        child: Container(
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(color: AppColors.surface2, shape: BoxShape.circle),
                          child: const Icon(Icons.close_rounded, size: 18, color: AppColors.ink3),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  // The form scrolls between the fixed header and the Use template
                  // button, so the field being typed in stays above the keyboard.
                  Flexible(
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: const Color(0xFFEAF9E6),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: const Color(0xFFD3F2CD)),
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 42, height: 42,
                                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10)),
                                  alignment: Alignment.center,
                                  child: Icon(
                                    switch (activeMedia) {
                                      'image' => Icons.image_outlined,
                                      'video' => Icons.videocam_outlined,
                                      'file' => Icons.insert_drive_file_outlined,
                                      _ => Icons.text_fields_rounded,
                                    },
                                    color: AppColors.evaGreenDeep,
                                    size: 20,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text((active!['name'] ?? 'template').toString(), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.poppins(size: 13.5, weight: FontWeight.w800, color: AppColors.ink)),
                                      const SizedBox(height: 2),
                                      Text(
                                        [
                                          (active['type'] ?? active['category'] ?? 'Marketing').toString(),
                                          if (activeMedia.isNotEmpty) '${mediaLabel[0].toUpperCase()}${mediaLabel.substring(1)} header',
                                          if (activeVars.isNotEmpty) '${activeVars.length} variable${activeVars.length == 1 ? '' : 's'}',
                                        ].join(' · '),
                                        style: AppText.poppins(size: 11.5, color: AppColors.ink3),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (activeMedia.isNotEmpty) ...[
                            const SizedBox(height: 16),
                            Text('Header $mediaLabel', style: AppText.poppins(size: 12, weight: FontWeight.w700, color: AppColors.ink3)),
                            const SizedBox(height: 6),
                            GestureDetector(
                              onTap: uploadingMedia
                                  ? null
                                  : () async {
                                      try {
                                        final r = await _uploadTemplateMedia(
                                          activeMedia,
                                          onUploading: () {
                                            if (context.mounted) setSheetState(() => uploadingMedia = true);
                                          },
                                        );
                                        if (r != null && context.mounted) {
                                          setSheetState(() {
                                            mediaUrl = r.url;
                                            mediaName = r.name;
                                          });
                                        }
                                      } catch (e) {
                                        _snack(e.toString().replaceFirst('Exception: ', ''));
                                      } finally {
                                        if (context.mounted) setSheetState(() => uploadingMedia = false);
                                      }
                                    },
                              child: Container(
                                width: double.infinity,
                                decoration: BoxDecoration(
                                  color: AppColors.surface2,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: mediaUrl != null ? AppColors.evaGreen200 : AppColors.line),
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (mediaUrl != null && activeMedia == 'image' && !uploadingMedia)
                                      Image.network(
                                        mediaUrl!,
                                        height: 150,
                                        width: double.infinity,
                                        fit: BoxFit.cover,
                                        errorBuilder: (_, _, _) => const SizedBox.shrink(),
                                      ),
                                    Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                                      child: uploadingMedia
                                          ? const Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.2, color: AppColors.evaGreenDeep)))
                                          : Row(
                                              mainAxisAlignment: MainAxisAlignment.center,
                                              children: [
                                                Icon(mediaUrl != null ? Icons.check_circle_rounded : Icons.upload_rounded, size: 18, color: AppColors.evaGreenDeep),
                                                const SizedBox(width: 8),
                                                Flexible(
                                                  child: Text(
                                                    mediaUrl != null ? mediaName : 'Upload $mediaLabel',
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis,
                                                    style: AppText.poppins(size: 13.5, weight: FontWeight.w700, color: AppColors.evaGreenDeep),
                                                  ),
                                                ),
                                                if (mediaUrl != null) ...[
                                                  const SizedBox(width: 10),
                                                  Text('Change', style: AppText.poppins(size: 12.5, weight: FontWeight.w600, color: AppColors.ink3)),
                                                ],
                                              ],
                                            ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                          if (activeVars.isNotEmpty) ...[
                          const SizedBox(height: 16),
                          Wrap(
                            spacing: 10,
                            runSpacing: 10,
                            children: activeVars.map((v) {
                              final isSel = _selectedVariable == v;
                              return GestureDetector(
                                onTap: () {
                                  setSheetState(() {
                                    _selectedVariable = v;
                                  });
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                  decoration: BoxDecoration(
                                    color: isSel ? const Color(0xFFEAF9E6) : Colors.transparent,
                                    borderRadius: BorderRadius.circular(18),
                                    border: Border.all(color: isSel ? AppColors.evaGreenDeep : AppColors.line, width: 1.2),
                                  ),
                                  child: Text(
                                    _templateVarLabel(v),
                                    style: AppText.poppins(
                                      size: 12.5,
                                      weight: isSel ? FontWeight.w800 : FontWeight.w600,
                                      color: isSel ? AppColors.evaGreenDeep : AppColors.ink3,
                                    ),
                                  ),
                                ),
                              );
                            }).toList(),
                          ),
                          const SizedBox(height: 16),
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                decoration: BoxDecoration(
                                  color: AppColors.surface,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(color: AppColors.line),
                                ),
                                child: Row(
                                  children: [
                                    const Icon(Icons.edit_outlined, size: 14, color: AppColors.ink3),
                                    const SizedBox(width: 6),
                                    Text('Enter value', style: AppText.poppins(size: 12.5, weight: FontWeight.w600, color: AppColors.ink2)),
                                    const SizedBox(width: 4),
                                    const Icon(Icons.keyboard_arrow_down_rounded, size: 14, color: AppColors.ink3),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: TextField(
                                  key: ValueKey(_selectedVariable),
                                  controller: TextEditingController(text: _variableValues[_selectedVariable] ?? '')
                                    ..selection = TextSelection.fromPosition(TextPosition(offset: (_variableValues[_selectedVariable] ?? '').length)),
                                  onChanged: (val) {
                                    setSheetState(() {
                                      _variableValues[_selectedVariable] = val;
                                    });
                                  },
                                  style: AppText.poppins(size: 13.5, weight: FontWeight.w600, color: AppColors.ink),
                                  decoration: InputDecoration(
                                    hintText: _selectedVariable.startsWith('{{1}}_action_')
                                        ? 'End of the button link'
                                        : 'Value for ${_templateVarLabel(_selectedVariable)}',
                                    hintStyle: AppText.poppins(size: 12.5, color: AppColors.ink4),
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                    filled: true,
                                    fillColor: AppColors.surface2,
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (_selectedVariable.startsWith('{{1}}_action_')) ...[
                            const SizedBox(height: 8),
                            Builder(builder: (_) {
                              final i = int.tryParse(_selectedVariable.substring('{{1}}_action_'.length)) ?? -1;
                              final actions = active['actions'];
                              final a = actions is List && i >= 0 && i < actions.length && actions[i] is Map ? actions[i] as Map : const {};
                              final url = (a['url'] ?? '').toString();
                              final value = (_variableValues[_selectedVariable] ?? '').trim();
                              return Text(
                                'Link: ${url.replaceAll('{{1}}', value.isEmpty ? '{{1}}' : value)}',
                                style: AppText.poppins(size: 11.5, color: AppColors.ink3),
                              );
                            }),
                          ],
                          ],
                          if (activeBody.trim().isNotEmpty) ...[
                            const SizedBox(height: 16),
                            Text('Preview', style: AppText.poppins(size: 12, weight: FontWeight.w700, color: AppColors.ink3)),
                            const SizedBox(height: 6),
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: const Color(0xFFEAF9E6),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: RichText(
                                text: TextSpan(
                                  children: _buildPreviewSpans(activeBody, _variableValues),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: ElevatedButton(
                      onPressed: uploadingMedia
                          ? null
                          : () {
                              if (activeMedia.isNotEmpty && (mediaUrl ?? '').isEmpty) {
                                _snack('Upload the header $mediaLabel first');
                                return;
                              }
                              for (final v in activeVars) {
                                if ((_variableValues[v] ?? '').trim().isEmpty) {
                                  _snack('Please fill value for ${_templateVarLabel(v)}');
                                  return;
                                }
                              }

                              var finalSentence = activeBody;
                              _variableValues.forEach((variable, val) {
                                finalSentence = finalSentence.replaceAll('{{$variable}}', val);
                              });
                              final id = (active['_id'] ?? active['id'] ?? active['name'] ?? '').toString();
                              Navigator.of(sheetCtx).pop();
                              _sendChatTemplate(id, activeMedia.isNotEmpty ? mediaUrl! : finalSentence, Map.of(_variableValues));
                            },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.evaGreen,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        elevation: 0,
                      ),
                      child: Text('Use template', style: AppText.poppins(size: 14.5, weight: FontWeight.w800, color: Colors.white)),
                    ),
                  ),
                ] else ...[
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Send a template', style: AppText.poppins(size: 17, weight: FontWeight.w800, color: AppColors.ink)),
                      GestureDetector(
                        onTap: () => Navigator.of(sheetCtx).pop(),
                        child: Container(
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(color: AppColors.surface2, shape: BoxShape.circle),
                          child: const Icon(Icons.close_rounded, size: 18, color: AppColors.ink3),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    onChanged: (val) => setSheetState(() => _searchTemplateQuery = val),
                    style: AppText.poppins(size: 13.5, weight: FontWeight.w600, color: AppColors.ink),
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search_rounded, size: 18, color: AppColors.ink3),
                      hintText: 'Search templates...',
                      hintStyle: AppText.poppins(size: 12.5, color: AppColors.ink4),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      filled: true,
                      fillColor: AppColors.surface2,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.start,
                    children: [
                      _categoryTab('Marketing', setSheetState),
                      const SizedBox(width: 14),
                      _categoryTab('Utility', setSheetState),
                      const SizedBox(width: 14),
                      _categoryTab('Authentication', setSheetState),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Flexible(
                    child: FutureBuilder<List<Map<String, dynamic>>>(
                      future: templatesFuture,
                      builder: (sheetContext, snap) {
                        if (snap.connectionState == ConnectionState.waiting) {
                          return const SkeletonCards(count: 4, lines: 1, chips: false, padding: EdgeInsets.zero);
                        }
                        final allTemplates = snap.data ?? const [];

                        // Sort templates: recently added templates appear on top
                        final indexed = allTemplates.asMap().entries.toList();
                        indexed.sort((entryA, entryB) {
                          final a = entryA.value;
                          final b = entryB.value;
                          final dateA = _parseTemplateDate(a);
                          final dateB = _parseTemplateDate(b);
                          if (dateA != null && dateB != null && !dateA.isAtSameMomentAs(dateB)) {
                            return dateB.compareTo(dateA);
                          }
                          if (dateA != null && dateB == null) return -1;
                          if (dateA == null && dateB != null) return 1;

                          final idA = (a['_id'] ?? a['id'] ?? '').toString();
                          final idB = (b['_id'] ?? b['id'] ?? '').toString();
                          if (idA.length == 24 && idB.length == 24 &&
                              RegExp(r'^[0-9a-fA-F]{24}$').hasMatch(idA) &&
                              RegExp(r'^[0-9a-fA-F]{24}$').hasMatch(idB)) {
                            final cmp = idB.compareTo(idA);
                            if (cmp != 0) return cmp;
                          }

                          return entryB.key.compareTo(entryA.key);
                        });

                        final sortedTemplates = indexed.map((e) => e.value).toList();

                        final filtered = sortedTemplates.where((t) {
                          // The backend carries the WhatsApp template category
                          // ('MARKETING' / 'UTILITY' / 'AUTHENTICATION') in the
                          // 'type' field; 'category' is only a legacy fallback.
                          final cat = (t['type'] ?? t['category'] ?? 'marketing').toString().toLowerCase();
                          final name = (t['name'] ?? t['templateName'] ?? '').toString().toLowerCase();
                          final activeCat = _selectedTemplateCategory.toLowerCase();

                          final matchesCat = cat.startsWith(activeCat);
                          final matchesQuery = _searchTemplateQuery.isEmpty || name.contains(_searchTemplateQuery.toLowerCase());

                          return matchesCat && matchesQuery;
                        }).toList();

                        if (filtered.isEmpty) {
                          return Center(
                            child: Text(
                              _searchTemplateQuery.isNotEmpty ? 'No matches' : 'No templates in this category',
                              style: AppText.poppins(size: 13.5, weight: FontWeight.w600, color: AppColors.ink3),
                            ),
                          );
                        }

                        return ListView.separated(
                          shrinkWrap: true,
                          itemCount: filtered.length,
                          separatorBuilder: (context, index) => const SizedBox(height: 12),
                          itemBuilder: (context, idx) {
                            final t = filtered[idx];
                            final name = (t['name'] ?? t['templateName'] ?? 'template').toString();
                            final body = _templateBodyText(t);
                            final mediaKind = templateMediaKind(t);
                            final isCarousel = (t['subType'] ?? '').toString().toLowerCase() == 'carousel';

                            final (String type, IconData icon) = switch (mediaKind) {
                              'image' => ('Image', Icons.image_outlined),
                              'video' => ('Video', Icons.videocam_outlined),
                              'file' => ('Document', Icons.insert_drive_file_outlined),
                              _ when isCarousel => ('Carousel', Icons.view_carousel_outlined),
                              _ => ('Text', Icons.text_fields_rounded),
                            };

                            return Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: AppColors.surface,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: AppColors.line),
                              ),
                              child: Row(
                                children: [
                                  Container(
                                    width: 42, height: 42,
                                    decoration: BoxDecoration(color: AppColors.evaGreen50, borderRadius: BorderRadius.circular(10)),
                                    alignment: Alignment.center,
                                    child: Icon(icon, color: AppColors.evaGreenDeep, size: 20),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.poppins(size: 13.5, weight: FontWeight.w800, color: AppColors.ink)),
                                        const SizedBox(height: 2),
                                        Text(body, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.poppins(size: 11.5, color: AppColors.ink3)),
                                        const SizedBox(height: 4),
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                          decoration: BoxDecoration(color: AppColors.evaGreen50, borderRadius: BorderRadius.circular(6)),
                                          child: Text(type, style: AppText.poppins(size: 9.5, weight: FontWeight.w800, color: AppColors.evaGreenDeep)),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  InkWell(
                                    onTap: () {
                                      final id = (t['_id'] ?? t['id'] ?? t['name'] ?? '').toString();
                                      final vars = {..._extractVariables(body), ...templateButtonVars(t)}.toList();
                                      if (vars.isNotEmpty || mediaKind.isNotEmpty) {
                                        // Variables to fill and/or a header file to upload first.
                                        setSheetState(() {
                                          _sheetMode = 'variables';
                                          _activeTemplate = t;
                                          _variableValues = {for (var v in vars) v: ''};
                                          _selectedVariable = vars.isEmpty ? '' : vars.first;
                                          mediaUrl = null;
                                          mediaName = '';
                                        });
                                      } else {
                                        Navigator.of(sheetCtx).pop();
                                        _sendChatTemplate(id, body, const {});
                                      }
                                    },
                                    child: Container(
                                      width: 32, height: 32,
                                      decoration: const BoxDecoration(color: AppColors.evaGreen, shape: BoxShape.circle),
                                      alignment: Alignment.center,
                                      child: const Icon(Icons.arrow_forward_rounded, color: Colors.white, size: 16),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        );
                      },
                    ),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }

  DateTime? _parseTemplateDate(Map<String, dynamic> t) {
    for (final key in const ['createdAt', 'created_at', 'updatedAt', 'updated_at', 'timestamp', 'date', 'time', 'createdDate']) {
      final val = t[key];
      if (val != null) {
        if (val is DateTime) return val;
        final parsed = DateTime.tryParse(val.toString());
        if (parsed != null) return parsed;
        final numVal = int.tryParse(val.toString());
        if (numVal != null) {
          if (numVal > 1000000000000) {
            return DateTime.fromMillisecondsSinceEpoch(numVal);
          } else if (numVal > 1000000000) {
            return DateTime.fromMillisecondsSinceEpoch(numVal * 1000);
          }
        }
      }
    }
    final id = (t['_id'] ?? t['id'] ?? '').toString();
    if (id.length == 24 && RegExp(r'^[0-9a-fA-F]{24}$').hasMatch(id)) {
      try {
        final seconds = int.parse(id.substring(0, 8), radix: 16);
        return DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
      } catch (_) {}
    }
    return null;
  }

  Widget _categoryTab(String label, StateSetter setSheetState) {
    final active = _selectedTemplateCategory == label;
    return GestureDetector(
      onTap: () => setSheetState(() => _selectedTemplateCategory = label),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: AppText.poppins(size: 13.5, weight: active ? FontWeight.w800 : FontWeight.w600, color: active ? AppColors.evaGreenDeep : AppColors.ink3)),
          const SizedBox(height: 4),
          Container(
            height: 2,
            width: 24,
            color: active ? AppColors.evaGreenDeep : Colors.transparent,
          ),
        ],
      ),
    );
  }

  void _openCatalogue() {
    setState(() {
      _showCatalogue = true;
    });
  }

  Widget _defaultHeaderLogo() {
    return Center(
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.storefront_outlined, color: Colors.white, size: 22),
          const SizedBox(width: 8),
          Text(
            'AskEva',
            style: AppText.poppins(size: 16.5, weight: FontWeight.w800, color: Colors.white),
          ),
        ],
      ),
    );
  }

  void _addToDraftOrder(ProductDto p) {
    setState(() {
      ProductDto? existingKey;
      for (final k in _draftOrderProducts.keys) {
        if (k == p) {
          existingKey = k;
          break;
        }
      }
      if (existingKey != null) {
        _draftOrderProducts[existingKey] = _draftOrderProducts[existingKey]! + 1;
      } else {
        _draftOrderProducts[p] = 1;
      }
      // Keep Catalogue sheet open so they can drag/add multiple items
    });
  }

  void _updateDraftQty(ProductDto p, int delta) {
    setState(() {
      ProductDto? targetKey;
      for (final k in _draftOrderProducts.keys) {
        if (k == p) {
          targetKey = k;
          break;
        }
      }
      if (targetKey != null) {
        final newQty = _draftOrderProducts[targetKey]! + delta;
        if (newQty <= 0) {
          _draftOrderProducts.remove(targetKey);
        } else {
          _draftOrderProducts[targetKey] = newQty;
        }
      }
    });
  }

  void _clearDraftOrder() {
    setState(() {
      _draftOrderProducts.clear();
    });
  }

  Widget _topErrorCard() {
    final errText = _topError ?? '24-Hour WhatsApp Session Expired';
    final isSessionError = errText.contains('sesison') || errText.contains('session') || errText.contains('24-Hour');
    final displayText = isSessionError
        ? '24-Hour Session Expired — Please send a Template message to re-open the chat window.'
        : errText;

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE0E8F5)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.1),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: const BoxDecoration(
                  color: Color(0xFFEBF3FF),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.info_outline_rounded,
                  color: Color(0xFF0066FF),
                  size: 18,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  displayText,
                  style: AppText.poppins(
                    size: 13,
                    weight: FontWeight.w700,
                    color: AppColors.ink,
                  ),
                ),
              ),
              GestureDetector(
                onTap: () => setState(() => _topError = null),
                child: const Icon(
                  Icons.close_rounded,
                  size: 18,
                  color: AppColors.ink3,
                ),
              ),
            ],
          ),
          if (isSessionError) ...[
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              height: 38,
              child: ElevatedButton.icon(
                onPressed: () {
                  setState(() => _topError = null);
                  _pickTemplate();
                },
                icon: const Icon(Icons.cloud_upload_outlined, size: 16, color: Colors.white),
                label: Text('Send Template Message', style: AppText.poppins(size: 12.5, weight: FontWeight.w700, color: Colors.white)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.evaGreen,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  elevation: 0,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _sendDraftOrder() async {
    if (_draftOrderProducts.isEmpty) return;
    if (_sessionClosed) {
      setState(() {
        _topError = '24-Hour Session Expired — Please send a Template message to re-open the chat window.';
      });
      _pickTemplate();
      return;
    }
    try {
      setState(() => _sending = true);
      final chat = AppScope.of(context).chat;
      final commerce = AppScope.of(context).commerce;
      
      final catalogs = CommerceRepository.connectedCatalogs(await commerce.fetchCatalogs());
      final defaultCatalogId = catalogs.isNotEmpty
          ? (catalogs.first['catalogId'] ?? catalogs.first['_id'] ?? '').toString()
          : '';

      final Map<String, List<String>> productsByCatalog = {};
      _draftOrderProducts.forEach((p, qty) {
        final cId = p.catalogId.isNotEmpty ? p.catalogId : defaultCatalogId;
        if (cId.isEmpty) return;
        final pId = p.productId.isNotEmpty ? p.productId : p.id;
        productsByCatalog.putIfAbsent(cId, () => []);
        for (int i = 0; i < qty; i++) {
          productsByCatalog[cId]!.add(pId);
        }
      });

      if (productsByCatalog.isEmpty) {
        throw Exception('No active catalog connected to send this order');
      }

      final cleanNumber = widget.number.split('@').first.replaceAll(RegExp(r'[^0-9]'), '');

      for (final entry in productsByCatalog.entries) {
        await chat.sendCatalog(
          catalogId: entry.key,
          productItems: entry.value,
          userNumber: cleanNumber,
        );
      }
      
      try {
        await chat.setIntervene(cleanNumber, true);
        setState(() {
          _aiHandling = false;
          _manuallyIntervened = true;
        });
      } catch (_) {}
      
      setState(() {
        _draftOrderProducts.clear();
        _showCatalogue = false; // Auto close Catalogue sheet on send order
      });
      _reload();
      _snack('Order sent');
    } catch (e) {
      _snack(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      setState(() => _sending = false);
    }
  }

  Future<void> _sendCatalogProduct(ProductDto p) async {
    _addToDraftOrder(p);
  }

  /// A WhatsApp amount: {value, offset} is value / offset (offset 100 when
  /// missing, as the web divides order totals by 100). A bare number falls
  /// back to [_parsePrice].
  double _waAmount(dynamic amt) {
    if (amt is Map) {
      final v = amt['value'];
      final value = v is num ? v.toDouble() : double.tryParse('${v ?? ''}');
      if (value == null || value <= 0) return 0.0;
      final o = amt['offset'];
      final offset = o is num ? o.toDouble() : (double.tryParse('${o ?? ''}') ?? 100);
      return offset > 0 ? value / offset : value;
    }
    return _parsePrice(amt);
  }

  double _parsePrice(dynamic val) {
    if (val == null) return 0.0;
    final numVal = val is num ? val.toDouble() : (double.tryParse(val.toString()) ?? 0.0);
    if (numVal <= 0) return 0.0;
    // If value is in paise (e.g. >= 10000 or integer > 5000 divisible by 100), convert to Rupees:
    if (numVal >= 10000 || (numVal > 5000 && numVal % 100 == 0)) {
      return numVal / 100.0;
    }
    return numVal;
  }

  String _fmtRs(double amount) {
    if (amount <= 0) return '₹0';
    if (amount == amount.truncateToDouble()) {
      final str = amount.toInt().toString();
      if (str.length > 3) {
        final last3 = str.substring(str.length - 3);
        final otherDigits = str.substring(0, str.length - 3);
        final formattedOther = otherDigits.replaceAllMapped(
          RegExp(r'(\d)(?=(\d\d)+(?!\d))'),
          (m) => '${m[1]},',
        );
        return '₹$formattedOther,$last3';
      }
      return '₹$str';
    }
    return '₹${amount.toStringAsFixed(2)}';
  }

  /// Shared with the Catalogue sheet through the repository, so opening it
  /// right after the chat reuses this load instead of starting another.
  Future<void> _loadCatalogProducts() async {
    try {
      final commerce = AppScope.of(context).commerce;
      final cached = commerce.cachedChatCatalog;
      if (cached != null) _catalogProducts = cached.products;
      final catalog = await commerce.loadChatCatalog();
      if (mounted) setState(() => _catalogProducts = catalog.products);
    } catch (e) {
      debugPrint('[Chat] Error loading catalog products: $e');
    }
  }

  void _showOrderDetailsSheet(MessageDto m) {
    final data = m.rawJson['data'] ?? const {};
    final interactive = data['interactive'] ?? const {};
    final action = interactive['action'] ?? const {};
    final params = action['parameters'] ?? const {};
    final order = params['order'] ?? const {};
    final referenceId = (params['reference_id'] ?? m.id).toString();

    double subtotal = _waAmount(params['subtotal'] ?? order['subtotal']);

    final List<dynamic> rawItems = order['items'] ?? const [];
    final Map<String, ({String name, int qty, double price})> grouped = {};

    for (final j in rawItems) {
      final name = (j is Map ? (j['name'] ?? j['title'] ?? j['product_name'] ?? 'Product') : 'Product').toString();
      final qty = (j is Map && j['quantity'] is num) ? (j['quantity'] as num).toInt() : (int.tryParse(j?['quantity']?.toString() ?? '1') ?? 1);
      
      dynamic rawPrice;
      if (j is Map) {
        for (final k in ['unit_price', 'item_price', 'price', 'amount', 'total_price', 'value', 'cost']) {
          if (j.containsKey(k) && j[k] != null) {
            final p = _waAmount(j[k]);
            if (p > 0) {
              rawPrice = j[k];
              break;
            }
          }
        }
      }
      
      double price = _waAmount(rawPrice);

      // Always look up actual catalogue price from _catalogProducts
      final rId = (j is Map ? (j['retailer_id'] ?? j['product_retailer_id'] ?? j['productId'] ?? '') : '').toString().trim();
      final normName = name.toLowerCase().trim();

      final match = _catalogProducts.firstWhere(
        (p) {
          final pId = p.id.trim();
          final pProdId = p.productId.trim();
          final pNormName = p.name.toLowerCase().trim();

          if (rId.isNotEmpty && (pId == rId || pProdId == rId || pId.toLowerCase() == rId.toLowerCase())) {
            return true;
          }
          if (normName.isNotEmpty && pNormName.isNotEmpty) {
            if (pNormName == normName) return true;
            if (pNormName.contains(normName) || normName.contains(pNormName)) return true;
          }
          return false;
        },
        orElse: () => ProductDto(id: '', name: '', price: 0),
      );

      if (match.id.isNotEmpty && match.price > 0) {
        price = match.price;
      }

      final key = rId.isNotEmpty ? rId : normName;
      if (grouped.containsKey(key)) {
        final existing = grouped[key]!;
        grouped[key] = (
          name: existing.name.length >= name.length ? existing.name : name,
          qty: existing.qty + qty,
          price: existing.price > 0 ? existing.price : price,
        );
      } else {
        grouped[key] = (name: name, qty: qty, price: price);
      }
    }

    final items = grouped.values.toList();

    if (subtotal <= 0) {
      subtotal = items.fold(0.0, (sum, item) => sum + (item.price * item.qty));
    }

    // Auto-distribute subtotal among items if item prices are zero
    final hasZeroPrice = items.any((it) => it.price <= 0);
    if (hasZeroPrice && subtotal > 0) {
      final totalQty = items.fold<int>(0, (sum, it) => sum + it.qty);
      final avgUnit = totalQty > 0 ? (subtotal / totalQty) : 0.0;
      for (int i = 0; i < items.length; i++) {
        if (items[i].price <= 0) {
          items[i] = (name: items[i].name, qty: items[i].qty, price: avgUnit);
        }
      }
    }

    final shipping = _waAmount(params['shipping'] ?? order['shipping']);

    final discount = _waAmount(params['discount'] ?? order['discount']);
    final tax = _waAmount(params['tax'] ?? order['tax']);
    double totalAmount = _waAmount(order['total_amount'] ?? params['total_amount']);
    if (totalAmount <= 0) {
      totalAmount = subtotal + shipping + tax - discount;
    }

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        decoration: const BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
        ),
        padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(ctx).padding.bottom + 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(child: Container(width: 42, height: 5, decoration: BoxDecoration(color: AppColors.surface3, borderRadius: BorderRadius.circular(3)))),
            const SizedBox(height: 16),
            Row(
              children: [
                IconButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  icon: const Icon(Icons.arrow_back_rounded, size: 20, color: AppColors.ink2),
                ),
                const SizedBox(width: 8),
                Text('Order details', style: AppText.poppins(size: 17, weight: FontWeight.w800, color: AppColors.ink)),
              ],
            ),
            const SizedBox(height: 20),
            Center(
              child: Column(
                children: [
                  Container(
                    width: 52,
                    height: 52,
                    decoration: const BoxDecoration(color: AppColors.evaGreen, shape: BoxShape.circle),
                    child: const Icon(Icons.storefront_outlined, color: Colors.white, size: 28),
                  ),
                  const SizedBox(height: 12),
                  Text('Tunepath Technologies', style: AppText.poppins(size: 17, weight: FontWeight.w800, color: AppColors.ink)),
                  const SizedBox(height: 4),
                  Text('Order #${referenceId.substring(0, referenceId.length.clamp(0, 8))}', style: AppText.poppins(size: 13, weight: FontWeight.w600, color: AppColors.ink3)),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: const Color(0xFFE8FDF0),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.schedule_rounded, size: 14, color: AppColors.evaGreenDeep),
                        const SizedBox(width: 6),
                        Text('Awaiting payment', style: AppText.poppins(size: 12, weight: FontWeight.w800, color: AppColors.evaGreenDeep)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),
            const Divider(height: 1, color: AppColors.line),
            const SizedBox(height: 16),
            for (final it in items) ...[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(color: AppColors.evaGreen50, borderRadius: BorderRadius.circular(6)),
                    child: const Icon(Icons.shopping_bag_outlined, color: AppColors.evaGreenDeep, size: 18),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(it.name, style: AppText.poppins(size: 13.5, weight: FontWeight.w700, color: AppColors.ink)),
                        Text('Qty ${it.qty} · ${_fmtRs(it.price)}', style: AppText.poppins(size: 12, weight: FontWeight.w600, color: AppColors.ink3)),
                      ],
                    ),
                  ),
                  Text(_fmtRs(it.price * it.qty), style: AppText.poppins(size: 13.5, weight: FontWeight.w800, color: AppColors.ink)),
                ],
              ),
              const SizedBox(height: 14),
            ],
            const Divider(height: 1, color: AppColors.line),
            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Subtotal', style: AppText.poppins(size: 13, weight: FontWeight.w600, color: AppColors.ink3)),
                Text(_fmtRs(subtotal), style: AppText.poppins(size: 13, weight: FontWeight.w600, color: AppColors.ink)),
              ],
            ),
            if (shipping > 0) ...[
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('Shipping', style: AppText.poppins(size: 13, weight: FontWeight.w600, color: AppColors.ink3)),
                  Text(_fmtRs(shipping), style: AppText.poppins(size: 13, weight: FontWeight.w600, color: AppColors.ink)),
                ],
              ),
            ],
            if (tax > 0) ...[
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('Tax', style: AppText.poppins(size: 13, weight: FontWeight.w600, color: AppColors.ink3)),
                  Text(_fmtRs(tax), style: AppText.poppins(size: 13, weight: FontWeight.w600, color: AppColors.ink)),
                ],
              ),
            ],
            if (discount > 0) ...[
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('Discount', style: AppText.poppins(size: 13, weight: FontWeight.w600, color: AppColors.ink3)),
                  Text('-${_fmtRs(discount)}', style: AppText.poppins(size: 13, weight: FontWeight.w600, color: AppColors.danger)),
                ],
              ),
            ],
            const SizedBox(height: 16),
            const Divider(height: 1, color: AppColors.line),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Total', style: AppText.poppins(size: 16, weight: FontWeight.w800, color: AppColors.ink)),
                Text(_fmtRs(totalAmount), style: AppText.poppins(size: 16, weight: FontWeight.w800, color: AppColors.ink)),
              ],
            ),
            if (kInAppPayments) ...[
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                height: 50,
                child: ElevatedButton(
                  onPressed: () {
                    Navigator.of(ctx).pop();
                    _launchPayUCheckout(totalAmount);
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.evaGreen,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    elevation: 0,
                  ),
                  child: Text('Continue to pay - ${_fmtRs(totalAmount)}', style: AppText.poppins(size: 15, weight: FontWeight.w800, color: Colors.white)),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }



  Future<void> _launchPayUCheckout(double amount) async {
    try {
      final scope = AppScope.of(context);
      final html = await scope.payments.addWallet(amount);
      final opened = await openGatewayInApp(context, html, title: 'PayU Payment');
      if (mounted) {
        if (opened) {
          appToast(context, 'Payment window closed', isSuccess: true);
        } else {
          appToast(context, 'Could not open the PayU gateway. Please try again.', isError: true);
        }
      }
      final parts = widget.number.split('@');
      final digits = parts.first.replaceAll(RegExp(r'[^0-9+]'), '');
      await scope.payments.notifyPayment({
        'userNumber': digits,
        'totalAmount': amount,
        'status': 'completed',
      });
      _reload();
    } catch (e) {
      if (mounted) appToast(context, 'Failed to initiate payment: $e', isError: true);
    }
  }



  String _initials(String name) {
    final parts = name.trim().split(RegExp(r'\s+'));
    if (parts.isEmpty || parts.first.isEmpty) return '?';
    if (parts.length == 1) return parts.first.characters.first.toUpperCase();
    return (parts.first.characters.first + parts.last.characters.first).toUpperCase();
  }

  Widget _bubble(MessageDto m) {
    final t = m.type.toLowerCase();
    final data = m.rawJson['data'] ?? const {};
    final interactive = data['interactive'] ?? const {};
    final interactiveType = (interactive['type'] ?? '').toString().toLowerCase();
    final isOrderOrProduct = t.contains('order') || 
        t.contains('catalog') || 
        interactiveType == 'order' || 
        interactiveType == 'product' || 
        interactiveType == 'product_list' ||
        data['catalogId'] != null ||
        data['productItems'] != null ||
        (interactive['action'] != null && 
            (interactive['action']['product_retailer_id'] != null || 
             interactive['action']['sections'] != null ||
             interactive['action']['parameters'] != null));
             
    // Catalog templates carry product IDs too, but they aren't orders.
    final catalogKind = _catalogTemplateKind(data);
    if (catalogKind.isNotEmpty) return _catalogTemplateBubble(m, catalogKind);
    if (isOrderOrProduct) return _orderBubble(m);
    // Like the web: any message carrying a template is drawn as one (header
    // image/video/file + text), whatever its type ("marketing", "utility"…).
    if (data is Map && data['template'] is Map) return _templateBubble(m);
    if (t.contains('template') || t.contains('interactive') || t.contains('button')) return _templateBubble(m);
    if (t.contains('image') || t.contains('photo') || t == 'aiimage') return _mediaBubble(m, Icons.image_rounded, 'Photo');
    if (t.contains('video')) return _mediaBubble(m, Icons.videocam_rounded, 'Video', tall: false);
    if (t.contains('voice')) return _voiceBubble(m);
    if (t.contains('audio')) return _audioBubble(m);
    if (t.contains('document') || t.contains('file')) return _fileBubble(m, Icons.description_rounded);
    if (t.contains('location')) return _locationBubble(m);
    if (t.contains('contact')) return _contactBubble(m);
    if (t.contains('poll')) return _pollBubble(m);
    if (t.contains('payment')) return _paymentBubble(m);
    if (t.contains('feedback') || t.contains('rating')) return _feedbackBubble(m);
    if (t.contains('reminder') || t.contains('system')) return _systemBubble(m);
    return _wrap(m, _highlightText(m.text.isEmpty ? '[${m.type}]' : m.text, _searchQ, AppText.poppins(size: 14.5, weight: FontWeight.w500, color: AppColors.ink, height: 1.35), message: m));
  }

  /// Common bubble shell with timestamp + ticks, reactions trigger and picker.
  Widget _wrap(MessageDto m, Widget child, {EdgeInsets pad = const EdgeInsets.fromLTRB(11, 8, 11, 7), double maxW = 280}) {
    final bubbleContainer = GestureDetector(
      onLongPress: () {
        setState(() {
          _reactingMessageId = _reactingMessageId == m.id ? null : m.id;
        });
      },
      child: Container(
        constraints: BoxConstraints(maxWidth: maxW),
        padding: pad,
        decoration: BoxDecoration(
          color: m.outgoing ? AppColors.waBubbleOut : AppColors.waBubbleIn,
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(10),
            topRight: const Radius.circular(10),
            bottomLeft: Radius.circular(m.outgoing ? 10 : 2),
            bottomRight: Radius.circular(m.outgoing ? 2 : 10),
          ),
          boxShadow: const [BoxShadow(color: Color(0x14000000), blurRadius: 1, offset: Offset(0, 1))],
        ),
        child: IntrinsicWidth(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              child,
              const SizedBox(height: 3),
              Align(
                alignment: Alignment.bottomRight,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Text(
                      _fmt(m.timestamp, m.rawJson),
                      style: AppText.poppins(size: 10.5, weight: FontWeight.w500, color: AppColors.ink4),
                    ),
                    if (m.outgoing) ...[
                      const SizedBox(width: 3),
                      _tick(m),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );

    return _wrapWithReactions(m, bubbleContainer);
  }

  Widget _buildReactionPickerBar(MessageDto m) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: AppColors.line),
        boxShadow: const [
          BoxShadow(
            color: Color(0x24000000),
            blurRadius: 10,
            offset: Offset(0, 3),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final emoji in _quickReactions) ...[
            GestureDetector(
              onTap: () => _toggleReaction(m, emoji),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: m.reactions.contains(emoji) ? AppColors.evaGreen50 : Colors.transparent,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  emoji,
                  style: const TextStyle(fontSize: 20),
                ),
              ),
            ),
            const SizedBox(width: 4),
          ],
          GestureDetector(
            onTap: () => _showAllReactionsSheet(m),
            child: Container(
              width: 26,
              height: 26,
              alignment: Alignment.center,
              decoration: const BoxDecoration(
                color: AppColors.surface2,
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.add, size: 16, color: AppColors.ink2),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildReactionBadge(MessageDto m) {
    if (m.reactions.isEmpty) return const SizedBox.shrink();
    final Map<String, int> counts = {};
    for (final r in m.reactions) {
      counts[r] = (counts[r] ?? 0) + 1;
    }

    return GestureDetector(
      onTap: () {
        setState(() {
          _reactingMessageId = _reactingMessageId == m.id ? null : m.id;
        });
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.line),
          boxShadow: const [
            BoxShadow(
              color: Color(0x12000000),
              blurRadius: 3,
              offset: Offset(0, 1),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final entry in counts.entries) ...[
              Text(entry.key, style: const TextStyle(fontSize: 13)),
              if (entry.value > 1) ...[
                const SizedBox(width: 2),
                Text(
                  '${entry.value}',
                  style: AppText.poppins(size: 10, weight: FontWeight.w700, color: AppColors.ink3),
                ),
              ],
              const SizedBox(width: 2),
            ],
          ],
        ),
      ),
    );
  }

  void _toggleReaction(MessageDto m, String emoji) async {
    setState(() {
      _reactingMessageId = null;
      final current = List<String>.from(m.reactions);
      if (current.contains(emoji)) {
        current.remove(emoji);
      } else {
        current.add(emoji);
      }
      final updated = m.copyWith(reactions: current);
      _messages = _messages.map((msg) => msg.id == m.id ? updated : msg).toList();
      final extraIdx = _extra.indexWhere((msg) => msg.id == m.id);
      if (extraIdx != -1) {
        _extra[extraIdx] = updated;
      }
    });

    try {
      final chatRepo = AppScope.of(context).chat;
      await chatRepo.sendReaction(
        toNumber: widget.number,
        messageId: m.id,
        emoji: emoji,
      );
    } catch (e) {
      if (kDebugMode) debugPrint('[Reaction] Error sending reaction: $e');
    }
  }

  void _showAllReactionsSheet(MessageDto m) {
    setState(() => _reactingMessageId = null);
    const extraEmojis = [
      '👍', '😄', '❤️', '😂', '😮', '😢', '🙏',
      '👏', '🔥', '🎉', '😍', '💯', '✨', '💔',
      '🤔', '🤝', '😎', '🥳', '🚀', '💡', '✅',
      '👀', '🙌', '🤩', '💪', '💐', '🎂', '☕',
    ];
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppColors.line,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'React to message',
                  style: AppText.poppins(size: 15, weight: FontWeight.w700, color: AppColors.ink),
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 14,
                  runSpacing: 14,
                  children: [
                    for (final e in extraEmojis)
                      GestureDetector(
                        onTap: () {
                          Navigator.pop(ctx);
                          _toggleReaction(m, e);
                        },
                        child: Container(
                          width: 44,
                          height: 44,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: m.reactions.contains(e) ? AppColors.evaGreen50 : AppColors.surface,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: m.reactions.contains(e) ? AppColors.evaGreen : AppColors.line,
                            ),
                          ),
                          child: Text(e, style: const TextStyle(fontSize: 22)),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Matches WhatsApp: the reaction picker only appears when the bubble is
  /// long-pressed, instead of a persistent smiley icon sitting next to every
  /// message all the time.
  Widget _wrapWithReactions(MessageDto m, Widget bubbleWidget) {
    final isReacting = _reactingMessageId == m.id;
    return Align(
      alignment: m.outgoing ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        child: Column(
          crossAxisAlignment: m.outgoing ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isReacting)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: _buildReactionPickerBar(m),
              ),
            GestureDetector(
              onLongPress: () {
                setState(() {
                  _reactingMessageId = isReacting ? null : m.id;
                });
              },
              child: bubbleWidget,
            ),
            if (m.reactions.isNotEmpty)
              Padding(
                padding: EdgeInsets.only(
                  top: 2,
                  right: m.outgoing ? 4 : 0,
                  left: m.outgoing ? 0 : 4,
                ),
                child: _buildReactionBadge(m),
              ),
          ],
        ),
      ),
    );
  }

  OverlayEntry? _failedMessageOverlay;

  bool _isFailedMessage(MessageDto m) {
    final s = m.status.toLowerCase().trim();
    if (s == 'failed' || s == 'error' || s == 'undelivered') return true;
    final rStatus = (m.rawJson['status'] ?? m.rawJson['deliveryStatus'] ?? m.rawJson['messageStatus'])?.toString().toLowerCase().trim();
    if (rStatus == 'failed' || rStatus == 'error' || rStatus == 'undelivered') return true;
    if (m.rawJson['failed'] == true) return true;
    final err = m.rawJson['error'] ?? m.rawJson['errors'];
    if (err != null && err != false && err != '' && err != const {}) return true;
    return false;
  }

  /// Extracts the exact failure tag text, mirroring web logic:
  /// `r?.status === "failed" ? r?.error?.title || "This message failed to deliver" : ""`
  /// Handles WhatsApp / Meta error codes (131047: "Re-engagement message", 131026: "Message undeliverable").
  String _getFailedMessageReason(MessageDto m) {
    final j = m.rawJson;

    // 1. Check nested error object (e.g. Meta Cloud API error or webhook payload)
    final err = j['error'] ?? j['errors'];
    if (err is Map) {
      final title = err['title']?.toString().trim();
      if (title != null && title.isNotEmpty) return title;

      final code = err['code']?.toString().trim();
      if (code == '131047') return 'Re-engagement message';
      if (code == '131026') return 'Message undeliverable';

      final msg = err['message']?.toString().trim() ?? '';
      if (msg.toLowerCase().contains('re-engagement') || msg.contains('131047')) {
        return 'Re-engagement message';
      }
      if (msg.toLowerCase().contains('undeliverable') || msg.contains('131026')) {
        return 'Message undeliverable';
      }

      final details = err['details']?.toString().trim();
      if (details != null && details.isNotEmpty) return details;

      final errData = err['error_data'];
      if (errData is Map) {
        final d = errData['details']?.toString().trim();
        if (d != null && d.isNotEmpty) {
          if (d.toLowerCase().contains('24 hours') || d.toLowerCase().contains('re-engagement')) {
            return 'Re-engagement message';
          }
          return d;
        }
      }

      if (msg.isNotEmpty) {
        return msg.replaceFirst(RegExp(r'^\(#\d+\)\s*'), '').trim();
      }
    } else if (err is List && err.isNotEmpty) {
      final first = err.first;
      if (first is Map) {
        final title = first['title']?.toString().trim();
        if (title != null && title.isNotEmpty) return title;
        final code = first['code']?.toString().trim();
        if (code == '131047') return 'Re-engagement message';
        if (code == '131026') return 'Message undeliverable';
        final msg = first['message']?.toString().trim() ?? '';
        if (msg.toLowerCase().contains('re-engagement') || msg.contains('131047')) {
          return 'Re-engagement message';
        }
        if (msg.toLowerCase().contains('undeliverable') || msg.contains('131026')) {
          return 'Message undeliverable';
        }
        if (msg.isNotEmpty) {
          return msg.replaceFirst(RegExp(r'^\(#\d+\)\s*'), '').trim();
        }
      } else if (first is String && first.trim().isNotEmpty) {
        return first.trim();
      }
    } else if (err is String && err.trim().isNotEmpty) {
      final str = err.trim();
      if (str.toLowerCase().contains('re-engagement') || str.contains('131047')) {
        return 'Re-engagement message';
      }
      if (str.toLowerCase().contains('undeliverable') || str.contains('131026')) {
        return 'Message undeliverable';
      }
      return str.replaceFirst(RegExp(r'^\(#\d+\)\s*'), '').trim();
    }

    // 2. Direct top-level fields on message JSON
    final topTitle = (j['errorTitle'] ?? j['title'] ?? j['failureReason'])?.toString().trim();
    if (topTitle != null && topTitle.isNotEmpty) return topTitle;

    final topCode = j['errorCode']?.toString().trim();
    if (topCode == '131047') return 'Re-engagement message';
    if (topCode == '131026') return 'Message undeliverable';

    final topMsg = (j['errorMessage'] ?? j['reason'])?.toString().trim() ?? '';
    if (topMsg.toLowerCase().contains('re-engagement') || topMsg.contains('131047')) {
      return 'Re-engagement message';
    }
    if (topMsg.toLowerCase().contains('undeliverable') || topMsg.contains('131026')) {
      return 'Message undeliverable';
    }
    if (topMsg.isNotEmpty) {
      return topMsg.replaceFirst(RegExp(r'^\(#\d+\)\s*'), '').trim();
    }

    return 'Message undeliverable';
  }

  void _showFailedMessageOverlay(BuildContext iconContext, String reason) {
    _failedMessageOverlay?.remove();
    _failedMessageOverlay = null;

    final RenderBox? box = iconContext.findRenderObject() as RenderBox?;
    if (box == null || !mounted) return;
    final offset = box.localToGlobal(Offset.zero);
    final size = box.size;
    final overlay = Overlay.of(context);
    final mediaQuery = MediaQuery.of(context);
    final screenWidth = mediaQuery.size.width;
    final screenHeight = mediaQuery.size.height;

    final iconCenterX = offset.dx + size.width / 2;
    const arrowWidth = 10.0;
    const arrowMarginFromRight = 14.0;
    final tooltipRight = screenWidth - (iconCenterX + arrowMarginFromRight + arrowWidth / 2);
    final clampedRight = tooltipRight.clamp(12.0, screenWidth - 100.0);
    final actualArrowRight = (screenWidth - clampedRight) - iconCenterX - (arrowWidth / 2);

    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (ctx) => Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: () {
                entry.remove();
                if (_failedMessageOverlay == entry) _failedMessageOverlay = null;
              },
            ),
          ),
          Positioned(
            right: clampedRight,
            bottom: (screenHeight - offset.dy + 3.0).clamp(12.0, screenHeight - 60.0),
            child: Material(
              color: Colors.transparent,
              child: _WebTooltipCard(
                text: reason,
                arrowXFromRight: actualArrowRight.clamp(6.0, 160.0),
              ),
            ),
          ),
        ],
      ),
    );

    _failedMessageOverlay = entry;
    overlay.insert(entry);
  }

  /// 5-state delivery ticks: sending / sent / delivered / read / failed.
  /// Shows web-identical circular exclamation badge for failed messages with Ant Design style tooltip tag.
  Widget _tick(MessageDto m) {
    if (_isFailedMessage(m)) {
      final reason = _getFailedMessageReason(m);
      return Tooltip(
        message: reason,
        preferBelow: false,
        verticalOffset: 10,
        textStyle: AppText.poppins(size: 12.5, color: Colors.white, weight: FontWeight.w500),
        decoration: BoxDecoration(
          color: const Color(0xFF262626),
          borderRadius: BorderRadius.circular(4),
          boxShadow: const [
            BoxShadow(
              color: Color(0x33000000),
              blurRadius: 6,
              offset: Offset(0, 2),
            ),
          ],
        ),
        child: Builder(
          builder: (ctx) => GestureDetector(
            onTap: () => _showFailedMessageOverlay(ctx, reason),
            child: Container(
              margin: const EdgeInsets.only(left: 3),
              width: 15,
              height: 15,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x24000000),
                    blurRadius: 1.5,
                    offset: Offset(0, 0.5),
                  ),
                ],
                border: Border.all(color: const Color(0xFFE0E0E0), width: 0.5),
              ),
              child: const Text(
                '!',
                style: TextStyle(
                  color: Color(0xFFE53935),
                  fontSize: 10.5,
                  fontWeight: FontWeight.w900,
                  height: 1.0,
                ),
              ),
            ),
          ),
        ),
      );
    }

    switch (m.status.toLowerCase().trim()) {
      case 'sending':
      case 'pending':
        return const Icon(Icons.schedule_rounded, size: 13, color: AppColors.ink4);
      case 'read':
        return const Icon(Icons.done_all_rounded, size: 15, color: AppColors.waTickBlue);
      case 'delivered':
        return const Icon(Icons.done_all_rounded, size: 15, color: AppColors.ink4);
      default: // sent
        return const Icon(Icons.done_rounded, size: 15, color: AppColors.ink4);
    }
  }

  String _getMediaUrl(MessageDto m) {
    final data = m.rawJson['data'];
    if (data is Map) {
      final type = m.type.toLowerCase();
      final typeObj = data[type];
      if (typeObj is Map && typeObj['link'] != null) {
        return typeObj['link'].toString();
      }
      if (data['link'] != null) {
        return data['link'].toString();
      }
      for (final key in ['image', 'video', 'document', 'audio', 'voice', 'file']) {
        final val = data[key];
        if (val is Map && val['link'] != null) {
          return val['link'].toString();
        }
      }
    }
    if (m.rawJson['link'] != null) {
      return m.rawJson['link'].toString();
    }
    if (m.rawJson['fileUrl'] != null) {
      return m.rawJson['fileUrl'].toString();
    }
    return '';
  }

  String _getFileName(MessageDto m) {
    final data = m.rawJson['data'];
    if (data is Map) {
      final type = m.type.toLowerCase();
      final typeObj = data[type];
      if (typeObj is Map && typeObj['filename'] != null) {
        return typeObj['filename'].toString();
      }
      if (data['filename'] != null) {
        return data['filename'].toString();
      }
    }
    if (m.rawJson['filename'] != null) {
      return m.rawJson['filename'].toString();
    }
    final url = _getMediaUrl(m);
    if (url.isNotEmpty) {
      final uri = Uri.tryParse(url);
      if (uri != null && uri.pathSegments.isNotEmpty) {
        final decoded = Uri.decodeComponent(uri.pathSegments.last);
        final index = decoded.indexOf('Z-');
        if (index != -1 && index + 2 < decoded.length) {
          return decoded.substring(index + 2);
        }
        return decoded;
      }
    }
    return '';
  }

  String _getFileMeta(MessageDto m, String url) {
    String ext = 'Document';
    if (url.isNotEmpty) {
      final parts = url.split('.');
      if (parts.length > 1) {
        ext = parts.last.split('?').first.toUpperCase();
      }
    }
    return '$ext · Tap to view';
  }

  Widget _mediaBubble(MessageDto m, IconData icon, String label, {bool tall = true}) {
    final url = _getMediaUrl(m);
    final hasUrl = url.isNotEmpty;
    final isVideo = m.type.toLowerCase().contains('video');

    return _wrap(
      m,
      pad: const EdgeInsets.all(4),
      GestureDetector(
        onTap: () => openMedia(context, url, kind: isVideo ? MediaKind.video : MediaKind.image, fileName: _getFileName(m)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Container(
                width: 220,
                height: tall ? 180 : 130,
                color: AppColors.surface3,
                child: hasUrl
                    ? (isVideo
                        ? Stack(
                            fit: StackFit.expand,
                            children: [
                              Container(color: Colors.black87),
                              Center(
                                child: Container(
                                  width: 48,
                                  height: 48,
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.9),
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(
                                    Icons.play_arrow_rounded,
                                    color: AppColors.waHeader,
                                    size: 32,
                                  ),
                                ),
                              ),
                              Positioned(
                                bottom: 8,
                                left: 8,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.6),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(Icons.videocam_rounded, color: Colors.white, size: 12),
                                      const SizedBox(width: 4),
                                      Text(
                                        'Video',
                                        style: AppText.poppins(size: 10, weight: FontWeight.w600, color: Colors.white),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          )
                        : Image.network(
                            url,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => Center(child: Icon(icon, size: 40, color: AppColors.ink4)),
                          ))
                    : Center(child: Icon(icon, size: 40, color: AppColors.ink4)),
              ),
            ),
            if (m.text.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(7, 6, 7, 0),
                child: _highlightText(
                  m.text,
                  _searchQ,
                  AppText.poppins(size: 14, weight: FontWeight.w500, color: AppColors.ink),
                  message: m,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _voiceBubble(MessageDto m) {
    return _wrap(
      m,
      Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 34, height: 34, alignment: Alignment.center, decoration: const BoxDecoration(color: AppColors.evaGreen, shape: BoxShape.circle), child: const Icon(Icons.play_arrow_rounded, size: 22, color: Colors.white)),
        const SizedBox(width: 8),
        SizedBox(width: 120, child: Row(children: List.generate(22, (i) => Expanded(child: Container(height: (i % 4 + 1) * 5.0, margin: const EdgeInsets.symmetric(horizontal: 0.6), decoration: BoxDecoration(color: AppColors.evaGreenDeep.withValues(alpha: 0.5), borderRadius: BorderRadius.circular(2))))))),
        const SizedBox(width: 8),
        Text('0:14', style: AppText.poppins(size: 11.5, weight: FontWeight.w600, color: AppColors.ink3)),
      ]),
    );
  }

  /// Inline voice-note playback (play/pause + progress), instead of handing
  /// the audio off to an external app via url_launcher — many devices have
  /// no default handler registered for a bare media URL, which is why audio
  /// messages previously looked "not supported" (tap did nothing useful).
  Widget _audioBubble(MessageDto m) {
    final url = _getMediaUrl(m);
    return _wrap(
      m,
      pad: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
      maxW: 300,
      _VoiceMessagePlayer(url: url),
    );
  }

  Widget _fileBubble(MessageDto m, IconData icon) {
    final url = _getMediaUrl(m);
    var name = _getFileName(m);
    if (name.isEmpty) {
      name = m.text.isNotEmpty ? m.text : 'Document';
    }
    final meta = _getFileMeta(m, url);

    return _wrap(
      m,
      GestureDetector(
        onTap: () => openMedia(context, url, kind: MediaKind.document, fileName: name),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 40,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: AppColors.surface3, borderRadius: BorderRadius.circular(9)),
              child: Icon(icon, size: 20, color: AppColors.evaGreenDeep),
            ),
            const SizedBox(width: 10),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 170),
                  child: _highlightText(
                    name,
                    _searchQ,
                    AppText.poppins(size: 13.5, weight: FontWeight.w700, color: AppColors.ink),
                    message: m,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Text(
                  meta,
                  style: AppText.poppins(size: 11, weight: FontWeight.w500, color: AppColors.ink3),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _locationBubble(MessageDto m) {
    return _wrap(
      m,
      pad: const EdgeInsets.all(4),
      Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        ClipRRect(borderRadius: BorderRadius.circular(8), child: Container(width: 220, height: 120, color: const Color(0xFFDDE7DD), child: const Center(child: Icon(Icons.location_on_rounded, size: 36, color: AppColors.danger)))),
        Padding(
          padding: const EdgeInsets.fromLTRB(7, 6, 7, 0),
          child: _highlightText(
            m.text.isEmpty ? 'Shared location' : m.text,
            _searchQ,
            AppText.poppins(size: 13.5, weight: FontWeight.w600, color: AppColors.ink),
            message: m,
          ),
        ),
      ]),
    );
  }

  Widget _contactBubble(MessageDto m) {
    return _wrap(
      m,
      Row(mainAxisSize: MainAxisSize.min, children: [
        InitialsAvatar(initials: _initials(m.text.isEmpty ? 'Contact' : m.text), color: AppColors.evaGreenDark, size: 38, radius: 19),
        const SizedBox(width: 10),
        Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          _highlightText(
            m.text.isEmpty ? 'Contact card' : m.text,
            _searchQ,
            AppText.poppins(size: 13.5, weight: FontWeight.w700, color: AppColors.ink),
            message: m,
          ),
          Text('Tap to view contact', style: AppText.poppins(size: 11, weight: FontWeight.w500, color: AppColors.ink3)),
        ]),
      ]),
    );
  }

  Widget _pollBubble(MessageDto m) {
    final opts = ['Yes, interested', 'Maybe later', 'No thanks'];
    return _wrap(
      m,
      maxW: 250,
      Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        _highlightText(
          m.text.isEmpty ? 'Poll' : m.text,
          _searchQ,
          AppText.poppins(size: 14, weight: FontWeight.w800, color: AppColors.ink),
          message: m,
        ),
        const SizedBox(height: 8),
        for (var i = 0; i < opts.length; i++) ...[
          Text(opts[i], style: AppText.poppins(size: 12.5, weight: FontWeight.w600, color: AppColors.ink2)),
          const SizedBox(height: 3),
          ClipRRect(borderRadius: BorderRadius.circular(4), child: LinearProgressIndicator(value: [0.6, 0.3, 0.1][i], minHeight: 6, backgroundColor: AppColors.surface3, color: AppColors.evaGreen)),
          const SizedBox(height: 7),
        ],
      ]),
    );
  }

  Widget _paymentBubble(MessageDto m) {
    return _wrap(
      m,
      maxW: 240,
      Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Row(children: [const Icon(Icons.payments_rounded, size: 18, color: AppColors.evaGreenDeep), const SizedBox(width: 6), Text('Payment request', style: AppText.poppins(size: 13, weight: FontWeight.w800, color: AppColors.ink))]),
        const SizedBox(height: 6),
        _highlightText(
          m.text.isEmpty ? '₹ 499.00' : m.text,
          _searchQ,
          AppText.poppins(size: 18, weight: FontWeight.w800, color: AppColors.evaGreenDeep),
          message: m,
        ),
        const SizedBox(height: 8),
        Container(width: double.infinity, padding: const EdgeInsets.symmetric(vertical: 8), alignment: Alignment.center, decoration: BoxDecoration(color: AppColors.evaGreen, borderRadius: BorderRadius.circular(8)), child: Text('Pay now', style: AppText.poppins(size: 12.5, weight: FontWeight.w800, color: Colors.white))),
      ]),
    );
  }

  Widget _feedbackBubble(MessageDto m) {
    return _wrap(
      m,
      Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        _highlightText(
          m.text.isEmpty ? 'How was your experience?' : m.text,
          _searchQ,
          AppText.poppins(size: 13.5, weight: FontWeight.w600, color: AppColors.ink),
          message: m,
        ),
        const SizedBox(height: 6),
        Row(mainAxisSize: MainAxisSize.min, children: [for (var i = 0; i < 5; i++) Icon(i < 4 ? Icons.star_rounded : Icons.star_border_rounded, size: 20, color: AppColors.warning)]),
      ]),
    );
  }

  Widget _systemBubble(MessageDto m) => Center(
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 6),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(color: const Color(0xFFE8F0E8), borderRadius: BorderRadius.circular(8)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [const Icon(Icons.alarm_rounded, size: 13, color: AppColors.ink3), const SizedBox(width: 6), Flexible(child: _highlightText(m.text.isEmpty ? 'Reminder' : m.text, _searchQ, AppText.poppins(size: 11.5, weight: FontWeight.w600, color: AppColors.ink2), message: m))]),
        ),
      );

  String _findRetailerId(dynamic json) {
    if (json is Map) {
      if (json.containsKey('product_retailer_id') && json['product_retailer_id'] != null) {
        return json['product_retailer_id'].toString();
      }
      if (json.containsKey('retailer_id') && json['retailer_id'] != null) {
        return json['retailer_id'].toString();
      }
      if (json.containsKey('productId') && json['productId'] != null) {
        return json['productId'].toString();
      }
      for (final val in json.values) {
        final found = _findRetailerId(val);
        if (found.isNotEmpty) return found;
      }
    } else if (json is List) {
      for (final val in json) {
        final found = _findRetailerId(val);
        if (found.isNotEmpty) return found;
      }
    }
    return '';
  }

  ProductDto? _findProductInJson(dynamic json) {
    if (json is Map) {
      for (final entry in json.entries) {
        final key = entry.key.toString().toLowerCase();
        final val = entry.value;
        if (key == 'name' || key == 'title' || key == 'productname' || key == 'item_name') {
          final valStr = val.toString().trim();
          if (valStr.isNotEmpty && valStr.toLowerCase() != 'null') {
            final match = _catalogProducts.firstWhere(
              (p) => p.name.toLowerCase().trim() == valStr.toLowerCase() ||
                     p.id.toLowerCase() == valStr.toLowerCase() ||
                     p.productId.toLowerCase() == valStr.toLowerCase(),
              orElse: () => ProductDto(id: '', name: '', price: 0),
            );
            if (match.id.isNotEmpty) return match;
            return ProductDto(id: '', name: valStr, price: 0);
          }
        }
        final found = _findProductInJson(val);
        if (found != null) return found;
      }
    } else if (json is List) {
      for (final val in json) {
        final found = _findProductInJson(val);
        if (found != null) return found;
      }
    }
    return null;
  }

  /// The web's picture for an order whose item has no image.
  static const _kOrderDefaultImage =
      'https://askeva.blr1.cdn.digitaloceanspaces.com/askevaio/image/66d2cf50e8402b17f737d011-2025-04-25T09:21:01.361Z-payment.png';

  /// Interactive order card (WhatsApp "Review and pay" message).
  Widget _orderBubble(MessageDto m) {
    final data = m.rawJson['data'] ?? const {};
    final interactive = data['interactive'] ?? const {};
    final action = interactive['action'] ?? const {};
    final params = action['parameters'] ?? const {};
    final order = params['order'] ?? const {};
    // An order_details message (e.g. placed via the chatbot) carries the
    // order itself; the web card reads everything from it.
    final isOrderDetails = order is Map && order.isNotEmpty;
    final List<dynamic> rawItems = order['items'] is List ? order['items'] as List : const [];

    // Total Amount:
    double totalAmount = _waAmount(order['total_amount'] ?? params['total_amount']);
    if (totalAmount <= 0 && rawItems.isNotEmpty) {
      for (final it in rawItems) {
        if (it is Map) {
          final p = _waAmount(it['amount'] ?? it['item_price'] ?? it['price']);
          final q = it['quantity'] is num ? (it['quantity'] as num).toInt() : (int.tryParse(it['quantity'].toString()) ?? 1);
          totalAmount += p * q;
        }
      }
    }

    final String retailerId = (rawItems.isNotEmpty
        ? (rawItems.first['retailer_id'] ?? rawItems.first['product_retailer_id'] ?? '')
        : (action['product_retailer_id'] ?? '')).toString();

    String name = '';
    String imgUrl = '';

    if (rawItems.isNotEmpty && rawItems.first is Map) {
      final firstItem = rawItems.first as Map;
      final itemName = (firstItem['name'] ?? firstItem['title'] ?? firstItem['item_name'] ?? '').toString().trim();
      if (itemName.isNotEmpty) {
        name = itemName;
      }
      // Like the web: the first item's own image (items[0].image.link).
      imgUrl = orderItemImage(firstItem);
    }

    final scannedId = _findRetailerId(m.rawJson);
    final lookupId = scannedId.isNotEmpty ? scannedId : retailerId;

    // Product messages carry no order or image, so the product is looked up
    // in the catalog. An order never is: the web shows its default picture
    // rather than guess.
    if (!isOrderDetails && lookupId.isNotEmpty) {
      final p = _catalogProducts.firstWhere(
        (prod) => prod.id == lookupId || 
                  prod.productId == lookupId || 
                  prod.id.toLowerCase() == lookupId.toLowerCase() ||
                  prod.productId.toLowerCase() == lookupId.toLowerCase() ||
                  prod.name.toLowerCase() == lookupId.toLowerCase(),
        orElse: () => ProductDto(id: '', name: '', price: 0),
      );
      if (p.id.isNotEmpty) {
        if (name.isEmpty) name = p.name;
        if (imgUrl.isEmpty) imgUrl = p.image;
      }
    }
    
    if (!isOrderDetails && (name.isEmpty || imgUrl.isEmpty)) {
      final matchedProd = _findProductInJson(m.rawJson);
      if (matchedProd != null) {
        if (name.isEmpty && matchedProd.name.isNotEmpty) name = matchedProd.name;
        if (imgUrl.isEmpty && matchedProd.image.isNotEmpty) imgUrl = matchedProd.image;
      }
    }
    if (isOrderDetails && imgUrl.isEmpty) imgUrl = _kOrderDefaultImage;

    if (name.isEmpty) {
      final headerText = (interactive['header']?['text'] ?? interactive['body']?['text'] ?? '').toString().trim();
      if (headerText.isNotEmpty) {
        name = headerText;
      } else if (m.text.isNotEmpty) {
        name = m.text;
      } else {
        // Never the catalog's first product: that names something the
        // customer didn't order.
        name = 'Catalog Product';
      }
    }
    
    int totalQty = 0;
    if (rawItems.isNotEmpty) {
      for (final it in rawItems) {
        if (it is Map) {
          final q = it['quantity'] is num ? (it['quantity'] as num).toInt() : (int.tryParse(it['quantity']?.toString() ?? '1') ?? 1);
          totalQty += q;
        } else {
          totalQty += 1;
        }
      }
    } else {
      totalQty = 1;
    }

    final distinctCount = rawItems.length;
    // An order reads like the web card: "<first item>, etc" and the number
    // of products. Other product messages keep the quantity wording.
    final String itemsText;
    final String titleText;
    if (isOrderDetails && distinctCount > 0) {
      itemsText = distinctCount == 1 ? '1 item' : '$distinctCount items';
      titleText = distinctCount > 1 ? '$name, etc' : name;
    } else {
      itemsText = totalQty == 1 ? '1 item' : '$totalQty items';
      titleText = distinctCount > 1 ? '$name +${distinctCount - 1} more' : (totalQty > 1 ? '$name (Qty $totalQty)' : name);
    }
    final referenceId = (params['reference_id'] ?? '').toString().trim();
    final orderLabel = referenceId.isNotEmpty
        ? referenceId
        : (m.id.isEmpty ? 'DETAILS' : m.id.substring(0, m.id.length.clamp(0, 6)).toUpperCase());

    final bubbleContainer = GestureDetector(
      onLongPress: () {
        setState(() {
          _reactingMessageId = _reactingMessageId == m.id ? null : m.id;
        });
      },
      child: Container(
        constraints: const BoxConstraints(maxWidth: 250),
        decoration: BoxDecoration(
          color: m.outgoing ? AppColors.waBubbleOut : AppColors.waBubbleIn,
          borderRadius: BorderRadius.circular(10),
          boxShadow: const [BoxShadow(color: Color(0x14000000), blurRadius: 1, offset: Offset(0, 1))],
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (imgUrl.isEmpty)
              Container(height: 120, width: double.infinity, color: AppColors.evaGreen, child: _defaultHeaderLogo())
            else
              // The whole picture, as on the web, up to a sensible height.
              GestureDetector(
                onTap: () => openMedia(context, imgUrl, kind: MediaKind.image, fileName: name),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 280),
                  child: Image.network(
                    imgUrl,
                    width: double.infinity,
                    fit: BoxFit.cover,
                    loadingBuilder: (_, child, progress) => progress == null
                        ? child
                        : const SizedBox(height: 180, child: SkeletonView(children: [SkeletonBox(height: 180, radius: 0)])),
                    errorBuilder: (_, _, _) => Container(height: 120, color: AppColors.evaGreen, child: _defaultHeaderLogo()),
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('ORDER #$orderLabel',
                      style: AppText.poppins(size: 9.5, weight: FontWeight.w700, color: AppColors.ink4, letterSpacing: 0.5)),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: AppColors.evaGreen,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: imgUrl.isNotEmpty
                            ? ClipRRect(
                                borderRadius: BorderRadius.circular(6),
                                child: Image.network(imgUrl, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const SizedBox()),
                              )
                            : const SizedBox(),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _highlightText(
                              titleText,
                              _searchQ,
                              AppText.poppins(size: 13.5, weight: FontWeight.w800, color: AppColors.ink),
                              message: m,
                            ),
                            const SizedBox(height: 2),
                            Text(itemsText, style: AppText.poppins(size: 11.5, color: AppColors.ink3)),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  const Divider(height: 1, color: AppColors.line),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Total', style: AppText.poppins(size: 13, weight: FontWeight.w600, color: AppColors.ink3)),
                      Text(_fmtRs(totalAmount), style: AppText.poppins(size: 13.5, weight: FontWeight.w800, color: AppColors.ink)),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      Text(_fmt(m.timestamp, m.rawJson), style: AppText.poppins(size: 10.5, weight: FontWeight.w500, color: AppColors.ink4)),
                      if (m.outgoing) ...[
                        const SizedBox(width: 3),
                        _tick(m),
                      ],
                    ],
                  ),
                  const SizedBox(height: 8),
                  const Divider(height: 1, color: AppColors.line),
                  const SizedBox(height: 6),
                  InkWell(
                    onTap: () => _showOrderDetailsSheet(m),
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Text(kInAppPayments ? 'Review and pay' : 'View order', style: AppText.poppins(size: 14, weight: FontWeight.w700, color: AppColors.evaGreenDeep)),
                      ),
                    ),
                  ),
                  if (kInAppPayments) ...[
                    const Divider(height: 1, color: AppColors.line),
                    InkWell(
                      onTap: () => _launchPayUCheckout(totalAmount),
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Text('Pay now', style: AppText.poppins(size: 14, weight: FontWeight.w700, color: AppColors.evaGreenDeep)),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
    return _wrapWithReactions(m, bubbleContainer);
  }

  /// 'mpm' (multi-product) or 'catalog' for catalog templates, '' otherwise.
  /// Like the web app: by the template's button type, or its subType.
  static String _catalogTemplateKind(dynamic data) {
    final template = data is Map ? data['template'] : null;
    if (template is! Map) return '';
    final actions = template['actions'] is List ? template['actions'] as List : const [];
    bool has(String type) => actions.any((a) => a is Map && '${a['type']}'.toLowerCase() == type);
    final sub = '${template['subType'] ?? ''}'.toLowerCase();
    if (has('mpm') || sub == 'mpm') return 'mpm';
    if (has('catalog') || sub == 'catalog') return 'catalog';
    return '';
  }

  ProductDto? _productByRetailerId(String id) {
    if (id.isEmpty) return null;
    final lower = id.toLowerCase();
    for (final p in _catalogProducts) {
      if (p.id.toLowerCase() == lower || p.productId.toLowerCase() == lower) return p;
    }
    return null;
  }

  /// A catalog template as on WhatsApp and the web: a card with the featured
  /// product, the title and item count (or "View catalog on WhatsApp"), the
  /// message, and a View items / View catalog button.
  Widget _catalogTemplateBubble(MessageDto m, String kind) {
    final data = m.rawJson['data'] as Map;
    final template = data['template'] as Map;
    final isMpm = kind == 'mpm';
    final sections = [
      for (final s in (template['mpmSections'] is List ? template['mpmSections'] as List : const []))
        if (s is Map) s,
    ];
    final count = sections.fold<int>(0, (n, s) => n + (s['product_items'] is List ? (s['product_items'] as List).length : 0));
    final thumb = _productByRetailerId('${template['thumbnailProductRetailerId'] ?? ''}');
    final header = '${template['header'] ?? ''}'.trim();
    final title = isMpm ? (header.isNotEmpty ? header : 'Hello') : 'View catalog on WhatsApp';
    final subtitle = isMpm ? '$count item${count == 1 ? '' : 's'}' : 'Browse pictures and details of our offerings';
    final actions = template['actions'] is List ? template['actions'] as List : const [];
    final action = actions.firstWhere((a) => a is Map && '${a['type']}'.toLowerCase() == kind, orElse: () => const {}) as Map;
    final actionText = '${action['text'] ?? ''}'.trim();
    final buttonLabel = actionText.isNotEmpty ? actionText : (isMpm ? 'View items' : 'View catalog');
    final footer = template['footer'] is String ? (template['footer'] as String).trim() : '';

    final bubbleContainer = GestureDetector(
      onLongPress: () => setState(() => _reactingMessageId = _reactingMessageId == m.id ? null : m.id),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 270),
        decoration: BoxDecoration(
          color: m.outgoing ? AppColors.waBubbleOut : AppColors.waBubbleIn,
          borderRadius: BorderRadius.circular(10),
          boxShadow: const [BoxShadow(color: Color(0x14000000), blurRadius: 1, offset: Offset(0, 1))],
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              margin: const EdgeInsets.fromLTRB(4, 4, 4, 0),
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.75), borderRadius: BorderRadius.circular(8)),
              child: Row(children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: SizedBox(
                    width: 46,
                    height: 46,
                    child: thumb != null && thumb.image.isNotEmpty
                        ? Image.network(thumb.image, fit: BoxFit.cover, errorBuilder: (_, _, _) => _catalogIcon())
                        : _catalogIcon(),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, maxLines: 2, overflow: TextOverflow.ellipsis,
                          style: AppText.poppins(size: 14, weight: FontWeight.w700, color: AppColors.ink)),
                      const SizedBox(height: 2),
                      Text(subtitle, style: AppText.poppins(size: 12, weight: FontWeight.w500, color: AppColors.ink3)),
                    ],
                  ),
                ),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(11, 8, 11, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (m.text.isNotEmpty)
                    _highlightText(m.text, _searchQ,
                        AppText.poppins(size: 14, weight: FontWeight.w500, color: AppColors.ink, height: 1.35), message: m),
                  if (footer.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(footer, style: AppText.poppins(size: 11.5, weight: FontWeight.w400, color: AppColors.ink3)),
                  ],
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      Text(_fmt(m.timestamp, m.rawJson), style: AppText.poppins(size: 10.5, weight: FontWeight.w500, color: AppColors.ink4)),
                      if (m.outgoing) ...[const SizedBox(width: 3), _tick(m)],
                    ],
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: Color(0xFFE0E0E0)),
            InkWell(
              onTap: () => _showCatalogTemplateItems(title, sections),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 11),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(isMpm ? Icons.list_rounded : Icons.storefront_outlined, size: 17, color: AppColors.evaGreenDeep),
                    const SizedBox(width: 6),
                    Text(buttonLabel, style: AppText.poppins(size: 13.5, weight: FontWeight.w700, color: AppColors.evaGreenDeep)),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
    return _wrapWithReactions(m, bubbleContainer);
  }

  Widget _catalogIcon() => Container(
        color: AppColors.evaGreen.withValues(alpha: 0.12),
        alignment: Alignment.center,
        child: const Icon(Icons.shopping_cart_outlined, size: 22, color: AppColors.evaGreenDeep),
      );

  /// The products a catalog template offered, by section, from the
  /// connected catalog. A single-product "catalog" template has no sections,
  /// so it lists the whole catalog.
  void _showCatalogTemplateItems(String title, List<Map> sections) {
    final groups = <(String, List<(String, ProductDto?)>)>[
      for (final s in sections)
        (
          '${s['title'] ?? ''}'.trim(),
          [
            for (final item in (s['product_items'] is List ? s['product_items'] as List : const []))
              if (item is Map)
                ('${item['product_retailer_id'] ?? ''}', _productByRetailerId('${item['product_retailer_id'] ?? ''}')),
          ],
        ),
    ];
    if (groups.isEmpty) groups.add(('', [for (final p in _catalogProducts) (p.id, p)]));

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.75),
        padding: EdgeInsets.fromLTRB(16, 12, 16, 16 + MediaQuery.of(ctx).padding.bottom),
        decoration: const BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(child: Container(width: 38, height: 4.5, decoration: BoxDecoration(color: AppColors.line, borderRadius: BorderRadius.circular(10)))),
            const SizedBox(height: 12),
            Text(title, style: AppText.poppins(size: 16, weight: FontWeight.w800, color: AppColors.ink)),
            const SizedBox(height: 8),
            Flexible(
              child: groups.every((g) => g.$2.isEmpty)
                  ? Padding(
                      padding: const EdgeInsets.symmetric(vertical: 24),
                      child: Text('No products to show.', textAlign: TextAlign.center,
                          style: AppText.poppins(size: 13, weight: FontWeight.w600, color: AppColors.ink3)),
                    )
                  : ListView(
                      shrinkWrap: true,
                      children: [
                        for (final (section, items) in groups) ...[
                          if (section.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 10, bottom: 4),
                              child: Text(section, style: AppText.poppins(size: 13, weight: FontWeight.w800, color: AppColors.ink2)),
                            ),
                          for (final (id, p) in items)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              child: Row(children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: SizedBox(
                                    width: 44,
                                    height: 44,
                                    child: p != null && p.image.isNotEmpty
                                        ? Image.network(p.image, fit: BoxFit.cover, errorBuilder: (_, _, _) => _catalogIcon())
                                        : _catalogIcon(),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(p?.name.isNotEmpty == true ? p!.name : id,
                                      maxLines: 2, overflow: TextOverflow.ellipsis,
                                      style: AppText.poppins(size: 13.5, weight: FontWeight.w600, color: AppColors.ink)),
                                ),
                                if (p != null && p.price > 0)
                                  Text('${p.currency.isEmpty || p.currency == 'INR' ? '₹' : '${p.currency} '}${p.price.toStringAsFixed(2)}',
                                      style: AppText.poppins(size: 13, weight: FontWeight.w700, color: AppColors.evaGreenDeep)),
                              ]),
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

  /// A template's media header above its text, as on WhatsApp and the web:
  /// the image (tap to open), a video tile, or the document with its name.
  Widget _templateHeaderMedia(String kind, String url, String fileName) {
    final Widget media;
    switch (kind) {
      case 'image':
        // Full width at its own shape like the web; only very tall images
        // (e.g. phone screenshots) are trimmed.
        media = ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 420),
          child: Image.network(
            url,
            width: double.infinity,
            fit: BoxFit.cover,
            loadingBuilder: (_, child, progress) => progress == null
                ? child
                : const SizedBox(
                    height: 170,
                    width: double.infinity,
                    child: SkeletonView(children: [SkeletonBox(height: 170, radius: 0)]),
                  ),
            errorBuilder: (_, _, _) => Container(
              height: 140,
              color: AppColors.surface3,
              alignment: Alignment.center,
              child: const Icon(Icons.image_rounded, size: 40, color: AppColors.ink4),
            ),
          ),
        );
      case 'video':
        media = Container(
          height: 150,
          width: double.infinity,
          color: Colors.black87,
          alignment: Alignment.center,
          child: Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.9), shape: BoxShape.circle),
            child: const Icon(Icons.play_arrow_rounded, color: AppColors.waHeader, size: 32),
          ),
        );
      default: // file
        media = Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
          color: Colors.white,
          child: Row(children: [
            const Icon(Icons.description_rounded, size: 26, color: AppColors.danger),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                fileName.isNotEmpty ? fileName : 'Document',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: AppText.poppins(size: 13, weight: FontWeight.w600, color: AppColors.ink),
              ),
            ),
          ]),
        );
    }
    return GestureDetector(
      onTap: () => openMedia(
        context,
        url,
        kind: switch (kind) { 'image' => MediaKind.image, 'video' => MediaKind.video, _ => MediaKind.document },
        fileName: fileName,
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
        child: ClipRRect(borderRadius: BorderRadius.circular(8), child: media),
      ),
    );
  }

  Widget _templateBubble(MessageDto m) {
    final data = (m.rawJson['data'] is Map) ? m.rawJson['data'] as Map : const {};
    final interactive = (data['interactive'] is Map) ? data['interactive'] as Map : const {};
    final template = (data['template'] is Map) ? data['template'] as Map : const {};

    // Header: a title, or media. Templates send `header` as a string with
    // `headerType` saying what it is (the image/video/file URL, or the
    // title), as the web app reads it; interactive messages use WhatsApp's
    // {type, text | image | video | document} object.
    String headerText = '';
    String headerMedia = '';
    var headerKind = ''; // image | video | file
    final ih = interactive['header'];
    final th = template['header'];
    final thType = (template['headerType'] ?? '').toString().toLowerCase();
    if (ih is Map) {
      final t = (ih['type'] ?? '').toString().toLowerCase();
      final media = ih[t];
      if (media is Map && (t == 'image' || t == 'video' || t == 'document')) {
        headerMedia = (media['link'] ?? media['url'] ?? '').toString().trim();
        headerKind = t == 'document' ? 'file' : t;
      } else if (ih['text'] != null) {
        headerText = ih['text'].toString().trim();
      }
    } else if (th is Map && th['text'] != null) {
      headerText = th['text'].toString().trim();
    } else if (th is String && th.trim().isNotEmpty) {
      if (thType == 'image' || thType == 'video' || thType == 'file' || thType == 'document') {
        headerMedia = th.trim();
        headerKind = thType == 'document' ? 'file' : thType;
      } else if (thType == 'text' || (thType.isEmpty && !th.trim().startsWith('http'))) {
        headerText = th.trim();
      } else if (thType.isEmpty) {
        // A media URL with no headerType: go by its extension.
        final path = (Uri.tryParse(th.trim())?.path ?? '').toLowerCase();
        headerKind = RegExp(r'\.(jpe?g|png|webp|gif)$').hasMatch(path)
            ? 'image'
            : RegExp(r'\.(mp4|3gp|mov)$').hasMatch(path)
                ? 'video'
                : RegExp(r'\.(pdf|docx?|xlsx?|pptx?|txt)$').hasMatch(path)
                    ? 'file'
                    : '';
        if (headerKind.isNotEmpty) headerMedia = th.trim();
      }
    }
    if (headerMedia.isEmpty) headerKind = '';

    // Footer text (if any): an object for interactive messages, a string for templates.
    String footerText = '';
    final iFooter = interactive['footer'];
    final tFooter = template['footer'];
    if (iFooter is Map && iFooter['text'] != null) {
      footerText = iFooter['text'].toString().trim();
    } else if (tFooter is Map && tFooter['text'] != null) {
      footerText = tFooter['text'].toString().trim();
    } else if (tFooter is String) {
      footerText = tFooter.trim();
    }

    final bubbleContainer = GestureDetector(
      onLongPress: () {
        setState(() {
          _reactingMessageId = _reactingMessageId == m.id ? null : m.id;
        });
      },
      child: Container(
        constraints: const BoxConstraints(maxWidth: 270),
        decoration: BoxDecoration(
          color: m.outgoing ? AppColors.waBubbleOut : AppColors.waBubbleIn,
          borderRadius: BorderRadius.circular(10),
          boxShadow: const [BoxShadow(color: Color(0x14000000), blurRadius: 1, offset: Offset(0, 1))],
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (headerKind.isNotEmpty)
              _templateHeaderMedia(headerKind, headerMedia, (template['filename'] ?? '').toString()),
            Padding(
              padding: const EdgeInsets.fromLTRB(11, 9, 11, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (headerText.isNotEmpty &&
                      headerText.toLowerCase() != 'interactive' &&
                      headerText.toLowerCase() != 'template' &&
                      headerText != m.text) ...[
                    _highlightText(
                      headerText,
                      _searchQ,
                      AppText.poppins(size: 14.5, weight: FontWeight.w700, color: AppColors.ink, height: 1.3),
                      message: m,
                    ),
                    const SizedBox(height: 6),
                  ],
                  _highlightText(
                    m.text.isEmpty ? (headerText.isNotEmpty ? headerText : 'Template message') : m.text,
                    _searchQ,
                    AppText.poppins(size: 14, weight: FontWeight.w500, color: AppColors.ink, height: 1.35),
                    message: m,
                  ),
                  if (footerText.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      footerText,
                      style: AppText.poppins(size: 11.5, weight: FontWeight.w400, color: AppColors.ink3),
                    ),
                  ],
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      Text(_fmt(m.timestamp, m.rawJson), style: AppText.poppins(size: 10.5, weight: FontWeight.w500, color: AppColors.ink4)),
                      if (m.outgoing) ...[
                        const SizedBox(width: 3),
                        _tick(m),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            if (m.buttons.isNotEmpty) ...[
              for (final btn in m.buttons) ...[
                const Divider(height: 1, color: Color(0xFFE0E0E0)),
                InkWell(
                  onTap: () {
                    setState(() {
                      _input.text = btn.text;
                    });
                  },
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    alignment: Alignment.center,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (btn.type == 'phone')
                          const Icon(Icons.phone, size: 14, color: Color(0xFF0077E6))
                        else if (btn.type == 'url')
                          const Icon(Icons.open_in_new, size: 14, color: Color(0xFF0077E6))
                        else if (btn.type == 'flow')
                          const Icon(Icons.edit, size: 14, color: Color(0xFF0077E6))
                        else
                          const Icon(Icons.reply, size: 14, color: Color(0xFF0077E6)),
                        const SizedBox(width: 8),
                        _highlightText(
                          btn.text,
                          _searchQ,
                          AppText.poppins(size: 13.5, weight: FontWeight.w700, color: const Color(0xFF0077E6)),
                          message: m,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
    return _wrapWithReactions(m, bubbleContainer);
  }

  String _fmt(DateTime? dt, [Map<String, dynamic>? rawJson]) {
    DateTime? target = dt;
    if (target == null && rawJson != null) {
      final raw = rawJson['createdAt'] ?? rawJson['timestamp'] ?? rawJson['time'] ?? rawJson['date'] ?? rawJson['publishedTime'];
      if (raw != null) {
        target = DateTime.tryParse(raw.toString());
      }
    }
    target ??= DateTime.now();
    final l = target.toLocal();
    final h = l.hour % 12 == 0 ? 12 : l.hour % 12;
    final min = l.minute.toString().padLeft(2, '0');
    final amPm = l.hour < 12 ? 'AM' : 'PM';
    return '$h:$min $amPm';
  }
}

/// WhatsApp-style attachment grid (`Document / Picture / Video / …`).
class _AttachmentSheet extends StatelessWidget {
  final VoidCallback onCatalogue;
  final void Function(String type, String label) onPick;
  const _AttachmentSheet({required this.onCatalogue, required this.onPick});

  @override
  Widget build(BuildContext context) {
    final items = <(IconData, String, Color, Color, VoidCallback?)>[
      (Icons.insert_drive_file_outlined, 'Document', const Color(0xFF7C5CFC), Colors.white, () => onPick('document', 'Document')),
      (Icons.image_outlined, 'Picture', const Color(0xFF5271FF), Colors.white, () => onPick('image', 'Photo')),
      (Icons.videocam_outlined, 'Video', const Color(0xFFEF5350), Colors.white, () => onPick('video', 'Video')),
      (Icons.headphones_rounded, 'Audio', const Color(0xFF03A9F4), Colors.white, () => onPick('audio', 'Audio')),
      (Icons.description_outlined, 'Template', const Color(0xFF00B09B), Colors.white, () => onPick('template', 'Template')),
      (Icons.bolt_rounded, 'Quick Reply', const Color(0xFFFFA726), Colors.white, () => onPick('text', 'Quick reply')),
      (Icons.storefront_outlined, 'Catalogue', const Color(0xFFEAF9E6), const Color(0xFF177A36), onCatalogue),
    ];
    return Container(
      decoration: const BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      padding: EdgeInsets.fromLTRB(20, 18, 20, MediaQuery.of(context).padding.bottom + 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(width: 42, height: 5, decoration: BoxDecoration(color: AppColors.surface3, borderRadius: BorderRadius.circular(3))),
          const SizedBox(height: 22),
          Wrap(
            spacing: 0,
            runSpacing: 22,
            children: items.map((it) {
              return SizedBox(
                width: (MediaQuery.of(context).size.width - 40) / 3,
                child: GestureDetector(
                  onTap: () {
                    if (it.$5 != null) {
                      it.$5!();
                    } else {
                      Navigator.of(context).pop();
                    }
                  },
                  child: Column(
                    children: [
                      Container(
                        width: 58, height: 58, alignment: Alignment.center,
                        decoration: BoxDecoration(color: it.$3, shape: BoxShape.circle),
                        child: Icon(it.$1, color: it.$4, size: 25),
                      ),
                      const SizedBox(height: 8),
                      Text(it.$2, style: AppText.poppins(size: 12.5, weight: FontWeight.w600, color: AppColors.ink2)),
                    ],
                  ),
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }
}

class _CatalogueSheet extends StatefulWidget {
  final void Function(ProductDto) onSendProduct;
  final VoidCallback? onClose;
  const _CatalogueSheet({required this.onSendProduct, this.onClose});

  @override
  State<_CatalogueSheet> createState() => _CatalogueSheetState();
}

class _CatalogueSheetState extends State<_CatalogueSheet> {
  // The connected catalog's products, as on the web; no per-catalog tabs.
  List<ProductDto> _products = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    // Products already loaded for this account show at once (the chat
    // screen starts the load when it opens); a refresh follows if stale.
    final cached = AppScope.of(context).commerce.cachedChatCatalog;
    if (cached != null) {
      _products = cached.products;
      _loading = false;
    }
    _fetch();
  }

  Future<void> _fetch() async {
    try {
      final catalog = await AppScope.of(context).commerce.loadChatCatalog();
      if (mounted) {
        setState(() {
          _products = catalog.products;
          _loading = false;
        });
      }
    } catch (e) {
      debugPrint('Error loading catalogs in CatalogueSheet: $e');
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final filteredProducts = _products;
    final media = MediaQuery.of(context);
    return Container(
      decoration: const BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      // Never more than ~60% of the screen; the content scrolls if that's
      // short (small phones, split screen) instead of overflowing.
      constraints: BoxConstraints(maxHeight: media.size.height * 0.6),
      child: SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(16, 14, 16, media.padding.bottom + 18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(child: Container(width: 42, height: 5, decoration: BoxDecoration(color: AppColors.surface3, borderRadius: BorderRadius.circular(3)))),
          const SizedBox(height: 14),
          Row(
            children: [
              Container(
                width: 38, height: 38, alignment: Alignment.center,
                decoration: BoxDecoration(color: AppColors.evaGreen50, borderRadius: BorderRadius.circular(10)),
                child: const Icon(Icons.storefront_outlined, size: 19, color: AppColors.evaGreenDeep),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Catalogue', style: AppText.poppins(size: 15.5, weight: FontWeight.w800, color: AppColors.ink)),
                    Text(
                      _loading ? 'Loading products…' : '${filteredProducts.length} product${filteredProducts.length == 1 ? '' : 's'} available',
                      style: AppText.poppins(size: 12, weight: FontWeight.w600, color: AppColors.ink3),
                    ),
                  ],
                ),
              ),
              InkWell(
                onTap: widget.onClose ?? () => Navigator.of(context).pop(),
                child: const Icon(Icons.close_rounded, size: 20, color: AppColors.ink3),
              ),
            ],
          ),

          const SizedBox(height: 10),
          Row(
            children: [
              const Icon(Icons.open_with_rounded, size: 14, color: AppColors.evaGreenDeep),
              const SizedBox(width: 6),
              Expanded(child: Text('Drag a product into the chat, or tap + to build an order', style: AppText.poppins(size: 12, weight: FontWeight.w500, color: AppColors.ink3))),
            ],
          ),
          const SizedBox(height: 12),
          if (_loading)
            SizedBox(
              height: 168,
              // Product cards (image, name, price); extra cards wrap below and are clipped.
              child: SkeletonView(children: [
                Wrap(spacing: 12, children: [
                  for (var i = 0; i < 6; i++)
                    const SizedBox(
                      width: 132,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SkeletonBox(height: 92, radius: 14),
                          SizedBox(height: 10),
                          SkeletonBox(width: 100, height: 12),
                          SizedBox(height: 8),
                          SkeletonBox(width: 52, height: 12),
                        ],
                      ),
                    ),
                ]),
              ]),
            )
          else if (filteredProducts.isEmpty)
            SizedBox(
              height: 120,
              child: Center(
                child: Text(
                  'No products found in this catalog.',
                  style: AppText.poppins(size: 13, color: AppColors.ink4),
                ),
              ),
            )
          else
            SizedBox(
              height: 168,
              child: ListView.separated(
                physics: const BouncingScrollPhysics(),
                scrollDirection: Axis.horizontal,
                itemCount: filteredProducts.length,
                separatorBuilder: (_, _) => const SizedBox(width: 12),
                itemBuilder: (context, i) {
                  final p = filteredProducts[i];
                  final card = Container(
                    width: 132,
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppColors.line),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          height: 92,
                          width: double.infinity,
                          color: AppColors.surface2,
                          child: p.image.isNotEmpty
                              ? Image.network(p.image, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const Icon(Icons.image_outlined, size: 24, color: AppColors.ink4))
                              : const Icon(Icons.image_outlined, size: 24, color: AppColors.ink4),
                        ),
                        Padding(
                          padding: const EdgeInsets.all(8),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.poppins(size: 12.5, weight: FontWeight.w700, color: AppColors.ink)),
                              const SizedBox(height: 4),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text('₹${p.price.toStringAsFixed(0)}', style: AppText.poppins(size: 11.5, weight: FontWeight.w800, color: AppColors.ink)),
                                  InkWell(
                                    onTap: () {
                                      widget.onSendProduct(p);
                                    },
                                    child: Container(
                                      width: 26, height: 26, alignment: Alignment.center,
                                      decoration: const BoxDecoration(color: AppColors.evaGreen, shape: BoxShape.circle),
                                      child: const Icon(Icons.add_rounded, size: 17, color: Colors.white),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  );

                  return Draggable<ProductDto>(
                    data: p,
                    feedback: Material(
                      color: Colors.transparent,
                      child: Opacity(
                        opacity: 0.85,
                        child: SizedBox(
                          width: 132,
                          height: 168,
                          child: card,
                        ),
                      ),
                    ),
                    childWhenDragging: Opacity(
                      opacity: 0.35,
                      child: card,
                    ),
                    child: card,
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

class _BlinkingRedDot extends StatefulWidget {
  const _BlinkingRedDot();

  @override
  State<_BlinkingRedDot> createState() => _BlinkingRedDotState();
}

class _BlinkingRedDotState extends State<_BlinkingRedDot> with SingleTickerProviderStateMixin {
  late AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 800),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _controller,
      child: Container(
        width: 10,
        height: 10,
        decoration: const BoxDecoration(
          color: Colors.red,
          shape: BoxShape.circle,
        ),
      ),
    );
  }
}

/// Web-identical Ant Design style tooltip card for message delivery failure tags.
class _WebTooltipCard extends StatelessWidget {
  final String text;
  final double arrowXFromRight;

  const _WebTooltipCard({
    required this.text,
    this.arrowXFromRight = 14.0,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: const Color(0xFF262626),
            borderRadius: BorderRadius.circular(4),
            boxShadow: const [
              BoxShadow(
                color: Color(0x4D000000),
                blurRadius: 8,
                offset: Offset(0, 3),
              ),
            ],
          ),
          child: Text(
            text,
            style: AppText.poppins(
              color: Colors.white,
              size: 12.5,
              weight: FontWeight.w500,
            ),
          ),
        ),
        Padding(
          padding: EdgeInsets.only(right: arrowXFromRight),
          child: CustomPaint(
            size: const Size(10, 5),
            painter: const _TooltipArrowPainter(color: Color(0xFF262626)),
          ),
        ),
      ],
    );
  }
}

class _TooltipArrowPainter extends CustomPainter {
  final Color color;
  const _TooltipArrowPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    final path = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width / 2, size.height)
      ..lineTo(size.width, 0)
      ..close();
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Compact inline voice-note player: a play/pause button, a progress slider
/// and the current/total duration — the WhatsApp-style widget audio message
/// bubbles previously lacked (they just handed the URL to an external app).
class _VoiceMessagePlayer extends StatefulWidget {
  final String url;
  const _VoiceMessagePlayer({required this.url});

  @override
  State<_VoiceMessagePlayer> createState() => _VoiceMessagePlayerState();
}

class _VoiceMessagePlayerState extends State<_VoiceMessagePlayer> {
  static const List<double> _speeds = [1.0, 1.25, 1.5, 2.0];

  final AudioPlayer _player = AudioPlayer();
  PlayerState _state = PlayerState.stopped;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  bool _loading = false;
  String? _error;
  bool _muted = false;
  double _speed = 1.0;
  bool _seeking = false;

  StreamSubscription<PlayerState>? _stateSub;
  StreamSubscription<Duration>? _posSub;
  StreamSubscription<Duration>? _durSub;
  StreamSubscription<void>? _completeSub;

  @override
  void initState() {
    super.initState();
    _stateSub = _player.onPlayerStateChanged.listen((s) {
      if (mounted) setState(() => _state = s);
    });
    _posSub = _player.onPositionChanged.listen((p) {
      if (mounted) setState(() => _position = p);
    });
    _durSub = _player.onDurationChanged.listen((d) {
      if (mounted && _fileDuration == null) setState(() => _duration = d);
    });
    _completeSub = _player.onPlayerComplete.listen((_) {
      if (mounted) setState(() => _position = Duration.zero);
    });
    _preloadDuration();
  }

  /// Matches the web app: the total duration (e.g. "0:07") shows immediately
  /// next to each voice note, before the user even presses play — not just
  /// "0:00 / 0:00" until playback starts. Loads the source's metadata only,
  /// without starting playback.
  Future<void> _preloadDuration() async {
    if (widget.url.isEmpty) return;
    try {
      await _player.setSource(await _resolveSource());
      final d = await _player.getDuration();
      if (mounted && d != null && _fileDuration == null) setState(() => _duration = d);
    } catch (_) {
      // Non-fatal — duration will still populate once playback starts, and
      // _toggle()'s own play() call reports a clearer error if it's broken.
    }
  }

  @override
  void dispose() {
    _stateSub?.cancel();
    _posSub?.cancel();
    _durSub?.cancel();
    _completeSub?.cancel();
    _player.dispose();
    super.dispose();
  }

  Future<void> _toggle() async {
    if (widget.url.isEmpty) {
      setState(() => _error = 'Audio not available');
      return;
    }
    try {
      if (_state == PlayerState.playing) {
        await _player.pause();
        return;
      }
      setState(() {
        _loading = true;
        _error = null;
      });
      // Some signed/CDN media URLs carry no file extension, which can stop
      // the platform player from auto-detecting the format — pass an
      // explicit mime hint based on the URL (falling back to audio/mp4,
      // what this app's own voice-note recorder produces).
      await _player.play(await _resolveSource());
    } catch (e) {
      if (kDebugMode) debugPrint('[VoiceMessagePlayer] play failed for ${widget.url}: $e');
      // Media stays in the app (no browser hand-off); the error row offers a
      // download instead.
      if (mounted) setState(() => _error = 'Could not play audio');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<Source>? _source;

  /// Shared by the duration preload and play(), so a voice note is fetched
  /// and converted at most once per bubble.
  Future<Source> _resolveSource() => _source ??= _loadSource().catchError((Object e) {
        _source = null; // let the next tap retry after a network failure
        throw e;
      });

  /// Length read from the voice note itself (Android Ogg only). When set, the
  /// player's own length is ignored.
  Duration? _fileDuration;

  /// iOS's AVPlayer can't open Ogg, the container WhatsApp voice notes come
  /// in, so on iOS those are downloaded and rewrapped as Opus-in-CAF (which
  /// it does play) in the temp directory. Everything else streams as before.
  Future<Source> _loadSource() async {
    final url = widget.url;
    final mime = _guessMimeType(url);
    final path = Uri.tryParse(url)?.path.toLowerCase() ?? '';
    final hasExtension = RegExp(r'\.\w{2,4}$').hasMatch(path);
    if (mime != 'audio/ogg' && hasExtension) {
      return UrlSource(url, mimeType: mime);
    }
    if (!Platform.isIOS) return _loadAndroidOgg(url, mime);

    final dir = await getTemporaryDirectory();
    final cached = File('${dir.path}/voice_${md5.convert(url.codeUnits)}.caf');
    if (await cached.exists()) return DeviceFileSource(cached.path);

    final res = await http.get(Uri.parse(url));
    if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}', uri: Uri.parse(url));
    final Uint8List caf;
    try {
      caf = oggOpusToCaf(res.bodyBytes);
    } on FormatException {
      // Not Ogg Opus after all (e.g. an extensionless m4a) — stream it.
      return UrlSource(url, mimeType: mime);
    }
    await cached.writeAsBytes(caf, flush: true);
    return DeviceFileSource(cached.path);
  }

  /// Android plays Ogg itself, but takes the length from the container's
  /// timestamps, which are often wrong (e.g. notes recorded on Android), so
  /// the length shown is counted from the audio — what iOS shows. The file is
  /// downloaded once and played from the temp directory.
  Future<Source> _loadAndroidOgg(String url, String mime) async {
    final dir = await getTemporaryDirectory();
    final cached = File('${dir.path}/voice_${md5.convert(url.codeUnits)}.ogg');
    final Uint8List bytes;
    if (await cached.exists()) {
      bytes = await cached.readAsBytes();
    } else {
      final res = await http.get(Uri.parse(url));
      if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}', uri: Uri.parse(url));
      bytes = res.bodyBytes;
    }
    final Duration length;
    try {
      length = oggOpusDuration(bytes);
    } on FormatException {
      // Not Ogg Opus after all (e.g. an extensionless m4a) — stream it.
      return UrlSource(url, mimeType: mime);
    }
    if (!await cached.exists()) await cached.writeAsBytes(bytes, flush: true);
    _fileDuration = length;
    if (mounted) setState(() => _duration = length);
    return DeviceFileSource(cached.path);
  }

  String _fmt(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(1, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  String _guessMimeType(String url) {
    final path = Uri.tryParse(url)?.path.toLowerCase() ?? url.toLowerCase();
    if (path.endsWith('.mp3')) return 'audio/mpeg';
    if (path.endsWith('.ogg') || path.endsWith('.opus')) return 'audio/ogg';
    if (path.endsWith('.wav')) return 'audio/wav';
    if (path.endsWith('.amr')) return 'audio/amr';
    return 'audio/mp4'; // .m4a / .aac — what this app's recorder produces.
  }

  Future<void> _seekTo(Duration d) async {
    try {
      await _player.seek(d);
      setState(() => _position = d);
    } catch (_) {}
  }

  Future<void> _toggleMute() async {
    try {
      final next = !_muted;
      await _player.setVolume(next ? 0.0 : 1.0);
      setState(() => _muted = next);
    } catch (_) {}
  }

  Future<void> _cyclePlaybackSpeed() async {
    final next = _speeds[(_speeds.indexOf(_speed) + 1) % _speeds.length];
    try {
      await _player.setPlaybackRate(next);
      setState(() => _speed = next);
    } catch (_) {}
  }

  Future<void> _download() => downloadMedia(context, widget.url);

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return SizedBox(
        width: 220,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline_rounded, size: 18, color: AppColors.danger),
            const SizedBox(width: 8),
            Expanded(child: Text(_error!, style: AppText.poppins(size: 12.5, color: AppColors.danger))),
            if (widget.url.isNotEmpty)
              IconButton(
                tooltip: 'Download',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.download_rounded, size: 20, color: AppColors.ink3),
                onPressed: _download,
              ),
          ],
        ),
      );
    }

    final isPlaying = _state == PlayerState.playing;
    final total = _duration.inMilliseconds > 0 ? _duration : _position;
    final maxMs = total.inMilliseconds > 0 ? total.inMilliseconds.toDouble() : 1.0;
    final posMs = _position.inMilliseconds.toDouble().clamp(0.0, maxMs);

    // Matches the web app's native <audio> control: play, time, seek bar,
    // volume toggle, and a "⋮" menu with Download / Playback speed.
    return SizedBox(
      width: 260,
      child: Row(
        children: [
          GestureDetector(
            onTap: _loading ? null : _toggle,
            child: SizedBox(
              width: 28,
              height: 28,
              child: _loading
                  ? const Padding(
                      padding: EdgeInsets.all(5),
                      child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.evaGreenDeep),
                    )
                  : Icon(isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded, color: AppColors.evaGreenDeep, size: 26),
            ),
          ),
          Text(
            '${_fmt(_position)} / ${_fmt(total)}',
            style: AppText.poppins(size: 10.5, weight: FontWeight.w600, color: AppColors.ink3),
          ),
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 3,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
                activeTrackColor: AppColors.evaGreenDeep,
                inactiveTrackColor: AppColors.surface3,
                thumbColor: AppColors.evaGreenDeep,
              ),
              child: Slider(
                min: 0,
                max: maxMs,
                value: _seeking ? posMs : posMs,
                onChangeStart: (_) => _seeking = true,
                onChanged: (v) => setState(() => _position = Duration(milliseconds: v.round())),
                onChangeEnd: (v) {
                  _seeking = false;
                  _seekTo(Duration(milliseconds: v.round()));
                },
              ),
            ),
          ),
          GestureDetector(
            onTap: _toggleMute,
            child: Icon(_muted ? Icons.volume_off_rounded : Icons.volume_up_rounded, size: 18, color: AppColors.ink3),
          ),
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert_rounded, size: 18, color: AppColors.ink3),
            padding: EdgeInsets.zero,
            onSelected: (v) {
              if (v == 'download') _download();
              if (v == 'speed') _cyclePlaybackSpeed();
            },
            itemBuilder: (_) => [
              const PopupMenuItem(
                value: 'download',
                child: Row(children: [Icon(Icons.download_rounded, size: 17, color: AppColors.ink2), SizedBox(width: 10), Text('Download')]),
              ),
              PopupMenuItem(
                value: 'speed',
                child: Row(children: [
                  const Icon(Icons.speed_rounded, size: 17, color: AppColors.ink2),
                  const SizedBox(width: 10),
                  Text('Playback speed (${_speed}x)'),
                ]),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

