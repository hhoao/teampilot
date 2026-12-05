import 'package:teampilot/services/chat/send/send_intent.dart';
import 'package:teampilot/services/chat/send/send_transaction.dart';

SendTransaction _tx(
  String text, {
  SendPhase phase = SendPhase.submitted,
  SendFailure? failure,
}) =>
    SendTransaction(
      id: 'turn-$text',
      intent: SendIntent(
        workspaceId: 'ws',
        sessionId: 's1',
        memberId: 'team-lead',
        text: text,
        origin: SendOrigin.landing,
      ),
      channel: SendChannelKind.acp,
      phase: phase,
      failure: failure,
      createdAt: DateTime.utc(2026, 12, 2, 8),
      updatedAt: DateTime.utc(2026, 12, 2, 8),
    );

SendTransaction activeTx([String text = 'hello']) => _tx(text);
SendTransaction acceptedTx([String text = 'hello']) =>
    _tx(text, phase: SendPhase.accepted);
SendTransaction failedTx([String text = 'hello', SendFailureCode? code]) => _tx(
  text,
  phase: SendPhase.failed,
  failure: code == null ? null : SendFailure(code: code),
);
SendTransaction landedTx([String text = 'hello']) =>
    _tx(text, phase: SendPhase.landed);

SendTransaction worktreeTx(SendWorktreePhase phase, [String text = 'hello']) =>
    _tx(text).copyWith(
      worktree: SendWorktreeStep(phase: phase, log: 'worktree log'),
    );
