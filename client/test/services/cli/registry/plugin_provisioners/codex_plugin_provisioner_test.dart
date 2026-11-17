import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/plugin.dart';
import 'package:teampilot/services/cli/codex/capabilities/plugin.dart';
import 'package:teampilot/services/cli/registry/capabilities/plugin_capability.dart';
import 'package:teampilot/services/host/host_one_shot_runner.dart';
import 'package:teampilot/services/storage/runtime_layout.dart';
import 'package:teampilot_common/agent_id.dart';

import '../../../../support/in_memory_filesystem.dart';

final class _RecordingRunner implements HostOneShotRunner {
  _RecordingRunner({
    this.listJson = '{"installed":[]}',
    this.localListJson = '{"installed":[]}',
    this.marketplaceListJson = '{"marketplaces":[]}',
  });

  final String listJson;
  final String localListJson;
  final String marketplaceListJson;
  final calls = <HostRunRequest>[];
  var marketplaceWasAdded = false;

  @override
  Future<HostRunResult> run(HostRunRequest request) async {
    calls.add(request);
    if (request.arguments.contains('marketplace') &&
        request.arguments.contains('add')) {
      marketplaceWasAdded = true;
    }
    if (request.arguments.contains('marketplace') &&
        request.arguments.contains('list')) {
      return HostRunResult(
        exitCode: 0,
        stdout: marketplaceWasAdded
            ? '{"marketplaces":[{"name":"teampilot"}]}'
            : marketplaceListJson,
        stderr: '',
      );
    }
    if (request.arguments.contains('list')) {
      final scopeIndex = request.arguments.indexOf('-m');
      final scope = scopeIndex >= 0 && scopeIndex + 1 < request.arguments.length
          ? request.arguments[scopeIndex + 1]
          : null;
      return HostRunResult(
        exitCode: 0,
        stdout: scope == 'local' ? localListJson : listJson,
        stderr: '',
      );
    }
    return const HostRunResult(exitCode: 0, stdout: '{}', stderr: '');
  }
}

void main() {
  PluginProvisionContext context({
    required InMemoryFilesystem fs,
    required HostOneShotRunner runner,
    List<String> enabledPluginIds = const ['local/demo'],
    List<String> pathPrepend = const [],
  }) {
    return PluginProvisionContext(
      fs: fs,
      teampilotRoot: '/tp',
      configDir: '/cfg',
      bundlePoolDir: '/pool',
      enabledPluginIds: enabledPluginIds,
      installedCatalog: const [
        Plugin(
          id: 'local/demo',
          name: 'demo',
          description: '',
          version: '1.0.0',
          directory: 'demo',
          capabilities: PluginCapabilities(),
          installedAt: 0,
          updatedAt: 0,
        ),
      ],
      layout: RuntimeLayout(teampilotRoot: '/tp', fs: fs),
      tool: const AgentId('codex'),
      hostOneShotRunner: runner,
      executable: '/bin/codex-custom',
      pathPrepend: pathPrepend,
    );
  }

  Future<InMemoryFilesystem> seededFs() async {
    final fs = InMemoryFilesystem();
    await fs.writeString(
      '/pool/demo/.codex-plugin/plugin.json',
      jsonEncode({'name': 'demo', 'version': '1.0.0'}),
    );
    await fs.writeString('/pool/demo/skills/demo/SKILL.md', '# demo');
    return fs;
  }

  test(
    'uses Codex native install and keeps CODEX_HOME/plugins untouched',
    () async {
      final fs = await seededFs();
      final runner = _RecordingRunner();

      await const CodexPluginCapability().provision(
        context(fs: fs, runner: runner),
      );

      expect(
        (await fs.stat('/cfg/plugins')).exists,
        isFalse,
        reason: 'TeamPilot must not materialize Codex managed plugins',
      );
      final marketplace = await fs.readString(
        '/cfg/.teampilot/codex-marketplace/.agents/plugins/marketplace.json',
      );
      expect(jsonDecode(marketplace!)['name'], 'teampilot');
      expect(
        (await fs.stat(
          '/cfg/.teampilot/codex-marketplace/plugins/demo/skills/demo/SKILL.md',
        )).isFile,
        isTrue,
      );
      expect(
        await fs.readSymlinkTarget(
          '/cfg/.teampilot/codex-marketplace/plugins/demo',
        ),
        '/pool/demo',
        reason: 'Codex marketplace sources must link to the reconciled pool',
      );
      expect(runner.calls.map((call) => call.arguments), [
        ['plugin', 'marketplace', 'list', '--json'],
        ['plugin', 'list', '-m', 'teampilot', '--json'],
        ['plugin', 'list', '-m', 'local', '--json'],
        [
          'plugin',
          'marketplace',
          'add',
          '/cfg/.teampilot/codex-marketplace',
          '--json',
        ],
        ['plugin', 'add', 'demo@teampilot', '--json'],
      ]);
      expect(
        runner.calls.every((call) => call.environment?['CODEX_HOME'] == '/cfg'),
        isTrue,
      );
      expect(
        runner.calls.every((call) => call.executable == '/bin/codex-custom'),
        isTrue,
      );
    },
  );

  test('does not rebuild the same native marketplace source twice', () async {
    final fs = await seededFs();
    final runner = _RecordingRunner();
    final provisionContext = context(fs: fs, runner: runner);

    await const CodexPluginCapability().provision(provisionContext);
    await const CodexPluginCapability().provision(provisionContext);

    expect(
      runner.calls
          .where(
            (call) =>
                call.arguments.contains('marketplace') &&
                call.arguments.contains('add'),
          )
          .length,
      1,
    );
  });

  test('passes target CLI paths to every native Codex command', () async {
    final fs = await seededFs();
    final runner = _RecordingRunner();
    const pathPrepend = [
      '/tp/toolchain/node/current/bin',
      '/home/u/.local/bin',
    ];

    await const CodexPluginCapability().provision(
      context(fs: fs, runner: runner, pathPrepend: pathPrepend),
    );

    expect(
      runner.calls.map((call) => call.pathPrepend),
      everyElement(pathPrepend),
    );
  });

  test(
    'skips native add when the matching version is already installed',
    () async {
      final fs = await seededFs();
      final runner = _RecordingRunner(
        listJson: jsonEncode({
          'installed': [
            {
              'name': 'demo',
              'marketplaceName': 'teampilot',
              'version': '1.0.0',
            },
          ],
        }),
      );

      await const CodexPluginCapability().provision(
        context(fs: fs, runner: runner),
      );

      expect(runner.calls.map((call) => call.arguments), [
        ['plugin', 'marketplace', 'list', '--json'],
        ['plugin', 'list', '-m', 'teampilot', '--json'],
        ['plugin', 'list', '-m', 'local', '--json'],
        [
          'plugin',
          'marketplace',
          'add',
          '/cfg/.teampilot/codex-marketplace',
          '--json',
        ],
      ]);
    },
  );

  test(
    'removes stale TeamPilot installs before adding changed plugins',
    () async {
      final fs = await seededFs();
      final runner = _RecordingRunner(
        listJson: jsonEncode({
          'installed': [
            {
              'name': 'demo',
              'marketplaceName': 'teampilot',
              'version': '0.9.0',
            },
            {'name': 'old', 'marketplaceName': 'teampilot', 'version': '1.0.0'},
          ],
        }),
      );

      await const CodexPluginCapability().provision(
        context(fs: fs, runner: runner),
      );

      expect(runner.calls.map((call) => call.arguments), [
        ['plugin', 'marketplace', 'list', '--json'],
        ['plugin', 'list', '-m', 'teampilot', '--json'],
        ['plugin', 'list', '-m', 'local', '--json'],
        [
          'plugin',
          'marketplace',
          'add',
          '/cfg/.teampilot/codex-marketplace',
          '--json',
        ],
        ['plugin', 'remove', 'demo@teampilot', '--json'],
        ['plugin', 'remove', 'old@teampilot', '--json'],
        ['plugin', 'add', 'demo@teampilot', '--json'],
      ]);
    },
  );

  test('removes legacy local installs scoped independently', () async {
    final fs = await seededFs();
    await fs.writeString('/cfg/plugins/demo/.codex-plugin/plugin.json', '{}');
    final runner = _RecordingRunner(
      localListJson: jsonEncode({
        'installed': [
          {'name': 'demo', 'marketplaceName': 'local', 'version': '1.0.0'},
        ],
      }),
    );

    await const CodexPluginCapability().provision(
      context(fs: fs, runner: runner),
    );

    expect(runner.calls.map((call) => call.arguments), [
      ['plugin', 'marketplace', 'list', '--json'],
      ['plugin', 'list', '-m', 'teampilot', '--json'],
      ['plugin', 'list', '-m', 'local', '--json'],
      [
        'plugin',
        'marketplace',
        'add',
        '/cfg/.teampilot/codex-marketplace',
        '--json',
      ],
      ['plugin', 'remove', 'demo@local', '--json'],
      ['plugin', 'add', 'demo@teampilot', '--json'],
    ]);
  });

  test(
    'removes the native marketplace when no plugins remain enabled',
    () async {
      final fs = InMemoryFilesystem();
      final runner = _RecordingRunner(
        listJson: jsonEncode({
          'installed': [
            {
              'name': 'demo',
              'marketplaceName': 'teampilot',
              'version': '1.0.0',
            },
          ],
        }),
        marketplaceListJson: jsonEncode({
          'marketplaces': [
            {'name': 'teampilot'},
          ],
        }),
      );

      await const CodexPluginCapability().provision(
        context(fs: fs, runner: runner, enabledPluginIds: const []),
      );

      expect(runner.calls.map((call) => call.arguments), [
        ['plugin', 'list', '-m', 'teampilot', '--json'],
        ['plugin', 'remove', 'demo@teampilot', '--json'],
        ['plugin', 'marketplace', 'list', '--json'],
        ['plugin', 'marketplace', 'remove', 'teampilot', '--json'],
      ]);
    },
  );

  test(
    'never queries unscoped plugin lists that would hit remote marketplaces',
    () async {
      final fs = await seededFs();
      final runner = _RecordingRunner();

      await const CodexPluginCapability().provision(
        context(fs: fs, runner: runner),
      );

      final listCalls = runner.calls.where(
        (call) => call.arguments.contains('list'),
      );
      expect(listCalls, isNotEmpty);
      for (final call in listCalls) {
        if (call.arguments.contains('marketplace')) continue;
        expect(
          call.arguments,
          contains('-m'),
          reason: 'plugin list must be scoped to a local marketplace',
        );
      }
    },
  );
}
