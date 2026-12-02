import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot/services/chat/send/send_intent.dart';
import 'package:teampilot/services/chat/send/send_journal.dart';
import 'package:teampilot/services/chat/send/send_state.dart';
import 'package:teampilot/services/chat/send/send_transaction.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../../../support/in_memory_filesystem.dart';

SendTransaction _tx(String id, {SendPhase phase = SendPhase.submitted}) =>
    SendTransaction(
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
      createdAt: DateTime.utc(2026, 12, 2, 8),
      updatedAt: DateTime.utc(2026, 12, 2, 8),
    );

void main() {
  late InMemoryFilesystem fs;
  late SendJournal journal;

  setUp(() {
    fs = InMemoryFilesystem();
    journal = SendJournal(fs: fs, rootPath: '/teampilot');
  });

  test('round-trips a state from a fresh journal instance', () async {
    final state = SendState(transactions: [_tx('a'), _tx('b')]);
    await journal.save('ws', 's1', state);

    final reloaded = SendJournal(fs: fs, rootPath: '/teampilot');
    expect(await reloaded.load('ws', 's1'), state.transactions);
  });

  test('save replaces a row with the same id instead of appending', () async {
    final first = _tx('a');
    await journal.save('ws', 's1', SendState(transactions: [first]));
    final accepted = first.copyWith(phase: SendPhase.accepted);
    await journal.save('ws', 's1', SendState(transactions: [accepted]));

    expect((await journal.load('ws', 's1')).single.phase, SendPhase.accepted);
  });

  test('missing or corrupt files load as empty', () async {
    expect(await journal.load('ws', 'missing'), isEmpty);
    final file = WorkspaceLayout(
      teampilotRoot: '/teampilot',
      fs: fs,
    ).sendJournalFile('ws', 's1');
    await fs.ensureDir(fs.pathContext.dirname(file));
    await fs.writeString(file, '{not json');
    expect(await journal.load('ws', 's1'), isEmpty);
  });

  test('sessions are isolated', () async {
    await journal.save('ws', 's1', SendState(transactions: [_tx('a')]));
    expect(await journal.load('ws', 's2'), isEmpty);
  });
}
