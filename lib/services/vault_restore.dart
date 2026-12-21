import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'package:crypto/crypto.dart';
import 'steam_playtime_store.dart';
import 'vault_backup.dart';

const _replaceNames = [
  vaultDocument,
  '$vaultDocument.bak',
  steamDocument,
  '$steamDocument.bak',
];
const _limit = 128 * 1024 * 1024;

/// Runs during initialization, after the existing vault lock has been acquired
/// and before any controller or sidecar writes can start.
class VaultRestore {
  VaultRestore(this.backup, this.management, {this.checkpoint});
  final VaultBackup backup;
  final Directory management;
  final Future<void> Function(String step)? checkpoint;
  Directory get request =>
      Directory(p.join(management.path, 'restore-request'));
  Directory get _incoming => Directory(p.join(request.path, 'incoming'));
  Directory get _rollback => Directory(p.join(request.path, 'rollback'));
  File _flag(String name) => File(p.join(request.path, name));
  Directory get _vault => backup.store.directory;

  Future<bool> get queued => request.exists();

  Future<void> queue(BackupPreview preview) async {
    if (await request.exists()) {
      throw const DataManagementFailure(
        'A restore is already queued. Exit GameVault and reopen it first.',
      );
    }
    await ensureManagementDirectory(management);
    final stage = await management.createTemp('restore-queued-');
    final incoming = await Directory(p.join(stage.path, 'incoming')).create();
    await backup.copySnapshot(preview, incoming);
    await File(
      p.join(stage.path, 'request-id'),
    ).writeAsString(dataNonce(), flush: true);
    await stage.rename(request.path);
  }

  Future<bool> _marked(String flag) async {
    final file = _flag(flag);
    if (await FileSystemEntity.type(file.path, followLinks: false) ==
        FileSystemEntityType.notFound) {
      return false;
    }
    final text = utf8.decode(await readBounded(file, 100));
    if (text != flag) {
      throw const DataManagementFailure(
        'The restore journal is invalid. Preserve the recovery folder.',
      );
    }
    return true;
  }

  Future<void> _mark(String flag) async {
    final temporary = File(p.join(request.path, 'flag-${dataNonce()}'));
    await temporary.writeAsString(flag, flush: true);
    await temporary.rename(_flag(flag).path);
  }

  Future<String?> applyOnStartup() async {
    if (await FileSystemEntity.type(request.path, followLinks: false) ==
        FileSystemEntityType.notFound) {
      return null;
    }
    await requirePlainPath(
      management.path,
      type: FileSystemEntityType.directory,
    );
    await requirePlainPath(request.path, type: FileSystemEntityType.directory);
    final id = utf8.decode(await readBounded(_flag('request-id'), 100));
    if (!RegExp(r'^[a-f0-9]{32}$').hasMatch(id)) {
      throw const DataManagementFailure(
        'The restore request identifier is invalid.',
      );
    }
    if (await _marked('committed')) {
      await _archive(id);
      return 'Backup restored. The previous vault is retained in the restore recovery folder.';
    }
    if (await _marked('rolled-back')) {
      await _archive(id);
      return 'The restore did not finish. The previous vault was recovered.';
    }
    if (await _marked('applying')) {
      await _recover();
      await _mark('rolled-back');
      await _archive(id);
      return 'An interrupted restore was rolled back. Your previous vault is open.';
    }
    try {
      final preview = await backup.inspect(_incoming);
      // Reject replacing a newer or unreadable destination. A fresh vault is OK.
      for (final name in _replaceNames) {
        final path = snapshotPath(_vault, name);
        if (await FileSystemEntity.type(path, followLinks: false) !=
            FileSystemEntityType.notFound) {
          await requirePlainPath(path, type: FileSystemEntityType.file);
        }
      }
      await backup.store.load();
      await SteamPlaytimeStore(_vault).load();
      if (await _rollback.exists()) {
        await requirePlainPath(
          _rollback.path,
          type: FileSystemEntityType.directory,
        );
        await _rollback.rename(
          p.join(request.path, 'incomplete-rollback-${dataNonce()}'),
        );
      }
      await _rollback.create();
      await _saveRollback();
      final prepared = await _prepareRestore(preview, id);
      await _mark('applying');
      await checkpoint?.call('applying');
      await _install(prepared);
      await _mark('committed');
    } catch (e) {
      if (e is SimulatedRestoreInterruption) rethrow;
      if (await _marked('applying')) await _recover();
      await _mark('rolled-back');
      await _archive(id);
      final safe = e is DataManagementFailure ? ' ${e.message}' : '';
      return 'Backup restore could not be completed. The previous vault was preserved.$safe';
    }
    await _archive(id);
    return 'Backup restored. The previous vault is retained in the restore recovery folder.';
  }

  Future<void> _archive(String id) async {
    await request.rename(p.join(management.path, 'restore-recovery-$id'));
  }

  Future<void> _saveRollback() async {
    final originals = <BackupFile>[];
    for (final name in _replaceNames) {
      final original = File(snapshotPath(_vault, name));
      if (await FileSystemEntity.type(original.path, followLinks: false) ==
          FileSystemEntityType.notFound) {
        continue;
      }
      final entry = await backupFile(_vault, name, _limit);
      await copyFlushed(original, File(snapshotPath(_rollback, name)));
      if (!sameEntry(entry, await backupFile(_rollback, name, _limit)) ||
          !sameEntry(entry, await backupFile(_vault, name, _limit))) {
        throw const DataManagementFailure(
          'The rollback copy could not be verified.',
        );
      }
      originals.add(entry);
    }
    await File(snapshotPath(_rollback, 'rollback.json')).writeAsString(
      jsonEncode({
        'version': 1,
        'files': originals.map((e) => e.toJson()).toList(),
      }),
      flush: true,
    );
    await _rollbackEntries();
  }

  Future<Map<String, BackupFile>> _rollbackEntries() async {
    final data = decodeObject(
      await readBounded(
        File(snapshotPath(_rollback, 'rollback.json')),
        64 * 1024,
      ),
    );
    if (data['version'] != 1) {
      throw const DataManagementFailure('Unsupported rollback data.');
    }
    final result = <String, BackupFile>{};
    for (final e in (data['files'] as List).map(BackupFile.parse)) {
      if (!_replaceNames.contains(e.path) ||
          result.containsKey(e.path) ||
          !sameEntry(e, await backupFile(_rollback, e.path, _limit))) {
        throw const DataManagementFailure(
          'The protected rollback copy could not be verified.',
        );
      }
      result[e.path] = e;
    }
    await verifyTree(_rollback, {'rollback.json', ...result.keys});
    return result;
  }

  Future<void> _recover() async {
    final entries = await _rollbackEntries();
    for (final name in _replaceNames) {
      final target = File(snapshotPath(_vault, name));
      final entry = entries[name];
      if (entry != null) {
        await _replace(
          File(snapshotPath(_rollback, name)),
          _rollback,
          entry,
          target,
        );
      } else if (await FileSystemEntity.type(target.path, followLinks: false) !=
          FileSystemEntityType.notFound) {
        await requirePlainPath(target.path, type: FileSystemEntityType.file);
        await target.delete();
      }
    }
  }

  Future<Directory> _prepareRestore(BackupPreview preview, String id) async {
    final document = decodeObject(await _verifiedBytes(preview, vaultDocument));
    final checked = backup.store.validateDocument(
      utf8.encode(jsonEncode(document)),
    );
    // Stage normalized typed records, clearing machine-specific executable paths.
    document['games'] = checked.games.map((game) => game.toJson()).toList();
    document['sessions'] = checked.sessions
        .map((s) => portableSessionRecord(Map<String, dynamic>.from(s as Map)))
        .toList();
    document['settings'] = checked.settings.toJson()..['paths'] = [];
    final mapping = <String, String>{};
    final sources = preview.entries
        .where((entry) => entry.path.startsWith('artwork/'))
        .toList();
    if (sources.isNotEmpty) {
      final art = backup.store.artwork;
      if (await FileSystemEntity.type(art.path, followLinks: false) ==
          FileSystemEntityType.notFound) {
        await art.create();
      }
      await requirePlainPath(art.path, type: FileSystemEntityType.directory);
      final artStage = await art.createTemp('restore-stage-');
      var i = 0;
      for (final entry in sources) {
        final original = entry.path.split('/').last;
        final name = original.replaceFirstMapped(
          RegExp(r'(^-?\d+_(?:cover|banner)_\d+_)'),
          (m) => '${m[0]}${i++}_',
        );
        final output = File(p.join(artStage.path, name));
        await copyFlushed(File(snapshotPath(_incoming, entry.path)), output);
        final bytes = await backupFile(artStage, name, _limit);
        if (bytes.hash != entry.hash || bytes.size != entry.size) {
          throw const DataManagementFailure(
            'Restored artwork did not match the verified snapshot.',
          );
        }
        mapping[entry.path] = 'artwork/restore-$id/$name';
      }
      final artTarget = p.join(art.path, 'restore-$id');
      if (await FileSystemEntity.type(artTarget, followLinks: false) !=
          FileSystemEntityType.notFound) {
        // A process could have stopped after copying art but before journaling.
        // Reuse only an exact, complete match.
        await verifyTree(
          Directory(artTarget),
          mapping.values.map((e) => e.split('/').last).toSet(),
        );
        for (final entry in sources) {
          final bytes = await backupFile(
            Directory(artTarget),
            mapping[entry.path]!.split('/').last,
            _limit,
          );
          if (bytes.size != entry.size || bytes.hash != entry.hash) {
            throw const DataManagementFailure(
              'Previously staged restore artwork is inconsistent.',
            );
          }
        }
      } else {
        await artStage.rename(artTarget);
      }
      await checkpoint?.call('artwork-ready');
    }
    for (final game in document['games'] as List<Map<String, dynamic>>) {
      stripPortableProviderData(game);
      visitArtwork(game, (name) {
        final key = p.isAbsolute(name)
            ? p.split(p.relative(name, from: _vault.path)).join('/')
            : name;
        return mapping[key] ??
            (throw const DataManagementFailure(
              'A required artwork reference could not be restored.',
            ));
      });
    }
    final prepared = await request.createTemp('prepared-');
    final primary = File(snapshotPath(prepared, vaultDocument));
    await primary.writeAsString(jsonEncode(document), flush: true);
    backup.store.validateDocument(await readBounded(primary, _limit));
    final steam = preview.entries.any((e) => e.path == steamDocument)
        ? SteamPlaytimeData.fromJson(
            decodeObject(await _verifiedBytes(preview, steamDocument)),
          )
        : SteamPlaytimeData();
    await File(
      snapshotPath(prepared, steamDocument),
    ).writeAsString(jsonEncode(steam.toJson()), flush: true);
    return prepared;
  }

  Future<List<int>> _verifiedBytes(BackupPreview preview, String name) async {
    final expected = preview.entries.singleWhere((e) => e.path == name);
    final bytes = await readBounded(
      File(snapshotPath(_incoming, name)),
      _limit,
    );
    if (bytes.length != expected.size ||
        sha256.convert(bytes).toString() != expected.hash) {
      throw const DataManagementFailure(
        'Restore files changed after verification.',
      );
    }
    return bytes;
  }

  Future<void> _install(Directory prepared) async {
    final entries = {
      for (final name in [vaultDocument, steamDocument])
        name: await backupFile(prepared, name, _limit),
    };
    for (final name in _replaceNames) {
      final sourceName = name.endsWith('.bak')
          ? name.substring(0, name.length - 4)
          : name;
      await _replace(
        File(snapshotPath(prepared, sourceName)),
        prepared,
        entries[sourceName]!,
        File(snapshotPath(_vault, name)),
      );
      await checkpoint?.call('replaced-$name');
    }
  }

  Future<void> _replace(
    File source,
    Directory root,
    BackupFile expected,
    File target,
  ) async {
    if (await FileSystemEntity.type(target.path, followLinks: false) !=
        FileSystemEntityType.notFound) {
      await requirePlainPath(target.path, type: FileSystemEntityType.file);
    }
    if (!sameEntry(expected, await backupFile(root, expected.path, _limit))) {
      throw const DataManagementFailure(
        'Restore data failed verification before replacement.',
      );
    }
    final staging = File(
      p.join(_vault.path, 'restore-write-${dataNonce()}.tmp'),
    );
    await copyFlushed(source, staging);
    final copied = await backupFile(_vault, p.basename(staging.path), _limit);
    if (copied.size != expected.size || copied.hash != expected.hash) {
      throw const DataManagementFailure(
        'Restore staging data failed verification.',
      );
    }
    await staging.rename(target.path);
    final written = await backupFile(_vault, p.basename(target.path), _limit);
    if (written.size != expected.size || written.hash != expected.hash) {
      throw const DataManagementFailure(
        'The restored document could not be verified.',
      );
    }
  }
}

Future<void> ensureManagementDirectory(Directory directory) async {
  await requirePlainPath(
    directory.parent.path,
    type: FileSystemEntityType.directory,
  );
  if (await FileSystemEntity.type(directory.path, followLinks: false) ==
      FileSystemEntityType.notFound) {
    await directory.create();
  }
  await requirePlainPath(directory.path, type: FileSystemEntityType.directory);
}

/// Tests model abrupt process exit without executing the in-process rollback.
class SimulatedRestoreInterruption implements Exception {
  const SimulatedRestoreInterruption();
}
