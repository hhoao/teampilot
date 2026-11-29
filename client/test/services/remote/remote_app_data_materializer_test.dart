import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/chat/launch/workspace/remote_app_data_materializer.dart';
import 'package:teampilot/services/remote/remote_credential_materializer.dart';
import 'package:teampilot_common/agent_id.dart';

import '../../support/in_memory_filesystem.dart';

void main() {
  ({InMemoryFilesystem homeFs, InMemoryFilesystem workFs}) seeded() {
    final homeFs = InMemoryFilesystem();
    // a little ancestry so reconcile has something to copy
    homeFs.files['/home/cli-defaults/claude/agents/x.md'] = 'A';
    return (homeFs: homeFs, workFs: InMemoryFilesystem());
  }

  const cred = [
    CredentialFile(relativePath: 'providers.json', content: '{"k":"v"}'),
  ];

  test('B1: opt-in on materializes credentials on the work machine', () async {
    final fs = seeded();
    var credLoaded = false;
    final m = RemoteAppDataMaterializer(
      executionCapabilities: AgentCatalog.instance.executionCapabilities,
      loadLocalCredentials: (_) async {
        credLoaded = true;
        return cred;
      },
    );
    await m.materialize(
      homeFs: fs.homeFs,
      homeRoot: '/home',
      workFs: fs.workFs,
      machineRoot: '/remote',
      cli: const AgentId('claude'),
      workspaceId: 'w1',
      optInCredentials: true,
    );
    expect(credLoaded, isTrue);
    expect(
      (await fs.workFs.stat('/remote/providers/claude/providers.json')).isFile,
      isTrue,
    );
  });

  test('B1: opt-in off writes no credentials and does not load them', () async {
    final fs = seeded();
    var credLoaded = false;
    final m = RemoteAppDataMaterializer(
      executionCapabilities: AgentCatalog.instance.executionCapabilities,
      loadLocalCredentials: (_) async {
        credLoaded = true;
        return cred;
      },
    );
    await m.materialize(
      homeFs: fs.homeFs,
      homeRoot: '/home',
      workFs: fs.workFs,
      machineRoot: '/remote',
      cli: const AgentId('claude'),
      workspaceId: 'w1',
      optInCredentials: false,
    );
    expect(credLoaded, isFalse);
    expect(
      (await fs.workFs.stat('/remote/providers/claude/providers.json')).exists,
      isFalse,
    );
  });

  test(
    'B4: skills/plugins linker and relay provisioner run on the work fs',
    () async {
      final fs = seeded();
      final linked = <String>[];
      final relayed = <String>[];
      final m = RemoteAppDataMaterializer(
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        loadLocalCredentials: (_) async => const [],
        linkResources:
            ({
              required workFs,
              required machineRoot,
              required cli,
              required workspaceId,
            }) async => linked.add('${cli.value}@$machineRoot'),
        provisionRelay:
            ({required workFs, required machineRoot, required cli}) async =>
                relayed.add('${cli.value}@$machineRoot'),
      );
      await m.materialize(
        homeFs: fs.homeFs,
        homeRoot: '/home',
        workFs: fs.workFs,
        machineRoot: '/remote',
        cli: const AgentId('claude'),
        workspaceId: 'w1',
        optInCredentials: false,
      );
      expect(linked, ['claude@/remote']);
      expect(relayed, ['claude@/remote']);
    },
  );

  test('opencode seeds home shared plugin deps before reconcile', () async {
    final homeFs = InMemoryFilesystem();
    await homeFs.writeString('/home/cli-defaults/opencode/agents/x.md', 'A');
    final workFs = InMemoryFilesystem();
    final order = <String>[];
    final m = RemoteAppDataMaterializer(
      executionCapabilities: AgentCatalog.instance.executionCapabilities,
      loadLocalCredentials: (_) async => const [],
      ensureOpencodeSharedPluginDeps:
          ({required homeFs, required homeRoot}) async {
            order.add('seed');
            await homeFs.writeString(
              '$homeRoot/cli-defaults/opencode/package.json',
              '{"dependencies":{}}',
            );
          },
      linkResources:
          ({
            required workFs,
            required machineRoot,
            required cli,
            required workspaceId,
          }) async {
            order.add('link');
          },
    );
    await m.materialize(
      homeFs: homeFs,
      homeRoot: '/home',
      workFs: workFs,
      machineRoot: '/remote',
      cli: const AgentId('opencode'),
      workspaceId: 'w1',
      optInCredentials: false,
    );
    expect(order, ['seed', 'link']);
    expect(
      (await workFs.stat('/remote/cli-defaults/opencode/package.json')).isFile,
      isTrue,
    );
  });

  test('non-opencode cli does not seed shared plugin deps', () async {
    final fs = seeded();
    var seedCalls = 0;
    final m = RemoteAppDataMaterializer(
      executionCapabilities: AgentCatalog.instance.executionCapabilities,
      loadLocalCredentials: (_) async => const [],
      ensureOpencodeSharedPluginDeps:
          ({required homeFs, required homeRoot}) async {
            seedCalls++;
          },
    );
    await m.materialize(
      homeFs: fs.homeFs,
      homeRoot: '/home',
      workFs: fs.workFs,
      machineRoot: '/remote',
      cli: const AgentId('claude'),
      workspaceId: 'w1',
      optInCredentials: false,
    );
    expect(seedCalls, 0);
  });

  test(
    'codex discards package-declared remote caches during reconcile',
    () async {
      final homeFs = InMemoryFilesystem();
      final workFs = InMemoryFilesystem();
      await homeFs.writeString(
        '/home/cli-defaults/codex/config.toml',
        'model = "x"',
      );
      await workFs.writeString('/remote/cli-defaults/codex/config.toml', 'old');
      await workFs.writeString(
        '/remote/cli-defaults/codex/.tmp/stale',
        'stale',
      );
      final m = RemoteAppDataMaterializer(
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        loadLocalCredentials: (_) async => const [],
      );

      await m.materialize(
        homeFs: homeFs,
        homeRoot: '/home',
        workFs: workFs,
        machineRoot: '/remote',
        cli: const AgentId('codex'),
        workspaceId: 'w1',
        optInCredentials: false,
      );

      expect(
        await workFs.readString('/remote/cli-defaults/codex/.tmp/stale'),
        isNull,
      );
      expect(
        await workFs.readString('/remote/cli-defaults/codex/config.toml'),
        'model = "x"',
      );
    },
  );
}
