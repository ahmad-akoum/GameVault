import 'dart:async';

import 'package:flutter/material.dart';

import '../models/catalog_score.dart';
import '../models/completion.dart';
import '../services/completion_provider.dart';
import '../services/playstation_score_provider.dart';
import '../services/windows_games.dart';

class CatalogScores extends StatefulWidget {
  const CatalogScores({
    super.key,
    required this.result,
    required this.provider,
    this.link,
    this.onLoaded,
    this.lookup,
  });

  final CompletionResult result;
  final CompletionProvider provider;
  final CompletionReference? link, lookup;
  final ValueChanged<CompletionResult?>? onLoaded;

  @override
  State<CatalogScores> createState() => _CatalogScoresState();
}

class _CatalogScoresState extends State<CatalogScores> {
  CompletionCancellation? _request;
  CompletionResult? _loaded;
  CompletionFailure? _failure;
  bool _loading = false;
  final _pending = <CatalogScoreKind>{};
  final _fallback = <CatalogScoreKind, CatalogScore>{};
  MetacriticPlatform _platform = MetacriticPlatform.pc;

  CompletionReference get target =>
      widget.link ?? widget.lookup ?? widget.result.reference;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(CatalogScores oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((oldWidget.link ?? oldWidget.lookup ?? oldWidget.result.reference)
            .key !=
        target.key) {
      _load();
    }
  }

  void _load() {
    _request?.cancel();
    _loaded = null;
    _failure = null;
    _pending.clear();
    _fallback.clear();
    _loading = widget.provider.accepts(target.provider);
    if (!_loading) return;
    final request = _request = CompletionCancellation();
    unawaited(_fetch(request));
  }

  Future<void> _fetch(CompletionCancellation request) async {
    try {
      final result = await widget.provider.resolve(target, request);
      if (!mounted || request.canceled) return;
      setState(() {
        _loaded = result;
        _loading = false;
        if (result == null) _failure = CompletionFailure.unavailable;
      });
      widget.onLoaded?.call(result);
      unawaited(_loadConsoleIfNeeded());
    } catch (error) {
      if (!mounted || request.canceled) return;
      setState(() {
        _loading = false;
        _failure = error is CompletionFailure
            ? error
            : CompletionFailure.unavailable;
      });
    }
  }

  Future<void> _loadConsoleIfNeeded() async {
    final provider = widget.provider;
    final game = _loaded;
    final request = _request;
    final platform = _platform;
    final kind = platform.kind;
    if (platform == MetacriticPlatform.pc ||
        provider is! PlayStationScoreProvider ||
        game == null ||
        request == null ||
        request.canceled ||
        _pending.contains(kind) ||
        _fallback.containsKey(kind) ||
        game.scores.containsKey(kind) ||
        widget.result.scores.containsKey(kind) ||
        (target.provider != 'score-steam' &&
            target.year != null &&
            target.year != game.reference.year)) {
      return;
    }
    _pending.add(kind);
    try {
      final score = await (provider as PlayStationScoreProvider)
          .playStationMetascore(game.reference, platform, request);
      if (mounted && !request.canceled && score != null) {
        setState(() => _fallback[kind] = score);
      }
    } on Exception {
      // The secondary score can remain unavailable independently of PC
      // and the original community scores.
    } finally {
      if (!request.canceled) _pending.remove(kind);
    }
  }

  @override
  void dispose() {
    _request?.cancel();
    super.dispose();
  }

  Widget _group(
    BuildContext context,
    String label,
    List<CatalogScoreKind> kinds,
    Map<CatalogScoreKind, CatalogScore> scores, {
    int? columnsAtWidth,
    bool alignCards = false,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: theme.textTheme.titleLarge),
        const SizedBox(height: 10),
        LayoutBuilder(
          builder: (context, box) {
            final columns =
                columnsAtWidth ??
                (box.maxWidth < 520
                    ? 1
                    : box.maxWidth < 820
                    ? 2
                    : 3);
            final width = (box.maxWidth - (columns - 1) * 12) / columns;
            return Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final kind in kinds)
                  SizedBox(
                    width: width,
                    child: Card(
                      margin: EdgeInsets.zero,
                      color: colors.surfaceContainer,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(13),
                        side: BorderSide(color: colors.outlineVariant),
                      ),
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minHeight: alignCards || kind == _platform.kind
                              ? 202
                              : 0,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(15),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (kind == _platform.kind)
                                _criticHeader(theme)
                              else
                                Text(
                                  kind.label,
                                  style: theme.textTheme.titleMedium,
                                ),
                              const SizedBox(height: 8),
                              if (scores[kind] case final rating?) ...[
                                Row(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.baseline,
                                  textBaseline: TextBaseline.alphabetic,
                                  children: [
                                    Flexible(
                                      child: Text(
                                        rating.value.toStringAsFixed(
                                          kind == _platform.kind
                                              ? 0
                                              : kind == CatalogScoreKind.rawg
                                              ? 2
                                              : 1,
                                        ),
                                        style: theme.textTheme.headlineLarge
                                            ?.copyWith(color: colors.primary),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      kind.scale,
                                      style: theme.textTheme.bodySmall,
                                    ),
                                  ],
                                ),
                                if (rating.count case final count?)
                                  Text(
                                    '${MaterialLocalizations.of(context).formatDecimal(count)} ${kind == CatalogScoreKind.steam ? 'reviews' : 'ratings'}',
                                    style: theme.textTheme.bodySmall,
                                  ),
                                if (kind == CatalogScoreKind.steam)
                                  Text(
                                    'Steam purchases · all languages',
                                    style: theme.textTheme.bodySmall,
                                  ),
                                CatalogSourceLink(
                                  url: rating.source,
                                  compact: true,
                                ),
                                if (rating.via case final via?)
                                  CatalogSourceLink(url: via, compact: true),
                              ] else
                                Text(
                                  'N/A',
                                  style: theme.textTheme.headlineMedium
                                      ?.copyWith(
                                        color: colors.onSurfaceVariant,
                                      ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _criticHeader(ThemeData theme) => Row(
    children: [
      Expanded(child: Text('Metacritic', style: theme.textTheme.titleMedium)),
      PopupMenuButton<MetacriticPlatform>(
        tooltip: 'Metacritic platform',
        initialValue: _platform,
        onSelected: (platform) {
          setState(() => _platform = platform);
          unawaited(_loadConsoleIfNeeded());
        },
        itemBuilder: (context) => [
          for (final platform in MetacriticPlatform.values)
            PopupMenuItem(value: platform, child: Text(platform.label)),
        ],
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_platform.label, style: theme.textTheme.labelLarge),
              const Icon(Icons.arrow_drop_down, size: 18),
            ],
          ),
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final merged = {...widget.result.scores, ...?_loaded?.scores, ..._fallback};
    final catalogSource = _loaded?.sourceUrl ?? widget.result.sourceUrl;
    final local = widget.result.reference.provider == 'library';
    final art = local
        ? null
        : _loaded?.artworkSource ?? widget.result.artworkSource;
    final separate = art != null && art.host != catalogSource?.host;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.link case final link?)
          Text(
            'Linked catalog game · ${link.title}${link.edition == null ? '' : ' · ${link.edition}'}',
          ),
        if (catalogSource != null)
          Wrap(
            children: [
              CatalogSourceLink(
                url: catalogSource,
                label:
                    "${local || separate ? 'Catalog' : 'Catalog and artwork'} · ${catalogSource.host.replaceFirst('www.', '')}",
              ),
              if (separate)
                CatalogSourceLink(
                  url: art,
                  label: "Artwork · ${art.host.replaceFirst('www.', '')}",
                ),
            ],
          ),
        if (_loading)
          const Padding(
            padding: EdgeInsets.only(bottom: 12),
            child: LinearProgressIndicator(semanticsLabel: 'Loading scores'),
          ),
        if (_failure != null)
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(switch (_failure!) {
                CompletionFailure.offline =>
                  'The provider could not be reached.',
                CompletionFailure.rateLimited =>
                  'The provider is limiting requests. Try again later.',
                CompletionFailure.credentials =>
                  'The provider rejected its saved credentials.',
                CompletionFailure.invalidResponse =>
                  'The provider returned an unreadable response.',
                CompletionFailure.unavailable =>
                  'The catalog record could not be verified.',
              }),
              TextButton(
                onPressed: () => setState(_load),
                child: const Text('Retry'),
              ),
            ],
          ),
        LayoutBuilder(
          builder: (context, box) {
            final sideBySide =
                box.maxWidth >= 835 &&
                MediaQuery.textScalerOf(context).scale(1) <= 1.25;
            final critic = _group(
              context,
              'Critic score',
              [_platform.kind],
              merged,
              columnsAtWidth: 1,
              alignCards: sideBySide,
            );
            final community = _group(
              context,
              'Community scores',
              const [
                CatalogScoreKind.igdb,
                CatalogScoreKind.steam,
                CatalogScoreKind.rawg,
              ],
              merged,
              columnsAtWidth: sideBySide ? 3 : null,
              alignCards: sideBySide,
            );
            if (sideBySide) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: (box.maxWidth - 36) / 4, child: critic),
                  const SizedBox(width: 12),
                  Expanded(child: community),
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [critic, const SizedBox(height: 20), community],
            );
          },
        ),
      ],
    );
  }
}

class CatalogSourceLink extends StatelessWidget {
  const CatalogSourceLink({
    super.key,
    required this.url,
    this.label,
    this.compact = false,
  });
  final Uri url;
  final String? label;
  final bool compact;

  @override
  Widget build(BuildContext context) => TextButton.icon(
    style: compact
        ? TextButton.styleFrom(
            minimumSize: const Size(0, 32),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          )
        : null,
    onPressed: () async {
      try {
        await WindowsGames.openWeb(url.toString());
      } on Exception {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Could not open the source link.')),
          );
        }
      }
    },
    icon: const Icon(Icons.open_in_new, size: 14),
    label: Text(
      label ??
          switch (url.host.replaceFirst('www.', '')) {
            'store.steampowered.com' => 'Steam Store',
            'metacritic.com' => 'Metacritic',
            'isthereanydeal.com' => 'IsThereAnyDeal',
            'igdb.com' => 'IGDB',
            'rawg.io' => 'RAWG',
            'en.wikipedia.org' ||
            'ru.wikipedia.org' ||
            'fr.wikipedia.org' => 'Wikipedia',
            final host => host,
          },
    ),
  );
}
