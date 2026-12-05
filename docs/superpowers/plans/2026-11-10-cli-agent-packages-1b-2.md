# Spec 1/1B-2 能力契约打通薄片 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 打通"能力接口在 api 定义 → 具体实现在 agent 包 → 被 `AgentRegistry` 注册并可查询"的第一条端到端链路，同时统一 app/api 两套能力 marker，确立其余 capability 逐个迁移的可复制模板，app 现有行为零变化。

**Architecture:** 选 `NativeCommandCapability` 链作垂直薄片——它的接口与数据类全纯 Dart、claude 实现零 app 依赖，是唯一能在不臆测端口签名的前提下完整写实的能力。用 `typedef CliCapability = AgentCapability` 把 app 侧 `CliToolRegistry` 与 api 侧 `AgentRegistry` 统一到同一套能力类型；把能力接口+数据类搬进 `teampilot-agent-api`（app 原路径改 re-export facade，18 处引用零改动）；在 `teampilot-agent-claude` 包新增真实实现，`ClaudeAgentDefinition.capabilities` 从 1A 的 `_ClaudeMarkerCapability` 桩换成它。app 侧 `ClaudeCliTool` 继续用它自己的 `ClaudeNativeCommands`（旧注册路径），不引入 app→agent 直接依赖。

**Tech Stack:** Dart 3.13 / Flutter、`package:flutter_test`、`dart run tool/run_tests.dart --package <path>`、`git diff --exit-code`。

## Global Constraints

- 执行根：本计划所有命令的 cwd 为 SDD worktree 根 `/home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a`；文中 `cd client` 即 `cd <worktree>/client`，文件路径均为仓库根相对。
- 包名（`pubspec.yaml` 的 `name`）只能用小写字母/数字/下划线；目录名可用连字符（`teampilot-agent-api`→`teampilot_agent_api`、`teampilot-agent-claude`→`teampilot_agent_claude`）。
- `teampilot-common` 运行时零 Flutter、不得 import 任何 `package:flutter/`；`teampilot-agent-api` 只依赖 `flutter/widgets.dart` 的 `Widget`/`BuildContext` 类型 + `teampilot_common`，不得 import `package:teampilot/`。
- agent 包不得出现 `package:teampilot/` 开头的 import，不得 import 其它 agent 包；app 源码不得出现具体 agent 标识（facade/adapter 过渡例外按 Spec 10 收敛）；`teampilot-agents/` 是纯容器。
- **能力接口沿用现有名字**（`*Capability` 后缀、`CliCapability` 别名），不做全局 `Agent*` 重命名——那是 Spec 10 的工作。
- **能力接口进 api 用 re-export facade 过渡**：api 侧定义真身，app 侧 `services/cli/registry/capabilities/<x>_capability.dart` 改成 `export 'package:teampilot_agent_api/teampilot_agent_api.dart' show ...;`，使现有相对 import 零改动；过渡产物由 Spec 10 删除。
- **不引入 app→agent 直接依赖**：`client/pubspec.yaml` 只依赖 `teampilot_common` / `teampilot_agent_api` / `teampilot_agents_bundle`；app 侧任何文件不得 `import`/`export` `package:teampilot_agent_claude/...`。app 侧 `services/cli/claude/capabilities/native_commands.dart` 本计划保持原样、不删除、不改 facade。
- 生成物 `register_all.g.dart` 提交 git；`build_runner` 从 `client/packages/teampilot-agents/teampilot-agents-bundle/` 目录内调用，规范命令 `dart run build_runner build`（不带 `--delete-conflicting-outputs`）。
- **绝不直接调用 `flutter test`**；一律 `cd client && dart run tool/run_tests.dart <path/option>`。内层 `flutter analyze --no-fatal-infos --no-fatal-warnings`；单文件用 `dart run tool/run_tests.dart <path>`。
- 每个 Task 结束都要 `git commit`；提交只含本 Task 文件、用显式路径，绝不 `git add -A` / `git commit -a`。`client/packages/**` 下的 `pubspec.lock`、`build/` 为既有 housekeeping 产物，不提交、不删除、不修改。
- 本计划范围内**不修改** `app_shell.dart`、`CliBootstrap`、`built_in_cli_tools.dart`、`cli_tool_registry.dart`、`client/pubspec.yaml`、`client/pubspec.lock`；除 `registry/cli_capability.dart`（typedef）与 `registry/capabilities/native_command_capability.dart`（facade）外，不改 `services/cli/registry/` 其它文件；不改 `services/cli/claude/` 下任何现有文件。

## Scope Check（1B 的切分，来自 writing-plans）

Spec §9 的 1B 覆盖面经实测远超单计划容量：claude 目录 50 文件、27 个 capability 挂 `ClaudeCliTool`、63 个 app 内部直接依赖（传递闭包 1888 文件 / 744 含 Flutter）、`registry/capabilities/` 35 文件反向引用 62 个 app 文件、3 个 Flutter UI 文件依赖 l10n/shared_ui。且 spec §5.3 明确"逐文件把 63 个 app 内部依赖映射到 common/api/端口是实现阶段的工作项，由 `flutter analyze` 与契约测试兜底"——**端口方法签名是开放设计，不在计划阶段臆测**（1B-1 裁决已确立此原则）。故 1B 拆为独立可验证的检查点，各单独成计划：

| 检查点 | 范围 | 计划 |
|--------|------|------|
| 1B-1（已完成） | 契约地基：依赖隔离门禁 + 纯数据 model 下沉 + facade 模式 + bundle 契约测试去硬编码 | `2026-11-10-cli-agent-packages-1b-1.md` |
| **1B-2（本计划）** | **能力契约打通薄片**：双 marker 统一 + 1 个能力接口进 api + 1 个实现进 agent 包 + `ClaudeAgentDefinition` 接真实能力 + 端到端契约测试 | 本文 |
| 1B-3 | 其余纯 Dart capability 按 1B-2 模板批量迁移；端口按实际调用点 TDD 增量扩展（`AgentFileSystem`/`AgentStorage`/`AgentProcessRunner`…）+ app 侧端口实现注入 | 另出 |
| 1B-4 | 3 个 Flutter UI → `AgentUiFactory`；带 Flutter/`CliTool` 纠缠 model 的身份策略处理；`app_shell.dart` 接线、8 个旧 CLI legacy adapter、过渡 facade、arb 补键、全量测试 | 另出 |

**本计划明确不含（spec 项由 1B-3/1B-4 覆盖，非遗漏）**：其余 34 个 capability 接口搬 api、其余 claude 实现文件迁包、任何端口方法签名定稿、8 组端口的 app 侧实现与 `CliBootstrap` 注入、30+ 能力接口 `Agent*` 重命名、3 个 Flutter UI 工厂、`CliTool→AgentId` 身份迁移（Spec 10）、带 `foundation`/`CliTool` 纠缠 model 的下沉、legacy adapter、`app_shell.dart` 接线。

**为何选 `NativeCommandCapability` 作薄片**：实测 `registry/capabilities/cli_session_capability.dart` 等接口自身 import `Filesystem`/`RuntimeLayout`/`WorkPlaneScriptRunner`/`MemberBusIdleEndpoint` 等 app 类型，搬 api 需先定端口契约；`native_command_capability.dart` 是唯一接口+数据类全纯 Dart（仅依赖 `CliCapability` marker）、claude 实现 `ClaudeNativeCommands` 零 app 依赖的能力，可完整写实、验证整条隔离链路、且不触开放设计。

**spec §5.1 前提冲突的正式修订**（1B-1 发现，本计划登记）：§5.1 写"common 零 Flutter、下沉 9 个 model"，但实测 7 个 model import `flutter/foundation.dart`（`@immutable`/`listEquals`/`mapEquals`）、3 个纠缠 `CliTool`（过渡枚举留 app）。终态口径改为：带 foundation 的纯数据 model 在 1B-4 用 `package:meta`/`package:collection` 等价物剥离 Flutter 后下沉，纠缠 `CliTool` 的 model 随身份策略处理；本计划不触碰这些 model。

## File Structure

```
client/lib/services/cli/registry/
  cli_capability.dart                          # 改：typedef CliCapability = AgentCapability（Task 1）
  capabilities/native_command_capability.dart  # 改：→ re-export facade（Task 2）
client/packages/teampilot-agent-api/
  lib/teampilot_agent_api.dart                 # 改：+1 export（Task 2）
  lib/src/capabilities/native_command_capability.dart  # 新增：接口+数据类真身（Task 2）
  test/native_command_capability_test.dart    # 新增：api 侧契约单测（Task 2）
client/packages/teampilot-agents/teampilot-agent-claude/
  lib/teampilot_agent_claude.dart             # 改：+1 export（Task 3）
  lib/src/native_commands.dart                # 新增：ClaudeNativeCommands 真身（Task 3）
  lib/src/claude_agent_definition.dart        # 改：capabilities 接真实能力、删桩（Task 3）
  test/claude_agent_definition_test.dart      # 改：+能力类型断言（Task 3）
client/test/services/cli/
  cli_capability_test.dart                    # 新增：marker 统一契约（Task 1）
  agent_registration_test.dart                # 改：+端到端 capability 查询（Task 4）
client/packages/teampilot-agents/teampilot-agents-bundle/test/
  agent_boundary_test.dart                    # 改：+api 零 app import 门禁（Task 5）
docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md  # 改：追加 §17（Task 5）
```

---

### Task 1: 统一能力 marker（typedef 桥接）

**Files:**
- Create: `client/test/services/cli/cli_capability_test.dart`
- Modify: `client/lib/services/cli/registry/cli_capability.dart`

**Interfaces:**
- Consumes: `package:teampilot_agent_api/teampilot_agent_api.dart` 的 `AgentCapability`（1A 已导出）。
- Produces: `CliCapability` 成为 `AgentCapability` 的 typedef 别名；app 侧全部 `implements CliCapability` 的能力接口/类自动成为 `AgentCapability` 子类型（`CliToolRegistry.capability<T extends CliCapability>` 与 `AgentRegistry.capability<T extends AgentCapability>` 认同一套类型）。

**背景**：`cli_capability.dart` 当前是 `abstract interface class CliCapability {}`（app 侧独立空 marker）。Task 2 把 `NativeCommandCapability` 搬进 api 并改成 `implements AgentCapability` 后，app 侧 `ClaudeNativeCommands`（implements `NativeCommandCapability`）将不再是原 `CliCapability` 子类型，`ClaudeCliTool.capabilities`（返回 `Iterable<CliCapability>`）混入它就会编译失败。把 `CliCapability` typedef 到 `AgentCapability` 是唯一不需 app→api 反向依赖、又让两条注册路径认同一套类型的解法。

- [ ] **Step 1: 写失败测试（红）**

`client/test/services/cli/cli_capability_test.dart`
```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/cli/registry/cli_capability.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  test('a CliCapability is resolvable via an AgentCapability-typed API', () {
    // Mirrors CliToolRegistry.capability<T extends CliCapability> and
    // AgentRegistry.capability<T extends AgentCapability>: the two markers
    // must be the same type or an api-defined capability cannot be looked up
    // through the app registry's generic bound.
    final List<AgentCapability> caps = <CliCapability>[_LegacyCapability()];
    final resolved = _pick<AgentCapability>(caps);
    expect(resolved, isA<_LegacyCapability>());
  });
}

/// Minimal stand-in for a registry lookup whose generic bound is the api
/// marker. Assigning a `List<CliCapability>` to `List<AgentCapability>` only
/// compiles when the two names denote the same type.
T? _pick<T extends AgentCapability>(List<AgentCapability> caps) {
  for (final cap in caps) {
    if (cap is T) return cap;
  }
  return null;
}

final class _LegacyCapability implements CliCapability {}
```

```bash
cd client && dart run tool/run_tests.dart test/services/cli/cli_capability_test.dart
```
Expected: FAIL（编译错误）—— 当前 `CliCapability` 是 app 侧独立空类、与 `AgentCapability` 无关，`List<CliCapability>` 不能赋给 `List<AgentCapability>`（`'List<CliCapability>'` 不能赋给 `'List<AgentCapability>'`）。这个编译期失败正是要证明的"两套 marker 分裂"；改成 typedef 后同名同类型、自然编译通过。

- [ ] **Step 2: 实现 typedef**

`client/lib/services/cli/registry/cli_capability.dart` 全文替换为：
```dart
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Transitional alias (Spec 1/1B): the app-side capability marker and the
/// agent-api capability marker must be the same type, so a capability
/// interface moved into `teampilot-agent-api` still satisfies
/// `CliToolDefinition.capabilities` (`Iterable<CliCapability>`) during the
/// migration. Spec 10 removes this alias with the global `Agent*` rename.
typedef CliCapability = AgentCapability;
```

- [ ] **Step 3: 跑测试（绿）与分析**

```bash
cd client && dart run tool/run_tests.dart test/services/cli/cli_capability_test.dart
cd client && flutter analyze --no-fatal-infos --no-fatal-warnings
```
Expected: 测试 `All tests passed!`；`flutter analyze` 退出 0（基线非致命 info/warning 不计失败）。`flutter analyze` 是对 `typedef` 兼容性的实证兜底——它验证 app 侧全部 `implements CliCapability` / `<T extends CliCapability>` / `capabilitiesOf<T>` / `withCapability<T>` 用法在别名化后仍编译通过。

> 机制已由 controller 的最小 spike 预先证实：Dart 3 下 `typedef X = SomeAbstractInterfaceClass` 的跨库 `implements X`、`<T extends X>` 泛型约束、`X is SomeAbstractInterfaceClass` 运行时期望均成立（`dart analyze` 无 error、`dart run` 输出全 true）。若本 Task 的 `flutter analyze` 仍报 `CliCapability` 相关 error（app 侧 40+ 处用法的组合形态与 spike 不同），**不要改点调用方、不要改测试来绕过**，report `BLOCKED` 并附完整错误，由 controller 重新裁决 marker 统一方案。

- [ ] **Step 4: Commit**

```bash
cd /home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a && \
  git add client/lib/services/cli/registry/cli_capability.dart \
          client/test/services/cli/cli_capability_test.dart && \
  git commit -m "refactor(agents): alias CliCapability to api AgentCapability for 1B" -- \
    client/lib/services/cli/registry/cli_capability.dart \
    client/test/services/cli/cli_capability_test.dart
```

---

### Task 2: NativeCommand 能力接口 + 数据类搬进 api（app 侧 facade）

**Files:**
- Create: `client/packages/teampilot-agent-api/lib/src/capabilities/native_command_capability.dart`
- Create: `client/packages/teampilot-agent-api/test/native_command_capability_test.dart`
- Modify: `client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart`（+1 export）
- Modify: `client/lib/services/cli/registry/capabilities/native_command_capability.dart` → facade

**Interfaces:**
- Consumes: Task 1 的 `CliCapability` typedef（`AgentCapability`）。
- Produces: `package:teampilot_agent_api/teampilot_agent_api.dart` 导出 `NativeCommand`、`NativeCommandDescription`、`NativeCommandAvailability`、`NativeCommandCapability`（后者 `implements AgentCapability`）；app 侧 `registry/capabilities/native_command_capability.dart` 成 re-export facade，18 处相对 import 零改动、类型身份不变。

- [ ] **Step 1: 写失败测试（红，api 包）**

`client/packages/teampilot-agent-api/test/native_command_capability_test.dart`
```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  test('NativeCommand insertText and acceptsArgument', () {
    const withArg = NativeCommand(
      name: 'goal',
      description: NativeCommandDescription.goal,
      argumentHint: '<objective>',
    );
    const withoutArg = NativeCommand(
      name: 'help',
      description: NativeCommandDescription.help,
    );
    expect(withArg.acceptsArgument, isTrue);
    expect(withArg.insertText, '/goal ');
    expect(withoutArg.acceptsArgument, isFalse);
    expect(withoutArg.insertText, '/help');
  });

  test('NativeCommandDescription exposes stable search terms', () {
    expect(
      NativeCommandDescription.goal.searchTerms,
      'durable objective long-running work',
    );
  });

  test('NativeCommandCapability is an AgentCapability', () {
    expect(_Impl(), isA<AgentCapability>());
  });
}

final class _Impl implements NativeCommandCapability {
  @override
  List<NativeCommand> get commands => const [];
}
```

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-api test/native_command_capability_test.dart
```
Expected: FAIL（编译错误：`NativeCommand` / `NativeCommandDescription` / `NativeCommandCapability` 尚未从 api barrel 导出）。

- [ ] **Step 2: api 侧定义真身**

`client/packages/teampilot-agent-api/lib/src/capabilities/native_command_capability.dart`
```dart
import '../agent_capability.dart';

enum NativeCommandDescription {
  goal('durable objective long-running work'),
  compact('compact active conversation context'),
  plan('planning workflow session task'),
  help('commands available CLI session');

  const NativeCommandDescription(this.searchTerms);

  /// Stable, locale-independent terms mirroring the localized description.
  ///
  /// Compose filtering stays outside Flutter l10n so the pure catalog remains
  /// usable in service tests and non-widget callers.
  final String searchTerms;
}

enum NativeCommandAvailability { stable, experimental }

final class NativeCommand {
  const NativeCommand({
    required this.name,
    required this.description,
    this.argumentHint,
    this.availability = NativeCommandAvailability.stable,
  });

  final String name;
  final NativeCommandDescription description;
  final String? argumentHint;
  final NativeCommandAvailability availability;

  bool get acceptsArgument => argumentHint != null;

  String get insertText => acceptsArgument ? '/$name ' : '/$name';
}

/// A CLI's native slash-command catalog. Lives in the agent api so an agent
/// package can expose it with no dependency on the app.
abstract interface class NativeCommandCapability implements AgentCapability {
  List<NativeCommand> get commands;
}
```

将 `client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart` 改为（在现有 `export 'src/annotation.dart';` 之后追加一行）：
```dart
export 'package:flutter/widgets.dart' show BuildContext, Widget;

export 'src/agent_capability.dart';
export 'src/agent_context.dart';
export 'src/agent_definition.dart';
export 'src/agent_metadata.dart';
export 'src/agent_ports.dart';
export 'src/agent_registry.dart';
export 'src/agent_ui_factory.dart';
export 'src/annotation.dart';
export 'src/capabilities/native_command_capability.dart';
```

- [ ] **Step 3: app 侧原路径改 re-export facade**

`client/lib/services/cli/registry/capabilities/native_command_capability.dart` 全文替换为：
```dart
/// Transitional facade (Spec 1/1B): the capability contract now lives in
/// `teampilot-agent-api`. The 18 existing relative imports keep resolving.
/// Spec 10 removes this facade when it rewrites app import sites.
export 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show NativeCommand, NativeCommandAvailability, NativeCommandCapability,
        NativeCommandDescription;
```

- [ ] **Step 4: 跑测试与分析（绿）**

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-api
cd client && flutter analyze --no-fatal-infos --no-fatal-warnings
```
Expected: api 包 `All tests passed!`（原 9 + 新增 3）；`flutter analyze` 退出 0——验证 18 处 `native_command_capability.dart` 相对 import（含 7 个其它 CLI 的 `capabilities/native_commands.dart`、compose/widgets 引用）在 facade 化后全部零改动编译通过。若 analyze 报 `show` 符号不全（例如某引用用到未列出的符号），把缺失符号补进 facade 的 `show` 列表并在报告里说明。

- [ ] **Step 5: Commit**

```bash
cd /home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a && \
  git add client/packages/teampilot-agent-api/lib/src/capabilities/native_command_capability.dart \
          client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart \
          client/packages/teampilot-agent-api/test/native_command_capability_test.dart \
          client/lib/services/cli/registry/capabilities/native_command_capability.dart && \
  git commit -m "feat(agents): move NativeCommandCapability contract into agent api with app facade" -- \
    client/packages/teampilot-agent-api/lib/src/capabilities/native_command_capability.dart \
    client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart \
    client/packages/teampilot-agent-api/test/native_command_capability_test.dart \
    client/lib/services/cli/registry/capabilities/native_command_capability.dart
```

---

### Task 3: ClaudeNativeCommands 实现进 claude 包 + definition 接真实能力

**Files:**
- Create: `client/packages/teampilot-agents/teampilot-agent-claude/lib/src/native_commands.dart`
- Modify: `client/packages/teampilot-agents/teampilot-agent-claude/lib/teampilot_agent_claude.dart`（+1 export）
- Modify: `client/packages/teampilot-agents/teampilot-agent-claude/lib/src/claude_agent_definition.dart`
- Modify: `client/packages/teampilot-agents/teampilot-agent-claude/test/claude_agent_definition_test.dart`
- Create: `client/packages/teampilot-agents/teampilot-agent-claude/test/native_commands_test.dart`

**Interfaces:**
- Consumes: Task 2 的 api `NativeCommandCapability` / `NativeCommand` / `NativeCommandDescription`。
- Produces: `package:teampilot_agent_claude/teampilot_agent_claude.dart` 导出 `ClaudeNativeCommands`；`ClaudeAgentDefinition.capabilities` 返回含真实 `NativeCommandCapability` 的列表（不再有 `_ClaudeMarkerCapability` 桩）。

**关键约束**：app 侧 `services/cli/claude/capabilities/native_commands.dart`（`ClaudeCliTool` 用的旧实现）**保持原样、不删除、不改 facade**——`client/pubspec.yaml` 不直接依赖 `teampilot_agent_claude`，app 文件若 export 它会破坏依赖方向。过渡期两条注册路径各用各自的 `ClaudeNativeCommands` 实例，二者 implements 同一个 api 接口 `NativeCommandCapability`，类型身份一致。

- [ ] **Step 1: 写失败测试（红，claude 包）**

`client/packages/teampilot-agents/teampilot-agent-claude/test/native_commands_test.dart`
```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_claude/teampilot_agent_claude.dart';

void main() {
  test('ClaudeNativeCommands exposes the four native slash commands', () {
    const cap = ClaudeNativeCommands();
    expect(cap, isA<NativeCommandCapability>());
    expect(cap.commands.map((c) => c.name).toList(), [
      'goal',
      'compact',
      'plan',
      'help',
    ]);
    expect(cap.commands.first.insertText, '/goal ');
    expect(cap.commands.last.insertText, '/help');
  });
}
```

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agent-claude test/native_commands_test.dart
```
Expected: FAIL（编译错误：`ClaudeNativeCommands` 尚未从 claude barrel 导出）。

- [ ] **Step 2: claude 包内定义真实实现**

`client/packages/teampilot-agents/teampilot-agent-claude/lib/src/native_commands.dart`
```dart
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Claude Code's native slash commands, exposed through the agent api
/// contract so the app never needs an agent-specific widget/branch.
final class ClaudeNativeCommands implements NativeCommandCapability {
  const ClaudeNativeCommands();

  @override
  List<NativeCommand> get commands => const [
    NativeCommand(
      name: 'goal',
      description: NativeCommandDescription.goal,
      argumentHint: '<objective>',
    ),
    NativeCommand(
      name: 'compact',
      description: NativeCommandDescription.compact,
      argumentHint: '[instructions]',
    ),
    NativeCommand(name: 'plan', description: NativeCommandDescription.plan),
    NativeCommand(name: 'help', description: NativeCommandDescription.help),
  ];
}
```

将 `client/packages/teampilot-agents/teampilot-agent-claude/lib/teampilot_agent_claude.dart` 改为：
```dart
export 'src/claude_agent_definition.dart';
export 'src/native_commands.dart';
```

- [ ] **Step 3: definition 接真实能力、删桩**

将 `client/packages/teampilot-agents/teampilot-agent-claude/lib/src/claude_agent_definition.dart` 全文替换为：
```dart
import 'package:flutter/widgets.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

import 'native_commands.dart';

@TeampilotAgent(
  id: 'claude',
  displayName: 'Claude Code',
  icon: 'packages/teampilot_agent_claude/assets/claude.svg',
)
final class ClaudeAgentDefinition implements AgentDefinition {
  ClaudeAgentDefinition(this.context);

  final AgentContext context;

  @override
  AgentId get id => const AgentId('claude');

  @override
  Iterable<AgentCapability> get capabilities => const [
    ClaudeNativeCommands(),
  ];

  @override
  AgentMetadata get metadata => const AgentMetadata(
    displayName: 'Claude Code',
    icon: 'packages/teampilot_agent_claude/assets/claude.svg',
    hookSupport: {},
    providerPersistenceStrategy: 'default',
    usageCategory: 'cli',
    transport: {'pty', 'acp'},
  );

  @override
  AgentUiFactory get ui => const _ClaudeUiFactory();
}

final class _ClaudeUiFactory implements AgentUiFactory {
  const _ClaudeUiFactory();

  @override
  Widget buildProviderFormSection(BuildContext context) =>
      const SizedBox.shrink();

  @override
  Future<bool> showLoginDialog(
    BuildContext context, {
    required String executable,
  }) async =>
      false;
}
```

> 注：仅 `capabilities` 换成 `const [ClaudeNativeCommands()]`、新增 `import 'native_commands.dart';`、删除 `_ClaudeMarkerCapability` 类；其余（注解、`id`、`metadata`、`_ClaudeUiFactory`）逐字不变。生成物 `register_all.g.dart` 只引用 `ClaudeAgentDefinition(context)` 与类名/构造签名，均未变，故生成物内容不变。

- [ ] **Step 4: 增强既有 definition 测试**

将 `client/packages/teampilot-agents/teampilot-agent-claude/test/claude_agent_definition_test.dart` 中 `expect(definition.capabilities, isNotEmpty);` 一行替换为（保留文件其余全部内容，含 `_Stub`）：
```dart
    expect(definition.capabilities, isNotEmpty);
    expect(
      definition.capabilities.whereType<NativeCommandCapability>().single
          .commands.map((c) => c.name).toList(),
      ['goal', 'compact', 'plan', 'help'],
    );
```
（`NativeCommandCapability` 已由该文件顶部 `import 'package:teampilot_agent_api/teampilot_agent_api.dart';` 提供，无需新增 import。）

- [ ] **Step 5: 跑测试（绿）**

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agent-claude
```
Expected: `All tests passed!`（原 1 + 新增 1 = 2，且既有 definition 测试含新断言仍通过）。

- [ ] **Step 6: Commit**

```bash
cd /home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a && \
  git add client/packages/teampilot-agents/teampilot-agent-claude/lib/src/native_commands.dart \
          client/packages/teampilot-agents/teampilot-agent-claude/lib/teampilot_agent_claude.dart \
          client/packages/teampilot-agents/teampilot-agent-claude/lib/src/claude_agent_definition.dart \
          client/packages/teampilot-agents/teampilot-agent-claude/test/native_commands_test.dart \
          client/packages/teampilot-agents/teampilot-agent-claude/test/claude_agent_definition_test.dart && \
  git commit -m "feat(agents): register the real ClaudeNativeCommands capability in claude package" -- \
    client/packages/teampilot-agents/teampilot-agent-claude/lib/src/native_commands.dart \
    client/packages/teampilot-agents/teampilot-agent-claude/lib/teampilot_agent_claude.dart \
    client/packages/teampilot-agents/teampilot-agent-claude/lib/src/claude_agent_definition.dart \
    client/packages/teampilot-agents/teampilot-agent-claude/test/native_commands_test.dart \
    client/packages/teampilot-agents/teampilot-agent-claude/test/claude_agent_definition_test.dart
```

---

### Task 4: 端到端契约测试（生成物注册 → api 能力查询）

**Files:**
- Modify: `client/test/services/cli/agent_registration_test.dart`

**Interfaces:**
- Consumes: Task 2 的 api `NativeCommandCapability`；Task 3 的 `ClaudeAgentDefinition.capabilities`；1A 生成物 `package:teampilot_agents_bundle/register_all.g.dart` 的 `registerAllAgents`。
- Produces: 一条断言证明"生成物注册的 definition → `AgentRegistry.capability<T>()` 按 api 接口查到真实能力"，即整条隔离链路打通。

- [ ] **Step 1: 追加端到端测试**

在 `client/test/services/cli/agent_registration_test.dart` 的 `main()` 内、现有两个 `test(...)` 之后追加（文件其余内容含 `_allPorts` / `_Stub` 不变）：
```dart
  test('registered claude exposes the api NativeCommandCapability', () {
    final registry = AgentRegistry();
    registerAllAgents(registry, AgentContext(ports: _allPorts));

    final nativeCommands = registry.capability<NativeCommandCapability>(
      const AgentId('claude'),
    );
    expect(nativeCommands, isNotNull);
    expect(
      nativeCommands!.commands.map((c) => c.name).toList(),
      ['goal', 'compact', 'plan', 'help'],
    );
  });
```
（`NativeCommandCapability` 与 `AgentRegistry` 已由文件顶部 `import 'package:teampilot_agent_api/teampilot_agent_api.dart';` 提供，`AgentId` 由 `teampilot_common` 提供，无需新增 import。）

- [ ] **Step 2: 跑测试（绿）**

```bash
cd client && dart run tool/run_tests.dart test/services/cli/agent_registration_test.dart
```
Expected: `All tests passed!`（原 2 + 新增 1 = 3）。这条断言同时反证 Task 1 的 marker 统一生效：`capability<T extends AgentCapability>` 能查到由 `ClaudeNativeCommands` 提供的 `NativeCommandCapability`。

- [ ] **Step 3: Commit**

```bash
cd /home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a && \
  git add client/test/services/cli/agent_registration_test.dart && \
  git commit -m "test(agents): assert generated registry exposes api capability" -- \
    client/test/services/cli/agent_registration_test.dart
```

---

### Task 5: 门禁增强、验收与 spec §17 记录

**Files:**
- Modify: `client/packages/teampilot-agents/teampilot-agents-bundle/test/agent_boundary_test.dart`
- Modify: `docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md`（追加 §17）

**Interfaces:**
- Consumes: Task 1–4 全部产出。
- Produces: api 零 app-import 门禁；1B-2 完成记录与 1B-3 入口事实源。

- [ ] **Step 1: 门禁增强（api 包不得 import app）**

在 `client/packages/teampilot-agents/teampilot-agents-bundle/test/agent_boundary_test.dart` 的 `main()` 内追加一个 `test(...)`（现有 4 个 test 不变；复用文件顶部的 `dartFilesUnder` / `container`）：
```dart
  test('teampilot-agent-api never imports the app package', () {
    final apiLib = Directory('../../teampilot-agent-api/lib');
    final files = dartFilesUnder(apiLib);
    expect(files, isNotEmpty, reason: 'api/lib must contain dart sources');
    for (final file in files) {
      final source = file.readAsStringSync();
      expect(
        RegExp(r"import\s+'package:teampilot/").hasMatch(source),
        isFalse,
        reason: '${file.path} imports package:teampilot/ (app)',
      );
    }
  });
```

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agents-bundle
```
Expected: `All tests passed!`（原 6 + 新增 1 = 7）。Task 2 新增的 api `capabilities/native_command_capability.dart` 只 import `../agent_capability.dart`，不 import `package:teampilot/`，门禁通过。

- [ ] **Step 2: 内层全量验证**

```bash
cd client && flutter pub get && flutter analyze --no-fatal-infos --no-fatal-warnings
cd client && dart run tool/run_tests.dart --package packages/teampilot-common
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-api
cd client && dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agent-claude
cd client && dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agents-bundle
cd client && dart run tool/run_tests.dart test/services/cli/cli_capability_test.dart test/services/cli/agent_registration_test.dart
```
Expected: 全部退出码 0；`flutter analyze` 基线非致命 info/warning 不是失败。4 包计数：common 9 / api 12 / claude 2 / bundle 7。app 两测试：cli_capability 1、agent_registration 3。

- [ ] **Step 3: 生成物确定性**

```bash
cd client/packages/teampilot-agents/teampilot-agents-bundle && flutter pub get && dart run build_runner build
cd /home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a && \
  git diff --exit-code -- client/packages/teampilot-agents/teampilot-agents-bundle/lib/register_all.g.dart
```
Expected: `git diff --exit-code` 退出 0。`ClaudeAgentDefinition` 类名/构造签名未变，生成物内容不变（仍为 `a0.ClaudeAgentDefinition(context)`）。

- [ ] **Step 4: 全量 suite（按 §15.8/§16.7 处理并发抖动）**

```bash
cd client && dart run tool/run_tests.dart > /tmp/1b2-full-suite.log 2>&1; echo EXIT=$?
```
后台运行并等待真实退出码（约 16–22 分钟），不要提前断言结果。按 spec §15.8 / §16.7 的既定规则：全量并发下偶发的 `loading ...` 加载抖动、或 `embedded_ssh_server_test.dart` 之类 loopback `Address already in use` 端口竞争，属既有环境噪声——单独运行该文件确认 `All tests passed!` 即视为非回归、如实记录，不修产品代码。若失败集合含 1B-2 触及文件（`cli_capability.dart`、`native_command_capability.dart`、`ClaudeAgentDefinition` 相关）的真实断言失败，report `BLOCKED` 并附逐字失败输出。全量 suite 收尾若 `flutter pub get`/runner 改写 `client/pubspec.lock`，`git -C <worktree> restore client/pubspec.lock` 还原，保证工作树干净。

- [ ] **Step 5: 追加 spec §17 并提交**

向 `docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md` 追加 `## 17. 1B-2 完成记录（能力契约打通薄片）`，写入**具体**结果、无占位符、无"通过/不通过"二选一：日期 2026-11-10；Task 1–4 的提交 SHA；各验证命令与退出码；4 包测试计数与 app 两测试计数；生成物确定性结论；全量 suite 结果（含任何抖动及单跑确认，如实记录）；**设计裁决记录**（双 marker typedef 桥接、`NativeCommandCapability` 薄片选型理由、app 侧旧实现保留不动以避免 app→agent 依赖、端口签名按 §5.3 defer、§5.1 前提冲突的修订口径）；以及**明确的 1B-3 入口**：其余纯 Dart capability 按本薄片模板批量迁移、端口按实际调用点 TDD 增量扩展、app 侧端口实现注入。

```bash
cd /home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a && \
  git add docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md \
          client/packages/teampilot-agents/teampilot-agents-bundle/test/agent_boundary_test.dart && \
  git commit -m "docs: record 1B-2 capability-contract slice and 1B-3 entry" -- \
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

**Spec coverage（本计划覆盖的 spec 项）**：
- §5.2 "能力接口搬进 api、沿用现有名字、不做全局重命名" → Task 2 搬 `NativeCommandCapability`（保留 `*Capability` 后缀），Task 1 的 typedef 保留 `CliCapability` 别名。其余 34 个接口按 Scope Check 表明确 defer 到 1B-3（非遗漏）。
- §5.2 "api 最小依赖 flutter/widgets + common、不得依赖 app" → 新增的 `capabilities/native_command_capability.dart` 只 import 包内相对 `../agent_capability.dart`；Task 5 门禁新增"api 零 `package:teampilot/` import"断言。
- §5.1 re-export facade 模式 → Task 2 的 app 侧 `native_command_capability.dart` facade，18 处相对 import 零改动。
- §5.3 端口 defer → Scope Check 明确"端口签名开放设计、随 1B-3 TDD 增量"，本薄片选零 app 依赖能力、不触端口。
- §7 过渡产物清单 → 明确 app 侧旧 `ClaudeNativeCommands` 保留、facade 由 Spec 10 删除；`_ClaudeMarkerCapability` 桩在 Task 3 删除（1A 遗留桩，属本任务范围）。
- §15.8/§16.7 全量 suite 抖动规则 → Task 5 Step 4 沿用。
- §5.1 前提冲突修订 → Scope Check 段落正式登记口径，Task 5 §17 记录。

**Placeholder scan**：无 TBD/TODO/`...`/`写明`/`二选一`/`Similar to Task`/`同上`，所有代码块完整、命令含期望输出；每个引用的类型都在前面 Task 定义（`CliCapability` Task1、`NativeCommandCapability`/`NativeCommand`/`NativeCommandDescription` Task2、`ClaudeNativeCommands` Task3、`registerAllAgents`/`_allPorts` 1A 既有）。

**Type consistency**：
- `NativeCommandCapability` 在 Task 2 定义 `implements AgentCapability`、`List<NativeCommand> get commands`；Task 3 `ClaudeNativeCommands implements NativeCommandCapability` 提供 `commands`；Task 4 `registry.capability<NativeCommandCapability>()` 用同名接口，一致。
- `CliCapability`（Task 1 typedef = `AgentCapability`）与 `AgentCapability` 是同一类型：`CliToolDefinition.capabilities`（`Iterable<CliCapability>`）可容纳 app 侧 `ClaudeNativeCommands`（implements `NativeCommandCapability extends AgentCapability`），`ClaudeCliTool` 零改动编译通过（Task 1/2 的 `flutter analyze` 兜底）。
- `ClaudeAgentDefinition` 构造签名 `ClaudeAgentDefinition(AgentContext context)` 不变 → 生成物 `registerAllAgents` 不变；`@TeampilotAgent` 注解字段不变（builder 静态校验通过）。
- 4 个枚举值 `goal/compact/plan/help` 在 Task 2 定义、Task 3 实现、Task 3 测试、Task 4 断言四处逐字一致。

**1B 全局**：本计划是检查点 ②，1B-3/1B-4 另出计划（见 Scope Check 表），符合 writing-plans 的 scope check。
