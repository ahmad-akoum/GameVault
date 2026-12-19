import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import '../models/game.dart';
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
  });
  final List<VaultGame> games;
  final VaultSettings settings;
  final bool recovered;
  final List<dynamic> sessions;
}

/// Small, versioned local document. Serialized writes, flushed staging file,
/// and previous-good backup keep interrupted saves recoverable on Windows.
class LocalStore {
  LocalStore(this.directory, {Future<File> Function(File, String)? replace})
    : _replace = replace ?? ((staged, path) => staged.rename(path));
  static const _currentVersion = 2;
  final Directory directory;
  final Future<File> Function(File, String) _replace;
  Future<void> _tail = Future.value();
  RandomAccessFile? _lock;
  File get file => File(p.join(directory.path, 'vault.json'));
  File get backup => File('${file.path}.bak');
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

  static Map<String, dynamic> _decode(List<int> bytes) {
    final j = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    final version = j['version'];
    if (version is num && version > _currentVersion) {
      throw const StorageFailure(
        'This vault was saved by a newer version of GameVault. Open it with that version or later. Your files were preserved.',
      );
    }
    if (version != 1 && version != _currentVersion) {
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
    return VaultSnapshot(
      games,
      VaultSettings.fromJson(Map<String, dynamic>.from(j['settings'])),
      recovered: recovered,
      sessions: sessions,
    );
  }

  Future<({List<int> bytes, bool legacy})?> _readForSave(File source) async {
    final List<int> bytes;
    try {
      bytes = await source.readAsBytes();
    } on PathNotFoundException {
      return null;
    }
    try {
      final document = _decode(bytes);
      _snapshot(document);
      return (bytes: bytes, legacy: document['version'] == 1);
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

  Future<void> save(
    List<VaultGame> games,
    VaultSettings settings, {
    List<Map<String, dynamic>> sessions = const [],
  }) {
    final encoded = jsonEncode({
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
    });
    final result = _tail.then((_) async {
      try {
        await directory.create(recursive: true);
        final previous = await _readForSave(file);
        if (previous == null) {
          // Direct save callers must also respect a newer recovery snapshot.
          await _readForSave(backup);
        }
        final staging = File('${file.path}.pending');
        await staging.writeAsString(encoded, flush: true);
        if (previous != null) {
          final legacyBackup = File('${file.path}.v1-backup');
          if (previous.legacy && !await legacyBackup.exists()) {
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
