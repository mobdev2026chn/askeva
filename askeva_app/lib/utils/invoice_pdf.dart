import 'dart:convert';
import 'dart:typed_data';

/// Asset path of the wallet-recharge invoice template, the same PDF
/// my.askeva.io fills in on Profile › Transactions.
const String kWalletInvoiceTemplateAsset = 'assets/docs/wallet_invoice_template.pdf';

/// One line of text to draw on a PDF page, in points from the page's
/// bottom-left corner (the coordinates pdf-lib uses on the web).
class PdfTextLine {
  const PdfTextLine(this.text, this.x, this.y, this.size);
  final String text;
  final double x;
  final double y;
  final double size;
}

/// The invoice number the web prints and names the file after: "AE" plus the
/// transaction's invoice_id. Ids that already start with AE keep a single AE.
String walletInvoiceNumber(String invoiceId) {
  final id = invoiceId.trim();
  return id.toUpperCase().startsWith('AE') ? id : 'AE$id';
}

/// `Invoice-AE<id>.pdf`, the web's download name.
String walletInvoiceFileName(String invoiceId) => 'Invoice-${walletInvoiceNumber(invoiceId)}.pdf';

/// Fills the invoice template for one wallet transaction exactly as the web
/// does: the same fields, formats, font (Times Roman) and positions.
/// [account] is the /userattr data (username, Address, Zip).
Uint8List buildWalletInvoicePdf({
  required Uint8List template,
  required String invoiceId,
  required Map<String, dynamic> txn,
  Map<String, dynamic>? account,
}) {
  final lines = walletInvoiceLines(invoiceId: invoiceId, txn: txn, account: account);
  return stampPdfText(template, lines);
}

/// The text the web draws on the invoice for [txn], with its positions.
List<PdfTextLine> walletInvoiceLines({
  required String invoiceId,
  required Map<String, dynamic> txn,
  Map<String, dynamic>? account,
}) {
  final recharge = _toDouble(txn['addedAmount']).toStringAsFixed(2);
  final total = _orZero(txn['totalAmountPaid']);
  final gst = _toDouble(txn['gstAmount']).toStringAsFixed(2);
  final gateway = _orZero(txn['paymentGateway']);
  final date = _ddMmYyyy(txn['createdAt']);
  String field(String key) {
    final v = account?[key];
    final s = v == null ? '' : v.toString();
    return s.isEmpty ? 'N/A' : s;
  }

  return [
    PdfTextLine('Invoice:${walletInvoiceNumber(invoiceId)}', 362.13, 670, 13),
    PdfTextLine('Date:$date', 361.86, 699.1, 13),
    PdfTextLine(recharge, 436.01, 417.96, 14),
    PdfTextLine(gateway, 436.01, 376.18, 14),
    PdfTextLine(total, 436.01, 355.06, 14),
    PdfTextLine(gst, 436.01, 397.08, 14),
    // "To," block: name, address, PIN, 14 pt apart.
    PdfTextLine(field('username'), 100.024, 584.33, 13),
    PdfTextLine(field('Address'), 100.024, 570.33, 13),
    PdfTextLine(field('Zip'), 100.024, 556.33, 13),
  ];
}

double _toDouble(dynamic v) {
  if (v is num) return v.isNaN ? 0 : v.toDouble();
  return double.tryParse('${v ?? ''}'.trim()) ?? 0;
}

/// JavaScript's `${v || 0}`: falsy values print 0; whole numbers print
/// without a decimal point.
String _orZero(dynamic v) {
  if (v == null || v == false || v == 0 || (v is String && v.isEmpty)) return '0';
  if (v is double) {
    if (v.isNaN) return '0';
    if (v == v.truncateToDouble() && v.abs() < 1e15) return v.toInt().toString();
  }
  return v.toString();
}

/// dayjs(createdAt).format("DD-MM-YYYY") in local time, or "N/A".
String _ddMmYyyy(dynamic raw) {
  DateTime? d;
  if (raw is num) {
    d = DateTime.fromMillisecondsSinceEpoch(raw.toInt());
  } else if (raw != null && raw.toString().trim().isNotEmpty) {
    d = DateTime.tryParse(raw.toString().trim());
  }
  if (d == null) return 'N/A';
  d = d.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(d.day)}-${two(d.month)}-${d.year}';
}

/// Draws [lines] in Times Roman on the first page of [template] by appending
/// an incremental update (a font, a content stream with the text, and a new
/// version of the page that draws the old content and then the text). The
/// template's own bytes are kept untouched. Expects a PDF with a classic
/// xref table and the page's resources written inline, like the invoice
/// template.
Uint8List stampPdfText(Uint8List template, List<PdfTextLine> lines) {
  final src = latin1.decode(template);

  final page = RegExp(r'(\d+)\s+(\d+)\s+obj\s*<<\s*/Type\s*/Page(?![A-Za-z])').firstMatch(src);
  if (page == null) throw const FormatException('PDF template: no page object');
  final pageNum = page.group(1)!;
  final pageGen = int.parse(page.group(2)!);
  final dictStart = src.indexOf('<<', page.start);
  var dict = src.substring(dictStart, _dictEnd(src, dictStart));

  final trailerAt = src.lastIndexOf('trailer');
  if (trailerAt < 0) throw const FormatException('PDF template: no trailer');
  final trailer = src.substring(trailerAt);
  final size = int.parse(RegExp(r'/Size\s+(\d+)').firstMatch(trailer)!.group(1)!);
  final root = RegExp(r'/Root\s+(\d+\s+\d+\s+R)').firstMatch(trailer)!.group(1)!;
  final info = RegExp(r'/Info\s+(\d+\s+\d+\s+R)').firstMatch(trailer)?.group(1);
  final id = RegExp(r'/ID\s*\[[^\]]*\]').firstMatch(trailer)?.group(0);
  final prev = RegExp(r'startxref\s+(\d+)').allMatches(src).last.group(1)!;

  final fontObj = size, openObj = size + 1, textObj = size + 2;

  // Page: draw the original content inside q/Q, then the new text.
  final contents = RegExp(r'/Contents\s*(\[[^\]]*\]|\d+\s+\d+\s+R)').firstMatch(dict);
  if (contents == null) throw const FormatException('PDF template: page has no content');
  var original = contents.group(1)!;
  if (original.startsWith('[')) original = original.substring(1, original.length - 1).trim();
  dict = dict.replaceRange(contents.start, contents.end, '/Contents [$openObj 0 R $original $textObj 0 R]');

  final fonts = RegExp(r'/Font\s*<<').firstMatch(dict);
  final resources = RegExp(r'/Resources\s*<<').firstMatch(dict);
  if (fonts != null) {
    dict = dict.replaceRange(fonts.end, fonts.end, ' /FEva $fontObj 0 R');
  } else if (resources != null) {
    dict = dict.replaceRange(resources.end, resources.end, ' /Font << /FEva $fontObj 0 R >>');
  } else {
    throw const FormatException('PDF template: page resources are not inline');
  }

  final text = StringBuffer('Q\nq\n');
  for (final l in lines) {
    text
      ..write('BT\n0 0 0 rg\n/FEva ${_n(l.size)} Tf\n')
      ..write('1 0 0 1 ${_n(l.x)} ${_n(l.y)} Tm\n')
      ..write('${_winAnsiHex(l.text)} Tj\nET\n');
  }
  text.write('Q');

  final lead = template.isNotEmpty && template.last != 0x0A && template.last != 0x0D ? '\n' : '';
  final out = StringBuffer(lead);
  final offsets = <int, int>{};
  void obj(int num, int gen, String body) {
    offsets[num] = template.length + out.length;
    out.write('$num $gen obj\n$body\nendobj\n');
  }

  String stream(String body) => '<< /Length ${body.length} >>\nstream\n$body\nendstream';

  obj(int.parse(pageNum), pageGen, dict);
  obj(fontObj, 0, '<< /Type /Font /Subtype /Type1 /BaseFont /Times-Roman /Encoding /WinAnsiEncoding >>');
  obj(openObj, 0, stream('q'));
  obj(textObj, 0, stream(text.toString()));

  String entry(int offset, int gen) => '${offset.toString().padLeft(10, '0')} ${gen.toString().padLeft(5, '0')} n \n';
  final xrefAt = template.length + out.length;
  out
    ..write('xref\n0 1\n0000000000 65535 f \n')
    ..write('$pageNum 1\n${entry(offsets[int.parse(pageNum)]!, pageGen)}')
    ..write('$fontObj 3\n${entry(offsets[fontObj]!, 0)}${entry(offsets[openObj]!, 0)}${entry(offsets[textObj]!, 0)}')
    ..write('trailer\n<< /Size ${size + 3} /Root $root${info != null ? ' /Info $info' : ''} /Prev $prev${id != null ? ' $id' : ''} >>\n')
    ..write('startxref\n$xrefAt\n%%EOF\n');

  return (BytesBuilder(copy: false)
        ..add(template)
        ..add(latin1.encode(out.toString())))
      .takeBytes();
}

/// Index just past the `>>` that closes the dictionary opening at [start].
int _dictEnd(String s, int start) {
  var depth = 0;
  for (var i = start; i < s.length - 1; i++) {
    if (s[i] == '<' && s[i + 1] == '<') {
      depth++;
      i++;
    } else if (s[i] == '>' && s[i + 1] == '>') {
      depth--;
      i++;
      if (depth == 0) return i + 1;
    }
  }
  throw const FormatException('PDF template: unterminated dictionary');
}

String _n(double v) => v == v.truncateToDouble() ? v.toInt().toString() : v.toString();

/// [s] as a PDF hex string in WinAnsi (the encoding of the standard Times
/// font). Line breaks become spaces; characters the font cannot show
/// become '?'.
String _winAnsiHex(String s) {
  final b = StringBuffer('<');
  for (final r in s.runes) {
    final int code;
    if ((r >= 0x20 && r <= 0x7E) || (r >= 0xA0 && r <= 0xFF)) {
      code = r;
    } else if (r == 0x09 || r == 0x0A || r == 0x0D) {
      code = 0x20;
    } else {
      code = _winAnsiExtra[r] ?? 0x3F;
    }
    b.write(code.toRadixString(16).padLeft(2, '0').toUpperCase());
  }
  b.write('>');
  return b.toString();
}

const Map<int, int> _winAnsiExtra = {
  0x20AC: 0x80, 0x201A: 0x82, 0x0192: 0x83, 0x201E: 0x84, 0x2026: 0x85, //
  0x2020: 0x86, 0x2021: 0x87, 0x02C6: 0x88, 0x2030: 0x89, 0x0160: 0x8A,
  0x2039: 0x8B, 0x0152: 0x8C, 0x017D: 0x8E, 0x2018: 0x91, 0x2019: 0x92,
  0x201C: 0x93, 0x201D: 0x94, 0x2022: 0x95, 0x2013: 0x96, 0x2014: 0x97,
  0x02DC: 0x98, 0x2122: 0x99, 0x0161: 0x9A, 0x203A: 0x9B, 0x0153: 0x9C,
  0x017E: 0x9E, 0x0178: 0x9F,
};
