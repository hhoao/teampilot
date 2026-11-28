# Agent Execution Runtime 实施计划索引

- 日期：2026-11-25
- 设计依据：`docs/superpowers/specs/2026-11-25-agent-execution-runtime-design.md`
- 状态：Plan 1–9 已完成；Plan 10（legacy 删除/门禁）进行中

## 计划切分原则

这份终态设计覆盖多个独立子系统，因此不写成单个巨型计划。每个子计划必须：

- 独立编译、独立测试、独立提交。
- 阶段出口删除该阶段的临时旧形状，不形成永久兼容层。
- 只依赖前序计划已产出的精确契约。
- 保留现有用户可见行为，除非该计划明确负责 session schema 或内部模型切换。

## 子计划与依赖

| 顺序 | 子计划 | 目标 | 依赖 | 计划文件 |
|---|---|---|---|---|
| 1 | Agent Kernel / Manifest / Registry | 建立纯 Dart kernel、manifest、capability cardinality、descriptor/definition/registry 校验 | 无 | `2026-11-25-agent-kernel-manifest-plan.md` |
| 2 | Runtime Core / Seat State Machines | `AgentRuntime`、`SeatRuntime`、四个状态机、generation、生命周期与恢复 | 1 | `2026-11-25-agent-runtime-core-plan.md` |
| 3 | Protocol / Transport Contracts | 下沉 runtime 端口，建立 `ByteChannel → ProtocolDriver → SeatChannel` 与 local pipe transport | 2 | `2026-11-25-protocol-transport-contracts-plan.md` |
| 4 | ACP Driver Migration | 纯 Dart ACP driver：handshake/session/prompt/cancel/permission 与 SeatRuntime 内存集成 | 3 | `2026-11-25-acp-driver-migration-plan.md` |
| 5 | TUI / Headless Drivers | TUI full-screen 与 headless one-shot driver 接入同一 SeatRuntime | 3、4 | TUI: `2026-11-25-tui-driver-migration-plan.md`；Headless: `2026-11-25-agent-headless-driver-plan.md` |
| 6 | Launch / Resource / Apply | `LaunchIntent`、`ResourceSnapshot`、`ConfigPlan`、`ApplyPlan`、统一 applier | 1、2、5 | [2026-11-26-launch-resource-apply-plan.md](2026-11-26-launch-resource-apply-plan.md) |
| 7 | Provider / Credential / Session Domains | 拆分 provider/auth/model/UI/session-home/trust/security 窄能力 | 1、6 | [2026-11-26-provider-credential-session-domains-plan.md](2026-11-26-provider-credential-session-domains-plan.md) |
| 8 | Event / History Runtime | typed event plane、journal、projection、history reader、runtime-owned workers | 2、4、5 | [2026-11-26-event-history-runtime-plan.md](2026-11-26-event-history-runtime-plan.md) |
| 9 | Package Closure / Composition | 11 个 agent descriptor 闭环、bundle 生成 descriptors、AppShell runtime assembler | 1–8 | [2026-11-27-agent-package-closure-composition-plan.md](2026-11-27-agent-package-closure-composition-plan.md) |
| 10 | Legacy Deletion / Architecture Gates | 删除 legacy registry/facade/全局 hook/并行 transport map，完成全量门禁 | 9 | [2026-11-27-legacy-deletion-architecture-gates-plan.md](2026-11-27-legacy-deletion-architecture-gates-plan.md) |

## 关键依赖规则

- Plan 2 可以使用 Plan 1 的 kernel 类型，但不得复制一套身份或 registry。
- Plan 3 的 protocol/transport 契约放入 `teampilot-agent-contracts`，不得写回 kernel/runtime。
- Plan 4 的 ACP driver 只依赖 `ByteChannel` 与 contracts，不知道 local/SSH。
- Plan 5 的 TUI/headless driver 复用同一 `SeatChannel`，不新增并行 runtime。
- Plan 6 的 `ConfigPlan` 是 agent 级逻辑计划；`ApplyPlan` 是工作面执行计划，两者不合并。
- Plan 7 的 UI contribution 留在 Flutter UI 包，不进入 runtime 依赖闭包。
- Plan 8 复用现有 durable journal/delivery 机制，不推倒重来。
- Plan 9 之前不得删除 `CliToolRegistry`；Plan 9 的每个 agent 完成能力对等后才删除对应 legacy 装配。
- Plan 10 是最终删除阶段，所有兼容 facade、fallback、no-op required port 必须归零。

## 阶段出口标准

每个子计划完成时必须提供：

- package/app analyze 通过。
- 定向测试摘要为 `All tests passed!`。
- 架构门禁覆盖该阶段新增边界。
- 工作树干净，提交信息可追溯到子计划。
- 设计文档或架构文档同步更新。

## 当前状态

- Plan 1 已完成：Agent Kernel / Manifest / Registry。
- Plan 2 已完成：Runtime Core / Seat State Machines。
- Plan 3 已完成：Protocol / Transport Contracts。
- Plan 4 已完成：ACP Driver Migration。
- Plan 5A 已完成：Pure-Dart TUI Driver Migration。新增 `teampilot-agent-tui`，实现 `ProtocolDriver.attach(ByteChannel, ProtocolSessionContext)`、pure `TuiSurface`、full-screen paste/submit/ACK、readiness/dwell、activity、queue fences、hook/idle/cancel/exit 信号，以及 `CompositeSeatConnector + TuiProtocolDriver + SeatRuntime` 内存组合测试；未切换 app 生产流量，未删除 legacy TUI。
- Plan 5B 已完成：Pure-Dart Headless Driver Migration。新增 `teampilot-agent-headless`，实现单次 stdin 提交、half-close、增量输出解码、typed result、成功/失败/取消/超时终态、每 seat 独立 decoder factory，以及 `CompositeSeatConnector + HeadlessProtocolDriver + SeatRuntime` 内存组合测试；contracts 增加 stdin half-close port。未切换 app 生产流量，未删除 legacy headless。
- Plan 5 已完成：TUI / Headless Drivers（5A + 5B）。
- Plan 6 已完成：Launch / Resource / Apply。新增 `LaunchIntent`、`ResourceSnapshot`、`ConfigPlan`、`ApplyPlan`、统一 local/helper applier，并在 connector 中落实 apply-before-spawn；完成包分析、定向测试、app 分析与 app 全量测试（`09:14 +12974 ~2: All tests passed!`）。未切换 app 生产流量，未迁移 11 个具体 agent，未删除 `CliToolRegistry`；实现、验收记录与已知限制见 [Plan 6](2026-11-26-launch-resource-apply-plan.md)。
- Plan 7 已完成：Provider / Credential / Session Domains。建立纯 Dart typed provider/credential/session/trust/security 窄契约、runtime trust/security planner 与独立 Flutter UI contribution 合约包；完成包分析、定向测试、app 分析与 app 全量测试（`09:32 +12974 ~2: All tests passed!`）。未切换 app 生产流量，未迁移具体 agent，未删除 `CliToolRegistry`；实现、验收记录与已知限制见 [Plan 7](2026-11-26-provider-credential-session-domains-plan.md)。
- Plan 8 已完成并提交（`8f243fdc0`）：Event / History Runtime。建立 typed event/codec/journal/ingress/publisher/projection/dispatcher、独立 HistoryReader 与 runtime-owned workers，以及 ACP/TUI/headless/hook typed decoder；完成包分析、包全量测试、app analyze（0 error）与 app 全量测试（`13:58 +12980 ~2: All tests passed!`）。尚未切换 app 生产流量或删除 legacy；实现、验收记录与已知限制见 [Plan 8](2026-11-26-event-history-runtime-plan.md)。
- Plan 9 已完成：Package Closure / Composition。11 个 descriptor 自带包内 ACP/TUI/headless 能力；本地与远程 ACP/TUI、headless、hook/history 均接 package revision runtime；`AppAgentRegistry.executionRegistry` 提供包执行能力目录，执行链生产者不再从 `CliToolRegistry` 取执行能力；新增执行链/导入门禁。provider/session-home/plugin/profile/history 等非执行能力与 legacy 物理删除交给 Plan 10。见 [Plan 9](2026-11-27-agent-package-closure-composition-plan.md)。
- 生产 driver 迁移已完成（Plan 9）；Plan 10 进行中，最新提交 `3d0dc3c3f`：
  - Task 1 完成：`AgentUiFactory`、`runtimeLayoutDefaultTools`、
    `agentLstatHook`、`WorkspaceCliCache.bindingLookup` 全部归零。
  - Task 2 主体完成（`a1364b1ff`）：`AgentCatalog` +
    `AppHostCapabilitySource`，81 处消费者迁移；`executionRegistry`
    合并决策留待 Task 6 门禁。
  - Task 3 完成（`3d0dc3c3f`）：`AgentHostHooks` / `AgentLog.current` /
    `AgentProviderCatalogHost` / `AgentProfileInfrastructureHost` 归零，
    改为注入 `AgentHostEnvironment`。
  - Task 4 完成（`3d0dc3c3f`）：legacy launch 表示、session `acp` schema、
    五张并行 transport map 删除，收敛到 `ChatSeat`；全量
    `15:46 +12896 ~2: All tests passed!`。
  - Task 5 部分完成：5.4 `AgentIdentityRef → AgentId` 全库收敛；5.3 的
    lifecycle no-op 兜底、journal 进程级锁、cache binding 静态挂载、其余
    进程级锁表（`HomeStorage.locks` 共享注册表）全部清理。
    5.1 完成（MCP + Prompt + skills capability 均产出 `ApplyPlan`，app 新增
    `ConfigPlanApplier`，生产调用点全部 plan + apply；skills 通过新增
    `MaterializeDirectory` 支持外部目录 symlink→copy）。5.2（删除 ssh plan
    compiler）依赖 spec §10.4 远程 helper，待独立切片。
  - Task 6（验证与文档收尾）完成：app analyze 0 error、受影响定向测试
    全部通过、app 全量测试 `20261128T103648607-2709293-2f70`
    `17:59 +12900 ~2: All tests passed!`。
  - 剩余（明确延期，均有前置依赖）：5.2 删除 ssh plan compiler（远程 helper
    前置）；Task 2 的 21 条执行链 `AgentCatalog.instance` allowlist。
  见 [Plan 10](2026-11-27-legacy-deletion-architecture-gates-plan.md)。
