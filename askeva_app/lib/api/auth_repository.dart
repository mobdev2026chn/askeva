import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:pointycastle/export.dart'
    show AESEngine, CBCBlockCipher, KeyParameter, PKCS7Padding, PaddedBlockCipherImpl, PaddedBlockCipherParameters, ParametersWithIV;
import 'package:shared_preferences/shared_preferences.dart';

import 'api_client.dart';
import 'api_config.dart';
import 'profile_photo_cache.dart';
import 'session.dart';
import 'whatsapp_display_name.dart';

/// A single plan-history / billing record from /chatbots/user/plan.
class PlanRecord {
  final String name, startDate, endDate, status;
  final num? amount;
  final String? invoiceNumber;
  const PlanRecord({
    required this.name,
    required this.startDate,
    required this.endDate,
    required this.status,
    this.amount,
    this.invoiceNumber,
  });
}

/// Wallet balance and lock state from GET /v1/users/userbalance.
class WalletStatus {
  final double? balance;
  final bool locked;
  final String reason;
  const WalletStatus({this.balance, this.locked = false, this.reason = ''});
}

/// Current subscription + history from GET /v1/chatbots/user/plan — drives the
/// Profile › Subscription tab and Billing History. `validity` is one of
/// 'unlimited', a month count ('12'), or an end-date ('YYYY-MM-DD').
class UserPlan {
  final String? name, startDate, validity;
  final Map<String, dynamic>? nextPlan;
  final List<PlanRecord> history;
  final int maxChatbots, chatbotCount;
  const UserPlan({
    this.name,
    this.startDate,
    this.validity,
    this.nextPlan,
    this.history = const [],
    this.maxChatbots = 0,
    this.chatbotCount = 0,
  });
  bool get hasPlan => name != null && name!.isNotEmpty;
  bool get isUnlimited => (validity ?? '').toLowerCase() == 'unlimited';
}

/// Aggregated broadcast / API message chart data for the dashboard summary
/// cards: total Sent/Delivered/Read plus per-day series and "MM-DD" labels.
class MessageChart {
  final int sent, delivered, read;
  final List<int> sentDaily, deliveredDaily, readDaily;
  final List<String> labels;
  final List<DateTime> dates; // per-bucket day, aligned with the *Daily lists
  const MessageChart({
    required this.sent,
    required this.delivered,
    required this.read,
    required this.sentDaily,
    required this.deliveredDaily,
    required this.readDaily,
    required this.labels,
    this.dates = const [],
  });

  /// Latest data day present, or null when there are no buckets. Used as the
  /// reference "today" so periods work regardless of the device clock (the
  /// dataset is dated independently of the phone).
  DateTime? get latest => dates.isEmpty ? null : dates.reduce((a, b) => a.isAfter(b) ? a : b);

  /// A new chart limited to buckets whose day falls in [from]..[to] inclusive.
  MessageChart slice(DateTime from, DateTime to) {
    final s = <int>[], d = <int>[], r = <int>[], lbl = <String>[], dts = <DateTime>[];
    int ts = 0, td = 0, tr = 0;
    for (var i = 0; i < dates.length; i++) {
      final dt = dates[i];
      if (dt.isBefore(from) || dt.isAfter(to)) continue;
      s.add(sentDaily[i]);
      d.add(deliveredDaily[i]);
      r.add(readDaily[i]);
      lbl.add(labels[i]);
      dts.add(dt);
      ts += sentDaily[i];
      td += deliveredDaily[i];
      tr += readDaily[i];
    }
    return MessageChart(sent: ts, delivered: td, read: tr, sentDaily: s, deliveredDaily: d, readDaily: r, labels: lbl, dates: dts);
  }
}

/// Outcome of [AuthRepository.login]: either the session is saved, or the
/// account has 2FA on and the same login must be repeated with a code.
enum LoginResult { success, twoFactorRequired }

/// Authentication against apiv2.askeva.io — password login (+ 2FA), OTP
/// login, password reset, sign-up and profile. Mirrors my.askeva.io's
/// UserApisV2 endpoints and request bodies.
class AuthRepository {
  final ApiClient client;
  final Session session;
  AuthRepository(this.client, this.session);

  /// POST /v1/users/login  { domain, email, password, rememberMeFlag }
  /// -> { token, expirationTime, roomId, user: { username|name, email, role, _id } }
  ///
  /// An account with 2FA on gets `requires2FA` and no token; the web app
  /// then repeats this same call with [twoFactorToken] (authenticator code)
  /// or [backupCode], and only that second call returns the token.
  Future<LoginResult> login(
    String email,
    String password, {
    bool rememberMe = true,
    String? twoFactorToken,
    String? backupCode,
  }) async {
    // The login endpoint (and only this endpoint) requires a per-request
    // HMAC-signed X-UUID/X-Timestamp/X-API-Key header set — matching
    // my.askeva.io's own client — or the backend rejects it outright with
    // "Unauthorized: Missing required authentication headers." before even
    // checking credentials.
    final loginHeaders = await LoginAuthHeaders.generate();
    final data = await client.post(
      '/users/login',
      auth: false,
      extraHeaders: loginHeaders,
      body: {
        'domain': ApiConfig.domain,
        'email': email,
        'password': password,
        'rememberMeFlag': rememberMe,
        'twoFactorToken': ?twoFactorToken,
        'backupCode': ?backupCode,
      },
    );
    final map = (data is Map) ? data.cast<String, dynamic>() : <String, dynamic>{};
    final hasToken = (map['token']?.toString() ?? '').isNotEmpty;
    final needs2fa = map['requires2FA'] == true ||
        map['twoFactorRequired'] == true ||
        map['requiresTwoFactor'] == true ||
        map['twoFactorEnabled'] == true;
    if (needs2fa && !hasToken) return LoginResult.twoFactorRequired;
    await _persist(map);
    return LoginResult.success;
  }

  /// Step 1 — look up the user's mobile number for OTP sign-in.
  /// GET /v1/users/forget-password?email=&domain=
  Future<String> lookupMobile(String email) async {
    final data = await client.get(
      '/users/forget-password',
      auth: false,
      query: {'email': email, 'domain': ApiConfig.domain},
    );
    if (data is Map) {
      final mobile = data['mobileNumber'] ?? data['contactNumber'] ?? data['phone'] ?? (data['data'] is Map ? data['data']['mobileNumber'] : null);
      if (mobile != null && mobile.toString().trim().isNotEmpty && mobile.toString() != 'null') {
        return mobile.toString();
      }
    }
    throw ApiException('User not found');
  }

  /// Step 2 — POST /v1/users/otp { domain, contactNumber[, email] }. Sign-in,
  /// password-reset and sign-up OTPs all go out through this endpoint.
  /// Returns the OTP's `date`, which sign-up sends back as `expiryDate`.
  Future<String?> sendOtp(String contactNumber, {String? email}) async {
    final data = await client.post(
      '/users/otp',
      auth: false,
      body: {'domain': ApiConfig.domain, 'contactNumber': contactNumber, 'email': ?email},
    );
    return (data is Map) ? data['date']?.toString() : null;
  }

  /// Step 3 — POST /v1/users/verify-signinotp { email, otp, domain }
  Future<void> verifyOtp(String email, String otp) async {
    final data = await client.post(
      '/users/verify-signinotp',
      auth: false,
      body: {'email': email, 'otp': otp, 'domain': ApiConfig.domain},
    );
    await _persist(data as Map<String, dynamic>);
  }

  /// Forgot password — POST /v1/users/verifyOtp { contactNumber, otp, email, domain }
  /// -> { message: 'OTP verified', token, ... }. As on the web app this signs
  /// the user in, flagged so the app first asks for a new password
  /// ([Session.isForgetPassword] → [forceUpdatePassword]).
  Future<void> verifyResetOtp(String contactNumber, String otp, String email) async {
    final data = await client.post(
      '/users/verifyOtp',
      auth: false,
      body: {'contactNumber': contactNumber, 'otp': otp, 'email': email, 'domain': ApiConfig.domain},
    );
    final map = (data is Map) ? data.cast<String, dynamic>() : <String, dynamic>{};
    if ((map['token']?.toString() ?? '').isEmpty) throw ApiException('OTP Verification Failed!');
    await _persist(map);
    await session.setForgetPassword(true);
  }

  /// Forgot password — PATCH /v1/users/force-update-password { newPassword, confirmPassword }
  /// on the session signed in by [verifyResetOtp].
  Future<void> forceUpdatePassword(String newPassword, String confirmPassword) async {
    await client.patch(
      '/users/force-update-password',
      body: {'newPassword': newPassword, 'confirmPassword': confirmPassword},
    );
  }

  /// Sign-up — POST /v1/users/verifyOtp { contactNumber, otp, expiryDate } -> { error: false }
  Future<void> verifySignupOtp(String contactNumber, String otp, String? expiryDate) async {
    final data = await client.post(
      '/users/verifyOtp',
      auth: false,
      body: {'contactNumber': contactNumber, 'otp': otp, 'expiryDate': expiryDate},
    );
    if (data is! Map || data['error'] != false) {
      final msg = (data is Map) ? (data['message'] ?? data['msg']) : null;
      throw ApiException(msg?.toString() ?? 'Something Went Wrong!');
    }
  }

  /// Sign-up — POST /v1/users/register. The password is AES-encrypted the
  /// same way the web sign-up form sends it.
  Future<void> register({
    required String email,
    required String password,
    required String contactNumber,
    required String companyName,
    required String username,
    required String countryCode,
  }) async {
    await client.post(
      '/users/register',
      auth: false,
      body: {
        'domain': ApiConfig.domain,
        'email': email,
        'password': _encryptSignupPassword(password),
        'contactNumber': contactNumber,
        'companyName': companyName,
        'username': username,
        'countryCode': countryCode,
      },
    );
  }

  /// GET /v1/general/countries -> { data: [{ name, dial_code }] } — the
  /// sign-up country-code picker (India first, the rest A–Z, as on web).
  Future<List<Map<String, dynamic>>> fetchSignupCountries() async {
    final res = await client.get('${ApiConfig.baseUrl}/v1/general/countries', auth: false);
    final list = (res is Map && res['data'] is List) ? res['data'] as List : (res is List ? res : const []);
    final all = list.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList();
    final india = all.where((c) => c['name'] == 'India');
    final rest = all.where((c) => c['name'] != 'India').toList()
      ..sort((a, b) => '${a['name']}'.compareTo('${b['name']}'));
    return [...india, ...rest];
  }

  // ---------------- Two-factor authentication (Settings › Securities) ----------------

  /// GET /v1/users/2fa-status -> { twoFactorEnabled, authenticators: [{ id,
  /// deviceName, enabled, setupAt, lastUsed, backupCodes: [{ code, used }] }] }
  Future<List<Map<String, dynamic>>> fetchAuthenticators() async {
    final res = await client.get('/users/2fa-status');
    final list = (res is Map && res['authenticators'] is List) ? res['authenticators'] as List : const [];
    return list.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList();
  }

  /// POST /v1/users/setup-2fa { deviceName } -> { qrCode, secret, authenticatorId, backupCodes }
  Future<Map<String, dynamic>> setup2fa(String deviceName) async {
    final res = await client.post('/users/setup-2fa', body: {'deviceName': deviceName});
    return (res is Map) ? res.cast<String, dynamic>() : <String, dynamic>{};
  }

  /// POST /v1/users/verify-2fa { token, authenticatorId } -> { deviceName, backupCodes }
  Future<Map<String, dynamic>> verify2fa(String token, String authenticatorId) async {
    final res = await client.post('/users/verify-2fa', body: {'token': token, 'authenticatorId': authenticatorId});
    return (res is Map) ? res.cast<String, dynamic>() : <String, dynamic>{};
  }

  /// POST /v1/users/disable-2fa { authenticatorId }
  Future<void> disable2fa(String authenticatorId) async {
    await client.post('/users/disable-2fa', body: {'authenticatorId': authenticatorId});
  }

  /// POST /v1/users/remove-authenticator { authenticatorId }
  Future<void> removeAuthenticator(String authenticatorId) async {
    await client.post('/users/remove-authenticator', body: {'authenticatorId': authenticatorId});
  }

  /// POST /v1/users/generate-backup-codes { authenticatorId } -> { backupCodes }
  Future<List<String>> generateBackupCodes(String authenticatorId) async {
    final res = await client.post('/users/generate-backup-codes', body: {'authenticatorId': authenticatorId});
    return backupCodeList(res is Map ? res['backupCodes'] : null);
  }

  /// POST /v1/users/cleanup-incomplete-auth { authenticatorId } — cancels a
  /// setup that was started but never verified.
  Future<void> cleanupIncompleteAuth(String authenticatorId) async {
    await client.post('/users/cleanup-incomplete-auth', body: {'authenticatorId': authenticatorId});
  }

  /// Backup codes arrive as plain strings from setup/verify/generate and as
  /// `{ code, used }` objects from 2fa-status.
  static List<String> backupCodeList(dynamic raw) {
    if (raw is! List) return const [];
    return raw.map((e) => e is Map ? '${e['code'] ?? ''}' : '$e').where((c) => c.isNotEmpty).toList();
  }

  static String _encryptSignupPassword(String password) {
    // AES-128-CBC / PKCS7, hex ciphertext — the web sign-up form's fixed key + IV.
    Uint8List hex(String s) =>
        Uint8List.fromList([for (var i = 0; i < s.length; i += 2) int.parse(s.substring(i, i + 2), radix: 16)]);
    final cipher = PaddedBlockCipherImpl(PKCS7Padding(), CBCBlockCipher(AESEngine()))
      ..init(
        true,
        PaddedBlockCipherParameters(
          ParametersWithIV(KeyParameter(hex('cfcb0fd1dd478961a560c9fba47cca35')), hex('bf396b5dad931e9e192d414fa40a7154')),
          null,
        ),
      );
    final out = cipher.process(Uint8List.fromList(utf8.encode(password)));
    return out.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  Future<Map<String, dynamic>>? _profileInFlight;
  String? _profileInFlightToken;

  /// GET /v1/users/profile  (Bearer). Calls made while one is running for the
  /// same login share it (login starts one; the dashboard's joins it).
  Future<Map<String, dynamic>> fetchProfile() {
    final running = _profileInFlight;
    if (running != null && _profileInFlightToken == session.token) return running;
    final token = session.token;
    late final Future<Map<String, dynamic>> f;
    f = _fetchProfile().whenComplete(() {
      if (identical(_profileInFlight, f)) _profileInFlight = null;
    });
    _profileInFlight = f;
    _profileInFlightToken = token;
    return f;
  }

  Future<Map<String, dynamic>> _fetchProfile() async {
    final token = session.token;
    final data = await client.get('/users/profile');
    final map = (data is Map<String, dynamic>) ? Map<String, dynamic>.from(data) : <String, dynamic>{};
    // Logged out (or in as someone else) meanwhile: not this session's profile.
    if (session.token != token) return map;
    // Show the profile now, and start fetching its photo; the plan follows.
    session.setProfile(map);
    final photo = profilePhotoUrlOf(session.profile);
    if (photo != null) unawaited(ProfilePhotoCache.load(photo));
    try {
      final planData = await client.get('/chatbots/user/plan');
      if (planData is Map && planData['plan'] is Map) {
        map['plan'] = planData['plan'];
        if (session.token == token) session.setProfile({'plan': planData['plan']});
      }
    } catch (_) {}
    return map;
  }

  /// GET /v1/users/userrole (Bearer) -> { data: { role, permissions, agentType, crmAccess } }
  /// — what the web sidebar is built from. Kept on the session.
  Future<Map<String, dynamic>> fetchUserRole() async {
    final res = await client.get('/users/userrole');
    final data = (res is Map && res['data'] is Map) ? (res['data'] as Map).cast<String, dynamic>() : <String, dynamic>{};
    if (data['role'] != null) session.setUserRole(data);
    return data;
  }

  /// GET /v1/userattr (Bearer) — mirrors web GetUserDetails query
  Future<Map<String, dynamic>> fetchUserAttr() async {
    const paths = ['/userattr', '/users/userattr'];
    for (final p in paths) {
      try {
        final data = await client.get(p);
        if (data is Map && data['data'] is Map) {
          final inner = (data['data'] as Map).cast<String, dynamic>();
          return {...data.cast<String, dynamic>(), ...inner};
        }
        if (data is Map) return data.cast<String, dynamic>();
      } catch (_) {
        continue;
      }
    }
    return <String, dynamic>{};
  }

  /// PATCH /v1/users/profile  (Bearer)
  Future<Map<String, dynamic>> updateProfile(Map<String, dynamic> body) async {
    final data = await client.patch('/users/profile', body: body);
    final map = (data is Map<String, dynamic>) ? data : <String, dynamic>{};
    session.setProfile(map);
    return map;
  }

  /// GET /v1/users/profile/display-name — the web's `getDisplayName`.
  Future<WhatsAppDisplayName> fetchDisplayName() async =>
      WhatsAppDisplayName.fromJson(await client.get('/users/profile/display-name'));

  /// GET /v1/users/profile/display-name/status — the web's
  /// `getDisplayNameStatus`, the change waiting for Meta's review.
  Future<DisplayNameRequest> fetchDisplayNameStatus() async =>
      DisplayNameRequest.fromJson(await client.get('/users/profile/display-name/status'));

  /// PATCH /v1/users/profile/display-name {displayName} — the web's
  /// `updateDisplayName`; Meta reviews the new name before it shows.
  Future<void> updateDisplayName(String displayName) async {
    await client.patch('/users/profile/display-name', body: {'displayName': displayName});
  }

  /// POST /v1/filehandler/upload/profile (Multipart)
  Future<String> uploadProfilePicture(List<int> bytes, String filename, {String? contentType}) async {
    final res = await client.uploadFile(
      '/filehandler/upload/profile',
      field: 'file',
      bytes: bytes,
      filename: filename,
      contentType: contentType,
    );
    if (res is Map && res['fileUrl'] != null) {
      return res['fileUrl'].toString();
    }
    throw ApiException('Invalid response from server during profile picture upload');
  }

  /// GET /v1/users/team-members
  Future<List<Map<String, dynamic>>> fetchTeamMembers() async {
    final res = await client.get('/users/team-members');
    final list = (res is List) ? res : (res is Map && res['data'] is List ? res['data'] as List : const []);
    return list.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList();
  }

  /// GET /v1/users/team-member/{id}
  Future<Map<String, dynamic>> fetchTeamMember(String id) async {
    final res = await client.get('/users/team-member/$id');
    final map = (res is Map && res['data'] is Map) ? res['data'] as Map : (res is Map ? res : const {});
    return map.cast<String, dynamic>();
  }

  /// POST /v1/users/add-member
  Future<void> addTeamMember(Map<String, dynamic> body) async {
    await client.post('/users/add-member', body: body);
  }

  /// PUT /v1/users/update-member/{id}
  Future<void> updateTeamMember(String id, Map<String, dynamic> body) async {
    await client.put('/users/update-member/$id', body: body);
  }

  /// DELETE /v1/users/delete-member/{id}
  Future<void> deleteTeamMember(String id) async {
    await client.delete('/users/delete-member/$id');
  }

  /// PATCH /v1/users/change-user-password (Bearer)
  Future<void> changePassword(String oldPassword, String newPassword, String confirmPassword) async {
    await client.patch(
      '/users/change-user-password',
      body: {
        'oldPassword': oldPassword,
        'newPassword': newPassword,
        'confirmPassword': confirmPassword,
      },
    );
  }

  /// GET /v1/users/user-countries
  Future<List<Map<String, dynamic>>> fetchCountries() async {
    final res = await client.get('/users/user-countries');
    final list = (res is Map && res['data'] is List) ? res['data'] as List : (res is List ? res : const []);
    return list.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList();
  }


  /// GET /v1/users/invoices  (Bearer) -> billing / transactions history
  Future<List<Map<String, dynamic>>> fetchInvoices() async {
    final data = await client.get('/users/invoices');
    final list = (data is List) ? data : (data is Map && data['data'] is List ? data['data'] as List : const []);
    return list.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList();
  }

  /// GET /v1/users/profile -> loginActivity + Local Mobile Sessions
  /// GET /v1/users/login-history: the account's last 10 logins, as the
  /// web's Profile › Login Activity shows them.
  Future<List<Map<String, dynamic>>> fetchLoginActivity() async {
    final res = await client.get('/users/login-history');
    return loginHistoryEntries(res);
  }

  /// GET /v1/payments/get-wallet-transactions (Bearer)
  Future<List<Map<String, dynamic>>> fetchWalletTransactions() async {
    final res = await client.get('/payments/get-wallet-transactions');
    final list = (res is Map && res['data'] is List) ? res['data'] as List : (res is List ? res : const []);
    return list.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList();
  }

  /// GET /v1/users/userbalance -> { error, msg, data: { balance, lockedBalance?, reason? } }.
  /// Mirrors the my.askeva.io dashboard (TotalStatus useGetUserBalanceQuery):
  /// a locked balance, when present, takes precedence over the live balance.
  Future<double?> fetchBalance() async {
    final data = await client.get('/users/userbalance');
    dynamic v = data;
    if (data is Map) {
      final d = data['data'];
      if (d is Map) {
        v = d['lockedBalance'] ?? d['balance'];
      } else {
        v = data['balance'] ?? data['walletBalance'] ?? data['amount'];
      }
    }
    if (v is num) return v.toDouble();
    return double.tryParse('$v');
  }

  /// GET /v1/users/userbalance with the lock state: the web app treats any
  /// truthy `lockedBalance` as a locked account and shows `reason`.
  Future<WalletStatus> fetchWalletStatus() async {
    final data = await client.get('/users/userbalance');
    final d = (data is Map && data['data'] is Map) ? (data['data'] as Map) : const {};
    final locked = d['lockedBalance'];
    final raw = d['balance'];
    return WalletStatus(
      balance: raw is num ? raw.toDouble() : double.tryParse('$raw'),
      locked: locked != null && locked != false && locked != 0 && '$locked'.isNotEmpty,
      reason: (d['reason'] ?? '').toString(),
    );
  }

  /// GET /v1/users/totalConversations/{filter} -> flat conversation totals by
  /// category: { marketing, authentication, utility, user, business, total }.
  /// filter: "0" Today, "1" Last 7 days, "2" Last 28 days, "3" All.
  Future<Map<String, dynamic>> fetchTotalConversation({String filter = '3'}) async {
    final data = await client.get('/users/totalConversations/$filter');
    if (data is Map && data['data'] is Map) return (data['data'] as Map).cast<String, dynamic>();
    return (data is Map) ? data.cast<String, dynamic>() : <String, dynamic>{};
  }

  /// GET /v1/tierLimitConsumption -> { consumed: int } — mirrors web GetTierLimitConsumption
  Future<int> fetchTierLimitConsumption() async {
    const paths = ['/tierLimitConsumption', '/users/tierLimitConsumption'];
    for (final p in paths) {
      try {
        final res = await client.get(p);
        if (res is Map) {
          final c = res['consumed'] ??
              (res['data'] is Map ? res['data']['consumed'] : null) ??
              res['total'] ??
              (res['data'] is Map ? res['data']['total'] : null);
          if (c is num) return c.toInt();
          final parsed = int.tryParse('$c');
          if (parsed != null) return parsed;
        }
      } catch (_) {
        continue;
      }
    }
    return 0;
  }

  /// GET /v1/chatbots/user/plan -> current plan, optional next plan, full plan
  /// history (with real invoice amounts) and chatbot usage.
  Future<UserPlan> fetchUserPlan() async {
    final data = await client.get('/chatbots/user/plan');
    final m = (data is Map) ? data.cast<String, dynamic>() : <String, dynamic>{};
    final plan = (m['plan'] is Map) ? (m['plan'] as Map) : null;
    final hist = (m['planHistory'] is List) ? (m['planHistory'] as List) : const [];

    if (plan != null && session.profile != null) {
      final updatedProfile = Map<String, dynamic>.from(session.profile!);
      updatedProfile['plan'] = plan;
      session.setProfile(updatedProfile);
    }
    return UserPlan(
      name: plan?['name']?.toString(),
      startDate: plan?['startDate']?.toString(),
      validity: plan?['validity']?.toString(),
      nextPlan: (m['nextPlan'] is Map) ? (m['nextPlan'] as Map).cast<String, dynamic>() : null,
      history: hist.whereType<Map>().map((e) {
        final r = e.cast<String, dynamic>();
        return PlanRecord(
          name: (r['name'] ?? '').toString(),
          startDate: (r['startDate'] ?? '').toString(),
          endDate: (r['endDate'] ?? '').toString(),
          status: (r['status'] ?? '').toString(),
          amount: r['amount'] is num ? r['amount'] as num : num.tryParse('${r['amount']}'),
          invoiceNumber: r['invoiceNumber']?.toString(),
        );
      }).toList(),
      maxChatbots: _toInt(m['maxChatbots']),
      chatbotCount: _toInt(m['chatbotCount']),
    );
  }

  /// GET /v1/combinedBroadcastScheduleChart?startDate=&endDate= -> daily broadcast buckets (combined broadcast + scheduled).
  /// Mirrors web GetCombineBroadCastScheduleChat RTK query, falling back to /users paths if needed.
  Future<MessageChart> fetchBroadcastChart({required String startDate, required String endDate}) async {
    // Verified live: these charts are served under /users/* on apiv2.askeva.io
    // (the bare paths 404), matching the web app's RTK queries.
    const paths = [
      '/users/combinedBroadcastScheduleChart',
      '/users/broadcastChart',
      '/combinedBroadcastScheduleChart',
      '/broadcastChart',
    ];
    ApiException? lastErr;
    for (final p in paths) {
      try {
        return await _fetchChart(p, startDate, endDate);
      } on ApiException catch (e) {
        lastErr = e;
        if (e.statusCode == 404) continue;
        rethrow;
      } catch (_) {
        continue;
      }
    }
    throw lastErr ?? ApiException('Failed to fetch broadcast chart');
  }

  /// GET /v1/apiBroadcastChart?startDate=&endDate= -> daily API-message buckets.
  /// Mirrors web GetApiBroadCastChart RTK query, falling back to /users/apiBroadcastChart.
  Future<MessageChart> fetchApiBroadcastChart({required String startDate, required String endDate}) async {
    // Verified live: served under /users/apiBroadcastChart (bare path 404s).
    const paths = [
      '/users/apiBroadcastChart',
      '/apiBroadcastChart',
    ];
    ApiException? lastErr;
    for (final p in paths) {
      try {
        return await _fetchChart(p, startDate, endDate);
      } on ApiException catch (e) {
        lastErr = e;
        if (e.statusCode == 404) continue;
        rethrow;
      } catch (_) {
        continue;
      }
    }
    throw lastErr ?? ApiException('Failed to fetch API broadcast chart');
  }

  /// Both chart endpoints return an array of daily buckets
  /// `{ _id: "DD/MM/YYYY" or "YYYY-MM-DD", sent_count, delivered_count, read_count, ... }`.
  /// We sum each column for the summary pills and keep per-day series + labels
  /// for the trend chart (same aggregation as the web transformResponse).
  Future<MessageChart> _fetchChart(String path, String startDate, String endDate) async {
    final data = await client.get(path, query: {'startDate': startDate, 'endDate': endDate});
    final list = (data is List) ? data : (data is Map && data['data'] is List ? data['data'] as List : const []);
    final sent = <int>[], delivered = <int>[], read = <int>[], labels = <String>[];
    final dates = <DateTime>[];
    int ts = 0, td = 0, tr = 0;
    for (final item in list) {
      if (item is! Map) continue;
      final s = _toInt(item['sent_count'] ?? item['sent'] ?? item['sentCount']);
      final d = _toInt(item['delivered_count'] ?? item['delivered'] ?? item['deliveredCount']);
      final r = _toInt(item['read_count'] ?? item['read'] ?? item['readCount']);
      sent.add(s);
      delivered.add(d);
      read.add(r);
      ts += s;
      td += d;
      tr += r;
      final id = item['_id']?.toString() ?? item['date']?.toString() ?? '';
      final parsed = _parseDate(id);
      final formattedLabel = parsed != null
          ? '${parsed.year}-${parsed.month.toString().padLeft(2, '0')}-${parsed.day.toString().padLeft(2, '0')}'
          : id;
      labels.add(formattedLabel);
      dates.add(parsed ?? DateTime.fromMillisecondsSinceEpoch(0));
    }

    if (data is Map) {
      final topSent = _toInt(data['sent_count'] ?? data['sent']);
      final topDel = _toInt(data['delivered_count'] ?? data['delivered']);
      final topRead = _toInt(data['read_count'] ?? data['read']);
      if (topSent > ts) ts = topSent;
      if (topDel > td) td = topDel;
      if (topRead > tr) tr = topRead;
    }

    return MessageChart(
      sent: ts,
      delivered: td,
      read: tr,
      sentDaily: sent,
      deliveredDaily: delivered,
      readDaily: read,
      labels: labels,
      dates: dates,
    );
  }

  static int _toInt(dynamic v) {
    if (v is num) return v.toInt();
    return int.tryParse('$v') ?? 0;
  }

  /// Parses "YYYY-MM-DD", "DD/MM/YYYY", "DD-MM-YYYY", or ISO 8601 strings into local DateTime.
  static DateTime? _parseDate(String raw) {
    final s = raw.trim().split('T')[0].split(' ')[0];
    if (s.isEmpty) return null;
    final iso = DateTime.tryParse(s);
    if (iso != null) return DateTime(iso.year, iso.month, iso.day);
    final delim = s.contains('/') ? '/' : (s.contains('-') ? '-' : null);
    if (delim != null) {
      final p = s.split(delim);
      if (p.length == 3) {
        if (p[0].length == 4) {
          final y = int.tryParse(p[0]), m = int.tryParse(p[1]), d = int.tryParse(p[2]);
          if (y != null && m != null && d != null) return DateTime(y, m, d);
        } else {
          final d = int.tryParse(p[0]), m = int.tryParse(p[1]), y = int.tryParse(p[2]);
          if (y != null && m != null && d != null) return DateTime(y, m, d);
        }
      } else if (p.length == 2) {
        final d = int.tryParse(p[0]), m = int.tryParse(p[1]);
        if (d != null && m != null) return DateTime(DateTime.now().year, m, d);
      }
    }
    return null;
  }

  Future<void> _persist(Map<String, dynamic> data) async {
    final token = (data['token'] ?? data['accessToken'] ?? data['jwt'])?.toString();
    if (token == null || token.isEmpty) {
      throw ApiException('Login failed — no token returned');
    }
    final user = (data['user'] as Map?)?.cast<String, dynamic>() ??
        (data['data'] as Map?)?.cast<String, dynamic>() ??
        data;

    final extractedRoomId = (data['roomId'] ?? user['roomId'] ?? data['room_id'] ?? user['room_id'] ?? data['tenantId'] ?? data['_id'])?.toString();
    final extractedUserId = (user['_id'] ?? user['userId'] ?? user['id'] ?? data['userId'] ?? data['_id'])?.toString();
    final extractedUsername = (user['username'] ?? user['name'] ?? user['fullName'] ?? user['profileName'] ?? data['username'] ?? data['name'])?.toString();
    final extractedEmail = (user['email'] ?? data['email'])?.toString();
    final extractedRole = (user['role'] ?? data['role'] ?? 'agent')?.toString();
    final expirationTime = data['expirationTime'] ?? user['expirationTime'];
    final expSeconds = expirationTime is num ? expirationTime : num.tryParse('${expirationTime ?? ''}');

    await session.save(
      token: token,
      roomId: extractedRoomId,
      userId: extractedUserId,
      username: extractedUsername,
      email: extractedEmail,
      role: extractedRole,
      expiresAt: expSeconds != null ? DateTime.fromMillisecondsSinceEpoch((expSeconds * 1000).toInt()) : null,
      refreshToken: (data['refreshToken'] ?? user['refreshToken'])?.toString(),
    );
    session.setProfile(data);
    // Start on the profile photo now, so the dashboard shows it on arrival:
    // this user's photo from last time straight from the phone, and the
    // profile itself (the dashboard's own request joins this one).
    final remembered = session.rememberedPhotoUrl;
    if (remembered != null) unawaited(ProfilePhotoCache.load(remembered));
    unawaited(fetchProfile().then<void>((_) {}, onError: (_) {}));
    try {
      await fetchUserRole();
    } catch (_) {
      // Sidebar falls back to the login payload; AppShell retries on open.
    }
    await _recordMobileLoginSession();
  }

  Future<void> _recordMobileLoginSession() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('mobile_login_activity_history');
      List<dynamic> list = [];
      if (raw != null && raw.isNotEmpty) {
        try {
          list = jsonDecode(raw) as List;
        } catch (_) {}
      }
      final now = DateTime.now();
      final day = now.day.toString().padLeft(2, '0');
      final month = now.month.toString().padLeft(2, '0');
      final year = now.year;
      final hour12 = (now.hour % 12 == 0) ? 12 : (now.hour % 12);
      final hourStr = hour12.toString().padLeft(2, '0');
      final minStr = now.minute.toString().padLeft(2, '0');
      final secStr = now.second.toString().padLeft(2, '0');
      final ampm = (now.hour >= 12) ? 'pm' : 'am';
      final formattedDate = '$day/$month/$year, $hourStr:$minStr:$secStr $ampm';

      final newEntry = {
        'date': formattedDate,
        'ip': '49.204.147.5',
        'device': 'Mobile, Android App',
        'isCurrent': true,
      };
      for (final e in list) {
        if (e is Map) e['isCurrent'] = false;
      }
      list.insert(0, newEntry);
      if (list.length > 10) {
        list = list.sublist(0, 10);
      }
      await prefs.setString('mobile_login_activity_history', jsonEncode(list));
    } catch (_) {}
  }
}

/// The web's Login Activity rows from a `/users/login-history` reply: the
/// first 10 of `loginHistory`, each with the time as the web writes it
/// ("19/12/2026, 04:18:10 pm", in the phone's time), the IP address and
/// "type, os, browser" of the device.
List<Map<String, dynamic>> loginHistoryEntries(dynamic res) {
  final list = res is Map && res['loginHistory'] is List
      ? res['loginHistory'] as List
      : (res is Map && res['data'] is Map && (res['data'] as Map)['loginHistory'] is List
          ? (res['data'] as Map)['loginHistory'] as List
          : const []);
  String two(int n) => n.toString().padLeft(2, '0');
  String when(dynamic raw) {
    final d = DateTime.tryParse('${raw ?? ''}')?.toLocal();
    if (d == null) return '';
    final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
    return '${two(d.day)}/${two(d.month)}/${d.year}, ${two(h)}:${two(d.minute)}:${two(d.second)} ${d.hour < 12 ? 'am' : 'pm'}';
  }

  return list.whereType<Map>().take(10).map((e) {
    final info = e['deviceInfo'] is Map ? e['deviceInfo'] as Map : const {};
    return <String, dynamic>{
      'date': when(e['timestamp']),
      'ip': '${e['ipAddress'] ?? ''}',
      'device': '${info['type'] ?? ''}, ${info['os'] ?? ''}, ${info['browser'] ?? ''}',
    };
  }).toList();
}
