import '../services/steam_installation.dart';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import '../models/game.dart';
import '../models/game_rating.dart';
import '../models/artwork_presentation.dart';
import 'artwork_image.dart';
import 'responsive.dart';
import '../services/steam_updates.dart';
import 'steam_update_indicator.dart';

class GameArtwork extends StatelessWidget {
  static final _backgroundBlur = ui.ImageFilter.blur(
    sigmaX: 18,
    sigmaY: 18,
    tileMode: ui.TileMode.clamp,
  );
  const GameArtwork({
    super.key,
    this.path,
    this.url,
    required this.title,
    this.fit = BoxFit.cover,
    this.fullResolution = false,
    this.showFallbackTitle = true,
    this.presentation,
  });
  final String? path, url;
  final String title;
  final BoxFit fit;
  final bool fullResolution, showFallbackTitle;
  final ArtworkPresentation? presentation;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget fallback() => LayoutBuilder(
      builder: (context, constraints) {
        if (!showFallbackTitle ||
            constraints.maxWidth < 100 ||
            constraints.maxHeight < 130) {
          return ColoredBox(
            color: scheme.surfaceContainerHighest,
            child: Center(
              child: Icon(
                Icons.videogame_asset_outlined,
                size: 22,
                color: scheme.onSurfaceVariant,
              ),
            ),
          );
        }
        return ColoredBox(
          color: scheme.surfaceContainerHighest,
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.videogame_asset_outlined,
                    size: 32,
                    color: scheme.onSurfaceVariant,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final dpr = MediaQuery.devicePixelRatioOf(context);
        final mode = presentation?.mode;
        final fit = mode == ArtworkFit.contain || mode == ArtworkFit.blurred
            ? BoxFit.contain
            : mode == ArtworkFit.crop
            ? BoxFit.cover
            : this.fit;
        final zoom = mode == ArtworkFit.crop
            ? presentation!.zoom.clamp(1.0, 3.0)
            : 1.0;
        final alignment = mode == ArtworkFit.crop
            ? Alignment(
                presentation!.x.clamp(-1.0, 1.0),
                presentation!.y.clamp(-1.0, 1.0),
              )
            : Alignment.center;
        ImageProvider sized(ImageProvider source, {bool background = false}) {
          if (background) return ArtworkImage(source, 256, 256, BoxFit.contain);
          if (fullResolution ||
              !constraints.hasBoundedWidth ||
              !constraints.hasBoundedHeight ||
              constraints.maxWidth <= 0 ||
              constraints.maxHeight <= 0) {
            return source;
          }
          return ArtworkImage(
            source,
            artworkBucket(constraints.maxWidth * dpr * zoom),
            artworkBucket(constraints.maxHeight * dpr * zoom),
            fit,
          );
        }

        Widget render(ImageProvider source, Widget Function() failure) {
          Widget image = Image(
            image: sized(source),
            fit: fit,
            alignment: alignment,
            filterQuality: FilterQuality.medium,
            errorBuilder: (_, error, stack) => failure(),
          );
          if (mode == ArtworkFit.blurred &&
              constraints.hasBoundedWidth &&
              constraints.hasBoundedHeight) {
            return RepaintBoundary(
              child: ClipRect(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ImageFiltered(
                      imageFilter: _backgroundBlur,
                      child: Image(
                        image: sized(source, background: true),
                        fit: BoxFit.cover,
                        errorBuilder: (_, error, stack) =>
                            ColoredBox(color: scheme.surfaceContainerHighest),
                      ),
                    ),
                    ColoredBox(color: scheme.scrim.withValues(alpha: .18)),
                    image,
                  ],
                ),
              ),
            );
          }
          if (zoom > 1 &&
              constraints.hasBoundedWidth &&
              constraints.hasBoundedHeight) {
            image = ClipRect(
              child: OverflowBox(
                alignment: alignment,
                minWidth: constraints.maxWidth * zoom,
                maxWidth: constraints.maxWidth * zoom,
                minHeight: constraints.maxHeight * zoom,
                maxHeight: constraints.maxHeight * zoom,
                child: image,
              ),
            );
          }
          return image;
        }

        Widget remote() =>
            url == null ? fallback() : render(NetworkImage(url!), fallback);
        if (path == null) return remote();
        return render(FileImage(File(path!)), remote);
      },
    );
  }
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.title, {super.key, this.action});
  final String title;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: AdaptiveRow(
      children: [
        Expanded(
          child: Text(title, style: Theme.of(context).textTheme.titleLarge),
        ),
        ?action,
      ],
    ),
  );
}

class PageHeading extends StatelessWidget {
  const PageHeading(this.title, this.subtitle, {super.key, this.action});
  final String title, subtitle;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(
      bottom: MediaQuery.sizeOf(context).height < 900 ? 16 : 24,
    ),
    child: AdaptiveRow(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.headlineLarge),
              if (subtitle.isNotEmpty) const SizedBox(height: 5),
              if (subtitle.isNotEmpty)
                Text(
                  subtitle,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ),
        ?action,
      ],
    ),
  );
}

class EmptyLibrary extends StatelessWidget {
  const EmptyLibrary({
    super.key,
    required this.onScan,
    this.filtered = false,
    this.favorites = false,
  });
  final VoidCallback onScan;
  final bool filtered, favorites;
  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 510),
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                favorites ? Icons.favorite_border : Icons.shelves,
                size: 55,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
              const SizedBox(height: 22),
              Text(
                filtered
                    ? 'No games match this view'
                    : favorites
                    ? 'Keep your favorites close'
                    : 'A library that’s yours',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.headlineMedium,
              ),
              const SizedBox(height: 12),
              Text(
                filtered
                    ? 'Try another search or status filter.'
                    : favorites
                    ? 'Mark a game with the heart icon and it will appear here.'
                    : 'Find the games installed in your Steam libraries, then choose the ones you want to keep in GameVault.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  height: 1.6,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              if (!filtered && !favorites) ...[
                const SizedBox(height: 26),
                FilledButton.icon(
                  onPressed: onScan,
                  icon: const Icon(Icons.folder_open, size: 18),
                  label: const Text('Find Steam games'),
                ),
                const SizedBox(height: 14),
                Text(
                  'Local library • No account required',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ],
          ),
        ),
      ),
    ),
  );
}

class GameTile extends StatefulWidget {
  const GameTile({
    super.key,
    required this.game,
    required this.onOpen,
    required this.onFavorite,
    this.update = SteamUpdateEvidence.unknown,
    this.notInstalled = false,
    this.pcMetascore,
    this.igdbRating,
  });
  final VaultGame game;
  final SteamUpdateEvidence update;
  final bool notInstalled;
  final GameRating? pcMetascore, igdbRating;
  final VoidCallback onOpen, onFavorite;
  @override
  State<GameTile> createState() => _GameTileState();
}

class _GameTileState extends State<GameTile> {
  final hover = ValueNotifier(false);
  @override
  void dispose() {
    hover.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final g = widget.game;
    final scheme = Theme.of(context).colorScheme;
    return MouseRegion(
      onEnter: (_) => hover.value = true,
      onExit: (_) => hover.value = false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: GameArtwork(
                    path: g.coverPath,
                    presentation: g.artwork?.coverDisplay,
                    title: g.title,
                    fit: g.artwork?.coverContained == true
                        ? BoxFit.contain
                        : BoxFit.cover,
                  ),
                ),
                Material(
                  color: Colors.transparent,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: widget.onOpen,
                    child: ValueListenableBuilder<bool>(
                      valueListenable: hover,
                      builder: (context, highlight, _) => AnimatedContainer(
                        duration: const Duration(milliseconds: 120),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: highlight
                                ? scheme.primary
                                : Colors.transparent,
                            width: 2,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  top: 7,
                  right: 7,
                  child: ValueListenableBuilder<bool>(
                    valueListenable: hover,
                    builder: (context, over, button) =>
                        over ||
                            g.favorite ||
                            MediaQuery.sizeOf(context).width >= 1100
                        ? button!
                        : const SizedBox.shrink(),
                    child: Material(
                      color: const Color(0xcc06101e),
                      shape: const CircleBorder(),
                      child: IconButton(
                        tooltip: g.favorite
                            ? 'Remove favorite'
                            : 'Add favorite',
                        onPressed: widget.onFavorite,
                        icon: Icon(
                          g.favorite ? Icons.favorite : Icons.favorite_border,
                          size: 18,
                          color: g.favorite
                              ? const Color(0xff68edc0)
                              : Colors.white,
                        ),
                        constraints: const BoxConstraints.tightFor(
                          width: 32,
                          height: 32,
                        ),
                      ),
                    ),
                  ),
                ),
                if (widget.notInstalled ||
                    (g.showsSteamUpdates && widget.update.badge != null))
                  Positioned(
                    top: 7,
                    left: 7,
                    right: 45,
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: widget.notInstalled
                          ? DecoratedBox(
                              decoration: BoxDecoration(
                                color: scheme.surfaceContainerHighest,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 4,
                                ),
                                child: Text(
                                  'Not Installed',
                                  style: TextStyle(
                                    color: scheme.onSurfaceVariant,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            )
                          : SteamUpdateBadge(evidence: widget.update),
                    ),
                  ),
                if (widget.pcMetascore != null || widget.igdbRating != null)
                  Positioned(
                    left: 7,
                    right: 7,
                    bottom: 7,
                    child: IgnorePointer(
                      child: Wrap(
                        spacing: 4,
                        runSpacing: 4,
                        children: [
                          if (widget.pcMetascore case final GameRating score)
                            _RatingBadge(
                              score: score,
                              label: 'MC',
                              description: 'Metacritic PC critic score',
                            ),
                          if (widget.igdbRating case final GameRating score)
                            _RatingBadge(
                              score: score,
                              label: 'IGDB',
                              description: 'IGDB game-wide community rating',
                            ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: InkWell(
              onTap: widget.onOpen,
              child: Tooltip(
                message: g.title,
                child: Text(
                  g.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    fontSize: (MediaQuery.sizeOf(context).width * .009).clamp(
                      15.0,
                      21.0,
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: g.status == GameStatus.playing
                      ? scheme.primary
                      : scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  g.status.label,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              if (g.hltb != null && g.hltb!.main > 0)
                Text(
                  '${g.hltb!.main.round()}h main',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _RatingBadge extends StatelessWidget {
  const _RatingBadge({
    required this.score,
    required this.label,
    required this.description,
  });
  final GameRating score;
  final String label, description;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final critic = score.kind == RatingKind.pcCritic;
    return Semantics(
      label: '$description ${score.score.round()} out of 100',
      excludeSemantics: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(5),
          border: Border.all(color: scheme.outlineVariant),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
          child: Text(
            '$label ${score.score.round()}',
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: critic ? scheme.onSurface : scheme.primary,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    );
  }
}

class VaultGrid extends StatelessWidget {
  const VaultGrid({
    super.key,
    required this.games,
    required this.onOpen,
    required this.onFavorite,
    this.shrinkWrap = false,
    this.updates = const {},
    this.installations = const {},
    this.rating,
  });
  final List<VaultGame> games;
  final Map<int, SteamUpdateEvidence> updates;
  final Map<int, InstallationEvidence> installations;
  final ValueChanged<VaultGame> onOpen, onFavorite;
  final bool shrinkWrap;
  final GameRating? Function(VaultGame, RatingKind)? rating;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final wrap = shrinkWrap || !c.hasBoundedHeight;
      final count = (c.maxWidth / 205).floor().clamp(1, 8);
      final gutter = (c.maxWidth * .012).clamp(16.0, 28.0);
      final width = (c.maxWidth - (count - 1) * gutter) / count;
      return GridView.builder(
        shrinkWrap: wrap,
        // Prepare one row before it enters view, even with tall desktop covers.
        cacheExtent: wrap ? null : (width * 1.46 + 88).clamp(250.0, 550.0),
        physics: wrap ? const NeverScrollableScrollPhysics() : null,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: count,
          crossAxisSpacing: gutter,
          mainAxisSpacing: 24,
          mainAxisExtent:
              width * 1.46 + 64 * MediaQuery.textScalerOf(context).scale(1),
        ),
        itemCount: games.length,
        itemBuilder: (_, i) => GameTile(
          game: games[i],
          pcMetascore: rating?.call(games[i], RatingKind.pcCritic),
          igdbRating: rating?.call(games[i], RatingKind.community),
          notInstalled:
              games[i].isSteam &&
              installations[games[i].appId]?.status ==
                  InstallationStatus.missing,
          update: updates[games[i].appId] ?? SteamUpdateEvidence.unknown,
          onOpen: () => onOpen(games[i]),
          onFavorite: () => onFavorite(games[i]),
        ),
      );
    },
  );
}

class VaultPanel extends StatelessWidget {
  const VaultPanel({super.key, required this.child, this.padding});
  final Widget child;
  final EdgeInsetsGeometry? padding;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final width = MediaQuery.sizeOf(context).width;
    return Container(
      width: double.infinity,
      padding:
          padding ??
          EdgeInsets.all(
            width < 700
                ? 12
                : width >= 1900
                ? 26
                : 19,
          ),
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        border: Border.all(color: scheme.outlineVariant),
        borderRadius: BorderRadius.circular(13),
      ),
      child: child,
    );
  }
}

/// Read-only presentation. Never change a selection or invent a missing banner.
class BannerArt extends StatelessWidget {
  const BannerArt(this.game, {super.key});
  final VaultGame game;
  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      const ColoredBox(color: Color(0xff101927)),
      GameArtwork(
        path: game.profileArtworkPath,
        presentation: game.artwork?.heroDisplay,
        fit: game.artwork?.heroContained == true
            ? BoxFit.contain
            : BoxFit.cover,
        title: game.title,
        showFallbackTitle: false,
      ),
      const DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: [Color(0xda040c17), Color(0x7508111d), Color(0x0908111d)],
            stops: [0, .36, .78],
          ),
        ),
      ),
      const DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.bottomCenter,
            end: Alignment.topCenter,
            colors: [Color(0xce030912), Color(0x00030912)],
            stops: [0, .7],
          ),
        ),
      ),
    ],
  );
}

TextStyle cinematicTitle(BuildContext context, {bool compact = false}) =>
    TextStyle(
      fontFamily: 'Segoe UI',
      color: Colors.white,
      fontWeight: FontWeight.w800,
      height: 1.08,
      letterSpacing: compact ? -.9 : -1.8,
      fontSize: compact
          ? 32
          : (MediaQuery.sizeOf(context).width * .033).clamp(32.0, 82.0),
      shadows: const [
        Shadow(color: Colors.black54, blurRadius: 14, offset: Offset(0, 3)),
      ],
    );
