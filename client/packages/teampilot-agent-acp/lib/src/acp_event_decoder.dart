import 'dart:convert';

import 'package:acpd/acpd.dart' as acpd;
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

import 'acp_meta.dart';

/// Decodes one ACP session update into protocol-neutral content events.
///
/// ACP has no dedicated native update id, so an id can be supplied explicitly
/// or read from the `_meta.nativeEventId`, `_meta.eventId`, or `_meta.id`
/// extension on the notification/update. Without one, the seat channel assigns
/// a monotonic source cursor. [previousTool] is the last complete snapshot for
/// a `tool_call_update`; this function itself keeps no state.
List<SeatContentEvent> decodeAcpSessionUpdate(
  acpd.SessionUpdateNotification notification, {
  String? nativeEventId,
  ToolCallSnapshot? previousTool,
}) {
  final update = notification.update;
  final payload = switch (update) {
    acpd.AgentMessageChunk(:final chunk) => _agentMessageDelta(
      chunk,
      notification.meta,
    ),
    acpd.UserMessageChunk(:final chunk) => _userTextDelta(chunk.content),
    acpd.AgentThoughtChunk(:final chunk) => _reasoningDelta(chunk.content),
    acpd.CompactionUpdateSession() => CompactionUpdated(
      compactionId: update.compactionId,
      status: _compactionStatus(update.status),
      summary: update.summary == null ? null : _summaryText(update.summary!),
      error: update.error,
    ),
    acpd.CompactionSummaryChunkSession() => CompactionSummaryDelta(
      compactionId: update.compactionId,
      text: _contentText(update.content) ?? '',
    ),
    acpd.ToolCallUpdateSession(:final toolCall) => ToolStarted(
      _startedTool(toolCall, notification.meta),
    ),
    acpd.ToolCallStatusUpdate(:final update) => _updatedTool(
      update,
      previousTool,
    ),
    acpd.UsageSessionUpdate(:final used, :final size, :final cost) =>
      UsageUpdated(
        UsageSnapshot(
          totalTokens: used,
          contextWindowTokens: size,
          cost: cost?.amount,
          currency: cost?.currency,
        ),
      ),
    acpd.PlanUpdate(:final plan) => PlanUpdated([
      for (final entry in plan.entries)
        PlanEntrySnapshot(
          content: entry.content,
          priority: switch (entry.priority) {
            acpd.PlanEntryPriority.high => PlanEntryPriority.high,
            acpd.PlanEntryPriority.medium => PlanEntryPriority.medium,
            acpd.PlanEntryPriority.low => PlanEntryPriority.low,
          },
          status: switch (entry.status) {
            acpd.PlanEntryStatus.pending => PlanEntryStatus.pending,
            acpd.PlanEntryStatus.inProgress => PlanEntryStatus.inProgress,
            acpd.PlanEntryStatus.completed => PlanEntryStatus.completed,
          },
        ),
    ]),
    acpd.AvailableCommandsSessionUpdate(:final update) =>
      AvailableCommandsUpdated([
        for (final command in update.availableCommands)
          AvailableCommandSnapshot(
            name: command.name,
            description: command.description,
            inputHint: command.input?.hint,
          ),
      ]),
    acpd.ConfigOptionSessionUpdate(:final configOptions) =>
      ConfigOptionsUpdated(decodeAcpConfigOptions(configOptions)),
    acpd.CurrentModeSessionUpdate(:final currentModeId) => CurrentModeUpdated(
      currentModeId,
    ),
    acpd.SessionInfoSessionUpdate(:final title, :final updatedAt) =>
      SessionInfoUpdated(title: title, updatedAt: updatedAt),
    _ => null,
  };
  if (payload == null) return const [];

  final id = nativeEventId ?? _nativeEventId(notification);
  return [
    SeatContentEvent(
      payload: payload,
      nativeEventId: id,
      sourceCursor: id == null
          ? null
          : EventCursor(source: EventSource.acp, value: id),
    ),
  ];
}

/// A `agent_message_chunk` is normally reply text, but CodeBuddy's legacy
/// compaction path reuses it: the frame carries
/// `_meta['codebuddy.ai/isCompactInternal'] = true` and the summary wrapped in
/// `<conversation_history_summary><summary>…</summary></…>`. Translate those to
/// compaction events so they never land in the reply as prose.
///
/// The wrapper tag alone is also accepted: a `session/load` replay of a
/// compacted boundary may drop the vendor meta.
AgentEvent? _agentMessageDelta(acpd.ContentChunk chunk, Object? notificationMeta) {
  final text = _contentText(chunk.content);
  if (text == null) return null;
  final compactFrame = _isCompactFrame(chunk.meta) ||
      _isCompactFrame(notificationMeta);
  final compactReplay = text.trimLeft().startsWith(_compactSummaryTag);
  if (!compactFrame && !compactReplay) return TextDelta(text);
  final id = chunk.messageId?.trim();
  final body = _stripSummaryWrapper(text);
  return CompactionUpdated(
    compactionId: id == null || id.isEmpty ? _legacyCompactionId : id,
    status: body.isEmpty
        ? CompactionStatus.inProgress
        : CompactionStatus.completed,
    summary: body,
  );
}

/// Fallback id for a compacted replay frame without a `messageId`. One
/// compaction boundary per replay is enough to keep the divider stable.
const _legacyCompactionId = 'codebuddy-compact';

const _compactSummaryTag = '<conversation_history_summary>';
const _compactSummaryCloseTag = '</conversation_history_summary>';
const _summaryTag = '<summary>';
const _summaryCloseTag = '</summary>';

bool _isCompactFrame(Object? meta) =>
    acpMetaText(meta, 'codebuddy.ai/isCompactInternal') == 'true';

String _stripSummaryWrapper(String text) {
  var body = text;
  body = body.replaceAll(_compactSummaryTag, '');
  body = body.replaceAll(_compactSummaryCloseTag, '');
  body = body.replaceAll(_summaryTag, '');
  body = body.replaceAll(_summaryCloseTag, '');
  return body.trim();
}

CompactionStatus _compactionStatus(acpd.CompactionStatus status) =>
    switch (status) {
      acpd.CompactionStatus.inProgress => CompactionStatus.inProgress,
      acpd.CompactionStatus.completed => CompactionStatus.completed,
      acpd.CompactionStatus.failed => CompactionStatus.failed,
      acpd.CompactionStatus.cancelled => CompactionStatus.cancelled,
      acpd.CompactionStatus.other => CompactionStatus.other,
    };

String _summaryText(List<acpd.ContentBlock> blocks) {
  final text = [
    for (final block in blocks)
      if (_contentText(block) case final value?) value,
  ];
  return text.join('\n\n').trim();
}

UserTextDelta? _userTextDelta(acpd.ContentBlock content) {
  final text = _contentText(content);
  return text == null ? null : UserTextDelta(text);
}

ReasoningDelta? _reasoningDelta(acpd.ContentBlock content) {
  final text = _contentText(content);
  return text == null ? null : ReasoningDelta(text);
}

/// Maps ACP response or notification config options without duplicating the
/// session-update mapping used by [decodeAcpSessionUpdate].
List<ConfigOptionSnapshot> decodeAcpConfigOptions(
  Iterable<acpd.SessionConfigOption> options,
) => [for (final option in options) _configOption(option)];

ConfigOptionSnapshot _configOption(acpd.SessionConfigOption option) {
  return switch (option) {
    acpd.SessionConfigSelectOptionValue(
      :final id,
      :final name,
      :final currentValue,
      :final options,
      :final description,
      :final category,
    ) =>
      ConfigOptionSnapshot(
        id: id,
        name: name,
        type: 'select',
        currentValue: currentValue,
        options: _configChoices(options),
        description: description,
        category: category?.toJson(),
      ),
    acpd.SessionConfigBooleanOption(
      :final id,
      :final name,
      :final currentValue,
      :final description,
      :final category,
    ) =>
      ConfigOptionSnapshot(
        id: id,
        name: name,
        type: 'boolean',
        currentBoolean: currentValue,
        description: description,
        category: category?.toJson(),
      ),
  };
}

List<ConfigChoiceSnapshot> _configChoices(
  acpd.SessionConfigSelectOptions options,
) => switch (options) {
  acpd.SessionConfigUngroupedOptions(:final options) => [
    for (final option in options) _configChoice(option),
  ],
  acpd.SessionConfigGroupedOptions(:final groups) => [
    for (final group in groups)
      for (final option in group.options) _configChoice(option),
  ],
};

ConfigChoiceSnapshot _configChoice(acpd.SessionConfigSelectOption option) =>
    ConfigChoiceSnapshot(
      value: option.value,
      name: option.name,
      description: option.description,
      credits: _choiceCredits(option.meta),
    );

String? _choiceCredits(Object? meta) {
  final text = acpMetaText(meta, 'credits')?.trim() ?? '';
  return text.isEmpty ? null : text;
}

ToolCallSnapshot _startedTool(acpd.ToolCall call, Object? notificationMeta) =>
    ToolCallSnapshot(
      id: call.toolCallId,
      name: _toolName(call.kind?.toJson(), call.meta, notificationMeta),
      title: call.title,
      status: _status(call.status),
      inputText: _text(call.rawInput),
      outputText: call.rawOutput != null
          ? _text(call.rawOutput)
          : call.content.isEmpty
          ? null
          : _toolTextOnly(call.content),
      subagentSessionId:
          _subagentSessionId(call.meta) ?? _subagentSessionId(notificationMeta),
      kind: _toolKind(call.kind),
      locations: _toolLocations(call.locations),
      diffs: _toolDiffs(call.content),
    );

/// Subagents-RFD binding: the child session id lives in the tool call `_meta`
/// as `{"subagent_session_info": {"session_id": …}}`.
String? _subagentSessionId(Object? meta) {
  final trimmed =
      acpMetaNestedString(
        meta,
        'subagent_session_info',
        'session_id',
      )?.trim() ??
      '';
  return trimmed.isEmpty ? null : trimmed;
}

AgentEvent _updatedTool(
  acpd.ToolCallUpdate update,
  ToolCallSnapshot? previous,
) {
  final tool = mergeAcpToolCallUpdate(update, previous: previous);
  if (tool.status == ToolCallStatus.completed) {
    final identityChanged =
        previous == null ||
        previous.name != tool.name ||
        previous.title != tool.title ||
        previous.inputText != tool.inputText ||
        previous.kind != tool.kind ||
        !_sameList(previous.locations, tool.locations) ||
        !_sameList(previous.diffs, tool.diffs);
    return ToolCompleted(
      toolCallId: tool.id,
      result: tool.outputText,
      snapshot: identityChanged ? tool : null,
    );
  }
  return ToolUpdated(tool);
}

/// Merges an ACP tool patch with its previous complete value without keeping
/// state. Omitted fields are preserved; ACP's explicit empty content list
/// clears the output text.
ToolCallSnapshot mergeAcpToolCallUpdate(
  acpd.ToolCallUpdate update, {
  ToolCallSnapshot? previous,
}) {
  final status = update.status;
  return ToolCallSnapshot(
    id: update.toolCallId,
    name: update.kind?.toJson() ?? previous?.name ?? 'other',
    title: update.title ?? previous?.title,
    status: status == null
        ? previous?.status ?? ToolCallStatus.pending
        : _status(status),
    inputText: update.rawInput != null
        ? _text(update.rawInput)
        : previous?.inputText,
    outputText: update.rawOutput != null
        ? _text(update.rawOutput)
        : update.content != null
        ? _toolTextOnly(update.content!)
        : previous?.outputText,
    subagentSessionId:
        _subagentSessionId(update.meta) ?? previous?.subagentSessionId,
    kind: _toolKind(update.kind) ?? previous?.kind,
    locations: update.locations == null
        ? previous?.locations ?? const []
        : _toolLocations(update.locations!),
    diffs: update.content != null
        ? _toolDiffs(update.content!)
        : previous?.diffs ?? const [],
  );
}

ToolCallStatus _status(acpd.ToolCallStatus? status) => switch (status) {
  acpd.ToolCallStatus.pending => ToolCallStatus.pending,
  acpd.ToolCallStatus.inProgress => ToolCallStatus.running,
  acpd.ToolCallStatus.completed => ToolCallStatus.completed,
  acpd.ToolCallStatus.failed => ToolCallStatus.failed,
  null => ToolCallStatus.pending,
};

String? _contentText(acpd.ContentBlock content) {
  if (content is acpd.TextContentBlock) return content.text;
  if (content is acpd.EmbeddedResource &&
      content.resource is acpd.TextResourceContents) {
    return (content.resource as acpd.TextResourceContents).text;
  }
  return null;
}

/// Joins the textual [acpd.ToolCallContentBlock]s in [content].
///
/// `ToolCallDiff` new-text is intentionally excluded: the diff is carried in
/// `diffs` and rendered as the edit card, so copying its full text into
/// `outputText` would store every edit twice (journal, transcript, memory).
/// A content list that is only diffs therefore yields null; an empty list
/// yields '' to match the "explicit empty content clears the output" contract.
String? _toolTextOnly(List<acpd.ToolCallContent> content) {
  if (content.isEmpty) return '';
  final text = <String>[];
  for (final item in content) {
    if (item is acpd.ToolCallContentBlock) {
      final value = _contentText(item.content);
      if (value != null) text.add(value);
    }
  }
  return text.isEmpty ? null : text.join('\n');
}

List<ToolDiffSnapshot> _toolDiffs(List<acpd.ToolCallContent> content) => [
  for (final item in content)
    if (item is acpd.ToolCallDiff)
      ToolDiffSnapshot(
        path: item.path,
        oldText: item.oldText,
        newText: item.newText,
      ),
];

ToolCallKind? _toolKind(acpd.ToolKind? kind) => switch (kind) {
  acpd.ToolKind.read => ToolCallKind.read,
  acpd.ToolKind.edit => ToolCallKind.edit,
  acpd.ToolKind.delete => ToolCallKind.delete,
  acpd.ToolKind.move => ToolCallKind.move,
  acpd.ToolKind.search => ToolCallKind.search,
  acpd.ToolKind.execute => ToolCallKind.execute,
  acpd.ToolKind.think => ToolCallKind.think,
  acpd.ToolKind.fetch => ToolCallKind.fetch,
  acpd.ToolKind.switchMode => ToolCallKind.switchMode,
  acpd.ToolKind.other => ToolCallKind.other,
  null => null,
};

/// Locations with an empty path are dropped: the UI cannot open them, and the
/// codec requires a non-empty path.
List<ToolLocationSnapshot> _toolLocations(
  List<acpd.ToolCallLocation> locations,
) => [
  for (final location in locations)
    if (location.path.trim().isNotEmpty)
      ToolLocationSnapshot(
        path: location.path,
        line: (location.line ?? 0) >= 1 ? location.line : null,
      ),
];

bool _sameList<T>(List<T> a, List<T> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

String? _text(Object? value) => switch (value) {
  null => null,
  String value => value,
  _ => jsonEncode(value),
};

String _toolName(String? kind, Object? meta, Object? notificationMeta) {
  for (final candidate in [meta, notificationMeta]) {
    final name = acpMetaNestedString(candidate, 'qoder', 'toolName');
    if (name != null && name.trim().isNotEmpty) return name.trim();
  }
  return kind ?? 'other';
}

String? _nativeEventId(acpd.SessionUpdateNotification notification) {
  for (final meta in [notification.meta, notification.update.meta]) {
    for (final key in const ['nativeEventId', 'eventId', 'id']) {
      final value = acpMetaString(meta, key);
      if (value != null && value.isNotEmpty) return value;
    }
  }
  return null;
}
