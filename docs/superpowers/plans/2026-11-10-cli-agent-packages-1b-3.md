# Spec 1/1B-3 共享纯 Dart 契约批量下沉 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 把 `registry/capabilities/` 下传递闭包全纯的 4 个共享契约按 §5.1/§5.2 分流批量下沉（2 个能力契约+数据类进 `teampilot-agent-api`、2 个跨 CLI 共享引擎进 `teampilot-common`），app 原路径改 re-export facade，验证 1B-2 的「契约进包 + typedef 桥接 + facade」模式能批量复制、跨 10 个 CLI 的引用零改动，并让第 2 个能力（值对象形态）走通 `AgentDefinition` 注册 → `AgentRegistry.capability<T>` 查询。

**Architecture:** 沿用 1B-2 的模式——api/common 定义真身、app 侧 `services/cli/registry/capabilities/<x>.dart` 改成 `export ... show ...;` facade，现有相对 import 零改动；`CliCapability = AgentCapability` 的 typedef 桥接（1B-2 Task 1）保证搬进 api 的能力仍是 `Iterable<CliCapability>` 的子类型，`ClaudeCliTool`/`CliToolRegistry.capability<T>`/`built_in_cli_tools.dart` 全部零改动。本检查点**不定义任何端口方法签名、不注入端口、不碰 `CliBootstrap`/`app_shell.dart`**：§17.7 的 ②③ 经实测在当前 codebase 无法写实（见下方 Scope Check），正式 defer 到 1B-4。选中的 4 个契约是实测「自身不 import app 类型 **且** 传递闭包 0 app 依赖 **且** 0 Flutter 依赖」的全部剩余项，能完整写实、不臆测任何签名。

**Tech Stack:** Dart 3.8+ / Flutter、`package:flutter_test`、`package:test`、`cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart <path/option>`、`flutter analyze --no-fatal-infos --no-fatal-warnings`、`git diff --exit-code`。

## Global Constraints

- 执行根：本计划所有命令的 cwd 为 SDD worktree 根 `/home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a`；文中 `cd client` 即 `cd <worktree>/client`，文件路径均为仓库根相对。
- **环境前缀（必带）**：本 shell 中 `dart run tool/run_tests.dart` 需要 `RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1`（lockfile 曾按 `pub.flutter-io.cn` 解析、`PUB_HOSTED_URL=pub.dev`；这是 1A 起既有的环境条件，1B-2 全程沿用）。写法：`cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agent-api`。**不得**为消除它而改 `client/pubspec.lock`、不得 `flutter pub get` 去「修」它；若命令瞬时改写了 lockfile，`git -C <worktree> restore <path>` 还原后再提交。绝不直接调用 `flutter test`。
- 包名（`pubspec.yaml` 的 `name`）只能用小写字母/数字/下划线；目录名可用连字符（`teampilot-agent-api`→`teampilot_agent_api`、`teampilot-common`→`teampilot_common`）。
- `teampilot-common` 运行时零 Flutter、不得 import 任何 `package:flutter/`，不得 import `package:teampilot/`（app）；`teampilot-agent-api` 只依赖 `flutter/widgets.dart` 的 `Widget`/`BuildContext` 类型 + `teampilot_common`，不得 import `package:teampilot/`，也不得 import 其它 `teampilot_agent_*` 包。
- agent 包不得出现 `package:teampilot/` 开头的 import、不得 import 其它 agent 包；`teampilot-agents/` 是纯容器。app 源码不得 import/export 任何具体 agent 包（`package:teampilot_agent_claude/...`）。
- **能力接口沿用现有名字**（`*Capability` 后缀、`CliCapability` 别名），不做全局 `Agent*` 重命名——那是 Spec 10 的工作。
- **能力契约进包用 re-export facade 过渡**：api/common 定义真身，app 侧 `services/cli/registry/capabilities/<x>.dart` 改成 `export 'package:teampilot_agent_api/teampilot_agent_api.dart' show ...;` 或 `export 'package:teampilot_common/teampilot_common.dart' show ...;`，使现有相对 import 零改动；facade 注释用 `//` 而非 `///`（避免 `dangling_library_doc_comments` info，1B-2 最终裁决）。过渡产物由 Spec 10 删除。
- **搬进 api 的能力契约**：`implements CliCapability` 必须改写为 `implements AgentCapability` 并 `import '../agent_capability.dart';`（`CliCapability` 是 app 侧 typedef，api 里不可用）；doc comment 里指向 app 类型的 `[Xxx]` 链接一律转成反引号纯文本或改写措辞（api 库无这些符号）。搬进 common 的引擎/数据类是纯 Dart、保持零 import。
- **不引入 app→agent 直接依赖**：app 侧 `services/cli/claude/capabilities/native_commands.dart` 及本计划所有 `services/cli/claude/` 下现有文件保持原样、不删、不改 facade；claude **包**（`client/packages/teampilot-agents/teampilot-agent-claude/`）的改动与 app 侧目录无关，勿混淆。
- 生成物 `register_all.g.dart` 提交 git；`build_runner` 从 `client/packages/teampilot-agents/teampilot-agents-bundle/` 目录内调用，规范命令 `dart run build_runner build`（不带 `--delete-conflicting-outputs`）。本计划不改 `ClaudeAgentDefinition` 的类名/构造签名/注解，生成物应保持不变。
- **绝不直接调用 `flutter test`**；一律 `cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart <path/option>`。内层 `flutter analyze --no-fatal-infos --no-fatal-warnings`；单文件用 `<path>`，整包用 `--package <path>`。
- 每个 Task 结束都要 `git commit`；提交只含本 Task 文件、用显式路径，绝不 `git add -A` / `git commit -a`。`client/packages/**` 下的 `pubspec.lock`、`build/` 为既有 housekeeping 产物，不提交、不删除、不修改。
- 本计划范围内**不修改** `app_shell.dart`、`CliBootstrap`、`built_in_cli_tools.dart`、`cli_tool_registry.dart`、`client/pubspec.yaml`、`client/pubspec.lock`、`register_all.g.dart`；`services/cli/registry/capabilities/` 下**仅**改本计划的 4 个 facade 文件（`cli_transport_capability.dart`、`team_behavior_capability.dart`、`hook_registry.dart`、`claude_family_hook_registry.dart`），其余 registry 文件不改；`services/cli/claude/` 下任何现有文件不改。
- 完成前基线：`flutter analyze` 退出 0（基线 62 条非致命 info/warning，0 error）、4 包 + app 两测试全绿、生成物确定性、全量 `run_tests.dart`（抖动按 §15.8/§16.7/§17.8 规则处理）。

## Scope Check（1B 的切分，来自 writing-plans）

Spec §9 的 1B 覆盖面经实测远超单计划容量，1B-1 已拆为检查点序列。spec §17.7 把「1B-3 入口」定义为三件事：①其余纯 Dart capability 按 1B-2 模板批量迁移、②8 组端口按实际调用点 TDD 增量扩展、③app 侧在 `CliBootstrap` 构造 `AgentContext` 时注入 8 组端口实现。**本计划实测复核发现 ②③ 在当前 codebase 状态下无法写实，且 ① 的「5 步模板」不能机械套到所有纯 Dart 契约上**，故 1B-3 收敛为「共享纯 Dart 契约批量下沉」一个可独立验证的检查点，并正式修订 §17.7（裁决全文写入 spec §18，不改 §17.7 原文以保留历史）：

| 检查点 | 范围 | 计划 |
|--------|------|------|
| 1B-1（已完成） | 契约地基：依赖隔离门禁 + 3 纯数据 model 下沉 + facade 模式 + bundle 契约测试去硬编码 | `2026-11-10-cli-agent-packages-1b-1.md` |
| 1B-2（已完成） | 能力契约打通薄片：双 marker typedef 桥接 + 1 能力接口进 api + 1 实现进 agent 包 + definition 接真实能力 + 端到端契约测试 + api 零 app import 门禁 | `2026-11-10-cli-agent-packages-1b-2.md` |
| **1B-3（本计划）** | **共享纯 Dart 契约批量下沉**：4 个全纯契约按 §5.1/§5.2 分流（2 能力契约+数据类进 api、2 共享引擎进 common）+ 4 facade 跨 10 CLI 零改动 + 第 2 能力（值对象形态）definition 注册→registry 查询 + common 零 app import 门禁 + §17.7②③ defer 裁决 | 本文 |
| 1B-4 | §17.7②③ 的写实落地 + 3 Flutter UI → `AgentUiFactory`、带 Flutter/`CliTool` 纠缠 model 下沉/身份策略、`app_shell.dart` 接线、8 旧 CLI legacy adapter、过渡 facade 清理、arb 补键、全量测试（精确入口见 §18） | 另出 |

**为何 ②③ 在本检查点无法确定/写实（实测证据，裁决编号 `SDD-1B3-DEFERRAL-01`，全文写入 §18）**：
1. **端口是零消费占位 stub**：`AgentPorts` 的 8 组接口（`AgentStorage`/`AgentFileSystem`/`AgentProcessRunner`/`AgentModelCatalog`/`AgentAcpRuntime`/`AgentHookRuntime`/`AgentLocalization`/`AgentLogger`）是 1B-1 为让 `AgentContext._validate` 通过的占位。实测 `client/lib` 内 `implements Agent*`（这 8 个）为 **0**、`AgentContext(`/`AgentPorts(` 构造点为 **0**、`registerAllAgents` 在 app 生产代码调用点为 **0**（仅 `client/test/services/cli/agent_registration_test.dart` 与 claude 包测试调用）；`cli_bootstrap.dart` 不 import 任何 `Agent*`、不构造 `AgentContext`。app 运行时仍全走老 `CliToolRegistry`/`ClaudeCliTool`。→ 此刻写 8 组 app 侧端口实现并注入 = 无任何消费者的死代码，且 `CliBootstrap`/`built_in_cli_tools.dart`/`app_shell.dart` 是 1B-1/1B-2 明令禁改文件（§9 把 app_shell 接线归 1B-4）。
2. **端口签名是 §5.3 开放设计，前置未完成**：1B-1（§16.7）、1B-2（§17.6④）两次裁决确立「不臆测签名、按实际调用点 TDD 增量」。「按调用点 TDD」的**前提是存在零耦合端口消费者**：实测消费宿主服务的 claude 能力接口（`mcp_capability`/`plugin_capability`/`cli_executable_capability`/`cli_session_capability`/`prompt_capability`…）全部 APP 耦合、且依赖带 `flutter/foundation.dart`/`CliTool` 纠缠的 model（`mcp_server_spec.dart` 等），后者由 §17.6⑤ 明确归 1B-4 下沉。前置未完成 → 本检查点写实不了端口 TDD。
3. **占位签名与真实 app 服务不符，锁死即错**：`AgentFileSystem.read(String)` 同步返回 `String`，真实 `Filesystem.listDir(String)` 是 `Future<List<FsDirEntry>>`；`AgentLocalization.label(String key)` 与强类型 `AppLocalizations` getter 不同形。这正印证 1B-1「不臆测签名」裁决——若在 1B-3 定稿会把错误签名写进契约层。

**为何 ① 的「每能力 5 步模板」不能机械套（实测证据，写入 §18 裁决）**：`registry/capabilities/` 32 文件里「自身不 import app 类型」的 6 项中，`native_command_capability.dart` 已在 1B-2 迁完、`acp_settings_capability.dart` 传递闭包牵出 **11 个 app 依赖**（`AcpAdapterInstaller`→`installer_types.dart`→`ssh_profile.dart` 等）而排除、`plugin_manifest_paths.dart` 带 `package:flutter/foundation.dart`（归 §17.6⑤/1B-4）。剩余 **4 个传递闭包全纯、零 Flutter** 的契约，形态各异，不能都走「接口进 api + agent 包提供实现 + definition 注册」：
- `cli_transport_capability.dart`：`final class CliTransportCapability`（值对象）+ `enum CliTransport`，10 个 CLI 各自 `const` 构造 → 进 api、无独立实现类、可直接作为值对象能力注册进 definition。
- `team_behavior_capability.dart`：`abstract interface TeamBehaviorCapability` + `enum MemberAgentPresetStyle`，9 个 CLI 各自 `implements`，但实现（如 `ClaudeTeamBehavior`）同时 `implements CliLaunchArgProvider`、依赖 `CliLaunchContext`/`TeamMemberNaming`/`TeamMode` 等 app 类型 → 只搬接口+enum 进 api、实现留 app、不注册 definition。
- `hook_registry.dart`（`GeneratedScript` 数据类）、`claude_family_hook_registry.dart`（`mergeHooksInto` 纯函数）：§5.1 点名的「跨 CLI 共享实现…下沉到 common 的 `claude_family/` 一类共享目录」→ 进 `teampilot-common`，不是能力契约、不注册 definition。
因此本检查点验证的是「**批量下沉 + facade 批量兼容 + 逐形态的注册条件**」，而非 5 步模板的机械复制；可注册的能力仅 `CliTransportCapability`（值对象形态，Task 4），与 1B-2 的 interface 形态能力并列，共同证明 `AgentRegistry.capability<T>` 对两种能力形态成立。

**本计划明确不含（spec 项由 1B-4 覆盖，非遗漏）**：8 组端口方法签名定稿、8 组 app 侧端口实现与 `CliBootstrap`/`app_shell` 注入、消费宿主服务的能力接口纯 Dart 化、带 `foundation`/`CliTool` 纠缠 model 下沉、3 个 Flutter UI 工厂、`CliTool→AgentId` 身份迁移（Spec 10）、legacy adapter、8 旧 CLI 进同一 registry、arb 补键、其余 APP 耦合能力接口搬 api、30+ 能力接口 `Agent*` 重命名。

## File Structure

```
client/lib/services/cli/registry/capabilities/
  cli_transport_capability.dart        # 改：→ re-export facade（Task 1）
  team_behavior_capability.dart       # 改：→ re-export facade（Task 2）
  hook_registry.dart                  # 改：→ re-export facade（Task 3）
  claude_family_hook_registry.dart    # 改：→ re-export facade（Task 3）
client/packages/teampilot-agent-api/
  lib/teampilot_agent_api.dart                          # 改：+2 export（Task 1/2）
  lib/src/capabilities/cli_transport_capability.dart   # 新增：值对象能力+enum 真身（Task 1）
  lib/src/capabilities/team_behavior_capability.dart   # 新增：接口+enum 真身（Task 2）
  test/cli_transport_capability_test.dart              # 新增：api 契约单测（Task 1）
  test/team_behavior_capability_test.dart              # 新增：api 契约单测（Task 2）
client/packages/teampilot-common/
  lib/teampilot_common.dart                              # 改：+2 export（Task 3）
  lib/src/claude_family/hook_registry.dart               # 新增：GeneratedScript 真身（Task 3）
  lib/src/claude_family/claude_family_hook_registry.dart # 新增：mergeHooksInto 真身（Task 3）
  test/claude_family_shared_test.dart                    # 新增：common 契约单测（Task 3）
client/packages/teampilot-agents/teampilot-agent-claude/
  lib/src/claude_agent_definition.dart       # 改：capabilities +1 值对象能力（Task 4）
  test/claude_agent_definition_test.dart     # 改：+1 断言（Task 4）
client/test/services/cli/
  agent_registration_test.dart               # 改：+1 端到端查询 test（Task 4）
client/packages/teampilot-agents/teampilot-agents-bundle/test/
  agent_boundary_test.dart                   # 改：+1 common 零 app import 门禁（Task 5）
docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md  # 改：追加 §18（Task 5）
```

---

### Task 1: `CliTransportCapability` 契约进 api + facade

**Files:**
- Create: `client/packages/teampilot-agent-api/lib/src/capabilities/cli_transport_capability.dart`
- Modify: `client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart`
- Create: `client/packages/teampilot-agent-api/test/cli_transport_capability_test.dart`
- Modify: `client/lib/services/cli/registry/capabilities/cli_transport_capability.dart`（→ facade）

**Interfaces:**
- Consumes: `AgentCapability`（api `src/agent_capability.dart`，1A/1B-2 既有）；`CliCapability = AgentCapability` typedef 桥接（1B-2 Task 1，app 侧）。
- Produces: api barrel 导出 `CliTransport`、`CliTransportCapability`；app 侧 `services/cli/registry/capabilities/cli_transport_capability.dart` 成为 re-export facade，`show CliTransport, CliTransportCapability`（这两个符号覆盖 15/13 处引用的全部用法）。后续 Task 4 用 `CliTransportCapability` 作 definition 能力。

- [ ] **Step 1: 写失败测试（api 侧契约单测）**

创建 `client/packages/teampilot-agent-api/test/cli_transport_capability_test.dart`：
```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  test('CliTransport has pty and acp values', () {
    expect(CliTransport.values, [CliTransport.pty, CliTransport.acp]);
  });

  test('CliTransportCapability resolves default transport and flags', () {
    const both = CliTransportCapability(
      supported: {CliTransport.pty, CliTransport.acp},
    );
    expect(both.defaultTransport, CliTransport.acp);
    expect(both.acpOnly, isFalse);
    expect(both.canChooseTransport, isTrue);
    expect(both.supports(CliTransport.pty), isTrue);

    const acpOnly = CliTransportCapability(supported: {CliTransport.acp});
    expect(acpOnly.acpOnly, isTrue);
    expect(acpOnly.canChooseTransport, isFalse);

    const override = CliTransportCapability(
      supported: {CliTransport.pty, CliTransport.acp},
      defaultTransport: CliTransport.pty,
    );
    expect(override.defaultTransport, CliTransport.pty);
  });

  test('CliTransportCapability is an AgentCapability', () {
    const cap = CliTransportCapability(supported: {CliTransport.acp});
    expect(cap, isA<AgentCapability>());
  });
}
```

- [ ] **Step 2: 运行测试确认 RED**

```bash
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agent-api test/cli_transport_capability_test.dart
```
Expected: 编译失败 —— `Undefined name: 'CliTransport'` / `Undefined name: 'CliTransportCapability'`（api barrel 尚未导出这两个符号）。

- [ ] **Step 3: 写 api 侧真身**

创建 `client/packages/teampilot-agent-api/lib/src/capabilities/cli_transport_capability.dart`（逐字内容；相对 app 原文件仅两处差异：`implements CliCapability`→`implements AgentCapability` + 增 `import '../agent_capability.dart';`；doc 里指向 app 类型的 `[AcpCapability]` / `[CliToolRegistry.launchesAcpOnly]` 已转反引号/改写，`[supported]`/`[defaultTransport]`/`[CliTransport.acp]` 是 api 库内符号故保留）：
```dart
import '../agent_capability.dart';

/// How TeamPilot drives a CLI process.
enum CliTransport {
  /// Interactive terminal: PTY plus argv assembled from launch contributions.
  pty,

  /// Agent Client Protocol over stdio (`cli --acp`, or an adapter binary).
  acp,
}

/// Which launch transports a CLI supports, and the one used when a launch
/// request does not pick a transport.
///
/// This is the single source of truth for transport availability: [supported]
/// containing [CliTransport.acp] must match the definition registering an
/// `AcpCapability` (asserted when the built-in registry is assembled).
///
/// A singleton `{acp}` set marks an ACP-only CLI (Gemini, CodeBuddy, Qoder);
/// call sites read that through the registry's ACP-only lookup and must not
/// compare `CliTool` values.
final class CliTransportCapability implements AgentCapability {
  const CliTransportCapability({
    required this.supported,
    CliTransport? defaultTransport,
  }) : _defaultTransport = defaultTransport;

  /// Transports this CLI can launch with. Declared as a const set literal on
  /// the tool definition (never mutated).
  final Set<CliTransport> supported;

  final CliTransport? _defaultTransport;

  bool supports(CliTransport transport) => supported.contains(transport);

  /// ACP when supported (the personal ACP preference default), otherwise PTY.
  ///
  /// Declare [defaultTransport] explicitly to override for a CLI that keeps
  /// PTY as its default despite speaking ACP.
  CliTransport get defaultTransport =>
      _defaultTransport ??
      (supports(CliTransport.acp) ? CliTransport.acp : CliTransport.pty);

  /// True when ACP is the only launch mode (no PTY fallback).
  bool get acpOnly => supported.length == 1 && supports(CliTransport.acp);

  /// True when the user can pick between PTY and ACP: both transports are
  /// declared. ACP-only CLIs have nothing to choose, so no personal switch.
  bool get canChooseTransport =>
      supports(CliTransport.pty) && supports(CliTransport.acp);
}
```

- [ ] **Step 4: api barrel 增 1 行 export**

在 `client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart` 的 `export 'src/capabilities/native_command_capability.dart';` 之后追加一行：
```dart
export 'src/capabilities/cli_transport_capability.dart';
```

- [ ] **Step 5: app 原路径改 re-export facade**

把 `client/lib/services/cli/registry/capabilities/cli_transport_capability.dart` **整文件替换**为（`//` 注释，不用 `///`）：
```dart
// Contract lives in package:teampilot_agent_api (Spec 1/1B-3).
// Re-export keeps existing relative imports across all CLI tool definitions
// and the built-in registry resolving without changes.
export 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show CliTransport, CliTransportCapability;
```

- [ ] **Step 6: 运行测试确认 GREEN + analyze**

```bash
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agent-api
cd client && flutter analyze --no-fatal-infos --no-fatal-warnings
```
Expected: api 包 `All tests passed!`（原 12 + 新增 3 = 15）；`flutter analyze` 退出 0，无新增 error-severity 诊断。此步同时验证 facade：`built_in_cli_tools.dart` 的 `_verifyRequired<CliTransportCapability>`、`cli_tool_registry.dart` 的 `capability<CliTransportCapability>` / `launchesAcpOnly`、10 个 CLI 的 `const CliTransportCapability(...)` 构造、以及 `pages/` 下 2 处 `CliTransport.acp` 引用全部零改动编译通过——正是 typedef 桥接（1B-2 Task 1）在批量下的价值。若 analyze 报缺符号，检查 facade `show` 是否漏符号（实测这两个符号覆盖全部引用）；不要改任何调用点。

- [ ] **Step 7: 提交**

```bash
cd /home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a && \
  git add client/packages/teampilot-agent-api/lib/src/capabilities/cli_transport_capability.dart \
          client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart \
          client/packages/teampilot-agent-api/test/cli_transport_capability_test.dart \
          client/lib/services/cli/registry/capabilities/cli_transport_capability.dart && \
  git commit -m "feat(agents): move CliTransportCapability contract into agent api" -- \
          client/packages/teampilot-agent-api/lib/src/capabilities/cli_transport_capability.dart \
          client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart \
          client/packages/teampilot-agent-api/test/cli_transport_capability_test.dart \
          client/lib/services/cli/registry/capabilities/cli_transport_capability.dart
```
提交前 `git status --short` 应只显示这 4 个文件（若 lockfile 被瞬时改写，`git -C <worktree> restore client/pubspec.lock`）。

---

### Task 2: `TeamBehaviorCapability` 契约进 api + facade

**Files:**
- Create: `client/packages/teampilot-agent-api/lib/src/capabilities/team_behavior_capability.dart`
- Modify: `client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart`
- Create: `client/packages/teampilot-agent-api/test/team_behavior_capability_test.dart`
- Modify: `client/lib/services/cli/registry/capabilities/team_behavior_capability.dart`（→ facade）

**Interfaces:**
- Consumes: `AgentCapability`（api）；Task 1 的 api barrel export 模式。
- Produces: api barrel 导出 `TeamBehaviorCapability`、`MemberAgentPresetStyle`；app 侧原路径成为 facade，`show` 这两个符号（覆盖 36/12 处引用的全部用法）。9 个 CLI 的 `implements TeamBehaviorCapability` 实现**留在 app**（`ClaudeTeamBehavior` 等），本计划不搬、不注册 definition（见 Scope Check）。

- [ ] **Step 1: 写失败测试（api 侧契约单测）**

创建 `client/packages/teampilot-agent-api/test/team_behavior_capability_test.dart`：
```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  test('MemberAgentPresetStyle enumerates both catalog styles', () {
    expect(MemberAgentPresetStyle.values, [
      MemberAgentPresetStyle.flashskyaiCatalog,
      MemberAgentPresetStyle.claudeAgentType,
    ]);
  });

  test('TeamBehaviorCapability is an AgentCapability', () {
    expect(_Impl(), isA<AgentCapability>());
  });

  test('TeamBehaviorCapability getters are part of the contract', () {
    final cap = _Impl();
    expect(cap.supportsNativeTeam, isTrue);
    expect(cap.doneEventNames, {'Stop'});
    expect(cap.agentPresetStyle, MemberAgentPresetStyle.claudeAgentType);
  });
}

final class _Impl implements TeamBehaviorCapability {
  @override
  bool get supportsNativeTeam => true;
  @override
  bool get longBlockingWaitForMessage => true;
  @override
  bool get supportsLocalStdioBridge => false;
  @override
  Set<String> get doneEventNames => const {'Stop'};
  @override
  bool get requiresPtyFallback => false;
  @override
  bool get usesDoorbellPush => false;
  @override
  bool get defaultForceWaitBeforeStop => false;
  @override
  bool get usesClaudeRoster => true;
  @override
  bool get usesShellActivity => false;
  @override
  MemberAgentPresetStyle? get agentPresetStyle =>
      MemberAgentPresetStyle.claudeAgentType;
}
```

- [ ] **Step 2: 运行测试确认 RED**

```bash
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agent-api test/team_behavior_capability_test.dart
```
Expected: 编译失败 —— `Undefined name: 'TeamBehaviorCapability'` / `Undefined name: 'MemberAgentPresetStyle'`。

- [ ] **Step 3: 写 api 侧真身**

创建 `client/packages/teampilot-agent-api/lib/src/capabilities/team_behavior_capability.dart`（逐字内容见下方代码块）。相对 app 原文件仅两处差异：`implements CliCapability`→`implements AgentCapability` + 增 `import '../agent_capability.dart';`；doc 里所有指向 app 类型的方括号引用（如 `[TeamMode.native]`、`[TeamBus]`、`[TeamMemberConfig.agent]`、`[FlashskyaiAgentCatalog]`）改成反引号纯文本——这些类型在 api 库作用域内不可解析，方括号引用会悬空。下方逐字代码已按此处理（doc 中无残留方括号类型引用）：
```dart
import '../agent_capability.dart';

/// 团队协作:原生团队、Bus 传输、turn 结束语义、wait-before-stop、presence、成员 agent 预设。
abstract interface class TeamBehaviorCapability implements AgentCapability {
  /// The CLI implements first-party multi-agent native teams (roster + team flags),
  /// not merely parallel single-agent terminals under `TeamMode.native`.
  ///
  /// Register on tool definitions that pass `--team-name` / `--team` (etc.) and
  /// provision a shared native roster. Mixed-mode teams use `TeamBus` instead
  /// and do not require this capability.
  bool get supportsNativeTeam;

  /// True when the CLI parks in a long-blocking `wait_for_message` (claude,
  /// flashskyai, codex, opencode); false for doorbell CLIs (cursor).
  bool get longBlockingWaitForMessage;

  /// Whether this CLI supports a local stdio bridge for bus transport.
  /// Only claude currently uses this.
  bool get supportsLocalStdioBridge;

  /// Agent-status hook event names that mean "turn ended" (→ done).
  Set<String> get doneEventNames;

  /// Whether the PTY-quiet turn-end fallback may clear the seat
  /// (done event may be unreliable for this CLI).
  bool get requiresPtyFallback;

  /// Whether this is a doorbell-push CLI (mixed mode: `/idle` must end the
  /// bus turn).
  bool get usesDoorbellPush;

  /// Mixed-mode default for keeping the member in `wait_for_message`.
  ///
  /// All built-in CLIs return `false` (members rest at the prompt). Cursor
  /// additionally cannot park — its MCP tools have an agent hard limit of
  /// ~60s — see `longBlockingWaitForMessage`.
  bool get defaultForceWaitBeforeStop;

  bool get usesClaudeRoster;

  bool get usesShellActivity;

  /// Member `TeamMemberConfig.agent` is wired into this CLI at launch (e.g.
  /// flashskyai `--agent`, Claude roster `agentType`). Unsupported CLIs
  /// return null.
  MemberAgentPresetStyle? get agentPresetStyle;
}

enum MemberAgentPresetStyle {
  /// Built-in + user `agents/*.md` catalog (`FlashskyaiAgentCatalog`).
  flashskyaiCatalog,

  /// Free-text roster `agentType` (falls back to member id when empty).
  claudeAgentType,
}
```

- [ ] **Step 4: api barrel 增 1 行 export**

在 `client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart` 的 `export 'src/capabilities/cli_transport_capability.dart';`（Task 1 追加的那行）之后追加：
```dart
export 'src/capabilities/team_behavior_capability.dart';
```

- [ ] **Step 5: app 原路径改 re-export facade**

把 `client/lib/services/cli/registry/capabilities/team_behavior_capability.dart` **整文件替换**为：
```dart
// Contract lives in package:teampilot_agent_api (Spec 1/1B-3).
// Re-export keeps all 9 CLI implementations and the built-in registry's
// capability<TeamBehaviorCapability> lookups resolving without changes.
export 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show TeamBehaviorCapability, MemberAgentPresetStyle;
```

- [ ] **Step 6: 运行测试确认 GREEN + analyze**

```bash
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agent-api
cd client && flutter analyze --no-fatal-infos --no-fatal-warnings
```
Expected: api 包 `All tests passed!`（15 + 新增 3 = 18）；`flutter analyze` 退出 0、无新增 error。此步验证 9 个 CLI 的 `implements TeamBehaviorCapability` 实现（app 侧，含 `ClaudeTeamBehavior`）与 `cli_tool_registry.dart` 的 `capability<TeamBehaviorCapability>(...).supportsNativeTeam` / `.agentPresetStyle` 等 36 处引用在 facade 后零改动编译通过。

- [ ] **Step 7: 提交**

```bash
cd /home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a && \
  git add client/packages/teampilot-agent-api/lib/src/capabilities/team_behavior_capability.dart \
          client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart \
          client/packages/teampilot-agent-api/test/team_behavior_capability_test.dart \
          client/lib/services/cli/registry/capabilities/team_behavior_capability.dart && \
  git commit -m "feat(agents): move TeamBehaviorCapability contract into agent api" -- \
          client/packages/teampilot-agent-api/lib/src/capabilities/team_behavior_capability.dart \
          client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart \
          client/packages/teampilot-agent-api/test/team_behavior_capability_test.dart \
          client/lib/services/cli/registry/capabilities/team_behavior_capability.dart
```

---

### Task 3: 2 个跨 CLI 共享引擎进 common（§5.1）+ facade

**Files:**
- Create: `client/packages/teampilot-common/lib/src/claude_family/hook_registry.dart`
- Create: `client/packages/teampilot-common/lib/src/claude_family/claude_family_hook_registry.dart`
- Modify: `client/packages/teampilot-common/lib/teampilot_common.dart`
- Create: `client/packages/teampilot-common/test/claude_family_shared_test.dart`
- Modify: `client/lib/services/cli/registry/capabilities/hook_registry.dart`（→ facade）
- Modify: `client/lib/services/cli/registry/capabilities/claude_family_hook_registry.dart`（→ facade）

**Interfaces:**
- Consumes: `teampilot_common`（纯 Dart 零 Flutter，§5.1）；`dart:convert` 等标准库均不需要（两个引擎零 import）。
- Produces: common barrel 导出 `GeneratedScript`（数据类）、`mergeHooksInto`（幂等 hooks 合并纯函数）；app 两个原路径成为 facade，各 `show` 1 个符号（`GeneratedScript` 覆盖 9 处引用、`mergeHooksInto` 覆盖 5 处引用，含 `registry/config_profile/claude_family_hook_writer.dart` 等跨 CLI 共享调用点）。两者不是能力契约、不注册 definition。

- [ ] **Step 1: 写失败测试（common 侧契约单测）**

创建 `client/packages/teampilot-common/test/claude_family_shared_test.dart`：
```dart
import 'package:teampilot_common/teampilot_common.dart';
import 'package:test/test.dart';

void main() {
  test('GeneratedScript carries fileName/content and optional targetDirectory',
      () {
    const plain = GeneratedScript(fileName: 'a.sh', content: 'echo hi');
    expect(plain.fileName, 'a.sh');
    expect(plain.content, 'echo hi');
    expect(plain.targetDirectory, isNull);

    const targeted = GeneratedScript(
      fileName: 'b.sh',
      content: 'echo bye',
      targetDirectory: '/opt/hooks',
    );
    expect(targeted.targetDirectory, '/opt/hooks');
  });

  test('mergeHooksInto appends a new hook entry', () {
    final result = mergeHooksInto(
      <String, Object?>{},
      <String, Object?>{
        'hooks': {
          'PreToolUse': [
            {
              'matcher': 'Bash',
              'hooks': [
                {'type': 'command', 'command': 'notify'},
              ],
            },
          ],
        },
      },
    );
    final hooks = result['hooks'] as Map<String, Object?>;
    expect((hooks['PreToolUse'] as List).length, 1);
  });

  test('mergeHooksInto is idempotent on (matcher, command) and keeps absence',
      () {
    Map<String, Object?> section(String command) => <String, Object?>{
      'hooks': {
        'PreToolUse': [
          {
            'matcher': 'Bash',
            'hooks': [
              {'type': 'command', 'command': command},
            ],
          },
        ],
      },
    };
    final once = mergeHooksInto(<String, Object?>{}, section('notify'));
    final twice = mergeHooksInto(once, section('notify'));
    final hooks = twice['hooks'] as Map<String, Object?>;
    expect((hooks['PreToolUse'] as List).length, 1,
        reason: 'duplicate (matcher, command) must not be appended');

    final absent = mergeHooksInto(<String, Object?>{}, <String, Object?>{
      'hooks': <String, Object?>{},
    });
    expect(absent.containsKey('hooks'), isFalse,
        reason: 'empty merge into settings without hooks keeps the key absent');
  });
}
```

- [ ] **Step 2: 运行测试确认 RED**

```bash
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-common test/claude_family_shared_test.dart
```
Expected: 编译失败 —— `Undefined name: 'GeneratedScript'` / `Undefined name: 'mergeHooksInto'`。

- [ ] **Step 3: 写 common 侧真身（两个文件，逐字复制 app 原内容、零 import）**

创建 `client/packages/teampilot-common/lib/src/claude_family/hook_registry.dart`：
```dart
/// 生成的脚本文件（统一 writer / 装配点落盘）。
class GeneratedScript {
  const GeneratedScript({
    required this.fileName,
    required this.content,
    this.targetDirectory,
  });

  final String fileName;
  final String content;

  /// Optional target directory for target-native scripts that live outside
  /// the shared hooks directory. The provisioner performs the actual write.
  final String? targetDirectory;
}
```

创建 `client/packages/teampilot-common/lib/src/claude_family/claude_family_hook_registry.dart`：
```dart
/// 装配点工具：把 [hooksSection]（统一 writer 输出的 `settings.json` 片段）
/// 幂等并入 settings 的 `hooks` 段（按 (event, url|command) 判重，重复不追加）。
/// Task 19 收敛后为唯一装配入口（旧 CliHookSpec 资产注册路径已删除）。
Map<String, Object?> mergeHooksInto(
  Map<String, Object?> settings,
  Map<String, Object?> hooksSection,
) {
  final merged = Map<String, Object?>.from(settings);
  final hooks = Map<String, Object?>.from(
    (merged['hooks'] as Map?)?.cast<String, Object?>() ?? const {},
  );
  for (final entry in (hooksSection['hooks'] as Map).entries) {
    final event = entry.key as String;
    final incoming = List<Object?>.from((entry.value as List?) ?? const []);
    final existing = List<Object?>.from((hooks[event] as List?) ?? const []);
    for (final inc in incoming) {
      if (!existing.any((e) => _sameHookEntry(e, inc))) existing.add(inc);
    }
    hooks[event] = existing;
  }
  // 空合并且原 settings 无 hooks 键 → 保持"无 hooks 键"的缺席语义（占位资产
  // 未补全时不会写入 hooks: {}）。
  if (hooks.isEmpty && !merged.containsKey('hooks')) return merged;
  merged['hooks'] = hooks;
  return merged;
}

bool _sameHookEntry(Object? a, Object? b) {
  if (a is! Map || b is! Map) return false;
  final ha = a['hooks'];
  final hb = b['hooks'];
  if (ha is! List || hb is! List || ha.isEmpty || hb.isEmpty) return false;
  final fa = ha.first as Map;
  final fb = hb.first as Map;
  return a['matcher'] == b['matcher'] &&
      (fa['url'] ?? fa['command']) == (fb['url'] ?? fb['command']);
}
```

- [ ] **Step 4: common barrel 增 2 行 export**

在 `client/packages/teampilot-common/lib/teampilot_common.dart` 末尾追加（`export` 整个库只导出 public 符号；`_sameHookEntry` 是私有符号不会外泄）：
```dart
export 'src/claude_family/hook_registry.dart';
export 'src/claude_family/claude_family_hook_registry.dart';
```

- [ ] **Step 5: app 两个原路径改 re-export facade**

把 `client/lib/services/cli/registry/capabilities/hook_registry.dart` **整文件替换**为：
```dart
// Shared engine lives in package:teampilot_common/claude_family (Spec 1/1B-3, §5.1).
// Re-export keeps all CLI hook writers resolving without changes.
export 'package:teampilot_common/teampilot_common.dart' show GeneratedScript;
```

把 `client/lib/services/cli/registry/capabilities/claude_family_hook_registry.dart` **整文件替换**为：
```dart
// Shared engine lives in package:teampilot_common/claude_family (Spec 1/1B-3, §5.1).
// Re-export keeps claude/flashskyai hook writers resolving without changes.
export 'package:teampilot_common/teampilot_common.dart' show mergeHooksInto;
```

- [ ] **Step 6: 运行测试确认 GREEN + analyze**

```bash
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-common
cd client && flutter analyze --no-fatal-infos --no-fatal-warnings
```
Expected: common 包 `All tests passed!`（原 9 + 新增 3 = 12）；`flutter analyze` 退出 0、无新增 error。此步验证 6 个 CLI 目录 + `registry/` 下对 `GeneratedScript` 的引用、`claude`/`flashskyai` + `registry/config_profile/` 对 `mergeHooksInto` 的引用在 facade 后零改动编译通过，且 common 两个新文件零 import（`package:test` 门禁在 Step 6 的 `--package` 测试与 Task 5 门禁共同保证零 Flutter/零 app import）。

- [ ] **Step 7: 提交**

```bash
cd /home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a && \
  git add client/packages/teampilot-common/lib/src/claude_family/hook_registry.dart \
          client/packages/teampilot-common/lib/src/claude_family/claude_family_hook_registry.dart \
          client/packages/teampilot-common/lib/teampilot_common.dart \
          client/packages/teampilot-common/test/claude_family_shared_test.dart \
          client/lib/services/cli/registry/capabilities/hook_registry.dart \
          client/lib/services/cli/registry/capabilities/claude_family_hook_registry.dart && \
  git commit -m "feat(common): move claude-family shared hook engines into common" -- \
          client/packages/teampilot-common/lib/src/claude_family/hook_registry.dart \
          client/packages/teampilot-common/lib/src/claude_family/claude_family_hook_registry.dart \
          client/packages/teampilot-common/lib/teampilot_common.dart \
          client/packages/teampilot-common/test/claude_family_shared_test.dart \
          client/lib/services/cli/registry/capabilities/hook_registry.dart \
          client/lib/services/cli/registry/capabilities/claude_family_hook_registry.dart
```

---

### Task 4: 第 2 能力（值对象形态）definition 注册 → registry 查询

**Files:**
- Modify: `client/packages/teampilot-agents/teampilot-agent-claude/lib/src/claude_agent_definition.dart`
- Modify: `client/packages/teampilot-agents/teampilot-agent-claude/test/claude_agent_definition_test.dart`
- Modify: `client/test/services/cli/agent_registration_test.dart`

**Interfaces:**
- Consumes: Task 1 的 api `CliTransportCapability`/`CliTransport`；1B-2 的 `NativeCommandCapability`、`ClaudeNativeCommands`、`AgentRegistry.capability<T>`、`registerAllAgents`、`AgentContext(ports: _allPorts)`。
- Produces: `ClaudeAgentDefinition.capabilities` 含 1 个 interface 形态能力（`ClaudeNativeCommands`）+ 1 个值对象形态能力（`CliTransportCapability`）；端到端断言 `registry.capability<CliTransportCapability>(claude)` 可查，证明两种能力形态都经 typedef 桥接被 api registry 识别。

- [ ] **Step 1: 写失败测试（app 端到端 + claude 包断言）**

在 `client/test/services/cli/agent_registration_test.dart` 的 `main()` 内、现有第 3 个 `test('registered claude exposes the api NativeCommandCapability', ...)` 之后追加一个 `test(...)`（不改现有 3 个 test、`_allPorts`、`_Stub`；`CliTransportCapability`/`CliTransport` 已由文件顶部 `import 'package:teampilot_agent_api/teampilot_agent_api.dart';` 提供，无需新增 import）：
```dart
  test('registered claude exposes the api CliTransportCapability', () {
    final registry = AgentRegistry();
    registerAllAgents(registry, AgentContext(ports: _allPorts));

    final transport = registry.capability<CliTransportCapability>(
      const AgentId('claude'),
    );
    expect(transport?.supports(CliTransport.pty), isTrue);
    expect(transport?.supports(CliTransport.acp), isTrue);
    expect(transport?.acpOnly, isFalse);
  });
```

在 `client/packages/teampilot-agents/teampilot-agent-claude/test/claude_agent_definition_test.dart` 的第一个 `test(...)` 内、`expect(definition.capabilities, isNotEmpty);` 之后追加 1 个断言：
```dart
    expect(
      definition.capabilities.whereType<CliTransportCapability>().single
          .supports(CliTransport.acp),
      isTrue,
    );
```

- [ ] **Step 2: 运行测试确认 RED**

```bash
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart test/services/cli/agent_registration_test.dart
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agent-claude
```
Expected: app 测试第 4 个 test 失败 —— `transport` 为 `null`（`expect(transport?.supports(...), isTrue)` 得 `null`），因为 definition 尚未注册 `CliTransportCapability`；claude 包测试 `whereType<CliTransportCapability>().single` 抛 `Bad state: No element`。其余既有断言不受影响。

- [ ] **Step 3: definition 注册值对象能力**

在 `client/packages/teampilot-agents/teampilot-agent-claude/lib/src/claude_agent_definition.dart` 把 `capabilities` getter：
```dart
  @override
  Iterable<AgentCapability> get capabilities => const [
    ClaudeNativeCommands(),
  ];
```
改为（只加 1 行，`CliTransportCapability`/`CliTransport` 来自文件已 import 的 api barrel；值对象 `const` 构造，与 app 侧 `ClaudeCliTool.transport` 的支持集一致）：
```dart
  @override
  Iterable<AgentCapability> get capabilities => const [
    ClaudeNativeCommands(),
    CliTransportCapability(supported: {CliTransport.pty, CliTransport.acp}),
  ];
```
不动 `@TeampilotAgent(...)`、`id`、`metadata`、`ui`、`_ClaudeUiFactory`、`import` 行——`register_all.g.dart` 的类名/构造签名/注解不变，生成物不变。

- [ ] **Step 4: 运行测试确认 GREEN + analyze**

```bash
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart test/services/cli/agent_registration_test.dart
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agent-claude
cd client && flutter analyze --no-fatal-infos --no-fatal-warnings
```
Expected: app 测试 `All tests passed!`（3 + 1 = 4）；claude 包 2 个 test 全过（第 1 个 test 内新增断言通过，计数不变）；`flutter analyze` 退出 0、无新增 error。

- [ ] **Step 5: 提交**

```bash
cd /home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a && \
  git add client/packages/teampilot-agents/teampilot-agent-claude/lib/src/claude_agent_definition.dart \
          client/packages/teampilot-agents/teampilot-agent-claude/test/claude_agent_definition_test.dart \
          client/test/services/cli/agent_registration_test.dart && \
  git commit -m "feat(agents): register value-object CliTransportCapability on claude definition" -- \
          client/packages/teampilot-agents/teampilot-agent-claude/lib/src/claude_agent_definition.dart \
          client/packages/teampilot-agents/teampilot-agent-claude/test/claude_agent_definition_test.dart \
          client/test/services/cli/agent_registration_test.dart
```

---

### Task 5: 门禁增强、验收与 spec §18 记录

**Files:**
- Modify: `client/packages/teampilot-agents/teampilot-agents-bundle/test/agent_boundary_test.dart`
- Modify: `docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md`（追加 §18）

**Interfaces:**
- Consumes: Task 1–4 全部产出；`agent_boundary_test.dart` 顶部的 `dartFilesUnder` / `commonLib`（`Directory('../../teampilot-common/lib')`，1B-2 既有）。
- Produces: common 零 app import 门禁（对称 1B-2 的 api 门禁）；spec §18 完成记录、§17.7②③ defer 裁决、1B-4 精确入口，作为下一检查点事实源。

- [ ] **Step 1: 门禁增强（common 包不得 import app）**

在 `client/packages/teampilot-agents/teampilot-agents-bundle/test/agent_boundary_test.dart` 的 `main()` 内追加一个 `test(...)`（现有 5 个 test 不变；复用 `dartFilesUnder` / `commonLib`）：
```dart
  test('teampilot-common never imports the app package', () {
    final files = dartFilesUnder(commonLib);
    expect(files, isNotEmpty, reason: 'common/lib must contain dart sources');
    for (final file in files) {
      final source = file.readAsStringSync();
      expect(
        RegExp(r"""(?:import|export)\s+['"]package:teampilot/""")
            .hasMatch(source),
        isFalse,
        reason: '${file.path} imports package:teampilot/ (app)',
      );
    }
  });
```

```bash
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agents-bundle
```
Expected: `All tests passed!`（原 7 + 新增 1 = 8）。Task 3 新增的 common `src/claude_family/*.dart` 零 import，门禁通过；common 既有的 `agent_id.dart`/`models/*.dart` 也不 import app，门禁通过。

- [ ] **Step 2: 内层全量验证**

```bash
cd client && flutter pub get && flutter analyze --no-fatal-infos --no-fatal-warnings
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-common
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agent-api
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agent-claude
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agents-bundle
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart test/services/cli/cli_capability_test.dart test/services/cli/agent_registration_test.dart
```
Expected: 全部退出码 0；`flutter analyze` 基线 62 条非致命 info/warning（0 error）不是失败。4 包计数：common **12** / api **18** / claude **2** / bundle **8**；app 两测试：cli_capability **1**、agent_registration **4**。`flutter pub get` 若改写 `client/pubspec.lock`，`git -C <worktree> restore client/pubspec.lock` 还原。

- [ ] **Step 3: 生成物确定性**

```bash
cd client/packages/teampilot-agents/teampilot-agents-bundle && flutter pub get && dart run build_runner build
cd /home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a && \
  git diff --exit-code -- client/packages/teampilot-agents/teampilot-agents-bundle/lib/register_all.g.dart
```
Expected: `git diff --exit-code` 退出 0。`ClaudeAgentDefinition` 的类名/构造签名/注解未变，生成物内容不变（仍为 `import 'package:teampilot_common/teampilot_common.dart' as common;`、`registry.defaultId = const common.AgentId('claude');`、`registry.register(a0.ClaudeAgentDefinition(context));`）。

- [ ] **Step 4: 全量 suite（按 §15.8/§16.7/§17.8 处理并发抖动）**

```bash
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart > /tmp/1b3-full-suite.log 2>&1; echo EXIT=$?
```
后台运行并等待真实退出码（约 16–22 分钟），不要提前断言结果。按 spec §15.8 / §16.7 / §17.8 的既定规则：全量并发下偶发的 `loading ...` 加载抖动、loopback `Address already in use` 端口竞争、或 80ms 时序窗口类既有点测试（如 `chat_cubit_rewind_fork_fix_test.dart`）属既有环境噪声——单独运行该文件确认 `All tests passed!` 即视为非回归、如实记录，不修产品代码。**§17.8 的 `SDD-1B2-RULING-01` 豁免仅限其具名的 1 个失败，1B-3 必须重新确认全量 suite 状态，不得沿用豁免**；若出现新的、涉及 1B-3 触及文件（4 个 facade、api/common 4 个契约真身、`claude_agent_definition.dart`、4 个新增/改测试）的真实断言失败，report `BLOCKED` 并附逐字失败输出。全量 suite 收尾若 `flutter pub get`/runner 改写 `client/pubspec.lock`，`git -C <worktree> restore client/pubspec.lock` 还原，保证工作树干净。

- [ ] **Step 5: 追加 spec §18 并提交**

向 `docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md` 追加 `## 18. 1B-3 完成记录（共享纯 Dart 契约批量下沉）`，写入**具体**结果、无占位符、无「通过/不通过」二选一、无「写明」类指令残留：

1. 日期 `2026-11-10`；Task 1–4 的 4 个实现提交 SHA + 本 §18 提交（第 5 个）。
2. Step 1–3 各验证命令与退出码；4 包计数（common 12 / api 18 / claude 2 / bundle 8）与 app 两测试计数（cli_capability 1、agent_registration 4）；生成物确定性结论（`git diff --exit-code` 退出 0、`register_all.g.dart` 内容 unchanged）；全量 suite 结果（退出码、通过/跳过/失败计数、任何抖动及单跑确认，如实记录）。
3. **设计裁决记录**：
   - 4 个全纯契约按 §5.1/§5.2 分流：`cli_transport_capability`（值对象 + enum）、`team_behavior_capability`（interface + enum）进 api；`hook_registry`（`GeneratedScript`）、`claude_family_hook_registry`（`mergeHooksInto`）进 common `src/claude_family/`。排除 `acp_settings_capability`（传递闭包 11 app 依赖）与 `plugin_manifest_paths`（`flutter/foundation.dart`）的实测依据。
   - 逐形态注册条件：仅 `CliTransportCapability`（值对象）可进 `ClaudeAgentDefinition.capabilities` 并被 `AgentRegistry.capability<T>` 查询；`TeamBehaviorCapability` 实现 app 耦合留 app、两个共享引擎非能力契约——故 §17.7① 的「每能力 5 步模板」不能机械套，本检查点验证的是「批量下沉 + facade 批量兼容 + 逐形态注册」。
   - typedef 桥接（§17.6①）在批量下的验证：4 facade 使 10 个 CLI + `built_in_cli_tools.dart`/`cli_tool_registry.dart`/`pages/` 的全部引用零改动；api 能力 `implements AgentCapability` 后仍满足 `Iterable<CliCapability>`。
   - app 侧 `services/cli/claude/` 下现有文件零改动、不引入 app→agent 依赖（§17.6③ 沿用）。
4. **§17.7②③ 的正式 defer 裁决**（裁决编号 `SDD-1B3-DEFERRAL-01`，日期 2026-11-10，裁决者 controller，用户已授权「按最好的架构和可扩展性来」）：**该裁决正文已由 controller 在本计划 Scope Check 逐字给定**，执行者只做转录 + 补实测数字，不得自行改写措辞、扩大或缩小范围——逐字写入本计划 Scope Check 「为何 ②③ 在本检查点无法确定/写实」的 3 条实测证据（8 组零消费占位 stub / 端口签名 §5.3 开放设计且前置 model 下沉在 1B-4 / 占位签名与真实 app 服务不符）；明确认定「8 组端口 TDD 增量」与「`CliBootstrap` 注入」**不在 1B-3 范围、非遗漏、待 1B-4 写实**，且 1B-3 期间 `AgentPorts` 未新增/改动任何方法签名（§17.6④ 沿用）。此 defer 是**计划阶段的架构范围裁定**（并非「全量 suite 失败的非回归豁免」）；若 Step 4 全量 suite 出现失败，一律按 §15.8/§16.7/§17.8 规则如实记录、需要 controller 单独裁决时 report `BLOCKED` 上报，**执行者不得在 §18 自行授予任何 suite 失败豁免**。
5. **1B-4 精确入口**（写实、非占位）：
   - (a) 前置：带 `foundation`/`CliTool` 纠缠的 model 下沉（§17.6⑤，用 `package:meta`/`package:collection` 剥离 Flutter、随身份策略处理 `CliTool`），使 mcp/plugin/executable/session 等消费宿主服务的能力接口可纯 Dart 化。
   - (b) 逐文件读 claude 50 文件真实调用点，先写失败测试再补 `AgentPorts` 方法，按 8 组分批 TDD 长出**真实**端口签名（替换 1B-1 的占位 stub）；不自上而下预设签名。
   - (c) app 侧提供 8 组端口实现，在 `CliBootstrap`/`app_shell.dart` 接线构造 `AgentContext` 并注入，打通生产 `registerAllAgents` 链路（当前 app 生产代码零调用）。
   - (d) 3 个 Flutter UI → `AgentUiFactory`、`CliTool→AgentId` 身份策略、8 旧 CLI legacy adapter 进同一 `AgentRegistry`、过渡 facade 清理、arb 补键、全量测试。
   - (e) 1B-4 启动时按 §16.7/§17.8 要求在当前主干重新确认全量 suite；`SDD-1B2-RULING-01` 与任何 1B-3 裁决的豁免仅限其具名失败、不得沿用。
6. **1B-3 gate status**：交付物全部通过 + 全量 suite 结果如实记录后，结论为「1B-3 交付完成，1B-4 入口满足；1B-4 开始时必须重新确认全量 suite」。

```bash
cd /home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a && \
  git add docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md \
          client/packages/teampilot-agents/teampilot-agents-bundle/test/agent_boundary_test.dart && \
  git commit -m "docs: record 1B-3 shared-contract slice and 1B-4 entry" -- \
          docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md \
          client/packages/teampilot-agents/teampilot-agents-bundle/test/agent_boundary_test.dart
```

- [ ] **Step 6: 自查工作树**

```bash
cd /home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a && git status --short
```
Expected: 空（工作树干净，无残留 `pubspec.lock` / `build/` / 测试注入）。

---

## Self-Review

**1. Spec coverage**（对照 §5.1/§5.2/§9/§17.7）：
- §5.2「能力接口搬进 api」→ Task 1/2（2 个全纯能力契约+数据类）。§5.1「跨 CLI 共享实现下沉 common `claude_family/`」→ Task 3（2 个共享引擎）。
- §17.7①「批量迁移 + facade + 契约测试」→ Task 1/2/3 各按 1B-2 模式写实；「definition 注册 + 端到端查询」→ Task 4（唯一可写实的值对象能力）。
- §17.7②③ → 明确 defer 并在 §18 正式裁决 + 1B-4 精确入口（Task 5），非遗漏。
- §17.7⑤ 基准（1B-3 启动时重新确认全量 suite）→ Task 5 Step 4（全量 suite 重新跑，不沿用 §17.8 豁免）。
- 依赖方向 §4.2、api/common 零 app import → Task 5 Step 1 门禁 + 各 Task Step 6 的 analyze。

**2. Placeholder scan**：无 `TBD`/`TODO`/`implement later`/`fill in`/`Similar to Task`/`写明`/`二选一` 作为留白；每处「写入具体结果」是指令（§18 由执行者填真实 SHA/退出码/计数），与 1B-2 Step 5 同措辞，非占位符。所有代码步骤含完整逐字代码、命令含预期输出。

**3. Type consistency**：
- `CliTransportCapability`/`CliTransport`（Task 1 定义）→ Task 1 测试、Task 4 definition/测试/端到端测试全部同名同包 `teampilot_agent_api`。
- `TeamBehaviorCapability`/`MemberAgentPresetStyle`（Task 2 定义）→ Task 2 测试同名；11 个 getter（`supportsNativeTeam`…`agentPresetStyle`）在 `_Impl` 与 app 侧 `ClaudeTeamBehavior` 实现一致（逐字核对 `team_behavior.dart`/`team_behavior_capability.dart`）。
- `GeneratedScript`/`mergeHooksInto`（Task 3 定义）→ Task 3 测试同名；测试对 `mergeHooksInto` 的 `(matcher, url|command)` 判重与空合并缺席语义，与 `_sameHookEntry` 实现一致。
- facade `show` 符号：Task 1 `CliTransport, CliTransportCapability`（实测覆盖 15/13 引用）、Task 2 `TeamBehaviorCapability, MemberAgentPresetStyle`（36/12）、Task 3 `GeneratedScript`（9）/`mergeHooksInto`（5）——均无 `CliCapability` 经 facade 间接可见的隐患（实测「用 CliCapability 但未直接 import」为 0）。
- `registerAllAgents` / `AgentContext(ports: _allPorts)` / `registry.capability<T>` / `AgentId('claude')`：Task 4 沿用 1B-2 既有签名。
- 计数链：api 12→（Task1 +3）15→（Task2 +3）18；common 9→（Task3 +3）12；bundle 7→（Task5 +1）8；app agent_registration 3→（Task4 +1）4；claude 2 不变（Task 4 在既有 test 内加断言、不增 test）→ 与 Task 5 Step 2/Spec §18 计数一致。
