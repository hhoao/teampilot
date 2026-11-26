import 'dart:convert';

import 'package:acpd/acpd.dart' as acpd;
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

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
    acpd.AgentMessageChunk(:final chunk) => _textDelta(chunk.content),
    acpd.AgentThoughtChunk(:final chunk) => _textDelta(chunk.content),
    acpd.ToolCallUpdateSession(:final toolCall) => ToolStarted(
      _startedTool(toolCall),
    ),
    acpd.ToolCallStatusUpdate(:final update) => _updatedTool(
      update,
      previousTool,
    ),
    acpd.UsageSessionUpdate(:final used, :final cost) => UsageUpdated(
      UsageSnapshot(
        totalTokens: used,
        cost: cost?.amount,
        currency: cost?.currency,
      ),
    ),
    acpd.UserMessageChunk() ||
    acpd.PlanUpdate() ||
    acpd.AvailableCommandsSessionUpdate() ||
    acpd.CurrentModeSessionUpdate() ||
    acpd.ConfigOptionSessionUpdate() ||
    acpd.SessionInfoSessionUpdate() ||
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

TextDelta? _textDelta(acpd.ContentBlock content) {
  final text = _contentText(content);
  return text == null ? null : TextDelta(text);
}

ToolCallSnapshot _startedTool(acpd.ToolCall call) => ToolCallSnapshot(
  id: call.toolCallId,
  name: call.kind?.toJson() ?? 'other',
  title: call.title,
  status: _status(call.status),
  inputText: _text(call.rawInput),
  outputText: call.rawOutput != null
      ? _text(call.rawOutput)
      : call.content.isEmpty
      ? null
      : _toolContentText(call.content),
);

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
        previous.inputText != tool.inputText;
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
        ? _toolContentText(update.content!)
        : previous?.outputText,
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

String? _toolContentText(List<acpd.ToolCallContent> content) {
  if (content.isEmpty) return '';
  final text = <String>[];
  for (final item in content) {
    if (item is acpd.ToolCallContentBlock) {
      final value = _contentText(item.content);
      if (value != null) text.add(value);
    } else if (item is acpd.ToolCallDiff) {
      text.add(item.newText);
    }
  }
  return text.isEmpty ? null : text.join('\n');
}

String? _text(Object? value) => switch (value) {
  null => null,
  String value => value,
  _ => jsonEncode(value),
};

String? _nativeEventId(acpd.SessionUpdateNotification notification) {
  for (final meta in [notification.meta, notification.update.meta]) {
    for (final key in const ['nativeEventId', 'eventId', 'id']) {
      final value = meta[key];
      if (value is String && value.isNotEmpty) return value;
    }
  }
  return null;
}
