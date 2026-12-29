import 'dart:convert';
import 'dart:io' show HttpDate, HttpException;

import 'package:http/http.dart' as http;

import '../models/game_rating.dart';
import '../models/catalog_score.dart';
import '../models/completion.dart';
import 'completion_provider.dart';
import 'catalog_rank.dart';
import 'playstation_score_provider.dart';

part 'scores_api.dart';
part 'playstation_metascore.dart';
part 'wikipedia_metascore.dart';
part 'steam_metascore.dart';

typedef FetchRating = Future<GameRating?> Function(RatingTarget);

enum RatingIssue { credentials, temporary, rateLimited, badResponse, cache }

class RatingFailure implements Exception {
  const RatingFailure(this.issue);
  final RatingIssue issue;
}

class RatingProviders {
  RatingProviders({
    this.itad,
    this.rawg,
    this.igdb,
    this.steamStore,
    this.close,
  });
  final FetchRating? itad, rawg, igdb, steamStore;
  final void Function()? close;
  bool get criticConfigured =>
      itad != null || rawg != null || steamStore != null;

  Future<GameRating?> critic(
    RatingTarget target, {
    GameRating? previous,
    bool fallback = true,
  }) async {
    RatingFailure? primaryError;
    if (itad != null) {
      try {
        final primary = await itad!(target);
        if (primary != null) return primary;
      } on RatingFailure catch (e) {
        primaryError = e;
        if (previous?.provider == RatingProvider.isThereAnyDeal) rethrow;
      }
    }
    if (fallback) {
      for (final provider in [rawg, steamStore].nonNulls) {
        try {
          final score = await provider(target);
          if (score != null) return score;
        } on RatingFailure catch (e) {
          primaryError ??= e;
        }
      }
    }
    if (primaryError != null) throw primaryError;
    return null;
  }
}

class RatingApi {
  RatingApi(
    this.client,
    this.credentials, {
    this.spacing = const Duration(milliseconds: 350),
  });
  final http.Client client;
  final Map<String, String> credentials;
  final Duration spacing;
  final Map<String, DateTime> _lastCall = {};
  final Map<String, DateTime> _retryAfter = {};
  String? _igdbToken;
  DateTime? _igdbExpires;

  RatingProviders get providers => RatingProviders(
    itad: credentials.containsKey('itad-key') ? _itad : null,
    rawg: credentials.containsKey('rawg-key') ? _rawg : null,
    igdb:
        credentials.containsKey('igdb-client-id') &&
            credentials.containsKey('igdb-client-secret')
        ? _igdb
        : null,
    steamStore: _steamStoreMetascore,
    close: client.close,
  );

  Future<dynamic> _request(
    Uri uri, {
    Map<String, String>? headers,
    Object? body,
    bool respectServiceBackoff = false,
  }) async {
    final now = DateTime.now();
    final blocked = _retryAfter[uri.host];
    if (blocked != null && now.isBefore(blocked)) {
      throw const RatingFailure(RatingIssue.rateLimited);
    }
    final last = _lastCall[uri.host];
    if (last != null) {
      final delay = spacing - now.difference(last);
      if (!delay.isNegative) await Future<void>.delayed(delay);
    }
    _lastCall[uri.host] = DateTime.now();
    try {
      final request = http.Request(body == null ? 'GET' : 'POST', uri)
        ..followRedirects = false
        ..headers.addAll(headers ?? const {});
      if (body is Map<String, String>) request.bodyFields = body;
      if (body is String) request.body = body;
      final response = await client
          .send(request)
          .timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) {
        // Drain without logging the provider's response or credential-bearing URL.
        await response.stream.drain<void>().timeout(const Duration(seconds: 2));
        if (response.statusCode == 429 ||
            respectServiceBackoff && response.statusCode == 503) {
          final retryAfter = response.headers['retry-after'];
          final seconds = respectServiceBackoff
              ? _retryAfterSeconds(retryAfter)
              : int.tryParse(retryAfter ?? '') ?? 60;
          _retryAfter[uri.host] = DateTime.now().add(
            Duration(seconds: seconds.clamp(1, 86400)),
          );
          throw const RatingFailure(RatingIssue.rateLimited);
        }
        if (response.statusCode == 401 || response.statusCode == 403) {
          throw const RatingFailure(RatingIssue.credentials);
        }
        if (response.statusCode == 404) return null;
        throw const RatingFailure(RatingIssue.temporary);
      }
      final bytes = await response.stream
          .fold(<int>[], (bytes, chunk) {
            if (bytes.length + chunk.length > 2 * 1024 * 1024) {
              throw const RatingFailure(RatingIssue.badResponse);
            }
            return bytes..addAll(chunk);
          })
          .timeout(const Duration(seconds: 8));
      return jsonDecode(utf8.decode(bytes));
    } on RatingFailure {
      rethrow;
    } on FormatException {
      throw const RatingFailure(RatingIssue.badResponse);
    } catch (_) {
      throw const RatingFailure(RatingIssue.temporary);
    }
  }

  static int _retryAfterSeconds(String? header) {
    if (header == null) return 60;
    final seconds = int.tryParse(header);
    if (seconds != null) return seconds;
    try {
      return HttpDate.parse(header).difference(DateTime.now()).inSeconds + 1;
    } on HttpException {
      return 60;
    }
  }

  Future<dynamic> _itadRequest(String path, Map<String, String> query) =>
      _request(
        Uri.https('api.isthereanydeal.com', path, query),
        headers: {'ITAD-API-Key': credentials['itad-key']!},
      );

  Future<GameRating?> _itad(RatingTarget target) async {
    final lookup = await _itadRequest('/games/lookup/v1', {
      'appid': '${target.steamId}',
    });
    if (lookup == null || lookup is Map && lookup['found'] == false) {
      return null;
    }
    final game = lookup is Map ? lookup['game'] : null;
    final id = game is Map ? game['id'] : null;
    if (id is! String) throw const RatingFailure(RatingIssue.badResponse);
    final details = await _itadRequest('/games/info/v2', {'id': id});
    if (details == null) return null;
    if (details is! Map || details['reviews'] is! List) {
      throw const RatingFailure(RatingIssue.badResponse);
    }
    final crossStore =
        target.steamId == 252950 &&
        details['appid'] == null &&
        details['slug'] == 'rocket-league';
    if (details['id'] != id ||
        !const {'game', 'dlc'}.contains(details['type']) ||
        (details['appid'] != target.steamId && !crossStore)) {
      return null;
    }

    if (details['type'] == 'dlc' &&
        !_sameTitle(details['title'], target.title) &&
        !_sameTitle(details['slug'], target.title)) {
      return null;
    }
    final hits = (details['reviews'] as List)
        .whereType<Map>()
        .where((r) => r['source'] == 'Metascore')
        .map(
          (r) => _critic(
            r['score'],
            r['url'],
            {details['title'], details['slug']},
            RatingProvider.isThereAnyDeal,
            id,
          ),
        )
        .nonNulls
        .toList();
    return _unambiguous(hits);
  }

  Future<dynamic> _rawgRequest(String path, [Map<String, String>? query]) =>
      _request(
        Uri.https('api.rawg.io', path, {
          'key': credentials['rawg-key']!,
          ...?query,
        }),
      );

  Future<GameRating?> _rawg(RatingTarget target) async {
    final search = await _rawgRequest('/api/games', {
      'search': target.title,
      'search_precise': 'true',
      'page_size': '12',
    });
    if (search is! Map || search['results'] is! List) {
      throw const RatingFailure(RatingIssue.badResponse);
    }
    final hits = <GameRating>[];
    for (final candidate in (search['results'] as List).whereType<Map>()) {
      final id = candidate['id'];
      if (id is! int || !_sameTitle(candidate['name'], target.title)) continue;
      final details = await _rawgRequest('/api/games/$id');
      if (details is! Map || details['id'] != id) continue;
      final platforms = details['metacritic_platforms'];
      if (platforms is! List) continue;
      final scores = platforms
          .whereType<Map>()
          .where((row) {
            final platform = row['platform'];
            return platform is Map && platform['platform'] == 4;
          })
          .map(
            (r) => _critic(
              r['metascore'],
              r['url'],
              {details['name'], details['slug']},
              RatingProvider.rawg,
              '$id',
            ),
          )
          .nonNulls
          .toList();
      if (scores.isEmpty) continue;

      final stores = await _rawgRequest('/api/games/$id/stores', {
        'page_size': '20',
      });
      if (stores is! Map || stores['results'] is! List) {
        throw const RatingFailure(RatingIssue.badResponse);
      }
      final linked =
          stores['next'] == null &&
          PersonalScoresProvider._singleSteam(
                (stores['results'] as List).whereType<Map>().map(
                  (store) => store['url'],
                ),
              ) ==
              target.steamId;
      if (linked) hits.addAll(scores);
    }
    return _unambiguous(hits);
  }

  Future<List> _igdbRequest(String endpoint, String fields) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      if (_igdbToken == null || !DateTime.now().isBefore(_igdbExpires!)) {
        final data = await _request(
          Uri.https('id.twitch.tv', '/oauth2/token'),
          body: {
            'client_id': credentials['igdb-client-id']!,
            'client_secret': credentials['igdb-client-secret']!,
            'grant_type': 'client_credentials',
          },
        );
        if (data is! Map ||
            data['access_token'] is! String ||
            data['expires_in'] is! int ||
            (data['expires_in'] as int) < 1) {
          throw const RatingFailure(RatingIssue.credentials);
        }
        _igdbToken = data['access_token'] as String;
        _igdbExpires = DateTime.now()
            .add(Duration(seconds: data['expires_in'] as int))
            .subtract(const Duration(seconds: 15));
      }
      try {
        final result = await _request(
          Uri.https('api.igdb.com', '/v4/$endpoint'),
          headers: {
            'Client-ID': credentials['igdb-client-id']!,
            'Authorization': 'Bearer $_igdbToken',
            'Content-Type': 'text/plain',
          },
          body: fields,
        );
        if (result is! List) throw const RatingFailure(RatingIssue.badResponse);
        return result;
      } on RatingFailure catch (e) {
        if (e.issue != RatingIssue.credentials || attempt != 0) rethrow;
        _igdbToken = null;
      }
    }
    throw const RatingFailure(RatingIssue.credentials);
  }

  Future<GameRating?> _igdb(RatingTarget target, {String? catalogTitle}) async {
    // The Enhanced Steam ID is attached to the base game's IGDB external record.
    // Use the independently verified remaster record and validate its parent.
    final enhanced = target.steamId == 1449560;
    final external = enhanced
        ? const []
        : await _igdbRequest(
            'external_games',
            'fields game,url; where external_game_source=1 & uid="${target.steamId}"; limit 50;',
          );
    final ids = external
        .whereType<Map>()
        .where((e) => _steamLink(e['url'], target.steamId))
        .map((e) => e['game'])
        .whereType<int>()
        .toSet();
    if (enhanced) ids.add(143292);
    if (ids.length != 1) return null;
    final rows = await _igdbRequest(
      'games',
      'fields id,name,slug,url,parent_game,platforms,rating,rating_count; where id=${ids.single}; limit 2;',
    );
    if (rows.length != 1 || rows.single is! Map) return null;
    final game = rows.single as Map;
    if (game['id'] != ids.single ||
        (catalogTitle != null &&
            !sameCatalogTitle(game['name'], catalogTitle)) ||
        game['platforms'] is! List ||
        !(game['platforms'] as List).contains(6) ||
        (enhanced &&
            (game['slug'] != 'metro-exodus-enhanced-edition' ||
                game['parent_game'] != 37016))) {
      return null;
    }
    final score = _score(game['rating']);
    final count = game['rating_count'];
    final url = _url(game['url']);
    if (score == null ||
        count is! int ||
        count <= 0 ||
        url == null ||
        !isIgdbGame(url) ||
        url.pathSegments.last != game['slug']) {
      return null;
    }
    return GameRating(
      kind: RatingKind.community,
      provider: RatingProvider.igdb,
      score: score,
      votes: count,
      gameIdentity: '${ids.single}',
      source: url,
      fetchedAt: DateTime.now().toUtc(),
    );
  }

  static bool _steamLink(Object? value, int id) {
    final link = _url(value);
    return link != null &&
        link.scheme == 'https' &&
        link.host == 'store.steampowered.com' &&
        link.userInfo.isEmpty &&
        link.pathSegments.length >= 2 &&
        link.pathSegments.first == 'app' &&
        link.pathSegments[1] == '$id';
  }

  static String _normalize(String value) =>
      value.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');
  static bool _sameTitle(Object? a, Object? b) =>
      a is String &&
      b is String &&
      _normalize(a).isNotEmpty &&
      _normalize(a) == _normalize(b);
  static Uri? _url(Object? value) =>
      value is String ? Uri.tryParse(value) : null;
  static double? _score(Object? value) =>
      value is num && value.isFinite && value >= 0 && value <= 100
      ? value.toDouble()
      : null;

  static GameRating? _critic(
    Object? value,
    Object? source,
    Set<Object?> names,
    RatingProvider provider,
    String identity,
  ) {
    final score = _score(value);
    final uri = _url(source);
    final slug = uri == null ? null : metacriticPcSlug(uri);
    if (score == null ||
        score.truncateToDouble() != score ||
        slug == null ||
        !names.any((name) => _sameTitle(name, slug))) {
      return null;
    }
    return GameRating(
      kind: RatingKind.pcCritic,
      provider: provider,
      score: score,
      gameIdentity: identity,
      source: uri!,
      fetchedAt: DateTime.now().toUtc(),
    );
  }

  static GameRating? _unambiguous(List<GameRating> hits) {
    if (hits.isEmpty) return null;
    final first = hits.first;
    if (hits.any(
      (r) =>
          r.score != first.score ||
          metacriticPcSlug(r.source) != metacriticPcSlug(first.source),
    )) {
      return null;
    }
    return first;
  }
}
