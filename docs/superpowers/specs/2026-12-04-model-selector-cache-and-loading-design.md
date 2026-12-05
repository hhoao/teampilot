# Model Selector: Cache-First Loading and Manual Refresh

## Problem

The chat compose model selector (and the same cascade menu used by the home
compose and the launch picker) shows `暂无模型目录` or a blank submenu while a
provider's model catalog is being fetched, even when a usable cache already
exists on disk.

Two causes:

1. **Stale caches are not surfaced.** Every model service's `_load` reads the
   disk cache, but if it is stale it fetches first and only writes `_memory`
   when the fetch completes. `forceRefresh: true` skips the disk read
   entirely. So the menu has nothing to render during the network round trip.
2. **Loading is opt-in.** Only Doubao implements `ModelCatalogLoadingCapability`,
   so only it shows a spinner; the other refreshable CLIs fall through to the
   empty-catalog row.

The user also wants a manual "refresh models" action that does not close the
menu and shows a spinner chip while it runs.

## Goals

- Show cached models immediately when a provider submenu opens, then refresh in
  the background and replace the list in place.
- Show `正在读取模型…` only when there is genuinely no cache for that provider.
- Keep a stale cache when a refresh fails instead of dropping it.
- Add a per-provider `刷新模型列表` row at the bottom of each provider submenu.
  Tapping it does not close the menu. While any refresh for that provider is
  in flight, the row's label switches to `正在读取模型…` and its trailing chip
  spins — even when models are already visible (i.e. independent of
  `models.isEmpty`).
- Apply to all three surfaces that share `buildComposeModelCascadeMenuSpecs`:
  chat compose, home workspace compose, launch four-tuple picker.

## Non-Goals

- Changing cache TTLs.
- Preloading every provider's disk cache at app startup (the first submenu open
  still performs a local disk read, which is fast).
- A "refresh all providers" action.
- Removing the existing `ModelCatalogLoadingCapability` (Doubao keeps it as an
  optional extra source of truth).

## Behavior

- Provider submenu open:
  - Memory/disk cache present → render it immediately; if stale, fetch in the
    background and update the rows when the fetch lands.
  - No cache → render `正在读取模型…` with a spinner until the fetch settles.
  - Fetch fails with no cache → fall back to `暂无模型目录`.
  - Fetch fails with a stale cache → keep showing the stale models.
- `刷新模型列表` row:
  - Always rendered at the bottom of a refreshable provider's submenu.
  - While a refresh for that provider is in flight (tracked), the row label
    becomes `正在读取模型…`, the trailing chip spins, and the row is disabled to
    avoid a duplicate request. This applies whether or not models are already
    visible.
  - Idle: label `刷新模型列表`, idle chip, row enabled.
  - Menu stays open; rows are replaced when the refresh lands.
  - A provider that is not `RefreshableProviderModelCapability` does not get
    the row.
- The provider submenu's own top loading row (`正在读取模型…`) still only
  appears when `models.isEmpty`; the bottom refresh row reflects loading
  independently.
- The provider config form (`ProviderModelPickerField`) benefits from the same
  cache-first behavior because it reads the same services.

## Design

### 1. Stale-while-revalidate in the model catalogs

Apply the same `_load` shape to every disk-backed catalog:

- `client/lib/services/provider/api_model_catalog_service.dart`
  (Claude, Codex API-key rows, Cursor API rows)
- `teampilot-agent-codex/.../codex_models_service.dart`
- `teampilot-agent-codebuddy/.../codebuddy_models_service.dart`
- `teampilot-agent-cursor/.../cursor_agent_models_service.dart`
- `teampilot-agent-qoder/.../qoder_models_service.dart`
- `teampilot-agent-antigravity/.../antigravity_models_service.dart`
- `teampilot-agent-opencode/.../opencode_models_service.dart` (single global
  entry)

Current shape:

```dart
final disk = forceRefresh ? null : await _readDiskCache(...);
if (disk != null && _isFresh(disk)) { _memory[key] = disk; bump(); return; }
final fetched = await _fetchLive(...);
if (fetched != null) { _memory[key] = fetched; write(); bump(); return; }
if (disk != null && _memory[key] == null) { _memory[key] = disk; bump(); }
```

New shape:

```dart
var entry = _memory[key];
if (entry == null) {
  entry = await _readDiskCache(...);
  if (entry != null) {
    _memory[key] = entry;
    _catalogUpdates.bump(); // surface the cache before the network call
  }
}
if (!forceRefresh && _isFresh(entry)) return; // fresh cache, no request
final fetched = await _fetchLive(...);
if (fetched != null) {
  _memory[key] = fetched;
  await _writeDiskCache(...);
  _catalogUpdates.bump();
}
// fetch failed: keep `entry` (stale) in memory
```

`ensureLoaded` already short-circuits when `_memory[key]` is fresh, so `_load`
only runs when the entry is missing or stale. Reading disk only when memory is
missing prevents an older disk entry from overwriting a newer in-memory result.

Doubao has no disk cache and already keeps `_memory` while re-fetching; it needs
no change.

### 2. In-flight tracking for the cascade menu

Extend `CascadeCatalogListenable` (`compose_model_preset_chip.dart`) — the
listenable every surface already uses to rebuild open menus:

```dart
final Set<String> _loading = {};

bool isLoading(AgentId cli, String providerId) =>
    _loading.contains(_key(cli, providerId));

Future<void> trackLoading(
  AgentId cli,
  String providerId,
  Future<void> future,
) async {
  if (_loading.add(_key(cli, providerId))) notifyListeners();
  try {
    await future;
  } finally {
    if (_loading.remove(_key(cli, providerId))) notifyListeners();
  }
}
```

`resolveComposeCascadeCliGroups` gains an optional `catalogLoads` argument and
computes:

```dart
catalogLoading:
    (catalogLoads?.isLoading(cli, p.id) ?? false) ||
    (capability is ModelCatalogLoadingCapability
        ? (capability as ModelCatalogLoadingCapability)
              .isModelCatalogLoading(p.id)
        : false),
```

`ComposeCascadeProvider` gains `bool refreshable`
(`capability is RefreshableProviderModelCapability`) so the menu knows whether
to offer the refresh row.

### 3. Refresh row that does not close the menu

`shared_ui` `TpActionMenuSpec`:

- Add `final bool closeOnTap` (default `true`) to the item constructor, and
  initialize it to `true` in the divider/submenu/scroll constructors.
- In `_specToMenuItem`, only call `menuController?.close()` when
  `spec.closeOnTap` is true.

`compose_model_preset_chip.dart`:

- New sentinel `CascadeModelRefreshRequest { cli, providerId }`.
- `buildComposeModelCascadeMenuSpecs` gains:
  - `CascadeCatalogListenable? catalogLoads`
  - `Future<void> Function(AgentId, String, AppProviderConfig)? onRefreshModels`
  - `onModelsOpened` changes from `void` to `Future<void>` so the future can be
    tracked.
- `providerSpec.onOpen` wraps the returned future with `trackLoading`.
- `providerChildren` appends, for `p.refreshable`, at the bottom of the
  submenu (after model rows / custom entry / context-window edit). The row
  reflects loading regardless of `models.isEmpty`:

```dart
final loading = catalogLoads?.isLoading(group.cli, p.id) ?? false;
// ...
const TpActionMenuSpec.divider(),
TpActionMenuSpec.item(
  value: CascadeModelRefreshRequest(cli: group.cli, providerId: p.id),
  label: loading ? modelsLoadingLabel : refreshModelsLabel,
  closeOnTap: false,
  enabled: !loading,
  trailing: _ComposeCatalogRefreshChip(loading: loading),
  onAction: () {
    final future = onRefreshModels?.call(group.cli, p.id, p.config);
    if (future != null) catalogLoads?.trackLoading(group.cli, p.id, future);
  },
),
```

`_ComposeCatalogRefreshChip`: a compact trailing chip; idle shows a muted
refresh icon, loading shows a 14 px `CircularProgressIndicator(strokeWidth: 2)`.
The row's `value` is the sentinel, which the existing `onSelected` handlers
ignore; the work happens in `onAction`.

### 4. Wiring the three surfaces

`refreshComposeCascadeCatalog` gains `bool forceRefresh = false` and forwards it
to `capability.refreshModelCatalog`.

Each surface passes its existing `CascadeCatalogListenable` to both
`resolveComposeCascadeCliGroups` and `buildComposeModelCascadeMenuSpecs`, and
supplies:

```dart
onModelsOpened: (cli, pid, config) => refreshComposeCascadeCatalog(
  context, cli: cli, providerId: pid, provider: config),
onRefreshModels: (cli, pid, config) => refreshComposeCascadeCatalog(
  context, cli: cli, providerId: pid, provider: config, forceRefresh: true),
```

- Chat (`session_chat_compose_section.dart`): `_CascadeCatalogLive` owns the
  listenable; change its `builder` to receive the listenable so the specs can
  use it.
- Home (`unbound_compose_body.dart`): pass `_cascadeCatalog`.
- Launch picker (`launch_four_tuple_picker.dart`): pass `_catalog`.

### 5. l10n

Add `cascadeRefreshModels` (`刷新模型列表` / `Refresh models`) to
`client/lib/i18n/compose_zh.i18n.json` and `compose_en.i18n.json`, then run
`cd client && dart run tool/generate_l10n.dart`.

## Edge Cases

- Fresh cache: no network request; cached rows render immediately.
- Stale cache: cached rows render immediately; fetch replaces them in place.
- Fetch failure with cache: stale rows stay.
- Fetch failure without cache: `暂无模型目录`.
- No credential: `ensureLoaded` returns before reading disk (existing behavior),
  so no cache is shown; out of scope for this change.
- Non-refreshable CLI: no refresh row; existing behavior unchanged.
- Grouped providers (OpenCode): while loading with no groups, the existing
  `!grouped` branch renders the loading row; once groups arrive, the grouped
  rows replace it.

## Testing

- `shared_ui` widget test: an item with `closeOnTap: false` keeps the menu open
  on tap.
- `compose_cascade_builder_test.dart`:
  - refresh row present for a refreshable provider, absent for a static one;
  - `catalogLoading` follows `catalogLoads.isLoading`.
- `compose_cascade_live_refresh_test.dart`: tapping the refresh row keeps the
  submenu open, calls `refreshModelCatalog(forceRefresh: true)`, and shows the
  chip spinner while pending. While loading the row label is
  `正在读取模型…` and the row is disabled — including when models are already
  visible.
- Model service tests (shared HTTP service plus one CLI service): a stale disk
  cache is exposed before the fetch resolves and is kept when the fetch fails.

Verification commands: `cd client && flutter analyze` for the inner loop, then
`cd client && dart run tool/run_tests.dart <changed test paths>`.
