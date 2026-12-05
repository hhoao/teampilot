# Spec 1/1B-6 — 契约/数据/引擎归位与 `AgentFileSystem` 端口真实化 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 按 spec §20.5(a) 的入口，把「能力迁入」之前必须先在位的东西归位：`agent_status/` 纯数据类型与 claude-family / ai-history 共享引擎下沉 common、claude 侧能力契约批量搬进 api、`AgentFileSystem` 从「3 方法占位」长成真实端口并让宿主 `Filesystem` 直接实现它（删掉多余的 `AppAgentFileSystem` adapter）。

**Architecture:** D2 端口倒置的第二次写实，方向是「宿主类型实现端口」而非「adapter 逐字段投影」：api 的 `AgentFileSystem` 声明 `pathContext` / `stat` / `readString` / `readBytes` / `listDir`，app 的 `Filesystem` 直接 `implements AgentFileSystem`，`FsStat implements AgentFileStat`、`FsDirEntry implements AgentDirEntry` —— 因此 `Filesystem` 实例可以零适配、零拷贝地作为端口传给 agent 包，`ctx.fs` 这类既有调用点一行不改。契约/数据按依赖方向落位：零 Flutter、零端口的数据与纯引擎进 `teampilot-common`（`agent_status/`、`claude_family/`、`ai_history/`）；能力接口与端口契约进 `teampilot-agent-api`；app 原路径一律变成 `export ... show ...` 过渡 facade，现有相对 import 与 8 个旧 CLI 现状零改动。

**Tech Stack:** Dart 3.8+ / Flutter、`package:flutter_test`、`package:test`、`cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart <path/option>`、`flutter analyze --no-fatal-infos --no-fatal-warnings`、`git diff --exit-code`。

## Global Constraints

- **绝不直接调用 `flutter test`**；一律 `cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart <path/option>`。内层 `flutter analyze --no-fatal-infos --no-fatal-warnings`；单文件用 `<path>`，整包用 `--package <path>`。本机既有 lockfile-host 条件（`PUB_HOSTED_URL=pub.dev` vs 锁文件解析自 `pub.flutter-io.cn`）需该环境变量；`--package` / `flutter pub get` 会临时改写 `client/pubspec.lock` 与各包 `pubspec.lock`，提交前 `git -C <worktree> restore <path>` 还原，不提交、不删除、不修改任何 `pubspec.lock` 或 `build/`。
- **`teampilot-common` 零 Flutter、零 pub.dev 第三方依赖**。本检查点起允许依赖**仓库内纯 Dart path 包** `ai_message_core`（`client/packages/ai_message_core`，其自身零依赖）——这是 history/transcript 数据模型的唯一来源，重复定义它比引入它更糟。除 `ai_message_core` 外不得出现任何 `package:` 导入（Task 6 加门禁固化）。**不得** import `package:flutter/`，**不得** import `package:teampilot/`。
- **`teampilot-agent-api` 不得 import `package:teampilot/`**，不得 import 其它 `teampilot_agent_*` 包。本检查点起允许依赖 `teampilot_common`、`path`、`ai_message_core`。`flutter/widgets.dart` 的 `Widget`/`BuildContext` 仍只经 barrel `teampilot_agent_api.dart` 导出。
- **新增入口 `package:teampilot_agent_api/ports.dart` 必须零 Flutter**：它只 `export 'src/agent_ports.dart';`，不得 export barrel（barrel 会拉进 `package:flutter/widgets.dart`）。纯 Dart 宿主代码（`services/io/filesystem.dart`、isolate worker）只允许 import `ports.dart`。
- **agent 包不得出现 `package:teampilot/` 开头的 import**；app 源码不得 import/export 任何具体 agent 包。
- **能力接口沿用现有名字**（`*Capability` 后缀、`CliCapability` 别名），不做全局 `Agent*` 重命名（Spec 10）。
- **过渡 facade 写法固定**：`//` 注释（不用 `///`，避免 `dangling_library_doc_comments`）+ `export 'package:...' show <符号>;`。facade 只导出、不声明、不留 `import`。
- **生成物 `register_all.g.dart` 内容必须不变**（sha256 `e5777f2bf5034d08ca83b87aa785a58cae05670cafd07cb400b63735a634f985`）。本计划不改 `ClaudeAgentDefinition` 的类名 / 单参构造 / `@TeampilotAgent` 注解。
- **本计划范围内不修改** `app_shell.dart`、`CliBootstrap`、`built_in_cli_tools.dart`、`cli_tool_registry.dart`、`client/pubspec.yaml`、`models/team_config.dart`、`services/cli/claude/` 下除下列具名文件以外的任何文件、任何 `*_tool.dart`。
- 每个 Task 结束都要 `git commit`；提交只含本 Task 文件、用显式路径，绝不 `git add -A` / `git commit -a`。
- **worktree 隔离（严格执行）**：所有编辑只在本 worktree `/home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a/` 内、用绝对路径进行；**绝不触碰主 checkout** `/home/hhoa/git/hhoa/teampilot/`（`main` 分支、有未提交改动）。dispatch 时把 brief 里每条 `cd client` 都替换成 `cd <worktree>/client`，编辑用绝对路径，git 用 `git -C <worktree>`。
- **不 merge、不 PR**。不使用任何 IDE/MCP 辅助工具。

---

## Scope Check（1B-6 的边界，全部为实测）

Spec §20.5(a) 把 1B-6 定为「能力迁入 + 端口同步」的主战场。**实测复核后，1B-6 无法直接迁入任何 claude 能力实现**，证据如下（`import` 传递闭包实测，脚本对 `client/lib` 全量解析）：

1. **12 个 claude 能力文件的闭包 = 整个 app（2313 文件）**：`headless.dart`、`executable.dart`、`provider.dart`、`mcp.dart`、`plugin.dart`、`session.dart`、`prompt.dart`、`acp_adapter_installer.dart`、`history/ai_history_capability.dart`、`history/side_resolver.dart`、`history/compatible_side_resolver.dart`、`history/compatible_tool_result_enricher.dart` 都经 `claude/capabilities/provider.dart` 或 `registry/cli_tool_registry.dart` 拉进全仓。
2. **4 个 launch 能力（`prompt_launch` / `model_launch` / `permission_launch` / `session_selection_launch`）与 `team_behavior.dart`、`workspace_base_info.dart` 被 `models/team_config.dart` 挡住**：`CliLaunchContext.team` 是 `TeamProfile`、`.member` 是 `TeamMemberConfig`，而这两个类内嵌 `CliTool`（`CliTool.decode` / `values` / 每个 getter 都吃 `CliTool`）。spec §5.1 明确「不含 `models/team_config.dart`：`CliTool` 在 Spec 1 仍是过渡枚举，留 app」，§20.5(b) 把 `CliTool → AgentId` 归 Spec 10。**因此 4 个 launch provider 在 Spec 1 内无法迁入 agent 包**。
3. **history 引擎被 `SessionHistoryContext.fs` 挡住**：`ai_transcript` / `compatible_side_resolver` / `compatible_tool_result_enricher` / `subagent_side_resolver` / `ai_history_capability` 全部以 `SessionHistoryContext` 为参数，其 `fs` 字段静态类型是 app 的 `Filesystem`。改成端口类型是**独立的一大步**：全仓 `ctx.fs.` 调用 **193 处**（`pathContext` 67 / `stat` 40 / `writeString` 31 / `listDir` 19 / `readString` 15 / `readBytes` 6 / `listDirRecursive` 6 / `removeRecursive` 4 / `appendString` 3 / `ensureDir` 2，合计 193），另有 3 处 `context.fs.`，总计 196 处，其中 **57 处把 `ctx.fs` 作为实参传给仍以 `Filesystem` 为形参的 app 函数**（`ctx.fs` → opencode/qoder 的 `_decomposeSkills(Filesystem, ...)` 等）。本检查点把它留给 1B-7，避免把 8 个旧 CLI 一起拖进来。
4. **8 个 CLI 现状必须保持不变**（§9）。任何修改 `*Capability` 方法**形参类型**（例如 `McpCapability.write({required Filesystem fs, ...})` → `AgentFileSystem`）的动作都会强制 9 个实现类同步改签名——因此 `mcp_capability`、`acp_background_liveness_capability`、`acp_background_transcript_capability`、`acp_capability`、`session_usage_capability`、`workspace_base_info_capability`（闭包含 `ssh_profile` / `workspace_folder` / Flutter / `team_config`）**全部推迟**。

**因此 1B-6 收敛为「把能力迁入之前必须先在位的东西归位」**，五个可独立验证的批次（本计划编号 `SDD-1B6-SCOPE-01`，Task 6 写入 spec §21）：

| 检查点 | 范围 | 计划 |
|--------|------|------|
| 1B-1（已完成） | 契约地基 + 3 纯数据 model 下沉 + facade + bundle 契约测试 | `2026-11-10-cli-agent-packages-1b-1.md` |
| 1B-2（已完成） | 能力契约打通薄片（typedef 桥接 + `NativeCommandCapability` 进 api + 实现进包 + 端到端查询） | `2026-11-10-cli-agent-packages-1b-2.md` |
| 1B-3（已完成） | 共享纯 Dart 契约批量下沉（2 能力契约进 api + 2 共享引擎进 common + facade） | `2026-11-10-cli-agent-packages-1b-3.md` |
| 1B-4（已完成） | D2 端口倒置第一次写实（`AgentFileSystem` 首次真实签名 + app adapter）+ foundation model 下沉第一批 | `2026-11-10-cli-agent-packages-1b-4.md` |
| 1B-5（已完成） | capability 生命周期/缓存模型 + `McpServerSpec.hashCode` 真修 + §19.5(a) 口径修订 | `2026-11-11-cli-agent-packages-1b-5.md` |
| **1B-6（本计划）** | **`agent_status/` 纯数据 16 文件 → common（Task 1）；claude-family + ai-history 共享引擎 9 文件 → common（Task 2）；`AgentFileSystem` 真实化 + `Filesystem implements` + 删 `AppAgentFileSystem`（Task 3）；history 定位基建 3 文件 → api（Task 4）；能力契约 10 文件 → api（Task 5）；门禁 + spec §21（Task 6）** | 本文 |

**交付后解锁什么（1B-7 入口）**：`SessionHistoryContext` 端口倒置 + `ai_transcript` / `compatible_side_resolver` / `compatible_tool_result_enricher` / `ai_history_capability` 迁入 api；此后 `ClaudeTerminalBehavior`、`ClaudeChatInteraction`、`ClaudePermissionLaunch` 的实现可进包（前两个的契约在 Task 5 已进 api，剩生产接线 = §20.5(c)）。

## File Structure

```
client/
  packages/teampilot-common/
    pubspec.yaml                                  # 改：+ ai_message_core（Task 2）
    lib/teampilot_common.dart                     # 改：+ 3 个 barrel（Task 1/2）
    lib/src/agent_status/agent_status.dart        # 新建 sub-barrel（Task 1）
    lib/src/agent_status/<16 files>.dart          # 新建：app 同名单文件搬入（Task 1）
    lib/src/claude_family/agent_status_normalizer.dart  # 新建（Task 2）
    lib/src/claude_family/compatible_jsonl.dart         # 新建（Task 2）
    lib/src/ai_history/ai_history.dart            # 新建 sub-barrel（Task 2）
    lib/src/ai_history/tool_call_categories.dart        # 新建（Task 2）
    lib/src/ai_history/tool_call_resolvers.dart         # 新建（Task 2）
    lib/src/ai_history/shared_tool_call_resolvers.dart  # 新建（Task 2）
    lib/src/ai_history/edit_codecs/{tool_args,str_replace_edit_hunk_codec,unified_diff_edit_hunk_codec,write_edit_hunk_codec}.dart  # 新建（Task 2）
    test/agent_status_data_test.dart              # 新建（Task 1）
    test/claude_family_engine_test.dart           # 新建（Task 2）
  packages/teampilot-agent-api/
    pubspec.yaml                                  # 改：+ path（Task 3）；`ai_message_core` 留到首个真正 import 它的 Task
    lib/ports.dart                                # 新建：零 Flutter 端口入口（Task 3）
    lib/teampilot_agent_api.dart                  # 改：+ 本轮全部新 export（Task 3/4/5）
    lib/src/agent_ports.dart                      # 改：AgentFileSystem/AgentFileStat/AgentDirEntry 真实化（Task 3）
    lib/src/history/{pinned_transcript_probe,ai_history_cache_token,ai_history_watch_meta}.dart  # 新建（Task 4）
    lib/src/capabilities/{chat_interaction,cli_launch_security,terminal_behavior}_capability.dart  # 新建（Task 5）
    lib/src/terminal/{fullscreen_cr_ack_config,fullscreen_input_readiness,path_reference_formatter}.dart  # 新建（Task 5）
    lib/src/launch/{cli_launch_arg_contribution,cli_headless_launch_context,cli_headless_launch_arg_provider,cli_headless_launch_constraint}.dart  # 新建（Task 5）
    test/agent_ports_test.dart                    # 改（Task 3）
    test/history/{pinned_transcript_probe,ai_history_cache_token}_test.dart  # 新建（Task 4）；`AiHistoryWatchMeta` 由 app 侧 `ai_history_watch_meta_test.dart` 经 facade 覆盖
    test/terminal_behavior_capability_test.dart   # 新建（Task 5）
  packages/teampilot-agents/teampilot-agent-claude/
    lib/src/roster_activity_capability.dart       # 改：joinAll → pathContext.join（Task 3）
    test/roster_activity_capability_test.dart     # 改：_FakeAgentFileSystem 补端口方法（Task 3）
    test/claude_agent_definition_test.dart        # 改：_Stub 补端口方法（Task 3）
  lib/services/io/filesystem.dart                 # 改：implements 端口 + FsStat/FsDirEntry 投影（Task 3）
  lib/services/cli/registry/agent_ports/app_agent_file_system.dart  # 删除（Task 3）
  lib/services/agent_status/<16 files>.dart       # 改：facade（Task 1）
  lib/services/cli/registry/capabilities/claude_family_agent_status_normalizer.dart  # 改：facade（Task 2）
  lib/services/cli/claude/capabilities/history/compatible_jsonl.dart  # 改：facade（Task 2）
  lib/services/ai_history/{tool_call_categories,tool_call_resolvers}.dart  # 改：facade（Task 2）
  lib/services/ai_history/edit_codecs/<4 files>.dart  # 改：facade（Task 2）
  lib/services/cli/registry/capabilities/shared_tool_call_resolvers.dart  # 改：facade（Task 2）
  lib/services/cli/registry/capabilities/resume/pinned_transcript_probe.dart  # 改：facade（Task 4）
  lib/services/chat/conversation/history/{ai_history_cache_token,ai_history_watch_meta}.dart  # 改：facade（Task 4）
  lib/services/cli/registry/capabilities/{chat_interaction,cli_launch_security,terminal_behavior}_capability.dart  # 改：facade（Task 5）
  lib/services/chat/runtime/pty/{fullscreen_cr_ack_config,fullscreen_input_readiness}.dart  # 改：facade（Task 5）
  lib/services/workspace_dnd/path_reference_formatter.dart  # 改：facade（Task 5）
  lib/services/cli/registry/launch/{cli_launch_arg_contribution,cli_headless_launch_context,cli_headless_launch_arg_provider,cli_headless_launch_constraint}.dart  # 改：facade（Task 5）
  test/services/cli/app_agent_file_system_test.dart  # 删除（Task 3）
  test/services/io/filesystem_agent_port_test.dart  # 新建：宿主实现端口的契约测试（Task 3）
  test/services/cli/agent_registration_test.dart  # 改：_Stub 补端口方法（Task 3）
  packages/teampilot-agents/teampilot-agents-bundle/test/agent_boundary_test.dart  # 改：+ common 依赖白名单门禁（Task 6）
docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md  # 改：追加 §21（Task 6）
```

**职责说明**：`agent_status/` 与 `ai_history/` 是纯数据/纯函数，零端口 → common；能落到 api 的是「契约 + 纯值对象」，不含任何需要宿主服务的实现；`AgentFileSystem` 是唯一被改签名的端口，它是 §5.3 八个宿主端口的第一个，也是 history 引擎的硬前置。

---

### Task 1: `agent_status/` 纯数据批下沉 common（16 文件）+ facade

**Files:**
- Create: `client/packages/teampilot-common/lib/src/agent_status/agent_status.dart`（sub-barrel）
- Create: `client/packages/teampilot-common/lib/src/agent_status/<16 files>.dart`（表 A）
- Modify: `client/packages/teampilot-common/lib/teampilot_common.dart`
- Create: `client/packages/teampilot-common/test/agent_status_data_test.dart`
- Modify: `client/lib/services/agent_status/<16 files>.dart`（→ facade，表 B）

**Interfaces:**
- Consumes: `teampilot_common` barrel 现状；`package:ai_message_core`（`ask_user_question.dart` 用）。
- Produces: common barrel 导出 §「表 B」列出的全部符号；app 侧 16 个原路径成为 facade，`show` 各自原符号。**留在 app 的 5 个**：`agent_status_seat_lookup.dart`、`agent_status_seat_lookup_port.dart`、`member_agent_status_endpoint.dart`、`member_agent_status_endpoint_resolver.dart`、`ask_user_question_policy.dart`（前 4 个闭包含 `models/team_config.dart` / `team_bus` / Flutter，最后 1 个 import 能力接口，待 1B-7 随 `chat_interaction_capability` 收口）。

**表 A —— 搬入文件（逐字复制；只做「import 改写」一列列出的改动）**

| # | 源 | 目标 | import 改写 |
|---|----|------|-------------|
| 1 | `agent_attention_port.dart` | 同名 | 无 |
| 2 | `agent_attention_state.dart` | 同名 | 无 |
| 3 | `agent_permission_request.dart` | 同名 | 无 |
| 4 | `agent_status_event.dart` | 同名 | 无 |
| 5 | `agent_status_tool_input.dart` | 同名 | 无 |
| 6 | `ask_user_answer_pending_port.dart` | 同名 | 无 |
| 7 | `ask_user_answer_pending_store.dart` | 同名 | 无 |
| 8 | `ask_user_question.dart` | 同名 | 无（`dart:convert` + `package:ai_message_core` 原样） |
| 9 | `ask_user_question_hook_gate.dart` | 同名 | 无 |
| 10 | `background_task_latch.dart` | 同名 | 无（保留 `library;` 指令原位） |
| 11 | `exit_plan_mode.dart` | 同名 | 无 |
| 12 | `exit_plan_mode_hook_gate.dart` | 同名 | `import 'package:teampilot/services/agent_status/seat_hold_gate.dart';` → `import 'seat_hold_gate.dart';` |
| 13 | `general_permission_request_gate.dart` | 同名 | 无 |
| 14 | `seat_hold_gate.dart` | 同名 | 无 |
| 15 | `seat_lease.dart` | 同名 | 删 `import 'package:equatable/equatable.dart';`；`extends Equatable` → 无父类；`@override List<Object?> get props` → 见 Step 3 |
| 16 | `seat_lease_port.dart` | 同名 | 无 |

**表 B —— app 侧 facade（`client/lib/services/agent_status/<同名>.dart`）**

| 文件 | `show` 列表 |
|------|-------------|
| `agent_attention_port.dart` | `AgentAttentionPort` |
| `agent_attention_state.dart` | `AgentSeatAttention, agentSeatKey` |
| `agent_permission_request.dart` | `AgentPermissionAlwaysOption, AgentPermissionReplyKind, AgentPermissionRequest, parseClaudePermissionRequest, parsePermissionRequest` |
| `agent_status_event.dart` | `AgentStatusEvent` |
| `agent_status_tool_input.dart` | `deriveToolInputPreview, readPayloadString` |
| `ask_user_answer_pending_port.dart` | `AskUserAnswerPendingPort` |
| `ask_user_answer_pending_store.dart` | `AskUserAnswerPendingEntry, AskUserAnswerPendingStore` |
| `ask_user_question.dart` | `AgentAskUserOption, AgentAskUserQuestion, isAskUserQuestionTool, parseAskUserAnswers, parseAskUserQuestions, parseQuestionsList` |
| `ask_user_question_hook_gate.dart` | `AskUserQuestionHookGate, AskUserQuestionHookReply, askUserAnswersMap, askUserQuestionsToJson, preserveAskUserQuestionPayload, preservePermissionRequestPayload` |
| `background_task_latch.dart` | `BackgroundTaskRef, isBackgroundTaskStart, parseBackgroundTasks, taskNotificationTaskId, taskNotificationToolUseId` |
| `exit_plan_mode.dart` | `exitPlanModeFingerprint, isExitPlanModeTool, parseExitPlanModeFilePath, parseExitPlanModeText, preserveExitPlanModePayload` |
| `exit_plan_mode_hook_gate.dart` | `ExitPlanModeHookGate, ExitPlanModeHookReply, ExitPlanPermissionRequestGate, ExitPlanPermissionRequestReply` |
| `general_permission_request_gate.dart` | `GeneralPermissionRequestGate, GeneralPermissionRequestReply` |
| `seat_hold_gate.dart` | `SeatHoldGate` |
| `seat_lease.dart` | `SeatLease, SeatLeaseKind, seatLeaseTtl` |
| `seat_lease_port.dart` | `SeatBackgroundLeasePort, SeatLeasePort` |

> `show` 列表若漏符号，`flutter analyze` 会在使用点报 *undefined identifier*（fail-fast）。Step 6 的零 error 要求即为此校验；发现遗漏就把符号补进对应 facade。

- [ ] **Step 1: 写失败测试（common 侧导出契约）**

创建 `client/packages/teampilot-common/test/agent_status_data_test.dart`：

```dart
import 'package:teampilot_common/teampilot_common.dart';
import 'package:test/test.dart';

void main() {
  test('AgentSeatAttention enumerates the three seat states', () {
    expect(AgentSeatAttention.values, [
      AgentSeatAttention.working,
      AgentSeatAttention.waiting,
      AgentSeatAttention.done,
    ]);
  });

  test('agentSeatKey is session+member scoped', () {
    expect(
      agentSeatKey(sessionId: 's1', memberId: 'm1'),
      isNot(agentSeatKey(sessionId: 's1', memberId: 'm2')),
    );
  });

  test('SeatLease equality is structural after inlining Equatable', () {
    final at = DateTime.utc(2026, 1, 2);
    final a = SeatLease(
      kind: SeatLeaseKind.backgroundTask,
      id: 't1',
      acquiredAt: at,
      label: 'bg',
    );
    final b = SeatLease(
      kind: SeatLeaseKind.backgroundTask,
      id: 't1',
      acquiredAt: at,
      label: 'bg',
    );
    final c = SeatLease(
      kind: SeatLeaseKind.inFlightTask,
      id: 't1',
      acquiredAt: at,
      label: 'bg',
    );
    expect(a, b);
    expect(a.hashCode, b.hashCode);
    expect(a == c, isFalse);
    expect(
      seatLeaseTtl(SeatLeaseKind.inFlightTask),
      const Duration(minutes: 60),
    );
  });

  test('exit plan fingerprint is stable and distinguishes payloads', () {
    expect(
      exitPlanModeFingerprint(planText: 'p', planFilePath: null),
      exitPlanModeFingerprint(planText: 'p', planFilePath: null),
    );
    expect(
      exitPlanModeFingerprint(planText: 'p', planFilePath: null),
      isNot(exitPlanModeFingerprint(planText: 'q', planFilePath: null)),
    );
  });
}
```

- [ ] **Step 2: 运行测试确认 RED**

```bash
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-common test/agent_status_data_test.dart
```
Expected: 编译失败 —— `Undefined name: 'AgentSeatAttention'`（common barrel 尚未导出）。

- [ ] **Step 3: 搬入 16 个文件（表 A），并按需内联 `SeatLease` 相等性**

用 `git mv` 从 worktree 根搬，示例（对表 A 的 16 行逐条执行，`<n>` 换成文件名）：

```bash
git -C /home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a mv \
  client/lib/services/agent_status/<n>.dart \
  client/packages/teampilot-common/lib/src/agent_status/<n>.dart
```

搬完后按表 A 的「import 改写」列做点改。`seat_lease.dart` 的具体改法——把这两段：

```dart
import 'package:equatable/equatable.dart';
...
class SeatLease extends Equatable {
```

替换为：

```dart
/// One keep-alive hold on a seat's CLI process.
///
/// Equality is inlined (`Equatable` dropped when this file sank into
/// `teampilot-common`, which carries no pub.dev dependencies): field-by-field
/// `==` plus `Object.hash`, identical to the previous `props` semantics.
class SeatLease {
```

并把文件末尾的：

```dart
  @override
  List<Object?> get props => [kind, id, acquiredAt, label];
}
```

替换为：

```dart
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SeatLease &&
          other.kind == kind &&
          other.id == id &&
          other.acquiredAt == acquiredAt &&
          other.label == label;

  @override
  int get hashCode => Object.hash(kind, id, acquiredAt, label);
}
```

注意：`class SeatLease extends Equatable {` 上方原有的 `/// One keep-alive hold on a seat's CLI process.` 文档注释与上面替换块里的注释重复——替换时**保留文件原有的那一行文档注释，不要重复添加**。上面的块只是标明改完后的形态。

- [ ] **Step 4: 建 sub-barrel 并接进 common barrel**

创建 `client/packages/teampilot-common/lib/src/agent_status/agent_status.dart`（16 行 export，按文件名排序）：

```dart
export 'agent_attention_port.dart';
export 'agent_attention_state.dart';
export 'agent_permission_request.dart';
export 'agent_status_event.dart';
export 'agent_status_tool_input.dart';
export 'ask_user_answer_pending_port.dart';
export 'ask_user_answer_pending_store.dart';
export 'ask_user_question.dart';
export 'ask_user_question_hook_gate.dart';
export 'background_task_latch.dart';
export 'exit_plan_mode.dart';
export 'exit_plan_mode_hook_gate.dart';
export 'general_permission_request_gate.dart';
export 'seat_hold_gate.dart';
export 'seat_lease.dart';
export 'seat_lease_port.dart';
```

在 `client/packages/teampilot-common/lib/teampilot_common.dart` 末尾追加一行：

```dart
export 'src/agent_status/agent_status.dart';
```

- [ ] **Step 5: app 侧 16 个文件改 facade（表 B）**

每个文件整体重写为下面形态（以 `seat_lease.dart` 为例；头两行注释按目标包改写，符号用表 B 对应行）：

```dart
// Data types live in package:teampilot_common/agent_status (Spec 1/1B-6, §5.1).
// Re-export keeps all existing relative imports resolving without changes.
export 'package:teampilot_common/teampilot_common.dart'
    show SeatLease, SeatLeaseKind, seatLeaseTtl;
```

对表 B 的 16 行逐条执行。**`branch` 注意**：`show` 列表较长时用 `dart format` 后的换行形态（`show` 后换行、每符号一行），`flutter analyze` 与 `dart format` 不冲突即可。

- [ ] **Step 6: 跑测试与 analyze 确认 GREEN**

```bash
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-common
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart test/services/agent_status
cd client && flutter analyze --no-fatal-infos --no-fatal-warnings
```
Expected: `--package` 全绿（本 Task 新增 4 个、common 原 22 个 → 26 个）；`test/services/agent_status` 全绿（19 个测试文件）；`flutter analyze` 退出 0、`error •` 计数 0（允许既有 62 条非致命 info/warning，若因 facade 新增 info 属预期，但**不得出现 error**）。

- [ ] **Step 7: 还原锁文件并提交**

```bash
git -C /home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a restore \
  client/pubspec.lock client/packages/teampilot-common/pubspec.lock
git -C /home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a add \
  client/packages/teampilot-common/lib/src/agent_status \
  client/packages/teampilot-common/lib/teampilot_common.dart \
  client/packages/teampilot-common/test/agent_status_data_test.dart \
  client/lib/services/agent_status
git -C /home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a commit -m "refactor(common): sink agent_status data types into common with facades"
```

---

### Task 2: claude-family + ai-history 共享引擎下沉 common（9 文件）+ facade

**Files:**
- Verify (do not re-add): `client/packages/teampilot-common/pubspec.yaml`（`ai_message_core` 依赖已在 Task 1 加入，见 Step 3）
- Create: `client/packages/teampilot-common/lib/src/claude_family/agent_status_normalizer.dart`
- Create: `client/packages/teampilot-common/lib/src/claude_family/compatible_jsonl.dart`
- Create: `client/packages/teampilot-common/lib/src/ai_history/ai_history.dart`（sub-barrel）
- Create: `client/packages/teampilot-common/lib/src/ai_history/{tool_call_categories,tool_call_resolvers,shared_tool_call_resolvers}.dart`
- Create: `client/packages/teampilot-common/lib/src/ai_history/edit_codecs/{tool_args,str_replace_edit_hunk_codec,unified_diff_edit_hunk_codec,write_edit_hunk_codec}.dart`
- Modify: `client/packages/teampilot-common/lib/teampilot_common.dart`
- Create: `client/packages/teampilot-common/test/claude_family_engine_test.dart`
- Modify（→ facade）：`client/lib/services/cli/registry/capabilities/claude_family_agent_status_normalizer.dart`、`client/lib/services/cli/claude/capabilities/history/compatible_jsonl.dart`、`client/lib/services/ai_history/{tool_call_categories,tool_call_resolvers}.dart`、`client/lib/services/ai_history/edit_codecs/<4>.dart`、`client/lib/services/cli/registry/capabilities/shared_tool_call_resolvers.dart`

**Interfaces:**
- Consumes: Task 1 的 `agent_status/`（`AgentSeatAttention` / `AgentStatusEvent` / `AgentPermissionRequest` / `AgentStatusToolInput` 的 `readPayloadString` / `deriveToolInputPreview` / `parseAskUserQuestions` / `isAskUserQuestionTool` / `isExitPlanModeTool` / `parseExitPlanModeText` / `parseExitPlanModeFilePath` / `parseClaudePermissionRequest` / `isBackgroundTaskStart` / `taskNotificationToolUseId` / `taskNotificationTaskId` / `parseBackgroundTasks`）；`package:ai_message_core`。
- Produces: common barrel 导出 `ClaudeFamilyAgentStatusNormalizer`、`tryDecodeJsonlLine`、`appendClaudeJsonlEvent`、`parseClaudeCompatibleJsonl`、`SharedToolCallResolverKeys`、`SharedToolCallResolvers` 以及 `ai_history/` 其余公开符号。app 原 9 个路径成为 facade。

**搬入表**

| 源 | 目标 | import 改写 |
|----|------|-------------|
| `lib/services/cli/registry/capabilities/claude_family_agent_status_normalizer.dart` | `common/lib/src/claude_family/agent_status_normalizer.dart` | 7 行 `import '../../../agent_status/<x>.dart';` → `import '../agent_status/<x>.dart';` |
| `lib/services/cli/claude/capabilities/history/compatible_jsonl.dart` | `common/lib/src/claude_family/compatible_jsonl.dart` | 无 |
| `lib/services/ai_history/tool_call_categories.dart` | `common/lib/src/ai_history/tool_call_categories.dart` | 无 |
| `lib/services/ai_history/tool_call_resolvers.dart` | `common/lib/src/ai_history/tool_call_resolvers.dart` | 无（`edit_codecs/tool_args.dart` 相对路径不变） |
| `lib/services/ai_history/edit_codecs/tool_args.dart` | `common/lib/src/ai_history/edit_codecs/tool_args.dart` | 无 |
| `lib/services/ai_history/edit_codecs/str_replace_edit_hunk_codec.dart` | 同上目录 | 无 |
| `lib/services/ai_history/edit_codecs/unified_diff_edit_hunk_codec.dart` | 同上目录 | 无 |
| `lib/services/ai_history/edit_codecs/write_edit_hunk_codec.dart` | 同上目录 | 无 |
| `lib/services/cli/registry/capabilities/shared_tool_call_resolvers.dart` | `common/lib/src/ai_history/shared_tool_call_resolvers.dart` | `import '../../../ai_history/<x>.dart';` → `import '<x>.dart';`（同目录） |

- [ ] **Step 1: 写失败测试（common 侧引擎导出契约）**

创建 `client/packages/teampilot-common/test/claude_family_engine_test.dart`：

```dart
import 'package:ai_message_core/ai_message_core.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'package:test/test.dart';

void main() {
  test('parseClaudeCompatibleJsonl merges streamed partials by message.id', () {
    final messages = parseClaudeCompatibleJsonl(
      '{"type":"assistant","message":{"id":"m1","content":[{"type":"text","text":"hi"}]}}\n'
      '{"type":"assistant","message":{"id":"m1","content":[{"type":"text","text":"there"}]}}\n',
      fallbackId: () => 'f',
    );
    expect(messages, hasLength(1));
    expect(messages.first.role, AiRole.assistant);
  });

  test('ClaudeFamilyAgentStatusNormalizer maps PreToolUse to working', () {
    final event = const ClaudeFamilyAgentStatusNormalizer().normalize({
      'hook_event_name': 'PreToolUse',
      'tool_name': 'Bash',
    });
    expect(event?.state, AgentSeatAttention.working);
  });

  test('shared tool-call resolver keys are exported', () {
    expect(SharedToolCallResolverKeys.editToolNames, contains('edit'));
    expect(const SharedToolCallResolvers(), isNotNull);
  });
}
```

- [ ] **Step 2: 运行测试确认 RED**

```bash
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-common test/claude_family_engine_test.dart
```
Expected: 编译失败 —— `Undefined name: 'parseClaudeCompatibleJsonl'` / `'SharedToolCallResolvers'`。

- [ ] **Step 3: 确认 common pubspec 已有 `ai_message_core` 依赖（不要重复插入）**

`ai_message_core` 依赖在 **Task 1** 已随 `ask_user_question.dart` 一并加入（否则该文件在包内无法编译；Task 1 review 已确认这是 Table A #8 的必然结果）。本步只做校验，**不要新增第二个 `dependencies:` 键**（重复的 YAML key 会让包无法解析）：

```bash
cd /home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a/client/packages/teampilot-common && \
  grep -n -A6 "^dependencies:" pubspec.yaml
```
Expected: 恰好输出一个 `dependencies:` 块，内含：

```yaml
dependencies:
  ai_message_core:
    path: ../ai_message_core
```

若缺失（例如 Task 1 的实现路径不同），才按上面形态插入；若已存在且内容一致，**跳过写入**，只把校验输出记进 report。

- [ ] **Step 4: 搬入 9 个文件并按表改写 import**

```bash
git -C /home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a mv \
  client/lib/services/cli/registry/capabilities/claude_family_agent_status_normalizer.dart \
  client/packages/teampilot-common/lib/src/claude_family/agent_status_normalizer.dart
```
（其余 8 条同理，按上表目标路径。）

`agent_status_normalizer.dart` 的 7 行 import 逐行改为（顺序保持不变）：

```dart
import '../agent_status/agent_attention_state.dart';
import '../agent_status/agent_permission_request.dart';
import '../agent_status/agent_status_event.dart';
import '../agent_status/agent_status_tool_input.dart';
import '../agent_status/ask_user_question.dart';
import '../agent_status/background_task_latch.dart';
import '../agent_status/exit_plan_mode.dart';
```

`shared_tool_call_resolvers.dart` 的 5 行 app 相对 import 改为：

```dart
import 'edit_codecs/str_replace_edit_hunk_codec.dart';
import 'edit_codecs/unified_diff_edit_hunk_codec.dart';
import 'edit_codecs/write_edit_hunk_codec.dart';
import 'tool_call_categories.dart';
import 'tool_call_resolvers.dart';
```

- [ ] **Step 5: 建 sub-barrel 并接进 common barrel**

创建 `client/packages/teampilot-common/lib/src/ai_history/ai_history.dart`：

```dart
export 'edit_codecs/str_replace_edit_hunk_codec.dart';
export 'edit_codecs/tool_args.dart';
export 'edit_codecs/unified_diff_edit_hunk_codec.dart';
export 'edit_codecs/write_edit_hunk_codec.dart';
export 'shared_tool_call_resolvers.dart';
export 'tool_call_categories.dart';
export 'tool_call_resolvers.dart';
```

在 `client/packages/teampilot-common/lib/teampilot_common.dart` 末尾追加两行：

```dart
export 'src/ai_history/ai_history.dart';
export 'src/claude_family/agent_status_normalizer.dart';
export 'src/claude_family/compatible_jsonl.dart';
```

（即共 3 行。）

- [ ] **Step 6: app 侧 9 个文件改 facade**

按下列 `show` 列表重写（注释头固定写 `// Shared engine lives in package:teampilot_common/... (Spec 1/1B-6, §5.1).`）：

| app facade 路径 | 导出源 | `show` |
|---|---|---|
| `lib/services/cli/registry/capabilities/claude_family_agent_status_normalizer.dart` | common barrel | `ClaudeFamilyAgentStatusNormalizer` |
| `lib/services/cli/claude/capabilities/history/compatible_jsonl.dart` | common barrel | `appendClaudeJsonlEvent, parseClaudeCompatibleJsonl, tryDecodeJsonlLine` |
| `lib/services/ai_history/tool_call_categories.dart` | common barrel | 见下（Step 6 枚举） |
| `lib/services/ai_history/tool_call_resolvers.dart` | common barrel | 见下（Step 6 枚举） |
| `lib/services/ai_history/edit_codecs/tool_args.dart` | common barrel | 见下（Step 6 枚举） |
| `lib/services/ai_history/edit_codecs/str_replace_edit_hunk_codec.dart` | common barrel | 见下（Step 6 枚举） |
| `lib/services/ai_history/edit_codecs/unified_diff_edit_hunk_codec.dart` | common barrel | 见下（Step 6 枚举） |
| `lib/services/ai_history/edit_codecs/write_edit_hunk_codec.dart` | common barrel | 见下（Step 6 枚举） |
| `lib/services/cli/registry/capabilities/shared_tool_call_resolvers.dart` | common barrel | `SharedToolCallResolverKeys, SharedToolCallResolvers` |

对 `ai_history/` 那 6 个 facade，**先枚举各自原文件的顶层公开符号**再用同一形态重写：

```bash
cd /home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a/client && \
for f in tool_call_categories tool_call_resolvers edit_codecs/tool_args \
         edit_codecs/str_replace_edit_hunk_codec \
         edit_codecs/unified_diff_edit_hunk_codec \
         edit_codecs/write_edit_hunk_codec; do
  echo "--- $f"; grep -nE "^(final class|class|enum|abstract|sealed|mixin|typedef|extension|const |final |[A-Z][A-Za-z0-9_<>?, ]* [a-z][A-Za-z0-9_]*\()" \
    "packages/teampilot-common/lib/src/ai_history/$f.dart"
done
```

把每个文件的公开符号填进同形态 facade：

```dart
// Shared engine lives in package:teampilot_common/ai_history (Spec 1/1B-6, §5.1).
// Re-export keeps all existing relative imports resolving without changes.
export 'package:teampilot_common/teampilot_common.dart' show <该文件公开符号>;
```

- [ ] **Step 7: 跑测试与 analyze 确认 GREEN**

```bash
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-common
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart \
  test/services/agent_status/agent_status_normalizer_test.dart \
  test/services/agent_status/claude_permission_sticky_test.dart \
  test/services/cli/registry/capabilities/tool_call_resolvers_test.dart \
  test/services/cli/registry/capabilities/opencode_tool_call_resolvers_test.dart \
  test/services/cli/registry/capabilities/cursor_tool_call_resolvers_test.dart \
  test/services/cli/registry/capabilities/tool_call_category_mapping_test.dart \
  test/services/cli/registry/capabilities/history/line_append_test.dart \
  test/services/cli/registry/capabilities/history/claude_workflow_resolver_test.dart
cd client && flutter analyze --no-fatal-infos --no-fatal-warnings
```
Expected: common 全绿（26 + 3 = 29）；8 个 app 测试文件全绿；analyze 退出 0、`error •` 计数 0。

- [ ] **Step 8: 还原锁文件并提交**

```bash
git -C <worktree> restore client/pubspec.lock client/packages/teampilot-common/pubspec.lock
git -C <worktree> add \
  client/packages/teampilot-common/pubspec.yaml \
  client/packages/teampilot-common/lib \
  client/packages/teampilot-common/test/claude_family_engine_test.dart \
  client/lib/services/ai_history \
  client/lib/services/cli/registry/capabilities/claude_family_agent_status_normalizer.dart \
  client/lib/services/cli/registry/capabilities/shared_tool_call_resolvers.dart \
  client/lib/services/cli/claude/capabilities/history/compatible_jsonl.dart
git -C <worktree> commit -m "refactor(common): sink claude-family and ai-history shared engines"
```

---

### Task 3: `AgentFileSystem` 端口真实化 + 宿主 `Filesystem` 直接实现 + 删 `AppAgentFileSystem`

**Files:**
- Create: `client/packages/teampilot-agent-api/lib/ports.dart`
- Modify: `client/packages/teampilot-agent-api/pubspec.yaml`（+ `path`）
- Modify: `client/packages/teampilot-agent-api/lib/src/agent_ports.dart`
- Modify: `client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart`
- Modify: `client/packages/teampilot-agent-api/test/agent_ports_test.dart`
- Modify: `client/packages/teampilot-agent-api/test/agent_context_test.dart`
- Modify: `client/lib/services/io/filesystem.dart`
- Delete: `client/lib/services/cli/registry/agent_ports/app_agent_file_system.dart`
- Delete: `client/test/services/cli/app_agent_file_system_test.dart`
- Create: `client/test/services/io/filesystem_agent_port_test.dart`
- Modify: `client/packages/teampilot-agents/teampilot-agent-claude/lib/src/roster_activity_capability.dart`
- Modify: `client/packages/teampilot-agents/teampilot-agent-claude/test/roster_activity_capability_test.dart`
- Modify: `client/packages/teampilot-agents/teampilot-agent-claude/test/claude_agent_definition_test.dart`
- Modify: `client/test/services/cli/agent_registration_test.dart`

**Interfaces:**
- Consumes: `package:path`；Task 1/2 不影响本 Task。
- Produces: `package:teampilot_agent_api/ports.dart`（零 Flutter 入口，导出 `src/agent_ports.dart`）；`AgentFileSystem` 新契约
  ```dart
  p.Context get pathContext;
  Future<AgentFileStat> stat(String path);
  Future<String?> readString(String path);
  Future<List<int>?> readBytes(String path);
  Future<List<AgentDirEntry>> listDir(String path);
  ```
  `AgentFileStat`（`exists` / `isFile` / `isDirectory` / `size` / `mtime`，接口）、`AgentDirEntry`（`name` / `isDirectory`，接口）。`joinAll` **删除**（由 `pathContext.join` 取代）。app：`Filesystem implements AgentFileSystem`、`FsStat implements AgentFileStat`、`FsDirEntry implements AgentDirEntry`。

**为什么换成"宿主类型实现端口"而不是继续用 adapter 投影**：`AppAgentFileSystem` 每次 `stat` 都新建一个 `AgentFileStat` 拷贝，`listDir` 要为每个 entry 建对象；history 引擎一次 locate 就有 40+ 次 `stat` 与多次目录扫描。让 `FsStat`/`FsDirEntry` 直接 `implements` 端口接口，宿主类型本身就是端口实现（这正是 §5.3 的 ports/adapters 定义），零拷贝、零 adapter、`ctx.fs` 可以直接当端口实参传。`AppAgentFileSystem` 在 lib 里除自身测试外**零引用**（`grep -rn "AppAgentFileSystem" lib test` 实测只剩定义 + 自测），删除不损失任何生产路径。

- [ ] **Step 1: 写失败测试（api 端口契约 + 宿主实现契约）**

改写 `client/packages/teampilot-agent-api/test/agent_ports_test.dart` 的 `AgentFileStat` 用例为：

```dart
  test('AgentFileStat projects kind, size and mtime', () {
    final mtime = DateTime.utc(2026, 1, 2, 3, 4);
    final present = _FakeStat(
      exists: true,
      isFile: true,
      size: 12,
      mtime: mtime,
    );
    final missing = _FakeStat(exists: false);
    expect(present.exists, isTrue);
    expect(present.isFile, isTrue);
    expect(present.isDirectory, isFalse);
    expect(present.size, 12);
    expect(present.mtime, mtime);
    expect(missing.exists, isFalse);
  });

  test('AgentFileSystem declares the five host operations', () {
    final fs = _FakeFileSystem();
    expect(fs.pathContext.separator, '/');
    expect(fs.listDir('/x'), completion(isEmpty));
  });
```

并在文件末尾追加：

```dart
final class _FakeStat implements AgentFileStat {
  const _FakeStat({
    required this.exists,
    this.isFile = false,
    this.isDirectory = false,
    this.size,
    this.mtime,
  });

  @override
  final bool exists;
  @override
  final bool isFile;
  @override
  final bool isDirectory;
  @override
  final int? size;
  @override
  final DateTime? mtime;
}

final class _FakeFileSystem implements AgentFileSystem {
  @override
  p.Context get pathContext => p.posix;
  @override
  Future<AgentFileStat> stat(String path) async => const _FakeStat(exists: false);
  @override
  Future<String?> readString(String path) async => null;
  @override
  Future<List<int>?> readBytes(String path) async => null;
  @override
  Future<List<AgentDirEntry>> listDir(String path) async => const [];
}
```

并在 import 区加 `import 'package:path/path.dart' as p;`。

同 Task 创建 `client/test/services/io/filesystem_agent_port_test.dart`（宿主实现端口的行为契约）：

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot_agent_api/ports.dart';
import 'package:teampilot/services/io/filesystem.dart';

void main() {
  test('app Filesystem satisfies the api AgentFileSystem port', () {
    final AgentFileSystem port = _FakeFilesystem();
    expect(identical(port.pathContext, p.posix), isTrue);
  });

  test('FsStat satisfies AgentFileStat without copying', () {
    final mtime = DateTime.utc(2026);
    final AgentFileStat port = FsStat(
      kind: FsEntityKind.file,
      size: 7,
      mtime: mtime,
    );
    expect(port.exists, isTrue);
    expect(port.isFile, isTrue);
    expect(port.isDirectory, isFalse);
    expect(port.size, 7);
    expect(port.mtime, mtime);
  });

  test('FsDirEntry satisfies AgentDirEntry', () {
    const AgentDirEntry port = FsDirEntry(name: 'a.jsonl', isDirectory: false);
    expect(port.name, 'a.jsonl');
    expect(port.isDirectory, isFalse);
  });

  test('notFound stat reports exists=false', () {
    final AgentFileStat port = const FsStat(kind: FsEntityKind.notFound);
    expect(port.exists, isFalse);
  });
}

final class _FakeFilesystem implements Filesystem {
  @override
  p.Context get pathContext => p.posix;
  @override
  Future<FsStat> stat(String path) async =>
      const FsStat(kind: FsEntityKind.notFound);
  @override
  Future<String?> readString(String path) async => null;
  @override
  Future<List<int>?> readBytes(String path) async => null;
  @override
  Future<List<FsDirEntry>> listDir(String path) async => const [];
  @override
  bool get isRemote => false;
  @override
  Future<void> ensureDir(String path) async {}
  @override
  Future<void> removeRecursive(String path) async {}
  @override
  Future<void> rename(String from, String to) async {}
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
  Future<bool> createSymlink({
    required String target,
    required String linkPath,
  }) async => false;
  @override
  Future<String?> readSymlinkTarget(String linkPath) async => null;
  @override
  Future<String?> resolveSymlink(String path) async => null;
  @override
  Future<void> copyTree({
    required String source,
    required String destination,
  }) async {}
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

- [ ] **Step 2: 运行测试确认 RED**

```bash
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agent-api test/agent_ports_test.dart
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart test/services/io/filesystem_agent_port_test.dart
```
Expected: 两条都编译失败 —— api 侧 `AgentFileStat` 仍是 `final class`（无 `isFile`/`isDirectory`/`size`、不能 `implements`）、`AgentFileSystem` 无 `pathContext`/`readBytes`/`listDir`；app 侧 `Filesystem` 未 `implements AgentFileSystem`、`package:teampilot_agent_api/ports.dart` 不存在。

- [ ] **Step 3: api pubspec 加 `path`，新建零 Flutter 入口 `ports.dart`**

`client/packages/teampilot-agent-api/pubspec.yaml` 的 `dependencies:` 块改为：

```yaml
dependencies:
  flutter:
    sdk: flutter
  path: ^1.9.0
  teampilot_common:
    path: ../teampilot-common
```

创建 `client/packages/teampilot-agent-api/lib/ports.dart`：

```dart
// Flutter-free port contracts. Pure-Dart host code (`services/io/filesystem.dart`,
// isolate workers) must import this entry point instead of the main barrel, so a
// port type never drags `package:flutter/widgets.dart` into a background isolate.
export 'src/agent_ports.dart';
```

- [ ] **Step 4: 重写 `src/agent_ports.dart` 里的文件系统端口**

把 `client/packages/teampilot-agent-api/lib/src/agent_ports.dart` 开头改成：

```dart
import 'package:path/path.dart' as p;
import 'package:teampilot_common/teampilot_common.dart';
```

并把 `AgentFileSystem` / `AgentFileStat` 两段替换为：

```dart
/// Host filesystem surface shared agent code needs.
///
/// Declared from the real call sites in the history locator / cache-token
/// engine (Spec 1/1B-6). The app's `Filesystem` implements this interface
/// directly, so a host filesystem instance *is* the port implementation and no
/// adapter or per-call copying is needed.
abstract interface class AgentFileSystem {
  /// `Filesystem.pathContext`: local POSIX or Windows path semantics.
  p.Context get pathContext;

  Future<AgentFileStat> stat(String path);

  Future<String?> readString(String path);

  Future<List<int>?> readBytes(String path);

  Future<List<AgentDirEntry>> listDir(String path);
}

/// Read-only projection of a host stat result.
///
/// Implemented by the host's own stat type (`FsStat`), so reading a stat never
/// allocates or copies fields.
abstract interface class AgentFileStat {
  bool get exists;
  bool get isFile;
  bool get isDirectory;
  int? get size;
  DateTime? get mtime;
}

/// Read-only projection of a host directory entry.
///
/// Implemented by the host's own entry type (`FsDirEntry`).
abstract interface class AgentDirEntry {
  String get name;
  bool get isDirectory;
}
```

`teampilot_agent_api.dart` barrel 不需要改（它已 `export 'src/agent_ports.dart';`，`ports.dart` 是独立入口）。

- [ ] **Step 5: app `Filesystem` 实现端口**

`client/lib/services/io/filesystem.dart` 顶部 import 区改为：

```dart
import 'package:path/path.dart' as p;
import 'package:teampilot_agent_api/ports.dart';
```

`FsStat` 声明改为：

```dart
class FsStat implements AgentFileStat {
```

`FsDirEntry` 声明改为：

```dart
class FsDirEntry implements AgentDirEntry {
```

`Filesystem` 声明改为：

```dart
abstract interface class Filesystem implements AgentFileSystem {
```

其余成员一行不改（`pathContext` / `stat` / `readString` / `readBytes` / `listDir` 均已存在且返回类型是端口的子类型）。

- [ ] **Step 6: 删 `AppAgentFileSystem`，同步 agent 包与测试 stub**

```bash
git -C <worktree> rm client/lib/services/cli/registry/agent_ports/app_agent_file_system.dart
git -C <worktree> rm client/test/services/cli/app_agent_file_system_test.dart
```

`client/packages/teampilot-agents/teampilot-agent-claude/lib/src/roster_activity_capability.dart` 第 23 行：

```dart
    return fs.joinAll([claudeConfigDir, 'teams', safe, 'config.json']);
```
改为
```dart
    return fs.pathContext.join(claudeConfigDir, 'teams', safe, 'config.json');
```

`client/packages/teampilot-agent-claude/test/roster_activity_capability_test.dart` 顶部加 `import 'package:path/path.dart' as p;`，并把文件末尾的 `_FakeAgentFileSystem` 换成：

```dart
final class _FakeAgentFileSystem implements AgentFileSystem {
  final Map<String, String> files = {};

  @override
  p.Context get pathContext => p.posix;

  @override
  Future<AgentFileStat> stat(String path) async => _Stat(
    exists: files.containsKey(path),
    mtime: files.containsKey(path) ? DateTime.utc(2026) : null,
  );

  @override
  Future<String?> readString(String path) async => files[path];

  @override
  Future<List<int>?> readBytes(String path) async => null;

  @override
  Future<List<AgentDirEntry>> listDir(String path) async => const [];
}

final class _Stat implements AgentFileStat {
  const _Stat({required this.exists, this.mtime});

  @override
  final bool exists;
  @override
  bool get isFile => exists;
  @override
  bool get isDirectory => false;
  @override
  int? get size => null;
  @override
  final DateTime? mtime;
}
```

`client/packages/teampilot-agent-claude/test/claude_agent_definition_test.dart` 的 `_Stub`：把 `joinAll` 换成 `pathContext`，`stat` 换成新形态，并补 `readBytes` / `listDir`：

```dart
  @override
  p.Context get pathContext => p.posix;
  @override
  Future<AgentFileStat> stat(String path) async => _StubStat();
  @override
  Future<String?> readString(String path) async => null;
  @override
  Future<List<int>?> readBytes(String path) async => null;
  @override
  Future<List<AgentDirEntry>> listDir(String path) async => const [];
```

文件末尾追加：

```dart
final class _StubStat implements AgentFileStat {
  @override
  bool get exists => false;
  @override
  bool get isFile => false;
  @override
  bool get isDirectory => false;
  @override
  int? get size => null;
  @override
  DateTime? get mtime => null;
}
```
（并在 import 区加 `import 'package:path/path.dart' as p;`。）

`client/packages/teampilot-agent-api/test/agent_context_test.dart` 的 `_NoopFileSystem` 换成：

```dart
final class _NoopFileSystem implements AgentFileSystem {
  @override
  p.Context get pathContext => p.posix;
  @override
  Future<AgentFileStat> stat(String path) async => const _NoopStat();
  @override
  Future<String?> readString(String path) async => null;
  @override
  Future<List<int>?> readBytes(String path) async => null;
  @override
  Future<List<AgentDirEntry>> listDir(String path) async => const [];
}

final class _NoopStat implements AgentFileStat {
  const _NoopStat();
  @override
  bool get exists => false;
  @override
  bool get isFile => false;
  @override
  bool get isDirectory => false;
  @override
  int? get size => null;
  @override
  DateTime? get mtime => null;
}
```
（并加 `import 'package:path/path.dart' as p;`。）

`client/test/services/cli/agent_registration_test.dart` 的 `_Stub`：`joinAll` → `pathContext`（同上），`stat` 改为返回带 `exists`/`mtime` 的 fake，补 `readBytes` / `listDir`；文件末尾追加 `_StubStat`（同上 `_Stat` 形态）。

- [ ] **Step 7: 跑测试与 analyze 确认 GREEN**

```bash
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agent-api
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agent-claude
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart \
  test/services/io/filesystem_agent_port_test.dart \
  test/services/io/local_filesystem_test.dart \
  test/services/io/wsl_filesystem_stat_test.dart \
  test/services/cli/agent_registration_test.dart
cd client && flutter analyze --no-fatal-infos --no-fatal-warnings
```
Expected: api 全绿（21 + 1 新 = 22 计数可能变化，以 `All tests passed!` 为准）；claude 全绿（5）；app 4 文件全绿；analyze 退出 0、`error •` 计数 0。

- [ ] **Step 8: 还原锁文件并提交**

```bash
git -C <worktree> restore client/pubspec.lock client/packages/teampilot-agent-api/pubspec.lock
git -C <worktree> add \
  client/packages/teampilot-agent-api/pubspec.yaml \
  client/packages/teampilot-agent-api/lib \
  client/packages/teampilot-agent-api/test/agent_ports_test.dart \
  client/packages/teampilot-agent-api/test/agent_context_test.dart \
  client/packages/teampilot-agents/teampilot-agent-claude/lib/src/roster_activity_capability.dart \
  client/packages/teampilot-agents/teampilot-agent-claude/test \
  client/lib/services/io/filesystem.dart \
  client/test/services/io/filesystem_agent_port_test.dart \
  client/test/services/cli/agent_registration_test.dart
git -C <worktree> commit -m "feat(api): realize AgentFileSystem from host call sites; Filesystem implements the port"
```

- [ ] **Step 9: 确认删除生效（同 Task 提交内）**

```bash
git -C <worktree> status --short | grep -E "app_agent_file_system" || echo "no residual adapter files"
```
Expected: 输出 `no residual adapter files`（两个文件已 `git rm`，且 `grep -rn "AppAgentFileSystem" client/lib client/test` 无结果）。

---

### Task 4: history 定位基建 3 文件 → api（端口消费者写实）

**Files:**
- Verify (do not modify): `client/packages/teampilot-agent-api/pubspec.yaml`（只应有 Task 3 的 `path`；本 Task 不加 `ai_message_core`，见 Step 3）
- Create: `client/packages/teampilot-agent-api/lib/src/history/pinned_transcript_probe.dart`
- Create: `client/packages/teampilot-agent-api/lib/src/history/ai_history_cache_token.dart`
- Create: `client/packages/teampilot-agent-api/lib/src/history/ai_history_watch_meta.dart`
- Modify: `client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart`
- Create: `client/packages/teampilot-agent-api/test/history/pinned_transcript_probe_test.dart`
- Create: `client/packages/teampilot-agent-api/test/history/ai_history_cache_token_test.dart`
- Modify（→ facade）：`client/lib/services/cli/registry/capabilities/resume/pinned_transcript_probe.dart`、`client/lib/services/chat/conversation/history/ai_history_cache_token.dart`、`client/lib/services/chat/conversation/history/ai_history_watch_meta.dart`

**Interfaces:**
- Consumes: Task 3 的 `AgentFileSystem`（`pathContext` / `stat` / `readBytes` / `listDir`）、`AgentFileStat`（`isFile` / `isDirectory` / `size` / `mtime`）、`AgentDirEntry`。
- Produces: api barrel 导出 `probePinnedTranscript`、`pinnedTranscriptExists`、`PinnedTranscriptProbeResult`、`aiHistoryPathCacheToken`、`aiHistoryPathLiveCacheToken`、`aiHistoryTxtDirCacheFingerprint`、`AiHistoryWatchMeta`。app 原 3 个路径成为 facade；**`SessionHistoryContext` 不动**（本 Task 的三个函数都直接收 `fs` 参数，不是 `ctx`）。

- [ ] **Step 1: 写失败测试（api 侧端口消费行为）**

创建 `client/packages/teampilot-agent-api/test/history/pinned_transcript_probe_test.dart`：

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  test('probePinnedTranscript picks the fullest bucket and prefers pinned ties',
      () async {
    final fs = _FakeFs()
      ..dirs.addAll(['/root/projects', '/root/projects/a', '/root/projects/b'])
      ..files['/root/projects/a/s1.jsonl'] = 10
      ..files['/root/projects/b/s1.jsonl'] = 40;

    final result = await probePinnedTranscript(
      fs: fs,
      toolRoots: const ['/root'],
      sessionId: 's1',
      bucket: 'a',
      layoutSegments: const ['projects'],
      matchDirectories: false,
    );
    expect(result.exists, isTrue);
    expect(result.matchedPath, '/root/projects/b/s1.jsonl');
  });

  test('probePinnedTranscript reports absence for a missing id', () async {
    final fs = _FakeFs()..dirs.addAll(['/root/projects']);
    expect(
      await probePinnedTranscript(
        fs: fs,
        toolRoots: const ['/root'],
        sessionId: 'nope',
        bucket: 'a',
        layoutSegments: const ['projects'],
      ),
      isA<PinnedTranscriptProbeResult>().having((r) => r.exists, 'exists', false),
    );
  });
}

final class _FakeFs implements AgentFileSystem {
  final Set<String> dirs = {};
  final Map<String, int> files = {};

  @override
  p.Context get pathContext => p.posix;

  @override
  Future<AgentFileStat> stat(String path) async => _Stat(
    exists: dirs.contains(path) || files.containsKey(path),
    isDirectory: dirs.contains(path),
    isFile: files.containsKey(path),
    size: files[path],
  );

  @override
  Future<List<AgentDirEntry>> listDir(String path) async => [
    for (final d in dirs)
      if (p.posix.dirname(d) == path)
        _Entry(name: p.posix.basename(d), isDirectory: true),
    for (final f in files.keys)
      if (p.posix.dirname(f) == path)
        _Entry(name: p.posix.basename(f), isDirectory: false),
  ];

  @override
  Future<String?> readString(String path) async => null;

  @override
  Future<List<int>?> readBytes(String path) async => null;
}

final class _Stat implements AgentFileStat {
  const _Stat({
    required this.exists,
    this.isDirectory = false,
    this.isFile = false,
    this.size,
  });
  @override
  final bool exists;
  @override
  final bool isDirectory;
  @override
  final bool isFile;
  @override
  final int? size;
  @override
  DateTime? get mtime => null;
}

final class _Entry implements AgentDirEntry {
  const _Entry({required this.name, required this.isDirectory});
  @override
  final String name;
  @override
  final bool isDirectory;
}
```

创建 `client/packages/teampilot-agent-api/test/history/ai_history_cache_token_test.dart`：

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  test('aiHistoryPathCacheToken encodes path|mtime|byteLength', () async {
    final fs = _FakeFs();
    final token = await aiHistoryPathCacheToken(
      fs: fs,
      path: '/root/s1.jsonl',
      byteLength: 42,
    );
    expect(token, '/root/s1.jsonl|2026-01-02T03:04:00.000Z|42');
  });

  test('aiHistoryPathLiveCacheToken returns null when size is unknown',
      () async {
    final fs = _FakeFs()..size = null;
    expect(
      await aiHistoryPathLiveCacheToken(fs: fs, path: '/root/s1.jsonl'),
      isNull,
    );
  });

  test('aiHistoryTxtDirCacheFingerprint is the sentinel for a missing dir',
      () async {
    final fs = _FakeFs()..dirExists = false;
    expect(
      await aiHistoryTxtDirCacheFingerprint(fs: fs, dir: '/root/terminals'),
      'terminals:empty',
    );
  });
}

final class _FakeFs implements AgentFileSystem {
  bool dirExists = true;
  int? size = 42;

  @override
  p.Context get pathContext => p.posix;

  @override
  Future<AgentFileStat> stat(String path) async => _Stat(
    exists: dirExists,
    isDirectory: dirExists,
    isFile: !dirExists,
    size: size,
  );

  @override
  Future<List<AgentDirEntry>> listDir(String path) async => const [];

  @override
  Future<String?> readString(String path) async => null;

  @override
  Future<List<int>?> readBytes(String path) async => null;
}

final class _Stat implements AgentFileStat {
  const _Stat({
    required this.exists,
    required this.isDirectory,
    required this.isFile,
    this.size,
  });
  @override
  final bool exists;
  @override
  final bool isDirectory;
  @override
  final bool isFile;
  @override
  final int? size;
  @override
  DateTime? get mtime => DateTime.utc(2026, 1, 2, 3, 4);
}
```

- [ ] **Step 2: 运行测试确认 RED**

```bash
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agent-api test/history
```
Expected: 编译失败 —— `Undefined name: 'probePinnedTranscript'` / `'aiHistoryPathCacheToken'`。

- [ ] **Step 3: 不要给 api 加 `ai_message_core`（本 Task 的三个文件都不 import 它）**

本 Task 搬入的 `pinned_transcript_probe.dart` / `ai_history_cache_token.dart` / `ai_history_watch_meta.dart` 只依赖 `package:path` 与端口类型，**没有一个 import `package:ai_message_core`**。因此 api 的 `pubspec.yaml` 在本 Task **保持只新增 `path`**（Task 3 已加）。未使用的依赖会让已提交的 `pubspec.lock` 与 pubspec 不一致（lock 按环境规则被 restore），且没有任何收益——`ai_message_core` 应等到「第一个真正 import 它的能力引擎」那个 Task 再加。

校验（应输出 `ai_message_core` 为空）：

```bash
cd /home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a/client/packages/teampilot-agent-api && \
  grep -rn "ai_message_core" lib pubspec.yaml || echo "no ai_message_core reference (expected)"
```

- [ ] **Step 4: 搬入 3 个文件并把 `Filesystem` 换成 `AgentFileSystem`**

```bash
git -C <worktree> mv client/lib/services/cli/registry/capabilities/resume/pinned_transcript_probe.dart \
  client/packages/teampilot-agent-api/lib/src/history/pinned_transcript_probe.dart
git -C <worktree> mv client/lib/services/chat/conversation/history/ai_history_cache_token.dart \
  client/packages/teampilot-agent-api/lib/src/history/ai_history_cache_token.dart
git -C <worktree> mv client/lib/services/chat/conversation/history/ai_history_watch_meta.dart \
  client/packages/teampilot-agent-api/lib/src/history/ai_history_watch_meta.dart
```

三处签名/import 改动：

1. `pinned_transcript_probe.dart`：删 `import '../../../../io/filesystem.dart';`，加 `import '../agent_ports.dart';`；`probePinnedTranscript` / `_scanLayoutBuckets` / `pinnedTranscriptExists` 的 `required Filesystem fs` → `required AgentFileSystem fs`（三处）。
2. `ai_history_cache_token.dart`：删 `import '../../../io/filesystem.dart';`，加 `import '../agent_ports.dart';`；`aiHistoryPathCacheToken` / `aiHistoryPathLiveCacheToken` / `aiHistoryTxtDirCacheFingerprint` 的 `required Filesystem fs` → `required AgentFileSystem fs`（三处）。
3. `ai_history_watch_meta.dart`：零 import，仅搬路径；唯一的 `[locate]` 方括号引用改为反引号（api 库作用域内不可解析），除此之外内容不动。

- [ ] **Step 5: barrel 追加 export**

`client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart` 末尾追加：

```dart
export 'src/history/ai_history_cache_token.dart';
export 'src/history/ai_history_watch_meta.dart';
export 'src/history/pinned_transcript_probe.dart';
```

- [ ] **Step 6: app 侧 3 个文件改 facade**

```dart
// Locator moved to package:teampilot_agent_api (Spec 1/1B-6, §5.2 engine).
// Re-export keeps resume/history call sites resolving without changes.
export 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show PinnedTranscriptProbeResult, probePinnedTranscript, pinnedTranscriptExists;
```

```dart
// Locator moved to package:teampilot_agent_api (Spec 1/1B-6, §5.2 engine).
// Re-export keeps history cache-token call sites resolving without changes.
export 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show
        aiHistoryPathCacheToken,
        aiHistoryPathLiveCacheToken,
        aiHistoryTxtDirCacheFingerprint;
```

```dart
// Locator moved to package:teampilot_agent_api (Spec 1/1B-6, §5.2 engine).
// Re-export keeps history watch-meta call sites resolving without changes.
export 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show AiHistoryWatchMeta;
```

- [ ] **Step 7: 跑测试与 analyze 确认 GREEN**

```bash
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agent-api
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart \
  test/services/cli/registry/capabilities/resume/pinned_transcript_probe_test.dart \
  test/services/chat/session/ai_history_watch_meta_test.dart \
  test/services/chat/session/ai_history_loader_test.dart \
  test/services/cli/resume/session_resume_strategy_test.dart
cd client && flutter analyze --no-fatal-infos --no-fatal-warnings
```
Expected: api 全绿；4 个 app 测试文件全绿；analyze 退出 0、`error •` 计数 0。

- [ ] **Step 8: 还原锁文件并提交**

```bash
git -C <worktree> restore client/pubspec.lock client/packages/teampilot-agent-api/pubspec.lock
git -C <worktree> add \
  client/packages/teampilot-agent-api/pubspec.yaml \
  client/packages/teampilot-agent-api/lib \
  client/packages/teampilot-agent-api/test/history \
  client/lib/services/cli/registry/capabilities/resume/pinned_transcript_probe.dart \
  client/lib/services/chat/conversation/history/ai_history_cache_token.dart \
  client/lib/services/chat/conversation/history/ai_history_watch_meta.dart
git -C <worktree> commit -m "feat(api): move history locator/cache-token engine behind the filesystem port"
```

---

### Task 5: 能力契约 10 文件 → api（零 `Filesystem` 形参的那批）

**Files:**
- Create: `client/packages/teampilot-agent-api/lib/src/capabilities/chat_interaction_capability.dart`
- Create: `client/packages/teampilot-agent-api/lib/src/capabilities/cli_launch_security_capability.dart`
- Create: `client/packages/teampilot-agent-api/lib/src/capabilities/terminal_behavior_capability.dart`
- Create: `client/packages/teampilot-agent-api/lib/src/terminal/{fullscreen_cr_ack_config,fullscreen_input_readiness,path_reference_formatter}.dart`
- Create: `client/packages/teampilot-agent-api/lib/src/launch/{cli_launch_arg_contribution,cli_headless_launch_context,cli_headless_launch_arg_provider,cli_headless_launch_constraint}.dart`
- Modify: `client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart`
- Create: `client/packages/teampilot-agent-api/test/terminal_behavior_capability_test.dart`
- Modify（→ facade）：10 个 app 原路径

**Interfaces:**
- Consumes: Task 1 的 `AgentStatusEvent`（common）、既有 `LaunchSecurityPolicy`（common）、`AgentCapability`。
- Produces: api barrel 导出 `ChatInteractionCapability`、`AskUserAnswerKind`、`ExitPlanApprovalKind`、`CliLaunchSecurityCapability`、`FullAccessOnlyCliLaunchSecurityCapability`、`AcpAskFullAccessCliLaunchSecurityCapability`、`TerminalBehaviorCapability`、`TerminalPathDropBehavior`、`TerminalPathDropMode`、`TurnInterruptPlan`、`CtrlCTurnInterrupt`、`FullscreenCrAckStrategy`、`FullscreenCrAckConfig`、`FullscreenInputReadiness`、`FullscreenInputSurfaceWatch`、`isTerminalInputSurfaceReady`、`PathQuoting`、`PathReferenceFormatter`、`LaunchArgPhase`、`CliLaunchArgContribution`、`CliHeadlessLaunchContext`、`CliHeadlessLaunchArgProvider`、`CliHeadlessLaunchConstraint`。app 原 10 个路径成为 facade；**9 个 CLI 的 `implements` 实现与所有调用点一行不改**（本 Task 不动任何形参类型）。

- [ ] **Step 1: 写失败测试（api 侧契约导出）**

创建 `client/packages/teampilot-agent-api/test/terminal_behavior_capability_test.dart`：

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

void main() {
  test('TerminalBehaviorCapability is an AgentCapability', () {
    expect(_Terminal(), isA<AgentCapability>());
  });

  test('PathReferenceFormatter quotes only when needed', () {
    const formatter = PathReferenceFormatter();
    expect(formatter.format('/a/b.dart', PathQuoting.posixQuoteIfNeeded), '/a/b.dart');
    expect(
      formatter.format('/a b/c.dart', PathQuoting.posixQuoteIfNeeded),
      "'/a b/c.dart'",
    );
    expect(formatter.format('/a b', PathQuoting.none), '/a b');
  });

  test('LaunchArgPhase keeps its declaration order', () {
    expect(LaunchArgPhase.values.first, LaunchArgPhase.command);
    expect(LaunchArgPhase.values.last, LaunchArgPhase.user);
  });

  test('CliHeadlessLaunchContext defaults to full access and no stdin', () {
    const context = CliHeadlessLaunchContext(
      prompt: 'p',
      model: 'm',
      effort: 'high',
      configDir: '/cfg',
    );
    expect(context.securityPolicy, LaunchSecurityPolicy.fullAccess);
    expect(context.promptViaStdin, isFalse);
  });
}

final class _Terminal implements TerminalBehaviorCapability {
  @override
  bool get supportsTurnInterrupt => true;
  @override
  TurnInterruptPlan get interruptPlan =>
      const TurnInterruptPlan(steps: ['\x03']);
  @override
  bool get usesFullScreenInput => true;
  @override
  Duration get fullScreenPasteSettleDelay => const Duration(milliseconds: 10);
  @override
  bool get usesGridPasteAck => true;
  @override
  bool get usesHookSubmitAck => true;
  @override
  bool get usesPasteBaseline => false;
  @override
  int get pasteZoneBottomPad => 0;
  @override
  TerminalPathDropBehavior get pathDropBehavior =>
      TerminalPathDropBehavior.defaultFor(usesFullScreenInput: true);
  @override
  FullscreenCrAckStrategy get fullscreenCrAckStrategy =>
      FullscreenCrAckStrategy.anchorCellClears;
  @override
  bool get mentionAutocompletePopup => true;
  @override
  FullscreenInputReadiness get inputReadiness =>
      FullscreenInputReadiness.bootFrameOnly;
  @override
  Duration get startupDeadline => const Duration(seconds: 15);
}
```

- [ ] **Step 2: 运行测试确认 RED**

```bash
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agent-api test/terminal_behavior_capability_test.dart
```
Expected: 编译失败 —— `Undefined name: 'TerminalBehaviorCapability'` / `'PathReferenceFormatter'` / `'LaunchArgPhase'`。

- [ ] **Step 3: 搬入 10 个文件并按表改写 import / `CliCapability`**

| 源（`client/lib/`） | 目标（`client/packages/teampilot-agent-api/lib/src/`） | import + 标记改写 |
|---|---|---|
| `services/cli/registry/capabilities/chat_interaction_capability.dart` | `capabilities/chat_interaction_capability.dart` | `import '../../../agent_status/agent_status_event.dart';` → `import 'package:teampilot_common/teampilot_common.dart';`；`import '../cli_capability.dart';` → `import '../agent_capability.dart';`；`implements CliCapability` → `implements AgentCapability` |
| `services/cli/registry/capabilities/cli_launch_security_capability.dart` | `capabilities/cli_launch_security_capability.dart` | 删 `import '../../../../models/launch_security_policy.dart';`，加 `import 'package:teampilot_common/teampilot_common.dart';`；`../cli_capability.dart` → `../agent_capability.dart`；两处 `implements CliLaunchSecurityCapability` 不变 |
| `services/cli/registry/capabilities/terminal_behavior_capability.dart` | `capabilities/terminal_behavior_capability.dart` | `import '../../../workspace_dnd/path_reference_formatter.dart';` → `import '../terminal/path_reference_formatter.dart';`；`import '../../../chat/runtime/pty/fullscreen_cr_ack_config.dart';` → `import '../terminal/fullscreen_cr_ack_config.dart';`；`import '../../../chat/runtime/pty/fullscreen_input_readiness.dart';` → `import '../terminal/fullscreen_input_readiness.dart';`；`../cli_capability.dart` → `../agent_capability.dart`；两处 `implements CliCapability` → `implements AgentCapability` |
| `services/chat/runtime/pty/fullscreen_cr_ack_config.dart` | `terminal/fullscreen_cr_ack_config.dart` | 无 |
| `services/chat/runtime/pty/fullscreen_input_readiness.dart` | `terminal/fullscreen_input_readiness.dart` | 无 |
| `services/workspace_dnd/path_reference_formatter.dart` | `terminal/path_reference_formatter.dart` | 无 |
| `services/cli/registry/launch/cli_launch_arg_contribution.dart` | `launch/cli_launch_arg_contribution.dart` | `import 'package:meta/meta.dart';` → `import 'package:flutter/foundation.dart' show immutable;`（api 的 pubspec 只声明 `flutter` / `path` / `teampilot_common`，不声明 `meta`；`@immutable` 语义不变，且不新增依赖） |
| `services/cli/registry/launch/cli_headless_launch_context.dart` | `launch/cli_headless_launch_context.dart` | 删 `import '../../../../models/launch_security_policy.dart';`，加 `import 'package:teampilot_common/teampilot_common.dart';` |
| `services/cli/registry/launch/cli_headless_launch_arg_provider.dart` | `launch/cli_headless_launch_arg_provider.dart` | `import '../cli_capability.dart';` → `import '../agent_capability.dart';`；`implements CliCapability` → `implements AgentCapability` |
| `services/cli/registry/launch/cli_headless_launch_constraint.dart` | `launch/cli_headless_launch_constraint.dart` | 同上一行 |

`chat_interaction_capability.dart` 的 doc 里 `[AgentStatusNormalizer]` / `[ClaudeFamilyAgentStatusNormalizer]` 方括号引用必须改成反引号纯文本（这两个符号在 api 库作用域内不可解析，方括号会悬空）：

```dart
/// Each CLI implements its own payload grammar in its own directory
/// (claude/codex/flashskyai share the same claude-family normalizer); the
/// shared normalizer facade only looks this capability up.
```

- [ ] **Step 4: barrel 追加 export（10 条）**

`client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart` 末尾追加：

```dart
export 'src/capabilities/chat_interaction_capability.dart';
export 'src/capabilities/cli_launch_security_capability.dart';
export 'src/capabilities/terminal_behavior_capability.dart';
export 'src/launch/cli_headless_launch_arg_provider.dart';
export 'src/launch/cli_headless_launch_constraint.dart';
export 'src/launch/cli_headless_launch_context.dart';
export 'src/launch/cli_launch_arg_contribution.dart';
export 'src/terminal/fullscreen_cr_ack_config.dart';
export 'src/terminal/fullscreen_input_readiness.dart';
export 'src/terminal/path_reference_formatter.dart';
```

- [ ] **Step 5: app 侧 10 个文件改 facade**

形态同上，`show` 列表如下（按原文件顶层公开符号实测）：

| app facade 路径 | `show` |
|---|---|
| `lib/services/cli/registry/capabilities/chat_interaction_capability.dart` | `AskUserAnswerKind, ChatInteractionCapability, ExitPlanApprovalKind` |
| `lib/services/cli/registry/capabilities/cli_launch_security_capability.dart` | `AcpAskFullAccessCliLaunchSecurityCapability, CliLaunchSecurityCapability, FullAccessOnlyCliLaunchSecurityCapability` |
| `lib/services/cli/registry/capabilities/terminal_behavior_capability.dart` | `CtrlCTurnInterrupt, TerminalBehaviorCapability, TerminalPathDropBehavior, TerminalPathDropMode, TurnInterruptPlan` |
| `lib/services/chat/runtime/pty/fullscreen_cr_ack_config.dart` | `FullscreenCrAckConfig, FullscreenCrAckStrategy` |
| `lib/services/chat/runtime/pty/fullscreen_input_readiness.dart` | `FullscreenInputReadiness, FullscreenInputSurfaceWatch, isTerminalInputSurfaceReady` |
| `lib/services/workspace_dnd/path_reference_formatter.dart` | `PathQuoting, PathReferenceFormatter` |
| `lib/services/cli/registry/launch/cli_launch_arg_contribution.dart` | `CliLaunchArgContribution, LaunchArgPhase` |
| `lib/services/cli/registry/launch/cli_headless_launch_context.dart` | `CliHeadlessLaunchContext` |
| `lib/services/cli/registry/launch/cli_headless_launch_arg_provider.dart` | `CliHeadlessLaunchArgProvider` |
| `lib/services/cli/registry/launch/cli_headless_launch_constraint.dart` | `CliHeadlessLaunchConstraint` |

- [ ] **Step 6: 跑测试与 analyze 确认 GREEN**

```bash
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agent-api
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart \
  test/services/agent_status/ask_user_question_policy_test.dart \
  test/services/agent_status/cursor_title_attention_test.dart \
  test/services/terminal/fullscreen_input_readiness_test.dart \
  test/services/terminal/fullscreen_pty_automation_test.dart \
  test/services/terminal/fullscreen_pty_submission_machine_test.dart \
  test/services/workspace_dnd/path_reference_formatter_test.dart \
  test/services/cli/opencode_launch_capabilities_test.dart \
  test/services/cli/cursor_launch_capabilities_test.dart \
  test/services/cli/codex/codex_terminal_behavior_test.dart \
  test/services/cli/registry/capabilities/opencode_terminal_behavior_test.dart
cd client && flutter analyze --no-fatal-infos --no-fatal-warnings
```
Expected: api 全绿；10 个 app 测试文件全绿；analyze 退出 0、`error •` 计数 0。

- [ ] **Step 7: 还原锁文件并提交**

```bash
git -C <worktree> restore client/pubspec.lock client/packages/teampilot-agent-api/pubspec.lock
git -C <worktree> add \
  client/packages/teampilot-agent-api/lib \
  client/packages/teampilot-agent-api/test/terminal_behavior_capability_test.dart \
  client/lib/services/cli/registry/capabilities \
  client/lib/services/cli/registry/launch \
  client/lib/services/chat/runtime/pty \
  client/lib/services/workspace_dnd/path_reference_formatter.dart
git -C <worktree> commit -m "refactor(api): relocate terminal/chat/launch capability contracts into agent api"
```

---

### Task 6: 门禁固化、生成物确定性、全量 suite、spec §21 记录

**Files:**
- Modify: `client/packages/teampilot-agents/teampilot-agents-bundle/test/agent_boundary_test.dart`
- Modify: `docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md`

**Interfaces:**
- Consumes: Task 1–5 的产物。
- Produces: common 依赖白名单门禁；spec §21 完成记录（含 `SDD-1B6-SCOPE-01`）；1B-7 精确入口。

- [ ] **Step 1: 写 common 依赖白名单门禁（先失败）**

在 `client/packages/teampilot-agents/teampilot-agents-bundle/test/agent_boundary_test.dart` 的 `teampilot-common never imports the app package` 用例之后追加：

```dart
  test('teampilot-common only imports in-repo pure-Dart packages', () {
    const allowed = {'ai_message_core', 'teampilot_common'};
    final pattern = RegExp(
      r"""(?:import|export|part)\s+['"]package:([^/'"]+)/""",
    );
    for (final file in dartFilesUnder(commonLib)) {
      for (final match in pattern.allMatches(file.readAsStringSync())) {
        final name = match.group(1)!;
        expect(
          allowed.contains(name),
          isTrue,
          reason: '${file.path} imports package:$name/ ; common may only '
              'depend on in-repo pure-Dart packages (${allowed.join(', ')})',
        );
      }
    }
  });
```

验证它会失败（common 里还有人对 `package:path` 之类动了心之前先跑一次基线；此时应**通过**，因为它只是把现状固化。若它意外失败，说明 Task 1/2 漏了 import 改写，回到对应 Task 修）：

```bash
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart \
  --package packages/teampilot-agents/teampilot-agents-bundle test/agent_boundary_test.dart
```
Expected: 全绿（7 个用例）。

- [ ] **Step 2: 生成物确定性**

```bash
cd client/packages/teampilot-agents/teampilot-agents-bundle && flutter pub get && dart run build_runner build
cd /home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a && \
  git diff --exit-code -- client/packages/teampilot-agents/teampilot-agents-bundle/lib/register_all.g.dart; echo EXIT=$?
sha256sum client/packages/teampilot-agents/teampilot-agents-bundle/lib/register_all.g.dart
```
Expected: `EXIT=0`；sha256 = `e5777f2bf5034d08ca83b87aa785a58cae05670cafd07cb400b63735a634f985`。`git restore` bundle 的 `pubspec.lock`。

- [ ] **Step 3: 全量 suite（只跑一次，后台）**

```bash
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart > /tmp/1b6-full-suite.log 2>&1; echo EXIT=$?
```
Expected: `EXIT=0`、末行 `+<N> ~<M>: All tests passed!`、日志中 `[E]` 与 `Some tests failed` 均为 0 处。基线：1B-5 = `+12334 ~2`；本检查点新增 api 4 个 + common 7 个用例、删除 app 2 个（`app_agent_file_system_test`），因此预期约为 `+12343`（以实际为准，**只要 0 失败**）。

若出现失败：纯 `loading ...` flake 按 §15.8 预授权噪声规则单跑确认并如实记录，不新发裁决；断言失败或非 loading 失败必须停下、按 `docs/DEBUGGING.md` 定位根因，不得新发豁免。

- [ ] **Step 4: 写 spec §21 完成记录**

在 `docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md` 末尾追加 §21，必须包含（全部填实测值，不留占位）：

1. **§21.1 日期与提交**：本检查点 6 个提交的 hash + 标题 + 性质（5 个实现 + 本 §21 提交），并注明计划撰写提交单独列出、不计入交付。
2. **§21.2 Step 1–3 验证**：逐条命令、退出码、计数（4 包 + app 测试文件数）、生成物 sha256、全量 suite 末行与 `[E]` 计数。
3. **§21.3 设计裁决记录**：
   - `AgentFileSystem` 从「投影值类 + `AppAgentFileSystem` adapter」改为「宿主类型 `implements` 端口 + 删 adapter」，理由（40+ 次 `stat` 的热路径零拷贝；adapter 实测零生产引用；`FsStat`/`FsDirEntry` 天然满足接口；避免 isolate 里拉 Flutter 的新入口 `ports.dart`）。
   - common 首次允许仓库内纯 Dart path 包 `ai_message_core`，理由与边界（仅仓库内、仅纯 Dart；门禁固化）。
   - `joinAll` 删除、由 `pathContext.join` 取代。
4. **§21.4 `SDD-1B6-SCOPE-01`**：1B-6 的正式范围裁定——用本计划 Scope Check 的四条实测证据（12 文件 2313 闭包 / `team_config.dart` + `CliTool` 挡 4 个 launch 能力 / `SessionHistoryContext.fs` 196 处 + 57 处跨形参 / 8 CLI 现状不变禁止改 `*Capability` 形参）说明为何 1B-6 不含「能力实现迁入」，并把 `mcp_capability`、`acp_background_*`、`acp_capability`、`session_usage_capability`、`workspace_base_info_capability`、`ask_user_question_policy`、5 个 `agent_status` 文件列为具名 defer。
5. **§21.5 1B-7 精确入口**：
   - `SessionHistoryContext` 端口倒置（`fs` → `AgentFileSystem`）+ 57 处跨形参同步（可让 app 侧 helper 也收 `AgentFileSystem`，因为端口已覆盖其所需方法）；
   - 随后迁 `ai_transcript` / `compatible_side_resolver` / `compatible_tool_result_enricher` / `subagent_side_resolver` / `ai_history_capability` → api；
   - 再迁 `mcp_capability` / `acp_background_*`（需同步 9 个 CLI 的形参，必须先确认 8 CLI 改动可接受）；
   - `ClaudeTerminalBehavior` / `ClaudeChatInteraction` 实现进包需先有 §20.5(c) 的 registry 桥接。
6. **§21.6 gate status**：逐条列出 Global Constraints 的满足情况（门禁、生成物、锁文件、worktree 干净）。

- [ ] **Step 5: 提交 §21 + 门禁**

```bash
git -C <worktree> add \
  client/packages/teampilot-agents/teampilot-agents-bundle/test/agent_boundary_test.dart \
  docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md
git -C <worktree> commit -m "docs: record 1B-6 contract relocation and filesystem port realization"
git -C <worktree> status --short
```
Expected: `status` 输出为空（工作树干净；若 `client/*/pubspec.lock` 被 pub-get 改写则先 `git restore` 再提交）。

---

## Self-Review

**1. Spec coverage**

| spec 要求 | 落点 |
|---|---|
| §5.1 common 承载 `agent_status/`、history 引擎、claude-family 共享实现 | Task 1、Task 2 |
| §5.1 common 零 Flutter、无 pub.dev 依赖 | Task 6 门禁 + Global Constraints |
| §5.2 能力接口从 `registry/capabilities/` 搬进 api | Task 5（本轮 3 个能力 + 7 个 launch/值对象） |
| §5.2 共享引擎搬进 api | Task 4 |
| §5.3 `AgentFileSystem` 宿主端口由 app 实现 | Task 3 |
| §4.2 依赖方向（common ← api ← app、api 不依赖 agent 包） | Task 3 的 `ports.dart`、Task 6 既有门禁 |
| §9「8 个 CLI 保持现状」 | Task 5 明确不改任何形参类型；Scope Check 第 4 条把需要改形参的接口全部 defer |
| §10 验证接线（analyze / package tests / 生成物 / 全量 suite） | 每个 Task 的 Step + Task 6 Step 2–3 |
| §20.5(a)「端口与能力成对」 | Task 3（端口）+ Task 4（端口消费者）；能力实现迁入归 1B-7（§21.5） |

**2. Placeholder scan**：无 `TBD`/`TODO`/「适当处理错误」类表述。两处「按表逐条执行」都给了完整表格（源/目标/import 改写/`show` 列表），且以「`flutter analyze` 零 error」作为机械校验兜底。

**3. Type consistency**：`AgentFileStat` 五个 getter（`exists`/`isFile`/`isDirectory`/`size`/`mtime`）在 Task 3 定义、Task 3/4 的所有 fake 与 `FsStat` 实现中一致；`AgentFileSystem` 五个成员（`pathContext`/`stat`/`readString`/`readBytes`/`listDir`）在 Task 3 定义并在 Task 4 的三个搬入文件、四个 fake 中一致；`joinAll` 只在 Task 3 的 Step 6（删除）与 `roster_activity_capability.dart` 改写里出现，之后不再出现。
