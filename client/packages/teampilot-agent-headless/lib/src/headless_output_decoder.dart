import 'dart:convert';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

import 'headless_output.dart';

abstract interface class HeadlessOutputDecoder {
  HeadlessOutput decode(String line);

  HeadlessResult finalize({
    required String rawStdout,
    required String stderr,
    required int exitCode,
  });
}

final class RawHeadlessOutputDecoder implements HeadlessOutputDecoder {
  const RawHeadlessOutputDecoder();

  @override
  HeadlessOutput decode(String line) => HeadlessOutput(
    line: line,
    events: [if (line.isNotEmpty) SeatContentEvent(payload: TextDelta(line))],
  );

  @override
  HeadlessResult finalize({
    required String rawStdout,
    required String stderr,
    required int exitCode,
  }) => HeadlessResult(
    text: rawStdout.trim(),
    rawStdout: rawStdout,
    stderr: stderr,
    exitCode: exitCode,
  );
}

/// Decodes an explicit typed JSONL wire format without inferring CLI-specific
/// events. Recognized discriminators are `text`, `tool_start`, `tool_update`,
/// `tool_complete`, `usage`, and `result`; other records are ignored.
///
/// Tool records contain a complete `tool` snapshot. Usage fields may be absent
/// or null, which means unknown. A terminal `result` emits its text only when
/// no text was streamed, so result-only runs still reach the typed event plane.
final class JsonlHeadlessOutputDecoder implements HeadlessOutputDecoder {
  JsonlHeadlessOutputDecoder();

  String? _resultText;
  bool _emittedText = false;

  @override
  HeadlessOutput decode(String line) {
    if (line.isEmpty) return HeadlessOutput(line: line);
    final Object? decoded;
    try {
      decoded = jsonDecode(line);
    } on FormatException {
      rethrow;
    }
    final json = _object(decoded, 'JSONL record');
    final type = _eventType(json);
    final AgentEvent? payload;
    switch (type) {
      case 'text':
        final text = _text(json, 'text');
        payload = TextDelta(text);
        if (text.isNotEmpty) _emittedText = true;
      case 'tool_start':
        payload = ToolStarted(_tool(json['tool']));
      case 'tool_update':
        payload = ToolUpdated(_tool(json['tool']));
      case 'tool_complete':
        payload = ToolCompleted(
          toolCallId: _text(json, 'toolCallId'),
          result: _optionalText(json, 'result'),
        );
      case 'usage':
        payload = UsageUpdated(_usage(json['usage'] ?? json));
      case 'result':
        final resultText = _text(json, 'result');
        _resultText = resultText;
        if (_emittedText) {
          return HeadlessOutput(line: line, resultText: resultText);
        }
        _emittedText = true;
        return HeadlessOutput(
          line: line,
          resultText: resultText,
          events: [_content(TextDelta(resultText), json)],
        );
      default:
        return HeadlessOutput(line: line);
    }
    return HeadlessOutput(line: line, events: [_content(payload, json)]);
  }

  @override
  HeadlessResult finalize({
    required String rawStdout,
    required String stderr,
    required int exitCode,
  }) => HeadlessResult(
    text: _resultText ?? rawStdout.trim(),
    rawStdout: rawStdout,
    stderr: stderr,
    exitCode: exitCode,
  );
}

SeatContentEvent _content(AgentEvent payload, Map<String, Object?> json) =>
    SeatContentEvent(
      payload: payload,
      nativeEventId: _optionalText(json, 'nativeEventId'),
      sourceCursor: _cursor(json['sourceCursor']),
      occurredAt: _timestamp(json['occurredAt']),
    );

String? _eventType(Map<String, Object?> json) {
  final event = json['event'];
  final type = json['type'];
  if (event != null && type != null && event != type) {
    throw const FormatException('Conflicting JSONL event discriminators');
  }
  final value = event ?? type;
  if (value == null) return null;
  if (value is! String || value.isEmpty) {
    throw const FormatException('JSONL event must be a non-empty string');
  }
  return value;
}

ToolCallSnapshot _tool(Object? raw) {
  final json = _object(raw, 'tool');
  return ToolCallSnapshot(
    id: _text(json, 'id'),
    name: _text(json, 'name'),
    status: _enum(ToolCallStatus.values, json['status'], 'tool.status'),
    title: _optionalText(json, 'title'),
    inputText: _optionalText(json, 'inputText'),
    outputText: _optionalText(json, 'outputText'),
    kind: ToolCallKind.parse(json['kind']),
  );
}

UsageSnapshot _usage(Object? raw) {
  final json = _object(raw, 'usage');
  return UsageSnapshot(
    inputTokens: _optionalToken(json, 'inputTokens'),
    outputTokens: _optionalToken(json, 'outputTokens'),
    cacheReadTokens: _optionalToken(json, 'cacheReadTokens'),
    cacheWriteTokens: _optionalToken(json, 'cacheWriteTokens'),
    totalTokens: _optionalToken(json, 'totalTokens'),
    cost: _optionalNumber(json, 'cost'),
    currency: _optionalText(json, 'currency'),
  );
}

EventCursor? _cursor(Object? raw) {
  if (raw == null) return null;
  if (raw is String) {
    if (raw.isEmpty) {
      throw const FormatException('sourceCursor must not be empty');
    }
    return EventCursor(source: EventSource.headless, value: raw);
  }
  final json = _object(raw, 'sourceCursor');
  return EventCursor(
    source: _enum(EventSource.values, json['source'], 'sourceCursor.source'),
    value: _text(json, 'value'),
  );
}

DateTime? _timestamp(Object? raw) {
  if (raw == null) return null;
  if (raw is! String) {
    throw const FormatException('occurredAt must be an ISO-8601 timestamp');
  }
  final parsed = DateTime.tryParse(raw);
  if (parsed == null) {
    throw const FormatException('occurredAt must be an ISO-8601 timestamp');
  }
  return parsed.toUtc();
}

Map<String, Object?> _object(Object? value, String label) {
  if (value is! Map<String, Object?>) {
    throw FormatException('$label must be an object');
  }
  return value;
}

String _text(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is! String || (value.isEmpty && key != 'text')) {
    throw FormatException('Expected valid string: $key');
  }
  return value;
}

String? _optionalText(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value != null && value is! String) {
    throw FormatException('Expected nullable string: $key');
  }
  return value as String?;
}

int? _optionalToken(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value == null) return null;
  if (value is! int || value < 0) {
    throw FormatException('Expected nullable non-negative integer: $key');
  }
  return value;
}

num? _optionalNumber(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value == null) return null;
  if (value is! num || !value.isFinite || value < 0) {
    throw FormatException('Expected nullable non-negative number: $key');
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
