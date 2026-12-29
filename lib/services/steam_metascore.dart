part of 'rating_providers.dart';

extension SteamMetascore on RatingApi {
  /// Steam may list a Metascore for a different edition of the same game.
  /// Require exact app, Windows support, and a PC critic URL naming that game.
  Future<GameRating?> _steamStoreMetascore(RatingTarget target) async {
    final id = target.steamId;
    final json = await _request(
      Uri.https('store.steampowered.com', '/api/appdetails', {
        'appids': '$id',
        'cc': 'us',
        'l': 'english',
      }),
    );
    final envelope = json is Map ? json['$id'] : null;
    if (envelope is! Map || envelope['success'] != true) return null;
    final game = envelope['data'];
    if (game is! Map ||
        game['steam_appid'] != id ||
        !const {'game', 'dlc'}.contains(game['type'])) {
      return null;
    }
    final platforms = game['platforms'];
    final rating = game['metacritic'];
    if (platforms is! Map || platforms['windows'] != true || rating is! Map) {
      return null;
    }
    if (game['type'] == 'dlc') {
      final parent = game['fullgame'];
      final parentId = parent is Map
          ? int.tryParse('${parent['appid']}')
          : null;
      if (parentId == null || parentId <= 0 || parentId == id) return null;
    }
    if (!sameCatalogTitle(game['name'], target.title)) return null;
    return RatingApi._critic(
      rating['score'],
      rating['url'],
      {target.title, game['name']},
      RatingProvider.steamStore,
      '$id',
    );
  }
}
