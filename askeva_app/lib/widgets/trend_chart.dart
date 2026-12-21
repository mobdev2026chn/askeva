import 'dart:math';

import 'package:flutter/material.dart';

import '../theme/app_fonts.dart';
import '../theme/app_typography.dart';

/// The new UI's series colours (dashboard and reports trend charts).
const Color kTrendSentColor = Color(0xFF177A36);
const Color kTrendDeliveredColor = Color(0xFF3CC23F);
const Color kTrendReadColor = Color(0xFF85D653);

// ---------------------------------------------------------------------------
// Legacy compat shim
// ---------------------------------------------------------------------------

class TrendSeries {
  final List<double> ys;
  final Color line;
  final Color fill;
  const TrendSeries({required this.ys, required this.line, required this.fill});
}

/// No-op legacy helper – TrendChart now accepts raw values directly.
List<TrendSeries> trendSeriesFromData({
  required List<num> sent,
  required List<num> delivered,
  required List<num> read,
  num? targetYMax,
}) =>
    const [];

// ---------------------------------------------------------------------------
// Y-axis scale helpers
// ---------------------------------------------------------------------------

num getYMax(num maxVal) {
  if (maxVal <= 0) return 10;
  if (maxVal <= 3) return 6;
  if (maxVal <= 6) return 6;
  if (maxVal <= 10) return 10;
  if (maxVal <= 15) return 15;
  if (maxVal <= 20) return 20;
  if (maxVal <= 25) return 25;
  if (maxVal <= 30) return 30;
  if (maxVal <= 40) return 40;
  if (maxVal <= 50) return 50;
  if (maxVal <= 65) return 65;
  if (maxVal <= 100) return 110;
  if (maxVal <= 200) return 200;
  if (maxVal <= 300) return 300;
  if (maxVal <= 500) return 500;
  if (maxVal <= 750) return 750;
  if (maxVal <= 1000) return 1000;
  if (maxVal <= 1500) return 1500;
  if (maxVal <= 2000) return 2000;
  if (maxVal <= 2500) return 2500;
  if (maxVal <= 3000) return 3000;
  if (maxVal <= 4000) return 4000;
  if (maxVal <= 5000) return 5000;
  if (maxVal <= 7500) return 7500;
  if (maxVal <= 10000) return 10000;
  final mag = pow(10, (log(maxVal) / ln10).floor()).toInt();
  return ((maxVal / mag).ceil() * mag);
}

List<num> getYTicks(num yMax) {
  if (yMax <= 3) return const [3, 2, 1, 0];
  if (yMax == 6) return const [6, 4, 2, 0];
  if (yMax == 10) return const [10, 8, 6, 4, 2, 0];
  if (yMax == 15) return const [15, 10, 5, 0];
  if (yMax == 20) return const [20, 15, 10, 5, 0];
  if (yMax == 25) return const [25, 20, 15, 10, 5, 0];
  if (yMax == 30) return const [30, 25, 20, 15, 10, 5, 0];
  if (yMax == 40) return const [40, 30, 20, 10, 0];
  if (yMax == 50) return const [50, 45, 40, 35, 30, 25, 20, 15, 10, 5, 0];
  if (yMax == 65) return const [65, 60, 55, 50, 45, 40, 35, 30, 25, 20, 15, 10, 0];
  if (yMax == 110) return const [110, 100, 90, 80, 70, 60, 50, 40, 30, 20, 10, 0];
  if (yMax == 200) return const [200, 150, 100, 50, 0];
  if (yMax == 300) return const [300, 250, 200, 150, 100, 50, 0];
  if (yMax == 500) return const [500, 400, 300, 200, 100, 0];
  if (yMax == 750) return const [750, 500, 250, 0];
  if (yMax == 1000) return const [1000, 800, 600, 400, 200, 0];
  if (yMax == 1500) return const [1500, 1000, 500, 0];
  if (yMax == 2000) return const [2000, 1600, 1200, 800, 400, 0];
  if (yMax == 2500) return const [2500, 2000, 1500, 1000, 500, 0];
  if (yMax == 3000) return const [3000, 2500, 2000, 1500, 1000, 500, 0];
  if (yMax == 4000) return const [4000, 3000, 2000, 1000, 0];
  if (yMax == 5000) return const [5000, 4000, 3000, 2000, 1000, 0];
  if (yMax == 7500) return const [7500, 5000, 2500, 0];
  if (yMax == 10000) return const [10000, 8000, 6000, 4000, 2000, 0];
  final step = (yMax / 5).ceil();
  return [for (var i = 5; i >= 0; i--) (i * step).round()];
}

// ---------------------------------------------------------------------------
// TrendChart widget
// ---------------------------------------------------------------------------

class TrendChart extends StatefulWidget {
  final List<num> sentValues;
  final List<num> deliveredValues;
  final List<num> readValues;
  final List<String> dates;

  // Optional overrides
  final List<TrendSeries>? series;
  final List<String>? labels;
  final num? yMaxOverride;
  final List<num>? yTicksOverride;

  const TrendChart({
    super.key,
    required this.sentValues,
    required this.deliveredValues,
    required this.readValues,
    required this.dates,
    this.series,
    this.labels,
    this.yMaxOverride,
    this.yTicksOverride,
  });

  @override
  State<TrendChart> createState() => _TrendChartState();
}

class _TrendChartState extends State<TrendChart> {
  int? _hoveredIndex;
  bool _isHovering = false;

  num get _dataMax {
    num m = 0;
    for (final list in [widget.sentValues, widget.deliveredValues, widget.readValues]) {
      for (final v in list) {
        if (v > m) m = v;
      }
    }
    return m;
  }

  void _onHover(Offset pos, double pL, double pR, int n) {
    if (n < 1) return;
    final ratio = ((pos.dx - pL) / (pR - pL)).clamp(0.0, 1.0);
    final idx = (ratio * (n - 1)).round().clamp(0, n - 1);
    if (_hoveredIndex != idx || !_isHovering) {
      setState(() {
        _hoveredIndex = idx;
        _isHovering = true;
      });
    }
  }

  void _onExit() {
    if (_isHovering) {
      setState(() {
        _isHovering = false;
        _hoveredIndex = null;
      });
    }
  }

  String _fmtDate(String raw) {
    final clean = raw.trim();
    if (clean.isEmpty) return clean;

    final dt = DateTime.tryParse(clean);
    if (dt != null) {
      final local = clean.contains('T') || clean.contains('Z') ? dt.toLocal() : dt;
      return '${local.year}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')}';
    }

    var s = clean.split('T')[0].split(' ')[0];
    final delim = s.contains('/') ? '/' : (s.contains('-') ? '-' : null);
    if (delim != null) {
      final p = s.split(delim);
      if (p.length == 3) {
        if (p[0].length == 4) {
          return '${p[0]}-${p[1].padLeft(2, '0')}-${p[2].padLeft(2, '0')}';
        } else {
          final year = p[2].length == 2 ? '20${p[2]}' : p[2];
          return '$year-${p[1].padLeft(2, '0')}-${p[0].padLeft(2, '0')}';
        }
      } else if (p.length == 2) {
        final curYear = DateTime.now().year;
        return '$curYear-${p[1].padLeft(2, '0')}-${p[0].padLeft(2, '0')}';
      }
    }
    return s;
  }

  @override
  Widget build(BuildContext context) {
    final sent = widget.sentValues;
    final del = widget.deliveredValues;
    final read = widget.readValues;
    final n = sent.length;

    final yMax = widget.yMaxOverride ?? getYMax(_dataMax);
    final yTicks = widget.yTicksOverride ?? getYTicks(yMax);
    final effYMax = yMax > 0 ? yMax : 1;
    final xLabels = widget.dates.map(_fmtDate).toList();

    return LayoutBuilder(builder: (ctx, box) {
      // The prototype's `trendChart()` geometry: a 30px axis, 34px for the
      // slanted dates, 8px clear on the right.
      const lm = 30.0;
      const bm = 34.0;
      const tp = 10.0;
      const rm = 8.0;
      const h = 190.0;
      final w = box.maxWidth;
      final pL = lm;
      final pR = w - rm;

      String hovDate = '';
      num hovS = 0, hovD = 0, hovR = 0;
      double hovX = 0;

      if (_isHovering && _hoveredIndex != null && _hoveredIndex! < n) {
        final i = _hoveredIndex!;
        hovDate = i < xLabels.length ? xLabels[i] : '';
        hovS = i < sent.length ? sent[i] : 0;
        hovD = i < del.length ? del[i] : 0;
        hovR = i < read.length ? read[i] : 0;
        hovX = pL + (n > 1 ? i / (n - 1) : 0.5) * (pR - pL);
      }

      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanStart: (d) => _onHover(d.localPosition, pL, pR, n),
        onPanUpdate: (d) => _onHover(d.localPosition, pL, pR, n),
        onPanEnd: (_) => _onExit(),
        onTapDown: (d) => _onHover(d.localPosition, pL, pR, n),
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onHover: (e) => _onHover(e.localPosition, pL, pR, n),
          onExit: (_) => _onExit(),
          child: SizedBox(
            width: w,
            height: h,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                CustomPaint(
                  size: Size(w, h),
                  painter: _ChartPainter(
                    sent: sent,
                    delivered: del,
                    read: read,
                    xLabels: xLabels,
                    yMax: effYMax,
                    yTicks: yTicks,
                    hoveredIndex: _isHovering ? _hoveredIndex : null,
                    lm: lm,
                    bm: bm,
                    tp: tp,
                    rm: rm,
                  ),
                ),
                // `.ttip`: a dark card just above the chart at the tapped day.
                if (_isHovering && _hoveredIndex != null)
                  AnimatedPositioned(
                    duration: const Duration(milliseconds: 80),
                    curve: Curves.easeOut,
                    left: (hovX - 66).clamp(0.0, max(0.0, w - 132.0)),
                    top: -6,
                    child: FractionalTranslation(
                      translation: const Offset(0, -1),
                      child: Container(
                        width: 132,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        decoration: BoxDecoration(
                          color: const Color(0xFF15231A),
                          borderRadius: BorderRadius.circular(12),
                          boxShadow: const [BoxShadow(color: Color(0x3315231A), blurRadius: 14, offset: Offset(0, 6))],
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(hovDate, style: AppText.sans(size: 10.5, weight: FontWeight.w800, color: Colors.white)),
                            const SizedBox(height: 3),
                            _row(kTrendSentColor, 'Sent', hovS),
                            const SizedBox(height: 3),
                            _row(kTrendDeliveredColor, 'Delivered', hovD),
                            const SizedBox(height: 3),
                            _row(kTrendReadColor, 'Read', hovR),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    });
  }

  Widget _row(Color c, String label, num val) {
    final valStr = (val == val.toInt()) ? '${val.toInt()}' : '$val';
    return Row(children: [
      Container(width: 8, height: 8, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(2))),
      const SizedBox(width: 6),
      Text('$label: ', style: AppText.sans(size: 10.5, weight: FontWeight.w500, color: Colors.white.withValues(alpha: 0.8))),
      Expanded(
        child: Text(valStr, textAlign: TextAlign.end, style: AppText.sans(size: 10.5, weight: FontWeight.w800, color: Colors.white)),
      ),
    ]);
  }
}

// ---------------------------------------------------------------------------
// Painter
// ---------------------------------------------------------------------------

class _ChartPainter extends CustomPainter {
  final List<num> sent, delivered, read;
  final List<String> xLabels;
  final num yMax;
  final List<num> yTicks;
  final int? hoveredIndex;
  final double lm, bm, tp, rm;

  const _ChartPainter({
    required this.sent,
    required this.delivered,
    required this.read,
    required this.xLabels,
    required this.yMax,
    required this.yTicks,
    required this.hoveredIndex,
    required this.lm,
    required this.bm,
    required this.tp,
    this.rm = 0,
  });

  @override
  bool shouldRepaint(_ChartPainter o) =>
      o.hoveredIndex != hoveredIndex || o.sent != sent || o.yMax != yMax;

  @override
  void paint(Canvas canvas, Size size) {
    final pL = lm;
    final pR = size.width - rm;
    final pT = tp;
    final pB = size.height - bm;
    final pw = pR - pL;
    final ph = pB - pT;
    final n = sent.length;
    if (n == 0) return;

    double xAt(int i) => pL + (n > 1 ? i / (n - 1) : 0.5) * pw;
    double yAt(num v) => pB - (v / yMax).clamp(0.0, 1.0) * ph;

    // 1. Y-axis grid + labels (hairlines to the right edge)
    for (final tick in yTicks) {
      final cy = yAt(tick);
      canvas.drawLine(
        Offset(pL, cy),
        Offset(size.width, cy),
        Paint()
          ..color = const Color(0xFFEDF1EA)
          ..strokeWidth = 1,
      );
      final lbl = _fmtNum(tick);
      final tp2 = TextPainter(
        text: TextSpan(
            text: lbl,
            style: TextStyle(
                fontFamily: AppFonts.sans,
                fontSize: 9,
                fontWeight: FontWeight.w400,
                color: const Color(0xFF66746A))),
        textDirection: TextDirection.ltr,
      )..layout();
      tp2.paint(canvas, Offset(pL - tp2.width - 6, cy - tp2.height / 2));
    }

    // 2. Series
    final series = [
      (sent, kTrendSentColor),
      (delivered, kTrendDeliveredColor),
      (read, kTrendReadColor),
    ];

    for (final (vals, color) in series) {
      if (vals.isEmpty) continue;
      final pts = vals.length == 1 ? [...vals, vals.first] : vals;
      final cnt = pts.length;

      final area = Path()..moveTo(xAt(0), yAt(pts[0]));
      for (var i = 1; i < cnt; i++) {
        area.lineTo(xAt(i), yAt(pts[i]));
      }
      area
        ..lineTo(xAt(cnt - 1), pB)
        ..lineTo(xAt(0), pB)
        ..close();
      canvas.drawPath(
        area,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              color.withValues(alpha: 0.35),
              color.withValues(alpha: 0),
            ],
          ).createShader(Rect.fromLTRB(pL, pT, pR, pB)),
      );

      final line = Path()..moveTo(xAt(0), yAt(pts[0]));
      for (var i = 1; i < cnt; i++) {
        line.lineTo(xAt(i), yAt(pts[i]));
      }
      canvas.drawPath(
        line,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.2
          ..strokeJoin = StrokeJoin.round
          ..strokeCap = StrokeCap.round,
      );
    }

    // 3. X-axis labels, slanted -35° and ending under their day
    final ln = xLabels.length;
    if (ln > 0) {
      final step = ln <= 8 ? 1 : (ln / 7).ceil();
      for (var i = 0; i < ln; i += step) {
        final xPos = xAt(i);
        final tp2 = TextPainter(
          text: TextSpan(
              text: xLabels[i],
              style: TextStyle(
                  fontFamily: AppFonts.sans,
                  fontSize: 8.5,
                  fontWeight: FontWeight.w400,
                  color: const Color(0xFF66746A))),
          textDirection: TextDirection.ltr,
        )..layout();

        canvas.save();
        canvas.translate(xPos, pB + 12);
        canvas.rotate(-35 * pi / 180);
        final base = tp2.computeDistanceToActualBaseline(TextBaseline.alphabetic);
        tp2.paint(canvas, Offset(-tp2.width, -base));
        canvas.restore();
      }
    }

    // 4. Hover: a dashed ink cursor at the tapped day
    if (hoveredIndex != null && hoveredIndex! < n) {
      final hx = xAt(hoveredIndex!);
      final dash = Paint()
        ..color = const Color(0xFF15231A)
        ..strokeWidth = 1;
      double cy = pT;
      while (cy < pB) {
        canvas.drawLine(
            Offset(hx, cy), Offset(hx, (cy + 3).clamp(pT, pB)), dash);
        cy += 6;
      }
    }
  }

  String _fmtNum(num v) {
    if (v >= 1000) {
      final k = v / 1000;
      return k == k.truncate() ? '${k.toInt()}k' : '${k.toStringAsFixed(1)}k';
    }
    return '$v';
  }
}
