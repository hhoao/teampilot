import 'dart:convert';
import 'dart:io';

import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/repositories/app_provider_repository.dart';
import 'package:teampilot/services/storage/app_paths.dart';
import '../support/test_runtime_context.dart';

import '../support/post_frame_test_harness.dart';
import 'package:teampilot/services/host/app_provider_repository_factory.dart';

void main() {
  late Directory root;
  late AppProviderRepository repo;

  setUp(() async {
    setUpTestAppStorage();
    root = await Directory.systemTemp.createTemp('app_providers_');
    repo = createAppProviderRepository(
      linkedCredentialLookup: null,
      basePath: root.path,
      storage: testHomeStorage,
    );
  });

  tearDown(() async {
    if (await root.exists()) {
      await root.delete(recursive: true);
    }
    tearDownTestAppStorage();
  });

  test('loads empty list when cli providers file is missing', () async {
    expect(await repo.loadProviders(const AgentId('claude')), isEmpty);
    expect(await repo.loadProviders(const AgentId('codex')), isEmpty);
    expect(await repo.loadProviders(const AgentId('flashskyai')), isEmpty);
  });

  test('sees rows saved through another repository instance', () async {
    const first = AppProviderConfig(
      id: 'first',
      cli: AgentId('claude'),
      name: 'First',
    );
    await repo.saveProviders(const AgentId('claude'), [first]);
    expect(
      (await repo.loadProviders(
        const AgentId('claude'),
        reconcileCredentials: false,
      )).map((provider) => provider.id),
      ['first'],
    );

    final other = createAppProviderRepository(
      linkedCredentialLookup: null,
      basePath: root.path,
      storage: testHomeStorage,
    );
    await other.saveProviders(const AgentId('claude'), [
      first,
      const AppProviderConfig(
        id: 'second',
        cli: AgentId('claude'),
        name: 'Second',
      ),
    ]);

    expect(
      (await repo.loadProviders(
        const AgentId('claude'),
        reconcileCredentials: false,
      )).map((provider) => provider.id),
      unorderedEquals(['first', 'second']),
      reason: 'a cached snapshot must follow the file, not stay stale',
    );
  });

  test('recovers a catalog from an interrupted atomic write temp', () async {
    final dir = Directory(p.join(root.path, 'providers', 'claude'));
    await dir.create(recursive: true);
    await File(p.join(dir.path, 'providers.json.tmp.1000')).writeAsString(
      jsonEncode({
        'providers': {
          'older': {'id': 'older', 'cli': 'claude', 'name': 'Older'},
        },
      }),
    );
    await File(p.join(dir.path, 'providers.json.tmp.2000')).writeAsString(
      jsonEncode({
        'providers': {
          'deepseek': {'id': 'deepseek', 'cli': 'claude', 'name': 'DeepSeek'},
        },
      }),
    );

    final loaded = await repo.loadProviders(
      const AgentId('claude'),
      reconcileCredentials: false,
    );

    expect(loaded.map((provider) => provider.id), ['deepseek']);
    final primary = File(p.join(dir.path, 'providers.json'));
    expect(await primary.readAsString(), contains('deepseek'));
    final leftovers = await dir
        .list()
        .where((entity) => entity.path.contains('.tmp.'))
        .toList();
    expect(leftovers, isEmpty);
  });

  test('skips a corrupt temp and adopts the newest decodable one', () async {
    final dir = Directory(p.join(root.path, 'providers', 'claude'));
    await dir.create(recursive: true);
    await File(p.join(dir.path, 'providers.json.tmp.1000')).writeAsString(
      jsonEncode({
        'providers': {
          'deepseek': {'id': 'deepseek', 'cli': 'claude', 'name': 'DeepSeek'},
        },
      }),
    );
    // Killed before flush: a truncated document cannot be adopted.
    await File(
      p.join(dir.path, 'providers.json.tmp.2000'),
    ).writeAsString('{"providers": {"half');

    final loaded = await repo.loadProviders(
      const AgentId('claude'),
      reconcileCredentials: false,
    );

    expect(loaded.map((provider) => provider.id), ['deepseek']);
  });

  test('ignores orphaned temps while the primary catalog exists', () async {
    const provider = AppProviderConfig(
      id: 'deepseek',
      cli: AgentId('claude'),
      name: 'DeepSeek',
    );
    await repo.saveProviders(const AgentId('claude'), [provider]);

    final dir = Directory(p.join(root.path, 'providers', 'claude'));
    await File(
      p.join(dir.path, 'providers.json.tmp.999999999999999'),
    ).writeAsString(
      jsonEncode({
        'providers': {
          'resurrected': {
            'id': 'resurrected',
            'cli': 'claude',
            'name': 'Resurrected',
          },
        },
      }),
    );

    final loaded = await repo.loadProviders(
      const AgentId('claude'),
      reconcileCredentials: false,
    );

    expect(loaded.map((provider) => provider.id), ['deepseek']);
  });

  test('saves and reloads providers under cli-specific catalogs', () async {
    const claudeProvider = AppProviderConfig(
      id: 'deepseek',
      cli: AgentId('claude'),
      name: 'DeepSeek',
      baseUrl: 'https://api.deepseek.com/anthropic',
    );
    const codexProvider = AppProviderConfig(
      id: 'deepseek',
      cli: AgentId('codex'),
      name: 'DeepSeek',
      baseUrl: 'https://api.deepseek.com/v1',
    );

    await repo.saveProviders(const AgentId('claude'), [claudeProvider]);
    await repo.saveProviders(const AgentId('codex'), [codexProvider]);

    expect(
      await File(p.join(root.path, 'providers', 'providers.json')).exists(),
      isFalse,
    );
    expect(
      (await repo.loadProviders(const AgentId('claude'))).single.baseUrl,
      'https://api.deepseek.com/anthropic',
    );
    expect(
      (await repo.loadProviders(const AgentId('codex'))).single.baseUrl,
      'https://api.deepseek.com/v1',
    );
  });

  test('ignores legacy shared providers catalog', () async {
    final legacyFile = File(p.join(root.path, 'providers', 'providers.json'));
    await legacyFile.parent.create(recursive: true);
    await legacyFile.writeAsString('''
{
  "providers": {
    "legacy": { "id": "legacy", "name": "Legacy" }
  }
}
''');

    expect(await repo.loadProviders(const AgentId('claude')), isEmpty);
  });

  test(
    'preserves apiKey within the same cli when edit leaves it empty',
    () async {
      const original = AppProviderConfig(
        id: 'deepseek',
        cli: AgentId('claude'),
        name: 'DeepSeek',
        apiKey: 'sk-secret',
      );
      await repo.saveProviders(const AgentId('claude'), [original]);

      await repo.saveProviders(const AgentId('claude'), [
        original.copyWith(name: 'DeepSeek Renamed', apiKey: ''),
      ]);

      final loaded = await repo.loadProviders(const AgentId('claude'));
      expect(loaded.single.apiKey, 'sk-secret');
      expect(loaded.single.name, 'DeepSeek Renamed');
    },
  );

  test('clears a stored apiKey when the save drops it on purpose', () async {
    const original = AppProviderConfig(
      id: 'xai',
      cli: AgentId('grok'),
      name: 'xAI',
      apiKey: 'xai-secret',
    );
    await repo.saveProviders(const AgentId('grok'), [original]);

    await repo.saveProviders(const AgentId('grok'), [
      original.copyWith(apiKey: '', credentialLink: '', replaceApiKey: true),
    ]);

    final loaded = await repo.loadProviders(const AgentId('grok'));
    expect(loaded.single.apiKey, isEmpty);
    expect(loaded.single.replaceApiKey, isFalse);
  });

  test('writes native codex files for codex providers only', () async {
    const provider = AppProviderConfig(
      id: 'deepseek',
      cli: AgentId('codex'),
      name: 'DeepSeek',
      apiKey: 'sk-test',
      baseUrl: 'https://api.deepseek.com/v1',
    );

    await repo.saveProviders(const AgentId('codex'), [provider]);

    expect(
      await File(
        p.join(root.path, 'providers', 'codex', 'deepseek', 'auth.json'),
      ).exists(),
      isTrue,
    );
    expect(
      await File(
        p.join(root.path, 'providers', 'codex', 'deepseek', 'config.toml'),
      ).exists(),
      isTrue,
    );
  });

  test(
    'writes app flashskyai llm_config.json from flashskyai catalog',
    () async {
      const provider = AppProviderConfig(
        id: 'deepseek',
        cli: AgentId('flashskyai'),
        name: 'DeepSeek',
        apiKey: 'sk-test',
        baseUrl: 'https://api.deepseek.com',
        config: {'provider_type': 'openai'},
      );

      await repo.saveProviders(const AgentId('flashskyai'), [provider]);

      final appFile = File(
        p.join(root.path, 'cli-defaults', 'flashskyai', 'llm_config.json'),
      );
      expect(await appFile.exists(), isTrue);
      final raw = jsonDecode(await appFile.readAsString()) as Map;
      expect((raw['providers'] as Map).keys, contains('deepseek'));
    },
  );

  test(
    'load follows AppStorage home when basePath is not overridden',
    () async {
      final rootA = await Directory.systemTemp.createTemp('providers_a_');
      final rootB = await Directory.systemTemp.createTemp('providers_b_');
      addTearDown(() async {
        if (await rootA.exists()) {
          await rootA.delete(recursive: true);
        }
        if (await rootB.exists()) {
          await rootB.delete(recursive: true);
        }
        resetTestHomeStorage();
        AppPathsBootstrapper.resetForTesting();
      });

      final storage = bindTestNativeHome(rootA.path);

      final dynamicRepo = createAppProviderRepository(
        linkedCredentialLookup: null,
        storage: storage,
      );
      const provider = AppProviderConfig(
        id: 'test',
        cli: AgentId('claude'),
        name: 'Test Provider',
      );
      await dynamicRepo.saveProviders(const AgentId('claude'), [provider]);
      expect(
        await dynamicRepo.loadProviders(const AgentId('claude')),
        hasLength(1),
      );

      await storage.swap(testRuntimeContext(rootB.path));

      expect(await dynamicRepo.loadProviders(const AgentId('claude')), isEmpty);

      await storage.swap(testRuntimeContext(rootA.path));

      expect(
        await dynamicRepo.loadProviders(const AgentId('claude')),
        hasLength(1),
      );
    },
  );

  test('removes stale codex provider directories', () async {
    const provider = AppProviderConfig(
      id: 'deepseek',
      cli: AgentId('codex'),
      name: 'DeepSeek',
      apiKey: 'sk-test',
      baseUrl: 'https://api.deepseek.com/v1',
    );
    await repo.saveProviders(const AgentId('codex'), [provider]);

    expect(
      await Directory(
        p.join(root.path, 'providers', 'codex', 'deepseek'),
      ).exists(),
      isTrue,
    );

    await repo.saveProviders(const AgentId('codex'), const []);

    expect(
      await Directory(
        p.join(root.path, 'providers', 'codex', 'deepseek'),
      ).exists(),
      isFalse,
    );
  });

  test(
    'persistence resolver receives the repository storage context',
    () async {
      final resolver = _RecordingPersistenceResolver();
      final contextualRepo = AppProviderRepository(
        basePath: root.path,
        storage: testHomeStorage,
        persistenceResolver: resolver,
        linkedCredentialLookup: null,
      );

      await contextualRepo.loadProviders(const AgentId('claude'));

      expect(resolver.contexts, hasLength(1));
      expect(resolver.contexts.single.basePath, root.path);
      expect(resolver.contexts.single.storage, same(testHomeStorage));
    },
  );
}

class _RecordingPersistenceResolver
    implements ProviderPersistenceStrategyResolver {
  final contexts = <ProviderPersistenceContext>[];

  @override
  ProviderPersistenceStrategy? resolve(
    AgentId cli,
    ProviderPersistenceContext context,
  ) {
    contexts.add(context);
    return null;
  }
}
