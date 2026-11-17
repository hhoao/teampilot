import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/cli/registry/agent_ports/app_agent_registry.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'package:teampilot_agents_bundle/register_all.g.dart';

/// Frozen expectation table copied verbatim from the removed
/// `WorkspaceCliCache.bindingFor` switch (Spec 10.4 T3). Kept independent of
/// the 11 agent definitions on purpose: if a package binding drifts, this test
/// goes red instead of silently following the new value.
const Map<String, List<CliCacheBinding>> _expected = {
  'cursor': [
    CliCacheBinding(
      cacheRel: 'plugins/cache',
      toolRel: 'home/.cursor/plugins/cache',
    ),
    CliCacheBinding(
      cacheRel: 'statsig-cache.json',
      toolRel: 'home/.cursor/statsig-cache.json',
      isFile: true,
    ),
  ],
  'opencode': [
    CliCacheBinding(
      cacheRel: 'package.json',
      toolRel: 'package.json',
      isFile: true,
    ),
    CliCacheBinding(
      cacheRel: 'package-lock.json',
      toolRel: 'package-lock.json',
      isFile: true,
    ),
    CliCacheBinding(cacheRel: 'node_modules', toolRel: 'node_modules'),
  ],
  'codex': [
    CliCacheBinding(cacheRel: 'tmp-plugins', toolRel: '.tmp/plugins'),
    CliCacheBinding(cacheRel: 'plugins-cache', toolRel: 'plugins/cache'),
    // Added upstream with "share the codex remote plugin catalog cache";
    // the binding moved into the codex agent package with the same rels.
    CliCacheBinding(
      cacheRel: 'remote-plugin-catalog',
      toolRel: 'cache/remote_plugin_catalog',
    ),
  ],
  'claude': [],
  'flashskyai': [],
  'gemini': [],
  'codebuddy': [],
  'antigravity': [],
  'qoder': [],
  'qoder-cn': [],
  'grok': [],
};

void main() {
  setUp(() => AppAgentRegistry.instance.configureForTestWithNoopPorts());

  test('every cli cache layout matches the frozen legacy table', () {
    for (final cli in builtInAgentIds) {
      final expected = _expected[cli.value];
      expect(
        expected,
        isNotNull,
        reason: '${cli.value} missing from frozen expectation table',
      );
      final cap = AppAgentRegistry.instance.capability<CacheLayoutCapability>(
        cli.value,
      );
      expect(
        cap,
        isNotNull,
        reason: '${cli.value} missing CacheLayoutCapability',
      );
      final actual = cap!.bindings;
      expect(actual.length, expected!.length, reason: '${cli.value} count');
      for (var i = 0; i < expected.length; i++) {
        expect(
          actual[i].cacheRel,
          expected[i].cacheRel,
          reason: '${cli.value}[$i].cacheRel',
        );
        expect(
          actual[i].toolRel,
          expected[i].toolRel,
          reason: '${cli.value}[$i].toolRel',
        );
        expect(
          actual[i].isFile,
          expected[i].isFile,
          reason: '${cli.value}[$i].isFile',
        );
      }
    }
  });
}
