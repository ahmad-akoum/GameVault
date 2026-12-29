import '../models/completion.dart';

final RegExp _words = RegExp(r'[\p{L}\p{N}]+', unicode: true);
const _editionWords = {
  'edition',
  'remastered',
  'remaster',
  'remake',
  'expansion',
  'dlc',
  'bundle',
};

final _initialism = RegExp(r'\b(?:[a-z]\.){2,}[a-z]?');
const _roman = {
  'ii': '2',
  'iii': '3',
  'iv': '4',
  'v': '5',
  'vi': '6',
  'vii': '7',
  'viii': '8',
  'ix': '9',
};

List<String> _tokens(String title) {
  final text = title
      .toLowerCase()
      .replaceAll(RegExp(r"['’]s\b"), '')
      .replaceAllMapped(_initialism, (m) {
        final letters = m[0]!;
        return letters.replaceAll('.', '') + (letters.endsWith('.') ? ' ' : '');
      });
  return _words
      .allMatches(text)
      .map((m) => _roman[m[0]] ?? m[0]!)
      .toList(growable: false);
}

/// Expand numbered franchise aliases for catalog requests only. Keep the
/// complete subtitle and never use an alias to verify a score or artwork.
String scoreSearchQuery(String input) {
  final match = RegExp(
    r'^(gta|rdr|ff|grand theft auto|red dead redemption|final fantasy)\s*([1-9]\d?|[ivx]+)\b',
    caseSensitive: false,
  ).firstMatch(input.trim());
  if (match == null) return input;
  final series = match[1]!.toLowerCase();
  const numerals = [
    'I',
    'II',
    'III',
    'IV',
    'V',
    'VI',
    'VII',
    'VIII',
    'IX',
    'X',
    'XI',
    'XII',
    'XIII',
    'XIV',
    'XV',
    'XVI',
  ];
  final number =
      int.tryParse(match[2]!) ?? numerals.indexOf(match[2]!.toUpperCase()) + 1;
  if (number < 1 || number > numerals.length) return input;
  final name = switch (series) {
    'gta' || 'grand theft auto' => 'Grand Theft Auto ${numerals[number - 1]}',
    'ff' || 'final fantasy' => 'Final Fantasy ${numerals[number - 1]}',
    _ => 'Red Dead Redemption $number',
  };
  return name + input.trim().substring(match.end);
}

/// RAWG sometimes appends the year as a disambiguator. Remove it only
/// when confirmed by the record itself, never as a general edition rule.
String catalogArtworkTitle(CatalogIdentity game) {
  final year = ' (${game.year})';
  return game.year != null && game.title.endsWith(year)
      ? game.title.substring(0, game.title.length - year.length)
      : game.title;
}

/// Text equivalence is only used between records with an independently
/// verified Steam AppID. Edition words remain part of the identity.
bool sameCatalogTitle(Object? a, Object? b) {
  if (a is! String || b is! String) return false;
  final left = _tokens(a).join(' ');
  return left.isNotEmpty && left == _tokens(b).join(' ');
}

/// Cross-catalog lookup requires an exact normalized title. Conflicting release
/// years or edition categories are rejected, and ambiguous results stay visible
/// for explicit selection.
CompletionResult? exactCatalogMatch(
  CatalogIdentity target,
  Iterable<CompletionResult> results, {
  bool artwork = false,
}) {
  String? kind(String? edition) => switch (edition?.toLowerCase()) {
    'base game' || 'main game' || 'game' => 'base',
    'dlc' ||
    'addon' ||
    'add-on' ||
    'expansion' ||
    'standalone expansion' => 'expansion',
    'remaster' || 'remastered' => 'remaster',
    'remake' => 'remake',
    'bundle' || 'pack' => 'bundle',
    _ => null,
  };
  final wantedKind = kind(target.edition);
  final plausible = results.where((result) {
    final ref = result.reference;
    final actualKind = kind(ref.edition);
    final annotated = artwork && target.year != null && target.year == ref.year;
    return (annotated
            ? sameCatalogTitle(
                catalogArtworkTitle(target),
                catalogArtworkTitle(ref.identity),
              )
            : sameCatalogTitle(target.title, ref.title)) &&
        (target.year == null || ref.year == null || target.year == ref.year) &&
        (wantedKind == null || actualKind == null || wantedKind == actualKind);
  }).toList();
  if (target.year != null) {
    final exactYear = plausible.where(
      (item) => item.reference.year == target.year,
    );
    if (exactYear.isNotEmpty) {
      return exactYear.length == 1 ? exactYear.single : null;
    }
  }
  return plausible.length == 1 ? plausible.single : null;
}

/// Preserve every result and each provider identity. Catalog ordering is the
/// final tiebreaker when the title and edition supply the same evidence.
List<CompletionResult> rankCatalog(
  String query,
  Iterable<CompletionResult> results,
) {
  final words = _tokens(query);
  if (words.isEmpty) return results.toList(growable: false);
  final full = words.join(' ');
  final candidateYear = int.tryParse(words.last);
  final year =
      words.length > 1 &&
          candidateYear != null &&
          candidateYear >= 1970 &&
          candidateYear <= 2100
      ? candidateYear
      : null;
  final wantedWords = year == null
      ? words
      : words.take(words.length - 1).toList();
  final wanted = wantedWords.join(' ');
  final explicitEdition = words.any(_editionWords.contains);
  final order = <(CompletionResult, int, int, int, int, int, int)>[];
  for (final (index, result) in results.indexed) {
    final ref = result.reference;
    final tokens = _tokens(ref.title);
    final title = tokens.join(' ');
    final edition = _tokens(ref.edition ?? '');
    final isEdition = [...tokens, ...edition].any(_editionWords.contains);
    final labeledTitle = [...tokens, ...edition].join(' ');
    final subtitle = ref.title.split(RegExp(r':|\s[-–—]\s'));
    final match = switch (title) {
      _ when title == full || title == wanted || labeledTitle == wanted => 0,
      _ when title.startsWith('$wanted ') => 1,
      _ when title.startsWith(wanted) => 2,
      _
          when tokens.any((word) => word.startsWith(wanted)) ||
              title.contains(' $wanted') =>
        3,
      _
          when wantedWords.every(
            (w) => tokens.any((word) => word.startsWith(w)),
          ) =>
        4,
      _ => 5,
    };
    order.add((
      result,
      match,
      year != null && ref.year != year ? 1 : 0,
      !explicitEdition && isEdition ? 1 : 0,
      subtitle.length > 1 && _tokens(subtitle.first).join(' ') == wanted
          ? 0
          : 1,
      tokens.length,
      index,
    ));
  }
  order.sort((a, b) {
    final comparisons = [
      a.$2.compareTo(b.$2),
      a.$3.compareTo(b.$3),
      a.$4.compareTo(b.$4),
      a.$5.compareTo(b.$5),
      a.$6.compareTo(b.$6),
      a.$7.compareTo(b.$7),
    ];
    return comparisons.firstWhere((value) => value != 0, orElse: () => 0);
  });
  return order.map((row) => row.$1).toList(growable: false);
}
