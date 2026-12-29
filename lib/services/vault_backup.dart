import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'artwork_store.dart';
import 'local_store.dart';
import 'steam_playtime_store.dart';

const vaultDocument = 'vault.json';
const steamDocument = 'steam_playtime.json';
const snapshotManifest = 'gamevault-backup.json';
const _jsonLimit = 128 * 1024 * 1024;
const _manifestLimit = 8 * 1024 * 1024;
const _steamLimit = 16 * 1024 * 1024;

class DataManagementFailure implements Exception {
  const DataManagementFailure(this.message);
  final String message;
  @override
  String toString() => message;
}

enum BackupKind { manual, automatic }

class BackupFile {
  const BackupFile(this.path, this.size, this.hash);
  final String path, hash;
  final int size;

  Map<String, Object> toJson() => {'path': path, 'bytes': size, 'sha256': hash};

  static BackupFile parse(Object? value) {
    if (value case {
      'path': final String path,
      'bytes': final int size,
      'sha256': final String hash,
    }) {
      if (size >= 0 && RegExp(r'^[a-f0-9]{64}$').hasMatch(hash)) {
        return BackupFile(path, size, hash);
      }
    }
    throw const DataManagementFailure(
      'An invalid file entry was found in the backup.',
    );
  }
}

class BackupPreview {
  const BackupPreview({
    required this.directory,
    required this.created,
    required this.appVersion,
    required this.vaultVersion,
    required this.kind,
    required this.owner,
    required this.games,
    required this.sessions,
    required this.externalArtwork,
    required this.providerArtwork,
    required this.entries,
    required this.fingerprint,
  });
  final Directory directory;
  final DateTime created;
  final String appVersion, owner, fingerprint;
  final BackupKind kind;
  final int vaultVersion, games, sessions, externalArtwork, providerArtwork;
  final List<BackupFile> entries;
  int get bytes => entries.fold(0, (sum, e) => sum + e.size);
}

String dataNonce() {
  final random = Random.secure();
  return List.generate(
    16,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

String _key(String path) {
  final normalized = p.normalize(p.absolute(path));
  return Platform.isWindows ? normalized.toLowerCase() : normalized;
}

bool _contains(String parent, String child) =>
    _key(parent) == _key(child) || p.isWithin(_key(parent), _key(child));

/// Reject links in every component, including Windows junctions whose
/// reported entity type may be Directory but whose resolved path differs.
Future<void> requirePlainPath(
  String path, {
  required FileSystemEntityType type,
}) async {
  final full = p.normalize(p.absolute(path));
  final actual = await FileSystemEntity.type(full, followLinks: false);
  if (actual != type) {
    throw const DataManagementFailure(
      'A required file or folder is missing or is a link.',
    );
  }
  final resolved =
      await (type == FileSystemEntityType.directory
              ? Directory(full)
              : File(full))
          .resolveSymbolicLinks();
  if (_key(resolved) != _key(full)) {
    throw const DataManagementFailure(
      'Backup and restore require ordinary files and folders without junctions or links.',
    );
  }
}

Future<List<int>> readBounded(File file, int limit) async {
  await requirePlainPath(file.path, type: FileSystemEntityType.file);
  if (await file.length() > limit) {
    throw const DataManagementFailure(
      'A file exceeds the supported backup size.',
    );
  }
  final bytes = <int>[];
  await for (final chunk in file.openRead(0, limit + 1)) {
    bytes.addAll(chunk);
  }
  if (bytes.length > limit) {
    throw const DataManagementFailure(
      'A file exceeds the supported backup size.',
    );
  }
  return bytes;
}

String snapshotPath(Directory root, String name) =>
    p.joinAll([root.path, ...name.split('/')]);

Map<String, dynamic> decodeObject(List<int> bytes) =>
    Map<String, dynamic>.from(jsonDecode(utf8.decode(bytes)) as Map);

Future<BackupFile> backupFile(Directory root, String name, int limit) async {
  final file = File(snapshotPath(root, name));
  await requirePlainPath(file.path, type: FileSystemEntityType.file);
  final size = await file.length();
  if (size > limit) {
    throw const DataManagementFailure(
      'A file exceeds the supported backup size.',
    );
  }
  final hash = await sha256.bind(file.openRead(0, limit + 1)).first;
  if (await file.length() != size) {
    throw const DataManagementFailure(
      'A file changed during verification. Try again.',
    );
  }
  return BackupFile(name, size, hash.toString());
}

bool sameEntry(BackupFile a, BackupFile b) =>
    a.path == b.path && a.size == b.size && a.hash == b.hash;

bool _safeComponent(String s) =>
    RegExp(r'^[a-zA-Z0-9_.-]{1,120}$').hasMatch(s) &&
    !s.startsWith('.') &&
    !s.endsWith('.') &&
    !RegExp(
      r'^(?:con|prn|aux|nul|com[1-9]|lpt[1-9])(?:\.|$)',
      caseSensitive: false,
    ).hasMatch(s);

bool _ownedArtwork(String name) {
  final parts = name.split('/');
  return (parts.length == 2 || parts.length == 3) &&
      parts.every(_safeComponent) &&
      parts.first == 'artwork' &&
      (parts.length == 2 ||
          RegExp(r'^restore-[a-f0-9]{32}$').hasMatch(parts[1])) &&
      RegExp(
        r'^-?\d+_(?:cover|banner)_\d+_[a-zA-Z0-9_-]*\.(?:jpg|jpeg|png|webp|gif|bmp)$',
        caseSensitive: false,
      ).hasMatch(parts.last);
}

int? portableLimit(String name) => switch (name) {
  vaultDocument => _jsonLimit,
  steamDocument => _steamLimit,
  _ => _ownedArtwork(name) ? ArtworkStore.maxBytes : null,
};

void visitArtwork(Map<String, dynamic> game, String? Function(String) convert) {
  for (final key in ['coverPath', 'heroPath']) {
    if (game[key] case final String value) game[key] = convert(value);
  }
  if (game['artwork'] case final Map art) {
    for (final key in ['originalCover', 'originalHero']) {
      if (art[key] case final String value) art[key] = convert(value);
    }
    for (final key in ['covers', 'heroes']) {
      art[key] = [
        for (final name in (art[key] as List? ?? []))
          if (convert(name as String) case final String converted) converted,
      ];
    }
  }
}

class VaultBackup {
  VaultBackup(
    this.store, {
    required this.appVersion,
    DateTime Function()? now,
    this.checkpoint,
    this.validateArtwork = true,
  }) : now = now ?? DateTime.now;
  final LocalStore store;
  final String appVersion;
  final DateTime Function() now;
  final Future<void> Function(String step)? checkpoint;
  final bool validateArtwork;

  Future<void> checkDestination(Directory directory) async {
    if (!p.isAbsolute(directory.path) ||
        _contains(store.directory.path, directory.path)) {
      throw const DataManagementFailure(
        'Choose an absolute backup location outside the active vault.',
      );
    }
    var anchor = directory;
    while (await FileSystemEntity.type(anchor.path, followLinks: false) ==
        FileSystemEntityType.notFound) {
      final next = anchor.parent;
      if (next.path == anchor.path) {
        throw const DataManagementFailure('The backup drive is unavailable.');
      }
      anchor = next;
    }
    await requirePlainPath(anchor.path, type: FileSystemEntityType.directory);
  }

  /// Capture verifies the bytes it copies against the current committed files.
  /// The caller runs this under the vault mutation queue, ahead of external IO.
  Future<BackupPreview> capture(
    Directory stage,
    BackupKind kind,
    String owner,
  ) async {
    final source = store.directory;
    await requirePlainPath(source.path, type: FileSystemEntityType.directory);
    await requirePlainPath(stage.path, type: FileSystemEntityType.directory);
    final original = await readBounded(store.file, _jsonLimit);
    final input = decodeObject(original);
    final validated = store.validateDocument(original);
    final document = <String, dynamic>{
      'version': input['version'],
      if (validated.completion.saved.isNotEmpty ||
          validated.completion.links.isNotEmpty ||
          (input['version'] as int) >= 4)
        'completion': validated.completion.toJson(),
      if (input['version'] == 5) 'gameScores': validated.scores.toJson(),
      'games': validated.games.map((game) => game.toJson()).toList(),
      'sessions': validated.sessions
          .map(
            (s) => portableSessionRecord(Map<String, dynamic>.from(s as Map)),
          )
          .toList(),
      'settings': validated.settings.toJson()..['paths'] = [],
    };
    final files = <String>{};
    final external = <String>{};
    final provider = <String>{};
    String? artPath(String name) {
      final absolute = p.isAbsolute(name)
          ? p.normalize(name)
          : p.normalize(p.join(source.path, name));
      if (!_contains(source.path, absolute)) {
        external.add(absolute);
        return null;
      }
      final relative = p
          .split(p.relative(absolute, from: source.path))
          .join('/');
      if (!_ownedArtwork(relative)) {
        provider.add(relative);
        return null;
      }
      files.add(relative);
      return relative;
    }

    for (final record in document['games'] as List<Map<String, dynamic>>) {
      visitArtwork(record, artPath);
      stripPortableProviderData(record);
    }
    final steamFile = File(snapshotPath(source, steamDocument));
    final hasSteam =
        await FileSystemEntity.type(steamFile.path, followLinks: false) !=
        FileSystemEntityType.notFound;
    if (!hasSteam &&
        await FileSystemEntity.type(
              '${steamFile.path}.bak',
              followLinks: false,
            ) !=
            FileSystemEntityType.notFound) {
      throw const DataManagementFailure(
        'Steam playtime is in recovery mode. Resolve the sidecar before making a portable backup.',
      );
    }
    final entries = <BackupFile>[];
    final originalSteam = hasSteam
        ? await readBounded(
            File(snapshotPath(source, steamDocument)),
            _steamLimit,
          )
        : null;
    if (originalSteam != null) {
      final typed = SteamPlaytimeData.fromJson(decodeObject(originalSteam));
      await File(
        snapshotPath(stage, steamDocument),
      ).writeAsString(jsonEncode(typed.toJson()), flush: true);
      entries.add(await backupFile(stage, steamDocument, _steamLimit));
    }
    await File(
      snapshotPath(stage, vaultDocument),
    ).writeAsString(jsonEncode(document), flush: true);
    entries.add(await backupFile(stage, vaultDocument, _jsonLimit));
    for (final name in files.toList()..sort()) {
      final first = await backupFile(source, name, ArtworkStore.maxBytes);
      final target = File(snapshotPath(stage, name));
      await target.parent.create(recursive: true);
      await copyFlushed(File(snapshotPath(source, name)), target);
      if (!sameEntry(
            first,
            await backupFile(stage, name, ArtworkStore.maxBytes),
          ) ||
          !sameEntry(
            first,
            await backupFile(source, name, ArtworkStore.maxBytes),
          )) {
        throw const DataManagementFailure(
          'Artwork changed during backup. Try again.',
        );
      }
      entries.add(first);
    }
    await checkpoint?.call('captured');
    for (final entry in entries.where((e) => _ownedArtwork(e.path))) {
      if (!sameEntry(
        entry,
        await backupFile(source, entry.path, ArtworkStore.maxBytes),
      )) {
        throw const DataManagementFailure(
          'Artwork changed during backup. Try again.',
        );
      }
    }
    final recheck = await backupFile(source, vaultDocument, _jsonLimit);
    if (recheck.hash != sha256.convert(original).toString() ||
        hasSteam != await File(snapshotPath(source, steamDocument)).exists() ||
        originalSteam != null &&
            (await backupFile(source, steamDocument, _steamLimit)).hash !=
                sha256.convert(originalSteam).toString()) {
      throw const DataManagementFailure(
        'Vault or Steam playtime changed during backup. Try again.',
      );
    }
    await File(snapshotPath(stage, snapshotManifest)).writeAsString(
      jsonEncode({
        'format': 'GameVault portable backup',
        'version': 1,
        'kind': kind.name,
        'createdUtc': now().toUtc().toIso8601String(),
        'appVersion': appVersion,
        'vaultVersion': input['version'],
        'owner': owner,
        'games': validated.games.length,
        'sessions': validated.sessions.length,
        'externalArtwork': external.length,
        'excludedArtwork': provider.length,
        'files': entries.map((e) => e.toJson()).toList(),
      }),
      flush: true,
    );
    return inspect(stage);
  }

  Future<BackupPreview> publish(
    BackupPreview snapshot,
    Directory destination,
  ) async {
    await checkDestination(destination);
    // Do not silently recreate a removed custom location or disconnected drive.
    await requirePlainPath(
      destination.path,
      type: FileSystemEntityType.directory,
    );
    final date = snapshot.created.toUtc().toIso8601String().replaceAll(
      RegExp(r'[:.]'),
      '-',
    );
    final name = 'GameVault-${snapshot.kind.name}-$date-${dataNonce()}';
    final staging = await Directory(
      p.join(destination.path, '.$name.partial'),
    ).create();
    try {
      await copySnapshot(snapshot, staging);
      await checkpoint?.call('before_publish');
      final finalPath = p.join(destination.path, name);
      await staging.rename(finalPath);
      return inspect(Directory(finalPath));
    } catch (_) {
      // Partial folders are intentionally left ineligible for restoration.
      rethrow;
    }
  }

  Future<void> copySnapshot(
    BackupPreview snapshot,
    Directory destination,
  ) async {
    for (final entry in snapshot.entries) {
      final target = File(snapshotPath(destination, entry.path));
      await target.parent.create(recursive: true);
      await copyFlushed(
        File(snapshotPath(snapshot.directory, entry.path)),
        target,
      );
    }
    await copyFlushed(
      File(snapshotPath(snapshot.directory, snapshotManifest)),
      File(snapshotPath(destination, snapshotManifest)),
    );
    final copy = await inspect(destination, allowStaging: true);
    if (copy.fingerprint != snapshot.fingerprint) {
      throw const DataManagementFailure(
        'The selected backup changed after it was previewed.',
      );
    }
  }

  Future<BackupPreview> inspect(
    Directory directory, {
    bool allowStaging = false,
  }) async {
    if (!allowStaging && p.basename(directory.path).endsWith('.partial')) {
      throw const DataManagementFailure(
        'An incomplete backup cannot be restored.',
      );
    }
    try {
      await requirePlainPath(
        directory.path,
        type: FileSystemEntityType.directory,
      );
      final manifest = await readBounded(
        File(snapshotPath(directory, snapshotManifest)),
        _manifestLimit,
      );
      final j = decodeObject(manifest);
      if (j['format'] != 'GameVault portable backup' || j['version'] != 1) {
        throw const DataManagementFailure(
          'Unsupported GameVault backup format.',
        );
      }
      final alias = <String>{};
      final entries = (j['files'] as List)
          .map(BackupFile.parse)
          .toList(growable: false);
      if (entries.length > 15000) {
        throw const FormatException('Too many backup files');
      }
      for (final entry in entries) {
        final limit = portableLimit(entry.path);
        if (limit == null ||
            entry.size > limit ||
            !alias.add(entry.path.toLowerCase())) {
          throw const DataManagementFailure(
            'The backup includes an unsafe, duplicate or unsupported path.',
          );
        }
        if (!sameEntry(entry, await backupFile(directory, entry.path, limit))) {
          throw const DataManagementFailure(
            'A backup file did not match its expected size or SHA-256.',
          );
        }
      }
      if (!alias.contains(vaultDocument)) {
        throw const DataManagementFailure(
          'The backup is missing the vault document.',
        );
      }
      await verifyTree(directory, {
        ...entries.map((e) => e.path),
        snapshotManifest,
      });
      final vaultBytes = await readBounded(
        File(snapshotPath(directory, vaultDocument)),
        _jsonLimit,
      );
      final vault = decodeObject(vaultBytes);
      final snapshot = LocalStore(directory).validateDocument(vaultBytes);
      if (j['vaultVersion'] != vault['version'] ||
          j['games'] != snapshot.games.length ||
          j['sessions'] != snapshot.sessions.length) {
        throw const FormatException('Counts or schema mismatch');
      }
      final referenced = <String>{};
      for (final record in vault['games'] as List) {
        visitArtwork(Map<String, dynamic>.from(record as Map), (name) {
          if (!_ownedArtwork(name) || !entries.any((e) => e.path == name)) {
            throw const DataManagementFailure(
              'Required user artwork is missing or has an unsafe path.',
            );
          }
          referenced.add(name);
          return name;
        });
      }
      if (entries
          .where((e) => _ownedArtwork(e.path))
          .any((e) => !referenced.contains(e.path))) {
        throw const DataManagementFailure(
          'The backup includes unreferenced artwork.',
        );
      }
      if (validateArtwork) {
        final verifier = ArtworkStore(
          Directory(p.join(directory.path, 'artwork')),
        );
        for (final name in referenced) {
          await verifier.validate(snapshotPath(directory, name));
        }
      }
      if (alias.contains(steamDocument)) {
        SteamPlaytimeData.fromJson(
          decodeObject(
            await readBounded(
              File(snapshotPath(directory, steamDocument)),
              _steamLimit,
            ),
          ),
        );
      }
      return BackupPreview(
        directory: directory,
        created: DateTime.parse(j['createdUtc'] as String).toUtc(),
        appVersion: j['appVersion'] as String,
        vaultVersion: j['vaultVersion'] as int,
        kind: BackupKind.values.byName(j['kind'] as String),
        owner: j['owner'] as String,
        games: snapshot.games.length,
        sessions: snapshot.sessions.length,
        externalArtwork: j['externalArtwork'] as int,
        providerArtwork: j['excludedArtwork'] as int,
        entries: List.unmodifiable(entries),
        fingerprint: sha256.convert(manifest).toString(),
      );
    } on StorageFailure catch (e) {
      throw DataManagementFailure(e.message);
    } on DataManagementFailure {
      rethrow;
    } catch (_) {
      throw const DataManagementFailure(
        'The backup is incomplete, unreadable or contains invalid library data.',
      );
    }
  }

  /// Only same-owner, fully verified automatic snapshots participate.
  Future<void> prune(
    Directory destination,
    String owner,
    int retain,
    BackupPreview justPublished,
  ) async {
    final matching = <BackupPreview>[];
    await for (final entry in destination.list(followLinks: false)) {
      if (entry is! Directory ||
          !RegExp(
            r'^GameVault-automatic-[0-9TZ-]+-[a-f0-9]{32}$',
          ).hasMatch(p.basename(entry.path))) {
        continue;
      }
      try {
        final preview = await inspect(entry);
        if (preview.owner == owner && preview.kind == BackupKind.automatic) {
          matching.add(preview);
        }
      } on DataManagementFailure {
        continue;
      }
    }
    matching.sort((a, b) => b.created.compareTo(a.created));
    final protected = matching
        .where((s) => s.directory.path != justPublished.directory.path)
        .take(retain - 1)
        .map((s) => s.directory.path)
        .toSet();
    for (final item in matching) {
      if (item.directory.path == justPublished.directory.path ||
          protected.contains(item.directory.path)) {
        continue;
      }
      final verified = await inspect(item.directory);
      if (verified.fingerprint != item.fingerprint) continue;
      // Delete only verified members, then remove empty directories bottom-up.
      final paths = <String>{};
      for (final file in verified.entries) {
        final target = File(snapshotPath(item.directory, file.path));
        await requirePlainPath(target.path, type: FileSystemEntityType.file);
        await target.delete();
        var parent = target.parent;
        while (parent.path != item.directory.path) {
          paths.add(parent.path);
          parent = parent.parent;
        }
      }
      await File(snapshotPath(item.directory, snapshotManifest)).delete();
      for (final path
          in paths.toList()..sort((a, b) => b.length.compareTo(a.length))) {
        await Directory(path).delete();
      }
      await item.directory.delete();
    }
  }
}

Future<void> copyFlushed(File input, File output) async {
  await requirePlainPath(input.path, type: FileSystemEntityType.file);
  await output.create(exclusive: true);
  final handle = await output.open(mode: FileMode.writeOnly);
  try {
    await for (final part in input.openRead()) {
      await handle.writeFrom(part);
    }
    await handle.flush();
  } finally {
    await handle.close();
  }
}

Future<void> verifyTree(Directory root, Set<String> files) async {
  final remaining = {...files};
  final allowedDirs = <String>{};
  for (final name in files) {
    final parts = name.split('/');
    for (var i = 1; i < parts.length; i++) {
      allowedDirs.add(parts.take(i).join('/'));
    }
  }
  Future<void> walk(Directory dir) async {
    await requirePlainPath(dir.path, type: FileSystemEntityType.directory);
    await for (final entity in dir.list(followLinks: false)) {
      final relative = p
          .split(p.relative(entity.path, from: root.path))
          .join('/');
      if (entity is Directory && allowedDirs.contains(relative)) {
        await walk(entity);
      } else if (entity is File && remaining.remove(relative)) {
        await requirePlainPath(entity.path, type: FileSystemEntityType.file);
      } else {
        throw const DataManagementFailure(
          'The backup contains unexpected files, folders or links.',
        );
      }
    }
  }

  await walk(root);
  if (remaining.isNotEmpty) {
    throw const DataManagementFailure('Backup files are missing.');
  }
}

/// Explicitly enumerate stored first-party session fields.
Map<String, dynamic> portableSessionRecord(Map<String, dynamic> s) => {
  for (final key in [
    'id',
    'gameId',
    'title',
    'startedAt',
    'lastObservedAt',
    'endedAt',
    'seconds',
    'activeSeconds',
    'reason',
    'daily',
    'activeDaily',
  ])
    if (s.containsKey(key)) key: s[key],
};

void stripPortableProviderData(Map<String, dynamic> record) {
  record['installPath'] = '';
  record['libraryPath'] = '';
  record['executablePath'] = null;
  for (final key in [
    'release',
    'developer',
    'publisher',
    'hltbUpdated',
    'hltbMessage',
    'metadataMessage',
  ]) {
    record[key] = null;
  }
  record['genres'] = [];
  record['candidates'] = [];
  final match = record['hltb'];
  if (match is Map) {
    record['hltb'] = {'id': match['id'], 'title': match['title']};
  }
}
