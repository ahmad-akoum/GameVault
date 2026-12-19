import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/game.dart';
import '../state/vault_controller.dart';
import 'components.dart';
import 'responsive.dart';
import 'activity_pages.dart';
import 'library_query.dart';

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
    return ListView(
      children: [
        PageHeading(
          'Home',
          'A good day for your next adventure.',
          action: OutlinedButton.icon(
            onPressed: onScan,
            icon: const Icon(Icons.add, size: 18),
            label: const Text('Add games'),
          ),
        ),
        ActivitySummary(controller: controller),
        const SizedBox(height: 24),
        AdaptiveRow(
          children: [
            _stat(
              context,
              'In your vault',
              games.length,
              () => onLibrary(null),
            ),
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
        const SizedBox(height: 32),
        if (recentlyPlayed.isNotEmpty) ...[
          const SectionTitle('Recently played'),
          VaultGrid(
            installations: controller.installations,
            updates: controller.steamUpdates,
            games: recentlyPlayed.take(4).toList(),
            onOpen: onOpen,
            onFavorite: (g) => controller.update(
              g.appId,
              (current) => current.copy(favorite: !current.favorite),
            ),
            shrinkWrap: true,
          ),
          const SizedBox(height: 28),
        ],
        if (playing.isNotEmpty) ...[
          const SectionTitle('In rotation'),
          VaultGrid(
            installations: controller.installations,
            updates: controller.steamUpdates,
            games: playing.take(4).toList(),
            onOpen: onOpen,
            onFavorite: (g) => controller.update(
              g.appId,
              (current) => current.copy(favorite: !current.favorite),
            ),
            shrinkWrap: true,
          ),
          const SizedBox(height: 32),
        ],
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
          onFavorite: (g) => controller.update(
            g.appId,
            (current) => current.copy(favorite: !current.favorite),
          ),
          shrinkWrap: true,
        ),
      ],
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
          padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 18),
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
              Text('$value', style: Theme.of(context).textTheme.headlineLarge),
              const SizedBox(height: 4),
              Text(label, style: Theme.of(context).textTheme.bodySmall),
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
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyF, control: true):
            searchFocus.requestFocus,
      },
      child: ResponsivePage(
        children: [
          PageHeading(
            widget.favorites ? 'Favorites' : 'My Library',
            '${games.length} ${games.length == 1 ? 'game' : 'games'} • Curated by you',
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
            ],
          ),
          if (ratings != null) ...[
            const SizedBox(height: 8),
            AdaptiveRow(
              breakpoint: 565,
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
                TextButton.icon(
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
              ],
            ),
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
