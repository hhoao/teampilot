# 单一 Agent Runtime：注册表、宿主端口与包边界终态重构

- 日期：2026-11-25
- 状态：设计已确认，待 controller review
- 取代：`docs/superpowers/plans/2026-11-25-cli-service-refactor.md` 中的兼容式合并路线
- 依据：`docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md`、`docs/cli-architecture.md`、`docs/CODE_QUALITY.md`
- 执行层终态：`docs/superpowers/specs/2026-11-25-agent-execution-runtime-design.md`（协议/传输、SeatRuntime、Plan/Apply、事件与持久化以该文为准）

## 1. 目标与边界

### 1.1 目标

把当前双注册表、双定义、静态宿主桥和具体 agent 装配收敛为一个终态：

1. 只有 `AgentId`、`AgentDefinition`、`AgentCapability`、`AgentRegistry` 一套身份与注册模型。
2. 每个 agent 包在 `AgentContext` 上构造完整、有序的运行时能力，不在 app 中通过 `register + decorate` 拼装。
3. app 只拥有 composition root，通过通用端口和 registry capability 使用 agent，不 import 或构造任何具体 agent 类。
4. 宿主依赖全部显式注入；删除可变全局 hook、静态 factory 和进程级 runtime 单例。
5. 不同 AppShell、home plane 和测试可以持有互不串扰的 `AgentRuntime`。
6. 新增 agent 只改 agent 包、bundle manifest 和生成物，不改 app 业务代码。

### 1.2 兼容性边界

- 不保留源代码兼容 API：旧类型、旧注册表、旧 bootstrap DTO、re-export facade 全部删除，不提供 alias、adapter 或 fallback。
- 内部包与 app 在同一重构程序中一起迁移；允许某个实施阶段内部短暂存在新旧代码，但该阶段结束前必须删除。
- 不改变用户已有数据格式、session JSON、provider 凭证格式或 CLI 原生配置格式。
- 不新增 CLI，不改变用户可见行为、l10n 文案或产品流程。
- 不引入运行时 Dart 插件加载、反射或动态 classpath 扫描。
- `CliSessionCapability` 等领域名可以保留；需要删除的是 `CliCapability` marker alias 和 legacy registry 类型，不是所有以 `Cli` 开头的领域契约。

### 1.3 现状证据

- `CliToolRegistry` 被 144 个生产文件引用；`CliToolRegistry.builtIn()` 有 108 个调用点（不含声明）。
- `AppAgentRegistry` 是显式的第二注册表，并在 session-home hook 中回退到 legacy registry。
- 生成的 `AgentDefinition` 与生产 legacy definition 没有能力对等：所有 agent 都缺少 executable、plugin、workspace base info、provider、member config 等能力；部分 ACP 注入和 storage 注入缺失。
- `built_in_cli_tools.dart` 仍按 11 个具体 agent 手写注册、decorate、label、credential/model service 和 installer。
- `teampilot-agent-api` 有 21 个可变宿主绑定，另有静态 cache、lock pool 和 isolate worker 单例。
- app 没有直接 import 具体 agent 包，但 39 个文件通过 `built_in_capabilities.dart` 引用具体 agent 符号，实际装配层仍然知道所有 agent。
- 启动当前是两阶段：先创建未配置的 legacy registry 供 discovery/preferences 使用，home plane 就绪后再 `configure`；`SessionPreferencesCubit` 与 registry 形成循环依赖。

## 2. 终态包边界

```text
teampilot-common
  AgentId / 纯数据 / 纯引擎

teampilot-agent-api
  AgentDescriptor / AgentDefinition / AgentCapability / AgentRegistry
  AgentContext / AgentHostServices / 窄宿主端口
  通用 launch、resource、history、provider、session 引擎
  可选 filesystem capability

teampilot-agent-<name>
  AgentDescriptor（id、metadata、portable executable policy、definition factory）
  AgentDefinition（完整有序 capabilities）
  agent 专属 provider/session/history/UI/installer 实现
  只依赖 common/api，不依赖 app 或其它 agent 包

teampilot-agents-bundle
  manifest
  生成 agentDescriptors / builtInAgentIds / registerAllAgents
  不再导出具体 agent API

teampilot app
  HomeStorage / RuntimeContext / Cubit / Repository / UI
  AgentHostServices 的 app 实现
  AgentRuntimeAssembler / AgentRuntime owner
  只依赖 common/api/bundle 的生成注册入口
```

### 2.1 依赖规则

- `common` 不依赖 Flutter。
- `api` 只依赖 `common` 和最小 Flutter 类型（如 `Widget` / `BuildContext`）。
- agent 包不得 import `package:teampilot/`，不得 import 其它 agent 包。
- app 不得 import `package:teampilot_agent_*`。
- bundle 是唯一允许 import 全部 agent 包的运行时包，并且只提供生成入口。
- 共享实现进入 api；纯数据进入 common；agent 专属实现留在 agent 包；宿主实现留在 app。

## 3. 核心契约

### 3.1 身份

只保留 `AgentId`：

- 删除 `AgentIdentityRef` interface 和 `AgentIdentityRefAgentId` extension。
- 所有 API、repository key、map key、函数参数使用 `AgentId`。
- 未知 id 不兜底为默认 agent；需要默认值时显式使用 `registry.defaultId`，且默认 id 必须已注册。

### 3.2 AgentDescriptor

`AgentDescriptor` 是 agent 包向宿主暴露的不可变清单项：

```dart
abstract interface class AgentDescriptor {
  AgentId get id;
  AgentMetadata get metadata;

  /// Pre-boot executable discovery needs no home-plane runtime services.
  CliExecutableCapability createExecutableCapability();

  /// Builds the complete runtime definition from explicit host services.
  AgentDefinition createDefinition(AgentContext context);
}
```

- `@TeampilotAgent` 标注 `AgentDescriptor` 实现，不再标注运行时 `AgentDefinition`。
- descriptor 必须可由 builder 静态校验：id 合法且唯一、metadata 完整、存在 `AgentContext` 工厂、barrel 导出 descriptor。
- executable capability 是 portable 的：只依赖构造参数和调用时传入的 runner/fs，不捕获全局状态。
- bundle 生成 `agentDescriptors`、`builtInAgentIds` 和 `registerAllAgents`。
- 启动前只允许读取 descriptor 的 id/metadata/executable policy，不创建半配置 registry。

### 3.3 AgentDefinition

```dart
abstract interface class AgentDefinition {
  AgentId get id;
  AgentMetadata get metadata;
  Iterable<AgentCapability> get capabilities;
}
```

- `capabilities` 是完整且有序的列表，注册时物化一次并快照。
- descriptor 与 definition 必须共享同一个 metadata 值来源（通常为包内 const）；registry 校验两者 id 和 metadata 内容一致。
- 删除 `CliToolDefinition`、`CliCapability`、`isLaunchSupported`。
- `launchable` 由必需的 `CliTransportCapability` 派生。
- transport、hook support、provider persistence 等能力事实不再在 metadata 中重复存储；metadata 只保留 `displayName`、`icon`、`iconKey`、`usageCategory`、`usageColor` 等展示数据。
- 删除当前无生产消费者的 `AgentUiFactory`。UI 通过 `ProviderCapability`、`InteractiveCliLoginCapability` 和必要的 `AgentUiContribution` capability 暴露。
- 禁止 definition 在构造时查询 registry、安装全局 hook、启动 timer 或订阅 stream。

### 3.4 AgentCapability 与能力基数

- 只保留 `AgentCapability` marker。
- `capability<T>` 用于唯一能力；`capabilitiesOf<T>` 用于同类型有序集合。
- contribution provider 可以出现多个同类型实例，顺序由 definition 决定。
- 唯一能力（session、provider、executable、transport、terminal behavior 等）通过注册契约校验最多一个。
- 同一个实现可以满足多个接口，例如 chat interaction 同时实现 `RuntimeEventCapability`；校验按接口而不是实现类计数。

### 3.5 AgentRegistry

```dart
final class AgentRegistry {
  factory AgentRegistry.fromDescriptors(
    Iterable<AgentDescriptor> descriptors, {
    required AgentContext context,
    AgentId? defaultId,
  });

  factory AgentRegistry.fromDefinitions(
    Iterable<AgentDefinition> definitions, {
    AgentId? defaultId,
  });

  AgentDefinition? tryGet(AgentId id);
  AgentDefinition require(AgentId id);

  T? capability<T extends AgentCapability>(AgentId id);
  Iterable<T> capabilitiesOf<T>(AgentId id);

  Iterable<AgentDefinition> get all;
  Iterable<AgentDefinition> get launchable;
  Iterable<AgentDefinition> withCapability<T extends AgentCapability>();

  AgentId? get defaultId;
}
```

- 构造时一次性校验并提交，构造后不可变。
- registry 自身校验 id 唯一、descriptor/definition 一致、default id 已注册；`AgentRuntimeAssembler` 校验产品级能力全集与顺序契约。
- 删除 `register`、`decorate`、`configure`、`builtIn` 单例和可变 `defaultId` setter。
- 重复 id 抛出包含两个实现类型的配置错误。
- `defaultId` 若提供，必须存在于本次注册集合。
- 实现窄接口 `ResourceProviderLookup`；其 `providersOf<T>` 不约束 `T` 必须继承 `AgentCapability`，因为 contribution provider 是独立轴线。
- 业务 helper 不进入 registry 核心：
  - native team / member preset → `TeamBehaviorCapability` + product policy。
  - ACP-only / transport → `CliTransportCapability`。
  - lifecycle fallback → session lifecycle service。
  - launch security → launch-security resolver。
  - default provider → `ProviderCapability`。

### 3.6 注册校验

`AgentRuntimeAssembler` 在发布 registry 前执行：

- id 唯一、descriptor id 与 definition id 一致、两者 metadata 内容一致。
- 每个 launchable agent 必须具备：
  - `CliTransportCapability`
  - `CliExecutableCapability`
  - `CliSessionCapability`
  - `TeamBehaviorCapability`
  - `TerminalBehaviorCapability`
  - `PluginCapability`
  - `ChatInteractionCapability`
  - `RuntimeEventCapability`
  - `WorkspaceBaseInfoCapability`
  - `CliLaunchSecurityCapability`
  - `ProviderCapability`
  - `MemberConfigInspectionCapability`
- ACP transport 与 `AcpCapability` 存在性一致。
- launch arg provider 子序列和 prompt contribution provider 子序列符合包声明的顺序契约。
- native team / member preset 的产品允许列表由 composition policy 校验，不再以具体 id 散落在 registry 中。
- 校验失败时 registry 不发布，错误包含 agent id、缺失/重复能力类型和修复提示。

## 4. 显式宿主服务

### 4.1 AgentContext

`AgentContext` 持有不可变的 `AgentHostServices`，不再提供静态安装入口。

`AgentHostServices` 按职责分组，组内是窄接口：

- **Platform**：`AgentHomeStorage`、`AgentWritableFileSystem`、`AgentProcessRunner`、`AgentLogger`、`AgentHttpClient`。
- **Provisioning**：provider catalog factory、profile infrastructure、prompt materializer、binary installer、transport starter。
- **Integration**：transport failure classifier、bus bridge locator、SSH login context factory、catalog policy、credential event sink。

必需端口在 `AgentContext` 构造时校验；测试显式提供 fake。生产禁用 noop 替代必需服务。

### 4.2 现有全局桥的处置

| 现有全局状态 | 终态 |
|---|---|
| `AgentLog.current` / `install` | `AgentHostServices.logger`；能力构造时显式持有；无 context 的 helper 接收 logger 参数 |
| `AgentProviderCatalogHost.factory` / `launchFactory` | `AgentProviderCatalogFactory` 端口 |
| `AgentProfileInfrastructureHost` | `AgentProfileInfrastructure` 端口 |
| `AgentHostHooks.isTransportFailure` | `AgentTransportFailureClassifier` 端口 |
| `AgentHostHooks.diskFileSystem` | 可选 `AgentOverlayFileSystem.diskView` |
| `AgentHostHooks.isSymlinkStat` / `agentLstatHook` | `AgentSymlinkStat` / `AgentSymlinkFileSystem` |
| `AgentHostHooks.isLocalFileSystem` / `localFileSystem` | `AgentLocalFileSystem` marker + 显式 provider |
| `AgentHostHooks.copyFilePrivate` | 可选 `AgentPrivateFileSystem` |
| `AgentHostHooks.sessionMemberHome` | agent 自持 `CliSessionCapability` / session-home capability |
| `AgentHostHooks.promptHub` | `AgentPromptMaterializer` 端口 |
| `AgentHostHooks.catalog*Entries` | 不可变 `AgentCatalogPolicy` 数据 |
| `AgentHostHooks.cursorProviderId` | Cursor capability 显式持有 catalog/resolver |
| `AgentHostHooks.workspaceTrust` | `WorkspaceTrustCapability` |
| `AgentHostHooks.busBridgePath` | `AgentBusBridgeLocator` 端口 |
| `AgentHostHooks.sshLoginContext` | `AgentSshLoginContextFactory` 端口 |
| `runtimeLayoutDefaultTools` | 调用方显式传入 tool ids；pre-boot 使用生成的 `builtInAgentIds` |
| `WorkspaceCliCache.bindingLookup` | 显式 capability lookup + `CacheLayoutCapability` |

### 4.3 缺失语义

- 必需服务缺失：构造期异常。
- 可选 FS 能力缺失：明确返回 unsupported 或由调用方执行明确 fallback；不得 dynamic probe 后吞掉所有 `NoSuchMethodError`。
- catalog 合法为空与 catalog 服务缺失是两种状态，前者返回空列表，后者抛配置错误。
- prompt、trust、permission、cache binding 不得因 hook 未安装而静默跳过。

## 5. AgentRuntime 与 composition root

### 5.1 所有者

```text
AppShell
  └─ AgentRuntime
       ├─ AgentRegistry
       ├─ AgentHostServices
       ├─ history workers / caches / lock pools
       └─ registry-resolved runtime endpoints
```

- `AgentRuntime` 由 `AgentRuntimeAssembler` 构造，AppShell 持有并释放。
- 不使用 `AppAgentRegistry.instance` 或其它进程级 registry 单例。
- 一个 AppShell 一个 runtime；测试可以为每个用例创建独立 runtime。
- runtime 绑定稳定的 `HomeStorage` facade。home plane 切换时，facade 指向新 plane，能力在调用时读取当前 fs/path/context，不重新注册 definition。

### 5.2 装配流程

```text
生成 agentDescriptors
  → 构建 plane-aware HomeStorage facade
  → 构建 AgentHostServices
  → 创建 AgentContext
  → AgentRegistry.fromDescriptors(...)
  → 校验能力与顺序
  → 创建 history workers / owned caches
  → 发布 AgentRuntime
```

- `registerAllAgents` 只负责从 descriptor 创建 definition；校验与生命周期由 assembler 负责。
- 删除 `wireCliBootstrap` 中按具体 agent 写的 map、`built_in_cli_tools.dart` 和 `AppAgentRegistry._publishApiHooks`。
- app bootstrap 只提供通用服务，不提供 `ClaudeBootstrapEntry` / `GrokBootstrapEntry` 等具体 DTO。

### 5.3 打破启动循环

- `SessionPreferencesCubit` 只依赖 descriptor 的 executable policy，不依赖完整 registry。
- pre-boot CLI discovery 遍历 `agentDescriptors`，使用 portable executable capability；不创建半配置 registry。
- provider catalog repository/service 是独立底层服务，不依赖 `AppProviderCubit`。
- `AppProviderCubit` 在 registry 之后构造，并观察同一个 catalog service。
- credential/model service 由 agent definition 使用通用 storage/catalog/runner 端口在包内构造。
- Grok OAuth authority、refresher、credential adapter 和 lease endpoint 在 Grok 包内构造；app gateway 通过通用 `SessionCredentialCapability` 解析 endpoint，不从 bootstrap map 反查具体类型。

### 5.4 App 使用方式

- 服务构造函数接收 `AgentRegistry` 或更窄的 `AgentCapabilityLookup` / `ResourceProviderLookup`。
- Widget 通过 `AgentRegistryScope` 获取；`of()` 必须存在，删除 `maybeOf ?? builtIn`。
- 可复用 widget 优先显式构造参数，不使用 ambient lookup。
- `AppShell` 暴露 `agentRuntime`，不再暴露 `cliToolRegistry` 与 `bootstrap`。
- 所有具体能力调用改为 `runtime.registry.capability<T>(id)`。

## 6. 数据流

### 6.1 Launch

```text
LaunchContext
  → definition.capabilities 中有序的 CliLaunchArgProvider
  → CliLaunchArgAssembler
  → argv / env / constraints
```

- provider 在 definition 中的相对顺序是契约，不允许通过 decorate 追加。
- 每个 agent 的现有 launch 顺序由契约测试锁定。

### 6.2 Resource

```text
ResourceProviderLookup
  → Prompt/Skill/MCP/Hook contribution providers
  → typed neutral assembler
  → target capability
  → CLI-native files / env
```

- 来源契约与 target capability 保持独立。
- registry 只提供 provider 查询，不直接写 CLI 配置。
- 动态 workspace/plugin/extension provider 在 launch 时注入，不注册进全局 agent definition。

### 6.3 Provider / Credential / UI

- provider 列表、模型、effort、credential action、form section、login 均从 capability 获取。
- app 不构造 `ClaudeProviderCredentialsService`、`CursorAgentModelsService` 等具体服务。
- agent 包通过通用 catalog/storage/runner/transport 端口实现具体行为。
- UI 文案仍由 app l10n 提供；agent 包通过 label callback 或 localization port 获取。

### 6.4 Session / History / Runtime

- session config dir、isolated home、history parser、runtime event、presence、terminal observation 全部由对应 capability 提供。
- history worker 的 decoder/adapter 由 capability 或 descriptor 提供，api 不认识具体 agent。
- 缓存和 worker 的生命周期归属 runtime。

## 7. App 中具体 agent 引用的消除

删除 `built_in_capabilities.dart`，按领域把直接具体类使用替换为能力：

| 领域 | 目标能力/端口 |
|---|---|
| provider persistence / credential artifact / import mirror | provider capability 族 + `CredentialArtifactCapability` |
| workspace trust | `WorkspaceTrustCapability` |
| session home / lifecycle / cache layout | 现有 session/cache capability |
| roster / presence | 现有 `RosterActivityCapability` |
| history adapter | `AiHistoryCapability` / descriptor-provided adapter factory |
| installer / ACP adapter | executable / ACP settings / installer capability |
| remote command encoding | `AgentCommandBuilderCapability` |
| provider form / credential binding / login | provider UI capability / `InteractiveCliLoginCapability` |
| usage auth / catalog | usage/auth capability |
| brand icon / display name / usage color | registry metadata |

新增能力接口只封装现有调用点所需行为，不新增产品功能。具体方法签名在实现计划中从调用点提取并锁定。

## 8. 缓存、锁与 worker

- `ClaudeCompatibleSideResolver`、`ClaudeWorkflowResolver`、`CliPluginProvisionCache` 的缓存改为实例所有，key 包含 filesystem/root 身份。
- `RuntimeLayout` 与 `CliSessionManifestStore` 的 lock pool 改为实例所有或 root/backend 限定，禁止无关 plane 互相阻塞。
- `JsonlDecodeWorker`、`JsonlPageWorker` 由 runtime 创建、配置和释放；删除公共可变 timeout 单例。
- capability 不持有 process-global mutable cache。
- 纯函数保持无状态；需要缓存的引擎以显式实例注入。

## 9. 错误与诊断

- 配置错误 fail-fast：重复 id、未知 id、缺失必需能力、能力基数冲突、required port 缺失、default id 未注册。
- 错误消息包含 agent id、能力类型和注册集合摘要，不泄露凭证或配置内容。
- 运行时预期失败通过现有 result/error 类型传递。
- 资源非空但无 target capability 时返回结构化 unsupported diagnostic。
- 不再把“未安装宿主服务”解释为“空数据”或“功能不支持”。
- 日志通过注入的 `AgentLogger`；用户可见错误仍走 l10n + cubit state。

## 10. 实施阶段

每个阶段结束必须可编译、定向测试通过；阶段内部可以短暂保留旧代码，但阶段出口必须完成删除，不形成兼容层。

### Phase 1：核心契约与显式端口

- 实现 `AgentDescriptor`、`AgentHostServices`、不可变 `AgentRegistry`。
- 身份 API 改为 `AgentId`，删除 `AgentIdentityRef`。
- 将 api/agent 包中的全局宿主桥改为显式端口或可选 FS 接口。
- 删除 `AgentHostHooks`、`AgentLog.install/current`、静态 catalog/profile factory、`agentLstatHook`。
- 增加双 runtime 隔离测试与禁止可变全局宿主的架构测试。

### Phase 2：包内 definition 闭环

- 每个包提供 `AgentDescriptor`，由 descriptor 构造完整 `AgentDefinition`。
- 合并 `*_cli_tool.dart` 到 `*_agent_definition.dart`，保留 launch/prompt provider 精确顺序。
- 补齐 executable、session、provider、plugin、workspace、transport、headless、MCP、skill、UI 等能力。
- `ClaudeBootstrapEntry` / `CodexBootstrapEntry` 中的纯 provider/auth helper 先移到 provider/auth 模块，再删除 DTO 文件。
- 删除 `CliToolDefinition`、`CliCapability`、`CliBootstrap`、`CliBootstrapEntry`、全部 `*_cli_tool.dart` 与 `*_bootstrap_entry.dart`。

### Phase 3：单一 composition root

- 实现 `AgentRuntimeAssembler` / `AgentRuntime`。
- bundle 只生成 descriptor 清单、内置 id 和注册函数。
- 重写 app bootstrap，消除 preferences/provider cubit 循环。
- 删除 `CliToolRegistry`、`AppAgentRegistry`、`built_in_cli_tools.dart`、`wireCliBootstrap` 的 legacy 装配。

### Phase 4：app 消费者与具体引用迁移

按以下顺序独立提交、独立验证：

1. resource / launch / config profile
2. provider / credential / model / usage
3. session / history / terminal / presence
4. runtime event / remote readiness / install / MCP
5. pages / widgets / cubits / repositories / app bootstrap

- `CliToolRegistryScope` 改为 `AgentRegistryScope`，删除所有 singleton fallback。
- 删除 `built_in_capabilities.dart`。
- app 对具体 agent import 和具体 agent 类型引用归零。

### Phase 5：生命周期与收尾

- cache、lock、worker 改为 runtime 实例并释放。
- 重写 fake/registry 测试，删除 legacy 形状断言。
- 更新架构文档与新增 agent 流程。
- 跑包级 analyze、app analyze、全量测试和全部架构门禁。

## 11. 测试与验收

### 11.1 API 单测

- `AgentId` 校验、JSON、相等性。
- registry 一次性构造、不可变、重复 id、未知 id、default id 校验。
- 唯一/多个能力查询、有序快照。
- 缺失必需能力和 ACP/transport 不一致 fail-fast。

### 11.2 Bundle 契约测试

- descriptor id 集合与生成注册集合一致。
- 每个 launchable agent 的必需能力全集。
- launch arg provider 与 prompt provider 精确顺序。
- metadata 与 capability 事实一致。
- 每个 locale 的 UI 标签来源完整。
- 生成物确定且无漂移。

### 11.3 隔离与架构门禁

- 两个 `AgentRuntime` 使用不同 fs/catalog/logger 可并存。
- pre-boot descriptor 访问不安装全局状态。
- api 无可变顶层宿主绑定（明确 allowlist 仅限不可变常量）。
- app 不 import 具体 agent 包或 bundle 的具体导出 facade。
- 禁止 `AgentHostHooks`、`AgentLog.current`、静态 factory、`CliToolRegistry`、`CliBootstrap`。
- cache 不跨 filesystem/root 身份。
- worker 在 runtime/test teardown 后释放。

### 11.4 App 回归

- app bootstrap 与 home plane 切换。
- provider/credential/model/login。
- PTY 与 ACP launch、launch argv 顺序。
- Prompt/Skill/MCP/Hook staging 与物化。
- session lifecycle/history/runtime event/presence。
- remote readiness/install/SSH login。

### 11.5 完成标准

- 所有包 `dart analyze` 无 error。
- `cd client && flutter analyze --no-fatal-infos --no-fatal-warnings` 无 error。
- `cd client && dart run tool/run_tests.dart` 全量通过，读取摘要行确认 `All tests passed!`。
- 第 12 节删除清单在 `client/lib`、`client/test`、api/common/agent 包中全部归零。

## 12. 最终删除清单

- `AgentIdentityRef`
- `CliToolRegistry` / `CliToolRegistryScope`
- `CliBootstrap` / `CliBootstrapEntry`
- `CliToolDefinition` / `CliCapability`
- `AppAgentRegistry`
- `built_in_cli_tools.dart`
- `built_in_capabilities.dart`
- `*_cli_tool.dart`
- `*_bootstrap_entry.dart`
- `AgentHostHooks`
- `AgentLog.current` / `AgentLog.install`
- `AgentProviderCatalogHost`
- `AgentProfileInfrastructureHost`
- `runtimeLayoutDefaultTools`
- `WorkspaceCliCache.bindingLookup`
- `agentLstatHook`
- app 对 `package:teampilot_agent_*` 的任何 import

## 13. 风险与缓解

| 风险 | 缓解 |
|---|---|
| 生成 registry 当前只是骨架，直接切换会丢失能力 | Phase 2 先做逐 agent 能力对等与顺序契约测试，再切换调用方 |
| 全局 hook 隐藏在多处，删除后出现初始化顺序问题 | 改为显式端口和双 runtime 隔离测试；required port 构造期校验 |
| 144 个生产调用点一次性迁移容易失控 | 按 domain 切片，每片独立 analyze + 定向测试 |
| 具体 agent 引用转为 capability 时接口过胖 | 按真实调用点提取窄能力，遵循 interface segregation |
| 静态 cache/lock 改为实例后生命周期泄漏 | runtime 统一持有并释放；测试 teardown 校验 |
| home plane 切换导致 capability 捕获旧 plane | 绑定稳定 facade，调用时解析当前 plane；plane 切换测试覆盖 |
| 保留“临时兼容”变成永久技术债 | 每阶段出口删除旧类型，架构门禁禁止旧符号新增 |

## 14. 非目标

- 不设计新的凭证存储格式。
- 不重写 CLI 原生配置格式。
- 不新增用户可见功能或翻译。
- 不把 agent 包变成可运行时动态加载的插件。
- 不为了重命名而重命名所有领域契约；只删除身份与注册层的 legacy 类型。
