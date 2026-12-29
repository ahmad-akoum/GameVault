import 'dart:convert';
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gamevault/models/catalog_score.dart';
import 'package:gamevault/models/completion.dart';
import 'package:gamevault/models/game.dart';
import 'package:gamevault/services/completion_provider.dart';
import 'package:gamevault/services/local_store.dart';
import 'package:gamevault/services/playstation_score_provider.dart';
import 'package:gamevault/services/rating_providers.dart';
import 'package:gamevault/services/steam_scanner.dart';
import 'package:gamevault/services/vault_backup.dart';
import 'package:gamevault/services/vault_restore.dart';
import 'package:gamevault/state/vault_controller.dart';
import 'package:gamevault/ui/vault_shell.dart';
import 'package:gamevault/ui/catalog_scores.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

import 'services_test.dart' show TestHltb, TestMetadata;

const portal = CompletionReference(
  provider: 'score-rawg',
  id: '4200',
  title: 'Portal 2',
  year: 2011,
);
const expansion = CompletionReference(
  provider: 'score-rawg',
  id: '8801',
  title: 'Portal 2: In Motion',
  year: 2012,
  edition: 'Expansion',
);

class _SampleScores extends CompletionProvider {
  int resolves = 0;
  @override
  String get id => portal.provider;
  @override
  String get label => 'Personal Scores';
  @override
  bool get canSaveIdentity => true;
  @override
  CompletionAccess get access => CompletionAccess.authorized;
  @override
  Future<List<CompletionResult>> search(
    String title,
    CompletionCancellation cancellation,
  ) async => [const CompletionResult(portal)];
  @override
  Future<CompletionResult?> resolve(
    CompletionReference reference,
    CompletionCancellation cancellation,
  ) async {
    resolves++;
    return CompletionResult(
      reference,
      scores: {
        CatalogScoreKind.pcCritic: CatalogScore(
          95,
          Uri.https('www.metacritic.com', '/game/portal-2/', {
            'platform': 'pc',
          }),
        ),
        CatalogScoreKind.ps5Critic: CatalogScore(
          91,
          Uri.https('www.metacritic.com', '/game/portal-2/critic-reviews/', {
            'platform': 'playstation-5',
          }),
        ),
      },
    );
  }
}

class _FallbackScores extends _SampleScores
    implements PlayStationScoreProvider {
  final requests = <CompletionReference>[];
  final pending = <CompletionId, Completer<CatalogScore?>>{};

  @override
  Future<CompletionResult?> resolve(
    CompletionReference reference,
    CompletionCancellation cancellation,
  ) async {
    final base = (await super.resolve(reference, cancellation))!;
    if (reference == expansion) return base;
    return CompletionResult(
      reference,
      scores: {
        CatalogScoreKind.pcCritic: base.scores[CatalogScoreKind.pcCritic]!,
      },
    );
  }

  @override
  Future<CatalogScore?> playStationMetascore(
    CompletionReference reference,
    MetacriticPlatform platform,
    CompletionCancellation cancellation,
  ) {
    if (platform != MetacriticPlatform.ps5) return Future.value();
    requests.add(reference);
    return pending.putIfAbsent(reference.key, Completer.new).future;
  }
}

VaultController controller(LocalStore store, [CompletionProvider? scores]) =>
    VaultController(
      store: store,
      scanner: SteamScanner(installationRoots: () async => []),
      metadata: TestMetadata(),
      hltb: TestHltb(),
      scoresProvider: scores,
    );

void main() {
  testWidgets('fallback runs only on PS5 and never replaces the next game', (
    t,
  ) async {
    final provider = _FallbackScores();
    Future<void> render(CompletionReference ref) async {
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CatalogScores(
              result: CompletionResult(ref),
              provider: provider,
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
    }

    Future<void> select(String platform) async {
      await t.tap(find.byTooltip('Metacritic platform'));
      await t.pumpAndSettle();
      await t.tap(find.text(platform).last);
      await t.pumpAndSettle();
    }

    await render(portal);
    expect(provider.requests, isEmpty);
    await select('PS4');
    expect(provider.requests, isEmpty);
    await select('PS5');
    expect(provider.requests, [portal]);
    await render(expansion);
    provider.pending[portal.key]!.complete(
      CatalogScore(88, Uri.https('www.metacritic.com', '/game/portal-2/')),
    );
    await t.pumpAndSettle();
    expect(provider.requests, [portal]);
    expect(find.text('88'), findsNothing);
    expect(find.text('91'), findsOneWidget);
  });

  test(
    'catalog uses exact edition and PC provenance with canonical Steam IDs',
    () async {
      for (final ambiguous in [false, true]) {
        var reviews = 0;
        final client = MockClient((request) async {
          final uri = request.url;
          dynamic body;
          if (uri.path == '/api/games') {
            body = {
              'results': [
                {
                  'id': 4200,
                  'name': 'Portal 2',
                  'slug': 'portal-2',
                  'released': '2011-04-19',
                },
                {
                  'id': 8801,
                  'name': 'Portal 2: In Motion',
                  'slug': 'portal-2-in-motion',
                  'released': '2012-11-06',
                },
              ],
            };
          } else if (uri.path == '/api/games/4200') {
            body = {
              'id': 4200,
              'name': 'Portal 2',
              'slug': 'portal-2',
              'released': '2011-04-19',
              'rating': 4.57,
              'ratings_count': 20,
              'metacritic_platforms': [
                {
                  'platform': {'platform': 4},
                  'metascore': 95,
                  'url':
                      'https://www.metacritic.com/game/portal-2/?platform=pc',
                },
                {
                  'platform': {'platform': 1},
                  'metascore': 85,
                  'url':
                      'https://www.metacritic.com/game/portal-2/?platform=xbox-360',
                },
              ],
            };
          } else if (uri.path == '/api/games/4200/stores') {
            body = {
              'results': [
                {'url': 'http://store.steampowered.com/app/620/'},
                if (ambiguous)
                  {'url': 'https://store.steampowered.com/app/226980/'},
              ],
            };
          } else if (uri.host == 'api.steampowered.com') {
            reviews++;
            expect(
              jsonDecode(uri.queryParameters['input_json']!)['appid'],
              620,
            );
            expect(
              jsonDecode(uri.queryParameters['input_json']!)['languages'],
              ['all'],
            );
            body = {
              'response': {
                'query_summary': {
                  'total_positive': 89,
                  'total_negative': 11,
                  'total_reviews': 100,
                },
              },
            };
          } else {
            fail('Unexpected provider route');
          }
          return http.Response(jsonEncode(body), 200);
        });
        final provider = PersonalScoresProvider(
          RatingApi(client, {'rawg-key': 'fixture'}, spacing: Duration.zero),
        );
        final results = await provider.search(
          'Portal',
          CompletionCancellation(),
        );
        expect(results.map((r) => r.reference.key), [
          portal.key,
          expansion.key,
        ]);
        final done = await provider.resolve(portal, CompletionCancellation());
        expect(done?.scores[CatalogScoreKind.pcCritic]?.value, 95);
        expect(done?.scores[CatalogScoreKind.rawg]?.value, 4.57);
        expect(
          done?.scores[CatalogScoreKind.steam]?.value,
          ambiguous ? null : 89,
        );
        expect(reviews, ambiguous ? 0 : 1);
        final library = await provider.resolve(
          const CompletionReference(
            provider: 'score-steam',
            id: '620',
            title: 'Portal 2',
            year: 2012,
          ),
          CompletionCancellation(),
        );
        expect(
          library?.reference.provider,
          ambiguous ? 'score-steam' : 'score-rawg',
        );
        expect(
          library?.scores[CatalogScoreKind.rawg]?.value,
          ambiguous ? null : 4.57,
        );
        expect(library?.scores[CatalogScoreKind.steam]?.value, 89);
        Future<CompletionResult?> local(int? year) => provider.resolve(
          CompletionReference(
            provider: 'score-local',
            id: '-1',
            title: 'Portal 2',
            year: year,
          ),
          CompletionCancellation(),
        );
        expect((await local(2011))?.reference.key, portal.key);
        expect(await local(2012), isNull);
        expect(await local(null), isNull);
        final wrongName = CompletionReference(
          provider: portal.provider,
          id: portal.id,
          title: expansion.title,
        );
        expect(
          await provider.resolve(wrongName, CompletionCancellation()),
          isNull,
        );
        client.close();
      }
    },
  );

  test(
    'bookmark, link and portable restore keep completion and scores separate',
    () async {
      final root = await Directory.systemTemp.createTemp('gv-scores-');
      addTearDown(() => root.delete(recursive: true));
      final store = LocalStore(await root.createTemp('vault-'));
      final listed = VaultGame(
        appId: 620,
        title: 'Portal 2',
        installPath: '',
        libraryPath: '',
        hltb: const HltbEntry(id: 25, title: 'Portal 2', main: 9),
      );
      final previous = const CompletionLibrary().link(
        listed.appId,
        const CompletionReference(
          provider: 'fixture',
          id: 'old',
          title: 'Prior completion match',
        ),
      );
      await store.save([listed], const VaultSettings(), completion: previous);
      final bytes = await store.file.readAsBytes();
      final c = controller(store, _SampleScores());
      await c.initialize();
      expect(
        await c.toggleCompletionBookmark(expansion, forScores: true),
        true,
      );
      expect(
        await c.linkCompletion(
          listed.appId,
          portal,
          reviewed: listed,
          reviewedLink: null,
          forScores: true,
        ),
        true,
      );
      expect(
        await c.linkCompletion(
          listed.appId,
          expansion,
          reviewed: listed,
          reviewedLink: null,
          forScores: true,
        ),
        false,
      );
      await c.shutdown();
      c.dispose();
      expect(
        await File('${store.file.path}.pre-v5-backup').readAsBytes(),
        bytes,
      );
      expect((await store.load()).scores.saved.keys.single, expansion.key);
      final service = VaultBackup(
        store,
        appVersion: '3.0.0+36',
        validateArtwork: false,
      );
      final backup = await service.capture(
        await root.createTemp('backup-'),
        BackupKind.manual,
        'fixture',
      );
      final restored = LocalStore(await root.createTemp('restored-'));
      final restore = VaultRestore(
        VaultBackup(restored, appVersion: '3.0.0+36', validateArtwork: false),
        Directory(p.join(restored.directory.path, '.gamevault-data')),
      );
      await restore.queue(backup);
      expect(await restore.applyOnStartup(), contains('Backup restored'));
      final loaded = await restored.load();
      expect(loaded.scores.saved.keys.single, expansion.key);
      expect(loaded.scores.links[listed.appId]?.key, portal.key);
      expect(loaded.completion.links[listed.appId]?.id, 'old');
      expect(loaded.games.single.hltb?.id, 25);
    },
  );

  testWidgets('platform menu stays usable in wide and narrow layouts', (
    t,
  ) async {
    t.view.physicalSize = const Size(1200, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    for (final (width, theme) in [
      (930.0, ThemeData.dark()),
      (235.0, ThemeData.light()),
    ]) {
      await t.pumpWidget(
        MaterialApp(
          key: ValueKey(width),
          theme: theme,
          home: Scaffold(
            body: SingleChildScrollView(
              child: SizedBox(
                width: width,
                child: CatalogScores(
                  result: const CompletionResult(portal),
                  provider: _SampleScores(),
                ),
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      final firstCard = find.byType(Card).first;
      final height = t.getSize(firstCard).height;
      for (final platform in ['PS5', 'PS4', 'PC']) {
        await t.tap(find.byTooltip('Metacritic platform'));
        await t.pumpAndSettle();
        await t.tap(find.text(platform).last);
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        expect(t.getSize(firstCard).height, height);
      }
      if (width > 900) {
        for (final card in find.byType(Card).evaluate()) {
          expect((card.renderObject! as RenderBox).size.height, height);
        }
      }
    }
  });

  testWidgets(
    'personal navigation, empty landing, results and score scale labels',
    (t) async {
      t.view.physicalSize = const Size(1366, 768);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final public = controller(LocalStore(Directory.systemTemp))
        ..initialized = true;
      final scores = _SampleScores();
      final personal = controller(LocalStore(Directory.systemTemp), scores)
        ..initialized = true;
      addTearDown(public.dispose);
      addTearDown(personal.dispose);
      Future<void> view(VaultController vault) async {
        await t.pumpWidget(
          MaterialApp(
            key: ObjectKey(vault),
            home: VaultShell(controller: vault),
          ),
        );
        await t.pumpAndSettle();
      }

      await view(public);
      final entry = find.byKey(const ValueKey('destination-10'));
      expect(entry, findsNothing);
      await view(personal);
      expect(
        t.getTopLeft(entry).dx,
        closeTo(
          t.getTopRight(find.byKey(const ValueKey('destination-9'))).dx,
          1,
        ),
      );
      await t.tap(entry);
      await t.pumpAndSettle();
      expect(find.text('Search all games'), findsOneWidget);
      expect(find.text('Portal 2'), findsNothing);
      await t.enterText(
        find.byKey(const ValueKey('completion-search-input')),
        'portal',
      );
      await t.pump(const Duration(milliseconds: 280));
      await t.pumpAndSettle();
      expect(find.text('Portal 2'), findsNWidgets(2));
      expect(find.text('Metacritic'), findsNWidgets(2)); // Title and source.
      expect(find.text('PC'), findsOneWidget);
      expect(find.text('95'), findsOneWidget);
      expect(find.text('Community scores'), findsOneWidget);
      expect(find.text('N/A'), findsNWidgets(3));
      Future<void> choose(String platform) async {
        await t.ensureVisible(find.byTooltip('Metacritic platform'));
        await t.tap(find.byTooltip('Metacritic platform'));
        await t.pumpAndSettle();
        await t.tap(find.text(platform).last);
        await t.pumpAndSettle();
      }

      await choose('PS5');
      expect(find.text('91'), findsOneWidget);
      expect(find.text('95'), findsNothing);
      expect(
        t
            .widget<CatalogSourceLink>(
              find.widgetWithText(CatalogSourceLink, 'Metacritic'),
            )
            .url
            .queryParameters['platform'],
        'playstation-5',
      );
      await choose('PS4');
      expect(find.text('N/A'), findsNWidgets(4));
      expect(
        find.widgetWithText(CatalogSourceLink, 'Metacritic'),
        findsNothing,
      );
      await choose('PC');
      expect(find.text('95'), findsOneWidget);
      expect(scores.resolves, 1);
      expect(t.takeException(), isNull);
    },
  );
}
