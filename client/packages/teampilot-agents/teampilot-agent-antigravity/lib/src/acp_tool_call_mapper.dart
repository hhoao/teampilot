import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Antigravity tool names owned by `AntigravityToolCallResolvers`.
///
/// The native name arrives as the ACP title (`view_file`, `run_command`,
/// `replace_file_content`) while the kind stays `read` / `execute` / `edit`.
final class AntigravityAcpToolCallMapper implements AcpToolCallMapper {
  const AntigravityAcpToolCallMapper();

  static const _names = {
    'view_file',
    'run_command',
    'write_to_file',
    'replace_file_content',
    'multi_replace_file_content',
    'list_dir',
    'find_by_name',
    'read_url_content',
    'invoke_subagent',
    'send_message',
    'manage_task',
    'schedule',
    'ask_question',
    'generate_image',
  };

  @override
  AcpMappedToolCall? mapToolCall({
    required String name,
    String? title,
    Map<String, Object?>? args,
  }) {
    final native = _known(title) ?? _known(name);
    if (native == null) return null;
    return AcpMappedToolCall(toolName: native, args: args);
  }

  String? _known(String? value) {
    final text = value?.trim() ?? '';
    if (!_names.contains(text)) return null;
    return text;
  }
}
