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
  Future<void> ensureSession(
    SendTransaction tx,
    SendProgressSink progress,
  );
  Future<void> ensureConnected(
    SendTransaction tx, {
    required bool Function() cancelled,
  });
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
  });

  final SendSessionPort session;
  final SendChannel channel;
  final SendTranscriptPort transcript;
}
