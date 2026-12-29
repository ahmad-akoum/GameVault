import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gamevault/models/catalog_score.dart';
import 'package:gamevault/models/completion.dart';
import 'package:gamevault/services/completion_provider.dart';
import 'package:gamevault/services/rating_providers.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const original = CompletionReference(
  provider: 'score-rawg',
  id: '81',
  title: 'Crater (2020)',
  year: 2020,
);
const expansion = CompletionReference(
  provider: 'score-rawg',
  id: '82',
  title: 'Crater: Dawn',
  year: 2022,
);

Map<String, Object> score(int platform, String path, {int value = 90}) => {
  'platform': {'platform': platform},
  'metascore': value,
  'url': 'https://www.metacritic.com/game/$path',
};

PersonalScoresProvider catalog(
  List<Map<String, Object>> consoleRows, {
  void Function()? onDetails,
}) => PersonalScoresProvider(
  RatingApi(
    MockClient((req) async {
      expect(req.url.host, 'api.rawg.io');
      final path = req.url.path;
      final ref = path.contains('/82') ? expansion : original;
      final game = {
        'id': int.parse(ref.id),
        'name': ref.title,
        'released': '${ref.year}-04-21',
        'slug': ref == original ? 'crater-2020' : 'crater-dawn',
        'metacritic': 99,
      };
      if (path == '/api/games') {
        return http.Response(
          jsonEncode({
            'results': [game],
          }),
          200,
        );
      }
      if (path.endsWith('/stores')) {
        return http.Response('{"results":[]}', 200);
      }
      onDetails?.call();
      return http.Response(
        jsonEncode({
          ...game,
          'metacritic_platforms': [
            if (ref == original) score(4, 'pc/crater-2020', value: 93),
            ...consoleRows,
          ],
        }),
        200,
      );
    }),
    {'rawg-key': 'test'},
    spacing: Duration.zero,
  ),
);

void main() {
  test('selects and caches scores for distinct, verified platforms', () async {
    var details = 0;
    final provider = catalog([
      score(187, 'playstation-5/crater?ref=home'),
      score(187, 'crater/critic-reviews/?platform=playstation-5'),
      score(18, 'crater/?platform=playstation-4', value: 79),
    ], onDetails: () => details++);
    final search = await provider.search(
      'Crater (2020)',
      CompletionCancellation(),
    );
    expect(search.single.reference.key, original.key);
    for (var i = 0; i < 2; i++) {
      final result = await provider.resolve(
        search.single.reference,
        CompletionCancellation(),
      );
      final scores = result!.scores;
      expect(scores[CatalogScoreKind.pcCritic]?.value, 93);
      expect(scores[CatalogScoreKind.ps5Critic]?.value, 90);
      expect(scores[CatalogScoreKind.ps4Critic]?.value, 79);
      expect(
        scores[CatalogScoreKind.ps5Critic]?.source.toString(),
        'https://www.metacritic.com/game/crater/critic-reviews/?platform=playstation-5',
      );
      expect(
        scores[CatalogScoreKind.ps5Critic]?.via.toString(),
        'https://rawg.io/games/crater-2020',
      );
    }
    expect(details, 1);
  });

  test(
    'never uses the wrong console, cross-platform link or base game',
    () async {
      for (final rows in [
        [score(18, 'playstation-4/crater-dawn')],
        [score(187, 'playstation-4/crater-dawn')],
        [score(187, 'playstation-5/crater')],
        [score(187, 'crater-dawn')],
        [score(187, 'playstation-5/crater-dawn?platform=pc')],
        [score(187, 'crater-dawn/?platform=pc&platform=playstation-5')],
        [
          score(187, 'playstation-5/crater-dawn'),
          score(187, 'playstation-5/crater-dawn', value: 92),
        ],
      ]) {
        final result = await catalog(
          rows,
        ).resolve(expansion, CompletionCancellation());
        expect(result!.scores[CatalogScoreKind.ps5Critic], isNull);
        expect(result.scores[CatalogScoreKind.pcCritic], isNull);
      }
      final exact = await catalog([
        score(187, 'playstation-5/crater-dawn'),
      ]).resolve(expansion, CompletionCancellation());
      expect(exact!.scores[CatalogScoreKind.ps5Critic]?.value, 90);
    },
  );

  test(
    'rejects a conflicting release year without changing the PC lookup',
    () async {
      final result = await catalog([score(187, 'playstation-5/crater')])
          .resolve(
            const CompletionReference(
              provider: 'score-rawg',
              id: '81',
              title: 'Crater (2020)',
              year: 2009,
            ),
            CompletionCancellation(),
          );
      expect(result!.scores[CatalogScoreKind.ps5Critic], isNull);
      expect(result.scores[CatalogScoreKind.pcCritic]?.value, 93);
    },
  );
}
