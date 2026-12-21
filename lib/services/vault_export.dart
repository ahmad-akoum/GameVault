import 'dart:convert';

import '../models/calendar_day.dart';
import '../models/game.dart';
import '../models/play_session.dart';
import '../ui/session_presentation.dart';

enum ExportKind { library, sessions }

enum ExportFormat { csv, json }

/// Explicit export allowlists. Portable restore uses a different format.
String exportVault(
  ExportKind kind,
  ExportFormat format,
  List<VaultGame> games,
  List<PlaySession> sessions,
) {
  final totals = <int, int>{};
  if (kind == ExportKind.library) {
    for (final s in sessions) {
      totals.update(s.gameId, (n) => n + s.seconds, ifAbsent: () => s.seconds);
    }
  }
  final rows = switch (kind) {
    ExportKind.library => [
      for (final g in games)
        <String, Object?>{
          'gameId': g.appId,
          'title': g.title,
          'status': g.status.label,
          'recordedSeconds': totals[g.appId] ?? 0,
          'firstCompletion': g.firstCompletionDay == null
              ? null
              : calendarKey(g.firstCompletionDay!),
          'firstFullCompletion': g.firstFullCompletionDay == null
              ? null
              : calendarKey(g.firstFullCompletionDay!),
          'favorite': g.favorite,
          'collections': g.collections,
        },
    ],
    ExportKind.sessions => [for (final s in sessions) _sessionRow(s, format)],
  };
  if (format == ExportFormat.json) {
    return const JsonEncoder.withIndent('  ').convert({
      'format': 'GameVault analysis export',
      'version': 1,
      'kind': kind.name,
      'records': rows,
    });
  }
  final columns = switch (kind) {
    ExportKind.library => [
      'gameId',
      'title',
      'status',
      'recordedSeconds',
      'firstCompletion',
      'firstFullCompletion',
      'favorite',
      'collections',
    ],
    ExportKind.sessions => [
      'sessionId',
      'gameId',
      'title',
      'startedUtc',
      'lastObservedUtc',
      'endedUtc',
      'totalSeconds',
      'activeSeconds',
      'inactiveSeconds',
      'endReason',
    ],
  };
  return '\ufeff${[columns.join(','), for (final row in rows) columns.map((key) => csvCell(row[key])).join(',')].join('\r\n')}\r\n';
}

Map<String, Object?> _sessionRow(PlaySession s, ExportFormat format) {
  final split = SessionBreakdown(s);
  return {
    'sessionId': s.id,
    'gameId': s.gameId,
    'title': s.title,
    'startedUtc': s.startedAt.toUtc().toIso8601String(),
    'lastObservedUtc': s.lastObservedAt.toUtc().toIso8601String(),
    'endedUtc': s.endedAt?.toUtc().toIso8601String(),
    'totalSeconds': split.total,
    'activeSeconds': split.active,
    'inactiveSeconds': split.inactive,
    'endReason': s.reason,
    if (format == ExportFormat.json) 'daily': s.daily,
    if (format == ExportFormat.json)
      'activeDaily': split.known ? s.activeDaily : null,
  };
}

String csvCell(Object? value) {
  if (value == null) return '';
  if (value is num || value is bool) return value.toString();
  var text = value is List ? jsonEncode(value) : value.toString();
  if (RegExp(r'^[\s\u0000-\u0020]*[=+\-@＝＋－＠]').hasMatch(text) ||
      RegExp(r'^[\t\r\n]').hasMatch(text)) {
    text = "'$text";
  }
  return '"${text.replaceAll('"', '""')}"';
}
