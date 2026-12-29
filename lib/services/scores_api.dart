part of 'rating_providers.dart';

/// Personal-only catalog. Search returns identities and artwork. Requests for
/// ratings are deferred until the user inspects one particular result.
class PersonalScoresProvider extends CompletionProvider
    implements PlayStationScoreProvider {
  PersonalScoresProvider(this.api) : _wikipedia = _WikipediaMetascore(api);
  final RatingApi api;
  final _WikipediaMetascore _wikipedia;
  final _rawgArtwork = <String, (DateTime, List<CompletionResult>)>{};
  final _rawgDetails = <int, (DateTime, Map)>{};

  String _artworkQuery(String title) =>
      title.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  List<CompletionResult> _rememberArtwork(
    String title,
    List<CompletionResult> rows,
  ) {
    if (rows.isEmpty) return rows;
    final key = _artworkQuery(title);
    _rawgArtwork.remove(key);
    _rawgArtwork[key] = (DateTime.now(), rows);
    if (_rawgArtwork.length > 16) _rawgArtwork.remove(_rawgArtwork.keys.first);
    return rows;
  }

  bool get _rawg => api.credentials.containsKey('rawg-key');
  bool get _igdb => api.providers.igdb != null;

  @override
  String get id => 'score-catalog';
  @override
  String get label => 'Game Scores';
  @override
  CompletionAccess get access => CompletionAccess.authorized;
  @override
  bool get canSearch => _rawg || _igdb;
  @override
  bool get canSaveIdentity => canSearch;
  @override
  bool accepts(String provider) =>
      provider == 'score-steam' ||
      provider == 'score-local' && canSearch ||
      provider == 'score-rawg' && _rawg ||
      provider == 'score-igdb' && _igdb;

  Future<CatalogScore?> ps5Metascore(
    CompletionReference reference,
    CompletionCancellation cancellation,
  ) => playStationMetascore(reference, MetacriticPlatform.ps5, cancellation);

  @override
  Future<CatalogScore?> playStationMetascore(
    CompletionReference reference,
    MetacriticPlatform platform,
    CompletionCancellation cancellation,
  ) async {
    if (!accepts(reference.provider) ||
        reference.provider == 'score-steam' ||
        reference.provider == 'score-local' ||
        platform == MetacriticPlatform.pc ||
        cancellation.canceled) {
      return null;
    }
    return _wikipedia.lookup(reference, platform, cancellation);
  }

  @override
  Future<List<CompletionResult>> search(
    String title,
    CompletionCancellation cancel,
  ) async {
    if (cancel.canceled || title.trim().isEmpty) return [];
    title = scoreSearchQuery(title);
    var rawgAnswered = false;
    if (_rawg) {
      try {
        final json = await api._rawgRequest('/api/games', {
          'search': title,
          'page_size': '18',
        });
        final rows = _rawgRows(json).toList(growable: false);
        rawgAnswered = true;
        if (rows.isNotEmpty || !_igdb || cancel.canceled) {
          _rememberArtwork(title, rows);
          final ranked = rankCatalog(title, rows);
          // A dated original can carry a year suffix while its remake has
          // just the series name. Keep both and prefer the base record.
          if (ranked.isNotEmpty &&
              !ranked.first.reference.title.contains(RegExp(r'\(\d{4}\)$')) &&
              sameCatalogTitle(title, ranked.first.reference.title)) {
            final first = ranked.first.reference;
            if (first.year == null || first.edition == 'Remake') {
              final dated = ranked.indexWhere((row) {
                final ref = row.reference;
                return ref.year != null &&
                    (first.year == null || ref.edition != 'Remake') &&
                    sameCatalogTitle(title, catalogArtworkTitle(ref.identity));
              });
              if (dated > 0) {
                final previous = ranked.first;
                ranked[0] = ranked[dated];
                ranked[dated] = previous;
              }
            }
          }
          if (_igdb &&
              !cancel.canceled &&
              title.trim().split(RegExp(r'\s+')).length >= 4 &&
              !ranked.any(
                (r) => sameCatalogTitle(
                  title,
                  catalogArtworkTitle(r.reference.identity),
                ),
              )) {
            final other = await _metadata(title, cancel);
            final exact = other.where(
              (r) =>
                  r.reference.year != null &&
                  sameCatalogTitle(title, r.reference.title),
            );
            return [...exact, ...ranked].take(18).toList();
          }
          return ranked;
        }
      } on RatingFailure catch (failure) {
        if (!_igdb || cancel.canceled) throw _catalogFailure(failure);
      }
    }
    try {
      if (!_igdb) return [];
      // Escape syntax characters in IGDB's quoted search argument.
      final query = title.replaceAll(RegExp(r'["\\;\x00-\x1f]'), ' ');
      if (query.trim().isEmpty || cancel.canceled) return [];
      final rows = await api._igdbRequest(
        'games',
        'search "$query"; fields $_igdbFields; limit 18;',
      );
      return rankCatalog(
        title,
        rows.whereType<Map>().map(_igdbResult).nonNulls,
      );
    } on RatingFailure catch (failure) {
      if (rawgAnswered) return [];
      throw _catalogFailure(failure);
    }
  }

  @override
  Future<CompletionResult?> resolve(
    CompletionReference reference,
    CompletionCancellation cancellation,
  ) async {
    final ref = reference;
    final cancel = cancellation;
    if (!accepts(ref.provider) || cancel.canceled) return null;
    final id = int.tryParse(ref.id);
    if (id == null ||
        id == 0 ||
        id < 0 && ref.provider != 'score-local' ||
        ref.id != '$id') {
      return null;
    }
    try {
      if (ref.provider == 'score-local') {
        return _libraryScores(ref, cancel);
      }
      final result = switch (ref.provider) {
        'score-rawg' => await _rawgScores(ref, id, cancel),
        'score-igdb' => await _igdbScores(ref, id, cancel),
        _ => await _libraryScores(ref, cancel, steamId: id),
      };
      if (result == null ||
          ref.provider == 'score-steam' && result.reference.key == ref.key ||
          ref.year != null &&
              ref.provider != 'score-steam' &&
              ref.year != result.reference.year) {
        return result;
      }
      return _enrich(result, cancel);
    } on RatingFailure catch (failure) {
      throw _catalogFailure(failure);
    }
  }

  final _images = <String, (DateTime, List<CompletionResult>)>{};
  final _selectedArt = <CompletionId, (DateTime, CompletionResult)>{};

  @override
  CompletionResult? localResult(CompletionId key) {
    final cached = _selectedArt[key];
    return cached != null &&
            DateTime.now().difference(cached.$1) < const Duration(minutes: 10)
        ? cached.$2
        : null;
  }

  // Fetch only catalog metadata for visible bookmarks, never their ratings.
  // A truncated response cannot establish an unambiguous edition.
  Future<bool> savedArtwork(
    Iterable<CompletionReference> refs,
    CompletionCancellation cancel,
  ) async {
    if (!_igdb || cancel.canceled) return false;
    final missing = refs
        .where(
          (ref) =>
              ref.year != null &&
              accepts(ref.provider) &&
              ref.provider != 'score-steam' &&
              localResult(ref.key) == null,
        )
        .take(16);
    final names = missing
        .map((ref) => catalogArtworkTitle(ref.identity))
        .where(
          (s) => s.length <= 180 && !s.contains(RegExp(r'["\\;\x00-\x1f]')),
        )
        .toSet();
    if (names.isEmpty) return false;
    final values = names.map((s) => '"$s"').join(',');
    final rows = await _attempt(
      cancel,
      () => api._igdbRequest(
        'games',
        'fields $_artFields; where name = ($values); limit 80;',
      ),
    );
    if (cancel.canceled || rows == null || rows.length >= 80) return false;
    final art = rows
        .whereType<Map>()
        .map((r) => _igdbResult(r, forArtwork: true))
        .nonNulls
        .toList();
    var changed = false;
    for (final ref in missing.toList()) {
      final title = catalogArtworkTitle(ref.identity);
      final exact = exactCatalogMatch(ref.identity, art, artwork: true);
      if (exact == null ||
          exact.reference.year != ref.year ||
          exact.coverUrl == null ||
          ref.provider == 'score-igdb' && exact.reference.key != ref.key) {
        continue;
      }
      final key = _artworkQuery(title);
      if (exact.heroUrl != null && !_images.containsKey(key)) {
        _images[key] = (
          DateTime.now(),
          art.where((a) => sameCatalogTitle(title, a.reference.title)).toList(),
        );
        if (_images.length > 16) _images.remove(_images.keys.first);
      }
      _rememberSelected(
        CompletionResult(
          ref,
          coverUrl: exact.coverUrl,
          heroUrl: exact.heroUrl,
          artworkSource: exact.sourceUrl,
        ),
      );
      changed = true;
    }
    return changed;
  }

  static const _artFields =
      '$_igdbFields,rating,rating_count,artworks.width,artworks.height,'
      'artworks.alpha_channel,artworks.image_type.name,'
      'screenshots.image_id,screenshots.width,screenshots.height,'
      'involved_companies.developer,involved_companies.company.name';

  Future<List<CompletionResult>> _metadata(
    String title,
    CompletionCancellation cancel,
  ) async {
    final key = _artworkQuery(title);
    final cached = _images[key];
    if (cached != null &&
        DateTime.now().difference(cached.$1) < const Duration(minutes: 10)) {
      return cached.$2;
    }
    var metadata = const <CompletionResult>[];
    if (_igdb) {
      final query = title.replaceAll(RegExp(r'["\\;\x00-\x1f]'), ' ');
      final rows = await _attempt(
        cancel,
        () => api._igdbRequest(
          'games',
          'search "$query"; fields $_artFields; limit 18;',
        ),
      );
      if (rows == null || cancel.canceled) return [];
      if (rows.isNotEmpty) {
        metadata = rows
            .whereType<Map>()
            .map((row) => _igdbResult(row, forArtwork: true))
            .nonNulls
            .toList(growable: false);
      }
    }

    if (!cancel.canceled && _igdb) {
      _images.remove(key);
      _images[key] = (DateTime.now(), metadata);
      if (_images.length > 16) _images.remove(_images.keys.first);
    }
    return metadata;
  }

  Future<CompletionResult?> _enrich(
    CompletionResult? result,
    CompletionCancellation cancel,
  ) async {
    if (result == null || !_igdb || cancel.canceled) return result;
    final ref = result.reference;
    final name = catalogArtworkTitle(ref.identity);
    final metadata = await _metadata(
      name,
      cancel,
    ).timeout(const Duration(seconds: 3), onTimeout: () => const []);
    if (cancel.canceled) return null;
    final art = exactCatalogMatch(ref.identity, metadata, artwork: true);
    final verified =
        art != null &&
            ref.year != null &&
            ref.year == art.reference.year &&
            (ref.provider != 'score-igdb' || ref.key == art.reference.key)
        ? art
        : null;
    final hero =
        verified?.heroUrl ??
        (ref.provider == 'score-igdb' && result.heroUrl == result.coverUrl
            ? null
            : result.heroUrl);
    final cover = verified?.coverUrl ?? result.coverUrl;
    final enriched = CompletionResult(
      ref,
      sourceUrl: result.sourceUrl,
      genre: result.genre,
      developer: result.developer,
      artworkSource: verified?.coverUrl != null || verified?.heroUrl != null
          ? verified?.sourceUrl
          : null,
      heroUrl: hero,
      coverUrl: cover,
    );
    _rememberSelected(enriched);
    return _withScores(enriched, {...?verified?.scores, ...result.scores});
  }

  void _rememberSelected(CompletionResult enriched) {
    final ref = enriched.reference;
    _selectedArt.remove(ref.key);
    _selectedArt[ref.key] = (DateTime.now(), enriched);
    if (_selectedArt.length > 32) _selectedArt.remove(_selectedArt.keys.first);
  }

  /// Browse artwork without running any ratings or store lookups. HowLongToBeat
  /// checks each returned identity before it uses any of this metadata.
  Future<List<CompletionResult>> searchArtwork(
    String title,
    CompletionCancellation cancel,
  ) async {
    if (cancel.canceled || title.trim().isEmpty) return [];
    final metadata = await _metadata(title, cancel);
    if (!_rawg || cancel.canceled) return metadata;
    final cached = _rawgArtwork[_artworkQuery(title)];
    if (cached != null &&
        DateTime.now().difference(cached.$1) < const Duration(minutes: 10)) {
      return [...metadata, ...cached.$2];
    }
    if (metadata.any(
      (row) =>
          sameCatalogTitle(row.reference.title, title) && row.heroUrl != null,
    )) {
      return metadata;
    }
    try {
      final rows = await api._rawgRequest('/api/games', {
        'search': title,
        'page_size': '18',
      });
      return [
        ...metadata,
        ..._rememberArtwork(title, _rawgRows(rows).toList(growable: false)),
      ];
    } on RatingFailure {
      return metadata;
    }
  }

  Future<CompletionResult?> _rawgScores(
    CompletionReference ref,
    int id,
    CompletionCancellation cancel, {
    int? verifiedSteamId,
  }) async {
    final now = DateTime.now();
    final cached = _rawgDetails[id];
    final row =
        cached != null &&
            now.difference(cached.$1) < const Duration(minutes: 10)
        ? cached.$2
        : await api._rawgRequest('/api/games/$id');
    if (row is! Map ||
        row['id'] != id ||
        !RatingApi._sameTitle(row['name'], ref.title) ||
        cancel.canceled) {
      return null;
    }
    final result = _rawgResult(row);
    if (result == null) return null;
    if (!identical(cached?.$2, row)) {
      _rawgDetails.remove(id);
      _rawgDetails[id] = (DateTime.now(), row);
      if (_rawgDetails.length > 32) {
        _rawgDetails.remove(_rawgDetails.keys.first);
      }
    }
    final rawgPage = result.sourceUrl;
    final all = <CatalogScoreKind, CatalogScore>{
      if (ref.year == null || ref.year == result.reference.year)
        ..._playStationMetascores(row, result.reference),
    };
    final rawgRating = row['rating'];
    final rawgCount = row['ratings_count'];
    if (rawgPage != null &&
        rawgRating is num &&
        rawgRating >= 0 &&
        rawgRating <= 5 &&
        rawgCount is int &&
        rawgCount > 0) {
      all[CatalogScoreKind.rawg] = CatalogScore(
        rawgRating.toDouble(),
        rawgPage,
        count: rawgCount,
      );
    }
    final steamId = verifiedSteamId ?? await _rawgSteamId(id, cancel);
    final target = steamId == null ? null : RatingTarget(steamId, ref.title);
    final pc = row['metacritic_platforms'];
    final fallback = pc is List
        ? RatingApi._unambiguous(
            pc
                .whereType<Map>()
                .where((record) {
                  final platform = record['platform'];
                  return platform is Map && platform['platform'] == 4;
                })
                .map(
                  (record) => RatingApi._critic(
                    record['metascore'],
                    record['url'],
                    {row['name'], row['slug']},
                    RatingProvider.rawg,
                    ref.id,
                  ),
                )
                .nonNulls
                .toList(),
          )
        : null;
    final provider = api.providers;
    final readings = await Future.wait([
      _attempt(
        cancel,
        () => target != null && provider.itad != null
            ? provider.critic(target, fallback: false)
            : Future<GameRating?>.value(),
      ),
      _attempt(
        cancel,
        () => target != null && _igdb
            ? api._igdb(target, catalogTitle: ref.title)
            : Future<GameRating?>.value(),
      ),
      _attempt(
        cancel,
        () => steamId != null ? _steam(steamId) : Future<CatalogScore?>.value(),
      ),
    ]);
    if (cancel.canceled) return null;
    final critic =
        readings[0] as GameRating? ??
        fallback ??
        (target != null
            ? await _attempt(cancel, () => api._steamStoreMetascore(target))
            : null);
    if (cancel.canceled) return null;
    _putRating(all, CatalogScoreKind.pcCritic, critic);
    _putRating(all, CatalogScoreKind.igdb, readings[1] as GameRating?);
    if (readings[2] case final CatalogScore review) {
      all[CatalogScoreKind.steam] = review;
    }
    return _withScores(result, all);
  }

  Future<CompletionResult?> _igdbScores(
    CompletionReference ref,
    int id,
    CompletionCancellation cancel,
  ) async {
    final rows = await api._igdbRequest(
      'games',
      'fields $_igdbFields,rating,rating_count; where id=$id; limit 2;',
    );
    if (rows.length != 1 || rows.single is! Map || cancel.canceled) return null;
    final row = rows.single as Map;
    if (row['id'] != id || !RatingApi._sameTitle(row['name'], ref.title)) {
      return null;
    }
    final result = _igdbResult(row);
    if (result == null) return null;
    final all = <CatalogScoreKind, CatalogScore>{};
    final count = row['rating_count'];
    final score = RatingApi._score(row['rating']);
    if (result.sourceUrl != null &&
        score != null &&
        count is int &&
        count > 0) {
      all[CatalogScoreKind.igdb] = CatalogScore(
        score,
        result.sourceUrl!,
        count: count,
      );
    }
    final external = await _attempt(
      cancel,
      () => api._igdbRequest(
        'external_games',
        'fields url; where external_game_source=1 & game=$id; limit 25;',
      ),
    );
    final steamId = external == null || external.length >= 25
        ? null
        : _singleSteam(external.whereType<Map>().map((entry) => entry['url']));
    if (steamId != null) {
      final results = await Future.wait([
        _attempt(
          cancel,
          () => api.providers.critic(RatingTarget(steamId, ref.title)),
        ),
        _attempt(cancel, () => _steam(steamId)),
      ]);
      _putRating(all, CatalogScoreKind.pcCritic, results[0] as GameRating?);
      if (results[1] case final CatalogScore review) {
        all[CatalogScoreKind.steam] = review;
      }
    }
    return cancel.canceled ? null : _withScores(result, all);
  }

  Future<int?> _rawgSteamId(int id, CompletionCancellation cancel) async {
    final stores = await _attempt(
      cancel,
      () => api._rawgRequest('/api/games/$id/stores', {'page_size': '20'}),
    );
    return stores is Map && stores['results'] is List && stores['next'] == null
        ? _singleSteam(
            (stores['results'] as List).whereType<Map>().map((r) => r['url']),
          )
        : null;
  }

  Future<CompletionResult?> _libraryScores(
    CompletionReference ref,
    CompletionCancellation cancel, {
    int? steamId,
  }) async {
    if (cancel.canceled ||
        steamId == 1938090 ||
        steamId == null && ref.year == null) {
      return null;
    }
    List<CompletionResult> found;
    try {
      found = _rawg || steamId == null ? await search(ref.title, cancel) : [];
    } on CompletionFailure {
      found = [];
    }
    if (cancel.canceled) return null;
    if (steamId != null) {
      // Steam's dated listing can be a later port. An identical title and
      // a unique store link to this exact AppID establish catalog identity.
      final matches = <CompletionReference>[];
      for (final item
          in found
              .where(
                (item) =>
                    item.reference.provider == 'score-rawg' &&
                    sameCatalogTitle(
                      catalogArtworkTitle(item.reference.identity),
                      catalogArtworkTitle(ref.identity),
                    ),
              )
              .take(6)) {
        if (cancel.canceled) return null;
        if (await _rawgSteamId(int.parse(item.reference.id), cancel) ==
            steamId) {
          matches.add(item.reference);
        }
      }
      if (matches.singleOrNull case final match?) {
        final resolved = await _attempt(
          cancel,
          () => _rawgScores(
            match,
            int.parse(match.id),
            cancel,
            verifiedSteamId: steamId,
          ),
        );
        if (resolved != null || cancel.canceled) return resolved;
      }
      if (_igdb && !cancel.canceled) {
        final external = await _attempt(
          cancel,
          () => api._igdbRequest(
            'external_games',
            'fields game,url; where external_game_source=1 & uid="$steamId"; limit 50;',
          ),
        );
        final ids = external == null || external.length >= 50
            ? <int>{}
            : external
                  .whereType<Map>()
                  .where((row) => RatingApi._steamLink(row['url'], steamId))
                  .map((row) => row['game'])
                  .whereType<int>()
                  .toSet();
        if (ids.singleOrNull case final id?) {
          final resolved = await _attempt(
            cancel,
            () => _igdbScores(
              CompletionReference(
                provider: 'score-igdb',
                id: '$id',
                title: ref.title,
              ),
              id,
              cancel,
            ),
          );
          if (resolved != null || cancel.canceled) return resolved;
        }
      }
      final score = await _attempt(cancel, () => _steam(steamId));
      return cancel.canceled
          ? null
          : CompletionResult(ref, scores: {CatalogScoreKind.steam: ?score});
    }
    // Without a store ID, require both an exact title and a known matching
    // year. Leave ambiguous results for the user to link explicitly.
    final match = exactCatalogMatch(
      ref.identity,
      found.where((item) => item.reference.year == ref.year),
      artwork: true,
    );
    if (match == null) return null;
    final resolved = await resolve(match.reference, cancel);
    return resolved?.reference.year == ref.year ? resolved : null;
  }

  Future<CatalogScore?> _steam(int id) async {
    final data = await api._request(
      Uri.https(
        'api.steampowered.com',
        '/IUserReviewsService/GetAppReviews/v1/',
        {
          'input_json': jsonEncode({
            'appid': id,
            'filter': 1,
            'num_per_page': 1,
            'review_type': 0,
            'purchase_type': 0,
            'languages': ['all'],
          }),
        },
      ),
    );
    final response = data is Map ? data['response'] : null;
    final summary = response is Map ? response['query_summary'] : null;
    final positive = summary is Map ? summary['total_positive'] : null;
    final negative = summary is Map ? summary['total_negative'] : null;
    final total = summary is Map ? summary['total_reviews'] : null;
    if (positive is! int ||
        negative is! int ||
        total is! int ||
        positive < 0 ||
        negative < 0 ||
        total <= 0 ||
        positive + negative != total) {
      return null;
    }
    return CatalogScore(
      100 * positive / total,
      Uri.https('store.steampowered.com', '/app/$id/'),
      count: total,
    );
  }

  static Future<T?> _attempt<T>(
    CompletionCancellation cancel,
    Future<T?> Function() action,
  ) async {
    if (cancel.canceled) return null;
    try {
      return await action();
    } on RatingFailure {
      return null;
    }
  }

  static void _putRating(
    Map<CatalogScoreKind, CatalogScore> target,
    CatalogScoreKind kind,
    GameRating? rating,
  ) {
    if (rating != null) {
      target[kind] = CatalogScore(
        rating.score,
        rating.source,
        count: rating.votes,
        via: switch (rating.provider) {
          RatingProvider.rawg => Uri.https('rawg.io'),
          RatingProvider.isThereAnyDeal => Uri.https('isthereanydeal.com'),
          RatingProvider.igdb => null,
          RatingProvider.steamStore => Uri.https(
            'store.steampowered.com',
            '/app/${rating.gameIdentity}/',
          ),
        },
      );
    }
  }

  static CompletionFailure _catalogFailure(RatingFailure failure) =>
      switch (failure.issue) {
        RatingIssue.rateLimited => CompletionFailure.rateLimited,
        RatingIssue.temporary => CompletionFailure.offline,
        RatingIssue.credentials => CompletionFailure.credentials,
        RatingIssue.badResponse => CompletionFailure.invalidResponse,
        _ => CompletionFailure.unavailable,
      };

  static const _igdbFields =
      'id,name,slug,url,first_release_date,game_type.type,cover.image_id,genres.name,artworks.image_id';

  static Iterable<CompletionResult> _rawgRows(dynamic json) {
    if (json is! Map || json['results'] is! List) {
      throw const RatingFailure(RatingIssue.badResponse);
    }
    return (json['results'] as List).whereType<Map>().map(_rawgResult).nonNulls;
  }

  static CompletionResult? _rawgResult(Map row) {
    final id = row['id'], name = row['name'], slug = row['slug'];
    if (id is! int ||
        id <= 0 ||
        name is! String ||
        name.trim().isEmpty ||
        slug is! String ||
        !_safeSlug.hasMatch(slug)) {
      return null;
    }
    final year = row['released'] is String
        ? DateTime.tryParse(row['released'] as String)?.year
        : null;
    final page = Uri.https('rawg.io', '/games/$slug');
    final artwork = _trustedImage(row['background_image'], 'media.rawg.io');
    return CompletionResult(
      CompletionReference(
        provider: 'score-rawg',
        id: '$id',
        title: name,
        year: year,
        edition: slug.endsWith('-remake') ? 'Remake' : null,
      ),
      genre: _firstLabel(row['genres']),
      developer: _firstLabel(row['developers']),
      sourceUrl: page,
      coverUrl: artwork,
      heroUrl: artwork,
    );
  }

  static CompletionResult? _igdbResult(Map row, {bool forArtwork = false}) {
    final id = row['id'], title = row['name'], slug = row['slug'];
    if (id is! int ||
        id <= 0 ||
        title is! String ||
        title.trim().isEmpty ||
        slug is! String ||
        !_safeSlug.hasMatch(slug)) {
      return null;
    }
    final type = row['game_type'];
    final art = row['artworks'];
    final screenshots = row['screenshots'];
    final companies = row['involved_companies'];
    final cover = _igdbArt(row['cover'], 'cover_big');
    final banner = forArtwork
        ? _igdbLandscape(art) ?? _igdbLandscape(screenshots)
        : (art is List && art.isNotEmpty
                  ? _igdbArt(art.first, '1080p')
                  : null) ??
              cover;
    final developer = forArtwork && companies is List
        ? companies
              .whereType<Map>()
              .where((row) => row['developer'] == true)
              .map((row) => row['company'])
              .whereType<Map>()
              .map((company) => company['name'])
              .whereType<String>()
              .firstOrNull
        : null;
    final date = row['first_release_date'];
    return CompletionResult(
      CompletionReference(
        provider: 'score-igdb',
        id: '$id',
        title: title,
        year: date is int && date >= -2208988800 && date <= 7258118400
            ? DateTime.fromMillisecondsSinceEpoch(date * 1000, isUtc: true).year
            : null,
        edition: type is Map && type['type'] is String
            ? type['type'] as String
            : null,
      ),
      genre: _firstLabel(row['genres']),
      developer: developer,
      sourceUrl: Uri.https('www.igdb.com', '/games/$slug'),
      scores: {
        if (RatingApi._score(row['rating']) case final score?
            when row['rating_count'] is int && (row['rating_count'] as int) > 0)
          CatalogScoreKind.igdb: CatalogScore(
            score,
            Uri.https('www.igdb.com', '/games/$slug'),
            count: row['rating_count'] as int,
          ),
      },
      coverUrl: cover,
      heroUrl: banner,
    );
  }

  static String? _firstLabel(Object? list) => list is List
      ? list
            .whereType<Map>()
            .map((row) => row['name'])
            .whereType<String>()
            .firstOrNull
      : null;

  static final _safeSlug = RegExp(r'^[a-z0-9-]{1,180}$');
  static String? _igdbLandscape(Object? records) {
    if (records is! List) return null;
    return records
        .whereType<Map>()
        .where((row) {
          final width = row['width'];
          final height = row['height'];
          final imageType = row['image_type'];
          final name = imageType is Map ? imageType['name'] : null;
          return width is int &&
              height is int &&
              width >= 640 &&
              height > 0 &&
              width / height >= 1.45 &&
              row['alpha_channel'] != true &&
              !(name is String && name.toLowerCase().contains('logo'));
        })
        .map((row) => _igdbArt(row, '1080p'))
        .nonNulls
        .firstOrNull;
  }

  static String? _igdbArt(Object? value, String size) {
    final id = value is Map ? value['image_id'] : null;
    return id is String && RegExp(r'^[A-Za-z0-9_-]{1,80}$').hasMatch(id)
        ? Uri.https(
            'images.igdb.com',
            '/igdb/image/upload/t_$size/$id.jpg',
          ).toString()
        : null;
  }

  static String? _trustedImage(Object? value, String host) {
    final uri = RatingApi._url(value);
    return uri != null &&
            uri.scheme == 'https' &&
            uri.host == host &&
            uri.userInfo.isEmpty &&
            !uri.hasPort
        ? uri.toString()
        : null;
  }

  static int? _singleSteam(Iterable<Object?> urls) {
    final ids = <int>{};
    for (final value in urls) {
      final uri = RatingApi._url(value);
      final segments = uri?.pathSegments;
      if (segments == null || segments.length < 2) continue;
      final id = int.tryParse(segments[1]);
      // Older RAWG store records use HTTP. Treat them as identifiers only,
      // after checking the host and URL structure, and construct HTTPS calls.
      if (id != null &&
          id > 0 &&
          uri != null &&
          !uri.hasPort &&
          (uri.scheme == 'http' || uri.scheme == 'https') &&
          RatingApi._steamLink(uri.replace(scheme: 'https').toString(), id)) {
        ids.add(id);
      }
    }
    return ids.length == 1 && ids.single != 1938090 ? ids.single : null;
  }

  static CompletionResult _withScores(
    CompletionResult row,
    Map<CatalogScoreKind, CatalogScore> scores,
  ) => CompletionResult(
    row.reference,
    genre: row.genre,
    developer: row.developer,
    sourceUrl: row.sourceUrl,
    coverUrl: row.coverUrl,
    heroUrl: row.heroUrl,
    artworkSource: row.artworkSource,
    scores: Map.unmodifiable(scores),
  );
}
