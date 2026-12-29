import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gamevault/models/game.dart';
import 'package:gamevault/models/game_rating.dart';
import 'package:gamevault/services/local_store.dart';
import 'package:gamevault/services/rating_providers.dart';
import 'package:gamevault/services/steam_scanner.dart';
import 'package:gamevault/state/ratings_controller.dart';
import 'package:gamevault/state/vault_controller.dart';
import 'package:gamevault/ui/details_page.dart';
import 'package:gamevault/ui/components.dart';
import 'package:gamevault/ui/game_ratings.dart';
import 'package:gamevault/ui/library_query.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'services_test.dart' show TestHltb, TestMetadata;

VaultGame game(int id, [String? title]) => VaultGame(
  appId: id,
  title: title ?? 'Sample Game',
  installPath: '',
  libraryPath: '',
);
const target = RatingTarget(10, 'Sample Game');
const primary = 'itad-key';
const fallback = 'rawg-key';
const source =
    'https://www.metacritic.com/game/sample-game/critic-reviews/?platform=pc';

http.Response reply(Object? json, [int status = 200]) =>
    http.Response(jsonEncode(json), status);
Map<String, dynamic> fixtureReview({Object? value = 84, String url = source}) =>
    {'source': 'Metascore', 'score': value, 'url': url};
Map<String, dynamic> info(
  List<Map<String, dynamic>> reviews, {
  int appId = 10,
}) => {
  'id': 'test-id',
  'appid': appId,
  'title': 'Sample Game',
  'type': 'game',
  'slug': 'sample-game',
  'reviews': reviews,
};
GameRating critic([double score = 84]) => GameRating(
  kind: RatingKind.pcCritic,
  provider: RatingProvider.isThereAnyDeal,
  score: score,
  gameIdentity: 'test-id',
  source: Uri.parse(source),
  fetchedAt: DateTime.utc(2026, 12, 1),
);
GameRating community([double score = 81.231]) => GameRating(
  kind: RatingKind.community,
  provider: RatingProvider.igdb,
  score: score,
  votes: 17,
  gameIdentity: '70',
  source: Uri.parse('https://www.igdb.com/games/sample-game'),
  fetchedAt: DateTime.utc(2026, 12, 1),
);

void main() {
  test(
    'library progress covers skipped entries and coalesces refreshes',
    () async {
      final dir = await Directory.systemTemp.createTemp(
        'gamevault_ratings_progress_',
      );
      addTearDown(() => dir.delete(recursive: true));
      final firstStarted = Completer<void>();
      final secondStarted = Completer<void>();
      final first = Completer<GameRating?>();
      final second = Completer<GameRating?>();
      final calls = <int>[];
      final controller = RatingsController(
        dir,
        RatingProviders(
          itad: (target) {
            calls.add(target.steamId);
            if (target.steamId == 1) {
              firstStarted.complete();
              return first.future;
            }
            secondStarted.complete();
            return second.future;
          },
          igdb: (target) async => target.steamId == 1 ? null : community(),
        ),
        now: () => DateTime.utc(2026, 12, 1),
      );
      final bulk = controller.refreshLibrary([
        game(1),
        game(2),
        game(-1),
      ], force: true);
      await firstStarted.future;
      expect(controller.libraryTotal, 3);
      expect(controller.libraryCompleted, 0);
      expect(
        identical(bulk, controller.refreshLibrary([game(2)], force: true)),
        isTrue,
      );
      expect((await controller.refresh(game(2), force: true)).skipped, 1);
      first.complete(critic());
      await secondStarted.future;
      expect(controller.libraryCompleted, 1);
      expect(controller.rating(game(1), RatingKind.pcCritic)?.score, 84);
      second.completeError(const RatingFailure(RatingIssue.temporary));
      await bulk;
      expect(calls, [1, 2]);
      expect(controller.libraryCompleted, 3);
      expect(controller.refreshingLibrary, isFalse);
      final summary = controller.librarySummary!;
      expect(
        [
          summary.checked,
          summary.updated,
          summary.unavailable,
          summary.failed,
          summary.skipped,
        ],
        [1, 2, 1, 1, 1],
      );
      await controller.close();
      controller.dispose();
    },
  );

  test(
    'single refresh reports timeout while keeping the last valid rating',
    () async {
      final dir = await Directory.systemTemp.createTemp(
        'gamevault_ratings_feedback_',
      );
      addTearDown(() => dir.delete(recursive: true));
      var timeout = false;
      final controller = RatingsController(
        dir,
        RatingProviders(
          itad: (_) async {
            if (timeout) throw TimeoutException('simulated timeout');
            return critic();
          },
        ),
        now: () => DateTime.utc(2026, 12, 1),
      );
      final sample = game(10);
      await controller.refresh(sample, force: true);
      expect(controller.gameSummary(sample)?.updated, 1);
      timeout = true;
      await controller.refresh(sample, force: true);
      expect(controller.gameSummary(sample)?.failed, 1);
      expect(controller.rating(sample, RatingKind.pcCritic)?.score, 84);
      await controller.close();
      controller.dispose();
    },
  );

  testWidgets(
    'rating cards align, cap their width and link to both cached sources',
    (tester) async {
      final dir = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('gamevault_cards_'),
      ))!;
      final controller = RatingsController(
        dir,
        RatingProviders(
          itad: (_) async => critic(),
          igdb: (_) async => community(),
        ),
        now: () => DateTime.utc(2026, 12, 1),
      );
      final sample = game(10);
      await tester.runAsync(() => controller.refresh(sample));
      final opened = <Uri>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.light(),
          home: Scaffold(
            body: GameRatings(
              game: sample,
              controller: controller,
              openSource: (url) async => opened.add(url),
            ),
          ),
        ),
      );
      final mc = find.byKey(const ValueKey(RatingKind.pcCritic));
      final igdb = find.byKey(const ValueKey(RatingKind.community));
      expect(tester.getSize(mc), tester.getSize(igdb));
      expect(tester.getTopLeft(mc).dy, tester.getTopLeft(igdb).dy);
      expect(tester.getBottomRight(igdb).dx - tester.getTopLeft(mc).dx, 480);
      await tester.tap(mc);
      await tester.tap(igdb);
      expect(opened, [Uri.parse(source), community().source]);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(controller.close);
      controller.dispose();
      await tester.runAsync(() => dir.delete(recursive: true));
    },
  );

  testWidgets('tile badges update with new scores and omit missing types', (
    tester,
  ) async {
    final sample = game(10);
    Future<void> tile(GameRating? pc, GameRating? igdb) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 180,
              height: 260,
              child: GameTile(
                game: sample,
                onOpen: () {},
                onFavorite: () {},
                pcMetascore: pc,
                igdbRating: igdb,
              ),
            ),
          ),
        ),
      ),
    );
    await tile(critic(), community());
    expect(find.text('MC 84'), findsOneWidget);
    expect(find.text('IGDB 81'), findsOneWidget);
    await tile(null, community(91));
    expect(find.text('MC 84'), findsNothing);
    expect(find.text('IGDB 91'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test(
    'transient primary failure permits a fallback and preserves an existing primary',
    () async {
      final routes = RatingProviders(
        itad: (_) async => throw const RatingFailure(RatingIssue.temporary),
        rawg: (_) async => critic(76),
      );
      expect((await routes.critic(target))?.score, 76);
      await expectLater(
        routes.critic(target, previous: critic()),
        throwsA(isA<RatingFailure>()),
      );
    },
  );

  test(
    'shutdown drains an in-flight rating write and declines queued work',
    () async {
      final dir = await Directory.systemTemp.createTemp('gamevault_ratings_');
      addTearDown(() => dir.delete(recursive: true));
      final started = Completer<void>();
      final finish = Completer<GameRating?>();
      final controller = RatingsController(
        dir,
        RatingProviders(
          itad: (target) {
            expect(target.steamId, 1);
            started.complete();
            return finish.future;
          },
        ),
        now: () => DateTime.utc(2026, 12, 1),
      );
      final first = controller.refresh(game(1));
      await started.future;
      final second = controller.refresh(game(2));
      final closed = controller.close();
      finish.complete(critic());
      await Future.wait([first, second, closed]);
      final data =
          jsonDecode(
                await File('${dir.path}/ratings_cache.json').readAsString(),
              )
              as Map;
      expect((data['games'] as Map).keys, ['1']);
      controller.dispose();
    },
  );

  for (final profile in ProfileSize.values) {
    testWidgets(
      'ratings remain visible below launch controls in the ${profile.name} profile',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 840);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final dir = (await tester.runAsync(
          () => Directory.systemTemp.createTemp('gamevault_ratings_'),
        ))!;
        final controller = (await tester.runAsync(() async {
          final c = VaultController(
            store: LocalStore(dir),
            scanner: SteamScanner(installationRoots: () async => []),
            metadata: TestMetadata(),
            hltb: TestHltb(),
          );
          await c.initialize();
          c.games = [
            game(-1, 'A longer game title that can wrap in the details panel'),
          ];
          c.settings = c.settings.copy(profileSize: profile);
          return c;
        }))!;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: DetailsPage(controller: controller, id: -1, onBack: () {}),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final ratings = find.byType(GameRatings);
        expect(ratings, findsOneWidget);
        final location = find.text('Open File Location');
        expect(location, findsOneWidget);
        expect(
          tester.getTopLeft(ratings).dy,
          greaterThan(tester.getBottomLeft(location).dy),
        );
        expect(tester.getBottomRight(ratings).dy, lessThan(840));
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(controller.shutdown);
        controller.dispose();
        await tester.runAsync(() => dir.delete(recursive: true));
      },
    );
  }
  test(
    'ITAD chooses only a PC critic label for the exact App ID and edition',
    () async {
      var metadata = info([
        {'source': 'Metacritic User Score', 'score': 90, 'url': source},
        fixtureReview(
          url:
              'https://metacritic.com/game/sample-game/?platform=playstation-5',
        ),
        fixtureReview(),
      ]);
      final p = RatingApi(
        MockClient((r) async {
          if (r.url.host == 'store.steampowered.com') {
            return reply({
              '10': {'success': false},
            });
          }
          expect(r.headers['ITAD-API-Key'], 'mock-itad');
          if (r.url.path.endsWith('lookup/v1')) {
            expect(r.url.queryParameters['appid'], '10');
            return reply({
              'found': true,
              'game': {'id': 'test-id'},
            });
          }
          return reply(metadata);
        }),
        {primary: 'mock-itad'},
        spacing: Duration.zero,
      ).providers;
      expect((await p.critic(target))?.score, 84);
      metadata = info([fixtureReview()], appId: 11);
      expect(await p.critic(target), isNull);
      metadata = info([
        fixtureReview(
          url: 'https://metacritic.com/game/sample-game-remaster/?platform=pc',
        ),
      ]);
      expect(await p.critic(target), isNull);
      metadata = info([fixtureReview(value: null)]);
      expect(await p.critic(target), isNull);
      metadata = info([fixtureReview(), fixtureReview(value: 81)]);
      expect(await p.critic(target), isNull);
    },
  );

  test(
    'RAWG fallback requires platform 4, a matching edition and exact Steam link',
    () async {
      var id = 10;
      var platform = 4;
      var url = 'https://www.metacritic.com/game/pc/sample-game';
      final p = RatingApi(
        MockClient((r) async {
          return switch (r.url.path) {
            '/games/lookup/v1' => reply({'found': false}),
            '/api/games' => reply({
              'results': [
                {'id': 70, 'name': 'Sample Game'},
              ],
            }),
            '/api/games/70' => reply({
              'id': 70,
              'name': 'Sample Game',
              'metacritic': 99,
              'metacritic_platforms': [
                {
                  'platform': {'platform': platform},
                  'metascore': 76,
                  'url': url,
                },
              ],
            }),
            '/api/games/70/stores' => reply({
              'results': [
                {'url': 'https://store.steampowered.com/app/$id/Sample_Game/'},
              ],
            }),
            '/api/appdetails' => reply({
              '10': {'success': false},
            }),
            _ => throw StateError('unexpected endpoint'),
          };
        }),
        {primary: 'mock-itad', fallback: 'mock-rawg'},
        spacing: Duration.zero,
      ).providers;
      expect((await p.critic(target))?.provider, RatingProvider.rawg);
      id = 100;
      expect(await p.critic(target), isNull);
      id = 10;
      platform = 187;
      expect(await p.critic(target), isNull);
      platform = 4;
      url =
          'https://www.metacritic.com/game/sample-game/?platform=pc&platform=playstation-5';
      expect(await p.critic(target), isNull);
    },
  );

  test(
    'IGDB renews once on rejected token and uses only community rating/count',
    () async {
      var auth = 0;
      var reject = true;
      var ambiguity = false;
      final p = RatingApi(
        MockClient((r) async {
          if (r.url.host == 'id.twitch.tv') {
            auth++;
            return reply({
              'access_token': 'mock-token-$auth',
              'expires_in': 300,
            });
          }
          if (reject) {
            reject = false;
            return reply({}, 401);
          }
          expect(r.headers['authorization'], 'Bearer mock-token-2');
          if (r.url.path.endsWith('external_games')) {
            return reply([
              {'game': 70, 'url': 'https://store.steampowered.com/app/10'},
              if (ambiguity)
                {'game': 71, 'url': 'https://store.steampowered.com/app/10'},
            ]);
          }
          return reply([
            {
              'id': 70,
              'slug': 'sample-game',
              'platforms': [6, 167],
              'rating': 81.231,
              'rating_count': 17,
              'total_rating': 50,
              'aggregated_rating': 33,
              'url': 'https://www.igdb.com/games/sample-game',
            },
          ]);
        }),
        {'igdb-client-id': 'mock-id', 'igdb-client-secret': 'mock-secret'},
        spacing: Duration.zero,
      ).providers;
      final result = await p.igdb!(target);
      expect(auth, 2);
      expect(result?.score, 81.231);
      expect(result?.votes, 17);
      ambiguity = true;
      expect(await p.igdb!(target), isNull);
      expect(auth, 2);
    },
  );

  test(
    'invalid credential and rate limit are distinct and backoff avoids new calls',
    () async {
      var status = 403;
      var requests = 0;
      final p = RatingApi(
        MockClient((r) async {
          if (r.url.host == 'store.steampowered.com') {
            return reply({
              '10': {'success': false},
            });
          }
          requests++;
          return http.Response('', status, headers: {'Retry-After': '60'});
        }),
        {primary: 'mock-itad'},
        spacing: Duration.zero,
      ).providers;
      Matcher isIssue(RatingIssue issue) =>
          throwsA(isA<RatingFailure>().having((e) => e.issue, 'issue', issue));
      await expectLater(p.critic(target), isIssue(RatingIssue.credentials));
      status = 429;
      await expectLater(p.critic(target), isIssue(RatingIssue.rateLimited));
      await expectLater(p.critic(target), isIssue(RatingIssue.rateLimited));
      expect(requests, 2);
    },
  );

  test(
    'refresh coalesces, retains offline scores and reloads the isolated cache',
    () async {
      final dir = await Directory.systemTemp.createTemp('gamevault_ratings_');
      addTearDown(() => dir.delete(recursive: true));
      final date = DateTime.utc(2026, 12, 1);
      var clock = date;
      var offline = false;
      var calls = 0;
      final providers = RatingProviders(
        itad: (_) async {
          calls++;
          if (offline) throw const RatingFailure(RatingIssue.temporary);
          return critic();
        },
        igdb: (target) async => target.steamId == 1 ? community() : null,
      );
      final c = RatingsController(dir, providers, now: () => clock);
      final g = game(1);
      final first = c.refresh(g);
      expect(identical(first, c.refresh(g, force: true)), isTrue);
      await first;
      await c.refresh(g);
      expect(calls, 1);
      offline = true;
      clock = date.add(const Duration(days: 2));
      await c.refreshLibrary([g, game(2)], force: true);
      expect(c.rating(g, RatingKind.pcCritic)?.score, 84);
      expect(c.rating(g, RatingKind.community)?.score, 81.231);
      expect(c.slot(g, RatingKind.pcCritic)?.issue, RatingIssue.temporary);
      expect(c.slot(game(2), RatingKind.community)?.rating, isNull);
      await c.close();
      c.dispose();
      final reopened = RatingsController(
        dir,
        RatingProviders(),
        now: () => clock,
      );
      await reopened.load();
      expect(reopened.rating(g, RatingKind.pcCritic)?.score, 84);
      expect(reopened.rating(g, RatingKind.community)?.votes, 17);
      expect(await File('${dir.path}/vault.json').exists(), isFalse);
      clock = date.add(const Duration(days: 31));
      expect(reopened.rating(g, RatingKind.pcCritic), isNull);
      await reopened.close();
      reopened.dispose();
    },
  );

  test(
    'unknown cache schema stays intact and network refresh still works',
    () async {
      final dir = await Directory.systemTemp.createTemp('gamevault_ratings_');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/ratings_cache.json');
      const future = '{"version":9,"games":{}}';
      await file.writeAsString(future);
      final c = RatingsController(
        dir,
        RatingProviders(itad: (_) async => critic()),
        now: () => DateTime.utc(2026, 12, 1),
      );
      await c.refresh(game(10));
      expect(c.cacheFailed, isTrue);
      expect(c.rating(game(10), RatingKind.pcCritic)?.score, 84);
      expect(await file.readAsString(), future);
      await c.close();
      c.dispose();
    },
  );

  test(
    'library rating sorts leave unavailable entries last and filters compose',
    () {
      final games = [game(1, 'Alpha'), game(2, 'Beta'), game(3, 'Gamma')];
      double? rating(VaultGame game, RatingKind kind) =>
          switch ((game.appId, kind)) {
            (1, RatingKind.pcCritic) => 50,
            (2, RatingKind.pcCritic) => 70,
            (2, RatingKind.community) => 35,
            (1, RatingKind.community) => 80,
            _ => null,
          };
      List<int> ids(
        LibrarySort sort, [
        LibraryRatingFilter filter = LibraryRatingFilter.all,
      ]) => queryLibrary(
        games,
        lastPlayed: (_) => null,
        sort: sort,
        rating: rating,
        ratingFilter: filter,
      ).map((g) => g.appId).toList();
      expect(ids(LibrarySort.criticLow), [1, 2, 3]);
      expect(ids(LibrarySort.criticHigh), [2, 1, 3]);
      expect(ids(LibrarySort.communityHigh), [1, 2, 3]);
      expect(ids(LibrarySort.communityLow), [2, 1, 3]);
      expect(ids(LibrarySort.communityHigh, LibraryRatingFilter.community), [
        1,
        2,
      ]);
      expect(ids(LibrarySort.criticHigh, LibraryRatingFilter.critic), [2, 1]);
      expect(ids(LibrarySort.criticLow, LibraryRatingFilter.missingCritic), [
        3,
      ]);
      expect(
        ids(LibrarySort.communityHigh, LibraryRatingFilter.missingCommunity),
        [3],
      );
      expect(ids(LibrarySort.communityLow, LibraryRatingFilter.unrated), [3]);
      expect(
        queryLibrary(
          [
            game(1, 'Common alpha').copy(favorite: true),
            game(
              2,
              'Common beta',
            ).copy(favorite: true, status: GameStatus.playing),
            game(3, 'Other').copy(favorite: true),
            game(4, 'Common delta'),
          ],
          search: 'common',
          status: GameStatus.backlog,
          favorites: true,
          sort: LibrarySort.criticHigh,
          lastPlayed: (_) => null,
          rating: rating,
          ratingFilter: LibraryRatingFilter.critic,
        ).map((g) => g.appId),
        [1],
      );
    },
  );

  testWidgets(
    'rating cards remain readable at narrow widths and show missing data',
    (tester) async {
      for (final width in [180.0, 285.0, 440.0]) {
        for (final theme in [ThemeData.dark(), ThemeData.light()]) {
          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              home: Scaffold(
                body: Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    width: width,
                    child: GameRatings(game: game(1), controller: null),
                  ),
                ),
              ),
            ),
          );
          expect(find.text('Metacritic'), findsOneWidget);
          expect(find.text('IGDB Community'), findsOneWidget);
          expect(find.text('N/A'), findsNWidgets(2));
          expect(tester.takeException(), isNull);
        }
      }
    },
  );
}
