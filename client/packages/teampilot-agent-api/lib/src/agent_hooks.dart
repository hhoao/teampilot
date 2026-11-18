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
  static bool Function(Object error) isTransportFailure =
      _neverTransportFailure;

  static bool _neverTransportFailure(Object error) => false;

  /// Unwraps a write overlay so existence checks see the real disk.
  ///
  /// The app installs its overlay-aware version; identity is correct for a
  /// backend without overlays.
  static AgentFileSystem Function(AgentFileSystem fs) diskFileSystem =
      _sameFileSystem;

  static AgentFileSystem _sameFileSystem(AgentFileSystem fs) => fs;

  /// Whether a stat describes a symlink rather than its target.
  ///
  /// `AgentFileStat` deliberately has no link notion (most backends do not);
  /// the host installs a classifier that understands its own stat type.
  static bool Function(AgentFileStat stat) isSymlinkStat = (_) => false;
}

/// Logger that drops everything; the default before the host installs one.
final class NoopAgentLogger implements AgentLogger {
  const NoopAgentLogger();

  @override
  void info(String message, {Object? error, StackTrace? stackTrace}) {}

  @override
  void warning(String message, {Object? error, StackTrace? stackTrace}) {}
}
