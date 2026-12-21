import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:askeva_app/utils/invoice_pdf.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final template = Uint8List.fromList(File(kWalletInvoiceTemplateAsset).readAsBytesSync());
  final txn = <String, dynamic>{
    'invoice_id': 'PW265036',
    'status': 'success',
    'addedAmount': '100',
    'gstAmount': 18,
    'paymentGateway': 2.36,
    'totalAmountPaid': 120.36,
    'createdAt': DateTime(2026, 9, 21, 15, 47).toUtc().toIso8601String(),
  };
  final account = <String, dynamic>{'username': 'Eshan', 'Address': '12 Main Road,\nMadurai', 'Zip': 625018};

  test('invoice number and file name follow the web (one AE prefix)', () {
    expect(walletInvoiceFileName('PW265036'), 'Invoice-AEPW265036.pdf');
    expect(walletInvoiceFileName('AEPW265036'), 'Invoice-AEPW265036.pdf');
  });

  test('fields are formatted like the web', () {
    final lines = walletInvoiceLines(invoiceId: 'PW265036', txn: txn, account: account).map((l) => l.text).toList();
    expect(lines, [
      'Invoice:AEPW265036',
      'Date:21-09-2026',
      '100.00', // parseFloat(addedAmount).toFixed(2)
      '2.36', // paymentGateway || 0
      '120.36', // totalAmountPaid || 0
      '18.00', // Number(gstAmount).toFixed(2)
      'Eshan',
      '12 Main Road,\nMadurai',
      '625018',
    ]);
    final empty = walletInvoiceLines(invoiceId: 'X1', txn: const {}, account: null).map((l) => l.text).toList();
    expect(empty, ['Invoice:AEX1', 'Date:N/A', '0.00', '0', '0', '0.00', 'N/A', 'N/A', 'N/A']);
  });

  test('stamped PDF keeps the template and has a valid incremental update', () {
    final out = buildWalletInvoicePdf(template: template, invoiceId: 'PW265036', txn: txn, account: account);
    expect(out.sublist(0, template.length), template);
    final s = latin1.decode(out);
    final tail = s.substring(template.length);

    // startxref points at the new xref table, and every entry in it points
    // at the object it names.
    final xrefAt = int.parse(RegExp(r'startxref\s+(\d+)\s+%%EOF\s*$').firstMatch(s)!.group(1)!);
    expect(s.startsWith('xref', xrefAt), isTrue);
    final table = s.substring(xrefAt, s.indexOf('trailer', xrefAt));
    var checked = 0;
    for (final sec in RegExp(r'(\d+) (\d+)\n((?:\d{10} \d{5} [nf] \n)+)').allMatches(table)) {
      var num = int.parse(sec.group(1)!);
      for (final e in RegExp(r'(\d{10}) (\d{5}) ([nf])').allMatches(sec.group(3)!)) {
        if (e.group(3) == 'n') {
          expect(s.startsWith('$num ${int.parse(e.group(2)!)} obj', int.parse(e.group(1)!)), isTrue, reason: 'object $num');
          checked++;
        }
        num++;
      }
    }
    expect(checked, 4); // page, font, two content streams
    expect(tail, contains('/Prev 299413'));
    expect(tail, contains('/Size 89'));
    expect(tail, contains('/BaseFont /Times-Roman'));
    expect(tail, matches(RegExp(r'/Font << /FEva 86 0 R\s+/F1 9 0 R\s+/F2 12 0 R\s+>>')));
    expect(tail, contains('/Contents [87 0 R 15 0 R 88 0 R]'));

    // Stream /Length matches the bytes between "stream\n" and "\nendstream".
    for (final m in RegExp(r'<< /Length (\d+) >>\nstream\n').allMatches(tail)) {
      final end = tail.indexOf('\nendstream', m.end);
      expect(end - m.end, int.parse(m.group(1)!));
    }

    // Text is drawn at the web's positions, WinAnsi hex, newline -> space.
    expect(tail, contains('1 0 0 1 362.13 670 Tm\n${_hex('Invoice:AEPW265036')} Tj'));
    expect(tail, contains('1 0 0 1 100.024 570.33 Tm\n${_hex('12 Main Road, Madurai')} Tj'));

    final dump = Platform.environment['INVOICE_PDF_OUT'];
    if (dump != null && dump.isNotEmpty) File(dump).writeAsBytesSync(out);
  });
}

String _hex(String s) => '<${latin1.encode(s).map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase()).join()}>';
