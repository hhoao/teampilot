import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/chat/send/send_intent.dart';
import 'package:teampilot/services/chat/send/send_journal.dart';
import 'package:teampilot/services/chat/send/send_state.dart';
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
  late SendState emitted;
  late SendTransactionStore store;
  var counter = 0;

  setUp(() {
    final fs = InMemoryFilesystem();
    journal = SendJournal(fs: fs, rootPath: '/teampilot');
    emitted = const SendState();
    counter = 0;
    store = SendTransactionStore(
      journal: journal,
      workspaceId: 'ws',
      sessionId: 's1',
      newId: () => 'id-${++counter}',
      now: () => DateTime.utc(2026, 12, 2, 8, 0, counter),
      onChanged: (state) => emitted = state,
    );
  });

  test(
    'begin creates a submitted transaction with a stable client turn id',
    () {
      final tx = store.begin(_intent());
      expect(tx.id, 'id-1');
      expect(tx.phase, SendPhase.submitted);
      expect(tx.channel, SendChannelKind.acp);
      expect(store.state.byId(tx.id), tx);
      expect(emitted.byId(tx.id), tx);
    },
  );

  test('transitions are legal-only and do not mutate on rejection', () {
    final tx = store.begin(_intent());
    store.transition(tx.id, SendPhase.launching);
    store.transition(tx.id, SendPhase.delivering);
    store.transition(tx.id, SendPhase.landed);
    expect(
      () => store.transition(tx.id, SendPhase.delivering),
      throwsA(isA<StateError>()),
    );
    expect(store.state.byId(tx.id)!.phase, SendPhase.landed);
  });

  test('retry reuses the same id and keeps the bubble position', () {
    final tx = store.begin(_intent());
    store.transition(
      tx.id,
      SendPhase.failed,
      failure: const SendFailure(code: SendFailureCode.connect),
    );
    store.retry(tx.id);
    expect(store.state.transactions.single.id, tx.id);
    expect(store.state.transactions.single.phase, SendPhase.submitted);
    expect(store.state.transactions.single.failure, isNull);
  });

  test('persist and restore round-trip through the journal', () async {
    final first = store.begin(_intent(text: 'one'));
    store.transition(first.id, SendPhase.launching);
    await store.persist();

    final restored = SendTransactionStore(
      journal: journal,
      workspaceId: 'ws',
      sessionId: 's1',
      newId: () => 'never',
      onChanged: (_) {},
    );
    await restored.restore();
    expect(restored.state.transactions.single.id, first.id);
    expect(restored.state.transactions.single.phase, SendPhase.launching);
  });
}
