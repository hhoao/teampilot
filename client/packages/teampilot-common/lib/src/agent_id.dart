/// Opaque identifier for a registered agent.
///
/// There is deliberately no `values` list and no constants for concrete
/// agents: the set of agents is discovered from the registry at runtime.
final class AgentId {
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
  bool operator ==(Object other) =>
      other is AgentId && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => 'AgentId($value)';
}
