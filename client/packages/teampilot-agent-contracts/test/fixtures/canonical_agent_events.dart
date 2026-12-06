import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

const canonicalAgentEventRecords = <Map<String, Object?>>[
  {'type': 'text', 'text': 'hello', 'nativeEventId': 'canonical-text'},
  {
    'type': 'tool_start',
    'nativeEventId': 'canonical-tool-start',
    'tool': {
      'id': 'tool-1',
      'name': 'execute',
      'kind': 'execute',
      'title': 'Run tests',
      'status': 'pending',
      'inputText': 'dart test',
    },
  },
  {
    'type': 'tool_update',
    'nativeEventId': 'canonical-tool-update',
    'tool': {
      'id': 'tool-1',
      'name': 'execute',
      'kind': 'execute',
      'title': 'Run tests',
      'status': 'running',
      'inputText': 'dart test',
      'outputText': 'partial',
    },
  },
  {
    'type': 'tool_complete',
    'nativeEventId': 'canonical-tool-complete',
    'toolCallId': 'tool-1',
    'result': 'done',
  },
  {
    'type': 'usage',
    'nativeEventId': 'canonical-usage',
    'usage': {'totalTokens': 15, 'cost': 0.25, 'currency': 'USD'},
  },
];

final expectedCanonicalAgentEvents = <AgentEvent>[
  TextDelta('hello'),
  ToolStarted(
    ToolCallSnapshot(
      id: 'tool-1',
      name: 'execute',
      title: 'Run tests',
      status: ToolCallStatus.pending,
      inputText: 'dart test',
      kind: ToolCallKind.execute,
    ),
  ),
  ToolUpdated(
    ToolCallSnapshot(
      id: 'tool-1',
      name: 'execute',
      title: 'Run tests',
      status: ToolCallStatus.running,
      inputText: 'dart test',
      outputText: 'partial',
      kind: ToolCallKind.execute,
    ),
  ),
  ToolCompleted(toolCallId: 'tool-1', result: 'done'),
  UsageUpdated(UsageSnapshot(totalTokens: 15, cost: 0.25, currency: 'USD')),
];
