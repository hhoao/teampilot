# Spec 10.4 — CacheLayout 去中心化（per-CLI 缓存布局 switch → 各包 capability）

## Context

Spec 10 把宿主里散落的 `CliTool.xxx` 枚举去中心化（D3「零残留隔离」、D4 消灭静态 keyed map）。10.1 建 registry、10.2 注册 11 身份 + metadata 唯一源、10.3 把 108-key hook matrix 拆到各包并删表。剩下的 per-CLI 数据表里，**`WorkspaceCliCache.bindingFor(CliTool)` 的 switch** 是一块干净、独立、可完整验收的：`lib/services/storage/workspace_cli_cache.dart` 里 `switch (tool) { cursor => [...2条], opencode => [...3条], codex => [...2条], 其余 8 个 => const [] }`，唯一消费点 `runtime_layout.dart:354`。

用户方向（10.2/10.3 确认）：这类 per-CLI 数据由**各 agent 包各自提供 capability**，宿主不再枚举 CLI。本检查点按 10.3 的同一范式（api 契约 + 各包提供数据 + 宿主查 registry + 删 switch + 契约等价测试）落地 cache layout。

**已 merge main**：`573a9e74b`（10.3 起点）；10.3 交付后 HEAD `d6a5ef969`，`HEAD..main=0`。**10.4 入口基线**：全量 suite **EXIT=0 全绿**（10.3 终态 `/tmp/spec10-3-full-suite-rerun.log` = `10:52 +12758 ~2: All tests passed!`）；`flutter analyze` **81 / 0**。**BASE for this plan = `d6a5ef969`**。

## Scope

### 做（cache layout 一条线，4 个 Task）

1. `CliCacheBinding`（纯数据：cacheRel/toolRel/isFile）下沉 `teampilot-common`；api 新增 `CacheLayoutCapability` 契约。
2. cursor/opencode/codex 三包提供非空 `List<CliCacheBinding>`，其余 8 包提供空表（byte-faithful 从 switch 搬值）；建**契约等价测试**（11 CLI × 旧 switch vs 新 capability，删 switch 前证明逐值相等）。
3. 宿主 `WorkspaceCliCache.bindingFor` 删 switch、改查 `AppAgentRegistry.capability<CacheLayoutCapability>(tool.value)`；消费点 + 测试适配（registry configure）。
4. 验收 + spec §29。

### 不做（明确 defer，写入 §29）

- **27 处 `CliTool.values` → `registry.all`** → 10.5。多数是 UI 下拉 / provider 遍历 / vault 导入 / janitor；换成 `registry.all`（返回 `AgentDefinition`）需要 `AgentId → CliTool` 桥 + 大量 widget 测试 configure 链，且部分（`built_in_cli_tools.dart` 完整性断言、`team_config.dart` 的 `tryParse` 内部）属 legacy 双轨/枚举自身，不能动。独立的大迁移。
- **`cli_bootstrap_wiring.dart` 17 段** → 10.5 随 legacy `CliToolRegistry`/`CliBootstrap` 双轨一起收敛或删除。它是 legacy `CliToolRegistry.configure(CliBootstrap({CliTool.x: XxxBootstrapEntry(...)}))`，10.1 已裁定 legacy 双轨不动；迁移它要动 `CliBootstrapEntry` 整族 legacy 类型，风险远超本检查点。
- **`CliTool → AgentId` 全量身份迁移**（1347 处 lib / 871 文件）→ 10.5+。这是 Spec 10 最大的迁移，需要跨多个 checkpoint 分批（models/持久化 → services → cubits → pages/widgets → 删 `CliTool`）。本检查点保留 `bindingFor` 的入参类型 `CliTool`（type-level 过渡，同 10.2 `kDefaultCli`、10.3 hook 查询）。
- **`decode` 去兜底 / `qoderCn` 别名 / `runtime_event_journal` legacy-name 兼容 / RuntimeEvent 能力族** → 10.5（依赖身份迁移与持久化格式）。
- **`appProviderToolLabel` l10n switch / `cliToolIconData` Icons switch / app↔package 双份副本** → 10.5。

## Global Constraints

- **绝不直接 `flutter test`**：`cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart <path/option>`。内环 `flutter analyze --no-fatal-infos --no-fatal-warnings` → exit 0、**0 `error •`**、基线 **81 issues**。
- **root analyze 排除 `packages/**`**：改 common/api/11 包后必须包级 `dart analyze`（common、api、至少改动包）证明编译。
- **依赖方向门禁**：`--package packages/teampilot-agents/teampilot-agents-bundle test/agent_boundary_test.dart` → **8/8**；common 纯 Dart；api lib 无 `package:teampilot/` / 自引用。
- **生成物 `register_all.g.dart` sha 不动**：`f6c12147e0fa8d13f0fe1e110dc8ea0cb47e585e36340a436f2ea54bab10661a`（不重跑 build_runner）。
- **全量 suite 基线全绿**：`EXIT=0`。**任何 `[E]` / `Some tests failed` 都是 10.4 回归，必须修，无豁免**。一次真实后台运行写 `/tmp/spec10-4-full-suite.log`。
- **锁文件**：`git checkout -- <显式 tracked lock 路径，含两级>` 提交前还原；不 commit `pubspec.lock`/`build/`/`.dart_tool/`。
- 每 Task 一 commit，显式路径，禁 `git add -A` / `git commit -a`。不 merge、不 PR。
- common 下沉类型不得带 `@immutable` / 任何 flutter import。

## Design Rulings（写入 §29）

1. **`CliCacheBinding` 下沉 common**：纯数据（`String cacheRel` / `String toolRel` / `bool isFile`），无 Flutter / 无行为；放 `teampilot-common`（「Pure-Dart shared types」）。`CacheLayoutCapability`（契约，`implements AgentCapability`）留 api，引用 common 的 `CliCacheBinding`。app `workspace_cli_cache.dart` 从 common 引入 `CliCacheBinding`（删本地定义），保持 `bindingFor` 的返回类型不变（T3 前行为零变化）。
2. **`CacheLayoutCapability` 是数据载体具体类**（同 10.3 `HookSupportCapability`）：`const CacheLayoutCapability(this.bindings)` + `final List<CliCacheBinding> bindings`；每包 `const` 声明自己的表（cursor 2 / opencode 3 / codex 2 / 其余 8 空）。宿主缺失时返回 `const []`（= 旧 switch 的空 case 语义）。
3. **哪些常量留在 app**：`WorkspaceCliCache` 的 4 个静态常量（`cursorPluginsCacheRel` / `cursorStatsigRel` / `codexTmpPluginsCacheRel` / `codexPluginsCacheRel`）与 `providerKey`/`globalRoot` 等 path helper 留在 app（它们服务 `WorkspaceCliCache` 的路径逻辑）。各包的 `CacheLayoutCapability` 填**字符串字面量值**（从这些常量逐值复制），保证 byte-faithful。
4. **type-level 过渡**：`bindingFor(CliTool tool)` 保留 `CliTool` 参数（内部 `tool.value` 查 `AgentId`）；调用点/返回类型零改动。删的是**宿主中心 switch**，不是 `CliTool` 类型本身（`CliTool` 全量迁移是 10.5+）。
5. **契约等价测试是删除 switch 的前置闸门**：T2 建测试，11 `CliTool.values` × 旧 `bindingFor` vs 新 `capability<CacheLayoutCapability>(cli.value).bindings` 逐条比 `cacheRel`/`toolRel`/`isFile`（含顺序，因为 `List`），T3 删 switch 前必须全绿；T3 删后把旧源换成**冻结期望**（测试内 const `Map<String, List<CliCacheBinding>>`，独立于各包定义），守护不消失。反向验证：移除 cursor 包 capability → RED；篡改一条 `toolRel` → RED。
6. **测试 configure 链（1B-9/10.2/10.3 教训，第三次重演后的固化规则）**：`bindingFor` 改查 registry 后，所有**直接或传递**触达它的测试需要 `setUp(configureForTestWithNoopPorts())`。T3 必须按**被调生产符号**反查测试（`WorkspaceCliCache` / `RuntimeLayout` / 会触发 cache inherit 的 session/launch 路径），而不是只 `grep WorkspaceCliCache`——10.3 的 34 回归正是只 grep 查询类名漏了传递调用者。全量 suite 是最终 ground truth；交付前必须全绿。

## CacheLayout 值表（T2 依据，逐值来自 switch `workspace_cli_cache.dart:57-95`）

| CLI | bindings（`cacheRel` / `toolRel` / `isFile`） |
|---|---|
| cursor | `plugins/cache` / `home/.cursor/plugins/cache` / false；`statsig-cache.json` / `home/.cursor/statsig-cache.json` / **true** |
| opencode | `package.json` / `package.json` / **true**；`package-lock.json` / `package-lock.json` / **true**；`node_modules` / `node_modules` / false |
| codex | `tmp-plugins` / `.tmp/plugins` / false；`plugins-cache` / `plugins/cache` / false |
| claude, flashskyai, gemini, codebuddy, antigravity, qoder, qoder-cn, grok | **空** `const []` |

（`isFile` 缺省 false；cursor statsig / opencode package.json / package-lock.json 是 `isFile: true`。顺序照 switch 原序。）

---

## Task 1 — CliCacheBinding 下沉 + CacheLayoutCapability 契约

### Files
- 新建 `client/packages/teampilot-common/lib/src/cache/cli_cache_binding.dart`：把 `workspace_cli_cache.dart` 的 `CliCacheBinding` class **逐字**搬入（`const CliCacheBinding({required this.cacheRel, required this.toolRel, this.isFile = false})` + 3 final 字段），无 import、无 `@immutable`。
- `client/packages/teampilot-common/lib/teampilot_common.dart`：append `export 'src/cache/cli_cache_binding.dart';`。
- `client/lib/services/storage/workspace_cli_cache.dart`：删本地 `CliCacheBinding` 定义，改 `import 'package:teampilot_common/teampilot_common.dart';` 拿它；`bindingFor` 的 switch 与常量**本 Task 不动**（T3 才删）。确认 `WorkspaceCliCache` 其它成员仍编译。
- 新建 `client/packages/teampilot-agent-api/lib/src/capabilities/cache_layout_capability.dart`：
```dart
import 'package:teampilot_common/teampilot_common.dart';

import '../agent_capability.dart';

/// Per-agent declaration of the CLI's shared-cache mirror layout. Replaces the
/// app-side `WorkspaceCliCache.bindingFor` switch (Spec 10.4). Empty = no
/// shared-cache mirror.
final class CacheLayoutCapability implements AgentCapability {
  const CacheLayoutCapability(this.bindings);

  /// Ordered cache bindings; declared as a const list on the agent definition.
  final List<CliCacheBinding> bindings;
}
```
- `client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart`：append `export 'src/capabilities/cache_layout_capability.dart';`。
- 测试：`client/packages/teampilot-common/test/cli_cache_binding_test.dart`（const 构造 / 3 字段 / isFile 默认 false）、`client/packages/teampilot-agent-api/test/cache_layout_capability_test.dart`（const list 保持、空表、isA AgentCapability）。

### Verification
- `flutter analyze` → **81 / 0**；包级 `dart analyze packages/teampilot-common/lib packages/teampilot-agent-api/lib` → 0。
- `--package packages/teampilot-common`（35→+N）、`--package packages/teampilot-agent-api`（49→+N）全绿。
- `test/services/storage`（若有 `workspace_cli_cache` 相关测试）全绿；facade 零下游改动（`bindingFor` 行为不变）。
- gate 8/8；生成物 sha 不变；`grep -rn "class CliCacheBinding" client/lib client/packages` → 只在 common 一处。
- 一 commit：`refactor(cache): sink CliCacheBinding to common and add CacheLayoutCapability contract`。

---

## Task 2 — 11 包提供 CacheLayoutCapability + 契约等价测试

### Files
11 个包的 `lib/src/<x>_agent_definition.dart`：把 `capabilities` 里 append `const CacheLayoutCapability([...])`（cursor/opencode/codex 按值表填；其余 8 包 `const CacheLayoutCapability([])`）。claude 的非 const list 照 10.3 方式 append（inline `const CacheLayoutCapability([...])`，enclosing list 仍非 const）。

新建 `client/test/services/storage/cache_layout_equivalence_test.dart`（app 侧，能同时 import 旧 switch 与新 capability）：
```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/team_config.dart';
import 'package:teampilot/services/cli/registry/agent_ports/app_agent_registry.dart';
import 'package:teampilot/services/storage/workspace_cli_cache.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  setUp(() => AppAgentRegistry.instance.configureForTestWithNoopPorts());
  test('every cli binding list matches the legacy switch', () {
    for (final cli in CliTool.values) {
      final legacy = WorkspaceCliCache.bindingFor(cli);
      final cap = AppAgentRegistry.instance
          .capability<CacheLayoutCapability>(cli.value);
      expect(cap, isNotNull, reason: '${cli.value} missing CacheLayoutCapability');
      final actual = cap!.bindings;
      expect(actual.length, legacy.length, reason: '${cli.value} count');
      for (var i = 0; i < legacy.length; i++) {
        expect(actual[i].cacheRel, legacy[i].cacheRel, reason: '${cli.value}[$i].cacheRel');
        expect(actual[i].toolRel, legacy[i].toolRel, reason: '${cli.value}[$i].toolRel');
        expect(actual[i].isFile, legacy[i].isFile, reason: '${cli.value}[$i].isFile');
      }
    }
  });
}
```

**反向验证（报告记录）**：移除 cursor 的 `CacheLayoutCapability` → 等价测试 RED（`isNotNull`）；篡改 codex 一条 `toolRel` → RED；各自恢复。用 re-apply（不是整文件 `git checkout`）。

### Verification
- 等价测试全绿（11 CLI，cursor2+opencode3+codex2=7 条逐字段 + 8 空）。
- 11 包 `dart analyze` 0；`flutter analyze` 81/0；gate 8/8；sha 不变。
- 反向验证 2 次 RED 记录；逐包 binding 计数报告（cursor2/opencode3/codex2/其余0）。
- 一 commit：`feat(agents): declare per-agent CacheLayoutCapability for the shared-cache mirror`。

---

## Task 3 — 宿主删 switch + 查 registry

### Files
`client/lib/services/storage/workspace_cli_cache.dart`：`bindingFor` 改为
```dart
static List<CliCacheBinding> bindingFor(CliTool tool) =>
    AppAgentRegistry.instance
        .capability<CacheLayoutCapability>(tool.value)
        ?.bindings ??
    const [];
```
删掉 switch 与 cursor/opencode/codex 的 case；**保留** 4 个静态常量（T2 各包已用字面量复制了值）与 path helper（`providerKey`/`globalRoot`/`globalEntryPath`/`workspaceToolRelPath`）。补 `import 'package:teampilot/services/cli/registry/agent_ports/app_agent_registry.dart';` + `package:teampilot_agent_api/...`。

**测试 configure 链（关键，10.3 教训）**：`grep -rln "WorkspaceCliCache\|bindingFor\|RuntimeLayout" client/test` 全量枚举，对**直接 + 传递**触达 `bindingFor` 的测试补 `setUp(() => AppAgentRegistry.instance.configureForTestWithNoopPorts())` + import。**必须**同时按被调生产符号反查（`RuntimeLayout`、`runtime_layout`、会触发 cache inherit 的 session launch / layout 测试），不能只 grep `WorkspaceCliCache`。零断言弱化。report 列全清单。

新建/改造 `cache_layout_equivalence_test.dart`：删 switch 后 `WorkspaceCliCache.bindingFor` 不再依赖旧表，等价测试的「legacy」源改为**冻结期望表**（测试内 `const Map<String, List<CliCacheBinding>> _expected`，值从 T2 转置结果复制，独立于 11 包定义），仍跑 11 CLI 逐字段 + 反向验证（改冻结表/改包 capability 都应被另一个源抓到）。**不得删测试或降为恒真**。

### Verification
- `grep -rn "switch (tool)\|CliTool.cursor =>\|CliTool.opencode =>\|CliTool.codex =>" client/lib/services/storage/workspace_cli_cache.dart` → 0。
- 定向：`... test/services/storage test/services/chat/launch test/services/provider test/cubits test/smoke test/pages/home_workspace`（覆盖传递链）→ 全绿。
- `flutter analyze` 81/0（无新 unused_import）；gate 8/8；4 包装测试计数；sha 不变。
- 行为抽查：`bindingFor(CliTool.cursor)` 2 条、`bindingFor(CliTool.opencode)` 3 条、`bindingFor(CliTool.codex)` 2 条、`bindingFor(CliTool.claude)` 空（report 记录经 registry 的值）。
- `grep -rln "bindingFor\|WorkspaceCliCache" client/test` 每个触达文件都有 configure（report 列清单）；`git status` 干净。
- 一 commit：`refactor(cache): resolve the CLI cache layout through the agent registry, drop the per-CLI switch`。

---

## Task 4 — 验收 + spec §29

BASE = T3 commit。**只写 spec 记录**（允许修 gate/analyze 数值）。

### §29.1 交付提交
`git log --oneline d6a5ef969..HEAD` 核对 T1/T2/T3 + 本 §29 commit + 计划；若某 Task 有 fix round 如实记录。计划与 10.3 交付（`d6a5ef969`）单列。

### §29.2 验证数据
4 包计数、gate 8/8、生成物 sha `f6c12147…`（未变）、`flutter analyze` **81/0**、包级 analyze、等价测试（11 CLI × 3 字段）、反向验证、定向计数、**全量 suite（必须 EXIT=0 全绿）**、锁还原、工作树干净。

### §29.3 设计裁定（6 条）
= Design Rulings 6 条 + 量化：删除了 `bindingFor` 的 3 个非空 case + 8 个空 case 的**中心 switch**；11 包各提供 `CacheLayoutCapability`；**但 `CliTool` 参数类型与 `WorkspaceCliCache` 其它 `CliTool` 用法仍在**（10.5+ 身份迁移）。诚实记录：本检查点消的是「宿主按 CLI 分派 cache 布局」，不是「所有 `CliTool.xxx`」。

### §29.4 `SDD-1B10-SCOPE-01` 后继 / 路线图
10.1–10.4 DONE。10.5 起 = 真正的身份迁移与剩余枚举：`CliTool → AgentId`（分批：models/持久化 → services → cubits → pages/widgets → 删枚举）+ 27 处 `CliTool.values` → `registry.all` + `cli_bootstrap_wiring` legacy 双轨收敛 + decode 去兜底/aliases/journal 兼容 + RuntimeEvent 能力族 + l10n key 表 / `cliToolIconData` / 双份副本 / arb。**plan-phase scope ruling，NOT suite-failure waiver**（终态全绿）。

### §29.5 gate status + carry-forward
Global Constraints 表；结转 ledger deferred minors（10.3 的冻结表类型注解 / pre-bootstrap 降级 / 10.2 `0xFF6B4FF` / 10.1 no-op 注释 + `_configured` 顺序 / §24–§28 doc nit / app↔package 双份副本）；记录「10.4 入口与终态全量 suite 均全绿 EXIT=0；任何 `[E]` = 回归」。

### Full suite（一次真实运行，后台）
`cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart > /tmp/spec10-4-full-suite.log 2>&1; echo EXIT=$?`，`run_in_background: true` + `TaskOutput block=true`。记录 ACTUAL EXIT、末行、`[E]`/`Some tests failed`/`Address already in use`。
**判据**：入口基线 `/tmp/spec10-3-full-suite-rerun.log` = `10:52 +12758 ~2: All tests passed!` EXIT=0。10.4 必须 **EXIT=0 / `[E]`0 / `Some tests failed`0**（±通过数漂移：新增 cache 契约测试 + 可能的 configure setUp 不改变用例数或 +few）。任何 `[E]` → **BLOCKED 或 fix round**（基线全绿，任何失败都是本分支回归，必须修，无豁免、无噪声裁决）。**按 10.3 的教训：修回归时按被调生产符号反查测试，以全量 suite 为 ground truth。**

### Global constraints（Task 4）
- 只 commit `docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md`、显式路径、一个 commit；§29 追加在 §28.6 之后，append-only。
- 无 placeholder；commit hash 与 git 核对；`git diff --check` 干净；锁还原；工作树干净。

### Report contract
写 `.../2026-11-13-spec10-4-cache-layout/task-4-report.md`：逐字命令 + exit code + 关键行、全量 suite 尾 + 与全绿基线比对、偏差。返回 status / commit / 一行摘要 / concerns。

---

## 交付后
最终整分支 review（base `d6a5ef969` → 最终 HEAD），triage ledger，清 `.superpowers/sdd/`，env 检测（分支保留、不 merge / 不 PR）。
