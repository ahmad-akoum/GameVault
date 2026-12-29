import 'dart:convert';
import '../models/completion.dart';

// Read only the published game record embedded in the ordinary game page.
// Ignore related games, platform-specific tables and individual submissions.
Map<CompletionCategory, CompletionStats> parseHltbStatistics(
  String html,
  int id,
) {
  final script = RegExp(
    r'<script\b[^>]*\bid="__NEXT_DATA__"[^>]*>',
  ).firstMatch(html);
  if (script == null) return const {};
  final end = html.indexOf('</script>', script.end);
  if (end < 0) return const {};
  Object? data;
  try {
    data = jsonDecode(html.substring(script.end, end));
  } on FormatException {
    return const {};
  }
  for (final key in ['props', 'pageProps', 'game', 'data', 'game']) {
    if (data is! Map) return const {};
    data = data[key];
  }
  if (data is! List || data.length != 1) return const {};
  final row = data.single;
  if (row is! Map || row['game_id'] != id || id <= 0) return const {};

  Duration? time(String field) {
    final seconds = row[field];
    return seconds is int && seconds > 0 && seconds <= 0x7fffffff
        ? Duration(seconds: seconds)
        : null;
  }

  const fields = {
    CompletionCategory.main: 'comp_main',
    CompletionCategory.extras: 'comp_plus',
    CompletionCategory.complete: 'comp_100',
  };
  final result = <CompletionCategory, CompletionStats>{};
  for (final entry in fields.entries) {
    final prefix = entry.value;
    final count = row['${prefix}_count'];
    if (count is! int || count <= 0) continue;
    result[entry.key] = CompletionStats(
      average: time('${prefix}_avg'),
      median: time('${prefix}_med'),
      rushed: time('${prefix}_l'),
      leisure: time('${prefix}_h'),
      submissions: count,
    );
  }
  return Map.unmodifiable(result);
}
