import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/completion.dart';
import '../services/completion_provider.dart';

class CompletionSearch extends ChangeNotifier {
  CompletionSearch(
    this.provider, {
    this.debounce = const Duration(milliseconds: 280),
  });
  final CompletionProvider provider;
  final Duration debounce;
  Timer? _timer;
  CompletionCancellation? _operation;
  List<CompletionResult> results = const [];
  CompletionFailure? failure;
  bool pending = false;

  void submit(String value, {bool immediate = false}) {
    final query = value.trim();
    _cancel();
    results = const [];
    failure = null;
    pending = query.isNotEmpty && provider.canSearch;
    if (query.isNotEmpty && !provider.canSearch) {
      failure = CompletionFailure.unavailable;
    }
    if (pending) {
      final operation = _operation = CompletionCancellation();
      if (immediate) {
        unawaited(_perform(query, operation));
      } else {
        _timer = Timer(debounce, () => _perform(query, operation));
      }
    }
    notifyListeners();
  }

  Future<void> _perform(String query, CompletionCancellation operation) async {
    try {
      final found = await provider.search(query, operation);
      if (operation.canceled) return;
      final seen = <CompletionId>{};
      results = List.unmodifiable(
        found.where(
          (result) =>
              provider.accepts(result.reference.provider) &&
              seen.add(result.reference.key),
        ),
      );
    } on CompletionFailure catch (e) {
      if (operation.canceled) return;
      failure = e;
    } catch (_) {
      if (operation.canceled) return;
      failure = CompletionFailure.unavailable;
    }
    if (operation.canceled) return;
    pending = false;
    notifyListeners();
  }

  void _cancel() {
    _timer?.cancel();
    _operation?.cancel();
    _operation = null;
  }

  @override
  void dispose() {
    _cancel();
    super.dispose();
  }
}
