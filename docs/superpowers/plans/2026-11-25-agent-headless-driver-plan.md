# Headless Driver Migration Implementation Plan (Plan 5B)

**Date:** 2026-11-26

**Program:** `2026-11-25-agent-execution-runtime-program.md`

**Design:** `docs/superpowers/specs/2026-11-25-agent-execution-runtime-design.md`

**Status:** Complete

## Goal

Add a pure-Dart `teampilot-agent-headless` package that implements the existing `ProtocolDriver.attach(ByteChannel, ProtocolSessionContext)` seam for one-shot stdin execution. The driver must reuse `SeatChannel` and `SeatRuntime`, decode stdout incrementally, preserve the distinction between submission, acknowledgment, turn completion, cancellation, and process exit, and prove the integration with an in-memory composition test.

This plan does not switch production traffic, delete `HeadlessAiService`, or create a second runtime.

## Architecture

`ByteTransport` launches an already-configured headless process. `HeadlessProtocolDriver` attaches to its `ByteChannel`; `HeadlessSeatChannel` writes one prompt to stdin, half-closes stdin so the CLI receives EOF, decodes stdout/stderr, and maps the process result to contracts `SeatSignal`s. The driver uses a decoder factory so every attached seat owns independent decoder state. `CompositeSeatConnector` remains the only transport/protocol composition point.

A narrow contracts correction is required: `ByteChannel.close()` closes the whole transport and cannot mean stdin EOF. Plan 5B adds `ByteChannel.closeInput()` and a matching `ProcessIo.closeInput()` port. ACP/TUI channels explicitly reject stdin half-close because they do not use it; no no-op implementation is introduced.

## Scope and non-goals

### In scope

- Add `closeInput()` to the byte-channel/process port and its existing implementations/tests.
- Add the pure-Dart headless package, public API, tests, purity/file-size gates, and CI entries.
- Support exactly one prompt per attached headless channel.
- Send UTF-8 prompt bytes to stdin and await stdin EOF.
- Decode stdout incrementally across arbitrary UTF-8 and line boundaries.
- Expose typed `HeadlessOutput` events and a final `HeadlessResult`.
- Provide a raw-text decoder and an injectable decoder seam for per-agent envelopes.
- Map success, non-zero exit, decoder failure, transport failure, timeout, cancellation, and explicit close to seat signals.
- Prove `CompositeSeatConnector + HeadlessProtocolDriver + SeatRuntime` composition in memory.

### Out of scope

- argv prompt delivery. The current transport opens the process before `attach` receives a prompt, so argv delivery belongs to the future Launch/Transport plan.
- Production `ProcessStarter`, SSH, WSL, container, credential, temp-directory, or resource adapters.
- Per-CLI decoder implementations and migration of existing `HeadlessCapability` methods.
- Rich event-plane projection, transcript/history persistence, resume/reconnect, and multi-turn reuse.
- Switching app callers or deleting legacy `HeadlessAiService` / `CliHeadlessLaunchContext`.
- Changing `SeatRuntime` state machines or adding a parallel runtime.

## Global constraints

- Product code is confined to `client/packages/teampilot-agent-headless`, plus the minimal `teampilot-agent-contracts` stdin half-close port and CI entries.
- `teampilot-agent-headless/lib/**` is pure Dart. Forbidden dependencies/imports: Flutter, `flutter_test`, PTY/Alacritty, `dart:io`, dartssh2, app, bundle, `teampilot_agent_api`, `teampilot_agent_runtime`, and every `teampilot_agent_*` package except `teampilot_agent_contracts`.
- Production dependencies are `equatable`, `meta`, and `teampilot_agent_contracts`. `fake_async`, `lints`, `test`, and `teampilot_agent_runtime` are dev-only.
- `HeadlessProtocolConfig` contains protocol timing only. It contains no agent identity, target, transport, channel, or output stream.
- `HeadlessOutputDecoder` is the agent-envelope seam. It receives one decoded stdout line at a time and finalizes a result after process exit; it performs no IO. The driver creates one decoder instance per attached seat so stateful decoders cannot leak across sessions.
- A headless channel accepts one prompt only. A second submission fails explicitly; it is never queued behind a closed stdin.
- A successful turn terminal signal must precede `SeatClosedSignal`. A failed/cancelled turn must also precede seat closure.
- `respond` fails with `UnsupportedError`; headless one-shot execution has no interaction protocol in this slice.
- Native-session handles are rejected explicitly. Headless resume is not part of Plan 5B.
- Every `lib/src/*.dart` file stays at or below 600 lines.
- Tests use in-memory byte channels and controlled completion only. No real process, socket, SSH, Flutter binding, or widget test.
- Never invoke `flutter test` directly. Package tests run through `cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-headless`.
- Do not commit unless the user explicitly requests it. Record real verification output in this plan and update the program index.

## File structure

```text
client/packages/teampilot-agent-contracts/
  lib/src/byte_channel.dart                       (modify: closeInput)
  lib/src/process_starter.dart                    (modify: ProcessIo.closeInput)
  lib/src/local_pipe_transport.dart               (modify: delegate half-close)
  test/composite_seat_connector_test.dart          (modify: explicit unsupported)
  test/local_pipe_transport_test.dart              (modify: half-close coverage)

client/packages/teampilot-agent-acp/
  test/support/pair_byte_channel.dart              (modify: explicit unsupported)

client/packages/teampilot-agent-headless/
  pubspec.yaml
  analysis_options.yaml
  lib/
    teampilot_agent_headless.dart
    src/
      headless_protocol_config.dart
      headless_output.dart
      headless_output_decoder.dart
      headless_protocol_driver.dart
      headless_seat_channel.dart
  test/
    package_smoke_test.dart
    headless_purity_test.dart
    headless_output_decoder_test.dart
    headless_protocol_driver_test.dart
    headless_seat_channel_test.dart
    headless_seat_composition_test.dart
    support/
      headless_byte_channel.dart

.github/workflows/client-verify.yml                (modify: analyze + package test)
docs/superpowers/plans/2026-11-25-agent-headless-driver-plan.md
docs/superpowers/plans/2026-11-25-agent-execution-runtime-program.md
```

## Public API

```dart
final class HeadlessProtocolConfig {
  const HeadlessProtocolConfig({this.timeout});
  final Duration? timeout;
}

final class HeadlessOutput {
  const HeadlessOutput({required this.line, this.resultText});
  final String line;
  final String? resultText;
}

final class HeadlessResult {
  const HeadlessResult({
    required this.text,
    required this.rawStdout,
    required this.stderr,
    required this.exitCode,
  });
  final String text;
  final String rawStdout;
  final String stderr;
  final int exitCode;
}

abstract interface class HeadlessOutputDecoder {
  HeadlessOutput decode(String line);
  HeadlessResult finalize({
    required String rawStdout,
    required String stderr,
    required int exitCode,
  });
}

final class RawHeadlessOutputDecoder implements HeadlessOutputDecoder { ... }

final class HeadlessProtocolDriver implements ProtocolDriver {
  const HeadlessProtocolDriver({
    required this.decoderFactory,
    this.config = const HeadlessProtocolConfig(),
  });

  final HeadlessOutputDecoder Function() decoderFactory;
  final HeadlessProtocolConfig config;
}

final class HeadlessSeatChannel implements SeatChannel {
  HeadlessSeatChannel({
    required ByteChannel byteChannel,
    required HeadlessOutputDecoder decoder,
    HeadlessProtocolConfig config = const HeadlessProtocolConfig(),
  });

  Stream<HeadlessOutput> get output;
  HeadlessResult? get result;
}
```

## Tasks

### Task 1: Add stdin half-close to contracts

- [x] Add `Future<void> closeInput()` to `ByteChannel`; document that it closes only process stdin and is idempotent.
- [x] Add `closeInput` to `ProcessIo`; delegate it from `_ProcessByteChannel` without closing stdout/stderr or completing exit, share an in-flight call, and allow retry after failure.
- [x] Make `InMemoryByteChannel.closeInput()` record an idempotent call without closing output streams.
- [x] Make ACP `PairByteChannel` and the connector test fake throw `UnsupportedError` for `closeInput`.
- [x] Extend local-pipe tests to prove write → `closeInput` does not close transport, concurrent/repeated calls share one delegate, synchronous or asynchronous failures can be retried, and `close()` still delegates once.

### Task 2: Scaffold the headless package and gates

- [x] Create package metadata and barrel exports.
- [x] Add immutable config/output/result/decoder types and `RawHeadlessOutputDecoder`.
- [x] Add package smoke, raw decoder, and purity tests.
- [x] Enforce pure imports, production dependency closure, protocol-only config, and the 600-line limit.
- [x] Add package analyze/test entries to `.github/workflows/client-verify.yml`.

### Task 3: Implement driver attachment and one-shot channel

- [x] Validate `context.protocol == AgentProtocol.headless`.
- [x] Reject non-null `nativeSession` with `UnsupportedError`.
- [x] Emit `SeatReadySignal` once on attach.
- [x] Create an independent output decoder per attached seat.
- [x] Accept one non-empty submission, write UTF-8 bytes, await `closeInput()`, and return `submitted`.
- [x] Fail subsequent submissions explicitly.
- [x] Subscribe to stdout/stderr/exit before exposing readiness.
- [x] Decode stdout incrementally with malformed UTF-8 tolerated and CRLF/LF/CR line boundaries handled.
- [x] Publish each `HeadlessOutput`; retain the latest `resultText` and raw decoded stdout.
- [x] Use first stdout output as acknowledgment/start evidence; if a successful silent process exits, synthesize acknowledgment/start before completion.
- [x] Finalize only after stdin half-close, stdout, stderr, and exit have all settled.
- [x] Emit exactly one terminal turn signal followed by `SeatClosedSignal`.

### Task 4: Implement failure, cancellation, and timeout paths

- [x] Non-zero exit fails the active turn using stderr, then stdout, then a generic exit-code message.
- [x] Decoder/write/half-close/transport errors fail explicitly and close the channel.
- [x] `cancel` matches only the active delivery, emits `TurnCancelledSignal`, closes the transport, and then closes the seat.
- [x] Optional timeout fails the active turn and closes the transport; it never leaves a timer running after completion.
- [x] Explicit `close()` is idempotent, releases subscriptions/timer/channel, and closes both stream controllers without waiting for paused consumers.
- [x] Late output/exit after closure is ignored and cannot emit a second terminal signal.

### Task 5: Add unit and runtime composition tests

- [x] Test raw decoder finalization and injectable terminal-result decoding.
- [x] Test protocol/native-session validation, per-seat decoder isolation, and attach cleanup through `CompositeSeatConnector`.
- [x] Test split UTF-8 code points, split CRLF, blank lines, malformed UTF-8, dense multi-line chunks, and final unterminated lines.
- [x] Test typed output, final result, acknowledgment/start/completion ordering, and one-shot submission rejection.
- [x] Test non-zero exit with stderr/stdout/no diagnostics.
- [x] Test decoder error, stdout error, stderr error, exit-future error, write error, half-close error, and half-close retry.
- [x] Test active cancellation, mismatched cancellation, explicit close, paused consumers, and timeout using `fake_async`.
- [x] Test duplicate/late terminal events and full resource cleanup.
- [x] Add an in-memory `CompositeSeatConnector + HeadlessProtocolDriver + SeatRuntime` test proving receipt completion and terminal seat lifecycle.

### Task 6: Final verification and documentation

- [x] Run format, package analyze, complete headless suite, contracts/runtime/ACP/TUI package suites, and purity gates.
- [x] Run app analyze exactly once.
- [x] Run the full app suite exactly once in the background and wait for its real result.
- [x] Record commands, exit codes, test counts, and any reruns in this plan.
- [x] Update the program index: Plan 5 complete; Plan 6 is next; production migration and legacy deletion remain pending.
- [x] Verify the final diff contains no production app switch or legacy deletion.

## Acceptance criteria

- Headless package analyze reports `No issues found!`.
- Every targeted package runner summary contains `All tests passed!`.
- App analyze has zero errors.
- Full app suite reports `All tests passed!`.
- Purity/dependency/file-size gates pass.
- The composition test proves a headless prompt reaches `PromptDeliveryState.completed` and the one-shot seat reaches `SeatLifecycleState.ended`.
- No app production caller, legacy registry, or legacy headless service is modified.

## Execution Record

完成日期：2026-11-26。

### 交付内容

- 新增纯 Dart `teampilot-agent-headless` 包，提供 `HeadlessProtocolDriver`、`HeadlessSeatChannel`、typed output/result、raw decoder 与每 seat 独立的 decoder factory。
- `HeadlessSeatChannel` 支持单次 UTF-8 stdin 提交、stdin half-close、增量 UTF-8/行解码、成功/失败/取消/超时/显式关闭，并保证终态信号先于 `SeatClosedSignal`。
- `ByteChannel` / `ProcessIo` 增加 stdin half-close；local pipe 共享进行中的 half-close future，仅在成功后记住完成状态，失败允许重试。
- 增加内存组合测试，证明 `CompositeSeatConnector + HeadlessProtocolDriver + SeatRuntime` 能完成 prompt delivery 并结束 seat lifecycle。
- CI 增加 headless package analyze/test。未切换 app 生产流量，未修改或删除 legacy headless。

### 最终验证

| 范围 | 命令 | 退出码 | 真实结果 |
|---|---|---:|---|
| Format | `cd client && dart format --output=none --set-exit-if-changed <changed Dart paths>` | 0 | 19 files，0 changed |
| Headless analyze | `cd client/packages/teampilot-agent-headless && dart analyze` | 0 | `No issues found!` |
| Contracts analyze | `cd client/packages/teampilot-agent-contracts && dart analyze` | 0 | `No issues found!` |
| Runtime analyze | `cd client/packages/teampilot-agent-runtime && dart analyze` | 0 | `No issues found!` |
| ACP analyze | `cd client/packages/teampilot-agent-acp && dart analyze` | 0 | `No issues found!` |
| TUI analyze | `cd client/packages/teampilot-agent-tui && dart analyze` | 0 | `No issues found!` |
| Headless tests | `cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-headless` | 0 | 36 passed，`All tests passed!` |
| Contracts tests | `cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-contracts` | 0 | 16 passed，`All tests passed!` |
| Runtime tests | `cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-runtime` | 0 | 56 passed，`All tests passed!` |
| ACP tests | `cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-acp` | 0 | 25 passed，`All tests passed!` |
| TUI tests | `cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-tui` | 0 | 144 passed，`All tests passed!` |
| App analyze | `cd client && flutter analyze --no-fatal-infos --no-fatal-warnings` | 0 | 528 issues（116 warning + 412 info），0 error；均为既有噪声 |
| Full app suite | `cd client && dart run tool/run_tests.dart` | 0 | 12974 passed，2 skipped，`All tests passed!`（10:24） |

Headless 的 36 项测试包含 4 项 purity/dependency/file-size gate；contracts 的 16 项测试包含 2 项 purity gate。全量 app suite 只运行一次，在后台等待到真实完成结果。

### Reruns and review

- 首次 headless suite 有 3 个失败：ready broadcast 时序、composition lifecycle 时序、timeout 后 transport close 顺序。修复后重跑 31 项全部通过。
- 独立只读复核提出 3 个 Important 与 2 个一般问题：half-close 完成前自然终态、共享有状态 decoder、逐行复制造成平方级复杂度、half-close 失败后无法重试、暂停的 broadcast 消费者阻塞 close。五项均已修复，并增加 half-close 竞态、decoder 隔离、4096 行密集 chunk、half-close retry、paused consumer 回归测试。
- 显式空 `resultText` 也曾被 raw stdout 覆盖，已修复并增加回归测试。
- 二次聚焦复核确认前述四项已解决，并发现同步抛出的 `closeInput` 仍会被失败 future 缓存。已把缓存清理移到异步结算路径，并增加同步失败、异步失败、并发共享三类回归；最终 contracts 16 项、headless 36 项再次全部通过。
- API factory 改造期间，一个已在测试锁后排队的 headless 命令在调用站点同步前启动，因编译加载失败而退出 1；同步全部调用站点后的最终重跑为 36 项全部通过。该失败不是最终代码的测试失败。
- app analyze/full suite 执行时 app 尚未依赖 `teampilot-agent-contracts` 或 `teampilot-agent-headless`；最终 package-local 复核修复后，已重跑全部五个受影响/兼容 package 的 analyze 与 test。

### Scope verification

- `git diff --check` 通过。
- 最终改动仅包含 CI、contracts half-close、ACP test fake、新 headless 包和计划文档。
- `client/lib/`、legacy registry、生产 composition root、`HeadlessAiService` 与 `CliHeadlessLaunchContext` 均未修改。
