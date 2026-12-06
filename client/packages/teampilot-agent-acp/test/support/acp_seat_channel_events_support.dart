import 'package:acpd/acpd.dart' as acpd;
import 'package:acpd_test/acpd_test.dart';
import 'package:teampilot_agent_acp/teampilot_agent_acp.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:test/test.dart';

import 'pair_byte_channel.dart';

List<SeatContentEvent> decodeNotification(
  String method,
  Map<String, Object?> params,
) => [
  SeatContentEvent(
    payload: ClientNotification(method: method, params: params),
  ),
];

Map<String, Object?> encodeNotificationAck(
  String method,
  Map<String, Object?> params,
) => {
  'outcome': {'outcome': 'accepted', 'todos': params['todos']},
};

String? translateStopMeta(String reason, Map<String, Object?> meta) =>
    reason == 'refusal' ? meta['agent/error'] as String? : null;

bool isAuthRequiredStop(String message) => message == 'Sign in to continue';

String? translateOutOfTurn(Map<String, Object?> update) =>
    update['sessionUpdate'] == 'session_end' ? 'end_turn' : null;

const testTimeout = Duration(seconds: 2);

Future<void> waitFor(bool Function() condition) async {
  final deadline = DateTime.now().add(testTimeout);
  while (!condition() && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(Duration.zero);
  }
  expect(condition(), isTrue);
}

void registerHandshake(MockAgent agent) {
  agent.connection.onRequest(
    'initialize',
    (params) async => {'protocolVersion': 1},
  );
  agent.connection.onRequest(
    'session/new',
    (params) async => {'sessionId': 'acp-1'},
  );
}

Future<AcpSeatChannel> attach(
  MockAgent agent, {
  AcpProtocolConfig config = const AcpProtocolConfig(sessionCwd: '/work'),
  LaunchSecurityPolicy securityPolicy = LaunchSecurityPolicy.ask,
}) async {
  final seat =
      await AcpProtocolDriver(config).attach(
            PairByteChannel(agent.clientTransport),
            ProtocolSessionContext(
              protocol: AgentProtocol.acp,
              launchPlanDigest: 'digest',
              securityPolicy: securityPolicy,
            ),
          )
          as AcpSeatChannel;
  addTearDown(() async {
    await seat.close();
    await agent.close();
  });
  return seat;
}

acpd.SessionUpdateNotification notification(acpd.SessionUpdate update) =>
    acpd.SessionUpdateNotification(sessionId: 'acp-1', update: update);

acpd.ContentChunk chunk(
  acpd.ContentBlock content, {
  Map<String, Object?> meta = const {},
}) => acpd.ContentChunk(content: content, meta: meta);
