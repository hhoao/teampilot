import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/seat_lease_cubit.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'package:teampilot/services/agent_runtime/seat_lease_projection.dart';

RuntimeEventEnvelope _envelope(
  Map<String, Object?> raw, {
  RuntimeEventKind kind = RuntimeEventKind.statusReported,
  int sequence = 1,
}) => RuntimeEventEnvelope(
  seat: const RuntimeSeatKey(sessionId: 's1', memberId: 'm1'),
  cli: AgentId('claude'),
  kind: kind,
  occurredAt: DateTime(2026, 1, 1),
  sequence: sequence,
  raw: raw,
);

void main() {
  group('seatLeaseProjection', () {
    test(
      'PreToolUse background Bash acquires a lease keyed by tool_use_id',
      () {
        final cubit = SeatLeaseCubit(pruneInterval: null);
        addTearDown(cubit.close);
        final projection = seatLeaseProjection(
          registry: AgentCatalog.instance.executionCapabilities,
          leases: cubit,
        );

        projection.apply(
          _envelope({
            'hook_event_name': 'PreToolUse',
            'tool_name': 'Bash',
            'tool_input': {'command': 'x', 'run_in_background': true},
            'tool_use_id': 'call_1',
          }),
        );

        expect(
          cubit.state.seatHasLeases(sessionId: 's1', memberId: 'm1'),
          isTrue,
        );
        final seatKey = agentSeatKey(sessionId: 's1', memberId: 'm1');
        expect(cubit.state.leases.keys, contains(seatKey));
        expect(cubit.state.leases[seatKey]?.keys, ['call_1']);
      },
    );

    test('task-notification UserPromptSubmit releases the matching lease', () {
      final cubit = SeatLeaseCubit(pruneInterval: null);
      addTearDown(cubit.close);
      final projection = seatLeaseProjection(
        registry: AgentCatalog.instance.executionCapabilities,
        leases: cubit,
      );
      projection.apply(
        _envelope({
          'hook_event_name': 'PreToolUse',
          'tool_name': 'Bash',
          'tool_input': {'command': 'x', 'run_in_background': true},
          'tool_use_id': 'call_1',
        }, sequence: 1),
      );

      projection.apply(
        _envelope({
          'hook_event_name': 'UserPromptSubmit',
          'prompt':
              '<task-notification>\n'
              '<task-id>t1</task-id>\n'
              '<tool-use-id>call_1</tool-use-id>\n'
              '<status>completed</status>\n'
              '</task-notification>',
        }, sequence: 2),
      );

      expect(
        cubit.state.seatHasLeases(sessionId: 's1', memberId: 'm1'),
        isFalse,
      );
    });

    test('real user prompt does not release', () {
      final cubit = SeatLeaseCubit(pruneInterval: null);
      addTearDown(cubit.close);
      final projection = seatLeaseProjection(
        registry: AgentCatalog.instance.executionCapabilities,
        leases: cubit,
      );
      projection.apply(
        _envelope({
          'hook_event_name': 'PreToolUse',
          'tool_name': 'Bash',
          'tool_input': {'command': 'x', 'run_in_background': true},
          'tool_use_id': 'call_1',
        }, sequence: 1),
      );

      projection.apply(
        _envelope({
          'hook_event_name': 'UserPromptSubmit',
          'prompt': 'status update?',
        }, sequence: 2),
      );

      expect(
        cubit.state.seatHasLeases(sessionId: 's1', memberId: 'm1'),
        isTrue,
      );
    });

    test('notification for an unknown lease is a no-op', () {
      final cubit = SeatLeaseCubit(pruneInterval: null);
      addTearDown(cubit.close);
      final projection = seatLeaseProjection(
        registry: AgentCatalog.instance.executionCapabilities,
        leases: cubit,
      );
      projection.apply(
        _envelope({
          'hook_event_name': 'UserPromptSubmit',
          'prompt':
              '<task-notification>\n'
              '<task-id>t</task-id>\n'
              '<tool-use-id>ghost</tool-use-id>\n'
              '<status>completed</status>\n'
              '</task-notification>',
        }),
      );
      expect(cubit.state.leases, isEmpty);
    });

    test('seatIdle does not clear leases', () {
      // A member reporting idle at turn end is exactly when a background
      // task is still running — leases must survive /idle. They clear on
      // the paired notification, TTL, or seat teardown only.
      final cubit = SeatLeaseCubit(pruneInterval: null);
      addTearDown(cubit.close);
      final projection = seatLeaseProjection(
        registry: AgentCatalog.instance.executionCapabilities,
        leases: cubit,
      );
      projection.apply(
        _envelope({
          'hook_event_name': 'PreToolUse',
          'tool_name': 'Bash',
          'tool_input': {'command': 'x', 'run_in_background': true},
          'tool_use_id': 'call_1',
        }, sequence: 1),
      );

      final idle = RuntimeEventEnvelope(
        seat: const RuntimeSeatKey(sessionId: 's1', memberId: 'm1'),
        cli: AgentId('claude'),
        kind: RuntimeEventKind.seatIdle,
        occurredAt: DateTime(2026, 1, 1),
        sequence: 2,
      );
      projection.apply(idle);

      expect(
        cubit.state.seatHasLeases(sessionId: 's1', memberId: 'm1'),
        isTrue,
      );
    });

    group('background_tasks snapshot', () {
      Map<String, Object?> stopWith(List<Map<String, Object?>> tasks) => {
        'hook_event_name': 'Stop',
        'background_tasks': tasks,
      };

      test('Stop with in-flight tasks acquires inFlightTask leases', () {
        final cubit = SeatLeaseCubit(pruneInterval: null);
        addTearDown(cubit.close);
        final projection = seatLeaseProjection(
          registry: AgentCatalog.instance.executionCapabilities,
          leases: cubit,
        );

        projection.apply(
          _envelope(
            stopWith([
              {'id': 't1', 'type': 'shell'},
              {'id': 't2', 'type': 'subagent'},
            ]),
          ),
        );

        final seatKey = agentSeatKey(sessionId: 's1', memberId: 'm1');
        expect(
          cubit.state.leases[seatKey]?.keys,
          unorderedEquals(['t1', 't2']),
        );
        expect(cubit.state.leases[seatKey]?.values.map((l) => l.kind).toSet(), {
          SeatLeaseKind.inFlightTask,
        });
        expect(cubit.state.sessionHasLeases('s1'), isTrue);
      });

      test('a later empty snapshot clears the in-flight set', () {
        final cubit = SeatLeaseCubit(pruneInterval: null);
        addTearDown(cubit.close);
        final projection = seatLeaseProjection(
          registry: AgentCatalog.instance.executionCapabilities,
          leases: cubit,
        );
        projection.apply(
          _envelope(
            stopWith([
              {'id': 't1', 'type': 'shell'},
            ]),
            sequence: 1,
          ),
        );
        projection.apply(_envelope(stopWith([]), sequence: 2));
        expect(cubit.state.leases, isEmpty);
      });

      test('a Stop without the snapshot leaves leases untouched', () {
        final cubit = SeatLeaseCubit(pruneInterval: null);
        addTearDown(cubit.close);
        final projection = seatLeaseProjection(
          registry: AgentCatalog.instance.executionCapabilities,
          leases: cubit,
        );
        projection.apply(
          _envelope({
            'hook_event_name': 'PreToolUse',
            'tool_name': 'Bash',
            'tool_input': {'command': 'x', 'run_in_background': true},
            'tool_use_id': 'call_1',
          }, sequence: 1),
        );
        projection.apply(_envelope({'hook_event_name': 'Stop'}, sequence: 2));
        expect(
          cubit.state.seatHasLeases(sessionId: 's1', memberId: 'm1'),
          isTrue,
        );
      });

      test('snapshot reconcile keeps the latch lease alongside', () {
        final cubit = SeatLeaseCubit(pruneInterval: null);
        addTearDown(cubit.close);
        final projection = seatLeaseProjection(
          registry: AgentCatalog.instance.executionCapabilities,
          leases: cubit,
        );
        projection.apply(
          _envelope({
            'hook_event_name': 'PreToolUse',
            'tool_name': 'Bash',
            'tool_input': {'command': 'x', 'run_in_background': true},
            'tool_use_id': 'call_1',
          }, sequence: 1),
        );
        projection.apply(
          _envelope(
            stopWith([
              {'id': 't1', 'type': 'shell'},
            ]),
            sequence: 2,
          ),
        );
        expect(
          cubit
              .state
              .leases[agentSeatKey(sessionId: 's1', memberId: 'm1')]
              ?.keys,
          unorderedEquals(['call_1', 't1']),
        );
      });
    });

    group('opencode lease-only signals', () {
      RuntimeEventEnvelope opencode(Map<String, Object?> raw, int sequence) =>
          RuntimeEventEnvelope(
            seat: const RuntimeSeatKey(sessionId: 's1', memberId: 'm1'),
            cli: AgentId('opencode'),
            kind: RuntimeEventKind.statusReported,
            occurredAt: DateTime(2026, 1, 1),
            sequence: sequence,
            raw: raw,
          );

      test('a background shell acquires then releases a lease', () {
        final cubit = SeatLeaseCubit(pruneInterval: null);
        addTearDown(cubit.close);
        final projection = seatLeaseProjection(
          registry: AgentCatalog.instance.executionCapabilities,
          leases: cubit,
        );

        projection.apply(
          opencode({'event': 'shell.started', 'shell_id': 'sh_1'}, 1),
        );
        expect(
          cubit.state.sessionHasLeases('s1'),
          isTrue,
          reason: 'background shell keeps the seat protected',
        );

        projection.apply(
          opencode({'event': 'shell.ended', 'shell_id': 'sh_1'}, 2),
        );
        expect(cubit.state.sessionHasLeases('s1'), isFalse);
      });

      test('a child (subagent) session acquires then releases a lease', () {
        final cubit = SeatLeaseCubit(pruneInterval: null);
        addTearDown(cubit.close);
        final projection = seatLeaseProjection(
          registry: AgentCatalog.instance.executionCapabilities,
          leases: cubit,
        );

        projection.apply(
          opencode({'event': 'subagent.started', 'subagent_id': 'ses_c'}, 1),
        );
        expect(
          cubit
              .state
              .leases[agentSeatKey(sessionId: 's1', memberId: 'm1')]
              ?.keys,
          ['ses_c'],
        );

        projection.apply(
          opencode({'event': 'subagent.stopped', 'subagent_id': 'ses_c'}, 2),
        );
        expect(cubit.state.sessionHasLeases('s1'), isFalse);
      });
    });
  });
}
