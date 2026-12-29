# Horizon × Relay desktop interface

## Navigation and layout

`VaultShell` in `lib/ui/vault_shell.dart` still owns the selected page and the origin of an open profile. `DesktopNavigation` in `desktop_navigation.dart` presents the six primary pages in the title bar. Find games, Add local game and Settings are separate tools. The title bar keeps the Windows drag region and window controls.

The original `VaultSettings.sidebarCollapsed` field now controls compact navigation. A narrow window temporarily hides labels below 1050 logical pixels or uses a menu below 700 without rewriting that preference. The next destination ID (9) is reserved after Storage Overview. No standalone HowLongToBeat page or request is registered.

`vaultTheme` in `theme.dart` supplies the shared colors, typography and controls. New settings default to mint. Saved accent, gradient and surface choices still take precedence. `DesktopPair` in `responsive.dart` stacks related panels into the same scroll view when there is insufficient room.

## Screens and data

- `HomePage` and `LibraryPage` in `library_pages.dart` use the existing library and session data. `GameTile` and `VaultGrid` in `components.dart` keep the cover, status, favorites and available provider badges together.
- `DetailsPage` in `details_page.dart` places launch actions over the banner and groups playtime, sessions, ratings, completion and installation controls below. `GameArtwork` and `BannerArt` retain the existing per-slot file choices, framing and fallback behavior. Missing artwork gets a neutral placeholder. Never synthesize a cover or substitute another game's art.
- `StatisticsPage` in `statistics_page.dart` pairs trends with rankings and calendar activity with distribution. The existing date filters and session calculations continue to determine what is counted.
- `SettingsPage` and `DataManagement` in `settings_page.dart` and `data_management.dart` group preferences, appearance, backups and exports. Restore confirmation and rollback remain in the existing workflow.

The redesign requires no vault migration, new credentials or changes to launcher services. Public builds retain their provider restrictions.

## Verification

`test/desktop_navigation_test.dart` checks destination callbacks, light and dark themes, missing art, cover density and profile return at 2560 × 1440, 1920 × 1080, 1600 × 900 and 1366 × 768. At smaller desktop widths the Home shortcuts initially stacked while the time summary stayed horizontal. Adjusting the panel breakpoint and top alignment keeps their first rows aligned. The test checks their vertical coordinates.

For visual checks, use a disposable library with independently selected genuine covers and banners. Check both the wide layout and a snapped window. Keep screenshots, test data and private symbols outside tracked source.

## Automatic profiles

`DetailsPage` measures the space left below navigation with `LayoutBuilder`. The banner uses about 40% of that height with a width-based ceiling. Launch actions move below the art when there is insufficient height or text is enlarged. Wide views show ratings and history, playtime and installation, and completion in three columns. Restored windows use two columns or a single reading order with playtime first. The legacy profile size field round-trips for compatibility but no longer drives layout or appears in Settings. Resize tests revisit the same open profile and check that launch and artwork controls remain accessible.

## Scroll performance

Windows Flutter schedules frames using the desktop compositor. Do not impose a fixed refresh rate. In `components.dart`, hover invalidates only the border and favorite control. `VaultGrid` prepares roughly one row of covers ahead of the viewport with bounded cache distance and unchanged decode quality. `StatisticsPage` retains two summaries until the session snapshot changes and replaces the selected summary when its date bounds change. `StatisticsCalendar` requests keep-alive so scrolling away and back need not recreate a year's date controls.

Check performance using Release-mode `FrameTiming` samples during animated scrolling in both directions. Measure build and raster durations separately from frame intervals. A short build does not guarantee that the display presented every frame.

### Windows frame scheduling

On Flutter 3.38.5 the default Windows runner shares the platform message loop with the Dart UI isolate. In a mixed 180 Hz / 74 Hz desktop test even a plain list spent much of its frame time waiting to begin UI work. A separate UI isolate thread cut that wait while the screens, artwork, timing source and monitor stayed the same. This is why Windows selects `UIThreadPolicy::RunOnSeparateThread` in `windows/runner/main.cpp`. Plugins and window messages stay on the platform thread. There is no custom frame timer, frame cap or idle rendering loop.

The engine still consults desktop composition timing. It can produce more frames during motion than the secondary display can present. Flutter timings describe production, not physical presentation. The engine warns that the separate-thread option may go away. Recheck it on SDK upgrades and before adding any Dart FFI code that requires the platform thread.

To verify, run the same Release-mode forward and reverse scrolls in Library and Statistics with the native runner as the only variable. Alternate run order. Check window placement throughout, exclude the scrollbar fade after the scroll, and compare frame spacing, build, raster and vsync overhead. Smoke-test native startup, duplicate-instance handling and graceful shutdown separately.
