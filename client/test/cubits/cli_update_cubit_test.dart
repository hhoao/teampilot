import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/cli_update_cubit.dart';
import 'package:teampilot/models/cli_update_entry.dart';
import 'package:teampilot/services/cli/cli_update_checker.dart';
import 'package:teampilot_common/agent_id.dart';

void main() {
  const alpha = AgentId('alpha');
  final entry = const CliUpdateEntry(
    cli: alpha,
    installed: '1.0.0',
    latest: '2.0.0',
    executablePath: '/bin/alpha',
  );
  final plane = const RemoteCliUpdatePlane(
    id: 'ssh:p1',
    remoteInstalledVersionOf: _noVersion,
  );

  test('concurrent checks share one run', () async {
    var calls = 0;
    final completer = Completer<CliUpdateCheckResult>();
    final cubit = CliUpdateCubit(
      check: (_) {
        calls++;
        return completer.future;
      },
    );
    addTearDown(cubit.close);

    final first = cubit.check(plane);
    final second = cubit.check(plane);

    expect(calls, 1);
    completer.complete(
      CliUpdateCheckResult(entries: [entry], checkedCount: 1),
    );
    await Future.wait([first, second]);
    // The coalesced request replays once after the active run settles.
    await pumpEventQueue();

    expect(cubit.state.phase, CliUpdatePhase.ready);
    expect(cubit.state.entries, [entry]);
    expect(cubit.state.checkedCount, 1);
    expect(cubit.state.planeId, 'ssh:p1');
    expect(cubit.state.lastCheckedAt, isNotNull);
  });

  test('a check requested during an in-flight run reruns afterwards', () async {
    var calls = 0;
    final first = Completer<CliUpdateCheckResult>();
    final second = Completer<CliUpdateCheckResult>();
    final seenPlanes = <String>[];
    final cubit = CliUpdateCubit(
      check: (requested) {
        calls++;
        seenPlanes.add(requested.id);
        return calls == 1 ? first.future : second.future;
      },
    );
    addTearDown(cubit.close);
    const otherPlane = RemoteCliUpdatePlane(
      id: 'local',
      remoteInstalledVersionOf: _noVersion,
    );

    final active = cubit.check(plane);
    final coalesced = cubit.check(otherPlane);
    expect(calls, 1);
    expect(identical(active, coalesced), isTrue);

    first.complete(const CliUpdateCheckResult(entries: [], checkedCount: 0));
    await active;
    await pumpEventQueue();

    expect(calls, 2);
    expect(seenPlanes, ['ssh:p1', 'local']);

    second.complete(CliUpdateCheckResult(entries: [entry], checkedCount: 1));
    await pumpEventQueue();

    expect(cubit.state.phase, CliUpdatePhase.ready);
    expect(cubit.state.planeId, 'local');
    expect(cubit.state.entries, [entry]);
  });

  test('a failed check keeps the previous entries', () async {
    var calls = 0;
    final cubit = CliUpdateCubit(
      check: (_) async {
        calls++;
        if (calls == 1) {
          return CliUpdateCheckResult(entries: [entry], checkedCount: 1);
        }
        throw StateError('network down');
      },
    );
    addTearDown(cubit.close);

    await cubit.check(plane);
    await cubit.check(plane);

    expect(cubit.state.phase, CliUpdatePhase.failed);
    expect(cubit.state.error, contains('network down'));
    expect(cubit.state.entries, [entry]);
    expect(cubit.state.checkedCount, 1);
  });

  test('a stale plane result is ignored after clear', () async {
    final first = Completer<CliUpdateCheckResult>();
    final second = Completer<CliUpdateCheckResult>();
    var calls = 0;
    final cubit = CliUpdateCubit(
      check: (_) {
        calls++;
        return calls == 1 ? first.future : second.future;
      },
    );
    addTearDown(cubit.close);
    const otherPlane = RemoteCliUpdatePlane(
      id: 'local',
      remoteInstalledVersionOf: _noVersion,
    );

    final stale = cubit.check(plane);
    cubit.clear();
    final current = cubit.check(otherPlane);

    second.complete(
      const CliUpdateCheckResult(entries: [], checkedCount: 0),
    );
    await current;
    first.complete(CliUpdateCheckResult(entries: [entry], checkedCount: 1));
    await stale;

    expect(cubit.state.planeId, 'local');
    expect(cubit.state.entries, isEmpty);
  });

  test('applyInstalledVersion removes an entry once it catches up', () async {
    final cubit = CliUpdateCubit(
      check: (_) async =>
          CliUpdateCheckResult(entries: [entry], checkedCount: 1),
    );
    addTearDown(cubit.close);
    await cubit.check(plane);

    cubit.applyInstalledVersion(alpha, '2.0.0');
    expect(cubit.state.entries, isEmpty);

    await cubit.check(plane);
    cubit.applyInstalledVersion(alpha, '1.5.0');
    expect(cubit.state.entries.single.installed, '1.5.0');
  });

  test('applyInstalledVersion ignores unknown CLIs and null versions', () async {
    final cubit = CliUpdateCubit(
      check: (_) async =>
          CliUpdateCheckResult(entries: [entry], checkedCount: 1),
    );
    addTearDown(cubit.close);
    await cubit.check(plane);

    cubit.applyInstalledVersion(const AgentId('beta'), '9.9.9');
    cubit.applyInstalledVersion(alpha, null);

    expect(cubit.state.entries.single.installed, '1.0.0');
  });

  test('markUpdating toggles per CLI', () async {
    final cubit = CliUpdateCubit(
      check: (_) async =>
          const CliUpdateCheckResult(entries: [], checkedCount: 0),
    );
    addTearDown(cubit.close);

    cubit.markUpdating(alpha, true);
    expect(cubit.state.isUpdating(alpha), isTrue);

    cubit.markUpdating(alpha, false);
    expect(cubit.state.isUpdating(alpha), isFalse);
  });
}

Future<String?> _noVersion(AgentId cli) async => null;
