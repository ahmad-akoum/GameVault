part of 'rating_providers.dart';

/// Only RAWG's explicit platform rows establish console provenance. Neither
/// the game-wide summary nor any score from the PC pipeline applies here.
Map<CatalogScoreKind, CatalogScore> _playStationMetascores(
  Map game,
  CompletionReference identity,
) {
  final records = game['metacritic_platforms'];
  if (records is! List) return const {};
  final scores = <CatalogScoreKind, CatalogScore>{};
  for (final (kind, rawgId, platform) in const [
    (CatalogScoreKind.ps5Critic, 187, 'playstation-5'),
    (CatalogScoreKind.ps4Critic, 18, 'playstation-4'),
  ]) {
    final hits = <(int, String)>{};
    for (final record in records.whereType<Map>()) {
      final tag = record['platform'];
      if (tag is! Map || tag['platform'] != rawgId) continue;
      final value = record['metascore'];
      final slug = _consoleCriticSlug(RatingApi._url(record['url']), platform);
      if (value is! int ||
          value <= 0 ||
          value > 100 ||
          slug == null ||
          !_consoleTitleMatches(identity, slug)) {
        hits.clear();
        break;
      }
      hits.add((value, slug));
    }
    if (hits.length != 1) continue;
    final (value, slug) = hits.single;
    scores[kind] = CatalogScore(
      value.toDouble(),
      Uri.https('www.metacritic.com', '/game/$slug/critic-reviews/', {
        'platform': platform,
      }),
      via: Uri.https('rawg.io', '/games/${game['slug']}'),
    );
  }
  return scores;
}

String? _consoleCriticSlug(Uri? url, String platform) {
  if (url == null ||
      url.scheme != 'https' ||
      !const {'metacritic.com', 'www.metacritic.com'}.contains(url.host) ||
      url.userInfo.isNotEmpty ||
      url.hasPort) {
    return null;
  }
  final path = url.pathSegments.where((s) => s.isNotEmpty).toList();
  final filters = url.queryParametersAll['platform'];
  if (path.length < 2 ||
      path.first != 'game' ||
      (filters != null && filters.singleOrNull != platform)) {
    return null;
  }
  final slug = switch (path) {
    ['game', final oldPlatform, final slug] when oldPlatform == platform =>
      slug,
    ['game', final slug] when filters != null => slug,
    ['game', final slug, 'critic-reviews'] when filters != null => slug,
    _ => null,
  };
  return slug != null && RegExp(r'^[a-z0-9-]{1,180}$').hasMatch(slug)
      ? slug
      : null;
}

bool _consoleTitleMatches(CompletionReference identity, String slug) {
  if (RatingApi._sameTitle(identity.title, slug)) return true;
  // RAWG annotates some distinct releases with their year. The linked
  // Metacritic slug may omit that annotation. Require the selected record's
  // release year to agree, and retain every other edition word.
  final suffix = RegExp(r' \((\d{4})\)$').firstMatch(identity.title);
  return suffix != null &&
      identity.year == int.parse(suffix[1]!) &&
      RatingApi._sameTitle(identity.title.substring(0, suffix.start), slug);
}
