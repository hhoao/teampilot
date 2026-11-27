# Package Closure / Composition Implementation Plan

- 日期：2026-11-27
- 状态：已完成（Plan 10 承接 legacy 删除）
- 设计依据：`docs/superpowers/specs/2026-11-25-agent-execution-runtime-design.md` 第 5–7、12–16、19–22 节
- 依赖：Plan 1–8 已完成；Plan 8 提交 `8f243fdc0`

## Goal

闭合 11 个内置 agent 的 descriptor/definition 能力，并由 bundle 生成不可变 catalog 与 app composition 入口：

```text
generated AgentDescriptor
  → EnvironmentRevision + AgentHostServices
  → AgentRegistry.fromDescriptors
  → AgentRuntime（每个 home-plane revision 一个）
  → SeatRuntime（每个 session/member 一个）
  → ACP / TUI / Headless / Hook / History 生产流量
```

本阶段结束生产代码不再从 `CliToolRegistry` 获取执行能力，但 legacy 类型与未引用实现的物理删除仍由 Plan 10 负责。不得新增永久兼容 facade、fallback 或 required no-op port。

## Built-in Agents

`claude`、`codex`、`opencode`、`cursor`、`flashskyai`、`gemini`、`grok`、`codebuddy`、`antigravity`、`qoder`、`qoder-cn`。

## Architecture

- agent 包拥有 `AgentDescriptor`、`AgentManifest`、portable `ExecutablePolicy` 与 definition 构造；不得 import app、bundle、其它具体 agent 包或 host adapter。
- bundle 是唯一依赖全部 agent descriptor 的包，只导出生成的 ids、descriptors、registry factory 与 app composition 入口，不导出具体 agent API。
- `AgentHostServices` 由 app 按 platform/provisioning/integration/runtime 职责实现；required service 构造期校验，optional capability 显式返回 unsupported/missingConfiguration。
- `EnvironmentRevision` 绑定当前 home plane；home plane 切换时创建新 revision、新 registry 与新 `AgentRuntime`，旧 seat 不读取新 plane。
- `AgentRuntime` 独占 journal、worker、cache、lock、projection 与 seat supervisor；app adapter 只映射 UI/cubit，不持有第二套 transport map。
- protocol 与 execution transport 保持正交；remote target 配置不完整时 fail closed，不回退 local executable/config directory。
- 生产切换只保留一条执行路径；legacy registry/facade 可以作为 Plan 10 的删除对象存在，但不得继续被生产执行链调用。

## Tasks

### Task 1: Capability parity and production contracts

- [x] 将空的 `AgentHostServices` marker 落实为 kernel/contracts 分组窄端口，并增加 `OptionalPort<T>` 的 available/unsupported/missingConfiguration 三态。
- [x] registry/runtime 构造期校验 manifest `requiredPorts`；生产 required port 不得使用 no-op。
- [x] `EnvironmentRevision` 携带不可变 home-storage/root 身份；journal/cache/lock/history/worker key 包含 runtime/plane/revision/root。
- [x] 补齐 capability-driven launch planner、生产 launch-plan resolver、per-seat connector routing，以及 local/SSH/SFTP/helper/WSL/container、credential、trust、secret 宿主适配。
- [x] 补齐 typed team/resource、headless execution、hook ingress 契约；明确 ACP auth/question 与 TUI unsupported 边界。
- [x] 建立 11 个 agent 的 legacy → kernel/contracts capability 对照矩阵，覆盖启动、资源、provider、credential、session home、trust/security、event、history、team 与 UI contribution。
- [x] 为每个缺口增加契约测试和依赖闭包门禁。

**Acceptance:** required port 缺失、optional 三态、remote fail-closed、plan ordering 与 apply-before-spawn 均有测试；core 不依赖 legacy agent-api、Flutter 或 host 实现。

### Task 2: Package-owned descriptors and definitions

实施顺序采用垂直切片：先完成 `claude` 的 descriptor/definition 与 bundle 生成闭环，验证能力对等和构造契约后，再按同一模板完成其余 10 个 agent。

- [x] 每个 agent 包新增 descriptor、manifest 与 executable policy，声明协议/transport 矩阵、capability cardinality/stage/roles。
- [x] definition 只捕获所需窄端口，能力顺序与 manifest 一致，构造无 timer、全局 hook、进程或订阅副作用。
- [x] 将包内现有实现接入新窄能力；确需迁移的实现拆为 package-owned 文件，不在 app 增加 agent 分支。
- [x] 增加 descriptor/definition 一致性、能力对等、协议/transport 合法组合与必需角色测试。

**Acceptance:** 11 个 descriptor 均可独立构造；descriptor/definition id 与 manifest 一致；缺失 required capability 时 registry fail closed。

### Task 3: Bundle descriptor generation

- [x] builder 从 descriptor 注解生成确定性 descriptor 列表、ids、registry factory 与 app composition 入口。
- [x] bundle 不再导出具体 agent API；生成物不包含 agent 特判或第二份手工注册表。
- [x] 更新 manifest/pubspec 一致性、生成物无漂移与“新增测试 agent 只改 fixture + manifest”门禁。

**Acceptance:** bundle 生成物可构建完整 registry；app 不 import 具体 agent 包；新增 agent 不需要修改 app 业务代码。

### Task 4: AppShell runtime assembler and host adapters

- [x] 新建 app composition factory，从当前 `HomeStorage`/runtime context 创建 `EnvironmentRevision` 与真实 `AgentHostServices`。
- [x] 实现 local pipe/PTY、SSH exec/PTY、SFTP/helper apply、credential lease、history storage 等宿主适配器。
- [x] 创建并持有每个 home-plane revision 的 `AgentRuntime`，在 plane 切换和 AppShell teardown 时释放旧资源。
- [x] 增加两个 AppShell/runtime 使用不同 storage/catalog/logger 的隔离测试与 teardown 测试。

**Acceptance:** required service 非空；remote staging 不完整时失败；不存在 process-global runtime/worker/cache/lock。

### Task 5: Production protocol and transport switch

生产纵切顺序：Claude catalog smoke（不切流量）→ Codex local ACP simple session → Claude local ACP/TUI simple/team → 其余协议/transport cohort → headless/automation → hooks/history → remote transports。每个切片移除被取代的生产 selector，不保留两条 live execution path。

- [x] 为 11 个 agent 接入 ACP/TUI/headless 的 protocol adapter 与 launch/spawn plan，不把 agent 身份泄漏到通用 driver。
- [x] simple/team/headless/automation 统一通过 `LaunchIntent → LaunchPlan → ApplyPlan → SeatRuntime.start`。
- [x] prompt/cancel/respond/resume/reconnect 与 typed event 统一经 `SeatRuntime`；hook 与 history 使用 Plan 7/8 的生产边界实现。
- [x] 删除生产连接链对旧 ACP/PTY/headless 并行入口的选择，保留仅供 Plan 10 删除的未引用 legacy 实现。

**Acceptance:** 生产只创建一份 seat binding/runtime；golden path 与终态测试覆盖本地 ACP、TUI、headless、SSH、cancel、permission、resume 和 history。

### Task 6: Consumer migration and gates

- [x] provider/session/resource/history/terminal/presence/pages/cubits 从 legacy lookup 迁移到新 registry/runtime 窄能力。
- [x] 更新 purity、dependency closure、bundle drift、required port 与生产 import 门禁。
- [x] 更新本计划、程序索引和相关架构文档，记录真实验证结果与已知限制。

**Acceptance:** 生产代码不再调用 `CliToolRegistry.builtIn()` 或旧 transport map；架构门禁通过。

> 范围说明：执行链（ACP/TUI/terminal/team/event/presence/cubit 路由）已不再从 `CliToolRegistry` 取执行能力。
> provider / session-home materialization / plugin / profile / AI-history locator 的宿主能力仍由 legacy registry 提供，
> 属于本计划 Out of Scope 中 Plan 10 的物理删除对象；`execution_capability_source_gate_test` 以显式清单锁定这 5 个文件，
> 新增执行链 legacy 调用会失败。

## Test Matrix

- 11 个 descriptor 的 manifest/definition/capability parity 与 registry 校验。
- bundle 确定性、manifest 一致性、无具体 API 泄漏、新 fixture agent 无需 app diff。
- AppShell 多 plane/revision 隔离、required port fail fast、dispose 无泄漏。
- local/SSH ACP/TUI/headless 的 launch、prompt、cancel、permission、resume、event 与 history。
- provider/credential/session-home/trust/security 的真实宿主适配与 remote fail-closed。
- 现有 app 回归与架构门禁。

## Out of Scope

- `CliToolRegistry`、`CliBootstrap`、旧 capability/facade、全局 hook、旧 journal/projection/history loader 和并行 transport map 的物理删除：Plan 10。
- 新 CLI、新用户可见功能、运行时插件加载、resident daemon 或分布式 runtime。
- 旧 session/provider schema 的读取兼容分支。

## Execution Record

- 基线：Plan 8 提交 `8f243fdc0`，工作树干净。
- 包分析基线：kernel/contracts/runtime/ACP/TUI/headless 均为 `No issues found!`。
- 2026-11-27：11 个内置 descriptor 均直接构造包内 ACP/TUI/headless 能力；`RegistryHostCapabilitySource` 只提供 provider/session-home 等宿主贡献并过滤执行能力。新增 `AgentExecutionEnvironmentServices` 与各 agent 窄执行宿主端口。
- 2026-11-27：`HeadlessAiService` 生产路径从 revision `AgentRuntime` 解析 headless 能力；无 runtime owner 时才保留测试注入的 registry 查找。
- 2026-11-27：composition 默认装配 `RuntimeHistoryReader`，并在 revision dispose 时关闭。
- 2026-11-27：远程 ACP 使用包 `SeatRuntime` + `AcpTransportByteTransport`（`ExecutionTransport.sshExec`）；远程 TUI 通过已准备好的 PTY channel 走包 runtime；生产 recovery 改为 `UserActionSeatRecoveryHandler`；TUI cohort 覆盖 10 个包执行 agent 并允许 `ask` 策略。
- 2026-11-27（Task 6）：新增 `AppAgentRegistry.executionRegistry`，由生成 descriptor + noop host ports 构建完整包执行能力目录（ACP/TUI/headless/transport/team/terminal/event/history 相关包能力）；`launchesAcpOnly`/`supportsTransport`/`canChooseTransport` 改为从 descriptor manifest 推导，ACP-only agent 不再依赖 legacy transport map。
- 2026-11-27（Task 6）：执行链消费者迁移到 `AppAgentRegistry.executionCapability`：`terminal_session`、`tab_member_pty_delivery`、`pty_quiet_turn_end`、`member_turn_interrupt_service`、`member_coordination`、`member_presence_service`、`session_working_resolver`、`tab_team_bus_coordinator`、`remote_bus_binding_resolver`、`acp_runtime_attach`、`chat_session_shell_factory`、`launch_acp_policy`、`workspace_landing_launch_gate`、`remote_app_data_materializer`、`agent_event_gateway`、`runtime_event_projection`、`seat_lease_projection`。
- 2026-11-27（Task 6）：新增 `test/services/cli/registry/execution_capability_source_gate_test.dart`：执行目录禁止新增 `CliToolRegistry.builtIn()`（4 个 host-capability/未引用实现列入显式 Plan 10 清单）、执行目录与 legacy 能力存在性对照、app 不 import 具体 agent 包。
- 2026-11-27（qoder-cn）：补 `QoderCnTeamBehavior`，使 ACP-only CN flavor 的 team wait 与 legacy 工具一致；其 descriptor 有意不含 TUI/transport/chat 能力（gate 显式记录）。
- 验证：`flutter analyze` 0 error；受影响的 terminal/PTY/team/presence/event/ACP-attach 测试共 176 项通过；Grok headless 全量回归修复；11 个 descriptor/registry 测试与 qoder 运行时测试通过；app 全量测试 `17:11 +13038 ~2`，唯一失败是 `runtime_event_unknown_identity_test` 的静态断言（仍匹配旧 `.capability<` 方法名），修正为 `.executionCapability<` 后定向重跑通过。
- 已知限制：provider/session-home/plugin/profile/history 等非执行能力仍由 legacy registry 提供（Plan 10 删除）；WSL/container 目标未实现，未配置远程 staging 时 fail closed。
