import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

/// Grok ACP tool calls identify themselves with `args.variant`.
///
/// The human title (`Execute \`cmd\``, `Updating plan`, `Read \`path\``) is
/// not a tool name. Only the variants below are mapped onto the bubble
/// widgets Grok's resolvers already draw. Grep maps to the shared search
/// card. ListDir, WebSearch, SearchTool, KillTask, and TaskOutput stay on
/// their titles.
final class GrokAcpToolCallMapper implements AcpToolCallMapper {
  const GrokAcpToolCallMapper();

  @override
  AcpMappedToolCall? mapToolCall({
    required String name,
    String? title,
    Map<String, Object?>? args,
  }) {
    final variant = args?['variant'];
    if (variant is! String || variant.isEmpty) {
      return _canonical(name, args);
    }
    switch (variant) {
      case 'Bash':
        final command = args?['command'];
        if (command is! String || command.trim().isEmpty) return null;
        return AcpMappedToolCall(toolName: 'bash', args: args);
      case 'ReadFile':
        final path =
            args?['target_file'] ?? args?['file_path'] ?? args?['path'];
        if (path is! String || path.trim().isEmpty) return null;
        return AcpMappedToolCall(toolName: 'read', args: args);
      case 'SearchReplace':
        final path = args?['file_path'];
        final next = args?['new_string'];
        if (path is! String || path.trim().isEmpty) return null;
        if (next is! String || next.isEmpty) return null;
        return AcpMappedToolCall(toolName: 'edit', args: args);
      case 'Write':
        final path = args?['file_path'];
        final content = args?['content'];
        if (path is! String || path.trim().isEmpty) return null;
        if (content is! String) return null;
        return AcpMappedToolCall(toolName: 'write', args: args);
      case 'TodoWrite':
        if (args?['todos'] is! List) return null;
        return AcpMappedToolCall(toolName: 'TodoWrite', args: args);
      case 'Task':
        final description = args?['description'];
        final prompt = args?['prompt'];
        final hasDescription =
            description is String && description.trim().isNotEmpty;
        final hasPrompt = prompt is String && prompt.trim().isNotEmpty;
        if (!hasDescription && !hasPrompt) return null;
        return AcpMappedToolCall(toolName: 'task', args: args);
      case 'AskUserQuestion':
        if (parseAskUserQuestions(args) == null) return null;
        return AcpMappedToolCall(toolName: 'AskUserQuestion', args: args);
      case 'Grep':
        return _grep(args);
      default:
        return null;
    }
  }

  /// Names this mapper already stored. A later load has no `variant`.
  AcpMappedToolCall? _canonical(String name, Map<String, Object?>? args) {
    switch (name.trim()) {
      case 'TodoWrite':
        if (args?['todos'] is! List) return null;
        return AcpMappedToolCall(toolName: 'TodoWrite', args: args);
      case 'bash':
      case 'read':
      case 'edit':
      case 'write':
      case 'task':
        return AcpMappedToolCall(toolName: name.trim(), args: args);
      case 'grep':
        return _grep(args);
      case 'AskUserQuestion':
        if (parseAskUserQuestions(args) == null) return null;
        return AcpMappedToolCall(toolName: 'AskUserQuestion', args: args);
      default:
        return null;
    }
  }
}

AcpMappedToolCall? _grep(Map<String, Object?>? args) {
  final pattern = args?['pattern'];
  if (pattern is! String || pattern.trim().isEmpty) return null;
  return AcpMappedToolCall(toolName: 'grep', args: args);
}
