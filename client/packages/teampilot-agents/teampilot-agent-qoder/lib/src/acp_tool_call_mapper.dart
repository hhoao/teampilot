import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Qoder puts the native tool name in `_meta.qoder.toolName`.
///
/// The decoder already surfaces that name. This mapper keeps it ahead of the
/// human title: `Bash` becomes the shell card, `Agent` stays a subagent.
/// Qoder CN uses the same wire shape.
final class QoderAcpToolCallMapper implements AcpToolCallMapper {
  const QoderAcpToolCallMapper();

  @override
  AcpMappedToolCall? mapToolCall({
    required String name,
    String? title,
    Map<String, Object?>? args,
  }) {
    switch (name) {
      case 'Bash':
      case 'bash':
        final command = args?['command'];
        if (command is! String || command.trim().isEmpty) return null;
        return AcpMappedToolCall(toolName: 'bash', args: args);
      case 'Agent':
        return AcpMappedToolCall(toolName: 'Agent', args: args);
      case 'Read':
      case 'read':
        return AcpMappedToolCall(toolName: 'read', args: args);
      case 'Edit':
      case 'edit':
        return AcpMappedToolCall(toolName: 'edit', args: args);
      case 'Write':
      case 'write':
        return AcpMappedToolCall(toolName: 'write', args: args);
      case 'TodoWrite':
        return AcpMappedToolCall(toolName: 'TodoWrite', args: args);
      default:
        return null;
    }
  }
}
