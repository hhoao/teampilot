/// Anything that names a registered agent.
///
/// [AgentId] is the canonical implementation; the app's legacy `CliTool` enum
/// also satisfies it, so identity-keyed APIs can accept either value while the
/// enum is retired (Spec 10.25). Keyed lookups use [value], never the runtime
/// type.
abstract interface class AgentIdentityRef {
  String get value;
}

/// Opaque identifier for a registered agent.
///
/// There is deliberately no `values` list and no constants for concrete
/// agents: the set of agents is discovered from the registry at runtime.
final class AgentId implements AgentIdentityRef {
  const AgentId(this.value);

  final String value;

  static final RegExp _valid = RegExp(r'^[a-z0-9_-]+$');

  bool get isValid => _valid.hasMatch(value);

  static AgentId fromJson(Object? raw) {
    final value = raw?.toString() ?? '';
    if (!_valid.hasMatch(value)) {
      throw FormatException('Invalid AgentId: "$raw"');
    }
    return AgentId(value);
  }

  String toJson() => value;

  @override
  bool operator ==(Object other) => other is AgentId && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => 'AgentId($value)';
}

/// The canonical [AgentId] of any [AgentIdentityRef].
///
/// Lets an [AgentIdentityRef] read `.agentId` (e.g. passing it to AgentId-keyed
/// repositories) without an explicit `AgentId(ref.value)` at every call site.
extension AgentIdentityRefAgentId on AgentIdentityRef {
  AgentId get agentId => AgentId(value);
}
