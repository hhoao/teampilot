import 'dart:convert';

import 'package:ai_message_core/ai_message_core.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

/// Tool identity the ACP chat can hand to the agent's existing bubble
/// resolvers.
class AcpToolBubble {
  const AcpToolBubble({
    required this.toolName,
    required this.category,
    this.args,
  });

  final String toolName;
  final Map<String, Object?>? args;
  final AiToolCallCategory category;
}

/// Maps an ACP tool call onto one agent's shell, file, and edit resolvers.
///
/// The protocol kind (`execute`, `read`, `edit`, …) is shared. The tool name
/// and argument keys are not, so the adapter asks this agent's resolvers
/// which name they already understand and keeps that name.
class AcpToolBubbleAdapter {
  const AcpToolBubbleAdapter({
    required this.shell,
    required this.file,
    required this.edit,
    required this.category,
  });

  factory AcpToolBubbleAdapter.forHistory(AiHistoryCapability? history) {
    const shared = SharedToolCallResolvers();
    return AcpToolBubbleAdapter(
      shell: history?.shellResolver ?? shared.shellResolver,
      file: history?.fileResolver ?? shared.fileResolver,
      edit: history?.editResolver ?? shared.editResolver,
      category: history?.categoryResolver ?? shared.categoryResolver,
    );
  }

  final AiShellToolTargetResolver shell;
  final AiToolFileTargetResolver file;
  final AiEditToolTargetResolver edit;
  final AiToolCallCategoryResolver category;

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

  static const _shellNames = [
    'bash',
    'shell_command',
    'exec_command',
    'execute',
    'shell',
    'Shell',
    'run_terminal_cmd',
    'run_shell_command',
    'run_command',
  ];

  static const _editNames = [
    'edit',
    'strreplace',
    'StrReplace',
    'replace_file_content',
    'notebookedit',
    'multi_replace_file_content',
  ];

  static const _writeNames = ['write', 'write_to_file', 'create_file'];

  static const _readNames = ['read', 'view_file', 'read_file', 'readfile'];

  AcpToolBubble adapt({
    required String name,
    String? title,
    Map<String, Object?>? args,
  }) {
    final kind = _kinds.contains(name) ? name : null;
    final aliased = _aliasArgs(args);
    final prepared = _shellArgs(aliased, kind: kind, title: title, name: name);
    final seen = <String>{};
    for (final candidate in [
      if (title != null && title.trim().isNotEmpty) title.trim(),
      if (kind == null || kind != 'other') name,
      ..._candidates(kind, prepared, title: title, name: name),
    ]) {
      if (!seen.add(candidate)) continue;
      final hit = _card(candidate, prepared);
      if (hit != null) return hit;
    }
    final display = _displayName(name, title);
    return AcpToolBubble(
      toolName: display,
      args: args,
      category: category.resolve(_part(display, args)),
    );
  }

  /// Rewrites stored ACP parts that were saved with the command string as
  /// the tool name. Returns [messages] itself when nothing changes.
  List<AiMessage> refineMessages(List<AiMessage> messages) {
    var changed = false;
    final next = <AiMessage>[];
    for (final message in messages) {
      if (message.role != AiRole.assistant) {
        next.add(message);
        continue;
      }
      var partChanged = false;
      final parts = <AiMessagePart>[];
      for (final part in message.parts) {
        if (part is! AiToolCallPart) {
          parts.add(part);
          continue;
        }
        final bubble = adapt(
          name: part.toolName,
          title: part.toolName,
          args: part.args,
        );
        if (bubble.toolName == part.toolName &&
            bubble.category == part.category &&
            _sameArgs(bubble.args, part.args)) {
          parts.add(part);
          continue;
        }
        partChanged = true;
        parts.add(
          part.copyWith(
            toolName: bubble.toolName,
            args: bubble.args,
            category: bubble.category,
          ),
        );
      }
      if (!partChanged) {
        next.add(message);
        continue;
      }
      changed = true;
      next.add(message.copyWith(parts: parts));
    }
    return changed ? next : messages;
  }

  AcpToolBubble? _card(String toolName, Map<String, Object?> args) {
    final part = _part(toolName, args.isEmpty ? null : args);
    final shellTarget = shell.resolve(part);
    if (shellTarget != null) {
      return AcpToolBubble(
        toolName: toolName,
        args: args.isEmpty ? null : args,
        category: AiToolCallCategory.command,
      );
    }
    final editTarget = edit.resolve(part);
    if (editTarget != null) {
      final resolved = category.resolve(part);
      return AcpToolBubble(
        toolName: toolName,
        args: args.isEmpty ? null : args,
        category: resolved == AiToolCallCategory.other
            ? AiToolCallCategory.edit
            : resolved,
      );
    }
    final fileTarget = file.resolve(part);
    if (fileTarget != null) {
      final resolved = category.resolve(part);
      return AcpToolBubble(
        toolName: toolName,
        args: args.isEmpty ? null : args,
        category: resolved == AiToolCallCategory.other
            ? AiToolCallCategory.read
            : resolved,
      );
    }
    return null;
  }

  List<String> _candidates(
    String? kind,
    Map<String, Object?> args, {
    required String? title,
    required String name,
  }) {
    final command = _string(args, const ['command']);
    final path = _string(args, const ['file_path', 'path']);
    final oldText = _string(args, const ['old_string']);
    final newText = _string(args, const ['new_string']);
    final content = _string(args, const ['content']);
    final shellLike =
        kind == 'execute' ||
        acpTextLooksLikeShell(title ?? '') ||
        acpTextLooksLikeShell(name) ||
        command != null;
    return [
      if (shellLike) ..._shellNames,
      if (kind == 'edit' || oldText != null || newText != null) ..._editNames,
      if (kind == 'edit' || content != null) ..._writeNames,
      if (kind == 'read' || kind == 'delete' || kind == 'move' || path != null)
        ..._readNames,
    ];
  }

  Map<String, Object?> _shellArgs(
    Map<String, Object?> args, {
    required String? kind,
    required String? title,
    required String name,
  }) {
    final next = Map<String, Object?>.of(args);
    final command = _string(next, const ['command']);
    final trimmed = title?.trim() ?? '';
    final useTitle =
        trimmed.isNotEmpty &&
        !_knownShellName(trimmed) &&
        (kind == 'execute' ||
            acpTextLooksLikeShell(trimmed) ||
            acpTextLooksLikeShell(name));
    if (command == null && useTitle) {
      next['command'] = trimmed;
    } else if (command != null &&
        trimmed.isNotEmpty &&
        trimmed != command &&
        !_knownShellName(trimmed) &&
        next['description'] == null) {
      next['description'] = trimmed;
    }
    return next;
  }

  bool _knownShellName(String toolName) {
    return shell.resolve(
          AiToolCallPart(
            toolCallId: 'probe',
            toolName: toolName,
            args: const {'command': 'x'},
          ),
        ) !=
        null;
  }

  String _displayName(String name, String? title) {
    if (name.isNotEmpty && !_kinds.contains(name)) return name;
    final trimmed = title?.trim() ?? '';
    if (trimmed.isNotEmpty) return trimmed;
    return name;
  }
}

/// Decodes ACP `rawInput` into the map the bubble adapter reads.
///
/// A JSON object is kept. A plain execute string becomes `command`. A plain
/// read or edit string becomes `file_path` and `path`.
Map<String, Object?>? acpToolArgsFromInput({
  required String name,
  String? inputText,
}) {
  final text = inputText?.trim();
  if (text == null || text.isEmpty) return null;
  try {
    final decoded = jsonDecode(text);
    if (decoded is Map) {
      return Map<String, Object?>.from(decoded);
    }
  } on FormatException {
    // Plain tool text, not a JSON object.
  }
  switch (name) {
    case 'execute':
      return {'command': text};
    case 'read':
    case 'edit':
    case 'delete':
    case 'move':
      return {'file_path': text, 'path': text};
    default:
      if (acpTextLooksLikeShell(text)) return {'command': text};
      return null;
  }
}

/// True when [text] is a shell line rather than a tool title.
bool acpTextLooksLikeShell(String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return false;
  if (trimmed.contains('&&') ||
      trimmed.contains('||') ||
      trimmed.contains('|') ||
      trimmed.contains(';') ||
      trimmed.contains('\n') ||
      trimmed.contains('`')) {
    return true;
  }
  final first = trimmed.split(RegExp(r'\s+')).first;
  const bins = {
    'cd',
    'ls',
    'cat',
    'find',
    'grep',
    'git',
    'npm',
    'pnpm',
    'yarn',
    'dart',
    'flutter',
    'rm',
    'mkdir',
    'cp',
    'mv',
    'python',
    'python3',
    'bash',
    'sh',
    'zsh',
    'curl',
    'wget',
    'sed',
    'awk',
    'chmod',
    'make',
    'cargo',
    'go',
    'docker',
    'rg',
    'pwd',
  };
  return bins.contains(first) &&
      (trimmed.contains(' ') || trimmed.contains('/'));
}

Map<String, Object?> _aliasArgs(Map<String, Object?>? args) {
  if (args == null || args.isEmpty) return const {};
  final next = Map<String, Object?>.of(args);
  final path = _string(next, const [
    'file_path',
    'path',
    'file',
    'target_file',
    'filePath',
    'AbsolutePath',
    'TargetFile',
    'notebook_path',
  ]);
  if (path != null) {
    next.putIfAbsent('file_path', () => path);
    next.putIfAbsent('path', () => path);
    next.putIfAbsent('filePath', () => path);
  }
  final command = _string(next, const ['command', 'cmd', 'CommandLine']);
  if (command != null) next.putIfAbsent('command', () => command);
  final oldText = _string(next, const [
    'old_string',
    'oldString',
    'TargetContent',
  ]);
  final newText = _string(next, const [
    'new_string',
    'newString',
    'new_source',
    'ReplacementContent',
  ]);
  if (oldText != null) next.putIfAbsent('old_string', () => oldText);
  if (newText != null) next.putIfAbsent('new_string', () => newText);
  final oldCamel = _string(next, const ['old_string']);
  final newCamel = _string(next, const ['new_string']);
  if (oldCamel != null) next.putIfAbsent('oldString', () => oldCamel);
  if (newCamel != null) next.putIfAbsent('newString', () => newCamel);
  final content = _string(next, const ['content', 'contents', 'CodeContent']);
  if (content != null) next.putIfAbsent('content', () => content);
  return next;
}

String? _string(Map<String, Object?> args, List<String> keys) {
  for (final key in keys) {
    final value = args[key];
    if (value is String && value.trim().isNotEmpty) return value;
  }
  return null;
}

AiToolCallPart _part(String toolName, Map<String, Object?>? args) {
  return AiToolCallPart(toolCallId: 'acp', toolName: toolName, args: args);
}

bool _sameArgs(Map<String, Object?>? left, Map<String, Object?>? right) {
  if (identical(left, right)) return true;
  if (left == null || right == null) return left == null && right == null;
  if (left.length != right.length) return false;
  for (final entry in left.entries) {
    if (right[entry.key] != entry.value) return false;
  }
  return true;
}
