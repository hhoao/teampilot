import 'agent_capability.dart';
import 'agent_ports.dart';
import 'storage/workspace_layout.dart';

/// Best-effort removal of CLI-owned resources before a workspace/session tree
/// is deleted. The repository still owns deletion of the tree itself.
abstract interface class SessionCleanupCapability implements AgentCapability {
  bool get preventsTreeDeletionOnFailure => false;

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
