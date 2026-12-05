# Model Selector Cache-First Loading and Refresh Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make the compose model cascade show cached models immediately, refresh in the background, show loading only when no cache exists, and add a per-provider "refresh models" row that keeps the menu open and spins a chip.

**Architecture:** Model services adopt stale-while-revalidate: seed memory from disk before the network call, keep the stale entry on failure. The cascade menu tracks in-flight refreshes in the existing `CascadeCatalogListenable` (no new capability), renders a loading row only when the model list is empty, and renders a bottom refresh row whose label/chip reflect loading regardless of the list. `shared_ui` gains a `closeOnTap` flag so the refresh row does not dismiss the menu.

**Tech Stack:** Flutter/Dart, Bloc, shared_ui `TpActionMenu`, slang l10n.

**Spec:** `docs/superpowers/specs/2026-12-04-model-selector-cache-and-loading-design.md`

## Global Constraints

- Never invoke `flutter test` directly. Run `cd client && dart run tool/run_tests.dart <paths>`.
- Inner loop is `cd client && flutter analyze`; verify with the test files named in each task.
- l10n is slang-based: edit `client/lib/i18n/<feature>_<locale>.i18n.json`, then run `cd client && dart run tool/generate_l10n.dart` (never build_runner). Keep en/zh keys in parity.
- No `print`; diagnostics use `AppLogger`.
- Do not commit `client/google_fonts/`.
- Follow `docs/CODE_QUALITY.md` layering and file-size guidance.

---

### Task 1: Cache-first in the shared API model catalog

**Files:**
- Modify: `client/lib/services/provider/api_model_catalog_service.dart:121-151`
- Test: `client/test/services/provider/api_model_catalog_service_test.dart`

**Interfaces:**
- Consumes: existing `ApiModelCatalogService`, `ApiModelCatalogCacheEntry`.
- Produces: `_load` seeds `_memory` from disk before fetching; no public signature change.

- [ ] **Step 1: Write the failing test**

Add `import 'dart:async';` at the top of `client/test/services/provider/api_model_catalog_service_test.dart`, then append this test before the closing `}` of `main()`:

```dart
  test('stale disk cache is visible before the live refresh completes', () async {
    final fs = InMemoryFilesystem();
    final gate = Completer<http.Response>();
    final service = ApiModelCatalogService(
      storage: fakeHomeStorage(),
      protocol: ApiModelCatalogProtocol.openAi,
      fs: fs,
      basePath: '/data/tp',
      cacheDirectory: 'codex_models',
      httpClient: MockClient((_) => gate.future),
      cacheTtl: const Duration(minutes: 1),
    );
    await service.writeCacheForTest(
      providerId: 'openai-test',
      entry: ApiModelCatalogCacheEntry(
        fetchedAtMs: DateTime.now()
            .subtract(const Duration(hours: 1))
            .millisecondsSinceEpoch,
        modelIds: const ['cached-model'],
      ),
    );

    final refresh = service.ensureLoaded(
      providerId: 'openai-test',
      provider: const AppProviderConfig(
        id: 'openai-test',
        cli: AgentId('codex'),
        name: 'OpenAI',
        apiKey: 'secret',
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(service.modelIdsFor(providerId: 'openai-test'), ['cached-model']);

    gate.complete(http.Response('{"data":[{"id":"live-model"}]}', 200));
    await refresh;
    expect(service.modelIdsFor(providerId: 'openai-test'), ['live-model']);
  });
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `cd client && dart run tool/run_tests.dart test/services/provider/api_model_catalog_service_test.dart`
Expected: FAIL — `modelIdsFor` is empty while the gate is open.

- [ ] **Step 3: Rewrite `_load`**

Replace the body of `_load` (`api_model_catalog_service.dart:121-151`) with:

```dart
  Future<void> _load(
    String providerId, {
    required AppProviderConfig provider,
    required bool forceRefresh,
    String accessToken = '',
  }) async {
    final roots = await _resolveStorage();
    var entry = _memory[providerId];
    if (entry == null) {
      entry = await _readDiskCache(roots, providerId);
      if (entry != null) {
        _memory[providerId] = entry;
        _catalogUpdates.bump();
      }
    }
    if (!forceRefresh && _isFresh(entry)) return;

    final fetched = await _fetchLive(provider, accessToken: accessToken);
    if (fetched != null) {
      _memory[providerId] = fetched;
      try {
        await _writeDiskCache(roots, providerId, fetched);
      } on Object {
        // Keep a successful live response in memory when disk is unavailable.
      }
      _catalogUpdates.bump();
    }
  }
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `cd client && dart run tool/run_tests.dart test/services/provider/api_model_catalog_service_test.dart`
Expected: PASS (all tests in the file).

- [ ] **Step 5: Commit**

```bash
git add client/lib/services/provider/api_model_catalog_service.dart client/test/services/provider/api_model_catalog_service_test.dart
git commit -m "feat(provider): show cached API models before refreshing"
```

---

### Task 2: Cache-first in the CLI model services

**Files:**
- Modify: `client/packages/teampilot-agents/teampilot-agent-codex/lib/src/provider/codex_models_service.dart:130-155`
- Modify: `client/packages/teampilot-agents/teampilot-agent-codebuddy/lib/src/provider/codebuddy_models_service.dart:302-332`
- Modify: `client/packages/teampilot-agents/teampilot-agent-cursor/lib/src/provider/cursor_agent_models_service.dart:150-180`
- Modify: `client/packages/teampilot-agents/teampilot-agent-qoder/lib/src/provider/qoder_models_service.dart:249-279`
- Modify: `client/packages/teampilot-agents/teampilot-agent-antigravity/lib/src/provider/antigravity_models_service.dart:116-141`
- Modify: `client/packages/teampilot-agents/teampilot-agent-opencode/lib/src/provider/opencode_models_service.dart:126-155`
- Test: `client/packages/teampilot-agents/teampilot-agent-codebuddy/test/codebuddy_models_service_test.dart`

**Interfaces:**
- Consumes: existing service `_readDiskCache` / `_isFresh` / `_writeDiskCache`.
- Produces: each `_load` seeds `_memory` from a stale disk entry before fetching and keeps it on failure.

- [ ] **Step 1: Write the failing test**

Add `import 'dart:async';` to `codebuddy_models_service_test.dart`, then append this test before the closing `}` of `main()`:

```dart
  test('stale disk cache is visible while the live probe runs', () async {
    await writeProviderToken('work', 'tok-1');
    final first = CodebuddyModelsService(
      fs: fs,
      basePath: '/app',
      machineHome: '/home/me',
      opener:
          ({
            required executable,
            required configDir,
            required environment,
            required timeout,
          }) async => const CodebuddyModelsSnapshot(
            modelIds: ['cached-model'],
            defaultModelId: 'cached-model',
          ),
    );
    await first.ensureLoaded(providerId: 'work');

    final gate = Completer<CodebuddyModelsSnapshot>();
    final second = CodebuddyModelsService(
      fs: fs,
      basePath: '/app',
      machineHome: '/home/me',
      cacheTtl: Duration.zero,
      opener:
          ({
            required executable,
            required configDir,
            required environment,
            required timeout,
          }) => gate.future,
    );
    final refresh = second.ensureLoaded(providerId: 'work');
    await Future<void>.delayed(Duration.zero);
    expect(second.modelIdsFor(providerId: 'work'), ['cached-model']);

    gate.complete(
      const CodebuddyModelsSnapshot(
        modelIds: ['live-model'],
        defaultModelId: 'live-model',
      ),
    );
    await refresh;
    expect(second.modelIdsFor(providerId: 'work'), ['live-model']);
  });
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `cd client && dart run tool/run_tests.dart packages/teampilot-agents/teampilot-agent-codebuddy/test/codebuddy_models_service_test.dart`
Expected: FAIL — `modelIdsFor` is empty while the gate is open.

- [ ] **Step 3: Rewrite each map-backed `_load`**

For **codex** (`codex_models_service.dart`), replace the `_load` body with:

```dart
    final roots = await _resolveStorage();
    var entry = _memory[cacheKey];
    if (entry == null) {
      entry = await _readDiskCache(roots, cacheKey);
      if (entry != null) {
        _memory[cacheKey] = entry;
        _catalogUpdates.bump();
      }
    }
    if (!forceRefresh && _isFresh(entry)) return;

    final fetched = await _fetchLive(executable: executable);
    if (fetched != null) {
      _memory[cacheKey] = fetched;
      await _writeDiskCache(roots, cacheKey, fetched);
      _catalogUpdates.bump();
    }
```

For **codebuddy** (`codebuddy_models_service.dart`):

```dart
    final roots = await _resolveStorage();
    var entry = _memory[cacheKey];
    if (entry == null) {
      entry = await _readDiskCache(roots, cacheKey);
      if (entry != null) {
        _memory[cacheKey] = entry;
        _catalogUpdates.bump();
      }
    }
    if (!forceRefresh && _isFresh(entry)) return;

    final fetched = await _fetchLive(
      roots,
      providerId: providerId,
      executable: executable,
    );
    if (fetched != null) {
      _memory[cacheKey] = fetched;
      await _writeDiskCache(roots, cacheKey, fetched);
      _catalogUpdates.bump();
    }
```

For **cursor** (`cursor_agent_models_service.dart`):

```dart
    final roots = await _resolveStorage();
    var entry = _memory[cacheKey];
    if (entry == null) {
      entry = await _readDiskCache(roots, cacheKey);
      if (entry != null) {
        _memory[cacheKey] = entry;
        _catalogUpdates.bump();
      }
    }
    if (!forceRefresh && _isFresh(entry)) return;

    final fetched = await _fetchLive(
      roots: roots,
      providerId: providerId,
      executable: executable,
    );
    if (fetched != null) {
      _memory[cacheKey] = fetched;
      await _writeDiskCache(roots, cacheKey, fetched);
      _catalogUpdates.bump();
    }
```

For **qoder** (`qoder_models_service.dart`):

```dart
    final roots = await _resolveStorage();
    var entry = _memory[cacheKey];
    if (entry == null) {
      entry = await _readDiskCache(roots, cacheKey);
      if (entry != null) {
        _memory[cacheKey] = entry;
        _catalogUpdates.bump();
      }
    }
    if (!forceRefresh && _isFresh(entry)) return;

    final fetched = await _fetchLive(
      roots,
      providerId: providerId,
      executable: executable,
    );
    if (fetched != null) {
      _memory[cacheKey] = fetched;
      await _writeDiskCache(roots, cacheKey, fetched);
      _catalogUpdates.bump();
    }
```

For **antigravity** (`antigravity_models_service.dart`):

```dart
    final roots = await _resolveStorage();
    var entry = _memory[cacheKey];
    if (entry == null) {
      entry = await _readDiskCache(roots, cacheKey);
      if (entry != null) {
        _memory[cacheKey] = entry;
        _catalogUpdates.bump();
      }
    }
    if (!forceRefresh && _isFresh(entry)) return;

    final fetched = await _fetchLive(executable: executable);
    if (fetched != null) {
      _memory[cacheKey] = fetched;
      await _writeDiskCache(roots, cacheKey, fetched);
      _catalogUpdates.bump();
    }
```

For **opencode** (`opencode_models_service.dart`, single entry):

```dart
    final roots = await _resolveStorage();
    var entry = _memory;
    if (entry == null) {
      entry = await _readDiskCache(roots);
      if (entry != null) {
        _memory = entry;
        _catalogUpdates.bump();
      }
    }
    if (!forceRefresh && _isFresh(entry)) return;

    final fetched = await _fetchLive();
    if (fetched != null) {
      _memory = fetched;
      try {
        await _writeDiskCache(roots, fetched);
      } on Object {
        // Ignored: memory is already populated.
      }
      _catalogUpdates.bump();
    }
```

- [ ] **Step 4: Run the service tests**

Run: `cd client && dart run tool/run_tests.dart packages/teampilot-agents/teampilot-agent-codebuddy/test/codebuddy_models_service_test.dart packages/teampilot-agents/teampilot-agent-qoder/test/qoder_models_service_test.dart packages/teampilot-agents/teampilot-agent-antigravity/test/antigravity_models_service_test.dart`
Expected: PASS.

- [ ] **Step 5: Analyze the touched packages**

Run: `cd client && flutter analyze`
Expected: no new issues.

- [ ] **Step 6: Commit**

```bash
git add client/packages/teampilot-agents
git commit -m "feat(agents): show cached models before refreshing catalogs"
```

---

### Task 3: `closeOnTap` in shared_ui action menu

**Files:**
- Modify: `client/packages/shared_ui/lib/src/components/action_menu/tp_action_menu.dart:712-834` (spec) and `:1275-1319` (item tap)
- Test: `client/packages/shared_ui/test/components/action_menu/tp_action_menu_test.dart`

**Interfaces:**
- Produces: `TpActionMenuSpec.item(..., bool closeOnTap = true)`; `_specToMenuItem` closes the menu only when `spec.closeOnTap`.

- [ ] **Step 1: Write the failing test**

Append inside the `group('submenu', ...)` block in `tp_action_menu_test.dart`:

```dart
    testWidgets('closeOnTap: false keeps the menu open after a leaf tap', (
      tester,
    ) async {
      final picked = <Object?>[];
      await pumpHost(
        tester,
        [
          TpActionMenuSpec.submenu(
            value: 'branch',
            label: 'Branch',
            icon: Icons.folder,
            children: [
              TpActionMenuSpec.item(
                value: 'keep',
                label: 'Keep open',
                icon: Icons.refresh,
                closeOnTap: false,
              ),
            ],
          ),
        ],
        onSelected: picked.add,
      );
      await tester.tap(find.text('Branch'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Keep open'));
      await tester.pumpAndSettle();
      expect(picked, ['keep']);
      expect(find.text('Keep open'), findsOneWidget);
    });
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `cd client && dart run tool/run_tests.dart packages/shared_ui/test/components/action_menu/tp_action_menu_test.dart`
Expected: FAIL — `closeOnTap` is not a parameter.

- [ ] **Step 3: Add the flag**

In `TpActionMenuSpec`:

- Add `final bool closeOnTap;` near the other fields.
- In `TpActionMenuSpec.divider()`, initialize `closeOnTap = true`.
- In `TpActionMenuSpec.item({...})`, add `this.closeOnTap = true`.
- In `TpActionMenuSpec.submenu({...})` and `TpActionMenuSpec.scroll({...})`, initialize `closeOnTap = true`.

In `_specToMenuItem`, replace the `onTap` body with:

```dart
  VoidCallback? onTap;
  if (spec.enabled) {
    onTap = () {
      spec.onAction?.call();
      onChosen?.call(spec.value);
      onSelect?.call(spec.value);
      if (spec.closeOnTap) menuController?.close();
    };
  }
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `cd client && dart run tool/run_tests.dart packages/shared_ui/test/components/action_menu/tp_action_menu_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add client/packages/shared_ui/lib/src/components/action_menu/tp_action_menu.dart client/packages/shared_ui/test/components/action_menu/tp_action_menu_test.dart
git commit -m "feat(shared_ui): allow action menu items to keep the menu open"
```

---

### Task 4: In-flight refresh tracking in the cascade menu

**Files:**
- Modify: `client/lib/widgets/compose/compose_model_preset_chip.dart:109-192` (provider/listenable), `:200-270` (resolve), `:312-338` (refresh helper)
- Test: `client/test/widgets/compose/compose_cascade_builder_test.dart`

**Interfaces:**
- Produces:
  - `CascadeCatalogListenable.isLoading(AgentId cli, String providerId) -> bool`
  - `CascadeCatalogListenable.trackLoading(AgentId cli, String providerId, Future<void> future) -> Future<void>`
  - `resolveComposeCascadeCliGroups(..., CascadeCatalogListenable? catalogLoads)`
  - `ComposeCascadeProvider.refreshable`
  - `refreshComposeCascadeCatalog(..., bool forceRefresh = false)`

- [ ] **Step 1: Write the failing test**

Add `import 'dart:async';` to `compose_cascade_builder_test.dart`, then add this test inside `group('resolveComposeCascadeCliGroups', ...)`:

```dart
    test('catalogLoads tracks an in-flight provider refresh', () async {
      final catalog = TestAgentCatalog()
        ..registerCapabilities(const AgentId('doubao'), [
          _LoadingCatalogCapability(),
        ]);
      final tracker = CascadeCatalogListenable(registry: catalog);
      final gate = Completer<void>();
      unawaited(
        tracker.trackLoading(const AgentId('doubao'), 'doubao', gate.future),
      );
      ComposeCascadeProvider resolve() => resolveComposeCascadeCliGroups(
        registry: catalog,
        providersByCli: {
          const AgentId('doubao'): [
            const AppProviderConfig(
              id: 'doubao',
              cli: AgentId('doubao'),
              name: 'Doubao',
            ),
          ],
        },
        cliItems: [const AgentId('doubao')],
        catalogLoads: tracker,
      ).single.providers.single;

      expect(resolve().catalogLoading, isTrue);
      expect(resolve().refreshable, isTrue);

      gate.complete();
      await Future<void>.delayed(Duration.zero);
      expect(resolve().catalogLoading, isFalse);
    });
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `cd client && dart run tool/run_tests.dart test/widgets/compose/compose_cascade_builder_test.dart`
Expected: FAIL — `catalogLoads` / `refreshable` / `trackLoading` are undefined.

- [ ] **Step 3: Implement the tracker and resolve wiring**

In `CascadeCatalogListenable`, add:

```dart
  final Set<String> _loading = {};

  bool isLoading(AgentId cli, String providerId) =>
      _loading.contains(_loadKey(cli, providerId));

  Future<void> trackLoading(
    AgentId cli,
    String providerId,
    Future<void> future,
  ) async {
    final key = _loadKey(cli, providerId);
    if (_loading.add(key)) notifyListeners();
    try {
      await future;
    } finally {
      if (_loading.remove(key)) notifyListeners();
    }
  }

  static String _loadKey(AgentId cli, String providerId) =>
      '${cli.value}\u0000${providerId.trim()}';
```

In `ComposeCascadeProvider`, add `final bool refreshable;` and `this.refreshable = false` in the constructor.

In `resolveComposeCascadeCliGroups`, add the parameter:

```dart
  CascadeCatalogListenable? catalogLoads,
```

and in the `ComposeCascadeProvider(...)` construction set:

```dart
          refreshable: capability is RefreshableProviderModelCapability,
          catalogLoading:
              (catalogLoads?.isLoading(cli, p.id) ?? false) ||
              (capability is ModelCatalogLoadingCapability
                  ? (capability as ModelCatalogLoadingCapability)
                        .isModelCatalogLoading(p.id)
                  : false),
```

In `refreshComposeCascadeCatalog`, add `bool forceRefresh = false` and pass it through:

```dart
    await capability.refreshModelCatalog(
      providerId: providerId,
      provider: provider,
      executable: prefs?.resolveExecutable(cli),
      forceRefresh: forceRefresh,
    );
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `cd client && dart run tool/run_tests.dart test/widgets/compose/compose_cascade_builder_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add client/lib/widgets/compose/compose_model_preset_chip.dart client/test/widgets/compose/compose_cascade_builder_test.dart
git commit -m "feat(compose): track in-flight model catalog refreshes"
```

---

### Task 5: Refresh row and spinner chip

**Files:**
- Modify: `client/lib/widgets/compose/compose_model_preset_chip.dart:61-79` (sentinel), `:517-825` (menu builder), end of file (chip widget)
- Modify: `client/lib/i18n/compose_en.i18n.json`, `client/lib/i18n/compose_zh.i18n.json`
- Test: `client/test/widgets/compose/compose_cascade_builder_test.dart`

**Interfaces:**
- Consumes: `CascadeCatalogListenable`, `ComposeCascadeProvider.refreshable`.
- Produces:
  - `CascadeModelRefreshRequest`
  - `ComposeCascadeRefreshChip`
  - `buildComposeModelCascadeMenuSpecs(..., String refreshModelsLabel, CascadeCatalogListenable? catalogLoads, Future<void> Function(AgentId, String, AppProviderConfig)? onRefreshModels)`
  - `onModelsOpened` now returns `Future<void>`.

- [ ] **Step 1: Write the failing test**

Add inside `group('buildComposeModelCascadeMenuSpecs', ...)` in `compose_cascade_builder_test.dart`:

```dart
    test('refresh row appears and reflects loading', () async {
      final catalog = TestAgentCatalog();
      final tracker = CascadeCatalogListenable(registry: catalog);
      ComposeCascadeProvider providerWith({required bool refreshable}) =>
          ComposeCascadeProvider(
            id: 'p1',
            name: 'P',
            supportsCustomModelEntry: false,
            models: const ['m1'],
            config: provider('p1'),
            effortByModel: const {'m1': []},
            refreshable: refreshable,
          );
      List<TpActionMenuSpec> specsFor(ComposeCascadeProvider p) =>
          buildComposeModelCascadeMenuSpecs(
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
                providers: [p],
              ),
            ],
            groupByCli: false,
            catalogLoads: tracker,
          );

      final staticRow = specsFor(providerWith(refreshable: false))
          .firstWhere((s) => s.label == 'P')
          .children!;
      expect(
        staticRow.any((s) => s.value is CascadeModelRefreshRequest),
        isFalse,
      );

      final gate = Completer<void>();
      unawaited(
        tracker.trackLoading(const AgentId('claude'), 'p1', gate.future),
      );
      final loadingRow = specsFor(providerWith(refreshable: true))
          .firstWhere((s) => s.label == 'P')
          .children!
          .firstWhere((s) => s.value is CascadeModelRefreshRequest);
      expect(loadingRow.label, 'Loading models…');
      expect(loadingRow.closeOnTap, isFalse);
      expect(loadingRow.enabled, isFalse);
      expect(loadingRow.trailing, isA<ComposeCascadeRefreshChip>());

      gate.complete();
      await Future<void>.delayed(Duration.zero);
      final idleRow = specsFor(providerWith(refreshable: true))
          .firstWhere((s) => s.label == 'P')
          .children!
          .firstWhere((s) => s.value is CascadeModelRefreshRequest);
      expect(idleRow.label, 'Refresh models');
      expect(idleRow.enabled, isTrue);
    });
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `cd client && dart run tool/run_tests.dart test/widgets/compose/compose_cascade_builder_test.dart`
Expected: FAIL — `refreshModelsLabel` / `catalogLoads` / `refreshable` are undefined.

- [ ] **Step 3: Add the sentinel and chip**

Add near the other `CascadeSelection` subclasses:

```dart
/// Asks the menu to force-refresh one provider's model catalog in place.
final class CascadeModelRefreshRequest extends CascadeSelection {
  const CascadeModelRefreshRequest({
    required super.cli,
    required super.providerId,
  });
}
```

Add at the end of `compose_model_preset_chip.dart`:

```dart
/// Trailing status chip for the "refresh models" row.
class ComposeCascadeRefreshChip extends StatelessWidget {
  const ComposeCascadeRefreshChip({super.key, required this.loading});

  final bool loading;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      width: 24,
      height: 18,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(9),
      ),
      child: loading
          ? const SizedBox(
              width: 12,
              height: 12,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(Icons.refresh, size: 13, color: cs.onSurfaceVariant),
    );
  }
}
```

- [ ] **Step 4: Wire the menu builder**

Change the `buildComposeModelCascadeMenuSpecs` signature:

```dart
  String refreshModelsLabel = 'Refresh models',
  CascadeCatalogListenable? catalogLoads,
  Future<void> Function(
    AgentId cli,
    String providerId,
    AppProviderConfig config,
  )?
  onModelsOpened,
  Future<void> Function(
    AgentId cli,
    String providerId,
    AppProviderConfig config,
  )?
  onRefreshModels,
```

In `providerSpec`, replace `onOpen` with:

```dart
      onOpen: () {
        final future = onModelsOpened?.call(group.cli, p.id, p.config);
        if (future != null) catalogLoads?.trackLoading(group.cli, p.id, future);
      },
```

At the end of `providerChildren`, before `return rows;`, add:

```dart
    if (p.refreshable) {
      final loading =
          p.catalogLoading ||
          (catalogLoads?.isLoading(group.cli, p.id) ?? false);
      rows.addAll([
        const TpActionMenuSpec.divider(),
        TpActionMenuSpec.item(
          value: CascadeModelRefreshRequest(
            cli: group.cli,
            providerId: p.id,
          ),
          label: loading ? modelsLoadingLabel : refreshModelsLabel,
          closeOnTap: false,
          enabled: !loading,
          trailing: ComposeCascadeRefreshChip(loading: loading),
          onAction: () {
            final future = onRefreshModels?.call(
              group.cli,
              p.id,
              p.config,
            );
            if (future != null) {
              catalogLoads?.trackLoading(group.cli, p.id, future);
            }
          },
        ),
      ]);
    }
```

- [ ] **Step 5: Add l10n keys and regenerate**

Add to `client/lib/i18n/compose_en.i18n.json`:

```json
  "cascadeRefreshModels": "Refresh models",
```

Add to `client/lib/i18n/compose_zh.i18n.json`:

```json
  "cascadeRefreshModels": "刷新模型列表",
```

Run: `cd client && dart run tool/generate_l10n.dart`
Expected: generated files update; no parity errors.

- [ ] **Step 6: Run the test to verify it passes**

Run: `cd client && dart run tool/run_tests.dart test/widgets/compose/compose_cascade_builder_test.dart`
Expected: PASS.

- [ ] **Step 7: Commit**

```bash
git add client/lib/widgets/compose/compose_model_preset_chip.dart client/lib/i18n/compose_en.i18n.json client/lib/i18n/compose_zh.i18n.json client/lib/l10n client/test/widgets/compose/compose_cascade_builder_test.dart
git commit -m "feat(compose): add a non-closing refresh models row with spinner chip"
```

---

### Task 6: Wire the three cascade-menu surfaces

**Files:**
- Modify: `client/lib/pages/chat/session_chat_compose_section.dart:491-565`, `:1529-1589`
- Modify: `client/lib/pages/home_workspace/workspace/unbound_compose_body.dart:1610-1671`
- Modify: `client/lib/widgets/cli_launch_config/launch_four_tuple_picker.dart:175-254`
- Test: `client/test/widgets/compose/compose_cascade_live_refresh_test.dart`

**Interfaces:**
- Consumes: `CascadeCatalogListenable`, `refreshComposeCascadeCatalog(forceRefresh:)`, `buildComposeModelCascadeMenuSpecs(onRefreshModels:)`.
- Produces: each surface passes its listenable and returns refresh futures; no new public API.

- [ ] **Step 1: Write the failing test**

In `compose_cascade_live_refresh_test.dart`, extend `_FakeRefreshableCapability` with a gate and force-refresh capture:

```dart
  Completer<void>? refreshGate;
  bool? lastForceRefresh;

  @override
  Future<void> refreshModelCatalog({
    required String providerId,
    AppProviderConfig? provider,
    String? executable,
    bool forceRefresh = false,
  }) async {
    refreshCalls++;
    lastProvider = provider;
    lastProviderId = providerId;
    lastForceRefresh = forceRefresh;
    final gate = refreshGate;
    if (gate != null) await gate.future;
    candidates = ['model-a', 'model-b'];
    updates.notifyListeners();
  }
```

Add `import 'dart:async';` to the test file, then append this test:

```dart
  testWidgets('refresh row keeps the submenu open and forces a refresh', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final capability = _FakeRefreshableCapability();
    final workspace = Workspace(workspaceId: 'workspace-1', createdAt: 1);
    final chatCubit = _MockChatCubit();
    final appProviderCubit = _MockAppProviderCubit();
    final cliPresetsCubit = _MockCliPresetsCubit();
    final launchProfileCubit = _MockLaunchProfileCubit();
    final pluginCubit = _MockPluginCubit();
    final sessionPreferencesCubit = _MockSessionPreferencesCubit();
    final skillCubit = _MockSkillCubit();
    final worktreeCubit = _MockWorktreeCubit();

    _stubCubit(chatCubit, ChatState(workspaces: [workspace]));
    _stubCubit(
      appProviderCubit,
      AppProviderState(
        providersByCli: {
          const AgentId('claude'): [
            const AppProviderConfig(
              id: 'deepseek-id',
              cli: AgentId('claude'),
              name: 'DeepSeek',
            ),
          ],
        },
      ),
    );
    _stubCubit(cliPresetsCubit, const CliPresetsState());
    _stubCubit(launchProfileCubit, const LaunchProfileState());
    _stubCubit(pluginCubit, const PluginState());
    _stubCubit(sessionPreferencesCubit, SessionPreferencesState());
    when(
      () => sessionPreferencesCubit.resolveExecutable(any()),
    ).thenReturn('claude');
    _stubCubit(skillCubit, const SkillState());
    _stubCubit(worktreeCubit, const WorktreeState());
    when(() => worktreeCubit.worktreesForProject(any())).thenReturn(const []);

    final theme = buildDarkTheme();
    await tester.pumpWidget(
      MultiRepositoryProvider(
        providers: [
          RepositoryProvider<CommandBus>(create: (_) => CommandBus()),
        ],
        child: MultiBlocProvider(
          providers: [
            RepositoryProvider<HomeStorage>.value(value: testHomeStorage),
            BlocProvider<ChatCubit>.value(value: chatCubit),
            BlocProvider<AppProviderCubit>.value(value: appProviderCubit),
            BlocProvider<CliPresetsCubit>.value(value: cliPresetsCubit),
            BlocProvider<LaunchProfileCubit>.value(value: launchProfileCubit),
            BlocProvider<PluginCubit>.value(value: pluginCubit),
            BlocProvider<SessionPreferencesCubit>.value(
              value: sessionPreferencesCubit,
            ),
            BlocProvider<SkillCubit>.value(value: skillCubit),
            BlocProvider<WorktreeCubit>.value(value: worktreeCubit),
          ],
          child: AgentCatalogScope(
            registry: TestAgentCatalog()..register(_FakeDefinition(capability)),
            child: MaterialApp(
              theme: theme,
              localizationsDelegates: appLocalizationsDelegates,
              supportedLocales: appLocalizationsSupportedLocales,
              home: TpTheme(
                data: TpThemeData.fromColorScheme(theme.colorScheme, scale: 1),
                child: Scaffold(
                  body: WorkspaceChatLanding(
                    workspace: workspace,
                    onSubmit: (_, _) {},
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    await tester.tap(find.text('Use preset'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('claude'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('DeepSeek'));
    await tester.pumpAndSettle();
    expect(capability.refreshCalls, 1);

    capability.refreshGate = Completer<void>();
    await tester.tap(find.text('Refresh models'));
    await tester.pump();
    expect(capability.refreshCalls, 2);
    expect(capability.lastForceRefresh, isTrue);
    expect(find.text('Loading models…'), findsOneWidget);
    expect(find.text('DeepSeek'), findsOneWidget);

    capability.refreshGate!.complete();
    capability.refreshGate = null;
    await tester.pumpAndSettle();
    expect(find.text('Refresh models'), findsOneWidget);
  });
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `cd client && dart run tool/run_tests.dart test/widgets/compose/compose_cascade_live_refresh_test.dart`
Expected: FAIL — `onRefreshModels` is not wired / the row is absent.

- [ ] **Step 3: Wire the chat surface**

In `_CascadeCatalogLive`, change the builder type and build:

```dart
  final Widget Function(
    BuildContext context,
    CascadeCatalogListenable? catalog,
  )
  builder;
```

```dart
  @override
  Widget build(BuildContext context) {
    final listenable = _listenable;
    if (listenable == null) return widget.builder(context, null);
    return ListenableBuilder(
      listenable: listenable,
      builder: (context, _) => widget.builder(context, listenable),
    );
  }
```

At the call site, change `builder: (context) {` to `builder: (context, catalogLoads) {`, add `catalogLoads: catalogLoads` to `resolveComposeCascadeCliGroups`, and add to `buildComposeModelCascadeMenuSpecs`:

```dart
                              refreshModelsLabel:
                                  l10n.compose.cascadeRefreshModels,
                              catalogLoads: catalogLoads,
                              onModelsOpened: (cli, pid, config) =>
                                  refreshComposeCascadeCatalog(
                                    context,
                                    cli: cli,
                                    providerId: pid,
                                    provider: config,
                                  ),
                              onRefreshModels: (cli, pid, config) =>
                                  refreshComposeCascadeCatalog(
                                    context,
                                    cli: cli,
                                    providerId: pid,
                                    provider: config,
                                    forceRefresh: true,
                                  ),
```

Remove the old `onModelsOpened: (cli, pid, config) => unawaited(...)` block.

- [ ] **Step 4: Wire the home compose surface**

In `_autoChipSpecs`, add `catalogLoads: _cascadeCatalog` to `resolveComposeCascadeCliGroups` and `buildComposeModelCascadeMenuSpecs`, add `refreshModelsLabel: l10n.compose.cascadeRefreshModels`, and replace `onModelsOpened` with:

```dart
      onModelsOpened: (cli, providerId, config) => refreshComposeCascadeCatalog(
        context,
        cli: cli,
        providerId: providerId,
        provider: config,
      ),
      onRefreshModels: (cli, providerId, config) => refreshComposeCascadeCatalog(
        context,
        cli: cli,
        providerId: providerId,
        provider: config,
        forceRefresh: true,
      ),
```

- [ ] **Step 5: Wire the launch picker**

In `_buildPicker`, add `catalogLoads: _catalog` to both calls, add `refreshModelsLabel: l10n.compose.cascadeRefreshModels`, and replace `onModelsOpened` with:

```dart
      onModelsOpened: (cli, providerId, provider) => refreshComposeCascadeCatalog(
        context,
        cli: cli,
        providerId: providerId,
        provider: provider,
      ),
      onRefreshModels: (cli, providerId, provider) => refreshComposeCascadeCatalog(
        context,
        cli: cli,
        providerId: providerId,
        provider: provider,
        forceRefresh: true,
      ),
```

- [ ] **Step 6: Run the tests to verify they pass**

Run: `cd client && dart run tool/run_tests.dart test/widgets/compose/compose_cascade_live_refresh_test.dart test/widgets/compose/compose_cascade_builder_test.dart`
Expected: PASS.

- [ ] **Step 7: Commit**

```bash
git add client/lib/pages/chat/session_chat_compose_section.dart client/lib/pages/home_workspace/workspace/unbound_compose_body.dart client/lib/widgets/cli_launch_config/launch_four_tuple_picker.dart client/test/widgets/compose/compose_cascade_live_refresh_test.dart
git commit -m "feat(compose): wire refresh tracking across all model menus"
```

---

### Task 7: Final verification

**Files:** none (verification only).

- [ ] **Step 1: Analyze**

Run: `cd client && flutter analyze`
Expected: no new issues.

- [ ] **Step 2: Run the targeted suites**

Run: `cd client && dart run tool/run_tests.dart test/services/provider/api_model_catalog_service_test.dart test/widgets/compose/compose_cascade_builder_test.dart test/widgets/compose/compose_cascade_live_refresh_test.dart packages/shared_ui/test/components/action_menu/tp_action_menu_test.dart packages/teampilot-agents/teampilot-agent-codebuddy/test/codebuddy_models_service_test.dart packages/teampilot-agents/teampilot-agent-qoder/test/qoder_models_service_test.dart packages/teampilot-agents/teampilot-agent-antigravity/test/antigravity_models_service_test.dart`
Expected: PASS.

- [ ] **Step 3: Run the full suite once before delivery**

Run (background): `cd client && dart run tool/run_tests.dart`
Expected: PASS. This is the only full-suite run; do not repeat it for local iterations.
