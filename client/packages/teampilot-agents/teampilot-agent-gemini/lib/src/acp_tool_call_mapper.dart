import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

/// Gemini CLI ACP tool mapping.
///
/// The native names come from Gemini CLI's built-in tool docs. The ACP kind
/// (`execute`, `read`, `edit`, `search`, `other`) is not one of them, so a
/// call whose title is a prose description stays unmapped instead of being
/// guessed from the kind.
///
/// TODO(payload): these shapes are documented, not captured. Verify them
/// against a live `session/update` when a real Gemini session is available.
final class GeminiAcpToolCallMapper implements AcpToolCallMapper {
  const GeminiAcpToolCallMapper();

  /// Splits a title into its first token. Compiled once: this runs per tool
  /// part on every transcript refine.
  static final _firstToken = RegExp(r'[\s`]');

  static const _known = {
    'run_shell_command',
    'read_file',
    'write_file',
    'replace',
    'search_file_content',
    'grep_search',
    'glob',
    'write_todos',
    'ask_user',
    'codebase_investigator',
    // Names this mapper stores, so reopening a transcript is idempotent.
    'bash',
    'read',
    'write',
    'edit',
    'grep',
    'TodoWrite',
    'task',
  };

  @override
  AcpMappedToolCall? mapToolCall({
    required String name,
    String? title,
    Map<String, Object?>? args,
  }) {
    final native = _native(name, title);
    if (native == null) return null;

    switch (native) {
      case 'run_shell_command':
      case 'bash':
        if (_text(args?['command']) == null) return null;
        return AcpMappedToolCall(toolName: 'bash', args: args);
      case 'read_file':
      case 'read':
        final path = _path(args);
        if (path == null) return null;
        return AcpMappedToolCall(toolName: 'read', args: _withPath(args, path));
      case 'write_file':
      case 'write':
        final path = _path(args);
        if (path == null || args?['content'] is! String) return null;
        return AcpMappedToolCall(toolName: 'write', args: _withPath(args, path));
      case 'replace':
      case 'edit':
        if (_text(args?['file_path']) == null) return null;
        if (args?['old_string'] is! String &&
            args?['new_string'] is! String) {
          return null;
        }
        return AcpMappedToolCall(toolName: 'edit', args: args);
      case 'search_file_content':
      case 'grep_search':
      case 'glob':
      case 'grep':
        if (_text(args?['pattern']) == null) return null;
        return AcpMappedToolCall(toolName: 'grep', args: args);
      case 'write_todos':
      case 'TodoWrite':
        if (args?['todos'] is! List) return null;
        return AcpMappedToolCall(toolName: 'TodoWrite', args: args);
      case 'ask_user':
        if (parseAskUserQuestions(args) == null) return null;
        return AcpMappedToolCall(toolName: 'ask_user', args: args);
      case 'codebase_investigator':
        if (_text(args?['prompt']) == null &&
            _text(args?['objective']) == null &&
            _text(args?['query']) == null) {
          return null;
        }
        return AcpMappedToolCall(toolName: 'task', args: args);
      case 'task':
        return AcpMappedToolCall(toolName: 'task', args: args);
    }
    return null;
  }

  /// ACP kinds are not tool names. Only trust `name` when it is not a kind, or
  /// when it is also the stored title (a reopened transcript).
  String? _native(String name, String? title) {
    final fromTitle = _knownName(title);
    if (fromTitle != null) return fromTitle;
    final fromName = _knownName(name);
    if (fromName == null) return null;
    if (_acpKinds.contains(fromName) &&
        (title?.trim() ?? '') != fromName) {
      return null;
    }
    return fromName;
  }

  String? _knownName(String? value) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return null;
    if (_known.contains(text)) return text;
    final first = text.split(_firstToken).first;
    for (final known in _known) {
      if (first == known) return known;
    }
    return null;
  }

  static const _acpKinds = {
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

  String? _path(Map<String, Object?>? args) =>
      _text(args?['file_path']) ?? _text(args?['path']);

  Map<String, Object?> _withPath(Map<String, Object?>? args, String path) {
    if (args == null) return {'file_path': path};
    if (_text(args['file_path']) != null) return args;
    return {...args, 'file_path': path};
  }

  String? _text(Object? value) {
    if (value is! String) return null;
    final text = value.trim();
    return text.isEmpty ? null : text;
  }
}
