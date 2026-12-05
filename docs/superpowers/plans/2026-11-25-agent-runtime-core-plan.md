# Agent Runtime Core / Seat State Machines Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 建立纯 Dart `teampilot-agent-runtime`，用单一 `SeatRuntime` 所有者替代 PTY/ACP/headless 分散的会话状态，并提供可测试的 protocol/transport seam 给 Plan 3。

**Architecture:** Plan 1 的 kernel 提供不可变 registry/manifest。本计划新增 runtime 包：四个纯状态机、`SeatBinding`、窄 `SeatConnector/SeatChannel/SeatRecoveryHandler` 端口、`SeatRuntime`、`SeatRuntimeSupervisor` 和 app/plane 级 `AgentRuntime`。本计划不接入 Flutter/app，也不实现 ACP/PTY/SSH。

**Tech Stack:** Dart 3.8.1、`package:test`、`equatable`、`collection`、`meta`。

## Global Constraints

- 执行根：`/home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a`。
- 不保留源代码兼容 API；不创建旧状态机 alias、adapter 或 fallback。
- `teampilot-agent-runtime` 必须纯 Dart：禁止 Flutter、dartssh2、PTY、app、bundle 或具体 agent 包依赖。
- 只依赖 `teampilot-agent-kernel`、`teampilot-common` 和纯 Dart 工具包。
- 不引入运行时插件加载、反射或动态 classpath 扫描。
- 禁止直接运行 `flutter test`；包测试统一使用 `cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-runtime`。
- 测试通过标准读取 runner 的 `All tests passed!` 摘要，不只信任退出码。
- 每个 Task 独立提交；提交前运行 `dart format`、`dart analyze` 和对应定向测试。
- 不使用 `print`；运行时诊断通过注入 logger。
- 状态机非法跃迁必须抛 `StateError`，不得静默吞掉。
- 已结束/已释放的 `SeatRuntime` 不得复用；重试必须创建新实例。
- 旧 generation 的迟到信号必须被忽略。
- 最终全量验证只运行一次：`cd client && dart run tool/run_tests.dart`。

---

## File Structure

```text
client/packages/teampilot-agent-runtime/
  pubspec.yaml
  analysis_options.yaml
  lib/
    teampilot_agent_runtime.dart
    src/
      seat_ref.dart
      seat_binding.dart
      seat_state.dart
      seat_event.dart
      seat_reducer.dart
      runtime_error.dart
      runtime_ports.dart
      seat_signal.dart
      prompt.dart
      seat_snapshot.dart
      seat_runtime.dart
      seat_runtime_supervisor.dart
      agent_runtime.dart
  test/
    runtime_package_test.dart
    runtime_contracts_test.dart
    seat_binding_test.dart
    seat_reducer_test.dart
    seat_runtime_test.dart
    seat_runtime_supervisor_test.dart
    agent_runtime_test.dart
    runtime_purity_test.dart

.github/workflows/client-verify.yml
docs/superpowers/plans/2026-11-25-agent-execution-runtime-program.md
```

职责：

- `seat_state.dart` / `seat_event.dart` / `seat_reducer.dart`：四个纯状态机。
- `runtime_ports.dart`：runtime 与未来 protocol/transport 实现之间的窄端口。
- `seat_runtime.dart`：一个 session/member 的唯一生命周期所有者。
- `seat_runtime_supervisor.dart`：seat 创建、替换、关闭和释放。
- `agent_runtime.dart`：app/plane revision 级 registry/services/seat owner。

---

### Task 1: 创建 runtime 包与 CI 入口

**Files:**
- Create: `client/packages/teampilot-agent-runtime/pubspec.yaml`
- Create: `client/packages/teampilot-agent-runtime/analysis_options.yaml`
- Create: `client/packages/teampilot-agent-runtime/lib/teampilot_agent_runtime.dart`
- Create: `client/packages/teampilot-agent-runtime/test/runtime_package_test.dart`
- Modify: `.github/workflows/client-verify.yml:138-147`

**Interfaces:**
- Consumes: `package:teampilot_agent_kernel/teampilot_agent_kernel.dart` 的 `AgentId`。
- Produces: package `teampilot_agent_runtime`，barrel 暂时只导出 `AgentId`。

- [ ] **Step 1: 创建 pubspec**

```yaml
name: teampilot_agent_runtime
description: Pure-Dart seat runtime and lifecycle state machines for TeamPilot agents.
version: 0.1.0
publish_to: none

environment:
  sdk: ^3.8.1

dependencies:
  collection: ^1.19.0
  equatable: ^2.0.5
  meta: ^1.16.0
  teampilot_agent_kernel:
    path: ../teampilot-agent-kernel
  teampilot_common:
    path: ../teampilot-common

dev_dependencies:
  lints: ^5.0.0
  test: ^1.25.0
```

- [ ] **Step 2: 创建 analysis options**

```yaml
include: package:lints/recommended.yaml

analyzer:
  errors:
    invalid_annotation_target: ignore
```

- [ ] **Step 3: 创建 barrel**

```dart
export 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart'
    show AgentId;
```

- [ ] **Step 4: 写 smoke test**

```dart
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';
import 'package:test/test.dart';

void main() {
  test('runtime exports the canonical AgentId', () {
    const id = AgentId('fake');
    expect(id.value, 'fake');
    expect(id.isValid, isTrue);
  });
}
```

- [ ] **Step 5: 解析依赖并运行测试**

```bash
cd client/packages/teampilot-agent-runtime && dart pub get
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-runtime test/runtime_package_test.dart
```

Expected: `All tests passed!`，1 个测试通过。

- [ ] **Step 6: 加入 CI**

在 `Agent package tests` 中 kernel 后新增：

```yaml
          dart run tool/run_tests.dart --package packages/teampilot-agent-runtime
```

在 `Agent kernel analyze` 后新增：

```yaml
      - name: Agent runtime analyze
        working-directory: client/packages/teampilot-agent-runtime
        run: |
          dart pub get
          dart analyze
```

- [ ] **Step 7: 格式化、分析、提交**

```bash
cd client/packages/teampilot-agent-runtime && dart format lib test
cd client/packages/teampilot-agent-runtime && dart analyze
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-runtime test/runtime_package_test.dart
git add client/packages/teampilot-agent-runtime .github/workflows/client-verify.yml
git commit -m "feat(agent-runtime): scaffold pure Dart runtime package"
```

Expected: analyze 0 error；测试摘要 `All tests passed!`。

---

### Task 2: SeatBinding 与四个状态值

**Files:**
- Create: `client/packages/teampilot-agent-runtime/lib/src/seat_ref.dart`
- Create: `client/packages/teampilot-agent-runtime/lib/src/seat_binding.dart`
- Create: `client/packages/teampilot-agent-runtime/lib/src/seat_state.dart`
- Create: `client/packages/teampilot-agent-runtime/test/seat_binding_test.dart`
- Modify: `client/packages/teampilot-agent-runtime/lib/teampilot_agent_runtime.dart`

**Interfaces:**
- Consumes: kernel `AgentId`、`AgentProtocol`、`ExecutionTransport`、`EnvironmentRevision`；common `RuntimeSeatKey`。
- Produces:
  - `typedef SeatRef = RuntimeSeatKey`
  - `final class WorkTargetRef`
  - `final class NativeSessionHandle`
  - `enum LaunchSecurityPolicy { fullAccess, ask }`
  - `final class SeatBinding`
  - `enum SeatLifecycleState`
  - `enum ConnectionState`
  - `enum TurnState`
  - `enum PromptDeliveryState`

- [ ] **Step 1: 写失败测试**

```dart
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';
import 'package:test/test.dart';

void main() {
  test('seat binding is an immutable value', () {
    final a = _binding();
    final b = _binding();

    expect(a, b);
    expect(a.hashCode, b.hashCode);
    expect(
      a,
      isNot(_binding(agentId: const AgentId('other'))),
    );
  });

  test('prompt delivery terminal states are explicit', () {
    expect(PromptDeliveryState.completed.isTerminal, isTrue);
    expect(PromptDeliveryState.unknown.isTerminal, isTrue);
    expect(PromptDeliveryState.failed.isTerminal, isTrue);
    expect(PromptDeliveryState.queued.isTerminal, isFalse);
    expect(PromptDeliveryState.running.isTerminal, isFalse);
  });
}

SeatBinding _binding({AgentId agentId = const AgentId('fake')}) => SeatBinding(
  agentId: agentId,
  environment: const EnvironmentRevision(planeId: 'home', revision: 1),
  workTarget: const WorkTargetRef(id: 'local'),
  protocol: AgentProtocol.acp,
  transport: ExecutionTransport.localPipe,
  launchPlanDigest: 'digest',
  nativeSession: const NativeSessionHandle('native-1'),
  securityPolicy: LaunchSecurityPolicy.fullAccess,
);
```

- [ ] **Step 2: 运行测试确认失败**

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-runtime test/seat_binding_test.dart
```

Expected: FAIL，`SeatBinding`、状态 enum 未定义。

- [ ] **Step 3: 实现 SeatRef 与 SeatBinding**

`lib/src/seat_ref.dart`：

```dart
import 'package:teampilot_common/teampilot_common.dart';

typedef SeatRef = RuntimeSeatKey;
```

`lib/src/seat_binding.dart`：

```dart
import 'package:equatable/equatable.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

final class WorkTargetRef extends Equatable {
  const WorkTargetRef({required this.id, this.profileId});

  final String id;
  final String? profileId;

  @override
  List<Object?> get props => [id, profileId];
}

final class NativeSessionHandle extends Equatable {
  const NativeSessionHandle(this.value);

  final String value;

  @override
  List<Object?> get props => [value];
}

enum LaunchSecurityPolicy { fullAccess, ask }

final class SeatBinding extends Equatable {
  const SeatBinding({
    required this.agentId,
    required this.environment,
    required this.workTarget,
    required this.protocol,
    required this.transport,
    required this.launchPlanDigest,
    required this.securityPolicy,
    this.nativeSession,
  });

  final AgentId agentId;
  final EnvironmentRevision environment;
  final WorkTargetRef workTarget;
  final AgentProtocol protocol;
  final ExecutionTransport transport;
  final String launchPlanDigest;
  final LaunchSecurityPolicy securityPolicy;
  final NativeSessionHandle? nativeSession;

  @override
  List<Object?> get props => [
    agentId,
    environment,
    workTarget,
    protocol,
    transport,
    launchPlanDigest,
    securityPolicy,
    nativeSession,
  ];
}
```

- [ ] **Step 4: 实现状态 enum**

`lib/src/seat_state.dart`：

```dart
enum SeatLifecycleState {
  created,
  staging,
  starting,
  ready,
  ended,
  failed,
  disposed,
}

enum ConnectionState {
  idle,
  connecting,
  up,
  degraded,
  reconnecting,
  down,
  failed,
  closed,
}

enum TurnState {
  idle,
  running,
  waitingInput,
  cancelling,
  completed,
  cancelled,
  failed,
}

enum PromptDeliveryState {
  queued,
  submitted,
  acknowledged,
  running,
  completed,
  unknown,
  failed,
}

extension PromptDeliveryStateX on PromptDeliveryState {
  bool get isTerminal =>
      this == PromptDeliveryState.completed ||
      this == PromptDeliveryState.unknown ||
      this == PromptDeliveryState.failed;
}
```

- [ ] **Step 5: 更新 barrel**

```dart
export 'src/seat_binding.dart';
export 'src/seat_ref.dart';
export 'src/seat_state.dart';
```

- [ ] **Step 6: 运行测试并通过**

```bash
cd client/packages/teampilot-agent-runtime && dart format lib test
cd client/packages/teampilot-agent-runtime && dart analyze
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-runtime test/seat_binding_test.dart
```

Expected: analyze 0 error；`All tests passed!`，2 个测试通过。

- [ ] **Step 7: 提交**

```bash
git add client/packages/teampilot-agent-runtime
git commit -m "feat(agent-runtime): add seat binding and lifecycle states"
```

---

### Task 3: 四个纯状态机 reducer

**Files:**
- Create: `client/packages/teampilot-agent-runtime/lib/src/seat_event.dart`
- Create: `client/packages/teampilot-agent-runtime/lib/src/seat_reducer.dart`
- Create: `client/packages/teampilot-agent-runtime/test/seat_reducer_test.dart`
- Modify: `client/packages/teampilot-agent-runtime/lib/teampilot_agent_runtime.dart`

**Interfaces:**
- Consumes: 四个状态 enum。
- Produces:
  - sealed event classes：`SeatLifecycleEvent`、`ConnectionEvent`、`TurnEvent`、`DeliveryEvent`
  - `SeatLifecycleState reduceSeatLifecycle(...)`
  - `ConnectionState reduceConnection(...)`
  - `TurnState reduceTurn(...)`
  - `PromptDeliveryState reduceDelivery(...)`

- [ ] **Step 1: 写失败测试**

```dart
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';
import 'package:test/test.dart';

void main() {
  test('seat lifecycle follows staging start ready ended disposed', () {
    var state = SeatLifecycleState.created;
    state = reduceSeatLifecycle(state, SeatStagingStarted());
    expect(state, SeatLifecycleState.staging);
    state = reduceSeatLifecycle(state, SeatStartRequested());
    expect(state, SeatLifecycleState.starting);
    state = reduceSeatLifecycle(state, SeatReady());
    expect(state, SeatLifecycleState.ready);
    state = reduceSeatLifecycle(state, SeatEnded());
    expect(state, SeatLifecycleState.ended);
    state = reduceSeatLifecycle(state, SeatDisposed());
    expect(state, SeatLifecycleState.disposed);
  });

  test('connection reconnect ignores late ready from old generation', () {
    var state = ConnectionState.idle;
    state = reduceConnection(state, ConnectionRequested());
    expect(state, ConnectionState.connecting);
    state = reduceConnection(state, ConnectionEstablished());
    expect(state, ConnectionState.up);
    state = reduceConnection(state, ReconnectRequested());
    expect(state, ConnectionState.reconnecting);
    state = reduceConnection(state, ConnectionEstablished());
    expect(state, ConnectionState.up);
  });

  test('connection retries from failed after reconnect requested', () {
    expect(
      reduceConnection(ConnectionState.failed, ReconnectRequested()),
      ConnectionState.reconnecting,
    );
  });

  test('turn supports waiting input and cancellation', () {
    var state = TurnState.idle;
    state = reduceTurn(state, TurnStarted());
    expect(state, TurnState.running);
    state = reduceTurn(state, TurnWaitingInput());
    expect(state, TurnState.waitingInput);
    state = reduceTurn(state, TurnResumed());
    expect(state, TurnState.running);
    state = reduceTurn(state, TurnCancelRequested());
    expect(state, TurnState.cancelling);
    state = reduceTurn(state, TurnCancelled());
    expect(state, TurnState.cancelled);
    state = reduceTurn(state, TurnReset());
    expect(state, TurnState.idle);
  });

  test('delivery separates submitted acknowledged running and completed', () {
    var state = PromptDeliveryState.queued;
    state = reduceDelivery(state, DeliverySubmitted());
    expect(state, PromptDeliveryState.submitted);
    state = reduceDelivery(state, DeliveryAcknowledged());
    expect(state, PromptDeliveryState.acknowledged);
    state = reduceDelivery(state, DeliveryRunning());
    expect(state, PromptDeliveryState.running);
    state = reduceDelivery(state, DeliveryCompleted());
    expect(state, PromptDeliveryState.completed);
  });

  test('normal turn completion works from running and waiting input', () {
    var state = TurnState.idle;
    state = reduceTurn(state, TurnStarted());
    state = reduceTurn(state, TurnCompleted());
    expect(state, TurnState.completed);

    state = reduceTurn(state, TurnReset());
    state = reduceTurn(state, TurnStarted());
    state = reduceTurn(state, TurnWaitingInput());
    state = reduceTurn(state, TurnCompleted());
    expect(state, TurnState.completed);
  });

  test('illegal transition throws StateError', () {
    expect(
      () => reduceSeatLifecycle(
        SeatLifecycleState.disposed,
        SeatStartRequested(),
      ),
      throwsStateError,
    );
    expect(
      () => reduceTurn(TurnState.idle, TurnCompleted()),
      throwsStateError,
    );
  });
}
```

- [ ] **Step 2: 运行测试确认失败**

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-runtime test/seat_reducer_test.dart
```

Expected: FAIL，event/reducer 未定义。

- [ ] **Step 3: 实现事件类型**

`lib/src/seat_event.dart`：

```dart
sealed class SeatLifecycleEvent {}

final class SeatStagingStarted implements SeatLifecycleEvent {
  const SeatStagingStarted();
}

final class SeatStartRequested implements SeatLifecycleEvent {
  const SeatStartRequested();
}

final class SeatReady implements SeatLifecycleEvent {
  const SeatReady();
}

final class SeatEnded implements SeatLifecycleEvent {
  const SeatEnded();
}

final class SeatFailed implements SeatLifecycleEvent {
  const SeatFailed();
}

final class SeatDisposed implements SeatLifecycleEvent {
  const SeatDisposed();
}

sealed class ConnectionEvent {}

final class ConnectionRequested implements ConnectionEvent {
  const ConnectionRequested();
}

final class ConnectionEstablished implements ConnectionEvent {
  const ConnectionEstablished();
}

final class ConnectionDegraded implements ConnectionEvent {
  const ConnectionDegraded();
}

final class ConnectionRecovered implements ConnectionEvent {
  const ConnectionRecovered();
}

final class ReconnectRequested implements ConnectionEvent {
  const ReconnectRequested();
}

final class ConnectionDown implements ConnectionEvent {
  const ConnectionDown();
}

final class ConnectionFailed implements ConnectionEvent {
  const ConnectionFailed();
}

final class ConnectionClosed implements ConnectionEvent {
  const ConnectionClosed();
}

sealed class TurnEvent {}

final class TurnStarted implements TurnEvent {
  const TurnStarted();
}

final class TurnWaitingInput implements TurnEvent {
  const TurnWaitingInput();
}

final class TurnResumed implements TurnEvent {
  const TurnResumed();
}

final class TurnCancelRequested implements TurnEvent {
  const TurnCancelRequested();
}

final class TurnCompleted implements TurnEvent {
  const TurnCompleted();
}

final class TurnCancelled implements TurnEvent {
  const TurnCancelled();
}

final class TurnFailed implements TurnEvent {
  const TurnFailed();
}

final class TurnReset implements TurnEvent {
  const TurnReset();
}

sealed class DeliveryEvent {}

final class DeliverySubmitted implements DeliveryEvent {
  const DeliverySubmitted();
}

final class DeliveryAcknowledged implements DeliveryEvent {
  const DeliveryAcknowledged();
}

final class DeliveryRunning implements DeliveryEvent {
  const DeliveryRunning();
}

final class DeliveryCompleted implements DeliveryEvent {
  const DeliveryCompleted();
}

final class DeliveryUnknown implements DeliveryEvent {
  const DeliveryUnknown();
}

final class DeliveryFailed implements DeliveryEvent {
  const DeliveryFailed();
}
```

- [ ] **Step 4: 实现 reducer**

`lib/src/seat_reducer.dart`：

```dart
import 'seat_event.dart';
import 'seat_state.dart';

SeatLifecycleState reduceSeatLifecycle(
  SeatLifecycleState state,
  SeatLifecycleEvent event,
) {
  return switch ((state, event)) {
    (SeatLifecycleState.created, SeatStagingStarted()) =>
      SeatLifecycleState.staging,
    (SeatLifecycleState.created, SeatStartRequested()) ||
    (SeatLifecycleState.staging, SeatStartRequested()) =>
      SeatLifecycleState.starting,
    (SeatLifecycleState.starting, SeatReady()) => SeatLifecycleState.ready,
    (SeatLifecycleState.created, SeatEnded()) ||
    (SeatLifecycleState.staging, SeatEnded()) ||
    (SeatLifecycleState.starting, SeatEnded()) ||
    (SeatLifecycleState.ready, SeatEnded()) => SeatLifecycleState.ended,
    (SeatLifecycleState.starting, SeatFailed()) ||
    (SeatLifecycleState.ready, SeatFailed()) =>
      SeatLifecycleState.failed,
    (SeatLifecycleState.created, SeatDisposed()) ||
    (SeatLifecycleState.ended, SeatDisposed()) ||
    (SeatLifecycleState.failed, SeatDisposed()) =>
      SeatLifecycleState.disposed,
    _ => throw StateError('Invalid seat lifecycle transition $state + $event'),
  };
}

ConnectionState reduceConnection(
  ConnectionState state,
  ConnectionEvent event,
) {
  return switch ((state, event)) {
    (ConnectionState.idle, ConnectionRequested()) => ConnectionState.connecting,
    (ConnectionState.connecting, ConnectionEstablished()) => ConnectionState.up,
    (ConnectionState.up, ConnectionDegraded()) => ConnectionState.degraded,
    (ConnectionState.degraded, ConnectionRecovered()) => ConnectionState.up,
    (ConnectionState.up, ReconnectRequested()) ||
    (ConnectionState.degraded, ReconnectRequested()) ||
    (ConnectionState.down, ReconnectRequested()) ||
    (ConnectionState.failed, ReconnectRequested()) =>
      ConnectionState.reconnecting,
    (ConnectionState.reconnecting, ConnectionEstablished()) => ConnectionState.up,
    (ConnectionState.up, ConnectionDown()) ||
    (ConnectionState.degraded, ConnectionDown()) ||
    (ConnectionState.reconnecting, ConnectionDown()) =>
      ConnectionState.down,
    (ConnectionState.connecting, ConnectionFailed()) ||
    (ConnectionState.reconnecting, ConnectionFailed()) =>
      ConnectionState.failed,
    (_, ConnectionClosed()) => ConnectionState.closed,
    _ => throw StateError('Invalid connection transition $state + $event'),
  };
}

TurnState reduceTurn(TurnState state, TurnEvent event) {
  return switch ((state, event)) {
    (TurnState.idle, TurnStarted()) => TurnState.running,
    (TurnState.running, TurnWaitingInput()) => TurnState.waitingInput,
    (TurnState.waitingInput, TurnResumed()) => TurnState.running,
    (TurnState.running, TurnCancelRequested()) ||
    (TurnState.waitingInput, TurnCancelRequested()) =>
      TurnState.cancelling,
    (TurnState.running, TurnCompleted()) ||
    (TurnState.waitingInput, TurnCompleted()) ||
    (TurnState.cancelling, TurnCompleted()) => TurnState.completed,
    (TurnState.cancelling, TurnCancelled()) => TurnState.cancelled,
    (TurnState.running, TurnFailed()) ||
    (TurnState.waitingInput, TurnFailed()) ||
    (TurnState.cancelling, TurnFailed()) =>
      TurnState.failed,
    (TurnState.completed, TurnReset()) ||
    (TurnState.cancelled, TurnReset()) ||
    (TurnState.failed, TurnReset()) =>
      TurnState.idle,
    _ => throw StateError('Invalid turn transition $state + $event'),
  };
}

PromptDeliveryState reduceDelivery(
  PromptDeliveryState state,
  DeliveryEvent event,
) {
  return switch ((state, event)) {
    (PromptDeliveryState.queued, DeliverySubmitted()) =>
      PromptDeliveryState.submitted,
    (PromptDeliveryState.submitted, DeliveryAcknowledged()) =>
      PromptDeliveryState.acknowledged,
    (PromptDeliveryState.queued, DeliveryRunning()) ||
    (PromptDeliveryState.submitted, DeliveryRunning()) ||
    (PromptDeliveryState.acknowledged, DeliveryRunning()) =>
      PromptDeliveryState.running,
    (PromptDeliveryState.queued, DeliveryCompleted()) ||
    (PromptDeliveryState.submitted, DeliveryCompleted()) ||
    (PromptDeliveryState.acknowledged, DeliveryCompleted()) ||
    (PromptDeliveryState.running, DeliveryCompleted()) =>
      PromptDeliveryState.completed,
    (PromptDeliveryState.queued, DeliveryUnknown()) ||
    (PromptDeliveryState.submitted, DeliveryUnknown()) ||
    (PromptDeliveryState.acknowledged, DeliveryUnknown()) ||
    (PromptDeliveryState.running, DeliveryUnknown()) =>
      PromptDeliveryState.unknown,
    (PromptDeliveryState.queued, DeliveryFailed()) ||
    (PromptDeliveryState.submitted, DeliveryFailed()) ||
    (PromptDeliveryState.acknowledged, DeliveryFailed()) ||
    (PromptDeliveryState.running, DeliveryFailed()) =>
      PromptDeliveryState.failed,
    _ => throw StateError('Invalid delivery transition $state + $event'),
  };
}
```

- [ ] **Step 5: 更新 barrel**

```dart
export 'src/seat_event.dart';
export 'src/seat_reducer.dart';
```

- [ ] **Step 6: 运行测试并通过**

```bash
cd client/packages/teampilot-agent-runtime && dart format lib test
cd client/packages/teampilot-agent-runtime && dart analyze
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-runtime test/seat_reducer_test.dart
```

Expected: analyze 0 error；`All tests passed!`，7 个测试通过（含 fix round 新增的 failed → reconnecting 回归测试）。

- [ ] **Step 7: 提交**

```bash
git add client/packages/teampilot-agent-runtime
git commit -m "feat(agent-runtime): add pure seat lifecycle reducers"
```

---

### Task 4: Runtime 端口、Signal 与 Prompt 契约

**Files:**
- Create: `client/packages/teampilot-agent-runtime/lib/src/runtime_error.dart`
- Create: `client/packages/teampilot-agent-runtime/lib/src/runtime_ports.dart`
- Create: `client/packages/teampilot-agent-runtime/lib/src/seat_signal.dart`
- Create: `client/packages/teampilot-agent-runtime/lib/src/prompt.dart`
- Create: `client/packages/teampilot-agent-runtime/lib/src/seat_snapshot.dart`
- Create: `client/packages/teampilot-agent-runtime/test/runtime_contracts_test.dart`
- Modify: `client/packages/teampilot-agent-runtime/lib/teampilot_agent_runtime.dart`

**Interfaces:**
- Consumes: `SeatRef`、`SeatBinding`、`PromptDeliveryState`、`NativeSessionHandle`。
- Produces:
  - `AgentRuntimeException`
  - `AgentRuntimeLogger`
  - `SeatConnector`
  - `SeatChannel`
  - `SeatRecoveryHandler` / `SeatRecoveryOutcome`
  - sealed `SeatSignal`
  - `SeatSubmission` / `SeatSubmissionResult` / `SeatSubmissionStatus`
  - `SeatCancelRequest` / `SeatInteractionResponse`
  - `PromptRequest` / `PromptReceipt`
  - `SeatSnapshot`

- [ ] **Step 1: 写失败测试**

```dart
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';
import 'package:test/test.dart';

void main() {
  test('prompt request keeps idempotency key and text', () {
    const request = PromptRequest(
      seat: SeatRef(sessionId: 's', memberId: 'm'),
      text: 'hello',
      idempotencyKey: 'delivery-1',
    );

    expect(request.idempotencyKey, 'delivery-1');
    expect(request.text, 'hello');
  });

  test('seat snapshot is an immutable value', () {
    final a = _snapshot();
    final b = _snapshot();

    expect(a, b);
    expect(a.hashCode, b.hashCode);
    expect(
      a,
      isNot(_snapshot(lifecycle: SeatLifecycleState.ended)),
    );
  });
}

SeatSnapshot _snapshot({
  SeatLifecycleState lifecycle = SeatLifecycleState.ready,
}) => SeatSnapshot(
  seat: const SeatRef(sessionId: 's', memberId: 'm'),
  binding: _binding,
  lifecycle: lifecycle,
  connection: ConnectionState.up,
  turn: TurnState.idle,
  activeDelivery: null,
  generation: 1,
  error: null,
);

final _binding = SeatBinding(
  agentId: const AgentId('fake'),
  environment: const EnvironmentRevision(planeId: 'home', revision: 1),
  workTarget: const WorkTargetRef(id: 'local'),
  protocol: AgentProtocol.acp,
  transport: ExecutionTransport.localPipe,
  launchPlanDigest: 'digest',
  securityPolicy: LaunchSecurityPolicy.fullAccess,
);
```

- [ ] **Step 2: 运行测试确认失败**

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-runtime test/runtime_contracts_test.dart
```

Expected: FAIL，`PromptRequest`、`SeatSnapshot` 未定义。

- [ ] **Step 3: 实现 error 与 ports**

`lib/src/runtime_error.dart`：

```dart
final class AgentRuntimeException implements Exception {
  const AgentRuntimeException(this.message, {this.cause});

  final String message;
  final Object? cause;

  @override
  String toString() => 'AgentRuntimeException: $message';
}
```

`lib/src/runtime_ports.dart`：

```dart
import 'seat_binding.dart';
import 'seat_signal.dart';

abstract interface class AgentRuntimeLogger {
  void warning(String message, {Object? error, StackTrace? stackTrace});
  void error(String message, {Object? error, StackTrace? stackTrace});
}

abstract interface class SeatConnector {
  Future<SeatChannel> connect(SeatBinding binding);
}

abstract interface class SeatChannel {
  Stream<SeatSignal> get signals;

  Future<SeatSubmissionResult> submit(SeatSubmission submission);

  Future<void> cancel(SeatCancelRequest request);

  Future<void> respond(SeatInteractionResponse response);

  Future<void> close();
}

enum SeatRecoveryOutcome { recovered, needsUserAction, failed }

abstract interface class SeatRecoveryHandler {
  Future<SeatRecoveryOutcome> recover({
    required SeatBinding binding,
    required String seatKey,
    required String reason,
  });
}
```

- [ ] **Step 4: 实现 Signal 与 Prompt**

`lib/src/seat_signal.dart`：

```dart
// NativeSessionHandle is declared by seat_binding.dart in this package, not by
// the kernel; importing runtime_ports.dart here would be an unused circular
// import (runtime_ports.dart already depends on seat_signal.dart).
import 'seat_binding.dart';

sealed class SeatSignal {}

final class SeatReadySignal implements SeatSignal {
  const SeatReadySignal({this.nativeSession});

  final NativeSessionHandle? nativeSession;
}

final class PromptAcknowledgedSignal implements SeatSignal {
  const PromptAcknowledgedSignal({
    required this.deliveryId,
    this.nativeRequestId,
  });

  final String deliveryId;
  final String? nativeRequestId;
}

final class TurnStartedSignal implements SeatSignal {
  const TurnStartedSignal({required this.deliveryId});

  final String deliveryId;
}

final class TurnCompletedSignal implements SeatSignal {
  const TurnCompletedSignal({required this.deliveryId});

  final String deliveryId;
}

final class TurnCancelledSignal implements SeatSignal {
  const TurnCancelledSignal({required this.deliveryId});

  final String deliveryId;
}

final class TurnFailedSignal implements SeatSignal {
  const TurnFailedSignal({
    required this.deliveryId,
    required this.message,
  });

  final String deliveryId;
  final String message;
}

final class TurnWaitingInputSignal implements SeatSignal {
  const TurnWaitingInputSignal({required this.deliveryId});

  final String deliveryId;
}

final class AuthRequiredSignal implements SeatSignal {
  const AuthRequiredSignal({required this.message});

  final String message;
}

final class ConnectionLostSignal implements SeatSignal {
  const ConnectionLostSignal({required this.message});

  final String message;
}

final class SeatClosedSignal implements SeatSignal {
  const SeatClosedSignal();
}

final class SeatSubmission {
  const SeatSubmission({
    required this.deliveryId,
    required this.text,
  });

  final String deliveryId;
  final String text;
}

enum SeatSubmissionStatus { submitted, unknown, failed }

final class SeatSubmissionResult {
  const SeatSubmissionResult({
    required this.status,
    this.nativeRequestId,
    this.message,
  });

  final SeatSubmissionStatus status;
  final String? nativeRequestId;
  final String? message;
}

final class SeatCancelRequest {
  const SeatCancelRequest({required this.deliveryId});

  final String deliveryId;
}

final class SeatInteractionResponse {
  const SeatInteractionResponse({
    required this.interactionId,
    required this.payload,
  });

  final String interactionId;
  final Map<String, Object?> payload;
}
```

`lib/src/prompt.dart`：

```dart
import 'package:equatable/equatable.dart';

import 'seat_ref.dart';
import 'seat_state.dart';

final class PromptRequest {
  const PromptRequest({
    required this.seat,
    required this.text,
    required this.idempotencyKey,
  });

  final SeatRef seat;
  final String text;
  final String idempotencyKey;
}

final class PromptReceipt extends Equatable {
  const PromptReceipt({
    required this.deliveryId,
    required this.state,
    this.nativeRequestId,
    this.message,
  });

  final String deliveryId;
  final PromptDeliveryState state;
  final String? nativeRequestId;
  final String? message;

  @override
  List<Object?> get props => [deliveryId, state, nativeRequestId, message];
}
```

- [ ] **Step 5: 实现 SeatSnapshot**

`lib/src/seat_snapshot.dart`：

```dart
import 'package:equatable/equatable.dart';

import 'prompt.dart';
import 'seat_binding.dart';
import 'seat_ref.dart';
import 'seat_state.dart';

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
  });

  final SeatRef seat;
  final SeatBinding binding;
  final SeatLifecycleState lifecycle;
  final ConnectionState connection;
  final TurnState turn;
  final PromptReceipt? activeDelivery;
  final int generation;
  final String? error;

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
  ];
}
```

- [ ] **Step 6: 更新 barrel 并修正测试文件名**

将测试保存为 `test/runtime_contracts_test.dart`，barrel 增加：

```dart
export 'src/prompt.dart';
export 'src/runtime_error.dart';
export 'src/runtime_ports.dart';
export 'src/seat_signal.dart';
export 'src/seat_snapshot.dart';
```

- [ ] **Step 7: 运行测试并通过**

```bash
cd client/packages/teampilot-agent-runtime && dart format lib test
cd client/packages/teampilot-agent-runtime && dart analyze
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-runtime test/runtime_contracts_test.dart
```

Expected: analyze 0 error；`All tests passed!`，2 个测试通过。

- [ ] **Step 8: 提交**

```bash
git add client/packages/teampilot-agent-runtime
git commit -m "feat(agent-runtime): add seat channel and prompt contracts"
```

---

### Task 5: SeatRuntime 单一所有者

**Files:**
- Create: `client/packages/teampilot-agent-runtime/lib/src/seat_runtime.dart`
- Create: `client/packages/teampilot-agent-runtime/test/seat_runtime_test.dart`
- Modify: `client/packages/teampilot-agent-runtime/lib/teampilot_agent_runtime.dart`

**Interfaces:**
- Consumes: Task 2–4 全部类型。
- Produces:
  - `final class SeatRuntime`
  - `Stream<SeatSnapshot> get snapshots`
  - `SeatSnapshot get snapshot`
  - `Future<void> start()`
  - `Future<PromptReceipt> submitPrompt(PromptRequest)`
  - `Future<void> cancel(PromptReceipt)`
  - `Future<void> respond(SeatInteractionResponse)`
  - `Future<void> reconnect()`
  - `Future<void> close()`
  - `Future<void> dispose()`

- [ ] **Step 1: 写失败测试**

```dart
import 'dart:async';

import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';
import 'package:test/test.dart';

void main() {
  test('start publishes ready only after channel ready signal', () async {
    final harness = _Harness();
    final seat = harness.runtime();

    final start = seat.start();
    await Future<void>.delayed(Duration.zero);
    expect(seat.snapshot.lifecycle, SeatLifecycleState.starting);
    harness.channel.emit(const SeatReadySignal());
    await start;
    await Future<void>.delayed(Duration.zero);

    expect(seat.snapshot.lifecycle, SeatLifecycleState.ready);
    expect(seat.snapshot.connection, ConnectionState.up);
  });

  test(
    'prompt moves through queued submitted acknowledged running completed',
    () async {
      final harness = _Harness();
      final seat = harness.runtime();
      await harness.start(seat);

      final receiptFuture = seat.submitPrompt(_prompt('d1', 'hello'));
      expect(seat.snapshot.activeDelivery?.state, PromptDeliveryState.queued);
      await Future<void>.delayed(Duration.zero);
      expect(
        seat.snapshot.activeDelivery?.state,
        PromptDeliveryState.submitted,
      );

      harness.channel.emit(const PromptAcknowledgedSignal(deliveryId: 'd1'));
      harness.channel.emit(const TurnStartedSignal(deliveryId: 'd1'));
      expect(seat.snapshot.activeDelivery?.state, PromptDeliveryState.running);
      harness.channel.emit(const TurnCompletedSignal(deliveryId: 'd1'));

      final receipt = await receiptFuture;
      expect(receipt.state, PromptDeliveryState.completed);
    },
  );

  test('same idempotency key returns existing receipt', () async {
    final harness = _Harness();
    final seat = harness.runtime();
    await harness.start(seat);

    final first = seat.submitPrompt(_prompt('d1', 'hello'));
    await Future<void>.delayed(Duration.zero);
    harness.channel.emit(const TurnCompletedSignal(deliveryId: 'd1'));
    await first;

    final second = await seat.submitPrompt(_prompt('d1', 'hello'));
    expect(second.deliveryId, 'd1');
    expect(harness.channel.submissions, hasLength(1));
  });

  test('late signal from old generation is ignored after reconnect', () async {
    final harness = _Harness();
    final seat = harness.runtime();
    await harness.start(seat);
    final oldController = harness.channel.controller;

    final reconnect = seat.reconnect();
    await Future<void>.delayed(Duration.zero);
    oldController.add(const TurnStartedSignal(deliveryId: 'stale'));
    await Future<void>.delayed(Duration.zero);
    harness.channel.emit(const SeatReadySignal());
    await reconnect;

    expect(seat.snapshot.generation, 2);
    expect(seat.snapshot.turn, TurnState.idle);
  });

  test('ended runtime cannot be restarted', () async {
    final harness = _Harness();
    final seat = harness.runtime();
    await harness.start(seat);
    await seat.close();

    expect(seat.snapshot.lifecycle, SeatLifecycleState.ended);
    await expectLater(seat.start(), throwsStateError);
    await expectLater(seat.submitPrompt(_prompt('d1', 'x')), throwsStateError);
  });

  test(
    'auth required uses recovery handler and reconnects on success',
    () async {
      final harness = _Harness();
      final seat = harness.runtime();
      await harness.start(seat);

      harness.channel.emit(const AuthRequiredSignal(message: 'login'));
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await Future<void>.delayed(Duration.zero);
      harness.channel.emit(const SeatReadySignal());
      await Future<void>.delayed(const Duration(milliseconds: 10));

      expect(harness.recovery.calls, hasLength(1));
      expect(seat.snapshot.lifecycle, SeatLifecycleState.ready);
      expect(seat.snapshot.generation, 2);
    },
  );

  test(
    'second prompt resets a completed turn before starting a new one',
    () async {
      final harness = _Harness();
      final seat = harness.runtime();
      await harness.start(seat);

      final first = seat.submitPrompt(_prompt('d1', 'hello'));
      await Future<void>.delayed(Duration.zero);
      harness.channel.emit(const TurnStartedSignal(deliveryId: 'd1'));
      harness.channel.emit(const TurnCompletedSignal(deliveryId: 'd1'));
      await first;
      expect(seat.snapshot.turn, TurnState.completed);

      final second = seat.submitPrompt(_prompt('d2', 'world'));
      expect(seat.snapshot.turn, TurnState.idle);
      await Future<void>.delayed(Duration.zero);
      harness.channel.emit(const TurnStartedSignal(deliveryId: 'd2'));
      expect(seat.snapshot.turn, TurnState.running);
      harness.channel.emit(const TurnCompletedSignal(deliveryId: 'd2'));

      final receipt = await second;
      expect(receipt.deliveryId, 'd2');
      expect(receipt.state, PromptDeliveryState.completed);
    },
  );

  test('stale delayed connect result is closed and never activated', () async {
    final connector = _DelayedConnector();
    final seat = SeatRuntime(
      binding: _binding,
      seat: const SeatRef(sessionId: 's', memberId: 'm'),
      connector: connector,
      recovery: _FakeRecovery(),
      logger: _FakeLogger(),
      idGenerator: _IdGenerator().call,
    );

    final first = seat.start();
    await Future<void>.delayed(Duration.zero);
    final firstChannel = connector.complete(1);
    await Future<void>.delayed(Duration.zero);
    firstChannel.emit(const SeatReadySignal());
    await first;
    expect(seat.snapshot.generation, 1);

    final staleReconnect = seat.reconnect();
    final latestReconnect = seat.reconnect();
    await Future<void>.delayed(Duration.zero);

    final staleChannel = connector.complete(2);
    await Future<void>.delayed(Duration.zero);
    expect(
      staleChannel.closed,
      isTrue,
      reason: 'a connect result from an old generation must be closed',
    );

    final activeChannel = connector.complete(3);
    await staleReconnect;
    await latestReconnect;

    staleChannel.emit(const TurnStartedSignal(deliveryId: 'stale'));
    expect(seat.snapshot.turn, TurnState.idle);

    activeChannel.emit(const SeatReadySignal());
    expect(seat.snapshot.connection, ConnectionState.up);
    expect(seat.snapshot.generation, 3);
  });

  test('reconnect retries after a failed connection', () async {
    final harness = _Harness();
    harness.connector.failures.add(2);
    final seat = harness.runtime();
    await harness.start(seat);
    expect(seat.snapshot.connection, ConnectionState.up);

    await seat.reconnect();
    expect(seat.snapshot.connection, ConnectionState.failed);
    expect(seat.snapshot.lifecycle, SeatLifecycleState.ready);

    await seat.reconnect();
    harness.channel.emit(const SeatReadySignal());
    expect(seat.snapshot.connection, ConnectionState.up);
    expect(seat.snapshot.generation, 3);
  });

}

PromptRequest _prompt(String id, String text) => PromptRequest(
  seat: const SeatRef(sessionId: 's', memberId: 'm'),
  text: text,
  idempotencyKey: id,
);

final class _Harness {
  _Harness() {
    recovery = _FakeRecovery();
    connector = _FakeConnector();
  }

  late final _FakeRecovery recovery;
  late final _FakeConnector connector;

  /// The most recently connected channel; each connection gets a fresh one.
  _FakeChannel get channel => connector.current;

  SeatRuntime runtime() => SeatRuntime(
    binding: _binding,
    seat: const SeatRef(sessionId: 's', memberId: 'm'),
    connector: connector,
    recovery: recovery,
    logger: _FakeLogger(),
    idGenerator: _IdGenerator().call,
  );

  Future<void> start(SeatRuntime seat) async {
    final start = seat.start();
    await Future<void>.delayed(Duration.zero);
    channel.emit(const SeatReadySignal());
    await start;
  }
}

final _binding = SeatBinding(
  agentId: const AgentId('fake'),
  environment: const EnvironmentRevision(planeId: 'home', revision: 1),
  workTarget: const WorkTargetRef(id: 'local'),
  protocol: AgentProtocol.acp,
  transport: ExecutionTransport.localPipe,
  launchPlanDigest: 'digest',
  securityPolicy: LaunchSecurityPolicy.fullAccess,
);

final class _FakeConnector implements SeatConnector {
  final channels = <_FakeChannel>[];
  final Set<int> failures = {};
  int _count = 0;

  _FakeChannel get current => channels.last;

  @override
  Future<SeatChannel> connect(SeatBinding binding) async {
    final attempt = ++_count;
    if (failures.contains(attempt)) {
      throw StateError('connect failed on attempt $attempt');
    }
    final channel = _FakeChannel();
    channels.add(channel);
    return channel;
  }
}

/// Connector whose connect() futures are completed manually, so a stale
/// connection result can land after a newer generation has already started.
final class _DelayedConnector implements SeatConnector {
  final connections = <Completer<SeatChannel>>[];

  @override
  Future<SeatChannel> connect(SeatBinding binding) {
    final completer = Completer<SeatChannel>();
    connections.add(completer);
    return completer.future;
  }

  _FakeChannel complete(int attempt) {
    final channel = _FakeChannel();
    connections[attempt - 1].complete(channel);
    return channel;
  }
}

final class _FakeChannel implements SeatChannel {
  final controller = StreamController<SeatSignal>.broadcast(sync: true);
  final submissions = <SeatSubmission>[];
  bool closed = false;

  @override
  Stream<SeatSignal> get signals => controller.stream;

  void emit(SeatSignal signal) => controller.add(signal);

  @override
  Future<SeatSubmissionResult> submit(SeatSubmission submission) async {
    submissions.add(submission);
    return const SeatSubmissionResult(status: SeatSubmissionStatus.submitted);
  }

  @override
  Future<void> cancel(SeatCancelRequest request) async {}

  @override
  Future<void> respond(SeatInteractionResponse response) async {}

  @override
  Future<void> close() async => closed = true;
}

final class _FakeRecovery implements SeatRecoveryHandler {
  final calls = <String>[];

  @override
  Future<SeatRecoveryOutcome> recover({
    required SeatBinding binding,
    required String seatKey,
    required String reason,
  }) async {
    calls.add(reason);
    return SeatRecoveryOutcome.recovered;
  }
}

final class _FakeLogger implements AgentRuntimeLogger {
  @override
  void error(String message, {Object? error, StackTrace? stackTrace}) {}

  @override
  void warning(String message, {Object? error, StackTrace? stackTrace}) {}
}

final class _IdGenerator {
  int _value = 0;

  String call() => 'generated-${++_value}';
}
```

- [ ] **Step 2: 运行测试确认失败**

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-runtime test/seat_runtime_test.dart
```

Expected: FAIL，`SeatRuntime` 未定义。

- [ ] **Step 3: 实现 SeatRuntime**

`lib/src/seat_runtime.dart`：

```dart
import 'dart:async';

import 'prompt.dart';
import 'runtime_ports.dart';
import 'seat_binding.dart';
import 'seat_event.dart';
import 'seat_reducer.dart';
import 'seat_ref.dart';
import 'seat_signal.dart';
import 'seat_snapshot.dart';
import 'seat_state.dart';

final class SeatRuntime {
  SeatRuntime({
    required SeatBinding binding,
    required SeatRef seat,
    required this.connector,
    required this.recovery,
    required this.logger,
    required String Function() idGenerator,
  }) : _binding = binding,
       _seat = seat,
       _idGenerator = idGenerator;

  final SeatConnector connector;
  final SeatRecoveryHandler recovery;
  final AgentRuntimeLogger logger;
  final String Function() _idGenerator;

  final SeatRef _seat;
  final _snapshots = StreamController<SeatSnapshot>.broadcast();
  final _receipts = <String, PromptReceipt>{};
  final _promptTexts = <String, String>{};
  final _deliveryCompleters = <String, Completer<PromptReceipt>>{};
  final Map<SeatRef, Future<void>> _tails = {};

  SeatBinding _binding;
  SeatBinding get binding => _binding;
  SeatChannel? _channel;
  StreamSubscription<SeatSignal>? _subscription;
  SeatLifecycleState _lifecycle = SeatLifecycleState.created;
  ConnectionState _connection = ConnectionState.idle;
  TurnState _turn = TurnState.idle;
  PromptReceipt? _activeDelivery;
  int _generation = 0;
  String? _error;
  bool _disposed = false;

  Stream<SeatSnapshot> get snapshots => _snapshots.stream;

  SeatSnapshot get snapshot => SeatSnapshot(
    seat: _seat,
    binding: _binding,
    lifecycle: _lifecycle,
    connection: _connection,
    turn: _turn,
    activeDelivery: _activeDelivery,
    generation: _generation,
    error: _error,
  );

  Future<void> start() async {
    _assertNotTerminal();
    _lifecycle = reduceSeatLifecycle(_lifecycle, SeatStagingStarted());
    _publish();
    _lifecycle = reduceSeatLifecycle(_lifecycle, SeatStartRequested());
    _connection = reduceConnection(_connection, ConnectionRequested());
    _publish();

    try {
      await _openChannel();
    } on Object catch (error, stackTrace) {
      _lifecycle = reduceSeatLifecycle(_lifecycle, SeatFailed());
      _connection = reduceConnection(_connection, ConnectionFailed());
      _error = error.toString();
      _failActiveDeliveries();
      _publish();
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  // The completer is registered and `queued` published synchronously (before
  // the first await) so callers can observe the queued delivery immediately;
  // a new delivery also resets a terminal turn before the tail is scheduled.
  Future<PromptReceipt> submitPrompt(PromptRequest request) async {
    _assertReady();
    if (request.seat != _seat) {
      throw ArgumentError.value(request.seat, 'seat', 'does not match runtime');
    }
    final key = request.idempotencyKey.trim().isEmpty
        ? _idGenerator()
        : request.idempotencyKey;
    final existing = _deliveryCompleters[key];
    if (existing != null) {
      if (_promptTexts[key] != request.text) {
        throw StateError('idempotency key $key already has different text');
      }
      return existing.future;
    }

    if (_turn == TurnState.completed ||
        _turn == TurnState.cancelled ||
        _turn == TurnState.failed) {
      _turn = reduceTurn(_turn, TurnReset());
    }

    final completer = Completer<PromptReceipt>();
    _deliveryCompleters[key] = completer;
    _promptTexts[key] = request.text;
    _setDelivery(
      PromptReceipt(deliveryId: key, state: PromptDeliveryState.queued),
    );

    final previous = _tails[_seat] ?? Future<void>.value();
    final done = previous.then((_) => _submit(key, request.text, completer));
    _tails[_seat] = done.then<void>((_) {}, onError: (Object _) {});
    return done;
  }

  Future<PromptReceipt> _submit(
    String deliveryId,
    String text,
    Completer<PromptReceipt> completer,
  ) async {
    try {
      final channel = _channel;
      if (channel == null) throw StateError('seat channel is not open');
      final result = await channel.submit(
        SeatSubmission(deliveryId: deliveryId, text: text),
      );
      final event = switch (result.status) {
        SeatSubmissionStatus.submitted => DeliverySubmitted(),
        SeatSubmissionStatus.unknown => DeliveryUnknown(),
        SeatSubmissionStatus.failed => DeliveryFailed(),
      };
      _advanceDelivery(
        deliveryId,
        event,
        nativeRequestId: result.nativeRequestId,
        message: result.message,
      );
      _publish();
    } on Object catch (error) {
      _advanceDelivery(deliveryId, DeliveryFailed(), message: error.toString());
      _publish();
    }
    return completer.future;
  }

  Future<void> cancel(PromptReceipt receipt) async {
    _assertReady();
    if (receipt.state.isTerminal) return;
    final channel = _channel;
    if (channel == null) throw StateError('seat channel is not open');
    _turn = reduceTurn(_turn, TurnCancelRequested());
    _publish();
    await channel.cancel(SeatCancelRequest(deliveryId: receipt.deliveryId));
  }

  Future<void> respond(SeatInteractionResponse response) async {
    _assertReady();
    final channel = _channel;
    if (channel == null) throw StateError('seat channel is not open');
    await channel.respond(response);
  }

  Future<void> reconnect() async {
    if (_disposed ||
        _lifecycle == SeatLifecycleState.ended ||
        _lifecycle == SeatLifecycleState.failed) {
      return;
    }
    if (_connection != ConnectionState.reconnecting) {
      _connection = reduceConnection(_connection, ReconnectRequested());
    }
    _publish();
    await _closeChannel();
    try {
      await _openChannel();
    } on Object catch (error) {
      _connection = reduceConnection(_connection, ConnectionFailed());
      _error = error.toString();
      _failActiveDeliveries();
      _publish();
    }
  }

  Future<void> close() async {
    if (_disposed || _lifecycle == SeatLifecycleState.disposed) return;
    _generation++;
    if (_lifecycle == SeatLifecycleState.created ||
        _lifecycle == SeatLifecycleState.staging ||
        _lifecycle == SeatLifecycleState.starting ||
        _lifecycle == SeatLifecycleState.ready) {
      _lifecycle = reduceSeatLifecycle(_lifecycle, SeatEnded());
    }
    if (_connection != ConnectionState.closed) {
      _connection = reduceConnection(_connection, ConnectionClosed());
    }
    await _closeChannel();
    _failActiveDeliveries();
    _publish();
  }

  Future<void> dispose() async {
    if (_disposed) return;
    await close();
    _lifecycle = reduceSeatLifecycle(_lifecycle, SeatDisposed());
    _disposed = true;
    _publish();
    await _snapshots.close();
  }

  Future<void> _openChannel() async {
    final generation = ++_generation;
    final channel = await connector.connect(_binding);
    if (_disposed || generation != _generation) {
      await channel.close();
      return;
    }
    _channel = channel;
    _subscription = channel.signals.listen(
      (signal) => _onSignal(signal, generation),
      onError: (Object error, StackTrace stackTrace) {
        if (generation != _generation) return;
        logger.error(
          'seat channel error',
          error: error,
          stackTrace: stackTrace,
        );
      },
    );
  }

  void _onSignal(SeatSignal signal, int generation) {
    if (generation != _generation || _disposed) return;
    switch (signal) {
      case SeatReadySignal():
        if (_lifecycle != SeatLifecycleState.ready) {
          _lifecycle = reduceSeatLifecycle(_lifecycle, SeatReady());
        }
        if (_connection != ConnectionState.up) {
          _connection = reduceConnection(_connection, ConnectionEstablished());
        }
        if (_turn == TurnState.completed ||
            _turn == TurnState.cancelled ||
            _turn == TurnState.failed) {
          _turn = reduceTurn(_turn, TurnReset());
        }
        _binding = _binding.copyWith(nativeSession: signal.nativeSession);
        _error = null;
        _publish();
      case PromptAcknowledgedSignal():
        _advanceDelivery(
          signal.deliveryId,
          DeliveryAcknowledged(),
          nativeRequestId: signal.nativeRequestId,
        );
        _publish();
      // Turn signals are guarded symmetrically: ignore unknown delivery ids,
      // and only reduce the turn from the state that legally accepts the event.
      case TurnStartedSignal():
        if (!_receipts.containsKey(signal.deliveryId)) return;
        _advanceDelivery(signal.deliveryId, DeliveryRunning());
        if (_turn == TurnState.idle) {
          _turn = reduceTurn(_turn, TurnStarted());
        }
        _publish();
      case TurnCompletedSignal():
        if (!_receipts.containsKey(signal.deliveryId)) return;
        _advanceDelivery(signal.deliveryId, DeliveryCompleted());
        if (_isTurnActive()) {
          _turn = reduceTurn(_turn, TurnCompleted());
        }
        _publish();
      case TurnCancelledSignal():
        if (!_receipts.containsKey(signal.deliveryId)) return;
        _advanceDelivery(signal.deliveryId, DeliveryCompleted());
        if (_turn == TurnState.cancelling) {
          _turn = reduceTurn(_turn, TurnCancelled());
        }
        _publish();
      case TurnFailedSignal():
        if (!_receipts.containsKey(signal.deliveryId)) return;
        _advanceDelivery(
          signal.deliveryId,
          DeliveryFailed(),
          message: signal.message,
        );
        if (_isTurnActive()) {
          _turn = reduceTurn(_turn, TurnFailed());
        }
        _error = signal.message;
        _publish();
      case TurnWaitingInputSignal():
        if (!_receipts.containsKey(signal.deliveryId)) return;
        if (_turn == TurnState.running) {
          _turn = reduceTurn(_turn, TurnWaitingInput());
        }
        _publish();
      case AuthRequiredSignal():
        unawaited(_recoverAuth(signal.message));
      case ConnectionLostSignal():
        _connection = reduceConnection(_connection, ConnectionDown());
        _error = signal.message;
        _publish();
        unawaited(reconnect());
      case SeatClosedSignal():
        if (_lifecycle != SeatLifecycleState.ended &&
            _lifecycle != SeatLifecycleState.failed) {
          _lifecycle = reduceSeatLifecycle(_lifecycle, SeatEnded());
          _connection = reduceConnection(_connection, ConnectionClosed());
          _failActiveDeliveries();
          _publish();
        }
    }
  }

  bool _isTurnActive() =>
      _turn == TurnState.running ||
      _turn == TurnState.waitingInput ||
      _turn == TurnState.cancelling;

  void _advanceDelivery(
    String deliveryId,
    DeliveryEvent event, {
    String? nativeRequestId,
    String? message,
  }) {
    final current = _receipts[deliveryId];
    if (current == null || current.state.isTerminal) return;
    _setDelivery(
      PromptReceipt(
        deliveryId: deliveryId,
        state: reduceDelivery(current.state, event),
        nativeRequestId: nativeRequestId ?? current.nativeRequestId,
        message: message ?? current.message,
      ),
    );
  }

  void _setDelivery(PromptReceipt receipt) {
    _receipts[receipt.deliveryId] = receipt;
    _activeDelivery = receipt;
    if (receipt.state.isTerminal) {
      final completer = _deliveryCompleters[receipt.deliveryId];
      if (completer != null && !completer.isCompleted) {
        completer.complete(receipt);
      }
    }
  }

  void _failActiveDeliveries() {
    for (final receipt in _receipts.values) {
      if (receipt.state.isTerminal) continue;
      final event = receipt.state == PromptDeliveryState.queued
          ? DeliveryFailed()
          : DeliveryUnknown();
      _setDelivery(
        PromptReceipt(
          deliveryId: receipt.deliveryId,
          state: reduceDelivery(receipt.state, event),
          nativeRequestId: receipt.nativeRequestId,
          message: 'seat closed before delivery completed',
        ),
      );
    }
  }

  Future<void> _recoverAuth(String reason) async {
    _connection = reduceConnection(_connection, ReconnectRequested());
    _error = reason;
    _publish();
    final outcome = await recovery.recover(
      binding: _binding,
      seatKey: '${_seat.sessionId}/${_seat.memberId}',
      reason: reason,
    );
    switch (outcome) {
      case SeatRecoveryOutcome.recovered:
        await reconnect();
      case SeatRecoveryOutcome.needsUserAction:
        _lifecycle = reduceSeatLifecycle(_lifecycle, SeatEnded());
        _connection = reduceConnection(_connection, ConnectionClosed());
        await _closeChannel();
        _failActiveDeliveries();
        _publish();
      case SeatRecoveryOutcome.failed:
        _lifecycle = reduceSeatLifecycle(_lifecycle, SeatFailed());
        _connection = reduceConnection(_connection, ConnectionFailed());
        await _closeChannel();
        _failActiveDeliveries();
        _publish();
    }
  }

  Future<void> _closeChannel() async {
    await _subscription?.cancel();
    _subscription = null;
    final channel = _channel;
    _channel = null;
    if (channel != null) await channel.close();
  }

  void _assertNotTerminal() {
    if (_disposed ||
        _lifecycle == SeatLifecycleState.ended ||
        _lifecycle == SeatLifecycleState.failed ||
        _lifecycle == SeatLifecycleState.disposed) {
      throw StateError('seat runtime is terminal: $_lifecycle');
    }
  }

  void _assertReady() {
    if (_lifecycle != SeatLifecycleState.ready ||
        (_connection != ConnectionState.up &&
            _connection != ConnectionState.degraded)) {
      throw StateError(
        'seat runtime is not ready: $_lifecycle/$_connection',
      );
    }
  }

  void _publish() {
    if (!_snapshots.isClosed) _snapshots.add(snapshot);
  }
}

extension _SeatBindingCopy on SeatBinding {
  SeatBinding copyWith({NativeSessionHandle? nativeSession}) => SeatBinding(
    agentId: agentId,
    environment: environment,
    workTarget: workTarget,
    protocol: protocol,
    transport: transport,
    launchPlanDigest: launchPlanDigest,
    securityPolicy: securityPolicy,
    nativeSession: nativeSession ?? this.nativeSession,
  );
}
```

> 实现说明：`SeatBinding` 在 Task 2 是不可变值；`SeatRuntime` 收到 ready signal 后通过私有 copy helper 生成新的 binding 快照。后续 plan 可将 `copyWith` 提升为公共 API。

- [ ] **Step 4: 更新 barrel**

```dart
export 'src/seat_runtime.dart';
```

- [ ] **Step 5: 运行测试并通过**

```bash
cd client/packages/teampilot-agent-runtime && dart format lib test
cd client/packages/teampilot-agent-runtime && dart analyze
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-runtime test/seat_runtime_test.dart
```

Expected: analyze 0 error；`All tests passed!`，9 个测试通过（含 fix round 新增的 turn reset、stale generation、reconnect retry 三个回归测试）。

- [ ] **Step 6: 提交**

```bash
git add client/packages/teampilot-agent-runtime
git commit -m "feat(agent-runtime): add single-owner seat runtime"
```

---

### Task 6: SeatRuntimeSupervisor 与 AgentRuntime

**Files:**
- Create: `client/packages/teampilot-agent-runtime/lib/src/seat_runtime_supervisor.dart`
- Create: `client/packages/teampilot-agent-runtime/lib/src/agent_runtime.dart`
- Create: `client/packages/teampilot-agent-runtime/test/seat_runtime_supervisor_test.dart`
- Create: `client/packages/teampilot-agent-runtime/test/agent_runtime_test.dart`
- Modify: `client/packages/teampilot-agent-runtime/lib/teampilot_agent_runtime.dart`

**Interfaces:**
- Consumes: kernel `AgentRegistry`、`AgentHostServices`；Task 5 `SeatRuntime`。
- Produces:
  - `final class SeatRuntimeSupervisor`
  - `SeatRuntime open(SeatBinding, SeatRef)`
  - `SeatRuntime? get(SeatRef)`
  - `Future<void> close(SeatRef)`
  - `Future<void> closeSession(String sessionId)`
  - `Future<void> dispose()`
  - `final class AgentRuntime`
  - `SeatRuntime createSeat(SeatBinding, SeatRef)`
  - `SeatRuntime? seat(SeatRef)`
  - `Future<void> closeSeat(SeatRef)`
  - `Future<void> closeSession(String sessionId)`
  - `Future<void> dispose()`

- [ ] **Step 1: 写失败测试**

```dart
import 'dart:async';

import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';
import 'package:test/test.dart';

void main() {
  test('supervisor reuses a live seat and replaces an ended seat', () async {
    final supervisor = _supervisor();
    final first = supervisor.open(_binding, _seat);

    expect(supervisor.get(_seat), same(first));
    await first.close();

    final second = supervisor.open(_binding, _seat);
    expect(second, isNot(same(first)));
    expect(supervisor.get(_seat), same(second));
    await supervisor.dispose();
  });

  test('close disposes the seat and removes it from the supervisor', () async {
    final supervisor = _supervisor();
    final seat = supervisor.open(_binding, _seat);

    await supervisor.close(_seat);

    expect(seat.snapshot.lifecycle, SeatLifecycleState.disposed);
    expect(supervisor.get(_seat), isNull);
    await supervisor.dispose();
  });

  test('open rejects a different binding for an existing seat', () {
    final supervisor = _supervisor();
    final first = supervisor.open(_binding, _seat);
    final different = SeatBinding(
      agentId: _binding.agentId,
      environment: _binding.environment,
      workTarget: _binding.workTarget,
      protocol: _binding.protocol,
      transport: _binding.transport,
      launchPlanDigest: 'other-digest',
      securityPolicy: _binding.securityPolicy,
    );

    expect(
      () => supervisor.open(different, _seat),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          contains('different binding'),
        ),
      ),
    );
    expect(supervisor.get(_seat), same(first));
  });

  test('terminal seat can be reopened with a different binding', () async {
    final supervisor = _supervisor();
    final first = supervisor.open(_binding, _seat);
    await first.close();

    final rebind = SeatBinding(
      agentId: _binding.agentId,
      environment: _binding.environment,
      workTarget: _binding.workTarget,
      protocol: _binding.protocol,
      transport: _binding.transport,
      launchPlanDigest: 'rebind-digest',
      securityPolicy: _binding.securityPolicy,
    );
    final second = supervisor.open(rebind, _seat);

    expect(second, isNot(same(first)));
    expect(supervisor.get(_seat), same(second));
    expect(second.snapshot.binding, rebind);
    expect(second.snapshot.binding.launchPlanDigest, 'rebind-digest');
    await supervisor.dispose();
  });

  test('replacement dispose errors are logged', () async {
    final connector = _ThrowingCloseConnector();
    final logger = _RecordingLogger();
    final supervisor = SeatRuntimeSupervisor(
      connector: connector,
      recovery: _FakeRecovery(),
      logger: logger,
      idGenerator: _IdGenerator().call,
    );
    final first = supervisor.open(_binding, _seat);
    await first.start();

    // End without closing the channel, so replacing the seat must dispose it
    // and the channel close (which fails) must be reported through the logger.
    connector.channel.controller.add(const SeatClosedSignal());
    await Future<void>.delayed(Duration.zero);

    final second = supervisor.open(_binding, _seat);
    expect(second, isNot(same(first)));
    await Future<void>.delayed(Duration.zero);

    expect(logger.errors, hasLength(1));
    expect(logger.errors.single, contains('dispose'));
    await supervisor.dispose();
  });

  test('closeSession closes every member seat', () async {
    final supervisor = _supervisor();
    final a = supervisor.open(
      _binding,
      const SeatRef(sessionId: 's', memberId: 'a'),
    );
    final b = supervisor.open(
      _binding,
      const SeatRef(sessionId: 's', memberId: 'b'),
    );

    await supervisor.closeSession('s');

    expect(a.snapshot.lifecycle, SeatLifecycleState.disposed);
    expect(b.snapshot.lifecycle, SeatLifecycleState.disposed);
    expect(supervisor.get(const SeatRef(sessionId: 's', memberId: 'a')), isNull);
    await supervisor.dispose();
  });

  test('agent runtimes isolate seat maps and services', () async {
    final a = _runtime('a');
    final b = _runtime('b');
    final seatA = a.createSeat(_binding, _seat);

    expect(a.seat(_seat), same(seatA));
    expect(b.seat(_seat), isNull);

    await a.dispose();
    expect(seatA.snapshot.lifecycle, SeatLifecycleState.disposed);
    expect(b.seat(_seat), isNull);
    await b.dispose();
  });
}

final _seat = SeatRef(sessionId: 's', memberId: 'm');

final _binding = SeatBinding(
  agentId: const AgentId('fake'),
  environment: const EnvironmentRevision(planeId: 'home', revision: 1),
  workTarget: const WorkTargetRef(id: 'local'),
  protocol: AgentProtocol.acp,
  transport: ExecutionTransport.localPipe,
  launchPlanDigest: 'digest',
  securityPolicy: LaunchSecurityPolicy.fullAccess,
);

SeatRuntimeSupervisor _supervisor() {
  final idGenerator = _IdGenerator();
  return SeatRuntimeSupervisor(
    connector: _FakeConnector(),
    recovery: _FakeRecovery(),
    logger: _FakeLogger(),
    idGenerator: idGenerator.call,
  );
}

AgentRuntime _runtime(String id) {
  final idGenerator = _IdGenerator();
  return AgentRuntime(
    registry: _registry(id),
    services: _FakeServices(),
    connector: _FakeConnector(),
    recovery: _FakeRecovery(),
    logger: _FakeLogger(),
    idGenerator: idGenerator.call,
  );
}

AgentRegistry _registry(String id) {
  final descriptor = _FakeDescriptor(AgentId(id));
  return AgentRegistry.fromDescriptors(
    // The shared binding names AgentId('fake'); register it alongside this
    // runtime's flavor id so createSeat's registry gate accepts the binding.
    [descriptor, _FakeDescriptor(const AgentId('fake'))],
    context: AgentBuildContext(
      services: _FakeServices(),
      environment: const EnvironmentRevision(planeId: 'home', revision: 1),
    ),
  );
}

final class _FakeServices implements AgentHostServices {}

final class _FakeDescriptor implements AgentDescriptor {
  _FakeDescriptor(this.id);

  @override
  final AgentId id;

  @override
  AgentManifest get manifest => AgentManifest(
    engineId: 'fake-engine',
    flavorId: id.value,
    supportedAgentVersions: {'1.0.0'},
    supportedProtocols: {AgentProtocol.acp},
    supportedTransports: {ExecutionTransport.localPipe},
    compatibleLaunches: {
      const ProtocolTransportPair(
        protocol: AgentProtocol.acp,
        transport: ExecutionTransport.localPipe,
      ),
    },
    requiredPorts: {_FakeServices},
    capabilities: const [],
    metadata: AgentMetadata(
      displayName: id.value,
      icon: 'fake.svg',
      usageCategory: 'cli',
    ),
  );

  @override
  ExecutablePolicy createExecutablePolicy() => const ExecutablePolicy(
    defaultExecutableName: 'fake',
    preferencesPathKey: 'fake',
    labelKey: 'fake',
  );

  @override
  AgentDefinition createDefinition(AgentBuildContext context) =>
      _FakeDefinition(id, manifest);
}

final class _FakeDefinition implements AgentDefinition {
  const _FakeDefinition(this.id, this.manifest);

  @override
  final AgentId id;
  @override
  final AgentManifest manifest;

  @override
  List<AgentCapability> get capabilities => const [
    _FakeProtocolCapability(),
    _FakeTransportCapability(),
  ];
}

final class _FakeProtocolCapability implements ProtocolCapability {
  const _FakeProtocolCapability();

  @override
  AgentProtocol get protocol => AgentProtocol.acp;
}

final class _FakeTransportCapability implements TransportCapability {
  const _FakeTransportCapability();

  @override
  Set<ProtocolTransportPair> get supportedLaunches => {
    const ProtocolTransportPair(
      protocol: AgentProtocol.acp,
      transport: ExecutionTransport.localPipe,
    ),
  };
}

final class _FakeConnector implements SeatConnector {
  @override
  Future<SeatChannel> connect(SeatBinding binding) async => _FakeChannel();
}

final class _FakeChannel implements SeatChannel {
  final controller = StreamController<SeatSignal>.broadcast();

  @override
  Stream<SeatSignal> get signals => controller.stream;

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

final class _ThrowingCloseConnector implements SeatConnector {
  final channel = _ThrowingCloseChannel();

  @override
  Future<SeatChannel> connect(SeatBinding binding) async => channel;
}

final class _ThrowingCloseChannel implements SeatChannel {
  final controller = StreamController<SeatSignal>.broadcast();
  bool _failNextClose = true;

  @override
  Stream<SeatSignal> get signals => controller.stream;

  @override
  Future<SeatSubmissionResult> submit(SeatSubmission submission) async =>
      const SeatSubmissionResult(status: SeatSubmissionStatus.submitted);

  @override
  Future<void> cancel(SeatCancelRequest request) async {}

  @override
  Future<void> respond(SeatInteractionResponse response) async {}

  @override
  Future<void> close() async {
    if (_failNextClose) {
      _failNextClose = false;
      throw StateError('channel close failed');
    }
  }
}

final class _RecordingLogger implements AgentRuntimeLogger {
  final errors = <String>[];

  @override
  void error(String message, {Object? error, StackTrace? stackTrace}) {
    errors.add(message);
  }

  @override
  void warning(String message, {Object? error, StackTrace? stackTrace}) {}
}

final class _FakeRecovery implements SeatRecoveryHandler {
  @override
  Future<SeatRecoveryOutcome> recover({
    required SeatBinding binding,
    required String seatKey,
    required String reason,
  }) async => SeatRecoveryOutcome.recovered;
}

final class _FakeLogger implements AgentRuntimeLogger {
  @override
  void error(String message, {Object? error, StackTrace? stackTrace}) {}

  @override
  void warning(String message, {Object? error, StackTrace? stackTrace}) {}
}

final class _IdGenerator {
  int _value = 0;

  String call() => 'generated-${++_value}';
}
```

- [ ] **Step 2: 运行测试确认失败**

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-runtime test/seat_runtime_supervisor_test.dart test/agent_runtime_test.dart
```

Expected: FAIL，`SeatRuntimeSupervisor`、runtime 包 `AgentRuntime` 未定义。

- [ ] **Step 3: 实现 Supervisor**

`lib/src/seat_runtime_supervisor.dart`：

```dart
import 'dart:async';

import 'runtime_ports.dart';
import 'seat_binding.dart';
import 'seat_ref.dart';
import 'seat_runtime.dart';
import 'seat_state.dart';

final class SeatRuntimeSupervisor {
  SeatRuntimeSupervisor({
    required this.connector,
    required this.recovery,
    required this.logger,
    required String Function() idGenerator,
  }) : _idGenerator = idGenerator;

  final SeatConnector connector;
  final SeatRecoveryHandler recovery;
  final AgentRuntimeLogger logger;
  final String Function() _idGenerator;
  final _seats = <SeatRef, SeatRuntime>{};

  /// Binding supplied when each seat was opened. Kept separately because a
  /// live [SeatRuntime] may add a discovered native session to its own binding.
  final _openedBindings = <SeatRef, SeatBinding>{};
  bool _disposed = false;

  SeatRuntime? get(SeatRef seat) => _seats[seat];

  SeatRuntime open(SeatBinding binding, SeatRef seat) {
    if (_disposed) throw StateError('supervisor is disposed');
    final existing = _seats[seat];
    if (existing != null) {
      if (_isReusable(existing)) {
        if (_openedBindings[seat] != binding) {
          throw StateError(
            'seat ${seat.sessionId}/${seat.memberId} is already bound to '
            'a different binding',
          );
        }
        return existing;
      }
      unawaited(
        existing.dispose().catchError((Object error, StackTrace stackTrace) {
          logger.error(
            'failed to dispose replaced seat runtime',
            error: error,
            stackTrace: stackTrace,
          );
        }),
      );
    }
    final runtime = SeatRuntime(
      binding: binding,
      seat: seat,
      connector: connector,
      recovery: recovery,
      logger: logger,
      idGenerator: _idGenerator,
    );
    _seats[seat] = runtime;
    _openedBindings[seat] = binding;
    return runtime;
  }

  Future<void> close(SeatRef seat) async {
    final runtime = _seats.remove(seat);
    _openedBindings.remove(seat);
    if (runtime != null) await runtime.dispose();
  }

  Future<void> closeSession(String sessionId) async {
    final seats = _seats.entries
        .where((entry) => entry.key.sessionId == sessionId)
        .map((entry) => entry.key)
        .toList(growable: false);
    await Future.wait(seats.map(close));
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    final runtimes = _seats.values.toList(growable: false);
    _seats.clear();
    _openedBindings.clear();
    await Future.wait(runtimes.map((runtime) => runtime.dispose()));
  }

  bool _isReusable(SeatRuntime runtime) =>
      runtime.snapshot.lifecycle != SeatLifecycleState.ended &&
      runtime.snapshot.lifecycle != SeatLifecycleState.failed &&
      runtime.snapshot.lifecycle != SeatLifecycleState.disposed;
}
```

- [ ] **Step 4: 实现 AgentRuntime**

`lib/src/agent_runtime.dart`：

```dart
import 'dart:async';

import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

import 'runtime_ports.dart';
import 'seat_binding.dart';
import 'seat_ref.dart';
import 'seat_runtime.dart';
import 'seat_runtime_supervisor.dart';

final class AgentRuntime {
  AgentRuntime({
    required this.registry,
    required this.services,
    required this.connector,
    required this.recovery,
    required this.logger,
    required String Function() idGenerator,
  }) : _supervisor = SeatRuntimeSupervisor(
         connector: connector,
         recovery: recovery,
         logger: logger,
         idGenerator: idGenerator,
       );

  final AgentRegistry registry;
  final AgentHostServices services;
  final SeatConnector connector;
  final SeatRecoveryHandler recovery;
  final AgentRuntimeLogger logger;
  final SeatRuntimeSupervisor _supervisor;
  bool _disposed = false;

  SeatRuntime? seat(SeatRef seat) => _supervisor.get(seat);

  SeatRuntime createSeat(SeatBinding binding, SeatRef seat) {
    if (_disposed) throw StateError('agent runtime is disposed');
    registry.require(binding.agentId);
    return _supervisor.open(binding, seat);
  }

  Future<void> closeSeat(SeatRef seat) => _supervisor.close(seat);

  Future<void> closeSession(String sessionId) =>
      _supervisor.closeSession(sessionId);

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _supervisor.dispose();
  }
}
```

- [ ] **Step 5: 更新 barrel**

```dart
export 'src/agent_runtime.dart';
export 'src/seat_runtime_supervisor.dart';
```

- [ ] **Step 6: 运行测试并通过**

```bash
cd client/packages/teampilot-agent-runtime && dart format lib test
cd client/packages/teampilot-agent-runtime && dart analyze
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-runtime test/seat_runtime_supervisor_test.dart test/agent_runtime_test.dart
```

Expected: analyze 0 error；`All tests passed!`，7 个测试通过（含 fix round 新增的 dispose-on-close、live binding guard、terminal rebind、replacement dispose logging 四个回归测试）。

- [ ] **Step 7: 提交**

```bash
git add client/packages/teampilot-agent-runtime
git commit -m "feat(agent-runtime): add seat supervisor and runtime owner"
```

---

### Task 7: 生命周期边界、纯度门禁与最终验证

**Files:**
- Create: `client/packages/teampilot-agent-runtime/test/runtime_purity_test.dart`
- Modify: `client/packages/teampilot-agent-runtime/test/seat_runtime_test.dart`
- Modify: `docs/superpowers/plans/2026-11-25-agent-execution-runtime-program.md`
- Modify: `docs/superpowers/plans/2026-11-25-agent-runtime-core-plan.md`

**Interfaces:**
- Consumes: Plan 2 全部产物。
- Produces: 取消、恢复失败、needsUserAction、runtime dispose 的回归测试与最终执行记录。

- [ ] **Step 1: 追加 SeatRuntime 边界测试**

在 `test/seat_runtime_test.dart` 的 `main()` 中加入：

```dart
  test('cancel moves turn to cancelling then cancelled', () async {
    final harness = _Harness();
    final seat = harness.runtime();
    await harness.start(seat);
    final receipt = seat.submitPrompt(_prompt('d1', 'hello'));
    await Future<void>.delayed(Duration.zero);
    harness.channel.emit(const TurnStartedSignal(deliveryId: 'd1'));

    final current = seat.snapshot.activeDelivery!;
    final cancel = seat.cancel(current);
    expect(seat.snapshot.turn, TurnState.cancelling);
    harness.channel.emit(const TurnCancelledSignal(deliveryId: 'd1'));
    await cancel;
    await receipt;

    expect(seat.snapshot.turn, TurnState.cancelled);
  });

  test('auth needs user action ends the seat', () async {
    final harness = _Harness();
    harness.recovery.outcome = SeatRecoveryOutcome.needsUserAction;
    final seat = harness.runtime();
    await harness.start(seat);

    harness.channel.emit(const AuthRequiredSignal(message: 'login'));
    await Future<void>.delayed(const Duration(milliseconds: 10));

    expect(seat.snapshot.lifecycle, SeatLifecycleState.ended);
  });

  test('auth recovery failure marks the seat failed', () async {
    final harness = _Harness();
    harness.recovery.outcome = SeatRecoveryOutcome.failed;
    final seat = harness.runtime();
    await harness.start(seat);

    harness.channel.emit(const AuthRequiredSignal(message: 'login'));
    await Future<void>.delayed(const Duration(milliseconds: 10));

    expect(seat.snapshot.lifecycle, SeatLifecycleState.failed);
  });

  test('dispose closes channel and releases snapshot stream', () async {
    final harness = _Harness();
    final seat = harness.runtime();
    await harness.start(seat);

    await seat.dispose();

    expect(seat.snapshot.lifecycle, SeatLifecycleState.disposed);
    expect(harness.channel.closeCalls, 1);
    await expectLater(seat.snapshots, emitsDone);
  });
```

在 `_FakeChannel` 中加入：

```dart
  int closeCalls = 0;

  @override
  Future<void> close() async {
    closeCalls++;
  }
```

在 `_FakeRecovery` 中加入：

```dart
  SeatRecoveryOutcome outcome = SeatRecoveryOutcome.recovered;

  @override
  Future<SeatRecoveryOutcome> recover({
    required SeatBinding binding,
    required String seatKey,
    required String reason,
  }) async {
    calls.add(reason);
    return outcome;
  }
```

- [ ] **Step 2: 写纯度门禁**

```dart
import 'dart:io';

import 'package:test/test.dart';

void main() {
  final lib = Directory('lib');

  test('runtime library is pure Dart', () {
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
          r"""(?:import|export)\s+['"](?:package:flutter/|dart:io|package:dartssh2/|package:flutter_pty|package:teampilot/|package:teampilot_agents_bundle/|package:teampilot_agent_(?!kernel/)[^/]+/)""",
        ).hasMatch(source),
        isFalse,
        reason: '${file.path} crosses the pure-Dart runtime boundary',
      );
    }
  });

  test('runtime pubspec has no Flutter or host transport dependencies', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();

    expect(pubspec, isNot(contains('sdk: flutter')));
    expect(pubspec, isNot(contains('dartssh2')));
    expect(pubspec, isNot(contains('flutter_pty')));
    expect(pubspec, isNot(contains('teampilot_agents_bundle')));
  });
}
```

- [ ] **Step 3: 运行 runtime 包全量测试**

```bash
cd client/packages/teampilot-agent-runtime && dart format lib test
cd client/packages/teampilot-agent-runtime && dart analyze
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-runtime
```

Expected: `All tests passed!`；本任务实际累计 34 个测试（1 + 2 + 7 + 2 + 9 + 7 + 4 + 2），其中 Task 3/5/6 的 fix round 增加了 8 个测试，Task 7 增加 6 个（4 个边界测试 + 2 个纯度门禁）。

- [ ] **Step 4: 运行 app analyze 与一次全量 suite**

```bash
cd client && flutter analyze --no-fatal-infos --no-fatal-warnings
cd client && dart run tool/run_tests.dart
```

Expected: app analyze 0 error（允许既有 info/warning）；全量日志包含 `All tests passed!`。必须等待真实结束并读取摘要。

- [ ] **Step 5: 更新 program index**

将 Plan 2 状态改为已完成，并写明 Plan 3 入口：

```markdown
## 当前状态

- Plan 1 已完成：Agent Kernel / Manifest / Registry。
- Plan 2 已完成：Runtime Core / Seat State Machines。
- 下一入口：Plan 3 Protocol / Transport，使用 Plan 2 的 `SeatConnector`、`SeatChannel`、`SeatSignal` 和 `SeatRuntime` 契约。
```

- [ ] **Step 6: 追加真实 Execution Record**

在 `2026-11-25-agent-runtime-core-plan.md` 末尾追加 `## Execution Record`，写入实际日期、Task 1–6 提交 SHA、runtime analyze 退出码、runtime/app/全量测试摘要与测试数、任何抖动和复跑结果。不得保留占位符。

- [ ] **Step 7: 提交验证记录**

```bash
git add docs/superpowers/plans/2026-11-25-agent-execution-runtime-program.md docs/superpowers/plans/2026-11-25-agent-runtime-core-plan.md
git commit -m "docs: record agent runtime core plan verification"
```

Expected: 工作树干净，Plan 3 可基于真实 commit 开始。

---

## Execution Record

- 日期：2026-11-25
- 工作树：`/home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a`（分支 `worktree-cli-agent-packages-1a`，隔离 worktree）
- 执行人：Task 7 子会话（最终验证与计划对齐）

### Task 1–6 实际提交

| Task | 提交 SHA | 主题 |
|---|---|---|
| 1 (plan) | `12e2fa1b3b8818106256ebfea4aee776656b8d57` | docs: plan agent runtime core and seat state machines |
| 2 | `3176ed3f148212dcc84ec8fc85b75d3b71c4b58d` | feat(agent-runtime): add seat binding and lifecycle states |
| 3 | `55831b9a53913e5f430faab5d105d6f299426769` | feat(agent-runtime): add pure seat lifecycle reducers |
| 3 (fix) | `8a7c9d2dc84b7d4539a65193efa71a830232e430` | fix(agent-runtime): allow normal turn completion from running and waitingInput |
| 3 (docs) | `952f7662fa0b67d09f113968294cebfcebc9f3e7` | docs: align runtime plan with normal turn completion |
| 4 | `4f7984a1509b59ce7153db71f83c18db5d6558b8` | feat(agent-runtime): add seat channel and prompt contracts |
| 5 | `564182a77b1ef440ff5961614896bb4681b90e22` | feat(agent-runtime): add single-owner seat runtime |
| 5 (fix) | `cbac1052e11e0f1d181b520b90a3826578c100c5` | fix(agent-runtime): harden seat generation, turn reset, and reconnect retry |
| 6 | `50fd370765209c05af6416c7471e88ba2886099d` | feat(agent-runtime): add seat supervisor and runtime owner |
| 6 (fix 1) | `bf7b98ee478d725496c64a47c248e649fa7f97ee` | fix(agent-runtime): dispose closed seats and guard binding replacement |
| 6 (fix 2) | `980886db9e49b0effdab1eec7050eccc79f9f742` | fix(agent-runtime): allow terminal seat rebind with new binding |
| 7 (tests) | `089d6595e82b6ed6ddc8f67867bda4bb0e0fa1d0` | test(agent-runtime): add lifecycle boundary and purity gate tests |
| 7 (docs) | `137535848183a35c3cfb7d1d5f71072a4f309866` | docs: record agent runtime core plan verification |
| final review fix | `72b991c14938671afb581f4ef66a871cab2fdae0` | fix(agent-runtime): harden seat signal idempotency and lifecycle finalization |

### Task 7 验证命令与真实结果

```bash
cd client/packages/teampilot-agent-runtime && dart format lib test
# Formatted 22 files (0 changed) in 0.02 seconds.
# EXIT=0
```

```bash
cd client/packages/teampilot-agent-runtime && dart analyze
# Analyzing teampilot-agent-runtime...
# No issues found!
# ANALYZE_EXIT=0
```

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-runtime
# 00:00 +45: All tests passed!
# EXIT_STATUS=0
```

runtime 包共 **45** 个测试通过（不是计划中修正前的 26 个预估值）：
`runtime_package_test.dart` 1 + `seat_binding_test.dart` 2 + `seat_reducer_test.dart` 7 +
`runtime_contracts_test.dart` 2 + `seat_runtime_test.dart` 24 + `seat_runtime_supervisor_test.dart` 6 +
`agent_runtime_test.dart` 1 + `runtime_purity_test.dart` 2。
其中 Task 3/5/6 的 fix round 增加 8 个，Task 7 增加 6 个（4 个生命周期边界 + 2 个纯度门禁），
最终 whole-branch review fix wave 增加 11 个幂等/竞态/生命周期回归测试。

```bash
cd client && flutter analyze --no-fatal-infos --no-fatal-warnings
# 528 issues found. (ran in 8.9s)
# ANALYZE_EXIT=0
# 0 error / 116 warning / 412 info，均为既有噪声，未做无关修复。
```

```bash
cd client && dart run tool/run_tests.dart
# 09:58 +12974 ~2: All tests passed!
# EXIT_STATUS=0
```

全量 suite 只运行一次，等待真实结束并读取到 `All tests passed!` 摘要：12974 通过、2 skipped、0 失败。
该次全量运行后的唯一产品代码变更是纯 Dart `teampilot-agent-runtime` 包的最终 review fix；app 尚未依赖该包，
因此全量 app suite 不受影响。最终 fix 后重新运行 runtime 包 45/45 与 `dart analyze`，均为一次通过。

### 最终 Whole-Branch Review

- 初审发现 5 个 Important 并发/恢复问题与 2 个相关边界问题；一次性 fix wave 全部处理。
- scoped re-review：7/7 findings ADDRESSED，无新增 Critical/Important breakage。
- 最终 runtime 包：45/45 `All tests passed!`；`dart analyze`：`No issues found!`。
- 计划中的 Task 5/6 代码片段保留为主干示意；最终幂等信号、恢复 generation guard、dispose finalization 与 cancel guard 以提交 `72b991c14` 为准。

### 抖动与复跑

- 本次没有遇到抖动或失败测试，因此没有复跑；runtime 包与全量 suite 各运行一次且均为一次通过。
- `dart pub get`（由 wrapper 对 path package 自动执行）输出 equatable/lints 有新版本但受约束限制，属于既有信息，不影响退出码。
- app analyze 的 528 条 info/warning 为仓库既有噪声，按约束不做无关清理；0 error 满足出口标准。
