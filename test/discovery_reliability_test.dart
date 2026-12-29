import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gamevault/models/completion.dart';
import 'package:gamevault/services/catalog_rank.dart';
import 'package:gamevault/services/completion_provider.dart';
import 'package:gamevault/services/rating_providers.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test(
    'numbered aliases expand before search without changing identities',
    () async {
      const queries = {
        'GTA 6': 'Grand Theft Auto VI',
        'gta5': 'Grand Theft Auto V',
        'RDR2': 'Red Dead Redemption 2',
        'FF7': 'Final Fantasy VII',
        'FFVII Remake': 'Final Fantasy VII Remake',
        'Final Fantasy 7 Rebirth': 'Final Fantasy VII Rebirth',
        'RDR II': 'Red Dead Redemption 2',
        'S.T.A.L.K.E.R. 2': 'S.T.A.L.K.E.R. 2',
        'FF7x': 'FF7x',
        'FF': 'FF',
      };
      for (final entry in queries.entries) {
        expect(scoreSearchQuery(entry.key), entry.value);
      }
      expect(sameCatalogTitle('FF7', 'Final Fantasy VII'), isFalse);
      final client = MockClient((request) async {
        expect(request.url.queryParameters['search'], 'Grand Theft Auto VI');
        return http.Response(
          jsonEncode({
            'results': [
              {'id': 1, 'slug': 'six', 'name': 'Race 6'},
              {
                'id': 2,
                'slug': 'deluxe',
                'name': 'Grand Theft Auto VI: Deluxe Edition',
              },
              {'id': 3, 'slug': 'unreleased', 'name': 'Grand Theft Auto VI'},
              {
                'id': 4,
                'slug': 'exact',
                'name': 'Grand Theft Auto VI',
                'released': '2026-01-01',
              },
            ],
          }),
          200,
        );
      });
      addTearDown(client.close);
      final catalog = PersonalScoresProvider(
        RatingApi(client, {'rawg-key': 'fixture'}),
      );
      final results = await catalog.search('GTA 6', CompletionCancellation());
      expect(results.first.reference.id, '4');
      expect(results.length, 4);
    },
  );

  test(
    'year suffix on original ranks ahead of a bare remake for a base query',
    () async {
      final client = MockClient(
        (request) async => http.Response(
          jsonEncode({
            'results': [
              {
                'id': 1,
                'slug': 'story-vii-remake',
                'name': 'Story VII',
                'released': '2020-01-01',
              },
              {
                'id': 2,
                'slug': 'story-vii',
                'name': 'Story VII (1997)',
                'released': '1997-01-01',
              },
            ],
          }),
          200,
        ),
      );
      addTearDown(client.close);
      final provider = PersonalScoresProvider(
        RatingApi(client, {'rawg-key': 'fixture'}, spacing: Duration.zero),
      );
      final base = await provider.search('Story 7', CompletionCancellation());
      expect(base.first.reference.year, 1997);
      expect(base.last.reference.edition, 'Remake');
      final remake = await provider.search(
        'Story VII Remake',
        CompletionCancellation(),
      );
      expect(remake.first.reference.year, 2020);
    },
  );

  test('Saved batches portraits and isolates same-title releases', () async {
    var reads = 0;
    final client = MockClient((r) async {
      if (r.url.host == 'id.twitch.tv') {
        return http.Response(
          '{"access_token":"fixture","expires_in":300}',
          200,
        );
      }
      expect(r.url.path, '/v4/games');
      expect(r.body, contains('where name = ("Arc")'));
      reads++;
      return http.Response(
        '[{"id":3,"name":"Arc","slug":"arc","first_release_date":1577836800,"cover":{"image_id":"new"}}]',
        200,
      );
    });
    addTearDown(client.close);
    final catalog = PersonalScoresProvider(
      RatingApi(client, {
        'igdb-client-id': 'fixture',
        'igdb-client-secret': 'fixture',
        'rawg-key': 'fixture',
      }, spacing: Duration.zero),
    );
    const remake = CompletionReference(
      provider: 'score-rawg',
      id: '55',
      title: 'Arc (2020)',
      year: 2020,
    );
    const original = CompletionReference(
      provider: 'score-rawg',
      id: '52',
      title: 'Arc',
      year: 2009,
    );
    final cancel = CompletionCancellation();
    expect(await catalog.savedArtwork([original, remake], cancel), isTrue);
    expect(catalog.localResult(original.key), isNull);
    expect(catalog.localResult(remake.key)?.coverUrl, endsWith('new.jpg'));
    expect(await catalog.savedArtwork([remake], cancel), isFalse);
    expect(reads, 1);
  });

  test(
    'saved selection gets distinct remake art once without a Steam release',
    () async {
      int images = 0;
      final client = MockClient((req) async {
        if (req.url.host == 'id.twitch.tv') {
          return http.Response(
            '{"access_token":"fixture","expires_in":300}',
            200,
          );
        }
        if (req.url.host == 'api.igdb.com') {
          expect(req.body, contains('search "Arc"'));
          images++;
          return http.Response(
            jsonEncode([
              for (final year in [2009, 2020])
                {
                  'id': year,
                  'name': 'Arc',
                  'slug': 'arc-$year',
                  'first_release_date':
                      DateTime.utc(year).millisecondsSinceEpoch ~/ 1000,
                  'game_type': {'type': year == 2020 ? 'Remake' : 'Main Game'},
                  'cover': {'image_id': 'cover$year'},
                  'screenshots': [
                    {'image_id': 'wide$year', 'width': 1920, 'height': 1080},
                  ],
                },
            ]),
            200,
          );
        }
        if (req.url.path.endsWith('/stores')) {
          return http.Response('{"results":[]}', 200);
        }
        if (req.url.path == '/api/games') {
          return http.Response('{"results":[]}', 200);
        }
        expect(req.url.path, '/api/games/3');
        return http.Response(
          '{"name":"Arc (2020)","id":3,"slug":"arc-2020","released":"2020-11-01"}',
          200,
        );
      });
      addTearDown(client.close);
      final provider = PersonalScoresProvider(
        RatingApi(client, {
          'igdb-client-id': 'fixture',
          'igdb-client-secret': 'fixture',
          'rawg-key': 'fixture',
        }, spacing: Duration.zero),
      );
      const ref = CompletionReference(
        provider: 'score-rawg',
        id: '3',
        title: 'Arc (2020)',
        year: 2020,
      );
      final cancel = CompletionCancellation();
      final resolved = await provider.resolve(ref, cancel);
      expect(resolved?.coverUrl, endsWith('cover2020.jpg'));
      expect(resolved?.heroUrl, endsWith('wide2020.jpg'));
      expect(provider.localResult(ref.key)?.coverUrl, resolved?.coverUrl);
      expect(resolved?.artworkSource?.path, '/games/arc-2020');
      final art = await provider.searchArtwork('Arc', cancel);
      expect(art.length, 2);
      await provider.resolve(ref, cancel);
      expect(images, 1);
      expect(
        exactCatalogMatch(ref.identity, art.take(1), artwork: true),
        isNull,
      );
      expect(
        exactCatalogMatch(
          (title: 'Arc', year: null, edition: null),
          art,
          artwork: true,
        ),
        isNull,
      );
      expect(
        exactCatalogMatch(
          (title: 'Arc', year: 2020, edition: 'Expansion'),
          art,
          artwork: true,
        ),
        isNull,
      );
      expect(
        exactCatalogMatch(
          (title: 'Arc (2019)', year: 2020, edition: null),
          art,
          artwork: true,
        ),
        isNull,
      );
    },
  );
}
