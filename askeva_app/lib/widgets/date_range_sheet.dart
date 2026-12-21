
import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import 'proto_ui.dart' show ProtoButton;

const _monthNames = [
  'January', 'February', 'March', 'April', 'May', 'June',
  'July', 'August', 'September', 'October', 'November', 'December',
];
const _monthAbbr = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

/// AskEva-styled date-range picker bottom sheet: Start/End pills, a month grid
/// with ‹ › navigation, and Clear / Apply. Returns the chosen [DateTimeRange]
/// (or null if cancelled/cleared). Days outside [firstDate]..[lastDate] are
/// disabled.
Future<DateTimeRange?> showAppDateRangePicker(
  BuildContext context, {
  DateTimeRange? initialRange,
  required DateTime firstDate,
  required DateTime lastDate,
  VoidCallback? onClear,
}) {
  return showModalBottomSheet<DateTimeRange>(
    context: context,
    isScrollControlled: true,
    barrierColor: const Color(0x7309180E),
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _DateRangeSheet(initialRange: initialRange, firstDate: firstDate, lastDate: lastDate, onClear: onClear),
  );
}

class _DateRangeSheet extends StatefulWidget {
  final DateTimeRange? initialRange;
  final DateTime firstDate, lastDate;

  /// When set, Clear closes the sheet and calls this (the caller goes back
  /// to its default range); otherwise Clear only empties the picked dates.
  final VoidCallback? onClear;
  const _DateRangeSheet({this.initialRange, required this.firstDate, required this.lastDate, this.onClear});
  @override
  State<_DateRangeSheet> createState() => _DateRangeSheetState();
}

class _DateRangeSheetState extends State<_DateRangeSheet> {
  DateTime? _start, _end;
  late DateTime _month; // first day of the visible month

  @override
  void initState() {
    super.initState();
    _start = widget.initialRange?.start;
    _end = widget.initialRange?.end;
    final now = DateTime.now();
    DateTime refMonth = DateTime(now.year, now.month);
    if (_start != null) {
      refMonth = DateTime(_start!.year, _start!.month);
    }
    final firstMonth = DateTime(widget.firstDate.year, widget.firstDate.month);
    final lastMonth = DateTime(widget.lastDate.year, widget.lastDate.month);
    if (refMonth.isBefore(firstMonth)) refMonth = firstMonth;
    if (refMonth.isAfter(lastMonth)) refMonth = lastMonth;

    _month = refMonth;
  }

  static DateTime _d(DateTime x) => DateTime(x.year, x.month, x.day);
  static bool _same(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

  bool _disabled(DateTime day) => day.isBefore(_d(widget.firstDate)) || day.isAfter(_d(widget.lastDate));

  void _tapDay(DateTime day) {
    if (_disabled(day)) return;
    setState(() {
      if (_start == null || _end != null) {
        _start = day;
        _end = null;
      } else if (day.isBefore(_start!)) {
        _end = _start;
        _start = day;
      } else {
        _end = day;
      }
    });
  }

  bool _inRange(DateTime day) {
    if (_start == null || _end == null) return false;
    return !day.isBefore(_d(_start!)) && !day.isAfter(_d(_end!));
  }

  bool get _canPrev => _month.isAfter(DateTime(widget.firstDate.year, widget.firstDate.month));
  bool get _canNext => _month.isBefore(DateTime(widget.lastDate.year, widget.lastDate.month));

  String? _pill(DateTime? d) => d == null ? null : '${d.day} ${_monthAbbr[d.month - 1]} ${d.year}';

  @override
  Widget build(BuildContext context) {
    final startActive = _start == null || _end != null;
    // The prototype's `dateRangeSheet()`: a bottom sheet with Start / End
    // pills, the month with ‹ › squares, the day grid and Clear / Apply.
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.90,
      ),
      child: Container(
        decoration: const BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
          boxShadow: [BoxShadow(color: Color(0x3309180E), blurRadius: 40, offset: Offset(0, -12))],
        ),
        padding: EdgeInsets.only(bottom: MediaQuery.of(context).padding.bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 10),
            // `.grab`
            Center(
              child: Container(
                width: 40,
                height: 5,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(colors: [Color(0xFFC9D2C6), Color(0xFFB5E08A), Color(0xFFC9D2C6)]),
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
            // Header (`.bs-head`)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
              child: Row(
                children: [
                  Expanded(child: Text('Select date range', style: AppText.display(size: 20, weight: FontWeight.w700, letterSpacing: -0.4))),
                  _square(Icons.close_rounded, () => Navigator.of(context).pop()),
                ],
              ),
            ),
            // Start / End pills
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
              child: Row(
                children: [
                  Expanded(child: _rangePill(_pill(_start) ?? 'Start date', active: startActive, set: _start != null)),
                  const Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Icon(Icons.chevron_right_rounded, size: 17, color: AppColors.ink3)),
                  Expanded(child: _rangePill(_pill(_end) ?? 'End date', active: !startActive, set: _end != null)),
                ],
              ),
            ),
            // Month navigation
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _navBtn(Icons.arrow_back_rounded, _canPrev ? () => setState(() => _month = DateTime(_month.year, _month.month - 1)) : null),
                  Text('${_monthNames[_month.month - 1]} ${_month.year}', style: AppText.display(size: 16, weight: FontWeight.w700)),
                  _navBtn(Icons.chevron_right_rounded, _canNext ? () => setState(() => _month = DateTime(_month.year, _month.month + 1)) : null),
                ],
              ),
            ),
            const SizedBox(height: 10),
            // Weekday header (`.dw`)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  for (final d in const ['Su', 'Mo', 'Tu', 'We', 'Th', 'Fr', 'Sa'])
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Center(child: Text(d, style: AppText.sans(size: 11, weight: FontWeight.w800, color: AppColors.ink3))),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            // Day grid — scrollable so 6-row months don't overflow
            Flexible(
              child: SingleChildScrollView(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: _grid(),
                ),
              ),
            ),
            const SizedBox(height: 14),
            // Clear / Apply
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              child: Row(
                children: [
                  Expanded(
                    child: ProtoButton.soft(
                      'Clear',
                      block: true,
                      onTap: widget.onClear != null
                          ? () {
                              Navigator.of(context).pop();
                              widget.onClear!();
                            }
                          : () => setState(() {
                                _start = null;
                                _end = null;
                              }),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: ProtoButton(
                      'Apply',
                      block: true,
                      onTap: _start == null ? null : () => Navigator.of(context).pop(DateTimeRange(start: _d(_start!), end: _d(_end ?? _start!))),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );

  }

  /// `.drpill`: outlined pill; green-tinted while it's the one being picked.
  Widget _rangePill(String text, {required bool active, required bool set}) {
    return Container(
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: active ? const Color(0xFFF5FBEE) : Colors.white,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: active ? AppColors.evaGreenDeep : AppColors.line, width: 1.5),
      ),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: AppText.sans(size: 12.5, weight: FontWeight.w800, color: active ? AppColors.evaGreenDark : AppColors.ink2),
      ),
    );
  }

  /// `.xbtn`: 40px white square with a hairline; faded when disabled.
  Widget _square(IconData icon, VoidCallback? onTap) {
    return Opacity(
      opacity: onTap == null ? 0.35 : 1,
      child: Material(
        color: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: const BorderSide(color: AppColors.line)),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: SizedBox(width: 40, height: 40, child: Icon(icon, size: 18, color: AppColors.ink2)),
        ),
      ),
    );
  }

  Widget _navBtn(IconData icon, VoidCallback? onTap) => _square(icon, onTap);

  Widget _grid() {
    final daysInMonth = DateTime(_month.year, _month.month + 1, 0).day;
    // Leading blanks so day 1 lands under its weekday (Sunday-first columns).
    final leading = DateTime(_month.year, _month.month, 1).weekday % 7; // Sun=0
    final cells = <Widget>[];
    for (var i = 0; i < leading; i++) {
      cells.add(const SizedBox.shrink());
    }
    for (var day = 1; day <= daysInMonth; day++) {
      cells.add(_dayCell(DateTime(_month.year, _month.month, day)));
    }
    // `.dgrid`: 7 columns, 40px rows, 4px gaps.
    return LayoutBuilder(builder: (context, box) {
      final cell = (box.maxWidth - 6 * 4) / 7;
      return GridView.count(
        crossAxisCount: 7,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        mainAxisSpacing: 4,
        crossAxisSpacing: 4,
        childAspectRatio: cell / 40,
        children: cells,
      );
    });
  }

  /// `.dcell`: round day; ends solid green, days between tinted.
  Widget _dayCell(DateTime day) {
    final isEnd = _start != null && _same(day, _start!) || (_end != null && _same(day, _end!));
    final inRange = _inRange(day) && !isEnd;
    final disabled = _disabled(day);
    Color? bg;
    Color fg = AppColors.ink;
    if (disabled) {
      fg = const Color(0xFFC9C4B5);
    } else if (isEnd) {
      bg = AppColors.evaGreenDeep;
      fg = Colors.white;
    } else if (inRange) {
      bg = AppColors.evaGreen50;
      fg = AppColors.ink;
    }
    final ShapeBorder shape = inRange ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)) : const CircleBorder();
    return Material(
      color: bg ?? Colors.transparent,
      shape: shape,
      child: InkWell(
        customBorder: shape,
        onTap: disabled ? null : () => _tapDay(day),
        child: Center(
          child: Text('${day.day}', style: AppText.sans(size: 13, weight: FontWeight.w700, color: fg)),
        ),
      ),
    );
  }
}
