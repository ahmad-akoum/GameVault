# GameVault

Development follows [the contribution guide](CONTRIBUTING.md) and
[review/release instructions](docs/DEVELOPMENT.md). CI verifies PRs; it never
publishes a release automatically.

A local-first Flutter Windows game library: discover installed games, choose what to import, launch them, and track new play sessions.

**V2.7.0 — Statistics, completion dates, and portable backups.**

The public Windows app works without credentials. Live ITAD, RAWG and IGDB
ratings are paused in the public build. See the [ratings documentation](docs/features/game_ratings.md).

[Download the Windows release](https://github.com/ahmad-akoum/GameVault/releases/latest).
Play Game launches normally; Update Available opens the game in Steam for manual
update management. No automatic downloads are initiated.

V2.4.0 adds shared selected
artwork, update filtering, play-history sorting, sidebar collapse, cached storage
details, guarded Windows startup settings, and experimental Epic discovery.
See [release notes](docs/releases/v2.4.0.md).

See the [V2.7.0 release notes](docs/releases/v2.7.0.md) for changes and upgrade instructions.

## Supported platform
Windows x64 desktop. Flutter 3.38.5, Dart 3.10.4 and Visual Studio 2022 with Desktop development with C++ were used for validation. Android is not a supported GameVault release; prior Android build success does not establish working desktop integrations on a phone.

## Implemented features
- Steam discovery across libraries and drives, manifest validation and non-game filtering, including Wallpaper Engine. Detection never automatically imports games.
- Cached artwork and metadata, HowLongToBeat search, saved-match selection and refresh (independent website integration; availability and distribution permissions are not guaranteed).
- Search, sorting, favorites, statuses and named collections.
- Steam/local executable launching and conservative process matching.
- Installation refresh and folder actions across configured Steam libraries; conservative update-state badges and Open in Steam, with source/timestamp details and no automatic update downloads.
- Independent vertical cover and widescreen profile-banner selection, local image import, preview, restore and supported Steam alternatives.
- Steam local lifetime-playtime retrieval without API keys, automatic provisional estimates, explicit historical baseline/overlap adjustment and a compact Playtime Overview. Accepted baselines are preserved across cache refreshes.
- Independent cover/banner crop positioning and zoom, Fit Entire Image and Fit with Blurred Background; original image files remain unchanged.
- Total observed session time and activity-adjusted time; configurable 60-second idle and 10-second focus-loss defaults, session history and dashboard statistics.
- Statistics with ten date ranges, playtime trends, an activity calendar, game rankings, session analytics and an annual recap. Completion dates are optional and editable.
- Verified local backups and restart-based restore with rollback protection, configurable automatic backups, and CSV library and JSON session exports.
- Keyboard/mouse and existing XInput activity; standard DualSense Raw Input observation with drift/noise thresholds. Owner gameplay acceptance covered DualSense Bluetooth with Steam Input both enabled and disabled.
- Dark, Light and System appearance; Cobalt, Crimson, Emerald, Amethyst, Obsidian and Midnight presets; separate accent/background/surface custom colors with preview. Surface hues adapt to mode for readable contrast.
- Compact, Comfortable and Expanded game profiles with a persistent size preference.
- Enlarged artwork viewer with zoom, pan, reset, Escape and a close button.
- Recent Sessions presents total, active and inactive time with seconds, timestamps and session-end status; narrow layouts retain access to all main screens.
- Local persistence, previous-good backup, V1 migration backup, interrupted-session recovery and a data-folder writer lock.

## Install or upgrade
Extract the entire versioned Windows ZIP to a writable folder. Keep gamevault.exe, all DLLs and the data directory together; run gamevault.exe after extraction. Microsoft Visual C++ runtime may be required on another PC.

Close GameVault and back up its entire vault_data folder before upgrading. Keep each historical vault separately. A new extracted release starts empty unless you explicitly provide a copy of your current vault. Never merge or replace a newer vault with an older one. See [user guide](docs/USER_GUIDE.md).

## Develop
Install the Windows Flutter toolchain and run:

```powershell
flutter pub get
.\scripts\prepare_windows.ps1
flutter analyze --no-pub
flutter test --no-pub
$env:GAMEVAULT_DATA_DIR = Join-Path (Get-Location) 'build\dev-vault'
flutter run -d windows
```

The preparation script creates local plugin junctions where symlink privileges are unavailable. If dependency resolution reports missing symlink support, run the script then repeat pub get. Do not upgrade dependencies just to build this release.

```powershell
$Build = Join-Path (Get-Location) 'development_artifacts\candidates\GameVaultV241CandidateBuild'
$Symbols = Join-Path (Get-Location) 'development_artifacts\private_symbols\GameVaultV241CandidateSymbols'
.\scripts\build_private_release.ps1 -Version 2.4.1 -BuildDirectory $Build -SymbolDirectory $Symbols -Candidate
python tool/package_release.py 2.4.1 --build-dir $Build --output-dir development_artifacts/release_artifacts/v2.4.1-candidate
```

This builds a candidate with Windows startup registration disabled. Use a fresh output directory for each candidate and keep its copied vault isolated. The isolated build output is `$Build\windows\x64\runner\Release`. Packaging selects runtime files only and refuses to overwrite an existing versioned ZIP. Verify pubspec version and the executable's ProductVersion before packaging. See [developer guide](docs/DEVELOPMENT.md).

## Privacy and limitations
Data is stored in vault_data beside the executable, or the directory selected by GAMEVAULT_DATA_DIR. The application keeps no keystroke or controller-button history. Metadata services receive requests; local tracking is not an authenticated Steam account integration.

Steam's local cache can supply historical runtime, which may contain AFK time. Full overlap is an assumption. Provisional estimates stay on profiles. Statistics uses accepted estimates or measured time for lifetime views and recorded sessions for dated views. Missing or stale data and account changes require review. Historical AFK time cannot be reconstructed. Monitoring needs GameVault to remain open. Two-second process sampling and 15-second checkpoints are approximate. Recent unsaved time may be lost after a crash. Global activity is an estimate, so reading or cutscenes can be classified inactive. Protected processes and unusual launchers may need an explicit executable selection.

Windows high-refresh frame measurements and clean-machine installation remain unverified. The scrolling changes do not establish a measured 120/180 FPS result.

Live HowLongToBeat search, saved-match selection and refresh were restored in
V2.3 and are retained in V2.4. This is an independent, unofficial integration;
service availability and distribution permissions are not guaranteed. Existing
saved values remain local.

## Screenshots
Screenshots of personal libraries are intentionally excluded. No private artwork cache or game/session database is distributed.

## Release documentation
- [V2.4.1 release notes](docs/releases/v2.4.1.md)
- [Changelog](CHANGELOG.md)
- [V2.0 notes](docs/releases/v2.0.0.md)
- [V2.1 notes](docs/releases/v2.1.0.md)
- [Validation](docs/VALIDATION_2026-10.md)
- [Roadmap](docs/ROADMAP.md)
- [License and services](docs/LICENSING.md)

No open-source license is granted for original GameVault code. The public repository makes the source viewable for testing; all rights to GameVault code remain reserved, and no general reuse or redistribution permission is granted. Dependencies retain their own licenses. GameVault is independent of Valve, Sony, Microsoft and HowLongToBeat.

Release packages are prepared under release_artifacts/ready/<version>. Private debug symbols remain under release_artifacts/private-symbols and must not be uploaded. A package privacy guard rejects local project/home paths embedded in runtime files. Use separate debug-symbol directories for each version.

The private-release helper temporarily gives Flutter's generated plugin registrant a neutral package URI in generated package_config.json, compiles the same source, then restores that configuration byte-for-byte in a finally block. No dependency, SDK edit or source relocation is introduced. Debug splitting alone does not remove that URI. Do not run concurrent builds while the helper is running.
