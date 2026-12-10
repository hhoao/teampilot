import 'package:teampilot/services/provider_usage/managed_provider_cli_binding.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/app/bootstrap/managed_provider_control_plane.dart';
import 'package:teampilot/cubits/managed_provider_cubit.dart';
import 'package:teampilot/cubits/managed_provider_usage_cubit.dart';
import 'package:teampilot/repositories/managed_provider_repository.dart';
import 'package:teampilot/repositories/managed_provider_usage_repository.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/services/provider_usage/managed_provider_catalog.dart';
import 'package:teampilot/services/provider_usage/managed_provider_secret_store.dart';
import 'package:teampilot/services/provider_usage/managed_provider_usage_coordinator.dart'
    as coordinator;
import 'package:teampilot/repositories/ssh_credential_store.dart';
import 'package:teampilot/services/storage/app_paths.dart';
import '../support/test_runtime_context.dart';

import '../support/in_memory_filesystem.dart';
import 'package:teampilot/services/storage/runtime_context.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot/services/io/filesystem.dart';
import 'package:teampilot/services/storage/home_storage.dart';

void main() {
  tearDown(resetTestHomeStorage);

  test('agent packages contribute the built-in query engines', () {
    final catalog = ManagedProviderCatalog(registry: AgentCatalog.instance);

    expect(catalog.queryById(httpJsonMappingQueryId), isNotNull);
    expect(catalog.queryById('grok-dashboard-usage'), isNotNull);
    expect(catalog.queryById('qoder-usage'), isNotNull);
    expect(catalog.queryById('codebuddy-credits'), isNotNull);
  });

  test('agent packages contribute their presets', () {
    final catalog = ManagedProviderCatalog(registry: AgentCatalog.instance);

    for (final id in [
      'claude-code',
      'deepseek',
      'codex',
      'cursor',
      'grok-x',
      'opencode-go',
    ]) {
      expect(catalog.presetById(id), isNotNull, reason: id);
    }
  });

  test('CLI-login presets contribute a credential reader', () {
    final catalog = ManagedProviderCatalog(registry: AgentCatalog.instance);

    for (final cli in ['claude', 'codex', 'cursor', 'codebuddy']) {
      expect(
        catalog.credentialReaderFor(AgentId(cli)),
        isNotNull,
        reason: cli,
      );
    }
    expect(catalog.credentialReaderFor(const AgentId('grok')), isNull);
  });

  test('official presets map to the app-provider preset they track', () {
    final catalog = ManagedProviderCatalog(registry: AgentCatalog.instance);

    expect(
      catalog
          .presetsForAppProviderPreset('claude-official')
          .map((preset) => preset.id),
      contains('claude-code'),
    );
    expect(
      catalog
          .presetsForAppProviderPreset('deepseek')
          .map((preset) => preset.id),
      contains('deepseek'),
    );
  });

  test('default repositories follow the current AppStorage binding', () async {
    final firstFs = InMemoryFilesystem();
    final secondFs = InMemoryFilesystem();
    final firstPaths = const AppPaths('/managed-provider-home-one');
    final secondPaths = const AppPaths('/managed-provider-home-two');
    final provider = ManagedProvider(
      id: 'p1',
      name: 'One',
      kind: ManagedProviderKind.apiBalance,
      queryId: httpJsonMappingQueryId,
      credentialSource: const ManagedProviderOwnSecret(secretRef: ''),
    );
    final snapshot = ProviderUsageSnapshot(
      providerId: 'p1',
      status: ProviderUsageStatus.ready,
      measures: [],
      fetchedAt: 1,
      staleAt: 2,
    );

    RuntimeContext ctx(Filesystem fs, AppPaths paths) => RuntimeContext(
      target: RuntimeTarget.local(),
      filesystem: fs,
      home: '/home/test',
      cwd: '/home/test',
      appDataRoot: paths.basePath,
      paths: paths,
    );

    // Injected-storage semantics: repositories follow their HomeStorage
    // facade, and a home swap publishes a new context to the SAME facade.
    final storage = HomeStorage(ctx(firstFs, firstPaths));
    final providerRepository = ManagedProviderRepository(
      storage: storage,
      onProvidersDeleted: (_) async {},
    );
    final usageRepository = ManagedProviderUsageRepository(storage: storage);
    await providerRepository.save([provider]);
    await usageRepository.save(snapshot);

    await storage.swap(ctx(secondFs, secondPaths));
    expect(await providerRepository.load(), isEmpty);
    expect(await usageRepository.load(), isEmpty);

    await storage.swap(ctx(firstFs, firstPaths));
    expect((await providerRepository.load()).single.id, 'p1');
    expect((await usageRepository.load()).single.providerId, 'p1');
  });

  test(
    'control-plane hydration is single-flight and reload reuses cubits',
    () async {
      final repository = _FakeManagedProviderRepository();
      final coordinator = _FakeManagedProviderUsageCoordinator();
      final providerCubit = ManagedProviderCubit(
        binding: ManagedProviderCliBinding(registry: AgentCatalog.instance),
        repository: repository,
      );
      final usageCubit = ManagedProviderUsageCubit(coordinator: coordinator);
      final controlPlane = ManagedProviderControlPlane(
        providerRepository: repository,
        usageRepository: ManagedProviderUsageRepository(
          storage: fakeHomeStorage(),
        ),
        secretStore: ManagedProviderSecretStore(_EmptySecureStore()),
        catalog: ManagedProviderCatalog(registry: AgentCatalog.instance),
        usageCoordinator: coordinator,
        providerCubit: providerCubit,
        usageCubit: usageCubit,
      );
      addTearDown(providerCubit.close);
      addTearDown(usageCubit.close);

      expect(controlPlane.providerCubit, same(providerCubit));
      expect(controlPlane.usageCubit, same(usageCubit));

      final hydration = controlPlane.hydrate(boot: (_) {});
      await Future.wait([hydration, hydration]);

      expect(repository.loadCalls, 1);
      expect(coordinator.loadCalls, 1);
      expect(usageCubit, same(usageCubit));
      expect(providerCubit.state.providers, hasLength(1));

      await controlPlane.reload(boot: (_) {});

      expect(repository.loadCalls, 2);
      expect(coordinator.loadCalls, 2);
      expect(providerCubit.state.providers, hasLength(1));
    },
  );

  test('control-plane close is owned, ordered, and idempotent', () async {
    final repository = _FakeManagedProviderRepository();
    final usageCoordinator = _FakeManagedProviderUsageCoordinator();
    final providerCubit = ManagedProviderCubit(
      binding: ManagedProviderCliBinding(registry: AgentCatalog.instance),
      repository: repository,
    );
    final usageCubit = ManagedProviderUsageCubit(coordinator: usageCoordinator);
    var httpCloseCalls = 0;
    final controlPlane = ManagedProviderControlPlane(
      providerRepository: repository,
      usageRepository: ManagedProviderUsageRepository(
        storage: fakeHomeStorage(),
      ),
      secretStore: ManagedProviderSecretStore(_EmptySecureStore()),
      catalog: ManagedProviderCatalog(registry: AgentCatalog.instance),
      usageCoordinator: usageCoordinator,
      providerCubit: providerCubit,
      usageCubit: usageCubit,
      ownsProviderCubit: true,
      ownsUsageCubit: true,
      ownsUsageCoordinator: true,
      closeOwnedHttpClient: () async => httpCloseCalls++,
    );

    await controlPlane.close();
    await controlPlane.close();

    expect(usageCoordinator.closeCalls, 1);
    expect(providerCubit.isClosed, isTrue);
    expect(usageCubit.isClosed, isTrue);
    expect(httpCloseCalls, 1);
  });

  test(
    'control-plane lease closes on failure and transfers on success',
    () async {
      final repository = _FakeManagedProviderRepository();
      final usageCoordinator = _FakeManagedProviderUsageCoordinator();
      final providerCubit = ManagedProviderCubit(
        binding: ManagedProviderCliBinding(registry: AgentCatalog.instance),
        repository: repository,
      );
      final usageCubit = ManagedProviderUsageCubit(
        coordinator: usageCoordinator,
      );
      var httpCloseCalls = 0;
      final controlPlane = ManagedProviderControlPlane(
        providerRepository: repository,
        usageRepository: ManagedProviderUsageRepository(
          storage: fakeHomeStorage(),
        ),
        secretStore: ManagedProviderSecretStore(_EmptySecureStore()),
        catalog: ManagedProviderCatalog(registry: AgentCatalog.instance),
        usageCoordinator: usageCoordinator,
        providerCubit: providerCubit,
        usageCubit: usageCubit,
        ownsProviderCubit: true,
        ownsUsageCubit: true,
        ownsUsageCoordinator: true,
        closeOwnedHttpClient: () async => httpCloseCalls++,
      );
      final lease = ManagedProviderControlPlaneLease(controlPlane);

      await lease.closeIfOwned();
      await lease.closeIfOwned();

      expect(usageCoordinator.closeCalls, 1);
      expect(httpCloseCalls, 1);

      final transferredCoordinator = _FakeManagedProviderUsageCoordinator();
      final transferredProviderCubit = ManagedProviderCubit(
        binding: ManagedProviderCliBinding(registry: AgentCatalog.instance),
        repository: repository,
      );
      final transferredUsageCubit = ManagedProviderUsageCubit(
        coordinator: transferredCoordinator,
      );
      final transferredControlPlane = ManagedProviderControlPlane(
        providerRepository: repository,
        usageRepository: ManagedProviderUsageRepository(
          storage: fakeHomeStorage(),
        ),
        secretStore: ManagedProviderSecretStore(_EmptySecureStore()),
        catalog: ManagedProviderCatalog(registry: AgentCatalog.instance),
        usageCoordinator: transferredCoordinator,
        providerCubit: transferredProviderCubit,
        usageCubit: transferredUsageCubit,
        ownsProviderCubit: true,
        ownsUsageCubit: true,
        ownsUsageCoordinator: true,
      );
      final transferredLease = ManagedProviderControlPlaneLease(
        transferredControlPlane,
      )..transferOwnership();

      await transferredLease.closeIfOwned();
      expect(transferredCoordinator.closeCalls, 0);
      await transferredControlPlane.close();
      expect(transferredCoordinator.closeCalls, 1);
    },
  );
}

class _FakeManagedProviderRepository extends ManagedProviderRepository {
  _FakeManagedProviderRepository()
    : super(storage: fakeHomeStorage(), onProvidersDeleted: (_) async {});

  int loadCalls = 0;
  int closeCalls = 0;

  @override
  Future<List<ManagedProvider>> load() async {
    loadCalls++;
    return [
      ManagedProvider(
        id: 'p1',
        name: 'Example',
        kind: ManagedProviderKind.apiBalance,
        queryId: 'fake',
        credentialSource: const ManagedProviderOwnSecret(secretRef: ''),
      ),
    ];
  }
}

class _FakeManagedProviderUsageCoordinator
    extends coordinator.ManagedProviderUsageCoordinator {
  _FakeManagedProviderUsageCoordinator()
    : super(
        providerRepository: _FakeManagedProviderRepository(),
        usageRepository: ManagedProviderUsageRepository(
          storage: fakeHomeStorage(),
        ),
        catalog: ManagedProviderCatalog.fromContributions(),
        credentials: _EmptyCredentials(),
        http: _UnusedHttpClient(),
        fs: InMemoryFilesystem(),
        basePath: '/tp',
      );

  int loadCalls = 0;
  int closeCalls = 0;

  @override
  Future<coordinator.ManagedProviderUsageState> load() async {
    loadCalls++;
    return coordinator.ManagedProviderUsageState(
      providers: const [],
      snapshots: const {},
      generation: loadCalls,
      isRefreshing: false,
    );
  }

  @override
  Future<void> close() async {
    closeCalls++;
  }
}

class _EmptyCredentials implements ProviderCredentialResolver {
  @override
  Future<ProviderCredentialScope?> resolve(ManagedProvider provider) async =>
      null;
}

class _EmptySecureStore implements SecureKeyValueStore {
  @override
  Future<String?> read(String key) async => null;

  @override
  Future<void> write(String key, String value) async {}

  @override
  Future<void> delete(String key) async {}
}

class _UnusedHttpClient implements ProviderUsageHttpClient {
  @override
  Future<ProviderUsageHttpResponse> send(ProviderUsageHttpRequest request) {
    throw UnsupportedError('not used');
  }
}
