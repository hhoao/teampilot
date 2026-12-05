import 'dart:async';

import 'package:acpd/acpd.dart' as acpd;
import 'package:acpd_test/acpd_test.dart';
import 'package:teampilot_agent_acp/teampilot_agent_acp.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:test/test.dart';

import 'support/pair_byte_channel.dart';

void main() {
  test(
    'new session seeds config, preserves early commands and switches model',
    () async {
      final agent = MockAgent();
      final switches = <acpd.SetSessionConfigOptionRequest>[];
      _initialize(agent);
      agent.connection.onRequest('session/new', (params) async {
        final context = acpd.AgentContext(agent.connection);
        context.sessionUpdate(sessionId: 'acp-1', update: _commandsUpdate());
        await Future<void>.delayed(Duration.zero);
        return {'sessionId': 'acp-1', 'configOptions': _config('sonnet')};
      });
      agent.connection.onRequest('session/set_config_option', (params) async {
        final request = acpd.SetSessionConfigOptionRequest.fromJson(
          Map<String, Object?>.from(params as Map),
        );
        switches.add(request);
        return {
          'configOptions': _config(
            request is acpd.SetValueIdConfigOption ? request.value : 'opus',
          ),
        };
      });

      final seat = await _attach(agent);
      final initial = await seat.events.take(2).toList().timeout(_timeout);

      expect(initial[0].payload, isA<ConfigOptionsUpdated>());
      expect(initial[1].payload, isA<AvailableCommandsUpdated>());
      expect(seat.modelState?.id, 'model');
      expect(seat.modelState?.currentValue, 'sonnet');
      expect(seat.modelState?.options.map((option) => option.value), [
        'sonnet',
        'opus',
      ]);
      expect(seat.availableCommands.single.name, 'plan');
      expect(seat.availableCommands.single.inputHint, 'goal');

      final changed = seat.events.first;
      await seat.setModel('opus').timeout(_timeout);
      expect(
        (await changed.timeout(_timeout)).payload,
        isA<ConfigOptionsUpdated>(),
      );
      expect(seat.modelState?.currentValue, 'opus');
      expect(switches.single, isA<acpd.SetValueIdConfigOption>());
      expect(
        (switches.single as acpd.SetValueIdConfigOption).configId,
        'model',
      );
      expect((switches.single as acpd.SetValueIdConfigOption).value, 'opus');

      await expectLater(seat.setModel('missing'), throwsArgumentError);
      expect(switches, hasLength(1));
    },
  );

  test(
    'load suppresses bootstrap transcript but history returns it and metadata stays live',
    () async {
      final agent = MockAgent();
      var loads = 0;
      _initialize(agent, loadSession: true);
      agent.connection.onRequest('session/load', (params) async {
        loads++;
        final context = acpd.AgentContext(agent.connection);
        context.sessionUpdate(
          sessionId: 'acp-1',
          update: _message(loads == 1 ? 'bootstrap' : 'history'),
        );
        if (loads > 1) {
          context.sessionUpdate(sessionId: 'acp-1', update: _commandsUpdate());
        }
        await Future<void>.delayed(Duration.zero);
        return {'configOptions': _config('sonnet')};
      });
      agent.connection.onRequest('session/prompt', (params) async {
        acpd.AgentContext(
          agent.connection,
        ).sessionUpdate(sessionId: 'acp-1', update: _message('live'));
        await Future<void>.delayed(Duration.zero);
        return {'stopReason': 'end_turn'};
      });

      final seat = await _attach(
        agent,
        nativeSession: const NativeSessionHandle('acp-1'),
      );
      final bootstrap = await seat.events.first.timeout(_timeout);
      expect(bootstrap.payload, isA<ConfigOptionsUpdated>());
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(loads, 1);

      final history = await seat.loadHistory().timeout(_timeout);
      expect(history.map((event) => event.payload), [
        const TextDelta('history'),
      ]);
      final metadata = await seat.events.first.timeout(_timeout);
      expect(metadata.payload, isA<AvailableCommandsUpdated>());
      expect(seat.availableCommands.single.name, 'plan');
      expect(loads, 2);

      final live = seat.events.first;
      await seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'go'));
      expect((await live.timeout(_timeout)).payload, const TextDelta('live'));
    },
  );

  test(
    'replay markers bound suppression instead of the first prompt',
    () async {
      final agent = MockAgent();
      _initialize(agent, loadSession: true);
      agent.connection.onRequest('session/load', (params) async {
        final context = acpd.AgentContext(agent.connection);
        context.sessionUpdate(
          sessionId: 'acp-1',
          update: _replayMarkerUpdate('start'),
        );
        context.sessionUpdate(
          sessionId: 'acp-1',
          update: _message('bootstrap'),
        );
        context.sessionUpdate(
          sessionId: 'acp-1',
          update: _replayMarkerUpdate('end'),
        );
        // A resumed run that finished before the user typed anything is live,
        // not replay: the marker ends suppression, so this must be published.
        context.sessionUpdate(
          sessionId: 'acp-1',
          update: _message('live-before-prompt'),
        );
        await Future<void>.delayed(Duration.zero);
        return {'configOptions': _config('sonnet')};
      });

      final seat = await _attach(
        agent,
        nativeSession: const NativeSessionHandle('acp-1'),
        config: const AcpProtocolConfig(
          sessionCwd: '/work',
          decodeHistoryReplayMarker: _replayMarker,
        ),
      );
      final events = <SeatContentEvent>[];
      final subscription = seat.events.listen(events.add);
      await _waitFor(() => events.any((event) => event.payload is TextDelta));
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final texts = [
        for (final event in events)
          if (event.payload case final TextDelta delta) delta.text,
      ];
      expect(
        texts,
        ['live-before-prompt'],
        reason: 'the bracketed replay frame must not surface',
      );
      await subscription.cancel();
    },
  );

  test(
    'resume fallback binds the native id and suppresses replay until prompt',
    () async {
      final agent = MockAgent();
      final resumed = <String>[];
      _initialize(agent, resume: true);
      agent.connection.onRequest('session/resume', (params) async {
        resumed.add((params as Map)['sessionId'] as String);
        acpd.AgentContext(agent.connection).sessionUpdate(
          sessionId: 'native-9',
          update: _message('old transcript'),
        );
        await Future<void>.delayed(Duration.zero);
        return {'configOptions': _config('sonnet')};
      });
      agent.connection.onRequest('session/prompt', (params) async {
        acpd.AgentContext(agent.connection).sessionUpdate(
          sessionId: 'native-9',
          update: _message('new live turn'),
        );
        await Future<void>.delayed(Duration.zero);
        return {'stopReason': 'end_turn'};
      });

      final seat = await _attach(
        agent,
        nativeSession: const NativeSessionHandle('native-9'),
      );
      expect(resumed, ['native-9']);
      expect(
        (await seat.events.first.timeout(_timeout)).payload,
        isA<ConfigOptionsUpdated>(),
      );
      expect(seat.modelState?.currentValue, 'sonnet');
      expect(
        await seat.signals.first,
        isA<SeatReadySignal>().having(
          (signal) => signal.nativeSessionId,
          'nativeSessionId',
          'native-9',
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final live = seat.events.first;
      await seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'go'));
      expect(
        (await live.timeout(_timeout)).payload,
        const TextDelta('new live turn'),
      );
    },
  );

  test(
    'private subagent updates are published as client notifications',
    () async {
      final agent = MockAgent();
      _initialize(agent);
      agent.connection.onRequest('session/new', (params) async {
        return {'sessionId': 'acp-1'};
      });
      final seat = await _attach(
        agent,
        config: const AcpProtocolConfig(
          sessionCwd: '/work',
          translatePrivateSessionUpdate: _subagentUpdate,
        ),
      );
      final event = seat.events.first;

      agent.connection.notify(
        'session/update',
        params: const {
          'sessionId': 'acp-1',
          'update': {
            'sessionUpdate': 'subagent_spawned',
            'subagentSessionId': 'child-1',
            'name': 'explore',
            '_meta': {
              'cursor': {'toolCallId': 'task-1'},
            },
          },
        },
      );

      final payload = (await event.timeout(_timeout)).payload;
      expect(payload, isA<ClientNotification>());
      final notification = payload as ClientNotification;
      expect(notification.method, 'session/update');
      expect(notification.params['subagentSessionId'], 'child-1');
      expect(notification.params['_meta'], {
        'cursor': {'toolCallId': 'task-1'},
      });
    },
  );

  test('private subagent updates are retained during history replay', () async {
    final agent = MockAgent();
    _initialize(agent, loadSession: true);
    agent.connection.onRequest('session/load', (params) async {
      agent.connection.notify(
        'session/update',
        params: const {
          'sessionId': 'acp-1',
          'update': {
            'sessionUpdate': 'subagent_spawned',
            'subagentSessionId': 'child-1',
          },
        },
      );
      await Future<void>.delayed(Duration.zero);
      return {'configOptions': _config('sonnet')};
    });
    final seat = await _attach(
      agent,
      nativeSession: const NativeSessionHandle('acp-1'),
      config: const AcpProtocolConfig(
        sessionCwd: '/work',
        translatePrivateSessionUpdate: _subagentUpdate,
      ),
    );

    final history = await seat.loadHistory().timeout(_timeout);
    expect(history, hasLength(1));
    final payload = history.single.payload;
    expect(payload, isA<ClientNotification>());
    expect(
      (payload as ClientNotification).params['subagentSessionId'],
      'child-1',
    );
  });

  test('resume discovers cwd from the negotiated session list', () async {
    final agent = MockAgent();
    final resumeCwds = <String>[];
    _initialize(agent, resume: true, listSessions: true);
    agent.connection.onRequest('session/list', (params) async {
      return {
        'sessions': [
          {'sessionId': 'native-9', 'cwd': '/resumed/work'},
        ],
      };
    });
    agent.connection.onRequest('session/resume', (params) async {
      resumeCwds.add((params as Map)['cwd'] as String);
      return {'configOptions': _config('sonnet')};
    });

    await _attach(agent, nativeSession: const NativeSessionHandle('native-9'));
    expect(resumeCwds, ['/resumed/work']);
  });

  test(
    'raw handshake auth retains unknown payload without triggering recovery',
    () async {
      final agent = MockAgent();
      const payload = <String, Object?>{
        'authStatus': {'kind': 'none', 'label': 'Login required'},
        'vendor': {'challenge': 'opaque', 'attempt': 3},
      };
      _initialize(agent);
      agent.connection.onRequest('session/new', (params) async {
        agent.connection.notify('_auth/status_update', params: payload);
        await Future<void>.delayed(Duration.zero);
        return {'sessionId': 'acp-1'};
      });

      final seat = await _attach(agent);
      expect(seat.lastAuthMessage, 'Login required');
      expect(seat.lastAuthStatus?.loggedIn, isFalse);
      expect(seat.lastAuthNotificationPayload, equals(payload));
      final signals = <SeatSignal>[];
      final events = <SeatContentEvent>[];
      final signalSub = seat.signals.listen(signals.add);
      final eventSub = seat.events.listen(events.add);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(signals, [isA<SeatReadySignal>()]);
      expect(events, isEmpty);

      agent.connection.notify(
        '_auth/status_update',
        params: const {
          'authStatus': {'kind': 'account', 'label': 'user@example.test'},
          'vendor': {'scope': 'all'},
        },
      );
      await _waitFor(() => seat.lastAuthStatus?.loggedIn == true);
      expect(seat.lastAuthMessage, 'user@example.test');
      expect(
        seat.lastAuthNotificationPayload,
        equals({
          'authStatus': {'kind': 'account', 'label': 'user@example.test'},
          'vendor': {'scope': 'all'},
        }),
      );
      await signalSub.cancel();
      await eventSub.cancel();
    },
  );
}

const _timeout = Duration(seconds: 2);

Map<String, Object?>? _subagentUpdate(Map<String, Object?> update) {
  final kind = update['sessionUpdate'];
  if (kind != 'subagent_spawned' && kind != 'subagent_state_update') {
    return null;
  }
  return update;
}

void _initialize(
  MockAgent agent, {
  bool loadSession = false,
  bool resume = false,
  bool listSessions = false,
}) {
  agent.connection.onRequest(
    'initialize',
    (params) async => {
      'protocolVersion': 1,
      'agentCapabilities': {
        'loadSession': loadSession,
        if (resume || listSessions)
          'sessionCapabilities': {
            if (resume) 'resume': <String, Object?>{},
            if (listSessions) 'list': <String, Object?>{},
          },
      },
    },
  );
}

List<Object?> _config(String current) => [
  {
    'id': 'model',
    'name': 'Model',
    'type': 'select',
    'category': 'model',
    'currentValue': current,
    'options': [
      {'value': 'sonnet', 'name': 'Sonnet'},
      {'value': 'opus', 'name': 'Opus'},
    ],
  },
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

bool? _replayMarker(Map<String, Object?> meta) {
  return switch (meta['test/replay']) {
    'start' => true,
    'end' => false,
    _ => null,
  };
}

acpd.SessionInfoSessionUpdate _replayMarkerUpdate(String kind) =>
    acpd.SessionInfoSessionUpdate(meta: {'test/replay': kind});

Future<AcpSeatChannel> _attach(
  MockAgent agent, {
  NativeSessionHandle? nativeSession,
  AcpProtocolConfig config = const AcpProtocolConfig(
    sessionCwd: '/work',
    sessionMeta: {'owner': 'test'},
    additionalDirectories: ['/shared'],
  ),
}) async {
  final seat =
      await AcpProtocolDriver(config).attach(
            PairByteChannel(agent.clientTransport),
            ProtocolSessionContext(
              protocol: AgentProtocol.acp,
              launchPlanDigest: 'digest',
              securityPolicy: LaunchSecurityPolicy.ask,
              nativeSession: nativeSession,
            ),
          )
          as AcpSeatChannel;
  addTearDown(() async {
    await seat.close();
    await agent.close();
  });
  return seat;
}

Future<void> _waitFor(bool Function() condition) async {
  final deadline = DateTime.now().add(_timeout);
  while (!condition() && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(Duration.zero);
  }
  expect(condition(), isTrue);
}
