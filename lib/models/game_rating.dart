import 'game.dart';

enum RatingKind { pcCritic, community }

enum RatingProvider { isThereAnyDeal, rawg, igdb, steamStore }

class RatingTarget {
  const RatingTarget(this.steamId, this.title);
  final int steamId;
  final String title;

  static RatingTarget? fromGame(VaultGame game) {
    if (game.isSteam && game.appId > 0 && game.appId != 1938090) {
      return RatingTarget(game.appId, game.title);
    }
    final epic = game.epic;
    if (game.isEpic &&
        epic?.namespace == '9773aa1aa54f4f7b80e44bef04986cea' &&
        epic?.appName == 'Sugar') {
      return const RatingTarget(252950, 'Rocket League');
    }
    return null;
  }
}

class GameRating {
  GameRating({
    required this.kind,
    required this.provider,
    required this.score,
    required this.gameIdentity,
    required this.source,
    required this.fetchedAt,
    this.votes,
  }) {
    final critic = kind == RatingKind.pcCritic;
    if (!score.isFinite ||
        score < 0 ||
        score > 100 ||
        gameIdentity.isEmpty ||
        (critic
            ? provider == RatingProvider.igdb ||
                  votes != null ||
                  metacriticPcSlug(source) == null
            : provider != RatingProvider.igdb ||
                  (votes ?? 0) <= 0 ||
                  !isIgdbGame(source))) {
      throw const FormatException('Invalid rating record');
    }
  }

  final RatingKind kind;
  final RatingProvider provider;
  final double score;
  final int? votes;
  final String gameIdentity;
  final Uri source;
  final DateTime fetchedAt;

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    'provider': provider.name,
    'score': score,
    'votes': votes,
    'gameIdentity': gameIdentity,
    'source': source.toString(),
    'fetchedAt': fetchedAt.toIso8601String(),
  };

  factory GameRating.fromJson(Map<String, dynamic> json) => GameRating(
    kind: RatingKind.values.byName(json['kind'] as String),
    provider: RatingProvider.values.byName(json['provider'] as String),
    score: (json['score'] as num).toDouble(),
    votes: json['votes'] as int?,
    gameIdentity: json['gameIdentity'] as String,
    source: Uri.parse(json['source'] as String),
    fetchedAt: DateTime.parse(json['fetchedAt'] as String),
  );
}

bool _safeSource(Uri uri, Set<String> hosts) =>
    uri.scheme == 'https' &&
    hosts.contains(uri.host) &&
    uri.userInfo.isEmpty &&
    !uri.hasPort;

String? metacriticPcSlug(Uri uri) {
  if (!_safeSource(uri, {'metacritic.com', 'www.metacritic.com'})) return null;
  final path = uri.pathSegments.where((s) => s.isNotEmpty).toList();
  if (path.length < 2 || path[0] != 'game') return null;
  if (path.length == 3 &&
      path[1] == 'pc' &&
      (!uri.queryParameters.containsKey('platform') ||
          uri.queryParametersAll['platform']?.singleOrNull == 'pc')) {
    return path[2];
  }
  if (uri.queryParametersAll['platform']?.singleOrNull == 'pc' &&
      (path.length == 2 || path.length == 3 && path[2] == 'critic-reviews')) {
    return path[1];
  }
  return null;
}

bool isIgdbGame(Uri uri) =>
    _safeSource(uri, {'igdb.com', 'www.igdb.com'}) &&
    uri.pathSegments.length == 2 &&
    uri.pathSegments.first == 'games' &&
    uri.pathSegments.last.isNotEmpty;
