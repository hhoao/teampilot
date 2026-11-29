import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/app_provider_cubit.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/provider_usage/managed_provider_link_janitor.dart';
import 'package:teampilot/services/host/agent_catalog.dart';

import '../../support/in_memory_filesystem.dart';
import 'package:teampilot/services/host/app_provider_repository_factory.dart';

void main() {
  late InMemoryFilesystem fs;
  late AppProviderCubit appCubit;

  setUp(() {
    fs = InMemoryFilesystem();
    appCubit = AppProviderCubit(
      cliToolRegistry: AgentCatalog.instance,
      storage: fakeHomeStorage(filesystem: fs),
      repository: createAppProviderRepository(
        linkedCredentialLookup: null,
        fs: fs,
        basePath: '/tp',
        storage: fakeHomeStorage(filesystem: fs),
      ),
    );
  });

  tearDown(() async {
    await appCubit.close();
  });

  test('clears credentialLink on rows referencing the deleted entry', () async {
    await appCubit.upsertProvider(
      const AppProviderConfig(
        id: 'deepseek',
        cli: AgentId('claude'),
        name: 'DeepSeek',
        category: AppProviderCategory.thirdParty,
        credentialLink: 'm1',
      ),
    );
    await appCubit.upsertProvider(
      const AppProviderConfig(
        id: 'other',
        cli: AgentId('claude'),
        name: 'Other',
        category: AppProviderCategory.thirdParty,
        credentialLink: 'm2',
      ),
    );

    await ManagedProviderLinkJanitor(
      appProviderCubit: appCubit,
      cliIds: AgentCatalog.instance.builtInIds,
    ).clearLinksFor('m1');

    final rows = appCubit.state.providersFor(const AgentId('claude'));
    expect(rows.singleWhere((p) => p.id == 'deepseek').credentialLink, '');
    expect(rows.singleWhere((p) => p.id == 'other').credentialLink, 'm2');
  });

  test('no-op when nothing references the entry', () async {
    await ManagedProviderLinkJanitor(
      appProviderCubit: appCubit,
      cliIds: AgentCatalog.instance.builtInIds,
    ).clearLinksFor('nobody');
    expect(appCubit.state.providersFor(const AgentId('claude')), isEmpty);
  });
}
