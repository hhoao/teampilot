# Protocol / Transport Contracts Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 建立纯 Dart `teampilot-agent-contracts`，把 runtime 端口下沉为稳定契约，并实现 `ByteChannel → ProtocolDriver → SeatChannel` 的组合 seam 与可测试的 local pipe transport。

**Architecture:** Plan 2 的 `teampilot-agent-runtime` 当前自行定义 `SeatConnector`、`SeatChannel`、signal 和 prompt 类型。本计划把这些类型迁到 `teampilot-agent-contracts`，runtime 改为依赖 contracts；随后在 contracts 中增加 transport/protocol 分层和 `CompositeSeatConnector`。具体 ACP/TUI/headless driver 不在本计划实现。

**Tech Stack:** Dart 3.8.1、`package:test`、`equatable`、`meta`。

## Global Constraints

- 执行根：`/home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a`。
- 不保留源代码兼容 API；不创建 re-export facade、alias 或 fallback。
- `teampilot-agent-contracts` 必须纯 Dart：禁止 Flutter、dartssh2、PTY、app、bundle 或具体 agent 包依赖。
- `teampilot-agent-runtime` 只依赖 kernel/common/contracts，不依赖 host transport 实现。
- 不引入运行时插件加载、反射或动态 classpath 扫描。
- 禁止直接运行 `flutter test`；包测试统一使用 `cd client && dart run tool/run_tests.dart --package <package>`。
- 测试通过标准读取 runner 的 `All tests passed!` 摘要，不只信任退出码。
- 每个 Task 独立提交；提交前运行 `dart format`、`dart analyze` 和对应定向测试。
- 不使用 `print`；诊断通过注入 logger。
- `ByteChannel` 不知道 AgentId；`ProtocolDriver` 不知道 SSH/PTY；`CompositeSeatConnector` 是唯一组合点。
- 最终全量验证只运行一次：`cd client && dart run tool/run_tests.dart`。

---

## File Structure

```text
client/packages/teampilot-agent-contracts/
  pubspec.yaml
  analysis_options.yaml
  lib/
    teampilot_agent_contracts.dart
    src/
      runtime_error.dart
      runtime_ports.dart
      seat_signal.dart
      prompt.dart
      transport_launch_spec.dart
      byte_channel.dart
      process_starter.dart
      byte_transport.dart
      protocol_driver.dart
      protocol_session_context.dart
      seat_launch_spec_resolver.dart
      composite_seat_connector.dart
  test/
    contracts_package_test.dart
    byte_channel_test.dart
    local_pipe_transport_test.dart
    composite_seat_connector_test.dart
    contracts_purity_test.dart

client/packages/teampilot-agent-runtime/
  pubspec.yaml
  lib/teampilot_agent_runtime.dart
  lib/src/seat_runtime.dart
  test/seat_runtime_test.dart
  test/seat_runtime_supervisor_test.dart
  test/agent_runtime_test.dart
  test/runtime_contracts_test.dart

.github/workflows/client-verify.yml
docs/superpowers/plans/2026-11-25-agent-execution-runtime-program.md
```

职责：

- contracts：runtime 与 protocol/transport 之间的稳定类型和窄端口。
- runtime：状态机与 SeatRuntime 行为，不包含字节通道或进程实现。
- `CompositeSeatConnector`：解析 launch spec、打开 transport、attach protocol driver。
- `LocalPipeTransport`：通过注入 `ProcessStarter` 运行本地非 PTY 进程；app 后续提供 `dart:io` 实现。

---

### Task 1: 创建 contracts 包与 CI 入口

**Files:**
- Create: `client/packages/teampilot-agent-contracts/pubspec.yaml`
- Create: `client/packages/teampilot-agent-contracts/analysis_options.yaml`
- Create: `client/packages/teampilot-agent-contracts/lib/teampilot_agent_contracts.dart`
- Create: `client/packages/teampilot-agent-contracts/test/contracts_package_test.dart`
- Modify: `.github/workflows/client-verify.yml:138-154`

**Interfaces:**
- Consumes: kernel `AgentId`。
- Produces: package `teampilot_agent_contracts`，barrel 暂时只导出 `AgentId`。

- [ ] **Step 1: 创建 pubspec**

```yaml
name: teampilot_agent_contracts
description: Pure-Dart runtime, protocol, and transport contracts for TeamPilot agents.
version: 0.1.0
publish_to: none

environment:
  sdk: ^3.8.1

dependencies:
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
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:test/test.dart';

void main() {
  test('contracts exports the canonical AgentId', () {
    const id = AgentId('fake');
    expect(id.value, 'fake');
    expect(id.isValid, isTrue);
  });
}
```

- [ ] **Step 5: 解析依赖并运行测试**

```bash
cd client/packages/teampilot-agent-contracts && dart pub get
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-contracts test/contracts_package_test.dart
```

Expected: `All tests passed!`，1 个测试通过。

- [ ] **Step 6: 加入 CI**

在 `Agent package tests` 中 runtime 后新增：

```yaml
          dart run tool/run_tests.dart --package packages/teampilot-agent-contracts
```

在 `Agent runtime analyze` 后新增：

```yaml
      - name: Agent contracts analyze
        working-directory: client/packages/teampilot-agent-contracts
        run: |
          dart pub get
          dart analyze
```

- [ ] **Step 7: 格式化、分析、提交**

```bash
cd client/packages/teampilot-agent-contracts && dart format lib test
cd client/packages/teampilot-agent-contracts && dart analyze
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-contracts test/contracts_package_test.dart
git add client/packages/teampilot-agent-contracts .github/workflows/client-verify.yml
git commit -m "feat(agent-contracts): scaffold pure Dart contract package"
```

Expected: analyze 0 error；测试摘要 `All tests passed!`。

---

### Task 2: 下沉 runtime 端口、signal 与 prompt 契约

**Files:**
- Create: `client/packages/teampilot-agent-contracts/lib/src/runtime_error.dart`
- Create: `client/packages/teampilot-agent-contracts/lib/src/runtime_ports.dart`
- Create: `client/packages/teampilot-agent-contracts/lib/src/seat_signal.dart`
- Create: `client/packages/teampilot-agent-contracts/lib/src/prompt.dart`
- Create: `client/packages/teampilot-agent-contracts/lib/src/seat_binding.dart`
- Delete: `client/packages/teampilot-agent-runtime/lib/src/runtime_error.dart`
- Delete: `client/packages/teampilot-agent-runtime/lib/src/runtime_ports.dart`
- Delete: `client/packages/teampilot-agent-runtime/lib/src/seat_signal.dart`
- Delete: `client/packages/teampilot-agent-runtime/lib/src/prompt.dart`
- Delete: `client/packages/teampilot-agent-runtime/lib/src/seat_binding.dart`
- Modify: `client/packages/teampilot-agent-runtime/pubspec.yaml`
- Modify: `client/packages/teampilot-agent-runtime/lib/teampilot_agent_runtime.dart`
- Modify: `client/packages/teampilot-agent-runtime/lib/src/seat_runtime.dart`
- Modify: `client/packages/teampilot-agent-runtime/lib/src/seat_runtime_supervisor.dart`
- Modify: `client/packages/teampilot-agent-runtime/lib/src/agent_runtime.dart`
- Modify: `client/packages/teampilot-agent-runtime/lib/src/seat_snapshot.dart`
- Modify: `client/packages/teampilot-agent-runtime/lib/src/seat_state.dart`
- Modify: `client/packages/teampilot-agent-runtime/lib/src/seat_reducer.dart`
- Modify: `client/packages/teampilot-agent-runtime/test/runtime_purity_test.dart`
- Modify: `client/packages/teampilot-agent-runtime/test/seat_runtime_test.dart`
- Modify: `client/packages/teampilot-agent-runtime/test/seat_runtime_supervisor_test.dart`
- Modify: `client/packages/teampilot-agent-runtime/test/agent_runtime_test.dart`
- Modify: `client/packages/teampilot-agent-runtime/test/runtime_contracts_test.dart`
- Modify: `client/packages/teampilot-agent-contracts/lib/teampilot_agent_contracts.dart`

**Interfaces:**
- Consumes: runtime 包现有四个契约文件。
- Produces: contracts 包中的 `AgentRuntimeException`、`AgentRuntimeLogger`、`SeatConnector`、`SeatChannel`、`SeatRecoveryHandler`、`SeatSignal`、`SeatSubmission*`、`SeatCancelRequest`、`SeatInteractionResponse`、`PromptRequest`、`PromptReceipt`。

- [ ] **Step 1: 写迁移失败测试**

在 `client/packages/teampilot-agent-runtime/test/runtime_contracts_test.dart` 顶部把 runtime barrel import 改为 contracts barrel，并删除 runtime barrel import：

```dart
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';
import 'package:test/test.dart';
```

运行：

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-runtime test/runtime_contracts_test.dart
```

Expected: FAIL，contracts 尚未导出 `PromptRequest`/`SeatSnapshot` 等类型。

- [ ] **Step 2: 复制四个契约文件到 contracts**

复制内容保持不变，只调整 import：

`contracts/lib/src/runtime_error.dart`：原样。

`contracts/lib/src/runtime_ports.dart`：

```dart
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

import 'seat_binding.dart';
import 'seat_signal.dart';
```

`contracts/lib/src/seat_signal.dart`：

```dart
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

import 'runtime_ports.dart';
```

但 agent 身份属于 protocol composition seam，不适合 signal。`SeatReadySignal` 只保留可选的 native session id（终态形状见文末 final-review amendment）：

```dart
final class SeatReadySignal implements SeatSignal {
  const SeatReadySignal({this.nativeSessionId});

  final String? nativeSessionId;
}
```

同步修改 runtime `_onSignal`：`nativeSessionId == null` 时保留现有 handle，否则用 `NativeSessionHandle(signal.nativeSessionId!)` 更新 binding。

`contracts/lib/teampilot_agent_contracts.dart` 在导出本地契约前增加 kernel 类型 re-export：

```dart
export 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart'
    show
        AgentId,
        AgentProtocol,
        EnvironmentRevision,
        ExecutionTransport;

export 'src/runtime_error.dart';
export 'src/runtime_ports.dart';
export 'src/seat_binding.dart';
export 'src/seat_signal.dart';
export 'src/prompt.dart';
```

`contracts/lib/src/seat_binding.dart`：复制 runtime 现有 `WorkTargetRef`、`NativeSessionHandle`、`LaunchSecurityPolicy`、`SeatBinding` 内容，import 改为 kernel barrel。

`contracts/lib/src/prompt.dart`：

```dart
import 'package:equatable/equatable.dart';
import 'package:teampilot_common/teampilot_common.dart';

final class PromptRequest {
  const PromptRequest({
    required this.seat,
    required this.text,
    required this.idempotencyKey,
  });

  final RuntimeSeatKey seat;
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

`PromptDeliveryState` 也迁入 contracts：

```dart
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

- [ ] **Step 3: 删除 runtime 旧文件并改为依赖 contracts**

`runtime/test/runtime_purity_test.dart` 的禁止 import 正则把 contracts 作为允许依赖：

```dart
package:teampilot_agent_(?!kernel/|contracts/)[^/]+/
```

`runtime/pubspec.yaml` 增加：

```yaml
  teampilot_agent_contracts:
    path: ../teampilot-agent-contracts
```

删除 runtime 五个旧文件（含 `seat_binding.dart`）。runtime barrel 只保留 runtime 自有的 `src/*` 导出（终态形状见文末 final-review amendment）：

```dart
export 'src/agent_runtime.dart';
export 'src/seat_event.dart';
export 'src/seat_reducer.dart';
export 'src/seat_ref.dart';
export 'src/seat_runtime.dart';
export 'src/seat_runtime_supervisor.dart';
export 'src/seat_snapshot.dart';
export 'src/seat_state.dart';
```

> contracts/kernel 类型不再由 runtime 再导出；runtime 使用者直接从 `package:teampilot_agent_contracts/teampilot_agent_contracts.dart` 或 `package:teampilot_agent_kernel/teampilot_agent_kernel.dart` 导入。不存在兼容 facade。

- [ ] **Step 4: 更新 runtime 内部 import**

`seat_runtime.dart`、`seat_runtime_supervisor.dart`、`agent_runtime.dart`、`seat_snapshot.dart`、`seat_reducer.dart` 增加：

```dart
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
```

删除已迁移的本地 `prompt.dart`、`runtime_ports.dart`、`seat_signal.dart` import；`seat_snapshot.dart` 和 `seat_reducer.dart` 仍保留 `seat_state.dart` import，因为其余三个 enum 仍在 runtime。

`seat_state.dart` 删除 `PromptDeliveryState` 定义和 extension，只保留其它三个 enum。runtime 测试中的 `SeatBinding`/`SeatReadySignal` 统一从 contracts barrel 直接导入；kernel 专属类型从 kernel barrel 直接导入。

- [ ] **Step 5: 运行 runtime 与 contracts 测试**

```bash
cd client/packages/teampilot-agent-runtime && dart pub get
cd client/packages/teampilot-agent-runtime && dart format lib test
cd client/packages/teampilot-agent-runtime && dart analyze
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-runtime
cd client/packages/teampilot-agent-contracts && dart format lib test
cd client/packages/teampilot-agent-contracts && dart analyze
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-contracts test/contracts_package_test.dart
```

Expected: 两个包 analyze 0 error；runtime 45/45、contracts 1/1 `All tests passed!`。

- [ ] **Step 6: 提交**

```bash
git add client/packages/teampilot-agent-contracts client/packages/teampilot-agent-runtime
git commit -m "refactor(agent-contracts): move runtime ports and prompt types"
```

---

### Task 3: ByteChannel、ProcessStarter 与 ByteTransport

**Files:**
- Create: `client/packages/teampilot-agent-contracts/lib/src/transport_launch_spec.dart`
- Create: `client/packages/teampilot-agent-contracts/lib/src/byte_channel.dart`
- Create: `client/packages/teampilot-agent-contracts/lib/src/process_starter.dart`
- Create: `client/packages/teampilot-agent-contracts/lib/src/byte_transport.dart`
- Create: `client/packages/teampilot-agent-contracts/test/byte_channel_test.dart`
- Modify: `client/packages/teampilot-agent-contracts/lib/teampilot_agent_contracts.dart`

**Interfaces:**
- Consumes: kernel `ExecutionTransport` enum。
- Produces:
  - `final class TransportLaunchSpec`
  - `abstract interface class ByteChannel`
  - `typedef ProcessIo`
  - `abstract interface class ProcessStarter`
  - `abstract interface class ByteTransport`

- [ ] **Step 1: 写失败测试**

```dart
import 'dart:async';
import 'dart:typed_data';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:test/test.dart';

void main() {
  test('in memory byte channel separates stdout stderr and exit', () async {
    final channel = InMemoryByteChannel();

    channel.emitStdout(Uint8List.fromList([1, 2]));
    channel.emitStderr(Uint8List.fromList([3]));
    channel.write(Uint8List.fromList([4]));

    expect(await channel.input.first, [1, 2]);
    expect(await channel.stderr.first, [3]);
    expect(channel.written, [4]);

    channel.finish(7);
    expect(await channel.exitCode, 7);
  });

  test('transport launch spec is immutable', () {
    const spec = TransportLaunchSpec(
      executable: 'fake',
      arguments: ['--acp'],
      environment: {'A': 'B'},
      workingDirectory: '/work',
    );

    expect(spec.executable, 'fake');
    expect(spec.arguments, ['--acp']);
    expect(spec.environment, {'A': 'B'});
    expect(spec.workingDirectory, '/work');
  });
}
```

- [ ] **Step 2: 运行测试确认失败**

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-contracts test/byte_channel_test.dart
```

Expected: FAIL，`ByteChannel`、`TransportLaunchSpec` 未定义。

- [ ] **Step 3: 实现契约**

`transport_launch_spec.dart`：

```dart
final class TransportLaunchSpec {
  const TransportLaunchSpec({
    required this.executable,
    required this.arguments,
    required this.environment,
    required this.workingDirectory,
  });

  final String executable;
  final List<String> arguments;
  final Map<String, String> environment;
  final String workingDirectory;
}
```

`byte_channel.dart`：

```dart
import 'dart:async';
import 'dart:typed_data';

abstract interface class ByteChannel {
  Stream<Uint8List> get input;
  Stream<Uint8List> get stderr;
  Future<int> get exitCode;
  void write(Uint8List data);
  Future<void> close();
}

final class InMemoryByteChannel implements ByteChannel {
  final _input = StreamController<Uint8List>.broadcast();
  final _stderr = StreamController<Uint8List>.broadcast();
  final _exit = Completer<int>();
  final written = <Uint8List>[];

  @override
  Stream<Uint8List> get input => _input.stream;

  @override
  Stream<Uint8List> get stderr => _stderr.stream;

  @override
  Future<int> get exitCode => _exit.future;

  @override
  void write(Uint8List data) => written.add(Uint8List.fromList(data));

  void emitStdout(Uint8List data) => _input.add(data);

  void emitStderr(Uint8List data) => _stderr.add(data);

  void finish(int code) {
    if (!_exit.isCompleted) _exit.complete(code);
  }

  @override
  Future<void> close() async {
    if (!_exit.isCompleted) _exit.complete(0);
    await _input.close();
    await _stderr.close();
  }
}
```

`process_starter.dart`：

```dart
import 'dart:typed_data';

typedef ProcessIo = ({
  Stream<Uint8List> stdout,
  Stream<Uint8List> stderr,
  Future<int> exitCode,
  void Function(Uint8List data) write,
  Future<void> Function() close,
});

abstract interface class ProcessStarter {
  Future<ProcessIo> start({
    required String executable,
    required List<String> arguments,
    required Map<String, String> environment,
    required String workingDirectory,
  });
}
```

`byte_transport.dart`：

```dart
import 'byte_channel.dart';
import 'transport_launch_spec.dart';

abstract interface class ByteTransport {
  Future<ByteChannel> open(TransportLaunchSpec spec);
}
```

- [ ] **Step 4: 更新 barrel**

```dart
export 'src/byte_channel.dart';
export 'src/byte_transport.dart';
export 'src/process_starter.dart';
export 'src/transport_launch_spec.dart';
```

- [ ] **Step 5: 运行测试并通过**

```bash
cd client/packages/teampilot-agent-contracts && dart format lib test
cd client/packages/teampilot-agent-contracts && dart analyze
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-contracts test/byte_channel_test.dart
```

Expected: analyze 0 error；`All tests passed!`，2 个测试通过。

- [ ] **Step 6: 提交**

```bash
git add client/packages/teampilot-agent-contracts
git commit -m "feat(agent-contracts): add byte channel and transport ports"
```

---

### Task 4: LocalPipeTransport

**Files:**
- Create: `client/packages/teampilot-agent-contracts/lib/src/local_pipe_transport.dart`
- Create: `client/packages/teampilot-agent-contracts/test/local_pipe_transport_test.dart`
- Modify: `client/packages/teampilot-agent-contracts/lib/teampilot_agent_contracts.dart`

**Interfaces:**
- Consumes: `ProcessStarter`、`ProcessIo`、`ByteChannel`、`ByteTransport`。
- Produces: `final class LocalPipeTransport implements ByteTransport`。

- [ ] **Step 1: 写失败测试**

```dart
import 'dart:async';
import 'dart:typed_data';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:test/test.dart';

void main() {
  test('local pipe transport forwards launch spec and channel io', () async {
    final starter = _FakeProcessStarter();
    final transport = LocalPipeTransport(starter);

    final channel = await transport.open(
      const TransportLaunchSpec(
        executable: 'fake',
        arguments: ['--acp'],
        environment: {'A': 'B'},
        workingDirectory: '/work',
      ),
    );

    expect(starter.request?.executable, 'fake');
    expect(starter.request?.arguments, ['--acp']);
    expect(starter.request?.environment, {'A': 'B'});
    expect(starter.request?.workingDirectory, '/work');

    channel.write(Uint8List.fromList([1]));
    expect(starter.io.written, [Uint8List.fromList([1])]);

    final input = channel.input.first;
    starter.io.stdout.add(Uint8List.fromList([2]));
    expect(await input, [2]);

    starter.io.finish(3);
    expect(await channel.exitCode, 3);
  });

  test('close is idempotent and delegates once', () async {
    final starter = _FakeProcessStarter();
    final transport = LocalPipeTransport(starter);
    final channel = await transport.open(_spec);

    await channel.close();
    await channel.close();

    expect(starter.io.closeCalls, 1);
  });
}

const _spec = TransportLaunchSpec(
  executable: 'fake',
  arguments: const [],
  environment: {},
  workingDirectory: '/work',
);

final class _FakeProcessStarter implements ProcessStarter {
  late final _FakeProcessIo io;
  TransportLaunchSpec? request;

  @override
  Future<ProcessIo> start({
    required String executable,
    required List<String> arguments,
    required Map<String, String> environment,
    required String workingDirectory,
  }) async {
    request = TransportLaunchSpec(
      executable: executable,
      arguments: arguments,
      environment: environment,
      workingDirectory: workingDirectory,
    );
    io = _FakeProcessIo();
    return (
      stdout: io.stdout.stream,
      stderr: io.stderr.stream,
      exitCode: io.exit.future,
      write: io.write,
      close: io.close,
    );
  }
}

final class _FakeProcessIo {
  final stdout = StreamController<Uint8List>.broadcast();
  final stderr = StreamController<Uint8List>.broadcast();
  final exit = Completer<int>();
  final written = <Uint8List>[];
  int closeCalls = 0;

  void write(Uint8List data) => written.add(data);

  void finish(int code) {
    if (!exit.isCompleted) exit.complete(code);
  }

  Future<void> close() async {
    closeCalls++;
    finish(0);
    await stdout.close();
    await stderr.close();
  }
}
```

- [ ] **Step 2: 运行测试确认失败**

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-contracts test/local_pipe_transport_test.dart
```

Expected: FAIL，`LocalPipeTransport` 未定义。

- [ ] **Step 3: 实现 LocalPipeTransport**

```dart
import 'dart:typed_data';

import 'byte_channel.dart';
import 'byte_transport.dart';
import 'process_starter.dart';
import 'transport_launch_spec.dart';

final class LocalPipeTransport implements ByteTransport {
  LocalPipeTransport(this._starter);

  final ProcessStarter _starter;

  @override
  Future<ByteChannel> open(TransportLaunchSpec spec) async {
    final io = await _starter.start(
      executable: spec.executable,
      arguments: spec.arguments,
      environment: spec.environment,
      workingDirectory: spec.workingDirectory,
    );
    return _ProcessByteChannel(io);
  }
}

final class _ProcessByteChannel implements ByteChannel {
  _ProcessByteChannel(this._io);

  final ProcessIo _io;
  bool _closed = false;

  @override
  Stream<Uint8List> get input => _io.stdout;

  @override
  Stream<Uint8List> get stderr => _io.stderr;

  @override
  Future<int> get exitCode => _io.exitCode;

  @override
  void write(Uint8List data) {
    if (!_closed) _io.write(data);
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _io.close();
  }
}
```

- [ ] **Step 4: 更新 barrel**

```dart
export 'src/local_pipe_transport.dart';
```

- [ ] **Step 5: 运行测试并通过**

```bash
cd client/packages/teampilot-agent-contracts && dart format lib test
cd client/packages/teampilot-agent-contracts && dart analyze
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-contracts test/local_pipe_transport_test.dart
```

Expected: analyze 0 error；`All tests passed!`，2 个测试通过。

- [ ] **Step 6: 提交**

```bash
git add client/packages/teampilot-agent-contracts
git commit -m "feat(agent-contracts): add injectable local pipe transport"
```

---

### Task 5: ProtocolDriver 与 CompositeSeatConnector

**Files:**
- Create: `client/packages/teampilot-agent-contracts/lib/src/protocol_driver.dart`
- Create: `client/packages/teampilot-agent-contracts/lib/src/seat_launch_spec_resolver.dart`
- Create: `client/packages/teampilot-agent-contracts/lib/src/composite_seat_connector.dart`
- Create: `client/packages/teampilot-agent-contracts/test/composite_seat_connector_test.dart`
- Modify: `client/packages/teampilot-agent-contracts/lib/teampilot_agent_contracts.dart`

**Interfaces:**
- Consumes: contracts `SeatBinding`、`SeatConnector`、`SeatChannel`、`ByteTransport`，kernel `AgentProtocol`。
- Produces:
  - `final class ProtocolSessionContext`（仅 protocol、launchPlanDigest、securityPolicy、nativeSession）
  - `abstract interface class ProtocolDriver`
  - `abstract interface class SeatLaunchSpecResolver`
  - `final class CompositeSeatConnector implements SeatConnector`

- [ ] **Step 1: 写失败测试**

```dart
import 'dart:async';
import 'dart:typed_data';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:test/test.dart';

void main() {
  test('composite connector resolves opens attaches and returns channel', () async {
    final transport = _FakeTransport();
    final driver = _FakeDriver();
    final resolver = _FakeResolver();
    final connector = CompositeSeatConnector(
      transport: transport,
      driver: driver,
      launchSpecResolver: resolver,
    );

    final channel = await connector.connect(_binding);

    expect(resolver.binding, _binding);
    expect(transport.spec, _spec);
    expect(driver.channel, same(transport.channel));
    expect(
      driver.context,
      const ProtocolSessionContext(
        protocol: AgentProtocol.acp,
        launchPlanDigest: 'digest',
        securityPolicy: LaunchSecurityPolicy.fullAccess,
      ),
    );
    expect(channel, same(driver.seatChannel));
    expect(
      transport.channel.closeCalls,
      0,
      reason: 'a successful attach must not close the byte channel',
    );
  });

  test('attach failure closes the byte channel', () async {
    final transport = _FakeTransport();
    final driver = _FakeDriver()..fail = true;
    final connector = CompositeSeatConnector(
      transport: transport,
      driver: driver,
      launchSpecResolver: _FakeResolver(),
    );

    await expectLater(
      connector.connect(_binding),
      throwsA(isA<StateError>()),
    );
    expect(transport.channel.closeCalls, 1);
  });

  test('attach error survives a failing byte-channel cleanup', () async {
    final transport = _FakeTransport();
    final attachError = StateError('attach failed');
    transport.channel.closeError = StateError('cleanup failed');
    final driver = _FakeDriver()..error = attachError;
    final connector = CompositeSeatConnector(
      transport: transport,
      driver: driver,
      launchSpecResolver: _FakeResolver(),
    );

    await expectLater(connector.connect(_binding), throwsA(same(attachError)));
    expect(transport.channel.closeCalls, 1);
  });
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

const _spec = TransportLaunchSpec(
  executable: 'fake',
  arguments: ['--acp'],
  environment: {},
  workingDirectory: '/work',
);

final class _FakeTransport implements ByteTransport {
  final channel = _FakeByteChannel();
  TransportLaunchSpec? spec;

  @override
  Future<ByteChannel> open(TransportLaunchSpec spec) async {
    this.spec = spec;
    return channel;
  }
}

final class _FakeByteChannel implements ByteChannel {
  final inputController = StreamController<Uint8List>.broadcast();
  final stderrController = StreamController<Uint8List>.broadcast();
  final exit = Completer<int>();
  int closeCalls = 0;
  Object? closeError;

  @override
  Stream<Uint8List> get input => inputController.stream;

  @override
  Stream<Uint8List> get stderr => stderrController.stream;

  @override
  Future<int> get exitCode => exit.future;

  @override
  void write(Uint8List data) {}

  @override
  Future<void> close() async {
    closeCalls++;
    if (!exit.isCompleted) exit.complete(0);
    final error = closeError;
    if (error != null) throw error;
  }
}

final class _FakeResolver implements SeatLaunchSpecResolver {
  SeatBinding? binding;

  @override
  TransportLaunchSpec resolve(SeatBinding binding) {
    this.binding = binding;
    return _spec;
  }
}

final class _FakeDriver implements ProtocolDriver {
  ByteChannel? channel;
  ProtocolSessionContext? context;
  bool fail = false;
  Object? error;
  final seatChannel = _FakeSeatChannel();

  @override
  Future<SeatChannel> attach(
    ByteChannel channel,
    ProtocolSessionContext context,
  ) async {
    this.channel = channel;
    this.context = context;
    final failure = error ?? (fail ? StateError('attach failed') : null);
    if (failure != null) throw failure;
    return seatChannel;
  }
}

final class _FakeSeatChannel implements SeatChannel {
  @override
  Stream<SeatSignal> get signals => const Stream.empty();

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
```

- [ ] **Step 3: 实现 ProtocolDriver、Resolver 与 CompositeSeatConnector**

`protocol_session_context.dart`（终态形状）：

```dart
import 'package:equatable/equatable.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

import 'seat_binding.dart';

final class ProtocolSessionContext extends Equatable {
  const ProtocolSessionContext({
    required this.protocol,
    required this.launchPlanDigest,
    required this.securityPolicy,
    this.nativeSession,
  });

  final AgentProtocol protocol;
  final String launchPlanDigest;
  final LaunchSecurityPolicy securityPolicy;
  final NativeSessionHandle? nativeSession;

  @override
  List<Object?> get props => [
    protocol,
    launchPlanDigest,
    securityPolicy,
    nativeSession,
  ];
}
```

`protocol_driver.dart`：

```dart
import 'byte_channel.dart';
import 'protocol_session_context.dart';
import 'runtime_ports.dart';

abstract interface class ProtocolDriver {
  Future<SeatChannel> attach(
    ByteChannel channel,
    ProtocolSessionContext context,
  );
}
```

`seat_launch_spec_resolver.dart`：

```dart
import 'seat_binding.dart';
import 'transport_launch_spec.dart';

abstract interface class SeatLaunchSpecResolver {
  TransportLaunchSpec resolve(SeatBinding binding);
}
```

`composite_seat_connector.dart`：

```dart
import 'byte_transport.dart';
import 'protocol_driver.dart';
import 'protocol_session_context.dart';
import 'runtime_ports.dart';
import 'seat_binding.dart';
import 'seat_launch_spec_resolver.dart';

final class CompositeSeatConnector implements SeatConnector {
  CompositeSeatConnector({
    required this.transport,
    required this.driver,
    required this.launchSpecResolver,
  });

  final ByteTransport transport;
  final ProtocolDriver driver;
  final SeatLaunchSpecResolver launchSpecResolver;

  @override
  Future<SeatChannel> connect(SeatBinding binding) async {
    final spec = launchSpecResolver.resolve(binding);
    final channel = await transport.open(spec);
    final context = ProtocolSessionContext(
      protocol: binding.protocol,
      launchPlanDigest: binding.launchPlanDigest,
      securityPolicy: binding.securityPolicy,
      nativeSession: binding.nativeSession,
    );
    try {
      return await driver.attach(channel, context);
    } on Object catch (attachError, attachStackTrace) {
      try {
        await channel.close();
      } on Object {
        // Cleanup failure must not mask the original protocol attach error.
      }
      Error.throwWithStackTrace(attachError, attachStackTrace);
    }
  }
}
```

- [ ] **Step 4: 更新 barrel**

```dart
export 'src/composite_seat_connector.dart';
export 'src/protocol_driver.dart';
export 'src/protocol_session_context.dart';
export 'src/seat_launch_spec_resolver.dart';
export 'src/seat_binding.dart';
```

- [ ] **Step 5: 运行测试并通过**

```bash
cd client/packages/teampilot-agent-runtime && dart pub get
cd client/packages/teampilot-agent-runtime && dart format lib test
cd client/packages/teampilot-agent-runtime && dart analyze
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-runtime
cd client/packages/teampilot-agent-contracts && dart format lib test
cd client/packages/teampilot-agent-contracts && dart analyze
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-contracts test/composite_seat_connector_test.dart
```

Expected: 两个包 analyze 0 error；runtime 45/45、contracts 8/8 `All tests passed!`。

- [ ] **Step 6: 提交**

```bash
git add client/packages/teampilot-agent-contracts client/packages/teampilot-agent-runtime
git commit -m "feat(agent-contracts): compose protocol drivers with transports"
```

---

### Task 6: 纯度门禁与最终验证

**Files:**
- Create: `client/packages/teampilot-agent-contracts/test/contracts_purity_test.dart`
- Modify: `docs/superpowers/plans/2026-11-25-agent-execution-runtime-program.md`
- Modify: `docs/superpowers/plans/2026-11-25-protocol-transport-contracts-plan.md`

**Interfaces:**
- Consumes: Plan 3 全部产物。
- Produces: contracts 纯度门禁、runtime 回归和真实执行记录。

- [ ] **Step 1: 写纯度门禁**

```dart
import 'dart:io';

import 'package:test/test.dart';

void main() {
  final lib = Directory('lib');

  test('contracts library is pure Dart', () {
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
        reason: '${file.path} crosses the pure-Dart contracts boundary',
      );
    }
  });

  test('contracts pubspec has no Flutter or host transport dependencies', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();

    expect(pubspec, isNot(contains('sdk: flutter')));
    expect(pubspec, isNot(contains('dartssh2')));
    expect(pubspec, isNot(contains('flutter_pty')));
    expect(pubspec, isNot(contains('teampilot_agents_bundle')));
  });
}
```

- [ ] **Step 2: 运行两个包全量测试**

```bash
cd client/packages/teampilot-agent-contracts && dart format lib test
cd client/packages/teampilot-agent-contracts && dart analyze
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-contracts
cd client/packages/teampilot-agent-runtime && dart format lib test
cd client/packages/teampilot-agent-runtime && dart analyze
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-runtime
```

Expected: contracts 10/10、runtime 45/45 `All tests passed!`。

- [ ] **Step 3: 运行 app analyze 与一次全量 suite**

```bash
cd client && flutter analyze --no-fatal-infos --no-fatal-warnings
cd client && dart run tool/run_tests.dart
```

Expected: app analyze 0 error（允许既有 info/warning）；全量日志包含 `All tests passed!`。必须等待真实结束并读取摘要。

- [ ] **Step 4: 更新 program index**

将 Plan 3 标记完成，并新增后续拆分：

```markdown
## 当前状态

- Plan 1 已完成：Agent Kernel / Manifest / Registry。
- Plan 2 已完成：Runtime Core / Seat State Machines。
- Plan 3 已完成：Protocol / Transport Contracts。
- 下一入口：Plan 4 ACP Driver Migration，使用 `ProtocolDriver`、`ByteChannel` 与 `CompositeSeatConnector`。
- TUI/Headless driver 迁移在 ACP driver 之后单独执行；Launch/Resource/Apply plan 在 driver 迁移完成后执行。
```

- [ ] **Step 5: 追加真实 Execution Record**

在计划末尾写入实际日期、Task 1–5 提交 SHA、contracts/runtime/app analyze 退出码、contracts/runtime/全量测试摘要与测试数、任何抖动和复跑结果。不得保留占位符。

- [ ] **Step 6: 提交验证记录**

```bash
git add docs/superpowers/plans/2026-11-25-agent-execution-runtime-program.md docs/superpowers/plans/2026-11-25-protocol-transport-contracts-plan.md
git commit -m "docs: record protocol transport contracts verification"
```

Expected: 工作树干净，Plan 4 可基于真实 commit 开始。

---

## Execution Record（真实执行记录）

- 执行日期：2026-11-25
- 执行根：`/home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a`
- 验证方式：所有包测试均经 `client/tool/run_tests.dart` wrapper 运行；未直接调用 `flutter test`。

### Task 1–5 提交 SHA

| Task | SHA（完整） | 提交信息 |
|---|---|---|
| 计划基线 | `066b5dd2659f77879c3028ff8a262dd729d5cbe5` | docs: plan protocol transport contract layer |
| 1 | `21ea9fc8f0b28bac8aa5b5bfd4f90165b4ffc21d` | feat(agent-contracts): scaffold pure Dart contract package |
| 2 | `d31e13f2620bd46bedc29812155a6e5d1ef276b3` | refactor(agent-contracts): move runtime ports and prompt types |
| 2 复核修复 | `8ef931bcd766bccd44c065154799a3b12b68f2c2` | test(agent-runtime): exercise contracts barrel via prefixed import |
| 3 | `63ef7243ac2a4e6099bbffc4f0bddd0ea2e1e7bd` | feat(agent-contracts): add byte channel and transport ports |
| 3 复核文档修复 | `d3776d73bff43de048eac37e876b8b91eaf3debe` | docs: fix byte stream test ordering in transport plan |
| 4 | `1571b15d9247d6a7f3356e224f673895edfcb2e4` | feat(agent-contracts): add injectable local pipe transport |
| 4 复核文档修复 | `d2388216702bcb267c4113a0e3e49a9dbf1a4552` | docs: correct process close callback in transport plan |
| 5 | `0249ef35417592be6effdd1266a84e42bbf93ab3` | feat(agent-contracts): compose protocol drivers with transports |
| final review fix | `028f3e698480c680b06efa9416c4e905dee183ee` | fix(agent-contracts): narrow protocol boundary and remove runtime facade |

Task 1–5 的 SDD 复核均标记 review clean；各 Task 的 deferred minor 记录在 `.superpowers/sdd/2026-11-25-protocol-transport-contracts-plan/progress.md`。

### Analyze 退出码（Task 6 最终状态）

| 目标 | 命令 | 退出码 | 结果 |
|---|---|---|---|
| contracts | `cd client/packages/teampilot-agent-contracts && dart analyze` | 0 | `No issues found!` |
| runtime | `cd client/packages/teampilot-agent-runtime && dart analyze` | 0 | `No issues found!` |
| app | `cd client && flutter analyze --no-fatal-infos --no-fatal-warnings` | 0 | `528 issues found`（412 info + 116 warning，0 error）；均为既有噪声，与本计划无关 |

两个包的 `dart format --output=none --set-exit-if-changed lib test` 均为退出码 0（contracts 19 文件、runtime 17 文件，均 0 changed）。

### 包测试摘要（Task 6，wrapper）

| 包 | 命令 | 退出码 | 摘要 | 测试数 |
|---|---|---|---|---|
| contracts | `cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-contracts` | 0 | `00:00 +9: All tests passed!` | 9/9（原 7 + 本任务 2 个纯度门禁） |
| runtime | `cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-runtime` | 0 | `00:00 +45: All tests passed!` | 45/45 |

wrapper 在包目录执行隐式 `dart pub get`，输出 “2 packages have newer versions incompatible with dependency constraints” 提示；`pubspec.yaml` / `pubspec.lock` 未被改动（已用 `git status` 核验）。

### 抖动与复跑记录

- Task 2 复核：原 reasonless analyzer ignore 被替换为 `test/runtime_contracts_test.dart` 中带前缀的 contracts barrel import（`8ef931bcd`），分析恢复干净；无需额外复跑。
- Task 3 测试顺序（已按 `d3776d73b` 对齐计划）：`InMemoryByteChannel` 使用 broadcast controller，不缓存 listener 之前的事件；计划原片段先 `emitStdout`/`emitStderr` 再订阅 `channel.input.first`，会 30 s 超时。改为先取 `first` future 再 emit；`written` 是 `List<Uint8List>`，`expect(channel.written, [4])` 会失败，改为 `Uint8List.fromList([4])`。另移除未使用的 `dart:async` import（`unused_import`，退出码 2）。测试名、数量与断言语义不变。
- Task 4 测试顺序与契约（已按 `d23882167` 对齐计划）：`ProcessIo.close` 原为 `Future<void>` 值，而计划中 fake 的 `close: io.close` 是方法 tear-off、实现里 `await _io.close();` 是调用，二者无法编译。契约与计划统一为回调类型 `Future<void> Function() close`，与 `client/packages/teampilot-agent-contracts/lib/src/process_starter.dart` 中的真实定义一致；Task 6 执行前复核确认计划第 586 行已是该类型，无需再改产品代码。另 `_spec` 中冗余 `const []` 改为隐式 const 以消除 `unnecessary_const` lint。
- Task 5：测试片段补 `dart:async`、去掉未使用的 `teampilot_common` import；`composite_seat_connector.dart` 删除未使用的 `byte_channel.dart` import。均为静态分析修复，测试语义不变。
- Task 6：contracts、runtime 包测试各运行一次即绿；app analyze 运行一次（退出码 0）；全量 suite 仅执行一次（见下节）。本任务未出现测试抖动，因此无复跑。

### 全量 suite（Task 6，仅执行一次）

- 命令：`cd client && dart run tool/run_tests.dart`（无 `--reuse`、无 `--no-wait`，阻塞等待真实结束）
- 退出码：0
- 最终日志摘要：`10:24 +12974 ~2: All tests passed!`（12974 passed、2 skipped、0 failed，耗时 10:24）
- 完整日志：`/tmp/opencode/task6-full-suite.log`；运行记录同时由 wrapper 写入 `client/.dart_tool` 下的 test-run store
- 仅执行一次、无复跑；日志中 `Some tests failed` / `[E]` 失败标记为 0。日志内的 `WARN` / `ERROR` 行来自既有测试刻意模拟的失败场景，不属于测试失败。

---

## Final-review amendment（2026-11-25，整支复核后的终态修正）

Task 1–6 的验证记录保留为其执行时的历史事实；本节覆盖其后的终态契约形状，上文相关片段已同步更新。

1. **取消 runtime 的契约再导出 facade。** `teampilot-agent-runtime/lib/teampilot_agent_runtime.dart` 只导出 `src/*` 的 runtime 自有类型，不再再导出 contracts 或 kernel 类型。runtime 测试直接从 `package:teampilot_agent_contracts/teampilot_agent_contracts.dart` 导入契约类型、从 `package:teampilot_agent_kernel/teampilot_agent_kernel.dart` 导入 kernel 专属类型。45 个 runtime 测试全部保留。
2. **收窄 protocol 边界。** 新增 `ProtocolSessionContext`（`AgentProtocol protocol`、`String launchPlanDigest`、`LaunchSecurityPolicy securityPolicy`、`NativeSessionHandle? nativeSession`）。`ProtocolDriver.attach(ByteChannel, ProtocolSessionContext)` 不再接收 `SeatBinding`；`CompositeSeatConnector` 是唯一把 `SeatBinding` 映射为该 context 的位置。`SeatReadySignal` 删除 `agentId`，只保留可选 `nativeSessionId`。protocol driver 不再接触 AgentId、工作目标或 transport。
3. **保留原始 attach 错误。** attach 失败后即使 `ByteChannel.close()` 也抛错，仍以 `Error.throwWithStackTrace(originalError, originalStackTrace)` 重新抛出 attach 错误；新增双失败的定向测试。
4. **成功路径不关闭字节通道。** 定向测试断言成功 attach 后 `closeCalls == 0`。
5. **终态验证（仅包级，不重跑 app 全量套件）：** contracts `dart analyze` 0 issue、包测试 `+10: All tests passed!`；runtime `dart analyze` 0 issue、包测试 `+45: All tests passed!`。contracts 仍不依赖 runtime；pure-Dart 门禁通过。

完整修复记录见 `.superpowers/sdd/2026-11-25-protocol-transport-contracts-plan/final-review-fix-report.md`。
