import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/app_scope.dart';
import '../api/chat_lead.dart';
import '../api/commerce_repository.dart';
import '../api/dto.dart';
import '../api/lead_phone_match.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import '../theme/chat_style.dart';
import 'dashboard_sheets.dart' show appToast;
import 'leads_extra.dart' show protoConfirmDialog;
import 'proto_ui.dart';
import 'skeleton.dart';

bool _profileSheetOpen = false;

Future<void> showConversationProfile(BuildContext context, {required String name, required String number, bool sessionClosed = false}) async {
  if (_profileSheetOpen) return;
  _profileSheetOpen = true;
  try {
    await showGeneralDialog(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'ConversationProfile',
    barrierColor: const Color(0x7309180E),
    transitionDuration: const Duration(milliseconds: 320),
    pageBuilder: (context, animation, secondaryAnimation) {
      // The prototype's side panel (`.rpanel`): 88% wide from the right.
      return Align(
        alignment: Alignment.centerRight,
        child: SizedBox(
          width: MediaQuery.of(context).size.width * 0.88,
          height: double.infinity,
          child: ChatTypeTheme(
            child: _ConversationProfileSheet(name: name, number: number, sessionClosed: sessionClosed),
          ),
        ),
      );
    },
    transitionBuilder: (context, animation, secondaryAnimation, child) {
      return SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(1.0, 0.0),
          end: Offset.zero,
        ).animate(CurvedAnimation(parent: animation, curve: const Cubic(0.2, 0.9, 0.2, 1))),
        child: child,
      );
    },
  );
  } finally {
    _profileSheetOpen = false;
  }
}

class _ConversationProfileSheet extends StatefulWidget {
  final String name;
  final String number;
  final bool sessionClosed;
  _ConversationProfileSheet({required this.name, required String number, this.sessionClosed = false})
      : number = number.replaceAll(RegExp(r'\D'), '');

  @override
  State<_ConversationProfileSheet> createState() => _ConversationProfileSheetState();
}

/// The Groups / Labels value in Status Details: chips that wrap onto new
/// lines with the ⊕ always last and visible. They used to sit in a
/// sideways-scrolling row, which pushed the ⊕ off-screen once a contact had
/// two or three labels, so adding one looked impossible.
class ChipsWithAddButton extends StatelessWidget {
  const ChipsWithAddButton({super.key, required this.chips, required this.onAdd, required this.addTooltip});

  final List<Widget> chips;
  final VoidCallback onAdd;
  final String addTooltip;

  @override
  Widget build(BuildContext context) => Wrap(
        alignment: WrapAlignment.end,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 8,
        children: [
          ...chips,
          // The prototype's round add button (`.addc`).
          Tooltip(
            message: addTooltip,
            child: Material(
              color: Colors.white,
              shape: const CircleBorder(side: BorderSide(color: ChatColors.border, width: 1.5)),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: onAdd,
                child: const SizedBox(
                  width: 30,
                  height: 30,
                  child: Icon(Icons.add_rounded, size: 17, color: ChatColors.greenDeep),
                ),
              ),
            ),
          ),
        ],
      );
}

class _PaymentProductItem {
  final TextEditingController nameCtrl = TextEditingController();
  final TextEditingController priceCtrl = TextEditingController(text: '0');
  final TextEditingController qtyCtrl = TextEditingController(text: '1');
}

class _ConversationProfileSheetState extends State<_ConversationProfileSheet> {
  String get name => widget.name;
  String get number => widget.number;

  Map<String, dynamic>? _contactDetails;
  List<Map<String, dynamic>> _notes = [];
  List<Map<String, dynamic>> _assignedAgents = [];
  List<ChatLabelDto> _chatLabels = [];
  List<Map<String, dynamic>> _catalogs = [];
  final Map<String, bool> _expandedCatalogs = {};
  Map<String, List<ProductDto>> _catalogProducts = {};
  List<Map<String, dynamic>> _events = [];
  bool _loading = true;
  bool _isMuted = false;
  bool _isLeadConverted = false;
  bool _leadExists = false;
  String? _leadStatusName;
  bool _addingLead = false;

  // Track expanded state for accordion sections
  final Map<String, bool> _expanded = {
    'Assigned Agent': false,
    'Status Details': false,
    'Active Sessions': false,
    'Payments': false,
    'Catalogs': false,
    'Customer Journey': false,
    'Tags': false,
    'Notes': false,
  };

  final _noteController = TextEditingController();
  final _tagController = TextEditingController();
  
  // Payment Form Controllers
  final List<_PaymentProductItem> _paymentProducts = [];
  final _descriptionCtrl = TextEditingController();
  final _discountCtrl = TextEditingController(text: '0');
  final _shippingCtrl = TextEditingController(text: '0');
  final _taxRateCtrl = TextEditingController(text: '5');

  int systemNonInteractiveCount = 0;
  int userCount = 0;
  String firstUserMessageText = '—';
  String activityStatus = 'No user activity';
  String readableTimestamp = '—';
  DateTime? _lastIncomingMessageAt; // last customer message timestamp for 24-hr countdown
  
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _paymentProducts.add(_PaymentProductItem());
    _paymentProducts[0].priceCtrl.addListener(_onPaymentFormChanged);
    _paymentProducts[0].qtyCtrl.addListener(_onPaymentFormChanged);
    _discountCtrl.addListener(_onPaymentFormChanged);
    _shippingCtrl.addListener(_onPaymentFormChanged);
    _taxRateCtrl.addListener(_onPaymentFormChanged);
    _noteController.addListener(_onPaymentFormChanged);
    _tagController.addListener(_onPaymentFormChanged);
    
    _loadMuteStatus();
    _loadAll();
    _startTimer();
  }

  Future<void> _loadMuteStatus() async {
    try {
      final pref = await SharedPreferences.getInstance();
      final mutedList = pref.getStringList('muted_numbers') ?? [];
      final clean = number.replaceAll(RegExp(r'\D'), '');
      final isM = mutedList.any((n) {
        final c = n.replaceAll(RegExp(r'\D'), '');
        return c.isNotEmpty && (c == clean || (c.length >= 10 && clean.endsWith(c.substring(c.length - 10))) || (clean.length >= 10 && c.endsWith(clean.substring(clean.length - 10))));
      });
      if (mounted) setState(() => _isMuted = isM);
    } catch (_) {}
  }

  Future<void> _toggleMute() async {
    try {
      final pref = await SharedPreferences.getInstance();
      final mutedList = pref.getStringList('muted_numbers') ?? [];
      final clean = number.replaceAll(RegExp(r'\D'), '');

      // Remove any matching versions of this number
      mutedList.removeWhere((n) {
        final c = n.replaceAll(RegExp(r'\D'), '');
        return c.isNotEmpty && (c == clean || (c.length >= 10 && clean.endsWith(c.substring(c.length - 10))) || (clean.length >= 10 && c.endsWith(clean.substring(clean.length - 10))));
      });

      final newMuted = !_isMuted;
      if (newMuted) {
        mutedList.add(number);
        if (clean.isNotEmpty && clean != number) {
          mutedList.add(clean);
        }
      }
      await pref.setStringList('muted_numbers', mutedList);
      if (mounted) {
        setState(() => _isMuted = newMuted);
        appToast(context, newMuted ? 'Notifications muted for $name' : 'Notifications unmuted for $name');
      }
    } catch (e) {
      if (mounted) appToast(context, 'Failed to update mute status');
    }
  }

  @override
  void dispose() {
    _noteController.removeListener(_onPaymentFormChanged);
    _tagController.removeListener(_onPaymentFormChanged);
    _noteController.dispose();
    _tagController.dispose();
    _descriptionCtrl.dispose();
    _discountCtrl.dispose();
    _shippingCtrl.dispose();
    _taxRateCtrl.dispose();
    for (final item in _paymentProducts) {
      item.priceCtrl.removeListener(_onPaymentFormChanged);
      item.qtyCtrl.removeListener(_onPaymentFormChanged);
      item.nameCtrl.dispose();
      item.priceCtrl.dispose();
      item.qtyCtrl.dispose();
    }
    _timer?.cancel();
    super.dispose();
  }

  void _onPaymentFormChanged() {
    setState(() {});
  }

  void _startTimer() {
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (mounted) {
        // Always rebuild so the Active Sessions countdown ticks every second
        setState(() {});
      }
    });
  }

  void _addPaymentProduct() {
    final item = _PaymentProductItem();
    item.priceCtrl.addListener(_onPaymentFormChanged);
    item.qtyCtrl.addListener(_onPaymentFormChanged);
    setState(() {
      _paymentProducts.add(item);
    });
  }

  void _removePaymentProduct(int index) {
    if (_paymentProducts.length <= 1) return;
    final item = _paymentProducts[index];
    item.priceCtrl.removeListener(_onPaymentFormChanged);
    item.qtyCtrl.removeListener(_onPaymentFormChanged);
    item.nameCtrl.dispose();
    item.priceCtrl.dispose();
    item.qtyCtrl.dispose();
    setState(() {
      _paymentProducts.removeAt(index);
    });
  }

  double get _subtotal {
    double sum = 0.0;
    for (final item in _paymentProducts) {
      final p = double.tryParse(item.priceCtrl.text) ?? 0.0;
      final q = double.tryParse(item.qtyCtrl.text) ?? 0.0;
      sum += p * q;
    }
    return sum;
  }

  double get _discount => double.tryParse(_discountCtrl.text) ?? 0.0;
  double get _shipping => double.tryParse(_shippingCtrl.text) ?? 0.0;
  double get _taxRate => double.tryParse(_taxRateCtrl.text) ?? 0.0;

  double get _taxAmount {
    final subAfterDisc = _subtotal - _discount;
    return (subAfterDisc * _taxRate) / 100.0;
  }

  double get _totalAmount {
    return _subtotal - _discount + _shipping + _taxAmount;
  }

  // Returns expiry time for a specific session type key (service/utility/marketing/authentication)
  // Supports: unix epoch 'expiration', ISO 'expiry'/'expiresAt', startedAt/createdAt + 24h, and
  // last incoming message + 24h as ultimate fallback.
  Map<String, String> _sessionCountdown(String type) {
    final sessionObj = _contactDetails?['session'];
    DateTime? expiry;

    if (sessionObj != null) {
      final typeData = sessionObj[type];
      if (typeData is Map) {
        // 1. Unix epoch expiration (e.g. WhatsApp API: typeData['expiration'] = 1722000000)
        final expirationRaw = typeData['expiration'];
        if (expirationRaw != null) {
          final expirationDouble = double.tryParse(expirationRaw.toString()) ?? 0.0;
          final expirationInt = expirationDouble.toInt();
          if (expirationInt > 0) {
            expiry = DateTime.fromMillisecondsSinceEpoch(expirationInt * 1000);
          }
        }
        // 2. ISO expiry field
        if (expiry == null) {
          final expiryRaw = typeData['expiry'] ?? typeData['expiresAt'] ?? typeData['expireAt'];
          if (expiryRaw != null) {
            expiry = DateTime.tryParse(expiryRaw.toString())?.toLocal();
          }
        }
        // 3. startedAt/createdAt + 24h
        if (expiry == null) {
          final startRaw = typeData['startedAt'] ?? typeData['createdAt'] ?? typeData['timestamp'] ?? typeData['updatedAt'];
          if (startRaw != null) {
            final start = DateTime.tryParse(startRaw.toString())?.toLocal();
            if (start != null) expiry = start.add(const Duration(hours: 24));
          }
        }
      } else if (typeData is String) {
        // Some backends store just the expiry ISO string directly
        expiry = DateTime.tryParse(typeData)?.toLocal();
        if (expiry != null && expiry.isBefore(DateTime.now())) {
          expiry = expiry.add(const Duration(hours: 24));
        }
      } else if (typeData is num) {
        // Unix epoch directly as number
        expiry = DateTime.fromMillisecondsSinceEpoch(typeData.toInt() * 1000);
      }
    }

    // Ultimate fallback: last incoming customer message + 24h
    if (expiry == null && _lastIncomingMessageAt != null) {
      expiry = _lastIncomingMessageAt!.toLocal().add(const Duration(hours: 24));
    }

    if (expiry == null) return {'hours': '00', 'mins': '00', 'secs': '00'};

    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final expiryEpoch = expiry.millisecondsSinceEpoch ~/ 1000;
    final timeLeft = expiryEpoch - now;
    if (timeLeft <= 0) return {'hours': '00', 'mins': '00', 'secs': '00'};
    return {
      'hours': (timeLeft ~/ 3600).toString().padLeft(2, '0'),
      'mins': ((timeLeft % 3600) ~/ 60).toString().padLeft(2, '0'),
      'secs': (timeLeft % 60).toString().padLeft(2, '0'),
    };
  }

  List<String> get _currentGroupsList {
    final g1 = _contactDetails?['contact']?['groups'];
    final g2 = _contactDetails?['session']?['groups'];
    final rawGroups = (g1 is List) ? g1 : ((g2 is List) ? g2 : const []);
    return rawGroups
        .map((g) => g is Map ? (g['label'] ?? g['name'] ?? '').toString() : g.toString())
        .where((s) => s.isNotEmpty)
        .toList();
  }

  /// Plain free-text Tags (`contact.tags` / `session.tags`, via
  /// `POST /users/addTag` + `/users/deleteTag`) — a distinct feature from
  /// the managed Labels registry above. Previously this section's UI was a
  /// copy-pasted duplicate of the Labels section (same title, same data,
  /// same assign/unassign calls), so Tags never actually showed or worked.
  List<String> get _currentFreeTagsList {
    final contactObj = _contactDetails?['contact'] as Map?;
    final sessionObj = _contactDetails?['session'] as Map?;
    final raw = contactObj?['tags'] ?? sessionObj?['tags'] ?? const [];
    final rawTags = raw is List ? raw : const [];
    return rawTags
        .map((t) => t is Map ? (t['label'] ?? t['name'] ?? '').toString() : t.toString())
        .where((s) => s.isNotEmpty)
        .toList();
  }

  Future<void> _addFreeTag(String tag) async {
    if (tag.isEmpty) return;
    setState(() => _loading = true);
    try {
      await AppScope.of(context).contacts.addUiTag(_labelContactNumber, tag);
    } catch (e) {
      debugPrint('[Profile] Error adding tag: $e');
    }
    await _loadAll();
  }

  Future<void> _removeFreeTag(String tag) async {
    setState(() => _loading = true);
    try {
      await AppScope.of(context).contacts.deleteUiTag(_labelContactNumber, tag);
    } catch (e) {
      debugPrint('[Profile] Error removing tag: $e');
    }
    await _loadAll();
  }

  /// Same source as `_currentTagsList` (`session.labels`), but keeping each
  /// label's own color instead of flattening to just its name — matches
  /// web's colored-dot label chips in Status Details.
  List<ChatLabelDto> get _currentAssignedLabelObjects {
    final contactObj = _contactDetails?['contact'] as Map?;
    final sessionObj = _contactDetails?['session'] as Map?;
    final raw = sessionObj?['labels'] ?? contactObj?['labels'] ?? const [];
    final rawList = raw is List ? raw : const [];
    final fromContact = rawList
        .whereType<Map>()
        .map((m) => ChatLabelDto.fromJson(m.cast<String, dynamic>()))
        .where((l) => l.name.isNotEmpty)
        .toList();
    if (fromContact.isNotEmpty) return fromContact;
    // Fallback: names only (e.g. plain string tags) — resolve color via the
    // account's label registry by name.
    return _currentTagsList.map((name) {
      final match = _chatLabels.firstWhere(
        (l) => l.name.toLowerCase() == name.toLowerCase(),
        orElse: () => ChatLabelDto(id: '', name: name, color: ''),
      );
      return match;
    }).toList();
  }

  List<String> get _currentTagsList {
    final contactObj = _contactDetails?['contact'] as Map?;
    final sessionObj = _contactDetails?['session'] as Map?;
    // Confirmed via the live web bundle: the Live Chat profile panel's
    // assigned-labels source is specifically `searchContactNumber`'s
    // `data.session.labels` (an array of {id, name, color}) — set via
    // `re(Ge?.data.session)` and rendered as `pe?.labels`. `contact.labels`
    // and `tags` are kept only as a defensive fallback.
    final raw = sessionObj?['labels'] ??
        contactObj?['labels'] ??
        contactObj?['tags'] ??
        sessionObj?['tags'] ??
        const [];
    final rawTags = raw is List ? raw : const [];
    return rawTags
        .map((t) => t is Map ? (t['label'] ?? t['name'] ?? '').toString() : t.toString())
        .where((s) => s.isNotEmpty)
        .toList();
  }

  /// Resolves the contact number used for the real chat-labels API, same
  /// precedence as elsewhere in this sheet.
  String get _labelContactNumber {
    final contactObj = _contactDetails?['contact'] as Map?;
    final sessionObj = _contactDetails?['session'] as Map?;
    return (contactObj?['contactNumber'] ?? sessionObj?['contactNumber'] ?? number).toString();
  }

  /// Assigns one label (by name) to this contact — matches web's Live Chat
  /// Labels panel exactly: `POST /v1/chat/labels/assign {contactNumber,
  /// labelId}` (confirmed via the live web bundle's `AssignChatLabel`
  /// mutation). Tags were previously written through `contacts.updateContact`,
  /// which only touches the general Contacts module and is a completely
  /// different record from the Live Chat label assignments web reads —
  /// that's why labels set from this sheet never showed up on web.
  Future<void> _assignLabel(String labelName) async {
    setState(() => _loading = true);
    try {
      var label = _chatLabels.firstWhere(
        (l) => l.name.toLowerCase() == labelName.toLowerCase(),
        orElse: () => ChatLabelDto(id: '', name: '', color: ''),
      );
      if (label.id.isEmpty) {
        // Not in the account's label registry yet — create then re-fetch to get its id.
        await AppScope.of(context).chat.createChatLabel(name: labelName, color: '#1EA443');
        _chatLabels = await AppScope.of(context).chat.fetchChatLabels();
        label = _chatLabels.firstWhere(
          (l) => l.name.toLowerCase() == labelName.toLowerCase(),
          orElse: () => ChatLabelDto(id: '', name: '', color: ''),
        );
      }
      if (label.id.isNotEmpty) {
        await AppScope.of(context).chat.assignChatLabel(contactNumber: _labelContactNumber, labelId: label.id);
      } else if (mounted) {
        appToast(context, 'Could not create/find label "$labelName" — label registry lookup failed', isError: true);
      }
    } catch (e) {
      debugPrint('[Profile] Error assigning label: $e');
      if (mounted) appToast(context, 'Failed to assign label: ${e.toString().replaceFirst('Exception: ', '')}', isError: true);
    }
    await _loadAll();
  }

  /// Unassigns one label (by name) from this contact — `POST
  /// /v1/chat/labels/unassign {contactNumber, labelId}`.
  Future<void> _unassignLabel(String labelName) async {
    setState(() => _loading = true);
    try {
      final label = _chatLabels.firstWhere(
        (l) => l.name.toLowerCase() == labelName.toLowerCase(),
        orElse: () => ChatLabelDto(id: '', name: '', color: ''),
      );
      if (label.id.isNotEmpty) {
        await AppScope.of(context).chat.unassignChatLabel(contactNumber: _labelContactNumber, labelId: label.id);
      } else if (mounted) {
        appToast(context, 'Could not find label "$labelName" to remove', isError: true);
      }
    } catch (e) {
      debugPrint('[Profile] Error unassigning label: $e');
      if (mounted) appToast(context, 'Failed to remove label: ${e.toString().replaceFirst('Exception: ', '')}', isError: true);
    }
    await _loadAll();
  }

  Future<void> _updateGroups(List<String> newGroups) async {
    final scope = AppScope.of(context);
    final contactObj = _contactDetails?['contact'] as Map?;
    final sessionObj = _contactDetails?['session'] as Map?;

    final contactId = (contactObj?['_id'] ?? '').toString();
    final sessionId = (sessionObj?['_id'] ?? '').toString();
    final idToSend = contactId.isNotEmpty ? contactId : sessionId;

    if (idToSend.isEmpty) {
      debugPrint('[Profile] Error: No contactId or sessionId found to update groups');
      return;
    }

    final reqBody = {
      'countryCode': contactObj?['countryCode'] ?? '',
      'phoneNumber': (contactObj?['contactNumber'] ?? sessionObj?['contactNumber'] ?? number).toString(),
      'contactName': (contactObj?['contactName'] ?? sessionObj?['profileName'] ?? name).toString(),
      'groups': newGroups,
      'tags': _currentTagsList,
    };

    setState(() => _loading = true);
    try {
      if (contactId.isNotEmpty) {
        await scope.contacts.updateContact(idToSend, {
          'id': idToSend,
          'contact': reqBody,
        });
      } else {
        await scope.contacts.updateContact(idToSend, {
          'id': idToSend,
          'session': reqBody,
        });
      }
      debugPrint('[Profile] Groups updated successfully via updateContact');
    } catch (e) {
      debugPrint('[Profile] Error updating groups: $e');
    }
    await _loadAll();
  }


  Future<void> _loadAll() async {
    if (number.isEmpty) return;
    setState(() => _loading = true);
    final scope = AppScope.of(context);
    final contactsService = scope.contacts;
    final chatService = scope.chat;
    final commerceService = scope.commerce;
    final agentsService = scope.agents;

    Map<String, dynamic>? details;
    List<Map<String, dynamic>> notes = [];
    List<Map<String, dynamic>> assigned = [];
    List<Map<String, dynamic>> catalogs = [];
    final Map<String, List<ProductDto>> catProducts = {};
    List<MessageDto> messages = [];
    List<Map<String, dynamic>> journey = [];

    // 0. Pre-fetch all agents (needed to resolve assigned agent IDs → objects)
    List<Map<String, dynamic>> allAgents = [];
    try {
      allAgents = await agentsService.fetchAgents();
      debugPrint('[Profile] Fetched ${allAgents.length} agents');
    } catch (e) {
      debugPrint('[Profile] Error loading agents list: $e');
    }

    // 0b. Pre-fetch the account's chat-label registry (id ↔ name), needed to
    // assign/unassign labels by id via /chat/labels/assign|unassign.
    List<ChatLabelDto> chatLabels = [];
    try {
      chatLabels = await chatService.fetchChatLabels();
    } catch (e) {
      debugPrint('[Profile] Error loading chat labels: $e');
    }

    // 1. Load contact details
    try {
      details = await contactsService.searchByNumber(number);
      debugPrint('[Profile] Contact details: contact=${details?["contact"] != null}, session=${details?["session"] != null}');
      if (details?['session'] != null) {
        final sess = details!['session'] as Map?;
        debugPrint('[Profile] Session keys: ${sess?.keys.toList()}');
        debugPrint('[Profile] Session.service: ${sess?["service"]}');
      }
    } catch (e) {
      debugPrint('[Profile] Error loading contact details: $e');
    }

    // 2. Load assigned agents AND notes together (single API call — matches web)
    //    Pass allAgents so IDs can be resolved to full agent objects
    try {
      final result = await chatService.fetchAssignedAgentsWithNotes(number, allAgents: allAgents);
      assigned = result.agents;
      notes = result.notes;
      debugPrint('[Profile] Assigned agents: ${assigned.length}, Notes: ${notes.length}');
    } catch (e) {
      debugPrint('[Profile] Error loading assigned agents/notes: $e');
    }

    // 3. Load catalogs and products (matches Web / LMS Commerce profile)
    try {
      final allCatalogs = await commerceService.fetchCatalogs();
      // Like the web: connected catalogs only, none if none are connected.
      catalogs = CommerceRepository.connectedCatalogs(allCatalogs);
      debugPrint('[Profile] Catalogs total=${allCatalogs.length} active=${catalogs.length}');
      
      for (final catalog in catalogs) {
        final mongoId = (catalog['_id'] ?? catalog['id'] ?? '').toString();
        final fbCatalogId = (catalog['catalogId'] ?? '').toString();
        final keyId = fbCatalogId.isNotEmpty ? fbCatalogId : mongoId;
        
        List<ProductDto> fetched = [];
        if (mongoId.isNotEmpty) {
          try {
            fetched = await commerceService.fetchProductsByCatalog(mongoId);
          } catch (err) {
            debugPrint('[Profile] Error fetching products by mongoId $mongoId: $err');
          }
        }
        if (fetched.isEmpty && fbCatalogId.isNotEmpty) {
          try {
            fetched = await commerceService.fetchProductsByCatalog(fbCatalogId);
          } catch (err) {
            debugPrint('[Profile] Error fetching products by fbCatalogId $fbCatalogId: $err');
          }
        }

        final products = fetched.map((p) => ProductDto(
          id: p.id,
          name: p.name,
          price: p.price,
          image: p.image,
          currency: p.currency,
          catalogId: keyId,
          productId: p.productId,
        )).toList();
        if (keyId.isNotEmpty) {
          catProducts[keyId] = products;
          _expandedCatalogs[keyId] = true; // Expand by default so products are visible
        }
        debugPrint('[Profile] Catalog $keyId has ${products.length} products');
      }

      // Fallback: If no products were found per catalog or catProducts is empty, fetch all products via GET /v1/commerce/getProducts
      if (catProducts.isEmpty || catProducts.values.every((list) => list.isEmpty)) {
        try {
          final allProds = await commerceService.fetchProducts();
          if (allProds.isNotEmpty) {
            if (catalogs.isEmpty) {
              final defaultCat = {'_id': 'default_cat', 'name': 'AskEva Commerce', 'productCount': allProds.length};
              catalogs = [defaultCat];
              catProducts['default_cat'] = allProds;
              _expandedCatalogs['default_cat'] = true;
            } else {
              for (final cat in catalogs) {
                final k = (cat['catalogId'] ?? cat['_id'] ?? cat['id'] ?? '').toString();
                if (k.isNotEmpty) {
                  catProducts[k] = allProds;
                  _expandedCatalogs[k] = true;
                }
              }
            }
          }
        } catch (err) {
          debugPrint('[Profile] Fallback all-products fetch error: $err');
        }
      }
    } catch (e) {
      debugPrint('[Profile] Error loading catalogs: $e');
    }

    // 4. Load messages (for status stats)
    try {
      messages = await chatService.fetchMessages(number, limit: 1000);
      debugPrint('[Profile] Messages loaded: ${messages.length}');
    } catch (e) {
      debugPrint('[Profile] Error loading messages: $e');
    }

    // Messages loaded for status stats

    // 5. Load customer journey (filtered by number — matches React)
    try {
      journey = await chatService.fetchCustomerJourney(number);
      debugPrint('[Profile] Journey events: ${journey.length}');
    } catch (e) {
      debugPrint('[Profile] Error loading customer journey: $e');
    }

    if (journey.isEmpty && details != null) {
      final logsRaw = details['logs'] ?? details['contact']?['logs'] ?? details['journey'] ?? details['contact']?['journey'] ?? details['statusLogs'] ?? details['contact']?['statusLogs'] ?? details['events'] ?? details['contact']?['events'];
      if (logsRaw is List) {
        journey = logsRaw.whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
      }
    }

    // 6. Query linked lead from lead-configuration to accurately determine conversion status (Customer vs Lead)
    bool isLeadConverted = false;
    bool leadExists = false;
    String? leadStatusName;

    // Check contact details payload first
    if (details != null) {
      final isConvertedDirect = details['isConverted'] == true ||
          details['isCoverted'] == true ||
          details['contact']?['isConverted'] == true ||
          details['contact']?['isCoverted'] == true ||
          details['lead']?['isConverted'] == true ||
          details['lead']?['isCoverted'] == true;
      if (isConvertedDirect) {
        isLeadConverted = true;
        leadStatusName = 'Customer';
      }
    }

    // Only fall back to a matching Lead record's own status when the
    // contact wasn't already confirmed as a converted Customer above — a
    // stale/duplicate Lead record can still exist after conversion, and
    // blindly trusting its (older) status here was overwriting the correct
    // "Customer" badge with something like "Active Lead".
    if (!isLeadConverted) try {
      // Same lookup as the chat's ⋮ "Add to Leads" check, so the two agree.
      final leadsPage = await scope.leads.fetchLeads(q: leadSearchDigits(number), scoped: false);
      for (final lead in leadsPage.leads) {
        if (leadMatchesPhone(lead, number)) {
          leadExists = true;
          final json = lead.rawJson ?? {};
          final converted = json['isConverted'] == true ||
              json['isCoverted'] == true ||
              lead.statusRaw.toLowerCase() == 'converted' ||
              lead.statusRaw.toLowerCase() == 'customer';
          if (converted) {
            isLeadConverted = true;
            leadStatusName = 'Customer';
          } else {
            leadStatusName = lead.statusRaw.isNotEmpty ? lead.statusRaw : 'Active Lead';
          }
          break;
        }
      }
    } catch (e) {
      debugPrint('[Profile] Error loading lead for status: $e');
    }

    if (mounted) {
      setState(() {
        _contactDetails = details;
        _notes = notes;
        _assignedAgents = assigned;
        _chatLabels = chatLabels;
        _catalogs = catalogs;
        _catalogProducts = catProducts;
        _events = journey;
        _isLeadConverted = isLeadConverted;
        _leadExists = leadExists;
        _leadStatusName = leadStatusName;
        
        // Re-calculate stats from messages
        systemNonInteractiveCount = 0;
        userCount = 0;
        firstUserMessageText = '—';
        activityStatus = 'No user activity';
        readableTimestamp = '—';
        _calculateMessageStats(messages);

        _loading = false;
      });
    }
  }

  void _calculateMessageStats(List<MessageDto> messages) {
    if (messages.isEmpty) return;

    DateTime? lastActiveTimestamp;
    DateTime? lastConversationTimestamp;

    systemNonInteractiveCount = 0;
    userCount = 0;

    // Loop backwards (from newest to oldest) to find latest timestamps
    for (int i = messages.length - 1; i >= 0; i--) {
      final m = messages[i];
      final j = m.rawJson;
      final sentBy = (j['sentBy'] ?? '').toString().toLowerCase();

      if (lastConversationTimestamp == null && m.timestamp != null) {
        lastConversationTimestamp = m.timestamp;
      }

      if ((sentBy == 'user' || !m.outgoing) && lastActiveTimestamp == null && m.timestamp != null) {
        lastActiveTimestamp = m.timestamp;
      }
    }

    // Count messages — matches web exactly (confirmed via the live web
    // bundle): both stats are counted purely over `sentBy === "system"`
    // messages, split by whether `messageKey` is present — NOT by
    // user-vs-system at all, despite the misleading "Session Messages"
    // label:
    //   c = x => { let M=0,z=0; x.forEach(A => {
    //     A?.sentBy==="system" && (A?.messageKey ? M++ : z++) }); ... }
    // "Template Messages" = system messages WITH a messageKey (M).
    // "Session Messages"  = system messages WITHOUT a messageKey (z).
    for (final m in messages) {
      final j = m.rawJson;
      final sentBy = (j['sentBy'] ?? '').toString().toLowerCase();
      if (sentBy != 'system') continue;
      if (j['messageKey'] != null) {
        systemNonInteractiveCount++;
      } else {
        userCount++;
      }
    }

    // First user message text (find first user message in chronological order)
    try {
      final firstUserMsg = messages.firstWhere((m) {
        final sentBy = (m.rawJson['sentBy'] ?? '').toString().toLowerCase();
        return sentBy == 'user' || !m.outgoing;
      });
      firstUserMessageText = firstUserMsg.text.isNotEmpty ? firstUserMsg.text : '—';
    } catch (_) {}

    // Format readableTimestamp (Last Active Conversation)
    if (lastConversationTimestamp != null) {
      final date = lastConversationTimestamp.toLocal();
      final formattedDate = '${date.day.toString().padLeft(2, '0')}-${date.month.toString().padLeft(2, '0')}-${date.year}';
      final hours = date.hour;
      final minutes = date.minute;
      final ampm = hours >= 12 ? 'PM' : 'AM';
      final formattedHours = hours % 12 == 0 ? 12 : hours % 12;
      final formattedMinutes = minutes.toString().padLeft(2, '0');
      readableTimestamp = '$formattedDate $formattedHours.$formattedMinutes$ampm';
    }

    // Format activityStatus
    if (lastActiveTimestamp != null) {
      _lastIncomingMessageAt = lastActiveTimestamp; // store for 24hr countdown
      final now = DateTime.now();
      final diff = now.difference(lastActiveTimestamp.toLocal());
      final diffInSeconds = diff.inSeconds;

      if (diffInSeconds < 60) {
        activityStatus = 'Active now';
      } else if (diffInSeconds < 3600) {
        final minutes = diff.inMinutes;
        activityStatus = '$minutes ${minutes == 1 ? "min" : "mins"} ago';
      } else if (diffInSeconds < 86400) {
        final hours = diff.inHours;
        activityStatus = '$hours ${hours == 1 ? "hr" : "hrs"} ago';
      } else if (diffInSeconds < 2592000) {
        final days = diff.inDays;
        activityStatus = '$days ${days == 1 ? "day" : "days"} ago';
      } else if (diffInSeconds < 31536000) {
        final months = diffInSeconds ~/ 2592000;
        activityStatus = '$months ${months == 1 ? "month" : "months"} ago';
      } else {
        final years = diffInSeconds ~/ 31536000;
        activityStatus = '$years ${years == 1 ? "yr" : "yrs"} ago';
      }
    }
  }

  Future<void> _showAddAgentDialog() async {
    final scope = AppScope.of(context);
    final agentsService = scope.agents;
    final chatService = scope.chat;
    try {
      final rawAgentsList = await agentsService.fetchAgents();
      // Get the IDs already assigned so we can skip them in the list
      final assignedIds = _assignedAgents.map((a) => (a['_id'] ?? a['id'] ?? '').toString()).toSet();
      final unassigned = rawAgentsList.where((a) {
        final id = (a['_id'] ?? a['id'] ?? a['username'] ?? '').toString();
        if (id.isNotEmpty && assignedIds.contains(id)) return false;

        final statusVal = a['status'];
        final bool isInactive = statusVal != null && (statusVal == false || statusVal == 0 || statusVal.toString().toLowerCase() == 'inactive' || statusVal.toString().toLowerCase() == 'disabled');
        if (isInactive) return false;

        return true;
      }).toList();
      if (!mounted) return;
      // The prototype's choose sheet: one row per free agent.
      showModalBottomSheet(
        context: context,
        backgroundColor: Colors.transparent,
        isScrollControlled: true,
        builder: (ctx) => ChatSheet(
          title: 'Assign Agent',
          children: [
            if (unassigned.isEmpty)
              Text('All agents are already assigned.', style: ProtoText.t2(color: AppColors.ink3))
            else
              ChatSheetList(children: [
                ...unassigned.map((agent) {
                  final name = (agent['username'] ?? agent['name'] ?? 'Agent').toString();
                  final id = (agent['_id'] ?? '').toString();
                  final email = (agent['email'] ?? '').toString();
                  return ChatChooseRow(
                    icon: Icons.person_outline_rounded,
                    label: name,
                    sub: email,
                    onTap: () async {
                      Navigator.of(ctx).pop();
                      setState(() => _loading = true);
                      // Add this agent to the existing assigned list (not replace)
                      final currentIds = _assignedAgents
                          .map((a) => (a['_id'] ?? a['id'] ?? '').toString())
                          .where((s) => s.isNotEmpty)
                          .toList();
                      await chatService.assignAgents(number, [...currentIds, id]);
                      await _loadAll();
                    },
                  );
                }),
              ]),
          ],
        ),
      );
    } catch (e) {
      debugPrint("Error fetching agents: $e");
    }
  }

  Future<void> _showAddGroupDialog() async {
    final scope = AppScope.of(context);
    final contactsService = scope.contacts;
    final textCtrl = TextEditingController();
    
    try {
      final fetchedGroups = await contactsService.fetchGroups();
      final groupsList = _currentGroupsList;
      final groupNames = fetchedGroups
          .map((g) => (g['name'] ?? '').toString())
          .where((s) => s.isNotEmpty && !groupsList.contains(s))
          .toList();

      if (!mounted) return;
      // The prototype's "Add to Groups" sheet.
      showModalBottomSheet(
        context: context,
        backgroundColor: Colors.transparent,
        isScrollControlled: true,
        builder: (ctx) => ChatSheet(
          title: 'Add to Groups',
          children: [
            ChatField(
              'New Group Name',
              child: TextField(
                controller: textCtrl,
                style: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink),
                decoration: chatInputDecoration('Type to create new group...'),
              ),
            ),
            if (groupNames.isNotEmpty) ...[
              Text('Or select existing:', style: AppText.sans(size: 11, weight: FontWeight.w800, color: ChatColors.muted)),
              ChatSheetList(children: [
                for (final gName in groupNames)
                  InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: () async {
                      Navigator.of(ctx).pop();
                      await _updateGroups([...groupsList, gName]);
                    },
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Row(children: [
                        const Icon(Icons.people_outline_rounded, size: 19, color: ChatColors.ink),
                        const SizedBox(width: 12),
                        Expanded(child: Text(gName, style: AppText.sans(size: 14, weight: FontWeight.w700, color: ChatColors.ink))),
                      ]),
                    ),
                  ),
              ]),
            ],
            Row(children: [
              Expanded(child: ProtoButton.soft('Cancel', block: true, onTap: () => Navigator.of(ctx).pop())),
              const SizedBox(width: 8),
              Expanded(
                child: ProtoButton(
                  'Create & Add',
                  block: true,
                  onTap: () async {
                    final newName = textCtrl.text.trim();
                    Navigator.of(ctx).pop();
                    if (newName.isNotEmpty) {
                      await _updateGroups([...groupsList, newName]);
                    }
                  },
                ),
              ),
            ]),
          ],
        ),
      );
    } catch (e) {
      debugPrint("Error fetching groups: $e");
    }
  }

  static const List<(String, Color)> _labelColorPalette = [
    ('#22C55E', Color(0xFF22C55E)),
    ('#EAB308', Color(0xFFEAB308)),
    ('#6B7280', Color(0xFF6B7280)),
    ('#111827', Color(0xFF111827)),
    ('#F97316', Color(0xFFF97316)),
    ('#3B82F6', Color(0xFF3B82F6)),
    ('#A855F7', Color(0xFFA855F7)),
    ('#EF4444', Color(0xFFEF4444)),
  ];

  Future<void> _addLabelWithColor(String name, String color, List<String> tagsList) async {
    try {
      await AppScope.of(context).chat.createChatLabel(name: name, color: color);
      _chatLabels = await AppScope.of(context).chat.fetchChatLabels();
    } catch (_) {
      // Label may already exist in the account's label list — still assign it below.
    }
    if (!tagsList.contains(name)) {
      await _assignLabel(name);
    }
  }

  // Mirrors the Chats screen's "New Label" dialog (ChatsScreen._showCreateLabelDialog)
  // exactly — same title, field, color palette and button styling — so label
  // creation looks identical whether it's started from the Labels filter or
  // from here in Profile Details.
  static String _colorToHex(Color c) =>
      '${(c.r * 255).round().toRadixString(16).padLeft(2, '0')}'
      '${(c.g * 255).round().toRadixString(16).padLeft(2, '0')}'
      '${(c.b * 255).round().toRadixString(16).padLeft(2, '0')}'
          .toUpperCase();

  static const double _svBoxSize = 220;
  static const double _hueBarHeight = 22;

  /// Full color palette picker: a saturation/value square + hue slider (so
  /// the user can tap/drag to pick any shade visually), plus a hex field
  /// that stays in sync both ways for precise/typed input.
  Future<String?> _pickCustomColor(BuildContext context, String current) async {
    HSVColor hsv = HSVColor.fromColor(_parseHexColor(current) ?? AppColors.evaGreen);
    final hexCtrl = TextEditingController(text: _colorToHex(hsv.toColor()));

    void updateSvFromLocal(Offset local, void Function(void Function()) setDlg) {
      final dx = local.dx.clamp(0.0, _svBoxSize);
      final dy = local.dy.clamp(0.0, _svBoxSize);
      setDlg(() {
        hsv = hsv.withSaturation(dx / _svBoxSize).withValue(1 - dy / _svBoxSize);
        hexCtrl.text = _colorToHex(hsv.toColor());
      });
    }

    void updateHueFromLocal(double dx, void Function(void Function()) setDlg) {
      final clamped = dx.clamp(0.0, _svBoxSize);
      setDlg(() {
        hsv = hsv.withHue((clamped / _svBoxSize) * 360);
        hexCtrl.text = _colorToHex(hsv.toColor());
      });
    }

    return showDialog<String>(
      context: context,
      builder: (dctx) => StatefulBuilder(
        builder: (dctx, setDlg) => AlertDialog(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
          titlePadding: const EdgeInsets.fromLTRB(22, 22, 22, 0),
          contentPadding: const EdgeInsets.fromLTRB(22, 14, 22, 0),
          actionsPadding: const EdgeInsets.fromLTRB(22, 14, 22, 22),
          title: Text('Custom Color', style: AppText.display(size: 19, weight: FontWeight.w700, letterSpacing: -0.4)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Saturation / Value picker square (hue-tinted, white->transparent, black overlay)
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: GestureDetector(
                    onPanDown: (d) => updateSvFromLocal(d.localPosition, setDlg),
                    onPanUpdate: (d) => updateSvFromLocal(d.localPosition, setDlg),
                    child: SizedBox(
                      width: _svBoxSize,
                      height: _svBoxSize,
                      child: Stack(
                        children: [
                          Container(color: HSVColor.fromAHSV(1, hsv.hue, 1, 1).toColor()),
                          Container(
                            decoration: const BoxDecoration(
                              gradient: LinearGradient(begin: Alignment.centerLeft, end: Alignment.centerRight, colors: [Colors.white, Colors.transparent]),
                            ),
                          ),
                          Container(
                            decoration: const BoxDecoration(
                              gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.transparent, Colors.black]),
                            ),
                          ),
                          Positioned(
                            left: (hsv.saturation * _svBoxSize) - 9,
                            top: ((1 - hsv.value) * _svBoxSize) - 9,
                            child: Container(
                              width: 18,
                              height: 18,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: hsv.toColor(),
                                border: Border.all(color: Colors.white, width: 2.5),
                                boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 3)],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                // Hue slider
                ClipRRect(
                  borderRadius: BorderRadius.circular(_hueBarHeight / 2),
                  child: GestureDetector(
                    onPanDown: (d) => updateHueFromLocal(d.localPosition.dx, setDlg),
                    onPanUpdate: (d) => updateHueFromLocal(d.localPosition.dx, setDlg),
                    child: SizedBox(
                      width: _svBoxSize,
                      height: _hueBarHeight,
                      child: Stack(
                        children: [
                          Container(
                            decoration: const BoxDecoration(
                              gradient: LinearGradient(colors: [
                                Color(0xFFFF0000), Color(0xFFFFFF00), Color(0xFF00FF00), Color(0xFF00FFFF),
                                Color(0xFF0000FF), Color(0xFFFF00FF), Color(0xFFFF0000),
                              ]),
                            ),
                          ),
                          Positioned(
                            left: (hsv.hue / 360 * _svBoxSize) - 3,
                            child: Container(
                              width: 6,
                              height: _hueBarHeight,
                              decoration: BoxDecoration(
                                color: Colors.white,
                                border: Border.all(color: Colors.black26),
                                borderRadius: BorderRadius.circular(3),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: hsv.toColor(),
                        shape: BoxShape.circle,
                        border: Border.all(color: AppColors.line),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        controller: hexCtrl,
                        maxLength: 6,
                        textCapitalization: TextCapitalization.characters,
                        style: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink),
                        decoration: chatInputDecoration('RRGGBB').copyWith(prefixText: '#'),
                        onChanged: (v) {
                          final parsed = _parseHexColor('#$v');
                          if (parsed != null) setDlg(() => hsv = HSVColor.fromColor(parsed));
                        },
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            ProtoButton.soft('Cancel', small: true, onTap: () => Navigator.of(dctx).pop()),
            ProtoButton(
              'Use Color',
              small: true,
              onTap: () {
                final hex = hexCtrl.text.trim();
                if (_parseHexColor('#$hex') == null) {
                  appToast(dctx, 'Enter a valid 6-digit hex color', isError: true);
                  return;
                }
                Navigator.of(dctx).pop('#${hex.toUpperCase()}');
              },
            ),
          ],
        ),
      ),
    );
  }

  Color? _parseHexColor(String hex) {
    final h = hex.replaceFirst('#', '').trim();
    if (!RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(h)) return null;
    return Color(int.parse('FF$h', radix: 16));
  }

  static const int kMaxLabelsInRegistry = 20;
  static const int kMaxLabelsPerContact = 5;

  /// Matches web's "Add Label" modal exactly: a plain select of the
  /// account's existing labels (not yet assigned to this contact), each
  /// shown with its colored dot. Creating a brand-new label is a separate
  /// step, reached via "+ Create new label" at the bottom of the list.
  Future<void> _deleteLabelFromRegistry(BuildContext dctx, ChatLabelDto label) async {
    final confirmed = await showDialog<bool>(
      context: dctx,
      // The prototype's confirm box: title, text, Cancel / Delete.
      builder: (ctx) => ChatDialog(
        title: 'Delete Label',
        children: [
          Text('Delete "${label.name}" for the whole account? This removes it from every contact it\'s assigned to.',
              style: ProtoText.t2().copyWith(height: 1.5)),
          Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            ProtoButton.soft('Cancel', small: true, onTap: () => Navigator.of(ctx).pop(false)),
            const SizedBox(width: 8),
            ProtoButton.danger('Delete', small: true, onTap: () => Navigator.of(ctx).pop(true)),
          ]),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await AppScope.of(context).chat.deleteChatLabel(label.id);
      _chatLabels = await AppScope.of(context).chat.fetchChatLabels();
    } catch (e) {
      if (mounted) appToast(context, 'Failed to delete label: ${e.toString().replaceFirst('Exception: ', '')}', isError: true);
    }
  }

  Future<void> _showAddLabelDialog({String initialName = ''}) async {
    final assigned = _currentAssignedLabelObjects;
    if (assigned.length >= kMaxLabelsPerContact) {
      appToast(context, 'Maximum $kMaxLabelsPerContact labels can be assigned to a contact', isError: true);
      return;
    }

    if (!mounted) return;
    // The prototype's "Add Label" sheet: the free labels (tap to add, bin
    // to delete from the account), then "Create new label".
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (dctx) => StatefulBuilder(
        builder: (dctx, setDlg) {
          final assignedIds = assigned.map((l) => l.id).where((id) => id.isNotEmpty).toSet();
          final assignedNames = assigned.map((l) => l.name.toLowerCase()).toSet();
          final available = _chatLabels.where((l) => !assignedIds.contains(l.id) && !assignedNames.contains(l.name.toLowerCase())).toList();
          return ChatSheet(
            title: 'Add Label',
            subtitle: 'Contact: $name',
            children: [
              if (available.isEmpty)
                Text(
                  _chatLabels.isEmpty
                      ? 'No labels created yet. Create one below first.'
                      : 'All available labels are already assigned to this contact.',
                  style: ProtoText.t3(),
                )
              else
                ChatSheetList(children: [
                  for (final label in available)
                    InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: () async {
                        Navigator.of(dctx).pop();
                        await _assignLabel(label.name);
                      },
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
                        child: Row(children: [
                          ChatLabelDot(color: _parseHexColor(label.color) ?? AppColors.evaGreen, size: 12),
                          const SizedBox(width: 12),
                          Expanded(child: Text(label.name, style: AppText.sans(size: 14, weight: FontWeight.w700, color: ChatColors.ink))),
                          _RoundIconButton(
                            icon: Icons.delete_outline_rounded,
                            tooltip: 'Delete ${label.name}',
                            onTap: () async {
                              await _deleteLabelFromRegistry(dctx, label);
                              setDlg(() {});
                            },
                          ),
                        ]),
                      ),
                    ),
                ]),
              ProtoButton.outline(
                'Create new label',
                icon: Icons.add_rounded,
                block: true,
                onTap: () {
                  Navigator.of(dctx).pop();
                  _showCreateLabelDialog();
                },
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _showCreateLabelDialog({String initialName = ''}) async {
    if (_chatLabels.length >= kMaxLabelsInRegistry) {
      appToast(context, 'Maximum $kMaxLabelsInRegistry labels can be created for this account', isError: true);
      return;
    }
    final nameCtrl = TextEditingController(text: initialName);
    final tagsList = _currentTagsList;
    String selectedColor = _labelColorPalette.first.$1;
    Color? customColor;

    if (!mounted) return;
    // The prototype's "New Label" form sheet: name, colour swatches, Create.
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
                children: <Widget>[
                  ..._labelColorPalette.map((c) {
                    final isSel = selectedColor == c.$1;
                    return GestureDetector(
                      onTap: () => setDlg(() => selectedColor = c.$1),
                      child: ChatSwatch(color: c.$2, selected: isSel),
                    );
                  }),
                  // "Custom" swatch — opens a hex-code picker for any color.
                  Builder(builder: (_) {
                    final isCustomSel = customColor != null && !_labelColorPalette.any((c) => c.$1 == selectedColor);
                    return GestureDetector(
                      onTap: () async {
                        final picked = await _pickCustomColor(dctx, customColor != null ? selectedColor : '#FFFFFF');
                        if (picked != null) {
                          setDlg(() {
                            selectedColor = picked;
                            customColor = _parseHexColor(picked);
                          });
                        }
                      },
                      child: ChatSwatch(
                        color: isCustomSel ? customColor! : AppColors.surface2,
                        selected: isCustomSel,
                        child: isCustomSel ? null : const Icon(Icons.colorize_rounded, size: 14, color: AppColors.ink3),
                      ),
                    );
                  }),
                ],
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
                if (_chatLabels.any((l) => l.name.toLowerCase() == name.toLowerCase())) {
                  appToast(dctx, 'A label with this name already exists', isError: true);
                  return;
                }
                Navigator.of(dctx).pop();
                await _addLabelWithColor(name, selectedColor, tagsList);
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _sendPaymentNotification() async {
    for (final item in _paymentProducts) {
      if (item.nameCtrl.text.trim().isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Please enter product name for all items.')),
        );
        return;
      }
      final price = double.tryParse(item.priceCtrl.text) ?? -1.0;
      if (price < 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Please enter a valid price.')),
        );
        return;
      }
    }

    final formattedProducts = _paymentProducts.map((p) {
      final name = p.nameCtrl.text.trim();
      final price = double.tryParse(p.priceCtrl.text) ?? 0.0;
      final quantity = int.tryParse(p.qtyCtrl.text) ?? 1;
      return {
        'name': name,
        'price': price,
        'quantity': quantity,
        'total': price * quantity,
      };
    }).toList();

    final payload = {
      'userNumber': number,
      'products': formattedProducts,
      'subtotal': _subtotal,
      'discount': _discount,
      'subtotalAfterDiscount': _subtotal - _discount,
      'shippingPrice': _shipping,
      'taxRate': _taxRate,
      'taxAmount': _taxAmount,
      'totalAmount': _totalAmount,
      'description': _descriptionCtrl.text.trim(),
    };

    setState(() => _loading = true);
    final scope = AppScope.of(context);
    final paymentsService = scope.payments;
    final chatService = scope.chat;
    try {
      await paymentsService.notifyPayment(payload);
      await chatService.setIntervene(number, true);
      
      _paymentProducts.clear();
      _paymentProducts.add(_PaymentProductItem());
      _paymentProducts[0].priceCtrl.addListener(_onPaymentFormChanged);
      _paymentProducts[0].qtyCtrl.addListener(_onPaymentFormChanged);
      _descriptionCtrl.clear();
      _discountCtrl.text = '0';
      _shippingCtrl.text = '0';
      _taxRateCtrl.text = '5';
      
      await _loadAll();
      
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Payment Notification sent successfully!')),
        );
      }
    } catch (e) {
      debugPrint("Error sending payment link: $e");
      if (mounted) {
        setState(() => _loading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to send payment link: $e')),
        );
      }
    }
  }

  bool _isExpanded(String title) => _expanded[title] ?? false;

  /// One collapsible section, as the prototype's accordion (`.acc`): a
  /// hairline above, a paper icon tile (green tint when open), the title
  /// with a one-line [subtitle] summary under it, and a turning chevron.
  Widget _section(IconData icon, String title, {required Widget child, Widget? trailing, String? subtitle}) {
    final isExpanded = _isExpanded(title);
    return Container(
      decoration: const BoxDecoration(border: Border(top: BorderSide(color: ChatColors.border))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: () {
              setState(() {
                _expanded[title] = !isExpanded;
              });
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Row(
                children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    width: 34,
                    height: 34,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: isExpanded ? ChatColors.greenTint : ChatColors.paper,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(icon, size: 18, color: isExpanded ? ChatColors.green : ChatColors.ink),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: AppText.sans(size: 13.5, weight: FontWeight.w700, color: ChatColors.ink),
                        ),
                        if (subtitle != null && subtitle.isNotEmpty) ...[
                          const SizedBox(height: 1),
                          Text(
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppText.sans(size: 11.5, weight: FontWeight.w500, color: ChatColors.muted),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (trailing != null) ...[
                    trailing,
                    const SizedBox(width: 8),
                  ],
                  AnimatedRotation(
                    turns: isExpanded ? 0.5 : 0,
                    duration: const Duration(milliseconds: 200),
                    child: const Icon(Icons.keyboard_arrow_down_rounded, size: 20, color: ChatColors.muted),
                  ),
                ],
              ),
            ),
          ),
          if (isExpanded)
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: child,
            ),
        ],
      ),
    );
  }

  /// Summary under "Active Sessions": the same window the section counts
  /// down, as "Open · 14h 12m left".
  String _sessionSubtitle() {
    bool running(Map<String, String> t) => t['hours'] != '00' || t['mins'] != '00' || t['secs'] != '00';
    final sessionObj = _contactDetails?['session'] as Map?;
    Map<String, String>? left;
    if ((sessionObj?['service'] ?? sessionObj?['utility']) != null) {
      final t = _sessionCountdown(sessionObj?['service'] != null ? 'service' : 'utility');
      if (running(t)) left = t;
    }
    if (left == null && _lastIncomingMessageAt != null) {
      final expiry = _lastIncomingMessageAt!.toLocal().add(const Duration(hours: 24));
      if (!expiry.difference(DateTime.now()).isNegative) left = _sessionCountdown('service');
    }
    if (left == null) return 'No active session';
    final h = int.tryParse(left['hours'] ?? '') ?? 0;
    final m = int.tryParse(left['mins'] ?? '') ?? 0;
    return 'Open · ${h}h ${m}m left';
  }

  static String _count(int n, String one) => n == 1 ? '1 $one' : '$n ${one}s';

  @override
  Widget build(BuildContext context) {
    final assignedLabels = _currentAssignedLabelObjects;
    final freeTagsList = _currentFreeTagsList;
    final groupsList = _currentGroupsList;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;

    return Material(
      color: Colors.transparent,
      // iOS number pads (discount, shipping, tax…) have no Done key: a tap on
      // blank space puts the keyboard away, as does scrolling the list.
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
        child: Container(
        height: double.infinity,
        clipBehavior: Clip.antiAlias,
        // The prototype's side panel: white, 28px corners on the left, a soft
        // shadow cast to the left.
        decoration: const BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.horizontal(left: Radius.circular(28)),
          boxShadow: [BoxShadow(color: Color(0x4009180E), blurRadius: 40, offset: Offset(-12, 0))],
        ),
        // A dialog has no Scaffold to make room for the keyboard, so the
        // panel ends at its top; otherwise the list ran on underneath and
        // Send Payment Link could never be scrolled into view.
        child: Padding(
          padding: EdgeInsets.only(bottom: keyboard),
          child: SafeArea(
          bottom: keyboard == 0,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 2, 16, 10),
                child: Row(
                  children: [
                    Text('Profile Details', style: AppText.display(size: 18, weight: FontWeight.w600, letterSpacing: -0.2)),
                    const Spacer(),
                    ProtoIconButton(Icons.close_rounded, tooltip: 'Close', color: ChatColors.body, onTap: () => Navigator.of(context).pop()),
                  ],
                ),
              ),
          Expanded(
            child: _loading
                // The prototype's loading rows.
                ? const SkeletonList(
                    itemCount: 4,
                    avatarSize: 46,
                    dividers: false,
                    trailing: false,
                    padding: EdgeInsets.fromLTRB(20, 14, 20, 30),
                  )
                : ListView(
                    padding: const EdgeInsets.fromLTRB(20, 6, 20, 30),
                    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(0, 8, 0, 14),
                        child: Column(
                          children: [
                            Stack(
                              clipBehavior: Clip.none,
                              children: [
                                ChatAvatar(initials: _initials(name), size: 76),
                                Positioned(
                                  right: 2,
                                  bottom: 2,
                                  child: Container(
                                    width: 16,
                                    height: 16,
                                    decoration: BoxDecoration(
                                      color: AppColors.evaGreen,
                                      shape: BoxShape.circle,
                                      border: Border.all(color: Colors.white, width: 3),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(chatPhoneLabel(name),
                                textAlign: TextAlign.center,
                                style: AppText.display(size: 20, weight: FontWeight.w600, letterSpacing: -0.2)),
                            const SizedBox(height: 6),
                            InkWell(
                              borderRadius: BorderRadius.circular(8),
                              onTap: () {
                                Clipboard.setData(ClipboardData(text: number));
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(content: Text('Phone number copied!')),
                                );
                              },
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(Icons.phone_outlined, size: 14, color: ChatColors.muted),
                                  const SizedBox(width: 6),
                                  Text(
                                    chatPhoneLabel(number),
                                    style: AppText.sans(size: 13, weight: FontWeight.w600, color: ChatColors.ink),
                                  ),
                                  const SizedBox(width: 6),
                                  const Icon(Icons.copy_rounded, size: 14, color: ChatColors.muted),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      Row(
                        children: [
                          Expanded(
                            child: _pillBtn(Icons.call_outlined, 'Call', () async {
                              final telUrl = Uri.parse('tel:$number');
                              try {
                                final launched = await launchUrl(telUrl);
                                if (!launched && mounted) {
                                  appToast(context, 'Could not initiate phone call.');
                                }
                              } catch (e) {
                                if (mounted) {
                                  appToast(context, 'Error: $e');
                                }
                              }
                            }),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: _pillBtn(
                              _isMuted ? Icons.volume_off_outlined : Icons.notifications_none_rounded,
                              _isMuted ? 'Muted' : 'Mute',
                              _toggleMute,
                              isActive: _isMuted,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      
                      // 1. Assigned Agent Section
                      _section(Icons.person_outline_rounded, 'Assigned Agent',
                          subtitle: _assignedAgents.isEmpty
                              ? 'Unassigned'
                              : _assignedAgents.map((a) => '${a['username'] ?? a['name'] ?? 'Agent'}').join(', '),
                          child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Conversation owner', style: ProtoText.t3()),
                          const SizedBox(height: 10),
                          if (_assignedAgents.isEmpty) ...[
                            Text('No agents assigned yet.', style: ProtoText.t3()),
                            const SizedBox(height: 10),
                          ],
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              ..._assignedAgents.map((agent) {
                                final username = agent['username'] ?? agent['name'] ?? 'Agent';
                                final initials = username.substring(0, 1).toUpperCase();
                                return _RemovableChip(
                                  label: username,
                                  green: true,
                                  leading: Container(
                                    width: 18,
                                    height: 18,
                                    alignment: Alignment.center,
                                    decoration: const BoxDecoration(color: AppColors.evaGreen, shape: BoxShape.circle),
                                    child: Text(initials, style: AppText.sans(size: 9, weight: FontWeight.w800, color: Colors.white)),
                                  ),
                                  onRemove: () async {
                                    final agentId = (agent['_id'] ?? agent['id'] ?? '').toString();
                                    setState(() => _loading = true);
                                    // Remove this specific agent — send remaining IDs
                                    final remainingIds = _assignedAgents
                                        .map((a) => (a['_id'] ?? a['id'] ?? '').toString())
                                        .where((id) => id.isNotEmpty && id != agentId)
                                        .toList();
                                    await AppScope.of(context).chat.assignAgents(number, remainingIds);
                                    await _loadAll();
                                  },
                                );
                              }),
                              ProtoChip(
                                label: 'Add agent',
                                icon: Icons.add_rounded,
                                onTap: _showAddAgentDialog,
                              ),
                            ],
                          ),
                        ],
                      )),

                      // 2. Status Details Section
                      _section(Icons.show_chart_rounded, 'Status Details', subtitle: activityStatus, child: Column(
                        children: [
                          _kv('User Active Status', activityStatus),
                          _kv('Last Conversation', readableTimestamp),
                          _kv('Template Messages', systemNonInteractiveCount.toString()),
                          _kv('Session Messages', userCount.toString()),
                          _kv('First User Message', firstUserMessageText),
                          _kv('Lead Status', '', trailing: _buildLeadStatusPill()),
                          _kv('Groups', '', trailing: _chipsWithAdd(
                            chips: [
                              for (final g in groupsList)
                                _removableChip(
                                  label: g,
                                  onRemove: () => _updateGroups(groupsList.where((x) => x != g).toList()),
                                ),
                            ],
                            onAdd: _showAddGroupDialog,
                            addTooltip: 'Add to group',
                          )),
                          _kv('Labels', '', last: true, trailing: _chipsWithAdd(
                            chips: [
                              for (final label in assignedLabels)
                                _removableChip(
                                  label: label.name,
                                  dot: _parseHexColor(label.color) ?? AppColors.evaGreen,
                                  onRemove: () => _unassignLabel(label.name),
                                ),
                            ],
                            onAdd: _showAddLabelDialog,
                            addTooltip: 'Add label',
                          )),
                        ],
                      )),

                      // 3. Active Sessions Section — matches React/Web CountdownTimer
                      // Uses last incoming customer message timestamp + 24h (matches web logic)
                      _section(Icons.timer_outlined, 'Active Sessions', subtitle: _sessionSubtitle(), child: Builder(
                        builder: (context) {
                          final sessionObj = _contactDetails?['session'] as Map?;
                          // Show ONLY Utility session timer alone (hide Marketing & Authentication)
                          final activeSessions = <(String, Map<String, String>, String)>[];

                          final utilityData = sessionObj?['service'] ?? sessionObj?['utility'];
                          if (utilityData != null) {
                            final key = sessionObj?['service'] != null ? 'service' : 'utility';
                            final timeLeft = _sessionCountdown(key);
                            final isActive = timeLeft['hours'] != '00' || timeLeft['mins'] != '00' || timeLeft['secs'] != '00';
                            if (isActive) {
                              activeSessions.add(('service', timeLeft, 'SERVICE WINDOW · UTILITY'));
                            }
                          }

                          // Fallback: use last incoming customer message + 24h (matches web logic)
                          if (activeSessions.isEmpty && _lastIncomingMessageAt != null) {
                            final expiry = _lastIncomingMessageAt!.toLocal().add(const Duration(hours: 24));
                            final remaining = expiry.difference(DateTime.now());
                            if (!remaining.isNegative) {
                              final timeLeft = _sessionCountdown('service');
                              activeSessions.add(('service', timeLeft, 'SERVICE WINDOW · UTILITY'));
                            }
                          }

                          if (activeSessions.isEmpty) {
                            return Text('No active sessions', style: ProtoText.t3());
                          }

                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: activeSessions.map((s) {
                              final label = s.$3;
                              final timeLeft = s.$2;
                              final isActive = timeLeft['hours'] != '00' || timeLeft['mins'] != '00' || timeLeft['secs'] != '00';
                              final h = int.tryParse(timeLeft['hours']!) ?? 0;
                              final m = int.tryParse(timeLeft['mins']!) ?? 0;
                              // Amber = expiring within 30 minutes (matches web .amber class)
                              final isAmber = isActive && h == 0 && m < 30;
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  // The prototype's label row: a dot and the window name.
                                  Row(
                                    children: [
                                      Container(
                                        width: 8,
                                        height: 8,
                                        decoration: BoxDecoration(
                                          color: isActive
                                              ? (isAmber ? const Color(0xFFB47608) : AppColors.evaGreen)
                                              : AppColors.ink4,
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Text(
                                        label,
                                        style: AppText.sans(size: 11, weight: FontWeight.w700, color: ChatColors.muted, letterSpacing: 0.4),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                  // The three timer boxes (`.timer`).
                                  Row(
                                    children: [
                                      _countdown(timeLeft['hours']!, 'HOURS', amber: isAmber),
                                      const SizedBox(width: 8),
                                      _countdown(timeLeft['mins']!, 'MINS', amber: isAmber),
                                      const SizedBox(width: 8),
                                      _countdown(timeLeft['secs']!, 'SECS', amber: isAmber),
                                    ],
                                  ),
                                ],
                              );
                            }).toList(),
                          );
                        },
                      )),

                      // 4. Payments Section
                      _section(Icons.currency_rupee_rounded, 'Payments',
                          subtitle: 'Create a payment request', child: _paymentsForm()),

                      // 5. Catalogs Section
                      _section(Icons.shopping_bag_outlined, 'Catalogs',
                          subtitle: _catalogs.isEmpty
                              ? 'No catalogs connected'
                              : _catalogs.map((c) => '${c['name'] ?? 'Catalog'}').join(', '),
                          child: Column(
                        children: [
                          if (_catalogs.isEmpty)
                            Text('No catalogs connected yet.', style: ProtoText.t3()),
                          ..._catalogs.map((catalog) => _catalogSection(catalog)),
                        ],
                      )),

                      // 6. Customer Journey Section
                      _section(Icons.route_rounded, 'Customer Journey',
                          subtitle: _events.isEmpty ? 'No events yet' : _count(_events.length, 'event'),
                          child: _journey()),

                      // 7. Tags Section — plain free-text tags, distinct from
                      // the managed Labels shown above in Status Details.
                      _section(
                        Icons.sell_outlined,
                        'Tags',
                        subtitle: freeTagsList.isEmpty ? 'No tags yet' : _count(freeTagsList.length, 'tag'),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (freeTagsList.isEmpty)
                              Text('No tags added yet.', style: ProtoText.t3())
                            else
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: freeTagsList
                                    .map((tag) => _RemovableChip(
                                          label: tag,
                                          green: true,
                                          onRemove: () async {
                                            await _removeFreeTag(tag);
                                          },
                                        ))
                                    .toList(),
                              ),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: _tagController,
                                    style: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink),
                                    decoration: chatInputDecoration('Add a tag...', padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13)),
                                    onSubmitted: (val) async {
                                      final tag = val.trim();
                                      if (tag.isNotEmpty) {
                                        _tagController.clear();
                                        await _addFreeTag(tag);
                                      }
                                    },
                                  ),
                                ),
                                const SizedBox(width: 8),
                                _SendCircle(
                                  tooltip: 'Add tag',
                                  onTap: () async {
                                    final tag = _tagController.text.trim();
                                    _tagController.clear();
                                    await _addFreeTag(tag);
                                  },
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),

                      // 8. Notes Section
                      _section(
                        Icons.sticky_note_2_outlined,
                        'Notes',
                        subtitle: _notes.isEmpty ? 'Visible to your team only' : _count(_notes.length, 'note'),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (_notes.isEmpty)
                              Text('No notes yet', style: ProtoText.t3().copyWith(fontStyle: FontStyle.italic)),
                            if (_notes.isNotEmpty)
                              ..._notes.map((noteObj) {
                                final noteText = (noteObj['note'] ?? noteObj['text'] ?? noteObj['content'] ?? noteObj['description'] ?? '').toString();
                                final meta = noteObj['metadata'] is Map ? noteObj['metadata'] as Map : const {};
                                final addedBy = (noteObj['username'] ?? noteObj['by'] ?? noteObj['addedBy'] ?? noteObj['agent'] ?? noteObj['agentName'] ?? noteObj['createdByName'] ?? noteObj['createdBy'] ?? noteObj['user'] ?? noteObj['userName'] ?? meta['username'] ?? meta['by'] ?? meta['agentName'] ?? '').toString().trim();
                                final dtRaw = noteObj['createdAt'] ?? noteObj['timestamp'] ?? noteObj['date'];
                                String timeStr = '';
                                if (dtRaw != null) {
                                  final dt = DateTime.tryParse(dtRaw.toString());
                                  if (dt != null) {
                                    final d = dt.toLocal();
                                    timeStr = '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
                                  }
                                }
                                final subtitle = [
                                  if (addedBy.isNotEmpty && addedBy != 'null') 'Added by $addedBy',
                                  if (timeStr.isNotEmpty) timeStr,
                                ].join(' · ');

                              // The prototype's note card: text, who/when, edit and delete.
                              return Container(
                                margin: const EdgeInsets.only(bottom: 10),
                                padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
                                decoration: BoxDecoration(
                                  color: AppColors.surface2,
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border.all(color: const Color(0xFFE9EFE6)),
                                ),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.center,
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(noteText, style: AppText.sans(size: 13, weight: FontWeight.w600, color: AppColors.ink)),
                                          if (subtitle.isNotEmpty) ...[
                                            const SizedBox(height: 3),
                                            Text(subtitle, style: ProtoText.t3()),
                                          ],
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    _RoundIconButton(
                                      icon: Icons.edit_outlined,
                                      tooltip: 'Edit note',
                                      onTap: () {
                                        final editController = TextEditingController(text: noteText);
                                        // The prototype's "Edit Note" form sheet.
                                        showModalBottomSheet(
                                          context: context,
                                          backgroundColor: Colors.transparent,
                                          isScrollControlled: true,
                                          builder: (ctx) => ChatSheet(
                                            title: 'Edit Note',
                                            children: [
                                              ChatField(
                                                'Note',
                                                required: true,
                                                child: TextField(
                                                  controller: editController,
                                                  maxLines: 3,
                                                  maxLength: 500,
                                                  style: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink),
                                                  decoration: chatInputDecoration('Edit your note here...', padding: const EdgeInsets.all(14)),
                                                ),
                                              ),
                                              ProtoButton(
                                                'Save',
                                                block: true,
                                                onTap: () async {
                                                  final newVal = editController.text.trim();
                                                  if (newVal.isEmpty) return;
                                                  final chatRepo = AppScope.of(context).chat;
                                                  Navigator.of(ctx).pop();
                                                  setState(() => _loading = true);
                                                  try {
                                                    await chatRepo.deleteNote(number, noteText);
                                                    await chatRepo.addNote(number, newVal);
                                                  } catch (e) {
                                                    debugPrint('Error editing note: $e');
                                                  } finally {
                                                    await _loadAll();
                                                  }
                                                },
                                              ),
                                            ],
                                          ),
                                        );
                                      },
                                    ),
                                    _RoundIconButton(
                                      icon: Icons.delete_outline_rounded,
                                      tooltip: 'Delete note',
                                      onTap: () async {
                                        // Ask first, as the web does; delete only on "Yes, Delete".
                                        final ok = await showDialog<bool>(
                                          context: context,
                                          builder: (ctx) => protoConfirmDialog(
                                            title: 'Delete Note?',
                                            text: 'Are you sure you want to delete this note?',
                                            cancelLabel: 'Cancel',
                                            onCancel: () => Navigator.of(ctx).pop(false),
                                            okLabel: 'Yes, Delete',
                                            onOk: () => Navigator.of(ctx).pop(true),
                                            danger: true,
                                          ),
                                        );
                                        if (ok != true || !mounted) return;
                                        setState(() => _loading = true);
                                        try {
                                          await AppScope.of(context).chat.deleteNote(number, noteText);
                                        } catch (e) {
                                          if (mounted) appToast(context, 'Failed to delete note', isError: true);
                                        } finally {
                                          await _loadAll();
                                        }
                                      },
                                    ),
                                  ],
                                ),
                              );
                            }),
                            if (_notes.isEmpty) const SizedBox(height: 10),
                            Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: _noteController,
                                    maxLines: 1,
                                    maxLength: 500,
                                    style: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink),
                                    decoration: chatInputDecoration('Type a note...', padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13)),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                _SendCircle(
                                  tooltip: 'Add note',
                                  onTap: () async {
                                    final note = _noteController.text.trim();
                                    if (note.isNotEmpty) {
                                      setState(() => _loading = true);
                                      await AppScope.of(context).chat.addNote(number, note);
                                      _noteController.clear();
                                      await _loadAll();
                                    }
                                  },
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Align(
                              alignment: Alignment.centerRight,
                              child: Text('${_noteController.text.length}/500', style: ProtoText.t3()),
                            ),
                          ],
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
  ),
);
}

  /// Call / Mute: the prototype's small soft buttons; Mute turns green once on.
  Widget _pillBtn(IconData icon, String label, VoidCallback onTap, {bool isActive = false}) => isActive
      ? ProtoButton(label, icon: icon, small: true, block: true, onTap: onTap)
      : ProtoButton.soft(label, icon: icon, small: true, block: true, onTap: onTap);

  Widget _buildLeadStatusPill() {
    final isConverted = _isLeadConverted ||
        _contactDetails?['isConverted'] == true ||
        _contactDetails?['isCoverted'] == true ||
        _contactDetails?['contact']?['isConverted'] == true ||
        _contactDetails?['contact']?['isCoverted'] == true ||
        _contactDetails?['lead']?['isConverted'] == true ||
        _contactDetails?['lead']?['isCoverted'] == true;

    final leadStatusRaw = (
      _leadStatusName ??
      _contactDetails?['contact']?['leadStatus'] ??
      _contactDetails?['leadStatus'] ??
      ''
    ).toString().trim();

    final lower = leadStatusRaw.toLowerCase();

    // 1. If converted, display Customer matching webapp (green pill with a tick)
    if (isConverted || lower == 'customer' || lower == 'converted') {
      return const ProtoPill('Customer', icon: Icons.check_rounded);
    }

    // 2. If existing lead
    if (_leadExists || leadStatusRaw.isNotEmpty) {
      final label = leadStatusRaw.isNotEmpty ? leadStatusRaw : 'Active Lead';
      return ProtoPill(label);
    }

    // 3. If not in leads, allow adding to leads (the prototype's outlined blue pill)
    return Semantics(
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _addingLead ? null : _addToLeads,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: const Color(0xFF3B82F6), width: 1.5),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (_addingLead) ...[
              const SizedBox(width: 9, height: 9, child: CircularProgressIndicator(strokeWidth: 1.5, color: Color(0xFF1D4FB8))),
              const SizedBox(width: 5),
            ],
            Text(
              'Add to Leads',
              style: AppText.sans(size: 10.5, weight: FontWeight.w800, color: const Color(0xFF1D4FB8)),
            ),
          ]),
        ),
      ),
    );
  }

  /// Lead Status › "Add to Leads": saves this chat as a lead the way the
  /// web's Live Chat does (source "Chat-Sync", contact's email/company/tags).
  Future<void> _addToLeads() async {
    setState(() => _addingLead = true);
    try {
      final contact = _contactDetails?['contact'];
      await createLeadFromChat(
        AppScope.of(context),
        name: name,
        number: number,
        contact: contact is Map ? contact.cast<String, dynamic>() : null,
      );
      if (!mounted) return;
      setState(() {
        _leadExists = true;
        _leadStatusName = 'New Lead';
      });
      appToast(context, 'Lead created successfully!');
    } catch (e) {
      if (mounted) appToast(context, '$e'.replaceFirst('Exception: ', ''), isError: true);
    } finally {
      if (mounted) setState(() => _addingLead = false);
    }
  }

  Widget _chipsWithAdd({required List<Widget> chips, required VoidCallback onAdd, required String addTooltip}) =>
      Flexible(flex: 2, child: ChipsWithAddButton(chips: chips, onAdd: onAdd, addTooltip: addTooltip));

  Widget _removableChip({required String label, Color? dot, required Future<void> Function() onRemove}) => _RemovableChip(
        label: label,
        leading: dot == null ? null : ChatLabelDot(color: dot, size: 11),
        onRemove: onRemove,
      );

  /// A row of the prototype's key–value list (`.kv`): muted key, bold value
  /// on the right, a hairline under every row but the [last].
  Widget _kv(String k, String v, {Widget? trailing, bool last = false}) => Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(border: last ? null : const Border(bottom: BorderSide(color: ChatColors.line2))),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: trailing != null ? CrossAxisAlignment.center : CrossAxisAlignment.start,
          children: [
            Flexible(child: Text(k, style: AppText.sans(size: 13, weight: FontWeight.w500, color: ChatColors.muted))),
            const SizedBox(width: 12),
            if (trailing != null)
              trailing
            else
              Flexible(
                child: Text(v, textAlign: TextAlign.right, style: AppText.sans(size: 13, weight: FontWeight.w700, color: AppColors.ink)),
              ),
          ],
        ),
      );

  /// One box of the session timer (`.timer div`): the number in the heading
  /// font over its unit, on a green tint (amber in the last half hour).
  Widget _countdown(String value, String label, {bool amber = false}) => Expanded(
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
          decoration: BoxDecoration(
            color: amber ? const Color(0xFFFEF6E6) : ChatColors.greenTint,
            border: Border.all(color: amber ? const Color(0xFFF8E3B0) : ChatColors.tintBorder),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                value,
                style: AppText.display(size: 23, weight: FontWeight.w600, color: AppColors.ink)
                    .copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
              ),
              const SizedBox(height: 2),
              Text(
                label,
                style: AppText.sans(size: 10, weight: FontWeight.w700, color: ChatColors.muted, letterSpacing: 0.5),
              ),
            ],
          ),
        ),
      );

  Widget _paymentsForm() {
    TextField input(TextEditingController c, {String? hint, TextInputType? type, int maxLines = 1}) => TextField(
          controller: c,
          keyboardType: type,
          maxLines: maxLines,
          minLines: maxLines > 1 ? maxLines : null,
          style: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink),
          decoration: chatInputDecoration(hint, padding: maxLines > 1 ? const EdgeInsets.all(14) : null),
        );
    const decimal = TextInputType.numberWithOptions(decimal: true);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ..._paymentProducts.asMap().entries.map((entry) {
          final index = entry.key;
          final item = entry.value;

          final price = double.tryParse(item.priceCtrl.text) ?? 0.0;
          final qty = double.tryParse(item.qtyCtrl.text) ?? 0.0;
          final itemTotal = price * qty;

          // The prototype's item card: page-coloured, 20px corners.
          return Container(
            key: ValueKey(item),
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.surface2,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: const Color(0xFFE9EFE6)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(child: Text('Item #${index + 1}', style: AppText.sans(size: 14, weight: FontWeight.w700, color: AppColors.ink))),
                    if (_paymentProducts.length > 1)
                      _RoundIconButton(
                        icon: Icons.delete_outline_rounded,
                        tooltip: 'Remove item',
                        onTap: () => _removePaymentProduct(index),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                ChatField('Product name', child: input(item.nameCtrl, hint: 'Enter product name')),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(child: ChatField('Price (₹)', child: input(item.priceCtrl, type: decimal))),
                    const SizedBox(width: 8),
                    Expanded(child: ChatField('Qty', child: input(item.qtyCtrl, type: TextInputType.number))),
                  ],
                ),
                const SizedBox(height: 8),
                Text.rich(
                  TextSpan(children: [
                    const TextSpan(text: 'Item total '),
                    TextSpan(text: '₹${itemTotal.toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.ink2)),
                  ]),
                  style: ProtoText.t3(),
                ),
              ],
            ),
          );
        }),
        Row(
          children: [
            ProtoButton.outline('Add Item', icon: Icons.add_rounded, small: true, onTap: _addPaymentProduct),
            const Spacer(),
            Text.rich(TextSpan(children: [
              const TextSpan(text: 'Subtotal '),
              TextSpan(text: '₹${_subtotal.toStringAsFixed(2)}', style: AppText.display(size: 15, weight: FontWeight.w700, color: AppColors.ink)),
            ]), style: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink)),
          ],
        ),
        const SizedBox(height: 10),
        ChatField('Description (optional)', child: input(_descriptionCtrl, hint: 'Add some details...', maxLines: 2)),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(child: ChatField('Discount (₹)', child: input(_discountCtrl, type: decimal))),
            const SizedBox(width: 8),
            Expanded(child: ChatField('Shipping (₹)', child: input(_shippingCtrl, type: decimal))),
          ],
        ),
        const SizedBox(height: 10),
        ChatField('Tax Rate (%)', child: input(_taxRateCtrl, type: decimal)),
        const SizedBox(height: 10),
        // The totals card (tint, `.kv` rows, the Total in bold).
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          decoration: BoxDecoration(
            color: ChatColors.greenTint,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: ChatColors.tintBorder),
          ),
          child: Column(
            children: [
              _summaryRow('Subtotal', '₹${_subtotal.toStringAsFixed(2)}'),
              _summaryRow('Discount', '-₹${_discount.toStringAsFixed(2)}'),
              _summaryRow('Shipping', '₹${_shipping.toStringAsFixed(2)}'),
              _summaryRow('Tax', '₹${_taxAmount.toStringAsFixed(2)}'),
              _summaryRow('Total', '₹${_totalAmount.toStringAsFixed(2)}', total: true),
            ],
          ),
        ),
        const SizedBox(height: 10),
        ProtoButton(
          'Send Payment Link',
          icon: Icons.link_rounded,
          block: true,
          onTap: _sendPaymentNotification,
        ),
      ],
    );
  }

  Widget _summaryRow(String label, String value, {bool total = false}) => ProtoKV(label, value: value, last: total, total: total);

  Widget _catalogSection(Map<String, dynamic> catalog) {
    final mongoId = (catalog['_id'] ?? catalog['id'] ?? '').toString();
    final fbCatalogId = (catalog['catalogId'] ?? '').toString();
    final id = fbCatalogId.isNotEmpty ? fbCatalogId : mongoId;
    final name = (catalog['name'] ?? 'Catalog').toString();
    
    final isExpanded = _expandedCatalogs[id] ?? true;
    final products = _catalogProducts[id] ?? const [];
    final count = products.isNotEmpty ? products.length : (catalog['productCount'] ?? 0);

    // The prototype's catalog card: shop tile, name and count, then a row
    // per product with the round send button.
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFE9EFE6)),
        boxShadow: const [BoxShadow(color: Color(0x0A15231A), blurRadius: 2, offset: Offset(0, 1))],
      ),
      child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () {
            setState(() {
              _expandedCatalogs[id] = !isExpanded;
            });
          },
          child: Row(
            children: [
              const ProtoTile(Icons.shopping_bag_outlined, size: 38, pal: ProtoPal.orange),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name, style: AppText.sans(size: 14, weight: FontWeight.w700, color: AppColors.ink)),
                    Text('$count products · synced recently', style: ProtoText.t3()),
                  ],
                ),
              ),
              AnimatedRotation(
                turns: isExpanded ? 0.5 : 0,
                duration: const Duration(milliseconds: 200),
                child: const Icon(Icons.keyboard_arrow_down_rounded, size: 20, color: ChatColors.muted),
              ),
            ],
          ),
        ),
        if (isExpanded) ...[
          if (products.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text('No products in this catalog.', style: ProtoText.t3()),
            ),
          ...products.asMap().entries.map((e) => Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Row(
              children: [
                Builder(builder: (_) {
                  final product = e.value;
                  const tiles = [ProtoPal.amber, ProtoPal.red, ProtoPal.sky, ProtoPal.green, ProtoPal.purple];
                  final tile = ProtoTile(Icons.inventory_2_outlined, size: 38, pal: tiles[e.key % tiles.length]);
                  if (product.image.isEmpty) return tile;
                  return ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Image.network(
                      product.image,
                      width: 38,
                      height: 38,
                      fit: BoxFit.cover,
                      errorBuilder: (context, error, stackTrace) => tile,
                    ),
                  );
                }),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        e.value.name,
                        style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: AppColors.ink),
                      ),
                      Text(
                        '${e.value.price.toStringAsFixed(2)} ${e.value.currency}',
                        style: ProtoText.t3(),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Builder(builder: (_) {
                  final product = e.value;
                  return _SendProductButton(
                  disabled: widget.sessionClosed,
                  tooltip: 'Send ${product.name}',
                  onTap: () async {
                    // Guard: 24-hour session must be open to send catalog products via WhatsApp
                    if (widget.sessionClosed) {
                      await showDialog(
                        context: context,
                        builder: (ctx) => ChatDialog(
                          title: 'Session Expired',
                          leading: const Icon(Icons.access_time_rounded, color: Color(0xFFB47608), size: 22),
                          children: [
                            Text(
                              'The 24-hour WhatsApp conversation window is closed.\n\nPlease go back and send a Template message to re-open the session before sending catalog products.',
                              style: ProtoText.t2().copyWith(height: 1.5),
                            ),
                            ProtoButton('OK', block: true, onTap: () => Navigator.of(ctx).pop()),
                          ],
                        ),
                      );
                      return;
                    }
                    setState(() => _loading = true);
                    try {
                      await AppScope.of(context).commerce.sendCatalogProduct(
                        catalogId: id,
                        productIds: [product.productId.isNotEmpty ? product.productId : product.id],
                        userNumber: number,
                      );
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Row(
                              children: [
                                const Icon(Icons.check_circle_outline_rounded, color: Colors.white, size: 18),
                                const SizedBox(width: 10),
                                const Text('Catalog product sent to chat!'),
                              ],
                            ),
                            backgroundColor: AppColors.evaGreen,
                            behavior: SnackBarBehavior.floating,
                          ),
                        );
                      }
                    } catch (e) {
                      final errStr = e.toString().replaceFirst('Exception: ', '');
                      final isSessionErr = errStr.toLowerCase().contains('session') ||
                          errStr.toLowerCase().contains('window') ||
                          errStr.toLowerCase().contains('24') ||
                          errStr.toLowerCase().contains('no session');
                      if (mounted) {
                        if (isSessionErr) {
                          await showDialog(
                            context: context,
                            builder: (ctx) => ChatDialog(
                              title: 'Session Expired',
                              leading: const Icon(Icons.access_time_rounded, color: Color(0xFFB47608), size: 22),
                              children: [
                                Text(
                                  'The 24-hour WhatsApp conversation window is closed.\n\nPlease go back and send a Template message to re-open the session, then try sending the product again.',
                                  style: ProtoText.t2().copyWith(height: 1.5),
                                ),
                                ProtoButton('OK', block: true, onTap: () => Navigator.of(ctx).pop()),
                              ],
                            ),
                          );
                        } else {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('Failed to send product: $errStr'),
                              backgroundColor: AppColors.danger,
                              behavior: SnackBarBehavior.floating,
                            ),
                          );
                        }
                      }
                    } finally {
                      if (mounted) setState(() => _loading = false);
                      await _loadAll();
                    }
                  },
                  );
                }),
              ],
            ),
          )),
        ],
      ],
      ),
    );
  }

  Widget _journey() {
    if (_events.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12.0),
        child: Row(
          children: [
            const Icon(Icons.route_outlined, size: 18, color: AppColors.ink4),
            const SizedBox(width: 8),
            Text('No customer journey data available.', style: ProtoText.t3()),
          ],
        ),
      );
    }

    String extractAgentName(Map<String, dynamic> e) {
      String getVal(dynamic m) {
        if (m is Map) {
          final v = (m['agentName'] ??
                  m['agent'] ??
                  m['by'] ??
                  m['username'] ??
                  m['userName'] ??
                  m['addedBy'] ??
                  m['createdByName'] ??
                  m['createdBy'] ??
                  m['user'] ??
                  m['name'] ??
                  '').toString().trim();
          if (v.isNotEmpty && v != 'null') return v;
        }
        return '';
      }

      final direct = getVal(e);
      if (direct.isNotEmpty) return direct;
      final meta = getVal(e['metadata']);
      if (meta.isNotEmpty) return meta;
      final details = getVal(e['details']);
      if (details.isNotEmpty) return details;
      final data = getVal(e['data']);
      if (data.isNotEmpty) return data;
      return '';
    }

    // Map action → (label, isActive) matching Web profile.js / ChatSideStatus.jsx logic
    String actionLabel(Map<String, dynamic> e) {
      final rawAction = (e['action'] ?? e['event'] ?? e['type'] ?? e['mode'] ?? '').toString().trim();
      final agentName = extractAgentName(e);
      final removedBy = (e['removedBy'] ?? '').toString();
      final actionLower = rawAction.toLowerCase();

      if (actionLower == 'on' || actionLower == 'intervene on' || actionLower == 'intervened') {
        return 'Mode: Intervene On';
      }
      if (actionLower == 'off' || actionLower == 'intervene off' || actionLower == 'stopped') {
        return 'Mode: Intervene Off';
      }
      switch (actionLower) {
        case 'agent_assigned':
          return 'Assigned to${agentName.isNotEmpty ? " $agentName" : ""}';
        case 'agent_removed':
          return 'Agent${agentName.isNotEmpty ? " $agentName" : ""} removed${removedBy.isNotEmpty ? " by $removedBy" : ""}';
        case 'agent_switched':
          return 'Switched to${agentName.isNotEmpty ? " $agentName" : ""}';
        case 'moved_to_admin':
          return 'Completed by${agentName.isNotEmpty ? " $agentName" : ""}';
        case 'user_blocked':
          return 'Blocked by${agentName.isNotEmpty ? " $agentName" : ""}';
        case 'user_unblocked':
          return 'Unblocked by${agentName.isNotEmpty ? " $agentName" : ""}';
        case 'user_unsubscribed':
          return 'Unsubscribed';
        case 'note_added':
        case 'note_created':
        case 'note added':
        case 'note':
          return 'Note added${agentName.isNotEmpty ? " by $agentName" : ""}';
        default:
          if (actionLower.contains('note')) {
            return 'Note added${agentName.isNotEmpty ? " by $agentName" : ""}';
          }
          final intervene = e['intervene'] ?? e['interveneState'];
          if (intervene != null) {
            return (intervene == true || intervene == 'true' || intervene == 1) ? 'Mode: Intervene On' : 'Mode: Intervene Off';
          }
          if (rawAction.isEmpty) {
            return e['mode'] != null ? 'Mode: Intervene ${e['mode'].toString().toUpperCase()}' : 'Mode: Intervene On';
          }
          return rawAction.contains('Intervene') || rawAction.contains('Mode')
              ? rawAction
              : rawAction.replaceAll('_', ' ');
      }
    }

    bool isActiveAction(Map<String, dynamic> e) {
      final rawAction = (e['action'] ?? e['event'] ?? e['type'] ?? e['mode'] ?? '').toString().trim().toLowerCase();
      if (rawAction == 'on' || rawAction.contains('intervene on') || rawAction == 'intervened') return true;
      if (rawAction == 'off' || rawAction.contains('intervene off') || rawAction == 'stopped') return false;
      final intervene = e['intervene'] ?? e['interveneState'];
      if (intervene != null) return intervene == true || intervene == 'true' || intervene == 1;
      return true;
    }

    String formatTime(Map<String, dynamic> e) {
      if (e['time'] != null && e['time'].toString().trim().isNotEmpty) {
        return e['time'].toString().trim();
      }
      final rawTs = e['createdAt'] ?? e['timestamp'] ?? e['created_at'] ?? e['ts'] ?? e['date'];
      if (rawTs == null) return '';
      DateTime? dt;
      if (rawTs is int) {
        dt = DateTime.fromMillisecondsSinceEpoch(rawTs);
      } else if (rawTs is num) {
        dt = DateTime.fromMillisecondsSinceEpoch(rawTs.toInt());
      } else {
        dt = DateTime.tryParse(rawTs.toString());
      }
      if (dt == null) return rawTs.toString();
      final d = dt.toLocal();
      final months = const ['', 'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
      final hours = d.hour;
      final minutes = d.minute.toString().padLeft(2, '0');
      final ampm = hours >= 12 ? 'pm' : 'am';
      final formattedHours = hours % 12 == 0 ? 12 : hours % 12;
      return '${d.day.toString().padLeft(2, '0')} ${months[d.month]} ${d.year}, $formattedHours:$minutes $ampm';
    }

    DateTime? eventTime(Map<String, dynamic> e) {
      final rawTs = e['createdAt'] ?? e['timestamp'] ?? e['created_at'] ?? e['ts'] ?? e['date'];
      if (rawTs == null) return null;
      if (rawTs is int) return DateTime.fromMillisecondsSinceEpoch(rawTs);
      if (rawTs is num) return DateTime.fromMillisecondsSinceEpoch(rawTs.toInt());
      return DateTime.tryParse(rawTs.toString());
    }

    final sortedEvents = [..._events]..sort((a, b) {
      final ta = eventTime(a);
      final tb = eventTime(b);
      if (ta == null && tb == null) return 0;
      if (ta == null) return 1;
      if (tb == null) return -1;
      return tb.compareTo(ta); // newest first
    });

    // The prototype's timeline (`.tl`): a dot (green when active) on a thin
    // rail, and a small card with the event and its time.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: sortedEvents.asMap().entries.map((entry) {
        final e = entry.value;
        final isLast = entry.key == sortedEvents.length - 1;
        final label = actionLabel(e);
        final active = isActiveAction(e);
        final when = formatTime(e);
        return IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: 10,
                child: Column(
                  children: [
                    const SizedBox(height: 5),
                    Container(width: 10, height: 10, decoration: BoxDecoration(shape: BoxShape.circle, color: active ? AppColors.evaGreen : const Color(0xFFC9C4B5))),
                    if (!isLast)
                      Expanded(
                        child: Container(width: 2, margin: const EdgeInsets.symmetric(vertical: 4), color: ChatColors.border),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Flexible(
                child: Align(
                  alignment: Alignment.topLeft,
                  child: Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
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
                        Text(label, style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: AppColors.ink)),
                        if (when.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Row(mainAxisSize: MainAxisSize.min, children: [
                            const Icon(Icons.schedule_rounded, size: 12, color: ChatColors.muted),
                            const SizedBox(width: 5),
                            Flexible(child: Text(when, style: ProtoText.t3())),
                          ]),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      }).toList(),
    );
  }
}

/// A removable chip (`.rchip`): page-coloured (or green) pill with an
/// optional dot / mini avatar in front and a small ✕.
class _RemovableChip extends StatelessWidget {
  final String label;
  final Widget? leading;
  final bool green;
  final Future<void> Function() onRemove;
  const _RemovableChip({required this.label, this.leading, this.green = false, required this.onRemove});

  @override
  Widget build(BuildContext context) {
    final fg = green ? ChatColors.greenDeep : ChatColors.ink;
    return Container(
      height: 28,
      padding: EdgeInsets.only(left: leading != null && green ? 5 : 10, right: 4),
      decoration: BoxDecoration(
        color: green ? ChatColors.greenTint : ChatColors.paperSoft,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: green ? ChatColors.tintBorder : ChatColors.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (leading != null) ...[leading!, const SizedBox(width: 5)],
          Flexible(
            child: Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppText.sans(size: 11.5, weight: FontWeight.w600, color: fg)),
          ),
          const SizedBox(width: 3),
          GestureDetector(
            onTap: onRemove,
            behavior: HitTestBehavior.opaque,
            child: Padding(
              padding: const EdgeInsets.all(2),
              child: Opacity(opacity: 0.7, child: Icon(Icons.close_rounded, size: 14, color: fg)),
            ),
          ),
        ],
      ),
    );
  }
}

/// A 36px round icon button (`.ibtn`): muted icon, no background.
class _RoundIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  const _RoundIconButton({required this.icon, required this.tooltip, required this.onTap});

  @override
  Widget build(BuildContext context) => Tooltip(
        message: tooltip,
        child: Material(
          color: Colors.transparent,
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: SizedBox(width: 36, height: 36, child: Icon(icon, size: 17, color: ChatColors.muted)),
          ),
        ),
      );
}

/// The 44px round green "+" beside the tag and note inputs (`.sendbtn`).
class _SendCircle extends StatelessWidget {
  final String tooltip;
  final VoidCallback onTap;
  const _SendCircle({required this.tooltip, required this.onTap});

  @override
  Widget build(BuildContext context) => Tooltip(
        message: tooltip,
        child: Container(
          width: 44,
          height: 44,
          decoration: const BoxDecoration(
            shape: BoxShape.circle,
            boxShadow: [BoxShadow(color: Color(0x5956C221), blurRadius: 14, offset: Offset(0, 6))],
          ),
          child: Material(
            color: AppColors.evaGreen,
            shape: const CircleBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              child: const Icon(Icons.add_rounded, size: 21, color: Colors.white),
            ),
          ),
        ),
      );
}

/// The round send button of a catalog product: green, or grey while the
/// 24-hour window is closed (it still opens the explanation).
class _SendProductButton extends StatelessWidget {
  final bool disabled;
  final String tooltip;
  final VoidCallback onTap;
  const _SendProductButton({required this.disabled, required this.tooltip, required this.onTap});

  @override
  Widget build(BuildContext context) => Tooltip(
        message: tooltip,
        child: Material(
          color: disabled ? const Color(0xFFC9D2C6) : AppColors.evaGreen,
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: const SizedBox(width: 34, height: 34, child: Icon(Icons.send_rounded, size: 15, color: Colors.white)),
          ),
        ),
      );
}

String _initials(String name) {
  final parts = name.trim().split(RegExp(r'\s+'));
  if (parts.isEmpty || parts.first.isEmpty) return '?';
  if (parts.length == 1) return parts.first[0].toUpperCase();
  return (parts.first[0] + parts.last[0]).toUpperCase();
}
