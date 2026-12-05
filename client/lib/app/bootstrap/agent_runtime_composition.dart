import 'dart:async';
import 'dart:math';

import 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show
        AcpAdapterInstaller,
        AcpAdapterReleaseSource,
        AcpCredentialSource,
        AgentExecutionEnvironmentServices,
        AgentHostEnvironment,
        AgentHomeStorage,
        AgentOAuthCredentialAuthority,
        AppProviderCatalog;
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot_agents_bundle/teampilot_agents_bundle.dart';

import '../../services/agent_runtime/event_storage_adapter.dart';
import '../../services/storage/home_runtime_identity.dart';
import '../../services/storage/home_storage.dart';
import '../../services/storage/runtime_context.dart';

typedef AgentRuntimeConnectorFactory =
    SeatConnector Function({
      required AgentRegistry registry,
      required AgentWritableFileSystem fileSystem,
      required PlanApplier planApplier,
      required EnvironmentRevision environment,
      required LaunchPlanResolver? launchPlanResolver,
    });

typedef AgentRuntimePlanApplierFactory =
    PlanApplier Function({
      required AgentWritableFileSystem fileSystem,
      required ApplyJournalStore applyJournalStore,
      required EnvironmentRevision environment,
    });

typedef AgentRuntimeApplyJournalStoreFactory =
    ApplyJournalStore Function(
      RuntimeContext context,
      EnvironmentRevision environment,
    );

final class ComposedAgentRuntime {
  const ComposedAgentRuntime({
    required this.runtime,
    required this.environment,
    required this.services,
    required this.publisher,
    required this.journal,
    required this.launchPlanResolver,
    this.ownedHistoryReader,
  });

  final AgentRuntime runtime;
  final EnvironmentRevision environment;
  final AgentHostServices services;
  final EventPublisher publisher;
  final RuntimeEventJournal journal;
  final LaunchPlanResolver? launchPlanResolver;
  final Future<void> Function()? ownedHistoryReader;

  Future<void> dispose() async {
    Object? failure;
    StackTrace? failureStackTrace;
    try {
      await runtime.dispose();
    } on Object catch (error, stackTrace) {
      failure = error;
      failureStackTrace = stackTrace;
    }
    try {
      await ownedHistoryReader?.call();
    } on Object catch (error, stackTrace) {
      failure ??= error;
      failureStackTrace ??= stackTrace;
    }
    try {
      await publisher.close();
    } on Object catch (error, stackTrace) {
      failure ??= error;
      failureStackTrace ??= stackTrace;
    }
    if (failure != null) Error.throwWithStackTrace(failure, failureStackTrace!);
  }
}

final class AgentRuntimeAssembler {
  AgentRuntimeAssembler({
    required this.capabilities,
    required this.connectorFactory,
    required this.recovery,
    required this.processStarter,
    required this.planApplierFactory,
    required this.applyJournalStoreFactory,
    required this.logger,
    this.launchPlanResolverFactory,
    this.remoteApply = const OptionalPort.unsupported(),
    this.credentialLeases = const OptionalPort.unsupported(),
    this.projections = const [],
    this.historyReader,
    this.executionServices,
    DateTime Function()? clock,
    String Function()? idGenerator,
  }) : _clock = clock ?? DateTime.now,
       _idGenerator = idGenerator ?? _defaultIdGenerator;

  final AgentCapabilitySource capabilities;
  final AgentRuntimeConnectorFactory connectorFactory;
  final SeatRecoveryHandler recovery;
  final ProcessStarter processStarter;
  final AgentRuntimePlanApplierFactory planApplierFactory;
  final AgentRuntimeApplyJournalStoreFactory applyJournalStoreFactory;
  final AgentRuntimeLogger logger;
  final LaunchPlanResolver Function()? launchPlanResolverFactory;
  final OptionalPort<RemotePlanEndpoint> remoteApply;
  final OptionalPort<CredentialLeaseProvider> credentialLeases;
  final List<RuntimeProjection> projections;
  final HistoryReader? historyReader;
  final AgentHostServices? executionServices;
  final DateTime Function() _clock;
  final String Function() _idGenerator;

  Future<ComposedAgentRuntime> assemble(HomeStorage storage) async {
    while (true) {
      final context = storage.context;
      final generation = storage.generation;
      final identity = HomeRuntimeIdentity(
        targetId: context.target.id,
        appDataRoot: context.appDataRoot,
      );
      final environment = EnvironmentRevision(
        planeId: identity.targetId,
        revision: generation,
        rootIdentity: context.paths.basePath,
      );
      final publisher = BroadcastEventPublisher();
      final journal = JsonlEventJournal(
        journalRoot: context.fs.pathContext.join(
          context.paths.basePath,
          'runtime-events-v2',
        ),
        storage: FileEventStorageAdapter(context.fs),
        eventIdGenerator: _idGenerator,
        clock: _clock,
      );
      // The host filesystem *is* the port: there is no adapter left to
      // translate between two declarations of it.
      final fileSystem = context.fs;
      final applyJournalStore = applyJournalStoreFactory(context, environment);
      final planApplier = planApplierFactory(
        fileSystem: fileSystem,
        applyJournalStore: applyJournalStore,
        environment: environment,
      );
      final launchPlanResolver = launchPlanResolverFactory?.call();
      final lazyHistoryReader = historyReader == null
          ? _LazyHistoryReader()
          : null;
      final effectiveHistoryReader = historyReader ?? lazyHistoryReader;
      final services = _RevisionHostServices(
        environment: environment,
        fileSystem: fileSystem,
        processStarter: processStarter,
        logger: logger,
        clock: _clock,
        planApplier: planApplier,
        applyJournalStore: applyJournalStore,
        remoteApply: remoteApply,
        credentialLeases: credentialLeases,
        capabilities: capabilities,
        journal: journal,
        publisher: publisher,
        historyReader: effectiveHistoryReader,
        executionServices: executionServices,
      );
      final buildContext = AgentBuildContext(
        services: services,
        environment: environment,
      );
      late final AgentRuntime runtime;
      try {
        final registry = createAgentRegistry(buildContext);
        lazyHistoryReader?.bind(
          RuntimeHistoryReader(
            registry: registry,
            fileSystemResolver: (_) async => fileSystem,
            snapshotIdGenerator: _idGenerator,
          ),
        );
        final connector = connectorFactory(
          registry: registry,
          fileSystem: fileSystem,
          planApplier: planApplier,
          environment: environment,
          launchPlanResolver: launchPlanResolver,
        );
        runtime = createBuiltInAgentRuntime(
          buildContext,
          registry: registry,
          connector: connector,
          recovery: recovery,
          logger: logger,
          journal: journal,
          publisher: publisher,
          clock: _clock,
          idGenerator: _idGenerator,
          projections: projections,
          historyReader: effectiveHistoryReader,
        );
      } on Object {
        await publisher.close();
        rethrow;
      }
      final composed = ComposedAgentRuntime(
        runtime: runtime,
        environment: environment,
        services: services,
        publisher: publisher,
        journal: journal,
        launchPlanResolver: launchPlanResolver,
        ownedHistoryReader: lazyHistoryReader?.close,
      );
      if (storage.generation == generation &&
          identical(storage.context, context)) {
        return composed;
      }
      await composed.dispose();
    }
  }

  static String _defaultIdGenerator() =>
      '${DateTime.now().microsecondsSinceEpoch}-'
      '${Random().nextInt(1 << 32).toRadixString(16)}';
}

final class _LazyHistoryReader implements HistoryReader {
  HistoryReader? _delegate;

  void bind(HistoryReader reader) {
    if (_delegate != null) throw StateError('History reader is already bound');
    _delegate = reader;
  }

  HistoryReader get _reader =>
      _delegate ?? (throw StateError('History reader is not ready'));

  @override
  Future<HistorySnapshot?> locate(HistoryContext context) =>
      _reader.locate(context);

  @override
  Future<HistorySnapshot?> refresh(HistorySnapshot previous) =>
      _reader.refresh(previous);

  @override
  Future<HistoryPage?> readPage(HistoryCursor cursor) =>
      _reader.readPage(cursor);

  @override
  Stream<HistorySnapshot> snapshots() => _reader.snapshots();

  @override
  Future<NativeSessionHandle?> resumeHandle(HistoryContext context) =>
      _reader.resumeHandle(context);

  @override
  Future<void> close() async {
    await _delegate?.close();
  }
}

final class AgentRuntimeController {
  AgentRuntimeController({
    required this.storage,
    required this.assembler,
    required this.onError,
  });

  final HomeStorage storage;
  final AgentRuntimeAssembler assembler;
  final void Function(Object error, StackTrace stackTrace) onError;
  StreamSubscription<StoragePlaneChange>? _subscription;
  Future<void> _queue = Future<void>.value();
  ComposedAgentRuntime? _current;
  bool _closed = false;

  ComposedAgentRuntime? get current => _current;

  Future<void> get idle => _queue;

  Future<void> start() {
    if (_closed) throw StateError('Agent runtime controller is closed');
    _subscription ??= storage.changes.listen((change) {
      _enqueue(change.generation);
    });
    _enqueue(storage.generation);
    return _queue;
  }

  void _enqueue(int generation) {
    _queue = _queue.then((_) => _replace(generation)).catchError((
      Object error,
      StackTrace stackTrace,
    ) {
      if (!_closed) onError(error, stackTrace);
    });
  }

  Future<void> _replace(int generation) async {
    if (_closed || generation != storage.generation) return;
    final previous = _current;
    _current = null;
    if (previous != null) await previous.dispose();
    if (_closed || generation != storage.generation) return;
    final next = await assembler.assemble(storage);
    if (_closed ||
        generation != storage.generation ||
        next.environment.revision != storage.generation) {
      await next.dispose();
      return;
    }
    _current = next;
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _subscription?.cancel();
    await _queue;
    final current = _current;
    _current = null;
    await current?.dispose();
  }
}

final class _RevisionHostServices
    implements
        AgentCapabilitySource,
        AgentPlatformServices,
        AgentProvisioningServices,
        AgentIntegrationServices,
        AgentRuntimeServices,
        AgentExecutionEnvironmentServices,
        ClaudeExecutionHostServices,
        CodexExecutionHostServices,
        GeminiExecutionHostServices,
        GrokExecutionHostServices,
        AntigravityExecutionHostServices,
        QoderCnExecutionHostServices {
  _RevisionHostServices({
    required this.environment,
    required this.fileSystem,
    required this.processStarter,
    required this.logger,
    required this.clock,
    required this.planApplier,
    required this.applyJournalStore,
    required this.remoteApply,
    required this.credentialLeases,
    required this.capabilities,
    required this.journal,
    required this.publisher,
    required HistoryReader? historyReader,
    required this.executionServices,
  }) : _historyReader = historyReader;

  final EnvironmentRevision environment;
  @override
  final AgentWritableFileSystem fileSystem;
  @override
  final ProcessStarter processStarter;
  @override
  final AgentRuntimeLogger logger;
  @override
  final DateTime Function() clock;
  @override
  final PlanApplier planApplier;
  @override
  final ApplyJournalStore applyJournalStore;
  @override
  final OptionalPort<RemotePlanEndpoint> remoteApply;
  @override
  final OptionalPort<CredentialLeaseProvider> credentialLeases;
  final AgentCapabilitySource capabilities;
  @override
  final RuntimeEventJournal journal;
  @override
  final EventPublisher publisher;
  final HistoryReader? _historyReader;
  final AgentHostServices? executionServices;

  @override
  AgentHostEnvironment get hostEnvironment =>
      (executionServices! as AgentExecutionEnvironmentServices).hostEnvironment;

  @override
  AgentHomeStorage? get storage =>
      (executionServices! as AgentExecutionEnvironmentServices).storage;

  @override
  AppProviderCatalog? get providerCatalog =>
      (executionServices! as AgentExecutionEnvironmentServices).providerCatalog;

  @override
  ClaudeAcpAuthSource? get claudeAcpAuthSource =>
      (executionServices! as ClaudeExecutionHostServices).claudeAcpAuthSource;

  @override
  String Function(String cliExecutable)? get claudeLocateAdapter =>
      (executionServices! as ClaudeExecutionHostServices).claudeLocateAdapter;

  @override
  CodexAcpAuthSource? get codexAcpAuthSource =>
      (executionServices! as CodexExecutionHostServices).codexAcpAuthSource;

  @override
  String Function(String cliExecutable)? get codexLocateAdapter =>
      (executionServices! as CodexExecutionHostServices).codexLocateAdapter;

  @override
  String Function()? get codexPathSource =>
      (executionServices! as CodexExecutionHostServices).codexPathSource;

  @override
  AcpAdapterReleaseSource? get acpAdapterReleases {
    final services = executionServices;
    if (services is ClaudeExecutionHostServices) {
      return services.acpAdapterReleases;
    }
    if (services is CodexExecutionHostServices) {
      return services.acpAdapterReleases;
    }
    return null;
  }

  @override
  AcpCredentialSource? get geminiCredentialSource =>
      (executionServices! as GeminiExecutionHostServices)
          .geminiCredentialSource;

  @override
  AcpCredentialSource? get grokCredentialSource =>
      (executionServices! as GrokExecutionHostServices).grokCredentialSource;

  @override
  AgentOAuthCredentialAuthority? get grokOAuthAuthority =>
      (executionServices! as GrokExecutionHostServices).grokOAuthAuthority;

  @override
  String? get antigravityModel =>
      (executionServices! as AntigravityExecutionHostServices).antigravityModel;

  @override
  String? get antigravityAdapterPath =>
      (executionServices! as AntigravityExecutionHostServices)
          .antigravityAdapterPath;

  @override
  AcpAdapterInstaller? get antigravityAcpInstaller =>
      (executionServices! as AntigravityExecutionHostServices)
          .antigravityAcpInstaller;

  @override
  QoderCnSeedSessionAuth? get qoderCnSeedSessionAuth =>
      (executionServices! as QoderCnExecutionHostServices)
          .qoderCnSeedSessionAuth;

  @override
  OptionalPort<HistoryReader> get historyReader => _historyReader == null
      ? const OptionalPort.unsupported()
      : OptionalPort.available(_historyReader);

  @override
  String get rootIdentity => environment.rootIdentity;

  @override
  bool supports(Type port) =>
      port == AgentCapabilitySource ||
      port == AgentPlatformServices ||
      port == AgentProvisioningServices ||
      port == AgentIntegrationServices ||
      port == AgentRuntimeServices ||
      (executionServices?.supports(port) ?? false);

  @override
  List<AgentCapability> capabilitiesFor(AgentId id) =>
      capabilities.capabilitiesFor(id);
}
