import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/chat/team_bus/agent_node.dart';
import 'package:teampilot/services/chat/team_bus/teammate_roster_profile.dart';
import 'package:teampilot/services/chat/team_bus/mcp/jsonrpc.dart';
import 'package:teampilot/services/chat/team_bus/mcp/teammate_bus_mcp_handler.dart';
import 'package:teampilot/services/chat/team_bus/persistence/in_memory_bus_message_log.dart';
import 'package:teampilot/services/chat/team_bus/tasks/task_queue.dart';
import 'package:teampilot/services/chat/team_bus/tasks/team_task.dart';
import 'package:teampilot/services/chat/team_bus/team_bus.dart';
import 'package:teampilot/services/chat/team_bus/team_message.dart';

import '../support/fake_member_launcher.dart';

TeammateBusMcpHandler _handler() =>
    TeammateBusMcpHandler(bus: TeamBus(launcher: FakeMemberLauncher()));

void main() {
  test(
    'initialize advertises tools capability and fixed protocol version',
    () async {
      final res = await _handler().handle(
        'leader',
        const JsonRpcRequest(id: 0, method: 'initialize'),
      );
      expect(res!.result!['protocolVersion'], '2025-06-18');
      expect(res.result!['capabilities'], {'tools': <String, Object?>{}});
      expect((res.result!['serverInfo'] as Map)['name'], isNotEmpty);
    },
  );

  test('initialize echoes a supported client protocol version', () async {
    final res = await _handler().handle(
      'leader',
      const JsonRpcRequest(
        id: 0,
        method: 'initialize',
        params: {'protocolVersion': '2025-11-25'},
      ),
    );
    expect(res!.result!['protocolVersion'], '2025-11-25');
  });

  test(
    'initialize falls back to the server version when unsupported',
    () async {
      final res = await _handler().handle(
        'leader',
        const JsonRpcRequest(
          id: 0,
          method: 'initialize',
          params: {'protocolVersion': '1999-01-01'},
        ),
      );
      expect(res!.result!['protocolVersion'], '2025-06-18');
    },
  );

  test('notifications/initialized returns null (202, no body)', () async {
    final res = await _handler().handle(
      'leader',
      const JsonRpcRequest(method: 'notifications/initialized'),
    );
    expect(res, isNull);
  });

  test('tools/list returns teammate-bus tools', () async {
    final res = await _handler().handle(
      'leader',
      const JsonRpcRequest(id: 1, method: 'tools/list'),
    );
    final names = [
      for (final t in res!.result!['tools'] as List) (t as Map)['name'],
    ];
    expect(names, [
      'list_teammates',
      'send_message',
      'read_messages',
      'wait_for_message',
    ]);
  });

  test('tools/list in read mode omits wait_for_message', () async {
    final handler = TeammateBusMcpHandler(
      bus: TeamBus(launcher: FakeMemberLauncher()),
      memberLoopMode: MemberLoopMode.read,
    );
    final res = await handler.handle(
      'leader',
      const JsonRpcRequest(id: 1, method: 'tools/list'),
    );
    final names = [
      for (final t in res!.result!['tools'] as List) (t as Map)['name'],
    ];
    expect(names, ['list_teammates', 'send_message', 'read_messages']);
  });

  test('read mode rejects a direct wait_for_message call', () async {
    final handler = TeammateBusMcpHandler(
      bus: TeamBus(launcher: FakeMemberLauncher()),
      memberLoopMode: MemberLoopMode.read,
    );
    final res = await handler.handle(
      'leader',
      const JsonRpcRequest(
        id: 2,
        method: 'tools/call',
        params: {'name': 'wait_for_message', 'arguments': {}},
      ),
    );
    expect(res!.error, isNotNull);
    expect(res.error, contains('Unknown tool'));
  });

  test('read mode always allows stop even when forceWait is on', () {
    final handler = TeammateBusMcpHandler(
      bus: TeamBus(launcher: FakeMemberLauncher()),
      memberLoopMode: MemberLoopMode.read,
      forceWaitBeforeStop: true,
    );
    expect(handler.idleStopDecision('developer'), '{}');
    expect(handler.isPushDelivery('developer'), isTrue);
  });

  test('list_teammates returns roster with state and unread counts', () async {
    final bus = TeamBus(launcher: FakeMemberLauncher());
    final leader = AgentNode.test(
      memberId: 'team-lead',
      displayName: 'Team Lead',
      cli: 'claude',
      isTeamLead: true,
      lifecycle: MemberLifecycle.running,
      activity: MemberActivity.active,
    );
    final worker = AgentNode.test(
      memberId: 'developer',
      displayName: 'Developer',
      cli: 'opencode',
      lifecycle: MemberLifecycle.declared,
    );
    bus
      ..declareMember(leader)
      ..declareMember(worker);
    worker.inbox.deliver(
      TeamMessage(id: '1', from: 'team-lead', to: 'developer', content: 'hi'),
    );
    final handler = TeammateBusMcpHandler(bus: bus);

    final res = await handler.handle(
      'team-lead',
      const JsonRpcRequest(
        id: 8,
        method: 'tools/call',
        params: {'name': 'list_teammates', 'arguments': {}},
      ),
    );

    final text = (res!.result!['content'] as List).first['text'] as String;
    final json = jsonDecode(text) as Map<String, Object?>;
    expect(json['caller'], 'team-lead');
    final members = json['members'] as List;
    expect(members, hasLength(2));
    final byId = {
      for (final m in members) (m as Map)['member_id'] as String: m,
    };
    expect(byId['team-lead']!['self'], isTrue);
    expect(byId['team-lead']!['display_name'], 'Team Lead');
    expect(byId['team-lead']!['cli'], 'claude');
    expect(byId['developer']!['display_name'], 'Developer');
    expect(byId['team-lead']!['status'], 'busy');
    expect(byId['developer']!['status'], 'idle');
    expect(byId['developer']!['unread'], 1);
  });

  test('send_message resolves agentId and reports resolution', () async {
    final bus = TeamBus(launcher: FakeMemberLauncher())
      ..installSessionContext(
        const TeamSessionContext(
          cliTeamName: 'testmixed-23',
          teamId: 'testmixed',
          teamName: 'TestMixed',
        ),
      );
    final developer = AgentNode(
      profile: TeammateRosterProfile.fromMember(
        member: const TeamMemberConfig(id: 'developer', name: 'Dev'),
        team: const TeamProfile(id: 'testmixed', name: 'TestMixed'),
        cliTeamName: 'testmixed-23',
        cwd: '/tmp',
      ),
      lifecycle: MemberLifecycle.running,
      activity: MemberActivity.active,
    );
    bus.declareMember(developer);
    final handler = TeammateBusMcpHandler(bus: bus);

    final res = await handler.handle(
      'team-lead',
      const JsonRpcRequest(
        id: 10,
        method: 'tools/call',
        params: {
          'name': 'send_message',
          'arguments': {'to': 'developer@testmixed-23', 'content': 'hello'},
        },
      ),
    );

    expect(developer.inbox.isEmpty, isFalse);
    expect(res!.result!['isError'], isFalse);
    final text = (res.result!['content'] as List).first['text'] as String;
    expect(text, contains('sent to developer'));
  });

  test('send_message returns tool error for unknown recipient', () async {
    final bus = TeamBus(launcher: FakeMemberLauncher());
    bus.declareMember(
      AgentNode.test(
        memberId: 'team-lead',
        lifecycle: MemberLifecycle.running,
        activity: MemberActivity.active,
      ),
    );
    final handler = TeammateBusMcpHandler(bus: bus);

    final res = await handler.handle(
      'team-lead',
      const JsonRpcRequest(
        id: 11,
        method: 'tools/call',
        params: {
          'name': 'send_message',
          'arguments': {'to': 'ghost', 'content': 'hi'},
        },
      ),
    );

    expect(res!.result!['isError'], isTrue);
    final text = (res.result!['content'] as List).first['text'] as String;
    expect(text, contains('unknown-member'));
    expect(text, contains('team-lead'));
  });

  test('send_message routes to the target member mailbox', () async {
    final bus = TeamBus(launcher: FakeMemberLauncher());
    final target = AgentNode.test(
      memberId: 'worker',
      lifecycle: MemberLifecycle.running,
      activity: MemberActivity.active,
    );
    bus.declareMember(target);
    final handler = TeammateBusMcpHandler(bus: bus);

    final res = await handler.handle(
      'leader',
      const JsonRpcRequest(
        id: 2,
        method: 'tools/call',
        params: {
          'name': 'send_message',
          'arguments': {'to': 'worker', 'content': 'do X'},
        },
      ),
    );

    expect(target.inbox.isEmpty, isFalse);
    expect((res!.result!['content'] as List).first, {
      'type': 'text',
      'text': 'sent',
    });
  });

  test('read_messages browses without consuming by default', () async {
    final bus = TeamBus(
      launcher: FakeMemberLauncher(),
      messageLog: InMemoryBusMessageLog(),
    );
    final leader = AgentNode.test(
      memberId: 'leader',
      lifecycle: MemberLifecycle.running,
      activity: MemberActivity.active,
    );
    bus.declareMember(leader);
    // Single source: deliver once; the inbox owns memory + log.
    leader.inbox.deliver(
      const TeamMessage(id: '1', from: 'w', to: 'leader', content: 'hi'),
    );
    final handler = TeammateBusMcpHandler(bus: bus);

    // No mark_read in the call → default browse, must NOT consume.
    await handler.handle(
      'leader',
      const JsonRpcRequest(
        id: 3,
        method: 'tools/call',
        params: {'name': 'read_messages', 'arguments': <String, Object?>{}},
      ),
    );
    expect(
      leader.inbox.unreadCount,
      1,
      reason: 'browse must not drain hot queue',
    );
    expect(await bus.unreadCountFor('leader'), 1);

    // Explicit mark_read=true consumes the page.
    await handler.handle(
      'leader',
      const JsonRpcRequest(
        id: 4,
        method: 'tools/call',
        params: {
          'name': 'read_messages',
          'arguments': {'mark_read': true},
        },
      ),
    );
    expect(leader.inbox.unreadCount, 0);
    expect(await bus.unreadCountFor('leader'), 0);
  });

  test('read_messages exposes mark_read in its input schema', () async {
    final res = await _handler().handle(
      'leader',
      const JsonRpcRequest(id: 9, method: 'tools/list'),
    );
    final tools = res!.result!['tools'] as List;
    final readTool =
        tools.firstWhere((t) => (t as Map)['name'] == 'read_messages') as Map;
    final props =
        (readTool['inputSchema'] as Map)['properties'] as Map<String, Object?>;
    expect(props.containsKey('mark_read'), isTrue);
  });

  test(
    'send_message with to=* broadcasts and materializes declared teammates',
    () async {
      final launcher = FakeMemberLauncher();
      final bus = TeamBus(launcher: launcher);
      final leader = AgentNode.test(
        memberId: 'team-lead',
        lifecycle: MemberLifecycle.running,
        activity: MemberActivity.active,
      );
      final worker = AgentNode.test(
        memberId: 'developer',
        lifecycle: MemberLifecycle.running,
        activity: MemberActivity.active,
      );
      final declared = AgentNode.test(
        memberId: 'reviewer',
        lifecycle: MemberLifecycle.declared,
      );
      bus
        ..declareMember(leader)
        ..declareMember(worker)
        ..declareMember(declared);
      final handler = TeammateBusMcpHandler(bus: bus);

      await handler.handle(
        'team-lead',
        const JsonRpcRequest(
          id: 7,
          method: 'tools/call',
          params: {
            'name': 'send_message',
            'arguments': {'to': '*', 'content': 'all hands'},
          },
        ),
      );

      expect(leader.inbox.isEmpty, isTrue); // sender skipped
      expect(worker.inbox.isEmpty, isFalse);
      expect(declared.lifecycle, MemberLifecycle.running);
      expect(launcher.materialized.single.memberId, 'reviewer');
      expect(declared.inbox.isEmpty, isFalse);
      final batch = await worker.inbox.waitAndTake(
        timeout: const Duration(seconds: 1),
      );
      expect(batch.single.content, 'all hands');
      expect(batch.single.from, 'team-lead');
    },
  );

  test('wait_for_message blocks indefinitely without timeout_ms', () {
    fakeAsync((async) {
      final bus = TeamBus(launcher: FakeMemberLauncher());
      bus.declareMember(
        AgentNode.test(
          memberId: 'leader',
          lifecycle: MemberLifecycle.running,
          activity: MemberActivity.active,
        ),
      );
      final handler = TeammateBusMcpHandler(bus: bus);
      JsonRpcResponse? res;
      handler
          .handle(
            'leader',
            const JsonRpcRequest(
              id: 6,
              method: 'tools/call',
              params: {'name': 'wait_for_message', 'arguments': {}},
            ),
          )
          .then((r) => res = r);
      async.elapse(const Duration(hours: 1));
      expect(res, isNull); // still blocked
    });
  });

  test('wait_for_message returns a batch when a message is delivered', () {
    fakeAsync((async) {
      final bus = TeamBus(launcher: FakeMemberLauncher());
      final leader = AgentNode.test(
        memberId: 'leader',
        lifecycle: MemberLifecycle.running,
        activity: MemberActivity.active,
      );
      bus.declareMember(leader);
      final handler = TeammateBusMcpHandler(bus: bus);

      JsonRpcResponse? res;
      handler
          .handle(
            'leader',
            const JsonRpcRequest(
              id: 5,
              method: 'tools/call',
              params: {'name': 'wait_for_message', 'arguments': {}},
            ),
          )
          .then((r) => res = r);
      async.flushMicrotasks();
      expect(res, isNull); // blocked (no timeout)

      leader.inbox.deliver(
        TeamMessage(id: '1', from: 'w', to: 'leader', content: 'reply'),
      );
      async.elapse(const Duration(milliseconds: 50));
      final text = (res!.result!['content'] as List).first as Map;
      final json = jsonDecode(text['text'] as String) as Map<String, Object?>;
      final messages = json['messages'] as List;
      expect(messages, hasLength(1));
      expect((messages.single as Map)['from'], 'w');
      expect((messages.single as Map)['content'], 'reply');
      expect((messages.single as Map)['kind'], 'message');
    });
  });

  test('config entry points at endpoint with X-Member header', () {
    final entry = teammateBusMcpServerConfig(
      endpoint: Uri.parse('http://127.0.0.1:54321/mcp'),
      memberId: 'worker-1',
      sessionId: 'sess-1',
    );
    expect(entry['type'], 'http');
    expect(entry['url'], 'http://127.0.0.1:54321/mcp');
    expect((entry['headers'] as Map)['X-Member'], 'worker-1');
    expect((entry['headers'] as Map)['X-Session'], 'sess-1');
  });

  test(
    'tools/list with a task queue adds queue tools incl claim_task',
    () async {
      final bus = TeamBus(
        launcher: FakeMemberLauncher(),
        taskQueue: TaskQueue(),
      );
      final res = await TeammateBusMcpHandler(
        bus: bus,
      ).handle('developer', const JsonRpcRequest(id: 1, method: 'tools/list'));
      final names = [
        for (final t in res!.result!['tools'] as List) (t as Map)['name'],
      ];
      expect(
        names,
        containsAll(['add_tasks', 'update_task', 'list_tasks', 'claim_task']),
      );
    },
  );

  test('add_tasks parses capabilities and preferred assignee', () async {
    final bus = TeamBus(launcher: FakeMemberLauncher(), taskQueue: TaskQueue());
    final handler = TeammateBusMcpHandler(bus: bus);
    final res = await handler.handle(
      'lead',
      const JsonRpcRequest(
        id: 30,
        method: 'tools/call',
        params: {
          'name': 'add_tasks',
          'arguments': {
            'tasks': [
              {
                'title': 'api',
                'brief': 'build it',
                'required_capabilities': ['backend'],
                'preferred_capabilities': ['rust'],
                'preferred_assignee': 'dev2',
              },
            ],
          },
        },
      ),
    );
    expect(res!.result!['isError'] as bool, isFalse);
    final task = bus.listTasks().single;
    expect(task.requiredCapabilities, {'backend'});
    expect(task.preferredCapabilities, {'rust'});
    expect(task.preferredAssignee, 'dev2');
  });

  test(
    'claim_task lets an eligible worker self-pick; rejects ineligible',
    () async {
      final bus = TeamBus(
        launcher: FakeMemberLauncher(),
        taskQueue: TaskQueue(),
      );
      bus.declareMember(
        AgentNode.test(
          memberId: 'be',
          lifecycle: MemberLifecycle.running,
          activity: MemberActivity.active,
          capabilities: {'backend'},
        ),
      );
      bus.declareMember(
        AgentNode.test(
          memberId: 'fe',
          lifecycle: MemberLifecycle.running,
          activity: MemberActivity.active,
          capabilities: {'frontend'},
        ),
      );
      final handler = TeammateBusMcpHandler(bus: bus);
      final id = bus
          .addTasks('lead', [
            const TeamTaskDraft(
              title: 'api',
              brief: 'b',
              requiredCapabilities: {'backend'},
            ),
          ])
          .single
          .id;

      final bad = await handler.handle(
        'fe',
        JsonRpcRequest(
          id: 31,
          method: 'tools/call',
          params: {
            'name': 'claim_task',
            'arguments': {'task_id': id},
          },
        ),
      );
      expect(
        ((bad!.result!['content'] as List).first as Map)['text'] as String,
        contains('not eligible'),
      );

      final ok = await handler.handle(
        'be',
        JsonRpcRequest(
          id: 32,
          method: 'tools/call',
          params: {
            'name': 'claim_task',
            'arguments': {'task_id': id},
          },
        ),
      );
      expect(ok!.result!['isError'] as bool, isFalse);
      expect(bus.listTasks(status: TaskStatus.claimed).single.assignee, 'be');
    },
  );

  test('wait_for_message hands a worker a queued task (auto-claimed)', () {
    fakeAsync((async) {
      final bus = TeamBus(
        launcher: FakeMemberLauncher(),
        taskQueue: TaskQueue(),
      );
      bus.declareMember(
        AgentNode.test(
          memberId: 'developer',
          lifecycle: MemberLifecycle.running,
          activity: MemberActivity.active,
        ),
      );
      final handler = TeammateBusMcpHandler(bus: bus);

      JsonRpcResponse? res;
      handler
          .handle(
            'developer',
            const JsonRpcRequest(
              id: 5,
              method: 'tools/call',
              params: {'name': 'wait_for_message', 'arguments': {}},
            ),
          )
          .then((r) => res = r);
      async.flushMicrotasks();
      expect(res, isNull); // parked: nothing to do

      bus.addTasks('lead', [
        const TeamTaskDraft(title: 'ship it', brief: 'do X'),
      ]);
      async.flushMicrotasks();

      final text = (res!.result!['content'] as List).first as Map;
      final json = jsonDecode(text['text'] as String) as Map<String, Object?>;
      expect(json['title'], 'ship it');
      expect(json.containsKey('messages'), isFalse);
      expect(text['text'], isNot(contains('ASSIGNED TASK')));
      // auto-claimed for the asking worker
      expect(
        bus.listTasks(status: TaskStatus.claimed).single.assignee,
        'developer',
      );
    });
  });

  test('wait_for_message resets idle stop fuse', () async {
    final bus = TeamBus(launcher: FakeMemberLauncher());
    bus.declareMember(
      AgentNode.test(
        memberId: 'leader',
        lifecycle: MemberLifecycle.running,
        activity: MemberActivity.active,
      ),
    );
    final handler = TeammateBusMcpHandler(bus: bus);

    for (var i = 0; i < TeammateBusMcpHandler.maxConsecutiveIdleStops; i++) {
      expect(
        jsonDecode(handler.idleStopDecision('leader'))['decision'],
        'block',
      );
    }

    await handler.handle(
      'leader',
      const JsonRpcRequest(
        id: 10,
        method: 'tools/call',
        params: {
          'name': 'send_message',
          'arguments': {'to': 'leader', 'content': 'go'},
        },
      ),
    );
    await handler.handle(
      'leader',
      const JsonRpcRequest(
        id: 11,
        method: 'tools/call',
        params: {'name': 'wait_for_message', 'arguments': <String, Object?>{}},
      ),
    );

    expect(jsonDecode(handler.idleStopDecision('leader'))['decision'], 'block');
  });

  test('forceWaitBeforeStop=false lets members stop (no block)', () {
    final bus = TeamBus(launcher: FakeMemberLauncher());
    bus.declareMember(
      AgentNode.test(
        memberId: 'developer',
        lifecycle: MemberLifecycle.running,
        activity: MemberActivity.active,
      ),
    );
    final handler = TeammateBusMcpHandler(bus: bus, forceWaitBeforeStop: false);

    // Never blocks, even across many consecutive idle stops.
    for (
      var i = 0;
      i < TeammateBusMcpHandler.maxConsecutiveIdleStops + 2;
      i++
    ) {
      expect(handler.idleStopDecision('developer'), '{}');
    }
  });
}
