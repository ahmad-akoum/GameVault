import 'dart:async';
import 'desktop_navigation.dart';

import 'package:flutter/material.dart';
import '../models/game.dart';
import '../state/vault_controller.dart';

import 'library_pages.dart';
import 'detected_page.dart';
import 'details_page.dart';
import 'settings_page.dart';
import 'statistics_page.dart';
import 'collections_page.dart';
import 'theme.dart';
import 'storage_overview_page.dart';
import 'completion_page.dart';

class VaultShell extends StatefulWidget {
  const VaultShell({
    super.key,
    required this.controller,
    this.windowActions,
    this.showStandaloneCompletion = true,
  });
  final Widget? windowActions;
  final VaultController controller;
  final bool showStandaloneCompletion;
  @override
  State<VaultShell> createState() => _VaultShellState();
}

class _VaultShellState extends State<VaultShell> {
  final scaffoldKey = GlobalKey<ScaffoldState>();
  int page = 0;
  int? detail;
  GameStatus? initialStatus;
  int libraryKey = 0;
  final _hltbSession = CatalogPageSession();
  final _scoresSession = CatalogPageSession();
  final _catalogDiscovery = CatalogDiscovery();
  late final AppLifecycleListener _lifecycle;
  Timer? _badgeDebounce;

  bool get _showingCards => detail == null && const {0, 1, 2, 6}.contains(page);

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _scheduleBadgeRefresh);
  }

  @override
  void dispose() {
    _badgeDebounce?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  void _scheduleBadgeRefresh() {
    _badgeDebounce?.cancel();
    if (!_showingCards) return;
    _badgeDebounce = Timer(const Duration(milliseconds: 350), () {
      if (mounted && _showingCards) {
        unawaited(widget.controller.refreshInstallationBadges());
      }
    });
  }

  void _navigate(int value) {
    setState(() {
      page = value;
      detail = null;
      initialStatus = null;
    });
    _scheduleBadgeRefresh();
  }

  void _library([GameStatus? status]) {
    setState(() {
      page = 1;
      detail = null;
      initialStatus = status;
      libraryKey++;
    });
    _scheduleBadgeRefresh();
  }

  void _open(VaultGame g) => setState(() => detail = g.appId);
  void _scan() {
    _navigate(4);
    widget.controller.scan();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final scheme = Theme.of(context).colorScheme;
    if (!c.initialized) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (c.fatalError != null) {
      return Scaffold(
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.storage_outlined, size: 45),
                const SizedBox(height: 20),
                Text(
                  'Unable to open GameVault',
                  style: Theme.of(context).textTheme.headlineMedium,
                ),
                const SizedBox(height: 16),
                Text(c.fatalError!, textAlign: TextAlign.center),
                const SizedBox(height: 18),
                SelectableText(c.store.directory.path),
              ],
            ),
          ),
        ),
      );
    }
    final width = MediaQuery.sizeOf(context).width;
    final effective =
        width / MediaQuery.textScalerOf(context).scale(1).clamp(1, 2);
    final narrow = effective < 700;
    final inset = (width * .023).clamp(12.0, 60.0);
    final discovery =
        c.completionProvider.requiresSubmit && c.scoresProvider != null
        ? _catalogDiscovery
        : null;
    final content = detail != null
        ? DetailsPage(
            key: ValueKey(detail),
            controller: c,
            id: detail!,
            onBack: () {
              setState(() => detail = null);
              _scheduleBadgeRefresh();
            },
          )
        : switch (page) {
            0 => HomePage(
              controller: c,
              onOpen: _open,
              onScan: _scan,
              onLibrary: _library,
            ),
            1 => LibraryPage(
              key: ValueKey('library-$libraryKey'),
              controller: c,
              onOpen: _open,
              onScan: _scan,
              initialStatus: initialStatus,
            ),
            2 => LibraryPage(
              key: const ValueKey('favorites'),
              controller: c,
              onOpen: _open,
              onScan: _scan,
              favorites: true,
            ),
            5 => StatisticsPage(controller: c, onOpen: _open),
            6 => CollectionsPage(controller: c, onOpen: _open),
            8 => StorageOverviewPage(controller: c, onOpen: _open),
            9 when widget.showStandaloneCompletion => CompletionPage(
              key: const ValueKey(9),
              controller: c,
              session: _hltbSession,
              discovery: discovery,
            ),
            10 when c.scoresProvider != null => CompletionPage(
              controller: c,
              forScores: true,
              key: const ValueKey(10),
              session: _scoresSession,
              discovery: discovery,
            ),
            3 => SettingsPage(controller: c, onScan: _scan),
            _ => DetectedPage(
              controller: c,
              onSettings: () => _navigate(3),
              onLibrary: () => _library(),
            ),
          };
    final nav = DesktopNavigation(
      page: page,
      width: effective,
      collapsed: c.settings.sidebarCollapsed,
      personalScores: c.scoresProvider != null,
      standaloneCompletion: widget.showStandaloneCompletion,
      actions: widget.windowActions,
      onMenu: () => scaffoldKey.currentState?.openDrawer(),
      onToggle: () => c.setSettings(
        c.settings.copy(sidebarCollapsed: !c.settings.sidebarCollapsed),
      ),
      onSelect: _select,
    );
    return Scaffold(
      key: scaffoldKey,
      drawer: narrow ? Drawer(child: nav.drawer(context)) : null,
      body: Column(
        children: [
          nav,
          if (c.trackingError != null)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              color: scheme.secondaryContainer,
              child: Text(c.trackingError!),
            ),
          if (c.error != null || c.installationNotice != null)
            Container(
              color: c.error == null
                  ? scheme.secondaryContainer
                  : scheme.errorContainer,
              padding: const EdgeInsets.fromLTRB(20, 8, 8, 8),
              child: Row(
                children: [
                  Icon(
                    Icons.info_outline,
                    size: 18,
                    color: c.error == null
                        ? scheme.onSecondaryContainer
                        : scheme.onErrorContainer,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      c.error ?? c.installationNotice!,
                      style: TextStyle(
                        color: c.error == null
                            ? scheme.onSecondaryContainer
                            : scheme.onErrorContainer,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Dismiss',
                    onPressed: c.dismissError,
                    icon: const Icon(Icons.close, size: 18),
                  ),
                ],
              ),
            ),
          Expanded(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: vaultBackdrop(Theme.of(context), c.settings.gradient),
              ),
              child: Padding(
                padding: detail != null
                    ? EdgeInsets.zero
                    : EdgeInsets.fromLTRB(
                        inset,
                        narrow ? 8 : (width * .016).clamp(18.0, 42.0),
                        inset,
                        16,
                      ),
                child: content,
              ),
            ),
          ),
          if (c.importing && page != 4)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: scheme.outlineVariant)),
              ),
              child: Row(
                children: [
                  const SizedBox(
                    width: 13,
                    height: 13,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      c.activity,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  void _select(int value) {
    scaffoldKey.currentState?.closeDrawer();
    if (value == 7) {
      importExecutable(context, widget.controller);
    } else if (value == 4 && widget.controller.detected.isEmpty) {
      _scan();
    } else {
      _navigate(value);
    }
  }
}
