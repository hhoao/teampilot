import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:teampilot/models/managed_provider_usage_status_bar_preferences.dart';
import 'package:teampilot/repositories/managed_provider_repository.dart';
import 'package:teampilot/repositories/managed_provider_usage_repository.dart';
import 'package:teampilot/services/provider_usage/managed_provider_usage_coordinator.dart';
import 'package:teampilot/services/provider_usage/managed_provider_catalog.dart';
import 'package:teampilot/services/storage/app_paths.dart';
import '../../support/test_runtime_context.dart';

import '../../support/in_memory_filesystem.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

class _FakeAdapter implements ManagedProviderUsageQuery {
  _FakeAdapter(this.result, {this.error});

  final Future<ProviderUsageSnapshot> result;
  final Object? error;
  int calls = 0;

  @override
  String get id => 'fake';

  @override
  Future<ProviderUsageSnapshot> fetch(
    ManagedProvider provider,
    ManagedProviderQueryContext context,
  ) {
    calls++;
    return _fetch();
  }

  Future<ProviderUsageSnapshot> _fetch() async {
    if (error != null) throw error!;
    return result;
  }
}

class _QueuedAdapter implements ManagedProviderUsageQuery {
  _QueuedAdapter(this.results);

  final List<Future<ProviderUsageSnapshot>> results;
  int calls = 0;

  @override
  String get id => 'fake';

  @override
  Future<ProviderUsageSnapshot> fetch(
    ManagedProvider provider,
    ManagedProviderQueryContext context,
  ) {
    final result = results[calls];
    calls++;
    return result;
  }
}

/// Records the credential scope the coordinator hands to the adapter so a
/// test can assert which secret a transient query actually used.
class _CredentialRecordingAdapter implements ManagedProviderUsageQuery {
  _CredentialRecordingAdapter(this.result);

  final Future<ProviderUsageSnapshot> result;
  ProviderCredentialScope? resolved;
  int calls = 0;

  @override
  String get id => 'fake';

  @override
  Future<ProviderUsageSnapshot> fetch(
    ManagedProvider provider,
    ManagedProviderQueryContext context,
  ) async {
    calls++;
    resolved = await context.credentials.resolve(provider);
    return result;
  }
}

class _PerProviderAdapter implements ManagedProviderUsageQuery {
  _PerProviderAdapter(this.results);

  final Map<String, ProviderUsageSnapshot> results;
  int calls = 0;

  @override
  String get id => 'fake';

  @override
  Future<ProviderUsageSnapshot> fetch(
    ManagedProvider provider,
    ManagedProviderQueryContext context,
  ) async {
    calls++;
    return results[provider.id] ?? _ready(id: provider.id);
  }
}

ManagedProvider _provider({String id = 'p1', bool enabled = true}) =>
    ManagedProvider(
      id: id,
      name: id.toUpperCase(),
      kind: ManagedProviderKind.apiBalance,
      queryId: 'fake',
      credentialSource: const ManagedProviderOwnSecret(
        secretRef: 'managed-provider:p1',
      ),
      enabled: enabled,
    );

ProviderUsageSnapshot _ready({
  String id = 'p1',
  String remaining = '12.50',
  int fetchedAt = 1_700_000_000_000,
}) => ProviderUsageSnapshot(
  providerId: id,
  status: ProviderUsageStatus.ready,
  measures: [
    ProviderUsageMeasure(
      label: 'Balance',
      kind: ProviderUsageMeasureKind.balance,
      remaining: remaining,
      unit: 'USD',
    ),
  ],
  fetchedAt: fetchedAt,
  staleAt: 1_700_003_600_000,
);

void main() {
  late InMemoryFilesystem fs;
  late ManagedProviderRepository providers;
  late ManagedProviderUsageRepository usage;

  tearDown(resetTestHomeStorage);

  setUp(() {
    fs = InMemoryFilesystem();
    usage = ManagedProviderUsageRepository(
      storage: fakeHomeStorage(filesystem: fs),
      fs: fs,
      cachePath: '/tp/usage-cache.json',
    );
    providers = ManagedProviderRepository(
      storage: fakeHomeStorage(filesystem: fs),
      fs: fs,
      configPath: '/tp/providers.json',
      onProvidersDeleted: usage.deleteMany,
    );
  });

  test('same provider has at most one in-flight request', () async {
    final gate = Completer<ProviderUsageSnapshot>();
    final adapter = _FakeAdapter(gate.future);
    await providers.upsert(_provider());
    final coordinator = ManagedProviderUsageCoordinator(
      providerRepository: providers,
      usageRepository: usage,
      catalog: ManagedProviderCatalog.fromContributions(queries: [adapter]),
      credentials: _NoCredentials(),
      http: _UnusedHttpClient(),
      fs: fs,
      basePath: '/tp',
    );

    final first = coordinator.refreshOne('p1');
    final second = coordinator.refreshOne('p1');
    await Future<void>.delayed(Duration.zero);
    expect(adapter.calls, 1);
    gate.complete(_ready());
    await Future.wait([first, second]);
    expect(coordinator.snapshotFor('p1')!.status, ProviderUsageStatus.ready);
  });

  test('transient query does not write or replace the usage cache', () async {
    await providers.upsert(_provider());
    await usage.save(_ready());
    final adapter = _FakeAdapter(Future.value(_ready(remaining: '3.25')));
    final coordinator = ManagedProviderUsageCoordinator(
      providerRepository: providers,
      usageRepository: usage,
      catalog: ManagedProviderCatalog.fromContributions(queries: [adapter]),
      credentials: _NoCredentials(),
      http: _UnusedHttpClient(),
      fs: fs,
      basePath: '/tp',
    );

    final result = await coordinator.queryOne('p1');

    expect(result.measures.single.remaining, '3.25');
    expect((await usage.load()).single.measures.single.remaining, '12.50');
    expect(coordinator.snapshotFor('p1')!.measures.single.remaining, '12.50');
  });

  test(
    'a query override supplies the credential instead of the store',
    () async {
      final adapter = _CredentialRecordingAdapter(Future.value(_ready()));
      final coordinator = ManagedProviderUsageCoordinator(
        providerRepository: providers,
        usageRepository: usage,
        catalog: ManagedProviderCatalog.fromContributions(queries: [adapter]),
        credentials: _NoCredentials(),
        http: _UnusedHttpClient(),
        fs: fs,
        basePath: '/tp',
      );

      await coordinator.queryProvider(
        _provider(),
        credentialOverride: ManagedProviderCredentialScope(const {
          'apiKey': 'typed-in-form',
        }),
      );

      expect(adapter.resolved?.valueFor('apiKey'), 'typed-in-form');
    },
  );

  test('an empty query override falls back to the stored resolver', () async {
    final adapter = _CredentialRecordingAdapter(Future.value(_ready()));
    final coordinator = ManagedProviderUsageCoordinator(
      providerRepository: providers,
      usageRepository: usage,
      catalog: ManagedProviderCatalog.fromContributions(queries: [adapter]),
      credentials: _NoCredentials(),
      http: _UnusedHttpClient(),
      fs: fs,
      basePath: '/tp',
    );

    await coordinator.queryProvider(
      _provider(),
      credentialOverride: ManagedProviderCredentialScope(const {}),
    );

    expect(adapter.resolved, isNull);
  });

  test('a query override does not reuse a coalesced in-flight query', () async {
    final gate = Completer<ProviderUsageSnapshot>();
    final adapter = _CredentialRecordingAdapter(gate.future);
    final coordinator = ManagedProviderUsageCoordinator(
      providerRepository: providers,
      usageRepository: usage,
      catalog: ManagedProviderCatalog.fromContributions(queries: [adapter]),
      credentials: _NoCredentials(),
      http: _UnusedHttpClient(),
      fs: fs,
      basePath: '/tp',
    );

    final first = coordinator.queryProvider(
      _provider(),
      credentialOverride: ManagedProviderCredentialScope(const {
        'apiKey': 'one',
      }),
    );
    final second = coordinator.queryProvider(
      _provider(),
      credentialOverride: ManagedProviderCredentialScope(const {
        'apiKey': 'two',
      }),
    );
    await Future<void>.delayed(Duration.zero);

    expect(adapter.calls, 2);
    gate.complete(_ready());
    await Future.wait([first, second]);
  });

  test(
    'storage context invalidation prevents an old request from writing to the new home',
    () async {
      final firstFs = InMemoryFilesystem();
      final secondFs = InMemoryFilesystem();
      final firstPaths = const AppPaths('/managed-provider-context-one');
      final secondPaths = const AppPaths('/managed-provider-context-two');
      final gate = Completer<ProviderUsageSnapshot>();
      final adapter = _FakeAdapter(gate.future);

      installTestHomeStorage(filesystem: firstFs, paths: firstPaths);
      final dynamicUsage = ManagedProviderUsageRepository(
        storage: fakeHomeStorage(filesystem: firstFs),
      );
      final dynamicProviders = ManagedProviderRepository(
        storage: fakeHomeStorage(filesystem: firstFs),
        onProvidersDeleted: dynamicUsage.deleteMany,
      );
      await dynamicProviders.upsert(_provider());

      installTestHomeStorage(filesystem: secondFs, paths: secondPaths);
      await dynamicProviders.upsert(_provider());

      installTestHomeStorage(filesystem: firstFs, paths: firstPaths);
      final coordinator = ManagedProviderUsageCoordinator(
        providerRepository: dynamicProviders,
        usageRepository: dynamicUsage,
        catalog: ManagedProviderCatalog.fromContributions(queries: [adapter]),
        credentials: _NoCredentials(),
        http: _UnusedHttpClient(),
        fs: fs,
        basePath: '/tp',
      );

      final oldRequest = coordinator.refreshOne('p1');
      await Future<void>.delayed(Duration.zero);
      expect(adapter.calls, 1);

      await coordinator.invalidateForStorageContextChange();
      installTestHomeStorage(filesystem: secondFs, paths: secondPaths);
      gate.complete(_ready(remaining: '1.75'));

      await expectLater(
        oldRequest,
        throwsA(
          isA<ManagedProviderUsageInvalidated>().having(
            (error) => error.code,
            'code',
            ManagedProviderUsageInvalidationCode.refreshCancelled,
          ),
        ),
      );
      expect(await dynamicUsage.load(), isEmpty);
    },
  );

  test(
    'refresh failure preserves old measures and maps typed errors',
    () async {
      await providers.upsert(_provider());
      await usage.save(_ready());
      final adapter = _FakeAdapter(
        Future.value(_ready()),
        error: const ManagedProviderUsageQueryError(
          ManagedProviderUsageQueryErrorCode.authenticationFailed,
        ),
      );
      final coordinator = ManagedProviderUsageCoordinator(
        providerRepository: providers,
        usageRepository: usage,
        catalog: ManagedProviderCatalog.fromContributions(queries: [adapter]),
        credentials: _NoCredentials(),
        http: _UnusedHttpClient(),
        fs: fs,
        basePath: '/tp',
      );

      final result = await coordinator.refreshOne('p1');
      expect(result.status, ProviderUsageStatus.error);
      expect(result.lastErrorCode, 'authenticationFailed');
      expect(result.measures.single.remaining, '12.50');
      expect(result.lastErrorMessage, isNot(contains('token')));
    },
  );

  test(
    'queryOne normalizes transient results without changing the usage cache',
    () async {
      await providers.upsert(_provider());
      await usage.save(_ready());
      final cacheBefore = fs.files['/tp/usage-cache.json'];
      final adapter = _FakeAdapter(
        Future.value(_ready(remaining: '99.999999999999')),
      );
      final coordinator = ManagedProviderUsageCoordinator(
        providerRepository: providers,
        usageRepository: usage,
        catalog: ManagedProviderCatalog.fromContributions(queries: [adapter]),
        credentials: _NoCredentials(),
        http: _UnusedHttpClient(),
        fs: fs,
        basePath: '/tp',
      );

      final result = await coordinator.queryOne('p1');

      expect(result.status, ProviderUsageStatus.ready);
      expect(result.providerId, 'p1');
      expect(result.measures.single.remaining, '99.999999999999');
      expect(coordinator.snapshotFor('p1')!.measures.single.remaining, '12.50');
      expect(fs.files['/tp/usage-cache.json'], cacheBefore);
      expect((await usage.load()).single.measures.single.remaining, '12.50');
    },
  );

  test(
    'disabled providers are not queried and receive unsupported state',
    () async {
      await providers.upsert(_provider(enabled: false));
      final adapter = _FakeAdapter(Future.value(_ready()));
      final coordinator = ManagedProviderUsageCoordinator(
        providerRepository: providers,
        usageRepository: usage,
        catalog: ManagedProviderCatalog.fromContributions(queries: [adapter]),
        credentials: _NoCredentials(),
        http: _UnusedHttpClient(),
        fs: fs,
        basePath: '/tp',
      );

      final result = await coordinator.refreshAll();
      expect(result.single.status, ProviderUsageStatus.unsupported);
      expect(adapter.calls, 0);
    },
  );

  test('refreshAll is single-flight and aggregates providers', () async {
    await providers.upsert(_provider());
    final gate = Completer<ProviderUsageSnapshot>();
    final adapter = _FakeAdapter(gate.future);
    final coordinator = ManagedProviderUsageCoordinator(
      providerRepository: providers,
      usageRepository: usage,
      catalog: ManagedProviderCatalog.fromContributions(queries: [adapter]),
      credentials: _NoCredentials(),
      http: _UnusedHttpClient(),
      fs: fs,
      basePath: '/tp',
    );

    final targeted = coordinator.refreshOne('p1');
    final first = coordinator.refreshAll();
    final second = coordinator.refreshAll();
    await Future<void>.delayed(Duration.zero);
    expect(adapter.calls, 1);
    gate.complete(_ready());
    expect((await targeted).status, ProviderUsageStatus.ready);
    expect((await first).single.status, ProviderUsageStatus.ready);
    expect((await second).single.providerId, 'p1');
  });

  test('load restores persisted status bar IDs without querying', () async {
    await providers.upsert(_provider(id: 'a'));
    await providers.upsert(_provider(id: 'b'));
    await usage.save(_ready(id: 'a', fetchedAt: 100));
    await usage.save(_ready(id: 'b', fetchedAt: 200));
    await usage.saveStatusBarPreferences(
      const ManagedProviderUsageStatusBarPreferences(providerIds: ['b']),
    );
    final adapter = _PerProviderAdapter({});
    final coordinator = ManagedProviderUsageCoordinator(
      providerRepository: providers,
      usageRepository: usage,
      catalog: ManagedProviderCatalog.fromContributions(queries: [adapter]),
      credentials: _NoCredentials(),
      http: _UnusedHttpClient(),
      fs: fs,
      basePath: '/tp',
    );

    final loaded = await coordinator.load();

    expect(loaded.statusBar.providerIds, ['b']);
    expect(adapter.calls, 0);
  });

  test('refreshAll persists the largest percentage decrease', () async {
    await providers.upsert(_provider(id: 'a'));
    await providers.upsert(_provider(id: 'b'));
    await providers.upsert(_provider(id: 'c'));
    await usage.save(_ready(id: 'a', remaining: '100'));
    await usage.save(_ready(id: 'b', remaining: '20'));
    await usage.save(_ready(id: 'c', remaining: '1000'));
    await usage.saveStatusBarPreferences(
      const ManagedProviderUsageStatusBarPreferences(providerIds: ['c']),
    );
    final adapter = _PerProviderAdapter({
      'a': _ready(id: 'a', remaining: '90'),
      'b': _ready(id: 'b', remaining: '10'),
      'c': _ready(id: 'c', remaining: '1000'),
    });
    final coordinator = ManagedProviderUsageCoordinator(
      providerRepository: providers,
      usageRepository: usage,
      catalog: ManagedProviderCatalog.fromContributions(queries: [adapter]),
      credentials: _NoCredentials(),
      http: _UnusedHttpClient(),
      fs: fs,
      basePath: '/tp',
    );

    await coordinator.refreshAll();

    expect(coordinator.state.statusBar.providerIds, ['b']);
    expect((await usage.loadData()).statusBar.providerIds, ['b']);
  });

  test('refreshAll keeps persisted IDs when no value decreases', () async {
    await providers.upsert(_provider(id: 'a'));
    await providers.upsert(_provider(id: 'b'));
    await usage.save(_ready(id: 'a', remaining: '10'));
    await usage.save(_ready(id: 'b', remaining: '20'));
    await usage.saveStatusBarPreferences(
      const ManagedProviderUsageStatusBarPreferences(providerIds: ['b']),
    );
    final adapter = _PerProviderAdapter({
      'a': _ready(id: 'a', remaining: '10'),
      'b': _ready(id: 'b', remaining: '20'),
    });
    final coordinator = ManagedProviderUsageCoordinator(
      providerRepository: providers,
      usageRepository: usage,
      catalog: ManagedProviderCatalog.fromContributions(queries: [adapter]),
      credentials: _NoCredentials(),
      http: _UnusedHttpClient(),
      fs: fs,
      basePath: '/tp',
    );

    await coordinator.refreshAll();

    expect(coordinator.state.statusBar.providerIds, ['b']);
    expect((await usage.loadData()).statusBar.providerIds, ['b']);
  });

  test('a slow reload cannot overwrite a newer refreshed selection', () async {
    final blockingUsage = _BlockingLoadUsageRepository(fs: fs);
    final localProviders = ManagedProviderRepository(
      storage: fakeHomeStorage(filesystem: fs),
      fs: fs,
      configPath: '/tp/providers.json',
      onProvidersDeleted: blockingUsage.deleteMany,
    );
    await localProviders.upsert(_provider(id: 'a'));
    await localProviders.upsert(_provider(id: 'b'));
    await blockingUsage.save(_ready(id: 'a', remaining: '10'));
    await blockingUsage.save(_ready(id: 'b', remaining: '20'));
    await blockingUsage.saveStatusBarPreferences(
      const ManagedProviderUsageStatusBarPreferences(providerIds: ['b']),
    );
    final adapter = _PerProviderAdapter({
      'a': _ready(id: 'a', remaining: '9'),
      'b': _ready(id: 'b', remaining: '20'),
    });
    final coordinator = ManagedProviderUsageCoordinator(
      providerRepository: localProviders,
      usageRepository: blockingUsage,
      catalog: ManagedProviderCatalog.fromContributions(queries: [adapter]),
      credentials: _NoCredentials(),
      http: _UnusedHttpClient(),
      fs: fs,
      basePath: '/tp',
    );
    await coordinator.load();
    blockingUsage.blockLoads = true;

    final reload = coordinator.load();
    await blockingUsage.loadStarted.future;
    await coordinator.refreshAll();
    expect(coordinator.state.statusBar.providerIds, ['a']);
    blockingUsage.releaseLoad.complete();
    final loaded = await reload;

    expect(loaded.statusBar.providerIds, ['a']);
  });

  test('status bar count changes persist and fill selected IDs', () async {
    await providers.upsert(_provider(id: 'a'));
    await providers.upsert(_provider(id: 'b'));
    await providers.upsert(_provider(id: 'c'));
    final coordinator = ManagedProviderUsageCoordinator(
      providerRepository: providers,
      usageRepository: usage,
      catalog: ManagedProviderCatalog.fromContributions(),
      credentials: _NoCredentials(),
      http: _UnusedHttpClient(),
      fs: fs,
      basePath: '/tp',
    );

    await coordinator.setStatusBarProviderCount(2);

    expect(coordinator.state.statusBar.providerCount, 2);
    expect(coordinator.state.statusBar.providerIds, ['a', 'b']);
    final persisted = (await usage.loadData()).statusBar;
    expect(persisted.providerCount, 2);
    expect(persisted.providerIds, ['a', 'b']);
  });

  test('refreshOne also applies the decrease ordering', () async {
    await providers.upsert(_provider(id: 'a'));
    await providers.upsert(_provider(id: 'b'));
    await usage.save(_ready(id: 'a', remaining: '10'));
    await usage.save(_ready(id: 'b', remaining: '20'));
    await usage.saveStatusBarPreferences(
      const ManagedProviderUsageStatusBarPreferences(providerIds: ['b']),
    );
    final adapter = _PerProviderAdapter({
      'a': _ready(id: 'a', remaining: '9'),
      'b': _ready(id: 'b', remaining: '20'),
    });
    final coordinator = ManagedProviderUsageCoordinator(
      providerRepository: providers,
      usageRepository: usage,
      catalog: ManagedProviderCatalog.fromContributions(queries: [adapter]),
      credentials: _NoCredentials(),
      http: _UnusedHttpClient(),
      fs: fs,
      basePath: '/tp',
    );

    await coordinator.refreshOne('a');

    expect(coordinator.state.statusBar.providerIds, ['a']);
    expect((await usage.loadData()).statusBar.providerIds, ['a']);
  });

  test(
    'disabled selected provider falls back to an enabled provider',
    () async {
      await providers.upsert(_provider(id: 'a'));
      await providers.upsert(_provider(id: 'b'));
      await usage.saveStatusBarPreferences(
        const ManagedProviderUsageStatusBarPreferences(providerIds: ['a']),
      );
      await providers.upsert(_provider(id: 'a', enabled: false));
      final coordinator = ManagedProviderUsageCoordinator(
        providerRepository: providers,
        usageRepository: usage,
        catalog: ManagedProviderCatalog.fromContributions(),
        credentials: _NoCredentials(),
        http: _UnusedHttpClient(),
        fs: fs,
        basePath: '/tp',
      );

      final loaded = await coordinator.load();

      expect(loaded.statusBar.providerIds, ['b']);
    },
  );

  test(
    'a disabled provider invalidates a blocked request before commit',
    () async {
      await providers.upsert(_provider());
      final gate = Completer<ProviderUsageSnapshot>();
      final adapter = _FakeAdapter(gate.future);
      final coordinator = ManagedProviderUsageCoordinator(
        providerRepository: providers,
        usageRepository: usage,
        catalog: ManagedProviderCatalog.fromContributions(queries: [adapter]),
        credentials: _NoCredentials(),
        http: _UnusedHttpClient(),
        fs: fs,
        basePath: '/tp',
      );

      final pending = coordinator.refreshOne('p1');
      await Future<void>.delayed(Duration.zero);
      await providers.upsert(_provider(enabled: false));
      final disabled = await coordinator.refreshAll();
      expect(disabled.single.status, ProviderUsageStatus.unsupported);
      gate.complete(_ready());
      await expectLater(
        pending,
        throwsA(
          isA<ManagedProviderUsageInvalidated>().having(
            (error) => error.code,
            'code',
            ManagedProviderUsageInvalidationCode.providerChanged,
          ),
        ),
      );
      expect(
        coordinator.snapshotFor('p1')!.status,
        ProviderUsageStatus.unsupported,
      );
      expect(
        (await usage.load()).single.status,
        ProviderUsageStatus.unsupported,
      );
    },
  );

  test(
    'a credential change waits for the old request, then refreshes once',
    () async {
      await providers.upsert(_provider());
      final gate = Completer<ProviderUsageSnapshot>();
      final adapter = _FakeAdapter(gate.future);
      final coordinator = ManagedProviderUsageCoordinator(
        providerRepository: providers,
        usageRepository: usage,
        catalog: ManagedProviderCatalog.fromContributions(queries: [adapter]),
        credentials: _NoCredentials(),
        http: _UnusedHttpClient(),
        fs: fs,
        basePath: '/tp',
      );

      final oldRequest = coordinator.refreshOne('p1');
      await Future<void>.delayed(Duration.zero);
      final externalProviders = ManagedProviderRepository(
        storage: fakeHomeStorage(filesystem: fs),
        fs: fs,
        configPath: '/tp/providers.json',
        onProvidersDeleted: usage.deleteMany,
      );
      await externalProviders.upsert(
        _provider().copyWith(
          credentialSource: const ManagedProviderOwnSecret(
            secretRef: 'managed-provider:p1-new',
          ),
        ),
      );
      final replacement = coordinator.refreshOne('p1');
      final oldInvalidation = expectLater(
        oldRequest,
        throwsA(
          isA<ManagedProviderUsageInvalidated>().having(
            (error) => error.code,
            'code',
            ManagedProviderUsageInvalidationCode.providerChanged,
          ),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(adapter.calls, 1);
      gate.complete(_ready(remaining: '9.25'));
      final result = await replacement;
      await oldInvalidation;
      expect(result.status, ProviderUsageStatus.ready);
      expect(adapter.calls, 2);
      expect((await usage.load()).single.measures.single.remaining, '9.25');
    },
  );

  test('a deleted provider cannot commit a late result', () async {
    await providers.upsert(_provider());
    final gate = Completer<ProviderUsageSnapshot>();
    final adapter = _FakeAdapter(gate.future);
    final coordinator = ManagedProviderUsageCoordinator(
      providerRepository: providers,
      usageRepository: usage,
      catalog: ManagedProviderCatalog.fromContributions(queries: [adapter]),
      credentials: _NoCredentials(),
      http: _UnusedHttpClient(),
      fs: fs,
      basePath: '/tp',
    );

    final pending = coordinator.refreshOne('p1');
    await Future<void>.delayed(Duration.zero);
    await providers.delete('p1');
    gate.complete(_ready());
    await expectLater(
      pending,
      throwsA(
        isA<ManagedProviderUsageInvalidated>().having(
          (error) => error.code,
          'code',
          ManagedProviderUsageInvalidationCode.providerDeleted,
        ),
      ),
    );
    expect(coordinator.providers, isEmpty);
    expect(coordinator.snapshotFor('p1'), isNull);
    expect(await usage.load(), isEmpty);
  });

  test('cancel then refreshOne queues a committed successor', () async {
    await providers.upsert(_provider());
    final firstGate = Completer<ProviderUsageSnapshot>();
    final secondGate = Completer<ProviderUsageSnapshot>();
    final adapter = _QueuedAdapter([firstGate.future, secondGate.future]);
    final coordinator = ManagedProviderUsageCoordinator(
      providerRepository: providers,
      usageRepository: usage,
      catalog: ManagedProviderCatalog.fromContributions(queries: [adapter]),
      credentials: _NoCredentials(),
      http: _UnusedHttpClient(),
      fs: fs,
      basePath: '/tp',
    );

    final cancelled = coordinator.refreshOne('p1');
    await Future<void>.delayed(Duration.zero);
    await coordinator.cancelForProvider('p1');
    final shared = coordinator.refreshOne('p1');
    await Future<void>.delayed(Duration.zero);
    expect(adapter.calls, 1);
    firstGate.complete(_ready(remaining: '11.00'));
    await expectLater(
      cancelled,
      throwsA(
        isA<ManagedProviderUsageInvalidated>().having(
          (error) => error.code,
          'code',
          ManagedProviderUsageInvalidationCode.refreshCancelled,
        ),
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(adapter.calls, 2);
    secondGate.complete(_ready(remaining: '8.50'));
    final result = await shared;
    expect(result.status, ProviderUsageStatus.ready);
    expect(coordinator.snapshotFor('p1')!.measures.single.remaining, '8.50');
    expect((await usage.load()).single.measures.single.remaining, '8.50');
  });

  test('cancellation linearizes behind a blocked commit', () async {
    final blockingUsage = _BlockingUsageRepository(fs: fs);
    await providers.upsert(_provider());
    final adapter = _QueuedAdapter([
      Future.value(_ready(remaining: '11.00')),
      Future.value(_ready(remaining: '8.50')),
    ]);
    final coordinator = ManagedProviderUsageCoordinator(
      providerRepository: providers,
      usageRepository: blockingUsage,
      catalog: ManagedProviderCatalog.fromContributions(queries: [adapter]),
      credentials: _NoCredentials(),
      http: _UnusedHttpClient(),
      fs: fs,
      basePath: '/tp',
    );

    final oldResult = coordinator.refreshOne('p1');
    await blockingUsage.saveStarted.future;
    var cancellationCompleted = false;
    final cancellation = coordinator.cancelForProvider('p1');
    cancellation.then((_) => cancellationCompleted = true);
    await Future<void>.delayed(Duration.zero);
    expect(cancellationCompleted, isFalse);
    final oldInvalidation = expectLater(
      oldResult,
      throwsA(
        isA<ManagedProviderUsageInvalidated>().having(
          (error) => error.code,
          'code',
          ManagedProviderUsageInvalidationCode.refreshCancelled,
        ),
      ),
    );
    blockingUsage.release.complete();
    await cancellation;
    await oldInvalidation;
    expect(adapter.calls, 1);
    expect(await blockingUsage.load(), isEmpty);

    final successor = await coordinator.refreshOne('p1');
    expect(successor.measures.single.remaining, '8.50');
    expect(adapter.calls, 2);
    expect(
      (await blockingUsage.load()).single.measures.single.remaining,
      '8.50',
    );
  });

  test(
    'save failure after cancellation intent becomes typed invalidation',
    () async {
      final failingUsage = _ThrowingUsageRepository(fs: fs);
      await providers.upsert(_provider());
      final coordinator = ManagedProviderUsageCoordinator(
        providerRepository: providers,
        usageRepository: failingUsage,
        catalog: ManagedProviderCatalog.fromContributions(queries: [
          _FakeAdapter(Future.value(_ready())),
        ]),
        credentials: _NoCredentials(),
        http: _UnusedHttpClient(),
        fs: fs,
        basePath: '/tp',
      );

      final oldResult = coordinator.refreshOne('p1');
      await failingUsage.saveStarted.future;
      final cancellation = coordinator.cancelForProvider('p1');
      failingUsage.release.complete();

      await expectLater(
        oldResult,
        throwsA(
          isA<ManagedProviderUsageInvalidated>().having(
            (error) => error.code,
            'code',
            ManagedProviderUsageInvalidationCode.refreshCancelled,
          ),
        ),
      );
      await cancellation;
      expect(coordinator.snapshotFor('p1'), isNull);
      expect(await failingUsage.load(), isEmpty);
    },
  );

  test('ordinary save failure is a redacted typed persistence error', () async {
    final failingUsage = _ThrowingUsageRepository(fs: fs)..release.complete();
    await providers.upsert(_provider());
    final coordinator = ManagedProviderUsageCoordinator(
      providerRepository: providers,
      usageRepository: failingUsage,
      catalog: ManagedProviderCatalog.fromContributions(queries: [
        _FakeAdapter(Future.value(_ready())),
      ]),
      credentials: _NoCredentials(),
      http: _UnusedHttpClient(),
      fs: fs,
      basePath: '/tp',
    );

    await expectLater(
      coordinator.refreshOne('p1'),
      throwsA(
        isA<ManagedProviderUsagePersistenceError>().having(
          (error) => error.message,
          'message',
          isNot(contains('/tp/usage-cache.json')),
        ),
      ),
    );
    expect(coordinator.snapshotFor('p1'), isNull);
    expect(await failingUsage.load(), isEmpty);
  });

  test(
    'disabled snapshot save is serialized against re-enable mutation',
    () async {
      final blockingUsage = _BlockingUsageRepository(fs: fs);
      final disabledProviders = ManagedProviderRepository(
        storage: fakeHomeStorage(filesystem: fs),
        fs: fs,
        configPath: '/tp/providers.json',
        onProvidersDeleted: blockingUsage.deleteMany,
      );
      await disabledProviders.upsert(_provider(enabled: false));
      final coordinator = ManagedProviderUsageCoordinator(
        providerRepository: disabledProviders,
        usageRepository: blockingUsage,
        catalog: ManagedProviderCatalog.fromContributions(),
        credentials: _NoCredentials(),
        http: _UnusedHttpClient(),
        fs: fs,
        basePath: '/tp',
      );

      final refresh = coordinator.refreshAll();
      await blockingUsage.saveStarted.future;
      var reenableCompleted = false;
      final reenable = disabledProviders.upsert(_provider());
      reenable.then((_) => reenableCompleted = true);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(reenableCompleted, isFalse);
      blockingUsage.release.complete();
      await refresh;
      await reenable;
      expect((await disabledProviders.load()).single.enabled, isTrue);
      expect(
        (await blockingUsage.load()).single.status,
        ProviderUsageStatus.unsupported,
      );
    },
  );
}

class _BlockingLoadUsageRepository extends ManagedProviderUsageRepository {
  _BlockingLoadUsageRepository({required InMemoryFilesystem fs})
    : super(
        storage: fakeHomeStorage(filesystem: fs),
        fs: fs,
        cachePath: '/tp/usage-cache.json',
      );

  final loadStarted = Completer<void>();
  final releaseLoad = Completer<void>();
  bool blockLoads = false;

  @override
  Future<
    ({
      List<ProviderUsageSnapshot> snapshots,
      ManagedProviderUsageStatusBarPreferences statusBar,
    })
  >
  loadData() async {
    final data = await super.loadData();
    if (blockLoads) {
      blockLoads = false;
      loadStarted.complete();
      await releaseLoad.future;
    }
    return data;
  }
}

class _BlockingUsageRepository extends ManagedProviderUsageRepository {
  _BlockingUsageRepository({required InMemoryFilesystem fs})
    : super(
        storage: fakeHomeStorage(filesystem: fs),
        fs: fs,
        cachePath: '/tp/usage-cache.json',
      );

  final saveStarted = Completer<void>();
  final release = Completer<void>();

  @override
  Future<bool> saveIf(
    ProviderUsageSnapshot snapshot, {
    required bool Function() shouldCommit,
  }) async {
    if (!saveStarted.isCompleted) saveStarted.complete();
    await release.future;
    return super.saveIf(snapshot, shouldCommit: shouldCommit);
  }
}

class _ThrowingUsageRepository extends ManagedProviderUsageRepository {
  _ThrowingUsageRepository({required InMemoryFilesystem fs})
    : super(
        storage: fakeHomeStorage(filesystem: fs),
        fs: fs,
        cachePath: '/tp/usage-cache.json',
      );

  final saveStarted = Completer<void>();
  final release = Completer<void>();

  @override
  Future<bool> saveIf(
    ProviderUsageSnapshot snapshot, {
    required bool Function() shouldCommit,
  }) async {
    if (!saveStarted.isCompleted) saveStarted.complete();
    await release.future;
    throw StateError('storage path and secret must not escape');
  }
}

class _NoCredentials implements ProviderCredentialResolver {
  @override
  Future<ProviderCredentialScope?> resolve(ManagedProvider provider) async =>
      null;
}

class _UnusedHttpClient implements ProviderUsageHttpClient {
  @override
  Future<ProviderUsageHttpResponse> send(ProviderUsageHttpRequest request) {
    throw StateError('not used');
  }
}
