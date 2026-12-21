import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

// Skeleton placeholders shown while a screen loads, instead of a spinner:
// grey blocks in the shape of the content with a highlight sweeping across
// each block, like the web app's (Ant Design) skeletons.
//
// Pick the preset that matches the loaded layout:
// - [SkeletonList]   rows with an avatar and text lines (chats, contacts, leads)
// - [SkeletonCards]  stacked cards (appointments, tickets, orders)
// - [SkeletonTable]  a header and rows of cells (reports, logs)
// - [SkeletonStats]  a grid of number tiles (dashboards, summaries)
// - [SkeletonForm]   label + field pairs and a button (settings, edit forms)
// - [SkeletonDetail] a profile header and label/value rows (detail pages)
// - [SkeletonChat]   message bubbles (conversation)
//
// A preset can replace a spinner anywhere: it sizes to its content when the
// height is unbounded (inside a scroll view) and fills and clips when it's
// bounded (Expanded, SizedBox). To stack several, put them in one
// [SkeletonView] so they share one animation and one clip:
//   SkeletonView(children: [SkeletonStats(), SkeletonCards(count: 2)])

const _base = Color(0xFFE6EDE3); // the new UI's .sk shimmer
const _highlight = Color(0xFFF6FAF4);
const _widths = [0.62, 0.45, 0.7, 0.52, 0.58, 0.4, 0.66, 0.5];

/// One animation and one clip for any number of skeleton sections.
class SkeletonView extends StatefulWidget {
  final List<Widget> children;
  final EdgeInsetsGeometry padding;

  const SkeletonView({super.key, required this.children, this.padding = EdgeInsets.zero});

  @override
  State<SkeletonView> createState() => _SkeletonViewState();
}

class _SkeletonViewState extends State<SkeletonView> with SingleTickerProviderStateMixin {
  late final AnimationController _sweep = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Static blocks when the system asks for reduced motion.
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _sweep.stop();
      _sweep.value = 0;
    } else if (!_sweep.isAnimating) {
      _sweep.repeat();
    }
  }

  @override
  void dispose() {
    _sweep.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final body = Padding(
      padding: widget.padding,
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: widget.children),
    );
    return Semantics(
      label: 'Loading',
      child: ExcludeSemantics(
        child: _SkeletonScope(
          notifier: _sweep,
          child: LayoutBuilder(
            builder: (context, c) => c.hasBoundedHeight
                ? ClipRect(
                    child: OverflowBox(alignment: Alignment.topCenter, minHeight: 0, maxHeight: double.infinity, child: body),
                  )
                : body,
          ),
        ),
      ),
    );
  }
}

class _SkeletonScope extends InheritedNotifier<Animation<double>> {
  const _SkeletonScope({required Animation<double> super.notifier, required super.child});

  static Animation<double>? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_SkeletonScope>()?.notifier;
}

/// Presets wrap themselves in a [SkeletonView] unless they're already in one.
Widget _section(BuildContext context, EdgeInsetsGeometry padding, Widget content) {
  if (context.getInheritedWidgetOfExactType<_SkeletonScope>() != null) {
    return Padding(padding: padding, child: content);
  }
  return SkeletonView(padding: padding, children: [content]);
}

/// A single grey block. Sized by [width] / [height], or [widthFactor] of the
/// available width (needs a bounded width, e.g. inside Expanded).
class SkeletonBox extends StatelessWidget {
  final double? width;
  final double? widthFactor;
  final double height;
  final double radius;

  const SkeletonBox({super.key, this.width, this.widthFactor, this.height = 12, this.radius = 6});

  const SkeletonBox.circle(double size, {super.key})
      : width = size,
        widthFactor = null,
        height = size,
        radius = size / 2;

  @override
  Widget build(BuildContext context) {
    final sweep = _SkeletonScope.of(context);
    // The highlight band travels from left of the block to right of it.
    final x = -2 + 4 * Curves.easeInOut.transform(sweep?.value ?? 0);
    final box = Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        gradient: LinearGradient(
          begin: Alignment(x - 1, 0),
          end: Alignment(x + 1, 0),
          colors: const [_base, _highlight, _base],
          stops: const [0.35, 0.5, 0.65],
        ),
      ),
    );
    if (widthFactor == null) return box;
    return FractionallySizedBox(alignment: Alignment.centerLeft, widthFactor: widthFactor, child: box);
  }
}

BoxDecoration _card() => BoxDecoration(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: AppColors.line),
    );

/// List rows: avatar, a title and [lines] - 1 more text lines, and a small
/// trailing block (time, count, chip).
class SkeletonList extends StatelessWidget {
  final int itemCount;
  final bool avatar;
  final double avatarSize;
  final int lines;
  final bool trailing;
  final bool dividers;
  final EdgeInsetsGeometry padding;

  const SkeletonList({
    super.key,
    this.itemCount = 8,
    this.avatar = true,
    this.avatarSize = 44,
    this.lines = 2,
    this.trailing = true,
    this.dividers = true,
    this.padding = EdgeInsets.zero,
  });

  @override
  Widget build(BuildContext context) {
    return _section(
      context,
      padding,
      Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < itemCount; i++) ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: [
                  if (avatar) ...[SkeletonBox.circle(avatarSize), const SizedBox(width: 12)],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SkeletonBox(widthFactor: _widths[i % _widths.length], height: 14),
                        for (var l = 1; l < lines; l++) ...[
                          const SizedBox(height: 9),
                          SkeletonBox(widthFactor: l == 1 ? 0.85 : 0.6, height: 11),
                        ],
                      ],
                    ),
                  ),
                  if (trailing) ...[const SizedBox(width: 12), const SkeletonBox(width: 36, height: 10)],
                ],
              ),
            ),
            if (dividers && i < itemCount - 1)
              Divider(height: 1, color: AppColors.line, indent: avatar ? 16 + avatarSize + 12 : 16),
          ],
        ],
      ),
    );
  }
}

/// Stacked cards: an optional header (icon + title), [lines] text lines and
/// a row of chips.
class SkeletonCards extends StatelessWidget {
  final int count;
  final bool header;
  final int lines;
  final bool chips;
  final EdgeInsetsGeometry padding;

  const SkeletonCards({
    super.key,
    this.count = 4,
    this.header = true,
    this.lines = 2,
    this.chips = true,
    this.padding = const EdgeInsets.all(16),
  });

  @override
  Widget build(BuildContext context) {
    return _section(
      context,
      padding,
      Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < count; i++)
            Container(
              margin: EdgeInsets.only(bottom: i < count - 1 ? 12 : 0),
              padding: const EdgeInsets.all(16),
              decoration: _card(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (header) ...[
                    Row(
                      children: [
                        const SkeletonBox(width: 36, height: 36, radius: 10),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SkeletonBox(widthFactor: _widths[i % _widths.length], height: 14),
                              const SizedBox(height: 8),
                              const SkeletonBox(widthFactor: 0.35, height: 10),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                  ],
                  for (var l = 0; l < lines; l++) ...[
                    if (l > 0) const SizedBox(height: 9),
                    SkeletonBox(widthFactor: l.isEven ? 0.9 : 0.65, height: 11),
                  ],
                  if (chips) ...[
                    const SizedBox(height: 14),
                    const Row(children: [
                      SkeletonBox(width: 64, height: 22, radius: 11),
                      SizedBox(width: 8),
                      SkeletonBox(width: 80, height: 22, radius: 11),
                    ]),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// A table: a shaded header row and [rows] rows of [columns] cells.
class SkeletonTable extends StatelessWidget {
  final int rows;
  final int columns;
  final EdgeInsetsGeometry padding;

  const SkeletonTable({super.key, this.rows = 8, this.columns = 4, this.padding = const EdgeInsets.all(16)});

  Widget _row(int r, double height) => Row(
        children: [
          for (var c = 0; c < columns; c++) ...[
            if (c > 0) const SizedBox(width: 14),
            Expanded(child: SkeletonBox(widthFactor: r < 0 ? 0.7 : _widths[(r + c) % _widths.length] + 0.2, height: height)),
          ],
        ],
      );

  @override
  Widget build(BuildContext context) {
    return _section(
      context,
      padding,
      Container(
        decoration: _card(),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(color: AppColors.surface2, padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14), child: _row(-1, 12)),
            for (var r = 0; r < rows; r++) ...[
              if (r > 0) const Divider(height: 1, color: AppColors.line),
              Padding(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16), child: _row(r, 10)),
            ],
          ],
        ),
      ),
    );
  }
}

/// Number tiles in a grid: a small label and a big value each.
class SkeletonStats extends StatelessWidget {
  final int count;
  final int columns;
  final EdgeInsetsGeometry padding;

  const SkeletonStats({super.key, this.count = 4, this.columns = 2, this.padding = const EdgeInsets.all(16)});

  @override
  Widget build(BuildContext context) {
    final tiles = [
      for (var i = 0; i < count; i++)
        Container(
          padding: const EdgeInsets.all(14),
          decoration: _card(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SkeletonBox(widthFactor: _widths[i % _widths.length], height: 10),
              const SizedBox(height: 12),
              const SkeletonBox(widthFactor: 0.5, height: 20),
            ],
          ),
        ),
    ];
    return _section(
      context,
      padding,
      Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var r = 0; r < tiles.length; r += columns) ...[
            if (r > 0) const SizedBox(height: 12),
            Row(
              children: [
                for (var c = 0; c < columns; c++) ...[
                  if (c > 0) const SizedBox(width: 12),
                  Expanded(child: r + c < tiles.length ? tiles[r + c] : const SizedBox.shrink()),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// A form: [fields] label + input pairs and a button.
class SkeletonForm extends StatelessWidget {
  final int fields;
  final bool button;
  final EdgeInsetsGeometry padding;

  const SkeletonForm({super.key, this.fields = 5, this.button = true, this.padding = const EdgeInsets.all(16)});

  @override
  Widget build(BuildContext context) {
    return _section(
      context,
      padding,
      Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < fields; i++) ...[
            SkeletonBox(widthFactor: _widths[i % _widths.length] - 0.25, height: 11),
            const SizedBox(height: 8),
            const SkeletonBox(height: 46, radius: 12),
            const SizedBox(height: 18),
          ],
          if (button) const SkeletonBox(height: 48, radius: 12),
        ],
      ),
    );
  }
}

/// A detail page: a header card (avatar, name, subtitle) and label/value rows.
class SkeletonDetail extends StatelessWidget {
  final int rows;
  final bool avatar;
  final EdgeInsetsGeometry padding;

  const SkeletonDetail({super.key, this.rows = 6, this.avatar = true, this.padding = const EdgeInsets.all(16)});

  @override
  Widget build(BuildContext context) {
    return _section(
      context,
      padding,
      Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: _card(),
            child: Row(
              children: [
                if (avatar) ...[const SkeletonBox.circle(56), const SizedBox(width: 14)],
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SkeletonBox(widthFactor: 0.6, height: 16),
                      SizedBox(height: 10),
                      SkeletonBox(widthFactor: 0.4, height: 11),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            decoration: _card(),
            child: Column(
              children: [
                for (var i = 0; i < rows; i++) ...[
                  if (i > 0) const Divider(height: 1, color: AppColors.line),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    child: Row(
                      children: [
                        const Expanded(child: SkeletonBox(widthFactor: 0.55, height: 11)),
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: SkeletonBox(widthFactor: _widths[i % _widths.length], height: 12),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Chat message bubbles, alternating incoming (left) and outgoing (right).
class SkeletonChat extends StatelessWidget {
  final int count;
  final EdgeInsetsGeometry padding;

  const SkeletonChat({super.key, this.count = 8, this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 16)});

  @override
  Widget build(BuildContext context) {
    return _section(
      context,
      padding,
      Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < count; i++) ...[
            if (i > 0) const SizedBox(height: 10),
            Align(
              alignment: i % 3 == 1 ? Alignment.centerRight : Alignment.centerLeft,
              child: FractionallySizedBox(
                widthFactor: _widths[i % _widths.length],
                child: SkeletonBox(height: i % 4 == 2 ? 64 : 40, radius: 14),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
