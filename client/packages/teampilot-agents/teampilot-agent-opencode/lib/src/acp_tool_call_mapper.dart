import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// OpenCode tool names from `docs/cli-formats/opencode.md`.
///
/// OpenCode's shell resolver does not accept the ACP kind `execute`. A call
/// whose name is `execute` and whose args carry `command` is `bash`. `path`
/// is copied to `filePath` because the file and edit resolvers read `filePath`.
final class OpencodeAcpToolCallMapper implements AcpToolCallMapper {
  const OpencodeAcpToolCallMapper();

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
      case 'execute':
        final command = args?['command'];
        if (command is! String || command.trim().isEmpty) return null;
        return AcpMappedToolCall(toolName: 'bash', args: args);
      case 'shell_command':
      case 'exec_command':
        final command = args?['command'] ?? args?['cmd'];
        if (command is! String || command.trim().isEmpty) return null;
        return AcpMappedToolCall(toolName: native, args: args);
      case 'read':
      case 'edit':
      case 'write':
        return AcpMappedToolCall(toolName: native, args: _fileArgs(args));
      case 'task':
        return AcpMappedToolCall(toolName: 'task', args: args);
      default:
        return null;
    }
  }

  String? _native(String name, String? title) {
    for (final candidate in [name, title ?? '']) {
      switch (candidate.trim()) {
        case 'bash':
        case 'execute':
        case 'shell_command':
        case 'exec_command':
        case 'read':
        case 'edit':
        case 'write':
        case 'task':
          return candidate.trim();
      }
    }
    return null;
  }

  Map<String, Object?>? _fileArgs(Map<String, Object?>? args) {
    if (args == null) return null;
    final path = args['path'];
    if (path is! String || path.trim().isEmpty) return args;
    if (args['filePath'] != null || args['file_path'] != null) return args;
    return {...args, 'filePath': path, 'file_path': path};
  }
}
