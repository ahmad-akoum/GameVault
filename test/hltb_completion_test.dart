import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gamevault/models/completion.dart';
import 'package:gamevault/models/game.dart';
import 'package:gamevault/services/catalog_rank.dart';
import 'package:gamevault/services/completion_provider.dart';
import 'package:gamevault/services/hltb_completion.dart';
import 'package:gamevault/services/hltb_provider.dart';
import 'package:gamevault/services/local_store.dart';
import 'package:gamevault/services/rating_providers.dart';
import 'package:gamevault/services/steam_scanner.dart';
import 'package:gamevault/state/vault_controller.dart';
import 'package:gamevault/ui/completion_details.dart';
import 'package:gamevault/ui/completion_page.dart';
import 'package:gamevault/ui/vault_shell.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'completion_test.dart' show card, input, vault;
import 'services_test.dart' show TestHltb, TestMetadata;

void main() {
  testWidgets('standalone submits the actual profile request without a game', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1920, 1080);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    var requests = 0;
    final client = MockClient((request) async {
      requests++;
      if (request.url.path == '/game/84') {
        return http.Response('<title>Client Challenge</title>', 200);
      }
      if (request.method == 'GET') {
        return http.Response('{"token":"test"}', 200);
      }
      expect(jsonDecode(request.body)['searchTerms'], [
        'Outside',
        'the',
        'vault',
      ]);
      return http.Response(
        '{"data":[{"game_id":84,"game_name":"Outside the vault II",'
        '"comp_main":5400,"comp_main_count":7,"comp_plus":7200,'
        '"comp_plus_count":8,"comp_100":0,"comp_100_count":0}]}',
        200,
      );
    });
    addTearDown(client.close);
    final provider = HltbCompletionProvider(
      WebsiteHltbProvider(client: client),
    );
    final controller = vault(LocalStore(Directory.systemTemp), provider)
      ..initialized = true;
    addTearDown(controller.dispose);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(body: CompletionPage(controller: controller)),
      ),
    );
    await t.enterText(input, 'Outside the vault');
    await t.pumpAndSettle();
    expect(requests, 0);
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();
    expect(requests, 3);
    expect(find.text('Outside the vault II'), findsNWidgets(2));
    final stats = provider.localResult((provider: 'hltb', id: '84'))!.stats;
    expect(
      stats[CompletionCategory.main]!.average,
      const Duration(minutes: 90),
    );
    expect(stats[CompletionCategory.extras]!.average, const Duration(hours: 2));
    expect(stats[CompletionCategory.complete]!.average, isNull);
    expect(stats[CompletionCategory.main]!.leisure, isNull);
    expect(stats[CompletionCategory.main]!.submissions, 7);
    expect(stats[CompletionCategory.extras]!.submissions, 8);
    expect(stats[CompletionCategory.complete]!.submissions, 0);
    await t.tap(card('main'));
    await t.pumpAndSettle();
    expect(find.text('Submissions'), findsOneWidget);
    expect(find.text('7 players'), findsOneWidget);
    expect(controller.games, isEmpty);
  });

  test(
    'artwork matches the exact release and stays separate from stats',
    () async {
      final artwork = [
        _result('score-igdb', '39', 'The Remake', 2020, 'Main Game'),
        CompletionResult(
          _result('score-igdb', '42', 'The Remake', 2024, 'Remake').reference,
          coverUrl: 'https://images.igdb.com/portrait.jpg',
          heroUrl: 'https://images.igdb.com/landscape.jpg',
          developer: 'Studio name',
          sourceUrl: Uri.https('www.igdb.com', '/games/the-remake'),
        ),
      ];
      var httpCalls = 0;
      var artworkCalls = 0;
      final client = MockClient((request) async {
        httpCalls++;
        return request.method == 'GET'
            ? http.Response('{"token":"test"}', 200)
            : http.Response(
                '{"data":[{"game_id":84,"game_name":"The Remake",'
                '"release_world":2024,"comp_main":0,"comp_main_count":1,'
                '"comp_plus_count":2,"comp_100":0,"comp_100_count":0}]}',
                200,
              );
      });
      addTearDown(client.close);
      final provider = HltbCompletionProvider(
        WebsiteHltbProvider(client: client),
        searchArtwork: (_, _) async {
          artworkCalls++;
          return artwork;
        },
      );
      final result = (await provider.search(
        'The Remake',
        CompletionCancellation(),
      )).single;
      expect(result.reference.key, (provider: 'hltb', id: '84'));
      expect(result.reference.edition, 'Remake');
      expect(result.coverUrl, endsWith('/portrait.jpg'));
      expect(result.heroUrl, endsWith('/landscape.jpg'));
      expect(result.developer, 'Studio name');
      expect(result.artworkSource!.host, 'www.igdb.com');
      expect(result.stats[CompletionCategory.main]!.average, Duration.zero);
      expect(result.stats[CompletionCategory.extras]!.average, isNull);
      expect(result.stats[CompletionCategory.extras]!.submissions, 2);
      expect(result.stats[CompletionCategory.complete]!.average, isNull);
      final again = await provider.search(
        'the  remake',
        CompletionCancellation(),
      );
      expect(again.single.reference.key, result.reference.key);
      expect(httpCalls, 2);
      expect(artworkCalls, 1);

      final original = const HltbEntry(
        id: 84,
        title: 'The Remake',
        mainSubmissions: 1,
        completeSubmissions: 0,
        reportedZeroAverages: {'main'},
      );
      final roundTrip = HltbEntry.fromJson(original.toJson());
      final times = completionFromHltbEntry(roundTrip).stats;
      expect(times[CompletionCategory.main]!.average, Duration.zero);
      expect(times[CompletionCategory.complete]!.submissions, 0);
    },
  );

  testWidgets('catalogs hand off both ways without swapping editions or IDs', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1920, 1080);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final scores = _Catalog('score-rawg', isHltb: false);
    final hltb = _Catalog('hltb', isHltb: true);
    final controller = VaultController(
      store: LocalStore(Directory.systemTemp),
      scanner: SteamScanner(installationRoots: () async => []),
      metadata: TestMetadata(),
      hltb: TestHltb(),
      completionProvider: hltb,
      scoresProvider: scores,
    )..initialized = true;
    addTearDown(controller.dispose);
    await t.pumpWidget(MaterialApp(home: VaultShell(controller: controller)));

    Future<void> go(int index) async {
      await t.tap(find.byKey(ValueKey('destination-$index')));
      await t.pumpAndSettle();
    }

    CompletionReference selected() => t
        .widget<CompletionDetails>(find.byType(CompletionDetails))
        .result
        .reference;

    await go(10);
    await t.enterText(input, 'Star Sailor');
    await t.pumpAndSettle();
    expect(selected().key, (provider: 'score-rawg', id: 'base'));
    await go(9);
    expect(selected().key, (provider: 'hltb', id: 'h-base'));
    await t.tap(find.text('Star Sailor: Blue Seas'));
    await t.pumpAndSettle();
    expect(selected().key, (provider: 'hltb', id: 'h-dlc'));
    await go(10);
    expect(selected().key, (provider: 'score-rawg', id: 'dlc'));
    expect(scores.searches, ['Star Sailor']);
    await go(9);
    expect(selected().key, (provider: 'hltb', id: 'h-dlc'));
    expect(hltb.searches, ['Star Sailor']);

    await t.enterText(input, 'Unshared Edition');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(selected().title, 'Unshared Edition');
    await go(10);
    expect(find.byType(CompletionDetails), findsNothing);
    expect(find.text('Choose the matching edition'), findsOneWidget);
    await t.tap(find.text('Star Sailor: Blue Seas'));
    await t.pumpAndSettle();
    expect(selected().key, (provider: 'score-rawg', id: 'dlc'));
  });

  testWidgets('public navigation omits both standalone catalogs', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1600, 900);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final controller = vault(
      LocalStore(Directory.systemTemp),
      const UnavailableCompletionProvider(),
    )..initialized = true;
    addTearDown(controller.dispose);
    await t.pumpWidget(
      MaterialApp(
        home: VaultShell(
          controller: controller,
          showStandaloneCompletion: false,
        ),
      ),
    );
    expect(find.byKey(const ValueKey('destination-9')), findsNothing);
    expect(find.byKey(const ValueKey('destination-10')), findsNothing);
    expect(find.text('Statistics'), findsOneWidget);
    expect(find.text('Storage Overview'), findsOneWidget);
  });

  test('cinematic artwork ignores logos and portrait assets', () async {
    final client = MockClient((r) async {
      if (r.url.host == 'id.twitch.tv') {
        return http.Response(
          '{"access_token":"test-token","expires_in":300}',
          200,
        );
      }
      expect(r.url.path, '/v4/games');
      expect(r.body, contains('artworks.image_type.name'));
      return http.Response(
        '[{"id":7,"name":"A Game","slug":"a-game",'
        '"cover":{"image_id":"portrait"},'
        '"artworks":[{"image_id":"logo","width":1500,"height":700,'
        '"image_type":{"name":"Game Logo"}},'
        '{"image_id":"vertical","width":900,"height":1200}],'
        '"screenshots":[{"image_id":"wide","width":1920,"height":1080}]}]',
        200,
      );
    });
    addTearDown(client.close);
    final catalog = PersonalScoresProvider(
      RatingApi(client, {
        'igdb-client-id': 'test',
        'igdb-client-secret': 'test',
      }),
    );
    final result = (await catalog.searchArtwork(
      'A Game',
      CompletionCancellation(),
    )).single;
    expect(result.coverUrl, endsWith('/portrait.jpg'));
    expect(result.heroUrl, endsWith('/wide.jpg'));
  });

  test(
    'selecting artwork-missing DLC retries only its exact artwork',
    () async {
      var completionRequests = 0;
      final titles = <String>[];
      final client = MockClient((request) async {
        completionRequests++;
        return request.method == 'GET'
            ? http.Response('{"token":"test"}', 200)
            : http.Response(
                '{"data":[{"game_id":22,"game_name":"Star Sailor: Blue Seas",'
                '"game_type":"dlc","release_world":2024,"comp_main":5400,'
                '"comp_main_count":7}]}',
                200,
              );
      });
      addTearDown(client.close);
      final provider = HltbCompletionProvider(
        WebsiteHltbProvider(client: client),
        searchArtwork: (title, _) async {
          titles.add(title);
          if (title == 'Star Sailor') {
            return [_result('score-igdb', '1', title, 2023, 'Main Game')];
          }
          return [
            CompletionResult(
              _result('score-igdb', '2', title, 2024, 'Expansion').reference,
              coverUrl: 'https://images.igdb.com/dlc-cover.jpg',
              heroUrl: 'https://images.igdb.com/dlc-banner.jpg',
            ),
          ];
        },
      );
      final original = (await provider.search(
        'Star Sailor',
        CompletionCancellation(),
      )).single;
      expect(original.heroUrl, isNull);
      final resolved = (await provider.resolve(
        original.reference,
        CompletionCancellation(),
      ))!;
      expect(resolved.coverUrl, endsWith('/dlc-cover.jpg'));
      expect(resolved.heroUrl, endsWith('/dlc-banner.jpg'));
      expect(resolved.reference.key, original.reference.key);
      expect(resolved.stats[CompletionCategory.main]!.submissions, 7);
      expect(
        resolved.stats[CompletionCategory.main]!.average,
        const Duration(minutes: 90),
      );
      expect(
        await provider.resolve(original.reference, CompletionCancellation()),
        same(resolved),
      );
      expect(completionRequests, 2);
      expect(titles, ['Star Sailor', 'Star Sailor: Blue Seas']);
    },
  );

  test('a missing expansion banner reuses its own score artwork only', () {
    const reference = HltbEntry(
      id: 2,
      title: 'Star Sailor: Blue Seas',
      year: 2024,
      catalogType: 'dlc',
    );
    final result = completionFromHltbEntry(
      reference,
      artwork: [
        CompletionResult(
          _result(
            'score-igdb',
            '2',
            reference.title,
            2024,
            'Expansion',
          ).reference,
          coverUrl: 'https://images.igdb.com/dlc-portrait.jpg',
        ),
        CompletionResult(
          _result(
            'score-rawg',
            '1',
            'Star Sailor',
            2023,
            'Main Game',
          ).reference,
          heroUrl: 'https://media.rawg.io/base.jpg',
        ),
        CompletionResult(
          _result(
            'score-rawg',
            '2',
            reference.title,
            2024,
            'Expansion',
          ).reference,
          heroUrl: 'https://media.rawg.io/dlc-wide.jpg',
        ),
      ],
    );
    expect(result.coverUrl, endsWith('/dlc-portrait.jpg'));
    expect(result.heroUrl, endsWith('/dlc-wide.jpg'));
    expect(result.reference.provider, 'hltb');
  });

  test('complete prefix tokens and a title subtitle beat partial tokens', () {
    final expected = _result(
      'score-rawg',
      '1',
      'S.T.A.L.K.E.R. 2: Heart of Chornobyl',
      2024,
      'Main Game',
    );
    final corpus = [
      _result('score-rawg', '2', 'Stalker 2D', 2022, null),
      _result('score-rawg', '3', 'Stalker 2 mode', 2021, null),
      _result(
        'score-rawg',
        '4',
        'S.T.A.L.K.E.R. 2: Cost of Hope',
        2026,
        'Expansion',
      ),
      expected,
    ];
    for (final query in [
      'stalker 2',
      's.t.a.l.k.e.r. 2',
      'stalker 2 heart of chornobyl',
    ]) {
      final ranked = rankCatalog(query, corpus);
      expect(ranked.first, expected);
      expect(ranked, unorderedEquals(corpus));
    }
    expect(
      exactCatalogMatch(expected.reference.identity, corpus.take(3)),
      isNull,
    );
  });

  test('website cooldown and cancellation apply to both consumers', () async {
    final response = Completer<http.Response>();
    var requests = 0;
    final client = MockClient((_) {
      requests++;
      return response.future;
    });
    addTearDown(client.close);
    final website = WebsiteHltbProvider(client: client);
    final adapter = HltbCompletionProvider(website);
    final original = website.search('Profile');
    final canceled = CompletionCancellation();
    final obsolete = adapter.search('Obsolete', canceled);
    canceled.cancel();
    final standalone = adapter.search('Standalone', CompletionCancellation());
    final checkProfile = expectLater(original, throwsA(isA<HltbFailure>()));
    final checkStandalone = expectLater(
      standalone,
      throwsA(CompletionFailure.rateLimited),
    );
    response.complete(http.Response('', 429));
    await checkProfile;
    await checkStandalone;
    expect(await obsolete, isEmpty);
    expect(requests, 1);
  });
}

CompletionResult _result(
  String provider,
  String id,
  String title,
  int year,
  String? edition,
) => CompletionResult(
  CompletionReference(
    provider: provider,
    id: id,
    title: title,
    year: year,
    edition: edition,
  ),
);

class _Catalog extends CompletionProvider {
  _Catalog(this.id, {required this.isHltb});
  @override
  final String id;
  final bool isHltb;
  final searches = <String>[];
  @override
  String get label => id;
  @override
  CompletionAccess get access => CompletionAccess.authorized;
  @override
  bool get canSaveIdentity => true;
  @override
  bool get requiresSubmit => isHltb;
  @override
  Future<List<CompletionResult>> search(
    String title,
    CompletionCancellation canceled,
  ) async {
    searches.add(title);
    final prefix = isHltb ? 'h-' : '';
    if (title == 'Unshared Edition' && isHltb) {
      return [_result(id, 'h-other', title, 2025, 'Remaster')];
    }
    return [
      _result(id, '${prefix}base', 'Star Sailor', 2023, 'Main Game'),
      _result(
        id,
        '${prefix}dlc',
        'Star Sailor: Blue Seas',
        2024,
        isHltb ? 'DLC' : 'Expansion',
      ),
    ];
  }
}
