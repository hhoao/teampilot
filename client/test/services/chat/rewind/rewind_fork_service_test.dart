import 'dart:io';

import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/chat/rewind/rewind_fork_service.dart';
import 'package:teampilot/services/chat/rewind/seat_rewind_paths.dart';
import 'package:teampilot/services/chat/rewind/seat_rewind_store.dart';

void main() {
  late Directory tmpDir;

  setUp(() async {
    tmpDir = await Directory.systemTemp.createTemp('rewind-fork-');
  });

  tearDown(() async {
    if (tmpDir.existsSync()) {
      await tmpDir.delete(recursive: true);
    }
  });

  test('rewind stops, restores, then relaunches', () async {
    final tmp = tmpDir.path;
    final store = await _personalStore(tmp);
    final first = await store.commitTurn(
      messageId: 'm1',
      nativeSessionId: 'sid-1',
    );
    await File('$tmp/work/claude/projects/a.jsonl').writeAsString('two');
    await store.commitTurn(messageId: 'm2', nativeSessionId: 'sid-2');
    final seat = _FakeSeatProcess();

    await RewindForkService().rewind(
      store: store,
      seat: seat,
      commit: first.commit,
    );

    expect(
      await File('$tmp/work/claude/projects/a.jsonl').readAsString(),
      'one',
    );
    expect(seat.events, [
      'stopAndWait',
      'recordNativeSessionId:sid-1',
      'relaunch',
    ]);
  });

  test('rewind refuses an in-flight turn', () async {
    final store = await _personalStore(tmpDir.path);
    final seat = _FakeSeatProcess(turnInFlight: true);

    await expectLater(
      RewindForkService().rewind(store: store, seat: seat, commit: 'unused'),
      throwsA(isA<StateError>()),
    );
    expect(seat.events, isEmpty);
  });

  test('rewind allows a remote runtime seat', () async {
    final store = await _personalStore(tmpDir.path);
    final first = await store.commitTurn(messageId: 'm1');
    final seat = _FakeSeatProcess(localRuntime: false);

    // Remote runtimes are no longer refused: the seat is stopped, restored,
    // and relaunched exactly like a local one (work-plane contexts carry the
    // remote git runner now).
    await RewindForkService().rewind(
      store: store,
      seat: seat,
      commit: first.commit,
    );

    expect(seat.events, ['stopAndWait', 'recordNativeSessionId:', 'relaunch']);
  });

  test('restore failure does not relaunch', () async {
    final store = await _personalStore(tmpDir.path);
    await store.commitTurn(messageId: 'm1');
    final seat = _FakeSeatProcess();

    await expectLater(
      RewindForkService().rewind(
        store: store,
        seat: seat,
        commit: 'not-a-commit',
      ),
      throwsA(isA<StateError>()),
    );
    expect(seat.events, ['stopAndWait']);
  });

  test('rewind reuses a switchable seat instead of stopping it', () async {
    final tmp = tmpDir.path;
    final store = await _personalStore(tmp);
    final first = await store.commitTurn(
      messageId: 'm1',
      nativeSessionId: 'sid-1',
    );
    await File('$tmp/work/claude/projects/a.jsonl').writeAsString('two');
    await store.commitTurn(messageId: 'm2', nativeSessionId: 'sid-2');
    final seat = _FakeSwitchableSeat();

    await RewindForkService().rewind(
      store: store,
      seat: seat,
      commit: first.commit,
      reuseProcess: true,
    );

    // The live process keeps running: the target session is loaded on it.
    expect(seat.events, [
      'recordNativeSessionId:sid-1',
      'switchSession:sid-1',
    ]);
    expect(
      await File('$tmp/work/claude/projects/a.jsonl').readAsString(),
      'one',
    );
  });

  test('rewind falls back to stop + relaunch when the switch fails', () async {
    final tmp = tmpDir.path;
    final store = await _personalStore(tmp);
    final first = await store.commitTurn(
      messageId: 'm1',
      nativeSessionId: 'sid-1',
    );
    await File('$tmp/work/claude/projects/a.jsonl').writeAsString('two');
    await store.commitTurn(messageId: 'm2', nativeSessionId: 'sid-2');
    final seat = _FakeSwitchableSeat(switchSucceeds: false);

    await RewindForkService().rewind(
      store: store,
      seat: seat,
      commit: first.commit,
      reuseProcess: true,
    );

    expect(seat.events, [
      'recordNativeSessionId:sid-1',
      'switchSession:sid-1',
      'stopAndWait',
      'relaunch',
    ]);
    // The restore ran under the live agent, so the fallback restores again
    // after stopping it.
    expect(
      await File('$tmp/work/claude/projects/a.jsonl').readAsString(),
      'one',
    );
  });

  test('rewind stops first without a native session id', () async {
    final store = await _personalStore(tmpDir.path);
    final first = await store.commitTurn(messageId: 'm1');
    final seat = _FakeSwitchableSeat();

    await RewindForkService().rewind(
      store: store,
      seat: seat,
      commit: first.commit,
      reuseProcess: true,
    );

    // No recorded native session: there is nothing to load, so the seat is
    // stopped before the restore and relaunched after it.
    expect(seat.events, [
      'stopAndWait',
      'recordNativeSessionId:',
      'relaunch',
    ]);
  });

  test('rewind keeps the stop-first path for a non-switchable seat', () async {
    final store = await _personalStore(tmpDir.path);
    final first = await store.commitTurn(
      messageId: 'm1',
      nativeSessionId: 'sid-1',
    );
    final seat = _FakeSeatProcess();

    await RewindForkService().rewind(
      store: store,
      seat: seat,
      commit: first.commit,
      reuseProcess: true,
    );

    expect(seat.events, [
      'stopAndWait',
      'recordNativeSessionId:sid-1',
      'relaunch',
    ]);
  });

  test(
    'fork does not stop the source and deletes the session on failure',
    () async {
      final tmp = tmpDir.path;
      final source = await _personalStore(tmp);
      final first = await source.commitTurn(
        messageId: 'm1',
        nativeSessionId: 'sid-1',
      );
      await File('$tmp/work/claude/projects/a.jsonl').writeAsString('two');
      await source.commitTurn(messageId: 'm2', nativeSessionId: 'sid-2');
      await File('$tmp/dest.git').writeAsString('not a git directory');
      final seat = _FakeSeatProcess();
      final sessions = _FakeForkSessionCreator(id: 'created-1');

      await expectLater(
        RewindForkService().fork(
          source: source,
          commit: first.commit,
          destTarget: const SeatRewindTarget(
            kind: SeatRewindKind.personalAcp,
            tool: 'claude',
          ),
          destGitDir: '$tmp/dest.git',
          destWorkTree: '$tmp/dest-work',
          sessions: sessions,
          workspaceId: 'ws',
          cli: const AgentId('claude'),
          display: 'claude fork',
          workingDirectory: '/proj',
        ),
        throwsA(isA<FileSystemException>()),
      );

      expect(seat.events, isEmpty);
      expect(sessions.deleted, ['created-1']);
      expect(sessions.nativeSessionId, 'sid-1');
      expect(
        await File('$tmp/work/claude/projects/a.jsonl').readAsString(),
        'two',
      );
    },
  );
}

Future<SeatRewindStore> _personalStore(String tmp) async {
  await Directory('$tmp/work/claude/projects').create(recursive: true);
  await File('$tmp/work/claude/projects/a.jsonl').writeAsString('one');
  await File('$tmp/work/acp-transcript.jsonl').writeAsString('[]');
  await File('$tmp/work/acp-session.json').writeAsString('{"v":1}');
  return SeatRewindStore(
    gitDir: '$tmp/repo.git',
    workTree: '$tmp/work',
    target: const SeatRewindTarget(
      kind: SeatRewindKind.personalAcp,
      tool: 'claude',
    ),
  );
}

final class _FakeSeatProcess implements SeatProcess {
  _FakeSeatProcess({this.turnInFlight = false, this.localRuntime = true});

  @override
  final bool turnInFlight;

  @override
  final bool localRuntime;

  final events = <String>[];

  @override
  Future<void> stopAndWait() async {
    events.add('stopAndWait');
  }

  @override
  Future<void> recordNativeSessionId(String? nativeSessionId) async {
    events.add('recordNativeSessionId:${nativeSessionId ?? ''}');
  }

  @override
  Future<void> relaunch() async {
    events.add('relaunch');
  }
}

/// A seat that can keep its agent process alive by loading the target session
/// in place, like an ACP seat.
final class _FakeSwitchableSeat implements SeatProcess, SeatSessionSwitcher {
  _FakeSwitchableSeat({this.switchSucceeds = true});

  final bool switchSucceeds;
  final events = <String>[];

  @override
  bool get turnInFlight => false;

  @override
  bool get localRuntime => true;

  @override
  bool get canSwitchSession => true;

  @override
  Future<void> stopAndWait() async {
    events.add('stopAndWait');
  }

  @override
  Future<void> recordNativeSessionId(String? nativeSessionId) async {
    events.add('recordNativeSessionId:${nativeSessionId ?? ''}');
  }

  @override
  Future<void> relaunch() async {
    events.add('relaunch');
  }

  @override
  Future<bool> switchSession(String nativeSessionId) async {
    events.add('switchSession:$nativeSessionId');
    return switchSucceeds;
  }
}

final class _FakeForkSessionCreator implements ForkSessionCreator {
  _FakeForkSessionCreator({required this.id});

  final String id;
  final deleted = <String>[];
  String? nativeSessionId;

  @override
  Future<String> createPersonal({
    required String workspaceId,
    required AgentId cli,
    required String display,
    required String? workingDirectory,
    required String? nativeSessionId,
  }) async {
    this.nativeSessionId = nativeSessionId;
    return id;
  }

  @override
  Future<void> deleteSession(String sessionId) async {
    deleted.add(sessionId);
  }
}
