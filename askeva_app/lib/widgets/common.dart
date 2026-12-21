import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../api/app_scope.dart';
import '../shell/app_nav.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import '../data/models.dart';
import 'header_art.dart';

export '../utils/text_sanitize.dart' show safeText;
export 'header_art.dart' show HeaderArtKind;

/// Translucent glass icon button used inside the green header chrome.
class GlassIconButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onTap;
  final String? tooltip;

  const GlassIconButton({super.key, required this.icon, this.onTap, this.tooltip});

  /// The soft shadow the new UI gives white text and icons on green.
  static const List<Shadow> onGreenShadow = [Shadow(color: Color(0x47235A0C), blurRadius: 2, offset: Offset(0, 1))];

  @override
  Widget build(BuildContext context) {
    // The new UI's `.hbtn`: icon only, no card — a 44px round tap area with
    // a 23px white icon and press feedback.
    final btn = Material(
      color: Colors.transparent,
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        splashColor: Colors.white.withValues(alpha: 0.24),
        highlightColor: Colors.white.withValues(alpha: 0.14),
        child: SizedBox(
          width: 44,
          height: 44,
          child: Icon(icon, color: Colors.white, size: 23, shadows: onGreenShadow),
        ),
      ),
    );
    return tooltip == null ? btn : Tooltip(message: tooltip!, child: btn);
  }
}

/// The header bar of the new UI (`.hdr`): a green-to-lime gradient with a
/// lime glow and rounded bottom corners. The content
/// sheet curves up over it (radius 26, 22px overlap).
class GreenHeaderScaffold extends StatelessWidget {
  final String title;

  /// Optional small line under the title (`.hsub`).
  final String? subtitle;

  /// Optional small line above the title (`.heyebrow.soft`), e.g. a greeting.
  final String? eyebrow;
  final VoidCallback? onMenu;
  final List<Widget> actions;

  /// Extra content rendered inside the green header below the top bar
  /// (segmented controls, hero numbers, etc).
  final Widget? headerChild;

  /// Scrollable white-sheet content.
  final Widget sheet;

  final Color? sheetColor;

  /// Font of the title; the app's screen-title style when left out.
  final TextStyle? titleStyle;

  /// No sheet: the content overlaps the bottom of the header by 38px on the
  /// page background (the prototype's dashboard layout).
  final bool tuck;

  /// Optional decorative header illustration; inferred from [title] when omitted.
  final HeaderArtKind? headerArt;

  const GreenHeaderScaffold({
    super.key,
    required this.title,
    this.subtitle,
    this.eyebrow,
    this.onMenu,
    this.actions = const [],
    this.headerChild,
    required this.sheet,
    this.sheetColor,
    this.titleStyle,
    this.tuck = false,
    this.headerArt,
  });

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final bottomPad = mq.padding.bottom;
    final body = MediaQuery(
      data: mq.copyWith(padding: mq.padding.copyWith(top: 0, bottom: bottomPad)),
      child: sheet,
    );
    if (tuck) {
      return Column(
        children: [
          OverlappedBottom(
            overlap: 38,
            child: GreenHeaderBar(
              title: title,
              subtitle: subtitle,
              eyebrow: eyebrow,
              titleStyle: titleStyle,
              leading: GlassIconButton(icon: Icons.menu_rounded, onTap: onMenu, tooltip: 'Menu'),
              actions: actions,
              bottom: headerChild != null && !GreenSegmented.isHidden(headerChild!) ? headerChild : null,
              overlap: false,
              bottomPadding: 56,
              headerArt: headerArt,
            ),
          ),
          Expanded(child: body),
        ],
      );
    }
    return Column(
      children: [
        OverlappedBottom(
          overlap: 22,
          child: GreenHeaderBar(
            title: title,
            subtitle: subtitle,
            eyebrow: eyebrow,
            titleStyle: titleStyle,
            leading: GlassIconButton(icon: Icons.menu_rounded, onTap: onMenu, tooltip: 'Menu'),
            actions: actions,
            bottom: headerChild != null && !GreenSegmented.isHidden(headerChild!) ? headerChild : null,
            headerArt: headerArt,
          ),
        ),
        Expanded(
          child: Container(
            decoration: BoxDecoration(
              color: sheetColor ?? AppColors.surface2,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
            ),
            clipBehavior: Clip.antiAlias,
            // Propagate the system-navigation-bar bottom inset so that
            // every scrollable child (ListView, SingleChildScrollView, etc.)
            // inside the sheet automatically adds the correct bottom gap.
            child: MediaQuery(
              data: mq.copyWith(padding: mq.padding.copyWith(top: 0, bottom: bottomPad)),
              child: Padding(padding: const EdgeInsets.only(top: 18), child: sheet),
            ),
          ),
        ),
      ],
    );
  }
}

/// Lays out [child] [overlap] px shorter than it is and paints it whole, so
/// the next widget in a Column starts [overlap] px higher and draws over its
/// bottom edge (the sheet curving up over the header). Taps on the covered
/// strip go to that next widget.
class OverlappedBottom extends SingleChildRenderObjectWidget {
  final double overlap;
  const OverlappedBottom({super.key, required this.overlap, required Widget super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderOverlappedBottom(overlap);

  @override
  void updateRenderObject(BuildContext context, _RenderOverlappedBottom renderObject) => renderObject.overlap = overlap;
}

class _RenderOverlappedBottom extends RenderProxyBox {
  _RenderOverlappedBottom(this._overlap);

  double _overlap;
  set overlap(double v) {
    if (v == _overlap) return;
    _overlap = v;
    markNeedsLayout();
  }

  Size _shrink(Size s) => Size(s.width, (s.height - _overlap).clamp(0, double.infinity));

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      constraints.constrain(_shrink(child?.getDryLayout(constraints.loosen()) ?? Size.zero));

  @override
  void performLayout() {
    if (child == null) {
      size = constraints.smallest;
      return;
    }
    child!.layout(constraints.loosen(), parentUsesSize: true);
    size = constraints.constrain(_shrink(child!.size));
  }

  @override
  double computeMinIntrinsicHeight(double width) => ((child?.getMinIntrinsicHeight(width) ?? 0) - _overlap).clamp(0, double.infinity);

  @override
  double computeMaxIntrinsicHeight(double width) => ((child?.getMaxIntrinsicHeight(width) ?? 0) - _overlap).clamp(0, double.infinity);
}

/// The gradient header bar alone (`.hdr`), for screens that build their own
/// body: [leading] (menu or back), an optional [eyebrow] line above the
/// title, the title and an optional subtitle, [actions], and an optional
/// [bottom] row inside the bar. Leave [overlap] on when a sheet curves up
/// over the bar's bottom edge.
class GreenHeaderBar extends StatelessWidget {
  final String title;
  final String? subtitle;

  /// Small line above the title, e.g. "Good morning, Arjun" (`.heyebrow.soft`).
  final String? eyebrow;
  final TextStyle? titleStyle;
  final Widget? leading;
  final List<Widget> actions;
  final Widget? bottom;
  final bool overlap;

  /// Space under the title row; 42 when a sheet overlaps, otherwise 22.
  final double? bottomPadding;

  /// Optional decorative header illustration; inferred from [title] when omitted.
  final HeaderArtKind? headerArt;

  const GreenHeaderBar({
    super.key,
    required this.title,
    this.subtitle,
    this.eyebrow,
    this.titleStyle,
    this.leading,
    this.actions = const [],
    this.bottom,
    this.overlap = true,
    this.bottomPadding,
    this.headerArt,
  });

  @override
  Widget build(BuildContext context) {
    final resolvedArt = headerArt ?? HeaderArtKind.fromTitle(title);
    final topPad = MediaQuery.of(context).padding.top;
    const shadow = GlassIconButton.onGreenShadow;
    // Icon-only buttons sit 10px (first) / 8px (last) outside the 16px
    // gutter, as the prototype pulls them in (`.hrow>.hbtn:first-child`).
    final leftPad = leading is GlassIconButton ? 6.0 : 16.0;
    final rightPad = actions.isNotEmpty && actions.last is GlassIconButton ? 8.0 : 16.0;
    return Container(
      width: double.infinity,
      clipBehavior: Clip.antiAlias,
      decoration: const BoxDecoration(
        gradient: AppColors.evaGradient,
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(30)),
        boxShadow: [BoxShadow(color: Color(0x3D56C221), blurRadius: 30, offset: Offset(0, 12))],
      ),
      child: Stack(
        children: [
          // Lime glow from the top-right corner, a soft white one bottom-left (--gradBar).
          const Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: Alignment(1, -1),
                  radius: 1.15,
                  colors: [Color(0x80D6FF78), Color(0x00D6FF78)],
                  stops: [0, 0.55],
                ),
              ),
            ),
          ),
          const Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: Alignment(-1, 1),
                  radius: 1.2,
                  colors: [Color(0x1AFFFFFF), Color(0x00FFFFFF)],
                  stops: [0, 0.6],
                ),
              ),
            ),
          ),
          // Diagonal hairline stripes + section watermark art (.hdr::before & .hdr>.hart).
          const Positioned.fill(child: HeaderStripes()),
          Positioned(
            right: -14,
            bottom: -10,
            child: HeaderWatermarkArt(kind: resolvedArt),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(leftPad, topPad + 6, rightPad, bottomPadding ?? (overlap ? 42 : 22)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 46),
                  child: Row(
                    children: [
                      if (leading != null) ...[leading!, const SizedBox(width: 12)],
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (eyebrow != null && eyebrow!.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 3),
                                child: Text(
                                  eyebrow!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppText.sans(
                                    size: 11.5,
                                    weight: FontWeight.w600,
                                    color: Colors.white.withValues(alpha: 0.85),
                                  ).copyWith(shadows: shadow, letterSpacing: 0.1),
                                ),
                              ),
                            Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style:
                                  titleStyle ??
                                  AppText.display(
                                    size: 23,
                                    weight: FontWeight.w700,
                                    color: Colors.white,
                                    letterSpacing: -0.6,
                                    height: 1.1,
                                  ).copyWith(shadows: shadow),
                            ),
                            if (subtitle != null && subtitle!.isNotEmpty)
                              Text(
                                subtitle!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppText.sans(
                                  size: 11.5,
                                  weight: FontWeight.w500,
                                  color: Colors.white.withValues(alpha: 0.86),
                                ).copyWith(shadows: shadow),
                              ),
                          ],
                        ),
                      ),
                      ...actions.expand((a) => [const SizedBox(width: 4), a]),
                    ],
                  ),
                ),
                if (bottom != null) ...[const SizedBox(height: 14), bottom!],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// White segmented control on green (`.lp-seg`).
class GreenSegmented extends StatelessWidget {
  final List<String> items;
  final int selected;
  final ValueChanged<int> onChanged;

  const GreenSegmented({super.key, required this.items, required this.selected, required this.onChanged});

  /// A lone tab (e.g. a role allowed only one sub-menu) has nothing to switch
  /// between, so it isn't shown.
  static bool isHidden(Widget w) => w is GreenSegmented && w.items.length < 2;

  @override
  Widget build(BuildContext context) {
    if (items.length < 2) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withValues(alpha: 0.26)),
      ),
      child: Row(
        children: List.generate(items.length, (i) {
          final active = i == selected;
          return Expanded(
            child: GestureDetector(
              onTap: () => onChanged(i),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                padding: const EdgeInsets.symmetric(vertical: 10),
                decoration: BoxDecoration(
                  color: active ? Colors.white : Colors.transparent,
                  borderRadius: BorderRadius.circular(10),
                  boxShadow: active ? [const BoxShadow(color: Color(0x40000000), blurRadius: 16, offset: Offset(0, 6))] : null,
                ),
                child: Text(
                  items[i],
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.poppins(
                    size: 12.5,
                    weight: FontWeight.w700,
                    color: active ? AppColors.evaGreenDeep : Colors.white.withValues(alpha: 0.92),
                  ),
                ),
              ),
            ),
          );
        }),
      ),
    );
  }
}

/// Scrollable chip row on green (secondary sub-tabs).
/// Scrollable chip row on green (secondary sub-tabs).
class GreenChipTabs extends StatelessWidget {
  final List<String> items;
  final List<IconData?>? icons;
  final int selected;
  final ValueChanged<int> onChanged;

  const GreenChipTabs({super.key, required this.items, this.icons, required this.selected, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 34,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: items.length,
        separatorBuilder: (_, _) => const SizedBox(width: 7),
        itemBuilder: (context, i) {
          final active = i == selected;
          final hasIcon = icons != null && i < icons!.length && icons![i] != null;
          return GestureDetector(
            onTap: () => onChanged(i),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: active ? Colors.white : Colors.white.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: active ? Colors.white : Colors.white.withValues(alpha: 0.22)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (hasIcon) ...[
                    Icon(icons![i], size: 14, color: active ? AppColors.evaGreenDeep : Colors.white.withValues(alpha: 0.82)),
                    const SizedBox(width: 6),
                  ],
                  Text(
                    items[i],
                    style: AppText.poppins(
                      size: 13,
                      weight: FontWeight.w700,
                      color: active ? AppColors.evaGreenDeep : Colors.white.withValues(alpha: 0.82),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// White rounded card (`.card`): 20 radius, hairline border, no shadow.
class AppCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  const AppCard({super.key, required this.child, this.padding = const EdgeInsets.all(16), this.radius = 20, this.onTap, this.onLongPress});

  @override
  Widget build(BuildContext context) {
    final card = Container(
      padding: padding,
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: AppColors.line2),
      ),
      child: child,
    );
    if (onTap == null && onLongPress == null) return card;
    return Material(
      color: Colors.transparent,
      child: InkWell(onTap: onTap, onLongPress: onLongPress, borderRadius: BorderRadius.circular(radius), child: card),
    );
  }
}

/// Section heading in the heading font with optional trailing action (`.section-h`).
class SectionRow extends StatelessWidget {
  final String title;
  final String? action;
  final VoidCallback? onAction;

  const SectionRow({super.key, required this.title, this.action, this.onAction});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 20, 4, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(child: Text(title, style: AppText.sectionTitle)),
          if (action != null)
            GestureDetector(
              onTap: onAction,
              child: Text(
                action!,
                style: AppText.sans(size: 13, weight: FontWeight.w700, color: AppColors.evaGreenDark),
              ),
            ),
        ],
      ),
    );
  }
}

/// Section heading with an icon (`.d2-sec`).
class IconSectionHeading extends StatelessWidget {
  final IconData icon;
  final String title;
  const IconSectionHeading({super.key, required this.icon, required this.title});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 26, 2, 13),
      child: Row(
        children: [
          Icon(icon, size: 21, color: AppColors.evaGreenDeep),
          const SizedBox(width: 9),
          Text(title, style: AppText.sectionTitle),
        ],
      ),
    );
  }
}

/// Lead status pill (`.lp-status`).
class StatusPill extends StatelessWidget {
  final LeadStatus status;
  const StatusPill({super.key, required this.status});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(color: status.bg, borderRadius: BorderRadius.circular(999)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: status.fg, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Text(
            status.label.toUpperCase(),
            style: AppText.poppins(size: 11, weight: FontWeight.w800, color: status.fg, letterSpacing: 0.2),
          ),
        ],
      ),
    );
  }
}

/// Initials avatar (`.av`): the new UI's neutral paper circle with the
/// initials in the heading font. [color] is the old per-contact colour; the
/// new design doesn't use it, but callers still pass it.
class InitialsAvatar extends StatelessWidget {
  final String initials;
  final Color color;
  final double size;
  final double radius;

  const InitialsAvatar({super.key, required this.initials, required this.color, this.size = 50, this.radius = 15});

  @override
  Widget build(BuildContext context) {
    final text = initials.trim();
    // Phone-only contacts have digits for initials: show a person instead.
    final hasLetters = RegExp(r'\p{L}', unicode: true).hasMatch(text);
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: AppColors.surface3, borderRadius: BorderRadius.circular(radius)),
      child: hasLetters
          ? Text(
              text.toUpperCase(),
              maxLines: 1,
              style: AppText.display(size: size * 0.34, weight: FontWeight.w600, color: AppColors.ink),
            )
          : Icon(Icons.person_outline_rounded, size: size * 0.46, color: AppColors.ink2),
    );
  }
}

/// Dashed-border drop zone used by template/file pickers (`.dropzone`).
class DottedDropzone extends StatelessWidget {
  final Widget child;
  final double height;
  final VoidCallback? onTap;

  const DottedDropzone({super.key, required this.child, this.height = 120, this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: CustomPaint(
        painter: _DashedBorderPainter(),
        child: Container(
          height: height,
          width: double.infinity,
          decoration: BoxDecoration(color: AppColors.surface2, borderRadius: BorderRadius.circular(14)),
          alignment: Alignment.center,
          child: child,
        ),
      ),
    );
  }
}

class _DashedBorderPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = AppColors.evaGreen200
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;
    final rrect = RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(14));
    final path = Path()..addRRect(rrect);
    const dash = 6.0;
    const gap = 5.0;
    for (final metric in path.computeMetrics()) {
      var dist = 0.0;
      while (dist < metric.length) {
        canvas.drawPath(metric.extractPath(dist, dist + dash), paint);
        dist += dash + gap;
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// A small soft-tinted icon chip (`.cp-row .ic`).
class TintIcon extends StatelessWidget {
  final IconData icon;
  final Color fg;
  final Color bg;
  final double size;
  const TintIcon({super.key, required this.icon, this.fg = AppColors.evaGreenDeep, this.bg = AppColors.evaGreen50, this.size = 36});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(size * 0.3)),
      child: Icon(icon, color: fg, size: size * 0.52),
    );
  }
}

class AppTabBar extends StatelessWidget {
  final List<String> tabs;
  final int selected;
  final ValueChanged<int> onChanged;
  const AppTabBar({super.key, required this.tabs, required this.selected, required this.onChanged});

  /// The new UI's text tabs (`.ltabs` on a sheet): heading font, muted when
  /// inactive, and a short green bar under the active one.
  @override
  Widget build(BuildContext context) {
    // Full width, so the tabs start at the left even in a centred column.
    return SizedBox(
      width: double.infinity,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: List.generate(tabs.length, (i) {
            final active = i == selected;
            return GestureDetector(
              onTap: () => onChanged(i),
              behavior: HitTestBehavior.opaque,
              child: Padding(
                padding: EdgeInsets.only(right: i == tabs.length - 1 ? 0 : 22, top: 6),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AnimatedDefaultTextStyle(
                      duration: const Duration(milliseconds: 200),
                      style: AppText.display(
                        size: 16,
                        weight: FontWeight.w600,
                        letterSpacing: -0.2,
                        color: active ? AppColors.ink : AppColors.ink4,
                      ),
                      child: Text(tabs[i], maxLines: 1),
                    ),
                    const SizedBox(height: 7),
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 250),
                      curve: Curves.easeOut,
                      height: 3,
                      width: active ? 28 : 0,
                      decoration: BoxDecoration(color: AppColors.evaGreen, borderRadius: BorderRadius.circular(3)),
                    ),
                    const SizedBox(height: 9),
                  ],
                ),
              ),
            );
          }),
        ),
      ),
    );
  }
}

/// Parses a raw JSON string and returns a RichText widget with syntax highlighting matching the reference designs.
Widget buildSyntaxHighlightJson(String json) {
  final List<TextSpan> spans = [];

  // Regular expression to match string literals, numbers, booleans/nulls, and JSON punctuation.
  final regExp = RegExp(
    r'("[^"\\]*(?:\\.[^"\\]*)*")|(\b\d+(?:\.\d+)?\b)|(\b(?:true|false|null)\b)|([{}[\],:])|(\s+)|([^"{}[\],:\s\d]+)',
    multiLine: true,
  );

  final matches = regExp.allMatches(json);

  for (final match in matches) {
    if (match.group(1) != null) {
      final rawStr = match.group(1)!;
      final remaining = json.substring(match.end);
      final trimRemaining = remaining.trimLeft();
      final currentIsKey = trimRemaining.startsWith(':');

      if (currentIsKey) {
        spans.add(
          TextSpan(
            text: rawStr,
            style: const TextStyle(
              color: Color(0xFF0366D6), // Deep blue for keys
              fontWeight: FontWeight.w600,
            ),
          ),
        );
      } else {
        spans.add(
          TextSpan(
            text: rawStr,
            style: const TextStyle(
              color: AppColors.evaGreen, // brand green for string values
              fontWeight: FontWeight.w600,
            ),
          ),
        );
      }
    } else if (match.group(2) != null) {
      spans.add(
        TextSpan(
          text: match.group(2)!,
          style: const TextStyle(
            color: Color(0xFFEA580C), // Orange/Brown for numbers
            fontWeight: FontWeight.w600,
          ),
        ),
      );
    } else if (match.group(3) != null) {
      spans.add(
        TextSpan(
          text: match.group(3)!,
          style: const TextStyle(
            color: Color(0xFF0560FF), // Violet for booleans
            fontWeight: FontWeight.w700,
          ),
        ),
      );
    } else if (match.group(4) != null) {
      spans.add(
        TextSpan(
          text: match.group(4)!,
          style: const TextStyle(
            color: Color(0xFF334155), // Dark grey for braces/colons/commas
            fontWeight: FontWeight.w600,
          ),
        ),
      );
    } else if (match.group(5) != null) {
      spans.add(TextSpan(text: match.group(5)!));
    } else {
      spans.add(TextSpan(text: match.group(0)!));
    }
  }

  return RichText(
    text: TextSpan(
      style: const TextStyle(fontFamily: 'monospace', fontSize: 12, height: 1.4),
      children: spans,
    ),
  );
}

class CountryCodesHelper {
  static const Map<int, int> countryLengths = {
    91: 10, // India
    93: 9, // Afghanistan
    355: 9, // Albania
    213: 9, // Algeria
    1684: 7, // American Samoa
    376: 6, // Andorra
    244: 9, // Angola
    1264: 7, // Anguilla
    672: 6, // Antarctica
    1268: 7, // Antigua and Barbuda
    54: 10, // Argentina
    374: 8, // Armenia
    297: 7, // Aruba
    61: 9, // Australia
    43: 10, // Austria
    994: 9, // Azerbaijan
    1242: 7, // Bahamas
    973: 8, // Bahrain
    880: 10, // Bangladesh
    1246: 7, // Barbados
    375: 9, // Belarus
    32: 9, // Belgium
    501: 7, // Belize
    229: 8, // Benin
    1441: 7, // Bermuda
    975: 8, // Bhutan
    591: 8, // Bolivia
    387: 8, // Bosnia and Herzegovina
    267: 7, // Botswana
    55: 11, // Brazil
    246: 7, // British Indian Ocean Territory
    1284: 7, // British Virgin Islands
    673: 7, // Brunei
    359: 9, // Bulgaria
    226: 8, // Burkina Faso
    257: 8, // Burundi
    855: 9, // Cambodia
    237: 9, // Cameroon
    1: 10, // USA/Canada
    238: 7, // Cape Verde
    1345: 7, // Cayman Islands
    236: 8, // Central African Republic
    235: 9, // Chad
    56: 9, // Chile
    86: 11, // China
    57: 10, // Colombia
    269: 7, // Comoros
    682: 5, // Cook Islands
    506: 8, // Costa Rica
    385: 9, // Croatia
    53: 8, // Cuba
    599: 7, // Curacao
    357: 8, // Cyprus
    420: 9, // Czech Republic
    243: 9, // Congo (DRC)
    45: 8, // Denmark
    253: 6, // Djibouti
    1767: 7, // Dominica
    1809: 10, // Dominican Republic
    670: 8, // East Timor
    593: 9, // Ecuador
    20: 10, // Egypt
    503: 8, // El Salvador
    240: 9, // Equatorial Guinea
    291: 7, // Eritrea
    372: 7, // Estonia
    251: 9, // Ethiopia
    500: 5, // Falkland Islands
    298: 6, // Faroe Islands
    679: 7, // Fiji
    358: 10, // Finland
    33: 9, // France
    241: 9, // Gabon
    220: 7, // Gambia
    995: 9, // Georgia
    49: 10, // Germany
    233: 9, // Ghana
    350: 8, // Gibraltar
    30: 10, // Greece
    299: 6, // Greenland
    1473: 7, // Grenada
    1671: 7, // Guam
    502: 8, // Guatemala
    224: 9, // Guinea
    245: 9, // Guinea-Bissau
    592: 7, // Guyana
    509: 8, // Haiti
    504: 8, // Honduras
    852: 8, // Hong Kong
    36: 9, // Hungary
    354: 7, // Iceland
    62: 10, // Indonesia
    98: 10, // Iran
    964: 10, // Iraq
    353: 9, // Ireland
    972: 9, // Israel
    39: 10, // Italy
    225: 8, // Ivory Coast
    1876: 7, // Jamaica
    81: 10, // Japan
    962: 9, // Jordan
    7: 10, // Kazakhstan/Russia
    254: 9, // Kenya
    686: 8, // Kiribati
    383: 9, // Kosovo
    850: 17, // Korea
    965: 8, // Kuwait
    996: 9, // Kyrgyzstan
    856: 8, // Laos
    371: 8, // Latvia
    961: 8, // Lebanon
    266: 8, // Lesotho
    231: 9, // Liberia
    218: 9, // Libya
    423: 7, // Liechtenstein
    370: 8, // Lithuania
    352: 9, // Luxembourg
    853: 8, // Macau
    389: 8, // Macedonia
    261: 9, // Madagascar
    265: 9, // Malawi
    60: 10, // Malaysia
    960: 7, // Maldives
    223: 8, // Mali
    356: 8, // Malta
    692: 7, // Marshall Islands
    222: 8, // Mauritania
    230: 8, // Mauritius
    262: 9, // Reunion
    52: 10, // Mexico
    691: 7, // Micronesia
    373: 8, // Moldova
    377: 9, // Monaco
    976: 8, // Mongolia
    382: 9, // Montenegro
    1664: 7, // Montserrat
    212: 9, // Morocco
    258: 9, // Mozambique
    95: 9, // Myanmar
    264: 8, // Namibia
    977: 10, // Nepal
    31: 9, // Netherlands
    687: 6, // New Caledonia
    64: 10, // New Zealand
    505: 8, // Nicaragua
    227: 8, // Niger
    234: 10, // Nigeria
    47: 8, // Norway
    968: 8, // Oman
    92: 10, // Pakistan
    680: 7, // Palau
    507: 8, // Panama
    675: 8, // Papua New Guinea
    595: 9, // Paraguay
    51: 9, // Peru
    63: 10, // Philippines
    48: 9, // Poland
    351: 9, // Portugal
    974: 8, // Qatar
    40: 10, // Romania
    250: 9, // Rwanda
    590: 9, // Saint Martin
    966: 9, // Saudi Arabia
    221: 9, // Senegal
    381: 9, // Serbia
    248: 7, // Seychelles
    232: 9, // Sierra Leone
    65: 8, // Singapore
    421: 9, // Slovakia
    386: 9, // Slovenia
    677: 7, // Solomon Islands
    27: 9, // South Africa
    82: 10, // South Korea
    94: 9, // Sri Lanka
    46: 9, // Sweden
    41: 9, // Switzerland
    963: 9, // Syria
    886: 10, // Taiwan
    255: 9, // Tanzania
    66: 9, // Thailand
    228: 8, // Togo
    676: 7, // Tonga
    1868: 7, // Trinidad and Tobago
    216: 8, // Tunisia
    90: 10, // Turkey
    993: 8, // Turkmenistan
    256: 9, // Uganda
    380: 9, // Ukraine
    971: 9, // UAE
    44: 10, // UK
    598: 9, // Uruguay
    998: 9, // Uzbekistan
    678: 7, // Vanuatu
    58: 10, // Venezuela
    84: 10, // Vietnam
    260: 9, // Zambia
    263: 9, // Zimbabwe
  };

  static const Map<int, String> countryNames = {
    91: "India",
    93: "Afghanistan",
    355: "Albania",
    213: "Algeria",
    1684: "American Samoa",
    376: "Andorra",
    244: "Angola",
    1264: "Anguilla",
    672: "Antarctica",
    1268: "Antigua and Barbuda",
    54: "Argentina",
    374: "Armenia",
    297: "Aruba",
    61: "Australia",
    43: "Austria",
    994: "Azerbaijan",
    1242: "Bahamas",
    973: "Bahrain",
    880: "Bangladesh",
    1246: "Barbados",
    375: "Belarus",
    32: "Belgium",
    501: "Belize",
    229: "Benin",
    1441: "Bermuda",
    975: "Bhutan",
    591: "Bolivia",
    387: "Bosnia and Herzegovina",
    267: "Botswana",
    55: "Brazil",
    246: "British Indian Ocean Territory",
    1284: "British Virgin Islands",
    673: "Brunei",
    359: "Bulgaria",
    226: "Burkina Faso",
    257: "Burundi",
    855: "Cambodia",
    237: "Cameroon",
    1: "USA/Canada",
    238: "Cape Verde",
    1345: "Cayman Islands",
    236: "Central African Republic",
    235: "Chad",
    56: "Chile",
    86: "China",
    57: "Colombia",
    269: "Comoros",
    682: "Cook Islands",
    506: "Costa Rica",
    385: "Croatia",
    53: "Cuba",
    599: "Curacao",
    357: "Cyprus",
    420: "Czech Republic",
    243: "Congo (DRC)",
    45: "Denmark",
    253: "Djibouti",
    1767: "Dominica",
    1809: "Dominican Republic",
    670: "East Timor",
    593: "Ecuador",
    20: "Egypt",
    503: "El Salvador",
    240: "Equatorial Guinea",
    291: "Eritrea",
    372: "Estonia",
    251: "Ethiopia",
    500: "Falkland Islands",
    298: "Faroe Islands",
    679: "Fiji",
    358: "Finland",
    33: "France",
    241: "Gabon",
    220: "Gambia",
    995: "Georgia",
    49: "Germany",
    233: "Ghana",
    350: "Gibraltar",
    30: "Greece",
    299: "Greenland",
    1473: "Grenada",
    1671: "Guam",
    502: "Guatemala",
    224: "Guinea",
    245: "Guinea-Bissau",
    592: "Guyana",
    509: "Haiti",
    504: "Honduras",
    852: "Hong Kong",
    36: "Hungary",
    354: "Iceland",
    62: "Indonesia",
    98: "Iran",
    964: "Iraq",
    353: "Ireland",
    972: "Israel",
    39: "Italy",
    225: "Ivory Coast",
    1876: "Jamaica",
    81: "Japan",
    962: "Jordan",
    7: "Kazakhstan/Russia",
    254: "Kenya",
    686: "Kiribati",
    383: "Kosovo",
    850: "Korea",
    965: "Kuwait",
    996: "Kyrgyzstan",
    856: "Laos",
    371: "Latvia",
    961: "Lebanon",
    266: "Lesotho",
    231: "Liberia",
    218: "Libya",
    423: "Liechtenstein",
    370: "Lithuania",
    352: "Luxembourg",
    853: "Macau",
    389: "Macedonia",
    261: "Madagascar",
    265: "Malawi",
    60: "Malaysia",
    960: "Maldives",
    223: "Mali",
    356: "Malta",
    692: "Marshall Islands",
    222: "Mauritania",
    230: "Mauritius",
    262: "Reunion",
    52: "Mexico",
    691: "Micronesia",
    373: "Moldova",
    377: "Monaco",
    976: "Mongolia",
    382: "Montenegro",
    1664: "Montserrat",
    212: "Morocco",
    258: "Mozambique",
    95: "Myanmar",
    264: "Namibia",
    977: "Nepal",
    31: "Netherlands",
    687: "New Caledonia",
    64: "New Zealand",
    505: "Nicaragua",
    227: "Niger",
    234: "Nigeria",
    47: "Norway",
    968: "Oman",
    92: "Pakistan",
    680: "Palau",
    507: "Panama",
    675: "Papua New Guinea",
    595: "Paraguay",
    51: "Peru",
    63: "Philippines",
    48: "Poland",
    351: "Portugal",
    974: "Qatar",
    40: "Romania",
    250: "Rwanda",
    590: "Saint Martin",
    966: "Saudi Arabia",
    221: "Senegal",
    381: "Serbia",
    248: "Seychelles",
    232: "Sierra Leone",
    65: "Singapore",
    421: "Slovakia",
    386: "Slovenia",
    677: "Solomon Islands",
    27: "South Africa",
    82: "South Korea",
    94: "Sri Lanka",
    46: "Sweden",
    41: "Switzerland",
    963: "Syria",
    886: "Taiwan",
    255: "Tanzania",
    66: "Thailand",
    228: "Togo",
    676: "Tonga",
    1868: "Trinidad and Tobago",
    216: "Tunisia",
    90: "Turkey",
    993: "Turkmenistan",
    256: "Uganda",
    380: "Ukraine",
    971: "UAE",
    44: "UK",
    598: "Uruguay",
    998: "Uzbekistan",
    678: "Vanuatu",
    58: "Venezuela",
    84: "Vietnam",
    260: "Zambia",
    263: "Zimbabwe",
  };

  static final List<Map<String, dynamic>> countryCodesList = countryLengths.keys.map((code) {
    return <String, dynamic>{
      'code': code.toString(),
      'name': countryNames[code] ?? 'Unknown',
      'label': '+$code (${countryNames[code] ?? 'Unknown'})',
    };
  }).toList()
    // India first, then A–Z, as in the web's country-code dropdown.
    ..sort((a, b) {
      if (a['code'] == '91') return -1;
      if (b['code'] == '91') return 1;
      return a['name'].toString().compareTo(b['name'].toString());
    });
}

void showSharedCountryCodePicker(BuildContext context, String currentSelected, ValueChanged<String> onSelected) {
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) {
      String searchQuery = '';
      return StatefulBuilder(
        builder: (ctx, setSt) {
          final filtered = CountryCodesHelper.countryCodesList.where((c) {
            final name = c['name'].toString().toLowerCase();
            final code = c['code'].toString().toLowerCase();
            final q = searchQuery.toLowerCase().replaceAll('+', '').trim();
            return name.contains(q) || code.contains(q);
          }).toList();

          return Container(
            height: MediaQuery.of(ctx).size.height * 0.70,
            decoration: const BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
            ),
            padding: EdgeInsets.fromLTRB(20, 16, 20, 16 + MediaQuery.of(ctx).padding.bottom + MediaQuery.of(ctx).viewInsets.bottom),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 42,
                    height: 5,
                    decoration: BoxDecoration(color: AppColors.surface3, borderRadius: BorderRadius.circular(3)),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Select Country Code',
                      style: AppText.poppins(size: 17, weight: FontWeight.w800, color: AppColors.ink),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      icon: const Icon(Icons.close, color: AppColors.ink3),
                      splashRadius: 20,
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  onChanged: (val) {
                    setSt(() => searchQuery = val);
                  },
                  style: AppText.poppins(size: 14, weight: FontWeight.w600, color: AppColors.ink),
                  decoration: InputDecoration(
                    hintText: 'Search country or code...',
                    hintStyle: AppText.poppins(size: 14, weight: FontWeight.w500, color: AppColors.ink4),
                    prefixIcon: const Icon(Icons.search, color: AppColors.ink3),
                    filled: true,
                    fillColor: const Color(0xFFF5F6F8),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: Colors.transparent),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: AppColors.evaGreen, width: 1.5),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Expanded(
                  child: filtered.isEmpty
                      ? Center(
                          child: Text(
                            'No countries found',
                            style: AppText.poppins(size: 14, weight: FontWeight.w600, color: AppColors.ink4),
                          ),
                        )
                      : ListView.builder(
                          itemCount: filtered.length,
                          itemBuilder: (context, idx) {
                            final c = filtered[idx];
                            final code = c['code'].toString();
                            final isSel = code == currentSelected;
                            return Container(
                              margin: const EdgeInsets.only(bottom: 6),
                              decoration: BoxDecoration(
                                color: isSel ? AppColors.evaGreen50 : Colors.transparent,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: ListTile(
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                title: Text(
                                  c['label'].toString(),
                                  style: AppText.poppins(
                                    size: 14,
                                    weight: isSel ? FontWeight.w700 : FontWeight.w600,
                                    color: isSel ? AppColors.evaGreenDeep : AppColors.ink,
                                  ),
                                ),
                                trailing: isSel ? const Icon(Icons.check_circle_rounded, color: AppColors.evaGreenDeep) : null,
                                onTap: () {
                                  onSelected(code);
                                  Navigator.of(ctx).pop();
                                },
                              ),
                            );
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
