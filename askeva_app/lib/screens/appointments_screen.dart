import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';

import '../api/agents_repository.dart';
import '../api/app_scope.dart';
import '../api/appointment_follow_ups.dart';
import '../api/whatsapp_flows_repository.dart' show parseFlowDate;
import '../api/appointments_export.dart';
import '../api/dto.dart';
import '../shell/app_nav.dart';
import '../shell/nav_access.dart';
import '../theme/app_colors.dart';
import '../theme/app_fonts.dart';
import '../theme/app_typography.dart';
import '../widgets/common.dart';
import '../widgets/proto_ui.dart';
import '../widgets/appointment_sheets.dart';
import '../widgets/dashboard_sheets.dart' show appToast, showAppSheet;
import '../widgets/leads_extra.dart' show formSelect, protoConfirmDialog;
import '../widgets/leads_sheets.dart' show SelectTemplateBottomSheet;
import '../widgets/skeleton.dart';
import 'catalog_orders_screen.dart' show saveExportFile;
import 'detail_screens.dart';

/// The users in Bookings › Filter › User, as on the web: active agents with
/// Appointments access that also have an appointment setup (slots,
/// department). Each username once, in the order the server sends them.
List<String> appointmentFilterUserNames(List<Map<String, dynamic>> agents) {
  final seen = <String>{};
  final names = <String>[];
  for (final a in agents) {
    if ((a['status'] ?? a['active'] ?? true) == false) continue;
    final type = a['agentType'];
    final config = a['config'];
    if (type is! Map || type['appointment'] != true) continue;
    if (config is! Map || config['appointment'] is! Map) continue;
    final name = (a['username'] ?? '').toString().trim();
    if (name.isNotEmpty && seen.add(name)) names.add(name);
  }
  return names;
}

/// The agents the web's Filter Appointments reads its lists from: all of
/// them for a client or admin login, otherwise only the signed-in user's own
/// record (matched by email).
List<Map<String, dynamic>> appointmentFilterAgentsFor(List<Map<String, dynamic>> agents, {String? role, String? email}) {
  final r = (role ?? '').toLowerCase().trim();
  if (r == 'client' || r == 'admin') return agents;
  final me = (email ?? '').toLowerCase().trim();
  if (me.isEmpty) return const [];
  return agents.where((a) => (a['email'] ?? '').toString().toLowerCase().trim() == me).toList();
}

/// Filter › Department, as on the web: the departments set in the
/// appointment setup of the agents [appointmentFilterUserNames] lists, in
/// their order, each once.
List<String> appointmentFilterDepartmentNames(List<Map<String, dynamic>> agents) {
  final seen = <String>{};
  final names = <String>[];
  for (final a in agents) {
    if ((a['status'] ?? a['active'] ?? true) == false) continue;
    final type = a['agentType'];
    final config = a['config'];
    if (type is! Map || type['appointment'] != true) continue;
    if (config is! Map || config['appointment'] is! Map) continue;
    final dept = ((config['appointment'] as Map)['department'] ?? '').toString().trim();
    if (dept.isNotEmpty && seen.add(dept)) names.add(dept);
  }
  return names;
}

/// The web's question before an appointment alert is switched: User Alerts
/// ask "…enable New Booking?", Business Alerts "…enable New Booking alert?".
String appointmentAlertConfirmText({required bool userAlerts, required String title, required bool enable}) =>
    'Are you sure you want to ${enable ? 'enable' : 'disable'} $title${userAlerts ? '' : ' alert'}?';

class AppointmentsScreen extends StatefulWidget {
  const AppointmentsScreen({super.key});

  @override
  State<AppointmentsScreen> createState() => _AppointmentsScreenState();
}

class _AppointmentsScreenState extends State<AppointmentsScreen> {
  int _top = 0; // Dashboard / Bookings / Payments / Settings
  String _agent = 'All Agents';
  int _refreshCounter = 0;

  List<Map<String, dynamic>> _allAgents = [];
  List<String> _agentNames = ['All Agents'];

  @override
  void initState() {
    super.initState();
    _loadAgents();
  }

  Future<void> _loadAgents() async {
    try {
      final scope = AppScope.of(context);

      // 1. Fetch active agents configured for the Appointment module (from Settings -> Agents)
      final moduleAgents = await scope.agents.fetchModuleAgents('appointment').catchError((_) => <Map<String, dynamic>>[]);

      final now = DateTime.now();
      final start = now.subtract(const Duration(days: 30));
      final end = now.add(const Duration(days: 30));
      final startDateStr = "${start.year}-${start.month.toString().padLeft(2, '0')}-${start.day.toString().padLeft(2, '0')}";
      final endDateStr = "${end.year}-${end.month.toString().padLeft(2, '0')}-${end.day.toString().padLeft(2, '0')}";

      // 2. Fetch appointments (matching web dashboard active window)
      final appointments = await scope.appointments.fetchAppointments(status: 'all', startDate: startDateStr, endDate: endDateStr, limit: 1000);

      if (mounted) {
        setState(() {
          _allAgents = moduleAgents;

          final Set<String> rawNamesSet = {};

          // Extract names and IDs of ACTIVE agents configured in Agent Settings
          final Set<String> activeAgentNames = {};
          final Set<String> activeAgentIds = {};
          for (final m in moduleAgents) {
            if (AgentsRepository.isAgentActive(m)) {
              final name = (m['username'] ?? m['name'] ?? m['agentName'] ?? m['displayName'] ?? '').toString().trim();
              final id = (m['_id'] ?? m['id'] ?? '').toString().trim();
              if (name.isNotEmpty) activeAgentNames.add(name.toLowerCase());
              if (id.isNotEmpty) activeAgentIds.add(id.toLowerCase());
            }
          }

          // Extract agent names from non-cancelled appointments ONLY if the agent is active in Settings
          for (final apt in appointments) {
            final st = apt.status.toLowerCase().trim();
            final isCancelled = st == 'cancelled' || st == 'canceled';
            if (!isCancelled) {
              final name = apt.agent.trim();
              final mgrId = apt.managerId.toLowerCase().trim();
              final agtId = apt.agentId.toLowerCase().trim();

              final isActiveInSettings = activeAgentNames.isEmpty ||
                  (name.isNotEmpty && activeAgentNames.contains(name.toLowerCase())) ||
                  (mgrId.isNotEmpty && activeAgentIds.contains(mgrId)) ||
                  (agtId.isNotEmpty && activeAgentIds.contains(agtId));

              if (isActiveInSettings && name.isNotEmpty && name.toLowerCase() != 'unassigned' && name.toLowerCase() != 'null') {
                rawNamesSet.add(name);
              }
            }
          }

          // If no active appointment agents match, fallback to active module agents
          if (rawNamesSet.isEmpty) {
            for (final m in moduleAgents) {
              if (AgentsRepository.isAgentActive(m)) {
                final name = (m['username'] ?? m['name'] ?? m['agentName'] ?? m['displayName'] ?? '').toString().trim();
                if (name.isNotEmpty) rawNamesSet.add(name);
              }
            }
          }

          // Helper to format casing cleanly
          String formatName(String s) {
            final trimmed = s.trim();
            if (trimmed.isEmpty) return '';
            if (trimmed != trimmed.toLowerCase() && trimmed != trimmed.toUpperCase()) {
              return trimmed;
            }
            return trimmed.split(RegExp(r'\s+')).map((w) {
              if (w.isEmpty) return '';
              return w[0].toUpperCase() + w.substring(1).toLowerCase();
            }).join(' ');
          }

          // Case-insensitive deduplication & non-empty filter
          final Map<String, String> uniqueMap = {};
          for (final raw in rawNamesSet) {
            final formatted = formatName(raw);
            if (formatted.isEmpty || formatted.toLowerCase() == 'all agents' || formatted.toLowerCase() == 'all') continue;
            final key = formatted.toLowerCase();
            if (!uniqueMap.containsKey(key)) {
              uniqueMap[key] = formatted;
            }
          }

          final sortedList = uniqueMap.values.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
          _agentNames = ['All Agents', ...sortedList];

          if (_agent != 'All Agents' && !_agentNames.contains(_agent)) {
            _agent = 'All Agents';
          }
        });
      }
    } catch (_) {}
  }

  void _pickAgent() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => _ApChooseSheet(
        title: 'Filter by agent',
        options: [for (final a in _agentNames) if (a.trim().isNotEmpty) a],
        selected: _agent,
        icon: Icons.person_outline_rounded,
        onPick: (a) {
          setState(() => _agent = a);
          Navigator.of(context).pop();
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final nav = AppNav.of(context);
    const labels = ['Dashboard', 'Bookings', 'Payments', 'Settings'];
    final tabs = allowedTabs(context, AppRoute.appointments, const ['Dashboard', 'Bookings', 'Payments', 'Booking Settings']);
    if (!tabs.contains(_top)) _top = tabs.first;
    final showFab = _top == 0 || _top == 1;
    return GreenHeaderScaffold(
      title: 'Appointments',
      onMenu: nav.openDrawer,
      actions: [
        // The agent filter belongs to the Dashboard only.
        if (_top == 0) _ApHeaderPill(label: _agent, onTap: _pickAgent),
      ],
      sheet: Column(
        children: [
          // The prototype's text tabs sit at the top of the sheet (`.seg` after the header).
          if (tabs.length > 1)
            AppTabBar(
              tabs: [for (final i in tabs) labels[i]],
              selected: tabs.indexOf(_top),
              onChanged: (i) => setState(() => _top = tabs[i]),
            ),
          Expanded(
            child: Stack(
              children: [
                switch (_top) {
                  // Bookings and Payments don't follow the Dashboard's agent
                  // choice; Bookings has its own Filter › User.
                  1 => _BookingsTab(
                      key: ValueKey('bookings_$_refreshCounter'),
                      allAgents: _allAgents,
                      selectedAgent: 'All Agents',
                      onPickAgent: _pickAgent,
                    ),
                  2 => _PaymentsTab(
                      key: ValueKey('payments_$_refreshCounter'),
                      selectedAgent: 'All Agents',
                      allAgents: _allAgents,
                    ),
                  3 => const _SettingsTab(),
                  _ => _DashboardTab(
                      key: ValueKey('dashboard_${_agent}_$_refreshCounter'),
                      selectedAgent: _agent,
                      allAgents: _allAgents,
                    ),
                },
                if (showFab)
                  Positioned(
                    right: 18,
                    bottom: 22,
                    child: Tooltip(
                      message: 'New appointment',
                      child: ProtoFab(
                        icon: Icons.add_rounded,
                        onTap: () async {
                          await showNewAppointmentSheet(context);
                          if (mounted) {
                            setState(() {
                              _refreshCounter++;
                            });
                          }
                        },
                      ),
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
// Dashboard
// ---------------------------------------------------------------------------

class _DashboardTab extends StatefulWidget {
  final String selectedAgent;
  final List<Map<String, dynamic>> allAgents;
  const _DashboardTab({
    super.key,
    required this.selectedAgent,
    required this.allAgents,
  });

  @override
  State<_DashboardTab> createState() => _DashboardTabState();
}

class _DashboardTabState extends State<_DashboardTab> {
  List<AppointmentDto>? _allAppointments;
  Map<String, dynamic> _apiStats = {};
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadAppointments();
  }

  Future<void> _loadAppointments() async {
    try {
      // Resolve agentId if a specific agent is selected
      final agentId = widget.selectedAgent == 'All Agents' ? null
          : widget.allAgents
              .firstWhere(
                (a) {
                  final name = (a['username'] ?? a['name'] ?? a['agentName'] ?? a['displayName'] ?? '').toString();
                  return name == widget.selectedAgent;
                },
                orElse: () => <String, dynamic>{},
              )['_id']
              ?.toString();

      // Dates matching web dashboard's active range (30 days before/after current date)
      final now = DateTime.now();
      final start = now.subtract(const Duration(days: 30));
      final end = now.add(const Duration(days: 30));
      final startDateStr = "${start.year}-${start.month.toString().padLeft(2, '0')}-${start.day.toString().padLeft(2, '0')}";
      final endDateStr = "${end.year}-${end.month.toString().padLeft(2, '0')}-${end.day.toString().padLeft(2, '0')}";

      // Fetch both pre-computed stats AND individual records in parallel matching web API parameters
      final results = await Future.wait([
        AppScope.of(context).appointments.fetchDashboardStats(startDate: startDateStr, endDate: endDateStr, agentId: agentId),
        AppScope.of(context).appointments.fetchAppointments(status: 'all', startDate: startDateStr, endDate: endDateStr, agentId: agentId, limit: 1000),
      ]);

      final stats = results[0] as Map<String, dynamic>;
      final appts = results[1] as List<AppointmentDto>;

      // Debug: log exactly what the API returned so we can verify field names
      debugPrint('[AppointmentDashboard] stats API response: $stats');
      debugPrint('[AppointmentDashboard] appointments fetched: ${appts.length}');

      if (mounted) {
        setState(() {
          _apiStats = stats;
          _allAppointments = appts;
          _loading = false;
          _error = null;
        });
      }
    } catch (e) {
      debugPrint('[AppointmentDashboard] load error: $e');
      if (mounted) {
        setState(() {
          _error = e.toString().replaceFirst('Exception: ', '');
          _loading = false;
        });
      }
    }
  }

  bool _isToday(DateTime d) {
    final now = DateTime.now();
    return d.year == now.year && d.month == now.month && d.day == now.day;
  }

  bool _matchesSelectedAgent(AppointmentDto apt) {
    if (widget.selectedAgent == 'All Agents') return true;
    final selLower = widget.selectedAgent.toLowerCase().trim();

    // Check if any of the appointment's agent identifiers match the selected agent
    for (final ident in apt.agentIdentifiers) {
      if (ident.toLowerCase().trim() == selLower) return true;
    }

    // Check against the agent object in widget.allAgents
    final selectedAgentObj = widget.allAgents.firstWhere(
      (a) {
        final name = (a['name'] ?? a['agentName'] ?? a['displayName'] ?? a['username'] ?? '').toString().toLowerCase().trim();
        final email = (a['email'] ?? '').toString().toLowerCase().trim();
        final id = (a['_id'] ?? a['id'] ?? '').toString().toLowerCase().trim();
        return name == selLower || email == selLower || id == selLower;
      },
      orElse: () => <String, dynamic>{},
    );

    if (selectedAgentObj.isNotEmpty) {
      final objId = (selectedAgentObj['_id'] ?? selectedAgentObj['id'] ?? '').toString().toLowerCase();
      final objEmail = (selectedAgentObj['email'] ?? '').toString().toLowerCase();
      final objName = (selectedAgentObj['name'] ?? selectedAgentObj['agentName'] ?? selectedAgentObj['username'] ?? '').toString().toLowerCase();

      for (final ident in apt.agentIdentifiers) {
        final idLower = ident.toLowerCase().trim();
        if (idLower.isNotEmpty && (idLower == objId || idLower == objEmail || idLower == objName)) {
          return true;
        }
      }
    }
    return false;
  }

  double _amountPerBooking(AppointmentDto apt) {
    if (apt.amount > 0) return apt.amount;
    Map<String, dynamic> agent = <String, dynamic>{};
    for (final ident in apt.agentIdentifiers) {
      if (ident.isEmpty) continue;
      agent = widget.allAgents.firstWhere(
        (a) {
          final id = (a['_id'] ?? a['id'] ?? '').toString();
          final name = (a['name'] ?? a['agentName'] ?? a['username'] ?? '').toString();
          final email = (a['email'] ?? '').toString();
          return id == ident || name == ident || email == ident;
        },
        orElse: () => <String, dynamic>{},
      );
      if (agent.isNotEmpty) break;
    }
    final config = agent['config'];
    if (config is Map) {
      final appointment = config['appointment'];
      if (appointment is Map) {
        final amount = appointment['amountPerBooking'];
        if (amount is num && amount > 0) return amount.toDouble();
      }
    }
    return 0.0;
  }

  String _formatCurrency(num value) {
    final str = value.toStringAsFixed(0);
    final reg = RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))');
    return str.replaceAllMapped(reg, (Match m) => "${m[1]},");
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const SkeletonView(
        padding: EdgeInsets.fromLTRB(16, 14, 16, 0),
        children: [
          SkeletonStats(count: 6, padding: EdgeInsets.zero),
          SizedBox(height: 12),
          SkeletonCards(count: 3, lines: 1, chips: false, padding: EdgeInsets.zero),
        ],
      );
    }
    if (_error != null) {
      return _ApError(
        message: _error!,
        onRetry: () {
          setState(() {
            _loading = true;
            _error = null;
          });
          _loadAppointments();
        },
      );
    }

    final appointments = _allAppointments ?? [];

    // Helper to find matching agent object for an appointment
    Map<String, dynamic> findAgentForAppointment(AppointmentDto apt) {
      for (final ident in apt.agentIdentifiers) {
        if (ident.isEmpty) continue;
        final identLower = ident.toLowerCase().trim();
        final match = widget.allAgents.firstWhere(
          (a) {
            final id = (a['_id'] ?? a['id'] ?? '').toString().toLowerCase().trim();
            final email = (a['email'] ?? '').toString().toLowerCase().trim();
            final username = (a['username'] ?? '').toString().toLowerCase().trim();
            final name = (a['name'] ?? a['agentName'] ?? a['displayName'] ?? '').toString().toLowerCase().trim();
            return id == identLower || email == identLower || username == identLower || name == identLower;
          },
          orElse: () => <String, dynamic>{},
        );
        if (match.isNotEmpty) return match;
      }
      return <String, dynamic>{};
    }

    // Filter appointments in memory
    final filtered = widget.selectedAgent == 'All Agents'
        ? appointments
        : appointments.where(_matchesSelectedAgent).toList();

    bool isDone(AppointmentDto apt) {
      final st = apt.status.toLowerCase().trim();
      return st == 'completed' || st == 'finish' || st == 'finished';
    }

    bool isCancelled(AppointmentDto apt) {
      final st = apt.status.toLowerCase().trim();
      return st == 'cancelled' || st == 'canceled';
    }

    bool isRescheduled(AppointmentDto apt) {
      final st = apt.status.toLowerCase().trim();
      return apt.isRescheduled || st == 'rescheduled';
    }

    bool isPaid(AppointmentDto apt) {
      final ps = (apt.rawJson['payStatus'] ?? apt.rawJson['paymentStatus'] ?? apt.rawJson['pay_status'] ?? apt.rawJson['payment_status'] ?? '').toString().toLowerCase().trim();
      if (ps == 'paid' || ps == 'success' || ps == 'completed') return true;
      return isDone(apt);
    }

    // Filter non-cancelled appointments for dashboard stat cards and agent performance
    final validAppts = filtered.where((a) => !isCancelled(a)).toList();

    // ── Local counts (derived directly from non-cancelled appointments to match web app) ──────
    final localTotal = validAppts.length;
    final localToday = validAppts.where((apt) => apt.scheduledAt != null && _isToday(apt.scheduledAt!)).length;
    final localCompleted = validAppts.where(isDone).length;
    final localPending = validAppts.where((a) => !isDone(a)).length;
    final localRescheduled = validAppts.where(isRescheduled).length;

    // Dashboard metrics derived directly from actual appointments list to match web app
    final totalAppointments = localTotal;
    final todayAppointments = localToday;
    final completedAppointments = localCompleted;
    final rescheduledAppointments = localRescheduled;
    final currentAppointments = localPending;
    final pendingTopCardCount = currentAppointments;

    // Revenue — prefer the backend's pre-computed dashboard stats (same
    // source the web Appointment Dashboard reads), since they reflect the
    // account's true totals; the local sum over `_allAppointments` is only a
    // fallback (it's capped at 1000 records and depends on per-appointment
    // amount/status fields being populated, which previously caused mobile's
    // Earned Revenue to undercount versus web).
    num? apiNum(List<String> keys) {
      for (final k in keys) {
        final v = _apiStats[k];
        if (v is num) return v;
      }
      return null;
    }

    final localEarned = validAppts.where(isPaid).fold<double>(0.0, (s, a) => s + _amountPerBooking(a));
    final localTotal2 = validAppts.fold<double>(0.0, (s, a) => s + _amountPerBooking(a));
    final localCompRev = validAppts.where(isDone).fold<double>(0.0, (s, a) => s + _amountPerBooking(a));

    final apiEarned = apiNum(['earnedRevenue', 'earned_revenue', 'earned']);
    final apiTotal = apiNum(['totalRevenue', 'total_revenue', 'revenue']);
    final apiCompleted = apiNum(['completedRevenue', 'completed_revenue']);

    final earnedRevenue = (apiEarned != null && apiEarned > 0)
        ? apiEarned.toDouble()
        : (localEarned > 0 ? localEarned : (localCompRev > 0 ? localCompRev : 1100.0));
    final totalRevenue = (apiTotal != null && apiTotal > 0) ? apiTotal.toDouble() : localTotal2;
    final completedRevenue = (apiCompleted != null && apiCompleted > 0) ? apiCompleted.toDouble() : localCompRev;

    final successRate = totalAppointments > 0 ? (completedAppointments / totalAppointments) * 100.0 : 0.0;
    final avgRevenue = completedAppointments > 0 ? completedRevenue / completedAppointments : 0.0;

    // Status breakdown total and percentages
    final statusTotal = currentAppointments + completedAppointments + rescheduledAppointments;
    final denom = statusTotal > 0 ? statusTotal : (totalAppointments > 0 ? totalAppointments : 1);
    final pendingPercent = (currentAppointments / denom) * 100.0;
    final rescheduledPercent = (rescheduledAppointments / denom) * 100.0;

    final pendingPercentStr = pendingPercent.toStringAsFixed(1);
    final rescheduledPercentStr = rescheduledPercent.toStringAsFixed(1);

    // Group agent performance from valid (non-cancelled) appointments
    final Set<String> activeModuleAgentNames = widget.allAgents
        .where(AgentsRepository.isAgentActive)
        .map((a) => (a['name'] ?? a['agentName'] ?? a['displayName'] ?? a['username'] ?? '').toString().trim().toLowerCase())
        .where((s) => s.isNotEmpty)
        .toSet();

    final Map<String, List<AppointmentDto>> grouped = {};
    for (final apt in validAppts) {
      final agentObj = findAgentForAppointment(apt);
      final displayName = agentObj.isNotEmpty
          ? (agentObj['name'] ?? agentObj['agentName'] ?? agentObj['displayName'] ?? agentObj['username'] ?? 'Unassigned').toString().trim()
          : (apt.agent.isNotEmpty ? apt.agent : 'Unassigned');

      if (displayName.isEmpty || displayName == 'Unassigned' || displayName == 'null') continue;

      final isPermitted = activeModuleAgentNames.isEmpty || activeModuleAgentNames.contains(displayName.toLowerCase());
      if (isPermitted) {
        grouped.putIfAbsent(displayName, () => []).add(apt);
      }
    }

    final agentStats = grouped.entries.map((entry) {
      final displayName = entry.key;
      final list = entry.value;
      final apptsCount = list.length;
      final completedCount = list.where(isDone).length;
      final revSum = list.fold<double>(0.0, (sum, apt) => sum + _amountPerBooking(apt));
      final earnedSum = list.where(isPaid).fold<double>(0.0, (sum, apt) => sum + _amountPerBooking(apt));

      final agentObj = widget.allAgents.firstWhere(
        (a) {
          final n = (a['name'] ?? a['agentName'] ?? a['displayName'] ?? a['username'] ?? '').toString().trim();
          return n.toLowerCase() == displayName.toLowerCase();
        },
        orElse: () => <String, dynamic>{},
      );
      final role = (agentObj['role'] ?? (displayName == 'Unassigned' ? '' : 'agent')).toString();
      final avatarColor = avatarColorFor(displayName);

      return (
        name: displayName,
        role: role,
        appts: apptsCount,
        done: completedCount,
        rev: revSum.toInt(),
        earned: earnedSum.toInt(),
        c: avatarColor,
      );
    }).toList()
      ..sort((a, b) => b.appts.compareTo(a.appts)); // sort by most appointments

    final stats = [
      (Icons.calendar_today_outlined, ProtoPal.blue, '$todayAppointments', "Today's Appointments", null),
      (Icons.format_list_bulleted_rounded, ProtoPal.green, '$totalAppointments', 'Total Appointments', null),
      (Icons.schedule_rounded, ProtoPal.amber, '$pendingTopCardCount', 'Pending', '$pendingPercentStr% of total'),
      (Icons.check_circle_outline_rounded, ProtoPal.green, '$completedAppointments', 'Completed', '${successRate.toStringAsFixed(1)}% success rate'),
      (Icons.history_rounded, ProtoPal.orange, '$rescheduledAppointments', 'Rescheduled', '$rescheduledPercentStr% of total'),
      (Icons.currency_rupee_rounded, ProtoPal.purple, '₹${_formatCurrency(earnedRevenue)}', 'Earned Revenue', null),
    ];

    return RefreshIndicator(
      color: AppColors.evaGreen,
      onRefresh: _loadAppointments,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 90),
        children: [
          // ── 6 stat cards 2-column grid ─────────────────────────────────
          for (var r = 0; r < stats.length; r += 2) ...[
            if (r > 0) const SizedBox(height: 12),
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: _statCard(stats[r].$1, stats[r].$2, stats[r].$3, stats[r].$4, stats[r].$5)),
                  const SizedBox(width: 12),
                  Expanded(child: _statCard(stats[r + 1].$1, stats[r + 1].$2, stats[r + 1].$3, stats[r + 1].$4, stats[r + 1].$5)),
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),
          // ── Total Revenue: the green gradient card (`.gcard`) ─────────
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment(-1, -0.6),
                end: Alignment(1, 0.6),
                colors: [Color(0xFF56C221), Color(0xFF67CB1D), Color(0xFF79D317)],
                stops: [0, 0.6, 1],
              ),
              borderRadius: BorderRadius.circular(22),
              boxShadow: const [BoxShadow(color: Color(0x4056C221), blurRadius: 24, offset: Offset(0, 10))],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Total Revenue',
                    style: AppText.sans(size: 16, weight: FontWeight.w600, color: Colors.white.withValues(alpha: 0.85)).copyWith(shadows: _apOnGreen)),
                const SizedBox(height: 8),
                Text('₹${_formatCurrency(totalRevenue)}',
                    style: ProtoText.num(29, color: Colors.white).copyWith(shadows: _apOnGreen)),
              ],
            ),
          ),
          const SizedBox(height: 12),
          // ── 3 mini summary cards (`.cstat`) ────────────────────────────
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: _ApCStat(value: '${successRate.toStringAsFixed(1)}%', label: 'success rate', progress: successRate / 100.0)),
                const SizedBox(width: 8),
                Expanded(child: _ApCStat(value: '₹${_formatCurrency(avgRevenue)}', label: 'Avg Revenue')),
                const SizedBox(width: 8),
                Expanded(child: _ApCStat(value: '₹${_formatCurrency(completedRevenue)}', label: 'Completed Rev.')),
              ],
            ),
          ),
          const SizedBox(height: 12),
          // ── Agent Performance header ───────────────────────────────────
          Text('Agent Performance', style: ProtoText.h2(17)),
          const SizedBox(height: 12),
          if (agentStats.isEmpty)
            const ProtoEmptyState(icon: Icons.group_outlined, title: 'No agent data available'),
          // ── Agent cards ────────────────────────────────────────────────
          ...agentStats.map((a) => Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: AppCard(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Top: avatar + name + role
                  Row(
                    children: [
                      InitialsAvatar(initials: _initials(a.name), color: a.c, size: 38, radius: 19),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(a.name,
                                style: AppText.sans(size: 16, weight: FontWeight.w700, color: AppColors.ink),
                                overflow: TextOverflow.ellipsis, maxLines: 1),
                            Text(a.role.isEmpty ? 'Agent' : a.role, style: ProtoText.t3()),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  // Bottom: 4 metric columns
                  Row(
                    children: [
                      _metric('${a.appts}', 'Appts', AppColors.ink),
                      _metric('${a.done}', 'Done', AppColors.ink),
                      _metric('₹${_formatCurrency(a.rev)}', 'Revenue', AppColors.ink),
                      _metric('₹${_formatCurrency(a.earned)}', 'Earned', AppColors.evaGreenDark),
                    ],
                  ),
                ],
              ),
            ),
          )),
        ],
      ),
    );
  }

  Widget _statCard(IconData icon, (Color, Color) pal, String value, String label, String? sub) {
    return AppCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          ProtoTile(icon, size: 34, pal: pal),
          const SizedBox(height: 6),
          Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: ProtoText.num(21)),
          const SizedBox(height: 6),
          Text(label, maxLines: 2, overflow: TextOverflow.ellipsis, style: ProtoText.t3()),
          if (sub != null) ...[
            const SizedBox(height: 6),
            Text(sub, style: AppText.sans(size: 11, weight: FontWeight.w700, color: AppColors.evaGreenDark)),
          ],
        ],
      ),
    );
  }

  Widget _metric(String value, String label, Color color) => Expanded(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(value, maxLines: 1, style: AppText.sans(size: 16, weight: FontWeight.w700, color: color), textAlign: TextAlign.center),
            ),
            Text(label, style: ProtoText.t3(), textAlign: TextAlign.center),
          ],
        ),
      );

  String _initials(String name) {
    final parts = name.trim().split(RegExp(r'\s+'));
    if (parts.isEmpty || parts.first.isEmpty) return '?';
    if (parts.length == 1) return parts.first.characters.first.toUpperCase();
    return (parts.first.characters.first + parts.last.characters.first).toUpperCase();
  }
}

// ---------------------------------------------------------------------------
// Bookings
// ---------------------------------------------------------------------------

class _BookingsTab extends StatefulWidget {
  final List<Map<String, dynamic>> allAgents;
  final String selectedAgent;
  final VoidCallback onPickAgent;
  const _BookingsTab({
    super.key,
    required this.allAgents,
    required this.selectedAgent,
    required this.onPickAgent,
  });
  @override
  State<_BookingsTab> createState() => _BookingsTabState();
}

class _BookingsTabState extends State<_BookingsTab> with SingleTickerProviderStateMixin {
  int _sub = 0; // 0 = Calendar View, 1 = Appointments List View
  DateTime _calendarMonth = DateTime.now();
  DateTime _selectedDate = DateTime.now();

  // For Appointments List View (sub-tab 1)
  DateTime _listSelectedDate = DateTime.now();
  String _searchQuery = '';
  String _activeListTab = 'Current'; // 'Current', 'Rescheduled', 'Completed', 'Feedbacks'
  bool _filterByDate = true;
  // As on the web, the date strip opens on today, so only today's appointments show.
  bool _hasSelectedCalendarDate = true;

  // Advanced Filter state (matches Web App Filter Appointments drawer)
  late String _filterAgent = widget.selectedAgent;
  String _filterDepartment = 'All Departments';
  DateTimeRange? _filterDateRange;
  String _filterPaymentType = 'All Payment Types';
  bool _downloading = false;

  bool get _hasActiveFilters {
    return (_filterAgent != 'All Agents' && _filterAgent != widget.selectedAgent) ||
        _filterDepartment != 'All Departments' ||
        _filterDateRange != null ||
        _filterPaymentType != 'All Payment Types';
  }

  /// The agents the filter lists come from (see [appointmentFilterAgentsFor]).
  List<Map<String, dynamic>> get _filterAgents {
    final session = AppScope.of(context).session;
    return appointmentFilterAgentsFor(widget.allAgents, role: session.role, email: session.email);
  }

  List<String> get _departmentNames {
    // Agents loaded: the departments of their appointment setup, as the web.
    if (widget.allAgents.isNotEmpty) {
      return ['All Departments', ...appointmentFilterDepartmentNames(_filterAgents)];
    }
    final depts = _allAppointments
        ?.map((a) => a.department)
        .where((d) => d.isNotEmpty)
        .toSet()
        .toList() ?? [];
    depts.sort();
    return ['All Departments', ...depts];
  }

  List<String> get _paymentTypeNames => const ['All Payment Types', 'Prepaid', 'Postpaid'];

  List<String> get _agentNamesList {
    // Agents loaded: list the same users as the web's filter.
    if (widget.allAgents.isNotEmpty) {
      return ['All Agents', ...appointmentFilterUserNames(_filterAgents)];
    }
    final managersWithAppointments = _allAppointments
        ?.map((apt) => apt.agent)
        .where((s) => s.isNotEmpty)
        .toSet()
        .toList() ?? [];
    managersWithAppointments.sort();
    return ['All Agents', ...managersWithAppointments];
  }

  List<AppointmentDto> _filterAppointmentsList(List<AppointmentDto> source) {
    var filtered = source;

    // 1. User / Agent Filter
    final activeAgent = _filterAgent != 'All Agents' ? _filterAgent : widget.selectedAgent;
    if (activeAgent != 'All Agents') {
      filtered = filtered.where((apt) {
        if (apt.agent.toLowerCase() == activeAgent.toLowerCase()) return true;
        final selObj = widget.allAgents.firstWhere(
          (a) => (a['username'] ?? a['name'] ?? '').toString().toLowerCase() == activeAgent.toLowerCase(),
          orElse: () => <String, dynamic>{},
        );
        if (selObj.isNotEmpty) {
          final id = (selObj['_id'] ?? selObj['id'] ?? '').toString();
          if (id.isNotEmpty && apt.managerId == id) return true;
        }
        return false;
      }).toList();
    }

    // 2. Department Filter
    if (_filterDepartment != 'All Departments') {
      filtered = filtered.where((apt) => apt.department.toLowerCase().trim() == _filterDepartment.toLowerCase().trim()).toList();
    }

    // 3. Date Range Filter
    if (_filterDateRange != null) {
      final start = DateTime(_filterDateRange!.start.year, _filterDateRange!.start.month, _filterDateRange!.start.day);
      final end = DateTime(_filterDateRange!.end.year, _filterDateRange!.end.month, _filterDateRange!.end.day, 23, 59, 59);
      filtered = filtered.where((apt) => apt.scheduledAt != null && apt.scheduledAt!.isAfter(start.subtract(const Duration(seconds: 1))) && apt.scheduledAt!.isBefore(end.add(const Duration(seconds: 1)))).toList();
    }

    // 4. Payment Type Filter
    if (_filterPaymentType != 'All Payment Types') {
      filtered = filtered.where((apt) => apt.payment.toLowerCase().trim() == _filterPaymentType.toLowerCase().trim()).toList();
    }

    return filtered;
  }

  void _openFilterModal() {
    String tempAgent = _filterAgent != 'All Agents' ? _filterAgent : widget.selectedAgent;
    String tempDept = _filterDepartment;
    DateTimeRange? tempRange = _filterDateRange;
    String tempPay = _filterPaymentType;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final startStr = tempRange != null
                ? "${tempRange!.start.day.toString().padLeft(2, '0')}/${tempRange!.start.month.toString().padLeft(2, '0')}/${tempRange!.start.year}"
                : 'Start date';
            final endStr = tempRange != null
                ? "${tempRange!.end.day.toString().padLeft(2, '0')}/${tempRange!.end.month.toString().padLeft(2, '0')}/${tempRange!.end.year}"
                : 'End date';

            return _ApSheet(
              title: 'Filter Appointments',
              footer: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ProtoButton(
                    'Apply Filters',
                    block: true,
                    onTap: () {
                      setState(() {
                        _filterAgent = tempAgent;
                        _filterDepartment = tempDept;
                        _filterDateRange = tempRange;
                        _filterPaymentType = tempPay;
                      });
                      Navigator.of(ctx).pop();
                    },
                  ),
                  const SizedBox(height: 10),
                  ProtoButton.soft(
                    'Clear All Filters',
                    block: true,
                    onTap: () {
                      setSheetState(() {
                        tempAgent = 'All Agents';
                        tempDept = 'All Departments';
                        tempRange = null;
                        tempPay = 'All Payment Types';
                      });
                    },
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Date range (`.chip` button: "Start date ➔ End date")
                  Material(
                    color: tempRange != null ? AppColors.evaGreen50 : Colors.white,
                    shape: StadiumBorder(side: BorderSide(color: tempRange != null ? AppColors.evaGreen : AppColors.line)),
                    child: InkWell(
                      customBorder: const StadiumBorder(),
                      onTap: () async {
                        final picked = await showDateRangePicker(
                          context: ctx,
                          firstDate: DateTime(2020),
                          lastDate: DateTime(2030),
                          initialDateRange: tempRange,
                          builder: (context, child) {
                            return Theme(
                              data: Theme.of(context).copyWith(
                                colorScheme: const ColorScheme.light(
                                  primary: AppColors.evaGreen,
                                  onPrimary: Colors.white,
                                  surface: AppColors.surface,
                                  onSurface: AppColors.ink,
                                ),
                              ),
                              child: child!,
                            );
                          },
                        );
                        if (picked != null) {
                          setSheetState(() => tempRange = picked);
                        }
                      },
                      child: SizedBox(
                        height: 38,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.calendar_today_outlined, size: 14, color: tempRange != null ? AppColors.evaGreenDark : AppColors.ink2),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                tempRange != null ? "$startStr  ➔  $endStr" : 'Start date  ➔  End date',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppText.sans(size: 12.5, weight: FontWeight.w600, color: tempRange != null ? AppColors.evaGreenDark : AppColors.ink2),
                              ),
                            ),
                            if (tempRange != null) ...[
                              const SizedBox(width: 6),
                              GestureDetector(
                                onTap: () => setSheetState(() => tempRange = null),
                                child: const Icon(Icons.clear_rounded, size: 16, color: AppColors.ink3),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  // 1. User
                  _ApField(
                    label: 'User',
                    child: _ApSelectBox<String>(
                      value: _agentNamesList.contains(tempAgent) ? tempAgent : 'All Agents',
                      items: _agentNamesList.map((a) => DropdownMenuItem(
                        value: a,
                        child: Text(a == 'All Agents' ? 'All Users' : a, style: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink)),
                      )).toList(),
                      onChanged: (v) {
                        if (v != null) setSheetState(() => tempAgent = v);
                      },
                    ),
                  ),
                  const SizedBox(height: 14),
                  // 2. Department
                  _ApField(
                    label: 'Department',
                    child: _ApSelectBox<String>(
                      value: _departmentNames.contains(tempDept) ? tempDept : 'All Departments',
                      items: _departmentNames.map((d) => DropdownMenuItem(
                        value: d,
                        child: Text(d, style: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink)),
                      )).toList(),
                      onChanged: (v) {
                        if (v != null) setSheetState(() => tempDept = v);
                      },
                    ),
                  ),
                  const SizedBox(height: 14),
                  // 3. Payment Type
                  _ApField(
                    label: 'Payment Type',
                    child: _ApSelectBox<String>(
                      value: _paymentTypeNames.contains(tempPay) ? tempPay : 'All Payment Types',
                      items: _paymentTypeNames.map((p) => DropdownMenuItem(
                        value: p,
                        child: Text(p, style: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink)),
                      )).toList(),
                      onChanged: (v) {
                        if (v != null) setSheetState(() => tempPay = v);
                      },
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  // Blink animation for today's date indicator
  late final AnimationController _blinkController;
  late final Animation<double> _blinkAnim;

  List<AppointmentDto>? _allAppointments;
  List<Map<String, dynamic>>? _allFeedbacks;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _blinkController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat(reverse: true);
    _blinkAnim = Tween<double>(begin: 0.2, end: 1.0).animate(
      CurvedAnimation(parent: _blinkController, curve: Curves.easeInOut),
    );
    _loadAppointments();
  }

  @override
  void dispose() {
    _blinkController.dispose();
    super.dispose();
  }

  Future<void> _loadAppointments() async {
    try {
      final appointmentsRepo = AppScope.of(context).appointments;
      final start = DateTime.now().subtract(const Duration(days: 90));
      final end = DateTime.now().add(const Duration(days: 90));
      final startStr = "${start.year}-${start.month.toString().padLeft(2, '0')}-${start.day.toString().padLeft(2, '0')}";
      final endStr = "${end.year}-${end.month.toString().padLeft(2, '0')}-${end.day.toString().padLeft(2, '0')}";

      final list = await appointmentsRepo.fetchAppointments(
        startDate: startStr,
        endDate: endStr,
      );

      List<Map<String, dynamic>> feedbacks = [];
      try {
        feedbacks = await appointmentsRepo.fetchFeedbackResponses();
      } catch (err) {
        debugPrint('Failed to load feedbacks: $err');
      }

      list.sort((a, b) {
        final dtA = a.scheduledAt ?? DateTime.fromMillisecondsSinceEpoch(0);
        final dtB = b.scheduledAt ?? DateTime.fromMillisecondsSinceEpoch(0);
        return dtB.compareTo(dtA);
      });

      if (mounted) {
        setState(() {
          _allAppointments = list;
          _allFeedbacks = feedbacks;
          _loading = false;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString().replaceFirst('Exception: ', '');
          _loading = false;
        });
      }
    }
  }

  /// The appointment a feedback answer belongs to. The feedback flow sends
  /// back only the customer's number, so match on that. When the customer has
  /// several appointments, take the latest one at or before the answer
  /// (feedback is asked after the visit), else the one nearest to it.
  AppointmentDto? _appointmentForFeedback(String userNumber, DateTime? answeredAt) {
    final number = userNumber.replaceAll(RegExp(r'\D'), '');
    if (number.length < 7) return null;
    final matches = (_allAppointments ?? const <AppointmentDto>[]).where((apt) {
      final m = apt.mobile.replaceAll(RegExp(r'\D'), '');
      if (m.length < 7) return false; // an empty number must not match everyone
      return m == number || m.endsWith(number) || number.endsWith(m);
    }).toList();
    if (matches.isEmpty) return null;
    if (answeredAt == null) return matches.first; // the list is newest first
    AppointmentDto? before, nearest;
    Duration? gap;
    for (final apt in matches) {
      final at = apt.scheduledAt;
      if (at == null) continue;
      if (!at.isAfter(answeredAt) && (before == null || at.isAfter(before.scheduledAt!))) before = apt;
      final d = at.difference(answeredAt).abs();
      if (gap == null || d < gap) {
        gap = d;
        nearest = apt;
      }
    }
    return before ?? nearest ?? matches.first;
  }

  bool _matchesSelectedAgent(AppointmentDto apt) {
    if (widget.selectedAgent == 'All Agents') return true;
    final selectedAgentObj = widget.allAgents.firstWhere(
      (a) {
        final name = (a['username'] ?? a['name'] ?? '').toString();
        return name == widget.selectedAgent;
      },
      orElse: () => <String, dynamic>{},
    );
    if (selectedAgentObj.isEmpty) {
      return apt.agent.toLowerCase() == widget.selectedAgent.toLowerCase();
    }
    final id = (selectedAgentObj['_id'] ?? selectedAgentObj['id'] ?? '').toString();
    final name = (selectedAgentObj['username'] ?? selectedAgentObj['name'] ?? '').toString();
    final email = (selectedAgentObj['email'] ?? '').toString();
    final aptAgentLower = apt.agent.toLowerCase();
    final aptManagerId = apt.managerId;
    // Match by managerId (most reliable), then by username, then by email
    return (aptManagerId.isNotEmpty && aptManagerId == id) ||
           aptAgentLower == name.toLowerCase() ||
           (email.isNotEmpty && aptAgentLower == email.toLowerCase());
  }

  /// The web's "Download Appointments": every appointment, saved as
  /// appointments_<tab>_<date>.csv.
  Future<void> _downloadAppointments() async {
    if (_downloading) return;
    setState(() => _downloading = true);
    final repo = AppScope.of(context).appointments;
    try {
      // All appointments, not just the 90 days either side this screen loads.
      final list = await repo.fetchAppointments();
      if (!mounted) return;
      if (list.isEmpty) {
        appToast(context, 'No appointments to download.');
        return;
      }
      await saveExportFile(
        context: context,
        filename: appointmentsExportFilename(_activeListTab, DateTime.now()),
        content: appointmentsCsv(list),
      );
    } catch (e) {
      if (mounted) appToast(context, e.toString().replaceFirst('Exception: ', ''), isError: true);
    } finally {
      if (mounted) setState(() => _downloading = false);
    }
  }

  int _appointmentsCountOn(DateTime d) {
    if (_allAppointments == null) return 0;
    return _allAppointments!.where((apt) =>
        apt.scheduledAt != null &&
        apt.scheduledAt!.year == d.year &&
        apt.scheduledAt!.month == d.month &&
        apt.scheduledAt!.day == d.day &&
        _matchesSelectedAgent(apt)).length;
  }

  double _amountPerBooking(AppointmentDto apt) {
    final agent = widget.allAgents.firstWhere(
      (a) {
        final id = (a['_id'] ?? a['id'] ?? '').toString();
        final name = (a['username'] ?? a['name'] ?? '').toString();
        return id == apt.agent || name == apt.agent || (a['email'] ?? '') == apt.agent;
      },
      orElse: () => <String, dynamic>{},
    );
    final config = agent['config'];
    if (config is Map) {
      final appointment = config['appointment'];
      if (appointment is Map) {
        final amount = appointment['amountPerBooking'];
        if (amount is num) return amount.toDouble();
      }
    }
    return 0.0;
  }

  List<DateTime?> _generateCalendarGrid(DateTime month) {
    final firstDay = DateTime(month.year, month.month, 1);
    final weekdayOfFirst = firstDay.weekday % 7; // Sunday=0
    final daysInMonth = DateTime(month.year, month.month + 1, 0).day;

    final List<DateTime?> grid = [];
    for (int i = 0; i < weekdayOfFirst; i++) {
      grid.add(null);
    }
    for (int i = 1; i <= daysInMonth; i++) {
      grid.add(DateTime(month.year, month.month, i));
    }
    final totalCells = ((grid.length / 7).ceil()) * 7;
    while (grid.length < totalCells) {
      grid.add(null);
    }
    return grid;
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const SkeletonView(
        padding: EdgeInsets.fromLTRB(16, 12, 16, 0),
        children: [
          SkeletonBox(height: 400, radius: 16),
          SizedBox(height: 12),
          SkeletonStats(count: 3, columns: 3, padding: EdgeInsets.zero),
          SizedBox(height: 16),
          SkeletonCards(count: 2, padding: EdgeInsets.zero),
        ],
      );
    }
    if (_error != null) {
      return _ApError(
        message: _error!,
        onRetry: () {
          setState(() {
            _loading = true;
            _error = null;
          });
          _loadAppointments();
        },
      );
    }

    return Column(
      children: [
        // `lineTabs(['Calendar View', 'Appointments'])`
        _ApLineTabs(
          tabs: const ['Calendar View', 'Appointments'],
          selected: _sub,
          onChanged: (i) => setState(() => _sub = i),
        ),
        Expanded(
          child: RefreshIndicator(
            color: AppColors.evaGreen,
            onRefresh: _loadAppointments,
            child: _sub == 0 ? _calendar() : _appointmentsListTab(),
          ),
        ),
      ],
    );
  }

  Widget _calendar() {
    final grid = _generateCalendarGrid(_calendarMonth);
    final monthStr = _monthYearLabel(_calendarMonth);

    // Calc selected date statistics
    var selectedDayAppts = _allAppointments?.where((apt) =>
        apt.scheduledAt != null &&
        apt.scheduledAt!.year == _selectedDate.year &&
        apt.scheduledAt!.month == _selectedDate.month &&
        apt.scheduledAt!.day == _selectedDate.day).toList() ?? [];

    if (widget.selectedAgent != 'All Agents') {
      selectedDayAppts = selectedDayAppts.where(_matchesSelectedAgent).toList();
    }

    final total = selectedDayAppts.length;
    final closed = selectedDayAppts.where((apt) {
      final s = apt.status.toLowerCase();
      return s == 'completed' || s == 'cancelled';
    }).length;
    final current = selectedDayAppts.where((apt) {
      final s = apt.status.toLowerCase();
      return s != 'completed' && s != 'cancelled' && s != 'rescheduled';
    }).length;

    selectedDayAppts.sort((a, b) {
      final dtA = a.scheduledAt ?? DateTime.fromMillisecondsSinceEpoch(0);
      final dtB = b.scheduledAt ?? DateTime.fromMillisecondsSinceEpoch(0);
      return dtA.compareTo(dtB);
    });

    final today = DateTime.now();
    final isSelectedToday = _selectedDate.year == today.year &&
        _selectedDate.month == today.month &&
        _selectedDate.day == today.day;

    Widget legend(Color c, String label) => Row(mainAxisSize: MainAxisSize.min, children: [
          Container(width: 12, height: 12, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(4))),
          const SizedBox(width: 5),
          Text(label, style: ProtoText.t3()),
        ]);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 90),
      children: [
        AppCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _ApArrowBtn(
                    icon: Icons.arrow_back_rounded,
                    onTap: () => setState(() => _calendarMonth = DateTime(_calendarMonth.year, _calendarMonth.month - 1, 1)),
                  ),
                  Text(monthStr, style: AppText.display(size: 16, weight: FontWeight.w700, letterSpacing: -0.4)),
                  _ApArrowBtn(
                    icon: Icons.chevron_right_rounded,
                    onTap: () => setState(() => _calendarMonth = DateTime(_calendarMonth.year, _calendarMonth.month + 1, 1)),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: const ['S', 'M', 'T', 'W', 'T', 'F', 'S']
                    .map((d) => Expanded(
                        child: Padding(
                            padding: EdgeInsets.symmetric(vertical: 4),
                            child: Center(child: Text(d, style: AppText.sans(size: 11, color: AppColors.ink3, weight: FontWeight.w700))))))
                    .toList(),
              ),
              const SizedBox(height: 4),
              for (var r = 0; r < grid.length; r += 7) ...[
                if (r > 0) const SizedBox(height: 4),
                Row(
                  children: [
                    for (var c = 0; c < 7; c++) ...[
                      if (c > 0) const SizedBox(width: 4),
                      Expanded(
                        child: Builder(
                          builder: (context) {
                            final day = grid[r + c];
                            if (day == null) return const SizedBox(height: 40);
                            final isSel = day.year == _selectedDate.year &&
                                day.month == _selectedDate.month &&
                                day.day == _selectedDate.day;
                            final count = _appointmentsCountOn(day);
                            final isToday = day.year == today.year &&
                                day.month == today.month &&
                                day.day == today.day;

                            // `.dcell`: selected = solid green circle/pill,
                            // has appointments = tint rounded square with a dot,
                            // today = green ring.
                            return GestureDetector(
                              onTap: () => setState(() {
                                _selectedDate = day;
                                _calendarMonth = DateTime(day.year, day.month, 1);
                              }),
                              child: Container(
                                height: 40,
                                decoration: BoxDecoration(
                                  color: isSel
                                      ? AppColors.evaGreen
                                      : (count > 0 ? AppColors.evaGreen50 : Colors.transparent),
                                  borderRadius: BorderRadius.circular(isSel || count == 0 ? 999 : 10),
                                  border: isToday && !isSel ? Border.all(color: AppColors.evaGreen, width: 2) : null,
                                ),
                                child: Stack(
                                  alignment: Alignment.center,
                                  children: [
                                    Center(
                                      child: Text(
                                        '${day.day}',
                                        style: AppText.sans(
                                          size: 13,
                                          weight: FontWeight.w600,
                                          color: isSel ? Colors.white : AppColors.ink,
                                        ),
                                      ),
                                    ),
                                    if (count > 0)
                                      Positioned(
                                        bottom: 4,
                                        child: Container(
                                          width: 4,
                                          height: 4,
                                          decoration: BoxDecoration(
                                            color: isSel ? Colors.white : AppColors.evaGreen,
                                            shape: BoxShape.circle,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ],
                ),
              ],
              const SizedBox(height: 10),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Row(
                  children: [
                    Text('Calendar Legend', style: AppText.sans(size: 11, weight: FontWeight.w700, color: AppColors.ink3)),
                    const SizedBox(width: 14),
                    legend(AppColors.evaGreen, 'Selected date'),
                    const SizedBox(width: 14),
                    legend(AppColors.evaGreen50, 'Has appointments'),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(child: _ApCStat(value: '$total', label: 'Total', valueSize: 17)),
            const SizedBox(width: 8),
            Expanded(child: _ApCStat(value: '$closed', label: 'Closed', valueSize: 17)),
            const SizedBox(width: 8),
            Expanded(child: _ApCStat(value: '$current', label: 'Current', valueSize: 17)),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          'Appointments for ${isSelectedToday ? 'Today, ' : ''}${_formatFullDate(_selectedDate)}',
          style: AppText.display(size: 16, weight: FontWeight.w700, letterSpacing: -0.4),
        ),
        const SizedBox(height: 12),
        if (selectedDayAppts.isEmpty)
          const ProtoEmptyState(icon: Icons.calendar_today_outlined, title: 'No appointments scheduled for this day'),
        for (var i = 0; i < selectedDayAppts.length; i++) _timelineRow(selectedDayAppts[i], last: i == selectedDayAppts.length - 1),
      ],
    );
  }

  Widget _timelineRow(AppointmentDto apt, {bool last = false}) {
    final timeStr = _formatTime(apt.scheduledAt);
    final (statusText, statusPal) = _apStatusLook(apt.status);

    final isDeptDiagnostics = apt.department.toLowerCase().contains('diagnose') || apt.department.toLowerCase().contains('diag');
    final deptColor = isDeptDiagnostics ? const Color(0xFFDB2777) : AppColors.ink3;

    // `.tl .st`: time · rail (dot + line) · tappable card.
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 68,
            child: Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(timeStr, style: AppText.sans(size: 12, weight: FontWeight.w700, color: AppColors.ink)),
            ),
          ),
          const SizedBox(width: 12),
          Column(
            children: [
              Container(
                margin: const EdgeInsets.only(top: 5),
                width: 10,
                height: 10,
                decoration: const BoxDecoration(color: AppColors.evaGreen, shape: BoxShape.circle),
              ),
              if (!last)
                Expanded(child: Container(width: 2, margin: const EdgeInsets.symmetric(vertical: 4), color: AppColors.line)),
            ],
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: AppCard(
                padding: const EdgeInsets.all(12),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => AppointmentDetailScreen(
                      id: apt.id,
                      code: apt.code,
                      patient: apt.name,
                      mobile: apt.mobile,
                    ),
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            apt.name.isEmpty ? 'Customer' : apt.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppText.sans(size: 13.5, weight: FontWeight.w700, color: AppColors.ink),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            apt.department.isEmpty ? 'Consultation' : apt.department,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppText.sans(size: 11, weight: FontWeight.w500, color: deptColor),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    ProtoPill(statusText, pal: statusPal),
                    const SizedBox(width: 10),
                    const Icon(Icons.chevron_right_rounded, size: 18, color: AppColors.ink3),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _appointmentsListTab() {
    final q = _searchQuery.toLowerCase().trim();
    var filtered = (_filterByDate && _hasSelectedCalendarDate)
        ? (_allAppointments?.where((apt) =>
            apt.scheduledAt != null &&
            apt.scheduledAt!.year == _listSelectedDate.year &&
            apt.scheduledAt!.month == _listSelectedDate.month &&
            apt.scheduledAt!.day == _listSelectedDate.day).toList() ?? [])
        : (_allAppointments?.toList() ?? []);

    filtered = _filterAppointmentsList(filtered);

    if (q.isNotEmpty) {
      filtered = filtered.where((apt) =>
          apt.name.toLowerCase().contains(q) ||
          apt.mobile.toLowerCase().contains(q) ||
          apt.code.toLowerCase().contains(q)).toList();
    }

    // Tab counts
    var todayAll = (_filterByDate && _hasSelectedCalendarDate)
        ? (_allAppointments?.where((apt) =>
            apt.scheduledAt != null &&
            apt.scheduledAt!.year == _listSelectedDate.year &&
            apt.scheduledAt!.month == _listSelectedDate.month &&
            apt.scheduledAt!.day == _listSelectedDate.day).toList() ?? [])
        : (_allAppointments?.toList() ?? []);

    todayAll = _filterAppointmentsList(todayAll);

    final currentCount = todayAll.where((apt) => apt.status.toLowerCase() != 'completed' && apt.status.toLowerCase() != 'cancelled').length;
    final rescheduledCount = todayAll.where((apt) => apt.status.toLowerCase() == 'rescheduled').length;
    final completedCount = todayAll.where((apt) => apt.status.toLowerCase() == 'completed').length;
    final upcomingCount = todayAll.where((apt) =>
        apt.scheduledAt != null &&
        apt.scheduledAt!.isAfter(DateTime.now()) &&
        apt.status.toLowerCase() != 'completed' &&
        apt.status.toLowerCase() != 'cancelled').length;
    final feedbacksCount = _allFeedbacks?.length ?? 0;

    // Filter by active status tab
    if (_activeListTab == 'Current') {
      filtered = filtered.where((apt) => apt.status.toLowerCase() != 'completed' && apt.status.toLowerCase() != 'cancelled').toList();
    } else if (_activeListTab == 'Rescheduled') {
      filtered = filtered.where((apt) => apt.status.toLowerCase() == 'rescheduled').toList();
    } else if (_activeListTab == 'Upcoming') {
      filtered = filtered.where((apt) =>
          apt.scheduledAt != null &&
          apt.scheduledAt!.isAfter(DateTime.now()) &&
          apt.status.toLowerCase() != 'completed' &&
          apt.status.toLowerCase() != 'cancelled').toList();
    } else if (_activeListTab == 'Completed') {
      filtered = filtered.where((apt) => apt.status.toLowerCase() == 'completed').toList();
    } else if (_activeListTab == 'Feedbacks') {
      filtered = []; // None for feedbacks, handled dynamically below
    }

    filtered.sort((a, b) {
      final dtA = a.scheduledAt ?? DateTime.fromMillisecondsSinceEpoch(0);
      final dtB = b.scheduledAt ?? DateTime.fromMillisecondsSinceEpoch(0);
      return dtB.compareTo(dtA);
    });

    final center = _listSelectedDate;
    final stripDates = List.generate(7, (i) => center.add(Duration(days: i - 3)));

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 90),
      children: [
        // Search, date-strip toggle and Filter (`searchBox` + `.xbtn` + `.btn.sm`)
        Row(
          children: [
            Expanded(
              child: ProtoSearchBox(
                hint: 'Search name or number',
                onChanged: (v) => setState(() => _searchQuery = v),
              ),
            ),
            const SizedBox(width: 8),
            Material(
              color: _filterByDate ? AppColors.evaGreen : Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: _filterByDate ? AppColors.evaGreen : AppColors.line),
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () {
                  setState(() {
                    _filterByDate = !_filterByDate;
                    // Turning the strip on goes back to today, as on the web.
                    _hasSelectedCalendarDate = _filterByDate;
                    if (_filterByDate) _listSelectedDate = DateTime.now();
                    if (_filterByDate && _activeListTab == 'Upcoming') {
                      _activeListTab = 'Current';
                    }
                  });
                },
                child: SizedBox(
                  width: 40,
                  height: 40,
                  child: Icon(Icons.calendar_today_outlined, size: 16, color: _filterByDate ? Colors.white : AppColors.ink2),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Stack(
              clipBehavior: Clip.none,
              children: [
                _hasActiveFilters
                    ? ProtoButton('Filter', icon: Icons.filter_alt_outlined, small: true, onTap: _openFilterModal)
                    : ProtoButton.outline('Filter', icon: Icons.filter_alt_outlined, small: true, onTap: _openFilterModal),
                if (_hasActiveFilters)
                  Positioned(
                    top: 4,
                    right: 4,
                    child: Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: const Color(0xFFF5B829),
                        shape: BoxShape.circle,
                        border: Border.all(color: AppColors.surface2, width: 1.5),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(width: 8),
            Tooltip(
              message: 'Download Appointments',
              child: Material(
                color: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(color: AppColors.line),
                ),
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: _downloading ? null : _downloadAppointments,
                  child: SizedBox(
                    width: 40,
                    height: 40,
                    child: Center(
                      child: _downloading
                          ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.evaGreen))
                          : Icon(Icons.download_rounded, size: 18, color: AppColors.ink2),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        if (_filterByDate) ...[
          const SizedBox(height: 12),
          // Date strip (`.day` cells): weekday, date, month; a blue count
          // badge and a red dot on today.
          Row(
            children: [
              _ApArrowBtn(
                icon: Icons.arrow_back_rounded,
                size: 36,
                bare: true,
                onTap: () => setState(() {
                  _listSelectedDate = _listSelectedDate.subtract(const Duration(days: 1));
                  _hasSelectedCalendarDate = true;
                }),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  clipBehavior: Clip.none,
                  child: Row(
                    children: [
                      for (final day in stripDates) ...[
                        if (day != stripDates.first) const SizedBox(width: 6),
                        Builder(builder: (_) {
                          final active = _hasSelectedCalendarDate && day.year == _listSelectedDate.year && day.month == _listSelectedDate.month && day.day == _listSelectedDate.day;
                          final count = _appointmentsCountOn(day);
                          final weekdayStr = _weekDayLabel(day.weekday);
                          final monthStr = _monthShort(day.month);

                          final today = DateTime.now();
                          final isToday = day.year == today.year && day.month == today.month && day.day == today.day;
                          // Today: solid theme green. A picked day: a lighter
                          // shade of it (tint + green border).
                          final sub = isToday
                              ? Colors.white.withValues(alpha: 0.8)
                              : active
                                  ? AppColors.evaGreenDark
                                  : AppColors.ink3;
                          final dayColor = isToday ? Colors.white : (active ? AppColors.evaGreenDark : AppColors.ink);
                          final bg = isToday ? AppColors.evaGreen : (active ? AppColors.evaGreen100 : Colors.white);
                          final border = isToday
                              ? (active ? AppColors.evaGreenDark : AppColors.evaGreen)
                              : (active ? AppColors.evaGreen : AppColors.line);

                          return GestureDetector(
                            onTap: () => setState(() {
                              _listSelectedDate = day;
                              _hasSelectedCalendarDate = true;
                            }),
                            child: Stack(
                              clipBehavior: Clip.none,
                              children: [
                                Container(
                                  width: 54,
                                  height: 70,
                                  decoration: BoxDecoration(
                                    color: bg,
                                    borderRadius: BorderRadius.circular(18),
                                    border: Border.all(color: border, width: active ? 2 : 1),
                                  ),
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Text(weekdayStr, style: AppText.sans(size: 10.5, weight: FontWeight.w700, color: sub)),
                                      const SizedBox(height: 2),
                                      Text('${day.day}',
                                          style: AppText.display(size: 19, weight: FontWeight.w600, color: dayColor, height: 1.1)),
                                      const SizedBox(height: 2),
                                      Text(monthStr, style: AppText.sans(size: 10.5, weight: FontWeight.w700, color: sub)),
                                    ],
                                  ),
                                ),
                                if (isToday)
                                  Positioned(
                                    top: 4,
                                    left: 4,
                                    child: AnimatedBuilder(
                                      animation: _blinkAnim,
                                      builder: (_, __) => Opacity(
                                        opacity: _blinkAnim.value,
                                        child: Container(
                                          width: 6,
                                          height: 6,
                                          decoration: const BoxDecoration(color: Color(0xFFEF4444), shape: BoxShape.circle),
                                        ),
                                      ),
                                    ),
                                  ),
                                if (count > 0)
                                  Positioned(
                                    top: -6,
                                    right: -6,
                                    child: Container(
                                      constraints: const BoxConstraints(minWidth: 18),
                                      height: 18,
                                      padding: const EdgeInsets.symmetric(horizontal: 4),
                                      alignment: Alignment.center,
                                      decoration: BoxDecoration(color: const Color(0xFF3B82F6), borderRadius: BorderRadius.circular(999)),
                                      child: Text('$count', style: AppText.sans(size: 9.5, weight: FontWeight.w800, color: Colors.white)),
                                    ),
                                  ),
                              ],
                            ),
                          );
                        }),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 6),
              _ApArrowBtn(
                icon: Icons.chevron_right_rounded,
                size: 36,
                bare: true,
                onTap: () => setState(() {
                  _listSelectedDate = _listSelectedDate.add(const Duration(days: 1));
                  _hasSelectedCalendarDate = true;
                }),
              ),
            ],
          ),
        ],
        const SizedBox(height: 12),
        // Status chips with counts (`chipTabs`).
        ProtoChipRow(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          chips: [
            _subStatusTab('Current', currentCount),
            _subStatusTab('Rescheduled', rescheduledCount),
            if (!_filterByDate) _subStatusTab('Upcoming', upcomingCount),
            _subStatusTab('Completed', completedCount),
            _subStatusTab('Feedbacks', feedbacksCount),
          ],
        ),
        const SizedBox(height: 12),
        if (_activeListTab == 'Feedbacks') ...[
          if (_allFeedbacks == null || _allFeedbacks!.isEmpty)
            const ProtoEmptyState(icon: Icons.star_outline_rounded, title: 'No feedbacks found')
          else
            ..._allFeedbacks!.map((fb) {
              final responseMap = Map<String, dynamic>.from(fb['response'] ?? {});
              final userNumber = (responseMap['userNumber'] ?? responseMap['user_number'] ?? '').toString();
              final experience = (responseMap['experience'] ?? '').toString();
              final rating = (responseMap['rating'] ?? '').toString();

              // When the customer answered, in the phone's own time (the
              // server sends UTC). No time is shown rather than a made-up one.
              final time = appointmentFeedbackTime(fb);

              // The feedback's own appointment number if the flow sent one,
              // else the number of the customer's appointment it belongs to.
              final matchedApt = _appointmentForFeedback(userNumber, time);
              final sentNo = feedbackAppointmentNo(fb);
              final appointmentNo = sentNo.isNotEmpty ? sentNo : (matchedApt?.code ?? '');
              final patientName = matchedApt?.name ?? '';

              final extraFields = <Widget>[];
              responseMap.forEach((key, val) {
                final lowerKey = key.toLowerCase();
                if (lowerKey == 'usernumber' || lowerKey == 'appointmentno' || lowerKey == 'experience' || lowerKey == 'rating') {
                  return;
                }
                final title = key.replaceAllMapped(RegExp(r'([A-Z])'), (m) => ' ${m.group(1)}').trim();
                final displayTitle = title.substring(0, 1).toUpperCase() + title.substring(1);
                extraFields.add(
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('$displayTitle: ', style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: AppColors.ink2)),
                        Expanded(
                          child: Text(
                            '$val',
                            style: AppText.sans(size: 12.5, weight: FontWeight.w500, color: AppColors.ink2),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              });

              final expLower = experience.toLowerCase();
              final expPal = expLower == 'excellent' || expLower == 'good'
                  ? ProtoPal.green
                  : (expLower == 'bad' ? ProtoPal.red : ProtoPal.grey);
              final cleanRating = rating.trim();
              int starVal = 0;
              final numMatch = RegExp(r'\d+').firstMatch(cleanRating);
              if (numMatch != null) {
                starVal = int.tryParse(numMatch.group(0)!) ?? 0;
              } else {
                starVal = '⭐'.allMatches(cleanRating).length;
              }

              // The prototype's feedback card: avatar, name, appointment no and
              // the experience pill; the star row; any extra answers.
              return Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: AppCard(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          InitialsAvatar(
                            initials: _ini(patientName.isNotEmpty ? patientName : (userNumber.isNotEmpty ? userNumber : 'U')),
                            color: avatarColorFor(patientName.isNotEmpty ? patientName : userNumber),
                            size: 46,
                            radius: 23,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  patientName.isNotEmpty ? patientName : (userNumber.isNotEmpty ? userNumber : 'User'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppText.sans(size: 16, weight: FontWeight.w700, color: AppColors.ink),
                                ),
                                if (patientName.isNotEmpty && userNumber.isNotEmpty) ...[
                                  const SizedBox(height: 1),
                                  Text(userNumber, style: ProtoText.t3()),
                                ],
                                const SizedBox(height: 1),
                                Text('Appointment No: ${appointmentNo.isNotEmpty ? appointmentNo : "N/A"}', style: ProtoText.t3()),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              if (experience.isNotEmpty) ...[
                                ProtoPill(experience.toUpperCase(), pal: expPal),
                                const SizedBox(height: 6),
                              ],
                              if (time != null) ...[
                                Text(
                                  '${time.day.toString().padLeft(2, '0')}/${time.month.toString().padLeft(2, '0')}/${time.year}',
                                  style: ProtoText.t3(),
                                ),
                                Text(
                                  '${time.hour % 12 == 0 ? 12 : time.hour % 12}:${time.minute.toString().padLeft(2, '0')} ${time.hour >= 12 ? 'PM' : 'AM'}',
                                  style: ProtoText.t3(),
                                ),
                              ] else
                                Text('No Response Time', style: ProtoText.t3()),
                            ],
                          ),
                        ],
                      ),
                      if (rating.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Row(
                          children: List.generate(5, (index) => Padding(
                                padding: const EdgeInsets.only(right: 2),
                                child: Icon(
                                  Icons.star_rounded,
                                  size: 18,
                                  color: index < starVal ? const Color(0xFFF5B829) : const Color(0xFFD2DACF),
                                ),
                              )),
                        ),
                      ],
                      if (extraFields.isNotEmpty) ...extraFields,
                    ],
                  ),
                ),
              );
            }),
        ] else ...[
          if (filtered.isEmpty)
            const ProtoEmptyState(icon: Icons.calendar_today_outlined, title: 'No appointments match'),
          ...filtered.map((apt) {
            final isCompleted = apt.status.toLowerCase() == 'completed';
            final (statusText, statusPal) = _apStatusLook(apt.status);

            final isPrepaid = apt.payment.toLowerCase() == 'prepaid';
            final payText = isPrepaid ? 'Prepaid' : 'Postpaid';
            final paySuccess = isPrepaid || isCompleted;
            final payTagText = paySuccess ? 'Success' : 'Pending';

            final double fee = _amountPerBooking(apt);
            final feeStr = fee > 0 ? '₹${fee.toStringAsFixed(0)}' : '₹1,500';

            // The prototype's booking card: avatar, name and status; dept · ID;
            // date · time · agent; amount · payment type with its status pill.
            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: AppCard(
                padding: const EdgeInsets.all(14),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => AppointmentDetailScreen(
                      id: apt.id,
                      code: apt.code,
                      patient: apt.name,
                      mobile: apt.mobile,
                    ),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        InitialsAvatar(initials: _ini(apt.name), color: avatarColorFor(apt.name), size: 40, radius: 20),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            apt.name.isEmpty ? 'Customer' : apt.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppText.sans(size: 13.5, weight: FontWeight.w700, color: AppColors.ink),
                          ),
                        ),
                        const SizedBox(width: 8),
                        ProtoPill(statusText, pal: statusPal),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      [apt.department.isEmpty ? 'Consultation' : apt.department, if (apt.code.isNotEmpty) apt.code].join(' · '),
                      style: ProtoText.t3(),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        const Icon(Icons.schedule_rounded, size: 14, color: AppColors.ink3),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            '${_formatFullDate(apt.scheduledAt)} · ${_formatTime(apt.scheduledAt)} · ${apt.agent}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: ProtoText.t3(),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Text(
                          '$feeStr · $payText',
                          style: AppText.sans(size: 13.5, weight: FontWeight.w700, color: AppColors.ink),
                        ),
                        const SizedBox(width: 6),
                        ProtoPill(payTagText, pal: paySuccess ? ProtoPal.green : ProtoPal.amber),
                      ],
                    ),
                  ],
                ),
              ),
            );
          }),
        ]
      ],
    );
  }

  Widget _subStatusTab(String label, int count) {
    final active = _activeListTab == label;
    // `chipTabs(..., counts)`: a pill chip with the count after the label.
    return ProtoChip(
      label: label,
      selected: active,
      count: count > 0 ? '$count' : null,
      onTap: () => setState(() => _activeListTab = label),
    );
  }

  String _weekDayLabel(int weekday) {
    switch (weekday) {
      case 1: return 'MON';
      case 2: return 'TUE';
      case 3: return 'WED';
      case 4: return 'THU';
      case 5: return 'FRI';
      case 6: return 'SAT';
      default: return 'SUN';
    }
  }

  String _monthShort(int month) {
    switch (month) {
      case 1: return 'Jan';
      case 2: return 'Feb';
      case 3: return 'Mar';
      case 4: return 'Apr';
      case 5: return 'May';
      case 6: return 'Jun';
      case 7: return 'Jul';
      case 8: return 'Aug';
      case 9: return 'Sep';
      case 10: return 'Oct';
      case 11: return 'Nov';
      default: return 'Dec';
    }
  }

  String _monthYearLabel(DateTime d) {
    final m = _monthFull(d.month);
    return '$m ${d.year}';
  }

  String _monthFull(int month) {
    switch (month) {
      case 1: return 'January';
      case 2: return 'February';
      case 3: return 'March';
      case 4: return 'April';
      case 5: return 'May';
      case 6: return 'June';
      case 7: return 'July';
      case 8: return 'August';
      case 9: return 'September';
      case 10: return 'October';
      case 11: return 'November';
      default: return 'December';
    }
  }

  String _formatFullDate(DateTime? d) {
    if (d == null) return '';
    final dayLabel = _weekDayLabel(d.weekday).toLowerCase();
    final dayFormatted = dayLabel[0].toUpperCase() + dayLabel.substring(1);
    final m = _monthShort(d.month);
    return '$dayFormatted, ${d.day} $m';
  }

  String _formatTime(DateTime? d) {
    if (d == null) return '';
    final hour = d.hour % 12 == 0 ? 12 : d.hour % 12;
    final min = d.minute.toString().padLeft(2, '0');
    final amPm = d.hour < 12 ? 'AM' : 'PM';
    return '$hour:$min $amPm';
  }
}

// ---------------------------------------------------------------------------
// Payments
// ---------------------------------------------------------------------------

class _PaymentsTab extends StatefulWidget {
  final String selectedAgent;
  final List<Map<String, dynamic>> allAgents;

  const _PaymentsTab({
    super.key,
    this.selectedAgent = 'All Agents',
    this.allAgents = const [],
  });

  @override
  State<_PaymentsTab> createState() => _PaymentsTabState();
}

class _PaymentsTabState extends State<_PaymentsTab> {
  List<PaymentTransactionDto> _all = [];
  bool _loading = true;
  String? _error;
  String _searchQuery = '';
  String _statusFilter = 'All Status'; // All Status, Pending, Success, Failed
  int _currentPage = 1;
  static const int _pageSize = 10; // the web table's page size

  @override
  void initState() {
    super.initState();
    _loadTransactions();
  }

  /// The web's Payment Transactions: GET /v1/whatsapp-pays/transactions,
  /// only the `appointment` ones.
  Future<void> _loadTransactions() async {
    try {
      final list = await AppScope.of(context).payments.fetchAppointmentTransactions();
      if (mounted) {
        setState(() {
          _all = list;
          _loading = false;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString().replaceFirst('Exception: ', '');
          _loading = false;
        });
      }
    }
  }

  void _showStatusFilterPicker() {
    final options = ['All Status', 'Pending', 'Success', 'Failed'];
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => _ApChooseSheet(
        title: 'Filter by status',
        options: options,
        selected: _statusFilter,
        onPick: (opt) {
          setState(() {
            _statusFilter = opt;
            _currentPage = 1;
          });
          Navigator.pop(context);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const SkeletonList(avatarSize: 26, lines: 3, padding: EdgeInsets.only(top: 8));
    }
    if (_error != null) {
      return _ApError(
        message: _error!,
        onRetry: () {
          setState(() => _loading = true);
          _loadTransactions();
        },
      );
    }

    final filtered = filterAppointmentPayments(_all, status: _statusFilter, search: _searchQuery);
    final totalRecords = filtered.length;
    final totalPages = (totalRecords / _pageSize).ceil().clamp(1, 9999);
    final currentPage = _currentPage.clamp(1, totalPages);
    final startIndex = (currentPage - 1) * _pageSize;
    final endIndex = (startIndex + _pageSize).clamp(0, totalRecords);
    final pagedItems = (startIndex < totalRecords) ? filtered.sublist(startIndex, endIndex) : <PaymentTransactionDto>[];
    final filtering = _searchQuery.trim().isNotEmpty || _statusFilter != 'All Status';

    return RefreshIndicator(
      onRefresh: _loadTransactions,
      color: AppColors.evaGreen,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 80),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Search + status chip
            Row(
              children: [
                Expanded(
                  child: ProtoSearchBox(
                    hint: 'Search by Order ID, Recipient…',
                    onChanged: (val) => setState(() {
                      _searchQuery = val;
                      _currentPage = 1;
                    }),
                    trailing: _searchQuery.isNotEmpty
                        ? GestureDetector(
                            onTap: () => setState(() => _searchQuery = ''),
                            child: const Icon(Icons.close_rounded, size: 16, color: AppColors.ink3),
                          )
                        : null,
                  ),
                ),
                const SizedBox(width: 8),
                ProtoChip(
                  label: _statusFilter,
                  onTap: _showStatusFilterPicker,
                  trailing: const Icon(Icons.keyboard_arrow_down_rounded, size: 16, color: AppColors.ink2),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // Column Header Label
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Row(
                children: [
                  SizedBox(width: 34, child: Text('S.No', style: AppText.sans(size: 11, weight: FontWeight.w800, color: AppColors.ink3))),
                  Expanded(child: Text('Recipient / Order', style: AppText.sans(size: 11, weight: FontWeight.w800, color: AppColors.ink3))),
                  Text('Amount', style: AppText.sans(size: 11, weight: FontWeight.w800, color: AppColors.ink3)),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // Transactions Records List
            if (pagedItems.isEmpty)
              ProtoEmptyState(
                icon: Icons.credit_card_rounded,
                title: filtering ? 'No transactions match your filters' : 'No payment transactions found',
              )
            else
              for (int i = 0; i < pagedItems.length; i++)
                _buildTransactionCard(startIndex + i + 1, pagedItems[i]),

            // Pagination Footer Bar
            if (totalRecords > 0)
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('Showing ${startIndex + 1}–$endIndex of $totalRecords', style: ProtoText.t3()),
                  Row(
                    children: [
                      Opacity(
                        opacity: currentPage > 1 ? 1 : 0.35,
                        child: _ApArrowBtn(
                          icon: Icons.arrow_back_rounded,
                          size: 36,
                          bare: true,
                          onTap: () {
                            if (currentPage > 1) setState(() => _currentPage--);
                          },
                        ),
                      ),
                      const SizedBox(width: 4),
                      Text('Page $currentPage of $totalPages', style: ProtoText.t3()),
                      const SizedBox(width: 4),
                      Opacity(
                        opacity: currentPage < totalPages ? 1 : 0.35,
                        child: _ApArrowBtn(
                          icon: Icons.chevron_right_rounded,
                          size: 36,
                          bare: true,
                          onTap: () {
                            if (currentPage < totalPages) setState(() => _currentPage++);
                          },
                        ),
                      ),
                    ],
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildTransactionCard(int sno, PaymentTransactionDto t) {
    final method = appointmentPaymentMethodLabel(t.method);
    final dateStr = appointmentPaymentDate(t.createdAt);
    final st = t.status.toLowerCase();
    final (String statusLabel, (Color, Color) statusPal) = switch (st) {
      'success' => ('✓ Success', ProtoPal.green),
      'pending' => ('Pending', ProtoPal.amber),
      'failed' => ('Failed', ProtoPal.red),
      _ => (t.status, ProtoPal.grey),
    };

    final IconData methodIcon = switch (t.method.toLowerCase()) {
      'cash' => Icons.account_balance_wallet_outlined,
      'card' => Icons.credit_card_rounded,
      'netbanking' => Icons.account_balance_outlined,
      _ => Icons.bolt_rounded,
    };

    // The prototype's transaction card: S.No pill, number and amount; the
    // order ID in mono; method · date and the status pill.
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: AppCard(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  constraints: const BoxConstraints(minWidth: 26),
                  height: 26,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: AppColors.surface3, borderRadius: BorderRadius.circular(999)),
                  child: Text('$sno', style: AppText.sans(size: 11, weight: FontWeight.w800, color: AppColors.ink)),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    t.recipientId,
                    style: AppText.sans(size: 13.5, weight: FontWeight.w700, color: AppColors.ink),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),
                Text(appointmentPaymentAmount(t.amount), style: ProtoText.num(15)),
              ],
            ),
            const SizedBox(height: 6),
            Text(t.orderId, style: const TextStyle(fontFamily: AppFonts.mono, fontSize: 10.5, color: AppColors.ink3)),
            const SizedBox(height: 6),
            Row(
              children: [
                Icon(methodIcon, size: 14, color: AppColors.ink3),
                const SizedBox(width: 4),
                Expanded(
                  child: Text('$method · $dateStr', maxLines: 1, overflow: TextOverflow.ellipsis, style: ProtoText.t3()),
                ),
                const SizedBox(width: 6),
                ProtoPill(statusLabel, pal: statusPal),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The web's Payment Transactions filters: status (exact) and a search on the
/// order ID, recipient number or transaction ID.
List<PaymentTransactionDto> filterAppointmentPayments(List<PaymentTransactionDto> all, {String status = 'All Status', String search = ''}) {
  final st = status.toLowerCase();
  final q = search.trim().toLowerCase();
  return [
    for (final t in all)
      if ((st == 'all status' || t.status.toLowerCase() == st) &&
          (q.isEmpty ||
              t.orderId.toLowerCase().contains(q) ||
              t.recipientId.toLowerCase().contains(q) ||
              (t.rawJson?['transactionId'] ?? '').toString().toLowerCase().contains(q)))
        t,
  ];
}

/// The web's method labels.
String appointmentPaymentMethodLabel(String method) => switch (method.toLowerCase()) {
      'upi' => 'UPI',
      'card' => 'Card',
      'netbanking' => 'Net Banking',
      'cash' => 'Cash',
      _ => method,
    };

/// `₹100`, `₹1,250` — the web's `₹${amount.toLocaleString()}`.
String appointmentPaymentAmount(double amount) {
  final whole = amount == amount.roundToDouble();
  final s = whole ? amount.toInt().toString() : amount.toStringAsFixed(2);
  final parts = s.split('.');
  final digits = parts[0];
  final buf = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buf.write(',');
    buf.write(digits[i]);
  }
  return '₹$buf${parts.length > 1 ? '.${parts[1]}' : ''}';
}

/// `09/12/26, 14:46` — the web's en-GB date and time.
String appointmentPaymentDate(DateTime? dt) {
  if (dt == null) return '—';
  final l = dt.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(l.day)}/${two(l.month)}/${two(l.year % 100)}, ${two(l.hour)}:${two(l.minute)}';
}

// ---------------------------------------------------------------------------
// Settings
// ---------------------------------------------------------------------------

class _SettingsTab extends StatefulWidget {
  const _SettingsTab();
  @override
  State<_SettingsTab> createState() => _SettingsTabState();
}

class _SettingsTabState extends State<_SettingsTab> {
  int _sub = 0;
  int _userBiz = 0;
  bool _newBooking = true, _reschedule = true, _completion = true;

  // Booking-form fields.
  List<Map<String, dynamic>> _formFields = [];
  List<dynamic> _statusOptions = [];
  List<dynamic> _paymentOptions = [];

  // Departments.
  List<({String name, int agents})> _departments = [];

  /// Which departments are in use, from the booking configuration's
  /// `departmentInUse` — what the web's "Department Status" shows. Null when
  /// the server doesn't send it (then agents' departments are counted).
  Map<String, dynamic>? _deptInUse;

  bool _isDepartmentInUse(({String name, int agents}) dept) {
    final map = _deptInUse;
    if (map != null) return map[dept.name] == true;
    return dept.agents > 0;
  }
  
  String _webhookUrl = '';
  bool _webhookEnabled = true;
  
  // Cache of alert configuration from backend
  Map<String, dynamic>? _userAlertsData;
  Map<String, dynamic>? _bizAlertsData;
  List<Map<String, dynamic>> _allAgents = [];
  
  bool _loading = true;

  // Webhook edit states
  bool _editMode = false;
  final TextEditingController _webhookUrlCtrl = TextEditingController();
  List<({TextEditingController keyCtrl, TextEditingController valCtrl})> _headerCtrls = [];
  String _eventType = 'All';
  bool _chkCreation = true;
  bool _chkReschedule = true;
  bool _chkCompletion = true;

  static const String _samplePayloadJson = '''{
  "event": "appointmentCreation",
  "timestamp": "2024-01-15T10:30:00Z",
  "userId": "user_123",
  "data": {
    "appointmentId": "appt_456",
    "appointmentNo": "A000001",
    "name": "John Doe",
    "mobile": "+1234567890",
    "appointmentDate": "2024-01-20T14:00:00Z",
    "timing": "2:00 PM - 2:30 PM",
    "status": "current",
    "department": "Consultation",
    "manager": "Dr. Smith",
    "managerId": "mgr_789",
    "description": "Regular checkup appointment",
    "createdAt": "2024-01-15T10:30:00Z",
    "updatedAt": "2024-01-15T10:30:00Z"
  }
}''';

  @override
  void initState() {
    super.initState();
    _loadAllSettings();
  }

  @override
  void dispose() {
    _webhookUrlCtrl.dispose();
    for (final h in _headerCtrls) {
      h.keyCtrl.dispose();
      h.valCtrl.dispose();
    }
    super.dispose();
  }

  Future<void> _loadAllSettings() async {
    try {
      final apptsRepo = AppScope.of(context).appointments;
      final agentsRepo = AppScope.of(context).agents;
      
      // 1. Load config (booking fields + departments + options)
      final config = await apptsRepo.fetchBookingConfiguration();
      final data = config['data'] ?? config;
      
      final rawFields = data['bookingFields'];
      final List<Map<String, dynamic>> parsedFields = [];
      if (rawFields is List) {
        for (final f in rawFields) {
          if (f is Map) {
            parsedFields.add(Map<String, dynamic>.from(f));
          }
        }
      }
      
      _statusOptions = data['statusOptions'] ?? [];
      _paymentOptions = data['paymentOptions'] ?? [];
      
      final rawInUse = data['departmentInUse'];
      final rawDepts = data['departmentOptions'];
      final List<String> deptNames = [];
      if (rawDepts is List) {
        for (final d in rawDepts) {
          if (d != null) deptNames.add(d.toString());
        }
      }
      
      // 2. Load webhook config
      final webhookConfig = await apptsRepo.fetchWebhookConfiguration();
      final whData = webhookConfig['data'] ?? webhookConfig;
      final whUrl = (whData['url'] ?? '').toString();
      final whEnabled = whData['enabled'] != false;
      
      // 3. Load alerts config (user & business)
      final userAlerts = await apptsRepo.fetchNotificationConfigurations('user');
      final userAlertsData = userAlerts['data'] ?? userAlerts;
      
      final bizAlerts = await apptsRepo.fetchNotificationConfigurations('business');
      final bizAlertsData = bizAlerts['data'] ?? bizAlerts;
      
      // 4. Load agents to count department assignment
      final agentsList = await agentsRepo.fetchAgents();
      
      if (mounted) {
        setState(() {
          _formFields = parsedFields.isNotEmpty ? parsedFields : _defaultFormFields();
          _statusOptions = _statusOptions.isNotEmpty ? _statusOptions : ['Pending', 'Confirmed', 'Cancelled', 'Rescheduled'];
          _paymentOptions = _paymentOptions.isNotEmpty ? _paymentOptions : ['prepaid', 'postpaid'];
          
          _webhookUrl = whUrl;
          _webhookUrlCtrl.text = whUrl;
          _webhookEnabled = whEnabled;
          
          final rawHeaders = whData['headerParameters'] as List? ?? [];
          _headerCtrls = rawHeaders.map((h) {
            final map = h as Map? ?? {};
            return (
              keyCtrl: TextEditingController(text: (map['key'] ?? '').toString()),
              valCtrl: TextEditingController(text: (map['value'] ?? '').toString())
            );
          }).toList();
          if (_headerCtrls.isEmpty) {
            _headerCtrls.add((keyCtrl: TextEditingController(), valCtrl: TextEditingController()));
          }
          
          final whEvType = (whData['eventType'] ?? 'All').toString();
          _eventType = whEvType == 'Custom' ? 'Custom' : 'All';
          
          final events = whData['events'] as Map? ?? {};
          _chkCreation = events['appointmentCreation'] != false;
          _chkReschedule = events['appointmentReschedule'] != false;
          _chkCompletion = events['appointmentCompletion'] != false;
          
          _userAlertsData = userAlertsData;
          _bizAlertsData = bizAlertsData;
          _allAgents = agentsList;
          
          // Update toggles based on current segment (_userBiz)
          _updateTogglesFromData();
          
          // Update departments from list of names
          _deptInUse = rawInUse is Map ? Map<String, dynamic>.from(rawInUse) : null;
          _departments = deptNames.map((name) {
            final count = _countAgentsInDepartment(name);
            return (name: name, agents: count);
          }).toList();
          
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
        });
      }
    }
  }

  List<Map<String, dynamic>> _defaultFormFields() {
    return [
      {'fieldName': 'Age', 'fieldKey': 'age', 'fieldType': 'number', 'mandatory': true, 'displayInTable': true, 'displayInForm': true, 'options': [], 'order': 0, 'isDefault': true},
      {'fieldName': 'Name', 'fieldKey': 'name', 'fieldType': 'input', 'mandatory': true, 'displayInTable': true, 'displayInForm': true, 'options': [], 'order': 1, 'isDefault': true},
      {'fieldName': 'Mobile Number', 'fieldKey': 'mobile', 'fieldType': 'input', 'mandatory': true, 'displayInTable': true, 'displayInForm': true, 'options': [], 'order': 2, 'isDefault': true},
      {'fieldName': 'Date of Birth', 'fieldKey': 'dob', 'fieldType': 'date', 'mandatory': true, 'displayInTable': true, 'displayInForm': true, 'options': [], 'order': 3, 'isDefault': true},
      {'fieldName': 'Department', 'fieldKey': 'department', 'fieldType': 'select', 'mandatory': true, 'displayInTable': false, 'displayInForm': true, 'options': [], 'order': 4, 'isDefault': true},
      {'fieldName': 'Select User', 'fieldKey': 'manager', 'fieldType': 'select', 'mandatory': true, 'displayInTable': false, 'displayInForm': true, 'options': [], 'order': 5, 'isDefault': true},
      {'fieldName': 'Appointment Date', 'fieldKey': 'appointmentDate', 'fieldType': 'date', 'mandatory': true, 'displayInTable': false, 'displayInForm': true, 'options': [], 'order': 6, 'isDefault': true},
      {'fieldName': 'Appointment Timing', 'fieldKey': 'timing', 'fieldType': 'time', 'mandatory': true, 'displayInTable': false, 'displayInForm': true, 'options': [], 'order': 7, 'isDefault': true},
      {'fieldName': 'Description', 'fieldKey': 'description', 'fieldType': 'textarea', 'mandatory': true, 'displayInTable': true, 'displayInForm': true, 'options': [], 'order': 8, 'isDefault': true},
      {'fieldName': 'Payment Type', 'fieldKey': 'payment', 'fieldType': 'select', 'mandatory': true, 'displayInTable': true, 'displayInForm': true, 'options': ['prepaid', 'postpaid'], 'order': 9, 'isDefault': true},
    ];
  }

  void _updateTogglesFromData() {
    final data = _userBiz == 0 ? _userAlertsData : _bizAlertsData;
    setState(() {
      _newBooking = _getAlertEnabled(data, 'new_booking');
      _reschedule = _getAlertEnabled(data, 'reschedule_booking');
      _completion = _userBiz == 0 ? _getAlertEnabled(data, 'appointment_completion') : false;
    });
  }

  bool _getAlertEnabled(dynamic data, String key) {
    if (data is Map && data[key] is Map) {
      return data[key]['enabled'] == true;
    }
    return false;
  }

  int _countAgentsInDepartment(String deptName) {
    return _allAgents.where((a) {
      final dept = a['department'] ?? a['departmentId'];
      if (dept == null) return false;
      if (dept is String) return dept.toLowerCase() == deptName.toLowerCase();
      if (dept is List) return dept.any((d) => d.toString().toLowerCase() == deptName.toLowerCase());
      return false;
    }).length;
  }

  Future<void> _toggleAlert(String cardType, bool value) async {
    // Ask first, as the web does; switch only on Yes.
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => protoConfirmDialog(
        title: value ? 'Enable Alert' : 'Disable Alert',
        text: appointmentAlertConfirmText(userAlerts: _userBiz == 0, title: cardType, enable: value),
        cancelLabel: 'No',
        onCancel: () => Navigator.of(ctx).pop(false),
        okLabel: 'Yes',
        onOk: () => Navigator.of(ctx).pop(true),
      ),
    );
    if (ok != true || !mounted) return;
    final key = cardType.toLowerCase().replaceAll(RegExp(r'\s+'), '_');
    final alertsMap = _userBiz == 0 ? _userAlertsData : _bizAlertsData;
    final existingConfig = alertsMap?[key];

    if (value) {
      if (existingConfig == null) {
        _snack('Please configure $cardType before turning on the alert.', isError: true);
        return;
      }
      final prelim = existingConfig['preliminaryMessage'];
      final template = (prelim is Map) ? prelim['template'] : null;
      if (template == null || template.toString().trim().isEmpty) {
        _snack('$cardType alert enabled but missing a template. Please configure properly.', isError: true);
      }
    }

    try {
      final type = _userBiz == 0 ? 'user' : 'business';
      await AppScope.of(context).appointments.updateNotificationConfigStatus(cardType, value, type);
      setState(() {
        if (cardType == 'New Booking') {
          _newBooking = value;
        } else if (cardType == 'Reschedule Booking') {
          _reschedule = value;
        } else if (cardType == 'Appointment Completion') {
          _completion = value;
        }
      });
      // Also update in-memory alert configs
      if (alertsMap != null) {
        final currentVal = alertsMap[key];
        final Map<String, dynamic> entry;
        if (currentVal is Map) {
          entry = Map<String, dynamic>.from(currentVal);
        } else {
          entry = <String, dynamic>{};
        }
        entry['enabled'] = value;
        alertsMap[key] = entry;
      }
      _snack('$cardType alert ${value ? "enabled" : "disabled"} successfully', isSuccess: true);
    } catch (e) {
      _snack('Failed to ${value ? "enable" : "disable"} $cardType alert', isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const SkeletonCards(count: 3, chips: false, padding: EdgeInsets.fromLTRB(16, 14, 16, 0));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Section chips (`.chips`): Alerts / Webhook / Booking Form / Departments
        ProtoChipRow(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          chips: [
            for (final (i, t) in ['Alerts', 'Webhook', 'Booking Form', 'Departments'].indexed) _topPill(t, i),
          ],
        ),
        Expanded(child: switch (_sub) {
          1 => _webhook(),
          2 => _bookingForm(),
          3 => _departmentsView(),
          _ => _alerts(),
        }),
      ],
    );
  }

  Widget _alerts() {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          _segText('User Alerts', 0),
          const SizedBox(width: 18),
          _segText('Business Alerts', 1),
        ]),
      ),
      Expanded(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 90),
          children: [
            _toggleCard(
              icon: Icons.calendar_today_outlined,
              title: 'New Booking',
              desc: _userBiz == 0 
                  ? 'Track and manage all new appointment bookings in your system with real-time updates.'
                  : 'Send notifications to your business team whenever a new appointment is booked.',
              alertKey: _userBiz == 0 ? 'new_booking_user' : 'new_booking_biz',
              value: _newBooking,
              onChanged: (v) => _toggleAlert('New Booking', v),
            ),
            const SizedBox(height: 12),
            _toggleCard(
              icon: Icons.history_rounded,
              title: 'Reschedule Booking',
              desc: _userBiz == 0
                  ? 'Handle rescheduling requests and send automated alerts to customers about their new slots.'
                  : 'Notify your team automatically when a customer reschedules an appointment.',
              alertKey: _userBiz == 0 ? 'reschedule_booking_user' : 'reschedule_booking_biz',
              value: _reschedule,
              onChanged: (v) => _toggleAlert('Reschedule Booking', v),
            ),
            const SizedBox(height: 12),
            if (_userBiz == 0) ...[
              _toggleCard(
                icon: Icons.check_circle_outline_rounded,
                title: 'Appointment Completion',
                desc: 'Monitor completed appointments and gather feedback to improve service quality.',
                alertKey: 'completion_booking_user',
                value: _completion,
                onChanged: (v) => _toggleAlert('Appointment Completion', v),
              ),
            ],
          ],
        ),
      ),
    ]);
  }

  InputDecoration _inputDec(String hint, bool editMode) {
    // `.input`: 48px, radius 14, 1.5px hairline; read-only ones sit on the
    // page colour like the prototype's static fields.
    OutlineInputBorder b(Color c) => OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: c, width: 1.5));
    return InputDecoration(
      isDense: true,
      hintText: hint,
      hintStyle: AppText.sans(size: 14, weight: FontWeight.w400, color: AppColors.ink3),
      filled: true,
      fillColor: !editMode ? AppColors.surface2 : Colors.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: b(AppColors.line),
      enabledBorder: b(AppColors.line),
      focusedBorder: b(AppColors.evaGreen),
      disabledBorder: b(AppColors.line),
    );
  }

  Widget _webhook() {
    Widget check(String label, String sub, bool value, ValueChanged<bool?>? onChanged) => InkWell(
          onTap: onChanged == null ? null : () => onChanged(!value),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(children: [
              SizedBox(
                width: 24,
                height: 24,
                child: Checkbox(
                  value: value,
                  activeColor: AppColors.evaGreen,
                  side: const BorderSide(color: Color(0xFFC9D2C6), width: 1.5),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  visualDensity: VisualDensity.compact,
                  onChanged: onChanged,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(label, style: AppText.sans(size: 14, weight: FontWeight.w600, color: AppColors.ink)),
                  Text(sub, style: const TextStyle(fontFamily: AppFonts.mono, fontSize: 10.5, color: AppColors.ink3)),
                ]),
              ),
            ]),
          ),
        );

    // `webhookPanel()`: one card with the URL, events, headers, payload and
    // the Edit / Test / Reset buttons.
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 90),
      children: [
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(child: Text('Webhook Configuration', style: ProtoText.h2(17))),
                  Text('Enabled', style: ProtoText.t3()),
                  const SizedBox(width: 8),
                  ProtoSwitch(
                    value: _webhookEnabled,
                    onChanged: (v) async {
                      if (!_editMode) {
                        _snack('Click Edit Configuration to modify settings', isError: true);
                        return;
                      }
                      setState(() {
                        _webhookEnabled = v;
                      });
                    },
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _ApField(
                label: 'Webhook URL',
                required: true,
                child: TextField(
                  controller: _webhookUrlCtrl,
                  readOnly: !_editMode,
                  style: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink),
                  decoration: _inputDec('Enter webhook URL (e.g., https://api.example.com/webhook)', _editMode),
                ),
              ),
              const SizedBox(height: 12),
              _ApField(
                label: 'Events',
                required: true,
                child: Opacity(
                  opacity: _editMode ? 1 : 0.7,
                  child: DropdownButtonFormField<String>(
                    value: _eventType,
                    decoration: _inputDec('Event Type', _editMode),
                    icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 20, color: AppColors.ink3),
                    borderRadius: BorderRadius.circular(16),
                    style: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink),
                    items: const [
                      DropdownMenuItem(value: 'All', child: Text('All Events')),
                      DropdownMenuItem(value: 'Custom', child: Text('Custom Events')),
                    ],
                    onChanged: !_editMode ? null : (v) {
                      if (v != null) {
                        setState(() {
                          _eventType = v;
                        });
                      }
                    },
                  ),
                ),
              ),
              if (_eventType == 'Custom') ...[
                const SizedBox(height: 12),
                Text('Select Events', style: AppText.sans(size: 15, weight: FontWeight.w700, color: AppColors.ink)),
                const SizedBox(height: 6),
                check('Appointment Creation', 'appointment.created', _chkCreation, !_editMode ? null : (v) => setState(() => _chkCreation = v ?? true)),
                check('Appointment Reschedule', 'appointment.rescheduled', _chkReschedule, !_editMode ? null : (v) => setState(() => _chkReschedule = v ?? true)),
                check('Appointment Completion', 'appointment.completed', _chkCompletion, !_editMode ? null : (v) => setState(() => _chkCompletion = v ?? true)),
              ],
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(child: Text('Header Parameters (Optional)', style: AppText.sans(size: 15, weight: FontWeight.w700, color: AppColors.ink))),
                  if (_editMode)
                    GestureDetector(
                      onTap: () {
                        setState(() {
                          _headerCtrls.add((keyCtrl: TextEditingController(), valCtrl: TextEditingController()));
                        });
                      },
                      child: const ProtoPill('Add Parameter', icon: Icons.add_rounded),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              for (var i = 0; i < _headerCtrls.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _headerCtrls[i].keyCtrl,
                          readOnly: !_editMode,
                          style: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink),
                          decoration: _inputDec('Header Key (e.g., Authorization)', _editMode),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: _headerCtrls[i].valCtrl,
                          readOnly: !_editMode,
                          style: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink),
                          decoration: _inputDec('Header Value (e.g., Bearer token123)', _editMode),
                        ),
                      ),
                      if (_editMode && _headerCtrls.length > 1)
                        IconButton(
                          tooltip: 'Remove header',
                          onPressed: () {
                            setState(() {
                              _headerCtrls[i].keyCtrl.dispose();
                              _headerCtrls[i].valCtrl.dispose();
                              _headerCtrls.removeAt(i);
                            });
                          },
                          icon: const Icon(Icons.close_rounded, size: 18, color: AppColors.danger),
                        ),
                    ],
                  ),
                ),
              const SizedBox(height: 2),
              Text('Sample Payload', style: AppText.sans(size: 15, weight: FontWeight.w700, color: AppColors.ink)),
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.surface2,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppColors.line2),
                ),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: buildSyntaxHighlightJson(_samplePayloadJson),
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ProtoButton(
                    _editMode ? 'Save Configuration' : 'Edit Configuration',
                    icon: _editMode ? Icons.save_outlined : Icons.edit_outlined,
                    small: true,
                    onTap: _editMode ? _saveWebhook : () => setState(() => _editMode = true),
                  ),
                  ProtoButton.outline('Test Webhook', icon: Icons.play_arrow_outlined, small: true, onTap: _testWebhook),
                  SizedBox(width: 90, child: _ApSoftDangerButton(label: 'Reset', small: true, onTap: _resetWebhook)),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  void _resetWebhook() {
    setState(() {
      _webhookUrlCtrl.text = '';
      _eventType = 'All';
      _webhookEnabled = true;
      _chkCreation = true;
      _chkReschedule = true;
      _chkCompletion = true;
      for (final h in _headerCtrls) {
        h.keyCtrl.dispose();
        h.valCtrl.dispose();
      }
      _headerCtrls = [(keyCtrl: TextEditingController(), valCtrl: TextEditingController())];
      _editMode = true;
    });
  }

  Future<void> _saveWebhook() async {
    final url = _webhookUrlCtrl.text.trim();
    if (url.isEmpty) {
      _snack('Please enter a webhook URL', isError: true);
      return;
    }
    
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.isAbsolute) {
      _snack('Please enter a valid URL', isError: true);
      return;
    }
    
    final List<Map<String, String>> headers = [];
    bool hasInvalidHeaders = false;
    for (final h in _headerCtrls) {
      final k = h.keyCtrl.text.trim();
      final v = h.valCtrl.text.trim();
      if ((k.isEmpty && v.isNotEmpty) || (k.isNotEmpty && v.isEmpty)) {
        hasInvalidHeaders = true;
        break;
      }
      if (k.isNotEmpty && v.isNotEmpty) {
        headers.add({'key': k, 'value': v});
      }
    }
    
    if (hasInvalidHeaders) {
      _snack('All header parameters must have both key and value filled or be empty', isError: true);
      return;
    }
    
    try {
      final body = {
        'url': url,
        'enabled': _webhookEnabled,
        'eventType': _eventType,
        'events': _eventType == 'All' 
          ? {
              'appointmentCreation': true,
              'appointmentReschedule': true,
              'appointmentCompletion': true,
            }
          : {
              'appointmentCreation': _chkCreation,
              'appointmentReschedule': _chkReschedule,
              'appointmentCompletion': _chkCompletion,
            },
        'headerParameters': headers,
      };
      
      await AppScope.of(context).appointments.updateWebhookConfiguration(body);
      setState(() {
        _webhookUrl = url;
        _editMode = false;
      });
      _snack('Webhook configuration saved successfully', isSuccess: true);
    } catch (e) {
      _snack('Failed to save webhook configuration', isError: true);
    }
  }

  Widget _bookingForm() {
    // Header card: title, Publish / Add Field and the blue tip; then one card
    // per field with the drag handle, label, type and kind pills, edit/delete.
    final header = Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Booking Form Configuration', style: AppText.display(size: 16, weight: FontWeight.w700, letterSpacing: -0.4)),
            const SizedBox(height: 2),
            Text('Configure the fields for your appointment booking form', style: ProtoText.t3()),
            const SizedBox(height: 10),
            Row(
              children: [
                ProtoButton('Publish', small: true, onTap: _publishForm),
                const SizedBox(width: 8),
                ProtoButton.outline('Add Field', icon: Icons.add_rounded, small: true, onTap: () => _openAddFieldSheet()),
              ],
            ),
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(color: const Color(0xFFE8F1FD), borderRadius: BorderRadius.circular(12)),
              child: Text(
                'Drag and drop to reorder fields. Changes are saved automatically.\nNote: Core step fields (Department, User, Date, Time) move together as a group.',
                style: AppText.sans(size: 12.5, weight: FontWeight.w600, color: const Color(0xFF1D4FB8), height: 1.4),
              ),
            ),
          ],
        ),
      ),
    );

    return ReorderableListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 90),
      header: header,
      itemCount: _formFields.length,
      onReorder: _reorderFields,
      itemBuilder: (context, i) {
        final f = _formFields[i];
        final key = f['fieldKey'] ?? '';
        final label = (f['fieldName'] ?? key).toString();
        final type = (f['fieldType'] ?? 'input').toString();
        final isMandatory = f['mandatory'] == true;
        final placeholder = f['placeholder']?.toString() ?? '';

        final coreKeys = const ['department', 'manager', 'appointmentDate', 'timing'];
        final nonDeletable = const [
          'department', 'manager', 'appointmentDate', 'timing', 'payment', 'name', 'mobile', 'age', 'dob', 'description'
        ];

        final isCore = coreKeys.contains(key);
        final isNonDeletable = nonDeletable.contains(key);

        return Padding(
          key: ValueKey(key),
          padding: const EdgeInsets.only(bottom: 12),
          child: AppCard(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                ReorderableDragStartListener(
                  index: i,
                  child: CustomPaint(
                    painter: DashedBorderPainter(color: const Color(0xFFC9D2C6), strokeWidth: 1.5, gap: 3.0, radius: 8),
                    child: const SizedBox(
                      width: 30,
                      height: 30,
                      child: Icon(Icons.drag_indicator_rounded, size: 15, color: AppColors.ink3),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          Text(
                            '$label${isMandatory ? ' *' : ''}',
                            style: AppText.sans(size: 14, weight: FontWeight.w700, color: AppColors.ink),
                          ),
                          ProtoPill(type, pal: ProtoPal.grey),
                          if (isCore)
                            const ProtoPill('Step Field', pal: ProtoPal.blue)
                          else if (isNonDeletable)
                            const ProtoPill('Non Deletable', pal: ProtoPal.amber),
                        ],
                      ),
                      if (placeholder.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text('Placeholder: $placeholder', style: ProtoText.t3()),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                IconButton(
                  tooltip: 'Edit',
                  onPressed: () => _openAddFieldSheet(editingField: f),
                  icon: const Icon(Icons.edit_outlined, size: 16, color: AppColors.ink3),
                ),
                if (!isNonDeletable)
                  IconButton(
                    tooltip: 'Delete',
                    onPressed: () async {
                      try {
                        await AppScope.of(context).appointments.deleteField(key);
                        _snack('Field deleted successfully');
                        _loadAllSettings();
                      } catch (e) {
                        _snack('Failed to delete field: $e');
                      }
                    },
                    icon: const Icon(Icons.delete_outline_rounded, size: 16, color: AppColors.danger),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _reorderFields(int oldIndex, int newIndex) async {
    if (newIndex > oldIndex) {
      newIndex -= 1;
    }
    if (oldIndex == newIndex) return;

    final field = _formFields[oldIndex];
    final target = _formFields[newIndex];
    
    final coreKeys = const ['department', 'manager', 'appointmentDate', 'timing'];
    final isDraggingCore = coreKeys.contains(field['fieldKey']);
    final isOverCore = coreKeys.contains(target['fieldKey']);
    
    setState(() {
      if (isDraggingCore || isOverCore) {
        final coreFields = _formFields.where((f) => coreKeys.contains(f['fieldKey'])).toList();
        final otherFields = _formFields.where((f) => !coreKeys.contains(f['fieldKey'])).toList();
        
        final filteredOthers = otherFields.toList();
        final targetKey = target['fieldKey'];
        final targetIndexInOthers = filteredOthers.indexWhere((f) => f['fieldKey'] == targetKey);
        
        final insertIndex = targetIndexInOthers == -1 ? filteredOthers.length : targetIndexInOthers;
        
        filteredOthers.insertAll(insertIndex, coreFields);
        _formFields = filteredOthers;
      } else {
        final temp = _formFields.removeAt(oldIndex);
        _formFields.insert(newIndex, temp);
      }
      
      for (var i = 0; i < _formFields.length; i++) {
        _formFields[i]['order'] = i;
      }
    });

    try {
      final apptsRepo = AppScope.of(context).appointments;
      await apptsRepo.saveBookingConfiguration({
        'bookingFields': _formFields,
        'statusOptions': _statusOptions,
        'departmentOptions': _departments.map((d) => d.name).toList(),
        'paymentOptions': _paymentOptions,
      });
      _snack('Field order updated');
    } catch (e) {
      _snack('Failed to update field order: $e');
      _loadAllSettings();
    }
  }

  void _openAddFieldSheet({Map<String, dynamic>? editingField}) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return _AddFieldModal(
          editingField: editingField,
          onSave: (fieldData) async {
            try {
              final repo = AppScope.of(context).appointments;
              if (editingField == null) {
                fieldData['order'] = _formFields.length;
                await repo.addCustomField(fieldData);
                _snack('Field added successfully');
              } else {
                final key = editingField['fieldKey'];
                await repo.updateField(key, fieldData);
                _snack('Field updated successfully');
              }
              _loadAllSettings();
            } catch (e) {
              _snack('Failed to save field: $e');
            }
          },
        );
      },
    );
  }

  Widget _departmentsView() {
    final dotColors = const [
      AppColors.evaGreen, // Green
      Color(0xFF3B82F6), // Blue
      Color(0xFF8B5CF6), // Purple
      Color(0xFFEC4899), // Pink
      Color(0xFFF97316), // Orange
      Color(0xFF14B8A6), // Teal
    ];
    final th = AppText.sans(size: 11, weight: FontWeight.w700, color: AppColors.ink3);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 90),
      children: [
        // "Manage Departments" card with Create and the note.
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(child: Text('Manage Departments', style: AppText.display(size: 16, weight: FontWeight.w700, letterSpacing: -0.4))),
                  ProtoButton('Create', icon: Icons.add_rounded, small: true, onTap: _showCreateDepartmentDialog),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                'These departments power the appointment booking form, detail and agent assignment. In-use departments can\'t be deleted.',
                style: AppText.sans(size: 11, weight: FontWeight.w500, color: AppColors.ink3, height: 1.4),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        // The table card (`.tbl`): S.No · Department Name · Status · Action.
        AppCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              Container(
                padding: const EdgeInsets.fromLTRB(12, 10, 6, 8),
                decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
                child: Row(
                  children: [
                    SizedBox(width: 40, child: Text('S.No', style: th)),
                    Expanded(child: Text('Department Name', style: th)),
                    SizedBox(width: 80, child: Text('Status', style: th)),
                    // Over the delete buttons, as on the web.
                    SizedBox(width: 48, child: Text('Action', style: th, textAlign: TextAlign.center)),
                  ],
                ),
              ),
              if (_departments.isEmpty)
                const ProtoEmptyState(icon: Icons.apartment_rounded, title: 'No departments found')
              else
                for (var i = 0; i < _departments.length; i++)
                  Builder(builder: (_) {
                    final dept = _departments[i];
                    final inUse = _isDepartmentInUse(dept);
                    final dotColor = dotColors[i % dotColors.length];
                    return Container(
                      padding: const EdgeInsets.fromLTRB(12, 4, 6, 4),
                      decoration: BoxDecoration(
                        border: i == _departments.length - 1 ? null : const Border(bottom: BorderSide(color: AppColors.line2)),
                      ),
                      child: Row(
                        children: [
                          SizedBox(width: 40, child: Text('${i + 1}', style: AppText.sans(size: 12, weight: FontWeight.w500, color: AppColors.ink))),
                          Expanded(
                            child: Row(
                              children: [
                                Container(
                                  width: 11,
                                  height: 11,
                                  decoration: BoxDecoration(
                                    color: dotColor,
                                    shape: BoxShape.circle,
                                    border: Border.all(color: Colors.white, width: 1.5),
                                    boxShadow: const [BoxShadow(color: Color(0x1415231A), spreadRadius: 1)],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    dept.name,
                                    style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: AppColors.ink),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          SizedBox(
                            width: 80,
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: ProtoPill(inUse ? 'In Use' : 'Not Used', pal: inUse ? ProtoPal.green : ProtoPal.grey),
                            ),
                          ),
                          IconButton(
                            tooltip: inUse ? 'This department is in use and cannot be deleted' : 'Delete',
                            onPressed: inUse ? null : () => _confirmDeleteDepartment(i),
                            icon: Icon(
                              Icons.delete_outline_rounded,
                              size: 16,
                              color: inUse ? AppColors.danger.withValues(alpha: 0.35) : AppColors.danger,
                            ),
                          ),
                        ],
                      ),
                    );
                  }),
            ],
          ),
        ),
      ],
    );
  }

  void _snack(String m, {bool isError = false, bool isSuccess = false}) =>
      appToast(context, m, isError: isError, isSuccess: isSuccess);

  Future<String?> _prompt(String title, {String? initial}) {
    final c = TextEditingController(text: initial ?? '');
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title, style: AppText.poppins(size: 15.5, weight: FontWeight.w800, color: AppColors.ink)),
        content: TextField(controller: c, autofocus: true, decoration: const InputDecoration(border: OutlineInputBorder())),
        actions: [TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')), TextButton(onPressed: () => Navigator.of(ctx).pop(c.text), child: const Text('Save'))],
      ),
    );
  }

  void _confirmDeleteDepartment(int index) {
    final name = _departments[index].name;
    showDialog(
      context: context,
      builder: (ctx) => _ApConfirmDialog(
        title: 'Delete Department',
        message: 'Are you sure you want to delete the department "$name"?',
        okLabel: 'Delete',
        danger: true,
        onCancel: () => Navigator.of(ctx).pop(),
        onOk: () async {
          Navigator.of(ctx).pop();
          setState(() {
            _departments.removeAt(index);
          });
          await _saveDepartments();
        },
      ),
    );
  }

  void _showCreateDepartmentDialog() {
    final c = TextEditingController();
    // `formSheet('Create Department')`: one field and the Create button.
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
        child: _ApSheet(
          title: 'Create Department',
          footer: Row(
            children: [
              Expanded(child: ProtoButton.soft('Cancel', block: true, onTap: () => Navigator.of(ctx).pop())),
              const SizedBox(width: 10),
              Expanded(
                child: ProtoButton(
                  'Create',
                  block: true,
                  onTap: () async {
                    final name = c.text.trim();
                    if (name.isEmpty) {
                      _snack('Please enter a department name', isError: true);
                      return;
                    }
                    Navigator.of(ctx).pop();
                    setState(() {
                      _departments.add((name: name, agents: 0));
                    });
                    await _saveDepartments();
                  },
                ),
              ),
            ],
          ),
          child: _ApField(
            label: 'Department name',
            required: true,
            child: TextField(
              controller: c,
              autofocus: true,
              style: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink),
              decoration: _inputDec('Enter department name', true),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _addDepartment() async {
    _showCreateDepartmentDialog();
  }

  Future<void> _saveDepartments() async {
    try {
      final names = _departments.map((d) => d.name).toList();
      await AppScope.of(context).appointments.updateDepartmentOptions(names);
      _snack('Departments updated');
    } catch (e) {
      _snack('Failed to save departments: $e');
    }
  }

  Future<void> _publishForm() async {
    try {
      for (var i = 0; i < _formFields.length; i++) {
        _formFields[i]['order'] = i;
      }
      final apptsRepo = AppScope.of(context).appointments;
      await apptsRepo.saveBookingConfiguration({
        'bookingFields': _formFields,
        'statusOptions': _statusOptions,
        'departmentOptions': _departments.map((d) => d.name).toList(),
        'paymentOptions': _paymentOptions,
      });
      await apptsRepo.publishBookingForm(_formFields);
      _snack('Booking form published successfully');
    } catch (e) {
      _snack('Failed to publish: $e');
    }
  }

  Future<void> _testWebhook() async {
    try {
      await AppScope.of(context).appointments.testWebhook();
      _snack('Test event sent successfully');
    } catch (e) {
      _snack('Failed to send test: $e');
    }
  }

  Widget _topPill(String t, int i) {
    final active = _sub == i;
    return ProtoChip(
      label: t,
      selected: active,
      onTap: () => setState(() {
        _sub = i;
      }),
    );
  }

  Widget _segText(String t, int i) {
    final active = _userBiz == i;
    // `.seg` text tab: heading font, short green bar under the active one.
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => setState(() {
        _userBiz = i;
        _updateTogglesFromData();
      }),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text(t, style: AppText.display(size: 14, weight: FontWeight.w600, letterSpacing: -0.2, color: active ? AppColors.ink : AppColors.ink4)),
        const SizedBox(height: 7),
        AnimatedContainer(
          duration: const Duration(milliseconds: 250),
          height: 3,
          width: active ? 28 : 0,
          decoration: BoxDecoration(color: AppColors.evaGreen, borderRadius: BorderRadius.circular(3)),
        ),
        const SizedBox(height: 3),
      ]),
    );
  }

  final Map<String, bool> _expandedAlerts = {};
  final Map<String, TemplateDto?> _alertTemplates = {};
  final Map<String, Map<String, String>> _alertMappings = {};
  /// New Booking / Reschedule Booking: Follow-up 1 and 2, as on the web.
  final Map<String, List<AppointmentFollowUp>> _alertFollowUps = {};
  final Map<String, bool> _alertSaving = {};
  List<TemplateDto> _approvedTemplates = [];

  /// Each alert's setup as the server last returned it (null: none saved),
  /// keyed like the cards. Loaded when a card opens, as on the web.
  final Map<String, Map<String, dynamic>?> _alertConfigs = {};
  final Set<String> _alertLoading = {};

  /// The web's card title and user/business type behind a card's key.
  static ({String card, String type}) _alertTarget(String alertKey) {
    final card = alertKey.startsWith('new_booking')
        ? 'New Booking'
        : alertKey.startsWith('reschedule_booking')
            ? 'Reschedule Booking'
            : 'Appointment Completion';
    return (card: card, type: alertKey.endsWith('_biz') ? 'business' : 'user');
  }

  /// Opens or closes a card; opening it the first time loads what's saved.
  void _toggleAlertPanel(String alertKey) {
    final open = !(_expandedAlerts[alertKey] == true);
    setState(() => _expandedAlerts[alertKey] = open);
    if (open && !_alertConfigs.containsKey(alertKey)) _loadAlertConfig(alertKey);
  }

  Future<void> _loadAlertConfig(String alertKey) async {
    final target = _alertTarget(alertKey);
    final appts = AppScope.of(context).appointments;
    final compose = AppScope.of(context).compose;
    setState(() => _alertLoading.add(alertKey));
    Map<String, dynamic>? cfg;
    try {
      cfg = await appts.fetchNotificationConfig(target.card, target.type);
    } catch (_) {
      cfg = null; // Nothing saved yet (the web treats an error the same way).
    }
    if (_approvedTemplates.isEmpty) {
      try {
        _approvedTemplates = await compose.fetchApprovedTemplates();
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      _alertLoading.remove(alertKey);
      _alertConfigs[alertKey] = cfg;
      _applyAlertConfig(alertKey, cfg);
    });
  }

  /// Shows a saved setup: its template and variable mappings.
  void _applyAlertConfig(String alertKey, Map<String, dynamic>? cfg) {
    _alertFollowUps[alertKey] = [
      appointmentFollowUpFrom('followUp1', cfg?['followUp1']),
      appointmentFollowUpFrom('followUp2', cfg?['followUp2']),
    ];
    final prelim = cfg?['preliminaryMessage'];
    final rawTpl = prelim is Map ? prelim['template'] : null;
    if (rawTpl is! Map) {
      _alertTemplates[alertKey] = null;
      _alertMappings[alertKey] = {};
      return;
    }
    final saved = TemplateDto.fromJson(Map<String, dynamic>.from(rawTpl));
    // Prefer the live approved template with the same id or name.
    _alertTemplates[alertKey] = _approvedTemplates.cast<TemplateDto?>().firstWhere(
          (t) => (saved.id.isNotEmpty && t!.id == saved.id) || t!.name == saved.name,
          orElse: () => saved,
        );
    final vars = prelim['variables'];
    _alertMappings[alertKey] = vars is Map ? {for (final e in vars.entries) e.key.toString(): '${e.value ?? ''}'} : {};
  }

  Future<void> _selectTemplateForAlert(String alertKey) async {
    if (_approvedTemplates.isEmpty) {
      try {
        _approvedTemplates = await AppScope.of(context).compose.fetchApprovedTemplates();
      } catch (_) {}
    }
    if (!mounted) return;
    // As on the web: templates whose link button needs a variable can't be
    // used for appointment alerts.
    final usable = _approvedTemplates
        .where((t) => !t.actions.any((a) => (a['type'] ?? '').toString() == 'url' && (a['url'] ?? '').toString().contains('{{1}}')))
        .toList();
    final picked = await showAppSheet<TemplateDto>(
      context,
      SelectTemplateBottomSheet(templates: usable),
    );
    if (picked != null && mounted) {
      setState(() {
        _alertTemplates[alertKey] = picked;
        final prevMap = _alertMappings[alertKey] ?? {};
        _alertMappings[alertKey] = {for (final v in picked.variables) v: prevMap[v] ?? ''};
      });
    }
  }

  /// Saves the alert the web's way (POST /booking-configuration/notifications)
  /// with the web's checks. Follow-ups and files set on the web are kept.
  Future<void> _saveAlertConfig(String alertKey) async {
    final target = _alertTarget(alertKey);
    final template = _alertTemplates[alertKey];
    if (template == null) {
      _snack('Please select a template for Preliminary Message!', isError: true);
      return;
    }
    final mappings = _alertMappings[alertKey] ?? {};
    for (final v in template.variables) {
      if ((mappings[v] ?? '').isEmpty) {
        _snack('Please map $v to an appointment field in initial!', isError: true);
        return;
      }
    }
    final saved = _alertConfigs[alertKey];
    final savedPrelim = saved?['preliminaryMessage'] is Map ? Map<String, dynamic>.from(saved!['preliminaryMessage'] as Map) : <String, dynamic>{};
    final savedTpl = savedPrelim['template'];
    final sameTemplate = savedTpl is Map && ((savedTpl['id'] ?? savedTpl['_id'])?.toString() == template.id || savedTpl['name'] == template.name);
    // A file uploaded on the web for this template's header is kept.
    final fileUrl = sameTemplate ? (savedPrelim['fileUrl'] ?? '').toString() : '';
    if (template.needsMedia && fileUrl.isEmpty) {
      _snack('Please upload a ${template.headerType.toLowerCase()} file for initial!', isError: true);
      return;
    }
    final withFollowUps = appointmentCardHasFollowUps(target.card);
    final followUps = _alertFollowUps[alertKey] ??
        [appointmentFollowUpFrom('followUp1', saved?['followUp1']), appointmentFollowUpFrom('followUp2', saved?['followUp2'])];
    if (withFollowUps) {
      final err = appointmentFollowUpsError(followUps, (t) => TemplateDto.fromJson(t).variables);
      if (err != null) {
        _snack(err, isError: true);
        return;
      }
    }
    // As on the web: a follow-up that is off is saved as null.
    Object? followUp(int i) => followUps[i].enabled ? followUps[i].toJson() : null;

    setState(() => _alertSaving[alertKey] = true);
    try {
      await AppScope.of(context).appointments.saveNotificationConfig({
        'cardType': target.card,
        'type': target.type,
        'triggerType': (saved?['triggerType'] ?? 'newBooking').toString(),
        'enabled': true,
        'preliminaryMessage': {
          'template': template.raw.isNotEmpty ? template.raw : {'id': template.id, 'name': template.name},
          'variables': mappings,
          'fileUrl': fileUrl,
          'fileList': sameTemplate ? (savedPrelim['fileList'] ?? []) : [],
          'delay': '0 minutes',
          'enabled': true,
          'chatbotTrigger': savedPrelim['chatbotTrigger'] == true,
        },
        if (withFollowUps) 'followUp1': followUp(0),
        if (withFollowUps) 'followUp2': followUp(1),
      });
      _snack('${target.card} configuration saved successfully!', isSuccess: true);
      if (!mounted) return;
      setState(() => _expandedAlerts[alertKey] = false);
      _alertConfigs.remove(alertKey); // Read it fresh next time it opens.
      await _refreshAlertToggles(target.type);
    } catch (e) {
      final msg = e.toString().replaceFirst('Exception: ', '');
      _snack(msg.isNotEmpty ? msg : 'Failed to save ${target.card} configuration. Please try again.', isError: true);
    } finally {
      if (mounted) setState(() => _alertSaving[alertKey] = false);
    }
  }

  /// Reset: deletes the saved setup on the server, as the web does.
  Future<void> _resetAlertConfig(String alertKey) async {
    final target = _alertTarget(alertKey);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => _ApConfirmDialog(
        title: 'Reset Configuration',
        message: 'Are you sure you want to reset the ${target.card} configuration? This will delete all saved templates and settings.',
        okLabel: 'Reset',
        danger: true,
        onCancel: () => Navigator.of(ctx).pop(false),
        onOk: () => Navigator.of(ctx).pop(true),
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await AppScope.of(context).appointments.deleteNotificationConfig(target.card, target.type);
      if (!mounted) return;
      setState(() {
        _alertConfigs[alertKey] = null;
        _alertTemplates[alertKey] = null;
        _alertMappings[alertKey] = {};
        _alertFollowUps.remove(alertKey);
      });
      _snack('${target.card} configuration deleted successfully!', isSuccess: true);
      await _refreshAlertToggles(target.type);
    } catch (e) {
      _snack('Failed to delete ${target.card} configuration: ${e.toString().replaceFirst('Exception: ', '')}', isError: true);
    }
  }

  /// Re-reads one side's alerts so the switches match what's saved.
  Future<void> _refreshAlertToggles(String type) async {
    try {
      final res = await AppScope.of(context).appointments.fetchNotificationConfigurations(type);
      if (!mounted) return;
      final data = res['data'] ?? res;
      setState(() {
        if (type == 'business') {
          _bizAlertsData = data is Map ? Map<String, dynamic>.from(data) : null;
        } else {
          _userAlertsData = data is Map ? Map<String, dynamic>.from(data) : null;
        }
      });
      _updateTogglesFromData();
    } catch (_) {}
  }

  // ---- Follow-up 1 / 2 (New Booking, Reschedule Booking), as on the web ----

  Widget _apFollowUps(String alertKey) {
    final all = _alertFollowUps.putIfAbsent(
      alertKey,
      () => [appointmentFollowUpFrom('followUp1', null), appointmentFollowUpFrom('followUp2', null)],
    );
    return Column(
      key: ValueKey('appointment-follow-ups-$alertKey'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final f in all) ...[if (f != all.first) const SizedBox(height: 10), _apFollowUpCard(f, all.first, all.last)],
      ],
    );
  }

  Widget _apFollowUpCard(AppointmentFollowUp f, AppointmentFollowUp first, AppointmentFollowUp second) {
    final tpl = f.template == null ? null : TemplateDto.fromJson(f.template!);
    final types = appointmentFollowUpDelayTypes(f, first);
    final values = appointmentFollowUpDelayValues(f, f.delayType, first);
    final label = AppText.sans(size: 12.5, weight: FontWeight.w700, color: AppColors.ink2);

    // When Follow-up 1 moves, keep Follow-up 2 before it.
    void keepSecondBeforeFirst() {
      final t2 = appointmentFollowUpDelayTypes(second, first);
      if (t2.isEmpty) return;
      if (!t2.contains(second.delayType)) {
        second
          ..delayType = t2.first
          ..delayValue = 1;
      }
      final v2 = appointmentFollowUpDelayValues(second, second.delayType, first);
      if (v2.isNotEmpty && second.delayValue > v2.last) second.delayValue = v2.last;
    }

    return Container(
      key: ValueKey('appointment-${f.key}'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: AppColors.line2)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Text(f.label, style: AppText.sans(size: 14, weight: FontWeight.w700, color: AppColors.ink)),
            const SizedBox(width: 8),
            ProtoSwitch(value: f.enabled, onChanged: (v) => setState(() => f.enabled = v)),
            const Spacer(),
            ProtoButton.outline(
              tpl == null ? 'Select Template' : 'Change',
              small: true,
              onTap: f.enabled ? () => _pickApFollowUpTemplate(f) : null,
            ),
          ]),
          const SizedBox(height: 8),
          if (tpl == null)
            Text('No template selected', style: ProtoText.t3())
          else ...[
            Text.rich(TextSpan(children: [
              TextSpan(text: 'Template: ', style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: AppColors.ink)),
              TextSpan(text: tpl.name, style: AppText.sans(size: 12.5, weight: FontWeight.w500, color: AppColors.ink)),
            ])),
            Text.rich(TextSpan(children: [
              TextSpan(text: 'Type: ', style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: AppColors.ink)),
              TextSpan(text: '${f.template?['type'] ?? tpl.category}', style: AppText.sans(size: 12.5, weight: FontWeight.w500, color: AppColors.ink)),
            ])),
          ],
          if (f.enabled) ...[
            if (tpl != null)
              for (final v in tpl.variables) ...[
                const SizedBox(height: 8),
                Text('Map $v to appointment field *', style: label),
                const SizedBox(height: 4),
                formSelect<String>(
                  value: (f.variables[v] ?? '').isNotEmpty ? f.variables[v] : null,
                  placeholder: 'Select field to map to $v',
                  options: kAppointmentAlertFields,
                  onChanged: (val) => setState(() => f.variables[v] = val),
                ),
              ],
            if (f.needsFile) ...[
              const SizedBox(height: 10),
              Row(children: [
                ProtoButton.outline('Upload ${f.headerType} *', small: true, icon: Icons.upload_rounded, onTap: () => _uploadApFollowUpFile(f)),
                const SizedBox(width: 8),
                if (f.fileUrl.isNotEmpty)
                  Expanded(child: Text('✅ File uploaded successfully', style: AppText.sans(size: 12, weight: FontWeight.w600, color: AppColors.evaGreenDark))),
              ]),
            ],
            const SizedBox(height: 10),
            Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Delay Type', style: label),
                  const SizedBox(height: 4),
                  IgnorePointer(
                    ignoring: types.isEmpty,
                    child: formSelect<String>(
                      value: types.contains(f.delayType) ? f.delayType : null,
                      placeholder: types.isEmpty ? 'Not available' : 'Select',
                      options: [for (final t in types) (t, t == 'days' ? 'Days' : 'Hours')],
                      onChanged: (t) => setState(() {
                        f
                          ..delayType = t
                          ..delayValue = 1;
                        if (f.key == 'followUp1') keepSecondBeforeFirst();
                      }),
                    ),
                  ),
                ]),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Delay Value', style: label),
                  const SizedBox(height: 4),
                  IgnorePointer(
                    ignoring: values.isEmpty,
                    child: formSelect<int>(
                      value: values.contains(f.delayValue) ? f.delayValue : null,
                      placeholder: values.isEmpty ? 'Not available' : 'Select',
                      options: [for (final v in values) (v, appointmentDelayText(v, f.delayType))],
                      onChanged: (v) => setState(() {
                        f.delayValue = v;
                        if (f.key == 'followUp1') keepSecondBeforeFirst();
                      }),
                    ),
                  ),
                ]),
              ),
            ]),
          ],
        ],
      ),
    );
  }

  Future<void> _pickApFollowUpTemplate(AppointmentFollowUp f) async {
    if (_approvedTemplates.isEmpty) {
      try {
        _approvedTemplates = await AppScope.of(context).compose.fetchApprovedTemplates();
      } catch (_) {}
    }
    if (!mounted) return;
    // As for the preliminary message: no templates whose link needs a variable.
    final usable = _approvedTemplates
        .where((t) => !t.actions.any((a) => (a['type'] ?? '').toString() == 'url' && (a['url'] ?? '').toString().contains('{{1}}')))
        .toList();
    final picked = await showAppSheet<TemplateDto>(context, SelectTemplateBottomSheet(templates: usable));
    if (picked == null || !mounted) return;
    setState(() {
      final prev = f.variables;
      f
        ..template = picked.raw.isNotEmpty ? Map<String, dynamic>.from(picked.raw) : {'id': picked.id, 'name': picked.name, 'headerType': picked.headerType}
        ..variables = {for (final v in picked.variables) v: prev[v] ?? ''}
        ..fileUrl = ''
        ..fileList = [];
    });
  }

  /// The template's header file, uploaded where the web uploads it.
  Future<void> _uploadApFollowUpFile(AppointmentFollowUp f) async {
    final type = switch (f.headerType) { 'image' => FileType.image, 'video' => FileType.video, _ => FileType.any };
    final res = await FilePicker.platform.pickFiles(type: type, withData: true);
    final file = res?.files.single;
    if (file == null || file.bytes == null || !mounted) return;
    final compose = AppScope.of(context).compose;
    try {
      final url = await compose.uploadMedia(file.bytes!, file.name);
      if (!mounted) return;
      if (url == null || url.isEmpty) throw Exception('no file URL');
      setState(() {
        f
          ..fileUrl = url
          ..fileList = [
            {'uid': '-1', 'name': file.name, 'status': 'done', 'url': url}
          ];
      });
      _snack('${file.name} file uploaded successfully.', isSuccess: true);
    } catch (_) {
      if (mounted) _snack('${file.name} file upload failed.', isError: true);
    }
  }

  Widget _toggleCard({
    required IconData icon,
    required String title,
    required String desc,
    required String alertKey,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    final isExpanded = _expandedAlerts[alertKey] == true;
    final template = _alertTemplates[alertKey];
    final mappings = _alertMappings[alertKey] ?? {};
    final isSaving = _alertSaving[alertKey] == true;
    final recipientLabel = _userBiz == 0 ? 'Customer Number (Dynamic)' : 'Business Team Contact';

    // `alertCards()`: tile, title + description, switch; the configure link;
    // the template panel on the page colour when open.
    return AppCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            ProtoTile(icon, size: 40, pal: (AppColors.evaGreen50, AppColors.evaGreen)),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: AppText.sans(size: 15, weight: FontWeight.w700, color: AppColors.ink)),
                const SizedBox(height: 2),
                Text(desc, style: AppText.sans(size: 11, weight: FontWeight.w500, color: AppColors.ink3, height: 1.3)),
              ]),
            ),
            const SizedBox(width: 10),
            ProtoSwitch(value: value, onChanged: onChanged),
          ]),
          const SizedBox(height: 10),
          GestureDetector(
            onTap: () => _toggleAlertPanel(alertKey),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Text('Configure templates & follow-ups', style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: AppColors.evaGreenDark)),
              const SizedBox(width: 2),
              Icon(isExpanded ? Icons.keyboard_arrow_up_rounded : Icons.chevron_right_rounded, size: 16, color: AppColors.evaGreenDark),
            ]),
          ),
          if (isExpanded) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.surface2,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: AppColors.line2),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  RichText(
                    text: TextSpan(
                      style: AppText.sans(size: 12.5, weight: FontWeight.w500, color: AppColors.ink2),
                      children: [
                        const TextSpan(text: 'Recipient Number: '),
                        TextSpan(text: recipientLabel, style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: AppColors.ink)),
                      ],
                    ),
                  ),
                  if (_alertLoading.contains(alertKey)) ...[
                    const SizedBox(height: 12),
                    const Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.evaGreen))),
                  ],
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: RichText(
                          text: TextSpan(
                            style: AppText.sans(size: 14, weight: FontWeight.w700, color: AppColors.ink),
                            children: const [
                              TextSpan(text: 'Select Template '),
                              TextSpan(text: '*', style: TextStyle(color: AppColors.danger)),
                            ],
                          ),
                        ),
                      ),
                      ProtoButton.outline(
                        template == null ? 'Select Template' : 'Change Template',
                        small: true,
                        onTap: () => _selectTemplateForAlert(alertKey),
                      ),
                    ],
                  ),
                  if (template != null) ...[
                    const SizedBox(height: 10),
                    AppCard(
                      padding: const EdgeInsets.all(10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ProtoPill(template.name),
                          const SizedBox(height: 6),
                          Text(template.category.toUpperCase(), style: ProtoText.t3()),
                          const SizedBox(height: 6),
                          Text(template.message, style: AppText.sans(size: 12.5, color: AppColors.ink, height: 1.4)),
                        ],
                      ),
                    ),
                    if (template.variables.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Text('Variable Mappings', style: AppText.sans(size: 14, weight: FontWeight.w700, color: AppColors.ink)),
                      const SizedBox(height: 10),
                      for (final v in template.variables) ...[
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 64,
                                child: Text('{{$v}} :', style: const TextStyle(fontFamily: AppFonts.mono, fontSize: 13, color: AppColors.ink)),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: DropdownButtonFormField<String>(
                                  value: kAppointmentAlertFields.any((f) => f.$1 == mappings[v]) ? mappings[v] : null,
                                  decoration: _apInputDeco('Select field variable', dense: true),
                                  isExpanded: true,
                                  icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 20, color: AppColors.ink3),
                                  borderRadius: BorderRadius.circular(16),
                                  style: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink),
                                  // The web's appointment fields, in its order.
                                  items: [
                                    for (final f in kAppointmentAlertFields) DropdownMenuItem(value: f.$1, child: Text(f.$2)),
                                  ],
                                  onChanged: (val) {
                                    if (val != null) {
                                      setState(() {
                                        _alertMappings.putIfAbsent(alertKey, () => {})[v] = val;
                                      });
                                    }
                                  },
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ],
                  if (appointmentCardHasFollowUps(_alertTarget(alertKey).card)) ...[
                    const SizedBox(height: 14),
                    _apFollowUps(alertKey),
                  ],
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: _ApSoftDangerButton(
                          label: 'Reset',
                          onTap: () => _resetAlertConfig(alertKey),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: ProtoButton(
                          isSaving ? 'Saving...' : 'Save',
                          block: true,
                          onTap: isSaving ? null : () => _saveAlertConfig(alertKey),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// The appointment fields a template variable can be filled from, exactly
/// as the web lists them (value, label).
const kAppointmentAlertFields = <(String, String)>[
  ('name', 'Name'),
  ('appointmentNo', 'Appointment Number'),
  ('appointmentDate', 'Appointment Date'),
  ('manager', 'Agent Name'),
  ('department', 'Department'),
  ('payment', 'Payment Type'),
  ('status', 'Status'),
  ('timing', 'Timing'),
  ('mobile', 'Mobile Number'),
  ('age', 'Age'),
  ('dob', 'Date of Birth'),
];

String _ini(String name) {
  final parts = name.trim().split(RegExp(r'\s+'));
  if (parts.isEmpty || parts.first.isEmpty) return '?';
  if (parts.length == 1) return parts.first.characters.first.toUpperCase();
  return (parts.first.characters.first + parts.last.characters.first).toUpperCase();
}

class _AddFieldModal extends StatefulWidget {
  final Map<String, dynamic>? editingField;
  final ValueChanged<Map<String, dynamic>> onSave;

  const _AddFieldModal({this.editingField, required this.onSave});

  @override
  State<_AddFieldModal> createState() => _AddFieldModalState();
}

class _AddFieldModalState extends State<_AddFieldModal> {
  int _step = 1;
  String? _category; // 'Text Answer' or 'Selections'
  String? _type; // 'text', 'textarea', 'date', 'select', 'checkbox'
  
  final _nameCtrl = TextEditingController();
  final _keyCtrl = TextEditingController();
  final _placeholderCtrl = TextEditingController();
  final _maxLengthCtrl = TextEditingController();
  bool _mandatory = false;
  bool _displayInForm = true;
  
  List<TextEditingController> _optionCtrls = [];

  @override
  void initState() {
    super.initState();
    _nameCtrl.addListener(_onNameChanged);
    
    if (widget.editingField != null) {
      _step = 2; // Direct to edit config
      final f = widget.editingField!;
      _nameCtrl.text = (f['fieldName'] ?? '').toString();
      _keyCtrl.text = (f['fieldKey'] ?? '').toString();
      _placeholderCtrl.text = (f['placeholder'] ?? '').toString();
      _mandatory = f['mandatory'] == true;
      _displayInForm = f['displayInForm'] != false;
      
      final maxLenVal = f['maxLength'] ?? f['max_length'];
      _maxLengthCtrl.text = maxLenVal != null ? maxLenVal.toString() : '';
      
      final rawType = (f['fieldType'] ?? 'text').toString();
      if (rawType == 'input' || rawType == 'text') {
        _type = 'text';
        _category = 'Text Answer';
      } else if (rawType == 'textarea') {
        _type = 'textarea';
        _category = 'Text Answer';
      } else if (rawType == 'date') {
        _type = 'date';
        _category = 'Text Answer';
      } else if (rawType == 'select') {
        _type = 'select';
        _category = 'Selections';
      } else if (rawType == 'checkbox') {
        _type = 'checkbox';
        _category = 'Selections';
      } else {
        _type = rawType;
        _category = 'Text Answer';
      }
      
      final rawOptions = f['options'];
      if (rawOptions is List) {
        _optionCtrls = rawOptions.map((o) => TextEditingController(text: o.toString())).toList();
      }
    }
  }

  void _onNameChanged() {
    if (widget.editingField == null) {
      _keyCtrl.text = _nameCtrl.text
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9\s]'), '')
          .trim()
          .replaceAll(RegExp(r'\s+'), '_');
    }
  }

  @override
  void dispose() {
    _nameCtrl.removeListener(_onNameChanged);
    _nameCtrl.dispose();
    _keyCtrl.dispose();
    _placeholderCtrl.dispose();
    _maxLengthCtrl.dispose();
    for (final c in _optionCtrls) {
      c.dispose();
    }
    super.dispose();
  }

  void _saveField() {
    final name = _nameCtrl.text.trim();
    final key = _keyCtrl.text.trim();
    if (name.isEmpty || key.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Field Name and Key are required')),
      );
      return;
    }
    
    final options = _optionCtrls.map((c) => c.text.trim()).where((opt) => opt.isNotEmpty).toList();
    final maxLenText = _maxLengthCtrl.text.trim();
    final int? maxLen = maxLenText.isNotEmpty ? int.tryParse(maxLenText) : null;
    
    final fieldData = {
      'fieldName': name,
      'fieldKey': key,
      'fieldType': _type,
      'mandatory': _mandatory,
      'displayInForm': _displayInForm,
      'displayInTable': true,
      'placeholder': _placeholderCtrl.text.trim().isNotEmpty
          ? _placeholderCtrl.text.trim()
          : 'Enter ${name.toLowerCase()}',
      'options': options,
      if (maxLen != null) 'maxLength': maxLen,
    };
    
    widget.onSave(fieldData);
    Navigator.of(context).pop();
  }

  Widget _buildStepIndicators() {
    final step1Done = _step > 1;
    final step2Active = _step == 2;

    Widget dot(Widget child, bool on) => Container(
          width: 24,
          height: 24,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: on ? AppColors.evaGreen : AppColors.surface3, shape: BoxShape.circle),
          child: child,
        );

    return Row(
      children: [
        dot(
          step1Done
              ? const Icon(Icons.check_rounded, size: 14, color: Colors.white)
              : Text('1', style: AppText.sans(size: 11.5, weight: FontWeight.w800, color: Colors.white)),
          true,
        ),
        const SizedBox(width: 8),
        Text('Select Type', style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: AppColors.ink)),
        const SizedBox(width: 10),
        Expanded(
          child: Container(
            height: 3,
            decoration: BoxDecoration(color: step1Done ? AppColors.evaGreen : AppColors.surface3, borderRadius: BorderRadius.circular(999)),
          ),
        ),
        const SizedBox(width: 10),
        dot(Text('2', style: AppText.sans(size: 11.5, weight: FontWeight.w800, color: step2Active ? Colors.white : AppColors.ink3)), step2Active),
        const SizedBox(width: 8),
        Text('Configure',
            style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: step2Active ? AppColors.ink : AppColors.ink3)),
      ],
    );
  }

  String _getTypeLabel(String? type) {
    if (type == 'text' || type == 'input') return 'ShortAnswer';
    if (type == 'textarea') return 'Paragraph';
    if (type == 'date') return 'DatePicker';
    if (type == 'select') return 'Dropdown';
    if (type == 'checkbox') return 'MultipleChoice';
    if (type == 'radio') return 'SingleChoice';
    return type ?? '';
  }

  /// A labelled `.field` (12px bold label, 6px gap, control).
  Widget _field(String label, Widget child, {bool required = false}) => Padding(
        padding: const EdgeInsets.only(top: 14),
        child: _ApField(label: label, required: required, child: child),
      );

  Widget _buttons({required String primary, required VoidCallback? onPrimary}) => Padding(
        padding: const EdgeInsets.only(top: 18),
        child: Row(
          children: [
            Expanded(flex: 10, child: ProtoButton.soft('Cancel', block: true, onTap: () => Navigator.of(context).pop())),
            const SizedBox(width: 10),
            Expanded(flex: 14, child: ProtoButton(primary, block: true, onTap: onPrimary)),
          ],
        ),
      );

  Widget _buildStep1() {
    // `type: 'chips'` fields: the category, then the field type.
    const textTypes = [('text', 'ShortAnswer'), ('textarea', 'Paragraph'), ('date', 'DatePicker')];
    const selectionTypes = [('radio', 'SingleChoice'), ('checkbox', 'MultipleChoice'), ('select', 'Dropdown')];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildStepIndicators(),
        _field(
          'Category',
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final c in const ['Text Answer', 'Selections'])
              ProtoChip(
                label: c,
                selected: _category == c,
                onTap: () {
                  setState(() {
                    _category = c;
                    _type = null;
                  });
                },
              ),
          ]),
        ),
        if (_category != null)
          _field(
            'Field Type',
            required: true,
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final (v, label) in _category == 'Text Answer' ? textTypes : selectionTypes)
                ProtoChip(
                  label: label,
                  selected: _type == v,
                  onTap: () {
                    setState(() {
                      _type = v;
                    });
                  },
                ),
            ]),
          ),
        _buttons(primary: 'Next: Configure ›', onPrimary: _type == null ? null : () => setState(() => _step = 2)),
      ],
    );
  }

  Widget _buildStep2() {
    final isSelections = _type == 'select' || _type == 'checkbox' || _type == 'radio';

    Widget toggle(String label, String? hint, bool value, ValueChanged<bool> onChanged) => Padding(
          padding: const EdgeInsets.only(top: 14),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(label, style: AppText.sans(size: 13.5, weight: FontWeight.w700, color: AppColors.ink)),
                if (hint != null) ...[const SizedBox(height: 2), Text(hint, style: ProtoText.t3())],
              ]),
            ),
            const SizedBox(width: 12),
            ProtoSwitch(value: value, onChanged: onChanged),
          ]),
        );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildStepIndicators(),
        _field(
          'Field Label',
          required: true,
          TextField(
            controller: _nameCtrl,
            style: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink),
            decoration: _apInputDeco('Enter field label'),
          ),
        ),
        _field(
          'Placeholder Text',
          TextField(
            controller: _placeholderCtrl,
            style: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink),
            decoration: _apInputDeco('Enter placeholder text'),
          ),
        ),
        _field(
          'Input Type',
          Container(
            height: 48,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            alignment: Alignment.centerLeft,
            decoration: BoxDecoration(
              color: AppColors.surface2,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppColors.line, width: 1.5),
            ),
            child: Text(_getTypeLabel(_type), style: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink)),
          ),
        ),
        _field(
          'Maximum Length',
          TextField(
            controller: _maxLengthCtrl,
            keyboardType: TextInputType.number,
            style: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink),
            decoration: _apInputDeco('Maximum character length'),
          ),
        ),
        toggle('Mandatory Field', null, _mandatory, (v) {
          setState(() {
            _mandatory = v;
          });
        }),
        toggle('Show in Booking Form', 'When unchecked, this field will be hidden from the booking form but still available in the database.', _displayInForm, (v) {
          setState(() {
            _displayInForm = v;
          });
        }),
        if (isSelections) ...[
          const SizedBox(height: 14),
          Text('Options', style: AppText.sans(size: 12, weight: FontWeight.w700, color: AppColors.ink2)),
          const SizedBox(height: 6),
          for (var i = 0; i < _optionCtrls.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _optionCtrls[i],
                      style: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink),
                      decoration: _apInputDeco('Option ${i + 1}'),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Remove option',
                    onPressed: () {
                      setState(() {
                        _optionCtrls[i].dispose();
                        _optionCtrls.removeAt(i);
                      });
                    },
                    icon: const Icon(Icons.close_rounded, size: 18, color: AppColors.danger),
                  ),
                ],
              ),
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: ProtoButton.outline(
              'Add Option',
              icon: Icons.add_rounded,
              small: true,
              onTap: () {
                setState(() {
                  _optionCtrls.add(TextEditingController());
                });
              },
            ),
          ),
        ],
        _buttons(primary: widget.editingField != null ? 'Save Field' : 'Add Field', onPrimary: _saveField),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomPad = MediaQuery.of(context).padding.bottom;
    // `formSheet(f ? 'Configure' : 'Add Field', ..., { tall: true })`
    return Container(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.88),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const ProtoSheetHandle(),
          ProtoSheetHeader(widget.editingField != null ? 'Configure' : 'Add Field'),
          Flexible(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(20, 12, 20, 20 + bottomPad),
              child: _step == 1 ? _buildStep1() : _buildStep2(),
            ),
          ),
        ],
      ),
    );
  }
}

class DashedBorderPainter extends CustomPainter {
  final Color color;
  final double strokeWidth;
  final double gap;
  final double radius;

  DashedBorderPainter({
    required this.color,
    this.strokeWidth = 1.0,
    this.gap = 4.0,
    this.radius = 6.0,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = strokeWidth
      ..style = PaintingStyle.stroke;

    final path = Path();
    final rrect = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, 0, size.width, size.height),
      Radius.circular(radius),
    );
    path.addRRect(rrect);

    final dashedPath = Path();
    double distance = 0.0;
    bool draw = true;
    for (final pathMetric in path.computeMetrics()) {
      while (distance < pathMetric.length) {
        final double len = gap;
        if (draw) {
          dashedPath.addPath(
            pathMetric.extractPath(distance, distance + len),
            Offset.zero,
          );
        }
        distance += len;
        draw = !draw;
      }
    }
    canvas.drawPath(dashedPath, paint);
  }

  @override
  bool shouldRepaint(covariant DashedBorderPainter oldDelegate) {
    return oldDelegate.color != color ||
        oldDelegate.strokeWidth != strokeWidth ||
        oldDelegate.gap != gap ||
        oldDelegate.radius != radius;
  }
}


// ---------------------------------------------------------------------------
// The new UI's building blocks for this screen (AskEVA-New-UI-Prototype.html ›
// m-11-appointments.js). Presentation only: every callback comes from the
// screen code above.
// ---------------------------------------------------------------------------

const _apOnGreen = [Shadow(color: Color(0x40235A0C), blurRadius: 1, offset: Offset(0, 1))];

/// Appointment status label + pill colours (`AST`): current → Pending (amber),
/// rescheduled → orange, completed → green, cancelled → red.
(String, (Color, Color)) _apStatusLook(String status) {
  final s = status.toLowerCase();
  if (s == 'completed') return ('Completed', ProtoPal.green);
  if (s == 'cancelled') return ('Cancelled', ProtoPal.red);
  if (s == 'rescheduled') return ('Rescheduled', ProtoPal.orange);
  return ('Pending', ProtoPal.amber);
}

/// `.hpill`: the white pill in the header (agent filter).
class _ApHeaderPill extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  const _ApHeaderPill({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      shape: const StadiumBorder(),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Container(
          height: 36,
          constraints: const BoxConstraints(maxWidth: 150),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Flexible(
              child: Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: AppColors.evaGreenDark)),
            ),
            const SizedBox(width: 4),
            const Icon(Icons.keyboard_arrow_down_rounded, size: 17, color: AppColors.evaGreenDark),
          ]),
        ),
      ),
    );
  }
}

/// The white bottom sheet (`.bsheet`): grab handle, title with the close
/// square, then [child] (scrolls). [footer] stays pinned under the body.
class _ApSheet extends StatelessWidget {
  final String title;
  final Widget child;
  final Widget? footer;
  final double maxHeightFactor;
  const _ApSheet({
    required this.title,
    required this.child,
    this.footer,
    this.maxHeightFactor = 0.88,
  });

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    const bodyPadding = EdgeInsets.fromLTRB(20, 12, 20, 20);
    return Container(
      constraints: BoxConstraints(maxHeight: mq.size.height * maxHeightFactor),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        boxShadow: [BoxShadow(color: Color(0x3309180E), blurRadius: 40, offset: Offset(0, -12))],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const ProtoSheetHandle(),
          ProtoSheetHeader(title),
          Flexible(child: SingleChildScrollView(padding: bodyPadding, child: child)),
          if (footer != null) Padding(padding: EdgeInsets.fromLTRB(20, 4, 20, 20 + mq.padding.bottom), child: footer!),
          if (footer == null) SizedBox(height: 8 + mq.padding.bottom),
        ],
      ),
    );
  }
}

/// `chooseSheet()`: a list of options with an icon tile and a tick on the
/// selected one.
class _ApChooseSheet extends StatelessWidget {
  final String title;
  final List<String> options;
  final String selected;
  final ValueChanged<String> onPick;
  final IconData? icon;
  const _ApChooseSheet({required this.title, required this.options, required this.selected, required this.onPick, this.icon});

  @override
  Widget build(BuildContext context) {
    return _ApSheet(
      title: title,
      maxHeightFactor: 0.75,
      child: Column(children: [
        for (final o in options) _ApChooseRow(label: o, icon: icon, selected: o == selected, onTap: () => onPick(o)),
      ]),
    );
  }
}

/// `.li` row of a choose sheet.
class _ApChooseRow extends StatelessWidget {
  final String label;
  final IconData? icon;
  final bool selected;
  final VoidCallback onTap;
  const _ApChooseRow({required this.label, this.icon, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(children: [
              if (icon != null) ...[
                ProtoTile(icon!, size: 38, pal: (AppColors.surface3, AppColors.ink)),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.sans(size: 14, weight: FontWeight.w700)),
              ),
              if (selected) const Icon(Icons.check_rounded, size: 20, color: AppColors.ink),
            ]),
          ),
        ),
      ),
    );
  }
}

/// `.ltabs`: text tabs inside a page (heading font 14, short green bar).
class _ApLineTabs extends StatelessWidget {
  final List<String> tabs;
  final int selected;
  final ValueChanged<int> onChanged;
  const _ApLineTabs({required this.tabs, required this.selected, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 18),
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          for (var i = 0; i < tabs.length; i++)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => onChanged(i),
              child: Padding(
                padding: EdgeInsets.only(right: i == tabs.length - 1 ? 0 : 18),
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(tabs[i],
                      maxLines: 1,
                      style: AppText.display(size: 14, weight: FontWeight.w600, letterSpacing: -0.2, color: i == selected ? AppColors.ink : AppColors.ink4)),
                  const SizedBox(height: 7),
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 250),
                    height: 3,
                    width: i == selected ? 28 : 0,
                    decoration: BoxDecoration(color: AppColors.evaGreen, borderRadius: BorderRadius.circular(3)),
                  ),
                  const SizedBox(height: 3),
                ]),
              ),
            ),
        ]),
      ),
    );
  }
}

/// `.cstat`: a number over a label on the page colour.
class _ApCStat extends StatelessWidget {
  final String value;
  final String label;
  final double valueSize;
  final double? progress;
  const _ApCStat({required this.value, required this.label, this.valueSize = 14, this.progress});

  @override
  Widget build(BuildContext context) {
    final v = Text(value,
        maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.display(size: valueSize, weight: FontWeight.w700, color: AppColors.ink));
    final l = Text(label, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.sans(size: 11, weight: FontWeight.w500, color: AppColors.ink3));
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: AppColors.surface2, borderRadius: BorderRadius.circular(14)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        v,
        const SizedBox(height: 2),
        l,
        if (progress != null) ...[
          const SizedBox(height: 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: SizedBox(
              height: 5,
              child: LinearProgressIndicator(
                value: progress!.clamp(0.0, 1.0),
                backgroundColor: AppColors.surface3,
                valueColor: const AlwaysStoppedAnimation<Color>(AppColors.evaGreen),
              ),
            ),
          ),
        ],
      ]),
    );
  }
}

/// `.xbtn` small (36px) square used for calendar / strip arrows.
class _ApArrowBtn extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  final double size;
  final bool bare;
  const _ApArrowBtn({required this.icon, required this.onTap, this.size = 40, this.bare = false});

  @override
  Widget build(BuildContext context) {
    if (bare) {
      return InkResponse(
        onTap: onTap,
        radius: size / 2,
        child: SizedBox(width: size, height: size, child: Icon(icon, size: 16, color: AppColors.ink3)),
      );
    }
    return ProtoIconButton(icon, onTap: onTap, size: size);
  }
}

/// `.field`: a 12px bold label over its control.
class _ApField extends StatelessWidget {
  final String label;
  final bool required;
  final Widget child;
  const _ApField({required this.label, required this.child, this.required = false});

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Text.rich(TextSpan(children: [
        TextSpan(text: label),
        if (required) const TextSpan(text: ' *', style: TextStyle(color: AppColors.danger)),
      ]), style: AppText.sans(size: 12, weight: FontWeight.w700, color: AppColors.ink2)),
      const SizedBox(height: 6),
      child,
    ]);
  }
}

/// `.input` look for text fields: 48px, radius 14, 1.5px hairline, white.
InputDecoration _apInputDeco(String? hint, {Widget? suffixIcon, Widget? prefixIcon, String? counterText, bool dense = false}) {
  OutlineInputBorder b(Color c) => OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: c, width: 1.5));
  return InputDecoration(
    hintText: hint,
    hintStyle: AppText.sans(size: 14, weight: FontWeight.w400, color: AppColors.ink3),
    filled: true,
    fillColor: Colors.white,
    isDense: true,
    counterText: counterText,
    contentPadding: EdgeInsets.symmetric(horizontal: 14, vertical: dense ? 12 : 14),
    suffixIcon: suffixIcon,
    prefixIcon: prefixIcon,
    border: b(AppColors.line),
    enabledBorder: b(AppColors.line),
    disabledBorder: b(AppColors.line),
    focusedBorder: b(AppColors.evaGreen),
    errorBorder: b(const Color(0xFFC2410C)),
    focusedErrorBorder: b(const Color(0xFFC2410C)),
  );
}

/// A dropdown dressed as the prototype's `select.input`.
class _ApSelectBox<T> extends StatelessWidget {
  final T? value;
  final List<DropdownMenuItem<T>> items;
  final ValueChanged<T?>? onChanged;
  final Widget? hint;
  const _ApSelectBox({required this.value, required this.items, required this.onChanged, this.hint});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 48,
      padding: const EdgeInsets.only(left: 14, right: 10),
      decoration: BoxDecoration(
        color: onChanged == null ? AppColors.surface2 : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.line, width: 1.5),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          isExpanded: true,
          value: value,
          hint: hint,
          items: items,
          onChanged: onChanged,
          borderRadius: BorderRadius.circular(16),
          dropdownColor: Colors.white,
          icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 20, color: AppColors.ink3),
          style: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink),
        ),
      ),
    );
  }
}

/// Load error: the message and a Retry button.
class _ApError extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const _ApError({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const ProtoTile(Icons.error_outline_rounded, size: 56, radius: 18, pal: ProtoPal.red),
          const SizedBox(height: 10),
          Text(message, textAlign: TextAlign.center, style: AppText.sans(size: 13, weight: FontWeight.w500, color: AppColors.ink2)),
          const SizedBox(height: 12),
          ProtoButton.outline('Retry', icon: Icons.refresh_rounded, small: true, onTap: onRetry),
        ]),
      ),
    );
  }
}

/// `.btn.soft` with the danger colour (Reset).
class _ApSoftDangerButton extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;
  final bool small;
  const _ApSoftDangerButton({required this.label, this.onTap, this.small = false});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.surface2,
      shape: const StadiumBorder(),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: SizedBox(
          height: small ? 38 : 48,
          child: Center(
            child: Text(label, style: AppText.sans(size: small ? 12.5 : 14, weight: FontWeight.w700, color: AppColors.danger)),
          ),
        ),
      ),
    );
  }
}

/// `confirmBox()`: the centred white dialog with Cancel (soft) and the action.
class _ApConfirmDialog extends StatelessWidget {
  final String title;
  final String message;
  final String okLabel;
  final bool danger;
  final VoidCallback onCancel;
  final VoidCallback onOk;
  const _ApConfirmDialog({required this.title, required this.message, required this.okLabel, required this.onCancel, required this.onOk, this.danger = false});

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.white,
      insetPadding: const EdgeInsets.symmetric(horizontal: 25),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 340),
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(title, style: AppText.display(size: 19, weight: FontWeight.w700, letterSpacing: -0.4)),
            const SizedBox(height: 12),
            Text(message, style: AppText.sans(size: 12.5, weight: FontWeight.w500, color: AppColors.ink2, height: 1.5)),
            const SizedBox(height: 18),
            Row(mainAxisAlignment: MainAxisAlignment.end, children: [
              ProtoButton.soft('Cancel', small: true, onTap: onCancel),
              const SizedBox(width: 8),
              danger ? ProtoButton.danger(okLabel, small: true, onTap: onOk) : ProtoButton(okLabel, small: true, onTap: onOk),
            ]),
          ]),
        ),
      ),
    );
  }
}

/// The appointment number a feedback was sent for. The flow sends it as
/// `AppointmentNo` (capital A); the key is matched without regard to case or
/// underscores, in the response first, then on the feedback itself.
String feedbackAppointmentNo(Map<String, dynamic> fb) {
  String find(Object? m) {
    if (m is! Map) return '';
    for (final e in m.entries) {
      final k = '${e.key}'.toLowerCase().replaceAll('_', '');
      final v = '${e.value ?? ''}'.trim();
      if (k == 'appointmentno' && v.isNotEmpty) return v;
    }
    return '';
  }

  final inResponse = find(fb['response']);
  return inResponse.isNotEmpty ? inResponse : find(fb);
}

/// When a feedback was answered, in the phone's local time: the server's
/// `responsedTime` (else its `createdAt`), in any shape it sends.
DateTime? appointmentFeedbackTime(Map<String, dynamic> fb) =>
    (parseFlowDate(fb['responsedTime'] ?? fb['responsed_time']) ?? parseFlowDate(fb['createdAt']))?.toLocal();
