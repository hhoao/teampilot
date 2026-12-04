import 'package:acpd/acpd.dart' as acpd;
import 'package:teampilot_agent_acp/teampilot_agent_acp.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:test/test.dart';

import '../../teampilot-agent-contracts/test/fixtures/canonical_agent_events.dart';
import 'support/canonical_acp_updates.dart';

void main() {
  test('canonical fixture decodes to protocol-neutral event shapes', () {
    final events = <SeatContentEvent>[];
    ToolCallSnapshot? previousTool;
    for (final record in canonicalAgentEventRecords) {
      final decoded = decodeAcpSessionUpdate(
        _notification(
          canonicalAcpUpdate(record),
          notificationMeta: {'nativeEventId': record['nativeEventId']},
        ),
        previousTool: previousTool,
      );
      events.addAll(decoded);
      final payload = decoded.single.payload;
      if (payload is ToolStarted) previousTool = payload.tool;
      if (payload is ToolUpdated) previousTool = payload.tool;
    }

    expect(events.map((event) => event.payload), expectedCanonicalAgentEvents);
    expect(
      events.map((event) => event.nativeEventId),
      canonicalAgentEventRecords.map((record) => record['nativeEventId']),
    );
  });

  group('text and content', () {
    test('agent thought text remains distinct from answer text', () {
      final message = decodeAcpSessionUpdate(
        _notification(
          acpd.AgentMessageChunk(
            chunk: _chunk(const acpd.TextContentBlock(text: 'answer')),
          ),
        ),
      ).single;
      final thought = decodeAcpSessionUpdate(
        _notification(
          acpd.AgentThoughtChunk(
            chunk: _chunk(const acpd.TextContentBlock(text: 'reasoning')),
          ),
        ),
      ).single;

      expect(message.payload, const TextDelta('answer'));
      expect(thought.payload, const ReasoningDelta('reasoning'));
      expect(message.nativeEventId, isNull);
      expect(message.sourceCursor, isNull);
    });

    test(
      'embedded text decodes while user text stays typed and images are ignored',
      () {
        final embedded = decodeAcpSessionUpdate(
          _notification(
            acpd.AgentMessageChunk(
              chunk: _chunk(
                const acpd.EmbeddedResource(
                  resource: acpd.TextResourceContents(
                    text: 'resource text',
                    uri: 'file:///result.txt',
                  ),
                ),
              ),
            ),
          ),
        );
        final user = decodeAcpSessionUpdate(
          _notification(
            acpd.UserMessageChunk(
              chunk: _chunk(const acpd.TextContentBlock(text: 'echo')),
            ),
          ),
        );
        final image = decodeAcpSessionUpdate(
          _notification(
            acpd.AgentMessageChunk(
              chunk: _chunk(
                const acpd.ImageContent(
                  data: 'aGVsbG8=',
                  mimeType: 'image/png',
                ),
              ),
            ),
          ),
        );

        expect(embedded.single.payload, const TextDelta('resource text'));
        expect(user.single.payload, const UserTextDelta('echo'));
        expect(image, isEmpty);
      },
    );
  });

  group('tools', () {
    test('tool_call becomes a complete ToolStarted snapshot', () {
      final event = decodeAcpSessionUpdate(
        _notification(
          acpd.ToolCallUpdateSession(
            toolCall: acpd.ToolCall(
              toolCallId: 'tool-1',
              title: 'Run tests',
              kind: acpd.ToolKind.execute,
              status: acpd.ToolCallStatus.inProgress,
              rawInput: const {'command': 'dart'},
              content: const [
                acpd.ToolCallContentBlock(
                  content: acpd.TextContentBlock(text: 'started'),
                ),
              ],
            ),
          ),
        ),
      ).single;

      expect(
        event.payload,
        const ToolStarted(
          ToolCallSnapshot(
            id: 'tool-1',
            name: 'execute',
            title: 'Run tests',
            status: ToolCallStatus.running,
            inputText: '{"command":"dart"}',
            outputText: 'started',
          ),
        ),
      );
    });

    test('Qoder tool name metadata overrides the generic ACP kind', () {
      final event = decodeAcpSessionUpdate(
        _notification(
          acpd.ToolCallUpdateSession(
            toolCall: const acpd.ToolCall(
              toolCallId: 'agent-1',
              title: 'Explore repository',
              kind: acpd.ToolKind.other,
              status: acpd.ToolCallStatus.pending,
              meta: {
                'qoder': {'toolName': 'Agent'},
              },
            ),
          ),
        ),
      ).single;

      expect((event.payload as ToolStarted).tool.name, 'Agent');
    });

    test(
      'tool patch merge preserves omitted fields and clears empty content',
      () {
        const previous = ToolCallSnapshot(
          id: 'tool-1',
          name: 'execute',
          title: 'Run tests',
          status: ToolCallStatus.running,
          inputText: 'dart test',
          outputText: 'old output',
        );
        final event = decodeAcpSessionUpdate(
          _notification(
            acpd.ToolCallStatusUpdate(
              update: const acpd.ToolCallUpdate(
                toolCallId: 'tool-1',
                status: acpd.ToolCallStatus.inProgress,
                content: [],
              ),
            ),
          ),
          previousTool: previous,
        ).single;

        expect(
          event.payload,
          const ToolUpdated(
            ToolCallSnapshot(
              id: 'tool-1',
              name: 'execute',
              title: 'Run tests',
              status: ToolCallStatus.running,
              inputText: 'dart test',
              outputText: '',
            ),
          ),
        );
      },
    );

    test(
      'completed tool emits ToolCompleted and failed tool emits ToolUpdated',
      () {
        const previous = ToolCallSnapshot(
          id: 'tool-1',
          name: 'read',
          title: 'Read file',
          status: ToolCallStatus.running,
          inputText: '/tmp/file',
        );
        final completed = decodeAcpSessionUpdate(
          _notification(
            acpd.ToolCallStatusUpdate(
              update: const acpd.ToolCallUpdate(
                toolCallId: 'tool-1',
                status: acpd.ToolCallStatus.completed,
                rawOutput: 'done',
              ),
            ),
          ),
          previousTool: previous,
        ).single;
        final failed = decodeAcpSessionUpdate(
          _notification(
            acpd.ToolCallStatusUpdate(
              update: const acpd.ToolCallUpdate(
                toolCallId: 'tool-1',
                status: acpd.ToolCallStatus.failed,
                rawOutput: {'error': 'denied'},
              ),
            ),
          ),
          previousTool: previous,
        ).single;

        expect(
          completed.payload,
          const ToolCompleted(toolCallId: 'tool-1', result: 'done'),
        );
        expect(
          failed.payload,
          const ToolUpdated(
            ToolCallSnapshot(
              id: 'tool-1',
              name: 'read',
              title: 'Read file',
              status: ToolCallStatus.failed,
              inputText: '/tmp/file',
              outputText: '{"error":"denied"}',
            ),
          ),
        );
      },
    );

    test('completed tool carries merged identity changes in one event', () {
      const previous = ToolCallSnapshot(
        id: 'tool-1',
        name: 'read',
        title: 'Read file',
        status: ToolCallStatus.running,
        inputText: '/tmp/file',
        outputText: 'partial',
      );
      final decoded = decodeAcpSessionUpdate(
        _notification(
          acpd.ToolCallStatusUpdate(
            update: const acpd.ToolCallUpdate(
              toolCallId: 'tool-1',
              kind: acpd.ToolKind.execute,
              title: 'Run tests',
              status: acpd.ToolCallStatus.completed,
              rawInput: {'command': 'dart test'},
              rawOutput: 'done',
            ),
          ),
        ),
        previousTool: previous,
      );

      expect(decoded, hasLength(1));
      expect(
        decoded.single.payload,
        const ToolCompleted(
          toolCallId: 'tool-1',
          result: 'done',
          snapshot: ToolCallSnapshot(
            id: 'tool-1',
            name: 'execute',
            title: 'Run tests',
            status: ToolCallStatus.completed,
            inputText: '{"command":"dart test"}',
            outputText: 'done',
          ),
        ),
      );
    });

    test('completed tool without prior state includes its full snapshot', () {
      final decoded = decodeAcpSessionUpdate(
        _notification(
          acpd.ToolCallStatusUpdate(
            update: const acpd.ToolCallUpdate(
              toolCallId: 'tool-unknown',
              kind: acpd.ToolKind.execute,
              title: 'Run tests',
              status: acpd.ToolCallStatus.completed,
              rawInput: {'command': 'dart test'},
              rawOutput: 'done',
            ),
          ),
        ),
      );

      expect(decoded, hasLength(1));
      expect(
        decoded.single.payload,
        const ToolCompleted(
          toolCallId: 'tool-unknown',
          result: 'done',
          snapshot: ToolCallSnapshot(
            id: 'tool-unknown',
            name: 'execute',
            title: 'Run tests',
            status: ToolCallStatus.completed,
            inputText: '{"command":"dart test"}',
            outputText: 'done',
          ),
        ),
      );
    });

    test('an update without prior state still emits a complete snapshot', () {
      final event = decodeAcpSessionUpdate(
        _notification(
          acpd.ToolCallStatusUpdate(
            update: const acpd.ToolCallUpdate(
              toolCallId: 'tool-unknown',
              status: acpd.ToolCallStatus.inProgress,
            ),
          ),
        ),
      ).single;

      expect(
        event.payload,
        const ToolUpdated(
          ToolCallSnapshot(
            id: 'tool-unknown',
            name: 'other',
            status: ToolCallStatus.running,
          ),
        ),
      );
    });

    test('tool call subagent_session_info carries the child session id', () {
      final event = decodeAcpSessionUpdate(
        _notification(
          acpd.ToolCallUpdateSession(
            toolCall: const acpd.ToolCall(
              toolCallId: 'tool-1',
              title: 'Task',
              kind: acpd.ToolKind.other,
              status: acpd.ToolCallStatus.inProgress,
              meta: {
                'subagent_session_info': {'session_id': 'child-1'},
              },
            ),
          ),
        ),
      ).single;

      final tool = (event.payload as ToolStarted).tool;
      expect(tool.subagentSessionId, 'child-1');
    });

    test('tool patch keeps the child session id from the start snapshot', () {
      const previous = ToolCallSnapshot(
        id: 'tool-1',
        name: 'Task',
        status: ToolCallStatus.running,
        subagentSessionId: 'child-1',
      );
      final merged = mergeAcpToolCallUpdate(
        const acpd.ToolCallUpdate(
          toolCallId: 'tool-1',
          status: acpd.ToolCallStatus.completed,
        ),
        previous: previous,
      );

      expect(merged.subagentSessionId, 'child-1');
    });

    test('diff content is carried beside the display text', () {
      final event = decodeAcpSessionUpdate(
        _notification(
          acpd.ToolCallUpdateSession(
            toolCall: const acpd.ToolCall(
              toolCallId: 'edit-1',
              title: 'Edit a.txt',
              kind: acpd.ToolKind.edit,
              status: acpd.ToolCallStatus.completed,
              content: [
                acpd.ToolCallDiff(
                  path: '/w/a.txt',
                  oldText: 'one\ntwo',
                  newText: 'one\nTWO',
                ),
              ],
            ),
          ),
        ),
      ).single;

      final tool = (event.payload as ToolStarted).tool;
      expect(tool.diffs, const [
        ToolDiffSnapshot(
          path: '/w/a.txt',
          oldText: 'one\ntwo',
          newText: 'one\nTWO',
        ),
      ]);
    });

    test('a status-only patch keeps the previous diffs', () {
      const previous = ToolCallSnapshot(
        id: 'edit-1',
        name: 'edit',
        status: ToolCallStatus.running,
        diffs: [ToolDiffSnapshot(path: '/w/a.txt', newText: 'x')],
      );

      final merged = mergeAcpToolCallUpdate(
        const acpd.ToolCallUpdate(
          toolCallId: 'edit-1',
          status: acpd.ToolCallStatus.completed,
        ),
        previous: previous,
      );

      expect(merged.diffs, previous.diffs);
    });
  });

  group('usage and identity', () {
    test('usage maps known values and leaves token breakdown unknown', () {
      final event = decodeAcpSessionUpdate(
        _notification(
          acpd.UsageSessionUpdate(
            used: 120,
            size: 8000,
            cost: const acpd.Cost(amount: 1.25, currency: 'USD'),
          ),
        ),
      ).single;
      final empty = decodeAcpSessionUpdate(
        _notification(acpd.UsageSessionUpdate()),
      ).single;

      expect(event.payload, isA<UsageUpdated>());
      final usage = (event.payload as UsageUpdated).usage;
      expect(usage.totalTokens, 120);
      expect(usage.contextWindowTokens, 8000);
      expect(usage.cost, 1.25);
      expect(usage.currency, 'USD');
      expect(usage.inputTokens, isNull);
      expect(usage.outputTokens, isNull);
      expect(usage.cacheReadTokens, isNull);
      expect(usage.cacheWriteTokens, isNull);
      expect((empty.payload as UsageUpdated).usage.totalTokens, isNull);
      expect((empty.payload as UsageUpdated).usage.cost, isNull);
      expect((empty.payload as UsageUpdated).usage.currency, isNull);
    });

    test('native update id is both nativeEventId and ACP source cursor', () {
      final notification = _notification(
        acpd.AgentMessageChunk(
          chunk: _chunk(const acpd.TextContentBlock(text: 'same')),
        ),
        notificationMeta: const {'nativeEventId': 'native-1'},
      );
      final first = decodeAcpSessionUpdate(notification).single;
      final repeated = decodeAcpSessionUpdate(notification).single;

      expect(first.nativeEventId, 'native-1');
      expect(
        first.sourceCursor,
        const EventCursor(source: EventSource.acp, value: 'native-1'),
      );
      expect(repeated, first);
    });

    test(
      'update metadata id is supported and explicit id takes precedence',
      () {
        final notification = _notification(
          acpd.AgentMessageChunk(
            chunk: _chunk(
              const acpd.TextContentBlock(text: 'meta'),
              meta: const {'eventId': 'update-1'},
            ),
          ),
          notificationMeta: const {'id': 'notification-1'},
        );

        expect(
          decodeAcpSessionUpdate(notification).single.nativeEventId,
          'notification-1',
        );
        expect(
          decodeAcpSessionUpdate(
            notification,
            nativeEventId: 'explicit-1',
          ).single.nativeEventId,
          'explicit-1',
        );
      },
    );
  });

  test('plan, commands, config, mode and session info remain typed', () {
    final plan = decodeAcpSessionUpdate(
      _notification(
        acpd.PlanUpdate(
          plan: acpd.Plan(
            entries: const [
              acpd.PlanEntry(
                content: 'Ship',
                priority: acpd.PlanEntryPriority.high,
                status: acpd.PlanEntryStatus.completed,
              ),
            ],
          ),
        ),
      ),
    ).single.payload;
    expect(
      plan,
      PlanUpdated(const [
        PlanEntrySnapshot(
          content: 'Ship',
          priority: PlanEntryPriority.high,
          status: PlanEntryStatus.completed,
        ),
      ]),
    );

    final commands = decodeAcpSessionUpdate(
      _notification(
        acpd.AvailableCommandsSessionUpdate(
          update: acpd.AvailableCommandsUpdate(
            availableCommands: const [
              acpd.AvailableCommand(
                name: 'plan',
                description: '',
                input: acpd.UnstructuredCommandInput(hint: 'goal'),
              ),
            ],
          ),
        ),
      ),
    ).single.payload;
    expect(
      commands,
      AvailableCommandsUpdated(const [
        AvailableCommandSnapshot(
          name: 'plan',
          description: '',
          inputHint: 'goal',
        ),
      ]),
    );

    final config = decodeAcpSessionUpdate(
      _notification(
        acpd.ConfigOptionSessionUpdate(
          configOptions: const [
            acpd.SessionConfigSelectOptionValue(
              id: 'model',
              name: 'Model',
              currentValue: 'sonnet',
              options: acpd.SessionConfigUngroupedOptions([
                acpd.SessionConfigSelectOption(
                  value: 'sonnet',
                  name: 'Sonnet',
                  description: 'Vision',
                  meta: const {'credits': 'x0.29 credits'},
                ),
              ]),
              category: acpd.SessionConfigOptionCategory.model,
            ),
          ],
        ),
      ),
    ).single.payload;
    expect(
      config,
      ConfigOptionsUpdated(const [
        ConfigOptionSnapshot(
          id: 'model',
          name: 'Model',
          type: 'select',
          currentValue: 'sonnet',
          options: [
            ConfigChoiceSnapshot(
              value: 'sonnet',
              name: 'Sonnet',
              description: 'Vision',
              credits: 'x0.29 credits',
            ),
          ],
          category: 'model',
        ),
      ]),
    );
    expect(
      decodeAcpSessionUpdate(
        _notification(acpd.CurrentModeSessionUpdate(currentModeId: 'code')),
      ).single.payload,
      const CurrentModeUpdated('code'),
    );
    expect(
      decodeAcpSessionUpdate(
        _notification(acpd.SessionInfoSessionUpdate(title: 'Title')),
      ).single.payload,
      const SessionInfoUpdated(title: 'Title'),
    );
  });

}

acpd.SessionUpdateNotification _notification(
  acpd.SessionUpdate update, {
  Map<String, Object?> notificationMeta = const {},
}) => acpd.SessionUpdateNotification(
  sessionId: 'session-1',
  update: update,
  meta: notificationMeta,
);

acpd.ContentChunk _chunk(
  acpd.ContentBlock content, {
  Map<String, Object?> meta = const {},
}) => acpd.ContentChunk(content: content, meta: meta);
