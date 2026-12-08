import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:acpd/acpd.dart' as acpd;
import 'package:acpd_test/acpd_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart'
    show RevisionLaunchPlanResolver;
import 'package:teampilot/services/agent_runtime/production_seat_connector.dart';
import 'package:teampilot/services/acp/acp_frame_logger.dart';
import 'package:teampilot_agent_acp/teampilot_agent_acp.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart' as api;
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

void main() {
  test(
    'ACP connector retries rejected launch flags with an isolated plan',
    () async {
      final rejected = MockAgent();
      final rejectedInitialize = Completer<Map<String, Object?>>();
      _registerHandshake(rejected, response: rejectedInitialize.future);
      final accepted = MockAgent();
      _registerHandshake(accepted);
      accepted.connection.onRequest(
        'session/new',
        (params) async => {'sessionId': 'native-1'},
      );
      final rejectedChannel = _PairChannel(rejected.clientTransport);
      final acceptedChannel = _PairChannel(accepted.clientTransport);
      final transport = _Transport([rejectedChannel, acceptedChannel]);
      final plan = _launchPlan(arguments: const ['--rejected']);
      final connector = ProductionSeatConnector(
        registry: AgentRegistry.fromDefinitions([const _Definition()]),
        transport: transport,
        launchPlanResolver: RevisionLaunchPlanResolver()..register(plan),
        planApplier: const _Applier(),
        acpOptionsResolver: (_) => const AcpConnectionOptions(
          config: AcpProtocolConfig(sessionCwd: '/work'),
        ),
      );
      addTearDown(rejected.close);
      addTearDown(accepted.close);
      Timer(const Duration(milliseconds: 20), () => rejectedChannel.finish(2));

      final channel = await connector.connect(_bindingFor(plan));
      addTearDown(channel.close);

      expect(channel, isA<AcpSeatChannel>());
      expect(transport.arguments, [
        ['--rejected'],
        ['--accepted'],
      ]);
      expect(plan.spawn.arguments, ['--rejected']);
      expect(await channel.signals.first, isA<SeatReadySignal>());
    },
  );

  test('ACP connector taps frames into the supplied logger', () async {
    final agent = MockAgent();
    _registerHandshake(agent);
    agent.connection.onRequest(
      'session/new',
      (params) async => {'sessionId': 'native-1'},
    );
    final channel = _PairChannel(agent.clientTransport);
    final logger = AcpFrameLogger(mirrorToLog: true);
    final plan = _launchPlan(arguments: const ['--rejected']);
    final connector = ProductionSeatConnector(
      registry: AgentRegistry.fromDefinitions([const _Definition()]),
      transport: _Transport([channel]),
      launchPlanResolver: RevisionLaunchPlanResolver()..register(plan),
      planApplier: const _Applier(),
      acpOptionsResolver: (_) => AcpConnectionOptions(
        config: const AcpProtocolConfig(sessionCwd: '/work'),
        frameLogger: logger,
      ),
    );
    addTearDown(agent.close);

    final seat = await connector.connect(_bindingFor(plan));
    addTearDown(seat.close);
    expect(await seat.signals.first, isA<SeatReadySignal>());

    expect(logger.snapshot(direction: AcpFrameDirection.outgoing), isNotEmpty);
    expect(logger.snapshot(direction: AcpFrameDirection.incoming), isNotEmpty);
  });

  test('ACP connector does not retry non-flag handshake failures', () async {
    final agent = MockAgent();
    _registerHandshake(agent);
    agent.connection.onRequest(
      'session/new',
      (params) async => throw acpd.RpcError(
        code: acpd.ErrorCode.internalError.code,
        message: 'handshake failed',
      ),
    );
    final channel = _PairChannel(agent.clientTransport);
    final transport = _Transport([channel]);
    final plan = _launchPlan(arguments: const ['--rejected']);
    final connector = ProductionSeatConnector(
      registry: AgentRegistry.fromDefinitions([const _Definition()]),
      transport: transport,
      launchPlanResolver: RevisionLaunchPlanResolver()..register(plan),
      planApplier: const _Applier(),
      acpOptionsResolver: (_) => const AcpConnectionOptions(
        config: AcpProtocolConfig(sessionCwd: '/work'),
      ),
    );
    addTearDown(agent.close);

    await expectLater(
      connector.connect(_bindingFor(plan)),
      throwsA(isA<acpd.RpcError>()),
    );
    expect(transport.arguments, [
      ['--rejected'],
    ]);
  });
}

void _registerHandshake(
  MockAgent agent, {
  Future<Map<String, Object?>>? response,
}) {
  agent.connection.onRequest(
    'initialize',
    (params) async =>
        response ??
        {'protocolVersion': 1, 'agentCapabilities': const <String, Object?>{}},
  );
}

final _target = WorkTargetRef(
  id: 'local',
  kind: WorkTargetKind.local,
  path: '/work',
  executable: 'fake',
  configDirectory: '/work',
);

LaunchPlan _launchPlan({required List<String> arguments}) => LaunchPlan(
  intent: LaunchIntent(
    agentId: const AgentId('fake'),
    seat: const SeatScope(sessionId: 'session', memberId: 'member'),
    target: _target,
    protocol: AgentProtocol.acp,
    transport: ExecutionTransport.localPipe,
    provider: ProviderSelection(id: 'fake'),
    model: const ModelSelection(id: 'fake', providerId: 'fake'),
    security: SecurityPolicyRequest(policy: LaunchSecurityPolicy.ask),
  ),
  spawn: SpawnPlan(
    executable: 'fake',
    arguments: arguments,
    environment: const {},
    workingDirectory: '/work',
    channelRequirements: const ChannelRequirements(
      requiresPty: false,
      supportsInput: true,
      supportsOutput: true,
      supportsError: true,
    ),
  ),
  config: ApplyPlan(
    workRoot: RootedPath.inPlane('/work', addressing: PathAddressing.posix),
    operations: const [],
  ),
  protocol: const ProtocolPlan(protocol: AgentProtocol.acp),
  security: SecurityPlan(policy: LaunchSecurityPolicy.ask),
);

SeatBinding _bindingFor(LaunchPlan plan) => SeatBinding(
  agentId: plan.intent.agentId,
  environment: const EnvironmentRevision(
    planeId: 'home',
    revision: 1,
    rootIdentity: '/test-home',
  ),
  workTarget: plan.intent.target,
  protocol: plan.intent.protocol,
  transport: plan.intent.transport,
  launchPlanDigest: plan.digest,
  securityPolicy: plan.security.policy,
  launchSnapshot: SeatLaunchSnapshot(
    agentId: plan.intent.agentId,
    flavorId: 'fake',
    provider: plan.intent.provider,
    model: plan.intent.model,
    security: plan.intent.security,
  ),
);

final class _Definition implements AgentDefinition {
  const _Definition();

  @override
  AgentId get id => const AgentId('fake');

  @override
  AgentManifest get manifest => AgentManifest(
    engineId: 'fake',
    flavorId: 'default',
    supportedAgentVersions: const {'1'},
    supportedProtocols: const {AgentProtocol.acp},
    supportedTransports: const {ExecutionTransport.localPipe},
    compatibleLaunches: {
      ProtocolTransportPair(
        protocol: AgentProtocol.acp,
        transport: ExecutionTransport.localPipe,
      ),
    },
    requiredPorts: const {},
    capabilities: const [],
    metadata: const AgentMetadata(
      displayName: 'Fake',
      icon: 'fake.svg',
      usageCategory: 'test',
    ),
  );

  @override
  List<AgentCapability> get capabilities => [
    const _Capability(),
    StaticProtocolCapability(AgentProtocol.acp),
    StaticTransportCapability({
      ProtocolTransportPair(
        protocol: AgentProtocol.acp,
        transport: ExecutionTransport.localPipe,
      ),
    }),
  ];
}

final class _Capability
    implements api.AcpCapability, api.PackageAcpExecutionCapability {
  const _Capability();

  @override
  Duration get startupTimeout => const Duration(seconds: 2);

  @override
  String agentExecutable(String cliExecutable) => cliExecutable;

  @override
  List<List<String>> launchArgCandidates(String executable) => [
    [executable, '--rejected'],
    [executable, '--accepted'],
  ];

  @override
  api.AcpAgentTranslator get translator => const _Translator();

  @override
  String? get authenticateMethodId => null;

  @override
  Future<String?> resolveAuthenticateMethodId(Map<String, String> env) async =>
      null;

  @override
  bool get forwardSessionNewMcpServers => false;

  @override
  bool get supportsAdditionalDirectories => true;

  @override
  bool get supportsInPlaceSessionLoad => false;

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
  const _Translator();

  @override
  List<String> get flagCandidates => const [];

  @override
  List<String> get blockingClientMethods => const [];

  @override
  List<String> get notificationClientMethods => const [];

  @override
  String translateStopError(Object error, {required bool suppressAbort}) =>
      error.toString();
}

final class _Transport implements ByteTransport {
  _Transport(this.channels);

  final List<_PairChannel> channels;
  final arguments = <List<String>>[];
  int _index = 0;

  @override
  Future<ByteChannel> open(SpawnPlan plan) async {
    arguments.add(List<String>.of(plan.arguments));
    return channels[_index++];
  }
}

final class _Applier implements PlanApplier {
  const _Applier();

  @override
  Future<ApplyResult> apply(ApplyPlan plan) async =>
      ApplyResult(status: ApplyStatus.completed);
}

final class _PairChannel implements ByteChannel {
  _PairChannel(this._peer) {
    _sub = _peer.incoming.listen((frame) {
      if (!_input.isClosed) {
        _input.add(Uint8List.fromList(utf8.encode(frame.toLine())));
      }
    });
  }

  final acpd.Transport _peer;
  late final StreamSubscription<acpd.TransportFrame> _sub;
  final _input = StreamController<Uint8List>.broadcast();
  final _stderr = StreamController<Uint8List>.broadcast();
  final _exit = Completer<int>();
  bool _closed = false;

  @override
  Stream<Uint8List> get input => _input.stream;

  @override
  Stream<Uint8List> get stderr => _stderr.stream;

  @override
  Future<int> get exitCode => _exit.future;

  @override
  void write(Uint8List data) {
    if (!_closed) _peer.send(acpd.decodeFrame(utf8.decode(data)));
  }

  void finish(int code) {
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
    await _stderr.close();
    finish(0);
  }
}
