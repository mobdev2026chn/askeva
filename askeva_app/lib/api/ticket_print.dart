import 'dart:convert';
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

// Print Ticket, as the web prints it: "Ticket Details - {id}" and the same
// fields, in the same order.

String _date(dynamic v) {
  if (v == null || v.toString().trim().isEmpty) return '-';
  final d = DateTime.tryParse(v.toString());
  if (d == null) return v.toString();
  final l = d.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  final h = l.hour % 12 == 0 ? 12 : l.hour % 12;
  return '${l.day}/${l.month}/${l.year}, $h:${two(l.minute)}:${two(l.second)} ${l.hour < 12 ? 'am' : 'pm'}';
}

String _text(dynamic v) => v == null || v.toString().trim().isEmpty ? '-' : v.toString();

/// The web's printed fields (label, value) for a ticket from the server.
List<(String, String)> ticketPrintFields(Map<String, dynamic> t) {
  final sla = t['slaTracking'] is Map ? (t['slaTracking'] as Map) : const {};
  final res = sla['resolutionTime'];
  return [
    ('Ticket ID', _text(t['ticketId'])),
    ('Customer Name', _text(t['customerName'])),
    ('Mobile Number', _text(t['mobileNumber'])),
    ('Department', _text(t['department_field'])),
    ('Assigned To', _text(t['assignedTo'])),
    ('Priority', _text(t['priority'])),
    ('Status', _text(t['status'])),
    ('Source', _text(t['source'])),
    ('Description', _text(t['description'])),
    ('Created Date', _date(t['createdDate'] ?? t['createdAt'])),
    ('Due Date', _date(t['dueDate'])),
    ('Completed Date', _date(t['completedDate'])),
    ('SLA Policy', _text(sla['slaPolicyName'])),
    ('SLA Resolution Time', res == null ? '-' : '$res ${sla['resolutionTimeUnit'] ?? ''}'.trim()),
    ('SLA Breached', sla['slaBreached'] == true ? 'Yes' : 'No'),
    ('SLA Total Active Time', '${sla['totalActiveTime'] ?? 0} seconds'),
    ('SLA Total Paused Time', '${sla['totalPausedTime'] ?? 0} seconds'),
  ];
}

/// The printable page (A4 PDF).
Future<Uint8List> ticketPrintPdf(Map<String, dynamic> t) {
  final doc = pw.Document();
  doc.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.all(28),
    build: (_) => [
      pw.Container(
        padding: const pw.EdgeInsets.only(bottom: 10),
        margin: const pw.EdgeInsets.only(bottom: 20),
        decoration: const pw.BoxDecoration(border: pw.Border(bottom: pw.BorderSide(width: 2))),
        child: pw.Text('Ticket Details - ${_text(t['ticketId'])}', style: pw.TextStyle(fontSize: 22, fontWeight: pw.FontWeight.bold)),
      ),
      for (final (label, value) in ticketPrintFields(t))
        pw.Padding(
          padding: const pw.EdgeInsets.only(bottom: 10),
          child: pw.RichText(
            text: pw.TextSpan(children: [
              pw.TextSpan(text: '$label: ', style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
              pw.TextSpan(text: value),
            ]),
          ),
        ),
    ],
  ));
  return doc.save();
}

// ── Download Logs ───────────────────────────────────────────────────────────

String _pad(String s, int n) => s.length >= n ? s : s + ' ' * (n - s.length);

String _actionLabel(String a) => a
    .split('_')
    .where((w) => w.isNotEmpty)
    .map((w) => w[0].toUpperCase() + w.substring(1).toLowerCase())
    .join(' ');

String _logTime(dynamic v) {
  final d = DateTime.tryParse('${v ?? ''}');
  if (d == null) return '${v ?? 'N/A'}';
  final l = d.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  final h = l.hour % 12 == 0 ? 12 : l.hour % 12;
  return '${l.month}/${l.day}/${l.year}, $h:${two(l.minute)}:${two(l.second)} ${l.hour < 12 ? 'AM' : 'PM'}';
}

/// The web's activity-log download (a .txt file): the ticket's header, then
/// each log oldest first, with the details of status changes, property
/// changes, notes, templates, replies and SLA breaches.
String ticketActivityLogText(Map<String, dynamic> ticket, List<Map<String, dynamic>> logs) {
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final created = DateTime.tryParse('${ticket['createdDate'] ?? ticket['createdAt'] ?? ''}')?.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  final b = StringBuffer()
    ..writeln('Ticket ID: ${ticket['ticketId'] ?? ''}')
    ..writeln('Subject: ${(ticket['subject'] ?? '').toString().isEmpty ? 'N/A' : ticket['subject']}')
    ..writeln('Customer: ${ticket['customerName'] ?? ''}')
    ..writeln('Status: ${ticket['status'] ?? ''}')
    ..writeln('Created: ${created == null ? 'Invalid date' : '${months[created.month - 1]} ${two(created.day)}, ${created.year} ${two(created.hour)}:${two(created.minute)}'}')
    ..writeln()
    ..writeln('=' * 80)
    ..writeln('ACTIVITY LOGS')
    ..writeln('=' * 80);
  if (logs.isEmpty) {
    b.writeln('No activity logs found for this ticket.');
    return b.toString();
  }
  final line = '\u2500' * 80;
  var n = 0;
  for (final l in logs.reversed) {
    n++;
    final action = '${l['action'] ?? ''}';
    final d = l['details'] is Map ? (l['details'] as Map).cast<String, dynamic>() : null;
    b
      ..writeln('-' * 80)
      ..writeln('Log #$n')
      ..writeln('Action: ${_actionLabel(action)}')
      ..writeln('User: ${l['user'] ?? ''}')
      ..writeln('Time: ${_logTime(l['timestamp'] ?? l['createdAt'])}')
      ..writeln('-' * 40);
    String v(dynamic x) => x == null || '$x'.isEmpty ? 'N/A' : '$x';
    if (action == 'STATUS_CHANGED' && d != null) {
      b
        ..writeln()
        ..writeln('STATUS CHANGE DETAILS:')
        ..writeln(line)
        ..writeln('| ${_pad('Field', 20)} | ${_pad('Previous Value', 20)} | ${_pad('New Value', 20)} | ${_pad('Reason', 10)} |')
        ..writeln(line)
        ..writeln('| ${_pad('Status', 20)} | ${_pad(v(d['previousStatus']), 20)} | ${_pad(v(d['newStatus']), 20)} | ${_pad(d['reason'] == null || '${d['reason']}'.isEmpty ? 'No reason' : '${d['reason']}', 10)} |')
        ..writeln(line);
    } else if (action == 'PROPERTIES_UPDATED' && d?['previousProperties'] is Map) {
      final prev = (d!['previousProperties'] as Map);
      final next = d['newProperties'] is Map ? d['newProperties'] as Map : const {};
      b
        ..writeln()
        ..writeln('PROPERTY CHANGES:')
        ..writeln(line)
        ..writeln('| ${_pad('Field', 25)} | ${_pad('Previous Value', 25)} | ${_pad('New Value', 25)} |')
        ..writeln(line);
      for (final k in prev.keys) {
        final key = '$k';
        final name = key.isEmpty ? key : key[0].toUpperCase() + key.substring(1);
        b.writeln('| ${_pad(name, 25)} | ${_pad(v(prev[k]), 25)} | ${_pad(v(next[k]), 25)} |');
      }
      b.writeln(line);
    } else if (action == 'NOTE_ADDED' && d != null) {
      b
        ..writeln()
        ..writeln('NOTE DETAILS:')
        ..writeln('  Note ID: ${v(d['noteId'])}');
      if (d['noteContent'] != null && '${d['noteContent']}'.isNotEmpty) b.writeln('  Content: ${d['noteContent']}');
      if (d['hasVideoNote'] == true) b.writeln('  Includes Video Note: Yes');
    } else if ((action == 'TEMPLATE_SENT' || action == 'TEMPLATE_DELETED') && d != null) {
      b
        ..writeln()
        ..writeln('TEMPLATE DETAILS:')
        ..writeln('  Template Name: ${v(d['templateName'])}')
        ..writeln('  Mobile Number: ${v(d['mobileNumber'])}')
        ..writeln('  Status: ${v(d['status'])}');
      if (action == 'TEMPLATE_DELETED') b.writeln('  Action: Template Deleted');
    } else if ((action == 'REPLY_ADDED' || action == 'EMAIL_REPLY_SENT') && d != null) {
      b
        ..writeln()
        ..writeln('REPLY DETAILS:')
        ..writeln('  Type: ${action == 'EMAIL_REPLY_SENT' ? 'Email Reply' : 'Internal Reply'}');
      if (d['to'] != null) b.writeln('  To: ${d['to']}');
      if (d['subject'] != null) b.writeln('  Subject: ${d['subject']}');
      final c = '${d['content'] ?? ''}';
      if (c.isNotEmpty) b.writeln('  Content Preview: ${c.length > 100 ? '${c.substring(0, 100)}...' : c}');
      if (d['hasVideoNote'] == true) b.writeln('  Includes Video Note: Yes');
    } else if (action == 'SLA_BREACHED' && d != null) {
      b
        ..writeln()
        ..writeln('\u26A0\uFE0F SLA BREACH DETAILS:')
        ..writeln('  Policy: ${v(d['slaPolicy'])}')
        ..writeln('  Target Resolution Time: ${v(d['targetResolutionTime'])}')
        ..writeln('  Priority: ${v(d['priority'])}')
        ..writeln('  Department: ${v(d['department'])}')
        ..writeln('  Total Paused Time: ${v(d['totalPausedTime'])}');
      if (d['createdAt'] != null) b.writeln('  Created: ${_logTime(d['createdAt'])}');
    } else if (d != null) {
      b
        ..writeln()
        ..writeln('DETAILS:');
      d.forEach((k, x) => b.writeln('  $k: ${x is Map || x is List ? jsonEncode(x) : v(x)}'));
    }
    b.writeln();
  }
  return b.toString();
}

/// `{ticketId}_activity_logs_YYYY-MM-DD_HH-mm.txt`, as the web names it.
String ticketActivityLogFileName(String ticketId, DateTime now) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${ticketId}_activity_logs_${now.year}-${two(now.month)}-${two(now.day)}_${two(now.hour)}-${two(now.minute)}.txt';
}
