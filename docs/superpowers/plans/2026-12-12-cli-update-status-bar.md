# CLI 更新状态栏 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 在桌面端底部状态栏增加 CLI 更新入口，显示当前工作面的可用更新数量，并支持单个/全部升级。

**Architecture:** 新增一个纯检测服务（`CliUpdateChecker`，按平面注入已安装版本探测）、一个状态 cubit（`CliUpdateCubit`，负责去重/失败保留/升级中标记）和一个状态栏 item（pill + popover）。`GlobalResourceManagerHost` 负责解析本地/远端平面、触发检查，并用现有 `InstallJobRegistry.installCli` 执行升级。

**Tech Stack:** Flutter、flutter_bloc、shared_ui（`TpActionMenuAnchor`/`TpButton`/`TpHover`）、slang l10n、`teampilot_agent_api` capability 体系。

## Global Constraints

- 禁止直接运行 `flutter test`；统一 `cd client && dart run tool/run_tests.dart <paths>`。
- 内层循环用 `cd client && flutter analyze`；每个任务只跑相关测试，收尾再按仓库规则决定是否全量。
- l10n 使用 slang：只改 `client/lib/i18n/cli_en.i18n.json` / `cli_zh.i18n.json`，然后 `cd client && dart run tool/generate_l10n.dart`；不得手改生成文件。
- 不新增 `print`；诊断信息用 `AppLogger`（`appLogger.w`）。
- 不按 CLI id 分支；一律通过 capability（`CliExecutableCapability` / `CliLatestVersionCapability`）。
- 只监测当前工作面：本地模式只看本机，SSH/Termux 模式只看当前 home target。
- 状态栏只在非移动端渲染；新 item 不得在移动端产生检查开销。
- 不做后台定时轮询。
- **提交时只 add 本任务列出的文件**。工作区里有无关的 session-usage 改动，禁止 `git add -A` / `git add .`。

---

## File Structure

| 文件 | 职责 |
|---|---|
| `client/lib/services/cli/cli_version_display.dart`（新） | 版本 token 比较 + 展示（从设置页搬出） |
| `client/lib/models/cli_update_entry.dart`（新） | 一条更新记录 |
| `client/lib/services/cli/cli_update_checker.dart`（新） | 平面抽象 + 批量检测 + 有界并发 |
| `client/lib/cubits/cli_update_cubit.dart`（新） | 检测状态、去重、升级中标记、升级后条目更新 |
| `client/lib/widgets/workspace_status_bar/cli_updates_status_item.dart`（新） | pill + popover（纯展示/回调） |
| `client/lib/pages/home_workspace/global_resource_manager_host.dart`（改） | 创建 cubit、解析平面、触发检查、执行升级、挂载 item |
| `client/lib/pages/config/cli_readiness_card.dart`（改） | 改为引用共享版本函数 |
| `client/lib/i18n/cli_en.i18n.json` / `cli_zh.i18n.json`（改） | 新增 10 个文案 |
| `client/test/support/cli_update_fakes.dart`（新） | 测试用 executable/latest capability |
| `client/test/services/cli/cli_version_display_test.dart`（新） | 版本 helper 单测 |
| `client/test/services/cli/cli_update_checker_test.dart`（新） | 批量检测单测 |
| `client/test/cubits/cli_update_cubit_test.dart`（新） | cubit 单测 |
| `client/test/widgets/workspace_status_bar/cli_updates_status_item_test.dart`（新） | 状态栏 item 组件测试 |
| `docs/cli-architecture.md`（改） | capability 表补充状态栏复用说明 |

---

### Task 1: 抽出共享版本比较/展示函数

**Files:**
- Create: `client/lib/services/cli/cli_version_display.dart`
- Create: `client/test/services/cli/cli_version_display_test.dart`
- Modify: `client/lib/pages/config/cli_readiness_card.dart:48-61`
- Modify: `client/test/pages/config/cli_config_section_test.dart:1-40,310-344`

**Interfaces:**
- Consumes: `cliVersionToken` from `package:teampilot_agent_api/teampilot_agent_api.dart`.
- Produces:
  - `bool isVersionUpdateAvailable({required String? installed, required String? latest})`
  - `String displayCliVersion(String? installed, String unknown)`

- [ ] **Step 1: 新建单测，把设置页里的版本语义固定下来**

Create `client/test/services/cli/cli_version_display_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/cli/cli_version_display.dart';

void main() {
  test('isVersionUpdateAvailable compares normalized tokens, not semver', () {
    expect(
      isVersionUpdateAvailable(installed: '0.42.0', latest: '0.44.1'),
      isTrue,
    );
    expect(
      isVersionUpdateAvailable(installed: '0.44.1', latest: '0.44.1'),
      isFalse,
    );
    expect(isVersionUpdateAvailable(installed: null, latest: '0.44.1'), isFalse);
    expect(
      isVersionUpdateAvailable(
        installed: '2.1.4 (Claude Code)',
        latest: '2.1.4',
      ),
      isFalse,
    );
    expect(
      isVersionUpdateAvailable(
        installed: '2.1.4 (Claude Code)',
        latest: '2.2.0',
      ),
      isTrue,
    );
    expect(
      isVersionUpdateAvailable(installed: 'v0.44.1', latest: '0.44.1'),
      isFalse,
    );
    expect(
      isVersionUpdateAvailable(
        installed: 'agentclientprotocol/codex-acp 2.2.2',
        latest: '2.2.2',
      ),
      isFalse,
    );
  });

  test('displayCliVersion prefers the version token', () {
    expect(displayCliVersion('2.1.4 (Claude Code)', '—'), '2.1.4');
    expect(displayCliVersion('v0.44.1', '—'), '0.44.1');
    expect(displayCliVersion(null, '—'), '—');
    expect(displayCliVersion('  ', '—'), '—');
  });
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `cd client && dart run tool/run_tests.dart test/services/cli/cli_version_display_test.dart`

Expected: FAIL — `package:teampilot/services/cli/cli_version_display.dart` not found.

- [ ] **Step 3: 新建 helper 文件**

Create `client/lib/services/cli/cli_version_display.dart`:

```dart
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// True when both sides are known and normalize to different version tokens.
///
/// Deliberately string inequality after [cliVersionToken], not semver ordering:
/// this matches the settings readiness card and avoids claiming an update when
/// a vendor publishes a non-semver build id.
bool isVersionUpdateAvailable({
  required String? installed,
  required String? latest,
}) {
  if (installed == null || latest == null) return false;
  final installedToken = cliVersionToken(installed) ?? installed.trim();
  final latestToken = cliVersionToken(latest) ?? latest.trim();
  return installedToken != latestToken;
}

/// Version token for display, falling back to the raw string or [unknown].
String displayCliVersion(String? installed, String unknown) {
  if (installed == null || installed.trim().isEmpty) return unknown;
  return cliVersionToken(installed) ?? installed;
}
```

- [ ] **Step 4: 让设置页引用新文件，删掉本地副本**

在 `client/lib/pages/config/cli_readiness_card.dart`：

1. 增加 import：

```dart
import '../../services/cli/cli_version_display.dart';
```

2. 删除第 48-61 行的 `isVersionUpdateAvailable` 与 `displayCliVersion` 两个顶层函数。

- [ ] **Step 5: 更新设置页测试的 import，并移除重复用例**

在 `client/test/pages/config/cli_config_section_test.dart`：

1. 增加：

```dart
import 'package:teampilot/services/cli/cli_version_display.dart';
```

2. 删除 `test('isVersionUpdateAvailable is string inequality, not semver', ...)`
   整个用例（第 310-344 行附近）；它的断言已经搬到
   `cli_version_display_test.dart`。

- [ ] **Step 6: 运行两个测试确认通过**

Run:

```bash
cd client && dart run tool/run_tests.dart \
  test/services/cli/cli_version_display_test.dart \
  test/pages/config/cli_config_section_test.dart
```

Expected: PASS（两条都通过）。

- [ ] **Step 7: 提交**

```bash
git add client/lib/services/cli/cli_version_display.dart \
  client/test/services/cli/cli_version_display_test.dart \
  client/lib/pages/config/cli_readiness_card.dart \
  client/test/pages/config/cli_config_section_test.dart
git commit -m "refactor(cli): share version compare and display helpers"
```

---

### Task 2: 更新记录 + 批量检测服务

**Files:**
- Create: `client/lib/models/cli_update_entry.dart`
- Create: `client/lib/services/cli/cli_update_checker.dart`
- Create: `client/test/support/cli_update_fakes.dart`
- Create: `client/test/services/cli/cli_update_checker_test.dart`

**Interfaces:**
- Consumes: `AgentCapabilityCatalog`, `CliExecutableCapability`,
  `CliLatestVersionCapability`, `LatestVersionIo`, `CliVersionProbe`,
  `isVersionUpdateAvailable`.
- Produces:
  - `CliUpdateEntry({required AgentId cli, required String installed, required String latest, String? executablePath})`
  - `sealed class CliUpdatePlane { String get id; Future<String?> installedVersion(AgentId cli); }`
  - `LocalCliUpdatePlane({String id = 'local', required String Function(AgentId) executablePathOf, required CliInstalledVersionProbe probe, void Function(AgentId, String, String)? onResolved})`
  - `RemoteCliUpdatePlane({required String id, required Future<String?> Function(AgentId) remoteInstalledVersionOf})`
  - `CliUpdateCheckResult({required List<CliUpdateEntry> entries, required int checkedCount})`
  - `CliUpdateChecker({required AgentCapabilityCatalog registry, LatestVersionIo? versionIo}).check(CliUpdatePlane plane)`

- [ ] **Step 1: 新建测试 fakes**

Create `client/test/support/cli_update_fakes.dart`:

```dart
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

final class FakeCliExecutable implements CliExecutableCapability {
  const FakeCliExecutable({
    this.labelKey = 'alpha',
    this.defaultExecutableName = 'alpha',
  });

  @override
  final String labelKey;

  @override
  final String defaultExecutableName;

  @override
  String get preferencesPathKey => 'path.$defaultExecutableName';

  @override
  Future<String?> locateRemote(SshCommandRunner run) async => null;

  @override
  bool get supportsInstaller => false;

  @override
  Future<CliInstallResult> install(CliInstallContext context) async =>
      const CliInstallResult(success: false, message: 'no installer');

  @override
  CliExecutablePathRowSpec get executablePathRowSpec =>
      const CliExecutablePathRowSpec(
        titleKey: null,
        subtitleKey: null,
        sshSubtitleKey: null,
        fieldKey: 'field',
        browseKey: 'browse',
        resetKey: 'reset',
        debouncerTag: 'debounce',
        installKey: 'install',
      );
}

final class FakeCliLatestVersion
    implements CliLatestVersionCapability {
  const FakeCliLatestVersion(this.latestVersionSource);

  @override
  final LatestVersionSource latestVersionSource;
}

/// Registers one fake CLI that is launchable, executable, and version-aware.
List<AgentCapability> fakeCliCapabilities({
  required String latest,
  String labelKey = 'alpha',
  String executableName = 'alpha',
}) => [
  FakeCliExecutable(
    labelKey: labelKey,
    defaultExecutableName: executableName,
  ),
  FakeCliLatestVersion(FixedLatestVersionSource(latest)),
];
```

- [ ] **Step 2: 新建检测服务测试**

Create `client/test/services/cli/cli_update_checker_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/cli/cli_update_checker.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

import '../../support/cli_update_fakes.dart';
import '../../support/test_agent_catalog.dart';

void main() {
  const alpha = AgentId('alpha');
  const beta = AgentId('beta');
  const gamma = AgentId('gamma');

  TestAgentCatalog catalogWith({
    String alphaLatest = '2.0.0',
    String betaLatest = '1.0.0',
    bool gammaHasLatestSource = false,
  }) {
    final catalog = TestAgentCatalog()
      ..registerCapabilities(
        alpha,
        fakeCliCapabilities(latest: alphaLatest, executableName: 'alpha'),
      )
      ..registerCapabilities(
        beta,
        fakeCliCapabilities(latest: betaLatest, executableName: 'beta'),
      )
      ..registerCapabilities(
        gamma,
        [
          const FakeCliExecutable(defaultExecutableName: 'gamma'),
          if (gammaHasLatestSource)
            const FakeCliLatestVersion(FixedLatestVersionSource('3.0.0')),
        ],
      );
    return catalog;
  }

  test('returns only CLIs whose installed and latest tokens differ', () async {
    final checker = CliUpdateChecker(registry: catalogWith());
    final plane = LocalCliUpdatePlane(
      executablePathOf: (cli) => '/bin/${cli.value}',
      probe: (path) async => path.endsWith('alpha') ? '1.0.0' : '1.0.0',
    );

    final result = await checker.check(plane);

    expect(result.checkedCount, 2);
    expect(result.entries, hasLength(1));
    expect(result.entries.single.cli, alpha);
    expect(result.entries.single.installed, '1.0.0');
    expect(result.entries.single.latest, '2.0.0');
    expect(result.entries.single.executablePath, '/bin/alpha');
  });

  test('skips missing paths, unknown versions, and CLIs without a source',
      () async {
    final checker = CliUpdateChecker(
      registry: catalogWith(alphaLatest: '1.0.0', betaLatest: '1.0.0'),
    );
    final plane = LocalCliUpdatePlane(
      executablePathOf: (cli) =>
          cli == beta ? '' : '/bin/${cli.value}',
      probe: (path) async => path.endsWith('gamma') ? null : '1.0.0',
    );

    final result = await checker.check(plane);

    expect(result.entries, isEmpty);
    // alpha 完成比对；beta 无路径；gamma 无版本来源，不进入候选。
    expect(result.checkedCount, 1);
  });

  test('v-prefixed installed versions do not count as updates', () async {
    final checker = CliUpdateChecker(
      registry: catalogWith(alphaLatest: '1.0.0', betaLatest: '1.0.0'),
    );
    final plane = LocalCliUpdatePlane(
      executablePathOf: (cli) => '/bin/${cli.value}',
      probe: (_) async => 'v1.0.0',
    );

    final result = await checker.check(plane);

    expect(result.entries, isEmpty);
    expect(result.checkedCount, 2);
  });

  test('remote plane compares against the remote installed version', () async {
    final checker = CliUpdateChecker(registry: catalogWith());
    final plane = RemoteCliUpdatePlane(
      id: 'ssh:p1',
      remoteInstalledVersionOf: (cli) async =>
          cli == alpha ? '1.0.0' : null,
    );

    final result = await checker.check(plane);

    expect(result.checkedCount, 1);
    expect(result.entries.single.cli, alpha);
    expect(result.entries.single.executablePath, isNull);
  });

  test('one failing source does not abort the whole check', () async {
    final catalog = TestAgentCatalog()
      ..registerCapabilities(
        alpha,
        [
          const FakeCliExecutable(defaultExecutableName: 'alpha'),
          const FakeCliLatestVersion(_ThrowingSource()),
        ],
      )
      ..registerCapabilities(
        beta,
        fakeCliCapabilities(latest: '2.0.0', executableName: 'beta'),
      );
    final checker = CliUpdateChecker(registry: catalog);
    final plane = LocalCliUpdatePlane(
      executablePathOf: (cli) => '/bin/${cli.value}',
      probe: (_) async => '1.0.0',
    );

    final result = await checker.check(plane);

    expect(result.entries.single.cli, beta);
    expect(result.checkedCount, 1);
  });

  test('local resolved callback fires for every compared CLI', () async {
    final resolved = <AgentId>[];
    final checker = CliUpdateChecker(registry: catalogWith());
    final plane = LocalCliUpdatePlane(
      executablePathOf: (cli) => '/bin/${cli.value}',
      probe: (_) async => '1.0.0',
      onResolved: (cli, _, _) => resolved.add(cli),
    );

    await checker.check(plane);

    expect(resolved.toSet(), {alpha, beta});
  });
}

final class _ThrowingSource implements LatestVersionSource {
  const _ThrowingSource();

  @override
  Future<String?> latestVersion(LatestVersionIo io) async =>
      throw StateError('boom');
}
```

- [ ] **Step 3: 运行测试确认失败**

Run: `cd client && dart run tool/run_tests.dart test/services/cli/cli_update_checker_test.dart`

Expected: FAIL — `cli_update_checker.dart` / `cli_update_entry.dart` 不存在。

- [ ] **Step 4: 新建更新记录模型**

Create `client/lib/models/cli_update_entry.dart`:

```dart
import 'package:equatable/equatable.dart';
import 'package:teampilot_common/agent_id.dart';

/// One installed CLI that has a known newer version.
///
/// Entries are only created when both the installed and latest versions are
/// known, so [installed] is non-null by construction.
class CliUpdateEntry extends Equatable {
  const CliUpdateEntry({
    required this.cli,
    required this.installed,
    required this.latest,
    this.executablePath,
  });

  final AgentId cli;
  final String installed;
  final String latest;
  final String? executablePath;

  @override
  List<Object?> get props => [cli, installed, latest, executablePath];
}
```

- [ ] **Step 5: 新建检测服务**

Create `client/lib/services/cli/cli_update_checker.dart`:

```dart
import 'dart:async';
import 'dart:math' as math;

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

import '../../models/cli_update_entry.dart';
import '../../utils/logging/logger.dart';
import 'agent_capability_catalog.dart';
import 'cli_version_display.dart';

typedef CliInstalledVersionProbe = Future<String?> Function(String path);

/// One current work plane: how to read a CLI's installed version.
sealed class CliUpdatePlane {
  const CliUpdatePlane({required this.id});

  /// `local`, `termux:default`, or `ssh:<profileId>`.
  final String id;

  Future<String?> installedVersion(AgentId cli);
}

final class LocalCliUpdatePlane extends CliUpdatePlane {
  LocalCliUpdatePlane({
    super.id = 'local',
    required this.executablePathOf,
    required this.probe,
    this.onResolved,
  });

  final String Function(AgentId cli) executablePathOf;
  final CliInstalledVersionProbe probe;

  /// Local-only write-back hook so the settings card sees the same versions.
  final void Function(AgentId cli, String installed, String latest)? onResolved;

  @override
  Future<String?> installedVersion(AgentId cli) async {
    final path = executablePathOf(cli).trim();
    if (path.isEmpty) return null;
    return probe(path);
  }
}

final class RemoteCliUpdatePlane extends CliUpdatePlane {
  const RemoteCliUpdatePlane({
    required super.id,
    required this.remoteInstalledVersionOf,
  });

  final Future<String?> Function(AgentId cli) remoteInstalledVersionOf;

  @override
  Future<String?> installedVersion(AgentId cli) =>
      remoteInstalledVersionOf(cli);
}

final class CliUpdateCheckResult {
  const CliUpdateCheckResult({
    required this.entries,
    required this.checkedCount,
  });

  /// Only CLIs with a newer version.
  final List<CliUpdateEntry> entries;

  /// Installed CLIs that have a version source and completed a comparison.
  final int checkedCount;
}

/// Batch-detects CLI updates for one plane.
///
/// Candidate selection is capability-only: a launchable CLI needs both
/// [CliExecutableCapability] and [CliLatestVersionCapability]. A per-CLI
/// failure is logged and skipped; it never aborts the batch.
class CliUpdateChecker {
  CliUpdateChecker({
    required this.registry,
    LatestVersionIo? versionIo,
  }) : _versionIo = versionIo ?? CliVersionProbe();

  static const int _localConcurrency = 4;
  static const int _remoteConcurrency = 2;

  final AgentCapabilityCatalog registry;
  final LatestVersionIo _versionIo;

  Future<CliUpdateCheckResult> check(CliUpdatePlane plane) async {
    final candidates = <AgentId>[
      for (final definition in registry.launchable)
        if (registry.capability<CliExecutableCapability>(definition.id) !=
                null &&
            registry.capability<CliLatestVersionCapability>(definition.id) !=
                null)
          definition.id,
    ];
    final limit = plane is LocalCliUpdatePlane
        ? _localConcurrency
        : _remoteConcurrency;
    final rows = await _mapBounded(
      candidates,
      limit,
      (cli) => _checkCli(plane, cli),
    );

    final entries = <CliUpdateEntry>[];
    var checkedCount = 0;
    for (final row in rows) {
      if (row == null) continue;
      checkedCount++;
      if (row.update) entries.add(row.entry);
    }
    entries.sort((a, b) => a.cli.value.compareTo(b.cli.value));
    return CliUpdateCheckResult(entries: entries, checkedCount: checkedCount);
  }

  Future<({bool update, CliUpdateEntry entry})?> _checkCli(
    CliUpdatePlane plane,
    AgentId cli,
  ) async {
    try {
      final installed = await plane.installedVersion(cli);
      if (installed == null || installed.trim().isEmpty) return null;
      final source = registry
          .capability<CliLatestVersionCapability>(cli)
          ?.latestVersionSource;
      if (source == null) return null;
      final latest = await source.latestVersion(_versionIo);
      if (latest == null || latest.trim().isEmpty) return null;

      final path = plane is LocalCliUpdatePlane
          ? plane.executablePathOf(cli).trim()
          : null;
      final entry = CliUpdateEntry(
        cli: cli,
        installed: installed,
        latest: latest,
        executablePath: path,
      );
      if (plane is LocalCliUpdatePlane) {
        plane.onResolved?.call(cli, installed, latest);
      }
      return (
        update: isVersionUpdateAvailable(installed: installed, latest: latest),
        entry: entry,
      );
    } catch (error) {
      appLogger.w('[cli-update] check failed for ${cli.value}: $error');
      return null;
    }
  }
}

Future<List<R?>> _mapBounded<T, R>(
  List<T> items,
  int limit,
  Future<R?> Function(T item) run,
) async {
  final results = List<R?>.filled(items.length, null);
  final workers = math.min(limit, items.length);
  var next = 0;

  Future<void> worker() async {
    while (true) {
      final index = next++;
      if (index >= items.length) return;
      results[index] = await run(items[index]);
    }
  }

  await Future.wait([for (var i = 0; i < workers; i++) worker()]);
  return results;
}
```

- [ ] **Step 6: 运行测试确认通过**

Run: `cd client && dart run tool/run_tests.dart test/services/cli/cli_update_checker_test.dart`

Expected: PASS（6 条用例）。

- [ ] **Step 7: 提交**

```bash
git add client/lib/models/cli_update_entry.dart \
  client/lib/services/cli/cli_update_checker.dart \
  client/test/support/cli_update_fakes.dart \
  client/test/services/cli/cli_update_checker_test.dart
git commit -m "feat(cli): detect available CLI updates per work plane"
```

---

### Task 3: 更新状态 cubit

**Files:**
- Create: `client/lib/cubits/cli_update_cubit.dart`
- Create: `client/test/cubits/cli_update_cubit_test.dart`

**Interfaces:**
- Consumes: `CliUpdateCheckResult`, `CliUpdatePlane`, `CliUpdateEntry`,
  `isVersionUpdateAvailable`.
- Produces:
  - `enum CliUpdatePhase { idle, checking, ready, failed }`
  - `CliUpdateState` with `phase`, `entries`, `checkedCount`, `planeId`,
    `lastCheckedAt`, `error`, `updating`, `isUpdating(cli)`
  - `CliUpdateCubit({required Future<CliUpdateCheckResult> Function(CliUpdatePlane) check})`
  - `Future<void> check(CliUpdatePlane plane)`
  - `void clear()`
  - `void markUpdating(AgentId cli, bool updating)`
  - `void applyInstalledVersion(AgentId cli, String? version)`

- [ ] **Step 1: 新建 cubit 测试**

Create `client/test/cubits/cli_update_cubit_test.dart`:

```dart
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/cli_update_cubit.dart';
import 'package:teampilot/models/cli_update_entry.dart';
import 'package:teampilot/services/cli/cli_update_checker.dart';
import 'package:teampilot_common/agent_id.dart';

void main() {
  const alpha = AgentId('alpha');
  final entry = const CliUpdateEntry(
    cli: alpha,
    installed: '1.0.0',
    latest: '2.0.0',
    executablePath: '/bin/alpha',
  );
  final plane = const RemoteCliUpdatePlane(
    id: 'ssh:p1',
    remoteInstalledVersionOf: _noVersion,
  );

  test('concurrent checks share one run', () async {
    var calls = 0;
    final completer = Completer<CliUpdateCheckResult>();
    final cubit = CliUpdateCubit(
      check: (_) {
        calls++;
        return completer.future;
      },
    );
    addTearDown(cubit.close);

    final first = cubit.check(plane);
    final second = cubit.check(plane);

    expect(calls, 1);
    completer.complete(
      CliUpdateCheckResult(entries: [entry], checkedCount: 1),
    );
    await Future.wait([first, second]);

    expect(cubit.state.phase, CliUpdatePhase.ready);
    expect(cubit.state.entries, [entry]);
    expect(cubit.state.checkedCount, 1);
    expect(cubit.state.planeId, 'ssh:p1');
    expect(cubit.state.lastCheckedAt, isNotNull);
  });

  test('a failed check keeps the previous entries', () async {
    var calls = 0;
    final cubit = CliUpdateCubit(
      check: (_) async {
        calls++;
        if (calls == 1) {
          return CliUpdateCheckResult(entries: [entry], checkedCount: 1);
        }
        throw StateError('network down');
      },
    );
    addTearDown(cubit.close);

    await cubit.check(plane);
    await cubit.check(plane);

    expect(cubit.state.phase, CliUpdatePhase.failed);
    expect(cubit.state.error, contains('network down'));
    expect(cubit.state.entries, [entry]);
    expect(cubit.state.checkedCount, 1);
  });

  test('a stale plane result is ignored after clear', () async {
    final first = Completer<CliUpdateCheckResult>();
    final second = Completer<CliUpdateCheckResult>();
    var calls = 0;
    final cubit = CliUpdateCubit(
      check: (_) {
        calls++;
        return calls == 1 ? first.future : second.future;
      },
    );
    addTearDown(cubit.close);
    const otherPlane = RemoteCliUpdatePlane(
      id: 'local',
      remoteInstalledVersionOf: _noVersion,
    );

    final stale = cubit.check(plane);
    cubit.clear();
    final current = cubit.check(otherPlane);

    second.complete(
      const CliUpdateCheckResult(entries: [], checkedCount: 0),
    );
    await current;
    first.complete(CliUpdateCheckResult(entries: [entry], checkedCount: 1));
    await stale;

    expect(cubit.state.planeId, 'local');
    expect(cubit.state.entries, isEmpty);
  });

  test('applyInstalledVersion removes an entry once it catches up', () async {
    final cubit = CliUpdateCubit(
      check: (_) async =>
          CliUpdateCheckResult(entries: [entry], checkedCount: 1),
    );
    addTearDown(cubit.close);
    await cubit.check(plane);

    cubit.applyInstalledVersion(alpha, '2.0.0');
    expect(cubit.state.entries, isEmpty);

    await cubit.check(plane);
    cubit.applyInstalledVersion(alpha, '1.5.0');
    expect(cubit.state.entries.single.installed, '1.5.0');
  });

  test('applyInstalledVersion ignores unknown CLIs and null versions', () async {
    final cubit = CliUpdateCubit(
      check: (_) async =>
          CliUpdateCheckResult(entries: [entry], checkedCount: 1),
    );
    addTearDown(cubit.close);
    await cubit.check(plane);

    cubit.applyInstalledVersion(const AgentId('beta'), '9.9.9');
    cubit.applyInstalledVersion(alpha, null);

    expect(cubit.state.entries.single.installed, '1.0.0');
  });

  test('markUpdating toggles per CLI', () async {
    final cubit = CliUpdateCubit(
      check: (_) async =>
          const CliUpdateCheckResult(entries: [], checkedCount: 0),
    );
    addTearDown(cubit.close);

    cubit.markUpdating(alpha, true);
    expect(cubit.state.isUpdating(alpha), isTrue);

    cubit.markUpdating(alpha, false);
    expect(cubit.state.isUpdating(alpha), isFalse);
  });
}

Future<String?> _noVersion(AgentId cli) async => null;
```

- [ ] **Step 2: 运行测试确认失败**

Run: `cd client && dart run tool/run_tests.dart test/cubits/cli_update_cubit_test.dart`

Expected: FAIL — `cli_update_cubit.dart` 不存在。

- [ ] **Step 3: 实现 cubit**

Create `client/lib/cubits/cli_update_cubit.dart`:

```dart
import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:teampilot_common/agent_id.dart';

import '../models/cli_update_entry.dart';
import '../services/cli/cli_update_checker.dart';
import '../services/cli/cli_version_display.dart';
import '../utils/logging/logger.dart';

enum CliUpdatePhase { idle, checking, ready, failed }

class CliUpdateState extends Equatable {
  const CliUpdateState({
    this.phase = CliUpdatePhase.idle,
    this.entries = const [],
    this.checkedCount = 0,
    this.planeId,
    this.lastCheckedAt,
    this.error,
    this.updating = const {},
  });

  final CliUpdatePhase phase;
  final List<CliUpdateEntry> entries;
  final int checkedCount;

  /// Plane id the current result belongs to.
  final String? planeId;
  final DateTime? lastCheckedAt;
  final String? error;
  final Set<AgentId> updating;

  bool isUpdating(AgentId cli) => updating.contains(cli);

  CliUpdateState copyWith({
    CliUpdatePhase? phase,
    List<CliUpdateEntry>? entries,
    int? checkedCount,
    String? planeId,
    DateTime? lastCheckedAt,
    String? error,
    bool clearError = false,
    Set<AgentId>? updating,
  }) {
    return CliUpdateState(
      phase: phase ?? this.phase,
      entries: entries ?? this.entries,
      checkedCount: checkedCount ?? this.checkedCount,
      planeId: planeId ?? this.planeId,
      lastCheckedAt: lastCheckedAt ?? this.lastCheckedAt,
      error: clearError ? null : (error ?? this.error),
      updating: updating ?? this.updating,
    );
  }

  @override
  List<Object?> get props => [
    phase,
    entries,
    checkedCount,
    planeId,
    lastCheckedAt,
    error,
    updating,
  ];
}

typedef CliUpdateCheck =
    Future<CliUpdateCheckResult> Function(CliUpdatePlane plane);

class CliUpdateCubit extends Cubit<CliUpdateState> {
  CliUpdateCubit({required CliUpdateCheck check})
    : _check = check,
      super(const CliUpdateState());

  final CliUpdateCheck _check;
  Future<void>? _inFlight;
  var _generation = 0;

  /// Runs a check for [plane]; concurrent callers share the in-flight future.
  Future<void> check(CliUpdatePlane plane) {
    if (isClosed) return Future<void>.value();
    final existing = _inFlight;
    if (existing != null) return existing;
    late final Future<void> future;
    future = _run(plane).whenComplete(() {
      if (identical(_inFlight, future)) _inFlight = null;
    });
    _inFlight = future;
    return future;
  }

  Future<void> _run(CliUpdatePlane plane) async {
    final generation = ++_generation;
    if (isClosed) return;
    emit(
      state.copyWith(
        phase: CliUpdatePhase.checking,
        planeId: plane.id,
        clearError: true,
      ),
    );
    try {
      final result = await _check(plane);
      if (isClosed || generation != _generation) return;
      emit(
        state.copyWith(
          phase: CliUpdatePhase.ready,
          entries: result.entries,
          checkedCount: result.checkedCount,
          lastCheckedAt: DateTime.now(),
          clearError: true,
        ),
      );
    } catch (error) {
      appLogger.w('[cli-update] check failed: $error');
      if (isClosed || generation != _generation) return;
      emit(
        state.copyWith(phase: CliUpdatePhase.failed, error: error.toString()),
      );
    }
  }

  /// Drops the current plane's result. A stale in-flight run cannot write back.
  void clear() {
    _generation++;
    _inFlight = null;
    if (!isClosed) emit(const CliUpdateState());
  }

  void markUpdating(AgentId cli, bool updating) {
    if (isClosed || state.updating.contains(cli) == updating) return;
    final next = Set<AgentId>.of(state.updating);
    if (updating) {
      next.add(cli);
    } else {
      next.remove(cli);
    }
    emit(state.copyWith(updating: next));
  }

  /// Applies the version probed after an upgrade. Removes the entry when the
  /// installed version now matches the latest version.
  void applyInstalledVersion(AgentId cli, String? version) {
    if (isClosed || version == null || version.trim().isEmpty) return;
    final index = state.entries.indexWhere((entry) => entry.cli == cli);
    if (index < 0) return;
    final current = state.entries[index];
    final next = List<CliUpdateEntry>.of(state.entries);
    if (!isVersionUpdateAvailable(installed: version, latest: current.latest)) {
      next.removeAt(index);
    } else {
      next[index] = CliUpdateEntry(
        cli: current.cli,
        installed: version,
        latest: current.latest,
        executablePath: current.executablePath,
      );
    }
    emit(state.copyWith(entries: next));
  }
}
```

- [ ] **Step 4: 运行测试确认通过**

Run: `cd client && dart run tool/run_tests.dart test/cubits/cli_update_cubit_test.dart`

Expected: PASS（6 条用例）。

- [ ] **Step 5: 提交**

```bash
git add client/lib/cubits/cli_update_cubit.dart \
  client/test/cubits/cli_update_cubit_test.dart
git commit -m "feat(cli): add CLI update state cubit"
```

---

### Task 4: 文案 + 状态栏 pill / 面板

**Files:**
- Modify: `client/lib/i18n/cli_en.i18n.json`
- Modify: `client/lib/i18n/cli_zh.i18n.json`
- Create: `client/lib/widgets/workspace_status_bar/cli_updates_status_item.dart`
- Create: `client/test/widgets/workspace_status_bar/cli_updates_status_item_test.dart`

**Interfaces:**
- Consumes: `CliUpdateCubit`, `CliUpdateState`, `CliUpdateEntry`,
  `displayCliVersion`, `cliDisplayName`, `CliBrandIcon`, `AgentCatalogScope`.
- Produces:
  - `CliUpdatesStatusItem({required Future<void> Function() onRefresh, required Future<void> Function(AgentId) onUpdate, required Future<void> Function() onUpdateAll})`
  - `id == 'cli-updates'`
  - Keys: `cli-updates-pill`, `cli-updates-panel`, `cli-update-all`,
    `cli-updates-refresh`, `cli-update-<agentId>`

- [ ] **Step 1: 先加文案并重新生成 l10n**

在 `client/lib/i18n/cli_zh.i18n.json` 末尾的 `}` 前加入（保持文件现有的字母序；
原来的最后一个键补一个逗号）：

```json
  "updateAll": "全部更新",
  "updateChecking": "正在检查…",
  "updateFailed": "检查更新失败",
  "updateInstalling": "安装中…",
  "updatePanelEmpty": "所有 CLI 已是最新",
  "updatePanelTitle": "有 {count: int} 个 CLI 更新可用",
  "updatePillCount": "{count: int} 个 CLI 更新",
  "updatePillNone": "CLI 更新",
  "updateRefresh": "刷新",
  "updateSingle": "更新"
```

在 `client/lib/i18n/cli_en.i18n.json` 末尾的 `}` 前加入（同样补逗号）：

```json
  "updateAll": "Update all",
  "updateChecking": "Checking…",
  "updateFailed": "Failed to check for updates",
  "updateInstalling": "Installing…",
  "updatePanelEmpty": "All CLIs are up to date",
  "updatePanelTitle": "CLI updates available: {count: int}",
  "updatePillCount": "CLI updates: {count: int}",
  "updatePillNone": "CLI updates",
  "updateRefresh": "Refresh",
  "updateSingle": "Update"
```

Run: `cd client && dart run tool/generate_l10n.dart`

Expected: 生成器成功，`context.l10n.cli.updatePillCount(count:)` 等可用。

- [ ] **Step 2: 新建组件测试**

Create `client/test/widgets/workspace_status_bar/cli_updates_status_item_test.dart`:

```dart
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot/cubits/cli_update_cubit.dart';
import 'package:teampilot/models/cli_update_entry.dart';
import 'package:teampilot/services/cli/cli_update_checker.dart';
import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';
import 'package:teampilot/widgets/workspace_status_bar/cli_updates_status_item.dart';
import 'package:teampilot/widgets/workspace_status_bar/workspace_status_bar.dart';
import 'package:teampilot_common/agent_id.dart';

import '../../support/cli_update_fakes.dart';
import '../../support/test_agent_catalog.dart';
import 'package:teampilot/l10n/l10n_compat.dart';

const _alpha = AgentId('alpha');

final _registry = TestAgentCatalog()
  ..registerCapabilities(
    _alpha,
    fakeCliCapabilities(latest: '2.0.0', executableName: 'alpha'),
  );

CliUpdateCubit _cubit({
  List<CliUpdateEntry> entries = const [],
  int checkedCount = 1,
}) {
  return CliUpdateCubit(
    check: (_) async =>
        CliUpdateCheckResult(entries: entries, checkedCount: checkedCount),
  );
}

const _entry = CliUpdateEntry(
  cli: _alpha,
  installed: '1.0.0',
  latest: '2.0.0',
  executablePath: '/bin/alpha',
);

Widget _host({required CliUpdateCubit cubit, required Widget child}) {
  final scheme = ColorScheme.fromSeed(seedColor: Colors.indigo);
  return BlocProvider<CliUpdateCubit>.value(
    value: cubit,
    child: AgentCatalogScope(
      registry: _registry,
      child: MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: appLocalizationsSupportedLocales,
        locale: const Locale('en'),
        theme: ThemeData(colorScheme: scheme),
        home: TpTheme(
          data: TpThemeData.fromColorScheme(scheme, scale: 1),
          child: Scaffold(body: child),
        ),
      ),
    ),
  );
}

CliUpdatesStatusItem _item({
  Future<void> Function()? onRefresh,
  Future<void> Function(AgentId)? onUpdate,
  Future<void> Function()? onUpdateAll,
}) {
  return CliUpdatesStatusItem(
    onRefresh: onRefresh ?? () async {},
    onUpdate: onUpdate ?? (_) async {},
    onUpdateAll: onUpdateAll ?? () async {},
  );
}

void main() {
  testWidgets('pill shows the update count and the panel lists versions', (
    tester,
  ) async {
    final cubit = _cubit(entries: [_entry]);
    addTearDown(cubit.close);
    await cubit.check(
      const RemoteCliUpdatePlane(
        id: 'local',
        remoteInstalledVersionOf: _noVersion,
      ),
    );

    await tester.pumpWidget(
      _host(
        cubit: cubit,
        child: WorkspaceStatusBar(trailingItems: [_item()]),
      ),
    );
    await tester.pumpAndSettle();

    final l10n = lookupAppLocalizations(const Locale('en'));
    expect(find.text(l10n.cli.updatePillCount(count: 1)), findsOneWidget);

    await tester.tap(find.byKey(const Key('cli-updates-pill')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('cli-updates-panel')), findsOneWidget);
    expect(find.text(l10n.cli.updatePanelTitle(count: 1)), findsOneWidget);
    expect(find.text('1.0.0 → 2.0.0'), findsOneWidget);
    expect(find.text('alpha'), findsOneWidget);
  });

  testWidgets('zero updates keeps the pill and shows the empty state', (
    tester,
  ) async {
    final cubit = _cubit(entries: const []);
    addTearDown(cubit.close);
    await cubit.check(
      const RemoteCliUpdatePlane(
        id: 'local',
        remoteInstalledVersionOf: _noVersion,
      ),
    );

    await tester.pumpWidget(
      _host(
        cubit: cubit,
        child: WorkspaceStatusBar(trailingItems: [_item()]),
      ),
    );
    await tester.pumpAndSettle();

    final l10n = lookupAppLocalizations(const Locale('en'));
    expect(find.text(l10n.cli.updatePillNone), findsOneWidget);

    await tester.tap(find.byKey(const Key('cli-updates-pill')));
    await tester.pumpAndSettle();

    expect(find.text(l10n.cli.updatePanelEmpty), findsWidgets);
  });

  testWidgets('pill is hidden when no CLI is installed', (tester) async {
    final cubit = _cubit(checkedCount: 0);
    addTearDown(cubit.close);
    await cubit.check(
      const RemoteCliUpdatePlane(
        id: 'local',
        remoteInstalledVersionOf: _noVersion,
      ),
    );

    await tester.pumpWidget(
      _host(
        cubit: cubit,
        child: WorkspaceStatusBar(trailingItems: [_item()]),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('cli-updates-pill')), findsNothing);
  });

  testWidgets('row update, update all, and refresh fire their callbacks', (
    tester,
  ) async {
    final cubit = _cubit(entries: [_entry]);
    addTearDown(cubit.close);
    await cubit.check(
      const RemoteCliUpdatePlane(
        id: 'local',
        remoteInstalledVersionOf: _noVersion,
      ),
    );

    AgentId? updated;
    var updatedAll = 0;
    var refreshed = 0;

    await tester.pumpWidget(
      _host(
        cubit: cubit,
        child: WorkspaceStatusBar(
          trailingItems: [
            _item(
              onRefresh: () async => refreshed++,
              onUpdate: (cli) async => updated = cli,
              onUpdateAll: () async => updatedAll++,
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('cli-updates-pill')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('cli-update-alpha')));
    await tester.pumpAndSettle();
    expect(updated, _alpha);

    await tester.tap(find.byKey(const Key('cli-update-all')));
    await tester.pumpAndSettle();
    expect(updatedAll, 1);

    await tester.tap(find.byKey(const Key('cli-updates-refresh')));
    await tester.pumpAndSettle();
    expect(refreshed, greaterThanOrEqualTo(1)); // 打开面板也会触发一次
  });
}

Future<String?> _noVersion(AgentId cli) async => null;
```

- [ ] **Step 3: 运行测试确认失败**

Run: `cd client && dart run tool/run_tests.dart test/widgets/workspace_status_bar/cli_updates_status_item_test.dart`

Expected: FAIL — `cli_updates_status_item.dart` 不存在。

- [ ] **Step 4: 实现 item + panel**

Create `client/lib/widgets/workspace_status_bar/cli_updates_status_item.dart`:

```dart
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot_common/agent_id.dart';

import '../../cubits/cli_update_cubit.dart';
import '../../l10n/l10n_extensions.dart';
import '../../models/cli_update_entry.dart';
import '../../services/cli/cli_display_name.dart';
import '../../services/cli/cli_version_display.dart';
import '../cli/agent_catalog_scope.dart';
import '../cli/cli_brand_icon.dart';
import 'workspace_status_bar.dart';

/// Status-bar pill + popover for available CLI updates (`cli-updates`).
class CliUpdatesStatusItem implements WorkspaceStatusBarItem {
  CliUpdatesStatusItem({
    required this.onRefresh,
    required this.onUpdate,
    required this.onUpdateAll,
  });

  final Future<void> Function() onRefresh;
  final Future<void> Function(AgentId cli) onUpdate;
  final Future<void> Function() onUpdateAll;

  @override
  String get id => 'cli-updates';

  @override
  Widget buildSegment(BuildContext context, {required bool compact}) {
    return _CliUpdatesStatusSegment(
      compact: compact,
      onRefresh: onRefresh,
      onUpdate: onUpdate,
      onUpdateAll: onUpdateAll,
    );
  }
}

class _CliUpdatesStatusSegment extends StatefulWidget {
  const _CliUpdatesStatusSegment({
    required this.compact,
    required this.onRefresh,
    required this.onUpdate,
    required this.onUpdateAll,
  });

  final bool compact;
  final Future<void> Function() onRefresh;
  final Future<void> Function(AgentId cli) onUpdate;
  final Future<void> Function() onUpdateAll;

  @override
  State<_CliUpdatesStatusSegment> createState() =>
      _CliUpdatesStatusSegmentState();
}

class _CliUpdatesStatusSegmentState extends State<_CliUpdatesStatusSegment> {
  final _popover = TpPopoverController();

  @override
  void dispose() {
    _popover.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<CliUpdateCubit, CliUpdateState>(
      builder: (context, state) {
        final settled = state.phase == CliUpdatePhase.ready ||
            state.phase == CliUpdatePhase.failed;
        if (settled &&
            state.checkedCount == 0 &&
            state.phase != CliUpdatePhase.failed) {
          return const SizedBox.shrink();
        }
        final l10n = context.l10n;
        final cs = Theme.of(context).colorScheme;
        final styles = TpTextStyles.of(context);
        final count = state.entries.length;
        final active = count > 0;
        final label = count > 0
            ? (widget.compact
                ? '$count'
                : l10n.cli.updatePillCount(count: count))
            : (widget.compact ? '' : l10n.cli.updatePillNone);

        return TpActionMenuAnchor(
          controller: _popover,
          fixedPanelWidth: _CliUpdatesPanel.panelWidth,
          closeOnTapOutside: true,
          anchor: const TpAnchor(
            childAlignment: Alignment.bottomRight,
            overlayAlignment: Alignment.topRight,
            offset: Offset(0, -8),
          ),
          onOpen: () => unawaited(widget.onRefresh()),
          popoverBuilder: (context, menu) =>
              BlocBuilder<CliUpdateCubit, CliUpdateState>(
                builder: (context, state) => _CliUpdatesPanel(
                  state: state,
                  onRefresh: widget.onRefresh,
                  onUpdate: widget.onUpdate,
                  onUpdateAll: widget.onUpdateAll,
                ),
              ),
          child: Tooltip(
            message: l10n.cli.updatePillNone,
            child: TpHover(
              key: const Key('cli-updates-pill'),
              onTap: _popover.toggle,
              borderRadius: BorderRadius.circular(6),
              hoverColor: cs.onSurface.withValues(alpha: 0.07),
              padding: EdgeInsets.symmetric(
                horizontal: widget.compact ? 6 : 8,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Icon(
                    Icons.system_update_rounded,
                    size: 13,
                    color: active ? cs.primary : cs.onSurfaceVariant,
                  ),
                  if (label.isNotEmpty) ...[
                    const SizedBox(width: 6),
                    Text(
                      label,
                      style: styles.xs.copyWith(
                        color: active ? cs.primary : cs.onSurfaceVariant,
                        height: 1.0,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _CliUpdatesPanel extends StatelessWidget {
  const _CliUpdatesPanel({
    required this.state,
    required this.onRefresh,
    required this.onUpdate,
    required this.onUpdateAll,
  });

  static const double panelWidth = 380;
  static const double _listMaxHeight = 360;

  final CliUpdateState state;
  final Future<void> Function() onRefresh;
  final Future<void> Function(AgentId cli) onUpdate;
  final Future<void> Function() onUpdateAll;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final styles = TpTextStyles.of(context);
    final cs = Theme.of(context).colorScheme;
    final count = state.entries.length;
    final anyUpdating = state.updating.isNotEmpty;

    return SizedBox(
      key: const Key('cli-updates-panel'),
      width: panelWidth,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  count > 0
                      ? l10n.cli.updatePanelTitle(count: count)
                      : l10n.cli.updatePanelEmpty,
                  style: styles.xs.copyWith(
                    color: cs.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.8,
                    height: 1.0,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              TpButton(
                key: const Key('cli-update-all'),
                variant: TpButtonVariant.secondary,
                size: TpControlSize.small,
                onPressed:
                    count > 0 && !anyUpdating ? onUpdateAll : null,
                child: Text(l10n.cli.updateAll),
              ),
              const SizedBox(width: 2),
              TpIconButton(
                key: const Key('cli-updates-refresh'),
                icon: Icons.refresh_rounded,
                tooltip: l10n.cli.updateRefresh,
                size: TpIconButton.kCompactSize,
                compact: true,
                onTap: () => unawaited(onRefresh()),
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (state.phase == CliUpdatePhase.checking && count == 0)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 18),
              child: Center(
                child: Text(
                  l10n.cli.updateChecking,
                  style: styles.smColored(cs.onSurfaceVariant),
                ),
              ),
            )
          else if (count == 0)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 18),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.check_circle_outline_rounded,
                      size: 20,
                      color: cs.onSurfaceVariant.withValues(alpha: 0.6),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      l10n.cli.updatePanelEmpty,
                      style: styles.smColored(cs.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            )
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: _listMaxHeight),
              child: ListView.separated(
                shrinkWrap: true,
                padding: EdgeInsets.zero,
                itemCount: count,
                separatorBuilder: (_, _) => Divider(
                  height: 1,
                  color: cs.outlineVariant.withValues(alpha: 0.25),
                ),
                itemBuilder: (context, index) {
                  final entry = state.entries[index];
                  return _CliUpdateRow(
                    entry: entry,
                    updating: state.isUpdating(entry.cli),
                    onUpdate: onUpdate,
                  );
                },
              ),
            ),
          if (state.phase == CliUpdatePhase.failed) ...[
            Divider(height: 1, color: cs.outlineVariant.withValues(alpha: 0.25)),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
              child: Text(
                l10n.cli.updateFailed,
                style: styles.xs.copyWith(color: cs.error),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _CliUpdateRow extends StatelessWidget {
  const _CliUpdateRow({
    required this.entry,
    required this.updating,
    required this.onUpdate,
  });

  final CliUpdateEntry entry;
  final bool updating;
  final Future<void> Function(AgentId cli) onUpdate;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final styles = TpTextStyles.of(context);
    final cs = Theme.of(context).colorScheme;
    final registry = AgentCatalogScope.of(context);
    final name = cliDisplayName(entry.cli, l10n, registry: registry);
    final installed = displayCliVersion(
      entry.installed,
      l10n.cli.readinessVersionUnknown,
    );
    final latest = displayCliVersion(
      entry.latest,
      l10n.cli.readinessVersionUnknown,
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
      child: Row(
        children: [
          CliBrandIcon(
            cli: entry.cli,
            label: name,
            size: 26,
            borderRadius: 6,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: styles.smMediumColored(cs.onSurface),
                ),
                const SizedBox(height: 2),
                Text(
                  '$installed → $latest',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: styles.xs.copyWith(color: cs.onSurfaceVariant),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (updating)
            Text(
              l10n.cli.updateInstalling,
              style: styles.xs.copyWith(color: cs.onSurfaceVariant),
            )
          else
            TpButton(
              key: Key('cli-update-${entry.cli.value}'),
              variant: TpButtonVariant.secondary,
              size: TpControlSize.small,
              onPressed: () => unawaited(onUpdate(entry.cli)),
              child: Text(l10n.cli.updateSingle),
            ),
        ],
      ),
    );
  }
}
```

- [ ] **Step 5: 运行测试确认通过**

Run: `cd client && dart run tool/run_tests.dart test/widgets/workspace_status_bar/cli_updates_status_item_test.dart`

Expected: PASS（4 条用例）。若 `TpTextStyles.smColored` / `smMediumColored` 不存在，改用
`styles.sm.copyWith(color: ...)`；以现有 `scheduled_tasks_status_item.dart` 的用法为准。

- [ ] **Step 6: 提交**

```bash
git add client/lib/i18n/cli_en.i18n.json client/lib/i18n/cli_zh.i18n.json \
  client/lib/l10n client/lib/widgets/workspace_status_bar/cli_updates_status_item.dart \
  client/test/widgets/workspace_status_bar/cli_updates_status_item_test.dart
git commit -m "feat(cli): add CLI updates status bar pill and panel"
```

---

### Task 5: 接入 GlobalResourceManagerHost + 文档

**Files:**
- Modify: `client/lib/pages/home_workspace/global_resource_manager_host.dart`
- Modify: `docs/cli-architecture.md:251`

**Interfaces:**
- Consumes: Task 2/3/4 的全部产出；`SessionPreferencesCubit`、
  `ConnectionModeService`、`RemoteCliReadinessService`、
  `remoteSshProfileFromContext`、`installJobScopeForProfile`、
  `InstallJobRegistry.installCli`。
- Produces: 状态栏 item 在桌面端真正出现；启动、本地发现完成、平面切换、
  打开面板都触发检查。

- [ ] **Step 1: 增加 import**

在 `client/lib/pages/home_workspace/global_resource_manager_host.dart` 顶部加入：

```dart
import '../../cubits/cli_update_cubit.dart';
import '../../cubits/session_preferences_cubit.dart';
import '../../models/cli_binary_kind.dart';
import '../../services/app/connection_mode_service.dart';
import '../../services/cli/cli_update_checker.dart';
import '../../services/install/install_job_enqueue.dart';
import '../../services/install/install_job_registry.dart';
import '../../services/install/install_job_scope_resolver.dart';
import '../../services/remote/remote_cli_readiness.dart';
import '../../services/remote/remote_profile_context.dart';
import '../../widgets/workspace_status_bar/cli_updates_status_item.dart';
```

- [ ] **Step 2: 增加字段与生命周期**

在 `_GlobalResourceManagerHostState` 的字段区加入：

```dart
CliUpdateCubit? _cliUpdateCubit;
StreamSubscription<SessionPreferencesState>? _sessionPreferencesSub;
bool _localDiscoveryHandled = false;
String? _lastCliUpdatePlaneId;
```

在 `didChangeDependencies` 末尾加入：

```dart
_initCliUpdates();
```

在 `dispose()` 中加入（`super.dispose()` 之前）：

```dart
unawaited(_sessionPreferencesSub?.cancel());
_sessionPreferencesSub = null;
unawaited(_cliUpdateCubit?.close());
_cliUpdateCubit = null;
```

- [ ] **Step 3: 实现初始化、平面解析、检查与升级**

在 `_GlobalResourceManagerHostState` 内加入：

```dart
void _initCliUpdates() {
  if (_cliUpdateCubit != null) return;
  if (TpSidebarScope.maybeOf(context)?.isMobile ?? false) return;
  final registry = AgentCatalogScope.maybeOf(context);
  if (registry == null) return;

  final checker = CliUpdateChecker(registry: registry);
  _cliUpdateCubit = CliUpdateCubit(check: checker.check);

  final preferences = context.read<SessionPreferencesCubit>();
  _localDiscoveryHandled = preferences.localDiscoveryCompleted;
  _sessionPreferencesSub = preferences.stream.listen((state) {
    if (!state.localDiscoveryCompleted || _localDiscoveryHandled) return;
    _localDiscoveryHandled = true;
    _scheduleCliUpdateCheck();
  });

  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) _scheduleCliUpdateCheck();
  });
}

CliUpdatePlane _currentCliUpdatePlane() {
  final mode = context.read<ConnectionModeService>();
  if (!mode.isRemoteWorkPlane) {
    final preferences = context.read<SessionPreferencesCubit>();
    final probe = CliVersionProbe();
    return LocalCliUpdatePlane(
      executablePathOf: (cli) {
        final configured = preferences.configuredExecutablePath(cli).trim();
        return configured.isNotEmpty
            ? configured
            : preferences.discoveredExecutablePath(cli).trim();
      },
      probe: probe.installed,
      onResolved: (cli, installed, latest) {
        preferences.mergeBinaryVersion(
          cli: cli,
          kind: CliBinaryKind.cli,
          installed: installed,
          latest: latest,
        );
      },
    );
  }

  final profile = remoteSshProfileFromContext(context);
  if (profile == null) {
    return const RemoteCliUpdatePlane(
      id: 'remote:unbound',
      remoteInstalledVersionOf: _noRemoteVersion,
    );
  }
  final readiness = context.read<RemoteCliReadinessService>();
  final target = mode.isTermuxMode
      ? RuntimeTarget.termux()
      : RuntimeTarget.ssh(profile.id, label: profile.name);
  return RemoteCliUpdatePlane(
    id: target.id,
    remoteInstalledVersionOf: (cli) async {
      final result = await readiness.probe(
        target: target,
        cli: cli,
        includeVersion: true,
      );
      return result is RemoteCliReady ? result.version : null;
    },
  );
}

void _scheduleCliUpdateCheck() {
  unawaited(_refreshCliUpdates());
}

Future<void> _refreshCliUpdates() {
  final cubit = _cliUpdateCubit;
  if (cubit == null || !mounted) return Future<void>.value();
  final plane = _currentCliUpdatePlane();
  if (cubit.state.planeId != null && cubit.state.planeId != plane.id) {
    cubit.clear();
  }
  return cubit.check(plane);
}

Future<void> _updateCli(AgentId cli) async {
  final cubit = _cliUpdateCubit;
  if (cubit == null || !mounted || cubit.state.isUpdating(cli)) return;
  final jobs = context.read<InstallJobRegistry>();
  final isRemote = context.read<ConnectionModeService>().isRemoteWorkPlane;
  final scope = installJobScopeForProfile(
    remoteSshProfileFromContext(context),
  );
  final title = context.l10n.cli.installUpgrading;
  final plane = _currentCliUpdatePlane();

  cubit.markUpdating(cli, true);
  try {
    final result = await jobs.installCli(
      cli: cli,
      scope: scope,
      title: title,
    );
    if (!mounted || !result.success) return;

    final path = result.executablePath?.trim() ?? '';
    if (!isRemote && path.isNotEmpty) {
      // Keep the settings card and future probes on the freshly installed
      // binary, including when the installer put it somewhere new.
      final preferences = context.read<SessionPreferencesCubit>();
      preferences.mergeLocatedExecutables({cli: path});
      await preferences.setCliExecutablePathFor(cli, path);
    }

    final installed = await plane.installedVersion(cli);
    cubit.applyInstalledVersion(cli, installed);
  } finally {
    cubit.markUpdating(cli, false);
  }
}

Future<void> _updateAllClis() async {
  final cubit = _cliUpdateCubit;
  if (cubit == null || !mounted) return;
  final clis = [for (final entry in cubit.state.entries) entry.cli];
  await Future.wait(clis.map(_updateCli));
}
```

在同一文件顶部（`_noRemoteVersion` 不能是实例方法，放在类外）：

```dart
Future<String?> _noRemoteVersion(AgentId cli) async => null;
```

- [ ] **Step 4: 在 build 中检测平面变化并挂载 item**

在 `build` 的 `final homeController = ...` 之后加入：

```dart
final cliUpdateCubit = _cliUpdateCubit;
if (cliUpdateCubit != null) {
  final planeId = _currentCliUpdatePlane().id;
  if (planeId != _lastCliUpdatePlaneId) {
    _lastCliUpdatePlaneId = planeId;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _scheduleCliUpdateCheck();
    });
  }
}
```

在 `build` 中先构建状态栏，再按 cubit 是否为空决定是否包 provider。其余 item 的顺序
与参数保持原样，只在 `ScheduledTasksStatusItem` 之后插入新 item：

```dart
final workspaceStatusBar = WorkspaceStatusBar(
  leadingItems: [
    ManagedProviderUsageStatusItem(
      onManage: () => context.go(HomeGlobalView.managedProviders.homeLocation),
    ),
  ],
  trailingItems: [
    ScheduledTasksStatusItem(
      onEditAutomation: (automation) =>
          unawaited(_editAutomation(automation)),
      onManage: () => unawaited(
        showAutomationsPanelDialog(
          context,
          listScope: const AutomationListScope.all(),
          allowCreate: false,
        ),
      ),
    ),
    if (cliUpdateCubit != null)
      CliUpdatesStatusItem(
        onRefresh: _refreshCliUpdates,
        onUpdate: _updateCli,
        onUpdateAll: _updateAllClis,
      ),
    ProgressActivitiesStatusItem(workspaceId: workspaceId),
    ResourceUsageStatusItem(),
    SshHostsStatusItem(
      homeSshProfileId: () => homeController.current.sshProfileId,
      onManage: () => openSshProfilesManagement(context),
      onOpenTerminal: (profileId) =>
          _openSshHostTerminal(profileId, workspaceId ?? ''),
    ),
  ],
);

// 原来的 SessionUsageProgressBridge + StorageScanProgressBridge 保持在外层：
SessionUsageProgressBridge(
  child: StorageScanProgressBridge(
    child: cliUpdateCubit == null
        ? workspaceStatusBar
        : BlocProvider<CliUpdateCubit>.value(
            value: cliUpdateCubit,
            child: workspaceStatusBar,
          ),
  ),
)
```

- [ ] **Step 5: 更新架构文档**

在 `docs/cli-architecture.md` 的 `CliLatestVersionCapability` 行（约 251 行，表格单元格内）
末尾追加同一行的文字，不要把表格拆成多行：

```text
桌面端底部状态栏的批量更新检测复用同一 `LatestVersionSource`（`services/cli/cli_update_checker.dart`），不新增 capability；单个 CLI 的最新版本来源仍只由 agent 包注册。
```

- [ ] **Step 6: 分析 + 相关测试**

Run:

```bash
cd client && flutter analyze
cd client && dart run tool/run_tests.dart \
  test/services/cli/cli_version_display_test.dart \
  test/services/cli/cli_update_checker_test.dart \
  test/cubits/cli_update_cubit_test.dart \
  test/widgets/workspace_status_bar/cli_updates_status_item_test.dart \
  test/widgets/workspace_status_bar/scheduled_tasks_status_item_test.dart \
  test/pages/config/cli_config_section_test.dart
```

Expected: analyze 0 error；全部测试 PASS。

- [ ] **Step 7: 提交**

```bash
git add client/lib/pages/home_workspace/global_resource_manager_host.dart \
  docs/cli-architecture.md
git commit -m "feat(cli): wire CLI updates into the workspace status bar"
```

---

## Self-Review

**Spec coverage**
- 状态栏入口 / pill 计数 / 0 态 / 空态 → Task 4。
- 单行与全部更新、并行入队 → Task 4（回调）+ Task 5（`_updateAllClis` 并行）。
- 启动检查、本地发现完成、打开面板、手动刷新、平面切换 → Task 5。
- 本地/远端平面、远端最新版本 app 侧获取 → Task 2 + Task 5。
- 失败保留旧数据、单条失败跳过 → Task 2 + Task 3。
- 桌面端限定、无后台轮询 → Task 5 + Global Constraints。
- l10n 10 个 key → Task 4。
- 文档 → Task 5。

**Placeholder scan**
- 无 TBD/TODO；所有代码步骤包含完整实现。
- Task 4 Step 5 若 `smColored` 不存在，给出了明确替代（以现有 item 为准）。

**Type consistency**
- `CliUpdateChecker.check` 在 Task 2 定义为返回
  `Future<CliUpdateCheckResult>`；Task 3 的 `CliUpdateCheck` 与 Task 5 的
  `CliUpdateCubit(check: checker.check)` 一致。
- `CliUpdateState.checkedCount` / `entries` / `planeId` / `isUpdating` 在
  Task 3 定义，Task 4/5 使用同名成员。
- `CliUpdateEntry.installed` 非空；`applyInstalledVersion` 仍接受 `String?`
  并在 null 时 no-op。
- `CliUpdatesStatusItem` 的三个回调签名在 Task 4 定义，Task 5 传入的方法签名一致。

**Intentional refinements vs the spec**
- 行内进度只显示 `安装中…` 并禁用按钮，不订阅 `InstallJobRegistry.watch`：
  全局安装进度已由 `ProgressActivitiesStatusItem` 展示，避免 UI 再依赖安装键。
- 检测失败且 `checkedCount == 0` 时胶囊仍显示（而不是隐藏），让用户能打开面板
  重试；成功后仍按 `checkedCount > 0` 规则决定是否显示。
- `CliUpdateEntry.installed` 设为非空：条目只在已安装版本已知时创建。
