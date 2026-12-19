# Vault saves and monitoring failures

`LocalStore.load` distinguishes a newer vault format from corruption. A newer
format blocks opening the vault instead of loading an older backup. The save
path also checks the current document before staging changes. A newer version
found while checking a recovery snapshot blocks the save as well.

`LocalStore.save` stages and flushes the new document beside the current vault.
If the current document is valid, it stages and replaces the previous-good
backup with that document before replacing the primary. Neither replacement
deletes the destination first. If a replacement fails, the last committed
primary remains available and a malformed primary never replaces a valid
backup. An interrupted staging file is not treated as a committed save.

`VaultController._sampleGames` finalizes sessions at their last observation
when monitoring fails and queues their save alongside other vault writes. A
failed save remains pending until another write succeeds. Shutdown drains the
in-flight monitor and retries any pending session save before releasing the
vault lock. No elapsed time is added during a monitoring failure.

Tests use disposable JSON vaults. They check newer primary and backup formats,
failures at both replacement steps, and monitoring failures followed by a
checkpoint, another poll, or immediate shutdown with a failed save and retry.

## Duplicate launch handling

Windows controls the sign-in delay. WindowsStartup adds --startup to new Run
registrations so the runner can distinguish delayed sign-in from a manual
launch. Older registrations remain recognized. Toggle the setting off and
back on once to update a legacy entry.

The Windows runner in windows/runner/main.cpp coordinates launches with a
session-local mutex keyed by normalized vault path before Flutter opens.
A manual duplicate asks the matching FlutterWindow to use OpenFromTray.
An automatic duplicate exits quietly. LocalStore.acquireLock still protects
the files if path aliases or Windows coordination failures bypass that check.
scripts/test_duplicate_startup.ps1 races both launch orders, checks separate
vaults, minimizes and restores windows and verifies orderly shutdown.
