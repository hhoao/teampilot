import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/app_provider_cubit.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/provider_usage/managed_provider_cli_row_janitor.dart';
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
      repository: createAppProviderRepository(
        linkedCredentialLookup: null,
        fs: fs,
        basePath: '/tp',
        storage: fakeHomeStorage(filesystem: fs),
      ),
      storage: fakeHomeStorage(filesystem: fs),
    );
  });

  tearDown(() async {
    await appCubit.close();
  });

  AppProviderConfig row(String id) =>
      AppProviderConfig(id: id, cli: AgentId('cursor'), name: 'Row $id');

  ManagedProvider entry(String id, String rowId) => ManagedProvider(
    id: id,
    name: 'Entry $id',
    kind: ManagedProviderKind.subscriptionQuota,
    queryId: 'http-json',
    credentialSource: ManagedProviderCliLogin(
      cli: const AgentId('cursor'),
      rowId: rowId,
    ),
    endpointConfig: ManagedProviderEndpointConfig(
      url: 'https://cursor.com/api/usage-summary',
    ),
  );

  test(
    'removeDedicatedRow deletes the catalog row and disk directory',
    () async {
      await appCubit.upsertProvider(row('cursor-mp-managed-1'));
      await fs.ensureDir(
        '/tp/providers/cursor/cursor-mp-managed-1/home/.config/cursor',
      );
      await fs.writeString(
        '/tp/providers/cursor/cursor-mp-managed-1/home/.config/cursor/auth.json',
        '{"accessToken":"tok"}',
      );

      await ManagedProviderCliRowJanitor(
        registry: AgentCatalog.instance,
        fs: fs,
        basePath: '/tp',
        appProviderCubit: appCubit,
      ).removeDedicatedRow(
        cli: const AgentId('cursor'),
        rowId: 'cursor-mp-managed-1',
      );

      expect(
        appCubit.state
            .providersFor(const AgentId('cursor'))
            .any((row) => row.id == 'cursor-mp-managed-1'),
        isFalse,
      );
      expect(
        (await fs.stat('/tp/providers/cursor/cursor-mp-managed-1')).exists,
        isFalse,
      );
    },
  );

  test('removeDedicatedRow tolerates a missing row and directory', () async {
    await ManagedProviderCliRowJanitor(
      registry: AgentCatalog.instance,
      fs: fs,
      basePath: '/tp',
      appProviderCubit: appCubit,
    ).removeDedicatedRow(cli: const AgentId('codex'), rowId: 'codex-mp-none');
    // No throw; nothing to assert beyond reaching here.
  });

  test(
    'sweep reclaims orphan -mp- rows and shared rows, keeps live ones',
    () async {
      await appCubit.upsertProvider(row('cursor-mp-managed-live'));
      await appCubit.upsertProvider(row('cursor-mp-managed-orphan'));
      await appCubit.upsertProvider(row('cursor-account'));
      await appCubit.upsertProvider(row('cursor-other'));
      await fs.ensureDir('/tp/providers/cursor/cursor-mp-managed-orphan/home');
      await fs.ensureDir('/tp/providers/cursor/cursor-account/home');

      await ManagedProviderCliRowJanitor(
        registry: AgentCatalog.instance,
        fs: fs,
        basePath: '/tp',
        appProviderCubit: appCubit,
      ).sweep(entries: [entry('managed-live', 'cursor-mp-managed-live')]);

      final remaining = appCubit.state
          .providersFor(const AgentId('cursor'))
          .map((r) => r.id)
          .toSet();
      expect(remaining, {'cursor-mp-managed-live', 'cursor-other'});
      expect(
        (await fs.stat('/tp/providers/cursor/cursor-mp-managed-orphan')).exists,
        isFalse,
      );
      expect(
        (await fs.stat('/tp/providers/cursor/cursor-account')).exists,
        isFalse,
      );
    },
  );

  test('sweep writes the shared-rows-swept marker', () async {
    await appCubit.upsertProvider(row('cursor-account'));
    await fs.ensureDir('/tp/providers/cursor/cursor-account/home');

    await ManagedProviderCliRowJanitor(
      registry: AgentCatalog.instance,
      fs: fs,
      basePath: '/tp',
      appProviderCubit: appCubit,
    ).sweep(entries: const []);

    expect(
      (await fs.stat(
        '/tp/providers/.managed-provider-shared-rows-swept',
      )).exists,
      isTrue,
    );
    expect(
      appCubit.state
          .providersFor(const AgentId('cursor'))
          .any((r) => r.id == 'cursor-account'),
      isFalse,
    );
  });

  test(
    'second sweep keeps a re-created shared row and its credentials',
    () async {
      await appCubit.upsertProvider(row('cursor-account'));

      final janitor = ManagedProviderCliRowJanitor(
        registry: AgentCatalog.instance,
        fs: fs,
        basePath: '/tp',
        appProviderCubit: appCubit,
      );
      await janitor.sweep(entries: const []);

      // User re-adds the official preset through the provider UI and logs in.
      await appCubit.upsertProvider(row('cursor-account'));
      await fs.ensureDir(
        '/tp/providers/cursor/cursor-account/home/.config/cursor',
      );
      await fs.writeString(
        '/tp/providers/cursor/cursor-account/home/.config/cursor/auth.json',
        '{"accessToken":"tok"}',
      );

      await janitor.sweep(entries: const []);

      expect(
        appCubit.state
            .providersFor(const AgentId('cursor'))
            .any((r) => r.id == 'cursor-account'),
        isTrue,
      );
      expect(
        (await fs.stat('/tp/providers/cursor/cursor-account')).exists,
        isTrue,
      );
    },
  );

  test('second sweep still reclaims orphan -mp- rows', () async {
    final janitor = ManagedProviderCliRowJanitor(
      registry: AgentCatalog.instance,
      fs: fs,
      basePath: '/tp',
      appProviderCubit: appCubit,
    );
    await janitor.sweep(entries: const []);

    await appCubit.upsertProvider(row('cursor-mp-managed-late'));
    await fs.ensureDir('/tp/providers/cursor/cursor-mp-managed-late/home');

    await janitor.sweep(entries: const []);

    expect(
      appCubit.state
          .providersFor(const AgentId('cursor'))
          .any((row) => row.id == 'cursor-mp-managed-late'),
      isFalse,
    );
    expect(
      (await fs.stat('/tp/providers/cursor/cursor-mp-managed-late')).exists,
      isFalse,
    );
  });

  test('sweep reclaims orphan codebuddy managed-provider rows', () async {
    await appCubit.upsertProvider(
      AppProviderConfig(
        id: 'codebuddy-mp-managed-1',
        cli: AgentId('codebuddy'),
        name: 'CodeBuddy row',
      ),
    );
    await fs.ensureDir('/tp/providers/codebuddy/codebuddy-mp-managed-1');

    await ManagedProviderCliRowJanitor(
      registry: AgentCatalog.instance,
      fs: fs,
      basePath: '/tp',
      appProviderCubit: appCubit,
    ).sweep(entries: const []);

    expect(
      appCubit.state
          .providersFor(const AgentId('codebuddy'))
          .any((row) => row.id == 'codebuddy-mp-managed-1'),
      isFalse,
    );
    expect(
      (await fs.stat('/tp/providers/codebuddy/codebuddy-mp-managed-1')).exists,
      isFalse,
    );
  });

  test('sweep is a no-op on empty catalogs', () async {
    await ManagedProviderCliRowJanitor(
      registry: AgentCatalog.instance,
      fs: fs,
      basePath: '/tp',
      appProviderCubit: appCubit,
    ).sweep(entries: const []);
    expect(appCubit.state.providersFor(const AgentId('cursor')), isEmpty);
  });
}
