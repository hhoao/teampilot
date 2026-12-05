# Legacy Deletion / Architecture Gates Implementation Plan

- 日期：2026-11-27
- 状态：已完成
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
- [x] `WorkspaceCliCache.bindingLookup` → 删除静态挂载，缓存 binding 由调用方
      传入 `CacheLayoutCapability` 解析结果。2026-11-28 完成：静态
      `bindingLookup` / `bindingFor` 删除；`RuntimeLayout.ensureSessionInheritsCliCache`
      与 codex/opencode 包装方法改收 required `bindings`；codex/cursor/opencode
      包分别导出 `codexCacheBindings` / `cursorCacheBindings` /
      `opencodeCacheBindings` 供定义与 materializer 共用。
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
- [x] `executionRegistry` 保持为无 host source 的静态执行 catalog；
      执行链通过窄 `AgentExecutionCapabilities` 视图注入，不再读取 host catalog。
- [x] 迁移 81 处 `CliToolRegistry.builtIn()` 与 `CliToolRegistryScope` 消费者
      以及删除 legacy 类型：Task 4。

**Acceptance:** app 生产链不再出现 `builtIn()` / `register` / `decorate`
registry API；provider/session-history 等 host 能力仍可从 catalog 解析；
`execution_capability_source_gate_test` 的 Plan 10 豁免清单归零。

## Task 3: 全局 host hooks 归零

> 2026-11-28 完成并提交（`3d0dc3c3f`）：以下四项均已落地。此前复选框未同步。

- [x] 在 `AgentPorts` / `AgentBuildContext.services` 增加 typed host
      environment（transport failure、disk/local fs、session home、prompt hub、
      catalog allow entries、workspace trust、ssh login、private copy）。
- [x] 11 个 agent package 从注入端口读取，不再访问 `AgentHostHooks` /
      `AgentLog.current` / `AgentProviderCatalogHost` /
      `AgentProfileInfrastructureHost`。
- [x] app composition 只构造一次并注入；tests 使用显式 fake。
- [x] 删除上述四个全局类/静态入口。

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

### 5.1 资源 capability 产出计划

- [x] MCP + Prompt 资源计划化（5.1a，2026-11-28 完成）：
      `McpCapability.write` → `planConfig`，`PromptCapability.materialize` →
      `plan`，capability 只读已有配置/目标状态并产出 `ApplyPlan`；app 新增
      `ConfigPlanApplier`（`PlanInterpreter` + api fs→contracts fs 适配）执行。
      生产调用点（`CliResourceProvisioner`、`McpRegistryService`、
      `PromptHubService`、cursor/opencode 插件 capability）全部改为
      plan + apply；staging 仍由同一 `ManifestFilesystem` 记录操作，因此
      `LaunchManifest → ManifestExecutor` 链保持不变且无双轨。
      cursor overlay-only 路径通过 `PromptMaterializeContext.planTarget`
      携带目标 plane；插件 provisioning 通过
      `PluginProvisionContext.configPlanExecutor` 注入执行器。
- [x] MCP 凭据合并与 stale project bus 清理计划化（5.1b-MCP，2026-11-28
      完成）：
      - `McpCapability.mergeAppCredentials` → `planAppCredentials`；
        `McpCredentialsStore.mergeInto` / `mergeOAuthEnvInto` 改为内容
        helper `mergedCredentialsContent` / `mergedOAuthEnvContent`。
      - `McpCapability.maybeRemoveStaleProjectTeammateBus` →
        `planStaleProjectTeammateBusRemoval`；api 顶层
        `planRemoveClaudeProjectMcpServers` 为每个 project root 产出独立
        `ApplyPlan`（workRoot = project root），app 三处调用点与
        `SessionConnectOrchestrator` 改为 plan + apply。
- [x] 5.1b 剩余目标直写：`SkillCapability.materializeSkills`（2026-11-28
      完成）：
      - contracts 新增 `MaterializeDirectory` op：`path` 相对 workRoot，
        `source` 为外部绝对目录；`AgentWritableFileSystem.createLink` 改为
        返回 bool，并新增 `copyTree`；interpreter 优先建链、后端不支持时
        递归复制，`MaterializeDirectory` 走非跟随末级链接的 `resolveNode`
        校验；journal 校验 link 目标或复制目录存在。
      - `SkillCapability.materializeSkills` → `planSkills`（返回
        `SkillMaterializePlan{plan, linked, errors}`），共享 mixin 产出
        stale 删除 + `MaterializeDirectory` 计划；删除
        `ResourceMaterializer` / `LinkStrategy` 直写实现及测试。
      - `ResourceProvisioningService` / `CliResourceProvisioner` 改为
        plan + `ConfigPlanApplier`；缺失 source 仍作为启动 warning。
      - staging 经 `ManifestFilesystem` 记录为 manifest symlink/copyTree，
        远程 launch 改由同一 ApplyPlan helper 执行（见 5.2）。

### 5.2 删除 ssh plan compiler

- [x] 实现 spec §10.4 远程 ApplyPlan helper：canonical plan 与 blobs 经 stdin
      发送，helper 复用 `LocalPlanApplier` / `PlanInterpreter`；SFTP 只上传
      helper 二进制，不解释 plan。
- [x] 新增 `SshRemotePlanEndpoint`：按远程架构选择 Linux x64/arm64/arm helper，
      以版本 + sha256 缓存，上传后 `chmod/mv`，执行前校验 protocol version；
      root identity、plan digest、blob digest 与 journal replay 均 fail closed。
- [x] Linux/Windows CMake、macOS bundle script 与 Android res/raw 打包三种架构
      helper；Android 通过 MethodChannel 读取随包二进制，避免 SSH Always-on
      平台找不到 helper。开发可用 `TEAMPILOT_APPLY_PLAN_HELPER_DIR` 指向构建产物。
- [x] 删除 `apply_plan_ssh_compiler.dart`、`manifest_ssh_flush_plan.dart`、
      `manifest_ssh_overlay.dart` 及其专属测试；`ManifestExecutor` 远程分支
      改走 `RemotePlanEndpoint`，本地分支保持 `WorkPlaneApplier`。

### 5.3 no-op port 与进程级 worker/cache/lock

- [x] `AgentCatalog.lifecycleFor` 删除 `NoopCliSessionCapability` 兜底；
      缺少 `CliSessionCapability` 时 fail fast（修复 secret materialization
      的静默 no-op 路径）。
- [x] `FileRuntimeEventJournal` 的 seat lock/cursor 从进程级 static 改为
      实例持有；同一物理 journal 的多实例（独立 filesystem view）通过显式
      `JournalSeatState` 共享，保留并发 append 串行化保证。
- [x] `WorkspaceCliCache.bindingLookup` 静态挂载删除（见 1.2）。
- [x] 其余进程级锁表：`ConfigProfileService._nativePluginLocks`、
      `PluginBundlePoolService._reconcileLocks`、`MarketplaceSharedStore._locks`、
      `FailedMessageStore` / `ComposeDraftStore` / `SessionTeamCounter` 的
      `LockPool`、`ManagedProviderStorageLock` / `ManagedProviderIdDeletionBarrier`。
      由 `HomeStorage` 拥有的 `RuntimeLocks` 注册表（按命名空间的 `LockPool`
      + 按类型的 helper）承载：单次构造的服务在生产调用点注入
      `storage.locks.pool(...)`，删除 `managed_provider_storage_lock.dart`；
      删除屏障与 revision 计数器改为按 plane 共享的实例（`locks.helper`）；
      依赖跨实例串行化的测试改为共享同一 `HomeStorage` / `LockPool`。

### 5.4 import 与身份收敛

- [x] app 对具体 agent package/symbol 的 import：`execution_capability_source_gate_test`
      的 “app imports no concrete agent package” 门禁在 lib 内 0 offender。
- [x] `AgentIdentityRef` 收敛到 `AgentId`（含 `.agentId` 扩展）：删除
      `teampilot-common` 的 `AgentIdentityRef` 接口与 `AgentIdentityRefAgentId`
      扩展；lib/test/packages 全库 0 引用。

**Acceptance：** 5.1b（skills 直写）与 5.2（ssh plan compiler）均已完成，
Spec §19 全部符号在 lib/test/packages 归零；dependency closure 与 import
门禁通过。

## Task 6: 验证与文档

- [x] 所有包 `dart analyze`、app `flutter analyze` 0 error。
      注：antigravity/opencode 单包 analyze 仍有既有的未声明依赖错误
      （`teampilot_agents_bundle` / `http`），与基线相同。
- [x] 受影响定向测试 `All tests passed!`。
      注：contracts 全量 purity 仍有 3 个既有基线失败（`event_codec.dart` /
      `event_codec_test.dart` 超过 600 行、`agent_event.dart` 暴露 raw map），
      与本次 ApplyPlan 改动无关；`apply_plan_test.dart` 7 项全部通过。
- [x] app 全量测试一次通过；记录真实摘要与 run id。
- [x] 更新程序索引 Plan 10 状态、本计划 Execution Record 与已知限制。
- [x] `git diff --check`、工作树审查；未经用户明确授权不创建 commit。

## Out of Scope

- 新 CLI、新用户可见功能、运行时插件平台、resident daemon、分布式 runtime。
- 旧 session/provider 数据导入工具（独立显式工具，不进入 runtime fallback）。
- WSL/container 目标实现（当前 fail closed，保持现状）。
- 非 Linux/glibc 远程主机，以及 x64/arm64/arm 之外的远程架构：helper 当前
  fail closed，不回退到 bash/tar 解释器。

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
- 2026-11-28：Task 3 复核确认完成（随 `3d0dc3c3f` 提交）。此前 2026-11-27
  的记录标题误写为 Task 3、内容实为 Task 2；本次同步复选框。复核结果：
  `AgentHostHooks` 仅剩注释、`AgentLog.current` /
  `AgentProviderCatalogHost` / `AgentProfileInfrastructureHost` 在
  lib/test/packages 均为 0 引用，host 能力经 `AgentHostEnvironment` 注入。
- 2026-11-28：Task 5.4 完成（未提交）。
  - `AgentIdentityRef` → `AgentId` 全库收敛：删除 `teampilot-common` 的
    `AgentIdentityRef` 接口与 `AgentIdentityRefAgentId` 扩展，`AgentId`
    成为唯一身份类型；迁移 361 个 Dart 文件（lib 190 / test 123 /
    packages 48），删除 148 处 `.agentId` 扩展调用并修复 17 处
    `x?.agentId` 机械替换残留；`lib/models/agent_identity.dart` 不再导出
    扩展。
  - 验证：`flutter analyze --no-fatal-infos --no-fatal-warnings` 0 error
    （仅 4 个未改动文件的既有 warning）；common/kernel/api/contracts/
    runtime/acp/tui/headless/ui/bundle analyze 无新增 error
    （antigravity/opencode/builder 的既有缺依赖错误不变）。
  - 定向测试：models/repositories/cli-registry/widgets-cli/identity +
    storage/runtime_layout + agent_runtime journal + chat launch/session/
    cubits/cli 共 2797 项 `All tests passed!`；codex/cursor 包测试通过。
- 2026-11-28：Task 5.3 部分完成（未提交）。
  - `AgentCatalog.lifecycleFor` 删除 `NoopCliSessionCapability` 兜底，
    缺少 `CliSessionCapability` 时 fail fast。
  - `FileRuntimeEventJournal` seat lock/cursor 改为实例状态；同一物理
    journal 的多实例通过显式 `JournalSeatState` 共享，保留并发 append
    串行化保证。
  - `WorkspaceCliCache.bindingLookup` 静态挂载删除（原 Task 1.2 阻塞项）：
    `RuntimeLayout.ensureSessionInheritsCliCache` 与 codex/opencode 包装
    方法改收 required `bindings`；codex/cursor/opencode 包导出
    `codexCacheBindings` / `cursorCacheBindings` / `opencodeCacheBindings`
    供定义与 materializer 共用。
  - 定向测试：storage（runtime_layout / workspace_cli_cache /
    cache_layout equivalence）、agent_runtime、chat launch/connect、
    lifecycle gate 全部通过。
  - 未完成项与阻塞原因见 Task 5.1/5.2/5.3 列表。
- 2026-11-28：Task 6 验证完成（配合 5.1a，未提交）。
  - app `flutter analyze --no-fatal-infos --no-fatal-warnings`：0 error，
    82 issues（4 个既有 warning 不变）。
  - api 包 analyze 0 error；claude / codex / cursor / gemini / flashskyai
    包 analyze 与包测试通过。
  - app 全量测试 `20261128T103648607-2709293-2f70` →
    `17:59 +12900 ~2: All tests passed!`（exit 0）。
  - 定向：`test/services/cli` 1515、`test/services/chat` 1438、
    `test/services/provider|resource|remote` 564（2 skipped）、
    新增 `config_plan_applier_test` 4 项全部通过。
  - `git diff --check` 通过；工作树 433 个变更（4 个新增文件），未创建 commit。
  - 仍未完成：5.1b（skills、MCP credential merge、stale project bus）、
    5.2（远程 helper 前置）、5.3 剩余进程级锁表（共享锁注册表前置）、
    Task 2 的 21 条 `AgentCatalog.instance` 执行链 allowlist。
- 2026-11-28：Task 5.1a 完成（未提交）。
  - `teampilot-agent-api` 新增 `teampilot_agent_contracts` 依赖与
    `AgentConfigPlanBuilder` / `AgentConfigPlanExecutor`：capability 以
    `workRoot + 相对路径 + content-addressed blob` 产出 `ApplyPlan`；绝对
    目标路径越界、workRoot 非绝对路径时 fail fast。
  - `McpCapability.write` → `planConfig`（10 个实现）；`PromptCapability`
    `materialize` → `plan`（10 个实现），claude/flashskyai 的
    `TEAMPILOT_APPEND_SYSTEM_PROMPT_FILE` 改为 `AddEnvironment` op。
  - app 新增 `services/resource/config_plan_applier.dart`：
    `ConfigPlanApplier` 先在目标 fs `ensureDir(workRoot)`，再用
    `PlanInterpreter` 执行；`atomicWriteBytes` 走宿主 `atomicWrite(String)`
    以便 staging 清单保持单次写入记录；`planWritesContent` 保留旧
    `written` 语义（仅内容写入为 true，纯删除为 false）。
  - 生产调用点迁移：`CliResourceProvisioner`（prompt/MCP）、
    `McpRegistryService._writeToTool`、`PromptHubService`、
    cursor/opencode `PluginCapability.provision`（经
    `PluginProvisionContext.configPlanExecutor`，4 个
    `ConfigProfileService` 构造点注入 `ConfigPlanApplier.execute`）；
    cursor `CursorHomeProvisioner` 通过
    `PromptMaterializeContext.planTarget` 传入 overlay 目标 fs。
  - 验证：app `flutter analyze` 0 error（4 个既有 warning 不变）；
    api 包 analyze 0 error；`test/services/cli`（1515）、
    `test/services/chat`（1438）、`test/services/provider|resource|remote`
    （564，2 skipped）、launch staging 定向测试全部
    `All tests passed!`；claude/codex/cursor/gemini/flashskyai 包测试通过
    （grok/codebuddy/qoder/antigravity/opencode 单包测试因既有的独立
    pub 解析/flutter_pty 依赖问题无法加载，与本次改动无关）。
- 2026-11-28：Task 5 验证（未提交）。
  - app 全量测试 `20261128T094143400-2028217-16a0` →
    `17:09 +12896 ~2: All tests passed!`（exit 0）。
  - codex / cursor 包测试 `All tests passed!`；opencode 包因既有
    `teampilot_agents_bundle` / `http` 未声明依赖无法编译（与基线相同）。
  - `git diff --check` 通过；工作树 380 个已修改文件，未创建提交。
  - 说明：对改动文件执行了 `dart format`（本地 Dart 3.13）。仓库 baseline
    在旧格式下并非全量对齐（全量 format check 会报告 128 个未改动文件），
    因此部分已改文件包含格式 diff；不涉及语义变化。
- 2026-11-28：Task 5.1b（MCP 部分）完成（未提交）。
  - `McpCapability` 新增 `planAppCredentials` /
    `planStaleProjectTeammateBusRemoval`，10 个实现迁移；claude/
    flashskyai/cursor 走共享凭据内容 helper，codex 产出“oauth env 文件 +
    config.toml”双写计划，opencode 产出 header 合并计划。
  - `mcp_project_cleanup.dart` 的直写函数改为
    `planRemoveClaudeProjectMcpServers` / `planStaleProjectTeammateBusRemoval`
    计划产出；`McpRegistryService`（2 处写路径 + 2 处 cleanup）、
    `ConfigProfileService`（2 处 cleanup）、`SessionConnectOrchestrator`
    （capability）改为 plan + apply。
  - 定向测试：`test/services/mcp`、`mcp_writers`（含 cleanup/credentials）、
    `test/services/resource`、`test/services/cli`（1515）、
    `test/services/chat`（1438）全部通过。
  - app `flutter analyze` 0 error（82 issues，4 个既有 warning 不变）；
    app 全量测试 `20261128T111147915-2999580-ff79` →
    `16:36 +12900 ~2: All tests passed!`（exit 0）。
  - 剩余 5.1b：`SkillCapability.materializeSkills`（需 contracts 外部
    link target / symlink→copy 契约，且与 5.2 的远程 helper 一起设计）。
- 2026-11-28：Task 5.3 剩余锁表完成（未提交）。
  - 新增 `HomeStorage.locks`（`RuntimeLocks`）：按命名空间的 `LockPool` +
    按类型的 helper；一个 `HomeStorage` 实例跨 home swap 存活，跨实例串行化
    语义不变，测试按 storage 隔离。
  - 迁移：`ManagedProviderRepository` / `ManagedProviderUsageRepository`
    （catalog/usage 池 + 共享删除屏障与 revision 计数器）、
    `CursorAccountRegistry`（`cursor-accounts` 池）、`FailedMessageStore` /
    `ComposeDraftStore` / `SessionTeamCounter`（`chat_cubit` /
    `session_chat_view` / `compose_draft_cache` / `session_repository` 注入池）、
    `ConfigProfileService` 原生插件安装锁、`MarketplaceSharedStore` /
    `PluginBundlePoolService`（`config_profile_service` / `shell_boot` 注入）。
  - 删除 `managed_provider_storage_lock.dart`；`plane_cache_ownership_guard_test`
    允许列表同步删除 3 条已实例化条目。
  - 验证：app `flutter analyze --no-fatal-infos --no-fatal-warnings` 0 error
    （82 issues，4 个既有 warning 不变）；定向 `test/repositories`（managed
    provider 两仓库）、`plane_cache_ownership_guard`、compose/failed-message/
    session-counter、cursor account registry、plugin marketplace/pool、
    provider usage coordinator/auto-refresh、managed provider cubits、
    config profile 12 个测试文件全部 `All tests passed!`；新增
    `runtime_locks_test` 3 项通过；app 全量测试
    `20261128T114925925-3385656-7b17` → `15:01 +12900 ~2: All tests passed!`
    （exit 0）。
- 2026-11-28：Task 5.1b skills 完成（未提交）。
  - contracts：新增 `MaterializeDirectory`（相对 `path` + 外部绝对
    `source`）；`AgentWritableFileSystem.createLink` 返回 bool 并新增
    `copyTree`；interpreter 优先建链、否则递归复制；`resolveNode` 对
    remove/link/materialize 的末级链接不做跟随，避免外部目标误判
    `path_escape`；`LinkDirectory` 仍要求目标在 workRoot 内。
  - api：`SkillCapability.materializeSkills` → `planSkills`（返回
    `SkillMaterializePlan`）；mixin 产出 stale `RemovePath` +
    `MaterializeDirectory`；删除 `ResourceMaterializer` / `LinkStrategy`
    与对应测试；`AgentConfigPlanBuilder.materializeDirectory`。
  - app：`ResourceProvisioningService` / `CliResourceProvisioner` 改为
    plan + `ConfigPlanApplier`；staging 记录 manifest symlink/copyTree，
    远程 launch 编译链保持不变。
  - helper / Io FS / Memory FS / host adapter / contracts FS 适配新端口。
  - 验证：app analyze 0 error（82 issues 不变）；contracts/runtime/api/
    agents-bundle analyze 无 error；runtime 包全量 226 项、`test/services/
    resource|cli` 1614 项、`test/services/chat/launch` 361 项、
    skills/config-plan-applier 定向 12 项全部 `All tests passed!`；app 全量
    测试 `20261128T122851277-3804166-0626` →
    `17:05 +12903 ~2: All tests passed!`（exit 0）。
- 2026-11-28：Plan 10 两个收尾项完成（未提交）。
  - 5.2 远程 helper：contracts 新增 `EnsureDirectory`、`RenamePath`、
    `SymlinkPath`、`CopyFile`、`CopyDirectory` 与 `rename` / `copyTree`
    端口；`PlanInterpreter`、路径沙箱与 journal replay 支持新操作和 rename
    supersession。helper 增加 `--version`、root canonical binding、IO rename
    与 exclusion-aware copyTree。
  - 新增 `manifest_remote_plan.dart`、`ssh_remote_plan_endpoint.dart` 与
    `apply_plan_helper_locator.dart`：canonical plan + blobs 经 stdin 发送，
    SFTP 只上传 helper；按版本 + sha256 缓存，root identity、plan/blob digest
    与 journal replay 均 fail closed。删除 `apply_plan_ssh_compiler.dart`、
    `manifest_ssh_flush_plan.dart`、`manifest_ssh_overlay.dart` 及专属测试。
  - Linux/Windows CMake、macOS bundle script 与 Android res/raw 打包 Linux
    x64/arm64/arm helper；Android 通过 MethodChannel 读取并缓存 bundle。
  - Task 2 收尾：新增窄 `AgentExecutionCapabilities` 视图并迁移执行链；
    `execution_capability_source_gate_test` 删除 21 条 allowlist，门禁对
    直接 `AgentCatalog.instance` 访问零容忍；`RemoteBusBindingResolver`
    未显式注入时恢复 `defaultExecutionCapabilities`，避免 cursor 误走 relay。
  - 验证：app analyze 0 error（81 个既有 info/warning）；contracts/runtime
    analyze 无 issue；`apply_plan_test.dart` 7 项、runtime 全量 226 项、
    remote helper/gate 定向 12 项、执行链定向 2800 项、`test/services/chat`
    1400 项全部通过；三种架构
    helper 交叉编译成功；Linux CMake 三架构 target 构建与 helper `--version`
    验证通过；Android debug APK 构建成功，APK 内确认包含三个
    `res/raw/apply_plan_helper_linux_*` 文件；`git diff --check` 通过。
  - app 全量测试 `20261128T145927726-1552477-d421` →
    `16:21 +12865 ~2: All tests passed!`（exit 0）。
  - 已知限制：contracts purity 的 3 个既有基线失败、antigravity/opencode
    既有依赖问题不变；非 Linux/glibc 或 x64/arm64/arm 之外的远程主机
    fail closed，不回退 bash/tar；未创建 commit。
