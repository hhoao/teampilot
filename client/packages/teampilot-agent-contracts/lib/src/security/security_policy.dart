import 'package:equatable/equatable.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';
import 'package:teampilot_common/teampilot_common.dart'
    show LaunchSecurityPolicy;

import '../apply_plan.dart';
import '../path_convention.dart';
import '../provider/credential_contracts.dart';

abstract interface class LaunchPermissionPolicy implements AgentCapability {
  Set<LaunchSecurityPolicy> policiesFor(
    AgentProtocol protocol,
    ExecutionTransport transport,
  );

  bool supportsUserConfiguration(
    AgentProtocol protocol,
    ExecutionTransport transport,
  );
}

final class TrustPolicy extends Equatable {
  const TrustPolicy._({this.enabled = false, this.directories = const []});

  factory TrustPolicy({
    bool enabled = false,
    Iterable<String> directories = const [],
  }) => directories.isEmpty
      ? TrustPolicy._(enabled: enabled)
      : TrustPolicy._(
          enabled: enabled,
          directories: List.unmodifiable(directories),
        );

  static const empty = TrustPolicy._();

  final bool enabled;
  final List<String> directories;

  @override
  List<Object?> get props => [enabled, directories];
}

enum TrustPolicyFormat { json, toml, text }

abstract interface class TrustPolicyDocument {}

abstract interface class TrustPolicyCodec implements AgentCapability {
  TrustPolicyFormat get format;
  String get relativePath;

  TrustPolicyDocument decode(List<int> bytes);

  TrustPolicyDocument merge(
    TrustPolicyDocument? current,
    TrustPolicy requested,
  );

  ConfigPlan createPlan(
    TrustPolicyDocument document, {
    required String configRoot,
    required PathAddressing addressing,
  });
}

final class NetworkPolicy extends Equatable {
  const NetworkPolicy._({
    this.allowNetwork = true,
    this.allowedHosts = const [],
  });

  factory NetworkPolicy({
    bool allowNetwork = true,
    Iterable<String> allowedHosts = const [],
  }) => allowedHosts.isEmpty
      ? NetworkPolicy._(allowNetwork: allowNetwork)
      : NetworkPolicy._(
          allowNetwork: allowNetwork,
          allowedHosts: List.unmodifiable(allowedHosts),
        );

  static const empty = NetworkPolicy._();

  final bool allowNetwork;
  final List<String> allowedHosts;

  @override
  List<Object?> get props => [allowNetwork, allowedHosts];
}

final class WorkspaceAccessPolicy extends Equatable {
  const WorkspaceAccessPolicy._({
    this.allowWrites = true,
    this.directories = const [],
  });

  factory WorkspaceAccessPolicy({
    bool allowWrites = true,
    Iterable<String> directories = const [],
  }) => directories.isEmpty
      ? WorkspaceAccessPolicy._(allowWrites: allowWrites)
      : WorkspaceAccessPolicy._(
          allowWrites: allowWrites,
          directories: List.unmodifiable(directories),
        );

  static const empty = WorkspaceAccessPolicy._();

  final bool allowWrites;
  final List<String> directories;

  @override
  List<Object?> get props => [allowWrites, directories];
}

sealed class SecretDestination extends Equatable {
  const SecretDestination();

  Map<String, Object?> toJson();
}

final class EnvironmentSecretDestination extends SecretDestination {
  const EnvironmentSecretDestination(this.key);

  final String key;

  @override
  Map<String, Object?> toJson() => {'kind': 'environment', 'key': key};

  @override
  List<Object?> get props => [key];
}

final class FileSecretDestination extends SecretDestination {
  const FileSecretDestination(this.relativePath);

  final String relativePath;

  @override
  Map<String, Object?> toJson() => {
    'kind': 'file',
    'relativePath': relativePath,
  };

  @override
  List<Object?> get props => [relativePath];
}

final class SecretRequirement extends Equatable {
  const SecretRequirement({
    required this.reference,
    required this.destination,
    required this.ttl,
    this.mode = 384,
  });

  final CredentialReference reference;
  final SecretDestination destination;
  final Duration ttl;
  final int mode;

  Map<String, Object?> toJson() => {
    'reference': {'id': reference.id, 'kind': reference.kind},
    'destination': destination.toJson(),
    'ttlMicroseconds': ttl.inMicroseconds,
    'mode': mode,
  };

  bool get isPathSafe =>
      destination is! FileSecretDestination ||
      SecretRequirement.isSafeRelativePath(
        (destination as FileSecretDestination).relativePath,
      );
  static bool isSafeRelativePath(String value) {
    if (value.isEmpty ||
        value.startsWith('/') ||
        value.startsWith('\\') ||
        RegExp(r'[<>:"|?*\x00-\x1F]').hasMatch(value)) {
      return false;
    }
    final parts = value.split(RegExp(r'[/\\]'));
    if (parts.any(
      (part) =>
          part.isEmpty ||
          part == '.' ||
          part == '..' ||
          part.endsWith(' ') ||
          part.endsWith('.'),
    )) {
      return false;
    }
    return !parts.any((part) {
      final basename = part.split('.').first.trimRight();
      return RegExp(
        r'^(CON|PRN|AUX|NUL|COM[1-9¹²³]|LPT[1-9¹²³])$',
        caseSensitive: false,
      ).hasMatch(basename);
    });
  }

  @override
  List<Object?> get props => [reference, destination, ttl, mode];
}
