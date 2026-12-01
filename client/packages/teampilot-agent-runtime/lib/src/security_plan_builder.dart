import 'package:collection/collection.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

import 'workspace_trust_provisioner.dart';

final class SecurityPlanBuildResult {
  const SecurityPlanBuildResult({required this.security, required this.config});

  final SecurityPlan security;
  final ApplyPlan config;
}

final class SecurityPlanBuilder {
  const SecurityPlanBuilder({
    required this.permissionPolicy,
    required this.trustProvisioner,
    required this.addressing,
  });

  final LaunchPermissionPolicy permissionPolicy;
  final WorkspaceTrustProvisioner trustProvisioner;

  /// How the target plane addresses its bytes; sourced from the filesystem the
  /// launch runs on, never asserted by the seat.
  final PathAddressing addressing;

  Future<SecurityPlanBuildResult> build(
    LaunchIntent intent,
    ConfigPlan resourceConfig,
  ) async {
    final supported = permissionPolicy.policiesFor(
      intent.protocol,
      intent.transport,
    );
    if (!supported.contains(intent.security.policy)) {
      throw SecurityPlanningException(
        'permission_unsupported',
        'Launch permission is not supported for '
            '${intent.protocol.name}/${intent.transport.name}',
      );
    }
    _validateSecrets(intent.security.secrets, addressing);
    if (resourceConfig is! ApplyPlan) {
      throw const SecurityPlanningException(
        'resource_plan_invalid',
        'Security planning requires an ApplyPlan',
      );
    }
    final root = intent.target.configDirectory;
    if (root == null || root.trim().isEmpty) {
      throw const SecurityPlanningException(
        'config_root_missing',
        'Security planning requires a target config root',
      );
    }
    final trust = await trustProvisioner.build(
      intent.security.trust,
      configRoot: root,
    );
    return SecurityPlanBuildResult(
      security: SecurityPlan(
        policy: intent.security.policy,
        trust: intent.security.trust,
        secrets: intent.security.secrets,
        network: intent.security.network,
        workspace: intent.security.workspace,
      ),
      config: _merge(resourceConfig, trust),
    );
  }

  void _validateSecrets(
    Iterable<SecretRequirement> secrets,
    PathAddressing addressing,
  ) {
    final destinations = <String>{};
    for (final secret in secrets) {
      if (secret.ttl <= Duration.zero) {
        throw const SecurityPlanningException(
          'secret_ttl_invalid',
          'Secret requirement TTL must be positive',
        );
      }
      if (secret.mode & ~511 != 0 || secret.mode & 63 != 0) {
        throw const SecurityPlanningException(
          'secret_mode_invalid',
          'Secret files must be owner-only with a valid mode',
        );
      }
      final destination = secret.destination;
      final key = switch (destination) {
        EnvironmentSecretDestination(:final key) => _validateEnvironment(
          key,
          addressing,
        ),
        FileSecretDestination(:final relativePath) => _validateFile(
          relativePath,
          addressing,
        ),
      };
      if (!destinations.add(key)) {
        throw SecurityPlanningException(
          'secret_destination_duplicate',
          'Duplicate secret destination: $key',
        );
      }
    }
  }

  String _validateEnvironment(String key, PathAddressing addressing) {
    if (!RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$').hasMatch(key)) {
      throw const SecurityPlanningException(
        'secret_environment_invalid',
        'Secret environment key is invalid',
      );
    }
    return 'env:${_canonicalDestination(key, addressing)}';
  }

  String _validateFile(String path, PathAddressing addressing) {
    if (!SecretRequirement.isSafeRelativePath(path)) {
      throw const SecurityPlanningException(
        'secret_path_invalid',
        'Secret file path must be a safe relative path',
      );
    }
    return 'file:${_canonicalDestination(path, addressing)}';
  }

  String _canonicalDestination(String value, PathAddressing addressing) {
    final context = p.Context(
      style: addressing == PathAddressing.windows
          ? p.Style.windows
          : p.Style.posix,
    );
    final normalized = context.normalize(value);
    return addressing == PathAddressing.windows
        ? normalized.toLowerCase()
        : normalized;
  }

  ApplyPlan _merge(ApplyPlan base, ApplyPlan trust) {
    if (base.workRoot != trust.workRoot ||
        base.protocolVersion != trust.protocolVersion) {
      throw const SecurityPlanningException(
        'trust_root_mismatch',
        'Trust plan root must match the resource plan',
      );
    }
    final ids = <String>{};
    final blobs = <String, PlanBlob>{};
    for (final operation in [...base.operations, ...trust.operations]) {
      if (operation.id.trim().isEmpty || !ids.add(operation.id)) {
        throw SecurityPlanningException(
          'operation_id_invalid',
          'Duplicate or empty config operation id: ${operation.id}',
        );
      }
    }
    for (final blob in [...base.blobs, ...trust.blobs]) {
      final previous = blobs[blob.digest];
      if (previous != null &&
          !const ListEquality<int>().equals(previous.bytes, blob.bytes)) {
        throw SecurityPlanningException(
          'blob_digest_collision',
          'Blob digest collision: ${blob.digest}',
        );
      }
      blobs[blob.digest] = blob;
    }
    return ApplyPlan(
      workRoot: base.workRoot,
      operations: [...base.operations, ...trust.operations],
      blobs: blobs.values,
      preconditions: [...base.preconditions, ...trust.preconditions],
      protocolVersion: base.protocolVersion,
    );
  }
}

final class SecurityPlanningException implements Exception {
  const SecurityPlanningException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => 'SecurityPlanningException($code): $message';
}
