import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

import 'tui_protocol_event.dart';

/// Converts native structured TUI observations into typed seat content.
///
/// Implementations must reject unsupported or malformed observations with an
/// empty list. They must never infer content from a terminal screen grid.
abstract interface class TuiEventDecoder {
  bool get supportsStructuredContent;

  List<SeatContentEvent> decode(TuiContentObserved observation);
}

/// Explicit capability for TUI surfaces without a structured observation
/// source. Terminal screen bytes remain presentation-only and are never decoded.
final class UnsupportedTuiEventDecoder implements TuiEventDecoder {
  const UnsupportedTuiEventDecoder();

  @override
  bool get supportsStructuredContent => false;

  @override
  List<SeatContentEvent> decode(TuiContentObserved observation) => const [];
}

/// Conservative decoder for explicitly structured hook observations.
///
/// Supported `payload.type` values are `text`/`textDelta`, `tool_start`/
/// `toolStarted`, `tool_update`/`toolUpdated`, `tool_complete`/`toolCompleted`,
/// and `usage`/`usageUpdated`. Text uses a string `text`; tool start/update use
/// a complete `tool` object (or the same fields at the top level) with `id`,
/// `name`, `status`, and optional `title`, `inputText`, and `outputText`.
/// Tool completion uses `toolCallId` and optional `result`. Usage uses a
/// `usage` object (or top-level fields) with optional `inputTokens`,
/// `outputTokens`, `cacheReadTokens`, `cacheWriteTokens`, `totalTokens`, `cost`,
/// and `currency`.
///
/// Unknown fields are ignored. Unknown event types and malformed known
/// payloads produce an empty list; values are never coerced or guessed.
final class ConservativeTuiEventDecoder implements TuiEventDecoder {
  const ConservativeTuiEventDecoder();

  @override
  bool get supportsStructuredContent => true;

  @override
  List<SeatContentEvent> decode(TuiContentObserved observation) {
    try {
      final payload = _decodePayload(observation.payload);
      if (payload == null) return const [];
      return [
        SeatContentEvent(
          payload: payload,
          sourceCursor: observation.sourceCursor,
          nativeEventId: observation.nativeEventId,
          occurredAt: observation.occurredAt,
        ),
      ];
    } on FormatException {
      return const [];
    }
  }

  AgentEvent? _decodePayload(Map<String, Object?> raw) {
    switch (raw['type']) {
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
