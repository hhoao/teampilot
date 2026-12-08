import 'dart:convert';

import 'package:ai_message_core/ai_message_core.dart';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import 'acp.dart';

/// Locates a CodeBuddy child-agent transcript under
/// `$CODEBUDDY_CONFIG_DIR/projects/<bucket>/<parentSessionId>/subagents/`.
///
/// ACP child sessions own a native JSONL side transcript even though the
/// parent conversation is surfaced through ACP. The spawning `Agent` tool
/// carries the child id either as the persisted `subagentSessionId` (live
/// lifecycle binding) or as `[Agent ID: agent-…]` in its result (sessions
/// recorded before that binding existed).
final class CodebuddySideResolver implements SubagentSideResolver {
  const CodebuddySideResolver({
    this.environment = const AgentHostEnvironment.standard(),
  });

  final AgentHostEnvironment environment;

  @override
  Future<SubagentSideResolveResult?> resolve({
    required AiToolCallPart part,
    required SessionHistoryContext ctx,
    required SubagentSideHandle? parentHandle,
    required String? rootTranscriptPath,
    DateTime? toolCallAt,
  }) async {
    final childId = _childId(part);
    if (childId == null) return null;
    final configDir = _configDir(ctx);
    if (configDir == null) return null;

    final path = ctx.fs.pathContext;
    final projectsRoot = path.join(configDir, 'projects');
    final List<AgentDirEntry> projects;
    try {
      projects = await ctx.fs.listDir(projectsRoot);
    } on Object catch (error) {
      if (environment.isTransportFailure(error)) rethrow;
      return null;
    }

    final fileName = _fileName(childId);
    final parentId = ctx.persistedNativeId?.trim() ?? '';
    if (_isSafeId(parentId)) {
      for (final project in projects) {
        if (!project.isDirectory) continue;
        final candidate = path.join(
          projectsRoot,
          project.name,
          parentId,
          'subagents',
          fileName,
        );
        if ((await ctx.fs.stat(candidate)).isFile) {
          return _build(ctx, candidate);
        }
      }
    }

    for (final project in projects) {
      if (!project.isDirectory) continue;
      final projectDir = path.join(projectsRoot, project.name);
      final List<AgentDirEntry> sessions;
      try {
        sessions = await ctx.fs.listDir(projectDir);
      } on Object catch (error) {
        if (environment.isTransportFailure(error)) rethrow;
        continue;
      }
      for (final session in sessions) {
        if (!session.isDirectory) continue;
        final candidate = path.join(
          projectDir,
          session.name,
          'subagents',
          fileName,
        );
        if ((await ctx.fs.stat(candidate)).isFile) {
          return _build(ctx, candidate);
        }
      }
    }
    return null;
  }

  @override
  Future<String?> fingerprint({
    required SessionHistoryContext ctx,
    required String? rootTranscriptPath,
  }) async {
    final configDir = _configDir(ctx);
    if (configDir == null) return null;
    final path = ctx.fs.pathContext;
    final projectsRoot = path.join(configDir, 'projects');
    final List<AgentDirEntry> projects;
    try {
      projects = await ctx.fs.listDir(projectsRoot);
    } on Object catch (error) {
      if (environment.isTransportFailure(error)) rethrow;
      return null;
    }

    final parentId = ctx.persistedNativeId?.trim() ?? '';
    final parts = <String>[];
    for (final project in projects) {
      if (!project.isDirectory) continue;
      final projectDir = path.join(projectsRoot, project.name);
      final sessions = <String>[];
      if (_isSafeId(parentId)) {
        sessions.add(parentId);
      } else {
        final List<AgentDirEntry> entries;
        try {
          entries = await ctx.fs.listDir(projectDir);
        } on Object catch (error) {
          if (environment.isTransportFailure(error)) rethrow;
          continue;
        }
        for (final entry in entries) {
          if (entry.isDirectory) sessions.add(entry.name);
        }
      }
      sessions.sort();
      for (final session in sessions) {
        final subagentsRoot = path.join(projectDir, session, 'subagents');
        final List<AgentDirEntry> entries;
        try {
          entries = await ctx.fs.listDir(subagentsRoot);
        } on Object catch (error) {
          if (environment.isTransportFailure(error)) rethrow;
          continue;
        }
        entries.sort((a, b) => a.name.compareTo(b.name));
        for (final entry in entries) {
          if (!entry.name.endsWith('.jsonl')) continue;
          final candidate = path.join(subagentsRoot, entry.name);
          final stat = await ctx.fs.stat(candidate);
          parts.add(
            '${project.name}/$session/${entry.name}|${stat.size ?? 0}'
            '|${stat.mtime?.toUtc().toIso8601String() ?? ''}',
          );
        }
      }
    }
    return parts.isEmpty ? null : parts.join('\n');
  }

  Future<SubagentSideResolveResult?> _build(
    SessionHistoryContext ctx,
    String sidePath,
  ) async {
    final content = await ctx.fs.readString(sidePath);
    if (content == null) return null;
    final messages = parseCodebuddySubagentTranscript(content);
    if (messages.isEmpty) return null;
    return SubagentSideResolveResult(
      messages: messages,
      handle: SubagentFileHandle(sidePath),
    );
  }

  static String? _configDir(SessionHistoryContext ctx) {
    final value =
        ctx.env[CodebuddyAcpCapability.configDirEnvKey]?.trim() ?? '';
    return value.isEmpty ? null : value;
  }

  static String? _childId(AiToolCallPart part) {
    final direct = part.subagentSessionId?.trim() ?? '';
    if (direct.isNotEmpty) return direct;
    final result = part.result;
    final text = switch (result) {
      String value => value,
      null => '',
      _ => jsonEncode(result),
    };
    if (text.isEmpty) return null;
    final match = RegExp(
      r'\[Agent ID:\s*(agent-[A-Za-z0-9_-]+)\]',
    ).firstMatch(text);
    return match?.group(1);
  }

  static String _fileName(String childId) =>
      childId.startsWith('agent-') ? '$childId.jsonl' : 'agent-$childId.jsonl';

  static bool _isSafeId(String id) =>
      id.isNotEmpty &&
      id != '.' &&
      id != '..' &&
      !id.contains('/') &&
      !id.contains('\\');
}

/// Parses a CodeBuddy child-agent JSONL transcript into history messages.
///
/// Line types: `message` (`input_text` / `output_text` blocks), `reasoning`
/// (`rawContent` `reasoning_text`), `function_call` (JSON-string `arguments`)
/// and `function_call_result`. Adjacent assistant records coalesce, so the
/// preview shows one interleaved reasoning/text/tool run.
List<AiMessage> parseCodebuddySubagentTranscript(String content) {
  final messages = <AiMessage>[];
  var seq = 0;
  for (final line in const LineSplitter().convert(content)) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) continue;
    final Object? decoded;
    try {
      decoded = jsonDecode(trimmed);
    } on FormatException {
      continue;
    }
    if (decoded is! Map) continue;
    final event = Map<String, dynamic>.from(decoded);
    seq++;
    final fallback = 'codebuddy-$seq';
    appendCodebuddyJsonlEvent(
      messages,
      event,
      fallbackId: () => fallback,
    );
  }
  return finalizeAiMessagesForHistory(messages);
}

/// Appends one decoded CodeBuddy JSONL event into [messages].
///
/// Shared by the full parser above and the incremental out-of-turn tailer, so
/// both produce the same message ids. Returns false for records that carry no
/// display content (session metadata, snapshots, usage) so the tailer does not
/// advance its anchor over them.
bool appendCodebuddyJsonlEvent(
  List<AiMessage> messages,
  Map<String, dynamic> event, {
  required String Function() fallbackId,
}) {
  final id = _text(event['id']) ?? fallbackId();
  final createdAt = _createdAt(event['timestamp']);
  switch (_text(event['type'])) {
    case 'message':
      // Agent-injected turns share the `role: user` shape with operator input.
      // Background-task notifications, the compaction summary and its
      // auto-continue prompt are agent internals: the ACP compaction divider
      // already covers the summary, and rendering the rest as user bubbles is
      // misleading.
      if (_isSyntheticUserRow(event)) return false;
      final text = _blocksText(event['content']);
      if (text == null) return false;
      final role = _text(event['role']) == 'user'
          ? AiRole.user
          : AiRole.assistant;
      messages.add(
        AiMessage(
          id: id,
          role: role,
          parts: [AiTextPart(text: text)],
          createdAt: createdAt,
        ),
      );
      return true;
    case 'reasoning':
      final text =
          _blocksText(event['rawContent']) ?? _blocksText(event['content']);
      if (text == null) return false;
      messages.add(
        AiMessage(
          id: id,
          role: AiRole.assistant,
          parts: [AiReasoningPart(text: text)],
          createdAt: createdAt,
        ),
      );
      return true;
    case 'function_call':
      final callId = _text(event['callId']);
      final name = _text(event['name']);
      if (callId == null || name == null) return false;
      final rawArgs = event['arguments'];
      Map<String, Object?>? args;
      String? argsText;
      if (rawArgs is String) {
        argsText = rawArgs;
        args = _decodeObject(rawArgs);
      } else if (rawArgs is Map) {
        args = Map<String, Object?>.from(rawArgs);
        argsText = jsonEncode(rawArgs);
      }
      messages.add(
        AiMessage(
          id: id,
          role: AiRole.assistant,
          parts: [
            AiToolCallPart(
              toolCallId: callId,
              toolName: name,
              args: args,
              argsText: argsText,
              status: AiToolCallStatus.running,
            ),
          ],
          createdAt: createdAt,
        ),
      );
      return true;
    case 'function_call_result':
      final callId = _text(event['callId']);
      if (callId == null) return false;
      final status = _text(event['status']);
      final failure = status == 'failed' || status == 'error';
      return applyAiToolResult(
        messages,
        toolUseId: callId,
        result: _outputText(event['output']),
        isError: failure,
        status: status == 'cancelled'
            ? AiToolCallStatus.cancelled
            : status == 'completed'
            ? AiToolCallStatus.complete
            : AiToolCallStatus.incomplete,
      );
    default:
      return false;
  }
}

/// True for CLI-injected user rows that are not operator input.
///
/// CodeBuddy flags them on `providerData`: `isMeta` for background-task
/// notifications and other system reminders, `isCompactInternal` /
/// `isSummary` for the compaction summary, and `isCompactContinue` for the
/// prompt that resumes the conversation after it.
bool _isSyntheticUserRow(Map<String, dynamic> event) {
  if (_text(event['role']) != 'user') return false;
  final providerData = event['providerData'];
  if (providerData is! Map) return false;
  return providerData['isMeta'] == true ||
      providerData['isCompactInternal'] == true ||
      providerData['isSummary'] == true ||
      providerData['isCompactContinue'] == true;
}

String? _blocksText(Object? blocks) {
  if (blocks is String) {
    final text = blocks.trim();
    if (text.isEmpty || _isSystemReminderEnvelope(text)) return null;
    return text;
  }
  if (blocks is! List) return null;
  final parts = <String>[];
  for (final block in blocks) {
    if (block is! Map) continue;
    final text = _text(block['text']);
    if (text == null || _isSystemReminderEnvelope(text)) continue;
    parts.add(text);
  }
  return parts.isEmpty ? null : parts.join('\n');
}

/// True for a CLI-injected `<system-reminder>…</system-reminder>` block.
///
/// A user turn that carries an image is stored with a leading `tool-hint`
/// reminder ("Called the Read tool with the following input: …") next to the
/// real text. The reminder is agent context, not operator input, so it must not
/// join the user bubble.
bool _isSystemReminderEnvelope(String text) =>
    text.startsWith('<system-reminder') && text.endsWith('</system-reminder>');

String? _outputText(Object? output) {
  if (output is String) return output;
  if (output is Map) return _text(output['text']);
  return null;
}

Map<String, Object?>? _decodeObject(String raw) {
  try {
    final decoded = jsonDecode(raw);
    return decoded is Map ? Map<String, Object?>.from(decoded) : null;
  } on FormatException {
    return null;
  }
}

DateTime? _createdAt(Object? value) {
  if (value is! num) return null;
  return DateTime.fromMillisecondsSinceEpoch(value.toInt(), isUtc: true);
}

String? _text(Object? value) {
  if (value is! String) return null;
  final text = value.trim();
  return text.isEmpty ? null : text;
}
