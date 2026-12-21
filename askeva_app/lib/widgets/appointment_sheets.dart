import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api/app_scope.dart';
import '../api/dto.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import 'dashboard_sheets.dart' show appToast;
import 'proto_ui.dart';
import 'skeleton.dart';

/// Booking-form fields the New Appointment sheet draws itself.
const Set<String> kBuiltInBookingFieldKeys = {'name', 'mobile', 'email', 'age', 'dob', 'department', 'manager', 'appointmentDate', 'timing', 'description', 'appointmentMode', 'payment', 'bio'};

/// The custom fields from Booking Settings that the New Appointment form adds,
/// as on the web: each field shown in the form that the sheet doesn't already
/// draw, in the configured order.
List<Map<String, dynamic>> customBookingFormFields(List<Map<String, dynamic>> fields) => [
  for (final f in fields)
    if (f['displayInForm'] != false && (f['fieldKey'] ?? '').toString().trim().isNotEmpty && !kBuiltInBookingFieldKeys.contains((f['fieldKey'] ?? '').toString().trim())) f,
];

/// The department an agent takes appointments for: `config.appointment.department`.
String appointmentAgentDepartment(Map<String, dynamic> agent) {
  final config = agent['config'];
  final appt = config is Map ? config['appointment'] : null;
  return appt is Map ? (appt['department'] ?? '').toString().trim() : '';
}

/// The agents the New Appointment form offers, as on the web: from the active
/// agents (GET /agents/agents?activeOnly=true), those switched on for
/// Appointments (`agentType.appointment`) that have an appointment setup
/// (`config.appointment`). The owner and admins choose from all of them;
/// anyone else only from their own record.
List<Map<String, dynamic>> appointmentFormAgents(List<Map<String, dynamic>> agents, {String? role, String? email}) {
  final r = (role ?? '').trim().toLowerCase();
  final me = (email ?? '').trim().toLowerCase();
  final visible = (r == 'client' || r == 'admin')
      ? agents
      : agents.where((a) => me.isNotEmpty && (a['email'] ?? '').toString().trim().toLowerCase() == me);
  return [
    for (final a in visible)
      if (a['agentType'] is Map && (a['agentType'] as Map)['appointment'] == true && a['config'] is Map && (a['config'] as Map)['appointment'] is Map) a,
  ];
}

/// The New Appointment departments: each department those agents take
/// appointments for, once, in the order they first appear.
List<String> appointmentFormDepartments(List<Map<String, dynamic>> agents) => [
  ...{for (final a in agents) appointmentAgentDepartment(a)}.where((d) => d.isNotEmpty),
];

/// The order the New Appointment form shows its fields in, as on the web:
/// the Booking Form's order (set by drag and drop), leaving out fields
/// switched off there, with Payment last. The fields a booking can't do
/// without (name, mobile, department, user, date, time, payment) always show.
/// With no Booking Form settings it's the sheet's usual layout.
List<String> bookingFormOrder(List<Map<String, dynamic>> fields) {
  const defaults = ['name', 'age', 'dob', 'mobile', 'email', 'department', 'manager', 'appointmentDate', 'timing', 'description', 'bio', 'appointmentMode', 'payment'];
  if (fields.isEmpty) return defaults;
  const required = ['name', 'mobile', 'department', 'manager', 'appointmentDate', 'timing', 'payment'];
  final order = <String>[];
  for (final f in fields) {
    final key = (f['fieldKey'] ?? '').toString().trim();
    if (key.isEmpty || order.contains(key)) continue;
    if (f['displayInForm'] == false && !required.contains(key)) continue;
    order.add(key);
  }
  for (final k in required) {
    if (!order.contains(k)) order.add(k);
  }
  order
    ..remove('payment')
    ..add('payment');
  return order;
}

/// The input a booking field gets: text, textarea, number, date, select,
/// checkbox (several answers) or radio (one answer).
String bookingFieldKind(Object? fieldType) {
  switch ((fieldType ?? '').toString().trim().toLowerCase()) {
    case 'textarea':
      return 'textarea';
    case 'number':
      return 'number';
    case 'date':
      return 'date';
    case 'select':
    case 'dropdown':
      return 'select';
    case 'checkbox':
    case 'multiplechoice':
      return 'checkbox';
    case 'radio':
    case 'singlechoice':
      return 'radio';
    default:
      return 'text';
  }
}

Future<void> showNewAppointmentSheet(BuildContext context) {
  return showModalBottomSheet(context: context, isScrollControlled: true, useSafeArea: true, backgroundColor: Colors.transparent, builder: (_) => const _NewAppointmentSheet());
}

class _NewAppointmentSheet extends StatefulWidget {
  const _NewAppointmentSheet();
  @override
  State<_NewAppointmentSheet> createState() => _NewAppointmentSheetState();
}

class _NewAppointmentSheetState extends State<_NewAppointmentSheet> {
  int _day = 0;
  int _slot = -1;
  int _mode = 0; // Virtual / Manual
  int _payType = 0; // Prepaid / Postpaid
  final _name = TextEditingController();
  final _mobile = TextEditingController();
  final _email = TextEditingController();
  final _age = TextEditingController();
  final _desc = TextEditingController();
  final _bio = TextEditingController();

  // Overlay for name suggestions (floats over form like web app dropdown)
  final _nameLayerLink = LayerLink();
  final _nameFocus = FocusNode();
  OverlayEntry? _nameOverlay;

  DateTime? _dob;
  List<Map<String, dynamic>> _allAgents = [];
  List<String> _departments = [];
  String? _selectedDept;
  Map<String, dynamic>? _selectedAgentObj;
  late final List<(String, String, DateTime)> _days;
  bool _loading = true;

  // New fields for country code select and occupied slots
  List<CountryDto> _countries = [];
  CountryDto? _selectedCountry;
  bool _loadingOccupiedSlots = false;

  // New fields for patient suggestions
  List<Map<String, dynamic>> _nameSuggestions = [];
  List<Map<String, dynamic>> _numberSuggestions = [];
  Map<String, int> _bookedSlotCounts = {};
  List<Map<String, dynamic>> _bookingFields = [];

  // Custom fields from Booking Settings: typed answers in controllers, picked
  // ones (date, option, options) in [_customValues].
  final Map<String, TextEditingController> _customText = {};
  final Map<String, Object> _customValues = {};
  List<Map<String, dynamic>> get _customFields => customBookingFormFields(_bookingFields);

  @override
  void initState() {
    super.initState();
    _initDays();
    _loadData();
  }

  void _initDays() {
    final today = DateTime.now();
    _days = List.generate(7, (i) {
      final day = today.add(Duration(days: i));
      final label = i == 0
          ? 'TODAY'
          : i == 1
          ? 'TMRW'
          : _weekDayLabel(day.weekday);
      return (label, day.day.toString(), day);
    });
  }

  String _weekDayLabel(int weekday) {
    switch (weekday) {
      case 1:
        return 'MON';
      case 2:
        return 'TUE';
      case 3:
        return 'WED';
      case 4:
        return 'THU';
      case 5:
        return 'FRI';
      case 6:
        return 'SAT';
      default:
        return 'SUN';
    }
  }

  Future<void> _loadData() async {
    try {
      final scope = AppScope.of(context);
      // The web's agent list: active agents switched on for Appointments
      // with an appointment setup, grouped by that setup's department.
      final list = appointmentFormAgents(
        await scope.agents.fetchAgents(activeOnly: true),
        role: scope.session.role,
        email: scope.session.email,
      );
      final countriesList = await scope.compose.fetchCountries();

      try {
        final config = await scope.appointments.fetchBookingConfiguration();
        final data = config['data'] ?? config;
        final rawFields = data['bookingFields'];
        if (rawFields is List) {
          _bookingFields = rawFields.whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
        }
      } catch (_) {}

      final activeAgents = list.where((m) {
        final statusVal = m['status'] ?? m['active'];
        if (statusVal == null) return true;
        final sStr = statusVal.toString().toLowerCase().trim();
        return sStr != 'false' && sStr != '0' && sStr != 'inactive' && sStr != 'disabled';
      }).toList();

      // As on the web: the departments those agents take appointments for.
      final depts = appointmentFormDepartments(activeAgents);

      CountryDto? defaultCountry;
      if (countriesList.isNotEmpty) {
        // Find India as default or first
        defaultCountry = countriesList.firstWhere((c) => c.dialCode == '91', orElse: () => countriesList.first);
      }

      if (mounted) {
        setState(() {
          _allAgents = activeAgents;
          _departments = depts;
          _countries = countriesList;
          _selectedCountry = defaultCountry;
          final deptAgents = _selectedDept != null ? _allAgents.where((a) => _agentMatchesDepartment(a, _selectedDept!)).toList() : _allAgents;
          _selectedAgentObj = deptAgents.isNotEmpty ? deptAgents.first : (_allAgents.isNotEmpty ? _allAgents.first : null);
          _loading = false;
        });

        // Load occupied slots for initial selection
        _loadOccupiedSlots();
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<String> get _activeSlots {
    if (_selectedAgentObj != null) {
      final config = _selectedAgentObj!['config'];
      if (config is Map) {
        final appointment = config['appointment'];
        if (appointment is Map) {
          final slotsVal = appointment['calculatedSlots'];
          if (slotsVal is List) {
            final result = <String>[];
            for (final item in slotsVal) {
              if (item is Map && item['slot'] != null) {
                result.add(item['slot'].toString());
              } else if (item != null) {
                result.add(item.toString());
              }
            }
            if (result.isNotEmpty) return result;
          }
        }
      }
    }
    return const [
      '9:00 AM - 9:15 AM',
      '9:15 AM - 9:30 AM',
      '9:30 AM - 9:45 AM',
      '9:45 AM - 10:00 AM',
      '10:00 AM - 10:15 AM',
      '10:15 AM - 10:30 AM',
      '10:30 AM - 10:45 AM',
      '10:45 AM - 11:00 AM',
      '11:00 AM - 11:15 AM',
      '11:15 AM - 11:30 AM',
      '11:30 AM - 11:45 AM',
      '11:45 AM - 12:00 PM',
      '12:00 PM - 12:15 PM',
      '12:15 PM - 12:30 PM',
      '12:30 PM - 12:45 PM',
      '12:45 PM - 1:00 PM',
      '1:00 PM - 1:15 PM',
      '1:15 PM - 1:30 PM',
      '1:30 PM - 1:45 PM',
      '1:45 PM - 2:00 PM',
      '2:00 PM - 2:15 PM',
      '2:15 PM - 2:30 PM',
      '2:30 PM - 2:45 PM',
      '2:45 PM - 3:00 PM',
      '3:00 PM - 3:15 PM',
      '3:15 PM - 3:30 PM',
      '3:30 PM - 3:45 PM',
      '3:45 PM - 4:00 PM',
      '4:00 PM - 4:15 PM',
      '4:15 PM - 4:30 PM',
      '4:30 PM - 4:45 PM',
      '4:45 PM - 5:00 PM',
      '5:00 PM - 5:15 PM',
      '5:15 PM - 5:30 PM',
      '5:30 PM - 5:45 PM',
      '5:45 PM - 6:00 PM',
      '6:00 PM - 6:15 PM',
      '6:15 PM - 6:30 PM',
      '6:30 PM - 6:45 PM',
      '6:45 PM - 7:00 PM',
    ];
  }

  int get _maxOccupancy {
    if (_selectedAgentObj != null) {
      final config = _selectedAgentObj!['config'];
      if (config is Map) {
        final appointment = config['appointment'];
        if (appointment is Map) {
          final occVal = appointment['occupancyPerSlot'];
          if (occVal is num) {
            return occVal.toInt();
          }
        }
      }
    }
    return 1;
  }

  bool _isSlotPast(String slotStr, DateTime selectedDate) {
    final now = DateTime.now();
    final isToday = selectedDate.year == now.year && selectedDate.month == now.month && selectedDate.day == now.day;
    if (!isToday) return false;

    if (selectedDate.isBefore(DateTime(now.year, now.month, now.day))) {
      return true;
    }

    try {
      final parts = slotStr.split(' - ');
      final startTimeStr = parts.first.trim();

      int hour = 0;
      int minute = 0;

      if (startTimeStr.toUpperCase().contains('AM') || startTimeStr.toUpperCase().contains('PM')) {
        final cleanTime = startTimeStr.replaceAll(RegExp(r'[a-zA-Z\s]'), '');
        final isPm = startTimeStr.toUpperCase().contains('PM');
        final timeParts = cleanTime.split(':');
        hour = int.parse(timeParts.first);
        if (isPm && hour < 12) hour += 12;
        if (!isPm && hour == 12) hour = 0;
        minute = timeParts.length > 1 ? int.parse(timeParts[1]) : 0;
      } else {
        final timeParts = startTimeStr.split(':');
        hour = int.parse(timeParts.first);
        minute = timeParts.length > 1 ? int.parse(timeParts[1]) : 0;
      }

      final slotTime = DateTime(now.year, now.month, now.day, hour, minute);
      return now.isAfter(slotTime);
    } catch (_) {
      return false;
    }
  }

  Future<void> _loadOccupiedSlots() async {
    if (_selectedAgentObj == null) return;
    final agentId = (_selectedAgentObj!['_id'] ?? _selectedAgentObj!['id'] ?? '').toString();
    if (agentId.isEmpty) return;

    final date = _days[_day].$3;
    final dateStr = "${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}";

    setState(() {
      _loadingOccupiedSlots = true;
    });

    try {
      final appointments = await AppScope.of(context).appointments.fetchAppointmentsByAgentAndDate(agentId: agentId, date: dateStr);

      final counts = <String, int>{};
      for (final apt in appointments) {
        final timing = apt['timing']?.toString();
        if (timing != null && timing.isNotEmpty) {
          counts[timing] = (counts[timing] ?? 0) + 1;
        }
      }

      if (mounted) {
        setState(() {
          _bookedSlotCounts = counts;
          _loadingOccupiedSlots = false;

          if (_slot >= 0) {
            final activeSlots = _activeSlots;
            if (_slot < activeSlots.length) {
              final slotStr = activeSlots[_slot];
              final isPast = _isSlotPast(slotStr, date);
              final isFull = (counts[slotStr] ?? 0) >= _maxOccupancy;
              if (isPast || isFull) {
                _slot = -1;
              }
            } else {
              _slot = -1;
            }
          }
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loadingOccupiedSlots = false;
        });
      }
    }
  }

  /// As on the web: the agent's appointment setup is for that department.
  bool _agentMatchesDepartment(Map<String, dynamic> agent, String targetDept) =>
      appointmentAgentDepartment(agent) == targetDept.trim();

  @override
  void dispose() {
    _removeNameOverlay();
    _nameFocus.dispose();
    _name.dispose();
    _mobile.dispose();
    _email.dispose();
    _age.dispose();
    _desc.dispose();
    _bio.dispose();
    for (final c in _customText.values) {
      c.dispose();
    }
    super.dispose();
  }

  // ── Overlay helpers ────────────────────────────────────────────────────────

  void _removeNameOverlay() {
    _nameOverlay?.remove();
    _nameOverlay = null;
  }

  void _showNameOverlay() {
    _removeNameOverlay();
    if (_nameSuggestions.isEmpty) return;

    final overlay = Overlay.of(context);
    _nameOverlay = OverlayEntry(
      builder: (_) => Positioned(
        width: MediaQuery.of(context).size.width - 40, // 20 padding each side
        child: CompositedTransformFollower(
          link: _nameLayerLink,
          showWhenUnlinked: false,
          offset: const Offset(0, 52),
          child: Material(
            elevation: 0,
            borderRadius: BorderRadius.circular(20),
            color: Colors.white,
            child: Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: AppColors.line2),
                boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.08), blurRadius: 12, offset: const Offset(0, 6))],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 220),
                  child: ListView.separated(
                    shrinkWrap: true,
                    padding: EdgeInsets.zero,
                    itemCount: _nameSuggestions.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 2),
                    itemBuilder: (context, i) {
                      final item = _nameSuggestions[i];
                      final name = (item['name'] ?? item['patientName'] ?? item['customerName'] ?? '').toString();
                      final number = (item['fullMobile'] ?? item['mobileNumber'] ?? item['mobile'] ?? item['phone'] ?? '').toString();
                      return InkWell(
                        onTap: () {
                          _selectCustomer(item);
                          _removeNameOverlay();
                        },
                        borderRadius: BorderRadius.circular(16),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Row(
                            children: [
                              Container(
                                width: 34,
                                height: 34,
                                alignment: Alignment.center,
                                decoration: const BoxDecoration(color: AppColors.surface3, shape: BoxShape.circle),
                                child: Text(
                                  _ini(name.isNotEmpty ? name : '?'),
                                  style: AppText.display(size: 11, weight: FontWeight.w700, color: AppColors.ink),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      name,
                                      style: AppText.sans(size: 13.5, weight: FontWeight.w700, color: AppColors.ink),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    if (number.isNotEmpty) Text(number, style: ProtoText.t3(), maxLines: 1, overflow: TextOverflow.ellipsis),
                                  ],
                                ),
                              ),
                              const Icon(Icons.north_west_rounded, size: 14, color: AppColors.ink4),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    overlay.insert(_nameOverlay!);
  }

  Future<void> _pickDob() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime.now().subtract(const Duration(days: 365 * 30)),
      firstDate: DateTime(1900),
      lastDate: DateTime.now(),
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: const ColorScheme.light(primary: AppColors.evaGreenDeep, onPrimary: Colors.white, onSurface: AppColors.ink),
          ),
          child: child!,
        );
      },
    );
    if (picked != null) {
      setState(() {
        _dob = picked;
        final now = DateTime.now();
        int age = now.year - picked.year;
        if (now.month < picked.month || (now.month == picked.month && now.day < picked.day)) {
          age--;
        }
        _age.text = age.toString();
      });
    }
  }

  void _pickDepartment() {
    showModalBottomSheet(
      context: context,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _NaPickSheet(
        title: 'Select Department',
        children: [
          for (final d in _departments)
            _NaPickRow(
              icon: Icons.apartment_rounded,
              title: d,
              selected: _selectedDept == d,
              onTap: () {
                setState(() {
                  _selectedDept = d;
                  final deptAgents = _allAgents.where((a) => _agentMatchesDepartment(a, d)).toList();
                  _selectedAgentObj = deptAgents.isNotEmpty ? deptAgents.first : null;
                  _slot = -1; // Reset slot
                });
                Navigator.of(context).pop();
                _loadOccupiedSlots();
              },
            ),
        ],
      ),
    );
  }

  void _pickAgent() {
    final deptAgents = _selectedDept != null ? _allAgents.where((a) => _agentMatchesDepartment(a, _selectedDept!)).toList() : _allAgents;
    final agentsToDisplay = deptAgents;
    if (agentsToDisplay.isEmpty) {
      appToast(context, 'No agents configured for $_selectedDept department', isError: true);
      return;
    }
    showModalBottomSheet(
      context: context,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _NaPickSheet(
        title: 'Select Agent',
        children: [
          for (final a in agentsToDisplay)
            _NaPickRow(
              icon: Icons.person_outline_rounded,
              title: (a['username'] ?? a['name'] ?? a['displayName'] ?? 'Agent').toString(),
              sub: a['role']?.toString(),
              selected: _selectedAgentObj == a,
              onTap: () {
                setState(() {
                  _selectedAgentObj = a;
                  _slot = -1; // Reset slot
                });
                Navigator.of(context).pop();
                _loadOccupiedSlots();
              },
            ),
        ],
      ),
    );
  }

  String _cleanDial(String? dial) {
    if (dial == null) return '91';
    return dial.replaceAll(RegExp(r'\D'), '');
  }

  void _pickCountry() {
    if (_countries.isEmpty) return;
    showModalBottomSheet(
      context: context,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _NaPickSheet(
        title: 'Country Code',
        builder: ListView.builder(
          shrinkWrap: true,
          padding: EdgeInsets.fromLTRB(20, 12, 20, 20 + MediaQuery.of(ctx).padding.bottom),
          itemCount: _countries.length,
          itemBuilder: (context, index) {
            final c = _countries[index];
            return _NaPickRow(
              title: c.name,
              trailing: Text(
                '+${_cleanDial(c.dialCode)}',
                style: AppText.sans(size: 11, weight: FontWeight.w700, color: AppColors.ink2),
              ),
              selected: _selectedCountry == c,
              onTap: () {
                setState(() {
                  _selectedCountry = c;
                });
                Navigator.of(context).pop();
              },
            );
          },
        ),
      ),
    );
  }

  Future<void> _fetchNameSuggestions([String query = '']) async {
    final q = query.trim().toLowerCase();
    List<Map<String, dynamic>> results = [];

    // 1. Fetch suggestions from backend API
    try {
      final apiResults = await AppScope.of(context).appointments.fetchCustomerSuggestions(type: 'name', value: query.trim());
      if (apiResults.isNotEmpty) {
        results.addAll(apiResults);
      }
    } catch (_) {}

    // 2. Also search local appointments dataset for existing customers
    try {
      final localAppts = await AppScope.of(context).appointments.fetchAppointments().catchError((_) => <AppointmentDto>[]);
      final Set<String> seen = results.map((r) => (r['name'] ?? r['patientName'] ?? '').toString().toLowerCase().trim()).toSet();
      for (final apt in localAppts) {
        if (apt.name.isEmpty) continue;
        final nLower = apt.name.trim().toLowerCase();
        final mLower = apt.mobile.trim().toLowerCase();
        if (q.isNotEmpty && !nLower.contains(q) && !mLower.contains(q)) continue;
        if (seen.contains(nLower)) continue;
        seen.add(nLower);
        results.add({'name': apt.name, 'mobile': apt.mobile, 'fullMobile': apt.mobile, 'email': apt.rawJson['email'] ?? '', 'age': apt.rawJson['age'] ?? '', 'dob': apt.rawJson['dob'] ?? ''});
      }
    } catch (_) {}

    if (mounted) {
      setState(() => _nameSuggestions = results.take(10).toList());
      if (_nameFocus.hasFocus && _nameSuggestions.isNotEmpty) {
        _showNameOverlay();
      } else {
        _removeNameOverlay();
      }
    }
  }

  void _onNameChanged(String val) {
    _fetchNameSuggestions(val);
  }

  Future<void> _onMobileChanged(String val) async {
    if (val.trim().length < 2) {
      setState(() {
        _numberSuggestions = [];
      });
      return;
    }
    try {
      final suggestions = await AppScope.of(context).appointments.fetchCustomerSuggestions(type: 'number', value: val);
      if (mounted) {
        setState(() {
          _numberSuggestions = suggestions;
        });
      }
    } catch (_) {}
  }

  void _selectCustomer(Map<String, dynamic> customer) {
    _removeNameOverlay();
    setState(() {
      _name.text = (customer['name'] ?? '').toString();
      _email.text = (customer['email'] ?? '').toString();
      final ageVal = customer['age'];
      if (ageVal != null) {
        _age.text = ageVal.toString();
      }
      final dobVal = customer['dob'];
      if (dobVal != null && dobVal.toString().isNotEmpty) {
        try {
          _dob = DateTime.tryParse(dobVal.toString());
        } catch (_) {}
      }

      final rawMobile = (customer['fullMobile'] ?? customer['mobileNumber'] ?? '').toString();
      var mobileStr = rawMobile.startsWith('+') ? rawMobile.substring(1) : rawMobile;
      mobileStr = mobileStr.replaceAll(RegExp(r'\D'), '');

      CountryDto? matchedCountry;
      for (final c in _countries) {
        final cleanDial = _cleanDial(c.dialCode);
        if (mobileStr.startsWith(cleanDial)) {
          matchedCountry = c;
          mobileStr = mobileStr.substring(cleanDial.length);
          break;
        }
      }

      if (matchedCountry != null) {
        _selectedCountry = matchedCountry;
      }
      _mobile.text = mobileStr;

      _nameSuggestions = [];
      _numberSuggestions = [];
    });
    // Dismiss keyboard after selection
    _nameFocus.unfocus();
  }

  Widget _suggestionList(List<Map<String, dynamic>> items) {
    if (items.isEmpty) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(4),
      constraints: const BoxConstraints(maxHeight: 180),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.line2),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.05), blurRadius: 10, offset: const Offset(0, 4))],
      ),
      child: ListView.separated(
        shrinkWrap: true,
        padding: EdgeInsets.zero,
        itemCount: items.length,
        separatorBuilder: (_, __) => const SizedBox(height: 2),
        itemBuilder: (context, i) {
          final item = items[i];
          final name = (item['name'] ?? '').toString();
          final number = (item['fullMobile'] ?? item['mobileNumber'] ?? '').toString();
          final company = (item['company'] ?? '').toString();
          return InkWell(
            onTap: () => _selectCustomer(item),
            borderRadius: BorderRadius.circular(16),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          style: AppText.sans(size: 13.5, weight: FontWeight.w700, color: AppColors.ink),
                        ),
                        const SizedBox(height: 2),
                        Text(number, style: ProtoText.t3()),
                      ],
                    ),
                  ),
                  if (company.isNotEmpty) ProtoPill(company, pal: ProtoPal.grey),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  bool _validateMobile(String number, String dialCode) {
    final cleanDial = _cleanDial(dialCode);
    final clean = number.replaceAll(RegExp(r'\D'), '');
    switch (cleanDial) {
      case '91':
        return clean.length == 10 && RegExp(r'^[6-9]\d{9}$').hasMatch(clean);
      case '1':
        return clean.length == 10;
      case '44':
        return clean.length == 10;
      case '61':
        return clean.length == 9;
      case '971':
        return clean.length == 9;
      case '966':
        return clean.length == 9;
      case '65':
        return clean.length == 8;
      case '60':
        return clean.length == 9 || clean.length == 10;
      default:
        return clean.length >= 7 && clean.length <= 15;
    }
  }

  String _mobileValidationErrorMessage(String dialCode) {
    final cleanDial = _cleanDial(dialCode);
    switch (cleanDial) {
      case '91':
        return 'For India (+91), enter a valid 10-digit number starting with 6-9';
      case '1':
        return 'For US/Canada (+1), enter a valid 10-digit number';
      case '44':
        return 'For UK (+44), enter a valid 10-digit number';
      case '61':
        return 'For Australia (+61), enter a valid 9-digit number';
      case '971':
        return 'For UAE (+971), enter a valid 9-digit number';
      case '966':
        return 'For Saudi Arabia (+966), enter a valid 9-digit number';
      case '65':
        return 'For Singapore (+65), enter a valid 8-digit number';
      case '60':
        return 'For Malaysia (+60), enter a valid 9 or 10-digit number';
      default:
        return 'Enter a valid mobile number (7-15 digits)';
    }
  }

  void _create() {
    void err(String m) => appToast(context, m, isError: true);
    if (_name.text.trim().isEmpty) return err('Enter the customer name');

    final dial = _cleanDial(_selectedCountry?.dialCode);
    final rawMobile = _mobile.text.trim();
    if (!_validateMobile(rawMobile, dial)) {
      return err(_mobileValidationErrorMessage(dial));
    }

    if (_slot < 0) return err('Select an appointment time');
    if (_selectedDept == null) return err('Select a department');
    if (_selectedAgentObj == null) return err('Select an agent');

    // Validate mandatory fields configured in booking form settings (Age, DOB, Description, Email, etc.)
    for (final f in _bookingFields) {
      final isMandatory = f['mandatory'] == true || f['isMandatory'] == true || f['required'] == true;
      if (!isMandatory) continue;
      // Switched off in the Booking Form: not on the form, so not asked for.
      if (f['displayInForm'] == false) continue;
      // Custom fields are checked below, by their own key.
      final rawKey = (f['fieldKey'] ?? '').toString().trim();
      if (rawKey.isNotEmpty && !kBuiltInBookingFieldKeys.contains(rawKey)) continue;

      final label = (f['fieldLabel'] ?? f['name'] ?? f['label'] ?? f['fieldKey'] ?? '').toString();
      final normKey = (f['fieldKey'] ?? f['key'] ?? f['name'] ?? f['fieldLabel'] ?? '').toString().toLowerCase();

      if (normKey.contains('age') || normKey == 'age') {
        if (_age.text.trim().isEmpty) {
          return err('Please enter $label');
        }
      } else if (normKey.contains('dob') || normKey.contains('birth') || normKey == 'dob') {
        if (_dob == null) {
          return err('Please select $label');
        }
      } else if (normKey.contains('desc') || normKey == 'description') {
        if (_desc.text.trim().isEmpty) {
          return err('Please enter $label');
        }
      } else if (normKey.contains('email') || normKey == 'email') {
        if (_email.text.trim().isEmpty) {
          return err('Please enter $label');
        }
      } else if (normKey.contains('bio') || normKey == 'bio') {
        if (_bio.text.trim().isEmpty) {
          return err('Please enter $label');
        }
      }
    }

    // Required custom fields, with the web's message.
    for (final f in _customFields) {
      if (f['mandatory'] != true) continue;
      if (_customAnswer(f) == null) {
        final name = (f['fieldName'] ?? f['fieldKey']).toString();
        return err('Please input the ${name.toLowerCase()}!');
      }
    }

    final date = _days[_day].$3;
    final dateStr = "${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}";

    final now = DateTime.now();
    final body = <String, dynamic>{
      'name': _name.text.trim(),
      'mobile': '$dial${rawMobile.replaceAll(RegExp(r'\D'), '')}',
      if (_email.text.trim().isNotEmpty) 'email': _email.text.trim(),
      if (_age.text.trim().isNotEmpty) 'age': _age.text.trim(),
      if (_dob != null) 'dob': "${_dob!.year}-${_dob!.month.toString().padLeft(2, '0')}-${_dob!.day.toString().padLeft(2, '0')}",
      'department': _selectedDept,
      'manager': _selectedAgentObj!['username'] ?? _selectedAgentObj!['name'] ?? '',
      'managerId': _selectedAgentObj!['_id'] ?? _selectedAgentObj!['id'] ?? '',
      if (_selectedAgentObj!['mobilenumber'] != null) 'agentNumber': _selectedAgentObj!['mobilenumber'].toString(),
      'appointmentDate': dateStr,
      'timing': _activeSlots[_slot],
      'mode': _mode == 0 ? 'Virtual' : 'Manual',
      'status': 'current',
      'payment': _payType == 0 ? 'prepaid' : 'postpaid',
      'createdAt': DateTime.now().toUtc().toIso8601String(),
      if (_desc.text.trim().isNotEmpty) 'description': _desc.text.trim(),
      if (_bio.text.trim().isNotEmpty) 'bio': _bio.text.trim(),
      // Custom fields under their own key, as the web saves them.
      for (final f in _customFields)
        if (_customAnswer(f) != null) (f['fieldKey'] as Object).toString().trim(): _customAnswer(f),
    };

    AppScope.of(context).appointments.createAppointment(body).catchError((_) {
      /* surfaced optimistically */
    });
    Navigator.of(context).pop();
    appToast(context, 'Appointment created for ${_name.text.trim()} at ${_activeSlots[_slot]}', isSuccess: true);
  }

  @override
  Widget build(BuildContext context) {
    // The prototype's tall sheet (`.bsheet.tall`): grab handle, title with the
    // close square, then the form fields and the Create button at the end.
    final frame = BoxDecoration(
      color: AppColors.surface,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      boxShadow: const [BoxShadow(color: Color(0x3309180E), blurRadius: 40, offset: Offset(0, -12))],
    );
    final head = [const ProtoSheetHandle(), ProtoSheetHeader('New appointment', onClose: () => Navigator.of(context).pop())];
    if (_loading) {
      return Container(
        height: MediaQuery.of(context).size.height * 0.88,
        decoration: frame,
        child: Column(
          children: [
            ...head,
            const Expanded(child: SkeletonForm(fields: 8, padding: EdgeInsets.fromLTRB(20, 12, 20, 20))),
          ],
        ),
      );
    }

    final slotWidth = (MediaQuery.of(context).size.width - 40 - 8) / 2;

    return Container(
      height: MediaQuery.of(context).size.height * 0.88,
      decoration: frame,
      child: Column(
        children: [
          ...head,
          Expanded(
            child: ListView(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 28 + MediaQuery.of(context).padding.bottom),
              children: [
                // In the Booking Form's order, as on the web.
                ..._orderedFields(slotWidth),
                const SizedBox(height: 14),
                ProtoButton('Create Appointment', icon: Icons.check_rounded, block: true, onTap: _create),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── Field order ───────────────────────────────────────────────────────────

  /// This field's Booking Form settings, if any.
  Map<String, dynamic>? _cfg(String key) {
    for (final f in _bookingFields) {
      if ((f['fieldKey'] ?? '').toString().trim() == key) return f;
    }
    return null;
  }

  /// The field's name from Booking Settings (as the web labels it), else ours.
  String _cfgLabel(String key, String fallback) {
    final n = (_cfg(key)?['fieldName'] ?? '').toString().trim();
    return n.isEmpty ? fallback : n;
  }

  bool? _cfgMandatory(String key) {
    final f = _cfg(key);
    if (f == null) return null;
    return f['mandatory'] == true || f['isMandatory'] == true || f['required'] == true;
  }

  /// Every field of the form, in [bookingFormOrder]. Age and Date of Birth
  /// share a row when they're next to each other.
  List<Widget> _orderedFields(double slotWidth) {
    final order = bookingFormOrder(_bookingFields);
    final custom = {for (final f in _customFields) (f['fieldKey'] ?? '').toString().trim(): f};
    final out = <Widget>[];
    for (var i = 0; i < order.length; i++) {
      final key = order[i];
      final next = i + 1 < order.length ? order[i + 1] : null;
      if ((key == 'age' && next == 'dob') || (key == 'dob' && next == 'age')) {
        final age = Expanded(
          flex: 10,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: _builtInField('age', slotWidth)),
        );
        final dob = Expanded(
          flex: 13,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: _builtInField('dob', slotWidth)),
        );
        out.add(Row(crossAxisAlignment: CrossAxisAlignment.start, children: key == 'age' ? [age, const SizedBox(width: 10), dob] : [dob, const SizedBox(width: 10), age]));
        i++;
        continue;
      }
      final c = custom[key];
      out.addAll(c != null ? _customField(c) : _builtInField(key, slotWidth));
    }
    return out;
  }

  /// The widgets for one of the fields the sheet draws itself.
  List<Widget> _builtInField(String key, double slotWidth) {
    switch (key) {
      case 'name':
        return [
          _label(_cfgLabel('name', 'Name'), mandatory: true),
          // The name field uses a floating overlay dropdown (like web app)
          CompositedTransformTarget(
            link: _nameLayerLink,
            child: _inputWithFocus(
              'Search existing customer or enter name',
              controller: _name,
              focusNode: _nameFocus,
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[a-zA-Z\s]'))],
              onChanged: _onNameChanged,
              onFocusGained: () => _fetchNameSuggestions(_name.text),
              onFocusLost: _removeNameOverlay,
            ),
          ),
        ];
      case 'age':
        return [
          _label(_cfgLabel('age', 'Age'), mandatory: _cfgMandatory('age')),
          _input('', controller: _age, keyboardType: TextInputType.number, inputFormatters: [FilteringTextInputFormatter.digitsOnly]),
        ];
      case 'dob':
        return [
          _label(_cfgLabel('dob', 'Date of Birth'), mandatory: _cfgMandatory('dob') ?? true),
          GestureDetector(
            onTap: _pickDob,
            child: _box(
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _dob == null ? 'dd/mm/yyyy' : "${_dob!.day.toString().padLeft(2, '0')}/${_dob!.month.toString().padLeft(2, '0')}/${_dob!.year}",
                      style: AppText.sans(size: 14, weight: FontWeight.w500, color: _dob == null ? AppColors.ink3 : AppColors.ink),
                    ),
                  ),
                  const Icon(Icons.calendar_month_outlined, size: 18, color: AppColors.ink2),
                ],
              ),
            ),
          ),
        ];
      case 'mobile':
        return [
          _label(_cfgLabel('mobile', 'Mobile Number'), mandatory: true),
          Row(
            children: [
              GestureDetector(
                onTap: _pickCountry,
                child: SizedBox(
                  width: 96,
                  child: _box(
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _selectedCountry != null ? '+${_cleanDial(_selectedCountry!.dialCode)}' : '+91',
                            style: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink),
                          ),
                        ),
                        const Icon(Icons.keyboard_arrow_down_rounded, size: 16, color: AppColors.ink3),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _input('Enter mobile number', controller: _mobile, keyboardType: TextInputType.phone, inputFormatters: [FilteringTextInputFormatter.digitsOnly], onChanged: _onMobileChanged),
              ),
            ],
          ),
          _suggestionList(_numberSuggestions),
        ];
      case 'email':
        return [_label(_cfgLabel('email', 'Email Address'), mandatory: _cfgMandatory('email')), _input('Enter email address', controller: _email)];
      case 'department':
        return [
          _label(_cfgLabel('department', 'Department'), mandatory: true),
          GestureDetector(
            onTap: _pickDepartment,
            child: _selectRow(Icons.home_outlined, _selectedDept ?? 'Select Department', placeholder: _selectedDept == null),
          ),
        ];
      case 'manager':
        // "Select User" (Agent) only appears once a Department is chosen, matching web.
        if (_selectedDept == null) return const [];
        return [
          _label(_cfgLabel('manager', 'Select User'), mandatory: true),
          GestureDetector(
            onTap: _pickAgent,
            child: _selectRow(
              null,
              _selectedAgentObj?['username'] ?? _selectedAgentObj?['name'] ?? 'Select User',
              sub: _selectedAgentObj?['role']?.toString(),
              avatar: _selectedAgentObj != null ? _ini((_selectedAgentObj!['username'] ?? _selectedAgentObj!['name'] ?? '?').toString()) : null,
              placeholder: _selectedAgentObj == null,
            ),
          ),
        ];
      case 'appointmentDate':
        return [
          _label(_cfgLabel('appointmentDate', 'Appointment Date'), mandatory: true),
          SizedBox(
            height: 70,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: _days.length,
              separatorBuilder: (_, _) => const SizedBox(width: 6),
              itemBuilder: (context, i) {
                final active = _day == i;
                // `.day`: 54×70 rounded tile, the selected one ink.
                return GestureDetector(
                  onTap: () {
                    setState(() => _day = i);
                    _loadOccupiedSlots();
                  },
                  child: Container(
                    width: 54,
                    decoration: BoxDecoration(
                      color: active ? AppColors.ink : AppColors.surface,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: active ? AppColors.ink : AppColors.line),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          _days[i].$1,
                          style: AppText.sans(size: 10.5, weight: FontWeight.w700, color: active ? Colors.white.withValues(alpha: 0.75) : AppColors.ink3),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _days[i].$2,
                          style: AppText.display(size: 19, weight: FontWeight.w600, color: active ? Colors.white : AppColors.ink, height: 1.1),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ];
      case 'timing':
        return [
          _label(_cfgLabel('timing', 'Appointment Timing'), mandatory: true),
          if (_loadingOccupiedSlots)
            SkeletonView(
              children: [
                for (var r = 0; r < 3; r++) ...[
                  if (r > 0) const SizedBox(height: 8),
                  const Row(
                    children: [
                      Expanded(child: SkeletonBox(height: 46, radius: 12)),
                      SizedBox(width: 8),
                      Expanded(child: SkeletonBox(height: 46, radius: 12)),
                    ],
                  ),
                ],
              ],
            )
          else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: List.generate(_activeSlots.length, (i) {
                final slotStr = _activeSlots[i];
                final isPast = _isSlotPast(slotStr, _days[_day].$3);
                final bookedCount = _bookedSlotCounts[slotStr] ?? 0;
                final maxOccupancy = _maxOccupancy;
                final isFull = bookedCount >= maxOccupancy;
                final isOccupied = isPast || isFull;
                final active = _slot == i;
                // `.slot`: time over the occupancy; taken ones faded and struck through.
                return GestureDetector(
                  onTap: isOccupied ? null : () => setState(() => _slot = i),
                  child: Opacity(
                    opacity: isOccupied ? 0.45 : 1,
                    child: Container(
                      width: slotWidth,
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: active ? const Color(0xFFF5FBEE) : AppColors.surface,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: active ? AppColors.evaGreen : AppColors.line, width: 1.5),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            slotStr,
                            style: AppText.sans(size: 11.5, weight: FontWeight.w700, color: AppColors.ink).copyWith(decoration: isOccupied ? TextDecoration.lineThrough : null),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            isPast ? 'Past' : (isFull ? 'Full' : '$bookedCount/$maxOccupancy'),
                            style: AppText.sans(size: 10, weight: FontWeight.w600, color: AppColors.ink3).copyWith(decoration: isOccupied ? TextDecoration.lineThrough : null),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }),
            ),
        ];
      case 'description':
        return [_label(_cfgLabel('description', 'Description'), mandatory: _cfgMandatory('description')), _input('Enter description', maxLines: 3, controller: _desc)];
      case 'bio':
        return [_label(_cfgLabel('bio', 'Bio'), mandatory: _cfgMandatory('bio')), _input('Enter bio', controller: _bio)];
      case 'appointmentMode':
        return [
          _label(_cfgLabel('appointmentMode', 'Appointment mode'), mandatory: _cfgMandatory('appointmentMode')),
          _toggle(['Virtual', 'Manual'], _mode, (i) => setState(() => _mode = i)),
        ];
      case 'payment':
        return [
          _label(_cfgLabel('payment', 'Payment Type'), mandatory: true),
          Row(
            children: [
              Expanded(child: _payCard(Icons.credit_card_rounded, 'Prepaid', 0)),
              const SizedBox(width: 12),
              Expanded(child: _payCard(Icons.schedule_rounded, 'Postpaid', 1)),
            ],
          ),
        ];
    }
    return const [];
  }

  bool _isMandatory(String keyOrName) {
    final search = keyOrName.trim().toLowerCase();
    if (search.contains('dob') || search.contains('birth') || search.contains('date of birth')) {
      return true;
    }
    final f = _bookingFields
        .where((m) => kBuiltInBookingFieldKeys.contains((m['fieldKey'] ?? '').toString().trim()))
        .firstWhere(
          (m) =>
              (m['fieldKey'] ?? m['key'] ?? m['name'] ?? m['fieldLabel'] ?? m['fieldName'] ?? '').toString().trim().toLowerCase().contains(search) ||
              search.contains((m['fieldKey'] ?? m['key'] ?? m['name'] ?? m['fieldLabel'] ?? m['fieldName'] ?? '').toString().trim().toLowerCase()),
          orElse: () => const {},
        );
    if (f.isNotEmpty) {
      return f['mandatory'] == true || f['isMandatory'] == true || f['required'] == true;
    }
    return false;
  }

  // ── Custom fields from Booking Settings ───────────────────────────────────

  TextEditingController _textFor(String key) => _customText.putIfAbsent(key, TextEditingController.new);

  static String _ymd(DateTime d) => "${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}";

  /// What's saved for a custom field, as the web sends it: text, a number,
  /// a date as YYYY-MM-DD, one option, or a list for checkboxes. Null when empty.
  Object? _customAnswer(Map<String, dynamic> f) {
    final key = (f['fieldKey'] ?? '').toString().trim();
    switch (bookingFieldKind(f['fieldType'])) {
      case 'text':
      case 'textarea':
        final t = _customText[key]?.text.trim() ?? '';
        return t.isEmpty ? null : t;
      case 'number':
        final t = _customText[key]?.text.trim() ?? '';
        return t.isEmpty ? null : (num.tryParse(t) ?? t);
      case 'date':
        final d = _customValues[key];
        return d is DateTime ? _ymd(d) : null;
      case 'checkbox':
        final v = _customValues[key];
        return v is List<String> && v.isNotEmpty ? List<String>.of(v) : null;
      default:
        final v = _customValues[key];
        return v is String && v.isNotEmpty ? v : null;
    }
  }

  List<Widget> _customField(Map<String, dynamic> f) {
    final key = (f['fieldKey'] ?? '').toString().trim();
    final name = (f['fieldName'] ?? key).toString();
    final placeholder = (f['placeholder'] ?? '').toString().trim();
    final options = ((f['options'] as List?) ?? const []).map((o) => o.toString()).where((o) => o.trim().isNotEmpty).toList();
    final maxLen = f['maxLength'] is num ? (f['maxLength'] as num).toInt() : null;
    final limit = maxLen != null && maxLen > 0 ? [LengthLimitingTextInputFormatter(maxLen)] : null;
    String hint(String verb) => placeholder.isNotEmpty ? placeholder : '$verb ${name.toLowerCase()}';

    final Widget input;
    switch (bookingFieldKind(f['fieldType'])) {
      case 'textarea':
        final rows = f['rows'] is num ? (f['rows'] as num).toInt() : 3;
        input = _input(hint('Enter'), maxLines: rows < 1 ? 3 : rows, controller: _textFor(key), inputFormatters: limit);
      case 'number':
        input = _input(
          hint('Enter'),
          controller: _textFor(key),
          keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.\-]'))],
        );
      case 'date':
        final d = _customValues[key];
        input = GestureDetector(
          onTap: () => _pickCustomDate(key),
          child: _box(
            Row(
              children: [
                Expanded(
                  child: Text(
                    d is DateTime ? "${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}" : hint('Select'),
                    style: AppText.sans(size: 14, weight: FontWeight.w500, color: d is DateTime ? AppColors.ink : AppColors.ink3),
                  ),
                ),
                const Icon(Icons.calendar_month_outlined, size: 18, color: AppColors.ink2),
              ],
            ),
          ),
        );
      case 'select':
        final v = _customValues[key];
        input = GestureDetector(
          onTap: () => _pickCustomOption(key, name, options),
          child: _selectRow(null, v is String ? v : (placeholder.isNotEmpty ? placeholder : 'Select $name'), placeholder: v is! String),
        );
      case 'checkbox':
        final picked = (_customValues[key] as List<String>?) ?? const <String>[];
        input = Column(
          children: [
            for (final o in options)
              _choiceRow(
                multi: true,
                label: o,
                selected: picked.contains(o),
                onTap: () => setState(() {
                  // Read the answers now, not as they were when this was drawn.
                  final now = (_customValues[key] as List<String>?) ?? const <String>[];
                  final next = now.contains(o) ? (List<String>.of(now)..remove(o)) : [...now, o];
                  // Keep the configured order.
                  _customValues[key] = [
                    for (final x in options)
                      if (next.contains(x)) x,
                  ];
                }),
              ),
          ],
        );
      case 'radio':
        final v = _customValues[key];
        input = Column(
          children: [for (final o in options) _choiceRow(multi: false, label: o, selected: v == o, onTap: () => setState(() => _customValues[key] = o))],
        );
      default:
        input = _input(hint('Enter'), controller: _textFor(key), inputFormatters: limit);
    }
    return [_label(name, mandatory: f['mandatory'] == true), input];
  }

  Future<void> _pickCustomDate(String key) async {
    final current = _customValues[key];
    final picked = await showDatePicker(
      context: context,
      initialDate: current is DateTime ? current : DateTime.now(),
      firstDate: DateTime(1900),
      lastDate: DateTime(2100),
      builder: (context, child) => Theme(
        data: Theme.of(context).copyWith(
          colorScheme: const ColorScheme.light(primary: AppColors.evaGreenDeep, onPrimary: Colors.white, onSurface: AppColors.ink),
        ),
        child: child!,
      ),
    );
    if (picked != null && mounted) setState(() => _customValues[key] = picked);
  }

  void _pickCustomOption(String key, String name, List<String> options) {
    if (options.isEmpty) return;
    showModalBottomSheet(
      context: context,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _NaPickSheet(
        title: 'Select $name',
        children: [
          for (final o in options)
            _NaPickRow(
              title: o,
              selected: _customValues[key] == o,
              onTap: () {
                setState(() => _customValues[key] = o);
                Navigator.of(ctx).pop();
              },
            ),
        ],
      ),
    );
  }

  /// One option of a checkbox (square) or radio (round) field.
  Widget _choiceRow({required bool multi, required String label, required bool selected, required VoidCallback onTap}) {
    final edge = selected ? AppColors.evaGreen : const Color(0xFFC9C4B5);
    return Semantics(
      checked: selected,
      inMutuallyExclusiveGroup: !multi,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 7),
          child: Row(
            children: [
              Container(
                width: 20,
                height: 20,
                padding: multi ? null : const EdgeInsets.all(3),
                decoration: multi
                    ? BoxDecoration(
                        color: selected ? AppColors.evaGreen : AppColors.surface,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: edge, width: 2),
                      )
                    : BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: edge, width: 2),
                      ),
                child: !selected
                    ? null
                    : multi
                    ? const Icon(Icons.check_rounded, size: 13, color: Colors.white)
                    : const DecoratedBox(
                        decoration: BoxDecoration(color: AppColors.evaGreen, shape: BoxShape.circle),
                      ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  label,
                  style: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// `.field>span`: the 12px bold label; required ones end with a red star.
  Widget _label(String t, {bool? mandatory}) {
    final isReq = mandatory ?? _isMandatory(t);
    return Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 6),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(text: t),
            if (isReq)
              const TextSpan(
                text: ' *',
                style: TextStyle(color: AppColors.danger),
              ),
          ],
        ),
        style: AppText.sans(size: 12, weight: FontWeight.w700, color: AppColors.ink2),
      ),
    );
  }

  /// `.input` frame for tap-to-pick fields (48px, radius 14, 1.5px hairline).
  Widget _box(Widget child) {
    return Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.line, width: 1.5),
      ),
      child: child,
    );
  }

  InputDecoration _inputDecoration(String hint, IconData? icon) {
    OutlineInputBorder b(Color c) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide(color: c, width: 1.5),
    );
    return InputDecoration(
      hintText: hint,
      hintStyle: AppText.sans(size: 14, weight: FontWeight.w400, color: AppColors.ink3),
      prefixIcon: icon == null ? null : Icon(icon, size: 19, color: AppColors.ink3),
      filled: true,
      fillColor: AppColors.surface,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: b(AppColors.line),
      enabledBorder: b(AppColors.line),
      focusedBorder: b(AppColors.evaGreen),
    );
  }

  Widget _input(
    String hint, {
    IconData? icon,
    int maxLines = 1,
    TextEditingController? controller,
    TextInputType? keyboardType,
    List<TextInputFormatter>? inputFormatters,
    ValueChanged<String>? onChanged,
  }) {
    return TextField(
      controller: controller,
      maxLines: maxLines,
      keyboardType: keyboardType,
      inputFormatters: inputFormatters,
      onChanged: onChanged,
      style: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink),
      decoration: _inputDecoration(hint, icon),
    );
  }

  /// Name-field variant that accepts a FocusNode and focus callbacks
  /// so we can show/hide the overlay dropdown.
  Widget _inputWithFocus(
    String hint, {
    IconData? icon,
    TextEditingController? controller,
    FocusNode? focusNode,
    List<TextInputFormatter>? inputFormatters,
    ValueChanged<String>? onChanged,
    VoidCallback? onFocusGained,
    VoidCallback? onFocusLost,
  }) {
    return Focus(
      onFocusChange: (hasFocus) {
        if (hasFocus) {
          onFocusGained?.call();
        } else {
          // Small delay so tapping a suggestion registers before overlay hides.
          Future.delayed(const Duration(milliseconds: 200), () {
            if (mounted) onFocusLost?.call();
          });
        }
      },
      child: TextField(
        controller: controller,
        focusNode: focusNode,
        inputFormatters: inputFormatters,
        onChanged: onChanged,
        style: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink),
        decoration: _inputDecoration(hint, icon),
      ),
    );
  }

  /// A tap-to-pick field: the value (or a muted placeholder) and a chevron.
  Widget _selectRow(IconData? icon, String title, {String? sub, String? avatar, bool placeholder = false}) {
    return _box(
      Row(
        children: [
          if (avatar != null) ...[
            Container(
              width: 28,
              height: 28,
              alignment: Alignment.center,
              decoration: const BoxDecoration(color: AppColors.surface3, shape: BoxShape.circle),
              child: Text(
                avatar,
                style: AppText.display(size: 11, weight: FontWeight.w700, color: AppColors.ink),
              ),
            ),
            const SizedBox(width: 10),
          ],
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: title,
                    style: placeholder ? AppText.sans(size: 11, weight: FontWeight.w500, color: AppColors.ink3) : AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink),
                  ),
                  if (sub != null && sub.isNotEmpty)
                    TextSpan(
                      text: '  ·  $sub',
                      style: AppText.sans(size: 11, weight: FontWeight.w500, color: AppColors.ink3),
                    ),
                ],
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const Icon(Icons.keyboard_arrow_down_rounded, size: 18, color: AppColors.ink3),
        ],
      ),
    );
  }

  /// `segTabs(['Virtual', 'Manual'])`: text tabs with the short green bar.
  Widget _toggle(List<String> items, int sel, ValueChanged<int> onChanged) {
    return Row(
      children: List.generate(items.length, (i) {
        final active = sel == i;
        return Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => onChanged(i),
            child: Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    items[i],
                    style: AppText.display(size: 14, weight: FontWeight.w600, letterSpacing: -0.2, color: active ? AppColors.ink : AppColors.ink4),
                  ),
                  const SizedBox(height: 7),
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 250),
                    height: 3,
                    width: active ? 28 : 0,
                    decoration: BoxDecoration(color: AppColors.evaGreen, borderRadius: BorderRadius.circular(3)),
                  ),
                  const SizedBox(height: 3),
                ],
              ),
            ),
          ),
        );
      }),
    );
  }

  /// `.opt`: a bordered option with a radio dot; the selected one tinted.
  Widget _payCard(IconData icon, String label, int i) {
    final active = _payType == i;
    return GestureDetector(
      onTap: () => setState(() => _payType = i),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: active ? const Color(0xFFF5FBEE) : AppColors.surface,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: active ? AppColors.evaGreen : AppColors.line, width: 1.5),
          boxShadow: active ? const [BoxShadow(color: Color(0x2456C221), spreadRadius: 3)] : null,
        ),
        child: Row(
          children: [
            Container(
              width: 20,
              height: 20,
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: active ? AppColors.evaGreen : const Color(0xFFC9C4B5), width: 2),
              ),
              child: active
                  ? const DecoratedBox(
                      decoration: BoxDecoration(color: AppColors.evaGreen, shape: BoxShape.circle),
                    )
                  : null,
            ),
            const SizedBox(width: 12),
            Text(
              label,
              style: AppText.sans(size: 14, weight: FontWeight.w700, color: AppColors.ink),
            ),
          ],
        ),
      ),
    );
  }
}

String _ini(String name) {
  final parts = name.trim().split(RegExp(r'\s+'));
  if (parts.isEmpty || parts.first.isEmpty) return '?';
  if (parts.length == 1) return parts.first.characters.first.toUpperCase();
  return (parts.first.characters.first + parts.last.characters.first).toUpperCase();
}

/// `chooseSheet()` frame: grab handle, title with the close square, list.
class _NaPickSheet extends StatelessWidget {
  final String title;
  final List<Widget> children;
  final Widget? builder;
  const _NaPickSheet({required this.title, this.children = const [], this.builder});

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).padding.bottom;
    return Container(
      decoration: const BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        boxShadow: [BoxShadow(color: Color(0x3309180E), blurRadius: 40, offset: Offset(0, -12))],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const ProtoSheetHandle(),
          ProtoSheetHeader(title),
          Flexible(
            child:
                builder ??
                SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(20, 12, 20, 20 + bottom),
                  child: Column(children: children),
                ),
          ),
        ],
      ),
    );
  }
}

/// `.li` row of a choose sheet: optional icon tile, label (+ sub), tick.
class _NaPickRow extends StatelessWidget {
  final IconData? icon;
  final String title;
  final String? sub;
  final Widget? trailing;
  final bool selected;
  final VoidCallback onTap;
  const _NaPickRow({this.icon, required this.title, this.sub, this.trailing, required this.selected, required this.onTap});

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
            child: Row(
              children: [
                if (icon != null) ...[ProtoTile(icon!, size: 38, pal: (AppColors.surface3, AppColors.ink)), const SizedBox(width: 12)],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.sans(size: 14, weight: FontWeight.w700, color: AppColors.ink),
                      ),
                      if (sub != null && sub!.isNotEmpty) ...[const SizedBox(height: 2), Text(sub!, style: ProtoText.t3())],
                    ],
                  ),
                ),
                if (trailing != null) ...[const SizedBox(width: 8), trailing!],
                if (selected) ...[const SizedBox(width: 8), const Icon(Icons.check_rounded, size: 20, color: AppColors.ink)],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
