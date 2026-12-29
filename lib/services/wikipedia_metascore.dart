part of 'rating_providers.dart';

/// Wikipedia is a secondary source. Keep both the official Metacritic link
/// and the exact article revision that supplied the score.
class _WikipediaMetascore {
  _WikipediaMetascore(this.api);
  final RatingApi api;
  final _cache =
      <
        (CompletionId, String, int, MetacriticPlatform),
        (DateTime, CatalogScore?)
      >{};
  Future<void> _queue = Future<void>.value();
  DateTime? _nextRequest;
  DateTime? _blockedUntil;

  Future<CatalogScore?> lookup(
    CompletionReference game,
    MetacriticPlatform platform,
    CompletionCancellation cancellation,
  ) {
    final year = game.year;
    if (year == null || game.title.length > 200 || cancellation.canceled) {
      return Future.value();
    }
    final key = (game.key, game.title, year, platform);
    final job = _queue.then((_) async {
      if (cancellation.canceled) return null;
      final cached = _cache[key];
      if (cached != null && DateTime.now().isBefore(cached.$1)) {
        return cached.$2;
      }
      if (_blockedUntil case final until? when DateTime.now().isBefore(until)) {
        return null;
      }
      final delay = _nextRequest?.difference(DateTime.now());
      if (delay != null && delay > Duration.zero) {
        await Future.any([
          Future<void>.delayed(delay),
          cancellation.whenCanceled,
        ]);
      }
      if (cancellation.canceled) return null;
      final score = await _request(game, platform, cancellation);
      _nextRequest = DateTime.now().add(const Duration(seconds: 1));
      if (cancellation.canceled) return null;
      _cache.remove(key);
      _cache[key] = (
        DateTime.now().add(
          score == null
              ? const Duration(minutes: 10)
              : const Duration(hours: 6),
        ),
        score,
      );
      if (_cache.length > 64) _cache.remove(_cache.keys.first);
      return score;
    });
    _queue = job.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return job;
  }

  Future<CatalogScore?> _request(
    CompletionReference game,
    MetacriticPlatform platform,
    CompletionCancellation cancel, {
    String? linkedEntity,
    String? linkedTitle,
    bool french = false,
  }) async {
    final ru = linkedEntity != null && !french;
    final host = french
        ? 'fr.wikipedia.org'
        : ru
        ? 'ru.wikipedia.org'
        : 'en.wikipedia.org';
    final base = _articleTitle(game);
    if (base.isEmpty || base.contains(RegExp(r'[|\x00-\x1f]'))) return null;
    // Catalogs sometimes capitalize every word. MediaWiki titles are
    // case-sensitive after the first letter. Batch one alternate spelling
    // without changing the reference, matching rules or request count.
    final alternate = platform == MetacriticPlatform.ps5 && linkedTitle == null
        ? base.replaceAllMapped(
            RegExp(
              r' (A|An|And|As|At|By|For|From|In|Of|On|Or|The|To|With)(?= )',
            ),
            (m) => m[0]!.toLowerCase(),
          )
        : base;
    final titles =
        linkedTitle ??
        [
          base,
          '$base (video game)',
          '$base (${game.year} video game)',
          if (alternate != base) alternate,
        ].join('|');
    try {
      final data = await api._request(
        Uri.https(host, '/w/api.php', {
          'action': 'query',
          'format': 'json',
          'formatversion': '2',
          'prop': 'revisions|pageprops',
          'rvprop': 'ids|content',
          'rvslots': 'main',
          'ppprop': 'disambiguation|wikibase_item',
          'redirects': '1',
          'maxlag': '5',
          'titles': titles,
        }),
        headers: const {
          'User-Agent':
              'GameVault/3.0.7 (https://github.com/ahmad-akoum/GameVault; PlayStation score citations)',
        },
        respectServiceBackoff: true,
      );
      if (data is! Map) return null;
      if (data['error'] case final Map error) {
        if (const {'maxlag', 'ratelimited'}.contains(error['code'])) {
          _blockedUntil = DateTime.now().add(const Duration(minutes: 1));
        }
        return null;
      }
      final query = data['query'];
      final pages = query is Map ? query['pages'] : null;
      if (pages is! List) return null;
      final matches = pages
          .whereType<Map>()
          .map((p) => _article(p, game, platform, linkedEntity, french))
          .nonNulls;
      final article = matches.singleOrNull;
      if (article == null) return null;
      final (id, clean, page) = article;
      final score = french
          ? _frenchScore(clean, game, platform)
          : _citedConsoleScore(clean, game, platform, ru);
      final entity = page['pageprops']?['wikibase_item'];
      // Cross-check only a missing platform, never disputed evidence.
      if (score == null &&
          linkedEntity == null &&
          entity is String &&
          RegExp(r'^Q[1-9][0-9]*$').hasMatch(entity) &&
          !cancel.canceled &&
          _missingPlatform(clean, platform)) {
        await Future.any([
          Future<void>.delayed(const Duration(seconds: 1)),
          cancel.whenCanceled,
        ]);
        if (cancel.canceled) return null;
        return _request(
          game,
          platform,
          cancel,
          linkedEntity: entity,
          // A bare aggregate may have an explicit platform citation in
          // French. Multi-platform tables use the Russian MC format instead.
          french: _reviews(
            clean,
            false,
          ).single['mc']!.trim().startsWith(RegExp(r'^[0-9]+\s*/\s*100')),
          linkedTitle: page['title'] as String,
        );
      }
      return score == null
          ? null
          : CatalogScore(
              score.$1.toDouble(),
              Uri.https(
                'www.metacritic.com',
                '/game/${score.$2}/critic-reviews/',
                {'platform': _platformSlug(platform)},
              ),
              via: Uri.https(host, '/w/index.php', {'oldid': '$id'}),
            );
    } on RatingFailure catch (failure) {
      if (failure.issue == RatingIssue.credentials) {
        _blockedUntil = DateTime.now().add(const Duration(minutes: 30));
      }
      return null;
    }
  }
}

final _wikiComment = RegExp(r'<!--[\s\S]*?-->');
final _wikiRef = RegExp(
  r'<ref\b([^>]*?)/\s*>|<ref\b([^>]*?)>([\s\S]*?)</ref\s*>',
  caseSensitive: false,
);
final _wikiRefName = RegExp(
  r'''(?:^|\s)name\s*=\s*(?:"([^"]+)"|'([^']+)'|([^\s"'=<>]+))''',
  caseSensitive: false,
);
String? _citationName(String attributes) {
  final name = _wikiRefName.firstMatch(attributes);
  return name?[1] ?? name?[2] ?? name?[3];
}

final _wikiTokens = RegExp(
  _wikiRef.pattern + r'|\{\{|\}\}|\[\[|\]\]|\|',
  caseSensitive: false,
);

/// Read top-level template fields, skipping nested templates, links and refs.
Map<String, String>? _wikiFields(String text, int start) {
  final fields = <String, String>{};
  var depth = 1, links = 0, fieldStart = -1;
  for (final token in _wikiTokens.allMatches(text, start + 2)) {
    final value = token[0];
    if (depth == 1 && links == 0 && (value == '|' || value == '}}')) {
      if (fieldStart >= 0) {
        final field = text.substring(fieldStart, token.start);
        final equals = field.indexOf('=');
        if (equals > 0) {
          final key = field.substring(0, equals).trim().toLowerCase();
          if (fields.containsKey(key)) return null;
          fields[key] = field.substring(equals + 1).trim();
        }
      }
      if (value == '}}') return fields;
      fieldStart = token.end;
    } else if (value == '{{') {
      depth++;
    } else if (value == '}}') {
      if (--depth < 1) return null;
    } else if (value == '[[') {
      links++;
    } else if (value == ']]') {
      if (--links < 0) return null;
    }
  }
  return null;
}

Map<String, String>? _wikiTemplate(String text, String template) {
  final matches = RegExp(
    '\\{\\{[ \\t]*$template(?=[ \\t]*[|\\r\\n])',
    caseSensitive: false,
  ).allMatches(text);
  if (matches.length != 1) return null;
  return _wikiFields(text, matches.single.start);
}

(int, String, Map)? _article(
  Map page,
  CompletionReference game,
  MetacriticPlatform platform,
  String? linkedEntity,
  bool french,
) {
  final props = page['pageprops'];
  final name = page['title'];
  if (page['ns'] != 0 ||
      page.containsKey('missing') ||
      name is! String ||
      props != null && (props is! Map || props.containsKey('disambiguation')) ||
      linkedEntity != null &&
          (props is! Map || props['wikibase_item'] != linkedEntity)) {
    return null;
  }
  final suffix = RegExp(
    r' \((?:([0-9]{4}) )?video game\)$',
    caseSensitive: false,
  ).firstMatch(name);
  if (suffix?[1] != null && suffix![1] != game.year.toString()) return null;
  final title = suffix == null ? name : name.substring(0, suffix.start);
  if (_wikiIdentity(title) != _wikiIdentity(_articleTitle(game))) return null;
  final revisions = page['revisions'];
  final revision = revisions is List ? revisions.singleOrNull : null;
  if (revision is! Map) return null;
  final id = revision['revid'];
  final slots = revision['slots'];
  final main = slots is Map ? slots['main'] : null;
  final text = main is Map ? main['content'] : null;
  if (id is! int || id <= 0 || text is! String) return null;
  final clean = text.replaceAll(_wikiComment, '');
  return _releaseMatches(clean, game, platform, linkedEntity != null, french)
      ? (id, clean, page)
      : null;
}

String _articleTitle(CompletionReference game) {
  final title = game.title.replaceAll('’', "'");
  final year = ' (${game.year})';
  return title.endsWith(year)
      ? title.substring(0, title.length - year.length)
      : title;
}

String _wikiIdentity(String value) => normalizeCompletionTitle(
  value
      .toLowerCase()
      .replaceAll(RegExp('[ōö]'), 'o')
      .replaceAll('&', ' and ')
      .replaceAllMapped(
        RegExp(r'\b(ii|iii|iv|v|vi|vii|viii|ix)\b'),
        (m) => _romanNumber[m[0]]!,
      ),
);
const _romanNumber = {
  'ii': '2',
  'iii': '3',
  'iv': '4',
  'v': '5',
  'vi': '6',
  'vii': '7',
  'viii': '8',
  'ix': '9',
};

String _platformSlug(MetacriticPlatform platform) =>
    platform == MetacriticPlatform.ps4 ? 'playstation-4' : 'playstation-5';

String _consoleLabel(MetacriticPlatform platform) =>
    platform == MetacriticPlatform.ps4
    ? '(?:PlayStation 4|PS4)'
    : '(?:PlayStation 5|PS5)';

RegExp _platformLabel(MetacriticPlatform platform) =>
    RegExp('\\b${_consoleLabel(platform)}\\b', caseSensitive: false);

bool _releaseMatches(
  String text,
  CompletionReference game,
  MetacriticPlatform platform,
  bool ru,
  bool french,
) {
  final info = _wikiTemplate(
    text,
    french
        ? 'infobox jeu vidéo'
        : ru
        ? 'Компьютерная игра'
        : '(?:infobox video game|video game infobox)',
  );
  final platforms = french
      ? (info?['plateforme'] ?? info?['plate-forme'] ?? '')
      : info?[ru ? 'платформа' : 'platforms'] ?? '';
  final release =
      (info?[french
                  ? 'date'
                  : ru
                  ? 'дата выпуска'
                  : 'released'] ??
              '')
          .replaceAll(_wikiRef, '');
  return RegExp(r'\b(?:19|20)\d{2}\b').firstMatch(release)?[0] ==
          game.year.toString() &&
      _platformLabel(platform).hasMatch(platforms);
}

// Only a platform-scoped critic URL in the Metacritic field can establish
// the platform of a percentage. Neither a general page nor a user score can.
(int, String)? _frenchScore(
  String text,
  CompletionReference game,
  MetacriticPlatform platform,
) {
  final table = _wikiTemplate(text, 'infobox notes de jeu vidéo');
  final field = table?['metacritic'];
  if (field == null || table!.containsKey('titre')) return null;
  final m = RegExp(
    r'^(\d{1,3})\s*%$',
  ).firstMatch(field.replaceAll(_wikiRef, '').trim());
  final score = int.tryParse(m?[1] ?? '');
  final body = _wikiRef.allMatches(field).singleOrNull?[3]?.trim();
  if (score == null ||
      score < 1 ||
      score > 100 ||
      body == null ||
      !RegExp(r'^\{\{Lien web\s*\|', caseSensitive: false).hasMatch(body)) {
    return null;
  }
  final ref = _wikiFields(body, 0);
  if (ref == null ||
      ref['sous-titre']?.toLowerCase() !=
          '${_platformSlug(platform).replaceAll('-', ' ')} critic reviews') {
    return null;
  }
  final slug = _consoleCriticSlug(
    RatingApi._url(ref['url']),
    _platformSlug(platform),
  );
  if (slug == null ||
      _wikiIdentity(slug) != _wikiIdentity(_articleTitle(game))) {
    return null;
  }
  return (score, slug);
}

List<Map<String, String>> _reviews(String text, bool ru) {
  final name = ru ? 'Оценки игры' : 'video game reviews';
  final starts = RegExp(
    '\\{\\{[ \\t]*$name(?=[ \\t]*[|\\r\\n])',
    caseSensitive: false,
  );
  final tables = <Map<String, String>>[];
  for (final start in starts.allMatches(text)) {
    final fields = _wikiFields(text, start.start);
    if (fields == null) return [];
    tables.add(fields);
  }
  return tables;
}

bool _missingPlatform(String text, MetacriticPlatform platform) {
  final table = _reviews(text, false).singleOrNull;
  final mc = table?['mc'];
  return mc != null &&
      !table!.containsKey('title') &&
      !_platformLabel(platform).hasMatch(mc) &&
      !mc.contains(_platformSlug(platform));
}

(int, String)? _citedConsoleScore(
  String text,
  CompletionReference game,
  MetacriticPlatform platform,
  bool ru,
) {
  final info = _wikiTemplate(
    text,
    ru ? 'Компьютерная игра' : '(?:infobox video game|video game infobox)',
  );
  final platforms = info?[ru ? 'платформа' : 'platforms'] ?? '';
  final tables = _reviews(text, ru);
  final label = _consoleLabel(platform);
  final scope = _platformSlug(platform);
  final consoleTitle = RegExp('^$label(?: version)?\$', caseSensitive: false);
  // A separate DLC or port table must not contribute to the main game's score.
  final candidates = tables.where(
    (t) =>
        !t.containsKey('title') ||
        consoleTitle.hasMatch(t['title']!) ||
        _wikiIdentity(t['title']!) == _wikiIdentity(_articleTitle(game)),
  );
  final table = candidates.singleOrNull;
  final mc = table?['mc'];
  if (mc == null) return null;
  final platformTable = consoleTitle.hasMatch(table?['title'] ?? '');
  final release = info?[ru ? 'дата выпуска' : 'released'] ?? '';
  final consoleRelease = RegExp(
    label + r'[^|]{0,8}\|[^|]{0,48}\b(?:19|20)\d{2}\b',
    caseSensitive: false,
  ).hasMatch(release);
  final rows = mc.split(RegExp(r'<br\s*/?\s*>', caseSensitive: false));
  final hits = <(int, String)>{};
  final named = <String, Set<String>>{};
  for (final ref in _wikiRef.allMatches(text)) {
    final name = _citationName(ref[2] ?? '');
    if (name != null && ref[3] != null) {
      named.putIfAbsent(name, () => {}).add(ref[3]!.trim());
    }
  }
  for (final row in rows) {
    final clean = row
        .replaceAll(_wikiRef, '')
        .replaceAll(
          RegExp(
            r'\{\{(?:efn(?:-la)?\|[^{}]*|two pixel space)\}\}',
            caseSensitive: false,
          ),
          '',
        )
        .trim();
    final suffix = RegExp(
      r'^(\d{1,3})\s*/\s*100\s*\(' + label + r'\)$',
      caseSensitive: false,
    ).firstMatch(clean);
    final explicit =
        suffix ??
        RegExp(
          '^(?:\\($label\\)|$label'
          r'\s*:)\s*(\d{1,3})\s*/\s*100$',
          caseSensitive: false,
        ).firstMatch(clean);
    final exclusive =
        platforms.trim().toLowerCase() == '[[${scope.replaceAll('-', ' ')}]]';
    final bare = rows.length == 1
        ? RegExp(r'^(\d{1,3})\s*/\s*100$').firstMatch(clean)
        : null;
    final score = int.tryParse((explicit ?? bare)?[1] ?? '');
    if (score == null || score < 1 || score > 100) {
      if (_platformLabel(platform).hasMatch(clean)) return null;
      continue;
    }

    final slugs = <String>{};
    final scopes = <String>{};
    var citations = 0;
    var explicitlyScoped = 0;
    for (final ref in _wikiRef.allMatches(row)) {
      final name = _citationName(ref[1] ?? ref[2] ?? '');
      final bodies = name == null
          ? {if (ref[3] != null) ref[3]!.trim()}
          : named[name];
      if (bodies == null || bodies.length != 1) return null;
      final body = bodies.single;
      // An unlabeled shared value is usable only if every citation names the
      // same edition and explicitly identifies a distinct official platform.
      final scoped = explicit == null && !platformTable
          ? _explicitCriticPlatform(body)
          : null;
      citations++;
      if (scoped != null) explicitlyScoped++;
      final citationScope = scoped ?? scope;
      final slug = _consoleCitationSlug(
        body,
        citationScope,
        explicitPlatform: explicit != null || platformTable,
      );
      if (slug == null ||
          _wikiIdentity(_articleTitle(game)) != _wikiIdentity(slug)) {
        return null;
      }
      slugs.add(slug);
      scopes.add(citationScope);
    }
    if (slugs.length != 1 || !scopes.contains(scope)) return null;
    if (scopes.length > 1 &&
        (scopes.length != citations || explicitlyScoped != citations)) {
      return null;
    }
    if (explicit == null &&
        !exclusive &&
        !platformTable &&
        !consoleRelease &&
        scopes.length < 2) {
      return null;
    }
    hits.add((score, slugs.single));
  }
  return hits.length == 1 ? hits.single : null;
}

String? _explicitCriticPlatform(String citation) {
  final fields = _wikiFields(citation, 0);
  final url = RatingApi._url(fields?['url']);
  final platform = url?.queryParameters['platform'];
  return const {
            'playstation-4',
            'playstation-5',
            'xbox-series-x',
          }.contains(platform) &&
          _consoleCriticSlug(url, platform!) != null
      ? platform
      : null;
}

String? _consoleCitationSlug(
  String citation,
  String platform, {
  required bool explicitPlatform,
}) {
  final template = RegExp(
    r'^\{\{\s*(cite web|cite metacritic)\s*\|',
    caseSensitive: false,
  ).firstMatch(citation);
  if (template == null) return null;
  final fields = _wikiFields(citation, 0);
  if (fields == null) return null;
  if (template[1]!.toLowerCase() == 'cite metacritic') {
    final slug = fields['id'];
    if (fields['type'] != 'game' ||
        fields['vgtype'] != platform ||
        slug == null ||
        !RegExp(r'^[a-z0-9-]{1,180}$').hasMatch(slug)) {
      return null;
    }
    return slug;
  }
  if (fields['url-status']?.toLowerCase() == 'dead') return null;
  final url = RatingApi._url(fields['url']);
  final slug = _consoleCriticSlug(url, platform);
  if (slug != null || url == null) return slug;
  final consoleTitle = RegExp(
    ' for ${platform.replaceAll('-', ' ')} (?:Critic )?Reviews\$',
    caseSensitive: false,
  ).hasMatch(fields['title'] ?? '');
  if (!explicitPlatform && !consoleTitle) return null;

  // A generic game citation needs a PS5-labeled score in the same cell.
  // A URL scoped to another platform cannot be used this way.
  final path = url.pathSegments.where((s) => s.isNotEmpty).toList();
  if (url.hasQuery ||
      !(path.length == 2 ||
          path.length == 3 && path.last == 'critic-reviews') ||
      path.first != 'game') {
    return null;
  }
  return _consoleCriticSlug(
    url.replace(queryParameters: {'platform': platform}),
    platform,
  );
}
