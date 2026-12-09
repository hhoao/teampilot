# CLI Upgrade Version Source Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let TeamPilot show and perform confirmed-version upgrades for non-npm CLIs (Grok, OpenCode, Qoder CLI CN) locally and over SSH, using one extensible latest-version source abstraction.

**Architecture:** Agent packages declare *where* a latest version comes from (`LatestVersionSource`); `teampilot-agent-api` owns the I/O (`LatestVersionIo`, npm + HTTP). A new optional `CliLatestVersionCapability` exposes the source, and the readiness card resolves it uniformly for CLI and ACP adapter rows. Remote installed versions are probed over the existing SSH readiness service.

**Tech Stack:** Dart, Flutter, `dart:io` `HttpClient`, `flutter_test`, package-level `dart run tool/run_tests.dart --package`.

## Global Constraints

- Never run `flutter test` directly. Always run tests from `client/` with `dart run tool/run_tests.dart ...`.
- Package tests use `--package <relative package dir>`; app tests pass paths under `test/`.
- No new l10n keys. Reuse `cli.readinessUpdateAvailable` and `cli.upgradeButton`.
- No backward-compatibility shims: delete `AcpAdapterInstaller.latestVersion()`, `NpmInstallerCapability.latestVersion()`, and `CliVersionProbe.latestNpm`.
- `flutter analyze` must be clean before the final commit.
- Update `docs/cli-architecture.md` with the new capability.
- Commit after each task with the shown message.

---

### Task 1: Version source abstraction and I/O port

**Files:**
- Create: `client/packages/teampilot-agent-api/lib/src/installer/latest_version_io.dart`
- Create: `client/packages/teampilot-agent-api/lib/src/installer/latest_version_source.dart`
- Modify: `client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart`
- Test: `client/packages/teampilot-agent-api/test/installer/latest_version_source_test.dart`

**Interfaces:**
- Produces: `LatestVersionIo` (`npmView`, `httpGetText`), `LatestVersionSource.latestVersion(LatestVersionIo)`, `NpmLatestVersionSource`, `HttpLatestVersionSource`, `FixedLatestVersionSource`, `DelegateLatestVersionSource`, `CascadeLatestVersionSource`.

- [ ] **Step 1: Write the failing test**

Create `client/packages/teampilot-agent-api/test/installer/latest_version_source_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

final class _FakeIo implements LatestVersionIo {
  _FakeIo({this.npm, this.http});

  final String? npm;
  final String? http;
  String? npmPackage;
  Uri? httpUri;

  @override
  Future<String?> npmView(String package) async {
    npmPackage = package;
    return npm;
  }

  @override
  Future<String?> httpGetText(Uri uri) async {
    httpUri = uri;
    return http;
  }
}

void main() {
  test('NpmLatestVersionSource delegates to npmView', () async {
    final io = _FakeIo(npm: '2.2.0\n');
    expect(
      await const NpmLatestVersionSource('@anthropic-ai/claude-code')
          .latestVersion(io),
      '2.2.0\n',
    );
    expect(io.npmPackage, '@anthropic-ai/claude-code');
  });

  test('HttpLatestVersionSource reads the first non-empty line', () async {
    final io = _FakeIo(http: '\n  1.0.106  \nignored\n');
    final source = HttpLatestVersionSource(Uri.parse('https://x.ai/cli/stable'));
    expect(await source.latestVersion(io), '1.0.106');
  });

  test('HttpLatestVersionSource reads a JSON field', () async {
    final io = _FakeIo(http: '{"version":"2.4.6","channel":"latest"}');
    final source = HttpLatestVersionSource(
      Uri.parse('https://opencode.ai/update/api/latest/cli/opencode'),
      jsonField: 'version',
    );
    expect(await source.latestVersion(io), '2.4.6');
  });

  test('HttpLatestVersionSource supports a dotted JSON path', () async {
    final io = _FakeIo(http: '{"release":{"version":"9.9.9"}}');
    final source = HttpLatestVersionSource(
      Uri.parse('https://example.test/manifest.json'),
      jsonField: 'release.version',
    );
    expect(await source.latestVersion(io), '9.9.9');
  });

  test('HttpLatestVersionSource returns null for malformed JSON', () async {
    final io = _FakeIo(http: 'not json');
    final source = HttpLatestVersionSource(
      Uri.parse('https://example.test/manifest.json'),
      jsonField: 'latest',
    );
    expect(await source.latestVersion(io), isNull);
  });

  test('HttpLatestVersionSource returns null when the fetch fails', () async {
    final io = _FakeIo();
    final source = HttpLatestVersionSource(Uri.parse('https://x.ai/cli/stable'));
    expect(await source.latestVersion(io), isNull);
  });

  test('FixedLatestVersionSource returns the constant', () async {
    expect(
      await const FixedLatestVersionSource('1').latestVersion(_FakeIo()),
      '1',
    );
  });

  test('DelegateLatestVersionSource calls the loader', () async {
    var calls = 0;
    final source = DelegateLatestVersionSource(() async {
      calls++;
      return '3.0.0';
    });
    expect(await source.latestVersion(_FakeIo()), '3.0.0');
    expect(calls, 1);
  });

  test('CascadeLatestVersionSource skips empty results', () async {
    final source = CascadeLatestVersionSource([
      const FixedLatestVersionSource(''),
      const FixedLatestVersionSource('4.0.0'),
      const FixedLatestVersionSource('5.0.0'),
    ]);
    expect(await source.latestVersion(_FakeIo()), '4.0.0');
  });
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run:

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-api test/installer/latest_version_source_test.dart
```

Expected: FAIL — `LatestVersionIo` / `LatestVersionSource` are undefined.

- [ ] **Step 3: Write the I/O port**

Create `client/packages/teampilot-agent-api/lib/src/installer/latest_version_io.dart`:

```dart
/// I/O port for latest-version lookups.
///
/// The host implements this (`CliVersionProbe`); agent packages only declare
/// *where* a version comes from via `LatestVersionSource`.
abstract interface class LatestVersionIo {
  /// Runs `npm view <package> version`.
  Future<String?> npmView(String package);

  /// GETs [uri] and returns the response body, or null on any failure.
  Future<String?> httpGetText(Uri uri);
}
```

- [ ] **Step 4: Write the source strategies**

Create `client/packages/teampilot-agent-api/lib/src/installer/latest_version_source.dart`:

```dart
import 'dart:convert';

import 'latest_version_io.dart';

/// Declarative source of a CLI's vendor-published latest version.
abstract interface class LatestVersionSource {
  Future<String?> latestVersion(LatestVersionIo io);
}

/// Global npm package, resolved with `npm view <package> version`.
final class NpmLatestVersionSource implements LatestVersionSource {
  const NpmLatestVersionSource(this.package);

  final String package;

  @override
  Future<String?> latestVersion(LatestVersionIo io) => io.npmView(package);
}

/// Vendor HTTP endpoint.
final class HttpLatestVersionSource implements LatestVersionSource {
  const HttpLatestVersionSource(this.uri, {this.jsonField});

  final Uri uri;

  /// Dotted JSON path (e.g. `version`, `release.version`). Null means the body
  /// is plain text and the first non-empty line is the version.
  final String? jsonField;

  @override
  Future<String?> latestVersion(LatestVersionIo io) async {
    final body = await io.httpGetText(uri);
    if (body == null) return null;
    if (jsonField == null) return _firstLine(body);
    return _jsonField(body, jsonField!);
  }

  static String? _firstLine(String body) {
    for (final line in const LineSplitter().convert(body)) {
      final trimmed = line.trim();
      if (trimmed.isNotEmpty) return trimmed;
    }
    return null;
  }

  static String? _jsonField(String body, String path) {
    try {
      Object? node = jsonDecode(body);
      for (final part in path.split('.')) {
        if (node is! Map<String, dynamic>) return null;
        node = node[part];
      }
      final text = node?.toString().trim() ?? '';
      return text.isEmpty ? null : text;
    } on FormatException {
      return null;
    }
  }
}

/// Constant version (registry-pinned or embedded adapters).
final class FixedLatestVersionSource implements LatestVersionSource {
  const FixedLatestVersionSource(this.version);

  final String version;

  @override
  Future<String?> latestVersion(LatestVersionIo io) async => version;
}

typedef LatestVersionLoader = Future<String?> Function();

/// Source backed by an in-process registry or other async lookup.
final class DelegateLatestVersionSource implements LatestVersionSource {
  const DelegateLatestVersionSource(this.load);

  final LatestVersionLoader load;

  @override
  Future<String?> latestVersion(LatestVersionIo io) => load();
}

/// First non-empty result from [sources].
final class CascadeLatestVersionSource implements LatestVersionSource {
  const CascadeLatestVersionSource(this.sources);

  final List<LatestVersionSource> sources;

  @override
  Future<String?> latestVersion(LatestVersionIo io) async {
    for (final source in sources) {
      final value = await source.latestVersion(io);
      if (value != null && value.trim().isNotEmpty) return value;
    }
    return null;
  }
}
```

- [ ] **Step 5: Export the new files**

In `client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart`, next to the other installer exports, add:

```dart
export 'src/installer/latest_version_io.dart';
export 'src/installer/latest_version_source.dart';
```

- [ ] **Step 6: Run the test to verify it passes**

Run:

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-api test/installer/latest_version_source_test.dart
```

Expected: PASS (9 tests).

- [ ] **Step 7: Commit**

```bash
git add client/packages/teampilot-agent-api/lib/src/installer/latest_version_io.dart \
  client/packages/teampilot-agent-api/lib/src/installer/latest_version_source.dart \
  client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart \
  client/packages/teampilot-agent-api/test/installer/latest_version_source_test.dart
git commit -m "feat(agent-api): add latest version source strategies"
```

---

### Task 2: `CliVersionProbe` implements `LatestVersionIo`

**Files:**
- Modify: `client/packages/teampilot-agent-api/lib/src/launch/cli_version_probe.dart`
- Modify: `client/lib/pages/config/cli_readiness_card.dart:145` (one-line caller update so the app still compiles)
- Test: `client/packages/teampilot-agent-api/test/launch/cli_version_probe_test.dart`

**Interfaces:**
- Consumes: `LatestVersionIo` from Task 1.
- Produces: `CliVersionProbe` implements `LatestVersionIo`; `HttpTextFetcher`; `defaultHttpTextFetcher`.

- [ ] **Step 1: Replace the failing tests**

Replace `latestNpm` tests in `client/packages/teampilot-agent-api/test/launch/cli_version_probe_test.dart` with:

```dart
  test('npmView reads npm view stdout', () async {
    final probe = CliVersionProbe(
      runner: (exe, args, {environment, stdoutEncoding, stderrEncoding}) async {
        expect(exe, 'npm');
        expect(args, ['view', '@anthropic-ai/claude-code', 'version']);
        return ProcessResult(0, 0, '2.2.0\n', '');
      },
    );
    expect(await probe.npmView('@anthropic-ai/claude-code'), '2.2.0');
  });

  test('npmView returns null on failure without throwing', () async {
    final probe = CliVersionProbe(
      runner: (exe, args, {environment, stdoutEncoding, stderrEncoding}) async {
        throw Exception('offline');
      },
    );
    expect(await probe.npmView('@anthropic-ai/claude-code'), isNull);
  });

  test('httpGetText returns the response body', () async {
    final probe = CliVersionProbe(
      httpText: (uri) async {
        expect(uri, Uri.parse('https://x.ai/cli/stable'));
        return '1.0.106\n';
      },
    );
    expect(
      await probe.httpGetText(Uri.parse('https://x.ai/cli/stable')),
      '1.0.106\n',
    );
  });

  test('httpGetText returns null on fetcher error', () async {
    final probe = CliVersionProbe(
      httpText: (uri) async => throw Exception('offline'),
    );
    expect(
      await probe.httpGetText(Uri.parse('https://x.ai/cli/stable')),
      isNull,
    );
  });

  test('httpGetText returns null on timeout', () async {
    final probe = CliVersionProbe(
      httpText: (uri) => Completer<String?>().future,
      httpTimeout: const Duration(milliseconds: 10),
    );
    expect(
      await probe.httpGetText(Uri.parse('https://x.ai/cli/stable')),
      isNull,
    );
  });
```

Add `import 'dart:async';` at the top of the test file (it already imports `dart:io`).

- [ ] **Step 2: Run the tests to verify they fail**

Run:

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-api test/launch/cli_version_probe_test.dart
```

Expected: FAIL — `npmView`, `httpText`, `httpTimeout`, `httpGetText` are undefined.

- [ ] **Step 3: Implement the probe**

Replace `client/packages/teampilot-agent-api/lib/src/launch/cli_version_probe.dart` with:

```dart
import 'dart:convert';
import 'dart:io';

import 'cli_tool_locator.dart';
import '../installer/latest_version_io.dart';

final _cliVersionToken = RegExp(
  r'(?:v)?(\d+\.\d+\.\d+(?:[-+][0-9A-Za-z.]+)?)',
  caseSensitive: false,
);

/// Version token from a CLI `--version` banner (`2.2.2`, not the package name).
String? cliVersionToken(String raw) {
  return _cliVersionToken.firstMatch(raw.trim())?.group(1);
}

typedef HttpTextFetcher = Future<String?> Function(Uri uri);

/// Production HTTP fetcher: GET [uri], 2xx body as UTF-8, null on any error.
Future<String?> defaultHttpTextFetcher(Uri uri) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  try {
    final request = await client.getUrl(uri);
    request.headers.set(HttpHeaders.userAgentHeader, 'teampilot');
    final response = await request.close();
    if (response.statusCode < 200 || response.statusCode >= 300) return null;
    return await response.transform(utf8.decoder).join();
  } on Object {
    return null;
  } finally {
    client.close(force: true);
  }
}

class CliVersionProbe implements LatestVersionIo {
  CliVersionProbe({
    ProcessRunner runner = cliToolDefaultProcessRun,
    HttpTextFetcher httpText = defaultHttpTextFetcher,
    Duration npmTimeout = const Duration(seconds: 10),
    Duration httpTimeout = const Duration(seconds: 6),
  }) : _runner = runner,
       _httpText = httpText,
       _npmTimeout = npmTimeout,
       _httpTimeout = httpTimeout;

  final ProcessRunner _runner;
  final HttpTextFetcher _httpText;
  final Duration _npmTimeout;
  final Duration _httpTimeout;

  Future<String?> installed(String absolutePath) async {
    if (absolutePath.isEmpty) return null;
    if (!absolutePath.contains('/') && !absolutePath.contains(r'\')) {
      return null;
    }
    try {
      final result = await _runner(absolutePath, const ['--version']);
      if (result.exitCode != 0) return null;
      final line = _firstTrimmedNonEmptyLine(result.stdout);
      if (line == null) return null;
      return cliVersionToken(line) ?? line;
    } on Object {
      return null;
    }
  }

  @override
  Future<String?> npmView(String package) async {
    try {
      final result = await _runner('npm', [
        'view',
        package,
        'version',
      ]).timeout(_npmTimeout);
      if (result.exitCode != 0) return null;
      return _firstTrimmedNonEmptyLine(result.stdout);
    } on Object {
      return null;
    }
  }

  @override
  Future<String?> httpGetText(Uri uri) async {
    try {
      return await _httpText(uri).timeout(_httpTimeout);
    } on Object {
      return null;
    }
  }

  String? _firstTrimmedNonEmptyLine(Object? stdout) {
    final text = stdout?.toString() ?? '';
    for (final line in const LineSplitter().convert(text)) {
      final trimmed = line.trim();
      if (trimmed.isNotEmpty) return trimmed;
    }
    return null;
  }
}
```

- [ ] **Step 4: Update the existing callers**

`latestNpm` has two callers in `client/lib/pages/config/cli_readiness_card.dart`. Change both:

```dart
// in _refreshLatest
final latest = await _probe.npmView(npm.npmPackage);
```

```dart
// in _adapterLatest
return _probe.npmView(adapter.npmPackage);
```

- [ ] **Step 5: Run the tests to verify they pass**

Run:

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-api test/launch/cli_version_probe_test.dart
```

Expected: PASS (9 tests).

- [ ] **Step 6: Commit**

```bash
git add client/packages/teampilot-agent-api/lib/src/launch/cli_version_probe.dart \
  client/packages/teampilot-agent-api/test/launch/cli_version_probe_test.dart \
  client/lib/pages/config/cli_readiness_card.dart
git commit -m "feat(agent-api): make CliVersionProbe the latest version IO"
```

---

### Task 3: Capability contract, npm installer, and adapter sources

**Files:**
- Create: `client/packages/teampilot-agent-api/lib/src/capabilities/cli_latest_version_capability.dart`
- Modify: `client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart`
- Modify: `client/packages/teampilot-agent-api/lib/src/installer/acp_adapter_installer.dart`
- Modify: `client/packages/teampilot-agent-api/lib/src/installer/npm_installer_capability.dart`
- Modify: `client/packages/teampilot-agents/teampilot-agent-claude/lib/src/capabilities/acp_adapter_installer.dart`
- Modify: `client/packages/teampilot-agents/teampilot-agent-codex/lib/src/capabilities/acp_adapter_installer.dart`
- Modify: `client/packages/teampilot-agents/teampilot-agent-antigravity/lib/src/capabilities/acp_adapter_installer.dart`
- Modify: `client/packages/teampilot-agents/teampilot-agent-doubao/lib/src/capabilities/acp_adapter_installer.dart`
- Modify tests/fakes:
  - `client/packages/teampilot-agents/teampilot-agent-claude/test/claude_acp_adapter_installer_test.dart`
  - `client/packages/teampilot-agents/teampilot-agent-claude/test/claude_agent_descriptor_test.dart`
  - `client/packages/teampilot-agents/teampilot-agent-codex/test/codex_acp_adapter_installer_test.dart`
  - `client/packages/teampilot-agents/teampilot-agent-codex/test/codex_agent_descriptor_test.dart`
  - `client/packages/teampilot-agents/teampilot-agent-antigravity/test/antigravity_agent_descriptor_test.dart`
  - `client/test/services/cli/antigravity/antigravity_acp_adapter_test.dart`
  - `client/test/app/agent_catalog/acp_adapter_installer_test.dart`
  - `client/test/services/cli/cli_installer_service_task_plane_test.dart`
  - `client/test/services/cli/acp_adapter_discovery_test.dart`

**Interfaces:**
- Consumes: `LatestVersionSource`, `NpmLatestVersionSource`, `FixedLatestVersionSource`, `DelegateLatestVersionSource`, `CascadeLatestVersionSource`.
- Produces: `CliLatestVersionCapability.latestVersionSource`; `AcpAdapterInstaller.latestVersionSource`; `NpmInstallerCapability` implements `CliLatestVersionCapability`.

- [ ] **Step 1: Add the capability**

Create `client/packages/teampilot-agent-api/lib/src/capabilities/cli_latest_version_capability.dart`:

```dart
import '../agent_capability.dart';
import '../installer/latest_version_source.dart';

/// Optional: the CLI knows where its vendor publishes the latest version.
abstract interface class CliLatestVersionCapability
    implements AgentCapability {
  LatestVersionSource get latestVersionSource;
}
```

Export it in `client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart`:

```dart
export 'src/capabilities/cli_latest_version_capability.dart';
```

- [ ] **Step 2: Replace the adapter contract**

In `client/packages/teampilot-agent-api/lib/src/installer/acp_adapter_installer.dart`, replace:

```dart
  Future<String?> latestVersion();
```

with:

```dart
  /// Where the adapter's published latest version comes from.
  LatestVersionSource get latestVersionSource;
```

- [ ] **Step 3: Wire `NpmInstallerCapability`**

In `client/packages/teampilot-agent-api/lib/src/installer/npm_installer_capability.dart`:

Change the declaration to:

```dart
abstract class NpmInstallerCapability
    implements AcpAdapterInstaller, CliLatestVersionCapability {
```

Replace the `latestVersion()` override with:

```dart
  @override
  LatestVersionSource get latestVersionSource =>
      NpmLatestVersionSource(npmPackage);
```

- [ ] **Step 4: Wire the four adapter installers**

Claude (`teampilot-agent-claude/lib/src/capabilities/acp_adapter_installer.dart`) — replace `latestVersion()` with:

```dart
  @override
  LatestVersionSource get latestVersionSource => CascadeLatestVersionSource([
    DelegateLatestVersionSource(
      () async => (await releases?.releaseFor(registryId))?.version,
    ),
    const NpmLatestVersionSource(package),
  ]);
```

Codex (`teampilot-agent-codex/lib/src/capabilities/acp_adapter_installer.dart`) — replace `latestVersion()` with:

```dart
  @override
  LatestVersionSource get latestVersionSource => CascadeLatestVersionSource([
    DelegateLatestVersionSource(
      () async => (await releases?.releaseFor(registryId))?.version,
    ),
    const NpmLatestVersionSource(package),
  ]);
```

Antigravity (`teampilot-agent-antigravity/lib/src/capabilities/acp_adapter_installer.dart`) — replace `latestVersion()` with:

```dart
  @override
  LatestVersionSource get latestVersionSource => CascadeLatestVersionSource([
    DelegateLatestVersionSource(
      () async => (await releases?.releaseFor(registryId))?.version,
    ),
    const FixedLatestVersionSource(antigravityAcpVersion),
  ]);
```

Doubao (`teampilot-agent-doubao/lib/src/capabilities/acp_adapter_installer.dart`) — replace `latestVersion()` with:

```dart
  @override
  LatestVersionSource get latestVersionSource =>
      const FixedLatestVersionSource('1');
```

- [ ] **Step 5: Update adapter tests**

In each test file listed below, add this helper at the bottom (six files call
`latestVersion`; the descriptor tests need it too):

```dart
final class _NullIo implements LatestVersionIo {
  const _NullIo();

  @override
  Future<String?> npmView(String package) async => null;

  @override
  Future<String?> httpGetText(Uri uri) async => null;
}
```

Replace every `installer.latestVersion()` call with:

```dart
await installer.latestVersionSource.latestVersion(const _NullIo())
```

Apply to:
- `claude_acp_adapter_installer_test.dart` (4 call sites)
- `claude_agent_descriptor_test.dart:85`
- `codex_acp_adapter_installer_test.dart` (4 call sites)
- `codex_agent_descriptor_test.dart:181`
- `antigravity_acp_adapter_test.dart` (3 call sites)
- `acp_adapter_installer_test.dart:14`

These files use restricted `show` imports. Extend them:

- `claude_agent_descriptor_test.dart`: add `LatestVersionIo` to the `show` list.
- `codex_agent_descriptor_test.dart`: add `LatestVersionIo` to the `show` list.
- `antigravity_agent_descriptor_test.dart`: add `LatestVersionSource` and `FixedLatestVersionSource` to the `show` list.

For the three fake implementations of `AcpAdapterInstaller`, add:

```dart
  @override
  LatestVersionSource get latestVersionSource =>
      const FixedLatestVersionSource('1');
```

Apply to:
- `client/test/services/cli/cli_installer_service_task_plane_test.dart` (`_FakeAdapter`)
- `client/test/services/cli/acp_adapter_discovery_test.dart` (`_FakeAdapterInstaller`)
- `client/packages/teampilot-agents/teampilot-agent-antigravity/test/antigravity_agent_descriptor_test.dart` (fake at line 258)

- [ ] **Step 6: Run the tests to verify they pass**

Run:

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-claude test/claude_acp_adapter_installer_test.dart test/claude_agent_descriptor_test.dart
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-codex test/codex_acp_adapter_installer_test.dart test/codex_agent_descriptor_test.dart
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-antigravity test/antigravity_agent_descriptor_test.dart
cd client && dart run tool/run_tests.dart test/app/agent_catalog/acp_adapter_installer_test.dart test/services/cli/antigravity/antigravity_acp_adapter_test.dart
```

Expected: all PASS.

- [ ] **Step 7: Commit**

```bash
git add \
  client/packages/teampilot-agent-api/lib/src/capabilities/cli_latest_version_capability.dart \
  client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart \
  client/packages/teampilot-agent-api/lib/src/installer/acp_adapter_installer.dart \
  client/packages/teampilot-agent-api/lib/src/installer/npm_installer_capability.dart \
  client/packages/teampilot-agents/teampilot-agent-claude/lib/src/capabilities/acp_adapter_installer.dart \
  client/packages/teampilot-agents/teampilot-agent-claude/test/claude_acp_adapter_installer_test.dart \
  client/packages/teampilot-agents/teampilot-agent-claude/test/claude_agent_descriptor_test.dart \
  client/packages/teampilot-agents/teampilot-agent-codex/lib/src/capabilities/acp_adapter_installer.dart \
  client/packages/teampilot-agents/teampilot-agent-codex/test/codex_acp_adapter_installer_test.dart \
  client/packages/teampilot-agents/teampilot-agent-codex/test/codex_agent_descriptor_test.dart \
  client/packages/teampilot-agents/teampilot-agent-antigravity/lib/src/capabilities/acp_adapter_installer.dart \
  client/packages/teampilot-agents/teampilot-agent-antigravity/test/antigravity_agent_descriptor_test.dart \
  client/packages/teampilot-agents/teampilot-agent-doubao/lib/src/capabilities/acp_adapter_installer.dart \
  client/test/services/cli/antigravity/antigravity_acp_adapter_test.dart \
  client/test/app/agent_catalog/acp_adapter_installer_test.dart \
  client/test/services/cli/cli_installer_service_task_plane_test.dart \
  client/test/services/cli/acp_adapter_discovery_test.dart
git commit -m "feat(agent-api): replace adapter latestVersion with version sources"
```

---

### Task 4: Wire Grok, OpenCode, and Qoder CLI CN

**Files:**
- Modify: `client/packages/teampilot-agents/teampilot-agent-grok/lib/src/capabilities/executable.dart`
- Modify: `client/packages/teampilot-agents/teampilot-agent-opencode/lib/src/capabilities/executable.dart`
- Modify: `client/packages/teampilot-agents/teampilot-agent-qoder/lib/src/capabilities/executable_cn.dart`
- Create: `client/packages/teampilot-agents/teampilot-agent-grok/test/grok_executable_test.dart`
- Modify: `client/packages/teampilot-agents/teampilot-agent-opencode/test/opencode_locate_remote_test.dart`
- Modify: `client/packages/teampilot-agents/teampilot-agent-qoder/test/qoder_cn_executable_test.dart`

**Interfaces:**
- Consumes: `CliLatestVersionCapability`, `HttpLatestVersionSource`.
- Produces: each executable capability also exposes `latestVersionSource`.

- [ ] **Step 1: Write the failing tests**

Create `client/packages/teampilot-agents/teampilot-agent-grok/test/grok_executable_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_grok/teampilot_agent_grok.dart';

void main() {
  test('Grok latest version source is the official stable channel', () {
    final source = const GrokExecutableCapability().latestVersionSource;
    expect(source, isA<HttpLatestVersionSource>());
    final http = source as HttpLatestVersionSource;
    expect(http.uri.toString(), 'https://x.ai/cli/stable');
    expect(http.jsonField, isNull);
  });
}
```

Add to `client/packages/teampilot-agents/teampilot-agent-opencode/test/opencode_locate_remote_test.dart` inside `main()`:

```dart
  test('OpenCode latest version source is the update API', () {
    final source = capability.latestVersionSource;
    expect(source, isA<HttpLatestVersionSource>());
    final http = source as HttpLatestVersionSource;
    expect(
      http.uri.toString(),
      'https://opencode.ai/update/api/latest/cli/opencode',
    );
    expect(http.jsonField, 'version');
  });
```

Add to `client/packages/teampilot-agents/teampilot-agent-qoder/test/qoder_cn_executable_test.dart` inside `main()`:

```dart
  test('Qoder CN latest version source is the CN release manifest', () {
    final source = const QoderCnExecutableCapability().latestVersionSource;
    expect(source, isA<HttpLatestVersionSource>());
    final http = source as HttpLatestVersionSource;
    expect(
      http.uri.toString(),
      'https://static.qoder.com.cn/qoder-cli-cn/channels/manifest.json',
    );
    expect(http.jsonField, 'latest');
  });
```

- [ ] **Step 2: Run the tests to verify they fail**

Run:

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-grok test/grok_executable_test.dart
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-opencode test/opencode_locate_remote_test.dart
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-qoder test/qoder_cn_executable_test.dart
```

Expected: FAIL — `latestVersionSource` is not defined on the capabilities.

- [ ] **Step 3: Implement Grok**

In `client/packages/teampilot-agents/teampilot-agent-grok/lib/src/capabilities/executable.dart`, add `CliLatestVersionCapability` to the `implements` list and add:

```dart
  static final _stableChannel = Uri.parse('https://x.ai/cli/stable');

  @override
  LatestVersionSource get latestVersionSource =>
      HttpLatestVersionSource(_stableChannel);
```

- [ ] **Step 4: Implement OpenCode**

In `client/packages/teampilot-agents/teampilot-agent-opencode/lib/src/capabilities/executable.dart`, add `CliLatestVersionCapability` to the `implements` list and add:

```dart
  static final _updateApi = Uri.parse(
    'https://opencode.ai/update/api/latest/cli/opencode',
  );

  @override
  LatestVersionSource get latestVersionSource =>
      HttpLatestVersionSource(_updateApi, jsonField: 'version');
```

- [ ] **Step 5: Implement Qoder CLI CN**

In `client/packages/teampilot-agents/teampilot-agent-qoder/lib/src/capabilities/executable_cn.dart`, add `CliLatestVersionCapability` to the `implements` list and add:

```dart
  static final _releaseManifest = Uri.parse(
    'https://static.qoder.com.cn/qoder-cli-cn/channels/manifest.json',
  );

  @override
  LatestVersionSource get latestVersionSource =>
      HttpLatestVersionSource(_releaseManifest, jsonField: 'latest');
```

- [ ] **Step 6: Run the tests to verify they pass**

Run the same three commands as Step 2. Expected: PASS.

- [ ] **Step 7: Commit**

```bash
git add \
  client/packages/teampilot-agents/teampilot-agent-grok/lib/src/capabilities/executable.dart \
  client/packages/teampilot-agents/teampilot-agent-grok/test/grok_executable_test.dart \
  client/packages/teampilot-agents/teampilot-agent-opencode/lib/src/capabilities/executable.dart \
  client/packages/teampilot-agents/teampilot-agent-opencode/test/opencode_locate_remote_test.dart \
  client/packages/teampilot-agents/teampilot-agent-qoder/lib/src/capabilities/executable_cn.dart \
  client/packages/teampilot-agents/teampilot-agent-qoder/test/qoder_cn_executable_test.dart
git commit -m "feat(agents): add latest version sources for grok, opencode, qoder-cn"
```

---

### Task 5: Readiness card uses version sources (local)

**Files:**
- Modify: `client/lib/pages/config/cli_readiness_card.dart`
- Modify: `client/test/pages/config/cli_config_section_test.dart`

**Interfaces:**
- Consumes: `CliLatestVersionCapability`, `LatestVersionSource`, `CliVersionProbe` as `LatestVersionIo`.
- Produces: `isVersionUpdateAvailable` (renamed from `isNpmUpdate`).

- [ ] **Step 1: Update the card tests first**

In `client/test/pages/config/cli_config_section_test.dart`:

1. Rename the test `'isNpmUpdate is string inequality, not semver'` to `'isVersionUpdateAvailable is string inequality, not semver'` and replace every `isNpmUpdate(` call with `isVersionUpdateAvailable(`.
2. Add `httpText: (uri) async => null,` to `_silentProbe()`.
3. Add a `CliVersionProbe? versionProbe` parameter to `_wrapCard` and pass `versionProbe ?? _silentProbe()` to `CliReadinessCard`.
4. Add this test:

```dart
  testWidgets('non-npm CLI shows Upgrade from its version source', (
    tester,
  ) async {
    final cubit = await _makeCubit(
      locatedExecutables: {const AgentId('grok'): '/usr/local/bin/grok'},
    );
    addTearDown(cubit.close);
    cubit.mergeBinaryVersion(
      cli: const AgentId('grok'),
      kind: CliBinaryKind.cli,
      installed: '1.0.106',
    );

    await tester.pumpWidget(
      _wrapCard(
        cubit,
        cli: const AgentId('grok'),
        versionProbe: CliVersionProbe(
          runner: (exe, args, {environment, stdoutEncoding, stderrEncoding}) async {
            throw StateError('installed version is pre-merged');
          },
          httpText: (uri) async => '1.0.107',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(AppKeys.cliUpgradeButtonFor(const AgentId('grok'))),
      findsOneWidget,
    );
  });
```

- [ ] **Step 2: Run the tests to verify they fail**

Run:

```bash
cd client && dart run tool/run_tests.dart test/pages/config/cli_config_section_test.dart
```

Expected: FAIL — `isVersionUpdateAvailable` is undefined; the Grok card has no Upgrade button.

- [ ] **Step 3: Rename the comparison helper**

In `client/lib/pages/config/cli_readiness_card.dart`, rename:

```dart
bool isNpmUpdate({required String? installed, required String? latest}) {
```

to:

```dart
bool isVersionUpdateAvailable({required String? installed, required String? latest}) {
```

Keep the body unchanged.

- [ ] **Step 4: Replace npm-gated latest refresh**

Delete `_npmInstaller` and `_adapterLatest` from `_CliReadinessCardState`.

Replace `_refreshLatest()` with:

```dart
  Future<void> _refreshLatest() async {
    final cliSource = _registry
        .capability<CliLatestVersionCapability>(widget.cli)
        ?.latestVersionSource;
    if (cliSource != null) {
      final latest = await cliSource.latestVersion(_probe);
      if (!mounted) return;
      if (latest != null) {
        widget.cubit.mergeBinaryVersion(
          cli: widget.cli,
          kind: CliBinaryKind.cli,
          latest: latest,
        );
      }
    }
    final adapterSource = _settings?.adapterInstaller?.latestVersionSource;
    if (adapterSource != null) {
      final latest = await adapterSource.latestVersion(_probe);
      if (!mounted) return;
      if (latest != null) {
        widget.cubit.mergeBinaryVersion(
          cli: widget.cli,
          kind: CliBinaryKind.adapter,
          latest: latest,
        );
      }
    }
  }
```

- [ ] **Step 5: Replace the update gates**

In `_buildCard`, replace:

```dart
    final cliUpdate =
        _npmInstaller(exec) != null &&
        isNpmUpdate(
          installed: cubit.installedVersion(widget.cli, CliBinaryKind.cli),
          latest: cubit.latestVersion(widget.cli, CliBinaryKind.cli),
        );
    final adapterUpdate =
        _separateAdapter &&
        isNpmUpdate(
          installed: cubit.installedVersion(widget.cli, CliBinaryKind.adapter),
          latest: cubit.latestVersion(widget.cli, CliBinaryKind.adapter),
        );
```

with:

```dart
    final cliUpdate = isVersionUpdateAvailable(
      installed: cubit.installedVersion(widget.cli, CliBinaryKind.cli),
      latest: cubit.latestVersion(widget.cli, CliBinaryKind.cli),
    );
    final adapterUpdate =
        _separateAdapter &&
        isVersionUpdateAvailable(
          installed: cubit.installedVersion(widget.cli, CliBinaryKind.adapter),
          latest: cubit.latestVersion(widget.cli, CliBinaryKind.adapter),
        );
```

- [ ] **Step 6: Run the tests to verify they pass**

Run:

```bash
cd client && dart run tool/run_tests.dart test/pages/config/cli_config_section_test.dart
```

Expected: PASS, including the new Grok upgrade test.

- [ ] **Step 7: Commit**

```bash
git add client/lib/pages/config/cli_readiness_card.dart \
  client/test/pages/config/cli_config_section_test.dart
git commit -m "feat(cli): resolve CLI upgrades from version sources"
```

---

### Task 6: Remote installed-version probe

**Files:**
- Modify: `client/lib/services/remote/remote_cli_readiness.dart`
- Test: `client/test/services/remote/remote_cli_readiness_version_test.dart`
- Modify: `client/test/pages/config/cli_config_section_test.dart` (fake `probe` signature only)

**Interfaces:**
- Consumes: `CliVersionProbe`-compatible `cliVersionToken`.
- Produces: `RemoteCliReady.version`; `probe(..., includeVersion)`; `locate(..., includeVersion)`.

- [ ] **Step 1: Write the failing test**

Create `client/test/services/remote/remote_cli_readiness_version_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/services/remote/remote_cli_readiness.dart';
import 'package:teampilot/services/ssh/ssh_client_factory.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

void main() {
  const target = RuntimeTarget(id: 'ssh:host-a', label: 'host');

  RemoteCliReadinessService build({
    required SshCommandRunner run,
    required String overridePath,
  }) {
    return RemoteCliReadinessService(
      registry: AgentCatalog.instance,
      sshClientFactory: _ThrowingSshClientFactory(),
      profileById: (id) => id == 'host-a'
          ? const SshProfile(
              id: 'host-a',
              name: 'host',
              host: 'host',
              username: 'u',
            )
          : null,
      cliPathOverride: (_, __) async => overridePath,
      setCliPathOverride: (_, __, ___) async {},
      remoteRunnerFor: (_, {required includeStderr}) => run,
    );
  }

  test('probe(includeVersion: true) returns the remote version token', () async {
    final commands = <String>[];
    final service = build(
      overridePath: '/home/u/.local/bin/grok',
      run: (command) async {
        commands.add(command);
        return const SshCommandResult(exitCode: 0, stdout: 'grok 1.0.106\n');
      },
    );

    final result = await service.probe(
      target: target,
      cli: const AgentId('grok'),
      includeVersion: true,
    );

    expect(result, isA<RemoteCliReady>());
    expect((result as RemoteCliReady).version, '1.0.106');
    expect(commands, ["'/home/u/.local/bin/grok' --version"]);
  });

  test('probe(includeVersion: true) keeps the path when --version fails', () async {
    final service = build(
      overridePath: '/home/u/.local/bin/grok',
      run: (_) async => const SshCommandResult(exitCode: 1, stdout: ''),
    );

    final result = await service.probe(
      target: target,
      cli: const AgentId('grok'),
      includeVersion: true,
    );

    expect(result, isA<RemoteCliReady>());
    expect((result as RemoteCliReady).version, isNull);
  });

  test('probe(includeVersion: false) does not run --version', () async {
    final commands = <String>[];
    final service = build(
      overridePath: '/home/u/.local/bin/grok',
      run: (command) async {
        commands.add(command);
        return const SshCommandResult(exitCode: 0, stdout: '');
      },
    );

    await service.probe(target: target, cli: const AgentId('grok'));

    expect(commands, isEmpty);
  });
}

final class _ThrowingSshClientFactory implements SshClientFactory {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run:

```bash
cd client && dart run tool/run_tests.dart test/services/remote/remote_cli_readiness_version_test.dart
```

Expected: FAIL — `includeVersion` and `RemoteCliReady.version` are undefined.

- [ ] **Step 3: Add the version field**

In `client/lib/services/remote/remote_cli_readiness.dart`, change `RemoteCliReady` to:

```dart
final class RemoteCliReady extends RemoteCliReadiness {
  const RemoteCliReady({
    required super.targetId,
    required super.cli,
    required this.path,
    this.version,
  });

  final String path;

  /// Installed version when the caller asked for it; null when unknown.
  final String? version;
}
```

- [ ] **Step 4: Add `includeVersion` and the helper**

Change `probe` to:

```dart
  Future<RemoteCliReadiness> probe({
    required RuntimeTarget target,
    required AgentId cli,
    CliBinaryKind kind = CliBinaryKind.cli,
    bool includeVersion = false,
  }) async {
    if (!usesSshTransport(target.kind)) {
      throw ArgumentError(
        'probe requires an SSH transport target, got ${target.id}',
      );
    }
    try {
      final path = kind == CliBinaryKind.adapter
          ? await _locateAdapter(target: target, cli: cli)
          : await _locateCli(target: target, cli: cli);
      if (path == null) {
        return RemoteCliMissing(targetId: target.id, cli: cli);
      }
      return _readyWithVersion(
        target: target,
        cli: cli,
        path: path,
        includeVersion: includeVersion,
      );
    } on Object catch (e, st) {
      final message = remoteCliFailureMessage(e);
      if (isSshProfileDown(e)) {
        appLogger.d(
          '[remote-cli] probe waiting for home transport '
          'target=${target.id} cli=${cli.value} kind=${kind.name}',
          error: e,
          stackTrace: st,
        );
      } else {
        appLogger.w(
          '[remote-cli] probe failed target=${target.id} cli=${cli.value} '
          'kind=${kind.name}: $message',
          error: e,
          stackTrace: st,
        );
      }
      return RemoteCliFailed(targetId: target.id, cli: cli, message: message);
    }
  }
```

Change `locate` to accept `bool includeVersion = false` and return:

```dart
      return _readyWithVersion(
        target: target,
        cli: cli,
        path: path,
        includeVersion: includeVersion,
      );
```

instead of `RemoteCliReady(...)`.

- [ ] **Step 5: Add the probe helpers**

At the end of the class, before `_locateCli`, add:

```dart
  Future<RemoteCliReady> _readyWithVersion({
    required RuntimeTarget target,
    required AgentId cli,
    required String path,
    required bool includeVersion,
  }) async {
    return RemoteCliReady(
      targetId: target.id,
      cli: cli,
      path: path,
      version: includeVersion
          ? await _probeVersion(target: target, path: path)
          : null,
    );
  }

  Future<String?> _probeVersion({
    required RuntimeTarget target,
    required String path,
  }) async {
    final profile = profileById(target.sshProfileId ?? '');
    if (profile == null) return null;
    try {
      final run = await _runnerFor(profile, includeStderr: false);
      final result = await run('${_shellQuote(path)} --version');
      if (result.exitCode != 0) return null;
      final line = result.stdout
          .split('\n')
          .map((value) => value.trim())
          .firstWhere((value) => value.isNotEmpty, orElse: () => '');
      if (line.isEmpty) return null;
      return cliVersionToken(line) ?? line;
    } on Object {
      return null;
    }
  }
```

Add this top-level helper near `remoteCliFailureMessage`:

```dart
String _shellQuote(String value) => "'${value.replaceAll("'", "'\\''")}'";
```

- [ ] **Step 6: Update the fake probe signature**

In `client/test/pages/config/cli_config_section_test.dart`, add `bool includeVersion = false,` to `_FakeRemoteReadiness.probe` and pass it through:

```dart
  @override
  Future<RemoteCliReadiness> probe({
    required RuntimeTarget target,
    required AgentId cli,
    CliBinaryKind kind = CliBinaryKind.cli,
    bool includeVersion = false,
  }) async {
    probedKinds.add(kind);
    probedVersions.add(includeVersion);
    return RemoteCliReady(
      targetId: target.id,
      cli: cli,
      path: kind == CliBinaryKind.adapter
          ? '/home/u/.local/bin/claude-agent-acp'
          : '/home/u/.local/bin/${cli.value}',
      version: includeVersion ? '1.0.0' : null,
    );
  }
```

Add `final probedVersions = <bool>[];` next to `probedKinds`.

- [ ] **Step 7: Run the tests to verify they pass**

Run:

```bash
cd client && dart run tool/run_tests.dart test/services/remote/remote_cli_readiness_version_test.dart
cd client && dart run tool/run_tests.dart test/pages/config/cli_config_section_test.dart
```

Expected: PASS.

- [ ] **Step 8: Commit**

```bash
git add client/lib/services/remote/remote_cli_readiness.dart \
  client/test/services/remote/remote_cli_readiness_version_test.dart \
  client/test/pages/config/cli_config_section_test.dart
git commit -m "feat(remote): probe installed CLI versions over SSH"
```

---

### Task 7: Readiness card remote state and upgrade refresh

**Files:**
- Modify: `client/lib/pages/config/cli_readiness_card.dart`
- Modify: `client/test/pages/config/cli_config_section_test.dart`

**Interfaces:**
- Consumes: `RemoteCliReady.version`, `probe(includeVersion: true)`, `locate(includeVersion: true)`.
- Produces: remote CLI and adapter version state; remote upgrade refresh.

- [ ] **Step 1: Add the failing remote test**

In `client/test/pages/config/cli_config_section_test.dart`:

1. Add `AgentId cli = const AgentId('claude')` and `CliVersionProbe? versionProbe` parameters to `_wrapCardRemote`; pass `cli: cli` and `versionProbe: versionProbe ?? _silentProbe()` to `CliReadinessCard`.
2. Add this test after the existing remote adapter test:

```dart
  testWidgets('remote: non-npm CLI Upgrade uses the host version', (
    tester,
  ) async {
    final cubit = await _makeCubit();
    addTearDown(cubit.close);
    cubit.mergeBinaryVersion(
      cli: const AgentId('grok'),
      kind: CliBinaryKind.cli,
      latest: '1.0.107',
    );

    const profile = SshProfile(
      id: 'host-a',
      name: 'host',
      host: 'host',
      username: 'u',
    );
    final sshProfileCubit = _MockSshProfileCubit();
    when(() => sshProfileCubit.state).thenReturn(
      const SshProfileState(profiles: [profile], selectedProfileId: 'host-a'),
    );
    when(
      () => sshProfileCubit.stream,
    ).thenAnswer((_) => const Stream.empty());

    final readiness = _FakeRemoteReadiness();

    await tester.pumpWidget(
      _wrapCardRemote(
        cubit,
        cli: const AgentId('grok'),
        sshProfileCubit: sshProfileCubit,
        readiness: readiness,
      ),
    );
    await tester.pumpAndSettle();

    expect(readiness.probedVersions, contains(true));
    expect(
      find.byKey(AppKeys.cliUpgradeButtonFor(const AgentId('grok'))),
      findsOneWidget,
    );
  });
```

- [ ] **Step 2: Run the test to verify it fails**

Run:

```bash
cd client && dart run tool/run_tests.dart test/pages/config/cli_config_section_test.dart
```

Expected: FAIL — the remote card never probes the CLI version, so no Upgrade appears.

- [ ] **Step 3: Add remote CLI and adapter version state**

In `_CliReadinessCardState`, add:

```dart
  bool? _remoteCliKnown;
  String _remoteCliPath = '';
  String? _remoteCliVersion;
  String? _remoteAdapterVersion;
```

Rename `_remoteAdapterScope` to `_remoteScope` and update every call site (`_refreshRemoteAdapter`, `_locateAdapter`, `_resetAdapterPath`, `_installOrUpgradeAdapter`, `_buildAcpAdapterRow`).

- [ ] **Step 4: Refresh CLI and adapter versions in remote mode**

Replace the remote branch of `didChangeDependencies` with:

```dart
    final profile = remoteSshProfileFromContext(context);
    if (profile == null) return;
    final targetId = mode.isTermuxMode
        ? RuntimeTarget.termuxDefaultId
        : 'ssh:${profile.id}';
    if (targetId == _remoteTargetId) return;
    _remoteTargetId = targetId;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_refreshLatest());
      unawaited(_refreshRemoteCli());
      if (_separateAdapter) unawaited(_refreshRemoteAdapter());
    });
```

Add `_refreshRemoteCli` next to `_refreshRemoteAdapter`:

```dart
  Future<void> _refreshRemoteCli() async {
    final scope = _remoteScope();
    if (scope == null) return;
    final result = await scope.readiness.probe(
      target: scope.target,
      cli: widget.cli,
      includeVersion: true,
    );
    if (!mounted) return;
    setState(() {
      _remoteCliKnown = result is RemoteCliReady;
      if (result is RemoteCliReady) {
        _remoteCliPath = result.path;
        _remoteCliVersion = result.version;
      } else {
        _remoteCliVersion = null;
      }
    });
  }
```

In `_refreshRemoteAdapter`, pass `includeVersion: true` and store the version:

```dart
    final result = await scope.readiness.probe(
      target: scope.target,
      cli: widget.cli,
      kind: CliBinaryKind.adapter,
      includeVersion: true,
    );
```

and inside `setState`:

```dart
      _remoteAdapterVersion = result is RemoteCliReady ? result.version : null;
```

- [ ] **Step 5: Use remote versions in `_buildCard`**

Replace this block (post-Task 5):

```dart
    final cliKnown = cubit.hasKnownCliExecutable(widget.cli);
    final isRemote = context.select<ConnectionModeService, bool>(
      (service) => service.isRemoteWorkPlane,
    );
    final adapterKnown = isRemote
        ? (_remoteAdapterKnown ?? _looksAbsolute(_remoteAdapterPath))
        : cubit.hasKnownAcpAdapter(widget.cli);
    final cliUpdate = isVersionUpdateAvailable(
      installed: cubit.installedVersion(widget.cli, CliBinaryKind.cli),
      latest: cubit.latestVersion(widget.cli, CliBinaryKind.cli),
    );
    final adapterUpdate =
        _separateAdapter &&
        isVersionUpdateAvailable(
          installed: cubit.installedVersion(widget.cli, CliBinaryKind.adapter),
          latest: cubit.latestVersion(widget.cli, CliBinaryKind.adapter),
        );
    final kind = readinessChip(
      cliKnown: cliKnown,
      needsAdapter: _separateAdapter,
      adapterKnown: adapterKnown,
      cliUpdate: cliUpdate,
      adapterUpdate: adapterUpdate,
    );
    final chipLabel = switch (kind) {
      CliReadinessChipKind.ready => l10n.cli.readinessReady,
      CliReadinessChipKind.updateAvailable => l10n.cli.readinessUpdateAvailable,
      CliReadinessChipKind.needsSetup => l10n.cli.readinessNeedsSetup,
    };
    final userPath = cubit.configuredExecutablePath(widget.cli).trim();
    final cliVersion = displayCliVersion(
      cubit.installedVersion(widget.cli, CliBinaryKind.cli),
      l10n.cli.readinessVersionUnknown,
    );
```

with:

```dart
    final isRemote = context.select<ConnectionModeService, bool>(
      (service) => service.isRemoteWorkPlane,
    );
    final cliKnown = isRemote
        ? (_remoteCliKnown ?? cubit.hasKnownCliExecutable(widget.cli))
        : cubit.hasKnownCliExecutable(widget.cli);
    final adapterKnown = isRemote
        ? (_remoteAdapterKnown ?? _looksAbsolute(_remoteAdapterPath))
        : cubit.hasKnownAcpAdapter(widget.cli);
    final installedCliVersion = isRemote
        ? _remoteCliVersion
        : cubit.installedVersion(widget.cli, CliBinaryKind.cli);
    final installedAdapterVersion = isRemote
        ? _remoteAdapterVersion
        : cubit.installedVersion(widget.cli, CliBinaryKind.adapter);
    final cliUpdate = isVersionUpdateAvailable(
      installed: installedCliVersion,
      latest: cubit.latestVersion(widget.cli, CliBinaryKind.cli),
    );
    final adapterUpdate =
        _separateAdapter &&
        isVersionUpdateAvailable(
          installed: installedAdapterVersion,
          latest: cubit.latestVersion(widget.cli, CliBinaryKind.adapter),
        );
    final kind = readinessChip(
      cliKnown: cliKnown,
      needsAdapter: _separateAdapter,
      adapterKnown: adapterKnown,
      cliUpdate: cliUpdate,
      adapterUpdate: adapterUpdate,
    );
    final chipLabel = switch (kind) {
      CliReadinessChipKind.ready => l10n.cli.readinessReady,
      CliReadinessChipKind.updateAvailable => l10n.cli.readinessUpdateAvailable,
      CliReadinessChipKind.needsSetup => l10n.cli.readinessNeedsSetup,
    };
    final userPath = isRemote
        ? _remoteCliPath
        : cubit.configuredExecutablePath(widget.cli).trim();
    final cliVersion = displayCliVersion(
      installedCliVersion,
      l10n.cli.readinessVersionUnknown,
    );
```

In `_buildAcpAdapterRow`, change the adapter version source to:

```dart
    final adapterVersion = displayCliVersion(
      remote
          ? _remoteAdapterVersion
          : cubit.installedVersion(widget.cli, CliBinaryKind.adapter),
      l10n.cli.readinessVersionUnknown,
    );
```

- [ ] **Step 6: Persist remote paths through the target override**

In the CLI path row, set:

```dart
            storedPath: userPath,
            discoveredPath: isRemote
                ? ''
                : cubit.discoveredExecutablePath(widget.cli),
            version: cliVersion,
            onPersist: (value) async {
              final scope = _remoteScope();
              if (scope != null) {
                await scope.readiness.setCliPathOverride(
                  scope.target.id,
                  widget.cli.value,
                  value,
                );
                if (!mounted) return;
                setState(() {
                  _remoteCliPath = value.trim();
                  _remoteCliKnown = _looksAbsolute(_remoteCliPath);
                });
                return;
              }
              await cubit.setCliExecutablePathFor(widget.cli, value);
            },
```

- [ ] **Step 7: Refresh remote state after locate, reset, and upgrade**

In `_locateCli`, before the local path code, add:

```dart
    final scope = _remoteScope();
    if (scope != null) {
      final result = await scope.readiness.locate(
        target: scope.target,
        cli: widget.cli,
        includeVersion: true,
      );
      if (!mounted) return;
      final ready = result is RemoteCliReady;
      setState(() {
        _remoteCliKnown = ready;
        if (ready) {
          _remoteCliPath = result.path;
          _remoteCliVersion = result.version;
        } else {
          _remoteCliVersion = null;
        }
      });
      AppToast.show(
        context,
        message: ready
            ? context.l10n.cli.executablePathLocateSuccess(
                name: title,
                path: result.path,
              )
            : context.l10n.cli.executablePathLocateFailed(name: title),
        variant: ready ? TpToastVariant.success : TpToastVariant.error,
      );
      return;
    }
```

In `_resetCliPath`, add the remote branch:

```dart
  Future<void> _resetCliPath() async {
    final scope = _remoteScope();
    if (scope != null) {
      await scope.readiness.setCliPathOverride(
        scope.target.id,
        widget.cli.value,
        '',
      );
      if (!mounted) return;
      setState(() {
        _remoteCliPath = '';
        _remoteCliKnown = false;
        _remoteCliVersion = null;
      });
      return;
    }
    await widget.cubit.setCliExecutablePathFor(widget.cli, '');
  }
```

In `_installOrUpgradeCli`, capture `final isRemote = context.read<ConnectionModeService>().isRemoteWorkPlane;` before `installCli` and change `onSucceeded` to:

```dart
        onSucceeded: (installResult) async {
          final path = installResult.executablePath?.trim() ?? '';
          if (path.isEmpty) return;
          if (isRemote) {
            await _refreshRemoteCli();
            return;
          }
          if (_looksAbsolute(path)) {
            widget.cubit.mergeLocatedExecutables({widget.cli: path});
          }
          await widget.cubit.setCliExecutablePathFor(widget.cli, path);
          await _probeInstalled(CliBinaryKind.cli, path);
        },
```

- [ ] **Step 8: Refresh remote adapter state after locate, reset, and upgrade**

In `_locateAdapter`, pass `includeVersion: true` and store the version:

```dart
        final result = await scope.readiness.locate(
          target: scope.target,
          cli: widget.cli,
          kind: CliBinaryKind.adapter,
          includeVersion: true,
        );
```

inside the `setState`:

```dart
          if (ready) {
            _remoteAdapterPath = result.path;
            _remoteAdapterVersion = result.version;
          }
```

In `_resetAdapterPath`, clear `_remoteAdapterVersion = null;`.

In `_installOrUpgradeAdapter` remote branch, replace the inline `setState` with:

```dart
        if (!mounted) return;
        await _refreshRemoteAdapter();
        if (!mounted) return;
```

and keep the toast using `result is RemoteCliReady`.

- [ ] **Step 9: Remove the old remote locate path**

Replace `_resolveCliLocatePath` with:

```dart
  Future<String?> _resolveCliLocatePath() async {
    if (widget.locateOverride != null) return widget.locateOverride!();
    return CliExecutableDiscovery(registry: _registry).locateLocalCli(widget.cli);
  }
```

Remove the now-unused imports:

```dart
import 'package:teampilot/services/cli/remote_cli_locator.dart';
import '../../services/ssh/ssh_client_factory.dart';
```

- [ ] **Step 10: Run the tests to verify they pass**

Run:

```bash
cd client && dart run tool/run_tests.dart test/pages/config/cli_config_section_test.dart
```

Expected: PASS, including the remote Grok upgrade test.

- [ ] **Step 11: Commit**

```bash
git add client/lib/pages/config/cli_readiness_card.dart \
  client/test/pages/config/cli_config_section_test.dart
git commit -m "feat(cli): upgrade non-npm CLIs on SSH targets"
```

---

### Task 8: Docs, analysis, and full verification

**Files:**
- Modify: `docs/cli-architecture.md`

- [ ] **Step 1: Document the capability**

In `docs/cli-architecture.md`, add to the optional-capability table (after `McpCapability`):

```markdown
| `CliLatestVersionCapability` | 声明 CLI 最新版本来源（`LatestVersionSource`：npm / HTTP / fixed / delegate / cascade）。设置页据此判断 `Update available`；未注册的 CLI 不提供 Upgrade。`AcpAdapterInstaller.latestVersionSource` 使用同一套来源。 |
```

- [ ] **Step 2: Run analysis**

Run:

```bash
cd client && flutter analyze
```

Expected: no issues. If analysis reports issues in files this plan did not touch, report them instead of fixing unrelated work.

- [ ] **Step 3: Run the affected package and app tests**

Run:

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-api
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-grok
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-opencode
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-qoder
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-claude
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-codex
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-antigravity
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-doubao
cd client && dart run tool/run_tests.dart test/pages/config/cli_config_section_test.dart test/services/remote/remote_cli_readiness_version_test.dart test/app/agent_catalog/acp_adapter_installer_test.dart test/services/cli/antigravity/antigravity_acp_adapter_test.dart
```

Expected: all PASS.

- [ ] **Step 4: Run the full client suite**

Run (background; this is a cross-cutting change):

```bash
cd client && dart run tool/run_tests.dart
```

Monitor with:

```bash
cd client && dart run tool/test_status.dart --tail
```

Expected: full suite green.

- [ ] **Step 5: Commit**

```bash
git add docs/cli-architecture.md
git commit -m "docs(cli): document latest version capability"
```

---

## Self-Review Notes

- **Spec coverage:** Tasks 1–3 implement the source abstraction, capability, and adapter unification; Task 4 wires the three CLIs; Task 5 replaces the npm gate; Task 6 adds remote version probing; Task 7 wires remote card state and upgrade refresh; Task 8 covers docs and full verification.
- **No placeholders:** every step names exact files, commands, and code.
- **Type consistency:** `LatestVersionIo`, `LatestVersionSource`, `CliLatestVersionCapability.latestVersionSource`, `RemoteCliReady.version`, and `isVersionUpdateAvailable` are used consistently across tasks.
