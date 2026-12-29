import 'dart:io';
import 'package:flutter/material.dart';
import 'package:gamevault/ui/vault_shell.dart';
import 'package:gamevault/ui/library_pages.dart';
import 'package:gamevault/models/play_session.dart';
import 'profile_actions_test.dart' show ActionTestController;
import 'package:flutter_test/flutter_test.dart';
import 'package:gamevault/ui/desktop_navigation.dart';
import 'package:gamevault/ui/theme.dart';
import 'package:gamevault/models/game.dart';
import 'package:gamevault/ui/components.dart';

void main() {
  testWidgets(
    'Home fits the shortcuts beside playtime at small desktop widths, opens the newest profile and returns',
    (t) async {
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      final c = ActionTestController(Directory.systemTemp)..initialized = true;
      addTearDown(c.dispose);
      final today = DateTime.now();
      for (var i = 0; i < 4; i++) {
        final title = 'Game $i';
        c.games.add(
          VaultGame(
            appId: i + 10,
            title: title,
            installPath: '',
            libraryPath: '',
            status: GameStatus.playing,
          ),
        );
        final end = today.subtract(Duration(days: i));
        c.tracker.sessions.add(
          PlaySession(
            id: 's$i',
            gameId: i + 10,
            title: title,
            startedAt: end.subtract(const Duration(hours: 1)),
            lastObservedAt: end,
            endedAt: end,
            seconds: 3600,
            activeSeconds: 3500,
            daily: {dateKey(end): 3600},
            activeDaily: {dateKey(end): 3500},
          ),
        );
      }
      for (final size in [
        const Size(1366, 768),
        const Size(1600, 900),
        const Size(1920, 1080),
        const Size(2560, 1440),
      ]) {
        t.view.physicalSize = size;
        await t.pumpWidget(
          MaterialApp(
            theme: vaultTheme(Brightness.dark, c.settings.accent),
            home: VaultShell(controller: c),
          ),
        );
        await t.pumpAndSettle();
        final visible = find.descendant(
          of: find.byType(HomePage),
          matching: find.text('Finished'),
        );
        expect(
          t.getTopLeft(visible).dy,
          t.getTopLeft(find.text('In your vault')).dy,
        );
        expect(t.takeException(), isNull);
      }
      await t.tap(find.text('View profile'));
      await t.pumpAndSettle();
      expect(find.text('Game 0'), findsWidgets);
      expect(find.byKey(const ValueKey('profileArtwork')), findsOneWidget);
      final heights = <Size, double>{};
      for (final size in [
        const Size(2560, 1440),
        const Size(1280, 810),
        const Size(1920, 1080),
        const Size(1600, 900),
        const Size(1366, 768),
        const Size(800, 650),
        const Size(1920, 1080),
      ]) {
        t.view.physicalSize = size;
        await t.pumpAndSettle();
        final art = t.getRect(find.byKey(const ValueKey('profileArtwork')));
        expect(art.width, size.width);
        expect(art.height, heights.putIfAbsent(size, () => art.height));
        expect(find.text('Comfortable'), findsNothing);
        expect(find.text('Play Game').hitTestable(), findsOneWidget);
        final time = t.getTopLeft(find.text('Playtime Overview'));
        final history = t.getTopLeft(find.text('Recent sessions'));
        final completion = t.getTopLeft(find.text('HOW LONG TO BEAT'));
        expect(time.dy, lessThan(history.dy));
        if (size.width >= 1900) expect(completion.dx, greaterThan(time.dx));
        if (size.width < 900) expect(completion.dy, greaterThan(history.dy));
        expect(t.takeException(), isNull);
      }
      expect(
        heights[const Size(2560, 1440)]!,
        greaterThan(heights[const Size(1366, 768)]!),
      );
      await t.tap(find.text('Back to library'));
      await t.pumpAndSettle();
      expect(find.byType(HomePage), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    },
  );
  for (final size in [
    const Size(2560, 1440),
    const Size(1920, 1080),
    const Size(1600, 900),
    const Size(1366, 768),
  ]) {
    testWidgets('Desktop navigation and cover density at $size', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final selected = <int>[];
      final entries = List.generate(
        12,
        (i) => VaultGame(
          appId: i + 1,
          title: 'Long title for desktop test $i',
          installPath: '',
          libraryPath: '',
        ),
      );
      for (final mode in Brightness.values) {
        await tester.pumpWidget(
          MaterialApp(
            theme: vaultTheme(mode, const VaultSettings().accent),
            home: Scaffold(
              body: Column(
                children: [
                  DesktopNavigation(
                    page: 1,
                    width: size.width,
                    collapsed: false,
                    onSelect: selected.add,
                    onMenu: () {},
                    onToggle: () {},
                    actions: const SizedBox(width: 120),
                  ),
                  Expanded(
                    child: Padding(
                      padding: EdgeInsets.all(size.width * .023),
                      child: VaultGrid(
                        games: entries,
                        onOpen: (_) {},
                        onFavorite: (_) {},
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final y = tester.getCenter(find.text('Home')).dy;
        for (final item in [
          ...DesktopNavigation.mainLinks,
          ...DesktopNavigation.tools,
        ]) {
          final target = find.byKey(ValueKey('destination-${item.$1}'));
          expect(tester.getCenter(target).dy, closeTo(y, 3));
          await tester.tap(target);
          expect(selected.last, item.$1);
        }
        final storage = find.byKey(const ValueKey('destination-8'));
        final completion = find.byKey(const ValueKey('destination-9'));
        expect(find.text('HowLongToBeat'), findsOneWidget);
        expect(
          tester.getTopRight(storage).dx,
          closeTo(tester.getTopLeft(completion).dx, 1),
        );
        expect(find.byType(Image), findsNothing);
        final tiles = find.byType(GameTile);
        expect(tester.getSize(tiles.first).width, greaterThan(185));
        final columns = size.width >= 1920
            ? 8
            : size.width >= 1600
            ? 7
            : 6;
        expect(
          tester.getTopLeft(tiles.at(columns - 1)).dy,
          tester.getTopLeft(tiles.first).dy,
        );
        expect(
          tester.getTopLeft(tiles.at(columns)).dy,
          greaterThan(tester.getTopLeft(tiles.first).dy),
        );
        expect(tester.takeException(), isNull);
      }
    });
  }
}
