# Spec 1/1B-4 D2 端口倒置打通 + foundation model 下沉 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 第一次真正打通 1B 的核心机制 D2「端口倒置」——让一个 claude 包能力经 `AgentContext.ports.<真实端口>` 消费宿主服务、app 侧提供该端口实现并注入、端到端契约测试验证；同时批量下沉 2 个带 `flutter/foundation.dart` 的能力接口数据类到 `teampilot-common`（§17.6⑤ 首次落地），为后续能力接口纯 Dart 化铺路。

**Architecture:** 沿用 1B-1/1B-2/1B-3 已验证的模式并第一次突破它们没碰的核心机制：
- **model 下沉**：api/common 定义真身、app 侧 `models/<x>.dart` 改 re-export facade，现有相对 import 零改动。`launch_security_policy` 删 `@immutable` 注解去 foundation；`mcp_server_spec` 用纯 Dart 等价函数替换 `listEquals`/`mapEquals`（不引入第三方依赖，common 保持零 Flutter 零第三方）。
- **D2 端口**：`AgentFileSystem` 的 1B-1 占位签名（同步 `exists/read/write/list(String)`）按 `roster_activity_source.dart` 的**真实调用点**逐字替换成 `joinAll(Iterable<String>)` / `Future<AgentFileStat> stat(String)` / `Future<String?> readString(String)`——签名从调用点长出，不自上而下预设（§5.3 / §18.8(b)）。api 侧新增纯 Dart 投影类型 `AgentFileStat` + 能力接口 `RosterActivityCapability`；claude 包新增 `ClaudeRosterActivityCapability` 实现（消费 `context.ports.fileSystem`），注册进 `ClaudeAgentDefinition.capabilities`；app 侧新增 `AppAgentFileSystem` 把真实 `Filesystem` 适配成端口。测试链路 `registerAllAgents(registry, AgentContext(ports: ...))` 注入，契约测试验证 `registry.capability<RosterActivityCapability>(claude).readMemberWorking(...)` 的真实行为。
- **不碰生产接线**：`registerAllAgents` 在 app 生产代码零调用（§9「8 个 CLI 保持现状」、§1 非目标「不改变运行时行为」），端口注入在测试链路写实验证；生产 `CliBootstrap`/`app_shell` 接线明确归后续检查点。这是 1B-1/1B-2/1B-3 连续 defer D2 后**第一次真正验证该机制**，不再 defer。

**Tech Stack:** Dart 3.8+ / Flutter、`package:flutter_test`、`package:test`、`cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart <path/option>`、`flutter analyze --no-fatal-infos --no-fatal-warnings`、`git diff --exit-code`、worktree 绝对路径脚本（批量）。

## Global Constraints

- 执行根：本计划所有命令的 cwd 为 SDD worktree 根 `/home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a`；文中 `cd client` 即 `cd <worktree>/client`，文件路径均为仓库根相对。
- **环境前缀（必带）**：本 shell 中 `dart run tool/run_tests.dart` 需要 `RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1`（lockfile 曾按 `pub.flutter-io.cn` 解析、`PUB_HOSTED_URL=pub.dev`；1A 起既有条件，1B-1/1B-2/1B-3 全程沿用）。写法：`cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-common`。**不得**为消除它而改 `client/pubspec.lock`、不得 `flutter pub get` 去「修」它；命令瞬时改写的 `client/pubspec.lock` 或 `client/packages/**/pubspec.lock` 一律 `git -C <worktree> restore <path>` 还原后再提交。绝不直接调用 `flutter test`。
- 包名（`pubspec.yaml` 的 `name`）只能用小写字母/数字/下划线；目录名可用连字符。
- `teampilot-common` 运行时零 Flutter、零 `package:teampilot/`（app）import；`teampilot-agent-api` 只依赖 `flutter/widgets.dart` 的 `Widget`/`BuildContext` + `teampilot_common`，不得 import `package:teampilot/` 或其它 `teampilot_agent_*`。本计划**不给 common 引入任何第三方依赖**（foundation 剥离用纯 Dart 等价实现）。
- agent 包不得出现 `package:teampilot/` 开头的 import、不得 import 其它 agent 包；app 源码不得 import/export 任何具体 agent 包（`package:teampilot_agent_claude/...`）。`teampilot-agents/` 是纯容器。
- **能力接口沿用现有名字**（`*Capability` 后缀、`CliCapability = AgentCapability` 别名），不做全局 `Agent*` 重命名（Spec 10）。api 内新增能力接口 `implements AgentCapability` 并 `import '../agent_capability.dart';`。
- **契约进包用 re-export facade 过渡**：api/common 定义真身，app 侧 `models/<x>.dart` 改成 `export 'package:teampilot_common/teampilot_common.dart' show ...;`，现有相对 import 零改动；facade 注释用 `//` 而非 `///`（避免 `dangling_library_doc_comments` info，1B-2 最终裁决）。
- **端口签名从真实调用点长出、不臆测**：`AgentFileSystem` 的新签名逐字对应 `client/lib/services/cli/claude/roster_activity_source.dart` 对 `Filesystem` 的 3 个调用（`pathContext.join` / `stat` / `readString`），不预设 8 组里其余 7 组。占位方法实测 app 生产零调用，替换安全。
- **app 侧旧实现保留不动**：`client/lib/services/cli/claude/roster_activity_source.dart`（app 版 `ClaudeRosterActivitySource`）保持原样、不删、不改 facade；claude 包内新增独立 `ClaudeRosterActivityCapability` 实现（新注册路径用），两者共享同一 api 契约，由 Spec 10 收敛（§17.6③ 同款过渡债）。
- 生成物 `register_all.g.dart` 提交 git；`build_runner` 从 `client/packages/teampilot-agents/teampilot-agents-bundle/` 目录内调用 `dart run build_runner build`（不带 `--delete-conflicting-outputs`）。本计划不改 `ClaudeAgentDefinition` 的类名/单参构造/`@TeampilotAgent` 注解，生成物应不变。
- **绝不直接调用 `flutter test`**；一律 `cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart <path/option>`。内层 `flutter analyze --no-fatal-infos --no-fatal-warnings`；单文件用 `<path>`，整包用 `--package <path>`。
- 每个 Task 结束都要 `git commit`；提交只含本 Task 文件、用显式路径，绝不 `git add -A` / `git commit -a`。`client/packages/**` 下的 `pubspec.lock`、`build/` 为既有 housekeeping 产物，不提交、不删除、不修改。
- 本计划范围内**不修改** `app_shell.dart`、`CliBootstrap`、`built_in_cli_tools.dart`、`cli_tool_registry.dart`、`client/pubspec.yaml`、`client/pubspec.lock`、`register_all.g.dart`、`services/cli/claude/roster_activity_source.dart`、`services/cli/claude/team_roster_service.dart`、`services/io/filesystem.dart`；`services/cli/registry/` 下除本计划显式列出的文件外不改。
- **worktree 隔离（严格执行）**：所有编辑只在本 worktree `/home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a/` 内、用绝对路径进行；**绝不触碰主 checkout** `/home/hhoa/git/hhoa/teampilot/`（在 `main` 分支、有 42 个未提交改动）。dispatch 时把 brief 里每条 `cd client` 都替换成 `cd <worktree>/client`，编辑用绝对路径，git 用 `git -C <worktree>`。
- **改写与验证手段**：本计划用 re-export facade，现有 import 零改动，不依赖任何跨文件引用自动改写；3 处 stub 同步是明确的行内点改（直接 `Edit`/`Write`）。批量脚本（若需要）必须用 worktree 内绝对路径，最终一律以 `flutter analyze --no-fatal-infos --no-fatal-warnings` + `dart run tool/run_tests.dart` 兜底（AGENTS.md 硬规则）。不使用任何 IDE/MCP 辅助工具。

## Scope Check（1B 的切分，来自 writing-plans）

Spec §9 定义 1B = 「claude 50 文件迁入包、63 个 app 内部依赖改走 common/api/端口、3 个 Flutter UI 改 `AgentUiFactory`、app 侧适配器与 import 机械改写、过渡 facade 与 legacy adapter、全量测试」，§18.8 又把 1B-4 入口细化为 (a) model 下沉 (b) 8 组端口 TDD (c) app 侧端口实现 + `CliBootstrap`/`app_shell` 接线 (d) 3 UI + `CliTool→AgentId` 身份策略 + 8 旧 CLI legacy adapter + facade 清理 (e) suite 复核。1B-1 已把 1B 拆成检查点序列；1B-2（能力契约薄片）、1B-3（共享纯 Dart 契约批量下沉）已完成并各经整检查点 review。**本计划实测复核发现 §18.8 把多个巨型独立子系统 + 一处 Spec 10 越界压进单一检查点**，故 1B-4 收敛为「第一次打通 D2 端口机制 + 第一批 foundation model 下沉」一个可独立验证的检查点，并正式修订 §9/§18.8 口径（裁决写进 spec §19，不改 §9/§18.8 原文以存历史）：

| 检查点 | 范围 | 计划 |
|--------|------|------|
| 1B-1（已完成） | 契约地基 + 3 纯数据 model 下沉 + facade + bundle 契约测试 | `2026-11-10-cli-agent-packages-1b-1.md` |
| 1B-2（已完成） | 能力契约打通薄片（typedef 桥接 + `NativeCommandCapability` 进 api + 实现进包 + 端到端查询） | `2026-11-10-cli-agent-packages-1b-2.md` |
| 1B-3（已完成） | 共享纯 Dart 契约批量下沉（2 能力契约进 api + 2 共享引擎进 common + facade + 值对象能力注册） | `2026-11-10-cli-agent-packages-1b-3.md` |
| **1B-4（本计划）** | **D2 端口倒置第一次写实**：`AgentFileSystem` 真实签名 + `RosterActivityCapability` 端口消费者进 claude 包 + app 侧 adapter + 端到端注入契约测试；**foundation model 下沉第一批**：`launch_security_policy` + `mcp_server_spec` 剥离 `flutter/foundation.dart` 进 common。门禁 + 验收 + §9/§18.8 口径修订 | 本文 |
| 后续（另出） | 其余 7 组端口按真实调用点 TDD 增量、`CliBootstrap`/`app_shell` 生产接线、3 Flutter UI → `AgentUiFactory`、纠缠 `CliTool` 的 model 随身份策略、`CliTool→AgentId`（§9 归 Spec 10）、8 旧 CLI legacy adapter、过渡 facade 清理、arb 补键 | 见 §19 |

**为何本检查点不再 defer D2（与前三次裁决的关键区别）**：1B-1/1B-2/1B-3 连续三次把端口 defer，实测理由是「占位 stub 零消费、注入无消费者、签名是 §5.3 开放设计」。本计划复核发现这些理由里混入了**1B 本来就不该做的事**：
- 「生产 `registerAllAgents` 零接线」——§9 明确 1B 是垂直切片、8 CLI 保持现状，接通生产本就是 Spec 10 的事；1B-2/1B-3 的 D3 链路也全在测试链路验证、没碰运行时。D2 同样可在 `AgentContext(ports:...)` 测试链路写实，不破 §1「不改变运行时行为」。
- 「端口消费者不存在」——`client/lib/services/cli/claude/roster_activity_source.dart` 是 claude 专属（跨 CLI 共享=0）、只依赖 `Filesystem`、逻辑自包含的 D2 端口消费点。把它的 `Filesystem` 调用投影成 api 端口，签名逐字从调用点长出，不是臆测。
- 于是 1B-4 第一次真正验证「agent 包能力 → api 端口 → app 实现 → 注入 → 契约测试」这一 1B 核心机制，打破连续 defer。

**为何 model 下沉是「2 个」而非全仓批量（实测数据，写入 §19）**：
- `client/lib/models/` 共 119 文件；按「传递闭包全纯 + 零 `CliTool` + foundation 可等价剥离」筛选有 83 个可纯 Dart 下沉——但绝大多数（`git_*`/`vault_*`/`install_job_*`/`app_notification` 等）与 agent 隔离、D2 端口毫无关系，盲目搬是发散的机械运动，非本 spec 目标。
- §18.8(a) 的判据是「使**消费宿主服务的能力接口**可纯 Dart 化」：18 个能力接口直接引用 12 个 model，其中可纯 Dart 剥离的 5 个里 3 个（`credential_*`/`probe`）已在 1B-1 下沉，剩 `launch_security_policy`、`mcp_server_spec`（2 个，本计划下沉）+ `plugin.dart`（带 `plugin_external_source.dart`/`catalog/catalog_types.dart` 传递闭包 + `package:crypto`/`package:equatable` 两个第三方依赖；`CatalogMetrics extends Equatable` 把 app 侧便利基类带进契约层，是独立分层决策，归后续检查点，附实测于 §19）。
- 另外 7 个纠缠 `CliTool` 或传递闭包牵 `team_config`→`CliTool` 的 model（`app_provider_config`/`cli_preset`/`session_usage`/`team_config`/`hook_entry`/`hook_event`/`discoverable_member`）随身份策略处理；`CliTool→AgentId` 实测在 **409 文件**（§9 估计 271）、19 个 `Map<CliTool,…>` 静态表、19 处 `CliTool.values`，按 §9/§3 D4/D5 **明确归 Spec 10**——§18.8(d) 把它写进 1B-4 是 spec 内部口径冲突，本计划正式修订（§19）。
- 因此本计划下沉 `launch_security_policy` + `mcp_server_spec` 两个——它们是 §17.6⑤ 点名的「带 foundation 纯数据 model 剥离下沉」的**全部可写实落地**，且直接服务 D2 前置（`cli_launch_security_capability` / `mcp_capability` 的数据类）。这不是回避工作量：本检查点的主菜是 D2 端口闭环（api 签名改造 + 3 处 stub 同步 + claude 包能力 + app adapter + 端到端测试），model 下沉是它的前置。

**本计划明确不含（spec 项由后续检查点覆盖，非遗漏，逐条写入 §19）**：其余 7 组端口签名 TDD、`CliBootstrap`/`app_shell` 生产接线、3 个 Flutter UI 工厂、`CliTool→AgentId` 身份迁移（Spec 10）、8 旧 CLI legacy adapter、过渡 facade 清理、arb 补键、纠缠 `CliTool` 的 model、`plugin.dart` 及其传递闭包、全仓 83 个无关 model、30+ 能力接口 `Agent*` 重命名。

## File Structure

```
client/lib/models/
  launch_security_policy.dart          # 改：→ re-export facade（Task 1）
  mcp_server_spec.dart                 # 改：→ re-export facade（Task 2）
client/packages/teampilot-common/
  lib/teampilot_common.dart            # 改：+2 export（Task 1/2）
  lib/src/models/launch_security_policy.dart        # 新增：真身，删 @immutable / 去 foundation（Task 1）
  lib/src/models/mcp_server_spec.dart               # 新增：真身，纯 Dart 等价替换 listEquals/mapEquals（Task 2）
  test/launch_security_policy_test.dart            # 新增：common 契约单测（Task 1）
  test/mcp_server_spec_test.dart                   # 新增：common 契约单测（Task 2）
client/packages/teampilot-agent-api/
  lib/teampilot_agent_api.dart         # 改：+1 export（Task 3）
  lib/src/agent_ports.dart             # 改：AgentFileSystem 真实签名 + AgentFileStat（Task 3）
  lib/src/capabilities/roster_activity_capability.dart  # 新增：能力接口（Task 3）
  test/agent_context_test.dart         # 改：_NoopFileSystem 同步新签名（Task 3，3 处 stub 之一）
  test/agent_ports_test.dart           # 新增：AgentFileSystem 端口契约单测（Task 3）
client/packages/teampilot-agents/teampilot-agent-claude/
  lib/teampilot_agent_claude.dart      # 改：+1 export（Task 4）
  lib/src/roster_activity_capability.dart          # 新增：端口消费者实现（Task 4）
  lib/src/claude_agent_definition.dart # 改：capabilities 注册该能力（Task 4）
  test/claude_agent_definition_test.dart          # 改：_Stub 同步新签名（Task 3）+ 断言（Task 4）
  test/roster_activity_capability_test.dart       # 新增：claude 包契约单测（Task 4）
client/lib/services/cli/registry/
  agent_ports/app_agent_file_system.dart          # 新增：app 侧端口实现（Task 5）
client/test/services/cli/
  agent_registration_test.dart         # 改：_Stub 同步新签名（Task 3）+ 端到端端口消费 test（Task 5）
  app_agent_file_system_test.dart      # 新增：app adapter 投影单测（Task 5）
client/packages/teampilot-agents/teampilot-agents-bundle/test/
  agent_boundary_test.dart             # 改：硬化既有 common pure-Dart 门禁（假阳性修正）+ 1 门禁（app adapter 不得被 agent 包 import）（Task 6）
docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md  # 改：追加 §19（Task 6）
```

---

### Task 1: `launch_security_policy.dart` foundation 剥离下沉 common + facade

**Files:**
- Create: `client/packages/teampilot-common/lib/src/models/launch_security_policy.dart`
- Modify: `client/packages/teampilot-common/lib/teampilot_common.dart`
- Create: `client/packages/teampilot-common/test/launch_security_policy_test.dart`
- Modify: `client/lib/models/launch_security_policy.dart`（→ facade）

**Interfaces:**
- Consumes: `teampilot_common`（纯 Dart 零 Flutter）；`package:test`。
- Produces: common barrel 导出 `LaunchApprovalPolicy` / `LaunchSandboxPolicy` / `LaunchHookTrustPolicy` / `LaunchSecurityPolicy` / `acpPermissionToJson` / `acpPermissionFromJson`（6 符号，覆盖 10 处引用的全部用法）。后续 Task 2 复用本 Task 的 facade 模式。

- [ ] **Step 1: 写失败测试（common 侧契约单测）**

创建 `client/packages/teampilot-common/test/launch_security_policy_test.dart`：
```dart
import 'package:teampilot_common/teampilot_common.dart';
import 'package:test/test.dart';

void main() {
  test('LaunchSecurityPolicy presets and value equality', () {
    const a = LaunchSecurityPolicy();
    const b = LaunchSecurityPolicy();
    expect(a, b);
    expect(a.hashCode, b.hashCode);
    expect(a, LaunchSecurityPolicy.fullAccess);
    expect(
      LaunchSecurityPolicy.cliDefault.approval,
      LaunchApprovalPolicy.cliDefault,
    );
    expect(LaunchSecurityPolicy.ask.approval, LaunchApprovalPolicy.ask);
    expect(
      LaunchSecurityPolicy.askReadOnlyTrusted.sandbox,
      LaunchSandboxPolicy.readOnly,
    );
  });

  test('requiresDangerousExecution reflects the full-access default', () {
    expect(const LaunchSecurityPolicy().requiresDangerousExecution, isTrue);
    expect(LaunchSecurityPolicy.ask.requiresDangerousExecution, isFalse);
  });

  test('copyWith overrides a single dimension', () {
    const base = LaunchSecurityPolicy();
    final changed = base.copyWith(approval: LaunchApprovalPolicy.ask);
    expect(changed.approval, LaunchApprovalPolicy.ask);
    expect(changed.sandbox, base.sandbox);
    expect(changed.requiresDangerousExecution, isFalse);
  });

  test('acp permission json round-trips ask', () {
    expect(acpPermissionToJson(LaunchSecurityPolicy.ask), 'ask');
    expect(acpPermissionToJson(const LaunchSecurityPolicy()), isNull);
    expect(acpPermissionFromJson('ask'), LaunchSecurityPolicy.ask);
    expect(acpPermissionFromJson(null), LaunchSecurityPolicy.fullAccess);
  });
}
```

- [ ] **Step 2: 运行测试确认 RED**

```bash
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-common test/launch_security_policy_test.dart
```
Expected: 编译失败 —— `LaunchSecurityPolicy` / `LaunchApprovalPolicy` / `acpPermissionToJson` 等符号未从 `package:teampilot_common/teampilot_common.dart` 导出。

- [ ] **Step 3: 写 common 侧真身**

创建 `client/packages/teampilot-common/lib/src/models/launch_security_policy.dart`（逐字内容；相对 app 原文件 `client/lib/models/launch_security_policy.dart` 仅两处差异：删 `import 'package:flutter/foundation.dart';`、删类上 `@immutable` 注解；`@immutable` 只是 analyzer 注解、无运行时行为，类本就 `const` 构造 + 全 `final` 字段，删除不改变语义）：
```dart
enum LaunchApprovalPolicy { cliDefault, ask, autoApprove, never }

enum LaunchSandboxPolicy { cliDefault, readOnly, workspaceWrite, fullAccess }

enum LaunchHookTrustPolicy { cliDefault, trustedOnly, bypass }

/// Normalized, CLI-independent security intent for a launch.
class LaunchSecurityPolicy {
  const LaunchSecurityPolicy({
    this.approval = LaunchApprovalPolicy.never,
    this.sandbox = LaunchSandboxPolicy.fullAccess,
    this.hookTrust = LaunchHookTrustPolicy.bypass,
  });

  /// Explicit full-access policy used by application defaults.
  static const fullAccess = LaunchSecurityPolicy();

  /// Explicitly delegate each security dimension to the CLI.
  static const cliDefault = LaunchSecurityPolicy(
    approval: LaunchApprovalPolicy.cliDefault,
    sandbox: LaunchSandboxPolicy.cliDefault,
    hookTrust: LaunchHookTrustPolicy.cliDefault,
  );

  /// A cautious explicit preset for permission controls that need to show
  /// more than the CLI default/full-access pair.
  static const askReadOnlyTrusted = LaunchSecurityPolicy(
    approval: LaunchApprovalPolicy.ask,
    sandbox: LaunchSandboxPolicy.readOnly,
    hookTrust: LaunchHookTrustPolicy.trustedOnly,
  );

  /// An explicit development preset that still retains trusted hook checks.
  static const autoApproveWorkspaceWriteTrusted = LaunchSecurityPolicy(
    approval: LaunchApprovalPolicy.autoApprove,
    sandbox: LaunchSandboxPolicy.workspaceWrite,
    hookTrust: LaunchHookTrustPolicy.trustedOnly,
  );

  /// ACP client-side ask: show permission cards. Not a PTY sandbox mode.
  static const ask = LaunchSecurityPolicy(
    approval: LaunchApprovalPolicy.ask,
    sandbox: LaunchSandboxPolicy.fullAccess,
    hookTrust: LaunchHookTrustPolicy.cliDefault,
  );

  final LaunchApprovalPolicy approval;
  final LaunchSandboxPolicy sandbox;
  final LaunchHookTrustPolicy hookTrust;

  /// Whether this policy asks the launcher for an explicitly dangerous mode.
  bool get requiresDangerousExecution =>
      approval == LaunchApprovalPolicy.never &&
      sandbox == LaunchSandboxPolicy.fullAccess &&
      hookTrust == LaunchHookTrustPolicy.bypass;

  LaunchSecurityPolicy copyWith({
    LaunchApprovalPolicy? approval,
    LaunchSandboxPolicy? sandbox,
    LaunchHookTrustPolicy? hookTrust,
  }) {
    return LaunchSecurityPolicy(
      approval: approval ?? this.approval,
      sandbox: sandbox ?? this.sandbox,
      hookTrust: hookTrust ?? this.hookTrust,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LaunchSecurityPolicy &&
          approval == other.approval &&
          sandbox == other.sandbox &&
          hookTrust == other.hookTrust;

  @override
  int get hashCode => Object.hash(approval, sandbox, hookTrust);
}

String? acpPermissionToJson(LaunchSecurityPolicy policy) =>
    policy == LaunchSecurityPolicy.ask ? 'ask' : null;

LaunchSecurityPolicy acpPermissionFromJson(Object? value) =>
    value == 'ask' ? LaunchSecurityPolicy.ask : LaunchSecurityPolicy.fullAccess;
```

- [ ] **Step 4: common barrel 增 1 行 export**

在 `client/packages/teampilot-common/lib/teampilot_common.dart` 的 3 行 `export 'src/models/credential_*.dart';` 之后追加：
```dart
export 'src/models/launch_security_policy.dart';
```

- [ ] **Step 5: app 原路径改 re-export facade**

把 `client/lib/models/launch_security_policy.dart` **整文件替换**为（`//` 注释）：
```dart
// Contract lives in package:teampilot_common (Spec 1/1B-4, §17.6⑤).
// Re-export keeps all 10 existing relative imports resolving without changes.
export 'package:teampilot_common/teampilot_common.dart'
    show
        LaunchApprovalPolicy,
        LaunchSandboxPolicy,
        LaunchHookTrustPolicy,
        LaunchSecurityPolicy,
        acpPermissionToJson,
        acpPermissionFromJson;
```

- [ ] **Step 6: 运行测试确认 GREEN + analyze**

```bash
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-common
cd client && flutter analyze --no-fatal-infos --no-fatal-warnings
```
Expected: common 包 `All tests passed!`（原 12 + 新增 4 = 16）；`flutter analyze` 退出 0、无新增 error-severity 诊断。此步同时验证 facade：10 处 `models/launch_security_policy.dart` 引用（含 `cli_launch_security_capability.dart`、`claude_tool.dart` 等）零改动编译通过。若 analyze 报缺符号，检查 facade `show` 是否漏符号（实测这 6 个符号覆盖全部引用）；不要改任何调用点。

- [ ] **Step 7: 提交**

```bash
cd /home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a && \
  git add client/packages/teampilot-common/lib/src/models/launch_security_policy.dart \
          client/packages/teampilot-common/lib/teampilot_common.dart \
          client/packages/teampilot-common/test/launch_security_policy_test.dart \
          client/lib/models/launch_security_policy.dart && \
  git commit -m "feat(common): move LaunchSecurityPolicy model into common (strip foundation)" -- \
          client/packages/teampilot-common/lib/src/models/launch_security_policy.dart \
          client/packages/teampilot-common/lib/teampilot_common.dart \
          client/packages/teampilot-common/test/launch_security_policy_test.dart \
          client/lib/models/launch_security_policy.dart
```
提交前 `git status --short` 应只显示这 4 个文件（若 lockfile 被瞬时改写，`git -C <worktree> restore client/pubspec.lock`）。

---

### Task 2: `mcp_server_spec.dart` foundation 剥离下沉 common + facade

**Files:**
- Create: `client/packages/teampilot-common/lib/src/models/mcp_server_spec.dart`
- Modify: `client/packages/teampilot-common/lib/teampilot_common.dart`
- Create: `client/packages/teampilot-common/test/mcp_server_spec_test.dart`
- Modify: `client/lib/models/mcp_server_spec.dart`（→ facade）

**Interfaces:**
- Consumes: `teampilot_common`；Task 1 的 facade 模式；`package:test`。
- Produces: common barrel 导出 `McpServerSpec` / `StdioMcpServer` / `RemoteMcpServer`（3 符号，覆盖 22 处引用的全部用法）。后续 Task 5 的 `AppAgentFileSystem` 不依赖本 model，但 `mcp_capability` 的数据类经 facade 命中 common，是 §18.8(a) 前置。

- [ ] **Step 1: 写失败测试（common 侧契约单测）**

创建 `client/packages/teampilot-common/test/mcp_server_spec_test.dart`：
```dart
import 'package:teampilot_common/teampilot_common.dart';
import 'package:test/test.dart';

void main() {
  test('StdioMcpServer catalog json round-trips', () {
    const spec = StdioMcpServer(
      name: 'fs',
      command: 'npx',
      args: ['-y', 'server'],
      env: {'TOKEN': 'x'},
      cwd: '/work',
    );
    final json = spec.toCatalogJson();
    expect(json['type'], 'stdio');
    expect(json['command'], 'npx');
    expect(json['args'], ['-y', 'server']);
    final restored = McpServerSpec.fromCatalogJson('fs', json);
    expect(restored, spec);
  });

  test('RemoteMcpServer catalog json round-trips', () {
    const spec = RemoteMcpServer(
      name: 'remote',
      url: 'https://example.com/mcp',
      headers: {'Authorization': 'Bearer x'},
    );
    final json = spec.toCatalogJson();
    expect(json['type'], 'http');
    final restored = McpServerSpec.fromCatalogJson('remote', json);
    expect(restored, spec);
  });

  test('list/map payload equality is order-and-content sensitive', () {
    const a = StdioMcpServer(name: 'n', command: 'c', args: ['x', 'y']);
    const b = StdioMcpServer(name: 'n', command: 'c', args: ['x', 'y']);
    const differentArgs = StdioMcpServer(name: 'n', command: 'c', args: ['y', 'x']);
    expect(a, b);
    expect(a == differentArgs, isFalse,
        reason: 'listEquals is order-sensitive, same as the original model');
  });

  test('fromCatalogJson rejects empty name and missing command/url', () {
    expect(McpServerSpec.fromCatalogJson('  ', {'command': 'c'}), isNull);
    expect(McpServerSpec.fromCatalogJson('n', {}), isNull);
    expect(McpServerSpec.fromCatalogJson('n', {'url': ''}), isNull);
  });
}
```

- [ ] **Step 2: 运行测试确认 RED**

```bash
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-common test/mcp_server_spec_test.dart
```
Expected: 编译失败 —— `McpServerSpec` / `StdioMcpServer` / `RemoteMcpServer` 未从 common barrel 导出。

- [ ] **Step 3: 写 common 侧真身**

创建 `client/packages/teampilot-common/lib/src/models/mcp_server_spec.dart`（逐字内容；相对 app 原文件 `client/lib/models/mcp_server_spec.dart` 仅三处差异：`import 'package:flutter/foundation.dart';` 删去；`_payloadEquals` 里 `listEquals(a.args, b.args)` → `_listEquals(a.args, b.args)`、`mapEquals(a.env, b.env)` → `_mapEquals(a.env, b.env)`、`mapEquals(a.headers, b.headers)` → `_mapEquals(a.headers, b.headers)`；文件末尾新增两个纯 Dart 等价私有函数。

**`hashCode` 忠实保留 app 原写法，不要改、`==`/`hashCode` 契约测试不要加**：app 原文件 `_payloadHash` 用 `Object.hashAll(s.env.entries)` / `Object.hashAll(r.headers.entries)`，而 `MapEntry` 是 identity-based `==`/`hashCode`，与 `_payloadEquals` 里 key-by-key、不计顺序的 `_mapEquals` 存在既有的潜在不自洽（`a == b` 为 true 时 `hashCode` 可能不同）。这是 app 原文件既有的缺陷，本任务是 foundation 剥离 + byte-faithful 搬运（§1 非目标：不改变运行时行为），**不修、不顺手改 hashCode、也不要新增断言 `restored.hashCode == spec.hashCode`**——那会第一次逼出一个既有 bug 且简单 fix（`.map((e) => Object.hash(e.key, e.value))`）对插入顺序不同的同内容 map 仍不自洽。facade 后 22 处引用零改动，运行时 `==`/`hashCode` 行为保持与 app 原文件完全一致。此既有缺陷作为 deferred 项记入 §19）：
```dart
/// Tool-agnostic MCP server definition for per-CLI config writers.
sealed class McpServerSpec {
  const McpServerSpec({required this.name, this.enabled = true});

  final String name;
  final bool enabled;

  /// Parses a catalog snapshot / plugin `mcpServers` entry.
  static McpServerSpec? fromCatalogJson(
    String name,
    Map<String, Object?> spec,
  ) {
    final trimmedName = name.trim();
    if (trimmedName.isEmpty) return null;

    final enabled = spec['enabled'] as bool? ?? true;
    final type = spec['type']?.toString().trim().toLowerCase() ?? '';

    if (_isRemoteType(type) || (type.isEmpty && _hasRemoteUrl(spec))) {
      final url = spec['url']?.toString().trim() ?? '';
      if (url.isEmpty) return null;
      return RemoteMcpServer(
        name: trimmedName,
        enabled: enabled,
        url: url,
        headers: _stringMap(spec['headers']),
        bearerTokenEnvVar: spec['bearer_token_env_var']?.toString().trim(),
      );
    }

    final command = spec['command']?.toString().trim() ?? '';
    if (command.isEmpty) return null;
    return StdioMcpServer(
      name: trimmedName,
      enabled: enabled,
      command: command,
      args: _stringList(spec['args']),
      env: _stringMap(spec['env'] ?? spec['environment']),
      cwd: spec['cwd']?.toString().trim(),
    );
  }

  /// Serializes back to catalog snapshot shape (stdio / http).
  Map<String, Object?> toCatalogJson() => switch (this) {
    StdioMcpServer s => {
      'type': 'stdio',
      'command': s.command,
      if (s.args.isNotEmpty) 'args': s.args,
      if (s.env.isNotEmpty) 'env': s.env,
      if (s.cwd != null && s.cwd!.isNotEmpty) 'cwd': s.cwd,
      if (!s.enabled) 'enabled': false,
    },
    RemoteMcpServer r => {
      'type': 'http',
      'url': r.url,
      if (r.headers.isNotEmpty) 'headers': r.headers,
      if (r.bearerTokenEnvVar != null && r.bearerTokenEnvVar!.isNotEmpty)
        'bearer_token_env_var': r.bearerTokenEnvVar,
      if (!r.enabled) 'enabled': false,
    },
  };

  static bool _isRemoteType(String type) =>
      type == 'http' || type == 'sse' || type == 'streamable-http';

  static bool _hasRemoteUrl(Map<String, Object?> spec) {
    final url = spec['url']?.toString().trim() ?? '';
    return url.isNotEmpty;
  }

  static List<String> _stringList(Object? raw) {
    if (raw is! List) return const [];
    return raw.map((e) => e.toString()).where((e) => e.isNotEmpty).toList();
  }

  static Map<String, String> _stringMap(Object? raw) {
    if (raw is! Map) return const {};
    return {
      for (final entry in raw.entries)
        entry.key.toString(): entry.value.toString(),
    };
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is McpServerSpec &&
          runtimeType == other.runtimeType &&
          name == other.name &&
          enabled == other.enabled &&
          _payloadEquals(other);

  bool _payloadEquals(McpServerSpec other) => switch ((this, other)) {
    (StdioMcpServer a, StdioMcpServer b) =>
      a.command == b.command &&
          _listEquals(a.args, b.args) &&
          _mapEquals(a.env, b.env) &&
          a.cwd == b.cwd,
    (RemoteMcpServer a, RemoteMcpServer b) =>
      a.url == b.url &&
          _mapEquals(a.headers, b.headers) &&
          a.bearerTokenEnvVar == b.bearerTokenEnvVar,
    _ => false,
  };

  @override
  int get hashCode => Object.hash(name, enabled, _payloadHash);

  Object? get _payloadHash => switch (this) {
    StdioMcpServer s => Object.hash(
      s.command,
      Object.hashAll(s.args),
      Object.hashAll(s.env.entries),
      s.cwd,
    ),
    RemoteMcpServer r => Object.hash(
      r.url,
      Object.hashAll(r.headers.entries),
      r.bearerTokenEnvVar,
    ),
  };
}

final class StdioMcpServer extends McpServerSpec {
  const StdioMcpServer({
    required super.name,
    super.enabled = true,
    required this.command,
    this.args = const [],
    this.env = const {},
    this.cwd,
  });

  final String command;
  final List<String> args;
  final Map<String, String> env;
  final String? cwd;
}

final class RemoteMcpServer extends McpServerSpec {
  const RemoteMcpServer({
    required super.name,
    super.enabled = true,
    required this.url,
    this.headers = const {},
    this.bearerTokenEnvVar,
  });

  final String url;
  final Map<String, String> headers;
  final String? bearerTokenEnvVar;
}

/// Pure-Dart equivalent of `package:flutter/foundation.dart` listEquals.
/// Order-sensitive element equality; pairs with `Object.hashAll` in hashCode.
bool _listEquals(List<String> a, List<String> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Pure-Dart equivalent of `package:flutter/foundation.dart` mapEquals.
bool _mapEquals(Map<String, String> a, Map<String, String> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (final entry in a.entries) {
    if (!b.containsKey(entry.key) || b[entry.key] != entry.value) return false;
  }
  return true;
}
```

- [ ] **Step 4: common barrel 增 1 行 export**

在 `client/packages/teampilot-common/lib/teampilot_common.dart` 的 `export 'src/models/launch_security_policy.dart';`（Task 1 追加的那行）之后追加：
```dart
export 'src/models/mcp_server_spec.dart';
```

- [ ] **Step 5: app 原路径改 re-export facade**

把 `client/lib/models/mcp_server_spec.dart` **整文件替换**为：
```dart
// Contract lives in package:teampilot_common (Spec 1/1B-4, §17.6⑤).
// Re-export keeps all 22 existing relative imports resolving without changes.
export 'package:teampilot_common/teampilot_common.dart'
    show McpServerSpec, StdioMcpServer, RemoteMcpServer;
```

- [ ] **Step 6: 运行测试确认 GREEN + analyze**

```bash
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-common
cd client && flutter analyze --no-fatal-infos --no-fatal-warnings
```
Expected: common 包 `All tests passed!`（16 + 新增 4 = 20）；`flutter analyze` 退出 0、无新增 error。此步验证 22 处 `models/mcp_server_spec.dart` 引用（含 8 个 CLI 的 `mcp.dart`、`metadata_mcp_merge.dart`、`mcp_assembler.dart` 等）在 facade 后零改动编译通过，且 `_listEquals`/`_mapEquals` 保持原 `==` 语义（尤其 order-sensitive）。

- [ ] **Step 7: 提交**

```bash
cd /home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a && \
  git add client/packages/teampilot-common/lib/src/models/mcp_server_spec.dart \
          client/packages/teampilot-common/lib/teampilot_common.dart \
          client/packages/teampilot-common/test/mcp_server_spec_test.dart \
          client/lib/models/mcp_server_spec.dart && \
  git commit -m "feat(common): move McpServerSpec model into common (strip foundation)" -- \
          client/packages/teampilot-common/lib/src/models/mcp_server_spec.dart \
          client/packages/teampilot-common/lib/teampilot_common.dart \
          client/packages/teampilot-common/test/mcp_server_spec_test.dart \
          client/lib/models/mcp_server_spec.dart
```

---

### Task 3: `AgentFileSystem` 真实端口签名 + `AgentFileStat` + `RosterActivityCapability` 接口 + stub 同步

**Files:**
- Modify: `client/packages/teampilot-agent-api/lib/src/agent_ports.dart`
- Create: `client/packages/teampilot-agent-api/lib/src/capabilities/roster_activity_capability.dart`
- Modify: `client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart`
- Create: `client/packages/teampilot-agent-api/test/agent_ports_test.dart`
- Modify: `client/packages/teampilot-agent-api/test/agent_context_test.dart`（`_NoopFileSystem` 同步新签名）
- Modify: `client/packages/teampilot-agents/teampilot-agent-claude/test/claude_agent_definition_test.dart`（`_Stub` 同步新签名）
- Modify: `client/test/services/cli/agent_registration_test.dart`（`_Stub` 同步新签名）

**Interfaces:**
- Consumes: `AgentCapability`（api `src/agent_capability.dart`）；`AgentPorts`（api `src/agent_ports.dart`，1B-1 占位 stub）；`client/lib/services/cli/claude/roster_activity_source.dart` 的真实 `Filesystem` 调用（`pathContext.join` / `stat`(`.exists`/`.mtime`) / `readString`）；`FsStat`（app `services/io/filesystem.dart`：`exists`/`mtime` 字段）；3 处既有 `_Stub`/`_NoopFileSystem`（api `agent_context_test.dart`、claude 包 `claude_agent_definition_test.dart`、app `agent_registration_test.dart`）。
- Produces: `AgentFileSystem` 新签名（`joinAll(Iterable<String>)` / `Future<AgentFileStat> stat(String)` / `Future<String?> readString(String)`）；`AgentFileStat { bool exists; DateTime? mtime; }`；`RosterActivityCapability` 接口（`rosterConfigPath` / `readMemberWorking` / `isMemberWorking`）；**3 处 stub 全部同步到新签名**（breaking change 原子化，保证本 Task 结束全 worktree `flutter analyze` 绿）。后续 Task 4（claude 包实现 + 加断言）、Task 5（app adapter + 端到端测试）在已绿基础上只加新代码，不再动 stub。

- [ ] **Step 1: 写失败测试（api 端口契约单测）**

创建 `client/packages/teampilot-agent-api/test/agent_ports_test.dart`：
```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  test('AgentFileStat is a pure-Dart projection of FsStat (exists/mtime)', () {
    final mtime = DateTime.utc(2026, 1, 2, 3, 4);
    final present = AgentFileStat(exists: true, mtime: mtime);
    final missing = const AgentFileStat(exists: false);
    expect(present.exists, isTrue);
    expect(present.mtime, mtime);
    expect(missing.exists, isFalse);
    expect(missing.mtime, isNull);
  });

  test('RosterActivityCapability is an AgentCapability', () {
    expect(_FakeRosterActivity(), isA<AgentCapability>());
  });
}

final class _FakeRosterActivity implements RosterActivityCapability {
  @override
  String rosterConfigPath({
    required String claudeConfigDir,
    required String cliTeamName,
  }) =>
      '$claudeConfigDir/teams/$cliTeamName/config.json';

  @override
  Future<Map<String, bool>> readMemberWorking({
    required String claudeConfigDir,
    required String cliTeamName,
  }) async =>
      const {};

  @override
  bool isMemberWorking({
    required String memberId,
    required Map<String, bool> workingByName,
  }) =>
      workingByName[memberId] == true;
}
```

- [ ] **Step 2: 运行测试确认 RED**

```bash
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agent-api test/agent_ports_test.dart
```
Expected: 编译失败 —— `AgentFileStat` / `RosterActivityCapability` 未从 api barrel 导出。

- [ ] **Step 3: 改写 `AgentFileSystem` 占位签名为真实签名 + 新增 `AgentFileStat`**

把 `client/packages/teampilot-agent-api/lib/src/agent_ports.dart` 里的 `AgentFileSystem` 定义块：
```dart
abstract interface class AgentFileSystem {
  bool exists(String path);
  String read(String path);
  void write(String path, String contents);
  List<String> list(String directory);
}
```
**整块替换**为（签名逐字对应 `roster_activity_source.dart` 的 3 个真实调用；`AgentFileStat` 是 `FsStat.exists`/`FsStat.mtime` 的纯 Dart 投影，不引入 app 类型）：
```dart
/// Host filesystem surface an agent package needs. Signatures mirror the
/// real `Filesystem` calls in claude's roster activity source (Spec 1/1B-4).
abstract interface class AgentFileSystem {
  /// Equivalent of `Filesystem.pathContext.joinAll(parts)`.
  String joinAll(Iterable<String> parts);

  /// Projection of `Filesystem.stat(path)`: existence + modification time.
  Future<AgentFileStat> stat(String path);

  /// Equivalent of `Filesystem.readString(path)`.
  Future<String?> readString(String path);
}

/// Pure-Dart projection of `FsStat` for use inside agent packages.
final class AgentFileStat {
  const AgentFileStat({required this.exists, this.mtime});

  final bool exists;
  final DateTime? mtime;
}
```
`AgentPorts` 的 `fileSystem` 字段、`missing()` 里的 `'fileSystem'` 项、其余 7 组端口接口、`import 'package:teampilot_common/teampilot_common.dart';` **一律不动**（`missing()` 只按字段名计空，字段名未变）。

- [ ] **Step 4: 新增 `RosterActivityCapability` 能力接口**

创建 `client/packages/teampilot-agent-api/lib/src/capabilities/roster_activity_capability.dart`：
```dart
import '../agent_capability.dart';

/// Reads a CLI's native team-roster activity (members[].isActive) from the
/// shared session config. Implemented by an agent package; consumed by the
/// app through the AgentRegistry — the app never imports the impl.
abstract interface class RosterActivityCapability implements AgentCapability {
  String rosterConfigPath({
    required String claudeConfigDir,
    required String cliTeamName,
  });

  /// `true` = working, `false` = idle. Missing member omitted (treat as idle).
  Future<Map<String, bool>> readMemberWorking({
    required String claudeConfigDir,
    required String cliTeamName,
  });

  bool isMemberWorking({
    required String memberId,
    required Map<String, bool> workingByName,
  });
}
```

- [ ] **Step 5: api barrel 增 1 行 export**

在 `client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart` 的 `export 'src/capabilities/team_behavior_capability.dart';`（1B-3 追加的那行）之后追加：
```dart
export 'src/capabilities/roster_activity_capability.dart';
```
（`AgentFileStat` 随 `export 'src/agent_ports.dart';` 已在 barrel 中，无需新增 export。）

- [ ] **Step 6: 同步全部 3 处 `AgentFileSystem` stub（breaking change 原子化）**

`AgentFileSystem` 是 `abstract interface class`，签名变更后任何 `implements AgentFileSystem` 的类若还留旧方法 `@override` 会触发 `invalid_override` **error**（非 info，`--no-fatal-warnings` 不能豁免）。实测全 worktree 有且仅有 3 处这样的 stub（api `agent_context_test.dart` 的 `_NoopFileSystem`、claude 包 `claude_agent_definition_test.dart` 的 `_Stub`、app `agent_registration_test.dart` 的 `_Stub`），必须在本 Task 一次性同步，否则本 Task 结束 `flutter analyze` 不绿。三处各自的旧 4 方法块相同：
```dart
  @override
  bool exists(String path) => false;
  @override
  String read(String path) => '';
  @override
  void write(String path, String contents) {}
  @override
  List<String> list(String directory) => const [];
```

**(6a)** `client/packages/teampilot-agent-api/test/agent_context_test.dart` 的 `_NoopFileSystem` 类——把上述旧 4 方法块整块替换为：
```dart
  @override
  String joinAll(Iterable<String> parts) => parts.join('/');
  @override
  Future<AgentFileStat> stat(String path) async =>
      const AgentFileStat(exists: false);
  @override
  Future<String?> readString(String path) async => null;
```
其余 7 个 `_Noop*` stub、`fullPorts()`、`main()` 里 4 个 test **一律不动**（`missing()` 测试只断言字段名列表，不受方法签名影响）。

**(6b)** `client/packages/teampilot-agents/teampilot-agent-claude/test/claude_agent_definition_test.dart` 的 `_Stub` 类——把上述旧 4 方法块整块替换为同样的新 3 方法块（与 6a 逐字相同）。`_Stub` 的其它 7 组端口方法、测试体、`AgentContext(ports: AgentPorts(...))` 构造 **一律不动**；本 Task 不在此文件加任何断言（Task 4 才加）。

**(6c)** `client/test/services/cli/agent_registration_test.dart` 的 `_Stub` 类——把上述旧 4 方法块整块替换为**带可控 roster 数据**的新 3 方法块（供 Task 5 端到端 test 消费；本 Task 不加 test，故这 3 个方法此时尚无调用方，但类型自洽、analyze 绿）：
```dart
  @override
  String joinAll(Iterable<String> parts) => parts.join('/');
  @override
  Future<AgentFileStat> stat(String path) async => AgentFileStat(
    exists: path.endsWith('config.json'),
    mtime: DateTime.utc(2026),
  );
  @override
  Future<String?> readString(String path) async =>
      '{"members":[{"name":"alice","isActive":true},{"name":"bob"}]}';
```
`_Stub` 的其它方法、`_allPorts`、现有 4 个 test **一律不动**。

- [ ] **Step 7: 运行测试确认 GREEN + analyze（全 worktree 绿）**

```bash
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agent-api
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agent-claude
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart test/services/cli/agent_registration_test.dart
cd client && flutter analyze --no-fatal-infos --no-fatal-warnings
```
Expected: api 包 `All tests passed!`（原 18 + 新增 2 = 20）；claude 包 2/2 通过；app `agent_registration_test.dart` 4/4 通过；`flutter analyze` 退出 0、**零 `invalid_override` error**。此步验证 `AgentContext`/`AgentPorts`/`fullPorts()` 在签名变更后仍自洽（`missing()` 不变、`fullPorts().missing()` 仍为空），且 3 处 stub 全部同步——**本 Task 结束全 worktree 编译绿**，Task 4/5 可安全增量。

- [ ] **Step 8: 提交**

```bash
cd /home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a && \
  git add client/packages/teampilot-agent-api/lib/src/agent_ports.dart \
          client/packages/teampilot-agent-api/lib/src/capabilities/roster_activity_capability.dart \
          client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart \
          client/packages/teampilot-agent-api/test/agent_ports_test.dart \
          client/packages/teampilot-agent-api/test/agent_context_test.dart \
          client/packages/teampilot-agents/teampilot-agent-claude/test/claude_agent_definition_test.dart \
          client/test/services/cli/agent_registration_test.dart && \
  git commit -m "feat(api): grow real AgentFileSystem port signature from claude roster calls" -- \
          client/packages/teampilot-agent-api/lib/src/agent_ports.dart \
          client/packages/teampilot-agent-api/lib/src/capabilities/roster_activity_capability.dart \
          client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart \
          client/packages/teampilot-agent-api/test/agent_ports_test.dart \
          client/packages/teampilot-agent-api/test/agent_context_test.dart \
          client/packages/teampilot-agents/teampilot-agent-claude/test/claude_agent_definition_test.dart \
          client/test/services/cli/agent_registration_test.dart
```

---

### Task 4: claude 包 `ClaudeRosterActivityCapability` 端口消费者 + definition 注册

**Files:**
- Create: `client/packages/teampilot-agents/teampilot-agent-claude/lib/src/roster_activity_capability.dart`
- Modify: `client/packages/teampilot-agents/teampilot-agent-claude/lib/teampilot_agent_claude.dart`
- Modify: `client/packages/teampilot-agents/teampilot-agent-claude/lib/src/claude_agent_definition.dart`
- Create: `client/packages/teampilot-agents/teampilot-agent-claude/test/roster_activity_capability_test.dart`
- Modify: `client/packages/teampilot-agents/teampilot-agent-claude/test/claude_agent_definition_test.dart`（+1 断言；`_Stub` 已在 Task 3 同步新签名）

**Interfaces:**
- Consumes: Task 3 的 `AgentFileSystem` / `AgentFileStat` / `RosterActivityCapability`；`AgentContext.ports.fileSystem`（`AgentContext._validate` 经 `missing()` 保证 8 组端口非 null，`fileSystem!` 安全）；`client/lib/services/cli/claude/roster_activity_source.dart` 逻辑（逐字移植，`safePathSegment` 3 行纯 Dart 内联）。
- Produces: claude 包 `ClaudeRosterActivityCapability implements RosterActivityCapability`；`ClaudeAgentDefinition.capabilities` 含该能力。后续 Task 5 端到端查询 `registry.capability<RosterActivityCapability>(claude)` 依赖本注册。

- [ ] **Step 1: 写失败测试（claude 包端口消费者单测）**

创建 `client/packages/teampilot-agents/teampilot-agent-claude/test/roster_activity_capability_test.dart`：
```dart
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_claude/teampilot_agent_claude.dart';

void main() {
  test('readMemberWorking parses members[].isActive via the injected port',
      () async {
    final fs = _FakeAgentFileSystem()
      ..files['/cfg/teams/my-team/config.json'] = jsonEncode({
        'members': [
          {'name': 'alice', 'isActive': true},
          {'name': 'bob', 'isActive': false},
          {'name': 'carol'},
        ],
      });
    final cap = ClaudeRosterActivityCapability(fs: fs);

    final working = await cap.readMemberWorking(
      claudeConfigDir: '/cfg',
      cliTeamName: 'my-team',
    );
    expect(working, {'alice': true, 'bob': false, 'carol': false});
    expect(
      cap.isMemberWorking(memberId: 'alice', workingByName: working),
      isTrue,
    );
    expect(
      cap.isMemberWorking(memberId: 'bob', workingByName: working),
      isFalse,
    );
    expect(
      cap.isMemberWorking(memberId: 'ghost', workingByName: working),
      isFalse,
    );
  });

  test('readMemberWorking returns empty map when the file is missing',
      () async {
    final cap = ClaudeRosterActivityCapability(fs: _FakeAgentFileSystem());
    expect(
      await cap.readMemberWorking(
        claudeConfigDir: '/cfg',
        cliTeamName: 'none',
      ),
      isEmpty,
    );
  });

  test('rosterConfigPath uses joinAll and a safe team segment', () {
    final cap = ClaudeRosterActivityCapability(fs: _FakeAgentFileSystem());
    expect(
      cap.rosterConfigPath(claudeConfigDir: '/cfg', cliTeamName: 'My Team!'),
      '/cfg/teams/my-team-/config.json',
    );
  });
}

final class _FakeAgentFileSystem implements AgentFileSystem {
  final Map<String, String> files = {};

  @override
  String joinAll(Iterable<String> parts) => parts.join('/');

  @override
  Future<AgentFileStat> stat(String path) async => AgentFileStat(
    exists: files.containsKey(path),
    mtime: files.containsKey(path) ? DateTime.utc(2026) : null,
  );

  @override
  Future<String?> readString(String path) async => files[path];
}
```
（`joinAll` 用 `/` 拼接、`safePathSegment` 把 `'My Team!'` → `'my-team-'`，故期望路径 `'/cfg/teams/my-team-/config.json'`。）

- [ ] **Step 2: 运行测试确认 RED**

```bash
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agent-claude test/roster_activity_capability_test.dart
```
Expected: 编译失败 —— `ClaudeRosterActivityCapability` 未从 claude 包 barrel 导出（且此时 `claude_agent_definition_test.dart` 的旧 `_Stub` 也会因 `AgentFileSystem` 签名变更报编译错，二者同属本 Task 修复范围）。

- [ ] **Step 3: 写 claude 包端口消费者实现**

创建 `client/packages/teampilot-agents/teampilot-agent-claude/lib/src/roster_activity_capability.dart`（逻辑逐字移植 `client/lib/services/cli/claude/roster_activity_source.dart`；三处差异：`final Filesystem fs` → `final AgentFileSystem fs`；`fs.pathContext.join(claudeConfigDir, 'teams', safe, 'config.json')` → `fs.joinAll([claudeConfigDir, 'teams', safe, 'config.json'])`；`ClaudeTeamRosterService.safeClaudePathSegment(cliTeamName)` → 内联 3 行纯 Dart 函数 `_safePathSegment`（`TeamMemberNaming.safePathSegment` 的等价实现，避免 import app 类型）；`fs.stat(path)` 返回 `AgentFileStat`（`.exists`/`.mtime` 字段名不变）、`fs.readString(path)` 签名不变）：
```dart
import 'dart:convert';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Reads Claude team roster `members[].isActive` from shared session config,
/// through the host-side [AgentFileSystem] port — no app import.
final class ClaudeRosterActivityCapability
    implements RosterActivityCapability {
  ClaudeRosterActivityCapability({required this.fs});

  final AgentFileSystem fs;

  String? _cachePath;
  DateTime? _cacheMtime;
  Map<String, bool>? _cacheWorking;

  @override
  String rosterConfigPath({
    required String claudeConfigDir,
    required String cliTeamName,
  }) {
    final safe = _safePathSegment(cliTeamName);
    return fs.joinAll([claudeConfigDir, 'teams', safe, 'config.json']);
  }

  @override
  Future<Map<String, bool>> readMemberWorking({
    required String claudeConfigDir,
    required String cliTeamName,
  }) async {
    final path = rosterConfigPath(
      claudeConfigDir: claudeConfigDir,
      cliTeamName: cliTeamName,
    );
    final stat = await fs.stat(path);
    if (!stat.exists) {
      _clearCache();
      return const {};
    }

    final mtime = stat.mtime;
    if (_cachePath == path &&
        mtime != null &&
        mtime == _cacheMtime &&
        _cacheWorking != null) {
      return _cacheWorking!;
    }

    final raw = await fs.readString(path);
    if (raw == null || raw.trim().isEmpty) {
      _clearCache();
      return const {};
    }

    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      _clearCache();
      return const {};
    }

    final members = decoded['members'];
    if (members is! List) {
      _clearCache();
      return const {};
    }

    final out = <String, bool>{};
    for (final entry in members) {
      if (entry is! Map) continue;
      final name = entry['name']?.toString().trim() ?? '';
      if (name.isEmpty) continue;
      // Claude sets isActive=true on turn start and false on Stop; omitted = idle.
      final isActive = entry['isActive'];
      out[name] = isActive == true;
    }
    _cachePath = path;
    _cacheMtime = mtime;
    _cacheWorking = out;
    return out;
  }

  @override
  bool isMemberWorking({
    required String memberId,
    required Map<String, bool> workingByName,
  }) {
    if (!workingByName.containsKey(memberId)) {
      return false;
    }
    return workingByName[memberId] == true;
  }

  void _clearCache() {
    _cachePath = null;
    _cacheMtime = null;
    _cacheWorking = null;
  }
}

/// Pure-Dart equivalent of `TeamMemberNaming.safePathSegment`.
String _safePathSegment(String value) {
  final safe = value.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '-').toLowerCase();
  return safe.isEmpty ? 'default' : safe;
}
```

- [ ] **Step 4: claude barrel 增 1 行 export**

在 `client/packages/teampilot-agents/teampilot-agent-claude/lib/teampilot_agent_claude.dart` 末尾追加：
```dart
export 'src/roster_activity_capability.dart';
```

- [ ] **Step 5: `ClaudeAgentDefinition.capabilities` 注册该能力**

在 `client/packages/teampilot-agents/teampilot-agent-claude/lib/src/claude_agent_definition.dart` 顶部 import 区追加一行：
```dart
import 'roster_activity_capability.dart';
```
把 `capabilities` getter：
```dart
  @override
  Iterable<AgentCapability> get capabilities => const [
    ClaudeNativeCommands(),
    CliTransportCapability(supported: {CliTransport.pty, CliTransport.acp}),
  ];
```
**整块替换**为（`context.ports.fileSystem!`：`AgentContext` 构造时 `_validate` 已通过 `missing()` 保证 8 组端口非 null，故 `!` 安全；因此 getter 从 `const` 变为普通 getter，这是注册端口消费者的必要变化）：
```dart
  @override
  Iterable<AgentCapability> get capabilities => [
    const ClaudeNativeCommands(),
    const CliTransportCapability(
      supported: {CliTransport.pty, CliTransport.acp},
    ),
    ClaudeRosterActivityCapability(fs: context.ports.fileSystem!),
  ];
```
`@TeampilotAgent(...)`、`id`、`metadata`、`ui`、`_ClaudeUiFactory`、构造函数 `ClaudeAgentDefinition(this.context)`、`final AgentContext context` **一律不动**——`register_all.g.dart` 的类名/单参构造/注解不变，生成物不变。

- [ ] **Step 6: 给 `claude_agent_definition_test.dart` 加 1 个注册断言**

`claude_agent_definition_test.dart` 的 `_Stub` 已在 **Task 3 Step 6b** 同步到 `AgentFileSystem` 新签名，本 Task **不再改动它的方法**。仅在第一个 test 的 `expect(definition.ui, isA<AgentUiFactory>());` 之前追加 1 个断言（验证端口消费者已注册且可经 `whereType` 取到）：
```dart
    expect(
      definition.capabilities.whereType<RosterActivityCapability>(),
      hasLength(1),
    );
```
`_Stub` 方法、`AgentContext(ports: AgentPorts(...))` 构造、`NativeCommandCapability` 断言、`CliTransportCapability` 断言一律不动。

- [ ] **Step 7: 运行测试确认 GREEN + analyze**

```bash
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agent-claude
cd client && flutter analyze --no-fatal-infos --no-fatal-warnings
```
Expected: claude 包 `All tests passed!`（原 2 + 新增 3 = 5）；`flutter analyze` 退出 0、无新增 error。此步验证 `ClaudeRosterActivityCapability` 零 `package:teampilot/` import、经端口消费宿主服务、`ClaudeAgentDefinition.capabilities` 注册可查。全 worktree 仍绿（Task 3 已同步全部 3 处 stub；Task 5 的 app 端到端测试此时尚未加入，但 `agent_registration_test.dart` 的 `_Stub` 已是新签名、现有 4 个 test 通过）。

- [ ] **Step 8: 提交**

```bash
cd /home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a && \
  git add client/packages/teampilot-agents/teampilot-agent-claude/lib/src/roster_activity_capability.dart \
          client/packages/teampilot-agents/teampilot-agent-claude/lib/teampilot_agent_claude.dart \
          client/packages/teampilot-agents/teampilot-agent-claude/lib/src/claude_agent_definition.dart \
          client/packages/teampilot-agents/teampilot-agent-claude/test/roster_activity_capability_test.dart \
          client/packages/teampilot-agents/teampilot-agent-claude/test/claude_agent_definition_test.dart && \
  git commit -m "feat(claude): implement RosterActivityCapability via AgentFileSystem port" -- \
          client/packages/teampilot-agents/teampilot-agent-claude/lib/src/roster_activity_capability.dart \
          client/packages/teampilot-agents/teampilot-agent-claude/lib/teampilot_agent_claude.dart \
          client/packages/teampilot-agents/teampilot-agent-claude/lib/src/claude_agent_definition.dart \
          client/packages/teampilot-agents/teampilot-agent-claude/test/roster_activity_capability_test.dart \
          client/packages/teampilot-agents/teampilot-agent-claude/test/claude_agent_definition_test.dart
```

---

### Task 5: app 侧 `AppAgentFileSystem` adapter + 端到端端口消费契约测试

**Files:**
- Create: `client/lib/services/cli/registry/agent_ports/app_agent_file_system.dart`
- Create: `client/test/services/cli/app_agent_file_system_test.dart`
- Modify: `client/test/services/cli/agent_registration_test.dart`（+1 端到端端口消费 test；`_Stub` 已在 Task 3 Step 6c 同步且带可控 roster 数据）

**Interfaces:**
- Consumes: Task 3 的 `AgentFileSystem` / `AgentFileStat` / `RosterActivityCapability` 及已同步的 app `_Stub` 可控 roster 数据；Task 4 的 `ClaudeRosterActivityCapability` 注册；app `services/io/filesystem.dart` 的 `Filesystem`（`pathContext.joinAll` / `stat` / `readString`）；`registerAllAgents(registry, AgentContext(ports: _allPorts))`（1B-2 既有测试链路）。
- Produces: app 侧 `AppAgentFileSystem implements AgentFileSystem`（把真实 `Filesystem` 适配成端口，§18.8(c) 第一组端口实现）；端到端断言 `registry.capability<RosterActivityCapability>(claude).readMemberWorking(...)` 经注入端口消费宿主服务。这是 D2 端口倒置机制的完整闭环证据。

- [ ] **Step 1: 写失败测试（app adapter 投影单测）**

创建 `client/test/services/cli/app_agent_file_system_test.dart`：
```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot/services/cli/registry/agent_ports/app_agent_file_system.dart';
import 'package:teampilot/services/io/filesystem.dart';

void main() {
  test('AppAgentFileSystem projects stat into AgentFileStat', () async {
    final adapter = AppAgentFileSystem(_FakeFilesystem()
      ..statResult = const FsStat(
        kind: FsEntityKind.file,
        mtime: null,
      ));
    final stat = await adapter.stat('/x/y.json');
    expect(stat.exists, isTrue);
    expect(stat.mtime, isNull);
  });

  test('AppAgentFileSystem forwards joinAll and readString', () async {
    final fs = _FakeFilesystem()..text = 'hello';
    final adapter = AppAgentFileSystem(fs);
    expect(adapter.joinAll(['/cfg', 'teams', 't']), '/cfg/teams/t');
    expect(await adapter.readString('/x'), 'hello');
  });
}

/// Minimal `Filesystem` stand-in; only the three methods the adapter uses.
/// `pathContext` must be a real `p.Context` (the interface's static type) —
/// a `dynamic` getter is NOT a valid override.
final class _FakeFilesystem implements Filesystem {
  FsStat statResult = const FsStat(kind: FsEntityKind.notFound);
  String? text;

  @override
  p.Context get pathContext => p.posix;

  @override
  Future<FsStat> stat(String path) async => statResult;

  @override
  Future<String?> readString(String path) async => text;

  // Remaining Filesystem members are unused by the adapter; implemented as
  // no-ops/unsupported to satisfy the interface.
  @override
  bool get isRemote => false;
  @override
  Future<void> ensureDir(String path) async {}
  @override
  Future<void> removeRecursive(String path) async {}
  @override
  Future<void> rename(String from, String to) async {}
  @override
  Future<List<int>?> readBytes(String path) async => null;
  @override
  Future<void> writeString(String path, String content) async {}
  @override
  Future<void> writeBytes(String path, List<int> bytes) async {}
  @override
  Future<List<int>?> readBytesRange(String path, int offset, int length) async =>
      null;
  @override
  Future<void> appendBytes(String path, List<int> bytes) async {}
  @override
  Future<void> atomicWrite(String path, String content) async {}
  @override
  Future<List<FsDirEntry>> listDir(String path) async => const [];
  @override
  Future<bool> createSymlink({required String target, required String linkPath}) async =>
      false;
  @override
  Future<String?> readSymlinkTarget(String linkPath) async => null;
  @override
  Future<String?> resolveSymlink(String path) async => null;
  @override
  Future<void> copyTree({required String source, required String destination}) async {}
  @override
  Future<void> copyFile(String source, String destination) async {}
  @override
  Future<List<FsDirEntry>> listDirRecursive(String path) async => const [];
  @override
  Future<String> createTempDir({String? prefix, String? parent}) async => '/tmp';
  @override
  Future<void> appendString(String path, String content) async {}
}
```
`Filesystem.pathContext` 的静态类型是 `package:path` 的 `p.Context`（`client/pubspec.yaml` 已有 `path` 直接依赖），故 `p.Context get pathContext => p.posix;` 是唯一合法 override（`p.posix.joinAll([...])` 输出 `/cfg/teams/t`，已用最小 Dart spike 验证）。`import 'package:path/path.dart' as p;` 属 `dart:`/`package:` 外部依赖，不违反 app→api/common 依赖方向。

- [ ] **Step 2: 运行测试确认 RED**

```bash
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart test/services/cli/app_agent_file_system_test.dart
```
Expected: 编译失败 —— `AppAgentFileSystem` 类型不存在。

- [ ] **Step 3: 写 app 侧端口实现**

创建 `client/lib/services/cli/registry/agent_ports/app_agent_file_system.dart`：
```dart
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../../../io/filesystem.dart';

/// Adapts the real host [Filesystem] into the [AgentFileSystem] port so an
/// AgentContext built by the app can inject a working filesystem into agent
/// packages (Spec 1/1B-4, §18.8(c) first port implementation).
final class AppAgentFileSystem implements AgentFileSystem {
  const AppAgentFileSystem(this._fs);

  final Filesystem _fs;

  @override
  String joinAll(Iterable<String> parts) => _fs.pathContext.joinAll(parts);

  @override
  Future<AgentFileStat> stat(String path) async {
    final result = await _fs.stat(path);
    return AgentFileStat(exists: result.exists, mtime: result.mtime);
  }

  @override
  Future<String?> readString(String path) => _fs.readString(path);
}
```

- [ ] **Step 4: 给 `agent_registration_test.dart` 加端到端端口消费 test**

`agent_registration_test.dart` 的 `_Stub` 已在 **Task 3 Step 6c** 同步到 `AgentFileSystem` 新签名，且 `stat` 对 `.../config.json` 返回 `exists: true`、`readString` 返回含 2 个 member 的 roster JSON（`{"members":[{"name":"alice","isActive":true},{"name":"bob"}]}`）——本 Task **不再改动 `_Stub`**，直接复用这份可控数据。

在 `main()` 内、现有第 4 个 test（`registered claude exposes the api CliTransportCapability`）之后追加一个端到端 test（不改现有 4 个 test、`_allPorts`、`_Stub`；文件顶部已 import `package:teampilot_agent_api/teampilot_agent_api.dart` 与 `package:teampilot_agents_bundle/register_all.g.dart`，`RosterActivityCapability` 可用，无需新增 import）：
```dart
  test('registered claude consumes the host port via RosterActivityCapability',
      () async {
    final registry = AgentRegistry();
    registerAllAgents(registry, AgentContext(ports: _allPorts));

    final roster = registry.capability<RosterActivityCapability>(
      const AgentId('claude'),
    );
    expect(roster, isNotNull);
    final working = await roster!.readMemberWorking(
      claudeConfigDir: '/cfg',
      cliTeamName: 'demo',
    );
    expect(working, {'alice': true, 'bob': false});
  });
```

- [ ] **Step 5: 运行测试确认 GREEN + analyze**

```bash
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart test/services/cli/app_agent_file_system_test.dart
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart test/services/cli/agent_registration_test.dart
cd client && flutter analyze --no-fatal-infos --no-fatal-warnings
```
Expected: adapter 单测 2/2 通过；`agent_registration_test.dart` 5/5 通过（4 既有 + 1 端到端）；`flutter analyze` 退出 0、无新增 error。此步验证 D2 完整闭环：`registerAllAgents` 注入 `AgentPorts(fileSystem: _Stub)` → `ClaudeAgentDefinition` 构造 `ClaudeRosterActivityCapability(fs: context.ports.fileSystem!)` → `registry.capability<RosterActivityCapability>(claude)` → `readMemberWorking` 经端口读取并返回真实解析结果。

- [ ] **Step 6: 提交**

```bash
cd /home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a && \
  git add client/lib/services/cli/registry/agent_ports/app_agent_file_system.dart \
          client/test/services/cli/app_agent_file_system_test.dart \
          client/test/services/cli/agent_registration_test.dart && \
  git commit -m "feat(app): add AppAgentFileSystem port adapter and D2 end-to-end contract test" -- \
          client/lib/services/cli/registry/agent_ports/app_agent_file_system.dart \
          client/test/services/cli/app_agent_file_system_test.dart \
          client/test/services/cli/agent_registration_test.dart
```

---

### Task 6: 门禁增强、验收与 spec §19 记录

**Files:**
- Modify: `client/packages/teampilot-agents/teampilot-agents-bundle/test/agent_boundary_test.dart`
- Modify: `docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md`（追加 §19）

**Interfaces:**
- Consumes: Task 1–5 全部产出；`agent_boundary_test.dart` 顶部的 `dartFilesUnder` / `container` / `commonLib`。
- Produces: 门禁（agent 包不得 import app 的 `AppAgentFileSystem`）；1B-4 完成记录、§9/§18.8 口径修订、后续检查点入口事实源。

- [ ] **Step 1: 门禁增强（1a 硬化既有 common pure-Dart 门禁 + 1b 新增 agent 端口 adapter 门禁）**

**(1a) 硬化既有门禁（controller 裁决）**：`agent_boundary_test.dart` 第一个 test `'teampilot-common is pure Dart (no flutter imports)'` 当前用 `source.contains('package:flutter/')` 做朴素子串匹配，会把 Task 2 下沉到 common 的 `mcp_server_spec.dart` 里 2 行 doc comment（`/// Pure-Dart equivalent of \`package:flutter/foundation.dart\` listEquals.` / `mapEquals.`）误判为 Flutter import——该文件**零真实 import**、纯文档字面量，失败确定性复现（非并发抖动），在 Task 2 提交 `bfa3af9c4` 后即潜伏（前 5 个 Task 只跑各包测试 + 静态 analyze，未跑 bundle 包的 boundary 门禁）。把该 test 里这一行：
```dart
        source.contains('package:flutter/'),
```
**整行替换**为（与同文件其余 4 个门禁 `RegExp(r"""(?:import|export)\s+['"]package:…""")` 一致的精确 import/export 语句匹配）：
```dart
        RegExp(r"""(?:import|export)\s+['"]package:flutter/""")
            .hasMatch(source),
```
这是把过宽的 matcher 精确化到门禁本意（"不许真的 `import`/`export` Flutter"），**不是放松**：`common` 仍零真实 import，未来任何真实 `import 'package:flutter/…'` / `export "…"` 仍被挡；doc comment 里合法引用被替换的 foundation 函数不再误报。不改该 test 其它行、不改任何其它 test/helper、**不改 `mcp_server_spec.dart` 的 doc comment**（那是准确合法的文档，不该迁就门禁）。此硬化是对齐既有门禁约定、修正假阳性，不是全量 suite 失败豁免（全量 suite 本身 EXIT=0），与 §15.8/§16.7/§17.8 噪声规则无关。

**(1b) 追加新门禁 test**：在 `main()` 内追加一个 `test(...)`（现有 test 不变；复用 `dartFilesUnder` / `agentDirs`）：
```dart
  test('agent packages never import the app-side port adapter', () {
    final dirs = agentDirs();
    expect(dirs, isNotEmpty, reason: 'expected at least one agent package');
    for (final dir in dirs) {
      final lib = Directory('../$dir/lib');
      if (!lib.existsSync()) continue;
      for (final file in dartFilesUnder(lib)) {
        final source = file.readAsStringSync();
        expect(
          RegExp(r"""(?:import|export)\s+['"]package:teampilot/.*agent_ports""")
              .hasMatch(source),
          isFalse,
          reason: '${file.path} imports the app-side port adapter; agent '
              'packages must depend only on the api port interface',
        );
      }
    }
  });
```
```bash
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agents-bundle
```
Expected: `All tests passed!`（bundle 包共 9 个 test = `agent_boundary_test.dart` 7〔6 既有 + 1 新增〕+ `agent_manifest_consistency_test.dart` 2）。硬化后 `'teampilot-common is pure Dart'` 通过（`mcp_server_spec.dart` 零真实 import）；新增门禁通过（claude 包只 import api 的 `AgentFileSystem` 接口，不 import app 端口实现）。

- [ ] **Step 2: 内层全量验证**

```bash
cd client && flutter pub get && flutter analyze --no-fatal-infos --no-fatal-warnings
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-common
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agent-api
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agent-claude
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agents-bundle
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart test/services/cli/cli_capability_test.dart test/services/cli/agent_registration_test.dart test/services/cli/app_agent_file_system_test.dart
```
Expected: 全部退出码 0；`flutter analyze` 基线 62 条非致命 info/warning（0 error）不是失败。4 包计数：common **20** / api **20** / claude **5** / bundle **9**；app 三测试：cli_capability **1**、agent_registration **5**、app_agent_file_system **2**。`flutter pub get` 若改写 `client/pubspec.lock`，`git -C <worktree> restore client/pubspec.lock` 还原。

- [ ] **Step 3: 生成物确定性**

```bash
cd client/packages/teampilot-agents/teampilot-agents-bundle && flutter pub get && dart run build_runner build
cd /home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a && \
  git diff --exit-code -- client/packages/teampilot-agents/teampilot-agents-bundle/lib/register_all.g.dart
```
Expected: `git diff --exit-code` 退出 0。`ClaudeAgentDefinition` 类名/单参构造/`@TeampilotAgent` 注解未变（仅 `capabilities` getter 体变化），生成物不变（仍为 `import 'package:teampilot_common/teampilot_common.dart' as common;`、`registry.defaultId = const common.AgentId('claude');`、`registry.register(a0.ClaudeAgentDefinition(context));`）。

- [ ] **Step 4: 全量 suite（按 §15.8/§16.7/§17.8 处理并发抖动）**

```bash
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart > /tmp/1b4-full-suite.log 2>&1; echo EXIT=$?
```
后台运行并等待真实退出码（约 16–22 分钟），不要提前断言结果。按 spec §15.8 / §16.7 / §17.8 的既定规则：全量并发下偶发的 `loading ...` 加载抖动、loopback `Address already in use` 端口竞争、80ms 时序窗口类既有点测试（如 `chat_cubit_rewind_fork_fix_test.dart`）属既有环境噪声——单独运行该文件确认 `All tests passed!` 即视为非回归、如实记录，不修产品代码。**`SDD-1B2-RULING-01`（§17.8）与 `SDD-1B3-DEFERRAL-01`（§18.7）的豁免仅限其具名失败/范围，1B-4 必须重新确认全量 suite、不得沿用**；若出现新的、涉及 1B-4 触及文件（4 个 facade、api `agent_ports.dart`/`roster_activity_capability.dart`、claude 包 3 文件、app adapter、6 个新增/改测试）的真实断言失败，report `BLOCKED` 并附逐字失败输出。全量 suite 收尾若 `flutter pub get`/runner 改写 `client/pubspec.lock`，`git -C <worktree> restore client/pubspec.lock` 还原，保证工作树干净。

- [ ] **Step 5: 追加 spec §19 并提交**

向 `docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md` 追加 `## 19. 1B-4 完成记录（D2 端口倒置打通 + foundation model 下沉）`，写入**具体**结果、无占位符、无「通过/不通过」二选一、无「写明」类指令残留：

1. 日期 `2026-11-10`；Task 1–5 的 5 个实现提交 SHA + 本 §19 提交（第 6 个）。
2. Step 1–3 各验证命令与退出码；4 包计数（common 20 / api 20 / claude 5 / bundle 9）与 app 三测试计数（cli_capability 1、agent_registration 5、app_agent_file_system 2）；生成物确定性结论（`git diff --exit-code` 退出 0、`register_all.g.dart` 内容 unchanged）；全量 suite 结果（退出码、通过/跳过/失败计数、任何抖动及单跑确认，如实记录）。
3. **设计裁决记录**：
   - **D2 端口倒置第一次写实**：连续四次检查点（1A/1B-1/1B-2/1B-3）defer 端口后，本检查点第一次验证「agent 包能力 → api 端口 → app 实现 → 注入 → 契约测试」机制。写明为何之前 defer 的理由里混入了「1B 本来就不该做的生产接线」（§9 8 CLI 保持现状、§1 非目标），以及为何测试链路 `AgentContext(ports:...)` 写实即可、不改运行时行为。
   - **端口签名从真实调用点长出**：`AgentFileSystem` 占位签名（1B-1 同步 `exists/read/write/list(String)`）按 `roster_activity_source.dart` 的 3 个真实调用（`pathContext.join`/`stat`/`readString`）逐字替换成 `joinAll`/`Future<AgentFileStat> stat`/`Future<String?> readString`；`AgentFileStat` 是 `FsStat.exists`/`FsStat.mtime` 的纯 Dart 投影。写明「不自上而下预设其余 7 组签名」（§5.3 / §18.8(b)）。
   - **foundation 剥离下沉第一批**：`launch_security_policy`（删 `@immutable`）、`mcp_server_spec`（纯 Dart `_listEquals`/`_mapEquals` 等价物，零第三方依赖）下沉 common + facade（10/22 引用零改动），§17.6⑤ 首次落地。写明「为何不是全仓批量」的实测数据：119 个 model、83 个可纯 Dart 下沉但多数无关、能力接口引用 12 个、`plugin.dart` 传递闭包带 `crypto`/`equatable` 归后续、7 个纠缠 `CliTool` 随身份策略。
   - **app 侧旧实现保留**：`services/cli/claude/roster_activity_source.dart` 保持原样（生产老链路），claude 包内另有一份 `ClaudeRosterActivityCapability`，两者共享同一 api 契约，由 Spec 10 收敛（§17.6③ 沿用）；`ClaudeAgentDefinition.capabilities` 从 `const [...]` 改为普通 getter 以注入 `context.ports.fileSystem!`（`AgentContext._validate` 保证非 null），生成物不变。
   - **deferred 既有缺陷（非本检查点引入、不在本检查点修）**：`McpServerSpec._payloadHash` 沿用 app 原写法 `Object.hashAll(s.env.entries)` / `Object.hashAll(r.headers.entries)`，`MapEntry` 是 identity-based `==`/`hashCode`，与 `_payloadEquals` 里 key-by-key、不计顺序的 `_mapEquals` 存在潜在不自洽（`==` 为 true 的两个实例 `hashCode` 可能不同）。本检查点是 foundation 剥离 + byte-faithful 搬运（§1 非目标：不改变运行时行为），facade 后 22 引用零改动、`==`/`hashCode` 行为与 app 原文件一致，故不修。真修须让 map 哈希与 `_mapEquals` 一样不计顺序（简单 `.map((e) => Object.hash(e.key,e.value))` 仍 order-sensitive、不自洽），并评估 Set/Map 用法，属独立 scope，留后续检查点处理。此项如实记录、不掩盖。
   - **验收期门禁假阳性修正（Task 6 Step 1a，如实记录）**：bundle 包 `'teampilot-common is pure Dart'` 门禁原用 `source.contains('package:flutter/')` 朴素子串匹配，把 Task 2 下沉的 `mcp_server_spec.dart` 里 2 行 doc comment（提及 `package:flutter/foundation.dart`）误判为 import——该文件零真实 import，失败确定性复现（非并发抖动），且自 Task 2 提交后潜伏（前 5 个 Task 未跑 bundle boundary 门禁）。裁决：把过宽 matcher 精确化为与同文件其余 4 个门禁一致的 `RegExp(r"""(?:import|export)\s+['"]package:flutter/""")`，只匹配真实 import/export 语句、不改合法 doc comment、不放宽（未来真实 Flutter import 仍被挡）。此为门禁精确化/假阳性修正，**不是全量 suite 失败豁免**：全量 suite 本身 EXIT=0 全绿，此失败是内层 bundle 包门禁 test，与 §15.8/§16.7/§17.8 噪声规则及 `SDD-1B2-RULING-01`/`SDD-1B3-DEFERRAL-01` 无关。
4. **§9 / §18.8 口径的正式修订**（裁决编号 `SDD-1B4-SCOPE-01`，日期 2026-11-10，裁决者 controller，用户已授权「按最好的架构和可扩展性来」）：
   - §18.8(d) 把 `CliTool→AgentId` 身份迁移、8 旧 CLI legacy adapter、过渡 facade 清理写进 1B-4，与 §9/§3 D4/D5（这些归 **Spec 10**）冲突；实测 `CliTool` 在 **409 文件**（§9 估计 271）、19 个 `Map<CliTool,…>` 静态表、19 处 `CliTool.values`——这是 Spec 10 级工程，正式归还 Spec 10，1B-4 及后续 1B 检查点不碰。
   - §17.6⑤ 估「7 个带 foundation model」，实测 §5.1 点名的 9 个里 3 个已 1B-1 下沉、2 个本计划下沉、1 个（`plugin.dart`）带传递闭包+第三方依赖归后续、3 个纠缠 `CliTool` 随身份策略；全仓带 foundation 的 model 是 70 个（非 7）。
   - §18.8(b)/(c) 的「8 组端口 TDD + app 侧实现 + `CliBootstrap`/`app_shell` 接线」：本计划写实**第一组**（`AgentFileSystem`）的签名、消费者、app adapter、注入测试；其余 7 组仍须按各自真实调用点 TDD 增量，生产接线（当前 `registerAllAgents` app 生产零调用、`app_shell.dart` 不 import bundle、`CliBootstrap` 不构造 `AgentContext`）归后续检查点，非遗漏。
   - 明确 1B 实际是「检查点序列」，1B-4 不是 1B 收尾；`SDD-1B4-SCOPE-01` 是**计划阶段的架构范围裁定**，不是全量 suite 失败豁免，不授予、也不扩大为任何 suite 失败豁免；Step 4 结果按 §15.8/§16.7/§17.8 如实记录，需 controller 单独裁决时 report `BLOCKED`。
5. **后续检查点精确入口（写实、非占位）**：
   - (a) 其余 7 组端口：逐文件读 claude 真实调用点，先写失败测试再补 `AgentPorts` 方法，按组 TDD 长出真实签名（不自上而下预设）；`plugin.dart` 及传递闭包（`plugin_external_source.dart`/`catalog/catalog_types.dart` + `crypto`/`equatable` 分层决策）单独处理。
   - (b) 纠缠 `CliTool` 的 7 个 model 与 `CliTool→AgentId` 身份策略、271→实测 409 文件、`decode` 去兜底、能力接口 `Agent*` 重命名 → **Spec 10**。
   - (c) app 侧 `CliBootstrap`/`app_shell` 生产接线构造 `AgentContext` 并注入 8 组端口、打通生产 `registerAllAgents`；3 Flutter UI → `AgentUiFactory`；8 旧 CLI legacy adapter 进同一 `AgentRegistry`；过渡 facade 清理、arb 补键、全量测试。
   - (d) 后续检查点启动时按 §16.7/§17.8 在当前主干重新确认全量 suite；`SDD-1B2-RULING-01`/`SDD-1B3-DEFERRAL-01`/`SDD-1B4-SCOPE-01` 的豁免/范围仅限其具名对象、不得沿用。
6. **1B-4 gate status**：交付物全部通过 + 全量 suite 结果如实记录后，结论为「1B-4 交付完成（D2 端口倒置机制第一次写实、foundation model 下沉第一批落地）；后续检查点入口满足，开始时须重新确认全量 suite」。

```bash
cd /home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a && \
  git add docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md \
          client/packages/teampilot-agents/teampilot-agents-bundle/test/agent_boundary_test.dart && \
  git commit -m "docs: record 1B-4 D2 port inverted slice and re-scope remaining 1B" -- \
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

**1. Spec coverage**（对照 §5.1/§5.2/§5.3/§9/§11/§17.6⑤/§18.8）：
- §17.6⑤「带 foundation 纯数据 model 用等价物剥离下沉」→ Task 1/2（2 个 model，`@immutable` 删除 + 纯 Dart `_listEquals`/`_mapEquals`，零第三方依赖）。
- §5.3/§18.8(b)「端口按实际调用点 TDD 长出真实签名、替换占位 stub」→ Task 3（`AgentFileSystem` 从 `roster_activity_source` 3 个真实调用长出签名）+ Task 4（claude 包消费者）。
- §18.8(c)「app 侧端口实现 + 注入」→ Task 5（`AppAgentFileSystem` + `AgentContext(ports:...)` 注入链端到端测试）。生产 `CliBootstrap`/`app_shell` 接线明确归后续（§9 8 CLI 保持现状 / §1 非目标），写入 §19。
- §18.8(a)「model 下沉使能力接口可纯 Dart 化」→ Task 1/2 是第一批，其余分批理由（含实测数字）写入 §19。
- §18.8(d) 的 Spec 10 越界、§9 身份迁移口径 → §19 正式修订（`SDD-1B4-SCOPE-01`）。
- §18.8(e) 全量 suite 重确认 → Task 6 Step 4（不沿用任何前序豁免）。
- 依赖方向 §4.2、api/common 零 app import → Task 6 Step 1 门禁 + 各 Task Step 6/7 的 analyze；claude 包零 `package:teampilot/` import 由门禁与 `flutter analyze` 保证。

**2. Placeholder scan**：无 `TBD`/`TODO`/`implement later`/`fill in`/`Similar to Task`/`写明`/`二选一` 作为留白；每处「写入具体结果」是 §19 的指令（执行者填真实 SHA/退出码/计数），与 1B-2/1B-3 同措辞，非占位符。所有代码步骤含完整逐字代码、命令含预期输出。

**3. Type consistency**：
- `AgentFileSystem`（Task 3 定义：`joinAll(Iterable<String>)` / `Future<AgentFileStat> stat(String)` / `Future<String?> readString(String)`）→ Task 3 `_NoopFileSystem`、Task 4 `ClaudeRosterActivityCapability` / `_FakeAgentFileSystem` / claude 包 `_Stub`、Task 5 `AppAgentFileSystem` / `_FakeAgentFileSystem`(test) / app `_Stub` 全部同名同签名。
- `AgentFileStat { bool exists; DateTime? mtime; }`（Task 3）→ Task 3 测试、Task 4 实现、Task 5 adapter 投影一致（`FsStat.exists` getter + `FsStat.mtime`）。
- `RosterActivityCapability`（Task 3 定义：`rosterConfigPath` / `readMemberWorking` / `isMemberWorking`）→ Task 4 实现、Task 4 definition 注册、Task 5 端到端查询 `capability<RosterActivityCapability>` 一致。
- `ClaudeRosterActivityCapability(fs: AgentFileSystem)`（Task 4）→ Task 4 definition `ClaudeRosterActivityCapability(fs: context.ports.fileSystem!)`、Task 4 测试 `ClaudeRosterActivityCapability(fs: _FakeAgentFileSystem())` 一致。
- `joinAll` / `_safePathSegment`（`'My Team!'`→`'my-team-'`）→ Task 4 测试期望路径 `'/cfg/teams/my-team-/config.json'` 与实现一致（`joinAll` 用 `/` 拼接，`[cfg, teams, my-team-, config.json]` → `/cfg/teams/my-team-/config.json`）。
- facade `show` 符号：Task 1 六符号（10 引用覆盖）、Task 2 三符号（22 引用覆盖）——均无 `CliCapability` 经 facade 间接可见的隐患。
- `registerAllAgents` / `AgentContext(ports: _allPorts)` / `registry.capability<T>` / `AgentId('claude')`：Task 5 沿用 1B-2 既有签名。
- 计数链：common 12→（Task1 +4）16→（Task2 +4）20；api 18→（Task3 +2）20；claude 2→（Task4 +3）5；bundle 8→（Task6 +1）9；app agent_registration 4→（Task5 +1）5、app_agent_file_system 新增 2、cli_capability 1 不变 → 与 Task 6 Step 2 / §19 计数一致。
- stub 同步面（breaking change 原子化）：`AgentFileSystem` 签名变更会让所有 `implements` 它的类触发 `invalid_override` error，故 **3 处 stub（api `agent_context_test.dart`、claude 包 `claude_agent_definition_test.dart`、app `agent_registration_test.dart`）全部在 Task 3 Step 6 一次性同步**，保证 Task 3 结束全 worktree `flutter analyze` 绿；Task 4（+断言）、Task 5（+端到端 test）只增量、不再动 stub。`AgentPorts.missing()` 按字段名计空，字段名 `fileSystem` 未变，`agent_context_test.dart` 的 4 个 test 无需改断言。app `_Stub` 的 roster 数据在 Task 3 Step 6c 预备、Task 5 Step 4 直接复用。
