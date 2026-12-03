import 'dart:async';

import '../../../utils/logging/logger.dart';
import 'send_ports.dart';
import 'send_transaction.dart';
import 'send_transaction_store.dart';

class SendPipeline {
  SendPipeline();

  final Set<String> _cancelled = <String>{};

  bool isCancelled(String id) => _cancelled.contains(id);

  void cancel(String id, SendTransactionStore store) {
    final phase = store.state.byId(id)?.phase;
    if (phase == null ||
        phase == SendPhase.failed ||
        phase == SendPhase.landed) {
      return;
    }
    _cancelled.add(id);
    store.remove(id);
    unawaited(_persist(store));
  }

  Future<void> run(
    SendTransaction tx,
    SendTransactionStore store,
    SendPorts ports,
  ) async {
    bool cancelled() => isCancelled(tx.id);
    var stage = SendFailureCode.sessionOpen;

    try {
      await ports.session.ensureSession(tx);
      if (cancelled() || store.state.byId(tx.id) == null) return;

      stage = SendFailureCode.journalWrite;
      try {
        await store.persist();
      } on Object catch (error, stackTrace) {
        _logFailure(tx.id, error, stackTrace);
        _fail(tx.id, store, SendFailureCode.journalWrite, error);
        return;
      }
      if (cancelled() || store.state.byId(tx.id) == null) return;

      if (store.state.byId(tx.id)!.phase == SendPhase.submitted) {
        store.transition(tx.id, SendPhase.launching);
      }

      final worktree = ports.worktree;
      if (worktree != null) {
        stage = SendFailureCode.worktree;
        final progress = SendProgressSink((step) {
          final current = store.state.byId(tx.id);
          if (current == null || current.phase != SendPhase.launching) return;
          store.transition(tx.id, SendPhase.launching, worktree: step);
        });
        final ok = await worktree.runWorktree(tx, progress);
        if (cancelled() || store.state.byId(tx.id) == null) return;
        if (!ok) {
          _fail(tx.id, store, SendFailureCode.worktree, null);
          return;
        }
      }

      stage = SendFailureCode.connect;
      await ports.session.ensureConnected(tx, cancelled: cancelled);
      if (cancelled() || store.state.byId(tx.id) == null) return;

      stage = SendFailureCode.delivery;
      store.transition(tx.id, SendPhase.delivering);
      final result = await ports.channel.deliver(tx);
      if (cancelled() || store.state.byId(tx.id) == null) return;
      if (!result.accepted) {
        _fail(tx.id, store, SendFailureCode.delivery, result.error);
        return;
      }
      store.transition(tx.id, SendPhase.accepted, mailId: result.mailId);

      final landed = await ports.transcript.awaitLanded(
        tx,
        cancelled: cancelled,
      );
      if (cancelled() || store.state.byId(tx.id) == null) return;
      if (landed) {
        // A created worktree is part of the turn's story: keep the row as a
        // landed record so the transcript can show the system message above
        // the conversation. Plain sends drop their row.
        final row = store.state.byId(tx.id);
        if (row?.worktree.phase == SendWorktreePhase.created) {
          store.transition(tx.id, SendPhase.landed);
        } else {
          store.remove(tx.id);
        }
        await _persist(store);
      } else {
        appLogger.i('[send] not landed id=${tx.id}; keeping the bubble');
      }
    } on Object catch (error, stackTrace) {
      if (cancelled()) return;
      _logFailure(tx.id, error, stackTrace);
      _fail(tx.id, store, stage, error);
    } finally {
      _cancelled.remove(tx.id);
    }
  }

  void _logFailure(String id, Object error, StackTrace stackTrace) {
    appLogger.w(
      '[send] pipeline failed id=$id',
      error: error,
      stackTrace: stackTrace,
    );
  }

  void _fail(
    String id,
    SendTransactionStore store,
    SendFailureCode code,
    Object? error,
  ) {
    final current = store.state.byId(id);
    if (current == null) return;
    final phase = current.phase;
    final canFail =
        phase == SendPhase.submitted ||
        phase == SendPhase.launching ||
        phase == SendPhase.delivering ||
        phase == SendPhase.accepted;
    if (!canFail) return;
    store.transition(
      id,
      SendPhase.failed,
      failure: SendFailure(code: code, raw: error?.toString()),
    );
    // A failed session create has no session directory to write into; saving
    // would create a phantom directory for a session that never existed.
    if (code != SendFailureCode.sessionOpen) {
      unawaited(_persist(store));
    }
  }

  Future<void> _persist(SendTransactionStore store) async {
    try {
      await store.persist();
    } on Object catch (error, stackTrace) {
      appLogger.w(
        '[send] journal save failed',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }
}
