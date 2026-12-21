import 'package:askeva_app/api/dto.dart';
import 'package:askeva_app/widgets/lead_trend_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('y ticks match the web (recharts nice ticks)', () {
    expect(trendAxisTicks(34), [0, 9, 18, 27, 36]); // the web's screenshot
    expect(trendAxisTicks(7), [0, 2, 4, 6, 8]);
    expect(trendAxisTicks(1), [0, 1, 2, 3, 4]);
    expect(trendAxisTicks(0), [0, 1, 2, 3, 4]);
    expect(trendAxisTicks(120), [0, 30, 60, 90, 120]);
  });

  test('x labels never crowd and always keep the last day', () {
    final idx = trendLabelIndices(30, 300);
    expect(idx.last, 29);
    for (var i = 1; i < idx.length; i++) {
      expect((idx[i] - idx[i - 1]) * 300 / 29, greaterThanOrEqualTo(40));
    }
  });

  testWidgets('tapping a day shows its date and leads, like the web hover', (t) async {
    final trend = [
      for (var d = 18; d <= 30; d++) TrendPointDto(date: 'Nov $d', leads: 0),
      for (var d = 1; d <= 14; d++) TrendPointDto(date: 'Dec ${d.toString().padLeft(2, '0')}', leads: 0),
      TrendPointDto(date: 'Dec 15', leads: 34),
      TrendPointDto(date: 'Dec 16', leads: 0),
    ];
    await t.pumpWidget(MaterialApp(home: Scaffold(body: SizedBox(width: 360, child: LeadTrendChart(trend: trend)))));
    expect(find.text('No trend data available'), findsNothing);
    expect(find.byKey(const ValueKey('trend-tooltip')), findsNothing);

    // Dec 15 is the second-to-last point: tap where it sits.
    final box = t.getRect(find.byKey(const ValueKey('trend-chart')));
    const left = 34.0, right = 10.0;
    final x = box.left + left + (box.width - left - right) * (trend.length - 2) / (trend.length - 1);
    await t.tapAt(Offset(x, box.center.dy));
    await t.pump();
    expect(find.text('Dec 15'), findsOneWidget);
    expect(find.text('leads : 34'), findsOneWidget);

    // Tapping the same day again hides it.
    await t.tapAt(Offset(x, box.center.dy));
    await t.pump();
    expect(find.byKey(const ValueKey('trend-tooltip')), findsNothing);
    expect(find.text('-71%'), findsNothing);
  });
}
