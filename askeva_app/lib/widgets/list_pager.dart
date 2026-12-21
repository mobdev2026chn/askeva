import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import 'proto_ui.dart';

/// The page sizes the web's tables offer.
const kPagerPageSizes = [10, 20, 50, 100];

/// How many pages [total] items fill at [pageSize] a page (at least 1).
int pagerPageCount(int total, int pageSize) => total <= 0 ? 1 : (total + pageSize - 1) ~/ pageSize;

/// The items on [page] (1-based); an out-of-range page gives the last one.
List<T> pageSlice<T>(List<T> items, int page, int pageSize) {
  final p = page.clamp(1, pagerPageCount(items.length, pageSize));
  final start = (p - 1) * pageSize;
  return items.sublist(start, (start + pageSize).clamp(0, items.length));
}

/// The page buttons to show: every page up to 7, otherwise the first, the
/// last and the pages around [current], with null where pages are skipped
/// (shown as "…"), e.g. 1 … 4 5 6 … 12.
List<int?> pagerPages(int current, int pageCount) {
  if (pageCount <= 7) return [for (var p = 1; p <= pageCount; p++) p];
  final c = current.clamp(1, pageCount);
  var from = c - 1, to = c + 1;
  if (c <= 4) {
    from = 2;
    to = 5;
  } else if (c >= pageCount - 3) {
    from = pageCount - 4;
    to = pageCount - 1;
  }
  return [
    1,
    if (from > 2) null,
    for (var p = from; p <= to; p++) p,
    if (to < pageCount - 1) null,
    pageCount,
  ];
}

/// Page numbers and a page-size menu under a list, like the web's tables:
/// "Showing 1–10 of 43 appointments" with "10 / page", then ‹ 1 2 3 4 5 ›.
class ListPager extends StatelessWidget {
  final int total;
  final int page;
  final int pageSize;
  final ValueChanged<int> onPage;
  final ValueChanged<int> onPageSize;

  /// What the items are, for the "Showing…" line (e.g. "tickets").
  final String noun;

  const ListPager({
    super.key,
    required this.total,
    required this.page,
    required this.pageSize,
    required this.onPage,
    required this.onPageSize,
    this.noun = '',
  });

  @override
  Widget build(BuildContext context) {
    final pages = pagerPageCount(total, pageSize);
    final current = page.clamp(1, pages);
    final first = total == 0 ? 0 : (current - 1) * pageSize + 1;
    final last = (current * pageSize).clamp(0, total);

    Widget square({required Widget child, bool on = false, VoidCallback? onTap, String? tooltip}) {
      final box = GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Container(
          constraints: const BoxConstraints(minWidth: 32),
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: on ? AppColors.ink : Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: on ? AppColors.ink : AppColors.line),
          ),
          child: child,
        ),
      );
      return tooltip == null ? box : Tooltip(message: tooltip, child: box);
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 4, 2, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            Expanded(
              child: Text(
                'Showing $first–$last of $total${noun.isEmpty ? '' : ' $noun'}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: ProtoText.t3(),
              ),
            ),
            const SizedBox(width: 8),
            PopupMenuButton<int>(
              tooltip: 'Items per page',
              position: PopupMenuPosition.under,
              color: Colors.white,
              surfaceTintColor: Colors.transparent,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              onSelected: (n) {
                if (n != pageSize) onPageSize(n);
              },
              itemBuilder: (_) => [
                for (final n in kPagerPageSizes)
                  PopupMenuItem<int>(
                    value: n,
                    height: 44,
                    child: Row(children: [
                      Expanded(child: Text('$n / page', style: AppText.sans(size: 13.5, weight: FontWeight.w600, color: AppColors.ink))),
                      if (n == pageSize) const Icon(Icons.check_rounded, size: 16, color: AppColors.evaGreen),
                    ]),
                  ),
              ],
              child: Container(
                height: 30,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(999), border: Border.all(color: AppColors.line)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Text('$pageSize / page', style: AppText.sans(size: 12.5, weight: FontWeight.w600, color: AppColors.ink2)),
                  const SizedBox(width: 6),
                  const Icon(Icons.keyboard_arrow_down_rounded, size: 14, color: AppColors.ink2),
                ]),
              ),
            ),
          ]),
          const SizedBox(height: 10),
          Center(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  square(
                    tooltip: 'Previous page',
                    onTap: current > 1 ? () => onPage(current - 1) : null,
                    child: Icon(Icons.chevron_left_rounded, size: 18, color: current > 1 ? AppColors.ink2 : AppColors.ink4),
                  ),
                  for (final p in pagerPages(current, pages)) ...[
                    const SizedBox(width: 4),
                    if (p == null)
                      SizedBox(width: 20, child: Text('…', textAlign: TextAlign.center, style: AppText.sans(size: 13, weight: FontWeight.w700, color: AppColors.ink3)))
                    else
                      square(
                        on: p == current,
                        onTap: p == current ? null : () => onPage(p),
                        child: Text('$p', style: AppText.sans(size: 12, weight: FontWeight.w800, color: p == current ? Colors.white : AppColors.ink)),
                      ),
                  ],
                  const SizedBox(width: 4),
                  square(
                    tooltip: 'Next page',
                    onTap: current < pages ? () => onPage(current + 1) : null,
                    child: Icon(Icons.chevron_right_rounded, size: 18, color: current < pages ? AppColors.ink2 : AppColors.ink4),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
