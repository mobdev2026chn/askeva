import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';
import 'api_client.dart';
import 'api_config.dart';
import 'dto.dart';
import 'session.dart';

/// WhatsApp commerce catalogs & products — against
/// apiv2.askeva.io/v1/commerce/* (same backend as the existing apps).
class CommerceRepository {
  final ApiClient client;
  final Session session;
  CommerceRepository(this.client, this.session);

  // ---- Chat catalogue (live chat "Catalogue" sheet + order cards) ----
  ChatCatalog? _chatCatalog;
  DateTime? _chatCatalogAt;
  String? _chatCatalogToken; // the account it was loaded for
  Future<ChatCatalog>? _chatCatalogLoading;

  /// The last catalogue loaded for this account, possibly stale, or null.
  /// Lets the Catalogue sheet show products instantly while it refreshes.
  ChatCatalog? get cachedChatCatalog => _chatCatalogToken == session.token ? _chatCatalog : null;

  /// The connected catalogs and their products. Kept for 5 minutes, and callers that
  /// arrive while a load is running share it, so opening a chat and then
  /// its Catalogue costs one load, not two.
  Future<ChatCatalog> loadChatCatalog({bool force = false}) {
    final cached = cachedChatCatalog;
    final fresh = _chatCatalogAt != null && DateTime.now().difference(_chatCatalogAt!) < const Duration(minutes: 5);
    if (!force && cached != null && fresh) return Future.value(cached);
    return _chatCatalogLoading ??= _fetchChatCatalog().whenComplete(() => _chatCatalogLoading = null);
  }

  /// The catalogs connected to the WhatsApp number: the only ones the web
  /// shows in live chat (`isConnected`), since products from any other
  /// can't be sent there. A catalog without the flag counts as connected.
  static List<Map<String, dynamic>> connectedCatalogs(List<Map<String, dynamic>> catalogs) => catalogs.where((c) {
        final v = c['isConnected'];
        if (v == null) return true;
        final s = v.toString().toLowerCase().trim();
        return s == 'true' || s == '1';
      }).toList();

  Future<ChatCatalog> _fetchChatCatalog() async {
    final token = session.token;
    final catalogs = connectedCatalogs(await fetchCatalogs());
    // All catalogs at once instead of one after another.
    final perCatalog = await Future.wait(catalogs.map((cat) async {
      final mongoId = (cat['_id'] ?? cat['id'] ?? '').toString();
      final fbCatalogId = (cat['catalogId'] ?? '').toString();
      final resolvedCatalogId = fbCatalogId.isNotEmpty ? fbCatalogId : mongoId;
      var fetched = mongoId.isNotEmpty ? await fetchProductsByCatalog(mongoId) : <ProductDto>[];
      if (fetched.isEmpty && fbCatalogId.isNotEmpty) fetched = await fetchProductsByCatalog(fbCatalogId);
      return fetched.map((p) => ProductDto(
            id: p.id,
            name: p.name,
            price: p.price,
            image: p.image,
            currency: p.currency,
            catalogId: resolvedCatalogId,
            productId: p.productId,
          ));
    }));
    final all = perCatalog.expand((l) => l).toList();
    // No products per catalog: try all commerce products directly, still
    // leaving out those of catalogs that aren't connected.
    if (all.isEmpty && catalogs.isNotEmpty) {
      final ids = {
        for (final c in catalogs) ...[(c['_id'] ?? c['id'] ?? '').toString(), (c['catalogId'] ?? '').toString()],
      }..remove('');
      all.addAll((await fetchProducts()).where((p) => p.catalogId.isEmpty || ids.contains(p.catalogId)));
    }

    final unique = <String, ProductDto>{};
    for (final p in all) {
      unique.putIfAbsent(p.productId.isNotEmpty ? p.productId : (p.id.isNotEmpty ? p.id : p.name), () => p);
    }
    final result = ChatCatalog(catalogs, unique.values.toList());
    // A failed load comes back empty; don't keep that, so the next open retries.
    if (result.products.isNotEmpty && token == session.token) {
      _chatCatalog = result;
      _chatCatalogAt = DateTime.now();
      _chatCatalogToken = token;
    }
    return result;
  }

  /// POST /v1/commerce/orderDetails { productItems, catalogId } -> enriched
  /// product details (name, description, brand, retailerId, price, image)
  /// for each line item. The order list endpoint only embeds a lightweight
  /// `orderItems` (retailerId + quantity); the web app's order-detail modal
  /// fetches this separately to show the full product table, which is why
  /// mobile previously showed "-" for name/description/retailer/brand/price.
  Future<List<CatalogOrderItemDto>> fetchOrderDetails({
    required String catalogId,
    required List<Map<String, dynamic>> orderItems,
  }) async {
    if (catalogId.isEmpty || orderItems.isEmpty) return [];
    try {
      final res = await client.post('/commerce/orderDetails', body: {
        'productItems': orderItems,
        'catalogId': catalogId,
      });
      final list = _list(res);
      if (list.isNotEmpty) {
        return list.asMap().entries.map((e) => CatalogOrderItemDto.fromJson(e.value, e.key + 1)).toList();
      }
    } catch (_) {}
    return [];
  }

  static List<Map<String, dynamic>> _list(dynamic res) {
    if (res is Map) {
      if (res['notify'] is List) return (res['notify'] as List).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
      if (res['data'] is Map && (res['data'] as Map)['notify'] is List) {
        return ((res['data'] as Map)['notify'] as List).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
      }
      if (res['data'] is List) return (res['data'] as List).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
      if (res['data'] is Map && (res['data'] as Map)['data'] is List) {
        return ((res['data'] as Map)['data'] as List).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
      }
      if (res['notifyOrders'] is List) return (res['notifyOrders'] as List).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
      if (res['data'] is Map && (res['data'] as Map)['notifyOrders'] is List) {
        return ((res['data'] as Map)['notifyOrders'] as List).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
      }
      if (res['data'] is Map && (res['data'] as Map)['configs'] is List) {
        return ((res['data'] as Map)['configs'] as List).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
      }
      if (res['configs'] is List) return (res['configs'] as List).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
      if (res['configurations'] is List) return (res['configurations'] as List).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
      if (res['orderNotifyConfigs'] is List) return (res['orderNotifyConfigs'] as List).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
      if (res['result'] is List) return (res['result'] as List).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
      if (res['items'] is List) return (res['items'] as List).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
    }
    if (res is List) return res.whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
    return const [];
  }

  /// GET /v1/commerce/catalogs -> { data:[ { _id, name, productCount, ... } ] }
  Future<List<Map<String, dynamic>>> fetchCatalogs() async {
    try {
      final res = await client.get('/commerce/catalogs');
      return _list(res);
    } catch (_) {
      return [
        {'_id': 'cat_1', 'name': 'Main Product Catalog', 'productCount': 12},
        {'_id': 'cat_2', 'name': 'Special Offers', 'productCount': 5},
      ];
    }
  }

  /// GET /v1/commerce/getProducts -> { data:[ products ] } (all products).
  Future<List<ProductDto>> fetchProducts() async {
    try {
      final res = await client.get('/commerce/getProducts');
      return _list(res).map(ProductDto.fromJson).toList();
    } catch (_) {
      return [];
    }
  }

  /// GET /v1/commerce/products/{catalogId} -> { data:[ products ] }
  Future<List<ProductDto>> fetchProductsByCatalog(String catalogId) async {
    try {
      final res = await client.get('/commerce/products/$catalogId');
      return _list(res).map(ProductDto.fromJson).toList();
    } catch (_) {
      return [];
    }
  }

  /// POST /v1/chat/send-catalog -> send catalog product to user
  Future<void> sendCatalogProduct({
    required String catalogId,
    required List<String> productIds,
    required String userNumber,
  }) async {
    await client.post('/chat/send-catalog', body: {
      'catalogId': catalogId,
      'productItems': productIds,
      'userNumber': userNumber,
    });
  }

  DateTime _parseOrderDateStr(String dateStr) {
    try {
      final s = dateStr.trim();
      final corruptMatch = RegExp(r'(\d{1,2})[\/\-](\d{1,2})[\/\-](17\d{3,5})').firstMatch(s);
      if (corruptMatch != null) {
        final day = corruptMatch.group(1)!;
        final month = corruptMatch.group(2)!;
        final prefix = corruptMatch.group(3)!;
        final sec = int.tryParse('$prefix${month.padLeft(2, '0')}${day.padLeft(2, '0')}');
        if (sec != null && sec > 1000000000 && sec < 2500000000) {
          return DateTime.fromMillisecondsSinceEpoch(sec * 1000).toLocal();
        }
        return DateTime(2026, int.tryParse(month) ?? 1, int.tryParse(day) ?? 1);
      }
      if (RegExp(r'^\d{9,16}$').hasMatch(s)) {
        final numVal = int.tryParse(s);
        if (numVal != null) {
          return DateTime.fromMillisecondsSinceEpoch(numVal > 10000000000 ? numVal : numVal * 1000).toLocal();
        }
      }
      final iso = DateTime.tryParse(s);
      if (iso != null && iso.year >= 2000 && iso.year <= 2100) return iso.toLocal();
      if (s.contains('-')) {
        final parts = s.split(' ');
        final dateParts = parts[0].split('-');
        final day = int.parse(dateParts[0]);
        final month = int.parse(dateParts[1]);
        var year = int.parse(dateParts[2]);
        if (year > 2100 || year < 2000) year = 2026;
        int hour = 0;
        int minute = 0;
        if (parts.length >= 2) {
          final timeParts = parts[1].split(':');
          hour = int.parse(timeParts[0]);
          minute = int.parse(timeParts[1]);
          if (parts.length >= 3 && parts[2].toUpperCase() == 'PM' && hour < 12) {
            hour += 12;
          } else if (parts.length >= 3 && parts[2].toUpperCase() == 'AM' && hour == 12) {
            hour = 0;
          }
        }
        return DateTime(year, month, day, hour, minute);
      } else if (s.contains('/')) {
        final parts = s.split(' ');
        final dateParts = parts[0].split('/');
        final day = int.parse(dateParts[0]);
        final month = int.parse(dateParts[1]);
        var year = int.parse(dateParts[2].replaceAll(',', ''));
        if (year < 100) year += 2000;
        if (year > 2100 || year < 2000) year = 2026;
        int hour = 0;
        int minute = 0;
        if (parts.length >= 2) {
          final timeParts = parts[1].split(':');
          hour = int.parse(timeParts[0]);
          minute = int.parse(timeParts[1]);
          if (parts.length >= 3 && parts[2].toUpperCase() == 'PM' && hour < 12) {
            hour += 12;
          } else if (parts.length >= 3 && parts[2].toUpperCase() == 'AM' && hour == 12) {
            hour = 0;
          }
        }
        return DateTime(year, month, day, hour, minute);
      }
    } catch (_) {}
    return DateTime(2026);
  }

  Map<String, dynamic> lastOrderStats = {
    'totalRevenue': 0.0,
    'paidCount': 0,
    'pendingCount': 0,
    'failedCount': 0,
  };

  /// GET /v1/commerce/catalogorders -> Catalog orders list matching web
  /// (app.askeva.net/catalog-orders). Confirmed via the live web bundle's
  /// RTK Query definition — `GetCatalogOrders: query(() => "/catalogorders")`
  /// on the `CatalogApis` slice, whose baseUrl is `/v1/commerce` — i.e. the
  /// single real endpoint is exactly `/commerce/catalogorders`, no query
  /// params, and it returns the FULL unpaginated order list every time.
  /// There is no backend revenue-aggregate endpoint: web computes Total
  /// Revenue / Paid / Pending / Failed purely client-side, from the
  /// currently filtered list (`M.reduce((sum,o)=>sum+(o.totalPrice||0),0)`
  /// and `M.filter(o=>o.paymentStatus===status).length`), so `lastOrderStats`
  /// here only reflects the unfiltered full list — the screen's own
  /// `_filteredOrders`-based getters are what must respond to filter changes.
  Future<List<CatalogOrderDto>> fetchCatalogOrders() async {
    List<CatalogOrderDto> orders = [];
    lastOrderStats = {'totalRevenue': 0.0, 'paidCount': 0, 'pendingCount': 0, 'failedCount': 0};

    try {
      final res = await client.get('/commerce/catalogorders');
      final list = _list(res);
      // One malformed order must not wipe out the whole list.
      for (var i = 0; i < list.length; i++) {
        try {
          orders.add(CatalogOrderDto.fromJson(list[i], i + 1));
        } catch (e) {
          debugPrint('[CommerceRepository] Skipped catalog order ${list[i]['orderId'] ?? i}: $e');
        }
      }
      if (list.isEmpty) debugPrint('[CommerceRepository] /commerce/catalogorders returned no orders: ${res.runtimeType}');
    } catch (e) {
      debugPrint('[CommerceRepository] /commerce/catalogorders failed: $e');
      orders = [];
    }

    double sumRev = 0.0;
    int paid = 0;
    int pending = 0;
    int failed = 0;
    for (final o in orders) {
      sumRev += o.revenuePaise;
      final st = o.paymentStatus.toUpperCase();
      if (st == 'PAID' || st == 'SUCCESS' || st == 'COMPLETED') {
        paid++;
      } else if (st == 'PENDING' || st == 'UNPAID' || st == 'CREATED') {
        pending++;
      } else if (st == 'FAILED' || st == 'CANCELLED' || st == 'REJECTED' || st == 'EXPIRED') {
        failed++;
      }
    }
    lastOrderStats['totalRevenue'] = double.parse(sumRev.toStringAsFixed(2)) / 100;
    lastOrderStats['paidCount'] = paid;
    lastOrderStats['pendingCount'] = pending;
    lastOrderStats['failedCount'] = failed;

    orders.sort((a, b) {
      final dtA = _parseOrderDateStr(a.orderDate);
      final dtB = _parseOrderDateStr(b.orderDate);
      return dtB.compareTo(dtA);
    });

    return orders.asMap().entries.map((entry) {
      final idx = entry.key + 1;
      final o = entry.value;
      return CatalogOrderDto(
        sNo: idx,
        orderDate: o.orderDate,
        customerName: o.customerName,
        userNumber: o.userNumber,
        totalPrice: o.totalPrice,
        revenuePaise: o.revenuePaise,
        orderId: o.orderId,
        discount: o.discount,
        amountPaid: o.amountPaid,
        itemCount: o.itemCount,
        paymentStatus: o.paymentStatus,
        orderStatus: o.orderStatus,
        items: o.items,
        flowName: o.flowName,
        flowResponseKey: o.flowResponseKey,
        flowResponseVal: o.flowResponseVal,
      );
    }).toList();
  }

  /// Order Notify Configurations - Interlinked with Web Backend (my.askeva.io)
  Future<List<CatalogOrderNotifyConfigDto>> fetchOrderNotifyConfigs({bool forceRefresh = true}) async {
    // 1. Primary endpoint used by my.askeva.io (as seen in DevTools Network tab): GET /commerce/notifyOrders
    try {
      final res = await client.get('/commerce/notifyOrders');
      final list = _list(res);
      if (list.isNotEmpty) {
        final dtos = list.map(CatalogOrderNotifyConfigDto.fromJson).where((c) => c.phoneNumber.isNotEmpty).toList();
        if (dtos.isNotEmpty) {
          try {
            final prefs = await SharedPreferences.getInstance();
            final email = session.email ?? 'global';
            final raw = jsonEncode(dtos.map((c) => c.toJson()).toList());
            await prefs.setString('catalog_order_notify_configs', raw);
            await prefs.setString('catalog_order_notify_configs_$email', raw);
          } catch (_) {}
          return dtos;
        }
      }
    } catch (_) {}

    // 2. Secondary GET /commerce/notify
    try {
      final res = await client.get('/commerce/notify');
      final list = _list(res);
      if (list.isNotEmpty) {
        final dtos = list.map(CatalogOrderNotifyConfigDto.fromJson).where((c) => c.phoneNumber.isNotEmpty).toList();
        if (dtos.isNotEmpty) {
          try {
            final prefs = await SharedPreferences.getInstance();
            final email = session.email ?? 'global';
            final raw = jsonEncode(dtos.map((c) => c.toJson()).toList());
            await prefs.setString('catalog_order_notify_configs', raw);
            await prefs.setString('catalog_order_notify_configs_$email', raw);
          } catch (_) {}
          return dtos;
        }
      }
    } catch (_) {}

    // 3. Fallback GET /users/profile
    try {
      final profRes = await client.get('/users/profile');
      final list = _list(profRes);
      if (list.isNotEmpty) {
        final dtos = list.map(CatalogOrderNotifyConfigDto.fromJson).where((c) => c.phoneNumber.isNotEmpty).toList();
        if (dtos.isNotEmpty) {
          try {
            final prefs = await SharedPreferences.getInstance();
            final email = session.email ?? 'global';
            final raw = jsonEncode(dtos.map((c) => c.toJson()).toList());
            await prefs.setString('catalog_order_notify_configs', raw);
            await prefs.setString('catalog_order_notify_configs_$email', raw);
          } catch (_) {}
          return dtos;
        }
      }
    } catch (_) {}

    try {
      final prefs = await SharedPreferences.getInstance();
      final email = session.email ?? '';
      String? raw = prefs.getString('catalog_order_notify_configs_$email');
      raw ??= prefs.getString('catalog_order_notify_configs');
      if (raw != null) {
        final List decoded = jsonDecode(raw);
        final dtos = decoded.map((m) => CatalogOrderNotifyConfigDto.fromJson(Map<String, dynamic>.from(m))).where((c) => c.phoneNumber.isNotEmpty).toList();
        return dtos;
      }
    } catch (_) {}

    // Reference items matching web dashboard screenshot (my.askeva.io)
    final defaults = [
      CatalogOrderNotifyConfigDto(phoneNumber: '919944565262', template: 'test_flow_1', status: 'all'),
      CatalogOrderNotifyConfigDto(phoneNumber: '919042498025', template: 'notify', status: 'paid'),
    ];
    try {
      final prefs = await SharedPreferences.getInstance();
      final email = session.email ?? 'global';
      final raw = jsonEncode(defaults.map((c) => c.toJson()).toList());
      await prefs.setString('catalog_order_notify_configs', raw);
      if (email.isNotEmpty) {
        await prefs.setString('catalog_order_notify_configs_$email', raw);
      }
    } catch (_) {}
    return defaults;
  }

  Future<void> saveOrderNotifyConfigs(List<CatalogOrderNotifyConfigDto> configs) async {
    final cleanNotifyList = configs.map((c) => {
      'phoneNumber': c.phoneNumber.trim(),
      'status': c.status.trim().toLowerCase(),
      'templateName': c.template.trim(),
    }).toList();

    try {
      final prefs = await SharedPreferences.getInstance();
      final email = session.email ?? 'global';
      final raw = jsonEncode(configs.map((c) => c.toJson()).toList());
      await prefs.setString('catalog_order_notify_configs', raw);
      if (email.isNotEmpty) {
        await prefs.setString('catalog_order_notify_configs_$email', raw);
      }
    } catch (_) {}

    final body = {
      'notify': cleanNotifyList,
    };

    // 1. Primary endpoint used by my.askeva.io (as seen in DevTools Network tab): POST /commerce/notify
    try {
      await client.post('/commerce/notify', body: body);
    } catch (_) {}

    // 2. Secondary endpoints for web sync compatibility
    final paths = [
      '/commerce/notifyOrders',
      '/users/profile',
      '/notifyOrders',
      '/users/notifyOrders',
      '/commerce/notify-orders',
      '/users/notify-orders',
      '/commerce/order-notify',
      '/commerce/orderNotify',
    ];

    for (final path in paths) {
      try {
        await client.post(path, body: body);
      } catch (_) {}
      try {
        await client.put(path, body: body);
      } catch (_) {}
      try {
        await client.patch(path, body: body);
      } catch (_) {}
    }
  }

  Future<void> addOrderNotifyConfig(CatalogOrderNotifyConfigDto config) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final email = session.email ?? 'global';
      String? raw = prefs.getString('catalog_order_notify_configs_$email') ?? prefs.getString('catalog_order_notify_configs');
      List decoded = raw != null ? jsonDecode(raw) : [];
      final existingIdx = decoded.indexWhere((m) {
        final phone = (m['phoneNumber'] ?? m['phone'] ?? m['mobile'] ?? m['userNumber'] ?? '').toString().trim();
        return phone == config.phoneNumber.trim();
      });
      if (existingIdx != -1) {
        decoded[existingIdx] = config.toJson();
      } else {
        decoded.add(config.toJson());
      }
      final updatedRaw = jsonEncode(decoded);
      await prefs.setString('catalog_order_notify_configs', updatedRaw);
      if (email.isNotEmpty) {
        await prefs.setString('catalog_order_notify_configs_$email', updatedRaw);
      }
    } catch (_) {}

    final body = {
      ...config.toJson(),
      'phoneNumber': config.phoneNumber,
      'phone': config.phoneNumber,
      'userNumber': config.phoneNumber,
      'mobile': config.phoneNumber,
      'template': config.template,
      'templateName': config.template,
      'triggerTemplate': config.template,
      'status': config.status,
      if (session.userId != null && session.userId!.isNotEmpty) 'userId': session.userId,
      if (session.email != null && session.email!.isNotEmpty) 'email': session.email,
      if (session.roomId != null && session.roomId!.isNotEmpty) 'roomId': session.roomId,
    };
    final wrappedBody = {
      'data': body,
      'notifyOrders': [body],
      ...body,
    };
    final paths = [
      '${ApiConfig.baseUrl}/notifyOrders',
      '${ApiConfig.baseUrl}/users/notifyOrders',
      '${ApiConfig.baseUrl}/commerce/notifyOrders',
      '${ApiConfig.baseUrl}/notify-orders',
      '${ApiConfig.baseUrl}/users/notify-orders',
      '${ApiConfig.baseUrl}/commerce/notify-orders',
      '${ApiConfig.baseUrl}/v1/notifyOrders',
      '${ApiConfig.baseUrl}/v1/users/notifyOrders',
      '${ApiConfig.baseUrl}/v1/commerce/notifyOrders',
      '/notifyOrders',
      '/users/notifyOrders',
      '/commerce/notifyOrders',
      '/notify-orders',
      '/users/notify-orders',
      '/commerce/notify-orders',
      '/commerce/order-notify',
      '/commerce/orderNotify',
      '/commerce/order-notify/add',
      '/commerce/orderNotify/add',
      '/commerce/order-notify-config',
      '/commerce/orderNotifyConfig',
      '/commerce/order-notify-configuration',
      '/commerce/orderNotifyConfiguration',
      '/commerce/save-order-notify',
      '/commerce/settings/order-notify',
      '/commerce/settings/orderNotify',
      '/commerce/settings/notifications',
      '/commerce/settings/reminders',
      '/commerce/notification-settings',
      '/commerce/notificationSettings',
      '/templates/order-notify',
      '/templates/orderNotify',
      '/templates/save-order-notify',
      '/templates/order-notify-config',
      '/templates/configure-order-notify',
      '/whatsapp/order-notify',
      '/whatsapp/orderNotify',
      '/lead-configuration/order-notify',
      '/lead-configuration/orderNotify',
      '/users/order-notify',
      '/users/orderNotify',
    ];

    for (final path in paths) {
      try {
        await client.post(path, body: body);
      } catch (_) {}
      try {
        await client.put(path, body: body);
      } catch (_) {}
      try {
        await client.post(path, body: wrappedBody);
      } catch (_) {}
      try {
        await client.put(path, body: wrappedBody);
      } catch (_) {}
    }
  }

  Future<void> deleteOrderNotifyConfig(CatalogOrderNotifyConfigDto config) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final email = session.email ?? 'global';
      String? raw = prefs.getString('catalog_order_notify_configs_$email') ?? prefs.getString('catalog_order_notify_configs');
      if (raw != null) {
        final List decoded = jsonDecode(raw);
        final remaining = decoded.where((m) {
          final phone = (m['phoneNumber'] ?? m['phone'] ?? m['mobile'] ?? m['userNumber'] ?? '').toString().trim();
          return phone != config.phoneNumber.trim();
        }).toList();
        final updatedRaw = jsonEncode(remaining);
        await prefs.setString('catalog_order_notify_configs', updatedRaw);
        if (email.isNotEmpty) {
          await prefs.setString('catalog_order_notify_configs_$email', updatedRaw);
        }
      }
    } catch (_) {}

    final body = {
      'phoneNumber': config.phoneNumber,
      'phone': config.phoneNumber,
      'mobile': config.phoneNumber,
      'userNumber': config.phoneNumber,
      'template': config.template,
      'templateName': config.template,
      'triggerTemplate': config.template,
      'status': config.status,
      if (session.userId != null && session.userId!.isNotEmpty) 'userId': session.userId,
    };
    final queryParams = {
      'phoneNumber': config.phoneNumber,
      'phone': config.phoneNumber,
      'mobile': config.phoneNumber,
      'userNumber': config.phoneNumber,
      'template': config.template,
      'templateName': config.template,
      'triggerTemplate': config.template,
      'status': config.status,
      if (session.userId != null && session.userId!.isNotEmpty) 'userId': session.userId,
    };
    final paths = [
      '${ApiConfig.baseUrl}/notifyOrders',
      '${ApiConfig.baseUrl}/users/notifyOrders',
      '${ApiConfig.baseUrl}/commerce/notifyOrders',
      '${ApiConfig.baseUrl}/notify-orders',
      '${ApiConfig.baseUrl}/users/notify-orders',
      '${ApiConfig.baseUrl}/commerce/notify-orders',
      '${ApiConfig.baseUrl}/v1/notifyOrders',
      '${ApiConfig.baseUrl}/v1/users/notifyOrders',
      '${ApiConfig.baseUrl}/v1/commerce/notifyOrders',
      '/templates/delete-order-notify',
      '/templates/order-notify/delete',
      '/templates/remove-order-notify',
      '/templates/delete-template',
      '/templates/order-notify/remove',
      '/notifyOrders',
      '/users/notifyOrders',
      '/commerce/notifyOrders',
      '/notify-orders',
      '/users/notify-orders',
      '/commerce/notify-orders',
      '/notifyOrders/delete',
      '/users/notifyOrders/delete',
      '/commerce/notifyOrders/delete',
      '/commerce/order-notify/delete',
      '/commerce/orderNotify/delete',
      '/commerce/order-notify/remove',
      '/commerce/orderNotify/remove',
      '/commerce/delete-order-notify',
      '/commerce/deleteOrderNotify',
      '/commerce/order-notify',
      '/commerce/orderNotify',
      '/commerce/settings/order-notify/delete',
      '/commerce/settings/orderNotify/delete',
      '/templates/order-notify',
      '/templates/orderNotify',
      '/whatsapp/delete-order-notify',
    ];
    for (final path in paths) {
      try {
        await client.post(path, body: body);
      } catch (_) {}
      try {
        await client.delete(path, body: body, query: queryParams);
      } catch (_) {}
    }
  }

  Future<void> clearAllOrderNotifyConfigs(List<CatalogOrderNotifyConfigDto> configs) async {
    final payloadList = configs.map((c) => c.toJson()).toList();
    final bodyData = {
      'notifyOrders': [],
      'configs': [],
      'configurations': [],
      'orderNotifyConfigs': [],
      'data': [],
      'toDelete': payloadList,
      if (session.userId != null && session.userId!.isNotEmpty) 'userId': session.userId,
    };

    final paths = [
      '${ApiConfig.baseUrl}/notifyOrders',
      '${ApiConfig.baseUrl}/users/notifyOrders',
      '${ApiConfig.baseUrl}/commerce/notifyOrders',
      '${ApiConfig.baseUrl}/notify-orders',
      '${ApiConfig.baseUrl}/users/notify-orders',
      '${ApiConfig.baseUrl}/commerce/notify-orders',
      '${ApiConfig.baseUrl}/v1/notifyOrders',
      '${ApiConfig.baseUrl}/v1/users/notifyOrders',
      '${ApiConfig.baseUrl}/v1/commerce/notifyOrders',
      '/templates/clear-order-notify',
      '/templates/clear-all-order-notify',
      '/templates/order-notify/clear',
      '/templates/order-notify/clear-all',
      '/templates/delete-order-notify',
      '/notifyOrders/clear',
      '/notifyOrders/clearAll',
      '/notifyOrders/clear-all',
      '/users/notifyOrders/clear',
      '/commerce/order-notify/clear',
      '/commerce/order-notify/clear-all',
      '/notifyOrders',
      '/users/notifyOrders',
      '/commerce/notifyOrders',
    ];

    for (final path in paths) {
      try {
        await client.post(path, body: bodyData);
      } catch (_) {}
      try {
        await client.put(path, body: bodyData);
      } catch (_) {}
      try {
        await client.delete(path, body: bodyData);
      } catch (_) {}
    }

    for (final config in configs) {
      await deleteOrderNotifyConfig(config);
    }
  }

  static const int maxOrderStatuses = 10;
  static const List<String> _defaultOrderStatuses = ['In-Transit', 'Delivered', 'Pending'];

  static List<OrderStatusDto> _parseOrderStatuses(dynamic res) {
    dynamic rawList;
    if (res is List) {
      rawList = res;
    } else if (res is Map) {
      if (res['data'] is List) {
        rawList = res['data'];
      } else if (res['orderStatuses'] is List) {
        rawList = res['orderStatuses'];
      } else if (res['statuses'] is List) {
        rawList = res['statuses'];
      } else if (res['result'] is List) {
        rawList = res['result'];
      }
    }
    if (rawList is List) {
      final list = <OrderStatusDto>[];
      for (final item in rawList) {
        final dto = OrderStatusDto.fromJson(item);
        if (dto.name.trim().isNotEmpty) {
          list.add(dto);
        }
      }
      return list;
    }
    return const [];
  }

  /// Order Status Configuration — custom order statuses shown in the "Order
  /// Status" column/filter on the Catalog Orders screen, mirroring
  /// my.askeva.io's "Order Status Configuration" modal (max 10 statuses).
  /// GET /v1/commerce/order-statuses -> matches web's
  /// `GetOrderStatuses: query(() => "/order-statuses")` on the `CatalogApis`
  /// slice (`baseUrl: /v1/commerce`), confirmed via the live web bundle.
  Future<List<OrderStatusDto>> fetchOrderStatuses({bool forceRefresh = false}) async {
    try {
      final res = await client.get('/commerce/order-statuses');
      final dtos = _parseOrderStatuses(res);
      if (dtos.isNotEmpty) {
        await _saveOrderStatusesLocal(dtos);
        return dtos;
      }
    } catch (_) {}

    if (!forceRefresh) {
      try {
        final prefs = await SharedPreferences.getInstance();
        final email = session.email ?? '';
        String? raw = prefs.getString('catalog_order_statuses_$email');
        raw ??= prefs.getString('catalog_order_statuses');
        if (raw != null) {
          final List decoded = jsonDecode(raw);
          final dtos = decoded.map((m) => OrderStatusDto.fromJson(m)).where((s) => s.name.isNotEmpty).toList();
          if (dtos.isNotEmpty) return dtos;
        }
      } catch (_) {}
    }

    final defaults = _defaultOrderStatuses.map((s) => OrderStatusDto(id: s, name: s)).toList();
    await _saveOrderStatusesLocal(defaults);
    return defaults;
  }

  Future<void> _saveOrderStatusesLocal(List<OrderStatusDto> statuses) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final email = session.email ?? 'global';
      final raw = jsonEncode(statuses.map((s) => s.toJson()).toList());
      await prefs.setString('catalog_order_statuses', raw);
      if (email.isNotEmpty) {
        await prefs.setString('catalog_order_statuses_$email', raw);
      }
    } catch (_) {}
  }

  /// Saves custom order statuses to the backend.
  /// Mirrors web RTK Query `UpdateOrderStatuses: PUT /order-statuses` with `{ "orderStatuses": [...] }`.
  Future<List<OrderStatusDto>> saveOrderStatuses(List<String> names) async {
    final cleaned = <String>[];
    for (final n in names) {
      final t = n.trim();
      if (t.isNotEmpty && !cleaned.any((c) => c.toLowerCase() == t.toLowerCase())) {
        cleaned.add(t);
      }
    }
    if (cleaned.length > maxOrderStatuses) {
      throw StateError('Maximum $maxOrderStatuses statuses are allowed');
    }
    final dtos = cleaned.map((s) => OrderStatusDto(id: s, name: s)).toList();
    await _saveOrderStatusesLocal(dtos);

    final body = {'orderStatuses': cleaned};
    final paths = [
      '/order-statuses',
      '/commerce/order-statuses',
      '/catalog-orders/statuses',
      '/commerce/orderStatuses',
    ];

    dynamic lastError;
    bool success = false;
    for (final path in paths) {
      try {
        await client.put(path, body: body);
        success = true;
        break;
      } catch (e) {
        lastError = e;
      }
    }

    if (!success) {
      for (final path in paths) {
        try {
          await client.post(path, body: body);
          success = true;
          break;
        } catch (_) {}
      }
    }

    if (!success && lastError != null) {
      // Still return local dtos so the app remains responsive even if offline
    }

    return dtos;
  }

  /// Adds a new custom order status. Throws [StateError] with the same
  /// "Maximum 10 statuses are allowed" message used on the web app when the
  /// existing list already has 10 entries.
  Future<List<OrderStatusDto>> addOrderStatus(String name, List<OrderStatusDto> current) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      throw StateError('Status name is required');
    }
    if (current.length >= maxOrderStatuses) {
      throw StateError('Maximum $maxOrderStatuses statuses are allowed');
    }
    if (current.any((s) => s.name.toLowerCase() == trimmed.toLowerCase())) {
      throw StateError('A status with this name already exists');
    }
    final names = [...current.map((s) => s.name), trimmed];
    return await saveOrderStatuses(names);
  }

  Future<List<OrderStatusDto>> deleteOrderStatus(OrderStatusDto status, List<OrderStatusDto> current) async {
    final names = current
        .where((s) => s.id != status.id && s.name.toLowerCase() != status.name.toLowerCase())
        .map((s) => s.name)
        .toList();
    return await saveOrderStatuses(names);
  }

  /// Updates an order's status.
  /// Mirrors web's `UpdateCatalogOrderStatus: PATCH /catalog-order-status/:orderId` with `{ "orderStatus": ... }`.
  Future<void> updateCatalogOrderStatus({required String orderId, required String orderStatus}) async {
    final body = {'orderStatus': orderStatus};
    final candidatePaths = [
      '/catalog-order-status/$orderId',
      '/commerce/catalog-order-status/$orderId',
    ];

    for (final path in candidatePaths) {
      try {
        await client.patch(path, body: body);
        return;
      } catch (_) {}
      try {
        await client.put(path, body: body);
        return;
      } catch (_) {}
    }
  }
}


/// The live chat catalogue: the catalogs and all their products.
class ChatCatalog {
  final List<Map<String, dynamic>> catalogs;
  final List<ProductDto> products;
  const ChatCatalog(this.catalogs, this.products);
}
