import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import '../models/game.dart';
import '../models/completion.dart';
import '../services/completion_provider.dart';
import '../models/playtime_reconciliation.dart';
import '../models/artwork_presentation.dart';
import '../services/local_store.dart';
import '../services/steam_scanner.dart';
import '../services/steam_installation.dart';
import '../services/steam_updates.dart';
import '../services/hltb_provider.dart';
import '../services/metadata_provider.dart';
import '../services/windows_games.dart';
import '../services/session_tracker.dart';
import '../services/epic_scanner.dart';
import '../services/installed_storage.dart';
import '../services/windows_startup.dart';
import '../services/steam_playtime_service.dart';
import 'playtime_overview_controller.dart';
import 'ratings_controller.dart';
import 'data_management_controller.dart';
import '../services/vault_backup.dart';

class VaultController extends ChangeNotifier {
  VaultController({
    required this.store,
    required this.scanner,
    required this.metadata,
    required this.hltb,
    this.platform,
    this.epicScanner,
    this.storageService,
    this.startup,
    this.ratings,
    this.dataManagement,
    this.scoresProvider,
    this.completionProvider = const UnavailableCompletionProvider(),
    SteamPlaytimeService? steamPlaytime,
  }) : playtime = steamPlaytime == null
           ? null
           : PlaytimeOverviewController(steamPlaytime) {
    playtime?.addListener(_playtimeChanged);
    ratings?.addListener(_playtimeChanged);
  }
  final PlaytimeOverviewController? playtime;
  final RatingsController? ratings;
  final DataManagementController? dataManagement;
  String? restoreNotice;
  Timer? _playtimeMonitor;
  void _playtimeChanged() {
    if (!_closing) notifyListeners();
  }

  Iterable<int> get steamAppIds =>
      games.where((g) => g.usesSteamLifetime).map((g) => g.appId);
  Future<void> refreshPlaytime({
    bool refresh = false,
    bool automatic = false,
  }) async {
    if (!_closing && !storageBlocked) {
      await playtime?.load(steamAppIds, refresh: refresh, automatic: automatic);
    }
  }

  /// Lifetime views only. Never used by SessionTracker or dated Activity data.
  CombinedPlaytimeResult? playtimeEstimate(VaultGame game) => game.isSteam
      ? playtime?.estimate(
          game.appId,
          tracker.sessions,
          includeSteam: game.usesSteamLifetime,
        )
      : null;

  bool usesLifetimeEstimate(VaultGame game) =>
      settings.activityAdjusted &&
      playtimeEstimate(game)?.combinedSeconds != null;

  int lifetimePlayed(int id) {
    final item = game(id);
    return (settings.activityAdjusted && item != null
            ? playtimeEstimate(item)?.combinedSeconds
            : null) ??
        played(id);
  }

  bool get hasCombinedPlaytime => games.any(usesLifetimeEstimate);

  Future<void> setSteamPreferences(
    int id, {
    bool? lifetime,
    bool? updateNotifications,
  }) async {
    if (_closing || game(id)?.isSteam != true) return;
    await update(
      id,
      (g) => g.copy(
        steamLifetimeEnabled: lifetime,
        steamUpdateNotifications: updateNotifications,
      ),
    );
    if (lifetime == true && game(id)?.usesSteamLifetime == true) {
      unawaited(refreshPlaytime(refresh: true, automatic: true));
    }
  }

  final LocalStore store;
  final CompletionProvider completionProvider;
  final CompletionProvider? scoresProvider;
  CompletionLibrary scores = const CompletionLibrary();
  CompletionLibrary completion = const CompletionLibrary();
  final SteamScanner scanner;
  final GameMetadataProvider metadata;
  final HltbProvider hltb;
  bool get canLookupHltb => hltb is! SavedProfileHltb;
  final GamePlatform? platform;
  final EpicScanner? epicScanner;
  final InstalledStorageService? storageService;
  final WindowsStartup? startup;
  bool startupRegistered = false, startupChanging = false;
  Future<void>? _startupJob;
  String? startupMessage;
  final Map<int, InstalledStorage> storage = {};
  final Set<int> sizing = {};

  Future<void> refreshStartup() async {
    if (startup?.allowed != true) return;
    try {
      final command = await startup!.read();
      startupRegistered = startup!.registeredHere(command);
      startupMessage = command != null && !startupRegistered
          ? 'The startup path differs from this installation. Toggle on to update it.'
          : null;
    } catch (_) {
      startupMessage = 'Windows startup registration could not be read.';
    }
    if (!_closing) notifyListeners();
  }

  Future<void> setStartup(bool enabled) {
    if (_closing || storageBlocked) return Future.value();
    return _startupJob ??= _setStartup(
      enabled,
    ).whenComplete(() => _startupJob = null);
  }

  Future<void> _setStartup(bool enabled) async {
    if (startup?.allowed != true || startupChanging) return;
    startupChanging = true;
    notifyListeners();
    try {
      final previous = await startup!.read();
      await startup!.setEnabled(enabled);
      var saved = false;
      await _mutate(() async {
        saved = await _commit(games, settings.copy(startupEnabled: enabled));
      });
      if (!saved) await startup!.restore(previous);
      await refreshStartup();
    } catch (_) {
      startupMessage =
          'Startup preference could not be changed. Check the installed path and Windows permissions.';
    } finally {
      startupChanging = false;
      if (!_closing) notifyListeners();
    }
  }

  Future<InstallationEvidence> _inspect(VaultGame g) => g.isEpic
      ? epicScanner?.inspect(g) ??
            Future.value(
              const InstallationEvidence(
                InstallationStatus.unknown,
                'Epic discovery is unavailable.',
              ),
            )
      : SteamInstallation(scanner).inspect(g, settings.paths);

  Future<String> _directoryFor(VaultGame g) async {
    if (!g.isEpic) {
      return SteamInstallation(scanner).directoryFor(g, settings.paths);
    }
    final evidence = await _inspect(g);
    if (evidence.installPath == null) {
      throw const FileSystemException('Epic installation is unavailable.');
    }
    return evidence.installPath!;
  }

  Future<void> refreshStorage(int id, {bool force = false}) async {
    final g = game(id);
    if (g == null || storageService == null || !sizing.add(id) || _closing) {
      return;
    }
    notifyListeners();
    try {
      final path = await _directoryFor(g);
      final value = await storageService!.inspect(path, refresh: force);
      if (!_closing &&
          game(id) != null &&
          installations[id]?.status != InstallationStatus.missing) {
        storage[id] = value;
      }
    } catch (_) {
      if (!_closing && game(id) != null) {
        storage[id] = InstalledStorage(
          g.installPath,
          null,
          DateTime.now(),
          message:
              'Installation could not be verified. Refresh its location first.',
        );
      }
    } finally {
      sizing.remove(id);
      if (!_closing) notifyListeners();
    }
  }

  Future<InstalledStorage> overviewStorage(
    VaultGame game, {
    required bool refresh,
  }) async {
    final service = storageService;
    if (service == null || _closing || storageBlocked) {
      return InstalledStorage(
        '',
        null,
        DateTime.now(),
        message: 'Storage is unavailable.',
      );
    }
    try {
      final evidence = game.isSteam ? await _inspect(game) : null;
      if (evidence?.status == InstallationStatus.missing) {
        return InstalledStorage('', null, service.now(), notInstalled: true);
      }
      final path = evidence == null
          ? await _directoryFor(game)
          : evidence.installPath;
      if (_closing || path == null || !await Directory(path).exists()) {
        throw const FileSystemException('Installation is unavailable');
      }
      final value = refresh
          ? await service.inspect(path, refresh: true)
          : await service.cached(path);
      return value ??
          InstalledStorage(
            path,
            null,
            service.now(),
            message: 'Not measured yet.',
          );
    } catch (_) {
      return InstalledStorage(
        '',
        null,
        service.now(),
        message: 'Installation could not be verified.',
      );
    }
  }

  final SessionTracker tracker = SessionTracker();
  final Stopwatch _clock = Stopwatch();
  Timer? _monitor;
  Timer? _updateMonitor;
  Future<void>? _updatePoll;
  late final SteamUpdateService updateService = SteamUpdateService(
    scanner,
    steamStarted: WindowsGames.steamStarted,
  );
  Map<int, SteamUpdateEvidence> steamUpdates = {};

  Future<void> refreshSteamUpdates() {
    if (_closing || storageBlocked) return Future.value();
    return _updatePoll ??= _refreshSteamUpdates().whenComplete(
      () => _updatePoll = null,
    );
  }

  Future<void> _refreshSteamUpdates() async {
    Map<int, SteamUpdateEvidence> next;
    try {
      next = await updateService.refresh(
        List.of(games),
        List.of(settings.paths),
      );
    } catch (_) {
      next = {
        for (final g in games.where((g) => g.isSteam))
          g.appId: SteamUpdateEvidence.unknown,
      };
    }
    if (_closing) return;
    next.removeWhere((id, _) => game(id) == null);
    final changed =
        steamUpdates.length != next.length ||
        next.entries.any(
          (e) => steamUpdates[e.key]?.signature != e.value.signature,
        );
    steamUpdates = next;
    if (changed) notifyListeners();
  }

  Future<void>? _poll;
  bool _closing = false;
  int _lastCheckpoint = 0;
  String? trackingError;
  final Map<int, int> pendingLaunches = {};
  int played(int id) => tracker.total(id, active: settings.activityAdjusted);
  bool running(int id) => tracker.current(id) != null;
  List<VaultGame> games = [];
  VaultSettings settings = const VaultSettings();
  List<SteamGame> detected = [];
  List<String> scanWarnings = [];
  List<String> scannedPaths = [];
  bool scanning = false, importing = false, initialized = false;
  bool storageBlocked = false;
  String? error, fatalError;
  String? installationNotice;
  String activity = '';
  final Set<int> busy = {};
  final Map<int, InstallationEvidence> installations = {};
  final Set<int> refreshingInstallation = {};
  final Set<int> managingSteamInstallation = {};
  final Set<int> _checkingInstallation = {};

  Future<void> checkInstallation(int id, {bool refreshSize = true}) async {
    final g = game(id);
    if (g == null ||
        _closing ||
        refreshingInstallation.contains(id) ||
        !_checkingInstallation.add(id)) {
      return;
    }
    try {
      final evidence = await _inspect(g);
      if (_closing || game(id) == null || refreshingInstallation.contains(id)) {
        return;
      }
      final previous = installations[id]?.status;
      final recovered =
          previous == InstallationStatus.missing ||
          previous == InstallationStatus.unknown;
      installations[id] = evidence;
      if (previous != evidence.status) installationNotice = null;
      if (evidence.status == InstallationStatus.missing) storage.remove(id);
      notifyListeners();
      if (evidence.status == InstallationStatus.needsRefresh && g.isSteam) {
        await refreshInstallation(id, feedback: false);
      } else if ((evidence.installPath != null || g.isManual) &&
          (refreshSize || recovered)) {
        unawaited(refreshStorage(id, force: recovered));
      }
    } catch (_) {
      if (!_closing &&
          game(id) != null &&
          !refreshingInstallation.contains(id)) {
        installations[id] = const InstallationEvidence(
          InstallationStatus.unknown,
          'Steam installation could not be verified.',
        );
        notifyListeners();
      }
    } finally {
      _checkingInstallation.remove(id);
    }
  }

  Future<bool> requestSteamInstallation(
    int id, {
    required bool uninstall,
  }) async {
    final g = game(id);
    if (_closing ||
        storageBlocked ||
        g == null ||
        !g.isSteam ||
        !SteamInstallation.validAppId(id) ||
        !managingSteamInstallation.add(id)) {
      return false;
    }
    try {
      notifyListeners();
      final evidence = await _inspect(g);
      if (_closing || game(id) != g) return false;
      installations[id] = evidence;
      final verified = uninstall
          ? evidence.installPath != null
          : evidence.status == InstallationStatus.missing;
      if (!verified) {
        error =
            'Steam installation state could not be verified for this action. Refresh Installation and try again.';
        return false;
      }
      if (uninstall) {
        if (running(id) || pendingLaunches.containsKey(id)) {
          error = 'Close the game before asking Steam to uninstall it.';
          return false;
        }
        final monitor = platform;
        if (monitor == null) {
          error = 'Game process verification is unavailable.';
          return false;
        }
        final verifiedGame = [
          g.copy(installPath: evidence.installPath, clearExecutable: true),
        ];
        final observed = await (monitor is WindowsGames
            ? monitor.sample(verifiedGame, includeBackground: true)
            : monitor.sample(verifiedGame));
        if (observed.games.any(
              (item) => item.id == id && item.processes.isNotEmpty,
            ) ||
            running(id) ||
            pendingLaunches.containsKey(id)) {
          error = 'Close the game before asking Steam to uninstall it.';
          return false;
        }
      }
      if (_closing || game(id) != g) return false;
      await WindowsGames.requestSteamInstallation(id, uninstall: uninstall);
      return true;
    } catch (_) {
      if (!_closing) {
        error =
            'Could not verify the game process or open Steam. Check that Steam is available, then try again.';
      }
      return false;
    } finally {
      managingSteamInstallation.remove(id);
      if (!_closing) notifyListeners();
    }
  }

  Future<void> refreshInstallation(int id, {bool feedback = true}) async {
    final original = game(id);
    if (original == null || _closing || !refreshingInstallation.add(id)) return;
    notifyListeners();
    try {
      final evidence = await _inspect(original);
      if (_closing || game(id) == null) return;
      installations[id] = evidence;
      if (evidence.status == InstallationStatus.missing) storage.remove(id);
      if (evidence.installPath != null) {
        String? relocatedExecutable;
        final oldExecutable = original.executablePath;
        if (oldExecutable != null &&
            !await File(oldExecutable).exists() &&
            p.isWithin(original.installPath, oldExecutable)) {
          final candidate = p.join(
            evidence.installPath!,
            p.relative(oldExecutable, from: original.installPath),
          );
          if (await File(candidate).exists()) relocatedExecutable = candidate;
        }
        await update(id, (current) {
          // Retain valid overrides, including executables outside the game root.
          // Repair a missing override only at the identical relative game path.
          return current.copy(
            installPath: evidence.installPath,
            libraryPath: evidence.libraryPath,
            executablePath: current.executablePath == oldExecutable
                ? relocatedExecutable
                : null,
          );
        });
        if (game(id)?.installPath != evidence.installPath) return;
        installations[id] = InstallationEvidence(
          InstallationStatus.installed,
          evidence.message,
          installPath: evidence.installPath,
          libraryPath: evidence.libraryPath,
          buildId: evidence.buildId,
          updated: evidence.updated,
        );
      }
      if (feedback && evidence.status == InstallationStatus.missing) {
        error = null;
        installationNotice = 'Installation status confirmed: Not Installed.';
      } else if (feedback) {
        installationNotice = evidence.installPath != null
            ? 'Installation status confirmed: Installed.'
            : null;
        error = evidence.installPath != null ? null : evidence.message;
        final selected = game(id)?.executablePath;
        if (selected != null && !await File(selected).exists()) {
          const hint =
              'The selected tracking executable is unavailable. Choose its current location or use automatic detection.';
          if (installationNotice != null) {
            installationNotice = '$installationNotice $hint';
          } else {
            error = '${error ?? ''} $hint';
          }
        }
      }
      if (evidence.status != InstallationStatus.missing) {
        unawaited(refreshStorage(id, force: true));
      }
    } catch (_) {
      if (feedback) {
        installationNotice = null;
        error =
            'Installation could not be verified. Check that the library drive is connected.';
      }
    } finally {
      refreshingInstallation.remove(id);
      if (platform != null && !_closing) unawaited(refreshSteamUpdates());
      notifyListeners();
    }
  }

  Future<void> openGameLocation(
    int id, {
    bool executable = false,
    bool steam = false,
  }) async {
    final g = game(id);
    if (g == null) return;
    try {
      if (steam) {
        if (g.isSteam) {
          await WindowsGames.openSteam(g.appId);
        } else if (g.isEpic) {
          await WindowsGames.openEpicLibrary();
        }
      } else if (executable &&
          g.executablePath != null &&
          await File(g.executablePath!).exists()) {
        await WindowsGames.openLocation(g.executablePath!, select: true);
      } else {
        final directory = await _directoryFor(g);
        await WindowsGames.openLocation(directory);
      }
    } catch (_) {
      error =
          'The location could not be opened. Refresh the installation or choose an available executable.';
      notifyListeners();
    }
  }

  Future<void> _lookupTail = Future.value();
  VaultGame? game(int id) => games.where((g) => g.appId == id).firstOrNull;
  Future<void> initialize() async {
    try {
      await store.acquireLock();
      restoreNotice = await dataManagement?.restore.applyOnStartup();
      final snapshot = await store.load();
      games = snapshot.games;
      settings = snapshot.settings;
      completion = snapshot.completion;
      scores = snapshot.scores;
      tracker.load(snapshot.sessions);
      if (snapshot.recovered) {
        error = 'Your library was recovered from its previous saved version.';
      }
    } on DataManagementFailure catch (e) {
      fatalError = e.message;
      storageBlocked = true;
    } on StorageFailure catch (e) {
      fatalError = e.message;
      storageBlocked = true;
    } catch (e) {
      stderr.writeln(e);
      fatalError =
          'GameVault could not open its local data folder. Check permissions.';
      storageBlocked = true;
    }
    initialized = true;
    final gameRatings = ratings;
    if (!storageBlocked && gameRatings != null) {
      unawaited(gameRatings.load());
      unawaited(gameRatings.refreshLibrary(games));
    }
    if (!storageBlocked && playtime != null) {
      unawaited(refreshPlaytime(refresh: true, automatic: true));
      _playtimeMonitor = Timer.periodic(
        const Duration(seconds: 60),
        (_) => refreshPlaytime(refresh: true, automatic: true),
      );
    }
    if (!storageBlocked) {
      unawaited(refreshStartup());
      final data = dataManagement;
      if (data != null) unawaited(_initializeManagement(data));
    }
    if (!storageBlocked && platform != null) {
      if (platform is WindowsGames) unawaited(refreshInstallationBadges());
      _clock.start();
      _monitor = Timer.periodic(const Duration(seconds: 2), (_) => pollGames());
      unawaited(refreshSteamUpdates());
      _updateMonitor = Timer.periodic(
        const Duration(seconds: 30),
        (_) => refreshSteamUpdates(),
      );
    }
    notifyListeners();
  }

  Future<void> _initializeManagement(DataManagementController data) async {
    try {
      await data.initialize((stage, kind, owner) async {
        BackupPreview? snapshot;
        await _mutate(() async {
          if (_closing || storageBlocked) {
            throw const DataManagementFailure(
              'GameVault is closing or its data is unavailable.',
            );
          }
          await store.save(
            games,
            settings,
            sessions: tracker.toJson(),
            completion: completion,
            scores: scores,
          );
          snapshot = await data.backup.capture(stage, kind, owner);
        });
        return snapshot!;
      });
    } catch (_) {
      data.failed = true;
      data.message =
          'Backup settings could not be opened. Your vault remains available.';
    }
    if (!_closing) notifyListeners();
  }

  Future<void>? _badgeRefresh;

  Future<void> refreshInstallationBadges() {
    if (_closing ||
        storageBlocked ||
        platform == null ||
        !games.any((g) => g.isSteam)) {
      return Future.value();
    }
    return _badgeRefresh ??= _refreshInstallationBadges().whenComplete(
      () => _badgeRefresh = null,
    );
  }

  Future<void> _refreshInstallationBadges() async {
    final service = SteamInstallation.batch(scanner);
    final paths = List.of(settings.paths);
    List<String>? roots;
    try {
      roots = await scanner.installationRoots();
    } catch (_) {
      // Fall back to unknown rather than leaving stale absence badges visible.
    }
    var changed = false;
    for (final g in games.where((g) => g.isSteam).toList()) {
      if (_closing || !listEquals(settings.paths, paths)) break;
      final id = g.appId;
      bool checking() =>
          _checkingInstallation.contains(id) ||
          refreshingInstallation.contains(id) ||
          managingSteamInstallation.contains(id) ||
          pendingLaunches.containsKey(id);
      if (checking()) continue;
      final previous = installations[id];
      var evidence = const InstallationEvidence(
        InstallationStatus.unknown,
        'Steam installation could not be verified.',
      );
      try {
        if (roots != null) {
          evidence = await service.inspect(
            g,
            paths,
            discoveredSteamRoots: roots,
          );
        }
      } catch (_) {
        // Individual unreadable evidence should not abort the other games.
      }
      if (_closing || !listEquals(settings.paths, paths)) break;
      if (game(id) != g || checking() || installations[id] != previous) {
        continue;
      }
      installations[id] = evidence;
      if (evidence.status == InstallationStatus.missing) storage.remove(id);
      changed |= previous?.status != evidence.status;
    }
    if (changed && !_closing) notifyListeners();
  }

  Future<bool> _commit(
    List<VaultGame> next,
    VaultSettings nextSettings, {
    CompletionLibrary? nextCompletion,
    CompletionLibrary? nextScores,
  }) async {
    if (storageBlocked) {
      return false;
    }
    try {
      await store.save(
        next,
        nextSettings,
        sessions: tracker.toJson(),
        completion: nextCompletion ?? completion,
        scores: nextScores ?? scores,
      );
      completion = nextCompletion ?? completion;
      scores = nextScores ?? scores;
      _sessionSavePending = false;
      final gameRatings = ratings;
      if (!_closing && gameRatings != null && next.length > games.length) {
        final existing = games.map((game) => game.appId).toSet();
        for (final added in next.where(
          (game) => !existing.contains(game.appId),
        )) {
          unawaited(gameRatings.refresh(added));
        }
      }
      games = next;
      settings = nextSettings;
      notifyListeners();
      return true;
    } on StorageFailure catch (e) {
      error = e.message;
      notifyListeners();
      return false;
    }
  }

  Future<void> setSettings(VaultSettings value) => _mutate(() async {
    await _commit(games, value);
  });
  // Serialize all mutations; background enrichments read the latest state only
  // after entering this queue, so favorite/status edits cannot be overwritten.
  Future<void> _mutationTail = Future.value();
  Future<void> _mutate(Future<void> Function() action) {
    final result = _mutationTail.then((_) => action());
    _mutationTail = result.catchError((Object e) {
      stderr.writeln(e);
    });
    return result;
  }

  Future<void> update(int id, VaultGame Function(VaultGame) change) =>
      _mutate(() async {
        if (game(id) == null) {
          return;
        }
        await _commit(
          games.map((g) => g.appId == id ? change(g) : g).toList(),
          settings,
        );
      });
  Future<void> remove(int id) => _mutate(() async {
    await _commit(
      games.where((g) => g.appId != id).toList(),
      settings,
      nextCompletion: completion.withoutGame(id),
      nextScores: scores.withoutGame(id),
    );
  });
  Future<void> scan() async {
    if (scanning) {
      return;
    }
    scanning = true;
    error = null;
    detected = [];
    scanWarnings = [];
    scannedPaths = [];
    notifyListeners();
    try {
      try {
        final result = await scanner.scan(settings.paths);
        detected = result.games;
        scanWarnings = result.warnings;
        scannedPaths = result.paths;
      } on ScanFailure catch (e) {
        scanWarnings.add(e.message);
      }
      final epic = await epicScanner?.scan();
      if (epic != null) {
        scanWarnings.addAll(epic.warnings);
        var lowest = [
          ...games.map((g) => g.appId),
          ...tracker.sessions.map((s) => s.gameId),
        ].fold<int>(0, (a, b) => a < b ? a : b);
        for (final item in epic.games) {
          final existing = games
              .where((g) => g.isEpic && g.epic?.key == item.identity.key)
              .firstOrNull;
          detected.add(
            SteamGame(
              appId: existing?.appId ?? --lowest,
              name: item.title,
              installPath: item.path,
              libraryPath: p.dirname(item.path),
              source: GameSource.epic,
              epic: item.identity,
            ),
          );
        }
        detected.sort(
          (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
        );
      }
    } on ScanFailure catch (e) {
      error = e.message;
    } catch (e) {
      stderr.writeln(e);
      error =
          'The Steam libraries could not be scanned. Check that the drives are available.';
    }
    scanning = false;
    notifyListeners();
  }

  Future<void> importGames(Set<int> ids) async {
    if (importing) {
      return;
    }
    importing = true;
    notifyListeners();
    final chosen = detected
        .where((d) => ids.contains(d.appId) && game(d.appId) == null)
        .toList();
    await _mutate(() async {
      await _commit([
        ...games,
        ...chosen.where((d) => game(d.appId) == null).map(VaultGame.fromSteam),
      ], settings);
    });
    for (final d in chosen) {
      if (game(d.appId) == null) {
        continue;
      }
      busy.add(d.appId);
      activity = 'Fetching information for ${d.name}';
      notifyListeners();
      try {
        final enriched = await metadata.enrich(game(d.appId)!);
        await update(
          d.appId,
          (current) => current.copy(
            title: enriched.title,
            coverPath: current.artwork?.coverChosen == true
                ? current.coverPath
                : current.coverPath ?? enriched.coverPath,
            heroPath: current.artwork?.heroChosen == true
                ? current.heroPath
                : current.heroPath ?? enriched.heroPath,
            release: enriched.release,
            developer: enriched.developer,
            publisher: enriched.publisher,
            genres: enriched.genres,
            metadataMessage: enriched.metadataMessage,
          ),
        );
        await lookup(d.appId);
      } catch (e) {
        stderr.writeln('Import enrichment: $e');
      }
      busy.remove(d.appId);
      notifyListeners();
    }
    importing = false;
    activity = '';
    if (platform != null && !_closing) unawaited(refreshSteamUpdates());
    notifyListeners();
  }

  Future<void> refreshMetadata(int id) async {
    if (busy.contains(id) || game(id) == null) {
      return;
    }
    busy.add(id);
    notifyListeners();
    try {
      final e = await metadata.enrich(game(id)!);
      await update(
        id,
        (g) => g.copy(
          title: e.title,
          coverPath: g.artwork?.coverChosen == true
              ? g.coverPath
              : g.coverPath ?? e.coverPath,
          heroPath: g.artwork?.heroChosen == true
              ? g.heroPath
              : g.heroPath ?? e.heroPath,
          release: e.release,
          developer: e.developer,
          publisher: e.publisher,
          genres: e.genres,
          metadataMessage: e.metadataMessage,
        ),
      );
    } finally {
      busy.remove(id);
      notifyListeners();
    }
  }

  Future<bool> applyArtwork(
    int id, {
    required bool cover,
    required String? path,
    required bool contained,
    ArtworkPresentation? presentation,
    List<String> choices = const [],
  }) async {
    var saved = false;
    await _mutate(() async {
      final g = game(id);
      if (g == null || _closing) return;
      final old =
          g.artwork ??
          ArtworkPreferences(
            originalCover: g.coverPath,
            originalHero: g.profileArtworkPath,
          );
      final preferences = ArtworkPreferences(
        coverChosen: cover || old.coverChosen,
        heroChosen: !cover || old.heroChosen,
        originalCover: old.originalCover,
        originalHero: old.originalHero,
        covers: cover
            ? {...old.covers, ...choices, ?path}.toList()
            : old.covers,
        heroes: cover
            ? old.heroes
            : {...old.heroes, ...choices, ?path}.toList(),
        coverContained: cover
            ? (presentation?.mode == ArtworkFit.contain ||
                  presentation == null && contained)
            : old.coverContained,
        heroContained: cover
            ? old.heroContained
            : (presentation?.mode == ArtworkFit.contain ||
                  presentation == null && contained),
        coverLayout: cover
            ? presentation ??
                  ArtworkPresentation(
                    mode: contained ? ArtworkFit.contain : ArtworkFit.crop,
                  )
            : old.coverLayout,
        heroLayout: cover
            ? old.heroLayout
            : presentation ??
                  ArtworkPresentation(
                    mode: contained ? ArtworkFit.contain : ArtworkFit.crop,
                  ),
      );
      final changed = g.copy(
        artwork: preferences,
        coverPath: cover ? path : null,
        heroPath: cover ? null : path,
        clearCover: cover && path == null,
        clearHero: !cover && path == null,
      );
      saved = await _commit(
        games.map((item) => item.appId == id ? changed : item).toList(),
        settings,
      );
    });
    return saved;
  }

  Future<void> launch(int id) async {
    final g = game(id);
    if (g == null ||
        running(id) ||
        pendingLaunches.containsKey(id) ||
        managingSteamInstallation.contains(id) ||
        (g.isSteam &&
            installations[id]?.status == InstallationStatus.missing)) {
      return;
    }
    if (platform == null) {
      error = 'Game launching is available on Windows.';
      notifyListeners();
      return;
    }
    pendingLaunches[id] = _clock.elapsed.inSeconds + 120;
    notifyListeners();
    try {
      if (g.isSteam) {
        final evidence = await _inspect(g);
        installations[id] = evidence;
        if (evidence.status == InstallationStatus.needsRefresh) {
          await refreshInstallation(id, feedback: false);
        }
        if (installations[id]?.status != InstallationStatus.installed) {
          throw const FileSystemException('Steam installation unavailable');
        }
      } else if (g.isEpic) {
        await refreshInstallation(id, feedback: false);
        if (installations[id]?.installPath == null) {
          throw const FileSystemException('Epic installation unavailable');
        }
      }
      if (_closing || game(id) == null) {
        pendingLaunches.remove(id);
        return;
      }
      await platform!.launch(game(id)!);
      if (!settings.trackingEnabled) {
        pendingLaunches.remove(id);
        notifyListeners();
        return;
      }
      await pollGames();
    } catch (_) {
      pendingLaunches.remove(id);
      error =
          'Could not launch ${g.title}. Check its installation, executable and launcher availability.';
      notifyListeners();
    }
  }

  Future<void> pollGames() {
    if (_closing || storageBlocked || platform == null) return Future.value();
    return _poll ??= _sampleGames().whenComplete(() => _poll = null);
  }

  Future<void> _sampleGames() async {
    try {
      final sample = settings.trackingEnabled
          ? await platform!.sample(List.of(games))
          : WindowsSample([], 0);
      await _mutate(() async {
        if (_closing) return;
        final hadError = trackingError != null;
        final pendingBefore = pendingLaunches.length;
        final before = tracker.sessions.length;
        final openBefore = tracker.sessions.where((s) => s.open).length;
        tracker.sample(
          now: DateTime.now(),
          monotonicSeconds: _clock.elapsed.inSeconds,
          games: sample.games.where((g) => game(g.id) != null).toList(),
          idleSeconds: sample.idleSeconds,
          idleThreshold: settings.idleThreshold,
          focusGrace: settings.focusGrace,
        );
        trackingError = null;
        for (final id in pendingLaunches.keys.toList()) {
          if (running(id)) {
            pendingLaunches.remove(id);
          } else if (_clock.elapsed.inSeconds >= pendingLaunches[id]!) {
            pendingLaunches.remove(id);
            error =
                'No game process was confirmed. If it is running, choose its exact tracking executable on the detail page.';
          }
        }
        final elapsed = _clock.elapsed.inSeconds;
        _sessionSavePending |=
            before != tracker.sessions.length ||
            openBefore != tracker.sessions.where((s) => s.open).length ||
            (tracker.sessions.any((s) => s.open) &&
                elapsed - _lastCheckpoint >= 15);
        if (_sessionSavePending) {
          if (await _commit(games, settings)) _lastCheckpoint = elapsed;
        }
        if (hadError ||
            pendingBefore != pendingLaunches.length ||
            before != tracker.sessions.length ||
            openBefore > 0 ||
            tracker.sessions.any((s) => s.open)) {
          notifyListeners();
        }
      });
    } catch (_) {
      await _mutate(() async {
        _sessionSavePending |= tracker.sessions.any((s) => s.open);
        tracker.closeAll('Monitoring unavailable');
        trackingError =
            'Game monitoring is unavailable. Unobserved time is not counted.';
        if (_sessionSavePending && !_closing) {
          await _commit(games, settings);
        }
        notifyListeners();
      });
    }
  }

  Future<void> addManual(String title, String executable) => _mutate(() async {
    final path = p.normalize(executable);
    if (title.trim().isEmpty ||
        !p.isAbsolute(path) ||
        !path.toLowerCase().endsWith('.exe') ||
        !await File(path).exists()) {
      error = 'Choose an existing .exe file and enter a game name.';
      notifyListeners();
      return;
    }
    if (games.any(
      (g) => g.executablePath?.toLowerCase() == path.toLowerCase(),
    )) {
      error = 'This executable is already in your library.';
      notifyListeners();
      return;
    }
    // Removed games may still have history. Never reuse their identity.
    final lowest = [
      ...games.map((g) => g.appId),
      ...tracker.sessions.map((s) => s.gameId),
      ...detected.map((g) => g.appId),
    ].fold<int>(0, (id, candidate) => candidate < id ? candidate : id);
    await _commit([
      ...games,
      VaultGame(
        appId: lowest - 1,
        title: title.trim(),
        installPath: p.dirname(path),
        libraryPath: p.dirname(path),
        executablePath: path,
      ),
    ], settings);
  });

  Future<void> saveCollection(String name, {String? previous}) => _mutate(
    () async {
      final clean = name.trim();
      if (clean.isEmpty ||
          clean.length > 60 ||
          settings.collections.any(
            (c) => c != previous && c.toLowerCase() == clean.toLowerCase(),
          )) {
        error = 'Use a unique collection name between 1 and 60 characters.';
        notifyListeners();
        return;
      }
      final names = [...settings.collections.where((n) => n != previous), clean]
        ..sort();
      final next = games
          .map(
            (g) => g.copy(
              collections: g.collections
                  .map((n) => n == previous ? clean : n)
                  .toList(),
            ),
          )
          .toList();
      await _commit(next, settings.copy(collections: names));
    },
  );
  Future<void> updateCollectionMembership(
    String name,
    Map<int, bool> changes,
  ) => _mutate(() async {
    if (changes.isEmpty || !settings.collections.contains(name)) return;
    await _commit([
      for (final game in games)
        if (changes[game.appId] case final selected?)
          game.copy(
            collections: selected
                ? {...game.collections, name}.toList()
                : game.collections.where((value) => value != name).toList(),
          )
        else
          game,
    ], settings);
  });

  Future<void> deleteCollection(String name) => _mutate(() async {
    await _commit(
      games
          .map(
            (g) => g.copy(
              collections: g.collections.where((n) => n != name).toList(),
            ),
          )
          .toList(),
      settings.copy(
        collections: settings.collections.where((n) => n != name).toList(),
      ),
    );
  });

  Future<void> lookup(int id, {String? query}) {
    if (!canLookupHltb) return Future<void>.value();
    final result = _lookupTail.then((_) => _lookup(id, query));
    _lookupTail = result.catchError((Object e) {
      stderr.writeln(e);
    });
    return result;
  }

  Future<void> _lookup(int id, String? query) async {
    if (game(id) == null) {
      return;
    }
    await update(id, (g) => g.copy(hltbState: HltbState.loading));
    final original = game(id);
    if (original == null) {
      return;
    }
    try {
      final results = HltbMatcher.rank(
        original.title,
        await hltb.search(query ?? original.hltb?.title ?? original.title),
      );
      final savedMatch = query == null && original.hltb != null
          ? results.where((e) => e.id == original.hltb!.id).firstOrNull
          : null;
      final match =
          savedMatch ??
          (query == null && original.hltb != null
              ? null
              : HltbMatcher.confidentMatch(original.title, id, results));
      await update(
        id,
        (g) => g.copy(
          hltbState: match != null
              ? HltbState.matched
              : results.isEmpty
              ? HltbState.noMatch
              : HltbState.ambiguous,
          hltb: match,
          candidates: results,
          hltbUpdated: match != null ? DateTime.now() : null,
          hltbMessage: match != null
              ? 'Matched to ${match.title}'
              : results.isEmpty
              ? 'No matching game found. Try a shorter or alternate title.'
              : 'Choose the correct game below.',
        ),
      );
    } on HltbFailure catch (e) {
      await update(
        id,
        (g) => g.copy(hltbState: e.state, hltbMessage: e.message),
      );
    } catch (e) {
      stderr.writeln(e);
      await update(
        id,
        (g) => g.copy(
          hltbState: HltbState.unavailable,
          hltbMessage: 'HowLongToBeat is unavailable. Try again later.',
        ),
      );
    }
  }

  Future<void> selectMatch(int id, HltbEntry entry) => update(
    id,
    (g) => g.copy(
      hltb: entry,
      hltbState: HltbState.matched,
      candidates: [],
      hltbUpdated: DateTime.now(),
      hltbMessage: 'Selected ${entry.title}',
    ),
  );
  Future<bool> toggleCompletionBookmark(
    CompletionReference reference, {
    bool forScores = false,
  }) async {
    if (_closing) return false;
    var saved = false;
    await _mutate(() async {
      if (_closing) return;
      final collection = forScores ? scores : completion;
      final provider = forScores ? scoresProvider : completionProvider;
      if (provider == null ||
          !collection.saved.containsKey(reference.key) &&
              (!provider.canSaveIdentity ||
                  !provider.accepts(reference.provider))) {
        return;
      }
      final changed = collection.bookmark(reference);
      saved = await _commit(
        games,
        settings,
        nextCompletion: forScores ? null : changed,
        nextScores: forScores ? changed : null,
      );
    });
    return saved;
  }

  Future<bool> linkCompletion(
    int id,
    CompletionReference reference, {
    required VaultGame reviewed,
    required CompletionId? reviewedLink,
    bool forScores = false,
  }) async {
    final provider = forScores ? scoresProvider : completionProvider;
    if (_closing ||
        provider == null ||
        !provider.canSaveIdentity ||
        !provider.accepts(reference.provider)) {
      return false;
    }
    var saved = false;
    await _mutate(() async {
      final current = game(id);
      final collection = forScores ? scores : completion;
      // Recheck inside the same queue used for profile edits and deletes.
      if (_closing ||
          current == null ||
          current.title != reviewed.title ||
          current.source != reviewed.source ||
          current.executablePath != reviewed.executablePath ||
          (!forScores && current.hltb?.id != reviewed.hltb?.id) ||
          collection.links[id]?.key != reviewedLink) {
        return;
      }
      final changed = collection.link(id, reference);
      saved = await _commit(
        games,
        settings,
        nextCompletion: forScores ? null : changed,
        nextScores: forScores ? changed : null,
      );
    });
    return saved;
  }

  void dismissError() {
    error = null;
    installationNotice = null;
    notifyListeners();
  }

  bool _sessionSavePending = false;

  Future<void> shutdown() async {
    _closing = true;
    final dataClosed = dataManagement?.stop();
    final ratingsClosed = ratings?.close();
    ratings?.removeListener(_playtimeChanged);
    _playtimeMonitor?.cancel();
    await playtime?.close();
    playtime?.removeListener(_playtimeChanged);
    _monitor?.cancel();
    _updateMonitor?.cancel();
    await _badgeRefresh;
    await _updatePoll;
    await _poll;
    await _startupJob;
    await _mutate(() async {
      _sessionSavePending |= tracker.sessions.any((s) => s.open);
      tracker.closeAll('GameVault closed');
      if (_sessionSavePending) {
        await _commit(games, settings);
      }
    });
    if (_sessionSavePending) {
      throw StorageFailure(error ?? 'The final session could not be saved.');
    }
    storageBlocked = true;
    await _mutationTail;
    await ratingsClosed;
    await dataClosed;
    await store.close();
  }
}
