import 'dart:async';

/// Coordinates provider-ID usage mutations with configuration deletions.
///
/// One instance is shared per home plane through `RuntimeLocks.helper`, so
/// separately constructed repositories still coordinate.
class ManagedProviderIdDeletionBarrier {
  final Map<String, _ProviderIdState> _states = {};
  Future<void> _deletionTail = Future<void>.value();

  Future<bool> runUsageMutation(
    String providerId,
    Future<void> Function() mutation,
  ) async {
    final id = providerId.trim();
    if (id.isEmpty) return false;
    final state = _states.putIfAbsent(id, _ProviderIdState.new);
    if (state.deleting) {
      await state.deletionDone!.future;
      final error = state.deletionError;
      if (error != null) {
        Error.throwWithStackTrace(
          error,
          state.deletionStack ?? StackTrace.current,
        );
      }
      return false;
    }
    state.activeMutations++;
    try {
      await mutation();
      return true;
    } finally {
      state.activeMutations--;
      state.completeWhenIdle();
    }
  }

  Future<T> runConditionalUsageMutation<T>(
    String providerId,
    Future<T> Function() mutation, {
    required T blockedResult,
  }) async {
    final id = providerId.trim();
    if (id.isEmpty) return blockedResult;
    final state = _states.putIfAbsent(id, _ProviderIdState.new);
    if (state.deleting) {
      await state.deletionDone!.future;
      final error = state.deletionError;
      if (error != null) {
        Error.throwWithStackTrace(
          error,
          state.deletionStack ?? StackTrace.current,
        );
      }
      return blockedResult;
    }
    state.activeMutations++;
    try {
      return await mutation();
    } finally {
      state.activeMutations--;
      state.completeWhenIdle();
    }
  }

  Future<T> runStatusBarMutation<T>(
    Future<T> Function() mutation,
  ) async {
    final previous = _deletionTail;
    final gate = Completer<void>();
    _deletionTail = gate.future;
    try {
      await previous;
      return await mutation();
    } finally {
      if (!gate.isCompleted) gate.complete();
    }
  }

  Future<void> runDeletion(
    Iterable<String> providerIds,
    Future<void> Function() deletion,
  ) async {
    final ids =
        providerIds
            .map((providerId) => providerId.trim())
            .where((id) => id.isNotEmpty)
            .toSet()
            .toList()
          ..sort();
    if (ids.isEmpty) {
      await deletion();
      return;
    }

    final previous = _deletionTail;
    final gate = Completer<void>();
    _deletionTail = gate.future;
    try {
      await previous;
      final states = [
        for (final id in ids) _states.putIfAbsent(id, _ProviderIdState.new),
      ];
      for (final state in states) {
        state.deleting = true;
        state.deletionDone = Completer<void>();
        state.deletionError = null;
        state.deletionStack = null;
      }
      try {
        await Future.wait([for (final state in states) state.waitForIdle()]);
        await deletion();
      } catch (error, stack) {
        for (final state in states) {
          state.deletionError = error;
          state.deletionStack = stack;
        }
        rethrow;
      } finally {
        for (var i = 0; i < states.length; i++) {
          final state = states[i];
          state.deleting = false;
          state.deletionDone!.complete();
          state.deletionDone = null;
          if (state.activeMutations == 0) _states.remove(ids[i]);
        }
      }
    } finally {
      if (!gate.isCompleted) gate.complete();
    }
  }
}

class _ProviderIdState {
  bool deleting = false;
  int activeMutations = 0;
  Completer<void>? deletionDone;
  Object? deletionError;
  StackTrace? deletionStack;
  Completer<void>? _idle;

  Future<void> waitForIdle() {
    if (activeMutations == 0) return Future<void>.value();
    _idle ??= Completer<void>();
    return _idle!.future;
  }

  void completeWhenIdle() {
    if (activeMutations == 0 && !(_idle?.isCompleted ?? true)) {
      _idle!.complete();
      _idle = null;
    }
  }
}
