import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show NumberFormat;

import '../api/dto.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import 'common.dart';
import 'proto_ui.dart';

// Leads › Dashboard › Overview sections my.askeva.io shows under the charts:
// Conversion Funnel, Company Analytics and Detailed Company Performance, all
// from the dashboard reply's `funnelData` and `companyAnalytics`.

/// The web dashboard's greens (`ic` in its Leads Dashboard).
class LeadDashColors {
  static const primary = Color(0xFF1EA443);
  static const light1 = Color(0xFF3DB35B);
  static const light2 = Color(0xFF5CC273);
  static const dark1 = Color(0xFF198F3A);
  static const danger = Color(0xFFFF4D4F);
}

/// `₹12.5k`, as the web writes company values (`(value/1e3).toFixed(1)`).
String leadValueK(num v) => '₹${(v / 1000).toStringAsFixed(1)}k';

/// `toLocaleString()` in an Indian browser: 1,23,456.5.
String leadGrouped(num v) => NumberFormat.decimalPattern('en_IN').format(v);

/// The web's Conversion Rate bar colour in Detailed Company Performance.
Color leadRateColor(double rate) => rate > 60
    ? LeadDashColors.dark1
    : rate > 30
        ? LeadDashColors.primary
        : LeadDashColors.danger;

Widget _cardTitle(IconData icon, String title) => Row(
      children: [
        Icon(icon, size: 18, color: AppColors.evaGreen),
        const SizedBox(width: 8),
        Expanded(child: Text(title, style: ProtoText.h2(16))),
      ],
    );

class _Initial extends StatelessWidget {
  final String name;
  final double size;
  final bool filled;
  const _Initial(this.name, {this.size = 34, this.filled = false});

  @override
  Widget build(BuildContext context) {
    final t = name.trim();
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: filled ? LeadDashColors.primary : AppColors.surface3, shape: BoxShape.circle),
      child: Text(
        t.isEmpty ? '?' : t.characters.first.toUpperCase(),
        style: AppText.display(size: size * 0.42, weight: FontWeight.w700, color: filled ? Colors.white : AppColors.ink),
      ),
    );
  }
}

class _Bar extends StatelessWidget {
  final double percent;
  final Color color;
  const _Bar(this.percent, {this.color = LeadDashColors.primary});

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(999),
        child: Container(
          height: 7,
          color: AppColors.surface3,
          alignment: Alignment.centerLeft,
          child: FractionallySizedBox(
            widthFactor: (percent / 100).clamp(0.0, 1.0),
            child: Container(decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(999))),
          ),
        ),
      );
}

// ---------------------------------------------------------------------------
// Conversion Funnel
// ---------------------------------------------------------------------------

/// The web's Conversion Funnel: one band per stage, widths by value, the
/// first three stages in its three greens and each value written inside.
/// Phones have no hover tooltip, so the stage names sit in a legend below.
class LeadConversionFunnelCard extends StatelessWidget {
  final List<FunnelPointDto> data;
  const LeadConversionFunnelCard({super.key, required this.data});

  static Color colorFor(int i) => i == 0
      ? LeadDashColors.primary
      : i == 1
          ? LeadDashColors.light1
          : LeadDashColors.light2;

  @override
  Widget build(BuildContext context) {
    final hasData = data.any((p) => p.value > 0);
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _cardTitle(Icons.filter_alt_outlined, 'Conversion Funnel'),
          const SizedBox(height: 14),
          if (!hasData)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 20),
              child: Center(child: Text('No funnel data available', style: ProtoText.t3())),
            )
          else ...[
            SizedBox(
              height: math.min(60.0 * data.length, 220),
              child: CustomPaint(
                painter: _FunnelPainter(
                  data: data,
                  label: AppText.sans(size: 13, weight: FontWeight.w800, color: Colors.white),
                  darkLabel: AppText.sans(size: 13, weight: FontWeight.w800, color: AppColors.ink),
                ),
              ),
            ),
            const SizedBox(height: 12),
            for (var i = 0; i < data.length; i++)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  children: [
                    Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(color: colorFor(i), borderRadius: BorderRadius.circular(3)),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        data[i].name.isEmpty ? 'Stage ${i + 1}' : data[i].name,
                        style: AppText.sans(size: 12.5, weight: FontWeight.w500, color: AppColors.ink),
                      ),
                    ),
                    Text(leadGrouped(data[i].value), style: AppText.sans(size: 13.5, weight: FontWeight.w700, color: AppColors.ink)),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}

/// Recharts' funnel: each band is a centred trapezoid from its value's width
/// down to the next one's; the last narrows to a point. White seams between.
class _FunnelPainter extends CustomPainter {
  final List<FunnelPointDto> data;
  final TextStyle label;
  final TextStyle darkLabel;
  _FunnelPainter({required this.data, required this.label, required this.darkLabel});

  @override
  void paint(Canvas canvas, Size size) {
    if (data.isEmpty) return;
    final maxV = data.map((p) => p.value).reduce(math.max);
    if (maxV <= 0) return;
    final h = size.height / data.length;
    final cx = size.width / 2;
    final fill = Paint()..style = PaintingStyle.fill;
    final seam = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = Colors.white;
    for (var i = 0; i < data.length; i++) {
      final top = data[i].value / maxV * size.width;
      final bottom = i < data.length - 1 ? data[i + 1].value / maxV * size.width : 0.0;
      final y = h * i;
      final path = Path()
        ..moveTo(cx - top / 2, y)
        ..lineTo(cx + top / 2, y)
        ..lineTo(cx + bottom / 2, y + h)
        ..lineTo(cx - bottom / 2, y + h)
        ..close();
      fill.color = LeadConversionFunnelCard.colorFor(i);
      canvas.drawPath(path, fill);
      canvas.drawPath(path, seam);

      // The value in the middle of the band; dark when the band is too
      // narrow there to hold white text.
      final mid = (top + bottom) / 2;
      final tp = TextPainter(text: TextSpan(text: leadGrouped(data[i].value), style: label), textDirection: TextDirection.ltr)..layout();
      final fits = tp.width + 10 <= mid;
      final painter = fits
          ? tp
          : (TextPainter(text: TextSpan(text: leadGrouped(data[i].value), style: darkLabel), textDirection: TextDirection.ltr)..layout());
      painter.paint(canvas, Offset(cx - painter.width / 2, y + (h - painter.height) / 2));
    }
  }

  @override
  bool shouldRepaint(covariant _FunnelPainter old) => old.data != data;
}

// ---------------------------------------------------------------------------
// Company Analytics
// ---------------------------------------------------------------------------

/// The web's Company Analytics list: the first five companies with their
/// value, leads and conversions, sources and agents, a conversion bar, the
/// average value and the conversion rate.
class LeadCompanyAnalyticsCard extends StatelessWidget {
  final List<CompanyPerformanceDto> data;
  const LeadCompanyAnalyticsCard({super.key, required this.data});

  /// The web cuts names past 20 characters.
  static String shortName(String name) => name.length > 20 ? '${name.substring(0, 20)}...' : name;

  @override
  Widget build(BuildContext context) {
    final top = data.take(5).toList();
    final small = AppText.sans(size: 11.5, weight: FontWeight.w500, color: AppColors.ink3);
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _cardTitle(Icons.people_outline_rounded, 'Company Analytics'),
          const SizedBox(height: 6),
          if (top.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 20),
              child: Center(child: Text('No company data available', style: ProtoText.t3())),
            )
          else
            for (var i = 0; i < top.length; i++)
              Container(
                padding: const EdgeInsets.symmetric(vertical: 12),
                decoration: BoxDecoration(
                  border: i == 0 ? null : const Border(top: BorderSide(color: AppColors.line2)),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _Initial(top[i].company, filled: true),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  shortName(top[i].company),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppText.sans(size: 13.5, weight: FontWeight.w700, color: AppColors.ink),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                leadValueK(top[i].value),
                                style: AppText.sans(size: 14, weight: FontWeight.w800, color: LeadDashColors.primary),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            spacing: 8,
                            children: [
                              Text('${top[i].leads} leads • ${top[i].converted} converted', style: small),
                              Text('${top[i].sourceCount} sources • ${top[i].agentCount} agents', style: small),
                            ],
                          ),
                          const SizedBox(height: 6),
                          _Bar(top[i].conversionRate.roundToDouble()),
                          const SizedBox(height: 5),
                          Row(
                            children: [
                              Expanded(child: Text('Avg: ${leadValueK(top[i].avgValue)}', style: small.copyWith(fontSize: 11))),
                              Text('${top[i].conversionRate.toStringAsFixed(1)}% conversion', style: small.copyWith(fontSize: 11)),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Detailed Company Performance
// ---------------------------------------------------------------------------

enum CompanySort { leads, converted, conversionRate, value, agentCount }

/// The web's Detailed Company Performance table: Company (pinned left) then
/// Leads, Converted, Conversion Rate, Total Value and Agents, which scroll
/// sideways. Tapping a heading sorts by it (ascending, descending, off, as
/// the web does), ten companies a page.
class LeadCompanyPerformanceTable extends StatefulWidget {
  final List<CompanyPerformanceDto> data;
  const LeadCompanyPerformanceTable({super.key, required this.data});

  static const pageSize = 10;

  /// [data] in the order the table shows it.
  static List<CompanyPerformanceDto> sorted(List<CompanyPerformanceDto> data, CompanySort? by, bool ascending) {
    if (by == null) return data;
    num key(CompanyPerformanceDto c) => switch (by) {
          CompanySort.leads => c.leads,
          CompanySort.converted => c.converted,
          CompanySort.conversionRate => c.conversionRate,
          CompanySort.value => c.value,
          CompanySort.agentCount => c.agentCount,
        };
    final list = [...data]..sort((a, b) => key(a).compareTo(key(b)));
    return ascending ? list : list.reversed.toList();
  }

  @override
  State<LeadCompanyPerformanceTable> createState() => _LeadCompanyPerformanceTableState();
}

class _LeadCompanyPerformanceTableState extends State<LeadCompanyPerformanceTable> {
  CompanySort? _sortBy;
  bool _ascending = true;
  int _page = 1;

  static const _headH = 40.0;
  static const _rowH = 58.0;
  static const _companyW = 150.0;
  static const _cols = [
    (CompanySort.leads, 'Leads', 72.0),
    (CompanySort.converted, 'Converted', 92.0),
    (CompanySort.conversionRate, 'Conversion Rate', 150.0),
    (CompanySort.value, 'Total Value', 120.0),
    (CompanySort.agentCount, 'Agents', 76.0),
  ];

  @override
  void didUpdateWidget(covariant LeadCompanyPerformanceTable old) {
    super.didUpdateWidget(old);
    final pages = math.max(1, (widget.data.length / LeadCompanyPerformanceTable.pageSize).ceil());
    if (_page > pages) _page = pages;
  }

  void _tapSort(CompanySort s) => setState(() {
        if (_sortBy != s) {
          _sortBy = s;
          _ascending = true;
        } else if (_ascending) {
          _ascending = false;
        } else {
          _sortBy = null;
        }
        _page = 1;
      });

  Widget _count(int n, Color color) => Align(
        alignment: Alignment.centerLeft,
        child: Container(
          constraints: const BoxConstraints(minWidth: 26, minHeight: 22),
          padding: const EdgeInsets.symmetric(horizontal: 7),
          decoration: BoxDecoration(color: n == 0 ? AppColors.surface3 : color, borderRadius: BorderRadius.circular(999)),
          // Sized to the number, not the column.
          child: Center(
            widthFactor: 1,
            heightFactor: 1,
            child: Text('$n', style: AppText.sans(size: 11.5, weight: FontWeight.w800, color: n == 0 ? AppColors.ink3 : Colors.white)),
          ),
        ),
      );

  Widget _cell(CompanySort col, CompanyPerformanceDto c) => switch (col) {
        CompanySort.leads => _count(c.leads, LeadDashColors.primary),
        CompanySort.converted => _count(c.converted, LeadDashColors.dark1),
        CompanySort.conversionRate => Row(
            children: [
              Expanded(child: _Bar(c.conversionRate.roundToDouble(), color: leadRateColor(c.conversionRate))),
              SizedBox(
                width: 42,
                child: Text('${c.conversionRate.round()}%', textAlign: TextAlign.right, style: ProtoText.t2()),
              ),
            ],
          ),
        CompanySort.value => Text(
            '₹${leadGrouped(c.value)}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: AppColors.ink),
          ),
        CompanySort.agentCount => c.assignedAgents.isEmpty
            ? _count(c.agentCount, LeadDashColors.primary)
            : Tooltip(
                message: c.assignedAgents.join(', '),
                triggerMode: TooltipTriggerMode.tap,
                child: _count(c.agentCount, LeadDashColors.primary),
              ),
      };

  @override
  Widget build(BuildContext context) {
    final all = LeadCompanyPerformanceTable.sorted(widget.data, _sortBy, _ascending);
    const size = LeadCompanyPerformanceTable.pageSize;
    final pages = math.max(1, (all.length / size).ceil());
    final page = _page.clamp(1, pages);
    final rows = all.skip((page - 1) * size).take(size).toList();
    final th = AppText.sans(size: 11, weight: FontWeight.w700, color: AppColors.ink3);

    BoxDecoration rowLine(int i) => BoxDecoration(
          border: i == rows.length - 1 ? null : const Border(bottom: BorderSide(color: AppColors.line2)),
        );
    const headLine = BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line)));

    Widget head(CompanySort s, String label, double w) {
      final on = _sortBy == s;
      return InkWell(
        onTap: () => _tapSort(s),
        child: Container(
          width: w,
          height: _headH,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: headLine,
          child: Row(
            children: [
              Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: on ? th.copyWith(color: AppColors.evaGreenDark) : th)),
              const SizedBox(width: 2),
              Icon(
                on ? (_ascending ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded) : Icons.unfold_more_rounded,
                size: 13,
                color: on ? AppColors.evaGreenDark : AppColors.ink4,
              ),
            ],
          ),
        ),
      );
    }

    return AppCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
            child: _cardTitle(Icons.table_chart_outlined, 'Detailed Company Performance'),
          ),
          if (all.isEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 24, top: 8),
              child: Center(child: Text('No company data available', style: ProtoText.t3())),
            )
          else ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Company stays put, as the web pins it on the left.
                Container(
                  width: _companyW,
                  decoration: const BoxDecoration(border: Border(right: BorderSide(color: AppColors.line2))),
                  child: Column(
                    children: [
                      Container(
                        height: _headH,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        alignment: Alignment.centerLeft,
                        decoration: headLine,
                        child: Text('Company', style: th),
                      ),
                      for (var i = 0; i < rows.length; i++)
                        Container(
                          height: _rowH,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          decoration: rowLine(i),
                          child: Row(
                            children: [
                              _Initial(rows[i].company, size: 28),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  rows[i].company,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppText.sans(size: 12, weight: FontWeight.w700, color: AppColors.ink),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(children: [for (final c in _cols) head(c.$1, c.$2, c.$3)]),
                        for (var i = 0; i < rows.length; i++)
                          Container(
                            height: _rowH,
                            decoration: rowLine(i),
                            child: Row(
                              children: [
                                for (final c in _cols)
                                  Container(
                                    width: c.$3,
                                    padding: const EdgeInsets.symmetric(horizontal: 8),
                                    alignment: Alignment.centerLeft,
                                    child: _cell(c.$1, rows[i]),
                                  ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
              decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.line))),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Showing ${(page - 1) * size + 1} - ${(page - 1) * size + rows.length} of ${all.length}',
                      style: ProtoText.t3(),
                    ),
                  ),
                  if (pages > 1) ...[
                    IconButton(
                      tooltip: 'Previous page',
                      visualDensity: VisualDensity.compact,
                      onPressed: page > 1 ? () => setState(() => _page = page - 1) : null,
                      icon: const Icon(Icons.chevron_left_rounded, size: 20),
                    ),
                    Text('Page $page of $pages', style: ProtoText.t3()),
                    IconButton(
                      tooltip: 'Next page',
                      visualDensity: VisualDensity.compact,
                      onPressed: page < pages ? () => setState(() => _page = page + 1) : null,
                      icon: const Icon(Icons.chevron_right_rounded, size: 20),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
