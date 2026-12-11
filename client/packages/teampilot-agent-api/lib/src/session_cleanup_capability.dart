import 'agent_capability.dart';
import 'agent_ports.dart';
import 'storage/workspace_layout.dart';

/// Best-effort removal of CLI-owned resources before a workspace/session tree
/// is deleted. The repository still owns deletion of the tree itself.
abstract interface class SessionCleanupCapability implements AgentCapability {
  bool get preventsTreeDeletionOnFailure => false;

  /// Paths relative to `<session>/runtime/<toolId>/` that hold only
  /// regenerable log state. The storage page may delete these without
  /// touching the session.
  ///
  /// A path matches itself and every descendant, so `logs` covers
  /// `logs/agent.jsonl`. Declaring nothing keeps the whole tool directory
  /// out of the storage page — a CLI that declares no disposable paths is
  /// never touched.
  List<String> get disposableLogPaths => const [];

  /// Paths relative to the same root that hold per-session cache copies
  /// (mirrored from the shared cache). Regenerable, but never required for the
  /// CLI to start on the next launch.
  List<String> get disposableCachePaths => const [];

  /// Paths that must survive even if a parent or sibling is disposable.
  ///
  /// Checked before [disposableCachePaths] and [disposableLogPaths], so a
  /// protected subtree wins over a broader disposable parent.
  List<String> get protectedRuntimePaths => const [];

  Future<void> cleanup(SessionCleanupContext context);
}

enum SessionCleanupKind { workspace, session }

/// Neutral deletion scope shared by all CLI cleanup implementations.
final class SessionCleanupContext {
  const SessionCleanupContext({
    required this.kind,
    required this.fs,
    required this.layout,
    required this.workspaceId,
    this.sessionId,
  });

  final SessionCleanupKind kind;
  final AgentWritableFileSystem fs;
  final WorkspaceLayout layout;
  final String workspaceId;

  /// Non-null only for [SessionCleanupKind.session].
  final String? sessionId;

  String get scanRoot => switch (kind) {
    SessionCleanupKind.workspace => layout.workspaceDir(workspaceId),
    SessionCleanupKind.session => layout.sessionDir(
      workspaceId,
      sessionId ?? '',
    ),
  };
}
