import 'send_intent.dart';
import 'send_transaction.dart';

class SendChannelResult {
  const SendChannelResult({required this.accepted, this.mailId, this.error});

  final bool accepted;
  final String? mailId;
  final Object? error;
}

class SendProgressSink {
  SendProgressSink(this._onStep);

  final void Function(SendWorktreeStep step) _onStep;

  void worktree(SendWorktreeStep step) => _onStep(step);
}

abstract interface class SendSessionPort {
  Future<void> ensureSession(SendTransaction tx);
  Future<void> ensureConnected(
    SendTransaction tx, {
    required bool Function() cancelled,
  });
}

/// Optional step between the journal write and connect.
///
/// Kept separate from [SendSessionPort] so the pipeline can prove the
/// transaction is durable before a worktree is created (spec §发送管线).
abstract interface class SendWorktreePort {
  Future<bool> runWorktree(
    SendTransaction tx,
    SendProgressSink progress,
  );
}

abstract interface class SendTranscriptPort {
  Future<bool> awaitLanded(
    SendTransaction tx, {
    required bool Function() cancelled,
  });
  Future<bool> hasLanded(SendTransaction tx);
}

abstract interface class SendChannel {
  SendChannelKind get kind;
  Future<SendChannelResult> deliver(SendTransaction tx);
}

class SendPorts {
  const SendPorts({
    required this.session,
    required this.channel,
    required this.transcript,
    this.worktree,
  });

  final SendSessionPort session;
  final SendChannel channel;
  final SendTranscriptPort transcript;
  final SendWorktreePort? worktree;
}
