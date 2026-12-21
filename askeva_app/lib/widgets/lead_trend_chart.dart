import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../api/dto.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';

/// Y-axis ticks like the web's chart (recharts, 5 ticks): for a top value of
/// 34 that is 0, 9, 18, 27, 36. Whole numbers only — these are lead counts.
List<int> trendAxisTicks(int maxValue, {int count = 5}) {
  if (maxValue <= 0) return List.generate(count, (i) => i);
  final rough = maxValue / (count - 1);
  final digits = (math.log(rough) / math.ln10).floor() + 1;
  final scale = math.pow(10, digits).toDouble();
  final ratioStep = digits != 1 ? 0.05 : 0.1;
  // The tiny nudges stop float noise (30.000000000000004) rounding up a step.
  final units = (rough / (ratioStep * scale) - 1e-9).ceil();
  final step = math.max(1, (units * ratioStep * scale - 1e-9).ceil());
  return List.generate(count, (i) => i * step);
}

/// Which x-axis dates get a label so they don't overlap; the last one is
/// always kept, as the web does.
List<int> trendLabelIndices(int n, double plotWidth, {double labelWidth = 40}) {
  if (n <= 0) return const [];
  if (n == 1) return const [0];
  final gap = plotWidth / (n - 1);
  final every = math.max(1, (labelWidth / gap).ceil());
  final out = <int>[];
  for (var i = n - 1; i >= 0; i -= every) {
    out.add(i);
  }
  return out.reversed.toList();
}

/// The Leads Dashboard's "30-Day Trend": the server's `monthlyTrend`, one
/// point a day, drawn as a filled area like the web. Tap or drag across it to
/// see a day's count ("Dec 15 / leads : 34"), as the web shows on hover.
class LeadTrendChart extends StatefulWidget {
  final List<TrendPointDto> trend;
  final double height;
  const LeadTrendChart({super.key, required this.trend, this.height = 230});

  @override
  State<LeadTrendChart> createState() => _LeadTrendChartState();
}

class _LeadTrendChartState extends State<LeadTrendChart> {
  int? _active;

  static const _left = 34.0, _right = 10.0, _top = 10.0, _bottom = 26.0;
  static const _tipW = 104.0;

  @override
  void didUpdateWidget(LeadTrendChart old) {
    super.didUpdateWidget(old);
    if (_active != null && _active! >= widget.trend.length) _active = null;
  }

  @override
  Widget build(BuildContext context) {
    final pts = widget.trend;
    if (pts.isEmpty) {
      return SizedBox(height: 100, child: Center(child: Text('No trend data available', style: AppText.sans(size: 12.5, color: AppColors.ink3))));
    }
    return Column(mainAxisSize: MainAxisSize.min, children: [
      LayoutBuilder(builder: (context, c) {
        final w = c.maxWidth;
        final h = widget.height;
        final plotW = w - _left - _right;
        final plotH = h - _top - _bottom;
        final ticks = trendAxisTicks(pts.fold<int>(0, (m, p) => math.max(m, p.leads)));
        final n = pts.length;
        double xOf(int i) => _left + (n == 1 ? plotW / 2 : plotW * i / (n - 1));
        double yOf(int v) => _top + plotH * (1 - v / ticks.last);
        int indexAt(double dx) => n == 1 ? 0 : (((dx - _left) / plotW) * (n - 1)).round().clamp(0, n - 1);
        void pick(Offset p) => setState(() => _active = indexAt(p.dx));

        final a = _active;
        Widget? tip;
        if (a != null) {
          final x = xOf(a);
          final left = x + 12 + _tipW <= w ? x + 12 : x - 12 - _tipW;
          final top = (yOf(pts[a].leads) - 24).clamp(0.0, h - _bottom - 52);
          tip = Positioned(
            left: left,
            top: top,
            child: IgnorePointer(
              child: Container(
                key: const ValueKey('trend-tooltip'),
                width: _tipW,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.white,
                  border: Border.all(color: const Color(0xFFCCCCCC)),
                  boxShadow: const [BoxShadow(color: Color(0x1415231A), blurRadius: 8, offset: Offset(0, 2))],
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(pts[a].date, style: AppText.sans(size: 12, weight: FontWeight.w600, color: AppColors.ink)),
                  const SizedBox(height: 4),
                  Text('leads : ${pts[a].leads}', style: AppText.sans(size: 12, weight: FontWeight.w600, color: AppColors.evaGreenDark)),
                ]),
              ),
            ),
          );
        }

        return GestureDetector(
          key: const ValueKey('trend-chart'),
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) {
            final i = indexAt(d.localPosition.dx);
            setState(() => _active = _active == i ? null : i);
          },
          onHorizontalDragStart: (d) => pick(d.localPosition),
          onHorizontalDragUpdate: (d) => pick(d.localPosition),
          child: SizedBox(
            width: w,
            height: h,
            child: Stack(clipBehavior: Clip.none, children: [
              CustomPaint(
                size: Size(w, h),
                painter: _TrendPainter(
                  points: pts,
                  ticks: ticks,
                  labels: trendLabelIndices(n, plotW),
                  active: a,
                  xOf: xOf,
                  yOf: yOf,
                  plot: Rect.fromLTWH(_left, _top, plotW, plotH),
                  axisStyle: AppText.sans(size: 10, weight: FontWeight.w500, color: AppColors.ink3),
                ),
              ),
              if (tip != null) tip,
            ]),
          ),
        );
      }),
      const SizedBox(height: 6),
      // Legend, as on the web: "-o- leads".
      Row(mainAxisSize: MainAxisSize.min, children: [
        SizedBox(
          width: 16,
          height: 10,
          child: CustomPaint(painter: _LegendMarkPainter()),
        ),
        const SizedBox(width: 4),
        Text('leads', style: AppText.sans(size: 12, weight: FontWeight.w600, color: AppColors.evaGreenDark)),
      ]),
    ]);
  }
}

class _TrendPainter extends CustomPainter {
  final List<TrendPointDto> points;
  final List<int> ticks;
  final List<int> labels;
  final int? active;
  final double Function(int) xOf;
  final double Function(int) yOf;
  final Rect plot;
  final TextStyle axisStyle;

  _TrendPainter({
    required this.points,
    required this.ticks,
    required this.labels,
    required this.active,
    required this.xOf,
    required this.yOf,
    required this.plot,
    required this.axisStyle,
  });

  void _dashed(Canvas c, Offset a, Offset b, Paint p) {
    const dash = 3.0, gap = 3.0;
    final len = (b - a).distance;
    final dir = (b - a) / len;
    for (var d = 0.0; d < len; d += dash + gap) {
      c.drawLine(a + dir * d, a + dir * math.min(d + dash, len), p);
    }
  }

  void _text(Canvas c, String s, Offset at, {required bool right, bool centre = false}) {
    final tp = TextPainter(text: TextSpan(text: s, style: axisStyle), textDirection: TextDirection.ltr)..layout();
    final dx = centre ? at.dx - tp.width / 2 : (right ? at.dx - tp.width : at.dx);
    tp.paint(c, Offset(dx, at.dy - (centre ? 0 : tp.height / 2)));
  }

  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()
      ..color = const Color(0xFFDDDDDD)
      ..strokeWidth = 1;
    final axis = Paint()
      ..color = const Color(0xFF999999)
      ..strokeWidth = 1;

    // Grid: dashed, at every y tick and every labelled date.
    for (final t in ticks) {
      final y = yOf(t);
      _dashed(canvas, Offset(plot.left, y), Offset(plot.right, y), grid);
      _text(canvas, '$t', Offset(plot.left - 6, y), right: true);
    }
    for (final i in labels) {
      final x = xOf(i);
      _dashed(canvas, Offset(x, plot.top), Offset(x, plot.bottom), grid);
      _text(canvas, points[i].date, Offset(x, plot.bottom + 6), right: false, centre: true);
    }
    canvas.drawLine(plot.bottomLeft, plot.bottomRight, axis);
    canvas.drawLine(plot.topLeft, plot.bottomLeft, axis);

    // The area: a smooth (monotone) line, filled down to zero.
    final xy = [for (var i = 0; i < points.length; i++) Offset(xOf(i), yOf(points[i].leads))];
    final line = _monotonePath(xy);
    final area = Path.from(line)
      ..lineTo(xy.last.dx, plot.bottom)
      ..lineTo(xy.first.dx, plot.bottom)
      ..close();
    canvas.drawPath(area, Paint()..color = AppColors.evaGreen.withValues(alpha: 0.6));
    canvas.drawPath(
      line,
      Paint()
        ..color = AppColors.evaGreenDark
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );

    // The tapped day: a cursor line and a dot, like the web's hover.
    final a = active;
    if (a != null && a < xy.length) {
      canvas.drawLine(Offset(xy[a].dx, plot.top), Offset(xy[a].dx, plot.bottom), Paint()..color = const Color(0xFFCCCCCC));
      canvas.drawCircle(xy[a], 5, Paint()..color = Colors.white);
      canvas.drawCircle(xy[a], 4, Paint()..color = AppColors.evaGreenDark);
    }
  }

  /// d3's curveMonotoneX (what the web's "monotone" area uses): smooth, and
  /// never overshoots above a peak or below zero.
  static Path _monotonePath(List<Offset> p) {
    final path = Path()..moveTo(p.first.dx, p.first.dy);
    if (p.length == 1) return path;
    if (p.length == 2) return path..lineTo(p[1].dx, p[1].dy);
    final n = p.length;
    final d = [for (var i = 0; i < n - 1; i++) (p[i + 1].dy - p[i].dy) / (p[i + 1].dx - p[i].dx)];
    final m = List<double>.filled(n, 0);
    m[0] = d[0];
    m[n - 1] = d[n - 2];
    for (var i = 1; i < n - 1; i++) {
      m[i] = d[i - 1] * d[i] <= 0 ? 0 : (d[i - 1] + d[i]) / 2;
    }
    for (var i = 0; i < n - 1; i++) {
      if (d[i] == 0) {
        m[i] = 0;
        m[i + 1] = 0;
        continue;
      }
      final a = m[i] / d[i], b = m[i + 1] / d[i];
      final s = a * a + b * b;
      if (s > 9) {
        final t = 3 / math.sqrt(s);
        m[i] = t * a * d[i];
        m[i + 1] = t * b * d[i];
      }
    }
    for (var i = 0; i < n - 1; i++) {
      final h = (p[i + 1].dx - p[i].dx) / 3;
      path.cubicTo(p[i].dx + h, p[i].dy + m[i] * h, p[i + 1].dx - h, p[i + 1].dy - m[i + 1] * h, p[i + 1].dx, p[i + 1].dy);
    }
    return path;
  }

  @override
  bool shouldRepaint(_TrendPainter old) => old.points != points || old.active != active || old.plot != plot;
}

class _LegendMarkPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = AppColors.evaGreenDark
      ..strokeWidth = 1.5;
    final y = size.height / 2;
    canvas.drawLine(Offset(0, y), Offset(size.width, y), p);
    canvas.drawCircle(Offset(size.width / 2, y), 3, Paint()..color = Colors.white);
    canvas.drawCircle(Offset(size.width / 2, y), 3, p..style = PaintingStyle.stroke);
  }

  @override
  bool shouldRepaint(_LegendMarkPainter old) => false;
}
