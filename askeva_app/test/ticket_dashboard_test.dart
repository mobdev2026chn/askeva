import 'dart:convert';

import 'package:askeva_app/api/app_scope.dart';
import 'package:askeva_app/api/session.dart';
import 'package:askeva_app/api/ticket_dashboard.dart';
import 'package:askeva_app/screens/ticketing_screen.dart';
import 'package:askeva_app/shell/app_nav.dart';
import 'package:askeva_app/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Sheet 4 bugs 079–086 and 088: the Ticketing Dashboard follows the web's
// rules (exact statuses, "medium" priority, real departments, top agents plus
// "Others", every agent in the summary, and a tap breakdown on the trends).

Map<String, dynamic> _t(String id, String status, String assignedTo,
        {String priority = 'Low', String? dept, DateTime? created, DateTime? completed, DateTime? assigned}) =>
    {
      'ticketId': id,
      'status': status,
      'assignedTo': assignedTo,
      'priority': priority,
      'department_field': ?dept,
      'createdDate': (created ?? DateTime(2026, 12, 9, 10)).toUtc().toIso8601String(),
      if (completed != null) 'completedDate': completed.toUtc().toIso8601String(),
      if (assigned != null) 'assignedDate': assigned.toUtc().toIso8601String(),
    };

/// admin 12 tickets, saranya 11, test1 4, Madhan 3, mac 2.
List<Map<String, dynamic>> _agentTickets() => [
      for (var i = 0; i < 12; i++) _t('A$i', i < 3 ? 'Complete' : 'Pending', 'admin'),
      for (var i = 0; i < 11; i++) _t('S$i', i < 2 ? 'Complete' : 'Assigned', 'saranya velusamy'),
      for (var i = 0; i < 4; i++) _t('T$i', i < 1 ? 'Complete' : 'In Progress', 'test1'),
      for (var i = 0; i < 3; i++) _t('M$i', 'Pending', 'Madhan'),
      for (var i = 0; i < 2; i++) _t('C$i', 'Created', 'mac'),
    ];

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 10; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await t.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  group('overview figures', () {
    test('counts exact statuses and invents nothing (086)', () {
      final tickets = [
        _t('1', 'Assigned', 'a'),
        _t('2', 'Created', 'a'),
        _t('3', 'Complete', 'a'),
        _t('4', 'Pending', 'a'),
        _t('5', 'Awaiting Customer Response', 'a'),
        _t('6', 'In Progress', 'a'),
      ];
      final c = TicketOverviewCounts.of(tickets);
      expect(c.total, 6);
      expect(c.assigned, 1, reason: '"Created" is not counted as Assigned');
      expect(c.completed, 1);
      expect(c.pending, 1);
      expect(c.awaiting, 1);
      expect(c.inProgress, 1);
      expect(c.reopened, 0);

      final none = TicketOverviewCounts.of(const []);
      expect([none.total, none.assigned, none.pending, none.completed], [0, 0, 0, 0]);
    });

    test('a date range keeps tickets created from its first to its last day', () {
      final tickets = [
        _t('in1', 'Pending', 'a', created: DateTime(2026, 12, 1, 0, 5)),
        _t('in2', 'Pending', 'a', created: DateTime(2026, 12, 10, 23, 50)),
        _t('out1', 'Pending', 'a', created: DateTime(2026, 11, 30, 23, 59)),
        _t('out2', 'Pending', 'a', created: DateTime(2026, 12, 11, 0, 1)),
      ];
      final kept = ticketsInRange(tickets, DateTimeRange(start: DateTime(2026, 12, 1), end: DateTime(2026, 12, 10)));
      expect(kept.map((t) => t['ticketId']), ['in1', 'in2']);
      expect(ticketsInRange(tickets, null), hasLength(4));
    });

    test('Priority Distribution counts "medium" the way the web does (079)', () {
      final p = ticketPriorityCounts([
        _t('1', 'Pending', 'a', priority: 'medium'),
        _t('2', 'Pending', 'a', priority: 'medium'),
        _t('3', 'Pending', 'a', priority: 'Critical'),
        _t('4', 'Pending', 'a', priority: 'Low'),
        _t('5', 'Pending', 'a', priority: 'Medium'),
      ]);
      expect(p, {'Critical': 1, 'High': 0, 'Medium': 2, 'Low': 1});
      expect(ticketPriorityCounts(const []), {'Critical': 0, 'High': 0, 'Medium': 0, 'Low': 0});
    });

    test('Department Breakdown lists only real departments (080, 081)', () {
      final rows = ticketDepartmentBreakdown([
        _t('1', 'Complete', 'a', dept: 'Sales'),
        _t('2', 'Pending', 'a', dept: 'Sales'),
        _t('3', 'Pending', 'a', dept: 'test'),
        _t('4', 'Complete', 'a'),
      ]);
      expect(rows.map((r) => r.name), ['Sales', 'test', 'Unassigned']);
      expect([rows[0].total, rows[0].opened, rows[0].completed, rows[0].rate], [2, 1, 1, 50]);
      expect([rows[2].total, rows[2].completed, rows[2].rate], [1, 1, 100]);
      expect(ticketDepartmentBreakdown(const []), isEmpty);
    });
  });

  group('agent performance', () {
    test('the chart keeps the top agents with 10+ tickets and groups the rest as Others (084, 085)', () {
      final chart = ticketAgentChart(_agentTickets(), const []);
      expect(chart.map((a) => a.agent), ['admin', 'saranya velusamy', 'Others']);
      expect([chart[0].total, chart[0].completed, chart[0].open, chart[0].rate], [12, 3, 9, 25.0]);
      final others = chart.last;
      expect(others.isGrouped, isTrue);
      expect([others.total, others.completed, others.open], [9, 1, 8]);
      expect(others.rate, 11.1);
    });

    test('the server\'s per-agent totals are used when it sends them', () {
      final chart = ticketAgentChart(_agentTickets(), [
        {'_id': 'admin', 'totalTickets': 43, 'completedTickets': 8},
        {'_id': 'saranya velusamy', 'totalTickets': 17, 'completedTickets': 2},
        {'_id': 'test1', 'totalTickets': 4, 'completedTickets': 1},
      ]);
      expect(chart.map((a) => a.agent), ['admin', 'saranya velusamy', 'Others']);
      expect(chart.first.rate, 18.6);
      expect(chart.last.total, 4);
    });

    test('the summary lists every assigned person (082)', () {
      final rows = ticketAgentSummaries([
        ..._agentTickets(),
        _t('X', 'Complete', 'Madhan', created: DateTime(2026, 12, 1, 9), assigned: DateTime(2026, 12, 1, 10), completed: DateTime(2026, 12, 2, 12, 30)),
      ]);
      expect(rows.map((r) => r.agent), ['admin', 'saranya velusamy', 'test1', 'Madhan', 'mac']);
      final madhan = rows.firstWhere((r) => r.agent == 'Madhan');
      expect(madhan.total, 4);
      expect(madhan.completed, 1);
      expect(madhan.avgDuration, '1d 2h 30m');
      expect(madhan.latestCompleted, formatTicketDateTime(DateTime(2026, 12, 2, 12, 30)));
      expect(rows.firstWhere((r) => r.agent == 'mac').avgDuration, 'N/A');
    });
  });

  test('Ticket Trends count each status on the web\'s date (088)', () {
    final now = DateTime(2026, 12, 11, 15);
    final tickets = [
      _t('1', 'Complete', 'a', created: DateTime(2026, 12, 5, 9), completed: DateTime(2026, 12, 10, 11)),
      _t('2', 'Assigned', 'a', created: DateTime(2026, 12, 10, 9), assigned: DateTime(2026, 12, 11, 8)),
      _t('3', 'Pending', 'a', created: DateTime(2026, 12, 11, 9)),
    ];
    final week = ticketTrends(tickets, TicketTrendPeriod.last7Days, now: now);
    expect(week.map((p) => p.label), ['05/12', '06/12', '07/12', '08/12', '09/12', '10/12', '11/12']);
    expect(week.first.counts['Total Tickets'], 1);
    expect(week[5].counts['Completed'], 1, reason: 'completed on the 10th');
    expect(week[5].counts['Total Tickets'], 1);
    expect(week[6].counts['Assigned'], 1, reason: 'assigned on the 11th');
    expect(week[6].counts['Pending'], 1);
    expect(week[6].total, 1);

    final today = ticketTrends(tickets, TicketTrendPeriod.today, now: now);
    expect(today, hasLength(24));
    expect(today[9].total, 1);

    final month = ticketTrends(tickets, TicketTrendPeriod.last28Days, now: now);
    // Weeks start on Sunday, as on the web: the 6th of December 2026.
    expect(month.map((p) => p.label), ['Week 1 (15/11)', 'Week 2 (22/11)', 'Week 3 (29/11)', 'Week 4 (06/12)']);
    expect(month.last.total, 2);
    expect(month[2].total, 1);
  });

  testWidgets('the dashboard shows the web\'s figures, Others and every agent; no agent filter (082–085, 088)', (t) async {
    SharedPreferences.setMockInitialValues({});
    await t.binding.setSurfaceSize(const Size(430, 3200));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final now = DateTime.now();
    final tickets = [
      ..._agentTickets(),
      _t('D1', 'Pending', 'admin', priority: 'medium', dept: 'Sales', created: DateTime(now.year, now.month, now.day, 9)),
    ];

    await http.runWithClient(() async {
      await t.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: AppScope(
            services: AppServices(Session()),
            child: AppNav(current: AppRoute.ticketing, goTo: (_) {}, openDrawer: () {}, toast: (_) {}, child: const TicketingScreen()),
          ),
        ),
      ));
      await _settle(t);

      // Overview: real numbers only, one Department Breakdown.
      expect(find.text('Total Tickets'), findsWidgets);
      expect(find.text('${tickets.length}'), findsWidgets);
      expect(find.text('Department Breakdown'), findsOneWidget);
      expect(find.text('Sales'), findsOneWidget);
      expect(find.text('Operations'), findsNothing);
      expect(find.text('1597'), findsNothing);

      // Ticket Trends: the latest point's breakdown shows, and a tap changes it.
      final breakdown = find.byKey(const ValueKey('trend-breakdown'));
      expect(breakdown, findsOneWidget);
      for (final s in kTicketTrendSeries) {
        expect(find.descendant(of: breakdown, matching: find.text(s)), findsOneWidget);
      }
      await t.tap(find.byKey(const ValueKey('trend-bar-0')));
      await t.pump();
      final firstDay = DateTime(now.year, now.month, now.day - 6);
      expect(
        find.descendant(of: breakdown, matching: find.text('${firstDay.day.toString().padLeft(2, '0')}/${firstDay.month.toString().padLeft(2, '0')}')),
        findsOneWidget,
      );

      // Agent Performance.
      await t.tap(find.text('Agent Performance'));
      await _settle(t);
      expect(find.text('All Agents'), findsNothing);
      expect(find.text('Others'), findsWidgets);
      for (final a in ['admin', 'saranya velusamy', 'test1', 'Madhan', 'mac']) {
        expect(find.text(a), findsWidgets, reason: '$a missing from the summary');
      }
      expect(find.text('Latest Created Date'), findsNWidgets(5));

      await t.tap(find.byKey(const ValueKey('agent-bar-Others')));
      await t.pump();
      final detail = t.widget<Text>(find.byKey(const ValueKey('agent-chart-detail'))).data!;
      expect(detail, 'Others · Total 9 · Completed 1 · Open 8 · Completion Rate 11.1%');
    }, () => MockClient((req) async {
          if (req.url.path.endsWith('/ticketing/dashboard')) {
            return http.Response(jsonEncode({'data': {'tickets': tickets, 'agentPerformance': []}}), 200);
          }
          return http.Response('{}', 200);
        }));
    await t.pump(const Duration(seconds: 4));
  });
}
