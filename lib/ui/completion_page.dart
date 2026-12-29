import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/completion.dart';
import '../models/game.dart';
import '../models/catalog_score.dart';
import '../models/game_rating.dart';
import '../services/catalog_rank.dart';
import '../services/rating_providers.dart';
import '../services/hltb_completion.dart';
import 'catalog_scores.dart';
import '../services/completion_provider.dart';
import '../state/completion_search.dart';
import '../state/vault_controller.dart';
import 'completion_details.dart';
import 'components.dart';

enum _Mode { search, library, saved }

/// In-memory state belongs to one destination and provider namespace.
class CatalogPageSession {
  String _query = '';
  _Mode _mode = _Mode.search;
  CompletionId? _selection;
  List<CompletionResult> _results = const [];
  int _seenTransfer = 0;
  bool _requiresSelection = false;
}

/// Transfers only human-facing identity between the two discovery pages.
/// Each page retains its own result IDs and never persists this state.
class CatalogDiscovery {
  CatalogIdentity? identity;
  bool? fromScores;
  int revision = 0;

  void select(CompletionReference ref, {required bool forScores}) {
    if (identity == ref.identity && fromScores == forScores) return;
    identity = ref.identity;
    fromScores = forScores;
    revision++;
  }

  void clear() {
    identity = null;
    fromScores = null;
  }
}

class _Listing {
  const _Listing(this.result, {this.game, this.match});
  final CompletionReference? match;
  final CompletionResult result;
  final VaultGame? game;
  CompletionReference get ref => result.reference;
}

class CompletionPage extends StatefulWidget {
  const CompletionPage({
    super.key,
    required this.controller,
    this.forScores = false,
    this.session,
    this.discovery,
  });
  final VaultController controller;
  final bool forScores;
  final CatalogPageSession? session;
  final CatalogDiscovery? discovery;

  @override
  State<CompletionPage> createState() => _CompletionPageState();
}

class _CompletionPageState extends State<CompletionPage> {
  final _input = TextEditingController();
  final _focus = FocusNode();
  late final CompletionSearch _search;
  _Mode _mode = _Mode.search;
  CompletionId? _selected;
  bool _waitingForSubmit = false;
  (CatalogIdentity, int)? _transfer;
  bool _requiresSelection = false;
  VaultController get _vault => widget.controller;
  CompletionProvider get _provider =>
      widget.forScores ? _vault.scoresProvider! : _vault.completionProvider;
  CompletionLibrary get _collection =>
      widget.forScores ? _vault.scores : _vault.completion;
  String get _title => widget.forScores ? 'Game Scores' : 'HowLongToBeat';
  bool get _landing => _mode == _Mode.search && _input.text.trim().isEmpty;

  @override
  void initState() {
    super.initState();
    final session = widget.session;
    _search = CompletionSearch(_provider);
    if (session != null) {
      _mode = session._mode;
      _input.text = session._query;
      _selected = session._selection;
      _requiresSelection = session._requiresSelection;
      if (!_acceptTransfer(session) &&
          _mode == _Mode.search &&
          _input.text.trim().isNotEmpty) {
        if (_provider.requiresSubmit || widget.discovery != null) {
          _search.results = session._results;
          _waitingForSubmit =
              _provider.requiresSubmit && session._results.isEmpty;
        } else {
          _search.submit(_input.text);
        }
      }
    }
    _search.addListener(_changed);
    _loadSavedArtwork();
  }

  CompletionCancellation? _covers;
  void _loadSavedArtwork() {
    _covers?.cancel();
    final scores = _provider;
    if (!widget.forScores ||
        _mode != _Mode.saved ||
        scores is! PersonalScoresProvider) {
      return;
    }
    final cancel = _covers = CompletionCancellation();
    final refs = _listings().map((item) => item.ref).take(16);
    unawaited(
      scores.savedArtwork(refs, cancel).then((changed) {
        if (changed && mounted && !cancel.canceled) setState(() {});
      }),
    );
  }

  bool _acceptTransfer(CatalogPageSession session) {
    final discovery = widget.discovery;
    final incoming = discovery?.identity;
    if (discovery == null ||
        incoming == null ||
        discovery.fromScores == widget.forScores ||
        discovery.revision == session._seenTransfer) {
      return false;
    }
    _mode = _Mode.search;
    final local = exactCatalogMatch(incoming, session._results);
    if (local != null) {
      session._seenTransfer = discovery.revision;
      _search.results = session._results;
      _selected = local.reference.key;
      _requiresSelection = false;
    } else {
      _input.value = TextEditingValue(
        text: incoming.title,
        selection: const TextSelection.collapsed(offset: 0),
      );
      _transfer = (incoming, discovery.revision);
      _requiresSelection = true;
      _selected = null;
      _search.submit(incoming.title, immediate: true);
    }
    return true;
  }

  void _changed() {
    if (!mounted) return;
    if (_mode == _Mode.search && !_search.pending) {
      if (_transfer case (final from, final revision)) {
        final match = exactCatalogMatch(from, _search.results);
        _selected = match?.reference.key;
        _requiresSelection = match == null;
        if (widget.session case final session?) {
          session._seenTransfer = revision;
        }
        _transfer = null;
      } else if (!_requiresSelection &&
          widget.discovery != null &&
          _search.results.isNotEmpty) {
        final chosen =
            _search.results
                .where((result) => result.reference.key == _selected)
                .firstOrNull ??
            _search.results.first;
        _selectDiscovery(chosen.reference);
      }
    }
    setState(() {});
  }

  void _selectDiscovery(CompletionReference reference) {
    widget.discovery?.select(reference, forScores: widget.forScores);
  }

  void _editSearch() {
    _selected = null;
    _transfer = null;
    _requiresSelection = false;
    widget.discovery?.clear();
  }

  @override
  void dispose() {
    if (widget.session case final session?) {
      session._query = _input.text;
      session._mode = _mode;
      session._selection = _selected;
      session._requiresSelection = _requiresSelection;
      if (_provider.requiresSubmit || widget.discovery != null) {
        session._results = _search.results;
      }
    }
    _covers?.cancel();
    _search.dispose();
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _switch(_Mode next) {
    if (_mode == next) return;
    setState(() {
      _mode = next;
      _selected = null;
      _input.clear();
      _waitingForSubmit = false;
      _requiresSelection = false;
      _transfer = null;
    });
    _search.submit('');
    _loadSavedArtwork();
    if (next == _Mode.search) _focus.requestFocus();
  }

  CompletionResult? _savedEstimate(VaultGame game) {
    final match = game.hltb;
    return match == null ? null : completionFromHltbEntry(match);
  }

  CompletionReference? _activeLink(int id) {
    final ref = _collection.links[id];
    return ref != null && _provider.accepts(ref.provider) ? ref : null;
  }

  CompletionResult? _cachedHltb(CompletionReference ref) =>
      ref.provider != 'hltb'
      ? null
      : _vault.games
            .where((game) => '${game.hltb?.id}' == ref.id)
            .map(_savedEstimate)
            .firstOrNull;

  CompletionResult _savedRecord(CompletionReference ref) =>
      _provider.localResult(ref.key) ??
      _cachedHltb(ref) ??
      CompletionResult(
        ref,
        sourceUrl: ref.provider == 'hltb' && int.tryParse(ref.id) != null
            ? Uri.https('howlongtobeat.com', '/game/${ref.id}')
            : null,
      );

  _Listing _local(VaultGame game) {
    final link = _activeLink(game.appId);
    final linked = link == null ? null : _savedRecord(link);
    final estimate = widget.forScores ? null : linked ?? _savedEstimate(game);
    final critic = widget.forScores
        ? _vault.ratings?.rating(game, RatingKind.pcCritic)
        : null;
    final community = widget.forScores
        ? _vault.ratings?.rating(game, RatingKind.community)
        : null;
    return _Listing(
      CompletionResult(
        CompletionReference(
          provider: 'library',
          id: '${game.appId}',
          title: game.title,
          year: int.tryParse(
            RegExp(
                  r'\b(?:19|20)\d{2}\b',
                ).firstMatch(game.release ?? '')?.group(0) ??
                '',
          ),
        ),
        stats: estimate?.stats ?? const {},
        scores: {
          if (critic != null)
            CatalogScoreKind.pcCritic: CatalogScore(
              critic.score,
              critic.source,
            ),
          if (community != null)
            CatalogScoreKind.igdb: CatalogScore(
              community.score,
              community.source,
              count: community.votes,
            ),
        },
        sourceUrl: estimate?.sourceUrl,
        genre: game.genres.firstOrNull ?? estimate?.genre,
        developer: game.developer ?? estimate?.developer,
        coverPath: game.coverPath,
        heroPath: game.profileArtworkPath,
      ),
      game: game,
      match: estimate?.reference,
    );
  }

  List<_Listing> _listings() {
    if (_mode == _Mode.search) {
      return _search.results
          .map(
            (result) =>
                _Listing(_provider.localResult(result.reference.key) ?? result),
          )
          .toList(growable: false);
    }
    final query = normalizeCompletionTitle(_input.text.trim());
    final Iterable<_Listing> items = switch (_mode) {
      _Mode.library => _vault.games.map(_local),
      _Mode.saved =>
        _collection.saved.values
            .where(
              (ref) =>
                  ref.provider != 'igdb-time' &&
                  (ref.provider != 'fixture' ||
                      _provider.access == CompletionAccess.fixture),
            )
            .map((ref) => _Listing(_savedRecord(ref))),
      _Mode.search => const [],
    };
    return items
        .where(
          (item) => normalizeCompletionTitle(
            '${item.ref.title} ${item.ref.edition ?? ''}',
          ).contains(query),
        )
        .toList()
      ..sort(
        (a, b) =>
            a.ref.title.toLowerCase().compareTo(b.ref.title.toLowerCase()),
      );
  }

  bool _bookmarkable(CompletionReference ref) =>
      _collection.saved.containsKey(ref.key) ||
      _provider.canSaveIdentity && _provider.accepts(ref.provider);

  Future<void> _bookmark(CompletionReference ref) async {
    final already = _collection.saved.containsKey(ref.key);
    if (await _vault.toggleCompletionBookmark(
          ref,
          forScores: widget.forScores,
        ) &&
        mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(already ? 'Removed from Saved' : 'Saved to bookmarks'),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  Future<void> _link(CompletionReference ref) async {
    final review = await showDialog<_LinkReview>(
      context: context,
      builder: (_) => _LinkDialog(
        ref: ref,
        games: List.of(_vault.games),
        links: _collection.links,
        forScores: widget.forScores,
      ),
    );
    if (review == null || !mounted) return;
    final saved = await _vault.linkCompletion(
      review.game.appId,
      ref,
      reviewed: review.game,
      reviewedLink: review.link,
      forScores: widget.forScores,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          saved
              ? 'Linked to ${review.game.title}'
              : 'The match could not be saved. Review the profile and try again.',
        ),
        duration: const Duration(seconds: 3),
      ),
    );
  }

  Widget _status() {
    if (_mode != _Mode.search) {
      return CompletionEmpty(
        icon: _mode == _Mode.library
            ? Icons.grid_view_outlined
            : Icons.bookmark_border,
        title: _input.text.trim().isEmpty
            ? _mode == _Mode.library
                  ? 'Your library is empty'
                  : 'No saved games'
            : 'No matches',
        message: _mode == _Mode.library
            ? 'Search all games to find a title outside your library.'
            : 'Bookmark a search result to keep it here.',
      );
    }
    if (_waitingForSubmit) {
      return const CompletionEmpty(
        icon: Icons.search,
        title: 'Search HowLongToBeat',
        message: 'Press Enter or select Search to look up this title.',
      );
    }
    if (_search.pending) {
      return Center(
        child: Semantics(
          label: 'Searching games',
          child: const CircularProgressIndicator(),
        ),
      );
    }
    final failure = _search.failure;
    return switch (failure) {
      CompletionFailure.offline => CompletionEmpty(
        icon: widget.forScores ? Icons.star_half : Icons.cloud_off_outlined,
        title: 'Search is offline',
        message: 'You can still browse your library and bookmarks.',
        action: TextButton(
          onPressed: () => _switch(_Mode.saved),
          child: const Text('View Saved'),
        ),
      ),
      CompletionFailure.rateLimited => CompletionEmpty(
        icon: widget.forScores ? Icons.star_half : Icons.timer_outlined,
        title: 'Search is temporarily limited',
        message:
            'Wait before trying again. Your bookmarks are still available.',
      ),
      CompletionFailure.credentials => CompletionEmpty(
        icon: widget.forScores ? Icons.star_half : Icons.key_off_outlined,
        title: widget.forScores
            ? 'Provider credentials rejected'
            : 'HowLongToBeat denied this request',
        message: widget.forScores
            ? 'Check the personal provider credentials or try another search later.'
            : 'Your library and saved matches are still available.',
      ),
      CompletionFailure.invalidResponse => CompletionEmpty(
        icon: widget.forScores ? Icons.star_half : Icons.info_outline,
        title: 'Unreadable provider response',
        message: 'Try the full game title or try again later.',
        action: TextButton(
          onPressed: () => _search.submit(_input.text, immediate: true),
          child: const Text('Try again'),
        ),
      ),
      CompletionFailure.unavailable => CompletionEmpty(
        icon: widget.forScores ? Icons.star_half : Icons.info_outline,
        title: 'Search unavailable',
        message: _provider.canSearch
            ? 'The provider could not respond.'
            : widget.forScores
            ? 'Configure a personal RAWG or IGDB account to search.'
            : 'Independent search requires an authorized provider.',
        action: TextButton(
          onPressed: _provider.canSearch
              ? () => _search.submit(_input.text, immediate: true)
              : () => _switch(_Mode.library),
          child: Text(_provider.canSearch ? 'Try again' : 'Browse Library'),
        ),
      ),
      null => CompletionEmpty(
        icon: widget.forScores ? Icons.star_half : Icons.search,
        title: 'No matches',
        message: 'Try a different title or edition.',
      ),
    };
  }

  Widget _row(_Listing item, CompletionId? selected, Duration motion) {
    final ref = item.ref;
    final theme = Theme.of(context);
    final color = theme.colorScheme;
    final active = ref.key == selected;
    final actionRef = item.match ?? ref;
    final saved = _collection.saved.containsKey(actionRef.key);
    final meta = [
      if (ref.year != null) '${ref.year}',
      if (ref.edition != null) ref.edition!,
      if (item.game != null) item.game!.status.label,
    ].join(' · ');
    return TweenAnimationBuilder<double>(
      key: ValueKey(ref.key),
      tween: Tween(begin: motion == Duration.zero ? 1 : 0, end: 1),
      duration: motion,
      curve: Curves.easeOut,
      builder: (_, opacity, child) => Opacity(
        opacity: opacity,
        child: Transform.translate(
          offset: Offset(0, 5 * (1 - opacity)),
          child: child,
        ),
      ),
      child: Material(
        color: active
            ? Color.alphaBlend(
                color.primary.withValues(alpha: .11),
                color.surfaceContainer,
              )
            : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(
            color: active
                ? color.primary.withValues(alpha: .58)
                : Colors.transparent,
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () => setState(() {
                  _selected = ref.key;
                  _requiresSelection = false;
                  if (_mode != _Mode.library) _selectDiscovery(ref);
                }),
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: SizedBox(
                          width: 48,
                          height: 68,
                          child: GameArtwork(
                            title: ref.title,
                            path: item.result.coverPath,
                            url: item.result.coverUrl,
                            presentation: item.game?.artwork?.coverDisplay,
                            showFallbackTitle: false,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(ref.title, style: theme.textTheme.titleMedium),
                            if (meta.isNotEmpty)
                              Text(meta, style: theme.textTheme.bodySmall),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (_bookmarkable(actionRef))
              IconButton(
                tooltip: saved
                    ? 'Remove ${ref.title} from Saved'
                    : 'Save ${ref.title}',
                onPressed: () => _bookmark(actionRef),
                color: saved ? color.primary : color.onSurfaceVariant,
                icon: Icon(
                  saved ? Icons.bookmark : Icons.bookmark_border,
                  size: 19,
                ),
              ),
            const SizedBox(width: 4),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final motion = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 205);
    final items = _listings();
    final item =
        items.where((g) => g.ref.key == _selected).firstOrNull ??
        (_requiresSelection ? null : items.firstOrNull);
    final explicitSearch = _mode == _Mode.search && _provider.requiresSubmit;
    void submitLookup() {
      _waitingForSubmit = false;
      _search.submit(_input.text, immediate: true);
    }

    final input = TextField(
      key: const ValueKey('completion-search-input'),
      focusNode: _focus,
      controller: _input,
      autofocus: true,
      onChanged: (value) {
        if (_mode == _Mode.search && widget.discovery != null) _editSearch();
        if (explicitSearch) {
          _waitingForSubmit = value.trim().isNotEmpty;
          _search.submit('');
        } else if (_mode == _Mode.search) {
          _search.submit(value);
        } else {
          setState(() {});
        }
      },
      onSubmitted: (value) {
        if (explicitSearch && _waitingForSubmit) {
          submitLookup();
        } else if (!explicitSearch &&
            _mode == _Mode.search &&
            _search.pending) {
          _search.submit(value, immediate: true);
        }
      },
      decoration: InputDecoration(
        hintText: switch (_mode) {
          _Mode.search => 'Search all games',
          _Mode.library => 'Search your library',
          _Mode.saved => 'Search saved games',
        },
        prefixIcon: const Icon(Icons.search),
        suffixIcon: _input.text.isEmpty
            ? (MediaQuery.sizeOf(context).width >= 700
                  ? Center(
                      widthFactor: 1.55,
                      child: Text('Ctrl K', style: theme.textTheme.bodySmall),
                    )
                  : null)
            : explicitSearch && _waitingForSubmit
            ? IconButton(
                tooltip: 'Search HowLongToBeat',
                icon: const Icon(Icons.search),
                onPressed: submitLookup,
              )
            : IconButton(
                tooltip: 'Clear search',
                icon: const Icon(Icons.close),
                onPressed: () {
                  _input.clear();
                  if (_mode == _Mode.search && widget.discovery != null) {
                    _editSearch();
                  }
                  _waitingForSubmit = false;
                  _search.submit('');
                  _focus.requestFocus();
                },
              ),
      ),
    );
    final segments = Wrap(
      alignment: _landing ? WrapAlignment.center : WrapAlignment.spaceBetween,
      spacing: 4,
      children: [
        for (final (mode, icon, title) in const [
          (_Mode.search, Icons.search, 'Search'),
          (_Mode.library, Icons.grid_view_outlined, 'Library'),
          (_Mode.saved, Icons.bookmark_border, 'Saved'),
        ])
          Semantics(
            selected: _mode == mode,
            child: TextButton.icon(
              key: ValueKey('completion-mode-${mode.name}'),
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(
                  horizontal: 7,
                  vertical: 12,
                ),
                foregroundColor: _mode == mode
                    ? colors.primary
                    : colors.onSurfaceVariant,
                side: _mode == mode
                    ? BorderSide(color: colors.primary.withValues(alpha: .5))
                    : null,
              ),
              onPressed: () => _switch(mode),
              icon: Icon(icon, size: 16),
              label: Text(title),
            ),
          ),
      ],
    );
    final selected = item != null;
    final ref = item?.ref;
    final game = item?.game;
    final linked = game == null ? null : _activeLink(game.appId);
    final actionRef = item?.match ?? ref;
    final steam = widget.forScores && game != null
        ? RatingTarget.fromGame(game)
        : null;
    final source = game != null
        ? (linked?.provider == _provider.id
              ? '${_provider.label} · ${linked!.title}'
              : linked?.provider ??
                    (game.hltb != null ? 'HowLongToBeat · saved match' : null))
        : ref?.provider == _provider.id
        ? _provider.label
        : ref?.provider;
    final details = AnimatedSwitcher(
      duration: motion,
      layoutBuilder: (current, previous) => Stack(
        fit: StackFit.expand,
        children: [
          ...previous.map((old) => IgnorePointer(child: old)),
          ?current,
        ],
      ),
      child: selected
          ? CompletionDetails(
              key: ValueKey(ref!.key),
              result: item.result,
              game: game,
              motion: motion,
              source: source,
              scoresProvider: widget.forScores ? _provider : null,
              completionProvider: !widget.forScores && _provider.requiresSubmit
                  ? _provider
                  : null,
              onCompletionLoaded: () {
                if (mounted) setState(() {});
              },
              completionLookup: _mode == _Mode.library ? linked : ref,
              scoreLink: widget.forScores ? linked : null,
              scoreLookup: widget.forScores && linked == null && game != null
                  ? CompletionReference(
                      provider: steam == null ? 'score-local' : 'score-steam',
                      id: '${steam?.steamId ?? game.appId}',
                      title: steam?.title ?? game.title,
                      year: ref.year,
                    )
                  : null,
              saved: _collection.saved.containsKey(actionRef!.key),
              onSave: _bookmarkable(actionRef)
                  ? () => _bookmark(actionRef)
                  : null,
              onLink:
                  _provider.canSaveIdentity &&
                      _provider.accepts(actionRef.provider) &&
                      (actionRef.provider != 'hltb' ||
                          _provider.requiresSubmit ||
                          _cachedHltb(actionRef) != null)
                  ? () => _link(actionRef)
                  : null,
              linked: _collection.links.values.any(
                (link) => link.key == actionRef.key,
              ),
            )
          : CompletionEmpty(
              key: const ValueKey('completion-no-selection'),
              icon: widget.forScores ? Icons.star_half : Icons.timer_outlined,
              title: _requiresSelection && items.isNotEmpty
                  ? 'Choose the matching edition'
                  : 'Choose a game',
              message: _requiresSelection && items.isNotEmpty
                  ? 'Select the matching game from the results.'
                  : widget.forScores
                  ? 'Artwork and scores will appear here.'
                  : 'Artwork and completion times will appear here.',
            ),
    );
    final sourceRow =
        widget.forScores && _mode == _Mode.search && items.isNotEmpty;
    final results = items.isEmpty
        ? _status()
        : ListView.builder(
            key: PageStorageKey(_mode),
            padding: EdgeInsets.zero,
            itemCount: items.length + (sourceRow ? 1 : 0),
            itemBuilder: (_, i) {
              if (sourceRow && i == 0) {
                final rawg = items.any(
                  (row) => row.ref.provider == 'score-rawg',
                );
                final igdb = items.any(
                  (row) =>
                      row.ref.provider == 'score-igdb' ||
                      row.result.artworkSource?.host == 'www.igdb.com',
                );
                if (rawg && igdb) {
                  return Wrap(
                    children: [
                      CatalogSourceLink(
                        url: Uri.https('rawg.io'),
                        label: 'RAWG',
                      ),
                      CatalogSourceLink(
                        url: Uri.https('www.igdb.com'),
                        label: 'IGDB',
                      ),
                    ],
                  );
                }
                return CatalogSourceLink(
                  url: Uri.https(rawg ? 'rawg.io' : 'www.igdb.com'),
                  label: rawg ? 'Catalog · RAWG' : 'Catalog · IGDB',
                );
              }
              final entry = items[sourceRow ? i - 1 : i];
              return Padding(
                key: ValueKey(entry.ref.key),
                padding: const EdgeInsets.only(bottom: 4),
                child: _row(entry, ref?.key, motion),
              );
            },
          );
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyK, control: true):
            _focus.requestFocus,
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (_focus.hasFocus) {
            _input.clear();
            _waitingForSubmit = false;
            if (_mode == _Mode.search && widget.discovery != null) {
              _editSearch();
            }
            _search.submit('');
          }
        },
      },
      child: LayoutBuilder(
        builder: (context, box) {
          final compact = box.maxWidth < 790;
          final gap = compact ? 12.0 : 24.0;
          final rail = compact
              ? box.maxWidth
              : (box.maxWidth * .265).clamp(280.0, 580.0);
          final head = motion == Duration.zero
              ? Duration.zero
              : const Duration(milliseconds: 190);
          final fieldWidth = math.min(box.maxWidth, 650.0);
          final start = (box.maxHeight * .57)
              .clamp(0.0, math.max(0.0, box.maxHeight - 134))
              .toDouble();
          return Stack(
            children: [
              if (_landing) ...[
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: RadialGradient(
                        center: const Alignment(0, -.18),
                        radius: .62,
                        colors: [
                          colors.primary.withValues(alpha: .1),
                          colors.surface.withValues(alpha: 0),
                        ],
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: (box.maxWidth - fieldWidth) / 2,
                  right: (box.maxWidth - fieldWidth) / 2,
                  bottom: box.maxHeight - start + 25,
                  child: _Intro(
                    title: _title,
                    scores: widget.forScores,
                    providerAvailable: _provider.canSearch,
                    preview: _provider.access == CompletionAccess.fixture,
                  ),
                ),
              ] else ...[
                Positioned(
                  left: 1,
                  right: 1,
                  top: 0,
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          _title,
                          style: compact
                              ? theme.textTheme.headlineMedium
                              : theme.textTheme.headlineLarge,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (_provider.access == CompletionAccess.fixture)
                        const Tooltip(
                          message:
                              'Completion statistics are simulated for this isolated candidate.',
                          child: Icon(Icons.science_outlined),
                        ),
                    ],
                  ),
                ),
                Positioned(
                  left: compact ? 0 : rail + gap,
                  right: 0,
                  top: compact ? 268 : 63,
                  bottom: 0,
                  child: details,
                ),
              ],
              AnimatedPositioned(
                duration: head,
                curve: Curves.easeOutCubic,
                top: _landing ? start : 63,
                left: _landing ? (box.maxWidth - fieldWidth) / 2 : 0,
                width: _landing ? fieldWidth : rail,
                height: _landing
                    ? 130
                    : compact
                    ? 193
                    : math.max(130.0, box.maxHeight - 63),
                child: Material(
                  color: _landing
                      ? Colors.transparent
                      : colors.surfaceContainer,
                  borderRadius: BorderRadius.circular(15),
                  clipBehavior: Clip.antiAlias,
                  shape: null,
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: _landing ? 1 : 12,
                      vertical: _landing ? 1 : 10,
                    ),
                    child: Column(
                      children: [
                        input,
                        const SizedBox(height: 5),
                        segments,
                        if (!_landing) ...[
                          const Divider(height: 8),
                          Expanded(child: results),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Intro extends StatelessWidget {
  const _Intro({
    required this.preview,
    required this.title,
    required this.scores,
    required this.providerAvailable,
  });
  final bool preview, scores, providerAvailable;
  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: 88,
          child: Stack(
            alignment: Alignment.center,
            children: [
              SizedBox(
                width: 330,
                height: 55,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border.all(
                      color: scheme.primary.withValues(alpha: .19),
                    ),
                    borderRadius: BorderRadius.circular(100),
                  ),
                ),
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: scheme.surfaceContainer,
                  border: Border.all(
                    color: scheme.primary.withValues(alpha: .5),
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(15),
                  child: Icon(
                    scores ? Icons.star_half : Icons.timer_outlined,
                    color: scheme.primary,
                    size: 46,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        Text(
          title,
          style: theme.textTheme.headlineLarge,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        Text(
          scores
              ? (providerAvailable
                    ? 'Search for critic and community scores, including games outside your library.'
                    : 'Library scores remain available. Connect a personal RAWG or IGDB account to search.')
              : preview
              ? 'Search the sample catalog, including games outside your library.'
              : providerAvailable
              ? 'Search HowLongToBeat for games inside or outside your library.'
              : 'View saved HowLongToBeat matches in Library or Saved.',
          style: theme.textTheme.bodyMedium,
          textAlign: TextAlign.center,
        ),
        if (!scores && !preview)
          CatalogSourceLink(
            url: Uri.https('howlongtobeat.com'),
            label: 'Open HowLongToBeat',
          ),
        if (preview) ...[
          const SizedBox(height: 8),
          Text('Synthetic preview data', style: theme.textTheme.bodySmall),
        ],
      ],
    );
  }
}

typedef _LinkReview = ({VaultGame game, CompletionId? link});

class _LinkDialog extends StatefulWidget {
  const _LinkDialog({
    required this.ref,
    required this.games,
    required this.links,
    required this.forScores,
  });
  final CompletionReference ref;
  final List<VaultGame> games;
  final Map<int, CompletionReference> links;
  final bool forScores;

  @override
  State<_LinkDialog> createState() => _LinkDialogState();
}

class _LinkDialogState extends State<_LinkDialog> {
  VaultGame? target;

  @override
  Widget build(BuildContext context) {
    final ref = widget.ref;
    final game = target;
    final existing = widget.links[game?.appId];
    final legacy = widget.forScores ? null : game?.hltb;
    final same = existing?.key == ref.key;
    String describe(CompletionReference item) => [
      item.title,
      if (item.edition != null) item.edition!,
      if (item.year != null) '${item.year}',
    ].join(' · ');
    return AlertDialog(
      title: const Text('Link to library'),
      scrollable: true,
      content: SizedBox(
        width: 460,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.games.isEmpty
                  ? 'No profiles in My Library.'
                  : 'Choose which profile should receive this completion match.',
            ),
            const SizedBox(height: 14),
            if (widget.games.isNotEmpty)
              DropdownButtonFormField<int>(
                key: const ValueKey('completion-link-target'),
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Game in My Library',
                ),
                items: [
                  for (final available in widget.games)
                    DropdownMenuItem(
                      value: available.appId,
                      child: Text(
                        '${available.title} · ${available.source.name.toUpperCase()} ${available.appId}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (id) => setState(
                  () => target = widget.games
                      .where((g) => g.appId == id)
                      .firstOrNull,
                ),
              ),
            const SizedBox(height: 18),
            if (existing != null)
              Text('Current standalone match\n${describe(existing)}'),
            if (legacy != null) ...[
              const SizedBox(height: 8),
              Text(
                'Saved HowLongToBeat profile match\n${legacy.title} · #${legacy.id}',
              ),
            ],
            const Divider(),
            Text('Selected result\n${describe(ref)}'),
            if (game != null) ...[
              const SizedBox(height: 10),
              Text(
                same
                    ? 'This result is already linked.'
                    : widget.forScores
                    ? 'Check the edition before confirming. The profile’s existing ratings are preserved.'
                    : 'Check the exact edition before confirming. The existing profile estimate stays available.',
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: game == null || same
              ? null
              : () => Navigator.pop(context, (game: game, link: existing?.key)),
          child: Text(existing == null ? 'Link game' : 'Replace match'),
        ),
      ],
    );
  }
}
