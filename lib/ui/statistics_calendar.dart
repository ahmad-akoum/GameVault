import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/calendar_day.dart';
import '../services/recorded_statistics.dart';
import 'session_presentation.dart';

class StatisticsCalendar extends StatefulWidget {
  const StatisticsCalendar({
    super.key,
    required this.recorded,
    required this.active,
    required this.today,
    required this.selected,
    required this.onSelect,
  });
  final RecordedStatistics recorded;
  final bool active;
  final DateTime today;
  final DateTime? selected;
  final ValueChanged<DateTime> onSelect;

  @override
  State<StatisticsCalendar> createState() => _StatisticsCalendarState();
}

class _StatisticsCalendarState extends State<StatisticsCalendar>
    with AutomaticKeepAliveClientMixin {
  // Keep the one calendar alive across sliver eviction. Recreating hundreds
  // of interactive day cells on the reverse scroll also lost the viewed month.
  @override
  bool get wantKeepAlive => true;
  late DateTime _month = DateTime.utc(widget.today.year, widget.today.month);
  bool _singleMonth = false;
  DateTime? _cursor;
  final _focus = FocusNode(debugLabel: 'Gaming calendar dates');

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _navigate(DateTime value) => setState(() {
    _month = value;
    _cursor = null;
  });

  void _select(DateTime day) {
    setState(() {
      _cursor = day;
      _month = DateTime.utc(day.year, day.month);
    });
    _focus.requestFocus();
    widget.onSelect(day);
  }

  KeyEventResult _handleKey(KeyEvent event, bool monthView) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final source = _cursor ?? _month;
    if (event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.space) {
      _select(source);
      return KeyEventResult.handled;
    }
    final delta = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => monthView ? -1 : -7,
      LogicalKeyboardKey.arrowRight => monthView ? 1 : 7,
      LogicalKeyboardKey.arrowUp => monthView ? -7 : -1,
      LogicalKeyboardKey.arrowDown => monthView ? 7 : 1,
      _ => null,
    };
    if (delta == null) return KeyEventResult.ignored;
    final next = source.add(Duration(days: delta));
    if (next.year >= 1900 && !next.isAfter(widget.today)) _select(next);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return _calendar(context);
  }

  Widget _calendar(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final compact = bounds.maxWidth < 610;
      final monthView = compact || _singleMonth;
      final scheme = Theme.of(context).colorScheme;
      Color color(int? n) {
        if (n == null) return scheme.outlineVariant;
        if (n == 0) return scheme.surfaceContainerHighest;
        final strength = switch (n) {
          < 1800 => .29,
          < 3600 => .49,
          < 7200 => .72,
          _ => 1.0,
        };
        return Color.lerp(
          scheme.surfaceContainerHighest,
          scheme.primary,
          strength,
        )!;
      }

      final previous = DateTime.utc(
        _month.year - (monthView ? 0 : 1),
        _month.month - (monthView ? 1 : 0),
      );
      final next = DateTime.utc(
        _month.year + (monthView ? 0 : 1),
        _month.month + (monthView ? 1 : 0),
      );
      final monthIndex = DateTime.utc(_month.year, _month.month);
      final yearDates = _dates(
        DateTime.utc(_month.year),
        DateTime.utc(_month.year + 1),
      );
      final monthDates = _dates(
        monthIndex,
        DateTime.utc(_month.year, _month.month + 1),
      );
      final label = monthView
          ? MaterialLocalizations.of(context).formatMonthYear(monthIndex)
          : '${_month.year}';
      Widget cell(DateTime? day, double size, {required bool number}) {
        if (day == null || day.isAfter(widget.today)) {
          return SizedBox.square(dimension: size);
        }
        final t = widget.recorded.day(day);
        final n = widget.active
            ? t.active
            : t.incompleteTotal
            ? null
            : t.total;
        final description =
            '${calendarKey(day)} · ${n == null
                ? 'Incomplete activity'
                : n == 0
                ? 'No recorded playtime'
                : sessionDuration(n)}';
        final chosen = widget.selected == day;
        final focused = _focus.hasFocus && (_cursor ?? _month) == day;
        final background = color(n);
        return Semantics(
          label: description,
          selected: chosen,
          button: true,
          onTap: () => _select(day),
          child: ExcludeSemantics(
            child: Tooltip(
              message: description,
              excludeFromSemantics: true,
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _select(day),
                  child: SizedBox.square(
                    dimension: size,
                    child: Container(
                      margin: EdgeInsets.all(number ? 2 : 1),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(3),
                        color: background,
                        border: chosen || focused
                            ? Border.all(color: scheme.onSurface, width: 2)
                            : null,
                      ),
                      child: number
                          ? Text(
                              '${day.day}',
                              style: TextStyle(
                                color:
                                    ThemeData.estimateBrightnessForColor(
                                          background,
                                        ) ==
                                        Brightness.dark
                                    ? Colors.white
                                    : Colors.black,
                              ),
                            )
                          : null,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      }

      Widget legend(int? n, String text) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            height: 12,
            width: 12,
            decoration: BoxDecoration(
              color: color(n),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 5),
          Text(text),
        ],
      );

      final yearOffset = yearDates.first.weekday - 1;
      final weeks = ((yearOffset + yearDates.length) / 7).ceil();
      final size = (bounds.maxWidth / weeks).floorToDouble().clamp(0.0, 20.0);
      final monthSize = math.min(48.0, bounds.maxWidth / 7);
      const weekdays = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 7,
            runSpacing: 5,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              IconButton(
                tooltip: monthView
                    ? 'Previous calendar month'
                    : 'Previous calendar year',
                onPressed: previous.year < 1900
                    ? null
                    : () => _navigate(previous),
                icon: const Icon(Icons.chevron_left),
              ),
              Text(label, style: Theme.of(context).textTheme.titleMedium),
              IconButton(
                tooltip: monthView
                    ? 'Next calendar month'
                    : 'Next calendar year',
                onPressed:
                    next.year > widget.today.year ||
                        monthView && next.isAfter(widget.today)
                    ? null
                    : () => _navigate(next),
                icon: const Icon(Icons.chevron_right),
              ),
              if (!compact)
                TextButton(
                  onPressed: () => setState(() => _singleMonth = !_singleMonth),
                  child: Text(monthView ? 'Year view' : 'Month view'),
                ),
            ],
          ),
          const SizedBox(height: 9),
          Focus(
            focusNode: _focus,
            onFocusChange: (_) {
              if (mounted) setState(() {});
            },
            onKeyEvent: (_, event) => _handleKey(event, monthView),
            child: Semantics(
              label: 'Gaming calendar. Use arrow keys to select dates.',
              child: monthView
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            for (final day in weekdays)
                              SizedBox(
                                width: monthSize,
                                child: Center(child: Text(day)),
                              ),
                          ],
                        ),
                        for (
                          var i = 0;
                          i < monthDates.first.weekday - 1 + monthDates.length;
                          i += 7
                        )
                          Row(
                            children: [
                              for (var j = 0; j < 7; j++)
                                cell(
                                  _at(
                                    monthDates,
                                    i + j - (monthDates.first.weekday - 1),
                                  ),
                                  monthSize,
                                  number: true,
                                ),
                            ],
                          ),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: size * weeks,
                          height: 20,
                          child: Stack(
                            children: [
                              for (var m = 1; m <= 12; m++)
                                Positioned(
                                  left:
                                      size *
                                      ((yearOffset +
                                              DateTime.utc(_month.year, m)
                                                  .difference(yearDates.first)
                                                  .inDays) ~/
                                          7),
                                  child: Text(
                                    _monthNames[m - 1],
                                    maxLines: 1,
                                    style: const TextStyle(fontSize: 10),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        Row(
                          children: [
                            for (var i = 0; i < weeks; i++)
                              Column(
                                children: [
                                  for (var j = 0; j < 7; j++)
                                    cell(
                                      _at(yearDates, i * 7 + j - yearOffset),
                                      size,
                                      number: false,
                                    ),
                                ],
                              ),
                          ],
                        ),
                      ],
                    ),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 6,
            children: [
              legend(0, 'None'),
              legend(1, '<30m'),
              legend(1800, '30–59m'),
              legend(3600, '1–2h'),
              legend(7200, '2h+'),
              legend(null, 'Incomplete'),
            ],
          ),
        ],
      );
    },
  );
}

List<DateTime> _dates(DateTime from, DateTime until) => List.generate(
  until.difference(from).inDays,
  (i) => from.add(Duration(days: i)),
);
DateTime? _at(List<DateTime> days, int i) =>
    i < 0 || i >= days.length ? null : days[i];

const _monthNames = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];
