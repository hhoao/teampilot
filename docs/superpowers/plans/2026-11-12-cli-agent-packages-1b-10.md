# Spec 1 / 1B-10 Implementation Plan（1B 系列收尾）

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 把 `ClaudeTerminalBehavior` 迁入 `teampilot-agent-claude`（零 app 实体依赖，可安全进包）；并以 §25 收尾 1B 系列——把剩余项（`ClaudeChatInteraction`、8 组端口生产接线、分页读取器）按实测依赖逐个具名 defer 到 Spec 10，不再做无消费者死代码或越界迁移。

**Architecture:** 沿用 1B-6…1B-9 的「搬迁 + 过渡 facade」模式。`ClaudeTerminalBehavior` 只依赖 3 个已 facade 的 api 契约（`FullscreenCrAckStrategy` / `FullscreenInputReadiness` / `TerminalBehaviorCapability`），搬进 claude 包后 app 原路径变 facade，`claude_tool.dart` 的 `const ClaudeTerminalBehavior()` 零改动。其余项不做：`ClaudeChatInteraction` 依赖 app 枚举 `CliTool`（Spec 10 的 `CliTool → AgentId` 范围）；8 组端口在 app 侧无真实消费者（§18.7），生产接线需 §20.5(c) registry 桥接且会改运行时行为（§1 非目标）。

**Tech Stack:** Dart / Flutter；`package:teampilot_agent_api`、`package:teampilot_common`、`package:teampilot_agent_claude`；测试一律 `RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart`。

## Global Constraints

- 只在 worktree `/home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a` 内操作；**永不触碰** `/home/hhoa/git/hhoa/teampilot/`（main checkout）。
- **绝不直接调用 `flutter test`**；测试一律 `cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart <paths/options>`。内层 `cd <worktree>/client && flutter analyze --no-fatal-infos --no-fatal-warnings` 退出 0、`error •` 为 0。
- **merge 后的 analyze 基线是 82 issues / 0 errors**。
- `teampilot-agent-api` 依赖白名单：`flutter`、`path`、`teampilot_common`、`ai_message_core`；不得 import `package:teampilot/`（app）、不得自引用 `package:teampilot_agent_*`；`lib/ports.dart` 零 Flutter。
- `teampilot-agent-claude` 允许依赖 `teampilot_agent_api` / `teampilot_common` / Flutter；**不得** import `package:teampilot/`（app）；**app 也不得** import `package:teampilot_agent_claude/`（§1 依赖方向）。
- facade 形式固定：`//` 行注释 + 单条 `export 'package:...' show <symbols>;`；无声明、无 `import`。
- 凡改 `client/packages/**/lib` 的 Task **必须**跑边界门禁：`--package packages/teampilot-agents/teampilot-agents-bundle test/agent_boundary_test.dart` → **8/8**。
- 锁文件提交前 `git -C <worktree> checkout -- <显式路径>` 还原（两层包路径要显式列出）。永不提交 `pubspec.lock` / `build/`。
- `client/packages/teampilot-agents/teampilot-agents-bundle/lib/register_all.g.dart` sha256 必须仍是 `e5777f2bf5034d08ca83b87aa785a58cae05670cafd07cb400b63735a634f985`。
- 每 Task 一个 commit；显式路径 `git add`；不 merge、不 PR；`dart format` 只跑碰过的文件；搬迁 byte-faithful。
- **全量 suite 基线**：merge 后仍是 3 个 main 侧确定性失败（`work_home_step` / `startup_gate` / `home_unreachable_boot` source pins），无新增；不修、不豁免。

---

## 启动前置：merge main 入口复核（2026-11-12，已完成）

- **merge commit** `485da1698`（双亲 `fdee96b2c` 1B-9 收尾 + `ec33af373` main）。1B-9 期间两次 merge main 均零冲突；第二次只动 `seat_rewind_store` / `shared_ui` 指针 / rewind 计划文档，与本分支零重叠。
- merge 后：`main` 是 HEAD 祖先、`HEAD..main = 0`、`main..HEAD = 97`。submodule `shared_ui` 同步到 `3ad73ce`。
- **merge 后验证**：`flutter analyze` **82 / 0**；4 包 common 29 / api 44 / claude 5 / bundle 10；边界门禁 8/8；生成物 sha 不变；工作树干净。
- **全量 suite**：沿用 1B-9 完成时的真实运行 `/tmp/1b9-full-suite.log`：`14:21 +12610 ~2 -3: Some tests failed.`（EXIT=1），`[E]`=3，失败集合**恰好**是 3 个 main 侧确定性失败，无第 4 类。第二次 merge 的 2 个提交不触碰任何分支测试/产品路径，故未重跑（基线不变）。**不授予豁免**；Task 2 验收若出现这 3 个之外的任何失败 → `BLOCKED`。

## Scope Check（实测，§24.5 的修订）

§24.5 列的 1B-10 入口与实际可做范围有差距，逐项实测如下：

| 项 | 实测 | 1B-10 处置 |
|---|---|---|
| §19.3#5 `McpServerSpec.hashCode` | 已由 `739218760 fix(common): make McpServerSpec map hashing order-insensitive to match == semantics` 修复；`_payloadHash` 使用 `Object.hashAllUnordered`；有测试 `mcp_server_spec_test.dart:48,73` | **已完成**，记录不重做 |
| §19.3#7 capability 生命周期/dead cache | 已由 `6bec8f03e` 修复：`AgentRegistry.register` 在注册时 `definition.capabilities.toList()` 一次性物化，注释明确引用 §19.3#7；`_capabilities[id]` 预存，`capability<T>()` 不再重枚举 | **已完成**，记录不重做 |
| `ClaudeTerminalBehavior` 进包 | 40 行，`const` 无状态；3 个依赖 `fullscreen_cr_ack_config.dart` / `fullscreen_input_readiness.dart` / `terminal_behavior_capability.dart` **全是 facade**，符号都在 api barrel；零 app 实体、零 `CliTool` | **本检查点做（Task 1）** |
| `ClaudeChatInteraction` 进包 | 71 行；`RuntimeEventEnvelopeDraft.cli` 是 `CliTool`（app 枚举，`models/team_config.dart:19`），`runtime_event.dart` 是 app 实体（109 行，依赖 `team_config.dart`）。`CliTool → AgentId` 明确归 Spec 10（§24.5(d)） | **defer Spec 10** |
| 8 组端口生产接线（`CliBootstrap` / `app_shell` 构造 `AgentContext`） | 8 组里只有 `AgentFileSystem`（`Filesystem`）与 `AgentLogger`（`AppAgentLogger`）有生产实现；其余 6 组仅测试 `_Noop*`。§18.7 明确裁定「此时写 8 组 app 侧端口实现并注入 = 无消费者的死代码」，且 `CliBootstrap` / `app_shell.dart` / `built_in_cli_tools.dart` 是 1B-1/1B-2 禁改文件；真正打通需 §20.5(c) registry 桥接，会改运行时行为（§1 非目标） | **defer（§20.5(c)，需独立设计）** |
| 分页读取器离开 app | 仍 `import 'jsonl_page_worker.dart'` 等 app isolate worker；需宿主 hook + worker 归属决策 | **defer** |
| `CliTool → AgentId` / `Agent*` 重命名 / UI→`AgentUiFactory` / legacy adapter / facade 清理 | 明确归 Spec 10（§24.5(d)） | **defer Spec 10** |

**结论**：1B 系列能做的（不依赖 Spec 10、不改运行时行为）已基本收敛；1B-10 只做 `ClaudeTerminalBehavior` 进包，并以 §25 把全部剩余项写成具名、可执行的 Spec 10 入口。

## File Structure

| 路径 | 职责 | 动作 |
|---|---|---|
| `client/packages/teampilot-agents/teampilot-agent-claude/lib/src/terminal_behavior.dart` | `ClaudeTerminalBehavior`（byte-faithful 迁入） | **新建**（Task 1） |
| `client/packages/teampilot-agents/teampilot-agent-claude/lib/teampilot_agent_claude.dart` | claude 包 barrel | **改**（Task 1，+1 export） |
| `client/lib/services/cli/claude/capabilities/terminal_behavior.dart` | app 过渡 facade | **改**（Task 1） |
| `client/packages/teampilot-agents/teampilot-agent-claude/test/terminal_behavior_test.dart` | api 侧契约测试 | **新建**（Task 1） |
| `docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md` | §25 收尾记录 | **改**（Task 2，append-only） |

---

### Task 1: `ClaudeTerminalBehavior` 迁入 claude 包

**Files:**
- Create: `client/packages/teampilot-agents/teampilot-agent-claude/lib/src/terminal_behavior.dart`
- Modify: `client/packages/teampilot-agents/teampilot-agent-claude/lib/teampilot_agent_claude.dart`
- Modify: `client/lib/services/cli/claude/capabilities/terminal_behavior.dart`（→ facade）
- Create: `client/packages/teampilot-agents/teampilot-agent-claude/test/terminal_behavior_test.dart`

**Interfaces:**
- Consumes: `TerminalBehaviorCapability` / `TurnInterruptPlan` / `TerminalPathDropBehavior` / `FullscreenCrAckStrategy` / `FullscreenInputReadiness`（`package:teampilot_agent_api/teampilot_agent_api.dart`）。
- Produces: `ClaudeTerminalBehavior`（`const`，`implements TerminalBehaviorCapability`），从 claude 包 barrel 导出；app 原路径 facade re-export 同名符号，`claude_tool.dart` 的 `const ClaudeTerminalBehavior()` 零改动。

- [ ] **Step 1: 搬迁实现（byte-faithful + import 重写）**

把 `client/lib/services/cli/claude/capabilities/terminal_behavior.dart`（40 行）复制到 `client/packages/teampilot-agents/teampilot-agent-claude/lib/src/terminal_behavior.dart`，**仅**把 3 个相对 import：

```dart
// 原（app）
import '../../../chat/runtime/pty/fullscreen_cr_ack_config.dart';
import '../../../chat/runtime/pty/fullscreen_input_readiness.dart';
import '../../registry/capabilities/terminal_behavior_capability.dart';
// 新（claude 包）
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
```

其余全部逐字不动（`final class ClaudeTerminalBehavior implements TerminalBehaviorCapability` 的 14 个成员、`// Claude Code's composer opens...` 注释、`Duration(milliseconds: 10)` / `Duration(seconds: 15)` 等常量）。

- [ ] **Step 2: claude 包 barrel 导出**

`client/packages/teampilot-agents/teampilot-agent-claude/lib/teampilot_agent_claude.dart` 追加：

```dart
export 'src/terminal_behavior.dart';
```

- [ ] **Step 3: app 原路径改 facade**

`client/lib/services/cli/claude/capabilities/terminal_behavior.dart` 全文替换为：

```dart
// Contract lives in package:teampilot_agent_claude (Spec 1/1B-10, §5.2).
// Re-export keeps all existing relative imports resolving without changes.
export 'package:teampilot_agent_claude/teampilot_agent_claude.dart'
    show ClaudeTerminalBehavior;
```

- [ ] **Step 4: 写 claude 包契约测试**

新建 `client/packages/teampilot-agents/teampilot-agent-claude/test/terminal_behavior_test.dart`：

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_claude/teampilot_agent_claude.dart';

void main() {
  test('ClaudeTerminalBehavior exposes the claude PTY contract', () {
    const cap = ClaudeTerminalBehavior();
    expect(cap, isA<TerminalBehaviorCapability>());
    expect(cap.supportsTurnInterrupt, isTrue);
    expect(cap.interruptPlan.steps, ['\x03']);
    expect(cap.usesFullScreenInput, isTrue);
    expect(cap.usesGridPasteAck, isTrue);
    expect(cap.usesHookSubmitAck, isTrue);
    expect(cap.mentionAutocompletePopup, isTrue);
    expect(cap.fullscreenCrAckStrategy, FullscreenCrAckStrategy.anchorCellClears);
    expect(cap.inputReadiness, FullscreenInputReadiness.bootFrameOnly);
    expect(cap.startupDeadline, const Duration(seconds: 15));
    expect(cap.pathDropBehavior,
        TerminalPathDropBehavior.defaultFor(usesFullScreenInput: true));
  });
}
```

（若 `interruptPlan.steps` 的实际字段名与 `TurnInterruptPlan` 定义不符，以 `sed -n '96,120p' packages/teampilot-agent-api/lib/src/capabilities/terminal_behavior_capability.dart` 的实际签名为准修正测试，**不改契约**。）

- [ ] **Step 5: 验证**

```bash
cd <worktree>/client && flutter analyze --no-fatal-infos --no-fatal-warnings 2>&1 | tail -3
```
Expected: `82 issues found.`，`error •` = 0（`claude_tool.dart` 经 facade 解析 `ClaudeTerminalBehavior`，零改动）。

```bash
cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agent-claude
```
Expected: `+6: All tests passed!`（5 + 1 新测试）。

```bash
cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agents-bundle test/agent_boundary_test.dart
```
Expected: 8/8；并确认 `grep -rn "package:teampilot/" client/packages/teampilot-agents/teampilot-agent-claude/lib` → 0。

```bash
cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart test/services/cli/claude
```
（若无该目录，用 `grep -rln "ClaudeTerminalBehavior" client/test` 的结果；记录实际文件与计数。）

- [ ] **Step 6: 提交**

```bash
cd <worktree> && git checkout -- client/pubspec.lock client/packages/teampilot-agent-api/pubspec.lock client/packages/teampilot-common/pubspec.lock client/packages/teampilot-agents/teampilot-agent-claude/pubspec.lock client/packages/teampilot-agents/teampilot-agents-bundle/pubspec.lock 2>/dev/null; git status --short
git add client/packages/teampilot-agents/teampilot-agent-claude/lib/src/terminal_behavior.dart client/packages/teampilot-agents/teampilot-agent-claude/lib/teampilot_agent_claude.dart client/packages/teampilot-agents/teampilot-agent-claude/test/terminal_behavior_test.dart client/lib/services/cli/claude/capabilities/terminal_behavior.dart && git commit -m "refactor(agent-claude): move ClaudeTerminalBehavior into the claude package"
```

---

### Task 2: 验收 + spec §25（1B 系列收尾）

**Files:**
- Modify: `docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md`（append §25，不动 §21–§24）

- [ ] **Step 1: 生成物 + 4 包 + 门禁复核**

```bash
cd <worktree>/client && sha256sum packages/teampilot-agents/teampilot-agents-bundle/lib/register_all.g.dart
```
Expected: `e5777f2bf…f985`。

4 包各自 `--package`（common 29 / api 44 / claude **6** / bundle 10，以实测为准）；边界门禁 8/8；`flutter analyze` 82/0。

- [ ] **Step 2: 全量 suite（一次真实后台运行）**

```bash
cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart > /tmp/1b10-full-suite.log 2>&1; echo "EXIT=$?"
```
后台运行至真实完成（约 15–17 分钟），记录实际 EXIT、末行 `+N ~M -K`、`[E]` / `Some tests failed` / `Address already in use` 计数与失败清单。

**判据**：失败集合必须**恰好等于**启动前置的 3 个 main 侧失败（`work_home_step` / `startup_gate` / `home_unreachable_boot` source pins，可 ± 1 个偶发 `loading` 抖动）。出现任何**第 4 类** → `BLOCKED`，如实上报，不修产品代码/测试、不发明豁免、不重跑。

- [ ] **Step 3: 写 spec §25（append-only）**

追加 `## 25. 1B-10 完成记录（ClaudeTerminalBehavior 进包；1B 系列收尾）`，含：
- **25.1 交付提交**：Task 1 的 commit 哈希与标题（`git log -1 --format="%h %s"` 核对）；计划编写提交与启动前置 merge commit `485da1698` 单列。
- **25.2 验证**：全部命令、退出码、4 包计数、门禁 8/8、生成物 sha、analyze 82/0、全量 suite 结果与基线失败集合比对。
- **25.3 设计裁决**：(1) `ClaudeTerminalBehavior` 零 app 实体、3 依赖全 facade，故进包；`claude_tool.dart` 经 facade 零改动。(2) `ClaudeChatInteraction` 的 `RuntimeEventEnvelopeDraft.cli` 是 app 枚举 `CliTool`、`runtime_event.dart` 为 app 实体 → 进包必须等 Spec 10 的 `CliTool → AgentId`，**不越界**。(3) 8 组端口生产接线：§18.7 的「无消费者死代码」裁定仍然成立（实测 6/8 端口仅测试 `_Noop*`），生产打通需 §20.5(c) registry 桥接且会改运行时行为，故 defer。(4) §19.3#5 / #7 两项 carry-forward 已由 `739218760` / `6bec8f03e` 完成（**不是本检查点修**，如实记录）。
- **25.4 `SDD-1B10-SCOPE-01`**：正式收尾裁定——1B 系列可做项（不依赖 Spec 10、不改运行时行为）已收敛；列出**全部**剩余具名项与归属：`ClaudeChatInteraction` 进包（Spec 10，CliTool）、8 组端口生产装配 + registry 桥接（Spec 10 / §20.5(c)）、分页读取器宿主 hook（Spec 10）、`CliTool → AgentId`、`Agent*` 重命名、UI → `AgentUiFactory`、8 旧 CLI legacy adapter、过渡 facade 清理（均 Spec 10）。明确声明这是**计划阶段范围裁定，不是全量 suite 失败豁免**。
- **25.5 Spec 10 入口清单（写实）**：(a) `CliTool → AgentId` 身份迁移（含 `runtime_event.dart` / `hook_entry.dart` / `team_config.dart` 的解耦与下沉）；(b) `ClaudeChatInteraction` 进 claude 包（依赖 (a)）；(c) 8 组端口 app 适配器 + `CliBootstrap` / `app_shell` 构造 `AgentContext` + §20.5(c) registry 桥接（新旧 `CliToolRegistry` ↔ `AgentRegistry`）；(d) 分页读取器宿主 hook + isolate worker 归属；(e) UI → `AgentUiFactory`、legacy adapter、facade 清理、arb 补键、全量测试；(f) 3 个 main 侧基线失败由 main 修复。
- **25.6 1B 系列 gate status**：24 个检查点（1A + 1B-1…1B-10）的最终状态表；Global Constraints 逐条满足；结转全部 deferred minors（注明「已批量 defer 到 Spec 10 facade/comment 清理」）；记录「全量 suite 当前非绿、恰好 3 个 main 基线失败、未授予豁免」。

- [ ] **Step 4: 提交**

```bash
cd <worktree> && git checkout -- client/pubspec.lock client/packages/teampilot-agent-api/pubspec.lock client/packages/teampilot-common/pubspec.lock client/packages/teampilot-agents/teampilot-agent-claude/pubspec.lock client/packages/teampilot-agents/teampilot-agents-bundle/pubspec.lock 2>/dev/null
git add docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md && git commit -m "docs: record 1B-10 completion and close the 1B series"
```

---

## Spec 10 入口（写实、非占位）

见 Task 2 Step 3 的 §25.5。本检查点**不**把任何一项塞进 1B-10：`ClaudeChatInteraction` 与 `runtime_event.dart` 受 `CliTool` 身份约束，8 组端口生产接线受「无消费者 + 禁改文件 + 运行时行为」三重约束，分页读取器受 isolate worker 归属约束——三项都需要 Spec 10 级别的独立设计与验收。

## Self-Review 结论（作者自查）

- **Spec coverage**：§24.5(a) 的「`ClaudeTerminalBehavior` 进包」由 Task 1 完成；「`ClaudeChatInteraction` 进包」「`AgentPorts` 装配」经实测有硬依赖，由 §25.4/§25.5 具名 defer；§24.5(b) 分页读取器、§24.5(d) Spec 10 事项同样具名 defer；§19.3#5/#7 记录为已完成。
- **Placeholder scan**：无 `TBD` / `TODO` / `待补` / `Similar to Task N`；每个代码步骤给了完整代码或明确的逐字改动对；Task 1 Step 4 的「以实际签名为准修正测试」是明确判定条件，不是占位。
- **Type consistency**：`ClaudeTerminalBehavior` 在 Task 1 定义并从 claude barrel 导出，app facade 同名 re-export；`TerminalBehaviorCapability` / `FullscreenCrAckStrategy` / `FullscreenInputReadiness` 在 api 定义、两处消费一致。
