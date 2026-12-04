import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/chat/send/send_intent.dart';
import 'package:teampilot/services/chat/send/send_journal.dart';
import 'package:teampilot/services/chat/send/send_pipeline.dart';
import 'package:teampilot/services/chat/send/send_ports.dart';
import 'package:teampilot/services/chat/send/send_transaction.dart';
import 'package:teampilot/services/chat/send/send_transaction_store.dart';

import '../../../support/in_memory_filesystem.dart';

class _Session implements SendSessionPort {
  _Session({this.failOn = '', this.onConnect});
  final String failOn;
  final void Function()? onConnect;
  final calls = <String>[];

  @override
  Future<void> ensureSession(SendTransaction tx) async {
    calls.add('session');
    if (failOn == 'session') throw StateError('session failed');
  }

  @override
  Future<void> ensureConnected(
    SendTransaction tx, {
    required bool Function() cancelled,
  }) async {
    calls.add('connect');
    onConnect?.call();
    if (failOn == 'connect') throw StateError('connect failed');
  }
}

class _Worktree implements SendWorktreePort {
  _Worktree({this.fail = false, this.onRun});
  final bool fail;
  final void Function()? onRun;
  final calls = <String>[];

  @override
  Future<bool> runWorktree(
    SendTransaction tx,
    SendProgressSink progress,
  ) async {
    calls.add('worktree');
    onRun?.call();
    progress.worktree(
      const SendWorktreeStep(phase: SendWorktreePhase.creating),
    );
    if (fail) throw StateError('worktree failed');
    return true;
  }
}

class _Channel implements SendChannel {
  _Channel({this.accepted = true});
  final bool accepted;
  final calls = <String>[];

  @override
  SendChannelKind get kind => SendChannelKind.acp;

  @override
  Future<SendChannelResult> deliver(SendTransaction tx) async {
    calls.add('deliver');
    return SendChannelResult(accepted: accepted, mailId: accepted ? 'm1' : null);
  }
}

class _Transcript implements SendTranscriptPort {
  _Transcript({this.landed = true});
  final bool landed;
  final calls = <String>[];

  @override
  Future<bool> awaitLanded(
    SendTransaction tx, {
    required bool Function() cancelled,
  }) async {
    calls.add('await');
    return landed;
  }

  @override
  Future<bool> hasLanded(SendTransaction tx) async => landed;
}

class _GateSession implements SendSessionPort {
  _GateSession(this.gate);
  final Completer<void> gate;
  final started = Completer<void>();

  @override
  Future<void> ensureSession(SendTransaction tx) async {}

  @override
  Future<void> ensureConnected(
    SendTransaction tx, {
    required bool Function() cancelled,
  }) async {
    started.complete();
    await gate.future;
  }
}

class _GateChannel implements SendChannel {
  _GateChannel(this.gate);
  final Completer<void> gate;
  final started = Completer<void>();

  @override
  SendChannelKind get kind => SendChannelKind.acp;

  @override
  Future<SendChannelResult> deliver(SendTransaction tx) async {
    started.complete();
    await gate.future;
    return const SendChannelResult(accepted: true);
  }
}

class _GateTranscript implements SendTranscriptPort {
  _GateTranscript(this.gate);
  final Completer<void> gate;
  final started = Completer<void>();

  @override
  Future<bool> awaitLanded(
    SendTransaction tx, {
    required bool Function() cancelled,
  }) async {
    started.complete();
    await gate.future;
    return true;
  }

  @override
  Future<bool> hasLanded(SendTransaction tx) async => false;
}

class _FailingWrites extends InMemoryFilesystem {
  @override
  Future<void> atomicWrite(String path, String content) async {
    throw StateError('disk full');
  }
}

void main() {
  late InMemoryFilesystem fs;
  late SendJournal journal;
  late SendTransactionStore store;
  late SendPipeline pipeline;

  void buildStore({InMemoryFilesystem? filesystem}) {
    fs = filesystem ?? InMemoryFilesystem();
    journal = SendJournal(fs: fs, rootPath: '/teampilot');
    store = SendTransactionStore(
      journal: journal,
      workspaceId: 'ws',
      sessionId: 's1',
      newId: () => 'tx-1',
      onChanged: (_) {},
    );
  }

  bool journaled() =>
      fs.files.keys.any((path) => path.endsWith('send-journal.json'));

  setUp(() {
    buildStore();
    pipeline = SendPipeline();
  });

  SendTransaction begin() => store.begin(
    SendIntent(
      workspaceId: 'ws',
      sessionId: 's1',
      memberId: 'team-lead',
      text: 'hello',
      origin: SendOrigin.landing,
    ),
  );

  test('journals before worktree, connect, and delivery', () async {
    final tx = begin();
    var journaledAtWorktree = false;
    var journaledAtConnect = false;
    final worktree = _Worktree(onRun: () => journaledAtWorktree = journaled());
    final session = _Session(
      onConnect: () => journaledAtConnect = journaled(),
    );
    final channel = _Channel();
    final transcript = _Transcript();

    await pipeline.run(
      tx,
      store,
      SendPorts(
        session: session,
        channel: channel,
        transcript: transcript,
        worktree: worktree,
      ),
    );

    expect(journaledAtWorktree, isTrue);
    expect(journaledAtConnect, isTrue);
    expect(session.calls, ['session', 'connect']);
    expect(worktree.calls, ['worktree']);
    expect(channel.calls, ['deliver']);
    expect(transcript.calls, ['await']);
    expect(store.state.byId(tx.id), isNull);
    expect(await journal.load('ws', 's1'), isEmpty);
  });

  test('session failure lands in failed without calling the channel', () async {
    final tx = begin();
    final session = _Session(failOn: 'session');
    final channel = _Channel();

    await pipeline.run(
      tx,
      store,
      SendPorts(session: session, channel: channel, transcript: _Transcript()),
    );

    expect(channel.calls, isEmpty);
    expect(store.state.byId(tx.id)!.phase, SendPhase.failed);
    expect(store.state.byId(tx.id)!.failure!.code, SendFailureCode.sessionOpen);
  });

  test('journal write failure fails before connect and delivery', () async {
    buildStore(filesystem: _FailingWrites());
    final tx = begin();
    final session = _Session();
    final channel = _Channel();

    await pipeline.run(
      tx,
      store,
      SendPorts(session: session, channel: channel, transcript: _Transcript()),
    );

    expect(session.calls, ['session']);
    expect(channel.calls, isEmpty);
    expect(store.state.byId(tx.id)!.phase, SendPhase.failed);
    expect(
      store.state.byId(tx.id)!.failure!.code,
      SendFailureCode.journalWrite,
    );
  });

  test('worktree failure fails before connect and delivery', () async {
    final tx = begin();
    final session = _Session();
    final channel = _Channel();

    await pipeline.run(
      tx,
      store,
      SendPorts(
        session: session,
        channel: channel,
        transcript: _Transcript(),
        worktree: _Worktree(fail: true),
      ),
    );

    expect(session.calls, ['session']);
    expect(channel.calls, isEmpty);
    expect(store.state.byId(tx.id)!.failure!.code, SendFailureCode.worktree);
  });

  test('connect failure lands in failed with the connect code', () async {
    final tx = begin();
    final session = _Session(failOn: 'connect');

    await pipeline.run(
      tx,
      store,
      SendPorts(
        session: session,
        channel: _Channel(),
        transcript: _Transcript(),
      ),
    );

    expect(store.state.byId(tx.id)!.failure!.code, SendFailureCode.connect);
  });

  test('delivery rejection lands in failed and is retryable', () async {
    final tx = begin();
    final session = _Session();
    final channel = _Channel(accepted: false);

    await pipeline.run(
      tx,
      store,
      SendPorts(session: session, channel: channel, transcript: _Transcript()),
    );

    expect(store.state.byId(tx.id)!.phase, SendPhase.failed);
    expect(store.state.byId(tx.id)!.failure!.code, SendFailureCode.delivery);
  });

  test('a transcript that never lands keeps the accepted row', () async {
    final tx = begin();

    await pipeline.run(
      tx,
      store,
      SendPorts(
        session: _Session(),
        channel: _Channel(),
        transcript: _Transcript(landed: false),
      ),
    );

    expect(store.state.byId(tx.id)!.phase, SendPhase.accepted);
  });

  test('cancel during connect stops before delivery', () async {
    final tx = begin();
    final gate = Completer<void>();
    final session = _GateSession(gate);
    final channel = _Channel();

    final run = pipeline.run(
      tx,
      store,
      SendPorts(session: session, channel: channel, transcript: _Transcript()),
    );
    await session.started.future;
    pipeline.cancel(tx.id, store);
    gate.complete();
    await run;

    expect(channel.calls, isEmpty);
    expect(store.state.byId(tx.id), isNull);
  });

  test('cancel during delivery removes the row', () async {
    final tx = begin();
    final gate = Completer<void>();
    final channel = _GateChannel(gate);

    final run = pipeline.run(
      tx,
      store,
      SendPorts(
        session: _Session(),
        channel: channel,
        transcript: _Transcript(),
      ),
    );
    await channel.started.future;
    pipeline.cancel(tx.id, store);
    gate.complete();
    await run;

    expect(store.state.byId(tx.id), isNull);
  });

  test('cancel while awaiting landing removes the accepted row', () async {
    final tx = begin();
    final gate = Completer<void>();
    final transcript = _GateTranscript(gate);

    final run = pipeline.run(
      tx,
      store,
      SendPorts(
        session: _Session(),
        channel: _Channel(),
        transcript: transcript,
      ),
    );
    await transcript.started.future;
    pipeline.cancel(tx.id, store);
    gate.complete();
    await run;

    expect(store.state.byId(tx.id), isNull);
  });

  test('cancelling a failed row does not poison its retry', () async {
    final tx = begin();
    await pipeline.run(
      tx,
      store,
      SendPorts(
        session: _Session(failOn: 'connect'),
        channel: _Channel(),
        transcript: _Transcript(),
      ),
    );
    expect(store.state.byId(tx.id)!.phase, SendPhase.failed);

    pipeline.cancel(tx.id, store);
    store.retry(tx.id);
    final channel = _Channel();

    await pipeline.run(
      tx,
      store,
      SendPorts(
        session: _Session(),
        channel: channel,
        transcript: _Transcript(),
      ),
    );

    expect(channel.calls, ['deliver']);
    expect(store.state.byId(tx.id), isNull);
  });
}
