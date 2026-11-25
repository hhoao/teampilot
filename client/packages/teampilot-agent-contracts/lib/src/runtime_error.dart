final class AgentRuntimeException implements Exception {
  const AgentRuntimeException(this.message, {this.cause});

  final String message;
  final Object? cause;

  @override
  String toString() => 'AgentRuntimeException: $message';
}
