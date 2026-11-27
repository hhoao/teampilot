import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

import '../seat_interaction.dart';
import '../seat_signal.dart';
import 'agent_event.dart';
import 'event_envelope.dart';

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

  Map<String, Object?> _encodeEvent(AgentEvent event) => switch (event) {
    SessionStarted(:final nativeSessionId) => {
      'type': 'sessionStarted',
      if (nativeSessionId != null) 'nativeSessionId': nativeSessionId,
    },
    SessionEnded(:final reason) => {
      'type': 'sessionEnded',
      if (reason != null) 'reason': reason,
    },
    TurnStarted(:final deliveryId, :final nativeRequestId) => {
      'type': 'turnStarted',
      'deliveryId': deliveryId,
      if (nativeRequestId != null) 'nativeRequestId': nativeRequestId,
    },
    TurnCompleted(:final deliveryId, :final stopReason) => {
      'type': 'turnCompleted',
      'deliveryId': deliveryId,
      if (stopReason != null) 'stopReason': stopReason,
    },
    TurnFailed(:final deliveryId, :final message) => {
      'type': 'turnFailed',
      'deliveryId': deliveryId,
      'message': message,
    },
    TurnCancelled(:final deliveryId) => {
      'type': 'turnCancelled',
      'deliveryId': deliveryId,
    },
    TextDelta(:final text) => {'type': 'textDelta', 'text': text},
    UserTextDelta(:final text) => {'type': 'userTextDelta', 'text': text},
    OutOfTurnRunEnded(:final reason) => {
      'type': 'outOfTurnRunEnded',
      if (reason != null) 'reason': reason,
    },
    ClientNotification(:final method, :final params) => {
      'type': 'clientNotification',
      'method': method,
      'params': params,
    },
    ReasoningDelta(:final text) => {'type': 'reasoningDelta', 'text': text},
    PlanUpdated(:final entries) => {
      'type': 'planUpdated',
      'entries': [for (final entry in entries) _planEntry(entry)],
    },
    AvailableCommandsUpdated(:final commands) => {
      'type': 'availableCommandsUpdated',
      'commands': [for (final command in commands) _command(command)],
    },
    ConfigOptionsUpdated(:final options) => {
      'type': 'configOptionsUpdated',
      'options': [for (final option in options) _configOption(option)],
    },
    CurrentModeUpdated(:final modeId) => {
      'type': 'currentModeUpdated',
      'modeId': modeId,
    },
    SessionInfoUpdated(:final title, :final updatedAt) => {
      'type': 'sessionInfoUpdated',
      if (title != null) 'title': title,
      if (updatedAt != null) 'updatedAt': updatedAt,
    },
    ToolStarted(:final tool) => {'type': 'toolStarted', 'tool': _tool(tool)},
    ToolUpdated(:final tool) => {'type': 'toolUpdated', 'tool': _tool(tool)},
    ToolCompleted(:final toolCallId, :final result, :final snapshot) => {
      'type': 'toolCompleted',
      'toolCallId': toolCallId,
      if (result != null) 'result': result,
      if (snapshot != null) 'snapshot': _tool(snapshot),
    },
    PermissionRequested(:final interaction) => {
      'type': 'permissionRequested',
      'interaction': _interaction(interaction),
    },
    QuestionRequested(:final interaction) => {
      'type': 'questionRequested',
      'interaction': _interaction(interaction),
    },
    PlanRequested(:final interaction) => {
      'type': 'planRequested',
      'interaction': _interaction(interaction),
    },
    InteractionResolved(:final interactionId, :final response) => {
      'type': 'interactionResolved',
      'interactionId': interactionId,
      if (response != null) 'response': _response(response),
    },
    AuthRequired(:final message) => {
      'type': 'authRequired',
      'message': message,
    },
    BackgroundWorkChanged(:final items) => {
      'type': 'backgroundWorkChanged',
      'items': [for (final item in items) _backgroundItem(item)],
    },
    UsageUpdated(:final usage) => {
      'type': 'usageUpdated',
      'usage': _usage(usage),
    },
    PromptAcknowledged(:final deliveryId, :final nativeRequestId) => {
      'type': 'promptAcknowledged',
      'deliveryId': deliveryId,
      if (nativeRequestId != null) 'nativeRequestId': nativeRequestId,
    },
  };

  AgentEvent _decodeEvent(Map<String, Object?> json) {
    final type = _text(json, 'type');
    switch (type) {
      case 'sessionStarted':
        _eventKeys(json, {'type'}, {'nativeSessionId'});
        return SessionStarted(
          nativeSessionId: _optionalText(json, 'nativeSessionId'),
        );
      case 'sessionEnded':
        _eventKeys(json, {'type'}, {'reason'});
        return SessionEnded(reason: _optionalText(json, 'reason'));
      case 'turnStarted':
        _eventKeys(json, {'type', 'deliveryId'}, {'nativeRequestId'});
        return TurnStarted(
          deliveryId: _text(json, 'deliveryId'),
          nativeRequestId: _optionalText(json, 'nativeRequestId'),
        );
      case 'turnCompleted':
        _eventKeys(json, {'type', 'deliveryId'}, {'stopReason'});
        return TurnCompleted(
          deliveryId: _text(json, 'deliveryId'),
          stopReason: _optionalText(json, 'stopReason'),
        );
      case 'turnFailed':
        _eventKeys(json, {'type', 'deliveryId', 'message'});
        return TurnFailed(
          deliveryId: _text(json, 'deliveryId'),
          message: _text(json, 'message'),
        );
      case 'turnCancelled':
        _eventKeys(json, {'type', 'deliveryId'});
        return TurnCancelled(deliveryId: _text(json, 'deliveryId'));
      case 'textDelta':
        _eventKeys(json, {'type', 'text'});
        return TextDelta(_text(json, 'text'));
      case 'userTextDelta':
        _eventKeys(json, {'type', 'text'});
        return UserTextDelta(_text(json, 'text'));
      case 'outOfTurnRunEnded':
        _eventKeys(json, {'type'}, {'reason'});
        return OutOfTurnRunEnded(reason: _optionalText(json, 'reason'));
      case 'clientNotification':
        _eventKeys(json, {'type', 'method', 'params'});
        return ClientNotification(
          method: _text(json, 'method'),
          params: _object(json['params'], 'ClientNotification.params'),
        );
      case 'reasoningDelta':
        _eventKeys(json, {'type', 'text'});
        return ReasoningDelta(_text(json, 'text'));
      case 'planUpdated':
        _eventKeys(json, {'type', 'entries'});
        return PlanUpdated(_list(json['entries'], _decodePlanEntry));
      case 'availableCommandsUpdated':
        _eventKeys(json, {'type', 'commands'});
        return AvailableCommandsUpdated(
          _list(json['commands'], _decodeCommand),
        );
      case 'configOptionsUpdated':
        _eventKeys(json, {'type', 'options'});
        return ConfigOptionsUpdated(
          _list(json['options'], _decodeConfigOption),
        );
      case 'currentModeUpdated':
        _eventKeys(json, {'type', 'modeId'});
        return CurrentModeUpdated(_text(json, 'modeId'));
      case 'sessionInfoUpdated':
        _eventKeys(json, {'type'}, {'title', 'updatedAt'});
        return SessionInfoUpdated(
          title: _optionalText(json, 'title'),
          updatedAt: _optionalText(json, 'updatedAt'),
        );
      case 'toolStarted':
        _eventKeys(json, {'type', 'tool'});
        return ToolStarted(_decodeTool(json['tool']));
      case 'toolUpdated':
        _eventKeys(json, {'type', 'tool'});
        return ToolUpdated(_decodeTool(json['tool']));
      case 'toolCompleted':
        _eventKeys(json, {'type', 'toolCallId'}, {'result', 'snapshot'});
        final toolCallId = _text(json, 'toolCallId');
        final snapshot = json['snapshot'] == null
            ? null
            : _decodeTool(json['snapshot']);
        if (snapshot != null &&
            (snapshot.id != toolCallId ||
                snapshot.status != ToolCallStatus.completed)) {
          throw const FormatException(
            'ToolCompleted snapshot must match its completed tool call',
          );
        }
        return ToolCompleted(
          toolCallId: toolCallId,
          result: _optionalText(json, 'result'),
          snapshot: snapshot,
        );
      case 'permissionRequested':
        _eventKeys(json, {'type', 'interaction'});
        return PermissionRequested(_decodeInteraction(json['interaction']));
      case 'questionRequested':
        _eventKeys(json, {'type', 'interaction'});
        return QuestionRequested(_decodeInteraction(json['interaction']));
      case 'planRequested':
        _eventKeys(json, {'type', 'interaction'});
        return PlanRequested(_decodeInteraction(json['interaction']));
      case 'interactionResolved':
        _eventKeys(json, {'type', 'interactionId'}, {'response'});
        final interactionId = _text(json, 'interactionId');
        final response = json['response'] == null
            ? null
            : _decodeResponse(json['response']);
        if (response != null && response.interactionId != interactionId) {
          throw const FormatException(
            'InteractionResolved response id does not match',
          );
        }
        return InteractionResolved(
          interactionId: interactionId,
          response: response,
        );
      case 'authRequired':
        _eventKeys(json, {'type', 'message'});
        return AuthRequired(_text(json, 'message'));
      case 'backgroundWorkChanged':
        _eventKeys(json, {'type', 'items'});
        return BackgroundWorkChanged(_list(json['items'], _decodeBackground));
      case 'usageUpdated':
        _eventKeys(json, {'type', 'usage'});
        return UsageUpdated(_decodeUsage(json['usage']));
      case 'promptAcknowledged':
        _eventKeys(json, {'type', 'deliveryId'}, {'nativeRequestId'});
        return PromptAcknowledged(
          deliveryId: _text(json, 'deliveryId'),
          nativeRequestId: _optionalText(json, 'nativeRequestId'),
        );
      default:
        throw FormatException('Unknown AgentEvent type: $type');
    }
  }

  Map<String, Object?> _planEntry(PlanEntrySnapshot entry) => {
    'content': entry.content,
    'priority': entry.priority.name,
    'status': entry.status.name,
  };

  PlanEntrySnapshot _decodePlanEntry(Object? raw) {
    final json = _object(raw, 'PlanEntrySnapshot');
    _expectKeys(json, {'content', 'priority', 'status'});
    return PlanEntrySnapshot(
      content: _text(json, 'content'),
      priority: _enum(PlanEntryPriority.values, json['priority'], 'priority'),
      status: _enum(PlanEntryStatus.values, json['status'], 'status'),
    );
  }

  Map<String, Object?> _command(AvailableCommandSnapshot command) => {
    'name': command.name,
    'description': command.description,
    'inputHint': command.inputHint,
  };

  AvailableCommandSnapshot _decodeCommand(Object? raw) {
    final json = _object(raw, 'AvailableCommandSnapshot');
    _expectKeys(json, {'name', 'description', 'inputHint'});
    return AvailableCommandSnapshot(
      name: _text(json, 'name'),
      description: _text(json, 'description'),
      inputHint: _optionalText(json, 'inputHint'),
    );
  }

  Map<String, Object?> _configOption(ConfigOptionSnapshot option) => {
    'id': option.id,
    'name': option.name,
    'type': option.type,
    'currentValue': option.currentValue,
    'currentBoolean': option.currentBoolean,
    'options': [
      for (final choice in option.options)
        {
          'value': choice.value,
          'name': choice.name,
          'description': choice.description,
        },
    ],
    'description': option.description,
    'category': option.category,
  };

  ConfigOptionSnapshot _decodeConfigOption(Object? raw) {
    final json = _object(raw, 'ConfigOptionSnapshot');
    _expectKeys(json, {
      'id',
      'name',
      'type',
      'currentValue',
      'currentBoolean',
      'options',
      'description',
      'category',
    });
    final type = _text(json, 'type');
    if (type != 'select' && type != 'boolean') {
      throw const FormatException('Unknown config option type');
    }
    final currentBoolean = json['currentBoolean'];
    if (currentBoolean != null && currentBoolean is! bool) {
      throw const FormatException('Expected nullable boolean');
    }
    return ConfigOptionSnapshot(
      id: _text(json, 'id'),
      name: _text(json, 'name'),
      type: type,
      currentValue: _optionalText(json, 'currentValue'),
      currentBoolean: currentBoolean as bool?,
      options: _list(json['options'], _decodeConfigChoice),
      description: _optionalText(json, 'description'),
      category: _optionalText(json, 'category'),
    );
  }

  ConfigChoiceSnapshot _decodeConfigChoice(Object? raw) {
    final json = _object(raw, 'ConfigChoiceSnapshot');
    _expectKeys(json, {'value', 'name', 'description'});
    return ConfigChoiceSnapshot(
      value: _text(json, 'value'),
      name: _text(json, 'name'),
      description: _optionalText(json, 'description'),
    );
  }

  Map<String, Object?> _tool(ToolCallSnapshot tool) => {
    'id': tool.id,
    'name': tool.name,
    'title': tool.title,
    'status': tool.status.name,
    'inputText': tool.inputText,
    'outputText': tool.outputText,
  };

  ToolCallSnapshot _decodeTool(Object? raw) {
    final json = _object(raw, 'ToolCallSnapshot');
    _expectKeys(json, {
      'id',
      'name',
      'title',
      'status',
      'inputText',
      'outputText',
    });
    return ToolCallSnapshot(
      id: _text(json, 'id'),
      name: _text(json, 'name'),
      title: _optionalText(json, 'title'),
      status: _enum(ToolCallStatus.values, json['status'], 'tool.status'),
      inputText: _optionalText(json, 'inputText'),
      outputText: _optionalText(json, 'outputText'),
    );
  }

  Map<String, Object?> _usage(UsageSnapshot usage) => {
    'inputTokens': usage.inputTokens,
    'outputTokens': usage.outputTokens,
    'cacheReadTokens': usage.cacheReadTokens,
    'cacheWriteTokens': usage.cacheWriteTokens,
    'totalTokens': usage.totalTokens,
    'contextWindowTokens': usage.contextWindowTokens,
    'cost': usage.cost,
    'currency': usage.currency,
  };

  UsageSnapshot _decodeUsage(Object? raw) {
    final json = _object(raw, 'UsageSnapshot');
    _expectKeys(json, {
      'inputTokens',
      'outputTokens',
      'cacheReadTokens',
      'cacheWriteTokens',
      'totalTokens',
      'contextWindowTokens',
      'cost',
      'currency',
    });
    return UsageSnapshot(
      inputTokens: _optionalNonNegativeInt(json, 'inputTokens'),
      outputTokens: _optionalNonNegativeInt(json, 'outputTokens'),
      cacheReadTokens: _optionalNonNegativeInt(json, 'cacheReadTokens'),
      cacheWriteTokens: _optionalNonNegativeInt(json, 'cacheWriteTokens'),
      totalTokens: _optionalNonNegativeInt(json, 'totalTokens'),
      contextWindowTokens: _optionalNonNegativeInt(json, 'contextWindowTokens'),
      cost: _optionalNumber(json, 'cost'),
      currency: _optionalText(json, 'currency'),
    );
  }

  Map<String, Object?> _backgroundItem(BackgroundWorkItem item) => {
    'id': item.id,
    'label': item.label,
    'status': item.status.name,
  };

  BackgroundWorkItem _decodeBackground(Object? raw) {
    final json = _object(raw, 'BackgroundWorkItem');
    _expectKeys(json, {'id', 'label', 'status'});
    return BackgroundWorkItem(
      id: _text(json, 'id'),
      label: _text(json, 'label'),
      status: _enum(BackgroundWorkStatus.values, json['status'], 'status'),
    );
  }

  Map<String, Object?> _interaction(SeatInteraction interaction) => {
    'id': interaction.id,
    'kind': interaction.kind.name,
    'title': interaction.title,
    'options': [
      for (final option in interaction.options)
        {'id': option.id, 'label': option.label, 'kind': option.kind.name},
    ],
    'payload': _encodeJson(interaction.payload),
  };

  SeatInteraction _decodeInteraction(Object? raw) {
    final json = _object(raw, 'SeatInteraction');
    _expectKeys(json, {'id', 'kind', 'title', 'options', 'payload'});
    return SeatInteraction(
      id: _text(json, 'id'),
      kind: _enum(SeatInteractionKind.values, json['kind'], 'interaction.kind'),
      title: _text(json, 'title'),
      options: List.unmodifiable(_list(json['options'], _decodeOption)),
      payload:
          _decodeJson(_object(json['payload'], 'interaction.payload'))
              as Map<String, Object?>,
    );
  }

  SeatInteractionOption _decodeOption(Object? raw) {
    final json = _object(raw, 'SeatInteractionOption');
    _expectKeys(json, {'id', 'label', 'kind'});
    return SeatInteractionOption(
      id: _text(json, 'id'),
      label: _text(json, 'label'),
      kind: _enum(
        SeatInteractionOptionKind.values,
        json['kind'],
        'option.kind',
      ),
    );
  }

  Map<String, Object?> _response(SeatInteractionResponse response) => {
    'interactionId': response.interactionId,
    'payload': _encodeJson(response.payload),
  };

  SeatInteractionResponse _decodeResponse(Object? raw) {
    final json = _object(raw, 'SeatInteractionResponse');
    _expectKeys(json, {'interactionId', 'payload'});
    return SeatInteractionResponse(
      interactionId: _text(json, 'interactionId'),
      payload:
          _decodeJson(_object(json['payload'], 'response.payload'))
              as Map<String, Object?>,
    );
  }

  Object? _encodeJson(Object? value) {
    if (value == null || value is bool || value is String || value is int) {
      return value;
    }
    if (value is double) {
      if (!value.isFinite) {
        throw const FormatException('Non-finite JSON number');
      }
      return value;
    }
    if (value is List) {
      return [for (final item in value) _encodeJson(item)];
    }
    if (value is Map) {
      final result = <String, Object?>{};
      for (final entry in value.entries) {
        if (entry.key is! String) {
          throw const FormatException('JSON object keys must be strings');
        }
        result[entry.key as String] = _encodeJson(entry.value);
      }
      return result;
    }
    throw const FormatException('Interaction payload is not JSON data');
  }

  Object? _decodeJson(Object? value) {
    if (value == null || value is bool || value is String || value is int) {
      return value;
    }
    if (value is double) {
      if (!value.isFinite) {
        throw const FormatException('Non-finite JSON number');
      }
      return value;
    }
    if (value is List) {
      return List.unmodifiable([for (final item in value) _decodeJson(item)]);
    }
    if (value is Map) {
      final result = <String, Object?>{};
      for (final entry in value.entries) {
        if (entry.key is! String) {
          throw const FormatException('JSON object keys must be strings');
        }
        result[entry.key as String] = _decodeJson(entry.value);
      }
      return Map<String, Object?>.unmodifiable(result);
    }
    throw const FormatException('Interaction payload is not JSON data');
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
