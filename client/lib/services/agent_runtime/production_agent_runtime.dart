import 'package:teampilot_agent_api/teampilot_agent_api.dart' as api;
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';

import '../../app/bootstrap/agent_runtime_composition.dart';
import '../../utils/logging/logger.dart';
import '../host/app_host_capabilities.dart';
import '../cli/agent_capability_catalog.dart';
import '../host/agent_execution_host_services.dart';
import '../host/agent_runtime_host_adapters.dart';
import '../storage/home_storage.dart';
import 'local_execution.dart';
import 'production_seat_connector.dart';

final class ProductionAgentRuntimeOwner
    implements PackageAcpRuntimeOwner, PackageTuiRuntimeOwner {
  ProductionAgentRuntimeOwner({
    required HomeStorage storage,
    required api.AgentHostEnvironment hostEnvironment,
    required AgentCapabilityCatalog registry,
    api.CliBootstrap? bootstrap,
    Map<AgentId, List<api.AgentCapability>>? hostCapabilities,
    void Function(Object error, StackTrace stackTrace)? onError,
  }) : _storage = storage {
    final processStarter = LocalAgentProcessStarter(
      includeParentEnvironment: true,
    );
    final capabilities =
        hostCapabilities ??
        Map<AgentId, List<api.AgentCapability>>.fromEntries(
          buildAppHostCapabilities(
            registry: registry,
            storage: storage,
            environment: hostEnvironment,
            bootstrap: bootstrap,
          ).entries,
        );
    final executionServices = AppAgentExecutionHostServices(
      storage: storage,
      hostEnvironment: hostEnvironment,
      bootstrap: bootstrap,
      hostCapabilities: capabilities,
    );
    _controller = AgentRuntimeController(
      storage: storage,
      assembler: AgentRuntimeAssembler(
        capabilities: executionServices,
        connectorFactory:
            ({
              required registry,
              required fileSystem,
              required planApplier,
              required environment,
              required launchPlanResolver,
            }) => ProductionSeatConnector(
              registry: registry,
              transport: LocalProcessByteTransport(processStarter),
              launchPlanResolver: launchPlanResolver!,
              planApplier: planApplier,
              optionsResolver: _headlessConnections.resolve,
              acpOptionsResolver: _acpConnections.resolve,
              tuiOptionsResolver: _tuiConnections.resolve,
            ),
        recovery: const UserActionSeatRecoveryHandler(),
        processStarter: processStarter,
        planApplierFactory:
            ({
              required fileSystem,
              required applyJournalStore,
              required environment,
            }) => LocalPlanApplier(
              fileSystem: fileSystem,
              codec: const DartConfigFormatCodec(),
              stepRunner: const RejectingArtifactStepRunner(),
              journal: applyJournalStore,
              namespace: 'teampilot',
            ),
        applyJournalStoreFactory: (context, environment) {
          final directory = context.fs.pathContext.join(
            environment.rootIdentity,
            'runtime-apply-journal',
          );
          // A remote home plane journals on its own filesystem; the local
          // dart:io store would try to create the remote `$HOME` on the device.
          return context.fs.isRemote
              ? FilesystemApplyJournalStore(context.fs, directory)
              : FileApplyJournalStore(directory);
        },
        launchPlanResolverFactory: RevisionLaunchPlanResolver.new,
        executionServices: executionServices,
        logger: const AppAgentRuntimeLogger(),
      ),
      onError:
          onError ??
          (error, stackTrace) => appLogger.e(
            '[agent-runtime] revision assembly failed',
            error: error,
            stackTrace: stackTrace,
          ),
    );
  }

  final HomeStorage _storage;
  final HeadlessConnectionRegistry _headlessConnections =
      HeadlessConnectionRegistry();
  final AcpConnectionRegistry _acpConnections = AcpConnectionRegistry();
  final TuiConnectionRegistry _tuiConnections = TuiConnectionRegistry();
  late final AgentRuntimeController _controller;

  ComposedAgentRuntime? get current => _controller.current;

  Future<void> get idle => _controller.idle;

  Future<void> start() => _controller.start();

  @override
  Future<ComposedAgentRuntime> currentRuntime() async {
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    while (true) {
      await _controller.idle;
      final current = _controller.current;
      if (current != null &&
          current.environment.revision == _storage.generation) {
        return current;
      }
      if (DateTime.now().isAfter(deadline)) {
        throw StateError('Agent runtime is unavailable');
      }
      await Future<void>.delayed(Duration.zero);
    }
  }

  Future<T?> packageCapability<T extends AgentCapability>(AgentId id) async {
    final current = await currentRuntime();
    return current.runtime.registry.capability<T>(id);
  }

  void registerHeadlessPlan(
    LaunchPlan plan,
    EnvironmentRevision environment,
    HeadlessConnectionOptions options,
  ) {
    final runtime = _controller.current;
    if (runtime == null ||
        runtime.environment != environment ||
        environment.revision != _storage.generation) {
      throw StateError('Agent runtime revision is unavailable');
    }
    final resolver = runtime.launchPlanResolver;
    if (resolver is! RevisionLaunchPlanResolver) {
      throw StateError('Agent runtime has no launch-plan resolver');
    }
    resolver.register(plan);
    _headlessConnections.register(plan.digest, environment, options);
  }

  void unregisterHeadlessPlan(
    String planDigest,
    EnvironmentRevision environment,
  ) {
    _headlessConnections.unregister(planDigest, environment);
  }

  @override
  void registerAcpPlan(
    LaunchPlan plan,
    EnvironmentRevision environment,
    AcpConnectionOptions options,
  ) {
    final runtime = _controller.current;
    if (runtime == null ||
        runtime.environment != environment ||
        environment.revision != _storage.generation) {
      throw StateError('Agent runtime revision is unavailable');
    }
    final resolver = runtime.launchPlanResolver;
    if (resolver is! RevisionLaunchPlanResolver) {
      throw StateError('Agent runtime has no launch-plan resolver');
    }
    resolver.register(plan);
    _acpConnections.register(plan.digest, environment, options);
  }

  @override
  void unregisterAcpPlan(String planDigest, EnvironmentRevision environment) {
    _acpConnections.unregister(planDigest, environment);
  }

  @override
  void registerTuiPlan(
    LaunchPlan plan,
    EnvironmentRevision environment,
    TuiConnectionOptions options,
  ) {
    final runtime = _controller.current;
    if (runtime == null ||
        runtime.environment != environment ||
        environment.revision != _storage.generation) {
      throw StateError('Agent runtime revision is unavailable');
    }
    final resolver = runtime.launchPlanResolver;
    if (resolver is! RevisionLaunchPlanResolver) {
      throw StateError('Agent runtime has no launch-plan resolver');
    }
    resolver.register(plan);
    _tuiConnections.register(plan.digest, environment, options);
  }

  @override
  void unregisterTuiPlan(String planDigest, EnvironmentRevision environment) {
    _tuiConnections.unregister(planDigest, environment);
  }

  Future<void> close() => _controller.close();
}
