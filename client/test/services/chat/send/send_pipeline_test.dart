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
  _Session({this.failOn = ''});
  final String failOn;
  final calls = <String>[];

  @override
  Future<void> ensureSession(
    SendTransaction tx,
    SendProgressSink progress,
  ) async {
    calls.add('session');
    if (failOn == 'session') throw StateError('session failed');
  }

  @override
  Future<void> ensureConnected(
    SendTransaction tx, {
    required bool Function() cancelled,
  }) async {
    calls.add('connect');
    if (failOn == 'connect') throw StateError('connect failed');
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
  final bool landed = true;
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

void main() {
  late InMemoryFilesystem fs;
  late SendJournal journal;
  late SendTransactionStore store;
  late SendPipeline pipeline;

  setUp(() {
    fs = InMemoryFilesystem();
    journal = SendJournal(fs: fs, rootPath: '/teampilot');
    store = SendTransactionStore(
      journal: journal,
      workspaceId: 'ws',
      sessionId: 's1',
      newId: () => 'tx-1',
      onChanged: (_) {},
    );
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

  test('runs session -> journal -> connect -> deliver -> landed', () async {
    final tx = begin();
    final session = _Session();
    final channel = _Channel();
    final transcript = _Transcript();

    await pipeline.run(
      tx,
      store,
      SendPorts(session: session, channel: channel, transcript: transcript),
    );

    expect(session.calls, ['session', 'connect']);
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
}

class _GateSession implements SendSessionPort {
  _GateSession(this.gate);
  final Completer<void> gate;
  final started = Completer<void>();

  @override
  Future<void> ensureSession(
    SendTransaction tx,
    SendProgressSink progress,
  ) async {}

  @override
  Future<void> ensureConnected(
    SendTransaction tx, {
    required bool Function() cancelled,
  }) async {
    started.complete();
    await gate.future;
  }
}
