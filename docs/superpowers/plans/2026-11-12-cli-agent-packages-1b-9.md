# Spec 1 / 1B-9 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 给 `AgentFileSystem` 端口补齐 mcp 写路径需要的 3 个写方法（`ensureDir` / `atomicWrite` / `removeRecursive`），把 `mcp_capability`、`acp_background_liveness_capability`、`acp_background_transcript_capability` 三个 `*Capability` 契约端口化并迁入 `teampilot-agent-api`，了结 §23.5(a) / §21.4 item 4 悬置的「`*Capability` 形参类型」决策。

**Architecture:** 延续 1B-6/7/8 的「搬迁 + 过渡 facade」模式。1B-7 给端口加了读方法、1B-9 按真实写消费者加 3 个写方法（mcp 全链路 fs 方法并集实测为 `pathContext/stat/readString/ensureDir/atomicWrite/removeRecursive`）。`acp_background_*` 的两个契约只读（`probe` / `refresh`），其依赖的 `acp_background_liveness.dart` / `acp_background_transcript.dart` 是 35/43 行的纯数据文件，先下沉 `teampilot-common`。三个契约迁 api 后，9 个 `McpCapability` 实现与 3 个 `AcpBackground*Capability` 实现（claude/cursor/qoder 的 `acp.dart`，多接口形式）只做形参 type-only 跟进——参数类型必须**同 commit** 改为 `AgentFileSystem`（Dart 不支持参数类型逆变放宽），否则编译失败。

**Tech Stack:** Dart / Flutter；`package:teampilot_agent_api`、`package:teampilot_common`、`package:ai_message_core`、`package:path`；测试一律 `RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart`。

## Global Constraints

- 只在 worktree `/home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a` 内操作；**永不触碰** `/home/hhoa/git/hhoa/teampilot/`（main checkout）。
- **绝不直接调用 `flutter test`**；测试一律 `cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart <paths/options>`。内层 `cd <worktree>/client && flutter analyze --no-fatal-infos --no-fatal-warnings` 退出 0、`error •` 为 0。
- **merge 后的 analyze 基线是 82 issues / 0 errors**（1B-8 时 83；main 的 26 个提交把基线微调到 82）。不要为回到 83 去改 main 的代码。
- `teampilot-agent-api` 依赖白名单：`flutter` (SDK)、`path`、`teampilot_common`、`ai_message_core`。不得 import `package:teampilot/`（app）、不得 import 其它 `teampilot_agent_*` 包（含自引用）；`lib/ports.dart` 保持零 Flutter（只 export `src/agent_ports.dart`）。
- app 源码不得 import/export 具体 agent 包（`teampilot_agent_*`）；过渡 facade 例外：`export 'package:teampilot_agent_api/teampilot_agent_api.dart' show ...;` 允许。
- facade 形式固定：`//` 行注释（不是 `///`）+ 单条 `export 'package:...' show <symbols>;`；facade 内无声明、无 `import`。
- 凡改 `client/packages/**/lib` 的 Task **必须**显式跑边界门禁：`RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agents-bundle test/agent_boundary_test.dart` → **8/8**。
- `--package` 运行 / `flutter pub get` 会重写 `pubspec.lock`：提交前 `git -C <worktree> checkout -- <lock paths>` 还原。永不提交 `pubspec.lock` 或 `build/`。
- `client/packages/teampilot-agents/teampilot-agents-bundle/lib/register_all.g.dart` 必须 byte-identical：sha256 `e5777f2bf5034d08ca83b87aa785a58cae05670cafd07cb400b63735a634f985`。
- 每个 Task **一个 commit**；仅显式路径 `git add`，不用 `git add -A` / `git commit -a`。
- 不 merge、不开 PR；`dart format` 只跑本 Task 碰过的文件；搬迁文件 byte-faithful，除明确列出的 import 重写 / 形参类型改写 / `implements` 改写外不改逻辑、常量、顺序、文档。
- **全量 suite 基线（见「启动前置」）**：merge 后仍是 3 个 main 侧确定性断言失败（与 1B-8 完全相同），无新增。本检查点**不修产品代码/测试去让它们变绿**；Task 5 验收须区分「基线已有失败」与「1B-9 新增失败」，任何新增失败都是 `BLOCKED`。

---

## 启动前置：merge main 入口复核（2026-11-12，已完成）

按 §15.8 / §16.7 / §17.8「1B 检查点启动时须在当时主干基准重新确认全量 suite」执行，由 controller 完成，**不是本计划的 Task**。

- **merge commit** `b36cf2012`，双亲 `f6929cb03`（1B-8 收尾）+ `58b8a31ce`（main tip）。merge 前 main 领先 26 个提交（`09de7295b..58b8a31ce`），改 87 个文件；本分支改 220 个文件；**文件交集 0**，`git merge-tree --write-tree main HEAD` **EXIT=0（零冲突）**——1B-8 启动时 `run_tests.dart` 的冲突已在 `5cc181ce5` 成为共同祖先。
- merge 后：main 是 HEAD 祖先，`HEAD..main = 0`、`main..HEAD = 89`（1B-8 的 88 + merge commit）。**注意**：此「零冲突快进」是 merge 时刻的快照；若 main 再次前进，handoff 需真实 merge/rebase。
- main 的 26 个提交**未触碰** `client/packages/teampilot-agent-api` / `teampilot-common` / `teampilot-agents`（`git log --oneline f6929cb03..58b8a31ce -- client/packages/teampilot-*` 为空）；1B-8 交付文件全部保留。main 新增了 **`grok` CLI**（`client/lib/services/cli/grok/`，含 `capabilities/mcp.dart` 等），使 CLI 从 9 变 **10**。
- **merge 后验证**：`flutter analyze` **82 issues / 0 errors**；4 包 common 29 / api 43 / claude 5 / bundle 10；边界门禁 8/8；生成物 sha256 `e5777f2b…f985` 不变；工作树干净。
- **全量 suite（唯一一次，`/tmp/1b9-entry-suite.log`，17m26s）**：`17:06 +12610 ~2 -3: Some tests failed.`，**EXIT=1**。`[E]`=3、`Some tests failed`=1、`Address already in use`=0。失败清单**恰好是 3 个 main 侧确定性断言失败**（与 1B-8 完全相同）：
  1. `test/pages/onboarding/work_home_step_test.dart: saving SSH profile alone does not call onBound`
  2. `test/pages/startup_gate_test.dart: save does not clear gate`
  3. `test/integration/home_unreachable_boot_test.dart: app_shell home-resilience wiring (source pins) ...`
- 与 1B-8 入口复核（`+12540 ~2 -4`，3 个 main 失败 + 1 个 `loading` 抖动）和 1B-8 完成（`+12552 ~2 -3`）一致；总数 12552→12610 来自 main 新增测试。**无新增失败、无第 4 类**。
- **裁决**：如实记录基线；**不授予任何豁免**（3 个失败是确定性 main 不一致，不是噪声、不是回归）；「全量 suite 必须绿」对 1B-10 继续有效；建议 main 侧修。Task 5 验收若出现这 3 个之外的任何失败 → `BLOCKED`。

## Scope Check

merge 后重新实测（含新 CLI `grok`）：

| 项 | 实测 |
|---|---|
| CLI 目录 | 10 个：`antigravity claude codebuddy codex cursor flashskyai gemini grok opencode qoder` |
| `McpCapability` 实现 | **9 个**（`qoder/opencode/grok/claude/gemini/codex/cursor/antigravity/codebuddy` 的 `capabilities/mcp.dart`；`flashskyai` 不实现）；契约 3 个 `required Filesystem fs`（`write` / `mergeAppCredentials` / `maybeRemoveStaleProjectTeammateBus`） |
| mcp 全链路 fs 方法并集 | `atomicWrite` / `ensureDir` / `pathContext` / `readString` / `removeRecursive` / `stat`（实现 + `metadata_mcp_merge.dart` + `mcp_credentials_store.dart` + `mcp_project_cleanup.dart`）→ 端口现有 7 个只读方法中缺 **3 个写方法** |
| `AcpBackgroundLivenessCapability` 实现 | **1 个**：`cursor/capabilities/acp.dart`（`implements AcpCapability, AcpBackgroundLivenessCapability`，多接口） |
| `AcpBackgroundTranscriptCapability` 实现 | **2 个**：`claude/capabilities/acp.dart`、`qoder/capabilities/acp.dart`（同多接口形式） |
| `acp_background_*` 依赖的 app 文件 | `services/acp/acp_background_liveness.dart`（35 行：`enum AcpBackgroundLiveness` + `AcpBackgroundLivenessProbe` + factory typedef，**零 import**）、`services/acp/acp_background_transcript.dart`（43 行：`AcpBackgroundTranscriptResult` + `AcpBackgroundTranscriptSource` + factory typedef，仅 import `ai_message_core`）→ 纯数据，可下沉 `teampilot-common` |
| 两个 acp capability 的 fs 用法 | 工厂方法 `createBackgroundLivenessProbe({required Filesystem fs, ...})` / `createBackgroundTranscriptSource({required Filesystem fs, ...})`；返回的 probe/source 只读（`probe({DateTime?})` / `refresh()`）→ 可端口化 |
| `AgentFileSystem` 实现者（扩端口后需同步） | **11 个 test fake + 1 个生产 `Filesystem`**：`lib/services/io/filesystem.dart:87`（生产，方法已 abstract 声明，只需 `@override`）；`packages/teampilot-agents/teampilot-agent-claude/test/roster_activity_capability_test.dart:65`；`packages/teampilot-agent-api/test/{history/pinned_transcript_probe_test.dart:50, history/ai_history_cache_token_test.dart:39, history/session_history_context_test.dart:34+52, history/ai_history_contracts_test.dart:54, history/ai_history_capability_test.dart:77, agent_context_test.dart:15, claude_family/history_engine_test.dart:82, agent_ports_test.dart:92}`；`test/services/cli/registry/capabilities/history/host_wiring_test.dart:45` |
| (b) 分页读取器 | 仍 `import 'jsonl_page_worker.dart'` 等 app isolate worker；离开 app 需宿主 hook + worker 归属决策 → **defer 1B-10** |
| (c) 生产接线 | `AgentContext(` / `AgentPorts` 生产装配引用仍为 **0**；`ClaudeTerminalBehavior` / `ClaudeChatInteraction` 仍在 app；需 §20.5(c) registry bridge → **defer 1B-10** |

## File Structure

| 路径 | 职责 | 本检查点动作 |
|---|---|---|
| `client/packages/teampilot-agent-api/lib/src/agent_ports.dart` | 端口定义 | **改**（Task 1，+3 写方法） |
| `client/packages/teampilot-agent-api/test/agent_ports_test.dart` | 端口契约测试 | **改**（Task 1，+3 方法覆盖） |
| 11 个 fake + `lib/services/io/filesystem.dart` | 端口实现者 | **改**（Task 1，补 3 个方法 / `@override`） |
| `client/packages/teampilot-common/lib/src/acp/acp_background_liveness.dart` | `enum` + probe 接口 + factory | **新建**（Task 2，从 app 下沉） |
| `client/packages/teampilot-common/lib/src/acp/acp_background_transcript.dart` | result + source 接口 + factory | **新建**（Task 2，从 app 下沉） |
| `client/packages/teampilot-common/lib/teampilot_common.dart` | common barrel | **改**（Task 2，+2 export） |
| `client/lib/services/acp/{acp_background_liveness,acp_background_transcript}.dart` | app 过渡 facade | **改**（Task 2） |
| `client/packages/teampilot-agent-api/lib/src/capabilities/mcp_capability.dart` | mcp 契约（3 形参端口化） | **新建**（Task 3，从 app 迁入） |
| `client/packages/teampilot-agent-api/lib/src/capabilities/acp_background_{liveness,transcript}_capability.dart` | acp 后台契约（各 1 形参端口化） | **新建**（Task 4，从 app 迁入） |
| `client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart` | api barrel | **改**（Task 3 +1、Task 4 +2 export） |
| `client/lib/services/cli/registry/capabilities/{mcp_capability,acp_background_liveness_capability,acp_background_transcript_capability}.dart` | app 过渡 facade | **改**（Task 3/4） |
| 9 个 `client/lib/services/cli/*/capabilities/mcp.dart` | `McpCapability` 实现 | **改**（Task 3，形参 type-only） |
| `client/lib/services/cli/*/capabilities/{metadata_mcp_merge,mcp_credentials_store,mcp_project_cleanup}.dart` 等 helper | mcp 写路径 helper | **改**（Task 3，形参 type-only） |
| 3 个 `client/lib/services/cli/*/capabilities/acp.dart` | `AcpBackground*Capability` 实现 | **改**（Task 4，形参 type-only） |
| `client/lib/services/acp/projects_jsonl_background_transcript.dart`、`cursor/capabilities/acp_background_liveness.dart` | probe/source 实现 | **改**（Task 4，若其 `Filesystem` 字段/形参需端口化） |
| `docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md` | §24 完成记录 | **改**（Task 5，append-only） |

---

### Task 1: `AgentFileSystem` 加三个写方法 + 全部实现者同步

**Files:**
- Modify: `client/packages/teampilot-agent-api/lib/src/agent_ports.dart`
- Modify: `client/packages/teampilot-agent-api/test/agent_ports_test.dart`
- Modify: `client/lib/services/io/filesystem.dart`（3 个 `@override`）
- Modify: 11 个 test fake（见 Scope Check 表）

**Interfaces:**
- Produces: `AgentFileSystem.ensureDir(String path)` / `atomicWrite(String path, String content)` / `removeRecursive(String path)`，均为 `Future<void>`。`Filesystem` 已有同名 abstract 声明与子类实现，`implements AgentFileSystem` 后只需 `@override`。

- [ ] **Step 1: 在端口加 3 个方法**

`client/packages/teampilot-agent-api/lib/src/agent_ports.dart`，在 `listDirRecursive` 之后追加：

```dart
  /// Creates [path] and any missing parents (no-op when it already exists).
  Future<void> ensureDir(String path);

  /// Writes [content] atomically: the target is replaced only after the full
  /// write succeeds, so a crash cannot leave a half-written config behind.
  Future<void> atomicWrite(String path, String content);

  /// Deletes [path] and everything under it (no-op when absent).
  Future<void> removeRecursive(String path);
```

端口从 7 方法变 10 方法。`lib/ports.dart` 不动（仍只 export `src/agent_ports.dart`）。

- [ ] **Step 2: 生产实现加 `@override`**

`client/lib/services/io/filesystem.dart`：给 `Future<void> ensureDir(String path);`、`Future<void> atomicWrite(String path, String content);`、`Future<void> removeRecursive(String path);` 三行各加 `@override`。**不改方法体、不改签名**（`Filesystem` 本就是这些方法的声明处，其子类 `LocalFilesystem` 等已有实现）。

- [ ] **Step 3: 11 个 fake 补 3 个方法**

每个 fake 按自身结构补最小实现。两类：

内存 fake（有 `files` map 的，如 `history_engine_test.dart` 的 `_Fs`）——写方法应真的落盘，便于后续断言：
```dart
  @override
  Future<void> ensureDir(String path) async {
    dirs.add(path);
  }

  @override
  Future<void> atomicWrite(String path, String content) async {
    files[path] = content;
  }

  @override
  Future<void> removeRecursive(String path) async {
    files.removeWhere((k, _) => k == path || k.startsWith('$path/'));
    dirs.removeWhere((d) => d == path || d.startsWith('$path/'));
  }
```

只读 fake（`_NoopFs` / `_NoopFileSystem` / `_FakeAgentFileSystem` / `_TransportClosedFs` 等，无写语义）：
```dart
  @override
  Future<void> ensureDir(String path) async {}

  @override
  Future<void> atomicWrite(String path, String content) async {}

  @override
  Future<void> removeRecursive(String path) async {}
```

逐个打开文件按实际成员（`files` / `dirs` / `throwingDirs` 等）适配；**以 `flutter analyze` 0 error 为准**。若某个 fake 的现有结构无法自然支持（例如 `_NoopFs` 无 `dirs`），no-op 即可。不要为了让 fake 更「真实」而重构它。

- [ ] **Step 4: 端口契约测试补 3 个方法**

`client/packages/teampilot-agent-api/test/agent_ports_test.dart` 的 `_FakeFileSystem` 补上述 3 个方法；在既有「AgentFileSystem exposes …」测试里追加断言（保持端口类型声明，勿用具体 fake 作 subject——1B-7 Task 1 fix 的教训）：

```dart
  test('AgentFileSystem exposes the write operations mcp needs', () async {
    final AgentFileSystem fs = _FakeFileSystem();
    await fs.ensureDir('/a/b');
    await fs.atomicWrite('/a/b/c.json', '{}');
    expect(await fs.readString('/a/b/c.json'), '{}');
    await fs.removeRecursive('/a');
    expect(await fs.readString('/a/b/c.json'), isNull);
  });
```

（`_FakeFileSystem` 需相应让 `ensureDir` 记目录、`atomicWrite` 写 `files`、`removeRecursive` 清 `files`。）

- [ ] **Step 5: 全量内层验证**

```bash
cd <worktree>/client && flutter analyze --no-fatal-infos --no-fatal-warnings 2>&1 | tail -3
```
Expected: `82 issues found.`，`error •` = 0。

```bash
cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agent-api
```
Expected: `+44: All tests passed!`（43 + 1 新测试；若实现者合并了断言导致计数不同，记录实际值）。

```bash
cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agents-bundle test/agent_boundary_test.dart
```
Expected: `+8: All tests passed!`。

- [ ] **Step 6: 提交**

```bash
cd <worktree> && git checkout -- client/pubspec.lock client/packages/*/pubspec.lock client/packages/teampilot-agents/*/pubspec.lock 2>/dev/null; git status --short
git add <本 Task 全部改动文件，显式列出> && git commit -m "feat(api): grow AgentFileSystem with ensureDir/atomicWrite/removeRecursive"
```

---

### Task 2: `acp_background_*` 契约数据下沉 `teampilot-common`

**Files:**
- Create: `client/packages/teampilot-common/lib/src/acp/acp_background_liveness.dart`
- Create: `client/packages/teampilot-common/lib/src/acp/acp_background_transcript.dart`
- Modify: `client/packages/teampilot-common/lib/teampilot_common.dart`
- Modify: `client/lib/services/acp/acp_background_liveness.dart`（→ facade）
- Modify: `client/lib/services/acp/acp_background_transcript.dart`（→ facade）

**Interfaces:**
- Consumes: `AiMessage`（`ai_message_core`，common 已依赖）。
- Produces: `AcpBackgroundLiveness` / `AcpBackgroundLivenessProbe` / `AcpBackgroundLivenessProbeFactory` / `AcpBackgroundTranscriptResult` / `AcpBackgroundTranscriptSource` / `AcpBackgroundTranscriptSourceFactory`，从 common barrel 导出。

- [ ] **Step 1: 搬迁（byte-faithful）**

把 `client/lib/services/acp/acp_background_liveness.dart`（35 行）与 `acp_background_transcript.dart`（43 行）原样复制到 `client/packages/teampilot-common/lib/src/acp/`。`acp_background_liveness.dart` 零 import，内容不动；`acp_background_transcript.dart` 保留 `import 'package:ai_message_core/ai_message_core.dart';`，内容不动。**两个文件都不得新增 `package:teampilot/` import**（它们本来就没有）。

- [ ] **Step 2: common barrel 导出**

`client/packages/teampilot-common/lib/teampilot_common.dart` 追加：

```dart
export 'src/acp/acp_background_liveness.dart';
export 'src/acp/acp_background_transcript.dart';
```

- [ ] **Step 3: app 原路径改 facade**

`client/lib/services/acp/acp_background_liveness.dart` 全文替换为：

```dart
// Contract lives in package:teampilot_common/acp (Spec 1/1B-9, §5.2).
// Re-export keeps all existing relative imports resolving without changes.
export 'package:teampilot_common/teampilot_common.dart'
    show
        AcpBackgroundLiveness,
        AcpBackgroundLivenessProbe,
        AcpBackgroundLivenessProbeFactory;
```

`client/lib/services/acp/acp_background_transcript.dart` 全文替换为：

```dart
// Contract lives in package:teampilot_common/acp (Spec 1/1B-9, §5.2).
// Re-export keeps all existing relative imports resolving without changes.
export 'package:teampilot_common/teampilot_common.dart'
    show
        AcpBackgroundTranscriptResult,
        AcpBackgroundTranscriptSource,
        AcpBackgroundTranscriptSourceFactory;
```

- [ ] **Step 4: 验证**

```bash
cd <worktree>/client && flutter analyze --no-fatal-infos --no-fatal-warnings 2>&1 | tail -3
```
Expected: `82 issues found.`，0 error（若有 `acp_runtime_attach.dart` / 各 `acp.dart` 的 undefined，说明 show list 漏符号，按实际补）。

```bash
cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-common
```
Expected: `+31: All tests passed!`（29 + 2? common 无新增测试时仍 29；本 Task 不加测试，记录实际值）。门禁 8/8 必跑（改了 `packages/**/lib`）。

- [ ] **Step 5: 提交**

```bash
cd <worktree> && git add client/packages/teampilot-common/lib/src/acp/acp_background_liveness.dart client/packages/teampilot-common/lib/src/acp/acp_background_transcript.dart client/packages/teampilot-common/lib/teampilot_common.dart client/lib/services/acp/acp_background_liveness.dart client/lib/services/acp/acp_background_transcript.dart && git commit -m "refactor(common): sink acp background contracts into teampilot-common"
```

---

### Task 3: `mcp_capability` 端口化 + 迁入 api（9 实现 + helper 同 commit）

**Files:**
- Create: `client/packages/teampilot-agent-api/lib/src/capabilities/mcp_capability.dart`
- Modify: `client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart`
- Modify: `client/lib/services/cli/registry/capabilities/mcp_capability.dart`（→ facade）
- Modify: 9 个 `client/lib/services/cli/*/capabilities/mcp.dart`
- Modify: `client/lib/services/cli/registry/mcp_writers/metadata_mcp_merge.dart`、`client/lib/services/mcp/mcp_credentials_store.dart`、`client/lib/services/cli/claude/capabilities/mcp_project_cleanup.dart`（形参 type-only）

**Interfaces:**
- Consumes: `AgentFileSystem`（`../agent_ports.dart`）、`AgentCapability`（`../agent_capability.dart`）、`McpServerSpec`（`package:teampilot_common/teampilot_common.dart`）。
- Produces: `McpCapability`（`write` / `mergeAppCredentials` / `maybeRemoveStaleProjectTeammateBus` 三个形参均为 `AgentFileSystem`），从 api barrel 导出。

- [ ] **Step 1: 搬迁契约（byte-faithful + 形参改写 + import 重写）**

把 `client/lib/services/cli/registry/capabilities/mcp_capability.dart` 复制到 `client/packages/teampilot-agent-api/lib/src/capabilities/mcp_capability.dart`，**仅**改：

```dart
// 原（app）
import '../../../../models/mcp_server_spec.dart';
import '../../../io/filesystem.dart';
import '../cli_capability.dart';
// 新（api）
import 'package:teampilot_common/teampilot_common.dart';

import '../agent_capability.dart';
import '../agent_ports.dart';
```

并把 3 个方法形参 `required Filesystem fs` → `required AgentFileSystem fs`；`implements CliCapability` → `implements AgentCapability`。其余行（含 3 个方法的文档、`mergeAppCredentials` / `maybeRemoveStaleProjectTeammateBus` 的默认体）逐字不动。

- [ ] **Step 2: barrel + facade**

`client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart` 追加 `export 'src/capabilities/mcp_capability.dart';`。

`client/lib/services/cli/registry/capabilities/mcp_capability.dart` 全文替换为：

```dart
// Contract lives in package:teampilot_agent_api/capabilities (Spec 1/1B-9, §5.2).
// Re-export keeps all existing relative imports resolving without changes.
export 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show McpCapability;
```

- [ ] **Step 3: 9 个实现 + helper 形参 type-only 同步（同 commit，否则编译失败）**

9 个 `client/lib/services/cli/*/capabilities/mcp.dart`（qoder/opencode/grok/claude/gemini/codex/cursor/antigravity/codebuddy）中，`write` / `mergeAppCredentials` / `maybeRemoveStaleProjectTeammateBus` 的 `required Filesystem fs` → `required AgentFileSystem fs`，并加 `import 'package:teampilot_agent_api/ports.dart';`（若该文件尚未 import）。**不改方法体**（`fs` 交给 helper 时类型匹配即可）。

helper 的形参同步（否则实现类传 `AgentFileSystem` 给 `Filesystem` 形参会报错）：`metadata_mcp_merge.dart` 的 `mergeMetadataMcpServers({required Filesystem fs, ...})`、`mcp_credentials_store.dart` 的 `McpCredentialsStore({required Filesystem fs})` 及其 `_fs` 字段、`mcp_project_cleanup.dart` 的 `maybeRemoveStaleProjectTeammateBus({required Filesystem fs, ...})` → 全部改 `AgentFileSystem`。这些 helper 的 fs 用法实测为 `pathContext/stat/readString/ensureDir/atomicWrite/removeRecursive`，全部在 Task 1 后的 10 方法端口内。

- [ ] **Step 4: 验证**

```bash
cd <worktree>/client && flutter analyze --no-fatal-infos --no-fatal-warnings 2>&1 | tail -5
```
Expected: `82 issues found.`，`error •` = 0。**这是 18 个下游 import 零改动的判据**。

```bash
cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agent-api
```
Expected: `+44: All tests passed!`（或 Task 1 后的实际数）。

```bash
cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agents-bundle test/agent_boundary_test.dart
```
Expected: 8/8；`grep -rn "package:teampilot/" client/packages/teampilot-agent-api/lib` → 0 行、`grep -rn "package:teampilot_agent" client/packages/teampilot-agent-api/lib` → 0 行。

```bash
cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart test/services/mcp test/services/cli/registry/mcp_writers
```
（若目录不存在，用 `grep -rln "McpCapability\|mergeMetadataMcpServers" client/test` 的结果；记录实际文件与计数。）

- [ ] **Step 5: 提交**

```bash
cd <worktree> && git checkout -- client/pubspec.lock client/packages/*/pubspec.lock client/packages/teampilot-agents/*/pubspec.lock 2>/dev/null
git add <本 Task 全部文件，显式列出> && git commit -m "refactor(api): move McpCapability behind the filesystem port"
```

---

### Task 4: `acp_background_*_capability` 端口化 + 迁入 api（3 实现同 commit）

**Files:**
- Create: `client/packages/teampilot-agent-api/lib/src/capabilities/acp_background_liveness_capability.dart`
- Create: `client/packages/teampilot-agent-api/lib/src/capabilities/acp_background_transcript_capability.dart`
- Modify: `client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart`
- Modify: `client/lib/services/cli/registry/capabilities/acp_background_liveness_capability.dart`（→ facade）
- Modify: `client/lib/services/cli/registry/capabilities/acp_background_transcript_capability.dart`（→ facade）
- Modify: `client/lib/services/cli/{claude,qoder,cursor}/capabilities/acp.dart`（形参 type-only）
- Modify（若需要）：`client/lib/services/acp/projects_jsonl_background_transcript.dart`、`client/lib/services/cli/cursor/capabilities/acp_background_liveness.dart`

**Interfaces:**
- Consumes: `AgentFileSystem`、`AgentCapability`、`AcpBackgroundLivenessProbe` / `AcpBackgroundTranscriptSource`（`package:teampilot_common/teampilot_common.dart`，Task 2 产物）。
- Produces: `AcpBackgroundLivenessCapability.createBackgroundLivenessProbe({required AgentFileSystem fs, required String sessionToolDir, required String sessionId})`、`AcpBackgroundTranscriptCapability.createBackgroundTranscriptSource({...required AgentFileSystem fs...})`。

- [ ] **Step 1: 搬迁两个契约（byte-faithful + 形参 + import）**

复制 `acp_background_liveness_capability.dart`（29 行）/ `acp_background_transcript_capability.dart`（33 行）到 `api/lib/src/capabilities/`，**仅**改：

```dart
// 原（app）
import '../../../acp/acp_background_liveness.dart';
import '../../../io/filesystem.dart';
import '../cli_capability.dart';
// 新（api，两个文件均同型）
import 'package:teampilot_common/teampilot_common.dart';

import '../agent_capability.dart';
import '../agent_ports.dart';
```

并把工厂方法的 `required Filesystem fs` → `required AgentFileSystem fs`；`implements CliCapability` → `implements AgentCapability`。其余逐字不动。

- [ ] **Step 2: barrel + 两个 facade**

barrel 追加两行 `export 'src/capabilities/acp_background_liveness_capability.dart';` / `...transcript_capability.dart';`。两个 app 原路径改成 facade（`//` 注释 + 单条 `export ... show AcpBackgroundLivenessCapability;` / `show AcpBackgroundTranscriptCapability;`）。

- [ ] **Step 3: 3 个实现形参 type-only + probe/source 实现跟进**

`claude/capabilities/acp.dart` / `qoder/capabilities/acp.dart` 的 `createBackgroundTranscriptSource({required Filesystem fs, ...})`、`cursor/capabilities/acp.dart` 的 `createBackgroundLivenessProbe({required Filesystem fs, ...})` → `AgentFileSystem fs`（加 `import 'package:teampilot_agent_api/ports.dart';`）。方法体不改。

若它们内部构造的 probe/source（`projects_jsonl_background_transcript.dart`、`cursor/capabilities/acp_background_liveness.dart`）持有 `final Filesystem _fs` 或形参 `Filesystem fs`，同步改 `AgentFileSystem`（其 fs 用法应为 `stat` / `readString` / `listDir` 等只读方法；若发现写方法，停下来在 report 里说明——那说明契约实则不纯只读，需要重新评估）。**以 analyze 0 error 为准**，逐个列出改过的文件。

- [ ] **Step 4: 验证**

```bash
cd <worktree>/client && flutter analyze --no-fatal-infos --no-fatal-warnings 2>&1 | tail -5
```
Expected: `82 issues found.`，0 error。

```bash
cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agent-api && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agents-bundle test/agent_boundary_test.dart
```
Expected: api 通过、门禁 8/8。

```bash
cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart test/services/chat/launch/connect/acp_runtime_attach_test.dart test/services/acp
```
（不存在的路径用 `grep -rln "AcpBackgroundLivenessCapability\|AcpBackgroundTranscriptCapability" client/test` 的结果替换；记录实际文件与计数。）

- [ ] **Step 5: 提交**

```bash
cd <worktree> && git checkout -- client/pubspec.lock client/packages/*/pubspec.lock client/packages/teampilot-agents/*/pubspec.lock 2>/dev/null
git add <本 Task 全部文件，显式列出> && git commit -m "refactor(api): move acp background capabilities behind the filesystem port"
```

---

### Task 5: 验收 + spec §24

**Files:**
- Modify: `docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md`（append §24，不动 §21–§23）

- [ ] **Step 1: 生成物 + 4 包 + 门禁复核**

```bash
cd <worktree>/client && sha256sum packages/teampilot-agents/teampilot-agents-bundle/lib/register_all.g.dart
```
Expected: `e5777f2bf…f985`。

4 包各自 `--package`：common / api / claude / bundle；记录实际计数（Task 1–4 后应有变化：api +1 新端口测试，其余不变）。边界门禁 8/8 再跑一次。`flutter analyze` 82/0。

- [ ] **Step 2: 全量 suite（一次真实后台运行）**

```bash
cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart > /tmp/1b9-full-suite.log 2>&1; echo "EXIT=$?"
```
后台运行至真实完成（约 17 分钟），记录实际 EXIT、末行 `+N ~M -K`、`[E]` / `Some tests failed` / `Address already in use` 计数与失败清单。

**判据**：失败集合必须**恰好等于**启动前置的 3 个 main 侧失败（`work_home_step` / `startup_gate` / `home_unreachable_boot` source pins，可能 ± 1 个偶发 `loading` 抖动）。出现任何**第 4 类**失败 → `BLOCKED`，如实上报日志行，**不修产品代码/测试去变绿、不发明豁免、不重跑**。

- [ ] **Step 3: 写 spec §24（append-only）**

追加 `## 24. 1B-9 完成记录`，含：
- **24.1 交付提交**：Task 1–4 的 commit 哈希与标题（逐个 `git log -1 --format="%h %s"` 核对）；计划编写提交与启动前置 merge commit `b36cf2012` 单列。
- **24.2 验证**：全部命令、退出码、4 包计数、门禁 8/8、生成物 sha、analyze 82/0、全量 suite 结果与基线失败集合比对。
- **24.3 设计裁决**：(1) 端口按真实写消费者从 7→10 方法（`ensureDir`/`atomicWrite`/`removeRecursive`），mcp 全链路 fs 方法并集实测只有 `pathContext/stat/readString/ensureDir/atomicWrite/removeRecursive`，无 `copyTree`/symlink 等重型方法，故扩端口而非让 mcp 保持 app；(2) `acp_background_*` 契约纯只读，其数据文件 35/43 行是纯数据，先下沉 common 再端口化；(3) `*Capability` 形参改动强制实现类同 commit 改签名（Dart 参数不变性），9 个 McpCapability + 3 个 AcpBackground*Capability 均为 type-only；(4) merge 新增 `grok` CLI 使 CLI 9→10，`McpCapability` 实现 9 个（flashskyai 不实现）。
- **24.4 `SDD-1B9-SCOPE-01`**：正式范围裁定。§23.5(a) 已由本检查点完成（mcp + acp_background）；§23.5(b) 分页读取器宿主 hook、§23.5(c) `AgentPorts` 装配 + `ClaudeTerminalBehavior`/`ClaudeChatInteraction` 进包**具名 defer 到 1B-10**；§23.5(e) 仍归 Spec 10。明确声明这是**计划阶段范围裁定，不是全量 suite 失败豁免**。
- **24.5 1B-10 精确入口**：(a) `AgentPorts` 装配 + `AppAgentLogger` 注入 + 两个 Claude 实现进 claude 包（需 §20.5(c) registry bridge，这是 Spec 1「实现进包」的最后一块）；(b) 分页读取器宿主 hook + isolate worker 归属；(c) 若 1B-10 改 host wiring，先重跑 `host_wiring_test.dart`；(d) `CliTool → AgentId` / `Agent*` 重命名 / UI→`AgentUiFactory` / legacy adapter / facade 清理仍归 Spec 10；(e) 3 个 main 侧基线失败由 main 修复。
- **24.6 gate status**：Global Constraints 逐条满足表（analyze 82/0、生成物不变、门禁 8/8、锁文件还原、工作树干净、每 commit 可编译、全量 suite 与基线比对）；结转 deferred minors；记录「main 基线 3 个确定性失败由 main 侧修复，1B-9 不修、未授予豁免」。

- [ ] **Step 4: 提交**

```bash
cd <worktree> && git checkout -- client/pubspec.lock client/packages/*/pubspec.lock client/packages/teampilot-agents/*/pubspec.lock 2>/dev/null
git add docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md && git commit -m "docs: record 1B-9 completion (mcp + acp background capabilities behind the filesystem port)"
```

---

## 1B-10 入口（写实、非占位）

见 Task 5 Step 3 的 §24.5。本检查点**不**把 (b)(c) 塞进 1B-9：分页读取器需要 isolate worker 归属决策，`AgentPorts` 装配需要 §20.5(c) 的 registry 生产接线桥——两者都超出「契约端口化 + 搬迁」的可独立验收范围。1B-10 的核心目标应是 **`AgentPorts` 装配 + `ClaudeTerminalBehavior`/`ClaudeChatInteraction` 进 claude 包**（Spec 1「实现进包」的最后一块），这是 Spec 1 收尾前最关键的一步。

## Self-Review 结论（作者自查）

- **Spec coverage**：§23.5(a) 由 Task 1–4 完成（端口 +3、mcp 迁入、acp_background 迁入）；§23.5(b)(c) 由 §24.4 具名 defer + §24.5 精确入口覆盖；§23.5(d) 首道门禁后续由 §24.5(c) 承接；§23.5(e) 归 Spec 10。
- **Placeholder scan**：无 `TBD` / `TODO` / `待补` / `Similar to Task N`；每个代码步骤给了完整代码或明确的逐字改动对；Task 4 Step 3 的「若 probe/source 用到写方法则停下报告」是明确的判定条件，不是占位。
- **Type consistency**：`AgentFileSystem` 10 方法贯穿 Task 1–4；`AcpBackgroundLiveness*` / `AcpBackgroundTranscript*` 在 Task 2 定义、Task 4 消费；`mcp_capability` 的 3 个形参与 9 实现一致。
