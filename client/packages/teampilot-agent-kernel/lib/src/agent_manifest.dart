import 'package:collection/collection.dart';

import 'agent_metadata.dart';
import 'agent_protocol.dart';
import 'capability_spec.dart';

const _equality = DeepCollectionEquality();

/// Immutable static declaration for one agent implementation/flavor.
final class AgentManifest {
  AgentManifest({
    required this.engineId,
    required this.flavorId,
    required Set<String> supportedAgentVersions,
    required Set<AgentProtocol> supportedProtocols,
    required Set<ExecutionTransport> supportedTransports,
    required Set<ProtocolTransportPair> compatibleLaunches,
    required Set<Type> requiredPorts,
    required List<CapabilitySpec> capabilities,
    required this.metadata,
    this.ptyFallback = true,
  }) : supportedAgentVersions = Set.unmodifiable(supportedAgentVersions),
       supportedProtocols = Set.unmodifiable(supportedProtocols),
       supportedTransports = Set.unmodifiable(supportedTransports),
       compatibleLaunches = Set.unmodifiable(compatibleLaunches),
       requiredPorts = Set.unmodifiable(requiredPorts),
       capabilities = List.unmodifiable(capabilities) {
    if (engineId.trim().isEmpty) {
      throw ArgumentError.value(engineId, 'engineId', 'must not be empty');
    }
    if (flavorId.trim().isEmpty) {
      throw ArgumentError.value(flavorId, 'flavorId', 'must not be empty');
    }
    if (supportedAgentVersions.isEmpty) {
      throw ArgumentError.value(
        supportedAgentVersions,
        'supportedAgentVersions',
        'must not be empty',
      );
    }
    for (final launch in compatibleLaunches) {
      if (!supportedProtocols.contains(launch.protocol) ||
          !supportedTransports.contains(launch.transport)) {
        throw ArgumentError.value(
          launch,
          'compatibleLaunches',
          'protocol/transport pair must be present in supported sets',
        );
      }
    }
    final keys = this.capabilities.map((spec) => spec.key).toSet();
    if (keys.length != this.capabilities.length) {
      throw ArgumentError.value(
        this.capabilities,
        'capabilities',
        'contains duplicate capability keys',
      );
    }
  }

  final String engineId;
  final String flavorId;
  final Set<String> supportedAgentVersions;
  final Set<AgentProtocol> supportedProtocols;
  final Set<ExecutionTransport> supportedTransports;
  final Set<ProtocolTransportPair> compatibleLaunches;
  final Set<Type> requiredPorts;
  final List<CapabilitySpec> capabilities;
  final AgentMetadata metadata;

  /// Whether a PTY terminal launch may stand in when ACP attach fails.
  ///
  /// Only meaningful for ACP-only CLIs; the default keeps the historical
  /// Gemini/CodeBuddy/Qoder attach-decline behavior.
  final bool ptyFallback;

  @override
  bool operator ==(Object other) =>
      other is AgentManifest &&
      engineId == other.engineId &&
      flavorId == other.flavorId &&
      _equality.equals(supportedAgentVersions, other.supportedAgentVersions) &&
      _equality.equals(supportedProtocols, other.supportedProtocols) &&
      _equality.equals(supportedTransports, other.supportedTransports) &&
      _equality.equals(compatibleLaunches, other.compatibleLaunches) &&
      _equality.equals(requiredPorts, other.requiredPorts) &&
      _equality.equals(capabilities, other.capabilities) &&
      metadata == other.metadata &&
      ptyFallback == other.ptyFallback;

  @override
  int get hashCode => Object.hash(
    engineId,
    flavorId,
    _equality.hash(supportedAgentVersions),
    _equality.hash(supportedProtocols),
    _equality.hash(supportedTransports),
    _equality.hash(compatibleLaunches),
    _equality.hash(requiredPorts),
    _equality.hash(capabilities),
    metadata,
    ptyFallback,
  );
}
