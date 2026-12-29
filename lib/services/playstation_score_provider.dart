import '../models/catalog_score.dart';
import '../models/completion.dart';
import 'completion_provider.dart';

/// Optional lookup for a resolved personal catalog identity. The caller
/// starts it only when a console is selected and no primary score was verified.
abstract interface class PlayStationScoreProvider {
  Future<CatalogScore?> playStationMetascore(
    CompletionReference reference,
    MetacriticPlatform platform,
    CompletionCancellation cancellation,
  );
}
