import 'package:equatable/equatable.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

final class WorkTargetRef extends Equatable {
  const WorkTargetRef({required this.id, this.profileId});

  final String id;
  final String? profileId;

  @override
  List<Object?> get props => [id, profileId];
}

final class NativeSessionHandle extends Equatable {
  const NativeSessionHandle(this.value);

  final String value;

  @override
  List<Object?> get props => [value];
}

enum LaunchSecurityPolicy { fullAccess, ask }

final class SeatBinding extends Equatable {
  const SeatBinding({
    required this.agentId,
    required this.environment,
    required this.workTarget,
    required this.protocol,
    required this.transport,
    required this.launchPlanDigest,
    required this.securityPolicy,
    this.nativeSession,
  });

  final AgentId agentId;
  final EnvironmentRevision environment;
  final WorkTargetRef workTarget;
  final AgentProtocol protocol;
  final ExecutionTransport transport;
  final String launchPlanDigest;
  final LaunchSecurityPolicy securityPolicy;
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
    nativeSession,
  ];
}
