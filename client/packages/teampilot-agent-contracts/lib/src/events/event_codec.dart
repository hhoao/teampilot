library;

import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

import '../seat_interaction.dart';
import '../seat_signal.dart';
import 'agent_event.dart';
import 'event_envelope.dart';
import 'tool_call_kind.dart';

part 'event_codec_payload.dart';
part 'event_codec_tool.dart';

/// Strict schema-1 JSON boundary for typed events.
///
/// Generic JSON maps are created only here. Apart from the pre-existing
/// [SeatInteraction.payload] boundary, decoded events contain typed values only.
final class AgentEventCodec {
  const AgentEventCodec();

  static const schemaVersion = 1;

  Map<String, Object?> encodeEnvelope(EventEnvelope envelope) => {
    'schemaVersion': schemaVersion,
    'eventId': envelope.eventId,
    ..._encodeEnvelopeMetadata(envelope),
    'sequence': envelope.sequence,
    'payload': _encodeEvent(envelope.payload),
  };

  Map<String, Object?> encodeDraft(EventDraft draft) => {
    'schemaVersion': schemaVersion,
    ..._encodeDraftMetadata(draft),
    'payload': _encodeEvent(draft.payload),
  };

  EventEnvelope decodeEnvelope(Object? raw) {
    final json = _object(raw, 'EventEnvelope');
    _expectKeys(
      json,
      {
        'schemaVersion',
        'eventId',
        'seat',
        'agentId',
        'sequence',
        'occurredAt',
        'source',
        'payload',
      },
      {'sourceCursor', 'nativeEventId'},
    );
    _schema(json);
    return EventEnvelope(
      eventId: _text(json, 'eventId'),
      seat: _seat(json['seat']),
      agentId: AgentId.fromJson(_text(json, 'agentId')),
      sequence: _nonNegativeInt(json['sequence'], 'sequence'),
      occurredAt: _dateTime(json['occurredAt']),
      source: _enum(EventSource.values, json['source'], 'source'),
      sourceCursor: json['sourceCursor'] == null
          ? null
          : _cursor(json['sourceCursor']),
      nativeEventId: _optionalText(json, 'nativeEventId'),
      payload: _decodeEvent(_object(json['payload'], 'payload')),
    );
  }

  EventDraft decodeDraft(Object? raw) {
    final json = _object(raw, 'EventDraft');
    _expectKeys(
      json,
      {'schemaVersion', 'seat', 'agentId', 'occurredAt', 'source', 'payload'},
      {'sourceCursor', 'nativeEventId'},
    );
    _schema(json);
    return EventDraft(
      seat: _seat(json['seat']),
      agentId: AgentId.fromJson(_text(json, 'agentId')),
      occurredAt: _dateTime(json['occurredAt']),
      source: _enum(EventSource.values, json['source'], 'source'),
      sourceCursor: json['sourceCursor'] == null
          ? null
          : _cursor(json['sourceCursor']),
      nativeEventId: _optionalText(json, 'nativeEventId'),
      payload: _decodeEvent(_object(json['payload'], 'payload')),
    );
  }

  Map<String, Object?> _encodeEnvelopeMetadata(EventEnvelope envelope) => {
    'seat': {
      'sessionId': envelope.seat.sessionId,
      'memberId': envelope.seat.memberId,
    },
    'agentId': envelope.agentId.value,
    'occurredAt': envelope.occurredAt.toUtc().toIso8601String(),
    'source': envelope.source.name,
    if (envelope.sourceCursor != null)
      'sourceCursor': _encodeCursor(envelope.sourceCursor!),
    if (envelope.nativeEventId != null) 'nativeEventId': envelope.nativeEventId,
  };

  Map<String, Object?> _encodeDraftMetadata(EventDraft draft) => {
    'seat': {
      'sessionId': draft.seat.sessionId,
      'memberId': draft.seat.memberId,
    },
    'agentId': draft.agentId.value,
    'occurredAt': draft.occurredAt.toUtc().toIso8601String(),
    'source': draft.source.name,
    if (draft.sourceCursor != null)
      'sourceCursor': _encodeCursor(draft.sourceCursor!),
    if (draft.nativeEventId != null) 'nativeEventId': draft.nativeEventId,
  };

  Map<String, Object?> _encodeCursor(EventCursor cursor) => {
    'source': cursor.source.name,
    'value': cursor.value,
  };

  EventCursor _cursor(Object? raw) {
    final json = _object(raw, 'EventCursor');
    _expectKeys(json, {'source', 'value'});
    return EventCursor(
      source: _enum(EventSource.values, json['source'], 'cursor.source'),
      value: _text(json, 'value'),
    );
  }

  EventSeatRef _seat(Object? raw) {
    final json = _object(raw, 'EventSeatRef');
    _expectKeys(json, {'sessionId', 'memberId'});
    return EventSeatRef(
      sessionId: _text(json, 'sessionId'),
      memberId: _text(json, 'memberId'),
    );
  }
}

void _schema(Map<String, Object?> json) {
  final version = json['schemaVersion'];
  if (version is! int || version != AgentEventCodec.schemaVersion) {
    throw const FormatException('Unsupported AgentEvent schemaVersion');
  }
}

Map<String, Object?> _object(Object? value, String label) {
  if (value is! Map<String, Object?>) {
    throw FormatException('$label must be an object');
  }
  return value;
}

void _expectKeys(
  Map<String, Object?> json,
  Set<String> required, [
  Set<String> optional = const {},
]) {
  final allowed = {...required, ...optional};
  if (!required.every(json.containsKey) || !json.keys.every(allowed.contains)) {
    throw const FormatException('Missing or unknown JSON key');
  }
}

void _eventKeys(
  Map<String, Object?> json,
  Set<String> required, [
  Set<String> optional = const {},
]) => _expectKeys(json, required, optional);

String _text(Map<String, Object?> json, String key) {
  final value = json[key];
  const mayBeEmpty = {
    'text',
    'message',
    'title',
    'label',
    'description',
    'value',
    'currentValue',
  };
  if (value is! String || (!mayBeEmpty.contains(key) && value.isEmpty)) {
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

int _nonNegativeInt(Object? value, String key) {
  if (value is! int || value < 0) {
    throw FormatException('Expected non-negative integer: $key');
  }
  return value;
}

int? _optionalNonNegativeInt(Map<String, Object?> json, String key) =>
    json[key] == null ? null : _nonNegativeInt(json[key], key);

num? _optionalNumber(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value == null) return null;
  if (value is! num || !value.isFinite || value < 0) {
    throw FormatException('Expected nullable non-negative number: $key');
  }
  return value;
}

DateTime _dateTime(Object? value) {
  if (value is! String || !RegExp(r'(?:Z|[+-]\d{2}:\d{2})$').hasMatch(value)) {
    throw const FormatException('Expected timezone-qualified timestamp');
  }
  final parsed = DateTime.tryParse(value);
  if (parsed == null) throw const FormatException('Invalid timestamp');
  return parsed.toUtc();
}

T _enum<T extends Enum>(List<T> values, Object? raw, String label) {
  if (raw is! String) throw FormatException('Expected enum string: $label');
  for (final value in values) {
    if (value.name == raw) return value;
  }
  throw FormatException('Unknown $label: $raw');
}

List<T> _list<T>(Object? value, T Function(Object?) decode) {
  if (value is! List) throw const FormatException('Expected JSON list');
  return [for (final item in value) decode(item)];
}
