import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../models/game.dart';
import '../models/game_rating.dart';
import '../services/rating_providers.dart';

class RatingSlot {
  const RatingSlot(this.rating, this.checkedAt, {this.issue});
  final GameRating? rating;
  final DateTime? checkedAt;
  final RatingIssue? issue;

  Map<String, Object?> toJson() => {
    'rating': rating?.toJson(),
    'checkedAt': checkedAt?.toIso8601String(),
  };

  factory RatingSlot.fromJson(Map<String, dynamic> data, RatingKind kind) {
    final stored = data['rating'];
    final rating = stored == null
        ? null
        : GameRating.fromJson(stored as Map<String, dynamic>);
    if (rating != null && rating.kind != kind) {
      throw const FormatException('Unexpected rating kind');
    }
    return RatingSlot(
      rating,
      DateTime.tryParse(data['checkedAt'] as String? ?? ''),
    );
  }
}

class RatingRefreshSummary {
  const RatingRefreshSummary({
    this.checked = 0,
    this.updated = 0,
    this.unavailable = 0,
    this.failed = 0,
    this.skipped = 0,
  });
  final int checked, updated, unavailable, failed, skipped;

  RatingRefreshSummary operator +(RatingRefreshSummary other) =>
      RatingRefreshSummary(
        checked: checked + other.checked,
        updated: updated + other.updated,
        unavailable: unavailable + other.unavailable,
        failed: failed + other.failed,
        skipped: skipped + other.skipped,
      );

  String message({bool individual = false}) => [
    if (individual)
      failed > 0 ? 'Refresh completed with errors' : 'Ratings checked'
    else
      '$checked games checked',
    '$updated ratings updated',
    if (unavailable > 0) '$unavailable unavailable',
    if (failed > 0) '$failed failed ${failed == 1 ? 'check' : 'checks'}',
    if (skipped > 0) '$skipped skipped',
  ].join(' · ');
}

class RatingsController extends ChangeNotifier {
  RatingsController(
    Directory directory,
    this.providers, {
    this.freshness = const Duration(days: 1),
    this.retention = const Duration(days: 30),
    DateTime Function()? now,
  }) : _file = File(p.join(directory.path, 'ratings_cache.json')),
       _now = now ?? DateTime.now;

  final File _file;
  final DateTime Function() _now;
  final RatingProviders providers;
  final Duration freshness, retention;
  static const _retryDelay = Duration(minutes: 5);
  final _data = <int, Map<RatingKind, RatingSlot>>{};
  final _attempts = <int, DateTime>{};
  final _jobs = <int, Future<RatingRefreshSummary>>{};
  final _individualSummaries = <int, RatingRefreshSummary>{};
  Future<void> _tail = Future.value();
  Future<void>? _loading, _library, _close;
  bool _closed = false;
  bool _cacheWritable = true;
  bool get cacheFailed => !_cacheWritable;
  bool get configured => providers.criticConfigured || providers.igdb != null;
  bool get refreshingLibrary => _library != null;
  bool get refreshingGame => _jobs.isNotEmpty;
  int libraryTotal = 0, libraryCompleted = 0;
  RatingRefreshSummary? librarySummary;
  RatingRefreshSummary? gameSummary(VaultGame game) =>
      _individualSummaries[RatingTarget.fromGame(game)?.steamId];

  bool enabled(RatingKind kind) => switch (kind) {
    RatingKind.pcCritic => providers.criticConfigured,
    RatingKind.community => providers.igdb != null,
  };

  bool loading(VaultGame game) =>
      _jobs.containsKey(RatingTarget.fromGame(game)?.steamId);

  RatingSlot? slot(VaultGame game, RatingKind kind) =>
      _data[RatingTarget.fromGame(game)?.steamId]?[kind];

  GameRating? rating(VaultGame game, RatingKind kind) {
    final value = slot(game, kind)?.rating;
    return value != null && _now().difference(value.fetchedAt) <= retention
        ? value
        : null;
  }

  bool stale(GameRating value) =>
      _now().difference(value.fetchedAt) >= freshness;

  Future<void> load() => _loading ??= _load();
  Future<void> _load() async {
    try {
      if (!await _file.exists()) return;
      if (await _file.length() > 2 * 1024 * 1024) {
        throw const FormatException('Rating cache too large');
      }
      final json =
          jsonDecode(await _file.readAsString()) as Map<String, dynamic>;
      final version = json['version'];
      if (version != 1 && version != 2) {
        throw const FormatException('Unknown cache version');
      }
      final entries = json['games'] as Map<String, dynamic>;
      final loaded = <int, Map<RatingKind, RatingSlot>>{};
      for (final entry in entries.entries) {
        final id = int.parse(entry.key);
        final slots = entry.value as Map<String, dynamic>;
        loaded[id] = {
          for (final kind in RatingKind.values)
            if (slots[kind.name] case final Map<String, dynamic> data
                when version == 2 ||
                    kind != RatingKind.pcCritic ||
                    data['rating'] != null)
              kind: RatingSlot.fromJson(data, kind),
        };
      }
      _data.addAll(loaded);
    } catch (_) {
      _cacheWritable = false;
    } finally {
      _changed();
    }
  }

  Future<void> _save() async {
    if (!_cacheWritable) return;
    try {
      final json = jsonEncode({
        'version': 2,
        'games': _data.map(
          (id, values) => MapEntry('$id', {
            for (final entry in values.entries)
              if (entry.value.checkedAt case final DateTime checked
                  when _now().difference(checked) <= retention)
                entry.key.name: entry.value.toJson(),
          }),
        )..removeWhere((_, value) => value.isEmpty),
      });
      final staging = File('${_file.path}.pending');
      await _file.parent.create(recursive: true);
      await staging.writeAsString(json, flush: true);
      await staging.rename(_file.path);
    } catch (_) {
      _cacheWritable = false;
    }
  }

  bool _due(RatingSlot? previous) =>
      previous?.checkedAt == null ||
      previous?.issue != null ||
      _now().difference(previous!.checkedAt!) >= freshness;

  Future<RatingRefreshSummary> refresh(VaultGame game, {bool force = false}) =>
      _refresh(game, force: force, individual: force);

  Future<RatingRefreshSummary> _refresh(
    VaultGame game, {
    required bool force,
    bool individual = false,
  }) {
    final target = RatingTarget.fromGame(game);
    if (_closed || !configured || target == null) {
      return Future.value(const RatingRefreshSummary(skipped: 1));
    }
    final pending = _jobs[target.steamId];
    if (pending != null) return pending;
    if (individual && refreshingLibrary) {
      return Future.value(const RatingRefreshSummary(skipped: 1));
    }
    _individualSummaries.remove(target.steamId);
    return _jobs[target.steamId] = _queue(target, force, individual);
  }

  Future<RatingRefreshSummary> _queue(
    RatingTarget target,
    bool force,
    bool individual,
  ) {
    final job = _tail
        .then((_) async {
          await load();
          if (_closed) return const RatingRefreshSummary(skipped: 1);
          final lastAttempt = _attempts[target.steamId];
          if (!force &&
              lastAttempt != null &&
              _now().difference(lastAttempt) < _retryDelay) {
            return const RatingRefreshSummary(skipped: 1);
          }
          final slots = _data.putIfAbsent(target.steamId, () => {});
          final kinds = RatingKind.values
              .where((kind) => enabled(kind) && (force || _due(slots[kind])))
              .toList();
          if (kinds.isEmpty) return const RatingRefreshSummary(skipped: 1);
          _attempts[target.steamId] = _now();
          var changed = false;
          var updated = 0, unavailable = 0, failed = 0;
          for (final kind in kinds) {
            if (_closed) break;
            final previous = slots[kind];
            try {
              final result = kind == RatingKind.pcCritic
                  ? await providers.critic(target, previous: previous?.rating)
                  : await providers.igdb!(target);
              slots[kind] = RatingSlot(result, _now().toUtc());
              changed = true;
              if (result == null) {
                unavailable++;
              } else if (previous?.rating case final GameRating cached) {
                if (result.score != cached.score ||
                    result.votes != cached.votes ||
                    result.source != cached.source ||
                    result.provider != cached.provider ||
                    result.gameIdentity != cached.gameIdentity) {
                  updated++;
                }
              } else {
                updated++;
              }
            } on RatingFailure catch (e) {
              failed++;
              slots[kind] = RatingSlot(
                previous?.rating,
                previous?.checkedAt,
                issue: e.issue,
              );
            } catch (_) {
              failed++;
              slots[kind] = RatingSlot(
                previous?.rating,
                previous?.checkedAt,
                issue: RatingIssue.badResponse,
              );
            }
          }
          if (changed) await _save();
          final summary = RatingRefreshSummary(
            checked: failed == 0 ? 1 : 0,
            updated: updated,
            unavailable: unavailable,
            failed: failed,
          );
          if (individual && !_closed) {
            _individualSummaries[target.steamId] = summary;
          }
          return summary;
        })
        .whenComplete(() {
          _jobs.remove(target.steamId);
          _changed();
        });
    _tail = job.then<void>((_) {});
    scheduleMicrotask(_changed);
    return job;
  }

  Future<void> refreshLibrary(Iterable<VaultGame> games, {bool force = false}) {
    if (!configured || _closed) return Future.value();
    if (_library case final Future<void> current) return current;
    final snapshot = List<VaultGame>.of(games);
    final initialJobs = Map.of(_jobs);
    libraryTotal = snapshot.length;
    libraryCompleted = 0;
    librarySummary = null;
    return _library = _refreshLibrary(snapshot, force, initialJobs)
        .whenComplete(() {
          _library = null;
          _changed();
        });
  }

  Future<void> _refreshLibrary(
    List<VaultGame> games,
    bool force,
    Map<int, Future<RatingRefreshSummary>> initialJobs,
  ) async {
    scheduleMicrotask(_changed);
    var summary = const RatingRefreshSummary();
    final seen = <int>{};
    for (final game in games) {
      if (_closed) break;
      final id = RatingTarget.fromGame(game)?.steamId;
      summary += id == null || !seen.add(id)
          ? const RatingRefreshSummary(skipped: 1)
          : await (initialJobs[id] ?? _refresh(game, force: force));
      libraryCompleted++;
      _changed();
    }
    if (force && !_closed) librarySummary = summary;
  }

  void _changed() {
    if (!_closed) notifyListeners();
  }

  Future<void> close() => _close ??= _seal();
  Future<void> _seal() async {
    _closed = true;
    providers.close?.call();
    await _library;
    await _tail;
    await _loading;
  }
}
