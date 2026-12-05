import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

/// GitHub Copilot CLI ACP tool mapping.
///
/// The native names come from the Copilot CLI tool surface (`bash`, `view`,
/// `create`, `edit`, `grep`, `task`, …). The ACP kind is not one of them, so a
/// call whose title is a prose description stays unmapped instead of being
/// guessed from the kind.
///
/// TODO(payload): these shapes are documented, not captured. Verify them
/// against a live `session/update` when a real Copilot session is available.
final class CopilotAcpToolCallMapper implements AcpToolCallMapper {
  const CopilotAcpToolCallMapper();

  /// Splits a title into its first token. Compiled once: this runs per tool
  /// part on every transcript refine.
  static final _firstToken = RegExp(r'[\s`]');

  static const _known = {
    'bash',
    'local_shell',
    'powershell',
    'view',
    'create',
    'edit',
    'str_replace',
    'str_replace_editor',
    'apply_patch',
    'grep',
    'rg',
    'glob',
    'task',
    'update_todo',
    'ask_user',
    // Names this mapper stores, so reopening a transcript is idempotent.
    'read',
    'write',
    'TodoWrite',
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
      case 'bash':
      case 'local_shell':
      case 'powershell':
        if (_text(args?['command']) == null) return null;
        return AcpMappedToolCall(toolName: 'bash', args: args);
      case 'str_replace_editor':
        final action = _text(args?['command']);
        if (action == 'view') {
          final path = _path(args);
          if (path == null) return null;
          return AcpMappedToolCall(
            toolName: 'read',
            args: _viewArgs(args, path),
          );
        }
        if (action == 'create') {
          final path = _path(args);
          final content = args?['file_text'] ?? args?['content'];
          if (path == null || content is! String) return null;
          return AcpMappedToolCall(
            toolName: 'write',
            args: _writeArgs(args, path, content),
          );
        }
        return _edit(args);
      case 'view':
      case 'read':
        final path = _path(args);
        if (path == null) return null;
        return AcpMappedToolCall(
          toolName: 'read',
          args: _viewArgs(args, path),
        );
      case 'create':
      case 'write':
        final path = _path(args);
        final content = args?['file_text'] ?? args?['content'];
        if (path == null || content is! String) return null;
        return AcpMappedToolCall(
          toolName: 'write',
          args: _writeArgs(args, path, content),
        );
      case 'edit':
      case 'str_replace':
        return _edit(args);
      case 'apply_patch':
        if (args?['patch'] == null &&
            args?['diff'] == null &&
            args?['input'] == null) {
          return null;
        }
        return AcpMappedToolCall(toolName: 'apply_patch', args: args);
      case 'grep':
      case 'rg':
      case 'glob':
        if (_text(args?['pattern']) == null) return null;
        return AcpMappedToolCall(toolName: 'grep', args: args);
      case 'update_todo':
      case 'TodoWrite':
        if (args?['todos'] is! List) return null;
        return AcpMappedToolCall(toolName: 'TodoWrite', args: args);
      case 'ask_user':
        if (parseAskUserQuestions(args) == null) return null;
        return AcpMappedToolCall(toolName: 'ask_user', args: args);
      case 'task':
        return AcpMappedToolCall(toolName: 'task', args: args);
    }
    return null;
  }

  AcpMappedToolCall? _edit(Map<String, Object?>? args) {
    final path = _path(args);
    if (path == null) return null;
    final oldText = args?['old_str'] ?? args?['old_string'];
    final newText = args?['new_str'] ?? args?['new_string'];
    if (oldText is! String && newText is! String) return null;
    return AcpMappedToolCall(
      toolName: 'edit',
      args: {
        ...?args,
        'file_path': path,
        if (oldText is String) 'old_string': oldText,
        if (newText is String) 'new_string': newText,
      },
    );
  }

  Map<String, Object?> _viewArgs(Map<String, Object?>? args, String path) {
    final out = <String, Object?>{...?args, 'file_path': path};
    final range = args?['view_range'];
    if (range is List && range.length >= 2) {
      final start = range[0];
      final end = range[1];
      if (start is int && start >= 1) {
        out['offset'] = start;
        if (end is int && end >= start) out['limit'] = end - start + 1;
      }
    }
    return out;
  }

  Map<String, Object?> _writeArgs(
    Map<String, Object?>? args,
    String path,
    String content,
  ) {
    return {...?args, 'file_path': path, 'content': content};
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

  String? _text(Object? value) {
    if (value is! String) return null;
    final text = value.trim();
    return text.isEmpty ? null : text;
  }
}
