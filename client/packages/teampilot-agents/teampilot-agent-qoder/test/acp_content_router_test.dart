import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_qoder/teampilot_agent_qoder.dart';

import 'support/in_memory_filesystem.dart';

const _toolDir = '/runtime/qoder';
const _sessionId = 'parent-session';
const _parentTurn = 'parent-turn';
const _childTurn = 'child-turn';
const _agentTool = 'call-agent';
const _childTool = 'call-child-bash';
const _agentId = 'aExplore-123';

void main() {
  late InMemoryFilesystem fs;
  late QoderAcpContentRouter router;
  late String recordingPath;
  late String parentPath;
  late String subagentsDir;

  setUp(() async {
    fs = InMemoryFilesystem();
    recordingPath =
        '$_toolDir/logs/sessions/-repo/$_sessionId/segments/run/events.jsonl';
    parentPath = '$_toolDir/projects/-repo/$_sessionId.jsonl';
    subagentsDir = '$_toolDir/projects/-repo/$_sessionId/subagents';
    await fs.writeString(recordingPath, '');
    await fs.writeString(parentPath, '');
    router = QoderAcpContentRouter(
      fs: fs,
      sessionToolDir: _toolDir,
      sessionId: _sessionId,
      workingDirectory: '/repo',
    );
  });

  Future<void> appendRecording(List<Map<String, Object?>> events) async {
    await fs.appendString(
      recordingPath,
      '${events.map(jsonEncode).join('\n')}\n',
    );
  }

  Future<void> appendParentText(String id, String text) async {
    await fs.appendString(
      parentPath,
      '${jsonEncode({
        'type': 'assistant',
        'uuid': id,
        'message': {
          'id': id,
          'role': 'assistant',
          'content': [
            {'type': 'text', 'text': text},
          ],
        },
      })}\n',
    );
  }

  Future<void> writeAgentMetadata({String status = 'running'}) async {
    await fs.writeString(
      '$subagentsDir/agent-$_agentId.meta.json',
      jsonEncode({
        'agentType': 'Explore',
        'toolUseId': _agentTool,
        'description': 'Inspect repository',
      }),
    );
    await fs.writeString(
      '$subagentsDir/task-task-1.json',
      jsonEncode({
        'agentId': _agentId,
        'parentToolUseId': _agentTool,
        'status': status,
      }),
    );
  }

  Map<String, Object?> turnStarted(String id, {required bool subagent}) => {
    'type': 'turn.started',
    'turn_id': id,
    'data': {'is_subagent': subagent},
  };

  Map<String, Object?> toolRequested(
    String turn,
    String toolId,
    String name, {
    bool background = false,
  }) => {
    'type': 'tool.requested',
    'turn_id': turn,
    'tool_call_id': toolId,
    'data': {
      'tool_name': name,
      'args': {'run_in_background': background},
    },
  };

  ToolCallSnapshot tool(String id, String name, {ToolCallStatus? status}) =>
      ToolCallSnapshot(
        id: id,
        name: name,
        status: status ?? ToolCallStatus.running,
        inputText: jsonEncode({
          'run_in_background': false,
          'description': 'Inspect repository',
        }),
      );

  test(
    'foreground child text and tools never enter the parent stream',
    () async {
      await appendRecording([
        turnStarted(_parentTurn, subagent: false),
        toolRequested(_parentTurn, _agentTool, 'Agent'),
        turnStarted(_childTurn, subagent: true),
        {
          'type': 'loop.iteration.started',
          'turn_id': _childTurn,
          'data': const {},
        },
        toolRequested(_childTurn, _childTool, 'Bash'),
        {
          'type': 'tool.read.diagnostic',
          'turn_id': _childTurn,
          'tool_call_id': _childTool,
          'data': {'agent_id': _agentId},
        },
      ]);
      await router.start();
      await writeAgentMetadata();

      final parentText = await router.route(const TextDelta('Parent before'));
      expect(parentText, [const TextDelta('Parent before')]);

      final agentStart = await router.route(
        ToolStarted(tool(_agentTool, 'Agent')),
      );
      expect(agentStart.first, isA<ToolStarted>());
      final spawn = agentStart.whereType<ClientNotification>().single;
      expect(spawn.params['subagentSessionId'], _agentId);
      expect(spawn.params['parentToolCallId'], _agentTool);
      expect(spawn.params['sessionUpdate'], 'subagent_spawned');

      expect(
        await router.route(const ReasoningDelta('Child private reasoning')),
        isEmpty,
      );
      expect(await router.route(const TextDelta('Child answer')), isEmpty);
      expect(
        await router.route(ToolStarted(tool(_childTool, 'Bash'))),
        isEmpty,
      );
      expect(
        await router.route(
          const ToolCompleted(toolCallId: _childTool, result: 'child result'),
        ),
        isEmpty,
      );

      await appendRecording([
        {
          'type': 'loop.iteration.finished',
          'turn_id': _childTurn,
          'data': const {},
        },
        {'type': 'turn.finished', 'turn_id': _childTurn, 'data': const {}},
        toolRequested(_parentTurn, _agentTool, 'Agent'),
      ]);
      await writeAgentMetadata(status: 'completed');

      final agentDone = await router.route(
        ToolCompleted(toolCallId: _agentTool, result: 'child result'),
      );
      expect(agentDone.first, isA<ToolCompleted>());
      expect(
        agentDone
            .whereType<ClientNotification>()
            .single
            .params['sessionUpdate'],
        'subagent_state_update',
      );
      expect(await router.route(const TextDelta('Parent after')), [
        const TextDelta('Parent after'),
      ]);
    },
  );

  test(
    'parallel foreground output is held and reconciled from parent JSONL',
    () async {
      const secondAgentTool = 'call-agent-2';
      const secondAgentId = 'aPlan-456';
      await appendRecording([
        turnStarted(_parentTurn, subagent: false),
        toolRequested(_parentTurn, _agentTool, 'Agent'),
        toolRequested(_parentTurn, secondAgentTool, 'Agent'),
      ]);
      await writeAgentMetadata();
      await fs.writeString(
        '$subagentsDir/agent-$secondAgentId.meta.json',
        jsonEncode({
          'agentType': 'Plan',
          'toolUseId': secondAgentTool,
          'description': 'Plan work',
        }),
      );
      await router.start();

      await router.route(ToolStarted(tool(_agentTool, 'Agent')));
      await router.route(ToolStarted(tool(secondAgentTool, 'Agent')));
      expect(await router.route(const TextDelta('Child one')), isEmpty);
      expect(await router.route(const TextDelta('Parent overlap')), isEmpty);
      expect(await router.route(const TextDelta('Child two')), isEmpty);
      expect(await router.route(const TextDelta('Parent tail')), isEmpty);

      await appendParentText('message-1', 'Parent overlap');
      await appendParentText('message-2', 'Parent tail');
      final completed = await router.route(
        const TurnCompleted(deliveryId: 'delivery', stopReason: 'end_turn'),
      );

      expect(completed.whereType<TextDelta>().map((event) => event.text), [
        'Parent overlap',
        'Parent tail',
      ]);
      expect(
        completed.whereType<TextDelta>().any(
          (event) => event.text.startsWith('Child'),
        ),
        isFalse,
      );
      expect(completed.last, isA<TurnCompleted>());
    },
  );

  test('background child generation buffers only the overlap window', () async {
    await appendRecording([
      turnStarted(_parentTurn, subagent: false),
      toolRequested(_parentTurn, _agentTool, 'Agent', background: true),
      turnStarted(_childTurn, subagent: true),
      {
        'type': 'loop.iteration.started',
        'turn_id': _childTurn,
        'data': const {},
      },
    ]);
    await writeAgentMetadata();
    await router.start();

    final started = await router.route(
      ToolStarted(
        ToolCallSnapshot(
          id: _agentTool,
          name: 'Agent',
          status: ToolCallStatus.running,
          inputText: jsonEncode({'run_in_background': true}),
        ),
      ),
    );
    expect(started.first, isA<ToolStarted>());
    expect(await router.route(const TextDelta('Child background')), isEmpty);
    expect(await router.route(const TextDelta('Parent during child')), isEmpty);
    await appendParentText('message-1', 'Parent during child');

    await appendRecording([
      {
        'type': 'loop.iteration.finished',
        'turn_id': _childTurn,
        'data': const {},
      },
    ]);
    final after = await router.route(const TextDelta('Parent after child'));
    expect(after, [
      const TextDelta('Parent during child'),
      const TextDelta('Parent after child'),
    ]);
  });

  test(
    'one background child finishing does not release a parallel sibling',
    () async {
      await appendRecording([
        turnStarted(_parentTurn, subagent: false),
        toolRequested(_parentTurn, _agentTool, 'Agent', background: true),
        turnStarted(_childTurn, subagent: true),
        {
          'type': 'loop.iteration.started',
          'turn_id': _childTurn,
          'loop_id': 'child-loop-1',
          'data': const {},
        },
        {
          'type': 'loop.iteration.started',
          'turn_id': _childTurn,
          'loop_id': 'child-loop-2',
          'data': const {},
        },
      ]);
      await writeAgentMetadata();
      await router.start();
      await router.route(
        ToolStarted(
          ToolCallSnapshot(
            id: _agentTool,
            name: 'Agent',
            status: ToolCallStatus.running,
            inputText: jsonEncode({'run_in_background': true}),
          ),
        ),
      );

      expect(await router.route(const TextDelta('overlap one')), isEmpty);
      await appendRecording([
        {
          'type': 'loop.iteration.finished',
          'turn_id': _childTurn,
          'loop_id': 'child-loop-1',
          'data': const {},
        },
        {'type': 'turn.finished', 'turn_id': _childTurn, 'data': const {}},
      ]);
      expect(await router.route(const TextDelta('overlap two')), isEmpty);

      await appendParentText('message-1', 'overlap one');
      await appendParentText('message-2', 'overlap two');
      await appendRecording([
        {
          'type': 'loop.iteration.finished',
          'turn_id': _childTurn,
          'loop_id': 'child-loop-2',
          'data': const {},
        },
      ]);
      expect(await router.route(const TextDelta('parent after')), [
        const TextDelta('overlap one'),
        const TextDelta('overlap two'),
        const TextDelta('parent after'),
      ]);
    },
  );

  test(
    'historical parent text cannot satisfy current overlap matching',
    () async {
      await appendParentText('old-message', 'OK');
      await appendRecording([
        turnStarted(_parentTurn, subagent: false),
        toolRequested(_parentTurn, _agentTool, 'Agent'),
        toolRequested(_parentTurn, 'call-agent-2', 'Agent'),
      ]);
      await router.start();
      await router.route(ToolStarted(tool(_agentTool, 'Agent')));
      await router.route(ToolStarted(tool('call-agent-2', 'Agent')));
      expect(await router.route(const TextDelta('OK')), isEmpty);

      final completed = await router.route(
        const TurnCompleted(deliveryId: 'delivery', stopReason: 'end_turn'),
      );
      expect(completed.whereType<TextDelta>(), isEmpty);
    },
  );

  test(
    'start baselines existing child lifecycle without replaying it',
    () async {
      await appendRecording([
        turnStarted(_parentTurn, subagent: false),
        toolRequested(_parentTurn, _agentTool, 'Agent'),
      ]);
      await writeAgentMetadata(status: 'completed');
      await router.start();

      final routed = await router.route(
        ToolStarted(tool('parent-bash', 'Bash')),
      );
      expect(routed.first, isA<ToolStarted>());
      expect(routed.whereType<ClientNotification>(), isEmpty);
    },
  );

  test('tool routing waits briefly for delayed recording ownership', () async {
    await appendRecording([turnStarted(_parentTurn, subagent: false)]);
    await router.start();

    final routed = router.route(ToolStarted(tool(_childTool, 'Bash')));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await appendRecording([
      turnStarted(_childTurn, subagent: true),
      toolRequested(_childTurn, _childTool, 'Bash'),
      {
        'type': 'tool.read.diagnostic',
        'turn_id': _childTurn,
        'tool_call_id': _childTool,
        'data': {'agent_id': _agentId},
      },
    ]);

    expect(await routed, isEmpty);
  });

  test(
    'missing recording metadata leaves ordinary parent text streaming',
    () async {
      await router.start();
      expect(await router.route(const TextDelta('plain parent')), [
        const TextDelta('plain parent'),
      ]);
    },
  );
}
