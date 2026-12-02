import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Codex tool names from `docs/cli-formats/codex.md`.
///
/// `exec_command` reads `cmd`. `shell_command` reads `command`. `apply_patch`
/// and `spawn_agent` keep the names the history resolvers already match.
/// An ACP kind alone is not one of those names.
final class CodexAcpToolCallMapper implements AcpToolCallMapper {
  const CodexAcpToolCallMapper();

  @override
  AcpMappedToolCall? mapToolCall({
    required String name,
    String? title,
    Map<String, Object?>? args,
  }) {
    final native = _native(name) ?? _native(title ?? '');
    switch (native) {
      case 'exec_command':
        final command = args?['cmd'] ?? args?['command'];
        if (command is! String || command.trim().isEmpty) return null;
        return AcpMappedToolCall(toolName: 'exec_command', args: args);
      case 'shell_command':
        final command = args?['command'];
        if (command is! String || command.trim().isEmpty) return null;
        return AcpMappedToolCall(toolName: 'shell_command', args: args);
      case 'apply_patch':
      case 'spawn_agent':
      case 'agent':
      case 'task':
        return AcpMappedToolCall(toolName: native!, args: args);
      default:
        return null;
    }
  }

  String? _native(String value) {
    switch (value.trim()) {
      case 'exec_command':
      case 'shell_command':
      case 'apply_patch':
      case 'spawn_agent':
      case 'agent':
      case 'task':
        return value.trim();
    }
    return null;
  }
}
