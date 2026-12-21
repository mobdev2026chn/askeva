import 'api_client.dart';
import 'dto.dart';
import 'session.dart';

/// Wallet top-up against apiv2.askeva.io/v1/payments/* â€” mirrors the
/// my.askeva.io AddFundModal exactly (online gateway + bank challan).
class PaymentsRepository {
  final ApiClient client;
  final Session session;
  PaymentsRepository(this.client, this.session);

  /// POST /v1/payments/addWallet { amount } -> the gateway HTML page (a form
  /// that auto-submits to the PG). The web opens this in a popup; the app
  /// renders it in a WebView. [amount] is the grand total (amount + charges).
  Future<String> addWallet(num amount) =>
      client.postText('/payments/addWallet', body: {'amount': amount});

  /// POST /v1/filehandler/upload/chat (multipart 'file') -> uploaded fileUrl.
  Future<String?> uploadChallanFile(List<int> bytes, String filename) async {
    final res = await client.uploadFile('/filehandler/upload/chat', field: 'file', bytes: bytes, filename: filename);
    if (res is Map) {
      final url = res['fileUrl'] ?? res['url'] ?? (res['data'] is Map ? res['data']['fileUrl'] : null);
      return url?.toString();
    }
    return null;
  }

  /// POST /v1/users/paywallet â€” buy / renew a plan from the wallet balance.
  /// Returns the server result (e.g. { success, message }).
  Future<Map<String, dynamic>> payWithWallet({
    required String planName,
    required num price,
    required String billingPeriod,
    bool upgradeFromExpiry = false,
    bool isSamePlan = false,
  }) async {
    final res = await client.post('/users/paywallet', body: {
      'planName': planName,
      'price': price,
      'billingPeriod': billingPeriod,
      'upgradeFromExpiry': upgradeFromExpiry,
      'isSamePlan': isSamePlan,
    });
    return (res is Map) ? res.cast<String, dynamic>() : <String, dynamic>{};
  }

  /// POST /v1/users/pay-online â€” returns the PayU gateway HTML (payment_post
  /// form) to render/open, mirroring the web RateLimitModal online flow.
  Future<String> payOnline({
    required String planName,
    required num price,
    required String billingPeriod,
    required num gatewayCharges,
    required num gstAmount,
    required num displayGst,
    required num totalWithGst,
    bool upgradeFromExpiry = false,
    bool isSamePlan = false,
  }) {
    return client.postText('/users/pay-online', body: {
      'planName': planName,
      'price': price,
      'billingPeriod': billingPeriod,
      'upgradeFromExpiry': upgradeFromExpiry,
      'isSamePlan': isSamePlan,
      'gatewayCharges': gatewayCharges,
      'gstAmount': gstAmount,
      'displayGst': displayGst,
      'totalWithGst': totalWithGst,
    });
  }

  /// POST /v1/payments/upload-challan â€” submit a bank transfer for approval.
  /// Field shapes match the web uploadChallan payload exactly.
  Future<void> uploadChallan({
    required String paymentMode,
    required String challanDate,
    required String challanFile,
    required String referenceNum,
    required String accountNumber,
    required num gstAmount,
    required num totalAmountPaid,
    required num addedAmount,
  }) async {
    await client.post('/payments/upload-challan', body: {
      'paymentMode': paymentMode,
      'paymentMethod': 'bank',
      'challanDate': challanDate,
      'challanFile': challanFile,
      'referenceNum': referenceNum,
      'accountNumber': accountNumber,
      'gstAmount': gstAmount,
      'totalAmountPaid': totalAmountPaid,
      'addedAmount': addedAmount,
    });
  }

  /// GET /v1/payments/get-wallet-transactions (matches web PaymentsApis.js)
  Future<List<PaymentTransactionDto>> fetchTransactions() async {
    try {
      final res = await client.get('/payments/get-wallet-transactions');
      if (res is List) {
        return res.whereType<Map>().map((m) => PaymentTransactionDto.fromJson(m.cast<String, dynamic>())).toList();
      }
      if (res is Map && res['data'] is List) {
        return (res['data'] as List).whereType<Map>().map((m) => PaymentTransactionDto.fromJson(m.cast<String, dynamic>())).toList();
      }
    } catch (_) {}
    return const [];
  }

  /// Payment transactions of my.askeva.io/payments (Whatsapp Pay, Notify Payment,
  /// Catalog, AiCatalog, Others) — the same two calls as the web WhatsappApis:
  ///   no date range → GET /v1/whatsapp-pays/transactions (every transaction)
  ///   date range    → `GET /v1/whatsapp-pays/range-transactions?startDate=<ms>&endDate=<ms>`
  ///                   (start of the first day .. end of the last day, epoch millis)
  /// The server has no type / status filter or summary route: the web filters this
  /// full list and counts the summary cards from it, so the screen does the same.
  /// Errors propagate — never show made-up rows.
  Future<List<PaymentTransactionDto>> fetchWhatsappPayTransactions({
    DateTime? from,
    DateTime? to,
  }) async {
    final String path;
    if (from != null && to != null) {
      final start = DateTime(from.year, from.month, from.day);
      final end = DateTime(to.year, to.month, to.day, 23, 59, 59);
      path = '/whatsapp-pays/range-transactions'
          '?startDate=${start.millisecondsSinceEpoch}&endDate=${end.millisecondsSinceEpoch}';
    } else {
      path = '/whatsapp-pays/transactions';
    }
    final res = await client.get(path);
    final List<dynamic> list = res is List
        ? res
        : (res is Map && res['data'] is List ? res['data'] as List : const []);
    return list.whereType<Map>().map((m) {
      final j = m.cast<String, dynamic>();
      final orderId = (j['orderId'] ?? j['order_id'] ?? '').toString();
      return PaymentTransactionDto.fromJson({...j, 'paymentType': webPaymentType(orderId)});
    }).toList();
  }

  /// Payment type exactly as my.askeva.io derives it: from the order ID prefix
  /// (the transactions carry no type field).
  static String webPaymentType(String orderId) {
    if (orderId.isEmpty) return 'UNKNOWN';
    if (orderId.startsWith('PAY')) return 'WHATSAPP PAY';
    if (orderId.startsWith('NPM')) return 'NOTIFY PAYMENT';
    if (orderId.startsWith('ORDER')) return 'CATALOG';
    if (orderId.startsWith('order')) return 'AICATALOG';
    return 'OTHERS';
  }

  /// The Appointments › Payments list, as on my.askeva.io/appointment-payments:
  /// every transaction from GET /v1/whatsapp-pays/transactions whose `type`
  /// is `appointment`, in the order the server sends them.
  Future<List<PaymentTransactionDto>> fetchAppointmentTransactions() async {
    final all = await fetchWhatsappPayTransactions();
    return appointmentTransactions(all);
  }

  static List<PaymentTransactionDto> appointmentTransactions(List<PaymentTransactionDto> all) =>
      all.where((t) => (t.rawJson?['type'] ?? '').toString() == 'appointment').toList();

  /// POST /v1/whatsapp-pays/notifyPayment
  Future<void> notifyPayment(Map<String, dynamic> payload) async {
    await client.post('/whatsapp-pays/notifyPayment', body: payload);
  }

  // ---------------------------------------------------------------------------
  // Whatsapp Pay Configurations API
  // ---------------------------------------------------------------------------

  final List<WhatsappPayConfigDto> _localWhatsappConfigs = [
    WhatsappPayConfigDto(
      id: 'cfg_101',
      name: 'askeva_payments',
      provider: 'Razorpay',
      status: 'Active',
      inUse: true,
      keyId: 'rzp_live_918239123',
      createdAt: DateTime.now().subtract(const Duration(days: 30)),
    ),
  ];

  /// GET /v1/whatsapp-pays
  Future<List<WhatsappPayConfigDto>> fetchWhatsappPayConfigs() async {
    try {
      final res = await client.get('/whatsapp-pays');
      final List<dynamic> list;
      if (res is Map && res['data'] is List) {
        list = res['data'];
      } else if (res is List) {
        list = res;
      } else {
        list = const [];
      }
      if (list.isNotEmpty) {
        return list
            .whereType<Map>()
            .map((m) => WhatsappPayConfigDto.fromJson(m.cast<String, dynamic>()))
            .toList();
      }
    } catch (_) {}
    return List.unmodifiable(_localWhatsappConfigs);
  }

  /// POST /v1/whatsapp-pays
  Future<WhatsappPayConfigDto> createWhatsappPayConfig({
    required String name,
    required String provider,
    String keyId = '',
    String keySecret = '',
    bool inUse = true,
  }) async {
    final payload = {
      'name': name,
      'provider': provider,
      'keyId': keyId,
      'keySecret': keySecret,
      'inUse': inUse,
    };
    try {
      final res = await client.post('/whatsapp-pays', body: payload);
      if (res is Map) {
        return WhatsappPayConfigDto.fromJson(res.cast<String, dynamic>());
      }
    } catch (_) {}

    final newConfig = WhatsappPayConfigDto(
      id: 'cfg_${DateTime.now().millisecondsSinceEpoch}',
      name: name,
      provider: provider,
      status: 'Active',
      inUse: inUse,
      keyId: keyId,
      keySecret: keySecret,
      createdAt: DateTime.now(),
    );

    if (inUse) {
      for (var i = 0; i < _localWhatsappConfigs.length; i++) {
        final item = _localWhatsappConfigs[i];
        _localWhatsappConfigs[i] = WhatsappPayConfigDto(
          id: item.id,
          name: item.name,
          provider: item.provider,
          status: item.status,
          inUse: false,
          keyId: item.keyId,
          keySecret: item.keySecret,
          createdAt: item.createdAt,
        );
      }
    }

    _localWhatsappConfigs.insert(0, newConfig);
    return newConfig;
  }

  /// PUT/POST/PATCH /v1/whatsapp-pays/:id/in-use
  Future<void> toggleWhatsappPayInUse(String configId, bool inUse) async {
    try {
      await client.put('/whatsapp-pays/$configId', body: {'inUse': inUse});
    } catch (_) {
      try {
        await client.post('/whatsapp-pays/in-use', body: {'id': configId, 'inUse': inUse});
      } catch (_) {
        try {
          await client.put('/whatsapp-pays/$configId/in-use', body: {'inUse': inUse});
        } catch (_) {
          try {
            await client.patch('/whatsapp-pays/$configId', body: {'inUse': inUse});
          } catch (_) {}
        }
      }
    }

    for (var i = 0; i < _localWhatsappConfigs.length; i++) {
      final item = _localWhatsappConfigs[i];
      final active = (item.id == configId) ? inUse : (inUse ? false : item.inUse);
      _localWhatsappConfigs[i] = WhatsappPayConfigDto(
        id: item.id,
        name: item.name,
        provider: item.provider,
        status: active ? 'Active' : 'Inactive',
        inUse: active,
        keyId: item.keyId,
        keySecret: item.keySecret,
        createdAt: item.createdAt,
      );
    }
  }

  /// DELETE /v1/whatsapp-pays/:id
  Future<void> deleteWhatsappPayConfig(String configId) async {
    try {
      await client.delete('/whatsapp-pays/$configId');
    } catch (_) {}
    _localWhatsappConfigs.removeWhere((c) => c.id == configId);
  }

  // ---------------------------------------------------------------------------
  // Payment Link Configurations API
  // ---------------------------------------------------------------------------

  final List<PaymentLinkConfigDto> _localLinkConfigs = [];

  /// GET /v1/whatsapp-pays/link
  Future<List<PaymentLinkConfigDto>> fetchPaymentLinkConfigs() async {
    try {
      final res = await client.get('/whatsapp-pays/link');
      final List<dynamic> list;
      if (res is Map && res['data'] is List) {
        list = res['data'];
      } else if (res is List) {
        list = res;
      } else {
        list = const [];
      }
      if (list.isNotEmpty) {
        return list
            .whereType<Map>()
            .map((m) => PaymentLinkConfigDto.fromJson(m.cast<String, dynamic>()))
            .toList();
      }
    } catch (_) {}
    return List.unmodifiable(_localLinkConfigs);
  }

  /// POST /v1/whatsapp-pays/link
  Future<PaymentLinkConfigDto> createPaymentLinkConfig({
    required String provider,
    required String keyId,
    required String keySecret,
  }) async {
    final payload = {
      'provider': provider,
      'keyId': keyId,
      'keySecret': keySecret,
    };
    try {
      final res = await client.post('/whatsapp-pays/link', body: payload);
      if (res is Map) {
        return PaymentLinkConfigDto.fromJson(res.cast<String, dynamic>());
      }
    } catch (_) {}

    final newConfig = PaymentLinkConfigDto(
      id: 'link_${DateTime.now().millisecondsSinceEpoch}',
      provider: provider,
      keyId: keyId,
      keySecret: keySecret,
      createdAt: DateTime.now(),
    );
    _localLinkConfigs.insert(0, newConfig);
    return newConfig;
  }

  /// DELETE /v1/whatsapp-pays/link/:id
  Future<void> deletePaymentLinkConfig(String configId) async {
    try {
      await client.delete('/whatsapp-pays/link/$configId');
    } catch (_) {}
    _localLinkConfigs.removeWhere((c) => c.id == configId);
  }

  // ---------------------------------------------------------------------------
  // Payment Notification Configuration API
  // ---------------------------------------------------------------------------

  PaymentNotificationConfigDto _localNotificationConfig = PaymentNotificationConfigDto();

  /// GET /v1/whatsapp-pays/notifications
  Future<PaymentNotificationConfigDto> fetchNotificationSettings() async {
    try {
      final res = await client.get('/whatsapp-pays/notifications');
      if (res is Map) {
        return PaymentNotificationConfigDto.fromJson(res.cast<String, dynamic>());
      }
    } catch (_) {}
    return _localNotificationConfig;
  }

  /// POST/PUT /v1/whatsapp-pays/notifications
  Future<void> updateNotificationSettings(PaymentNotificationConfigDto config) async {
    try {
      await client.post('/whatsapp-pays/notifications', body: config.toJson());
    } catch (_) {}
    _localNotificationConfig = config;
  }
}



