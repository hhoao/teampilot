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

SeatBinding _binding({AgentId agentId = const AgentId('fake')}) => SeatBinding(
  agentId: agentId,
  environment: const EnvironmentRevision(planeId: 'home', revision: 1),
  workTarget: const WorkTargetRef(id: 'local'),
  protocol: AgentProtocol.acp,
  transport: ExecutionTransport.localPipe,
  launchPlanDigest: 'digest',
  nativeSession: const NativeSessionHandle('native-1'),
  securityPolicy: LaunchSecurityPolicy.fullAccess,
);
