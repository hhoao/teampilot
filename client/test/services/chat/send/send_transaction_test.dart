import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot/services/chat/send/send_intent.dart';
import 'package:teampilot/services/chat/send/send_state.dart';
import 'package:teampilot/services/chat/send/send_transaction.dart';
import 'package:teampilot/services/git/auto_worktree_plan.dart';

const _plan = AutoWorktreePlan(
  mainRepoPath: '/repo',
  baseOid: 'abc123',
  branch: 'wt-test',
  worktreePath: '/repo-wt',
);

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

  test('round-trips intent identity fields including the worktree plan', () {
    final tx = SendTransaction(
      id: 'a',
      intent: const SendIntent(
        workspaceId: 'ws',
        sessionId: 's1',
        memberId: 'team-lead',
        text: 'hello',
        origin: SendOrigin.history,
        workingDirectory: '/repo/sub',
        autoWorktree: _plan,
        purpose: SessionPurpose.teamGeneration,
        workflowId: 'wf-1',
        replacesMessageId: 'm-0',
      ),
      channel: SendChannelKind.mailbox,
      phase: SendPhase.delivering,
      createdAt: DateTime.utc(2026, 12, 2, 8),
      updatedAt: DateTime.utc(2026, 12, 2, 9),
    );

    final restored = SendTransaction.fromJson(tx.toJson())!;
    expect(restored, tx);
    expect(restored.intent.purpose, SessionPurpose.teamGeneration);
    expect(restored.intent.workingDirectory, '/repo/sub');
    expect(restored.intent.autoWorktree, _plan);
    expect(restored.intent.autoWorktree!.branch, 'wt-test');
    expect(restored.intent.workflowId, 'wf-1');
    expect(restored.intent.replacesMessageId, 'm-0');
  });

  test('copyWith attachments preserves the rest of the intent', () {
    final tx = SendTransaction(
      id: 'a',
      intent: const SendIntent(
        workspaceId: 'ws',
        sessionId: 's1',
        memberId: 'team-lead',
        text: 'hello',
        origin: SendOrigin.edit,
        workingDirectory: '/repo/sub',
        autoWorktree: _plan,
        purpose: SessionPurpose.teamGeneration,
        workflowId: 'wf-1',
        replacesMessageId: 'm-0',
      ),
      channel: SendChannelKind.acp,
      phase: SendPhase.submitted,
      createdAt: DateTime.utc(2026, 12, 2, 8),
      updatedAt: DateTime.utc(2026, 12, 2, 8),
    );

    final updated = tx.copyWith(
      attachments: const [
        SendAttachment(path: '/tmp/a.png', name: 'a.png', mime: 'image/png'),
      ],
    );

    expect(updated.attachments, hasLength(1));
    expect(updated.intent.replacesMessageId, 'm-0');
    expect(updated.intent.workflowId, 'wf-1');
    expect(updated.intent.purpose, SessionPurpose.teamGeneration);
    expect(updated.intent.workingDirectory, '/repo/sub');
    expect(updated.intent.autoWorktree, _plan);
    expect(updated.createdAt, tx.createdAt);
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
