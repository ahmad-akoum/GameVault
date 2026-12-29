import 'package:flutter/material.dart';

import '../models/game.dart';
import '../models/game_rating.dart';
import '../services/rating_providers.dart';
import '../services/windows_games.dart';
import '../state/ratings_controller.dart';

class GameRatings extends StatelessWidget {
  const GameRatings({
    super.key,
    required this.game,
    required this.controller,
    this.openSource = _openWeb,
    this.expanded = false,
  });
  final VaultGame game;
  final RatingsController? controller;
  final bool expanded;
  final Future<void> Function(Uri) openSource;
  static Future<void> _openWeb(Uri source) =>
      WindowsGames.openWeb(source.toString());

  @override
  Widget build(BuildContext context) {
    final ratings = controller;
    final target = RatingTarget.fromGame(game);
    final loading = ratings?.loading(game) == true;
    final enabled = target != null && ratings?.configured == true;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LayoutBuilder(
          builder: (context, limits) {
            final stack =
                limits.maxWidth < 280 ||
                MediaQuery.textScalerOf(context).scale(14) > 20;
            final cards = [
              for (final kind in RatingKind.values)
                _RatingCard(
                  kind: kind,
                  rating: ratings?.rating(game, kind),
                  isStale: ratings?.stale,
                  openSource: openSource,
                ),
            ];
            return ConstrainedBox(
              constraints: BoxConstraints(maxWidth: expanded ? 1440 : 480),
              child: !stack
                  ? IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(child: cards.first),
                          const SizedBox(width: 8),
                          Expanded(child: cards.last),
                        ],
                      ),
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        cards.first,
                        const SizedBox(height: 8),
                        cards.last,
                      ],
                    ),
            );
          },
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const ValueKey('refreshGameRatings'),
            style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
            onPressed: enabled && !loading && ratings?.refreshingLibrary != true
                ? () => ratings!.refresh(game, force: true)
                : null,
            icon: loading
                ? const SizedBox.square(
                    dimension: 13,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh, size: 15),
            label: Text(loading ? 'Refreshing ratings…' : 'Refresh ratings'),
          ),
        ),
        if (ratings?.gameSummary(game) case final RatingRefreshSummary summary)
          if (!loading)
            Semantics(
              liveRegion: true,
              child: Text(
                summary.message(individual: true),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
        if (ratings?.cacheFailed == true)
          Text(
            'Rating cache is unavailable.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        for (final kind in RatingKind.values)
          if (ratings?.slot(game, kind)?.issue case final RatingIssue issue)
            Text(
              '${kind == RatingKind.pcCritic ? 'Metacritic' : 'IGDB'}: ${switch (issue) {
                RatingIssue.credentials => 'check provider credentials',
                RatingIssue.rateLimited => 'provider limit reached; try again later',
                _ => 'temporarily unavailable; try again',
              }}.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
        if (!enabled)
          Text(
            target == null
                ? 'No verified rating match for this game.'
                : 'Rating providers are not configured.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
      ],
    );
  }
}

class _RatingCard extends StatelessWidget {
  const _RatingCard({
    required this.kind,
    required this.rating,
    this.isStale,
    required this.openSource,
  });
  final RatingKind kind;
  final GameRating? rating;
  final bool Function(GameRating)? isStale;
  final Future<void> Function(Uri) openSource;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final critic = kind == RatingKind.pcCritic;
    final value = rating;
    final stale = value != null && isStale?.call(value) == true;
    final bright = theme.brightness == Brightness.light;
    final scoreColor = value == null || !critic
        ? (critic || value == null ? colors.onSurface : colors.primary)
        : value.score >= 75
        ? (bright ? const Color(0xff166534) : const Color(0xff86efac))
        : value.score >= 50
        ? (bright ? const Color(0xff854d0e) : const Color(0xfffde047))
        : colors.error;
    final label = critic ? 'Metacritic' : 'IGDB Community';
    final caption = critic
        ? 'PC Critic Score'
        : value == null
        ? 'Game-wide'
        : '${value.votes} votes · game-wide';
    final attribution = switch (value?.provider) {
      RatingProvider.isThereAnyDeal => 'via IsThereAnyDeal',
      RatingProvider.rawg => 'via RAWG',
      RatingProvider.steamStore => 'via Steam Store',
      _ => null,
    };
    return Material(
      key: ValueKey(kind),
      color: colors.surfaceContainerHigh,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: colors.outlineVariant),
        borderRadius: BorderRadius.circular(10),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: value == null
            ? null
            : () async {
                try {
                  await openSource(value.source);
                } catch (_) {
                  if (context.mounted) {
                    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                      const SnackBar(
                        content: Text('Could not open the rating source.'),
                      ),
                    );
                  }
                }
              },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: theme.textTheme.labelLarge),
              const SizedBox(height: 2),
              Wrap(
                spacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    value == null ? 'N/A' : '${value.score.round()}/100',
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: scoreColor,
                    ),
                  ),
                  if (value != null)
                    Icon(
                      Icons.open_in_new,
                      size: 12,
                      color: colors.onSurfaceVariant,
                    ),
                ],
              ),
              Text(caption, style: theme.textTheme.bodySmall),
              if (attribution != null || stale)
                Text(
                  [?attribution, if (stale) 'Cached'].join(' · '),
                  style: theme.textTheme.bodySmall,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
