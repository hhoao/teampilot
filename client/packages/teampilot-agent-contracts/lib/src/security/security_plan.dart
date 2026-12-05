import 'package:equatable/equatable.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';
import 'package:teampilot_common/teampilot_common.dart'
    show LaunchSecurityPolicy;

import '../launch_intent.dart';
import '../launch_target.dart';
import 'security_policy.dart';

final class SecurityPlan extends Equatable {
  const SecurityPlan._({
    required this.policy,
    this.trust = TrustPolicy.empty,
    this.secrets = const [],
    this.network = NetworkPolicy.empty,
    this.workspace = WorkspaceAccessPolicy.empty,
  });

  factory SecurityPlan({
    required LaunchSecurityPolicy policy,
    TrustPolicy trust = TrustPolicy.empty,
    Iterable<SecretRequirement> secrets = const [],
    NetworkPolicy network = NetworkPolicy.empty,
    WorkspaceAccessPolicy workspace = WorkspaceAccessPolicy.empty,
  }) => secrets.isEmpty
      ? SecurityPlan._(
          policy: policy,
          trust: trust,
          network: network,
          workspace: workspace,
        )
      : SecurityPlan._(
          policy: policy,
          trust: trust,
          secrets: List.unmodifiable(secrets),
          network: network,
          workspace: workspace,
        );

  static const fullAccess = SecurityPlan._(
    policy: LaunchSecurityPolicy.fullAccess,
  );
  static const ask = SecurityPlan._(policy: LaunchSecurityPolicy.ask);

  final LaunchSecurityPolicy policy;
  final TrustPolicy trust;
  final List<SecretRequirement> secrets;
  final NetworkPolicy network;
  final WorkspaceAccessPolicy workspace;

  Map<String, Object?> toJson() => {
    'permission': {
      'approval': policy.approval.name,
      'sandbox': policy.sandbox.name,
      'hookTrust': policy.hookTrust.name,
    },
    'trust': {'enabled': trust.enabled, 'directories': trust.directories},
    'secrets': [for (final secret in secrets) secret.toJson()],
    'network': {
      'allowNetwork': network.allowNetwork,
      'allowedHosts': network.allowedHosts,
    },
    'workspace': {
      'allowWrites': workspace.allowWrites,
      'directories': workspace.directories,
    },
  };

  @override
  List<Object?> get props => [policy, trust, secrets, network, workspace];
}

final class SecretMaterializationContext extends Equatable {
  const SecretMaterializationContext({
    required this.seat,
    required this.target,
  });

  final SeatScope seat;
  final WorkTargetRef target;

  @override
  List<Object?> get props => [seat, target];
}

final class MaterializedSecretFile {
  MaterializedSecretFile({
    required this.relativePath,
    required List<int> bytes,
    required this.mode,
  }) : bytes = List.unmodifiable(bytes);

  final String relativePath;
  final List<int> bytes;
  final int mode;

  @override
  String toString() => 'MaterializedSecretFile($relativePath, mode: $mode)';
}

final class MaterializedSecurity {
  MaterializedSecurity({
    Map<String, String> environment = const {},
    Iterable<MaterializedSecretFile> files = const [],
  }) : environment = Map.unmodifiable(environment),
       files = List.unmodifiable(files);

  final Map<String, String> environment;
  final List<MaterializedSecretFile> files;

  @override
  String toString() =>
      'MaterializedSecurity(environmentKeys: ${environment.keys.join(',')}, '
      'files: ${files.length})';
}

abstract interface class SecretMaterializer implements AgentCapability {
  Future<MaterializedSecurity> materialize(
    SecurityPlan plan,
    SecretMaterializationContext context,
  );
}
