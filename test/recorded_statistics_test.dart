import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gamevault/models/calendar_day.dart';
import 'package:gamevault/models/game.dart';
import 'package:gamevault/models/play_session.dart';
import 'package:gamevault/services/local_store.dart';
import 'package:gamevault/services/recorded_statistics.dart';

VaultGame game(int id, {GameStatus status = GameStatus.backlog}) => VaultGame(
  appId: id,
  title: 'Fixture $id',
  installPath: '',
  libraryPath: '',
  status: status,
);

PlaySession session(
  String id,
  int game,
  Map<String, int> daily,
  Map<String, int> active, {
  DateTime? start,
  bool running = false,
  int? seconds,
  int? activeSeconds,
}) {
  start ??= DateTime(2024, 2, 28, 23, 55);
  return PlaySession(
    id: id,
    gameId: game,
    title: 'Recorded title $game',
    startedAt: start.toUtc(),
    lastObservedAt: start.add(const Duration(minutes: 30)).toUtc(),
    endedAt: running ? null : start.add(const Duration(minutes: 30)).toUtc(),
    reason: running ? null : 'Recovered after interruption',
    seconds: seconds ?? daily.values.fold(0, (a, b) => a + b),
    activeSeconds: activeSeconds ?? active.values.fold(0, (a, b) => a + b),
    daily: daily,
    activeDaily: active,
  );
}

void main() {
  test(
    'all date presets, leap day, inclusive bounds and invalid custom range',
    () {
      final now = DateTime(2024, 3, 1, 12);
      final expected = [
        ('2024-03-01', '2024-03-01'),
        ('2024-02-29', '2024-02-29'),
        ('2024-02-24', '2024-03-01'),
        ('2024-02-01', '2024-03-01'),
        ('2024-03-01', '2024-03-01'),
        ('2024-02-01', '2024-02-29'),
        ('2024-01-01', '2024-03-01'),
        ('2023-01-01', '2023-12-31'),
      ];
      for (var i = 0; i < expected.length; i++) {
        final range = StatisticsPeriod.values[i].range(now);
        expect((
          calendarKey(range.first!),
          calendarKey(range.last!),
        ), expected[i]);
        expect(range.contains(range.first!), isTrue);
        expect(range.contains(range.last!), isTrue);
      }
      expect(StatisticsPeriod.all.range(now).all, isTrue);
      final custom = DayRange(DateTime(2023, 12, 31), DateTime(2024, 1, 1));
      expect(StatisticsPeriod.custom.range(now, custom: custom), same(custom));
      expect(custom.contains(DateTime.utc(2023, 12, 30)), isFalse);
      expect(custom.contains(DateTime.utc(2024, 1, 2)), isFalse);
      expect(
        () => DayRange(DateTime(2024, 1, 2), DateTime(2024, 1, 1)),
        throwsArgumentError,
      );
      expect(() => parseCalendarDay('2023-02-29'), throwsFormatException);
      final january = StatisticsPeriod.previousMonth.range(
        DateTime(2024, 1, 1),
      );
      expect(calendarKey(january.first!), '2023-12-01');
      expect(calendarKey(january.last!), '2023-12-31');
    },
  );

  test(
    'period uses stored dates through midnight and counts concurrent game time',
    () {
      final a = session(
        'cross',
        55,
        {'2024-02-28': 300, '2024-02-29': 1500},
        {'2024-02-28': 200, '2024-02-29': 700},
      );
      final b = session(
        'overlap',
        9,
        {'2024-02-29': 900},
        {'2024-02-29': 500},
        start: DateTime(2024, 2, 29),
        running: true,
      );
      final zero = session('zero', 13, {}, {}, start: DateTime(2024, 2, 29));
      final index = RecordedStatistics([a, a, b, zero]);
      final period = index.summarize(
        DayRange(DateTime.utc(2024, 2, 28), DateTime.utc(2024, 2, 29)),
      );
      expect(period.time.total, 2700);
      expect(period.time.active, 1400);
      expect(period.sessions.where((s) => s.time.total > 0), hasLength(2));
      expect(period.games, hasLength(2));
      expect(period.averageSession, 1800);
      expect(period.longestSession, 1800);
      expect(period.ranking(false).first.title, 'Recorded title 55');
      expect(period.mostActiveDay(true)?.day, DateTime.utc(2024, 2, 29));
      final day = DateTime.utc(2024, 2, 29);
      final slice = index.summarize(DayRange(day, day));
      expect(slice.sessions, hasLength(3));
      expect(
        slice.sessions.firstWhere((s) => s.session.id == 'cross').time.total,
        1500,
      );
      expect(slice.longestSession, isNull);
      expect(index.day(day).active, 1200);
    },
  );

  test(
    'saved dates are preserved across offset and daylight-saving boundaries',
    () {
      final spring = session(
        'spring',
        1,
        {'2024-03-09': 44, '2024-03-10': 75},
        {'2024-03-09': 4, '2024-03-10': 30},
        start: DateTime.parse('2024-03-10T01:59:30-05:00'),
      );
      final fall = session(
        'fall',
        1,
        {'2024-11-03': 121},
        {'2024-11-03': 40},
        start: DateTime.parse('2024-11-03T01:59:30-04:00'),
      );
      final index = RecordedStatistics([spring, fall]);
      expect(index.day(DateTime.utc(2024, 3, 9)).total, 44);
      expect(index.day(DateTime.utc(2024, 3, 10)).total, 75);
      expect(index.day(DateTime.utc(2024, 11, 3)).total, 121);
      final week = TrendUnit.week.bucket(DateTime.utc(2024, 3, 10));
      expect(TrendUnit.week.next(week), DateTime.utc(2024, 3, 11));
    },
  );

  test('unallocated or unknown data does not poison an unrelated period', () {
    final older = session(
      'old',
      1,
      {},
      {},
      seconds: 180,
      start: DateTime(2021, 3, 1),
    );
    final partial = session(
      'partial',
      1,
      {'2024-02-28': 25},
      {},
      activeSeconds: 10,
    );
    final valid = session('valid', 2, {'2024-02-29': 180}, {'2024-02-29': 90});
    final index = RecordedStatistics([older, partial, valid]);
    final today = DateTime.utc(2024, 2, 29);
    expect(index.day(today).active, 90);
    expect(index.summarize(DayRange(today, today)).time.active, 90);
    expect(index.day(DateTime.utc(2024, 2, 28)).active, isNull);
    expect(index.day(DateTime.utc(2021, 3, 1)).incompleteTotal, isTrue);
    final all = index.summarize(DayRange(null, null));
    expect(all.time.total, 385);
    expect(all.time.active, isNull);
  });

  test(
    'completion transitions, explicit edits, rates and unknown legacy dates',
    () {
      final d1 = DateTime.utc(2024, 2, 28), d2 = DateTime.utc(2024, 2, 29);
      final a = game(1)
          .withStatus(GameStatus.completed, d1)
          .withStatus(GameStatus.playing, d2)
          .withStatus(GameStatus.completionist, d2);
      expect(a.firstCompletionDay, d1);
      expect(a.firstFullCompletionDay, d2);
      expect(
        a.withStatus(GameStatus.completionist, DateTime.utc(2025)),
        same(a),
      );
      final b = game(2).withStatus(GameStatus.completionist, d2);
      expect(b.firstCompletionDay, d2);
      expect(b.firstFullCompletionDay, d2);
      final c = game(3, status: GameStatus.completed);
      expect(c.firstCompletionDay, isNull);
      final upgraded = c.withStatus(GameStatus.completionist, d2);
      expect(upgraded.firstCompletionDay, isNull);
      expect(upgraded.firstFullCompletionDay, d2);
      final edited = a.withCompletionDates(null, d2);
      expect(edited.firstCompletionDay, isNull);
      expect(edited.firstFullCompletionDay, d2);
      expect(() => a.withCompletionDates(d2, d1), throwsArgumentError);
      final lib = LibraryStatistics([
        a,
        b,
        c,
        game(4),
        game(5, status: GameStatus.dropped),
      ], DayRange(d2, d2));
      expect(lib.completionRate, .6);
      expect(lib.firstCompletions, 1);
      expect(lib.fullCompletions, 2);
      expect(lib.unknownDates, 1);
      expect(lib.counts[GameStatus.dropped], 1);
    },
  );

  test(
    'v2 stays v2 until a date is saved. Original is verified and v3 stays v3',
    () async {
      final dir = await Directory.systemTemp.createTemp('gv-completion-');
      addTearDown(() => dir.delete(recursive: true));
      final store = LocalStore(dir);
      await store.save([
        game(1, status: GameStatus.completed),
      ], const VaultSettings());
      final old = await store.file.readAsString();
      expect(jsonDecode(old)['version'], 2);
      final read = (await store.load()).games.single;
      expect(read.status, GameStatus.completed);
      expect(read.firstCompletionDay, isNull);
      final first = DateTime.utc(2020, 1, 1);
      await store.save([
        read.withCompletionDates(first, null),
      ], const VaultSettings());
      expect(await store.preCompletionBackup.readAsString(), old);
      expect(jsonDecode(await store.file.readAsString())['version'], 3);
      final loaded = (await LocalStore(dir).load()).games.single;
      expect(loaded.firstCompletionDay, first);
      await store.save([
        loaded.withCompletionDates(null, null),
      ], const VaultSettings());
      expect(jsonDecode(await store.file.readAsString())['version'], 3);
      expect(await store.preCompletionBackup.readAsString(), old);
    },
  );

  test(
    'interrupted pre-migration backup leaves v2 primary untouched',
    () async {
      final dir = await Directory.systemTemp.createTemp(
        'gv-completion-failure-',
      );
      addTearDown(() => dir.delete(recursive: true));
      final stable = LocalStore(dir);
      await stable.save([game(1)], const VaultSettings());
      final before = await stable.file.readAsString();
      final failing = LocalStore(
        dir,
        replace: (file, path) async {
          if (path.endsWith('.pre-v3-backup')) {
            throw const FileSystemException('Injected');
          }
          return file.rename(path);
        },
      );
      await expectLater(
        failing.save([
          game(1).withCompletionDates(DateTime.utc(2024), null),
        ], const VaultSettings()),
        throwsA(isA<StorageFailure>()),
      );
      expect(await stable.file.readAsString(), before);
      expect(await stable.preCompletionBackup.exists(), isFalse);
    },
  );

  test(
    'migration retry preserves the updated v2 source and the first recovery copy',
    () async {
      final dir = await Directory.systemTemp.createTemp('gv-completion-retry-');
      addTearDown(() => dir.delete(recursive: true));
      final store = LocalStore(dir);
      await store.save([game(1)], const VaultSettings());
      final original = await store.file.readAsString();
      final interrupted = LocalStore(
        dir,
        replace: (file, path) {
          if (path == store.file.path) {
            throw const FileSystemException(
              'Injected primary replacement failure',
            );
          }
          return file.rename(path);
        },
      );
      await expectLater(
        interrupted.save([
          game(1).withCompletionDates(DateTime.utc(2023), null),
        ], const VaultSettings()),
        throwsA(isA<StorageFailure>()),
      );
      await store.save([game(1), game(2)], const VaultSettings());
      final newerV2 = await store.file.readAsString();
      await store.save([
        game(1).withCompletionDates(DateTime.utc(2023), null),
        game(2),
      ], const VaultSettings());
      final copies = await dir
          .list()
          .where((f) => f.path.startsWith(store.preCompletionBackup.path))
          .cast<File>()
          .toList();
      expect(copies, hasLength(2));
      expect(await store.preCompletionBackup.readAsString(), original);
      expect(
        await copies
            .singleWhere((f) => f.path != store.preCompletionBackup.path)
            .readAsString(),
        newerV2,
      );
      expect((await store.load()).games, hasLength(2));
    },
  );

  test(
    'large multi-year fixture reconciles daily and annual sums without mutation',
    () {
      final start = DateTime.utc(2020);
      final items = List.generate(4200, (i) {
        final day = start.add(Duration(days: i ~/ 2));
        return session(
          'record-$i',
          i % 80,
          {calendarKey(day): 120},
          {calendarKey(day): 100},
          start: day,
        );
      });
      final stats = RecordedStatistics(items);
      expect(stats.days.length, 2100);
      final annual = stats.summarize(
        DayRange(DateTime.utc(2024), DateTime.utc(2024, 12, 31)),
      );
      expect(annual.sessions, hasLength(732));
      expect(annual.time.total, 732 * 120);
      expect(annual.time.active, 732 * 100);
      expect(annual.games, hasLength(80));
    },
  );
}
