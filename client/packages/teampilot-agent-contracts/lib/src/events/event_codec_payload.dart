part of 'event_codec.dart';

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
  CompactionUpdated(:final compactionId, :final status, :final summary, :final error) => {
    'type': 'compactionUpdated',
    'compactionId': compactionId,
    'status': status.name,
    if (summary != null) 'summary': summary,
    if (error != null) 'error': error,
  },
  CompactionSummaryDelta(:final compactionId, :final text) => {
    'type': 'compactionSummaryDelta',
    'compactionId': compactionId,
    'text': text,
  },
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
  AuthRequired(:final message) => {'type': 'authRequired', 'message': message},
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
    case 'compactionUpdated':
      _eventKeys(
        json,
        {'type', 'compactionId', 'status'},
        {'summary', 'error'},
      );
      return CompactionUpdated(
        compactionId: _text(json, 'compactionId'),
        status: _enum(CompactionStatus.values, json['status'], 'status'),
        summary: _optionalText(json, 'summary'),
        error: _optionalText(json, 'error'),
      );
    case 'compactionSummaryDelta':
      _eventKeys(json, {'type', 'compactionId', 'text'});
      return CompactionSummaryDelta(
        compactionId: _text(json, 'compactionId'),
        text: _text(json, 'text'),
      );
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
      return AvailableCommandsUpdated(_list(json['commands'], _decodeCommand));
    case 'configOptionsUpdated':
      _eventKeys(json, {'type', 'options'});
      return ConfigOptionsUpdated(_list(json['options'], _decodeConfigOption));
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
        'credits': choice.credits,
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
  _expectKeys(json, {'value', 'name', 'description', 'credits'});
  return ConfigChoiceSnapshot(
    value: _text(json, 'value'),
    name: _text(json, 'name'),
    description: _optionalText(json, 'description'),
    credits: _optionalText(json, 'credits'),
  );
}

Map<String, Object?> _tool(ToolCallSnapshot tool) => {
  'id': tool.id,
  'name': tool.name,
  'title': tool.title,
  'status': tool.status.name,
  'inputText': tool.inputText,
  'outputText': tool.outputText,
  if (tool.diffs.isNotEmpty)
    'diffs': [
      for (final diff in tool.diffs)
        {
          'path': diff.path,
          'newText': diff.newText,
          'oldText': diff.oldText,
        },
    ],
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
  }, {'diffs'});
  return ToolCallSnapshot(
    id: _text(json, 'id'),
    name: _text(json, 'name'),
    title: _optionalText(json, 'title'),
    status: _enum(ToolCallStatus.values, json['status'], 'tool.status'),
    inputText: _optionalText(json, 'inputText'),
    outputText: _optionalText(json, 'outputText'),
    diffs: json['diffs'] == null
        ? const []
        : List.unmodifiable(_list(json['diffs'], _decodeToolDiff)),
  );
}

ToolDiffSnapshot _decodeToolDiff(Object? raw) {
  final json = _object(raw, 'ToolDiffSnapshot');
  _expectKeys(json, {'path', 'newText'}, {'oldText'});
  return ToolDiffSnapshot(
    path: _diffText(json, 'path'),
    newText: _diffText(json, 'newText'),
    oldText: _optionalText(json, 'oldText'),
  );
}

/// Reads a required string that may legitimately be empty (a diff can delete
/// all file content, so [newText] has no non-empty guarantee).
String _diffText(Map<String, Object?> json, String key) {
  final value = _optionalText(json, key);
  if (value == null) throw FormatException('Expected string: $key');
  return value;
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
    kind: _enum(SeatInteractionOptionKind.values, json['kind'], 'option.kind'),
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
