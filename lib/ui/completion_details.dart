import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/completion.dart';
import '../models/game.dart';
import '../services/windows_games.dart';
import 'components.dart';
import 'catalog_scores.dart';
import '../services/completion_provider.dart';

class CompletionEmpty extends StatelessWidget {
  const CompletionEmpty({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.action,
  });
  final IconData icon;
  final String title, message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 32, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(height: 12),
            Text(
              title,
              style: theme.textTheme.titleLarge,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Text(
              message,
              style: theme.textTheme.bodySmall,
              textAlign: TextAlign.center,
            ),
            ?action,
          ],
        ),
      ),
    );
  }
}

String completionDuration(Duration? value) {
  if (value == null) return 'N/A';
  if (value.inMinutes == 0) return '${value.inSeconds}s';
  final hours = value.inHours;
  final minutes = value.inMinutes.remainder(60);
  return [if (hours > 0) '${hours}h', if (minutes > 0) '${minutes}m'].join(' ');
}

class CompletionDetails extends StatefulWidget {
  const CompletionDetails({
    super.key,
    required this.result,
    required this.motion,
    required this.saved,
    required this.linked,
    this.game,
    this.source,
    this.onSave,
    this.onLink,
    this.scoresProvider,
    this.scoreLink,
    this.scoreLookup,
    this.completionProvider,
    this.completionLookup,
    this.onCompletionLoaded,
  });

  final CompletionResult result;
  final VaultGame? game;
  final Duration motion;
  final String? source;
  final bool saved, linked;
  final VoidCallback? onSave, onLink;
  final CompletionProvider? scoresProvider;
  final CompletionReference? scoreLink, scoreLookup;
  final CompletionProvider? completionProvider;
  final CompletionReference? completionLookup;
  final VoidCallback? onCompletionLoaded;

  @override
  State<CompletionDetails> createState() => _CompletionDetailsState();
}

class _CompletionDetailsState extends State<CompletionDetails> {
  final _expanded = <CompletionCategory>{};
  CompletionResult? _resolvedScore;
  CompletionResult? _resolvedCompletion;
  CompletionCancellation? _completionRequest;
  CompletionCancellation? _statsRequest;
  Map<CompletionCategory, CompletionStats> _details = const {};

  @override
  void initState() {
    super.initState();
    _resolveCompletion();
    _loadStatistics();
  }

  @override
  void didUpdateWidget(covariant CompletionDetails oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.completionProvider != widget.completionProvider ||
        oldWidget.completionLookup?.key != widget.completionLookup?.key ||
        oldWidget.game?.hltb?.id != widget.game?.hltb?.id) {
      _statsRequest?.cancel();
      _details = const {};
      _loadStatistics();
    }
    if (oldWidget.completionLookup?.key != widget.completionLookup?.key ||
        oldWidget.completionProvider != widget.completionProvider) {
      _completionRequest?.cancel();
      _completionRequest = null;
      _resolvedCompletion = null;
      _resolveCompletion();
    }
  }

  @override
  void dispose() {
    _completionRequest?.cancel();
    _statsRequest?.cancel();
    super.dispose();
  }

  Future<void> _loadStatistics() async {
    final provider = widget.completionProvider;
    if (provider == null) return;
    final saved = widget.game?.hltb;
    final reference =
        widget.completionLookup ??
        (saved == null
            ? null
            : CompletionReference(
                provider: 'hltb',
                id: saved.id.toString(),
                title: saved.title,
              ));
    if (reference == null) return;
    final operation = _statsRequest = CompletionCancellation();
    final stats = await provider.statistics(reference, operation);
    if (mounted && !operation.canceled && stats.isNotEmpty) {
      setState(() => _details = stats);
    }
  }

  Future<void> _resolveCompletion() async {
    final provider = widget.completionProvider;
    final reference = widget.completionLookup;
    if (provider == null || reference == null) return;
    final cached = provider.localResult(reference.key);
    if (cached != null) {
      _resolvedCompletion = cached;
      if (cached.coverUrl != null && cached.heroUrl != null) return;
    }
    final operation = _completionRequest = CompletionCancellation();
    CompletionResult? result = cached;
    try {
      result = await provider.resolve(reference, operation);
    } on CompletionFailure {
      // Keep any previously saved profile data visible on provider failure.
    } finally {
      if (mounted && !operation.canceled) {
        setState(() {
          _resolvedCompletion = result;
          _completionRequest = null;
        });
        if (result != null && !identical(result, cached)) {
          widget.onCompletionLoaded?.call();
        }
      }
    }
  }

  void _toggle(CompletionCategory category, BuildContext card) {
    final open = !_expanded.contains(category);
    setState(() {
      if (open) {
        _expanded.add(category);
      } else {
        _expanded.remove(category);
      }
    });
    if (open) {
      Future<void>.delayed(
        widget.motion == Duration.zero
            ? Duration.zero
            : const Duration(milliseconds: 215),
        () {
          if (mounted && card.mounted && _expanded.contains(category)) {
            Scrollable.ensureVisible(
              card,
              duration: widget.motion,
              alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
            );
          }
        },
      );
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final theme = Theme.of(context);
      final scheme = theme.colorScheme;
      final narrow =
          box.maxWidth < 590 || MediaQuery.textScalerOf(context).scale(1) > 1.4;
      final short = box.maxHeight < 570;
      final heroHeight = widget.scoresProvider != null
          ? (box.maxHeight * .56).clamp(220.0, 580.0)
          : _expanded.isEmpty
          ? (box.maxHeight - 230).clamp(short ? 245.0 : 300.0, 740.0)
          : (box.maxHeight - 392).clamp(short ? 220.0 : 255.0, 520.0);
      final record = _resolvedCompletion ?? widget.result;
      final stats = <CompletionCategory, CompletionStats>{...record.stats};
      for (final entry in _details.entries) {
        final detail = entry.value;
        final summary = record.stats[entry.key];
        stats[entry.key] = CompletionStats(
          average: detail.average ?? summary?.average,
          median: detail.median,
          rushed: detail.rushed,
          leisure: detail.leisure,
          submissions: detail.submissions ?? summary?.submissions,
        );
      }
      final longest = stats.values
          .map((s) => s.average?.inSeconds ?? 0)
          .fold<int>(0, math.max);
      final views = [
        for (final (i, category) in CompletionCategory.values.indexed)
          Builder(
            builder: (card) => _Reveal(
              motion: widget.motion,
              delay: Duration(milliseconds: 36 + 18 * i),
              child: _CompletionCard(
                key: ValueKey('completion-card-${category.name}'),
                category: category,
                label: category.label,
                tint: switch (category) {
                  CompletionCategory.main => scheme.primary,
                  CompletionCategory.extras =>
                    scheme.brightness == Brightness.dark
                        ? const Color(0xff85bbff)
                        : const Color(0xff22528d),
                  CompletionCategory.complete =>
                    scheme.brightness == Brightness.dark
                        ? const Color(0xffc5a7ff)
                        : const Color(0xff644a90),
                },
                symbol: [
                  Icons.flag_outlined,
                  Icons.layers_outlined,
                  Icons.emoji_events_outlined,
                ][i],
                stats: stats[category] ?? const CompletionStats(),
                longest: longest,
                motion: widget.motion,
                open: _expanded.contains(category),
                toggle: () => _toggle(category, card),
              ),
            ),
          ),
      ];
      return ListView(
        key: const ValueKey('completion-detail-scroll'),
        padding: const EdgeInsets.only(bottom: 12),
        children: [
          _Banner(
            details: widget,
            artwork: widget.game == null ? _resolvedScore : null,
            completion: widget.game == null ? _resolvedCompletion : null,
            height: narrow ? math.max(heroHeight * .77, 240) : heroHeight,
          ),
          if (widget.scoresProvider case final provider?) ...[
            const SizedBox(height: 19),
            CatalogScores(
              result: widget.result,
              provider: provider,
              link: widget.scoreLink,
              lookup: widget.scoreLookup,
              onLoaded: (result) {
                setState(() => _resolvedScore = result);
                if (result != null && widget.game == null) {
                  widget.onCompletionLoaded?.call();
                }
              },
            ),
          ] else ...[
            if (_completionRequest != null && record.stats.isEmpty)
              const LinearProgressIndicator(
                semanticsLabel: 'Loading saved completion estimates',
              ),
            Padding(
              padding: EdgeInsets.symmetric(vertical: short ? 14 : 22),
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                runSpacing: 4,
                children: [
                  Text('Completion times', style: theme.textTheme.titleLarge),
                  if (widget.source != null)
                    Tooltip(
                      message: 'Source information',
                      child: TextButton.icon(
                        style: TextButton.styleFrom(
                          foregroundColor: scheme.onSurfaceVariant,
                        ),
                        onPressed: () => showDialog<void>(
                          context: context,
                          builder: (_) => AlertDialog(
                            title: const Text('Completion time source'),
                            content: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(widget.source!),
                                if (record.sourceUrl case final url?)
                                  TextButton(
                                    onPressed: () async {
                                      try {
                                        await WindowsGames.openWeb(
                                          url.toString(),
                                        );
                                      } on Exception {
                                        if (context.mounted) {
                                          ScaffoldMessenger.of(
                                            context,
                                          ).showSnackBar(
                                            const SnackBar(
                                              content: Text(
                                                'Could not open the source link.',
                                              ),
                                            ),
                                          );
                                        }
                                      }
                                    },
                                    child: Text(url.toString()),
                                  ),
                                if (record.artworkSource case final url?)
                                  CatalogSourceLink(
                                    url: url,
                                    label: 'Artwork and metadata',
                                  ),
                                const SizedBox(height: 12),
                                const Text(
                                  'Rings compare the average durations for this game. N/A means a value is unavailable.',
                                ),
                              ],
                            ),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(context),
                                child: const Text('Close'),
                              ),
                            ],
                          ),
                        ),
                        icon: const Icon(Icons.info_outline, size: 16),
                        label: Text(widget.source!),
                      ),
                    ),
                ],
              ),
            ),
            if (narrow)
              for (final view in views)
                Padding(padding: const EdgeInsets.only(bottom: 10), child: view)
            else
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final (index, view) in views.indexed) ...[
                    if (index > 0) const SizedBox(width: 14),
                    Expanded(child: view),
                  ],
                ],
              ),
          ],
        ],
      );
    },
  );
}

class _Banner extends StatelessWidget {
  const _Banner({
    required this.details,
    required this.height,
    this.artwork,
    this.completion,
  });
  final CompletionDetails details;
  final CompletionResult? artwork;
  final CompletionResult? completion;
  final double height;

  @override
  Widget build(BuildContext context) {
    final result = completion ?? details.result, ref = result.reference;
    final theme = Theme.of(context);
    const ink = Color(0xfff4f7fc);
    return AnimatedContainer(
      duration: details.motion,
      curve: Curves.easeOutCubic,
      constraints: BoxConstraints(minHeight: height),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        color: const Color(0xff142033),
      ),
      child: Stack(
        alignment: Alignment.bottomLeft,
        children: [
          Positioned.fill(
            child: _Reveal(
              motion: details.motion,
              lift: false,
              child: GameArtwork(
                title: ref.title,
                path: result.heroPath,
                url: artwork?.heroUrl ?? result.heroUrl,
                showFallbackTitle: false,
                presentation: details.game?.artwork?.heroDisplay,
                fit: details.game?.artwork?.heroContained == true
                    ? BoxFit.contain
                    : BoxFit.cover,
              ),
            ),
          ),
          const Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.bottomLeft,
                  end: Alignment.topRight,
                  colors: [
                    Color(0xf2050b16),
                    Color(0xb20a1526),
                    Color(0x100b1320),
                  ],
                  stops: [0, .39, .87],
                ),
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.all(height < 315 ? 20 : 34),
            child: _Reveal(
              motion: details.motion,
              delay: const Duration(milliseconds: 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (ref.edition != null)
                    Text(
                      ref.edition!.toUpperCase(),
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: const Color(0xff68edc0),
                        letterSpacing: 1.55,
                      ),
                    ),
                  const SizedBox(height: 5),
                  Text(
                    ref.title,
                    style: theme.textTheme.headlineLarge?.copyWith(
                      fontSize: height < 315 || ref.title.length > 29 ? 32 : 60,
                      height: 1.05,
                      color: ink,
                      letterSpacing: -1.4,
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (ref.year != null ||
                      result.genre != null ||
                      result.developer != null)
                    Text(
                      [
                        if (ref.year != null) '${ref.year}',
                        if (result.genre != null) result.genre!,
                        if (result.developer != null) result.developer!,
                      ].join(' · '),
                      style: theme.textTheme.bodyMedium?.copyWith(color: ink),
                    ),
                  if (details.onSave != null || details.onLink != null) ...[
                    const SizedBox(height: 16),
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        if (details.onSave != null)
                          FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: const Color(0xff68edc0),
                              foregroundColor: const Color(0xff0b2522),
                            ),
                            onPressed: details.onSave,
                            icon: Icon(
                              details.saved
                                  ? Icons.check
                                  : Icons.bookmark_border,
                            ),
                            label: Text(details.saved ? 'Saved' : 'Save game'),
                          ),
                        if (details.onLink != null)
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: ink,
                              backgroundColor: const Color(0xbb131d2b),
                            ),
                            onPressed: details.onLink,
                            icon: const Icon(Icons.link),
                            label: Text(
                              details.linked
                                  ? 'Linked to library'
                                  : 'Link to library',
                            ),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Reveal extends StatelessWidget {
  const _Reveal({
    required this.motion,
    required this.child,
    this.lift = true,
    this.delay = Duration.zero,
  });
  final Duration motion, delay;
  final Widget child;
  final bool lift;

  @override
  Widget build(BuildContext context) {
    if (motion == Duration.zero) return child;
    const reveal = Duration(milliseconds: 168);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: reveal + delay,
      curve: Interval(
        delay.inMilliseconds / (reveal + delay).inMilliseconds,
        1,
        curve: Curves.easeOut,
      ),
      child: child,
      builder: (_, value, child) => Opacity(
        opacity: value,
        child: Transform.translate(
          offset: Offset(0, lift ? (1 - value) * 5 : 0),
          child: child,
        ),
      ),
    );
  }
}

class _CompletionCard extends StatelessWidget {
  const _CompletionCard({
    super.key,
    required this.category,
    required this.label,
    required this.tint,
    required this.symbol,
    required this.stats,
    required this.longest,
    required this.motion,
    required this.open,
    required this.toggle,
  });
  final CompletionCategory category;
  final String label;
  final Color tint;
  final IconData symbol;
  final CompletionStats stats;
  final int longest;
  final Duration motion;
  final bool open;
  final VoidCallback toggle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final average = completionDuration(stats.average);
    final leisure = completionDuration(stats.leisure);
    final count = stats.submissions;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(13),
      side: BorderSide(
        color: open ? tint.withValues(alpha: .65) : scheme.outlineVariant,
      ),
    );
    return Material(
      color: Color.alphaBlend(
        tint.withValues(alpha: .055),
        scheme.surfaceContainer,
      ),
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            expanded: open,
            child: InkWell(
              onTap: toggle,
              child: Padding(
                padding: const EdgeInsets.all(15),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            label,
                            style: theme.textTheme.titleMedium?.copyWith(
                              color: tint,
                            ),
                          ),
                        ),
                        AnimatedRotation(
                          duration: motion,
                          turns: open ? .5 : 0,
                          child: Icon(Icons.expand_more, color: tint, size: 18),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    LayoutBuilder(
                      builder: (context, c) => Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Average',
                                  style: theme.textTheme.bodySmall,
                                ),
                                Text(
                                  average,
                                  style: theme.textTheme.headlineMedium,
                                ),
                                Text(
                                  'Leisure  $leisure',
                                  style: theme.textTheme.bodySmall,
                                ),
                              ],
                            ),
                          ),
                          if (c.maxWidth > 205 &&
                              MediaQuery.textScalerOf(context).scale(1) < 1.35)
                            ExcludeSemantics(
                              child: SizedBox.square(
                                dimension: (c.maxWidth * .27).clamp(40.0, 92.0),
                                child: Stack(
                                  alignment: Alignment.center,
                                  fit: StackFit.expand,
                                  children: [
                                    CircularProgressIndicator(
                                      value: longest > 0
                                          ? ((stats.average?.inSeconds ?? 0) /
                                                    longest)
                                                .clamp(0, 1)
                                          : 0,
                                      strokeWidth: 4,
                                      backgroundColor: tint.withValues(
                                        alpha: .14,
                                      ),
                                      color: tint,
                                    ),
                                    Icon(
                                      stats.average == null
                                          ? Icons.remove
                                          : symbol,
                                      color: tint,
                                      size: 23,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          TweenAnimationBuilder<double>(
            tween: Tween<double>(end: open ? 1 : 0),
            duration: motion == Duration.zero
                ? motion
                : const Duration(milliseconds: 210),
            curve: Curves.easeOutCubic,
            builder: (_, value, child) => value == 0
                ? const SizedBox(width: double.infinity)
                : ClipRect(
                    child: Align(
                      alignment: Alignment.topCenter,
                      heightFactor: value,
                      child: child,
                    ),
                  ),
            child: ExcludeSemantics(
              excluding: !open,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(15, 0, 15, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Divider(),
                    for (final (label, value) in [
                      ('Average', average),
                      ('Median', completionDuration(stats.median)),
                      ('Rushed', completionDuration(stats.rushed)),
                      ('Leisure', leisure),
                      (
                        'Submissions',
                        count == null
                            ? 'N/A'
                            : '${MaterialLocalizations.of(context).formatDecimal(count)} players',
                      ),
                    ])
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                label,
                                style: theme.textTheme.bodySmall,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                value,
                                textAlign: TextAlign.end,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: label == 'Average'
                                      ? tint
                                      : scheme.onSurface,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
