import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../services/vault_backup.dart';
import '../services/vault_restore.dart';

enum BackupFrequency { daily, weekly }

typedef CaptureBackup =
    Future<BackupPreview> Function(
      Directory stage,
      BackupKind kind,
      String owner,
    );

class BackupSettings {
  const BackupSettings({
    this.enabled = true,
    this.frequency = BackupFrequency.daily,
    this.retention = 5,
    this.location,
    this.lastSuccess,
    this.lastAutomatic,
  });
  final bool enabled;
  final BackupFrequency frequency;
  final int retention;
  final String? location;
  final DateTime? lastSuccess, lastAutomatic;

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'frequency': frequency.name,
    'retention': retention,
    'location': location,
    'lastSuccess': lastSuccess?.toUtc().toIso8601String(),
    'lastAutomatic': lastAutomatic?.toUtc().toIso8601String(),
  };
  factory BackupSettings.read(Map<String, dynamic> j) => BackupSettings(
    enabled: j['enabled'] as bool,
    frequency: BackupFrequency.values.byName(j['frequency'] as String),
    retention: (j['retention'] as int).clamp(1, 30),
    location: j['location'] as String?,
    lastSuccess: DateTime.tryParse(j['lastSuccess'] as String? ?? ''),
    lastAutomatic: DateTime.tryParse(j['lastAutomatic'] as String? ?? ''),
  );
  bool due(DateTime now) {
    final last = lastAutomatic;
    if (last == null || now.isBefore(last)) return true;
    return now.difference(last) >=
        Duration(days: frequency == BackupFrequency.daily ? 1 : 7);
  }
}

class DataManagementController extends ChangeNotifier {
  DataManagementController(
    this.backup, {
    required this.defaultLocation,
    this.clock = DateTime.now,
    this.failureDelay = const Duration(minutes: 20),
  }) : management = Directory(
         p.join(backup.store.directory.path, '.gamevault-data'),
       ) {
    restore = VaultRestore(backup, management);
  }
  final VaultBackup backup;
  final Directory defaultLocation, management;
  final DateTime Function() clock;
  final Duration failureDelay;
  late final VaultRestore restore;
  late CaptureBackup _capture;
  late String _owner;
  BackupSettings settings = const BackupSettings();
  bool available = false, pendingRestore = false, failed = false;
  String? message;
  Future<void>? _job;
  Timer? _timer;
  bool _closing = false;
  DateTime? _retryAt;
  bool get busy => _job != null;
  Directory get destination => settings.location == null
      ? defaultLocation
      : Directory(settings.location!);
  File get _preferences =>
      File(p.join(management.path, 'backup-settings.json'));

  static Directory defaultFor(Directory vault, {required bool isolated}) {
    final local = Platform.environment['LOCALAPPDATA'];
    if (isolated || local == null || local.isEmpty) {
      return Directory(
        p.join(vault.parent.path, '${p.basename(vault.path)}-backups'),
      );
    }
    final value = p.normalize(p.absolute(vault.path));
    final identity = sha256
        .convert(utf8.encode(Platform.isWindows ? value.toLowerCase() : value))
        .toString()
        .substring(0, 16);
    return Directory(p.join(local, 'GameVault', 'Backups', identity));
  }

  Future<void> initialize(CaptureBackup capture, {bool schedule = true}) async {
    _capture = capture;
    await ensureManagementDirectory(management);
    pendingRestore = await restore.queued;
    if (await FileSystemEntity.type(_preferences.path, followLinks: false) !=
        FileSystemEntityType.notFound) {
      final j = decodeObject(await readBounded(_preferences, 64 * 1024));
      _owner = j['owner'] as String;
      if (j['version'] != 1 || !RegExp(r'^[a-f0-9]{32}$').hasMatch(_owner)) {
        throw const DataManagementFailure(
          'The local backup preferences are invalid.',
        );
      }
      settings = BackupSettings.read(j);
    } else {
      _owner = dataNonce();
      await _save(settings);
    }
    available = true;
    notifyListeners();
    if (schedule && !_closing) {
      _timer = Timer.periodic(
        const Duration(minutes: 2),
        (_) => unawaited(checkAutomatic()),
      );
      unawaited(checkAutomatic());
    }
  }

  Future<void> stop() async {
    _closing = true;
    _timer?.cancel();
    await _job;
  }

  Future<void> configure({
    bool? enabled,
    BackupFrequency? frequency,
    int? retention,
    String? location,
  }) => _start(() async {
    if (location != null) {
      await backup.checkDestination(Directory(location));
      await requirePlainPath(location, type: FileSystemEntityType.directory);
    }
    final next = BackupSettings(
      enabled: enabled ?? settings.enabled,
      frequency: frequency ?? settings.frequency,
      retention: (retention ?? settings.retention).clamp(1, 30),
      location: location ?? settings.location,
      lastSuccess: settings.lastSuccess,
      lastAutomatic: location != null && location != settings.location
          ? null
          : settings.lastAutomatic,
    );
    await _save(next);
    _retryAt = null;
    message = 'Backup settings saved.';
  });

  Future<void> _save(BackupSettings next) async {
    final stage = File(
      p.join(management.path, 'preferences-${dataNonce()}.pending'),
    );
    await stage.writeAsString(
      jsonEncode({'version': 1, 'owner': _owner, ...next.toJson()}),
      flush: true,
    );
    if (await FileSystemEntity.type(_preferences.path, followLinks: false) !=
        FileSystemEntityType.notFound) {
      await requirePlainPath(
        _preferences.path,
        type: FileSystemEntityType.file,
      );
    }
    await stage.rename(_preferences.path);
    settings = next;
  }

  Future<void> checkAutomatic() async {
    final now = clock();
    if (!available ||
        busy ||
        pendingRestore ||
        _closing ||
        !settings.enabled ||
        !settings.due(now) ||
        (_retryAt?.isAfter(now) ?? false)) {
      return;
    }
    await create(BackupKind.automatic);
    if (failed) _retryAt = now.add(failureDelay);
  }

  Future<void> _ensureDestination() async {
    final folder = destination;
    await backup.checkDestination(folder);
    if (settings.location == null) {
      await folder.create(recursive: true);
    } else if (await FileSystemEntity.type(folder.path, followLinks: false) ==
        FileSystemEntityType.notFound) {
      throw const DataManagementFailure(
        'The backup folder is unavailable. Reconnect the drive or choose another folder.',
      );
    }
    await requirePlainPath(folder.path, type: FileSystemEntityType.directory);
  }

  Future<void> create([
    BackupKind kind = BackupKind.manual,
  ]) => _start(() async {
    if (pendingRestore) {
      throw const DataManagementFailure(
        'A restore is queued. Reopen GameVault before creating another backup.',
      );
    }
    await _ensureDestination();
    final stage = await management.createTemp('capture-');
    try {
      final capture = await _capture(stage, kind, _owner);
      final finalBackup = await backup.publish(capture, destination);
      final next = BackupSettings(
        enabled: settings.enabled,
        frequency: settings.frequency,
        retention: settings.retention,
        location: settings.location,
        lastSuccess: finalBackup.created,
        lastAutomatic: kind == BackupKind.automatic
            ? finalBackup.created
            : settings.lastAutomatic,
      );
      await _save(next);
      message =
          'Verified backup created. ${finalBackup.games} games · ${finalBackup.sessions} sessions.';
      if (kind == BackupKind.automatic) {
        try {
          await backup.prune(
            destination,
            _owner,
            settings.retention,
            finalBackup,
          );
        } catch (_) {
          message =
              'The backup was verified. Older automatic backups could not all be checked or removed.';
        }
      }
    } finally {
      await _cleanCapture(stage);
    }
  });

  Future<void> openDirectory(Future<void> Function(String path) open) =>
      _start(() async {
        await _ensureDestination();
        await open(destination.path);
      });

  Future<BackupPreview?> inspect(Directory path) async {
    BackupPreview? preview;
    await _start(() async {
      if (pendingRestore) {
        throw const DataManagementFailure(
          'Reopen GameVault to finish the queued restore.',
        );
      }
      preview = await backup.inspect(path);
    });
    return preview;
  }

  Future<void> queueRestore(BackupPreview preview) => _start(() async {
    await restore.queue(preview);
    pendingRestore = true;
    message =
        'Restore queued. Exit GameVault completely, then reopen it to apply the backup.';
  });

  Future<void> exportFile(File output, String data) => _start(() async {
    await backup.checkDestination(output.parent);
    final type = await FileSystemEntity.type(output.path, followLinks: false);
    if (type != FileSystemEntityType.notFound) {
      throw const DataManagementFailure(
        'Choose a new filename. Existing files are preserved.',
      );
    }
    await requirePlainPath(
      output.parent.path,
      type: FileSystemEntityType.directory,
    );
    final temporary = File(
      p.join(output.parent.path, 'gamevault-export-${dataNonce()}.partial'),
    );
    await temporary.writeAsString(data, flush: true);
    if (await FileSystemEntity.type(output.path, followLinks: false) !=
        FileSystemEntityType.notFound) {
      throw const DataManagementFailure(
        'The export filename is in use. Existing files are preserved.',
      );
    }
    await temporary.rename(output.path);
    message = 'Export saved for analysis.';
  });

  Future<void> _start(Future<void> Function() task) {
    if (!available || _closing || busy) return Future.value();
    failed = false;
    message = null;
    final op = Future<void>.microtask(task)
        .catchError((Object error) {
          failed = true;
          message = error is DataManagementFailure
              ? error.message
              : 'The operation did not finish. Check free space, folder permissions and the selected drive.';
        })
        .whenComplete(() {
          _job = null;
          if (!_closing) notifyListeners();
        });
    _job = op;
    notifyListeners();
    return op;
  }

  /// Capture folders are private, exclusive staging folders generated here.
  /// Delete only this immediate child after checking its actual location.
  Future<void> _cleanCapture(Directory stage) async {
    if (stage.parent.path != management.path ||
        !p.basename(stage.path).startsWith('capture-')) {
      return;
    }
    try {
      await requirePlainPath(stage.path, type: FileSystemEntityType.directory);
      await stage.delete(recursive: true);
    } on FileSystemException {
      // A later maintenance pass may remove unused private staging files.
    } on DataManagementFailure {
      // Never follow an unexpected link during cleanup.
    }
  }
}
