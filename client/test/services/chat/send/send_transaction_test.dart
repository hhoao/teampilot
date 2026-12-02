import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/chat/send/send_intent.dart';
import 'package:teampilot/services/chat/send/send_state.dart';
import 'package:teampilot/services/chat/send/send_transaction.dart';

SendTransaction _tx(
  String id, {
  SendPhase phase = SendPhase.submitted,
  DateTime? createdAt,
}) => SendTransaction(
  id: id,
  intent: SendIntent(
    workspaceId: 'ws',
    sessionId: 's1',
    memberId: 'team-lead',
    text: 'hello',
    origin: SendOrigin.landing,
  ),
  channel: SendChannelKind.acp,
  phase: phase,
  createdAt: createdAt ?? DateTime.utc(2026, 12, 2, 8),
  updatedAt: createdAt ?? DateTime.utc(2026, 12, 2, 8),
);

void main() {
  test('round-trips through JSON including attachments and worktree', () {
    final tx = _tx('a').copyWith(
      phase: SendPhase.accepted,
      channel: SendChannelKind.pty,
      attachments: const [
        SendAttachment(path: '/tmp/a.png', name: 'a.png', mime: 'image/png'),
      ],
      worktree: const SendWorktreeStep(
        phase: SendWorktreePhase.created,
        log: 'HEAD is now at abc',
      ),
      mailId: 'mail-1',
    );

    final restored = SendTransaction.fromJson(tx.toJson())!;
    expect(restored, tx);
  });

  test('rejects unknown phase strings instead of guessing', () {
    final json = _tx('a').toJson()..['phase'] = 'teleported';
    expect(SendTransaction.fromJson(json), isNull);
  });

  test('head is the last visible transaction and skips landed/cancelled', () {
    final state = SendState(
      transactions: [
        _tx('a', phase: SendPhase.landed),
        _tx('b', phase: SendPhase.accepted),
        _tx('c', phase: SendPhase.cancelled),
        _tx('d', phase: SendPhase.failed),
        _tx('e', phase: SendPhase.launching),
      ],
    );
    expect(state.head?.id, 'e');
    expect(state.visible.map((t) => t.id), ['b', 'd', 'e']);
    expect(state.byId('b')?.phase, SendPhase.accepted);
  });

  test('transaction with no attachment defaults to an empty list', () {
    expect(_tx('a').attachments, isEmpty);
    expect(_tx('a').worktree.phase, SendWorktreePhase.none);
  });
}
