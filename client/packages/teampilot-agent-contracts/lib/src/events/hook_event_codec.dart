import 'agent_event.dart';
import 'event_envelope.dart';
import 'seat_content_event.dart';
import 'tool_call_kind.dart';

/// Decodes explicitly structured hook content without inferring terminal text.
List<SeatContentEvent> decodeHookEvent(
  Map<String, Object?> payload, {
  String? nativeEventId,
  EventCursor? sourceCursor,
  DateTime? occurredAt,
}) {
  final AgentEvent? event;
  try {
    event = _decodePayload(payload);
  } on FormatException {
    return const [];
  }
  if (event == null) return const [];
  return [
    SeatContentEvent(
      payload: event,
      nativeEventId: nativeEventId,
      sourceCursor:
          sourceCursor ??
          (nativeEventId == null
              ? null
              : EventCursor(source: EventSource.hook, value: nativeEventId)),
      occurredAt: occurredAt,
    ),
  ];
}

AgentEvent? _decodePayload(Map<String, Object?> raw) {
  switch (raw['type'] ?? raw['event']) {
    case 'text':
    case 'textDelta':
      return TextDelta(_string(raw['text'], 'text', mayBeEmpty: true));
    case 'tool_start':
    case 'toolStarted':
      return ToolStarted(_tool(raw));
    case 'tool_update':
    case 'toolUpdated':
      return ToolUpdated(_tool(raw));
    case 'tool_complete':
    case 'toolCompleted':
      return ToolCompleted(
        toolCallId: _string(raw['toolCallId'], 'toolCallId'),
        result: _optionalString(raw['result'], 'result'),
      );
    case 'usage':
    case 'usageUpdated':
      return UsageUpdated(_usage(raw));
    default:
      return null;
  }
}

ToolCallSnapshot _tool(Map<String, Object?> raw) {
  final json = raw.containsKey('tool') ? _object(raw['tool'], 'tool') : raw;
  return ToolCallSnapshot(
    id: _string(json['id'], 'tool.id'),
    name: _string(json['name'], 'tool.name'),
    status: _enum(ToolCallStatus.values, json['status'], 'tool.status'),
    title: _optionalString(json['title'], 'tool.title'),
    inputText: _optionalString(json['inputText'], 'tool.inputText'),
    outputText: _optionalString(json['outputText'], 'tool.outputText'),
    kind: ToolCallKind.parse(json['kind']),
  );
}

UsageSnapshot _usage(Map<String, Object?> raw) {
  final json = raw.containsKey('usage') ? _object(raw['usage'], 'usage') : raw;
  return UsageSnapshot(
    inputTokens: _optionalToken(json['inputTokens'], 'usage.inputTokens'),
    outputTokens: _optionalToken(json['outputTokens'], 'usage.outputTokens'),
    cacheReadTokens: _optionalToken(
      json['cacheReadTokens'],
      'usage.cacheReadTokens',
    ),
    cacheWriteTokens: _optionalToken(
      json['cacheWriteTokens'],
      'usage.cacheWriteTokens',
    ),
    totalTokens: _optionalToken(json['totalTokens'], 'usage.totalTokens'),
    cost: _optionalNumber(json['cost'], 'usage.cost'),
    currency: _optionalString(json['currency'], 'usage.currency'),
  );
}

Map<String, Object?> _object(Object? value, String label) {
  if (value is! Map<String, Object?>) {
    throw FormatException('$label must be an object');
  }
  return value;
}

String _string(Object? value, String label, {bool mayBeEmpty = false}) {
  if (value is! String || (!mayBeEmpty && value.isEmpty)) {
    throw FormatException('Expected string: $label');
  }
  return value;
}

String? _optionalString(Object? value, String label) {
  if (value != null && value is! String) {
    throw FormatException('Expected nullable string: $label');
  }
  return value as String?;
}

int? _optionalToken(Object? value, String label) {
  if (value == null) return null;
  if (value is! int || value < 0) {
    throw FormatException('Expected nullable non-negative integer: $label');
  }
  return value;
}

num? _optionalNumber(Object? value, String label) {
  if (value == null) return null;
  if (value is! num || !value.isFinite || value < 0) {
    throw FormatException('Expected nullable non-negative number: $label');
  }
  return value;
}

T _enum<T extends Enum>(List<T> values, Object? raw, String label) {
  if (raw is! String) throw FormatException('Expected enum string: $label');
  for (final value in values) {
    if (value.name == raw) return value;
  }
  throw FormatException('Unknown $label: $raw');
}
