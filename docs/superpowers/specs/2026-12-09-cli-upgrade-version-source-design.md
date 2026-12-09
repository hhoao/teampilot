# CLI Upgrade Version Source

Date: 2026-12-09
Status: Approved for planning

## Problem

The settings readiness card can upgrade a CLI only when its installer is an
`NpmInstallerCapability`. `cli_update` is gated on that type
(`client/lib/pages/config/cli_readiness_card.dart:570`) and the latest version
is fetched with `npm view <package> version`
(`client/lib/pages/config/cli_readiness_card.dart:142`).

Three launchable CLIs install from vendor scripts instead of npm:

| CLI | Installer | npm package |
|-----|-----------|-------------|
| Grok | `https://x.ai/cli/install.sh` | none |
| OpenCode | `https://opencode.ai/v2/install` (v2 native binary) | none |
| Qoder CLI CN | `https://qoder.com.cn/install` | none (the non-CN Qoder CLI is npm) |

They therefore never report a latest version, never show the
"Update available" chip, and never offer Upgrade — even though re-running their
installer is exactly how their vendor upgrades them.

The same gap exists on SSH targets: the readiness card only refreshes the
latest version in local mode, and installed versions are probed by spawning a
local process, so remote CLIs cannot be compared either.

## Goals

1. Model "where the latest version comes from" as a first-class, extensible
   concept instead of an npm special case.
2. Support confirmed-update Upgrade for Grok, OpenCode, and Qoder CLI CN,
   locally and over SSH.
3. Keep the existing safety property: Upgrade appears only when the installed
   version and the vendor-published latest version are both known and differ.
4. Make adding another non-npm CLI a capability-only change; no edits to the
   readiness card.

## Non-goals

- No always-visible "reinstall" button for CLIs without a version source.
- No change to install scripts, install jobs, launch policy, or permission
  chips.
- No new user-facing strings; reuse `readinessUpdateAvailable` and
  `upgradeButton`.
- No version check for Cursor, Antigravity CLI, or other non-npm CLIs that are
  not part of this scope.

## Architecture

### Version I/O port

`teampilot-agent-api` gains an injectable I/O port:

```dart
abstract interface class LatestVersionIo {
  Future<String?> npmView(String package);
  Future<String?> httpGetText(Uri uri);
}
```

`CliVersionProbe` implements it. It keeps `installed(absolutePath)` and gains:

- `npmView(package)` — the existing `npm view <package> version` behavior,
  moved out of `latestNpm`.
- `httpGetText(uri)` — `dart:io HttpClient`, follows redirects, sends a
  `teampilot` User-Agent, 6-second total timeout, returns the response body or
  null on any non-2xx / timeout / socket / TLS error.

Every failure path returns null; callers never catch version-probe errors.

### Latest version sources

```dart
abstract interface class LatestVersionSource {
  Future<String?> latestVersion(LatestVersionIo io);
}
```

Built-in strategies:

| Source | Behavior |
|--------|----------|
| `NpmLatestVersionSource(package)` | `io.npmView(package)` |
| `HttpLatestVersionSource(uri, {jsonField})` | `io.httpGetText(uri)`; `jsonField == null` → first non-empty trimmed line; otherwise a dotted JSON path (e.g. `version`, `release.version`) |
| `FixedLatestVersionSource(version)` | the constant |
| `DelegateLatestVersionSource(load)` | `load()`; for sources backed by an in-process release registry |
| `CascadeLatestVersionSource(sources)` | first non-null result, in order |

All sources return a raw version string; normalization stays in
`cliVersionToken` at the comparison site. A source that cannot resolve returns
null rather than throwing.

### Capability

```dart
abstract interface class CliLatestVersionCapability implements AgentCapability {
  LatestVersionSource get latestVersionSource;
}
```

- `NpmInstallerCapability` implements `CliLatestVersionCapability` and returns
  `NpmLatestVersionSource(npmPackage)`. Every npm CLI inherits upgrade support.
- `AcpAdapterInstaller.latestVersion()` is replaced by
  `LatestVersionSource get latestVersionSource`, so CLI and ACP adapter rows
  share one resolution path.
- Capabilities stay registered through `CliToolDefinition.capabilities`; the
  readiness card never branches on a CLI id.

### Adapter sources after the change

| Adapter | Source |
|---------|--------|
| Claude / Codex (npm) | inherited `NpmLatestVersionSource`, overridden to `CascadeLatestVersionSource([Delegate(releases registry), NpmLatestVersionSource(package)])` to preserve "registry first, npm fallback" |
| Antigravity | `CascadeLatestVersionSource([Delegate(releases registry), FixedLatestVersionSource(antigravityAcpVersion)])` |
| Doubao | `FixedLatestVersionSource('1')` |

### Per-CLI sources

| CLI | `LatestVersionSource` |
|-----|------------------------|
| Grok | `HttpLatestVersionSource(Uri.parse('https://x.ai/cli/stable'))` |
| OpenCode | `HttpLatestVersionSource(Uri.parse('https://opencode.ai/update/api/latest/cli/opencode'), jsonField: 'version')` |
| Qoder CLI CN | `HttpLatestVersionSource(Uri.parse('https://static.qoder.com.cn/qoder-cli-cn/channels/manifest.json'), jsonField: 'latest')` |

These are the same endpoints each vendor's own installer uses to resolve the
latest version, so they are not a new third-party dependency:

- Grok's installer probes `https://x.ai/cli/stable` (plain text).
- OpenCode's update API returns `{"version":"2.4.6", ...}`.
- Qoder CN's install script reads `channels/manifest.json` and takes `latest`.

Each agent's executable capability adds `CliLatestVersionCapability` to its
`implements` list and returns the source; no other agent code changes.

## Readiness card (local)

- Remove `_npmInstaller()` and the npm type gate.
- Resolve the source with
  `registry.capability<CliLatestVersionCapability>(cli)?.latestVersionSource`.
- `_refreshLatest()` calls `source.latestVersion(_probe)` for the CLI and for
  `AcpSettingsCapability.adapterInstaller?.latestVersionSource`.
- Rename `isNpmUpdate` to `isVersionUpdateAvailable`. Semantics stay
  "normalized version tokens differ"; null on either side means no update.
- Upgrade still enqueues the existing `installCli` job. The three vendors'
  scripts are upgrade-safe: Qoder CN runs `install --force`, Grok replaces the
  binary with a backup, OpenCode overwrites its install directory.

## Readiness card (SSH)

- `RemoteCliReady` gains `String? version`.
- `RemoteCliReadinessService.probe()` gains `bool includeVersion = false`.
  When true, after locating the path it runs `<path> --version` over the same
  runner, parses the first line with `cliVersionToken`, and stores the result on
  `RemoteCliReady.version`. A version-probe failure leaves `version` null and
  does not fail the path probe.
- The card adds `_refreshRemoteCli()` alongside `_refreshRemoteAdapter()`:
  probes the CLI path and version, stores `_remoteCliKnown`, `_remoteCliPath`,
  `_remoteCliVersion` in card state, and never writes remote versions into the
  local `SessionPreferencesCubit` version maps.
- `didChangeDependencies` in remote mode runs both `_refreshLatest()` (latest
  is fetched app-side, per the chosen approach) and `_refreshRemoteCli()`.
- `cliUpdate` and the version label use `_remoteCliVersion` in remote mode.
- On a successful remote install/upgrade, re-run `_refreshRemoteCli()` instead
  of merging the remote path into local discovery state.
- Remote path editing persists through the service's per-target override
  writer (`RemoteCliReadinessService`'s injected `setCliPathOverride`), not
  local preferences.

## Error handling and limits

- Latest version unknown (network, timeout, parse failure, no source) → no
  update chip, no Upgrade, no toast.
- Installed version unknown → no Upgrade, to avoid reinstall churn from a false
  positive.
- Remote version probe failure → path still shown; no Upgrade.
- No install behavior changes; Install-when-missing still follows
  `supportsInstaller`.

## Testing

- `teampilot-agent-api`: each `LatestVersionSource` (npm, plain text, JSON,
  fixed, delegate, cascade), JSON dotted-path parsing, malformed JSON, non-2xx,
  timeout, and `httpGetText` error → null.
- `NpmInstallerCapability` exposes `NpmLatestVersionSource`.
- Agent packages: descriptor tests assert `CliLatestVersionCapability` is
  registered and the source resolves the expected URL/field for Grok, OpenCode,
  and Qoder CN.
- Adapter installers: Claude/Codex/Antigravity/Doubao expose the expected
  sources, including registry-first/npm-fallback.
- `RemoteCliReadinessService.probe(includeVersion: true)` with a fake runner:
  success, non-zero exit, unparseable banner, and path-missing cases.
- Readiness card widget tests: non-npm source shows Upgrade; no source hides
  it; remote probe shows Upgrade; successful upgrade refreshes the remote
  version.
- Update fake `AcpAdapterInstaller` implementations in `client/test` for the new
  getter.

## Breaking changes

No backward compatibility is kept, by request:

- Delete `AcpAdapterInstaller.latestVersion()` and
  `NpmInstallerCapability.latestVersion()`.
- Delete `CliVersionProbe.latestNpm`; replace with `LatestVersionIo`.
- Rename `isNpmUpdate` to `isVersionUpdateAvailable`.
- Update all adapter installers, tests, and fakes in the same change.

## Docs

- Add `CliLatestVersionCapability` and `LatestVersionSource` to the capability
  table in `docs/cli-architecture.md`.
- This spec supersedes the npm-only Upgrade rule in
  `docs/superpowers/specs/2026-10-14-cli-acp-readiness-card-design.md`; the old
  spec is left as historical context.
