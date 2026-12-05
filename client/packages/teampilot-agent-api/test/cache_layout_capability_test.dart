import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

void main() {
  const bindings = <CliCacheBinding>[
    CliCacheBinding(
      cacheRel: 'plugins/cache',
      toolRel: 'home/.cursor/plugins/cache',
    ),
    CliCacheBinding(
      cacheRel: 'statsig-cache.json',
      toolRel: 'home/.cursor/statsig-cache.json',
      isFile: true,
    ),
  ];
  const remoteDiscardPaths = ['.tmp', 'scratch/cache'];
  const cap = CacheLayoutCapability(
    bindings,
    remoteDiscardPaths: remoteDiscardPaths,
  );

  test('the const binding list is preserved verbatim and in order', () {
    expect(cap.bindings, same(bindings));
    expect(cap.bindings.length, 2);
    expect(cap.bindings[0].cacheRel, 'plugins/cache');
    expect(cap.bindings[0].isFile, isFalse);
    expect(cap.bindings[1].cacheRel, 'statsig-cache.json');
    expect(cap.bindings[1].isFile, isTrue);
  });

  test('remote discard paths are preserved verbatim and in order', () {
    expect(cap.remoteDiscardPaths, same(remoteDiscardPaths));
    expect(cap.remoteDiscardPaths, ['.tmp', 'scratch/cache']);
  });

  test('an empty table declares no shared-cache mirror or remote discard', () {
    const empty = CacheLayoutCapability([]);

    expect(empty.bindings, isEmpty);
    expect(empty.remoteDiscardPaths, isEmpty);
  });

  test('CacheLayoutCapability is an AgentCapability', () {
    expect(cap, isA<AgentCapability>());
  });
}
