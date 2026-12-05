# Spec 1 / 1B-8 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 把 `AiHistoryCapability` 契约族（含 `ResumeContext` / `ResumeBinding` / 分页与增量 reader 契约）迁入 `teampilot-agent-api`，完成第二套 context 的 `AgentFileSystem` 端口倒置；动工前先落地 1B-7 最终 review 要求的 host-wiring 首道门禁。

**Architecture:** 沿用 1B-6/1B-7 的「搬迁 + 过渡 facade」模式：把 app 侧契约文件搬进 `client/packages/teampilot-agent-api/lib/src/history/`，原 app 路径改为 `export 'package:teampilot_agent_api/teampilot_agent_api.dart' show ...;` facade，27 个下游 import 与 9 个 CLI 实现零改动。`ResumeContext.fs` 由 app `Filesystem` 改为端口 `AgentFileSystem`；因 `Filesystem implements AgentFileSystem` 且 9 个 CLI 里 `ctx.fs` 的用法全在 7 成员端口方法集内，预计连带改动极小。首道门禁用「行为回归测试」而非改签名：`isTransportFailure` 保持 nullable（纯本地后端不需要分类器是有意设计），新增测试驱动 transport 错误穿过两处宿主的默认 resolver，挡住 1B-7 曾发生过的「静默丢 classifier」回归。

**Tech Stack:** Dart / Flutter；`package:teampilot_agent_api`（api 契约包）、`package:teampilot_common`、`package:ai_message_core`、`package:path`；测试一律 `RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart`。

## Global Constraints

- 只在 worktree `/home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a` 内操作；**永不触碰** `/home/hhoa/git/hhoa/teampilot/`（main checkout，有未提交工作）。
- **绝不直接调用 `flutter test`**；测试一律 `cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart <paths/options>`。内层 `cd <worktree>/client && flutter analyze --no-fatal-infos --no-fatal-warnings` 退出 0、`error •` 为 0。
- **merge main 后的 analyze 基线是 83 issues / 0 errors**（1B-7 时是 60；main 的 114 个提交带来 23 条新的非致命 issue）。不要为了回到 60 去改 main 的代码。
- `teampilot-agent-api` 依赖白名单：`flutter` (SDK)、`path`、`teampilot_common`、`ai_message_core`。不得 import `package:teampilot/`（app）、不得 import 其它 `teampilot_agent_*` 包（含自引用）；`lib/ports.dart` 保持零 Flutter（只 export `src/agent_ports.dart`）。
- app 源码不得 import/export 具体 agent 包（`teampilot_agent_*`）—— 过渡 facade 例外：`export 'package:teampilot_agent_api/teampilot_agent_api.dart' show ...;` 是允许的。
- facade 形式固定：`//` 行注释（不是 `///`）+ 单条 `export 'package:...' show <symbols>;`；facade 内无声明、无 `import`（`cli_capability.dart` 的 typedef 别名是 1B-6 既有例外，不在本检查点改）。
- 凡改 `client/packages/**/lib` 的 Task **必须**显式跑边界门禁：`RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agents-bundle test/agent_boundary_test.dart` → 8/8（root `flutter analyze` 不覆盖该门禁，1B-7 Task 4 的教训）。
- `--package` 运行 / `flutter pub get` 会重写 `pubspec.lock`：提交前 `git -C <worktree> restore` 或 `git checkout --` 还原全部锁文件漂移（merge 后工作树基线是干净的 merge index，**不要**用 `git restore --staged` 丢掉 merge 结果）。永不提交 `pubspec.lock` 或 `build/`。
- `client/packages/teampilot-agents/teampilot-agents-bundle/lib/register_all.g.dart` 必须 byte-identical：sha256 `e5777f2bf5034d08ca83b87aa785a58cae05670cafd07cb400b63735a634f985`。
- 每个 Task **一个 commit**（保证每个 commit 可编译，1B-7 Task 2 的教训）；仅显式路径 `git add`，不用 `git add -A` / `git commit -a`。
- 不 merge、不开 PR；`dart format` 只跑本 Task 碰过的文件；搬迁文件 byte-faithful，除明确列出的 import 重写 / 类型改写外不得改逻辑、常量、顺序、文档声明。
- **全量 suite 基线（见「启动前置」）**：merge main 后基线含 3 个 main 侧确定性断言失败 + 1 个偶发 `loading` 抖动。本检查点**不修产品代码/测试去让它们变绿**；Task 4 验收须区分「基线已有失败」与「1B-8 新增失败」，任何新增失败都是 `BLOCKED`。

---

## 启动前置：merge main 入口复核（2026-11-12，已完成）

按 §15.8 / §16.7 / §17.8「1B 检查点启动时须在当时主干基准重新确认全量 suite」执行，由 controller 完成，**不是本计划的 Task**。

- **merge commit** `5cc181ce5`，双亲 `0de211935`（1B-7 收尾）+ `09de7295b`（main 最新 tip；会话期间 main 由 `78454bab4` 前进到该 merge）。merge 后 `main` **是** HEAD 的祖先、`HEAD..main = 0`、`main..HEAD = 82`——后续合并回 main 为零冲突快进。
- **唯一冲突** `client/tool/run_tests.dart` 的语义合并：main 的 `--reuse` / `--no-wait` / `TestRunStore` / `withTestSuiteLock(wait:)` 与分支的 `--package` / `extractPackageOption` / `packageNeedsFlutter` 全部保留；新增两点：(1) `--package` 运行强制 `scope = 'scoped'`，避免空 `flutterArgs` 被 `classifyScope` 判为 `'full'` 而误记录/误复用为全量 suite；(2) `_runFlutterTest` 增加 `String? executable` / `String? workingDirectory` 两个可选参数供 path package 使用。验证：`dart analyze tool/run_tests.dart` 无问题、`dart format` 通过、工具单测 `+16: All tests passed!`、`--package packages/teampilot-common` `+29: All tests passed!`。
- **submodule** `dartssh2` / `shared_ui` 的 gitlink 按 main 指针（`be3d9c44` / `ae3ae891`），`git submodule update --init` 已同步工作树。
- **merge 后验证**：`flutter analyze` **83 issues / 0 errors**；4 包 common 29 / api 41 / claude 5 / bundle 10；边界门禁 8/8；生成物 sha256 `e5777f2b…f985` 不变；工作树干净。
- **全量 suite（唯一一次，`/tmp/1b8-entry-suite.log`，28072 行）**：`13:00 +12540 ~2 -4: Some tests failed.`，**EXIT=1**。`[E]`=4、`Some tests failed`=1、`Address already in use`=0。四个失败：
  1. `test/services/chat/team_generation/team_generation_job_store_test.dart: loading ...`（纯加载抖动，单跑消失）；
  2. `test/pages/onboarding/work_home_step_test.dart: saving SSH profile alone does not call onBound`（`RangeError (index)` in Flutter finder）；
  3. `test/pages/startup_gate_test.dart: save does not clear gate`（`RangeError (index)` / `enterText` 异常）；
  4. `test/integration/home_unreachable_boot_test.dart: app_shell home-resilience wiring (source pins) cubit/coordinator hooks read the live home id`（`Expected: contains 'profileId == activeHomeProfileId'`）。
- **单跑确认**（4 个文件一起）：`+26 -3: Some tests failed.`，3 个断言失败**全部复现**，只有 loading 抖动消失 → **不是环境/并发噪声**，不套用 §16.7 / §17.8 的「限定非回归认定」（那些裁决对象都是单跑全过的抖动）。
- **定性（实测证据）**：3 个断言失败源自 **main 基线自身的不一致**，与 1B 分支、与本次 merge 操作均无关：
  - 3 个测试文件及其产品代码在 merge 树上**完全等于 main 版**（`git diff --stat main..HEAD -- <3 测试> <app_shell.dart> <work_home_step.dart> <startup_gate.dart>` 为空；1B 期间分支对这 3 个测试零改动）；
  - `main:client/test/integration/home_unreachable_boot_test.dart` 期望 `'profileId == activeHomeProfileId'`，而 `main:client/lib/app/app_shell.dart` **不含**该串；
  - 1B-7 收尾的全量 suite（`+12334 ~2 -2`）失败集合是 `embedded_ssh_server` + raw_socket，没有这 3 个。
- **裁决**：如实记录基线，**不授予任何全量 suite 失败豁免**（这些不是噪声、也不是本检查点回归）；「全量 suite 必须绿」invariant 对 1B-8 及其后继续有效。建议由 main 侧修复这 3 个不一致（属 SSH/onboarding/startup-gate 域，不在 Spec 1 范围）；1B-8 不动它们。Task 4 验收若出现这 3 个之外的任何失败，一律 `BLOCKED`。

## Scope Check

merge main 后重新实测（不照抄 §22.5）：

| 项 | 实测 |
|---|---|
| `ResumeContext` | `client/lib/services/cli/registry/capabilities/ai_history_capability.dart:90`，`final Filesystem fs;`（:106）；11 个文件引用（`session_lifecycle_service.dart` + 9 个 CLI `history/ai_history_capability.dart` + 定义文件） |
| 该文件闭包 | **7 个文件，零 Flutter**：`ai_history_page.dart` / `session_history_context.dart`（均已是 facade→api）、`subagent_side_resolver.dart` / `tool_result_enricher.dart`（facade→api）、`cli_capability.dart`（typedef→`AgentCapability`）、`io/filesystem.dart`（**唯一 app 实体**）、自身；pkgs = `ai_message_core` / `path` / `teampilot_agent_api` |
| 该文件的公共符号 | 8 个：`AiTranscriptPageReader`、`AiTranscriptLineAppend`、`AiTranscriptIncrementalResult`、`AiTranscriptIncrementalState`、`AiTranscriptIncrementalRefresher`、`ResumeBinding`、`ResumeContext`、`AiHistoryCapability`；另 `export ai_history_page.dart`（`AiHistoryCursor` / `AiHistoryPage`） |
| 外部类型来源 | `AiTranscriptBundle` / `AiTranscriptAdapter` / `AiEditToolTargetResolver` / `AiToolFileTargetResolver` / `AiShellToolTargetResolver` / `AiToolCallCategoryResolver` **全部来自 `ai_message_core`**（api 已声明该依赖，1B-7 Task 3）→ 迁入 api 零障碍 |
| 下游 import 面 | 27 个 app 文件 import `capabilities/ai_history_capability.dart`（`session_repository.dart`、`ai_history_loader.dart`、`jsonl_transcript_page_reader.dart`、各 `*_tool.dart`、`pages/chat/*` 等）→ facade 的 show list 必须完整 |
| 9 个 CLI 的 `ctx.fs` 用法 | 全在 7 成员端口方法集内：`fs: ctx.fs`（传给 `SessionHistoryContext` 或 `aiHistoryPathLiveCacheToken`，形参已是 `AgentFileSystem`）、`ctx.fs.pathContext` / `listDir` / `readString`；`pageFilesystem` 为 `Filesystem?`，赋给端口参数合法 → **预计 9 CLI 零改动**（以 analyze 为准） |
| 首道门禁对象 | 两处宿主 `claude/…/ai_history_capability.dart:21-24`、`flashskyai/…/ai_history_capability.dart:20-23` **已**传 `isTransportFailure: isStorageTransportFailure`；api 侧 9 处无参 `ClaudeCompatibleSideResolver()` 是测试 fixture（本地后端 classifier 为 null 是有意设计）→ 门禁用行为测试，不改签名 |
| (c) `mcp_capability` / `acp_background_*` | `mcp_capability.dart` 有 3 个 `required Filesystem fs`，`acp_background_liveness_capability.dart` / `acp_background_transcript_capability.dart` 各 1 个；`McpCapability` 相关文件 20 个；改形参会强制 9 个 CLI 实现同步改签名（§21.4 第 4 条）→ **defer 到 1B-9** |
| (d) 分页读取器 | `jsonl_transcript_page_reader.dart` 已全面使用 `AgentFileSystem`（`final AgentFileSystem? fs`、`_boundFs`、3 个 helper 形参），但文件仍 import `jsonl_page_worker.dart` 等 app isolate 文件 → **defer**（离开 app 需宿主 hook 决策） |
| (e) 生产接线 | `AppAgentLogger` 已存在并被 4 处使用；`AgentContext(` / `AgentPorts` 生产装配**尚不存在**；需 §20.5(c) registry 桥接 → **defer** |

main 的 114 个提交**未触碰** `client/packages/teampilot-agent-api` / `teampilot-common` / `teampilot-agents`（`git diff --stat 0de211935..5cc181ce5 -- client/packages/...` 为空），1B-7 交付完整保留。

## File Structure

| 路径 | 职责 | 本检查点动作 |
|---|---|---|
| `client/packages/teampilot-agent-api/lib/src/history/ai_history_capability.dart` | `AiHistoryCapability` 契约族（8 个公共符号）+ `ResumeContext`（端口化后的 `fs`） | **新建**（Task 3，从 app 迁入） |
| `client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart` | api barrel | **改**（Task 3，+1 行 export） |
| `client/packages/teampilot-agent-api/test/history/ai_history_capability_test.dart` | api 侧契约一致性测试 | **新建**（Task 3） |
| `client/lib/services/cli/registry/capabilities/ai_history_capability.dart` | app 过渡 facade | **改**（Task 2 端口化 → Task 3 变 facade） |
| `client/test/services/cli/registry/capabilities/history/host_wiring_test.dart` | 首道门禁：两处宿主默认 resolver 的 transport 传播 | **新建**（Task 1） |
| 9 个 `client/lib/services/cli/*/capabilities/history/ai_history_capability.dart` | 各 CLI 的 `AiHistoryCapability` 实现 | 预计零改动；仅在 analyze 报错时做 type-only 跟进（Task 2） |
| 27 个下游 import 文件 | 通过 facade 解析契约 | **零改动**（Task 3 验证） |
| `docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md` | §23 完成记录 | **改**（Task 4，append-only） |

---

### Task 1: 首道门禁 — host-wiring 回归测试

**必须在任何 rewiring 之前完成**（§22.5 末段、1B-7 最终 review 的最高优先级 deferral）。零产品代码改动，只加测试。

**Files:**
- Create: `client/test/services/cli/registry/capabilities/history/host_wiring_test.dart`

**Interfaces:**
- Consumes: `ClaudeAiHistoryCapability()` / `FlashskyaiAiHistoryCapability()` 的 `SubagentSideResolver subagentSideResolver` getter（两处宿主已传 `isTransportFailure: isStorageTransportFailure`）；`AgentFileSystem` / `AgentFileStat` / `SessionHistoryContext` / `SubagentSideResolver`（`package:teampilot_agent_api/teampilot_agent_api.dart`）；`AiToolCallPart`（`package:ai_message_core/ai_message_core.dart`）。
- Produces: 无（纯门禁测试）。

- [ ] **Step 1: 写失败测试**

新建 `client/test/services/cli/registry/capabilities/history/host_wiring_test.dart`：

```dart
import 'package:ai_message_core/ai_message_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot/services/cli/claude/capabilities/history/ai_history_capability.dart';
import 'package:teampilot/services/cli/flashskyai/capabilities/history/ai_history_capability.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  // Both hosts must inject `isStorageTransportFailure` into their default
  // side resolver. 1B-7 once silently dropped that wiring; this test makes
  // a missing (or always-false) classifier a hard failure.
  final hosts = <String, SubagentSideResolver>{
    'claude': const ClaudeAiHistoryCapability().subagentSideResolver,
    'flashskyai': const FlashskyaiAiHistoryCapability().subagentSideResolver,
  };

  for (final entry in hosts.entries) {
    test('${entry.key} default resolver propagates transport failures',
        () async {
      final ctx = SessionHistoryContext(
        fs: const _TransportClosedFs(),
        taskId: 't1',
        env: const {},
        transcriptRoots: const ['/root'],
        bucket: 'b',
      );
      await expectLater(
        entry.value.resolve(
          part: AiToolCallPart(toolCallId: 'c1', toolName: 'agent'),
          ctx: ctx,
          parentHandle: null,
          rootTranscriptPath: '/root/projects/b/t1.jsonl',
        ),
        throwsA(isA<StateError>()),
      );
    });
  }
}

/// `isStorageTransportFailure` matches the literal 'transport is closed'
/// (services/storage/storage_failure.dart), so a plain StateError with that
/// text is enough to exercise the injected classifier.
final class _TransportClosedFs implements AgentFileSystem {
  const _TransportClosedFs();

  @override
  p.Context get pathContext => p.posix;

  @override
  Future<AgentFileStat> stat(String path) async =>
      const _Stat(isDirectory: true);

  @override
  Future<String?> readString(String path) async => null;

  @override
  Future<List<int>?> readBytes(String path) async => null;

  @override
  Future<List<int>?> readBytesRange(
    String path,
    int offset,
    int length,
  ) async =>
      null;

  @override
  Future<List<AgentDirEntry>> listDir(String path) async {
    throw StateError('transport is closed: $path');
  }

  @override
  Future<List<AgentDirEntry>> listDirRecursive(String path) async => const [];
}

/// `_metaDirSig` gates `listDir` behind `stat(dir).isDirectory`, so the fake
/// must report a directory or the transport error is never reached.
final class _Stat implements AgentFileStat {
  const _Stat({this.isDirectory = false});

  @override
  bool get exists => true;
  @override
  bool get isFile => false;
  @override
  final bool isDirectory;
  @override
  int? get size => null;
  @override
  DateTime? get mtime => null;
}
```

- [ ] **Step 2: 运行确认它真的能挡回归**

```bash
cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart test/services/cli/registry/capabilities/history/host_wiring_test.dart
```

Expected: `+2: All tests passed!`（当前两处宿主已正确接线，测试应为绿）。

再做一个**临时**反向验证（不提交）：把 `client/lib/services/cli/claude/capabilities/history/ai_history_capability.dart` 里 `isTransportFailure: isStorageTransportFailure,` 临时改成 `isTransportFailure: (_) => false,`，重跑同一命令应 `+1 -1: Some tests failed.`；随后**立即** `git checkout -- <该文件>` 还原。把两次输出写进 Task 1 report。这一步证明门禁不是重言式。

- [ ] **Step 3: 验证基线未动**

```bash
cd <worktree>/client && flutter analyze --no-fatal-infos --no-fatal-warnings 2>&1 | tail -3
```

Expected: `83 issues found.`，`error •` 计数 0。锁文件如有漂移，`git -C <worktree> checkout -- client/pubspec.lock` 还原。

- [ ] **Step 4: 提交**

```bash
cd <worktree> && git add client/test/services/cli/registry/capabilities/history/host_wiring_test.dart && git commit -m "test(cli): gate host wiring of the transport-failure classifier"
```

---

### Task 2: `ResumeContext.fs` → `AgentFileSystem`

文件仍在 app；只做类型倒置 + import 替换，不搬迁。

**Files:**
- Modify: `client/lib/services/cli/registry/capabilities/ai_history_capability.dart:3`、`:106`
- （条件）Modify: 9 个 `client/lib/services/cli/*/capabilities/history/ai_history_capability.dart` 中 analyze 报错者，type-only

**Interfaces:**
- Consumes: `AgentFileSystem`（`package:teampilot_agent_api/ports.dart`）；`Filesystem implements AgentFileSystem`（1B-3 起）。
- Produces: `ResumeContext.fs` 静态类型为 `AgentFileSystem`，Task 3 迁入 api 时不再需要 `io/filesystem.dart` import。

- [ ] **Step 1: 改两行**

`client/lib/services/cli/registry/capabilities/ai_history_capability.dart`：

```dart
// line 3 — old
import '../../../io/filesystem.dart';
// line 3 — new
import 'package:teampilot_agent_api/ports.dart';
```

```dart
// line 106 — old
  final Filesystem fs;
// line 106 — new
  final AgentFileSystem fs;
```

其余 199 行不动。构造点 `services/chat/session/session_lifecycle_service.dart:1629` 的 `fs: roots.fs` 保持原样（`Filesystem` 值可直接赋给端口）。

- [ ] **Step 2: RED→GREEN 用 analyze 兜底**

```bash
cd <worktree>/client && flutter analyze --no-fatal-infos --no-fatal-warnings 2>&1 | tail -30
```

Expected: `83 issues found.`，`error •` 计数 0。若报 `The argument type 'AgentFileSystem' can't be assigned to 'Filesystem'` 之类错误，定位到具体 CLI 文件，把那个 helper 的形参类型从 `Filesystem` 改为 `AgentFileSystem`（**只改类型标注，不改逻辑/默认值/方法体**），并在 report 里逐个列出。不要改 9 个 CLI 的 `pageFilesystem`（`Filesystem?` 赋给端口参数合法）。

- [ ] **Step 3: 定向回归**

```bash
cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart test/services/chat/session/ai_history_loader_test.dart test/services/chat/session/subagent_attachment_inflater_test.dart test/services/cli/registry/ai_history_capability_wiring_test.dart test/services/chat/session/session_lifecycle_service_test.dart
```

Expected: 全部 `All tests passed!`（若 `session_lifecycle_service_test.dart` 不存在，换成 `grep -rln "ResumeContext(" client/test` 命中的测试文件）。记录实际文件与计数。

- [ ] **Step 4: api 包与门禁回归**

```bash
cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agent-api
```
Expected: `+41: All tests passed!`（本 Task 不改 api，计数不变）。本 Task 不改 `packages/**/lib`，门禁可省；若 Task 2 意外动了 api 文件则必须跑门禁 8/8。

- [ ] **Step 5: 还原锁文件并提交**

```bash
cd <worktree> && git checkout -- client/pubspec.lock client/packages/teampilot-agent-api/pubspec.lock 2>/dev/null; git status --short
git add <本 Task 实际改动的文件，显式列出> && git commit -m "refactor(cli): type ResumeContext.fs through the AgentFileSystem port"
```

---

### Task 3: `ai_history_capability.dart` 契约族迁入 api + facade

**Files:**
- Create: `client/packages/teampilot-agent-api/lib/src/history/ai_history_capability.dart`
- Modify: `client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart`
- Modify: `client/lib/services/cli/registry/capabilities/ai_history_capability.dart`（→ facade）
- Create: `client/packages/teampilot-agent-api/test/history/ai_history_capability_test.dart`
- Verify: 27 个下游 import 文件、9 个 CLI 实现**零改动**

**Interfaces:**
- Consumes: Task 2 的 `ResumeContext.fs: AgentFileSystem`；api 内已有的 `src/history/{ai_history_page,session_history_context,subagent_side_resolver,tool_result_enricher}.dart`、`src/agent_capability.dart`、`src/agent_ports.dart`；`package:ai_message_core`。
- Produces: api barrel export 全部 8 个契约符号；app facade re-export 全部 8 个符号 + `AiHistoryCursor` / `AiHistoryPage`。

- [ ] **Step 1: 搬迁文件（byte-faithful + 明确重写）**

把 200 行 `client/lib/services/cli/registry/capabilities/ai_history_capability.dart` 复制到 `client/packages/teampilot-agent-api/lib/src/history/ai_history_capability.dart`，**仅**改以下 import 行与 1 处 `implements`：

```dart
// 原（app）
import 'package:ai_message_core/ai_message_core.dart';

import '../../../io/filesystem.dart';
import '../../../chat/conversation/history/ai_history_page.dart';
import '../../../chat/conversation/history/session_history_context.dart';
import '../cli_capability.dart';
import 'history/subagent_side_resolver.dart';
import 'history/tool_result_enricher.dart';

export '../../../chat/conversation/history/ai_history_page.dart';
```

```dart
// 新（api，全部为包内相对路径）
import 'package:ai_message_core/ai_message_core.dart';

import '../agent_capability.dart';
import '../agent_ports.dart';
import 'ai_history_page.dart';
import 'session_history_context.dart';
import 'subagent_side_resolver.dart';
import 'tool_result_enricher.dart';

export 'ai_history_page.dart';
```

并把 `abstract interface class AiHistoryCapability implements CliCapability {`（:136）改为 `implements AgentCapability {`。**其余所有行（含 8 个声明、200 行文档、enum 顺序、默认实现）逐字不动**。文件内不得出现 `package:teampilot/` 或 `package:teampilot_agent` 自引用；`@immutable` / `@visibleForTesting` 若存在，取自 `package:flutter/foundation.dart`（本文件实测无 meta 注解，若有则照 1B-7 先例处理）。

- [ ] **Step 2: api barrel 加一行 export**

`client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart` 末尾追加：

```dart
export 'src/history/ai_history_capability.dart';
```

- [ ] **Step 3: app 原路径改为 facade**

`client/lib/services/cli/registry/capabilities/ai_history_capability.dart` 全文替换为：

```dart
// Contract lives in package:teampilot_agent_api/history (Spec 1/1B-8, §5.2).
// Re-export keeps all existing relative imports resolving without changes.
export 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show
        AiHistoryCapability,
        AiHistoryCursor,
        AiHistoryPage,
        AiTranscriptIncrementalRefresher,
        AiTranscriptIncrementalResult,
        AiTranscriptIncrementalState,
        AiTranscriptLineAppend,
        AiTranscriptPageReader,
        ResumeBinding,
        ResumeContext;
```

`AiHistoryCursor` / `AiHistoryPage` 必须包含：原文件 `export ai_history_page.dart`，27 个下游中有通过本路径使用它们的。若 `flutter analyze` 报 undefined，按实际缺失符号补进 show list（**不得**改成无 `show` 的裸 export）。

- [ ] **Step 4: 写 api 侧契约测试**

新建 `client/packages/teampilot-agent-api/test/history/ai_history_capability_test.dart`：

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../../../lib/src/history/ai_history_capability_test_support.dart';
```

不要引入额外 support 文件——直接在本文件内写最小 fake，覆盖两点真实行为：

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  test('ResumeContext.fs is the port type and accepts a host Filesystem value',
      () {
    const ctx = ResumeContext(
      fs: _Fs(),
      toolValue: 'claude',
      taskId: 't1',
      env: {},
      transcriptRoots: ['/root'],
      bucket: 'b',
    );
    final AgentFileSystem fs = ctx.fs;
    expect(fs.pathContext, p.posix);
  });

  test('AiHistoryCapability is an AgentCapability', () {
    // Static assignability: the migrated contract still satisfies the marker
    // the app's CliToolDefinition.capabilities (Iterable<CliCapability>) uses.
    expect(
      const _Cap() is AgentCapability,
      isTrue,
      reason: 'AiHistoryCapability must implement AgentCapability',
    );
  });
}

final class _Cap implements AiHistoryCapability {
  const _Cap();

  @override
  Future<AiTranscriptBundle?> locate(SessionHistoryContext ctx) async => null;
  @override
  AiTranscriptAdapter get adapter => throw UnimplementedError();
  @override
  AiTranscriptLineAppend? get lineAppend => null;
  @override
  String get tailFallbackPrefix => '';
  @override
  Set<String> get subagentToolNames => const {};
  @override
  SubagentSideResolver get subagentSideResolver => throw UnimplementedError();
  @override
  ToolResultEnricher get toolResultEnricher => throw UnimplementedError();
  @override
  Map<String, String> sessionEnv({String? toolRoot}) => const {};
  @override
  ResumeBinding get binding => ResumeBinding.postCaptured;
  @override
  Future<String?> detectNativeId(ResumeContext ctx) async => null;
  @override
  AiEditToolTargetResolver get editResolver => throw UnimplementedError();
  @override
  AiToolFileTargetResolver get fileResolver => throw UnimplementedError();
  @override
  AiShellToolTargetResolver get shellResolver => throw UnimplementedError();
  @override
  AiToolCallCategoryResolver get categoryResolver => throw UnimplementedError();
}

final class _Fs implements AgentFileSystem {
  const _Fs();
  @override
  p.Context get pathContext => p.posix;
  @override
  Future<AgentFileStat> stat(String path) async => throw UnimplementedError();
  @override
  Future<String?> readString(String path) async => null;
  @override
  Future<List<int>?> readBytes(String path) async => null;
  @override
  Future<List<int>?> readBytesRange(String p, int o, int l) async => null;
  @override
  Future<List<AgentDirEntry>> listDir(String path) async => const [];
  @override
  Future<List<AgentDirEntry>> listDirRecursive(String path) async => const [];
}
```

注意：`AiHistoryCapability` 的 getter/方法以 `sed -n '136,200p' <源文件>` 的**实际签名**为准；上表是勘察时的清单，实现者须逐字核对，缺失或多余的 override 以 `flutter analyze` 报错为准修正，不得改动契约本身。

- [ ] **Step 5: 全量回归（含门禁，不可省）**

```bash
cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agent-api
```
Expected: `+43: All tests passed!`（41 + 2 新测试；若 Step 4 的 override 数量导致不同测试数，记录实际值）。

```bash
cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agents-bundle test/agent_boundary_test.dart
```
Expected: `+8: All tests passed!`（8/8）；再跑 `grep -rn "package:teampilot" client/packages/teampilot-agent-api/lib` 期望 0 行、`grep -rn "package:teampilot_agent" client/packages/teampilot-agent-api/lib` 期望 0 行。

```bash
cd <worktree>/client && flutter analyze --no-fatal-infos --no-fatal-warnings 2>&1 | tail -5
```
Expected: `83 issues found.`，`error •` 计数 0（**这是 27 个下游零改动的判据**：任何一个 undefined 都会变成 error）。

```bash
cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart test/services/chat/session/ai_history_loader_test.dart test/services/chat/session/ai_history_locator_test.dart test/services/chat/session/subagent_attachment_inflater_test.dart test/services/cli/registry/ai_history_capability_wiring_test.dart test/services/chat/conversation/history/jsonl_transcript_page_reader_test.dart
```
Expected: 全部 `All tests passed!`（记录实际文件与计数；不存在的文件用 `grep -rln "ai_history_capability.dart" client/test` 的结果替换）。

- [ ] **Step 6: 提交（单 commit）**

```bash
cd <worktree> && git checkout -- client/pubspec.lock client/packages/teampilot-agent-api/pubspec.lock client/packages/teampilot-agents/teampilot-agents-bundle/pubspec.lock 2>/dev/null; git status --short
git add client/packages/teampilot-agent-api/lib/src/history/ai_history_capability.dart client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart client/packages/teampilot-agent-api/test/history/ai_history_capability_test.dart client/lib/services/cli/registry/capabilities/ai_history_capability.dart && git commit -m "refactor(api): move AiHistoryCapability contracts behind the filesystem port"
```

---

### Task 4: 验收 + spec §23

**Files:**
- Modify: `docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md`（append §23，不动 §21/§22）

- [ ] **Step 1: 生成物确定性与门禁复核**

```bash
cd <worktree>/client && sha256sum packages/teampilot-agents/teampilot-agents-bundle/lib/register_all.g.dart
```
Expected: `e5777f2bf5034d08ca83b87aa785a58cae05670cafd07cb400b63735a634f985`。

```bash
cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-common && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agent-api && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agent-claude && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agents-bundle
```
Expected: 29 / 43 / 5 / 10，全部 `All tests passed!`。边界门禁 8/8（同 Task 3 Step 5 命令）再跑一次。

- [ ] **Step 2: 全量 suite（一次真实后台运行）**

```bash
cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart > /tmp/1b8-full-suite.log 2>&1; echo "EXIT=$?"
```
后台运行至真实完成（约 13 分钟），记录 **实际** EXIT、末行 `+N ~M -K`、`[E]` / `Some tests failed` / `Address already in use` 计数与失败清单。

**判据**：失败集合必须**恰好等于**启动前置记录的 3 个 main 侧失败（`work_home_step_test.dart` / `startup_gate_test.dart` / `home_unreachable_boot_test.dart`，可能再加 1 个偶发 `loading` 抖动）。出现任何**第 4 类**失败 → `BLOCKED`，如实上报日志行，**不修产品代码/测试去变绿、不发明豁免**。若 3 个基线失败全部消失（main 侧已修复），记录为基线改善，同样不属 1B-8 交付。

- [ ] **Step 3: 写 spec §23（append-only）**

在 `docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md` 末尾追加 `## 23. 1B-8 完成记录`，含：
- **23.1 交付提交**：Task 1–4 的 commit 哈希与标题（逐个 `git log -1 --format="%h %s"` 核对）；计划编写提交单列、不计入交付；启动前置 merge commit `5cc181ce5` 单列说明。
- **23.2 验证**：上述全部命令、退出码、关键输出行、4 包计数、门禁 8/8、生成物 sha、analyze 83/0、全量 suite 结果与「基线 3 失败集合」比对结论。
- **23.3 设计裁决**：(1) 首道门禁选「行为测试」而非「`isTransportFailure` 必填化」——实测 9 处无参构造是本地后端 fixture，nullable 是有意设计（§22.5 允许二选一）；(2) `ResumeContext.fs` 端口倒置是子类型方向变更，9 CLI 与构造点零改动；(3) `AiHistoryCapability` 契约族迁入 api 的闭包只 7 文件、零 Flutter、外部类型全在 `ai_message_core`，推翻 §22.5 对 (b) 难度预估；(4) facade show list 含 10 个符号（8 契约 + 2 个 `ai_history_page.dart` re-export），27 下游零改动由 analyze 0 error 证明。
- **23.4 `SDD-1B8-SCOPE-01`**：正式范围裁定，含实测证据——(c) `mcp_capability` 3 个 `Filesystem` 形参 / 20 个相关文件 / 9-CLI 签名约束；(d) 分页读取器已 `AgentFileSystem` 但仍依赖 app isolate worker；(e) `AppAgentLogger` 已接线 4 处但 `AgentContext` / `AgentPorts` 生产装配不存在；以及 §22.5 (a)(b) 已由本检查点完成、(c)(d)(e) 为具名 defer。明确声明这是**计划阶段范围裁定，不是全量 suite 失败豁免**，不授予任何豁免。
- **23.5 1B-9 精确入口**：(a) (c) 的 9-CLI `*Capability` 形参决策与 `mcp_capability` / `acp_background_*` 迁入；(b) (d) 分页读取器的宿主 hook 与 isolate worker；(c) (e) `AgentPorts` 装配 + `ClaudeTerminalBehavior` / `ClaudeChatInteraction` 进 claude 包（需 §20.5(c) registry 桥接）；(d) `CliTool → AgentId` / `Agent*` 重命名 / UI→`AgentUiFactory` / legacy adapter / facade 清理仍归 Spec 10；(e) 首道门禁后续：若 1B-9 改动 host wiring，先重跑 `host_wiring_test.dart`。
- **23.6 gate status**：Global Constraints 逐条满足表（含 analyze 83/0、生成物不变、门禁 8/8、锁文件还原、工作树干净、每个 commit 可编译、全量 suite 与基线比对）；如实结转本检查点 deferred minors；记录「main 基线 3 个确定性失败由 main 侧修复，1B-8 不修、未授予豁免」。

- [ ] **Step 4: 提交**

```bash
cd <worktree> && git checkout -- client/pubspec.lock client/packages/teampilot-agent-api/pubspec.lock client/packages/teampilot-common/pubspec.lock client/packages/teampilot-agents/teampilot-agent-claude/pubspec.lock client/packages/teampilot-agents/teampilot-agents-bundle/pubspec.lock 2>/dev/null; git status --short
git add docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md && git commit -m "docs: record 1B-8 completion (AiHistoryCapability contracts into api)"
```

---

## 1B-9 入口（写实、非占位）

见 Task 4 Step 3 的 §23.5。本检查点**不**把 (c)(d)(e) 塞进 1B-8：它们分别需要 9-CLI 签名决策、宿主 hook 决策、以及 §20.5(c) 的 registry 生产接线桥，任一都超出「契约搬迁 + 端口倒置」的可独立验收范围。

## Self-Review 结论（作者自查）

- **Spec coverage**：§22.5 (a)(b) 由 Task 2/3 完成；首道门禁由 Task 1 完成；(c)(d)(e) 由 §23.4 具名 defer + §23.5 精确入口覆盖；§22.6 的 deferred minors（host-wiring gap）由 Task 1 关闭。
- **Placeholder scan**：无 `TBD` / `TODO` / `待补` / `Similar to Task N`；每个代码步骤都给了完整代码或明确的逐字改动对；Task 3 Step 4 的 override 清单以「实际签名为准 + analyze 兜底」明确写出，不是占位。
- **Type consistency**：`AgentFileSystem` / `AgentFileStat` / `AgentDirEntry` / `AgentLogger` 贯穿 Task 1–3 与 §22 一致；facade show list 的 10 个符号与 Scope Check 表一致；`ResumeContext.fs` 在两个 Task 中同为 `AgentFileSystem`。
