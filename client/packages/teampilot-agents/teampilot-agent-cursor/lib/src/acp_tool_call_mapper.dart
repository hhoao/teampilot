import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Cursor ACP tool names from `docs/cli-formats/cursor.md`.
///
/// The title is the native name when Cursor sends an ACP kind (`execute` +
/// title `Shell`, `edit` + title `StrReplace`). A prose title is not a command.
final class CursorAcpToolCallMapper implements AcpToolCallMapper {
  const CursorAcpToolCallMapper();

  static const _shell = {
    'shell',
    'execute',
    'run_terminal_cmd',
    'bash',
    'shell_command',
    'exec_command',
    'run_shell_command',
  };

  static const _kept = {
    'strreplace',
    'editnotebook',
    'read',
    'write',
    'todowrite',
    'agent',
    'task',
  };

  @override
  AcpMappedToolCall? mapToolCall({
    required String name,
    String? title,
    Map<String, Object?>? args,
  }) {
    final native = _prefer(title, name);
    if (native == null) return null;
    if (_shell.contains(native.toLowerCase())) {
      final command = args?['command'];
      if (command is! String || command.trim().isEmpty) return null;
      return AcpMappedToolCall(toolName: native, args: args);
    }
    return AcpMappedToolCall(toolName: native, args: args);
  }

  String? _prefer(String? title, String name) {
    if (_known(title)) return title!.trim();
    if (_known(name)) return name.trim();
    return null;
  }

  bool _known(String? value) {
    final text = value?.trim().toLowerCase() ?? '';
    if (text.isEmpty) return false;
    return _shell.contains(text) || _kept.contains(text);
  }
}
