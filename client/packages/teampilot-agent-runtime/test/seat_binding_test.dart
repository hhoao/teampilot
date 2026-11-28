import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:test/test.dart';

void main() {
  test('seat binding is an immutable value', () {
    final a = _binding();
    final b = _binding();

    expect(a, b);
    expect(a.hashCode, b.hashCode);
    expect(a, isNot(_binding(agentId: const AgentId('other'))));
  });

  test('prompt delivery terminal states are explicit', () {
    expect(PromptDeliveryState.completed.isTerminal, isTrue);
    expect(PromptDeliveryState.unknown.isTerminal, isTrue);
    expect(PromptDeliveryState.failed.isTerminal, isTrue);
    expect(PromptDeliveryState.queued.isTerminal, isFalse);
    expect(PromptDeliveryState.running.isTerminal, isFalse);
  });
}

SeatBinding _binding({AgentId agentId = const AgentId('fake')}) {
  final plan = _plan(agentId: agentId);
  return SeatBinding(
    agentId: agentId,
    environment: const EnvironmentRevision(
      planeId: 'home',
      revision: 1,
      rootIdentity: '/test-home',
    ),
    workTarget: plan.intent.target,
    protocol: AgentProtocol.acp,
    transport: ExecutionTransport.localPipe,
    launchPlanDigest: plan.digest,
    nativeSession: const NativeSessionHandle('native-1'),
    securityPolicy: LaunchSecurityPolicy.fullAccess,
    launchSnapshot: SeatLaunchSnapshot(
      agentId: agentId,
      flavorId: 'fake',
      provider: plan.intent.provider,
      model: plan.intent.model,
      security: plan.intent.security,
    ),
  );
}

LaunchPlan _plan({required AgentId agentId}) => LaunchPlan(
  intent: LaunchIntent(
    agentId: agentId,
    seat: const SeatScope(sessionId: 's', memberId: 'm'),
    target: WorkTargetRef(
      id: 'local',
      kind: WorkTargetKind.local,
      path: '/work',
      pathStyle: PlanPathStyle.posix,
    ),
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
