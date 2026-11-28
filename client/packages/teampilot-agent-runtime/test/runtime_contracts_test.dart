import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    as contracts;
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';
import 'package:test/test.dart';

void main() {
  test('prompt request keeps idempotency key and text', () {
    const request = PromptRequest(
      seat: SeatRef(sessionId: 's', memberId: 'm'),
      text: 'hello',
      idempotencyKey: 'delivery-1',
    );

    expect(request.idempotencyKey, 'delivery-1');
    expect(request.text, 'hello');

    const ready = contracts.SeatReadySignal(nativeSessionId: 'native-1');
    expect(ready.nativeSessionId, 'native-1');
    expect(SeatReadySignal, contracts.SeatReadySignal);
  });

  test('seat snapshot is an immutable value', () {
    final a = _snapshot();
    final b = _snapshot();

    expect(a, b);
    expect(a.hashCode, b.hashCode);
    expect(a, isNot(_snapshot(lifecycle: SeatLifecycleState.ended)));
  });
}

SeatSnapshot _snapshot({
  SeatLifecycleState lifecycle = SeatLifecycleState.ready,
}) => SeatSnapshot(
  seat: const SeatRef(sessionId: 's', memberId: 'm'),
  binding: _binding,
  lifecycle: lifecycle,
  connection: ConnectionState.up,
  turn: TurnState.idle,
  activeDelivery: null,
  generation: 1,
  error: null,
);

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
    security: SecurityPolicyRequest(policy: LaunchSecurityPolicy.fullAccess),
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
  security: SecurityPlan(policy: LaunchSecurityPolicy.fullAccess),
);

final _binding = SeatBinding(
  agentId: _launchPlan.intent.agentId,
  environment: const EnvironmentRevision(
    planeId: 'home',
    revision: 1,
    rootIdentity: '/test-home',
  ),
  workTarget: _workTarget,
  protocol: AgentProtocol.acp,
  transport: ExecutionTransport.localPipe,
  launchPlanDigest: _launchPlan.digest,
  securityPolicy: LaunchSecurityPolicy.fullAccess,
  launchSnapshot: SeatLaunchSnapshot(
    agentId: _launchPlan.intent.agentId,
    flavorId: 'fake',
    provider: _launchPlan.intent.provider,
    model: _launchPlan.intent.model,
    security: _launchPlan.intent.security,
  ),
);
