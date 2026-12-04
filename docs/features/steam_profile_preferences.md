# Steam preferences and installation badges

Each Steam profile has a Steam Integration section under Game Settings /
Installation / Tracking. The two switches default to on. Existing vaults treat
an absent preference as enabled. `VaultGame` stores each opted-out setting in the
vault JSON. `VaultController.setSteamPreferences` uses the normal serialized
save queue, including when two settings are changed close together.

`VaultController.playtimeEstimate` supplies the same input to Playtime Overview
and lifetime Activity totals and rankings. With Steam lifetime disabled, it
excludes Steam snapshots, provisional estimates and Steam-derived baselines.
An existing accepted manual historical-only baseline for the confirmed
profile can still contribute after its session checkpoint is validated.
Re-enable Steam lifetime to use the existing Adjust workflow. The switches
do not rewrite sessions or history, so re-enabling uses the original baseline
plus the current measured active time. Dated Activity continues to use actual
sessions.

Missing cache entries and unreadable values provide no lifetime number.
The stale check can also flag unavailable snapshots, so the overview only shows
the stale note alongside an available value. Technical details remain in the
information dialog. Steam-specific rows and diagnostics are hidden when opted out.

`GameCard`, `queryLibrary` and the profile respect the notification setting.
Muted profiles are excluded from the Needs Update filter. If current evidence
shows a pending update for an installed game, the profile keeps its ordinary
Open in Steam action available. The update reader, installation evidence and
launch checks continue to run independently.

`VaultShell` debounces badge checks when opening or returning to a card view or
when GameVault regains focus. `VaultController.refreshInstallationBadges`
coalesces concurrent requests and runs one sequential pass. A per-pass
`SteamInstallation.batch` instance reuses library index reads while checking
each manifest independently. The batch does not relocate games or measure
storage. Newer per-profile checks take precedence. Unknown evidence strips a
stale Not Installed badge, and verified absence still clears the in-memory
installed size. The existing profile monitor continues to run.

Regression tests cover persistence, measured and accepted lifetime totals,
missing and stale display, muted actions and badges, focus debouncing, and
external uninstall/reinstall transitions with conflicting fixture manifests.
