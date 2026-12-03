import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/chat/send/send_intent.dart';
import 'package:teampilot/services/chat/send/send_journal.dart';
import 'package:teampilot/services/chat/send/send_transaction.dart';
import 'package:teampilot/services/chat/send/send_transaction_store.dart';

import '../../../support/in_memory_filesystem.dart';

SendIntent _intent({String text = 'hello'}) => SendIntent(
  workspaceId: 'ws',
  sessionId: 's1',
  memberId: 'team-lead',
  text: text,
  origin: SendOrigin.landing,
);

void main() {
  late SendJournal journal;
  late SendTransactionStore store;
  var counter = 0;

  setUp(() {
    final fs = InMemoryFilesystem();
    journal = SendJournal(fs: fs, rootPath: '/teampilot');
    counter = 0;
    store = SendTransactionStore(
      journal: journal,
      workspaceId: 'ws',
      sessionId: 's1',
      newId: () => 'id-${++counter}',
      now: () => DateTime.utc(2026, 12, 2, 8, 0, counter),
      onChanged: (_) {},
    );
  });

  SendTransactionStore restoredStore() => SendTransactionStore(
    journal: journal,
    workspaceId: 'ws',
    sessionId: 's1',
    newId: () => 'never',
    onChanged: (_) {},
  );

  test('accepted rows with no landed turn become interrupted failures', () async {
    final working = store.begin(_intent());
    store.transition(working.id, SendPhase.launching);
    store.transition(working.id, SendPhase.delivering);
    store.transition(working.id, SendPhase.accepted);
    await store.persist();

    final restored = restoredStore();
    await restored.restoreWithRecovery(hasLanded: (_) async => false);

    expect(restored.state.transactions.single.phase, SendPhase.failed);
    expect(
      restored.state.transactions.single.failure!.code,
      SendFailureCode.interrupted,
    );
  });

  test('a fresh store hydrates landed worktree rows from the journal', () async {
    final working = store.begin(_intent());
    store.transition(
      working.id,
      SendPhase.launching,
      worktree: const SendWorktreeStep(phase: SendWorktreePhase.creating),
    );
    store.transition(
      working.id,
      SendPhase.launching,
      worktree: const SendWorktreeStep(phase: SendWorktreePhase.created),
    );
    store.transition(working.id, SendPhase.delivering);
    store.transition(working.id, SendPhase.accepted);
    store.transition(working.id, SendPhase.landed);
    await store.persist();

    final hydrated = restoredStore();
    await hydrated.hydrateResolvedRows();

    expect(hydrated.state.transactions.single.phase, SendPhase.landed);
    expect(
      hydrated.state.transactions.single.worktree.phase,
      SendWorktreePhase.created,
    );
  });

  test('hydrating a fresh store leaves in-flight rows for recovery', () async {
    final working = store.begin(_intent());
    store.transition(working.id, SendPhase.launching);
    await store.persist();

    final hydrated = restoredStore();
    await hydrated.hydrateResolvedRows();

    expect(hydrated.state.transactions, isEmpty);
  });

  test('an accepted worktree send keeps a landed system record', () async {
    final working = store.begin(_intent());
    store.transition(
      working.id,
      SendPhase.launching,
      worktree: const SendWorktreeStep(phase: SendWorktreePhase.creating),
    );
    store.transition(
      working.id,
      SendPhase.launching,
      worktree: const SendWorktreeStep(phase: SendWorktreePhase.created),
    );
    store.transition(working.id, SendPhase.delivering);
    store.transition(working.id, SendPhase.accepted);
    await store.persist();

    final restored = restoredStore();
    await restored.restoreWithRecovery(hasLanded: (_) async => true);

    final row = restored.state.transactions.single;
    expect(row.phase, SendPhase.landed);
    expect(row.worktree.phase, SendWorktreePhase.created);
  });

  test('accepted rows whose turn already landed are dropped', () async {
    final working = store.begin(_intent());
    store.transition(working.id, SendPhase.launching);
    store.transition(working.id, SendPhase.delivering);
    store.transition(working.id, SendPhase.accepted);
    await store.persist();

    final restored = restoredStore();
    await restored.restoreWithRecovery(hasLanded: (_) async => true);

    expect(restored.state.transactions, isEmpty);
  });

  test('an unknown landed answer keeps the accepted row and stays unresolved', () async {
    final working = store.begin(_intent());
    store.transition(working.id, SendPhase.launching);
    store.transition(working.id, SendPhase.delivering);
    store.transition(working.id, SendPhase.accepted);
    await store.persist();

    final restored = restoredStore();
    final resolved = await restored.restoreWithRecovery(
      hasLanded: (_) async => null,
    );

    expect(resolved, isFalse);
    expect(restored.state.transactions.single.phase, SendPhase.accepted);

    expect(
      await restored.restoreWithRecovery(hasLanded: (_) async => true),
      isTrue,
    );
    expect(restored.state.transactions, isEmpty);
  });

  test('in-flight rows recover as interrupted without probing the transcript', () async {
    final submitted = store.begin(_intent(text: 'submitted'));
    final launching = store.begin(_intent(text: 'launching'));
    store.transition(launching.id, SendPhase.launching);
    final delivering = store.begin(_intent(text: 'delivering'));
    store.transition(delivering.id, SendPhase.launching);
    store.transition(delivering.id, SendPhase.delivering);
    await store.persist();

    var probes = 0;
    final restored = restoredStore();
    await restored.restoreWithRecovery(
      hasLanded: (_) async {
        probes++;
        return false;
      },
    );

    expect(probes, 0);
    expect(restored.state.transactions, hasLength(3));
    for (final tx in restored.state.transactions) {
      expect(tx.phase, SendPhase.failed);
      expect(tx.failure!.code, SendFailureCode.interrupted);
    }
    expect(
      restored.state.transactions.map((tx) => tx.id),
      containsAll([submitted.id, launching.id, delivering.id]),
    );
  });

  test('failed rows survive and terminal rows are dropped', () async {
    final failed = store.begin(_intent(text: 'failed'));
    store.transition(
      failed.id,
      SendPhase.failed,
      failure: const SendFailure(code: SendFailureCode.delivery),
    );
    final landed = store.begin(_intent(text: 'landed'));
    store.transition(landed.id, SendPhase.launching);
    store.transition(landed.id, SendPhase.delivering);
    store.transition(landed.id, SendPhase.landed);
    await store.persist();

    final restored = restoredStore();
    await restored.restoreWithRecovery(hasLanded: (_) async => false);

    expect(restored.state.transactions.single.id, failed.id);
    expect(
      restored.state.transactions.single.failure!.code,
      SendFailureCode.delivery,
    );
  });

  test('recovery persists the recovered state', () async {
    final working = store.begin(_intent());
    store.transition(working.id, SendPhase.launching);
    await store.persist();

    final restored = restoredStore();
    await restored.restoreWithRecovery(hasLanded: (_) async => false);

    final reread = await journal.load('ws', 's1');
    expect(reread.single.phase, SendPhase.failed);
    expect(reread.single.failure!.code, SendFailureCode.interrupted);
  });
}
