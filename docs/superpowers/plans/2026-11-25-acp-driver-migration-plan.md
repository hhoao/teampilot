# ACP Driver Migration Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 建立纯 Dart `teampilot_agent_acp` 包的首个可运行垂直薄片：把 ACP handshake/session/prompt/cancel/permission 映射到 `ProtocolDriver` 与统一 `SeatInteraction`，并用内存 agent 证明 `CompositeSeatConnector + AcpProtocolDriver + SeatRuntime` 可完成 start → prompt → permission → respond → completion；本计划不替换 app 生产 ACP 流量。

**Architecture:** 本计划只新增 driver 包与契约/运行时扩展，不切换 app 生产流量、不删除旧 `AcpSessionRuntime`。Driver 仅接收 `ByteChannel` + `ProtocolSessionContext`，通过 `AcpByteChannelTransport` 将 contracts 字节通道适配为 `acpd.Transport`，用 `ClientRole` 注册 `session/request_permission` 回调，把 ACP `toolCallId` 映射为 `SeatInteraction.id`，并发出 `SeatSignal`。`runtime` 只存储/清除 `SeatSnapshot.pendingInteraction`。

**Tech Stack:** Dart 3.8.1、`package:acpd` / `package:acpd_test`、`package:test`、`equatable`、`teampilot-agent-contracts`、`teampilot-agent-runtime`。

## Global Constraints

- 执行根：`/home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a`。
- 新包路径固定为 `client/packages/teampilot-agent-acp`，包名 `teampilot_agent_acp`。
- 本计划不修改 `client/lib/services/acp/**`，不把 app 流量切到新 driver，不删除 `AcpSessionRuntime`；app 侧改动为零。
- 本计划只覆盖 ACP 生命周期与 permission 薄片；SSH/proxy transport、argv candidate probing、rich content/usage/model/commands/history、Cursor ask/plan extension、transcript persistence 均不在本计划范围。
- `teampilot_agent_acp/lib/**` 必须纯 Dart：禁止 import Flutter、`dart:io`、dartssh2、PTY、`package:teampilot/`、`package:teampilot_agents_bundle/`、`package:teampilot_agent_runtime/`。
- `pubspec.yaml` 的 `dependencies:` 只允许 `acpd`、`equatable`、`meta`、`teampilot_agent_contracts`；`acpd_test` 与 `teampilot_agent_runtime` 只能出现在 `dev_dependencies:`。
- `AcpProtocolDriver.attach` 只接收 `ByteChannel` + `ProtocolSessionContext`；不接收、不读取 AgentId、WorkTargetRef、SSH profile、Flutter 对象或 ChatTab。
- 不保留任何兼容 facade、alias、fallback：不静默把 resume 失败降级为 `session/new`，不新增旧类型别名。
- `SeatSnapshot.pendingInteraction` 是本计划唯一的向后兼容形状：可选命名参数、默认 `null`；其它签名不得软化。
- Permission 的 interaction id 必须是 ACP `toolCall.toolCallId`；`fullAccess` 可自动选第一个 `allow_once`，`ask` 必须等待 `SeatInteractionResponse`。
- `ByteChannel ↔ acpd.Transport` 的 NDJSON 帧必须使用流式 UTF-8 解码 + `LineSplitter`，禁止对可能切断多字节字符的 chunk 直接 `utf8.decode`；解码器使用 `const Utf8Decoder(allowMalformed: true)`，畸形字节替换为替代字符而非抛出导致连接中断（已提交 `e8908c5dd`）。
- 测试只用 `acpd_test` 的 `MockAgent` / `MemoryTransportPair` 或本计划定义的 `PairByteChannel` 内存桥；禁止真实进程、socket、SSH。
- 禁止直接运行 `flutter test`；包测试统一 `cd client && dart run tool/run_tests.dart --package packages/... <file>`。
- 每个 Task 只运行所改包的定向测试与 `dart analyze`；app analyze 与全量 suite 仅在 Task 8 各运行一次。
- 测试必须以 runner 摘要 `All tests passed!` 为准，不只信任退出码。
- 不使用 `print`；诊断走 `AgentRuntimeLogger` 或 typed signal/exception，不记录 token/credential/secret。
- 每个 Task 独立提交；提交信息按本文给出的原文使用，不合并、不漏提交。

---

## File Structure

```text
client/packages/teampilot-agent-acp/                       (new, pure Dart)
  pubspec.yaml
  analysis_options.yaml
  lib/
    teampilot_agent_acp.dart
    src/
      acp_protocol_config.dart
      acp_byte_channel_transport.dart
      acp_seat_channel.dart
      acp_protocol_driver.dart
  test/
    package_smoke_test.dart
    acp_purity_test.dart
    support/
      pair_byte_channel.dart
    acp_byte_channel_transport_test.dart
    acp_protocol_driver_handshake_test.dart
    acp_protocol_driver_turn_test.dart
    acp_protocol_driver_permission_test.dart
    acp_seat_composition_test.dart

client/packages/teampilot-agent-contracts/
  lib/
    teampilot_agent_contracts.dart                         (modify: export seat_interaction)
    src/
      seat_interaction.dart                                (new: value types only)
      seat_signal.dart                                     (modify: in-library interaction signals)
  test/
    seat_interaction_test.dart                             (new)

client/packages/teampilot-agent-runtime/
  lib/
    src/
      seat_snapshot.dart                                   (modify: pendingInteraction)
      seat_runtime.dart                                    (modify: store/clear pending interaction)
  test/
    seat_pending_interaction_test.dart                     (new)

.github/workflows/client-verify.yml                        (modify: analyze + test entries)
docs/superpowers/plans/2026-11-25-acp-driver-migration-plan.md  (this document)
```

职责：

- `acp_protocol_config.dart`：protocol-only 配置值对象，含 handshake/session 参数，不含 agent 身份或工作目标。
- `acp_byte_channel_transport.dart`：`ByteChannel → acpd.Transport` 的 UTF-8 NDJSON 适配。
- `acp_seat_channel.dart`：`SeatChannel` 实现；拥有信号缓冲、prompt/turn、permission gate、exit/close 信号。
- `acp_protocol_driver.dart`：`ProtocolDriver` 实现；initialize/authenticate/session new|load|resume 与错误边界。
- `seat_interaction.dart`：契约层统一 interaction 值模型（`SeatInteraction` / `SeatInteractionOption` / 两个枚举）。两个 interaction signal 因 `SeatSignal` 为 `sealed` 必须定义在同一 library，故落在 `seat_signal.dart`（见 Task 2 Step 3 对齐说明）。
- `seat_runtime.dart` / `seat_snapshot.dart`：只负责 pending interaction 的存储与清除。
- `PairByteChannel`：把 `acpd_test` 的 `Transport` 侧桥接为 contracts `ByteChannel`，不引入进程/SSH。

---

### Task 1: 创建 `teampilot_agent_acp` 包、配置与 CI 入口

**Files:**
- Create: `client/packages/teampilot-agent-acp/pubspec.yaml`
- Create: `client/packages/teampilot-agent-acp/analysis_options.yaml`
- Create: `client/packages/teampilot-agent-acp/lib/teampilot_agent_acp.dart`
- Create: `client/packages/teampilot-agent-acp/lib/src/acp_protocol_config.dart`
- Create: `client/packages/teampilot-agent-acp/test/package_smoke_test.dart`
- Create: `client/packages/teampilot-agent-acp/test/acp_purity_test.dart`
- Modify: `.github/workflows/client-verify.yml:141-164`

**Interfaces:**
- Consumes: 无（首个包级任务）。
- Produces:
  - package `teampilot_agent_acp`，barrel 导出 `AcpProtocolConfig`、`AcpByteChannelTransport`、`AcpSeatChannel`、`AcpProtocolDriver`（后三者由后续 Task 创建，本 Task 只写 config 的 export）。
  - `final class AcpProtocolConfig extends Equatable`，字段 `clientName`、`clientVersion`、`protocolVersion`、`sessionCwd`、`additionalDirectories`、`mcpServers`、`sessionMeta`、`authenticateMethodId`、`requestTimeout`、`promptTimeout`（默认 `null`）。
  - CI 的 `Agent ACP driver analyze` 步骤与 `Agent package tests` 中的 `teampilot-agent-acp` 行。

- [ ] **Step 1: 写失败测试**

`client/packages/teampilot-agent-acp/test/package_smoke_test.dart`：

```dart
import 'package:teampilot_agent_acp/teampilot_agent_acp.dart';
import 'package:test/test.dart';

void main() {
  test('package exports protocol-only ACP config', () {
    const config = AcpProtocolConfig(
      clientName: 'teampilot-test',
      clientVersion: '0.0.0',
      sessionCwd: '/work',
      authenticateMethodId: 'login',
    );

    expect(config.clientName, 'teampilot-test');
    expect(config.clientVersion, '0.0.0');
    expect(config.protocolVersion, 1);
    expect(config.sessionCwd, '/work');
    expect(config.additionalDirectories, isEmpty);
    expect(config.mcpServers, isEmpty);
    expect(config.sessionMeta, isEmpty);
    expect(config.authenticateMethodId, 'login');
    expect(config.requestTimeout, const Duration(seconds: 30));
    expect(config.promptTimeout, isNull);
  });

  test('prompt timeout is opt-in and independent of request timeout', () {
    const defaultConfig = AcpProtocolConfig();
    const configured = AcpProtocolConfig(
      requestTimeout: Duration(seconds: 45),
      promptTimeout: Duration(seconds: 5),
    );

    expect(defaultConfig.promptTimeout, isNull);
    expect(configured.promptTimeout, const Duration(seconds: 5));
    expect(configured.requestTimeout, const Duration(seconds: 45));
    expect(configured, isNot(defaultConfig));
  });
}
```

- [ ] **Step 2: 运行测试确认失败**

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-acp test/package_smoke_test.dart
```

Expected: FAIL，提示 `package:teampilot_agent_acp/...dart` 不存在或 `AcpProtocolConfig` 未定义。

- [ ] **Step 3: 创建 pubspec**

`client/packages/teampilot-agent-acp/pubspec.yaml`：

```yaml
name: teampilot_agent_acp
description: Pure-Dart ACP protocol driver for TeamPilot agent seats.
version: 0.1.0
publish_to: none

environment:
  sdk: ^3.8.1

dependencies:
  acpd:
    path: ../acpd/packages/acpd
  equatable: ^2.0.5
  meta: ^1.16.0
  teampilot_agent_contracts:
    path: ../teampilot-agent-contracts

dev_dependencies:
  acpd_test:
    path: ../acpd/packages/acpd_test
  lints: ^5.0.0
  teampilot_agent_runtime:
    path: ../teampilot-agent-runtime
  test: ^1.25.0

dependency_overrides:
  acpd:
    path: ../acpd/packages/acpd
```

- [ ] **Step 4: 创建 analysis options**

`client/packages/teampilot-agent-acp/analysis_options.yaml`：

```yaml
include: package:lints/recommended.yaml

analyzer:
  errors:
    invalid_annotation_target: ignore
```

- [ ] **Step 5: 实现配置值对象**

`client/packages/teampilot-agent-acp/lib/src/acp_protocol_config.dart`：

```dart
import 'package:acpd/acpd.dart' as acpd;
import 'package:equatable/equatable.dart';

/// Protocol-only ACP configuration consumed by `AcpProtocolDriver`.
///
/// [sessionCwd] is the directory sent as `session/new.cwd` (and to
/// `session/load` / `session/resume`); it is a protocol parameter, not a
/// work-target or SSH fact. No agent id, transport, or UI data lives here.
final class AcpProtocolConfig extends Equatable {
  const AcpProtocolConfig({
    this.clientName = 'teampilot',
    this.clientVersion = '0.1.0',
    this.protocolVersion = 1,
    this.sessionCwd = '.',
    this.additionalDirectories = const [],
    this.mcpServers = const [],
    this.sessionMeta = const {},
    this.authenticateMethodId,
    this.requestTimeout = const Duration(seconds: 30),
    this.promptTimeout,
  });

  final String clientName;
  final String clientVersion;
  final int protocolVersion;
  final String sessionCwd;
  final List<String> additionalDirectories;
  final List<acpd.McpServer> mcpServers;
  final Map<String, Object?> sessionMeta;
  final String? authenticateMethodId;

  /// Deadline for handshake and session requests only.
  final Duration requestTimeout;

  /// Deadline for `session/prompt` only. Null means no prompt deadline; a
  /// long-running turn must not inherit the short handshake timeout.
  final Duration? promptTimeout;

  @override
  List<Object?> get props => [
    clientName,
    clientVersion,
    protocolVersion,
    sessionCwd,
    additionalDirectories,
    mcpServers,
    sessionMeta,
    authenticateMethodId,
    requestTimeout,
    promptTimeout,
  ];
}
```

- [ ] **Step 6: 创建 barrel**

`client/packages/teampilot-agent-acp/lib/teampilot_agent_acp.dart`：

```dart
export 'src/acp_protocol_config.dart';
```

- [ ] **Step 7: 写纯度门禁**

`client/packages/teampilot-agent-acp/test/acp_purity_test.dart`：

```dart
import 'dart:io';

import 'package:test/test.dart';

void main() {
  final lib = Directory('lib');

  test('ACP driver library depends only on contracts and acpd', () {
    final files = lib
        .listSync(recursive: true, followLinks: false)
        .whereType<File>()
        .where((file) => file.path.endsWith('.dart'))
        .toList();

    expect(files, isNotEmpty);
    for (final file in files) {
      final source = file.readAsStringSync();
      expect(
        RegExp(
          r"""(?:import|export)\s+['"](?:package:flutter/|dart:io|package:dartssh2/|package:flutter_pty|package:teampilot/|package:teampilot_agents_bundle/|package:teampilot_agent_runtime/)""",
        ).hasMatch(source),
        isFalse,
        reason: '${file.path} crosses the pure-Dart ACP driver boundary',
      );
    }
  });

  test('pubspec keeps runtime and host adapters out of dependencies', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final production = pubspec.split('dev_dependencies:').first;

    expect(production, isNot(contains('sdk: flutter')));
    expect(production, isNot(contains('dartssh2')));
    expect(production, isNot(contains('flutter_pty')));
    expect(production, isNot(contains('teampilot_agents_bundle')));
    expect(production, isNot(contains('teampilot_agent_runtime')));
    expect(pubspec, contains('acpd_test:'));
  });
}
```

- [ ] **Step 8: 加入 CI**

在 `.github/workflows/client-verify.yml` 的 `Agent contracts analyze` 步骤之后新增：

```yaml
      - name: Agent ACP driver analyze
        working-directory: client/packages/teampilot-agent-acp
        run: |
          dart pub get
          dart analyze
```

在 `Agent package tests` 中 `packages/teampilot-agent-contracts` 行之后新增：

```yaml
          dart run tool/run_tests.dart --package packages/teampilot-agent-acp
```

- [ ] **Step 9: 格式化、分析、测试**

```bash
cd client/packages/teampilot-agent-acp && dart format lib test
cd client/packages/teampilot-agent-acp && dart analyze
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-acp
```

Expected: analyze 0 issue；测试摘要包含 `All tests passed!`（4 个测试：smoke 2 + purity 2）。

- [ ] **Step 10: 提交**

```bash
git add client/packages/teampilot-agent-acp .github/workflows/client-verify.yml
git commit -m "feat(agent-acp): scaffold pure Dart ACP driver package"
```

Expected: 工作树中上述文件已提交；无其它文件改动。

---

### Task 2: 契约层统一 interaction 模型

**Files:**
- Create: `client/packages/teampilot-agent-contracts/lib/src/seat_interaction.dart`
- Create: `client/packages/teampilot-agent-contracts/test/seat_interaction_test.dart`
- Modify: `client/packages/teampilot-agent-contracts/lib/teampilot_agent_contracts.dart`

**Interfaces:**
- Consumes: contracts `SeatSignal`、`equatable`。
- Produces:
  - `enum SeatInteractionKind { permission, question, plan, authChallenge }`
  - `enum SeatInteractionOptionKind { allowOnce, allowAlways, rejectOnce, rejectAlways, submit }`
  - `final class SeatInteractionOption extends Equatable`（`id`、`label`、`kind`）
  - `final class SeatInteraction extends Equatable`（`id`、`kind`、`title`、`options`、`payload`）
  - `final class InteractionRequestedSignal implements SeatSignal`（`interaction`）
  - `final class InteractionResolvedSignal implements SeatSignal`（`interactionId`）
  - `SeatInteractionResponse.payload` 约定：`{'optionId': String}` 表示选择；`{'cancelled': true}` 或缺少 `optionId` 表示取消。

- [ ] **Step 1: 写失败测试**

`client/packages/teampilot-agent-contracts/test/seat_interaction_test.dart`：

```dart
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:test/test.dart';

void main() {
  test('seat interaction is an immutable value object', () {
    const interaction = SeatInteraction(
      id: 'call-1',
      kind: SeatInteractionKind.permission,
      title: 'write file',
      options: [
        SeatInteractionOption(
          id: 'allow-once',
          label: 'Allow once',
          kind: SeatInteractionOptionKind.allowOnce,
        ),
      ],
    );

    expect(interaction.id, 'call-1');
    expect(interaction.kind, SeatInteractionKind.permission);
    expect(interaction.title, 'write file');
    expect(interaction.options.single.id, 'allow-once');
    expect(interaction.options.single.kind, SeatInteractionOptionKind.allowOnce);
    expect(interaction.payload, isEmpty);
    expect(
      interaction,
      const SeatInteraction(
        id: 'call-1',
        kind: SeatInteractionKind.permission,
        title: 'write file',
        options: [
          SeatInteractionOption(
            id: 'allow-once',
            label: 'Allow once',
            kind: SeatInteractionOptionKind.allowOnce,
          ),
        ],
      ),
    );
  });

  test('interaction signals are typed seat signals', () {
    const interaction = SeatInteraction(
      id: 'call-2',
      kind: SeatInteractionKind.question,
      title: 'Which branch?',
      options: [],
    );
    const requested = InteractionRequestedSignal(interaction);
    const resolved = InteractionResolvedSignal(interactionId: 'call-2');

    expect(requested, isA<SeatSignal>());
    expect(resolved, isA<SeatSignal>());
    expect(requested.interaction, same(interaction));
    expect(resolved.interactionId, 'call-2');
  });
}
```

- [ ] **Step 2: 运行测试确认失败**

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-contracts test/seat_interaction_test.dart
```

Expected: FAIL，`SeatInteraction` / `InteractionRequestedSignal` 未定义。

- [ ] **Step 3: 实现 interaction 模型**

`client/packages/teampilot-agent-contracts/lib/src/seat_interaction.dart`：

```dart
import 'package:equatable/equatable.dart';

/// Kind of a protocol-originated interaction that requires a seat response.
enum SeatInteractionKind { permission, question, plan, authChallenge }

/// How a presented option resolves an interaction.
enum SeatInteractionOptionKind {
  allowOnce,
  allowAlways,
  rejectOnce,
  rejectAlways,
  submit,
}

/// One selectable option of a [SeatInteraction].
final class SeatInteractionOption extends Equatable {
  const SeatInteractionOption({
    required this.id,
    required this.label,
    required this.kind,
  });

  final String id;
  final String label;
  final SeatInteractionOptionKind kind;

  @override
  List<Object?> get props => [id, label, kind];
}

/// A protocol-neutral interaction request decoded by a protocol driver.
///
/// Drivers set [id] to the native correlation id (ACP uses `toolCallId`).
/// [payload] is the protocol-specific detail carried alongside [options];
/// only wire-boundary decoders create it.
final class SeatInteraction extends Equatable {
  const SeatInteraction({
    required this.id,
    required this.kind,
    required this.title,
    required this.options,
    this.payload = const {},
  });

  final String id;
  final SeatInteractionKind kind;
  final String title;
  final List<SeatInteractionOption> options;
  final Map<String, Object?> payload;

  @override
  List<Object?> get props => [id, kind, title, options, payload];
}
```

> 对齐说明（已提交 `1f0d42aac`）：`SeatSignal` 是 `sealed class`，Dart 3 要求实现者位于同一 library。因此
> `InteractionRequestedSignal` / `InteractionResolvedSignal` 不能放在 `seat_interaction.dart`，必须追加在
> `seat_signal.dart` 末尾；`seat_signal.dart` 顶部新增 `import 'seat_interaction.dart';`：
>
> ```dart
> import 'seat_interaction.dart';
>
> // ...既有 SeatSignal 与各 signal 定义...
>
> final class InteractionRequestedSignal implements SeatSignal {
>   const InteractionRequestedSignal(this.interaction);
>
>   final SeatInteraction interaction;
> }
>
> final class InteractionResolvedSignal implements SeatSignal {
>   const InteractionResolvedSignal({required this.interactionId});
>
>   final String interactionId;
> }
> ```

- [ ] **Step 4: 更新 barrel**

`client/packages/teampilot-agent-contracts/lib/teampilot_agent_contracts.dart` 末尾追加：

```dart
export 'src/seat_interaction.dart';
```

- [ ] **Step 5: 格式化、分析、测试**

```bash
cd client/packages/teampilot-agent-contracts && dart format lib test
cd client/packages/teampilot-agent-contracts && dart analyze
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-contracts
```

Expected: analyze 0 issue；摘要 `All tests passed!`（既有 10 个 + 本任务 2 个 = 12 个）。

- [ ] **Step 6: 提交**

```bash
git add client/packages/teampilot-agent-contracts
git commit -m "feat(agent-contracts): add unified seat interaction model"
```

---

### Task 3: 运行时存储与清除 pending interaction

**Files:**
- Modify: `client/packages/teampilot-agent-runtime/lib/src/seat_snapshot.dart`
- Modify: `client/packages/teampilot-agent-runtime/lib/src/seat_runtime.dart`
- Create: `client/packages/teampilot-agent-runtime/test/seat_pending_interaction_test.dart`

**Interfaces:**
- Consumes: contracts `SeatInteraction`、`InteractionRequestedSignal`、`InteractionResolvedSignal`、`SeatSignal`。
- Produces: `SeatSnapshot.pendingInteraction`（`SeatInteraction?`，可选命名参数，默认 `null`）；`SeatRuntime` 在收到 requested/resolved/terminal-turn/closed/connection-lost 信号及 close/dispose/auth recovery 时维护该字段。

- [ ] **Step 1: 写失败测试**

`client/packages/teampilot-agent-runtime/test/seat_pending_interaction_test.dart`：

```dart
import 'dart:async';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';
import 'package:test/test.dart';

void main() {
  test('requested interaction is stored and resolved signal clears it', () async {
    final connector = _Connector();
    final seat = _runtime(connector);
    final start = seat.start();
    await Future<void>.delayed(Duration.zero);
    connector.channel.emit(const SeatReadySignal());
    await start;
    await Future<void>.delayed(Duration.zero);

    expect(seat.snapshot.pendingInteraction, isNull);
    connector.channel.emit(const InteractionRequestedSignal(_interaction));
    await Future<void>.delayed(Duration.zero);
    expect(seat.snapshot.pendingInteraction, _interaction);

    connector.channel.emit(
      const InteractionResolvedSignal(interactionId: 'call-1'),
    );
    await Future<void>.delayed(Duration.zero);
    expect(seat.snapshot.pendingInteraction, isNull);
  });

  test('close clears a pending interaction', () async {
    final connector = _Connector();
    final seat = _runtime(connector);
    final start = seat.start();
    await Future<void>.delayed(Duration.zero);
    connector.channel.emit(const SeatReadySignal());
    await start;

    connector.channel.emit(const InteractionRequestedSignal(_interaction));
    await Future<void>.delayed(Duration.zero);
    expect(seat.snapshot.pendingInteraction, _interaction);

    await seat.close();
    expect(seat.snapshot.pendingInteraction, isNull);
  });

  test('connection lost clears a pending interaction', () async {
    final connector = _Connector();
    final seat = _runtime(connector);
    final start = seat.start();
    await Future<void>.delayed(Duration.zero);
    connector.channel.emit(const SeatReadySignal());
    await start;

    connector.channel.emit(const InteractionRequestedSignal(_interaction));
    await Future<void>.delayed(Duration.zero);
    connector.channel.emit(const ConnectionLostSignal(message: 'down'));
    await Future<void>.delayed(Duration.zero);
    expect(seat.snapshot.pendingInteraction, isNull);

    await seat.close();
  });

  test('terminal turn signals clear a pending interaction defensively', () async {
    final terminals = <SeatSignal>[
      const TurnCompletedSignal(deliveryId: 'd1'),
      const TurnCancelledSignal(deliveryId: 'd1'),
      const TurnFailedSignal(deliveryId: 'd1', message: 'boom'),
    ];

    for (final terminal in terminals) {
      final connector = _Connector();
      final seat = _runtime(connector);
      final start = seat.start();
      await Future<void>.delayed(Duration.zero);
      connector.channel.emit(const SeatReadySignal());
      await start;

      final receipt = seat.submitPrompt(
        const PromptRequest(
          seat: SeatRef(sessionId: 's', memberId: 'm'),
          text: 'go',
          idempotencyKey: 'd1',
        ),
      );
      await Future<void>.delayed(Duration.zero);
      connector.channel.emit(const TurnStartedSignal(deliveryId: 'd1'));
      connector.channel.emit(const InteractionRequestedSignal(_interaction));
      await Future<void>.delayed(Duration.zero);
      expect(seat.snapshot.pendingInteraction, _interaction);

      connector.channel.emit(terminal);
      await Future<void>.delayed(Duration.zero);

      expect(
        seat.snapshot.pendingInteraction,
        isNull,
        reason: '${terminal.runtimeType} must clear a stale interaction',
      );
      await receipt;
      await seat.close();
    }
  });
}

const _interaction = SeatInteraction(
  id: 'call-1',
  kind: SeatInteractionKind.permission,
  title: 'write file',
  options: [
    SeatInteractionOption(
      id: 'allow-once',
      label: 'Allow once',
      kind: SeatInteractionOptionKind.allowOnce,
    ),
  ],
);

final _binding = SeatBinding(
  agentId: const AgentId('fake'),
  environment: const EnvironmentRevision(planeId: 'home', revision: 1),
  workTarget: const WorkTargetRef(id: 'local'),
  protocol: AgentProtocol.acp,
  transport: ExecutionTransport.localPipe,
  launchPlanDigest: 'digest',
  securityPolicy: LaunchSecurityPolicy.ask,
);

SeatRuntime _runtime(_Connector connector) => SeatRuntime(
  binding: _binding,
  seat: const SeatRef(sessionId: 's', memberId: 'm'),
  connector: connector,
  recovery: _Recovery(),
  logger: _Logger(),
  idGenerator: () => 'd1',
);

final class _Connector implements SeatConnector {
  final channel = _Channel();

  @override
  Future<SeatChannel> connect(SeatBinding binding) async => channel;
}

final class _Channel implements SeatChannel {
  final controller = StreamController<SeatSignal>.broadcast(sync: true);

  @override
  Stream<SeatSignal> get signals => controller.stream;

  void emit(SeatSignal signal) => controller.add(signal);

  @override
  Future<SeatSubmissionResult> submit(SeatSubmission submission) async =>
      const SeatSubmissionResult(status: SeatSubmissionStatus.submitted);

  @override
  Future<void> cancel(SeatCancelRequest request) async {}

  @override
  Future<void> respond(SeatInteractionResponse response) async {}

  @override
  Future<void> close() async {}
}

final class _Recovery implements SeatRecoveryHandler {
  @override
  Future<SeatRecoveryOutcome> recover({
    required SeatBinding binding,
    required String seatKey,
    required String reason,
  }) async =>
      SeatRecoveryOutcome.recovered;
}

final class _Logger implements AgentRuntimeLogger {
  @override
  void error(String message, {Object? error, StackTrace? stackTrace}) {}

  @override
  void warning(String message, {Object? error, StackTrace? stackTrace}) {}
}
```

- [ ] **Step 2: 运行测试确认失败**

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-runtime test/seat_pending_interaction_test.dart
```

Expected: FAIL，`SeatInteraction` / `InteractionRequestedSignal` 未定义（Task 2 已提交后可解析类型，但 `SeatSnapshot.pendingInteraction` 仍不存在，断言失败）。

- [ ] **Step 3: 扩展 `SeatSnapshot`**

`client/packages/teampilot-agent-runtime/lib/src/seat_snapshot.dart` 的构造函数、字段与 `props` 精确替换为：

```dart
final class SeatSnapshot extends Equatable {
  const SeatSnapshot({
    required this.seat,
    required this.binding,
    required this.lifecycle,
    required this.connection,
    required this.turn,
    required this.activeDelivery,
    required this.generation,
    this.error,
    this.pendingInteraction,
  });

  final SeatRef seat;
  final SeatBinding binding;
  final SeatLifecycleState lifecycle;
  final ConnectionState connection;
  final TurnState turn;
  final PromptReceipt? activeDelivery;
  final int generation;
  final String? error;
  final SeatInteraction? pendingInteraction;

  @override
  List<Object?> get props => [
    seat,
    binding,
    lifecycle,
    connection,
    turn,
    activeDelivery,
    generation,
    error,
    pendingInteraction,
  ];
}
```

- [ ] **Step 4: 扩展 `SeatRuntime`**

在 `client/packages/teampilot-agent-runtime/lib/src/seat_runtime.dart` 中做以下完整替换：

1. 字段区，在 `String? _error;` 之后新增：

```dart
  SeatInteraction? _pendingInteraction;
```

2. `get snapshot` 的构造调用改为：

```dart
  SeatSnapshot get snapshot => SeatSnapshot(
    seat: _seat,
    binding: _binding,
    lifecycle: _lifecycle,
    connection: _connection,
    turn: _turn,
    activeDelivery: _activeDelivery,
    generation: _generation,
    error: _error,
    pendingInteraction: _pendingInteraction,
  );
```

3. `_onSignal` 的 `switch` 中，在 `case AuthRequiredSignal():` 之前插入：

```dart
      case InteractionRequestedSignal():
        _pendingInteraction = signal.interaction;
        changed = true;
      case InteractionResolvedSignal():
        if (_pendingInteraction?.id == signal.interactionId) {
          _pendingInteraction = null;
          changed = true;
        }
```

4. `ConnectionLostSignal` 分支改为：

```dart
      case ConnectionLostSignal():
        _pendingInteraction = null;
        if (_connection == ConnectionState.up ||
            _connection == ConnectionState.degraded ||
            _connection == ConnectionState.reconnecting) {
          _connection = reduceConnection(_connection, ConnectionDown());
          _error = signal.message;
          changed = true;
          unawaited(reconnect());
        }
```

5. `SeatClosedSignal` 分支改为：

```dart
      case SeatClosedSignal():
        _pendingInteraction = null;
        if (!_isTerminalLifecycle) {
          _lifecycle = reduceSeatLifecycle(_lifecycle, SeatEnded());
          if (_connection != ConnectionState.closed) {
            _connection = reduceConnection(_connection, ConnectionClosed());
          }
          _failActiveDeliveries();
          changed = true;
        }
```

6. `close()` 中 `_failActiveDeliveries();` 之前新增一行：

```dart
    _pendingInteraction = null;
```

7. `_finalizeDispose()` 中 `_failActiveDeliveries();` 之前新增一行：

```dart
    _pendingInteraction = null;
```

8. `_recoverAuth(String reason)` 中 `final generation = _generation;` 之后新增：

```dart
    _pendingInteraction = null;
```

9. `TurnCompletedSignal` / `TurnCancelledSignal` / `TurnFailedSignal` 三个终态分支在完成 delivery/turn 归约后调用 `_clearPendingInteraction()`，并将返回值并入 `changed`；`TurnCancelledSignal` 从 `running`、`waitingInput`、`cancelling` 均可归约。

10. 在 `_isTurnCancellable()` 之后新增防御性辅助方法：

```dart
  /// Terminal turn signals are a defensive backstop: drivers are expected to
  /// emit InteractionResolvedSignal, but a stale pending interaction must
  /// never survive the turn that owned it.
  bool _clearPendingInteraction() {
    if (_pendingInteraction == null) return false;
    _pendingInteraction = null;
    return true;
  }
```

- [ ] **Step 5: 格式化、分析、测试**

```bash
cd client/packages/teampilot-agent-runtime && dart format lib test
cd client/packages/teampilot-agent-runtime && dart analyze
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-runtime
```

Expected: analyze 0 issue；摘要 `All tests passed!`（既有 45 个 + 本任务 4 个 = 49 个）。

- [ ] **Step 6: 提交**

```bash
git add client/packages/teampilot-agent-runtime
git commit -m "feat(agent-runtime): track pending seat interactions"
```

---

### Task 4: `AcpByteChannelTransport` UTF-8 NDJSON 适配

**Files:**
- Create: `client/packages/teampilot-agent-acp/lib/src/acp_byte_channel_transport.dart`
- Create: `client/packages/teampilot-agent-acp/test/acp_byte_channel_transport_test.dart`
- Modify: `client/packages/teampilot-agent-acp/lib/teampilot_agent_acp.dart`

**Interfaces:**
- Consumes: contracts `ByteChannel`、`InMemoryByteChannel`；acpd `Transport`、`TransportFrame`、`decodeFrame`。
- Produces: `final class AcpByteChannelTransport implements Transport`，构造 `AcpByteChannelTransport(ByteChannel channel)`；`send` 写 `utf8.encode(frame.toLine())`，`incoming` 为 `const Utf8Decoder(allowMalformed: true)` + `LineSplitter` + `decodeFrame` 的广播流，`close` 幂等且委托 `ByteChannel.close()`。

- [ ] **Step 1: 写失败测试**

`client/packages/teampilot-agent-acp/test/acp_byte_channel_transport_test.dart`：

```dart
import 'dart:convert';
import 'dart:typed_data';

import 'package:acpd/acpd.dart' as acpd;
import 'package:teampilot_agent_acp/teampilot_agent_acp.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:test/test.dart';

void main() {
  test('send writes exactly one UTF-8 NDJSON frame', () {
    final channel = InMemoryByteChannel();
    final transport = AcpByteChannelTransport(channel);

    transport.send(
      acpd.TransportFrame.single(
        acpd.RpcNotification(method: 'ping', params: {'text': '你好'}),
      ),
    );

    expect(channel.written, hasLength(1));
    final line = utf8.decode(channel.written.single);
    expect(line, endsWith('\n'));
    final frame = acpd.decodeFrame(line);
    expect(frame, isA<acpd.SingleTransportFrame>());
    final message = (frame as acpd.SingleTransportFrame).message;
    expect(message, isA<acpd.RpcNotification>());
    expect((message as acpd.RpcNotification).params, {'text': '你好'});
  });

  test('incoming reassembles a frame split inside a UTF-8 code point', () async {
    final channel = InMemoryByteChannel();
    final transport = AcpByteChannelTransport(channel);
    final bytes = utf8.encode(
      acpd.TransportFrame.single(
        acpd.RpcNotification(method: 'ping', params: {'text': '你好'}),
      ).toLine(),
    );
    // Byte 52 is inside the 3-byte encoding of '你' (bytes 51..53).
    const split = 52;
    final incoming = transport.incoming.first;

    channel.emitStdout(Uint8List.sublistView(bytes, 0, split));
    channel.emitStdout(Uint8List.sublistView(bytes, split));

    final frame = await incoming;
    final message = (frame as acpd.SingleTransportFrame).message
        as acpd.RpcNotification;
    expect((message.params! as Map)['text'], '你好');
  });

  test('close is idempotent and later sends throw', () async {
    final channel = InMemoryByteChannel();
    final transport = AcpByteChannelTransport(channel);

    await transport.close();
    await transport.close();

    expect(
      () => transport.send(
        acpd.TransportFrame.single(acpd.RpcNotification(method: 'x')),
      ),
      throwsStateError,
    );
  });
}
```

- [ ] **Step 2: 运行测试确认失败**

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-acp test/acp_byte_channel_transport_test.dart
```

Expected: FAIL，`AcpByteChannelTransport` 未定义。

- [ ] **Step 3: 实现 transport**

`client/packages/teampilot-agent-acp/lib/src/acp_byte_channel_transport.dart`：

```dart
import 'dart:async';
import 'dart:convert';

import 'package:acpd/acpd.dart' as acpd;
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

/// Adapts a contracts [ByteChannel] to an [acpd.Transport].
///
/// The decoder is streaming: a UTF-8 code point may be split across two
/// [ByteChannel.input] chunks, so decoding must happen on the transformed
/// byte stream rather than per chunk. Malformed bytes are replaced rather
/// than rejected, so bad input becomes a malformed frame instead of a fatal
/// stream error that would drop the ACP connection.
final class AcpByteChannelTransport implements acpd.Transport {
  AcpByteChannelTransport(this._channel);

  final ByteChannel _channel;
  bool _closed = false;

  late final Stream<acpd.TransportFrame> _incoming = _channel.input
      .cast<List<int>>()
      .transform(const Utf8Decoder(allowMalformed: true))
      .transform(const LineSplitter())
      .where((line) => line.trim().isNotEmpty)
      .map((line) => acpd.decodeFrame(line))
      .asBroadcastStream();

  @override
  Stream<acpd.TransportFrame> get incoming => _incoming;

  @override
  void send(acpd.TransportFrame frame) {
    if (_closed) {
      throw StateError('ACP byte transport is closed');
    }
    _channel.write(utf8.encode(frame.toLine()));
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _channel.close();
  }
}
```

> 对齐说明（已提交 `e8908c5dd`）：交付实现使用 `const Utf8Decoder(allowMalformed: true)` 而非裸 `utf8.decoder`。
> 畸形 UTF-8 字节被替换为 U+FFFD 并继续解析，避免单个坏帧触发流错误、进而误发 `ConnectionLostSignal`
> 并让 `SeatRuntime` 进入重连；对应测试额外覆盖 malformed 帧不致命。

- [ ] **Step 4: 更新 barrel**

`client/packages/teampilot-agent-acp/lib/teampilot_agent_acp.dart` 改为：

```dart
export 'src/acp_byte_channel_transport.dart';
export 'src/acp_protocol_config.dart';
```

- [ ] **Step 5: 格式化、分析、测试**

```bash
cd client/packages/teampilot-agent-acp && dart format lib test
cd client/packages/teampilot-agent-acp && dart analyze
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-acp test/acp_byte_channel_transport_test.dart
```

Expected: analyze 0 issue；摘要 `All tests passed!`（3 个测试）。

- [ ] **Step 6: 提交**

```bash
git add client/packages/teampilot-agent-acp
git commit -m "feat(agent-acp): adapt byte channel to acpd transport"
```

---

### Task 5: driver handshake、session open 与连接信号

**Files:**
- Create: `client/packages/teampilot-agent-acp/test/support/pair_byte_channel.dart`
- Create: `client/packages/teampilot-agent-acp/lib/src/acp_seat_channel.dart`
- Create: `client/packages/teampilot-agent-acp/lib/src/acp_protocol_driver.dart`
- Create: `client/packages/teampilot-agent-acp/test/acp_protocol_driver_handshake_test.dart`
- Modify: `client/packages/teampilot-agent-acp/lib/teampilot_agent_acp.dart`

**Interfaces:**
- Consumes: Task 1 `AcpProtocolConfig`；Task 4 `AcpByteChannelTransport`；contracts `ProtocolDriver`、`ProtocolSessionContext`、`SeatChannel`、`SeatSignal`、`NativeSessionHandle`；acpd `ClientRole`、`ClientConnection`、`ClientContext`、`InitializeRequest/Response`、`AuthenticateRequest`、`NewSessionRequest`、`LoadSessionRequest`、`ResumeSessionRequest`、`RpcError`、`ErrorCode`。
- Produces:
  - `final class AcpSeatChannel implements SeatChannel`（不导出 barrel，仅包内使用），公开成员 `attachConnection(acpd.ClientConnection)`、`markReady(String)`、`emit(SeatSignal)`、`handleSessionUpdate(acpd.SessionUpdateNotification)`、`handlePermission(acpd.RequestPermissionRequest)`。
  - `final class AcpProtocolException implements Exception`。
  - `final class AcpProtocolDriver implements ProtocolDriver`，构造 `const AcpProtocolDriver(AcpProtocolConfig config)`。

- [ ] **Step 1: 写内存桥测试辅助**

`client/packages/teampilot-agent-acp/test/support/pair_byte_channel.dart`：

```dart
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:acpd/acpd.dart' as acpd;
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

/// Bridges one side of an `acpd_test` in-memory transport pair into a
/// contracts [ByteChannel]. No process, socket, or SSH is involved.
final class PairByteChannel implements ByteChannel {
  PairByteChannel(this._peer) {
    _sub = _peer.incoming.listen(
      (frame) {
        if (!_input.isClosed) _input.add(utf8.encode(frame.toLine()));
      },
      onDone: () {
        if (!_input.isClosed) _input.close();
        if (!_stderr.isClosed) _stderr.close();
        finish(0);
      },
    );
  }

  final acpd.Transport _peer;
  late final StreamSubscription<acpd.TransportFrame> _sub;
  final _input = StreamController<Uint8List>.broadcast();
  final _stderr = StreamController<Uint8List>.broadcast();
  final _exit = Completer<int>();
  bool _closed = false;

  @override
  Stream<Uint8List> get input => _input.stream;

  @override
  Stream<Uint8List> get stderr => _stderr.stream;

  @override
  Future<int> get exitCode => _exit.future;

  @override
  void write(Uint8List data) {
    if (_closed) return;
    _peer.send(acpd.decodeFrame(utf8.decode(data)));
  }

  /// Completes the exit future independently of transport EOF so tests can
  /// drive exit and close signals in isolation.
  void finish(int code) {
    if (!_exit.isCompleted) _exit.complete(code);
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _sub.cancel();
    if (!_input.isClosed) await _input.close();
    if (!_stderr.isClosed) await _stderr.close();
    finish(0);
  }
}
```

- [ ] **Step 2: 写失败测试**

`client/packages/teampilot-agent-acp/test/acp_protocol_driver_handshake_test.dart`：

```dart
import 'dart:async';

import 'package:acpd/acpd.dart' as acpd;
import 'package:acpd_test/acpd_test.dart';
import 'package:teampilot_agent_acp/teampilot_agent_acp.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:test/test.dart';

import 'support/pair_byte_channel.dart';

void main() {
  test('attach negotiates initialize authenticate and session/new then signals ready',
      () async {
    final agent = MockAgent();
    final authCalls = <String>[];
    agent.connection.onRequest('initialize', (params) async => {
      'protocolVersion': 1,
      'authMethods': [
        {'id': 'login', 'name': 'Login'},
      ],
    });
    agent.connection.onRequest('authenticate', (params) async {
      authCalls.add(params['methodId'] as String);
      return <String, Object?>{};
    });
    agent.connection.onRequest('session/new', (params) async {
      expect(params['cwd'], '/work');
      return {'sessionId': 'acp-1'};
    });

    final channel = PairByteChannel(agent.clientTransport);
    final seat = await AcpProtocolDriver(
      const AcpProtocolConfig(
        sessionCwd: '/work',
        authenticateMethodId: 'login',
      ),
    ).attach(channel, _context());

    expect(authCalls, ['login']);
    expect(
      await seat.signals.first,
      const SeatReadySignal(nativeSessionId: 'acp-1'),
    );

    await seat.close();
    await agent.close();
  });

  test('native session handle resumes when load is not advertised', () async {
    final agent = MockAgent();
    final resumed = <Object?>[];
    agent.connection.onRequest('initialize', (params) async => {
      'protocolVersion': 1,
      'agentCapabilities': {
        'loadSession': false,
        'sessionCapabilities': {'resume': {}},
      },
    });
    agent.connection.onRequest('session/resume', (params) async {
      resumed.add(params['sessionId']);
      return <String, Object?>{};
    });

    final channel = PairByteChannel(agent.clientTransport);
    final seat = await AcpProtocolDriver(
      const AcpProtocolConfig(sessionCwd: '/work'),
    ).attach(channel, _context(nativeSession: const NativeSessionHandle('native-9')));

    expect(resumed, ['native-9']);
    expect(
      await seat.signals.first,
      const SeatReadySignal(nativeSessionId: 'native-9'),
    );

    await seat.close();
    await agent.close();
  });

  test('native session handle with no load or resume support is rejected',
      () async {
    final agent = MockAgent();
    agent.connection.onRequest(
      'initialize',
      (params) async => {'protocolVersion': 1},
    );

    final channel = PairByteChannel(agent.clientTransport);
    await expectLater(
      AcpProtocolDriver(const AcpProtocolConfig()).attach(
        channel,
        _context(nativeSession: const NativeSessionHandle('native-x')),
      ),
      throwsA(isA<AcpProtocolException>()),
    );

    await agent.close();
  });

  test('auth required during attach returns a channel with a buffered signal',
      () async {
    final agent = MockAgent();
    agent.connection.onRequest('initialize', (params) async {
      throw acpd.RpcError.fromCode(acpd.ErrorCode.authRequired);
    });

    final channel = PairByteChannel(agent.clientTransport);
    final seat = await AcpProtocolDriver(
      const AcpProtocolConfig(sessionCwd: '/work'),
    ).attach(channel, _context());

    expect(
      await seat.signals.first,
      isA<AuthRequiredSignal>(),
    );

    await seat.close();
    await agent.close();
  });

  test('exit and transport EOF emit closed and connection-lost signals',
      () async {
    final agent = MockAgent();
    agent.connection.onRequest(
      'initialize',
      (params) async => {'protocolVersion': 1},
    );
    agent.connection.onRequest('session/new', (params) async => {
      'sessionId': 'acp-1',
    });

    final channel = PairByteChannel(agent.clientTransport);
    final seat = await AcpProtocolDriver(
      const AcpProtocolConfig(sessionCwd: '/work'),
    ).attach(channel, _context());
    final signals = <SeatSignal>[];
    final sub = seat.signals.listen(signals.add);
    await Future<void>.delayed(Duration.zero);
    expect(
      signals,
      contains(const SeatReadySignal(nativeSessionId: 'acp-1')),
    );

    channel.finish(3);
    await Future<void>.delayed(Duration.zero);
    expect(signals, contains(isA<SeatClosedSignal>()));

    await agent.connection.close();
    await Future<void>.delayed(Duration.zero);
    expect(signals, contains(isA<ConnectionLostSignal>()));

    await sub.cancel();
    await seat.close();
    await agent.close();
  });
}

ProtocolSessionContext _context({NativeSessionHandle? nativeSession}) =>
    ProtocolSessionContext(
      protocol: AgentProtocol.acp,
      launchPlanDigest: 'digest',
      securityPolicy: LaunchSecurityPolicy.fullAccess,
      nativeSession: nativeSession,
    );
```

- [ ] **Step 3: 运行测试确认失败**

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-acp test/acp_protocol_driver_handshake_test.dart
```

Expected: FAIL，`AcpProtocolDriver` / `AcpProtocolException` 未定义。

- [ ] **Step 4: 实现 `AcpSeatChannel`**

`client/packages/teampilot-agent-acp/lib/src/acp_seat_channel.dart`：

```dart
import 'dart:async';

import 'package:acpd/acpd.dart' as acpd;
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

import 'acp_protocol_config.dart';

/// Seat-facing side of one ACP session. Not exported from the package barrel.
final class AcpSeatChannel implements SeatChannel {
  AcpSeatChannel(this._byteChannel, this._config, this._context) {
    _controller = StreamController<SeatSignal>.broadcast(
      onListen: () {
        _hasListener = true;
        final pending = List<SeatSignal>.of(_pendingSignals);
        _pendingSignals.clear();
        for (final signal in pending) {
          if (!_controller.isClosed) _controller.add(signal);
        }
      },
    );
  }

  final ByteChannel _byteChannel;
  final AcpProtocolConfig _config;
  final ProtocolSessionContext _context;

  late final StreamController<SeatSignal> _controller;
  late final acpd.ClientConnection _connection;
  String _sessionId = '';
  bool _closed = false;
  bool _hasListener = false;
  final _pendingSignals = <SeatSignal>[];

  final _pendingInteractions = <String, Completer<SeatInteractionResponse>>{};
  final _promptHandles = <String, acpd.RequestHandle<acpd.PromptResponse>>{};
  final _acknowledgedDeliveries = <String>{};
  String? _activeDeliveryId;

  void attachConnection(acpd.ClientConnection connection) {
    _connection = connection;
    unawaited(connection.closed.then((_) {
      if (!_closed) {
        emit(const ConnectionLostSignal(message: 'ACP connection closed'));
      }
    }, onError: (Object _) {}));
    unawaited(_byteChannel.exitCode.then((_) {
      if (!_closed) emit(const SeatClosedSignal());
    }, onError: (Object _) {}));
  }

  void markReady(String sessionId) {
    _sessionId = sessionId;
    emit(SeatReadySignal(nativeSessionId: sessionId));
  }

  /// Consumes `session/update` only as lifecycle acceptance: the first real
  /// update for the active session/delivery acknowledges the prompt and
  /// starts the turn. Rich update payloads are deliberately out of scope.
  void handleSessionUpdate(acpd.SessionUpdateNotification notification) {
    if (_closed || notification.sessionId != _sessionId) return;
    final deliveryId = _activeDeliveryId;
    if (deliveryId == null) return;
    final handle = _promptHandles[deliveryId];
    if (handle != null) _ensureTurnStarted(deliveryId, handle);
  }

  void emit(SeatSignal signal) {
    if (_controller.isClosed) return;
    if (_hasListener) {
      _controller.add(signal);
    } else {
      _pendingSignals.add(signal);
    }
  }

  @override
  Stream<SeatSignal> get signals => _controller.stream;

  @override
  Future<SeatSubmissionResult> submit(SeatSubmission submission) async {
    if (_sessionId.isEmpty) {
      return const SeatSubmissionResult(
        status: SeatSubmissionStatus.failed,
        message: 'ACP session is not open',
      );
    }
    final handle = _connection.client.promptCancellable(
      acpd.PromptRequest.text(_sessionId, submission.text),
      timeout: _config.promptTimeout,
    );
    _promptHandles[submission.deliveryId] = handle;
    _activeDeliveryId = submission.deliveryId;
    // Acknowledgment and turn start are driven by the first real
    // session/update for this delivery (or by terminal completion below).
    // submit only reports that the request was handed to the transport.
    unawaited(_finishTurn(submission.deliveryId, handle));
    return SeatSubmissionResult(
      status: SeatSubmissionStatus.submitted,
      nativeRequestId: handle.id.toString(),
    );
  }

  void _ensureTurnStarted(
    String deliveryId,
    acpd.RequestHandle<acpd.PromptResponse> handle,
  ) {
    if (_acknowledgedDeliveries.contains(deliveryId)) return;
    _acknowledgedDeliveries.add(deliveryId);
    emit(
      PromptAcknowledgedSignal(
        deliveryId: deliveryId,
        nativeRequestId: handle.id.toString(),
      ),
    );
    emit(TurnStartedSignal(deliveryId: deliveryId));
  }

  Future<void> _finishTurn(
    String deliveryId,
    acpd.RequestHandle<acpd.PromptResponse> handle,
  ) async {
    late final SeatSignal terminal;
    AuthRequiredSignal? authRequired;
    try {
      final response = await handle.future;
      terminal = response.stopReason == acpd.StopReason.cancelled
          ? TurnCancelledSignal(deliveryId: deliveryId)
          : TurnCompletedSignal(deliveryId: deliveryId);
    } on acpd.RpcError catch (error) {
      if (error.code == acpd.ErrorCode.authRequired.code) {
        authRequired = AuthRequiredSignal(message: error.message);
        terminal = TurnFailedSignal(
          deliveryId: deliveryId,
          message: error.message,
        );
      } else if (error.code == acpd.ErrorCode.requestCancelled.code) {
        terminal = TurnCancelledSignal(deliveryId: deliveryId);
      } else {
        terminal = TurnFailedSignal(
          deliveryId: deliveryId,
          message: error.message,
        );
      }
    } on Object catch (error) {
      terminal = TurnFailedSignal(
        deliveryId: deliveryId,
        message: error.toString(),
      );
    }

    // No session/update arrived: acknowledge and start immediately before
    // the terminal signal so the runtime never sees a completion it did not
    // start.
    _ensureTurnStarted(deliveryId, handle);
    if (authRequired != null) emit(authRequired);
    emit(terminal);
    // A permission may still be held when the turn ends; never leave the seat
    // UI or the ACP agent blocked on it.
    _cancelPendingInteractions();
    _promptHandles.remove(deliveryId);
    _acknowledgedDeliveries.remove(deliveryId);
    if (_activeDeliveryId == deliveryId) _activeDeliveryId = null;
  }

  @override
  Future<void> cancel(SeatCancelRequest request) async {
    // Resolve held permissions first so both the UI and the agent unblock
    // even when the agent ignores session/cancel.
    _cancelPendingInteractions();
    _promptHandles.remove(request.deliveryId)?.cancel();
    if (_sessionId.isNotEmpty) _connection.client.cancel(_sessionId);
  }

  @override
  Future<void> respond(SeatInteractionResponse response) async {
    _resolveInteraction(response.interactionId, response);
  }

  void _resolveInteraction(
    String interactionId,
    SeatInteractionResponse response,
  ) {
    final completer = _pendingInteractions.remove(interactionId);
    if (completer == null || completer.isCompleted) return;
    completer.complete(response);
    emit(InteractionResolvedSignal(interactionId: interactionId));
  }

  /// Completes every held permission as cancelled and publishes the matching
  /// resolved signals. This is shared by cancel, terminal turn signals and
  /// close so no path can strand a pending interaction.
  void _cancelPendingInteractions() {
    for (final interactionId in List<String>.of(_pendingInteractions.keys)) {
      _resolveInteraction(
        interactionId,
        SeatInteractionResponse(
          interactionId: interactionId,
          payload: const <String, Object?>{'cancelled': true},
        ),
      );
    }
  }

  Future<acpd.RequestPermissionResponse> handlePermission(
    acpd.RequestPermissionRequest request,
  ) async {
    final toolCallId = request.toolCall.toolCallId;
    if (_context.securityPolicy == LaunchSecurityPolicy.fullAccess) {
      final optionId = _firstOption(
        request.options,
        acpd.PermissionOptionKind.allowOnce,
      );
      if (optionId == null) {
        return const acpd.RequestPermissionResponse(
          outcome: acpd.PermissionCancelled(),
        );
      }
      return acpd.RequestPermissionResponse(
        outcome: acpd.PermissionSelected(optionId: optionId),
      );
    }

    final completer = Completer<SeatInteractionResponse>();
    _pendingInteractions[toolCallId] = completer;
    emit(
      InteractionRequestedSignal(
        SeatInteraction(
          id: toolCallId,
          kind: SeatInteractionKind.permission,
          title: request.toolCall.title ?? toolCallId,
          options: [
            for (final option in request.options)
              SeatInteractionOption(
                id: option.optionId,
                label: option.name,
                kind: switch (option.kind) {
                  acpd.PermissionOptionKind.allowOnce =>
                    SeatInteractionOptionKind.allowOnce,
                  acpd.PermissionOptionKind.allowAlways =>
                    SeatInteractionOptionKind.allowAlways,
                  acpd.PermissionOptionKind.rejectOnce =>
                    SeatInteractionOptionKind.rejectOnce,
                  acpd.PermissionOptionKind.rejectAlways =>
                    SeatInteractionOptionKind.rejectAlways,
                },
              ),
          ],
          payload: {'sessionId': request.sessionId},
        ),
      ),
    );
    try {
      final reply = await completer.future;
      final optionId = reply.payload['optionId'];
      if (optionId is String && optionId.isNotEmpty) {
        return acpd.RequestPermissionResponse(
          outcome: acpd.PermissionSelected(optionId: optionId),
        );
      }
      return const acpd.RequestPermissionResponse(
        outcome: acpd.PermissionCancelled(),
      );
    } on Object {
      return const acpd.RequestPermissionResponse(
        outcome: acpd.PermissionCancelled(),
      );
    } finally {
      _pendingInteractions.remove(toolCallId);
    }
  }

  static String? _firstOption(
    List<acpd.PermissionOption> options,
    acpd.PermissionOptionKind kind,
  ) {
    for (final option in options) {
      if (option.kind == kind) return option.optionId;
    }
    return null;
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _cancelPendingInteractions();
    for (final handle in _promptHandles.values) {
      handle.cancel();
    }
    _promptHandles.clear();
    _acknowledgedDeliveries.clear();
    _activeDeliveryId = null;
    await _connection.close();
    await _controller.close();
  }
}
```

- [ ] **Step 5: 实现 `AcpProtocolDriver`**

`client/packages/teampilot-agent-acp/lib/src/acp_protocol_driver.dart`：

```dart
import 'package:acpd/acpd.dart' as acpd;
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

import 'acp_byte_channel_transport.dart';
import 'acp_protocol_config.dart';
import 'acp_seat_channel.dart';

final class AcpProtocolException implements Exception {
  const AcpProtocolException(this.message);

  final String message;

  @override
  String toString() => 'AcpProtocolException: $message';
}

/// ACP implementation of the contracts [ProtocolDriver].
///
/// It sees only a [ByteChannel] and a [ProtocolSessionContext]; it never
/// reads an agent id, work target, SSH profile, Flutter object, or ChatTab.
final class AcpProtocolDriver implements ProtocolDriver {
  const AcpProtocolDriver(this._config);

  final AcpProtocolConfig _config;

  @override
  Future<SeatChannel> attach(
    ByteChannel channel,
    ProtocolSessionContext context,
  ) async {
    if (context.protocol != AgentProtocol.acp) {
      throw ArgumentError.value(
        context.protocol,
        'context.protocol',
        'expected AgentProtocol.acp',
      );
    }

    final transport = AcpByteChannelTransport(channel);
    final seat = AcpSeatChannel(channel, _config, context);
    final role = acpd.ClientRole()
      ..onRequestPermission((_, request, __) => seat.handlePermission(request))
      ..onSessionUpdate(
        (_, notification) => seat.handleSessionUpdate(notification),
      );
    final connection = role.connect(transport);
    seat.attachConnection(connection);

    try {
      final init = await connection.client.initialize(
        acpd.InitializeRequest(
          protocolVersion: acpd.ProtocolVersion.fromJson(
            _config.protocolVersion,
          ),
          clientCapabilities: const acpd.ClientCapabilities(),
          clientInfo: acpd.Implementation(
            name: _config.clientName,
            version: _config.clientVersion,
          ),
        ),
        timeout: _config.requestTimeout,
      );
      final methodId = _config.authenticateMethodId;
      if (methodId != null && init.authMethods.any((m) => m.id == methodId)) {
        await connection.client.authenticate(
          acpd.AuthenticateRequest(methodId: methodId),
          timeout: _config.requestTimeout,
        );
      }
      final sessionId = await _openSession(connection.client, init, context);
      seat.markReady(sessionId);
      return seat;
    } on acpd.RpcError catch (error, stackTrace) {
      if (_isAuthRequired(error)) {
        seat.emit(
          const AuthRequiredSignal(message: 'ACP authentication required'),
        );
        return seat;
      }
      await seat.close();
      Error.throwWithStackTrace(error, stackTrace);
    } on Object catch (error, stackTrace) {
      await seat.close();
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  Future<String> _openSession(
    acpd.ClientContext client,
    acpd.InitializeResponse init,
    ProtocolSessionContext context,
  ) async {
    final handle = context.nativeSession;
    if (handle == null) {
      final response = await client.newSession(
        acpd.NewSessionRequest(
          cwd: _config.sessionCwd,
          additionalDirectories: _config.additionalDirectories,
          mcpServers: _config.mcpServers,
          meta: _config.sessionMeta,
        ),
        timeout: _config.requestTimeout,
      );
      return response.sessionId;
    }

    final capabilities = init.agentCapabilities;
    if (capabilities?.loadSession ?? false) {
      await client.loadSession(
        acpd.LoadSessionRequest(
          sessionId: handle.value,
          cwd: _config.sessionCwd,
          additionalDirectories: _config.additionalDirectories,
          mcpServers: _config.mcpServers,
          meta: _config.sessionMeta,
        ),
        timeout: _config.requestTimeout,
      );
      return handle.value;
    }
    if (capabilities?.sessionCapabilities?.resume != null) {
      await client.resumeSession(
        acpd.ResumeSessionRequest(
          sessionId: handle.value,
          cwd: _config.sessionCwd,
          additionalDirectories: _config.additionalDirectories,
          mcpServers: _config.mcpServers,
          meta: _config.sessionMeta,
        ),
        timeout: _config.requestTimeout,
      );
      return handle.value;
    }
    throw const AcpProtocolException(
      'agent supports neither session/load nor session/resume',
    );
  }

  static bool _isAuthRequired(Object error) =>
      error is acpd.RpcError &&
      error.code == acpd.ErrorCode.authRequired.code;
}
```

- [ ] **Step 6: 更新 barrel**

`client/packages/teampilot-agent-acp/lib/teampilot_agent_acp.dart` 改为：

```dart
export 'src/acp_byte_channel_transport.dart';
export 'src/acp_protocol_config.dart';
export 'src/acp_protocol_driver.dart';
```

- [ ] **Step 7: 格式化、分析、测试**

```bash
cd client/packages/teampilot-agent-acp && dart format lib test
cd client/packages/teampilot-agent-acp && dart analyze
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-acp test/acp_protocol_driver_handshake_test.dart
```

Expected: analyze 0 issue；摘要 `All tests passed!`（5 个测试）。

- [ ] **Step 8: 提交**

```bash
git add client/packages/teampilot-agent-acp
git commit -m "feat(agent-acp): implement ACP protocol driver handshake"
```

---

### Task 6: driver prompt、cancel、turn 与 auth-required 信号

**Files:**
- Create: `client/packages/teampilot-agent-acp/test/acp_protocol_driver_turn_test.dart`

**Interfaces:**
- Consumes: Task 5 `AcpProtocolDriver`、`AcpProtocolConfig`、`PairByteChannel`；contracts `SeatSubmission`、`SeatCancelRequest`、`SeatSignal`、`PromptAcknowledgedSignal`、`TurnStartedSignal`、`TurnCompletedSignal`、`TurnCancelledSignal`、`TurnFailedSignal`、`AuthRequiredSignal`；acpd `RpcError`、`ErrorCode`、`PromptRequest`、`PromptResponse`、`StopReason`。
- Produces: 无新增公开 API；本任务验证 Task 5 已实现的 `submit` / `cancel` / `_finishTurn` 行为。

- [ ] **Step 1: 写失败测试**

`client/packages/teampilot-agent-acp/test/acp_protocol_driver_turn_test.dart`：

```dart
import 'dart:async';

import 'package:acpd/acpd.dart' as acpd;
import 'package:acpd_test/acpd_test.dart';
import 'package:teampilot_agent_acp/teampilot_agent_acp.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:test/test.dart';

import 'support/pair_byte_channel.dart';

void main() {
  test('submit returns before the agent accepts the prompt', () async {
    final agent = MockAgent();
    final releaseUpdate = Completer<void>();
    final responseGate = Completer<acpd.PromptResponse>();
    final promptReceived = Completer<void>();
    final prompts = <List<acpd.ContentBlock>>[];
    final context = acpd.AgentContext(agent.connection);
    _registerHandshake(agent);
    agent.connection.onRequest('session/prompt', (params) async {
      prompts.add(
        acpd.PromptRequest.fromJson(
          Map<String, Object?>.from(params as Map),
        ).prompt,
      );
      if (!promptReceived.isCompleted) promptReceived.complete();
      await releaseUpdate.future;
      context.sessionUpdate(
        sessionId: 'acp-1',
        update: acpd.AgentMessageChunk(
          chunk: const acpd.ContentChunk(
            content: acpd.TextContentBlock(text: 'working'),
          ),
        ),
      );
      await responseGate.future;
      return {'stopReason': 'end_turn'};
    });

    final channel = PairByteChannel(agent.clientTransport);
    final seat = await _attach(channel);
    final signals = <SeatSignal>[];
    final sub = seat.signals.listen(signals.add);
    addTearDown(() async {
      await sub.cancel();
      await seat.close();
      await agent.close();
    });
    final acknowledged = _next<PromptAcknowledgedSignal>(seat);
    final started = _next<TurnStartedSignal>(seat);
    final completed = _next<TurnCompletedSignal>(seat);

    final submitted = seat.submit(
      const SeatSubmission(deliveryId: 'd1', text: 'hello'),
    );
    final result = await submitted.timeout(_testTimeout);
    await promptReceived.future.timeout(_testTimeout);

    expect(result.status, SeatSubmissionStatus.submitted);
    expect(result.nativeRequestId, isNotNull);
    expect(prompts.single.single, isA<acpd.TextContentBlock>());
    expect((prompts.single.single as acpd.TextContentBlock).text, 'hello');
    expect(signals.whereType<PromptAcknowledgedSignal>(), isEmpty);
    expect(signals.whereType<TurnStartedSignal>(), isEmpty);

    releaseUpdate.complete();
    expect((await acknowledged.timeout(_testTimeout)).deliveryId, 'd1');
    expect((await started.timeout(_testTimeout)).deliveryId, 'd1');
    expect(signals.whereType<TurnCompletedSignal>(), isEmpty);

    // A second update must not duplicate the lifecycle signals.
    context.sessionUpdate(
      sessionId: 'acp-1',
      update: acpd.AgentMessageChunk(
        chunk: const acpd.ContentChunk(
          content: acpd.TextContentBlock(text: 'more'),
        ),
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(signals.whereType<PromptAcknowledgedSignal>(), hasLength(1));
    expect(signals.whereType<TurnStartedSignal>(), hasLength(1));

    responseGate.complete(
      const acpd.PromptResponse(stopReason: acpd.StopReason.endTurn),
    );
    expect((await completed.timeout(_testTimeout)).deliveryId, 'd1');
  });

  test(
    'a session update for another session does not start the turn',
    () async {
      final agent = MockAgent();
      final responseGate = Completer<acpd.PromptResponse>();
      final updateSent = Completer<void>();
      final context = acpd.AgentContext(agent.connection);
      _registerHandshake(agent);
      agent.connection.onRequest('session/prompt', (params) async {
        context.sessionUpdate(
          sessionId: 'other-session',
          update: acpd.AgentMessageChunk(
            chunk: const acpd.ContentChunk(
              content: acpd.TextContentBlock(text: 'other'),
            ),
          ),
        );
        if (!updateSent.isCompleted) updateSent.complete();
        await responseGate.future;
        return {'stopReason': 'end_turn'};
      });

      final channel = PairByteChannel(agent.clientTransport);
      final seat = await _attach(channel);
      final signals = <SeatSignal>[];
      final sub = seat.signals.listen(signals.add);
      addTearDown(() async {
        await sub.cancel();
        await seat.close();
        await agent.close();
      });
      final acknowledged = _next<PromptAcknowledgedSignal>(seat);
      final started = _next<TurnStartedSignal>(seat);
      final completed = _next<TurnCompletedSignal>(seat);

      await seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'hello'));
      await updateSent.future.timeout(_testTimeout);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(signals.whereType<PromptAcknowledgedSignal>(), isEmpty);
      expect(signals.whereType<TurnStartedSignal>(), isEmpty);

      responseGate.complete(
        const acpd.PromptResponse(stopReason: acpd.StopReason.endTurn),
      );
      await completed.timeout(_testTimeout);
      expect((await acknowledged.timeout(_testTimeout)).deliveryId, 'd1');
      expect((await started.timeout(_testTimeout)).deliveryId, 'd1');
    },
  );

  test(
    'turn with no session update starts immediately before completion',
    () async {
      final agent = MockAgent();
      _registerHandshake(agent);
      agent.connection.onRequest('session/prompt', (params) async {
        return {'stopReason': 'end_turn'};
      });

      final channel = PairByteChannel(agent.clientTransport);
      final seat = await _attach(channel);
      final signals = <SeatSignal>[];
      final sub = seat.signals.listen(signals.add);
      addTearDown(() async {
        await sub.cancel();
        await seat.close();
        await agent.close();
      });

      final result = await seat.submit(
        const SeatSubmission(deliveryId: 'd1', text: 'hello'),
      );
      await _next<TurnCompletedSignal>(seat).timeout(_testTimeout);

      expect(result.status, SeatSubmissionStatus.submitted);
      expect(signals.whereType<PromptAcknowledgedSignal>(), hasLength(1));
      expect(signals.whereType<TurnStartedSignal>(), hasLength(1));
      expect(signals.whereType<TurnCompletedSignal>(), hasLength(1));
      expect(
        signals.indexWhere((signal) => signal is PromptAcknowledgedSignal),
        lessThan(signals.indexWhere((signal) => signal is TurnStartedSignal)),
      );
      expect(
        signals.indexWhere((signal) => signal is TurnStartedSignal),
        lessThan(signals.indexWhere((signal) => signal is TurnCompletedSignal)),
      );
    },
  );

  test('cancel before any update starts then cancels the turn', () async {
    final agent = MockAgent();
    final responseGate = Completer<acpd.PromptResponse>();
    final promptReceived = Completer<void>();
    final cancels = <Object?>[];
    _registerHandshake(agent);
    agent.connection.onRequest('session/prompt', (params) async {
      if (!promptReceived.isCompleted) promptReceived.complete();
      await responseGate.future;
      return {'stopReason': 'end_turn'};
    });
    agent.connection.onNotification('session/cancel', (params) async {
      cancels.add(params);
    });

    final channel = PairByteChannel(agent.clientTransport);
    final seat = await _attach(channel);
    final signals = <SeatSignal>[];
    final sub = seat.signals.listen(signals.add);
    addTearDown(() async {
      await sub.cancel();
      await seat.close();
      await agent.close();
    });
    final acknowledged = _next<PromptAcknowledgedSignal>(seat);
    final started = _next<TurnStartedSignal>(seat);
    final cancelled = _next<TurnCancelledSignal>(seat);

    await seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'long'));
    await promptReceived.future.timeout(_testTimeout);
    await seat.cancel(const SeatCancelRequest(deliveryId: 'd1'));

    await acknowledged.timeout(_testTimeout);
    await started.timeout(_testTimeout);
    expect((await cancelled.timeout(_testTimeout)).deliveryId, 'd1');
    expect(cancels, hasLength(1));
    expect(
      signals.indexWhere((signal) => signal is PromptAcknowledgedSignal),
      lessThan(signals.indexWhere((signal) => signal is TurnStartedSignal)),
    );
    expect(
      signals.indexWhere((signal) => signal is TurnStartedSignal),
      lessThan(signals.indexWhere((signal) => signal is TurnCancelledSignal)),
    );

    responseGate.complete(
      const acpd.PromptResponse(stopReason: acpd.StopReason.endTurn),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(signals.whereType<TurnCancelledSignal>(), hasLength(1));
    expect(signals.whereType<TurnCompletedSignal>(), isEmpty);
  });

  test('prompt uses promptTimeout instead of the handshake timeout', () async {
    final agent = MockAgent();
    _registerHandshake(agent);
    agent.connection.onRequest(
      'session/prompt',
      (params) => Completer<Object?>().future,
    );

    final channel = PairByteChannel(agent.clientTransport);
    final seat = await _attach(
      channel,
      config: const AcpProtocolConfig(
        sessionCwd: '/work',
        requestTimeout: Duration(seconds: 2),
        promptTimeout: Duration(milliseconds: 20),
      ),
    );
    final signals = <SeatSignal>[];
    final sub = seat.signals.listen(signals.add);
    addTearDown(() async {
      await sub.cancel();
      await seat.close();
      await agent.close();
    });
    final failed = _next<TurnFailedSignal>(seat);

    final result = await seat.submit(
      const SeatSubmission(deliveryId: 'd1', text: 'long'),
    );
    final signal = await failed.timeout(const Duration(seconds: 1));

    expect(result.status, SeatSubmissionStatus.submitted);
    expect(signal.deliveryId, 'd1');
    expect(signal.message, contains('Request "session/prompt" timed out'));
    expect(signals.whereType<PromptAcknowledgedSignal>(), hasLength(1));
    expect(signals.whereType<TurnStartedSignal>(), hasLength(1));
  });

  test(
    'auth-required prompt error emits auth required and failed turn',
    () async {
      final agent = MockAgent();
      _registerHandshake(agent);
      agent.connection.onRequest('session/prompt', (params) async {
        throw acpd.RpcError.fromCode(acpd.ErrorCode.authRequired);
      });

      final channel = PairByteChannel(agent.clientTransport);
      final seat = await _attach(channel);
      final signals = <SeatSignal>[];
      final sub = seat.signals.listen(signals.add);
      addTearDown(() async {
        await sub.cancel();
        await seat.close();
        await agent.close();
      });

      await seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'hi'));
      await _next<TurnFailedSignal>(seat).timeout(_testTimeout);

      expect(signals.whereType<AuthRequiredSignal>(), hasLength(1));
      expect(
        signals.whereType<TurnFailedSignal>().single.message,
        contains('Authentication required'),
      );
      expect(signals.whereType<PromptAcknowledgedSignal>(), hasLength(1));
      expect(signals.whereType<TurnStartedSignal>(), hasLength(1));
    },
  );
}

const _testTimeout = Duration(seconds: 2);

void _registerHandshake(MockAgent agent) {
  agent.connection.onRequest(
    'initialize',
    (params) async => {'protocolVersion': 1},
  );
  agent.connection.onRequest(
    'session/new',
    (params) async => {'sessionId': 'acp-1'},
  );
}

Future<T> _next<T extends SeatSignal>(SeatChannel seat) {
  final future = seat.signals
      .firstWhere((signal) => signal is T)
      .then((signal) => signal as T);
  unawaited(future.then<void>((_) {}, onError: (Object _, StackTrace __) {}));
  return future;
}

Future<SeatChannel> _attach(
  ByteChannel channel, {
  AcpProtocolConfig config = const AcpProtocolConfig(sessionCwd: '/work'),
}) => AcpProtocolDriver(config).attach(
  channel,
  const ProtocolSessionContext(
    protocol: AgentProtocol.acp,
    launchPlanDigest: 'digest',
    securityPolicy: LaunchSecurityPolicy.ask,
  ),
);
```

- [ ] **Step 2: 运行测试确认失败**

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-acp test/acp_protocol_driver_turn_test.dart
```

Expected: 本任务为行为验证；若 Task 5 实现正确则直接为 `All tests passed!`。若失败，仅修复 `acp_seat_channel.dart` / `acp_protocol_driver.dart` 中与本任务断言不符的真实行为，不得改测试期望。

- [ ] **Step 3: 格式化、分析、复测**

```bash
cd client/packages/teampilot-agent-acp && dart format lib test
cd client/packages/teampilot-agent-acp && dart analyze
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-acp test/acp_protocol_driver_turn_test.dart
```

Expected: analyze 0 issue；摘要 `All tests passed!`（6 个测试：submit acceptance、other-session update、no-update terminal fallback、cancel-before-update、prompt timeout、auth-required）。

- [ ] **Step 4: 提交**

```bash
git add client/packages/teampilot-agent-acp
git commit -m "test(agent-acp): cover prompt cancel and auth-required turns"
```

---

### Task 7: permission 请求转为 interaction 并写回 ACP 响应

**Files:**
- Create: `client/packages/teampilot-agent-acp/test/acp_protocol_driver_permission_test.dart`

**Interfaces:**
- Consumes: Task 5 `AcpSeatChannel.handlePermission`；Task 2 `SeatInteraction` / `InteractionRequestedSignal` / `InteractionResolvedSignal`；contracts `SeatInteractionResponse`、`LaunchSecurityPolicy`；acpd `AgentContext`、`RequestPermissionRequest`、`PermissionOption`、`PermissionOptionKind`、`ToolCallUpdate`、`ToolCallStatus`、`RequestPermissionOutcome`、`PermissionSelected`。
- Produces: 无新增公开 API；本任务验证 `toolCallId → interaction.id`、`fullAccess` 自动 `allow_once`、`ask` 等待 `respond` 并回写 `PermissionSelected`。

- [ ] **Step 1: 写失败测试**

`client/packages/teampilot-agent-acp/test/acp_protocol_driver_permission_test.dart`：

```dart
import 'dart:async';

import 'package:acpd/acpd.dart' as acpd;
import 'package:acpd_test/acpd_test.dart';
import 'package:teampilot_agent_acp/teampilot_agent_acp.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:test/test.dart';

import 'support/pair_byte_channel.dart';

void main() {
  test('ask policy holds the ACP permission until respond completes it',
      () async {
    final agent = MockAgent();
    final seen = <acpd.RequestPermissionOutcome>[];
    _registerAgent(agent, seen);

    final channel = PairByteChannel(agent.clientTransport);
    final seat = await _attach(channel, LaunchSecurityPolicy.ask);
    final signals = <SeatSignal>[];
    final sub = seat.signals.listen(signals.add);
    await Future<void>.delayed(Duration.zero);

    await seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'go'));
    await Future<void>.delayed(const Duration(milliseconds: 20));

    final requested = signals
        .whereType<InteractionRequestedSignal>()
        .single
        .interaction;
    expect(requested.id, 'call-1');
    expect(requested.kind, SeatInteractionKind.permission);
    expect(
      requested.options.map((option) => option.kind),
      [
        SeatInteractionOptionKind.allowOnce,
        SeatInteractionOptionKind.rejectOnce,
      ],
    );

    await seat.respond(
      const SeatInteractionResponse(
        interactionId: 'call-1',
        payload: {'optionId': 'allow-once'},
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(seen.single, isA<acpd.PermissionSelected>());
    expect((seen.single as acpd.PermissionSelected).optionId, 'allow-once');
    expect(
      signals.whereType<InteractionResolvedSignal>().single.interactionId,
      'call-1',
    );

    await sub.cancel();
    await seat.close();
    await agent.close();
  });

  test('cancel resolves a pending permission and unblocks the agent', () async {
    final agent = MockAgent();
    final seen = <acpd.RequestPermissionOutcome>[];
    _registerAgent(agent, seen);

    final channel = PairByteChannel(agent.clientTransport);
    final seat = await _attach(channel, LaunchSecurityPolicy.ask);
    final signals = <SeatSignal>[];
    final sub = seat.signals.listen(signals.add);
    await Future<void>.delayed(Duration.zero);

    await seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'go'));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await seat.cancel(const SeatCancelRequest(deliveryId: 'd1'));
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(seen.single, isA<acpd.PermissionCancelled>());
    expect(
      signals.whereType<InteractionResolvedSignal>().single.interactionId,
      'call-1',
    );

    await sub.cancel();
    await seat.close();
    await agent.close();
  });

  test('full access auto-selects allowOnce without an interaction', () async {
    final agent = MockAgent();
    final seen = <acpd.RequestPermissionOutcome>[];
    _registerAgent(agent, seen);

    final channel = PairByteChannel(agent.clientTransport);
    final seat = await _attach(channel, LaunchSecurityPolicy.fullAccess);
    final signals = <SeatSignal>[];
    final sub = seat.signals.listen(signals.add);
    await Future<void>.delayed(Duration.zero);

    await seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'go'));
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(signals.whereType<InteractionRequestedSignal>(), isEmpty);
    expect(seen.single, isA<acpd.PermissionSelected>());
    expect((seen.single as acpd.PermissionSelected).optionId, 'allow-once');

    await sub.cancel();
    await seat.close();
    await agent.close();
  });
}

void _registerAgent(MockAgent agent, List<acpd.RequestPermissionOutcome> seen) {
  agent.connection.onRequest('initialize', (params) async => {
    'protocolVersion': 1,
  });
  agent.connection.onRequest('session/new', (params) async => {
    'sessionId': 'acp-1',
  });
  agent.connection.onRequest('session/prompt', (params) async {
    final context = acpd.AgentContext(agent.connection);
    final outcome = await context.requestPermission(_permissionRequest());
    seen.add(outcome);
    return {'stopReason': 'end_turn'};
  });
}

acpd.RequestPermissionRequest _permissionRequest() =>
    acpd.RequestPermissionRequest(
      sessionId: 'acp-1',
      toolCall: const acpd.ToolCallUpdate(
        toolCallId: 'call-1',
        title: 'write file',
        status: acpd.ToolCallStatus.pending,
      ),
      options: const [
        acpd.PermissionOption(
          optionId: 'allow-once',
          name: 'Allow once',
          kind: acpd.PermissionOptionKind.allowOnce,
        ),
        acpd.PermissionOption(
          optionId: 'reject-once',
          name: 'Reject',
          kind: acpd.PermissionOptionKind.rejectOnce,
        ),
      ],
    );

Future<SeatChannel> _attach(
  ByteChannel channel,
  LaunchSecurityPolicy policy,
) =>
    AcpProtocolDriver(const AcpProtocolConfig(sessionCwd: '/work')).attach(
      channel,
      ProtocolSessionContext(
        protocol: AgentProtocol.acp,
        launchPlanDigest: 'digest',
        securityPolicy: policy,
      ),
    );
```

- [ ] **Step 2: 运行测试确认失败**

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-acp test/acp_protocol_driver_permission_test.dart
```

Expected: 本任务为行为验证；若 Task 5 实现正确则直接为 `All tests passed!`。若失败，仅修复 `acp_seat_channel.dart` 中 permission 映射与回写逻辑，不得改测试期望。

- [ ] **Step 3: 格式化、分析、复测**

```bash
cd client/packages/teampilot-agent-acp && dart format lib test
cd client/packages/teampilot-agent-acp && dart analyze
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-acp test/acp_protocol_driver_permission_test.dart
```

Expected: analyze 0 issue；摘要 `All tests passed!`（3 个测试）。

- [ ] **Step 4: 提交**

```bash
git add client/packages/teampilot-agent-acp
git commit -m "test(agent-acp): cover ACP permission interaction round trip"
```

---

### Task 8: 组合测试、完整门禁与最终验证

**Files:**
- Create: `client/packages/teampilot-agent-acp/test/acp_seat_composition_test.dart`
- Modify: `docs/superpowers/plans/2026-11-25-agent-execution-runtime-program.md`
- Modify: `docs/superpowers/plans/2026-11-25-acp-driver-migration-plan.md`

**Interfaces:**
- Consumes: `CompositeSeatConnector`、`ByteTransport`、`SeatLaunchSpecResolver`、`SeatRuntime`、`SeatSnapshot`、`PromptRequest`、`PromptReceipt`；Task 5/7 driver 与 `PairByteChannel`。
- Produces: 内存组合测试证明 `start → prompt → permission → respond → completion`；analyze 与全量套件的真实验证记录（写在 commit message 之外的执行输出中，不在计划文档留占位符）。

- [ ] **Step 1: 写组合测试**

`client/packages/teampilot-agent-acp/test/acp_seat_composition_test.dart`：

```dart
import 'dart:async';

import 'package:acpd/acpd.dart' as acpd;
import 'package:acpd_test/acpd_test.dart';
import 'package:teampilot_agent_acp/teampilot_agent_acp.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';
import 'package:test/test.dart';

import 'support/pair_byte_channel.dart';

void main() {
  test('seat runtime starts prompts answers permission and completes', () async {
    final agent = MockAgent();
    acpd.PermissionSelected? selected;
    agent.connection.onRequest('initialize', (params) async => {
      'protocolVersion': 1,
    });
    agent.connection.onRequest('session/new', (params) async => {
      'sessionId': 'acp-1',
    });
    agent.connection.onRequest('session/prompt', (params) async {
      final context = acpd.AgentContext(agent.connection);
      final outcome = await context.requestPermission(
        acpd.RequestPermissionRequest(
          sessionId: 'acp-1',
          toolCall: const acpd.ToolCallUpdate(
            toolCallId: 'call-1',
            title: 'write file',
          ),
          options: const [
            acpd.PermissionOption(
              optionId: 'allow-once',
              name: 'Allow once',
              kind: acpd.PermissionOptionKind.allowOnce,
            ),
          ],
        ),
      );
      selected = outcome as acpd.PermissionSelected;
      return {'stopReason': 'end_turn'};
    });

    final channel = PairByteChannel(agent.clientTransport);
    final connector = CompositeSeatConnector(
      transport: _SingleTransport(channel),
      driver: const AcpProtocolDriver(
        AcpProtocolConfig(sessionCwd: '/work'),
      ),
      launchSpecResolver: const _Resolver(),
    );
    final seat = SeatRuntime(
      binding: _binding,
      seat: const SeatRef(sessionId: 's', memberId: 'm'),
      connector: connector,
      recovery: _Recovery(),
      logger: _Logger(),
      idGenerator: () => 'd1',
    );

    final start = seat.start();
    await Future<void>.delayed(Duration.zero);
    await start;
    await Future<void>.delayed(Duration.zero);

    expect(seat.snapshot.lifecycle, SeatLifecycleState.ready);
    expect(
      seat.snapshot.binding.nativeSession,
      const NativeSessionHandle('acp-1'),
    );

    final receiptFuture = seat.submitPrompt(
      const PromptRequest(
        seat: SeatRef(sessionId: 's', memberId: 'm'),
        text: 'do it',
        idempotencyKey: 'd1',
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(seat.snapshot.pendingInteraction?.id, 'call-1');

    await seat.respond(
      const SeatInteractionResponse(
        interactionId: 'call-1',
        payload: {'optionId': 'allow-once'},
      ),
    );
    final receipt = await receiptFuture;

    expect(receipt.state, PromptDeliveryState.completed);
    expect(seat.snapshot.pendingInteraction, isNull);
    expect(selected?.optionId, 'allow-once');

    await seat.close();
    await agent.close();
  });
}

final _binding = SeatBinding(
  agentId: const AgentId('fake'),
  environment: const EnvironmentRevision(planeId: 'home', revision: 1),
  workTarget: const WorkTargetRef(id: 'local'),
  protocol: AgentProtocol.acp,
  transport: ExecutionTransport.localPipe,
  launchPlanDigest: 'digest',
  securityPolicy: LaunchSecurityPolicy.ask,
);

final class _SingleTransport implements ByteTransport {
  _SingleTransport(this.channel);

  final ByteChannel channel;

  @override
  Future<ByteChannel> open(TransportLaunchSpec spec) async => channel;
}

final class _Resolver implements SeatLaunchSpecResolver {
  const _Resolver();

  @override
  TransportLaunchSpec resolve(SeatBinding binding) =>
      const TransportLaunchSpec(
        executable: 'fake',
        arguments: [],
        environment: {},
        workingDirectory: '/work',
      );
}

final class _Recovery implements SeatRecoveryHandler {
  @override
  Future<SeatRecoveryOutcome> recover({
    required SeatBinding binding,
    required String seatKey,
    required String reason,
  }) async =>
      SeatRecoveryOutcome.recovered;
}

final class _Logger implements AgentRuntimeLogger {
  @override
  void error(String message, {Object? error, StackTrace? stackTrace}) {}

  @override
  void warning(String message, {Object? error, StackTrace? stackTrace}) {}
}
```

- [ ] **Step 2: 运行组合测试确认失败/通过**

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-acp test/acp_seat_composition_test.dart
```

Expected: 若前序 Task 全部正确则为 `All tests passed!`（1 个测试）；若失败，只修复产品代码使链路满足 start → prompt → permission → respond → completion，不得弱化断言。

- [ ] **Step 3: 运行三个包的全量包测试与 analyze**

```bash
cd client/packages/teampilot-agent-contracts && dart analyze
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-contracts
cd client/packages/teampilot-agent-runtime && dart analyze
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-runtime
cd client/packages/teampilot-agent-acp && dart format lib test
cd client/packages/teampilot-agent-acp && dart analyze
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-acp
```

Expected: 三个包 analyze 均为 `No issues found!`；三个摘要均为 `All tests passed!`。实施者记录 runner 输出的真实测试数，不使用预估值。

- [ ] **Step 4: 运行 app analyze 与唯一一次全量 suite**

```bash
cd client && flutter analyze --no-fatal-infos --no-fatal-warnings
cd client && dart run tool/run_tests.dart
```

Expected: app analyze 退出码 0（允许既有 info/warning，0 error）；全量日志必须包含 `All tests passed!`，必须等待真实结束并读取摘要。本计划中全量 suite 只运行这一次，不 `--reuse`、不复跑。

- [ ] **Step 5: 提交组合测试**

```bash
git status --short
git add client/packages/teampilot-agent-acp/test/acp_seat_composition_test.dart
git commit -m "test(agent-acp): compose connector driver and seat runtime"
```

Expected: `git status --short` 仅显示新增的组合测试文件；提交后工作树干净。

- [ ] **Step 6: 更新 program index 与执行记录**

将 program index 的 Plan 4 状态改为已完成，并写明下一入口是 Plan 5 TUI / Headless Drivers。在计划末尾追加 `## Execution Record`，写入真实日期、Task 1–7 提交 SHA、三个包/app analyze 退出码、三个包与全量 suite 的真实摘要和测试数、任何抖动/复跑，以及本计划明确未覆盖的 SSH/proxy/rich-content/history/model 范围。不得保留占位符。

- [ ] **Step 7: 提交验证记录**

```bash
git add docs/superpowers/plans/2026-11-25-agent-execution-runtime-program.md docs/superpowers/plans/2026-11-25-acp-driver-migration-plan.md
git commit -m "docs: record ACP driver migration verification"
```

Expected: 工作树干净，Plan 5 可基于真实 commit 开始。

---

## Self-Review

**1. Spec/scope coverage**

- §9 协议/传输正交：`AcpProtocolDriver` 只依赖 `ByteChannel` + `ProtocolSessionContext`（Task 5），无 AgentId/SSH/PTY/Flutter/ChatTab；`CompositeSeatConnector` 仍是唯一组合点（Task 8 组合测试）。
- §11.4 interaction：Task 2 定义统一模型；Task 5/7 将 ACP permission 映射为 interaction 并回写；Task 3 由 runtime 存储/清除。
- §12 signal：ready、prompt ack、turn started/completed/cancelled/failed、auth-required、connection-lost、closed 均在 Task 5/6 实现并测试。
- 范围决策 1（不切流量/不删旧 runtime）：所有任务不触碰 `client/lib/services/acp/**`。
- 范围决策 2（统一 interaction + 可选 snapshot 字段）：Task 2/3 完成，字段可选默认 null。
- 范围决策 3（UTF-8 NDJSON transport）：Task 4。
- 范围决策 4（config + driver 接口）：Task 1/5；config 显式携带 MCP servers 与 session `_meta`。
- 早期信号不丢失：`AcpSeatChannel` 在首个 listener 前缓冲全部 `SeatSignal`，不只是 ready signal。
- 范围决策 5（initialize/auth/session new/load/resume/prompt/cancel/permission/signals）：Task 5/6/7。
- 范围决策 6（toolCallId + fullAccess/ask）：Task 7。
- 范围决策 7（无真实进程/SSH）：所有测试用 `MockAgent` / `PairByteChannel`。
- 范围决策 8（内存组合测试）：Task 8 Step 1。
- 范围决策 9（CI + 纯度门禁 + 最终唯一全量）：Task 1 Step 7/8、Task 8 Step 3/4。
- 范围决策 10（无 facade/alias/fallback、精确 commit、wrapper）：Global Constraints 与各 Task commit。

**2. Placeholder scan**

- 无 `TODO` / `TBD` / `implement later` / `fill in details`。
- 无 “handle errors” 类空话：所有错误分支给出具体类型（`AcpProtocolException`、`RpcError` 分支、`StateError`）与具体 signal。
- 无 “similar to Task N”：每个测试文件都给出完整 Dart 代码；`PairByteChannel` 在 Task 5 给出完整代码后通过 import 复用。
- 无未定义符号：`SeatInteractionOption` / `SeatInteractionOptionKind` 在 Task 2 定义；`AcpProtocolException` 在 Task 5 定义；`AcpSeatChannel` 公开方法签名与 Task 5/7 调用一致。

**3. Type consistency**

- `AcpProtocolDriver.attach(ByteChannel, ProtocolSessionContext) → Future<SeatChannel>` 与 contracts `ProtocolDriver` 一致；`CompositeSeatConnector` 直接消费。
- `SeatInteractionResponse(interactionId, payload)` 与 `AcpSeatChannel.respond` 消费一致；`payload['optionId']` 是 Task 2 文档化的字符串键。
- `InteractionRequestedSignal(SeatInteraction)` / `InteractionResolvedSignal(interactionId:)` 与 Task 3 runtime switch 的 getter 名一致。
- `SeatSnapshot.pendingInteraction` 在 Task 3 的构造、字段、`props` 与 Task 8 断言中名称一致。
- `PermissionSelected(optionId:)` / `PermissionCancelled()` 与 acpd `RequestPermissionResponse(outcome:)` 一致。
- `RequestHandle.id` 是 `Object`，`handle.id.toString()` 作为 `nativeRequestId`（`String?`）类型正确。

**4. Dependency direction**

- contracts → kernel/common；runtime → contracts；acp → contracts + acpd；test-only → acpd_test + runtime。无环、无反向依赖。
- `teampilot_agent_runtime` 只在 `dev_dependencies`，且被 Task 1 纯度门禁断言排除在 `dependencies:` 之外；`lib/**` 不 import runtime。

**结论：** 计划覆盖全部范围决策，类型与依赖方向自洽，可直接进入 subagent-driven 执行。

---

## Execution Record

- 执行日期：2026-11-25（全量 suite 日志时间戳 19:11–19:21，同日）。
- 执行根：`/home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a`（隔离 worktree）。
- 所有测试均通过 `cd client && dart run tool/run_tests.dart ...` wrapper 运行；未直接调用 `flutter test`。所有 driver/composition 夹具只用 `acpd_test` 的 `MockAgent` 与计划定义的 `PairByteChannel` 内存桥，无真实进程、socket、SSH。

### Task 1–8 提交 SHA

| Task | SHA（全） | 提交信息 |
|---|---|---|
| 1 | `acf1ac8374874a5e49bc65758a605b6da5f78e64` | feat(agent-acp): scaffold pure Dart ACP driver package |
| 2 | `98117ab8b51c95360629527960e10739a3ef4825` | feat(agent-contracts): add unified seat interaction model |
| 2（修正：sealed signal 归位） | `1f0d42aac8687dfda661ba8870a01cc1a893d0bc` | fix(agent-contracts): keep SeatSignal sealed with in-library interaction signals |
| 3（修正：interaction signal 不误触发状态变更） | `2fc11e62e83994d1d802be1557c7b72f8854af35` | fix(agent-runtime): handle interaction signals without state change |
| 3 | `c62e47507059a170eb7b8523f7fae38f24548435` | feat(agent-runtime): track pending seat interactions |
| 3（修正：connection-lost 清空 interaction 时发布快照） | `747b7ae2cf1107d716c1456a7b91fd3e2e920dd4` | fix(agent-runtime): publish snapshot when connection loss clears interaction |
| 4 | `e207378f49ae117563f841ae8801965303eed733` | feat(agent-acp): adapt byte channel to acpd transport |
| 4（修正：容忍畸形 UTF-8） | `e8908c5dd4103b16bede32c5ea2128b4f64254ef` | fix(agent-acp): tolerate malformed UTF-8 on incoming frames |
| 5 | `4afe3b4cf5fbad348cc02bbc27d028039cf72373` | feat(agent-acp): implement ACP protocol driver handshake |
| 6 | `f8e8fa665c8c81dcd2590d8974c4aa0e3eaf7c0c` | test(agent-acp): cover prompt cancel and auth-required turns |
| 7 | `0b3054d9d5c5785a433853224cfed8df8c2aa85e` | test(agent-acp): cover ACP permission interaction round trip |
| 8（内存组合测试） | `a155a38d04578e2b72c313773c9b266e85b7e55d` | test(agent-acp): compose connector driver and seat runtime |

### Analyze 退出码

| 目标 | 命令（工作目录） | 退出码 | 真实输出 |
|---|---|---|---|
| contracts | `dart analyze`（`client/packages/teampilot-agent-contracts`） | 0 | `No issues found!` |
| runtime | `dart analyze`（`client/packages/teampilot-agent-runtime`） | 0 | `No issues found!` |
| acp | `dart format lib test` 后 `dart analyze`（`client/packages/teampilot-agent-acp`） | 0 | `No issues found!`；format 仅改动新增组合测试（13 files, 1 changed） |
| app | `flutter analyze --no-fatal-infos --no-fatal-warnings`（`client`） | 0 | `528 issues found.`，全部为既有 info/warning，`error •` 计数为 0（已用 grep 复核）；本计划未触碰这些文件 |

### 测试真实摘要与测试数

| 范围 | wrapper 命令 | 摘要 | 测试数 |
|---|---|---|---|
| 组合测试（定向） | `--package packages/teampilot-agent-acp test/acp_seat_composition_test.dart` | `All tests passed!` | 1（首跑通过） |
| contracts 全包 | `--package packages/teampilot-agent-contracts` | `All tests passed!` | 12 |
| runtime 全包 | `--package packages/teampilot-agent-runtime` | `All tests passed!` | 49 |
| acp 全包 | `--package packages/teampilot-agent-acp` | `All tests passed!` | 18（既有 17 + 组合 1） |
| app 全量 suite（唯一一次，无 `--reuse`，未复跑） | `dart run tool/run_tests.dart` | `09:47 +12974 ~2: All tests passed!` | 12974 passed、2 skipped |

说明：不带 `--package` 的 runner 只运行 `client/test/**` 的 app 测试；日志中 `acp_seat_composition_test` 与 `teampilot-agent-acp` 出现次数均为 0，故三个包（含新组合测试）由对应的三个 `--package` 运行独立覆盖，各包结论以各自的 `All tests passed!` 摘要为准。

### 抖动 / 复跑

- 无抖动、无失败复跑：组合测试、三包测试、app 全量 suite 均首跑即 `All tests passed!`。
- 全量 suite 严格只运行一次；未加 `--reuse`，未因失败或噪声重跑。
- `dart pub get` 的 `equatable` / `lints` 新版本提示属于 dependency 提示，不影响结果，未触发重试。

### 计划片段与已提交实现的对齐（controller resolution）

- **Task 2 sealed-signal placement**：计划原片段把 `InteractionRequestedSignal` / `InteractionResolvedSignal` 写在 `seat_interaction.dart` 并反向 import `seat_signal.dart`。`SeatSignal` 是 `sealed class`，Dart 3 要求实现者同 library，故已提交实现（`1f0d42aac`）把两个 signal 放在 `seat_signal.dart` 末尾，`seat_signal.dart` import `seat_interaction.dart`；本文 Task 2 Step 3 与 File Structure 已按此对齐，组合测试直接消费 barrel 导出的 signal，不依赖定义位置。
- **Task 4 allowMalformed UTF-8**：计划原片段用裸 `utf8.decoder`；已提交实现（`e8908c5dd`）使用 `const Utf8Decoder(allowMalformed: true)`，畸形字节替换为 U+FFFD，避免坏帧触发流错误而被误判为连接丢失。本文 Global Constraints、Task 4 Produces/Step 3 已按此对齐。

### Task 5/6/7 夹具适配（均为测试侧，无产品代码弱化）

- **Task 5**（`4afe3b4cf`）：`PairByteChannel` 的 `_input` 事件用 `Uint8List.fromList(utf8.encode(frame.toLine()))`（`ByteChannel.input` 类型为 `Stream<Uint8List>`）；`onRequest` 回调的 `params` 为 `Object?`，夹具统一用 `(params as Map)['key']` 取值；`SeatReadySignal` 未实现 `==`，断言改为 `isA<SeatReadySignal>().having((s) => s.nativeSessionId, ...)`，不使用 const 值相等。
- **Task 6**（`f8e8fa665`）：`acpd.PromptRequest.fromJson(Map<String, Object?>.from(params as Map))` 增加 `as Map` 转换；`submit` 后额外 `await Future<void>.delayed(Duration.zero)`，等内存字节通道在下一事件循环轮次完成派发与回包后再断言信号。
- **Task 7**（`0b3054d9d`）：`acpd.ToolCallUpdate` 夹具补 `status: acpd.ToolCallStatus.pending`；权限 outcome 用 `List<acpd.RequestPermissionOutcome>` 收集并以 `isA<acpd.PermissionSelected>()` + `optionId` 断言，同时覆盖 `ask` 与 `fullAccess` 两种策略。
- **Task 8**（`a155a38d0`）：组合测试把 `ToolCallUpdate` 精简为 `toolCallId` + `title`（`status` 为可选字段，acpd 允许省略）；`PromptRequest.seat` 使用 `SeatRef`（即 `RuntimeSeatKey` typedef），与 `SeatRuntime` 构造参数同类型。`start → prompt → permission → respond → completion` 全链路以 `SeatSnapshot.pendingInteraction`、`NativeSessionHandle('acp-1')`、`PromptDeliveryState.completed` 与 agent 侧 `PermissionSelected.optionId` 四处断言闭环，未弱化任何断言。

### 本计划明确未覆盖的范围

- SSH / proxy transport、argv candidate probing（真实进程启动）。
- rich content / usage / model / commands / history、transcript persistence。
- Cursor ask / plan 扩展。
- app 生产 ACP 流量：`client/lib/services/acp/**` 未改动，`AcpSessionRuntime` 未删除，未新增 facade / alias / fallback。
- 后续入口：Plan 5 TUI / Headless Drivers（基于本记录中的真实 commit 开始）。

---

## Final-Review Amendment（2026-11-25）

本节覆盖 whole-branch final review 的六项修正及后续 pre-update cancel 修复；它补充并优先于上方原始 `Execution Record` 中的旧测试数与旧文件名。复审基线为 `3edf41daf`，修复按发现项分别提交：

| 发现项 | 提交 | 最终行为 |
|---|---|---|
| 1 | `b506469cb`、`45dbd48c8` | ACP cancel / turn terminal / close 统一以 cancelled payload 完成 pending permission，并恰好发出一次 `InteractionResolvedSignal`；runtime 在终态 turn signal 上防御性清空 `pendingInteraction`。 |
| 2 | `dcf27c73b` | `submit` 只返回 `submitted`，不再乐观宣称 agent 已接受；首个匹配 active session/delivery 的真实 `session/update` 才发 ack/start，若终态先到则在终态前补发。rich update payload 仍不消费。 |
| 3 | `9922970c0` | `AcpProtocolConfig.promptTimeout`（`Duration?`，默认 `null`）只用于 `session/prompt`；handshake/auth/session 请求继续使用 `requestTimeout`。 |
| 4 | `c91cad266` | `TurnCancelled` 允许从 `running`、`waitingInput`、`cancelling` 归约；runtime 在 agent 主动取消后结束 turn，不要求本地先 cancel。 |
| 5 | `e1f08780c` | `acp_seat_integration_test.dart` 重命名为 `acp_seat_composition_test.dart`；它只用 `MockAgent` / `PairByteChannel` 做内存组合，不是真实 integration test。 |
| 6 | 本文档 | Task 1/3/5/6/7 片段已同步最终 config、acceptance、permission cleanup 与 timeout 行为；Task 8 引用统一改为 composition。 |
| 7（后续修复） | 本次修复 | `SeatRuntime.cancel` 在 turn 仍为 idle 时，允许取消 active 的 `submitted` / `acknowledged` delivery；pure reducer 接受 `idle + TurnCancelRequested -> cancelling`，并覆盖 receipt 转发、prompt 完成与 turn cancelled。 |

### 复审验证（未运行 app 全量 suite）

- 定向回归先观察到预期 RED，再实现至 GREEN：permission cancel/failure/close；submit acceptance、other-session update、no-update terminal fallback、cancel-before-update；prompt timeout；runtime terminal interaction clear；agent cancellation from running/waitingInput；runtime cancel for idle submitted/acknowledged delivery。
- 三个包 `dart analyze`：contracts / runtime / acp 均为 `No issues found!`。
- 三个包 format gate：`dart format --output=none --set-exit-if-changed lib test` 分别检查 22 / 18 / 13 个文件，0 changed。
- 三个包完整 suite（全部经 `cd client && dart run tool/run_tests.dart --package ...` wrapper）：
  - contracts：`12 All tests passed!`
  - runtime：`56 All tests passed!`
  - acp：`25 All tests passed!`
- 后续 pre-update cancel 修复按要求只重跑 runtime / acp 两包的 analyze 与完整 suite；contracts 与 app 未重跑，app 全量 suite 仍未运行。
- 按本次复审要求未运行 `client/` app 全量 suite，也未直接调用 `flutter test`；上方原始 app 全量结果仅保留为历史记录。
- `SeatSignal` 仍为 sealed，interaction signals 仍与它同 library；三个包均保持纯 Dart，`client/lib/**` 无改动。

### Production-wiring follow-ups（仍不在本 slice 范围）

- rich `session/update` payloads：当前只把 update 当 lifecycle acceptance，不投影 message/tool/usage 内容。
- SSH / proxy transport 接线，以及真实进程 argv candidate probing。
- history / model / commands 的生产接线与 transcript persistence。
- app 生产 ACP 流量切换、旧 `AcpSessionRuntime` 删除、Cursor ask/plan 扩展。

后续 pre-update cancel 修复报告写在 `.superpowers/sdd/2026-11-25-acp-driver-migration-plan/pre-update-cancel-fix-report.md`。
