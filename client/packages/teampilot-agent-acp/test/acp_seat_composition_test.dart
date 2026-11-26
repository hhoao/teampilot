import 'dart:async';

import 'package:acpd/acpd.dart' as acpd;
import 'package:acpd_test/acpd_test.dart';
import 'package:teampilot_agent_acp/teampilot_agent_acp.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';
import 'package:test/test.dart';

import 'support/pair_byte_channel.dart';

void main() {
  test(
    'seat runtime starts prompts answers permission and completes',
    () async {
      final agent = MockAgent();
      acpd.PermissionSelected? selected;
      agent.connection.onRequest(
        'initialize',
        (params) async => {'protocolVersion': 1},
      );
      agent.connection.onRequest(
        'session/new',
        (params) async => {'sessionId': 'acp-1'},
      );
      agent.connection.onRequest('session/prompt', (params) async {
        final context = acpd.AgentContext(agent.connection);
        final outcome = await context.requestPermission(
          acpd.RequestPermissionRequest(
            sessionId: 'acp-1',
            toolCall: const acpd.ToolCallUpdate(
              toolCallId: 'call-1',
              title: 'write file',
            ),
            options: const [
              acpd.PermissionOption(
                optionId: 'allow-once',
                name: 'Allow once',
                kind: acpd.PermissionOptionKind.allowOnce,
              ),
            ],
          ),
        );
        selected = outcome as acpd.PermissionSelected;
        return {'stopReason': 'end_turn'};
      });

      final channel = PairByteChannel(agent.clientTransport);
      final connector = CompositeSeatConnector(
        transport: _SingleTransport(channel),
        driver: const AcpProtocolDriver(AcpProtocolConfig(sessionCwd: '/work')),
        launchPlanResolver: const _Resolver(),
        planApplier: const _FakeApplier(),
      );
      final seat = SeatRuntime(
        binding: _binding,
        seat: const SeatRef(sessionId: 's', memberId: 'm'),
        connector: connector,
        recovery: _Recovery(),
        logger: _Logger(),
        idGenerator: () => 'd1',
      );

      final start = seat.start();
      await Future<void>.delayed(Duration.zero);
      await start;
      await Future<void>.delayed(Duration.zero);

      expect(seat.snapshot.lifecycle, SeatLifecycleState.ready);
      expect(
        seat.snapshot.binding.nativeSession,
        const NativeSessionHandle('acp-1'),
      );

      final receiptFuture = seat.submitPrompt(
        const PromptRequest(
          seat: SeatRef(sessionId: 's', memberId: 'm'),
          text: 'do it',
          idempotencyKey: 'd1',
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(seat.snapshot.pendingInteraction?.id, 'call-1');

      await seat.respond(
        const SeatInteractionResponse(
          interactionId: 'call-1',
          payload: {'optionId': 'allow-once'},
        ),
      );
      final receipt = await receiptFuture;

      expect(receipt.state, PromptDeliveryState.completed);
      expect(seat.snapshot.pendingInteraction, isNull);
      expect(selected?.optionId, 'allow-once');

      await seat.close();
      await agent.close();
    },
  );
}

final _workTarget = WorkTargetRef(
  id: 'local',
  kind: WorkTargetKind.local,
  path: '/work',
  pathStyle: PlanPathStyle.posix,
);

final _launchPlan = LaunchPlan(
  intent: LaunchIntent(
    agentId: const AgentId('fake'),
    seat: const SeatScope(sessionId: 's', memberId: 'm'),
    target: _workTarget,
    protocol: AgentProtocol.acp,
    transport: ExecutionTransport.localPipe,
    provider: ProviderSelection(id: 'fake'),
    model: const ModelSelection(id: 'fake', providerId: 'fake'),
    security: const SecurityPolicyRequest(policy: LaunchSecurityPolicy.ask),
  ),
  spawn: SpawnPlan(
    executable: 'fake',
    arguments: [],
    environment: {},
    workingDirectory: '/work',
    channelRequirements: const ChannelRequirements(
      requiresPty: false,
      supportsInput: true,
      supportsOutput: true,
      supportsError: true,
    ),
  ),
  config: ApplyPlan(
    workRoot: '/work',
    pathStyle: PlanPathStyle.posix,
    operations: [],
  ),
  protocol: const ProtocolPlan(protocol: AgentProtocol.acp),
  security: const SecurityPlan(policy: LaunchSecurityPolicy.ask),
);

final _binding = SeatBinding(
  agentId: _launchPlan.intent.agentId,
  environment: const EnvironmentRevision(planeId: 'home', revision: 1),
  workTarget: _workTarget,
  protocol: AgentProtocol.acp,
  transport: ExecutionTransport.localPipe,
  launchPlanDigest: _launchPlan.digest,
  securityPolicy: LaunchSecurityPolicy.ask,
  launchSnapshot: SeatLaunchSnapshot(
    agentId: _launchPlan.intent.agentId,
    flavorId: 'fake',
    provider: _launchPlan.intent.provider,
    model: _launchPlan.intent.model,
    security: _launchPlan.intent.security,
  ),
);

final class _SingleTransport implements ByteTransport {
  _SingleTransport(this.channel);

  final ByteChannel channel;

  @override
  Future<ByteChannel> open(SpawnPlan plan) async => channel;
}

final class _Resolver implements LaunchPlanResolver {
  const _Resolver();

  @override
  LaunchPlan resolve(SeatBinding binding) => _launchPlan;
}

final class _FakeApplier implements PlanApplier {
  const _FakeApplier();

  @override
  Future<ApplyResult> apply(ApplyPlan plan) async =>
      ApplyResult(status: ApplyStatus.completed);
}

final class _Recovery implements SeatRecoveryHandler {
  @override
  Future<SeatRecoveryOutcome> recover({
    required SeatBinding binding,
    required String seatKey,
    required String reason,
  }) async => SeatRecoveryOutcome.recovered;
}

final class _Logger implements AgentRuntimeLogger {
  @override
  void error(String message, {Object? error, StackTrace? stackTrace}) {}

  @override
  void warning(String message, {Object? error, StackTrace? stackTrace}) {}
}
