import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/cli/registry/agent_ports/app_agent_registry.dart';
import 'package:teampilot/services/storage/runtime_layout.dart';
import 'package:teampilot/services/storage/workspace_cli_cache.dart';
import 'package:teampilot_common/agent_id.dart';

import '../../support/in_memory_filesystem.dart';

void main() {
  setUp(() => AppAgentRegistry.instance.configureForTestWithNoopPorts());

  final cache = WorkspaceCliCache(
    layout: RuntimeLayout(teampilotRoot: '/tp', fs: InMemoryFilesystem()),
  );

  test('empty provider id is _shared', () {
    expect(WorkspaceCliCache.providerKey(null), '_shared');
    expect(WorkspaceCliCache.providerKey('  '), '_shared');
    expect(WorkspaceCliCache.providerKey('acct-1'), 'acct-1');
  });

  test('global cursor plugins cache is under workspace/cache', () {
    expect(
      cache.globalEntryPath(
        tool: const AgentId('cursor').value,
        providerId: 'acct-1',
        cacheRel: 'plugins/cache',
      ),
      '/tp/workspace/cache/cli/cursor/acct-1/plugins/cache',
    );
  });

  test('workspace tool rel for cursor plugins is fake-home path', () {
    final binding = WorkspaceCliCache.bindingFor(
      const AgentId('cursor'),
    ).singleWhere((b) => b.cacheRel == 'plugins/cache');
    expect(binding.toolRel, 'home/.cursor/plugins/cache');
  });

  test('codex binds the remote plugin catalog cache', () {
    final binding = WorkspaceCliCache.bindingFor(const AgentId('codex')).singleWhere(
      (b) => b.cacheRel == WorkspaceCliCache.codexRemoteCatalogCacheRel,
    );
    expect(binding.toolRel, 'cache/remote_plugin_catalog');
  });
}
