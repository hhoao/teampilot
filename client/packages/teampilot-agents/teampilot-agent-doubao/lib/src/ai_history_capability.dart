import 'dart:convert';

import 'package:ai_message_core/ai_message_core.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

/// History captured by `doubao-acp` under `DOUBAO_SESSION_DIR`.
///
/// The adapter appends `{"role","text"}` jsonl and writes the native
/// conversation id. `doubao --export` arrays of `{query,response}` are also
/// accepted so a restored file can be read without guessing a vendor path.
final class DoubaoAiHistoryCapability implements AiHistoryCapability {
  const DoubaoAiHistoryCapability();

  static const _resolvers = SharedToolCallResolvers();
  static const transcriptName = 'doubao-transcript.jsonl';
  static const conversationFileName = 'conversation-id';

  @override
  Future<AiTranscriptBundle?> locate(SessionHistoryContext ctx) async {
    final dir = _sessionDir(ctx.env, ctx.transcriptRoots);
    if (dir == null) return null;
    final path = ctx.fs.pathContext.join(dir, transcriptName);
    if (!(await ctx.fs.stat(path)).isFile) return null;
    final bytes = await ctx.fs.readBytes(path);
    if (bytes == null || bytes.isEmpty) return null;
    return AiTranscriptBundle(
      adapterId: 'doubao',
      fragments: [AiTranscriptFragment(name: transcriptName, bytes: bytes)],
    );
  }

  @override
  AiTranscriptAdapter get adapter => const DoubaoAiTranscriptAdapter();

  @override
  AiTranscriptLineAppend? get lineAppend => null;

  @override
  AiTranscriptPageReader? get pageReader => null;

  @override
  Future<String?> resolveParentTranscriptPath(SessionHistoryContext ctx) =>
      Future.value();

  @override
  Future<String?> liveCacheToken(SessionHistoryContext ctx) => Future.value();

  @override
  AiTranscriptIncrementalRefresher? get incrementalRefresher => null;

  @override
  String get tailFallbackPrefix => 'doubao';

  @override
  Set<String> get subagentToolNames => const {};

  @override
  SubagentSideResolver get subagentSideResolver =>
      const NullSubagentSideResolver();

  @override
  ToolResultEnricher get toolResultEnricher => const NoOpToolResultEnricher();

  @override
  Map<String, String> sessionEnv({String? toolRoot}) {
    if (toolRoot == null || toolRoot.isEmpty) return const {};
    return {'DOUBAO_SESSION_DIR': toolRoot};
  }

  @override
  ResumeBinding get binding => ResumeBinding.postCaptured;

  @override
  Future<String?> detectNativeId(ResumeContext ctx) async {
    final dir = _sessionDir(ctx.env, ctx.transcriptRoots);
    if (dir == null) return null;
    final raw = await ctx.fs.readString(
      ctx.fs.pathContext.join(dir, conversationFileName),
    );
    final id = raw?.trim() ?? '';
    return id.isEmpty ? null : id;
  }

  @override
  AiEditToolTargetResolver get editResolver => _resolvers.editResolver;

  @override
  AiToolFileTargetResolver get fileResolver => _resolvers.fileResolver;

  @override
  AiShellToolTargetResolver get shellResolver => _resolvers.shellResolver;

  @override
  AiToolCallCategoryResolver get categoryResolver => _resolvers.categoryResolver;
}

final class DoubaoAiTranscriptAdapter implements AiTranscriptAdapter {
  const DoubaoAiTranscriptAdapter();

  @override
  String get id => 'doubao';

  @override
  Future<List<AiMessage>> parse(AiTranscriptBundle bundle) async {
    final messages = <AiMessage>[];
    for (final fragment in bundle.fragments) {
      final text = utf8.decode(fragment.bytes, allowMalformed: true);
      messages.addAll(_parseText(text));
    }
    return messages;
  }
}

List<AiMessage> _parseText(String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return const [];
  if (trimmed.startsWith('[')) {
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is List) {
        final messages = <AiMessage>[];
        for (final item in decoded) {
          if (item is Map) {
            messages.addAll(_fromRecord(Map<String, Object?>.from(item), messages.length));
          }
        }
        return messages;
      }
    } on Object {
      // Fall through to jsonl. A leading "[" can still be line-delimited.
    }
  }
  final messages = <AiMessage>[];
  for (final line in const LineSplitter().convert(text)) {
    final raw = line.trim();
    if (raw.isEmpty) continue;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        messages.addAll(_fromRecord(Map<String, Object?>.from(decoded), messages.length));
      }
    } on Object {
      continue;
    }
  }
  return messages;
}

List<AiMessage> _fromRecord(Map<String, Object?> record, int seq) {
  final role = record['role']?.toString().trim() ?? '';
  final text = record['text']?.toString() ?? '';
  if (role.isNotEmpty && text.isNotEmpty) {
    final parsed = _role(role);
    if (parsed == null) return const [];
    return [_message(seq, parsed, text)];
  }
  final messages = <AiMessage>[];
  final query = record['query']?.toString() ?? '';
  final response = record['response']?.toString() ?? '';
  if (query.isNotEmpty) messages.add(_message(seq, AiRole.user, query));
  if (response.isNotEmpty) {
    messages.add(_message(seq + messages.length, AiRole.assistant, response));
  }
  return messages;
}

AiRole? _role(String raw) {
  switch (raw.toLowerCase()) {
    case 'user':
      return AiRole.user;
    case 'assistant':
      return AiRole.assistant;
    case 'system':
      return AiRole.system;
    default:
      return null;
  }
}

AiMessage _message(int seq, AiRole role, String text) => AiMessage(
  id: 'doubao-$seq',
  role: role,
  parts: [AiTextPart(text: text)],
);

String? _sessionDir(Map<String, String> env, List<String> roots) {
  final fromEnv = env['DOUBAO_SESSION_DIR']?.trim() ?? '';
  if (fromEnv.isNotEmpty) return fromEnv;
  for (final root in roots) {
    final trimmed = root.trim();
    if (trimmed.isNotEmpty) return trimmed;
  }
  return null;
}
