import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// Decorative line-art illustrations rendered in the bottom-right corner of
/// [GreenHeaderBar] (matching `.hdr > .hart` in `AskEVA-New-UI-Prototype.html`).
enum HeaderArtKind {
  dashboard,
  notifications,
  compose,
  chats,
  contacts,
  reports,
  flows,
  catalog,
  payments,
  leads,
  appointments,
  ticketing,
  settings,
  profile,
  standard;

  /// Infers the section illustration from a screen's header [title] when no
  /// explicit [HeaderArtKind] is passed.
  static HeaderArtKind fromTitle(String title) {
    final t = title.toLowerCase().trim();
    if (t.contains('dashboard')) return HeaderArtKind.dashboard;
    if (t.contains('notification config')) return HeaderArtKind.settings;
    if (t.contains('notification')) return HeaderArtKind.notifications;
    if (t.contains('compose')) return HeaderArtKind.compose;
    if (t.contains('chat') || t.contains('media') || t.contains('quick repl') || t.contains('video note')) {
      return HeaderArtKind.chats;
    }
    if (t.contains('contact')) return HeaderArtKind.contacts;
    if (t.contains('report')) return HeaderArtKind.reports;
    if (t.contains('flow')) return HeaderArtKind.flows;
    if (t.contains('catalog') || t.contains('order')) return HeaderArtKind.catalog;
    if (t.contains('payment') || t.contains('wallet') || t.contains('plan')) return HeaderArtKind.payments;
    if (t.contains('lead') || t.contains('company')) return HeaderArtKind.leads;
    if (t.contains('appointment')) return HeaderArtKind.appointments;
    if (t.contains('ticket') || t.contains('sla') || t.contains('department')) return HeaderArtKind.ticketing;
    if (t.contains('setting') || t.contains('business hour') || t.contains('webhook')) return HeaderArtKind.settings;
    if (t.contains('profile')) return HeaderArtKind.profile;
    return HeaderArtKind.standard;
  }
}

/// Diagonal 135-degree hairline stripes across the green header (`.hdr::before`).
class HeaderStripes extends StatelessWidget {
  const HeaderStripes({super.key});

  @override
  Widget build(BuildContext context) {
    return const IgnorePointer(
      child: CustomPaint(
        painter: _HeaderStripesPainter(),
      ),
    );
  }
}

class _HeaderStripesPainter extends CustomPainter {
  const _HeaderStripesPainter();

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    // Match CSS `repeating-linear-gradient(135deg, rgba(255,255,255,.055) 0 1px, transparent 1px 10px)`
    // with the left-to-right mask fade (`rgba(0,0,0,.35)` 20% -> `#000` 70%).
    const spacing = 10.0 * math.sqrt2; // 10px perpendicular spacing at 45°
    final shader = ui.Gradient.linear(
      Offset.zero,
      Offset(size.width, 0),
      const [
        Color(0x05FFFFFF),
        Color(0x05FFFFFF),
        Color(0x0FFFFFFF),
        Color(0x0FFFFFFF),
      ],
      const [0.0, 0.20, 0.70, 1.0],
    );
    final paint = Paint()
      ..shader = shader
      ..strokeWidth = 1.0
      ..style = PaintingStyle.stroke;

    for (double x = -size.height; x < size.width + size.height; x += spacing) {
      canvas.drawLine(Offset(x, size.height), Offset(x + size.height, 0), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _HeaderStripesPainter oldDelegate) => false;
}

/// Decorative watermark art positioned in the bottom-right corner of the
/// green header (`right: -14`, `bottom: -10`, `148x111`, `opacity: 0.22`),
/// matching `artIn` (0.8s entrance) and `artFloat` (7s -6px vertical float)
/// in `AskEVA-New-UI-Prototype.html`.
class HeaderWatermarkArt extends StatefulWidget {
  final HeaderArtKind kind;
  const HeaderWatermarkArt({super.key, required this.kind});

  @override
  State<HeaderWatermarkArt> createState() => _HeaderWatermarkArtState();
}

class _HeaderWatermarkArtState extends State<HeaderWatermarkArt> with TickerProviderStateMixin {
  late final AnimationController _inCtrl;
  late final CurvedAnimation _inCurve;
  late final AnimationController _floatCtrl;
  late final CurvedAnimation _floatCurve;

  @override
  void initState() {
    super.initState();
    _inCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 800),
    );
    _inCurve = CurvedAnimation(
      parent: _inCtrl,
      curve: const Cubic(0.2, 0.8, 0.2, 1.0),
    );

    _floatCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2400),
    );
    _floatCurve = CurvedAnimation(
      parent: _floatCtrl,
      curve: Curves.easeInOutSine,
    );

    _inCtrl.forward();
    _floatCtrl.repeat(reverse: true);
  }

  @override
  void didUpdateWidget(covariant HeaderWatermarkArt oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.kind != widget.kind) {
      _inCtrl.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _inCurve.dispose();
    _floatCurve.dispose();
    _inCtrl.dispose();
    _floatCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final disableAnims = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final art = SizedBox(
      width: 148,
      height: 111,
      child: CustomPaint(
        painter: _HeaderArtPainter(widget.kind),
      ),
    );

    if (disableAnims) {
      return IgnorePointer(
        child: Opacity(opacity: 0.22, child: art),
      );
    }

    return IgnorePointer(
      child: AnimatedBuilder(
        animation: Listenable.merge([_inCtrl, _floatCtrl]),
        builder: (context, child) {
          final tIn = _inCurve.value;
          final dx = 18.0 * (1.0 - tIn);
          final dy = 10.0 * (1.0 - tIn) - 8.0 * _floatCurve.value;
          final scale = 0.9 + 0.1 * tIn;
          return Opacity(
            opacity: (0.22 * tIn).clamp(0.0, 0.22),
            child: Transform.translate(
              offset: Offset(dx, dy),
              child: Transform.scale(
                scale: scale,
                child: child,
              ),
            ),
          );
        },
        child: art,
      ),
    );
  }
}

class _HeaderArtPainter extends CustomPainter {
  final HeaderArtKind kind;
  const _HeaderArtPainter(this.kind);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 160.0, size.height / 120.0);

    final stroke = Paint()
      ..color = Colors.white
      ..strokeWidth = 3.0
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;

    final f1 = Paint()
      ..color = Colors.white.withValues(alpha: 0.16)
      ..style = PaintingStyle.fill;

    final f2 = Paint()
      ..color = Colors.white.withValues(alpha: 0.32)
      ..style = PaintingStyle.fill;

    final f3 = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;

    final thick = Paint()
      ..color = Colors.white.withValues(alpha: 0.75)
      ..strokeWidth = 8.0
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;

    void fillStroke(Path p, Paint fill) {
      canvas.drawPath(p, fill);
      canvas.drawPath(p, stroke);
    }

    void rrect(double x, double y, double w, double h, double r, Paint? fill, {bool drawStroke = true}) {
      final rr = RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), Radius.circular(r));
      if (fill != null) canvas.drawRRect(rr, fill);
      if (drawStroke) canvas.drawRRect(rr, stroke);
    }

    void circle(double cx, double cy, double r, Paint? fill, {bool drawStroke = true}) {
      if (fill != null) canvas.drawCircle(Offset(cx, cy), r, fill);
      if (drawStroke) canvas.drawCircle(Offset(cx, cy), r, stroke);
    }

    void sparkle(double x, double y, double s) {
      final p = Path()
        ..moveTo(x, y - s)
        ..relativeLineTo(s * 0.3, s * 0.7)
        ..relativeLineTo(s * 0.7, s * 0.3)
        ..relativeLineTo(-s * 0.7, s * 0.3)
        ..relativeLineTo(-s * 0.3, s * 0.7)
        ..relativeLineTo(-s * 0.3, -s * 0.7)
        ..relativeLineTo(-s * 0.7, -s * 0.3)
        ..relativeLineTo(s * 0.7, -s * 0.3)
        ..close();
      canvas.drawPath(p, f3);
    }

    void dashedLine(Offset a, Offset b, double dash, double gap) {
      final dx = b.dx - a.dx;
      final dy = b.dy - a.dy;
      final dist = math.sqrt(dx * dx + dy * dy);
      if (dist == 0) return;
      final ux = dx / dist;
      final uy = dy / dist;
      var d = 0.0;
      while (d < dist) {
        final end = math.min(d + dash, dist);
        canvas.drawLine(
          Offset(a.dx + ux * d, a.dy + uy * d),
          Offset(a.dx + ux * end, a.dy + uy * end),
          stroke,
        );
        d += dash + gap;
      }
    }

    Path chatBubble(double x, double y, double w, double h, double r, double tailX, double tailW, double tailH) {
      final p = Path()
        ..moveTo(x, y + r)
        ..arcToPoint(Offset(x + r, y), radius: Radius.circular(r))
        ..lineTo(x + w - r, y)
        ..arcToPoint(Offset(x + w, y + r), radius: Radius.circular(r))
        ..lineTo(x + w, y + h - r)
        ..arcToPoint(Offset(x + w - r, y + h), radius: Radius.circular(r))
        ..lineTo(tailX + tailW, y + h)
        ..lineTo(tailX, y + h + tailH)
        ..lineTo(tailX, y + h)
        ..lineTo(x + r, y + h)
        ..arcToPoint(Offset(x, y + h - r), radius: Radius.circular(r))
        ..close();
      return p;
    }

    Path gear(double cx, double cy, double r, double bigR, int n) {
      final p = Path();
      for (var i = 0; i < n; i++) {
        final a = (i / n) * math.pi * 2;
        final w = math.pi / n / 1.6;
        Offset pt(double rad, double ang) => Offset(cx + rad * math.cos(ang), cy + rad * math.sin(ang));
        final p1 = pt(r, a - w * 1.3);
        final p2 = pt(bigR, a - w * 0.7);
        final p3 = pt(bigR, a + w * 0.7);
        final p4 = pt(r, a + w * 1.3);
        if (i == 0) {
          p.moveTo(p1.dx, p1.dy);
        } else {
          p.lineTo(p1.dx, p1.dy);
        }
        p.lineTo(p2.dx, p2.dy);
        p.lineTo(p3.dx, p3.dy);
        p.lineTo(p4.dx, p4.dy);
      }
      p.close();
      return p;
    }

    switch (kind) {
      case HeaderArtKind.dashboard:
        rrect(14, 22, 100, 74, 12, f1);
        canvas.drawLine(const Offset(34, 82), const Offset(34, 66), thick);
        canvas.drawLine(const Offset(52, 82), const Offset(52, 54), thick);
        canvas.drawLine(const Offset(70, 82), const Offset(70, 60), thick);
        canvas.drawLine(const Offset(88, 82), const Offset(88, 44), thick);
        final trend = Path()
          ..moveTo(30, 50)
          ..lineTo(50, 40)
          ..lineTo(68, 46)
          ..lineTo(90, 28)
          ..lineTo(104, 32);
        canvas.drawPath(trend, stroke);
        circle(90, 28, 4, f3, drawStroke: false);
        circle(132, 80, 18, f2);
        final pie = Path()
          ..moveTo(132, 62)
          ..relativeLineTo(0, 18)
          ..relativeLineTo(18, 0);
        canvas.drawPath(pie, stroke);
        sparkle(138, 30, 9);

      case HeaderArtKind.notifications:
        final bell = Path()
          ..moveTo(48, 84)
          ..lineTo(48, 60)
          ..arcToPoint(const Offset(100, 60), radius: const Radius.circular(26))
          ..lineTo(100, 84)
          ..lineTo(108, 94)
          ..lineTo(40, 94)
          ..close();
        fillStroke(bell, f1);
        final clapper = Path()
          ..moveTo(66, 100)
          ..arcToPoint(const Offset(82, 100), radius: const Radius.circular(8), clockwise: false);
        canvas.drawPath(clapper, stroke);
        final w1 = Path()
          ..moveTo(114, 42)
          ..arcToPoint(const Offset(122, 64), radius: const Radius.circular(30));
        final w2 = Path()
          ..moveTo(124, 32)
          ..arcToPoint(const Offset(135, 64), radius: const Radius.circular(44));
        canvas.drawPath(w1, stroke);
        canvas.drawPath(w2, stroke);
        circle(96, 44, 7, f3, drawStroke: false);

      case HeaderArtKind.compose:
        final plane = Path()
          ..moveTo(20, 64)
          ..lineTo(138, 20)
          ..lineTo(96, 100)
          ..lineTo(78, 70)
          ..close();
        fillStroke(plane, f2);
        canvas.drawLine(const Offset(78, 70), const Offset(138, 20), stroke);
        final fold = Path()
          ..moveTo(78, 70)
          ..lineTo(76, 96)
          ..lineTo(96, 70);
        fillStroke(fold, f1);
        canvas.drawLine(const Offset(14, 88), const Offset(38, 88), stroke);
        canvas.drawLine(const Offset(8, 100), const Offset(38, 100), stroke);
        canvas.drawLine(const Offset(26, 76), const Offset(40, 76), stroke);
        sparkle(142, 82, 8);

      case HeaderArtKind.chats:
        final b1 = chatBubble(18, 16, 90, 56, 14, 32, 18, 14);
        fillStroke(b1, f1);
        circle(46, 44, 4, f3, drawStroke: false);
        circle(63, 44, 4, f3, drawStroke: false);
        circle(80, 44, 4, f3, drawStroke: false);
        final b2 = Path()
          ..moveTo(86, 66)
          ..arcToPoint(const Offset(98, 54), radius: const Radius.circular(12))
          ..lineTo(136, 54)
          ..arcToPoint(const Offset(148, 66), radius: const Radius.circular(12))
          ..lineTo(148, 84)
          ..arcToPoint(const Offset(136, 96), radius: const Radius.circular(12))
          ..lineTo(132, 96)
          ..lineTo(132, 108)
          ..lineTo(118, 96)
          ..lineTo(98, 96)
          ..arcToPoint(const Offset(86, 84), radius: const Radius.circular(12))
          ..close();
        fillStroke(b2, f2);
        final check = Path()
          ..moveTo(104, 76)
          ..relativeLineTo(6, 6)
          ..relativeLineTo(13, -13);
        canvas.drawPath(check, stroke);
        sparkle(140, 28, 8);

      case HeaderArtKind.contacts:
        rrect(26, 14, 80, 94, 12, f1);
        canvas.drawLine(const Offset(26, 34), const Offset(18, 34), stroke);
        canvas.drawLine(const Offset(26, 56), const Offset(18, 56), stroke);
        canvas.drawLine(const Offset(26, 78), const Offset(18, 78), stroke);
        circle(66, 48, 14, f2);
        final sh1 = Path()
          ..moveTo(44, 88)
          ..cubicTo(48, 76, 57, 70, 66, 70)
          ..cubicTo(75, 70, 84, 76, 88, 88);
        canvas.drawPath(sh1, stroke);
        circle(132, 44, 11, f2);
        final sh2 = Path()
          ..moveTo(116, 72)
          ..cubicTo(119, 63, 125, 59, 132, 59)
          ..cubicTo(139, 59, 145, 63, 148, 72);
        canvas.drawPath(sh2, stroke);
        sparkle(136, 96, 7);

      case HeaderArtKind.reports:
        rrect(22, 18, 78, 90, 10, f1);
        rrect(44, 11, 34, 13, 5, f3, drawStroke: false);
        canvas.drawLine(const Offset(40, 90), const Offset(40, 74), thick);
        canvas.drawLine(const Offset(56, 90), const Offset(56, 60), thick);
        canvas.drawLine(const Offset(72, 90), const Offset(72, 68), thick);
        canvas.drawLine(const Offset(88, 90), const Offset(88, 50), thick);
        circle(122, 72, 18, f2);
        canvas.drawLine(const Offset(135, 85), const Offset(149, 99), stroke);
        sparkle(136, 28, 8);

      case HeaderArtKind.flows:
        rrect(34, 6, 60, 108, 12, f1);
        canvas.drawLine(const Offset(55, 14), const Offset(73, 14), stroke);
        rrect(42, 24, 44, 10, 3, f2);
        circle(49, 46, 3.5, null);
        canvas.drawLine(const Offset(57, 46), const Offset(79, 46), stroke);
        circle(49, 58, 3.5, f3, drawStroke: false);
        canvas.drawLine(const Offset(57, 58), const Offset(75, 58), stroke);
        circle(49, 70, 3.5, null);
        canvas.drawLine(const Offset(57, 70), const Offset(79, 70), stroke);
        rrect(42, 84, 44, 12, 6, f3, drawStroke: false);
        dashedLine(const Offset(98, 62), const Offset(112, 46), 3, 6);
        final b = Path()
          ..moveTo(108, 22)
          ..arcToPoint(const Offset(118, 12), radius: const Radius.circular(10))
          ..lineTo(142, 12)
          ..arcToPoint(const Offset(152, 22), radius: const Radius.circular(10))
          ..lineTo(152, 36)
          ..arcToPoint(const Offset(142, 46), radius: const Radius.circular(10))
          ..lineTo(126, 46)
          ..lineTo(116, 54)
          ..lineTo(116, 46)
          ..arcToPoint(const Offset(108, 36), radius: const Radius.circular(10))
          ..close();
        fillStroke(b, f2);
        final ok = Path()
          ..moveTo(121, 29)
          ..relativeLineTo(5, 5)
          ..relativeLineTo(9, -9);
        canvas.drawPath(ok, stroke);
        sparkle(140, 84, 8);

      case HeaderArtKind.catalog:
        final bag = Path()
          ..moveTo(26, 44)
          ..lineTo(106, 44)
          ..lineTo(99, 106)
          ..lineTo(33, 106)
          ..close();
        fillStroke(bag, f1);
        final handle = Path()
          ..moveTo(46, 44)
          ..lineTo(46, 36)
          ..arcToPoint(const Offset(86, 36), radius: const Radius.circular(20))
          ..lineTo(86, 44);
        canvas.drawPath(handle, stroke);
        circle(46, 58, 3.5, f3, drawStroke: false);
        circle(86, 58, 3.5, f3, drawStroke: false);
        final tag = Path()
          ..moveTo(106, 58)
          ..lineTo(132, 50)
          ..lineTo(148, 66)
          ..lineTo(140, 92)
          ..lineTo(110, 80)
          ..close();
        fillStroke(tag, f2);
        circle(130, 66, 4, null);
        sparkle(140, 26, 8);

      case HeaderArtKind.payments:
        rrect(12, 28, 94, 62, 10, f1);
        canvas.drawLine(const Offset(12, 46), const Offset(106, 46), thick);
        rrect(24, 62, 22, 15, 3, f3, drawStroke: false);
        canvas.drawLine(const Offset(58, 70), const Offset(88, 70), stroke);
        for (final cy in [96.0, 86.0, 76.0]) {
          final rect = Rect.fromCenter(center: Offset(130, cy), width: 38, height: 12);
          canvas.drawOval(rect, f2);
          canvas.drawOval(rect, stroke);
        }
        canvas.drawLine(const Offset(123, 40), const Offset(138, 40), stroke);
        canvas.drawLine(const Offset(123, 47), const Offset(138, 47), stroke);
        final rupee = Path()
          ..moveTo(127, 40)
          ..cubicTo(136, 40, 136, 53, 127, 53)
          ..lineTo(123, 53)
          ..lineTo(136, 65);
        canvas.drawPath(rupee, stroke);

      case HeaderArtKind.leads:
        circle(62, 62, 42, f1);
        circle(62, 62, 27, f1);
        circle(62, 62, 12, f2);
        canvas.drawLine(const Offset(62, 62), const Offset(116, 20), stroke);
        final arrowHead = Path()
          ..moveTo(104, 18)
          ..lineTo(118, 18)
          ..lineTo(118, 32);
        canvas.drawPath(arrowHead, stroke);
        final funnel = Path()
          ..moveTo(116, 74)
          ..lineTo(150, 74)
          ..lineTo(138, 88)
          ..lineTo(138, 102)
          ..lineTo(128, 107)
          ..lineTo(128, 88)
          ..close();
        fillStroke(funnel, f2);
        sparkle(28, 18, 7);

      case HeaderArtKind.appointments:
        rrect(16, 24, 86, 82, 12, f1);
        canvas.drawLine(const Offset(16, 46), const Offset(102, 46), stroke);
        canvas.drawLine(const Offset(38, 14), const Offset(38, 32), stroke);
        canvas.drawLine(const Offset(80, 14), const Offset(80, 32), stroke);
        circle(36, 62, 3.5, f3, drawStroke: false);
        circle(54, 62, 3.5, f3, drawStroke: false);
        circle(72, 62, 3.5, f3, drawStroke: false);
        circle(36, 80, 3.5, f3, drawStroke: false);
        circle(54, 80, 6, f3, drawStroke: false);
        circle(124, 82, 22, f2);
        final hands = Path()
          ..moveTo(124, 70)
          ..lineTo(124, 82)
          ..lineTo(133, 88);
        canvas.drawPath(hands, stroke);
        sparkle(130, 30, 8);

      case HeaderArtKind.ticketing:
        final ticket = Path()
          ..moveTo(14, 40)
          ..arcToPoint(const Offset(22, 32), radius: const Radius.circular(8), clockwise: false)
          ..lineTo(108, 32)
          ..arcToPoint(const Offset(116, 40), radius: const Radius.circular(8), clockwise: false)
          ..lineTo(116, 52)
          ..arcToPoint(const Offset(116, 72), radius: const Radius.circular(10), clockwise: false)
          ..lineTo(116, 84)
          ..arcToPoint(const Offset(108, 92), radius: const Radius.circular(8), clockwise: false)
          ..lineTo(22, 92)
          ..arcToPoint(const Offset(14, 84), radius: const Radius.circular(8), clockwise: false)
          ..lineTo(14, 72)
          ..arcToPoint(const Offset(14, 52), radius: const Radius.circular(10), clockwise: false)
          ..close();
        fillStroke(ticket, f1);
        dashedLine(const Offset(82, 36), const Offset(82, 92), 4, 7);
        canvas.drawLine(const Offset(30, 52), const Offset(64, 52), stroke);
        canvas.drawLine(const Offset(30, 64), const Offset(56, 64), stroke);
        canvas.drawLine(const Offset(30, 76), const Offset(60, 76), stroke);
        final star = Path()
          ..moveTo(136, 46)
          ..relativeLineTo(6, 12)
          ..relativeLineTo(13, 2)
          ..relativeLineTo(-9, 9)
          ..relativeLineTo(2, 13)
          ..relativeLineTo(-12, -6)
          ..relativeLineTo(-12, 6)
          ..relativeLineTo(2, -13)
          ..relativeLineTo(-9, -9)
          ..relativeLineTo(13, -2)
          ..close();
        fillStroke(star, f2);
        sparkle(140, 100, 7);

      case HeaderArtKind.settings:
        fillStroke(gear(62, 60, 30, 40, 9), f1);
        circle(62, 60, 11, f2);
        fillStroke(gear(122, 88, 16, 23, 7), f1);
        circle(122, 88, 5, f3, drawStroke: false);
        sparkle(130, 30, 9);

      case HeaderArtKind.profile:
        rrect(26, 20, 78, 92, 12, f1);
        rrect(53, 12, 24, 11, 4, f3, drawStroke: false);
        circle(65, 52, 14, f2);
        final body = Path()
          ..moveTo(44, 90)
          ..cubicTo(48, 78, 56, 73, 65, 73)
          ..cubicTo(74, 73, 82, 78, 86, 90);
        canvas.drawPath(body, stroke);
        canvas.drawLine(const Offset(118, 52), const Offset(144, 52), stroke);
        canvas.drawLine(const Offset(118, 64), const Offset(136, 64), stroke);
        canvas.drawLine(const Offset(118, 76), const Offset(140, 76), stroke);
        sparkle(136, 30, 9);

      case HeaderArtKind.standard:
        final b = chatBubble(30, 16, 90, 58, 14, 44, 18, 14);
        fillStroke(b, f1);
        sparkle(75, 45, 14);
        sparkle(138, 30, 8);
        sparkle(130, 92, 6);
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _HeaderArtPainter oldDelegate) => oldDelegate.kind != kind;
}
