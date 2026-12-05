/// Runs a POSIX shell script on the session work plane.
///
/// Local/WSL callers leave this null and use filesystem APIs instead. SSH /
/// Termux planes inject an implementation so multi-op setup stays one round-trip.
abstract interface class WorkPlaneScriptRunner {
  Future<void> runScript(
    String script, {
    required String operation,
    Duration? timeout,
  });

  Future<void> runStdinCommand({
    required String command,
    required List<int> stdin,
    required String operation,
    Duration? timeout,
  });
}
