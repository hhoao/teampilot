import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// CodeBuddy ACP tool mapping.
///
/// CodeBuddy sends a coarse ACP kind in `name` and the native tool name (or
/// the raw command) in `title`. The argument keys are the same ones its own
/// history resolvers use, so the mapper reads them instead of trusting the
/// kind. Bash needs this: CodeBuddy rewrites the title to the backticked
/// command, so only `args.command` still identifies the shell call.
final class CodebuddyAcpToolCallMapper implements AcpToolCallMapper {
  const CodebuddyAcpToolCallMapper();

  /// Splits a title into its first token (`Read \`/x\`` → `Read`). Compiled
  /// once: this runs per tool part on every transcript refine.
  static final _firstToken = RegExp(r'[\s`]');

  static const _known = {
    'bash',
    'Bash',
    'read',
    'Read',
    'edit',
    'Edit',
    'write',
    'Write',
    'grep',
    'Grep',
    'TodoWrite',
    'todowrite',
    'TaskCreate',
    'TaskUpdate',
    'task',
    'Task',
    'Agent',
    'general-purpose',
    'Find',
    'TaskOutput',
    'TaskStop',
    'Skill',
  };

  @override
  AcpMappedToolCall? mapToolCall({
    required String name,
    String? title,
    Map<String, Object?>? args,
  }) {
    if (_text(args?['command']) != null) {
      return AcpMappedToolCall(toolName: 'bash', args: args);
    }

    if (_text(args?['file_path']) != null) {
      if (args?['old_string'] is String || args?['new_string'] is String) {
        return AcpMappedToolCall(toolName: 'edit', args: args);
      }
      if (args?['content'] is String) {
        return AcpMappedToolCall(toolName: 'write', args: args);
      }
      return AcpMappedToolCall(toolName: 'read', args: args);
    }

    if (args?['todos'] is List) {
      return AcpMappedToolCall(toolName: 'TodoWrite', args: args);
    }

    switch (_native(title) ?? _native(name)) {
      case 'TaskCreate':
        return AcpMappedToolCall(toolName: 'TaskCreate', args: args);
      case 'TaskUpdate':
        return AcpMappedToolCall(toolName: 'TaskUpdate', args: args);
      case 'task':
      case 'Task':
      case 'Agent':
      case 'general-purpose':
        return AcpMappedToolCall(toolName: 'task', args: args);
      case 'grep':
      case 'Grep':
        return _grep(args);
      case 'bash':
      case 'Bash':
      case 'read':
      case 'Read':
      case 'edit':
      case 'Edit':
      case 'write':
      case 'Write':
      case 'TodoWrite':
      case 'todowrite':
      case 'Find':
      case 'TaskOutput':
      case 'TaskStop':
      case 'Skill':
        // The identifying args were checked above; nothing left to map.
        return null;
    }

    // Live Grep: the ACP kind is `search` and the title is the raw command.
    if (_text(args?['pattern']) != null && !_looksLikeFind(title)) {
      return _grep(args);
    }
    return null;
  }

  AcpMappedToolCall? _grep(Map<String, Object?>? args) {
    if (_text(args?['pattern']) == null) return null;
    return AcpMappedToolCall(toolName: 'grep', args: args);
  }

  bool _looksLikeFind(String? title) =>
      (title?.trim() ?? '').startsWith('Find');

  String? _native(String? value) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return null;
    final first = text.split(_firstToken).first;
    for (final known in _known) {
      if (text == known || first == known) return known;
    }
    return null;
  }

  String? _text(Object? value) {
    if (value is! String) return null;
    final text = value.trim();
    return text.isEmpty ? null : text;
  }
}
