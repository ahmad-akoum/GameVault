import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gamevault/models/completion.dart';
import 'package:gamevault/models/game.dart';
import 'package:gamevault/models/game_rating.dart';
import 'package:gamevault/services/catalog_rank.dart';
import 'package:gamevault/services/completion_provider.dart';
import 'package:gamevault/services/local_store.dart';
import 'package:gamevault/services/rating_providers.dart';
import 'package:gamevault/state/ratings_controller.dart';
import 'package:gamevault/ui/vault_shell.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'personal_scores_test.dart' show controller;

void main() {
  test(
    'ranking keeps all editions and honors a year when explicitly searched',
    () {
      final rows = [
        for (final (i, title, year, edition) in [
          (1, 'Elden Ring: Shadow of the Erdtree', 2024, 'Expansion'),
          (2, 'A Tale of Elden', 2022, null),
          (3, 'Elden Ring Nightreign', 2025, null),
          (4, 'Elden Ring', 2022, null),
        ])
          CompletionResult(
            CompletionReference(
              provider: 'test',
              id: '$i',
              title: title,
              year: year,
              edition: edition,
            ),
          ),
      ];
      expect(rankCatalog('elden', rows).map((r) => r.reference.id), [
        '4',
        '3',
        '1',
        '2',
      ]);
      expect(rankCatalog('elden ring shadow', rows).first.reference.id, '1');
      expect(rankCatalog('elden ring 2022', rows).first.reference.id, '4');
      expect(sameCatalogTitle("Baldur’s Gate III", "Baldur's Gate 3"), true);
      expect(sameCatalogTitle('S.T.A.L.K.E.R. 2', 'Stalker 2'), true);
      expect(
        sameCatalogTitle(
          'Metro Exodus Complete Edition',
          'Metro Exodus Enhanced Edition',
        ),
        false,
      );
    },
  );

  test('Steam Metascore requires an exact PC edition and AppID', () async {
    var title = 'Elden Ring Shadow of the Erdtree';
    var id = 2778580;
    var slug = 'elden-ring-shadow-of-the-erdtree';
    var pc = true;
    final client = MockClient((request) async {
      final q = request.url.queryParameters['appids'];
      return http.Response(
        jsonEncode({
          q: {
            'success': true,
            'data': {
              'steam_appid': id,
              'name': title,
              'type': 'dlc',
              'fullgame': {'appid': '1245620'},
              'platforms': {'windows': true},
              'metacritic': {
                'score': 92,
                'url':
                    'https://www.metacritic.com/game/${pc ? 'pc' : 'ps5'}/$slug',
              },
            },
          },
        }),
        200,
      );
    });
    final api = RatingApi(client, {}, spacing: Duration.zero).providers;
    const dlc = RatingTarget(2778580, 'Elden Ring: Shadow of the Erdtree');
    expect((await api.critic(dlc))?.provider, RatingProvider.steamStore);
    expect((await api.critic(dlc))?.score, 92);
    pc = false;
    expect(await api.critic(dlc), isNull);
    pc = true;
    id++;
    expect(await api.critic(dlc), isNull);
    id = 1449560;
    title = 'Metro Exodus PC Enhanced Edition';
    slug = 'metro-exodus-complete-edition';
    expect(await api.critic(RatingTarget(id, title)), isNull);
    client.close();
  });

  test(
    'only pre-fallback critic misses are invalidated when cache loads',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'gv-critic-migration-',
      );
      addTearDown(() => root.delete(recursive: true));
      final game = VaultGame(
        appId: 123,
        title: 'Fixture',
        installPath: '',
        libraryPath: '',
      );
      final now = DateTime.utc(2026, 12, 26);
      final file = File('${root.path}/ratings_cache.json');
      await file.writeAsString(
        jsonEncode({
          'version': 1,
          'games': {
            '123': {
              for (final kind in RatingKind.values)
                kind.name: {'rating': null, 'checkedAt': now.toIso8601String()},
            },
          },
        }),
      );
      int checked = 0;
      final ratings = RatingsController(
        root,
        RatingProviders(
          steamStore: (_) async {
            checked++;
            return null;
          },
          igdb: (_) async =>
              throw StateError('Existing IGDB miss must remain cached'),
        ),
        now: () => now,
      );
      await ratings.load();
      expect(ratings.slot(game, RatingKind.pcCritic), isNull);
      expect(ratings.slot(game, RatingKind.community), isNotNull);
      await ratings.refresh(game);
      expect(checked, 1);
      await ratings.close();
      ratings.dispose();
    },
  );

  testWidgets(
    'saved HLTB estimates keep original categories and own search context',
    (t) async {
      final vault = controller(LocalStore(Directory.systemTemp), _Catalog());
      addTearDown(vault.dispose);
      vault.initialized = true;
      vault.games = [
        VaultGame(
          appId: 1,
          title: 'Local library test',
          installPath: '',
          libraryPath: '',
          hltb: const HltbEntry(id: 42, title: 'Cached HLTB title', main: 7),
        ),
      ];
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1440, 900);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      await t.pumpWidget(MaterialApp(home: VaultShell(controller: vault)));
      final scores = find.byKey(const ValueKey('destination-10'));
      final hltb = find.byKey(const ValueKey('destination-9'));
      final field = find.byKey(const ValueKey('completion-search-input'));
      await t.tap(scores);
      await t.pumpAndSettle();
      await t.enterText(field, 'new catalog');
      await t.pump(const Duration(milliseconds: 300));
      await t.pumpAndSettle();
      expect(find.text('Score catalog entry'), findsNWidgets(2));
      await t.tap(hltb);
      await t.pumpAndSettle();
      expect(t.widget<TextField>(field).controller?.text, '');
      await t.tap(find.byKey(const ValueKey('completion-mode-library')));
      await t.pumpAndSettle();
      expect(find.text('Main + Extras'), findsOneWidget);
      expect(find.text('7h'), findsOneWidget);
      expect(find.text('Completionist'), findsOneWidget);
      expect(find.text('Save game'), findsOneWidget);
      await t.tap(scores);
      await t.pumpAndSettle();
      expect(t.widget<TextField>(field).controller?.text, 'new catalog');
      expect(find.text('Score catalog entry'), findsNWidgets(2));
      expect(t.takeException(), isNull);
    },
  );
}

class _Catalog extends CompletionProvider {
  @override
  String get id => 'score-rawg';
  @override
  String get label => 'Test catalog';
  @override
  bool get canSaveIdentity => true;
  @override
  CompletionAccess get access => CompletionAccess.authorized;

  @override
  Future<List<CompletionResult>> search(
    String title,
    CompletionCancellation cancellation,
  ) async => [
    const CompletionResult(
      CompletionReference(
        provider: 'score-rawg',
        id: '42',
        title: 'Score catalog entry',
      ),
    ),
  ];
}
