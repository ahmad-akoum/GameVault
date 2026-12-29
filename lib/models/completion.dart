import 'catalog_score.dart';

enum CompletionCategory {
  main('Main Story'),
  extras('Main + Extras'),
  complete('Completionist');

  const CompletionCategory(this.label);
  final String label;
}

class CompletionStats {
  const CompletionStats({
    this.average,
    this.median,
    this.rushed,
    this.leisure,
    this.submissions,
  });

  final Duration? average, median, rushed, leisure;
  final int? submissions;
}

typedef CompletionId = ({String provider, String id});
typedef CatalogIdentity = ({String title, int? year, String? edition});

/// Only identities and display metadata are portable. Estimates and artwork
/// are supplied on demand by the provider, subject to its own permissions.
class CompletionReference {
  const CompletionReference({
    required this.provider,
    required this.id,
    required this.title,
    this.year,
    this.edition,
  });
  final String provider, id, title;
  final int? year;
  final String? edition;

  CompletionId get key => (provider: provider, id: id);
  CatalogIdentity get identity => (title: title, year: year, edition: edition);

  Map<String, Object?> toJson() => {
    'provider': provider,
    'id': id,
    'title': title,
    if (year != null) 'year': year,
    if (edition != null) 'edition': edition,
  };

  factory CompletionReference.fromJson(Map<String, dynamic> json) {
    final provider = json['provider'] as String;
    final id = json['id'] as String;
    final title = json['title'] as String;
    final edition = json['edition'] as String?;
    if (!RegExp(r'^[a-z][a-z0-9_-]{0,39}$').hasMatch(provider) ||
        id.trim().isEmpty ||
        id.length > 200 ||
        title.trim().isEmpty ||
        title.length > 500 ||
        (edition?.length ?? 0) > 200) {
      throw const FormatException('Invalid completion identity');
    }
    return CompletionReference(
      provider: provider,
      id: id,
      title: title,
      year: json['year'] as int?,
      edition: edition,
    );
  }
}

class CompletionResult {
  const CompletionResult(
    this.reference, {
    this.stats = const {},
    this.genre,
    this.developer,
    this.coverPath,
    this.heroPath,
    this.sourceUrl,
    this.coverUrl,
    this.heroUrl,
    this.artworkSource,
    this.scores = const {},
  });

  final CompletionReference reference;
  final Map<CompletionCategory, CompletionStats> stats;
  final String? genre, developer, coverPath, heroPath;
  final Uri? sourceUrl;
  final String? coverUrl, heroUrl;
  final Uri? artworkSource;
  final Map<CatalogScoreKind, CatalogScore> scores;
}

/// User-owned bookmark and explicit link records. Never includes credentials,
/// estimates, artwork paths or transient provider responses.
class CompletionLibrary {
  const CompletionLibrary({this.saved = const {}, this.links = const {}});
  final Map<CompletionId, CompletionReference> saved;
  final Map<int, CompletionReference> links;

  bool get isEmpty => saved.isEmpty && links.isEmpty;

  CompletionLibrary bookmark(CompletionReference ref) {
    final next = Map.of(saved);
    if (next.containsKey(ref.key)) {
      next.remove(ref.key);
    } else {
      next[ref.key] = ref;
    }
    return CompletionLibrary(saved: Map.unmodifiable(next), links: links);
  }

  CompletionLibrary link(int game, CompletionReference ref) =>
      CompletionLibrary(
        saved: saved,
        links: Map.unmodifiable({...links, game: ref}),
      );

  CompletionLibrary withoutGame(int game) => !links.containsKey(game)
      ? this
      : CompletionLibrary(
          saved: saved,
          links: Map.unmodifiable(Map.of(links)..remove(game)),
        );

  Map<String, Object?> toJson() => {
    'saved': saved.values.map((item) => item.toJson()).toList(),
    'links': {
      for (final entry in links.entries) '${entry.key}': entry.value.toJson(),
    },
  };

  factory CompletionLibrary.fromJson(Map<String, dynamic> json) {
    final list = (json['saved'] as List)
        .map(
          (e) =>
              CompletionReference.fromJson(Map<String, dynamic>.from(e as Map)),
        )
        .toList();
    final saved = {for (final ref in list) ref.key: ref};
    if (saved.length != list.length) {
      throw const FormatException('Duplicate completion bookmark');
    }
    final rawLinks = json['links'] as Map<String, dynamic>;
    return CompletionLibrary(
      saved: Map.unmodifiable(saved),
      links: Map.unmodifiable({
        for (final entry in rawLinks.entries)
          int.parse(entry.key): CompletionReference.fromJson(
            Map<String, dynamic>.from(entry.value as Map),
          ),
      }),
    );
  }
}
