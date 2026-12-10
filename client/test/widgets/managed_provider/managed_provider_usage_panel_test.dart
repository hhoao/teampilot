import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/services/provider_usage/managed_provider_cli_binding.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot/cubits/managed_provider_cubit.dart';
import 'package:teampilot/cubits/managed_provider_usage_cubit.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/repositories/managed_provider_repository.dart';
import 'package:teampilot/repositories/managed_provider_usage_repository.dart';
import 'package:teampilot/services/provider_usage/managed_provider_usage_coordinator.dart'
    show ManagedProviderUsageCoordinator;
import 'package:teampilot/services/provider_usage/managed_provider_catalog.dart';
import 'package:teampilot/widgets/managed_provider/managed_provider_usage_panel.dart';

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
    );

ProviderUsageSnapshot _snapshot({
  String id = 'p1',
  ProviderUsageStatus status = ProviderUsageStatus.ready,
}) => ProviderUsageSnapshot(
  providerId: id,
  status: status,
  measures: [
    ProviderUsageMeasure(
      label: 'Balance',
      kind: ProviderUsageMeasureKind.balance,
      remaining: '8.00',
      unit: 'USD',
    ),
  ],
  fetchedAt: 100,
  staleAt: 1_000,
  lastErrorMessage: status == ProviderUsageStatus.error ? 'network' : null,
);

class _Adapter implements ManagedProviderUsageQuery {
  @override
  String get id => 'fake';

  @override
  Future<ProviderUsageSnapshot> fetch(
    ManagedProvider provider,
    ManagedProviderQueryContext context,
  ) async => _snapshot(id: provider.id);
}

class _NoCredentials implements ProviderCredentialResolver {
  @override
  Future<ProviderCredentialScope> resolve(ManagedProvider provider) async =>
      ManagedProviderCredentialScope(const {});
}

class _NoHttp implements ProviderUsageHttpClient {
  @override
  Future<ProviderUsageHttpResponse> send(ProviderUsageHttpRequest request) =>
      Future.error(StateError('HTTP should be owned by the adapter'));
}

ManagedProvider _codexProvider() => ManagedProvider(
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

void main() {
  testWidgets('panel row shows brand mark key and no wallet icon', (
    tester,
  ) async {
    final fs = InMemoryFilesystem();
    final usage = ManagedProviderUsageRepository(
      storage: fakeHomeStorage(filesystem: fs),
      fs: fs,
      cachePath: '/tp/usage-cache.json',
    );
    final providers = ManagedProviderRepository(
      storage: fakeHomeStorage(filesystem: fs),
      fs: fs,
      configPath: '/tp/providers.json',
      onProvidersDeleted: usage.deleteMany,
    );
    final coordinator = ManagedProviderUsageCoordinator(
      providerRepository: providers,
      usageRepository: usage,
      catalog: ManagedProviderCatalog.fromContributions(queries: [_Adapter()]),
      credentials: _NoCredentials(),
      http: _NoHttp(),
      fs: fs,
      basePath: '/tp',
    );
    final providerCubit =
        ManagedProviderCubit(
          binding: ManagedProviderCliBinding(registry: AgentCatalog.instance),
          repository: providers,
        )..emit(
          ManagedProviderState(
            status: ManagedProviderLoadStatus.ready,
            providers: [_codexProvider()],
          ),
        );
    final usageCubit = ManagedProviderUsageCubit(coordinator: coordinator)
      ..emit(
        ManagedProviderUsageState(
          status: ManagedProviderUsageLoadStatus.ready,
          snapshots: {},
        ),
      );
    addTearDown(providerCubit.close);
    addTearDown(usageCubit.close);

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: appLocalizationsSupportedLocales,
        home: MultiBlocProvider(
          providers: [
            BlocProvider.value(value: providerCubit),
            BlocProvider.value(value: usageCubit),
          ],
          child: const Scaffold(body: ManagedProviderUsagePanel()),
        ),
      ),
    );
    await tester.pump();

    expect(find.byKey(const Key('managed-provider-brand-p1')), findsOneWidget);
    expect(find.byIcon(Icons.account_balance_outlined), findsNothing);
    expect(
      find.byKey(const Key('managed-provider-usage-count-select')),
      findsNothing,
    );
    final icon = tester.getRect(
      find.byKey(const Key('managed-provider-brand-p1')),
    );
    final name = tester.getRect(find.text('Codex').first);
    final nameStyle = tester.widget<Text>(find.text('Codex').first).style;
    expect(
      nameStyle?.fontSize,
      Theme.of(
        tester.element(find.text('Codex').first),
      ).textTheme.bodySmall?.fontSize,
    );
    expect((icon.center.dy - name.center.dy).abs(), lessThanOrEqualTo(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('quota meter sits below title row and aligns with brand icon', (
    tester,
  ) async {
    final fs = InMemoryFilesystem();
    final usage = ManagedProviderUsageRepository(
      storage: fakeHomeStorage(filesystem: fs),
      fs: fs,
      cachePath: '/tp/usage-cache.json',
    );
    final providers = ManagedProviderRepository(
      storage: fakeHomeStorage(filesystem: fs),
      fs: fs,
      configPath: '/tp/providers.json',
      onProvidersDeleted: usage.deleteMany,
    );
    final coordinator = ManagedProviderUsageCoordinator(
      providerRepository: providers,
      usageRepository: usage,
      catalog: ManagedProviderCatalog.fromContributions(queries: [_Adapter()]),
      credentials: _NoCredentials(),
      http: _NoHttp(),
      fs: fs,
      basePath: '/tp',
    );
    final providerCubit =
        ManagedProviderCubit(
          binding: ManagedProviderCliBinding(registry: AgentCatalog.instance),
          repository: providers,
        )..emit(
          ManagedProviderState(
            status: ManagedProviderLoadStatus.ready,
            providers: [_codexProvider()],
          ),
        );
    final usageCubit = ManagedProviderUsageCubit(coordinator: coordinator)
      ..emit(
        ManagedProviderUsageState(
          status: ManagedProviderUsageLoadStatus.ready,
          snapshots: {
            'p1': ProviderUsageSnapshot(
              providerId: 'p1',
              status: ProviderUsageStatus.ready,
              measures: [
                ProviderUsageMeasure(
                  label: '5h',
                  kind: ProviderUsageMeasureKind.quota,
                  total: '100',
                  used: '10',
                  remaining: '90',
                  unit: '%',
                  resetsAt: 1_800_000_000_000,
                ),
              ],
            ),
          },
        ),
      );
    addTearDown(providerCubit.close);
    addTearDown(usageCubit.close);

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: appLocalizationsSupportedLocales,
        home: MultiBlocProvider(
          providers: [
            BlocProvider.value(value: providerCubit),
            BlocProvider.value(value: usageCubit),
          ],
          child: const Scaffold(body: ManagedProviderUsagePanel()),
        ),
      ),
    );
    await tester.pump();

    final icon = tester.getRect(
      find.byKey(const Key('managed-provider-brand-p1')),
    );
    final name = tester.getRect(find.text('Codex').first);
    final meter = tester.getRect(
      find.byKey(const Key('managed-provider-quota-meter')),
    );

    expect((icon.center.dy - name.center.dy).abs(), lessThanOrEqualTo(1.5));
    expect(meter.top, greaterThan(name.bottom));
    expect(meter.left, closeTo(icon.left, 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('panel shows a quota meter for each Codex usage window', (
    tester,
  ) async {
    final fs = InMemoryFilesystem();
    final usage = ManagedProviderUsageRepository(
      storage: fakeHomeStorage(filesystem: fs),
      fs: fs,
      cachePath: '/tp/usage-cache.json',
    );
    final providers = ManagedProviderRepository(
      storage: fakeHomeStorage(filesystem: fs),
      fs: fs,
      configPath: '/tp/providers.json',
      onProvidersDeleted: usage.deleteMany,
    );
    final coordinator = ManagedProviderUsageCoordinator(
      providerRepository: providers,
      usageRepository: usage,
      catalog: ManagedProviderCatalog.fromContributions(queries: [_Adapter()]),
      credentials: _NoCredentials(),
      http: _NoHttp(),
      fs: fs,
      basePath: '/tp',
    );
    final providerCubit =
        ManagedProviderCubit(
          binding: ManagedProviderCliBinding(registry: AgentCatalog.instance),
          repository: providers,
        )..emit(
          ManagedProviderState(
            status: ManagedProviderLoadStatus.ready,
            providers: [_codexProvider()],
          ),
        );
    final usageCubit = ManagedProviderUsageCubit(coordinator: coordinator)
      ..emit(
        ManagedProviderUsageState(
          status: ManagedProviderUsageLoadStatus.ready,
          snapshots: {
            'p1': ProviderUsageSnapshot(
              providerId: 'p1',
              status: ProviderUsageStatus.ready,
              measures: [
                ProviderUsageMeasure(
                  label: '5h',
                  kind: ProviderUsageMeasureKind.quota,
                  total: '100',
                  used: '10',
                  remaining: '90',
                  unit: '%',
                  resetsAt: 1_800_000_000_000,
                ),
                ProviderUsageMeasure(
                  label: 'Weekly',
                  kind: ProviderUsageMeasureKind.quota,
                  total: '100',
                  used: '12',
                  remaining: '88',
                  unit: '%',
                ),
                ProviderUsageMeasure(
                  label: 'Monthly',
                  kind: ProviderUsageMeasureKind.quota,
                  total: '100',
                  used: '32',
                  remaining: '68',
                  unit: '%',
                ),
              ],
            ),
          },
        ),
      );
    addTearDown(providerCubit.close);
    addTearDown(usageCubit.close);

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: appLocalizationsSupportedLocales,
        home: MultiBlocProvider(
          providers: [
            BlocProvider.value(value: providerCubit),
            BlocProvider.value(value: usageCubit),
          ],
          child: const Scaffold(body: ManagedProviderUsagePanel()),
        ),
      ),
    );
    await tester.pump();

    expect(
      find.byKey(const Key('managed-provider-quota-meter')),
      findsNWidgets(3),
    );
    expect(find.text('5h · 90% remaining'), findsOneWidget);
    expect(find.text('Weekly · 88% remaining'), findsOneWidget);
    expect(find.text('Monthly · 68% remaining'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('panel omits disabled providers from the list', (tester) async {
    final fs = InMemoryFilesystem();
    final usage = ManagedProviderUsageRepository(
      storage: fakeHomeStorage(filesystem: fs),
      fs: fs,
      cachePath: '/tp/usage-cache.json',
    );
    final providers = ManagedProviderRepository(
      storage: fakeHomeStorage(filesystem: fs),
      fs: fs,
      configPath: '/tp/providers.json',
      onProvidersDeleted: usage.deleteMany,
    );
    final coordinator = ManagedProviderUsageCoordinator(
      providerRepository: providers,
      usageRepository: usage,
      catalog: ManagedProviderCatalog.fromContributions(queries: [_Adapter()]),
      credentials: _NoCredentials(),
      http: _NoHttp(),
      fs: fs,
      basePath: '/tp',
    );
    final disabledProvider = ManagedProvider(
      id: 'p2',
      name: 'Disabled',
      kind: ManagedProviderKind.apiBalance,
      queryId: 'fake',
      credentialSource: const ManagedProviderOwnSecret(
        secretRef: 'managed-provider:p1',
      ),
      enabled: false,
    );
    final providerCubit =
        ManagedProviderCubit(
          binding: ManagedProviderCliBinding(registry: AgentCatalog.instance),
          repository: providers,
        )..emit(
          ManagedProviderState(
            status: ManagedProviderLoadStatus.ready,
            providers: [_provider(), disabledProvider],
          ),
        );
    final usageCubit = ManagedProviderUsageCubit(coordinator: coordinator)
      ..emit(
        ManagedProviderUsageState(
          status: ManagedProviderUsageLoadStatus.ready,
          snapshots: {},
        ),
      );
    addTearDown(providerCubit.close);
    addTearDown(usageCubit.close);

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: appLocalizationsSupportedLocales,
        home: MultiBlocProvider(
          providers: [
            BlocProvider.value(value: providerCubit),
            BlocProvider.value(value: usageCubit),
          ],
          child: const Scaffold(body: ManagedProviderUsagePanel()),
        ),
      ),
    );
    await tester.pump();

    expect(
      find.byKey(const Key('managed-provider-usage-row-p1')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('managed-provider-usage-row-p2')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('panel shows stale/error states while retaining measure values', (
    tester,
  ) async {
    final fs = InMemoryFilesystem();
    final usage = ManagedProviderUsageRepository(
      storage: fakeHomeStorage(filesystem: fs),
      fs: fs,
      cachePath: '/tp/usage-cache.json',
    );
    final providers = ManagedProviderRepository(
      storage: fakeHomeStorage(filesystem: fs),
      fs: fs,
      configPath: '/tp/providers.json',
      onProvidersDeleted: usage.deleteMany,
    );
    final coordinator = ManagedProviderUsageCoordinator(
      providerRepository: providers,
      usageRepository: usage,
      catalog: ManagedProviderCatalog.fromContributions(queries: [_Adapter()]),
      credentials: _NoCredentials(),
      http: _NoHttp(),
      fs: fs,
      basePath: '/tp',
    );
    final providerCubit =
        ManagedProviderCubit(
          binding: ManagedProviderCliBinding(registry: AgentCatalog.instance),
          repository: providers,
        )..emit(
          ManagedProviderState(
            status: ManagedProviderLoadStatus.ready,
            providers: [_provider()],
          ),
        );
    final usageCubit = ManagedProviderUsageCubit(coordinator: coordinator)
      ..emit(
        ManagedProviderUsageState(
          status: ManagedProviderUsageLoadStatus.ready,
          snapshots: {'p1': _snapshot(status: ProviderUsageStatus.error)},
        ),
      );
    addTearDown(providerCubit.close);
    addTearDown(usageCubit.close);

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: appLocalizationsSupportedLocales,
        home: MultiBlocProvider(
          providers: [
            BlocProvider.value(value: providerCubit),
            BlocProvider.value(value: usageCubit),
          ],
          child: const Scaffold(body: ManagedProviderUsagePanel()),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('8.00 USD'), findsOneWidget);
    expect(
      find.byKey(const Key('managed-provider-usage-error')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('managed-provider-usage-row-p1')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'usage row compact switch disables the provider and hides the row',
    (tester) async {
      final fs = InMemoryFilesystem();
      final usage = ManagedProviderUsageRepository(
        storage: fakeHomeStorage(filesystem: fs),
        fs: fs,
        cachePath: '/tp/usage-cache.json',
      );
      final providers = ManagedProviderRepository(
        storage: fakeHomeStorage(filesystem: fs),
        fs: fs,
        configPath: '/tp/providers.json',
        onProvidersDeleted: usage.deleteMany,
      );
      final coordinator = ManagedProviderUsageCoordinator(
        providerRepository: providers,
        usageRepository: usage,
        catalog: ManagedProviderCatalog.fromContributions(
          queries: [_Adapter()],
        ),
        credentials: _NoCredentials(),
        http: _NoHttp(),
        fs: fs,
        basePath: '/tp',
      );
      final providerCubit =
          ManagedProviderCubit(
            binding: ManagedProviderCliBinding(registry: AgentCatalog.instance),
            repository: providers,
          )..emit(
            ManagedProviderState(
              status: ManagedProviderLoadStatus.ready,
              providers: [_provider()],
            ),
          );
      final usageCubit = ManagedProviderUsageCubit(coordinator: coordinator)
        ..emit(
          ManagedProviderUsageState(
            status: ManagedProviderUsageLoadStatus.ready,
            snapshots: {},
          ),
        );
      addTearDown(providerCubit.close);
      addTearDown(usageCubit.close);

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: appLocalizationsSupportedLocales,
          home: MultiBlocProvider(
            providers: [
              BlocProvider.value(value: providerCubit),
              BlocProvider.value(value: usageCubit),
            ],
            child: const Scaffold(body: ManagedProviderUsagePanel()),
          ),
        ),
      );
      await tester.pump();

      expect(
        find.byKey(const Key('managed-provider-usage-row-p1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('managed-provider-usage-enabled-p1')),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.pause_circle_outline), findsOneWidget);
      expect(find.byIcon(Icons.play_circle_outline), findsNothing);

      await tester.tap(
        find.byKey(const Key('managed-provider-usage-enabled-p1')),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();

      expect(providerCubit.state.providers.single.enabled, isFalse);
      expect(
        find.byKey(const Key('managed-provider-usage-row-p1')),
        findsNothing,
      );
      expect(
        find.byKey(const Key('managed-provider-usage-enabled-p1')),
        findsNothing,
      );
      expect(find.byIcon(Icons.play_circle_outline), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'disabling the last enabled provider shows none-enabled empty state',
    (tester) async {
      final fs = InMemoryFilesystem();
      final usage = ManagedProviderUsageRepository(
        storage: fakeHomeStorage(filesystem: fs),
        fs: fs,
        cachePath: '/tp/usage-cache.json',
      );
      final providers = ManagedProviderRepository(
        storage: fakeHomeStorage(filesystem: fs),
        fs: fs,
        configPath: '/tp/providers.json',
        onProvidersDeleted: usage.deleteMany,
      );
      final coordinator = ManagedProviderUsageCoordinator(
        providerRepository: providers,
        usageRepository: usage,
        catalog: ManagedProviderCatalog.fromContributions(
          queries: [_Adapter()],
        ),
        credentials: _NoCredentials(),
        http: _NoHttp(),
        fs: fs,
        basePath: '/tp',
      );
      final providerCubit =
          ManagedProviderCubit(
            binding: ManagedProviderCliBinding(registry: AgentCatalog.instance),
            repository: providers,
          )..emit(
            ManagedProviderState(
              status: ManagedProviderLoadStatus.ready,
              providers: [_provider()],
            ),
          );
      final usageCubit = ManagedProviderUsageCubit(coordinator: coordinator)
        ..emit(
          ManagedProviderUsageState(
            status: ManagedProviderUsageLoadStatus.ready,
            snapshots: {},
          ),
        );
      addTearDown(providerCubit.close);
      addTearDown(usageCubit.close);

      var manageCalls = 0;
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
              body: ManagedProviderUsagePanel(onManage: () => manageCalls++),
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.tap(
        find.byKey(const Key('managed-provider-usage-enabled-p1')),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();

      expect(providerCubit.state.providers, hasLength(1));
      expect(providerCubit.state.providers.single.enabled, isFalse);
      expect(
        find.byKey(const Key('managed-provider-usage-row-p1')),
        findsNothing,
      );
      expect(find.text('No managed providers'), findsNothing);
      expect(find.text('No enabled providers'), findsOneWidget);
      expect(
        find.byKey(const Key('managed-provider-usage-empty-manage')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('managed-provider-usage-empty-manage')),
          matching: find.text('Add provider'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('managed-provider-usage-empty-manage')),
          matching: find.text('Managed Providers'),
        ),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const Key('managed-provider-usage-empty-manage')),
      );
      expect(manageCalls, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('status bar count selector persists the chosen count', (
    tester,
  ) async {
    final fs = InMemoryFilesystem();
    final usage = ManagedProviderUsageRepository(
      storage: fakeHomeStorage(filesystem: fs),
      fs: fs,
      cachePath: '/tp/usage-cache.json',
    );
    final providersRepo = ManagedProviderRepository(
      storage: fakeHomeStorage(filesystem: fs),
      fs: fs,
      configPath: '/tp/providers.json',
      onProvidersDeleted: usage.deleteMany,
    );
    await providersRepo.upsert(_provider(id: 'p1', name: 'A'));
    await providersRepo.upsert(_provider(id: 'p2', name: 'B'));
    final coordinator = ManagedProviderUsageCoordinator(
      providerRepository: providersRepo,
      usageRepository: usage,
      catalog: ManagedProviderCatalog.fromContributions(queries: [_Adapter()]),
      credentials: _NoCredentials(),
      http: _NoHttp(),
      fs: fs,
      basePath: '/tp',
    );
    final providerCubit = ManagedProviderCubit(
      repository: providersRepo,
      binding: ManagedProviderCliBinding(registry: AgentCatalog.instance),
    )
      ..emit(
        ManagedProviderState(
          status: ManagedProviderLoadStatus.ready,
          providers: [
            _provider(id: 'p1', name: 'A'),
            _provider(id: 'p2', name: 'B'),
          ],
        ),
      );
    final usageCubit = ManagedProviderUsageCubit(coordinator: coordinator);
    addTearDown(providerCubit.close);
    addTearDown(usageCubit.close);

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: appLocalizationsSupportedLocales,
        home: MultiBlocProvider(
          providers: [
            BlocProvider.value(value: providerCubit),
            BlocProvider.value(value: usageCubit),
          ],
          child: const Scaffold(body: ManagedProviderUsagePanel()),
        ),
      ),
    );
    await tester.pump();

    final selector = find.byKey(
      const Key('managed-provider-usage-count-select'),
    );
    expect(
      tester
          .getSize(find.byKey(const Key('managed-provider-usage-panel')))
          .width,
      360,
    );
    expect(selector, findsOneWidget);
    final select = tester.widget<TpSelect<int>>(selector);
    expect(select.initialItem, 1);
    expect(
      select.decoration?.headerStyle?.fontSize,
      Theme.of(tester.element(selector)).textTheme.labelSmall?.fontSize,
    );
    expect(tester.getSize(selector).width, 72);
    final arrow = find.descendant(
      of: selector,
      matching: find.byIcon(Icons.expand_more_rounded),
    );
    expect(
      tester.getRect(arrow).right,
      closeTo(tester.getRect(selector).right - 12, 1.5),
    );

    await tester.tap(selector);
    await tester.pumpAndSettle();
    await tester.tap(find.text('2').last);
    await tester.pumpAndSettle();

    expect(usageCubit.state.statusBar.providerCount, 2);
    expect(usageCubit.state.statusBar.providerIds, ['p1', 'p2']);
    expect((await usage.loadData()).statusBar.providerCount, 2);
  });

  testWidgets('tall error list stays under panel max height and scrolls', (
    tester,
  ) async {
    final fs = InMemoryFilesystem();
    final usage = ManagedProviderUsageRepository(
      storage: fakeHomeStorage(filesystem: fs),
      fs: fs,
      cachePath: '/tp/usage-cache.json',
    );
    final providersRepo = ManagedProviderRepository(
      storage: fakeHomeStorage(filesystem: fs),
      fs: fs,
      configPath: '/tp/providers.json',
      onProvidersDeleted: usage.deleteMany,
    );
    final coordinator = ManagedProviderUsageCoordinator(
      providerRepository: providersRepo,
      usageRepository: usage,
      catalog: ManagedProviderCatalog.fromContributions(queries: [_Adapter()]),
      credentials: _NoCredentials(),
      http: _NoHttp(),
      fs: fs,
      basePath: '/tp',
    );
    final providers = [
      for (var i = 0; i < 12; i++) _provider(id: 'p$i', name: 'Provider $i'),
    ];
    final snapshots = <String, ProviderUsageSnapshot>{
      for (final provider in providers)
        provider.id: _snapshot(
          id: provider.id,
          status: ProviderUsageStatus.error,
        ),
    };
    final providerCubit =
        ManagedProviderCubit(
          binding: ManagedProviderCliBinding(registry: AgentCatalog.instance),
          repository: providersRepo,
        )..emit(
          ManagedProviderState(
            status: ManagedProviderLoadStatus.ready,
            providers: providers,
          ),
        );
    final usageCubit = ManagedProviderUsageCubit(coordinator: coordinator)
      ..emit(
        ManagedProviderUsageState(
          status: ManagedProviderUsageLoadStatus.ready,
          snapshots: snapshots,
        ),
      );
    addTearDown(providerCubit.close);
    addTearDown(usageCubit.close);

    const surfaceHeight = 600.0;
    await tester.binding.setSurfaceSize(const Size(800, surfaceHeight));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: appLocalizationsSupportedLocales,
        home: MultiBlocProvider(
          providers: [
            BlocProvider.value(value: providerCubit),
            BlocProvider.value(value: usageCubit),
          ],
          child: const Scaffold(body: ManagedProviderUsagePanel()),
        ),
      ),
    );
    await tester.pump();

    final panel = tester.getRect(
      find.byKey(const Key('managed-provider-usage-panel')),
    );
    final maxHeight = TpActionMenuMetrics.panelMaxHeight(
      tester.element(find.byType(ManagedProviderUsagePanel)),
    );
    expect(panel.height, lessThanOrEqualTo(maxHeight + 0.5));
    expect(panel.height, lessThan(surfaceHeight * 0.7));
    expect(
      find.byKey(const Key('managed-provider-usage-scroll')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('managed-provider-usage-row-p0')),
      findsOneWidget,
    );
    // The panel stays compact and scrolls past the cap, so every row is
    // built: the last one exists but starts below the scroll viewport.
    const lastRowKey = Key('managed-provider-usage-row-p11');
    final scrollRect = tester.getRect(
      find.byKey(const Key('managed-provider-usage-scroll')),
    );
    expect(find.byKey(lastRowKey), findsOneWidget);
    expect(
      tester.getRect(find.byKey(lastRowKey)).top,
      greaterThanOrEqualTo(scrollRect.bottom),
    );

    await tester.drag(
      find.byKey(const Key('managed-provider-usage-scroll')),
      const Offset(0, -2000),
    );
    await tester.pumpAndSettle();

    expect(
      tester.getRect(find.byKey(lastRowKey)).top,
      lessThan(scrollRect.bottom),
    );
    expect(tester.takeException(), isNull);
  });
}
