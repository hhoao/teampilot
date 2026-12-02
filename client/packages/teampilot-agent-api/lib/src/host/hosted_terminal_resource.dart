import 'package:flutter/foundation.dart';

import '../agent_capability.dart';

/// One long-running host process an agent runtime needs while it runs.
///
/// The agent package describes *what* to start. The host owns *how* it is
/// started, how its pid is found, and how Resource Manager shows/stops it.
///
/// Two launch shapes are supported:
/// - a foreground process: [arguments] stay alive and the child pid is used;
/// - a launcher that exits and leaves a daemon behind: [statusArguments] plus
///   [parsePid] recover the daemon pid after [arguments] exits.
final class HostedTerminalResourceSpec {
  const HostedTerminalResourceSpec({
    required this.id,
    required this.displayName,
    this.arguments = const [],
    this.stopArguments = const [],
    this.statusArguments = const [],
    this.parsePid,
  });

  /// Stable identity across launches. Starting the same id again reuses the row.
  final String id;

  /// Resource Manager row label.
  final String displayName;

  /// Arguments for the start command.
  final List<String> arguments;

  /// Arguments for the stop command. Empty kills the recorded pid directly.
  final List<String> stopArguments;

  /// Arguments for a status command that prints the daemon pid.
  final List<String> statusArguments;

  /// Extracts the daemon pid from the status command stdout. Null means the
  /// start command itself stays in the foreground and the child pid is used.
  final int? Function(String output)? parsePid;
}

/// Host-visible state of one hosted terminal resource.
final class HostedTerminalResourceSnapshot {
  const HostedTerminalResourceSnapshot({
    required this.id,
    required this.displayName,
    required this.pid,
  });

  final String id;
  final String displayName;

  /// Local OS pid, or null when the service is not running / not observable.
  final int? pid;
}

/// Host port that starts and stops hosted terminal resources.
///
/// Implemented once in the app and injected through
/// [AgentHostEnvironment.terminalResources]. Agent packages call
/// [ensureStarted] from their launch path; Resource Manager reads [resources]
/// and calls [stop] for the kill action.
abstract interface class TerminalResourceHost {
  /// Fires after a resource is added, updated, or removed.
  Listenable get changes;

  /// Current resources, newest first is not guaranteed.
  List<HostedTerminalResourceSnapshot> get resources;

  /// Starts [spec] if needed and returns its local pid.
  ///
  /// Idempotent per [HostedTerminalResourceSpec.id]. Returns null when the
  /// service could not be observed or the host is remote.
  Future<int?> ensureStarted(
    HostedTerminalResourceSpec spec, {
    required String executable,
  });

  /// Stops the resource, using its stop command when one was declared.
  Future<void> stop(String id);
}

/// Agents declare the long-running resources their runtime needs.
///
/// The launch host reads this before spawning the runtime so the process is
/// visible in Resource Manager even when the runtime starts it again itself.
abstract interface class HostedTerminalResourceCapability
    implements AgentCapability {
  List<HostedTerminalResourceSpec> get hostedTerminalResources;
}

/// Optional host-services port for descriptors that need to register the
/// terminal resource host in package-level state (for example a model catalog).
///
/// Separate from [AgentHostEnvironmentServices] because some revision-only
/// hosts can build descriptors without a live environment.
abstract interface class TerminalResourceHostServices {
  TerminalResourceHost? get terminalResources;
}
