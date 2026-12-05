import '../agent_capability.dart';

/// Tool name and arguments an agent's own bubble resolvers already understand.
class AcpMappedToolCall {
  const AcpMappedToolCall({required this.toolName, this.args});

  final String toolName;
  final Map<String, Object?>? args;
}

/// Per-agent translation of an ACP tool call onto that agent's bubble tools.
///
/// The app does not guess a shared tool name. An agent that has not mapped a
/// call returns null, and the chat keeps the original ACP name.
abstract interface class AcpToolCallMapper implements AgentCapability {
  AcpMappedToolCall? mapToolCall({
    required String name,
    String? title,
    Map<String, Object?>? args,
  });
}
