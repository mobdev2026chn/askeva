/// Lead custom fields, matching my.askeva.io.
///
/// The web stores a custom field's value as a top-level key on the lead,
/// named by the field's `fieldKey` from GET /v1/lead-configuration
/// (`custom_field_<timestamp>`), and labels it with the field's `fieldName`.
library;

/// True for the `fieldKey` of a user-defined lead field.
bool isLeadCustomFieldKey(String fieldKey) => fieldKey.startsWith('custom_');

/// One filled-in custom field of a lead.
class LeadCustomFieldValue {
  final String key;
  final String name;
  final String value;
  const LeadCustomFieldValue({required this.key, required this.name, required this.value});
}

/// The custom fields the web's Lead Profile lists under "Custom Fields":
/// every configured `custom_` field, in configuration order, that has a
/// non-empty value on the lead.
List<LeadCustomFieldValue> leadCustomFieldValues(
  List<Map<String, dynamic>> leadFields,
  Map<String, dynamic>? lead,
) {
  if (lead == null) return const [];
  final out = <LeadCustomFieldValue>[];
  for (final f in leadFields) {
    final key = (f['fieldKey'] ?? '').toString();
    if (!isLeadCustomFieldKey(key)) continue;
    final value = _text(lead[key]);
    if (value.isEmpty) continue;
    final name = (f['fieldName'] ?? '').toString().trim();
    out.add(LeadCustomFieldValue(key: key, name: name.isEmpty ? key : name, value: value));
  }
  return out;
}

/// Displayable text for a stored value, empty when the web would treat it as
/// blank (null, false, 0 or an empty string).
String _text(dynamic v) {
  if (v == null || v == false) return '';
  if (v is num && v == 0) return '';
  if (v is List) return v.map(_text).where((s) => s.isNotEmpty).join(', ');
  return v.toString().trim();
}
