# Spec 1/1B-1 契约地基与依赖隔离门禁 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 为 1B 的 claude 包迁移铺好可复用、可自动校验的地基——把 spec 的"依赖方向/零 Flutter/纯容器"约束变成 CI 可执行的门禁，确立"纯数据 model 下沉 common + app re-export facade"的标准流程，并把 bundle 契约测试去硬编码。

**Architecture:** 本计划不迁移 claude 的 50 个文件、不定义端口方法签名、不碰 `services/cli/`。它只做三件确定、机械、可独立验证的事：(1) 在 `teampilot-agents-bundle` 加架构门禁测试，静态断言依赖方向；(2) 把 3 个零依赖纯数据 model 下沉 `teampilot-common`，app 原路径改一行 `export` facade 保持所有现有 import 零改动；(3) 把 bundle 契约测试改成 alias/id-agnostic。端口签名、能力接口搬移、claude 迁移全部留给 1B-2/1B-3。

**Tech Stack:** Dart 3.13 / Flutter（app）、纯 Dart 包（`teampilot_common`）、`package:test`、`dart:io` 静态扫描、`dart run tool/run_tests.dart --package <path>`。

## Global Constraints

- 执行根：本计划所有命令的 cwd 为 SDD worktree 根 `/home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a`；文中 `cd client` 即 `cd <worktree>/client`，文件路径均为仓库根相对。
- 包名（`pubspec.yaml` 的 `name`）只能用小写字母/数字/下划线；目录名可用连字符。`teampilot-common`→`teampilot_common` 等映射沿用 1A。
- `teampilot-common` 运行时零 Flutter、**不得 import 任何 `package:flutter/`**。
- app 源码不得出现具体 agent 标识；agent 包不得出现 `package:teampilot/` 开头的 import；agent 包之间不得互相 import。
- `teampilot-agents/` 是纯容器，无 `pubspec.yaml` / `lib/` / `build.yaml`。
- 生成物 `register_all.g.dart` 提交 git；`build_runner` 从 `client/packages/teampilot-agents/teampilot-agents-bundle/` 目录内调用，规范命令为 `dart run build_runner build`（不带 `--delete-conflicting-outputs`，该 flag 在 build_runner 2.17.1 已移除）。
- 实际依赖版本以 `client/pubspec.lock` 为准；新增依赖用 caret 约束。`package:meta` 与 `package:collection` 已在 lock 中（本计划不新增依赖）。
- **绝不直接调用 `flutter test`**；一律 `cd client && dart run tool/run_tests.dart <path/option>`。内层 `flutter analyze --no-fatal-infos --no-fatal-warnings`；单文件用 `dart run tool/run_tests.dart <path>`。
- 每个 Task 结束都要 `git commit`；提交只含本 Task 文件、用显式路径，绝不 `git add -A` / `git commit -a`。`client/packages/**` 下的 `pubspec.lock`、`build/` 为既有 housekeeping 产物，不提交、不删除、不修改。
- 本计划范围内**不修改** `client/lib/services/cli/` 下任何现有文件、`app_shell.dart`、`CliToolRegistry`、`CliBootstrap`、`built_in_cli_tools.dart`、`client/pubspec.yaml`、`client/pubspec.lock`。

## Scope Check（1B 的切分，来自 writing-plans）

Spec §9 的 1B 覆盖面经实测远超单计划容量：claude 目录 50 文件、63 个 app 内部直接依赖（声明约 130 个具名类型）、传递闭包 1888 文件/744 含 Flutter；`registry/capabilities/` 35 文件反向引用 62 个 app 文件；其余 8 个 CLI 有 8 处反向 import claude。且 spec §5.3 把"63 依赖逐文件映射到 common/api/端口"明确 defer 为实现阶段工作、由 analyze 与契约测试兜底——**端口方法签名是开放设计，不在计划阶段定稿**（预先写全会臆测接口）。故 1B 拆为三个独立可验证的检查点，各单独成计划：

| 检查点 | 范围 | 计划 |
|--------|------|------|
| **1B-1（本计划）** | 契约地基：依赖隔离门禁 + 纯数据 model 下沉 + facade 模式 + bundle 契约测试去硬编码 | 本文 |
| 1B-2 | claude 50 文件迁入包；端口按实际调用点 TDD 增量扩展；30+ 能力接口搬进 api；3 个 Flutter UI 改走 `AgentUiFactory`；带 Flutter/CliTool 的 model 随身份策略下沉/隔离 | 另出 |
| 1B-3 | app 侧 8 组端口实现与 `CliBootstrap` 注入、8 个旧 CLI 经 legacy adapter 进同一 `AgentRegistry`、`app_shell.dart` 接线、过渡 facade、arb 补键、全量测试 | 另出 |

**本计划明确不含（spec 项由 1B-2/1B-3 覆盖，非遗漏）**：8 组端口方法签名定稿、能力接口 `Agent*` 重命名与搬移、`claude/` 50 文件迁移、3 个 UI 工厂、`legacy adapter`、`app_shell` 接线、`CliTool→AgentId` 身份迁移（Spec 10）、`arb` 补键、`hook_entry`/`app_provider_config`/`cli_preset`/`session_usage`/`mcp_server_spec` 等带 `foundation`/`CliTool` 纠缠 model 的下沉。

## File Structure

```
client/packages/teampilot-agents/teampilot-agents-bundle/test/
  agent_boundary_test.dart          # 新增：架构依赖方向门禁（Task 1）
  agent_manifest_consistency_test.dart  # 改：alias/id-agnostic（Task 3）
client/packages/teampilot-common/
  lib/teampilot_common.dart         # 改：+3 行 export（Task 2）
  lib/src/models/
    credential_link_result.dart    # 新增：从 client/lib/models 迁入（Task 2）
    credential_probe.dart          # 新增：从 client/lib/models 迁入（Task 2）
    credential_action_result.dart  # 新增：从 client/lib/models 迁入（Task 2）
  test/credential_models_test.dart # 新增：3 个类型的单测（Task 2）
client/lib/models/
  credential_link_result.dart      # 改：→ 一行 export facade（Task 2）
  credential_probe.dart            # 改：→ 一行 export facade（Task 2）
  credential_action_result.dart    # 改：→ 一行 export facade（Task 2）
```

re-export facade 的作用：现有 21+18+5 处 `import '../../../../models/credential_*.dart'` 等相对 import 全部解析到 facade，facade 再 `export` common 的同一类型，类型身份不变、app 代码零改动。

---

### Task 1: 依赖隔离门禁测试（teampilot-agents-bundle）

**Files:**
- Create: `client/packages/teampilot-agents/teampilot-agents-bundle/test/agent_boundary_test.dart`

**Interfaces:**
- Consumes: `dart:io` (`Directory`/`File`)、`package:test/test.dart`；bundle 包已有 `test` dev_dep。
- Produces: 4 个契约测试，断言 spec D3/D4 的依赖方向约束。CI 现有的 `Agent package tests` step 已运行 `--package packages/teampilot-agents/teampilot-agents-bundle`，本文件会自动被跑到，无需改 CI。

**背景**：`dart test` 在 `--package` runner 下以包根为 cwd（1A 的 `agent_manifest_consistency_test.dart` 已用 `Directory.current.path` 并验证成立）。相对 bundle 包根：容器目录 = `..`，common 包 = `../../teampilot-common`。`teampilot-agent-` 前缀（连字符结尾）天然排除 `teampilot-agents-bundle` / `teampilot-agents-builder`（它们以 `teampilot-agents-` 开头）。

- [ ] **Step 1: 写门禁测试**

`client/packages/teampilot-agents/teampilot-agents-bundle/test/agent_boundary_test.dart`
```dart
import 'dart:io';

import 'package:test/test.dart';

/// Statically enforces the 1B dependency-direction invariants from the
/// design spec (§1/§5): common stays pure Dart, agent packages never reach
/// into the app, never import each other, and the container stays pure.
void main() {
  final container = Directory('..');
  final commonLib = Directory('../../teampilot-common/lib');

  List<File> dartFilesUnder(Directory dir) => dir
      .listSync(recursive: true, followLinks: false)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'))
      .toList();

  Set<String> agentDirs() => container
      .listSync()
      .whereType<Directory>()
      .map((d) => d.uri.pathSegments.where((s) => s.isNotEmpty).last)
      .where((name) => name.startsWith('teampilot-agent-'))
      .toSet();

  test('teampilot-common is pure Dart (no flutter imports)', () {
    final files = dartFilesUnder(commonLib);
    expect(files, isNotEmpty, reason: 'common/lib must contain dart sources');
    for (final file in files) {
      final source = file.readAsStringSync();
      expect(
        source.contains('package:flutter/'),
        isFalse,
        reason: '${file.path} imports Flutter; common must stay pure Dart',
      );
    }
  });

  test('agent packages never import the app package', () {
    final dirs = agentDirs();
    expect(dirs, isNotEmpty, reason: 'expected at least one agent package');
    for (final dir in dirs) {
      final lib = Directory('../$dir/lib');
      if (!lib.existsSync()) continue;
      for (final file in dartFilesUnder(lib)) {
        final source = file.readAsStringSync();
        expect(
          RegExp(r"import\s+'package:teampilot/").hasMatch(source),
          isFalse,
          reason: '${file.path} imports package:teampilot/ (app)',
        );
      }
    }
  });

  test('agent packages do not import other agent packages', () {
    final packageNames = agentDirs()
        .map((dir) => dir.replaceAll('-', '_'))
        .toSet();
    for (final dir in agentDirs()) {
      final lib = Directory('../$dir/lib');
      if (!lib.existsSync()) continue;
      final self = dir.replaceAll('-', '_');
      for (final file in dartFilesUnder(lib)) {
        final source = file.readAsStringSync();
        for (final match in RegExp(
          r"import\s+'package:(teampilot_agent_[a-z0-9_]+)/",
        ).allMatches(source)) {
          final imported = match.group(1)!;
          expect(
            packageNames.contains(imported) && imported != self,
            isFalse,
            reason: '${file.path} imports another agent package $imported',
          );
        }
      }
    }
  });

  test('teampilot-agents container holds only packages (no package files)', () {
    for (final name in const ['pubspec.yaml', 'build.yaml']) {
      expect(File('../$name').existsSync(), isFalse,
          reason: 'container must not contain $name');
    }
    expect(Directory('../lib').existsSync(), isFalse,
        reason: 'container must not contain lib/');
  });
}
```

- [ ] **Step 2: 运行门禁测试（应对 1A 现状全绿，作为回归护栏）**

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agents-bundle
```
Expected: `All tests passed!`（含原有 2 个 consistency 测试 + 新增 4 个门禁测试）。这些断言针对 1A 已满足的约束，是回归护栏而非 TDD 红。

- [ ] **Step 3: Commit**

```bash
cd /home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a && \
  git add client/packages/teampilot-agents/teampilot-agents-bundle/test/agent_boundary_test.dart && \
  git commit -m "test(agents): add static dependency-boundary gate for 1B" -- \
    client/packages/teampilot-agents/teampilot-agents-bundle/test/agent_boundary_test.dart
```

---

### Task 2: 纯数据 model 下沉 common + app re-export facade

**Files:**
- Create: `client/packages/teampilot-common/lib/src/models/credential_link_result.dart`
- Create: `client/packages/teampilot-common/lib/src/models/credential_probe.dart`
- Create: `client/packages/teampilot-common/lib/src/models/credential_action_result.dart`
- Create: `client/packages/teampilot-common/test/credential_models_test.dart`
- Modify: `client/packages/teampilot-common/lib/teampilot_common.dart`（+3 export）
- Modify: `client/lib/models/credential_link_result.dart` → facade
- Modify: `client/lib/models/credential_probe.dart` → facade
- Modify: `client/lib/models/credential_action_result.dart` → facade

**Interfaces:**
- Consumes: 3 个 model 均为零 import/零 export 的纯 Dart（已核实）。
- Produces: `package:teampilot_common/teampilot_common.dart` 暴露 `CredentialLinkResult`、`CredentialStatus`、`CredentialProbe`、`CredentialActionFailureCode`、`CredentialActionFailure`、`CredentialActionResult`。app 侧 `client/lib/models/credential_*.dart` 成为仅 `export` 的 facade，符号与原文件完全一致，所有现有相对 import 无需改动。

- [ ] **Step 1: 写失败测试（红）**

`client/packages/teampilot-common/test/credential_models_test.dart`
```dart
import 'package:teampilot_common/teampilot_common.dart';
import 'package:test/test.dart';

void main() {
  test('CredentialLinkResult exposes the four link outcomes', () {
    expect(CredentialLinkResult.values, [
      CredentialLinkResult.alreadyPresent,
      CredentialLinkResult.linked,
      CredentialLinkResult.copied,
      CredentialLinkResult.missing,
    ]);
  });

  test('CredentialProbe.isReady reflects status', () {
    const ready = CredentialProbe(
      providerId: 'p',
      status: CredentialStatus.ready,
      credentialPath: '/home/.claude',
    );
    const missing = CredentialProbe(
      providerId: 'p',
      status: CredentialStatus.missing,
      credentialPath: '/home/.claude',
    );
    expect(ready.isReady, isTrue);
    expect(missing.isReady, isFalse);
    expect(ready.updatedAt, isNull);
    expect(ready.providerId, 'p');
  });

  test('CredentialActionResult success and failure factories', () {
    expect(CredentialActionResult.success.ok, isTrue);
    expect(CredentialActionResult.success.failure, isNull);

    final unsupported = CredentialActionResult.unsupported();
    expect(unsupported.ok, isFalse);
    expect(unsupported.failure!.code,
        CredentialActionFailureCode.unsupported);

    final unavailable = CredentialActionResult.serviceUnavailable();
    expect(unavailable.failure!.code,
        CredentialActionFailureCode.serviceUnavailable);

    final custom = CredentialActionResult.failure(
      const CredentialActionFailure(
        code: CredentialActionFailureCode.invalidCredential,
        detail: 'bad',
        exitCode: 2,
      ),
    );
    expect(custom.failure!.detail, 'bad');
    expect(custom.failure!.exitCode, 2);
  });
}
```

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-common test/credential_models_test.dart
```
Expected: FAIL（编译错误：`package:teampilot_common/...` 尚未导出这些类型）。

- [ ] **Step 2: 把 3 个 model 复制进 common**

`client/packages/teampilot-common/lib/src/models/credential_link_result.dart`
```dart
/// Result of linking a provider's credential path into a shared home.
///
/// Claude-only outcome vocabulary (global `~/.claude` link vs isolated copy).
enum CredentialLinkResult { alreadyPresent, linked, copied, missing }
```

`client/packages/teampilot-common/lib/src/models/credential_probe.dart`
```dart
/// Credential readiness state for a provider row.
enum CredentialStatus { missing, ready }

/// Credential readiness probe result for a provider row.
class CredentialProbe {
  const CredentialProbe({
    required this.providerId,
    required this.status,
    required this.credentialPath,
    this.updatedAt,
  });

  final String providerId;
  final CredentialStatus status;
  final String credentialPath;
  final DateTime? updatedAt;

  bool get isReady => status == CredentialStatus.ready;
}
```

`client/packages/teampilot-common/lib/src/models/credential_action_result.dart`
```dart
/// Outcome of a provider credential login / import / revoke action.
enum CredentialActionFailureCode {
  unsupported,
  serviceUnavailable,
  providerNotFound,
  pathRequired,
  sourceMissing,
  sourceUnreadable,
  providerEntryMissing,
  invalidCredential,
  destinationExists,
  requiredFileMissing,
  loginFailed,
  loginProcessError,
  revokeFailed,
  verifyFailed,
  statusRefreshFailed,
}

class CredentialActionFailure {
  const CredentialActionFailure({
    required this.code,
    this.detail,
    this.path,
    this.providerId,
    this.availableProviderIds = const [],
    this.exitCode,
  });

  final CredentialActionFailureCode code;
  final String? detail;
  final String? path;
  final String? providerId;
  final List<String> availableProviderIds;
  final int? exitCode;
}

class CredentialActionResult {
  const CredentialActionResult._({required this.ok, this.failure});

  final bool ok;
  final CredentialActionFailure? failure;

  static const success = CredentialActionResult._(ok: true);

  factory CredentialActionResult.failure(CredentialActionFailure failure) {
    return CredentialActionResult._(ok: false, failure: failure);
  }

  factory CredentialActionResult.unsupported() {
    return CredentialActionResult.failure(
      const CredentialActionFailure(
        code: CredentialActionFailureCode.unsupported,
      ),
    );
  }

  factory CredentialActionResult.serviceUnavailable() {
    return CredentialActionResult.failure(
      const CredentialActionFailure(
        code: CredentialActionFailureCode.serviceUnavailable,
      ),
    );
  }
}
```

> 注：`credential_link_result.dart` 原注释含 "lives in the claude CLI directory per the CLI-architecture convention"，下沉后该句过时，已在复制时删除；其余两个文件逐字复制。

- [ ] **Step 3: common barrel 追加 export**

将 `client/packages/teampilot-common/lib/teampilot_common.dart` 改为：
```dart
export 'src/agent_id.dart';
export 'src/models/credential_action_result.dart';
export 'src/models/credential_link_result.dart';
export 'src/models/credential_probe.dart';
```

- [ ] **Step 4: 运行 common 测试（绿）**

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-common
```
Expected: `All tests passed!`（原 6 个 agent_id 测试 + 新增 3 个）。

- [ ] **Step 5: app 侧原路径改 re-export facade**

`client/lib/models/credential_link_result.dart` 全文替换为：
```dart
export 'package:teampilot_common/teampilot_common.dart'
    show CredentialLinkResult;
```

`client/lib/models/credential_probe.dart` 全文替换为：
```dart
export 'package:teampilot_common/teampilot_common.dart'
    show CredentialStatus, CredentialProbe;
```

`client/lib/models/credential_action_result.dart` 全文替换为：
```dart
export 'package:teampilot_common/teampilot_common.dart'
    show CredentialActionFailureCode, CredentialActionFailure,
        CredentialActionResult;
```

- [ ] **Step 6: 验证 app 零行为变化**

```bash
cd client && flutter pub get && flutter analyze --no-fatal-infos --no-fatal-warnings
```
Expected: 退出码 0。若有 `unused_import`/` ambiguities` 之类的新 error，说明 facade 的 `show` 符号不全，按 analyze 提示补齐对应符号名（facade 必须导出原文件的全部公开符号）。

再跑一个直接依赖这些 model 的既有测试确认类型身份一致：
```bash
cd client && dart run tool/run_tests.dart test/services/cli/agent_registration_test.dart
```
Expected: `All tests passed!`（该测试触达 app 的 import 图）。

- [ ] **Step 7: Commit**

```bash
cd /home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a && \
  git add client/packages/teampilot-common/lib/teampilot_common.dart \
          client/packages/teampilot-common/lib/src/models/credential_link_result.dart \
          client/packages/teampilot-common/lib/src/models/credential_probe.dart \
          client/packages/teampilot-common/lib/src/models/credential_action_result.dart \
          client/packages/teampilot-common/test/credential_models_test.dart \
          client/lib/models/credential_link_result.dart \
          client/lib/models/credential_probe.dart \
          client/lib/models/credential_action_result.dart && \
  git commit -m "refactor(agents): move pure credential models into teampilot-common with app re-export facades" -- \
    client/packages/teampilot-common/lib/teampilot_common.dart \
    client/packages/teampilot-common/lib/src/models/credential_link_result.dart \
    client/packages/teampilot-common/lib/src/models/credential_probe.dart \
    client/packages/teampilot-common/lib/src/models/credential_action_result.dart \
    client/packages/teampilot-common/test/credential_models_test.dart \
    client/lib/models/credential_link_result.dart \
    client/lib/models/credential_probe.dart \
    client/lib/models/credential_action_result.dart
```

---

### Task 3: bundle 契约测试去硬编码（alias/id-agnostic）

**Files:**
- Modify: `client/packages/teampilot-agents/teampilot-agents-bundle/test/agent_manifest_consistency_test.dart`

**Interfaces:**
- Consumes: 生成物 `lib/register_all.g.dart`；`package:test/test.dart`、`dart:io`。
- Produces: 契约测试不再假设 `a0` 是 claude、不再写死 `'claude'`，为 1B-2 加入第二个 agent 时铺路（对应 spec §15.5 的 M1 前置，提前到本计划完成）。

- [ ] **Step 1: 改写测试**

`client/packages/teampilot-agents/teampilot-agents-bundle/test/agent_manifest_consistency_test.dart` 全文替换为：
```dart
import 'dart:io';

import 'package:test/test.dart';

const _apiPackage = 'teampilot_agent_api';

void main() {
  final bundleDir = Directory.current.path;

  test('generated registry registers every imported agent barrel', () {
    final generated = File('$bundleDir/lib/register_all.g.dart').readAsStringSync();
    expect(generated, contains('void registerAllAgents('));
    expect(generated, contains('registry.defaultId = const common.AgentId('));
    expect(generated, isNot(contains('if (id ==')));

    // alias-agnostic: collect registered class names via aN.Xxx(context).
    final registrations = RegExp(r'registry\.register\(a\d+\.(\w+)\(context\)\);')
        .allMatches(generated)
        .map((m) => m.group(1)!)
        .toList();
    expect(registrations, isNotEmpty,
        reason: 'generated file must register at least one agent');
    expect(registrations.toSet().length, registrations.length,
        reason: 'each registered class must be unique');

    // Each agent barrel import (as aN) maps to exactly one registration.
    final agentImports = RegExp(
      r"import 'package:(teampilot_agent_[a-z0-9_]+)/[^']+' as a\d+;",
    ).allMatches(generated).where((m) => m.group(1) != _apiPackage).toList();
    expect(agentImports.length, registrations.length,
        reason: 'one register() per imported agent barrel');
  });

  test('manifest imports match bundle pubspec agent path deps', () {
    final manifest =
        File('$bundleDir/lib/agent_manifest.dart').readAsStringSync();
    final pubspec = File('$bundleDir/pubspec.yaml').readAsStringSync();
    final importNames = RegExp(r"import 'package:([a-z0-9_]+)/")
        .allMatches(manifest)
        .map((m) => m.group(1)!)
        .where((name) =>
            name.startsWith('teampilot_agent_') && name != _apiPackage)
        .toSet();
    final depNames = RegExp(r'^  (teampilot_agent_[a-z0-9_]+):$', multiLine: true)
        .allMatches(pubspec)
        .map((m) => m.group(1)!)
        .where((name) => name != _apiPackage)
        .toSet();
    expect(importNames, equals(depNames));
  });
}
```

- [ ] **Step 2: 运行 bundle 测试（绿）**

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agents-bundle
```
Expected: `All tests passed!`。当前生成物只注册 claude（`a0.ClaudeAgentDefinition`），新断言 `registrations.length == 1`、`agentImports.length == 1` 成立。

- [ ] **Step 3: Commit**

```bash
cd /home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a && \
  git add client/packages/teampilot-agents/teampilot-agents-bundle/test/agent_manifest_consistency_test.dart && \
  git commit -m "test(agents): make bundle registry contract alias/id-agnostic" -- \
    client/packages/teampilot-agents/teampilot-agents-bundle/test/agent_manifest_consistency_test.dart
```

---

### Task 4: 1B-1 验收与记录

**Files:**
- Modify: `docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md`（追加 §16 1B-1 完成记录）

**Interfaces:**
- Consumes: Task 1–3 全部产出。
- Produces: spec 的 1B-1 完成记录，作为 1B-2 的入口事实源。

- [ ] **Step 1: 内层全量验证**

```bash
cd client && flutter pub get && flutter analyze --no-fatal-infos --no-fatal-warnings
cd client && dart run tool/run_tests.dart --package packages/teampilot-common
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-api
cd client && dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agent-claude
cd client && dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agents-bundle
cd client && dart run tool/run_tests.dart test/services/cli/agent_registration_test.dart
```
Expected: 全部退出码 0；`flutter analyze` 基线非致命 info/warning（"63 issues" 类）不是失败。

- [ ] **Step 2: 生成物确定性与门禁生效验证**

从 bundle 目录重跑生成器并确认无漂移：
```bash
cd client/packages/teampilot-agents/teampilot-agents-bundle && flutter pub get && dart run build_runner build
cd /home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a && \
  git diff --exit-code -- client/packages/teampilot-agents/teampilot-agents-bundle/lib/register_all.g.dart
```
Expected: `git diff --exit-code` 退出 0（生成物未变）。

主动验证门禁能拦违规（临时注入、随即还原，不改任何提交内容）。门禁测试只读 `dart:io`/`package:test`、不 import common，所以注入的坏 import 不会让 bundle 测试编译失败，只会触发文本断言：
```bash
cd client && printf "\nimport 'package:flutter/material.dart';\n" >> packages/teampilot-common/lib/src/agent_id.dart
cd client && dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agents-bundle
cd client && git checkout -- packages/teampilot-common/lib/src/agent_id.dart
```
Expected: 门禁测试**失败**（`common must stay pure Dart`），随后 `git checkout --` 还原。关键是门禁确实报错；还原后再跑一次 `--package ...bundle` 确认恢复全绿，且 `git status --short` 无残留改动。

- [ ] **Step 3: 全量 suite（按 §15.8 规则处理并发抖动）**

```bash
cd client && dart run tool/run_tests.dart
```
Expected: 绝大多数用例通过。按 spec §15.8，全量并发下可能偶发 1 个 `loading ...` 抖动（与 1A 无关的既有现象）：若出现，单独运行该文件确认 `All tests passed!` 即视为通过，并如实记录，不视为代码回归。全量 suite 约 22 分钟，后台运行并等待完成通知。

- [ ] **Step 4: 追加 spec §16 完成记录并提交**

向 `docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md` 追加一节 `## 16. 1B-1 完成记录（契约地基与依赖隔离门禁）`，写入**具体**结果：日期 2026-11-10、4 个 Task 的提交 SHA、各验证命令与退出码、门禁注入-拦截-还原的实测结论、全量 suite 结果（含任何抖动及单跑确认）、下沉的 3 个 model 与 facade 清单、以及**明确的 1B-2 入口**：端口签名按 claude 实际调用点 TDD 增量扩展、能力接口搬移、claude 50 文件迁移、带 Flutter/CliTool model 的身份策略处理。无占位符、无"通过/不通过"二选一。

```bash
cd /home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a && \
  git add docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md && \
  git commit -m "docs: record 1B-1 completion and 1B-2 entry conditions" -- \
    docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md
```

---

## Self-Review

**Spec coverage（本计划覆盖的 spec 项）**：
- §5.1 common 纯 Dart 零 Flutter → Task 1 门禁断言 + Task 2 下沉的 3 个 model 均零 Flutter。带 Flutter/CliTool 的 model 明确列入 1B-2（非遗漏，见 Scope Check）。
- §5.1 re-export facade 模式（`export 'package:teampilot_common/...'`）→ Task 2 落实并验证 app 零改动。
- §1/§5 依赖方向（app 零具体 agent 标识、agent 包无 `package:teampilot/`、互不 import、纯容器）→ Task 1 门禁覆盖后三条；"app 零具体 agent 字面量"属 Spec 10 终态且 1B 过渡期存在 facade/adapter 例外，门禁不误报，留 Spec 10。
- §15.5 的 M1（bundle 契约测试去 `a0`/`'claude'` 硬编码）→ Task 3 提前完成。
- §10 契约测试兜底 → Task 1/2/3 全部为契约/单测。

**Placeholder scan**：无 TBD/TODO/`...`/`写明`/`二选一`/`Similar to Task`，所有代码块完整、命令含期望输出。

**Type consistency**：
- Task 2 复制的 3 个 model 类名/枚举值/factory 名与 `credential_models_test.dart` 引用逐字一致（`CredentialLinkResult`、`CredentialStatus`/`CredentialProbe`、`CredentialActionFailureCode`/`CredentialActionFailure`/`CredentialActionResult.success`/`.unsupported()`/`.serviceUnavailable()`/`.failure()`）。
- facade 的 `show` 符号 = 各原文件公开符号全集；barrel `export` 路径 = 3 个新文件路径。
- Task 3 的正则 `a\d+\.(\w+)` 与实际生成物 `a0.ClaudeAgentDefinition(context)` 匹配；`as a\d+;` 只匹配 agent barrel（api 用 `as api`、common 用 `as common`，均不匹配）。
- Task 1 `agentDirs()` 的 `teampilot-agent-` 前缀排除 `teampilot-agents-bundle`/`-builder`。

**1B 全局**：本计划是检查点 ①，1B-2/1B-3 另出计划（见 Scope Check 表），符合 writing-plans 的 scope check。
