import 'package:flutter/material.dart';

import '../widgets/proto_ui.dart';
import 'app_typography.dart';

/// Colours of the chat screens, from the new UI's palette (see AppColors).
class ChatColors {
  ChatColors._();

  static const ink = Color(0xFF15231A); // names, headings (--ink)
  static const body = Color(0xFF3F4D44); // previews, body text (--body)
  static const muted = Color(0xFF66746A); // times, hints, subtitles (--muted)
  static const paper = Color(0xFFECF1E8); // avatars, icon tiles (--paper)
  static const paperSoft = Color(0xFFF6F8F5); // search box, pressed rows (--page)
  static const border = Color(0xFFE2E8DF); // --line
  static const line2 = Color(0xFFEDF1EA); // --line2: dividers inside cards
  static const green = Color(0xFF56C221); // --green
  static const greenDeep = Color(0xFF44A019); // --deeper
  static const greenTint = Color(0xFFF1FBE7); // --tint
  static const tintBorder = Color(0xFFD6F0C0); // border of tinted boxes
  static const unreadRow = Color(0xFFF3FAEA); // `.crow.unread`
  static const outBubble = Color(0xFFD9FDD3);
  static const messageText = Color(0xFF1A2314);
  static const tick = Color(0xFF1E88C8); // read ticks
  static const noticeBg = Color(0xFFFFF8D6);
  static const noticeInk = Color(0xFF5C5634);
}

/// How the chat screens show a phone number: "+91 90031 45672" for an
/// Indian number, a plus and the digits for other bare numbers. Names (anything that
/// isn't just a number) come back unchanged. Display only.
String chatPhoneLabel(String raw) {
  final digits = raw.trim().replaceAll(RegExp(r'[\s+\-()]'), '');
  if (!RegExp(r'^\d{11,15}$').hasMatch(digits)) return raw;
  if (digits.length == 12 && digits.startsWith('91')) {
    return '+91 ${digits.substring(2, 7)} ${digits.substring(7)}';
  }
  return '+$digits';
}

/// The app's text font for every text under [child] that doesn't set its
/// own font (text fields, list tiles, buttons), as the chat screens use it.
class ChatTypeTheme extends StatelessWidget {
  final Widget child;
  const ChatTypeTheme({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Theme(
      data: theme.copyWith(
        textTheme: theme.textTheme.apply(fontFamily: AppText.chatFont),
        primaryTextTheme: theme.primaryTextTheme.apply(fontFamily: AppText.chatFont),
      ),
      child: DefaultTextStyle.merge(
        style: TextStyle(fontFamily: AppText.chatFont),
        child: child,
      ),
    );
  }
}

/// Round avatar of the new UI (`.av`): initials in the heading font on a
/// paper circle (a person icon when there are none), optionally with the
/// unread count in a green badge on its top-right corner (`.cnt`). An unread
/// chat's circle turns light green (`.crow.unread .av`).
class ChatAvatar extends StatelessWidget {
  final String initials;
  final double size;
  final int unread;
  final bool highlighted;

  const ChatAvatar({super.key, required this.initials, this.size = 46, this.unread = 0, this.highlighted = false});

  @override
  Widget build(BuildContext context) {
    final text = initials.trim();
    // Phone-only contacts have digits or symbols for initials: show the icon.
    final hasLetters = RegExp(r'\p{L}', unicode: true).hasMatch(text);
    final fg = highlighted ? Colors.white : ChatColors.ink;
    // The prototype's sizes: 15.5px at 46, otherwise round(size × .36) − 1.
    final fontSize = size == 46 ? 15.5 : (size * 0.36).roundToDouble() - 1;
    final bg = highlighted ? ChatColors.green : (unread > 0 ? const Color(0xFFE3F3D2) : ChatColors.paper);
    final circle = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
      child: hasLetters
          ? Text(text.toUpperCase(), maxLines: 1, style: AppText.display(size: fontSize, weight: FontWeight.w700, color: fg))
          : Icon(Icons.person_outline_rounded, size: size * 0.48, color: fg),
    );
    if (unread <= 0) return circle;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        circle,
        Positioned(
          right: -4,
          top: -4,
          child: Container(
            constraints: const BoxConstraints(minWidth: 22),
            height: 22,
            padding: const EdgeInsets.symmetric(horizontal: 5),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: ChatColors.green,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: Colors.white, width: 2),
            ),
            child: Text(unread > 99 ? '99+' : '$unread',
                style: AppText.sans(size: 10, weight: FontWeight.w800, color: Colors.white, height: 1)),
          ),
        ),
      ],
    );
  }
}

/// The "N new" pill beside the Live Chat tab (`.newpill`); grey when none.
class ChatNewPill extends StatelessWidget {
  final int count;
  final bool onGreen;
  const ChatNewPill({super.key, required this.count, this.onGreen = false});

  @override
  Widget build(BuildContext context) {
    final has = count > 0;
    final bg = onGreen ? Colors.white : (has ? ChatColors.green : ChatColors.paperSoft);
    final fg = onGreen ? ChatColors.greenDeep : (has ? Colors.white : ChatColors.muted);
    return Container(
      height: 26,
      padding: const EdgeInsets.symmetric(horizontal: 11),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.chat_bubble_outline_rounded, size: 14, color: fg),
          const SizedBox(width: 5),
          Text('$count new', style: AppText.sans(size: 11, weight: FontWeight.w800, color: fg, height: 1.1)),
        ],
      ),
    );
  }
}

// ── Sheet parts of the new UI, shared by the chat screens ────────────────

/// The prototype's bottom sheet (`.bsheet`): white with 28px top corners,
/// the grab handle, the title with the close square (`.bs-head`), an
/// optional muted line under it, and the scrolling body (`.bs-body`:
/// 20px sides, 14px between children). Keeps clear of the keyboard.
class ChatSheet extends StatelessWidget {
  final String title;
  final String? subtitle;
  final List<Widget> children;
  final VoidCallback? onClose;
  final double gap;
  const ChatSheet({super.key, required this.title, this.subtitle, required this.children, this.onClose, this.gap = 14});

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final body = <Widget>[
      if (subtitle != null && subtitle!.isNotEmpty)
        Text(subtitle!, style: ProtoText.t3()),
      ...children,
    ];
    return Padding(
      padding: EdgeInsets.only(bottom: mq.viewInsets.bottom),
      child: Container(
        constraints: BoxConstraints(maxHeight: mq.size.height * 0.88),
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
          boxShadow: [BoxShadow(color: Color(0x3309180E), blurRadius: 40, offset: Offset(0, -12))],
        ),
        child: Material(
          color: Colors.transparent,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const ChatSheetHandle(),
              ProtoSheetHeader(title, onClose: onClose),
              Flexible(
                child: SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(20, subtitle != null && subtitle!.isNotEmpty ? 4 : 12, 20, 28 + (mq.viewInsets.bottom > 0 ? 0 : mq.padding.bottom)),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < body.length; i++) ...[if (i > 0) SizedBox(height: gap), body[i]],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The sheet's grab handle (`.grab`: a soft grey-green-grey bar).
class ChatSheetHandle extends StatelessWidget {
  const ChatSheetHandle({super.key});
  @override
  Widget build(BuildContext context) => Center(
        child: Container(
          margin: const EdgeInsets.only(top: 10),
          width: 40,
          height: 5,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            gradient: const LinearGradient(colors: [Color(0xFFC9D2C6), Color(0xFFB5E08A), Color(0xFFC9D2C6)]),
          ),
        ),
      );
}

/// A `.list` of rows, 2px apart.
class ChatSheetList extends StatelessWidget {
  final List<Widget> children;
  const ChatSheetList({super.key, required this.children});
  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < children.length; i++) ...[if (i > 0) const SizedBox(height: 2), children[i]],
        ],
      );
}

/// The prototype's square check box (`.check`): 22px, grey outline; green
/// with a white tick when on.
class ChatCheckBox extends StatelessWidget {
  final bool checked;
  const ChatCheckBox({super.key, required this.checked});
  @override
  Widget build(BuildContext context) => AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        width: 22,
        height: 22,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: checked ? ChatColors.green : Colors.white,
          borderRadius: BorderRadius.circular(7),
          border: Border.all(color: checked ? ChatColors.green : const Color(0xFFC9C4B5), width: 2),
        ),
        child: checked ? const Icon(Icons.check_rounded, size: 15, color: Colors.white) : null,
      );
}

/// A tappable list row (`.li`) with a check box, an optional dot and a label.
class ChatCheckRow extends StatelessWidget {
  final bool checked;
  final Widget? dot;
  final String label;
  final VoidCallback? onTap;
  const ChatCheckRow({super.key, required this.checked, this.dot, required this.label, this.onTap});

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(children: [
            ChatCheckBox(checked: checked),
            if (dot != null) ...[const SizedBox(width: 12), dot!],
            const SizedBox(width: 12),
            Expanded(
              child: Text(label,
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.sans(size: 14, weight: FontWeight.w700, color: ChatColors.ink)),
            ),
          ]),
        ),
      );
}

/// A row of the prototype's choose sheet: paper icon tile, label and an
/// optional muted line, and a tick on the selected one.
class ChatChooseRow extends StatelessWidget {
  final IconData? icon;
  final String label;
  final String? sub;
  final bool selected;
  final VoidCallback? onTap;
  final Widget? trailing;
  const ChatChooseRow({super.key, this.icon, required this.label, this.sub, this.selected = false, this.onTap, this.trailing});

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(children: [
            if (icon != null) ...[
              ProtoTile(icon!, size: 38, pal: (ChatColors.paper, ChatColors.ink)),
              const SizedBox(width: 12),
            ],
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(label,
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.sans(size: 14, weight: FontWeight.w700, color: ChatColors.ink)),
                if (sub != null && sub!.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(sub!, maxLines: 1, overflow: TextOverflow.ellipsis, style: ProtoText.t3()),
                ],
              ]),
            ),
            if (trailing != null) ...[const SizedBox(width: 8), trailing!],
            if (selected) ...[const SizedBox(width: 8), const Icon(Icons.check_rounded, size: 19, color: ChatColors.ink)],
          ]),
        ),
      );
}

/// A label's colour dot (`.ldot`): white rim and a faint outline.
class ChatLabelDot extends StatelessWidget {
  final Color color;
  final double size;
  const ChatLabelDot({super.key, required this.color, this.size = 11});
  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white, width: 1.5),
          boxShadow: const [BoxShadow(color: Color(0x1415231A), spreadRadius: 1)],
        ),
      );
}

/// A colour swatch of the label form (`.swatch`), ringed in ink when picked.
class ChatSwatch extends StatelessWidget {
  final Color color;
  final bool selected;
  final Widget? child;
  const ChatSwatch({super.key, required this.color, this.selected = false, this.child});
  @override
  Widget build(BuildContext context) => AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        width: 34,
        height: 34,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white, width: 3),
          boxShadow: [BoxShadow(color: selected ? ChatColors.ink : ChatColors.border, spreadRadius: selected ? 2.5 : 1)],
        ),
        child: child,
      );
}

/// A form field (`.field`): the bold label (with a red star when required)
/// above its input.
class ChatField extends StatelessWidget {
  final String label;
  final bool required;
  final Widget child;
  const ChatField(this.label, {super.key, this.required = false, required this.child});
  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text.rich(TextSpan(children: [
            TextSpan(text: label),
            if (required) const TextSpan(text: ' *', style: TextStyle(color: Color(0xFFC2410C))),
          ]), style: AppText.sans(size: 12, weight: FontWeight.w700, color: ChatColors.body)),
          const SizedBox(height: 6),
          child,
        ],
      );
}

/// The prototype's input (`.input`): white, 14px corners, a 1.5px hairline
/// that turns green when focused.
InputDecoration chatInputDecoration(String? hint, {EdgeInsetsGeometry? padding}) {
  OutlineInputBorder b(Color c) => OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: c, width: 1.5));
  return InputDecoration(
    isDense: true,
    hintText: hint,
    hintStyle: AppText.sans(size: 14, weight: FontWeight.w500, color: ChatColors.muted),
    filled: true,
    fillColor: Colors.white,
    counterText: '',
    contentPadding: padding ?? const EdgeInsets.symmetric(horizontal: 14, vertical: 15),
    border: b(ChatColors.border),
    enabledBorder: b(ChatColors.border),
    focusedBorder: b(ChatColors.green),
    disabledBorder: b(ChatColors.border),
  );
}

/// The prototype's dialog (`.dlg`): a white 24px-cornered card, the title in
/// the heading font and the [children] 12px apart.
class ChatDialog extends StatelessWidget {
  final String title;
  final Widget? leading;
  final List<Widget> children;
  const ChatDialog({super.key, required this.title, this.leading, required this.children});
  @override
  Widget build(BuildContext context) => Dialog(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 340),
          child: Padding(
            padding: const EdgeInsets.all(22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(children: [
                  if (leading != null) ...[leading!, const SizedBox(width: 10)],
                  Expanded(child: Text(title, style: AppText.display(size: 19, weight: FontWeight.w700, letterSpacing: -0.4))),
                ]),
                for (final c in children) ...[const SizedBox(height: 12), c],
              ],
            ),
          ),
        ),
      );
}
