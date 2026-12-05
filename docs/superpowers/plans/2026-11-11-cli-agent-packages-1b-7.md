# Spec 1/1B-7 — `SessionHistoryContext` 端口倒置 + claude 历史引擎进 api Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 履行 spec §21.5(a)(b)——把 `SessionHistoryContext.fs` 从 app 的 `Filesystem` 换成 api 的 `AgentFileSystem` 端口，从而把 7 个 history 契约/引擎文件搬进 `teampilot-agent-api`（`session_history_context`、`ai_history_page`、`subagent_side_resolver`、`tool_result_enricher`、claude `ai_transcript`、`workflow_resolver`、`subagent_side_transcript_path`，外加 claude-family 的 `compatible_side_resolver` / `compatible_tool_result_enricher` / `side_resolver`）。

**Architecture:** 端口按真实调用点再长两个只读方法（`readBytesRange` / `listDirRecursive`），`AgentLogger` 补齐 error/stackTrace（真实调用 `appLogger.w(msg, error:, stackTrace:)` 的形状）。`SessionHistoryContext` 进 api 后 `fs` 是端口；app 侧只有三类调用点需要跟进：分页读取器（`readBytesRange`）、tail 读取器（`readBytesRange` + `readBytes`）、opencode SQLite 路径解析（需要宿主 `Filesystem` 的本地快照优化 → 用 `if (fs is! Filesystem) return null;` 把端口值提升回宿主类型，生产环境恒真）。其余 45 处构造点与 97 处 `ctx.fs.` 访问因为 `Filesystem implements AgentFileSystem`（子类型）而**一行不改**。搬入 api 的 claude-family 引擎从构造函数接收可选 `AgentLogger`，app 侧用新增的 `AppAgentLogger` 适配器注入，日志内容与参数不变。

**Tech Stack:** Dart 3.8+ / Flutter、`package:flutter_test`、`package:test`、`cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart <path/option>`、`flutter analyze --no-fatal-infos --no-fatal-warnings`、`git diff --exit-code`。

## Global Constraints

- **绝不直接调用 `flutter test`**；一律 `cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart <path/option>`。内层 `flutter analyze --no-fatal-infos --no-fatal-warnings`（退出 0、**`error •` 计数 0**；当前基线 **60** 条非致命 info/warning）。单文件用 `<path>`，整包用 `--package <path>`。
- 本机既有 lockfile-host 条件（`PUB_HOSTED_URL=pub.dev` vs 锁文件解析自 `pub.flutter-io.cn`）：`--package` / `flutter pub get` 会临时改写锁文件，提交前 `git -C <worktree> restore <path>` 还原。**不提交、不删除、不修改任何 `pubspec.lock` 或 `build/`。**
- **`teampilot-common` 零 Flutter，只允许 `package:ai_message_core`**（1B-6 门禁固化）；本计划不改 common。
- **`teampilot-agent-api` 不得 import `package:teampilot/`（app），不得 import 任何 `teampilot_agent_*` 包。** 允许依赖：`flutter`（SDK）、`path`、`teampilot_common`、`ai_message_core`（本计划 T3 起，因为 `subagent_side_resolver.dart` 真实 `import 'package:ai_message_core/ai_message_core.dart';`）。
- **`package:teampilot_agent_api/ports.dart` 必须零 Flutter**（只 export `src/agent_ports.dart`）。纯 Dart 宿主代码（`services/io/filesystem.dart`、isolate worker、history 读取器）只能 import `ports.dart`，不得 import 主 barrel。
- **agent 包不得出现 `package:teampilot/` 开头的 import**；app 源码不得 import/export 任何具体 agent 包。
- 能力接口沿用现有名字（`*Capability`、`CliCapability` 别名），不做 `Agent*` 重命名（Spec 10）。
- **过渡 facade 写法固定**：`//` 注释（不用 `///`）+ `export 'package:...' show <符号>;`；facade 只导出，不声明、不 `import`。
- **生成物 `register_all.g.dart` 必须不变**（sha256 `e5777f2bf5034d08ca83b87aa785a58cae05670cafd07cb400b63735a634f985`）；不触碰 `ClaudeAgentDefinition` 的类名 / 单参构造 / `@TeampilotAgent`。
- **本计划不改**：`app_shell.dart`、`CliBootstrap`、`built_in_cli_tools.dart`、`cli_tool_registry.dart`、`client/pubspec.yaml`、`models/team_config.dart`、任何 `*_tool.dart`、`services/cli/registry/capabilities/ai_history_capability.dart`（它持有 `ResumeContext`，见 Scope Check）。
- 每个 Task 结束都要 `git commit`；只提交本 Task 的文件、用显式路径，绝不 `git add -A` / `git commit -a`。
- **worktree 隔离（严格执行）**：只在 `/home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a/` 内用绝对路径操作；**绝不触碰主 checkout** `/home/hhoa/git/hhoa/teampilot/`（`main` 分支有未提交改动）。dispatch 时把 brief 里每条 `cd client` 替换成 `cd <worktree>/client`，git 用 `git -C <worktree>`。
- **不 merge、不 PR。** 不使用任何 IDE/MCP 辅助工具。

---

## Scope Check（1B-7 的边界，全部为实测）

§21.5 把 1B-7 定为「`SessionHistoryContext` 端口倒置 → 5 个 history 引擎进 api」。实测复核后按下列事实收敛（本计划编号 `SDD-1B7-SCOPE-01`，Task 6 写入 spec §22）：

1. **`SessionHistoryContext.fs` 的真实用量远小于 1B-6 记录的「196 处」**：1B-6 §21.4 的 196 是把所有名为 `ctx` 的对象的 `.fs` 都算进去了（含 `PluginWriteContext` 等）。按「参数类型声明为 `SessionHistoryContext` 的变量」重新统计：**97 处**，方法集只有 `pathContext` 47 / `stat` 20 / `listDir` 14 / `readString` 9 / `readBytes` 6 / `listDirRecursive` 1。**没有 write / remove / ensureDir** —— 端口只需再补 `listDirRecursive` 与 `readBytesRange`（后者用于分页/tail 读取器）。
2. **`SessionHistoryContext` 的 45 个构造点与 105 个 import 文件零改动**：`Filesystem implements AgentFileSystem`（1B-6），所以 `SessionHistoryContext(fs: someFilesystem)` 照旧成立，`ctx.fs.<port 方法>` 照旧能用。真正需要改的只有 3 个文件（分页读取器、tail 读取器、opencode SQLite 路径解析）。
3. **`ai_history_capability.dart` 不能在本检查点搬**：同一文件里还有 `ResumeContext`（`final Filesystem fs;`）与 `ResumeBinding`，`ResumeContext` 被 **11 个文件**（9 个 CLI + registry + `session_lifecycle_service`）使用，`services/cli` 下 `ctx.fs.` 合计 **155 处**（Session 与 Resume 混计）。把 `ResumeContext.fs` 端口化是独立的、同等规模的一步 → 归 1B-8，与 `AiHistoryCapability` 一起。
4. **`compatible_side_resolver.dart` 的 `storage_failure.dart` import 是死 import**（全文只有第 12 行 import，无任何 `StorageFailure` 引用），搬迁时直接删掉；它真正的外部依赖只有 `appLogger.w(...)`（4 处）→ 由注入的 `AgentLogger` 取代。
5. **`jsonl_transcript_page_reader.dart` / `ai_transcript_tail_reader.dart` 只需要只读端口**（`stat` / `readBytesRange` / `readBytes`）。**`resolveOpencodeSqliteReadPath` 是唯一需要宿主 `Filesystem` 的地方**：它用 `fs is LocalFilesystem` 判断本地直读、并在远程后端走快照复制（`_sqliteStoreFingerprint` / `copyOpencodeSqliteSnapshot` 都以 `Filesystem` 为形参）。处理方式：形参改 `AgentFileSystem`，函数体首行 `if (fs is! Filesystem) return null;` 提升回宿主类型（生产恒真；`.fs` 的运行时对象永远是 `Filesystem`）。

**因此 1B-7 的范围（六个 Task）**：

| Task | 内容 |
|------|------|
| 1 | 端口扩展：`AgentFileSystem` += `readBytesRange` / `listDirRecursive`；`AgentLogger` += `{Object? error, StackTrace? stackTrace}`；app 新增 `AppAgentLogger`；7 个 `AgentFileSystem` stub + 3 个 `AgentLogger` stub 同步 |
| 2 | `session_history_context.dart` → api，`fs` → `AgentFileSystem`；3 处 app 侧调用点跟进 |
| 3 | 3 个 history 契约 → api（`ai_history_page` / `subagent_side_resolver` / `tool_result_enricher`）+ api 加 `ai_message_core` 依赖 |
| 4 | claude 历史读取引擎 → api（`ai_transcript` / `workflow_resolver` / `subagent_side_transcript_path`） |
| 5 | claude-family 兼容解析引擎 → api（`compatible_tool_result_enricher` / `compatible_side_resolver` / `side_resolver`）+ `AgentLogger` 注入 |
| 6 | 门禁复核、生成物确定性、全量 suite、spec §22 |

**具名 defer（写入 §22）**：`ai_history_capability.dart`（含 `ResumeContext` / `ResumeBinding` / `detectNativeId`）、`ResumeContext.fs` 端口化、`jsonl_transcript_page_reader` 进 api、`mcp_capability` / `acp_background_*`（需 9 CLI 形参决策）、任何能力**实现**进 claude 包（需 §20.5(c) 生产接线）、`CliTool → AgentId`（Spec 10）。

## File Structure

```
client/packages/teampilot-agent-api/
  pubspec.yaml                                   # 改：+ ai_message_core（Task 3）
  lib/teampilot_agent_api.dart                   # 改：+ 本轮全部新 export（Task 2/3/4/5）
  lib/src/agent_ports.dart                       # 改：2 个文件系统方法 + AgentLogger 签名（Task 1）
  lib/src/history/session_history_context.dart   # 新建：app 搬入，fs → AgentFileSystem（Task 2）
  lib/src/history/ai_history_page.dart           # 新建（Task 3）
  lib/src/history/subagent_side_resolver.dart    # 新建（Task 3）
  lib/src/history/tool_result_enricher.dart      # 新建（Task 3）
  lib/src/history/subagent_side_transcript_path.dart  # 新建（Task 4）
  lib/src/claude_family/ai_transcript.dart       # 新建（Task 4）
  lib/src/claude_family/workflow_resolver.dart   # 新建（Task 4）
  lib/src/claude_family/compatible_side_resolver.dart      # 新建（Task 5）
  lib/src/claude_family/compatible_tool_result_enricher.dart  # 新建（Task 5）
  lib/src/claude_family/side_resolver.dart       # 新建（Task 5）
  test/agent_ports_test.dart                     # 改：新端口成员 + logger 签名（Task 1）
  test/agent_context_test.dart                   # 改：stub 同步（Task 1）
  test/history/session_history_context_test.dart # 新建（Task 2）
  test/history/ai_history_contracts_test.dart    # 新建（Task 3）
  test/claude_family/history_engine_test.dart    # 新建（Task 4/5 追加用例）
client/
  lib/services/io/filesystem.dart                # 改：+ 2 个 @override（Task 1）
  lib/services/cli/registry/agent_ports/app_agent_logger.dart  # 新建（Task 1）
  test/services/cli/registry/agent_ports/app_agent_logger_test.dart  # 新建（Task 1）
  lib/services/cli/agent_registration_test.dart  （test/）        # 改：stub 同步（Task 1）
  lib/services/chat/conversation/history/session_history_context.dart  # 改：facade（Task 2）
  lib/services/chat/conversation/history/jsonl_transcript_page_reader.dart  # 改：fs 类型（Task 2）
  lib/services/chat/conversation/history/ai_transcript_tail_reader.dart     # 改：fs 类型（Task 2）
  lib/services/cli/opencode/capabilities/native_session_id.dart             # 改：fs 类型 + 提升（Task 2）
  lib/services/chat/conversation/history/ai_history_page.dart               # 改：facade（Task 3）
  lib/services/cli/registry/capabilities/history/subagent_side_resolver.dart # 改：facade（Task 3）
  lib/services/cli/registry/capabilities/history/tool_result_enricher.dart   # 改：facade（Task 3）
  lib/services/chat/conversation/history/subagent_side_transcript_path.dart  # 改：facade（Task 4）
  lib/services/cli/claude/capabilities/history/ai_transcript.dart            # 改：facade（Task 4）
  lib/services/cli/claude/capabilities/history/workflow_resolver.dart        # 改：facade（Task 4）
  lib/services/cli/claude/capabilities/history/compatible_side_resolver.dart # 改：facade（Task 5）
  lib/services/cli/claude/capabilities/history/compatible_tool_result_enricher.dart  # 改：facade（Task 5）
  lib/services/cli/claude/capabilities/history/side_resolver.dart            # 改：facade（Task 5）
  lib/services/cli/claude/capabilities/history/ai_history_capability.dart    # 改：注入 AppAgentLogger（Task 5）
  lib/services/cli/flashskyai/capabilities/history/ai_history_capability.dart # 改：注入 AppAgentLogger（Task 5）
  packages/teampilot-agents/teampilot-agent-claude/test/{roster_activity_capability,claude_agent_definition}_test.dart  # 改：stub 同步（Task 1）
docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md  # 改：追加 §22（Task 6）
```

---

### Task 1: 端口扩展（`readBytesRange` / `listDirRecursive` / logger 签名）+ `AppAgentLogger`

**Files:**
- Modify: `client/packages/teampilot-agent-api/lib/src/agent_ports.dart`
- Modify: `client/packages/teampilot-agent-api/test/agent_ports_test.dart`
- Modify: `client/packages/teampilot-agent-api/test/agent_context_test.dart`
- Modify: `client/packages/teampilot-agent-api/test/history/pinned_transcript_probe_test.dart`
- Modify: `client/packages/teampilot-agent-api/test/history/ai_history_cache_token_test.dart`
- Modify: `client/lib/services/io/filesystem.dart`
- Create: `client/lib/services/cli/registry/agent_ports/app_agent_logger.dart`
- Create: `client/test/services/cli/registry/agent_ports/app_agent_logger_test.dart`
- Modify: `client/test/services/cli/agent_registration_test.dart`
- Modify: `client/packages/teampilot-agents/teampilot-agent-claude/test/roster_activity_capability_test.dart`
- Modify: `client/packages/teampilot-agents/teampilot-agent-claude/test/claude_agent_definition_test.dart`

**Interfaces:**
- Consumes: 1B-6 的 `AgentFileSystem` / `AgentFileStat` / `AgentDirEntry` / `AgentLogger`；`package:path`。
- Produces:
  ```dart
  abstract interface class AgentFileSystem {
    p.Context get pathContext;
    Future<AgentFileStat> stat(String path);
    Future<String?> readString(String path);
    Future<List<int>?> readBytes(String path);
    /// Up to [length] bytes from [offset]. Null if missing. Shorter at EOF.
    Future<List<int>?> readBytesRange(String path, int offset, int length);
    Future<List<AgentDirEntry>> listDir(String path);
    Future<List<AgentDirEntry>> listDirRecursive(String path);
  }

  abstract interface class AgentLogger {
    void info(String message, {Object? error, StackTrace? stackTrace});
    void warning(String message, {Object? error, StackTrace? stackTrace});
  }
  ```
  app 新增 `final class AppAgentLogger implements AgentLogger`（`const AppAgentLogger()`，委托 `appLogger.i` / `appLogger.w`）。

- [ ] **Step 1: 写失败测试**

在 `client/packages/teampilot-agent-api/test/agent_ports_test.dart` 追加（文件尾部，`main()` 之内）：

```dart
  test('AgentFileSystem exposes ranged reads and recursive listing', () async {
    final fs = _FakeFileSystem();
    expect(await fs.readBytesRange('/a', 0, 4), [1, 2, 3, 4]);
    expect(await fs.listDirRecursive('/a'), isEmpty);
  });

  test('AgentLogger carries error and stackTrace like the host logger', () {
    final logger = _FakeLogger();
    final error = StateError('boom');
    final trace = StackTrace.current;
    logger.warning('w', error: error, stackTrace: trace);
    logger.info('i');
    expect(logger.lastLevel, 'info: i');
    expect(logger.lastError, error);
  });
```

并在 `_FakeFileSystem` 里补两个成员、文件尾部加 `_FakeLogger`：

```dart
  @override
  Future<List<int>?> readBytesRange(String path, int offset, int length) async =>
      const [1, 2, 3, 4];

  @override
  Future<List<AgentDirEntry>> listDirRecursive(String path) async => const [];
```

```dart
final class _FakeLogger implements AgentLogger {
  Object? lastError;
  String? lastLevel;

  @override
  void info(String message, {Object? error, StackTrace? stackTrace}) {
    lastLevel = 'info: $message';
    lastError = error;
  }

  @override
  void warning(String message, {Object? error, StackTrace? stackTrace}) {
    lastLevel = 'warning: $message';
    lastError = error;
  }
}
```

创建 `client/test/services/cli/registry/agent_ports/app_agent_logger_test.dart`：

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/ports.dart';
import 'package:teampilot/services/cli/registry/agent_ports/app_agent_logger.dart';

void main() {
  test('AppAgentLogger satisfies the api AgentLogger port', () {
    const AgentLogger port = AppAgentLogger();
    expect(port.info, isNotNull);
    expect(port.warning, isNotNull);
  });
}
```

- [ ] **Step 2: 运行测试确认 RED**

```bash
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agent-api test/agent_ports_test.dart
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart test/services/cli/registry/agent_ports/app_agent_logger_test.dart
```
Expected: 第一条编译失败（`readBytesRange` / `listDirRecursive` 不在端口、`AgentLogger.warning` 不接受命名参数）；第二条 `Target of URI doesn't exist: '.../app_agent_logger.dart'`。

- [ ] **Step 3: 改端口**

`client/packages/teampilot-agent-api/lib/src/agent_ports.dart`：在 `readBytes` 之后插入

```dart
  /// Up to [length] bytes from [offset]. Null if missing. Shorter at EOF.
  Future<List<int>?> readBytesRange(String path, int offset, int length);
```

在 `listDir` 之后插入

```dart
  /// Recursive listing (the port's only consumer is the history page reader).
  Future<List<AgentDirEntry>> listDirRecursive(String path);
```

把 `AgentLogger` 整段替换为

```dart
/// Host logging surface an agent package needs.
///
/// Shapes mirror the app's `AppLogger.i` / `AppLogger.w` call sites that the
/// moved claude-family history engines use (`compatible_side_resolver.dart`,
/// `compatible_tool_result_enricher.dart`), so diagnostics survive the move.
abstract interface class AgentLogger {
  void info(String message, {Object? error, StackTrace? stackTrace});
  void warning(String message, {Object? error, StackTrace? stackTrace});
}
```

- [ ] **Step 4: app `Filesystem` 补两个 `@override`**

`client/lib/services/io/filesystem.dart`：`Filesystem` 里 `readBytesRange` 与 `listDirRecursive` 两处声明前各加 `@override`（成员本身已存在，只是现在成为端口实现）。其余一行不改。

- [ ] **Step 5: 新建 `AppAgentLogger`**

创建 `client/lib/services/cli/registry/agent_ports/app_agent_logger.dart`：

```dart
import 'package:teampilot_agent_api/ports.dart';

import '../../../../utils/logging/logger.dart';

/// Adapts the app-wide [appLogger] to the [AgentLogger] port so agent-family
/// engines moved into `teampilot-agent-api` keep logging through the host's
/// rotating file log (Spec 1/1B-7, §5.3 host port).
final class AppAgentLogger implements AgentLogger {
  const AppAgentLogger();

  @override
  void info(String message, {Object? error, StackTrace? stackTrace}) =>
      appLogger.i(message, error: error, stackTrace: stackTrace);

  @override
  void warning(String message, {Object? error, StackTrace? stackTrace}) =>
      appLogger.w(message, error: error, stackTrace: stackTrace);
}
```

- [ ] **Step 6: 同步 7 个 `AgentFileSystem` stub 与 3 个 `AgentLogger` stub**

`AgentFileSystem` 的 stub 必须新增 `readBytesRange` / `listDirRecursive`（返回 `null` / `const []`）。逐文件：

| 文件 | 类 |
|---|---|
| `client/packages/teampilot-agent-api/test/agent_ports_test.dart` | `_FakeFileSystem`（Step 1 已改） |
| `client/packages/teampilot-agent-api/test/agent_context_test.dart` | `_NoopFileSystem` |
| `client/packages/teampilot-agent-api/test/history/pinned_transcript_probe_test.dart` | `_FakeFs` |
| `client/packages/teampilot-agent-api/test/history/ai_history_cache_token_test.dart` | `_FakeFs` |
| `client/packages/teampilot-agents/teampilot-agent-claude/test/roster_activity_capability_test.dart` | `_FakeAgentFileSystem` |
| `client/packages/teampilot-agents/teampilot-agent-claude/test/claude_agent_definition_test.dart` | `_Stub` |
| `client/test/services/cli/agent_registration_test.dart` | `_Stub` |

统一追加（按各文件已有的 `stat` 假数据风格返回，`listDirRecursive` 一律 `const []`）：

```dart
  @override
  Future<List<int>?> readBytesRange(String path, int offset, int length) async =>
      null;

  @override
  Future<List<AgentDirEntry>> listDirRecursive(String path) async => const [];
```

`AgentLogger` 的 3 个 stub 改签名（`_NoopLogger` @ `agent_context_test.dart`、claude `_Stub` @ `claude_agent_definition_test.dart`、app `_Stub` @ `agent_registration_test.dart`）：

```dart
  @override
  void info(String message, {Object? error, StackTrace? stackTrace}) {}
  @override
  void warning(String message, {Object? error, StackTrace? stackTrace}) {}
```

- [ ] **Step 7: 跑测试与 analyze 确认 GREEN**

```bash
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agent-api
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agent-claude
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart \
  test/services/cli/registry/agent_ports/app_agent_logger_test.dart \
  test/services/io/filesystem_agent_port_test.dart \
  test/services/cli/agent_registration_test.dart
cd client && flutter analyze --no-fatal-infos --no-fatal-warnings
```
Expected: api / claude 全绿（api 31 + 2 新 = 33；claude 5）；app 3 文件全绿（`app_agent_logger_test` 1 个用例）；analyze 退出 0、`error •` 0（60 条基线不变）。

- [ ] **Step 8: 还原锁文件并提交**

```bash
git -C <worktree> restore client/pubspec.lock client/packages/teampilot-agent-api/pubspec.lock
git -C <worktree> add \
  client/packages/teampilot-agent-api/lib/src/agent_ports.dart \
  client/packages/teampilot-agent-api/test/agent_ports_test.dart \
  client/packages/teampilot-agent-api/test/agent_context_test.dart \
  client/packages/teampilot-agent-api/test/history \
  client/packages/teampilot-agents/teampilot-agent-claude/test \
  client/lib/services/io/filesystem.dart \
  client/lib/services/cli/registry/agent_ports/app_agent_logger.dart \
  client/test/services/cli/registry/agent_ports/app_agent_logger_test.dart \
  client/test/services/cli/agent_registration_test.dart
git -C <worktree> commit -m "feat(api): grow AgentFileSystem with ranged reads and recursive listing; logger carries error/stackTrace"
```

---

### Task 2: `SessionHistoryContext` 进 api，`fs` → `AgentFileSystem`（+ 3 处 app 调用点）

**Files:**
- Create: `client/packages/teampilot-agent-api/lib/src/history/session_history_context.dart`
- Modify: `client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart`
- Create: `client/packages/teampilot-agent-api/test/history/session_history_context_test.dart`
- Modify（→ facade）：`client/lib/services/chat/conversation/history/session_history_context.dart`
- Modify: `client/lib/services/chat/conversation/history/jsonl_transcript_page_reader.dart`
- Modify: `client/lib/services/chat/conversation/history/ai_transcript_tail_reader.dart`
- Modify: `client/lib/services/cli/opencode/capabilities/native_session_id.dart`

**Interfaces:**
- Consumes: Task 1 的 `AgentFileSystem`（7 成员）。
- Produces: api barrel 导出 `SessionHistoryContext` / `SessionHistoryCacheTokenResolver`；`SessionHistoryContext.fs` 类型为 `AgentFileSystem`；app 原路径是 facade。
- **不改**：`SessionHistoryContext` 的全部字段与构造函数（45 处构造点、105 个 import 文件零改动）；`SessionHistoryContext` 名下的 `typedef SessionHistoryCacheTokenResolver = Future<String?> Function(SessionHistoryContext ctx);`。

- [ ] **Step 1: 写失败测试**

创建 `client/packages/teampilot-agent-api/test/history/session_history_context_test.dart`：

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  test('fs is the port, so a host Filesystem sub-type is accepted unchanged',
      () {
    final context = SessionHistoryContext(
      fs: _FakeFs(),
      taskId: 't1',
      env: const {'A': '1'},
      transcriptRoots: const ['/root'],
      bucket: 'b',
    );
    final AgentFileSystem port = context.fs;
    expect(port.pathContext.separator, '/');
  });

  test('optional fields default to null and the cache-token typedef binds', () {
    const context = SessionHistoryContext(
      fs: _NoopFs(),
      taskId: 't1',
      env: {},
      transcriptRoots: [],
      bucket: 'b',
    );
    expect(context.persistedNativeId, isNull);
    expect(context.manifestDataRoot, isNull);
    final SessionHistoryCacheTokenResolver resolver = (ctx) async => ctx.taskId;
    expect(resolver(context), completion('t1'));
  });
}

final class _FakeFs implements AgentFileSystem {
  @override
  p.Context get pathContext => p.posix;
  @override
  Future<AgentFileStat> stat(String path) async => const _NoopStat();
  @override
  Future<String?> readString(String path) async => null;
  @override
  Future<List<int>?> readBytes(String path) async => null;
  @override
  Future<List<int>?> readBytesRange(String path, int offset, int length) async =>
      null;
  @override
  Future<List<AgentDirEntry>> listDir(String path) async => const [];
  @override
  Future<List<AgentDirEntry>> listDirRecursive(String path) async => const [];
}

final class _NoopFs implements AgentFileSystem {
  const _NoopFs();
  @override
  p.Context get pathContext => p.posix;
  @override
  Future<AgentFileStat> stat(String path) async => const _NoopStat();
  @override
  Future<String?> readString(String path) async => null;
  @override
  Future<List<int>?> readBytes(String path) async => null;
  @override
  Future<List<int>?> readBytesRange(String path, int offset, int length) async =>
      null;
  @override
  Future<List<AgentDirEntry>> listDir(String path) async => const [];
  @override
  Future<List<AgentDirEntry>> listDirRecursive(String path) async => const [];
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

- [ ] **Step 2: 运行测试确认 RED**

```bash
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agent-api test/history/session_history_context_test.dart
```
Expected: 编译失败 —— `Undefined name: 'SessionHistoryContext'`（api barrel 尚未导出）。

- [ ] **Step 3: 搬文件并换端口类型**

```bash
git -C <worktree> mv \
  client/lib/services/chat/conversation/history/session_history_context.dart \
  client/packages/teampilot-agent-api/lib/src/history/session_history_context.dart
```

在该文件里做两处改动（其余逐字不动）：

```dart
import '../../../io/filesystem.dart';
```
→
```dart
import '../agent_ports.dart';
```

`final Filesystem fs;` → `final AgentFileSystem fs;`

- [ ] **Step 4: barrel 与 facade**

`client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart` 追加：

```dart
export 'src/history/session_history_context.dart';
```

`client/lib/services/chat/conversation/history/session_history_context.dart` 重写为：

```dart
// Locator inputs live in package:teampilot_agent_api/history (Spec 1/1B-7, §5.2).
// Re-export keeps all existing relative imports resolving without changes.
export 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show SessionHistoryCacheTokenResolver, SessionHistoryContext;
```

- [ ] **Step 5: 分页读取器改成端口**

`client/lib/services/chat/conversation/history/jsonl_transcript_page_reader.dart`：

1. import `'../../../io/filesystem.dart'` → `'package:teampilot_agent_api/ports.dart'`（若文件里还有其它 `Filesystem` 用法则保留原 import 并**追加** ports import；改动后 `Filesystem` 不应再出现）。
2. `final Filesystem? fs;` → `final AgentFileSystem? fs;`
3. `Filesystem _boundFs(SessionHistoryContext ctx) => fs ?? ctx.fs;` → `AgentFileSystem _boundFs(SessionHistoryContext ctx) => fs ?? ctx.fs;`
4. 三个私有 helper 的形参 `Filesystem filesystem` → `AgentFileSystem filesystem`（`_readLatestLines` / `_readOlderLines` / `_readLineAt`）。
5. 若 `FsStat` 被直接引用，改成推断（`final stat = await filesystem.stat(path);` 保持不动即可，`AgentFileStat` 有 `isFile`）。

- [ ] **Step 6: tail 读取器改成端口**

`client/lib/services/chat/conversation/history/ai_transcript_tail_reader.dart` 同样三处：

1. `Future<TailRefreshResult> refresh({required Filesystem fs, ...})` → `required AgentFileSystem fs`
2. `Future<int> _headFingerprint(Filesystem fs, ...)` → `AgentFileSystem fs`
3. `Future<TailRefreshResult> _fullReload(Filesystem fs, ...)` → `AgentFileSystem fs`

import 换成 `package:teampilot_agent_api/ports.dart`（若仍用 `Filesystem` 则追加）。

- [ ] **Step 7: opencode SQLite 路径解析（唯一需要宿主类型的地方）**

`client/lib/services/cli/opencode/capabilities/native_session_id.dart`：

1. import 区追加 `import 'package:teampilot_agent_api/ports.dart';`
2. 签名 `required Filesystem fs,` → `required AgentFileSystem fs,`
3. 函数体第一行之前插入提升（这行之前的 doc 注释保留）：

```dart
  // Only the host's own filesystem exposes the local-DB fast path and the
  // snapshot copy helpers; in production every port value *is* a `Filesystem`
  // (Spec 1/1B-7 port inversion), so this never degrades at runtime.
  if (fs is! Filesystem) return null;
```

插入后函数体内所有 `fs.` 用法自动落在 `Filesystem` 上（Dart 对未重新赋值的参数做提升）。

- [ ] **Step 8: 跑测试与 analyze 确认 GREEN**

```bash
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agent-api
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart \
  test/services/chat/session/jsonl_transcript_page_reader_test.dart \
  test/services/chat/session/ai_history_loader_test.dart \
  test/services/chat/session/stable_task_id_history_locate_test.dart \
  test/services/chat/session/session_history_context_builder_test.dart \
  test/services/cli/registry/ai_history_capability_wiring_test.dart
cd client && flutter analyze --no-fatal-infos --no-fatal-warnings
```
Expected: api 全绿（33 + 2 = 35）；5 个 app 文件全绿；analyze 退出 0、`error •` 0。若有其它文件因 `fs` 类型变化报错，按「最小改动」修（只改类型标注，不改逻辑），并在报告里逐个列出。

- [ ] **Step 9: 还原锁文件并提交**

```bash
git -C <worktree> restore client/pubspec.lock client/packages/teampilot-agent-api/pubspec.lock
git -C <worktree> add \
  client/packages/teampilot-agent-api/lib/src/history/session_history_context.dart \
  client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart \
  client/packages/teampilot-agent-api/test/history/session_history_context_test.dart \
  client/lib/services/chat/conversation/history/session_history_context.dart \
  client/lib/services/chat/conversation/history/jsonl_transcript_page_reader.dart \
  client/lib/services/chat/conversation/history/ai_transcript_tail_reader.dart \
  client/lib/services/cli/opencode/capabilities/native_session_id.dart
git -C <worktree> commit -m "feat(api): move SessionHistoryContext behind AgentFileSystem"
```

---

### Task 3: 三个 history 契约进 api（`ai_history_page` / `subagent_side_resolver` / `tool_result_enricher`）

**Files:**
- Modify: `client/packages/teampilot-agent-api/pubspec.yaml`（+ `ai_message_core`，**本次真实使用**）
- Create: `client/packages/teampilot-agent-api/lib/src/history/ai_history_page.dart`
- Create: `client/packages/teampilot-agent-api/lib/src/history/subagent_side_resolver.dart`
- Create: `client/packages/teampilot-agent-api/lib/src/history/tool_result_enricher.dart`
- Modify: `client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart`
- Create: `client/packages/teampilot-agent-api/test/history/ai_history_contracts_test.dart`
- Modify（→ facade）：`client/lib/services/chat/conversation/history/ai_history_page.dart`、`client/lib/services/cli/registry/capabilities/history/subagent_side_resolver.dart`、`client/lib/services/cli/registry/capabilities/history/tool_result_enricher.dart`

**Interfaces:**
- Consumes: Task 2 的 `SessionHistoryContext`；`package:ai_message_core`。
- Produces: api barrel 导出 `AiHistoryPage` / `AiHistoryCursor`（`ai_history_page.dart` 的全部公开符号）、`SubagentSideResolveResult` / `SubagentSideResolver` / `NullSubagentSideResolver`、`ToolResultEnricher` / `ToolResultIndexCache` / `ToolResultIndexSnapshotApplier` / `defaultToolResultNeedsEnrichment` / `NoOpToolResultEnricher`。

- [ ] **Step 1: 写失败测试**

创建 `client/packages/teampilot-agent-api/test/history/ai_history_contracts_test.dart`：

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  test('NullSubagentSideResolver always misses and fingerprints null', () async {
    const resolver = NullSubagentSideResolver();
    final ctx = _ctx();
    expect(
      await resolver.resolve(
        part: _part(),
        ctx: ctx,
        parentHandle: null,
        rootTranscriptPath: null,
      ),
      isNull,
    );
    expect(
      await resolver.fingerprint(ctx: ctx, rootTranscriptPath: null),
      isNull,
    );
  });

  test('NoOpToolResultEnricher returns its input and needs no filesystem', () async {
    const enricher = NoOpToolResultEnricher();
    expect(enricher.requiresFilesystem, isFalse);
    expect(await enricher.enrich(
      messages: const [],
      ctx: null,
      rootTranscriptPath: null,
      bundle: null,
    ), isEmpty);
  });
}
```

在**同一文件**追加两个最小构造 helper（`_ctx()` 用一个 `implements SessionHistoryContext` 不可行——它是具体类；改为构造真实实例）：

```dart
SessionHistoryContext _ctx() => SessionHistoryContext(
  fs: _NoopFs(),
  taskId: 't1',
  env: const {},
  transcriptRoots: const [],
  bucket: 'b',
);
```

`_part()` 与 `_NoopFs` / `_NoopStat` 按 Task 2 测试里的形态复制一份（本文件自足，不 import 其它测试）。

- [ ] **Step 2: 运行测试确认 RED**

```bash
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agent-api test/history/ai_history_contracts_test.dart
```
Expected: 编译失败 —— `Undefined name: 'NullSubagentSideResolver'` / `'NoOpToolResultEnricher'`。

- [ ] **Step 3: api pubspec 加 `ai_message_core`**

`client/packages/teampilot-agent-api/pubspec.yaml` 的 `dependencies:` 块追加（此依赖在 `subagent_side_resolver.dart` 里被真实 import）：

```yaml
  ai_message_core:
    path: ../ai_message_core
```

- [ ] **Step 4: 搬三个文件并改写 import**

| 源 | 目标 | import 改写 |
|---|---|---|
| `lib/services/chat/conversation/history/ai_history_page.dart` | `api/lib/src/history/ai_history_page.dart` | `import 'package:meta/meta.dart';` → `import 'package:flutter/foundation.dart' show immutable;`（api 不声明 `meta`） |
| `lib/services/cli/registry/capabilities/history/subagent_side_resolver.dart` | `api/lib/src/history/subagent_side_resolver.dart` | `import '../../../../chat/conversation/history/session_history_context.dart';` → `import 'session_history_context.dart';` |
| `lib/services/cli/registry/capabilities/history/tool_result_enricher.dart` | `api/lib/src/history/tool_result_enricher.dart` | 同上 |

同时把这三处 doc 注释里指向 app 类型的方括号引用改成反引号（api 库作用域不可解析），并在报告里列出每一处转换。

- [ ] **Step 5: barrel 与三个 facade**

api barrel 追加：

```dart
export 'src/history/ai_history_page.dart';
export 'src/history/subagent_side_resolver.dart';
export 'src/history/tool_result_enricher.dart';
```

三个 app facade（`show` 列表按搬入文件的真实公开符号枚举；缺符号 `flutter analyze` 会在使用点报 undefined，补进去即可）：

```dart
// Contract lives in package:teampilot_agent_api/history (Spec 1/1B-7, §5.2).
// Re-export keeps all existing relative imports resolving without changes.
export 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show AiHistoryCursor, AiHistoryPage;
```

```dart
// Contract lives in package:teampilot_agent_api/history (Spec 1/1B-7, §5.2).
// Re-export keeps all existing relative imports resolving without changes.
export 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show NullSubagentSideResolver, SubagentSideResolveResult, SubagentSideResolver;
```

```dart
// Contract lives in package:teampilot_agent_api/history (Spec 1/1B-7, §5.2).
// Re-export keeps all existing relative imports resolving without changes.
export 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show
        NoOpToolResultEnricher,
        ToolResultEnricher,
        ToolResultIndexCache,
        ToolResultIndexSnapshotApplier,
        defaultToolResultNeedsEnrichment;
```

- [ ] **Step 6: 跑测试与 analyze 确认 GREEN**

```bash
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agent-api
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart \
  test/services/cli/registry/capabilities/history/ai_history_page_equivalence_test.dart \
  test/services/cli/registry/ai_history_capability_wiring_test.dart \
  test/services/chat/session/history_parse_worker_adapters_test.dart
cd client && flutter analyze --no-fatal-infos --no-fatal-warnings
```
Expected: api 全绿（35 + 2 = 37）；3 个 app 文件全绿；analyze 退出 0、`error •` 0。

- [ ] **Step 7: 还原锁文件并提交**

```bash
git -C <worktree> restore client/pubspec.lock client/packages/teampilot-agent-api/pubspec.lock
git -C <worktree> add \
  client/packages/teampilot-agent-api/pubspec.yaml \
  client/packages/teampilot-agent-api/lib \
  client/packages/teampilot-agent-api/test/history/ai_history_contracts_test.dart \
  client/lib/services/chat/conversation/history/ai_history_page.dart \
  client/lib/services/cli/registry/capabilities/history/subagent_side_resolver.dart \
  client/lib/services/cli/registry/capabilities/history/tool_result_enricher.dart
git -C <worktree> commit -m "refactor(api): move history page and subagent/enricher contracts into agent api"
```

---

### Task 4: claude 历史读取引擎进 api（`ai_transcript` / `workflow_resolver` / `subagent_side_transcript_path`）

**Files:**
- Create: `client/packages/teampilot-agent-api/lib/src/history/subagent_side_transcript_path.dart`
- Create: `client/packages/teampilot-agent-api/lib/src/claude_family/ai_transcript.dart`
- Create: `client/packages/teampilot-agent-api/lib/src/claude_family/workflow_resolver.dart`
- Modify: `client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart`
- Modify: `client/packages/teampilot-agent-api/test/claude_family/history_engine_test.dart`（新建，Task 5 追加）
- Modify（→ facade）：`client/lib/services/chat/conversation/history/subagent_side_transcript_path.dart`、`client/lib/services/cli/claude/capabilities/history/ai_transcript.dart`、`client/lib/services/cli/claude/capabilities/history/workflow_resolver.dart`

**Interfaces:**
- Consumes: Task 2/3 的 `SessionHistoryContext` / `SubagentSideResolver`；1B-6 的 `probePinnedTranscript` / `aiHistoryPathCacheToken` / `aiHistoryWatchMeta`；common 的 `compatible_jsonl`。
- Produces: api barrel 导出 `locateClaudeTranscript` / `locateClaudeTranscriptPath`（`ai_transcript.dart` 全部公开符号）、`isWorkflowTool` / `ClaudeWorkflowResolver`（`workflow_resolver.dart`）、`subagentSideTranscriptPath`（路径 helper）。

- [ ] **Step 1: 写失败测试**

创建 `client/packages/teampilot-agent-api/test/claude_family/history_engine_test.dart`：

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  test('locateClaudeTranscript finds the pinned transcript under projects/',
      () async {
    final fs = _Fs()
      ..files['/root/projects/b/t1.jsonl'] = '{"type":"assistant",'
          '"message":{"id":"m1","content":[{"type":"text","text":"hi"}]}}';
    final located = await locateClaudeTranscript(_ctx(fs));
    expect(located, isNotNull);
    expect(located!.fragments.single.name, endsWith('t1.jsonl'));
  });

  test('locateClaudeTranscript returns null when nothing matches', () async {
    expect(await locateClaudeTranscript(_ctx(_Fs())), isNull);
  });
}
```

同文件追加 `_ctx` / `_Fs` / `_NoopStat` 三个 helper（`_Fs` 实现 `AgentFileSystem` 全部 7 个成员：`stat` 按 `dirs`/`files` 返回，`readBytes` 返回该文件 UTF-8 字节，`listDir` 按父目录过滤）。

- [ ] **Step 2: 运行测试确认 RED**

```bash
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agent-api test/claude_family/history_engine_test.dart
```
Expected: 编译失败 —— `Undefined name: 'locateClaudeTranscript'`。

- [ ] **Step 3: 搬三个文件并改写 import**

| 源 | 目标 | import 改写 |
|---|---|---|
| `lib/services/chat/conversation/history/subagent_side_transcript_path.dart` | `api/lib/src/history/subagent_side_transcript_path.dart` | 无（仅 `package:path`） |
| `lib/services/cli/claude/capabilities/history/ai_transcript.dart` | `api/lib/src/claude_family/ai_transcript.dart` | `pinned_transcript_probe` → `../history/pinned_transcript_probe.dart`；`ai_history_cache_token` / `ai_history_watch_meta` / `session_history_context` → `../history/<同名>.dart`；`compatible_jsonl.dart` → `package:teampilot_common/teampilot_common.dart` |
| `lib/services/cli/claude/capabilities/history/workflow_resolver.dart` | `api/lib/src/claude_family/workflow_resolver.dart` | `io/filesystem.dart` → `../agent_ports.dart`（若只用到端口成员则删原 import）；`session_history_context` / `subagent_side_transcript_path` → `../history/<同名>.dart`；`compatible_jsonl.dart` → common；`history/subagent_side_resolver.dart` → `../history/subagent_side_resolver.dart` |

`workflow_resolver.dart` 里若有 `Filesystem` 形参/字段，一并换成 `AgentFileSystem`（这是端口化的同一步；不会改变运行时行为，因为宿主类型实现端口）。

- [ ] **Step 4: barrel 与三个 facade**

api barrel 追加：

```dart
export 'src/claude_family/ai_transcript.dart';
export 'src/claude_family/workflow_resolver.dart';
export 'src/history/subagent_side_transcript_path.dart';
```

三个 app facade 同前形态，`show` 列表按各文件真实公开符号枚举（`ai_transcript.dart` 导出 `locateClaudeTranscript`、`locateClaudeTranscriptPath` 及文件内其余公开符号；`workflow_resolver.dart` 导出 `isWorkflowTool`、`ClaudeWorkflowResolver`；路径 helper 按实际函数/类名枚举）。

- [ ] **Step 5: 跑测试与 analyze 确认 GREEN**

```bash
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agent-api
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart \
  test/services/cli/registry/capabilities/history/claude_ai_transcript_test.dart \
  test/services/cli/registry/capabilities/history/claude_workflow_resolver_test.dart \
  test/services/cli/claude/claude_persisted_native_id_test.dart \
  test/services/cli/registry/ai_history_capability_wiring_test.dart
cd client && flutter analyze --no-fatal-infos --no-fatal-warnings
```
Expected: api 全绿（37 + 2 = 39）；4 个 app 文件全绿；analyze 退出 0、`error •` 0。

- [ ] **Step 6: 还原锁文件并提交**

```bash
git -C <worktree> restore client/pubspec.lock client/packages/teampilot-agent-api/pubspec.lock
git -C <worktree> add \
  client/packages/teampilot-agent-api/lib \
  client/packages/teampilot-agent-api/test/claude_family \
  client/lib/services/chat/conversation/history/subagent_side_transcript_path.dart \
  client/lib/services/cli/claude/capabilities/history/ai_transcript.dart \
  client/lib/services/cli/claude/capabilities/history/workflow_resolver.dart
git -C <worktree> commit -m "refactor(api): move claude transcript locator and workflow resolver into agent api"
```

---

### Task 5: claude-family 兼容解析引擎进 api + `AgentLogger` 注入

**Files:**
- Create: `client/packages/teampilot-agent-api/lib/src/claude_family/compatible_tool_result_enricher.dart`
- Create: `client/packages/teampilot-agent-api/lib/src/claude_family/compatible_side_resolver.dart`
- Create: `client/packages/teampilot-agent-api/lib/src/claude_family/side_resolver.dart`
- Modify: `client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart`
- Modify: `client/packages/teampilot-agent-api/test/claude_family/history_engine_test.dart`（追加用例）
- Modify（→ facade）：`client/lib/services/cli/claude/capabilities/history/compatible_tool_result_enricher.dart`、`.../compatible_side_resolver.dart`、`.../side_resolver.dart`
- Modify: `client/lib/services/cli/claude/capabilities/history/ai_history_capability.dart`、`client/lib/services/cli/flashskyai/capabilities/history/ai_history_capability.dart`（注入 `AppAgentLogger`）

**Interfaces:**
- Consumes: Task 1 的 `AgentLogger`（带 error/stackTrace）、Task 4 的 `ai_transcript` / `workflow_resolver` / `subagent_side_transcript_path`、Task 3 的 `SubagentSideResolver` / `ToolResultEnricher`、common 的 `compatible_jsonl`。
- Produces:
  ```dart
  final class ClaudeCompatibleSideResolver implements SubagentSideResolver {
    const ClaudeCompatibleSideResolver({this.logger});
    final AgentLogger? logger;
    // ...
  }

  final class ClaudeCompatibleToolResultEnricher implements ToolResultEnricher, ToolResultIndexCache, ToolResultIndexSnapshotApplier {
    ClaudeCompatibleToolResultEnricher({ToolResultLineDecoder? decodeLines, this.logger})
        : /* 保持原初始化 */;
    final AgentLogger? logger;
    // ...
  }

  final class ClaudeSideResolver implements SubagentSideResolver {
    const ClaudeSideResolver({
      this.compatible = const ClaudeCompatibleSideResolver(),
      this.workflow = const ClaudeWorkflowResolver(),
    });
  }
  ```

- [ ] **Step 1: 写失败测试（日志确实经端口传出）**

在 `client/packages/teampilot-agent-api/test/claude_family/history_engine_test.dart` 追加：

```dart
  test('compatible resolvers log through the injected AgentLogger', () async {
    final logger = _RecordingLogger();
    final resolver = ClaudeCompatibleSideResolver(logger: logger);
    final fs = _Fs()
      ..dirs.addAll(['/root/projects/b/t1/subagents'])
      ..files['/root/projects/b/t1/subagents/agent-bad.meta.json'] = '{not json';
    await resolver.resolve(
      part: _toolPart('agent'),
      ctx: _ctx(fs),
      parentHandle: null,
      rootTranscriptPath: '/root/projects/b/t1.jsonl',
    );
    expect(logger.warnings, isNotEmpty);
  });
```

同文件追加：

```dart
final class _RecordingLogger implements AgentLogger {
  final List<String> warnings = [];
  @override
  void info(String message, {Object? error, StackTrace? stackTrace}) {}
  @override
  void warning(String message, {Object? error, StackTrace? stackTrace}) =>
      warnings.add(message);
}
```

以及 `_toolPart(String name)` helper（构造 `AiToolCallPart(toolCallId: 'c1', toolName: name)`）。

- [ ] **Step 2: 运行测试确认 RED**

```bash
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agent-api test/claude_family/history_engine_test.dart
```
Expected: 编译失败 —— `Undefined name: 'ClaudeCompatibleSideResolver'`。

- [ ] **Step 3: 搬三个文件，删死 import，接 logger**

| 源 | 目标 |
|---|---|
| `lib/services/cli/claude/capabilities/history/compatible_tool_result_enricher.dart` | `api/lib/src/claude_family/compatible_tool_result_enricher.dart` |
| `lib/services/cli/claude/capabilities/history/compatible_side_resolver.dart` | `api/lib/src/claude_family/compatible_side_resolver.dart` |
| `lib/services/cli/claude/capabilities/history/side_resolver.dart` | `api/lib/src/claude_family/side_resolver.dart` |

import 改写：

- 两个 compatible 文件删 `import '../../../../../utils/logging/logger.dart';`，加 `import '../agent_ports.dart';`（`AgentLogger` 声明在该文件里）。
- `compatible_side_resolver.dart` 另删 `import '../../../../storage/storage_failure.dart';`（**死 import，全文无 `StorageFailure` 引用**）。
- `compatible_side_resolver.dart`：`import '../../../../io/filesystem.dart';` → `../agent_ports.dart`；`session_history_context` / `subagent_side_transcript_path` → `../history/<同名>.dart`；`compatible_jsonl` / `history/subagent_side_resolver` → common / `../history/subagent_side_resolver.dart`。
- `compatible_tool_result_enricher.dart`：`session_history_context` → `../history/session_history_context.dart`；`history/tool_result_enricher` → `../history/tool_result_enricher.dart`。
- `side_resolver.dart`：`session_history_context` → `../history/session_history_context.dart`；同目录两个文件保持相对名；`capabilities/history/subagent_side_resolver` → `../history/subagent_side_resolver.dart`。

代码改写（4 处日志 + 构造函数）：

```dart
final class ClaudeCompatibleSideResolver implements SubagentSideResolver {
  const ClaudeCompatibleSideResolver({this.logger});

  /// Optional host logger; `null` silences side-transcript diagnostics.
  final AgentLogger? logger;
```
每个 `appLogger.w(msg, error: e, stackTrace: st);` → `logger?.warning(msg, error: e, stackTrace: st);`

```dart
  ClaudeCompatibleToolResultEnricher({ToolResultLineDecoder? decodeLines, this.logger})
      : _decodeLines = decodeLines;
```
（若原构造函数体不同，保留原初始化列表，仅追加 `this.logger` 字段与参数。）每个 `appLogger.w(...)` → `logger?.warning(...)`。

- [ ] **Step 4: barrel 与三个 facade**

api barrel 追加：

```dart
export 'src/claude_family/compatible_side_resolver.dart';
export 'src/claude_family/compatible_tool_result_enricher.dart';
export 'src/claude_family/side_resolver.dart';
```

三个 app facade 同前形态；`show` 列表：`ClaudeCompatibleSideResolver`、`ClaudeCompatibleToolResultEnricher`、`ClaudeSideResolver`（若文件里还有公开 helper，一并枚举）。

- [ ] **Step 5: app 侧两个构造点注入 `AppAgentLogger`**

`client/lib/services/cli/claude/capabilities/history/ai_history_capability.dart`：

```dart
import '../../../../registry/agent_ports/app_agent_logger.dart';
```
```dart
  static final _defaultEnricher = ClaudeCompatibleToolResultEnricher(
    logger: const AppAgentLogger(),
  );
```
```dart
    this.subagentSideResolver = const ClaudeSideResolver(
      compatible: ClaudeCompatibleSideResolver(logger: AppAgentLogger()),
    ),
```
（`const` 上下文里用 `AppAgentLogger()` 是 const 构造，可保持不变；若外层非 const 则去掉多余的 `const`。以 `flutter analyze` 为准。）

`client/lib/services/cli/flashskyai/capabilities/history/ai_history_capability.dart` 同样两处（该文件当前 `this.subagentSideResolver = const ClaudeCompatibleSideResolver(),` 与 `static final _defaultEnricher = ClaudeCompatibleToolResultEnricher();`）。

- [ ] **Step 6: 跑测试与 analyze 确认 GREEN**

```bash
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agent-api
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart \
  test/services/cli/registry/capabilities/history/claude_compatible_side_resolver_test.dart \
  test/services/cli/registry/capabilities/history/claude_compatible_tool_result_enricher_test.dart \
  test/services/chat/session/ai_history_loader_test.dart \
  test/services/chat/session/subagent_attachment_inflater_test.dart \
  test/services/cli/registry/ai_history_capability_wiring_test.dart
cd client && flutter analyze --no-fatal-infos --no-fatal-warnings
```
Expected: api 全绿（39 + 1 = 40）；5 个 app 文件全绿；analyze 退出 0、`error •` 0。

- [ ] **Step 7: 还原锁文件并提交**

```bash
git -C <worktree> restore client/pubspec.lock client/packages/teampilot-agent-api/pubspec.lock
git -C <worktree> add \
  client/packages/teampilot-agent-api/lib \
  client/packages/teampilot-agent-api/test/claude_family \
  client/lib/services/cli/claude/capabilities/history \
  client/lib/services/cli/flashskyai/capabilities/history/ai_history_capability.dart
git -C <worktree> commit -m "refactor(api): move claude-family history resolvers into agent api with logger port"
```

---

### Task 6: 门禁复核、生成物确定性、全量 suite、spec §22

**Files:**
- Modify: `docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md`

**Interfaces:**
- Consumes: Task 1–5 的产物。
- Produces: spec §22 完成记录（含 `SDD-1B7-SCOPE-01`）；1B-8 精确入口。

- [ ] **Step 1: 门禁与生成物复核（无新门禁，只确认既有门禁仍绿）**

```bash
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agents-bundle test/agent_boundary_test.dart
cd client/packages/teampilot-agents/teampilot-agents-bundle && flutter pub get && dart run build_runner build
cd /home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a && git diff --exit-code -- client/packages/teampilot-agents/teampilot-agents-bundle/lib/register_all.g.dart; echo EXIT=$?
sha256sum client/packages/teampilot-agents/teampilot-agents-bundle/lib/register_all.g.dart
```
Expected: 门禁 8 个用例全绿；`EXIT=0`；sha256 = `e5777f2bf5034d08ca83b87aa785a58cae05670cafd07cb400b63735a634f985`。随后 `git restore` bundle 的 `pubspec.lock`。

- [ ] **Step 2: 全量 suite（只跑一次，后台）**

```bash
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart > /tmp/1b7-full-suite.log 2>&1; echo EXIT=$?
```
后台运行至真实退出（约 11 分钟，不要 kill、不要猜结果）。基线：1B-6 = `11:02 +12336 ~2: All tests passed!`；本检查点新增 api 用例（约 +7）→ 预期约 `+12343`，以实测为准，**只要 EXIT=0 且 0 失败**。

失败处理：纯 `loading ...` flake 按 §15.8 单跑确认并如实记录，不新发裁决；断言失败或非 loading 失败必须停下、按 `docs/DEBUGGING.md` 定位，**不得**编辑产品代码/测试来变绿，也不得新发豁免。

- [ ] **Step 3: 写 spec §22**

追加 §22，全部填实测值，不留占位：

1. **§22.1 日期与提交**：Task 1–5 的实现提交 hash + 标题 + 性质，本 §22 提交单列；计划撰写提交不计入交付。
2. **§22.2 验证**：逐条命令、退出码、计数（4 包计数 + 每个 Task 的 app 测试文件与用例数）、生成物 sha256、全量 suite 末行与 `[E]` 计数。
3. **§22.3 设计裁决**：
   - 端口再长两成员（`readBytesRange` / `listDirRecursive`）与 `AgentLogger` 补 error/stackTrace —— 都从真实调用点长出（分页/tail 读取器、`appLogger.w` 的 4 处）。
   - `SessionHistoryContext.fs` 端口化后 **45 个构造点与 105 个 import 文件零改动**，因为 `Filesystem implements AgentFileSystem`（子类型方向）；真正改动的只有 3 个文件。
   - opencode SQLite 路径解析保留宿主快速路径：`if (fs is! Filesystem) return null;` 提升回宿主类型；生产环境恒真（端口值永远是 `Filesystem`），行为不变。
   - claude-family 引擎归 `api/src/claude_family/` 而非 common：它们消费 `SessionHistoryContext`/`SubagentSideResolver` 等 api 契约，而 `api → common` 的单向依赖不允许反过来；common 只保留零端口引擎（1B-6 的 `compatible_jsonl` 等）。
   - 日志经 `AgentLogger` 注入而非全局 `appLogger`，`AppAgentLogger` 在 app 侧做 6 行委托；4 处日志的 message/error/stackTrace 全部保留。
   - 删除 `compatible_side_resolver.dart` 的死 import `storage_failure.dart`（实测全文无 `StorageFailure` 引用）。
4. **§22.4 `SDD-1B7-SCOPE-01`**：正式记录 §21.5 口径修订——`ai_history_capability.dart` 与 `ResumeContext` 一起留到 1B-8（`ResumeContext.fs` 被 11 文件使用、`services/cli` 下 `ctx.fs.` 合计 155 处）；并纠正 §21.4 的「196 处」为「按 `SessionHistoryContext` 类型变量统计 97 处；196 是包含其它 `ctx` 对象的口径」。明确这是**计划阶段的范围裁定，不是 suite 失败豁免**。
5. **§22.5 1B-8 精确入口**：(a) `ResumeContext.fs` → `AgentFileSystem` + `detectNativeId` / `ResumeBinding` 跟进；(b) `ai_history_capability.dart` 进 api；(c) `jsonl_transcript_page_reader` 若仍需 app 侧依赖则单独评估；(d) `mcp_capability` / `acp_background_*` 的 9 CLI 形参决策；(e) 生产接线（`AgentPorts` 组装 + `AppAgentLogger` 注入）与 `ClaudeTerminalBehavior` / `ClaudeChatInteraction` 进包。
6. **§22.6 gate status**：逐条列出 Global Constraints 的满足情况（analyze 60/0、生成物不变、锁文件还原、工作树干净、无豁免）。

- [ ] **Step 4: 提交**

```bash
git -C <worktree> add docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md
git -C <worktree> commit -m "docs: record 1B-7 SessionHistoryContext port inversion and history engine move"
git -C <worktree> status --short
```
Expected: `status` 为空。

---

## Self-Review

**1. Spec coverage**

| 要求 | 落点 |
|---|---|
| §21.5(a) `SessionHistoryContext` 端口倒置 + 跨形参同步 | Task 2（实测只需 3 个文件，不是 57 处） |
| §21.5(b) history 引擎进 api | Task 3、Task 4、Task 5 |
| §5.3 宿主端口从真实调用点长出 | Task 1（`readBytesRange` / `listDirRecursive` / logger error+stackTrace） |
| §4.2 依赖方向（api 不 import app / agent 包） | 每个 Task 的 import 改写表；Task 6 门禁复核 |
| §5.1 common 零 Flutter、只许 `ai_message_core` | 本计划不改 common；`ai_message_core` 加到 api（Task 3）而非 common |
| §5.2 共享引擎进 api | Task 4、Task 5（`api/src/claude_family/`） |
| §9 8 个 CLI 保持现状 | Task 2 只改 3 个非 CLI 文件 + opencode 的一个函数签名（`resolveOpencodeSqliteReadPath`），不改任何 `*Capability` 契约与非 claude/flashskyai 的 CLI 代码；Task 5 只改 claude/flashskyai 的两个构造点 |
| §10 验证接线 | 每个 Task 的 Step + Task 6 Step 1–2 |
| §20.5(b)(c) 身份/生产接线/UI 仍 defer | Task 6 §22.4/§22.5 |

**2. Placeholder scan**：无 `TBD`/`TODO`/「适当处理」。`show` 列表对 `ai_history_page` / `ai_transcript` / 路径 helper 采用「按真实公开符号枚举 + analyze 兜底」的既有做法（1B-6 同款，且写明了缺失时的处理动作）。

**3. Type consistency**：`AgentFileSystem` 7 成员在 Task 1 定义，Task 2/3/4 的所有实现与 fake 一致；`AgentLogger.info/warning` 的 `{Object? error, StackTrace? stackTrace}` 在 Task 1 定义、Task 5 使用；`SessionHistoryContext.fs` 在 Task 2 起是 `AgentFileSystem`，Task 3/4/5 的引擎都以该类型消费；`joinAll` 不再出现。
