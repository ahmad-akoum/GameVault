import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import '../models/game.dart';
import 'steam_installation.dart';

class EpicInstallation {
  const EpicInstallation(
    this.identity,
    this.title,
    this.path,
    this.launchExecutable,
  );
  final EpicIdentity identity;
  final String title, path, launchExecutable;
}

class EpicScanResult {
  const EpicScanResult(this.games, this.warnings, {this.blocked = const {}});
  final List<EpicInstallation> games;
  final List<String> warnings;
  final Set<String> blocked;
}

/// Read-only launcher evidence. Preview records are used to verify saved
/// identities because they do not supply a reliable library display name.
class EpicScanner {
  EpicScanner({Directory? manifests, File? previewRecords})
    : manifests =
          manifests ??
          Directory(
            p.join(
              Platform.environment['ProgramData'] ?? r'C:\ProgramData',
              'Epic',
              'EpicGamesLauncher',
              'Data',
              'Manifests',
            ),
          ),
      previewRecords =
          previewRecords ??
          (manifests == null && Platform.environment['LOCALAPPDATA'] != null
              ? File(
                  p.join(
                    Platform.environment['LOCALAPPDATA']!,
                    'com.epicgames.eglv2',
                    'installations.jsonl',
                  ),
                )
              : null);
  final Directory manifests;
  final File? previewRecords;

  Future<EpicScanResult> scan() async {
    final games = <String, EpicInstallation>{};
    final ambiguous = <String>{};
    final warnings = <String>[];
    if (!await manifests.exists()) return const EpicScanResult([], []);
    try {
      await for (final entity in manifests.list(followLinks: false)) {
        if (entity is! File ||
            p.extension(entity.path).toLowerCase() != '.item') {
          continue;
        }
        try {
          if (await entity.length() > 2 * 1024 * 1024) {
            throw const FormatException();
          }
          final j =
              jsonDecode(await entity.readAsString()) as Map<String, dynamic>;
          if (j['bIsApplication'] != true) continue;
          final identity = EpicIdentity(
            j['CatalogNamespace'] as String,
            j['CatalogItemId'] as String,
            j['AppName'] as String,
          );
          if (!identity.valid) throw const FormatException();
          if (j['bIsIncompleteInstall'] == true) {
            ambiguous.add(identity.key);
            continue;
          }
          final title = (j['DisplayName'] as String).trim();
          final root = p.normalize(j['InstallLocation'] as String);
          final relative = (j['LaunchExecutable'] as String)
              .replaceAll('\\', p.separator)
              .replaceAll('/', p.separator);
          final executable = p.normalize(p.join(root, relative));
          if (!identity.valid ||
              title.isEmpty ||
              !p.isAbsolute(root) ||
              p.isAbsolute(relative) ||
              !p.isWithin(root, executable) ||
              p.extension(executable).toLowerCase() != '.exe') {
            throw const FormatException();
          }
          if (!await _executableWithin(root, executable)) {
            warnings.add(
              '$title — Epic installation is unavailable or incomplete.',
            );
            continue;
          }
          final previous = games[identity.key];
          if (previous != null &&
              !p.equals(previous.path.toLowerCase(), root.toLowerCase())) {
            ambiguous.add(identity.key);
            warnings.add(
              '$title — multiple Epic installations; resolve in the launcher.',
            );
          }
          games[identity.key] = EpicInstallation(
            identity,
            title,
            root,
            executable,
          );
        } catch (_) {
          warnings.add(
            '${p.basename(entity.path)} — Epic installation record could not be validated.',
          );
        }
      }
    } on FileSystemException {
      warnings.add('Epic installation records are inaccessible.');
    }
    games.removeWhere((key, _) => ambiguous.contains(key));
    return EpicScanResult(
      games.values.toList()..sort(
        (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
      ),
      warnings,
      blocked: ambiguous,
    );
  }

  Future<InstallationEvidence> inspect(VaultGame game) async {
    final identity = game.epic;
    if (!game.isEpic || identity == null || !identity.valid) return _unknown;
    final preview = await _inspectPreview(game, identity);
    if (preview != null) return preview;
    final legacy = await scan();
    if (legacy.blocked.contains(identity.key)) return _unknown;
    final found = legacy.games
        .where((g) => g.identity.key == identity.key)
        .firstOrNull;
    if (found != null) {
      return _verified(game, found.path, 'Epic’s local manifest');
    }
    if (await _verifySavedFiles(game)) {
      return _verified(
        game,
        p.normalize(game.installPath),
        'saved local game files',
      );
    }
    return _unknown;
  }

  static const _unknown = InstallationEvidence(
    InstallationStatus.unknown,
    'Epic installation could not be verified. Check the launcher and game files.',
  );

  static InstallationEvidence _verified(
    VaultGame game,
    String root,
    String source,
  ) {
    return InstallationEvidence(
      p.equals(root, p.normalize(game.installPath))
          ? InstallationStatus.installed
          : InstallationStatus.needsRefresh,
      'Installation verified using $source. Update availability is not inferred.',
      installPath: root,
      libraryPath: p.dirname(root),
    );
  }

  Future<InstallationEvidence?> _inspectPreview(
    VaultGame game,
    EpicIdentity identity,
  ) async {
    final file = previewRecords;
    if (file == null) return null;
    try {
      if (!await file.exists()) return null;
      if (await file.length() > 8 * 1024 * 1024) return _unknown;
      final latest = <String, Map<String, dynamic>>{};
      var firstRecord = true;
      // This is an append-only journal. The last record for an installation
      // replaces its older state, including a pending or incomplete install.
      for (final line in const LineSplitter().convert(
        await file.readAsString(),
      )) {
        if (line.trim().isEmpty) continue;
        final row = jsonDecode(line);
        if (row is! Map<String, dynamic>) return _unknown;
        final header = firstRecord && row.containsKey('entries');
        firstRecord = false;
        if (header) {
          final entries = row['entries'];
          if (row['version'] != 1 || entries is! int || entries < 0) {
            return _unknown;
          }
          continue;
        }
        final id = row['installationId'];
        if (id is! String || id.isEmpty) {
          return _unknown;
        }
        latest[id] = row;
      }
      final matches = latest.values
          .where(
            (row) =>
                row['platform'] == 'Windows' &&
                row['namespace'] == identity.namespace &&
                row['itemId'] == identity.catalogId &&
                row['artifactId'] == identity.appName,
          )
          .toList();
      if (matches.isEmpty) return null;
      if (matches.length != 1 || matches.single['complete'] != true) {
        return _unknown;
      }
      final row = matches.single;
      final dir = row['dir'];
      final launch = row['launchExecutable'];
      if (dir is! String || launch is! String) return _unknown;
      final root = p.normalize(dir);
      final relative = launch
          .replaceAll('\\', p.separator)
          .replaceAll('/', p.separator);
      if (p.isAbsolute(relative) ||
          !await _executableWithin(root, p.normalize(p.join(root, relative)))) {
        return _unknown;
      }
      return _verified(
        game,
        root,
        'Epic Launcher Preview’s installation record',
      );
    } on FileSystemException {
      return _unknown;
    } on FormatException {
      return _unknown;
    }
  }

  static Future<bool> _executableWithin(String root, String executable) async {
    if (!p.isAbsolute(root) ||
        p.equals(root, p.dirname(root)) ||
        !p.isWithin(root, executable) ||
        p.extension(executable).toLowerCase() != '.exe') {
      return false;
    }
    try {
      final folder = await Directory(root).resolveSymbolicLinks();
      final file = File(executable);
      if (await file.length() == 0) return false;
      return p.isWithin(folder, await file.resolveSymbolicLinks());
    } on FileSystemException {
      return false;
    }
  }

  static Future<bool> _verifySavedFiles(VaultGame game) async {
    final root = p.normalize(game.installPath);
    final savedExecutable = game.executablePath;
    if (savedExecutable != null) {
      return _executableWithin(root, p.normalize(savedExecutable));
    }
    if (!p.isAbsolute(root) || p.equals(root, p.dirname(root))) return false;
    String stem(String value) =>
        value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    final name = stem(game.title);
    if (name.length < 3) return false;
    final proof = Directory(p.join(root, '.egstore'));
    try {
      // Profiles imported by older builds may not have a saved executable.
      // Require installed Epic metadata plus a unique title-matched binary in
      // common launch directories. Never scan arbitrary subdirectories.
      if (!await proof
          .list(followLinks: false)
          .any(
            (item) =>
                item is File &&
                p.extension(item.path).toLowerCase() == '.manifest',
          )) {
        return false;
      }
      var matches = 0;
      for (final dir in [
        root,
        p.join(root, 'Binaries', 'Win64'),
        p.join(root, 'Binaries', 'Win32'),
      ]) {
        if (!await Directory(dir).exists()) continue;
        await for (final item in Directory(dir).list(followLinks: false)) {
          if (item is File &&
              stem(p.basenameWithoutExtension(item.path)) == name &&
              await _executableWithin(root, item.path)) {
            if (++matches > 1) return false;
          }
        }
      }
      return matches == 1;
    } on FileSystemException {
      return false;
    }
  }
}
