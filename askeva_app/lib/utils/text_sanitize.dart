/// Sanitizes a string by removing lone surrogates (malformed UTF-16).
/// Message/contact text from the API (chat previews, message bodies, label
/// and contact names) can contain invalid surrogate code units — e.g. from a
/// corrupted or truncated emoji — which crash Flutter's text renderer with
/// "string is not well-formed UTF-16". Any text sourced from the API and
/// passed to a Text/TextSpan should go through this first.
String safeText(String s) {
  final units = s.codeUnits;
  final result = <int>[];
  for (int i = 0; i < units.length; i++) {
    final u = units[i];
    if (u >= 0xD800 && u <= 0xDBFF) {
      // High surrogate — valid only when followed by a low surrogate.
      if (i + 1 < units.length && units[i + 1] >= 0xDC00 && units[i + 1] <= 0xDFFF) {
        result.add(u);
        result.add(units[i + 1]);
        i++; // consume the low surrogate too
      }
      // else: lone high surrogate — drop it.
    } else if (u >= 0xDC00 && u <= 0xDFFF) {
      // Lone low surrogate — drop it.
    } else {
      result.add(u);
    }
  }
  return String.fromCharCodes(result);
}
