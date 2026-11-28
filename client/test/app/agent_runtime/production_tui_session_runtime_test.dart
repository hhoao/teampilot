import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/app/bootstrap/agent_runtime_composition.dart';
import 'package:teampilot/services/agent_runtime/agent_event_gateway.dart';
import 'package:teampilot/services/agent_runtime/agent_runtime.dart'
    as app_runtime;
import 'package:teampilot/services/agent_runtime/package_tui_event_bridge.dart';
import 'package:teampilot/services/agent_runtime/production_seat_connector.dart';
import 'package:teampilot/services/agent_runtime/production_tui_session_runtime.dart';
import 'package:teampilot/services/agent_runtime/runtime_event_journal.dart'
    as legacy;
import 'package:teampilot/services/chat/conversation/prompt_delivery/prompt_delivery.dart'
    show PromptDelivery;
import 'package:teampilot/services/chat/conversation/prompt_delivery/prompt_delivery_coordinator.dart';
import 'package:teampilot/services/chat/conversation/prompt_delivery/prompt_delivery_store.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/services/host/agent_runtime_host_adapters.dart';
import 'package:teampilot/services/io/local_filesystem.dart';
import 'package:teampilot/services/terminal/terminal_session.dart';
import 'package:teampilot/services/terminal/terminal_transport.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    hide RuntimeEventIngress;
import 'package:teampilot_common/teampilot_common.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';
import 'package:teampilot_agents_bundle/teampilot_agents_bundle.dart';

import '../../support/in_memory_filesystem.dart';
import '../../support/rust_lib_test_init.dart';

void main() {
  setUpAll(initRustLibForTests);

  test(
    'prepared PTY becomes one ready package seat and submits by delivery id',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'tp-package-tui-',
      );
      addTearDown(() async {
        if (await directory.exists()) await directory.delete(recursive: true);
      });
      final transport = _FakeTransport();
      final shell = TerminalSession(
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executable: '/bin/sh',
        fs: InMemoryFilesystem(),
        validateLaunch: false,
        parseExecutable: false,
        confirmFallback: const Duration(milliseconds: 1),
        transportStarter:
            (
              executable, {
              required arguments,
              required workingDirectory,
              required columns,
              required rows,
              environment,
            }) async => transport,
      );
      final environment = EnvironmentRevision(
        planeId: 'home',
        revision: 1,
        rootIdentity: directory.path,
      );
      final services = _Services(
        environment,
        AgentFilesystemAdapter(LocalFilesystem()),
        LocalAgentProcessStarter(includeParentEnvironment: true),
      );
      final registry = createAgentRegistry(
        AgentBuildContext(services: services, environment: environment),
      );
      final resolver = RevisionLaunchPlanResolver();
      final options = _Options();
      final connector = ProductionSeatConnector(
        registry: registry,
        transport: _UnexpectedTransport(),
        launchPlanResolver: resolver,
        planApplier: _UnexpectedApplier(),
        tuiOptionsResolver: options.resolve,
      );
      final publisher = BroadcastEventPublisher();
      final journal = _MemoryJournal();
      final runtime = AgentRuntime(
        registry: registry,
        services: services,
        environment: environment,
        connector: connector,
        recovery: const _Recovery(),
        logger: const _Logger(),
        journal: journal,
        publisher: publisher,
        clock: DateTime.now,
        idGenerator: _Ids().next,
      );
      final composed = ComposedAgentRuntime(
        runtime: runtime,
        environment: environment,
        services: services,
        publisher: publisher,
        journal: journal,
        launchPlanResolver: resolver,
      );
      final owner = _Owner(composed, resolver, options);
      final session = ProductionTuiSessionRuntime(
        runtimeOwner: owner,
        shell: shell,
        agentId: const AgentId('claude'),
        sessionId: 'session-1',
        memberId: 'member-1',
        configDirectory: directory.path,
        securityPolicy: LaunchSecurityPolicy.fullAccess,
        resumeSessionId: 'native-1',
      )..prepare();
      final eventStream = SeatEventStream();
      final gateway = AgentEventGateway(
        registry: AgentCatalog.instance.executionCapabilities,
        journal: legacy.MemoryRuntimeEventJournal(),
        stream: eventStream,
        resolveCli: (_, _) => const AgentId('claude'),
      );
      final legacyStore = MemoryPromptDeliveryStore();
      final appRuntime = app_runtime.AgentRuntime(
        gateway: gateway,
        promptDeliveries: PromptDeliveryCoordinator(
          store: legacyStore,
          commands: _UnexpectedPromptCommands(),
        ),
        tuiEvents: PackageTuiEventBridge(
          resolve: (seat) =>
              seat ==
                  const RuntimeSeatKey(
                    sessionId: 'session-1',
                    memberId: 'member-1',
                  )
              ? session
              : null,
        ),
      );
      addTearDown(session.close);
      addTearDown(appRuntime.dispose);
      addTearDown(gateway.close);
      addTearDown(composed.dispose);
      addTearDown(() async {
        shell.dispose();
        await transport.outputController.close();
      });

      shell.connect(workingDirectory: directory.path);
      final spawn = shell.preparedSpawn!;
      transport.outputController.add(
        Uint8List.fromList(utf8.encode('> ready\r\n')),
      );
      await session.start(spawn);

      expect(
        runtime.seat(session.seatRef)?.snapshot.lifecycle,
        SeatLifecycleState.ready,
      );
      expect(options.plans.single.spawn.executable, spawn.executable);
      expect(options.plans.single.spawn.arguments, spawn.arguments);
      expect(options.plans.single.spawn.environment, spawn.environment);
      expect(
        options.plans.single.intent.resume!.nativeSession.value,
        'native-1',
      );
      expect(shell.engine.grid.rows, greaterThan(0));

      final crWritten = Completer<void>();
      transport.onWrite = (bytes) {
        final text = utf8.decode(bytes, allowMalformed: true);
        if (text.contains('hello') && !text.contains('\r')) {
          transport.outputController.add(
            Uint8List.fromList(utf8.encode('\r\n\x1b[2K> hello')),
          );
        }
        if (text == '\r' && !crWritten.isCompleted) {
          crWritten.complete();
        }
      };
      final started = session.startPrompt('hello', deliveryId: 'delivery-1');
      await crWritten.future.timeout(const Duration(seconds: 2));
      final hookEvent = await gateway.handleJson(
        const RuntimeSeatKey(sessionId: 'session-1', memberId: 'member-1'),
        const {
          'hook_event_name': 'UserPromptSubmit',
          'prompt': 'hello',
          'id': 'hook-1',
        },
      );
      expect(hookEvent, isNotNull);
      await _waitFor(
        () =>
            runtime.seat(session.seatRef)?.snapshot.activeDelivery?.state ==
                PromptDeliveryState.running ||
            runtime.seat(session.seatRef)?.snapshot.activeDelivery?.state ==
                PromptDeliveryState.acknowledged,
      );
      final receipt = await started.timeout(const Duration(seconds: 2));
      expect(receipt.deliveryId, 'delivery-1');
      expect(
        receipt.state,
        anyOf(PromptDeliveryState.acknowledged, PromptDeliveryState.running),
      );
      await gateway.publishIdle(sessionId: 'session-1', memberId: 'member-1');
      await _waitFor(
        () =>
            runtime.seat(session.seatRef)?.snapshot.activeDelivery?.state ==
            PromptDeliveryState.completed,
      );
      expect(runtime.seat(session.seatRef)?.snapshot.turn, TurnState.completed);
      expect(
        await legacyStore.forSeat(
          const RuntimeSeatKey(sessionId: 'session-1', memberId: 'member-1'),
        ),
        isEmpty,
      );

      final secondStarted = session.startPrompt(
        'world',
        deliveryId: 'delivery-2',
      );
      await _waitFor(
        () =>
            runtime
                .seat(session.seatRef)
                ?.snapshot
                .activeDelivery
                ?.deliveryId ==
            'delivery-2',
      );
      final writesBeforeReplay = transport.writes.length;
      final replayed = await session
          .startPrompt('hello', deliveryId: 'delivery-1')
          .timeout(const Duration(seconds: 2));
      expect(replayed.state, PromptDeliveryState.completed);
      expect(transport.writes, hasLength(writesBeforeReplay));
      await session.cancelActivePrompt();
      expect((await secondStarted).state, PromptDeliveryState.completed);

      await session.close();
      expect(options.plans, isEmpty);
      expect(runtime.seat(session.seatRef), isNull);
      expect(shell.isConnected, isTrue);

      transport.close();
      await Future<void>.delayed(Duration.zero);
      expect(shell.isConnected, isFalse);
    },
  );

  test('startup failure releases the prepared plan and seat', () async {
    final directory = await Directory.systemTemp.createTemp(
      'tp-package-tui-failure-',
    );
    addTearDown(() async {
      if (await directory.exists()) await directory.delete(recursive: true);
    });
    final transport = _FakeTransport();
    final shell = TerminalSession(
      executionCapabilities: AgentCatalog.instance.executionCapabilities,
      executable: '/bin/sh',
      fs: InMemoryFilesystem(),
      validateLaunch: false,
      parseExecutable: false,
      confirmFallback: const Duration(milliseconds: 1),
      transportStarter:
          (
            executable, {
            required arguments,
            required workingDirectory,
            required columns,
            required rows,
            environment,
          }) async => transport,
    );
    final environment = EnvironmentRevision(
      planeId: 'home',
      revision: 1,
      rootIdentity: directory.path,
    );
    final services = _Services(
      environment,
      AgentFilesystemAdapter(LocalFilesystem()),
      LocalAgentProcessStarter(includeParentEnvironment: true),
    );
    final registry = createAgentRegistry(
      AgentBuildContext(services: services, environment: environment),
    );
    final resolver = RevisionLaunchPlanResolver();
    final options = _Options();
    final connector = ProductionSeatConnector(
      registry: registry,
      transport: _UnexpectedTransport(),
      launchPlanResolver: resolver,
      planApplier: _UnexpectedApplier(),
      tuiOptionsResolver: options.resolve,
    );
    final publisher = BroadcastEventPublisher();
    final journal = _MemoryJournal();
    final runtime = AgentRuntime(
      registry: registry,
      services: services,
      environment: environment,
      connector: connector,
      recovery: const _Recovery(),
      logger: const _Logger(),
      journal: journal,
      publisher: publisher,
      clock: DateTime.now,
      idGenerator: _Ids().next,
    );
    final composed = ComposedAgentRuntime(
      runtime: runtime,
      environment: environment,
      services: services,
      publisher: publisher,
      journal: journal,
      launchPlanResolver: resolver,
    );
    final session = ProductionTuiSessionRuntime(
      runtimeOwner: _Owner(composed, resolver, options),
      shell: shell,
      agentId: const AgentId('claude'),
      sessionId: 'session-1',
      memberId: 'member-1',
      configDirectory: directory.path,
      securityPolicy: LaunchSecurityPolicy.fullAccess,
    )..prepare();
    addTearDown(session.close);
    addTearDown(composed.dispose);
    addTearDown(() async {
      shell.dispose();
      await transport.outputController.close();
    });

    shell.connect(workingDirectory: directory.path);
    final starting = session.start(shell.preparedSpawn!);
    await _waitFor(() => options.plans.isNotEmpty);
    transport.close();

    await expectLater(starting, throwsStateError);
    expect(options.plans, isEmpty);
    expect(runtime.seat(session.seatRef), isNull);
    expect(shell.isConnected, isFalse);
  });
}

Future<void> _waitFor(bool Function() predicate) async {
  final deadline = DateTime.now().add(const Duration(seconds: 2));
  while (!predicate() && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
  expect(predicate(), isTrue);
}

final class _Services implements AgentCapabilitySource, AgentPlatformServices {
  _Services(this.environment, this.fileSystem, this.processStarter);

  final EnvironmentRevision environment;
  final _capabilities = RegistryHostCapabilitySource(AgentCatalog.instance);

  @override
  final AgentWritableFileSystem fileSystem;

  @override
  final ProcessStarter processStarter;

  @override
  final AgentRuntimeLogger logger = const _Logger();

  @override
  String get rootIdentity => environment.rootIdentity;

  @override
  DateTime Function() get clock => DateTime.now;

  @override
  List<AgentCapability> capabilitiesFor(AgentId id) =>
      _capabilities.capabilitiesFor(id);

  @override
  bool supports(Type port) =>
      port == AgentCapabilitySource || port == AgentPlatformServices;
}

final class _Owner implements PackageTuiRuntimeOwner {
  _Owner(this.composed, this.resolver, this.options);

  final ComposedAgentRuntime composed;
  final RevisionLaunchPlanResolver resolver;
  final _Options options;

  @override
  Future<ComposedAgentRuntime> currentRuntime() async => composed;

  @override
  void registerTuiPlan(
    LaunchPlan plan,
    EnvironmentRevision environment,
    TuiConnectionOptions connection,
  ) {
    expect(environment, composed.environment);
    resolver.register(plan);
    options.register(plan, connection);
  }

  @override
  void unregisterTuiPlan(String planDigest, EnvironmentRevision environment) {
    options.unregister(planDigest);
  }
}

final class _Options {
  final plans = <LaunchPlan>[];
  final values = <String, TuiConnectionOptions>{};

  void register(LaunchPlan plan, TuiConnectionOptions options) {
    plans.add(plan);
    values[plan.digest] = options;
  }

  void unregister(String digest) {
    values.remove(digest);
    plans.removeWhere((plan) => plan.digest == digest);
  }

  TuiConnectionOptions resolve(SeatBinding binding) =>
      values[binding.launchPlanDigest]!;
}

final class _FakeTransport implements TerminalTransport {
  final outputController = StreamController<Uint8List>();
  final _done = Completer<int>();
  final writes = <Uint8List>[];
  void Function(Uint8List bytes)? onWrite;
  bool closed = false;

  @override
  Stream<Uint8List> get output => outputController.stream;

  @override
  @override
  Future<int> get done => _done.future;

  @override
  int? get pid => null;

  @override
  void close() {
    if (closed) return;
    closed = true;
    if (!_done.isCompleted) _done.complete(0);
  }

  @override
  void resize(int rows, int columns) {}

  @override
  void write(Uint8List data) {
    writes.add(data);
    onWrite?.call(data);
  }
}

final class _UnexpectedPromptCommands implements PromptDeliveryCommands {
  @override
  Future<void> stage(
    PromptDelivery delivery, {
    required bool Function() canExecute,
  }) async => fail('package TUI must not use legacy staging');

  @override
  Future<PromptSubmissionResult> submit(
    PromptDelivery delivery, {
    required bool Function() canExecute,
    bool Function()? isAcked,
  }) async => fail('package TUI must not use legacy submit');
}

final class _UnexpectedTransport implements ByteTransport {
  @override
  Future<ByteChannel> open(SpawnPlan plan) async =>
      throw StateError('prepared TUI must not spawn a second process');
}

final class _UnexpectedApplier implements PlanApplier {
  @override
  Future<ApplyResult> apply(ApplyPlan plan) async =>
      throw StateError('prepared TUI config is already applied');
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
