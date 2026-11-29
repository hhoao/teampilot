import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot/services/storage/home_storage.dart';
import 'package:teampilot_common/agent_id.dart';

import '../../../support/in_memory_filesystem.dart';
import 'package:teampilot/services/host/app_provider_repository_factory.dart';

const _configDir = '/tmp/headless-qoder';

void main() {
  group('provisioning', () {
    late InMemoryFilesystem fs;
    late HomeStorage storage;
    late QoderHeadlessCapability cap;

    setUp(() {
      fs = InMemoryFilesystem();
      storage = fakeHomeStorage(filesystem: fs);
      cap = QoderHeadlessCapability(
        storage: storage,
        providerCatalog: createAppProviderRepository(
          linkedCredentialLookup: null,
          basePath: storage.paths.basePath,
          fs: storage.fs,
          storage: storage,
        ),
      );
    });

    Future<void> seedProviderStore(String providerId, String user) async {
      final dir = '/tp/providers/qoder/$providerId';
      await fs.ensureDir(dir);
      await fs.atomicWrite('$dir/user', user);
      await fs.atomicWrite('$dir/machine_id', 'MID');
    }

    HeadlessLaunchContext provisionCtx({
      String providerId = 'work',
      AppProviderConfig? provider,
      String model = '',
      String effort = '',
    }) => HeadlessLaunchContext(
      provider: provider,
      providerId: providerId,
      model: model,
      effort: effort,
      configDir: _configDir,
    );

    Future<Map<String, Object?>> readSettings() async =>
        jsonDecode((await fs.readString('$_configDir/settings.json'))!)
            as Map<String, Object?>;

    test(
      'writes settings.json and seeds .auth from the provider store',
      () async {
        await seedProviderStore('work', 'USER');
        const provider = AppProviderConfig(
          id: 'work',
          cli: AgentId('qoder'),
          name: 'Work',
          isOfficial: true,
          defaultModel: 'glm-5.3',
        );
        await fs.ensureDir(_configDir);
        await fs.atomicWrite(
          '$_configDir/settings.json',
          jsonEncode({'telemetry': false}),
        );

        final result = await cap.provision(
          provisionCtx(
            provider: provider,
            model: 'qwen3.8-flash',
            effort: 'high',
          ),
        );

        expect(result.status, HeadlessProvisionStatus.ready);
        expect(result.warnings, isEmpty);
        expect(result.extraEnvironment, isEmpty);
        final settings = await readSettings();
        expect(settings['model'], 'qwen3.8-flash');
        expect(settings['reasoningEffort'], 'high');
        expect(settings['telemetry'], isFalse);
        expect(await fs.readString('$_configDir/.auth/user'), 'USER');
        expect(await fs.readString('$_configDir/.auth/machine_id'), 'MID');
      },
    );

    test('falls back to the catalog provider model', () async {
      await seedProviderStore('work', 'USER');
      await fs.ensureDir('/tp/providers/qoder');
      await fs.atomicWrite(
        '/tp/providers/qoder/providers.json',
        jsonEncode({
          'providers': {
            'work': {
              'id': 'work',
              'cli': 'qoder',
              'name': 'Work',
              'defaultModel': 'glm-5.3',
            },
          },
        }),
      );

      final result = await cap.provision(provisionCtx());

      expect(result.status, HeadlessProvisionStatus.ready);
      expect((await readSettings())['model'], 'glm-5.3');
      expect(await fs.readString('$_configDir/.auth/user'), 'USER');
    });

    test('seeds from the machine login without writing to it', () async {
      await fs.ensureDir('/home/test/.qoder/.auth');
      await fs.atomicWrite('/home/test/.qoder/.auth/user', 'MACHINE');
      await fs.atomicWrite('/home/test/.qoder/.auth/machine_id', 'M2');
      final machineBefore = await fs.listDirRecursive('/home/test/.qoder');

      final result = await cap.provision(provisionCtx(providerId: 'missing'));

      expect(result.status, HeadlessProvisionStatus.ready);
      expect(await fs.readString('$_configDir/.auth/user'), 'MACHINE');
      expect(await fs.readString('$_configDir/.auth/machine_id'), 'M2');
      expect(
        await fs.listDirRecursive('/home/test/.qoder'),
        machineBefore,
        reason: 'the machine ~/.qoder tree is a read-only copy source',
      );
    });

    test('an empty provider id still seeds from the machine login', () async {
      await fs.ensureDir('/home/test/.qoder/.auth');
      await fs.atomicWrite('/home/test/.qoder/.auth/user', 'MACHINE');
      await fs.atomicWrite('/home/test/.qoder/.auth/machine_id', 'M2');

      final result = await cap.provision(provisionCtx(providerId: ''));

      expect(result.status, HeadlessProvisionStatus.ready);
      expect(result.warnings, isEmpty);
      expect(await fs.readString('$_configDir/.auth/user'), 'MACHINE');
      expect(await fs.readString('$_configDir/.auth/machine_id'), 'M2');
    });

    test('reports credentialsMissing when no login exists', () async {
      final result = await cap.provision(provisionCtx(providerId: 'missing'));

      expect(result.status, HeadlessProvisionStatus.credentialsMissing);
      expect(result.warnings, isEmpty);
      expect((await fs.stat('$_configDir/.auth')).exists, isFalse);
      expect((await fs.stat('$_configDir/settings.json')).isFile, isTrue);
    });
  });
}
