import 'dart:async';

import '../models/completion.dart';

enum CompletionAccess { unavailable, fixture, authorized }

enum CompletionFailure {
  offline,
  rateLimited,
  unavailable,
  credentials,
  invalidResponse,
}

/// Transport adapters can await cancellation alongside an abortable request.
/// Results from a canceled operation are also ignored by the search controller.
class CompletionCancellation {
  final _signal = Completer<void>();
  bool get canceled => _signal.isCompleted;
  Future<void> get whenCanceled => _signal.future;
  void cancel() {
    if (!canceled) _signal.complete();
  }
}

abstract class CompletionProvider {
  const CompletionProvider();
  String get id;
  String get label;
  CompletionAccess get access;
  bool get canSearch => access != CompletionAccess.unavailable;
  bool get requiresSubmit => false;
  bool get canSaveIdentity;
  bool accepts(String provider) => provider == id;
  Future<Map<CompletionCategory, CompletionStats>> statistics(
    CompletionReference reference,
    CompletionCancellation cancellation,
  ) async => const {};
  Future<CompletionResult?> resolve(
    CompletionReference reference,
    CompletionCancellation cancellation,
  ) async => localResult(reference.key);
  Future<List<CompletionResult>> search(
    String title,
    CompletionCancellation cancellation,
  );

  /// Refreshing or resolving a bookmark by ID is optional. This method may
  /// return bundled/offline content only. It never triggers a request.
  CompletionResult? localResult(CompletionId key) => null;
}

class UnavailableCompletionProvider extends CompletionProvider {
  const UnavailableCompletionProvider();
  @override
  String get id => 'hltb';
  @override
  String get label => 'HowLongToBeat';
  @override
  CompletionAccess get access => CompletionAccess.unavailable;
  @override
  bool get canSaveIdentity => true;
  @override
  Future<List<CompletionResult>> search(
    String title,
    CompletionCancellation cancellation,
  ) async => throw CompletionFailure.unavailable;
}

/// No build flag or setting grants authorization for a network adapter.
/// A fixture can only be injected into the explicitly isolated candidate.
CompletionProvider completionProviderFor({
  required bool candidate,
  required bool preview,
  required bool isolatedVault,
  CompletionProvider? fixture,
}) {
  if (candidate &&
      preview &&
      isolatedVault &&
      fixture?.access == CompletionAccess.fixture) {
    return fixture!;
  }
  return const UnavailableCompletionProvider();
}

String normalizeCompletionTitle(String value) =>
    value.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');
