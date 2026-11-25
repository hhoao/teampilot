import 'package:teampilot_common/teampilot_common.dart';

import 'agent_capability.dart';
import 'agent_capability_lookup.dart';
import 'agent_definition.dart';
import 'resource/resource_provider_lookup.dart';

/// Immutable snapshot of registered agent definitions and capabilities.
final class AgentRegistry
    implements AgentCapabilityLookup, ResourceProviderLookup {
  AgentRegistry._({
    required Map<AgentId, AgentDefinition> definitions,
    required Map<AgentId, List<AgentCapability>> capabilities,
    required this.defaultId,
  }) : _definitions = definitions,
       _capabilities = capabilities;

  factory AgentRegistry.fromDefinitions(
    Iterable<AgentDefinition> definitions, {
    AgentId? defaultId,
  }) {
    final definitionsById = <AgentId, AgentDefinition>{};
    final capabilitiesById = <AgentId, List<AgentCapability>>{};

    for (final definition in definitions) {
      final existing = definitionsById[definition.id];
      if (existing != null) {
        throw StateError(
          'Duplicate AgentId ${definition.id.value}: '
          '${existing.runtimeType} and ${definition.runtimeType}',
        );
      }
      definitionsById[definition.id] = definition;
      capabilitiesById[definition.id] = definition.capabilities.toList(
        growable: false,
      );
    }

    if (defaultId != null && !definitionsById.containsKey(defaultId)) {
      throw StateError(
        'default AgentId ${defaultId.value} is not registered',
      );
    }

    return AgentRegistry._(
      definitions: Map.unmodifiable(definitionsById),
      capabilities: Map.unmodifiable(capabilitiesById),
      defaultId: defaultId,
    );
  }

  final Map<AgentId, AgentDefinition> _definitions;
  final Map<AgentId, List<AgentCapability>> _capabilities;

  @override
  AgentDefinition? tryGet(AgentId id) => _definitions[id];

  @override
  T? capability<T extends AgentCapability>(AgentId id) {
    final caps = _capabilities[id];
    if (caps == null) return null;
    for (final cap in caps) {
      if (cap is T) return cap;
    }
    return null;
  }

  @override
  Iterable<T> capabilitiesOf<T>(AgentId id) {
    final caps = _capabilities[id];
    if (caps == null) return const [];
    return caps.whereType<T>();
  }

  @override
  Iterable<AgentDefinition> withCapability<T extends AgentCapability>() =>
      _capabilities.entries
          .where((entry) => entry.value.any((cap) => cap is T))
          .map((entry) => _definitions[entry.key]!);

  Iterable<AgentDefinition> get all => _definitions.values;

  /// Transitional derivation until Phase 2 makes transport capability required.
  Iterable<AgentDefinition> get launchable =>
      all.where((d) => d.metadata.transport.isNotEmpty);

  @override
  Iterable<T> providersOf<T>(AgentIdentityRef id) =>
      capabilitiesOf<T>(id.agentId);

  AgentDefinition require(AgentId id) {
    final definition = tryGet(id);
    if (definition == null) {
      throw UnknownAgentException(id, all.map((d) => d.id).toList());
    }
    return definition;
  }

  final AgentId? defaultId;
}

final class UnknownAgentException implements Exception {
  const UnknownAgentException(this.id, this.registered);

  final AgentId id;
  final Iterable<AgentId> registered;

  @override
  String toString() =>
      'Unknown agent ${id.value}; registered: '
      '${registered.map((e) => e.value).join(', ')}';
}

/// Resolves an agent id without ever falling back to a hard-coded default.
AgentDefinition requireAgent(AgentRegistry registry, AgentId id) =>
    registry.require(id);
