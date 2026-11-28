import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';
import 'package:test/test.dart';

void main() {
  test('package launch policy supports local and SSH ACP/TUI policies', () {
    const policy = LocalLaunchPermissionPolicy();

    expect(policy.policiesFor(AgentProtocol.acp, ExecutionTransport.sshExec), {
      LaunchSecurityPolicy.fullAccess,
      LaunchSecurityPolicy.ask,
    });
    expect(policy.policiesFor(AgentProtocol.tui, ExecutionTransport.localPty), {
      LaunchSecurityPolicy.fullAccess,
      LaunchSecurityPolicy.ask,
    });
    expect(policy.policiesFor(AgentProtocol.tui, ExecutionTransport.sshPty), {
      LaunchSecurityPolicy.fullAccess,
      LaunchSecurityPolicy.ask,
    });
    expect(
      policy.policiesFor(AgentProtocol.headless, ExecutionTransport.localPipe),
      {LaunchSecurityPolicy.fullAccess},
    );
  });

  test('launch plan resolver fails closed for unknown digests', () {
    final resolver = RevisionLaunchPlanResolver();
    expect(
      () => resolver.resolve(_binding(launchPlanDigest: 'missing')),
      throwsStateError,
    );
  });
}

SeatBinding _binding({required String launchPlanDigest}) => SeatBinding(
  agentId: const AgentId('fake'),
  environment: const EnvironmentRevision(
    planeId: 'home',
    revision: 1,
    rootIdentity: '/test-home',
  ),
  workTarget: WorkTargetRef(
    id: 'local',
    kind: WorkTargetKind.local,
    path: '/work',
    pathStyle: PlanPathStyle.posix,
    executable: 'dart',
    configDirectory: '/work',
  ),
  protocol: AgentProtocol.headless,
  transport: ExecutionTransport.localPipe,
  launchPlanDigest: launchPlanDigest,
  securityPolicy: LaunchSecurityPolicy.fullAccess,
  launchSnapshot: SeatLaunchSnapshot(
    agentId: AgentId('fake'),
    flavorId: 'default',
    provider: ProviderSelection(id: 'fake'),
    model: ModelSelection(id: 'fake'),
    security: SecurityPolicyRequest(policy: LaunchSecurityPolicy.fullAccess),
  ),
);
