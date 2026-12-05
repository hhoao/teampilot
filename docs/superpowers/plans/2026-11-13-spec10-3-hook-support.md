# Spec 10.3 — HookSupport 去中心化（108-key matrix → 各 agent 包）

## Context

Spec 10 要把宿主里散落的 `CliTool.xxx` 枚举彻底去中心化（D3「零残留隔离」、D4 消灭静态 keyed map）。10.1 建了 `AppAgentRegistry`，10.2 把全部 11 个内置身份注册进 registry 并让 `AgentMetadata` 成为 3 个表现函数的唯一数据源。剩下的最大单点就是 `HookEventCapability.matrix`：`lib/models/hook_event.dart` 里的 `Map<HookEvent, Map<CliTool, HookCliSupport>>`，**108 个 `CliTool` key / 14 个归一化事件分组**，被 37 处调用（各 CLI hook_writer、resource providers、hook_editor_dialog UI）共用，注释自称「唯一事实源」。

用户方向（10.2 已确认）：这类 per-CLI 数据应由**各 agent 包各自提供 capability**，宿主不再枚举 CLI。本检查点就是这条线：**把 108-key matrix 拆到 11 个包的 `HookSupportCapability`，宿主查询改走 registry，删掉 matrix**。

**已 merge main**：`573a9e74b`（main 10 提交，零冲突、3 交集文件 auto-merge 干净、`HEAD..main=0`）。**10.3 入口复核**：`/tmp/spec10-3-entry-suite.log` = `10:52 +12757 ~2: All tests passed!`、**EXIT=0、全绿**（连续第二次全绿；main 已修好历史 main 断言）。**BASE for this plan = `573a9e74b`**。

## Scope

### 做（matrix 一条线，4 个 Task）

1. `HookEvent` enum + `HookCliSupport` 纯数据类型下沉 `teampilot-common`；app `lib/models/hook_event.dart` 变 facade（re-export，零下游 import 改动）；api 新增 `HookSupportCapability` 契约。
2. 108 个 matrix 数据点按 CLI **转置**分到 11 个 agent 包的 `capabilities`；建立**契约等价测试**（14 event × 11 cli 全组合，新旧逐一对比，删 matrix 前证明 byte-faithful）。
3. `HookEventCapability` 从 `lib/models/` **移到** `lib/services/cli/registry/capabilities/`（分层修正）、3 个静态方法改查 `AppAgentRegistry.instance.capability<HookSupportCapability>()`、删 matrix；37 个调用面适配（多数只换 import）+ 需要 registry 的测试补 `setUp(configureForTestWithNoopPorts())`。
4. 验收 + spec §28。

### 不做（明确 defer，写入 §28）

- **`workspace_cli_cache.bindingFor`、`cli_bootstrap_wiring.dart` 17 段、27 处 `CliTool.values`** → 10.4（各包 `CacheLayoutCapability` / `BootstrapEntry` capability + registry 遍历）。这些是独立的枚举点，塞进本检查点会失去可验收闭环。
- **`CliTool → AgentId` 身份迁移**（含 16 个 `hook_writer.dart` 里 `HookEventCapability.nativeEvent(event, CliTool.xxx)` 的显式第二参数、`context.cli` 参数类型）→ 10.4。**本检查点保留 `HookEventCapability.support(HookEvent, CliTool)` 的 `CliTool` 参数签名**（type-level 过渡，同 10.2 的 `kDefaultCli`）：参数类型换成 `AgentId` 会牵动 37 个调用面 + 各 CLI 实现进包，属身份迁移主体。删 matrix 消掉的是**中心化的 108 个 key**，不是调用点的 `CliTool` 类型。
- **`appProviderToolLabel` l10n switch / `cliToolIconData` Icons switch** → 10.5（D8 arb 唯一来源 / api 依赖白名单不含 material）。
- **app↔package 双份副本收敛** → 10.5（§25.4#10）。

## Global Constraints（沿用，含本检查点的判定变化）

- **绝不直接 `flutter test`**：`cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart <path/option>`。内环 `flutter analyze --no-fatal-infos --no-fatal-warnings` → exit 0、**0 `error •`**、基线 **81 issues**（main 的 10 提交修掉 2 个 lint，10.2 收尾 83 → merge 后 81；改动不得新增 issue）。
- **root `flutter analyze` 排除 `packages/**`**（1B-9 教训）：改 common/api/11 包后**必须**包级 `dart analyze`（common、api、至少抽查改动包）证明编译。
- **依赖方向门禁**：`--package packages/teampilot-agents/teampilot-agents-bundle test/agent_boundary_test.dart` → **8/8**；common 保持纯 Dart（无 `package:flutter/`）；api lib 无 `package:teampilot/` / `package:teampilot_agent_*` 自引用；agent 包只 import api/common。
- **生成物 `register_all.g.dart` sha 不动**：`f6c12147e0fa8d13f0fe1e110dc8ea0cb47e585e36340a436f2ea54bab10661a`（本检查点不重跑 build_runner——11 个包已注册，capability 是各包 `capabilities` getter 内的改动，不改注解/生成物）。
- **全量 suite 基线是全绿**：`EXIT=0`。**任何 `[E]` / `Some tests failed` 都是 10.3 回归，必须修，无豁免**。一次真实后台运行写在 `/tmp/spec10-3-full-suite.log`。
- **锁文件**：`git checkout -- <显式 tracked lock 路径>` 提交前还原；绝不 commit `pubspec.lock` / `build/` / `.dart_tool/`。
- **每个 Task 一个 commit**，显式路径，`git add -A` / `git commit -a` 禁止。不 merge、不 PR。
- common 下沉的类型**不得带 `@immutable`**（common 纯 Dart，`flutter/foundation.dart` 不可用）；`HookCliSupport` 去掉注解、保持 `const` 构造 + final 字段即可，零功能影响。

## Design Rulings（写入 §28）

1. **为什么下沉 `HookEvent`/`HookCliSupport` 到 common 而不是 api**：两者是纯数据（enum + 3 字段 immutable 值类），无 Flutter / 无行为依赖，符合 common「Pure-Dart shared types」定位；`HookSupportCapability`（契约，`implements AgentCapability`）留 api，引用 common 类型（api 已依赖 common）。这是 1B 系列「纯数据 common / 契约 api」的既定分层。app `hook_event.dart` 变 facade re-export common，37 个下游 import 保持不变。
2. **`HookSupportCapability` 是数据载体具体类而非各包自写实现**：每个包用 `const HookSupportCapability({...})` 声明自己支持的 `Map<HookEvent, HookCliSupport>`（只列支持的 event，缺省 = 不支持），`support(event)` 返回 `map[event] ?? const HookCliSupport(supported: false)`。这样 11 个包提供的是**数据**（用户要的「各自提供」），不是 11 份重复实现类；宿主查询统一。
3. **为什么 `HookEventCapability` 必须移出 `lib/models/`**：查询要调 `AppAgentRegistry.instance`（`services/cli/registry/agent_ports/`），models 层按 CODE_QUALITY.md 只放 immutable data / serialization，`models → services` 是分层倒置。移到 `lib/services/cli/registry/capabilities/hook_event_capability.dart`（同层已有 `runtime_event_capability.dart` 等能力文件）。app `hook_event.dart` 只保留数据 facade，不再 export 这个查询类；需要查询的调用点改 import 到新路径。
4. **type-level 过渡（同 10.2 `kDefaultCli`）**：`support/supports/nativeEvent` 保留 `CliTool` 第二参数，内部用 `cli.value` 查 registry（`AgentId`）。删的是 108 个中心化 key，参数类型迁移是 10.4。诚实量化：`CliTool.claude`（及全部 `CliTool.xxx`）**在 hook 这条线的调用点仍在**，只是宿主不再持有「所有 CLI × 所有事件」的静态矩阵。
5. **契约等价测试是删除 matrix 的前置闸门**：T2 建立 `hook_support_equivalence_test.dart`，对 14 `HookEvent.values` × 11 `CliTool.values` = 154 组合逐一断言 `newCapability.support(e) == matrix[e]?[cli] ?? HookCliSupport(supported:false)`（三字段全比：supported/approximate/nativeEvent）。T3 删 matrix 时，参照换成**测试内冻结的期望数据**（从 matrix 复制的 154 组合或按包断言），保证删表后仍有 byte-faithful 守护。反向验证：删掉任一个包的 capability → 等价测试 RED。
6. **双轨与 configure 链（10.2 Task 2 教训）**：`HookEventCapability` 改为查 registry 后，所有在**测试**里调用它的文件（未 bootstrap）需要 `setUp(() => AppAgentRegistry.instance.configureForTestWithNoopPorts())`。T3 必须 `grep -rln "HookEventCapability" client/test` 全量枚举并逐个处理，report 列出清单。生产由 `cli_bootstrap_wiring` 的 configure 覆盖。

## Matrix 数据转置（T2 的依据）

`matrix` 是 `Map<HookEvent(14), Map<CliTool(11), HookCliSupport>>`，实有 108 个 `(event, cli)` 组合（不是 154，多数 CLI 不支持多数 event）。T2 把它**转置**为 11 个 `Map<HookEvent, HookCliSupport>`，每包一个。逐值来自 `lib/models/hook_event.dart:58-481`，**byte-faithful**（`supported` / `approximate` / `nativeEvent` 三字段一个不改）。14 个分组的 CLI key 数（供核对）：sessionStart 9、sessionEnd 8、userPromptSubmit 10、preToolUse 10、postToolUse 10、postToolUseFailure 8、permissionRequest 7、stop 10、stopFailure 7、subagentStart 4、subagentStop 8、preCompact 8、notification 7、shellCommandRequest 2 = **108**。

`HookCliSupport.approximate: true` 出现在 line 153/158/191 附近（opencode `session.idle` ≈ stop 等），转置时必须保留。

**T2 不得手抄 108 行**：用一个一次性脚本读 `hook_event.dart` 的 matrix 文本、按 `CliTool` 聚合生成 11 段 `const HookSupportCapability({...})` 代码（或人工但必须逐行核对），并由等价测试兜底。生成脚本不进 commit。

---

## Task 1 — 纯数据下沉 + 契约（地基）

### Files

新建 `client/packages/teampilot-common/lib/src/hook/hook_event.dart`。**不要重写或缩写**：用 `sed -n '5,53p' client/lib/models/hook_event.dart` 取出现有 `HookEvent` enum（14 值 + `isIntercepting` getter + `tryParse` static）和 `HookCliSupport` class 的完整定义，逐字复制到新文件，然后做且只做这 3 处修改：
1. 删掉 `import 'package:flutter/foundation.dart';`（common 纯 Dart；文件顶部不再需要任何 import）。
2. 删掉 `HookCliSupport` 上的 `@immutable` 注解（来自已删除的 foundation import），`const` 构造 + final 字段保持不变。
3. `///` 文档注释里 `[HookEventCapability]` 这类指向 app 类的引用改成泛指文字（如「各 CLI 由 agent 包提供的 HookSupportCapability 映射」），避免 common 引用不存在的符号。

新文件最终就是：两个 `///` 文档注释 + `enum HookEvent {...}` 全文 + `class HookCliSupport {...}` 全文，无 import、无 `HookEventCapability`。`enum HookEvent` 的 14 个值、`isIntercepting`、`tryParse`，以及 `HookCliSupport` 的 `supported`/`approximate`/`nativeEvent` 三字段与既有一字不差（用 `git diff --no-index` 或 `diff` 对比复制前后的这两段定义，只允许上面 3 处差异）。

**不加 `==`/`hashCode`**——等价测试用三字段逐一比较；若 analyzer 需要可加，但必须保持 common 纯 Dart。

**验证 byte-faithful**：T1 完成后 `diff <(sed -n '5,53p' 新文件去掉3处差异的部分) <(原文件 5-53)` 应只剩上述 3 处差异（foundation import / @immutable / 文档引用），enum 值与字段定义完全一致。

`client/packages/teampilot-common/lib/teampilot_common.dart`：append `export 'src/hook/hook_event.dart';`（append 到末尾，保持既有分组）。

`client/lib/models/hook_event.dart` **改为 facade**：只保留 `HookEventCapability`（matrix + 3 个查询方法，T3 才动）并 `export 'package:teampilot_common/teampilot_common.dart' show HookEvent, HookCliSupport;`，把 enum/class 定义删掉（它们已搬到 common）。首行 import 改为 `import 'package:teampilot_common/teampilot_common.dart';`（`HookEventCapability` 的 `matrix` 用到 `HookEvent`/`HookCliSupport`，facade export 使本文件可见）。**本 Task 不动 `HookEventCapability` / matrix / 3 个方法的行为**。
- 注意：`lib/services/...` 里若有 `import 'package:teampilot/models/hook_event.dart'` 取 `HookEvent`/`HookCliSupport`，facade 的 `show` 必须包含这两个符号（37 处下游零改动的前提）。
- `HookEventCapability` 仍在 models 层、仍用静态 matrix、仍 import `team_config.dart`（T3 才移）。

新建 `client/packages/teampilot-agent-api/lib/src/capabilities/hook_support_capability.dart`：
```dart
import 'package:teampilot_common/teampilot_common.dart';

import '../agent_capability.dart';

/// Per-agent declaration of which normalized hook events this agent supports.
/// Replaces the app-side `HookEventCapability.matrix` static keyed map
/// (Spec 10.3). Absent event = unsupported.
final class HookSupportCapability implements AgentCapability {
  const HookSupportCapability(this.supports);

  /// event -> native support info. Declared as a const map literal on the
  /// agent definition (never mutated).
  final Map<HookEvent, HookCliSupport> supports;

  HookCliSupport support(HookEvent event) =>
      supports[event] ?? const HookCliSupport(supported: false);
}
```
`client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart`：append `export 'src/capabilities/hook_support_capability.dart';`。

新增测试 `client/packages/teampilot-common/test/hook_event_test.dart`（`enum` 14 值、`isIntercepting` 3 真 1 假、`tryParse`、`HookCliSupport` 三字段 const），和 `client/packages/teampilot-agent-api/test/hook_support_capability_test.dart`（`support()` 命中返回原值、未命中返回 `supported:false`、const map 不被改动）。

### Steps
1. 建 common 文件 + barrel export；把 app `hook_event.dart` 改 facade。
2. 建 api capability + barrel export。
3. 建 2 个测试文件。
4. `dart format` touched files。
5. 一个 commit，显式路径，message `refactor(hooks): sink HookEvent types to common and add HookSupportCapability contract`。

### Verification（report 逐条记录）
- `flutter analyze` → exit 0、**81 issues / 0 error**。
- 包级编译证明：`cd client && dart analyze packages/teampilot-common/lib packages/teampilot-agent-api/lib` → 0 issues。
- `--package packages/teampilot-common`（29→+N）、`--package packages/teampilot-agent-api`（45→+N）、`test/models/hook_event_test.dart` → 全绿（facade 零下游改动，原测试应原样通过）。
- gate 8/8；生成物 sha `f6c12147…` 不变。
- `grep -rn "enum HookEvent\|class HookCliSupport" client/lib client/packages` → 只在 common 一处定义。
- `git status` 干净（还原 lock）。

---

## Task 2 — 108 key 转置到 11 包 + 契约等价测试

BASE = T1 commit。

### Files

11 个包的 `lib/src/<x>_agent_definition.dart`：把 `capabilities => const []` 改为 `Iterable<AgentCapability> get capabilities => const [HookSupportCapability(<该 CLI 的 map>),];`，其中 `<该 CLI 的 map>` 是 `Map<HookEvent, HookCliSupport>` 字面量，形状如下（以 claude 的 `sessionStart` 为例，仅示意单条 entry 的写法）：
```dart
Iterable<AgentCapability> get capabilities => const [
  HookSupportCapability({
    HookEvent.sessionStart: HookCliSupport(
      supported: true,
      nativeEvent: 'SessionStart',
    ),
    // ...该 CLI 在 matrix 里出现的其余 event，逐条照抄 supported/approximate/nativeEvent
  }),
];
```
**每个包的 map 内容 = `HookEventCapability.matrix` 里该 `CliTool` 那一列的所有 `(event -> HookCliSupport)`**，通过下面的一次性脚本转置生成（不要手写/缩写）。每条 entry 的 `supported` / `approximate` / `nativeEvent` 三字段逐值 byte-faithful，一个不改；`approximate: true` 的 3 处（line 153/158/191 附近）必须保留。claude 包已有 4 个 capability，追加 `HookSupportCapability` 作为第 5 个。

（每包 `import 'package:teampilot_agent_api/teampilot_agent_api.dart';` 已存在，`HookSupportCapability`/`HookEvent`/`HookCliSupport` 经 api barrel / common 可见；若某包缺 common import 则补 `package:teampilot_common/teampilot_common.dart`。）

**转置脚本**（一次性，不进 commit）：读 `client/lib/models/hook_event.dart` 的 matrix 文本（`sed -n '58,481p'`），用 Dart/Python 解析出每个 `HookEvent.X: { CliTool.Y: HookCliSupport(...), ... }`，按 `CliTool` 聚合，为每个 CLI 生成一段 `HookEvent.X: HookCliSupport(...)` 列表。校验：11 个 CLI 生成的所有 entry 总数 **= 108**，与 14 分组 key 数之和一致。生成的 11 段代码分别写入对应包的 `capabilities`。逐包 `dart format` 后用等价测试（下方）兜底任何解析偏差。

新增 `client/test/models/hook_support_equivalence_test.dart`（app 侧，能同时 import 旧 matrix 与新 capability）：
```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/hook_event.dart';              // 旧 matrix（T3 删前）
import 'package:teampilot/services/cli/registry/agent_ports/app_agent_registry.dart';
import 'package:teampilot/models/team_config.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  setUp(() => AppAgentRegistry.instance.configureForTestWithNoopPorts());
  test('every (event, cli) matches the legacy matrix', () {
    for (final event in HookEvent.values) {
      for (final cli in CliTool.values) {
        final legacy = HookEventCapability.matrix[event]?[cli] ??
            const HookCliSupport(supported: false);
        final cap = AppAgentRegistry.instance
            .capability<HookSupportCapability>(cli.value);
        expect(cap, isNotNull, reason: '${cli.value} missing HookSupportCapability');
        final actual = cap!.support(event);
        expect(actual.supported, legacy.supported, reason: '$event/${cli.value}.supported');
        expect(actual.approximate, legacy.approximate, reason: '$event/${cli.value}.approximate');
        expect(actual.nativeEvent, legacy.nativeEvent, reason: '$event/${cli.value}.nativeEvent');
      }
    }
  });
}
```
（14 × 11 = 154 组合全跑；108 个有值的必须逐一相等，其余 46 个都是 `supported:false` 且 `nativeEvent:null`。）

### 反向验证（必须，写进 report）
临时把某一个包（如 grok）的 `HookSupportCapability` 从 `capabilities` 移除 → 跑等价测试 → 必须 RED（`isNotNull` 失败）；恢复。至少做 1 个包 + 1 个具体 event 值篡改两次反向验证，证明等价测试真的在比数据、不是恒真。

### Steps
1. 用一次性脚本从 `hook_event.dart` matrix 文本按 `CliTool` 聚合，生成 11 段 map 代码（脚本不进 commit）；人工逐行核对 3 字段（尤其 `approximate:true` 的 3 处）。
2. 改 11 个 definition + 补 import。
3. 建等价测试 + 反向验证（RED 后恢复）。
4. `dart format` touched files。
5. 一个 commit，显式路径，message `feat(agents): distribute the 108-key hook matrix to per-agent HookSupportCapability`。

### Verification
- 等价测试 154 组合全绿（report 记录用例数 / 断言数）。
- 11 包 `dart analyze`（各包 lib）→ 0 issues；`--package` 至少跑 claude + bundle + common + api，全绿。
- `flutter analyze` 81/0；gate 8/8；生成物 sha 不变（不重跑 build_runner）。
- `grep -c "HookSupportCapability" <11 definitions>` 各 ≥1；转置总 key 数 = 108（脚本报告 + 等价测试覆盖）。
- 反向验证 RED 输出记录；`git status` 干净。

---

## Task 3 — 查询层移出 models + 删 matrix

BASE = T2 commit。

### Files

新建 `client/lib/services/cli/registry/capabilities/hook_event_capability.dart`（services 层），内容为查询类（不再有 matrix 静态表）：
```dart
import 'package:teampilot_common/teampilot_common.dart';
import '../../../models/team_config.dart';                 // CliTool 参数（type-level 过渡，10.4 换 AgentId）
import '../agent_ports/app_agent_registry.dart';

/// 归一化事件查询：改走 registry 的 [HookSupportCapability]，宿主不再持有
/// 「所有 CLI × 所有事件」的静态矩阵（Spec 10.3）。
abstract final class HookEventCapability {
  HookEventCapability._();

  static HookCliSupport support(HookEvent event, CliTool cli) =>
      AppAgentRegistry.instance
          .capability<HookSupportCapability>(cli.value)
          ?.support(event) ??
      const HookCliSupport(supported: false);

  static bool supports(HookEvent event, CliTool cli) =>
      support(event, cli).supported;

  static String? nativeEvent(HookEvent event, CliTool cli) =>
      support(event, cli).nativeEvent;
}
```
（import 相对路径按新位置校正；`HookSupportCapability` 从 `package:teampilot_agent_api/teampilot_agent_api.dart` 引入。）

`client/lib/models/hook_event.dart` → **纯 facade**：
```dart
export 'package:teampilot_common/teampilot_common.dart' show HookEvent, HookCliSupport;
```
（删掉 `HookEventCapability` 整段与 `team_config.dart` import；只剩一行 export + 文件注释。）

**37 个调用面适配**：`grep -rln "HookEventCapability" client/lib client/test --include=*.dart` 全量枚举。分两类：
- **只 import `HookEvent`/`HookCliSupport` 数据**（多数）：import 路径保持 `package:teampilot/models/hook_event.dart`（facade 仍 export 两类型），**零改动**。
- **调用 `HookEventCapability.support/supports/nativeEvent`**：import 改为新路径 `package:teampilot/services/cli/registry/capabilities/hook_event_capability.dart`（或相对路径）。已确认的调用文件（T3 必须逐个核对、report 列全）：
  - lib: `services/cli/registry/capabilities/runtime_event_capability.dart`、`services/cli/registry/config_profile/claude_family_hook_writer.dart`、`.../hook_seat_context_completer.dart`、9 个 CLI `hook_writer.dart`（qoder/opencode/grok/flashskyai/codex/cursor/antigravity/codebuddy + claude-family）、`services/resource/providers/{endpoint,bus_awareness,runtime_event}_hook_contribution_provider.dart`、`services/resource/assemblers/hook_assembler.dart`、`pages/hooks/hook_editor_dialog.dart`。
  - test: `test/models/hook_event_test.dart`、`test/services/agent_runtime/runtime_event_adapter_test.dart`、`test/services/cli/antigravity/antigravity_hooks_test.dart`、`test/services/cli/codebuddy/codebuddy_capabilities_test.dart`、T2 的 `hook_support_equivalence_test.dart`。
- **测试 configure 链**（1B-9 教训）：所有在测试里调用 `HookEventCapability` 的文件，`setUp(() => AppAgentRegistry.instance.configureForTestWithNoopPorts())`（幂等、文件级 isolate 隔离）。report 列出加了 setUp 的文件清单。**不得弱化/删除任何现有断言**；`test/models/hook_event_test.dart` 的期望值（'PreToolUse'/'Stop'、codex supports shellCommandRequest 等）必须原样通过。

**契约等价测试改造**（matrix 删除后失去参照）：`hook_support_equivalence_test.dart` 去掉对 `HookEventCapability.matrix` 的引用，改为**按 11 个包逐一断言其 capability 的 map 内容**（冻结期望：从 T2 转置结果复制，或保留一份 `const Map<String, Map<HookEvent, HookCliSupport>> _expected` 在测试内），仍覆盖 108 个有值组合 + 关键不支持组合。等价守护不因删表而消失。

### 删除确认
`grep -rn "HookEventCapability.matrix\|Map<HookEvent, Map<CliTool" client/lib client/test` → 0。`grep -rn "CliTool.claude: HookCliSupport\|HookEvent.sessionStart: {" client/lib/models/hook_event.dart` → 0（matrix 已不在 models）。

### Steps
1. 建 services 层查询类；`hook_event.dart` 改纯 facade。
2. 全量枚举 37 调用面 → 改 import（需查询的文件）+ 测试补 setUp。
3. 改等价测试为冻结期望；跑定向测试到全绿（若 RED 先查是否漏了 setUp 或漏了 capability）。
4. `dart format` touched files。
5. 一个 commit，显式路径，message `refactor(hooks): resolve hook support through the agent registry, drop the 108-key matrix`。

### Verification
- `flutter analyze` → 81 / 0 errors；`grep "error •"` = 0。
- 定向：`... test/models/hook_event_test.dart test/models/hook_support_equivalence_test.dart test/services/cli test/services/agent_runtime test/services/resource test/pages/hooks` → 全绿。
- gate 8/8；4 包计数（common 29+N / api 45+N / claude 6+N / bundle 11，以实测为准）；生成物 sha 不变。
- `grep -rln "HookEventCapability" client/test` 每个文件都有 `configureForTestWithNoopPorts`（或等价 registry 配置）；report 列清单。
- 关键行为抽查：`HookEventCapability.nativeEvent(HookEvent.preToolUse, CliTool.claude) == 'PreToolUse'`、`nativeEvent(stop, flashskyai) == 'Stop'`、`supports(shellCommandRequest, codex) == true / claude == false`、`subagentStart` 语义不变（现有 hook_event_test 覆盖）。
- `git status` 干净。

---

## Task 4 — 验收 + spec §28

BASE = T3 commit。**只写 spec 记录，不加产品代码/测试**（允许修 gate/analyze 数值）。

### §28.1 交付提交
`git log --oneline 573a9e74b..HEAD` 核对：T1/T2/T3 各 1 commit（若某 Task 有 fix round 则如实记录、status 相应调整）+ 本 §28 commit；计划提交单列。若 Task 2/3 出现 2 commits，披露「one commit per Task」不成立（1B-9/10.1/10.2 先例）。

### §28.2 验证数据
4 包计数、gate 8/8、生成物 sha `f6c12147…`（未变）、`flutter analyze` **81/0**、包级 `dart analyze` 结果、等价测试 154 组合 + 反向验证 RED、定向测试计数、全量 suite 结果、锁还原、工作树干净。

### §28.3 设计裁定（6 条，全部写入）
= 上面 Design Rulings 6 条 + 诚实量化：删除了 108 个中心化 `CliTool` key / 14 事件分组的静态 map；11 个包各提供数据；**但 `CliTool` 参数签名与 16 个 hook_writer 的 `CliTool.xxx` 显式实参仍在（10.4 身份迁移）**——本检查点消的是「宿主枚举所有 CLI 的矩阵」，不是「所有 `CliTool.xxx` 字面量」。记录 matrix 数据 byte-faithful 转置（三字段全等、等价测试守护）。

### §28.4 `SDD-1B10-SCOPE-01` 后继 / 路线图状态
10.1 / 10.2 / 10.3 DONE。10.4 = `CliTool → AgentId` 身份迁移 + `workspace_cli_cache.bindingFor` → capability + `cli_bootstrap_wiring` 17 段 → registry 遍历 + 27 处 `CliTool.values` → `registry.all` + `decode` 去兜底 / aliases / journal legacy-name + RuntimeEvent 能力族。10.5 = l10n key 表 / `cliToolIconData` → `AgentUiFactory` / 删 `CliTool` / 双份副本收敛 / arb。**plan-phase scope ruling，NOT suite-failure waiver**（本检查点 suite 全绿，无需任何豁免）。

### §28.5 gate status + carry-forward
Global Constraints 表；结转 ledger deferred minors（10.2 的 `0xFF6B4FF` 注释 typo、doc 措辞、per-file-isolate 措辞、10.1 的 2 个 no-op 注释 / `_configured` 顺序、§24–§27 doc nit、app↔package 双份副本）；**记录「10.3 入口与全量 suite 均全绿 EXIT=0，是 1B/10.x 系列首个以全绿基线开始并交付的检查点；任何 `[E]` 视为回归」**。

### Full suite（一次真实运行，后台）
`cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart > /tmp/spec10-3-full-suite.log 2>&1; echo EXIT=$?`，`run_in_background: true` + `TaskOutput block=true` 等真实完成。记录 ACTUAL EXIT、末行、`[E]` / `Some tests failed` / `Address already in use` 计数。
**判据**：入口基线 `/tmp/spec10-3-entry-suite.log` = `10:52 +12757 ~2: All tests passed!` EXIT=0。10.3 全量 **必须 EXIT=0、`[E]`0**（±通过数漂移：11 包新增 capability 测试不进全量 suite、但 T1/T3 新增的 app 侧测试会 +N；±`~2` 抖动允许）。任何 `[E]` / 第 4 类断言失败 / 新 `Some tests failed` → `BLOCKED` 或 fix round（**本检查点基线全绿，任何失败都是本分支回归，必须修，无豁免、无噪声裁决**）。不发明豁免、不为追绿弱化测试。

### Global constraints
- 只 commit `docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md` 一个文件、显式路径、一个 commit；§28 追加在 §27.6 之后，append-only（不改更早小节）。`git diff --numstat` = `N 0`。
- 无 placeholder（`TBD`/`TODO`/`待补`/`N/A` 用于必需量测）；commit hash 与 git 核对；`git diff --check` 干净。
- 锁文件显式路径还原；`git status --short` 干净。

### Report contract
写 `.../2026-11-13-spec10-3-hook-support/task-4-report.md`：逐字命令 + exit code + 关键行；全量 suite 日志尾 + 与入口基线比对；偏差。返回：status / commit hash / 一行验证摘要 / concerns。

---

## 交付后
最终整分支 review（base = `573a9e74b` → 最终 HEAD），triage ledger 结转项，清 `.superpowers/sdd/` workspace，收尾 env 检测（分支保留、不 merge / 不 PR）。
