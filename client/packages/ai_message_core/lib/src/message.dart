import 'tool_edit_hunk.dart';

enum AiRole { user, assistant, system }

/// Coarse cross-CLI tool call category. Computed once at parse/annotation time
/// and stored on [AiToolCallPart]; drives fold policy and future chrome.
enum AiToolCallCategory {
  read, // 文件读取 / glob / grep / list
  write, // 新建 / 覆写文件
  edit, // 修改已有文件
  command, // bash / exec / shell
  search, // web 搜索 / 抓取
  browser, // 浏览器 / computer 操作
  subagent, // agent / task / workflow / spawn_agent
  askUser, // AskUserQuestion
  plan, // Plan / ExitPlanMode
  task, // todo / taskcreate / taskupdate
  mcp, // mcp__ 前缀
  other, // 未知 / 其他(默认兜底)
}

sealed class AiMessagePart {}

class AiTextPart implements AiMessagePart {
  const AiTextPart({required this.text});

  final String text;
}

/// assistant-ui ToolCallMessagePartStatus subset.
enum AiToolCallStatus { running, complete, incomplete, cancelled }

/// A file the tool call touched, as the agent reported it.
///
/// Unlike an [AiToolFileTarget] this is wire data, not a resolver result: the
/// agent may report several, and a line is optional and single.
class AiToolLocation {
  const AiToolLocation({required this.path, this.line});

  final String path;

  /// 1-based line number, when the agent reported one.
  final int? line;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AiToolLocation && path == other.path && line == other.line;

  @override
  int get hashCode => Object.hash(path, line);
}

class AiToolCallPart implements AiMessagePart {
  const AiToolCallPart({
    required this.toolCallId,
    required this.toolName,
    this.args,
    this.argsText,
    this.result,
    this.status = AiToolCallStatus.incomplete,
    this.isError = false,
    this.category = AiToolCallCategory.other,
    this.subagentSessionId,
    this.locations = const [],
    this.editHunk,
    this.editHunks = const [],
  });

  final String toolCallId;
  final String toolName;
  final Map<String, Object?>? args;
  final String? argsText;
  final Object? result;

  /// Lifecycle of the tool call (orthogonal to [isError]).
  final AiToolCallStatus status;

  /// True when the tool finished with an error payload (status is usually
  /// [AiToolCallStatus.complete]).
  final bool isError;

  /// Coarse category, computed once at parse/annotation time. Not part of
  /// [messageContentIdentity].
  final AiToolCallCategory category;

  /// Agent-native child session id when the parent tool call is bound to one.
  final String? subagentSessionId;

  /// Files the call touched, in wire order. Empty when the agent reported
  /// none, in which case the card falls back to its args.
  final List<AiToolLocation> locations;

  /// Edit card derived from an ACP `ToolCallContent::Diff`.
  ///
  /// Null for tools that do not report a file replacement; the UI then falls
  /// back to the flattened result text.
  final AiEditHunk? editHunk;

  /// Every file hunk for a multi-file edit, in the order the tool reported
  /// them. Empty for single-file edits, which keep using [editHunk].
  final List<AiEditHunk> editHunks;

  /// All hunks this card should render: [editHunks] when present, otherwise
  /// the single [editHunk] (or nothing).
  List<AiEditHunk> get effectiveEditHunks => editHunks.isNotEmpty
      ? editHunks
      : (editHunk == null ? const [] : [editHunk!]);

  bool get isCancelled => status == AiToolCallStatus.cancelled;

  bool get isRunning => status == AiToolCallStatus.running;

  AiToolCallPart copyWith({
    String? toolCallId,
    String? toolName,
    Map<String, Object?>? args,
    String? argsText,
    Object? result,
    bool clearResult = false,
    AiToolCallStatus? status,
    bool? isError,
    AiToolCallCategory? category,
    String? subagentSessionId,
    List<AiToolLocation>? locations,
    AiEditHunk? editHunk,
    List<AiEditHunk>? editHunks,
  }) {
    return AiToolCallPart(
      toolCallId: toolCallId ?? this.toolCallId,
      toolName: toolName ?? this.toolName,
      args: args ?? this.args,
      argsText: argsText ?? this.argsText,
      result: clearResult ? null : (result ?? this.result),
      status: status ?? this.status,
      isError: isError ?? this.isError,
      category: category ?? this.category,
      subagentSessionId: subagentSessionId ?? this.subagentSessionId,
      locations: locations ?? this.locations,
      editHunk: editHunk ?? this.editHunk,
      editHunks: editHunks ?? this.editHunks,
    );
  }
}

class AiReasoningPart implements AiMessagePart {
  const AiReasoningPart({required this.text});

  final String text;
}

/// Lifecycle of a context-window compaction boundary.
enum AiCompactionStatus { inProgress, completed, failed, cancelled, other }

/// A point in the thread where the agent compacted the conversation history.
///
/// Rendered as a collapsible divider, never as reply prose. [summary] is the
/// retained history the agent kept in context.
class AiCompactionPart implements AiMessagePart {
  const AiCompactionPart({
    required this.compactionId,
    required this.status,
    this.summary = '',
    this.error,
  });

  final String compactionId;
  final AiCompactionStatus status;
  final String summary;
  final String? error;

  bool get isInProgress => status == AiCompactionStatus.inProgress;

  AiCompactionPart copyWith({
    AiCompactionStatus? status,
    String? summary,
    String? error,
  }) {
    return AiCompactionPart(
      compactionId: compactionId,
      status: status ?? this.status,
      summary: summary ?? this.summary,
      error: error ?? this.error,
    );
  }
}

enum AiMessageStatus { complete, incomplete, cancelled }

/// True when an assistant message consists entirely of reasoning ("thinking")
/// content with at least one part.
bool aiMessageIsThinkingOnly(AiMessage message) =>
    message.role == AiRole.assistant &&
    message.parts.isNotEmpty &&
    message.parts.every((p) => p is AiReasoningPart);

class AiMessage {
  const AiMessage({
    required this.id,
    required this.role,
    required this.parts,
    this.createdAt,
    this.status = AiMessageStatus.complete,
    this.deliveryChannel,
  });

  final String id;
  final AiRole role;
  final List<AiMessagePart> parts;
  final DateTime? createdAt;
  final AiMessageStatus status;

  /// null | 'mailbox' | future channels
  final String? deliveryChannel;

  static const _unset = Object();

  AiMessage copyWith({
    String? id,
    AiRole? role,
    List<AiMessagePart>? parts,
    DateTime? createdAt,
    bool clearCreatedAt = false,
    AiMessageStatus? status,
    Object? deliveryChannel = _unset,
    bool clearDeliveryChannel = false,
  }) {
    final String? nextChannel = clearDeliveryChannel
        ? null
        : identical(deliveryChannel, _unset)
            ? this.deliveryChannel
            : deliveryChannel as String?;
    return AiMessage(
      id: id ?? this.id,
      role: role ?? this.role,
      parts: parts ?? this.parts,
      createdAt: clearCreatedAt ? null : (createdAt ?? this.createdAt),
      status: status ?? this.status,
      deliveryChannel: nextChannel,
    );
  }
}

/// Merge runs of adjacent [AiRole.assistant] messages (cut on user/system).
/// Keeps the first message's id, createdAt, and status; concatenates parts.
List<AiMessage> coalesceAdjacentAssistants(List<AiMessage> messages) {
  if (messages.isEmpty) return const [];
  final out = <AiMessage>[];
  for (final msg in messages) {
    if (out.isNotEmpty &&
        out.last.role == AiRole.assistant &&
        msg.role == AiRole.assistant) {
      final prev = out.last;
      out[out.length - 1] = prev.copyWith(
        parts: [...prev.parts, ...msg.parts],
      );
    } else {
      out.add(msg);
    }
  }
  return out;
}

/// In-place variant of [coalesceAdjacentAssistants]: merges runs of adjacent
/// assistant messages at the list-element level — the list instance stays the
/// same and untouched messages keep their instance identity, so downstream
/// `identical` fast paths survive. Incremental parses must produce the exact
/// same message sequence as the full parse, so this must mirror
/// [coalesceAdjacentAssistants] semantics (keep the first message's id).
void coalesceAdjacentAssistantsInPlace(List<AiMessage> messages) {
  if (messages.length < 2) return;
  var write = 1;
  for (var i = 1; i < messages.length; i++) {
    final prev = messages[write - 1];
    final cur = messages[i];
    if (prev.role == AiRole.assistant && cur.role == AiRole.assistant) {
      messages[write - 1] = prev.copyWith(
        parts: [...prev.parts, ...cur.parts],
      );
    } else {
      messages[write] = cur;
      write++;
    }
  }
  if (write < messages.length) messages.removeRange(write, messages.length);
}

/// History finalize: unpaired tools stay incomplete; completed tools with a
/// result keep their status. Does not invent running state for disk transcripts.
List<AiMessage> finalizeAiMessagesForHistory(List<AiMessage> messages) {
  final coalesced = coalesceAdjacentAssistants(messages);
  return [
    for (final message in coalesced)
      message.copyWith(
        parts: [
          for (final part in message.parts)
            if (part is AiToolCallPart &&
                part.result == null &&
                part.status == AiToolCallStatus.complete &&
                !part.isError)
              part.copyWith(status: AiToolCallStatus.incomplete)
            else if (part is AiToolCallPart &&
                part.result == null &&
                part.status == AiToolCallStatus.running)
              part.copyWith(status: AiToolCallStatus.incomplete)
            else
              part,
        ],
      ),
  ];
}

/// Correlate a tool result onto the matching assistant [AiToolCallPart].
bool applyAiToolResult(
  List<AiMessage> messages, {
  required String toolUseId,
  required Object? result,
  bool isError = false,
  AiToolCallStatus status = AiToolCallStatus.complete,
}) {
  for (var i = 0; i < messages.length; i++) {
    final msg = messages[i];
    final parts = msg.parts;
    for (var j = 0; j < parts.length; j++) {
      final part = parts[j];
      if (part is! AiToolCallPart || part.toolCallId != toolUseId) continue;
      final updated = List<AiMessagePart>.of(parts);
      updated[j] = part.copyWith(
        result: result,
        status: status,
        isError: isError || part.isError,
      );
      messages[i] = msg.copyWith(parts: updated);
      return true;
    }
  }
  return false;
}
