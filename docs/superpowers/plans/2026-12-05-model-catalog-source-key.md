# Model Catalog Source Key Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Key every model catalog by its fetch source instead of the provider row, so providers on the same endpoint share one cache entry, one in-flight fetch, one refresh, and one loading state.

**Architecture:** Add a defaulted `ProviderCapability.modelCatalogSourceKey` plus shared URL canonicalization in `teampilot_agent_api`. Each model service keys its memory, in-flight map, and disk file by that source key. The cascade menu carries the source key on `ComposeCascadeProvider` and tracks refreshes by it, so rows on one source spin and update together.

**Tech Stack:** Dart, Flutter, `flutter_bloc`, `package:http`, `package:crypto`, `flutter_test`.

**Spec:** `docs/superpowers/specs/2026-12-05-model-catalog-source-key-design.md`

## Global Constraints

- Never invoke `flutter test` directly. Run tests with `cd client && dart run tool/run_tests.dart <paths>`.
- Test loop: `flutter analyze` on touched files for the inner loop; targeted suites for verification. Do not run the full suite per task.
- No `print`; diagnostics use `AppLogger`.
- No new user-facing strings, so no l10n regeneration.
- Stage only the files named in each task. Never `git add -A` or `git add .` — the repo has submodules.
- `client/packages/shared_ui` is untouched by this plan.
- Commit after every task; do not amend.
- Follow TDD: failing test → run → implement → run → commit.

---

### Task 1: Shared endpoint helpers and the capability default

**Files:**
- Create: `client/packages/teampilot-agent-api/lib/src/models/api_model_catalog_endpoint.dart`
- Modify: `client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart`
- Modify: `client/packages/teampilot-agent-api/lib/src/capabilities/provider_capability.dart`
- Modify: `client/lib/services/provider/api_model_catalog_service.dart`
- Test: `client/packages/teampilot-agent-api/test/api_model_catalog_endpoint_test.dart`

**Interfaces:**
- Consumes: nothing.
- Produces:
  - `enum ApiModelCatalogProtocol { openAi, anthropic }` (moved from the app service into the package)
  - `Uri apiModelCatalogModelsUri(String baseUrl, ApiModelCatalogProtocol protocol)`
  - `String apiModelCatalogSourceKey(String baseUrl, ApiModelCatalogProtocol protocol)` → `'api:<canonical uri>'`
  - `ProviderCapability.modelCatalogSourceKey({required AppProviderConfig? provider, required String providerId}) → String` (default `providerId.trim()`)

- [ ] **Step 1: Write the failing test**

Create `client/packages/teampilot-agent-api/test/api_model_catalog_endpoint_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  group('apiModelCatalogModelsUri', () {
    test('falls back to the protocol default for an empty base URL', () {
      expect(
        apiModelCatalogModelsUri('', ApiModelCatalogProtocol.openAi).toString(),
        'https://api.openai.com/v1/models',
      );
      expect(
        apiModelCatalogModelsUri(
          '   ',
          ApiModelCatalogProtocol.anthropic,
        ).toString(),
        'https://api.anthropic.com/v1/models',
      );
    });

    test('normalizes /v1, /v1/ and a bare host to one URI', () {
      final a = apiModelCatalogModelsUri(
        'https://x.com/v1',
        ApiModelCatalogProtocol.openAi,
      );
      final b = apiModelCatalogModelsUri(
        'https://x.com/v1/',
        ApiModelCatalogProtocol.openAi,
      );
      final c = apiModelCatalogModelsUri(
        'https://x.com',
        ApiModelCatalogProtocol.openAi,
      );
      expect(a.toString(), 'https://x.com/v1/models');
      expect(b.toString(), a.toString());
      expect(c.toString(), a.toString());
    });

    test('keeps an existing /models suffix', () {
      expect(
        apiModelCatalogModelsUri(
          'https://x.com/v1/models',
          ApiModelCatalogProtocol.openAi,
        ).toString(),
        'https://x.com/v1/models',
      );
    });
  });

  group('apiModelCatalogSourceKey', () {
    test('normalized spellings share one key', () {
      expect(
        apiModelCatalogSourceKey(
          'https://x.com/v1',
          ApiModelCatalogProtocol.openAi,
        ),
        apiModelCatalogSourceKey(
          'https://x.com/v1/',
          ApiModelCatalogProtocol.openAi,
        ),
      );
      expect(
        apiModelCatalogSourceKey(
          'https://x.com/v1',
          ApiModelCatalogProtocol.openAi,
        ),
        'api:https://x.com/v1/models',
      );
    });
  });
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `cd client && dart run tool/run_tests.dart packages/teampilot-agent-api/test/api_model_catalog_endpoint_test.dart`

Expected: FAIL to compile — `apiModelCatalogModelsUri` / `ApiModelCatalogProtocol` are not exported by `teampilot_agent_api`.

- [ ] **Step 3: Add the endpoint helpers**

Create `client/packages/teampilot-agent-api/lib/src/models/api_model_catalog_endpoint.dart`:

```dart
/// Supported provider API model-list response formats.
enum ApiModelCatalogProtocol { openAi, anthropic }

/// Canonical `/models` URI for a provider base URL.
///
/// An empty [baseUrl] falls back to the protocol's official endpoint. A base
/// URL that already ends in `/models` is kept; otherwise `/v1/models` is
/// appended (or `/models` after a `/v1` path).
Uri apiModelCatalogModelsUri(
  String baseUrl,
  ApiModelCatalogProtocol protocol,
) {
  final trimmed = baseUrl.trim();
  if (trimmed.isEmpty) {
    return Uri.parse(
      protocol == ApiModelCatalogProtocol.openAi
          ? 'https://api.openai.com/v1/models'
          : 'https://api.anthropic.com/v1/models',
    );
  }

  final parsed = Uri.parse(trimmed);
  final path = parsed.path.replaceFirst(RegExp(r'/+$'), '');
  if (path.endsWith('/models')) return parsed;
  final suffix = path.endsWith('/v1') ? '/models' : '/v1/models';
  return parsed.replace(path: '${path.isEmpty ? '' : path}$suffix');
}

/// Identity of the catalog behind [baseUrl].
///
/// Providers that resolve to the same URI share one cache entry, one in-flight
/// fetch, and one refresh.
String apiModelCatalogSourceKey(
  String baseUrl,
  ApiModelCatalogProtocol protocol,
) => 'api:${apiModelCatalogModelsUri(baseUrl, protocol)}';
```

Add the export next to the other model exports in
`client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart` (line 246 is
`export 'src/models/agent_model_catalog.dart';`):

```dart
export 'src/models/api_model_catalog_endpoint.dart';
```

- [ ] **Step 4: Add the capability default**

In `client/packages/teampilot-agent-api/lib/src/capabilities/provider_capability.dart`,
immediately after `refreshModelCatalog` (ends at the `async {}` on line 246), add:

```dart
  /// Identity of the model catalog this provider reads. Providers that return
  /// the same key share one cache entry, one in-flight fetch, and one refresh.
  String modelCatalogSourceKey({
    required AppProviderConfig? provider,
    required String providerId,
  }) => providerId.trim();
```

- [ ] **Step 5: Point the app service at the shared helpers**

In `client/lib/services/provider/api_model_catalog_service.dart`:

1. Delete the local `enum ApiModelCatalogProtocol { openAi, anthropic }`
   declaration and its doc comment.
2. Keep the existing `import 'package:teampilot_agent_api/teampilot_agent_api.dart';`
   and add a re-export so `cli_bootstrap_wiring.dart` and the tests keep
   resolving the enum from this file:

```dart
export 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show ApiModelCatalogProtocol;
```

3. Replace the body of `_fetchLive`'s request line
   `_modelsUri(provider.baseUrl)` with
   `apiModelCatalogModelsUri(provider.baseUrl, protocol)`, and delete the private
   `_modelsUri` method.

- [ ] **Step 6: Run the test to verify it passes**

Run: `cd client && dart run tool/run_tests.dart packages/teampilot-agent-api/test/api_model_catalog_endpoint_test.dart test/services/provider/api_model_catalog_service_test.dart`

Expected: PASS. The service test proves the enum move and `_modelsUri` removal did not change behavior.

- [ ] **Step 7: Analyze**

Run: `cd client && flutter analyze packages/teampilot-agent-api/lib/src/models/api_model_catalog_endpoint.dart packages/teampilot-agent-api/lib/src/capabilities/provider_capability.dart lib/services/provider/api_model_catalog_service.dart`

Expected: no issues.

- [ ] **Step 8: Commit**

```bash
git add client/packages/teampilot-agent-api/lib/src/models/api_model_catalog_endpoint.dart \
  client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart \
  client/packages/teampilot-agent-api/lib/src/capabilities/provider_capability.dart \
  client/lib/services/provider/api_model_catalog_service.dart \
  client/packages/teampilot-agent-api/test/api_model_catalog_endpoint_test.dart
git commit -m "feat(agent-api): canonicalize model catalog endpoints into a source key"
```

---

### Task 2: Source-keyed `ApiModelCatalogService`

**Files:**
- Modify: `client/lib/services/provider/api_model_catalog_service.dart`
- Modify: `client/packages/teampilot-agent-api/lib/src/models/agent_model_catalog.dart`
- Modify: `client/packages/teampilot-agents/teampilot-agent-claude/lib/src/provider/claude_provider_host.dart:32`
- Modify: `client/packages/teampilot-agents/teampilot-agent-codex/lib/src/provider/codex_catalog_source.dart:21`
- Modify: `client/packages/teampilot-agents/teampilot-agent-codex/test/support/fake_api_model_catalog.dart`
- Test: `client/test/services/provider/api_model_catalog_service_test.dart`

**Interfaces:**
- Consumes: `apiModelCatalogSourceKey`, `apiModelCatalogModelsUri` (Task 1).
- Produces:
  - `AgentApiModelCatalog.modelIdsFor({required String providerId, AppProviderConfig? provider})`
  - `ApiModelCatalogService.writeCacheForTest({required String providerId, AppProviderConfig? provider, required ApiModelCatalogCacheEntry entry})`
  - Disk files under `cache/<cacheDirectory>/<slug>-<hash8>.json`

- [ ] **Step 1: Write the failing tests**

Append to `client/test/services/provider/api_model_catalog_service_test.dart`, inside the top-level `main()`:

```dart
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
    expect(
      service.modelIdsFor(providerId: 'a', provider: a),
      ['m2'],
      reason: 'refreshing one row updates the shared entry',
    );
  });

  test('different base URLs keep separate entries', () async {
    final fs = InMemoryFilesystem();
    final storage = fakeHomeStorage();
    final service = ApiModelCatalogService(
      storage: storage,
      protocol: ApiModelCatalogProtocol.openAi,
      fs: fs,
      basePath: '/data/tp',
      cacheDirectory: 'codex_models',
      httpClient: MockClient((request) async {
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

    expect(service.modelIdsFor(providerId: 'a', provider: a), ['mx']);
    expect(service.modelIdsFor(providerId: 'b', provider: b), ['my']);
  });
```

Then update the two disk-seeding tests (`covers a stale disk cache before
refresh` and `failed refresh keeps a disk-seeded stale cache`): give
`writeCacheForTest` and every `modelIdsFor` call the same provider object the
test already builds for `ensureLoaded`. Example for the second test:

```dart
    await writer.writeCacheForTest(
      providerId: 'openai-test',
      provider: const AppProviderConfig(
        id: 'openai-test',
        cli: AgentId('codex'),
        name: 'OpenAI',
        apiKey: 'secret',
      ),
      entry: ApiModelCatalogCacheEntry(
        fetchedAtMs: DateTime.now()
            .subtract(const Duration(hours: 1))
            .millisecondsSinceEpoch,
        modelIds: const ['cached-model'],
      ),
    );
```

and replace each `reader.modelIdsFor(providerId: 'openai-test')` with
`reader.modelIdsFor(providerId: 'openai-test', provider: provider)` where
`provider` is a `const AppProviderConfig(...)` holding the same id/baseUrl/apiKey
used by `ensureLoaded`.

- [ ] **Step 2: Run the tests to verify they fail**

Run: `cd client && dart run tool/run_tests.dart test/services/provider/api_model_catalog_service_test.dart`

Expected: FAIL to compile — `modelIdsFor` / `writeCacheForTest` do not accept `provider`.

- [ ] **Step 3: Implement source keying**

In `client/lib/services/provider/api_model_catalog_service.dart`:

Add the crypto import:

```dart
import 'package:crypto/crypto.dart';
```

Add the key helper above `modelIdsFor`:

```dart
  /// Source key for [providerId]. With a [provider], providers that resolve to
  /// the same `/models` endpoint share one entry; without one, the id is the
  /// key.
  String _sourceKey(String providerId, AppProviderConfig? provider) {
    final id = providerId.trim();
    if (provider == null) return id;
    return apiModelCatalogSourceKey(provider.baseUrl, protocol);
  }
```

Replace `modelIdsFor`:

```dart
  List<String> modelIdsFor({
    required String providerId,
    AppProviderConfig? provider,
  }) {
    final entry = _memory[_sourceKey(providerId, provider)];
    return entry == null ? const [] : List<String>.unmodifiable(entry.modelIds);
  }
```

In `ensureLoaded`, replace the key line:

```dart
    final key = _sourceKey(providerId, provider);
```

and keep the empty-id guard before it:

```dart
    final id = providerId.trim();
    if (id.isEmpty) return Future.value();
    final key = _sourceKey(id, provider);
```

In `writeCacheForTest`, accept the provider and use the key:

```dart
  @visibleForTesting
  Future<void> writeCacheForTest({
    required String providerId,
    AppProviderConfig? provider,
    required ApiModelCatalogCacheEntry entry,
  }) async {
    final key = _sourceKey(providerId, provider);
    _memory[key] = entry;
    final roots = await _resolveStorage();
    await _writeDiskCache(roots, key, entry);
  }
```

Replace `_cacheFilePath` with a source-key slug plus hash:

```dart
  String _cacheFilePath(_ResolvedStorage roots, String sourceKey) {
    final slug = sourceKey
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    final capped = slug.length > 64 ? slug.substring(0, 64) : slug;
    final digest = sha256.convert(utf8.encode(sourceKey)).toString();
    return roots.fs.pathContext.join(
      roots.basePath,
      'cache',
      cacheDirectory,
      '$capped-${digest.substring(0, 8)}.json',
    );
  }
```

Rename the `providerId` parameters of `_load`, `_readDiskCache`, and
`_writeDiskCache` to `sourceKey` (their bodies already pass the value straight
through to `_cacheFilePath`).

- [ ] **Step 4: Update the interface and call sites**

In `client/packages/teampilot-agent-api/lib/src/models/agent_model_catalog.dart`:

```dart
  List<String> modelIdsFor({
    required String providerId,
    AppProviderConfig? provider,
  });
```

In `client/packages/teampilot-agents/teampilot-agent-claude/lib/src/provider/claude_provider_host.dart:32`:

```dart
        ? _modelsService?.modelIdsFor(providerId: provider.id, provider: provider) ??
```

In `client/packages/teampilot-agents/teampilot-agent-codex/lib/src/provider/codex_catalog_source.dart:21`:

```dart
        ? _modelsService?.modelIdsFor(
              providerId: provider?.id ?? providerId,
              provider: provider,
            ) ??
```

In `client/packages/teampilot-agents/teampilot-agent-codex/test/support/fake_api_model_catalog.dart`:

```dart
  List<String> modelIdsFor({
    required String providerId,
    AppProviderConfig? provider,
  }) => modelIds;
```

- [ ] **Step 5: Run the tests to verify they pass**

Run: `cd client && dart run tool/run_tests.dart test/services/provider/api_model_catalog_service_test.dart packages/teampilot-agents/teampilot-agent-codex/test/codex_model_catalog_test.dart`

Expected: PASS.

- [ ] **Step 6: Analyze**

Run: `cd client && flutter analyze lib/services/provider/api_model_catalog_service.dart packages/teampilot-agent-api/lib/src/models/agent_model_catalog.dart packages/teampilot-agents/teampilot-agent-claude/lib/src/provider/claude_provider_host.dart packages/teampilot-agents/teampilot-agent-codex/lib/src/provider/codex_catalog_source.dart`

Expected: only the three pre-existing `annotate_overrides` infos in `api_model_catalog_service.dart`.

- [ ] **Step 7: Commit**

```bash
git add client/lib/services/provider/api_model_catalog_service.dart \
  client/packages/teampilot-agent-api/lib/src/models/agent_model_catalog.dart \
  client/packages/teampilot-agents/teampilot-agent-claude/lib/src/provider/claude_provider_host.dart \
  client/packages/teampilot-agents/teampilot-agent-codex/lib/src/provider/codex_catalog_source.dart \
  client/packages/teampilot-agents/teampilot-agent-codex/test/support/fake_api_model_catalog.dart \
  client/test/services/provider/api_model_catalog_service_test.dart
git commit -m "feat(provider): share one API model catalog per endpoint"
```

---

### Task 3: Codex — one CLI catalog for every OAuth row

**Files:**
- Modify: `client/packages/teampilot-agents/teampilot-agent-codex/lib/src/provider/codex_models_service.dart`
- Modify: `client/packages/teampilot-agents/teampilot-agent-codex/lib/src/provider/codex_provider.dart`
- Test: `client/packages/teampilot-agents/teampilot-agent-codex/test/codex_models_service_test.dart`
- Test: `client/packages/teampilot-agents/teampilot-agent-codex/test/codex_provider_source_key_test.dart`

**Interfaces:**
- Consumes: `apiModelCatalogSourceKey` (Task 1), `isOfficialCodexOAuthProvider` (existing, same package).
- Produces: `CodexProviderCapability.modelCatalogSourceKey` — API-key rows → `api:<uri>`, official OAuth rows → `codex-cli`, other rows → `providerId`.

- [ ] **Step 1: Write the failing service test**

Create `client/packages/teampilot-agents/teampilot-agent-codex/test/codex_models_service_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_codex/teampilot_agent_codex.dart';

import 'support/in_memory_filesystem.dart';

void main() {
  late InMemoryFilesystem fs;

  setUp(() {
    fs = InMemoryFilesystem();
  });

  test('two provider ids share one probe and one cache entry', () async {
    var calls = 0;
    final service = CodexModelsService(
      fs: fs,
      basePath: '/app',
      executable: 'codex',
      processRunner: (executable, arguments, {environment, workingDirectory}) async {
        calls++;
        expect(executable, 'codex');
        expect(arguments, ['debug', 'models']);
        return const CodexModelsProcessResult(
          exitCode: 0,
          stdout: '{"models":[{"slug":"m1"}]}',
          stderr: '',
        );
      },
    );

    await service.ensureLoaded(providerId: 'a');
    await service.ensureLoaded(providerId: 'b');

    expect(calls, 1, reason: 'the probe is CLI-global');
    expect(service.modelIdsFor(providerId: 'a'), ['m1']);
    expect(service.modelIdsFor(providerId: 'b'), ['m1']);
  });
}
```

- [ ] **Step 2: Write the failing capability test**

Create `client/packages/teampilot-agents/teampilot-agent-codex/test/codex_provider_source_key_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_codex/teampilot_agent_codex.dart';
import 'package:teampilot_common/agent_id.dart';

void main() {
  const capability = CodexProviderCapability();

  test('API-key rows key by the normalized base URL', () {
    const provider = AppProviderConfig(
      id: 'p1',
      cli: AgentId('codex'),
      name: 'P1',
      baseUrl: 'https://x.com/v1',
      apiKey: 'k',
    );
    expect(
      capability.modelCatalogSourceKey(provider: provider, providerId: 'p1'),
      'api:https://x.com/v1/models',
    );
  });

  test('official OAuth rows share the CLI source', () {
    const provider = AppProviderConfig(
      id: 'official',
      cli: AgentId('codex'),
      name: 'OpenAI',
      isOfficial: true,
      category: AppProviderCategory.official,
    );
    expect(
      capability.modelCatalogSourceKey(
        provider: provider,
        providerId: 'official',
      ),
      'codex-cli',
    );
  });

  test('custom rows without a key stay per provider', () {
    const provider = AppProviderConfig(
      id: 'custom',
      cli: AgentId('codex'),
      name: 'Custom',
    );
    expect(
      capability.modelCatalogSourceKey(provider: provider, providerId: 'custom'),
      'custom',
    );
  });
}
```

- [ ] **Step 3: Run both tests to verify they fail**

Run: `cd client && dart run tool/run_tests.dart packages/teampilot-agents/teampilot-agent-codex/test/codex_models_service_test.dart packages/teampilot-agents/teampilot-agent-codex/test/codex_provider_source_key_test.dart`

Expected: the service test fails with `calls == 2`; the capability test fails because the default returns `p1` / `official` / `custom`.

- [ ] **Step 4: Make the CLI cache global**

In `client/packages/teampilot-agents/teampilot-agent-codex/lib/src/provider/codex_models_service.dart`:

1. Change the constant:

```dart
  static const _globalCacheKey = 'codex-cli';
```

2. `modelIdsFor` reads the single entry:

```dart
  List<String> modelIdsFor({String providerId = ''}) =>
      _memory[_globalCacheKey] == null
      ? const []
      : List<String>.unmodifiable(_memory[_globalCacheKey]!.modelIds);
```

3. In `ensureLoaded`, replace `final key = _cacheKey(providerId);` with
   `final key = _globalCacheKey;`.

4. Delete the now-unused `_cacheKey` method.

- [ ] **Step 5: Add the capability override**

In `client/packages/teampilot-agents/teampilot-agent-codex/lib/src/provider/codex_provider.dart`,
inside `CodexProviderCapability` (after `defaultOfficialProviderId`):

```dart
  @override
  String modelCatalogSourceKey({
    required AppProviderConfig? provider,
    required String providerId,
  }) {
    if (provider == null) return providerId.trim();
    if (provider.apiKey.trim().isNotEmpty) {
      return apiModelCatalogSourceKey(
        provider.baseUrl,
        ApiModelCatalogProtocol.openAi,
      );
    }
    return isOfficialCodexOAuthProvider(provider)
        ? 'codex-cli'
        : providerId.trim();
  }
```

Add `import 'codex_official_provider.dart';` if the file does not already import
it.

- [ ] **Step 6: Run the tests to verify they pass**

Run: `cd client && dart run tool/run_tests.dart packages/teampilot-agents/teampilot-agent-codex/test/codex_models_service_test.dart packages/teampilot-agents/teampilot-agent-codex/test/codex_provider_source_key_test.dart packages/teampilot-agents/teampilot-agent-codex/test/codex_model_catalog_test.dart`

Expected: PASS.

- [ ] **Step 7: Analyze and commit**

Run: `cd client && flutter analyze packages/teampilot-agents/teampilot-agent-codex/lib/src/provider/codex_models_service.dart packages/teampilot-agents/teampilot-agent-codex/lib/src/provider/codex_provider.dart`

```bash
git add client/packages/teampilot-agents/teampilot-agent-codex/lib/src/provider/codex_models_service.dart \
  client/packages/teampilot-agents/teampilot-agent-codex/lib/src/provider/codex_provider.dart \
  client/packages/teampilot-agents/teampilot-agent-codex/test/codex_models_service_test.dart \
  client/packages/teampilot-agents/teampilot-agent-codex/test/codex_provider_source_key_test.dart
git commit -m "feat(codex): share one CLI model catalog across providers"
```

---

### Task 4: Antigravity — one CLI catalog

**Files:**
- Modify: `client/packages/teampilot-agents/teampilot-agent-antigravity/lib/src/provider/antigravity_models_service.dart`
- Modify: `client/packages/teampilot-agents/teampilot-agent-antigravity/lib/src/provider/antigravity_provider.dart`
- Test: `client/packages/teampilot-agents/teampilot-agent-antigravity/test/antigravity_models_service_test.dart`
- Test: `client/packages/teampilot-agents/teampilot-agent-antigravity/test/antigravity_provider_source_key_test.dart`

**Interfaces:**
- Consumes: `ProviderCapability.modelCatalogSourceKey` (Task 1).
- Produces: `AntigravityProviderCapability.modelCatalogSourceKey` → `'antigravity-cli'` for every provider.

- [ ] **Step 1: Write the failing tests**

Append to `client/packages/teampilot-agents/teampilot-agent-antigravity/test/antigravity_models_service_test.dart`:

```dart
  test('two provider ids share one probe and one cache entry', () async {
    var calls = 0;
    final service = serviceWith((
      executable,
      arguments, {
      environment,
      workingDirectory,
    }) async {
      calls++;
      return const AntigravityModelsProcessResult(
        exitCode: 0,
        stdout: 'gemini-3.8-flash\tGemini 3.8 Flash\n',
        stderr: '',
      );
    });

    await service.ensureLoaded(providerId: 'a');
    await service.ensureLoaded(providerId: 'b');

    expect(calls, 1);
    expect(service.modelIdsFor(providerId: 'a'), ['gemini-3.8-flash']);
    expect(service.modelIdsFor(providerId: 'b'), ['gemini-3.8-flash']);
  });
```

Create `client/packages/teampilot-agents/teampilot-agent-antigravity/test/antigravity_provider_source_key_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_antigravity/teampilot_agent_antigravity.dart';
import 'package:teampilot_common/agent_id.dart';

void main() {
  test('every provider shares the CLI catalog source', () {
    const capability = AntigravityProviderCapability();
    const provider = AppProviderConfig(
      id: 'official',
      cli: AgentId('antigravity'),
      name: 'Antigravity',
    );
    expect(
      capability.modelCatalogSourceKey(
        provider: provider,
        providerId: 'official',
      ),
      'antigravity-cli',
    );
  });
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `cd client && dart run tool/run_tests.dart packages/teampilot-agents/teampilot-agent-antigravity/test/antigravity_models_service_test.dart packages/teampilot-agents/teampilot-agent-antigravity/test/antigravity_provider_source_key_test.dart`

Expected: service test fails with `calls == 2`; capability test gets `official` instead of `antigravity-cli`.

- [ ] **Step 3: Make the CLI cache global**

In `client/packages/teampilot-agents/teampilot-agent-antigravity/lib/src/provider/antigravity_models_service.dart`:

1. Change the constant:

```dart
  static const _globalCacheKey = 'antigravity-cli';
```

2. `modelIdsFor` reads the single entry:

```dart
  List<String> modelIdsFor({String providerId = ''}) =>
      _memory[_globalCacheKey] == null
      ? const []
      : List<String>.unmodifiable(_memory[_globalCacheKey]!.modelIds);
```

3. In `ensureLoaded`, replace `final key = _cacheKey(providerId);` with
   `final key = _globalCacheKey;`.

4. Delete the now-unused `_cacheKey` method.

- [ ] **Step 4: Add the capability override**

In `client/packages/teampilot-agents/teampilot-agent-antigravity/lib/src/provider/antigravity_provider.dart`,
inside `AntigravityProviderCapability` (after `defaultOfficialProviderId`):

```dart
  @override
  String modelCatalogSourceKey({
    required AppProviderConfig? provider,
    required String providerId,
  }) => 'antigravity-cli';
```

- [ ] **Step 5: Run the tests to verify they pass**

Run: `cd client && dart run tool/run_tests.dart packages/teampilot-agents/teampilot-agent-antigravity/test/antigravity_models_service_test.dart packages/teampilot-agents/teampilot-agent-antigravity/test/antigravity_provider_source_key_test.dart packages/teampilot-agents/teampilot-agent-antigravity/test/antigravity_official_catalog_test.dart`

Expected: PASS.

- [ ] **Step 6: Analyze and commit**

Run: `cd client && flutter analyze packages/teampilot-agents/teampilot-agent-antigravity/lib/src/provider/antigravity_models_service.dart packages/teampilot-agents/teampilot-agent-antigravity/lib/src/provider/antigravity_provider.dart`

```bash
git add client/packages/teampilot-agents/teampilot-agent-antigravity/lib/src/provider/antigravity_models_service.dart \
  client/packages/teampilot-agents/teampilot-agent-antigravity/lib/src/provider/antigravity_provider.dart \
  client/packages/teampilot-agents/teampilot-agent-antigravity/test/antigravity_models_service_test.dart \
  client/packages/teampilot-agents/teampilot-agent-antigravity/test/antigravity_provider_source_key_test.dart
git commit -m "feat(antigravity): share one CLI model catalog across providers"
```

---

### Task 5: Opencode — declare the CLI source

**Files:**
- Modify: `client/packages/teampilot-agents/teampilot-agent-opencode/lib/src/provider/opencode_provider.dart`
- Test: `client/packages/teampilot-agents/teampilot-agent-opencode/test/opencode_provider_source_key_test.dart`

**Interfaces:**
- Consumes: `ProviderCapability.modelCatalogSourceKey` (Task 1).
- Produces: `OpencodeProviderCapability.modelCatalogSourceKey` → `'opencode-cli'`.

- [ ] **Step 1: Write the failing test**

Create `client/packages/teampilot-agents/teampilot-agent-opencode/test/opencode_provider_source_key_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_opencode/teampilot_agent_opencode.dart';
import 'package:teampilot_common/agent_id.dart';

void main() {
  test('every provider shares the CLI catalog source', () {
    const capability = OpencodeProviderCapability();
    const provider = AppProviderConfig(
      id: 'opencode-go',
      cli: AgentId('opencode'),
      name: 'OpenCode Go',
    );
    expect(
      capability.modelCatalogSourceKey(
        provider: provider,
        providerId: 'opencode-go',
      ),
      'opencode-cli',
    );
  });
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `cd client && dart run tool/run_tests.dart packages/teampilot-agents/teampilot-agent-opencode/test/opencode_provider_source_key_test.dart`

Expected: FAIL — returns `opencode-go`.

- [ ] **Step 3: Add the override**

In `client/packages/teampilot-agents/teampilot-agent-opencode/lib/src/provider/opencode_provider.dart`,
inside `OpencodeProviderCapability` (after `defaultOfficialProviderId`):

```dart
  @override
  String modelCatalogSourceKey({
    required AppProviderConfig? provider,
    required String providerId,
  }) => 'opencode-cli';
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `cd client && dart run tool/run_tests.dart packages/teampilot-agents/teampilot-agent-opencode/test/opencode_provider_source_key_test.dart`

Expected: PASS.

- [ ] **Step 5: Analyze and commit**

Run: `cd client && flutter analyze packages/teampilot-agents/teampilot-agent-opencode/lib/src/provider/opencode_provider.dart`

```bash
git add client/packages/teampilot-agents/teampilot-agent-opencode/lib/src/provider/opencode_provider.dart \
  client/packages/teampilot-agents/teampilot-agent-opencode/test/opencode_provider_source_key_test.dart
git commit -m "feat(opencode): declare the CLI catalog source"
```

---

### Task 6: Claude — endpoint rows share, official rows stay per account

**Files:**
- Modify: `client/packages/teampilot-agents/teampilot-agent-claude/lib/src/provider/claude_provider.dart`
- Test: `client/packages/teampilot-agents/teampilot-agent-claude/test/claude_provider_source_key_test.dart`

**Interfaces:**
- Consumes: `apiModelCatalogSourceKey` (Task 1).
- Produces: `ClaudeProviderCapability.modelCatalogSourceKey` — API-key rows → `api:<uri>`, every other row → `providerId`.

- [ ] **Step 1: Write the failing test**

Create `client/packages/teampilot-agents/teampilot-agent-claude/test/claude_provider_source_key_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_claude/teampilot_agent_claude.dart';
import 'package:teampilot_common/agent_id.dart';

void main() {
  const capability = ClaudeProviderCapability();

  test('API-key rows key by the normalized base URL', () {
    const provider = AppProviderConfig(
      id: 'p1',
      cli: AgentId('claude'),
      name: 'P1',
      baseUrl: 'https://x.com/v1',
      apiKey: 'k',
    );
    expect(
      capability.modelCatalogSourceKey(provider: provider, providerId: 'p1'),
      'api:https://x.com/v1/models',
    );
  });

  test('official rows stay per provider because the token is account-bound', () {
    const provider = AppProviderConfig(
      id: 'claude-official',
      cli: AgentId('claude'),
      name: 'Claude',
      isOfficial: true,
      category: AppProviderCategory.official,
    );
    expect(
      capability.modelCatalogSourceKey(
        provider: provider,
        providerId: 'claude-official',
      ),
      'claude-official',
    );
  });
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `cd client && dart run tool/run_tests.dart packages/teampilot-agents/teampilot-agent-claude/test/claude_provider_source_key_test.dart`

Expected: FAIL — the first test returns `p1`.

- [ ] **Step 3: Add the override**

In `client/packages/teampilot-agents/teampilot-agent-claude/lib/src/provider/claude_provider.dart`,
inside `ClaudeProviderCapability` (after `defaultOfficialProviderId`):

```dart
  @override
  String modelCatalogSourceKey({
    required AppProviderConfig? provider,
    required String providerId,
  }) {
    if (provider == null || provider.apiKey.trim().isEmpty) {
      return providerId.trim();
    }
    return apiModelCatalogSourceKey(
      provider.baseUrl,
      ApiModelCatalogProtocol.anthropic,
    );
  }
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `cd client && dart run tool/run_tests.dart packages/teampilot-agents/teampilot-agent-claude/test/claude_provider_source_key_test.dart packages/teampilot-agents/teampilot-agent-claude/test/claude_model_catalog_test.dart`

Expected: PASS.

- [ ] **Step 5: Analyze and commit**

Run: `cd client && flutter analyze packages/teampilot-agents/teampilot-agent-claude/lib/src/provider/claude_provider.dart`

```bash
git add client/packages/teampilot-agents/teampilot-agent-claude/lib/src/provider/claude_provider.dart \
  client/packages/teampilot-agents/teampilot-agent-claude/test/claude_provider_source_key_test.dart
git commit -m "feat(claude): share one catalog per API endpoint"
```

---

### Task 7: Cascade source key and source-keyed loading

**Files:**
- Modify: `client/lib/widgets/compose/compose_model_preset_chip.dart`
- Test: `client/test/widgets/compose/compose_cascade_builder_test.dart`

**Interfaces:**
- Consumes: `ProviderCapability.modelCatalogSourceKey` (Tasks 1–6).
- Produces:
  - `ComposeCascadeProvider.sourceKey` (`String?`) and `catalogSourceKey` getter
  - `CascadeCatalogListenable.isLoadingSource(AgentId cli, String sourceKey)` / `trackLoadingSource(AgentId cli, String sourceKey, Future<void> future)`
  - `resolveComposeCascadeCliGroups` fills `sourceKey` and keys `catalogLoading` by it

- [ ] **Step 1: Write the failing tests**

In `client/test/widgets/compose/compose_cascade_builder_test.dart`, add a fake
capability at the bottom of the file (next to the existing fakes):

```dart
final class _SharedSourceCapability extends _LoadingCatalogCapability {
  @override
  String modelCatalogSourceKey({
    required AppProviderConfig? provider,
    required String providerId,
  }) => 'shared-source';
}
```

(`_LoadingCatalogCapability` is a `final class` in the same library, so extending
it here is allowed; it has no const constructor, so construct the subclass
without `const`.)

Then add to the `resolveComposeCascadeCliGroups` group:

```dart
    test('providers that share a source share catalogLoading', () async {
      final catalog = TestAgentCatalog()
        ..registerCapabilities(const AgentId('claude'), [
          _SharedSourceCapability(),
        ]);
      final tracker = CascadeCatalogListenable(registry: catalog);
      final gate = Completer<void>();
      unawaited(
        tracker.trackLoadingSource(
          const AgentId('claude'),
          'shared-source',
          gate.future,
        ),
      );
      List<ComposeCascadeProvider> resolve() => resolveComposeCascadeCliGroups(
        registry: catalog,
        providersByCli: {
          const AgentId('claude'): [
            const AppProviderConfig(
              id: 'a',
              cli: AgentId('claude'),
              name: 'A',
            ),
            const AppProviderConfig(
              id: 'b',
              cli: AgentId('claude'),
              name: 'B',
            ),
          ],
        },
        cliItems: [const AgentId('claude')],
        catalogLoads: tracker,
      ).single.providers;

      final before = resolve();
      expect(before.map((p) => p.catalogSourceKey), ['shared-source', 'shared-source']);
      expect(before.every((p) => p.catalogLoading), isTrue);

      gate.complete();
      await pumpEventQueue();
      expect(resolve().every((p) => p.catalogLoading), isFalse);
    });
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `cd client && dart run tool/run_tests.dart test/widgets/compose/compose_cascade_builder_test.dart`

Expected: FAIL to compile — `trackLoadingSource`, `catalogSourceKey`, `catalogLoading` by source are missing.

- [ ] **Step 3: Add the source key to the provider row**

In `client/lib/widgets/compose/compose_model_preset_chip.dart`, in
`ComposeCascadeProvider`:

```dart
  /// Identity of the catalog this row reads; rows sharing it refresh together.
  /// Defaults to [id] when the capability does not declare one.
  final String? sourceKey;

  String get catalogSourceKey => sourceKey ?? id;
```

and add `this.sourceKey,` to the constructor parameter list.

- [ ] **Step 4: Add the source-keyed tracker methods**

In `CascadeCatalogListenable`, replace the two existing methods with wrappers
plus source variants:

```dart
  bool isLoading(AgentId cli, String providerId) =>
      isLoadingSource(cli, providerId);

  bool isLoadingSource(AgentId cli, String sourceKey) =>
      _loading.containsKey(_loadKey(cli, sourceKey));

  Future<void> trackLoading(
    AgentId cli,
    String providerId,
    Future<void> future,
  ) => trackLoadingSource(cli, providerId, future);

  Future<void> trackLoadingSource(
    AgentId cli,
    String sourceKey,
    Future<void> future,
  ) async {
    final key = _loadKey(cli, sourceKey);
    final depth = _loading[key] ?? 0;
    _loading[key] = depth + 1;
    if (depth == 0) _notify();
    try {
      await future;
    } finally {
      final remaining = (_loading[key] ?? 1) - 1;
      if (remaining > 0) {
        _loading[key] = remaining;
      } else {
        _loading.remove(key);
        _notify();
      }
    }
  }
```

- [ ] **Step 5: Fill the source key in `resolveComposeCascadeCliGroups`**

Inside the `for (final p in providers)` loop, before constructing
`ComposeCascadeProvider`:

```dart
      final sourceKey = capability.modelCatalogSourceKey(
        provider: p,
        providerId: p.id,
      );
```

Then add `sourceKey: sourceKey,` to the constructor call and change
`catalogLoading` to:

```dart
          catalogLoading:
              (catalogLoads?.isLoadingSource(cli, sourceKey) ?? false) ||
              (capability is ModelCatalogLoadingCapability
                  ? (capability as ModelCatalogLoadingCapability)
                        .isModelCatalogLoading(p.id)
                  : false),
```

- [ ] **Step 6: Run the test to verify it passes**

Run: `cd client && dart run tool/run_tests.dart test/widgets/compose/compose_cascade_builder_test.dart test/widgets/compose/compose_cascade_live_refresh_test.dart`

Expected: PASS, including every pre-existing test in both files.

- [ ] **Step 7: Analyze and commit**

Run: `cd client && flutter analyze lib/widgets/compose/compose_model_preset_chip.dart`

```bash
git add client/lib/widgets/compose/compose_model_preset_chip.dart \
  client/test/widgets/compose/compose_cascade_builder_test.dart
git commit -m "feat(compose): carry a model catalog source key on each provider row"
```

---

### Task 8: Refresh row uses the source key

**Files:**
- Modify: `client/lib/widgets/compose/compose_model_preset_chip.dart`
- Test: `client/test/widgets/compose/compose_cascade_builder_test.dart`

**Interfaces:**
- Consumes: `ComposeCascadeProvider.catalogSourceKey`, `isLoadingSource`, `trackLoadingSource` (Task 7).
- Produces: refresh rows on one source show loading together and track their future by source.

- [ ] **Step 1: Write the failing test**

In the `buildComposeModelCascadeMenuSpecs` group, after
`refresh row appears and reflects loading`, add:

```dart
    test('rows sharing a source show loading together', () async {
      final catalog = TestAgentCatalog();
      final tracker = CascadeCatalogListenable(registry: catalog);
      final gate = Completer<void>();
      ComposeCascadeProvider providerWith(String id) => ComposeCascadeProvider(
        id: id,
        name: id.toUpperCase(),
        supportsCustomModelEntry: false,
        models: const ['m1'],
        config: provider(id),
        effortByModel: const {'m1': []},
        refreshable: true,
        sourceKey: 'api:x',
      );
      List<TpActionMenuSpec> specsFor() => buildComposeModelCascadeMenuSpecs(
        presets: const [],
        selectedPresetId: null,
        emptyHintLabel: 'x',
        emptyProvidersLabel: 'y',
        presetsLabel: 'Presets',
        defaultEffortLabel: 'Default',
        customModelIdLabel: 'Custom',
        noModelsLabel: 'No models',
        refreshModelsLabel: 'Refresh models',
        savePresetLabel: 'Save',
        managePresetsLabel: 'Manage',
        cliGroups: [
          ComposeCascadeCliGroup(
            cli: const AgentId('claude'),
            providers: [providerWith('a'), providerWith('b')],
          ),
        ],
        groupByCli: false,
        catalogLoads: tracker,
        onRefreshModels: (cli, providerId, config) => gate.future,
      );
      TpActionMenuSpec refreshRow(List<TpActionMenuSpec> specs, String label) =>
          specs
              .firstWhere((s) => s.label == label)
              .children!
              .firstWhere((s) => s.value is CascadeModelRefreshRequest);

      expect(refreshRow(specsFor(), 'A').enabled, isTrue);
      expect(refreshRow(specsFor(), 'B').enabled, isTrue);

      refreshRow(specsFor(), 'A').onAction!();

      expect(refreshRow(specsFor(), 'A').enabled, isFalse);
      expect(refreshRow(specsFor(), 'A').label, 'Loading models…');
      expect(
        refreshRow(specsFor(), 'B').enabled,
        isFalse,
        reason: 'the sibling row reads the same source',
      );
      expect(refreshRow(specsFor(), 'B').label, 'Loading models…');

      gate.complete();
      await pumpEventQueue();
      expect(refreshRow(specsFor(), 'B').label, 'Refresh models');
    });
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `cd client && dart run tool/run_tests.dart test/widgets/compose/compose_cascade_builder_test.dart`

Expected: FAIL — row B stays enabled because the row still tracks by provider id.

- [ ] **Step 3: Key the refresh row and onOpen by source**

In `providerChildren`, change the loading computation:

```dart
      final loading =
          p.catalogLoading ||
          (catalogLoads?.isLoadingSource(group.cli, p.catalogSourceKey) ??
              false);
```

and the `onAction` tracking:

```dart
            if (future != null) {
              catalogLoads?.trackLoadingSource(
                group.cli,
                p.catalogSourceKey,
                future,
              );
            }
```

In `providerSpec`'s `onOpen`, change the tracking the same way:

```dart
      onOpen: () {
        if (!p.refreshable) return;
        final future = onModelsOpened?.call(group.cli, p.id, p.config);
        if (future != null) {
          catalogLoads?.trackLoadingSource(
            group.cli,
            p.catalogSourceKey,
            future,
          );
        }
      },
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `cd client && dart run tool/run_tests.dart test/widgets/compose/compose_cascade_builder_test.dart test/widgets/compose/compose_cascade_live_refresh_test.dart test/widgets/cli_launch_config/launch_four_tuple_picker_test.dart test/pages/chat/session_chat_view_acp_test.dart`

Expected: PASS.

- [ ] **Step 5: Analyze and commit**

Run: `cd client && flutter analyze lib/widgets/compose/compose_model_preset_chip.dart`

```bash
git add client/lib/widgets/compose/compose_model_preset_chip.dart \
  client/test/widgets/compose/compose_cascade_builder_test.dart
git commit -m "feat(compose): refresh and spin every row on the same catalog source"
```

---

### Task 9: Final verification

**Files:** none (verification only).

- [ ] **Step 1: Analyze every touched file**

Run:

```bash
cd client && flutter analyze \
  packages/teampilot-agent-api/lib/src/models/api_model_catalog_endpoint.dart \
  packages/teampilot-agent-api/lib/src/models/agent_model_catalog.dart \
  packages/teampilot-agent-api/lib/src/capabilities/provider_capability.dart \
  lib/services/provider/api_model_catalog_service.dart \
  lib/widgets/compose/compose_model_preset_chip.dart \
  packages/teampilot-agents/teampilot-agent-claude/lib/src/provider/claude_provider.dart \
  packages/teampilot-agents/teampilot-agent-claude/lib/src/provider/claude_provider_host.dart \
  packages/teampilot-agents/teampilot-agent-codex/lib/src/provider/codex_models_service.dart \
  packages/teampilot-agents/teampilot-agent-codex/lib/src/provider/codex_provider.dart \
  packages/teampilot-agents/teampilot-agent-codex/lib/src/provider/codex_catalog_source.dart \
  packages/teampilot-agents/teampilot-agent-antigravity/lib/src/provider/antigravity_models_service.dart \
  packages/teampilot-agents/teampilot-agent-antigravity/lib/src/provider/antigravity_provider.dart \
  packages/teampilot-agents/teampilot-agent-opencode/lib/src/provider/opencode_provider.dart
```

Expected: only the three pre-existing `annotate_overrides` infos in `api_model_catalog_service.dart`.

- [ ] **Step 2: Run the targeted suites**

Run:

```bash
cd client && dart run tool/run_tests.dart \
  packages/teampilot-agent-api/test/api_model_catalog_endpoint_test.dart \
  test/services/provider/api_model_catalog_service_test.dart \
  packages/teampilot-agents/teampilot-agent-codex/test/codex_models_service_test.dart \
  packages/teampilot-agents/teampilot-agent-codex/test/codex_provider_source_key_test.dart \
  packages/teampilot-agents/teampilot-agent-codex/test/codex_model_catalog_test.dart \
  packages/teampilot-agents/teampilot-agent-antigravity/test/antigravity_models_service_test.dart \
  packages/teampilot-agents/teampilot-agent-antigravity/test/antigravity_provider_source_key_test.dart \
  packages/teampilot-agents/teampilot-agent-claude/test/claude_provider_source_key_test.dart \
  packages/teampilot-agents/teampilot-agent-opencode/test/opencode_provider_source_key_test.dart \
  test/widgets/compose/compose_cascade_builder_test.dart \
  test/widgets/compose/compose_cascade_live_refresh_test.dart \
  test/widgets/cli_launch_config/launch_four_tuple_picker_test.dart \
  test/pages/chat/session_chat_view_acp_test.dart
```

Expected: all pass.

- [ ] **Step 3: Run the full suite once**

Run in the background: `cd client && dart run tool/run_tests.dart`

Expected: all pass (2 skipped is normal). Do not run it again afterwards.

- [ ] **Step 4: Record the result**

Append the full-suite result to the SDD ledger for this plan. No commit is needed for verification.
