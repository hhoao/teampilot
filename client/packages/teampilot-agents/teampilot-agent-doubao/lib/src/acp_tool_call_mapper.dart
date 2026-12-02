import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Doubao tool calls cross `doubao-acp`.
///
/// The adapter sets the ACP title to the CLI tool name (`bash`) and a coarse
/// kind (`execute`). This mapper accepts only those CLI names the shared
/// resolvers already draw. `read_file` and other Doubao names stay unmapped
/// until this file lists them.
final class DoubaoAcpToolCallMapper implements AcpToolCallMapper {
  const DoubaoAcpToolCallMapper();

  static const _kinds = {
    'read',
    'edit',
    'delete',
    'move',
    'search',
    'execute',
    'think',
    'fetch',
    'switch_mode',
    'other',
  };

  @override
  AcpMappedToolCall? mapToolCall({
    required String name,
    String? title,
    Map<String, Object?>? args,
  }) {
    final tool = _kinds.contains(name) ? (title?.trim() ?? '') : name.trim();
    switch (tool) {
      case 'bash':
        final command = args?['command'];
        if (command is! String || command.trim().isEmpty) return null;
        return AcpMappedToolCall(toolName: 'bash', args: args);
      case 'read':
      case 'edit':
      case 'write':
        return AcpMappedToolCall(toolName: tool, args: args);
      default:
        return null;
    }
  }
}
