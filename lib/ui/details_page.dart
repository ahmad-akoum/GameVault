import 'completion_dates.dart';
import 'dart:async';
import 'package:flutter/material.dart';

import '../models/game.dart';
import '../state/vault_controller.dart';
import 'components.dart';
import 'responsive.dart';
import 'tracking_controls.dart';
import 'artwork_viewer.dart';
import 'artwork_manager.dart';
import 'activity_pages.dart';
import 'playtime_overview.dart';
import '../services/steam_installation.dart';
import '../services/steam_updates.dart';
import 'steam_update_indicator.dart';
import '../services/installed_storage.dart';
import 'game_ratings.dart';

class DetailsPage extends StatefulWidget {
  const DetailsPage({
    super.key,
    required this.controller,
    required this.id,
    required this.onBack,
  });
  final VaultController controller;
  final int id;
  final VoidCallback onBack;
  @override
  State<DetailsPage> createState() => _DetailsPageState();
}

class _DetailsPageState extends State<DetailsPage> {
  bool allSessions = false;
  bool showCandidates = false;
  late final TextEditingController query;
  late final AppLifecycleListener _lifecycle;
  Timer? _steamCheckTimer;
  void _checkSteamInstallation() {
    if (widget.controller.game(widget.id)?.isSteam == true) {
      unawaited(
        widget.controller.checkInstallation(widget.id, refreshSize: false),
      );
    }
  }

  Future<void> _manageSteam(VaultGame game, {required bool uninstall}) async {
    if (uninstall) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Uninstall ${game.title}?'),
          content: const Text(
            'Continuing sends a real uninstall request to Steam. Steam handles removal and any further confirmation. Your GameVault profile and history will stay in My Library.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Continue to Steam'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted || widget.id != game.appId) return;
    }
    await widget.controller.requestSteamInstallation(
      game.appId,
      uninstall: uninstall,
    );
  }

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _checkSteamInstallation);
    _steamCheckTimer = Timer.periodic(const Duration(seconds: 12), (_) {
      final state = WidgetsBinding.instance.lifecycleState;
      if (state == AppLifecycleState.resumed ||
          state == AppLifecycleState.inactive) {
        _checkSteamInstallation();
      }
    });
    query = TextEditingController(
      text:
          widget.controller.game(widget.id)?.hltb?.title ??
          widget.controller.game(widget.id)?.title ??
          '',
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        widget.controller.checkInstallation(widget.id);
        widget.controller.refreshPlaytime(refresh: true, automatic: true);
        if (widget.controller.platform != null) {
          widget.controller.refreshSteamUpdates();
        }
      }
    });
  }

  @override
  void didUpdateWidget(DetailsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id) {
      allSessions = false;
      showCandidates = false;
      query.text =
          widget.controller.game(widget.id)?.hltb?.title ??
          widget.controller.game(widget.id)?.title ??
          '';
      widget.controller.checkInstallation(widget.id);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          widget.controller.refreshPlaytime(refresh: true, automatic: true);
        }
      });
    }
  }

  @override
  void dispose() {
    _steamCheckTimer?.cancel();
    _lifecycle.dispose();
    query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: _profile);

  Widget _profile(BuildContext context, BoxConstraints box) {
    final c = widget.controller;
    final g = c.game(widget.id);
    final installation = c.installations[widget.id];
    final notInstalled = installation?.status == InstallationStatus.missing;
    if (g == null) {
      return Center(
        child: OutlinedButton(
          onPressed: widget.onBack,
          child: const Text('Back to library'),
        ),
      );
    }
    final scheme = Theme.of(context).colorScheme;
    final width = box.maxWidth;
    final height = profileArtworkHeight(width, box.maxHeight);
    final padding = (width * .023).clamp(12.0, 60.0);
    final gap = (box.maxHeight * .021).clamp(12.0, 28.0);
    final scale = MediaQuery.textScalerOf(context).scale(1);
    final overTitle = width >= 700 && height >= 180 && scale <= 1.35;
    final subtitle = [
      g.sourceLabel,
      'Windows',
      if (g.release != null) g.release!,
      ...g.genres,
    ].join('   •   ');
    void enlarge() => showDialog<void>(
      context: context,
      builder: (_) => ArtworkViewer(title: g.title, path: g.profileArtworkPath),
    );
    final canOverlay =
        overTitle && width >= 940 && height >= 248 && scale <= 1.15;
    final launch = Wrap(
      spacing: 12,
      runSpacing: 10,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        TrackingControls(
          section: canOverlay
              ? TrackingSection.actions
              : TrackingSection.summary,
          controller: c,
          game: g,
          onInstall: () => _manageSteam(g, uninstall: false),
        ),

        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (!g.isManual)
              OutlinedButton.icon(
                onPressed: () => c.openGameLocation(g.appId, steam: true),
                icon: const Icon(Icons.open_in_new, size: 18),
                label: Text(g.isEpic ? 'Open Epic Library' : 'Open in Steam'),
              ),
            if (!notInstalled)
              OutlinedButton.icon(
                onPressed: () => c.openGameLocation(g.appId),
                icon: const Icon(Icons.folder_open, size: 18),
                label: const Text('Open File Location'),
              ),
          ],
        ),
      ],
    );
    final hero = SizedBox(
      key: const ValueKey('profileArtwork'),
      height: height,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Tooltip(
            message: 'Enlarge artwork',
            child: InkWell(
              onTap: enlarge,
              child: Semantics(
                button: true,
                label: 'Enlarge artwork',
                child: RepaintBoundary(child: BannerArt(g)),
              ),
            ),
          ),
          Positioned(
            left: padding,
            top: 12,
            right: padding,
            child: Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      style: TextButton.styleFrom(
                        backgroundColor: const Color(0xcc06101e),
                        foregroundColor: Colors.white,
                      ),
                      onPressed: widget.onBack,
                      icon: const Icon(Icons.arrow_back, size: 17),
                      label: const Text(
                        'Back to library',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ),
                if (width >= 700)
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      backgroundColor: const Color(0xcc06101e),
                      foregroundColor: Colors.white,
                    ),
                    icon: const Icon(Icons.photo_library_outlined, size: 18),
                    label: const Text('Manage Artwork'),
                    onPressed: () => _artwork(g),
                  ),
                const SizedBox(width: 8),
                IconButton.filled(
                  tooltip: 'View full image',
                  style: IconButton.styleFrom(
                    backgroundColor: const Color(0xcc06101e),
                    foregroundColor: Colors.white,
                  ),
                  onPressed: enlarge,
                  icon: const Icon(Icons.open_in_full, size: 18),
                ),
              ],
            ),
          ),
          if (overTitle)
            Positioned(
              left: padding,
              bottom: (height * .072).clamp(12.0, 42.0),
              right: padding,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  IgnorePointer(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Tooltip(
                          message: g.title,
                          child: Text(
                            g.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: cinematicTitle(
                              context,
                              compact: height < 248 || width > height * 6,
                            ),
                          ),
                        ),
                        const SizedBox(height: 7),
                        Text(
                          subtitle,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w500,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  if (canOverlay) ...[
                    const SizedBox(height: 16),
                    OutlinedButtonTheme(
                      data: OutlinedButtonThemeData(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white,
                          backgroundColor: const Color(0x990b111b),
                          side: const BorderSide(color: Colors.white38),
                          minimumSize: const Size(0, 42),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(9),
                          ),
                        ),
                      ),
                      child: launch,
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
    Widget section(List<Widget> children) => VaultPanel(
      padding: EdgeInsets.all(gap.clamp(14.0, 24.0)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
    final metadata = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!notInstalled)
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                'Installed size: ${c.sizing.contains(g.appId) ? 'Calculating…' : storageSize(c.storage[g.appId]?.bytes)}',
              ),
              Text(
                'Drive: ${c.storage[g.appId]?.drive ?? InstalledStorage(g.installPath, null, DateTime(1970)).drive}',
              ),
              TextButton.icon(
                onPressed: c.sizing.contains(g.appId)
                    ? null
                    : () => c.refreshStorage(g.appId, force: true),
                icon: const Icon(Icons.refresh, size: 16),
                label: const Text('Refresh storage'),
              ),
            ],
          ),
        if (!notInstalled &&
            c.storage[g.appId]?.message != null &&
            c.storage[g.appId]?.message !=
                'Logical installed file size; links are excluded.')
          Text(
            c.storage[g.appId]!.message!,
            style: Theme.of(context).textTheme.bodySmall,
          ),
      ],
    );
    final utility = Wrap(
      spacing: 12,
      runSpacing: 12,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SizedBox(
          width: 185,
          child: DropdownButtonFormField<GameStatus>(
            isExpanded: true,
            key: ValueKey('${g.appId}-${g.status.name}'),
            initialValue: g.status,
            decoration: const InputDecoration(labelText: 'Personal status'),
            items: GameStatus.values
                .map((s) => DropdownMenuItem(value: s, child: Text(s.label)))
                .toList(),
            onChanged: (s) {
              if (s != null) {
                c.update(
                  g.appId,
                  (current) => current.withStatus(s, DateTime.now()),
                );
              }
            },
          ),
        ),
        OutlinedButton.icon(
          onPressed: () => editCompletionDates(context, c, g),
          icon: const Icon(Icons.event_available_outlined, size: 18),
          label: const Text('Completion dates'),
        ),
        OutlinedButton.icon(
          onPressed: () => c.update(
            g.appId,
            (current) => current.copy(favorite: !current.favorite),
          ),
          icon: Icon(
            g.favorite ? Icons.favorite : Icons.favorite_border,
            size: 18,
          ),
          label: Text(g.favorite ? 'Favorited' : 'Favorite'),
        ),
        OutlinedButton.icon(
          onPressed: !g.isSteam || c.busy.contains(g.appId)
              ? null
              : () => c.refreshMetadata(g.appId),
          icon: const Icon(Icons.sync, size: 18),
          label: const Text('Refresh artwork & metadata'),
        ),
        if (width < 700)
          OutlinedButton.icon(
            icon: const Icon(Icons.photo_library_outlined),
            label: const Text('Manage Artwork'),
            onPressed: () => _artwork(g),
          ),
      ],
    );
    final history = section([
      SectionTitle(
        'Recent sessions',
        action: c.tracker.lastPlayed(g.appId) != null
            ? Text(
                'Last played ${c.tracker.lastPlayed(g.appId)!.toLocal().toString().split('.').first}',
                style: Theme.of(context).textTheme.bodySmall,
              )
            : null,
      ),
      if (!c.tracker.sessions.any((s) => s.gameId == g.appId))
        const Text(
          'No recorded sessions yet. Keep GameVault open while playing.',
        ),
      ...c.tracker.sessions.reversed
          .where((s) => s.gameId == g.appId)
          .take(allSessions ? c.tracker.sessions.length : 2)
          .map((s) => SessionRow(session: s, showTitle: false)),
      if (c.tracker.sessions.where((s) => s.gameId == g.appId).length > 2)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: () => setState(() => allSessions = !allSessions),
            child: Text(allSessions ? 'Show less' : 'View all sessions'),
          ),
        ),
    ]);
    final studioMatch = c.completion.links[g.appId];
    final completion = section([
      AdaptiveRow(
        breakpoint: 330,
        children: [
          Expanded(
            child: Text(
              'HOW LONG TO BEAT',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.7,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
          if (c.canLookupHltb)
            TextButton.icon(
              onPressed: g.hltbState == HltbState.loading
                  ? null
                  : () => c.lookup(g.appId),
              icon: const Icon(Icons.refresh, size: 16),
              label: const Text('Refresh'),
            ),
        ],
      ),
      const SizedBox(height: 14),
      if (g.hltb != null) ...[
        AdaptiveRow(
          breakpoint: 450,
          children: [
            _time(context, 'Main Story', g.hltb!.main),
            _time(context, 'Main + Sides', g.hltb!.extras),
            _time(context, 'Completionist', g.hltb!.complete),
          ],
        ),
        const SizedBox(height: 14),
        Text(
          'Source: HowLongToBeat • ${g.hltb!.title}${g.hltbUpdated != null ? ' • Retrieved ${g.hltbUpdated!.toLocal().toString().split(' ').first}' : ''}',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 6),
        SelectableText(
          g.hltb!.url,
          style: TextStyle(fontSize: 12, color: scheme.primary),
        ),
        const SizedBox(height: 6),
        Text(
          'Community completion times, not your personal playtime or story progress.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
      if (studioMatch != null &&
          c.completionProvider.accepts(studioMatch.provider)) ...[
        const SizedBox(height: 12),
        Text(
          'Standalone completion match · ${studioMatch.title}',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        if (studioMatch.provider == 'fixture')
          Text(
            'Synthetic preview link',
            style: Theme.of(context).textTheme.bodySmall,
          ),
      ],
      if (!c.canLookupHltb)
        const Text(
          'Live lookup is unavailable. Saved estimates remain visible.',
        )
      else if (g.hltbState == HltbState.loading)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 18),
          child: AdaptiveRow(
            children: [
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: 12),
              Text(
                g.hltb == null
                    ? 'Searching HowLongToBeat…'
                    : 'Refreshing; saved information is shown above…',
              ),
            ],
          ),
        ),
      if (c.canLookupHltb &&
          g.hltbState != HltbState.matched &&
          g.hltbState != HltbState.loading)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: AdaptiveRow(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                g.hltbState == HltbState.ambiguous
                    ? Icons.rule
                    : Icons.info_outline,
                size: 20,
                color: scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  g.hltbState == HltbState.pending
                      ? 'Search for a game below or refresh its saved match.'
                      : '${(g.hltbMessage?.contains('temporarily unavailable pending') == true ? 'Search or refresh to check current availability.' : g.hltbMessage) ?? 'No completion information available.'}${g.hltb != null ? ' Previously saved information is shown above.' : ''}',
                ),
              ),
            ],
          ),
        ),
      const SizedBox(height: 18),
      if (c.canLookupHltb)
        ExpansionTile(
          initiallyExpanded:
              g.hltbState == HltbState.ambiguous ||
              g.hltbState == HltbState.noMatch,
          tilePadding: EdgeInsets.zero,
          title: const Text('Find or change the HowLongToBeat match'),
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 16, top: 8),
              child: AdaptiveRow(
                children: [
                  Expanded(
                    child: TextField(
                      controller: query,
                      onSubmitted: g.hltbState == HltbState.loading
                          ? null
                          : (text) {
                              setState(() => showCandidates = true);
                              c.lookup(g.appId, query: text);
                            },
                      decoration: const InputDecoration(
                        labelText: 'Game title on HowLongToBeat',
                        hintText: 'Try an alternate title',
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  OutlinedButton(
                    onPressed: g.hltbState == HltbState.loading
                        ? null
                        : () {
                            setState(() => showCandidates = true);
                            c.lookup(g.appId, query: query.text);
                          },
                    child: const Text('Search'),
                  ),
                ],
              ),
            ),
            if (g.candidates.isNotEmpty &&
                (showCandidates || g.candidates.isNotEmpty))
              ...g.candidates.map(
                (e) => ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(e.title),
                  subtitle: Text(
                    '${e.year != null && e.year! > 0 ? '${e.year} • ' : ''}${e.main > 0 ? '${e.main.toStringAsFixed(1)} hours main story' : 'Main story time unavailable'}',
                  ),
                  trailing: OutlinedButton(
                    onPressed: () {
                      setState(() => showCandidates = false);
                      c.selectMatch(g.appId, e);
                    },
                    child: const Text('Use this match'),
                  ),
                ),
              ),
          ],
        ),
    ]);
    final gameSettings = section([
      metadata,
      ExpansionTile(
        key: const PageStorageKey('gameSettings'),
        tilePadding: EdgeInsets.zero,
        title: const Text('Game Settings / Installation / Tracking'),
        children: [
          if (!notInstalled)
            TrackingControls(
              controller: c,
              game: g,
              section: TrackingSection.settings,
            ),
          Text(
            'Installation: ${c.installations[g.appId]?.status.label ?? InstallationStatus.unknown.label}',
          ),
          if (c.installations[g.appId] != null)
            Text(c.installations[g.appId]!.message),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (!g.isManual)
                OutlinedButton.icon(
                  onPressed: c.refreshingInstallation.contains(g.appId)
                      ? null
                      : () => c.refreshInstallation(g.appId),
                  icon: const Icon(Icons.refresh),
                  label: const Text('Refresh Installation'),
                ),
              if (!notInstalled)
                OutlinedButton(
                  onPressed: () =>
                      c.openGameLocation(g.appId, executable: true),
                  child: const Text('Open EXE Location'),
                ),
              if (g.isSteam &&
                  SteamInstallation.validAppId(g.appId) &&
                  c.installations[g.appId]?.installPath != null)
                OutlinedButton.icon(
                  onPressed:
                      c.running(g.appId) ||
                          c.pendingLaunches.containsKey(g.appId) ||
                          c.managingSteamInstallation.contains(g.appId)
                      ? null
                      : () => _manageSteam(g, uninstall: true),
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Uninstall Game'),
                ),
            ],
          ),
          if (g.isSteam) ...[
            const SizedBox(height: 16),
            const SectionTitle('Steam Integration'),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Use Steam lifetime playtime'),
              subtitle: const Text(
                'Include Steam history in this game’s lifetime estimate.',
              ),
              value: g.steamLifetimeEnabled,
              onChanged: c.storageBlocked
                  ? null
                  : (value) => c.setSteamPreferences(g.appId, lifetime: value),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Show Steam update notifications'),
              subtitle: const Text(
                'Show update badges and status. Steam still handles updates.',
              ),
              value: g.steamUpdateNotifications,
              onChanged: c.storageBlocked
                  ? null
                  : (value) => c.setSteamPreferences(
                      g.appId,
                      updateNotifications: value,
                    ),
            ),
          ],
          if (g.showsSteamUpdates && !notInstalled) ...[
            const SizedBox(height: 16),
            const SectionTitle('Game Update Center'),
            SteamUpdatePanel(
              showOpen: false,
              evidence: installation?.installPath != null
                  ? c.steamUpdates[g.appId] ?? SteamUpdateEvidence.unknown
                  : SteamUpdateEvidence.unknown,
              onOpen: () => c.openGameLocation(g.appId, steam: true),
              onRefresh: () => c.refreshSteamUpdates(),
            ),
          ],
        ],
      ),
    ]);
    final scoreMatch = c.scores.links[g.appId];
    final ratings = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GameRatings(game: g, controller: c.ratings, expanded: true),
        if (c.scoresProvider != null && scoreMatch != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'Game Scores match · ${scoreMatch.title}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
      ],
    );
    final playtime = PlaytimeOverview(controller: c, game: g);
    Widget group(List<Widget> panels) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: gap,
      children: panels,
    );
    // Keep playtime near the top even when history is expanded. Reserve
    // three columns for windows that can fit all three without squeezing text.
    final usable = (width - padding * 2) / scale.clamp(1.0, 1.5);
    final Widget panels;
    if (usable >= 1650) {
      panels = Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: gap,
        children: [
          Expanded(flex: 12, child: group([ratings, history])),
          Expanded(flex: 10, child: group([playtime, gameSettings])),
          Expanded(flex: 10, child: completion),
        ],
      );
    } else if (usable >= 880) {
      panels = Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: gap,
        children: [
          Expanded(flex: 14, child: group([ratings, history])),
          Expanded(flex: 11, child: group([playtime, gameSettings])),
        ],
      );
    } else {
      panels = group([playtime, ratings, history, gameSettings]);
    }
    return ListView(
      children: [
        hero,
        Padding(
          padding: EdgeInsets.fromLTRB(padding, gap, padding, 32),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!overTitle) ...[
                Text(
                  g.title,
                  style: Theme.of(context).textTheme.headlineMedium,
                ),
                Text(
                  subtitle,
                  style: TextStyle(color: scheme.onSurfaceVariant),
                ),
                const SizedBox(height: 12),
              ],
              if (canOverlay)
                TrackingControls(
                  section: TrackingSection.notice,
                  controller: c,
                  game: g,
                ),
              if (!canOverlay) ...[
                Align(alignment: Alignment.centerLeft, child: launch),
                SizedBox(height: gap),
              ],
              utility,
              SizedBox(height: gap),
              panels,
              if (usable < 1650) ...[SizedBox(height: gap), completion],
              SizedBox(height: gap),
              section([
                SectionTitle('${g.sourceLabel} installation'),
                if (g.isSteam) _metadata(context, 'Steam AppID', '${g.appId}'),
                if (g.developer != null)
                  _metadata(context, 'Developer', g.developer!),
                if (g.publisher != null)
                  _metadata(context, 'Publisher', g.publisher!),
                _metadata(context, 'Library folder', g.libraryPath),
                _metadata(
                  context,
                  'Installation folder',
                  c.installations[g.appId]?.installPath ?? g.installPath,
                ),
                if (g.metadataMessage != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      g.metadataMessage!,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                const SizedBox(height: 28),
                const Divider(),
                const SizedBox(height: 20),
                AdaptiveRow(
                  children: [
                    Expanded(
                      child: Text(
                        'Remove this entry from your personal library.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                    TextButton.icon(
                      style: TextButton.styleFrom(
                        foregroundColor: scheme.error,
                      ),
                      onPressed: () => _remove(g),
                      icon: const Icon(Icons.delete_outline, size: 18),
                      label: const Text('Remove from GameVault'),
                    ),
                  ],
                ),
              ]),
            ],
          ),
        ),
      ],
    );
  }

  void _artwork(VaultGame game) => showDialog<void>(
    context: context,
    builder: (_) =>
        ArtworkManager(controller: widget.controller, id: game.appId),
  );

  Widget _time(BuildContext context, String label, double hours) => Expanded(
    child: Container(
      padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
      decoration: BoxDecoration(
        border: Border(
          left: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 8),
          RichText(
            text: TextSpan(
              style: Theme.of(context).textTheme.headlineMedium,
              children: [
                TextSpan(
                  text: hours > 0
                      ? hours.toStringAsFixed(hours % 1 == 0 ? 0 : 1)
                      : '—',
                ),
                if (hours > 0)
                  TextSpan(
                    text: ' hrs',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
  Widget _metadata(BuildContext context, String label, String value) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: AdaptiveRow(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 155,
          child: Text(label, style: Theme.of(context).textTheme.bodySmall),
        ),
        Expanded(
          child: SelectableText(
            value,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ),
      ],
    ),
  );
  Future<void> _remove(VaultGame g) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove from GameVault?'),
        content: Text(
          'Remove ${g.title} and its personal status from your vault?\n\nThe Steam game and its files will remain installed.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove entry'),
          ),
        ],
      ),
    );
    if (yes == true) {
      await widget.controller.remove(g.appId);
      if (mounted && widget.controller.game(g.appId) == null) {
        widget.onBack();
      }
    }
  }
}

/// Fit the actual content viewport, excluding the navigation and any notices.
/// Portrait-shaped windows cap banner depth independently of available height.
double profileArtworkHeight(double width, double height) {
  final aspectLimit = (width * .29).clamp(
    (width * .48).clamp(140.0, 225.0),
    600.0,
  );
  return (height * .405).clamp(140.0, aspectLimit);
}
