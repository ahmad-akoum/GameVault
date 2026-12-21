import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gamevault/models/game.dart';
import 'package:gamevault/models/play_session.dart';
import 'package:gamevault/models/steam_playtime.dart';
import 'package:gamevault/services/local_store.dart';
import 'package:gamevault/services/steam_playtime_store.dart';
import 'package:gamevault/services/vault_backup.dart';
import 'package:gamevault/services/vault_export.dart';
import 'package:gamevault/services/vault_restore.dart';
import 'package:gamevault/state/data_management_controller.dart';
import 'package:gamevault/ui/data_management.dart';
import 'package:path/path.dart' as p;

final date = DateTime.utc(2024, 2, 29);
final session = PlaySession(
  id: 'record-1',
  gameId: 42,
  title: '界, "test"\nline',
  startedAt: date,
  lastObservedAt: date.add(const Duration(seconds: 63)),
  endedAt: date.add(const Duration(seconds: 63)),
  seconds: 63,
  activeSeconds: 44,
  reason: 'Ended',
  daily: {'2024-02-29': 63},
  activeDaily: {'2024-02-29': 44},
);

VaultGame game(
  String title, {
  String? cover,
  String? hero,
  bool completion = true,
}) => VaultGame(
  appId: 42,
  title: title,
  installPath: r'Z:\private-game',
  libraryPath: r'Z:\private-library',
  coverPath: cover,
  heroPath: hero,
  executablePath: r'Z:\private-game\unsafe.exe',
  status: GameStatus.completed,
  firstCompletionDay: completion ? date : null,
  favorite: true,
  collections: ['Archive'],
  hltbState: HltbState.matched,
  hltb: const HltbEntry(id: 30, title: 'Selected edition', main: 15.2),
  developer: 'Provider metadata',
);

class Fixture {
  Fixture(this.root, this.store, this.destination);
  final Directory root, destination;
  final LocalStore store;
  static Future<Fixture> open({bool completion = true}) async {
    final temporary = await Directory.systemTemp.createTemp(
      'gamevault-data-test-',
    );
    addTearDown(() => temporary.delete(recursive: true));
    // Hosted Windows runners may return an alias for their temp directory.
    // Start with the physical fixture path so tests exercise real child paths.
    final root = Directory(await temporary.resolveSymbolicLinks());
    final store = LocalStore(Directory(p.join(root.path, 'original')));
    await store.artwork.create(recursive: true);
    final paths = [
      for (final name in ['42_cover_123_mine.png', '42_steam_promotional.jpg'])
        p.join(store.artwork.path, name),
    ];
    for (final path in paths) {
      await File(path).writeAsString('synthetic image bytes');
    }
    await store.save(
      [game('Source', cover: paths[0], hero: paths[1], completion: completion)],
      const VaultSettings(collections: ['Archive']),
      sessions: [session.toJson()],
    );
    await File(
      p.join(store.directory.path, 'ratings_cache.json'),
    ).writeAsString('private rating');
    await File(
      p.join(store.directory.path, 'credentials.dpapi'),
    ).writeAsString('synthetic secret');
    await File(p.join(store.directory.path, steamDocument)).writeAsString(
      jsonEncode(
        SteamPlaytimeData(
          confirmedAccount: SteamPlaytimeAccount('76561198000000123'),
        ).toJson(),
      ),
    );
    final dir = await Directory(p.join(root.path, 'backups')).create();
    return Fixture(root, store, dir);
  }

  VaultBackup service({
    Future<void> Function(String)? checkpoint,
    DateTime Function()? now,
  }) => VaultBackup(
    store,
    appVersion: '2.7.0+31',
    validateArtwork: false,
    checkpoint: checkpoint,
    now: now,
  );
  Future<BackupPreview> capture(
    VaultBackup service,
    BackupKind kind,
    String owner,
  ) async => service.capture(await root.createTemp('capture-'), kind, owner);
  Future<BackupPreview> portable() async {
    final service = this.service();
    return service.publish(
      await capture(service, BackupKind.manual, 'owner'),
      destination,
    );
  }

  Future<(LocalStore, Directory)> restoreTarget() async {
    final target = LocalStore(Directory(p.join(root.path, 'target')));
    await target.save([
      game('Before restore', completion: false),
    ], const VaultSettings(accent: 0xff111111));
    final management = Directory(
      p.join(target.directory.path, '.gamevault-data'),
    );
    return (target, management);
  }
}

void main() {
  test(
    'manual manifest preserves model, sessions and private data boundaries',
    () async {
      final f = await Fixture.open();
      final preview = await f.portable();
      expect(preview.games, 1);
      expect(preview.sessions, 1);
      expect(preview.vaultVersion, 3);
      expect(preview.providerArtwork, 1);
      expect(
        preview.entries.map((e) => e.path),
        unorderedEquals([
          vaultDocument,
          steamDocument,
          'artwork/42_cover_123_mine.png',
        ]),
      );
      final raw = await File(
        snapshotPath(preview.directory, vaultDocument),
      ).readAsString();
      expect(raw, isNot(contains('private-')));
      expect(raw, isNot(contains('15.2')));
      final v = await LocalStore(preview.directory).load();
      expect(v.games.single.hltb?.id, 30);
      expect(v.games.single.hltb?.title, 'Selected edition');
      expect(v.games.single.firstCompletionDay, date);
      expect(v.sessions.single['seconds'], 63);
    },
  );

  test('backup refuses recursive, unavailable and file destinations', () async {
    final f = await Fixture.open();
    final service = f.service();
    await expectLater(
      service.checkDestination(f.store.directory),
      throwsA(isA<DataManagementFailure>()),
    );
    await expectLater(
      service.checkDestination(
        Directory(p.join(f.store.directory.path, 'nested')),
      ),
      throwsA(isA<DataManagementFailure>()),
    );
    final stage = await f.capture(service, BackupKind.manual, 'owner');
    await expectLater(
      service.publish(stage, Directory(p.join(f.root.path, 'unavailable'))),
      throwsA(isA<DataManagementFailure>()),
    );
    await expectLater(
      service.publish(stage, Directory(f.store.file.path)),
      throwsA(isA<DataManagementFailure>()),
    );
  });

  test('concurrent source commit cannot produce a mixed backup', () async {
    final f = await Fixture.open();
    final service = f.service(
      checkpoint: (step) async {
        if (step == 'captured') {
          await f.store.save([game('Concurrent save')], const VaultSettings());
        }
      },
    );
    await expectLater(
      f.capture(service, BackupKind.manual, 'owner'),
      throwsA(isA<DataManagementFailure>()),
    );
    expect((await f.store.load()).games.single.title, 'Concurrent save');
    expect(await f.destination.list().toList(), isEmpty);
  });

  test('changes to managed artwork abort before publishing', () async {
    final f = await Fixture.open();
    final service = f.service(
      checkpoint: (step) async {
        if (step == 'captured') {
          await File(
            p.join(f.store.artwork.path, '42_cover_123_mine.png'),
          ).writeAsString('changed after copying');
        }
      },
    );
    await expectLater(
      f.capture(service, BackupKind.manual, 'owner'),
      throwsA(isA<DataManagementFailure>()),
    );
    expect(await f.destination.list().toList(), isEmpty);
  });

  test(
    'restore rejection after preview leaves the destination unchanged',
    () async {
      final f = await Fixture.open();
      final (target, folder) = await f.restoreTarget();
      final preview = await f.portable();
      final restore = VaultRestore(
        VaultBackup(target, appVersion: 'test', validateArtwork: false),
        folder,
      );
      final original = await target.file.readAsString();
      await File(
        snapshotPath(preview.directory, vaultDocument),
      ).writeAsString('{}');
      await expectLater(
        restore.queue(preview),
        throwsA(isA<DataManagementFailure>()),
      );
      expect(await restore.queued, isFalse);
      expect(await target.file.readAsString(), original);
    },
  );

  test(
    'ordinary write failure after replacement rolls back before opening the vault',
    () async {
      final f = await Fixture.open();
      final (target, folder) = await f.restoreTarget();
      final restore = VaultRestore(
        VaultBackup(target, appVersion: 'test', validateArtwork: false),
        folder,
        checkpoint: (step) async {
          if (step == 'replaced-steam_playtime.json') {
            throw const FileSystemException('Simulated disk failure');
          }
        },
      );
      await restore.queue(await f.portable());
      expect(
        await restore.applyOnStartup(),
        contains('previous vault was preserved'),
      );
      expect((await target.load()).games.single.title, 'Before restore');
      expect(
        await File(snapshotPath(target.directory, steamDocument)).exists(),
        isFalse,
      );
    },
  );

  for (final mode in [
    'tamper',
    'missing',
    'traversal',
    'collision',
    'manifest',
    'future',
    'invalid-session',
    'invalid-game',
    'unexpected',
  ]) {
    test('preview rejects $mode', () async {
      final f = await Fixture.open();
      final preview = await f.portable();
      final dir = preview.directory;
      final vault = File(snapshotPath(dir, vaultDocument));
      final mf = File(snapshotPath(dir, snapshotManifest));
      final manifest = decodeObject(await mf.readAsBytes());
      final files = manifest['files'] as List;
      switch (mode) {
        case 'tamper':
          await vault.writeAsString('{}');
        case 'missing':
          await File(
            snapshotPath(dir, 'artwork/42_cover_123_mine.png'),
          ).delete();
        case 'traversal':
          files.add({'path': '../outside', 'bytes': 0, 'sha256': 'a' * 64});
        case 'collision':
          files.add({'path': 'VAULT.json', 'bytes': 0, 'sha256': 'a' * 64});
        case 'manifest':
          await mf.writeAsString('{');
        case 'unexpected':
          await File(
            snapshotPath(dir, 'system.txt'),
          ).writeAsString('unexpected');
        default:
          final v = decodeObject(await vault.readAsBytes());
          if (mode == 'future') {
            v['version'] = 999;
            manifest['vaultVersion'] = 999;
          }
          if (mode == 'invalid-session') {
            v['sessions'][0]['seconds'] = -1;
          }
          if (mode == 'invalid-game') {
            v['games'].add(v['games'][0]);
            manifest['games'] = 2;
          }
          final bytes = utf8.encode(jsonEncode(v));
          await vault.writeAsBytes(bytes);
          final record = files.singleWhere((e) => e['path'] == vaultDocument);
          record['bytes'] = bytes.length;
          record['sha256'] = sha256.convert(bytes).toString();
      }
      if (mode != 'manifest') await mf.writeAsString(jsonEncode(manifest));
      await expectLater(
        f.service().inspect(dir),
        throwsA(isA<DataManagementFailure>()),
      );
    });
  }

  for (final completion in [false, true]) {
    test(
      'restore to a different vault, preserving files and locked assets (schema ${completion ? 3 : 2})',
      () async {
        final f = await Fixture.open(completion: completion);
        final (target, m) = await f.restoreTarget();
        final restore = VaultRestore(
          VaultBackup(target, appVersion: 'test', validateArtwork: false),
          m,
        );
        final preview = await f.portable();
        await restore.queue(preview);
        expect((await target.load()).games.single.title, 'Before restore');
        await target.acquireLock();
        addTearDown(target.close);
        expect(await restore.applyOnStartup(), contains('Backup restored'));
        final loaded = await target.load();
        final game = loaded.games.single;
        expect(game.title, 'Source');
        expect(game.installPath, isEmpty);
        expect(game.executablePath, isNull);
        expect(game.firstCompletionDay, completion ? date : null);
        expect(
          await File(game.coverPath!).readAsString(),
          'synthetic image bytes',
        );
        expect(loaded.sessions.single['activeSeconds'], 44);
        expect(
          (await SteamPlaytimeStore(
            target.directory,
          ).load()).confirmedAccount!.steamId64,
          '76561198000000123',
        );
        final history = (await m
            .list()
            .where((e) => p.basename(e.path).startsWith('restore-recovery-'))
            .single);
        final previous = LocalStore(
          Directory(p.join(history.path, 'rollback')),
        );
        expect((await previous.load()).games.single.title, 'Before restore');
        expect(await restore.applyOnStartup(), isNull);
      },
    );
  }

  for (final step in [
    'artwork-ready',
    'applying',
    'replaced-vault.json',
    'replaced-vault.json.bak',
    'replaced-steam_playtime.json',
    'replaced-steam_playtime.json.bak',
  ]) {
    test('restart after interruption at $step', () async {
      final f = await Fixture.open();
      final (target, m) = await f.restoreTarget();
      final service = VaultBackup(
        target,
        appVersion: 'test',
        validateArtwork: false,
      );
      final restore = VaultRestore(
        service,
        m,
        checkpoint: (name) async {
          if (name == step) throw const SimulatedRestoreInterruption();
        },
      );
      final before = await target.file.readAsString();
      await restore.queue(await f.portable());
      await expectLater(
        restore.applyOnStartup(),
        throwsA(isA<SimulatedRestoreInterruption>()),
      );
      final retry = VaultRestore(service, m);
      final result = await retry.applyOnStartup();
      if (step == 'artwork-ready') {
        expect(result, contains('Backup restored'));
      } else {
        expect(result, contains('rolled back'));
        expect(await target.file.readAsString(), before);
        expect(
          await File(snapshotPath(target.directory, steamDocument)).exists(),
          isFalse,
        );
      }
    });
  }

  test(
    'disk/write failure leaves successful backups and never triggers retention',
    () async {
      final f = await Fixture.open();
      var now = date;
      var fail = false;
      final service = f.service(
        now: () => now,
        checkpoint: (name) async {
          if (fail && name == 'before_publish') {
            throw const FileSystemException('Simulated full disk');
          }
        },
      );
      final controller = DataManagementController(
        service,
        defaultLocation: f.destination,
        clock: () => now,
      );
      addTearDown(controller.stop);
      await controller.initialize(
        (stage, kind, owner) => service.capture(stage, kind, owner),
        schedule: false,
      );
      await controller.configure(
        retention: 1,
        frequency: BackupFrequency.weekly,
      );
      await controller.create();
      await controller.checkAutomatic();
      final first = controller.settings.lastAutomatic;
      expect(first, date);
      now = now.add(const Duration(days: 6));
      await controller.checkAutomatic();
      expect(controller.settings.lastAutomatic, first);
      now = now.add(const Duration(days: 2));
      fail = true;
      await controller.checkAutomatic();
      expect(controller.failed, isTrue);
      expect(controller.settings.lastAutomatic, first);
      expect(
        (await f.destination.list().toList()).where(
          (e) => !p.basename(e.path).startsWith('.'),
        ),
        hasLength(2),
      );
      fail = false;
      now = now.add(const Duration(minutes: 21));
      await controller.checkAutomatic();
      expect(controller.failed, isFalse);
      expect(controller.settings.lastAutomatic, now);
      final names = (await f.destination.list().toList()).map(
        (e) => p.basename(e.path),
      );
      expect(
        names.where((n) => n.startsWith('GameVault-manual')),
        hasLength(1),
      );
      expect(
        names.where((n) => n.startsWith('GameVault-automatic')),
        hasLength(1),
      );
      expect(
        BackupSettings(
          lastAutomatic: date,
        ).due(date.add(const Duration(days: 1))),
        isTrue,
      );
      expect(
        BackupSettings(
          lastAutomatic: date,
        ).due(date.add(const Duration(hours: 23))),
        isFalse,
      );
    },
  );

  test('missing custom backup folder can be reconnected and retried', () async {
    final f = await Fixture.open();
    final service = f.service();
    final controller = DataManagementController(
      service,
      defaultLocation: Directory(p.join(f.root.path, 'default')),
    );
    addTearDown(controller.stop);
    await controller.initialize(service.capture, schedule: false);
    await controller.configure(location: f.destination.path);
    final offline = await f.destination.rename(p.join(f.root.path, 'offline'));

    await controller.create();
    expect(controller.failed, isTrue);
    expect(controller.message, contains('Reconnect the drive'));
    expect(controller.settings.lastSuccess, isNull);
    expect(await f.destination.exists(), isFalse);

    await offline.rename(f.destination.path);
    await controller.create();
    expect(controller.failed, isFalse);
    expect(controller.settings.lastSuccess, isNotNull);
  });

  test('exports allowlist and retain exact Unicode durations', () {
    final csv = exportVault(
      ExportKind.sessions,
      ExportFormat.csv,
      [game('unused')],
      [session],
    );
    expect(csv.codeUnitAt(0), 0xfeff);
    expect(csv, contains('"界, ""test""\nline"'));
    expect(csv, contains(',63,44,19,'));
    expect(csvCell('  =2+2'), '"\'  =2+2"');
    expect(csvCell('\t@weird'), startsWith('"\''));
    expect(csvCell(-4), '-4');
    final lib = exportVault(
      ExportKind.library,
      ExportFormat.json,
      [game('Name')],
      [session],
    );
    expect(lib, isNot(contains('private-')));
    expect(lib, isNot(contains('Provider metadata')));
    expect(jsonDecode(lib)['records'][0]['recordedSeconds'], 63);
    final unknown = PlaySession(
      id: 'new',
      gameId: 42,
      title: 'Unknown',
      startedAt: date,
      lastObservedAt: date,
      seconds: 5,
    );
    final records = jsonDecode(
      exportVault(ExportKind.sessions, ExportFormat.json, [], [
        session,
        unknown,
      ]),
    )['records'];
    expect(records[0]['activeDaily']['2024-02-29'], 44);
    expect(records[1]['activeSeconds'], isNull);
    expect(records[1]['endedUtc'], isNull);
  });

  testWidgets('restore preview requires confirmation in a narrow theme', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 620);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final preview = BackupPreview(
      directory: Directory('unused'),
      created: date,
      appVersion: '2.7.0+31',
      vaultVersion: 3,
      kind: BackupKind.manual,
      owner: 'test',
      games: 12,
      sessions: 30,
      externalArtwork: 1,
      providerArtwork: 2,
      entries: const [],
      fingerprint: 'test',
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(body: RestoreBackupDialog(preview: preview)),
      ),
    );
    FilledButton action() =>
        tester.widget(find.widgetWithText(FilledButton, 'Restore on restart'));
    expect(action().onPressed, isNull);
    expect(find.textContaining('12 games'), findsOneWidget);
    await tester.ensureVisible(find.byType(CheckboxListTile));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pumpAndSettle();
    expect(action().onPressed, isNotNull);
    expect(tester.takeException(), isNull);
  });
}
