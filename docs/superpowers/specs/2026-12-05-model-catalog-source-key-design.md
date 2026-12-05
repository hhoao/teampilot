# Model Catalogs: Share One Cache Per Fetch Source

## Problem

A model catalog is currently keyed by provider row (`providerId`). Two rows that
read the same endpoint therefore keep two independent entries and run two
independent fetches:

```
provider A: baseUrl https://aihubmix.com/v1   ──┐
provider B: baseUrl https://aihubmix.com/v1   ──┴─ same /v1/models response,
                                                   two cache files, two requests
```

Refreshing A leaves B stale; opening both costs two identical requests.

The same duplication exists for CLIs whose catalog does not depend on the
provider at all:

| CLI | Fetch | Depends on provider? |
|---|---|---|
| codex (OAuth rows) | `codex debug models` | No — machine-global probe |
| antigravity | `<exe> models` | No — machine-global probe |
| opencode | models.dev + served catalog URLs | No — static URLs |

Each provider row re-runs the probe and stores an identical copy, and a refresh
on one row does not update the others.

The catalog does depend on the provider in two cases and must stay per-row:

| CLI | Fetch | Depends on |
|---|---|---|
| codebuddy | CLI probe under the provider's auth dir | provider account |
| qoder | CLI probe under the provider's config dir | provider account |
| cursor | `<exe> models` with the provider's home | provider account |
| claude official (OAuth) | `GET /v1/models` with the account token | account |

## Goals

- One cache entry, one in-flight fetch, and one refresh per **fetch source**.
- Refreshing any provider row updates every row that reads the same source.
- Rows sharing a source show the loading state together and cannot fire a
  duplicate refresh.
- Zero behavior change for catalogs that depend on the provider's account.

## Non-goals

- Grouping, merging, or hiding provider rows in the menu. Rows stay as they are.
- Migrating old per-provider disk cache files. Accepted cost: one cold fetch per
  source after upgrade.
- Deduplicating account-scoped catalogs that happen to share credentials.
- Adding the credential to the source key. The model list is a property of the
  endpoint; the key only authorizes. Official endpoints that trim the list by
  organization entitlement will show the endpoint catalog, and an unavailable
  model fails at request time.

## Design

### Source key

Add a defaulted method to `ProviderCapability`:

```dart
/// Identity of the model catalog this provider reads. Providers that return
/// the same key share one cache entry, one in-flight fetch, and one refresh.
String modelCatalogSourceKey({
  required AppProviderConfig? provider,
  required String providerId,
}) => providerId.trim();
```

Default `providerId` keeps codebuddy, qoder, cursor, and claude official rows
exactly as they are.

Overrides:

| CLI / row | `modelCatalogSourceKey` | Rationale |
|---|---|---|
| claude, API-key row | `api:<normalized baseUrl>` | One `/models` response per endpoint |
| claude, official row | `providerId` (default) | Account-bound OAuth token |
| codex, API-key row | `api:<normalized baseUrl>` | One `/models` response per endpoint |
| codex, OAuth row | `codex-cli` | `codex debug models` is machine-global |
| antigravity | `antigravity-cli` | `<exe> models` is machine-global |
| opencode | `opencode-cli` | Already a single-entry cache |
| cursor | `providerId` (default) | Provider home / account |
| codebuddy, qoder | `providerId` (default) | Provider account |

Row selection mirrors the existing catalog-source predicates:

- codex API row when `provider.apiKey.trim().isNotEmpty`, else the CLI row
  (same test as `CodexCatalogSource.modelsFor`).
- claude API row when `provider.apiKey.trim().isNotEmpty`; official rows use the
  default (account-scoped).

### URL normalization

The key must not depend on how the URL was typed. Extract the canonicalization
already used to build the request URI into two helpers in
`teampilot_agent_api`, and use them for both the request and the key:

- `apiModelCatalogModelsUri(String baseUrl, ApiModelCatalogProtocol protocol)`
  — the canonical request URI:
  - empty → the protocol default (`https://api.openai.com/v1/models` or
    `https://api.anthropic.com/v1/models`);
  - trim, drop trailing slashes;
  - keep an existing `/models` suffix, otherwise append `/v1/models`
    (or `/models` after a `/v1` path).
- `apiModelCatalogSourceKey(String baseUrl, ApiModelCatalogProtocol protocol)`
  — `'api:${apiModelCatalogModelsUri(...)}'`.

`https://x.com/v1`, `https://x.com/v1/`, and `https://x.com` therefore resolve
to one source key. `ApiModelCatalogService` and the claude/codex capability
overrides both call these helpers, so the request and the key cannot drift.

### Service layer

`ApiModelCatalogService` (claude, codex API rows):

- Key `_memory`, `_inFlight`, and the disk file by source key instead of
  `providerId`.
- `modelIdsFor` gains an optional `AppProviderConfig? provider`; the source key
  is derived from it. When `provider` is null, fall back to `providerId` (no
  sharing), preserving the current contract.
- Callers pass the provider they already hold:
  `ClaudeCatalogSource.modelsFor` and `CodexCatalogSource.modelsFor`.

`CodexModelsService` (CLI rows) and `AntigravityModelsService`:

- Use a fixed source key, so every provider of that CLI reads the same entry and
  a single probe serves all of them.

`OpencodeModelsService`, `CursorAgentModelsService`, `CodebuddyModelsService`,
`QoderModelsService`:

- Unchanged. Opencode is already single-entry; the others are account-scoped.

### Menu and loading state

- `ComposeCascadeProvider` gains `final String? sourceKey` plus
  `String get catalogSourceKey => sourceKey ?? id`. The constructor is `const`,
  so the default is expressed through the getter; tests that construct the
  object directly keep working.
- `resolveComposeCascadeCliGroups` fills it from
  `capability.modelCatalogSourceKey(provider: p, providerId: p.id)` and uses it
  for `catalogLoading`.
- `CascadeCatalogListenable` keeps `isLoading(cli, providerId)` and
  `trackLoading(cli, providerId, future)` as thin wrappers and adds
  `isLoadingSource(cli, sourceKey)` and `trackLoadingSource(cli, sourceKey,
  future)`. Both key the same internal `cli + '\u0000' + source` map, so the old
  methods remain exactly equivalent when the source is the provider id.
- The refresh row computes
  `loading = p.catalogLoading || catalogLoads.isLoadingSource(cli, p.catalogSourceKey)`.
  All rows on one source spin and disable together, so two rows cannot launch
  duplicate refreshes.
- Both the manual refresh and the refresh-on-open call
  `refreshModelCatalog` with the row's own provider. The service maps it to the
  shared source, writes the shared entry, and `catalogUpdates.bump()` rebuilds
  every row on that source.

### Disk cache

- HTTP services: file name is a slug of the source key — lowercased, every run
  of non-alphanumerics collapsed to `-`, truncated to 64 characters, plus
  `-<first 8 hex of sha256(sourceKey)>` to avoid collisions. Directory stays
  `claude_models` / `codex_models`.
- CLI-global services: `codex-cli.json`, `antigravity-cli.json`.
- Old `<providerId>.json` files are left on disk and ignored. No migration, no
  deletion.

## Behavior changes

| Before | After |
|---|---|
| Two same-URL HTTP rows: two caches, two requests, refresh desync | One cache, one request, refresh updates both |
| codex OAuth / antigravity: one probe and cache per provider | One probe and cache per CLI |
| Refresh row spins only on the tapped row | Every row on the same source spins |
| Account-scoped CLIs: per provider | Unchanged |

## Compatibility

- Default source key is `providerId`: codebuddy, qoder, cursor, and claude
  official rows are untouched.
- Only additive API: one defaulted capability method, two new tracker methods,
  one optional `ComposeCascadeProvider` field. `AgentApiModelCatalog.modelIdsFor`
  gains an optional `provider` parameter — call sites are unchanged, but
  implementers must accept it; the in-repo fake is updated with the others.
- Disk cache names change once; the first open of each source after upgrade
  fetches live.

## Testing

Service layer:

1. Two providers with the same `baseUrl` (`/v1`, `/v1/`, and the bare host) —
   one HTTP request total; both `modelIdsFor` return the list; `forceRefresh` on
   one updates both.
2. Different `baseUrl` — two requests, two entries.
3. codex CLI and antigravity — two provider ids, one probe, one shared entry.
4. `modelCatalogSourceKey` mapping per CLI, including the codex API-vs-OAuth and
   claude API-vs-official branches.

UI:

5. `resolveComposeCascadeCliGroups` fills `sourceKey` and `catalogLoading` from
   the capability.
6. Two providers on one source: tapping refresh on one puts both rows in the
   loading state (label + disabled), and both show the new models afterwards.
7. Regression: providers on different sources do not affect each other.

## Risks

- A provider row whose `baseUrl` is empty shares the official default source
  with an explicit official URL row. Intended: they read the same endpoint.
- Two official Claude accounts keep separate caches, so a shared URL does not
  merge them. Intended: the OAuth token is account-bound.
- An endpoint that trims its model list per key shows the full endpoint list to
  every key on that URL. Accepted, per Non-goals.
