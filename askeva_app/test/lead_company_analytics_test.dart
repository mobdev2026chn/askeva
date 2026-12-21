import 'package:askeva_app/api/dto.dart';
import 'package:askeva_app/widgets/lead_company_analytics.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// Leads › Dashboard › Overview, as on my.askeva.io: Conversion Funnel,
// Company Analytics and Detailed Company Performance from the dashboard's
// `funnelData` and `companyAnalytics`.
void main() {
  CompanyPerformanceDto company(String name, {int leads = 1, int converted = 0, double rate = 0, double value = 0, int agents = 1}) =>
      CompanyPerformanceDto(company: name, leads: leads, converted: converted, conversionRate: rate, value: value, agentCount: agents);

  test('reads a companyAnalytics row with the web fields', () {
    final c = CompanyPerformanceDto.fromJson({
      'company': 'Tunepath',
      'leads': 12,
      'converted': '3',
      'conversionRate': 25,
      'value': 125000.5,
      'agentCount': 2,
      'sourceCount': 3,
      'avgValue': 10416.7,
      'assignedAgents': ['a@x.com', ' b@x.com ', ''],
    });
    expect(c.converted, 3);
    expect(c.conversionRate, 25.0);
    expect(c.sourceCount, 3);
    expect(c.avgValue, 10416.7);
    expect(c.assignedAgents, ['a@x.com', 'b@x.com']);
    expect(CompanyPerformanceDto.fromJson({'company': 'X'}).assignedAgents, isEmpty);
  });

  test("formats values as the web does", () {
    expect(leadValueK(125000), '₹125.0k');
    expect(leadValueK(0), '₹0.0k');
    expect(leadGrouped(1234567), '12,34,567');
    expect(leadGrouped(1047.5), '1,047.5');
    expect(LeadCompanyAnalyticsCard.shortName('A very long company name here'), 'A very long company ...');
    expect(LeadCompanyAnalyticsCard.shortName('Short'), 'Short');
    expect(leadRateColor(61), LeadDashColors.dark1);
    expect(leadRateColor(31), LeadDashColors.primary);
    expect(leadRateColor(30), LeadDashColors.danger);
  });

  test('sorts by a column, either way', () {
    final data = [company('A', leads: 5), company('B', leads: 1), company('C', leads: 9)];
    expect(LeadCompanyPerformanceTable.sorted(data, null, true).map((c) => c.company), ['A', 'B', 'C']);
    expect(LeadCompanyPerformanceTable.sorted(data, CompanySort.leads, true).map((c) => c.company), ['B', 'A', 'C']);
    expect(LeadCompanyPerformanceTable.sorted(data, CompanySort.leads, false).map((c) => c.company), ['C', 'A', 'B']);
  });

  Future<void> pump(WidgetTester t, Widget child) async {
    await t.binding.setSurfaceSize(const Size(390, 2400));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(padding: const EdgeInsets.all(16), child: child))));
  }

  testWidgets('Conversion Funnel lists each stage, or says there is none', (t) async {
    await pump(
      t,
      LeadConversionFunnelCard(data: [
        FunnelPointDto(name: 'Total Leads', value: 1200),
        FunnelPointDto(name: 'Qualified', value: 480),
        FunnelPointDto(name: 'Converted', value: 96),
      ]),
    );
    expect(find.text('Conversion Funnel'), findsOneWidget);
    expect(find.text('Total Leads'), findsOneWidget);
    expect(find.text('1,200'), findsOneWidget);
    expect(find.text('Converted'), findsOneWidget);

    await pump(t, LeadConversionFunnelCard(data: [FunnelPointDto(name: 'Total Leads', value: 0)]));
    expect(find.text('No funnel data available'), findsOneWidget);
  });

  testWidgets('Company Analytics shows the first five companies', (t) async {
    final data = [
      for (var i = 1; i <= 7; i++)
        CompanyPerformanceDto(
          company: 'Company $i',
          leads: 10 * i,
          converted: i,
          conversionRate: 10.0 * i,
          value: 1500.0 * i,
          agentCount: 2,
          sourceCount: 3,
          avgValue: 1200.0 * i,
        ),
    ];
    await pump(t, LeadCompanyAnalyticsCard(data: data));
    expect(find.text('Company 1'), findsOneWidget);
    expect(find.text('Company 5'), findsOneWidget);
    expect(find.text('Company 6'), findsNothing);
    expect(find.text('₹1.5k'), findsOneWidget);
    expect(find.text('10 leads • 1 converted'), findsOneWidget);
    expect(find.text('3 sources • 2 agents'), findsNWidgets(5));
    expect(find.text('Avg: ₹1.2k'), findsOneWidget);
    expect(find.text('10.0% conversion'), findsOneWidget);

    await pump(t, const LeadCompanyAnalyticsCard(data: []));
    expect(find.text('No company data available'), findsOneWidget);
  });

  testWidgets('Detailed Company Performance pages by ten and sorts on a tap', (t) async {
    final data = [for (var i = 1; i <= 12; i++) company('Co $i', leads: i, value: 1000.0 * i, rate: 5.0 * i)];
    await pump(t, LeadCompanyPerformanceTable(data: data));
    for (final h in ['Company', 'Leads', 'Converted', 'Conversion Rate', 'Total Value', 'Agents']) {
      expect(find.text(h), findsOneWidget, reason: h);
    }
    expect(find.text('Co 1'), findsOneWidget);
    expect(find.text('Co 11'), findsNothing);
    expect(find.text('Showing 1 - 10 of 12'), findsOneWidget);
    expect(find.text('₹1,000'), findsOneWidget);

    await t.tap(find.byTooltip('Next page'));
    await t.pump();
    expect(find.text('Co 11'), findsOneWidget);
    expect(find.text('Showing 11 - 12 of 12'), findsOneWidget);

    // Leads: ascending (back to page 1), then descending.
    await t.tap(find.text('Leads'));
    await t.pump();
    expect(find.text('Co 1'), findsOneWidget);
    await t.tap(find.text('Leads'));
    await t.pump();
    expect(find.text('Co 12'), findsOneWidget);
    expect(find.text('Co 1'), findsNothing);
  });
}
