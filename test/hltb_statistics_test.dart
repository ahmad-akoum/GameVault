import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gamevault/models/completion.dart';
import 'package:gamevault/services/completion_provider.dart';
import 'package:gamevault/services/hltb_completion.dart';
import 'package:gamevault/services/hltb_provider.dart';
import 'package:gamevault/services/hltb_statistics.dart';
import 'package:gamevault/services/local_store.dart';
import 'package:gamevault/ui/completion_page.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'completion_test.dart' show card, input, textIn, vault;

String page(Map<String, Object?> record) {
  final data = jsonEncode({
    'props': {
      'pageProps': {
        'game': {
          'data': {
            'game': [record],
            'relationships': [
              {'game_id': 5, 'comp_main_h': 9999},
            ],
          },
        },
      },
    },
  });
  return '<script id="__NEXT_DATA__" type="application/json">$data</script>';
}

const record = {
  'game_id': 44,
  'comp_main_count': 16,
  'comp_main_avg': 7200,
  'comp_main_med': 3600,
  'comp_main_l': 2400,
  'comp_main_h': 10800,
  'comp_plus_count': 8,
  'comp_plus_avg': 18000,
  'comp_plus_med': 14400,
  'comp_plus_l': 9000,
  'comp_plus_h': 21600,
  'comp_100_count': 3,
  'comp_100_avg': 28800,
  'comp_100_med': 25200,
  'comp_100_l': 13500,
  'comp_100_h': 32400,
};

void main() {
  test(
    'exact game only, unavailable categories and invalid fields stay absent',
    () {
      expect(parseHltbStatistics(page(record), 5), isEmpty);
      expect(
        parseHltbStatistics('<script id="__NEXT_DATA__">{</script>', 44),
        isEmpty,
      );
      final stats = parseHltbStatistics(
        page({
          ...record,
          'comp_main_count': 0,
          'comp_plus_l': null,
          'comp_plus_med': -3,
          'comp_100_h': 0,
        }),
        44,
      );
      expect(stats[CompletionCategory.main], isNull);
      expect(stats[CompletionCategory.extras]!.rushed, isNull);
      expect(stats[CompletionCategory.extras]!.median, isNull);
      expect(
        stats[CompletionCategory.extras]!.leisure,
        const Duration(hours: 6),
      );
      expect(stats[CompletionCategory.complete]!.leisure, isNull);
    },
  );

  test(
    'coalesces exact IDs and suppresses canceled or malformed requests',
    () async {
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        expect(request.url.toString(), 'https://howlongtobeat.com/game/44');
        expect(request.followRedirects, isFalse);
        return http.Response(page(record), 200);
      });
      addTearDown(client.close);
      final provider = WebsiteHltbProvider(client: client);
      final results = await Future.wait([
        provider.statistics(44, canceled: () => false),
        provider.statistics(44, canceled: () => false),
        provider.statistics(1, canceled: () => true),
        provider.statistics(-1, canceled: () => false),
      ]);
      expect(calls, 1);
      expect(results[1], same(results.first));
      expect(results[2], isEmpty);
      expect(results[3], isEmpty);
    },
  );

  test(
    'detail rate limit blocks further profile requests through the same queue',
    () async {
      var calls = 0;
      final client = MockClient((_) async {
        calls++;
        return http.Response('', 429);
      });
      addTearDown(client.close);
      final provider = WebsiteHltbProvider(client: client);
      expect(await provider.statistics(44, canceled: () => false), isEmpty);
      await expectLater(
        provider.search('Example'),
        throwsA(isA<HltbFailure>()),
      );
      expect(calls, 1);
    },
  );

  testWidgets(
    'only selected game loads, all three cards show independent details',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1920, 1080);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final paths = <String>[];
      final client = MockClient((request) async {
        paths.add(request.url.path);
        if (request.url.path == '/game/44') {
          return http.Response(page(record), 200);
        }
        if (request.method == 'GET') {
          return http.Response('{"token":"test"}', 200);
        }
        return http.Response(
          '{"data":[{"game_id":44,"game_name":"Example","comp_main":3600,"comp_main_count":16},{"game_id":5,"game_name":"Example DLC"}]}',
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
      await t.enterText(input, 'Example');
      await t.pumpAndSettle();
      expect(paths, isEmpty);
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      await t.pump(const Duration(seconds: 1));
      await t.pumpAndSettle();
      for (final (name, avg, med, rush, leisure, count) in [
        ('main', '2h', '1h', '40m', '3h', 16),
        ('extras', '5h', '4h', '2h 30m', '6h', 8),
        ('complete', '8h', '7h', '3h 45m', '9h', 3),
      ]) {
        final view = card(name);
        expect(textIn(view, 'Leisure  $leisure'), findsOneWidget);
        await t.tap(view);
        await t.pumpAndSettle();
        expect(textIn(view, avg), findsNWidgets(2));
        for (final value in [med, rush, leisure, '$count players']) {
          expect(textIn(view, value), findsOneWidget);
        }
      }
      expect(paths, ['/api/search/site/init', '/api/search/site', '/game/44']);
      final cached = await provider.search('Example', CompletionCancellation());
      expect(
        cached.first.stats[CompletionCategory.main]!.average,
        const Duration(hours: 1),
      );
    },
  );
}
