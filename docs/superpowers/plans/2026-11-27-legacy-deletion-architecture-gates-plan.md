# Legacy Deletion / Architecture Gates Implementation Plan

- 日期：2026-11-27
- 状态：进行中
- 设计依据：`docs/superpowers/specs/2026-11-25-agent-execution-runtime-design.md` 第 18–22 节
- 依赖：Plan 1–9 已完成；Plan 9 提交 `500b39197`

## Goal

把 Plan 1–9 留下的双轨形状清到零，只保留一条生产装配链：

```text
generated AgentDescriptor
  → EnvironmentRevision + AgentHostServices
  → kernel.AgentRegistry
  → AgentRuntime（每个 home-plane revision 一个）
  → SeatRuntime（每个 session/member 一个）
  → ACP / TUI / Headless / Hook / History 生产流量
```

本计划结束时，Spec §19 的删除项在 `client/lib`、`client/test`、`client/packages`
中归零；不再存在 legacy registry、bootstrap DTO、全局 host binding、并行
transport map、legacy launch 表示或 no-op required port。

## Current Baseline（2026-11-27）

- HEAD：`500b39197`，工作树干净。
- `CliToolRegistry.builtIn()`：81 处 / 68 文件。
- `AppAgentRegistry`：生产 catalog 与 `executionRegistry` 两套入口。
- `AgentHostHooks` / `AgentLog.current` / `AgentProviderCatalogHost` /
  `AgentProfileInfrastructureHost`：33 / 31 / 10 / 4 文件。
- 并行 transport map：`memberShells` 57、`memberAcpRuntimes` 23、
  `memberSshSessions` 7、`memberRemoteBusMounts` 3 文件。
- legacy launch 表示：`ShellLaunchSpec` 22、`CliHeadlessLaunchContext` 24、
  `AcpLaunchPlan` 5 文件。
- `AgentIdentityRef`：830 处引用（仅 `AgentId` 实现）。

## Task 1: 外围零散删除

### 1.1 `AgentUiFactory`

- [x] 删除 `teampilot-agent-api` 的 `AgentUiFactory` 与 `AgentDefinition.ui`。
- [x] 删除 11 个 agent package 中的 no-op `_*UiFactory` 与对应测试断言。
- [x] 门禁：purity 测试仍以字符串形式禁止 `AgentUiFactory` 重新进入 core。

**Acceptance:** api、11 个 agent 包与 app analyze 通过；agent definition
构造契约测试通过；不存在 no-op UI 实现。

### 1.2 外围全局绑定

- [x] `runtimeLayoutDefaultTools` → `transcriptSearchRoots` 改为 required
      `tools` 参数；唯一缺省调用点使用 `builtInDescriptorAgentIds`；删除
      top-level 可变变量。
- [ ] `WorkspaceCliCache.bindingLookup` → 删除静态挂载，缓存 binding 由调用方
      传入 `CacheLayoutCapability` 解析结果。**阻塞原因：** descriptor 尚未携带
      cache layout，`RuntimeLayout.ensureSessionInheritsCliCache` 仍需要 host
      解析结果；随 Task 2 的 host capability source 一起处理。
- [x] `agentLstatHook` → 删除全局 bridge；`FilesystemLstatFallback` mixin 让
      WSL/SFTP/manifest backend 直接提供 `lstat`，`agentLstat` 走 dynamic
      探测；移除 `filesystem.dart` 安装代码。

**Acceptance:** 三个符号在 lib/packages 归零；相关 storage/cache/lstat 定向测试
通过。

## Task 2: kernel registry 承载 host 能力

目标：`AppAgentRegistry` 不再是 api registry 的 app 单例，而是基于生成
descriptor 的 kernel `AgentRegistry`；host 能力通过 `AgentCapabilitySource`
进入同一条 capability 列表。

- [x] 新建 app 侧 `buildAppHostCapabilities` + `AppHostCapabilitySource`：从现有
      `built_in_cli_tools.dart` 的 `decorate` 逻辑与 legacy definition 中抽出
      provider host、session-home、plugin、prompt、MCP、hook support、cache
      layout、member-config、ACP settings 等 host 能力。
- [x] `AppAgentRegistry.configure` 改用
      `createAgentRegistry(AgentBuildContext(services: ...))`，删除
      api `AgentRegistry` / `createAgentDefinitions` 路径；`metadata` 改为 kernel
      manifest metadata。
- [x] `AppAgentExecutionHostServices` 实现 `AgentCapabilitySource`，把 host
      能力注入 descriptor 的 capability 列表；生产 runtime 不再使用
      `RegistryHostCapabilitySource(CliToolRegistry)`。
- [x] 测试 harness 用共享 `HomeStorage` 重建 `AppAgentRegistry`，cursor
      session-home 等 host 能力在测试中拥有真实 storage。
- [ ] `executionRegistry` 保持为无 host source 的静态执行 catalog（Plan 9
      设计）；是否合并到生产 revision registry 由 Task 6 的最终门禁决定。
- [ ] 迁移 81 处 `CliToolRegistry.builtIn()` 与 `CliToolRegistryScope` 消费者
      以及删除 legacy 类型：Task 4。

**Acceptance:** app 生产链不再出现 `builtIn()` / `register` / `decorate`
registry API；provider/session-history 等 host 能力仍可从 catalog 解析；
`execution_capability_source_gate_test` 的 Plan 10 豁免清单归零。

## Task 3: 全局 host hooks 归零

- [ ] 在 `AgentPorts` / `AgentBuildContext.services` 增加 typed host
      environment（transport failure、disk/local fs、session home、prompt hub、
      catalog allow entries、workspace trust、ssh login、private copy）。
- [ ] 11 个 agent package 从注入端口读取，不再访问 `AgentHostHooks` /
      `AgentLog.current` / `AgentProviderCatalogHost` /
      `AgentProfileInfrastructureHost`。
- [ ] app composition 只构造一次并注入；tests 使用显式 fake。
- [ ] 删除上述四个全局类/静态入口。

**Acceptance:** 无可变 top-level host binding；两个 runtime/storage/catalog
并存测试仍通过；agent 包纯度门禁通过。

## Task 4: legacy launch 与并行 transport map

- [x] ACP/TUI/headless 全部经 `LaunchIntent → LaunchPlan → ApplyPlan →
      SeatRuntime.start`；删除 `ShellLaunchSpec`、`AcpLaunchPlan`、
      `CliHeadlessLaunchContext` 三套表示。
      TUI argv 现在只在 seat 边界组装一次（`TuiLaunchCommand`），
      `TerminalSession.connect` 只 spawn；package TUI seat 从同一 spawn
      构建 kernel `LaunchPlan` 并启动 `SeatRuntime`。无 package TUI 能力的
      内嵌 PTY 仍由 `TerminalSession` 直接 spawn（transport 层）。
- [x] 删除 `CliTransport { pty, acp }`、`CliTransportCapability` 的 boolean
      transport 语义和 `AcpNoPtyFallbackCapability`；查询统一使用
      `(AgentProtocol, ExecutionTransport)`。
- [x] 删除 `memberShells` / `memberAcpRuntimes` / `memberSshSessions` /
      `memberRemoteBusMounts`；session/member 只通过 `SeatBinding` 访问运行态。
- [x] 删除 `AppSession.acp`、`SessionMemberBinding.acp`、`seed*MemberAcp`。

**Acceptance:** 生产只有一份 seat binding/runtime；本地/SSH ACP、TUI、headless
golden path 与 cancel/permission/resume/history 测试通过。

## Task 5: 目标直写与收尾

- [ ] `McpCapability.write` / `SkillCapability.materializeSkills` /
      `PromptCapability.materialize` 改为产出 `ApplyPlan`，删除直接 target IO。
- [ ] 删除 `apply_plan_ssh_compiler.dart` 及长期 bash/tar plan interpreter。
- [ ] 删除 production required no-op ports、process-global worker/cache/lock。
- [ ] 删除 app 对具体 agent package/symbol 的 import；只允许 bundle 生成物与
      contracts/UI contribution。
- [ ] `AgentIdentityRef` 收敛到 `AgentId`（含 `.agentId` 扩展的调用点）。

**Acceptance:** Spec §19 全部符号在 lib/test/packages 归零；dependency closure
与 import 门禁通过。

## Task 6: 验证与文档

- [ ] 所有包 `dart analyze`、app `flutter analyze` 0 error。
- [ ] 受影响定向测试 `All tests passed!`。
- [ ] app 全量测试一次通过；记录真实摘要与 run id。
- [ ] 更新程序索引 Plan 10 状态、本计划 Execution Record 与已知限制。
- [ ] `git diff --check`、工作树审查；未经用户明确授权不创建 commit。

## Out of Scope

- 新 CLI、新用户可见功能、运行时插件平台、resident daemon、分布式 runtime。
- 旧 session/provider 数据导入工具（独立显式工具，不进入 runtime fallback）。
- WSL/container 目标实现（当前 fail closed，保持现状）。

## Execution Record

- 2026-11-27：创建本计划；完成基线盘点（见 Current Baseline）。
- 2026-11-27：Task 1.1 完成。删除 `AgentUiFactory`、`AgentDefinition.ui` 与
  11 个 agent package 的 no-op 实现；`teampilot-agent-api` 定向测试
  `All tests passed!`（60 项），Claude package 测试 `All tests passed!`（9 项）。
- 2026-11-27：Task 3 完成。新增 `app_host_capabilities.dart`（host 能力
  贡献 + `AppHostCapabilitySource`）；`AppAgentRegistry` 改为生成 descriptor
  构建的 kernel `AgentRegistry`，host 能力经 `AppAgentExecutionHostServices`
  的 `AgentCapabilitySource` 进入同一条 capability 列表；`metadata` 改为
  kernel manifest metadata；生产 `ProductionAgentRuntimeOwner` 改用 host
  capability source，不再依赖 `RegistryHostCapabilitySource`。测试 harness
  用共享 storage 重建 catalog。验证：`flutter analyze` 0 error；registry/
  brand-icon/hook/cache parity、usage、execution gate、runtime owner、cursor
  session 定向测试通过；app 全量测试 `16:53 +13039 ~2: All tests passed!`。
- 2026-11-27：包级验证：api（60）、claude（9）、codex（5）、cursor（5）、
  flashskyai（5）、gemini（5）、qoder-cn（3）通过。antigravity/codebuddy/
  grok/qoder/opencode 的独立包测试在基线即因 `teampilot_agents_bundle`/
  `http` 未声明依赖与 `flutter_pty_new` 版本不匹配而无法编译，与本次改动无关。
- 2026-11-27：`WorkspaceCliCache.bindingLookup` 的数据已由 kernel
  `CacheLayoutCapability` 提供，但静态挂载仍在；随 81 处消费者迁移一起删除。
- 2026-11-27：legacy registry 删除（Task 2 收尾 + Task 4 前置）完成。
  - 删除 app 层 `CliToolRegistry`、`CliToolRegistryScope`、
    `built_in_cli_tools.dart`、`AppAgentRegistry`；新增
    `agent_ports/agent_catalog.dart`（`AgentCapabilityCatalog` 窄接口 +
    `AgentCatalog` + `AgentCatalogScope`）与
    `agent_ports/app_host_capabilities.dart`。
  - 迁移 81 处 lib 消费者与 201 个测试文件：`CliToolRegistry.builtIn()` →
    `AgentCatalog.instance`，`CliToolRegistryScope` → `AgentCatalogScope`，
    `CliToolDefinition` → 测试 `TestCliTool`（= `CliToolDefinition` 别名），
    `*CliTool` → `TestAgentCatalog.register` + `registerBuiltInCliTools` 测试
    辅助。`flutter analyze` 0 error。
  - `AgentCatalog.instance` 改为惰性默认构建（等价 legacy `builtIn()`：package
    descriptor + `storage:null` host 能力）；storage-backed `configure` 权威
    覆盖（即便先有 noop 默认），并重新安装 `AppAgentPorts.installCatalogHost`
    以恢复 provider catalog 解析。
  - qoder-cn kernel descriptor 补齐：复用 qoder 包
    `QoderCliTool(flavor: QoderFlavor.cn)` 的通用能力集，保留 CN 专属
    ACP/team/hook/headless；`teampilot-agent-qoder-cn` 新增
    `teampilot_agent_qoder` 依赖。
  - 已知限制（未在本次删除）：`CliToolDefinition` / `*_cli_tool.dart` /
    `CliBootstrap` DTO / `built_in_capabilities.dart` 仍被包 descriptor 与
    boot 依赖，删除需整体重写各包 tool 层（另行排期）。
    `execution_capability_source_gate_test` 的 allowlist 因上述迁移由 5 项
    增至 21 项，后续 `executionCapability` 迁移需将其归零。
    qoder-cn 独立包测试因传递依赖 `flutter_pty_new` 版本不匹配无法编译（与
    antigravity/codebuddy/grok/qoder/opencode 同属既有问题）。
- 2026-11-28：Task 4 大部分完成（未提交）。
  - 4A transport 语义：kernel `AgentManifest.ptyFallback` + `(protocol,
    transport)` 查询；删除 `CliTransport`、`CliTransportCapability`、
    `AcpNoPtyFallbackCapability` 及 2 个测试文件；app/包调用点改为
    `supportsProtocol` / `canChooseProtocol` / `supportsPtyFallback`。
  - 4B-ACP：删除 legacy `AcpSessionRuntime`、`AcpLaunchPlan`、
    `AcpAgentConnection`、`AcpAgentSession`、`acp_launch_wiring.dart` 与
    `acp_proxy_session_meta`/`acp_host_mcp_permission` 死代码；生产 ACP 只走
    `PackageAcpSessionRuntime`，错误分类改为 `acpd.RpcError`；删除 6 个依赖
    legacy runtime 的测试/集成 smoke 文件。
  - 4B-headless：合并 `CliHeadlessLaunchContext` 与
    `HeadlessProvisionContext` 为单一 `HeadlessLaunchContext`，`provision`
    与 argv 组装共用同一请求；删除旧文件与 typedef。
  - 4C-transport maps：`ChatTab` 的 5 张并行 map 改为单一
    `Map<String, ChatSeat>`（`lib/services/chat/session/chat_seat.dart`）；
    `ChatSeat.binding` 由 `PackageAcpSessionRuntime` /
    `ProductionTuiSessionRuntime` 暴露的 `SeatBinding` 计算；迁移 lib 23 个
    文件与 test 34 个文件。
  - 4C-schema：`AppSession` / `SessionMemberBinding` / `SessionListEntry`
    的 `acp` boolean 改为 `AgentProtocol protocol` + `isAcp` getter，持久化键
    改为 `protocol`；删除 4 个 `seed*MemberAcp` 参数，改用
    `MemberAcpSeed`（`memberAcpSeedOf` 测试辅助）。
  - 验证：`flutter analyze` 0 error；定向测试（registry/ACP/headless/
    repository/ChatTab/rewind/automation/pages）全部通过。
  - 全量回归修复（Task 3/4 合并后的首次全量共 11 个失败）：
    - 4 个 config-profile / cursor overlay 测试仍在用未注入 host
      environment 的 host 构造（`ClaudeProviderHost`、`OpencodeProviderHost`、
      `CursorHomeProvisioner`），Task 3 删除全局 prompt hook 后 promptHub 为
      null；测试改为显式传入 `buildAppHostEnvironment(...)`。
    - `app_shell_smoke_test` 在删除 legacy ACP 后没有 package runtime owner；
      为 `ChatCubit`/`buildSessionLaunchService` 增加 `acpRuntimeFactory`
      测试缝（`SessionLaunchService` 已有），smoke 注入 idle runtime，仍走
      真实 ACP attach/staging 路径但不 spawn CLI。
    - 6 个 team-config 页面测试暴露 Task 2 registry 迁移遗留 bug：
      `TeamMemberConfigFormState` 在 `initState` 调用
      `AgentCatalogScope.of(context)`；改为 `didChangeDependencies` 首次加载
      （新增 `_userAgentsRequested` 防重复）。
  - 全量复跑通过：`20261128T024455987-434242-0b4a` →
    `16:41 +12896 ~2: All tests passed!`；`flutter analyze` 0 error
    （仅剩 4 个未改动文件的既有 warning）。
- 2026-11-28：Task 4 收尾完成（未提交）。
  - 删除 `shell_launch_spec.dart` 与 `ShellLaunchSpec`；staging 返回
    `PreparedSeatLaunch`（`SeatLaunchConfig` + `CliLaunchContext`）与
    `PreparedSeatConnect`（`seat_launch_config.dart`）。legacy `LaunchPlan`
    改名 `SeatLaunchConfig`，与 kernel `LaunchPlan` 不再重名。
  - 新增 `TuiLaunchCommand` 与
    `LaunchCommandBuilder.prepareTuiLaunchCommand`：executable/argv/
    normalized env/cwd/WSL/`--cd`/launchCli 只在 seat 边界解析一次；
    `TerminalSession.connect` 不再接收 team/member/spec，只 spawn 命令。
    `SessionShellConnector` 在 SSH 约束后构建命令，并把同一
    `PreparedTerminalSpawn` 交给 `ProductionTuiSessionRuntime` 构建 kernel
    `LaunchPlan`。
  - `remote_ssh_launch_constraints` 改收/回 `PreparedSeatLaunch`；ACP staging
    改读 `launch.config` / `launch.launchContext`。
  - 验证：`flutter analyze` 0 error（仅 4 个既有 warning）；
    `ShellLaunchSpec` / `shell_launch_spec` / `AcpLaunchPlan` /
    `CliHeadlessLaunchContext` 全库归零；全量
    `20261128T082219888-1462479-bbe8` →
    `15:46 +12896 ~2: All tests passed!`。
  - 说明：无 package TUI capability 的内嵌 PTY 仍由 `TerminalSession` 直接
    spawn（transport 层），但只消费唯一 `TuiLaunchCommand`。
