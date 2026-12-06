part of 'acp_session.dart';

/// Semantic class of an ACP tool call (`ToolCall.kind`).
///
/// The agent reports what the call *does*, independently of its native name,
/// so read/search cards can pick chrome and a file affordance without every
/// agent teaching the client its tool names.
enum AcpToolKind {
  read,
  edit,
  delete,
  move,
  search,
  execute,
  think,
  fetch,
  switchMode,
  other,
}

/// A file the tool call touched (`ToolCall.locations`).
final class AcpToolLocation {
  const AcpToolLocation({required this.path, this.line});

  final String path;

  /// 1-based line number, when the agent reported one.
  final int? line;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AcpToolLocation && path == other.path && line == other.line;

  @override
  int get hashCode => Object.hash(path, line);
}
