import 'package:teampilot/services/host/agent_catalog.dart';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/agent_attention_cubit.dart';
import 'package:teampilot/cubits/seat_lease_cubit.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'package:teampilot/services/agent_runtime/runtime_event_projection.dart';
import 'package:teampilot/services/agent_runtime/seat_lease_projection.dart';

RuntimeEventEnvelope _event({
  required String memberId,
  required AgentId cli,
  required Map<String, Object?> raw,
}) => RuntimeEventEnvelope(
  seat: RuntimeSeatKey(sessionId: 's', memberId: memberId),
  cli: cli,
  kind: RuntimeEventKind.statusReported,
  occurredAt: DateTime.utc(2026, 8, 25),
  sequence: 1,
  raw: raw,
);

void main() {
  // The runtime projections used to resolve capabilities with
  // `cliToolOf(event.cli) ?? kDefaultCli`. An unrecognized identity therefore
  // inherited claude's ChatInteractionCapability and could fabricate an
  // attention/lease state for an agent nobody registered. Since Spec 10.25 the
  // registry is keyed by identity value and accepts AgentId, so the
  // conversion is gone and an unknown identity simply has no capability.
  const permissionRaw = <String, Object?>{
    'hook_event_name': 'PermissionRequest',
    'tool_name': 'Bash',
  };

  test('attention projection ignores an unrecognized agent identity', () {
    final attention = AgentAttentionCubit(pruneInterval: null);
    addTearDown(attention.close);
    final projection = AgentAttentionRuntimeEventProjection(
      registry: AgentCatalog.instance.executionCapabilities,
      attention: attention,
      resolveSkipPermissions: (_, __) => false,
    );

    projection.apply(
      _event(memberId: 'known', cli: AgentId('claude'), raw: permissionRaw),
    );
    projection.apply(
      _event(
        memberId: 'future',
        cli: AgentId('future-agent'),
        raw: permissionRaw,
      ),
    );

    // Control: the raw is meaningful for a registered claude identity.
    expect(
      attention.state.attentionFor(sessionId: 's', memberId: 'known'),
      AgentSeatAttention.waiting,
    );
    // The unknown identity must not borrow claude's capability.
    expect(
      attention.state.attentionFor(sessionId: 's', memberId: 'future'),
      isNot(AgentSeatAttention.waiting),
    );
  });

  test('seat lease projection ignores an unrecognized agent identity', () {
    final leases = SeatLeaseCubit(pruneInterval: null);
    addTearDown(leases.close);
    final projection = seatLeaseProjection(
      registry: AgentCatalog.instance.executionCapabilities,
      leases: leases,
    );
    const leaseRaw = <String, Object?>{
      'hook_event_name': 'PreToolUse',
      'tool_name': 'Bash',
      'tool_input': {'command': 'x', 'run_in_background': true},
      'tool_use_id': 'call_1',
    };

    projection.apply(
      _event(memberId: 'future', cli: AgentId('future-agent'), raw: leaseRaw),
    );
    expect(
      leases.state.seatHasLeases(sessionId: 's', memberId: 'future'),
      isFalse,
    );

    // Control: the same raw does acquire a lease for a registered identity.
    projection.apply(
      _event(memberId: 'known', cli: AgentId('claude'), raw: leaseRaw),
    );
    expect(
      leases.state.seatHasLeases(sessionId: 's', memberId: 'known'),
      isTrue,
    );
  });

  // Behavioural coverage above exercises the attention and seat-lease
  // projections; the remaining three responder projections share the same
  // capability lookup. Lock the invariant statically so none of them can
  // reintroduce the silent `cliToolOf(...) ?? kDefaultCli` downgrade.
  test(
    'runtime projections never downgrade event.cli to a legacy enum identity',
    () {
      const projections = [
        'lib/services/agent_runtime/runtime_event_projection.dart',
        'lib/services/agent_runtime/seat_lease_projection.dart',
      ];
      for (final path in projections) {
        final source = File(path).readAsStringSync();
        for (final downgrade in [
          'cliToolOf(',
          'legacyCliOf(',
          '?? kDefaultCli',
          '?? kDefaultAgentId',
        ]) {
          expect(
            source.contains(downgrade),
            isFalse,
            reason:
                '$path reintroduced "$downgrade": event.cli must be passed '
                'straight to the registry, never converted or defaulted',
          );
        }
        expect(
          source.contains('.capability<ChatInteractionCapability>(event.cli)'),
          isTrue,
          reason: '$path should still resolve capabilities by identity',
        );
      }
    },
  );
}
