# Agent Execution Runtime：CLI Agent 平台终态设计

- 日期：2026-11-25
- 状态：设计已确认，待 controller review
- 依据：
  - `docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md`
  - `docs/superpowers/specs/2026-11-25-single-agent-runtime-design.md`
  - `docs/cli-architecture.md`
  - `docs/ARCHITECTURE.md`
  - `docs/CODE_QUALITY.md`
- 关系：
  - 继承 Single Agent Runtime 的身份、descriptor、不可变 registry、显式宿主端口和单一 composition root 方向。
  - 本文细化并部分取代其执行层、包纯度和 plane 生命周期设计；发生冲突时，执行层以本文为准。
  - 本文不保留旧注册表、旧 bootstrap、旧 session 传输布尔字段或兼容 facade。

## 1. 目标

把当前“CLI capability 注册表 + PTY/ACP/headless 多套 app 流水线”收敛为一个可扩展的 agent 执行平台：

1. agent 包只描述一个 agent implementation/flavor，不依赖 Flutter、SSH、PTY、app session 模型或其它 agent 包。
2. app 只拥有 composition root、宿主适配器、持久化和 UI。
3. 每个运行中的 session/member 由一个 `SeatRuntime` 独占生命周期。
4. agent protocol 与 execution transport 正交；新增协议或传输不需要修改另一层。
5. launch、resource、config、security 只生成一份计划，由统一 applier 在目标工作面落地。
6. prompt、cancel、permission、resume、reconnect、observation 使用统一契约。
7. live event 与历史 transcript 分离，所有 live 来源进入同一 typed event plane。
8. provider、model、credential、auth、UI、session-home 各自成为窄能力域。
9. 新增 agent 只改 agent 包和 bundle manifest；新增 transport 只改宿主适配器。
10. 多个 AppShell、home plane revision 和测试 runtime 互不串扰。

## 2. 非目标

- 不引入运行时 Dart 插件加载、反射、动态 classpath 扫描或进程内第三方代码执行。
- 不实现 resident agent daemon 或分布式控制平面。
- 不改变各 CLI 的原生配置文件格式；agent 包仍负责这些真实外部格式。
- 不新增 CLI，不新增用户可见产品功能。
- 不为旧 session JSON、旧 provider schema 或旧内部 API 保留读取分支。
- 不把所有领域塞进一个 `teampilot_runtime` 大包；包边界按变化轴划分。

## 3. 现状证据与诊断

### 3.1 已经完成的部分

- 11 个 agent 包已存在，约 399 个 agent 实现文件；原 `client/lib/services/cli/<cli>/` 具体实现目录已消失。
- `CliTool` 枚举已从生产代码移除，持久化身份使用 `AgentId`。
- `AgentRegistry.fromDefinitions` 已是不可变快照，会拒绝重复 id 和未注册 default id。
- bundle 生成物确定，builder 与 runtime 依赖已分离。
- launch argv contribution、resource source/target、ACP byte transport、PTY byte transport、SSH worker isolation 都是正确的基础设施。
- `PromptDeliveryCoordinator` 已有 durable delivery、seat serialization、write fence 和恢复语义。
- `AgentEventGateway` / runtime journal 已有 journal-before-publish、sequence、idempotency 和 replay-safe projection。

### 3.2 仍然存在的结构问题

- 144 个生产文件引用 `CliToolRegistry`，109 处调用 `builtIn()`。
- 39 个生产文件通过 `built_in_capabilities.dart` 引用具体 agent API。
- `AgentDescriptor` 没有生产实现；bundle 仍生成运行时 `AgentDefinition`。
- 生成 definition 与生产 legacy definition 能力不对等，部分 metadata 与真实 transport 相反。
- `built_in_cli_tools.dart` 461 行，仍手工注册、decorate、注入 label/provider/installer。
- `teampilot-agent-api` 约 229 个库文件、2.55 万行，依赖 Flutter、dartssh2、acpd，混合契约、vendor 实现、storage engine、worker、cache 和 UI。
- `ProviderCapability` 339 行，`CliSessionCapability` 327 行，均为复合上帝接口。
- `SessionShellConnector` 1079 行、`AcpRuntimeAttach` 1216 行、`AcpChatRuntimeCubit` 2596 行，PTY/ACP 各自实现连接、资源、状态和清理。
- `CliResourceProvisioner` 922 行、`ConfigProfileService` 1861 行，手工编排写入顺序和兼容标志。
- `CliTransport { pty, acp }` 把协议与传输通道混为一个维度。
- ACP、PTY、headless 有三套 launch 表示和 provisioning 路径。
- remote personal ACP 在 staging 不完整时可回退本地 executable/config dir。
- 多个 required ports 在生产中是 no-op；缺失服务会被解释为空数据或静默跳过。
- 现有包边界测试没有覆盖 bundle import；OpenCode、Antigravity 已实际形成 agent → bundle 反向依赖。

### 3.3 根因

当前系统只有“agent catalog/registry”，没有“agent execution runtime”。registry 被要求承担过多运行时职责，而真正的会话状态又散落在 ChatTab、TerminalSession、ACP cubit、launch service、history loader 和 TeamBus 中。

## 4. 架构原则

1. **Catalog、runtime、seat 分层。** registry 只是不可变 catalog；runtime 拥有服务和资源；seat 拥有一个会话实例。
2. **协议与传输正交。** ACP/TUI/headless 不知道字节走本地还是 SSH；transport 不知道 AgentId。
3. **计划与执行分离。** agent 包生成中性计划，宿主 applier 落地；agent 包不直接写目标文件。
4. **状态单一所有者。** connection、seat、turn、delivery 各有明确状态机和 owner。
5. **端口窄且真实。** required port 缺失即构造失败；optional unsupported 显式表达。
6. **typed event 一次解码。** wire/hook raw JSON 只存在于边界，projection 不再重复解析。
7. **live 与 history 分离。** live event stream 不承担 transcript 重建；history reader 不伪装成 live event。
8. **core pure Dart。** Flutter、PTY、SSH、vault、cubit 都留在 host/UI 层。
9. **静态生成，不动态加载。** bundle 是唯一依赖全部 agent 包的 composition 包。
10. **fail closed。** target、security、trust、required capability 不完整时禁止启动。

## 5. 包边界

```text
teampilot-common
  AgentId / 纯值对象 / 纯 codec

teampilot-agent-kernel
  AgentDescriptor / AgentManifest / AgentDefinition
  CapabilitySpec / AgentRegistry / AgentError

teampilot-agent-contracts
  launch / resource / session / protocol / transport
  provider / credential / event / history / team ports

teampilot-agent-runtime
  AgentRuntime / SeatRuntime
  状态机 / delivery queue / event journal / projections
  plan builder / applier 协调

teampilot-agent-<name>
  descriptor + implementation/flavor adapters
  只依赖 common/kernel/contracts
  不依赖 Flutter、dartssh2、app 或其它 agent 包

teampilot-agent-family-<name>（按需）
  多个 flavor 共享的 engine/format codec
  不是稳定 app API

teampilot-agent-ui-<name>（可选）
  Flutter form/login/display contribution
  只被 UI registry 消费

teampilot-agents-bundle
  manifest
  生成 descriptors / ids / runtime registration
  不再导出具体 agent API

teampilot app
  HomeStorage / RuntimeContext / repository / cubit / UI
  host adapters：PTY、SSH、SFTP、WSL、vault、l10n
  composition root
```

现有 `teampilot-agent-api` 可以拆成上述 kernel/contracts/runtime 三层，也可以先在包内建立严格目录依赖；最终发布面必须是纯 Dart kernel/contracts。

### 5.1 依赖规则

- `common` 不依赖 Flutter。
- `kernel`、`contracts`、`runtime`、agent 包不依赖 Flutter。
- agent 包不得 import app、bundle、其它 agent 包或 host adapter。
- family 包可被同 family 的 flavor 包依赖，但不得反向依赖；普通 agent 包不得依赖其它具体 agent 包。
- app 只依赖 kernel/contracts/bundle 的生成入口和 host adapter。
- UI 包依赖 contracts 与 Flutter，不进入 runtime 依赖闭包。
- bundle 是唯一允许依赖全部 agent descriptor 的包。

## 6. Agent catalog 与 manifest

### 6.1 身份

只保留 `AgentId`：

- 删除 `AgentIdentityRef`、`AgentIdentityRefAgentId`、legacy alias 和 release-mode default fallback。
- 所有 repository key、map key、capability 参数使用 `AgentId`。
- 未知 id 抛出 `UnknownAgentException`；默认值只能显式取 `registry.defaultId`。

### 6.2 AgentDescriptor

```dart
abstract interface class AgentDescriptor {
  AgentId get id;
  AgentManifest get manifest;

  ExecutablePolicy createExecutablePolicy();

  AgentDefinition createDefinition(AgentBuildContext context);
}
```

- `@TeampilotAgent` 标注 descriptor，不再标注 definition。
- pre-boot 只允许读取 `id`、`manifest` 和 portable `ExecutablePolicy`。
- `AgentBuildContext` 提供不可变 `AgentHostServices` 和 `EnvironmentRevision`。
- descriptor/definition 必须共享同一个 metadata 值来源。

### 6.3 AgentManifest

`AgentManifest` 是不可变声明，至少包含：

- `agentId`
- `engineId`
- `flavorId`
- `supportedAgentVersions`
- `supportedProtocols`
- `supportedTransports`
- `compatibleProtocolTransports`
- `requiredPorts`
- `capabilityBindings`
- `presentationMetadata`

能力绑定声明：

- capability key
- 实现类型
- cardinality：`optional` / `exactlyOne` / `orderedMany`
- 所属阶段：`preflight` / `plan` / `materialize` / `start` / `observe` / `stop`
- 依赖端口
- 支持的产品角色：`simple` / `teamMember` / `headless` / `automation`

manifest 是静态事实，不包含可变运行时服务。

### 6.4 AgentDefinition

```dart
abstract interface class AgentDefinition {
  AgentId get id;
  AgentMetadata get metadata;
  List<AgentCapability> get capabilities;
}
```

- capabilities 在 definition 构造时物化为不可变列表。
- definition 不持有整个 `AgentBuildContext`，只让具体 capability 捕获自己需要的窄端口。
- 不在构造时查询 registry、安装全局 hook、启动 timer 或订阅 stream。
- metadata 只保留展示字段；transport、hook、persistence、trust 等事实只来自 capability/manifest。

### 6.5 AgentRegistry

- `AgentRegistry.fromDescriptors(descriptors, context, defaultId)` 一次性构造。
- 构造时校验：
  - id 唯一。
  - descriptor/definition id 与 metadata 一致。
  - default id 已注册。
  - capability cardinality。
  - required capability 与产品角色匹配。
  - ACP protocol 与 ACP capability 一致。
  - protocol/transport 组合合法。
  - launch arg provider 与 resource provider 子序列顺序符合 manifest。
- 构造后不可变。
- 删除 `register`、`decorate`、`configure`、`builtIn` 和可变 default setter。
- registry 不拥有进程、seat、timer、cache 或 worker。

## 7. AgentRuntime 与 EnvironmentRevision

### 7.1 所有权

```text
AppShell
  └─ AgentRuntime（一个 home-plane revision 一个）
       ├─ AgentRegistry
       ├─ AgentHostServices
       ├─ event journal / worker pools / caches / locks
       └─ SeatRuntimeSupervisor
            └─ SeatRuntime（每个 session/member 一个）
```

现有 `client/lib/services/agent_runtime/agent_runtime.dart` 只是 event/delivery join，不能直接承担终态 `AgentRuntime`。其 journal 与 delivery 机制迁入 runtime kernel，原类删除。

### 7.2 EnvironmentRevision

home plane 不是可变 facade，而是显式 revision：

```dart
final class EnvironmentRevision {
  final String planeId;
  final int revision;
  final AgentHomeStorage homeStorage;
}
```

- home plane 切换创建新 revision 和新的 `AgentRuntime` 实例。
- 已存在的 `SeatRuntime` 捕获自己的 revision，不中途读取另一块盘。
- seat 需要迁移时，必须显式执行 rebind/migrate 命令。
- filesystem、cache、lock、worker key 包含 runtime id + plane id + revision + root identity。

### 7.3 AgentHostServices

宿主服务按职责分组，组内是窄接口：

- Platform：filesystem、home storage、process/channel runner、logger、clock。
- Provisioning：catalog factory、binary installer、plan applier、trust provisioner。
- Integration：bus locator、SSH login context、catalog policy、credential event sink。
- Runtime：event journal、worker pools、history cache、delivery store。

required service 非空且构造期校验。optional feature 使用 `OptionalPort<T>`，状态为 `available` / `unsupported` / `missingConfiguration`，不返回 no-op。

## 8. SeatRuntime

### 8.1 SeatBinding

持久化绑定取代 `AppSession.acp`、`SessionMemberBinding.acp` 和四个 `seed*MemberAcp`：

```dart
final class SeatBinding {
  final AgentId agentId;
  final EnvironmentRevisionRef environment;
  final WorkTargetRef workTarget;
  final AgentProtocol protocol;
  final ExecutionTransport transport;
  final String launchPlanDigest;
  final NativeSessionHandle? nativeSession;
  final LaunchSecurityPolicy securityPolicy;
}
```

- 一个 seat 只有一份 binding。
- personal 与 team member 使用同一模型。
- transport 不在创建后从当前偏好重新推导。
- native session handle 对 PTY/ACP/headless 统一。
- `EnvironmentRevisionRef` 只持久化 `planeId + revision`，不持久化 filesystem/service 对象。
- `WorkTargetRef` 只持久化 target kind、profile id 和路径，不持久化 SSH client 或 secret。
- binding 同时保存非敏感的 `SeatLaunchSnapshot`（agent/flavor、provider/model、resource ids、security policy）。resume 时重新生成 plan 并校验 digest；不一致时要求显式 restart，不静默换参数。

### 8.2 状态机

状态不是一个大 enum，而是四个单一 owner：

#### SeatLifecycleState

```text
created → staging → starting → ready → ended → disposed
                         ↘ failed
```

#### ConnectionState

```text
idle → connecting → up ↔ degraded
                 ↘ reconnecting → up
                 ↘ failed / closed
```

#### TurnState

```text
idle → running → completed
          ↘ waitingInput → running
          ↘ cancelling → cancelled / completed
          ↘ failed
```

#### PromptDeliveryState

```text
queued → submitted → acknowledged → running → completed
                    ↘ unknown
         ↘ failed
```

`SeatRuntime` 是唯一能推进这些状态的组件。UI、TeamBus、presence、reclaim、automation 只订阅状态快照。

### 8.3 SeatRuntime 职责

- 持有 protocol driver、transport channel、delivery queue、event subscription、history cursor。
- 执行 start、prompt、cancel、respond、resume、reconnect、close、dispose。
- 管理 generation，拒绝旧 transport/旧 job 的迟到结果。
- 将协议事件写入 runtime event plane。
- 在 close/dispose 时释放 channel、timer、subscription、lease 和临时资源。
- 对 auth_required、process exit、transport down 使用统一恢复流程。

### 8.4 恢复原则

- transport 中断优先重连当前 seat，不重新走 UI create/open 流程。
- 协议支持 resume 时使用 `NativeSessionHandle`；不支持时明确进入 `ended` 或 `needsUserRestart`。
- auth_required 由 credential lease/auth flow 处理；恢复后重放未确认 prompt 必须使用同一 idempotency key。
- 已结束的 runtime 不能复用；retry 必须创建新的 protocol session。
-取消正在执行的 connect job 必须取消其 transport/start effect，不能只取消队列 token。

## 9. Protocol 与 Transport

### 9.1 两个维度

```dart
enum AgentProtocol { acp, tui, headless }

enum ExecutionTransport {
  localPipe,
  localPty,
  sshExec,
  sshPty,
  wsl,
  container,
}
```

合法组合由 manifest 声明，例如：

| Protocol | 合法 Transport |
|---|---|
| ACP | localPipe、sshExec、container |
| TUI | localPty、sshPty、container |
| Headless | localPipe、sshExec、wsl、container |

`CliTransportCapability`、`AcpNoPtyFallbackCapability` 和其它历史 transport truth 全部删除。

### 9.2 ProtocolDriver

```dart
abstract interface class ProtocolDriver {
  Future<ProtocolSession> open(
    SpawnPlan plan,
    AgentChannel channel,
    AgentProtocolAdapter adapter,
  );

  Stream<AgentEvent> get events;
  SessionCapabilities get capabilities;
}

abstract interface class ProtocolSession {
  Future<PromptReceipt> prompt(PromptRequest request);
  Future<void> cancel(CancelRequest request);
  Future<void> respond(InteractionResponse response);
  Future<void> resume(NativeSessionHandle handle);
  Future<void> close();
}
```

- 通用 `ProtocolDriver` 拥有协议状态机；agent 包提供 `AgentProtocolAdapter`，只翻译该 agent 的 argv、translator、session-load/quirk 和 metadata。
- protocol driver 负责：

- handshake、initialize、session new/load/resume。
- prompt、cancel、permission、question、plan response。
- model/session 配置。
- 将协议更新解码为 typed `AgentEvent`。
- 不读取 AgentId、SSH profile、ChatTab 或 Flutter cubit。

ACP、TUI、headless 各有一个 driver。TUI driver 内部包含 full-screen paste/submit state machine；它不再要求 app 感知 PTY。

### 9.3 ExecutionTransport

```dart
abstract interface class ExecutionTransport {
  Future<AgentChannel> open(SpawnPlan plan);
}
```

`AgentChannel` 统一：

- stdin/stdout/stderr 或 bidirectional bytes。
- exit completion。
- cancellation。
- PTY geometry（仅 PTY transport）。
- generation-safe close。

transport 不知道 AgentId、协议语义或 CLI 参数意义。

### 9.4 Target 与安全约束

- `WorkTargetRef` 在 launch plan 阶段解析为 local/SSH/WSL/container。
- remote target 缺少 executable、config dir、env 或 channel 时直接失败。
- 禁止 remote plan 回退 local executable/config dir。
- security/trust 约束进入 `LaunchPlan`，由 protocol/transport 共同消费，不能只在 PTY 路径应用。

## 10. Launch、Resource 与 Apply

### 10.1 LaunchIntent

```dart
final class LaunchIntent {
  final AgentId agentId;
  final SeatScope seat;
  final WorkTargetRef target;
  final AgentProtocol protocol;
  final ExecutionTransport transport;
  final ProviderSelection provider;
  final ModelSelection model;
  final SecurityPolicyRequest security;
  final ResourceRequest resources;
  final ResumeRequest? resume;
}
```

simple/team/headless/automation 使用同一 intent，不再合成假 `TeamProfile` 来复用 generic launch context。

### 10.2 计划阶段

```text
LaunchIntent
  → preflight（executable / target / auth / capability）
  → neutral ResourceSnapshot
  → ConfigPlanBuilder
  → LaunchPlan
```

`ResourceSnapshot` 保留现有 neutral assembler 的 provenance、顺序、冲突和 diagnostics。

### 10.3 ConfigPlan

agent target capability 只返回 typed mutation：

```text
WriteJson
MergeJson
WriteToml
MergeToml
WriteText
WriteBytes
LinkDirectory
MaterializeDirectory
RemovePath
WriteScript
AddEnvironment
RunArtifactStep
```

- `HookCapability.render()` 的纯渲染模式推广到所有 resource target。
- `McpCapability.write()`、`SkillCapability.materializeSkills()`、`PromptCapability.materialize()` 等直接 IO 接口删除。
  MCP、Prompt 与 skills 均已改为 `planConfig()` / `plan()` / `planSkills()`
  返回 `ApplyPlan`，由宿主 `ConfigPlanApplier` 执行；`MaterializeDirectory`
  以绝对外部目录为 source，优先创建符号链接，后端不支持时回退递归复制
  （skills 的 symlink→copy 语义）。
- import/export/inspection 与 materialization 共用同一个 format codec。
- source provider 只接收 neutral `ResourceRequest`，不接收 target filesystem/config dir。

### 10.4 ApplyPlan 与 PlanApplier

`ConfigPlan` 降低为版本化 `ApplyPlan`：

- 内容寻址 blob。
- 路径沙箱。
- ordered typed ops。
- precondition。
- replay-safe/idempotent。
- diagnostics 与 recovery journal。

`PlanApplier` 有两种宿主实现：

- local：直接在 `AgentWritableFileSystem` 执行。
- remote：blob 通过 SFTP 或现有 stdin 通道传输，plan 由 provisioned helper 使用同一 runtime interpreter 执行；SFTP 不负责解释 plan。

删除长期 SSH bash/tar compiler。迁移阶段可短暂保留，但该阶段出口必须删除。

### 10.5 LaunchPlan 与 SpawnPlan

```dart
final class LaunchPlan {
  final SpawnPlan spawn;
  final ConfigPlan config;
  final ProtocolPlan protocol;
  final SecurityPlan security;
  final List<AgentDiagnostic> diagnostics;
  final String digest;
}
```

`SpawnPlan` 只包含：

- executable
- argv
- env
- cwd
- channel requirements

PTY、ACP、headless 不再各自维护 `ShellLaunchSpec`、`AcpLaunchPlan`、`CliHeadlessLaunchContext`。

## 11. Prompt、Turn 与 Interaction

### 11.1 PromptRequest

```dart
final class PromptRequest {
  final SeatRef seat;
  final String text;
  final String idempotencyKey;
  final PromptMetadata metadata;
}
```

### 11.2 PromptReceipt

```dart
final class PromptReceipt {
  final String deliveryId;
  final PromptDeliveryState state;
  final String? nativeRequestId;
  final AgentError? failure;
}
```

必须区分：

- queued：runtime 已持久化。
- submitted：protocol driver 已发出。
- acknowledged：agent/protocol 已接受。
- running：turn 已开始。
- completed：turn 正常结束。
- unknown：已发出但无法证明接受，禁止自动重复。
- failed：明确拒绝或失败。

### 11.3 Delivery strategy

- ACP driver 将 prompt 映射为协议 request。
- TUI driver 将 prompt 映射为 paste/stage/submit/ack。
- headless driver 将 prompt 映射为 stdin 或 argv。
- mailbox/automation/landing/team-generation 只调用 `SeatRuntime.submitPrompt`，不选择 ACP/PTY。

现有 `PromptDeliveryCoordinator` 的持久化、fence、sequence、恢复机制保留并推广；PTY 专属命名和 `bool sendPrompt` 删除。

### 11.4 Interaction

permission、question、plan、auth challenge 使用统一 `InteractionRequest` / `InteractionResponse`：

- protocol driver 把 native request 解码为 typed interaction。
- SeatRuntime 持久化并分发给 UI/automation policy。
- response 通过同一 protocol driver 写回。
- automation 的无人值守策略在 launch plan 中解析，不在 dispatcher 内按 CLI 分支。

## 12. Event、Observation 与 History

### 12.1 AgentEvent

typed union 至少包含：

- sessionStarted / sessionEnded
- turnStarted / turnCompleted / turnFailed / turnCancelled
- textDelta
- toolStarted / toolUpdated / toolCompleted
- permissionRequested
- questionRequested
- authRequired
- backgroundWorkChanged
- usageUpdated
- promptAcknowledged

wire/hook raw payload 只允许存在于 decoder 边界；event journal 和 projection 消费 typed payload。

### 12.2 EventEnvelope

```dart
final class EventEnvelope {
  final String eventId;
  final SeatRef seat;
  final AgentId agentId;
  final int sequence;
  final DateTime occurredAt;
  final EventSource source;
  final EventCursor? sourceCursor;
  final AgentEvent payload;
}
```

- journal-before-publish。
- native event id 作为幂等键。
- source cursor 支持 ACP update、hook、TUI observation、headless output。
- runtime 拥有 journal、lock、cursor 和 replay。

### 12.3 Projection

projection 是纯 reducer，输入 typed event，输出派生状态：

- attention
- background work
- turn state
- approval state
- usage
- presence

projection 不 import cubit、legacy registry 或具体 agent 类。app adapter 把 projection 状态映射到 cubit/UI。

### 12.4 HistoryReader

history 是独立查询模型：

```dart
abstract interface class HistoryReader {
  Future<HistorySnapshot?> locate(HistoryContext ctx);
  Future<HistoryPage?> readPage(HistoryCursor cursor);
  Stream<HistorySnapshot> snapshots();
  Future<NativeSessionHandle?> resumeHandle(HistoryContext ctx);
}
```

拆开当前 `AiHistoryCapability`：

- `TranscriptLocator`
- `TranscriptDecoder`
- `IncrementalHistoryStrategy`
- `HistoryWorkerFactory`
- `SessionResumeStrategy`
- `ToolCallSemantics`

worker dispatch 不使用 adapter ID switch；factory 由 capability 提供。

### 12.5 Worker 与 Cache

- JSONL decoder/page worker、SQLite pool、history cache、plugin cache、side resolver cache 全部 runtime 所有。
- key 包含 runtime/plane/revision/filesystem/root 身份。
- runtime/test teardown 必须释放 worker、lock、timer 和 subscription。
- capability 不持有 process-global mutable cache；有状态服务显式实现 runtime lifecycle。

## 13. Provider、Credential、Model 与 UI

### 13.1 Provider 能力拆分

删除当前 `ProviderCapability` 上帝接口，拆为独立可选能力：

- `ProviderCatalogSource`
- `ProviderConfigCodec`
- `ModelCatalog`
- `CredentialCapability`
- `AuthFlow`
- `CredentialLeaseProvider`
- `ProviderPersistence`
- `ProviderUiContribution`

generic repository 从 registry 获取 persistence/codec，不再维护五 agent switch。

### 13.2 Typed 配置

- provider config/form 使用 typed value 与 codec。
- `Map<String, Object?>` 只允许出现在 persistence/wire boundary。
- neutral catalog source 不包含 `mirrorToFlashskyai` 等 target 行为。
- model catalog 返回 typed `ModelDescriptor`，不返回 raw map list。

### 13.3 Credential 与 Auth

- control plane 持有 refresh token 和 vault。
- work plane 只接收短期 lease 或最小 secret artifact。
- `AuthFlow` 负责 login/challenge/refresh；protocol driver 只消费 lease。
- `auth_required` 恢复使用统一 SeatRuntime 流程。
- secret materialization 进入 `SecurityPlan`，不散落在 provider/headless/session-home。

### 13.4 UI

- kernel/contracts/runtime/agent 包不依赖 Flutter。
- provider form、login dialog、label、icon 由可选 `ProviderUiContribution` / UI package 提供。
- app 不 import 具体 agent UI 类；UI registry 由生成入口装配。
- l10n 由 host localization port 或 UI callback 提供，core 不持有 `BuildContext`。

## 14. Session Home、Trust 与 Security

### 14.1 Session 能力拆分

删除当前 `CliSessionCapability` 复合接口，拆为：

- `SessionLifecycle`
- `SessionLayout`
- `SessionHomePreparation`
- `SessionResumeStrategy`
- `PostApplyHook`

这些阶段按 manifest 声明顺序执行，不再靠 `promptAlreadyMaterialized` / `hooksAlreadyMaterialized` 等兼容标志避免重复写入。

### 14.2 Trust

新增 package-owned：

- `WorkspaceTrustProvisioner`
- `TrustPolicyCodec`

trust 是 `ConfigPlan` 的一部分。required trust service 缺失时 fail closed，不静默跳过。

### 14.3 Security Policy

- `LaunchPermissionPolicy` 描述 agent/protocol 支持的政策。
- product policy（simple/team/automation）在 composition root 解析。
- 最终 `SecurityPlan` 包含权限、trust、secret、network、workspace access。
- transport-specific query 使用 `(AgentProtocol, ExecutionTransport)`，不再使用 `acp: bool`。

## 15. Team、Headless 与 Automation

### 15.1 Team Coordination

删除 `TeamBehaviorCapability` boolean 数据袋，替换为：

- `TeamCoordinationStrategy`
- `PresenceSource`
- `BusTransportPolicy`

native team 与 mixed TeamBus 是 coordination backend。app 消费统一 presence/turn event，不直接构造 `ClaudeRosterActivitySource`。

native team/member preset 的产品 allowlist 放在 composition policy，不放在 registry 或具体 agent 分支。

### 15.2 Headless

headless 是 `AgentProtocol.headless`：

- 使用同一 `LaunchIntent`、resource pipeline、ConfigPlan、SecurityPlan。
- 通过 `ExecutionTransport` 运行，不直接调用 `Process.start`。
- 不使用 `Directory.systemTemp`；临时目录由 host workspace/storage port 提供。
- stdout decoder 输出 typed event 和 final result。

删除独立 `HeadlessAiService` provisioning 路径和 `CliHeadlessLaunchContext`。

### 15.3 Automation

- automation 创建 `LaunchIntent` 或复用 `SeatRuntime`。
- 不直接创建 UI tab/session 来获得 runtime。
- run 状态等待 turn terminal，不以 queue acceptance 标记 completed。
- transport/preference 从 active runtime manifest/policy 解析，不传四个 CLI seed。

### 15.4 Landing、TeamBus、Catalog MCP

这些客户端统一调用 SeatRuntime command/event API，不自行判断 ACP/PTY，不访问 ChatTab transport map。

## 16. Composition 与数据流

### 16.1 启动

```text
generated descriptors
  → build EnvironmentRevision
  → build AgentHostServices
  → AgentRegistry.fromDescriptors
  → validate manifest/capability matrix
  → create runtime-owned workers/caches/journal
  → publish AgentRuntime
```

pre-boot preferences/discovery 只读 descriptor manifest 和 `ExecutablePolicy`，不创建半配置 registry。

### 16.2 Seat launch

```text
LaunchIntent
  → preflight
  → ResourceSnapshot
  → ConfigPlan
  → LaunchPlan
  → PlanApplier
  → SpawnPlan
  → SeatRuntime.start
      → ExecutionTransport.open
      → ProtocolDriver.open
      → publish ready
```

### 16.3 Prompt

```text
UI / TeamBus / automation
  → SeatRuntime.submitPrompt
  → durable PromptDelivery
  → ProtocolDriver.prompt
  → AgentEvent.promptAcknowledged
  → turn events
  → PromptReceipt.completed
```

### 16.4 Reconnect

```text
ConnectionState.reconnecting
  → transport generation++
  → ExecutionTransport.open
  → ProtocolDriver.resume(nativeSessionHandle)
  → replay unconfirmed delivery by idempotencyKey
  → restore ready/idle
```

## 17. 错误与诊断

### 17.1 AgentError

统一错误模型：

- code
- stage
- agentId / seatId
- retryability
- userMessageKey
- diagnostics
- cause / stackTrace（仅诊断）

配置错误 fail fast：未知 id、缺失 required port、缺失 required capability、非法 protocol/transport、重复 capability、default id 未注册。

### 17.2 三态区分

必须区分：

- `unsupported`：agent 不支持此功能。
- `missingConfiguration`：支持但宿主配置缺失。
- `empty`：合法空数据。

不得用 null、空 list 或 no-op 混淆三者。

### 17.3 日志

- runtime 使用注入的 `AgentLogger`。
- user error 走 l10n key + cubit state。
- 不记录 token、credential、secret artifact 或完整 env。
- launch plan 记录 digest、stage、diagnostic code，不记录敏感内容。

## 18. 持久化模型

不保留旧运行时 schema 兼容：

- session 使用 `SeatBinding` v2。
- provider 使用 typed config codec 与 versioned schema。
- runtime journal、delivery record、history cursor 由 runtime 管理。
- 旧 v1 session 读取分支删除；产品如需导入旧数据，使用独立显式导入工具，不进入 runtime fallback。
- CLI 原生配置格式仍按真实 vendor schema 读写，不属于 TeamPilot 内部兼容范围。

## 19. 删除清单

以下类型/路径在终态必须归零：

- `AgentIdentityRef` / legacy agent aliases / default fallback。
- `CliToolRegistry` / `CliToolRegistryScope` / `AppAgentRegistry`。
- `CliBootstrap` / `CliBootstrapEntry` / `*_bootstrap_entry.dart`。
- `CliToolDefinition` / `CliCapability` / `*_cli_tool.dart`。
- `register` / `decorate` / `configure` / `builtIn` registry API。
- `built_in_cli_tools.dart` / `built_in_capabilities.dart`。
- `AgentHostHooks` / `AgentLog.current` / `AgentProviderCatalogHost` / `AgentProfileInfrastructureHost`。
- `runtimeLayoutDefaultTools` / `WorkspaceCliCache.bindingLookup` / `agentLstatHook`。
- `CliTransport { pty, acp }` / `AcpNoPtyFallbackCapability`。
- `AppSession.acp` / `SessionMemberBinding.acp` / `seed*MemberAcp`。
- `ShellLaunchSpec`、`AcpLaunchPlan`、`CliHeadlessLaunchContext` 三套 launch 表示。
- `memberShells` / `memberAcpRuntimes` / `memberSshSessions` / `memberRemoteBusMounts` 并行 transport map。
- `McpCapability.write` / `PromptCapability.materialize` /
  `SkillCapability.materializeSkills` 直接 target IO（已删除；改为
  `planConfig` / `plan` / `planSkills` 产出 `ApplyPlan`）。
- `apply_plan_ssh_compiler.dart` 及长期 bash/tar plan interpreter。
- `AgentUiFactory` 接口与全部 no-op 实现。
- production no-op required ports。
- process-global worker/cache/lock singleton。
- app 对具体 agent package/symbol 的 import。

## 20. 测试与架构门禁

### 20.1 Kernel / Manifest

- AgentId 校验、JSON、相等性。
- descriptor/definition id/metadata 一致性。
- registry 不可变、重复 id、default id、capability cardinality/order。
- protocol/transport matrix 校验。
- required port 缺失 fail fast。
- 两个 runtime 使用不同 fs/catalog/logger 并存。

### 20.2 Runtime

- SeatLifecycle、ConnectionState、TurnState、PromptDeliveryState 全跃迁。
- 迟到 generation 结果被拒绝。
- ended runtime 不被复用。
- cancel 正在执行的 start/prompt。
- auth_required 恢复与未确认 prompt 幂等重放。
- remote target 缺失时 fail closed。
- runtime teardown 释放 worker/cache/lock/subscription。

### 20.3 Plan / Apply

- local 与 remote 对同一 ConfigPlan 产生相同结果。
- path sandbox、precondition、missing blob、replay-safe。
- resource provider 顺序、冲突、diagnostics。
- import/export/materialization 共用 codec。
- 无 target capability 时返回结构化 unsupported。

### 20.4 Event / History

- typed event 只解码一次。
- journal replay 幂等。
- ACP/TUI/headless/hook 产生统一 event。
- projection 不依赖 cubit。
- history full/incremental id 一致。
- worker 按 runtime/root 隔离。

### 20.5 架构门禁

- pubspec dependency closure 校验，不只扫描 import 文本。
- agent 包不得 import bundle/app/其它 agent 包。
- kernel/contracts/runtime/agent 包不得 import Flutter、dartssh2、PTY 或 cubit。
- app 不得 import 具体 agent package 或 bundle concrete facade。
- 禁止可变 top-level host binding、required no-op port、process-global worker/cache。
- 所有 agent 包进入 CI analyze/test，不只测试 common/api/Claude/bundle。
- bundle 生成物无漂移。
- “新增测试 agent 只改 fixture package + manifest，不改 app” 的契约测试。

## 21. 验收标准

- 新增一个 built-in agent：只增加 agent 包、可选 UI 包、bundle manifest 和生成物；app 业务代码 diff 为零。
- 新增一个 transport：只增加 host adapter 和 composition 注册；agent 包与 conversation/UI diff 为零。
- PTY/ACP/SSH/headless 使用同一 launch、prompt、cancel、resume、event 语义。
- remote staging 不完整时失败，不允许本地 fallback。
- automation 在 turn completed/failed 后结束，不在 queue acceptance 后结束。
- 两个 AppShell/runtime 使用不同 storage/catalog/logger 互不串扰。
- required port 不存在 noop；optional unsupported 显式可见。
- 所有第 19 节删除项在 lib/test/package 中归零。
- package analyze、app analyze、全量测试和架构门禁通过。

## 22. 实施切分（不保留兼容层）

实施可以按可验证切片推进，但每个切片出口必须删除旧形状，不形成永久兼容层。

1. **契约切片**：kernel/contracts/manifest、SeatBinding、LaunchPlan、PromptReceipt、AgentEvent。
2. **runtime 切片**：AgentRuntime、SeatRuntime、四个状态机、protocol/transport seam。
3. **plan/apply 切片**：neutral resource snapshot、ConfigPlan、统一 applier、remote helper。
4. **包闭环切片**：每个 agent descriptor 构造完整 definition，删除 `*_cli_tool.dart` 与 bootstrap DTO。
5. **composition 切片**：生成 descriptors、AppShell runtime assembler、显式 host services。
6. **消费者切片**：resource/provider/session/history/terminal/presence/pages/cubits 迁移到窄 lookup。
7. **删除与门禁切片**：删除 legacy registry/facade/全局 hook/并行 transport map，完成架构测试。

## 23. 关键决策

1. `AgentRuntime` 是 app/plane revision 级 owner；`SeatRuntime` 是 session/member 级 owner。
2. registry 只是不可变 catalog，不是 service locator 或会话状态容器。
3. protocol 与 transport 必须正交。
4. agent target capability 只生成计划，不直接写目标文件。
5. prompt acceptance、submission、turn completion 是不同状态。
6. live event 与 history transcript 是不同模型。
7. core/runtime/agent 包保持纯 Dart；Flutter UI 独立。
8. 不保留旧 API、旧 registry、旧 transport boolean 或 fallback。
9. 静态 codegen bundle 保留；动态插件平台不做。
10. 任何安全、trust、target 缺失都 fail closed。
