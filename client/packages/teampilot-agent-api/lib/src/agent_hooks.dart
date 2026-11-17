import 'agent_ports.dart';

/// Log sink used by capability code that has no `AgentContext` at hand.
///
/// Capabilities are constructed `const` in agent definitions, so they cannot
/// take a logger per instance. The host installs its real binding once at
/// startup; until then every call is a no-op.
abstract final class AgentLog {
  AgentLog._();

  static AgentLogger current = const NoopAgentLogger();

  static void install(AgentLogger logger) => current = logger;
}

/// Host classifiers that capability code needs but cannot own.
abstract final class AgentHostHooks {
  AgentHostHooks._();

  /// Whether a filesystem error means the transport died and must propagate
  /// instead of being read as "nothing there". `false` is correct for a
  /// local-only backend.
  static bool Function(Object error) isTransportFailure = _neverTransportFailure;

  static bool _neverTransportFailure(Object error) => false;
}

/// Logger that drops everything; the default before the host installs one.
final class NoopAgentLogger implements AgentLogger {
  const NoopAgentLogger();

  @override
  void info(String message, {Object? error, StackTrace? stackTrace}) {}

  @override
  void warning(String message, {Object? error, StackTrace? stackTrace}) {}
}
