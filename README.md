# GameVault

GameVault is a local-first Windows library for finding installed games, launching them, and tracking playtime. It runs without a GameVault account or an API key.

**V3.0.0** introduces the Horizon × Relay desktop interface. The horizontal navigation brings Home, My Library, Favorites, Collections, Statistics and Storage Overview into one window. Game profiles adapt to the available width, and library artwork and statistics scrolling use less repeated work.

## Install or upgrade

1. Download the Windows x64 ZIP and SHA-256 file from [GitHub Releases](https://github.com/ahmad-akoum/GameVault/releases). Compare the ZIP hash with the published checksum before extracting.
2. Extract the **entire ZIP** to a writable folder. Keep `gamevault.exe`, its DLLs and the `data` folder together. Run `gamevault.exe`.
3. To upgrade, fully exit the old GameVault, including its tray process. Back up its complete `vault_data` folder, then copy that folder into your new extracted release before starting it. Keep the old installation available for recovery.

The target is Windows 10 or 11 on x64. Install the [Microsoft Visual C++ x64 Redistributable](https://learn.microsoft.com/en-us/cpp/windows/latest-supported-vc-redist) if required. Steam or Epic Games Launcher is needed for actions delegated to those launchers. Internet access is useful for Steam metadata and artwork. Local library and session data remain usable offline.

## Features

- Discover Steam and Epic installations, or add a local executable. Choose which games to import.
- Browse by title, tags, favorites, status and collections. Keep separate artwork for library covers and game-profile banners, with crop, zoom and fit options.
- Launch games and open install locations. Steam update, install and uninstall actions delegate to Steam. Update status uses local evidence and can be unknown.
- Track total, active and inactive time using process, focus and input observations. Review session history, activity trends, a calendar, lifetime estimates and completion dates.
- Review installed storage by drive. Use the tray, theme presets, custom colors and gradients. Create or restore local backups and export library and session data.
- View previously saved HowLongToBeat estimates on profiles. Live lookup and refresh are unavailable in this public build.

## Privacy and limitations

GameVault stores local data beside the executable under `vault_data`. It does not record keystrokes or controller-button history. Steam metadata requests go to Steam. The public build does not load personal provider credentials or expose the standalone HowLongToBeat and Game Scores tabs.

Steam lifetime runtime can include AFK time. GameVault keeps estimates separate from recorded sessions. Focus and idle observations are approximate, and protected processes or unusual launchers may need an explicit executable selection. GameVault does not manage downloads. No cached third-party artwork or user data ships in the ZIP.

## Public build previews

These cropped captures use a synthetic library with neutral artwork placeholders.

| Home | Library | Profile |
| --- | --- | --- |
| ![Home game counters and rotation](docs/screenshots/v3.0.0/home.png) | ![Library filters and cover cards](docs/screenshots/v3.0.0/library.png) | ![Profile playtime and installation details](docs/screenshots/v3.0.0/profile.png) |

## Documentation

- [User guide](docs/USER_GUIDE.md)
- [V3.0.0 release notes](docs/releases/v3.0.0.md)
- [Changelog](CHANGELOG.md)
- [Development and validation](docs/DEVELOPMENT.md)
- [Licensing and services](docs/LICENSING.md)

GameVault is independent of Steam, Epic Games and HowLongToBeat. The original GameVault code is viewable in the public repository. No open-source license has been granted. Dependencies retain their own licenses.
