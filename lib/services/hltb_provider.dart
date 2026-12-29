import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import '../models/completion.dart';
import '../models/game.dart';
import 'hltb_statistics.dart';

abstract class HltbProvider {
  Future<List<HltbEntry>> search(String title);
}

/// Public builds retain saved estimates without using the website endpoint.
class SavedProfileHltb implements HltbProvider {
  const SavedProfileHltb();

  @override
  Future<List<HltbEntry>> search(String title) async => throw const HltbFailure(
    'Live HowLongToBeat lookup is unavailable in the public build.',
    HltbState.unavailable,
  );
}

class HltbFailure implements Exception {
  const HltbFailure(this.message, this.state, {this.statusCode});
  final String message;
  final HltbState state;
  final int? statusCode;
}

/// Restored pre-V2.2 request/response adapter. Public initialization supplies
/// its search token normally; rejection stops the workflow. No script discovery,
/// proxy, challenge solving or endpoint guessing is performed on denial.
class WebsiteHltbProvider implements HltbProvider {
  WebsiteHltbProvider({http.Client? client}) : client = client ?? http.Client();
  final http.Client client;
  static const _endpoint = '/api/search/site';
  DateTime? _lastRequest, _blockedUntil;
  Future<void> _requestTail = Future.value();
  final _details =
      <int, (DateTime, Map<CompletionCategory, CompletionStats>)>{};
  DateTime? _detailsPausedUntil;
  static const _base = 'https://howlongtobeat.com';
  static const _headers = {
    'User-Agent': 'GameVault/2.3 (Windows desktop; completion-time lookup)',
    'Referer': 'https://howlongtobeat.com/',
    'Origin': 'https://howlongtobeat.com',
    'Accept': 'application/json',
  };
  void _check(http.Response response) {
    if (response.statusCode == 429) {
      _blockedUntil = DateTime.now().add(const Duration(minutes: 2));
      throw const HltbFailure(
        'HowLongToBeat is limiting requests. Try again in a few minutes.',
        HltbState.unavailable,
        statusCode: 429,
      );
    }
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw HltbFailure(
        'HowLongToBeat rejected this request (HTTP ${response.statusCode}). Saved estimates and matches are unchanged. No access restriction was bypassed.',
        HltbState.unavailable,
        statusCode: response.statusCode,
      );
    }
    if (response.statusCode != 200) {
      throw HltbFailure(
        'HowLongToBeat is currently unavailable (HTTP ${response.statusCode}). Your library is still available.',
        HltbState.unavailable,
      );
    }
  }

  Future<Map<String, dynamic>> _initialize() async {
    final response = await client
        .get(
          Uri.parse(
            '$_base$_endpoint/init?t=${DateTime.now().millisecondsSinceEpoch}',
          ),
          headers: _headers,
        )
        .timeout(const Duration(seconds: 15));
    _check(response);
    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  Future<T> _enqueue<T>(Future<T> Function() work) {
    final request = _requestTail.then((_) => work());
    _requestTail = request.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return request;
  }

  Future<bool> _reserveRequest(bool Function()? canceled) async {
    if (canceled?.call() ?? false) return false;
    if (_blockedUntil != null && DateTime.now().isBefore(_blockedUntil!)) {
      throw const HltbFailure(
        'HowLongToBeat is limiting requests. Try again in a few minutes.',
        HltbState.unavailable,
        statusCode: 429,
      );
    }
    final since = _lastRequest == null
        ? 1000
        : DateTime.now().difference(_lastRequest!).inMilliseconds;
    if (since < 800) {
      await Future<void>.delayed(Duration(milliseconds: 800 - since));
    }
    if (canceled?.call() ?? false) return false;
    _lastRequest = DateTime.now();
    return true;
  }

  /// Only the currently selected standalone result requests its game page.
  /// Check inside the shared queue so concurrent selections reuse one response.
  Future<Map<CompletionCategory, CompletionStats>> statistics(
    int id, {
    required bool Function() canceled,
  }) => _enqueue(() async {
    if (id <= 0 || canceled()) return const {};
    final cached = _details[id];
    if (cached != null && DateTime.now().isBefore(cached.$1)) return cached.$2;
    if (_detailsPausedUntil?.isAfter(DateTime.now()) == true) return const {};
    Map<CompletionCategory, CompletionStats> stats = const {};
    try {
      if (!await _reserveRequest(canceled)) return const {};
      final request =
          http.Request('GET', Uri.https('howlongtobeat.com', '/game/$id'))
            ..followRedirects = false
            ..headers.addAll({
              'User-Agent': _headers['User-Agent']!,
              'Accept': 'text/html',
            });
      final response = await client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 12));
      _check(response);
      if (response.bodyBytes.length <= 2 * 1024 * 1024) {
        final html = utf8.decode(response.bodyBytes);
        if (html.contains('<title>Client Challenge</title>')) {
          _detailsPausedUntil = DateTime.now().add(const Duration(minutes: 2));
        } else {
          stats = parseHltbStatistics(html, id);
        }
      }
    } on HltbFailure catch (failure) {
      if (failure.statusCode == 401 || failure.statusCode == 403) {
        _detailsPausedUntil = DateTime.now().add(const Duration(minutes: 2));
      }
    } on Exception {
      // Detail lookup is optional. Keep existing times on network/format errors.
    }
    final ttl = Duration(minutes: stats.isEmpty ? 2 : 10);
    _details.remove(id);
    _details[id] = (DateTime.now().add(ttl), stats);
    if (_details.length > 80) _details.remove(_details.keys.first);
    return stats;
  });

  @override
  Future<List<HltbEntry>> search(String title, {bool Function()? canceled}) =>
      _enqueue(() => _search(title, canceled));

  Future<List<HltbEntry>> _search(
    String title,
    bool Function()? canceled,
  ) async {
    try {
      if (title.trim().isEmpty || !await _reserveRequest(canceled)) return [];
      final auth = await _initialize();
      if (canceled?.call() ?? false) return [];
      final token = auth['token'];
      final key = auth.entries
          .where((e) => e.key.toLowerCase().contains('key'))
          .firstOrNull
          ?.value;
      final value = auth.entries
          .where((e) => e.key.toLowerCase().contains('val'))
          .firstOrNull
          ?.value;
      if (token is! String) {
        throw const HltbFailure(
          'HowLongToBeat returned an unsupported search response.',
          HltbState.unavailable,
        );
      }
      final payload = {
        'searchType': 'games',
        'searchTerms': title.trim().split(RegExp(r'\s+')),
        'searchPage': 1,
        'size': 20,
        'useCache': true,
        if (key is String && value != null) key: value,
        'searchOptions': {
          'games': {
            'userId': 0,
            'platform': '',
            'sortCategory': 'popular',
            'rangeCategory': 'main',
            'rangeTime': {'min': 0, 'max': 0},
            'gameplay': {
              'perspective': '',
              'flow': '',
              'genre': '',
              'difficulty': '',
            },
            'rangeYear': {'min': '', 'max': ''},
            'modifier': '',
          },
          'users': {'sortCategory': 'postcount'},
          'lists': {'sortCategory': 'follows'},
          'filter': '',
          'sort': 0,
          'randomizer': 0,
        },
      };
      final response = await client
          .post(
            Uri.parse('$_base$_endpoint'),
            headers: {
              ..._headers,
              'Content-Type': 'application/json',
              'x-auth-token': token,
              if (key is String && value != null) 'x-hp-key': key,
              if (value != null) 'x-hp-val': value.toString(),
            },
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 20));
      _check(response);
      final json = jsonDecode(response.body) as Map<String, dynamic>;
      if (json['data'] is! List) {
        throw const FormatException('Missing results');
      }
      return (json['data'] as List).map((e) {
        final row = Map<String, dynamic>.from(e as Map);
        double hours(String k) {
          final value = num.tryParse(row[k]?.toString() ?? '') ?? 0;
          if (!value.isFinite || value < 0) {
            throw const FormatException('Invalid completion time');
          }
          return value / 3600;
        }

        int? submissions(String key) {
          final number = int.tryParse(row[key]?.toString() ?? '');
          return number != null && number >= 0 ? number : null;
        }

        bool genuineZero(String key) =>
            num.tryParse(row[key]?.toString() ?? '') == 0 &&
            (submissions('${key}_count') ?? 0) > 0;

        final id = int.tryParse(row['game_id']?.toString() ?? '');
        if (id == null ||
            id <= 0 ||
            row['game_name'] is! String ||
            (row['game_name'] as String).trim().isEmpty) {
          throw const FormatException('Invalid result');
        }
        return HltbEntry(
          id: id,
          title: row['game_name'] as String,
          main: hours('comp_main'),
          extras: hours('comp_plus'),
          complete: hours('comp_100'),
          year: int.tryParse(row['release_world']?.toString() ?? ''),
          steamId: int.tryParse(row['profile_steam']?.toString() ?? ''),
          mainSubmissions: submissions('comp_main_count'),
          extrasSubmissions: submissions('comp_plus_count'),
          completeSubmissions: submissions('comp_100_count'),
          catalogType: row['game_type'] is String
              ? row['game_type'] as String
              : null,
          reportedZeroAverages: {
            if (genuineZero('comp_main')) 'main',
            if (genuineZero('comp_plus')) 'extras',
            if (genuineZero('comp_100')) 'complete',
          },
        );
      }).toList();
    } on HltbFailure {
      rethrow;
    } on TimeoutException {
      throw const HltbFailure(
        'The HowLongToBeat request timed out. Try again when your connection is stable.',
        HltbState.networkError,
      );
    } on SocketException {
      throw const HltbFailure(
        'Could not connect to HowLongToBeat. Check your internet connection.',
        HltbState.networkError,
      );
    } on http.ClientException {
      throw const HltbFailure(
        'Could not connect to HowLongToBeat. Check your internet connection.',
        HltbState.networkError,
      );
    } catch (e) {
      // Never log response bodies, issued tokens, or authentication values.
      throw const HltbFailure(
        'HowLongToBeat returned an unsupported response. Try again later.',
        HltbState.unavailable,
      );
    }
  }
}

class HltbMatcher {
  static String normalize(String value) => value
      .toLowerCase()
      .replaceAll(RegExp('[™®©]'), '')
      .replaceAll('&', 'and')
      .replaceAll(RegExp(r'[^a-z0-9]'), '');
  static HltbEntry? confidentMatch(
    String title,
    int appId,
    List<HltbEntry> entries,
  ) {
    final byId = entries.where((e) => e.steamId == appId).toList();
    if (byId.length == 1) {
      return byId.single;
    }
    final exact = entries
        .where((e) => normalize(e.title) == normalize(title))
        .toList();
    return exact.length == 1 ? exact.single : null;
  }

  static List<HltbEntry> rank(String title, List<HltbEntry> entries) {
    final result = [...entries];
    final n = normalize(title);
    result.sort((a, b) {
      int score(HltbEntry e) => normalize(e.title) == n
          ? 2
          : normalize(e.title).contains(n)
          ? 1
          : 0;
      return score(b).compareTo(score(a));
    });
    return result;
  }
}
