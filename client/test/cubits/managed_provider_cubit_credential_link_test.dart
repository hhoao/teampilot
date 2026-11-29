import 'package:teampilot/services/provider_usage/managed_provider_cli_binding.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:teampilot/cubits/app_provider_cubit.dart';
import 'package:teampilot/cubits/managed_provider_cubit.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/models/managed_provider.dart';
import 'package:teampilot/repositories/managed_provider_repository.dart';
import 'package:teampilot/services/provider_usage/managed_provider_link_binding.dart';

import '../support/in_memory_filesystem.dart';
import 'package:teampilot/services/host/app_provider_repository_factory.dart';
import 'package:teampilot/services/host/agent_catalog.dart';

void main() {
  late InMemoryFilesystem fs;
  late ManagedProviderCubit managedCubit;
  late AppProviderCubit appCubit;

  setUp(() {
    fs = InMemoryFilesystem();
    final storage = fakeHomeStorage(filesystem: fs);
    final appRepo = createAppProviderRepository(
      linkedCredentialLookup: null,
      storage: storage,
      fs: fs,
      basePath: '/tp',
    );
    final managedRepo = ManagedProviderRepository(
      storage: storage,
      fs: fs,
      configPath: '/tp/managed-providers.json',
      onProvidersDeleted: (_) async {},
    );
    appCubit = AppProviderCubit(
      cliToolRegistry: AgentCatalog.instance,
      storage: storage,
      repository: appRepo,
    );
    managedCubit = ManagedProviderCubit(
      binding: ManagedProviderCliBinding(registry: AgentCatalog.instance),
      repository: managedRepo,
      appProviderCubit: appCubit,
    );
  });

  tearDown(() async {
    await managedCubit.close();
    await appCubit.close();
  });

  ManagedProvider entry(String id, String source) => ManagedProvider(
    id: id,
    name: 'Entry $id',
    kind: ManagedProviderKind.apiBalance,
    adapterId: 'http-json',
    endpointConfig: ManagedProviderEndpointConfig(credentialSource: source),
  );

  test(
    'rejects a managed entry that links a provider which links back',
    () async {
      // Provider deepseek has credentialLink -> m1.
      await appCubit.upsertProvider(
        const AppProviderConfig(
          id: 'deepseek',
          cli: AgentId('claude'),
          name: 'DeepSeek',
          category: AppProviderCategory.thirdParty,
          credentialLink: 'm1',
        ),
      );
      await managedCubit.upsert(
        entry(
          'm1',
          managedProviderLinkSourceValue(const AgentId('claude'), 'deepseek'),
        ),
      );
      // The cycle-forming upsert was rejected: entry not persisted.
      expect(managedCubit.state.providerFor('m1'), isNull);
      expect(managedCubit.state.errorCode, ManagedProviderErrorCode.saveFailed);
    },
  );

  test('accepts a link when the provider has no back-link', () async {
    await appCubit.upsertProvider(
      const AppProviderConfig(
        id: 'deepseek',
        cli: AgentId('claude'),
        name: 'DeepSeek',
        category: AppProviderCategory.thirdParty,
      ),
    );
    await managedCubit.upsert(
      entry(
        'm1',
        managedProviderLinkSourceValue(const AgentId('claude'), 'deepseek'),
      ),
    );
    expect(managedCubit.state.providerFor('m1'), isNotNull);
    expect(managedCubit.state.errorCode, isNull);
  });
}
