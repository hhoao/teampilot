import 'package:acpd/acpd.dart' as acpd;

acpd.SessionUpdate canonicalAcpUpdate(Map<String, Object?> record) {
  final type = record['type'];
  final id = record['nativeEventId'] as String;
  final meta = <String, Object?>{'nativeEventId': id};
  switch (type) {
    case 'text':
      return acpd.AgentMessageChunk(
        chunk: acpd.ContentChunk(
          content: acpd.TextContentBlock(text: record['text'] as String),
          meta: meta,
        ),
      );
    case 'tool_start':
      final tool = record['tool'] as Map<String, Object?>;
      return acpd.ToolCallUpdateSession(
        toolCall: acpd.ToolCall(
          toolCallId: tool['id'] as String,
          title: tool['title'] as String,
          kind: acpd.ToolKind.execute,
          status: acpd.ToolCallStatus.pending,
          rawInput: tool['inputText'],
          meta: meta,
        ),
      );
    case 'tool_update':
      final tool = record['tool'] as Map<String, Object?>;
      return acpd.ToolCallStatusUpdate(
        update: acpd.ToolCallUpdate(
          toolCallId: tool['id'] as String,
          title: tool['title'] as String,
          kind: acpd.ToolKind.execute,
          status: acpd.ToolCallStatus.inProgress,
          rawInput: tool['inputText'],
          rawOutput: tool['outputText'],
          meta: meta,
        ),
      );
    case 'tool_complete':
      return acpd.ToolCallStatusUpdate(
        update: acpd.ToolCallUpdate(
          toolCallId: record['toolCallId'] as String,
          status: acpd.ToolCallStatus.completed,
          rawOutput: record['result'],
          meta: meta,
        ),
      );
    case 'usage':
      final usage = record['usage'] as Map<String, Object?>;
      return acpd.UsageSessionUpdate(
        used: usage['totalTokens'] as int,
        cost: acpd.Cost(
          amount: usage['cost'] as double,
          currency: usage['currency'] as String,
        ),
        meta: meta,
      );
    default:
      throw StateError('unsupported canonical event: $type');
  }
}
