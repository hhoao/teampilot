import 'package:equatable/equatable.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';
import 'package:teampilot_common/teampilot_common.dart'
    show LaunchSecurityPolicy;

import 'launch_intent.dart';
import 'launch_target.dart';

final class SeatBinding extends Equatable {
  const SeatBinding({
    required this.agentId,
    required this.environment,
    required this.workTarget,
    required this.protocol,
    required this.transport,
    required this.launchPlanDigest,
    required this.securityPolicy,
    required this.launchSnapshot,
    this.nativeSession,
  });

  final AgentId agentId;
  final EnvironmentRevision environment;
  final WorkTargetRef workTarget;
  final AgentProtocol protocol;
  final ExecutionTransport transport;
  final String launchPlanDigest;
  final LaunchSecurityPolicy securityPolicy;
  final SeatLaunchSnapshot launchSnapshot;
  final NativeSessionHandle? nativeSession;

  @override
  List<Object?> get props => [
    agentId,
    environment,
    workTarget,
    protocol,
    transport,
    launchPlanDigest,
    securityPolicy,
    launchSnapshot,
    nativeSession,
  ];
}
