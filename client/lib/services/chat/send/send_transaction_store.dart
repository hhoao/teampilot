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

  SendTransaction begin(SendIntent intent) {
    final now = _now();
    final tx = SendTransaction(
      id: _newId(),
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
