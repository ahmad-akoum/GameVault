import '../models/calendar_day.dart';
import '../models/game.dart';
import '../models/play_session.dart';

enum StatisticsPeriod {
  today('Today'),
  yesterday('Yesterday'),
  last7('Last 7 days'),
  last30('Last 30 days'),
  thisMonth('This month'),
  previousMonth('Previous month'),
  thisYear('This year'),
  previousYear('Previous year'),
  all('All time'),
  custom('Custom date range');

  const StatisticsPeriod(this.label);
  final String label;

  DayRange range(DateTime localNow, {DayRange? custom}) {
    final day = calendarDay(localNow);
    final y = day.year, m = day.month, d = day.day;
    return switch (this) {
      today => DayRange(day, day),
      yesterday => DayRange(
        DateTime.utc(y, m, d - 1),
        DateTime.utc(y, m, d - 1),
      ),
      last7 => DayRange(DateTime.utc(y, m, d - 6), day),
      last30 => DayRange(DateTime.utc(y, m, d - 29), day),
      thisMonth => DayRange(DateTime.utc(y, m), day),
      previousMonth => DayRange(DateTime.utc(y, m - 1), DateTime.utc(y, m, 0)),
      thisYear => DayRange(DateTime.utc(y), day),
      previousYear => DayRange(DateTime.utc(y - 1), DateTime.utc(y, 1, 0)),
      all => DayRange(null, null),
      StatisticsPeriod.custom =>
        custom ?? (throw ArgumentError('Select both dates.')),
    };
  }
}

class DayRange {
  DayRange(DateTime? first, DateTime? last)
    : first = first == null ? null : calendarDay(first),
      last = last == null ? null : calendarDay(last) {
    if (this.first != null &&
        this.last != null &&
        this.last!.isBefore(this.first!)) {
      throw ArgumentError('End date must be on or after the start date.');
    }
  }
  final DateTime? first, last;
  bool get all => first == null && last == null;
  bool contains(DateTime day) =>
      (first == null || !day.isBefore(first!)) &&
      (last == null || !day.isAfter(last!));
  bool intersects(DateTime start, DateTime end) =>
      (last == null || !start.isAfter(last!)) &&
      (first == null || !end.isBefore(first!));
}

enum TrendUnit {
  day,
  week,
  month,
  year;

  DateTime bucket(DateTime day) => switch (this) {
    TrendUnit.day => day,
    TrendUnit.week => day.subtract(Duration(days: day.weekday - 1)),
    TrendUnit.month => DateTime.utc(day.year, day.month),
    TrendUnit.year => DateTime.utc(day.year),
  };
  DateTime next(DateTime day) => switch (this) {
    TrendUnit.day => day.add(const Duration(days: 1)),
    TrendUnit.week => day.add(const Duration(days: 7)),
    TrendUnit.month => DateTime.utc(day.year, day.month + 1),
    TrendUnit.year => DateTime.utc(day.year + 1),
  };
}

class RecordedTime {
  const RecordedTime(this.total, this.active, {this.incompleteTotal = false});
  final int total;
  final int? active;
  final bool incompleteTotal;

  RecordedTime operator +(RecordedTime other) => RecordedTime(
    total + other.total,
    active == null || other.active == null ? null : active! + other.active!,
    incompleteTotal: incompleteTotal || other.incompleteTotal,
  );

  int? value(bool activeMode) => activeMode ? active : total;
}

class PeriodSession {
  const PeriodSession(this.session, this.time);
  final PlaySession session;
  final RecordedTime time;
}

class RankedGame {
  const RankedGame(this.id, this.title, this.time);
  final int id;
  final String title;
  final RecordedTime time;
}

class LibraryStatistics {
  LibraryStatistics(Iterable<VaultGame> games, DayRange range) {
    for (final game in games) {
      counts.update(game.status, (count) => count + 1);
      if (game.firstCompletionDay case final day?) {
        if (range.contains(day)) firstCompletions++;
      }
      if (game.firstFullCompletionDay case final day?) {
        if (range.contains(day)) fullCompletions++;
      }
      if (game.status == GameStatus.completed &&
              game.firstCompletionDay == null ||
          game.status == GameStatus.completionist &&
              (game.firstCompletionDay == null ||
                  game.firstFullCompletionDay == null)) {
        unknownDates++;
      }
    }
  }
  final counts = {for (final status in GameStatus.values) status: 0};
  int firstCompletions = 0, fullCompletions = 0, unknownDates = 0;
  int get total => counts.values.fold(0, (a, b) => a + b);
  double? get completionRate => total == 0
      ? null
      : (counts[GameStatus.completed]! + counts[GameStatus.completionist]!) /
            total;
}

class PeriodStatistics {
  PeriodStatistics({
    required this.time,
    required this.days,
    required this.games,
    required this.sessions,
    required this.closedDurations,
  });
  final RecordedTime time;
  final Map<DateTime, RecordedTime> days;
  final List<RankedGame> games;
  final List<PeriodSession> sessions;
  final List<int> closedDurations;

  List<RankedGame> ranking(bool active) => [...games]
    ..sort((a, b) {
      final byTime = (b.time.value(active) ?? -1).compareTo(
        a.time.value(active) ?? -1,
      );
      return byTime == 0 ? a.title.compareTo(b.title) : byTime;
    });
  ({DateTime day, int seconds})? mostActiveDay(bool active) {
    ({DateTime day, int seconds})? best;
    for (final entry in days.entries) {
      final seconds = entry.value.value(active);
      if (seconds != null && seconds > (best?.seconds ?? 0)) {
        best = (day: entry.key, seconds: seconds);
      }
    }
    return best;
  }

  int? get averageSession => closedDurations.isEmpty
      ? null
      : (closedDurations.fold(0, (a, b) => a + b) / closedDurations.length)
            .round();
  int? get longestSession => closedDurations.isEmpty
      ? null
      : closedDurations.reduce((a, b) => a > b ? a : b);
}

/// Statistics over observed session allocations only. Steam estimates never
/// enter this index. Each session ID counts once per period.
class RecordedStatistics {
  RecordedStatistics(Iterable<PlaySession> sessions)
    : _sessions =
          {for (final s in sessions) s.id: _IndexedSession(s)}.values.toList()
            ..sort(
              (a, b) => b.session.startedAt.compareTo(a.session.startedAt),
            ) {
    for (final indexed in _sessions) {
      for (final entry in indexed.days.entries) {
        _add(days, entry.key, entry.value);
        _byDay.putIfAbsent(entry.key, () => []).add(indexed);
      }
      if (indexed.session.seconds == 0) {
        final start = calendarDay(indexed.session.startedAt.toLocal());
        _byDay.putIfAbsent(start, () => []).add(indexed);
      }
      if (!indexed.totalAllocated) _undated.add(indexed);
    }
  }
  final List<_IndexedSession> _sessions;
  final _undated = <_IndexedSession>[];
  final _byDay = <DateTime, List<_IndexedSession>>{};
  final days = <DateTime, RecordedTime>{};

  RecordedTime day(DateTime date) {
    final key = calendarDay(date);
    final value = days[key] ?? const RecordedTime(0, 0);
    return _undated.any((record) => record.mayOverlap(DayRange(key, key)))
        ? value + const RecordedTime(0, null, incompleteTotal: true)
        : value;
  }

  PeriodStatistics summarize(DayRange range) {
    final selectedDays = <DateTime, RecordedTime>{};
    var time = const RecordedTime(0, 0);
    final records = <PeriodSession>[];
    final closed = <int>[];
    final games = <int, RankedGame>{};
    final oneDay = range.first != null && range.first == range.last;
    final candidates = oneDay && _undated.isEmpty
        ? (_byDay[range.first] ?? const <_IndexedSession>[])
        : _sessions;
    for (final entry in candidates) {
      final session = entry.session;
      var subtotal = const RecordedTime(0, 0);
      for (final part in entry.days.entries) {
        if (!range.contains(part.key)) continue;
        subtotal += part.value;
        _add(selectedDays, part.key, part.value);
      }
      final possiblyMissing = !entry.totalAllocated && entry.mayOverlap(range);
      if (range.all) {
        subtotal = RecordedTime(
          session.seconds < 0 ? 0 : session.seconds,
          entry.activeAllocated ? session.activeSeconds : null,
          incompleteTotal: session.seconds < 0,
        );
      } else if (possiblyMissing) {
        subtotal += const RecordedTime(0, null, incompleteTotal: true);
      }
      if (!session.open &&
          session.seconds > 0 &&
          range.contains(calendarDay(session.startedAt.toLocal()))) {
        closed.add(session.seconds);
      }
      time += subtotal;
      if (subtotal.total > 0 ||
          possiblyMissing ||
          (range.all && session.seconds == 0) ||
          (session.seconds == 0 &&
              range.contains(calendarDay(session.startedAt.toLocal())))) {
        records.add(PeriodSession(session, subtotal));
      }
      if (subtotal.total <= 0) continue;
      final prior = games[session.gameId];
      games[session.gameId] = RankedGame(
        session.gameId,
        prior?.title ?? session.title,
        (prior?.time ?? const RecordedTime(0, 0)) + subtotal,
      );
    }
    return PeriodStatistics(
      time: time,
      days: selectedDays,
      games: games.values.toList(),
      sessions: records,
      closedDurations: closed,
    );
  }

  static void _add<K>(Map<K, RecordedTime> map, K key, RecordedTime value) =>
      map.update(key, (previous) => previous + value, ifAbsent: () => value);
}

class _IndexedSession {
  _IndexedSession(this.session) {
    var total = 0, active = 0;
    var validTotal = true, validActive = true;
    final parsed = <DateTime, int>{};
    for (final e in session.daily.entries) {
      try {
        final date = parseCalendarDay(e.key);
        if (e.value < 0) {
          validTotal = false;
        } else if (e.value > 0) {
          parsed[date] = e.value;
          total += e.value;
        }
      } on FormatException {
        validTotal = false;
      }
    }
    for (final e in session.activeDaily.entries) {
      if (e.value < 0 || e.value > (session.daily[e.key] ?? 0)) {
        validActive = false;
      }
      active += e.value;
    }
    totalAllocated = validTotal && total == session.seconds;
    activeAllocated =
        totalAllocated && validActive && active == session.activeSeconds;
    for (final e in parsed.entries) {
      days[e.key] = RecordedTime(
        e.value,
        activeAllocated ? session.activeDaily[calendarKey(e.key)] ?? 0 : null,
      );
    }
  }
  final PlaySession session;
  final days = <DateTime, RecordedTime>{};
  late final bool totalAllocated, activeAllocated;
  bool mayOverlap(DayRange range) {
    final start = calendarDay(session.startedAt.toLocal());
    final end = calendarDay(session.lastObservedAt.toLocal());
    return range.intersects(start, end.isBefore(start) ? start : end);
  }
}
