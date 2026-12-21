import 'package:flutter/material.dart';
import '../api/app_scope.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import '../widgets/dashboard_sheets.dart' show appToast;
import '../widgets/common.dart';
import '../widgets/proto_ui.dart';
import '../widgets/skeleton.dart';

class QuickRepliesScreen extends StatefulWidget {
  const QuickRepliesScreen({super.key});

  @override
  State<QuickRepliesScreen> createState() => _QuickRepliesScreenState();
}

class _QuickRepliesScreenState extends State<QuickRepliesScreen> {
  bool _loading = false;
  List<Map<String, dynamic>> _quickReplies = [];

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  void _snack(String msg, {bool err = false}) {
    appToast(context, msg);
  }

  Future<void> _loadData() async {
    if (!mounted) return;
    setState(() => _loading = true);
    try {
      final repo = AppScope.of(context).ticketing;
      final data = await repo.fetchQuickReplies();
      if (mounted) {
        setState(() {
          _quickReplies = data;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        _snack('Failed to load quick replies: $e', err: true);
      }
    }
  }

  Future<void> _deleteReply(Map<String, dynamic> reply) async {
    final id = reply['id'] ?? reply['_id'] ?? '';
    final title = reply['title'] ?? 'Quick Reply';
    
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => _ProtoDialog(
        title: 'Delete Quick Reply',
        text: 'Are you sure you want to delete "$title"?',
        okLabel: 'Delete',
        onCancel: () => Navigator.of(ctx).pop(false),
        onOk: () => Navigator.of(ctx).pop(true),
      ),
    );
    if (confirm != true) return;

    try {
      final repo = AppScope.of(context).ticketing;
      await repo.deleteQuickReply(id);
      _snack('Quick reply deleted successfully');
      _loadData();
    } catch (e) {
      _snack('Failed to delete quick reply: $e', err: true);
    }
  }

  void _showFormSheet([Map<String, dynamic>? reply]) {
    final titleCtrl = TextEditingController(text: reply?['title']?.toString() ?? '');
    final msgCtrl = TextEditingController(text: reply?['message']?.toString() ?? '');
    bool saving = false;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setSt) {
        return _ProtoSheet(
          title: reply == null ? 'Add New Quick Reply' : 'Edit Quick Reply',
          onClose: () => Navigator.of(ctx).pop(),
          children: [
            // Title Input
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _fieldLabel('Title', required: true),
              TextField(
                controller: titleCtrl,
                style: _inputText,
                decoration: _inputDeco('Enter quick reply title'),
              ),
            ]),

            // Message Input
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _fieldLabel('Message', required: true),
              TextField(
                controller: msgCtrl,
                maxLines: 4,
                maxLength: 1000,
                style: _inputText,
                decoration: _inputDeco('Enter quick reply message'),
                onChanged: (_) => setSt(() {}),
              ),
              const SizedBox(height: 6),
              Text('${msgCtrl.text.length}/1000', style: ProtoText.t3()),
            ]),

            // Actions (OK & Cancel)
            ProtoButton(
              'OK',
              block: true,
              busy: saving,
              onTap: saving ? null : () async {
                final title = titleCtrl.text.trim();
                final msg = msgCtrl.text.trim();

                if (title.isEmpty || msg.isEmpty) {
                  _snack('Title and Message are required', err: true);
                  return;
                }

                final payload = {
                  'title': title,
                  'message': msg,
                };

                setSt(() => saving = true);
                try {
                  final repo = AppScope.of(context).ticketing;
                  if (reply == null) {
                    await repo.createQuickReply(payload);
                    _snack('Quick reply created successfully');
                  } else {
                    final id = reply['id'] ?? reply['_id'] ?? '';
                    await repo.updateQuickReply(id, payload);
                    _snack('Quick reply updated successfully');
                  }
                  if (ctx.mounted) Navigator.of(ctx).pop();
                  _loadData();
                } catch (e) {
                  _snack('Failed to save quick reply: $e', err: true);
                  setSt(() => saving = false);
                }
              },
            ),
            ProtoButton.soft('Cancel', block: true, onTap: () => Navigator.of(ctx).pop()),
          ],
        );
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final totalReplies = _quickReplies.length;

    return _SubPage(
      title: 'Quick Reply Configuration',
      onBack: () => Navigator.of(context).pop(),
      onTab: (i) {
        if (i != 2) {
          Navigator.of(context).pop(i);
        }
      },
      child: _loading
          ? const SkeletonCards(count: 5, lines: 1, chips: false, padding: EdgeInsets.fromLTRB(16, 10, 16, 16))
          : SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 30),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Count pill + Add Quick Reply button
                  Row(children: [
                    ProtoPill('$totalReplies quick replies', pal: ProtoPal.green),
                    const Spacer(),
                    ProtoButton('Add Quick Reply', icon: Icons.add_rounded, small: true, onTap: () => _showFormSheet()),
                  ]),
                  const SizedBox(height: 10),

                  // List of quick replies
                  if (totalReplies == 0)
                    const ProtoEmptyState(icon: Icons.bolt_rounded, title: 'No quick replies configured.')
                  else
                    ..._quickReplies.map((reply) {
                      final title = reply['title']?.toString() ?? 'Quick Reply';
                      final messageStr = reply['message']?.toString() ?? '';

                      return Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: AppCard(
                          padding: const EdgeInsets.all(12),
                          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            // Icon on left
                            const ProtoTile(Icons.access_time_rounded, size: 38, pal: (Color(0xFFFFF6ED), Color(0xFFE28A37))),
                            const SizedBox(width: 10),

                            // Text in middle
                            Expanded(
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Text(title, style: AppText.sans(size: 16, weight: FontWeight.w700, color: AppColors.ink)),
                                const SizedBox(height: 3),
                                Text(
                                  messageStr,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppText.sans(size: 12, weight: FontWeight.w500, color: AppColors.ink2, height: 1.3),
                                ),
                              ]),
                            ),

                            // Actions
                            const SizedBox(width: 4),
                            _IconBtn(Icons.edit_outlined, onTap: () => _showFormSheet(reply), tooltip: 'Edit'),
                            _IconBtn(Icons.delete_outline_rounded, onTap: () => _deleteReply(reply), color: AppColors.danger, tooltip: 'Delete'),
                          ]),
                        ),
                      );
                    }),
                ],
              ),
            ),
    );
  }
}

/// `.ibtn`: a 36px round, borderless icon button (muted by default).
class _IconBtn extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onTap;
  final Color? color;
  final String? tooltip;
  const _IconBtn(this.icon, {this.onTap, this.color, this.tooltip});

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: onTap,
      tooltip: tooltip,
      constraints: const BoxConstraints.tightFor(width: 36, height: 36),
      padding: EdgeInsets.zero,
      splashRadius: 18,
      icon: Icon(icon, size: 18, color: color ?? AppColors.ink3),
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

/// `.bsheet`: white sheet, 28 top radius, grab handle, title + close square.
class _ProtoSheet extends StatelessWidget {
  final String title;
  final List<Widget> children;
  final VoidCallback? onClose;
  const _ProtoSheet({required this.title, required this.children, this.onClose});

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    return Container(
      constraints: BoxConstraints(maxHeight: mq.size.height * 0.88),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        boxShadow: [BoxShadow(color: Color(0x3309180E), blurRadius: 40, offset: Offset(0, -12))],
      ),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const ProtoSheetHandle(),
        ProtoSheetHeader(title, onClose: onClose),
        Flexible(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(20, 12, 20, 28 + mq.viewInsets.bottom + mq.padding.bottom),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (var i = 0; i < children.length; i++) ...[if (i > 0) const SizedBox(height: 14), children[i]],
            ]),
          ),
        ),
      ]),
    );
  }
}

/// `confirmBox()`: a centred card — title, text, soft Cancel + OK on the right.
class _ProtoDialog extends StatelessWidget {
  final String title;
  final String text;
  final String okLabel;
  final VoidCallback onCancel;
  final VoidCallback onOk;
  const _ProtoDialog({required this.title, required this.text, required this.okLabel, required this.onCancel, required this.onOk});

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 340),
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: AppText.display(size: 19, weight: FontWeight.w700, letterSpacing: -0.4, color: AppColors.ink)),
            const SizedBox(height: 12),
            Text(text, style: AppText.sans(size: 12.5, weight: FontWeight.w500, color: AppColors.ink2, height: 1.5)),
            const SizedBox(height: 18),
            Row(mainAxisAlignment: MainAxisAlignment.end, children: [
              ProtoButton.soft('Cancel', small: true, onTap: onCancel),
              const SizedBox(width: 8),
              ProtoButton.danger(okLabel, small: true, onTap: onOk),
            ]),
          ]),
        ),
      ),
    );
  }
}
