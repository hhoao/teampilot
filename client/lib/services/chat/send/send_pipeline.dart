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
    _cancelled.add(id);
    final phase = store.state.byId(id)?.phase;
    if (phase == SendPhase.submitted ||
        phase == SendPhase.launching ||
        phase == SendPhase.delivering) {
      store.remove(id);
      unawaited(_persist(store));
    }
  }

  Future<void> run(
    SendTransaction tx,
    SendTransactionStore store,
    SendPorts ports,
  ) async {
    bool cancelled() => isCancelled(tx.id);

    try {
      final progress = SendProgressSink((step) {
        final current = store.state.byId(tx.id);
        if (current == null) return;
        store.transition(tx.id, SendPhase.launching, worktree: step);
      });
      await ports.session.ensureSession(tx, progress);
      if (cancelled()) return;

      await store.persist();
      final phase = store.state.byId(tx.id)?.phase;
      if (phase == SendPhase.submitted) {
        store.transition(tx.id, SendPhase.launching);
      }

      await ports.session.ensureConnected(tx, cancelled: cancelled);
      if (cancelled()) return;

      store.transition(tx.id, SendPhase.delivering);
      final result = await ports.channel.deliver(tx);
      if (cancelled()) return;
      if (!result.accepted) {
        _fail(tx.id, store, SendFailureCode.delivery, result.error);
        return;
      }
      store.transition(tx.id, SendPhase.accepted, mailId: result.mailId);

      final landed = await ports.transcript.awaitLanded(
        tx,
        cancelled: cancelled,
      );
      if (cancelled()) return;
      if (landed) {
        store.remove(tx.id);
        await _persist(store);
      }
    } on Object catch (error, stackTrace) {
      if (cancelled()) return;
      appLogger.w(
        '[send] pipeline failed id=${tx.id}',
        error: error,
        stackTrace: stackTrace,
      );
      final phase = store.state.byId(tx.id)?.phase;
      final code = switch (phase) {
        SendPhase.submitted => SendFailureCode.sessionOpen,
        SendPhase.launching => SendFailureCode.connect,
        _ => SendFailureCode.delivery,
      };
      _fail(tx.id, store, code, error);
    }
  }

  void _fail(
    String id,
    SendTransactionStore store,
    SendFailureCode code,
    Object? error,
  ) {
    final current = store.state.byId(id);
    if (current == null || current.phase == SendPhase.failed) return;
    store.transition(
      id,
      SendPhase.failed,
      failure: SendFailure(code: code, raw: error?.toString()),
    );
    unawaited(_persist(store));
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
