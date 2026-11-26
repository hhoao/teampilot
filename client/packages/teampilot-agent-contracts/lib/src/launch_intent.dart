import 'package:equatable/equatable.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

import 'launch_target.dart';
import 'resource_plan.dart';

final class SeatScope extends Equatable {
  const SeatScope({required this.sessionId, required this.memberId});

  final String sessionId;
  final String memberId;

  @override
  List<Object?> get props => [sessionId, memberId];
}

final class ProviderSelection extends Equatable {
  ProviderSelection({required this.id, Map<String, String> options = const {}})
    : options = Map<String, String>.unmodifiable(options);

  final String id;
  final Map<String, String> options;

  @override
  List<Object?> get props => [id, options];
}

final class ModelSelection extends Equatable {
  const ModelSelection({required this.id, this.providerId});

  final String id;
  final String? providerId;

  @override
  List<Object?> get props => [id, providerId];
}

final class SecurityPolicyRequest extends Equatable {
  const SecurityPolicyRequest({required this.policy});

  final LaunchSecurityPolicy policy;

  @override
  List<Object?> get props => [policy];
}

final class ResumeRequest extends Equatable {
  const ResumeRequest({required this.nativeSession});

  final NativeSessionHandle nativeSession;

  @override
  List<Object?> get props => [nativeSession];
}

final class SeatLaunchSnapshot extends Equatable {
  SeatLaunchSnapshot({
    required this.agentId,
    required this.flavorId,
    required this.provider,
    required this.model,
    required this.security,
    Iterable<String> resourceIds = const [],
  }) : resourceIds = List.unmodifiable(resourceIds);

  final AgentId agentId;
  final String flavorId;
  final ProviderSelection provider;
  final ModelSelection model;
  final SecurityPolicyRequest security;
  final List<String> resourceIds;

  @override
  List<Object?> get props => [
    agentId,
    flavorId,
    provider,
    model,
    security,
    resourceIds,
  ];
}

final class LaunchIntent extends Equatable {
  LaunchIntent({
    required this.agentId,
    required this.seat,
    required this.target,
    required this.protocol,
    required this.transport,
    required this.provider,
    required this.model,
    required this.security,
    Iterable<ResourceRequest> resources = const [],
    this.resume,
  }) : resources = List.unmodifiable(resources);

  final AgentId agentId;
  final SeatScope seat;
  final WorkTargetRef target;
  final AgentProtocol protocol;
  final ExecutionTransport transport;
  final ProviderSelection provider;
  final ModelSelection model;
  final SecurityPolicyRequest security;
  final List<ResourceRequest> resources;
  final ResumeRequest? resume;

  @override
  List<Object?> get props => [
    agentId,
    seat,
    target,
    protocol,
    transport,
    provider,
    model,
    security,
    resources,
    resume,
  ];
}
