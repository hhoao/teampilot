import 'package:teampilot_common/teampilot_common.dart';

final class AgentConfigurationException implements Exception {
  const AgentConfigurationException(this.message);

  final String message;

  @override
  String toString() => 'AgentConfigurationException: $message';
}

final class UnknownAgentException implements Exception {
  const UnknownAgentException(this.id, this.registered);

  final AgentId id;
  final Iterable<AgentId> registered;

  @override
  String toString() =>
      'Unknown agent ${id.value}; registered: '
      '${registered.map((id) => id.value).join(', ')}';
}
