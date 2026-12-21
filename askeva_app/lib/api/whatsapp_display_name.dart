/// Profile › WhatsApp Display Name, as my.askeva.io's Profile card: the name
/// customers see, its Meta review status, and any change waiting for review.
class WhatsAppDisplayName {
  final String displayName;
  final String nameStatus;

  /// Only accounts with their own Meta token can look up a pending change.
  final bool hasMetaToken;

  const WhatsAppDisplayName({this.displayName = '', this.nameStatus = '', this.hasMetaToken = false});

  /// GET /v1/users/profile/display-name → `{displayName, nameStatus, hasMetaToken}`.
  factory WhatsAppDisplayName.fromJson(dynamic json) {
    final m = _body(json);
    return WhatsAppDisplayName(
      displayName: (m['displayName'] ?? '').toString().trim(),
      nameStatus: (m['nameStatus'] ?? '').toString().trim(),
      hasMetaToken: m['hasMetaToken'] == true,
    );
  }

  /// The web's tooltip on the card title.
  static const info =
      'Usernames are a new way for customers to contact you without using your phone number. Your phone number will still appear on your profile.';

  /// The web greys out the edit button for this one account.
  static const lockedNumber = '919810765443';

  /// "AVAILABLE_WITHOUT_REVIEW" → "AVAILABLE WITHOUT REVIEW", as the web shows it.
  static String statusLabel(String status) => status.replaceAll('_', ' ').toUpperCase();

  /// The web's colours: green when approved, red when declined, otherwise
  /// (pending, in review, …) orange.
  static DisplayNameTone tone(String status) => switch (status.toUpperCase()) {
        'APPROVED' || 'VERIFIED' || 'AVAILABLE_WITHOUT_REVIEW' => DisplayNameTone.approved,
        'DECLINED' => DisplayNameTone.declined,
        _ => DisplayNameTone.pending,
      };
}

enum DisplayNameTone { approved, declined, pending }

/// GET /v1/users/profile/display-name/status → `{newDisplayName,
/// newNameStatus}`: the change sent to Meta, if any.
class DisplayNameRequest {
  final String newDisplayName;
  final String newNameStatus;
  const DisplayNameRequest({this.newDisplayName = '', this.newNameStatus = ''});

  factory DisplayNameRequest.fromJson(dynamic json) {
    final m = _body(json);
    return DisplayNameRequest(
      newDisplayName: (m['newDisplayName'] ?? '').toString().trim(),
      newNameStatus: (m['newNameStatus'] ?? '').toString().trim(),
    );
  }

  bool get isPending => newDisplayName.isNotEmpty;
}

/// The reply itself, or its `data` when the server wraps it.
Map<String, dynamic> _body(dynamic json) {
  if (json is! Map) return const {};
  final data = json['data'];
  if (data is Map && !json.containsKey('displayName') && !json.containsKey('newDisplayName')) {
    return data.cast<String, dynamic>();
  }
  return json.cast<String, dynamic>();
}
