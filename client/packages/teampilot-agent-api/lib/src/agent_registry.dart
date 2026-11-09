import 'package:teampilot_common/teampilot_common.dart';

import 'agent_capability.dart';
import 'agent_definition.dart';

final class AgentRegistry {
  final Map<AgentId, AgentDefinition> _definitions = {};

  void register(AgentDefinition definition) {
    final existing = _definitions[definition.id];
    if (existing != null) {
      throw StateError(
        'Duplicate AgentId ${definition.id.value}: '
        '${existing.runtimeType} and ${definition.runtimeType}',
      );
    }
    _definitions[definition.id] = definition;
  }

  AgentDefinition? tryGet(AgentId id) => _definitions[id];

  T? capability<T extends AgentCapability>(AgentId id) {
    final definition = _definitions[id];
    if (definition == null) return null;
    for (final cap in definition.capabilities) {
      if (cap is T) return cap;
    }
    return null;
  }

  Iterable<AgentDefinition> get all => _definitions.values;

  Iterable<AgentDefinition> get launchable =>
      all.where((d) => d.metadata.transport.isNotEmpty);

  AgentId? _defaultId;

  AgentId? get defaultId => _defaultId;
  set defaultId(AgentId? id) => _defaultId = id;
}

final class UnknownAgentException implements Exception {
  const UnknownAgentException(this.id, this.registered);

  final AgentId id;
  final Iterable<AgentId> registered;

  @override
  String toString() => 'Unknown agent ${id.value}; registered: '
      '${registered.map((e) => e.value).join(', ')}';
}

/// Resolves an agent id without ever falling back to a hard-coded default.
AgentDefinition requireAgent(AgentRegistry registry, AgentId id) {
  final definition = registry.tryGet(id);
  if (definition == null) {
    throw UnknownAgentException(
      id,
      registry.all.map((d) => d.id).toList(),
    );
  }
  return definition;
}
