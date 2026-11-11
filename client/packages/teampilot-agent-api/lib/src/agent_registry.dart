import 'package:teampilot_common/teampilot_common.dart';

import 'agent_capability.dart';
import 'agent_definition.dart';

final class AgentRegistry {
  final Map<AgentId, AgentDefinition> _definitions = {};
  final Map<AgentId, List<AgentCapability>> _capabilities = {};

  void register(AgentDefinition definition) {
    final existing = _definitions[definition.id];
    if (existing != null) {
      throw StateError(
        'Duplicate AgentId ${definition.id.value}: '
        '${existing.runtimeType} and ${definition.runtimeType}',
      );
    }
    // Materialize the capability list ONCE at register time. Some capabilities
    // are stateful (e.g. the roster mtime cache); re-enumerating a non-const
    // `capabilities` getter per lookup would build a fresh instance every time
    // and defeat that cache (Spec 1/1B-5, §19.3#7).
    final materialized = definition.capabilities.toList(growable: false);
    _definitions[definition.id] = definition;
    _capabilities[definition.id] = materialized;
  }

  AgentDefinition? tryGet(AgentId id) => _definitions[id];

  T? capability<T extends AgentCapability>(AgentId id) {
    final caps = _capabilities[id];
    if (caps == null) return null;
    for (final cap in caps) {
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
