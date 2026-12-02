import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Claude tool names from `docs/cli-formats/claude.md`.
///
/// `Bash` is matched case-sensitively as Claude emits it. An ACP kind such as
/// `execute` with a prose title is not a Claude tool and stays unmapped.
final class ClaudeAcpToolCallMapper implements AcpToolCallMapper {
  const ClaudeAcpToolCallMapper();

  @override
  AcpMappedToolCall? mapToolCall({
    required String name,
    String? title,
    Map<String, Object?>? args,
  }) {
    final native = _native(name) ?? _native(title ?? '');
    switch (native) {
      case 'Bash':
        final command = args?['command'];
        if (command is! String || command.trim().isEmpty) return null;
        return AcpMappedToolCall(toolName: 'bash', args: args);
      case 'agent':
      case 'task':
      case 'workflow':
      case 'Workflow':
      case 'work_flow':
        return AcpMappedToolCall(toolName: native!, args: args);
      default:
        return null;
    }
  }

  String? _native(String value) {
    switch (value.trim()) {
      case 'Bash':
      case 'agent':
      case 'task':
      case 'workflow':
      case 'Workflow':
      case 'work_flow':
        return value.trim();
    }
    return null;
  }
}
