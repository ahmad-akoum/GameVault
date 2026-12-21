# Data Management

Settings contains manual backup, restore preview, backup scheduling and
separate CSV or JSON export. A portable backup is a GameVault folder with a
versioned `gamevault-backup.json` manifest. It records UTC creation time,
application and vault versions, game and session counts, byte sizes and
SHA-256 hashes for each allowed relative path. Keep the entire folder together.
A checksum detects damage and changes. It does not authenticate an unknown
sender, so restore only backups you trust.

## Creating backups

`DataManagementController` calls `VaultController`'s existing serialized
mutation queue to persist one session and library checkpoint. `VaultBackup`
captures the committed files and checks that the primary, artwork and Steam
sidecar did not change during capture. It releases the queue before copying the
local snapshot to the user-selected drive. The destination is staged and
validated before the final timestamped folder is exposed. Incomplete folders
are ineligible for restore. Destination checks reject links, junctions and
locations inside the active vault.

Automatic backups are enabled by default, due every 24 hours, with five
verified automatic backups retained. A weekly schedule uses seven days.
GameVault checks at startup and periodically while open or in the tray. A
failed attempt retries after 20 minutes, at the next check. Pruning follows
successful automatic backup only. It recognizes verified automatic snapshots
owned by this vault and leaves manual backups, rollback archives and other
folders alone. Default Windows storage is under
`%LOCALAPPDATA%/GameVault/Backups/<vault identifier>`. Isolated runs use a
sibling folder next to their test vault. Backup scheduling settings and the
last successful time are local to the installation.

## What travels with the backup

The portable format includes profile and session history, library statuses,
completion dates, favorites, collections, themes, preferences, user-imported
managed artwork and Steam reconciliation data. GameVault validates recorded
artwork references and flags excluded external paths without copying them.
Downloaded or unrecognized artwork, ratings and storage caches, credentials,
tokens, and provider metadata are excluded. A chosen HowLongToBeat match
keeps its ID and match title. Retrieved times and search results stay in the
original installation and can be refreshed using the existing profile flow.

A portable backup clears old computer-specific installation and executable
paths. Steam and Epic can use their existing installation discovery and
Refresh Installation actions. Re-select local executable paths on the
destination. Startup settings remain preferences inside the vault. Restore
never writes Windows startup registration. Steam lifetime estimates continue
to use the existing account check. Backups include personal library history
and Steam account identity where present. Keep them private.

## Restore and recovery

The dialog displays the verified manifest and requires a specific replacement
confirmation. `VaultRestore` revalidates a private local copy and queues it for
the next launch. Startup acquires the existing vault lock before it reads the
request or starts schedulers. It verifies an internal rollback copy of the
original primary, its recovery copy, and both Steam sidecar files if present.
Existing artwork is never overwritten. Restored artwork is written to a new
managed location.

After the journal records that replacement is starting, each document is
replaced from a flushed and verified staging file. Startup checks for an
unfinished journal before opening the data. If replacement did not commit, it
replays the original documents from the verified rollback copies. Successfully
restored and rolled-back transactions retain their recovery folders in
`vault_data/.gamevault-data/restore-recovery-…`. Ordinary retention does not
remove these folders. The original artwork files remain where the rollback
documents expect them. File flushes and the recoverable journal reduce
interruption risk. No application can guarantee recovery after physical loss
of the drive containing both copies, so keep an independent portable backup.

## Export and tests

`vault_export.dart` explicitly lists export fields. CSV uses UTF-8 with a
BOM, quotes multiline values and neutralizes spreadsheet formula prefixes.
JSON carries a format version and preserves recorded daily allocations.
Unknown values remain empty in CSV or null in JSON. The records are intended
for analysis. Backup and restore use the separate snapshot format.

`test/data_management_test.dart` covers damaged or unsafe snapshots, local
scheduling and retention, source changes, cross-path restoration, schema 2 and
3, and failures at the journal and document replacement boundaries. Disk
exhaustion and process interruption are tested through failure injection.
A missing custom backup folder can be reconnected or changed from Settings.
GameVault leaves the last successful backup timestamp unchanged on failure.
