import 'package:flutter/material.dart';
import '../api/app_scope.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import '../widgets/dashboard_sheets.dart' show appToast;
import '../widgets/common.dart';
import '../widgets/proto_ui.dart';
import '../widgets/skeleton.dart';

class WebhookScreen extends StatefulWidget {
  const WebhookScreen({super.key});

  @override
  State<WebhookScreen> createState() => _WebhookScreenState();
}

class _WebhookScreenState extends State<WebhookScreen> {
  bool _loading = false;
  bool _saving = false;
  bool _testing = false;
  bool _isEditing = false;

  final _urlCtrl = TextEditingController();
  bool _enabled = true;
  String _eventType = 'All'; // 'All' or 'Custom'
  
  // Custom events
  bool _ticketCreated = true;
  bool _ticketUpdated = true;
  bool _ticketCompleted = true;

  // Header parameters
  List<Map<String, String>> _headers = [{'key': '', 'value': ''}];

  // Sample JSON Payload
  final String _samplePayload = '''{
  "event": "ticket_created",
  "timestamp": "2025-10-06T09:41:22.594Z",
  "userId": "user_123",
  "data": {
    "ticket_id": "TKT_67890",
    "ticketId": "TK001",
    "subject": "Unable to login to my account",
    "description": "I'm getting an error message when trying to login with my credentials.",
    "priority": "high",
    "status": "open",
    "customer": {
      "name": "John Doe",
      "email": "john.doe@example.com",
      "phone": "+1234567890"
    },
    "department": "Technical Support",
    "assignedTo": "agent@example.com",
    "source": "web",
    "dueDate": "2025-10-08T09:41:22.594Z",
    "created_at": "2025-10-06T09:41:22.594Z",
    "updated_at": "2025-10-06T09:41:22.594Z"
  }
}''';

  @override
  void initState() {
    super.initState();
    _loadConfig();
  }

  void _snack(String msg, {bool err = false}) {
    appToast(context, msg);
  }

  Future<void> _loadConfig() async {
    if (!mounted) return;
    setState(() => _loading = true);
    try {
      final repo = AppScope.of(context).ticketing;
      final res = await repo.fetchWebhookSettings();
      if (mounted) {
        setState(() {
          _urlCtrl.text = res['webhookUrl']?.toString() ?? '';
          _enabled = res['webhookEnabled'] != false;
          _eventType = res['eventType']?.toString() ?? 'All';

          final evts = res['webhookEvents'] as List?;
          if (evts != null) {
            _ticketCreated = evts.contains('ticket_created');
            _ticketUpdated = evts.contains('ticket_updated');
            _ticketCompleted = evts.contains('ticket_completed');
          }

          final hdrs = res['headerParameters'] as List?;
          if (hdrs != null && hdrs.isNotEmpty) {
            _headers = hdrs.map((h) {
              if (h is Map) {
                return {
                  'key': h['key']?.toString() ?? '',
                  'value': h['value']?.toString() ?? '',
                };
              }
              return {'key': '', 'value': ''};
            }).toList();
          } else {
            _headers = [{'key': '', 'value': ''}];
          }
        });
      }
    } catch (e) {
      _snack('Failed to load webhook configuration: $e', err: true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _saveConfig() async {
    final url = _urlCtrl.text.trim();
    if (url.isEmpty) {
      _snack('Webhook URL is required', err: true);
      return;
    }

    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasAbsolutePath) {
      _snack('Please enter a valid URL', err: true);
      return;
    }

    // Validate headers
    final validHeaders = _headers.where((h) => h['key']!.trim().isNotEmpty && h['value']!.trim().isNotEmpty).toList();
    final hasInvalidHeaders = _headers.any((h) =>
        (h['key']!.trim().isNotEmpty && h['value']!.trim().isEmpty) ||
        (h['key']!.trim().isEmpty && h['value']!.trim().isNotEmpty));

    if (hasInvalidHeaders) {
      _snack('All header parameters must have both key and value filled or be empty', err: true);
      return;
    }

    setState(() => _saving = true);
    try {
      final repo = AppScope.of(context).ticketing;
      final events = _eventType == 'All'
          ? ['ticket_created', 'ticket_updated', 'ticket_completed']
          : [
              if (_ticketCreated) 'ticket_created',
              if (_ticketUpdated) 'ticket_updated',
              if (_ticketCompleted) 'ticket_completed',
            ];

      final payload = {
        'webhookUrl': url,
        'webhookEnabled': _enabled,
        'eventType': _eventType,
        'webhookEvents': events,
        'headerParameters': validHeaders,
      };

      await repo.updateWebhookSettings(payload);
      _snack('Webhook configuration saved successfully');
      setState(() {
        _isEditing = false;
        _saving = false;
      });
      _loadConfig();
    } catch (e) {
      _snack('Failed to save configuration: $e', err: true);
      setState(() => _saving = false);
    }
  }

  Future<void> _testWebhook() async {
    final url = _urlCtrl.text.trim();
    if (url.isEmpty) {
      _snack('Please configure a webhook URL first', err: true);
      return;
    }

    setState(() => _testing = true);
    try {
      final repo = AppScope.of(context).ticketing;
      final validHeaders = _headers.where((h) => h['key']!.trim().isNotEmpty && h['value']!.trim().isNotEmpty).toList();

      final res = await repo.testWebhook({
        'webhookUrl': url,
        'headerParameters': validHeaders,
      });

      if (res['success'] == true) {
        _snack('Webhook test successful!');
      } else {
        _snack('Webhook test failed: ${res['message'] ?? 'Unknown error'}', err: true);
      }
    } catch (e) {
      _snack('Webhook test failed: $e', err: true);
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  void _resetConfig() {
    setState(() {
      _urlCtrl.clear();
      _eventType = 'All';
      _enabled = true;
      _ticketCreated = true;
      _ticketUpdated = true;
      _ticketCompleted = true;
      _headers = [{'key': '', 'value': ''}];
      _isEditing = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    // Inputs are page-coloured while read-only, white while editing.
    InputDecoration deco(String hint) => _inputDeco(hint).copyWith(fillColor: _isEditing ? Colors.white : AppColors.surface2);
    final fieldText = _inputText.copyWith(color: _isEditing ? AppColors.ink : AppColors.ink2);
    final heading = AppText.sans(size: 16, weight: FontWeight.w700, color: AppColors.ink);

    Widget checkRow(String label, bool value, ValueChanged<bool?> onChanged) => CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          visualDensity: VisualDensity.compact,
          controlAffinity: ListTileControlAffinity.leading,
          value: value,
          activeColor: AppColors.evaGreen,
          side: const BorderSide(color: Color(0xFFC9C4B5), width: 2),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
          enabled: _isEditing,
          title: Text(label, style: AppText.sans(size: 14, weight: FontWeight.w600, color: AppColors.ink)),
          onChanged: onChanged,
        );

    return _SubPage(
      title: 'Webhook Configuration',
      onBack: () => Navigator.of(context).pop(),
      onTab: (i) {
        if (i != 2) {
          Navigator.of(context).pop(i);
        }
      },
      child: _loading
          ? const SkeletonForm(fields: 4, padding: EdgeInsets.fromLTRB(16, 10, 16, 16))
          : SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 30),
              child: AppCard(
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  // Card title and enabled switch
                  Row(children: [
                    Expanded(
                      child: Text('Webhook Configuration', style: AppText.display(size: 17, weight: FontWeight.w700, letterSpacing: -0.3)),
                    ),
                    Text('Enabled', style: ProtoText.t3().copyWith(fontWeight: FontWeight.w700)),
                    const SizedBox(width: 8),
                    IgnorePointer(
                      ignoring: !_isEditing,
                      child: Opacity(
                        opacity: _isEditing ? 1 : 0.7,
                        child: ProtoSwitch(
                          value: _enabled,
                          onChanged: (v) => setState(() => _enabled = v),
                        ),
                      ),
                    ),
                  ]),
                  const SizedBox(height: 12),

                  // Webhook URL field
                  _fieldLabel('Webhook URL', required: true),
                  TextField(
                    controller: _urlCtrl,
                    enabled: _isEditing,
                    style: fieldText,
                    decoration: deco('Enter webhook URL (e.g., https://api.example.com/webhook)'),
                  ),
                  const SizedBox(height: 12),

                  // Event Type dropdown
                  _fieldLabel('Event Type', required: true),
                  Container(
                    height: 48,
                    padding: const EdgeInsets.only(left: 14, right: 10),
                    decoration: BoxDecoration(
                      color: _isEditing ? Colors.white : AppColors.surface2,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppColors.line, width: 1.5),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        value: _eventType,
                        isExpanded: true,
                        icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 18, color: AppColors.ink3),
                        style: fieldText,
                        items: const [
                          DropdownMenuItem(value: 'All', child: Text('All Events')),
                          DropdownMenuItem(value: 'Custom', child: Text('Custom Events')),
                        ],
                        onChanged: _isEditing ? (v) => setState(() => _eventType = v ?? 'All') : null,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Custom Events checkboxes (visible if eventType == Custom)
                  if (_eventType == 'Custom') ...[
                    Text('Select Events to Send', style: heading),
                    const SizedBox(height: 4),
                    checkRow('Ticket Created', _ticketCreated, (v) => setState(() => _ticketCreated = v == true)),
                    checkRow('Ticket Updated', _ticketUpdated, (v) => setState(() => _ticketUpdated = v == true)),
                    checkRow('Ticket Completed', _ticketCompleted, (v) => setState(() => _ticketCompleted = v == true)),
                    const SizedBox(height: 12),
                  ],

                  // Header Parameters section
                  Row(children: [
                    Expanded(
                      child: Text('Header Parameters (Optional)', style: heading),
                    ),
                    const SizedBox(width: 8),
                    if (_isEditing)
                      GestureDetector(
                        onTap: () => setState(() => _headers.add({'key': '', 'value': ''})),
                        child: const ProtoPill('Add Header', pal: ProtoPal.green, icon: Icons.add_rounded),
                      ),
                  ]),
                  const SizedBox(height: 12),

                  ...List.generate(_headers.length, (idx) {
                    final header = _headers[idx];
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Row(children: [
                        Expanded(
                          child: TextField(
                            controller: TextEditingController(text: header['key'])..selection = TextSelection.collapsed(offset: header['key']!.length),
                            enabled: _isEditing,
                            onChanged: (v) => _headers[idx]['key'] = v,
                            style: fieldText,
                            decoration: deco('Header Key'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: TextEditingController(text: header['value'])..selection = TextSelection.collapsed(offset: header['value']!.length),
                            enabled: _isEditing,
                            onChanged: (v) => _headers[idx]['value'] = v,
                            style: fieldText,
                            decoration: deco('Header Value'),
                          ),
                        ),
                        if (_isEditing && _headers.length > 1)
                          IconButton(
                            onPressed: () => setState(() => _headers.removeAt(idx)),
                            constraints: const BoxConstraints.tightFor(width: 36, height: 36),
                            padding: EdgeInsets.zero,
                            icon: const Icon(Icons.close_rounded, size: 18, color: AppColors.danger),
                          ),
                      ]),
                    );
                  }),

                  // Sample JSON payload box (`.codebox`)
                  Text('Sample Payload Structure', style: heading),
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppColors.ink,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Text(_samplePayload, style: AppText.mono(size: 10.5, color: AppColors.evaLimeGlow, height: 1.5)),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Your webhook endpoint should accept POST requests with JSON payloads',
                    style: ProtoText.t3(),
                  ),
                  const SizedBox(height: 12),

                  // Bottom configuration triggers
                  if (!_isEditing) ...[
                    // View mode buttons
                    Wrap(spacing: 8, runSpacing: 8, children: [
                      ProtoButton('Edit Configuration', small: true, onTap: () => setState(() => _isEditing = true)),
                      ProtoButton.outline('Test Webhook', small: true, busy: _testing, onTap: _testing ? null : _testWebhook),
                      _SoftDangerButton('Reset', onTap: _resetConfig),
                    ]),
                  ] else ...[
                    // Edit mode buttons
                    Wrap(spacing: 8, runSpacing: 8, children: [
                      ProtoButton(
                        'Save Configuration',
                        icon: Icons.check_rounded,
                        small: true,
                        busy: _saving,
                        onTap: _saving ? null : _saveConfig,
                      ),
                      ProtoButton.soft(
                        'Cancel',
                        small: true,
                        onTap: () {
                          setState(() => _isEditing = false);
                          _loadConfig();
                        },
                      ),
                    ]),
                  ],
                ]),
              ),
            ),
    );
  }
}

/// `.btn.soft.sm` with danger text (the prototype's webhook "Reset").
class _SoftDangerButton extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;
  const _SoftDangerButton(this.label, {this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.surface2,
      shape: const StadiumBorder(),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Container(
          height: 38,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          alignment: Alignment.center,
          child: Text(label, style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: AppColors.danger)),
        ),
      ),
    );
  }
}

// ── Prototype sub-page kit (private copy per file; presentation only) ──────

/// The new UI's settings sub-page: a back-arrow header with the page title,
/// then the page-coloured sheet with the Ticketing tabs (Settings selected).
class _SubPage extends StatelessWidget {
  final String title;
  final VoidCallback onBack;
  final ValueChanged<int> onTab;
  final Widget child;
  const _SubPage({required this.title, required this.onBack, required this.onTab, required this.child});

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    return Scaffold(
      backgroundColor: AppColors.surface2,
      body: Column(children: [
        GreenHeaderBar(
          // Where this page sits, above its name.
          eyebrow: 'Ticketing › Settings',
          title: title,
          leading: GlassIconButton(icon: Icons.arrow_back_rounded, tooltip: 'Back', onTap: onBack),
        ),
        Expanded(
          child: Transform.translate(
            offset: const Offset(0, -22),
            child: Container(
              decoration: const BoxDecoration(
                color: AppColors.surface2,
                borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
              ),
              clipBehavior: Clip.antiAlias,
              child: MediaQuery(
                data: mq.copyWith(padding: mq.padding.copyWith(top: 0)),
                child: Padding(
                  padding: const EdgeInsets.only(top: 18),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    AppTabBar(tabs: const ['Dashboard', 'Tickets', 'Settings'], selected: 2, onChanged: onTab),
                    Expanded(child: child),
                  ]),
                ),
              ),
            ),
          ),
        ),
      ]),
    );
  }
}

/// `.field>span`: 12px bold label with a red asterisk when required.
Widget _fieldLabel(String text, {bool required = false}) => Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text.rich(TextSpan(children: [
        TextSpan(text: text, style: AppText.sans(size: 12, weight: FontWeight.w700, color: AppColors.ink2)),
        if (required) TextSpan(text: ' *', style: AppText.sans(size: 12, weight: FontWeight.w700, color: AppColors.danger)),
      ])),
    );

/// `.input`: white, 14 radius, 1.5px hairline, green when focused.
InputDecoration _inputDeco(String hint, {Widget? prefixIcon, bool dense = false}) {
  OutlineInputBorder b(Color c) => OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: c, width: 1.5));
  return InputDecoration(
    isDense: true,
    hintText: hint,
    hintStyle: AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink3),
    prefixIcon: prefixIcon,
    filled: true,
    fillColor: Colors.white,
    counterText: '',
    contentPadding: EdgeInsets.symmetric(horizontal: 14, vertical: dense ? 11 : 14),
    border: b(AppColors.line),
    enabledBorder: b(AppColors.line),
    disabledBorder: b(AppColors.line),
    focusedBorder: b(AppColors.evaGreen),
  );
}

TextStyle get _inputText => AppText.sans(size: 14, weight: FontWeight.w500, color: AppColors.ink);

