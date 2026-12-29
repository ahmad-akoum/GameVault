import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/game.dart';
import '../state/vault_controller.dart';
import 'components.dart';
import 'responsive.dart';
import 'activity_pages.dart';
import 'library_query.dart';
import 'steam_update_indicator.dart';
import '../services/steam_installation.dart';

class HomePage extends StatelessWidget {
  const HomePage({
    super.key,
    required this.controller,
    required this.onOpen,
    required this.onScan,
    required this.onLibrary,
  });
  final VaultController controller;
  final ValueChanged<VaultGame> onOpen;
  final VoidCallback onScan;
  final ValueChanged<GameStatus?> onLibrary;
  @override
  Widget build(BuildContext context) {
    final games = controller.games;
    if (games.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const PageHeading('Home', 'Your games. Your pace.'),
          Expanded(child: EmptyLibrary(onScan: onScan)),
        ],
      );
    }
    final playing = games.where((g) => g.status == GameStatus.playing).toList();
    final recent = [...games]..sort((a, b) => b.addedAt.compareTo(a.addedAt));
    final recentlyPlayed =
        games
            .where((g) => controller.tracker.lastPlayed(g.appId) != null)
            .toList()
          ..sort(
            (a, b) => compareLastPlayed(a, b, controller.tracker.lastPlayed),
          );
    final width = MediaQuery.sizeOf(context).width;
    final wide =
        width >= 1200 && MediaQuery.textScalerOf(context).scale(1) <= 1.2;
    final gap = width >= 1900 ? 24.0 : 16.0;
    final counts = VaultPanel(
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 6),
      child: AdaptiveRow(
        breakpoint: 480,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _stat(context, 'In your vault', games.length, () => onLibrary(null)),
          _stat(
            context,
            'Playing',
            playing.length,
            () => onLibrary(GameStatus.playing),
          ),
          _stat(
            context,
            'Play later',
            games.where((g) => g.status == GameStatus.backlog).length,
            () => onLibrary(GameStatus.backlog),
          ),
          _stat(
            context,
            'Finished',
            games
                .where(
                  (g) =>
                      g.status == GameStatus.completed ||
                      g.status == GameStatus.completionist,
                )
                .length,
            () => onLibrary(GameStatus.completed),
          ),
        ],
      ),
    );
    final added = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionTitle(
          'Recently added',
          action: TextButton(
            onPressed: () => onLibrary(null),
            child: const Text('View library →'),
          ),
        ),
        VaultGrid(
          installations: controller.installations,
          updates: controller.steamUpdates,
          games: recent.take(8).toList(),
          onOpen: onOpen,
          onFavorite: _favorite,
          shrinkWrap: true,
        ),
      ],
    );
    final rotation = VaultPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionTitle('In rotation'),
          for (final g in playing.take(4)) _entry(g),
        ],
      ),
    );
    final summary = ActivitySummary(controller: controller);
    return ListView(
      children: [
        PageHeading(
          'Home',
          '',
          action: OutlinedButton.icon(
            onPressed: onScan,
            icon: const Icon(Icons.add, size: 18),
            label: const Text('Add games'),
          ),
        ),
        if (recentlyPlayed.isNotEmpty) ...[
          _spotlight(context, recentlyPlayed.take(4).toList()),
          SizedBox(height: gap),
        ],
        if (wide)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 11, child: summary),
              SizedBox(width: gap),
              Expanded(flex: 10, child: counts),
            ],
          )
        else ...[
          summary,
          SizedBox(height: gap),
          counts,
        ],
        SizedBox(height: gap),
        if (wide && playing.isNotEmpty)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 2, child: added),
              SizedBox(width: gap),
              Expanded(child: rotation),
            ],
          )
        else ...[
          added,
          if (playing.isNotEmpty) ...[SizedBox(height: gap), rotation],
        ],
      ],
    );
  }

  void _favorite(VaultGame game) => controller.update(
    game.appId,
    (current) => current.copy(favorite: !current.favorite),
  );

  Widget _status(VaultGame g) {
    final update = controller.steamUpdates[g.appId];
    return Wrap(
      spacing: 10,
      runSpacing: 3,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          [
            g.status.label,
            if ((g.hltb?.main ?? 0) > 0) '${g.hltb!.main.round()}h main',
          ].join('   ·   '),
        ),
        if (g.isSteam &&
            controller.installations[g.appId]?.status ==
                InstallationStatus.missing)
          const Text('Not Installed')
        else if (g.showsSteamUpdates && update != null && update.badge != null)
          SteamUpdateBadge(evidence: update),
      ],
    );
  }

  Widget _heart(VaultGame g) => IconButton(
    tooltip: g.favorite ? 'Remove favorite' : 'Add favorite',
    onPressed: () => _favorite(g),
    icon: Icon(g.favorite ? Icons.favorite : Icons.favorite_border, size: 19),
  );

  Widget _entry(VaultGame g) => Builder(
    builder: (context) {
      final theme = Theme.of(context);
      final w = (MediaQuery.sizeOf(context).width * .033).clamp(45.0, 78.0);
      return InkWell(
        onTap: () => onOpen(g),
        borderRadius: BorderRadius.circular(9),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Row(
            children: [
              SizedBox(
                width: w,
                height: w * 1.24,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: GameArtwork(
                    path: g.coverPath,
                    title: g.title,
                    presentation: g.artwork?.coverDisplay,
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      g.title,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontSize: w > 60 ? 19 : 16,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 6),
                    DefaultTextStyle(
                      style: theme.textTheme.bodySmall!,
                      child: _status(g),
                    ),
                  ],
                ),
              ),
              _heart(g),
            ],
          ),
        ),
      );
    },
  );

  Widget _spotlight(BuildContext context, List<VaultGame> recent) {
    final g = recent.first;
    final width = MediaQuery.sizeOf(context).width;
    final two = width >= 1024 && recent.length > 1;
    final hero = Stack(
      children: [
        Positioned.fill(child: BannerArt(g)),

        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => onOpen(g),
          child: Container(
            width: double.infinity,
            constraints: BoxConstraints(
              minHeight: (width * .19).clamp(270.0, 510.0),
            ),
            padding: EdgeInsets.all((width * .018).clamp(18.0, 46.0)),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.history_rounded,
                      color: Colors.white,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'Recently played',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          letterSpacing: .6,
                        ),
                      ),
                    ),
                    IconTheme(
                      data: const IconThemeData(color: Colors.white),
                      child: _heart(g),
                    ),
                  ],
                ),
                const SizedBox(height: 32),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      g.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: cinematicTitle(context),
                    ),
                    const SizedBox(height: 9),
                    DefaultTextStyle(
                      style: const TextStyle(
                        fontFamily: 'Segoe UI',
                        color: Colors.white,
                        fontSize: 15,
                      ),
                      child: _status(g),
                    ),
                    const SizedBox(height: 18),
                    FilledButton.icon(
                      onPressed: () => onOpen(g),
                      iconAlignment: IconAlignment.end,
                      icon: const Icon(Icons.arrow_forward, size: 18),
                      label: const Text('View profile'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
    final queue = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 19, vertical: 6),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [for (final game in recent.skip(1)) _entry(game)],
      ),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: ColoredBox(
        color: Theme.of(context).colorScheme.surfaceContainer,
        child: two
            ? IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(flex: 2, child: hero),
                    Expanded(child: queue),
                  ],
                ),
              )
            : Column(children: [hero, if (recent.length > 1) queue]),
      ),
    );
  }

  Widget _stat(
    BuildContext context,
    String label,
    int value,
    VoidCallback onTap,
  ) => Expanded(
    child: Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 12),
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(
                color: Theme.of(context).colorScheme.outlineVariant,
              ),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 8),
              Text('$value', style: Theme.of(context).textTheme.headlineMedium),
            ],
          ),
        ),
      ),
    ),
  );
}

class LibraryPage extends StatefulWidget {
  const LibraryPage({
    super.key,
    required this.controller,
    required this.onOpen,
    required this.onScan,
    this.favorites = false,
    this.initialStatus,
  });
  final VaultController controller;
  final ValueChanged<VaultGame> onOpen;
  final VoidCallback onScan;
  final bool favorites;
  final GameStatus? initialStatus;
  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  String search = '';
  LibrarySort sort = LibrarySort.recentlyAdded;
  bool needsUpdate = false;
  GameStatus? status;
  bool favoriteOnly = false;
  LibraryRatingFilter ratingFilter = LibraryRatingFilter.all;
  final searchFocus = FocusNode();
  @override
  void initState() {
    super.initState();
    status = widget.initialStatus;
  }

  @override
  void dispose() {
    searchFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ratings = widget.controller.ratings;
    final games = queryLibrary(
      widget.controller.games,
      search: search,
      status: status,
      needsUpdate: needsUpdate,
      favorites: widget.favorites || favoriteOnly,
      sort: sort,
      updates: widget.controller.steamUpdates,
      lastPlayed: widget.controller.tracker.lastPlayed,
      rating: (game, kind) => ratings?.rating(game, kind)?.score,
      ratingFilter: ratingFilter,
    );
    final ratingTools = ratings == null
        ? null
        : AdaptiveRow(
            breakpoint: 500,
            children: [
              SizedBox(
                width: 190,
                child: DropdownButtonFormField<LibraryRatingFilter>(
                  key: const ValueKey('libraryRatingFilter'),
                  initialValue: ratingFilter,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Rating availability',
                  ),
                  onChanged: (value) => setState(() => ratingFilter = value!),
                  items: [
                    for (final option in LibraryRatingFilter.values)
                      DropdownMenuItem(
                        value: option,
                        child: Text(option.label),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: TextButton.icon(
                  key: const ValueKey('refreshLibraryRatings'),
                  onPressed:
                      ratings.refreshingLibrary ||
                          ratings.refreshingGame ||
                          !ratings.configured
                      ? null
                      : () => ratings.refreshLibrary(
                          widget.controller.games,
                          force: true,
                        ),
                  icon: ratings.refreshingLibrary
                      ? const SizedBox.square(
                          dimension: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh, size: 16),
                  label: Text(
                    ratings.refreshingLibrary
                        ? 'Refreshing ratings… ${ratings.libraryCompleted}/${ratings.libraryTotal} games'
                        : 'Refresh all game ratings',
                  ),
                ),
              ),
            ],
          );
    final inline =
        MediaQuery.sizeOf(context).width >= 1260 &&
        MediaQuery.textScalerOf(context).scale(1) <= 1.15;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyF, control: true):
            searchFocus.requestFocus,
      },
      child: ResponsivePage(
        children: [
          PageHeading(
            widget.favorites ? 'Favorites' : 'My Library',
            '${games.length} ${games.length == 1 ? 'game' : 'games'}',
            action: OutlinedButton.icon(
              onPressed: widget.onScan,
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Add games'),
            ),
          ),
          AdaptiveRow(
            breakpoint: 700,
            children: [
              Expanded(
                child: TextField(
                  focusNode: searchFocus,
                  onChanged: (v) => setState(() => search = v),
                  decoration: const InputDecoration(
                    hintText: 'Search your games',
                    prefixIcon: Icon(Icons.search, size: 20),
                    suffixText: 'Ctrl + F',
                  ),
                ),
              ),
              const SizedBox(width: 12),
              SizedBox(
                width: 165,
                child: DropdownButtonFormField<String>(
                  key: const ValueKey('libraryStatus'),
                  initialValue: needsUpdate
                      ? 'needsUpdate'
                      : status?.name ?? 'all',
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Status'),
                  items: [
                    const DropdownMenuItem(
                      value: 'all',
                      child: Text('All games'),
                    ),
                    const DropdownMenuItem(
                      value: 'needsUpdate',
                      child: Text('Needs Update'),
                    ),
                    ...GameStatus.values.map(
                      (s) =>
                          DropdownMenuItem(value: s.name, child: Text(s.label)),
                    ),
                  ],
                  onChanged: (v) => setState(() {
                    needsUpdate = v == 'needsUpdate';
                    status = GameStatus.values
                        .where((s) => s.name == v)
                        .firstOrNull;
                  }),
                ),
              ),
              const SizedBox(width: 12),
              SizedBox(
                width: 242,
                child: DropdownButtonFormField<LibrarySort>(
                  key: const ValueKey('librarySort'),
                  initialValue: sort,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Sort by'),
                  items: LibrarySort.values
                      .map(
                        (s) => DropdownMenuItem(
                          value: s,
                          child: Text(s.label, maxLines: 2),
                        ),
                      )
                      .toList(),
                  onChanged: (v) => setState(() => sort = v!),
                ),
              ),
              if (!widget.favorites) ...[
                const SizedBox(width: 8),
                IconButton(
                  tooltip: 'Favorites only',
                  isSelected: favoriteOnly,
                  selectedIcon: const Icon(Icons.favorite),
                  onPressed: () => setState(() => favoriteOnly = !favoriteOnly),
                  icon: const Icon(Icons.favorite_border),
                ),
              ],
              if (inline && ratingTools != null) ...[
                const SizedBox(width: 12),
                SizedBox(width: 510, child: ratingTools),
              ],
            ],
          ),
          if (ratings != null) ...[
            if (!inline) ...[const SizedBox(height: 8), ratingTools!],
            if (ratings.librarySummary case final summary?)
              Padding(
                padding: const EdgeInsets.only(top: 5),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    summary.message(),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ),
          ],
          const SizedBox(height: 24),
          Expanded(
            child: games.isEmpty
                ? EmptyLibrary(
                    onScan: widget.onScan,
                    filtered:
                        search.isNotEmpty ||
                        status != null ||
                        needsUpdate ||
                        favoriteOnly ||
                        ratingFilter != LibraryRatingFilter.all,
                    favorites: widget.favorites,
                  )
                : VaultGrid(
                    installations: widget.controller.installations,
                    updates: widget.controller.steamUpdates,
                    games: games,
                    rating: widget.favorites ? null : ratings?.rating,
                    onOpen: widget.onOpen,
                    onFavorite: (g) => widget.controller.update(
                      g.appId,
                      (current) => current.copy(favorite: !current.favorite),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
