import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/managed_provider_cubit.dart';
import 'package:teampilot/repositories/managed_provider_repository.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/services/provider_usage/managed_provider_catalog.dart';
import 'package:teampilot/services/provider_usage/managed_provider_cli_binding.dart';
import 'package:teampilot/services/provider_usage/managed_provider_provisioner.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

import '../../support/in_memory_filesystem.dart';

const _claude = AgentId('claude');

ManagedProviderPreset _preset({
  required String id,
  required String appPresetId,
  required ManagedProviderCredentialSource source,
}) => ManagedProviderPreset(
  id: id,
  labelKey: 'test.$id',
  hintKey: 'test.$id.hint',
  appProviderPresetIds: [appPresetId],
  template: ManagedProvider(
    id: '',
    name: 'Template',
    kind: ManagedProviderKind.apiBalance,
    queryId: 'http-json',
    credentialSource: source,
    endpointConfig: ManagedProviderEndpointConfig(
      url: 'https://example.test/usage',
    ),
  ),
);

AppProviderConfig _row(String id, {String name = 'Row'}) => AppProviderConfig(
  id: id,
  cli: _claude,
  name: name,
  category: AppProviderCategory.cnOfficial,
  apiKey: 'sk-row',
);

void main() {
  late InMemoryFilesystem fs;
  late ManagedProviderRepository repository;
  late ManagedProviderCubit cubit;

  setUp(() {
    fs = InMemoryFilesystem();
    repository = ManagedProviderRepository(
      storage: fakeHomeStorage(filesystem: fs),
      fs: fs,
      configPath: '/tp/managed-providers.json',
      onProvidersDeleted: (_) async {},
    );
    cubit = ManagedProviderCubit(
      binding: ManagedProviderCliBinding(registry: AgentCatalog.instance),
      repository: repository,
    );
  });

  tearDown(() async {
    await cubit.close();
  });

  ManagedProviderProvisioner provisioner(
    List<ManagedProviderPreset> presets,
  ) => ManagedProviderProvisioner(
    catalog: ManagedProviderCatalog.fromContributions(presets: presets),
    cubit: cubit,
  );

  test('creates a linked entry keyed by the saved row id', () async {
    await provisioner([
      _preset(
        id: 'usage-x',
        appPresetId: 'official-x',
        source: const ManagedProviderOwnSecret(secretRef: ''),
      ),
    ]).provisionForSavedProvider(
      appProviderPresetId: 'official-x',
      savedRow: _row('official-x', name: 'My Account'),
    );

    final entry = cubit.state.providers.single;
    expect(entry.id, 'usage-x-official-x');
    expect(entry.name, 'My Account');
    expect(
      entry.credentialSource,
      isA<ManagedProviderLinkedProvider>()
          .having((source) => source.cli, 'cli', _claude)
          .having((source) => source.providerId, 'providerId', 'official-x'),
    );
    expect((await repository.load()).single.id, 'usage-x-official-x');
  });

  test('CLI-login presets bind the entry to the saved row login', () async {
    await provisioner([
      _preset(
        id: 'usage-cli',
        appPresetId: 'official-cli',
        source: const ManagedProviderCliLogin(cli: _claude, rowId: ''),
      ),
    ]).provisionForSavedProvider(
      appProviderPresetId: 'official-cli',
      savedRow: _row('official-cli'),
    );

    expect(
      cubit.state.providers.single.credentialSource,
      isA<ManagedProviderCliLogin>()
          .having((source) => source.cli, 'cli', _claude)
          .having((source) => source.rowId, 'rowId', 'official-cli'),
    );
  });

  test('duplicate rows each get their own entry', () async {
    final p = provisioner([
      _preset(
        id: 'usage-x',
        appPresetId: 'official-x',
        source: const ManagedProviderOwnSecret(secretRef: ''),
      ),
    ]);

    await p.provisionForSavedProvider(
      appProviderPresetId: 'official-x',
      savedRow: _row('official-x'),
    );
    await p.provisionForSavedProvider(
      appProviderPresetId: 'official-x',
      savedRow: _row('official-x-2'),
    );

    expect(
      cubit.state.providers.map((entry) => entry.id),
      containsAll(['usage-x-official-x', 'usage-x-official-x-2']),
    );
  });

  test('re-provisioning an already bound row does not duplicate', () async {
    final p = provisioner([
      _preset(
        id: 'usage-x',
        appPresetId: 'official-x',
        source: const ManagedProviderOwnSecret(secretRef: ''),
      ),
    ]);
    final row = _row('official-x');

    await p.provisionForSavedProvider(
      appProviderPresetId: 'official-x',
      savedRow: row,
    );
    await p.provisionForSavedProvider(
      appProviderPresetId: 'official-x',
      savedRow: row,
    );

    expect(cubit.state.providers, hasLength(1));
  });

  test('unknown app-provider preset creates nothing', () async {
    await provisioner([
      _preset(
        id: 'usage-x',
        appPresetId: 'official-x',
        source: const ManagedProviderOwnSecret(secretRef: ''),
      ),
    ]).provisionForSavedProvider(
      appProviderPresetId: 'not-tracked',
      savedRow: _row('row-1'),
    );

    expect(cubit.state.providers, isEmpty);
  });

  test('retiring a deleted row removes its entries only', () async {
    final p = provisioner([
      _preset(
        id: 'usage-x',
        appPresetId: 'official-x',
        source: const ManagedProviderOwnSecret(secretRef: ''),
      ),
    ]);
    await p.provisionForSavedProvider(
      appProviderPresetId: 'official-x',
      savedRow: _row('official-x'),
    );
    await p.provisionForSavedProvider(
      appProviderPresetId: 'official-x',
      savedRow: _row('official-x-2'),
    );

    await p.retireForDeletedRow(
      deletedCli: _claude,
      deletedRowId: 'official-x',
    );

    expect(
      cubit.state.providers.map((entry) => entry.id),
      ['usage-x-official-x-2'],
    );
  });

  test('retiring a row does not remove own-secret entries', () async {
    await cubit.upsert(
      ManagedProvider(
        id: 'manual',
        name: 'Manual',
        kind: ManagedProviderKind.apiBalance,
        queryId: 'http-json',
        credentialSource: const ManagedProviderOwnSecret(
          secretRef: 'managed-provider:manual',
        ),
      ),
    );

    await provisioner(const []).retireForDeletedRow(
      deletedCli: _claude,
      deletedRowId: 'official-x',
    );

    expect(cubit.state.providers.single.id, 'manual');
  });
}
