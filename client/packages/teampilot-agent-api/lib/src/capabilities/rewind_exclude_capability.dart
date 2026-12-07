import '../agent_capability.dart';

/// Per-agent declaration of the runtime path segments that must never enter a
/// rewind checkpoint for this CLI.
///
/// Rewind snapshots the seat runtime directory every turn. Most of what a CLI
/// keeps there is telemetry, caches and logs that have no bearing on resuming
/// the conversation, so each agent owns the exact list instead of sharing one
/// global set: a name that is a native session store for one CLI (for example
/// `sessions` or `projects`) can be ordinary scratch space for another.
///
/// Native session stores that `session/load` depends on must NOT be listed
/// here. Entries are matched as whole path segments, so both directory names
/// and file names (e.g. `logs_2.sqlite`) are valid.
abstract interface class RewindExcludeCapability implements AgentCapability {
  Set<String> get excludeNames;
}
