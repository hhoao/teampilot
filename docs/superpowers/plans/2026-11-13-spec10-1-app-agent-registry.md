# Spec 10.1 Implementation Plan — `AppAgentRegistry` 最小生产接线 + 第一批 metadata 去枚举

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 让宿主拿得到一个可用的 `AgentRegistry`（`registerAllAgents` + `AgentContext` + 8 端口），并把第一批「按 `CliTool` 穷尽 switch 的纯表现」改成查 `AgentMetadata`——用**一个有真实消费者的端到端闭环**验证「agent 包提供信息 → registry → 宿主查询」，为后续删除 `CliTool.xxx` 铺路。

**Architecture:** 这是 Spec 10 的第一个子项目。当前 `client/lib` 里 `AgentRegistry` 引用 0、`registerAllAgents` 生产调用 0，宿主全靠 `CliToolRegistry.builtIn()`。10.1 新增一个 app 侧 `AppAgentRegistry` 单例（内部持有 `api.AgentRegistry` + `AgentContext`），在 bootstrap wiring 里装配，**旧 `CliToolRegistry` 路径零改动（双轨）**。`AgentPorts` 的 8 组端口里只有 `AgentFileSystem` / `AgentLogger` 有真实消费者；其余 6 组按「真实薄适配 / 诚实 no-op + 注释」处理，不猜签名（§19.3#2）。第一批宿主改造选 3 个纯数据 switch（`cliBrandIconKey` / `usageCliLabel` / `usageCliColor`），把它们从「穷尽 `switch (cli)`」改成「查 `AgentMetadata`」——claude 包的 metadata 已存在，只需扩展字段。

**Tech Stack:** Dart / Flutter；`package:teampilot_agent_api`、`package:teampilot_common`、`package:teampilot_agent_claude`；测试一律 `RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart`。

## Global Constraints

- 只在 worktree `/home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a` 内操作；**永不触碰** `/home/hhoa/git/hhoa/teampilot/`（main checkout）。
- **绝不直接调用 `flutter test`**；测试一律 `cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart <paths/options>`。内层 `flutter analyze --no-fatal-infos --no-fatal-warnings` 退出 0、`error •` 为 0。
- **merge 后的 analyze 基线是 82 issues / 0 errors**。
- `teampilot-agent-api` 依赖白名单：`flutter`、`path`、`teampilot_common`、`ai_message_core`；`teampilot-common` 零 Flutter；`teampilot-agent-claude` 不得 import `package:teampilot/`。
- **双轨**：旧 `CliToolRegistry` / `CliTool` / `CliToolDefinition` 全部保留、不改行为；`AppAgentRegistry` 是新链路，只服务本计划新增的查询。
- **不删 `CliTool`、不删任何 `switch (cli)` 之外的逻辑、不迁 per-CLI 文件、不改运行时行为**（新链路当前无 UI 消费者，只被测试与本计划的 3 处宿主改造调用）。
- 每个 Task 一个 commit；显式路径 `git add`；不 merge、不 PR；`dart format` 只跑碰过的文件。
- 锁文件提交前 `git -C <worktree> checkout -- <显式路径>` 还原。
- `register_all.g.dart` sha256 必须仍是 `e5777f2bf5034d08ca83b87aa785a58cae05670cafd07cb400b63735a634f985`。
- **全量 suite 基线（Spec 10 入口复核，2026-11-13）**：`15:40 +12648 ~2 -4`，EXIT=1 = 2 个 main 侧确定性断言失败（`work_home_step` / `startup_gate`）+ 2 个偶发 `loading` 抖动（单跑消失）。不修、不豁免；Task 4 按此集合比对，出现断言类第 4 类 → `BLOCKED`。

---

## Scope Check

- `AgentPorts` 8 组端口的真实落点（实测）：`fileSystem` = `HomeStorage.fs`；`logger` = `AppAgentLogger`；`storage` 可基于 `HomeStorage.home` + `fs` 的 JSON 读写（`HomeStorage` 无 `readJson`/`writeJson`）；`processRunner` = `Process.run`；`hookRuntime` = `GlueScriptBuilder.build`；`acpRuntime` = `built_in_cli_tools` 的 `locateAdapter` 函数；`modelCatalog`（`providers(AgentId)`）与 `localization`（`label(key)`）**当前无真实调用点**，且签名与 app 现有 `ProviderCapability.catalogSources` / `AppLocalizations`（需 BuildContext）不匹配 → 这两组按「诚实 no-op + 注释」处理，不猜签名（§19.3#2「不自上而下预设签名」）。
- `AgentMetadata` 现有字段：`displayName` / `icon` / `hookSupport` / `providerPersistenceStrategy` / `usageCategory` / `transport`。需新增 `iconKey`（`String?`）与 `usageColor`（`int?`，`0xAARRGGBB`）。
- 第一批 3 个 switch：`lib/widgets/cli/cli_brand_icon.dart` 的 `cliBrandIconKey`、`lib/pages/usage/usage_format.dart` 的 `usageCliLabel` / `usageCliColor`。`appProviderToolLabel`（l10n）**不在本计划**（D8 约束）。
- 3 个 switch 的调用方约 10 处（`grep -rn "cliBrandIconKey\|usageCliLabel\|usageCliColor" client/lib client/test`），本计划改「函数内部查 registry」，调用方签名不变、零改动。

## File Structure

| 路径 | 职责 | 动作 |
|---|---|---|
| `client/lib/services/cli/registry/agent_ports/app_agent_ports.dart` | 8 组端口的 app 适配器工厂 | **新建** |
| `client/lib/services/cli/registry/agent_ports/app_agent_registry.dart` | `AppAgentRegistry` 单例（持有 `AgentRegistry` + `AgentContext`） | **新建** |
| `client/lib/app/bootstrap/cli_bootstrap_wiring.dart` | 在 bootstrap 处装配 `AppAgentRegistry`（双轨，旧链路不动） | **改** |
| `client/packages/teampilot-agent-api/lib/src/agent_metadata.dart` | +`iconKey` / `usageColor` | **改** |
| `client/packages/teampilot-agents/teampilot-agent-claude/lib/src/claude_agent_definition.dart` | metadata 填 `iconKey` / `usageColor` | **改** |
| `client/lib/widgets/cli/cli_brand_icon.dart` | `cliBrandIconKey` 查 metadata（保留原 switch 作 fallback? 见 Task 3） | **改** |
| `client/lib/pages/usage/usage_format.dart` | `usageCliLabel` / `usageCliColor` 查 metadata | **改** |
| `docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md` | §26 完成记录 | **改**（Task 4） |

---

### Task 1: 8 组端口的 app 适配器 + `AppAgentRegistry` 单例

**Files:**
- Create: `client/lib/services/cli/registry/agent_ports/app_agent_ports.dart`
- Create: `client/lib/services/cli/registry/agent_ports/app_agent_registry.dart`
- Test: `client/test/services/cli/registry/agent_ports/app_agent_registry_test.dart`

**Interfaces:**
- Consumes: `AgentPorts` / `AgentContext` / `AgentRegistry` / `AgentFileSystem` / `AgentLogger`（`package:teampilot_agent_api/teampilot_agent_api.dart`）；`HomeStorage`；`AppAgentLogger`；`GlueScriptBuilder`；`Process`。
- Produces: `AppAgentPorts.build({required HomeStorage storage})` → `AgentPorts`；`AppAgentRegistry`（`AgentRegistry get registry`；`void configure({required HomeStorage storage})`；`T? capability<T extends AgentCapability>(String agentId)`）。

- [ ] **Step 1: 写失败测试**

新建 `client/test/services/cli/registry/agent_ports/app_agent_registry_test.dart`：

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/cli/registry/agent_ports/app_agent_registry.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_claude/teampilot_agent_claude.dart';

void main() {
  test('AppAgentRegistry registers every generated agent with a complete context',
      () {
    final app = AppAgentRegistry();
    app.configureForTestWithNoopPorts();
    expect(app.registry.all.map((d) => d.id.value), contains('claude'));
    expect(
      app.capability<TerminalBehaviorCapability>('claude'),
      isA<TerminalBehaviorCapability>(),
    );
  });
}
```

- [ ] **Step 2: 运行确认 RED**

```bash
cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart test/services/cli/registry/agent_ports/app_agent_registry_test.dart
```
Expected: 编译失败（文件不存在）。

- [ ] **Step 3: 写 `app_agent_ports.dart`**

```dart
import 'dart:io';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../../../hook/glue_script_builder.dart';
import '../../../storage/home_storage.dart';
import '../agent_ports/app_agent_logger.dart';

/// Builds the host-side [AgentPorts] for the production registry.
///
/// `AgentContext` requires all eight groups non-null, so every group is
/// provided. Only `fileSystem` / `logger` / `processRunner` have real host
/// mappings. `storage.readJson/writeJson` is a sync signature with no real
/// caller (the host filesystem is async); `hookRuntime` /
/// `modelCatalog` / `acpRuntime` / `localization` likewise have no real call
/// site and their signatures do not match the app engines
/// (`GlueScriptBuilder.build` takes policy/innerCommand/dialect). Per Spec
/// 1/1B §19.3#2 we do **not** guess those signatures — they are honest no-ops
/// with a note, to be grown from real call sites in 10.2/10.3.
final class AppAgentPorts {
  AppAgentPorts._();

  static AgentPorts build({required HomeStorage storage}) {
    return AgentPorts(
      fileSystem: storage.fs,
      logger: const AppAgentLogger(),
      storage: _HomeStorageAdapter(storage),
      processRunner: _ProcessRunnerAdapter(),
      hookRuntime: const _NoopHookRuntime(),
      modelCatalog: const _EmptyModelCatalog(),
      acpRuntime: const _NullAcpRuntime(),
      localization: const _KeyLocalization(),
    );
  }
}

final class _HomeStorageAdapter implements AgentStorage {
  _HomeStorageAdapter(this._storage);

  final HomeStorage _storage;

  @override
  String homeDirectory() => _storage.home;

  /// Sync signature, async host filesystem: no real caller yet (§19.3#2).
  @override
  Map<String, Object?>? readJson(String path) => null;

  @override
  void writeJson(String path, Map<String, Object?> value) {}
}

final class _ProcessRunnerAdapter implements AgentProcessRunner {
  @override
  ({int exitCode, String stdout, String stderr}) run(
    String executable,
    List<String> arguments, {
    Map<String, String>? environment,
    String? workingDirectory,
  }) {
    final result = Process.runSync(
      executable,
      arguments,
      environment: environment,
      workingDirectory: workingDirectory,
    );
    return (
      exitCode: result.exitCode,
      stdout: result.stdout.toString(),
      stderr: result.stderr.toString(),
    );
  }
}

/// No real caller yet: the app renders glue scripts via
/// `GlueScriptBuilder.build(policy:…, innerCommand:…, dialect:…)`, a different
/// shape. Return an empty script rather than guessing (§19.3#2).
final class _NoopHookRuntime implements AgentHookRuntime {
  const _NoopHookRuntime();

  @override
  String renderGlueScript(String hookId, String event, String command) => '';
}

final class _EmptyModelCatalog implements AgentModelCatalog {
  const _EmptyModelCatalog();

  @override
  List<Map<String, Object?>> providers(AgentId id) => const [];
}

final class _NullAcpRuntime implements AgentAcpRuntime {
  const _NullAcpRuntime();

  @override
  String? locateAdapter(AgentId id) => null;
}

/// No global `AppLocalizations` exists; the host passes l10n explicitly at UI
/// call sites. Echo the key so callers see a stable identifier (§19.3#2).
final class _KeyLocalization implements AgentLocalization {
  const _KeyLocalization();

  @override
  String label(String key) => key;
}
```

（`GlueScriptBuilder.build` 的实际参数名以 `lib/services/hook/glue_script_builder.dart:14` 为准——若签名不同，按实际改适配器，不改 builder。`Process.runSync` 的 `stdout`/`stderr` 需 `.toString()`，若返回 `String` 则去掉。）

- [ ] **Step 4: 写 `app_agent_registry.dart`**

```dart
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'package:teampilot_agents_bundle/register_all.g.dart';

import '../../../storage/home_storage.dart';
import 'app_agent_ports.dart';

/// App-side owner of the production [AgentRegistry].
///
/// This is a *second* registry alongside the legacy [CliToolRegistry]; the
/// legacy path is untouched (dual-track). Callers that need agent-owned
/// information (metadata / capabilities) go through here so the host stops
/// enumerating `CliTool` in its own implementation.
final class AppAgentRegistry {
  AppAgentRegistry._();

  static final AppAgentRegistry instance = AppAgentRegistry._();

  final AgentRegistry _registry = AgentRegistry();
  bool _configured = false;

  AgentRegistry get registry => _registry;

  void configure({required HomeStorage storage}) {
    if (_configured) return;
    _configured = true;
    registerAllAgents(_registry, AgentContext(ports: AppAgentPorts.build(storage: storage)));
  }

  /// Test seam: registers with the api test noop ports. Production always uses
  /// [configure].
  void configureForTestWithNoopPorts() {
    if (_configured) return;
    _configured = true;
    registerAllAgents(_registry, _noopContext());
  }

  T? capability<T extends AgentCapability>(String agentId) =>
      _registry.capability<T>(AgentId(agentId));

  AgentMetadata? metadata(String agentId) => _registry.tryGet(AgentId(agentId))?.metadata;
}

// Builds a fully-populated AgentContext without touching the host. Keep in
// this file (not test-only) so the test seam does not depend on api test libs.
AgentContext _noopContext() => AgentContext(
      ports: AgentPorts(
        fileSystem: _NoopFs(),
        logger: const _NoopLogger(),
        storage: _NoopStorage(),
        processRunner: null,
        modelCatalog: null,
        acpRuntime: null,
        hookRuntime: null,
        localization: null,
      ),
    );
```

`_NoopFs` / `_NoopLogger` / `_NoopStorage` 需要实现对应接口（照 `packages/teampilot-agent-api/test/agent_context_test.dart` 的 `_Noop*` 写在本文件私有类；`AgentFileSystem` 10 方法、`AgentLogger` 2 方法、`AgentStorage` 3 方法）。

> **注意**：`registerAllAgents` 在 `package:teampilot_agents_bundle/register_all.g.dart`（bundle 无 barrel）。`AgentContext._validate` 要求 8 组端口全非空，所以 `AppAgentPorts.build` 与 `_noopContext` 都提供全部 8 组（真实映射 + 诚实 no-op）。**不要**改 `AgentContext` 的校验。

- [ ] **Step 5: 运行确认 GREEN**

```bash
cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart test/services/cli/registry/agent_ports/app_agent_registry_test.dart
cd <worktree>/client && flutter analyze --no-fatal-infos --no-fatal-warnings 2>&1 | tail -2
```
Expected: 测试通过、analyze 82/0。

- [ ] **Step 6: 在 bootstrap wiring 装配（双轨）**

`client/lib/app/bootstrap/cli_bootstrap_wiring.dart` 的 `wireCliBootstrap(...)` 末尾加一行（`homeStorage` 已是入参）：

```dart
  AppAgentRegistry.instance.configure(storage: homeStorage);
```

不改该函数其它任何逻辑、不删旧 `CliToolRegistry` 注册。**若该函数在测试里被调用且 `registerAllAgents` 有副作用**，在 Task 4 的定向测试里确认无回归。

- [ ] **Step 7: 提交**

```bash
cd <worktree> && git add client/lib/services/cli/registry/agent_ports/app_agent_ports.dart client/lib/services/cli/registry/agent_ports/app_agent_registry.dart client/test/services/cli/registry/agent_ports/app_agent_registry_test.dart client/lib/app/bootstrap/cli_bootstrap_wiring.dart && git commit -m "feat(agents): wire a production AppAgentRegistry alongside the legacy CliToolRegistry"
```

---

### Task 2: `AgentMetadata` 加 `iconKey` / `usageColor` + claude 包填充

**Files:**
- Modify: `client/packages/teampilot-agent-api/lib/src/agent_metadata.dart`
- Modify: `client/packages/teampilot-agents/teampilot-agent-claude/lib/src/claude_agent_definition.dart`
- Test: `client/packages/teampilot-agent-api/test/agent_metadata_test.dart`（若无则新建）

**Interfaces:**
- Produces: `AgentMetadata.iconKey`（`String?`）、`AgentMetadata.usageColor`（`int?`，`0xAARRGGBB`）。claude 的 metadata 填 `iconKey: 'claude'`、`usageColor: 0xFFD97757`。

- [ ] **Step 1: 写失败测试**

```dart
  test('metadata carries presentation keys', () {
    const meta = AgentMetadata(
      displayName: 'X',
      icon: 'x.svg',
      hookSupport: {},
      providerPersistenceStrategy: 'default',
      usageCategory: 'cli',
      transport: {'pty'},
      iconKey: 'x',
      usageColor: 0xFF112233,
    );
    expect(meta.iconKey, 'x');
    expect(meta.usageColor, 0xFF112233);
  });
```

- [ ] **Step 2: 运行确认 RED**

```bash
cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agent-api
```
Expected: 编译失败（参数未定义）。

- [ ] **Step 3: 实现**

`agent_metadata.dart`：构造器加 `this.iconKey, this.usageColor,`；字段 `final String? iconKey;` / `final int? usageColor;`（`usageColor` 是 `0xAARRGGBB`，api 不引 material）。其余字段不动。

`claude_agent_definition.dart` 的 `metadata`：加 `iconKey: 'claude', usageColor: 0xFFD97757`（与 `usage_format.dart` 现有 claude 色一致）。

- [ ] **Step 4: 运行确认 GREEN**

```bash
cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agent-api
cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agent-claude
cd <worktree>/client && flutter analyze --no-fatal-infos --no-fatal-warnings 2>&1 | tail -2
```
Expected: api `+45`、claude `+6`、analyze 82/0。

- [ ] **Step 5: 提交**

```bash
cd <worktree> && git add client/packages/teampilot-agent-api/lib/src/agent_metadata.dart client/packages/teampilot-agent-api/test/agent_metadata_test.dart client/packages/teampilot-agents/teampilot-agent-claude/lib/src/claude_agent_definition.dart && git commit -m "feat(api): carry iconKey/usageColor on AgentMetadata and fill them for claude"
```

---

### Task 3: 宿主 3 个表现 switch → 查 `AgentMetadata`

**Files:**
- Modify: `client/lib/widgets/cli/cli_brand_icon.dart`（`cliBrandIconKey`）
- Modify: `client/lib/pages/usage/usage_format.dart`（`usageCliLabel` / `usageCliColor`）
- Test: `client/test/widgets/cli/cli_brand_icon_test.dart`（若无则新建）+ 现有 usage 测试

**Interfaces:**
- Consumes: `AppAgentRegistry.instance.metadata(cli.value)`（Task 1/2）。
- Produces: 3 个函数的签名不变；内部先查 metadata，**查不到时回落到原 switch**（保证未迁移的 CLI 行为不变）。

- [ ] **Step 1: 写失败测试**

```dart
  test('cliBrandIconKey reads the agent metadata', () {
    AppAgentRegistry.instance.configureForTestWithNoopPorts();
    expect(cliBrandIconKey(CliTool.claude), 'claude');
    expect(usageCliLabel(CliTool.claude), 'Claude Code');
    expect(usageCliColor(CliTool.claude), const Color(0xFFD97757));
  });
```

- [ ] **Step 2: 运行确认 GREEN/不变（先确认现状）**

```bash
cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart test/widgets/cli/cli_brand_icon_test.dart
```
Expected: 现有实现下应已通过（claude 的值一致）；若测试尚未覆盖，先记录现状。

- [ ] **Step 3: 改 3 个函数（metadata 优先，switch 回落）**

`cliBrandIconKey`：

```dart
String? cliBrandIconKey(CliTool cli) {
  final key = AppAgentRegistry.instance.metadata(cli.value)?.iconKey;
  if (key != null) return key;
  return switch (cli) { /* 原 switch 原样保留 */ };
}
```

`usageCliLabel`：`metadata?.displayName ?? (原 switch)`。
`usageCliColor`：`final v = metadata?.usageColor; if (v != null) return Color(v); return 原 switch;`。

保留原 switch 作为**未迁移 CLI 的回落**（grok 等尚未填 metadata），这样行为零变化且迁移可增量。`AppAgentRegistry` 未配置时 `metadata()` 返回 null（`tryGet` 在空 registry 上返回 null），自然回落。

- [ ] **Step 4: 运行确认 GREEN**

```bash
cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart test/widgets/cli/cli_brand_icon_test.dart test/pages/usage
cd <worktree>/client && flutter analyze --no-fatal-infos --no-fatal-warnings 2>&1 | tail -2
```
Expected: 通过、analyze 82/0。

- [ ] **Step 5: 提交**

```bash
cd <worktree> && git add client/lib/widgets/cli/cli_brand_icon.dart client/lib/pages/usage/usage_format.dart client/test/widgets/cli/cli_brand_icon_test.dart && git commit -m "refactor(ui): read brand/usage presentation from AgentMetadata with switch fallback"
```

---

### Task 4: 验收 + spec §26

**Files:**
- Modify: `docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md`（append §26）

- [ ] **Step 1: 生成物 + 4 包 + 门禁复核**

```bash
cd <worktree>/client && sha256sum packages/teampilot-agents/teampilot-agents-bundle/lib/register_all.g.dart
```
Expected: `e5777f2bf…f985`。4 包 `--package`（common 29 / api 45 / claude 6 / bundle 10，以实测为准）；门禁 8/8；analyze 82/0。

- [ ] **Step 2: 定向回归（新链路 + 受影响 UI）**

```bash
cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart test/services/cli/registry/agent_ports test/services/cli/agent_registration_test.dart test/widgets/cli test/pages/usage test/app/bootstrap
```
（不存在的路径用 `grep -rln "AppAgentRegistry\|cliBrandIconKey\|usageCli" client/test` 的结果替换；记录实际文件与计数。）

- [ ] **Step 3: 全量 suite（一次真实后台运行）**

```bash
cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart > /tmp/spec10-1-full-suite.log 2>&1; echo "EXIT=$?"
```
后台跑至真实完成（约 16 分钟），记录实际 EXIT、末行 `+N ~M -K`、`[E]`/`Some tests failed`/`Address already in use` 计数与失败清单。

**判据**：失败集合必须**恰好等于**入口基线 `15:40 +12648 ~2 -4`（2 个 main 断言失败 + 2 个 loading 抖动，`loading` 可能消失）。出现断言类第 4 类 → `BLOCKED`，如实上报，不修代码/测试、不发明豁免、不重跑。

- [ ] **Step 4: 写 spec §26（append-only）**

追加 `## 26. Spec 10.1 完成记录（AppAgentRegistry 最小接线 + 第一批 metadata 去枚举）`：
- **26.1 交付提交**：Task 1–3 的 commit 哈希/标题；计划提交与启动前置 merge `5a6396e9b` 单列。
- **26.2 验证**：命令、退出码、计数、生成物 sha、analyze 82/0、suite 与基线比对。
- **26.3 设计裁决**：(1) 双轨——`AppAgentRegistry` 与旧 `CliToolRegistry` 并存，旧路径零改动，新链路只服务新查询；(2) 8 端口里 `modelCatalog`/`localization` 无真实调用点，按 §19.3#2「不猜签名」做诚实 no-op / null；(3) 第一批只改 3 个纯数据 switch，且**保留原 switch 作未迁移 CLI 的回落**，保证行为零变化、迁移可增量；(4) `usageColor` 以 `int 0xAARRGGBB` 存 api metadata，避免 api 依赖 material。
- **26.4 Spec 10 路线图状态**：10.1 DONE；10.2 = 宿主内部枚举（`HookEventCapability` 108、`workspace_cli_cache`、`cli_bootstrap_wiring` 遍历、`?? CliTool.claude` → `kDefaultAgentId`）→ capability/metadata；10.3 = per-CLI 能力/测试/UI 进包；10.4 = `CliTool → AgentId` 身份迁移；10.5 = 删 `CliTool` + l10n key 表 + facade/双份副本。明确「范围裁定非 suite 豁免」。
- **26.5 gate status**：Global Constraints 逐条；结转 deferred minors；记录 2 个 main 失败由 main 侧修。

- [ ] **Step 5: 提交**

```bash
cd <worktree> && git checkout -- client/pubspec.lock client/packages/*/pubspec.lock client/packages/teampilot-agents/*/pubspec.lock 2>/dev/null
git add docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md && git commit -m "docs: record Spec 10.1 (production AppAgentRegistry + first metadata de-enumeration)"
```

---

## Spec 10 后续子项目（入口，写实）

- **10.2 宿主内部枚举 → capability/metadata**：`HookEventCapability.matrix`（108 key → per-agent `HookSupportCapability`）、`workspace_cli_cache`（→ `CacheLayoutCapability`）、`cli_bootstrap_wiring` 的 17 段（→ 遍历 registry 的 `BootstrapEntry`）、`?? CliTool.claude`（→ `kDefaultAgentId`）、27 处 `CliTool.values`（→ `registry.all`）。
- **10.3 per-CLI 能力/测试/UI 进包**：各 `provider_presets`、`member_acp_stamp`、`AgentUiFactory` 实现、per-CLI 测试迁包。
- **10.4 身份迁移**：`CliTool → AgentId`（此时宿主已不枚举 CLI，只剩参数类型）。
- **10.5 收尾**：删 `CliTool` / `CliToolRegistry` / legacy adapter / facade；l10n key 表化；双份副本收敛。

## Self-Review 结论

- **Spec coverage**：本计划落实「用户确认的方向」——用 capability/metadata 替代宿主枚举，先解决「宿主能拿到 AgentRegistry」这一前置（响应 §25.5 与用户关于 `CliTool.xxx` 的判断）。
- **Placeholder scan**：Task 1 Step 3/4 的适配器签名以「实际 API 为准」并给了明确的核对位置（`GlueScriptBuilder.build`、`registerAllAgents` 导出），不是占位；no-op / null 都带理由。
- **Type consistency**：`AppAgentRegistry.metadata(String)` / `capability<T>(String)` 与 Task 2 的 `iconKey`/`usageColor`、Task 3 的消费一致。
