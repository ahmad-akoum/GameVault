import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../services/vault_backup.dart';
import '../services/vault_export.dart';
import '../services/windows_games.dart';
import '../state/vault_controller.dart';
import '../state/data_management_controller.dart';
import 'components.dart';
import '../models/calendar_day.dart';

class DataManagement extends StatelessWidget {
  const DataManagement({super.key, required this.controller});
  final VaultController controller;

  @override
  Widget build(BuildContext context) {
    final data = controller.dataManagement;
    if (data == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: data,
      builder: (context, _) {
        final enabled = data.available && !data.busy;
        final config = data.settings;
        final palette = Theme.of(context).colorScheme;
        final backupAvailable = enabled && !data.pendingRestore;
        return VaultPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SectionTitle('Data Management'),
              Container(
                decoration: BoxDecoration(
                  color: palette.surface,
                  border: Border.all(color: palette.outlineVariant),
                  borderRadius: BorderRadius.circular(14),
                ),
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Backup and restore',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Back up your library, sessions, settings, completion dates and managed imports. Restore replaces the active vault after a restart.',
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilledButton.icon(
                          onPressed: backupAvailable ? data.create : null,
                          icon: const Icon(Icons.backup_outlined),
                          label: const Text('Create Backup'),
                        ),
                        OutlinedButton.icon(
                          onPressed: backupAvailable
                              ? () => _restore(context)
                              : null,
                          icon: const Icon(Icons.settings_backup_restore),
                          label: const Text('Restore Backup'),
                        ),
                        OutlinedButton.icon(
                          onPressed: enabled
                              ? () => data.openDirectory(
                                  WindowsGames.openLocation,
                                )
                              : null,
                          icon: const Icon(Icons.folder_open),
                          label: const Text('Open Backup Folder'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Text(
                      'Backup location',
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                    SelectableText(data.destination.path),
                    TextButton.icon(
                      onPressed: enabled
                          ? () async {
                              final directory = await getDirectoryPath(
                                confirmButtonText: 'Use this folder',
                              );
                              if (directory != null) {
                                await data.configure(location: directory);
                              }
                            }
                          : null,
                      icon: const Icon(Icons.drive_folder_upload_outlined),
                      label: const Text('Change location'),
                    ),
                    const Divider(),
                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Automatic backups'),
                      subtitle: const Text(
                        'Runs while GameVault is open or in the tray. Missed backups run after launch.',
                      ),
                      value: config.enabled,
                      onChanged: backupAvailable
                          ? (value) => data.configure(enabled: value)
                          : null,
                    ),
                    Wrap(
                      spacing: 12,
                      runSpacing: 10,
                      children: [
                        SizedBox(
                          width: 155,
                          child: DropdownButtonFormField<BackupFrequency>(
                            key: ValueKey(config.frequency),
                            initialValue: config.frequency,
                            decoration: const InputDecoration(
                              labelText: 'Frequency',
                            ),
                            isExpanded: true,
                            items: const [
                              DropdownMenuItem(
                                value: BackupFrequency.daily,
                                child: Text('Daily'),
                              ),
                              DropdownMenuItem(
                                value: BackupFrequency.weekly,
                                child: Text('Weekly'),
                              ),
                            ],
                            onChanged: backupAvailable && config.enabled
                                ? (value) => data.configure(frequency: value)
                                : null,
                          ),
                        ),
                        SizedBox(
                          width: 165,
                          child: DropdownButtonFormField<int>(
                            key: ValueKey(config.retention),
                            initialValue: config.retention,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'Backups to keep',
                            ),
                            items: [
                              for (var n = 1; n <= 30; n++)
                                DropdownMenuItem(value: n, child: Text('$n')),
                            ],
                            onChanged: backupAvailable && config.enabled
                                ? (value) => data.configure(retention: value)
                                : null,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Text(
                      config.lastSuccess == null
                          ? 'Last successful backup · None yet'
                          : 'Last successful backup · ${localDateAndTime(context, config.lastSuccess!)}',
                    ),
                    if (data.busy) ...[
                      const SizedBox(height: 8),
                      const LinearProgressIndicator(),
                    ],
                    if (data.message case final message?)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Semantics(
                          liveRegion: true,
                          child: Text(
                            message,
                            style: TextStyle(
                              color: data.failed
                                  ? palette.error
                                  : palette.primary,
                            ),
                          ),
                        ),
                      ),
                    if (data.pendingRestore && data.message == null)
                      const Text(
                        'Restore queued. Fully exit and reopen GameVault to apply it.',
                      ),
                    if (controller.restoreNotice case final notice?)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(notice),
                      ),
                    const SizedBox(height: 10),
                    const Text(
                      'Backups exclude credentials, ratings caches, downloaded artwork and provider estimates. External artwork stays at its original location.',
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'Export for analysis',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const Text(
                'CSV and JSON files can be opened in other tools. Use a verified backup for restoration.',
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: enabled
                        ? () => _export(context, ExportKind.library)
                        : null,
                    icon: const Icon(Icons.file_download_outlined),
                    label: const Text('Export Game Library'),
                  ),
                  OutlinedButton.icon(
                    onPressed: enabled
                        ? () => _export(context, ExportKind.sessions)
                        : null,
                    icon: const Icon(Icons.table_chart_outlined),
                    label: const Text('Export Gaming Sessions'),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _export(BuildContext context, ExportKind kind) async {
    final format = await showDialog<ExportFormat>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          kind == ExportKind.library
              ? 'Export Game Library'
              : 'Export Gaming Sessions',
        ),
        content: const Text('Choose a format for analysis.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          OutlinedButton(
            onPressed: () => Navigator.pop(context, ExportFormat.csv),
            child: const Text('CSV'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, ExportFormat.json),
            child: const Text('JSON'),
          ),
        ],
      ),
    );
    if (format == null || !context.mounted) return;
    final target = await getSaveLocation(
      suggestedName: 'GameVault-${kind.name}.${format.name}',
      acceptedTypeGroups: [
        XTypeGroup(label: format.name.toUpperCase(), extensions: [format.name]),
      ],
    );
    if (target == null) return;
    final path = p.extension(target.path).toLowerCase() == '.${format.name}'
        ? target.path
        : '${target.path}.${format.name}';
    await controller.dataManagement!.exportFile(
      File(path),
      exportVault(kind, format, controller.games, controller.tracker.sessions),
    );
  }

  Future<void> _restore(BuildContext context) async {
    final path = await getDirectoryPath(confirmButtonText: 'Preview backup');
    if (path == null || !context.mounted) return;
    final data = controller.dataManagement!;
    final preview = await data.inspect(Directory(path));
    if (preview == null || !context.mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => RestoreBackupDialog(preview: preview),
    );
    if (confirmed == true) await data.queueRestore(preview);
  }
}

class RestoreBackupDialog extends StatefulWidget {
  const RestoreBackupDialog({super.key, required this.preview});
  final BackupPreview preview;
  @override
  State<RestoreBackupDialog> createState() => _RestoreBackupDialogState();
}

class _RestoreBackupDialogState extends State<RestoreBackupDialog> {
  bool confirmed = false;
  @override
  Widget build(BuildContext context) {
    final backup = widget.preview;
    return AlertDialog(
      scrollable: true,
      title: const Text('Restore backup'),
      content: SizedBox(
        width: 440,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Created · ${localDateAndTime(context, backup.created)}'),
            Text(
              'GameVault ${backup.appVersion} · Vault schema ${backup.vaultVersion}',
            ),
            Text(
              '${backup.games} games · ${backup.sessions} sessions · ${(backup.bytes / 1048576).toStringAsFixed(2)} MiB',
            ),
            const SizedBox(height: 14),
            if (backup.externalArtwork > 0)
              Text(
                '${backup.externalArtwork} external artwork references were excluded.',
              ),
            if (backup.providerArtwork > 0)
              Text(
                '${backup.providerArtwork} downloaded or unrecognized images were excluded.',
              ),
            const Text(
              'GameVault will verify the current vault for rollback before restoring on restart. Reconfirm local executable paths. Steam lifetime estimates still require the matching Steam account.',
            ),
            const SizedBox(height: 10),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text(
                'I understand this replaces my current GameVault data.',
              ),
              value: confirmed,
              onChanged: (value) => setState(() => confirmed = value ?? false),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: confirmed ? () => Navigator.pop(context, true) : null,
          child: const Text('Restore on restart'),
        ),
      ],
    );
  }
}

String localDateAndTime(BuildContext context, DateTime time) {
  final local = time.toLocal();
  return '${calendarKey(local)} · ${MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(local))}';
}
