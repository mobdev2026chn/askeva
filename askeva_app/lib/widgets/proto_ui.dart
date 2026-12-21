import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/app_typography.dart';

// Building blocks of the new UI, copied from the prototype's own helpers
// (AskEVA-New-UI-Prototype.html › core.js / styles.css). Presentation only:
// every callback is passed in by the screen.

/// The prototype's colour pairs (`P`): background, foreground.
class ProtoPal {
  ProtoPal._();
  static const green = (Color(0xFFF1FBE7), Color(0xFF44A019));
  static const amber = (Color(0xFFFBF1D8), Color(0xFF7A5304));
  static const red = (Color(0xFFFDEAE3), Color(0xFFA33415));
  static const blue = (Color(0xFFE5EEFD), Color(0xFF1D4FB8));
  static const sky = (Color(0xFFE3F2FB), Color(0xFF155F86));
  static const purple = (Color(0xFFF1ECFB), Color(0xFF5B3FA8));
  static const grey = (Color(0xFFECF1E8), Color(0xFF66746A));
  static const ink = (Color(0xFF15231A), Color(0xFFC8FF4A));
  static const orange = (Color(0xFFFDEEE0), Color(0xFFA3470E));
}

const _onGreenText = [Shadow(color: Color(0x40235A0C), blurRadius: 1, offset: Offset(0, 1))];

/// `.pill`: a small rounded label, optionally with a dot.
class ProtoPill extends StatelessWidget {
  final String text;
  final (Color, Color) pal;
  final bool dot;
  final IconData? icon;
  const ProtoPill(this.text, {super.key, this.pal = ProtoPal.green, this.dot = false, this.icon});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(color: pal.$1, borderRadius: BorderRadius.circular(999)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (dot) ...[
          Container(width: 6, height: 6, decoration: BoxDecoration(color: pal.$2, shape: BoxShape.circle)),
          const SizedBox(width: 4),
        ],
        if (icon != null) ...[Icon(icon, size: 12, color: pal.$2), const SizedBox(width: 4)],
        Text(text, maxLines: 1, style: AppText.sans(size: 10.5, weight: FontWeight.w800, color: pal.$2)),
      ]),
    );
  }
}

/// `.chip`: a 34px pill; selected = green gradient with a glow.
class ProtoChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback? onTap;
  final IconData? icon;
  final Widget? trailing;
  final String? count;
  const ProtoChip({super.key, required this.label, this.selected = false, this.onTap, this.icon, this.trailing, this.count});

  @override
  Widget build(BuildContext context) {
    final fg = selected ? Colors.white : AppColors.ink2;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        height: 34,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: selected ? null : Colors.white,
          gradient: selected ? AppColors.buttonGradient : null,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: selected ? Colors.transparent : AppColors.line),
          boxShadow: selected ? const [BoxShadow(color: Color(0x4756C221), blurRadius: 14, offset: Offset(0, 6))] : null,
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon != null) ...[Icon(icon, size: 15, color: fg), const SizedBox(width: 6)],
          Text(label,
              maxLines: 1,
              style: AppText.sans(size: 12.5, weight: FontWeight.w600, color: fg).copyWith(shadows: selected ? _onGreenText : null)),
          if (count != null) ...[
            const SizedBox(width: 6),
            Opacity(opacity: 0.75, child: Text(count!, style: AppText.sans(size: 10.5, weight: FontWeight.w800, color: fg))),
          ],
          if (trailing != null) ...[const SizedBox(width: 6), trailing!],
        ]),
      ),
    );
  }
}

/// `.chips`: a horizontally scrolling chip row (16px gutters, 8px gaps).
class ProtoChipRow extends StatelessWidget {
  final List<Widget> chips;
  final EdgeInsetsGeometry padding;
  const ProtoChipRow({super.key, required this.chips, this.padding = const EdgeInsets.fromLTRB(16, 14, 16, 8)});

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: padding,
      clipBehavior: Clip.none,
      child: Row(children: [
        for (var i = 0; i < chips.length; i++) ...[if (i > 0) const SizedBox(width: 8), chips[i]],
      ]),
    );
  }
}

enum ProtoButtonKind { primary, outline, soft, danger }

/// `.btn`: a pill button — primary (gradient + glow), outline, soft, danger.
class ProtoButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  final ProtoButtonKind kind;
  final bool small;
  final bool block;
  final bool busy;
  const ProtoButton(this.label,
      {super.key, this.icon, this.onTap, this.kind = ProtoButtonKind.primary, this.small = false, this.block = false, this.busy = false});

  const ProtoButton.outline(this.label, {super.key, this.icon, this.onTap, this.small = false, this.block = false, this.busy = false})
      : kind = ProtoButtonKind.outline;
  const ProtoButton.soft(this.label, {super.key, this.icon, this.onTap, this.small = false, this.block = false, this.busy = false})
      : kind = ProtoButtonKind.soft;
  const ProtoButton.danger(this.label, {super.key, this.icon, this.onTap, this.small = false, this.block = false, this.busy = false})
      : kind = ProtoButtonKind.danger;

  @override
  Widget build(BuildContext context) {
    final primary = kind == ProtoButtonKind.primary;
    final fg = switch (kind) {
      ProtoButtonKind.primary => Colors.white,
      ProtoButtonKind.outline => AppColors.evaGreenDark,
      ProtoButtonKind.soft => AppColors.ink,
      ProtoButtonKind.danger => AppColors.danger,
    };
    final bg = switch (kind) {
      ProtoButtonKind.primary => null,
      ProtoButtonKind.outline => Colors.white,
      ProtoButtonKind.soft => AppColors.surface2,
      ProtoButtonKind.danger => AppColors.dangerBg,
    };
    final disabled = onTap == null;
    final child = Row(
      mainAxisSize: block ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (busy)
          SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2.2, color: fg))
        else if (icon != null)
          Icon(icon, size: small ? 16 : 18, color: fg, shadows: primary ? _onGreenText : null),
        if ((busy || icon != null) && label.isNotEmpty) const SizedBox(width: 8),
        if (label.isNotEmpty)
          Flexible(
            child: Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppText.sans(size: small ? 12.5 : 14, weight: FontWeight.w700, color: fg)
                    .copyWith(shadows: primary ? _onGreenText : null)),
          ),
      ],
    );
    return Opacity(
      opacity: disabled ? 0.6 : 1,
      child: Container(
        height: small ? 38 : 48,
        decoration: BoxDecoration(
          color: bg,
          gradient: primary ? AppColors.buttonGradient : null,
          borderRadius: BorderRadius.circular(999),
          border: kind == ProtoButtonKind.outline ? Border.all(color: AppColors.evaGreen, width: 1.5) : null,
          boxShadow: primary ? const [BoxShadow(color: Color(0x4D56C221), blurRadius: 18, offset: Offset(0, 8))] : null,
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(999),
            onTap: busy ? null : onTap,
            child: Padding(padding: EdgeInsets.symmetric(horizontal: small ? 14 : 18), child: child),
          ),
        ),
      ),
    );
  }
}

/// `.xbtn`: a 40px white square with a hairline (close, kebab, calendar…).
class ProtoIconButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onTap;
  final double size;
  final Color? color;
  final Color? background;
  final String? tooltip;
  const ProtoIconButton(this.icon, {super.key, this.onTap, this.size = 40, this.color, this.background, this.tooltip});

  @override
  Widget build(BuildContext context) {
    final btn = Material(
      color: background ?? Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(size * 0.3),
        side: background == null ? const BorderSide(color: AppColors.line) : BorderSide.none,
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(size * 0.3),
        onTap: onTap,
        child: SizedBox(width: size, height: size, child: Icon(icon, size: size * 0.45, color: color ?? AppColors.ink2)),
      ),
    );
    return tooltip == null ? btn : Tooltip(message: tooltip!, child: btn);
  }
}

/// `.search`: 46px page-coloured box with a search icon.
class ProtoSearchBox extends StatelessWidget {
  final TextEditingController? controller;
  final String hint;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final Widget? trailing;
  final FocusNode? focusNode;
  const ProtoSearchBox({super.key, this.controller, required this.hint, this.onChanged, this.onSubmitted, this.trailing, this.focusNode});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 46,
      padding: const EdgeInsets.only(left: 14, right: 12),
      decoration: BoxDecoration(
        color: AppColors.surface2,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE1E8DE)),
      ),
      child: Row(children: [
        const Icon(Icons.search_rounded, size: 18, color: AppColors.ink3),
        const SizedBox(width: 9),
        Expanded(
          child: TextField(
            controller: controller,
            focusNode: focusNode,
            onChanged: onChanged,
            onSubmitted: onSubmitted,
            textInputAction: TextInputAction.search,
            style: AppText.sans(size: 13.5, weight: FontWeight.w500, color: AppColors.ink),
            decoration: InputDecoration(
              isDense: true,
              hintText: hint,
              hintStyle: AppText.sans(size: 13.5, weight: FontWeight.w500, color: AppColors.ink3),
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              contentPadding: EdgeInsets.zero,
              filled: false,
            ),
          ),
        ),
        if (trailing != null) ...[const SizedBox(width: 6), trailing!],
      ]),
    );
  }
}

/// `.tile`: an icon on a rounded square.
class ProtoTile extends StatelessWidget {
  final IconData icon;
  final double size;
  final (Color, Color) pal;
  final double? radius;
  const ProtoTile(this.icon, {super.key, this.size = 38, this.pal = ProtoPal.green, this.radius});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: pal.$1, borderRadius: BorderRadius.circular(radius ?? 12)),
      child: Icon(icon, size: size * 0.47, color: pal.$2),
    );
  }
}

/// `stat()`: a white card with an optional icon tile, a big number and a label.
class ProtoStat extends StatelessWidget {
  final String label;
  final String value;
  final IconData? icon;
  final (Color, Color) pal;
  final double valueSize;
  final VoidCallback? onTap;
  const ProtoStat({super.key, required this.label, required this.value, this.icon, this.pal = ProtoPal.green, this.valueSize = 23, this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20), border: Border.all(color: AppColors.line2)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (icon != null) ...[ProtoTile(icon!, size: 34, pal: pal), const SizedBox(height: 8)],
          Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: ProtoText.num(valueSize)),
          const SizedBox(height: 8),
          Text(label, maxLines: 2, style: AppText.sans(size: 11.5, weight: FontWeight.w500, color: AppColors.ink3)),
        ]),
      ),
    );
  }
}

/// A grey stat tile inside a card (dashboard totals): number over label.
/// [highlight] tints it green (e.g. the Total).
class ProtoStatTile extends StatelessWidget {
  final String value;
  final String label;
  final bool highlight;
  final IconData? icon;
  final double valueSize;
  const ProtoStatTile({super.key, required this.value, required this.label, this.highlight = false, this.icon, this.valueSize = 19});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 12, 10, 12),
      decoration: BoxDecoration(
        color: highlight ? AppColors.evaGreen50 : AppColors.surface2,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (icon != null) ...[
          Container(
            width: 30,
            height: 30,
            alignment: Alignment.center,
            decoration: const BoxDecoration(color: AppColors.evaGreen50, shape: BoxShape.circle),
            child: Icon(icon, size: 15, color: AppColors.evaGreen),
          ),
          const SizedBox(height: 10),
        ],
        Text(value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: ProtoText.num(valueSize, color: highlight ? AppColors.evaGreen : AppColors.ink)),
        const SizedBox(height: 3),
        Text(label, maxLines: 2, style: AppText.sans(size: 11.5, weight: FontWeight.w500, color: AppColors.ink3, height: 1.25)),
      ]),
    );
  }
}

/// Type helpers matching the prototype's classes.
class ProtoText {
  ProtoText._();

  /// `.num`: the heading font, bold, tight.
  static TextStyle num(double size, {Color color = AppColors.ink}) =>
      AppText.display(size: size, weight: FontWeight.w700, letterSpacing: -0.4, color: color, height: 1.15);

  /// `.h2`: section headings.
  static TextStyle h2([double size = 17]) => AppText.display(size: size, weight: FontWeight.w700, letterSpacing: -0.4);

  /// `.t1` / `.t2` / `.t3`.
  static TextStyle t1({Color color = AppColors.ink}) => AppText.sans(size: 14.5, weight: FontWeight.w700, color: color);
  static TextStyle t2({Color color = AppColors.ink2}) => AppText.sans(size: 12.5, weight: FontWeight.w500, color: color);
  static TextStyle t3({Color color = AppColors.ink3}) => AppText.sans(size: 11, weight: FontWeight.w500, color: color);
}

/// `secTitle()`: section heading with an optional trailing widget.
class ProtoSectionTitle extends StatelessWidget {
  final String title;
  final Widget? trailing;
  final double size;
  const ProtoSectionTitle(this.title, {super.key, this.trailing, this.size = 17});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      child: Row(children: [
        Expanded(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: ProtoText.h2(size))),
        if (trailing != null) trailing!,
      ]),
    );
  }
}

/// `emptyState()`: a tinted icon tile, a title and a hint, optional button.
class ProtoEmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? action;
  const ProtoEmptyState({super.key, required this.icon, required this.title, this.subtitle, this.action});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 40),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: 56,
          height: 56,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            gradient: const LinearGradient(colors: [Color(0xFFF1FBE7), Color(0xFFE2F5D0)]),
            borderRadius: BorderRadius.circular(18),
            boxShadow: const [BoxShadow(color: Color(0x2E56C221), blurRadius: 20, offset: Offset(0, 8))],
          ),
          child: Icon(icon, size: 24, color: AppColors.evaGreen),
        ),
        const SizedBox(height: 8),
        Text(title, textAlign: TextAlign.center, style: AppText.display(size: 17, weight: FontWeight.w600)),
        if (subtitle != null && subtitle!.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(subtitle!, textAlign: TextAlign.center, style: AppText.sans(size: 12.5, weight: FontWeight.w500, color: AppColors.ink3)),
        ],
        if (action != null) ...[const SizedBox(height: 8), action!],
      ]),
    );
  }
}

/// `kv()`: label (muted) and value (bold, right) with a divider under it.
class ProtoKV extends StatelessWidget {
  final String label;
  final String? value;
  final Widget? valueWidget;
  final bool last;
  final bool total;
  const ProtoKV(this.label, {super.key, this.value, this.valueWidget, this.last = false, this.total = false});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(border: last ? null : const Border(bottom: BorderSide(color: AppColors.line2))),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label,
            style: AppText.sans(size: total ? 14 : 13, weight: total ? FontWeight.w800 : FontWeight.w500, color: total ? AppColors.ink : AppColors.ink3)),
        const SizedBox(width: 12),
        Expanded(
          child: Align(
            alignment: Alignment.centerRight,
            child: valueWidget ??
                Text(value ?? '',
                    textAlign: TextAlign.right,
                    style: AppText.sans(size: total ? 14 : 13, weight: FontWeight.w800, color: AppColors.ink)),
          ),
        ),
      ]),
    );
  }
}

/// `rowLink()`: paper icon tile, title + subtitle, chevron; divider under.
class ProtoRowLink extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback? onTap;
  final Widget? trailing;
  final bool divider;
  const ProtoRowLink({super.key, required this.icon, required this.title, this.subtitle, this.onTap, this.trailing, this.divider = true});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(border: divider ? const Border(bottom: BorderSide(color: AppColors.line2)) : null),
        child: Row(children: [
          ProtoTile(icon, size: 38, pal: (AppColors.surface3, AppColors.ink)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: AppText.sans(size: 14, weight: FontWeight.w600, color: AppColors.ink)),
              if (subtitle != null && subtitle!.isNotEmpty) ...[const SizedBox(height: 2), Text(subtitle!, style: ProtoText.t3())],
            ]),
          ),
          trailing ?? const Icon(Icons.chevron_right_rounded, size: 20, color: AppColors.ink3),
        ]),
      ),
    );
  }
}

/// `.fab`: gradient pill with an icon and label (or icon only).
class ProtoFab extends StatelessWidget {
  final IconData icon;
  final String? label;
  final VoidCallback? onTap;
  const ProtoFab({super.key, required this.icon, this.label, this.onTap});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 56,
      constraints: const BoxConstraints(minWidth: 56),
      decoration: BoxDecoration(
        gradient: AppColors.buttonGradient,
        borderRadius: BorderRadius.circular(20),
        boxShadow: const [BoxShadow(color: Color(0x6656C221), blurRadius: 28, offset: Offset(0, 14))],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, size: 22, color: Colors.white, shadows: _onGreenText),
              if (label != null) ...[
                const SizedBox(width: 8),
                Text(label!, style: AppText.sans(size: 14, weight: FontWeight.w700, color: Colors.white).copyWith(shadows: _onGreenText)),
              ],
            ]),
          ),
        ),
      ),
    );
  }
}

/// `.bs-head`: a sheet title in the heading font with the close square.
class ProtoSheetHeader extends StatelessWidget {
  final String title;
  final VoidCallback? onClose;
  final Widget? leading;
  final Widget? trailing;
  const ProtoSheetHeader(this.title, {super.key, this.onClose, this.leading, this.trailing});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
      child: Row(children: [
        if (leading != null) ...[leading!, const SizedBox(width: 10)],
        Expanded(
          child: Text(title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.display(size: 20, weight: FontWeight.w700, letterSpacing: -0.4)),
        ),
        if (trailing != null) ...[trailing!, const SizedBox(width: 8)],
        ProtoIconButton(Icons.close_rounded, onTap: onClose ?? () => Navigator.of(context).maybePop()),
      ]),
    );
  }
}

/// The grab handle at the top of a bottom sheet.
class ProtoSheetHandle extends StatelessWidget {
  const ProtoSheetHandle({super.key});
  @override
  Widget build(BuildContext context) => Center(
        child: Container(
          margin: const EdgeInsets.only(top: 10),
          width: 40,
          height: 5,
          decoration: BoxDecoration(color: const Color(0xFFD5DDD1), borderRadius: BorderRadius.circular(999)),
        ),
      );
}

/// `.switch`: 52×30 track (grey / green) with a white 24px thumb.
class ProtoSwitch extends StatelessWidget {
  final bool value;
  final ValueChanged<bool>? onChanged;
  const ProtoSwitch({super.key, required this.value, this.onChanged});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onChanged == null ? null : () => onChanged!(!value),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 250),
        width: 52,
        height: 30,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: value ? AppColors.evaGreen : const Color(0xFFC9D2C6),
          borderRadius: BorderRadius.circular(999),
        ),
        child: AnimatedAlign(
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOutBack,
          alignment: value ? Alignment.centerRight : Alignment.centerLeft,
          child: Container(
            width: 24,
            height: 24,
            decoration: const BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
              boxShadow: [BoxShadow(color: Color(0x4015231A), blurRadius: 6, offset: Offset(0, 2))],
            ),
          ),
        ),
      ),
    );
  }
}
