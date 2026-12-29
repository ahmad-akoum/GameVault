import '../models/completion.dart';
import '../models/game.dart';
import 'catalog_rank.dart';
import 'completion_provider.dart';
import 'hltb_provider.dart';

typedef CatalogArtworkSearch =
    Future<List<CompletionResult>> Function(
      String title,
      CompletionCancellation cancellation,
    );

/// Uses the profile transport for completion data. The optional catalog lookup
/// enriches only exactly matched records and never supplies completion times.
class HltbCompletionProvider extends CompletionProvider {
  HltbCompletionProvider(this.website, {this.searchArtwork});

  final WebsiteHltbProvider website;
  final CatalogArtworkSearch? searchArtwork;
  final _recent = <CompletionId, CompletionResult>{};
  final _queries = <String, (DateTime, List<CompletionResult>)>{};
  final _exactArtworkChecks = <CompletionId, DateTime>{};

  @override
  String get id => 'hltb';
  @override
  String get label => 'HowLongToBeat';
  @override
  CompletionAccess get access => CompletionAccess.authorized;
  @override
  bool get canSaveIdentity => true;
  @override
  bool get requiresSubmit => true;

  @override
  CompletionResult? localResult(CompletionId key) => _recent[key];

  @override
  Future<Map<CompletionCategory, CompletionStats>> statistics(
    CompletionReference reference,
    CompletionCancellation cancellation,
  ) async {
    final gameId = int.tryParse(reference.id);
    if (!accepts(reference.provider) || gameId == null || gameId <= 0) {
      return const {};
    }
    return website.statistics(gameId, canceled: () => cancellation.canceled);
  }

  @override
  Future<CompletionResult?> resolve(
    CompletionReference reference,
    CompletionCancellation cancellation,
  ) async {
    if (!accepts(reference.provider) || cancellation.canceled) return null;
    final result =
        localResult(reference.key) ??
        (await search(
          reference.title,
          cancellation,
        )).where((row) => row.reference.key == reference.key).firstOrNull;
    if (result == null ||
        cancellation.canceled ||
        searchArtwork == null ||
        result.coverUrl != null && result.heroUrl != null) {
      return result;
    }
    final checked = _exactArtworkChecks[reference.key];
    if (checked != null &&
        DateTime.now().difference(checked) < const Duration(minutes: 2)) {
      return result;
    }
    // Broad results can contain the right game but omit that game's catalog
    // artwork, especially for DLC. Reuse its completion data on selection.
    final artwork = await _loadArtwork(result.reference.title, cancellation);
    if (cancellation.canceled) return result;
    final enriched = _withArtwork(result, artwork);
    _remember(enriched, exactArtwork: true);
    return enriched;
  }

  Future<List<CompletionResult>> _loadArtwork(
    String title,
    CompletionCancellation cancellation,
  ) async {
    final lookup = searchArtwork;
    if (lookup == null || cancellation.canceled) return [];
    try {
      return await lookup(
        title,
        cancellation,
      ).timeout(const Duration(seconds: 4), onTimeout: () => const []);
    } on CompletionFailure {
      return [];
    }
  }

  void _remember(CompletionResult result, {required bool exactArtwork}) {
    final key = result.reference.key;
    _recent.remove(key);
    _recent[key] = result;
    if (exactArtwork) _exactArtworkChecks[key] = DateTime.now();
    if (_recent.length > 80) {
      final oldest = _recent.keys.first;
      _recent.remove(oldest);
      _exactArtworkChecks.remove(oldest);
    }
  }

  @override
  Future<List<CompletionResult>> search(
    String title,
    CompletionCancellation cancellation,
  ) async {
    final query = title.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
    if (query.isEmpty || cancellation.canceled) return [];
    final cached = _queries[query];
    if (cached != null &&
        DateTime.now().difference(cached.$1) < const Duration(minutes: 10)) {
      return cached.$2;
    }
    try {
      final entries = await website.search(
        title,
        canceled: () => cancellation.canceled,
      );
      if (cancellation.canceled) return [];
      final artwork = entries.isEmpty
          ? const <CompletionResult>[]
          : await _loadArtwork(title, cancellation);
      if (cancellation.canceled) return [];
      final results = rankCatalog(
        title,
        entries.map((entry) {
          final result = completionFromHltbEntry(entry);
          return _withArtwork(
            result,
            artwork,
            previous: _recent[result.reference.key],
          );
        }),
      );
      for (final result in results) {
        _remember(
          result,
          exactArtwork: sameCatalogTitle(title, result.reference.title),
        );
      }
      _queries.remove(query);
      _queries[query] = (DateTime.now(), results);
      if (_queries.length > 12) _queries.remove(_queries.keys.first);
      return results;
    } on HltbFailure catch (failure) {
      throw switch (failure.statusCode) {
        401 || 403 => CompletionFailure.credentials,
        429 => CompletionFailure.rateLimited,
        _ when failure.state == HltbState.networkError =>
          CompletionFailure.offline,
        _ => CompletionFailure.unavailable,
      };
    }
  }
}

CompletionResult completionFromHltbEntry(
  HltbEntry entry, {
  List<CompletionResult> artwork = const [],
}) {
  CompletionStats stats(CompletionCategory category, double hours, int? count) {
    final hasAverage =
        hours.isFinite &&
        (hours > 0 ||
            hours == 0 && entry.reportedZeroAverages.contains(category.name));
    return CompletionStats(
      average: hasAverage ? Duration(seconds: (hours * 3600).round()) : null,
      submissions: count,
    );
  }

  final reference = CompletionReference(
    provider: 'hltb',
    id: '${entry.id}',
    title: entry.title,
    year: (entry.year ?? 0) > 0 ? entry.year : null,
    edition: switch (entry.catalogType) {
      'dlc' => 'Expansion',
      'mod' || 'hack' => 'Mod',
      _ => null,
    },
  );
  final result = CompletionResult(
    reference,
    sourceUrl: Uri.parse(entry.url),
    stats: {
      CompletionCategory.main: stats(
        CompletionCategory.main,
        entry.main,
        entry.mainSubmissions,
      ),
      CompletionCategory.extras: stats(
        CompletionCategory.extras,
        entry.extras,
        entry.extrasSubmissions,
      ),
      CompletionCategory.complete: stats(
        CompletionCategory.complete,
        entry.complete,
        entry.completeSubmissions,
      ),
    },
  );
  return artwork.isEmpty ? result : _withArtwork(result, artwork);
}

CompletionResult _withArtwork(
  CompletionResult result,
  List<CompletionResult> artwork, {
  CompletionResult? previous,
}) {
  final reference = result.reference;
  final preferred = exactCatalogMatch(
    reference.identity,
    artwork.where((item) => item.reference.provider != 'score-rawg'),
    artwork: true,
  );
  final fallback = exactCatalogMatch(
    reference.identity,
    artwork.where((item) => item.reference.provider == 'score-rawg'),
    artwork: true,
  );
  final match = preferred ?? fallback;
  if (match == null && previous == null) return result;
  final landscape =
      result.heroUrl ??
      preferred?.heroUrl ??
      fallback?.heroUrl ??
      previous?.heroUrl;
  final cover =
      result.coverUrl ??
      preferred?.coverUrl ??
      (fallback?.coverUrl == fallback?.heroUrl ? null : fallback?.coverUrl) ??
      previous?.coverUrl;
  return CompletionResult(
    CompletionReference(
      provider: reference.provider,
      id: reference.id,
      title: reference.title,
      year: reference.year ?? match?.reference.year ?? previous?.reference.year,
      edition:
          reference.edition ??
          match?.reference.edition ??
          previous?.reference.edition,
    ),
    sourceUrl: result.sourceUrl,
    artworkSource: result.heroUrl != null
        ? result.artworkSource
        : preferred?.heroUrl != null
        ? preferred?.sourceUrl
        : fallback?.heroUrl != null
        ? fallback?.sourceUrl
        : previous?.artworkSource ?? result.artworkSource ?? match?.sourceUrl,
    coverUrl: cover == landscape ? null : cover,
    heroUrl: landscape,
    genre: result.genre ?? match?.genre ?? previous?.genre,
    developer: result.developer ?? match?.developer ?? previous?.developer,
    stats: result.stats,
  );
}
