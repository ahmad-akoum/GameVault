import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:window_manager/window_manager.dart';
import 'models/game.dart';
import 'services/local_store.dart';
import 'services/steam_scanner.dart';
import 'services/metadata_provider.dart';
import 'services/hltb_provider.dart';
import 'services/hltb_completion.dart';
import 'services/completion_fixture.dart';
import 'services/completion_provider.dart';
import 'services/windows_games.dart';
import 'services/epic_scanner.dart';
import 'services/installed_storage.dart';
import 'services/windows_startup.dart';
import 'services/steam_local_playtime.dart';
import 'services/steam_playtime_service.dart';
import 'services/steam_playtime_store.dart';
import 'state/vault_controller.dart';
import 'state/ratings_controller.dart';
import 'services/rating_providers.dart';
import 'services/research_rating_credentials.dart';
import 'ui/theme.dart';
import 'ui/app_version.dart';
import 'services/vault_backup.dart';
import 'state/data_management_controller.dart';
import 'ui/vault_shell.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  const preview = bool.fromEnvironment('GAMEVAULT_COMPLETION_PREVIEW');
  const standaloneHltb = bool.fromEnvironment('GAMEVAULT_HLTB_STANDALONE');
  const scoresPreview =
      standaloneHltb || bool.fromEnvironment('GAMEVAULT_SCORES_PREVIEW');
  const personal = bool.fromEnvironment('GAMEVAULT_PERSONAL');
  const isolated = preview || scoresPreview;
  const candidate = isolated || bool.fromEnvironment('GAMEVAULT_CANDIDATE');
  final override = Platform.environment['GAMEVAULT_DATA_DIR'];
  if (isolated &&
      (override == null ||
          override.isEmpty ||
          !await isCompletionPreviewVault(
            Directory(override),
            scores: scoresPreview,
          ))) {
    stderr.writeln(
      'Launch this candidate through its isolated preview launcher.',
    );
    exitCode = 2;
    exit(2);
  }
  await windowManager.ensureInitialized();
  await windowManager.setPreventClose(true);
  const options = WindowOptions(
    size: Size(1280, 840),
    minimumSize: Size(360, 620),
    center: true,
    title: standaloneHltb
        ? 'GameVault Personal • PlayStation Metascores'
        : scoresPreview
        ? 'GameVault Personal Candidate 7'
        : 'GameVault',
    titleBarStyle: TitleBarStyle.hidden,
    backgroundColor: Color(0xff17191d),
  );
  await windowManager.waitUntilReadyToShow(options, () async {
    await windowManager.show();
    await windowManager.focus();
  });
  // Portable local-first storage. Development/test artifacts remain inside the
  // new project; a shipped release keeps data next to its executable.
  const dataOverride = String.fromEnvironment('GAMEVAULT_DATA_DIR');
  final dataPath = Platform.environment['GAMEVAULT_DATA_DIR'] ?? dataOverride;
  final directory = Directory(
    dataPath.isNotEmpty
        ? dataPath
        : p.join(p.dirname(Platform.resolvedExecutable), 'vault_data'),
  );
  final store = LocalStore(directory);
  final research =
      !preview &&
      (personal ||
          scoresPreview ||
          candidate &&
              dataPath.isNotEmpty &&
              Platform.environment['GAMEVAULT_RATINGS_RESEARCH'] == '1');
  final credentials = await loadResearchRatingCredentials(research: research);
  final ratingApi = research ? RatingApi(http.Client(), credentials) : null;
  final scoresProvider = ratingApi != null && (personal || scoresPreview)
      ? PersonalScoresProvider(ratingApi)
      : null;
  final cacheDays = int.tryParse(
    Platform.environment['GAMEVAULT_RATING_CACHE_DAYS'] ?? '',
  );
  final websiteHltb = personal || standaloneHltb ? WebsiteHltbProvider() : null;
  final controller = VaultController(
    store: store,
    dataManagement: DataManagementController(
      VaultBackup(
        store,
        appVersion: await AppVersionLabel.readInstalledVersion() ?? 'unknown',
      ),
      defaultLocation: DataManagementController.defaultFor(
        directory,
        isolated: candidate || dataPath.isNotEmpty,
      ),
    ),
    scanner: SteamScanner(installationRoots: isolated ? () async => [] : null),
    completionProvider: (standaloneHltb || personal)
        ? HltbCompletionProvider(
            websiteHltb!,
            searchArtwork: scoresProvider?.searchArtwork,
          )
        : completionProviderFor(
            candidate: candidate,
            preview: preview,
            isolatedVault: preview,
            fixture: preview ? FixtureCompletionProvider(store.artwork) : null,
          ),
    scoresProvider: scoresProvider,
    metadata: SteamMetadataProvider(store.artwork),
    hltb:
        websiteHltb ??
        (isolated ? PreviewProfileHltb() : const SavedProfileHltb()),
    platform: isolated ? null : WindowsGames(),
    epicScanner: isolated ? null : EpicScanner(),
    storageService: InstalledStorageService(
      File(p.join(store.directory.path, 'storage_cache.json')),
    ),
    startup: WindowsStartup(),
    ratings: ratingApi != null
        ? RatingsController(
            directory,
            ratingApi.providers,
            retention: Duration(days: (cacheDays ?? 30).clamp(1, 90)),
          )
        : null,
    steamPlaytime: isolated
        ? null
        : SteamPlaytimeService(
            SteamLocalPlaytimeProvider(),
            SteamPlaytimeStore(directory),
          ),
  );
  final initialization = controller.initialize();
  runApp(
    GameVaultApp(
      controller: controller,
      initialization: initialization,
      showStandaloneCompletion: personal || isolated,
    ),
  );
  await initialization;
}

class GameVaultApp extends StatefulWidget {
  const GameVaultApp({
    super.key,
    required this.controller,
    this.manageWindow = true,
    this.initialization,
    this.showStandaloneCompletion = false,
  });
  final VaultController controller;
  final bool manageWindow;
  final Future<void>? initialization;
  final bool showStandaloneCompletion;
  @override
  State<GameVaultApp> createState() => _GameVaultAppState();
}

class _GameVaultAppState extends State<GameVaultApp> with WindowListener {
  static const _tray = MethodChannel('gamevault/tray');
  Future<void>? _exit;
  bool _handlingClose = false;
  String? _exitSaveError;
  @override
  void initState() {
    super.initState();
    if (widget.manageWindow) {
      windowManager.addListener(this);
      unawaited(windowManager.setPreventClose(true));
      _tray.setMethodCallHandler((call) async {
        if (call.method == 'exit') await _exitGameVault();
      });
    }
  }

  @override
  void dispose() {
    if (widget.manageWindow) {
      windowManager.removeListener(this);
      _tray.setMethodCallHandler(null);
    }
    super.dispose();
  }

  @override
  Future<void> onWindowClose() async {
    if (_handlingClose || _exit != null) return;
    _handlingClose = true;
    try {
      await widget.initialization;
      if (_exit != null) return;
      if (_exitSaveError == null &&
          !widget.controller.storageBlocked &&
          widget.controller.settings.closeToTray) {
        try {
          if (await _tray.invokeMethod<bool>('hide') == true) return;
        } on PlatformException {
          // If the tray is unavailable, take the normal exit path.
        } on MissingPluginException {
          // A runner without tray support still closes safely.
        }
      }
      await _exitGameVault();
    } finally {
      _handlingClose = false;
    }
  }

  Future<void> _exitGameVault() => _exit ??= _shutdown();

  Future<void> _shutdown() async {
    await widget.initialization;
    try {
      await widget.controller.shutdown();
    } on StorageFailure catch (e) {
      if (mounted) setState(() => _exitSaveError = e.message);
      try {
        await windowManager.show();
        await windowManager.focus();
      } finally {
        _exit = null;
      }
      return;
    }
    await windowManager.destroy();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final settings = widget.controller.settings;
      return MaterialApp(
        title: 'GameVault',
        debugShowCheckedModeBanner: false,
        theme: vaultTheme(
          Brightness.light,
          settings.accent,
          background: settings.background,
          surface: settings.surface,
        ),
        darkTheme: vaultTheme(
          Brightness.dark,
          settings.accent,
          background: settings.background,
          surface: settings.surface,
        ),
        themeMode: switch (settings.theme) {
          AppearanceMode.dark => ThemeMode.dark,
          AppearanceMode.light => ThemeMode.light,
          AppearanceMode.system => ThemeMode.system,
        },
        home: Builder(
          builder: (context) {
            final windowActions = widget.manageWindow
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'Minimize',
                        onPressed: windowManager.minimize,
                        icon: const Icon(Icons.remove, size: 16),
                      ),
                      IconButton(
                        tooltip: 'Maximize or restore',
                        onPressed: () async {
                          if (await windowManager.isMaximized()) {
                            await windowManager.unmaximize();
                          } else {
                            await windowManager.maximize();
                          }
                        },
                        icon: const Icon(Icons.crop_square, size: 15),
                      ),
                      IconButton(
                        tooltip: 'Close GameVault',
                        onPressed: windowManager.close,
                        icon: const Icon(Icons.close, size: 17),
                      ),
                    ],
                  )
                : null;
            final ready =
                widget.controller.initialized &&
                widget.controller.fatalError == null &&
                _exitSaveError == null;
            if (ready || windowActions == null) {
              return VaultShell(
                controller: widget.controller,
                windowActions: windowActions,
                showStandaloneCompletion: widget.showStandaloneCompletion,
              );
            }
            return Column(
              children: [
                Material(
                  child: Row(
                    children: [
                      Expanded(
                        child: DragToMoveArea(child: SizedBox(height: 38)),
                      ),
                      windowActions,
                    ],
                  ),
                ),
                Expanded(
                  child: _exitSaveError == null
                      ? VaultShell(
                          controller: widget.controller,
                          showStandaloneCompletion:
                              widget.showStandaloneCompletion,
                        )
                      : Material(
                          child: Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Text(
                                    'Could not save the final session',
                                  ),
                                  Text(_exitSaveError!),
                                  const Text(
                                    'Tracking has stopped. Check available disk space and vault access, then retry saving and exiting.',
                                  ),
                                  const SizedBox(height: 16),
                                  FilledButton(
                                    onPressed: _exitGameVault,
                                    child: const Text('Retry Save and Exit'),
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
      );
    },
  );
}
