import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot_common/agent_id.dart';

import '../../../../support/in_memory_filesystem.dart';

HeadlessLaunchContext ctx({String effort = '', String model = 'm'}) =>
    HeadlessLaunchContext(
      prompt: 'P',
      model: model,
      effort: effort,
      configDir: '/tmp/c',
    );

void main() {
  test('opencode: run prompt + model + OPENCODE_CONFIG_DIR', () {
    const cap = OpencodeHeadlessCapability();
    final run = ctx();
    final args = const CliLaunchArgAssembler().assembleHeadless(
      AgentCatalog.instance.tryGet(const AgentId('opencode'))!,
      run,
    );
    expect(args, containsAllInOrder(['--standalone', 'run']));
    // The model selector is written once, into `opencode.json` `"model"`, by
    // the headless config writer — never as a second `--model` argument that
    // would have to re-derive the upstream namespace (Go vs Zen) on its own.
    expect(args, isNot(contains('--model')));
    expect(args, containsAllInOrder(['P']));
    expect(args, isNot(contains('--agent')));
    expect(cap.buildEnvironment(run)['OPENCODE_CONFIG_DIR'], '/tmp/c');
  });

  test(
    'opencode: headless provision writes the per-model context window',
    () async {
      final fs = InMemoryFilesystem();
      const provider = AppProviderConfig(
        id: 'anthropic',
        cli: const AgentId('opencode'),
        name: 'Anthropic',
        defaultModel: 'm',
        config: {
          'models': {
            'm': {
              'name': 'M',
              'model': 'm',
              'enabled': true,
              'contextWindow': 200000,
            },
          },
        },
      );
      final cap = OpencodeHeadlessCapability(
        storage: fakeHomeStorage(filesystem: fs),
      );
      await cap.provision(
        HeadlessLaunchContext(
          provider: provider,
          providerId: provider.id,
          model: 'm',
          effort: '',
          configDir: '/tmp/oc',
        ),
      );

      final contents = await fs.readString(p.join('/tmp/oc', 'opencode.json'));
      final config = jsonDecode(contents!) as Map<String, Object?>;
      final models =
          ((config['providers'] as Map)['anthropic'] as Map)['models'] as Map;
      expect((models['m']['limit'] as Map)['context'], 200000);
    },
  );

  test('flashskyai: -p print mode', () {
    final args = const CliLaunchArgAssembler().assembleHeadless(
      AgentCatalog.instance.tryGet(const AgentId('flashskyai'))!,
      ctx(),
    );
    expect(args, containsAllInOrder(['-p', 'P']));
  });
}
