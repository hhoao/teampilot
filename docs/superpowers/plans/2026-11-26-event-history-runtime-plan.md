# Event / History Runtime Implementation Plan

- 日期：2026-11-26
- 状态：已完成
- 设计依据：`docs/superpowers/specs/2026-11-25-agent-execution-runtime-design.md` 第 12、20.4 节
- 依赖：Plan 2、4、5 已完成；Plan 7 已于 `a06e422f5` 提交

## Goal

建立纯 Dart 的 typed event plane 与独立 history 查询模型：

```text
driver/hook decoder
  → AgentEvent / EventDraft
  → RuntimeEventIngress（native id 去重、seat 串行化）
  → RuntimeEventJournal（journal-before-publish、replay）
  → EventPublisher
  → RuntimeProjection（纯 reducer）

TranscriptLocator / TranscriptDecoder / IncrementalHistoryStrategy
  → HistoryReader
  → HistoryWorkerFactory / runtime-owned worker、cache、lock、subscription
```

本阶段不切换 app 生产流量，不迁移 11 个具体 agent，不删除 `CliToolRegistry`、旧 journal/projection 或旧 history loader。生产装配与 legacy 删除分别属于 Plan 9 / Plan 10。

## Architecture

- `teampilot-agent-contracts` 拥有不可变 typed event、envelope、codec、event storage 与 history 窄契约。
- `teampilot-agent-runtime` 拥有 JSONL journal、ingress、publisher、projection runner、history cache/worker pool 和全部生命周期资源。
- journal 复用现有生产实现的 append-only JSONL、per-seat sequence、tail cursor、半行恢复与 replay 语义；lock/cursor 改为 runtime 实例所有。
- `SeatChannel.events` 与 `SeatChannel.signals` 分离：前者只承载 typed 内容事件，后者只驱动 ready/delivery/turn/connection 控制状态机。
- `SeatRuntime` 负责把控制状态跃迁映射为 typed lifecycle/turn/delivery event；generation 同时约束 signals、events 和异步 journal append。
- projection 是纯 reducer，不 import cubit、legacy registry 或具体 agent；approval hold/reply 等副作用由独立 dispatcher 承担。
- history 是独立查询模型，不复用 live event stream；full/incremental 必须产生相同记录 id 和内容。
- worker/cache/lock 的 key 包含 runtime、plane、revision、filesystem/root 身份；`AgentRuntime.dispose()` 必须释放 worker、lock、timer 和 subscription。
- raw JSON 只允许存在于 decoder/storage boundary，journal、projection 和 history consumer 只消费 typed payload。

## Public Contracts

### Event

- sealed `AgentEvent`：session、turn、text、tool、permission、question、auth、background work、usage、prompt acknowledgement。
- `EventSource`：runtime、acp、tui、headless、hook。
- `EventCursor`：稳定 source cursor；无原生 id 的来源使用 seat 内单调游标。
- `EventDraft` / `EventEnvelope`：eventId、seat、agentId、sequence、occurredAt、source、sourceCursor、nativeEventId、typed payload。
- `AgentEventCodec`：schema version、严格 round-trip、未知版本/损坏记录显式失败。
- `RuntimeEventJournal`：append、replay、seatsForSession；append 成功即可恢复。
- `RuntimeEventIngress`：native id 幂等、同键 payload 冲突检测、journal-before-publish。
- `EventPublisher`：live typed envelope stream；replay 与 live 使用同一类型。

### Driver / Projection

- `SeatChannel.events`：driver 在 decoder 边界产出的 typed content events。
- `RuntimeProjection`：纯 reducer，输出 attention、background work、turn、approval、usage、presence。
- `ProjectionRunner`：cursor、replay、live subscription、重复/乱序事件去重。
- `InteractionDispatcher`：permission/question/auth 的副作用与响应 future，不进入纯 reducer。

### History

- `HistoryReader`：locate、readPage、snapshots、resumeHandle。
- `HistoryContext` / `HistorySnapshot` / `HistoryPage` / `HistoryCursor` / `HistoryEntry`。
- `TranscriptLocator`、`TranscriptDecoder`、`IncrementalHistoryStrategy`、`HistoryWorkerFactory`、`ToolCallSemantics`。
- `SessionResumeStrategy` 沿用 Plan 7 契约，不在本阶段重复定义。
- `HistoryWorkerPool`：按 runtime/root 隔离，串行化同 key 请求，支持 timeout、crash discard 与 dispose。

## Tasks

### Task 1: Typed event 与 history 契约

**Files:** contracts `lib/src/events/`、`lib/src/history/`、barrel、对应测试与 purity gate。

- [x] 覆盖所有 event variant 的 round-trip、不可变性、未知 schema、tool patch null/empty 语义。
- [x] 实现 `AgentEvent`、`EventDraft`、`EventEnvelope`、`EventSource`、`EventCursor` 与 codec。
- [x] 实现 `EventStorage`、`RuntimeEventJournal`、`RuntimeEventIngress`、`EventPublisher` 窄端口。
- [x] 实现 history context/snapshot/page/cursor/entry、reader、locator/decoder/incremental/worker/tool semantics 契约。
- [x] 验证 contracts 无 Flutter、dart:io、cubit、app、bundle、agent-api 依赖。

**Acceptance:** 所有公共 value 不可变；raw map 仅存在于 codec/storage boundary；optional capability 缺失返回 null，required capability 缺失 fail closed。

### Task 2: Durable journal 与 ingress

**Files:** runtime `lib/src/events/`、host `client/lib/services/agent_runtime/event_storage_adapter.dart`、对应测试。

- [x] 迁移 JSONL tail/byte cursor/半行恢复算法，移除 static lock/cursor。
- [x] 实现 memory 与 file-backed `EventStorage`，提供 runtime 实例 journal。
- [x] 实现 per-seat 串行 append、独立 sequence、native id replay 索引与冲突检测。
- [x] 实现 journal-before-publish；append 失败不得发布。
- [x] 覆盖并发 append、Unicode、半行尾部、冷启动 replay、重复/冲突 native id、append failure。

**Acceptance:** 任意成功 append 均可 replay；同 seat sequence 连续；不同 seat/runtime/root 互不串扰；无 process-global mutable lock/cursor。

### Task 3: Projection 与 SeatRuntime 事件接线

**Files:** runtime projection/runner/dispatcher、`seat_runtime.dart`、`seat_runtime_signals.dart`、`agent_runtime.dart`、对应测试。

- [x] 实现纯 `RuntimeProjection` 与 `ProjectionRunner`，live/replay 结果一致。
- [x] 实现 `InteractionDispatcher`，从 reducer 中移除 approval hold/reply 副作用。
- [x] 扩展 `SeatChannel.events` 并更新所有 fake/composition。
- [x] `SeatRuntime` 记录 channel typed events与 lifecycle/turn/delivery 跃迁，generation 拒绝旧 channel 迟到事件。
- [x] `AgentRuntime` 拥有 ingress/journal/publisher/projection/worker，dispose 释放全部资源。

**Acceptance:** journal-before-publish；重复/乱序事件无副作用；迟到 generation 被拒绝；teardown 后无 worker、lock、timer、subscription 泄漏。

### Task 4: ACP / TUI / Headless typed decoder

**Files:** ACP `acp_seat_channel.dart`、TUI observation/decoder 与 seat channel、headless output decoder/seat channel、共用 fixtures 与测试。

- [x] ACP `session/update` 穷尽映射 text/tool/usage/permission/question/auth typed events。
- [x] TUI 增加 capability 注入的 structured observation decoder；无结构化来源时显式 unsupported，不猜测 tool/usage。
- [x] Headless raw/JSONL decoder 产生 typed text/tool/usage，finalize 不重复发布完整文本。
- [x] 同一 canonical fixture 在 ACP/TUI/headless/hook decoder 边界得到统一 event 形态。
- [x] 覆盖重复、乱序、cancel、permission hold、旧 generation 与无结构化来源。

**Acceptance:** raw wire/hook payload 不进入 journal/projection；文本不重复；tool patch 合并稳定；unknown usage 保持未知。

### Task 5: HistoryReader 与 runtime-owned workers

**Files:** runtime `lib/src/history/`、对应测试；app loader 仅提供边界适配参考，不切换生产入口。

- [x] 实现 `HistoryReader`、locate/readPage/snapshots/resumeHandle。
- [x] 实现 full/incremental 策略与 page cache，保证记录 id/内容一致。
- [x] 实现 `HistoryWorkerFactory` 注入和 runtime-owned pool、cache、per-key lock、timeout/crash/dispose。
- [x] 覆盖两个 runtime 同 session 不同 plane/revision/root 隔离、page-first/full 等价、worker crash/timeout/teardown。
- [x] 保持 `SessionResumeStrategy` 与 Plan 7 一致，history reader 不反向依赖 live event stream。

**Acceptance:** worker 不使用 adapter ID switch；无 process-global singleton；cache key 包含完整 runtime/root 身份；dispose 后请求 fail closed。

### Task 6: Gates、文档与最终验证

- [x] 更新 contracts/runtime/driver purity 与 dependency-closure 门禁。
- [x] 更新总计划索引 Plan 8 链接和真实状态。
- [x] 运行 format、相关包 analyze、定向测试、app analyze。
- [x] 按仓库规则运行一次 app 全量测试并等待真实摘要。
- [x] 执行 `git diff --check`、文件行数与工作树审查；未经用户明确授权不创建 commit。

**Acceptance:** 定向摘要均为 `All tests passed!`；app analyze 0 error；全量测试通过；未发生生产 switch、具体 agent 迁移或 legacy 删除。

## Test Matrix

- 契约：所有 event variant round-trip、未知 schema、tool patch 清空、usage 未知字段。
- journal：并发 append、seat sequence、冷启动 replay、Unicode offset、半行恢复、append failure 不 publish、native id 冲突。
- projection：live/replay 等价、sequence 去重、tool upsert、usage 不双计、无 cubit 依赖。
- driver：ACP/TUI/headless/hook 统一 typed event、重复/乱序、cancel、permission、generation fence。
- history：full/incremental id 一致、page-first/full 等价、runtime/root 隔离、worker crash/timeout/dispose。
- 架构：pubspec closure、纯 Dart 边界、无 process-global worker/cache/lock、源文件不超过 600 行。

## Out of Scope

- 11 个 agent descriptor/definition 与能力对等、bundle descriptor 生成、AppShell runtime assembler：Plan 9。
- 生产 ACP/TUI/headless/hook/history 流量切换：Plan 9。
- `CliToolRegistry`、旧 journal/projection、history loader、全局 worker singleton 的物理删除：Plan 10。
- durable prompt delivery 重写、旧 journal schema 兼容或 fallback。
- SFTP/SSH/WSL/container host adapter、remote secret channel：Plan 9。
- 分布式 runtime、resident daemon、动态插件。

## Execution Record

- 实施日期：2026-11-26 至 2026-11-27。
- 当前基线：Plan 7 提交 `a06e422f5`，工作树干净。
- 交付：typed event/codec/storage/journal/ingress/publisher/projection/dispatcher、`SeatChannel.events` 与 generation fence、HistoryReader/worker pool/cache/lock、ACP/TUI/headless typed decoder、共享 canonical fixture、纯 hook decoder 与 file storage adapter。
- 审查修复：interaction resolution 贯通 signal/event/journal/projection/dispatcher；ACP completion 保留完整 tool snapshot；TUI cancel fence 支持 delivery 关联；history 校验当前字节 revision 且 worker timeout 不等待卡住的 close；journal 对完整损坏记录 fail closed，并截断未终止的半行尾部。
- 生产边界：未切换 app ACP/TUI/headless/hook/history 流量，未迁移 11 个具体 agent，未删除 `CliToolRegistry` 或旧 journal/projection/history loader。
- 包级 analyze：contracts/runtime/ACP/TUI/headless 均为 `No issues found!`。
- 包级全量测试：contracts `+89`、runtime `+219`、ACP `+52`、TUI `+165`、headless `+53`，均为 `All tests passed!`。
- app 定向测试：hook decoder 与 event storage adapter `+6: All tests passed!`；四个新增 app 边界文件单独 analyze 为 `No issues found!`。
- app analyze：0 error；528 条既有 warning/info 仍在，本次新增文件无诊断。
- app 全量测试：`13:58 +12980 ~2: All tests passed!`，退出码 0。
- 限制：ACP 依赖提供 permission，但没有 question producer；TUI `respond` 明确 unsupported；无结构化 TUI 来源通过 `UnsupportedTuiEventDecoder` 显式关闭；`authChallenge` 只记录 typed auth，当前没有 driver producer，不猜测恢复协议；生产 hook gateway 保持 legacy。
- 行数审查：新增源码与门禁覆盖测试均不超过 600 行；既有 `seat_runtime_test.dart` 基线为 861 行，本次未做无关拆分。
- 提交策略：仅在用户明确授权后创建 Plan 8 commit。

```sh
cd client
dart analyze # 分别在 contracts/runtime/ACP/TUI/headless 包目录执行
dart run tool/run_tests.dart --package packages/teampilot-agent-contracts
dart run tool/run_tests.dart --package packages/teampilot-agent-runtime
dart run tool/run_tests.dart --package packages/teampilot-agent-acp
dart run tool/run_tests.dart --package packages/teampilot-agent-tui
dart run tool/run_tests.dart --package packages/teampilot-agent-headless
dart run tool/run_tests.dart test/services/agent_runtime/hook_event_decoder_test.dart test/services/agent_runtime/event_storage_adapter_test.dart
flutter analyze
dart run tool/run_tests.dart
```
