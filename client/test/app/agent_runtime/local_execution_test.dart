import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot/services/io/local_filesystem.dart';
import 'package:teampilot/services/agent_runtime/headless_launch_plan.dart';
import 'package:teampilot/services/agent_runtime/local_execution.dart';
import 'package:teampilot/services/agent_runtime/production_seat_connector.dart';
import 'package:teampilot/services/host/agent_runtime_host_adapters.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart' as api;
import 'package:teampilot_agent_acp/teampilot_agent_acp.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    hide RuntimeEventIngress;
import 'package:teampilot_agent_headless/teampilot_agent_headless.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';
import 'package:teampilot_agent_tui/teampilot_agent_tui.dart';

import '../../support/in_memory_filesystem.dart';

void main() {
  late Directory directory;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('tp-local-execution-');
  });

  tearDown(() async {
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  test(
    'FilesystemApplyJournalStore journals over the plane filesystem',
    () async {
      // Remote home planes have no local disk; the journal must live on the
      // plane fs, not in a dart:io path under the remote home.
      final fs = InMemoryFilesystem();
      final store = FilesystemApplyJournalStore(
        fs,
        '/plane/runtime-apply-journal',
      );
      await store.append(
        'plan-key',
        ApplyJournalEntry(
          planDigest: 'digest',
          operationId: 'op-1',
          completed: true,
          path: 'config/x',
          resultSha256: 'abc',
        ),
      );

      final entries = await store.read('plan-key');
      expect(entries, hasLength(1));
      expect(entries.single.operationId, 'op-1');
      expect(entries.single.completed, isTrue);
      expect(entries.single.path, 'config/x');
      expect(await store.runExclusive('plan-key', () async => 7), 7);
      expect(
        fs.byteFiles.keys.any(
          (k) => k.startsWith('/plane/runtime-apply-journal/'),
        ),
        isTrue,
      );
    },
  );

  test('local transport starts a real process and transfers bytes', () async {
    final script = File(p.join(directory.path, 'echo.dart'));
    await script.writeAsString('''
import 'dart:convert';
import 'dart:io';

Future<void> main() async {
  final input = await utf8.decoder.bind(stdin).join();
  stdout.write(input.toUpperCase());
}
''');
    final transport = LocalProcessByteTransport(
      LocalAgentProcessStarter(includeParentEnvironment: true),
    );
    final channel = await transport.open(
      SpawnPlan(
        executable: 'dart',
        arguments: [script.path],
        environment: const {},
        workingDirectory: directory.path,
        channelRequirements: const ChannelRequirements(
          requiresPty: false,
          supportsInput: true,
          supportsOutput: true,
          supportsError: true,
        ),
      ),
    );
    addTearDown(channel.close);

    expect((channel as ProcessBackedByteChannel).pid, greaterThan(0));

    channel.write(Uint8List.fromList(utf8.encode('hello')));
    await channel.closeInput();
    await channel.closeInput();

    expect(await utf8.decoder.bind(channel.input).join(), 'HELLO');
    expect(await channel.exitCode, 0);
  });

  test(
    'apply journal persists entries and serializes critical sections',
    () async {
      final store = FileApplyJournalStore(p.join(directory.path, 'journal'));
      const entry = ApplyJournalEntry(
        planDigest: 'plan',
        operationId: 'operation',
        completed: true,
      );
      await store.append('key', entry);
      expect(await store.read('key'), [entry]);

      var active = 0;
      var maximum = 0;
      await Future.wait([
        for (var index = 0; index < 10; index++)
          store.runExclusive('key', () async {
            active++;
            if (active > maximum) maximum = active;
            await Future<void>.delayed(const Duration(milliseconds: 2));
            active--;
          }),
      ]);
      expect(maximum, 1);
    },
  );

  test('headless options are isolated by environment revision', () {
    const oldEnvironment = EnvironmentRevision(
      planeId: 'home',
      revision: 1,
      rootIdentity: '/test-home',
    );
    const newEnvironment = EnvironmentRevision(
      planeId: 'home',
      revision: 2,
      rootIdentity: '/test-home',
    );
    const oldOptions = HeadlessConnectionOptions(timeout: Duration(seconds: 1));
    const newOptions = HeadlessConnectionOptions(timeout: Duration(seconds: 2));
    final registry = HeadlessConnectionRegistry();

    registry.register('plan', oldEnvironment, oldOptions);
    expect(
      () => registry.resolve(
        _binding(launchPlanDigest: 'plan', environment: newEnvironment),
      ),
      throwsStateError,
    );

    registry.register('plan', newEnvironment, newOptions);
    expect(
      registry.resolve(
        _binding(launchPlanDigest: 'plan', environment: newEnvironment),
      ),
      same(newOptions),
    );
    registry.unregister('plan', oldEnvironment);
    expect(
      registry.resolve(
        _binding(launchPlanDigest: 'plan', environment: newEnvironment),
      ),
      same(newOptions),
    );
    expect(
      () => registry.resolve(
        _binding(launchPlanDigest: 'plan', environment: oldEnvironment),
      ),
      throwsStateError,
    );

    registry.unregister('plan', newEnvironment);
    expect(
      () => registry.resolve(
        _binding(launchPlanDigest: 'plan', environment: newEnvironment),
      ),
      throwsStateError,
    );
  });

  test('ACP options are isolated by environment revision', () {
    const oldEnvironment = EnvironmentRevision(
      planeId: 'home',
      revision: 1,
      rootIdentity: '/test-home',
    );
    const newEnvironment = EnvironmentRevision(
      planeId: 'home',
      revision: 2,
      rootIdentity: '/test-home',
    );
    const oldOptions = AcpConnectionOptions(
      config: AcpProtocolConfig(clientName: 'old'),
    );
    const newOptions = AcpConnectionOptions(
      config: AcpProtocolConfig(clientName: 'new'),
    );
    final registry = AcpConnectionRegistry();

    registry.register('plan', oldEnvironment, oldOptions);
    expect(
      () => registry.resolve(
        _binding(launchPlanDigest: 'plan', environment: newEnvironment),
      ),
      throwsStateError,
    );

    registry.register('plan', newEnvironment, newOptions);
    expect(
      registry.resolve(
        _binding(launchPlanDigest: 'plan', environment: newEnvironment),
      ),
      same(newOptions),
    );
    registry.unregister('plan', oldEnvironment);
    expect(
      registry.resolve(
        _binding(launchPlanDigest: 'plan', environment: newEnvironment),
      ),
      same(newOptions),
    );
    expect(
      () => registry.resolve(
        _binding(launchPlanDigest: 'plan', environment: oldEnvironment),
      ),
      throwsStateError,
    );

    registry.unregister('plan', newEnvironment);
    expect(
      () => registry.resolve(
        _binding(launchPlanDigest: 'plan', environment: newEnvironment),
      ),
      throwsStateError,
    );
  });

  test('TUI options are isolated by environment revision', () {
    const oldEnvironment = EnvironmentRevision(
      planeId: 'home',
      revision: 1,
      rootIdentity: '/test-home',
    );
    const newEnvironment = EnvironmentRevision(
      planeId: 'home',
      revision: 2,
      rootIdentity: '/test-home',
    );
    final oldOptions = _tuiOptions(InMemoryByteChannel());
    final newOptions = _tuiOptions(InMemoryByteChannel());
    final registry = TuiConnectionRegistry();

    registry.register('plan', oldEnvironment, oldOptions);
    expect(
      () => registry.resolve(
        _binding(launchPlanDigest: 'plan', environment: newEnvironment),
      ),
      throwsStateError,
    );

    registry.register('plan', newEnvironment, newOptions);
    expect(
      registry.resolve(
        _binding(launchPlanDigest: 'plan', environment: newEnvironment),
      ),
      same(newOptions),
    );
    registry.unregister('plan', oldEnvironment);
    expect(
      registry.resolve(
        _binding(launchPlanDigest: 'plan', environment: newEnvironment),
      ),
      same(newOptions),
    );
    expect(
      () => registry.resolve(
        _binding(launchPlanDigest: 'plan', environment: oldEnvironment),
      ),
      throwsStateError,
    );

    registry.unregister('plan', newEnvironment);
    expect(
      () => registry.resolve(
        _binding(launchPlanDigest: 'plan', environment: newEnvironment),
      ),
      throwsStateError,
    );
  });

  test(
    'headless launch plan applies config and carries provisioning env',
    () async {
      final capability = _HeadlessCapability();
      final registry = AgentRegistry.fromDefinitions([_Definition(capability)]);
      final builder = HeadlessLaunchPlanBuilder(
        registry: registry,
        fileSystem: LocalFilesystem(),
        launchPermissionPolicy: const LocalLaunchPermissionPolicy(),
      );
      final plan = await builder.build(
        capability: capability,
        context: api.HeadlessLaunchContext(
          prompt: 'hello',
          model: 'fake',
          effort: '',
          configDir: directory.path,
        ),
        provision: api.HeadlessProvisionResult(
          extraEnvironment: {'TOKEN': 'secret'},
        ),
        executable: 'dart',
        environment: EnvironmentRevision(
          planeId: 'home',
          revision: 1,
          rootIdentity: directory.path,
        ),
        agentId: const AgentId('fake'),
        sessionId: 'session',
        securityPolicy: LaunchSecurityPolicy.fullAccess,
      );
      final applier = LocalPlanApplier(
        fileSystem: LocalFilesystem(),
        codec: const DartConfigFormatCodec(),
        stepRunner: const RejectingArtifactStepRunner(),
        journal: FileApplyJournalStore(p.join(directory.path, 'apply')),
        namespace: 'test',
      );

      await applier.apply(plan.config as ApplyPlan);

      expect(plan.spawn.executable, 'dart');
      expect(plan.spawn.environment, {'TOKEN': 'secret'});
      expect(
        await File(p.join(directory.path, 'config.json')).readAsString(),
        '{}',
      );
    },
  );

  test('production connector executes one real headless seat', () async {
    final script = File(p.join(directory.path, 'headless.dart'));
    await script.writeAsString('''
import 'dart:convert';
import 'dart:io';

Future<void> main() async {
  final input = await utf8.decoder.bind(stdin).join();
  stdout.writeln(jsonEncode({'result': 'answer: \$input'}));
}
''');
    final capability = _HeadlessCapability();
    final registry = AgentRegistry.fromDefinitions([_Definition(capability)]);
    final plan = _launchPlan(directory.path, script.path);
    final resolver = RevisionLaunchPlanResolver()..register(plan);
    final applier = LocalPlanApplier(
      fileSystem: LocalFilesystem(),
      codec: const DartConfigFormatCodec(),
      stepRunner: const RejectingArtifactStepRunner(),
      journal: FileApplyJournalStore(p.join(directory.path, 'apply')),
      namespace: 'test',
    );
    HeadlessSeatChannel? headlessChannel;
    final connector = ProductionSeatConnector(
      registry: registry,
      transport: LocalProcessByteTransport(
        LocalAgentProcessStarter(includeParentEnvironment: true),
      ),
      launchPlanResolver: resolver,
      planApplier: applier,
      options: HeadlessConnectionOptions(
        timeout: const Duration(seconds: 10),
        onHeadlessChannel: (channel) => headlessChannel = channel,
      ),
    );
    final ingress = RuntimeEventIngress(
      journal: _MemoryJournal(),
      publisher: BroadcastEventPublisher(),
      idGenerator: _Ids().next,
      clock: () => DateTime.utc(2026, 11, 27),
    );
    final seat = SeatRuntime(
      binding: _bindingFor(plan),
      seat: const SeatRef(sessionId: 'session', memberId: 'headless'),
      connector: connector,
      recovery: _Recovery(),
      logger: _Logger(),
      eventIngress: ingress,
      clock: () => DateTime.utc(2026, 11, 27),
      idGenerator: _Ids().next,
    );
    addTearDown(seat.dispose);
    addTearDown(ingress.close);

    await seat.start();
    await _waitFor(() => seat.snapshot.lifecycle == SeatLifecycleState.ready);
    final receipt = await seat.submitPrompt(
      const PromptRequest(
        seat: SeatRef(sessionId: 'session', memberId: 'headless'),
        text: 'hello',
        idempotencyKey: 'delivery',
      ),
    );

    expect(receipt.state, PromptDeliveryState.completed);
    expect(seat.snapshot.turn, TurnState.completed);
    expect(headlessChannel?.result?.text, 'answer: hello');
    expect(headlessChannel?.result?.exitCode, 0);
  }, timeout: const Timeout(Duration(minutes: 1)));
}

Future<void> _waitFor(bool Function() predicate) async {
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  while (!predicate() && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
  expect(predicate(), isTrue);
}

final class _Definition implements AgentDefinition {
  _Definition(this._capability);

  final api.HeadlessCapability _capability;

  @override
  AgentId get id => const AgentId('fake');

  @override
  AgentManifest get manifest => AgentManifest(
    engineId: 'fake',
    flavorId: 'default',
    supportedAgentVersions: const {'1'},
    supportedProtocols: const {AgentProtocol.headless},
    supportedTransports: const {ExecutionTransport.localPipe},
    compatibleLaunches: {
      ProtocolTransportPair(
        protocol: AgentProtocol.headless,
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
    _capability,
    const api.FullAccessOnlyCliLaunchSecurityCapability(),
    StaticProtocolCapability(AgentProtocol.headless),
    StaticTransportCapability({
      ProtocolTransportPair(
        protocol: AgentProtocol.headless,
        transport: ExecutionTransport.localPipe,
      ),
    }),
  ];
}

final class _HeadlessCapability implements api.HeadlessCapability {
  @override
  bool get isSupported => true;
  @override
  bool get supportsStreaming => true;
  @override
  bool get supportsPromptStdin => true;
  @override
  String get executable => 'fake';
  @override
  Map<String, String> buildEnvironment(api.HeadlessLaunchContext context) =>
      const {};
  @override
  Iterable<api.CliLaunchArgContribution> buildHeadlessLaunchArgs(
    api.HeadlessLaunchContext context,
  ) => const [];
  @override
  List<api.HeadlessConfigFile> configFiles(api.HeadlessLaunchContext context) =>
      const [
        api.HeadlessConfigFile(relativePath: 'config.json', contents: '{}'),
      ];
  @override
  String extractText(ProcessResult result) {
    final json = jsonDecode(result.stdout as String) as Map<String, Object?>;
    return json['result']! as String;
  }

  @override
  String? streamResultText(String line) {
    final json = jsonDecode(line) as Map<String, Object?>;
    return json['result'] as String?;
  }

  @override
  Future<api.HeadlessProvisionResult> provision(
    api.HeadlessLaunchContext context,
  ) async => const api.HeadlessProvisionResult();
}

LaunchPlan _launchPlan(String workRoot, String script) {
  return LaunchPlan(
    intent: LaunchIntent(
      agentId: const AgentId('fake'),
      seat: const SeatScope(sessionId: 'session', memberId: 'headless'),
      target: WorkTargetRef(
        id: 'local',
        kind: WorkTargetKind.local,
        path: workRoot,
        executable: 'dart',
        configDirectory: workRoot,
      ),
      protocol: AgentProtocol.headless,
      transport: ExecutionTransport.localPipe,
      provider: ProviderSelection(id: 'fake'),
      model: ModelSelection(id: 'fake'),
      security: SecurityPolicyRequest(policy: LaunchSecurityPolicy.fullAccess),
    ),
    spawn: SpawnPlan(
      executable: 'dart',
      arguments: [script],
      environment: const {},
      workingDirectory: workRoot,
      channelRequirements: const ChannelRequirements(
        requiresPty: false,
        supportsInput: true,
        supportsOutput: true,
        supportsError: true,
      ),
    ),
    config: ApplyPlan(
      workRoot: RootedPath.inPlane(
        workRoot,
        addressing: Platform.isWindows
            ? PathAddressing.windows
            : PathAddressing.posix,
      ),
      operations: const [],
    ),
    protocol: ProtocolPlan(protocol: AgentProtocol.headless),
    security: SecurityPlan(policy: LaunchSecurityPolicy.fullAccess),
  );
}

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
    flavorId: 'default',
    provider: plan.intent.provider,
    model: plan.intent.model,
    security: plan.intent.security,
  ),
);

SeatBinding _binding({
  required String launchPlanDigest,
  EnvironmentRevision environment = const EnvironmentRevision(
    planeId: 'home',
    revision: 1,
    rootIdentity: '/test-home',
  ),
}) => SeatBinding(
  agentId: const AgentId('fake'),
  environment: environment,
  workTarget: WorkTargetRef(
    id: 'local',
    kind: WorkTargetKind.local,
    path: '/work',
    executable: 'dart',
    configDirectory: '/work',
  ),
  protocol: AgentProtocol.headless,
  transport: ExecutionTransport.localPipe,
  launchPlanDigest: launchPlanDigest,
  securityPolicy: LaunchSecurityPolicy.fullAccess,
  launchSnapshot: SeatLaunchSnapshot(
    agentId: AgentId('fake'),
    flavorId: 'default',
    provider: ProviderSelection(id: 'fake'),
    model: ModelSelection(id: 'fake'),
    security: SecurityPolicyRequest(policy: LaunchSecurityPolicy.fullAccess),
  ),
);

TuiConnectionOptions _tuiOptions(ByteChannel channel) => TuiConnectionOptions(
  channel: channel,
  config: const TuiProtocolConfig(),
  surfaceFactory: (_) => throw StateError('unused'),
  eventsFactory: (_) => const Stream<TuiProtocolEvent>.empty(),
);

final class _Ids {
  int _value = 0;
  String next() => 'id-${_value++}';
}

final class _Recovery implements SeatRecoveryHandler {
  @override
  Future<SeatRecoveryOutcome> recover({
    required SeatBinding binding,
    required String seatKey,
    required String reason,
  }) async => SeatRecoveryOutcome.failed;
}

final class _Logger implements AgentRuntimeLogger {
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
    final envelope = EventEnvelope(
      eventId: 'event-${events.length}',
      seat: draft.seat,
      agentId: draft.agentId,
      sequence: events.length + 1,
      occurredAt: draft.occurredAt,
      source: draft.source,
      payload: draft.payload,
    );
    events.add(envelope);
    return envelope;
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
