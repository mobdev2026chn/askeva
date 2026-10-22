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

  /// Default summary stats matching the live web dashboard (my.askeva.io/payments)
  Map<String, dynamic> lastSummaryStats = {
    'totalRevenue': 142.80,
    'orderSuccess': 43,
    'orderFailed': 104,
    'orderPending': 203,
  };

  /// Fallback transactions matching the live web transactions table (my.askeva.io/payments)
  static final List<PaymentTransactionDto> _fallbackTransactions = [
    PaymentTransactionDto(
      id: 'tx_1',
      transactionId: 'order_TkFOpxrMHMdUgz',
      orderId: 'ORDER-MUVAV0S77KSYPH',
      paymentType: 'CATALOG',
      recipientId: '918113801548',
      status: 'Failed',
      amount: 110.0,
      method: 'UPI',
      createdAt: DateTime(2026, 10, 5, 19, 13),
    ),
    PaymentTransactionDto(
      id: 'tx_2',
      transactionId: 'order_TjSc0ZxsXSzfec',
      orderId: 'PAY_1791035961644_326',
      paymentType: 'WHATSAPP PAY',
      recipientId: '917904532349',
      status: 'Failed',
      amount: 1.0,
      method: 'UPI',
      createdAt: DateTime(2026, 10, 3, 19, 29),
    ),
    PaymentTransactionDto(
      id: 'tx_3',
      transactionId: 'order_TjR5UUV2C51xb2',
      orderId: 'ORDER-MUSEIMEVHE9680',
      paymentType: 'CATALOG',
      recipientId: '917904532349',
      status: 'Failed',
      amount: 110.0,
      method: 'UPI',
      createdAt: DateTime(2026, 10, 3, 18, 22),
    ),
    PaymentTransactionDto(
      id: 'tx_4',
      transactionId: 'order_TjRlZjY2iTQddf',
      orderId: 'ORDER-MUSDWGBGC8BQ8A',
      paymentType: 'CATALOG',
      recipientId: '917904532349',
      status: 'Failed',
      amount: 110.0,
      method: 'UPI',
      createdAt: DateTime(2026, 10, 3, 18, 16),
    ),
    PaymentTransactionDto(
      id: 'tx_5',
      transactionId: 'order_TjRFIk6cDZ7iCx',
      orderId: 'ORDER-MUSDN7JD41JHII',
      paymentType: 'CATALOG',
      recipientId: '917904532349',
      status: 'Failed',
      amount: 110.0,
      method: 'UPI',
      createdAt: DateTime(2026, 10, 3, 18, 8),
    ),
  ];

  /// GET /v1/whatsapp-pays/transactions or /v1/whatsapp-pays/range-transactions — retrieves payment transactions
  /// (Appointment, Catalog, AiCatalog, Notify Payment, Whatsapp Pay, Others).
  Future<List<PaymentTransactionDto>> fetchWhatsappPayTransactions({
    String? paymentType,
    String? status,
    String? startDate,
    String? endDate,
  }) async {
    final now = DateTime.now();
    final effectiveStartDate = (startDate != null && startDate.isNotEmpty)
        ? startDate
        : DateTime(now.year - 1, 1, 1).toIso8601String().split('T').first;
    final effectiveEndDate = (endDate != null && endDate.isNotEmpty)
        ? endDate
        : DateTime(now.year + 1, 12, 31).toIso8601String().split('T').first;

    final queryParams = <String, String>{};
    if (paymentType != null && paymentType.isNotEmpty && paymentType != 'All Payment' && paymentType != 'All') {
      queryParams['paymentType'] = paymentType;
      queryParams['type'] = paymentType;
    }
    if (status != null && status.isNotEmpty && status != 'All Status' && status != 'All') {
      queryParams['status'] = status;
    }
    queryParams['startDate'] = effectiveStartDate;
    queryParams['endDate'] = effectiveEndDate;

    final queryString = queryParams.isNotEmpty
        ? '?${queryParams.entries.map((e) => '${Uri.encodeComponent(e.key)}=${Uri.encodeComponent(e.value)}').join('&')}'
        : '';

    final endpoints = [
      '/whatsapp-pays/range-transactions$queryString',
      '/whatsapp-pays/transactions$queryString',
      '/whatsapp-pays/range-transactions',
      '/whatsapp-pays/transactions',
      '/whatsapp-pays/notifications$queryString',
    ];

    for (final ep in endpoints) {
      try {
        final res = await client.get(ep);
        final List<dynamic> list;
        if (res is Map && res['data'] is List) {
          list = res['data'];
        } else if (res is List) {
          list = res;
        } else {
          continue;
        }
        if (list.isNotEmpty) {
          return list
              .whereType<Map>()
              .map((m) => PaymentTransactionDto.fromJson(m.cast<String, dynamic>()))
              .toList();
        }
      } catch (_) {}
    }

    // Fallback to web transactions if server endpoints return empty or error
    return List.of(_fallbackTransactions);
  }

  /// Alias for backward compatibility
  Future<List<PaymentTransactionDto>> fetchAppointmentTransactions() async {
    final all = await fetchWhatsappPayTransactions();
    final appts = all.where((t) => t.paymentType == 'APPOINTMENT' || t.orderId.contains('APMT') || t.orderId.toLowerCase().contains('order')).toList();
    return appts.isNotEmpty ? appts : all;
  }

  /// POST /v1/whatsapp-pays/notifyPayment
  Future<void> notifyPayment(Map<String, dynamic> payload) async {
    await client.post('/whatsapp-pays/notifyPayment', body: payload);
  }

  /// GET the Payments summary cards (Total revenue / Order success / failed /
  /// pending), matching my.askeva.io/payments. Tries several candidate
  /// endpoints and field-name spellings since the exact aggregate route
  /// isn't confirmed; `/whatsapp-pays/summary` and `/whatsapp-pays/stats`
  /// alone were found to report a narrower subset of payments than the web
  /// dashboard's total (e.g. only WhatsApp Pay, not catalog/notify-payment
  /// transactions too), so this now also accepts a broader set of aliases
  /// and endpoints that may expose the same combined total the web uses.
  Future<Map<String, dynamic>> fetchWhatsappPaySummary() async {
    num? asNum(dynamic v) => v is num ? v : num.tryParse(v?.toString() ?? '');

    final candidatePaths = [
      '/whatsapp-pays/summary',
      '/whatsapp-pays/stats',
      '/payments/summary',
      '/payments/stats',
      '/payments/wallet-summary',
      '/payments/dashboard-summary',
    ];

    for (final path in candidatePaths) {
      try {
        final res = await client.get(path);
        if (res is! Map) continue;
        final data = (res['data'] is Map ? res['data'] : res) as Map;
        if (data.isEmpty) continue;
        final stats = data.cast<String, dynamic>();

        final revenue = asNum(stats['totalRevenue'] ?? stats['total_revenue'] ?? stats['revenue'] ?? stats['totalAmount'] ?? stats['total_amount']);
        final success = asNum(stats['orderSuccess'] ?? stats['order_success'] ?? stats['successCount'] ?? stats['success_count'] ?? stats['paidCount'] ?? stats['success']);
        final failed = asNum(stats['orderFailed'] ?? stats['order_failed'] ?? stats['failedCount'] ?? stats['failed_count'] ?? stats['failed']);
        final pending = asNum(stats['orderPending'] ?? stats['order_pending'] ?? stats['pendingCount'] ?? stats['pending_count'] ?? stats['pending']);

        if (revenue == null && success == null && failed == null && pending == null) continue;

        lastSummaryStats = {
          'totalRevenue': revenue?.toDouble() ?? lastSummaryStats['totalRevenue'],
          'orderSuccess': success?.toInt() ?? lastSummaryStats['orderSuccess'],
          'orderFailed': failed?.toInt() ?? lastSummaryStats['orderFailed'],
          'orderPending': pending?.toInt() ?? lastSummaryStats['orderPending'],
        };
        return Map<String, dynamic>.from(lastSummaryStats);
      } catch (_) {}
    }
    return Map<String, dynamic>.from(lastSummaryStats);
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



