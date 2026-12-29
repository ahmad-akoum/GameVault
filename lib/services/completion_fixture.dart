import 'dart:io';

import 'package:path/path.dart' as p;

import '../models/completion.dart';
import '../models/game.dart';
import 'completion_provider.dart';
import 'hltb_provider.dart';

const personalScoresPreviewMarker = 'gamevault-personal-scores-preview-v1';
const completionPreviewMarker = 'gamevault-completion-preview-v1';

/// Compiled into the explicitly marked preview candidate only. The marker
/// must already exist in a separate vault before the app creates any files.
Future<bool> isCompletionPreviewVault(
  Directory directory, {
  bool scores = false,
}) async {
  final expected = scores
      ? personalScoresPreviewMarker
      : completionPreviewMarker;
  final marker = File(
    p.join(
      directory.path,
      scores ? 'personal-scores-preview.marker' : 'completion-preview.marker',
    ),
  );
  try {
    return await marker.length() == expected.length &&
        await marker.readAsString() == expected;
  } on FileSystemException {
    return false;
  }
}

class PreviewProfileHltb extends HltbProvider {
  @override
  Future<List<HltbEntry>> search(String title) async => throw const HltbFailure(
    'This isolated preview uses sample data. Existing saved estimates remain available.',
    HltbState.unavailable,
  );
}

class FixtureCompletionProvider extends CompletionProvider {
  FixtureCompletionProvider(Directory artwork)
    : _entries = {
        for (final row in _samples)
          row.id: CompletionResult(
            CompletionReference(
              provider: 'fixture',
              id: row.id,
              title: row.title,
              year: row.year,
              edition: row.edition,
            ),
            genre: row.genre,
            developer: row.developer,
            coverPath: row.art ? p.join(artwork.path, '${row.id}-0.jpg') : null,
            heroPath: row.art ? p.join(artwork.path, '${row.id}-1.jpg') : null,
            stats: {
              for (final (index, category) in CompletionCategory.values.indexed)
                if (index < row.stats.length) category: _stat(row.stats[index]),
            },
          ),
      };
  final Map<String, CompletionResult> _entries;

  @override
  String get id => 'fixture';
  @override
  String get label => 'Synthetic preview data';
  @override
  CompletionAccess get access => CompletionAccess.fixture;
  @override
  bool get canSaveIdentity => true;

  @override
  CompletionResult? localResult(CompletionId key) =>
      key.provider == id ? _entries[key.id] : null;

  @override
  Future<List<CompletionResult>> search(
    String title,
    CompletionCancellation cancellation,
  ) async {
    final query = normalizeCompletionTitle(title);
    if (query.isEmpty || cancellation.canceled) return [];
    return _entries.values
        .where((result) {
          final ref = result.reference;
          return normalizeCompletionTitle(
            '${ref.title} ${ref.edition ?? ''} ${ref.year ?? ''}',
          ).contains(query);
        })
        .toList(growable: false);
  }

  static CompletionStats _stat(List<num?> values) {
    Duration? duration(int index) => values[index] == null
        ? null
        : Duration(minutes: (values[index]! * 60).round());
    return CompletionStats(
      average: duration(0),
      median: duration(1),
      rushed: duration(2),
      leisure: duration(3),
      submissions: values[4]?.toInt(),
    );
  }
}

class _Sample {
  const _Sample(
    this.id,
    this.title,
    this.year,
    this.genre,
    this.developer,
    this.stats, {
    this.edition = 'Base game',
    this.art = true,
  });
  final String id, title, genre, developer, edition;
  final int? year;
  final List<List<num?>> stats;
  final bool art;
}

// Illustrated values from the approved design. They are neither provider
// statistics nor conversions of a game owner's playtime.
const _samples = [
  _Sample('1245620', 'Elden Ring', 2022, 'Action RPG', 'FromSoftware', [
    [54.5, 51, 33.5, 82, 1824],
    [97, 93.5, 62, 145, 2160],
    [143.5, 137, 103, 208.5, 903],
  ]),
  _Sample(
    'elden-expansion',
    'Elden Ring: Shadow of the Erdtree',
    2024,
    'Action RPG',
    'FromSoftware',
    [
      [23, 21, 15, 30, 316],
      [34.5, 33, 22, 48, 508],
      [48, 47, 33, 72, 197],
    ],
    edition: 'Expansion',
    art: false,
  ),
  _Sample('367520', 'Hollow Knight', 2017, 'Metroidvania', 'Team Cherry', [
    [24, 22, 15, 34.5, 812],
    [42.5, 39.5, 26.5, 63, 935],
    [68, 64, 47, 103, 486],
  ]),
  _Sample(
    '1174180',
    'Red Dead Redemption 2',
    2018,
    'Action adventure',
    'Rockstar Games',
    [
      [48, 46, 31, 79, 952],
      [83.5, 81, 52.5, 136, 1452],
      [171, 166, 123, 241, 526],
    ],
  ),
  _Sample(
    '1888930',
    'The Last of Us Part I',
    2022,
    'Action adventure',
    'Naughty Dog',
    [
      [15.5, 14.5, 10, 22.5, 370],
      [20, 19, 13, 29, 240],
      [28, 27, 22, 38, 173],
    ],
    edition: 'Remake',
  ),
  _Sample('2358720', 'Black Myth: Wukong', 2024, 'Action RPG', 'Game Science', [
    [32, 30, 18, 46.5, 631],
    [45, 44, 32, 69, 855],
    [67, 65, 43, 87.5, 324],
  ]),
  _Sample(
    '1643320',
    'S.T.A.L.K.E.R. 2: Heart of Chornobyl',
    2024,
    'Survival shooter',
    'GSC Game World',
    [
      [37.5, 34.5, 24, 62, 162],
      [68, 64, null, 112, 234],
    ],
  ),
  _Sample('620', 'Portal 2', 2011, 'Puzzle', 'Valve', [
    [9, 8.5, 5, 15, 359],
    [14, 13.5, 9, 19.5, 495],
    [22, 20, 16, 36, 216],
  ]),
  _Sample('400', 'Portal', 2007, 'Puzzle', 'Valve', [
    [3, 3, 1.5, 5, 762],
    [5, 4.5, 3, 8, 582],
    [9.5, 9, 6, 15, 245],
  ]),
  _Sample(
    '489830',
    'The Elder Scrolls V: Skyrim',
    2016,
    'RPG',
    'Bethesda Game Studios',
    [
      [36, 34, 20, 62, 240],
      [116, 102, 78, 187, 914],
      [245, 227, 159, 360, 157],
    ],
    edition: 'Special Edition',
  ),
  _Sample(
    'skyrim-original',
    'The Elder Scrolls V: Skyrim',
    2011,
    'RPG',
    'Bethesda Game Studios',
    [
      [33, 31, 18, 57.5, 301],
      [104, 96, 67, 148, 830],
      [220, 215, 142, 320, 294],
    ],
    art: false,
  ),
  _Sample('2929250', 'Over the Hill', null, 'Driving', 'Funselektor', []),
];
