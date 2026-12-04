import 'dart:async';

import 'package:acpd/acpd.dart' as acpd;
import 'package:acpd_test/acpd_test.dart';
import 'package:teampilot_agent_acp/teampilot_agent_acp.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:test/test.dart';

import 'support/pair_byte_channel.dart';

void main() {
  test(
    'attach negotiates initialize authenticate and session/new then signals ready',
    () async {
      final agent = MockAgent();
      final authCalls = <String>[];
      agent.connection.onRequest(
        'initialize',
        (params) async => {
          'protocolVersion': 1,
          'authMethods': [
            {'id': 'login', 'name': 'Login'},
          ],
        },
      );
      agent.connection.onRequest('authenticate', (params) async {
        authCalls.add((params as Map)['methodId'] as String);
        return <String, Object?>{};
      });
      agent.connection.onRequest('session/new', (params) async {
        expect((params as Map)['cwd'], '/work');
        return {'sessionId': 'acp-1'};
      });

      final channel = PairByteChannel(agent.clientTransport);
      final seat = await AcpProtocolDriver(
        const AcpProtocolConfig(
          sessionCwd: '/work',
          authenticateMethodId: 'login',
        ),
      ).attach(channel, _context());

      expect(authCalls, ['login']);
      expect(
        await seat.signals.first,
        isA<SeatReadySignal>().having(
          (signal) => signal.nativeSessionId,
          'nativeSessionId',
          'acp-1',
        ),
      );

      await seat.close();
      await agent.close();
    },
  );

  test(
    'initialize places extensions beside fs and meta under clientCapabilities',
    () async {
      final agent = MockAgent();
      Map<String, Object?>? capabilities;
      agent.connection.onRequest('initialize', (params) async {
        capabilities =
            (params as Map)['clientCapabilities'] as Map<String, Object?>;
        return {'protocolVersion': 1};
      });
      agent.connection.onRequest(
        'session/new',
        (params) async => {'sessionId': 'acp-1'},
      );

      final channel = PairByteChannel(agent.clientTransport);
      final seat = await AcpProtocolDriver(
        const AcpProtocolConfig(
          sessionCwd: '/work',
          clientCapabilitiesMeta: {'metaKey': true},
          clientCapabilitiesExtensions: {'subagents': <String, Object?>{}},
        ),
      ).attach(channel, _context());

      expect(capabilities?['subagents'], <String, Object?>{});
      expect(capabilities?['_meta'], {'metaKey': true});

      await seat.close();
      await agent.close();
    },
  );

  test('native session handle resumes when load is not advertised', () async {
    final agent = MockAgent();
    final resumed = <Object?>[];
    agent.connection.onRequest(
      'initialize',
      (params) async => {
        'protocolVersion': 1,
        'agentCapabilities': {
          'loadSession': false,
          'sessionCapabilities': {'resume': {}},
        },
      },
    );
    agent.connection.onRequest('session/resume', (params) async {
      resumed.add((params as Map)['sessionId']);
      return <String, Object?>{};
    });

    final channel = PairByteChannel(agent.clientTransport);
    final seat =
        await AcpProtocolDriver(
          const AcpProtocolConfig(sessionCwd: '/work'),
        ).attach(
          channel,
          _context(nativeSession: const NativeSessionHandle('native-9')),
        );

    expect(resumed, ['native-9']);
    expect(
      await seat.signals.first,
      isA<SeatReadySignal>().having(
        (signal) => signal.nativeSessionId,
        'nativeSessionId',
        'native-9',
      ),
    );

    await seat.close();
    await agent.close();
  });

  test(
    'native session handle with no load or resume support is rejected',
    () async {
      final agent = MockAgent();
      agent.connection.onRequest(
        'initialize',
        (params) async => {'protocolVersion': 1},
      );

      final channel = PairByteChannel(agent.clientTransport);
      await expectLater(
        AcpProtocolDriver(const AcpProtocolConfig()).attach(
          channel,
          _context(nativeSession: const NativeSessionHandle('native-x')),
        ),
        throwsA(isA<AcpProtocolException>()),
      );

      await agent.close();
    },
  );

  test(
    'auth required during attach returns a channel with a buffered signal',
    () async {
      final agent = MockAgent();
      agent.connection.onRequest('initialize', (params) async {
        throw acpd.RpcError.fromCode(acpd.ErrorCode.authRequired);
      });

      final channel = PairByteChannel(agent.clientTransport);
      final seat = await AcpProtocolDriver(
        const AcpProtocolConfig(sessionCwd: '/work'),
      ).attach(channel, _context());

      expect(await seat.signals.first, isA<AuthRequiredSignal>());

      await seat.close();
      await agent.close();
    },
  );

  test(
    'exit and transport EOF emit closed and connection-lost signals',
    () async {
      final agent = MockAgent();
      agent.connection.onRequest(
        'initialize',
        (params) async => {'protocolVersion': 1},
      );
      agent.connection.onRequest(
        'session/new',
        (params) async => {'sessionId': 'acp-1'},
      );

      final channel = PairByteChannel(agent.clientTransport);
      final seat = await AcpProtocolDriver(
        const AcpProtocolConfig(sessionCwd: '/work'),
      ).attach(channel, _context());
      final signals = <SeatSignal>[];
      final sub = seat.signals.listen(signals.add);
      await Future<void>.delayed(Duration.zero);
      expect(
        signals,
        contains(
          isA<SeatReadySignal>().having(
            (signal) => signal.nativeSessionId,
            'nativeSessionId',
            'acp-1',
          ),
        ),
      );

      channel.finish(3);
      await Future<void>.delayed(Duration.zero);
      expect(signals, contains(isA<SeatClosedSignal>()));

      // Closing the whole mock agent closes both halves of the in-memory pair,
      // so the byte channel sees transport EOF and the seat reports the loss.
      await agent.close();
      await Future<void>.delayed(Duration.zero);
      expect(signals, contains(isA<ConnectionLostSignal>()));

      await sub.cancel();
      await seat.close();
      await agent.close();
    },
  );

  test('a v2 initialize response fails with a readable version error', () async {
    final agent = MockAgent();
    agent.connection.onRequest(
      'initialize',
      (params) async => {'protocolVersion': 2},
    );
    final channel = PairByteChannel(agent.clientTransport);

    await expectLater(
      AcpProtocolDriver(
        const AcpProtocolConfig(sessionCwd: '/work'),
      ).attach(channel, _context()),
      throwsA(
        isA<AcpUnsupportedProtocolVersion>().having(
          (error) => error.version,
          'version',
          2,
        ),
      ),
    );

    await agent.close();
  });
}

ProtocolSessionContext _context({NativeSessionHandle? nativeSession}) =>
    ProtocolSessionContext(
      protocol: AgentProtocol.acp,
      launchPlanDigest: 'digest',
      securityPolicy: LaunchSecurityPolicy.fullAccess,
      nativeSession: nativeSession,
    );
