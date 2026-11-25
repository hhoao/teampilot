import 'package:collection/collection.dart';

import 'agent_capability.dart';

enum CapabilityCardinality { optional, exactlyOne, orderedMany }

enum CapabilityStage { preflight, plan, materialize, start, observe, stop }

enum ProductRole { simple, teamMember, headless, automation }

/// Type-safe key used to match a capability implementation.
final class CapabilityKey<T extends AgentCapability> {
  const CapabilityKey();

  bool matches(AgentCapability capability) => capability is T;
}

/// Declares one capability slot in an agent manifest.
final class CapabilitySpec {
  const CapabilitySpec({
    required this.key,
    required this.cardinality,
    required this.stage,
    required this.roles,
  });

  final CapabilityKey<AgentCapability> key;
  final CapabilityCardinality cardinality;
  final CapabilityStage stage;
  final Set<ProductRole> roles;

  @override
  bool operator ==(Object other) =>
      other is CapabilitySpec &&
      other.key == key &&
      other.cardinality == cardinality &&
      other.stage == stage &&
      const DeepCollectionEquality().equals(other.roles, roles);

  @override
  int get hashCode => Object.hash(
    key,
    cardinality,
    stage,
    const DeepCollectionEquality().hash(roles),
  );
}
