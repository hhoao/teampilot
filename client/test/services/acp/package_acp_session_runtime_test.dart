import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:acpd/acpd.dart' as acpd;
import 'package:acpd_test/acpd_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/app/bootstrap/agent_runtime_composition.dart';
import 'package:teampilot/services/acp/acp_client_extensions.dart';
import 'package:teampilot/services/acp/acp_frame_logger.dart';
import 'package:teampilot/services/acp/acp_session.dart';
import 'package:teampilot/services/acp/acp_session_runtime.dart';
import 'package:teampilot/services/acp/package_acp_session_runtime.dart';
import 'package:teampilot/services/agent_runtime/production_seat_connector.dart';
import 'package:teampilot/services/host/agent_runtime_host_adapters.dart';
import 'package:teampilot/services/io/local_filesystem.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart' as api;
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    hide RuntimeEventIngress;
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';
import 'package:teampilot_agents_bundle/teampilot_agents_bundle.dart';
import 'package:teampilot_common/teampilot_common.dart';

void main() {
  late Directory directory;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('tp-package-acp-');
  });

  tearDown(() async {
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  test('session/new carries additionalDirectories', () async {
    final agent = MockAgent();
    _initialize(agent);
    Object? newSessionParams;
    agent.connection.onRequest('session/new', (params) async {
      newSessionParams = params;
      return {'sessionId': 'native-1'};
    });
    final harness = _Harness(directory.path, agent);
    await harness.sessionRuntime.start(
      tool: const AgentId('claude'),
      executable: 'fake',
      sessionToolDir: directory.path,
      workingDirectory: directory.path,
      additionalDirectories: const ['/shared/skills'],
    );

    final params = newSessionParams! as Map<String, Object?>;
    expect(params['additionalDirectories'], ['/shared/skills']);
    await agent.close();
  });

  test('session/new omits additionalDirectories when unsupported', () async {
    final agent = MockAgent();
    _initialize(agent);
    Object? newSessionParams;
    agent.connection.onRequest('session/new', (params) async {
      newSessionParams = params;
      return {'sessionId': 'native-1'};
    });
    final harness = _Harness(
      directory.path,
      agent,
      supportsAdditionalDirectories: false,
    );
    await harness.sessionRuntime.start(
      tool: const AgentId('claude'),
      executable: 'fake',
      sessionToolDir: directory.path,
      workingDirectory: directory.path,
      additionalDirectories: const ['/shared/skills'],
    );

    final params = newSessionParams! as Map<String, Object?>;
    expect(params, isNot(contains('additionalDirectories')));
    await agent.close();
  });

  test('reports the spawned process pid for a process-backed seat', () async {
    final agent = MockAgent();
    _initialize(agent);
    agent.connection.onRequest(
      'session/new',
      (params) async => {'sessionId': 'native-1'},
    );
    final harness = _Harness(directory.path, agent);
    harness.byteChannel.pid = 4242;
    await harness.sessionRuntime.start(
      tool: const AgentId('claude'),
      executable: 'fake',
      sessionToolDir: directory.path,
      workingDirectory: directory.path,
    );

    expect((harness.sessionRuntime as AcpAgentProcessPidApi).agentPid, 4242);
    await agent.close();
  });

  test('remote ACP seat plans and starts over SSH exec', () async {
    final agent = MockAgent();
    _initialize(agent);
    agent.connection.onRequest(
      'session/new',
      (params) async => {'sessionId': 'native-remote'},
    );
    final harness = _Harness(
      directory.path,
      agent,
      transportKind: ExecutionTransport.sshExec,
      targetKind: WorkTargetKind.ssh,
    );
    // A non-empty base env stands in for the staged remote environment the
    // planner requires for remote targets.
    await harness.sessionRuntime.start(
      tool: const AgentId('claude'),
      executable: 'fake',
      sessionToolDir: directory.path,
      workingDirectory: directory.path,
      baseEnv: const {'PATH': '/usr/bin'},
    );
    expect(harness.sessionRuntime.isStarted, isTrue);
    expect(harness.sessionRuntime.sessionId, 'native-remote');
  });

  test(
    'local spawn ENOENT for a separate-adapter CLI reports a missing adapter',
    () async {
      final agent = MockAgent();
      _initialize(agent);
      final harness = _Harness(
        directory.path,
        agent,
        agentId: const AgentId('gemini'),
        settings: const api.DefaultAcpSettingsCapability(
          usesSeparateAdapter: true,
        ),
      );
      harness.transport.openError = ProcessException(
        'agy_acp_server.par',
        const ['--uid='],
      );

      await expectLater(
        harness.sessionRuntime.start(
          tool: const AgentId('gemini'),
          executable: 'agy',
          sessionToolDir: directory.path,
          workingDirectory: directory.path,
        ),
        throwsA(isA<AcpAdapterMissingException>()),
      );
      await agent.close();
    },
  );

  test('local spawn ENOENT without a separate adapter rethrows', () async {
    final agent = MockAgent();
    _initialize(agent);
    final harness = _Harness(
      directory.path,
      agent,
      agentId: const AgentId('gemini'),
    );
    harness.transport.openError = ProcessException('fake', const []);

    await expectLater(
      harness.sessionRuntime.start(
        tool: const AgentId('gemini'),
        executable: 'fake',
        sessionToolDir: directory.path,
        workingDirectory: directory.path,
      ),
      throwsA(isA<ProcessException>()),
    );
    await agent.close();
  });

  test(
    'content router filters live events without reordering the stop',
    () async {
      final agent = MockAgent();
      _initialize(agent);
      agent.connection.onRequest(
        'session/new',
        (params) async => {'sessionId': 'native-1'},
      );
      agent.connection.onRequest('session/prompt', (params) async {
        final context = acpd.AgentContext(agent.connection);
        for (final text in ['parent', 'child']) {
          context.sessionUpdate(
            sessionId: 'native-1',
            update: acpd.AgentMessageChunk(
              chunk: acpd.ContentChunk(
                content: acpd.TextContentBlock(text: text),
              ),
            ),
          );
        }
        return {'stopReason': 'end_turn'};
      });
      final router = _DropTextRouter();
      final harness = _Harness(directory.path, agent, contentRouter: router);
      final runtime = harness.sessionRuntime;
      await runtime.start(
        tool: const AgentId('claude'),
        executable: 'fake',
        sessionToolDir: directory.path,
        workingDirectory: directory.path,
      );
      final updates = <AcpSessionUpdate>[];
      final sub = runtime.updates.listen(updates.add);

      await runtime.prompt('inspect');
      await _waitFor(() => updates.whereType<AcpStop>().isNotEmpty);

      expect(router.started, isTrue);
      expect(router.events, ['parent', 'child']);
      expect(updates.whereType<AcpMessageChunk>(), isEmpty);
      expect(updates.whereType<AcpStop>().single.kind, AcpStopKind.endTurn);

      await sub.cancel();
      await runtime.close();
      expect(router.closed, isTrue);
      await agent.close();
    },
  );

  test('process-exit stop waits for buffered routed content', () async {
    final agent = MockAgent();
    _initialize(agent);
    agent.connection.onRequest(
      'session/new',
      (params) async => {'sessionId': 'native-1'},
    );
    final responseGate = Completer<Map<String, Object?>>();
    agent.connection.onRequest('session/prompt', (params) async {
      final context = acpd.AgentContext(agent.connection);
      context.sessionUpdate(
        sessionId: 'native-1',
        update: acpd.AgentMessageChunk(
          chunk: acpd.ContentChunk(
            content: acpd.TextContentBlock(text: 'buffered'),
          ),
        ),
      );
      return responseGate.future;
    });
    final router = _GatedDropTextRouter();
    final harness = _Harness(directory.path, agent, contentRouter: router);
    final runtime = harness.sessionRuntime;
    await runtime.start(
      tool: const AgentId('claude'),
      executable: 'fake',
      sessionToolDir: directory.path,
      workingDirectory: directory.path,
    );
    final updates = <AcpSessionUpdate>[];
    final sub = runtime.updates.listen(updates.add);
    final prompt = runtime.prompt('long running');
    await _waitFor(() => router.events.isNotEmpty);

    harness.byteChannel.finish(7);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(updates.whereType<AcpStop>(), isEmpty);

    router.release.complete();
    await _waitFor(() => updates.whereType<AcpStop>().isNotEmpty);
    expect(updates.whereType<AcpMessageChunk>(), isEmpty);
    expect(
      updates.whereType<AcpStop>().single.message,
      'ACP process exited with code 7',
    );
    await prompt.timeout(const Duration(seconds: 2));

    await sub.cancel();
    await runtime.close();
    await agent.close();
  });

  test(
    'buffers handshake metadata and maps prompt updates and permission replies',
    () async {
      final agent = MockAgent();
      _initialize(agent);
      acpd.PermissionSelected? selected;
      agent.connection.onRequest('session/new', (params) async {
        agent.connection.notify(
          '_auth/status_update',
          params: const {
            'authStatus': {'kind': 'account', 'label': 'user@example.test'},
          },
        );
        await Future<void>.delayed(Duration.zero);
        return {'sessionId': 'native-1'};
      });
      agent.connection.onRequest('session/prompt', (params) async {
        final context = acpd.AgentContext(agent.connection);
        context.sessionUpdate(
          sessionId: 'native-1',
          update: acpd.AgentMessageChunk(
            chunk: acpd.ContentChunk(
              content: acpd.TextContentBlock(text: 'before'),
            ),
          ),
        );
        final outcome = await _requestPermissionOverWire(
          agent.connection,
          acpd.RequestPermissionRequest(
            sessionId: 'native-1',
            toolCall: const acpd.ToolCallUpdate(
              toolCallId: 'call-1',
              title: 'write file',
            ),
            options: const [
              acpd.PermissionOption(
                optionId: 'allow-once',
                name: 'Allow once',
                kind: acpd.PermissionOptionKind.allowOnce,
              ),
            ],
          ),
        );
        selected = outcome as acpd.PermissionSelected;
        context.sessionUpdate(
          sessionId: 'native-1',
          update: acpd.AgentMessageChunk(
            chunk: acpd.ContentChunk(
              content: acpd.TextContentBlock(text: 'after'),
            ),
          ),
        );
        return {'stopReason': 'end_turn'};
      });

      final harness = _Harness(directory.path, agent);
      final runtime = harness.sessionRuntime;
      await runtime.start(
        tool: const AgentId('claude'),
        executable: 'fake',
        sessionToolDir: directory.path,
        workingDirectory: directory.path,
        permissionPolicy: LaunchSecurityPolicy.ask,
      );

      expect(runtime.sessionId, 'native-1');
      expect(runtime.isStarted, isTrue);
      expect(runtime.lastAuthNotice?.loggedIn, isTrue);
      expect(runtime.lastAuthNotice?.message, 'user@example.test');

      final updates = <AcpSessionUpdate>[];
      final sub = runtime.updates.listen(updates.add);
      agent.connection.notify(
        '_auth/status_update',
        params: const {
          'authStatus': {'kind': 'account', 'label': 'new@example.test'},
        },
      );
      await _waitFor(() => updates.whereType<AcpAuthNotice>().isNotEmpty);
      expect(runtime.lastAuthNotice?.message, 'new@example.test');

      final prompt = runtime.prompt('do it');
      final permission = await runtime.permissionRequests.first.timeout(
        const Duration(seconds: 2),
      );
      expect(permission.sessionID, 'native-1');
      expect(permission.toolCallID, 'call-1');

      expect(
        await runtime.answerPermission(AgentPermissionReplyKind.allowOnce),
        AgentPermissionReplyKind.allowOnce,
      );
      await prompt.timeout(const Duration(seconds: 2));
      await _waitFor(() => updates.any((update) => update is AcpStop));

      expect(selected?.optionId, 'allow-once');
      expect(
        updates.whereType<AcpMessageChunk>().map((update) => update.content),
        ['before', 'after'],
      );
      expect(updates.whereType<AcpStop>().single.kind, AcpStopKind.endTurn);
      expect(harness.options.digests, hasLength(1));
      expect(
        harness.composed.runtime.seat(
          const SeatRef(sessionId: 'session-1', memberId: 'member-1'),
        ),
        isNotNull,
      );

      await sub.cancel();
      await runtime.close();
      expect(harness.options.digests, isEmpty);
      expect(
        harness.composed.runtime.seat(
          const SeatRef(sessionId: 'session-1', memberId: 'member-1'),
        ),
        isNull,
      );
      await agent.close();
    },
  );

  test('tool updates keep the ACP tool name and plain tool input', () async {
    final agent = MockAgent();
    _initialize(agent);
    agent.connection.onRequest(
      'session/new',
      (params) async => {'sessionId': 'native-1'},
    );
    agent.connection.onRequest('session/prompt', (params) async {
      final context = acpd.AgentContext(agent.connection);
      context.sessionUpdate(
        sessionId: 'native-1',
        update: acpd.ToolCallUpdateSession(
          toolCall: const acpd.ToolCall(
            toolCallId: 'tool-1',
            title: 'Run tests',
            kind: acpd.ToolKind.execute,
            status: acpd.ToolCallStatus.inProgress,
            rawInput: 'dart test',
            meta: {
              'subagent_session_info': {'session_id': 'child-1'},
            },
          ),
        ),
      );
      context.sessionUpdate(
        sessionId: 'native-1',
        update: acpd.ToolCallStatusUpdate(
          update: const acpd.ToolCallUpdate(
            toolCallId: 'tool-1',
            kind: acpd.ToolKind.read,
            title: 'Read file',
            status: acpd.ToolCallStatus.completed,
            rawInput: '/tmp/file.dart',
            rawOutput: 'ok',
          ),
        ),
      );
      return {'stopReason': 'end_turn'};
    });

    final harness = _Harness(directory.path, agent);
    final runtime = harness.sessionRuntime;
    await runtime.start(
      tool: const AgentId('claude'),
      executable: 'fake',
      sessionToolDir: directory.path,
      workingDirectory: directory.path,
    );
    final updates = <AcpSessionUpdate>[];
    final sub = runtime.updates.listen(updates.add);
    await runtime.prompt('do it').timeout(const Duration(seconds: 2));
    await _waitFor(() => updates.whereType<AcpStop>().isNotEmpty);

    final tools = updates.whereType<AcpToolCallUpdate>().toList();
    expect(tools, hasLength(2));
    expect(tools[0].toolName, 'execute');
    expect(tools[0].title, 'Run tests');
    expect(tools[0].args, {'input': 'dart test'});
    expect(tools[1].toolName, 'read');
    expect(tools[1].title, 'Read file');
    expect(tools[1].status, AcpToolCallStatus.completed);
    expect(tools[1].args, {'input': '/tmp/file.dart'});
    expect(tools[0].subagentSessionId, 'child-1');
    // A status patch without meta keeps the binding from the start snapshot.
    expect(tools[1].subagentSessionId, 'child-1');

    await sub.cancel();
    await runtime.close();
    await agent.close();
  });

  test(
    'tool updates carry the kind and the locations the agent reports',
    () async {
      final agent = MockAgent();
      _initialize(agent);
      agent.connection.onRequest(
        'session/new',
        (params) async => {'sessionId': 'native-1'},
      );
      agent.connection.onRequest('session/prompt', (params) async {
        acpd.AgentContext(agent.connection).sessionUpdate(
          sessionId: 'native-1',
          update: acpd.ToolCallUpdateSession(
            toolCall: const acpd.ToolCall(
              toolCallId: 'read-1',
              title: 'Read a.txt',
              kind: acpd.ToolKind.read,
              status: acpd.ToolCallStatus.completed,
              locations: [acpd.ToolCallLocation(path: '/w/a.txt', line: 42)],
            ),
          ),
        );
        return {'stopReason': 'end_turn'};
      });

      final harness = _Harness(directory.path, agent);
      final runtime = harness.sessionRuntime;
      await runtime.start(
        tool: const AgentId('claude'),
        executable: 'fake',
        sessionToolDir: directory.path,
        workingDirectory: directory.path,
      );
      final updates = <AcpSessionUpdate>[];
      final sub = runtime.updates.listen(updates.add);
      await runtime.prompt('read it').timeout(const Duration(seconds: 2));
      await _waitFor(() => updates.whereType<AcpStop>().isNotEmpty);

      final tool = updates.whereType<AcpToolCallUpdate>().single;
      expect(tool.kind, AcpToolKind.read);
      expect(tool.locations, const [
        AcpToolLocation(path: '/w/a.txt', line: 42),
      ]);

      await sub.cancel();
      await runtime.close();
      await agent.close();
    },
  );

  test(
    'maps Cursor notifications through the existing transcript updates',
    () async {
      final agent = MockAgent();
      _initialize(agent);
      agent.connection.onRequest(
        'session/new',
        (params) async => {'sessionId': 'native-1'},
      );
      agent.connection.onRequest('session/prompt', (params) async {
        agent.connection.notify(
          'cursor/task',
          params: const {
            'toolCallId': 'task-1',
            'description': 'Inspect files',
            'subagentType': 'explore',
          },
        );
        await Future<void>.delayed(Duration.zero);
        return {'stopReason': 'max_tokens'};
      });
      final harness = _Harness(
        directory.path,
        agent,
        agentId: const AgentId('cursor'),
        cursorNotifications: true,
      );
      final runtime = harness.sessionRuntime;
      await runtime.start(
        tool: const AgentId('cursor'),
        executable: 'fake',
        sessionToolDir: directory.path,
        workingDirectory: directory.path,
      );
      final updates = <AcpSessionUpdate>[];
      final sub = runtime.updates.listen(updates.add);

      await runtime.prompt('inspect');
      await _waitFor(() => updates.whereType<AcpStop>().isNotEmpty);
      final task = updates.whereType<AcpTaskUpdate>().single.notification;
      expect(task.toolCallId, 'task-1');
      expect(task.description, 'Inspect files');
      expect(task.subagentType, 'explore');
      expect(updates.whereType<AcpStop>().single.kind, AcpStopKind.maxTokens);

      await sub.cancel();
      await runtime.close();
      await agent.close();
    },
  );

  test(
    'translated auth-required stops emit typed auth recovery events',
    () async {
      final agent = MockAgent();
      _initialize(agent);
      agent.connection.onRequest(
        'session/new',
        (params) async => {'sessionId': 'native-1'},
      );
      agent.connection.onRequest('session/prompt', (params) async {
        return {
          'stopReason': 'refusal',
          '_meta': {'agent/error': 'login required'},
        };
      });
      final harness = _Harness(directory.path, agent, authFailureInMeta: true);
      final runtime = harness.sessionRuntime;
      await runtime.start(
        tool: const AgentId('claude'),
        executable: 'fake',
        sessionToolDir: directory.path,
        workingDirectory: directory.path,
      );
      final events = <AgentEvent>[];
      final eventSub = harness.composed.publisher.events.listen((envelope) {
        events.add(envelope.payload);
      });
      final updates = <AcpSessionUpdate>[];
      final updateSub = runtime.updates.listen(updates.add);

      await runtime.prompt('go');
      await _waitFor(() => events.whereType<AuthRequired>().isNotEmpty);
      await _waitFor(() => updates.whereType<AcpStop>().isNotEmpty);

      expect(events.whereType<AuthRequired>(), hasLength(1));
      final stop = updates.whereType<AcpStop>().single;
      expect(stop.kind, AcpStopKind.authRequired);
      expect(stop.message, isNot(api.acpStopAuthRequired));

      await updateSub.cancel();
      await eventSub.cancel();
      await runtime.close();
      await agent.close();
    },
  );

  test('mid-turn process close emits a terminal stop and exit code', () async {
    final agent = MockAgent();
    _initialize(agent);
    final responseGate = Completer<Map<String, Object?>>();
    agent.connection.onRequest(
      'session/new',
      (params) async => {'sessionId': 'native-1'},
    );
    agent.connection.onRequest('session/prompt', (params) async {
      final context = acpd.AgentContext(agent.connection);
      context.sessionUpdate(
        sessionId: 'native-1',
        update: acpd.AgentMessageChunk(
          chunk: acpd.ContentChunk(
            content: acpd.TextContentBlock(text: 'started'),
          ),
        ),
      );
      return responseGate.future;
    });
    final harness = _Harness(directory.path, agent);
    final runtime = harness.sessionRuntime;
    await runtime.start(
      tool: const AgentId('claude'),
      executable: 'fake',
      sessionToolDir: directory.path,
      workingDirectory: directory.path,
    );
    final updates = <AcpSessionUpdate>[];
    final sub = runtime.updates.listen(updates.add);
    final prompt = runtime.prompt('long running');
    await _waitFor(
      () => updates.whereType<AcpMessageChunk>().isNotEmpty,
      'agent text update',
    );

    harness.byteChannel.finish(7);
    await prompt.timeout(const Duration(seconds: 2));
    await _waitFor(
      () => updates.whereType<AcpStop>().isNotEmpty,
      'terminal stop after process close',
    );
    expect(await runtime.agentProcessExitCode, 7);
    expect(updates.whereType<AcpStop>().single.kind, AcpStopKind.error);
    expect(runtime.isStarted, isFalse);

    await sub.cancel();
    await runtime.close();
    await agent.close();
  });

  test('cancel completes the prompt and notifies the agent once', () async {
    final agent = MockAgent();
    final promptReceived = Completer<void>();
    final cancels = <Map<String, Object?>>[];
    _initialize(agent);
    agent.connection.onRequest(
      'session/new',
      (params) async => {'sessionId': 'native-1'},
    );
    agent.connection.onRequest('session/prompt', (params) async {
      if (!promptReceived.isCompleted) promptReceived.complete();
      return {'stopReason': 'cancelled'};
    });
    agent.connection.onNotification('session/cancel', (params) async {
      cancels.add(Map<String, Object?>.from(params as Map));
    });

    final harness = _Harness(directory.path, agent);
    final runtime = harness.sessionRuntime;
    await runtime.start(
      tool: const AgentId('claude'),
      executable: 'fake',
      sessionToolDir: directory.path,
      workingDirectory: directory.path,
    );
    final updates = <AcpSessionUpdate>[];
    final sub = runtime.updates.listen(updates.add);
    final prompt = runtime.prompt('long running');
    await promptReceived.future.timeout(const Duration(seconds: 2));
    await _waitFor(
      () =>
          harness.composed.runtime
              .seat(const SeatRef(sessionId: 'session-1', memberId: 'member-1'))
              ?.snapshot
              .activeDelivery !=
          null,
      'active prompt delivery',
    );

    runtime.cancel();
    await prompt.timeout(const Duration(seconds: 2));
    await _waitFor(() => updates.whereType<AcpStop>().isNotEmpty);
    expect(cancels, hasLength(1));
    expect(updates.whereType<AcpStop>().single.kind, AcpStopKind.cancelled);

    await sub.cancel();
    await runtime.close();
    await agent.close();
  });

  test('resume suppresses bootstrap and returns history separately', () async {
    final agent = MockAgent();
    var loads = 0;
    _initialize(agent, loadSession: true);
    agent.connection.onRequest('session/load', (params) async {
      loads++;
      final context = acpd.AgentContext(agent.connection);
      context.sessionUpdate(
        sessionId: 'native-1',
        update: _message(loads == 1 ? 'bootstrap' : 'history'),
      );
      if (loads > 1) {
        context.sessionUpdate(sessionId: 'native-1', update: _commandsUpdate());
      }
      await Future<void>.delayed(Duration.zero);
      return {'configOptions': _config('sonnet')};
    });
    agent.connection.onRequest('session/prompt', (params) async {
      acpd.AgentContext(
        agent.connection,
      ).sessionUpdate(sessionId: 'native-1', update: _message('live'));
      await Future<void>.delayed(Duration.zero);
      return {'stopReason': 'end_turn'};
    });

    final harness = _Harness(directory.path, agent);
    final runtime = harness.sessionRuntime;
    await runtime.start(
      tool: const AgentId('claude'),
      executable: 'fake',
      sessionToolDir: directory.path,
      workingDirectory: directory.path,
      resumeSessionId: 'native-1',
    );
    final updates = <AcpSessionUpdate>[];
    final sub = runtime.updates.listen(updates.add);
    expect(runtime.sessionId, 'native-1');
    expect(runtime.modelState?.currentId, 'sonnet');
    final sonnet = runtime.modelState!.options.firstWhere(
      (option) => option.id == 'sonnet',
    );
    expect(sonnet.description, 'Vision');
    expect(sonnet.creditMultiplier, 'x0.29 credits');
    expect(
      updates.whereType<AcpMessageChunk>().map((update) => update.content),
      isEmpty,
    );
    expect(loads, 1);

    final history = await runtime.loadHistory();
    expect(
      history.whereType<AcpMessageChunk>().map((update) => update.content),
      ['history'],
    );
    expect(loads, 2);
    await _waitFor(() => runtime.availableCommands.isNotEmpty);
    expect(runtime.availableCommands.single.name, 'plan');
    expect(
      updates.whereType<AcpMessageChunk>().map((update) => update.content),
      isEmpty,
    );

    await runtime.prompt('continue');
    await _waitFor(() => updates.whereType<AcpStop>().isNotEmpty);
    expect(
      updates.whereType<AcpMessageChunk>().map((update) => update.content),
      ['live'],
    );

    await sub.cancel();
    await runtime.close();
    await agent.close();
  });

  test(
    'reconnect rebinds the channel and retains the native session',
    () async {
      final agent = MockAgent();
      _initialize(agent);
      agent.connection.onRequest(
        'session/new',
        (params) async => {'sessionId': 'native-1'},
      );
      final harness = _Harness(directory.path, agent);
      final runtime = harness.sessionRuntime;
      await runtime.start(
        tool: const AgentId('claude'),
        executable: 'fake',
        sessionToolDir: directory.path,
        workingDirectory: directory.path,
      );
      final oldExit = runtime.agentProcessExitCode!;
      final updates = <AcpSessionUpdate>[];
      final sub = runtime.updates.listen(updates.add);

      final reconnectedAgent = MockAgent();
      addTearDown(reconnectedAgent.close);
      var reconnectLoads = 0;
      _initialize(reconnectedAgent, loadSession: true);
      reconnectedAgent.connection.onRequest('session/load', (params) async {
        reconnectLoads++;
        reconnectedAgent.connection.notify(
          '_auth/status_update',
          params: const {
            'authStatus': {'kind': 'account', 'label': 'new@example.test'},
          },
        );
        acpd.AgentContext(
          reconnectedAgent.connection,
        ).sessionUpdate(sessionId: 'native-1', update: _message('bootstrap'));
        await Future<void>.delayed(Duration.zero);
        return {'configOptions': _config('opus')};
      });
      reconnectedAgent.connection.onRequest('session/prompt', (params) async {
        acpd.AgentContext(reconnectedAgent.connection).sessionUpdate(
          sessionId: 'native-1',
          update: _message('after reconnect'),
        );
        await Future<void>.delayed(Duration.zero);
        return {'stopReason': 'end_turn'};
      });

      harness.replaceByteChannel(reconnectedAgent);
      await harness.composed.runtime
          .seat(const SeatRef(sessionId: 'session-1', memberId: 'member-1'))!
          .reconnect();
      await _waitFor(() => reconnectLoads > 0, 'ACP reconnect load');
      expect(runtime.sessionId, 'native-1');
      expect(runtime.lastAuthNotice?.message, 'new@example.test');
      expect(runtime.modelState?.currentId, 'opus');
      expect(runtime.agentProcessExitCode, isNot(same(oldExit)));
      expect(harness.options.digests, hasLength(1));

      await runtime.prompt('continue');
      await _waitFor(() => updates.whereType<AcpStop>().isNotEmpty);
      expect(updates.whereType<AcpStop>().single.kind, AcpStopKind.endTurn);
      expect(
        updates.whereType<AcpMessageChunk>().map((update) => update.content),
        ['after reconnect'],
      );
      harness.byteChannel.finish(0);
      expect(await runtime.agentProcessExitCode, 0);

      await sub.cancel();
      await runtime.close();
      await agent.close();
    },
  );

  test(
    'auth-required handshake releases the seat and registered plan',
    () async {
      final agent = MockAgent();
      agent.connection.onRequest('initialize', (params) async {
        throw acpd.RpcError.fromCode(acpd.ErrorCode.authRequired);
      });
      final harness = _Harness(directory.path, agent);
      final runtime = harness.sessionRuntime;

      await expectLater(
        runtime.start(
          tool: const AgentId('claude'),
          executable: 'fake',
          sessionToolDir: directory.path,
          workingDirectory: directory.path,
        ),
        throwsA(
          isA<acpd.RpcError>().having(
            (error) => error.code,
            'code',
            acpd.ErrorCode.authRequired.code,
          ),
        ),
      );
      expect(runtime.isStarted, isFalse);
      expect(harness.options.digests, isEmpty);
      expect(
        harness.composed.runtime.seat(
          const SeatRef(sessionId: 'session-1', memberId: 'member-1'),
        ),
        isNull,
      );
      await runtime.close();
      await agent.close();
    },
  );

  test('auth-looking launch error text is not a typed auth failure', () async {
    final agent = MockAgent();
    agent.connection.onRequest('initialize', (params) async {
      throw StateError('authentication required auth_required');
    });
    final harness = _Harness(directory.path, agent);
    final runtime = harness.sessionRuntime;

    await expectLater(
      runtime.start(
        tool: const AgentId('claude'),
        executable: 'fake',
        sessionToolDir: directory.path,
        workingDirectory: directory.path,
      ),
      throwsA(
        isA<acpd.RpcError>().having(
          (error) => error.code,
          'code',
          isNot(acpd.ErrorCode.authRequired.code),
        ),
      ),
    );
    expect(runtime.isStarted, isFalse);
    expect(harness.options.digests, isEmpty);
    await runtime.close();
    await agent.close();
  });

  test('exposes session modes and switches them through set_mode', () async {
    final agent = MockAgent();
    _initialize(agent);
    Object? setModeParams;
    agent.connection.onRequest('session/new', (params) async {
      return {
        'sessionId': 'native-1',
        'modes': {
          'currentModeId': 'default',
          'availableModes': [
            {'id': 'default', 'name': 'Default'},
            {'id': 'plan', 'name': 'Plan', 'description': 'Read-only'},
          ],
        },
      };
    });
    agent.connection.onRequest('session/set_mode', (params) async {
      setModeParams = params;
      return <String, Object?>{};
    });
    agent.connection.onRequest('session/prompt', (params) async {
      acpd.AgentContext(agent.connection).sessionUpdate(
        sessionId: 'native-1',
        update: acpd.CurrentModeSessionUpdate(currentModeId: 'default'),
      );
      await Future<void>.delayed(Duration.zero);
      return {'stopReason': 'end_turn'};
    });

    final harness = _Harness(directory.path, agent);
    final runtime = harness.sessionRuntime;
    await runtime.start(
      tool: const AgentId('claude'),
      executable: 'fake',
      sessionToolDir: directory.path,
      workingDirectory: directory.path,
    );

    expect(runtime.modeState?.currentId, 'default');
    expect(
      runtime.modeState?.options.map((option) => option.id),
      ['default', 'plan'],
    );
    expect(runtime.modeState?.options.last.description, 'Read-only');

    await runtime.setMode('plan');
    expect((setModeParams! as Map<String, Object?>)['modeId'], 'plan');
    expect(runtime.modeState?.currentId, 'plan');

    final updates = <AcpSessionUpdate>[];
    final sub = runtime.updates.listen(updates.add);
    await runtime.prompt('go');
    await _waitFor(() => updates.whereType<AcpStop>().isNotEmpty);

    final modeUpdates = updates.whereType<AcpModeStateUpdate>().toList();
    expect(modeUpdates, hasLength(1));
    expect(modeUpdates.single.state?.currentId, 'default');
    expect(runtime.modeState?.currentId, 'default');

    await sub.cancel();
    await runtime.close();
    await agent.close();
  });

  test('a mode config option is dropped when the agent advertises modes', () async {
    final agent = MockAgent();
    _initialize(agent);
    agent.connection.onRequest('session/new', (params) async {
      return {
        'sessionId': 'native-1',
        'modes': {
          'currentModeId': 'default',
          'availableModes': [
            {'id': 'default', 'name': 'Always Ask'},
            {'id': 'plan', 'name': 'Plan'},
          ],
        },
        'configOptions': [
          {
            'id': 'mode',
            'name': 'Permission Mode',
            'type': 'select',
            'category': 'mode',
            'currentValue': 'default',
            'options': [
              {'value': 'default', 'name': 'Always Ask'},
              {'value': 'plan', 'name': 'Plan'},
            ],
          },
          {
            'id': 'thought_level',
            'name': 'Deep Thinking',
            'type': 'select',
            'category': 'thought_level',
            'currentValue': 'high',
            'options': [
              {'value': 'high', 'name': 'High'},
              {'value': 'max', 'name': 'Max'},
            ],
          },
        ],
      };
    });

    final harness = _Harness(directory.path, agent);
    final runtime = harness.sessionRuntime;
    await runtime.start(
      tool: const AgentId('claude'),
      executable: 'fake',
      sessionToolDir: directory.path,
      workingDirectory: directory.path,
    );

    expect(runtime.modeState?.options.map((option) => option.id), [
      'default',
      'plan',
    ]);
    expect(runtime.configOptions.map((option) => option.id), [
      'thought_level',
    ]);
    await runtime.close();
    await agent.close();
  });

  test(
    'non-model config options skip the model and drive set_config_option',
    () async {
      final agent = MockAgent();
      final switches = <acpd.SetSessionConfigOptionRequest>[];
      var thought = 'medium';
      var fast = false;
      _initialize(agent);
      agent.connection.onRequest('session/new', (params) async {
        return {
          'sessionId': 'native-1',
          'configOptions': _config('sonnet', includeExtras: true),
        };
      });
      agent.connection.onRequest('session/set_config_option', (params) async {
        final request = acpd.SetSessionConfigOptionRequest.fromJson(
          Map<String, Object?>.from(params as Map),
        );
        switches.add(request);
        if (request is acpd.SetValueIdConfigOption) thought = request.value;
        if (request is acpd.SetBooleanConfigOption) fast = request.value;
        return {
          'configOptions': _config(
            'sonnet',
            includeExtras: true,
            thought: thought,
            fast: fast,
          ),
        };
      });

      final harness = _Harness(directory.path, agent);
      final runtime = harness.sessionRuntime;
      await runtime.start(
        tool: const AgentId('claude'),
        executable: 'fake',
        sessionToolDir: directory.path,
        workingDirectory: directory.path,
      );
      final updates = <AcpSessionUpdate>[];
      final sub = runtime.updates.listen(updates.add);

      // The model keeps its own state; the other options are generic. A select
      // with a single choice has nothing to render and is dropped.
      expect(runtime.configOptions.map((option) => option.id), [
        'thought_level',
        'fast_mode',
      ]);
      final thoughtOption = runtime.configOptions.first;
      expect(thoughtOption.isBoolean, isFalse);
      expect(thoughtOption.currentValue, 'medium');
      expect(thoughtOption.choices.map((choice) => choice.value), [
        'low',
        'medium',
        'high',
      ]);
      expect(thoughtOption.currentChoice?.name, 'Medium');
      expect(runtime.configOptions.last.isBoolean, isTrue);
      expect(runtime.configOptions.last.currentBoolean, isFalse);

      await runtime.setConfigOption('thought_level', 'high');
      await runtime.setBooleanConfigOption('fast_mode', true);
      expect(switches, hasLength(2));
      expect((switches.first as acpd.SetValueIdConfigOption).value, 'high');
      expect((switches.last as acpd.SetBooleanConfigOption).value, isTrue);
      expect(runtime.configOptions.first.currentValue, 'high');
      expect(runtime.configOptions.last.currentBoolean, isTrue);
      await _waitFor(
        () => updates.whereType<AcpConfigOptionsUpdate>().isNotEmpty,
      );
      final emitted = updates
          .whereType<AcpConfigOptionsUpdate>()
          .last
          .options
          .first;
      expect(emitted.currentValue, 'high');

      await sub.cancel();
      await runtime.close();
      await agent.close();
    },
  );
}

void _initialize(MockAgent agent, {bool loadSession = false}) {
  agent.connection.onRequest(
    'initialize',
    (params) async => {
      'protocolVersion': 1,
      'agentCapabilities': {'loadSession': loadSession},
    },
  );
}

List<Object?> _config(
  String current, {
  bool includeExtras = false,
  String thought = 'medium',
  bool fast = false,
}) => [
  {
    'id': 'model',
    'name': 'Model',
    'type': 'select',
    'category': 'model',
    'currentValue': current,
    'options': [
      {
        'value': 'sonnet',
        'name': 'Sonnet',
        'description': 'Vision',
        '_meta': {'credits': 'x0.29 credits'},
      },
      {'value': 'opus', 'name': 'Opus'},
    ],
  },
  if (includeExtras) ...[
    {
      'id': 'thought_level',
      'name': 'Thought level',
      'type': 'select',
      'category': 'thought_level',
      'currentValue': thought,
      'options': [
        {'value': 'low', 'name': 'Low'},
        {'value': 'medium', 'name': 'Medium'},
        {'value': 'high', 'name': 'High'},
      ],
    },
    {
      'id': 'fast_mode',
      'name': 'Fast mode',
      'type': 'boolean',
      'currentValue': fast,
    },
    {
      'id': 'verbosity',
      'name': 'Verbosity',
      'type': 'select',
      'currentValue': 'normal',
      'options': [
        {'value': 'normal', 'name': 'Normal'},
      ],
    },
  ],
];

acpd.AvailableCommandsSessionUpdate _commandsUpdate() =>
    acpd.AvailableCommandsSessionUpdate(
      update: acpd.AvailableCommandsUpdate(
        availableCommands: const [
          acpd.AvailableCommand(
            name: 'plan',
            description: 'Make a plan',
            input: acpd.UnstructuredCommandInput(hint: 'goal'),
          ),
        ],
      ),
    );

acpd.AgentMessageChunk _message(String text) => acpd.AgentMessageChunk(
  chunk: acpd.ContentChunk(content: acpd.TextContentBlock(text: text)),
);

Future<void> _waitFor(
  bool Function() predicate, [
  String reason = 'condition',
]) async {
  final deadline = DateTime.now().add(const Duration(seconds: 2));
  while (!predicate() && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
  expect(predicate(), isTrue, reason: reason);
}

final class _Harness {
  _Harness(
    String root,
    this.agent, {
    this.agentId = const AgentId('claude'),
    this.cursorNotifications = false,
    this.authFailureInMeta = false,
    this.contentRouter,
    this.transportKind = ExecutionTransport.localPipe,
    this.targetKind = WorkTargetKind.local,
    this.settings,
    this.supportsAdditionalDirectories = true,
  }) {
    capability = _AcpCapability(
      cursorNotifications: cursorNotifications,
      authFailureInMeta: authFailureInMeta,
      supportsAdditionalDirectories: supportsAdditionalDirectories,
    );
    final fileSystem = LocalFilesystem();
    final services = _Services(
      capability,
      fileSystem,
      LocalAgentProcessStarter(includeParentEnvironment: true),
      agentId,
      settings,
    );
    final registry = createAgentRegistry(
      AgentBuildContext(services: services, environment: environment),
    );
    final publisher = BroadcastEventPublisher();
    final journal = _MemoryJournal();
    resolver = RevisionLaunchPlanResolver();
    byteChannel = _PairByteChannel(agent.clientTransport);
    transport = _SingleTransport(byteChannel);
    final connector = ProductionSeatConnector(
      registry: registry,
      transport: transport,
      launchPlanResolver: resolver,
      planApplier: _FakeApplier(),
      acpOptionsResolver: options.resolve,
    );
    final runtime = AgentRuntime(
      registry: registry,
      services: services,
      environment: environment,
      connector: connector,
      recovery: const _Recovery(),
      logger: const _Logger(),
      journal: journal,
      publisher: publisher,
      clock: () => DateTime.utc(2026, 11, 27),
      idGenerator: _Ids().next,
    );
    composed = ComposedAgentRuntime(
      runtime: runtime,
      environment: environment,
      services: services,
      publisher: publisher,
      journal: journal,
      launchPlanResolver: resolver,
    );
    owner = _Owner(composed, resolver, options);
    sessionRuntime = PackageAcpSessionRuntime(
      runtimeOwner: owner,
      logger: AcpFrameLogger(mirrorToLog: false),
      sessionId: 'session-1',
      memberId: 'member-1',
      transport: transportKind,
      targetKind: targetKind,
      contentRouterFactory: contentRouter == null
          ? null
          : ({
              required String sessionToolDir,
              required String sessionId,
              required String workingDirectory,
            }) => contentRouter,
    );
  }

  final MockAgent agent;
  final AgentId agentId;
  final bool cursorNotifications;
  final bool authFailureInMeta;
  final api.AcpContentRouter? contentRouter;
  final ExecutionTransport transportKind;
  final WorkTargetKind targetKind;
  final api.AcpSettingsCapability? settings;
  final bool supportsAdditionalDirectories;
  late final _AcpCapability capability;
  final environment = const EnvironmentRevision(
    planeId: 'home',
    revision: 1,
    rootIdentity: '/test-home',
  );
  final options = _Options();
  late _PairByteChannel byteChannel;
  late final _SingleTransport transport;
  late final RevisionLaunchPlanResolver resolver;
  late final ComposedAgentRuntime composed;
  late final _Owner owner;
  late final PackageAcpSessionRuntime sessionRuntime;

  void replaceByteChannel(MockAgent agent) {
    byteChannel = _PairByteChannel(agent.clientTransport);
    transport.channel = byteChannel;
  }
}

final class _Owner implements PackageAcpRuntimeOwner {
  _Owner(this.composed, this.resolver, this.options);

  final ComposedAgentRuntime composed;
  final RevisionLaunchPlanResolver resolver;
  final _Options options;

  @override
  Future<ComposedAgentRuntime> currentRuntime() async => composed;

  @override
  void registerAcpPlan(
    LaunchPlan plan,
    EnvironmentRevision environment,
    AcpConnectionOptions connection,
  ) {
    if (environment != composed.environment) {
      throw StateError('runtime revision changed');
    }
    resolver.register(plan);
    options.register(plan.digest, connection);
  }

  @override
  void unregisterAcpPlan(String planDigest, EnvironmentRevision environment) =>
      options.unregister(planDigest);
}

final class _Options {
  final values = <String, AcpConnectionOptions>{};
  final digests = <String>[];

  void register(String digest, AcpConnectionOptions options) {
    values[digest] = options;
    digests.add(digest);
  }

  void unregister(String digest) {
    values.remove(digest);
    digests.remove(digest);
  }

  AcpConnectionOptions resolve(SeatBinding binding) =>
      values[binding.launchPlanDigest]!;
}

final class _Services implements AgentCapabilitySource, AgentPlatformServices {
  _Services(
    this.capability,
    this.fileSystem,
    this.processStarter,
    this.agentId, [
    this.settings,
  ]);

  final _AcpCapability capability;
  final AgentId agentId;
  final api.AcpSettingsCapability? settings;

  @override
  final AgentWritableFileSystem fileSystem;

  @override
  final ProcessStarter processStarter;

  @override
  final _Logger logger = const _Logger();

  @override
  String get rootIdentity => '/test-home';

  @override
  DateTime Function() get clock =>
      () => DateTime.utc(2026, 11, 27);

  @override
  List<AgentCapability> capabilitiesFor(AgentId id) =>
      id == agentId ? [capability, if (settings != null) settings!] : const [];

  @override
  bool supports(Type port) =>
      port == AgentCapabilitySource || port == AgentPlatformServices;
}

final class _AcpCapability
    implements api.AcpCapability, api.PackageAcpExecutionCapability {
  _AcpCapability({
    this.cursorNotifications = false,
    this.authFailureInMeta = false,
    this.supportsAdditionalDirectories = true,
  });

  final bool cursorNotifications;
  final bool authFailureInMeta;
  @override
  final bool supportsAdditionalDirectories;
  @override
  Duration get startupTimeout => const Duration(seconds: 2);

  @override
  String agentExecutable(String cliExecutable) => cliExecutable;

  @override
  List<List<String>> launchArgCandidates(String executable) => [
    [executable],
  ];

  @override
  api.AcpAgentTranslator get translator => _Translator(
    cursorNotifications: cursorNotifications,
    authFailureInMeta: authFailureInMeta,
  );

  @override
  String? get authenticateMethodId => null;

  @override
  Future<String?> resolveAuthenticateMethodId(Map<String, String> env) async =>
      null;

  @override
  bool get forwardSessionNewMcpServers => true;

  @override
  bool get supportsInPlaceSessionLoad => true;

  @override
  Map<String, String> get agentStatusEnvironment => const {};

  @override
  Map<String, Object?> sessionNewMeta(Map<String, String> env) => const {};

  @override
  Map<String, String> buildEnvironment({
    required String sessionToolDir,
    required String workingDirectory,
    Map<String, String>? baseEnv,
  }) => Map<String, String>.of(baseEnv ?? const {});
}

final class _Translator extends api.AcpAgentTranslator {
  const _Translator({
    this.cursorNotifications = false,
    this.authFailureInMeta = false,
  });

  final bool cursorNotifications;
  final bool authFailureInMeta;

  @override
  List<String> get flagCandidates => const [];

  @override
  List<String> get blockingClientMethods => const [];

  @override
  List<String> get notificationClientMethods =>
      cursorNotifications ? const ['cursor/task'] : const [];

  @override
  String translateStopError(Object error, {required bool suppressAbort}) =>
      error.toString();

  @override
  String? translateStopMeta(
    acpd.StopReason reason,
    Map<String, Object?> meta,
  ) => authFailureInMeta && reason == acpd.StopReason.refusal
      ? api.acpStopAuthRequired
      : null;
}

final class _DropTextRouter implements api.AcpContentRouter {
  bool started = false;
  bool closed = false;
  final events = <String>[];

  @override
  Future<void> start() async => started = true;

  @override
  Future<List<AgentEvent>> route(AgentEvent event) async {
    if (event is TextDelta) {
      events.add(event.text);
      return const [];
    }
    return [event];
  }

  @override
  Future<void> close() async => closed = true;
}

final class _GatedDropTextRouter implements api.AcpContentRouter {
  final events = <String>[];
  final release = Completer<void>();

  @override
  Future<void> start() async {}

  @override
  Future<List<AgentEvent>> route(AgentEvent event) async {
    if (event is TextDelta) {
      events.add(event.text);
      await release.future;
      return const [];
    }
    return [event];
  }

  @override
  Future<void> close() async {}
}

final class _SingleTransport implements ByteTransport {
  _SingleTransport(this.channel);

  ByteChannel channel;

  /// When set, [open] throws instead of returning [channel] (spawn failure).
  Object? openError;

  @override
  Future<ByteChannel> open(SpawnPlan plan) async {
    final error = openError;
    if (error != null) throw error;
    return channel;
  }
}

final class _PairByteChannel implements ByteChannel, ProcessBackedByteChannel {
  _PairByteChannel(this._peer) {
    _sub = _peer.incoming.listen((frame) {
      if (!_input.isClosed) {
        _input.add(Uint8List.fromList(utf8.encode(frame.toLine())));
      }
    });
  }

  final acpd.Transport _peer;
  late final StreamSubscription<acpd.TransportFrame> _sub;
  final _input = StreamController<Uint8List>.broadcast();
  final _exit = Completer<int>();
  bool _closed = false;

  /// Test-controlled local process pid reported to the Resource Manager.
  @override
  int? pid;

  @override
  Stream<Uint8List> get input => _input.stream;

  @override
  Stream<Uint8List> get stderr => const Stream.empty();

  @override
  Future<int> get exitCode => _exit.future;

  @override
  void write(Uint8List data) {
    if (!_closed) _peer.send(acpd.decodeFrame(utf8.decode(data)));
  }

  void finish(int code) {
    if (!_input.isClosed) unawaited(_input.close());
    if (!_exit.isCompleted) _exit.complete(code);
  }

  @override
  Future<void> closeInput() async {}

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _sub.cancel();
    await _input.close();
    if (!_exit.isCompleted) _exit.complete(0);
  }
}

final class _FakeApplier implements PlanApplier {
  const _FakeApplier();

  @override
  Future<ApplyResult> apply(ApplyPlan plan) async =>
      ApplyResult(status: ApplyStatus.completed);
}

final class _Recovery implements SeatRecoveryHandler {
  const _Recovery();

  @override
  Future<SeatRecoveryOutcome> recover({
    required SeatBinding binding,
    required String seatKey,
    required String reason,
  }) async => SeatRecoveryOutcome.failed;
}

final class _Logger implements AgentRuntimeLogger {
  const _Logger();

  @override
  void error(String message, {Object? error, StackTrace? stackTrace}) {}

  @override
  void warning(String message, {Object? error, StackTrace? stackTrace}) {}
}

final class _MemoryJournal implements RuntimeEventJournal {
  final _events = <EventSeatRef, List<EventEnvelope>>{};

  @override
  Future<EventEnvelope> append(EventDraft draft) async {
    final events = _events.putIfAbsent(draft.seat, () => []);
    final event = EventEnvelope(
      eventId: 'event-${events.length}',
      seat: draft.seat,
      agentId: draft.agentId,
      sequence: events.length + 1,
      occurredAt: draft.occurredAt,
      source: draft.source,
      sourceCursor: draft.sourceCursor,
      nativeEventId: draft.nativeEventId,
      payload: draft.payload,
    );
    events.add(event);
    return event;
  }

  @override
  Stream<EventEnvelope> replay(EventSeatRef seat, {int afterSequence = 0}) =>
      Stream.fromIterable(
        (_events[seat] ?? const []).where(
          (event) => event.sequence > afterSequence,
        ),
      );

  @override
  Future<List<EventSeatRef>> seatsForSession(String sessionId) async =>
      _events.keys.where((seat) => seat.sessionId == sessionId).toList();
}

final class _Ids {
  int _value = 0;

  String next() => 'id-${_value++}';
}

/// Sends a raw `session/request_permission` and decodes the ACP wire shape.
///
/// `acpd.AgentContext.requestPermission` accepts the flat
/// `{outcome, optionId}` form; real agents read `response.outcome.outcome`, so
/// a reply that is not nested reads as "not selected" and aborts the tool.
Future<acpd.RequestPermissionOutcome> _requestPermissionOverWire(
  acpd.Connection connection,
  acpd.RequestPermissionRequest request,
) => connection.sendRequest(
  acpd.RequestPermissionRequest.methodName,
  params: request.toJson(),
  mapResult: (raw) {
    final envelope = raw is Map
        ? Map<String, Object?>.from(raw)
        : const <String, Object?>{};
    final inner = envelope['outcome'];
    if (inner is! Map) {
      throw FormatException(
        'permission reply must nest the outcome: $envelope',
      );
    }
    return acpd.RequestPermissionOutcome.fromJson(
      Map<String, Object?>.from(inner),
    );
  },
  timeout: const Duration(seconds: 2),
);
