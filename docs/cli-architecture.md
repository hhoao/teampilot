# CLI Architecture

TeamPilot 支持多个 CLI 工具（Claude Code、Cursor、Codex、OpenCode、FlashskyAI、Gemini、CodeBuddy、Antigravity、Qoder、Grok）。其中 Antigravity、Qoder 与 Grok 是 **ACP-only**（无 PTY）。Antigravity 能力形状见 [cli-formats/antigravity.md](cli-formats/antigravity.md)。本文档定义 CLI 代码的组织规范、能力接口模式、以及新增 CLI 的完整流程。

ACP 启动判定统一在
`services/chat/launch/session/launch_acp_policy.dart`。新增 CLI 时只声明
`AcpCapability` 与 `AgentManifest` 的 protocol/transport 声明，不要在 launch 代码里写
`Platform.isAndroid` 或 `cli == <value>` 分支。

## 目录结构

每个 CLI 的具体实现集中在对应 agent package 中：

```
client/packages/teampilot-agents/teampilot-agent-<cli>/
  lib/src/
    <cli>_agent_descriptor.dart       # kernel AgentDescriptor（生产注册入口）
    <cli>_cli_tool.dart               # package-owned capabilities 组合
    <cli>_bootstrap_entry.dart        # 运行时服务注入（如需要）
    capabilities/                     # 启动、会话、终端、Hook、MCP 等能力
    provider/                         # Provider、凭证、模型、表单、持久化
    widgets/                          # CLI 专属 UI（如需要）
```

跨 CLI 契约定义在 `teampilot-agent-api`，不可变 registry 与 descriptor 校验归
`teampilot-agent-kernel`，内置 agent 的组合与公开出口归
`teampilot-agents-bundle`。App 只保留宿主适配，不得在 `lib/services/cli/` 下重新
引入按 CLI 命名的全局注册表或具体能力矩阵。

### 测试归属

测试按“谁拥有行为”放置，不按历史目录镜像：

| 位置 | 测试内容 |
|------|----------|
| `client/packages/teampilot-agent-*/test/` | 包内契约、纯 Dart 状态机、协议 driver；只依赖本包及下层包，不依赖 app 或 bundle |
| `client/packages/teampilot-agents/teampilot-agent-<cli>/test/` | 具体 CLI 的 descriptor、launch、hook、provider、history、usage 等包级行为 |
| `client/test/app/agent_catalog/` | bundle 全量 catalog、跨 agent 注册与能力契约测试 |
| `client/test/app/agent_runtime/` | App 装配、HomeStorage、PTY/SSH/文件系统、真实进程、Cubit/UI 投影等宿主集成测试 |
| `client/test/services/` | App 领域服务与 UI 集成测试；不得仅因为 import 了 agent 包就迁入包内 |

新增包级测试必须放在拥有实现的包内。需要同时验证多个包或 app 装配时，才放在
`client/test`。CI 会枚举所有内置 agent 包并分别运行其测试，避免测试迁移后漏跑。
依赖 `flutter_alacritty` 的包必须声明本地 `flutter_pty_new` override，否则独立
`pub get` 会解析到不兼容的 hosted 版本。

CLI 专属 UI 组件也放在 agent package 内，由对应 ProviderForm / CredentialBinding
能力引用；不要在 `widgets/` 下散落 `claude_*` 组件。

### 共享基础设施

`services/cli/` 根下只放跨 CLI 的 App 共享辅助（如 `cli_executable_discovery.dart`）。
能力契约、launch assembler 和会话生命周期 manifest 归 `teampilot-agent-api`；不可变
registry 与 descriptor 校验归 `teampilot-agent-kernel`。App 侧装配边界如下：

```
services/
  cli/
    agent_capability_catalog.dart     # App 查询接口 + kernel definition extension
    cli_display_name.dart             # l10n 展示名适配
    cli_session_capability.dart       # session capability 查询 helper
    binary_archive_installer.dart     # App 二进制安装实现
    member_config/                    # 成员配置读取
  host/
    agent_catalog.dart                # 生产 AgentCatalog 与执行视图
    app_host_capabilities.dart        # 宿主能力贡献装配
    app_host_environment.dart         # 宿主端口装配
    agent_execution_host_services.dart
  resource/
    prompt_hub_service.dart           # 非 staged prompt 兼容入口
  terminal/observation/
    terminal_observation_contributor.dart
  chat/launch/
    config_profile_context.dart
    session/provider_session_home.dart
    workspace/workspace_base_info_capability.dart
  hook/hook_event_capability.dart
  plugin/plugin_capability.dart
widgets/cli/agent_catalog_scope.dart    # Widget tree catalog override
packages/teampilot-agent-api/
  src/launch/cli_launch_arg_assembler.dart
  src/session_lifecycle/
```

执行链只依赖窄 `AgentExecutionCapabilities`，由 composition root 显式注入；不得通过
`AgentCatalog.instance` 或默认 getter 隐藏全局依赖。`services/cli/session_lifecycle/`
和 `services/cli/registry/` 已退役，不再保留兼容 export。

## 能力接口模式

### 展示与可选行为

- 本地化名称由 `CliExecutableCapability.labelKey` 声明完整 translation key，文案放在
  对应 agent package 的 `assets/i18n/<engine>_<locale>.i18n.json`；App 只通过
  `l10n_extensions.dart#translationText` 解析。Usage 与普通 UI 共用 `cliDisplayName`。
- fallback 图标由 `AgentMetadata.fallbackIconKey` 声明语义，App 只维护语义到
  Material 图标的映射，不维护 AgentId 表。
- Provider 凭证动作由 `ProviderCredentialActionSpec.kind` 声明能力；feature 按 kind 选择
  `provider` namespace 的通用标签，agent 只提供 `labelArgs`。只有实质不同的整句文案才使用
  可选 `labelKeyOverride`，且仍是完整 key；section key 与结果样式由 `ProviderCapability` 提供。
- 可选功能使用独立能力，例如 `SessionUsageAccountCapability`（账户级 Usage）
  与 `AcpCopyStyleCapability`（ACP 文案变体），不为单一 Agent 给基础接口增加
  强制成员。

### 原则

**外部代码不得通过 `if (cli == CliTool.X)` 判断 CLI 身份。** 所有 CLI 差异化行为通过能力接口暴露。

App 通用层也不得内置 `AgentId('claude')` 这类身份表；内置身份只允许出现在
agent package、bundle 组合层、宿主适配器和明确的产品默认值中。
`client/test/agent_modularity_test.dart` 会扫描 `client/lib` 并阻止通用层重新引入
内置身份字面量、直接依赖具体 agent package，或从 bundle facade、生成注册表
和组合入口读取内置能力/身份；通用层只通过注入的 `AgentCapabilityCatalog`
解析注册身份与协议。Hook 导入方言与事件映射由
`HookImportCapability` 贡献，事件名唯一事实源仍是该 agent 的
`HookSupportCapability`。

```dart
// ❌ 禁止
if (cli == CliTool.cursor) return false;

// ✅ 正确
final cap = registry.capability<TeamBehaviorCapability>(cli);
return cap?.defaultForceWaitBeforeStop ?? false;
```

### 模式定义

1. **接口** — 在 `teampilot-agent-api/` 中定义，继承 `AgentCapability`：

```dart
// teampilot-agent-api/team_behavior_capability.dart
abstract interface class TeamBehaviorCapability implements AgentCapability {
  bool get defaultForceWaitBeforeStop;
}
```

2. **实现** — 在 `{cli_name}/capabilities/` 中提供具体实现：

```dart
// cursor/capabilities/team_behavior.dart
final class CursorTeamBehavior implements TeamBehaviorCapability {
  const CursorTeamBehavior();
  @override
  bool get defaultForceWaitBeforeStop => false;
}
```

3. **注册** — 在 `{cli_name}_agent_definition.dart` 中声明：

```dart
final class CursorAgentDefinition implements AgentDefinition {
  // 字段
  final TeamBehaviorCapability teamBehavior;

  // 构造函数默认值
  CursorCliTool({
    ...
    this.teamBehavior = const CursorTeamBehavior(),
    ...
  });

  // 注册到 capabilities 列表
  @override
  Iterable<AgentCapability> get capabilities => [
    ...
    teamBehavior,
    ...
  ];
}
```

4. **使用** — 通过 registry 解析：

```dart
final cap = AgentCatalog.instance
    .capability<TeamBehaviorCapability>(cli);
```

### Hub 契约 vs 基础设施能力

| 类型 | 示例 | 特点 |
|------|------|------|
| **Hub 契约（目标侧）** | `ProviderCapability` / `SkillCapability` / `PluginCapability` / `McpCapability` / `HookCapability` / `PromptCapability` | `ProviderCapability` 负责模型、凭证与 session-home；Skill/MCP/Hook/Prompt Capability 只负责把已组装的中立结果物化为 CLI 原生配置 |
| **资源来源契约** | `PromptContributionProvider` / `SkillContributionProvider` / `McpContributionProvider` / `HookContributionProvider` | 独立于 `AgentCapability` 的来源接口；只读取或生成中立 Contribution，不写 CLI 配置、不生成脚本 |
| **基础设施能力** | `CliSessionCapability`<br>`TerminalBehaviorCapability` | 会话/终端等行为差异；多为纯数据 + 少量方法，`const` 实例，可能经 BootstrapEntry 注入运行时服务 |

### 运行时资源供给管线

Prompt、Skill、MCP、Hook 的来源与 CLI 方言是两条独立轴线。启动 staging 的唯一资源边界是：

```text
ResourceProviderSet
  → typed Contribution Providers（按 registry definition 顺序，再按注入顺序）
  → Prompt/Skill/MCP/Hook Assembler（各自的去重、优先级、冲突和诊断规则）
  → neutral assembled result
  → CliResourceProvisioner（按实际 session member + CLI 协调整个阶段）
  → selected CLI target Capability / ManagedHookProvisioner（物化中立结果）
  → CLI-native files / environment
```

`ResourceProviderSet.fromRegistryAndInjected` 只把 CLI definition 中同时实现
Contribution Provider 的能力与 launch 注入的动态 Provider 合并；动态 workspace、plugin、
extension、managed 来源不注册进全局 CLI definition。`ProviderCapability` 是模型/凭证
能力，不是上述四类资源的来源接口。

`CliResourceProvisioner` 每次只处理一个实际 member 的 CLI，先运行四个 typed Assembler，
再调用该 CLI 的 target Capability。非空资源没有对应 target Capability 时返回结构化
unsupported diagnostic；空资源是 no-op。Provider/Assembler 结果和诊断集合均为不可变快照，
诊断保留 CLI、资源种类、provider id 和 source id。

`PromptHubService`、`McpRegistryService`、`ResourceResolver` 以及
`HookSeatContextCompleter` 现在是兼容 facade/adapter：它们可以为非 staged 的旧调用复用
对应 Assembler，但不能重新收集一份资源或写另一套 CLI 配置。staged launch 由
`CliResourceProvisioner` 负责；session-home 兼容路径通过 `promptAlreadyMaterialized`、
`mcpAlreadyMaterialized` 等边界避免重复物化。新增来源必须进入 typed Provider，不应在
这些 facade 或 CLI ProviderCapability 中恢复 direct source assembly。

### TeamPilot Catalog MCP

每次会话启动（simple 与 mixed）都通过 extra MCP 注入托管的 `teampilot` server
（`/catalog/mcp`），并始终注入 managed skill `teampilot-catalog`（`ResourceOriginKind.managed`，
不进用户 `skills/installed`）和一句 prompt。stdio 复用 teammate-bus bridge（`--bus-url` 为
catalog URL）；SSH 走 idle HTTP 隧道。Kind 模块（skill / plugin / mcp / automation）与 handler、policy、
transport 都在 `client/lib/services/catalog/`，不按 CLI 分目录，也不进 `teammate-bus` 的
tool 列表。

## 必需能力 vs 可选能力

每个 CLI **必须**实现以下能力（由 package descriptor 声明，并在 kernel registry build 时校验）：

| 能力 | 接口 | 说明 |
|------|------|------|
| `ProviderCapability` | `teampilot-agent-api/provider_capability.dart` | Provider 目录、凭证、模型、effort、`materializeSessionHome`（session home 材料化） |
| `MemberConfigInspectionCapability` | `teampilot-agent-api/member_config_inspection_capability.dart` | 成员配置检查 |
| `CliLaunchSecurityCapability` | `teampilot-agent-api/cli_launch_security_capability.dart` | 启动安全策略（当前固定 full access） |
| `CliSessionCapability` | `teampilot-agent-api/cli_session_capability.dart` | 会话持久化/初始化/finalize、配置目录 |
| `TeamBehaviorCapability` | `teampilot-agent-api/team_behavior_capability.dart` | 团队协作行为（native team、wait-before-stop、presence、agent 预设） |
| `ChatInteractionCapability` | `teampilot-agent-api/chat_interaction_capability.dart` | Agent 状态归一化 + 结构化 ask / 审批 |
| `TerminalBehaviorCapability` | `teampilot-agent-api/terminal_behavior_capability.dart` | turn interrupt、全屏输入与注入策略（观测走 TerminalObservationContributor） |
| `CliExecutableCapability` | `teampilot-agent-api/cli_executable_capability.dart` | 可执行文件解析 / 安装 / UI |
| `PluginCapability` | `teampilot-agent-api/plugin_capability.dart` | 插件物化 |
| `WorkspaceBaseInfoCapability` | `teampilot-agent-api/workspace_base_info_capability.dart` | 工作区 extras argv + 条件 prompt；实现 `CliLaunchArgProvider` + `PromptContributionProvider`；OpenCode argv 为空 |

以下能力根据 CLI 是否支持决定：

| 能力 | 说明 |
|------|------|
| `SkillCapability` | Skill 目标物化；全部内置可启动 CLI 均注册（claude/flashskyai/antigravity 使用共享 `DefaultSkillCapability`） |
| `McpCapability` | MCP 目标写入；全部内置可启动 CLI 均注册（claude/flashskyai 共用 `FlashskyaiMcpCapability`；antigravity 用 `AntigravityMcpCapability` → `mcp_config.json`；grok 用 `GrokMcpCapability` → `$GROK_HOME/config.toml` 的 `[mcp_servers.*]`） |
| `CliLatestVersionCapability` | 声明 CLI 最新版本来源（`LatestVersionSource`：npm / HTTP / fixed / delegate / cascade）。设置页据此判断 `Update available`；未注册的 CLI 不提供 Upgrade。`AcpAdapterInstaller.latestVersionSource` 使用同一套来源。桌面端底部状态栏的批量更新检测复用同一 `LatestVersionSource`（`services/cli/cli_update_checker.dart`），不新增 capability；单个 CLI 的最新版本来源仍只由 agent 包注册。 |
| `HookCapability` | Hook 目标渲染；全部内置可启动 CLI 均注册（claude/flashskyai 共用 `ClaudeFamilyHookWriter`；antigravity 用 6 事件的 `AntigravityHookWriter`；grok 用 `GrokHookWriter` → `$GROK_HOME/hooks/teampilot.json`） |
| `PromptCapability` | Prompt 目标物化；`PromptContributionProvider → PromptAssembler → materialize(document)`，staged launch 经 `CliResourceProvisioner` 编排，`PromptHubService` 仅作兼容 facade |
| `HeadlessCapability` | 无头运行（一次性调用 + 供给） |
| `AiHistoryCapability` | transcript 定位/解析、会话恢复、tool call 解析器 |
| `ManagedProviderUsageCapability` | 余额与用量：agent 包自带预设（`presets`）、查询引擎（`queries`）与 CLI 登录凭据读取器（`credentialReader`）；app 通过 `ManagedProviderCatalog` 聚合，并按预设的 `appProviderPresetIds` 在官方供应商保存时自动创建、删除时回收条目 |
| `TerminalObservationContributor` | 可选；在 `AgentDefinition.capabilities` 上用 `is` 扫描。PTY detect/scan/listen 注册到 `TerminalObservationBus`。`TerminalLaunchController` 中禁止 `if (cli == …)` |
| `AcpCapability` | ACP spawn argv / env / translator. Optional. Claude/Codex/Antigravity use a separate adapter binary (`AntigravityAcpCapability` → `agy_acp_server.par`); Cursor/OpenCode/Gemini/CodeBuddy/Qoder pass `cli acp` / `--acp`; Grok passes `agent stdio`. |
| `AgentManifest` | `supportedProtocols` / `supportedTransports` / `compatibleLaunches` 声明合法启动组合；kernel registry build 时校验。Gemini/CodeBuddy/Antigravity/Qoder/Grok 只声明 ACP（Antigravity、Qoder 与 Grok 是 ACP-only：`launchesAcpOnly` 为 true）；session create 与 compose 读 `AgentCatalog.launchesAcpOnly`，不比较 CLI 值。 |
| `InteractiveCliLoginCapability` | Provider sign-in that only exists in the CLI's TUI (CodeBuddy `/login`): the credential bar opens the capability-built terminal dialog, then records completion. |
| `AcpSettingsCapability` | Settings extras: `usesSeparateAdapter` / `adapterExecutableName` / `adapterInstaller`。个人 ACP 开关不在这里——由 manifest 是否同时声明 ACP 与 TUI protocol 派生；ACP-only CLI 没有可选项。Antigravity 声明 `usesSeparateAdapter: true` + 置顶 `agy_acp_server` 安装器。 |
| `SessionCleanupCapability` | 声明 CLI 在 `runtime/<tool>/` 下的可回收路径（`disposableLogPaths` / `disposableCachePaths`）与必须保留的 `protectedRuntimePaths`；仅声明路径、无额外删除逻辑的 CLI 用 `DeclaredSessionCleanupCapability`。未注册该能力的 CLI 永不被存储页清理。 |
| 团队能力细分 | `TeamBehaviorCapability.supportsNativeTeam`（仅 claude、flashskyai）、`agentPresetStyle`（agent 预设） |

`SessionCleanupCapability` 的三个路径列表（`disposableLogPaths` /
`disposableCachePaths` / `protectedRuntimePaths`）由每个 CLI 在自身的
`*_agent_definition.dart` 中声明，路径相对 `<session>/runtime/<toolId>/`。
**哪些路径可被删除由所属 agent 决定，绝不依赖全局路径名白名单**：
`StoragePathRules` 只分类该 CLI 显式声明的路径（`protected` 优先，其次
`cache`，再 `log`，最后兜底 `*.log` 文件），未声明该能力的 CLI 保持原样。

Boot discovery locates separate adapters via `AcpAdapterDiscovery`; Settings must not `if (cli == …)`.

`CliSessionCapability.sessionConfigDir` 是所有历史定位 / 环境构造的**唯一**配置目录来源：如
`SessionHistoryContextBuilder` 通过它解析 toolRoot 后传给
`AiHistoryCapability.sessionEnv(toolRoot:)`，各 CLI 自行推导所需 env（cursor 的
`HOME` = 配置目录的父目录），外部代码不做 `if (cli == …)` 特判。

## BootstrapEntry 模式

当 CLI 需要运行时注入的服务（如凭证服务、模型目录），在 CLI 目录下创建 `{cli_name}_bootstrap_entry.dart`：

```dart
// claude/claude_bootstrap_entry.dart
final class ClaudeBootstrapEntry implements CliBootstrapEntry {
  const ClaudeBootstrapEntry({required this.credentialsService});
  final ClaudeProviderCredentialsService credentialsService;
}
```

然后在 agent package 的 descriptor / host capability 装配中通过 `bootstrap.entry<T>(cli)` 获取：

```dart
final claudeEntry = bootstrap.entry<ClaudeBootstrapEntry>(
  const AgentId('claude'),
);
```

在 `app_shell.dart` 中构造 BootstrapEntry 并放入 Map：

```dart
AgentCatalog.instance.configure(
  storage: homeStorage,
  bootstrap: CliBootstrap({
    'claude': ClaudeBootstrapEntry(
      credentialsService: claudeCredentialsService,
    ),
    'cursor': CursorBootstrapEntry(
      credentialsService: cursorCredentialsService,
      agentModelsService: CursorAgentModelsService(),
    ),
    // ...
  }, storage: homeStorage),
);
```

不需要注入服务的 CLI（如 flashskyai）不在 Map 中添加条目。

## 新增 CLI 流程

### 1. 添加枚举值

在 `models/team_config.dart` 的 `CliTool` 枚举中添加：

```dart
enum CliTool {
  // ... existing values
  newcli('newcli');

  const CliTool(this.value);
  final String value;
}
```

### 2. 创建目录和必需文件

```bash
mkdir -p services/cli/newcli/{capabilities/history,provider}
```

### 3. 实现必需的能力

最少需要创建以下文件：

| 文件 | 内容 |
|------|------|
| `newcli_agent_definition.dart` | `AgentDefinition` 实现 |
| `capabilities/provider.dart` | `ProviderCapability` 实现 |
| `capabilities/session.dart` | `CliSessionCapability` 实现 |
| `capabilities/team_behavior.dart` | `TeamBehaviorCapability` 实现 |
| `capabilities/chat_interaction.dart` | `ChatInteractionCapability` 实现 |
| `capabilities/terminal_behavior.dart` | `TerminalBehaviorCapability` 实现 |
| `capabilities/plugin.dart` | `PluginCapability` 实现 |
| `capabilities/executable.dart` | `CliExecutableCapability` 实现 |

### 4. 实现可选的能力

根据 CLI 特性决定是否实现：`capabilities/skill.dart`、`capabilities/mcp.dart`、`capabilities/hook.dart`、`capabilities/prompt.dart`、`capabilities/headless.dart`、`capabilities/history/`（`AiHistoryCapability` + tool call resolvers）、等等。若 CLI 需要 PTY 观测（OSC 标题、输入过滤等），在已有能力类上实现 `TerminalObservationContributor`（通常是 `terminal_behavior.dart`），不要在 `TerminalLaunchController` 或 session 里按 `CliTool` 分支。

### 5. 创建 Provider 层（如需要）

如果 CLI 有 OAuth 凭证或模型目录：

```
provider/
  newcli_provider_credentials_service.dart
  newcli_provider_form_section.dart
  newcli_model_catalog.dart
provider_presets.dart
provider_persistence.dart
```

### 6. 创建 BootstrapEntry（如需要注入服务）

```dart
// newcli_bootstrap_entry.dart
final class NewcliBootstrapEntry implements CliBootstrapEntry {
  const NewcliBootstrapEntry({required this.credentialsService});
  final NewcliProviderCredentialsService credentialsService;
}
```

### 7. 注册

在 agent package 的 generated descriptor 注册列表中加入新 definition：

```dart
// teampilot-agents-bundle/lib/register_all.g.dart（生成产物）
a0.NewcliAgentDefinition(context),
```

### 8. 在 app_shell.dart 中注入服务（如需要）

```dart
AgentCatalog.instance.configure(
  storage: homeStorage,
  bootstrap: CliBootstrap({
    // ... existing entries
    'newcli': NewcliBootstrapEntry(
      credentialsService: newcliCredentialsService,
    ),
  }, storage: homeStorage),
);
```

### 验证

```bash
cd client
flutter analyze --no-fatal-infos --no-fatal-warnings
dart run tool/run_tests.dart
```

## 反模式（禁止）

### 禁止按能力类型分组

```dart
// ❌ 旧模式 — 能力类型作为顶级目录
registry/installer/claude_installer.dart
registry/installer/cursor_installer.dart
registry/installer/codex_installer.dart

// ✅ 新模式 — 每个 CLI 一个目录
claude/capabilities/installer.dart
cursor/capabilities/installer.dart
codex/capabilities/installer.dart
```

### 禁止外部 if (cli == ...) 判断

```dart
// ❌ 禁止 — 调用方判断 CLI 身份
if (cli == CliTool.cursor) return false;

// ✅ 正确 — 通过能力解析
final cap = registry.capability<TeamBehaviorCapability>(cli);
return cap?.defaultForceWaitBeforeStop ?? false;
```

### 禁止 CLI 特定类出现在非 CLI 目录中

```dart
// ❌ 禁止 — CLI 特定服务散落在通用目录
services/team/claude_team_roster_service.dart
services/chat/session/remote_flashskyai_command_builder.dart
widgets/app_provider/claude_credential_binding_field.dart

// ✅ 正确 — 所有 CLI 代码在 services/cli/{cli_name}/ 下
services/cli/claude/team_roster_service.dart
services/cli/claude/provider/claude_credential_binding_field.dart
services/cli/flashskyai/remote_flashskyai_command_builder.dart
```

### 禁止所有 CLI 代码塞在一个文件

```dart
// ✅ 新模式 — 交互式与 headless 均由每个 CLI 的语义能力注册 Provider
claude/capabilities/workspace_base_info.dart
cursor/capabilities/workspace_base_info.dart
claude/capabilities/headless.dart
codex/capabilities/headless.dart
```

### 禁止 CliBootstrap 命名参数

```dart
// ❌ 旧模式 — 新增 CLI 需要修改 CliBootstrap 类
class CliBootstrap {
  final ClaudeProviderCredentialsService? claudeCredentialsService;
  final CursorProviderCredentialsService? cursorCredentialsService;
  // 新增 CLI → 需要加字段
}

// ✅ 新模式 — Map 驱动，新增 CLI 不改 CliBootstrap
class CliBootstrap {
  final Map<CliTool, CliBootstrapEntry> _entries;
}
```

### 禁止 UI 层硬编码 CLI 列表

```dart
// ❌ 旧模式 — 5 个重复的 widget 块
CliExecutablePathSettingsRow(cli: CliTool.claude, title: ...)
CliExecutablePathSettingsRow(cli: CliTool.codex, title: ...)
CliExecutablePathSettingsRow(cli: CliTool.cursor, title: ...)
...

// ✅ 新模式 — 循环 registry.launchable
for (final def in AgentCatalog.instance.launchable)
  _buildCliRow(def.id, ...)
```

## 能力接口清单

| 能力接口 | 文件 | 类型 | 必需 |
|---------|------|------|------|
| `ProviderCapability` | `teampilot-agent-api/provider_capability.dart` | Hub 契约 | ✅ |
| `SkillCapability` | `teampilot-agent-api/skill_capability.dart` | Hub 契约 | - |
| `PluginCapability` | `teampilot-agent-api/plugin_capability.dart` | Hub 契约 | ✅ |
| `WorkspaceBaseInfoCapability` | `teampilot-agent-api/workspace_base_info_capability.dart` | 启动 argv + Prompt 来源 | ✅ |
| `McpCapability` | `teampilot-agent-api/mcp_capability.dart` | Hub 契约 | - |
| `HookImportCapability` | `teampilot-agent-api/hook_import_capability.dart` | Hook 导入方言 + 事件映射 | - |
| `ManagedProviderCliBindingCapability` | `teampilot-agent-api/managed_provider_cli_binding_capability.dart` | managed provider 官方行模板 | - |
| `ProviderLlmConfigCapability` | `teampilot-agent-api/provider_llm_config_capability.dart` | LLM 配置投影与模型更新 | - |
| `McpCredentialFallbackCapability` | `teampilot-agent-api/mcp_capability.dart` | MCP OAuth 凭据回退目录 | - |
| `NativeConfigSidecarCapability` | `teampilot-agent-api/native_config_sidecar_capability.dart` | 原生配置 sidecar 标记 | - |
| `HookCapability` | `teampilot-agent-api/hook_capability.dart` | Hub 契约 | - |
| `PromptCapability` | `teampilot-agent-api/prompt_capability.dart` | Hub 契约 | - |
| `CliLaunchSecurityCapability` | `teampilot-agent-api/cli_launch_security_capability.dart` | 启动安全 | ✅ |
| `CliSessionCapability` | `teampilot-agent-api/cli_session_capability.dart` | 基础设施 | ✅ |
| `TeamBehaviorCapability` | `teampilot-agent-api/team_behavior_capability.dart` | 基础设施 | ✅ |
| `ChatInteractionCapability` | `teampilot-agent-api/chat_interaction_capability.dart` | 基础设施 | ✅ |
| `TerminalBehaviorCapability` | `teampilot-agent-api/terminal_behavior_capability.dart` | 基础设施 | ✅ |
| `TerminalObservationContributor` | `teampilot-agent-api/terminal_observation_contributor.dart` | 基础设施 | - |
| `CliExecutableCapability` | `teampilot-agent-api/cli_executable_capability.dart` | 基础设施 | ✅ |
| `HeadlessCapability` | `teampilot-agent-api/headless_capability.dart` | 基础设施 | - |
| `AiHistoryCapability` | `teampilot-agent-api/ai_history_capability.dart` | 基础设施 | - |
| `RewindExcludeCapability` | `teampilot-agent-api/capabilities/rewind_exclude_capability.dart` | 基础设施 | - |
| `MemberConfigInspectionCapability` | `teampilot-agent-api/member_config_inspection_capability.dart` | 基础设施 | ✅ |
| `AcpCapability` | `teampilot-agent-api/acp_capability.dart` | 基础设施 | - |
| `AgentManifest` | `teampilot-agent-kernel/agent_manifest.dart` | 协议/传输声明 | ✅ |
| `AcpSettingsCapability` | `teampilot-agent-api/acp_settings_capability.dart` | 基础设施 | - |

> 注：46 → 14 收敛（2026-08-14）。`ConfigProfileCapability` 已解散：其"provider 解析 +
> home 材料化"编排归入 `ProviderCapability.materializeSessionHome`，managed hooks 归
> `ManagedHookProvisioner`（`services/hook/`），prompt 归 `PromptHubService`（`services/resource/`）。

## 启动参数能力流

启动参数不是由调用方拼接，也不是由某个会话能力兼任。启动边界先把语义输入收集成
`CliLaunchContext`，再从已解析的 `AgentDefinition` 的 `capabilities` 中发现所有
`CliLaunchArgProvider`，最后由唯一的 `CliLaunchArgAssembler` 生成扁平的 `List<String>`：

```text
TeamProfile + TeamMemberConfig + session/runtime inputs
                         │
                         ▼
                 CliLaunchContext
                         │
                         ▼
              AgentDefinition.capabilities
                         │
              CliLaunchArgProvider.buildLaunchArgs
                         │
                         ▼
              CliLaunchArgAssembler.assemble
           校验 → 分阶段排序 → 展平为 CLI argv
```

### 上下文、Provider 与 Contribution

`CliLaunchContext` 是 CLI 无关的启动语义输入。它包含团队和成员、会话选择（resume 或
fixed id）、主工作目录、`additionalDirectories`、模型/设置/提示文件、WSL 路径开关、
原生团队开关，以及归一化的 `LaunchSecurityPolicy`。UI、PTY、SSH、预览和外部终端都应
通过同一上下文进入装配流程；它们不应自行解释 CLI flag。

实现某个语义区域的能力可以同时实现 `CliLaunchArgProvider`：

```dart
abstract interface class CliLaunchArgProvider implements AgentCapability {
  Iterable<CliLaunchArgContribution> buildLaunchArgs(
    CliLaunchContext context,
  );
}
```

Provider 返回不可变语义片段 `CliLaunchArgContribution`，而不是修改共享 argv。每个片段
包含：

- `key`：语义贡献的稳定标识，不是单个 option token；
- `phase`：装配阶段；
- `args`：已经分词的原始 argv token，不做 shell quoting；
- `exclusiveGroup`：互斥选择（例如 resume 与 fixed session、权限模式）。

Provider 可以在语义未启用时返回空结果。是否存在某个 Provider 由实际的 CLI definition
注册决定，不能因为其他 CLI 支持同一语义就假定它也存在。当前内置可启动 CLI 的
注册形状如下（Antigravity 为 ACP-only，只有会话/工作区/模型/权限等 ACP 侧语义，不注册终端身份 Provider）：

| CLI | 已注册的启动 Provider 语义 |
|-----|----------------------------|
| Claude | 原生团队身份、会话、工作区（`WorkspaceBaseInfoCapability`）、模型/设置、权限、提示、用户额外参数 |
| FlashskyAI | 原生团队身份、会话、工作区（`WorkspaceBaseInfoCapability`）、模型、权限、提示、用户额外参数 |
| Codex | 会话、工作区（`WorkspaceBaseInfoCapability`）、模型、权限、用户额外参数；不注册原生团队身份 Provider |
| Cursor | 团队行为、会话、工作区（`WorkspaceBaseInfoCapability`）、模型、权限、用户额外参数 |
| OpenCode | 会话、用户额外参数；始终带 `--standalone`；TUI 的模型/agent 写入 `opencode.json` 的 `model` / `default_agent`（v2 TUI 无 `--model`/`--agent`）；`opencode run` 仍带这些 flag；官方二进制在 `~/.opencode/bin`；`WorkspaceBaseInfoCapability` argv 为空，外部目录走 `permissions` 的 `external_directory` 规则 |
| Antigravity（ACP-only） | ACP spawn（`agy_acp_server`）、会话/隔离 HOME、工作区（`WorkspaceBaseInfoCapability`）、模型、权限、提示词（`rules/teampilot.md`）、用户额外参数；无 PTY / 原生团队 Provider |
| Grok（ACP-only） | ACP spawn（`grok agent stdio`）、会话/隔离 `GROK_HOME`、工作区、模型、权限、提示词（`rules/teampilot.md`）、用户额外参数；无 PTY / 原生团队 Provider |

新增 CLI 时，先在该 CLI 的 `capabilities/` 中实现它实际支持的 Provider，再把实例按
稳定语义顺序放入 `{cli_name}_agent_definition.dart` 的 `capabilities` 列表。不要在测试或调用方为
了凑齐一组“通用 Provider”而注册该 CLI 不支持的能力。启动契约测试会遍历
`AgentCatalog` 中的全部可启动 definition，检查 Provider 已注册、注册顺序稳定，并
在相同上下文下检查贡献 key 稳定且不重复。

Assembler 的公共调用入口是：

```dart
final args = const CliLaunchArgAssembler().assemble(tool, context);
```

其签名为 `List<String> assemble(AgentDefinition tool, CliLaunchContext context)`；它接收
definition 而不是裸的 CLI 枚举，因而只会装配该 definition 实际注册的能力。

### 阶段、顺序与冲突校验

`LaunchArgPhase` 的顺序就是最终 argv 的跨 Provider 主顺序：

```text
command → session → workspace → identity → model → behavior → security
        → prompt → user
```

Assembler 按以下顺序工作：

1. 按 definition 中的能力注册顺序收集每个 `CliLaunchArgProvider` 的贡献；
2. 拒绝重复的 `key`；同一语义不能由两个 Provider 隐式覆盖；
3. 拒绝同一 `exclusiveGroup` 中出现多个贡献，并在异常中保留冲突 key；
4. Provider 对不支持的请求抛出带 CLI、贡献 key 和原因的
   `CliLaunchCapabilityException`；禁止静默降级或丢弃请求；
5. 先按 `LaunchArgPhase`，再按 Provider 注册顺序，最后按同一 Provider 内的贡献顺序
   稳定排序；
6. 按原始 token 展平为最终 `List<String>`。

`CliSessionCapability` 只负责会话生命周期和配置目录；它不是 argv 的备用来源。启动
调用链不能因为没有找到 Provider 就回退到另一套按 CLI 分支的参数逻辑。

### 启动安全能力与固定产品策略

`CliLaunchSecurityCapability` 是启动边界声明的 CLI 安全策略能力，提供
`supportedPolicies` 与 `supportsUserConfiguration`。当前内置可启动 CLI（Claude、
FlashskyAI、Codex、Cursor、OpenCode、Gemini、CodeBuddy、Antigravity）都注册不可配置的
`FullAccessOnlyCliLaunchSecurityCapability`：其 `supportedPolicies` 唯一值是
`{LaunchSecurityPolicy.fullAccess}`，且 `supportsUserConfiguration` 为 `false`。

因此，当前产品策略是固定的 full access，而不是用户可选择或持久化的策略。启动安全策略
不写入团队配置、成员配置、session preferences、automation 或其他用户配置存储；调用方和
headless/runtime 边界只使用内存中的 `LaunchSecurityPolicy.fullAccess`。`LaunchSecurityPolicy`
的其他语义变体（包括 `cliDefault`）仅为未来 CLI capability expansion 保留；当前产品不支持
这些变体，也不持久化它们。不要为当前产品恢复权限选择器、覆盖字段或策略持久化。

`CliLaunchArgAssembler` 在收集 Provider 贡献前，要求 definition 恰好注册一个
`CliLaunchSecurityCapability`，并拒绝不在 `supportedPolicies` 中的策略，抛出结构化的
`CliLaunchCapabilityException`。Provider 或 Constraint 也必须对无法表达的请求返回能力错误，
不能静默降级为 CLI 默认权限。未来若某个 CLI 获得额外安全能力，应先扩展该 CLI 的能力注册和
契约测试，再单独评估产品 UI/持久化；未来的 CLI capability expansion 不改变当前 fixed
product policy 的事实。

当前唯一策略 `fullAccess` 的 CLI 参数/配置映射是：

| CLI | `fullAccess` 映射 |
|-----|------------------|
| Claude | `--dangerously-skip-permissions` |
| FlashskyAI | `--dangerously-skip-permissions` |
| Codex | `--dangerously-bypass-approvals-and-sandbox` 与 `--dangerously-bypass-hook-trust` |
| Cursor | `--force` |
| OpenCode | 不由启动 argv 表达；由 `OpencodePermissionLaunch` 校验，并由 Provider 物化 v2 `permissions` 数组（`edit` / `shell` / `external_directory`） |

### 工作区目录的 CLI 差异

`workingDirectory` 和 `additionalDirectories` 是同一份归一化语义输入，但输出由 CLI
自己的 Provider 决定：

- Claude：主目录是进程 cwd（Claude Code 没有 `--dir`），每个额外目录使用一对
  `--add-dir <path>`；
- FlashskyAI：主目录使用 `--dir`，额外目录同样逐个重复 `--add-dir <path>`；
- Codex：主目录使用 `--cd`，并且对每个非空、已归一化的额外目录重复一对
  `--add-dir <path>`。多个目录不能合并成一个参数，也不能只保留第一个；
- Cursor：主目录使用 `--workspace`，额外目录逐个使用 `--add-dir <path>`；
- OpenCode：进程工作目录和外部目录是配置/运行时问题。额外目录写入 OpenCode 配置的
  `permissions` 中的 `external_directory` 规则（由配置能力物化），保持配置-only，不生成
  `--add-dir` argv。`WorkspaceBaseInfoCapability` 仍必选，但 argv 贡献为空；
  同机 extras / SSH MCP 章节仍由该能力作为 `PromptContributionProvider` 写入 prompt。

同机 extras 与远程 SSH MCP 的 prompt 章节由 `WorkspaceBaseInfoCapability` 独立贡献，
不嵌入成员 role。`additionalDirectories` 与 `workspaceBaseInfo` 进入 prompt context 后
由该能力 `provide()`，而不是 OpenCode 专属拼装。

因此，新增或修复工作区支持时应修改对应 CLI 的 `WorkspaceBaseInfoCapability` 或配置能力；不要
给 `CliLaunchContext` 增加 CLI 专属字段，也不要在通用启动边界按 CLI 身份拼接参数。

## Hook 管线（用户可配置 hooks）

用户 hook（运行时机事件 → 命令/脚本）从全局库（`/hooks`，`<root>/hooks/{id}/hook.json`）按
scope 启用（`ConfigBundle.hookIds`，team > expert > workspace 合并），随 session 启动进入
**统一资源管线**：各来源先实现 `HookContributionProvider`，再由 `HookAssembler` 生成带
诊断的中立 `HookEntry` 列表，最后由实际 CLI 的 `HookCapability` 渲染，并由
`ManagedHookProvisioner` 写入脚本和配置片段。staged launch 的编排入口是
`CliResourceProvisioner`，不会为其他 CLI 重复解析或写配置。来源包括用户库、插件
`hooks/hooks.json`、扩展 settings-hook，以及内部托管 agent-status、bus-idle、team-lead
delegate；`HookSeatContextCompleter` 只负责兼容地构造/调用 Hook Provider 与 Assembler。

非 staged 的旧 session-home 调用仍可通过 `HookSeatContextCompleter` 直接接入同一个
`HookAssembler`，这是兼容边界，不是第二套来源模型。任何新来源都应加到 typed Provider，
而不是在 CLI `ProviderCapability` 中重新读取 hook 库或直接拼装 `HookEntry`。
Command 类 hook 经 `GlueScriptBuilder` 包成 `teampilot-hook-<id>-<event>.sh`（stdin 透传、
空 stdout → 决策 JSON 注入、非空 stdout 透传、exit code 透传、`timeout <t>s bash -c`、双方言）。

每 CLI writer 与配置落点、事件支持矩阵、决策 JSON 契约、已知限制的**唯一事实来源**：
[docs/cli-formats/hooks.md](cli-formats/hooks.md)（13 事件 × 5 CLI 矩阵，`HookEventCapability.matrix`
为代码侧唯一事实源，writer 与 UI 能力矩阵共用）。修改任何 hook 行为前先读该页；行为差异需回填。

## 消息与工具调用解析接入点

transcript 历史与工具气泡的解析链路按**三层职责**组织，详见
[docs/tool-call-parsing-convention.md](tool-call-parsing-convention.md)：

| 层 | 位置 | 职责 |
|----|------|------|
| **纯接口 + 数据** | `client/packages/ai_message_core` | `AiToolCallPart` / `AiEditHunk` / `AiEditHunkCodec` 等接口与数据类型，零实现、零 tool name 硬编码 |
| **可配置泛型实现** | `client/lib/services/ai_history/` | `Configurable*` resolver / edit codec / 类别表，配置经构造函数注入 |
| **每 CLI 具体配置** | `client/lib/services/cli/<cli>/capabilities/` | 各 CLI 的 resolver 配置与 history 实现（共享基线在 `teampilot-agent-api/`） |

解析行为经两个能力接口暴露（禁止外部 `if (cli == …)` 特判）：

1. **`AiHistoryCapability`**（`teampilot-agent-api/ai_history_capability.dart:118-166`，服务能力）
   — transcript 定位与解析面：`locate`（:119）、`adapter`（:120）、`lineAppend`
   （:124，逐事件增量钩子，null = 只能全量）、`tailFallbackPrefix`（:129，必须与全量
   adapter 的 fallback id 前缀一致）、`subagentToolNames`（:132）、`subagentSideResolver`
   （:133）、`toolResultEnricher`（:134）、`liveCacheToken`（:141，可选 live 缓存指纹）、
   `incrementalRefresher`（:145，非 JSONL 存储的行级增量刷新）、`sessionEnv`（:152，
   历史上下文环境变量，来自原 HistoryContextEnvCapability）、`binding` / `detectNativeId`
   （:155/:160，会话恢复，来自原 SessionResumeCapability）。
   每 CLI 一个实现，位于 `<cli>/capabilities/history/ai_history_capability.dart`。
2. **tool call resolvers** — 2026-08-14 起四个解析器 getter（`editResolver` /
   `fileResolver` / `shellResolver` / `categoryResolver`，分别对应 Edit/File/Shell/Category
   四类解析器）收编进 `AiHistoryCapability`（`ai_history_capability.dart:162-165`），
   不再单独成能力。共享基线 `SharedToolCallResolvers`
   （`teampilot-agent-api/shared_tool_call_resolvers.dart`）覆盖绝大多数键，单 CLI 专属键
   在各 CLI 的 `<cli>/capabilities/tool_call_resolvers.dart` 以追加语义覆盖。

### 截断回填机制（ToolResultEnricher）

工具结果解析以 adapter 的 parse 为**第一通道**，`ToolResultEnricher` 只补缺失结果：

- 接口：`teampilot-agent-api/history/tool_result_enricher.dart:5-28` —
  `matchesTruncationMarker(result)`（:10，命中截断占位符才值得回填，loader 据此跳过
  `enrich`）、`requiresFilesystem`（:18，是否必须留在主 isolate）、
  `enrich(...)`（:22-27）。
- 装配点：各 CLI 的 `AiHistoryCapability` 构造**默认值**注入 enricher，无需
  `switch (cli)`：claude / flashskyai → `ClaudeCompatibleToolResultEnricher`
  （`claude/capabilities/history/ai_history_capability.dart:15`、
  `flashskyai/capabilities/history/ai_history_capability.dart:15`；flashskyai 复用
  claude 目录下的同一类，`compatible_tool_result_enricher.dart:12`）、opencode →
  `OpencodeToolOutputBackfillEnricher`（`opencode/capabilities/history/ai_history_capability.dart:15`）、
  codex → `NoOpToolResultEnricher`（`codex/capabilities/history/ai_history_capability.dart:13`）。
- 范例：`opencode/capabilities/history/tool_output_backfill_enricher.dart:37` —
  按截断标记定位缺失结果并从 `tool-output/` 全量文件回填；可行性结论见
  [docs/cli-formats/truncation-backfill-audit.md](cli-formats/truncation-backfill-audit.md)
  （codex 不可行 / opencode 有条件可行）。

### 接入指引与格式事实来源

- 新增 CLI 的解析链路接入：按 **6 步清单**执行
  [docs/cli-formats/adding-a-cli.md](cli-formats/adding-a-cli.md)（Step 0 枚举/tool 定义
  → Step 1 history capability → Step 2 tool call resolvers → Step 3 注册 → Step 4 测试
  → Step 5 文档），其中 history capability 与 resolvers 的接口签名、实现模式、验证命令
  均在该文件内给出。
- 工具调用格式的**唯一事实来源**是 [docs/cli-formats/](cli-formats/)（总览矩阵
  `README.md` + 每 CLI 格式页 + `message-layer-audit.md` + `tool-layer-coverage.md`）：
  评审或修改任何解析代码前先读对应 CLI 页与覆盖矩阵，行为差异需回填文档。

## 共享模型与能力归属

- **Provider 凭证模型**：`CredentialProbe` / `CredentialStatus` 在 `models/credential_probe.dart`；
  `CredentialLinkResult`（claude/cursor 共用）在 `models/credential_link_result.dart`。
- **flashskyai 镜像**：`services/cli/flashskyai/provider/flashskyai_provider_mirror.dart`（把其它 CLI
  的 catalog 行镜像成 flashskyai 记录），`ProviderImportService` 只做编排。
- **AiHistory 增量前缀**：`AiHistoryCapability.tailFallbackPrefix` 由各 CLI 声明（必须与全量
  adapter 的 fallback id 前缀一致），loader 不再 `switch (cli)`。
- **官方 catalog id**：`ProviderCapability.defaultOfficialProviderId` 由各 CLI 声明；
  `AgentCatalog.defaultOfficialProviderId(cli)` 供服务层取用。模型层不持有 cli 键控数据：
  `SimpleLaunchIdentity.resolve(..., officialProviderId:)` 由服务注入解析函数，
  `AppSession.simpleIdentity` 对旧数据的兜底在连接接缝处通过
  `SimpleLaunchIdentity.withOfficialDefaultProvider` 注入完成。
- **Agent 状态归一化**：`ChatInteractionCapability.normalize(body)` 承载（原
  `AgentStatusNormalizerCapability`），claude/codex/flashskyai 共用 registry 下的
  `ClaudeFamilyAgentStatusNormalizer`，cursor 与 opencode 各在自己的目录实现；共享
  `AgentStatusNormalizer` 门面只做能力查找。

## 能力清单中的 l10n 映射

Agent 文案 key 由 package-owned capability 声明，App 不维护按 agent 名称的
`switch`，也不直接访问 `l10n.claude` / `l10n.codex` 等 namespace：

- `CliExecutableCapability.labelKey` 是完整 key（如 `claude.displayName`）。
- 通用凭据动作标签由 feature 按 `ProviderCredentialActionKind` 映射到 `provider` namespace；
  `ProviderCredentialActionSpec.labelArgs` 只提供登录名、路径或文件名等参数。agent 不使用
  `labelKey` 重复声明通用整句，只有专属文案才设置完整 key `labelKeyOverride`。
- agent 自有文案通过 `agentText(AgentId, relativeKey)` 解析；namespace 来自 package manifest
  的 `engineId`，因此 Qoder CN flavor 自动复用 `qoder` namespace。通用登录终端文案直接使用
  `credentialLogin` namespace，不复制进 agent 文件。
- ACP adapter 启动失败与登录引导使用 `acp` namespace 的参数化通用文案；agent 显示名、
  `AcpSettingsCapability.adapterExecutableName` 与 `AcpCopyStyleCapability.loginMethodName`
  提供参数，不在 agent 翻译文件中复制整句。
- `MemberAgentPresetCopyCapability` 拥有成员预设 subtitle 与 agent type hint；
  `McpImportSourceCapability` 拥有机器级 MCP 导入文件；`RootSandboxEnvCopyCapability`
  拥有 Claude root sandbox 说明，App 不硬编码对应名称、路径或命令。
- Managed provider preset 在模板数据上声明 `labelKey` / `hintKey`，App 不按 preset id
  猜测翻译 key。
- 凭据结果文案由 `ProviderCredentialSuccessStyle` / `ProviderCredentialFailureStyle` 选择
  `provider` namespace 的通用句式，feature 注入本地化 agent 名称；agent 不声明整句 key。
- 通用权限与凭据缺失提示放在 `agent` / `provider` namespace，不归入某个 agent。
- 通用 feature 文案必须保持 agent-neutral；agent 名称、路径、命令和行为说明应下沉到
  对应 package，或由 capability 提供参数，不能留在 `client/lib/i18n/` 的通用 key 中。

翻译源按归属拆分：通用 feature 文案保留在 `client/lib/i18n/`，agent 自有文案放在
`client/packages/teampilot-agents/<agent>/assets/i18n/`。不存在 `templates.json` 或共享 agent
模板合并机制。`tool/generate_l10n.dart` 将两类源确定性收集到 `.dart_tool/slang/input/`，校验
每个 namespace 的 en/zh key 与占位符一致后调用 Slang 生成唯一的 `AppLocalizations`；测试入口
与 CI 都会执行该脚本，避免生成物过期。

`client/test/agent_modularity_test.dart` 会扫描 `client/lib`，阻止直接 agent namespace
访问和 App 内硬编码完整 agent translation key。
