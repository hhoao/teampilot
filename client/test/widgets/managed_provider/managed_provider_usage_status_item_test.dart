import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/services/provider_usage/managed_provider_cli_binding.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/managed_provider_cubit.dart';
import 'package:teampilot/cubits/managed_provider_usage_cubit.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/models/managed_provider_usage_status_bar_preferences.dart';
import 'package:teampilot/repositories/managed_provider_repository.dart';
import 'package:teampilot/repositories/managed_provider_usage_repository.dart';
import 'package:teampilot/services/provider_usage/managed_provider_usage_coordinator.dart'
    show ManagedProviderUsageCoordinator;
import 'package:teampilot/services/provider_usage/managed_provider_catalog.dart';
import 'package:teampilot/widgets/managed_provider/managed_provider_usage_panel.dart';
import 'package:teampilot/widgets/managed_provider/managed_provider_usage_status_item.dart';
import 'package:teampilot/widgets/workspace_status_bar/workspace_status_bar.dart';

import '../../support/in_memory_filesystem.dart';
import 'package:teampilot/l10n/l10n_compat.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

ManagedProvider _provider({String id = 'p1', String name = 'Example'}) =>
    ManagedProvider(
      id: id,
      name: name,
      kind: ManagedProviderKind.apiBalance,
      queryId: 'fake',
      credentialSource: const ManagedProviderOwnSecret(
        secretRef: 'managed-provider:p1',
      ),
      endpointConfig: ManagedProviderEndpointConfig(
        url: 'https://example.test/usage',
      ),
    );

ProviderUsageSnapshot _snapshot({
  String id = 'p1',
  ProviderUsageStatus status = ProviderUsageStatus.ready,
  String remaining = '12.50',
  int fetchedAt = 100,
}) => ProviderUsageSnapshot(
  providerId: id,
  status: status,
  measures: [
    ProviderUsageMeasure(
      label: 'Balance',
      kind: ProviderUsageMeasureKind.balance,
      remaining: remaining,
      unit: 'USD',
    ),
  ],
  fetchedAt: fetchedAt,
  staleAt: status == ProviderUsageStatus.stale ? 1 : 1_000,
  lastErrorMessage: status == ProviderUsageStatus.error
      ? 'Unable to query provider usage.'
      : null,
);

class _Adapter implements ManagedProviderUsageQuery {
  _Adapter(this.result);

  Future<ProviderUsageSnapshot> result;
  int calls = 0;

  @override
  String get id => 'fake';

  @override
  Future<ProviderUsageSnapshot> fetch(
    ManagedProvider provider,
    ManagedProviderQueryContext context,
  ) async {
    calls++;
    return result;
  }
}

class _NoCredentials implements ProviderCredentialResolver {
  @override
  Future<ProviderCredentialScope> resolve(ManagedProvider provider) async =>
      ManagedProviderCredentialScope(const {});
}

class _NoHttp implements ProviderUsageHttpClient {
  @override
  Future<ProviderUsageHttpResponse> send(ProviderUsageHttpRequest request) {
    return Future.error(StateError('HTTP should be owned by the adapter'));
  }
}

void main() {
  late InMemoryFilesystem fs;
  late ManagedProviderRepository providers;
  late ManagedProviderCubit providerCubit;
  late ManagedProviderUsageCubit usageCubit;
  late _Adapter adapter;

  setUp(() async {
    fs = InMemoryFilesystem();
    final usage = ManagedProviderUsageRepository(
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
    adapter = _Adapter(Future.value(_snapshot()));
    final coordinator = ManagedProviderUsageCoordinator(
      providerRepository: providers,
      usageRepository: usage,
      catalog: ManagedProviderCatalog.fromContributions(queries: [adapter]),
      credentials: _NoCredentials(),
      http: _NoHttp(),
      fs: fs,
      basePath: '/tp',
    );
    await providers.upsert(_provider());
    providerCubit = ManagedProviderCubit(
      binding: ManagedProviderCliBinding(registry: AgentCatalog.instance),
      repository: providers,
    );
    usageCubit = ManagedProviderUsageCubit(coordinator: coordinator);
  });

  tearDown(() async {
    await providerCubit.close();
    await usageCubit.close();
  });

  Future<void> pumpItem(
    WidgetTester tester, {
    required Iterable<ManagedProvider> providers,
    required Map<String, ProviderUsageSnapshot> snapshots,
    VoidCallback? onManage,
    ManagedProviderUsageLoadStatus usageStatus =
        ManagedProviderUsageLoadStatus.ready,
    bool isRefreshing = false,
    int providerCount = 1,
    List<String> providerIds = const [],
    List<WorkspaceStatusBarItem> trailingItems = const [],
  }) async {
    providerCubit.emit(
      ManagedProviderState(
        status: ManagedProviderLoadStatus.ready,
        providers: providers,
      ),
    );
    usageCubit.emit(
      ManagedProviderUsageState(
        status: usageStatus,
        snapshots: snapshots,
        isRefreshing: isRefreshing,
        statusBar: ManagedProviderUsageStatusBarPreferences(
          providerCount: providerCount,
          providerIds: providerIds,
        ),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: appLocalizationsSupportedLocales,
        home: MultiBlocProvider(
          providers: [
            BlocProvider.value(value: providerCubit),
            BlocProvider.value(value: usageCubit),
          ],
          child: Scaffold(
            body: WorkspaceStatusBar(
              leadingItems: [
                ManagedProviderUsageStatusItem(onManage: onManage),
              ],
              trailingItems: trailingItems,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets(
    'two enabled providers show only the initial provider by default',
    (tester) async {
      final codex = ManagedProvider(
        id: 'p1',
        name: 'Codex',
        kind: ManagedProviderKind.subscriptionQuota,
        queryId: 'http-json',
        credentialSource: const ManagedProviderOwnSecret(
          secretRef: 'managed-provider:p1',
        ),
        endpointConfig: ManagedProviderEndpointConfig(
          url: 'https://chatgpt.com/backend-api/wham/usage',
        ),
      );
      final claude = ManagedProvider(
        id: 'p2',
        name: 'Claude',
        kind: ManagedProviderKind.subscriptionQuota,
        queryId: 'http-json',
        credentialSource: const ManagedProviderOwnSecret(
          secretRef: 'managed-provider:p1',
        ),
        endpointConfig: ManagedProviderEndpointConfig(
          url: 'https://api.anthropic.com/api/oauth/usage',
        ),
      );
      await pumpItem(
        tester,
        providers: [codex, claude],
        snapshots: {
          'p1': ProviderUsageSnapshot(
            providerId: 'p1',
            status: ProviderUsageStatus.ready,
            fetchedAt: 100,
            measures: [
              ProviderUsageMeasure(
                label: 'Balance',
                kind: ProviderUsageMeasureKind.balance,
                remaining: '12.50',
                unit: 'USD',
              ),
            ],
          ),
          'p2': ProviderUsageSnapshot(
            providerId: 'p2',
            status: ProviderUsageStatus.ready,
            fetchedAt: 200,
            measures: [
              ProviderUsageMeasure(
                label: 'Balance',
                kind: ProviderUsageMeasureKind.balance,
                remaining: '99.00',
                unit: 'USD',
              ),
            ],
          ),
        },
      );

      expect(
        find.byKey(const Key('managed-provider-usage-brand-icons')),
        findsNothing,
      );
      expect(
        find.byKey(const Key('managed-provider-brand-p1')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('managed-provider-brand-p2')), findsNothing);
      expect(find.text('12.50 USD'), findsOneWidget);
      expect(find.text('99.00 USD'), findsNothing);
      expect(find.text('2'), findsNothing);
      expect(find.byIcon(Icons.account_balance_wallet_outlined), findsNothing);
    },
  );

  testWidgets('stored selection drives the visible provider', (tester) async {
    final a = _provider(id: 'p1', name: 'A');
    final b = _provider(id: 'p2', name: 'B');
    final snapshots = {
      'p1': _snapshot(id: 'p1', remaining: '10'),
      'p2': _snapshot(id: 'p2', remaining: '20'),
    };
    await pumpItem(
      tester,
      providers: [a, b],
      snapshots: snapshots,
      providerIds: const ['p2'],
    );

    expect(find.byKey(const Key('managed-provider-brand-p2')), findsOneWidget);
    expect(find.byKey(const Key('managed-provider-brand-p1')), findsNothing);
    expect(find.text('20 USD'), findsOneWidget);

    usageCubit.emit(
      ManagedProviderUsageState(
        status: ManagedProviderUsageLoadStatus.ready,
        snapshots: {
          ...snapshots,
          'p1': _snapshot(id: 'p1', remaining: '9', fetchedAt: 150),
        },
        statusBar: const ManagedProviderUsageStatusBarPreferences(
          providerIds: ['p1'],
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.byKey(const Key('managed-provider-brand-p1')), findsOneWidget);
    expect(find.byKey(const Key('managed-provider-brand-p2')), findsNothing);
    expect(find.text('9 USD'), findsOneWidget);
  });

  testWidgets('configured count renders multiple provider summaries', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(500, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final a = _provider(id: 'p1', name: 'A');
    final b = _provider(id: 'p2', name: 'B');
    await pumpItem(
      tester,
      providers: [a, b],
      snapshots: {
        'p1': _snapshot(id: 'p1', remaining: '9'),
        'p2': _snapshot(id: 'p2', remaining: '20'),
      },
      providerCount: 2,
      providerIds: const ['p2', 'p1'],
      trailingItems: [_ProbeItem('trailing')],
    );

    expect(find.byKey(const Key('managed-provider-brand-p1')), findsOneWidget);
    expect(find.byKey(const Key('managed-provider-brand-p2')), findsOneWidget);
    expect(find.text('9 USD'), findsOneWidget);
    expect(find.text('20 USD'), findsOneWidget);
    expect(
      find.byKey(const Key('managed-provider-usage-status-scroll')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'one enabled provider shows single brand mark and no wallet icon',
    (tester) async {
      final codex = ManagedProvider(
        id: 'p1',
        name: 'Codex',
        kind: ManagedProviderKind.subscriptionQuota,
        queryId: 'http-json',
        credentialSource: const ManagedProviderOwnSecret(
          secretRef: 'managed-provider:p1',
        ),
        endpointConfig: ManagedProviderEndpointConfig(
          url: 'https://chatgpt.com/backend-api/wham/usage',
        ),
      );
      await pumpItem(tester, providers: [codex], snapshots: {});

      expect(
        find.byKey(const Key('managed-provider-brand-p1')),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.account_balance_wallet_outlined), findsNothing);
      expect(
        find.byKey(const Key('managed-provider-usage-brand-icons')),
        findsNothing,
      );
      final icon = tester.getRect(
        find.byKey(const Key('managed-provider-brand-p1')),
      );
      final label = tester.getRect(
        find.byKey(const Key('managed-provider-usage-status-label')),
      );
      expect((icon.center.dy - label.center.dy).abs(), lessThanOrEqualTo(1));
    },
  );

  testWidgets(
    'loading with cached snapshots keeps brand marks instead of a spinner',
    (tester) async {
      final codex = ManagedProvider(
        id: 'p1',
        name: 'Codex',
        kind: ManagedProviderKind.subscriptionQuota,
        queryId: 'http-json',
        credentialSource: const ManagedProviderOwnSecret(
          secretRef: 'managed-provider:p1',
        ),
        endpointConfig: ManagedProviderEndpointConfig(
          url: 'https://chatgpt.com/backend-api/wham/usage',
        ),
      );
      await pumpItem(
        tester,
        providers: [codex],
        snapshots: {'p1': _snapshot()},
        usageStatus: ManagedProviderUsageLoadStatus.loading,
      );

      expect(
        find.byKey(const Key('managed-provider-brand-p1')),
        findsOneWidget,
      );
      expect(find.byType(CircularProgressIndicator), findsNothing);
    },
  );

  testWidgets('disabled provider is omitted from the status segment', (
    tester,
  ) async {
    final enabled = _provider(id: 'p1');
    final disabled = ManagedProvider(
      id: 'p2',
      name: 'Disabled',
      kind: ManagedProviderKind.apiBalance,
      queryId: 'fake',
      credentialSource: const ManagedProviderOwnSecret(
        secretRef: 'managed-provider:p1',
      ),
      enabled: false,
      endpointConfig: ManagedProviderEndpointConfig(
        url: 'https://example.test/usage',
      ),
    );
    await pumpItem(tester, providers: [enabled, disabled], snapshots: {});

    expect(find.byKey(const Key('managed-provider-brand-p1')), findsOneWidget);
    expect(find.byKey(const Key('managed-provider-brand-p2')), findsNothing);
    expect(
      find.byKey(const Key('managed-provider-usage-brand-icons')),
      findsNothing,
    );
  });

  testWidgets('one enabled stale provider shows brand mark without warning', (
    tester,
  ) async {
    await pumpItem(
      tester,
      providers: [_provider()],
      snapshots: {'p1': _snapshot(status: ProviderUsageStatus.stale)},
    );

    expect(find.byKey(const Key('managed-provider-brand-p1')), findsOneWidget);
    expect(
      find.byKey(const Key('managed-provider-usage-warning')),
      findsNothing,
    );
  });

  testWidgets(
    'two enabled providers, focused one healthy, other stale shows no warning',
    (tester) async {
      final a = _provider(id: 'p1', name: 'A');
      final b = _provider(id: 'p2', name: 'B');
      await pumpItem(
        tester,
        providers: [a, b],
        snapshots: {
          // p1 is the initial selection; p2 (stale) stays off-screen.
          'p1': ProviderUsageSnapshot(
            providerId: 'p1',
            status: ProviderUsageStatus.ready,
            fetchedAt: 200,
            measures: [
              ProviderUsageMeasure(
                label: 'Balance',
                kind: ProviderUsageMeasureKind.balance,
                remaining: '12.50',
                unit: 'USD',
              ),
            ],
          ),
          'p2': _snapshot(id: 'p2', status: ProviderUsageStatus.stale),
        },
      );

      expect(
        find.byKey(const Key('managed-provider-brand-p1')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('managed-provider-brand-p2')), findsNothing);
      expect(
        find.byKey(const Key('managed-provider-usage-warning')),
        findsNothing,
      );
    },
  );

  testWidgets(
    'focused healthy provider stays calm when another enabled provider errors',
    (tester) async {
      final a = _provider(id: 'p1', name: 'A');
      final b = _provider(id: 'p2', name: 'B');
      await pumpItem(
        tester,
        providers: [a, b],
        snapshots: {
          'p1': ProviderUsageSnapshot(
            providerId: 'p1',
            status: ProviderUsageStatus.ready,
            fetchedAt: 200,
            measures: [
              ProviderUsageMeasure(
                label: 'Balance',
                kind: ProviderUsageMeasureKind.balance,
                remaining: '12.50',
                unit: 'USD',
              ),
            ],
          ),
          'p2': _snapshot(id: 'p2', status: ProviderUsageStatus.error),
        },
      );

      expect(
        find.byKey(const Key('managed-provider-brand-p1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('managed-provider-usage-warning')),
        findsNothing,
      );
    },
  );

  testWidgets('focused error provider shows warning', (tester) async {
    final a = _provider(id: 'p1', name: 'A');
    final b = _provider(id: 'p2', name: 'B');
    await pumpItem(
      tester,
      providers: [a, b],
      snapshots: {
        'p1': _snapshot(id: 'p1', status: ProviderUsageStatus.error),
        'p2': ProviderUsageSnapshot(
          providerId: 'p2',
          status: ProviderUsageStatus.ready,
          fetchedAt: 50,
          measures: [
            ProviderUsageMeasure(
              label: 'Balance',
              kind: ProviderUsageMeasureKind.balance,
              remaining: '1',
              unit: 'USD',
            ),
          ],
        ),
      },
    );

    // p1 is the initial selection and owns the warning.
    expect(find.byKey(const Key('managed-provider-brand-p1')), findsOneWidget);
    expect(
      find.byKey(const Key('managed-provider-usage-warning')),
      findsOneWidget,
    );
  });

  testWidgets('shows a cached stale value without warning or querying', (
    tester,
  ) async {
    await pumpItem(
      tester,
      providers: [_provider()],
      snapshots: {'p1': _snapshot(status: ProviderUsageStatus.stale)},
    );

    expect(find.text('12.50 USD'), findsWidgets);
    expect(
      find.byKey(const Key('managed-provider-usage-warning')),
      findsNothing,
    );
    expect(adapter.calls, 0);
  });

  testWidgets('status label honors displayConfig decimal places', (
    tester,
  ) async {
    final provider = ManagedProvider(
      id: 'p1',
      name: 'CodeBuddy',
      kind: ManagedProviderKind.apiBalance,
      queryId: 'codebuddy-credits',
      credentialSource: const ManagedProviderOwnSecret(
        secretRef: 'managed-provider:p1',
      ),
      endpointConfig: ManagedProviderEndpointConfig(
        url: 'https://www.codebuddy.cn/billing/meter/get-user-resource-summary',
      ),
      displayConfig: ManagedProviderDisplayConfig(
        unit: 'credits',
        decimalPlaces: 2,
      ),
    );
    await pumpItem(
      tester,
      providers: [provider],
      snapshots: {
        'p1': ProviderUsageSnapshot(
          providerId: 'p1',
          status: ProviderUsageStatus.ready,
          fetchedAt: 100,
          measures: [
            ProviderUsageMeasure(
              label: 'Credits',
              kind: ProviderUsageMeasureKind.balance,
              remaining: '2476.53000001',
              unit: 'credits',
            ),
          ],
        ),
      },
    );

    expect(find.text('2476.53 credits'), findsOneWidget);
    expect(find.text('2476.53000001 credits'), findsNothing);
  });

  testWidgets('opens a 360px panel with refresh and management actions', (
    tester,
  ) async {
    var manageCalls = 0;
    await pumpItem(
      tester,
      providers: [_provider()],
      snapshots: {'p1': _snapshot()},
      onManage: () => manageCalls++,
    );

    final statusItem = find.byKey(
      const Key('managed-provider-usage-status-item'),
    );
    expect(tester.getSize(statusItem).width, greaterThan(0));
    await tester.tap(statusItem);
    for (var i = 0; i < 50 && adapter.calls == 0; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(adapter.calls, 1);

    final panel = tester.widget<SizedBox>(
      find.byKey(const Key('managed-provider-usage-panel')),
    );
    expect(panel.width, ManagedProviderUsagePanel.panelWidth);
    expect(
      find.ancestor(
        of: find.byKey(const Key('managed-provider-usage-panel')),
        matching: find.byType(ScaleTransition),
      ),
      findsNothing,
    );
    expect(find.text('12.50 USD'), findsWidgets);

    await tester.tap(find.byKey(const Key('managed-provider-usage-refresh')));
    await tester.pump();
    expect(adapter.calls, 2);

    await tester.tap(find.byKey(const Key('managed-provider-usage-manage')));
    expect(manageCalls, 1);
  });

  testWidgets(
    'renders an explicit empty state and does not overflow narrowly',
    (tester) async {
      await pumpItem(tester, providers: const [], snapshots: const {});
      await tester.tap(
        find.byKey(const Key('managed-provider-usage-status-item')),
      );
      await tester.pumpAndSettle();

      expect(find.text('No managed providers'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('trailing-only items stay right aligned', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WorkspaceStatusBar(items: [_ProbeItem('trailing')]),
        ),
      ),
    );

    expect(
      tester.getCenter(find.byKey(const Key('status-probe-trailing'))).dx,
      greaterThan(400),
    );
  });

  testWidgets('keeps legacy items on the right of leading items', (
    tester,
  ) async {
    final leading = _ProbeItem('leading');
    final trailing = _ProbeItem('trailing');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WorkspaceStatusBar(
            leadingItems: [leading],
            trailingItems: [trailing],
          ),
        ),
      ),
    );
    expect(
      tester.getCenter(find.byKey(const Key('status-probe-leading'))).dx,
      lessThan(
        tester.getCenter(find.byKey(const Key('status-probe-trailing'))).dx,
      ),
    );
  });
}

class _ProbeItem implements WorkspaceStatusBarItem {
  _ProbeItem(this.name);

  final String name;

  @override
  String get id => name;

  @override
  Widget buildSegment(BuildContext context, {required bool compact}) =>
      SizedBox(key: Key('status-probe-$name'), width: 20, height: 20);
}
