import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:gamevault/models/game.dart';
import 'package:gamevault/services/local_store.dart';
import 'package:gamevault/services/steam_scanner.dart';
import 'package:gamevault/services/hltb_provider.dart';
import 'package:gamevault/services/metadata_provider.dart';
import 'package:gamevault/state/vault_controller.dart';

class TestMetadata implements GameMetadataProvider {
  Completer<void>? gate;
  @override
  Future<VaultGame> enrich(VaultGame game) async {
    if (gate != null) {
      await gate!.future;
    }
    return game.copy(developer: 'Fixture developer');
  }
}

class TestHltb implements HltbProvider {
  List<HltbEntry> results = [];
  HltbFailure? failure;
  final searchedTitles = <String>[];
  @override
  Future<List<HltbEntry>> search(String title) async {
    searchedTitles.add(title);
    if (failure != null) {
      throw failure!;
    }
    return results;
  }
}

Future<Directory> fixtureDirectory() async {
  final dir = Directory(p.join(Directory.current.path, 'build', 'test_data'));
  await dir.create(recursive: true);
  return dir.createTemp('case_');
}

Future<void> manifest(
  Directory library,
  int id,
  String title, {
  String flags = '4',
  bool installed = true,
}) async {
  final apps = Directory(p.join(library.path, 'steamapps'));
  await apps.create(recursive: true);
  if (installed) {
    await Directory(p.join(apps.path, 'common', title)).create(recursive: true);
  }
  await File(p.join(apps.path, 'appmanifest_$id.acf')).writeAsString(
    '"AppState" { "appid" "$id" "name" "$title" "installdir" "$title" "StateFlags" "$flags" }',
  );
}

void main() {
  group('Valve KeyValues', () {
    test('nested values, escaped Windows paths, comments and case', () {
      final v = ValveKeyValues.parse(r'''// header
      "LibraryFolders" { "0" { "path" "D:\\SteamLibrary" } "note" "quote\"here" }
      ''');
      expect(v['libraryfolders']['0']['path'], r'D:\SteamLibrary');
      expect(v['libraryfolders']['note'], 'quote"here');
    });
    for (final bad in [
      '"a" { "b" "c"',
      '"a"',
      '}',
      '"a" "unterminated',
      '"a" }',
    ]) {
      test(
        'reject malformed $bad',
        () => expect(() => ValveKeyValues.parse(bad), throwsFormatException),
      );
    }
  });
  group('Steam scanner', () {
    late Directory dir;
    setUp(() async => dir = await fixtureDirectory());
    tearDown(() async => dir.delete(recursive: true));
    test('invalid path produces useful failure', () async {
      await expectLater(
        SteamScanner(
          installationRoots: () async => [],
        ).scan([p.join(dir.path, 'missing')]),
        throwsA(isA<ScanFailure>()),
      );
    });
    test(
      'manifest identity, installed flags, missing files, duplicates and malformed files',
      () async {
        final a = Directory(p.join(dir.path, 'a'));
        final b = Directory(p.join(dir.path, 'b'));
        await manifest(a, 10, 'Counter Strike');
        await manifest(b, 10, 'Counter Strike');
        await manifest(a, 20, 'Incomplete', flags: '1');
        await manifest(a, 30, 'Missing', installed: false);
        await File(
          p.join(a.path, 'steamapps', 'appmanifest_40.acf'),
        ).writeAsString('broken {');
        final r = await SteamScanner(
          installationRoots: () async => [],
        ).scan([a.path, b.path]);
        expect(r.games.length, 1);
        expect(r.games.single.appId, 10);
        expect(
          r.games.single.installPath,
          p.join(a.path, 'steamapps', 'common', 'Counter Strike'),
        );
        expect(r.warnings.length, 4);
      },
    );
    test(
      'libraryfolders discovers linked paths and steamapps root is accepted',
      () async {
        final a = Directory(p.join(dir.path, 'a'));
        final b = Directory(p.join(dir.path, 'b'));
        await manifest(a, 10, 'One');
        await manifest(b, 20, 'Two');
        final escaped = b.path.replaceAll('\\', '\\\\');
        await File(
          p.join(a.path, 'steamapps', 'libraryfolders.vdf'),
        ).writeAsString('"libraryfolders" { "1" { "path" "$escaped" } }');
        final r = await SteamScanner(
          installationRoots: () async => [],
        ).scan([p.join(a.path, 'steamapps')]);
        expect(r.games.map((g) => g.appId), [10, 20]);
      },
    );
    test('empty valid library succeeds without importing anything', () async {
      await Directory(p.join(dir.path, 'steamapps')).create();
      expect(
        (await SteamScanner(
          installationRoots: () async => [],
        ).scan([dir.path])).games,
        isEmpty,
      );
    });
  });
  group('Persistence', () {
    late Directory dir;
    late LocalStore store;
    setUp(() async {
      dir = await fixtureDirectory();
      store = LocalStore(dir);
    });
    tearDown(() async {
      await store.close();
      await dir.delete(recursive: true);
    });
    test(
      'games, HLTB, status, favorites, appearance and paths survive reopening',
      () async {
        final game = VaultGame(
          appId: 10,
          title: 'Game',
          installPath: 'C:\\Game',
          libraryPath: 'C:\\Steam',
          favorite: true,
          status: GameStatus.completionist,
          hltbState: HltbState.matched,
          hltb: const HltbEntry(
            id: 3,
            title: 'Game',
            main: 5,
            extras: 8,
            complete: 10,
          ),
        );
        const settings = VaultSettings(
          theme: AppearanceMode.light,
          accent: 0xffe87d87,
          paths: ['C:\\Steam'],
        );
        await store.save([game], settings);
        final loaded = await LocalStore(dir).load();
        expect(loaded.games.single.toJson(), game.toJson());
        expect(loaded.settings.toJson(), settings.toJson());
      },
    );
    test('corrupt primary recovers from previous-good backup', () async {
      await store.save([], const VaultSettings(accent: 1));
      await store.save([], const VaultSettings(accent: 2));
      await store.file.writeAsString('{ damaged');
      final loaded = await store.load();
      expect(loaded.recovered, isTrue);
      expect(loaded.settings.accent, 1);
      await store.save([], loaded.settings);
      expect((await store.load()).settings.accent, 1);
    });
    test('newer primary blocks fallback and queued saves', () async {
      await store.save([], const VaultSettings(accent: 1));
      await store.save([], const VaultSettings(accent: 2));
      final backup = await store.backup.readAsBytes();
      const newer = '{"version":4,"futureData":["preserve"]}';
      await store.file.writeAsString(newer);
      final failure = throwsA(
        isA<StorageFailure>().having(
          (e) => e.message,
          'message',
          contains('newer version'),
        ),
      );
      await expectLater(store.load(), failure);
      await expectLater(store.save([], const VaultSettings()), failure);
      expect(await store.file.readAsString(), newer);
      expect(await store.backup.readAsBytes(), backup);
      expect(await File('${store.file.path}.pending').exists(), isFalse);
    });
    test('newer recovery snapshot also blocks loading and saving', () async {
      const newer = '{"version":4,"futureData":["preserve"]}';
      await store.backup.writeAsString(newer);
      await store.file.writeAsString('damaged');
      await expectLater(store.load(), throwsA(isA<StorageFailure>()));
      await expectLater(
        store.save([], const VaultSettings()),
        throwsA(isA<StorageFailure>()),
      );
      expect(await store.backup.readAsString(), newer);
      expect(await store.file.readAsString(), 'damaged');
    });
    for (final primary in [false, true]) {
      test(
        'interruption at ${primary ? 'primary' : 'backup'} replacement preserves committed data',
        () async {
          await store.save([], const VaultSettings(accent: 1));
          await store.save([], const VaultSettings(accent: 2));
          final original = await store.file.readAsBytes();
          final backup = await store.backup.readAsBytes();
          var interrupt = true;
          final target = primary ? store.file.path : store.backup.path;
          final interrupted = LocalStore(
            dir,
            replace: (staged, destination) async {
              if (interrupt && destination == target) {
                expect(await staged.exists(), isTrue);
                expect(await store.file.readAsBytes(), original);
                throw const FileSystemException('Injected replacement failure');
              }
              return staged.rename(destination);
            },
          );
          await expectLater(
            interrupted.save([], const VaultSettings(accent: 3)),
            throwsA(isA<StorageFailure>()),
          );
          final reopened = await LocalStore(dir).load();
          expect(reopened.recovered, isFalse);
          expect(reopened.settings.accent, 2);
          expect(await store.backup.readAsBytes(), primary ? original : backup);
          interrupt = false;
          await interrupted.save([], const VaultSettings(accent: 3));
          expect((await store.load()).settings.accent, 3);
          expect(await store.backup.readAsBytes(), original);
        },
      );
    }
    test('unreadable documents are preserved and block startup', () async {
      await store.file.writeAsString('bad');
      await expectLater(store.load(), throwsA(isA<StorageFailure>()));
      expect(await store.file.readAsString(), 'bad');
    });
    test('serialized concurrent saves leave a valid latest snapshot', () async {
      await Future.wait(
        List.generate(10, (i) => store.save([], VaultSettings(accent: i))),
      );
      expect((await store.load()).settings.accent, 9);
    });
    test('interrupted loading state resumes as pending', () async {
      final g = VaultGame(
        appId: 1,
        title: 'a',
        installPath: 'a',
        libraryPath: 'a',
        hltbState: HltbState.loading,
      );
      await store.save([g], const VaultSettings());
      expect((await store.load()).games.single.hltbState, HltbState.pending);
    });
    test(
      'artwork paths are stored relative to the portable data folder',
      () async {
        await store.artwork.create();
        final image = File(p.join(store.artwork.path, 'one.jpg'));
        await image.writeAsString('fixture');
        final game = VaultGame(
          appId: 1,
          title: 'a',
          installPath: 'a',
          libraryPath: 'a',
          coverPath: image.path,
        );
        await store.save([game], const VaultSettings());
        final data = jsonDecode(await store.file.readAsString());
        expect(p.isAbsolute(data['games'][0]['coverPath'] as String), false);
        expect((await store.load()).games.single.coverPath, image.path);
      },
    );
    test(
      'schema-damaged primary never replaces the recovered backup',
      () async {
        await store.save([], const VaultSettings(accent: 1));
        await store.save([], const VaultSettings(accent: 2));
        await store.file.writeAsString(
          '{"version":1,"games":"invalid","settings":{}}',
        );
        final recovered = await store.load();
        await store.save(recovered.games, recovered.settings);
        expect(
          jsonDecode(await store.backup.readAsString())['settings']['accent'],
          1,
        );
      },
    );
  });
  group('HLTB availability and matching', () {
    test('unique normalized match or AppID; ambiguity requires choice', () {
      const one = HltbEntry(id: 1, title: 'ELDEN RING™');
      const two = HltbEntry(id: 2, title: 'Elden Ring');
      expect(HltbMatcher.confidentMatch('Elden Ring', 123, [one]), one);
      expect(HltbMatcher.confidentMatch('Elden Ring', 123, [one, two]), isNull);
      expect(
        HltbMatcher.confidentMatch('Different title', 123, [
          const HltbEntry(id: 3, title: 'Other', steamId: 123),
        ])?.id,
        3,
      );
      expect(
        HltbMatcher.confidentMatch('Game', 1, [
          const HltbEntry(id: 1, title: 'Game 2'),
        ]),
        isNull,
      );
    });
  });
  group('Library controller', () {
    late Directory dir;
    late VaultController c;
    late TestHltb h;
    late TestMetadata m;
    setUp(() async {
      dir = await fixtureDirectory();
      h = TestHltb();
      m = TestMetadata();
      c = VaultController(
        store: LocalStore(dir),
        scanner: SteamScanner(installationRoots: () async => []),
        metadata: m,
        hltb: h,
      );
      await c.initialize();
      c.detected = const [
        SteamGame(
          appId: 1,
          name: 'One',
          installPath: 'installation-one',
          libraryPath: 'steam',
        ),
        SteamGame(
          appId: 2,
          name: 'Two',
          installPath: 'installation-two',
          libraryPath: 'steam',
        ),
      ];
    });
    tearDown(() async {
      await c.shutdown();
      c.dispose();
      await dir.delete(recursive: true);
    });
    test(
      'only selected games import; repeated imports are idempotent',
      () async {
        await c.importGames({1});
        await c.importGames({1});
        expect(c.games.length, 1);
        expect(c.games.single.appId, 1);
        expect(c.games.single.hltbState, HltbState.noMatch);
        expect(h.searchedTitles, ['One']);
      },
    );
    test(
      'edits made during enrichment survive; removal never modifies installation',
      () async {
        m.gate = Completer();
        final importing = c.importGames({1});
        while (c.game(1) == null) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        await c.update(
          1,
          (g) => g.copy(favorite: true, status: GameStatus.playing),
        );
        m.gate!.complete();
        await importing;
        expect(c.game(1)!.favorite, true);
        expect(c.game(1)!.status, GameStatus.playing);
        await c.remove(1);
        expect(c.games, isEmpty);
        expect((await c.store.load()).games, isEmpty);
      },
    );
    test(
      'ambiguous selection and failed refresh preserve previously retrieved times',
      () async {
        h.results = const [
          HltbEntry(id: 1, title: 'First', main: 10),
          HltbEntry(id: 2, title: 'Second', main: 20),
        ];
        await c.importGames({1});
        expect(h.searchedTitles, ['One']);
        await c.lookup(1);
        expect(c.game(1)!.hltbState, HltbState.ambiguous);
        await c.selectMatch(1, h.results.last);
        expect(c.game(1)!.hltb!.main, 20);
        h.failure = const HltbFailure('offline', HltbState.networkError);
        await c.lookup(1);
        expect(c.game(1)!.hltbState, HltbState.networkError);
        expect(c.game(1)!.hltb!.main, 20);
      },
    );
    test(
      'write failure rolls back visible edits and exposes user error',
      () async {
        await c.importGames({1});
        // Turn staging destination into a directory to simulate a failed write.
        await Directory('${c.store.file.path}.pending').create();
        await c.update(1, (g) => g.copy(favorite: true));
        expect(c.game(1)!.favorite, false);
        expect(c.error, isNotNull);
      },
    );
  });
}
