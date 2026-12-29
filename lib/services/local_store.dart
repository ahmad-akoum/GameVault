import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import '../models/game.dart';
import '../models/completion.dart';
import '../models/play_session.dart';

class StorageFailure implements Exception {
  const StorageFailure(this.message);
  final String message;
}

class VaultSnapshot {
  const VaultSnapshot(
    this.games,
    this.settings, {
    this.recovered = false,
    this.sessions = const [],
    this.completion = const CompletionLibrary(),
    this.scores = const CompletionLibrary(),
  });
  final List<VaultGame> games;
  final VaultSettings settings;
  final bool recovered;
  final List<dynamic> sessions;
  final CompletionLibrary completion, scores;
}

/// Small, versioned local document. Serialized writes, flushed staging file,
/// and previous-good backup keep interrupted saves recoverable on Windows.
class LocalStore {
  LocalStore(this.directory, {Future<File> Function(File, String)? replace})
    : _replace = replace ?? ((staged, path) => staged.rename(path));
  static const _currentVersion = 5;
  final Directory directory;
  final Future<File> Function(File, String) _replace;
  Future<void> _tail = Future.value();
  RandomAccessFile? _lock;
  File get file => File(p.join(directory.path, 'vault.json'));
  File get backup => File('${file.path}.bak');
  File get preCompletionBackup => File('${file.path}.pre-v3-backup');
  Directory get artwork => Directory(p.join(directory.path, 'artwork'));
  Future<void> acquireLock() async {
    await directory.create(recursive: true);
    _lock = await File(
      p.join(directory.path, 'vault.lock'),
    ).open(mode: FileMode.append);
    try {
      await _lock!.lock(FileLock.exclusive);
    } catch (_) {
      await _lock!.close();
      _lock = null;
      throw const StorageFailure(
        'GameVault is already open, or its data folder is not writable.',
      );
    }
  }

  Future<void> close() async {
    await _tail;
    await _lock?.unlock();
    await _lock?.close();
    _lock = null;
  }

  Future<VaultSnapshot> load() async {
    await directory.create(recursive: true);
    for (final source in [file, backup]) {
      if (!await source.exists()) {
        continue;
      }
      try {
        return _snapshot(
          _decode(await source.readAsBytes()),
          recovered: source.path == backup.path,
        );
      } on StorageFailure {
        rethrow;
      } catch (e) {
        stderr.writeln('Storage read failed (${source.path}): $e');
      }
    }
    if (await file.exists() || await backup.exists()) {
      throw const StorageFailure(
        'Your library file could not be read. It has been preserved. Restore vault.json from a backup before continuing.',
      );
    }
    return const VaultSnapshot([], VaultSettings());
  }

  /// Strictly validate a single document without creating files or falling back.
  VaultSnapshot validateDocument(List<int> bytes) => _snapshot(_decode(bytes));

  static Map<String, dynamic> _decode(List<int> bytes) {
    final j = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    final version = j['version'];
    if (version is num && version > _currentVersion) {
      throw const StorageFailure(
        'This vault was saved by a newer version of GameVault. Open it with that version or later. Your files were preserved.',
      );
    }
    if (version != 1 &&
        version != 2 &&
        version != 3 &&
        version != 4 &&
        version != _currentVersion) {
      throw const FormatException('Unsupported storage version');
    }
    return j;
  }

  VaultSnapshot _snapshot(Map<String, dynamic> j, {bool recovered = false}) {
    final games = (j['games'] as List).map((e) {
      final data = Map<String, dynamic>.from(e);
      for (final key in ['coverPath', 'heroPath']) {
        final path = data[key];
        if (path is String) {
          data[key] = p.isAbsolute(path) ? path : p.join(directory.path, path);
        }
      }
      _artworkPaths(
        data,
        (path) => p.isAbsolute(path) ? path : p.join(directory.path, path),
      );
      return VaultGame.fromJson(data);
    }).toList();
    if (games.any(
      (g) =>
          g.firstCompletionDay != null &&
          g.firstFullCompletionDay != null &&
          g.firstFullCompletionDay!.isBefore(g.firstCompletionDay!),
    )) {
      throw const FormatException('Invalid completion date order');
    }
    if (games.map((g) => g.appId).toSet().length != games.length) {
      throw const FormatException('Duplicate IDs');
    }
    final sessions = List<dynamic>.from(j['sessions'] ?? []);
    for (final item in sessions) {
      PlaySession.fromJson(Map<String, dynamic>.from(item));
    }
    if (sessions.map((s) => s['id']).toSet().length != sessions.length) {
      throw const FormatException('Duplicate sessions');
    }
    final completion = (j['version'] as int) >= 4
        ? CompletionLibrary.fromJson(j['completion'] as Map<String, dynamic>)
        : const CompletionLibrary();
    final scores = j['version'] == 5
        ? CompletionLibrary.fromJson(j['gameScores'] as Map<String, dynamic>)
        : const CompletionLibrary();
    if ([
      ...completion.links.keys,
      ...scores.links.keys,
    ].any((id) => !games.any((g) => g.appId == id))) {
      throw const FormatException('Unknown game in completion links');
    }
    return VaultSnapshot(
      games,
      VaultSettings.fromJson(Map<String, dynamic>.from(j['settings'])),
      recovered: recovered,
      sessions: sessions,
      completion: completion,
      scores: scores,
    );
  }

  Future<
    ({
      List<int> bytes,
      int version,
      CompletionLibrary completion,
      CompletionLibrary scores,
    })?
  >
  _readForSave(File source) async {
    final List<int> bytes;
    try {
      bytes = await source.readAsBytes();
    } on PathNotFoundException {
      return null;
    }
    try {
      final document = _decode(bytes);
      final checked = _snapshot(document);
      return (
        bytes: bytes,
        version: document['version'] as int,
        completion: checked.completion,
        scores: checked.scores,
      );
    } on StorageFailure {
      rethrow;
    } catch (_) {
      // A malformed primary must never replace a known-good backup.
      return null;
    }
  }

  // Keep originals and saved choices portable just like selected cover/hero paths.
  static void _artworkPaths(
    Map<String, dynamic> data,
    String Function(String) convert,
  ) {
    final artwork = data['artwork'];
    if (artwork is! Map) return;
    for (final key in ['originalCover', 'originalHero']) {
      if (artwork[key] is String) {
        artwork[key] = convert(artwork[key] as String);
      }
    }
    for (final key in ['covers', 'heroes']) {
      if (artwork[key] is List) {
        artwork[key] = (artwork[key] as List)
            .cast<String>()
            .map(convert)
            .toList();
      }
    }
  }

  static bool _sameBytes(List<int> actual, List<int> expected) =>
      actual.length == expected.length &&
      !Iterable<int>.generate(
        actual.length,
      ).any((i) => actual[i] != expected[i]);

  static Future<void> _verifyBytes(File copy, List<int> expected) async {
    if (!_sameBytes(await copy.readAsBytes(), expected)) {
      throw const StorageFailure(
        'The pre-migration recovery copy could not be verified. Existing files were preserved.',
      );
    }
  }

  Future<void> _preservePreMigration(List<int> bytes, int version) async {
    var target = version == 3
        ? preCompletionBackup
        : File('${file.path}.pre-v$version-backup');
    if (await target.exists()) {
      if (_sameBytes(await target.readAsBytes(), bytes)) return;
      // Preserve a previous failed attempt's recovery copy as well as the
      // actual source of this retry.
      target = File(
        '${target.path}.${DateTime.now().toUtc().microsecondsSinceEpoch}-$pid',
      );
      if (await target.exists()) {
        throw const StorageFailure(
          'The pre-migration recovery path is already in use.',
        );
      }
    }
    final copy = File('${target.path}.pending');
    await copy.writeAsBytes(bytes, flush: true);
    await _verifyBytes(copy, bytes);
    await _replace(copy, target.path);
    await _verifyBytes(target, bytes);
  }

  Future<void> save(
    List<VaultGame> games,
    VaultSettings settings, {
    List<Map<String, dynamic>> sessions = const [],
    CompletionLibrary? completion,
    CompletionLibrary? scores,
  }) {
    final document = {
      'version': _currentVersion,
      'sessions': sessions,
      'games': games.map((g) {
        final data = g.toJson();
        for (final key in ['coverPath', 'heroPath']) {
          final path = data[key];
          if (path is String && p.isWithin(directory.path, path)) {
            data[key] = p.relative(path, from: directory.path);
          }
        }
        _artworkPaths(
          data,
          (path) => p.isWithin(directory.path, path)
              ? p.relative(path, from: directory.path)
              : path,
        );
        return data;
      }).toList(),
      'settings': settings.toJson(),
    };
    final hasCompletionDates = games.any(
      (g) => g.firstCompletionDay != null || g.firstFullCompletionDay != null,
    );
    final result = _tail.then((_) async {
      try {
        await directory.create(recursive: true);
        final previous = await _readForSave(file);
        final recovery = await _readForSave(backup);
        final source = previous ?? recovery;
        var retained =
            completion ?? source?.completion ?? const CompletionLibrary();
        var retainedScores =
            scores ?? source?.scores ?? const CompletionLibrary();
        final ids = games.map((game) => game.appId).toSet();
        for (final id in retained.links.keys.toList()) {
          if (!ids.contains(id)) retained = retained.withoutGame(id);
        }
        for (final id in retainedScores.links.keys.toList()) {
          if (!ids.contains(id)) {
            retainedScores = retainedScores.withoutGame(id);
          }
        }
        final nextVersion =
            !retainedScores.isEmpty ||
                source?.version == 5 ||
                recovery?.version == 5
            ? 5
            : !retained.isEmpty ||
                  source?.version == 4 ||
                  recovery?.version == 4
            ? 4
            : hasCompletionDates ||
                  source?.version == 3 ||
                  recovery?.version == 3
            ? 3
            : 2;
        document['version'] = nextVersion;
        if (nextVersion >= 4) document['completion'] = retained.toJson();
        if (nextVersion == 5) document['gameScores'] = retainedScores.toJson();
        if (nextVersion >= 3 &&
            source != null &&
            source.version < nextVersion) {
          await _preservePreMigration(source.bytes, nextVersion);
        }
        final staging = File('${file.path}.pending');
        await staging.writeAsString(jsonEncode(document), flush: true);
        if (previous != null) {
          final legacyBackup = File('${file.path}.v1-backup');
          if (previous.version == 1 && !await legacyBackup.exists()) {
            final legacyStage = File('${legacyBackup.path}.pending');
            await legacyStage.writeAsBytes(previous.bytes, flush: true);
            await _replace(legacyStage, legacyBackup.path);
          }
          final backupStage = File('${backup.path}.pending');
          await backupStage.writeAsBytes(previous.bytes, flush: true);
          await _replace(backupStage, backup.path);
        }
        // Replace in the same directory without deleting the original first.
        await _replace(staging, file.path);
      } on StorageFailure {
        rethrow;
      } catch (e) {
        stderr.writeln('Storage save failed: $e');
        throw const StorageFailure(
          'Changes could not be saved. Check free disk space and folder permissions, then retry.',
        );
      }
    });
    _tail = result.catchError((Object _) {});
    return result;
  }
}
