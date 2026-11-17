import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/cli/registry/capabilities/plugin_capability.dart';
import 'package:teampilot/services/cli/registry/capabilities/plugin_manifest_paths.dart';
import 'package:teampilot/services/cli/registry/capabilities/skill_capability.dart';
import 'package:teampilot/services/cli/registry/cli_tool_registry.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_agents_bundle/register_all.g.dart';

void main() {
  // CliToolRegistry.builtIn() exists and calls registerBuiltInCliTools internally.
  CliToolRegistry buildRegistry() => CliToolRegistry.builtIn();

  test('every launchable CLI exposes a PluginCapability', () {
    final registry = buildRegistry();
    for (final cli in builtInAgentIds) {
      final cap = registry.capability<PluginCapability>(cli);
      expect(cap, isNotNull, reason: '$cli must expose PluginCapability');
    }
  });

  test('manifest paths follow each CLI plugin format', () {
    final registry = buildRegistry();
    PluginManifestPaths? paths(AgentIdentityRef cli) =>
        registry.capability<PluginCapability>(cli)!.manifestPaths;
    expect(paths(const AgentId('claude'))?.manifestDirName, '.claude-plugin');
    expect(
      paths(const AgentId('flashskyai'))?.manifestDirName,
      '.flashskyai-plugin',
    );
    expect(paths(const AgentId('codex'))?.manifestDirName, '.codex-plugin');
    expect(paths(const AgentId('cursor'))?.manifestDirName, '.cursor-plugin');
    expect(paths(const AgentId('opencode')), isNull);
  });

  test('member plugins subpath: cursor nests under plugins/local', () {
    final registry = buildRegistry();
    for (final cli in [
      const AgentId('claude'),
      const AgentId('flashskyai'),
      const AgentId('codex'),
      const AgentId('opencode'),
    ]) {
      expect(registry.capability<PluginCapability>(cli)!.memberPluginsSubpath, [
        'plugins',
      ], reason: '$cli');
    }
    expect(
      registry
          .capability<PluginCapability>(const AgentId('cursor'))!
          .memberPluginsSubpath,
      ['plugins', 'local'],
    );
  });

  test('every launchable CLI links plugins as directories', () {
    final registry = buildRegistry();
    for (final cli in builtInAgentIds) {
      final cap = registry.capability<PluginCapability>(cli)!;
      expect(
        cap.pluginsRepresentation,
        ResourceRepresentation.linkedDirectory,
        reason: '$cli',
      );
      expect(
        cap.pluginsSubdir,
        cli == const AgentId('cursor') ? 'plugins/local' : 'plugins',
        reason: '$cli',
      );
    }
  });

  test('only claude, flashskyai, and cursor consume marketplaces', () {
    final registry = buildRegistry();
    for (final cli in [
      const AgentId('claude'),
      const AgentId('flashskyai'),
      const AgentId('cursor'),
    ]) {
      expect(
        registry.capability<PluginCapability>(cli)!.consumesMarketplaces,
        isTrue,
        reason: '$cli',
      );
    }
    for (final cli in [const AgentId('codex'), const AgentId('opencode')]) {
      expect(
        registry.capability<PluginCapability>(cli)!.consumesMarketplaces,
        isFalse,
        reason: '$cli',
      );
    }
  });

  test('Codex delegates plugin ownership to the native CLI', () {
    final registry = buildRegistry();
    expect(
      registry
          .capability<PluginCapability>(const AgentId('codex'))!
          .runtimeOwnership,
      PluginRuntimeOwnership.native,
    );
    for (final cli in [
      const AgentId('claude'),
      const AgentId('flashskyai'),
      const AgentId('opencode'),
      const AgentId('cursor'),
    ]) {
      expect(
        registry.capability<PluginCapability>(cli)!.runtimeOwnership,
        PluginRuntimeOwnership.teamPilot,
        reason: '$cli',
      );
    }
  });

  test('only opencode seeds shared plugin deps before reconcile', () {
    final registry = buildRegistry();
    for (final cli in builtInAgentIds) {
      final expectsSeed = cli == const AgentId('opencode');
      expect(
        registry
            .capability<PluginCapability>(cli)!
            .needsSharedPluginDepsBeforeReconcile,
        expectsSeed,
        reason: '$cli',
      );
    }
  });

  test(
    'pluginCapabilityForTool resolves the same instance as the registry',
    () {
      final registry = buildRegistry();
      for (final cli in builtInAgentIds) {
        expect(
          pluginCapabilityForTool(cli, registry: registry),
          same(registry.capability<PluginCapability>(cli)),
          reason: '$cli',
        );
      }
    },
  );
}
