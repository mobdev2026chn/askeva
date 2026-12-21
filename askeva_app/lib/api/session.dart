import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'profile_photo_cache.dart' show profilePhotoUrlOf;

/// Holds the authenticated session (token + user identity) and persists it.
/// A single instance is created in main() and shared via [SessionScope].
class Session extends ChangeNotifier {
  String? token;
  String? roomId; // company room / tenant id used by chat + socket
  String? userId;
  String? username;
  String? email;
  String? role;
  Map<String, dynamic>? profile;

  /// This user's profile photo link from their last session on this phone.
  /// Kept through logout (per user), so the photo can show the moment they
  /// log in again, before the profile has loaded.
  String? rememberedPhotoUrl;

  /// `data` of GET /v1/users/userrole — { role, permissions, agentType,
  /// crmAccess } — which decides the sidebar modules and sub-menus.
  Map<String, dynamic>? userRole;
  DateTime? loginAt;

  /// `expirationTime` (epoch seconds) of the current access token. It is
  /// short-lived (about 15 minutes); like the web app (my.askeva.io), an
  /// expired token is renewed with [refreshToken] rather than ending the
  /// session.
  DateTime? expiresAt;

  /// `refreshToken` from the login response — the web app posts it to
  /// /v1/users/refresh-token for a new access token when the old one expires.
  String? refreshToken;

  /// Signed in through the forgot-password OTP: a new password must be set
  /// before the app can be used (the web app's `isForgetPassword`).
  bool isForgetPassword = false;

  /// Signed in: a token that is still valid, or an expired one that the
  /// refresh token can renew.
  bool get isAuthenticated => token != null && token!.isNotEmpty && (!isSessionExpired || canRefresh);

  bool get isSessionExpired => expiresAt != null && DateTime.now().isAfter(expiresAt!);

  bool get canRefresh => refreshToken != null && refreshToken!.isNotEmpty;

  static const _kToken = 'auth_token';
  static const _kRoom = 'auth_room_id';
  static const _kUserId = 'auth_user_id';
  static const _kUser = 'auth_username';
  static const _kEmail = 'auth_email';
  static const _kRole = 'auth_role';
  static const _kProfile = 'auth_profile_json';
  static const _kPhotoPrefix = 'profile_photo_url:';

  String? get _photoPrefKey {
    final who = (email ?? userId ?? username ?? '').trim().toLowerCase();
    return who.isEmpty ? null : '$_kPhotoPrefix$who';
  }
  static const _kUserRole = 'auth_user_role_json';
  static const _kLoginAt = 'auth_login_at';
  static const _kExpiresAt = 'auth_expires_at';
  static const _kRefreshToken = 'auth_refresh_token';
  static const _kForgetPassword = 'auth_is_forget_password';

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    token = p.getString(_kToken);
    roomId = p.getString(_kRoom);
    userId = p.getString(_kUserId);
    username = p.getString(_kUser);
    email = p.getString(_kEmail);
    role = p.getString(_kRole);
    final rawLoginAt = p.getInt(_kLoginAt);
    loginAt = rawLoginAt != null ? DateTime.fromMillisecondsSinceEpoch(rawLoginAt) : null;
    final rawExpiresAt = p.getInt(_kExpiresAt);
    expiresAt = rawExpiresAt != null ? DateTime.fromMillisecondsSinceEpoch(rawExpiresAt) : null;
    refreshToken = p.getString(_kRefreshToken);
    isForgetPassword = p.getBool(_kForgetPassword) ?? false;
    final rawProf = p.getString(_kProfile);
    if (rawProf != null && rawProf.isNotEmpty) {
      try {
        profile = (jsonDecode(rawProf) as Map).cast<String, dynamic>();
      } catch (_) {}
    }
    final photoKey = _photoPrefKey;
    rememberedPhotoUrl = photoKey == null ? null : p.getString(photoKey);
    final rawRole = p.getString(_kUserRole);
    if (rawRole != null && rawRole.isNotEmpty) {
      try {
        userRole = (jsonDecode(rawRole) as Map).cast<String, dynamic>();
      } catch (_) {}
    }
    if (isSessionExpired && !canRefresh) {
      await clear();
      return;
    }
    notifyListeners();
  }

  Future<void> save({
    required String token,
    String? roomId,
    String? userId,
    String? username,
    String? email,
    String? role,
    DateTime? expiresAt,
    String? refreshToken,
  }) async {
    this.token = token;
    this.roomId = roomId;
    this.userId = userId;
    this.username = username;
    this.email = email;
    this.role = role;
    this.expiresAt = expiresAt;
    this.refreshToken = refreshToken;
    userRole = null; // a fresh login re-fetches its own role
    loginAt = DateTime.now();

    final p = await SharedPreferences.getInstance();
    await p.setString(_kToken, token);
    await p.remove(_kUserRole);
    await p.setInt(_kLoginAt, loginAt!.millisecondsSinceEpoch);
    if (expiresAt != null) {
      await p.setInt(_kExpiresAt, expiresAt.millisecondsSinceEpoch);
    } else {
      await p.remove(_kExpiresAt);
    }
    if (refreshToken != null && refreshToken.isNotEmpty) {
      await p.setString(_kRefreshToken, refreshToken);
    } else {
      await p.remove(_kRefreshToken);
    }
    if (roomId != null && roomId.isNotEmpty) {
      await p.setString(_kRoom, roomId);
    } else {
      await p.remove(_kRoom);
    }

    if (userId != null && userId.isNotEmpty) {
      await p.setString(_kUserId, userId);
    } else {
      await p.remove(_kUserId);
    }

    if (username != null && username.isNotEmpty) {
      await p.setString(_kUser, username);
    } else {
      await p.remove(_kUser);
    }

    if (email != null && email.isNotEmpty) {
      await p.setString(_kEmail, email);
    } else {
      await p.remove(_kEmail);
    }

    if (role != null && role.isNotEmpty) {
      await p.setString(_kRole, role);
    } else {
      await p.remove(_kRole);
    }
    final photoKey = _photoPrefKey;
    rememberedPhotoUrl = photoKey == null ? null : p.getString(photoKey);
    notifyListeners();
  }

  /// Stores the access token from /v1/users/refresh-token, keeping the rest
  /// of the session (the web app's `{...loginData, token, expirationTime}`).
  Future<void> updateToken(String newToken, DateTime? newExpiresAt) async {
    token = newToken;
    expiresAt = newExpiresAt;
    final p = await SharedPreferences.getInstance();
    await p.setString(_kToken, newToken);
    if (newExpiresAt != null) {
      await p.setInt(_kExpiresAt, newExpiresAt.millisecondsSinceEpoch);
    } else {
      await p.remove(_kExpiresAt);
    }
  }

  void setProfile(Map<String, dynamic> p) {
    profile = {
      ...?profile,
      ...p,
    };
    if (profile != null) {
      SharedPreferences.getInstance().then((pref) {
        pref.setString(_kProfile, jsonEncode(profile));
      });
    }
    // Remember this user's photo for their next login; forget it when the
    // server says there's none.
    final photo = profilePhotoUrlOf(profile);
    final reported = p.containsKey('profile_picture_url') || p.containsKey('whatsAppDisplayImage');
    if (photo != null || reported) {
      rememberedPhotoUrl = photo;
      final photoKey = _photoPrefKey;
      if (photoKey != null) {
        SharedPreferences.getInstance().then((pref) {
          if (photo != null) {
            pref.setString(photoKey, photo);
          } else {
            pref.remove(photoKey);
          }
        });
      }
    }
    notifyListeners();
  }

  Future<void> setForgetPassword(bool value) async {
    isForgetPassword = value;
    final p = await SharedPreferences.getInstance();
    await p.setBool(_kForgetPassword, value);
    notifyListeners();
  }

  void setUserRole(Map<String, dynamic> data) {
    userRole = data;
    SharedPreferences.getInstance().then((pref) {
      pref.setString(_kUserRole, jsonEncode(data));
    });
    notifyListeners();
  }

  /// Returns the lowercase name of the current subscription plan (e.g. 'standard', 'enterprises', 'ecommerce').
  String get planName {
    final p = profile ?? {};
    final planObj = p['plan'];
    if (planObj is Map) {
      final name = planObj['name']?.toString();
      if (name != null && name.isNotEmpty) return name.toLowerCase().trim();
    }
    final directName = (p['planName'] ?? p['subscriptionPlan'] ?? p['plan_name'] ?? p['package'] ?? p['packageName'] ?? role ?? '').toString();
    return directName.toLowerCase().trim();
  }

  /// Returns the lowercase validity of the current subscription plan (e.g. 'unlimited', '3month', '6month', '12month').
  String get planValidity {
    final p = profile ?? {};
    final planObj = p['plan'];
    if (planObj is Map) {
      final validity = planObj['validity']?.toString();
      if (validity != null && validity.isNotEmpty) return validity.toLowerCase().trim();
    }
    return (p['validity'] ?? p['planValidity'] ?? '').toString().toLowerCase().trim();
  }

  /// Returns true if the user's active subscription plan is the Standard Plan.
  bool get isStandardPlan {
    final pName = planName;
    if (pName.isEmpty) return false;
    // Standard plan names: 'standard', 'standard plan', 'basic'
    // Exclude enterprise, enterprises, ecommerce, professional
    if (pName.contains('enterprise') || pName.contains('ecommerce') || pName.contains('professional') || pName.contains('pro')) {
      return false;
    }
    return pName == 'standard' || pName.contains('standard') || pName == 'basic';
  }

  /// Returns true if the user's active subscription plan is Enterprises.
  bool get isEnterprisesPlan {
    final pName = planName;
    if (pName.isEmpty) return false;
    return pName == 'enterprises' || pName == 'enterprise' || pName.contains('enterprise');
  }

  /// Module access gating, matching app.askeva.net's sidebar disable logic
  /// exactly (`mainUserPlan.name`/`plan.name` checks, confirmed via the live
  /// web bundle): free/standard block Whatsapp Flows, Payments, Catalog,
  /// Integration (+ Chatbot Builder for free); enterprises blocks only
  /// Payments and Catalog. Schedule Campaign (Compose Message) is likewise
  /// standard-only — it's a listed Workflow Standards feature with
  /// `standard:false, enterprises:true`.
  bool get isPaymentsBlocked => isStandardPlan || isEnterprisesPlan;
  bool get isCatalogBlocked => isStandardPlan || isEnterprisesPlan;
  bool get isWhatsappFlowsBlocked => isStandardPlan;
  bool get isScheduleCampaignBlocked => isStandardPlan;

  /// Returns true if the user's active plan is Ecommerce Unlimited.
  /// An Ecommerce plan on a finite term (monthly/quarterly/half-yearly) is
  /// NOT unlimited — only `validity == 'unlimited'` (or the plan name
  /// itself saying "unlimited") counts.
  bool get isEcommerceUnlimited {
    final pName = planName;
    final val = planValidity;
    final isEcommerce = pName.contains('ecommerce');
    final isUnlimited = val == 'unlimited' || pName.contains('unlimited');
    return isEcommerce && isUnlimited;
  }

  /// Returns true if the user's plan is below Ecommerce Unlimited.
  /// Any plan that is not Ecommerce + Unlimited validity is below Ecommerce Unlimited.
  bool get isBelowEcommerceUnlimited {
    return !isEcommerceUnlimited;
  }

  Future<void> clear() async {
    token = roomId = userId = username = email = role = null;
    profile = null;
    rememberedPhotoUrl = null; // the saved link stays, for this user's next login
    userRole = null;
    loginAt = null;
    expiresAt = null;
    refreshToken = null;
    isForgetPassword = false;
    final p = await SharedPreferences.getInstance();
    await p.remove(_kToken);
    await p.remove(_kExpiresAt);
    await p.remove(_kRefreshToken);
    await p.remove(_kForgetPassword);
    await p.remove(_kUserRole);
    await p.remove(_kRoom);
    await p.remove(_kUserId);
    await p.remove(_kUser);
    await p.remove(_kEmail);
    await p.remove(_kRole);
    await p.remove(_kProfile);
    await p.remove(_kLoginAt);
    notifyListeners();
  }
}
