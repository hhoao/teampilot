/// Stable binding identity for a workspace terminal row in Resource Manager.
enum ResourceBindingKind {
  chatMember,
  acpMember,
  workspaceShell,
  hostedService,
}

/// In-memory binding for one chat member shell, ACP seat, workspace shell tab,
/// or host-managed background service.
///
/// Keys follow:
/// - Chat (PTY): `chat:{sessionId}:{memberId}`
/// - ACP (terminal-less): `acp:{sessionId}:{memberId}`
/// - Shell: `shell:{workspaceId}:{entryId}`
/// - Hosted service: `service:{serviceId}`
///
/// Hosted services are not sessions: they render under the app row and never
/// count toward the "running sessions" total.
class ResourceBinding {
  const ResourceBinding({
    required this.key,
    required this.kind,
    required this.groupKey,
    required this.groupLabel,
    required this.title,
    required this.connected,
    this.sessionId,
    this.memberId,
    this.workspaceId,
    this.shellEntryId,
    this.serviceId,
    this.livePid,
  });

  final String key;
  final ResourceBindingKind kind;
  final String groupKey;
  final String groupLabel;
  final String title;
  final bool connected;
  final String? sessionId;
  final String? memberId;
  final String? workspaceId;
  final String? shellEntryId;
  final String? serviceId;
  final int? livePid;
}
