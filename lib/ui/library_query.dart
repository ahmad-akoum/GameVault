import '../models/game.dart';
import '../models/game_rating.dart';
import '../services/steam_updates.dart';

enum LibrarySort {
  recentlyAdded('Recently added'),
  title('Title A–Z'),
  mainStory('Main story length'),
  recentlyPlayed('Recently Played'),
  leastRecentlyPlayed('Least Recently Played'),
  criticHigh('Metacritic ↓ Highest first'),
  criticLow('Metacritic ↑ Lowest first'),
  communityHigh('IGDB ↓ Highest first'),
  communityLow('IGDB ↑ Lowest first');

  const LibrarySort(this.label);
  final String label;
}

enum LibraryRatingFilter {
  all('Any rating'),
  critic('Has Metascore'),
  community('Has IGDB rating'),
  missingCritic('Missing Metascore'),
  missingCommunity('Missing IGDB rating'),
  unrated('No ratings');

  const LibraryRatingFilter(this.label);
  final String label;
}

int compareLastPlayed(
  VaultGame a,
  VaultGame b,
  DateTime? Function(int) lastPlayed, {
  bool oldestFirst = false,
}) {
  final x = lastPlayed(a.appId), y = lastPlayed(b.appId);
  if (x == null && y != null) return 1;
  if (y == null && x != null) return -1;
  final order = x == null || y == null
      ? 0
      : oldestFirst
      ? x.compareTo(y)
      : y.compareTo(x);
  return order != 0
      ? order
      : a.title.toLowerCase().compareTo(b.title.toLowerCase());
}

List<VaultGame> queryLibrary(
  List<VaultGame> games, {
  String search = '',
  GameStatus? status,
  bool needsUpdate = false,
  bool favorites = false,
  LibrarySort sort = LibrarySort.recentlyAdded,
  required DateTime? Function(int) lastPlayed,
  Map<int, SteamUpdateEvidence> updates = const {},
  double? Function(VaultGame, RatingKind)? rating,
  LibraryRatingFilter ratingFilter = LibraryRatingFilter.all,
}) {
  bool matchesRatings(VaultGame game) => switch (ratingFilter) {
    LibraryRatingFilter.all => true,
    LibraryRatingFilter.critic =>
      rating?.call(game, RatingKind.pcCritic) != null,
    LibraryRatingFilter.community =>
      rating?.call(game, RatingKind.community) != null,
    LibraryRatingFilter.missingCritic =>
      rating?.call(game, RatingKind.pcCritic) == null,
    LibraryRatingFilter.missingCommunity =>
      rating?.call(game, RatingKind.community) == null,
    LibraryRatingFilter.unrated =>
      rating?.call(game, RatingKind.pcCritic) == null &&
          rating?.call(game, RatingKind.community) == null,
  };
  int compareRating(VaultGame a, VaultGame b, RatingKind kind, bool ascending) {
    final x = rating?.call(a, kind);
    final y = rating?.call(b, kind);
    if (x == null && y != null) return 1;
    if (x != null && y == null) return -1;
    final order = x == null || y == null
        ? 0
        : (ascending ? x.compareTo(y) : y.compareTo(x));
    return order == 0
        ? a.title.toLowerCase().compareTo(b.title.toLowerCase())
        : order;
  }

  final result = games
      .where(
        (g) =>
            g.title.toLowerCase().contains(search.toLowerCase()) &&
            (!favorites || g.favorite) &&
            matchesRatings(g) &&
            (!needsUpdate ||
                (g.showsSteamUpdates && updates[g.appId]?.badge != null)) &&
            (status == null ||
                g.status == status ||
                (status == GameStatus.completed &&
                    g.status == GameStatus.completionist)),
      )
      .toList();
  result.sort(
    (a, b) => switch (sort) {
      LibrarySort.recentlyPlayed => compareLastPlayed(a, b, lastPlayed),
      LibrarySort.leastRecentlyPlayed => compareLastPlayed(
        a,
        b,
        lastPlayed,
        oldestFirst: true,
      ),
      LibrarySort.title => a.title.toLowerCase().compareTo(
        b.title.toLowerCase(),
      ),
      LibrarySort.mainStory => (a.hltb?.main ?? double.infinity).compareTo(
        b.hltb?.main ?? double.infinity,
      ),
      LibrarySort.recentlyAdded => b.addedAt.compareTo(a.addedAt),
      LibrarySort.criticHigh => compareRating(a, b, RatingKind.pcCritic, false),
      LibrarySort.criticLow => compareRating(a, b, RatingKind.pcCritic, true),
      LibrarySort.communityHigh => compareRating(
        a,
        b,
        RatingKind.community,
        false,
      ),
      LibrarySort.communityLow => compareRating(
        a,
        b,
        RatingKind.community,
        true,
      ),
    },
  );
  return result;
}
