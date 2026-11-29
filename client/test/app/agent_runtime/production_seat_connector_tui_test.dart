import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart'
    show RevisionLaunchPlanResolver;
import 'package:teampilot/services/agent_runtime/production_seat_connector.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart' as api;
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';
import 'package:teampilot_agent_tui/teampilot_agent_tui.dart';
import 'package:teampilot_common/agent_id.dart';

void main() {
  test(
    'TUI connector attaches the prepared channel without opening a PTY',
    () async {
      final preparedChannel = InMemoryByteChannel();
      final surface = _Surface();
      final transport = _UnexpectedTransport();
      final applier = _UnexpectedApplier();
      TuiSeatChannel? attachedChannel;
      ByteChannel? surfaceChannel;
      final plan = _launchPlan();
      final resolver = RevisionLaunchPlanResolver()..register(plan);
      final connector = ProductionSeatConnector(
        registry: AgentRegistry.fromDefinitions([_Definition()]),
        transport: transport,
        launchPlanResolver: resolver,
        planApplier: applier,
        tuiOptionsResolver: (_) => TuiConnectionOptions(
          channel: preparedChannel,
          config: const TuiProtocolConfig(),
          surfaceFactory: (channel) {
            surfaceChannel = channel;
            return surface;
          },
          eventsFactory: (_) => const Stream<TuiProtocolEvent>.empty(),
          onTuiChannel: (channel) => attachedChannel = channel,
        ),
      );

      final channel = await connector.connect(
        _bindingFor(plan, nativeSession: const NativeSessionHandle('native-1')),
      );
      addTearDown(channel.close);

      expect(channel, isA<TuiSeatChannel>());
      expect(attachedChannel, same(channel));
      expect(surfaceChannel, same(preparedChannel));
      expect(transport.openCalls, 0);
      expect(applier.applyCalls, 0);
    },
  );

  test('TUI attach failure closes the prepared channel', () async {
    final preparedChannel = InMemoryByteChannel();
    final plan = _launchPlan();
    final connector = ProductionSeatConnector(
      registry: AgentRegistry.fromDefinitions([_Definition()]),
      transport: _UnexpectedTransport(),
      launchPlanResolver: RevisionLaunchPlanResolver()..register(plan),
      planApplier: _UnexpectedApplier(),
      tuiOptionsResolver: (_) => TuiConnectionOptions(
        channel: preparedChannel,
        config: const TuiProtocolConfig(),
        surfaceFactory: (_) => throw StateError('surface attach failed'),
        eventsFactory: (_) => const Stream<TuiProtocolEvent>.empty(),
      ),
    );

    await expectLater(connector.connect(_bindingFor(plan)), throwsStateError);
    expect(await preparedChannel.exitCode, 0);
  });

  test('TUI connector rejects agents without the package marker', () async {
    final plan = _launchPlan();
    final connector = ProductionSeatConnector(
      registry: AgentRegistry.fromDefinitions([_Definition(packageTui: false)]),
      transport: _UnexpectedTransport(),
      launchPlanResolver: RevisionLaunchPlanResolver()..register(plan),
      planApplier: _UnexpectedApplier(),
      tuiOptionsResolver: (_) => throw StateError('must not resolve options'),
    );

    await expectLater(
      connector.connect(_bindingFor(plan)),
      throwsUnsupportedError,
    );
  });
}

final _workTarget = WorkTargetRef(
  id: 'local',
  kind: WorkTargetKind.local,
  path: '/work',
  pathStyle: PlanPathStyle.posix,
  executable: 'fake',
  configDirectory: '/work',
);

LaunchPlan _launchPlan() => LaunchPlan(
  intent: LaunchIntent(
    agentId: const AgentId('fake'),
    seat: const SeatScope(sessionId: 'session', memberId: 'member'),
    target: _workTarget,
    protocol: AgentProtocol.tui,
    transport: ExecutionTransport.localPty,
    provider: ProviderSelection(id: 'fake'),
    model: const ModelSelection(id: 'fake', providerId: 'fake'),
    security: SecurityPolicyRequest(policy: LaunchSecurityPolicy.fullAccess),
  ),
  spawn: SpawnPlan(
    executable: 'fake',
    arguments: const ['--tui'],
    environment: const {},
    workingDirectory: '/work',
    channelRequirements: const ChannelRequirements(
      requiresPty: true,
      supportsInput: true,
      supportsOutput: true,
      supportsError: true,
    ),
  ),
  config: ApplyPlan(
    workRoot: '/work',
    pathStyle: PlanPathStyle.posix,
    operations: const [],
  ),
  protocol: const ProtocolPlan(protocol: AgentProtocol.tui),
  security: SecurityPlan(policy: LaunchSecurityPolicy.fullAccess),
);

SeatBinding _bindingFor(
  LaunchPlan plan, {
  NativeSessionHandle? nativeSession,
}) => SeatBinding(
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
  nativeSession: nativeSession,
  launchSnapshot: SeatLaunchSnapshot(
    agentId: plan.intent.agentId,
    flavorId: 'fake',
    provider: plan.intent.provider,
    model: plan.intent.model,
    security: plan.intent.security,
  ),
);

final class _Definition implements AgentDefinition {
  _Definition({this.packageTui = true});

  final bool packageTui;

  @override
  AgentId get id => const AgentId('fake');

  @override
  AgentManifest get manifest => AgentManifest(
    engineId: 'fake',
    flavorId: 'default',
    supportedAgentVersions: const {'1'},
    supportedProtocols: const {AgentProtocol.tui},
    supportedTransports: const {ExecutionTransport.localPty},
    compatibleLaunches: {
      ProtocolTransportPair(
        protocol: AgentProtocol.tui,
        transport: ExecutionTransport.localPty,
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
    if (packageTui) const _PackageTuiCapability(),
    StaticProtocolCapability(AgentProtocol.tui),
    StaticTransportCapability({
      ProtocolTransportPair(
        protocol: AgentProtocol.tui,
        transport: ExecutionTransport.localPty,
      ),
    }),
  ];
}

final class _PackageTuiCapability implements api.PackageTuiExecutionCapability {
  const _PackageTuiCapability();
}

final class _UnexpectedTransport implements ByteTransport {
  int openCalls = 0;

  @override
  Future<ByteChannel> open(SpawnPlan plan) async {
    openCalls++;
    throw StateError('prepared TUI channels must not open another process');
  }
}

final class _UnexpectedApplier implements PlanApplier {
  int applyCalls = 0;

  @override
  Future<ApplyResult> apply(ApplyPlan plan) async {
    applyCalls++;
    throw StateError('prepared TUI launch config is already applied');
  }
}

final class _Surface implements TuiSurface {
  @override
  final TuiGrid grid = const _Grid();

  @override
  void feed(List<int> bytes) {}

  @override
  Future<void> sync() async {}

  @override
  Future<void> painted({required Duration timeout}) async {}
}

final class _Grid implements TuiGrid {
  const _Grid();

  @override
  int get rows => 1;

  @override
  int get columns => 1;

  @override
  int get cursorRow => 0;

  @override
  int codepointAt(int row, int col) => 0x20;

  @override
  int flagsAt(int row, int col) => 0;
}
