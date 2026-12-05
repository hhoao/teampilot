# Spec 1/1B-5 — D2 扩展前置（capability 生命周期模型 + McpServerSpec.hashCode 真修）Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 履行 1B-4 final review 与 spec §19.5(a0) 列为「扩展前必须先做」的两项 FIRST 义务——定下 capability 生命周期/缓存模型（修好 dead mtime cache）、真修 `McpServerSpec` 的 `==`/`hashCode` 契约违反——并正式修订 §19.5(a)「其余 7 组端口 TDD」的口径（其真实前置是能力迁入，不是孤立补签名）。

**Architecture:** 在 `AgentRegistry.register` 时把 `definition.capabilities` 物化为不可变列表快照，`capability<T>()` 从快照读取、永不重枚举 getter —— 使有状态能力（`ClaudeRosterActivityCapability` 的 mtime 缓存）在多次查询间复用同一实例。`McpServerSpec` 的 map 哈希改为 `Object.hashAllUnordered(entries.map((e) => Object.hash(e.key, e.value)))`，与不计顺序的 `_mapEquals` 自洽，且不改变 `args` 的 `Object.hashAll`（list 保序，与 `_listEquals` 一致）。

**Tech Stack:** Dart 3.8+ / Flutter、`package:flutter_test`、`package:test`、`cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart <path/option>`、`flutter analyze --no-fatal-infos --no-fatal-warnings`、`git diff --exit-code`、worktree 绝对路径脚本（批量）。

## Global Constraints

- **绝不直接调用 `flutter test`**；一律 `cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart <path/option>`。内层 `flutter analyze --no-fatal-infos --no-fatal-warnings`；单文件用 `<path>`，整包用 `--package <path>`。本机既有 lockfile-host 条件（`PUB_HOSTED_URL=pub.dev` vs 锁文件解析自 `pub.flutter-io.cn`）需该环境变量；`--package`/`flutter pub get` 会临时改写锁文件，提交前 `git -C <worktree> restore <path>` 还原，不提交、不删除、不修改任何 `pubspec.lock` 或 `build/`。
- **`teampilot-common` 运行时零 Flutter、零第三方依赖**，不得 import `package:flutter/`，不得 import `package:teampilot/`（app）；搬进/驻留 common 的数据 model 保持零 import（`mcp_server_spec.dart` 当前 0 import，改 `hashCode` 不得引入任何 import——`Object.hashAllUnordered` 是 `dart:core`）。
- **`teampilot-agent-api` 只依赖 `flutter/widgets.dart` 的 `Widget`/`BuildContext` 类型 + `teampilot_common`**，不得 import `package:teampilot/`，不得 import 其它 `teampilot_agent_*` 包。
- **agent 包不得出现 `package:teampilot/` 开头的 import**；app 源码不得 import/export 任何具体 agent 包。
- 能力接口沿用现有名字（`*Capability` 后缀、`CliCapability` 别名），不做全局 `Agent*` 重命名。
- **生成物 `register_all.g.dart` 内容必须不变**；本计划不改 `ClaudeAgentDefinition` 的类名 / 单参构造 `ClaudeAgentDefinition(this.context)` / `@TeampilotAgent` 注解。
- 每个 Task 结束都要 `git commit`；提交只含本 Task 文件、用显式路径，绝不 `git add -A` / `git commit -a`。
- 本计划范围内**不修改** `app_shell.dart`、`CliBootstrap`、`built_in_cli_tools.dart`、`cli_tool_registry.dart`、`client/pubspec.yaml`、`client/pubspec.lock`、`register_all.g.dart`、`services/cli/claude/` 下任何现有文件、`services/io/filesystem.dart`；`client/lib/models/mcp_server_spec.dart` 是 1B-4 落的 re-export facade，**本计划不动它**（真身在 common）。
- **worktree 隔离（严格执行）**：所有编辑只在本 worktree `/home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a/` 内、用绝对路径进行；**绝不触碰主 checkout** `/home/hhoa/git/hhoa/teampilot/`（`main` 分支、有 42 个未提交改动）。dispatch 时把 brief 里每条 `cd client` 都替换成 `cd <worktree>/client`，编辑用绝对路径，git 用 `git -C <worktree>`。
- **改写与验证手段**：3 处改动是明确的行内点改（直接 `Edit`/`Write`）；批量脚本（若需要）必须用 worktree 内绝对路径，最终一律以 `flutter analyze --no-fatal-infos --no-fatal-warnings` + `dart run tool/run_tests.dart` 兜底（AGENTS.md 硬规则）。不使用任何 IDE/MCP 辅助工具。

---

## Scope Check（1B 的切分，来自 writing-plans）

Spec §9 定义 1B = claude 50 文件迁入包 + 依赖改走 common/api/端口 + UI→`AgentUiFactory` + 生产接线 + 过渡 facade/legacy adapter。1B-1..1B-4 已完成（契约地基、能力契约薄片、共享纯 Dart 契约批量下沉、D2 端口倒置第一次写实 + foundation model 下沉第一批），各经整检查点 review。§19.5 把 1B-4 之后的入口列为 (a0) 两项 FIRST 义务、(a) 其余 7 组端口 TDD、(b) `CliTool→AgentId`→Spec 10、(c) 生产接线/UI/legacy adapter/facade 清理、(d) suite 复核。

**本计划实测复核发现「(a) 其余 7 组端口 TDD」在 claude 包内无法写实**（与 1B-2/1B-3/1B-4 定 scope 同构的诚实收敛，有实测数据，非回避）：

- claude 包**已迁入能力实现 = 2 个**（`native_commands.dart`、`roster_activity_capability.dart`）；app 侧 `services/cli/claude/capabilities/` **待迁能力 = 24 个** + 根目录 12 个文件（`claude_tool.dart`、`provider.dart` 姊妹文件、`headless.dart` 等）。
- claude 包对其余端口的**真实消费 ≈ 0**：`Process=0` 文件；`AgentLogger`/`AgentStorage` 端口 0 消费（`provider_persistence.dart` 用 `AppLogger.instance.d` 单例、非注入端口）；`AppLocalizations` 仅 1 处且是 `claude_provider_form_section.dart` 类 Flutter UI 文件（§18.8(c) 归 UI→`AgentUiFactory`）。
- 真实的端口消费点在**还没迁入 claude 包**的 24 个 app 侧能力里（`homeDirectory` 6 文件、`AppLogger` 1 文件等）。**没有真实调用点，就无法「从调用点 TDD 长出签名」**——自上而下预设签名正是 1B-1/1B-2/1B-3/1B-4 反复否决的做法（§5.3）。
- 结论：**端口扩展的真实前置是「能力迁入」，二者必须成对进行**，是独立的、更大的检查点（24 个能力迁入 + 逐个处理 app 耦合 / 跨 CLI 共享归属 / model 下沉），不是 1B-5 能写实的内容。

故 **1B-5 收敛为「D2 扩展前置」一个可独立验证的检查点**：只做 §19.5(a0) 两项 FIRST 义务（reviewer 明确要求「在把 D2 扩展到其余 7 组端口 + 生产接线之前必须先做」），并正式修订 §19.5(a) 口径（裁决写进 spec §20，不改 §19.5 原文以存历史）：

| 检查点 | 范围 | 计划 |
|--------|------|------|
| 1B-1（已完成） | 契约地基 + 3 纯数据 model 下沉 + facade + bundle 契约测试 | `2026-11-10-cli-agent-packages-1b-1.md` |
| 1B-2（已完成） | 能力契约打通薄片（typedef 桥接 + `NativeCommandCapability` 进 api + 实现进包 + 端到端查询） | `2026-11-10-cli-agent-packages-1b-2.md` |
| 1B-3（已完成） | 共享纯 Dart 契约批量下沉（2 能力契约进 api + 2 共享引擎进 common + facade + 值对象能力注册） | `2026-11-10-cli-agent-packages-1b-3.md` |
| 1B-4（已完成） | D2 端口倒置第一次写实（`AgentFileSystem` 真实签名 + claude 包端口消费者 + app adapter + 端到端注入）+ foundation model 下沉第一批 | `2026-11-10-cli-agent-packages-1b-4.md` |
| **1B-5（本计划）** | **D2 扩展前置**：capability 生命周期/缓存模型（registry 物化，修好 §19.3#7 dead cache）+ `McpServerSpec.hashCode` 真修（§19.3#5 §19.5(a0)(ii)）+ §19.5(a) 口径修订 + 门禁/验收/spec §20 | 本文 |

**为何 1B-5 是 3 个 Task 而非只做两个「技术债修复」**：这两项不是修修补补——(i) capability 生命周期是 D2 模板能否安全扩展的**架构前提**（reviewer 列为 Important I1，明确要求扩展前解决）；(ii) `hashCode` 是 foundation 层的**正确性缺陷**（reviewer 列为 Important I2）。二者由真实行为测试兜底（实例稳定 / cache 命中 / order-insensitive hash 与 `==` 自洽），并配套 §19.5(a) 口径修订，使后续「能力迁入 + 端口同步」检查点有正确入口。

## File Structure

```
client/
  packages/teampilot-agent-api/
    lib/src/agent_registry.dart            # 改：register 物化 capabilities；capability<T> 从快照取（Task 1）
    test/agent_registry_test.dart          # 改：+实例稳定 / getter 只调一次测试（Task 1）
  packages/teampilot-common/
    lib/src/models/mcp_server_spec.dart    # 改：_payloadHash 的 map 分支改 Object.hashAllUnordered（Task 2）
    test/mcp_server_spec_test.dart         # 改：+order-insensitive hashCode 契约测试（Task 2）
  test/services/cli/
    agent_registration_test.dart           # 改：+registry 物化后 cache 命中端到端测试；_Stub.readString 加计数（Task 1）
  packages/teampilot-agents/teampilot-agents-bundle/
    test/agent_boundary_test.dart          # 不改（本计划不加新门禁；既有门禁覆盖依赖方向）
docs/superpowers/specs/
  2026-11-09-cli-agent-packages-design.md  # 改：追加 §20（Task 3）
```

**文件职责说明**：`agent_registry.dart` 是唯一改 cache 生命周期的位置（机制层保证，不用每个 definition 记得 memoize）；`mcp_server_spec.dart` 真身在 common（app 侧 `models/mcp_server_spec.dart` 是 1B-4 落的 facade，不动）；`agent_registration_test.dart` 承载「物化后同一实例 + cache 命中」的端到端证据。

---

### Task 1: capability 生命周期模型 —— `AgentRegistry` 物化 capabilities（修好 dead mtime cache）

**Files:**
- Modify: `client/packages/teampilot-agent-api/lib/src/agent_registry.dart`
- Modify: `client/packages/teampilot-agent-api/test/agent_registry_test.dart`
- Modify: `client/test/services/cli/agent_registration_test.dart`

**Interfaces:**
- Consumes: `AgentDefinition.capabilities`（`Iterable<AgentCapability>`）；`AgentRegistry.capability<T extends AgentCapability>(AgentId)`；app 测试的 `_Stub`（`implements` 8 组端口）+ `AgentPorts` + `registerAllAgents`（1B-2 既有链路）；`ClaudeRosterActivityCapability` 的实例级 mtime cache（1B-4）。
- Produces: `AgentRegistry` 物化语义——`register` 时 `definition.capabilities.toList(growable: false)` 存快照，`capability<T>` 只遍历快照、不再每次调 getter；同一 `AgentRegistry` 内重复 `capability<T>(id)` 返回**同一实例**。

- [ ] **Step 1: 写失败测试（api 层：getter 只枚举一次、lookup 稳定）**

在 `client/packages/teampilot-agent-api/test/agent_registry_test.dart` 的 `main()` 内追加：

```dart
  test('register materializes capabilities once; lookup returns a stable instance',
      () {
    final registry = AgentRegistry();
    var enumerations = 0;
    final def = _CountingDefinition(
      const AgentId('fake'),
      onEnumerate: () => enumerations++,
    );
    registry.register(def);

    final a = registry.capability<_FakeCapability>(const AgentId('fake'));
    final b = registry.capability<_FakeCapability>(const AgentId('fake'));
    expect(identical(a, b), isTrue,
        reason: 'capability<T> must return the same materialized instance');
    expect(enumerations, 1,
        reason: 'capabilities getter must be enumerated once at register, '
            'not re-enumerated per lookup');
  });
```

在同文件的 `_FakeUiFactory` 之后、`void main()` 之前追加 `_CountingDefinition`：

```dart
final class _CountingDefinition implements AgentDefinition {
  _CountingDefinition(this._id, {required this.onEnumerate});

  final AgentId _id;
  final void Function() onEnumerate;
  static const _cap = _FakeCapability();

  @override
  AgentId get id => _id;
  @override
  Iterable<AgentCapability> get capabilities {
    onEnumerate();
    return const [_cap];
  }

  @override
  AgentMetadata get metadata => const AgentMetadata(
    displayName: 'Counting',
    icon: 'counting.svg',
    hookSupport: {},
    providerPersistenceStrategy: 'default',
    usageCategory: 'cli',
    transport: {'pty'},
  );
  @override
  AgentUiFactory get ui => const _FakeUiFactory();
}
```

- [ ] **Step 2: 写失败测试（app 层：物化后同一实例、mtime cache 命中）**

先给 `client/test/services/cli/agent_registration_test.dart` 的 `_Stub` 加 readString 计数（`_Stub` 是共享 fake、无 `const` 构造、以 `_Stub()` 非 const 实例化，加一个可变字段不影响既有 5 个 test）：在 `_Stub` 类体的 `implements ... {` 之后、第一个 `@override` 之前加字段
```dart
  int readStringCount = 0;
```
并把 `_Stub` 现有的单行 `readString`（当前为 `Future<String?> readString(String path) async => '{"members":[{"name":"alice","isActive":true},{"name":"bob"}]}';`）**整行替换**为（返回值逐字不变，仅增计数）：
```dart
  @override
  Future<String?> readString(String path) async {
    readStringCount++;
    return '{"members":[{"name":"alice","isActive":true},{"name":"bob"}]}';
  }
```
`_Stub` 的其它方法（`homeDirectory`/`readJson`/`writeJson`/`joinAll`/`stat`/`run`/其余端口方法）与 `_allPorts`、既有 5 个 test **一律不动**。

然后在 `main()` 内、现有最后一个 test 之后追加：

```dart
  test('registry materialization keeps the roster mtime cache alive', () async {
    final fs = _Stub();
    final registry = AgentRegistry();
    registerAllAgents(
      registry,
      AgentContext(
        ports: AgentPorts(
          storage: _Stub(),
          fileSystem: fs,
          processRunner: _Stub(),
          modelCatalog: _Stub(),
          acpRuntime: _Stub(),
          hookRuntime: _Stub(),
          localization: _Stub(),
          logger: _Stub(),
        ),
      ),
    );

    final r1 = registry.capability<RosterActivityCapability>(
      const AgentId('claude'),
    );
    final r2 = registry.capability<RosterActivityCapability>(
      const AgentId('claude'),
    );
    expect(identical(r1, r2), isTrue,
        reason: 'repeated lookups must return the same materialized capability');

    await r1!.readMemberWorking(claudeConfigDir: '/cfg', cliTeamName: 'demo');
    await r2!.readMemberWorking(claudeConfigDir: '/cfg', cliTeamName: 'demo');
    expect(fs.readStringCount, 1,
        reason: 'second read must hit the mtime cache through the shared '
            'instance, not re-read config.json');
  });
```

- [ ] **Step 3: 运行测试确认 RED**

```bash
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agent-api test/agent_registry_test.dart
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart test/services/cli/agent_registration_test.dart
```
Expected: **两个新测试都 FAIL** —— api 层 `enumerations` 为 2（每次 lookup 重枚举，期望 1）；app 层 `identical(r1, r2)` 为 false 且 `fs.readStringCount` 为 2（每次 lookup 新实例、cache 各空、各读一次，期望 1）。既有测试仍通过。

- [ ] **Step 4: 改 `AgentRegistry` 物化 capabilities**

把 `client/packages/teampilot-agent-api/lib/src/agent_registry.dart` 的类体（`_definitions` 字段 + `register` + `capability`）改为：

```dart
final class AgentRegistry {
  final Map<AgentId, AgentDefinition> _definitions = {};
  final Map<AgentId, List<AgentCapability>> _capabilities = {};

  void register(AgentDefinition definition) {
    final existing = _definitions[definition.id];
    if (existing != null) {
      throw StateError(
        'Duplicate AgentId ${definition.id.value}: '
        '${existing.runtimeType} and ${definition.runtimeType}',
      );
    }
    // Materialize the capability list ONCE at register time. Some capabilities
    // are stateful (e.g. the roster mtime cache); re-enumerating a non-const
    // `capabilities` getter per lookup would build a fresh instance every time
    // and defeat that cache (Spec 1/1B-5, §19.3#7).
    final materialized = definition.capabilities.toList(growable: false);
    _definitions[definition.id] = definition;
    _capabilities[definition.id] = materialized;
  }

  AgentDefinition? tryGet(AgentId id) => _definitions[id];

  T? capability<T extends AgentCapability>(AgentId id) {
    final caps = _capabilities[id];
    if (caps == null) return null;
    for (final cap in caps) {
      if (cap is T) return cap;
    }
    return null;
  }

  // ... (all / launchable / defaultId / 其余保持原样，不动) ...
}
```

**不要改** `all`、`launchable`、`defaultId`、`UnknownAgentException`、`requireAgent` 的定义（它们只用 `_definitions`）。`register` 先做 `existing` 检查、再物化、再写两个 map（物化抛异常时两边都不写，保持原子）。

- [ ] **Step 5: 运行测试确认 GREEN + analyze**

```bash
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agent-api
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart test/services/cli/agent_registration_test.dart
cd client && flutter analyze --no-fatal-infos --no-fatal-warnings
```
Expected: api 包 `All tests passed!`（原 20 + 新增 1 = 21）；app `agent_registration_test.dart` `All tests passed!`（原 5 + 新增 1 = 6）；`flutter analyze` 退出 0、无新增 error（62 基线非致命 info/warning 不变）。此步验证：同一 registry 内 repeated `capability<T>` 返回同一实例、`capabilities` getter 只枚举一次、roster mtime cache 在 registry 路径命中（`readStringCount == 1`）。

- [ ] **Step 6: 提交**

```bash
cd /home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a && \
  git add client/packages/teampilot-agent-api/lib/src/agent_registry.dart \
          client/packages/teampilot-agent-api/test/agent_registry_test.dart \
          client/test/services/cli/agent_registration_test.dart && \
  git commit -m "feat(api): materialize registry capabilities once to keep stateful cache alive" -- \
          client/packages/teampilot-agent-api/lib/src/agent_registry.dart \
          client/packages/teampilot-agent-api/test/agent_registry_test.dart \
          client/test/services/cli/agent_registration_test.dart
```
提交前 `git status --short` 应只显示这 3 个文件（若 lockfile 被瞬时改写，`git -C <worktree> restore <path>`）。

---

### Task 2: `McpServerSpec.hashCode` 真修（order-insensitive map hash，与 `_mapEquals` 自洽）

**Files:**
- Modify: `client/packages/teampilot-common/lib/src/models/mcp_server_spec.dart`
- Modify: `client/packages/teampilot-common/test/mcp_server_spec_test.dart`

**Interfaces:**
- Consumes: `McpServerSpec`（`sealed`，`StdioMcpServer` / `RemoteMcpServer`）、`_mapEquals`（key-by-key、不计顺序）、`_listEquals`（保序）；`Object.hashAllUnordered`（`dart:core`，无需 import）。
- Produces: `_payloadHash` 的 map 分支改为 `Object.hashAllUnordered(entries.map((e) => Object.hash(e.key, e.value)))`，使 `a == b ⇒ a.hashCode == b.hashCode`（map 不计顺序）；`args` 保持 `Object.hashAll`（保序）。

- [ ] **Step 1: 写失败测试（order-insensitive hashCode 契约）**

在 `client/packages/teampilot-common/test/mcp_server_spec_test.dart` 的 `main()` 内追加：

```dart
  test('hashCode is order-insensitive for env maps and consistent with ==', () {
    const a = StdioMcpServer(
      name: 'n',
      command: 'c',
      env: {'A': '1', 'B': '2'},
    );
    const b = StdioMcpServer(
      name: 'n',
      command: 'c',
      env: {'B': '2', 'A': '1'},
    );
    expect(a, b, reason: 'env maps compare key-by-key, order-insensitive');
    expect(a.hashCode, b.hashCode,
        reason: '==-equal instances must share a hashCode');

    const different = StdioMcpServer(
      name: 'n',
      command: 'c',
      env: {'A': '1', 'B': '3'},
    );
    expect(a == different, isFalse);
    expect(a.hashCode == different.hashCode, isFalse,
        reason: 'different map content must produce a different hash');
  });

  test('RemoteMcpServer hashCode is order-insensitive for headers', () {
    const a = RemoteMcpServer(
      name: 'r',
      url: 'https://u',
      headers: {'X': '1', 'Y': '2'},
    );
    const b = RemoteMcpServer(
      name: 'r',
      url: 'https://u',
      headers: {'Y': '2', 'X': '1'},
    );
    expect(a, b);
    expect(a.hashCode, b.hashCode);
  });
```

- [ ] **Step 2: 运行测试确认 RED**

```bash
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-common test/mcp_server_spec_test.dart
```
Expected: **两个新测试 FAIL** —— `a == b` 通过（`_mapEquals` 不计顺序）但 `a.hashCode != b.hashCode`（当前 `Object.hashAll(map.entries)` 的 `MapEntry` 是 identity-based 哈希、且依赖插入顺序）。既有 4 个测试仍通过。

- [ ] **Step 3: 改 `_payloadHash` 的 map 分支**

把 `client/packages/teampilot-common/lib/src/models/mcp_server_spec.dart` 里的 `_payloadHash`：

```dart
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
```

**整块替换**为（`args` 保序用 `Object.hashAll`；map 不计顺序用 `Object.hashAllUnordered` + 每个 entry 的 `Object.hash(key, value)`）：

```dart
  Object? get _payloadHash => switch (this) {
    StdioMcpServer s => Object.hash(
      s.command,
      Object.hashAll(s.args),
      Object.hashAllUnordered(
        s.env.entries.map((e) => Object.hash(e.key, e.value)),
      ),
      s.cwd,
    ),
    RemoteMcpServer r => Object.hash(
      r.url,
      Object.hashAllUnordered(
        r.headers.entries.map((e) => Object.hash(e.key, e.value)),
      ),
      r.bearerTokenEnvVar,
    ),
  };
```

**不得**新增任何 import（`Object.hashAllUnordered` 在 `dart:core`）；**不得**改 `Object.hash(name, enabled, _payloadHash)` 外层、`==`、`_payloadEquals`、`_listEquals`、`_mapEquals`、`fromCatalogJson`、`toCatalogJson`（只改这两个 map 分支的哈希）。文件保持零 import。

- [ ] **Step 4: 运行测试确认 GREEN + analyze + Set/Map 用法审计**

```bash
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-common
cd client && flutter analyze --no-fatal-infos --no-fatal-warnings
```
Expected: common 包 `All tests passed!`（原 20 + 新增 2 = 22）；`flutter analyze` 退出 0、无新增 error。

审计（记录进 §20，不改代码）：确认当前无 `Set<McpServerSpec>` / `Map<McpServerSpec,…>` / 对 `McpServerSpec` 的 `==`/去重语义依赖——
```bash
cd /home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a && \
  grep -rnE "Set<McpServerSpec|Map<McpServerSpec|\.contains\(spec|distinct.*McpServerSpec" client/lib --include='*.dart' || echo "0 hash-sensitive McpServerSpec uses"
```
Expected: 输出 `0 hash-sensitive McpServerSpec uses`（或仅无关命中）。说明本修复是**契约正确性 + 预防**（避免 common 获消费者后 `Set`/`Map` key 出现 equal-but-different-hash 缺陷）。

- [ ] **Step 5: 提交**

```bash
cd /home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a && \
  git add client/packages/teampilot-common/lib/src/models/mcp_server_spec.dart \
          client/packages/teampilot-common/test/mcp_server_spec_test.dart && \
  git commit -m "fix(common): make McpServerSpec map hashing order-insensitive to match == semantics" -- \
          client/packages/teampilot-common/lib/src/models/mcp_server_spec.dart \
          client/packages/teampilot-common/test/mcp_server_spec_test.dart
```
提交前 `git status --short` 应只显示这 2 个文件（若 lockfile 被瞬时改写，`git -C <worktree> restore <path>`）。

---

### Task 3: 验收与 spec §20 记录

**Files:**
- Modify: `docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md`（追加 §20）

**Interfaces:**
- Consumes: Task 1–2 全部产出。
- Produces: 1B-5 完成记录、§19.5(a) 口径修订（`SDD-1B5-SCOPE-01`）、1B-6 精确入口、后续检查点事实源。

- [ ] **Step 1: 内层全量验证**

```bash
cd client && flutter pub get && flutter analyze --no-fatal-infos --no-fatal-warnings
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-common
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agent-api
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agent-claude
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agents-bundle
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart test/services/cli/cli_capability_test.dart test/services/cli/agent_registration_test.dart test/services/cli/app_agent_file_system_test.dart
```
Expected: 全部退出码 0。4 包计数：common **22**（20+2）/ api **21**（20+1）/ claude **5** / bundle **9**；app 三测试：cli_capability **1** / agent_registration **6**（5+1）/ app_agent_file_system **2**。`flutter analyze` 退出 0、62 基线非致命（0 error）。`flutter pub get` 若改写 `client/pubspec.lock`，`git -C <worktree> restore client/pubspec.lock` 还原。

- [ ] **Step 2: 生成物确定性**

```bash
cd client/packages/teampilot-agents/teampilot-agents-bundle && flutter pub get && dart run build_runner build
cd /home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a && \
  git diff --exit-code -- client/packages/teampilot-agents/teampilot-agents-bundle/lib/register_all.g.dart
```
Expected: `git diff --exit-code` 退出 0。`ClaudeAgentDefinition` 类名/单参构造/`@TeampilotAgent` 注解未变（本计划只改 `AgentRegistry` 实现和 common model 内部哈希，不碰 definition 结构），生成物不变（仍为 `import 'package:teampilot_common/teampilot_common.dart' as common;`、`registry.defaultId = const common.AgentId('claude');`、`registry.register(a0.ClaudeAgentDefinition(context));`）。build_runner 临时改写的 bundle `pubspec.lock` 已 `git restore`。

- [ ] **Step 3: 全量 suite（按 §15.8/§16.7/§17.8 处理并发抖动）**

```bash
cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart > /tmp/1b5-full-suite.log 2>&1; echo EXIT=$?
```
后台运行并等待真实退出码（约 16–22 分钟），不要提前断言结果。按 §15.8 / §16.7 / §17.8 既定规则：全量并发下偶发的 `loading ...` 加载抖动、loopback `Address already in use` 端口竞争、80ms 时序窗口类既有点测试（如 `chat_cubit_rewind_fork_fix_test.dart`）属既有环境噪声——单独运行该文件确认 `All tests passed!` 即视为非回归、如实记录，不修产品代码。**`SDD-1B2-RULING-01`（§17.8）/ `SDD-1B3-DEFERRAL-01`（§18.7）/ `SDD-1B4-SCOPE-01`（§19.4）的豁免/范围仅限其具名失败/对象，1B-5 必须重新确认全量 suite、不得沿用**；若出现涉及 1B-5 触及文件（`agent_registry.dart`、common `mcp_server_spec.dart`、`agent_registration_test.dart`）的真实断言失败，report `BLOCKED` 并附逐字失败输出。全量 suite 收尾若改写 `client/pubspec.lock`，`git -C <worktree> restore client/pubspec.lock` 还原，保证工作树干净。

- [ ] **Step 4: 追加 spec §20 并提交**

向 `docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md` 追加 `## 20. 1B-5 完成记录（D2 扩展前置：capability 生命周期 + hashCode 真修）`，写入**具体**结果、无占位符、无「通过/不通过」二选一、无「写明」类指令残留：

1. 日期 `2026-11-11`；Task 1–2 的实现提交 SHA + 本 §20 提交（第 3 个）。
2. Step 1–3 各验证命令与退出码；4 包计数（common 22 / api 21 / claude 5 / bundle 9）与 app 三测试计数（cli_capability 1、agent_registration 6、app_agent_file_system 2）；生成物确定性结论（`git diff --exit-code` 退出 0、`register_all.g.dart` 内容 unchanged）；全量 suite 结果（退出码、通过/跳过/失败计数、任何抖动及单跑确认，如实记录）。
3. **设计裁决记录**：
   - **capability 生命周期/缓存模型（修好 §19.3#7 dead cache）**：`AgentRegistry.register` 时把 `definition.capabilities.toList(growable: false)` 物化为快照，`capability<T>` 只遍历快照、永不重枚举非 const getter。这使有状态能力（`ClaudeRosterActivityCapability` 的 mtime cache）在多次查询间复用同一实例、缓存命中（测试实证 `readStringCount == 1`）。**为何在 registry 层而非每个 definition 用 `late final` memoize**：机制层保证（新增 definition 无需记得 memoize）vs 约定层；且不改 `AgentDefinition` 接口、不破既有 `same(cap)` 测试。`register` 先查重、再物化、再写两个 map，物化抛异常时保持原子（不写半份状态）。
   - **`McpServerSpec.hashCode` 真修（§19.3#5 / §19.5(a0)(ii)）**：`_payloadHash` 的 map 分支从 `Object.hashAll(map.entries)`（`MapEntry` identity-based、依赖插入顺序）改为 `Object.hashAllUnordered(entries.map((e) => Object.hash(e.key, e.value)))`，与不计顺序的 `_mapEquals` 自洽——`a == b ⇒ a.hashCode == b.hashCode`，不同内容哈希不同。`args` 保持 `Object.hashAll`（保序，与 `_listEquals` 一致）。零新增 import（`Object.hashAllUnordered` 属 `dart:core`），common 仍零 Flutter/零第三方。**审计结论**：当前全仓无 `Set<McpServerSpec>` / `Map<McpServerSpec,…>` / 对 `McpServerSpec` 的去重依赖（grep 实证），故本修复是**契约正确性 + 预防**（避免 common 获消费者后 hash 集合出现 equal-but-different-hash 缺陷），非修正在用行为。
   - **app 侧真身保持不动**：`client/lib/models/mcp_server_spec.dart` 仍是 1B-4 落的 re-export facade，真身在 common；改 common 真身经 facade 对所有 22 引用生效，零调用点改动。
4. **§19.5(a) 口径的正式修订**（裁决编号 `SDD-1B5-SCOPE-01`，日期 `2026-11-11`，裁决者 controller，用户已授权「按最好的架构和可扩展性来」）：
   - §19.5(a) 的「其余 7 组端口 TDD 增量」的真实前置是**能力迁入**：claude 包已迁能力实现仅 2 个（`native_commands`、`roster_activity_capability`），app 侧待迁能力 24 个 + 根目录 12 个文件；claude 包对其余端口的真实消费 ≈ 0（`Process=0`、`AgentLogger`/`AgentStorage` 端口 0 消费、`AppLocalizations` 仅 1 处且属 Flutter UI 归 §18.8(c)），真实消费点在**未迁入能力**里。故端口签名不能孤立臆测（§5.3），端口扩展与能力迁入必须**成对进行**，归 1B-6 及后续「能力迁入」检查点。
   - 1B-5 只履行 §19.5(a0) 两项 FIRST 义务（capability 生命周期模型 + hashCode 真修），不扩端口、不接生产接线；此为**计划阶段架构范围裁定，不是全量 suite 失败豁免**，不授予、不扩大任何 suite 失败豁免。
5. **后续检查点精确入口（写实、非占位）**：
   - (a) **能力迁入（1B-6 主任务）**：按依赖画像分批把 24 个 app 侧 claude 能力迁入 `teampilot-agent-claude`，每迁一个消费宿主服务的能力时**同步** TDD 长出对应 `AgentPorts` 方法（端口与能力成对）；先做零/低 app 依赖的小能力（`acp_background_transcript` 1app/18 行、`prompt_launch`/`model_launch`/`session_selection_launch`/`workspace_base_info` 0app），再做 `plugin.dart`（带传递闭包 + `crypto`/`equatable` 分层）与 filesystem 消费类（`mcp`/`acp`/`mcp_project_cleanup`）。
   - (b) `CliTool→AgentId` 身份策略、271→实测 409 文件、`decode` 去兜底、能力接口 `Agent*` 重命名 → **Spec 10**。
   - (c) app 侧 `CliBootstrap`/`app_shell` 生产接线构造 `AgentContext` 并注入 8 组端口、打通生产 `registerAllAgents`；3 Flutter UI→`AgentUiFactory`；8 旧 CLI legacy adapter 进同一 `AgentRegistry`；过渡 facade 清理、arb 补键、全量测试。
   - (d) 后续检查点启动时按 §16.7/§17.8 在当前主干重新确认全量 suite；`SDD-1B2-RULING-01`/`SDD-1B3-DEFERRAL-01`/`SDD-1B4-SCOPE-01`/`SDD-1B5-SCOPE-01` 的豁免/范围仅限其具名对象、不得沿用。
6. **1B-5 gate status**：交付物全部通过 + 全量 suite 结果如实记录后，结论为「1B-5 交付完成（capability 生命周期模型落地、`McpServerSpec.hashCode` 契约违反已真修）；D2 扩展前置满足，1B-6「能力迁入 + 端口同步」入口满足，开始时须重新确认全量 suite」。

```bash
cd /home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a && \
  git add docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md && \
  git commit -m "docs: record 1B-5 cache-lifetime model and hashCode fix; re-scope port TDD to capability migration" -- \
          docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md
```

- [ ] **Step 5: 自查工作树**

```bash
cd /home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a && git status --short
```
Expected: 空（工作树干净，无残留 `pubspec.lock` / `build/` / 测试注入）。

---

## Self-Review

**1. Spec coverage**（对照 §19.5(a0) / §19.3#5 / §19.3#7 / §19.4）：
- §19.5(a0)(i) capability 生命周期/缓存模型 → Task 1（registry 物化 + 实例稳定 + cache 命中测试）。
- §19.5(a0)(ii) `McpServerSpec.hashCode` 真修 → Task 2（order-insensitive map hash + 契约测试 + Set/Map 审计）。
- §19.5(a) 端口 TDD 口径修订 → Task 3 §20 的 `SDD-1B5-SCOPE-01`。
- §19.5(d) 全量 suite 重确认、不沿用前序豁免 → Task 3 Step 3。
- §19.3#5 deferred 缺陷的修复义务 → Task 2 真修（不再是 deferred）。
- §19.3#7 dead cache WATCH → Task 1 修好并由测试证明命中。

**2. Placeholder scan**：无 `TBD`/`TODO`/`implement later`/`fill in`/`Similar to Task`/`写明`/`二选一` 作为留白；每个代码步骤含完整逐字代码、命令含预期输出；§20 每处「写入具体结果」是执行者填真实 SHA/退出码/计数，与 1B-2/1B-3/1B-4 同措辞，非占位符。

**3. Type consistency**：
- `AgentRegistry` 新增私有字段 `Map<AgentId, List<AgentCapability>> _capabilities`；`register` 物化 `definition.capabilities.toList(growable: false)`；`capability<T extends AgentCapability>(AgentId)` 返回 `T?`（签名不变）。`tryGet`/`all`/`launchable`/`defaultId` 不变。
- `McpServerSpec._payloadHash` 返回 `Object?`（签名不变）；`Object.hashAllUnordered(Iterable<Object?>)` → `int`，外层 `Object.hash(...)` 收尾不变。
- 测试用到的 `_CountingDefinition implements AgentDefinition`（补 `id`/`capabilities`/`metadata`/`ui`）、`_FakeCapability`、`_FakeUiFactory`（既有）、app `_Stub`（加 `int readStringCount`）、`RosterActivityCapability` / `AgentPorts` / `AgentContext` / `registerAllAgents`（既有签名）。
- 计数链：common 20→（Task2 +2）22；api 20→（Task1 +1）21；claude 5 不变；bundle 9 不变；app agent_registration 5→（Task1 +1）6、cli_capability 1 不变、app_agent_file_system 2 不变 → 与 Task 3 Step 1 / §20 计数一致。
- 生成物不变：`AgentRegistry.register` 签名未变（`void register(AgentDefinition)`），`register_all.g.dart` 仍 `registry.register(a0.ClaudeAgentDefinition(context));`，无生成物漂移。

---

## Execution Handoff

Plan saved to `docs/superpowers/plans/2026-11-11-cli-agent-packages-1b-5.md`. Two execution options:

1. **Subagent-Driven (recommended)** — fresh subagent per task + two-stage review（1A/1B-1/1B-2/1B-3/1B-4 都用的方式）
2. **Inline Execution** — 本会话批量执行

Which approach?
