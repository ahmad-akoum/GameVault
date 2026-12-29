import 'package:flutter/material.dart';
import '../models/play_session.dart';
import '../state/vault_controller.dart';
import '../services/recorded_statistics.dart';
import '../models/calendar_day.dart';
import 'session_presentation.dart';

class ActivitySummary extends StatelessWidget {
  const ActivitySummary({super.key, required this.controller});
  final VaultController controller;
  @override
  Widget build(BuildContext context) {
    final c = controller;
    final sessions = c.tracker.sessions;
    final trackedTotal = sessions.fold<int>(
      0,
      (sum, s) =>
          sum + (c.settings.activityAdjusted ? s.activeSeconds : s.seconds),
    );
    final total =
        trackedTotal +
        c.games.fold<int>(
          0,
          (sum, g) => sum + c.lifetimePlayed(g.appId) - c.played(g.appId),
        );
    final today = RecordedStatistics(sessions).day(calendarDay(DateTime.now()));
    final todayTime = today.value(c.settings.activityAdjusted);
    final unavailable =
        c.settings.activityAdjusted && hasUnknownActivity(sessions);
    final values = [
      (
        c.settings.activityAdjusted
            ? (c.hasCombinedPlaytime ? 'LIFETIME ESTIMATE' : 'ACTIVE PLAYTIME')
            : 'TOTAL SESSION TIME',
        unavailable ? 'Unknown' : sessionDuration(total),
        Icons.schedule,
      ),
      (
        c.settings.activityAdjusted ? 'ACTIVE TODAY' : 'TOTAL TODAY',
        todayTime == null || today.incompleteTotal
            ? 'Unknown'
            : sessionDuration(todayTime),
        Icons.wb_twilight,
      ),
      ('SESSIONS', '${sessions.length}', Icons.sports_esports_outlined),
      (
        'RUNNING',
        '${sessions.where((s) => s.open).length}',
        Icons.play_circle_outline,
      ),
    ];
    return LayoutBuilder(
      builder: (context, size) => Wrap(
        spacing: 12,
        runSpacing: 12,
        children: values
            .map(
              (v) => Container(
                width:
                    (size.maxWidth - (size.maxWidth > 510 ? 36 : 12)) /
                    (size.maxWidth > 510 ? 4 : 2),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 18,
                ),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainer,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: Theme.of(
                      context,
                    ).colorScheme.outlineVariant.withValues(alpha: .6),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          v.$3,
                          size: 18,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            v.$1,
                            style: const TextStyle(
                              fontSize: 10,
                              letterSpacing: .35,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        v.$2,
                        style: Theme.of(context).textTheme.headlineMedium,
                      ),
                    ),
                  ],
                ),
              ),
            )
            .toList(),
      ),
    );
  }
}

/// Shared by game-profile recent sessions and Activity history.
class SessionRow extends StatelessWidget {
  const SessionRow({super.key, required this.session, this.showTitle = true});
  final PlaySession session;
  final bool showTitle;
  @override
  Widget build(BuildContext context) {
    final s = session, breakdown = SessionBreakdown(session);
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        border: Border.all(color: scheme.outlineVariant),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                s.open ? Icons.play_arrow : Icons.history,
                size: 18,
                color: scheme.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  showTitle ? s.title : sessionRange(s),
                  style: showTitle
                      ? Theme.of(context).textTheme.titleMedium
                      : Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ],
          ),
          if (showTitle) ...[
            const SizedBox(height: 6),
            Text(sessionRange(s), style: Theme.of(context).textTheme.bodySmall),
          ],
          const SizedBox(height: 6),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            children: [
              Text(
                'Total ${sessionDuration(breakdown.total)}',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              Text(
                'Active ${breakdown.active == null ? 'Unknown' : sessionDuration(breakdown.active!)}',
              ),
              Text(
                'Inactive ${breakdown.inactive == null ? 'Unknown' : sessionDuration(breakdown.inactive!)}',
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            s.open ? 'Running' : s.reason ?? 'Ended',
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
          ),
          if (!breakdown.known)
            Text(
              'Activity breakdown unavailable for this historical record.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
        ],
      ),
    );
  }
}
