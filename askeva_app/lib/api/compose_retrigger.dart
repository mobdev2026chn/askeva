/// Reports › Trigger hands Compose Message the contacts to send to again,
/// as my.askeva.io does (POST /users/triggerStatus, then /compose with the
/// reply as router state).
class ComposeRetrigger {
  const ComposeRetrigger({
    required this.type,
    required this.prevCampaignId,
    required this.numbers,
    this.groups,
    this.csv,
    this.attributesMap,
  });

  /// The trigger options, in the web's menu order: (value sent, label).
  static const options = [
    ('duplicate', 'Duplicate'),
    ('read', 'Read'),
    ('delivered', 'Delivered'),
    ('replied', 'Replied'),
    ('failed', 'Failed'),
  ];

  /// duplicate / read / delivered / replied / failed.
  final String type;

  /// The campaign being triggered again.
  final String prevCampaignId;

  /// The numbers the reply lists (`data[].data.to`).
  final List<String> numbers;

  /// The reply's `groups`, when it sends one (the group send uses them in
  /// place of [numbers]).
  final List<String>? groups;

  /// The reply's `csv` file, when it sends one (then it's a CSV send).
  final String? csv;

  /// The reply's `attributesMap`, when it sends one.
  final Map<String, dynamic>? attributesMap;

  String get label => options.firstWhere((o) => o.$1 == type, orElse: () => (type, type)).$2;

  /// The `retrigger` object of the send request.
  Map<String, dynamic> get payload => {'flag': true, 'type': type, 'prevCampaignId': prevCampaignId};

  /// Reads POST /users/triggerStatus's reply. [value] and [campaignId] are
  /// what was sent; the reply's `requestPayload` wins when it has them.
  factory ComposeRetrigger.fromResponse(dynamic res, {required String value, required String campaignId}) {
    final m = res is Map ? res : const {};
    final numbers = <String>[];
    final data = m['data'];
    if (data is List) {
      for (final r in data) {
        final inner = r is Map ? r['data'] : null;
        final to = inner is Map ? (inner['to'] ?? '').toString().trim() : '';
        if (to.isNotEmpty) numbers.add(to);
      }
    }
    final req = m['requestPayload'] is Map ? m['requestPayload'] as Map : const {};
    String str(dynamic v, String fallback) {
      final s = (v ?? '').toString().trim();
      return s.isEmpty ? fallback : s;
    }

    final groups = m['groups'];
    final csv = (m['csv'] ?? '').toString().trim();
    final attrs = m['attributesMap'];
    return ComposeRetrigger(
      type: str(req['value'], value),
      prevCampaignId: str(req['item'], campaignId),
      numbers: numbers,
      groups: groups is List ? [for (final g in groups) g.toString()] : null,
      csv: csv.isEmpty || csv == 'null' ? null : csv,
      attributesMap: attrs is Map ? attrs.cast<String, dynamic>() : null,
    );
  }

  /// my.askeva.io's Trigger button is off for chat / notification / API-send
  /// campaigns ("This can't be re-triggered").
  static bool canRetrigger(String campaignId) {
    final id = campaignId.toLowerCase();
    return !(id.contains('chat') || id.contains('notify') || id.contains('send'));
  }

  /// Templates with {{variables}} aren't offered for a re-trigger (the web
  /// hides them from the picker).
  static bool templateAllowed(String message) => !RegExp(r'\{\{\s*\w+\s*\}\}').hasMatch(message);
}
