import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gamevault/models/catalog_score.dart';
import 'package:gamevault/models/completion.dart';
import 'package:gamevault/services/completion_provider.dart';
import 'package:gamevault/services/rating_providers.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const game = CompletionReference(
  provider: 'score-rawg',
  id: '15',
  title: 'Crater: Dawn',
  year: 2024,
  edition: 'Expansion',
);
const other = CompletionReference(
  provider: 'score-rawg',
  id: '16',
  title: 'Other Game',
  year: 2024,
);
const exactCitation =
    '{{Cite Metacritic |id=crater-dawn |type=game |vgtype=playstation-5}}';
const pcCitation = '{{Cite Metacritic |id=crater-dawn |type=game |vgtype=pc}}';
const genericCitation =
    '{{cite web |url=https://www.metacritic.com/game/crater-dawn/}}';
const ps5Citation =
    '{{cite web |url=https://www.metacritic.com/game/crater-dawn/critic-reviews/?platform=playstation-5}}';

String wiki(
  String score, {
  String platform = '{{ubl|[[Windows]]|[[PlayStation 5]]}}',
  int year = 2024,
}) =>
    '''
{{Infobox video game
| platforms = $platform
| released = {{ubl|February 2, $year|February 2, 2025}}
}}
Lead material.<ref name="score">$genericCitation</ref>
{{Video game reviews
| MC = $score
| IGN = 8/10
}}
''';

http.Response revision(
  String content, {
  String title = 'Crater Dawn',
  bool disambiguation = false,
}) => http.Response(
  jsonEncode({
    'query': {
      'pages': [
        {
          'ns': 0,
          'title': title,
          if (disambiguation) 'pageprops': {'disambiguation': ''},
          'revisions': [
            {
              'revid': 444,
              'slots': {
                'main': {'content': content},
              },
            },
          ],
        },
      ],
    },
  }),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

PersonalScoresProvider provider(
  Future<http.Response> Function(http.Request) call,
) => PersonalScoresProvider(
  RatingApi(MockClient(call), {'rawg-key': 'fixture'}),
);

void main() {
  const titleCase = CompletionReference(
    provider: 'score-rawg',
    id: '22',
    title: 'Crater: Dawn Of The Moon II',
    year: 2024,
  );
  const article = 'Crater: Dawn of the Moon II';
  const citation =
      '{{cite web |url=https://www.metacritic.com/game/crater-dawn-of-the-moon-ii/critic-reviews/?platform=playstation-5}}';

  test(
    'PS5 batches English title casing and keeps the exact citation',
    () async {
      var calls = 0;
      final catalog = provider((request) async {
        calls++;
        final titles = request.url.queryParameters['titles']!.split('|');
        expect(titles.first, titleCase.title);
        expect(titles, contains(article));
        return revision(
          wiki('(PS5) 81/100<ref>$citation</ref>'),
          title: article,
        );
      });
      for (var i = 0; i < 2; i++) {
        final score = await catalog.ps5Metascore(
          titleCase,
          CompletionCancellation(),
        );
        expect(score?.value, 81);
        expect(score?.source.queryParameters['platform'], 'playstation-5');
        expect(score?.via?.queryParameters['oldid'], '444');
      }
      expect(calls, 1);
    },
  );

  test(
    'PS5 title casing cannot relax release, edition or platform checks',
    () async {
      for (final response in [
        revision(
          wiki('(PS5) 81/100<ref>$citation</ref>', year: 2023),
          title: article,
        ),
        revision(
          wiki('(PS5) 81/100<ref>$citation</ref>'),
          title: '$article Remastered',
        ),
        revision(
          wiki(
            '(PS5) 81/100<ref>${citation.replaceFirst('playstation-5', 'pc')}</ref>',
          ),
          title: article,
        ),
      ]) {
        final catalog = provider((_) async => response);
        expect(
          await catalog.ps5Metascore(titleCase, CompletionCancellation()),
          isNull,
        );
      }
    },
  );

  test('PS4 keeps its original title request', () async {
    String? requested;
    final catalog = provider((request) async {
      requested = request.url.queryParameters['titles'];
      return revision(wiki('(PS5) 81/100<ref>$citation</ref>'), title: article);
    });
    expect(
      await catalog.playStationMetascore(
        titleCase,
        MetacriticPlatform.ps4,
        CompletionCancellation(),
      ),
      isNull,
    );
    expect(requested!.split('|'), isNot(contains(article)));
  });

  test('different articles for both PS5 spellings remain ambiguous', () async {
    final first = revision(
      wiki('PS5: 81/100<ref>$citation</ref>'),
      title: titleCase.title,
    );
    final second = revision(
      wiki('PS5: 79/100<ref>$citation</ref>'),
      title: article,
    );
    final response = jsonDecode(first.body) as Map;
    response['query']['pages'].addAll(
      jsonDecode(second.body)['query']['pages'],
    );
    final catalog = provider(
      (_) async => http.Response(jsonEncode(response), 200),
    );
    expect(
      await catalog.ps5Metascore(titleCase, CompletionCancellation()),
      isNull,
    );
  });

  const ps4Citation =
      '{{cite web |url=https://www.metacritic.com/game/crater-dawn/critic-reviews/?platform=playstation-4}}';
  const xboxCitation =
      '{{cite web |url=https://www.metacritic.com/game/crater-dawn/critic-reviews/?platform=xbox-series-x}}';

  test(
    'console fallback caches and verifies each platform independently',
    () async {
      final catalog = provider(
        (_) async => revision(
          wiki(
            'PS4: 82/100<ref>$ps4Citation</ref><br>PS5: 91/100<ref>$ps5Citation</ref>',
            platform: '[[PlayStation 4]] and [[PlayStation 5]]',
          ),
        ),
      );
      final ps4 = await catalog.playStationMetascore(
        game,
        MetacriticPlatform.ps4,
        CompletionCancellation(),
      );
      final ps5 = await catalog.ps5Metascore(game, CompletionCancellation());
      expect(ps4?.value, 82);
      expect(ps4?.source.queryParameters['platform'], 'playstation-4');
      expect(ps5?.value, 91);
      expect(ps5?.source.queryParameters['platform'], 'playstation-5');
    },
  );

  test(
    'shared score requires an exact official citation for each platform',
    () async {
      for (final (row, expected) in [
        ('98/100<ref>$ps5Citation</ref><ref>$xboxCitation</ref>', 98),
        ('98/100<ref>$ps5Citation</ref><ref>$genericCitation</ref>', null),
        (
          '98/100<ref>$ps5Citation</ref><ref>${xboxCitation.replaceAll('crater-dawn', 'crater')}</ref>',
          null,
        ),
        ('98/100<ref>$xboxCitation</ref>', null),
      ]) {
        final catalog = provider((_) async => revision(wiki(row)));
        expect(
          (await catalog.ps5Metascore(game, CompletionCancellation()))?.value,
          expected,
        );
      }
    },
  );

  test('accepts a labeled PS5 value with its own exact named citation', () async {
    var reads = 0;
    final catalog = provider((request) async {
      reads++;
      expect(request.url.host, 'en.wikipedia.org');
      expect(request.url.path, '/w/api.php');
      expect(request.url.queryParameters['titles']!.split('|'), [
        game.title,
        'Crater: Dawn (video game)',
        'Crater: Dawn (2024 video game)',
      ]);
      expect(request.headers['user-agent'], contains('GameVault'));
      expect(request.url.toString(), isNot(contains('fixture')));
      return revision(
        wiki(
          'PS5: 94/100<ref name="score"/><br />PC: 89/100<ref>$pcCitation</ref>',
        ),
      );
    });
    final values = await Future.wait([
      catalog.ps5Metascore(game, CompletionCancellation()),
      catalog.ps5Metascore(game, CompletionCancellation()),
    ]);
    expect(values.map((score) => score?.value), [94, 94]);
    expect(values.first?.source.queryParameters['platform'], 'playstation-5');
    expect(
      values.first?.via.toString(),
      'https://en.wikipedia.org/w/index.php?oldid=444',
    );
    expect(reads, 1);
  });

  test('allows a PS5-only game with a scoped critic citation', () async {
    final catalog = provider(
      (_) async => revision(
        wiki('94/100<ref>$ps5Citation</ref>', platform: '[[PlayStation 5]]'),
      ),
    );
    expect(
      (await catalog.ps5Metascore(game, CompletionCancellation()))?.value,
      94,
    );
  });

  test('preserves citation boundaries across decorations, ports and DLC', () async {
    for (final markup in [
      wiki('PS5: 81/100{{Two pixel space}}<ref>$ps5Citation</ref>'),
      wiki('81/100 (PS5){{efn-la|Based on reviews}}<ref>$ps5Citation</ref>'),
      wiki('(PS5) 81/100<ref>$ps5Citation</ref>').replaceFirst(
        '{{Video game reviews',
        '{{Expand section}}{{Video game reviews',
      ),
      '${wiki('81/100<ref>$genericCitation</ref>').replaceFirst('| MC', '| title = PlayStation 5 version\n| MC')}\n{{Video game reviews|title=Windows version|MC=72/100<ref>$pcCitation</ref>}}',
      '${wiki('PS5: 81/100<ref>$ps5Citation</ref>')}\n{{Video game reviews|title=Expansion reception|MC=70/100<ref>$ps5Citation</ref>}}',
    ]) {
      final catalog = provider(
        (_) async => revision(markup, title: 'Crater Dawn (2024 video game)'),
      );
      expect(
        (await catalog.ps5Metascore(game, CompletionCancellation()))?.value,
        81,
      );
    }
  });

  test(
    'rejects stale year disambiguators and ambiguous or unrelated tables',
    () async {
      for (final page in [
        revision(
          wiki('PS5: 81/100<ref>$ps5Citation</ref>'),
          title: 'Crater Dawn (2002 video game)',
        ),
        revision(
          wiki(
            'PS5: 81/100<ref>$ps5Citation</ref>',
          ).replaceFirst('| MC', '| title = DLC\n| MC'),
        ),
        revision(
          '${wiki('PS5: 81/100<ref>$ps5Citation</ref>')}\n{{Video game reviews|MC=PS5: 70/100<ref>$ps5Citation</ref>}}',
        ),
        revision(wiki('81/100 (PS5)<ref>$pcCitation</ref>')),
      ]) {
        expect(
          await provider(
            (_) async => page,
          ).ps5Metascore(game, CompletionCancellation()),
          isNull,
        );
      }
    },
  );

  test(
    'cross-language lookup requires same entity and PS5-specific citation',
    () async {
      for (final entity in ['Q123', 'Q99']) {
        var calls = 0;
        final catalog = provider((request) async {
          final ru = request.url.host == 'ru.wikipedia.org';
          calls++;
          final markup = ru
              ? wiki('(PS5) 81/100<ref>$ps5Citation</ref>')
                    .replaceFirst('Infobox video game', 'Компьютерная игра')
                    .replaceFirst('platforms', 'платформа')
                    .replaceFirst('released', 'дата выпуска')
                    .replaceFirst('Video game reviews', 'Оценки игры')
              : wiki('PC: 83/100<ref>$pcCitation</ref>');
          final data = jsonDecode(
            utf8.decode(revision(markup, title: 'Crater: Dawn').bodyBytes),
          );
          data['query']['pages'][0]['pageprops'] = {
            'wikibase_item': ru ? entity : 'Q123',
          };
          return http.Response.bytes(utf8.encode(jsonEncode(data)), 200);
        });
        final score = await catalog.ps5Metascore(
          game,
          CompletionCancellation(),
        );
        expect(calls, 2);
        expect(score?.value, entity == 'Q123' ? 81 : null);
        if (score != null) expect(score.via?.host, 'ru.wikipedia.org');
      }
    },
  );

  test('unscoped port value needs an independent scoped percentage', () async {
    for (final platform in ['pc', 'playstation-5']) {
      final catalog = provider((r) async {
        final french = r.url.host == 'fr.wikipedia.org';
        final text = french
            ? """
{{Infobox Jeu vidéo|date=2024|plateforme=PlayStation 5}}
{{Infobox Notes de jeu vidéo|Metacritic=82 %<ref>{{Lien web|sous-titre=PlayStation 5 Critic Reviews|url=https://www.metacritic.com/game/crater-dawn/critic-reviews/?platform=$platform}}</ref>}}
"""
            : wiki(
                '91/100<ref>$genericCitation</ref>',
              ).replaceFirst('Infobox video game', 'Video game infobox');
        final data = jsonDecode(revision(text).body);
        data['query']['pages'][0]['pageprops'] = {'wikibase_item': 'Q123'};
        return http.Response.bytes(utf8.encode(jsonEncode(data)), 200);
      });
      final score = await catalog.ps5Metascore(game, CompletionCancellation());
      expect(score?.value, platform == 'pc' ? null : 82);
    }
  });

  test('cache entries are scoped to the verified catalog identity', () async {
    var calls = 0;
    final catalog = provider((_) async {
      calls++;
      return revision(wiki('PS5: 94/100<ref>$ps5Citation</ref>'));
    });
    const similar = CompletionReference(
      provider: 'score-rawg',
      id: '99',
      title: 'Crater: Dawn',
      year: 2024,
    );
    expect(
      await catalog.ps5Metascore(game, CompletionCancellation()),
      isNotNull,
    );
    expect(
      await catalog.ps5Metascore(similar, CompletionCancellation()),
      isNotNull,
    );
    expect(calls, 2);
  });

  test(
    'interprets the gaming platform of the Cite Metacritic template',
    () async {
      final catalog = provider(
        (_) async => revision(
          wiki(
            'PS5: 94/100{{efn|Based on 34 critic reviews}}<ref>$exactCitation</ref>',
          ),
        ),
      );
      expect(
        (await catalog.ps5Metascore(game, CompletionCancellation()))?.value,
        94,
      );
    },
  );

  test(
    'leaves N/A for wrong editions, citations, platforms, and conflicts',
    () async {
      const row = 'PS5: 94/100<ref>$ps5Citation</ref>';
      for (final response in [
        revision(wiki(row), title: 'Crater'),
        revision(wiki(row), disambiguation: true),
        revision(wiki(row, year: 2021)),
        revision(wiki('PS5: 94/100<ref>$pcCitation</ref>')),
        revision(wiki('PC: 94/100<ref>$ps5Citation</ref>')),
        revision(wiki('94/100<ref>$ps5Citation</ref>')),
        revision(wiki('PS5: 94/100')),
        revision(wiki('$row<br>PS5: 95/100<ref>$ps5Citation</ref>')),
        revision(wiki(row.replaceFirst('/game/crater-dawn/', '/game/crater/'))),
        revision(wiki(row.replaceFirst('critic-reviews/', 'user-reviews/'))),
        revision(
          wiki(row.replaceFirst('www.metacritic.com', 'unrelated.test')),
        ),
      ]) {
        final catalog = provider((_) async => response);
        expect(
          await catalog.ps5Metascore(game, CompletionCancellation()),
          isNull,
        );
      }
    },
  );

  test('cancellation before the queued lookup avoids a request', () async {
    final cancel = CompletionCancellation();
    final catalog = provider(
      (_) async => throw StateError('Unexpected request'),
    );
    final future = catalog.ps5Metascore(game, cancel);
    cancel.cancel();
    expect(await future, isNull);
  });

  test('respects a service-wide Retry-After on 503', () async {
    for (final hint in ['30', 'malformed']) {
      var calls = 0;
      final catalog = provider((_) async {
        calls++;
        return http.Response('', 503, headers: {'retry-after': hint});
      });
      expect(
        await catalog.ps5Metascore(game, CompletionCancellation()),
        isNull,
      );
      expect(
        await catalog.ps5Metascore(other, CompletionCancellation()),
        isNull,
      );
      expect(calls, 1);
    }
  });
}
