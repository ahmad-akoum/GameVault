import 'dart:async';
import 'dart:io';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gamevault/models/completion.dart';
import 'package:gamevault/models/game.dart';
import 'package:gamevault/services/completion_fixture.dart';
import 'package:gamevault/services/completion_provider.dart';
import 'package:gamevault/services/local_store.dart';
import 'package:gamevault/services/steam_scanner.dart';
import 'package:gamevault/services/vault_backup.dart';
import 'package:gamevault/services/vault_restore.dart';
import 'package:gamevault/state/completion_search.dart';
import 'package:gamevault/state/vault_controller.dart';
import 'package:gamevault/ui/completion_details.dart';
import 'package:gamevault/ui/completion_page.dart';
import 'package:gamevault/ui/theme.dart';
import 'package:gamevault/ui/vault_shell.dart';
import 'package:path/path.dart' as p;

import 'services_test.dart' show TestMetadata, TestHltb, fixtureDirectory;

final original = VaultGame(
  appId: 624,
  title: 'Elden Ring',
  installPath: '',
  libraryPath: '',
  hltb: const HltbEntry(id: 41, title: 'Elden Ring profile match', main: 81),
  hltbState: HltbState.matched,
);
const independent = CompletionReference(
  provider: 'fixture',
  id: '2358720',
  title: 'Black Myth: Wukong',
);
const firstMatch = CompletionReference(
  provider: 'fixture',
  id: 'elden-expansion',
  title: 'Shadow of the Erdtree',
  edition: 'Expansion',
);
const replacement = CompletionReference(
  provider: 'fixture',
  id: '1245620',
  title: 'Elden Ring',
  edition: 'Base game',
);

VaultController vault(LocalStore store, CompletionProvider provider) =>
    VaultController(
      store: store,
      scanner: SteamScanner(installationRoots: () async => []),
      metadata: TestMetadata(),
      hltb: TestHltb(),
      completionProvider: provider,
    );

Finder get input => find.byKey(const ValueKey('completion-search-input'));
Finder mode(String name) => find.byKey(ValueKey('completion-mode-$name'));
Finder card(String name) => find.byKey(ValueKey('completion-card-$name'));
Finder textIn(Finder parent, String text) =>
    find.descendant(of: parent, matching: find.text(text));

class _ControlledSearch extends CompletionProvider {
  final jobs =
      <String, (CompletionCancellation, Completer<List<CompletionResult>>)>{};
  @override
  String get id => 'fixture';
  @override
  String get label => 'Synthetic';
  @override
  CompletionAccess get access => CompletionAccess.fixture;
  @override
  bool get canSaveIdentity => true;
  @override
  Future<List<CompletionResult>> search(
    String title,
    CompletionCancellation cancellation,
  ) {
    final reply = Completer<List<CompletionResult>>();
    jobs[title] = (cancellation, reply);
    return reply.future;
  }
}

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(Directory.systemTemp);
  @override
  Future<void> save(
    List<VaultGame> games,
    VaultSettings settings, {
    List<Map<String, dynamic>> sessions = const [],
    CompletionLibrary? completion,
    CompletionLibrary? scores,
  }) async {}
}

void main() {
  late Directory temp;
  setUp(
    () async =>
        temp = await Directory.systemTemp.createTemp('completion-test-'),
  );
  tearDown(() async => temp.delete(recursive: true));

  test(
    'production has no completion search provider, even with a fixture supplied',
    () async {
      final fixture = FixtureCompletionProvider(temp);
      for (final (candidate, preview, isolated) in [
        (false, false, false),
        (false, true, true),
        (true, false, true),
        (true, true, false),
      ]) {
        final provider = completionProviderFor(
          candidate: candidate,
          preview: preview,
          isolatedVault: isolated,
          fixture: fixture,
        );
        expect(provider.canSearch, false);
        expect(provider.accepts('hltb'), true);
        expect(provider.accepts('fixture'), false);
      }
      expect(
        completionProviderFor(
          candidate: true,
          preview: true,
          isolatedVault: true,
          fixture: fixture,
        ),
        same(fixture),
      );
      expect(await isCompletionPreviewVault(temp), false);
      await File(
        p.join(temp.path, 'completion-preview.marker'),
      ).writeAsString(completionPreviewMarker);
      expect(await isCompletionPreviewVault(temp), true);
    },
  );

  test(
    'fixture resolves title and distinct editions and carries no live source URLs',
    () async {
      final provider = FixtureCompletionProvider(temp);
      final games = await provider.search('Skyrim', CompletionCancellation());
      expect(games.map((g) => g.reference.edition), [
        'Special Edition',
        'Base game',
      ]);
      expect(games.map((g) => g.reference.key).toSet(), hasLength(2));
      expect(games.every((g) => g.sourceUrl == null), true);
      expect(completionDuration(Duration.zero), '0s');
      expect(completionDuration(null), 'N/A');
      expect(const CompletionStats(submissions: 0).submissions, 0);
    },
  );

  testWidgets('debounces, aborts stale requests, and discards late replies', (
    t,
  ) async {
    final provider = _ControlledSearch();
    final search = CompletionSearch(provider);
    search.submit('E');
    await t.pump(const Duration(milliseconds: 220));
    search.submit('Elden');
    await t.pump(const Duration(milliseconds: 279));
    expect(provider.jobs, isEmpty);
    await t.pump(const Duration(milliseconds: 1));
    final old = provider.jobs['Elden']!;
    search.submit('Black Myth');
    expect(old.$1.canceled, true);
    await t.pump(const Duration(milliseconds: 280));
    provider.jobs['Black Myth']!.$2.complete([
      const CompletionResult(independent),
    ]);
    await t.pump();
    old.$2.complete([const CompletionResult(replacement)]);
    await t.pump();
    expect(search.results.single.reference.key, independent.key);
    search.submit(' ', immediate: true);
    expect(search.results, isEmpty);
    search.submit('Again', immediate: true);
    search.dispose();
    expect(provider.jobs['Again']!.$1.canceled, true);
    provider.jobs['Again']!.$2.completeError(CompletionFailure.offline);
    await t.pump();
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'offline, throttled and general errors never read as empty success',
    (t) async {
      final provider = _ControlledSearch();
      final search = CompletionSearch(provider);
      addTearDown(search.dispose);
      for (final error in CompletionFailure.values) {
        search.submit(error.name, immediate: true);
        provider.jobs[error.name]!.$2.completeError(error);
        await t.pump();
        expect(search.pending, false);
        expect(search.failure, error);
        expect(search.results, isEmpty);
      }
    },
  );

  test(
    'explicit links, restart and portable backup/restore preserve profile data',
    () async {
      final root = await fixtureDirectory();
      addTearDown(() => root.delete(recursive: true));
      final store = LocalStore(await root.createTemp('source-'));
      const settings = VaultSettings(accent: 0xff33ee22);
      final provider = FixtureCompletionProvider(store.artwork);
      await store.save([original], settings);
      final v3Bytes = await store.file.readAsBytes();
      final c = vault(store, provider);
      await c.initialize();
      expect(c.completion.isEmpty, true);
      expect(await c.toggleCompletionBookmark(independent), true);
      expect(c.games, hasLength(1));
      final reviewed = c.game(original.appId)!;
      expect(
        await c.linkCompletion(
          reviewed.appId,
          firstMatch,
          reviewed: reviewed,
          reviewedLink: null,
        ),
        true,
      );
      expect(
        await c.linkCompletion(
          reviewed.appId,
          replacement,
          reviewed: reviewed,
          reviewedLink: null,
        ),
        false,
      );
      expect(
        await c.linkCompletion(
          reviewed.appId,
          replacement,
          reviewed: reviewed,
          reviewedLink: firstMatch.key,
        ),
        true,
      );
      expect(c.game(original.appId)!.hltb!.main, 81);
      await c.shutdown();
      c.dispose();
      final raw =
          jsonDecode(await store.file.readAsString()) as Map<String, dynamic>;
      expect(raw['version'], 4);
      final migrated = File('${store.file.path}.pre-v4-backup');
      expect(await migrated.readAsBytes(), v3Bytes);
      final after = await store.load();
      expect(after.completion.saved.keys.single, independent.key);
      expect(after.completion.links[original.appId]?.key, replacement.key);
      expect(after.settings.accent, settings.accent);
      expect((raw['completion'] as Map).keys, ['saved', 'links']);

      final service = VaultBackup(
        store,
        appVersion: '3.0.0+35',
        validateArtwork: false,
      );
      final backup = await service.capture(
        await root.createTemp('backup-'),
        BackupKind.manual,
        'fixture',
      );
      final dest = LocalStore(await root.createTemp('restored-'));
      final restore = VaultRestore(
        VaultBackup(dest, appVersion: '3.0.0+35', validateArtwork: false),
        Directory(p.join(dest.directory.path, '.gamevault-data')),
      );
      await restore.queue(backup);
      expect(await restore.applyOnStartup(), contains('Backup restored'));
      final restored = await dest.load();
      expect(restored.completion.links[original.appId]?.key, replacement.key);
      expect(restored.completion.saved.keys.single, independent.key);
      expect(restored.games.single.hltb?.id, 41);
      expect(restored.settings.accent, settings.accent);
      final reopened = vault(dest, provider);
      await reopened.initialize();
      await reopened.remove(original.appId);
      expect(reopened.completion.links, isEmpty);
      expect(reopened.completion.saved.keys.single, independent.key);
      await reopened.shutdown();
      reopened.dispose();
    },
  );

  testWidgets('empty entry, independent search, saved and library navigation', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1920, 1080);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final c = vault(_MemoryStore(), FixtureCompletionProvider(temp))
      ..initialized = true
      ..games = [original];
    addTearDown(c.dispose);
    await t.pumpWidget(
      MaterialApp(
        home: Material(
          child: ListenableBuilder(
            listenable: c,
            builder: (_, _) => VaultShell(controller: c),
          ),
        ),
      ),
    );
    await t.tap(find.byKey(const ValueKey('destination-9')));
    await t.pumpAndSettle();
    expect(find.byType(CompletionDetails), findsNothing);
    await t.enterText(input, 'Black Myth');
    await t.pump(const Duration(milliseconds: 280));
    await t.pumpAndSettle();
    expect(find.text('Black Myth: Wukong'), findsNWidgets(2));
    await t.tap(find.text('Save game'));
    await t.pumpAndSettle();
    await t.tap(mode('saved'));
    await t.pumpAndSettle();
    expect(find.text('Black Myth: Wukong'), findsNWidgets(2));
    await t.tap(mode('library'));
    await t.pumpAndSettle();
    expect(find.text('Black Myth: Wukong'), findsNothing);
    expect(find.text('Elden Ring'), findsNWidgets(2));
    await t.tap(mode('search'));
    await t.pumpAndSettle();
    expect(find.byType(CompletionDetails), findsNothing);
    expect(c.games, hasLength(1));
  });

  testWidgets(
    'link dialog requires explicit target, respects Cancel and reviews replacement',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1440, 900);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final c = vault(_MemoryStore(), FixtureCompletionProvider(temp))
        ..games = [original]
        ..completion = const CompletionLibrary().link(
          original.appId,
          firstMatch,
        );
      addTearDown(c.dispose);
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListenableBuilder(
              listenable: c,
              builder: (_, _) => CompletionPage(controller: c),
            ),
          ),
        ),
      );
      await t.enterText(input, 'Elden Ring');
      await t.pump(const Duration(milliseconds: 280));
      await t.pumpAndSettle();
      Future<void> choose() async {
        await t.tap(textIn(find.byType(CompletionDetails), 'Link to library'));
        await t.pumpAndSettle();
        expect(
          t
              .widget<FilledButton>(
                find.widgetWithText(FilledButton, 'Link game'),
              )
              .onPressed,
          isNull,
        );
        await t.tap(find.byKey(const ValueKey('completion-link-target')));
        await t.pumpAndSettle();
        await t.tap(find.text('Elden Ring · STEAM 624').last);
        await t.pumpAndSettle();
        expect(find.textContaining('Current standalone match'), findsOneWidget);
        expect(
          find.textContaining('Saved HowLongToBeat profile match'),
          findsOneWidget,
        );
      }

      await choose();
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(c.completion.links[original.appId]?.key, firstMatch.key);
      await choose();
      await t.tap(find.text('Replace match'));
      await t.pumpAndSettle();
      expect(c.completion.links[original.appId]?.key, replacement.key);
      expect(c.game(original.appId)?.hltb?.main, 81);
    },
  );

  testWidgets(
    'cards render at target sizes in both themes and respect reduced motion',
    (t) async {
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      final fixture = FixtureCompletionProvider(temp);
      final result = fixture.localResult(replacement.key)!;
      for (final (size, theme) in [
        (const Size(2560, 1440), Brightness.dark),
        (const Size(1920, 1080), Brightness.dark),
        (const Size(1600, 900), Brightness.light),
        (const Size(1366, 768), Brightness.dark),
        (const Size(1110, 650), Brightness.light),
        (const Size(580, 650), Brightness.dark),
      ]) {
        t.view.physicalSize = size;
        await t.pumpWidget(
          MaterialApp(
            key: ValueKey(size),
            theme: vaultTheme(theme, const VaultSettings().accent),
            home: Scaffold(
              body: CompletionDetails(
                result: result,
                motion: Duration.zero,
                saved: false,
                linked: false,
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        for (final name in ['main', 'extras', 'complete']) {
          final ink = find.descendant(
            of: card(name),
            matching: find.byType(InkWell),
          );
          await t.ensureVisible(ink);
          await t.pumpAndSettle();
          await t.tap(ink);
          await t.pumpAndSettle();
          expect(textIn(card(name), 'Submissions'), findsOneWidget);
        }
        expect(find.text('1,824 players'), findsOneWidget);
        expect(find.text('2,160 players'), findsOneWidget);
        expect(find.text('903 players'), findsOneWidget);
        expect(
          t
              .widgetList<TweenAnimationBuilder<double>>(
                find.byType(TweenAnimationBuilder<double>),
              )
              .every((item) => item.duration == Duration.zero),
          true,
        );
        expect(t.takeException(), isNull, reason: '$size $theme');
      }
    },
  );

  testWidgets('keyboard activation reveals missing stats and retains zeroes', (
    t,
  ) async {
    t.view.physicalSize = const Size(1600, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    const result = CompletionResult(
      replacement,
      stats: {
        CompletionCategory.main: CompletionStats(
          average: Duration.zero,
          submissions: 0,
        ),
      },
    );
    await t.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: CompletionDetails(
            result: result,
            motion: Duration(milliseconds: 205),
            saved: false,
            linked: false,
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(find.text('0 players'), findsOneWidget);
    expect(textIn(card('main'), '0s'), findsNWidgets(2));
    expect(textIn(card('main'), 'N/A'), findsNWidgets(3));
    await t.sendKeyEvent(LogicalKeyboardKey.space);
    await t.pumpAndSettle();
    expect(find.text('0 players'), findsNothing);
  });
  testWidgets(
    'Library uses profile release metadata even when linked to an expansion',
    (t) async {
      t.view.physicalSize = const Size(1366, 768);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final local = VaultGame(
        appId: 1245620,
        title: 'Elden Ring',
        installPath: '',
        libraryPath: '',
        release: '25 Feb, 2022',
      );
      final c = vault(_MemoryStore(), FixtureCompletionProvider(temp))
        ..games = [local]
        ..completion = const CompletionLibrary().link(1245620, firstMatch);
      addTearDown(c.dispose);
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(body: CompletionPage(controller: c)),
        ),
      );
      await t.tap(mode('library'));
      await t.pumpAndSettle();
      expect(find.text('2024 · Expansion'), findsNothing);
      expect(find.textContaining('2022'), findsWidgets);
      expect(
        find.text('Synthetic preview data · Shadow of the Erdtree'),
        findsOneWidget,
      );
      expect(t.takeException(), isNull);
    },
  );
}
