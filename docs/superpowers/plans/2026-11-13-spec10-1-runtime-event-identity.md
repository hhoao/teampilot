# Spec 10.1 Implementation Plan — RuntimeEvent 能力族 `CliTool → AgentId`

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 把 `RuntimeEvent` 能力族的身份参数从封闭枚举 `CliTool` 解耦为不透明 `AgentId`（`HookEventCapability` 的静态 matrix、`RuntimeEventEnvelopeDraft.cli`、`RuntimeEventCapability` 的 hook 贡献），为 Spec 10.2「`ClaudeChatInteraction` 进 claude 包」和后续删除 `CliTool` 铺路。

**Architecture:** 这是 Spec 10 的**第一个子项目**。Spec 10 整体是 871 文件 / 4796 处 `CliTool` 引用的多阶段迁移，拆为：10.1 RuntimeEvent 身份解耦（本计划）→ 10.2 `ClaudeChatInteraction` 进包 → 10.3 8 端口装配 + registry 桥接 → 10.4 其余 8 CLI 迁移 + `CliTool` 删除 → 10.5 UI/legacy/facade/双份副本收尾。10.1 **只改类型、不迁文件、不改运行时行为**：`CliTool` 保留，新增 `CliTool.agentId` 过渡桥；`HookEventCapability.matrix` 的 key 由 `CliTool` 改为 `AgentId`（保持 `const`），`runtime_event.dart` / `runtime_event_capability.dart` 的 `cli` 参数改为 `AgentId`。`AgentId.value == CliTool.value`，所以行为同构；只有旧 journal 的 `cli` 字段用 `CliTool.name`（`qoderCn`）而新代码用 `value`（`qoder-cn`），需在反序列化时做一次兼容映射。

**Tech Stack:** Dart / Flutter；`package:teampilot_common`（`AgentId`）、`package:teampilot_agent_api`（契约）；测试一律 `RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart`。

## Global Constraints

- 只在 worktree `/home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a` 内操作；**永不触碰** `/home/hhoa/git/hhoa/teampilot/`（main checkout）。
- **绝不直接调用 `flutter test`**；测试一律 `cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart <paths/options>`。内层 `flutter analyze --no-fatal-infos --no-fatal-warnings` 退出 0、`error •` 为 0。
- **merge 后的 analyze 基线是 82 issues / 0 errors**。
- `teampilot-agent-api` 依赖白名单：`flutter`、`path`、`teampilot_common`、`ai_message_core`；`teampilot-common` 零 Flutter。
- **本计划只改类型，不删 `CliTool`、不删 `HookEventCapability` 静态 map、不迁文件到 api/common、不改运行时行为。** `CliTool` 的枚举值、`value`、`decode`/`tryParse` 全部保留；`CliTool.agentId` 是新增的过渡 getter，Spec 10.4 随 `CliTool` 一同删除。
- 每个 Task 一个 commit；显式路径 `git add`；不 merge、不 PR；`dart format` 只跑碰过的文件。
- 锁文件提交前 `git -C <worktree> checkout -- <显式路径>` 还原。
- `register_all.g.dart` sha256 必须仍是 `e5777f2bf5034d08ca83b87aa785a58cae05670cafd07cb400b63735a634f985`。
- **全量 suite 基线（Spec 10 入口复核，2026-11-13）**：`15:40 +12648 ~2 -4`，EXIT=1，`[E]`=4 = **2 个 main 侧确定性断言失败**（`work_home_step_test.dart: saving SSH profile alone does not call onBound`、`startup_gate_test.dart: save does not clear gate`；`home_unreachable_boot` 已被 main 修复）+ **2 个偶发 `loading` 抖动**（`extension_repository_test.dart`、`file_tree_drop_region_test.dart`，单跑消失）。本计划**不修也不豁免**这 2 个 main 失败；Task 5 验收按此集合比对，出现第 4 类 → `BLOCKED`。

---

## Scope Check

- `CliTool` 全仓 **4796 处 / 871 文件**；`HookEventCapability.matrix` 有 **108 个 `CliTool` key**；`HookEventCapability.nativeEvent` **19 调用点**；`RuntimeEventEnvelopeDraft` 工厂调用 **18 处**、分布 **18 文件**；`managedRuntimeEventHookEntries` **5 调用点**。所以 10.1 约 **30 文件 / 150 处**，是「机械但需要逐点验证」的规模。
- `runtime_event_capability.dart` 仍是 app 实体（`RuntimeEventCapability implements CliCapability`，依赖 `HookEntry` / `HookEvent` / `MemberAgentStatusEndpoint` / `agentStatusHookUrl`），本计划**只改其 `cli` 参数类型**，不迁文件（迁移是 10.2 的后续）。
- `HookEventCapability` 迁 api 需要 `HookEntry` / `HookEvent` 先下沉，超出 10.1；本计划只把 matrix key 改为 `AgentId`（`AgentId` 已在 common，const 可用）。

## File Structure

| 路径 | 职责 | 动作 |
|---|---|---|
| `client/lib/models/team_config.dart` | `CliTool` + `AgentId get agentId` 过渡桥 | **改**（Task 1） |
| `client/packages/teampilot-common/lib/src/agent_id.dart` | `AgentId` + `tryParse`（journal 兼容用） | **改**（Task 1） |
| `client/lib/models/hook_event.dart` | `HookEventCapability.matrix` key `CliTool → AgentId` + `nativeEvent(event, AgentId)` | **改**（Task 2） |
| 19 个 `HookEventCapability.nativeEvent` 调用点 | 传 `cli.agentId` | **改**（Task 2） |
| `client/lib/services/agent_runtime/runtime_event.dart` | `RuntimeEventEnvelopeDraft.cli: AgentId` | **改**（Task 3） |
| `client/lib/services/agent_runtime/runtime_event_journal.dart` | `cli` 序列化 `AgentId.value` + 旧 `.name` 兼容 | **改**（Task 3） |
| 18 个 `RuntimeEventEnvelopeDraft` 构造点 / `agent_event_gateway.dart` | 传 `cli.agentId` | **改**（Task 3） |
| `client/lib/services/cli/registry/capabilities/runtime_event_capability.dart` | `managedRuntimeEventHookEntries(cli: AgentId)` | **改**（Task 4） |
| 5 个 `managedRuntimeEventHookEntries` 调用点（claude/flashskyai/codex/cursor/...） | 传 `CliTool.xxx.agentId` | **改**（Task 4） |
| `docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md` | §26 完成记录 | **改**（Task 5，append-only） |

---

### Task 1: `CliTool.agentId` 过渡桥 + `AgentId.tryParse`

**Files:**
- Modify: `client/lib/models/team_config.dart`
- Modify: `client/packages/teampilot-common/lib/src/agent_id.dart`
- Test: `client/packages/teampilot-common/test/agent_id_test.dart`

**Interfaces:**
- Produces: `CliTool.agentId`（`AgentId get agentId => AgentId(value);`）；`AgentId.tryParse(Object? raw)`（返回 `AgentId?`，非法返回 null，供 journal 反序列化）。

- [ ] **Step 1: 写失败测试**

在 `client/packages/teampilot-common/test/agent_id_test.dart` 追加：

```dart
  test('tryParse accepts valid ids and rejects malformed ones', () {
    expect(AgentId.tryParse('claude'), const AgentId('claude'));
    expect(AgentId.tryParse('qoder-cn'), const AgentId('qoder-cn'));
    expect(AgentId.tryParse('Qoder CN'), isNull);
    expect(AgentId.tryParse(''), isNull);
    expect(AgentId.tryParse(null), isNull);
  });
```

- [ ] **Step 2: 运行确认 RED**

```bash
cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-common
```
Expected: 编译失败/断言失败（`tryParse` 未定义）。

- [ ] **Step 3: 实现**

`client/packages/teampilot-common/lib/src/agent_id.dart`，在 `fromJson` 之后加：

```dart
  /// Lenient parse for untrusted/persisted input: null instead of throwing.
  static AgentId? tryParse(Object? raw) {
    final value = raw?.toString() ?? '';
    if (!_valid.hasMatch(value)) return null;
    return AgentId(value);
  }
```

`client/lib/models/team_config.dart`，在 `CliTool` 的 `value`/`decode` 附近加：

```dart
  /// Transitional bridge (Spec 10.1): the runtime-event identity is moving to
  /// the opaque `AgentId`. Removed together with `CliTool` in Spec 10.4.
  AgentId get agentId => AgentId(value);
```

（`team_config.dart` 已有 `import 'package:teampilot_common/teampilot_common.dart';`；若无则补。）

- [ ] **Step 4: 运行确认 GREEN**

```bash
cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-common
cd <worktree>/client && flutter analyze --no-fatal-infos --no-fatal-warnings 2>&1 | tail -2
```
Expected: common `+30`（29 + 1 新测试）、analyze 82/0。

- [ ] **Step 5: 提交**

```bash
cd <worktree> && git add client/lib/models/team_config.dart client/packages/teampilot-common/lib/src/agent_id.dart client/packages/teampilot-common/test/agent_id_test.dart && git commit -m "feat(common): add AgentId.tryParse and the transitional CliTool.agentId bridge"
```

---

### Task 2: `HookEventCapability` matrix 去 `CliTool`

**Files:**
- Modify: `client/lib/models/hook_event.dart`（`Map<CliTool, HookCliSupport>` → `Map<AgentId, HookCliSupport>`；108 个 key；`nativeEvent(event, AgentId)`）
- Modify: 19 个 `HookEventCapability.nativeEvent(...)` 调用点（传 `cli.agentId` / `CliTool.xxx.agentId`）
- Test: `client/test/models/hook_event_test.dart`（若无，加到现有 hook 矩阵测试）

**Interfaces:**
- Consumes: `CliTool.agentId`、`AgentId`（Task 1）。
- Produces: `HookEventCapability.matrix` 为 `const Map<HookEvent, Map<AgentId, HookCliSupport>>`；`static String? nativeEvent(HookEvent event, AgentId id)`。

- [ ] **Step 1: 写失败测试**

在 `client/test/models/hook_event_test.dart`（或现有 hook 矩阵测试文件）追加：

```dart
  test('nativeEvent resolves through AgentId for every cli that has a row', () {
    expect(
      HookEventCapability.nativeEvent(HookEvent.sessionStart, const AgentId('claude')),
      'SessionStart',
    );
    expect(
      HookEventCapability.nativeEvent(HookEvent.sessionStart, const AgentId('cursor')),
      'sessionStart',
    );
    expect(
      HookEventCapability.nativeEvent(HookEvent.sessionStart, const AgentId('qoder-cn')),
      'SessionStart',
    );
  });
```

- [ ] **Step 2: 运行确认 RED**

```bash
cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart test/models/hook_event_test.dart
```
Expected: 编译失败（类型不匹配 / `AgentId` 参数未定义）。

- [ ] **Step 3: 改 matrix 与 nativeEvent**

`client/lib/models/hook_event.dart`：
- `static const Map<HookEvent, Map<CliTool, HookCliSupport>> matrix` → `static const Map<HookEvent, Map<AgentId, HookCliSupport>> matrix`。
- 把 matrix 内 **全部 108 个** `CliTool.xxx:` key 改成 `AgentId('xxx'):`（取值用 `CliTool.xxx.value`：`claude` / `codex` / `flashskyai` / `opencode` / `cursor` / `gemini` / `codebuddy` / `antigravity` / `qoder` / `qoder-cn` / `grok`）。**不得改任何 `HookCliSupport` 的 `supported` / `nativeEvent` 值。**
- `static String? nativeEvent(HookEvent event, CliTool cli)` → `static String? nativeEvent(HookEvent event, AgentId id)`，内部 `matrix[event]?[id]?.nativeEvent`。
- 文件需 `import 'package:teampilot_common/teampilot_common.dart';`（若已有则复用）。

- [ ] **Step 4: 改 19 个调用点**

用 `grep -rn "HookEventCapability.nativeEvent" client/lib client/test` 逐一改：`HookEventCapability.nativeEvent(event, CliTool.claude)` → `HookEventCapability.nativeEvent(event, CliTool.claude.agentId)`（其它 CLI 同理）。**只改第二实参，不改 `event` 或其它逻辑。**

- [ ] **Step 5: 运行确认 GREEN**

```bash
cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart test/models/hook_event_test.dart
cd <worktree>/client && flutter analyze --no-fatal-infos --no-fatal-warnings 2>&1 | tail -2
```
Expected: 测试通过、analyze 82/0。若 analyze 报某个调用点未改，逐个补 `agentId`。

- [ ] **Step 6: 提交**

```bash
cd <worktree> && git add client/lib/models/hook_event.dart <19 个调用点文件，显式列出> && git commit -m "refactor(hooks): key HookEventCapability by AgentId instead of CliTool"
```

---

### Task 3: `RuntimeEventEnvelopeDraft.cli` → `AgentId` + journal 兼容

**Files:**
- Modify: `client/lib/services/agent_runtime/runtime_event.dart`（4 处 `CliTool` → `AgentId`）
- Modify: `client/lib/services/agent_runtime/runtime_event_journal.dart`（序列化 `cli.value` + 旧 `.name` 兼容）
- Modify: 18 个 `RuntimeEventEnvelopeDraft` 构造点（含 `agent_event_gateway.dart`）
- Test: `client/test/services/agent_runtime/runtime_event_journal_test.dart`（或现有 journal 测试）

**Interfaces:**
- Consumes: `CliTool.agentId`、`AgentId.tryParse`。
- Produces: `RuntimeEventEnvelopeDraft.cli` 为 `AgentId`；三个工厂的 `required AgentId cli`；`RuntimeEventEnvelope.cli` 同型。

- [ ] **Step 1: 写失败测试（journal 往返 + 旧 name 兼容）**

在现有 `client/test/services/agent_runtime/runtime_event_journal_test.dart` 追加（沿用该文件已有的 `FileRuntimeEventJournal` + `InMemoryFilesystem` 模式；`_encode`/`_decode` 是私有的，测试必须走 `append`/`replay`）：

```dart
  test('file journal round-trips cli as an AgentId', () async {
    final fs = InMemoryFilesystem();
    const seat = RuntimeSeatKey(sessionId: 'session', memberId: 'member');
    final journal = FileRuntimeEventJournal(
      journalRoot: '/runtime/events',
      fs: fs,
    );
    await journal.append(
      RuntimeEventEnvelopeDraft.promptSubmitted(
        seat: seat,
        cli: const AgentId('qoder-cn'),
        prompt: 'hi',
        occurredAt: DateTime.utc(2026),
      ),
    );
    final reopened = FileRuntimeEventJournal(
      journalRoot: '/runtime/events',
      fs: fs,
    );
    final restored = await reopened.replay(seat).toList();
    expect(restored.single.cli, const AgentId('qoder-cn'));
  });

  test('file journal accepts legacy CliTool.name cli values', () async {
    final fs = InMemoryFilesystem();
    const seat = RuntimeSeatKey(sessionId: 'session', memberId: 'member');
    final journal = FileRuntimeEventJournal(
      journalRoot: '/runtime/events',
      fs: fs,
    );
    await journal.append(
      RuntimeEventEnvelopeDraft.seatIdle(
        seat: seat,
        cli: const AgentId('qoder-cn'),
        occurredAt: DateTime.utc(2026),
      ),
    );
    // Rewrite the persisted line to the pre-10.1 shape: CliTool.name (qoderCn).
    final entries = await fs.listDirRecursive('/runtime/events');
    final path = entries
        .where((e) => !e.isDirectory && e.name.endsWith('.jsonl'))
        .map((e) => fs.pathContext.join('/runtime/events', e.name))
        .single;
    final raw = (await fs.readString(path))!;
    await fs.atomicWrite(path, raw.replaceAll('"cli":"qoder-cn"', '"cli":"qoderCn"'));

    final reopened = FileRuntimeEventJournal(
      journalRoot: '/runtime/events',
      fs: fs,
    );
    final restored = await reopened.replay(seat).toList();
    expect(restored.single.cli, const AgentId('qoder-cn'));
  });
```

（若 `listDirRecursive` 返回的 `name` 是相对路径而非 basename、或 journal 文件在子目录，按实际布局用 `e.name` 拼出完整路径；以 `runtime_event_journal.dart` 的 `_fileFor` 实际布局为准，**不得为此新增公开 API**。）

- [ ] **Step 2: 运行确认 RED**

```bash
cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart test/services/agent_runtime/runtime_event_journal_test.dart
```
Expected: 编译失败（`cli` 仍是 `CliTool` / `AgentId` 不可赋）。

- [ ] **Step 3: 改 `runtime_event.dart`**

4 处 `required CliTool cli` → `required AgentId cli`；`final CliTool cli;` → `final AgentId cli;`。删 `import '../../models/team_config.dart';`，改 `import 'package:teampilot_common/teampilot_common.dart';`。其余（工厂体、`RuntimeSeatKey`、`RuntimeEventEnvelope`）不动。

- [ ] **Step 4: 改 journal 序列化**

`client/lib/services/agent_runtime/runtime_event_journal.dart`：
- `'cli': event.cli.name` → `'cli': event.cli.value`。
- 反序列化：`final cliName = value['cli'] as String?;` 之后，用**兼容旧 name** 的方式解析（`runtime_event_journal.dart` 未依赖 `package:collection`，用显式循环）：

```dart
    String? legacyValue;
    for (final c in CliTool.values) {
      if (c.name == cliName) {
        legacyValue = c.value;
        break;
      }
    }
    final cli = AgentId.tryParse(cliName) ?? AgentId.tryParse(legacyValue);
```

（旧数据 `qoderCn` → 查到 `qoder-cn`；新数据 `qoder-cn` → `AgentId.tryParse` 直接通过。）
- 保留原有 `cli == null` 的丢弃/跳过分支语义不变。

- [ ] **Step 5: 改 18 个构造点**

`grep -rn "RuntimeEventEnvelopeDraft\.\(promptSubmitted\|statusReported\|seatIdle\)" client/lib client/test`，把 `cli: CliTool.xxx` → `cli: CliTool.xxx.agentId`（`agent_event_gateway.dart:150` 的 `cli: cli` → `cli: cli.agentId`，`:158` 的 `cli: runtimeDraft.cli` 保持）。若某处已持有 `AgentId`，保持不动。

- [ ] **Step 6: 运行确认 GREEN**

```bash
cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart test/services/agent_runtime
cd <worktree>/client && flutter analyze --no-fatal-infos --no-fatal-warnings 2>&1 | tail -2
```
Expected: 通过、analyze 82/0。

- [ ] **Step 7: 提交**

```bash
cd <worktree> && git add client/lib/services/agent_runtime/runtime_event.dart client/lib/services/agent_runtime/runtime_event_journal.dart <18 构造点文件> && git commit -m "refactor(runtime): carry AgentId on runtime event envelopes with legacy journal compatibility"
```

---

### Task 4: `RuntimeEventCapability` 的 hook 贡献去 `CliTool`

**Files:**
- Modify: `client/lib/services/cli/registry/capabilities/runtime_event_capability.dart`（`cli: CliTool` → `AgentId`）
- Modify: 5 个 `managedRuntimeEventHookEntries(...)` 调用点
- Modify: `RuntimeEventCapability.normalizeRuntimeEvent` 的 9 个 CLI 实现（`chat_interaction.dart`）
- Test: `client/test/services/cli/registry/capabilities/runtime_event_capability_test.dart`（或现有）

**Interfaces:**
- Consumes: `HookEventCapability.nativeEvent(event, AgentId)`（Task 2）、`CliTool.agentId`。
- Produces: `managedRuntimeEventHookEntries({required AgentId cli, required RuntimeEventHookContext context})`。

- [ ] **Step 1: 写失败测试**

新建 `client/test/services/cli/registry/capabilities/runtime_event_capability_test.dart`：

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/hook_entry.dart';
import 'package:teampilot/services/agent_status/member_agent_status_endpoint.dart';
import 'package:teampilot/services/cli/registry/capabilities/runtime_event_capability.dart';
import 'package:teampilot_common/teampilot_common.dart';

void main() {
  test('managedRuntimeEventHookEntries keys native events by AgentId', () {
    final entries = managedRuntimeEventHookEntries(
      cli: const AgentId('claude'),
      context: const RuntimeEventHookContext(
        endpoint: MemberAgentStatusEndpoint(url: 'http://127.0.0.1:1234/hook'),
        memberId: 'm1',
      ),
    );
    expect(entries, hasLength(9));
    expect(entries.first.action, isA<HttpHookAction>());
  });
}
```

- [ ] **Step 2: 运行确认 RED**

```bash
cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart test/services/cli/registry/capabilities/runtime_event_capability_test.dart
```
Expected: 编译失败（`AgentId` 不可赋给 `CliTool`）。

- [ ] **Step 3: 改引擎与接口**

`runtime_event_capability.dart`：
- `managedRuntimeEventHookEntries({required CliTool cli, ...})` → `{required AgentId cli, ...}`；内部 `HookEventCapability.nativeEvent(event, cli)` 现在直接收 `AgentId`（Task 2 已改），无需 `.agentId`。
- `RuntimeEventCapability.normalizeRuntimeEvent` 的签名不变（返回 `RuntimeEventEnvelopeDraft`，其 `cli` 已由实现方填）。
- 删 `import '../../../../models/team_config.dart';`（若不再用 `CliTool`），加 `package:teampilot_common/teampilot_common.dart`（若缺）。

- [ ] **Step 4: 改 5 个调用点 + 9 个 CLI 实现**

- `grep -rn "managedRuntimeEventHookEntries(cli:" client/lib client/test`：`cli: CliTool.claude` → `cli: CliTool.claude.agentId`（其它 CLI 同理）。
- 9 个 `chat_interaction.dart` 的 `normalizeRuntimeEvent`：`RuntimeEventEnvelopeDraft.promptSubmitted(cli: CliTool.claude, ...)` → `cli: CliTool.claude.agentId`（Task 3 已把 `cli` 改成 `AgentId`，这里补齐）。

- [ ] **Step 5: 运行确认 GREEN**

```bash
cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart test/services/cli/registry/capabilities test/services/agent_runtime
cd <worktree>/client && flutter analyze --no-fatal-infos --no-fatal-warnings 2>&1 | tail -2
```
Expected: 通过、analyze 82/0。

- [ ] **Step 6: 提交**

```bash
cd <worktree> && git add client/lib/services/cli/registry/capabilities/runtime_event_capability.dart <5 调用点 + 9 实现文件> && git commit -m "refactor(runtime): contribute managed hook entries by AgentId"
```

---

### Task 5: 验收 + spec §26

**Files:**
- Modify: `docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md`（append §26）

- [ ] **Step 1: 生成物 + 4 包 + 门禁复核**

```bash
cd <worktree>/client && sha256sum packages/teampilot-agents/teampilot-agents-bundle/lib/register_all.g.dart
```
Expected: `e5777f2bf…f985`。4 包 `--package`（common 30 / api 44 / claude 6 / bundle 10，以实测为准）；门禁 8/8；analyze 82/0。

- [ ] **Step 2: 全量 suite（一次真实后台运行）**

```bash
cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart > /tmp/spec10-1-full-suite.log 2>&1; echo "EXIT=$?"
```
后台跑至真实完成（约 16 分钟），记录实际 EXIT、末行 `+N ~M -K`、`[E]`/`Some tests failed`/`Address already in use` 计数与失败清单。

**判据**：失败集合必须**恰好等于**入口基线 `15:40 +12648 ~2 -4`（2 个 main 断言失败 + 2 个 loading 抖动，`loading` 可能消失）。出现任何**断言类第 4 类**失败 → `BLOCKED`，如实上报，不修代码/测试、不发明豁免、不重跑。

- [ ] **Step 3: 写 spec §26（append-only）**

追加 `## 26. Spec 10.1 完成记录（RuntimeEvent 能力族 CliTool → AgentId）`：
- **26.1 交付提交**：Task 1–4 的 commit 哈希/标题；计划提交与 merge `5a6396e9b` 单列。
- **26.2 验证**：命令、退出码、计数、生成物 sha、analyze 82/0、suite 与基线比对。
- **26.3 设计裁决**：(1) 10.1 只改类型、不迁文件、不删静态 matrix（迁 api 需先下沉 `HookEntry`/`HookEvent`，归 10.2+）；(2) `CliTool.agentId` 是过渡桥，随 `CliTool` 在 10.4 删除；(3) journal 旧数据 `CliTool.name`（`qoderCn`）与新 `AgentId.value`（`qoder-cn`）不同，反序列化做兼容映射并测试；(4) §108 个 matrix key 全量改写、19+18+5 调用点显式跟进。
- **26.4 Spec 10 路线图状态**：10.1 DONE；10.2（`ClaudeChatInteraction` 进包，依赖本检查点的 `RuntimeEvent` 去 `CliTool`）、10.3（8 端口装配 + registry 桥接）、10.4（其余 8 CLI + `CliTool` 删除 + facade/双份副本）、10.5（UI/legacy/arb/文档）待做。明确「范围裁定非 suite 豁免」。
- **26.5 gate status**：Global Constraints 逐条；结转 deferred minors；记录 2 个 main 失败由 main 侧修。

- [ ] **Step 4: 提交**

```bash
cd <worktree> && git checkout -- client/pubspec.lock client/packages/*/pubspec.lock client/packages/teampilot-agents/*/pubspec.lock 2>/dev/null
git add docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md && git commit -m "docs: record Spec 10.1 (runtime-event identity moved to AgentId)"
```

---

## Spec 10 后续子项目（入口，写实）

见 Task 5 Step 3 的 §26.4。10.2 的第一步是把 `RuntimeEventCapability` / `RuntimeEventHookContext` / `managedRuntimeEventHookEntries` 迁入 api（需先评估 `HookEntry` / `HookEvent` / `MemberAgentStatusEndpoint` / `agentStatusHookUrl` 的下沉顺序），再迁 `chat_interaction.dart` 的 claude 实现。

## Self-Review 结论

- **Spec coverage**：§25.5(a)（`CliTool → AgentId`）的 RuntimeEvent 链路由 Task 1–4 完成；(b) `ClaudeChatInteraction` 进包由 10.2 承接（依赖本计划）；(c)(d)(e) 由后续子项目承接。§25.4#10 的双份副本收敛归 10.4。
- **Placeholder scan**：Task 3 Step 1 / Task 4 Step 1 的测试用「该测试文件现有的 encode/decode / endpoint fake」并给了约束（不新增生产 API），是明确的判定条件而非占位；其余步骤含完整代码/命令。
- **Type consistency**：`AgentId` 贯穿 `CliTool.agentId` / matrix / `RuntimeEventEnvelopeDraft` / `managedRuntimeEventHookEntries`；`HookEventCapability.nativeEvent(event, AgentId)` 与 19 调用点一致。
