import 'package:teampilot/services/provider_usage/managed_provider_cli_binding.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/app_provider_cubit.dart';
import 'package:teampilot/cubits/managed_provider_cubit.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/repositories/managed_provider_repository.dart';
import 'package:teampilot/services/provider_usage/managed_provider_cli_row_janitor.dart';
import 'package:teampilot/services/host/agent_catalog.dart';

import '../support/in_memory_filesystem.dart';
import 'package:teampilot/services/host/app_provider_repository_factory.dart';

void main() {
  late InMemoryFilesystem fs;
  late ManagedProviderRepository repo;
  late _UsageRepoStub usageRepo;

  setUp(() {
    fs = InMemoryFilesystem();
    usageRepo = _UsageRepoStub();
    repo = ManagedProviderRepository(
      storage: fakeHomeStorage(filesystem: fs),
      fs: fs,
      configPath: '/tp/managed-providers.json',
      onProvidersDeleted: usageRepo.deleteMany,
    );
  });

  ManagedProvider entry({
    required String id,
    String rowId = '',
  }) => ManagedProvider(
    id: id,
    name: 'Cursor Usage',
    kind: ManagedProviderKind.subscriptionQuota,
    queryId: 'http-json',
    credentialSource: ManagedProviderCliLogin(
      cli: const AgentId('cursor'),
      rowId: rowId,
    ),
    endpointConfig: ManagedProviderEndpointConfig(
      url: 'https://cursor.com/api/usage-summary',
      credentialName: 'Cookie',
      credentialTemplate:
          'WorkosCursorSessionToken={accountId}::{accessToken}',
    ),
  );

  AppProviderCubit appCubit0() => AppProviderCubit(
    cliToolRegistry: AgentCatalog.instance,
    repository: createAppProviderRepository(
      linkedCredentialLookup: null,
      fs: fs,
      basePath: '/tp',
      storage: fakeHomeStorage(filesystem: fs),
    ),
    storage: fakeHomeStorage(filesystem: fs),
  );

  test('upsert expands an intent source to the per-entry source', () async {
    final appCubit = appCubit0();
    final cubit = ManagedProviderCubit(
      binding: ManagedProviderCliBinding(registry: AgentCatalog.instance),
      repository: repo,
      appProviderCubit: appCubit,
    );

    await cubit.upsert(entry(id: 'managed-1'));

    final saved = cubit.state.providerFor('managed-1')!;
    expect(
      saved.credentialSource,
      const ManagedProviderCliLogin(
        cli: AgentId('cursor'),
        rowId: 'cursor-mp-managed-1',
      ),
    );
    expect(
      appCubit.state
          .providersFor(const AgentId('cursor'))
          .any((row) => row.id == 'cursor-mp-managed-1'),
      isTrue,
    );
    await cubit.close();
    await appCubit.close();
  });

  test('upsert renames the dedicated row when the entry is renamed', () async {
    final appCubit = appCubit0();
    final cubit = ManagedProviderCubit(
      binding: ManagedProviderCliBinding(registry: AgentCatalog.instance),
      repository: repo,
      appProviderCubit: appCubit,
    );
    const cursor = AgentId('cursor');
    const rowId = 'cursor-mp-managed-6';

    await cubit.upsert(entry(id: 'managed-6'));
    final initial = appCubit.state
        .providersFor(cursor)
        .firstWhere((row) => row.id == rowId);
    expect(initial.name, 'Cursor Account (Cursor Usage)');

    await cubit.upsert(entry(id: 'managed-6').copyWith(name: 'Renamed Cursor'));
    final renamed = appCubit.state
        .providersFor(cursor)
        .firstWhere((row) => row.id == rowId);
    expect(renamed.name, 'Cursor Account (Renamed Cursor)');
    // Renaming the row must not drop its credential state.
    expect(renamed.credentialStatus, initial.credentialStatus);
    expect(renamed.credentialUpdatedAt, initial.credentialUpdatedAt);

    await cubit.close();
    await appCubit.close();
  });

  test('credential action on a transient dedicated row adds no row', () async {
    final appCubit = appCubit0();
    final binding = ManagedProviderCliBinding(registry: AgentCatalog.instance);
    const codebuddy = AgentId('codebuddy');
    final template = binding.rowTemplateFor(
      codebuddy,
      'managed-8',
      'CodeBuddy Usage',
    );
    expect(template, isNotNull);
    final capability = AgentCatalog.instance.capability<ProviderCapability>(
      codebuddy,
    );
    expect(capability, isNotNull);
    // The action must reach the persist branch, not bail out early.
    expect(capability!.appliesTo(template!), isTrue);
    expect(appCubit.state.providersFor(codebuddy), isEmpty);

    // Login/import on an unsaved entry runs against the transient row and
    // must not create a provider config as a side effect.
    await appCubit.runProviderCredentialAction(
      provider: template,
      kind: ProviderCredentialActionKind.importGlobal,
      persistProvider: false,
    );
    expect(appCubit.state.providersFor(codebuddy), isEmpty);

    // Control: the same call persists the row when persistence is requested.
    await appCubit.runProviderCredentialAction(
      provider: template,
      kind: ProviderCredentialActionKind.importGlobal,
    );
    expect(
      appCubit.state.providersFor(codebuddy).map((row) => row.id),
      contains(template.id),
    );

    await appCubit.close();
  });

  test('upsert leaves an explicit row binding unchanged', () async {
    await repo.save([entry(id: 'managed-2', rowId: 'cursor-mp-managed-2')]);
    final appCubit = appCubit0();
    final cubit = ManagedProviderCubit(
      binding: ManagedProviderCliBinding(registry: AgentCatalog.instance),
      repository: repo,
      appProviderCubit: appCubit,
    );
    await cubit.load();

    final loaded = cubit.state.providerFor('managed-2')!;
    expect(
      loaded.credentialSource,
      const ManagedProviderCliLogin(
        cli: AgentId('cursor'),
        rowId: 'cursor-mp-managed-2',
      ),
    );
    await cubit.close();
    await appCubit.close();
  });

  test('load never rewrites a shared official row binding', () async {
    await repo.save([entry(id: 'managed-3', rowId: 'cursor-account')]);
    final appCubit = appCubit0();
    final cubit = ManagedProviderCubit(
      binding: ManagedProviderCliBinding(registry: AgentCatalog.instance),
      repository: repo,
      appProviderCubit: appCubit,
    );
    await cubit.load();

    final loaded = cubit.state.providerFor('managed-3')!;
    // A shared official row is not an intent: the entry keeps that binding
    // and no dedicated row is created for it.
    expect(
      loaded.credentialSource,
      const ManagedProviderCliLogin(
        cli: AgentId('cursor'),
        rowId: 'cursor-account',
      ),
    );
    expect(
      appCubit.state
          .providersFor(const AgentId('cursor'))
          .any((row) => row.id.startsWith('cursor-mp-')),
      isFalse,
    );
    final persisted = await repo.load();
    expect(
      persisted.first.credentialSource,
      const ManagedProviderCliLogin(
        cli: AgentId('cursor'),
        rowId: 'cursor-account',
      ),
    );
    await cubit.close();
    await appCubit.close();
  });

  test('delete removes the dedicated CLI row and its directory', () async {
    final appCubit = appCubit0();
    final janitor = ManagedProviderCliRowJanitor(
      registry: AgentCatalog.instance,
      fs: fs,
      basePath: '/tp',
      appProviderCubit: appCubit,
    );
    final cubit = ManagedProviderCubit(
      binding: ManagedProviderCliBinding(registry: AgentCatalog.instance),
      repository: repo,
      appProviderCubit: appCubit,
      rowJanitor: janitor,
    );
    await cubit.upsert(entry(id: 'managed-4'));
    await fs.ensureDir('/tp/providers/cursor/cursor-mp-managed-4/home');

    await cubit.delete('managed-4');

    expect(cubit.state.providerFor('managed-4'), isNull);
    expect(
      appCubit.state
          .providersFor(const AgentId('cursor'))
          .any((row) => row.id == 'cursor-mp-managed-4'),
      isFalse,
    );
    expect(
      (await fs.stat('/tp/providers/cursor/cursor-mp-managed-4')).exists,
      isFalse,
    );
    await cubit.close();
    await appCubit.close();
  });

  test('delete of a non-cli entry has no CLI side effects', () async {
    final appCubit = appCubit0();
    await appCubit.upsertProvider(
      AppProviderConfig(
        id: 'cursor-keep',
        cli: AgentId('cursor'),
        name: 'Keep',
      ),
    );
    final janitor = ManagedProviderCliRowJanitor(
      registry: AgentCatalog.instance,
      fs: fs,
      basePath: '/tp',
      appProviderCubit: appCubit,
    );
    final cubit = ManagedProviderCubit(
      binding: ManagedProviderCliBinding(registry: AgentCatalog.instance),
      repository: repo,
      appProviderCubit: appCubit,
      rowJanitor: janitor,
    );
    await repo.save([
      ManagedProvider(
        id: 'managed-5',
        name: 'API balance',
        kind: ManagedProviderKind.apiBalance,
        queryId: 'http-json',
        credentialSource: const ManagedProviderOwnSecret(
          secretRef: 'managed-provider:managed-5',
        ),
        endpointConfig: ManagedProviderEndpointConfig(
          url: 'https://example.test/usage',
        ),
      ),
    ]);

    await cubit.delete('managed-5');

    expect(
      appCubit.state
          .providersFor(const AgentId('cursor'))
          .any((row) => row.id == 'cursor-keep'),
      isTrue,
    );
    await cubit.close();
    await appCubit.close();
  });
}

/// Minimal stub matching ManagedProviderUsageRepository.deleteMany.
class _UsageRepoStub {
  Future<void> deleteMany(List<String> ids) async {}
}
