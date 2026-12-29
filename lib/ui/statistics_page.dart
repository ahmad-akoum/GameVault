import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show listEquals;

import '../models/calendar_day.dart';
import '../models/game.dart';
import '../models/play_session.dart';
import '../services/recorded_statistics.dart';
import '../state/vault_controller.dart';
import 'activity_pages.dart';
import 'components.dart';
import 'responsive.dart';
import 'session_presentation.dart';
import 'statistics_calendar.dart';

class StatisticsPage extends StatefulWidget {
  const StatisticsPage({
    super.key,
    required this.controller,
    required this.onOpen,
  });
  final VaultController controller;
  final ValueChanged<VaultGame> onOpen;

  @override
  State<StatisticsPage> createState() => _StatisticsPageState();
}

class _StatisticsPageState extends State<StatisticsPage> {
  StatisticsPeriod period = StatisticsPeriod.last7;
  DayRange? custom;
  TrendUnit? preferredUnit;
  DateTime? selectedDay;
  int historyLimit = 40;
  int _pickerRevision = 0;
  int trendOffset = 0;

  List<(PlaySession, int, int, DateTime?, DateTime)>? _sessionState;
  RecordedStatistics? _recorded;
  // One lifetime summary and one active range per session snapshot.
  PeriodStatistics? _lifetime, _periodStats;
  (DateTime?, DateTime?)? _rangeKey;
  RecordedStatistics _index(List<PlaySession> sessions) {
    final snapshot = [
      for (final s in sessions)
        (s, s.seconds, s.activeSeconds, s.endedAt, s.lastObservedAt),
    ];
    if (!listEquals(snapshot, _sessionState)) {
      _sessionState = snapshot;
      _recorded = RecordedStatistics(sessions);
      _lifetime = _periodStats = null;
    }
    return _recorded!;
  }

  Future<void> _changePeriod(StatisticsPeriod? next) async {
    if (next == null) return;
    if (next == StatisticsPeriod.custom) {
      final now = DateTime.now();
      final saved = custom;
      final range = await showDateRangePicker(
        context: context,
        firstDate: DateTime(1900),
        lastDate: now,
        initialDateRange: saved == null
            ? null
            : DateTimeRange(
                start: _pickerDate(saved.first!),
                end: _pickerDate(saved.last!),
              ),
      );
      if (!mounted || range == null) return;
      custom = DayRange(range.start, range.end);
    }
    setState(() {
      period = next;
      selectedDay = null;
      historyLimit = 40;
      trendOffset = 0;
      preferredUnit = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final sessions = controller.tracker.sessions;
    final active = controller.settings.activityAdjusted;
    final now = DateTime.now();
    final today = calendarDay(now);
    final range = period.range(now, custom: custom);
    final index = _index(sessions);
    final key = (range.first, range.last);
    if (_rangeKey != key) {
      _rangeKey = key;
      _periodStats = null;
    }
    final lifetime = _lifetime ??= index.summarize(DayRange(null, null));
    final stats = range.all
        ? lifetime
        : (_periodStats ??= index.summarize(range));
    final selected = selectedDay;
    final dayStats = selected == null
        ? null
        : index.summarize(DayRange(selected, selected));
    final library = LibraryStatistics(controller.games, range);
    final currentGames = {
      for (final game in controller.games) game.appId: game,
    };
    final rank = stats
        .ranking(active)
        .where((g) => g.time.value(active) != 0)
        .toList();
    final todayTime = index.day(today);
    final dateTotals = stats.days.keys.toList()..sort();
    final end =
        range.last ??
        [
          today,
          if (dateTotals.isNotEmpty) dateTotals.last,
        ].reduce((a, b) => a.isAfter(b) ? a : b);
    final start =
        range.first ?? (dateTotals.isEmpty ? today : dateTotals.first);
    final span = end.difference(start).inDays;
    final unit =
        preferredUnit ??
        (span <= 13
            ? TrendUnit.day
            : span <= 95
            ? TrendUnit.week
            : span <= 731
            ? TrendUnit.month
            : TrendUnit.year);
    final best = stats.mostActiveDay(active);
    final durationLabel = active ? 'active time' : 'total runtime';
    final estimates = <int, int>{};
    final measured = {for (final g in lifetime.games) g.id: g.time};
    for (final game in controller.games) {
      if ((active ? controller.playtimeEstimate(game)?.combinedSeconds : null)
          case final value?) {
        estimates[game.appId] = value;
      }
    }
    int? adjustedLifetime = lifetime.time.active;
    if (adjustedLifetime != null) {
      for (final item in estimates.entries) {
        adjustedLifetime =
            adjustedLifetime! - (measured[item.key]?.active ?? 0) + item.value;
      }
    }
    final lifetimeGames =
        controller.games
            .where(
              (g) =>
                  estimates.containsKey(g.appId) ||
                  (measured[g.appId]?.value(active) ?? 0) > 0,
            )
            .toList()
          ..sort((a, b) {
            int score(VaultGame g) =>
                estimates[g.appId] ?? measured[g.appId]?.value(active) ?? 0;
            return score(b).compareTo(score(a));
          });
    final history = selected == null
        ? stats.sessions
        : range.contains(selected)
        ? dayStats!.sessions
        : <PeriodSession>[];
    final annual =
        period == StatisticsPeriod.thisYear ||
        period == StatisticsPeriod.previousYear;
    Widget heading(String title, String description) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 26),
        Text(title, style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 4),
        Text(description, style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 10),
      ],
    );
    final lifetimeSection = <Widget>[
      heading(
        'Lifetime and today',
        'Lifetime totals are separate from the selected dates.',
      ),
      _Panel(
        child: _Metrics([
          ('Lifetime recorded', _time(lifetime.time, active)),
          if (estimates.isNotEmpty)
            (
              'Lifetime estimate',
              adjustedLifetime == null
                  ? 'Unknown'
                  : sessionDuration(adjustedLifetime),
            ),
          ('Today · $durationLabel', _time(todayTime, active)),
          ('Currently running', '${sessions.where((s) => s.open).length}'),
        ]),
      ),
      if (estimates.isNotEmpty)
        const Text(
          'Lifetime estimates use accepted history and may include AFK time. Dated views use recorded sessions only.',
        ),
    ];
    final desktop = MediaQuery.sizeOf(context).width >= 1160;
    Widget block(List<Widget> widgets) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: widgets,
    );
    final trendPanel = block([
      heading(
        'Playtime trend',
        'Weeks start Monday. First and last buckets follow the selected dates.',
      ),
      _Panel(
        child: _Trend(
          key: const ValueKey('playtimeTrend'),
          unit: unit,
          offset: trendOffset,
          start: start,
          end: end,
          values: stats.days,
          active: active,
          onUnit: (u) => setState(() {
            preferredUnit = u;
            trendOffset = 0;
          }),
          onOffset: (n) => setState(() => trendOffset = n),
        ),
      ),
    ]);
    final rankingPanel = block([
      heading(
        'Most played in this period',
        'Recorded $durationLabel only. Removed profiles retain their recorded names.',
      ),
      if (rank.isEmpty) const Text('No ranked playtime in this period.'),
      if (rank.isNotEmpty)
        _Panel(
          child: _Bars(
            [
              for (final game in rank.take(10))
                (
                  label: currentGames[game.id]?.title ?? game.title,
                  seconds: game.time.value(active),
                  onTap: currentGames[game.id] == null
                      ? null
                      : () => widget.onOpen(currentGames[game.id]!),
                ),
            ],
            covers: [for (final entry in rank.take(10)) currentGames[entry.id]],
          ),
        ),
    ]);
    final calendarPanel = block([
      heading(
        'Activity calendar',
        'Browse saved activity by day. Calendar selection opens a day breakdown and can filter session history.',
      ),
      _Panel(
        child: StatisticsCalendar(
          recorded: index,
          active: active,
          today: today,
          selected: selected,
          onSelect: (day) => setState(() {
            selectedDay = day;
            historyLimit = 40;
          }),
        ),
      ),
    ]);
    final otherPanel = block([
      if (rank.any((g) => (g.time.value(active) ?? 0) > 0)) ...[
        heading(
          'Playtime distribution',
          'Share of confirmed ${durationLabel.toLowerCase()} by game.',
        ),
        _Panel(
          child: _Distribution(rank: rank, active: active, games: currentGames),
        ),
      ],
    ]);
    final breakdown = block([
      heading(
        'Session durations',
        'Closed sessions that started in this range. Uses full observed runtime. Running and zero-duration sessions are excluded.',
      ),
      _Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _Metrics([
              ('Average session', _duration(stats.averageSession)),
              ('Longest session', _duration(stats.longestSession)),
              ('Closed sessions', '${stats.closedDurations.length}'),
            ]),
            const SizedBox(height: 12),
            _Bars(_durationBands(stats.closedDurations), count: true),
          ],
        ),
      ),
    ]);
    final weekdays = block([
      heading(
        'Weekday activity',
        'Recorded $durationLabel by day of the week for this range.',
      ),
      _Panel(child: _Bars(_weekdays(stats.days, active))),
    ]);
    final completions = block([
      heading(
        'Completion dates',
        'Recorded dates for games in your current library. Historical dates left unknown are excluded.',
      ),
      _Panel(
        child: _Metrics([
          ('First completions in range', '${library.firstCompletions}'),
          ('First 100% completions in range', '${library.fullCompletions}'),
          ('Completed profiles with unknown dates', '${library.unknownDates}'),
        ]),
      ),
    ]);
    final summary = block([
      heading(
        'Library snapshot',
        'Current statuses across the library. These counts do not change with the date range.',
      ),
      _Panel(
        child: _Metrics([
          ('Library entries', '${library.total}'),
          (
            'Completion rate',
            library.completionRate == null
                ? '—'
                : '${(100 * library.completionRate!).toStringAsFixed(1)}%',
          ),
          for (final e in library.counts.entries) (e.key.label, '${e.value}'),
        ]),
      ),
    ]);
    final leaders = block([
      heading(
        'Lifetime top five',
        'Accepted estimates where available in active mode, with recorded time as the fallback.',
      ),
      if (lifetimeGames.isEmpty) const Text('No ranked lifetime playtime yet.'),
      for (final game in lifetimeGames.take(5))
        ListTile(
          contentPadding: EdgeInsets.zero,
          onTap: () => widget.onOpen(game),
          title: Text(game.title),
          subtitle: Text(
            estimates.containsKey(game.appId)
                ? 'Accepted lifetime estimate · ${sessionDuration(estimates[game.appId]!)}'
                : 'Recorded · ${_time(measured[game.appId]!, active)}',
          ),
        ),
    ]);
    return CustomScrollView(
      slivers: [
        SliverList.list(
          children: [
            PageHeading(
              'Statistics',
              'Recorded $durationLabel · Concurrent games count separately',
              action: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 430),
                child: Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SizedBox(
                      width: 220,
                      child: DropdownButtonFormField<StatisticsPeriod>(
                        key: ValueKey((period, _pickerRevision)),
                        isExpanded: true,
                        initialValue: period,
                        decoration: const InputDecoration(
                          labelText: 'Date range',
                        ),
                        items: [
                          for (final p in StatisticsPeriod.values)
                            DropdownMenuItem(value: p, child: Text(p.label)),
                        ],
                        onChanged: (next) async {
                          await _changePeriod(next);
                          // Recreate the form field if a custom picker was cancelled.
                          if (mounted && next != null && next != period) {
                            setState(() => _pickerRevision++);
                          }
                        },
                      ),
                    ),
                    if (custom != null && period == StatisticsPeriod.custom)
                      TextButton.icon(
                        onPressed: () => _changePeriod(StatisticsPeriod.custom),
                        icon: const Icon(Icons.edit_calendar),
                        label: Text(
                          '${calendarKey(range.first!)} – ${calendarKey(range.last!)}',
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            if (annual)
              heading(
                'Annual recap · ${start.year}',
                'Recorded history only. Use the monthly trend and period ranking below for the breakdown.',
              ),
            _Panel(
              child: _Metrics([
                ('Recorded $durationLabel', _time(stats.time, active)),
                (
                  'Recorded sessions',
                  '${stats.sessions.where((s) => s.time.total > 0).length}',
                ),
                ('Games played', '${stats.games.length}'),
                (
                  'Most-played game',
                  rank.isEmpty || rank.first.time.value(active) == null
                      ? '—'
                      : currentGames[rank.first.id]?.title ?? rank.first.title,
                ),
                (
                  active ? 'Most active day' : 'Most time recorded in a day',
                  best == null
                      ? '—'
                      : '${calendarKey(best.day)} · ${sessionDuration(best.seconds)}',
                ),
                ('First completions', '${library.firstCompletions}'),
              ]),
            ),
            if (stats.time.incompleteTotal ||
                (active && stats.time.active == null))
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text(
                  'This range has incomplete records. Charts show attributable time. Unallocated time was not assigned to dates.',
                ),
              ),

            if (!desktop) ...lifetimeSection,
            DesktopPair(left: trendPanel, right: rankingPanel),
            DesktopPair(left: calendarPanel, right: otherPanel),
            if (selected != null && dayStats != null)
              _Panel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SectionTitle(
                      'Day details · ${calendarKey(selected)}',
                      action: IconButton(
                        tooltip: 'Clear selected day',
                        onPressed: () => setState(() {
                          selectedDay = null;
                          historyLimit = 40;
                        }),
                        icon: const Icon(Icons.close),
                      ),
                    ),
                    Text(
                      'Total ${_time(dayStats.time, false)} · Active ${_time(dayStats.time, true)}',
                    ),
                    if (dayStats.sessions.isEmpty)
                      const Text('No sessions recorded on this day.'),
                    for (final entry in dayStats.ranking(active))
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          currentGames[entry.id]?.title ?? entry.title,
                        ),
                        subtitle: Text(
                          'Total ${_time(entry.time, false)} · Active ${_time(entry.time, true)}',
                        ),
                        onTap: currentGames[entry.id] == null
                            ? null
                            : () => widget.onOpen(currentGames[entry.id]!),
                      ),
                    ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      title: Text(
                        dayStats.sessions.length == 1
                            ? '1 session on this day'
                            : '${dayStats.sessions.length} sessions on this day',
                      ),
                      children: dayStats.sessions
                          .map(
                            (s) => _HistoryRow(
                              entry: s,
                              sliceLabel: 'On this day',
                            ),
                          )
                          .toList(),
                    ),
                  ],
                ),
              ),

            DesktopPair(ratio: 12, left: breakdown, right: weekdays),
            DesktopPair(ratio: 12, left: summary, right: completions),
            if (desktop)
              DesktopPair(
                ratio: 12,
                left: block(lifetimeSection),
                right: leaders,
              )
            else
              leaders,
            heading(
              'Session history',
              selected == null
                  ? 'Showing sessions in the selected period.'
                  : 'Filtered to ${calendarKey(selected)} and the selected period.',
            ),
            if (history.isEmpty)
              Text(
                selected != null && !range.contains(selected)
                    ? 'The selected day is outside this period. Clear the day or change the date range.'
                    : 'No sessions recorded for this selection.',
              ),
          ],
        ),
        SliverList.builder(
          itemCount: math.min(history.length, historyLimit),
          itemBuilder: (_, i) => _HistoryRow(
            entry: history[i],
            sliceLabel: selected != null
                ? 'On this day'
                : range.all
                ? null
                : 'In this range',
          ),
        ),
        if (history.length > historyLimit)
          SliverToBoxAdapter(
            child: Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => setState(() => historyLimit += 40),
                child: const Text('Show more sessions'),
              ),
            ),
          ),
        const SliverToBoxAdapter(child: SizedBox(height: 20)),
      ],
    );
  }
}

DateTime _pickerDate(DateTime d) => DateTime(d.year, d.month, d.day);
String _duration(int? n) => n == null ? '—' : sessionDuration(n);
String _time(RecordedTime time, bool active) {
  final n = time.value(active);
  if (n == null) return 'Unknown';
  return time.incompleteTotal
      ? '${sessionDuration(n)} recorded · incomplete'
      : sessionDuration(n);
}

class _HistoryRow extends StatelessWidget {
  const _HistoryRow({required this.entry, required this.sliceLabel});
  final PeriodSession entry;
  final String? sliceLabel;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (sliceLabel != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: Text(
            '$sliceLabel · Total ${_time(entry.time, false)} · Active ${_time(entry.time, true)}',
          ),
        ),
      SessionRow(session: entry.session),
    ],
  );
}

class _Panel extends StatelessWidget {
  const _Panel({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => VaultPanel(child: child);
}

class _Metrics extends StatelessWidget {
  const _Metrics(this.items);
  final List<(String, String)> items;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final width = bounds.maxWidth;
      final columns = width >= 1140 && items.length == 6
          ? 6
          : width >= 740 && items.length >= 4 && items.length != 6
          ? 4
          : width >= 480
          ? 3
          : width >= 224
          ? 2
          : 1;
      return Wrap(
        spacing: 12,
        runSpacing: 16,
        children: [
          for (final (label, value) in items)
            SizedBox(
              width: (width - 12 * (columns - 1)) / columns,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: Theme.of(context).textTheme.bodySmall),
                  const SizedBox(height: 4),
                  Text(
                    value,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontSize: width >= 1140
                          ? 22
                          : width > 670
                          ? 18
                          : 15,
                      letterSpacing: -.35,
                      fontWeight: FontWeight.w700,
                      color: label == items.first.$1
                          ? Theme.of(context).colorScheme.primary
                          : null,
                    ),
                  ),
                ],
              ),
            ),
        ],
      );
    },
  );
}

typedef _Bar = ({String label, int? seconds, VoidCallback? onTap});

class _Bars extends StatelessWidget {
  const _Bars(this.values, {this.count = false, this.covers});
  final List<VaultGame?>? covers;
  final List<_Bar> values;
  final bool count;
  @override
  Widget build(BuildContext context) {
    final peak = values.fold(
      1,
      (peak, bar) => math.max(peak, bar.seconds ?? 0),
    );
    final color = Theme.of(context).colorScheme.primary;
    return Column(
      children: [
        for (final (i, v) in values.indexed)
          InkWell(
            onTap: v.onTap,
            child: Tooltip(
              message: v.seconds == null
                  ? 'Unknown'
                  : count
                  ? '${v.seconds} sessions'
                  : sessionDuration(v.seconds!),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    if (covers?[i] case final game?) ...[
                      SizedBox(
                        width: 34,
                        height: 44,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(5),
                          child: GameArtwork(
                            path: game.coverPath,
                            title: game.title,
                            presentation: game.artwork?.coverDisplay,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                    ],
                    Expanded(
                      child: Column(
                        children: [
                          Row(
                            children: [
                              Expanded(child: Text(v.label)),
                              const SizedBox(width: 8),
                              Flexible(
                                fit: FlexFit.tight,
                                child: Align(
                                  alignment: Alignment.centerRight,
                                  child: Text(
                                    v.seconds == null
                                        ? 'Unknown'
                                        : count
                                        ? '${v.seconds}'
                                        : sessionDuration(v.seconds!),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          LinearProgressIndicator(
                            value: (v.seconds ?? 0) / peak,
                            color: color,
                            minHeight: 5,
                            borderRadius: BorderRadius.circular(6),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

List<_Bar> _weekdays(Map<DateTime, RecordedTime> days, bool active) {
  final totals = List.filled(7, const RecordedTime(0, 0));
  for (final e in days.entries) {
    totals[e.key.weekday - 1] += e.value;
  }
  const names = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];
  return [
    for (var i = 0; i < 7; i++)
      (label: names[i], seconds: totals[i].value(active), onTap: null),
  ];
}

List<_Bar> _durationBands(List<int> values) {
  final buckets = List.filled(4, 0);
  for (final seconds in values) {
    buckets[seconds < 900
        ? 0
        : seconds < 3600
        ? 1
        : seconds < 10800
        ? 2
        : 3]++;
  }
  const names = ['Under 15 min', '15–59 min', '1–3 hours', '3 hours or more'];
  return [
    for (var i = 0; i < 4; i++)
      (label: names[i], seconds: buckets[i], onTap: null),
  ];
}

class _Trend extends StatelessWidget {
  const _Trend({
    super.key,
    required this.unit,
    required this.offset,
    required this.start,
    required this.end,
    required this.values,
    required this.active,
    required this.onUnit,
    required this.onOffset,
  });
  final TrendUnit unit;
  final int offset;
  final DateTime start, end;
  final Map<DateTime, RecordedTime> values;
  final bool active;
  final ValueChanged<TrendUnit> onUnit;
  final ValueChanged<int> onOffset;

  @override
  Widget build(BuildContext context) {
    final totals = <DateTime, RecordedTime>{};
    for (final e in values.entries) {
      totals.update(
        unit.bucket(e.key),
        (t) => t + e.value,
        ifAbsent: () => e.value,
      );
    }
    final dates = <DateTime>[];
    for (var d = unit.bucket(start); !d.isAfter(end); d = unit.next(d)) {
      dates.add(d);
    }
    final stop = math.max(0, dates.length - offset);
    final from = math.max(0, stop - 12);
    final visible = dates.sublist(from, stop);
    final theme = Theme.of(context);
    final peak = visible.fold(
      1,
      (max, d) => math.max(max, totals[d]?.value(active) ?? 0),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 5,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final item in TrendUnit.values)
              ChoiceChip(
                label: Text(switch (item) {
                  TrendUnit.day => 'Daily',
                  TrendUnit.week => 'Weekly',
                  TrendUnit.month => 'Monthly',
                  TrendUnit.year => 'Yearly',
                }),
                selected: item == unit,
                onSelected: (_) => onUnit(item),
              ),
          ],
        ),
        if (dates.length > 12)
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              IconButton(
                tooltip: 'Earlier chart dates',
                onPressed: from > 0 ? () => onOffset(offset + 12) : null,
                icon: const Icon(Icons.chevron_left),
              ),
              Text(
                '${calendarKey(visible.first)} – ${calendarKey(visible.last)}',
              ),
              IconButton(
                tooltip: 'Later chart dates',
                onPressed: offset > 0 ? () => onOffset(offset - 12) : null,
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
        if (values.isEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text('No recorded playtime in this range.'),
          ),
        if (values.isNotEmpty &&
            !values.values.any((t) => (t.value(active) ?? 0) > 0))
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              active
                  ? 'No confirmed active playtime in this range.'
                  : 'No confirmed session time in this range.',
            ),
          ),
        if (visible.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 14),
            child: LayoutBuilder(
              builder: (context, bounds) {
                if (visible.length <= 2 ||
                    bounds.maxWidth < 440 ||
                    MediaQuery.textScalerOf(context).scale(12) > 17) {
                  return _Bars([
                    for (final d in visible)
                      (
                        label: _label(d),
                        seconds: (totals[d] ?? const RecordedTime(0, 0)).value(
                          active,
                        ),
                        onTap: null,
                      ),
                  ]);
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    for (final d in visible)
                      Expanded(
                        child: Tooltip(
                          message:
                              (totals[d] ?? const RecordedTime(0, 0)).value(
                                    active,
                                  ) ==
                                  null
                              ? 'Unknown'
                              : sessionDuration(
                                  (totals[d] ?? const RecordedTime(0, 0)).value(
                                    active,
                                  )!,
                                ),
                          child: Semantics(
                            label:
                                '${_label(d)} · ${_time(totals[d] ?? const RecordedTime(0, 0), active)}',
                            child: Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: (bounds.maxWidth * .005).clamp(
                                  3.0,
                                  10.0,
                                ),
                              ),
                              child: Column(
                                children: [
                                  if (bounds.maxWidth / visible.length >= 72)
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 6),
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text(
                                          _time(
                                            totals[d] ??
                                                const RecordedTime(0, 0),
                                            active,
                                          ),
                                          style: theme.textTheme.bodySmall,
                                        ),
                                      ),
                                    ),
                                  SizedBox(
                                    height: (bounds.maxWidth * .19).clamp(
                                      106.0,
                                      240.0,
                                    ),
                                    child: Align(
                                      alignment: Alignment.bottomCenter,
                                      child: FractionallySizedBox(
                                        widthFactor: .72,
                                        heightFactor: math.max(
                                          .035,
                                          (totals[d]?.value(active) ?? 0) /
                                              peak,
                                        ),
                                        child: DecoratedBox(
                                          decoration: BoxDecoration(
                                            color:
                                                totals[d]?.value(active) == null
                                                ? theme
                                                      .colorScheme
                                                      .outlineVariant
                                                : theme.colorScheme.primary,
                                            borderRadius: BorderRadius.circular(
                                              4,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 5),
                                  FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(_label(d), maxLines: 1),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
      ],
    );
  }

  String _label(DateTime day) => switch (unit) {
    TrendUnit.year => '${day.year}',
    TrendUnit.month => '${day.month}/${day.year.toString().substring(2)}',
    _ => '${day.month}/${day.day}',
  };
}

class _Distribution extends StatelessWidget {
  const _Distribution({
    required this.rank,
    required this.active,
    required this.games,
  });
  final List<RankedGame> rank;
  final bool active;
  final Map<int, VaultGame> games;
  @override
  Widget build(BuildContext context) {
    final known = rank.where((g) => (g.time.value(active) ?? 0) > 0).toList();
    final head = known.take(5);
    final total = known.fold(0, (t, g) => t + g.time.value(active)!);
    final other = known.skip(5).fold(0, (t, g) => t + g.time.value(active)!);
    final colors = Theme.of(context).colorScheme;
    final palette = [
      colors.primary,
      colors.tertiary,
      colors.secondary,
      colors.primary.withValues(alpha: .68),
      colors.tertiary.withValues(alpha: .68),
      colors.outline,
    ];
    final slices = [
      for (final g in head)
        (games[g.id]?.title ?? g.title, g.time.value(active)!),
      if (other > 0) ('Other games', other),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (total > 0)
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Row(
              children: [
                for (var i = 0; i < slices.length; i++)
                  Expanded(
                    flex: math.max(1, (slices[i].$2 / total * 10000).round()),
                    child: Tooltip(
                      message:
                          '${slices[i].$1} · ${sessionDuration(slices[i].$2)}',
                      child: ColoredBox(
                        color: palette[i],
                        child: const SizedBox(height: 12),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        const SizedBox(height: 10),
        Column(
          spacing: 10,
          children: [
            for (var i = 0; i < slices.length; i++)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.circle, size: 9, color: palette[i]),
                  const SizedBox(width: 6),
                  Expanded(child: Text(slices[i].$1)),
                  Text(
                    '${(slices[i].$2 / total * 100).toStringAsFixed(1)}%',
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                ],
              ),
          ],
        ),
      ],
    );
  }
}
