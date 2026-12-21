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
import '../api/chat_lead.dart';
import '../api/lead_phone_match.dart';
import '../api/chat_notifier.dart';
import '../api/local_notification_service.dart';
import '../api/ogg_opus.dart';
import '../theme/app_assets.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import '../theme/chat_style.dart';
import '../widgets/common.dart';
import '../widgets/conversation_profile_sheet.dart';
import '../widgets/dashboard_sheets.dart' show appToast, kInAppPayments;
import '../widgets/media_viewer.dart';
import '../widgets/proto_ui.dart';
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

    _checkIsLead();

    // Check if user is blocked or unsubscribed. The unsubscribed-contacts
    // list is a paginated bulk endpoint and can miss a contact that was
    // just blocked elsewhere (web, or another device), so it's combined
    // with a direct single-contact lookup — confirmed via the live web
    // bundle that the chat header reads `selectedContactData.blocked`
    // directly off the contact object, which is the single source of
    // truth web itself uses to show the "This contact is Blocked" banner.
    AppScope.of(context).contacts.fetchOptOutContacts().then((list) {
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

  /// Whether this contact is already a lead, which hides "Add to Leads" in
  /// the ⋮ menu. A lead saved as country code + 10-digit mobile (the usual
  /// way) is found by its last 10 digits and matched the same way the
  /// Profile sheet's "Lead Status" matches it.
  Future<void> _checkIsLead() async {
    try {
      final page = await AppScope.of(context).leads.fetchLeads(q: leadSearchDigits(widget.number), scoped: false);
      final exists = page.leads.any((l) => leadMatchesPhone(l, widget.number));
      if (mounted) setState(() => _isLead = exists);
    } catch (_) {}
  }

  /// Contact details, from the header's avatar or name.
  Future<void> _openContactProfile() async {
    await showConversationProfile(context, name: widget.name, number: widget.number, sessionClosed: _sessionClosed);
    if (mounted) {
      _checkIsLead();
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

    // `mark` (yellow) and the current match (`.msg.cur mark`: amber, white, bold).
    final normalHighlightStyle = defaultStyle.copyWith(backgroundColor: const Color(0xFFFEF08A));

    final activeHighlightStyle = defaultStyle.copyWith(
      backgroundColor: const Color(0xFFF59E0B),
      color: Colors.white,
      fontWeight: AppText.chatWeight(FontWeight.w800),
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
  /// Only History chats are closed (the Send template bar). Live chats
  /// always offer the bot / Intervene bar and then the message box; a
  /// template is still at hand there from the + menu. If WhatsApp's window
  /// has lapsed, the server refuses a send and [_sendErrorText] says so.
  bool get _sessionClosed => widget.isHistory;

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
        appToast(context, _sendErrorText(e), isError: true);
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
      child: ChatTypeTheme(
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
                // The new UI's chat bar (`.hdr.chathdr`): the green gradient
                // with rounded bottom corners over the page colour.
                ColoredBox(
                  color: AppColors.surface2,
                  child: Container(
                    clipBehavior: Clip.antiAlias,
                    decoration: const BoxDecoration(
                      gradient: AppColors.evaGradient,
                      borderRadius: BorderRadius.vertical(bottom: Radius.circular(24)),
                      boxShadow: [BoxShadow(color: Color(0x3D56C221), blurRadius: 30, offset: Offset(0, 12))],
                    ),
                    child: Stack(
                      children: [
                        // Lime glow top-right, soft white bottom-left (--gradBar).
                        const Positioned.fill(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: RadialGradient(
                                center: Alignment(1, -1),
                                radius: 1.15,
                                colors: [Color(0x80D6FF78), Color(0x00D6FF78)],
                                stops: [0, 0.55],
                              ),
                            ),
                          ),
                        ),
                        const Positioned.fill(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: RadialGradient(
                                center: Alignment(-1, 1),
                                radius: 1.2,
                                colors: [Color(0x1AFFFFFF), Color(0x00FFFFFF)],
                                stops: [0, 0.6],
                              ),
                            ),
                          ),
                        ),
                        Padding(
                          padding: EdgeInsets.fromLTRB(10, topPad + 2, 10, 12),
                          child: SizedBox(
                            height: 44,
                            child: _searching ? _searchHeaderRow() : _chatHeaderRow(),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  // The wallpaper (`.wall`): the doodle tile, 460px wide,
                  // multiplied onto the warm beige with a 42% beige wash; it
                  // stays put while the messages scroll.
                  child: Container(
                    decoration: const BoxDecoration(
                      color: AppColors.waBg,
                      image: DecorationImage(
                        image: AssetImage(AppAssets.chatBgLight),
                        repeat: ImageRepeat.repeat,
                        alignment: Alignment.topCenter,
                        scale: 640 / 460,
                        colorFilter: ColorFilter.mode(AppColors.waBg, BlendMode.multiply),
                      ),
                    ),
                    child: DecoratedBox(
                    decoration: const BoxDecoration(color: Color(0x6BEFEAE2)),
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
                                        textAlign: TextAlign.center, style: AppText.chat(size: 13.5, weight: FontWeight.w700, color: AppColors.ink3)),
                                  ),
                                );
                              }
                              final activeMsgs = _messages.isNotEmpty ? _messages : (snap.data ?? const <MessageDto>[]);
                              var msgs = [...activeMsgs, ..._extra]
                                  .where((m) => m.type != 'dayBreakFlag')
                                  .toList();
                              if (msgs.isEmpty) {
                                return const Center(child: SingleChildScrollView(child: ProtoEmptyState(icon: Icons.chat_bubble_outline_rounded, title: 'No messages yet')));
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
                                    padding: const EdgeInsets.fromLTRB(12, 14, 12, 18),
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
                            bottom: 12,
                            right: 12,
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
                                decoration: const BoxDecoration(
                                  color: Colors.white,
                                  shape: BoxShape.circle,
                                  boxShadow: [BoxShadow(color: Color(0x2E000000), blurRadius: 12, offset: Offset(0, 4))],
                                ),
                                child: Stack(
                                  alignment: Alignment.center,
                                  clipBehavior: Clip.none,
                                  children: [
                                    const Icon(Icons.keyboard_double_arrow_down_rounded, color: AppColors.evaGreen, size: 20),
                                    if (_unreadSinceScrollUp > 0)
                                      Positioned(
                                        top: -4,
                                        right: -4,
                                        child: Container(
                                          constraints: const BoxConstraints(minWidth: 18),
                                          height: 18,
                                          padding: const EdgeInsets.symmetric(horizontal: 4),
                                          alignment: Alignment.center,
                                          decoration: BoxDecoration(
                                            color: AppColors.evaGreen,
                                            borderRadius: BorderRadius.circular(999),
                                            border: Border.all(color: Colors.white, width: 2),
                                          ),
                                          child: Text(
                                            _unreadSinceScrollUp > 9 ? '9+' : '$_unreadSinceScrollUp',
                                            style: AppText.chat(size: 9.5, weight: FontWeight.w800, color: Colors.white, height: 1),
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
                ),
                if (_showCatalogue)
                  // Steps aside while the keyboard is up (like WhatsApp's
                  // panels) and comes back with its catalog filter kept.
                  // Sits above the bottom bar, as in the new UI.
                  Visibility(
                    visible: !keyboardOpen,
                    maintainState: true,
                    child: _CatalogueSheet(
                      onSendProduct: _sendCatalogProduct,
                      onClose: () => setState(() => _showCatalogue = false),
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
              ],
            );
          },
        ),
        ),
      ),
    );
  }

  /// The chat bar's row: back, avatar + name + number (opens the profile),
  /// search and the ⋮ menu.
  Widget _chatHeaderRow() {
    const shadow = GlassIconButton.onGreenShadow;
    return Row(
      children: [
        GlassIconButton(
          icon: Icons.arrow_back_rounded,
          tooltip: 'Back',
          onTap: () => Navigator.of(context).pop(_templateSent || _manuallyIntervened),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _openContactProfile,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(
                children: [
                  _ProtoAvatar(initials: _initials(widget.name), size: 40),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Text(chatPhoneLabel(widget.name),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppText.display(size: 16.5, weight: FontWeight.w600, color: Colors.white).copyWith(shadows: shadow)),
                            ),
                            if (_muted) ...[
                              const SizedBox(width: 5),
                              const Icon(Icons.volume_off_outlined, size: 14, color: Colors.white, shadows: shadow),
                            ],
                          ],
                        ),
                        if (widget.number.isNotEmpty && widget.number != widget.name) ...[
                          const SizedBox(height: 1),
                          Text(
                            chatPhoneLabel(widget.number.startsWith('+') ? widget.number : '+${widget.number}'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppText.chat(size: 11.5, weight: FontWeight.w500, color: Colors.white.withValues(alpha: 0.86)).copyWith(shadows: shadow),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        GlassIconButton(
          icon: Icons.search_rounded,
          tooltip: 'Search chat',
          onTap: () {
            setState(() {
              _searching = true;
              _searchMatchIndex = 0;
            });
            if (_searchQ.isNotEmpty) {
              _updateSearchOccurrences(_searchQ);
            }
          },
        ),
        const SizedBox(width: 8),
        _headerMenu(),
      ],
    );
  }

  /// Search in chat (`.searchpill`): back, then a white pill with the field,
  /// the match count and previous / next.
  Widget _searchHeaderRow() {
    final hasHits = _searchOccurrences.isNotEmpty;
    return Row(
      children: [
        GlassIconButton(icon: Icons.arrow_back_rounded, tooltip: 'Close search', onTap: _exitSearch),
        const SizedBox(width: 8),
        Expanded(
          child: Container(
            height: 42,
            padding: const EdgeInsets.only(left: 12, right: 4),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(999)),
            child: Row(
              children: [
                const Icon(Icons.search_rounded, size: 17, color: AppColors.ink3),
                const SizedBox(width: 6),
                Expanded(
                  child: TextField(
                    controller: _searchCtrl,
                    autofocus: true,
                    onSubmitted: (_) => _nextSearchMatch(),
                    style: AppText.chat(size: 13.5, weight: FontWeight.w500, color: AppColors.ink),
                    decoration: InputDecoration(
                      isDense: true,
                      contentPadding: EdgeInsets.zero,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      filled: false,
                      hintText: 'Search chat',
                      hintStyle: AppText.chat(size: 13.5, weight: FontWeight.w500, color: AppColors.ink3),
                    ),
                    onChanged: (v) {
                      _searchQ = v;
                      _updateSearchOccurrences(v);
                    },
                  ),
                ),
                if (_searchQ.isNotEmpty)
                  _IconBtn(
                    Icons.close_rounded,
                    size: 30,
                    iconSize: 16,
                    tooltip: 'Clear',
                    onTap: () {
                      _searchCtrl.clear();
                      _searchQ = '';
                      _updateSearchOccurrences('');
                    },
                  ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Text(
                    hasHits ? '${_searchMatchIndex + 1}/${_searchOccurrences.length}' : '0/0',
                    style: _t3(),
                  ),
                ),
                _IconBtn(Icons.keyboard_arrow_up_rounded, size: 32, iconSize: 20, color: AppColors.ink, tooltip: 'Previous', onTap: hasHits ? _prevSearchMatch : null),
                _IconBtn(Icons.keyboard_arrow_down_rounded, size: 32, iconSize: 20, color: AppColors.ink, tooltip: 'Next', onTap: hasHits ? _nextSearchMatch : null),
                _IconBtn(Icons.close_rounded, size: 32, iconSize: 18, tooltip: 'Close search', onTap: _exitSearch),
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// The bottom area (`.composer`): warm beige, 10px gutters, 8px between
  /// rows and 12px (plus the safe area) under the last one.
  EdgeInsets _composerPad({bool last = true}) => EdgeInsets.fromLTRB(10, 8, 10, last ? 12 + MediaQuery.of(context).padding.bottom : 0);

  // AI-handling state (`.botbar`): a white pill saying the bot is replying,
  // with the green Intervene button on its right.
  Widget _aiBar() {
    void intervene() {
      setState(() {
        _aiHandling = false;
        _manuallyIntervened = true;
      });
      AppScope.of(context).chat.setIntervene(widget.number, true).catchError((_) {});
    }

    return Container(
      width: double.infinity,
      padding: _composerPad(),
      child: Container(
        padding: const EdgeInsets.fromLTRB(18, 6, 6, 6),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(999), boxShadow: _kBarShadow),
        child: Row(
          children: [
            const Icon(Icons.smart_toy_outlined, size: 18, color: AppColors.evaGreenDark),
            const SizedBox(width: 10),
            Expanded(
              child: Tooltip(
                message: 'The bot is handling this conversation. Intervene to reply yourself.',
                child: Text('Bot is replying',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.chat(size: 13, weight: FontWeight.w400, color: AppColors.ink3)),
              ),
            ),
            const SizedBox(width: 10),
            _GreenPill('Intervene',
                icon: Icons.how_to_reg_outlined, height: 42, fontSize: 12.5, padding: const EdgeInsets.symmetric(horizontal: 14), onTap: intervene),
          ],
        ),
      ),
    );
  }

  // After intervene (`.statusrow`): "You are replying · bot paused" and the
  // Close button that hands the chat back to Eva.
  Widget _closeBar() {
    return Container(
      width: double.infinity,
      padding: _composerPad(),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(
            child: Container(
              height: 30,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(999), boxShadow: _kBarShadow),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(width: 6, height: 6, decoration: const BoxDecoration(color: AppColors.evaGreen, shape: BoxShape.circle)),
                  const SizedBox(width: 7),
                  Flexible(
                    child: Text('You are replying · bot paused',
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.chat(size: 11.5, weight: FontWeight.w700, color: AppColors.ink2)),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 10),
          SizedBox(
            height: 30,
            child: Material(
              color: Colors.white,
              shape: const StadiumBorder(side: BorderSide(color: AppColors.evaGreen, width: 1.5)),
              child: InkWell(
                customBorder: const StadiumBorder(),
                onTap: _handleClose,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.smart_toy_outlined, size: 16, color: AppColors.evaGreenDark),
                      const SizedBox(width: 8),
                      Text('Close', style: AppText.chat(size: 11.5, weight: FontWeight.w800, color: AppColors.evaGreenDark)),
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

  // The draft order (`.card` in the composer): items with steppers, the
  // subtotal and Send order.
  Widget _newOrderDrawer() {
    final totalItems = _draftOrderProducts.values.fold(0, (sum, q) => sum + q);
    final itemsText = totalItems == 1 ? '1 item' : '$totalItems items';
    final double subtotal = _draftOrderProducts.entries.fold(0.0, (sum, entry) => sum + (entry.key.price * entry.value));

    Widget stepButton(IconData icon, VoidCallback onTap) => Material(
          color: AppColors.surface2,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: SizedBox(width: 28, height: 28, child: Icon(icon, size: 14, color: AppColors.ink)),
          ),
        );

    return Container(
      width: double.infinity,
      padding: _composerPad(),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: const Color(0xFFE9EFE6)),
          boxShadow: const [BoxShadow(color: Color(0x0A15231A), blurRadius: 2, offset: Offset(0, 1))],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.shopping_bag_outlined, size: 18, color: AppColors.ink),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('New order', style: AppText.chat(size: 14, weight: FontWeight.w800, color: AppColors.ink)),
                      Text('$itemsText · Tunepath Technologies', style: _t3()),
                    ],
                  ),
                ),
                GestureDetector(
                  onTap: _clearDraftOrder,
                  child: Text('Clear', style: AppText.chat(size: 12.5, weight: FontWeight.w800, color: AppColors.evaGreenDark)),
                ),
              ],
            ),
            const SizedBox(height: 10),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 180),
              child: ListView(
                shrinkWrap: true,
                padding: EdgeInsets.zero,
                children: _draftOrderProducts.entries.map((entry) {
                  final p = entry.key;
                  final qty = entry.value;
                  final pal = _productPalette(p);
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Row(
                      children: [
                        Container(
                          width: 38,
                          height: 38,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(color: pal.$1, borderRadius: BorderRadius.circular(12)),
                          clipBehavior: Clip.antiAlias,
                          child: p.image.isNotEmpty
                              ? Image.network(p.image,
                                  width: 38, height: 38, fit: BoxFit.cover, errorBuilder: (_, _, _) => Icon(Icons.inventory_2_outlined, color: pal.$2, size: 16))
                              : Icon(Icons.inventory_2_outlined, color: pal.$2, size: 16),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(p.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.chat(size: 13, weight: FontWeight.w800, color: AppColors.ink)),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.all(2),
                          decoration: BoxDecoration(borderRadius: BorderRadius.circular(999), border: Border.all(color: AppColors.line)),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              stepButton(Icons.remove_rounded, () => _updateDraftQty(p, -1)),
                              const SizedBox(width: 8),
                              Text('$qty', style: AppText.chat(size: 14, weight: FontWeight.w800, color: AppColors.ink)),
                              const SizedBox(width: 8),
                              stepButton(Icons.add_rounded, () => _updateDraftQty(p, 1)),
                            ],
                          ),
                        ),
                        SizedBox(
                          width: 64,
                          child: Text('₹${(p.price * qty).toStringAsFixed(0)}',
                              textAlign: TextAlign.right, style: AppText.chat(size: 14, weight: FontWeight.w800, color: AppColors.ink)),
                        ),
                      ],
                    ),
                  );
                }).toList(),
              ),
            ),
            Row(
              children: [
                Expanded(
                  child: Text.rich(
                    TextSpan(children: [
                      const TextSpan(text: 'Subtotal '),
                      TextSpan(text: '₹${subtotal.toStringAsFixed(0)}', style: const TextStyle(fontWeight: FontWeight.w700)),
                    ]),
                    style: AppText.chat(size: 14, weight: FontWeight.w400, color: AppColors.ink),
                  ),
                ),
                _GreenPill('Send order', height: 38, fontSize: 12.5, padding: const EdgeInsets.symmetric(horizontal: 14), onTap: _sendDraftOrder),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _handleClose() async {
    final session = AppScope.of(context).chat.session;
    final isAgent = session.role == 'agent';

    if (isAgent) {
      final choice = await showDialog<String>(
        context: context,
        builder: (ctx) => _ProtoDialog(
          title: 'Close Conversation',
          children: [
            Text('Do you want to just close the chat or close and move to admin?', style: AppText.chat(size: 12.5, weight: FontWeight.w500, color: AppColors.ink2, height: 1.4)),
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _GreenPill('Close', block: true, onTap: () => Navigator.of(ctx).pop('close')),
                const SizedBox(height: 8),
                _PlainPill('Close and Move to Admin',
                    block: true, background: AppColors.dangerBg, foreground: AppColors.danger, onTap: () => Navigator.of(ctx).pop('admin')),
                const SizedBox(height: 8),
                _PlainPill('Cancel', block: true, onTap: () => Navigator.of(ctx).pop('cancel')),
              ],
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

  // `.emojis`: a white rounded 8-column grid above the message box.
  Widget _emojiPicker() {
    const emojis = ['😀', '😁', '😂', '🤣', '😊', '😍', '😎', '🤩', '👍', '🙏', '🔥', '🎉', '❤️', '✅', '👏', '🙌', '💯', '😅', '🤝', '📦', '💳', '📍', '⏰', '⭐'];
    return Container(
      width: double.infinity,
      padding: _composerPad(last: false),
      child: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18)),
        child: LayoutBuilder(builder: (context, c) {
          final cell = (c.maxWidth - 7 * 4) / 8;
          return Wrap(
            spacing: 4,
            runSpacing: 4,
            children: [
              for (final e in emojis)
                Material(
                  color: Colors.transparent,
                  borderRadius: BorderRadius.circular(10),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => setState(() => _input.text = _input.text + e),
                    child: SizedBox(width: cell, height: 38, child: Center(child: Text(e, style: const TextStyle(fontSize: 21)))),
                  ),
                ),
            ],
          );
        }),
      ),
    );
  }

  // History chats (`.closedbar`): the chat is closed; Send Template re-opens it.
  Widget _sendTemplateBar() {
    return Container(
      width: double.infinity,
      padding: _composerPad(),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20)),
        child: Column(
          children: [
            Text('Chat Conversation closed!', textAlign: TextAlign.center, style: AppText.chat(size: 16, weight: FontWeight.w800, color: AppColors.ink)),
            const SizedBox(height: 6),
            Text('Please send a template to initiate a chat conversation', textAlign: TextAlign.center, style: _t3()),
            const SizedBox(height: 6),
            _GreenPill('Send Template', icon: Icons.cloud_upload_outlined, block: true, onTap: _pickTemplate),
          ],
        ),
      ),
    );
  }

  /// `.sendbtn`: the 48px green circle on the right of the message box.
  Widget _sendCircle({required Widget child, VoidCallback? onTap, Color color = AppColors.evaGreen, String? tooltip}) {
    final btn = Container(
      width: 48,
      height: 48,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        boxShadow: [BoxShadow(color: color.withValues(alpha: 0.35), blurRadius: 14, offset: const Offset(0, 6))],
      ),
      child: Material(
        color: Colors.transparent,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(onTap: onTap, child: Center(child: child)),
      ),
    );
    return tooltip == null ? btn : Tooltip(message: tooltip, child: btn);
  }

  /// `.inbox`: the white rounded message box.
  BoxDecoration get _inboxDecoration => BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(24), boxShadow: _kBarShadow);

  Widget _inputBar() {
    if (_recording) {
      final mins = _recordingDuration ~/ 60;
      final secs = _recordingDuration % 60;
      final timerStr = '$mins:${secs.toString().padLeft(2, '0')}';

      return Container(
        padding: _composerPad(last: false),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            // Delete / cancel
            _sendCircle(
              color: const Color(0xFFEF4444),
              tooltip: 'Cancel recording',
              onTap: _cancelRecording,
              child: const Icon(Icons.delete_outline_rounded, color: Colors.white, size: 20),
            ),
            const SizedBox(width: 8),
            // Recording pill
            Expanded(
              child: Container(
                constraints: const BoxConstraints(minHeight: 48),
                padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
                decoration: _inboxDecoration,
                child: Row(
                  children: [
                    if (!_recordingPaused) const _BlinkingRedDot() else const Icon(Icons.mic_none_rounded, size: 18, color: AppColors.ink3),
                    const SizedBox(width: 10),
                    Text(timerStr, style: AppText.chat(size: 16, weight: FontWeight.w800, color: AppColors.ink)),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(_recordingPaused ? 'Paused' : 'Recording…', overflow: TextOverflow.ellipsis, style: _t3()),
                    ),
                    // Pause / Resume toggle
                    _IconBtn(
                      _recordingPaused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                      background: AppColors.evaGreen50,
                      color: AppColors.evaGreen,
                      iconSize: 18,
                      tooltip: 'Pause or resume',
                      onTap: _togglePauseRecording,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 8),
            // Send button
            _sendCircle(
              tooltip: 'Send voice note',
              onTap: _stopAndSendRecording,
              child: const Icon(Icons.send_rounded, color: Colors.white, size: 20),
            ),
          ],
        ),
      );
    }

    return Container(
      padding: _composerPad(last: false),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Container(
              constraints: const BoxConstraints(minHeight: 48),
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
              decoration: _inboxDecoration,
              child: Row(
                children: [
                  _IconBtn(
                    _showEmoji ? Icons.grid_view_outlined : Icons.sentiment_satisfied_alt_outlined,
                    tooltip: 'Emoji',
                    onTap: () => setState(() => _showEmoji = !_showEmoji),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _input,
                      minLines: 1,
                      maxLines: 4,
                      onChanged: (_) => setState(() {}),
                      onTap: () => setState(() => _showEmoji = false),
                      onSubmitted: (_) => _send(),
                      style: AppText.chat(size: 14, weight: FontWeight.w400, color: AppColors.ink),
                      decoration: InputDecoration(
                        isDense: true,
                        filled: false,
                        contentPadding: const EdgeInsets.symmetric(vertical: 10),
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        hintText: 'Type a message',
                        hintStyle: AppText.chat(size: 14, weight: FontWeight.w400, color: AppColors.ink3),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  _IconBtn(Icons.attach_file_rounded, tooltip: 'Attach', onTap: _openAttachments),
                  const SizedBox(width: 8),
                  _IconBtn(Icons.camera_alt_outlined, tooltip: 'Camera', onTap: _captureAndSendCameraPhoto),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          _sendCircle(
            tooltip: 'Record or send',
            onTap: _sending ? null : (_input.text.trim().isEmpty ? _startRecording : _send),
            child: _sending
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white))
                : Icon(_input.text.trim().isEmpty ? Icons.mic_none_rounded : Icons.send_rounded, color: Colors.white, size: 20),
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
      builder: (ctx) => _ProtoDialog(
        title: 'Download chat',
        children: [
          Text(
            'Export your conversation with ${widget.name} — includes name, phone, timestamps, sender type and full message history.',
            style: AppText.chat(size: 12.5, weight: FontWeight.w500, color: AppColors.ink2, height: 1.5),
          ),
          Row(
            children: [
              Expanded(
                child: _PlainPill(
                  '',
                  height: 56,
                  background: Colors.white,
                  border: AppColors.evaGreen,
                  onTap: () {
                    Navigator.of(ctx).pop();
                    _handleDownload('.TXT');
                  },
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Text('Download', style: AppText.chat(size: 14, weight: FontWeight.w800, color: AppColors.evaGreenDark)),
                    Text('.TXT', style: AppText.chat(size: 11, weight: FontWeight.w800, color: AppColors.evaGreenDark)),
                  ]),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Container(
                  height: 56,
                  decoration: BoxDecoration(gradient: AppColors.buttonGradient, borderRadius: BorderRadius.circular(999), boxShadow: _kGreenGlow),
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(999),
                      onTap: () {
                        Navigator.of(ctx).pop();
                        _handleDownload('.PDF');
                      },
                      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                        Text('Download', style: AppText.chat(size: 14, weight: FontWeight.w800, color: Colors.white).copyWith(shadows: _kOnGreenText)),
                        Text('.PDF', style: AppText.chat(size: 11, weight: FontWeight.w800, color: Colors.white).copyWith(shadows: _kOnGreenText)),
                      ]),
                    ),
                  ),
                ),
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
      builder: (ctx) => _ProtoDialog(
        title: 'Block ${widget.name}?',
        children: [
          Text(
            'Blocked contacts will no longer be able to message you. You can unblock them anytime.',
            style: AppText.chat(size: 12.5, weight: FontWeight.w500, color: AppColors.ink2, height: 1.5),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                _PlainPill('Cancel', height: 38, fontSize: 12.5, onTap: () => Navigator.of(ctx).pop()),
                const SizedBox(width: 8),
                _PlainPill(
                  'Block',
                  height: 38,
                  fontSize: 12.5,
                  background: AppColors.dangerBg,
                  foreground: AppColors.danger,
                  onTap: () {
                    Navigator.of(ctx).pop();
                    _toggleBlockUser(true);
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // `.blockbar`: you blocked this contact, with Unblock.
  Widget _blockedBanner() {
    return Container(
      width: double.infinity,
      padding: _composerPad(),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(color: const Color(0xFFFDE8EC), borderRadius: BorderRadius.circular(18)),
        child: Row(
          children: [
            const Icon(Icons.block_rounded, size: 18, color: AppColors.danger),
            const SizedBox(width: 10),
            Expanded(
              child: Text('You blocked this contact', style: AppText.chat(size: 15, weight: FontWeight.w700, color: AppColors.danger)),
            ),
            const SizedBox(width: 10),
            _GreenPill('Unblock', height: 38, fontSize: 12.5, padding: const EdgeInsets.symmetric(horizontal: 14), onTap: () => _toggleBlockUser(false)),
          ],
        ),
      ),
    );
  }

  // The unsubscribed note, in the same bar on peach.
  Widget _unsubscribedBanner() {
    return Container(
      width: double.infinity,
      padding: _composerPad(),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(color: AppColors.dangerBg, borderRadius: BorderRadius.circular(18)),
        child: Row(
          children: [
            const Icon(Icons.person_outline_rounded, size: 18, color: AppColors.danger),
            const SizedBox(width: 10),
            Expanded(
              child: Text('This User Unsubscribed your Business', style: AppText.chat(size: 15, weight: FontWeight.w700, color: AppColors.danger)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _headerMenu() {
    return PopupMenuButton<String>(
      tooltip: 'More',
      padding: EdgeInsets.zero,
      color: Colors.white,
      surfaceTintColor: Colors.transparent,
      elevation: 8,
      shadowColor: const Color(0x3809180E),
      offset: const Offset(0, 50),
      menuPadding: const EdgeInsets.all(6),
      constraints: const BoxConstraints(minWidth: 200),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: const BorderSide(color: Color(0x0F15231A))),
      child: const SizedBox(
        width: 44,
        height: 44,
        child: Icon(Icons.more_vert_rounded, color: Colors.white, size: 23, shadows: GlassIconButton.onGreenShadow),
      ),
      onSelected: (v) {
        switch (v) {
          case 'mute':
          case 'unmute':
            _toggleMute();
          case 'lead':
            createLeadFromChat(AppScope.of(context), name: widget.name, number: widget.number).then((_) {
              if (!mounted) return;
              setState(() => _isLead = true);
              _snack('Lead created successfully!');
            }).catchError((e) {
              if (mounted) _snack('$e'.replaceFirst('Exception: ', ''));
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
                _checkIsLead();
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
        _mi(_muted ? 'unmute' : 'mute', _muted ? Icons.notifications_none_rounded : Icons.volume_off_outlined, _muted ? 'Unmute' : 'Mute'),
        if (!_isLead)
          _mi('lead', Icons.local_fire_department_outlined, 'Add to Leads'),
        _mi('labels', Icons.sell_outlined, 'Labels'),
        _mi('unread', Icons.chat_bubble_outline_rounded, 'Mark as unread'),
        _mi('export', Icons.file_download_outlined, 'Download chat'),
        const PopupMenuDivider(height: 9, thickness: 1, indent: 6, endIndent: 6, color: AppColors.line2),
        if (_isBlocked)
          _mi('unblock', Icons.check_circle_outline_rounded, 'Unblock', isDanger: false)
        else
          _mi('block', Icons.block_rounded, 'Block', isDanger: true),
      ],
    );
  }

  // `.pmi`: 13.5px semibold, green icon (red for Block).
  PopupMenuItem<String> _mi(String v, IconData icon, String label, {bool isDanger = false}) => PopupMenuItem(
        value: v,
        height: 42,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          children: [
            Icon(icon, size: 18, color: isDanger ? AppColors.danger : AppColors.evaGreen),
            const SizedBox(width: 10),
            Text(
              label,
              style: AppText.chat(
                size: 13.5,
                weight: FontWeight.w700,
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
    return '${d.day.toString().padLeft(2, '0')} ${m[d.month - 1]} ${d.year}';
  }

  // `.daychip`: the white rounded date chip.
  Widget _dayPill(String label) => Center(
        child: Container(
          margin: const EdgeInsets.fromLTRB(0, 6, 0, 12),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(999),
            boxShadow: const [BoxShadow(color: Color(0x0F000000), blurRadius: 1, offset: Offset(0, 1))],
          ),
          child: Text(label, style: AppText.chat(size: 11, weight: FontWeight.w500, color: AppColors.ink3)),
        ),
      );

  // `.notice`: the pale-yellow encryption note with a lock.
  Widget _e2eBanner() => Center(
        child: LayoutBuilder(
          builder: (context, c) => Container(
            constraints: BoxConstraints(maxWidth: c.maxWidth * 0.88),
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
            decoration: BoxDecoration(color: ChatColors.noticeBg, borderRadius: BorderRadius.circular(14)),
            child: Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Padding(
                padding: EdgeInsets.only(top: 1),
                child: Icon(Icons.lock_outline_rounded, size: 14, color: ChatColors.noticeInk),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  'Messages are end-to-end encrypted. No one outside of this chat, not even WhatsApp, can read or listen to them.',
                  textAlign: TextAlign.center,
                  style: AppText.chat(size: 10.5, weight: FontWeight.w400, color: ChatColors.noticeInk, height: 1.35),
                ),
              ),
            ]),
          ),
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
            decoration: _kSheetDecoration,
            constraints: BoxConstraints(maxHeight: MediaQuery.of(sheetCtx).size.height * 0.88),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const _SheetGrab(),
                ProtoSheetHeader('Quick replies', onClose: () => Navigator.of(sheetCtx).pop()),
                Flexible(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(20, 6, 20, MediaQuery.of(sheetCtx).padding.bottom + 28),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Tap to send instantly', style: _t3(size: 12)),
                        const SizedBox(height: 14),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: ['All', 'Text', 'Image', 'File', 'Video'].map((tab) {
                            return ProtoChip(
                              label: tab,
                              selected: activeTab == tab,
                              onTap: () {
                                setSheetState(() {
                                  activeTab = tab;
                                });
                              },
                            );
                          }).toList(),
                        ),
                        const SizedBox(height: 14),
                        _QuickOpt(
                          tile: (AppColors.evaGreen50, AppColors.evaGreen),
                          icon: Icons.add_rounded,
                          title: Text('Add quick reply', style: AppText.chat(size: 15, weight: FontWeight.w800, color: AppColors.ink)),
                          subtitle: Text('Create one for this chat', style: _t3(size: 12)),
                          onTap: () async {
                            final res = await showDialog<Map<String, String>>(
                              context: context,
                              builder: (ctx) {
                                final titleCtrl = TextEditingController();
                                final msgCtrl = TextEditingController();
                                return _ProtoDialog(
                                  title: 'Add quick reply',
                                  children: [
                                    _ProtoField(label: 'Title (shortcut)', controller: titleCtrl),
                                    _ProtoField(label: 'Message text', controller: msgCtrl, maxLines: 3),
                                    Padding(
                                      padding: const EdgeInsets.only(top: 4),
                                      child: Row(
                                        mainAxisAlignment: MainAxisAlignment.end,
                                        children: [
                                          _PlainPill('Cancel', height: 38, fontSize: 12.5, onTap: () => Navigator.of(ctx).pop()),
                                          const SizedBox(width: 8),
                                          _GreenPill(
                                            'Add',
                                            height: 38,
                                            fontSize: 12.5,
                                            padding: const EdgeInsets.symmetric(horizontal: 16),
                                            onTap: () {
                                              if (titleCtrl.text.isNotEmpty && msgCtrl.text.isNotEmpty) {
                                                Navigator.of(ctx).pop({'title': titleCtrl.text, 'message': msgCtrl.text});
                                              }
                                            },
                                          ),
                                        ],
                                      ),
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
                        ),
                        const SizedBox(height: 10),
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
                                return SingleChildScrollView(
                                  child: ProtoEmptyState(icon: Icons.bolt_outlined, title: 'No quick replies found for "$activeTab"'),
                                );
                              }

                              return ListView.separated(
                                shrinkWrap: true,
                                padding: EdgeInsets.zero,
                                itemCount: filtered.length,
                                separatorBuilder: (context, index) => const SizedBox(height: 10),
                                itemBuilder: (context, idx) {
                                  final rep = filtered[idx];
                                  final title = rep['title'] ?? rep['shortcut'] ?? 'Shortcut';
                                  final text = rep['content'] ?? rep['message'] ?? rep['text'] ?? '';
                                  return _QuickOpt(
                                    tile: (const Color(0xFFFFF6ED), const Color(0xFFE28A37)),
                                    icon: Icons.schedule_rounded,
                                    title: Text(title.toString(),
                                        maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.mono(size: 12, weight: FontWeight.w700, color: AppColors.evaGreenDark)),
                                    subtitle: Text(text.toString(),
                                        maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.chat(size: 12, weight: FontWeight.w500, color: AppColors.ink2)),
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
    // `.tsprev`: 13px, line height 1.5; filled values bold green.
    final plain = AppText.chat(size: 13, weight: FontWeight.w400, color: AppColors.ink, height: 1.5);
    final List<InlineSpan> spans = [];
    int start = 0;
    final reg = RegExp(r'\{\{([^}]+)\}\}');
    final matches = reg.allMatches(bodyText);
    for (final m in matches) {
      if (m.start > start) {
        spans.add(TextSpan(
          text: bodyText.substring(start, m.start),
          style: plain,
        ));
      }
      final varName = m.group(1)!.trim();
      final userVal = values[varName] ?? '';
      spans.add(TextSpan(
        text: userVal.isNotEmpty ? userVal : '{{$varName}}',
        style: userVal.isNotEmpty ? plain.copyWith(fontWeight: AppText.chatWeight(FontWeight.w800), color: AppColors.evaGreenDark) : plain,
      ));
      start = m.end;
    }
    if (start < bodyText.length) {
      spans.add(TextSpan(
        text: bodyText.substring(start),
        style: plain,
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
          final bottomPad = keyboard > 0 ? 16.0 : media.padding.bottom + 28;
          return Container(
            margin: EdgeInsets.only(bottom: keyboard),
            decoration: _kSheetDecoration,
            constraints: BoxConstraints(maxHeight: room < media.size.height * 0.88 ? room : media.size.height * 0.88),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const _SheetGrab(),
                if (_sheetMode == 'variables') ...[
                  ProtoSheetHeader(
                    activeVars.isEmpty ? 'Add $mediaLabel' : 'Fill variables',
                    onClose: () => Navigator.of(sheetCtx).pop(),
                    leading: ProtoIconButton(
                      Icons.arrow_back_rounded,
                      tooltip: 'Back to templates',
                      onTap: () {
                        setSheetState(() {
                          _sheetMode = 'list';
                        });
                      },
                    ),
                  ),
                  // The form scrolls between the fixed header and the Use template
                  // button, so the field being typed in stays above the keyboard.
                  Flexible(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // The template's card (page tint): name in mono, then
                          // category · header · variables.
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: AppColors.surface2,
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(color: const Color(0xFFE9EFE6)),
                              boxShadow: const [BoxShadow(color: Color(0x0A15231A), blurRadius: 2, offset: Offset(0, 1))],
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text((active!['name'] ?? 'template').toString(),
                                    maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.mono(size: 15, weight: FontWeight.w700, color: AppColors.ink)),
                                const SizedBox(height: 2),
                                Text(
                                  [
                                    (active['type'] ?? active['category'] ?? 'Marketing').toString(),
                                    if (activeMedia.isNotEmpty) '${mediaLabel[0].toUpperCase()}${mediaLabel.substring(1)} header',
                                    if (activeVars.isNotEmpty) '${activeVars.length} variable${activeVars.length == 1 ? '' : 's'}',
                                  ].join(' · '),
                                  style: _t3(size: 11.5),
                                ),
                              ],
                            ),
                          ),
                          if (activeMedia.isNotEmpty) ...[
                            const SizedBox(height: 14),
                            Text('Header $mediaLabel', style: AppText.chat(size: 12, weight: FontWeight.w800, color: AppColors.ink2)),
                            const SizedBox(height: 6),
                            // `.dropzone`: dashed until a file is uploaded.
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
                              child: CustomPaint(
                                foregroundPainter: mediaUrl != null ? null : const _DashedRRectPainter(color: Color(0xFFC9D2C6), radius: 16),
                                child: Container(
                                  width: double.infinity,
                                  constraints: const BoxConstraints(minHeight: 84),
                                  decoration: BoxDecoration(
                                    color: mediaUrl != null ? const Color(0xFFF5FBEE) : AppColors.surface2,
                                    borderRadius: BorderRadius.circular(16),
                                    border: mediaUrl != null ? Border.all(color: AppColors.evaGreen, width: 1.5) : null,
                                  ),
                                  clipBehavior: Clip.antiAlias,
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    mainAxisAlignment: MainAxisAlignment.center,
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
                                        padding: const EdgeInsets.all(12),
                                        child: uploadingMedia
                                            ? Column(mainAxisSize: MainAxisSize.min, children: [
                                                const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.2, color: AppColors.evaGreen)),
                                                const SizedBox(height: 6),
                                                Text('Uploading…', style: AppText.chat(size: 12.5, weight: FontWeight.w500, color: AppColors.ink3)),
                                              ])
                                            : Column(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  Icon(mediaUrl != null ? Icons.description_outlined : Icons.file_upload_outlined,
                                                      size: 22, color: mediaUrl != null ? AppColors.ink : AppColors.ink3),
                                                  const SizedBox(height: 6),
                                                  mediaUrl != null
                                                      ? Text.rich(
                                                          TextSpan(children: [
                                                            TextSpan(text: mediaName, style: const TextStyle(fontWeight: FontWeight.w700)),
                                                            const TextSpan(text: ' · Change'),
                                                          ]),
                                                          maxLines: 1,
                                                          overflow: TextOverflow.ellipsis,
                                                          textAlign: TextAlign.center,
                                                          style: AppText.chat(size: 12.5, weight: FontWeight.w500, color: AppColors.ink),
                                                        )
                                                      : Text('Upload $mediaLabel', style: AppText.chat(size: 12.5, weight: FontWeight.w500, color: AppColors.ink3)),
                                                ],
                                              ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ],
                          // One field per variable: its {{n}} pill over the box.
                          for (final v in activeVars) ...[
                            const SizedBox(height: 14),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                                decoration: BoxDecoration(color: AppColors.evaGreen50, borderRadius: BorderRadius.circular(999)),
                                child: Text(_templateVarLabel(v), style: AppText.chat(size: 10.5, weight: FontWeight.w800, color: AppColors.evaGreenDark)),
                              ),
                            ),
                            const SizedBox(height: 6),
                            TextFormField(
                              key: ValueKey('tplvar_$v'),
                              initialValue: _variableValues[v] ?? '',
                              onTap: () => setSheetState(() => _selectedVariable = v),
                              onChanged: (val) {
                                setSheetState(() {
                                  _selectedVariable = v;
                                  _variableValues[v] = val;
                                });
                              },
                              style: AppText.chat(size: 14, weight: FontWeight.w500, color: AppColors.ink),
                              decoration: _protoInputDecoration(
                                hint: v.startsWith('{{1}}_action_') ? 'End of the button link' : 'Value for ${_templateVarLabel(v)}',
                              ),
                            ),
                            if (v.startsWith('{{1}}_action_') && _selectedVariable == v) ...[
                              const SizedBox(height: 6),
                              Builder(builder: (_) {
                                final i = int.tryParse(v.substring('{{1}}_action_'.length)) ?? -1;
                                final actions = active['actions'];
                                final a = actions is List && i >= 0 && i < actions.length && actions[i] is Map ? actions[i] as Map : const {};
                                final url = (a['url'] ?? '').toString();
                                final value = (_variableValues[v] ?? '').trim();
                                return Text(
                                  'Link: ${url.replaceAll('{{1}}', value.isEmpty ? '{{1}}' : value)}',
                                  style: _t3(size: 11.5),
                                );
                              }),
                            ],
                          ],
                          if (activeBody.trim().isNotEmpty) ...[
                            const SizedBox(height: 14),
                            Text('Preview', style: AppText.chat(size: 12, weight: FontWeight.w800, color: AppColors.ink2)),
                            const SizedBox(height: 6),
                            // `.tsprev`
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(color: AppColors.evaGreen50, borderRadius: BorderRadius.circular(14)),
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
                  Padding(
                    padding: EdgeInsets.fromLTRB(20, 14, 20, bottomPad),
                    child: _GreenPill(
                      'Use template',
                      block: true,
                      onTap: uploadingMedia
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
                    ),
                  ),
                ] else ...[
                  ProtoSheetHeader('Send a template', onClose: () => Navigator.of(sheetCtx).pop()),
                  const SizedBox(height: 12),
                  // `.ltabs` with each category's count.
                  FutureBuilder<List<Map<String, dynamic>>>(
                    future: templatesFuture,
                    builder: (_, snap) {
                      final all = snap.data;
                      int? count(String label) => all?.where((t) {
                            final cat = (t['type'] ?? t['category'] ?? 'marketing').toString().toLowerCase();
                            return cat.startsWith(label.toLowerCase());
                          }).length;
                      return SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            _categoryTab('Marketing', setSheetState, count: count('Marketing')),
                            const SizedBox(width: 18),
                            _categoryTab('Utility', setSheetState, count: count('Utility')),
                            const SizedBox(width: 18),
                            _categoryTab('Authentication', setSheetState, count: count('Authentication')),
                          ],
                        ),
                      );
                    },
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                    child: ProtoSearchBox(
                      hint: 'Search templates...',
                      onChanged: (val) => setSheetState(() => _searchTemplateQuery = val),
                    ),
                  ),
                  Flexible(
                    child: FutureBuilder<List<Map<String, dynamic>>>(
                      future: templatesFuture,
                      builder: (sheetContext, snap) {
                        if (snap.connectionState == ConnectionState.waiting) {
                          return const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 20),
                            child: SkeletonCards(count: 4, lines: 1, chips: false, padding: EdgeInsets.zero),
                          );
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
                          return SingleChildScrollView(
                            padding: EdgeInsets.only(bottom: bottomPad),
                            child: ProtoEmptyState(
                              icon: Icons.description_outlined,
                              title: _searchTemplateQuery.isNotEmpty ? 'No matches' : 'No templates in this category',
                            ),
                          );
                        }

                        return ListView.separated(
                          shrinkWrap: true,
                          padding: EdgeInsets.fromLTRB(20, 0, 20, bottomPad),
                          itemCount: filtered.length,
                          separatorBuilder: (context, index) => const SizedBox(height: 10),
                          itemBuilder: (context, idx) {
                            final t = filtered[idx];
                            final name = (t['name'] ?? t['templateName'] ?? 'template').toString();
                            final body = _templateBodyText(t);
                            final mediaKind = templateMediaKind(t);
                            final isCarousel = (t['subType'] ?? '').toString().toLowerCase() == 'carousel';

                            final (String type, IconData icon) = switch (mediaKind) {
                              'image' => ('Image', Icons.image_outlined),
                              'video' => ('Video', Icons.play_arrow_outlined),
                              'file' => ('Document', Icons.insert_drive_file_outlined),
                              _ when isCarousel => ('Carousel', Icons.view_carousel_outlined),
                              _ => ('Text', Icons.description_outlined),
                            };

                            void pick() {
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
                            }

                            // `.opt`: tile, mono name + body, type pill and the green arrow.
                            return Material(
                              color: Colors.white,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: const BorderSide(color: AppColors.line, width: 1.5)),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(18),
                                onTap: pick,
                                child: Padding(
                                  padding: const EdgeInsets.all(14),
                                  child: Row(
                                    children: [
                                      Container(
                                        width: 42,
                                        height: 42,
                                        decoration: BoxDecoration(color: AppColors.evaGreen50, borderRadius: BorderRadius.circular(12)),
                                        alignment: Alignment.center,
                                        child: Icon(icon, color: AppColors.evaGreen, size: 18),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.mono(size: 12, weight: FontWeight.w700, color: AppColors.ink)),
                                            const SizedBox(height: 3),
                                            Text(body, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.chat(size: 11.5, weight: FontWeight.w500, color: AppColors.ink2)),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Column(
                                        crossAxisAlignment: CrossAxisAlignment.end,
                                        children: [
                                          ProtoPill(type, pal: ProtoPal.grey),
                                          const SizedBox(height: 6),
                                          Container(
                                            width: 30,
                                            height: 30,
                                            decoration: const BoxDecoration(color: AppColors.evaGreen, shape: BoxShape.circle),
                                            alignment: Alignment.center,
                                            child: const Icon(Icons.chevron_right_rounded, color: Colors.white, size: 18),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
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

  // `.ltabs` button: heading font, grey → ink when on, a short green bar
  // under the active one, and the count in a pale pill.
  Widget _categoryTab(String label, StateSetter setSheetState, {int? count}) {
    final active = _selectedTemplateCategory == label;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => setSheetState(() => _selectedTemplateCategory = label),
      child: Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(label,
                    style: AppText.display(size: 14, weight: FontWeight.w600, letterSpacing: -0.2, color: active ? AppColors.ink : AppColors.ink4)),
                if (count != null) ...[
                  const SizedBox(width: 4),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(color: AppColors.surface2, borderRadius: BorderRadius.circular(999)),
                    child: Text('$count', style: AppText.chat(size: 10.5, weight: FontWeight.w800, color: AppColors.ink2)),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 9),
            Container(
              height: 3,
              width: 28,
              decoration: BoxDecoration(color: active ? AppColors.evaGreen : Colors.transparent, borderRadius: BorderRadius.circular(3)),
            ),
            const SizedBox(height: 3),
          ],
        ),
      ),
    );
  }

  void _openCatalogue() {
    setState(() {
      _showCatalogue = true;
    });
  }

  // `.ordhead`: the brand-gradient order head with the bag and "AskEva".
  Widget _defaultHeaderLogo() {
    return Container(
      height: 70,
      constraints: const BoxConstraints(minWidth: 220),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF56C221), Color(0xFF67CB1D), Color(0xFF95E10F)],
          stops: [0, 0.55, 1],
        ),
      ),
      alignment: Alignment.center,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.shopping_bag_outlined, color: Colors.white, size: 22, shadows: [Shadow(color: Color(0x47235A0C), blurRadius: 2, offset: Offset(0, 1))]),
          const SizedBox(width: 8),
          Text(
            'AskEva',
            style: AppText.chat(size: 13.5, weight: FontWeight.w800, color: Colors.white)
                .copyWith(shadows: const [Shadow(color: Color(0x47235A0C), blurRadius: 2, offset: Offset(0, 1))]),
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

  // `.expcard`: the blue "24-Hour Session Expired" card, with Send Template Message.
  Widget _topErrorCard() {
    final errText = _topError ?? '24-Hour WhatsApp Session Expired';
    final isSessionError = errText.contains('sesison') || errText.contains('session') || errText.contains('24-Hour');
    final displayText = isSessionError
        ? '24-Hour Session Expired — Please send a Template message to re-open the chat window.'
        : errText;

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFE8F1FD),
        borderRadius: BorderRadius.circular(16),
        boxShadow: const [BoxShadow(color: Color(0x1415231A), blurRadius: 8, offset: Offset(0, 2))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.info_outline_rounded, color: Color(0xFF1D4FB8), size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  displayText,
                  style: AppText.chat(size: 12.5, weight: FontWeight.w700, color: const Color(0xFF1D4FB8), height: 1.35),
                ),
              ),
              const SizedBox(width: 8),
              GestureDetector(
                onTap: () => setState(() => _topError = null),
                child: const Icon(Icons.close_rounded, size: 16, color: AppColors.ink3),
              ),
            ],
          ),
          if (isSessionError) ...[
            const SizedBox(height: 8),
            _GreenPill(
              'Send Template Message',
              height: 38,
              fontSize: 12.5,
              block: true,
              onTap: () {
                setState(() => _topError = null);
                _pickTemplate();
              },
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
      _snack(_sendErrorText(e));
    } finally {
      setState(() => _sending = false);
    }
  }

  /// The server refuses sends outside the 24-hour window with "No sesison
  /// opened !!!" (its spelling).
  static bool _isSessionError(Object e) {
    final t = e.toString().toLowerCase();
    return t.contains('sesison') || t.contains('session opened') || t.contains('no session');
  }

  String _sendErrorText(Object e) => _isSessionError(e)
      ? "The customer's 24-hour WhatsApp window is closed. Send a template to reopen the chat."
      : e.toString().replaceFirst('Exception: ', '');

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

    // The prototype's "Order details" sheet: the shop with its status pill,
    // each item on a paper tile, the totals and Continue to pay.
    Widget kvRow(String label, String value, {Color? valueColor, bool total = false, bool last = false}) => Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(border: last ? null : const Border(bottom: BorderSide(color: AppColors.line2))),
          child: Row(
            children: [
              Expanded(
                child: Text(label,
                    style: AppText.chat(size: total ? 14 : 13, weight: total ? FontWeight.w800 : FontWeight.w500, color: total ? AppColors.ink : AppColors.ink3)),
              ),
              Text(value, style: AppText.chat(size: total ? 14 : 13, weight: total ? FontWeight.w800 : FontWeight.w800, color: valueColor ?? AppColors.ink)),
            ],
          ),
        );

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        decoration: _kSheetDecoration,
        constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.88),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _SheetGrab(),
            ProtoSheetHeader('Order details', onClose: () => Navigator.of(ctx).pop()),
            Flexible(
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(20, 12, 20, MediaQuery.of(ctx).padding.bottom + 28),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 46,
                          height: 46,
                          alignment: Alignment.center,
                          decoration: const BoxDecoration(color: AppColors.evaGreen50, shape: BoxShape.circle),
                          child: const Icon(Icons.shopping_bag_outlined, color: AppColors.evaGreen, size: 22),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Tunepath Technologies', style: AppText.chat(size: 16, weight: FontWeight.w800, color: AppColors.ink)),
                              Text('Order #${referenceId.substring(0, referenceId.length.clamp(0, 8))}', style: _t3(size: 11.5)),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        const ProtoPill('Awaiting payment', pal: ProtoPal.amber),
                      ],
                    ),
                    const SizedBox(height: 14),
                    for (final it in items) ...[
                      Row(
                        children: [
                          Container(
                            width: 40,
                            height: 40,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(color: AppColors.surface3, borderRadius: BorderRadius.circular(12)),
                            child: const Icon(Icons.inventory_2_outlined, color: AppColors.ink, size: 18),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(it.name, style: AppText.chat(size: 13, weight: FontWeight.w800, color: AppColors.ink)),
                                Text('Qty ${it.qty} · ${_fmtRs(it.price)}', style: _t3()),
                              ],
                            ),
                          ),
                          Text(_fmtRs(it.price * it.qty), style: AppText.chat(size: 14, weight: FontWeight.w800, color: AppColors.ink)),
                        ],
                      ),
                      const SizedBox(height: 14),
                    ],
                    kvRow('Subtotal', _fmtRs(subtotal)),
                    if (shipping > 0) kvRow('Shipping', _fmtRs(shipping)),
                    if (tax > 0) kvRow('Tax', _fmtRs(tax)),
                    if (discount > 0) kvRow('Discount', '-${_fmtRs(discount)}', valueColor: AppColors.danger),
                    kvRow('Total', _fmtRs(totalAmount), total: true, last: true),
                    if (kInAppPayments) ...[
                      const SizedBox(height: 14),
                      _GreenPill(
                        'Continue to pay - ${_fmtRs(totalAmount)}',
                        block: true,
                        onTap: () {
                          Navigator.of(ctx).pop();
                          _launchPayUCheckout(totalAmount);
                        },
                      ),
                    ],
                  ],
                ),
              ),
            ),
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
    return _wrap(m, _highlightText(m.text.isEmpty ? '[${m.type}]' : m.text, _searchQ, _msgText(), message: m));
  }

  /// Common bubble shell (`.msg`) with timestamp + ticks, reactions trigger and picker.
  Widget _wrap(MessageDto m, Widget child) {
    final bubbleContainer = GestureDetector(
      onLongPress: () {
        setState(() {
          _reactingMessageId = _reactingMessageId == m.id ? null : m.id;
        });
      },
      child: Container(
        constraints: BoxConstraints(maxWidth: _bubbleMaxWidth),
        padding: const EdgeInsets.fromLTRB(11, 8, 11, 6),
        decoration: _bubbleDecoration(m),
        child: IntrinsicWidth(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              child,
              const SizedBox(height: 2),
              _metaRow(m),
            ],
          ),
        ),
      ),
    );

    return _wrapWithReactions(m, bubbleContainer);
  }

  /// Bubbles take at most 82% of the message column (`.mwrap`).
  double get _bubbleMaxWidth => (MediaQuery.sizeOf(context).width - 24) * 0.82;

  /// The bubble the in-chat search is on gets an amber ring (`.msg.cur`).
  bool _isCurrentSearchHit(MessageDto m) =>
      _searching &&
      _searchOccurrences.isNotEmpty &&
      _searchMatchIndex >= 0 &&
      _searchMatchIndex < _searchOccurrences.length &&
      _searchOccurrences[_searchMatchIndex].message.id == m.id;

  BoxDecoration _bubbleDecoration(MessageDto m, {BorderRadius? radius}) => BoxDecoration(
        color: m.outgoing ? ChatColors.outBubble : AppColors.waBubbleIn,
        borderRadius: radius ?? _bubbleRadius(m.outgoing),
        boxShadow: _isCurrentSearchHit(m) ? const [BoxShadow(color: Color(0xFFF59E0B), spreadRadius: 2)] : _kBubbleShadow,
      );

  /// `.meta`: the time (10px, muted) and the delivery tick, bottom right.
  Widget _metaRow(MessageDto m) => Align(
        alignment: Alignment.bottomRight,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            Text(_fmt(m.timestamp, m.rawJson), style: AppText.chat(size: 10, weight: FontWeight.w400, color: AppColors.ink3, height: 1.45)),
            if (m.outgoing) ...[
              const SizedBox(width: 4),
              _tick(m),
            ],
          ],
        ),
      );

  // `.reactbar`: a white pill of quick reactions above the bubble.
  Widget _buildReactionPickerBar(MessageDto m) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(999),
        boxShadow: const [BoxShadow(color: Color(0x3309180E), blurRadius: 24, offset: Offset(0, 8))],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final emoji in _quickReactions) ...[
            GestureDetector(
              onTap: () => _toggleReaction(m, emoji),
              child: Container(
                width: 34,
                height: 34,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: m.reactions.contains(emoji) ? AppColors.evaGreen50 : Colors.transparent,
                  shape: BoxShape.circle,
                ),
                child: Text(emoji, style: const TextStyle(fontSize: 19)),
              ),
            ),
            const SizedBox(width: 2),
          ],
          GestureDetector(
            onTap: () => _showAllReactionsSheet(m),
            child: const SizedBox(
              width: 34,
              height: 34,
              child: Icon(Icons.add_rounded, size: 18, color: AppColors.ink),
            ),
          ),
        ],
      ),
    );
  }

  // `.rbadge`: the reactions under a bubble — each emoji once, then the count.
  Widget _buildReactionBadge(MessageDto m) {
    if (m.reactions.isEmpty) return const SizedBox.shrink();
    final unique = <String>{...m.reactions};

    return GestureDetector(
      onTap: () {
        setState(() {
          _reactingMessageId = _reactingMessageId == m.id ? null : m.id;
        });
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(999),
          boxShadow: const [BoxShadow(color: Color(0x26000000), blurRadius: 3, offset: Offset(0, 1))],
        ),
        child: Text(
          '${unique.join()}${m.reactions.length > 1 ? ' ${m.reactions.length}' : ''}',
          style: AppText.chat(size: 12, weight: FontWeight.w500, color: AppColors.ink2),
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
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return Container(
          decoration: _kSheetDecoration,
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const _SheetGrab(),
                ProtoSheetHeader('React to message', onClose: () => Navigator.pop(ctx)),
                // `.emojis`: an 8-column grid.
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
                  child: LayoutBuilder(builder: (context, c) {
                    final cell = (c.maxWidth - 7 * 4) / 8;
                    return Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      children: [
                        for (final e in extraEmojis)
                          GestureDetector(
                            onTap: () {
                              Navigator.pop(ctx);
                              _toggleReaction(m, e);
                            },
                            child: Container(
                              width: cell,
                              height: 38,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: m.reactions.contains(e) ? AppColors.evaGreen50 : Colors.transparent,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(e, style: const TextStyle(fontSize: 21)),
                            ),
                          ),
                      ],
                    );
                  }),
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
        margin: const EdgeInsets.only(bottom: 6),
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
              // Tucked 6px up into the bubble's bottom edge.
              Transform.translate(
                offset: const Offset(0, -6),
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
        textStyle: AppText.chat(size: 12.5, color: Colors.white, weight: FontWeight.w500),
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
            // `.failed`: a white circle with a red ring and "!".
            child: Container(
              width: 18,
              height: 18,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
                border: Border.all(color: const Color(0xFFEF4444), width: 1.5),
              ),
              child: Text('!', style: AppText.chat(size: 10, weight: FontWeight.w800, color: const Color(0xFFEF4444), height: 1)),
            ),
          ),
        ),
      );
    }

    switch (m.status.toLowerCase().trim()) {
      case 'sending':
      case 'pending':
        return const Icon(Icons.schedule_rounded, size: 14, color: AppColors.ink3);
      case 'read':
        return const Icon(Icons.done_all_rounded, size: 15, color: AppColors.waTickBlue);
      case 'delivered':
        return const Icon(Icons.done_all_rounded, size: 15, color: AppColors.ink3);
      default: // sent
        return const Icon(Icons.done_rounded, size: 15, color: AppColors.ink3);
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

  // `.media.img` / `.media.vid`: a 220px picture (170 tall) or video tile
  // (130 tall) with 10px corners, the caption under it.
  Widget _mediaBubble(MessageDto m, IconData icon, String label, {bool tall = true}) {
    final url = _getMediaUrl(m);
    final hasUrl = url.isNotEmpty;
    final isVideo = m.type.toLowerCase().contains('video');
    final double height = tall ? 170 : 130;

    final placeholder = Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFFE8F1FD), Color(0xFFC9DDF8)]),
      ),
      alignment: Alignment.center,
      child: const Icon(Icons.image_outlined, size: 28, color: Color(0xFF1D5FBF)),
    );

    final Widget media = isVideo
        ? Stack(
            fit: StackFit.expand,
            children: [
              const ColoredBox(color: Color(0xFF15231A)),
              const Center(child: Icon(Icons.play_arrow_outlined, color: Colors.white, size: 34)),
              Positioned(
                bottom: 8,
                left: 8,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  decoration: BoxDecoration(color: const Color(0x8C000000), borderRadius: BorderRadius.circular(999)),
                  child: Text('Video', style: AppText.chat(size: 10.5, weight: FontWeight.w800, color: Colors.white)),
                ),
              ),
            ],
          )
        : hasUrl
            ? Image.network(url, fit: BoxFit.cover, errorBuilder: (_, _, _) => placeholder)
            : placeholder;

    return _wrap(
      m,
      GestureDetector(
        onTap: () => openMedia(context, url, kind: isVideo ? MediaKind.video : MediaKind.image, fileName: _getFileName(m)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(width: 220, height: height, child: media),
            ),
            if (m.text.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: SizedBox(width: 220, child: _highlightText(m.text, _searchQ, _msgText(), message: m)),
              ),
          ],
        ),
      ),
    );
  }

  // Voice note: the green play circle, a waveform and the length.
  Widget _voiceBubble(MessageDto m) {
    return _wrap(
      m,
      Row(mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: 36,
          height: 36,
          alignment: Alignment.center,
          decoration: const BoxDecoration(color: AppColors.evaGreen, shape: BoxShape.circle),
          child: const Icon(Icons.play_arrow_outlined, size: 20, color: Colors.white),
        ),
        const SizedBox(width: 8),
        SizedBox(
          width: 124,
          child: Row(children: [
            for (var i = 0; i < 22; i++) ...[
              if (i > 0) const SizedBox(width: 2),
              Container(
                width: 3,
                height: 6.0 + ((i * 7) % 16),
                decoration: BoxDecoration(color: AppColors.evaGreen.withValues(alpha: 0.7), borderRadius: BorderRadius.circular(2)),
              ),
            ],
          ]),
        ),
        const SizedBox(width: 8),
        Text('0:14', style: _t3(size: 11)),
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
      VoiceMessagePlayer(url: url),
    );
  }

  // `.docrow`: a frosted row with the red file tile, the name and "PDF · Tap to view".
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
        child: Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(10)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: const Color(0xFFFDEAE3), borderRadius: BorderRadius.circular(12)),
                child: const Icon(Icons.description_outlined, size: 18, color: Color(0xFFC2410C)),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 170),
                      child: _highlightText(
                        name,
                        _searchQ,
                        AppText.chat(size: 12.5, weight: FontWeight.w800, color: _kMsgInk, height: 1.45),
                        message: m,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Text(meta, style: _t3()),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // `.mapbox`: a striped green map tile with a red pin, the place under it.
  Widget _locationBubble(MessageDto m) {
    return _wrap(
      m,
      Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: const SizedBox(
            width: 220,
            height: 110,
            child: CustomPaint(
              painter: _MapStripesPainter(),
              child: Center(child: Icon(Icons.location_on_outlined, size: 28, color: Color(0xFFDC2626))),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: SizedBox(
            width: 220,
            child: _highlightText(m.text.isEmpty ? 'Shared location' : m.text, _searchQ, _msgText(), message: m),
          ),
        ),
      ]),
    );
  }

  Widget _contactBubble(MessageDto m) {
    return _wrap(
      m,
      Row(mainAxisSize: MainAxisSize.min, children: [
        _ProtoAvatar(initials: _initials(m.text.isEmpty ? 'Contact' : m.text), size: 38),
        const SizedBox(width: 10),
        Flexible(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            _highlightText(m.text.isEmpty ? 'Contact card' : m.text, _searchQ, _msgText(weight: FontWeight.w800), message: m),
            Text('Tap to view contact', style: _t3()),
          ]),
        ),
      ]),
    );
  }

  Widget _pollBubble(MessageDto m) {
    final opts = ['Yes, interested', 'Maybe later', 'No thanks'];
    const pct = [60, 30, 10];
    return _wrap(
      m,
      SizedBox(
        width: 220,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          _highlightText(m.text.isEmpty ? 'Poll' : m.text, _searchQ, _msgText(weight: FontWeight.w800), message: m),
          for (var i = 0; i < opts.length; i++) ...[
            const SizedBox(height: 6),
            Row(children: [
              Expanded(child: Text(opts[i], style: AppText.chat(size: 12, weight: FontWeight.w400, color: _kMsgInk))),
              Text('${pct[i]}%', style: AppText.chat(size: 12, weight: FontWeight.w800, color: _kMsgInk)),
            ]),
            const SizedBox(height: 2),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(value: pct[i] / 100, minHeight: 6, backgroundColor: AppColors.surface3, color: AppColors.evaGreen),
            ),
          ],
        ]),
      ),
    );
  }

  Widget _paymentBubble(MessageDto m) {
    return _wrap(
      m,
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Row(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.currency_rupee_rounded, size: 18, color: _kMsgInk),
          const SizedBox(width: 8),
          Text('Payment request', style: _msgText(weight: FontWeight.w800)),
        ]),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: _highlightText(
            m.text.isEmpty ? '₹ 499.00' : m.text,
            _searchQ,
            AppText.display(size: 19, weight: FontWeight.w700, color: _kMsgInk, letterSpacing: -0.2, height: 1.45),
            message: m,
          ),
        ),
        Container(
          margin: const EdgeInsets.only(top: 4),
          padding: const EdgeInsets.symmetric(vertical: 9),
          alignment: Alignment.center,
          decoration: BoxDecoration(color: AppColors.evaGreen, borderRadius: BorderRadius.circular(10)),
          child: Text('Pay now', style: AppText.chat(size: 13.5, weight: FontWeight.w800, color: Colors.white)),
        ),
      ]),
    );
  }

  Widget _feedbackBubble(MessageDto m) {
    return _wrap(
      m,
      Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        _highlightText(m.text.isEmpty ? 'How was your experience?' : m.text, _searchQ, _msgText(), message: m),
        Row(mainAxisSize: MainAxisSize.min, children: [
          for (var i = 0; i < 5; i++)
            Padding(
              padding: const EdgeInsets.only(right: 2),
              child: Icon(Icons.star_rounded, size: 16, color: i < 4 ? AppColors.warning : const Color(0xFFD2DACF)),
            ),
        ]),
      ]),
    );
  }

  // `.syspill`: a green-tint note in the middle of the chat.
  Widget _systemBubble(MessageDto m) => Center(
        child: Container(
          margin: const EdgeInsets.fromLTRB(0, 6, 0, 12),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(color: AppColors.evaGreen50, borderRadius: BorderRadius.circular(999)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.error_outline_rounded, size: 14, color: AppColors.evaGreenDark),
            const SizedBox(width: 6),
            Flexible(
              child: _highlightText(
                m.text.isEmpty ? 'Reminder' : m.text,
                _searchQ,
                AppText.chat(size: 11.5, weight: FontWeight.w700, color: AppColors.evaGreenDark),
                message: m,
              ),
            ),
          ]),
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

    // `.msg` with the brand head (`.ordhead`): the item's picture, or the
    // green AskEva head; then ORDER #…, the items, the total and the links.
    final Widget head = imgUrl.isEmpty
        ? _defaultHeaderLogo()
        : GestureDetector(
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
                errorBuilder: (_, _, _) => _defaultHeaderLogo(),
              ),
            ),
          );

    final bubbleContainer = GestureDetector(
      onLongPress: () {
        setState(() {
          _reactingMessageId = _reactingMessageId == m.id ? null : m.id;
        });
      },
      child: Container(
        width: _bubbleMaxWidth,
        padding: const EdgeInsets.fromLTRB(7, 6, 7, 6),
        decoration: _bubbleDecoration(m),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(borderRadius: BorderRadius.circular(10), child: head),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(height: 6),
                  Text('ORDER #$orderLabel', style: _t3(weight: FontWeight.w800).copyWith(letterSpacing: 0.4)),
                  _highlightText(titleText, _searchQ, _msgText(weight: FontWeight.w800), message: m),
                  Text(itemsText, style: _t3()),
                  const SizedBox(height: 4),
                  Text('Total ${_fmtRs(totalAmount)}', style: _msgText(weight: FontWeight.w800)),
                  _MsgLinkRow(label: kInAppPayments ? 'Review and pay' : 'View order', fontSize: 13.5, onTap: () => _showOrderDetailsSheet(m)),
                  if (kInAppPayments) _MsgLinkRow(label: 'Pay now', fontSize: 13.5, onTap: () => _launchPayUCheckout(totalAmount)),
                  const SizedBox(height: 2),
                  _metaRow(m),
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

    // A `.msg` with the catalog row (bag tile or the featured product, the
    // title and subtitle), the message, and View catalog / View items.
    final bubbleContainer = GestureDetector(
      onLongPress: () => setState(() => _reactingMessageId = _reactingMessageId == m.id ? null : m.id),
      child: Container(
        constraints: BoxConstraints(maxWidth: _bubbleMaxWidth),
        padding: const EdgeInsets.fromLTRB(11, 8, 11, 6),
        decoration: _bubbleDecoration(m),
        child: IntrinsicWidth(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: SizedBox(
                    width: 46,
                    height: 46,
                    child: thumb != null && thumb.image.isNotEmpty
                        ? Image.network(thumb.image, fit: BoxFit.cover, errorBuilder: (_, _, _) => _catalogIcon())
                        : _catalogIcon(),
                  ),
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: _msgText(weight: FontWeight.w800)),
                      Text(subtitle, style: _t3().copyWith(height: 1.45)),
                    ],
                  ),
                ),
              ]),
              if (m.text.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: _highlightText(m.text, _searchQ, _msgText(), message: m),
                ),
              if (footer.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(footer, style: _t3()),
                ),
              _MsgLinkRow(
                label: buttonLabel,
                icon: isMpm ? Icons.list_rounded : null,
                fontSize: 13.5,
                onTap: () => _showCatalogTemplateItems(title, sections),
              ),
              const SizedBox(height: 2),
              _metaRow(m),
            ],
          ),
        ),
      ),
    );
    return _wrapWithReactions(m, bubbleContainer);
  }

  // The catalog's bag tile (cream, brown bag).
  Widget _catalogIcon() => Container(
        color: const Color(0xFFFDF1DD),
        alignment: Alignment.center,
        child: const Icon(Icons.shopping_bag_outlined, size: 22, color: Color(0xFF8A5A00)),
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
        decoration: _kSheetDecoration,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _SheetGrab(),
            ProtoSheetHeader(title, onClose: () => Navigator.of(ctx).pop()),
            Flexible(
              child: groups.every((g) => g.$2.isEmpty)
                  ? Padding(
                      padding: EdgeInsets.fromLTRB(20, 12, 20, 28 + MediaQuery.of(ctx).padding.bottom),
                      child: const ProtoEmptyState(icon: Icons.inventory_2_outlined, title: 'No products to show.'),
                    )
                  : ListView(
                      shrinkWrap: true,
                      padding: EdgeInsets.fromLTRB(20, 12, 20, 28 + MediaQuery.of(ctx).padding.bottom),
                      children: [
                        for (final (section, items) in groups) ...[
                          if (section.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 4, bottom: 8),
                              child: Text(section, style: AppText.display(size: 15, weight: FontWeight.w700, color: AppColors.ink)),
                            ),
                          for (final (id, p) in items)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 14),
                              child: Row(children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(12),
                                  child: SizedBox(
                                    width: 44,
                                    height: 44,
                                    child: p != null && p.image.isNotEmpty
                                        ? Image.network(p.image, fit: BoxFit.cover, errorBuilder: (_, _, _) => _productTile(p))
                                        : (p != null ? _productTile(p) : _catalogIcon()),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(p?.name.isNotEmpty == true ? p!.name : id,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: AppText.chat(size: 13, weight: FontWeight.w800, color: AppColors.ink)),
                                      if (p != null && p.price > 0)
                                        Text('${p.currency.isEmpty || p.currency == 'INR' ? '₹' : '${p.currency} '}${p.price.toStringAsFixed(2)}', style: _t3()),
                                    ],
                                  ),
                                ),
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

  /// A product without a picture: its colour tile with a box.
  Widget _productTile(ProductDto p, {double iconSize = 18}) {
    final pal = _productPalette(p);
    return Container(color: pal.$1, alignment: Alignment.center, child: Icon(Icons.inventory_2_outlined, size: iconSize, color: pal.$2));
  }

  /// A template's media header above its text, as on WhatsApp and the web
  /// (`.tphead`): the image (tap to open), a video tile, or the document with
  /// its name.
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
                    height: 120,
                    width: double.infinity,
                    child: SkeletonView(children: [SkeletonBox(height: 120, radius: 0)]),
                  ),
            errorBuilder: (_, _, _) => Container(
              height: 120,
              decoration: const BoxDecoration(
                gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFFFDF1DD), Color(0xFFF9D9A8)]),
              ),
              alignment: Alignment.center,
              child: const Icon(Icons.image_outlined, size: 28, color: Color(0xFF8A5A00)),
            ),
          ),
        );
      case 'video':
        media = Container(
          height: 120,
          width: double.infinity,
          color: const Color(0xFF15231A),
          alignment: Alignment.center,
          child: const Icon(Icons.play_arrow_outlined, color: Colors.white, size: 34),
        );
      default: // file
        media = Container(
          width: double.infinity,
          constraints: const BoxConstraints(minHeight: 52),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          color: const Color(0xFFFDEAE3),
          child: Row(children: [
            const Icon(Icons.description_outlined, size: 22, color: Color(0xFFC2410C)),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                fileName.isNotEmpty ? fileName : 'Document',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: AppText.chat(size: 12, weight: FontWeight.w800, color: const Color(0xFFC2410C)),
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
        padding: const EdgeInsets.only(bottom: 8),
        child: ClipRRect(borderRadius: BorderRadius.circular(10), child: media),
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

    // The prototype's template bubble (`tplBubble`): a `.msg` up to 260px
    // wide — media head, bold header, body, footer, time, then the buttons
    // (`.tpbtn`) under hairlines.
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (headerKind.isNotEmpty)
          _templateHeaderMedia(headerKind, headerMedia, (template['filename'] ?? '').toString()),
        if (headerText.isNotEmpty &&
            headerText.toLowerCase() != 'interactive' &&
            headerText.toLowerCase() != 'template' &&
            headerText != m.text) ...[
          _highlightText(headerText, _searchQ, _msgText(weight: FontWeight.w800), message: m),
          const SizedBox(height: 4),
        ],
        _highlightText(
          m.text.isEmpty ? (headerText.isNotEmpty ? headerText : 'Template message') : m.text,
          _searchQ,
          _msgText(),
          message: m,
        ),
        if (footerText.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(footerText, style: _t3()),
        ],
        const SizedBox(height: 2),
        _metaRow(m),
        for (final btn in m.buttons)
          _MsgLinkRow(
            icon: switch (btn.type) {
              'phone' => Icons.phone_outlined,
              'url' => Icons.link_rounded,
              'flow' => Icons.edit_outlined,
              _ => Icons.reply_rounded,
            },
            labelWidget: _highlightText(
              btn.text,
              _searchQ,
              AppText.chat(size: 13, weight: FontWeight.w800, color: _kLinkBlue),
              message: m,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            onTap: () {
              setState(() {
                _input.text = btn.text;
              });
            },
          ),
      ],
    );

    final bubbleContainer = GestureDetector(
      onLongPress: () {
        setState(() {
          _reactingMessageId = _reactingMessageId == m.id ? null : m.id;
        });
      },
      child: Container(
        // Media heads take the full 260px; text-only bubbles fit their text.
        width: headerKind.isNotEmpty ? 260 : null,
        constraints: const BoxConstraints(maxWidth: 260),
        padding: const EdgeInsets.fromLTRB(11, 8, 11, 6),
        decoration: _bubbleDecoration(m),
        child: headerKind.isNotEmpty ? content : IntrinsicWidth(child: content),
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

/// The attachment sheet (`Send`): round tinted tiles in a 3-column grid —
/// Document / Picture / Video / Audio / Template / Quick Reply / Catalogue.
class _AttachmentSheet extends StatelessWidget {
  final VoidCallback onCatalogue;
  final void Function(String type, String label) onPick;
  const _AttachmentSheet({required this.onCatalogue, required this.onPick});

  @override
  Widget build(BuildContext context) {
    final items = <(IconData, String, Color, Color, VoidCallback?)>[
      (Icons.description_outlined, 'Document', const Color(0xFFF1ECFB), const Color(0xFF5B3FA8), () => onPick('document', 'Document')),
      (Icons.image_outlined, 'Picture', const Color(0xFFE8F1FD), const Color(0xFF1D5FBF), () => onPick('image', 'Photo')),
      (Icons.videocam_outlined, 'Video', const Color(0xFFFDEAE3), const Color(0xFFA33415), () => onPick('video', 'Video')),
      (Icons.music_note_outlined, 'Audio', const Color(0xFFE3F2FB), const Color(0xFF155F86), () => onPick('audio', 'Audio')),
      (Icons.note_add_outlined, 'Template', const Color(0xFFE0F5F2), const Color(0xFF0E8779), () => onPick('template', 'Template')),
      (Icons.bolt_outlined, 'Quick Reply', const Color(0xFFFDF1DD), const Color(0xFF8A5A00), () => onPick('text', 'Quick reply')),
      (Icons.shopping_bag_outlined, 'Catalogue', const Color(0xFFF1FBE7), const Color(0xFF44A019), onCatalogue),
    ];
    return Container(
      decoration: _kSheetDecoration,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _SheetGrab(),
          ProtoSheetHeader('Send', onClose: () => Navigator.of(context).pop()),
          Padding(
            padding: EdgeInsets.fromLTRB(20, 12, 20, MediaQuery.of(context).padding.bottom + 28),
            child: LayoutBuilder(builder: (context, c) {
              final cell = (c.maxWidth - 2 * 8) / 3;
              return Wrap(
                spacing: 8,
                runSpacing: 8,
                children: items.map((it) {
                  return SizedBox(
                    width: cell,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        if (it.$5 != null) {
                          it.$5!();
                        } else {
                          Navigator.of(context).pop();
                        }
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Column(
                          children: [
                            Container(
                              width: 58,
                              height: 58,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(color: it.$3, shape: BoxShape.circle),
                              child: Icon(it.$1, color: it.$4, size: 22),
                            ),
                            const SizedBox(height: 8),
                            Text(it.$2, style: AppText.chat(size: 12, weight: FontWeight.w700, color: AppColors.ink)),
                          ],
                        ),
                      ),
                    ),
                  );
                }).toList(),
              );
            }),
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
    // `.catpanel`: a white panel above the message box with a hairline on top.
    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: AppColors.line2)),
      ),
      // Never more than ~60% of the screen; the content scrolls if that's
      // short (small phones, split screen) instead of overflowing.
      constraints: BoxConstraints(maxHeight: media.size.height * 0.6),
      child: SingleChildScrollView(
      padding: const EdgeInsets.all(12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 36, height: 36, alignment: Alignment.center,
                decoration: BoxDecoration(color: const Color(0xFFFDF1DD), borderRadius: BorderRadius.circular(12)),
                child: const Icon(Icons.shopping_bag_outlined, size: 18, color: Color(0xFF8A5A00)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Catalogue', style: AppText.chat(size: 16, weight: FontWeight.w800, color: AppColors.ink)),
                    Text(
                      _loading ? 'Loading products…' : '${filteredProducts.length} product${filteredProducts.length == 1 ? '' : 's'} available',
                      style: _t3(),
                    ),
                  ],
                ),
              ),
              _IconBtn(Icons.close_rounded, iconSize: 18, tooltip: 'Close', onTap: widget.onClose ?? () => Navigator.of(context).pop()),
            ],
          ),
          const SizedBox(height: 8),
          Text('Drag a product into the chat, or tap + to build an order', style: _t3()),
          const SizedBox(height: 8),
          if (_loading)
            SizedBox(
              height: 160,
              // Product cards (image, name, price); extra cards wrap below and are clipped.
              child: SkeletonView(children: [
                Wrap(spacing: 10, children: [
                  for (var i = 0; i < 6; i++)
                    const SizedBox(
                      width: 132,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SkeletonBox(height: 82, radius: 16),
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
                  style: AppText.chat(size: 13, weight: FontWeight.w500, color: AppColors.ink3),
                ),
              ),
            )
          else
            SizedBox(
              height: 160,
              child: ListView.separated(
                physics: const BouncingScrollPhysics(),
                scrollDirection: Axis.horizontal,
                itemCount: filteredProducts.length,
                separatorBuilder: (_, _) => const SizedBox(width: 10),
                itemBuilder: (context, i) {
                  final p = filteredProducts[i];
                  final pal = _productPalette(p);
                  final tile = Container(
                    color: pal.$1,
                    alignment: Alignment.center,
                    child: Icon(Icons.inventory_2_outlined, size: 24, color: pal.$2),
                  );
                  // `.pcard`
                  final card = Container(
                    width: 132,
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: AppColors.line2),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: SizedBox(
                            height: 74,
                            width: double.infinity,
                            child: p.image.isNotEmpty
                                ? Image.network(p.image, fit: BoxFit.cover, errorBuilder: (_, _, _) => tile)
                                : tile,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Expanded(
                          child: Text(p.name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: AppText.chat(size: 11.5, weight: FontWeight.w800, color: AppColors.ink, height: 1.25)),
                        ),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            Expanded(
                              child: Text('₹${p.price.toStringAsFixed(0)}',
                                  maxLines: 1, style: AppText.display(size: 13, weight: FontWeight.w700, color: AppColors.ink, letterSpacing: -0.2)),
                            ),
                            Material(
                              color: AppColors.evaGreen,
                              shape: const CircleBorder(),
                              child: InkWell(
                                customBorder: const CircleBorder(),
                                onTap: () {
                                  widget.onSendProduct(p);
                                },
                                child: const SizedBox(width: 28, height: 28, child: Icon(Icons.add_rounded, size: 16, color: Colors.white)),
                              ),
                            ),
                          ],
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
                          height: 160,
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
          color: Color(0xFFEF4444),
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
            style: AppText.chat(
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
/// Also plays Lead › Notes audio.
class VoiceMessagePlayer extends StatefulWidget {
  final String url;
  /// Chat bubbles use 236; narrower hosts (e.g. a note card) pass their own.
  final double width;
  const VoiceMessagePlayer({super.key, required this.url, this.width = 236});

  @override
  State<VoiceMessagePlayer> createState() => _VoiceMessagePlayerState();
}

class _VoiceMessagePlayerState extends State<VoiceMessagePlayer> {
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
    // Inline audio (older notes): audioplayers decodes data URIs itself.
    if (url.startsWith('data:')) return UrlSource(url);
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
    if (path.endsWith('.webm')) return 'audio/webm';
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
        width: widget.width < 220 ? widget.width : 220,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline_rounded, size: 18, color: AppColors.danger),
            const SizedBox(width: 8),
            Expanded(child: Text(_error!, style: AppText.chat(size: 12.5, weight: FontWeight.w500, color: AppColors.danger))),
            if (widget.url.isNotEmpty)
              _IconBtn(Icons.file_download_outlined, size: 32, iconSize: 18, tooltip: 'Download', onTap: _download),
          ],
        ),
      );
    }

    final isPlaying = _state == PlayerState.playing;
    final total = _duration.inMilliseconds > 0 ? _duration : _position;
    final maxMs = total.inMilliseconds > 0 ? total.inMilliseconds.toDouble() : 1.0;
    final posMs = _position.inMilliseconds.toDouble().clamp(0.0, maxMs);

    // The prototype's audio row: the green play circle, a progress bar with
    // "0:03 / 0:14" under it, then mute and the "⋮" menu (Download /
    // Playback speed), like the web's <audio> control.
    return SizedBox(
      width: widget.width,
      child: Row(
        children: [
          GestureDetector(
            onTap: _loading ? null : _toggle,
            child: Container(
              width: 36,
              height: 36,
              alignment: Alignment.center,
              decoration: const BoxDecoration(color: AppColors.evaGreen, shape: BoxShape.circle),
              child: _loading
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : Icon(isPlaying ? Icons.pause_rounded : Icons.play_arrow_outlined, color: Colors.white, size: 20),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  height: 14,
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 6,
                      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 0, disabledThumbRadius: 0),
                      overlayShape: SliderComponentShape.noOverlay,
                      activeTrackColor: AppColors.evaGreen,
                      inactiveTrackColor: AppColors.surface3,
                      thumbColor: AppColors.evaGreen,
                    ),
                    child: Slider(
                      padding: EdgeInsets.zero,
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
                const SizedBox(height: 4),
                Text('${_fmt(_position)} / ${_fmt(total)}', style: AppText.chat(size: 11, weight: FontWeight.w400, color: AppColors.ink3)),
              ],
            ),
          ),
          const SizedBox(width: 4),
          _IconBtn(_muted ? Icons.volume_off_outlined : Icons.volume_up_outlined, size: 30, iconSize: 16, tooltip: _muted ? 'Unmute' : 'Mute', onTap: _toggleMute),
          PopupMenuButton<String>(
            tooltip: 'Audio options',
            icon: const Icon(Icons.more_vert_rounded, size: 18, color: AppColors.ink3),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 200),
            iconSize: 18,
            color: Colors.white,
            surfaceTintColor: Colors.transparent,
            elevation: 8,
            shadowColor: const Color(0x3809180E),
            menuPadding: const EdgeInsets.all(6),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            onSelected: (v) {
              if (v == 'download') _download();
              if (v == 'speed') _cyclePlaybackSpeed();
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'download',
                height: 42,
                child: Row(children: [
                  const Icon(Icons.file_download_outlined, size: 18, color: AppColors.evaGreen),
                  const SizedBox(width: 10),
                  Text('Download', style: AppText.chat(size: 13.5, weight: FontWeight.w700, color: AppColors.ink)),
                ]),
              ),
              PopupMenuItem(
                value: 'speed',
                height: 42,
                child: Row(children: [
                  const Icon(Icons.timer_outlined, size: 18, color: AppColors.evaGreen),
                  const SizedBox(width: 10),
                  Text('Playback speed (${_speed}x)', style: AppText.chat(size: 13.5, weight: FontWeight.w700, color: AppColors.ink)),
                ]),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ── The new UI's chat pieces (prototype styles.css › .msg, .composer, .bsheet …).
// Presentation only: every callback comes from the screen.

const _kMsgInk = Color(0xFF1A2314); // .msg text
const _kLinkBlue = Color(0xFF0077E6); // .linkrow / .tpbtn
const _kBubbleShadow = [BoxShadow(color: Color(0x14000000), blurRadius: 1, offset: Offset(0, 1))];
const _kBarShadow = [BoxShadow(color: Color(0x1415231A), blurRadius: 2, offset: Offset(0, 1))];
const _kOnGreenText = [Shadow(color: Color(0x40235A0C), blurRadius: 1, offset: Offset(0, 1))];
const _kGreenGlow = [BoxShadow(color: Color(0x4D56C221), blurRadius: 18, offset: Offset(0, 8))];

/// `.msg` corners: 14px, 4px on the tail corner.
BorderRadius _bubbleRadius(bool out) => BorderRadius.only(
      topLeft: const Radius.circular(14),
      topRight: const Radius.circular(14),
      bottomLeft: Radius.circular(out ? 14 : 4),
      bottomRight: Radius.circular(out ? 4 : 14),
    );

/// `.msg` text: 13.5px, line height 1.45.
TextStyle _msgText({FontWeight weight = FontWeight.w400, Color color = _kMsgInk, double size = 13.5}) =>
    AppText.chat(size: size, weight: weight, color: color, height: 1.45);

/// `.t3`: 11px muted.
TextStyle _t3({double size = 11, FontWeight weight = FontWeight.w400}) => AppText.chat(size: size, weight: weight, color: AppColors.ink3);

/// `.bsheet`: white, 28px top corners, soft shadow above.
const _kSheetDecoration = BoxDecoration(
  color: Colors.white,
  borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
  boxShadow: [BoxShadow(color: Color(0x3309180E), blurRadius: 40, offset: Offset(0, -12))],
);

/// `.grab`: the sheet handle (grey-lime-grey).
class _SheetGrab extends StatelessWidget {
  const _SheetGrab();
  @override
  Widget build(BuildContext context) => Center(
        child: Container(
          margin: const EdgeInsets.only(top: 10),
          width: 40,
          height: 5,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            gradient: const LinearGradient(colors: [Color(0xFFC9D2C6), Color(0xFFB5E08A), Color(0xFFC9D2C6)]),
          ),
        ),
      );
}

/// `.av`: initials in the heading font on a paper circle (a person icon when
/// there are no letters).
class _ProtoAvatar extends StatelessWidget {
  final String initials;
  final double size;
  const _ProtoAvatar({required this.initials, this.size = 46});

  @override
  Widget build(BuildContext context) {
    final text = initials.trim();
    final hasLetters = RegExp(r'\p{L}', unicode: true).hasMatch(text);
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: const BoxDecoration(color: AppColors.surface3, shape: BoxShape.circle),
      child: hasLetters
          ? Text(text.toUpperCase(),
              maxLines: 1,
              style: AppText.display(size: (size * 0.36).roundToDouble() - 1, weight: FontWeight.w700, color: AppColors.ink))
          : Icon(Icons.person_outline_rounded, size: size * 0.5, color: AppColors.ink),
    );
  }
}

/// `.btn.primary`: green gradient pill with a glow; [height] 48 (block), 42 or 38 (sm).
class _GreenPill extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  final double height;
  final double fontSize;
  final bool block;
  final EdgeInsets padding;
  const _GreenPill(
    this.label, {
    this.icon,
    this.onTap,
    this.height = 48,
    this.fontSize = 14,
    this.block = false,
    this.padding = const EdgeInsets.symmetric(horizontal: 18),
  });

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: onTap == null ? 0.6 : 1,
      child: Container(
        height: height,
        width: block ? double.infinity : null,
        decoration: BoxDecoration(gradient: AppColors.buttonGradient, borderRadius: BorderRadius.circular(999), boxShadow: _kGreenGlow),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(999),
            onTap: onTap,
            child: Padding(
              padding: padding,
              child: Row(
                mainAxisSize: block ? MainAxisSize.max : MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (icon != null) Icon(icon, size: 18, color: Colors.white, shadows: _kOnGreenText),
                  if (icon != null && label.isNotEmpty) const SizedBox(width: 8),
                  if (label.isNotEmpty)
                    Flexible(
                      child: Text(label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.chat(size: fontSize, weight: FontWeight.w800, color: Colors.white).copyWith(shadows: _kOnGreenText)),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// `.linkrow` / `.tpbtn`: a full-width blue action under a hairline, inside a bubble.
class _MsgLinkRow extends StatelessWidget {
  final String label;
  final Widget? labelWidget;
  final IconData? icon;
  final VoidCallback? onTap;
  final double fontSize;
  const _MsgLinkRow({this.label = '', this.labelWidget, this.icon, this.onTap, this.fontSize = 13});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        width: double.infinity,
        margin: const EdgeInsets.only(top: 6),
        padding: const EdgeInsets.fromLTRB(0, 9, 0, 3),
        decoration: const BoxDecoration(border: Border(top: BorderSide(color: Color(0x1A15231A)))),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (icon != null) ...[Icon(icon, size: 14, color: _kLinkBlue), const SizedBox(width: 6)],
            Flexible(
              child: labelWidget ??
                  Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.chat(size: fontSize, weight: FontWeight.w800, color: _kLinkBlue)),
            ),
          ],
        ),
      ),
    );
  }
}

/// `.ibtn`: a 36px round muted icon button.
class _IconBtn extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onTap;
  final double size;
  final double iconSize;
  final Color color;
  final Color? background;
  final String? tooltip;
  const _IconBtn(this.icon, {this.onTap, this.size = 36, this.iconSize = 22, this.color = AppColors.ink3, this.background, this.tooltip});

  @override
  Widget build(BuildContext context) {
    final btn = Material(
      color: background ?? Colors.transparent,
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          width: size,
          height: size,
          child: Icon(icon, size: iconSize, color: onTap == null ? color.withValues(alpha: 0.35) : color),
        ),
      ),
    );
    return tooltip == null ? btn : Tooltip(message: tooltip!, child: btn);
  }
}

/// A dialog in the new UI's style (`.dlg`): white, 24px corners, the title
/// in the heading font.
class _ProtoDialog extends StatelessWidget {
  final String title;
  final List<Widget> children;
  const _ProtoDialog({required this.title, required this.children});

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 340),
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title, style: AppText.display(size: 19, weight: FontWeight.w700, letterSpacing: -0.4, color: AppColors.ink)),
              for (final c in children) ...[const SizedBox(height: 12), c],
            ],
          ),
        ),
      ),
    );
  }
}

/// `.btn.soft` / `.btn.danger` / `.btn.outline` as plain pills for dialogs.
class _PlainPill extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;
  final Color background;
  final Color foreground;
  final Color? border;
  final double height;
  final double fontSize;
  final Widget? child;
  final bool block;
  const _PlainPill(this.label,
      {this.onTap,
      this.background = AppColors.surface2,
      this.foreground = AppColors.ink,
      this.border,
      this.height = 48,
      this.fontSize = 14,
      this.child,
      this.block = false});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      width: block ? double.infinity : null,
      child: Material(
        color: background,
        shape: StadiumBorder(side: border == null ? BorderSide.none : BorderSide(color: border!, width: 1.5)),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Center(
              widthFactor: block ? null : 1,
              child: child ?? Text(label, maxLines: 1, style: AppText.chat(size: fontSize, weight: FontWeight.w800, color: foreground)),
            ),
          ),
        ),
      ),
    );
  }
}

/// Tile colours for products without a picture (the prototype's catalogue).
const _kProductPalettes = [
  (Color(0xFFFDF1DD), Color(0xFF8A5A00)),
  (Color(0xFFFDEAE3), Color(0xFFA33415)),
  (Color(0xFFE8F1FD), Color(0xFF1D5FBF)),
  (Color(0xFFF1FBE7), Color(0xFF44A019)),
  (Color(0xFFF1ECFB), Color(0xFF5B3FA8)),
];

/// A product's tile colours, the same every time for the same product.
(Color, Color) _productPalette(ProductDto p) {
  final key = p.id.isNotEmpty ? p.id : p.name;
  var h = 0;
  for (final c in key.codeUnits) {
    h = (h * 31 + c) & 0x7fffffff;
  }
  return _kProductPalettes[h % _kProductPalettes.length];
}

/// `.mapbox`: 45° stripes in two pale greens, 10px each.
class _MapStripesPainter extends CustomPainter {
  const _MapStripesPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFFE6F4DF));
    final stripe = Paint()
      ..color = const Color(0xFFDCEFD3)
      ..style = PaintingStyle.fill;
    // Bands perpendicular to the 45° direction: one 10px band in every 20px.
    const period = 20 * 1.41421356; // 20px measured across the stripes
    // Bands run down to the right, like CSS 45-degree stripes.
    for (double x = -size.height - period; x < size.width; x += period) {
      final path = Path()
        ..moveTo(x + period / 2, 0)
        ..lineTo(x + period, 0)
        ..lineTo(x + period + size.height, size.height)
        ..lineTo(x + period / 2 + size.height, size.height)
        ..close();
      canvas.drawPath(path, stripe);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// `.opt`: a white row card with a 1.5px hairline — an icon tile, then a
/// title and a line under it.
class _QuickOpt extends StatelessWidget {
  final (Color, Color) tile;
  final IconData icon;
  final Widget title;
  final Widget subtitle;
  final VoidCallback? onTap;
  const _QuickOpt({required this.tile, required this.icon, required this.title, required this.subtitle, this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: const BorderSide(color: AppColors.line, width: 1.5)),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: tile.$1, borderRadius: BorderRadius.circular(12)),
                child: Icon(icon, size: 18, color: tile.$2),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [title, const SizedBox(height: 3), subtitle],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// `.field` + `.input`: a bold label over a 48px rounded input with a hairline.
class _ProtoField extends StatelessWidget {
  final String label;
  final TextEditingController controller;
  final int maxLines;
  const _ProtoField({required this.label, required this.controller, this.maxLines = 1});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: AppText.chat(size: 12, weight: FontWeight.w800, color: AppColors.ink2)),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          minLines: 1,
          maxLines: maxLines,
          style: AppText.chat(size: 14, weight: FontWeight.w500, color: AppColors.ink),
          decoration: _protoInputDecoration(),
        ),
      ],
    );
  }
}

/// `.input`: white, 14px corners, 1.5px hairline (green when focused).
InputDecoration _protoInputDecoration({String? hint}) => InputDecoration(
      isDense: true,
      hintText: hint,
      hintStyle: AppText.chat(size: 14, weight: FontWeight.w500, color: AppColors.ink3),
      filled: true,
      fillColor: Colors.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: AppColors.line, width: 1.5)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: AppColors.line, width: 1.5)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: AppColors.evaGreen, width: 1.5)),
    );

/// The `.dropzone`'s dashed 1.5px outline.
class _DashedRRectPainter extends CustomPainter {
  final Color color;
  final double radius;
  const _DashedRRectPainter({required this.color, required this.radius});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    final rrect = RRect.fromRectAndRadius((Offset.zero & size).deflate(0.75), Radius.circular(radius));
    final path = Path()..addRRect(rrect);
    for (final metric in path.computeMetrics()) {
      for (double d = 0; d < metric.length; d += 9) {
        canvas.drawPath(metric.extractPath(d, (d + 5).clamp(0, metric.length).toDouble()), paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedRRectPainter oldDelegate) => oldDelegate.color != color || oldDelegate.radius != radius;
}
