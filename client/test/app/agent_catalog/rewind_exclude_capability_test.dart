import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

void main() {
  setUp(() => AgentCatalog.instance.configureForTestWithNoopPorts());
  tearDown(() => AgentCatalog.instance.resetForTest());

  /// Each agent's native session store, which `session/load` depends on and
  /// which must therefore stay in the rewind checkpoint.
  const nativeStores = <String, String>{
    'antigravity': 'antigravity-acp',
    'claude': 'projects',
    'codebuddy': 'projects',
    'codex': 'sessions',
    'cursor': 'acp-sessions',
    'doubao': 'doubao-transcript.jsonl',
    'grok': 'sessions',
    'opencode': 'opencode.db',
    'qoder': 'projects',
    'qoder-cn': 'projects',
  };

  test('every built-in agent declares a non-empty rewind exclude set', () {
    final catalog = AgentCatalog.instance;
    final ids = catalog.all.map((definition) => definition.id.value).toSet();
    expect(ids, containsAll(nativeStores.keys));

    for (final definition in catalog.all) {
      final capability = catalog.capability<RewindExcludeCapability>(
        definition.id,
      );
      expect(
        capability,
        isNotNull,
        reason: '${definition.id.value} must register RewindExcludeCapability',
      );
      expect(
        capability!.excludeNames,
        isNotEmpty,
        reason: '${definition.id.value} exclude set is empty',
      );
    }
  });

  test('no agent excludes its own native session store', () {
    final catalog = AgentCatalog.instance;
    nativeStores.forEach((id, segment) {
      final capability = catalog.capability<RewindExcludeCapability>(
        AgentId(id),
      );
      expect(
        capability,
        isNotNull,
        reason: '$id must register RewindExcludeCapability',
      );
      expect(
        capability!.excludeNames,
        isNot(contains(segment)),
        reason: '$id must keep its native session store "$segment"',
      );
    });
  });
}
