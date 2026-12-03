import 'send_intent.dart';
import 'send_journal.dart';
import 'send_state.dart';
import 'send_transaction.dart';

/// Owns the in-memory [SendState] for one session and enforces legal phase
/// transitions. Every mutation pushes the new state to [onChanged]; callers
/// persist with [persist] when durability is required.
class SendTransactionStore {
  SendTransactionStore({
    required SendJournal journal,
    required this.workspaceId,
    required this.sessionId,
    required String Function() newId,
    required void Function(SendState) onChanged,
    DateTime Function()? now,
  }) : _journal = journal,
       _newId = newId,
       _onChanged = onChanged,
       _now = now ?? (() => DateTime.now().toUtc());

  final SendJournal _journal;
  final String workspaceId;
  final String sessionId;
  final String Function() _newId;
  final void Function(SendState) _onChanged;
  final DateTime Function() _now;

  SendState _state = const SendState();
  SendState get state => _state;

  SendTransaction begin(SendIntent intent, {String? id}) {
    final requested = id?.trim();
    if (requested != null && requested.isNotEmpty) {
      final existing = _state.byId(requested);
      if (existing != null) return existing;
    }
    final now = _now();
    final tx = SendTransaction(
      id: requested != null && requested.isNotEmpty ? requested : _newId(),
      intent: intent,
      channel: intent.channelHint ?? SendChannelKind.acp,
      phase: SendPhase.submitted,
      createdAt: now,
      updatedAt: now,
    );
    _set(_state.upsert(tx));
    return tx;
  }

  void transition(
    String id,
    SendPhase phase, {
    SendWorktreeStep? worktree,
    SendFailure? failure,
    String? mailId,
    bool clearFailure = false,
  }) {
    final current = _state.byId(id);
    if (current == null) {
      throw StateError('SendTransaction $id does not exist');
    }
    if (!_canMove(current.phase, phase)) {
      throw StateError(
        'Illegal send transition ${current.phase.name} -> ${phase.name}',
      );
    }
    _set(
      _state.upsert(
        current.copyWith(
          phase: phase,
          worktree: worktree,
          failure: failure,
          clearFailure: clearFailure,
          mailId: mailId,
          updatedAt: _now(),
        ),
      ),
    );
  }

  /// Re-arms a failed transaction in place so the optimistic bubble keeps its
  /// position and id.
  void retry(String id) {
    final current = _state.byId(id);
    if (current == null || current.phase != SendPhase.failed) return;
    _set(
      _state.upsert(
        current.copyWith(
          phase: SendPhase.submitted,
          clearFailure: true,
          updatedAt: _now(),
        ),
      ),
    );
  }

  void upsert(SendTransaction tx) => _set(_state.upsert(tx));

  void remove(String id) => _set(_state.remove(id));

  Future<void> persist() => _journal.save(workspaceId, sessionId, _state);

  Future<void> restore() async {
    final rows = await _journal.load(workspaceId, sessionId);
    _set(SendState(transactions: List.unmodifiable(rows)));
  }

  /// Seeds a fresh store with the journal's resolved facts.
  ///
  /// Called when a pod is created (a reopened session): a landed send that
  /// created a worktree is a durable system message the transcript must show
  /// before — and independent of — the recovery pass. In-flight rows are left
  /// to [restoreWithRecovery], which can inspect the transcript.
  Future<void> hydrateResolvedRows() async {
    if (_state.transactions.isNotEmpty) return;
    final rows = await _journal.load(workspaceId, sessionId);
    final keep = <SendTransaction>[
      for (final tx in rows)
        if (tx.phase == SendPhase.landed &&
            tx.worktree.phase == SendWorktreePhase.created)
          tx,
    ];
    // A send started while the load was in flight owns the store.
    if (keep.isEmpty || _state.transactions.isNotEmpty) return;
    _set(SendState(transactions: List.unmodifiable(keep)));
  }

  /// Loads the journal and reconciles rows whose pipeline died with the app.
  ///
  /// Any row still in flight (submitted / launching / delivering) is turned
  /// into a retryable [SendFailureCode.interrupted] failure — the process that
  /// owned it is gone. Accepted rows are ambiguous: the prompt may already be
  /// in the transcript, so [hasLanded] decides whether to drop the row, fail
  /// it, or — when it cannot tell yet (null) — leave the row accepted and
  /// report the recovery as unresolved. Failed rows survive unchanged;
  /// landed/cancelled rows are discarded.
  ///
  /// Returns false when at least one accepted row stayed unresolved, so the
  /// caller can retry recovery after the transcript hydrates.
  Future<bool> restoreWithRecovery({
    required Future<bool?> Function(SendTransaction tx) hasLanded,
  }) async {
    final rows = await _journal.load(workspaceId, sessionId);
    final next = <SendTransaction>[];
    var resolved = true;
    for (final tx in rows) {
      switch (tx.phase) {
        case SendPhase.submitted:
        case SendPhase.launching:
        case SendPhase.delivering:
          next.add(_interrupted(tx));
        case SendPhase.accepted:
          final landed = await hasLanded(tx);
          if (landed == true) {
            // Keep a landed record when a worktree was created: the
            // transcript renders it as a system message above the turn.
            if (tx.worktree.phase == SendWorktreePhase.created) {
              next.add(tx.copyWith(phase: SendPhase.landed));
            }
            continue;
          }
          if (landed == null) {
            resolved = false;
            next.add(tx);
            continue;
          }
          next.add(_interrupted(tx));
        case SendPhase.failed:
          next.add(tx);
        case SendPhase.landed:
          if (tx.worktree.phase == SendWorktreePhase.created) {
            next.add(tx);
          }
          continue;
        case SendPhase.cancelled:
          continue;
      }
    }
    _set(SendState(transactions: List.unmodifiable(next)));
    await _journal.save(workspaceId, sessionId, _state);
    return resolved;
  }

  SendTransaction _interrupted(SendTransaction tx) => tx.copyWith(
    phase: SendPhase.failed,
    failure: const SendFailure(code: SendFailureCode.interrupted),
    updatedAt: _now(),
  );

  void _set(SendState next) {
    if (identical(next, _state)) return;
    _state = next;
    _onChanged(next);
  }

  static bool _canMove(SendPhase from, SendPhase to) {
    if (from == to) return true;
    if (from == SendPhase.landed || from == SendPhase.cancelled) return false;
    return switch (from) {
      SendPhase.submitted =>
        to == SendPhase.launching ||
            to == SendPhase.failed ||
            to == SendPhase.cancelled,
      SendPhase.launching =>
        to == SendPhase.delivering ||
            to == SendPhase.failed ||
            to == SendPhase.cancelled,
      SendPhase.delivering =>
        to == SendPhase.accepted ||
            to == SendPhase.landed ||
            to == SendPhase.failed ||
            to == SendPhase.cancelled,
      SendPhase.accepted => to == SendPhase.landed || to == SendPhase.failed,
      SendPhase.failed => to == SendPhase.submitted,
      SendPhase.landed || SendPhase.cancelled => false,
    };
  }
}
