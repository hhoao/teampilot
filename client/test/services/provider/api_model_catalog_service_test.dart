import 'dart:async';

import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/provider/api_model_catalog_service.dart';

import '../../support/in_memory_filesystem.dart';

void main() {
  test('parses model ids from API data, removes duplicates and blanks', () {
    final ids = ApiModelCatalogService.parseModelIds({
      'data': [
        {'id': ' model-b '},
        {'id': ''},
        {'id': 'model-a'},
        {'id': 'model-b'},
        {'name': 'missing-id'},
      ],
    });

    expect(ids, ['model-a', 'model-b']);
  });

  test('cache entry round trips only timestamp and model ids', () {
    const original = ApiModelCatalogCacheEntry(
      fetchedAtMs: 42,
      modelIds: ['model-a'],
    );

    expect(ApiModelCatalogCacheEntry.fromJson(original.toJson()).modelIds, [
      'model-a',
    ]);
    expect(original.toJson().keys, containsAll(['fetchedAtMs', 'modelIds']));
    expect(original.toJson().keys, isNot(contains('apiKey')));
  });

  test('OpenAI uses official v1 models endpoint and bearer auth', () async {
    late http.Request request;
    const provider = AppProviderConfig(
      id: 'openai-test',
      cli: AgentId('codex'),
      name: 'OpenAI',
      apiKey: 'secret',
    );
    final service = ApiModelCatalogService(
      storage: fakeHomeStorage(),
      protocol: ApiModelCatalogProtocol.openAi,
      fs: InMemoryFilesystem(),
      basePath: '/data/tp',
      cacheDirectory: 'codex_models',
      httpClient: MockClient((next) async {
        request = next;
        return http.Response('{"data":[{"id":"gpt-test"}]}', 200);
      }),
    );

    await service.ensureLoaded(providerId: 'openai-test', provider: provider);

    expect(request.url.toString(), 'https://api.openai.com/v1/models');
    expect(request.headers['authorization'], 'Bearer secret');
    expect(request.headers.containsKey('x-api-key'), isFalse);
    expect(service.modelIdsFor(providerId: 'openai-test', provider: provider), [
      'gpt-test',
    ]);
  });

  test('Anthropic appends v1 models to a custom API root', () async {
    late http.Request request;
    final service = ApiModelCatalogService(
      storage: fakeHomeStorage(),
      protocol: ApiModelCatalogProtocol.anthropic,
      fs: InMemoryFilesystem(),
      basePath: '/data/tp',
      cacheDirectory: 'claude_models',
      httpClient: MockClient((next) async {
        request = next;
        return http.Response('{"data":[{"id":"claude-test"}]}', 200);
      }),
    );

    await service.ensureLoaded(
      providerId: 'anthropic-test',
      provider: const AppProviderConfig(
        id: 'anthropic-test',
        cli: AgentId('claude'),
        name: 'Anthropic',
        apiKey: 'secret',
        baseUrl: 'https://proxy.example.test/anthropic',
      ),
    );

    expect(
      request.url.toString(),
      'https://proxy.example.test/anthropic/v1/models',
    );
    expect(request.headers['x-api-key'], 'secret');
    expect(request.headers['anthropic-version'], '2023-06-01');
  });

  test('Anthropic OAuth bearer token authenticates model listing', () async {
    late http.Request request;
    final service = ApiModelCatalogService(
      storage: fakeHomeStorage(),
      protocol: ApiModelCatalogProtocol.anthropic,
      fs: InMemoryFilesystem(),
      basePath: '/data/tp',
      cacheDirectory: 'claude_models',
      httpClient: MockClient((next) async {
        request = next;
        return http.Response('{"data":[{"id":"claude-opus-5-5"}]}', 200);
      }),
    );

    await service.ensureLoaded(
      providerId: 'claude-official',
      provider: const AppProviderConfig(
        id: 'claude-official',
        cli: AgentId('claude'),
        name: 'Claude',
        isOfficial: true,
      ),
      accessToken: 'oauth-token',
    );

    expect(request.headers['authorization'], 'Bearer oauth-token');
    expect(request.headers['anthropic-beta'], 'oauth-2025-04-20');
    expect(request.headers.containsKey('x-api-key'), isFalse);
    expect(service.modelIdsFor(providerId: 'claude-official'), [
      'claude-opus-5-5',
    ]);
  });

  test('no request without an API key or OAuth token', () async {
    var requests = 0;
    final service = ApiModelCatalogService(
      storage: fakeHomeStorage(),
      protocol: ApiModelCatalogProtocol.anthropic,
      fs: InMemoryFilesystem(),
      basePath: '/data/tp',
      cacheDirectory: 'claude_models',
      httpClient: MockClient((_) async {
        requests++;
        return http.Response('{}', 200);
      }),
    );

    await service.ensureLoaded(
      providerId: 'claude-official',
      provider: const AppProviderConfig(
        id: 'claude-official',
        cli: AgentId('claude'),
        name: 'Claude',
        isOfficial: true,
      ),
    );

    expect(requests, 0);
    expect(service.modelIdsFor(providerId: 'claude-official'), isEmpty);
  });

  test('successful refresh writes cache and notifies listeners', () async {
    final fs = InMemoryFilesystem();
    var notifications = 0;
    final service = ApiModelCatalogService(
      storage: fakeHomeStorage(),
      protocol: ApiModelCatalogProtocol.openAi,
      fs: fs,
      basePath: '/data/tp',
      cacheDirectory: 'codex_models',
      httpClient: MockClient(
        (_) async => http.Response('{"data":[{"id":"gpt-test"}]}', 200),
      ),
    );
    service.catalogUpdates.addListener(() => notifications++);

    await service.ensureLoaded(
      providerId: 'openai-test',
      provider: const AppProviderConfig(
        id: 'openai-test',
        cli: AgentId('codex'),
        name: 'OpenAI',
        apiKey: 'secret',
      ),
    );

    expect(notifications, 1);
    expect(
      fs.files.keys,
      contains(
        '/data/tp/cache/codex_models/'
        'api-https-api-openai-com-v1-models-f81427bf.json',
      ),
    );
  });

  test('fresh disk cache avoids a network request', () async {
    final fs = InMemoryFilesystem();
    const provider = AppProviderConfig(
      id: 'openai-test',
      cli: AgentId('codex'),
      name: 'OpenAI',
      apiKey: 'secret',
    );
    final writer = ApiModelCatalogService(
      storage: fakeHomeStorage(),
      protocol: ApiModelCatalogProtocol.openAi,
      fs: fs,
      basePath: '/data/tp',
      cacheDirectory: 'codex_models',
      httpClient: MockClient((_) async => http.Response('', 500)),
    );
    await writer.writeCacheForTest(
      providerId: 'openai-test',
      provider: provider,
      entry: ApiModelCatalogCacheEntry(
        fetchedAtMs: DateTime.now().millisecondsSinceEpoch,
        modelIds: const ['cached-model'],
      ),
    );

    var requests = 0;
    final reader = ApiModelCatalogService(
      storage: fakeHomeStorage(),
      protocol: ApiModelCatalogProtocol.openAi,
      fs: fs,
      basePath: '/data/tp',
      cacheDirectory: 'codex_models',
      httpClient: MockClient((_) async {
        requests++;
        return http.Response('', 500);
      }),
    );
    await reader.ensureLoaded(providerId: 'openai-test', provider: provider);

    expect(requests, 0);
    expect(reader.modelIdsFor(providerId: 'openai-test', provider: provider), [
      'cached-model',
    ]);
  });

  test('expired cache is replaced by a successful live response', () async {
    final fs = InMemoryFilesystem();
    const provider = AppProviderConfig(
      id: 'openai-test',
      cli: AgentId('codex'),
      name: 'OpenAI',
      apiKey: 'secret',
    );
    final service = ApiModelCatalogService(
      storage: fakeHomeStorage(),
      protocol: ApiModelCatalogProtocol.openAi,
      fs: fs,
      basePath: '/data/tp',
      cacheDirectory: 'codex_models',
      httpClient: MockClient(
        (_) async => http.Response('{"data":[{"id":"live-model"}]}', 200),
      ),
      cacheTtl: const Duration(minutes: 1),
    );
    await service.writeCacheForTest(
      providerId: 'openai-test',
      provider: provider,
      entry: ApiModelCatalogCacheEntry(
        fetchedAtMs: DateTime.now()
            .subtract(const Duration(hours: 1))
            .millisecondsSinceEpoch,
        modelIds: const ['old-model'],
      ),
    );

    await service.ensureLoaded(providerId: 'openai-test', provider: provider);

    expect(service.modelIdsFor(providerId: 'openai-test', provider: provider), [
      'live-model',
    ]);
  });

  test(
    'failed live refresh keeps a valid disk cache and does not throw',
    () async {
      final fs = InMemoryFilesystem();
      const provider = AppProviderConfig(
        id: 'openai-test',
        cli: AgentId('codex'),
        name: 'OpenAI',
        apiKey: 'secret',
      );
      final service = ApiModelCatalogService(
        storage: fakeHomeStorage(),
        protocol: ApiModelCatalogProtocol.openAi,
        fs: fs,
        basePath: '/data/tp',
        cacheDirectory: 'codex_models',
        httpClient: MockClient((_) async => http.Response('not-json', 500)),
        cacheTtl: const Duration(minutes: 1),
      );
      await service.writeCacheForTest(
        providerId: 'openai-test',
        provider: provider,
        entry: ApiModelCatalogCacheEntry(
          fetchedAtMs: DateTime.now()
              .subtract(const Duration(hours: 1))
              .millisecondsSinceEpoch,
          modelIds: const ['cached-model'],
        ),
      );

      await expectLater(
        service.ensureLoaded(providerId: 'openai-test', provider: provider),
        completes,
      );
      expect(
        service.modelIdsFor(providerId: 'openai-test', provider: provider),
        ['cached-model'],
      );
    },
  );

  test('missing API key skips network and leaves no live ids', () async {
    var requests = 0;
    final service = ApiModelCatalogService(
      storage: fakeHomeStorage(),
      protocol: ApiModelCatalogProtocol.openAi,
      fs: InMemoryFilesystem(),
      basePath: '/data/tp',
      cacheDirectory: 'codex_models',
      httpClient: MockClient((_) async {
        requests++;
        return http.Response('{"data":[{"id":"unexpected"}]}', 200);
      }),
    );

    await service.ensureLoaded(
      providerId: 'oauth-provider',
      provider: const AppProviderConfig(
        id: 'oauth-provider',
        cli: AgentId('codex'),
        name: 'OAuth',
      ),
    );

    expect(requests, 0);
    expect(service.modelIdsFor(providerId: 'oauth-provider'), isEmpty);
  });

  test(
    'stale disk cache is visible before the live refresh completes',
    () async {
      final fs = InMemoryFilesystem();
      final storage = fakeHomeStorage();
      final gate = Completer<http.Response>();
      const provider = AppProviderConfig(
        id: 'openai-test',
        cli: AgentId('codex'),
        name: 'OpenAI',
        apiKey: 'secret',
      );
      final writer = ApiModelCatalogService(
        storage: storage,
        protocol: ApiModelCatalogProtocol.openAi,
        fs: fs,
        basePath: '/data/tp',
        cacheDirectory: 'codex_models',
        httpClient: MockClient((_) async => http.Response('', 500)),
      );
      await writer.writeCacheForTest(
        providerId: 'openai-test',
        provider: provider,
        entry: ApiModelCatalogCacheEntry(
          fetchedAtMs: DateTime.now()
              .subtract(const Duration(hours: 1))
              .millisecondsSinceEpoch,
          modelIds: const ['cached-model'],
        ),
      );

      final reader = ApiModelCatalogService(
        storage: storage,
        protocol: ApiModelCatalogProtocol.openAi,
        fs: fs,
        basePath: '/data/tp',
        cacheDirectory: 'codex_models',
        httpClient: MockClient((_) => gate.future),
        cacheTtl: const Duration(minutes: 1),
      );
      final refresh = reader.ensureLoaded(
        providerId: 'openai-test',
        provider: provider,
      );
      await pumpEventQueue();
      expect(
        reader.modelIdsFor(providerId: 'openai-test', provider: provider),
        ['cached-model'],
      );

      gate.complete(http.Response('{"data":[{"id":"live-model"}]}', 200));
      await refresh;
      expect(
        reader.modelIdsFor(providerId: 'openai-test', provider: provider),
        ['live-model'],
      );
    },
  );

  test('failed refresh keeps a disk-seeded stale cache', () async {
    final fs = InMemoryFilesystem();
    final storage = fakeHomeStorage();
    const provider = AppProviderConfig(
      id: 'openai-test',
      cli: AgentId('codex'),
      name: 'OpenAI',
      apiKey: 'secret',
    );
    final writer = ApiModelCatalogService(
      storage: storage,
      protocol: ApiModelCatalogProtocol.openAi,
      fs: fs,
      basePath: '/data/tp',
      cacheDirectory: 'codex_models',
      httpClient: MockClient((_) async => http.Response('', 500)),
    );
    await writer.writeCacheForTest(
      providerId: 'openai-test',
      provider: provider,
      entry: ApiModelCatalogCacheEntry(
        fetchedAtMs: DateTime.now()
            .subtract(const Duration(hours: 1))
            .millisecondsSinceEpoch,
        modelIds: const ['cached-model'],
      ),
    );

    final reader = ApiModelCatalogService(
      storage: storage,
      protocol: ApiModelCatalogProtocol.openAi,
      fs: fs,
      basePath: '/data/tp',
      cacheDirectory: 'codex_models',
      httpClient: MockClient((_) async => http.Response('not-json', 500)),
      cacheTtl: const Duration(minutes: 1),
    );
    await reader.ensureLoaded(providerId: 'openai-test', provider: provider);

    expect(reader.modelIdsFor(providerId: 'openai-test', provider: provider), [
      'cached-model',
    ]);
  });

  test('two providers on one base URL share a single fetch', () async {
    final fs = InMemoryFilesystem();
    final storage = fakeHomeStorage();
    var requests = 0;
    final service = ApiModelCatalogService(
      storage: storage,
      protocol: ApiModelCatalogProtocol.openAi,
      fs: fs,
      basePath: '/data/tp',
      cacheDirectory: 'codex_models',
      httpClient: MockClient((_) async {
        requests++;
        return http.Response('{"data":[{"id":"m$requests"}]}', 200);
      }),
      cacheTtl: const Duration(minutes: 1),
    );
    const a = AppProviderConfig(
      id: 'a',
      cli: AgentId('codex'),
      name: 'A',
      baseUrl: 'https://x.com/v1',
      apiKey: 'k',
    );
    const b = AppProviderConfig(
      id: 'b',
      cli: AgentId('codex'),
      name: 'B',
      baseUrl: 'https://x.com/v1/',
      apiKey: 'k',
    );

    await Future.wait([
      service.ensureLoaded(providerId: 'a', provider: a),
      service.ensureLoaded(providerId: 'b', provider: b),
    ]);

    expect(requests, 1, reason: 'one source, one request');
    expect(service.modelIdsFor(providerId: 'a', provider: a), ['m1']);
    expect(service.modelIdsFor(providerId: 'b', provider: b), ['m1']);

    await service.ensureLoaded(
      providerId: 'b',
      provider: b,
      forceRefresh: true,
    );

    expect(requests, 2);
    expect(service.modelIdsFor(providerId: 'a', provider: a), [
      'm2',
    ], reason: 'refreshing one row updates the shared entry');
  });

  test('different base URLs keep separate entries', () async {
    final fs = InMemoryFilesystem();
    final storage = fakeHomeStorage();
    var requests = 0;
    final service = ApiModelCatalogService(
      storage: storage,
      protocol: ApiModelCatalogProtocol.openAi,
      fs: fs,
      basePath: '/data/tp',
      cacheDirectory: 'codex_models',
      httpClient: MockClient((request) async {
        requests++;
        final id = request.url.host == 'x.com' ? 'mx' : 'my';
        return http.Response('{"data":[{"id":"$id"}]}', 200);
      }),
      cacheTtl: const Duration(minutes: 1),
    );
    const a = AppProviderConfig(
      id: 'a',
      cli: AgentId('codex'),
      name: 'A',
      baseUrl: 'https://x.com/v1',
      apiKey: 'k',
    );
    const b = AppProviderConfig(
      id: 'b',
      cli: AgentId('codex'),
      name: 'B',
      baseUrl: 'https://y.com/v1',
      apiKey: 'k',
    );

    await Future.wait([
      service.ensureLoaded(providerId: 'a', provider: a),
      service.ensureLoaded(providerId: 'b', provider: b),
    ]);

    expect(requests, 2, reason: 'two sources, two requests');
    expect(service.modelIdsFor(providerId: 'a', provider: a), ['mx']);
    expect(service.modelIdsFor(providerId: 'b', provider: b), ['my']);
  });

  test('official rows with empty API keys stay separate', () async {
    final fs = InMemoryFilesystem();
    final storage = fakeHomeStorage();
    var requests = 0;
    final service = ApiModelCatalogService(
      storage: storage,
      protocol: ApiModelCatalogProtocol.anthropic,
      fs: fs,
      basePath: '/data/tp',
      cacheDirectory: 'claude_models',
      httpClient: MockClient((_) async {
        requests++;
        return http.Response('{"data":[{"id":"m"}]}', 200);
      }),
      cacheTtl: const Duration(minutes: 1),
    );
    const a = AppProviderConfig(
      id: 'a',
      cli: AgentId('claude'),
      name: 'A',
      isOfficial: true,
      category: AppProviderCategory.official,
    );
    const b = AppProviderConfig(
      id: 'b',
      cli: AgentId('claude'),
      name: 'B',
      isOfficial: true,
      category: AppProviderCategory.official,
    );

    await Future.wait([
      service.ensureLoaded(providerId: 'a', provider: a, accessToken: 'ta'),
      service.ensureLoaded(providerId: 'b', provider: b, accessToken: 'tb'),
    ]);

    expect(
      requests,
      2,
      reason: 'official rows are account-bound and must not share a source',
    );
    expect(service.modelIdsFor(providerId: 'a', provider: a), ['m']);
    expect(service.modelIdsFor(providerId: 'b', provider: b), ['m']);
  });
}
