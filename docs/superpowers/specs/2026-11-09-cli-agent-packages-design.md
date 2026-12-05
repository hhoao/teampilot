# CLI 代码拆分为独立 agent 包（注册式隔离 + 编译期自动注册）

- 日期：2026-11-09
- 依据：`docs/cli-architecture.md`、`AGENTS.md`、`docs/ARCHITECTURE.md`、`docs/DEVELOPMENT.md`
- 状态：设计已确认，待实现计划（writing-plans）

## 1. 目标与非目标

### 目标

把 `client/lib/services/cli/` 下 9 个 CLI 的实现拆成独立的 Dart 包，使 agent 成为**自注册、自描述的隔离单元**：宿主（app / `teampilot-common` / `teampilot-agent-api`）在编译期不知道"有哪些 agent"，也不对具体 agent 分支；所有 agent 专属信息（元数据、能力、UI）由 agent 包在注册时提供。

采用**编译期自动发现**：app 源码不 import 任何具体 agent 包、不写注册代码；由 `build_runner` 生成器从注解产出注册表。

### 非目标

- 不做运行时插件加载（Flutter AOT 不能动态加载 Dart 包）。
- 不做 Java SPI 式的运行时 classpath 扫描 + 反射；Dart/Flutter 无 `dart:mirrors`。
- 不改变任何 CLI 的运行时行为、能力语义、磁盘格式或 UI 外观。
- 不新增 CLI，不改动 9 个 CLI 的能力注册形状。
- 不引入新的 l10n 机制；`app_en.arb` / `app_zh.arb` 仍是翻译的唯一位置。

## 2. 背景与现状证据

| 事实 | 证据 |
|------|------|
| `services/cli/` 共 409 个 dart 文件：9 个 CLI 目录 + `registry/`（能力接口与共享基础设施约 100 文件）+ 根级 helper + `member_config/` / `session_lifecycle/` / `tasks/` | `find client/lib/services/cli -name '*.dart' \| wc -l` |
| 现有"类 SPI"机制是手写注册：`CliToolRegistry` + `CliToolDefinition` / `CliCapability` + `built_in_cli_tools.dart` 里 9 次 `registry.register(...)` + `CliBootstrap` Map 注入 | `registry/cli_tool_registry.dart:13`、`registry/built_in_cli_tools.dart:55`、`registry/cli_bootstrap.dart` |
| 项目已有开放注册范式：`CatalogKindRegistry` 用 `Map<String, CatalogKindModule>`，module 自己 `advertise()` / `handle()`，宿主只遍历，无 `switch (kind)` | `services/catalog/catalog_kind_registry.dart:28` |
| `CliTool` 是封闭枚举（9 值），409 个文件引用、其中 271 个在 cli 目录外；依赖 `values` 循环、穷尽 switch、静态 keyed map、`decode` 兜底 | `models/team_config.dart:19`、`l10n/l10n_extensions.dart:38-49`、`models/hook_event.dart:58`、`repositories/app_provider_repository.dart:130` |
| CLI 代码通过相对 import 深度依赖 app 内部：63 个 app 内部文件（claude 单个 CLI）、33 个 Flutter UI 文件、19 个 l10n 文件；CLI 之间存在交叉引用 | `client/lib/services/cli/` import 扫描 |
| claude 试点规模：50 个 dart 文件、63 个 app 内部依赖（9 `models/`、46 `services/`、3 `repositories/`、3 `utils/`、2 `l10n/`）、3 个 Flutter 文件、8 个其它 CLI 文件反向 import 它 | 同上 |
| `build.yaml` 的 `auto_apply` / `required_inputs` / `runs_before` / `global_options` 可用；`BuildStep.findAssets` 仅限当前包；`Resolver.libraries` 从 primary input 递归爬 import/export（含依赖包） | `~/.pub-cache/hosted/pub.dev/build_config-1.4.0/lib/src/builder_definition.dart:16,61-69`、`build-4.0.11/lib/src/build_step.dart:77`、`build-4.0.11/lib/src/resolver.dart:23-32`、`build_resolvers-3.0.3/lib/src/resolver.dart:51-88` |
| CI 在 `client` 根跑 `flutter pub get` / `flutter analyze` / `dart run tool/run_tests.dart`；`run_tests.dart` 包装 `flutter test` 并用 `.dart_tool/run_tests.lock` 串行化 | `.github/workflows/client-verify.yml:120-145`、`client/tool/run_tests.dart:1-30` |
| 9 个 `appProviderTool*` 在 `app_en.arb` / `app_zh.arb` 中中英文完全相同（品牌名） | `lib/l10n/app_en.arb:3057-3065`、`app_zh.arb:2658-2666` |

## 3. 关键决策

| 编号 | 决策 | 被否决方案与理由 |
|------|------|------------------|
| D1 | **编译期解耦**：app 的 pubspec 仍以 path 依赖各 agent 包（Dart 必须把代码编译进二进制），但 app 源码不 import 具体 agent、不写注册代码 | 运行时插件加载：Flutter AOT 不可行 |
| D2 | **全端口倒置**：`teampilot-common` 纯 Dart 零 Flutter；`teampilot-agent-api` 定义全部契约/端口；app 实现宿主侧端口并注入 | 全量下沉（把 ~100 个 app 文件搬进 common）：common 会变成"半个 app"，仍带 Flutter/l10n |
| D3 | **零残留隔离**：宿主里不出现任何具体 agent 字面量、`switch`、`==`、`values` 循环；agent 专属信息全部由 agent 包注册时提供；完整性由契约测试保证 | 保留封闭枚举并下沉到 common：等于让宿主在编译期列全 agent，破坏"注册式隔离"语义 |
| D4 | 身份从封闭枚举 `CliTool` 变为不透明 `AgentId`；终态删除 `CliTool.values` 相关 assert、穷尽 switch、静态 keyed map 与 `decode` 兜底 | 双层 ID（内置枚举 + 第三方开放 ID）：两套 ID 并存、复杂度最高 |
| D5 | **垂直切片**：Spec 1 用 claude 跑通全链路，其余 8 个 CLI 过渡期留在 `services/cli/`，经一次性兼容 adapter 进同一个 `AgentRegistry` | 自底向上（先 271 文件身份迁移）：风险最大的改造前置且看不到成果；先骨架后填充：中间态仍是单体 |
| D6 | **注解 + `build_runner`（2-α）**：清单式 import + `resolver.libraries` 扫描注解 | `tool/` 扫描脚本（方案 1）：可行但用户选择注解式开发体验；`build.yaml` 列包名的 micro-package（2-γ）：9 处 build.yaml + dev_deps，最重；pubspec 驱动发现（2-β）：依赖包资产可见性脆弱，留作后续增强 |
| D7 | `teampilot-agents/` 是**纯容器目录**，里面每一项都是完整同级包；聚合注册包与生成器包拆成两个包 | 容器自身作为 bundle package：容器同时带 pubspec/lib/build.yaml 又嵌子包，结构混乱；bundle 与 builder 合一：运行时包会带 `build`/`source_gen`/`analyzer` 普通依赖 |
| D8 | 接受一处残留：agent UI 工厂里需翻译的文案仍落 `app_en.arb` / `app_zh.arb`（键命名空间 `agentClaudeXxx`），新增 agent 要补两个 arb 文件 | 放宽 l10n 硬规则让包内自带文案：违反 AGENTS.md 且需单独立规 |

2-α 的取舍说明：build_runner 无法枚举目录（`findAssets` 限当前包），但 `Resolver.libraries` 能从 primary input 的 import/export 图递归看到依赖包里的注解类。因此"自动发现"落在**源码 import 图**而非文件系统；新增 agent 仍需改一处清单（manifest 的一行 import）+ 一处 pubspec path dep。这是 Dart 依赖模型下不可消除的成本。

## 4. 目标态架构

### 4.1 包布局

```
client/packages/
  teampilot-common/                     # name: teampilot_common（纯 Dart、零 Flutter）
  teampilot-agent-api/                  # name: teampilot_agent_api
  teampilot-agents/                     # 纯容器，无 pubspec.yaml / lib/ / build.yaml
    teampilot-agent-claude/             # name: teampilot_agent_claude
    teampilot-agent-codex/              # Spec 2+
    teampilot-agent-cursor/             # Spec 3+
    teampilot-agent-opencode/           # Spec 4+
    teampilot-agent-flashskyai/         # Spec 5+
    teampilot-agent-gemini/             # Spec 6+
    teampilot-agent-codebuddy/          # Spec 7+
    teampilot-agent-antigravity/        # Spec 8+
    teampilot-agent-qoder/              # Spec 9
    teampilot-agents-bundle/            # name: teampilot_agents_bundle（运行时注册，app 依赖）
    teampilot-agents-builder/           # name: teampilot_agents_builder（构建期生成器）
```

`teampilot-agents-bundle/`：

```
pubspec.yaml          # dependencies: teampilot_agent_api + 9 个 agent 包 path 依赖
build.yaml            # targets.$default.builders 启用 teampilot_agents_builder|agent_aggregator
lib/agent_manifest.dart       # 手写：@AgentManifest 标注 + 每个 agent barrel 一行 import
lib/register_all.g.dart       # 生成物，提交 git
```

### 4.2 依赖方向

```
teampilot (app)
  ├── teampilot_common            # 运行时
  ├── teampilot_agent_api         # 运行时
  ├── teampilot_agents_bundle     # 运行时
  └── teampilot_agents_builder    # dev_dependencies（构建期）
teampilot_agents_bundle → teampilot_agent_api + 全部 teampilot_agent_*
teampilot_agent_*       → teampilot_agent_api（+ 可选 teampilot_common）
teampilot_agent_api     → teampilot_common（+ 最小 flutter/widgets.dart）
```

**修正记录**：初版把 builder 挂在 bundle 的 `dev_dependencies` 下。pub 不会把 path 依赖的 dev_deps 暴露到根包 `package_config.json`，从 `client` 跑 `build_runner` 会加载不到 Builder。因此 builder 必须是 **`client/pubspec.yaml` 的 `dev_dependencies`**；bundle 的 `build.yaml` 只引用 builder key，不必依赖它。这仍是 dev 依赖，不进 app 运行时。

app 的依赖仍是 3 个运行时包 + 1 个构建期 dev 包，且 app 源码不 import 任何 `teampilot_agent_*`。

### 4.3 命名

目录名用连字符（沿用用户指定），`pubspec.yaml` 的 `name` 用下划线（Dart 包名不允许连字符）：`teampilot-agent-claude` → `teampilot_agent_claude`，`teampilot-agents-bundle` → `teampilot_agents_bundle`，`teampilot-agents-builder` → `teampilot_agents_builder`。

## 5. 契约层

### 5.1 `teampilot-common`（纯 Dart、零 Flutter）

- `AgentId`：不透明值类型，`const AgentId(String value)` + `==` / `hashCode` + JSON 编解码 + 格式校验（非空、小写、`[a-z0-9_-]`）。**没有 `values`，没有任何具体 agent 常量**——这是 D3 的类型基础。
- 纯数据类型下沉：`AppProviderConfig`、`CliPreset`、`CredentialActionResult`、`CredentialLinkResult`、`CredentialProbe`、`HookEntry`、`McpServerSpec`、`SessionUsage` 等 9 个 `models/`，以及 `agent_status/`、history 上下文、resource contribution 等纯数据类与引擎。Spec 1 用一行 `export 'package:teampilot_common/models/app_provider_config.dart';` 兼容旧相对 import 路径；Spec 10 统一改写并删除 facade。
- 不含 `models/team_config.dart`：`CliTool` 在 Spec 1 仍是过渡枚举，留 app。
- 跨 CLI 共享实现（flashskyai / qoder / codebuddy / cursor 复用的 claude history、mcp、hook writer）下沉到 common 的 `claude_family/` 一类共享目录，禁止 agent 包之间互相 import。

### 5.2 `teampilot-agent-api`

- `AgentRegistry`：`Map<AgentId, AgentDefinition>` 开放注册；`register` / `tryGet` / `capability<T>(id)` / `capabilitiesOf<T>` / `all` / `launchable` / `withCapability<T>` / `defaultId`。重复 id 立即 `StateError`。**不提供 `values`、不提供封闭集合**，替换 `built_in_cli_tools.dart:165-205` 里基于 `CliTool.values` 的全量 assert 校验。
- `@TeampilotAgent(id, displayName, icon)`：const 注解，标在 `AgentDefinition` 实现类上。
- `@AgentManifest(defaultId: 'claude')`：标在 `agent_manifest.dart` 的 `library;` 指令上，提供"默认 agent"，取代散落在 271 文件里的 `CliTool.claude` 兜底。spike 验证 resolver 能稳定读到 library 级注解。
- `AgentDefinition`：`AgentId get id` / `Iterable<AgentCapability> get capabilities` / `AgentMetadata get metadata` / `AgentUiFactory get ui`。注解类必须有 `AgentContext` 单参构造函数（builder 构建期校验）。
- `AgentContext` / `AgentPorts`：注入袋，承载宿主侧端口 + home storage + l10n，传给每个 definition 的构造函数。
- 能力接口：把现有 14+ 个 `*Capability` 接口从 `registry/capabilities/` 搬进 api。**Spec 1 沿用现有名字**（`CliCapability` 及 `*Capability` 后缀），不做全局重命名；Spec 10 统一成 `Agent*` 前缀。
- 共享引擎（launch arg assembler、resource assemblers、hook registry、shared tool-call resolvers、default capability 实现）一并搬进 api；依赖 app 运行时的共享实现（安装器、hook provisioner、prompt hub facade、provider 基础设施、workspace trust）留在 app，改由宿主侧端口注入。
- **api 最小依赖 `flutter/widgets.dart`**，只取 `Widget` / `BuildContext` 两个类型，不写 widget、不依赖 material。理由：`AgentUiFactory` 的返回值必须能被 app 直接放进 widget 树；用 `Object` 句柄 + 渲染器会把具体分支又搬回宿主。`common` 保持零 Flutter，agent 包可依赖 Flutter 实现 UI 工厂。

### 5.3 两类端口

D2（端口倒置）与 D3（零残留隔离）的交汇点：

| 类别 | 定义位置 | 实现者 | 消费者 |
|------|----------|--------|--------|
| 宿主侧端口 | api | app，`CliBootstrap` 注入 | agent 包 |
| agent 侧端口 | api | agent 包，注册进 registry | app |

宿主侧（按 claude 的 63 个 app 内部依赖归并，8 组）：

1. `AgentStorage` — home/config 路径、JSON 读写、provider/preset repository、持久化策略。
2. `AgentFileSystem` — `io/filesystem.dart` 的读写/存在性/目录遍历。
3. `AgentProcessRunner` — 一次性 CLI 执行、host/credential host runner。
4. `AgentModelCatalog` — provider 目录、凭证、表单基础设施、tool config generator、workspace trust。
5. `AgentAcpRuntime` — ACP 适配器定位、agent translator、后台 transcript。
6. `AgentHookRuntime` — glue script builder、托管 hook 供给、hook contribution providers。
7. `AgentLocalization` — 按 key 取文案（arb 为唯一来源）。
8. `AgentLogger` — `utils/logging/*`。

agent 侧：

- `AgentMetadata` — `displayName` / 图标 / hook 事件矩阵 / provider 持久化策略 / usage 归类 / transport。**取代 app 里所有 `Map<CliTool, …>` 静态表和 l10n 穷尽 switch**。
- `AgentUiFactory` — 登录弹窗、provider 表单段、credential binding 字段。33 个 Flutter UI 文件的归宿；`InteractiveCliLoginCapability` 里返回 `Widget` 的方法移到此接口。

逐文件把 63 个 app 内部依赖映射到 common（纯数据）/ api（引擎）/ 端口（服务）是实现阶段的工作项，由 `flutter analyze` 与契约测试兜底。

### 5.4 身份语义

- **不破坏隔离**：领域模型里存一个不透明 `AgentId` 作为数据（写进 JSON、显示归属）。session 总得记住自己属于哪个 agent，这是数据不是耦合。
- **破坏隔离、终态必须清零**：`CliTool.values` 当全集循环、l10n 穷尽 switch、`Map<CliTool, HookCliSupport>` 静态矩阵、`== CliTool.codex` 特判、`decode` 把未知 id 兜底成 `claude`。
- `displayName` 是品牌名（en/zh 相同），不走 l10n；UI 工厂里的可翻译文案按 D8 落在 arb。

## 6. 注册机制（2-α）

### 6.1 注解与 manifest

```dart
// teampilot-agent-claude/lib/teampilot_agent_claude.dart
export 'src/claude_agent_definition.dart';

// teampilot-agent-claude/lib/src/claude_agent_definition.dart
@TeampilotAgent(
  id: 'claude',
  displayName: 'Claude Code',
  icon: 'packages/teampilot_agent_claude/assets/claude.svg',
)
final class ClaudeAgentDefinition implements AgentDefinition {
  ClaudeAgentDefinition(this.context);

  final AgentContext context;

  @override
  AgentId get id => const AgentId('claude');

  @override
  Iterable<AgentCapability> get capabilities => buildClaudeCapabilities(context);

  @override
  AgentMetadata get metadata => const ClaudeAgentMetadata();

  @override
  AgentUiFactory get ui => const ClaudeAgentUiFactory();
}
```

`buildClaudeCapabilities(context)` 由包内实现，构造迁入后的各 capability 实例，运行时服务一律从
`context` 的宿主端口取。图标资源随 agent 包自带，在包 `pubspec.yaml` 的 `flutter.assets` 中声明，
按 `packages/teampilot_agent_claude/assets/claude.svg` 这类路径引用，不引用 app 的 `assets/` 目录。

```dart
// teampilot-agents-bundle/lib/agent_manifest.dart
@AgentManifest(defaultId: 'claude')
library;

import 'package:teampilot_agent_claude/teampilot_agent_claude.dart';
// Spec 2+ 每加一个 agent，这里加一行 import
```

### 6.2 Builder（`teampilot-agents-builder`）

- `build.yaml`：`build_extensions: {'lib/agent_manifest.dart': ['lib/register_all.g.dart']}`，`auto_apply: none`，`build_to: source`。
- bundle 的 `build.yaml` 用 `targets.$default.builders` 显式启用 `teampilot_agents_builder|agent_aggregator`。
- `build(BuildStep step)`：
  1. primary input = bundle 的 `lib/agent_manifest.dart`；
  2. `await for (final lib in step.resolver.libraries)` → 找 `@TeampilotAgent` 标注的类（manifest 已 import 各 barrel，resolver 递归爬进依赖包）；
  3. 由类的 `source.uri` 算出 `package:` import URI；
  4. 校验**静态形状**：注解字段完整、id 格式与唯一性、注解类实现 `AgentDefinition`、声明 `metadata` / `ui` getter、存在 `AgentContext` 单参构造、barrel 已导出注解类；失败即 `log.severe` 并使 build 失败，消息含包名 + id + 修复建议；
  5. 按 `id` 排序生成，保证产物确定。

运行时完整性（必需 capability 是否齐全、`AgentMetadata` 字段、`AgentUiFactory` 是否非空、每个 locale 是否有标签）无法由静态分析判定，统一由 bundle 契约测试保证（见第 10 节），不在 builder 里做不可靠的推断。

### 6.3 生成物

```dart
// GENERATED CODE - DO NOT MODIFY BY HAND
import 'package:teampilot_agent_api/teampilot_agent_api.dart' as api;
import 'package:teampilot_agent_claude/teampilot_agent_claude.dart' as a0;

void registerAllAgents(api.AgentRegistry registry, api.AgentContext context) {
  registry.register(a0.ClaudeAgentDefinition(context));
}
```

生成物提交 git，因此日常 `flutter analyze` 不必先跑生成器，不破坏仓库的 fast inner loop。

### 6.4 一致性保证

- `agent_manifest.dart` 的 import 集合与 bundle pubspec 的 agent path deps 集合必须一致，由第 10 节的一致性测试校验（测试可直读文件；builder 不读 pubspec，避免非 root 包资产可见性问题）。
- CI 跑 `dart run build_runner build --delete-conflicting-outputs` 后 `git diff --exit-code -- packages/teampilot-agents/teampilot-agents-bundle/lib/register_all.g.dart`，等价于脚本方案的 `--check`。
- 明确禁止：生成文件里 `if (id == 'claude')`、builder 用 `dart:io` 读目录或 `package_config.json`、`AgentRegistry` 提供 `values` 或封闭集合。

## 7. 数据流

```
app_shell.dart
  → HostPorts（app 实现的 8 组宿主端口）
  → AgentContext(ports, storage, l10n)
  → registerAllAgents(AgentRegistry.builtIn(), context)     # bundle 生成物
  → legacyAdapter.registerLegacy(registry, context)         # 8 个旧 CLI，过渡
  → CliToolRegistry facade 指向同一个 registry
  → 现有 ~85 个调用点零改动
```

过渡 adapter 把 8 个 `CliToolDefinition` 包成 `AgentDefinition`（`id → AgentId(cli.value)`；capabilities 原样，因为能力接口已搬进 api）。claude 的 `ClaudeBootstrapEntry` 不再需要，注入改走 `AgentContext`。

**过渡产物清单（Spec 10 全部删除）**：`CliTool` 枚举、`CliToolRegistry` facade、legacy adapter、`services/cli/claude/` 与 `services/cli/registry/` 的 re-export facade、`client/lib/models/*.dart` 的 re-export facade、`CliBootstrap` 里对应 claude 的条目。

## 8. 错误与失败模式

| 阶段 | 处理 |
|------|------|
| 构建期 | 注解字段缺失、id 非法/重复、注解类未实现 `AgentDefinition`、无 `AgentContext` 构造、barrel 未导出 → `log.severe` 并使 build 失败，消息带包名 + id + 修复建议 |
| 测试期 | 必需 capability 未注册、`AgentMetadata` 字段缺失、`AgentUiFactory` 为空、缺 locale 标签、manifest import 与 bundle pubspec path deps 不一致、生成物过期 → 契约测试 / CI `git diff --exit-code` 红 |
| 注入期 | `AgentContext` 缺端口 → `registerAllAgents` 开头 fail-fast `StateError` 列出缺失端口，不允许 null 传播到深处才崩 |
| 运行期未知 id | 持久化里的 `cli` 不是已注册 `AgentId` → `UnknownAgentException(id, 已注册列表)` 或 UI 显示"该 agent 不可用"；**禁止兜底成 claude** |
| 能力缺失 | `capability<T>` 返回 null → 走现有 no-op / 结构化 unsupported diagnostic，不静默退化成另一套 CLI 分支 |

## 9. 子项目拆分与 Spec 1 范围

整体拆为 10 个子项目，每个单独走 spec → plan → 实现：

- **Spec 1（本文的实现范围）**：claude 垂直切片，内部设两个检查点。
  - **1A**：spike → 包骨架（5 个包 + 容器）→ 契约层定义 → 最小注册链路跑通。
  - **1B**：claude 50 文件迁入包、63 个 app 内部依赖改走 common/api/端口、3 个 Flutter UI 文件改走 `AgentUiFactory`、app 侧适配器与 import 机械改写（`registry/` 接口改 import api，约 150 文件）、过渡 facade 与 legacy adapter、全量测试。
  - 全程 `flutter analyze` + 测试保持绿；8 个 CLI 保持现状。
- **Spec 2–9**：按 claude 模板逐个迁移其余 8 个 CLI，每迁一个删对应过渡 facade / adapter 条目，跑同一套契约测试。
- **Spec 10**：删 `CliTool`、`CliToolRegistry` facade、legacy adapter 与全部 facade；271 文件 `CliTool → AgentId`、穷尽 switch / 静态 Map / `values` 循环改遍历 registry 或查 `AgentMetadata`、`decode` 去兜底、能力接口统一 `Agent*` 前缀；回填 `cli-architecture.md` / `ARCHITECTURE.md` / `AGENTS.md`。

### Spike（1A 第 0 步，时间盒、可丢弃）

用最小 throwaway 包验证三件事：

1. `step.resolver.libraries` 能看到 path 依赖包里 `@TeampilotAgent` 标注的类；
2. `dart run build_runner build` 能在**非 root** 的 path 包里生成 `build_to: source` 产物，`targets.$default.builders` 启用语法正确；
3. 生成物 import 依赖包 barrel 后能被 app 编译并注册。

三项全过才进 1B；任一不过 → 退回 2-γ（micro-package 模块 + `global_options` 清单）或方案 1（`tool/` 脚本），损失只有 spike 成本，结论与理由写回本文档。

## 10. 测试与验证

### 测试分层

- **Builder 单测**（`build_test` / `testBuilder`，内存 `MultiPackageAssetReader` 注入 fake，符合 CODE_QUALITY"不直连真实 FS/子进程"）：产出快照、id 重复/非法、注解字段缺失、未实现 `AgentDefinition`、缺 `metadata` / `ui` getter、缺 `AgentContext` 构造、排序稳定、barrel 未导出。
- **Bundle 契约测试**：注册后 id 集合 == manifest 声明、每个 agent 必备 capability 全集（把 `built_in_cli_tools.dart:208` 的 `_verifyRequired<T>` 改成遍历 registry 而非 `CliTool.values`）、metadata / 图标 / `AgentUiFactory` 非空、每个 locale 有标签、`defaultId` 已注册。
- **api 单测**：`AgentId` 等值 / JSON / 校验、`AgentRegistry` 重复注册、未知 id 抛 `UnknownAgentException`。
- **app 回归**：现有 cli 测试全绿（facade + adapter 保证）；新增用例验证 `CliToolRegistry` facade 与 `AgentRegistry` 查同一份数据、未知 id 不兜底。
- **一致性测试**：`run_tests.dart` 加一项校验 manifest import 集合与 bundle pubspec path deps 集合相等。

### CI / 验证接线

- `.github/workflows/client-verify.yml` 在 Analyze 之后加：`dart run build_runner build --delete-conflicting-outputs` + `git diff --exit-code -- packages/teampilot-agents/teampilot-agents-bundle/lib/register_all.g.dart`。
- 包级测试：扩展 `client/tool/run_tests.dart` 支持 `--package <path>`（复用同一把 `.dart_tool/run_tests.lock`，在包目录内执行），遵守 AGENTS.md"不要直接 `flutter test`"；CI 加对应 step。
- 遵守硬规则：内层 `flutter analyze --no-fatal-infos --no-fatal-warnings`；单文件用 `dart run tool/run_tests.dart <path> --plain-name`；完成前 `flutter analyze --no-fatal-infos --no-fatal-warnings && dart run tool/run_tests.dart` 全量跑一次（后台）。
- `client/pubspec.yaml` 的 `dev_dependencies` 本来已有 `build_runner`（`:117`），无需新增；只加 `teampilot_agents_builder` 的 path dev dep。

## 11. 后续 Spec 的接口约定

每个 agent 包必须：

- pubspec 只依赖 `teampilot_agent_api`（+ 可选 `teampilot_common`）；
- `lib/<name>.dart` barrel 导出唯一带 `@TeampilotAgent` 的 `AgentDefinition` 实现类；
- 所有 app 依赖只能经 `AgentContext` 端口；
- 禁止任何以 `package:teampilot/` 开头的 import、禁止 import 其它 agent 包（交叉复用下沉到 common 共享层）；
- UI 一律经 `AgentUiFactory`。

新增 agent 的改动面：容器加一个包 + bundle pubspec 一行 path dep + `agent_manifest.dart` 一行 import + 两个 arb 补键（仅当该 agent 的 UI 工厂含需翻译文案时）+ 重新生成并提交 `register_all.g.dart`。**app 源码零改动**。

每个 Spec 的完成不变量：`flutter analyze` 绿；全量 `run_tests.dart` 绿；生成物与 manifest 一致；app 源码中新增的具体 agent 字面量为 0（过渡例外清单逐 Spec 缩短）。

## 12. 风险与缓解

| 风险 | 缓解 |
|------|------|
| `resolver.libraries` 看不到依赖包注解，或非 root 包无法生成 `.g.dart` | Spike 前置验证；失败退回 2-γ / 方案 1（D6 已记录） |
| Spec 1 的 1B 改造面大（50 文件 + 63 依赖 + ~150 import 机械改写） | 1A 先验证机制；import 改写用脚本 + `flutter analyze` 兜底；全程保持绿 |
| 过渡期双 ID（`CliTool` + `AgentId`）与 facade 被误当成永久架构 | 本文档第 7 节列出完整"过渡产物清单"，Spec 10 全删；facade 文件头标注 `TRANSITIONAL` |
| build_runner 使开发循环变慢 | 生成物提交 git，日常 `flutter analyze` 不必先跑生成器；仅改动 agent 时重新生成 |
| l10n 硬规则与"零残留"张力 | D8 明确接受一处数据性残留；`displayName` 为品牌名不走 l10n |

## 13. 已明确排除

- 运行时动态加载 Dart 包 / `dart:mirrors` / classpath 扫描。
- 保留封闭 `CliTool` 枚举并下沉到 common。
- 双层 ID（内置枚举 + 开放字符串）。
- 把容器 `teampilot-agents/` 自身做成 package。
- bundle 与 builder 合并为一个包。
- builder 用 `dart:io` 读目录或 `package_config.json` 做发现。
- 放宽 AGENTS.md 的 l10n 硬规则让包内自带翻译。

## 14. Spike 结论（1A 第 0 步）

- 日期：2026-11-09（含一次修正轮）
- 最终结论：**通过（GO）**。机制 **2-α 保留**：注解 + `build_runner` 生成 `build_to: source` 产物，生成物留在 bundle 的 `lib/` 并提交 git；**`build_runner` 从 bundle 包目录内调用**，使 bundle 成为该次构建的 root/output package。不回退 2-γ，不采用方案 1。
- 实测环境：Dart SDK 3.13.0；`build 4.0.11`、`build_runner 2.16.1`、`source_gen 4.3.0`、`analyzer 14.3.0`（在 `spike_builder/pubspec.yaml` 的 `dependencies` 中固定；否则 `source_gen 4.3.0` 会解析到 14.7.0，与 `build_runner 2.16.1` 不兼容，编译报 `The setter 'contextFeatures' isn't defined for the type 'AnalysisOptionsImpl'`）。

### 14.1 初始配置与失败（曾据此上报 BLOCKED）

- 初始布局：`spike_builder` 与 `build_runner` 放在宿主 `spike_host` 的 `dev_dependencies`，build_runner 从 `spike_host` 目录运行，`spike_bundle` 只是宿主的 path 依赖（对该构建而言不是 root）。
- 命令：`cd /tmp/teampilot-agent-spike/spike_host && dart pub get && dart run build_runner build --delete-conflicting-outputs && cat packages/spike_bundle/lib/register_all.g.dart && dart run spike_host:check`，退出码 1。
- 关键输出：

  ```
  W These options have been removed and were ignored: --delete-conflicting-outputs
    Built with build_runner/aot in 40s; wrote 0 outputs.
  cat: packages/spike_bundle/lib/register_all.g.dart: No such file or directory
  ```

- 根因（精确到文件与行）：build_runner 2.16.1 的 `lib/src/build_plan/build_phase_creator.dart:294` 起 `_shouldApply()` 中，对非 output（非 root）包先做如下判断，**在读取 `enabled: true` 之前** 直接返回 `false`：

  ```dart
  // If the package is not root, only artifact tree output is allowed. Return
  // `false` if the builder or any builder it applies does not output to the
  // artifact tree.
  if (!buildPackages[buildTarget.package]!.isOutput) {
    if (!builderDefinition.outputsToArtifactTree) return false;
  ```

  `outputsToArtifactTree = (buildTo == BuildTo.cache)`（同包 `builder_definition.dart:152`）。`spike_bundle` 当时不是 output package，`build_to: source` 使该值为 `false`，builder 被静默跳过，既无警告也无报错，因此 `wrote 0 outputs`。
- 佐证：`.dart_tool/build/entrypoint/build.dart` 已注册 `'spike_builder:aggregator': [_i2.spikeAggregator]`，`.dart_tool/build/asset_graph.json` 含输入 `spike_bundle|lib/agent_manifest.dart` 但不含 `spike_bundle|lib/register_all.g.dart`。失败来自 build_runner 的包角色策略，不是 builder 发现或注解可见性问题。

### 14.2 修正配置（controller 决策：把构建移到 bundle 目录）

只改动 3 个文件，其余 9 个文件逐字不变；`spike_bundle/build.yaml`（`targets.$default.builders.spike_builder|aggregator.enabled: true`）、builder 的 `build_extensions` 与 `build_to: source` 均保持不变：

1. `packages/spike_bundle/pubspec.yaml`：保留 `dependencies: spike_api / spike_agent`，新增 `dev_dependencies: spike_builder: {path: ../spike_builder}, build_runner: 2.16.1`；不加 `resolution:`，不加 workspace 段。
2. `packages/spike_builder/pubspec.yaml`：保留 `build: 4.0.11`、`source_gen: 4.3.0`，新增 `analyzer: 14.3.0` 到 `dependencies` 固定版本。
3. `spike_host/pubspec.yaml`：删掉整个 `dev_dependencies`（`spike_builder` 与 `build_runner`），只保留 `dependencies: spike_api / spike_agent / spike_bundle`；宿主退化为生成物的纯消费者。

修正后的命令（build_runner 在 bundle 目录内跑，随后宿主单独验证）：

```bash
cd /tmp/teampilot-agent-spike/packages/spike_bundle && \
  dart pub get && \
  dart run build_runner build --delete-conflicting-outputs && \
  cat lib/register_all.g.dart
cd /tmp/teampilot-agent-spike/spike_host && \
  dart pub get && \
  dart run spike_host:check
```

### 14.3 成功结果

bundle 侧关键输出（退出码 0）：

```
+ analyzer 14.3.0 (14.7.0 available)
+ build 4.0.11 (5.0.0 available)
+ build_runner 2.16.1 (2.17.1 available)
+ source_gen 4.3.0 (4.3.1 available)
+ spike_builder 0.0.0 from path ../spike_builder
Changed 49 dependencies!
  compiling builders/aot
  36s compiling builders/aot
W These options have been removed and were ignored: --delete-conflicting-outputs
  0s spike_builder:aggregator on 1 input; lib/agent_manifest.dart
  2s spike_builder:aggregator on 1 input: 1 output; spent 2s sdk
  Built with build_runner/aot in 39s; wrote 1 output.
// GENERATED CODE - DO NOT MODIFY BY HAND
import 'package:spike_api/spike_api.dart' as api;
import 'package:spike_agent/spike_agent.dart' as a0;

void registerAllAgents(api.AgentRegistry registry, api.AgentContext context) {
  registry.defaultId = 'demo';
  registry.register(a0.DemoAgentDefinition(context));
}
```

宿主侧输出（退出码 0）：

```
Resolving dependencies...
+ spike_agent 0.0.0 from path packages/spike_agent
+ spike_api 0.0.0 from path packages/spike_api
+ spike_bundle 0.0.0 from path packages/spike_bundle
Changed 3 dependencies!
[demo]
```

生成物落在 `packages/spike_bundle/lib/register_all.g.dart`，内容与 brief 期望逐字一致（含 `registry.defaultId = 'demo';` 与 `registry.register(a0.DemoAgentDefinition(context));`）。宿主 `dart pub get` 只解析 3 个包，说明 `spike_builder`、`build_runner`、`analyzer` 均未泄漏进宿主（客户端）依赖图。

### 14.4 四项验证

1. `step.resolver.libraries` 能看到 path 依赖包里的 `@SpikeAgent` 标注类：通过（生成物含 `import 'package:spike_agent/spike_agent.dart' as a0;` 并注册 `a0.DemoAgentDefinition(context)`，证明跨 path 依赖包的注解被发现）
2. `build_runner build` 能在非 root path 包生成 `build_to: source` 产物：通过（build_runner 从 bundle 目录运行后，bundle 即为该构建的 root/output package，`build_to: source` 被允许；实测 `wrote 1 output`，文件落在 `spike_bundle/lib/register_all.g.dart`）
3. 生成物 import 依赖包 barrel 后可被宿主编译并注册：通过（`dart run spike_host:check` 打印 `[demo]`，退出码 0）
4. `library;` 指令上的 `@SpikeManifest` 能被 `firstAnnotationOf` 读到并写入 `defaultId`：通过（生成物含 `registry.defaultId = 'demo';`，且 builder 未抛 `missing @SpikeManifest` 异常）

### 14.5 机制决策与架构增量

- 机制决策：保留 **2-α**。注解 + `build_runner` 生成 `build_to: source` 产物；生成物留在 bundle 的 `lib/` 并提交 git；**`build_runner` 从 bundle 包目录内调用**，使 bundle 成为该次构建的 root/output package。不回退 2-γ，不采用方案 1。
- 架构增量（相对原设计）：`teampilot_agents_builder` 与 `build_runner` 属于 `teampilot-agents-bundle` 的 `dev_dependencies`，**不属于** `client/pubspec.yaml`；`client` 只依赖 bundle 本身，是生成物的纯消费者。生成器固定 `analyzer: 14.3.0`（与 `build_runner 2.16.1` 兼容）。新增或改动 agent 后的重新生成命令为 `cd teampilot-agents-bundle && dart run build_runner build`。
- 结论：四项验证全部通过，为 GO；无失败回退、无待定项。
- 版本复核（Amendment 3）：spike 实测在 build_runner 2.16.1 / analyzer 14.3.0 上完成；controller 已核对当前工程 lock 解析到的 build_runner 2.17.1（`build_phase_creator.dart:295-314`）与 2.16.1 的 `_shouldApply()` 非 output 包限制逐字相同、`removedOptions` 仍含 `delete-conflicting-outputs`，故上述机制决策与「去掉废弃 flag」结论在 2.17.1 下继续成立。实际依赖版本以 `client/pubspec.lock` 为准，各包用 caret 约束。

## 15. 1A 完成记录

- 日期：2026-11-09
- 验收范围：git worktree `cli-agent-packages-1a`（HEAD `1d2d0b056`，基线 `a7adbe37d`，含 17 个 1A 提交）。下列命令均在该 worktree 内、以 `client/` 为根执行；本任务不新增产品代码，仅记录验收结论。

### 15.1 内层全量验证（Step 1）

| 命令 | 退出码 | 关键输出 |
|------|--------|----------|
| `cd client && flutter pub get` | 0 | `Got dependencies!` |
| `cd client/packages/teampilot-agents/teampilot-agents-bundle && flutter pub get && dart run build_runner build` | 0 | `Got dependencies!`；`Built with build_runner/aot in 0s; wrote 0 outputs`（`1 skipped`：输入未变，增量构建跳过，生成物稳定） |
| `cd client && flutter analyze --no-fatal-infos --no-fatal-warnings` | 0 | `63 issues found. (ran in 10.2s)`，全部为既有 info/warning 基线，非致命，按约定不计为失败 |

`build_runner` 从 bundle 目录内调用（Amendment 1），不带 `--delete-conflicting-outputs`（Amendment 2）。`register_all.g.dart` 在生成前后 sha256 均为 `e5777f2bf5034d08ca83b87aa785a58cae05670cafd07cb400b63735a634f985`，内容未发生变化。

### 15.2 包级测试（Step 2，18 个）

统一命令：`cd client && dart run tool/run_tests.dart --package <path>`。四个 suite 退出码均为 0，末行均为 `All tests passed!`：

| 包路径 | 测试数 | 退出码 |
|--------|--------|--------|
| `packages/teampilot-common` | 6 | 0 |
| `packages/teampilot-agent-api` | 9 | 0 |
| `packages/teampilot-agents/teampilot-agent-claude` | 1 | 0 |
| `packages/teampilot-agents/teampilot-agents-bundle` | 2 | 0 |

合计 6 + 9 + 1 + 2 = 18 个测试全部通过。

### 15.3 全量 suite（Step 3，只运行一次）

命令：`cd client && dart run tool/run_tests.dart`。退出码 1（非零；`run_tests.dart` 透传 `flutter test` 的 `process.exitCode`），耗时 22m3s，末行 `+12300 ~2 -4: Some tests failed.`。4 个失败用例列出（路径按仓库根缩写）：

1. `client/test/pages/ssh_profiles/ssh_profiles_section_test.dart: Test does not mark Cubit connected`
2. `client/test/services/cli/registry/headless/other_headless_run_capabilities_test.dart: loading .../other_headless_run_capabilities_test.dart`（加载失败）
3. `client/test/services/storage/remote_target_migration_test.dart: relocates the legacy file so it is not parsed as server profiles`
4. `client/test/widgets/settings/settings_dialog_mobile_nav_test.dart: wide: ListTile body does not warn about hidden ink`（`TimeoutException after 0:10:00.000000: Test timed out after 10 minutes.`）

这 4 个失败均为 `client/test/` 下既有的 app 测试：不引用任何 1A 新增 agent 包，相对 HEAD 未改动，且最后修改它们的提交（`110b569bf`、`c2fb1f7ec`）不属于 1A 的 17 个提交，属于与本计划无关的既有失败；不修复、不改代码的依据见 §15.7 的 controller 裁决。1A 新增的 app 侧测试 `client/test/services/cli/agent_registration_test.dart`（普通测试，未被 `--exclude-tags integration` 排除）以及全部 4 个包级 suite 均不在失败列表内。除这 4 个失败外，全量 suite 中 12300 个用例通过、2 个跳过。

### 15.4 生成物确定性与目录结构（Step 4）

| 命令 | 退出码 | 结论 |
|------|--------|------|
| `git diff --exit-code -- client/packages/teampilot-agents/teampilot-agents-bundle/lib/register_all.g.dart` | 0 | 生成物与已提交版本一致、可重复生成、无漂移 |
| `test ! -f client/packages/teampilot-agents/pubspec.yaml` | 0 | 容器目录 `teampilot-agents/` 为纯目录，无 `pubspec.yaml` |

输出：`1A OK: container is pure, generated registry is stable`

### 15.5 1B 入口条件

1. 本「1A 完成记录」已写入并提交。
2. Spike 结论为 GO（§14 四项验证全部通过，机制结论已按 build_runner 2.17.1 源码复核成立）。
3. `client/packages/teampilot-agents/teampilot-agents-bundle/lib/register_all.g.dart` 已提交 git（`git ls-files` 可查）且 `git diff --exit-code` 稳定。
4. CI 三个 step 已在 `.github/workflows/client-verify.yml` 生效：`Generate agent registry`（在 bundle 目录内 `build_runner build`）、`Check agent registry is up to date`、`Agent package tests`。
- 全量 suite 的 4 个既有无关失败已按 §15.7 的 `SDD-1A-RULING-01` 限定豁免；1B 启动时须重新确认全量 suite。
- Spec 2 前置：为 `teampilot-agents-builder` 加单测固定 3 个 `TypeChecker.fromUrl` URL 与静态校验分支（I3）；把 bundle 契约测试改为 alias-agnostic、不硬编码 `a0`/`'claude'`（M1）。二者须在第二个 agent 落地前完成。

### 15.6 说明

- 1A 不改动 `services/cli/` 下任何现有文件；50 文件迁移、63 个 app 内部依赖分类、8 组端口的 app 侧适配器、`app_shell.dart` 真实接线、能力接口 `Agent*` 重命名、arb 补键等全部留给 1B。
- **1B 单独成计划**，不在本计划范围内。
- 本次验收只追加本文档；`client/packages/**` 下的 `pubspec.lock`、`build/` 为前序任务遗留的未跟踪 housekeeping 产物，未提交、未删除、未修改。

### 15.7 Controller 裁决：全量 suite「必须绿」invariant 的限定豁免

- 裁决编号：`SDD-1A-RULING-01`；日期：2026-11-09；裁决者：controller（用户已明确授权「你决定吧，按最好的架构和可扩展性来」）。
- 冲突的 plan 文本：Task 10 Step 3「Expected: PASS。若失败，按 `docs/DEVELOPMENT.md` 的 test-loop 规则先修再重跑；**不要跳过**。」；Global Constraints「完成前：`cd client && flutter analyze --no-fatal-infos --no-fatal-warnings && dart run tool/run_tests.dart`」；Step 5 模板「全量 `dart run tool/run_tests.dart` 通过」。
- 事实：全量 suite 退出码 1，4 个失败见 §15.3；12300 个用例通过、2 个跳过。
- 裁决：对上述 **4 个具名、既有且与 1A 无关** 的失败，**限定豁免**「全量 suite 必须绿」这一条 invariant；不修、不重跑、不改任何产品代码。理由：
  1. `git log a7adbe37d..HEAD -- client/test/pages/ssh_profiles/ssh_profiles_section_test.dart client/test/services/cli/registry/headless/other_headless_run_capabilities_test.dart client/test/services/storage/remote_target_migration_test.dart client/test/widgets/settings/settings_dialog_mobile_nav_test.dart` 无输出，1A 的提交未改动这些文件；四者均不引用 `teampilot_agent*` / `teampilot_common` / `registerAllAgents`。
  2. `other_headless_run_capabilities_test.dart` 单独运行 `+6: All tests passed!`，全量中的 `loading ...` 属并发/构建缓存抖动，非编译失败。
  3. `settings_dialog_mobile_nav_test.dart` 的 10 分钟 `TimeoutException` 属环境性超时，且该文件正由同一主机上的并行会话改动。
  4. 本 worktree 的 `client/pubspec.lock` 已由 `flutter pub get` 对齐到 main 的 Dart 3.13 依赖状态，依赖版本引起的失败属基线而非 1A 引入。
  5. 1A 自身交付物全部通过：`flutter analyze` 退出 0、4 个包级 suite 共 18/18、app 侧 `agent_registration_test.dart`、生成物确定性、纯容器检查。
- 豁免范围：**仅**这 4 个具名失败；「全量 suite 必须绿」的 invariant 对 1B 及其后所有工作继续有效，1B 启动时须在当时的主干基准上重新确认全量 suite 状态。
- **1A gate status：1A 验收通过（限定豁免 4 个既有无关失败，依据 `SDD-1A-RULING-01`）；1B 入口条件满足，但 1B 开始时必须重新确认全量 suite。**

### 15.8 合并 main 后重确认全量 suite（1B 入口复核，2026-11-10）

按 §15.5 / §15.7 要求「1B 启动时须在当时的主干基准上重新确认全量 suite」，在 1B 计划动工前把 main 合入本分支并重跑。

- `git merge main`（提交 `332a837fb`）：main 自基点 `a7adbe37d` 领先 11 个提交，唯一交集文件 `client/pubspec.yaml` 双方改动在不同段落（`dependencies` 段 vs `flutter_launcher_icons` 段），自动合并无冲突；main 现为 HEAD 的祖先（`git rev-list --count HEAD..main == 0`）。合并后 `flutter pub get` 产生 230 行 patch 级 `client/pubspec.lock` 漂移（仅版本号/sha256，无包增删），系本地 pub-cache 重解析、与 1A 及合并内容无关，已 `git restore` 还原，工作树保持干净。
- 关键：main 的提交 `d6c2c0ce2`（`fix: repair pre-existing dialog, migration and SSH test failures`）修复了 §15.3 / §15.7 中 4 个豁免失败里的 3 个（`ssh_profiles_section_test.dart`、`remote_target_migration_test.dart`、`settings_dialog_mobile_nav_test.dart`）。
- 重跑命令：`cd client && dart run tool/run_tests.dart`（结果写入 `/tmp/1a-full-suite-after-merge.log`）。退出码 1，末行 `+12321 ~2 -1: Some tests failed.`。失败清单仅 1 项：
  - `client/test/services/app/flashskyai_agent_catalog_service_test.dart: loading ...`（加载失败，非断言失败）。
- 该失败为既有的并发加载抖动，与 1A 无关，证据：
  1. 单独运行 `dart run tool/run_tests.dart test/services/app/flashskyai_agent_catalog_service_test.dart` → `+6: All tests passed!`；
  2. 该文件只 import `package:teampilot/services/cli/flashskyai/agent_catalog_service.dart` 与 `flutter_test`，不引用 `teampilot_agent*` / `teampilot_common` / `registerAllAgents`；其中 `userAgentIds` / `isKnownAgentId` 是 flashskyai 自身概念，与 `AgentId` 无关；
  3. 该文件在 main 上存在，`git log a7adbe37d..HEAD -- <file>` 无输出，1A 未改动；
  4. 与 §15.7 证据 2 的 `other_headless_run_capabilities_test.dart` 同型（全量并发下偶发 `loading ...`，单跑即过）。
- 结论：
  - §15.3 的 4 个豁免失败已消失（3 个被 main 修复，第 4 个 `other_headless` 本次未复现），本次失败清单中 0 个；`SDD-1A-RULING-01` 的豁免对象已不复存在，该裁决就此收口，「全量 suite 必须绿」invariant 对 1B 起恢复正常适用（仅余并发加载抖动这一与本计划无关的环境噪声）。
  - 除该加载抖动外本次 `+12321` 用例通过、`~2` 跳过；1A 全部交付物（生成物确定性、纯容器、18 个包级测试、app 侧注册测试、`flutter analyze` 退出 0）在合并后仍成立。
  - **1B 入口复核通过**：主干基准已对齐、全量 suite 已重确认，可开始 1B 计划。1B 启动时若再遇同类 `loading ...` 抖动，以单跑确认取舍，不视为代码回归。

## 16. 1B-1 完成记录（契约地基与依赖隔离门禁）

- 日期：2026-11-10
- 验收范围：git worktree `cli-agent-packages-1a`。本任务不新增产品代码，仅运行验收并记录。1B-1 的 3 个实现提交：
  1. `114e2b6dc` `test(agents): add static dependency-boundary gate for 1B`（`agent_boundary_test.dart`，4 个静态门禁断言）
  2. `1ffc6c4fb` `refactor(agents): move pure credential models into teampilot-common with app re-export facades`
  3. `b3dd8eb03` `test(agents): make bundle registry contract alias/id-agnostic`
  本「1B-1 完成记录」提交（`docs: record 1B-1 completion and 1B-2 entry conditions`）为第 4 个提交。

### 16.1 Step 1 内层全量验证（6 条命令，退出码均为 0）

全部命令在 `<worktree>/client` 下执行（下表简写为 `cd client`）：

| 命令 | 退出码 | 关键输出 |
|------|--------|----------|
| `cd client && flutter pub get && flutter analyze --no-fatal-infos --no-fatal-warnings` | 0 | `Got dependencies!`；`62 issues found. (ran in 10.6s)`，均为既有非致命 info/warning 基线（"63 issues" 类），不计为失败 |
| `cd client && dart run tool/run_tests.dart --package packages/teampilot-common` | 0 | `+9: All tests passed!` |
| `cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-api` | 0 | `+9: All tests passed!` |
| `cd client && dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agent-claude` | 0 | `+1: All tests passed!` |
| `cd client && dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agents-bundle` | 0 | `+6: All tests passed!` |
| `cd client && dart run tool/run_tests.dart test/services/cli/agent_registration_test.dart` | 0 | `+2: All tests passed!` |

四个包级 suite 退出码均为 0、末行均为 `All tests passed!`，计数 common 9 / api 9 / claude 1 / bundle 6（合计 25）；app 侧 `agent_registration_test.dart` 2 个用例全过。相较 1A 的 18 个包级测试，增量来自 Task 2 的 `credential_models_test.dart`（common +3）与 Task 1 的 `agent_boundary_test.dart`（bundle +4）。

### 16.2 Step 2 生成物确定性

从 bundle 目录执行 `cd client/packages/teampilot-agents/teampilot-agents-bundle && flutter pub get && dart run build_runner build`（不带 `--delete-conflicting-outputs`）：`flutter pub get` 退出 0，`build_runner` 退出 0（`Built with build_runner/aot in 38s; wrote 1 output.`）。生成物 `register_all.g.dart` 生成前后 sha256 均为 `e5777f2bf5034d08ca83b87aa785a58cae05670cafd07cb400b63735a634f985`，未漂移。从 worktree 根 `git diff --exit-code -- client/packages/teampilot-agents/teampilot-agents-bundle/lib/register_all.g.dart` 退出 0。

### 16.3 Step 2 门禁生效验证（注入 → 拦截 → 还原 → 复绿）

门禁测试 `agent_boundary_test.dart` 只读 `dart:io`/`package:test`、以文本断言检查 `client/packages/teampilot-common/lib` 下所有 dart 文件，不 import common 源码；故注入的坏 import 只触发文本断言失败，不会让 bundle 测试编译失败。

1. 注入：`printf "\nimport 'package:flutter/material.dart';\n" >> packages/teampilot-common/lib/src/agent_id.dart`，`git status` 显示该文件 `M`。
2. 拦截：`cd client && dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agents-bundle` 退出码 **1**（`+5 -1: Some tests failed.`）。失败用例 `teampilot-common is pure Dart (no flutter imports) [E]`，输出 `Expected: false` / `Actual: <true>`，`../../teampilot-common/lib/src/agent_id.dart imports Flutter; common must stay pure Dart`。门禁确实拦下违规。
3. 还原：`git checkout -- client/packages/teampilot-common/lib/src/agent_id.dart`，`common/lib/src` 下 `package:flutter/` import 数回 0。
4. 复绿：同一 `--package ...bundle` 命令退出码 0、`+6: All tests passed!`；`git status --short` 无残留改动。

### 16.4 Step 3 全量 suite

命令 `cd client && dart run tool/run_tests.dart`（输出 `/tmp/1b1-full-suite.log`）。

- pub-source 前置校验说明：`run_tests.dart` 的 pub-source 校验（`tool/run_tests.dart:193-203`）只作用于非 `--package` 的全量路径。Step 2 收尾时为保持工作树干净曾 `git restore` 掉 `flutter pub get` 产生的 `client/pubspec.lock` 漂移，使锁文件回到仓库提交的 `pub.flutter-io.cn` 解析源、与本机 `PUB_HOSTED_URL`（默认 `https://pub.dev`）不一致，首次启动被该校验以 `error: pubspec.lock was resolved against "https://pub.flutter-io.cn" but ... "https://pub.dev"` 直接拦下（EXIT=1，无用例执行）。按 §15.8 的对齐做法重跑 `cd client && flutter pub get`（退出 0，锁文件统一到 `pub.dev`、216 条 url、0 条 flutter-io）后，以原命令重跑全量。
- 全量结果：退出码 **1**，日志计时末行 `15:29 +12317 ~2 -3: Some tests failed.`（12317 通过、2 跳过、3 失败）。失败清单（逐字，路径按仓库根缩写）：
  1. `client/test/services/connect/embedded_ssh_server_test.dart: explicit port conflict throws EmbeddedSshServerStartException` — `[E] SocketException: Failed to create server socket (OS Error: Address already in use, errno = 98), address = 127.0.0.1, port = 49556`
  2. `client/test/services/storage/team_hub_paths_test.dart: loading .../team_hub_paths_test.dart`（加载失败）
  3. `client/test/services/storage/work_target_canonicalizer_test.dart: loading .../work_target_canonicalizer_test.dart`（加载失败）
- 单跑确认（均退出码 0、`All tests passed!`）：`team_hub_paths_test.dart` `+1`、`work_target_canonicalizer_test.dart` `+8`、`embedded_ssh_server_test.dart` `+16`。
- 诚实结论：本次全量 suite 未达「必须绿」（退出 1、失败 3）。三条失败均为并发/环境性抖动（2 条 `loading ...` 加载抖动 + 1 条 loopback 端口占用 `Address already in use`），单跑全过；`git log 114e2b6dc^..b3dd8eb03 -- <3 files>` 无输出、三者均不引用 `teampilot_agent*` / `teampilot_common` / `registerAllAgents` / `AgentId` / `credential_*`，与 1B-1 代码无关，非代码回归。§15.3 / §15.8 的 4 个旧豁免失败（含 `ssh_profiles_section_test.dart`、`remote_target_migration_test.dart`、`settings_dialog_mobile_nav_test.dart`）本次均未复现，main 的修复保持有效。本计划不修任何产品代码/测试；因失败集合含非 `loading` 的额外失败，实现者以 `DONE_WITH_CONCERNS` 如实结项；该失败集合的非回归认定与 1B-1 gate 状态见 §16.7 的 controller 裁决。

### 16.5 下沉的 3 个 model 与 facade 清单（Task 2）

3 个纯 Dart 数据模型从 `client/lib/models/` 下沉到 `client/packages/teampilot-common/lib/src/models/`（零 Flutter），app 原路径改为 `export 'package:teampilot_common/teampilot_common.dart' show ...` 的 re-export facade，app 引用零改动：

| app 原文件（现为 facade） | facade `show` 符号 | common 新源文件 | 公开符号 |
|------|------|------|------|
| `client/lib/models/credential_link_result.dart` | `CredentialLinkResult` | `client/packages/teampilot-common/lib/src/models/credential_link_result.dart` | `CredentialLinkResult`（含 4 个 link outcome） |
| `client/lib/models/credential_probe.dart` | `CredentialStatus, CredentialProbe` | `client/packages/teampilot-common/lib/src/models/credential_probe.dart` | `CredentialStatus` / `CredentialProbe` / `CredentialProbe.isReady` |
| `client/lib/models/credential_action_result.dart` | `CredentialActionFailureCode, CredentialActionFailure, CredentialActionResult` | `client/packages/teampilot-common/lib/src/models/credential_action_result.dart` | `CredentialActionFailureCode` / `CredentialActionFailure` / `CredentialActionResult`（`.success` / `.unsupported()` / `.serviceUnavailable()` / `.failure()`） |

barrel `client/packages/teampilot-common/lib/teampilot_common.dart` 新增 3 行 `export 'src/models/credential_*.dart';`；新增契约测试 `client/packages/teampilot-common/test/credential_models_test.dart`（3 个用例，类名/枚举值/factory 名与 §5.1 一致）。`common` 仍为纯 Dart 零 Flutter（由 §16.3 门禁断言保证）。

### 16.6 1B-2 入口条件

1B-1 仅是检查点 ①（契约地基与依赖隔离门禁），下列工作明确留给 1B-2，不在本计划范围：

1. 端口签名按 claude 实际调用点以 TDD 增量扩展（`AgentContext` / `AgentPorts` 宿主侧端口按 claude 50 文件里的真实调用点逐个补齐）。
2. 30+ 能力接口（`*Capability` 及共享引擎）从 `services/cli/registry/` 搬进 `teampilot-agent-api`。
3. claude 50 个 dart 文件的迁移（63 个 app 内部依赖逐文件映射到 common / api / 端口）。
4. 带 Flutter / `CliTool` 纠缠、无法在 1B-1 下沉的 model 的身份策略处理（`CliTool` 过渡枚举与 `AgentId` 双 ID 收敛）。
5. 3 个 Flutter UI 文件改走 `AgentUiFactory`（登录弹窗 / provider 表单段 / credential binding 字段）。

前置：`flutter analyze` 绿、全量 `run_tests.dart` 绿（本次退出 1，见 §16.4，须在 1B-2 基准上重新确认）、生成物稳定、app 源码零具体 agent 字面量（过渡 facade / adapter 例外按 Spec 10 收敛）。（3 个环境噪声失败的限定非回归认定见 §16.7 的 `SDD-1B1-RULING-01`）

### 16.7 Controller 裁决：1B-1 全量 suite 环境噪声的限定非回归认定

- 裁决编号：`SDD-1B1-RULING-01`；日期：2026-11-10；裁决者：controller（用户已明确授权「你决定吧，按最好的架构和可扩展性来」）。
- 背景：§16.4 记录全量 `dart run tool/run_tests.dart` 退出 1、`+12317 ~2 -3`，3 个失败（2 个 `loading ...` 加载抖动 + 1 个 `embedded_ssh_server_test.dart` 的 loopback 端口占用）。实现者按 dispatch 规则「失败集合含非 `loading` 额外失败即报 `DONE_WITH_CONCERNS`」如实结项，未擅自豁免。
- 冲突文本：`Task 4 Step 3` 与 `§16.6` 的 1B-2 前置「全量 `run_tests.dart` 绿」；dispatch 规则「若失败集合含非 `loading` 的额外失败，报 `DONE_WITH_CONCERNS`」。
- 裁决：对以下 **3 个具名、既有且与 1B-1 无关** 的失败，认定为**环境/并发噪声、非 1B-1 代码回归**；不修、不重跑全量、不改任何产品代码/测试：
  1. `client/test/services/storage/team_hub_paths_test.dart: loading ...`（加载抖动）
  2. `client/test/services/storage/work_target_canonicalizer_test.dart: loading ...`（加载抖动）
  3. `client/test/services/connect/embedded_ssh_server_test.dart: explicit port conflict throws EmbeddedSshServerStartException`（`Address already in use, errno = 98, port = 49556`，loopback 端口并发占用）
- 理由（controller 独立核实）：
  1. `git log 590631625^..HEAD -- <3 个文件>`（排除 docs 提交）无输出，1B-1 的提交未改动这些文件。
  2. 三者均不引用 `teampilot_agent*` / `teampilot_common` / `registerAllAgents` / `AgentId` / `credential_*`。
  3. 三者在 `main` 上均存在（既有 app 测试）。
  4. 三者单独运行全部通过：`team_hub_paths_test.dart` `+1`、`work_target_canonicalizer_test.dart` `+8`、`embedded_ssh_server_test.dart` `+16`，均为 `All tests passed!`；2 个 `loading ...` 属 §15.8 已定性的并发/构建缓存抖动，端口占用属同类环境噪声。
  5. §15.3 / §15.8 的 4 个旧豁免失败本次均未复现，main 的修复保持有效。
  6. 1B-1 自身交付物全部通过：`flutter analyze` 退出 0、4 个包级 suite 共 25 个测试、app 侧 `agent_registration_test.dart` 2 个用例、门禁注入→拦截→还原→复绿实测、生成物确定性、纯容器与注入文件还原。
- 认定范围：**仅**上述 3 个具名失败；「全量 suite 必须绿」的 invariant 对 1B-2 及其后所有工作继续有效，**1B-2 启动时须在当时主干基准上重新确认全量 suite 状态**。
- **1B-1 gate status：1B-1 验收通过（交付物全部通过；全量 suite 的 3 个环境噪声失败按 `SDD-1B1-RULING-01` 认定为非回归、不阻断）；1B-2 入口满足，但 1B-2 开始时必须重新确认全量 suite。**

## 17. 1B-2 完成记录（能力契约打通薄片）

- 日期：2026-11-10
- 验收范围：git worktree `cli-agent-packages-1a`。1B-2 打通「能力接口进 api → agent 包提供实现 → definition 注册 → 宿主经 api 查询」的完整链路，用 1 个零 app 依赖能力做薄片，验证迁移模板并暴露开放设计点。本任务（Task 5）不新增产品代码，只加 1 个门禁测试、跑验收、记录本节。
- 环境口径：本机 `PUB_HOSTED_URL=pub.dev`，而仓库提交的锁文件解析源为 `pub.flutter-io.cn`（既有 lockfile-host 条件）。所有 `dart run tool/run_tests.dart` 均以 `RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1` 前缀执行；`flutter pub get` 会改写锁文件，验收过程中产生的 `client/pubspec.lock` 与 4 个包级 `pubspec.lock` 改动均已 `git restore` 还原，未提交任何锁文件或 `build/`。

### 17.1 实现提交（Tasks 1–4）

| # | 提交 | 标题 | 范围 |
|---|------|------|------|
| 1 | `3686da386` | `refactor(agents): alias CliCapability to api AgentCapability for 1B` | `services/cli/registry/cli_capability.dart`（改 typedef）+ `test/services/cli/cli_capability_test.dart`（新增 1 用例）；2 文件 +35/−1 |
| 2 | `a69549319` | `feat(agents): move NativeCommandCapability contract into agent api with app facade` | api 新增 `lib/src/capabilities/native_command_capability.dart`（接口 + 3 个数据类型）+ barrel 1 行 export + api 契约测试 3 用例；app 原文件改 re-export facade；4 文件 +85/−40 |
| 3 | `55f3334f0` | `feat(agents): register the real ClaudeNativeCommands capability in claude package` | claude 包新增 `lib/src/native_commands.dart`（4 条命令）+ barrel export + `ClaudeAgentDefinition.capabilities` 接真实实现并删除 1A 桩 `_ClaudeMarkerCapability` + 2 个测试；5 文件 +50/−5 |
| 4 | `25364f562` | `test(agents): assert generated registry exposes api capability` | `test/services/cli/agent_registration_test.dart` +1 端到端用例（`registry.capability<NativeCommandCapability>()`）；1 文件 +14 |

本「§17 完成记录」提交（`docs: record 1B-2 capability-contract slice and 1B-3 entry`，含门禁测试）为第 5 个提交。

### 17.2 Step 1 门禁增强（api 包不得 import app）

`client/packages/teampilot-agents/teampilot-agents-bundle/test/agent_boundary_test.dart` 的 `main()` 追加第 5 个测试 `teampilot-agent-api never imports the app package`：复用既有 `dartFilesUnder`，遍历 `../../teampilot-agent-api/lib` 下全部 dart 文件，断言无 `import 'package:teampilot/`。命令 `cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agents-bundle` 退出 0，`+7: All tests passed!`（bundle 包既有 6 个用例 + 新增 1 = 7）。Task 2 的 api 源文件只 import 包内相对路径 `../agent_capability.dart`，门禁成立。该断言对后续所有 capability/端口迁移持续生效。

### 17.3 Step 2 内层全量验证（6 个验证步骤（7 条命令），退出码均为 0）

| 命令（均以 `cd client` 起） | 退出码 | 关键输出 |
|------|--------|----------|
| `flutter pub get` | 0 | `Changed 215 dependencies!`（随后 `git restore client/pubspec.lock`） |
| `flutter analyze --no-fatal-infos --no-fatal-warnings` | 0 | `63 issues found. (ran in 17.8s)`：52 info + 11 warning + **0 error**，为既有非致命基线 |
| `dart run tool/run_tests.dart --package packages/teampilot-common` | 0 | `+9: All tests passed!` |
| `dart run tool/run_tests.dart --package packages/teampilot-agent-api` | 0 | `+12: All tests passed!` |
| `dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agent-claude` | 0 | `+2: All tests passed!` |
| `dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agents-bundle` | 0 | `+7: All tests passed!` |
| `dart run tool/run_tests.dart test/services/cli/cli_capability_test.dart test/services/cli/agent_registration_test.dart` | 0 | `+4: All tests passed!`（`cli_capability` 1 + `agent_registration` 3） |

表中所有 `dart run tool/run_tests.dart` 命令均以 `RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1` 前缀实际执行（本节按可读性省略前缀）。

4 包计数：common 9 / api 12 / claude 2 / bundle 7（合计 30）。相较 1B-1 的 25，增量 5：api +3（`native_command_capability_test.dart`）、claude +1（`native_commands_test.dart`）、bundle +1（api 零 app-import 门禁）。

### 17.4 Step 3 生成物确定性

`cd client/packages/teampilot-agents/teampilot-agents-bundle && flutter pub get && dart run build_runner build`（不带 `--delete-conflicting-outputs`）：两条命令均退出 0，builder 输出 `Built with build_runner/aot in 4s; wrote 1 output.`。生成物 `register_all.g.dart` 全文未变：仍含 `import 'package:teampilot_common/teampilot_common.dart' as common;`、`registry.defaultId = const common.AgentId('claude');` 与 `registry.register(a0.ClaudeAgentDefinition(context));`，即 1B-1 以来的完整内容保持原样；sha256 `e5777f2bf5034d08ca83b87aa785a58cae05670cafd07cb400b63735a634f985`，与 §16.2 记录值逐字相同。从 worktree 根 `git diff --exit-code -- client/packages/teampilot-agents/teampilot-agents-bundle/lib/register_all.g.dart` 退出 0：`ClaudeAgentDefinition` 类名与 `ClaudeAgentDefinition(AgentContext context)` 单参构造未变，无生成物漂移。build_runner 改写的 bundle `pubspec.lock` 已 `git restore`。

### 17.5 Step 4 全量 suite

命令 `cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart`（日志 `/tmp/1b2-full-suite.log`），后台运行至真实退出（23m40s）。

- 结果：退出码 **1**，末行 `23:02 +12328 ~2 -1: Some tests failed.`（12328 通过、2 跳过、1 失败）。
- 唯一失败（逐字）：
  - `client/test/cubits/chat_cubit_rewind_fork_fix_test.dart: personal PTY stop disconnects resumeSession and waits until it exits` → `Expected: <1>` / `Actual: <0>`，位置 `test/cubits/chat_cubit_rewind_fork_fix_test.dart 264:7`（断言 `shell.disconnectCalls == 1`，前置为 `await Future<void>.delayed(const Duration(milliseconds: 80))` 的定时等待）。
- 单跑确认（同一命令指向该单文件，共 2 次）：两次均退出 0、`00:10 +12: All tests passed!`。
- 非回归证据：`git log 3686da386^..HEAD -- client/test/cubits/chat_cubit_rewind_fork_fix_test.dart` 无输出（1B-2 的 4 个实现提交未改动该文件）；该文件对 `teampilot_agent*` / `registerAllAgents` / `NativeCommandCapability` / `ClaudeAgentDefinition` 的引用数为 0；该文件在 `main` 上存在；失败点是 80ms 定时窗口内的时序断言，全量并发负载下调度延迟导致计数未追上，单跑即过。
- 1B-2 触及文件（`cli_capability.dart`、`native_command_capability.dart`（api 与 facade）、`ClaudeAgentDefinition` / `native_commands.dart`、`cli_capability_test.dart`、`agent_registration_test.dart`、`native_command_capability_test.dart`、`native_commands_test.dart`、`agent_boundary_test.dart`）在本次全量 suite 中 **0 失败**。
- 全量 suite 未达「必须绿」（退出 1）。本任务不修任何产品代码/测试，如实记录该退出码与失败项；该失败的非回归认定与 1B-2 gate 状态见 §17.8 的 `SDD-1B2-RULING-01`。

### 17.6 设计裁决记录

1. **双 marker 用 typedef 桥接**：api 定义 `abstract interface class AgentCapability {}` 作能力 marker，app 侧 `services/cli/registry/cli_capability.dart` 改为 `typedef CliCapability = AgentCapability;`。这样 api 内能力（`NativeCommandCapability extends AgentCapability`）自动满足 `CliToolDefinition.capabilities`（`Iterable<CliCapability>`），全仓调用点零改动、`ClaudeCliTool` 零改动编译。`typedef` 只加别名不引入运行时类型，Spec 10 做全局 `Agent*` 重命名时删除该别名。
2. **薄片选 `NativeCommandCapability`**：实测 `cli_session_capability.dart` 等接口自身 import `Filesystem` / `RuntimeLayout` / `WorkPlaneScriptRunner` / `MemberBusIdleEndpoint` 等 app 类型，搬 api 必须先定端口契约；`native_command_capability.dart` 是唯一「接口 + 3 个数据类全纯 Dart（仅依赖 marker）、claude 实现零 app 依赖」的能力。选它可把整条链路写实（api 契约 → 包实现 → definition 注册 → 宿主查询）并验证隔离，且完全不预设 §5.3 的端口签名。
3. **app 侧旧实现保留不动**：`client/lib/services/cli/claude/capabilities/native_commands.dart` 的 app 版 `ClaudeNativeCommands` 未改未删，避免 app 为复用 agent 包实现而 import `package:teampilot_agent_claude/`（即 app → agent 反向依赖，破坏 §1 依赖方向）。claude 包内另有一份实现，两者共享同一 api 契约，由 Spec 10 统一收敛到单一来源；app 侧 `registry/capabilities/native_command_capability.dart` 改为 re-export facade，既有 import 站点零改动（对应 §5.1 的 facade 模式）。
4. **端口签名按 §5.3 defer**：本薄片不触端口，`AgentPorts` 未新增任何方法。§5.3 明确「端口方法签名是开放设计」，1B-1 裁决已确立「不臆测签名、按实际调用点 TDD 增量」，1B-2 沿用；选零端口能力正是为了在不赌签名的情况下先打通迁移模板。
5. **§5.1 前提冲突的修订口径**：§5.1 原文「common 零 Flutter、下沉 9 个 model」在实现时与事实冲突——7 个 model import `flutter/foundation.dart`（`@immutable` / `listEquals` / `mapEquals`），另有 3 个纠缠过渡枚举 `CliTool`。正式口径：带 foundation 的纯数据 model 在 1B-4 用 `package:meta` / `package:collection` 等价物剥离 Flutter 后再下沉；纠缠 `CliTool` 的 model 随 1B-4 的身份策略（`CliTool → AgentId`）一并处理。1B-2 不触碰这些 model，1B-1 已下沉的 3 个 credential model 不受影响。
6. **删除 1A 遗留桩**：`_ClaudeMarkerCapability` 在 Task 3 随真实 `ClaudeNativeCommands` 接入而删除，`grep -rn _ClaudeMarkerCapability client/` 无命中；`ClaudeAgentDefinition.capabilities` 现返回 `const [ClaudeNativeCommands()]`。

### 17.7 1B-3 入口

1. **其余纯 Dart capability 按本薄片模板批量迁移**：每个能力重复 5 步——api 定义接口 + 数据类 → app 原路径改 re-export facade → 对应 agent 包提供实现 → `XxxAgentDefinition.capabilities` 注册 → api 契约测试 + app 端到端查询测试。首批候选为 `registry/capabilities/` 下自身不 import app 类型者；每迁一个都过「api 零 `package:teampilot/` import」门禁（§17.2 新增）。
2. **端口按实际调用点 TDD 增量扩展**：逐文件读 claude 50 文件的真实调用点，先写失败测试再补 `AgentPorts` 方法，按 8 组（`AgentStorage` / `AgentFileSystem` / `AgentProcessRunner` / `AgentModelCatalog` / `AgentAcpRuntime` / `AgentHookRuntime` / `AgentLocalization` / `AgentLogger`）分批推进；不自上而下预设签名。
3. **app 侧端口实现注入**：宿主在 `CliBootstrap` 构造 `AgentContext` 时注入 8 组端口的 app 实现，agent 包只依赖 api 端口接口，保持 app → api / agent 包 → api 单向依赖。
4. **待办承接**：带 Flutter / `CliTool` 纠缠的 model 下沉、3 个 Flutter UI → `AgentUiFactory`、`app_shell.dart` 接线、legacy adapter 与过渡 facade 清理按 §9 归 1B-4（本薄片未覆盖，非遗漏）。
5. **基准**：1B-3 启动时按 §16.7 要求在当前主干重新确认全量 suite；本节记录的 1 个单点时序抖动项 `chat_cubit_rewind_fork_fix_test.dart` 的限定非回归认定见 §17.8 的 `SDD-1B2-RULING-01`；1B-3 若复现须重新确认并单独裁定，不得沿用豁免。

- **1B-2 gate status：1B-2 交付完成（交付物全部通过；全量 suite 的唯一 1 个具名失败按 §17.8 的 `SDD-1B2-RULING-01` 认定为非回归、不阻断）；1B-3 入口满足，但 1B-3 开始时必须重新确认全量 suite。**

### 17.8 Controller 裁决：1B-2 全量 suite 时序抖动的限定非回归认定

- 裁决编号：`SDD-1B2-RULING-01`；日期：2026-11-10；裁决者：controller（用户已明确授权「你决定吧，按最好的架构和可扩展性来」）。
- 背景：§17.5 记录全量 `dart run tool/run_tests.dart` 退出 1、`+12328 ~2 -1`，唯一失败 `client/test/cubits/chat_cubit_rewind_fork_fix_test.dart:264`（`personal PTY stop disconnects resumeSession and waits until it exits`，`Expected: <1>` / `Actual: <0>`，位于 `await Future.delayed(const Duration(milliseconds: 80))` 之后的时序断言）。
- 冲突文本：Global Constraints「完成前：`flutter analyze --no-fatal-infos --no-fatal-warnings && dart run tool/run_tests.dart`」；Task 5 Step 4 的 BLOCKED 规则；§15.7/§16.7 的豁免均**仅限其具名失败**，本条失败不在其中。
- 事实：全量 suite 退出码 1，12328 通过、2 跳过、1 失败。
- 裁决：对上述 **1 个具名、既有且与 1B-2 无关** 的失败，认定为**环境/并发时序噪声、非 1B-2 代码回归**；不修、不重跑全量、不改任何产品代码/测试。
- 理由（controller 独立核实）：
  1. `git log 5e96b8d66..HEAD -- client/test/cubits/chat_cubit_rewind_fork_fix_test.dart` 无输出，1B-2 的 4 个实现提交（`3686da386`、`a69549319`、`55f3334f0`、`25364f562`）未改动该文件。
  2. 该文件对 `teampilot_agent*` / `NativeCommandCapability` / `CliCapability` / `AgentCapability` 的引用数为 0。
  3. 该文件在 `main` 上存在（既有 app 测试）。
  4. 该失败单独运行 `RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart test/cubits/chat_cubit_rewind_fork_fix_test.dart` 两次均 `+12: All tests passed!`；controller 独立复跑亦 `+12: All tests passed!`。失败点是 80ms 定时窗口内的 `disconnectCalls` 计数时序断言，全量并发负载下调度延迟导致未追上，属并发时序抖动。
  5. 1B-2 触及的全部文件（`cli_capability.dart`、`native_command_capability.dart`（api 与 app facade）、`ClaudeAgentDefinition` / `native_commands.dart`、以及 4 个新增/修改测试）在本次全量 suite 中 0 失败。
- 认定范围：**仅**上述 1 个具名失败；「全量 suite 必须绿」的 invariant 对 1B-3 及其后所有工作继续有效，**1B-3 启动时须在当时主干基准上重新确认全量 suite 状态**。
- **1B-2 gate status：1B-2 交付完成（交付物全部通过；全量 suite 的唯一 1 个具名失败按 `SDD-1B2-RULING-01` 认定为非回归、不阻断）；1B-3 入口满足，但 1B-3 开始时必须重新确认全量 suite。**

## 18. 1B-3 完成记录（共享纯 Dart 契约批量下沉）

**日期**：2026-11-10。**检查点**：1B-3「共享纯 Dart 契约批量下沉」。spec §17.7 把「1B-3 入口」定义为三件事（①其余纯 Dart capability 按 1B-2 模板批量迁移、②8 组端口按实际调用点 TDD 增量扩展、③app 侧在 `CliBootstrap` 构造 `AgentContext` 时注入 8 组端口实现）；本检查点经实测复核后把范围收敛为「共享纯 Dart 契约批量下沉」并正式修订 §17.7 的 ②③（裁决 `SDD-1B3-DEFERRAL-01`，见 §18.7；§17.7 原文保留不改以存历史）。本记录是 1B-4 入口的事实源。

**环境口径**：本机 `PUB_HOSTED_URL=pub.dev`，而仓库提交的锁文件解析源为 `pub.flutter-io.cn`（既有 lockfile-host 条件）。所有 `dart run tool/run_tests.dart` 均以 `RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1` 前缀执行；`flutter pub get` / `dart run build_runner build` 会改写锁文件，验收过程中被临时改写的 `client/pubspec.lock` 与 4 个包级 `pubspec.lock` 均已 `git restore` 还原，未提交任何锁文件或 `build/`，且未改动 `client/pubspec.lock` 内容。

### 18.1 实现提交（5 个）

| # | 提交 | 标题 | 范围 |
|---|------|------|------|
| 1 | `e3f087a76` | `feat(agents): move CliTransportCapability contract into agent api` | `CliTransportCapability`（值对象 + `enum CliTransport`）迁入 `teampilot-agent-api` + barrel export + api 契约测试；app `registry/capabilities/cli_transport_capability.dart` 改 re-export facade |
| 2 | `4a04a5f90` | `feat(agents): move TeamBehaviorCapability contract into agent api` | `TeamBehaviorCapability`（interface + `enum MemberAgentPresetStyle`）迁入 api + barrel export + api 契约测试；app `team_behavior_capability.dart` 改 re-export facade |
| 3 | `6c671cf08` | `feat(common): move claude-family shared hook engines into common` | `GeneratedScript` 与 `mergeHooksInto` 迁入 `teampilot-common/src/claude_family/` + barrel 2 行 export + common 契约测试；app `hook_registry.dart` / `claude_family_hook_registry.dart` 改 re-export facade |
| 4 | `601531194` | `feat(agents): register value-object CliTransportCapability on claude definition` | 值对象形态 `CliTransportCapability` 注册进 `ClaudeAgentDefinition.capabilities` + 端到端 `AgentRegistry.capability<T>` 查询测试（`agent_registration_test.dart` +1 用例） |

本「§18 完成记录」提交（`docs: record 1B-3 shared-contract slice and 1B-4 entry`，含门禁测试 `agent_boundary_test.dart` +1 用例）为第 5 个提交。本任务不新增产品代码。

### 18.2 Step 1 门禁增强（common 包不得 import app）

`client/packages/teampilot-agents/teampilot-agents-bundle/test/agent_boundary_test.dart` 的 `main()` 追加第 6 个测试 `teampilot-common never imports the app package`：复用既有 `dartFilesUnder` 与 `commonLib`（`Directory('../../teampilot-common/lib')`），遍历 `common/lib` 下全部 dart 文件，断言无 `(?:import|export)\s+['"]package:teampilot/`（与 1B-2 的 api 门禁对称）。命令 `cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agents-bundle` 退出 0，`+8: All tests passed!`（bundle 包既有 7 个用例 + 新增 1 = 8）。Task 3 新增的 common `src/claude_family/*.dart` 零 import、common 既有 `agent_id.dart` / `models/*.dart` 亦不 import app，门禁成立。该断言对后续所有 common 下沉持续生效。

### 18.3 Step 2 内层全量验证（6 个命令，退出码均为 0）

| 命令（均以 `cd client` 起，表中省略 `RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1` 前缀） | 退出码 | 关键输出 |
|------|--------|----------|
| `flutter pub get && flutter analyze --no-fatal-infos --no-fatal-warnings` | 0 / 0 | `pub get` 退出 0；`flutter analyze` 退出 0，`62 issues found. (ran in 18.6s)`：`error •` 计数 **0**，为既有 62 条非致命 info/warning 基线 |
| `dart run tool/run_tests.dart --package packages/teampilot-common` | 0 | `+12: All tests passed!` |
| `dart run tool/run_tests.dart --package packages/teampilot-agent-api` | 0 | `+18: All tests passed!` |
| `dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agent-claude` | 0 | `+2: All tests passed!` |
| `dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agents-bundle` | 0 | `+8: All tests passed!` |
| `dart run tool/run_tests.dart test/services/cli/cli_capability_test.dart test/services/cli/agent_registration_test.dart` | 0 | `+5: All tests passed!`；单跑确认 `cli_capability_test.dart` `+1`、`agent_registration_test.dart` `+4` |

4 包计数：**common 12 / api 18 / claude 2 / bundle 8**（合计 40）。app 两测试计数：**cli_capability 1、agent_registration 4**。相较 1B-2（common 9 / api 12 / claude 2 / bundle 7、app 1+3），增量来自 Task 1/2 各 +3 api 契约用例、Task 3 +3 common 契约用例、Task 4 +1 app 端到端用例、Task 5 +1 bundle 门禁用例；claude 2 不变（Task 4 在既有 test 内加断言、不增 test）。

### 18.4 Step 3 生成物确定性

`cd client/packages/teampilot-agents/teampilot-agents-bundle && flutter pub get && dart run build_runner build`（不带 `--delete-conflicting-outputs`）：`flutter pub get` 退出 0、`dart run build_runner build` 退出 0，输出 `Built with build_runner/aot in 51s; wrote 1 output.`。从 worktree 根 `git diff --exit-code -- client/packages/teampilot-agents/teampilot-agents-bundle/lib/register_all.g.dart` **退出 0**：`register_all.g.dart` 内容 unchanged，仍为 `import 'package:teampilot_common/teampilot_common.dart' as common;`、`registry.defaultId = const common.AgentId('claude');`、`registry.register(a0.ClaudeAgentDefinition(context));`。`ClaudeAgentDefinition` 的类名 / 单参构造 / 注解在 Task 4 未变，无生成物漂移。build_runner 临时改写的 bundle `pubspec.lock` 已 `git restore`。

### 18.5 Step 4 全量 suite 结果（如实记录）

命令 `cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart > /tmp/1b3-full-suite.log 2>&1; echo EXIT=$?`，后台运行至真实退出（进程 19m18s，runner 计时 `18:42`），日志 `/tmp/1b3-full-suite.log`。

- **退出码 1**；末行 `18:42 +12328 ~2 -1: Some tests failed.`（**12328 通过、2 跳过、1 失败**）。
- 唯一失败（逐字）：
  - `12:49 +9948 ~2 -1: loading /home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a/client/test/app/provider_vault_link_test.dart [E]`
  - `  Failed to load "/home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a/client/test/app/provider_vault_link_test.dart": Shell subprocess cleanly reported an error. Check the logs above for an error message.`
  - 紧邻的 shell 日志：`Shell: [ERROR:flutter/shell/testing/tester_main.cc(622)] Unhandled exception` / `Shell: Exception: HttpException: Connection closed before full header was received, uri = http://127.0.0.1:35039` / `Shell: Stack trace: `。
- 分类（**本检查点独立、新鲜的判定**，不沿用 §17.8 的 `SDD-1B2-RULING-01`）：该失败是单条 `loading ...` 加载期并发 / build-cache 抖动 —— Flutter test shell 子进程在加载阶段因本地回环 HTTP 连接被关闭而退出，属 §15.8 / §16.7 / §17.8 既定的「已知环境噪声」类别，并非断言失败。
- 单跑确认（2 次，均指向该单文件 `test/app/provider_vault_link_test.dart`）：两次均退出 **0**、`00:00 +2: All tests passed!`。
- 非回归证据：`git log fd6b64469..HEAD -- client/test/app/provider_vault_link_test.dart` 无输出（1B-3 的 4 个实现提交未改动该文件）；该文件对 `teampilot_agent*` / `registerAllAgents` / `CliTransportCapability` / `TeamBehaviorCapability` / `GeneratedScript` / `mergeHooksInto` / `ClaudeAgentDefinition` / `capability<` 的引用数为 **0**；全量 suite 中 `[E]` 标记共 **1** 处；1B-3 触及的全部测试文件（`cli_transport_capability_test.dart`、`team_behavior_capability_test.dart`、`claude_family_shared_test.dart`、`claude_agent_definition_test.dart`、`agent_registration_test.dart`、`agent_boundary_test.dart`）在该次 suite 中 **0 失败**。
- 结论：该抖动按 §15.8 / §16.7 / §17.8 既定噪声规则以单跑确认如实记录为 **非 1B-3 代码回归**；不修任何产品代码 / 测试，不重跑全量 suite。本节**不授予任何全量 suite 失败豁免**：`SDD-1B2-RULING-01` 的豁免仅限其具名的 1 个 1B-2 失败、不在 1B-3 沿用；1B-3 未新增任何自己的 suite 失败裁决。1B-4 启动时须按 §16.7 / §17.8 在当时主干重新确认全量 suite 状态（见 §18.9）。

### 18.6 设计裁决记录

1. **4 个全纯契约按 §5.1 / §5.2 分流**：`cli_transport_capability`（`final class CliTransportCapability` 值对象 + `enum CliTransport`，10 个 CLI 各自 `const` 构造）与 `team_behavior_capability`（`abstract interface TeamBehaviorCapability` + `enum MemberAgentPresetStyle`）进 `teampilot-agent-api`；`hook_registry`（`GeneratedScript` 数据类）与 `claude_family_hook_registry`（`mergeHooksInto` 纯函数）按 §5.1 点名的「跨 CLI 共享实现下沉到 common 的 `claude_family/` 一类共享目录」进 `teampilot-common/src/claude_family/`。**实测排除**：`registry/capabilities/` 32 文件里「自身不 import app 类型」的 6 项中，`native_command_capability.dart` 已在 1B-2 迁完；`acp_settings_capability.dart` 传递闭包牵出 **11 个 app 依赖**（`AcpAdapterInstaller` → `installer_types.dart` → `ssh_profile.dart` 等）而排除；`plugin_manifest_paths.dart` 带 `package:flutter/foundation.dart`（归 §17.6⑤ / 1B-4）。剩余 **4 个传递闭包全纯、零 Flutter** 的契约即本检查点下沉对象。
2. **逐形态注册条件（§17.7① 的「每能力 5 步模板」不能机械套）**：仅 `CliTransportCapability`（值对象形态、无独立实现类）可进 `ClaudeAgentDefinition.capabilities` 并被 `AgentRegistry.capability<T>` 查询（Task 4，与 1B-2 的 interface 形态能力并列，共同证明该查询对两种能力形态成立）；`TeamBehaviorCapability` 的实现（如 `ClaudeTeamBehavior`）同时 `implements CliLaunchArgProvider`、依赖 `CliLaunchContext` / `TeamMemberNaming` / `TeamMode` 等 app 类型，故接口 + enum 进 api、实现留 app、不注册 definition；两个共享引擎（`GeneratedScript` / `mergeHooksInto`）不是能力契约、不注册 definition。本检查点验证的是「**批量下沉 + facade 批量兼容 + 逐形态注册**」，而非 5 步模板的机械复制。
3. **typedef 桥接（§17.6①）在批量下的验证**：4 个 re-export facade 使 10 个 CLI + `built_in_cli_tools.dart` / `cli_tool_registry.dart` / `pages/` 的全部引用零改动；api 内能力 `implements AgentCapability` 后经 `typedef CliCapability = AgentCapability` 仍满足 `Iterable<CliCapability>`，全仓调用点零改动编译。
4. **app 侧 `services/cli/claude/` 下现有文件零改动、不引入 app → agent 依赖（§17.6③ 沿用）**：1B-3 的 16 个实现改动文件无一个位于 `services/cli/claude/`；`client/lib` 对 `package:teampilot_agent_claude/` 的 import 计数为 **0**。4 个 facade 只 `export 'package:teampilot_agent_api/...'` / `export 'package:teampilot_common/...'`（允许的 app → api/common 方向），既有 import 站点全部经 facade 命中，依赖方向 §4.2 保持单向。

### 18.7 `SDD-1B3-DEFERRAL-01`：§17.7②③ 的正式 defer 裁决

- 裁决编号：`SDD-1B3-DEFERRAL-01`；日期：2026-11-10；裁决者：controller（用户已授权「按最好的架构和可扩展性来」）。
- 性质：**计划阶段的架构范围裁定**，明确 §17.7②「8 组端口按实际调用点 TDD 增量扩展」与 §17.7③「app 侧在 `CliBootstrap` 构造 `AgentContext` 时注入 8 组端口实现」**不在 1B-3 范围、非遗漏、defer（写实）到 1B-4**；1B-3 期间 `AgentPorts` **未新增 / 改动任何方法签名**（§17.6④ 沿用）。

为何 ②③ 在本检查点无法确定 / 写实（实测证据，裁决正文逐字转录自本计划 Scope Check）：

1. **端口是零消费占位 stub**：`AgentPorts` 的 8 组接口（`AgentStorage`/`AgentFileSystem`/`AgentProcessRunner`/`AgentModelCatalog`/`AgentAcpRuntime`/`AgentHookRuntime`/`AgentLocalization`/`AgentLogger`）是 1B-1 为让 `AgentContext._validate` 通过的占位。实测 `client/lib` 内 `implements Agent*`（这 8 个）为 **0**、`AgentContext(`/`AgentPorts(` 构造点为 **0**、`registerAllAgents` 在 app 生产代码调用点为 **0**（仅 `client/test/services/cli/agent_registration_test.dart` 与 claude 包测试调用）；`cli_bootstrap.dart` 不 import 任何 `Agent*`、不构造 `AgentContext`。app 运行时仍全走老 `CliToolRegistry`/`ClaudeCliTool`。→ 此刻写 8 组 app 侧端口实现并注入 = 无任何消费者的死代码，且 `CliBootstrap`/`built_in_cli_tools.dart`/`app_shell.dart` 是 1B-1/1B-2 明令禁改文件（§9 把 app_shell 接线归 1B-4）。
2. **端口签名是 §5.3 开放设计，前置未完成**：1B-1（§16.7）、1B-2（§17.6④）两次裁决确立「不臆测签名、按实际调用点 TDD 增量」。「按调用点 TDD」的**前提是存在零耦合端口消费者**：实测消费宿主服务的 claude 能力接口（`mcp_capability`/`plugin_capability`/`cli_executable_capability`/`cli_session_capability`/`prompt_capability`…）全部 APP 耦合、且依赖带 `flutter/foundation.dart`/`CliTool` 纠缠的 model（`mcp_server_spec.dart` 等），后者由 §17.6⑤ 明确归 1B-4 下沉。前置未完成 → 本检查点写实不了端口 TDD。
3. **占位签名与真实 app 服务不符，锁死即错**：`AgentFileSystem.read(String)` 同步返回 `String`，真实 `Filesystem.listDir(String)` 是 `Future<List<FsDirEntry>>`；`AgentLocalization.label(String key)` 与强类型 `AppLocalizations` getter 不同形。这正印证 1B-1「不臆测签名」裁决——若在 1B-3 定稿会把错误签名写进契约层。

**本裁决不是「全量 suite 失败的非回归豁免」**：§18.5 的 Step 4 结果一律按 §15.8 / §16.7 / §17.8 规则如实记录（退出码、通过/跳过/失败计数、抖动与单跑确认），`SDD-1B3-DEFERRAL-01` 不授予、也不扩大为任何 suite 失败豁免；`SDD-1B2-RULING-01` 的豁免仅限其具名的 1 个 1B-2 失败、在 1B-3 不得沿用。若全量 suite 出现需 controller 单独裁决的失败，须 report `BLOCKED` 上报，执行者不得在 §18 自行授予任何 suite 失败豁免。

### 18.8 1B-4 精确入口（写实、非占位）

- (a) **前置**：带 `foundation` / `CliTool` 纠缠的 model 下沉（§17.6⑤，用 `package:meta` / `package:collection` 等价物剥离 Flutter、随 `CliTool → AgentId` 身份策略处理 `CliTool`），使 mcp / plugin / executable / session 等消费宿主服务的能力接口可纯 Dart 化。
- (b) **逐文件读 claude 50 文件真实调用点**，先写失败测试再补 `AgentPorts` 方法，按 8 组分批 TDD 长出**真实**端口签名（替换 1B-1 的占位 stub）；不自上而下预设签名。
- (c) **app 侧提供 8 组端口实现**，在 `CliBootstrap` / `app_shell.dart` 接线构造 `AgentContext` 并注入，打通生产 `registerAllAgents` 链路（当前 app 生产代码零调用）。
- (d) **3 个 Flutter UI → `AgentUiFactory`**、`CliTool → AgentId` 身份策略、8 旧 CLI legacy adapter 进同一 `AgentRegistry`、过渡 facade 清理、arb 补键、全量测试。
- (e) **1B-4 启动时按 §16.7 / §17.8 在当前主干重新确认全量 suite**；`SDD-1B2-RULING-01` 与任何 1B-3 裁决的豁免仅限其具名失败、不得沿用；新的 suite 失败须单独裁定。

### 18.9 1B-3 gate status

交付物（Step 1 门禁、Step 2 内层 6 命令、Step 3 生成物确定性）全部通过；Step 4 全量 suite 结果（退出码 1、12328 通过 / 2 跳过 / 1 失败、单条 `loading` 并发抖动经 2 次单跑确认为非回归、1B-3 触及文件 0 失败）已如实记录于 §18.5，未沿用 `SDD-1B2-RULING-01`、未自授任何 suite 失败豁免。

**1B-3 交付完成，1B-4 入口满足；1B-4 开始时必须重新确认全量 suite。**

## 19. 1B-4 完成记录（D2 端口倒置打通 + foundation model 下沉）

**日期**：2026-11-10。**检查点**：1B-4「D2 端口倒置 + foundation model 下沉」。本记录是 1B-4 交付与后续检查点入口的事实源。

**环境口径**：本机 `PUB_HOSTED_URL=pub.dev`，仓库提交的锁文件解析源为 `pub.flutter-io.cn`（既有 lockfile-host 条件）。所有 `dart run tool/run_tests.dart` 均以 `RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1` 前缀执行；`flutter pub get` / `dart run build_runner build` / 包级 `--package` 的 pub-get 会临时改写锁文件，验收过程中被改写的 `client/pubspec.lock` 与各包 `pubspec.lock` 均已 `git restore` 还原，未提交任何锁文件或 `build/`，未改动 `client/pubspec.lock` 内容。全程未直接调用 `flutter test`。

### 19.1 日期与提交（共 8 个）

| # | 提交 | 标题 | 性质 |
|---|------|------|------|
| 1 | `5a96d5d1d` | `feat(common): move LaunchSecurityPolicy model into common (strip foundation)` | Task 1 实现 |
| 2 | `bfa3af9c4` | `feat(common): move McpServerSpec model into common (strip foundation)` | Task 2 实现 |
| 3 | `0dea3459a` | `feat(api): grow real AgentFileSystem port signature from claude roster calls` | Task 3 实现 |
| 4 | `e7eeb8041` | `feat(claude): implement RosterActivityCapability via AgentFileSystem port` | Task 4 实现 |
| 5 | `0bb731c03` | `feat(app): add AppAgentFileSystem port adapter and D2 end-to-end contract test` | Task 5 实现 |
| 6 | `e181ae9bb` | `docs(1b-4 plan): drop invalid hashCode round-trip assertion, document pre-existing ==/hashCode defect as deferred` | controller 计划修订（Task 2 简报 hashCode 自相矛盾修正） |
| 7 | `222a10aa7` | `docs(1b-4 plan): harden common pure-Dart gate (doc-comment false positive), add gate as 1a` | controller 计划修订（Task 6 验收期门禁假阳性裁决） |

本「§19 完成记录」提交（`docs: record 1B-4 D2 port inverted slice and re-scope remaining 1B`，含 `agent_boundary_test.dart` 的门禁硬化 1a + 新增门禁 1b）为**第 8 个**提交。本检查点**交付相关提交**共 **8 个**（不含 2 个计划撰写提交 `4b21fdcf5` / `7272c7ad1`；完整 git 范围 `6ea81cdef..HEAD` 为 10 个提交）：5 个实现提交 + 2 个 controller 计划修订提交 + 本 §19 提交；不是「5 个实现 + 本提交作为第 6 个」。本任务不新增产品代码，仅硬化/新增 2 个门禁 test、跑验收、记录本节。

### 19.2 Step 1–3 验证命令、退出码与计数（均为 0，全部 `All tests passed!`）

| 命令（均以 `cd client` 起，`run_tests.dart` 均带 `RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1` 前缀） | 退出码 | 关键输出 |
|------|--------|----------|
| `flutter pub get` | 0 | `Changed 215 dependencies!`（随后 `git restore client/pubspec.lock`） |
| `flutter analyze --no-fatal-infos --no-fatal-warnings` | 0 | `62 issues found. (ran in 12.2s)`；`error •` 计数 **0**，为既有 62 条非致命 info/warning 基线 |
| `dart run tool/run_tests.dart --package packages/teampilot-common` | 0 | `+20: All tests passed!` |
| `dart run tool/run_tests.dart --package packages/teampilot-agent-api` | 0 | `+20: All tests passed!` |
| `dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agent-claude` | 0 | `+5: All tests passed!` |
| `dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agents-bundle` | 0 | `+9: All tests passed!` |
| `dart run tool/run_tests.dart test/services/cli/cli_capability_test.dart test/services/cli/agent_registration_test.dart test/services/cli/app_agent_file_system_test.dart` | 0 | `+8: All tests passed!` |
| Step 1（门禁 bundle 单跑）`dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agents-bundle` | 0 | `+9: All tests passed!`（`'teampilot-common is pure Dart'` 与新增 `'agent packages never import the app-side port adapter'` 均通过，`[E]` 0 处） |

4 包计数（**实测**）：common **20** / api **20** / claude **5** / bundle **9**（合计 54）。bundle 包 9 个 test = `agent_boundary_test.dart` **7**（6 既有 + 新增 1 `agent packages never import the app-side port adapter`）+ `agent_manifest_consistency_test.dart` **2**。app 三测试计数（**实测**）：`cli_capability` **1** + `agent_registration` **5** + `app_agent_file_system` **2** = **8**。Step 1/Step 2 的 bundle 命令在 controller 依 §19.3 第 6 条硬化门禁（1a）后重跑，为上述全绿结果；硬化前该命令曾确定性失败（假阳性，非并发抖动），其经过与裁决如实记录于 §19.3 第 6 条，不作为 suite 失败豁免。

**生成物确定性（Step 3）**：`cd client/packages/teampilot-agents/teampilot-agents-bundle && flutter pub get && dart run build_runner build`（不带 `--delete-conflicting-outputs`）：`flutter pub get` 退出 0、`dart run build_runner build` 退出 0（`Built with build_runner/aot in 29s; wrote 1 output.`）。从 worktree 根 `git diff --exit-code -- client/packages/teampilot-agents/teampilot-agents-bundle/lib/register_all.g.dart` **退出 0**：`register_all.g.dart` 内容 unchanged，sha256 `e5777f2bf5034d08ca83b87aa785a58cae05670cafd07cb400b63735a634f985`，仍为 `import 'package:teampilot_common/teampilot_common.dart' as common;`、`registry.defaultId = const common.AgentId('claude');`、`registry.register(a0.ClaudeAgentDefinition(context));`。`ClaudeAgentDefinition` 类名 / 单参构造 / `@TeampilotAgent` 注解未变（仅 `capabilities` getter 体变化），无生成物漂移。build_runner 临时改写的 bundle `pubspec.lock` 已 `git restore`。Step 1a 仅触及门禁 test、不触及产品代码，故 Step 3 / Step 4 复用 1a 前已完成的验收结果，仅以 `git diff --exit-code` 廉价复核（退出 0、sha256 不变）。

**全量 suite 结果（Step 4，如实记录）**：命令 `cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart > /tmp/1b4-full-suite.log 2>&1; echo EXIT=$?`，后台运行至真实退出（runner 计时 `14:26`），日志 `/tmp/1b4-full-suite.log`。**退出码 0**；末行 `14:26 +12333 ~2: All tests passed!`（**12333 通过、2 跳过、0 失败**）。`[E]` 标记 **0** 处、`Some tests failed` **0** 处；无 `loading ...` 加载抖动、无 loopback `Address already in use`、无 80ms 时序窗口失败（`chat_cubit_rewind_fork_fix_test.dart:264` 未复现）——本次全绿，**无需单跑确认**，未修任何产品代码 / 测试。`run_tests.dart` 不带 `--package` 时跑 `client/test/`（`flutter test --exclude-tags integration --concurrency=4`），不含 `client/packages/*/test/`，故 bundle 包门禁不在全量 suite 内；全量 suite 内 1B-4 触及的 app 侧测试 0 失败。未沿用 `SDD-1B2-RULING-01`（§17.8）、`SDD-1B3-DEFERRAL-01`（§18.7）；本检查点**未自授任何全量 suite 失败豁免**，1B-4 的全量 suite 是在当前主干上重新确认的，结果为全绿。

### 19.3 设计裁决记录

1. **D2 端口倒置第一次写实**：连续四次检查点（1A/1B-1/1B-2/1B-3）defer 端口后，本检查点第一次验证「agent 包能力 → api 端口 → app 实现 → 注入 → 契约测试」机制。前几次 defer 的理由里混入了「1B 本来就不该做的生产接线」——§9 把 8 旧 CLI 保持现状、§1 非目标明确不改运行时行为，`CliBootstrap` / `app_shell.dart` / `built_in_cli_tools.dart` 是 1B-1/1B-2 明令禁改文件，把「写实端口机制」与「生产接线」一并 defer 是过度收敛。1B-4 把二者切开：机制通过测试链路 `AgentContext(ports: _allPorts)` 写实即可——注入真实 `AgentFileSystem` 端口、经 `registerAllAgents` / `ClaudeAgentDefinition.capabilities` 消费、`registry.capability<RosterActivityCapability>()` 查询全部落在 `client/test/services/cli/` 与 claude 包测试内；实测 app 生产代码 `AgentContext(` / `AgentPorts(` / `registerAllAgents` 调用点为 **0**（§18.7），旧 `CliToolRegistry` / `ClaudeCliTool` 生产路径零改动，故不改运行时行为（§9 / §1 非目标）。
2. **端口签名从真实调用点长出**：`AgentFileSystem` 占位签名（1B-1 同步 `exists/read/write/list(String)`）按 `roster_activity_source.dart` 的 3 个真实调用（`pathContext.join` / `stat` / `readString`）逐字替换成 `joinAll(Iterable<String>)` / `Future<AgentFileStat> stat(String)` / `Future<String?> readString(String)`；`AgentFileStat { bool exists; DateTime? mtime; }` 是 `FsStat.exists` / `FsStat.mtime` 的纯 Dart 投影。其余 7 组端口（`AgentStorage` / `AgentProcessRunner` / `AgentModelCatalog` / `AgentAcpRuntime` / `AgentHookRuntime` / `AgentLocalization` / `AgentLogger`）**不自上而下预设签名**（§5.3 开放设计 / §18.8(b)），仍按各自真实调用点 TDD 增量长出。
3. **foundation 剥离下沉第一批**：`launch_security_policy.dart`（删 `@immutable`）、`mcp_server_spec.dart`（纯 Dart `_listEquals` / `_mapEquals` 等价物，零第三方依赖）下沉 `teampilot-common` + app 侧 re-export facade（10 / 22 引用零改动），§17.6⑤ 首次落地。**为何不是全仓批量（实测数据）**：全仓 119 个 model，其中 83 个可纯 Dart 下沉但多数与本次能力链路无关；能力接口引用 12 个；`plugin.dart` 的传递闭包带 `crypto` / `equatable` 等第三方依赖，归后续单独分层决策；7 个纠缠 `CliTool` 的 model 随 `CliTool → AgentId` 身份策略处理。故本批只取与 D2 端口写实直接相关的 2 个。
4. **app 侧旧实现保留**：`services/cli/claude/roster_activity_source.dart` 保持原样（生产老链路），claude 包内另有一份 `ClaudeRosterActivityCapability`，两者共享同一 api 契约，由 Spec 10 收敛（§17.6③ 沿用）；app 不 import `package:teampilot_agent_claude/`（避免 app → agent 反向依赖，§1 依赖方向）。`ClaudeAgentDefinition.capabilities` 从 `const [...]` 改为普通 getter 以注入 `context.ports.fileSystem!`（`AgentContext._validate` 保证非 null），生成物不变（§19.2）。
5. **deferred 既有缺陷（非本检查点引入、不在本检查点修）**：`McpServerSpec._payloadHash` 沿用 app 原写法 `Object.hashAll(s.env.entries)` / `Object.hashAll(r.headers.entries)`，`MapEntry` 是 identity-based `==` / `hashCode`，与 `_payloadEquals` 里 key-by-key、不计顺序的 `_mapEquals` 存在潜在不自洽（`==` 为 true 的两个实例 `hashCode` 可能不同）。本检查点是 foundation 剥离 + byte-faithful 搬运（§1 非目标：不改变运行时行为），facade 后 22 引用零改动、`==` / `hashCode` 行为与 app 原文件一致，故不修。真修须让 map 哈希与 `_mapEquals` 一样不计顺序（简单 `.map((e) => Object.hash(e.key,e.value))` 仍 order-sensitive、不自洽），并评估 Set/Map 用法，属独立 scope，留后续检查点处理。此项如实记录、不掩盖。
6. **验收期门禁假阳性修正（Task 6 Step 1a，如实记录）**：bundle 包 `'teampilot-common is pure Dart'` 门禁原用 `source.contains('package:flutter/')` 朴素子串匹配，把 Task 2 下沉的 `mcp_server_spec.dart` 里 2 行 doc comment（`/// Pure-Dart equivalent of \`package:flutter/foundation.dart\` listEquals.` / `mapEquals.`）误判为 import——该文件零真实 import（仅文档字面量），失败确定性复现（非并发抖动），且自 Task 2 提交 `bfa3af9c4` 后潜伏（前 5 个 Task 只跑各包测试 + 静态 analyze，未跑 bundle 包的 boundary 门禁）。裁决：把过宽 matcher 精确化为与同文件其余 4 个门禁一致的 `RegExp(r"""(?:import|export)\s+['"]package:flutter/""")`，只匹配真实 import/export 语句、不改合法 doc comment、不放宽（未来真实 Flutter import / export 仍被挡），`common` 仍零真实 import。此为门禁精确化 / 假阳性修正，**不是全量 suite 失败豁免**：全量 suite 本身 EXIT=0 全绿，此失败是内层 bundle 包门禁 test，与 §15.8 / §16.7 / §17.8 噪声规则及 `SDD-1B2-RULING-01` / `SDD-1B3-DEFERRAL-01` 无关；本节不授予、不扩大任何 suite 失败豁免。
7. **capability-lifetime / dead-cache WATCH（后续检查点第一优先义务，如实记录）**：`ClaudeAgentDefinition.capabilities` 是非 const getter，`AgentRegistry.capability<T>()` 每次调用都重新枚举它 → 每次查询返回一个全新的 `ClaudeRosterActivityCapability`，其 `_cachePath` / `_cacheMtime` / `_cacheWorking` 为空。逐字移植的实例级 mtime cache 因此在 registry 路径上**永不命中**（每次查询都重读 `config.json`）。正确性不受影响（cache miss → 结果一致），运行时不变（生产 `registerAllAgents` 调用点 = 0），故**不是 1B-4 回归**——但该 cache 今天是 dead code，且若把此 getter 模式复制到其余 7 组端口 + 生产接线，会成为真实的热路径 I/O 问题。裁决 deferred：下一检查点必须在把 D2 扩展到其余 7 个端口之前，先定下 capability 生命周期模型（`capabilities` 用 `late final` memoize / 在 registry 层缓存 / 把缓存移到宿主 port 层 / 删除 dead cache）。此为 WATCH / 义务，不是现在要修的缺陷；其优先级见 §19.5(a0)。

### 19.4 §9 / §18.8 口径的正式修订（`SDD-1B4-SCOPE-01`）

- 裁决编号：`SDD-1B4-SCOPE-01`；日期：2026-11-10；裁决者：controller（用户已授权「按最好的架构和可扩展性来」）。
- §18.8(d) 把 `CliTool → AgentId` 身份迁移、8 旧 CLI legacy adapter、过渡 facade 清理写进 1B-4，与 §9 / §3 D4/D5（这些归 **Spec 10**）冲突；实测 `CliTool` 在 **409 文件**（§9 估计 271）、19 个 `Map<CliTool,…>` 静态表、19 处 `CliTool.values`——这是 Spec 10 级工程，正式归还 Spec 10，1B-4 及后续 1B 检查点不碰。
- §17.6⑤ 估「7 个带 foundation model」，实测 §5.1 点名的 9 个里 3 个已 1B-1 下沉、2 个本计划下沉、1 个（`plugin.dart`）带传递闭包 + 第三方依赖归后续、3 个纠缠 `CliTool` 随身份策略；全仓带 foundation 的 model 是 **70 个**（非 7）。
- §18.8(b)/(c) 的「8 组端口 TDD + app 侧实现 + `CliBootstrap` / `app_shell` 接线」：本计划写实**第一组**（`AgentFileSystem`）的签名、消费者、app adapter、注入测试；其余 7 组仍须按各自真实调用点 TDD 增量，生产接线（当前 `registerAllAgents` app 生产零调用、`app_shell.dart` 不 import bundle、`CliBootstrap` 不构造 `AgentContext`）归后续检查点，非遗漏。
- 明确 1B 实际是「检查点序列」，1B-4 不是 1B 收尾；`SDD-1B4-SCOPE-01` 是**计划阶段的架构范围裁定**，不是全量 suite 失败豁免，不授予、也不扩大为任何 suite 失败豁免；Step 4 结果按 §15.8 / §16.7 / §17.8 如实记录，需 controller 单独裁决时 report `BLOCKED`。
- **§18.8(a) 手段偏离（如实记录）**：§18.8(a) 建议用 `package:meta` / `package:collection` 等价物剥离 foundation，1B-4 依 `teampilot-common` 零 Flutter、零第三方依赖硬规则，刻意选用零依赖的纯 Dart 内联 helper（`_listEquals` / `_mapEquals`，见 §19.3#3），未引入任何第三方包——这是实现手段上的有意偏离，非口径冲突。

### 19.5 后续检查点精确入口（写实、非占位）

- (a0) **FIRST 两项 carry-forward 义务（优先于下列所有入口项）**：在把 `AgentPorts` 扩到第一组（`AgentFileSystem`）之外、或接通生产接线之前，(i) 先定下 capability 生命周期 / 缓存模型（§19.3#7：非 const `capabilities` getter 被 `capability<T>()` 每次重枚举，实例级 mtime cache 永不命中，须在 D2 扩展到其余 7 组端口前解决，避免热路径 I/O）；(ii) 在 `teampilot-common` 获得更多消费者之前，用不计顺序的可交换（commutative）map hash + Set/Map 用法审计修好 `McpServerSpec.hashCode`（§19.3#5 的 deferred 既有缺陷）。这两项是后续检查点的第一优先 carry-forward 义务。
- (a) **其余 7 组端口**：逐文件读 claude 真实调用点，先写失败测试再补 `AgentPorts` 方法，按组 TDD 长出真实签名（不自上而下预设）；`plugin.dart` 及传递闭包（`plugin_external_source.dart` / `catalog/catalog_types.dart` + `crypto` / `equatable` 分层决策）单独处理。
- (b) 纠缠 `CliTool` 的 7 个 model 与 `CliTool → AgentId` 身份策略、271 → 实测 409 文件、`decode` 去兜底、能力接口 `Agent*` 重命名 → **Spec 10**。
- (c) app 侧 `CliBootstrap` / `app_shell` 生产接线构造 `AgentContext` 并注入 8 组端口、打通生产 `registerAllAgents`；3 Flutter UI → `AgentUiFactory`；8 旧 CLI legacy adapter 进同一 `AgentRegistry`；过渡 facade 清理、arb 补键、全量测试。
- (d) 后续检查点启动时按 §16.7 / §17.8 在当前主干重新确认全量 suite；`SDD-1B2-RULING-01` / `SDD-1B3-DEFERRAL-01` / `SDD-1B4-SCOPE-01` 的豁免 / 范围仅限其具名对象、不得沿用。

可选测试加固（非阻断、"nice to have"）：用真实 `AppAgentFileSystem` 组合进 `registerAllAgents` 链路的集成测试（当前 e2e 注入 `_Stub`、adapter 另作单测）、distinct-instance 值相等断言、直接的 `_mapEquals` 顺序无关性断言，以及生命周期模型定下后的 cache 命中 / 失效测试。

### 19.6 1B-4 gate status

交付物（Step 1 门禁硬化 1a + 新增 1b、Step 2 内层 6 命令、Step 3 生成物确定性）全部通过，全量 suite（退出码 0、12333 通过 / 2 跳过 / 0 失败、无抖动、无需单跑确认）已如实记录于 §19.2；未沿用任何前序豁免、未自授任何 suite 失败豁免、未改产品代码。

**1B-4 交付完成（D2 端口倒置机制第一次写实、foundation model 下沉第一批落地）；后续检查点入口满足，开始时须重新确认全量 suite。**

## 20. 1B-5 完成记录（D2 扩展前置：capability 生命周期 + hashCode 真修）

**日期**：2026-11-11。**检查点**：1B-5「D2 扩展前置」。本记录是 1B-5 交付与 1B-6 入口的事实源，并正式修订 §19.5(a) 的端口 TDD 口径（`SDD-1B5-SCOPE-01`，见 §20.4）。

**环境口径**：本机 `PUB_HOSTED_URL=pub.dev`，仓库提交的锁文件解析源为 `pub.flutter-io.cn`（既有 lockfile-host 条件）。所有 `dart run tool/run_tests.dart` 均以 `RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1` 前缀执行；`flutter pub get` / `dart run build_runner build` 与包级 `--package` 的 pub-get 会临时改写锁文件，验收过程中被改写的 `client/pubspec.lock` 与 4 个包 `pubspec.lock`（common / api / claude / bundle）均已 `git restore` 还原，未提交任何锁文件或 `build/`，未改动 `client/pubspec.lock` 内容。全程未直接调用 `flutter test`。

### 20.1 日期与提交（共 3 个）

| # | 提交 | 标题 | 性质 |
|---|------|------|------|
| 1 | `8f6e6b0ca` | `feat(api): materialize registry capabilities once to keep stateful cache alive` | Task 1 实现（§19.5(a0)(i) capability 生命周期） |
| 2 | `739218760` | `fix(common): make McpServerSpec map hashing order-insensitive to match == semantics` | Task 2 实现（§19.5(a0)(ii) `hashCode` 真修） |

本「§20 完成记录」提交（`docs: record 1B-5 cache-lifetime model and hashCode fix; re-scope port TDD to capability migration`，仅改本 spec 文件）为**第 3 个**提交。本检查点**交付相关提交**共 **3 个**（不含计划撰写提交 `7aa140025`）：2 个实现提交 + 本 §20 提交；本任务不新增产品代码 / 测试，只跑验收、记录本节。

### 20.2 Step 1–3 验证命令、退出码与计数（均为 0，全部 `All tests passed!`）

| 命令（均以 `cd client` 起，`run_tests.dart` 均带 `RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1` 前缀） | 退出码 | 关键输出 |
|------|--------|----------|
| `flutter pub get` | 0 | `Changed 215 dependencies!`（随后 `git restore client/pubspec.lock`） |
| `flutter analyze --no-fatal-infos --no-fatal-warnings` | 0 | `62 issues found. (ran in 6.0s)`；`error •` 计数 **0**（info **51** + warning **11**），为既有 62 条非致命基线 |
| `dart run tool/run_tests.dart --package packages/teampilot-common` | 0 | `+22: All tests passed!` |
| `dart run tool/run_tests.dart --package packages/teampilot-agent-api` | 0 | `+21: All tests passed!` |
| `dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agent-claude` | 0 | `+5: All tests passed!` |
| `dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agents-bundle` | 0 | `+9: All tests passed!` |
| `dart run tool/run_tests.dart test/services/cli/cli_capability_test.dart test/services/cli/agent_registration_test.dart test/services/cli/app_agent_file_system_test.dart` | 0 | `+9: All tests passed!` |

4 包计数（**实测**）：common **22** / api **21** / claude **5** / bundle **9**（合计 57；1B-4 为 20/20/5/9=54，本检查点 +3 = Task 1 的 api +1 与 Task 2 的 common +2）。app 三测试计数（**实测**）：`cli_capability` **1** + `agent_registration` **6** + `app_agent_file_system` **2** = **9**（`agent_registration` 由 5 → 6，新增 `registry materialization keeps the roster mtime cache alive`）。

**生成物确定性（Step 2）**：`cd client/packages/teampilot-agents/teampilot-agents-bundle && flutter pub get && dart run build_runner build`（不带 `--delete-conflicting-outputs`）：`flutter pub get` 退出 0、`dart run build_runner build` 退出 0（`Built with build_runner/aot in 24s; wrote 1 output.`）。从 worktree 根 `git diff --exit-code -- client/packages/teampilot-agents/teampilot-agents-bundle/lib/register_all.g.dart` **退出 0**：内容 unchanged，sha256 `e5777f2bf5034d08ca83b87aa785a58cae05670cafd07cb400b63735a634f985`（与 §19.2 记录一致），仍为 `import 'package:teampilot_common/teampilot_common.dart' as common;`、`registry.defaultId = const common.AgentId('claude');`、`registry.register(a0.ClaudeAgentDefinition(context));`。Task 1 只改 `AgentRegistry` 实现（`register` 签名未变）、Task 2 只改 common model 内部哈希，均不触及 `ClaudeAgentDefinition` 的类名 / 单参构造 / `@TeampilotAgent` 注解，无生成物漂移。build_runner 临时改写的 bundle `pubspec.lock` 已 `git restore`。

**全量 suite 结果（Step 3，如实记录）**：命令 `cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart > /tmp/1b5-full-suite.log 2>&1; echo EXIT=$?`，后台运行至真实退出（runner 计时 `11:08`，墙钟 11m24s），日志 `/tmp/1b5-full-suite.log`。**退出码 0**；末行 `11:08 +12334 ~2: All tests passed!`（**12334 通过、2 跳过、0 失败**；较 1B-4 的 12333 多 1，即 Task 1 新增的 app 侧 `registry materialization keeps the roster mtime cache alive`）。`[E]` 标记 **0** 处、`Some tests failed` **0** 处、loopback `Address already in use` **0** 处、`chat_cubit_rewind_fork_fix_test.dart:264` 时序窗口未复现——本次全绿，**无需单跑确认**，未修任何产品代码 / 测试。1B-5 触及的文件（api `agent_registry.dart`、`agent_registry_test.dart`、common `mcp_server_spec.dart`、`mcp_server_spec_test.dart`、app `agent_registration_test.dart`）在全量 suite 中 0 失败。未沿用 `SDD-1B2-RULING-01`（§17.8）/ `SDD-1B3-DEFERRAL-01`（§18.7）/ `SDD-1B4-SCOPE-01`（§19.4）；本检查点**未自授任何全量 suite 失败豁免**。

### 20.3 设计裁决记录

1. **capability 生命周期 / 缓存模型（修好 §19.3#7 dead cache，§19.5(a0)(i)）**：`AgentRegistry.register` 在查重后、写 map 前执行 `final materialized = definition.capabilities.toList(growable: false);`，并把结果写入新增私有字段 `Map<AgentId, List<AgentCapability>> _capabilities`；`capability<T>(id)` 只遍历该快照，**永不重新枚举**非 const 的 `capabilities` getter。效果：有状态能力（`ClaudeRosterActivityCapability` 的 `_cachePath` / `_cacheMtime` / `_cacheWorking` 实例级 mtime cache）在多次查询间复用同一实例，缓存真正命中——api `agent_registry_test.dart` 以 enumerations 2 → 1 证明只枚举一次，app `agent_registration_test.dart` 的 `registry materialization keeps the roster mtime cache alive` 以 `readStringCount == 1` 证明第二次查询不再重读 `config.json`。**为何在 registry 层而非每个 definition 用 `late final` memoize**：registry 物化是机制层保证（任何新增 definition 无需记得自己 memoize），`late final` 是约定层、每个 definition 都得重复一遍；且前者不改 `AgentDefinition` 接口、不破既有 `same(cap)` 测试（同一 id 两次 `capability<T>()` 返回 `identical` 实例）。`register` 的顺序是「查重 → 物化 → 写 `_definitions` 与 `_capabilities`」，物化抛异常时不写任何 map，保持原子（不会留半份状态）。`tryGet` / `all` / `launchable` / `defaultId` / 异常语义均未变。该生命周期契约已写入 `AgentDefinition.capabilities` 的 doc comment：getter 仅在 register 时枚举一次、结果快照且不再刷新，实现须便宜、无 side-effect（构造时不触发 timer/subscription）、对 registry 生命周期稳定（能力集变化须重新注册）。
2. **`McpServerSpec.hashCode` 真修（§19.3#5 / §19.5(a0)(ii)）**：`_payloadHash` 的两个 map 分支从 `Object.hashAll(s.env.entries)` / `Object.hashAll(r.headers.entries)`（`MapEntry` 是 identity-based `==` / `hashCode`，且 `hashAll` 依赖插入顺序）改为 `Object.hashAllUnordered(entries.map((e) => Object.hash(e.key, e.value)))`，与不计顺序的 `_mapEquals` 自洽：`a == b ⇒ a.hashCode == b.hashCode`，内容不同则哈希不同。`args` 保持 `Object.hashAll`（保序，与 `_listEquals` 一致）。零新增 import（`Object.hashAllUnordered` 属 `dart:core`），common 仍零 Flutter、零第三方依赖。**审计结论**：全仓 `lib` / `test` / `packages` 对 `Set<McpServerSpec>` / `Map<McpServerSpec, …>` 的引用为 **0**，无任何对 `McpServerSpec` 的去重 / 集合键依赖（grep 实证）——故本修复是**契约正确性 + 预防**（避免 common 获得消费者后 hash 集合出现 equal-but-different-hash 缺陷），**不是修正在用行为**。`mcp_server_spec_test.dart` 新增 2 个测试：env map 顺序无关且 `==` 相等实例哈希相同、不同内容哈希不同；Remote headers 顺序无关。
3. **app 侧真身保持不动**：`client/lib/models/mcp_server_spec.dart` 仍是 1B-4 落的纯 re-export facade（`export 'package:teampilot_common/teampilot_common.dart' show McpServerSpec, StdioMcpServer, RemoteMcpServer;`），真身在 common。改 common 真身经 facade 对 app 侧 **22** 个 lib 引用文件生效，零调用点改动、零新增 import。

### 20.4 §19.5(a) 口径的正式修订（`SDD-1B5-SCOPE-01`）

- 裁决编号：`SDD-1B5-SCOPE-01`；日期：2026-11-11；裁决者：controller（用户已授权「按最好的架构和可扩展性来」）。
- 性质：**计划阶段的架构范围裁定**，修订 §19.5(a)「其余 7 组端口 TDD 增量」的执行前提与归属；**不是全量 suite 失败豁免**，不授予、也不扩大任何 suite 失败豁免。
- §19.5(a) 的「其余 7 组端口 TDD 增量」的真实前置是**能力迁入**。实测：`teampilot-agent-claude` 已迁入的能力实现仅 **2 个**（`native_commands.dart`、`roster_activity_capability.dart`，加上 `claude_agent_definition.dart` 共 4 个 lib 文件）；app 侧待迁能力 **24 个顶层条目 / 30 个 `.dart` 文件**（`capabilities/` 顶层 22 个 `.dart` + `history/`、`usage/` 2 子目录下另有 8 个 `.dart`），根目录另有 **12 项**（10 个 `.dart`：`claude_tool.dart`、`claude_bootstrap_entry.dart`、`provider_presets.dart` 与 `provider_presets_part1..4.dart`、`provider_persistence.dart`、`roster_activity_source.dart`、`team_roster_service.dart`，加 `capabilities/`、`provider/` 2 个子目录）。claude 包对其余端口的真实消费 ≈ 0：`processRunner` / `storage` / `logger` / `modelCatalog` / `acpRuntime` / `hookRuntime` / `localization` 在包内引用数均为 **0**，只有 `fileSystem` 1 处（`claude_agent_definition.dart:27` 注入 `ClaudeRosterActivityCapability`）；`AppLocalizations` 在 app 侧 claude 能力中仅 **1** 处（`capabilities/executable.dart:43`，属 Flutter UI，归 §18.8(c)）。真实消费点在**未迁入能力**里。
- 结论：端口签名不能孤立臆测（§5.3 开放设计 / §18.8(b)），端口扩展与能力迁入必须**成对进行**，归 1B-6 及后续「能力迁入」检查点。1B-5 只履行 §19.5(a0) 的两项 FIRST 义务（capability 生命周期模型 + `hashCode` 真修），不扩端口、不接生产接线。

### 20.5 后续检查点精确入口（写实、非占位）

- (a) **能力迁入（1B-6 主任务）**：按依赖画像分批把 24 项 app 侧 claude 能力迁入 `teampilot-agent-claude`，每迁一个消费宿主服务的能力时**同步** TDD 长出对应 `AgentPorts` 方法（端口与能力成对）。先做零 / 低 app 依赖的小能力：`acp_background_transcript.dart`（1 个 app 相对 import、18 行）、`prompt_launch.dart`（20 行）、`model_launch.dart`（25 行）、`session_selection_launch.dart`（27 行）、`workspace_base_info.dart`（34 行）——后 4 个各有 **0** 个 `package:teampilot/` app 依赖（仅 `services/cli/registry/` 内相对 import）。再做 `plugin.dart`（带传递闭包 + `crypto` / `equatable` 分层）与 filesystem 消费类（`mcp.dart` / `acp.dart` / `mcp_project_cleanup.dart`）。
- (b) `CliTool → AgentId` 身份策略、271 → 实测 409 文件、`decode` 去兜底、能力接口 `Agent*` 重命名 → **Spec 10**。
- (c) app 侧 `CliBootstrap` / `app_shell` 生产接线构造 `AgentContext` 并注入 8 组端口、打通生产 `registerAllAgents`；3 个 Flutter UI → `AgentUiFactory`；8 旧 CLI legacy adapter 进同一 `AgentRegistry`；过渡 facade 清理、arb 补键、全量测试。
- (d) 后续检查点启动时按 §16.7 / §17.8 在当前主干重新确认全量 suite；`SDD-1B2-RULING-01` / `SDD-1B3-DEFERRAL-01` / `SDD-1B4-SCOPE-01` / `SDD-1B5-SCOPE-01` 的豁免 / 范围仅限其具名对象、不得沿用。

### 20.6 1B-5 gate status

交付物（Step 1 内层 6 命令全绿、Step 2 生成物确定性、Step 3 全量 suite）全部通过，全量 suite（退出码 0、12334 通过 / 2 跳过 / 0 失败、无抖动、无需单跑确认）已如实记录于 §20.2；未沿用任何前序豁免、未自授任何 suite 失败豁免、未改产品代码 / 测试。

**1B-5 交付完成（capability 生命周期模型落地、`McpServerSpec.hashCode` 契约违反已真修）；D2 扩展前置满足，1B-6「能力迁入 + 端口同步」入口满足，开始时须重新确认全量 suite。**

## 21. 1B-6 完成记录（契约/数据/引擎重定位 + 文件系统端口写实）

**日期**：2026-11-12。**检查点**：1B-6「契约重定位 + 文件系统端口写实」。本记录是 1B-6 交付与 1B-7 入口的事实源；本节按实测填写，不留占位。

**环境口径**：本机 `PUB_HOSTED_URL=pub.dev`，仓库提交的锁文件解析源为 `pub.flutter-io.cn`（既有 lockfile-host 条件）。所有 `dart run tool/run_tests.dart` 均以 `RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1` 前缀执行；`flutter pub get` / `dart run build_runner build` 与包级 `--package` 的 pub-get 会临时改写锁文件，验收过程中被改写的 `client/pubspec.lock` 与 4 个包 `pubspec.lock`（common / api / claude / bundle）均已 `git restore` 还原，未提交任何锁文件或 `build/`。全程未直接调用 `flutter test`；内层 analyze 用 `flutter analyze --no-fatal-infos --no-fatal-warnings`。

### 21.1 日期与提交

本检查点交付主线共 **6 个提交**（5 个实现提交 + 本 §21 完成记录提交）：

| # | 提交 | 标题 | 性质 |
|---|------|------|------|
| 1 | `bb6b22807` | `refactor(common): sink agent_status data types into common with facades` | Task 1 实现（16 个 `agent_status` 数据文件下沉 common + app facade） |
| 2 | `18bfa9f20` | `refactor(common): sink claude-family and ai-history shared engines` | Task 2 实现（9 个共享引擎下沉 common） |
| 3 | `9d5dd6c3d` | `feat(api): realize AgentFileSystem from host call sites; Filesystem implements the port` | Task 3 实现（端口写实 + 删 `AppAgentFileSystem` adapter） |
| 4 | `44f385d50` | `feat(api): move history locator/cache-token engine behind the filesystem port` | Task 4 实现（3 个 history locator 文件迁入 api）；同任务 fix 轮 `86ca40dbb` `chore(api): drop unused ai_message_core dependency` |
| 5 | `cd412c88a` | `refactor(api): relocate terminal/chat/launch capability contracts into agent api` | Task 5 实现（10 个能力契约/值对象迁入 api）；同任务 fix 轮 `ceb97fde3` `fix(api): take @immutable from flutter/foundation instead of undeclared meta` |
| 6 | 本 §21 提交 | `docs: record 1B-6 contract relocation and filesystem port realization` | Task 6 §21 完成记录（仅门禁 test + 本节） |

与 §19.1 / §20.1 一致：第 6 行的记录提交在撰写 spec 时尚未产生，正文以标题标识，其 hash 在 Step 5 提交时产生并记入 `task-6-report.md`（不预填 hash）。`86ca40dbb` / `ceb97fde3` 是 Task 4 / Task 5 的 fix 轮修订，随其任务计入、不单列。**计划撰写提交单独列出、不计入交付**：`86f491c60` `docs: add Spec 1/1B-6 plan (contract relocation + filesystem port realization)`、`2dd5fa401` `docs(1b-6 plan): make Task 2 pubspec step verify-only after Task 1 added the dependency`、`c55f8d9b9` `docs(1b-6 plan): do not add ai_message_core to api until a moved engine imports it`、`dd1732d19` `docs(1b-6 plan): import @immutable from flutter/foundation in the api launch contract`。**Task 6 不新增任何产品代码或产品测试**——仅追加 1 个 common 依赖白名单门禁 test 与本节记录。

### 21.2 Step 1–3 验证（命令、退出码、计数，全部实测）

Step 1 门禁单跑、Step 2 生成物确定性、Step 3 全量 suite，以及内层 analyze：

| 命令（除注明外，均 `cd <worktree>/client` 且带 `RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1` 前缀） | 退出码 | 关键输出 |
|------|------|----------|
| `dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agents-bundle test/agent_boundary_test.dart` | 0 | `00:00 +8: All tests passed!`（8 个用例全绿，含新增 `'teampilot-common only imports in-repo pure-Dart packages'`；`[E]` 0 处） |
| `cd client/packages/teampilot-agents/teampilot-agents-bundle && flutter pub get` | 0 | `Got dependencies!` / `Changed 68 dependencies!`（随后 `git restore` bundle `pubspec.lock`） |
| `cd client/packages/teampilot-agents/teampilot-agents-bundle && dart run build_runner build` | 0 | `Built with build_runner/aot in 31s; wrote 1 output.`（不带 `--delete-conflicting-outputs`） |
| `git diff --exit-code -- client/packages/teampilot-agents/teampilot-agents-bundle/lib/register_all.g.dart` | 0 | 输出空，生成物 byte-identical unchanged |
| `sha256sum client/packages/teampilot-agents/teampilot-agents-bundle/lib/register_all.g.dart` | 0 | `e5777f2bf5034d08ca83b87aa785a58cae05670cafd07cb400b63735a634f985` |
| `flutter analyze --no-fatal-infos --no-fatal-warnings` | 0 | `60 issues found. (ran in 10.4s)`；`grep -c "error •"` = **0**（既有 60 条非致命基线） |
| `dart run tool/run_tests.dart`（全量 suite，后台，Step 3） | 0 | `11:02 +12336 ~2: All tests passed!`（见下） |

**4 包计数（实测，Task 1–5 各任务报告终值）**：common **29** / api **31** / claude **5** / bundle **9 → 10**（合计 54 → 55）。逐任务演进：common `+26`（Task 1）→ `+29`（Task 2）；api `+22`（Task 3）→ `+27`（Task 4）→ `+31`（Task 5）；claude `+5`（Task 3）；bundle `9` = `agent_boundary_test.dart` 7 + `agent_manifest_consistency_test.dart` 2，Task 6 追加 1 个门禁后 `agent_boundary_test.dart` 8、bundle **10**。Step 1 的单跑实测 `+8`：简报「7 个用例」是追加前该文件既有用例数，追加后为 8，门禁全绿即将现状固化（若失败即说明 Task 1/2 漏了 import 改写）。

**各任务 app 定向跑（实测，取自任务报告）**：Task 1 `test/services/agent_status`（19 文件）`+178`；Task 2 八个定向文件 `+145`；Task 3 四个定向文件（`filesystem_agent_port_test.dart` / `local_filesystem_test.dart` / `wsl_filesystem_stat_test.dart` / `agent_registration_test.dart`）`+24`；Task 4 四个定向文件 `+84`；Task 5 十个定向文件 `+107`。各任务 app `flutter analyze` 均为 `60 issues found.`、`error •` 0（基线 62 → 60 由 Task 1 两个 info 离开 app 分析域所致）。

**生成物确定性**：`register_all.g.dart` sha256 `e5777f2bf5034d08ca83b87aa785a58cae05670cafd07cb400b63735a634f985`，与 §19.2 / §20.2 记录一致，build_runner 重跑后 `git diff --exit-code` 退出 0、内容 unchanged；`ClaudeAgentDefinition` 类名 / 单参构造 / `@TeampilotAgent` 注解未变，无生成物漂移。

**全量 suite 结果（Step 3，如实记录）**：命令 `cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart > /tmp/1b6-full-suite.log 2>&1; echo "EXIT=$?"`，后台运行至真实退出（runner 计时 `11:02`，墙钟 11m36s），日志 `/tmp/1b6-full-suite.log`（27145 行）。**退出码 0**；末行 `11:02 +12336 ~2: All tests passed!`（**12336 通过、2 跳过、0 失败**）。`[E]` 标记 **0** 处、`Some tests failed` **0** 处、loopback `Address already in use` **0** 处；日志内 15 行含 `loading ` 字样均为 1 行 `+0: loading <file>` 进度输出与测试名描述、`ERROR`/`WARN` 行为测试内预期日志，**非失败**——本次全绿，**无需 §15.8 单跑确认，未新发任何裁决，未修任何产品代码 / 测试**。较 1B-5 基线 `+12334 ~2` 多 **2**：来自 Task 3 app 侧新增 `filesystem_agent_port_test.dart`（4 例）与删除 `app_agent_file_system_test.dart`（2 例）的净 +2；4 个包的测试不在不带 `--package` 的全量 suite 内（该命令只跑 `client/test/`）。`run_tests.dart` 不带 `--package` 时以 `flutter test --exclude-tags integration --concurrency=4` 跑 `client/test/`，不含 `client/packages/*/test/`，故 Task 6 新增的 bundle 门禁不在全量 suite 内。未沿用 `SDD-1B2-RULING-01`（§17.8）/ `SDD-1B3-DEFERRAL-01`（§18.7）/ `SDD-1B4-SCOPE-01`（§19.4）/ `SDD-1B5-SCOPE-01`（§20.4）；本检查点**未自授任何全量 suite 失败豁免**。

### 21.3 设计裁决记录

1. **`AgentFileSystem` 从「投影值类 + `AppAgentFileSystem` adapter」改为「宿主类型 `implements` 端口 + 删 adapter」**：`FsStat implements AgentFileStat`、`FsDirEntry implements AgentDirEntry`、`Filesystem implements AgentFileSystem`，宿主类型本身就是端口实现（§5.3 ports/adapters 定义），`ctx.fs` 可零适配、零拷贝直接当端口实参传。理由：history locate 热路径有 **40+ 次 `stat`** 与多次目录扫描，adapter 每次 `stat` 新建 `AgentFileStat` 拷贝、`listDir` 为每个 entry 建对象；`AppAgentFileSystem` 在 lib/test 中除自身测试外**零生产引用**（实测只剩定义 + 自测），删除不损失任何生产路径；新增的零 Flutter 入口 `package:teampilot_agent_api/ports.dart` 使 isolate worker 不必引入 `package:flutter/widgets.dart`。`joinAll(Iterable<String>)` 删除，统一由宿主 `pathContext.join` 取代（Task 3 Step 6 删除、roster 侧改写后不再出现）。代价如实记录（见 §21.6 deferred）：`Filesystem implements AgentFileSystem` 使每个 backend/fake 与端口未来增长耦合，端口扩张时优先考虑接口-only 追加或 base mixin。
2. **`teampilot-common` 首次允许依赖仓库内纯 Dart path 包 `ai_message_core`**：`ask_user_question.dart` 与 history 引擎确需它（实测 `common/lib` 内 9 处 `package:ai_message_core/` import，`common/pubspec.yaml` 以 `path: ../ai_message_core` 声明）。边界不变：**仅仓库内、仅纯 Dart**，零 Flutter、零 pub.dev 第三方依赖；Task 6 的 `teampilot-common only imports in-repo pure-Dart packages` 门禁以白名单 `{'ai_message_core', 'teampilot_common'}` 静态固化该边界。Task 1 加入该依赖（计划据此把 Task 2 的 pubspec 步骤改为 verify-only）。相对地，最初臆加在 api 上的 `ai_message_core` 依赖在 Task 4 fix 轮（`86ca40dbb`）**删除**：迁入 api 的文件没有任何一个 import 它，实测 `api/pubspec.yaml` 现已无该依赖。
3. **api 的 `meta` 来源**：`cli_launch_arg_contribution.dart` 的 `@immutable` 改由已声明依赖的 `package:flutter/foundation.dart show immutable` 提供（实测 `lib/src/launch/cli_launch_arg_contribution.dart:1`），不再使用未声明的 `package:meta`。Task 5 fix 轮（`ceb97fde3`）据此去掉 `depend_on_referenced_packages` 告警。

### 21.4 `SDD-1B6-SCOPE-01`（1B-6 正式范围裁定）

裁决编号 `SDD-1B6-SCOPE-01`；日期 2026-11-12；裁决者 controller（用户已授权「按最好的架构和可扩展性来」）。性质：**计划阶段的架构范围裁定**，解释 1B-6 为何不含「能力实现迁入」，**不是全量 suite 失败豁免**，不授予、也不扩大任何 suite 失败豁免。四条实测证据（来自本计划 Scope Check）：

1. **12 个 claude 能力文件的 import 闭包 = 整个 app（2313 文件）**：`headless.dart` / `executable.dart` / `provider.dart` / `mcp.dart` / `plugin.dart` / `session.dart` / `prompt.dart` / `acp_adapter_installer.dart` / `history/ai_history_capability.dart` / `history/side_resolver.dart` / `history/compatible_side_resolver.dart` / `history/compatible_tool_result_enricher.dart` 经 `claude/capabilities/provider.dart` 或 `registry/cli_tool_registry.dart` 拉进全仓，无法整包迁入（`acp.dart` 闭包仅 33 文件，不在此列）。
2. **4 个 launch provider（`prompt_launch` / `model_launch` / `permission_launch` / `session_selection_launch`）与 `team_behavior.dart`、`workspace_base_info.dart` 被 `models/team_config.dart` 挡住**：`CliLaunchContext.team` 为 `TeamProfile`、`.member` 为 `TeamMemberConfig`，二者内嵌 `CliTool`（`decode` / `values` / 各 getter 均吃 `CliTool`，实测 `models/team_config.dart` 仍定义 `enum CliTool` 且为 `TeamProfile` / `TeamMemberConfig` 字段类型）。spec §5.1 明确 Spec 1 期间 `team_config.dart` 留 app（`CliTool` 仍是过渡枚举），§20.5(b) 把 `CliTool → AgentId` 归 Spec 10，故 Spec 1 内这 4 个 provider 无法迁入 agent 包。
3. **history 引擎被 `SessionHistoryContext.fs` 挡住**：该字段静态类型是 app 的 `Filesystem`，全仓 `ctx.fs.` 访问 **193 处**（`pathContext` 67 / `stat` 40 / `writeString` 31 / `listDir` 19 / `readString` 15 / `readBytes` 6 / `listDirRecursive` 6 / `removeRecursive` 4 / `appendString` 3 / `ensureDir` 2，合计 193），另有 3 处 `context.fs.`，总计 196 处，其中 **57 处把 `ctx.fs` 作为实参传给形参仍为 `Filesystem` 的 app 函数**（如 opencode/qoder 的 `_decomposeSkills(Filesystem, ...)`）。改端口类型是独立一大步，留给 1B-7，避免把 8 个旧 CLI 一起拖进来。
4. **§9 要求 8 个旧 CLI 保持现状不变**：任何修改 `*Capability` 方法**形参类型**的动作（例如 `McpCapability.write({required Filesystem fs})` → `AgentFileSystem`）都会强制 **9 个实现类**同步改签名，超出本检查点范围。

**具名 defer**：`mcp_capability`、`acp_background_liveness_capability`、`acp_background_transcript_capability`、`acp_capability`、`session_usage_capability`、`workspace_base_info_capability`，以及留在 app 的 5 个 `agent_status` 文件（`agent_status_seat_lookup.dart`、`agent_status_seat_lookup_port.dart`、`member_agent_status_endpoint.dart`、`member_agent_status_endpoint_resolver.dart`，及上述 `ask_user_question_policy.dart`）。

**结论**：1B-6 **不含任何能力实现迁入**；它只做契约 / 数据 / 共享引擎的重定位（16 个 `agent_status` 数据文件 + 9 个共享引擎进 common，3 个 history locator + 10 个能力契约/值对象进 api，app 原路径全部改为 `export ... show ...` facade）与文件系统端口写实（`AgentFileSystem` 由 app `Filesystem` 直接 `implements`、adapter 删除）。本裁定是计划阶段的范围裁定，**不授予任何全量 suite 失败豁免**；Step 3 全量 suite 按 §15.8 / §16.7 / §17.8 如实记录（实测全绿 EXIT=0），如需单独裁决须 report `BLOCKED`。

### 21.5 1B-7 精确入口（写实、非占位）

- **(a) `SessionHistoryContext` 端口倒置**：把 `fs` 字段类型由 app 的 `Filesystem` 改为 `AgentFileSystem`，并同步 **57 处跨形参调用点**（可让 app 侧 helper 也收 `AgentFileSystem`，因为端口已覆盖其所需方法：`pathContext` / `stat` / `readString` / `readBytes` / `listDir` 等）。这是 (b) 的前置。
- **(b) 随后迁 history 引擎进 api**：`ai_transcript` / `compatible_side_resolver` / `compatible_tool_result_enricher` / `subagent_side_resolver` / `ai_history_capability`（前提是 (a) 完成）。
- **(c) `mcp_capability` / `acp_background_*`（`acp_background_liveness_capability` / `acp_background_transcript_capability`）**：需先就 9 个 CLI 的 `*Capability` 形参类型改动作出决策（§9 的 8 旧 CLI 现状约束），确认可接受 8 CLI 改动后再迁。
- **(d) `ClaudeTerminalBehavior` / `ClaudeChatInteraction` 实现进包**：需先有 §20.5(c) 的 registry 生产接线桥接（`CliBootstrap` / `app_shell` 构造 `AgentContext` 并注入端口、打通生产 `registerAllAgents`）。
- **仍归 Spec 10 / §20.5(b)(c)，本检查点及其后续 1B 检查点不碰**：`CliTool → AgentId` 身份迁移、**409 文件**身份重写、`decode` 去兜底、能力接口 `Agent*` 重命名、3 个 Flutter UI → `AgentUiFactory`、8 旧 CLI legacy adapter 进同一 `AgentRegistry`、过渡 facade 清理。

### 21.6 1B-6 gate status

**Global Constraints 逐条满足情况**：

| 约束 | 状态 | 实测 |
|------|------|------|
| 只在 worktree `cli-agent-packages-1a` 内操作、不碰 main checkout | ✅ | 全部命令以该 worktree 绝对路径执行 |
| 不直接调用 `flutter test`；测试一律 `RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart` | ✅ | Step 1 / Step 3 与内层均经 runner；build 用 `dart run build_runner build` |
| 内层 `flutter analyze --no-fatal-infos --no-fatal-warnings` 退出 0、`error •` 0 | ✅ | `60 issues found. (ran in 10.4s)`，`grep -c "error •"` = 0，**60 条非致命基线 / 0 error** |
| `register_all.g.dart` byte-identical，sha256 `e5777f2bf5034d08ca83b87aa785a58cae05670cafd07cb400b63735a634f985` | ✅ | `git diff --exit-code` 退出 0、sha256 实测一致、生成物不变 |
| `client/pubspec.lock` 与所有包 `pubspec.lock` 提交前 `git restore`；不提交锁文件 / `build/` | ✅ | 验收后 `git status --short` 仅 `agent_boundary_test.dart`，`grep pubspec.lock` 无输出；锁文件全部还原 |
| 仅显式路径提交本任务文件，不用 `git add -A` / `commit -a` | ✅ | Step 5 `git add` 仅 2 个文件路径 |
| 不 merge、不开 PR | ✅ | 无 |
| 全量 suite 只跑一次、后台、记录真实退出码/末行/三项计数 | ✅ | 一次后台运行 11m36s，EXIT=0、`+12336 ~2`、`[E]`0 / `Some tests failed`0 / `Address already in use`0 |
| 失败处理：纯 `loading ...` flake 按 §15.8 单跑确认、非 loading 失败报 `BLOCKED`、不新发豁免、不改产品代码 | ✅（未触发） | 本次 0 失败、无需单跑确认、未发豁免、未改产品代码 / 测试 |

`flutter analyze` 60 issues / 0 errors、生成物 unchanged、锁文件已还原、**worktree 干净（提交后 `git status --short` 为空）**。未沿用任何前序豁免、未自授任何 suite 失败豁免。

**本检查点 ledger 的 deferred-minor 列表（据 `.superpowers/sdd/2026-11-11-cli-agent-packages-1b-6/progress.md`，如实结转、非本检查点修）**：
- Task 1：facade 头注释引用了不存在的入口 `package:teampilot_common/agent_status`（简报规定措辞，后续清理措辞）；`seat_lease.dart` 用 `other is SeatLease` 而非 `runtimeType ==`（无子类，简报规定）；报告漏记一个放宽的 facade 符号 `parseAskUserQuestions`、误述 `dart format` 路径数；app analyze 基线 62 → 60（两个 info 随迁出文件离开 app 分析域）。
- Task 2：`claude_family_engine_test.dart` 的 `expect(const SharedToolCallResolvers(), isNotNull)` 是无效断言、merge 断言只查数量/角色不查拼接文本（简报规定）；两个下沉引擎里 `[message.id]` / `AiHistoryCapability.subagentToolNames` 历史遗留文档引用此前亦未解析，无回归。
- Task 3：两个新 conformance 测试对 fakes 部分重言（简报规定片段），真正价值是静态 `Filesystem <: AgentFileSystem` 可赋值性；`dart format` 重排两个测试文件约 100 行（格式规定、已核无语义变化）；`filesystem.dart` 额外补 12 个 `@override`（仅注解、均为真实 override，避免 12 条新 lint info）；**1B-7 注意**：`Filesystem implements AgentFileSystem` 使每个 backend/fake 与端口未来增长耦合，端口扩张优先接口-only 追加或 base mixin。
- Task 4：`ai_history_cache_token_test.dart` 的 fake 令 `byteLength == size` 且忽略 `path`，错误源实现仍会通过；`pinned_transcript_probe_test.dart` 标题称 "prefers pinned ties" 但只走 size-wins 分支（tie 分支由 app 侧覆盖）。
- Task 5：`chat_interaction_capability.dart` 文档段落丢失一个可解析的 `[ClaudeFamilyAgentStatusNormalizer]` 链接（简报规定重写、前提部分有误）；`dart format` 因更长的 `AgentCapability` 名重排三处 `implements` 子句。

**1B-6 交付完成（16 个 `agent_status` 数据文件 + 9 个共享引擎下沉 common、3 个 history locator + 10 个能力契约/值对象迁入 api、app 全 facade 化、`AgentFileSystem` 宿主端口写实且 adapter 删除、common 依赖白名单门禁固化、生成物确定性复核、全量 suite EXIT=0）；1B-7 精确入口见 §21.5，启动时须按 §16.7 / §17.8 在当前主干重新确认全量 suite。**

## 22. 1B-7 完成记录（`SessionHistoryContext` 端口倒置 + history 引擎进 api）

### 22.1 日期与提交

日期 2026-11-12；基点 `70eff6317`（1B-6 收尾，已确认是 HEAD 祖先）。**9 个交付提交**（8 个实现 / fix + 本 §22 记录提交），按序：

| commit | 标题 | Task |
|---|---|---|
| `e6abbbe7d` | `feat(api): grow AgentFileSystem with ranged reads and recursive listing; logger carries error/stackTrace` | 1 |
| `c75eda58e` | `test(api): type the port-contract tests through AgentFileSystem/AgentLogger` | 1 fix |
| `2ee2644f0` | `feat(api): move SessionHistoryContext behind AgentFileSystem`（两提交 squash，保证每个提交可编译） | 2 |
| `47b3831f2` | `refactor(api): move history page and subagent/enricher contracts into agent api` | 3 |
| `915e3cc0f` | `refactor(api): move claude transcript locator and workflow resolver into agent api` | 4 |
| `eaabf62a5` | `fix(api): use a relative ports import inside the api package` | 4 fix |
| `2bb8f3972` | `refactor(api): move claude-family history resolvers into agent api with logger port` | 5 |
| `21ec9fdaf` | `fix(api): keep transport failures propagating through the side resolver` | 5 fix |
| 本提交 | 1B-7 完成记录 | 6 |

计划编写提交 `92f972acd` 单列、不计入交付。Task 6 不新增任何产品代码 / 测试，仅本记录。1B-7 合计：`AgentFileSystem` 5 → 7 成员，`SessionHistoryContext` 迁入 api 且 `fs` 端口化，9 个 history / claude-family 文件迁入 api（3 契约 + 3 claude 引擎 + 3 claude-family 解析引擎），app 原路径全部 `export ... show ...` facade。

### 22.2 验证（命令、退出码、计数，全部实测）

**4 包 suite**（`RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/<p>`，controller 收尾时实测）：common **29** / api **41** / claude **5** / bundle **10**，合计 **85**，全部 `All tests passed!`、退出 0。**边界门禁**：`--package packages/teampilot-agents/teampilot-agents-bundle test/agent_boundary_test.dart` → `+8: All tests passed!`（**8/8**）。api 侧静态核查：`grep -rn "package:teampilot/" packages/teampilot-agent-api/lib` 与 `grep -rn "package:teampilot_agent" packages/teampilot-agent-api/lib` 均为 **0 行**（门禁 `agent_boundary_test.dart:96,108` 的正则即拦此二者）；`grep -rn "package:teampilot" …` 会有 9 行 `package:teampilot_common`，属允许的仓库内纯 Dart 依赖、非 app 引用。各 Task 的 app 定向与包级 suite 明细见各自 `task-N-report.md`（Task 1 `+11` / api `+33`；Task 2 `+35`、`+87`；Task 3 api `+37`、app `+16`；Task 4 门禁 `+8`、api `+39`、app `+36`；Task 5 api `+41`、门禁 `+8`、app `+79`），退出码均为 0。**内层 analyze**：`flutter analyze --no-fatal-infos --no-fatal-warnings` 退出 0，`60 issues found.`、`error •` 计数 **0**（60 条非致命基线未变）。**生成物确定性**：`register_all.g.dart` sha256 `e5777f2bf5034d08ca83b87aa785a58cae05670cafd07cb400b63735a634f985`，实测一致、未漂移。

**全量 suite（Task 6，唯一一次真实后台运行，如实记录）**：命令 `cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart > /tmp/1b7-full-suite.log 2>&1`，后台运行至真实退出（runner 计时 `10:12`，日志 4790821 字节）。退出码**非 0**，末行 `10:12 +12334 ~2 -2: Some tests failed.`（12334 通过、2 跳过、**2 失败**）。`[E]` 标记 **2** 处、`Some tests failed` **1** 处、loopback `Address already in use` **1** 处。`echo "EXIT=$?"` 的输出因 implementer 回执被 429 打断未随日志留存，失败判定以日志末行为准；runner 在 `Some tests failed` 情形退出 1（与 §15.8 / §16.7 同类记录一致）。两个 `[E]`：

1. `test/services/connect/embedded_ssh_server_test.dart: explicit port conflict throws EmbeddedSshServerStartException` — `SocketException: Failed to create server socket (OS Error: Address already in use, errno = 98), address = 127.0.0.1, port = 49556`（日志 :1388–1389）。
2. `test/services/chat/team_bus/mcp/teammate_bus_mcp_gateway_raw_socket_test.dart: loading ...`（日志 :4041，纯加载期抖动）。

**单跑确认（controller 独立执行）**：`RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart test/services/connect/embedded_ssh_server_test.dart test/services/chat/team_bus/mcp/teammate_bus_mcp_gateway_raw_socket_test.dart` → `+18: All tests passed!`，**EXIT=0**。

**分支内前序全量记录（非回归佐证）**：Task 2 因 `SessionHistoryContext` 是跨切面共享类型，按 `docs/DEVELOPMENT.md` 的 change→verification 表跑过一次全量 suite，据 `task-2-report.md` 记 `EXIT:0`，9m51s，`09:44 +12337 ~2: All tests passed!` 全绿。1B-6 基线 `+12336 ~2`，1B-7 相对 1B-6 在 `client/test/` 仅新增 `app_agent_logger_test.dart`（1 例）与更新 `agent_registration_test.dart` 的 stub（用例数不变），理论值 12337，与 Task 2 实测吻合；Task 6 全量计数的差异来自上述 2 个环境噪声失败（含 1 个整文件加载失败影响进度计数），如实记录、不强求等式。Task 3–5 的新增测试均在 `client/packages/*/test/`，不进入不带 `--package` 的全量 suite（该命令只跑 `client/test/`）。

### 22.3 设计裁决记录

1. **端口按真实调用点增长**：`AgentFileSystem` 补 `readBytesRange(String,int,int)` 与 `listDirRecursive`（分页读取器、tail 读取器、一处 cursor 解析器的既有宿主实现），`AgentLogger` 补 `{Object? error, StackTrace? stackTrace}` 以匹配随文件迁入的 4 处 `appLogger.w(msg, error:, stackTrace:)` 调用形状。`client/lib/services/io/filesystem.dart` 只加 2 个 `@override`，无行为变化；`ports.dart` 保持零 Flutter。
2. **`SessionHistoryContext.fs` → `AgentFileSystem` 是子类型方向变更**：`Filesystem implements AgentFileSystem`，故 45 个构造点与全部 `ctx.fs.<method>` 调用零改动；实测连带 **16 个文件**（非计划预测的 3 个），全部为类型标注 / import 的 type-only 改写，无逻辑变化。
3. **opencode SQLite 路径解析是唯一需要宿主类型之处**：`resolveOpencodeSqliteReadPath` 需 `fs is LocalFilesystem` 判定并传给 `_sqliteStoreFingerprint` / `copyOpencodeSqliteSnapshot`（形参仍是 `Filesystem`）；它收端口，函数体首句 `if (fs is! Filesystem) return null;` 对后续代码提升为宿主类型。生产环境每个 filesystem 都实现 `Filesystem`，该分支不可达。
4. **claude-family 引擎落在 `api/src/claude_family/` 而非 common**：它们消费 api 契约（`SessionHistoryContext` / `SubagentSideResolver` / `ToolResultEnricher`），依赖方向仅允许 api → common；common 保留端口无关的引擎（`compatible_jsonl`、1B-6 下沉的 `agent_status` 归一化 / tool-call 解析器等）。
5. **日志改为注入**：`AgentLogger?`（`null` = 静默），`AppAgentLogger` 是 6 行宿主 adapter，委托全局 `appLogger.i/w`；4 处日志消息文本与 `error` / `stackTrace` 实参与迁移前逐字一致。`history_parse_worker_adapters.dart`（isolate 侧 enricher）也补了 logger，避免诊断静默。
6. **transport 失败传播以注入保留**：`compatible_side_resolver.dart` 用宿主注入的 `bool Function(Object error)? isTransportFailure` 取代从 app 直接 `import` `isStorageTransportFailure`；两处宿主（claude / flashskyai `ai_history_capability.dart`）均传入该函数，`_metaDirSig` 的 `isTransportFailure?.call(error) ?? false` → `rethrow` 语义与迁移前一致。api 测试覆盖 rethrow / swallow 两分支。
7. **api 首次真实声明 `ai_message_core`**：`subagent_side_resolver.dart` / `tool_result_enricher.dart` 确实 import 它；加在既有 `dependencies:` 块内（1B-6 Task 4 fix 曾删掉当时无用的同名依赖，本次是名副其实的回加）。所有 `@immutable` / `@visibleForTesting` 均取自已声明的 `package:flutter/foundation.dart`，api 内零 `package:teampilot_agent_*` 自引用。

### 22.4 `SDD-1B7-SCOPE-01`（1B-7 正式范围裁定）

裁决编号 `SDD-1B7-SCOPE-01`；日期 2026-11-12；裁决者 controller。性质：**计划阶段的架构范围裁定**，**不是全量 suite 失败豁免**，不授予、也不扩大任何 suite 失败豁免。

- **§21.4 计数口径修订（明确 supersede）**：§21.4 第 3 条的「全仓 `ctx.fs.` 196 处（含 57 处跨形参）」是**宽口径**——它匹配了所有名为 `ctx` 的对象（含 `PluginWriteContext` 等其它 context），并非 `SessionHistoryContext` 专属。1B-7 勘察按**声明为 `SessionHistoryContext` 的变量**重新实测：**97 处**访问，方法集 `pathContext` 47 / `stat` 20 / `listDir` 14 / `readString` 9 / `readBytes` 6 / `listDirRecursive` 1，**完全无写操作**。因此 1B-7 的端口倒置比 §21.5(a) 预期小得多：无需同步「57 处跨形参」，实际仅 16 个 type-only 文件。§21.4 的 193 + 3 = 196 作为宽口径历史记录保留，其 headline 数字在本节被上述 97 处口径取代，不再作为 1B-7 迁移工作量依据。
- **具名 defer（→ 1B-8）**：`ai_history_capability.dart` 及其 `ResumeContext`（`final Filesystem fs;`，被 11 个文件使用；`services/cli` 下两种 context 合计 155 处 `ctx.fs.` 访问）不能在本检查点迁入——那是独立于 `SessionHistoryContext` 的第二套 context。这是对 §21.5(b) 的实测修订。`mcp_capability` / `acp_background_*` 仍受 §21.4 第 4 条的 9-CLI 形参约束。
- **执行期发现的 3 个计划缺陷，如实记录**：(a) Task 1 计划的 `_FakeLogger` 在 `info` 里覆盖了 `lastError`，使 RED 成为「假红」，且两个契约测试原先经具体 fake 取 subject、端口成员缺失时仍会通过——fix 轮改为经 `AgentFileSystem` / `AgentLogger` 接口类型声明 subject；(b) Task 2 计划预测连带 3 个文件，实测 16 个（全部 type-only）；(c) Task 5 计划把 `storage_failure.dart` 误判为 dead import，首提交因此静默丢掉了 `isStorageTransportFailure` 的 rethrow，controller 在 review 前比对旧文件发现并令 fix 轮以注入方式恢复。
- **结论**：1B-7 完成「`SessionHistoryContext` 端口倒置 + 9 个 history / claude-family 契约与引擎进 api + app 全 facade 化」，仍**不含任何能力实现迁入**（`ClaudeTerminalBehavior` / `ClaudeChatInteraction` 等见 §22.6 入口）。本裁定不授予任何全量 suite 失败豁免；全量 suite 结果按 §15.8 / §16.7 / §17.8 如实记录（见 §22.2），需单独裁决者见 §22.6 的 controller 裁决。

### 22.5 1B-8 精确入口（写实、非占位）

- **(a)** `ResumeContext.fs` → `AgentFileSystem`，连带 `detectNativeId` / `ResumeBinding` 的跨形参考点同步；这是 (b) 的前置。
- **(b)** 随后把 `ai_history_capability.dart` 迁入 api。
- **(c)** `mcp_capability` / `acp_background_liveness_capability` / `acp_background_transcript_capability`：需先就 9 个 CLI 的 `*Capability` 形参类型改动作出决策（§9 的 8 旧 CLI 现状约束）。
- **(d)** 若分页读取器要离开 app，需为其补一个 `AiTranscriptPageReader` 侧的宿主 hook（`LocalFilesystem` 专属能力）。
- **(e)** 生产接线（`AgentPorts` 装配，含 `AppAgentLogger` 注入）与 `ClaudeTerminalBehavior` / `ClaudeChatInteraction` 进 claude 包：须先完成 §20.5(c) 的 registry 桥接（`CliBootstrap` / `app_shell` 构造 `AgentContext`、打通生产 `registerAllAgents`）。
- **(f)** `CliTool → AgentId` 身份迁移、UI → `AgentUiFactory`、legacy adapter、过渡 facade 清理仍归 **Spec 10 / §20.5(b)(c)**，1B 系列检查点不碰。

**1B-8 动工前的首道门禁（最终整分支 review 判定的最高优先级 deferral，必须在 (e) 之前落地）**：1B-7 把 transport 分类器改为注入后，api 侧 `ClaudeSideResolver()` / `ClaudeCompatibleSideResolver()` 的**默认构造**不再传播 transport failure（`isTransportFailure` 为 `null`），而迁移前默认构造会传播；当前正确性完全依赖 claude / flashskyai 两处宿主显式传入 `isStorageTransportFailure`，且这条 wiring **无测试覆盖**（Task 5 已发生过一次「静默丢 rethrow」的回归，靠 controller 比对旧文件才发现）。1B-8 在按 (e) 重做 `AgentPorts` 装配之前，必须先补一个 host-wiring 回归测试（驱动一个 transport 分类错误穿过每个宿主的默认 resolver），或把 api 引擎的 `isTransportFailure` 改为非可空、令遗漏变成编译错误；否则同一处静默回归会在将要编辑的代码上复现。

### 22.6 1B-7 gate status 与 controller 裁决

**`SDD-1B7-RULING-01` — 1B-7 全量 suite 环境噪声的限定非回归认定**（controller，2026-11-12；用户已授权「按最好的架构和可扩展性来」并在本检查点明确「继续」）。

- **背景 / 冲突文本**：§22.2 全量 suite 退出非 0、2 个失败；Task 6 dispatch 规定「an assertion failure or any non-loading failure is `BLOCKED`」「do not invent a waiver, do not edit product code or tests to make it green」；Global Constraints 要求「全量 suite 必须绿」。失败集合含 1 条非 `loading` 的 loopback 端口占用，须由 controller 单独裁决，执行者不得自行豁免。
- **裁决**：对下列 **2 个具名、既有、与 1B-7 无关** 的失败，认定为**环境 / 并发噪声、非 1B-7 代码回归**；**不修、不重跑全量、不改任何产品代码 / 测试**：
  1. `client/test/services/connect/embedded_ssh_server_test.dart: explicit port conflict throws EmbeddedSshServerStartException`（`Address already in use, errno = 98, port = 49556`，loopback 端口在 `--concurrency=4` 下被并发占用）。
  2. `client/test/services/chat/team_bus/mcp/teammate_bus_mcp_gateway_raw_socket_test.dart: loading ...`（§15.8 已定性的并发 / 构建缓存加载抖动）。
- **理由（controller 独立核实）**：
  1. `git log 70eff6317..HEAD -- <2 文件>` 无输出，1B-7 的交付提交从未改动这两个文件；`git diff --stat 70eff6317..HEAD -- client/test` 仅 `app_agent_logger_test.dart`（新增）与 `agent_registration_test.dart`（stub 更新）。
  2. 两者对 `teampilot_agent*` / `teampilot_common` / `AgentFileSystem` / `SessionHistoryContext` 的引用数为 **0**（`grep` 实测 `none`）。
  3. 两者在 1B-6 基点 `70eff6317` 均既存（`git cat-file -e` 实测），是既有 app 测试。
  4. 两者单独运行 `+18: All tests passed!`、EXIT=0（controller 实测）。
  5. 同分支前序全量 suite（Task 2，跨切面类型变更）`+12337 ~2: All tests passed!` EXIT=0；其后 Task 3–5 仅改 api 包内文件，不改变 app 全量 suite 的测试集合。
  6. 第 1 项与 §16.7 `SDD-1B1-RULING-01` 的第 3 项是**同一测试、同一端口 49556、同一 `errno = 98` 错误**，属已定性的同类环境噪声；第 2 项属 §15.8 / §16.7 / §17.8 反复确认的 `loading` 抖动。
  7. 1B-7 自身交付物全部通过：`flutter analyze` 60 / 0、4 包 85 测试、boundary gate 8/8、生成物 sha 不变、锁文件还原、工作树干净、各 Task 定向 suite 全绿。
- **认定范围**：**仅**上述 2 个具名失败；「全量 suite 必须绿」的 invariant 对 1B-8 及其后所有工作继续有效，**1B-8 启动时须在当时主干基准重新确认全量 suite 状态**。
- **本裁决不是「全量 suite 失败豁免」**：失败按 §15.8 / §16.7 / §17.8 如实记录（退出非 0、计数、单跑确认）；不沿用 `SDD-1B1-RULING-01`（§16.7）/ `SDD-1B2-RULING-01`（§17.8）/ `SDD-1B3-DEFERRAL-01`（§18.7）/ `SDD-1B4-SCOPE-01`（§19.4）/ `SDD-1B5-SCOPE-01`（§20.4）/ `SDD-1B6-SCOPE-01`（§21.4）；本检查点**未自授任何全量 suite 失败豁免**，未修任何产品代码 / 测试。

**Global Constraints 逐条满足情况**：

| 约束 | 状态 | 实测 |
|------|------|------|
| 只在 worktree `cli-agent-packages-1a` 内操作、不碰 main checkout | ✅ | 全部命令以该 worktree 绝对路径执行 |
| 不直接调用 `flutter test`；测试一律经 `run_tests.dart` | ✅ | 4 包、门禁、定向、单跑、全量均经 runner |
| 内层 `flutter analyze --no-fatal-infos --no-fatal-warnings` 退出 0、`error •` 0 | ✅ | `60 issues found. (ran in 9.4s)`，`error •` = 0 |
| `register_all.g.dart` byte-identical，sha256 `e5777f2b…f985` | ✅ | `sha256sum` 实测一致 |
| 锁文件提交前 `git restore`；不提交 `pubspec.lock` / `build/` | ✅ | 收尾 `git status --short` 为空 |
| 仅显式路径提交、不用 `git add -A` / `commit -a` | ✅ | 各 Task 显式路径；Task 6 仅 1 个 spec 文件 |
| 不 merge、不开 PR | ✅ | 无 |
| 每个 commit 可编译 | ✅ | Task 2 两提交 squash；Task 3–5 均单提交 |
| 全量 suite 只跑一次、后台、记录真实退出码 / 末行 / 三项计数 | ✅（如实） | Task 6 一次真实后台运行，退出非 0、`+12334 ~2 -2`、`[E]`2 / `Some tests failed`1 / `Address already in use`1；另有 Task 2 一次跨切面全绿记录 |
| 失败处理：纯 `loading` flake 按 §15.8 单跑确认、非 loading 报 `BLOCKED` 交 controller、不新发豁免、不改产品代码 | ✅（触发并如实裁决） | 单跑 `+18` 全绿；2 个失败经 `SDD-1B7-RULING-01` 认定为环境噪声非回归；未新发豁免、未改产品代码 / 测试 |

`flutter analyze` 60 issues / 0 errors、生成物 unchanged、boundary gate 8/8、锁文件已还原、**worktree 干净**。

**本检查点 ledger 的 deferred-minor 列表（据 `.superpowers/sdd/2026-11-11-cli-agent-packages-1b-7/progress.md`，如实结转、非本检查点修）**：
- Task 1：logger 契约测试未断言 `stackTrace`；`agent_ports_test.dart` 标题「declares the five host operations」过时（现为 7）。
- Task 2：`resolveOpencodeSqliteReadPath` 文档仍只写「store absent 时返回 null」，未提非宿主端口也返回 null；新 api 测试用闭包变量（info lint），首个测试名略夸大其证明范围。
- Task 3：`NoOpToolResultEnricher.enrich` 测试喂空列表，「返回入参」未被真正覆盖；`defaultToolResultNeedsEnrichment` 与 `AiHistoryPage.hasOlder` 的入参校验无 api 级测试；已提交的 api `pubspec.lock` 未含新声明的 `ai_message_core`（本仓既定：锁文件按环境还原、不提交）。
- Task 4：`history_engine_test.dart` 的 `_Fs.stat` 在 `_allDirs` 之外一律报 `isDirectory: true`；`readBytes` 内容未被 `locateClaudeTranscript` 断言；未用端口成员是静默 stub。
- Task 5：`_fingerprintDir` 仍吞掉所有 `listDir` 错误、无 predicate hook（迁移前既有、byte-identical）；**两处宿主 wiring 无测试**——丢弃或传错 predicate 都能编译且保持绿，正是本检查点已发生过的那次回归未被测试网住；且 api 侧 `ClaudeSideResolver()` / `ClaudeCompatibleSideResolver()` 默认构造的 `isTransportFailure` 为 `null`、不再传播（迁移前默认会传播），正确性全靠这两处宿主接线。最终整分支 review 判定该 gap 为合法 deferral 但列为**最高优先级**，已固化为 1B-8 动工前的首道门禁（见 §22.5 末段）。
- 流程记录：Task 4 曾因 api 自引用 `package:teampilot_agent_api/ports.dart` 使边界门禁变红（`+7 -1`），root `flutter analyze` 不覆盖该门禁，故此后凡改 `packages/**/lib` 的 Task 必须显式跑门禁；Task 6 的 implementer 回执被 429 打断，controller 依 1B-6 Task 5 先例补齐验证 / §22 / 提交。

**1B-7 交付完成（`AgentFileSystem` 7 成员、`SessionHistoryContext` 端口倒置、9 个契约 / 引擎进 api、`AgentLogger` 注入 + `AppAgentLogger`、transport 传播保留、api 真实声明 `ai_message_core`；全量 suite 的 2 个环境噪声失败按 `SDD-1B7-RULING-01` 认定为非回归、不阻断）；1B-8 精确入口见 §22.5，启动时须按 §16.7 / §17.8 在当前主干重新确认全量 suite。**

## 23. 1B-8 完成记录（host-wiring 回归门禁 + `ResumeContext.fs` 端口倒置 + `AiHistoryCapability` 契约族迁入 api）

日期 2026-11-12。Task 4 起点（BASE）= `2dfa8e4f5`（Task 3 交付提交，即本记录写入前的 HEAD）。本检查点**不新增任何产品代码 / 测试**，只写本 spec 记录。

### 23.1 交付提交

`git log --oneline 1f6b0e277..HEAD` 实测 3 条交付提交，顺序与下表一致；每个提交逐个 `git log -1 --format="%h %s"` 核对：

| commit | 标题 | Task |
|---|---|---|
| `e8916ff4e` | `test(cli): gate host wiring of the transport-failure classifier` | 1（首道门禁） |
| `19d78b73c` | `refactor(cli): type ResumeContext.fs through the AgentFileSystem port` | 2（端口倒置） |
| `2dfa8e4f5` | `refactor(api): move AiHistoryCapability contracts behind the filesystem port` | 3（契约搬迁） |
| 本提交 | `docs: record 1B-8 completion (AiHistoryCapability contracts into api)` | 4（本记录） |

（沿用 §22.1 约定：记录提交自身的短哈希不写入自身正文，以「本提交」指代；实际短哈希见 `task-4-report.md` 与交付回执。）`git show --stat` 实测：Task 1 = 1 文件 `host_wiring_test.dart` +92 行；Task 2 = 1 文件 `ai_history_capability.dart` 2+/2-（零额外文件）；Task 3 = 4 文件（app facade 214 行→14 行、api `src/history/ai_history_capability.dart` +200、barrel +1、api 契约测试 +93）。`1f6b0e277..HEAD` 净改动 5 文件。

- 计划编写提交 `1f6b0e277`（`docs: add Spec 1/1B-8 plan (AiHistoryCapability contracts into api, host-wiring gate)`）单列、**不计入交付提交**，是 `1f6b0e277..HEAD` 的基点（Task 1 的父提交）。
- 启动前置 merge commit `5cc181ce5`（`Merge branch 'main' into worktree-cli-agent-packages-1a`，parents `0de211935` + `09de7295b`，`git show -s --format="%h parents=%p %s"` 实测）单列：它是 1B-8 入口复核（§16.7 / §17.8 要求的当时主干全量 suite 基线确认），**不是 Task**。

### 23.2 验证（命令、退出码、计数，全部实测）

**Step 1 — 生成物确定性与门禁复核（本 Task 实跑）**：

- `cd <worktree>/client && sha256sum packages/teampilot-agents/teampilot-agents-bundle/lib/register_all.g.dart` → `e5777f2bf5034d08ca83b87aa785a58cae05670cafd07cb400b63735a634f985`（与 §22.2 / progress.md 基线一致，未漂移）。
- 4 包 suite（`RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/<p>`，逐个实跑、退出均 0）：**common `+29` / api `+43` / claude `+5` / bundle `+10`**，全部 `All tests passed!`。注意 api 为 **43**（Task 3 新增 api 契约测试后），非 progress.md 入口基线记的 41。
- 边界门禁（同 Task 3 Step 5）：`--package packages/teampilot-agents/teampilot-agents-bundle test/agent_boundary_test.dart` → `+8: All tests passed!`（**8/8**），退出 0。门禁配套静态核查：`grep -rn "package:teampilot/" packages/teampilot-agent-api/lib` = **0 行**、`grep -rn "package:teampilot_agent" packages/teampilot-agent-api/lib` = **0 行**。
- 内层 `flutter analyze --no-fatal-infos --no-fatal-warnings` → **退出 0**、`83 issues found.`、`error •` 计数 **0**（**83 / 0 为 merge-main 后基线，NOT 1B-7 时的 60**；progress.md 已记）。
- `git diff --check` 退出 0（clean）。

**各 Task 报告内定向数字（如实结转、非本 Task 重跑）**：Task 1 `host_wiring_test.dart` `+2: All tests passed!`（`for` 遍历 claude / flashskyai 两宿主，2 例）；Task 2 定向 app `+107`、api `+41`（各 `All tests passed!`）；Task 3 api `+43`、定向 app `+83`、边界门禁 `8/8`。4 包 / 门禁 / analyze / 生成物 sha 由本 Task 重新实跑确认如上。

**Step 2 — 全量 suite（唯一一次真实后台运行）**：

```
cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart > /tmp/1b8-full-suite.log 2>&1; echo "EXIT=$?" | tee -a /tmp/1b8-full-suite.log
```

后台运行至真实完成，后台任务计时 **14m47s**，日志 `/tmp/1b8-full-suite.log`（含 ANSI 控制字节，统计用 `grep -a`）。**实测 EXIT=1**；末行 **`14:34 +12552 ~2 -3: Some tests failed.`**；`[E]` 标记 **3** 处、`Some tests failed` **1** 处、`Address already in use` **0** 处。日志末尾 `Failing tests:` 清单 3 条 `[E]`：

1. `test/pages/onboarding/work_home_step_test.dart: saving SSH profile alone does not call onBound`
2. `test/pages/startup_gate_test.dart: save does not clear gate`
3. `test/integration/home_unreachable_boot_test.dart: app_shell home-resilience wiring (source pins) cubit/coordinator hooks read the live home id`

**与入口复核基线比对（`/tmp/1b8-entry-suite.log`：`13:00 +12540 ~2 -4: Some tests failed.`、EXIT=1、3 个 main 侧确定性断言失败 + 1 个偶发 `loading` 抖动）**：本次失败集合**恰好等于**那 3 个 main 侧确定性失败（本次无 `loading` 抖动、无端口占用，故 `-3` 而非 `-4`），**未出现第 4 类失败**，无任何 1B-8 改动文件出现在失败清单（`git diff --name-only 1f6b0e277..HEAD -- <3 测试 + app_shell.dart>` 为空，实测这 4 个路径未被 1B-8 触碰）。通过计数 `+12552` 相对入口 `+12540` 的差异不作为判据（§22.2 已有同类说明），判据只看失败集合。判据成立 → 记录为 **baseline-consistent，状态 `DONE_WITH_CONCERNS`**（suite 非绿，但无新增失败）。**不修产品代码 / 测试、不重跑全量、不发明豁免**。这 3 个失败是 main 基线自身不一致（merge 树上相关测试与产品路径等于 main；main 测试期望 `'profileId == activeHomeProfileId'` 而 main 的 `app_shell.dart` 不含该串），**非环境噪声、非 1B-8 回归**，应由 main 侧修复；1B-8 不修、**未授予任何全量 suite 失败豁免**。

**收尾**：锁文件提交前以 `git checkout --` 还原（`client/pubspec.lock` + 4 个 `client/packages/**/pubspec.lock`），`git status --short` 仅剩本 spec 文件，**worktree 干净**（提交后复核）。

**流程记录**：Task 2 的 implementer 在写完 2 行类型改动后、验证 / 报告 / 提交前被中断，controller 依 1B-6 / 1B-7 的 429 先例接管（重跑全部验证、写报告、提交）；**Task 复核仍照常运行**（review clean，0 findings）。见 §23.3(4) / §23.6 deferred minors。

### 23.3 设计裁决记录

**(1) 首道门禁选「行为测试」而非「`isTransportFailure` 必填化」**。§22.5 末段允许二选一。实测：`isTransportFailure` 为 nullable 是**有意设计**——9 处无参 `ClaudeCompatibleSideResolver()` fixture 都是 local-only 后端，`null` 把每个错误都当作非致命，对 local-only 后端正确；若改为非可空，这 9 处本地后端都要伪造 classifier、语义反而失真。因此采用行为回归测试：`host_wiring_test.dart` 用 `for` 遍历 claude / flashskyai 两宿主的默认 resolver，驱动 `StateError('transport is closed')`（`isStorageTransportFailure` 匹配该字面量）并断言 `throwsA(isA<StateError>())`（`+2: All tests passed!`）。已验证**非重言**：把 classifier 改回 `null`（1B-7 的真实回归）时该测试转红（`+0 -1` / failing），正是它要网住的静默丢 rethrow。

**(2) `ResumeContext.fs` → `AgentFileSystem` 是「子类型方向」变更**。`Filesystem implements AgentFileSystem`（`AgentFileSystem` 是上层端口），故把构造处字段从实现类型改为端口类型后：`session_lifecycle_service.dart` 的 `fs: roots.fs`、9 个 CLI 的 `detectNativeId` 实现及其 `Filesystem? pageFilesystem` 接缝**零改动**；实测额外文件 = **无**（Task 2 commit 仅 1 文件 2+/2-）。`flutter analyze` 0 error 证明每个 `fs:` 接收方在 1B-6 / 1B-7 后早已是端口类型，无一处需要跟随改写。

**(3) `AiHistoryCapability` 契约族迁 api 的难度推翻 §22.5 预期**。§22.5 把 (b) 视作需前置铺垫的硬骨头，实测其 **import 闭包仅 7 文件、零 Flutter**，所有外部类型（`AiTranscriptBundle`、`AiTranscriptAdapter`、`Ai*ToolTargetResolver`）都来自 `ai_message_core`（本就是 api 依赖）；唯一的 app 实体是 `io/filesystem.dart`，且已被 Task 2 移除。迁移 **byte-faithful**：仅 **9 行**不同（6 处 import 改写 + 1 处新增 export + 1 处 `implements CliCapability`→`AgentCapability` + Task 2 的那处 import）。Facade `show` 列表 = **10 个符号**（8 个契约声明 + 原 `ai_history_page.dart` re-export 的 `AiHistoryCursor` / `AiHistoryPage`）；**27 个下游 importer + 9 个 CLI 实现零改动**，由 `flutter analyze` 0 error 证明。app 原路径现为 `//` 注释 + 单条 `export ... show ...`（实测 10 符号、barrel 第 38 行 `+1` export、全文 14 行）。

**(4) 执行期发现的 2 个计划缺陷，如实记录**（二者均被 tooling 当场拦下并修正，**均未改动契约**）：
- **(a) Task 1 brief 的 RED 反向验证配方 `isTransportFailure: (_) => false,` 在 `const ClaudeSideResolver(...)` 中不是 const-valid**（const 默认值里不能放函数字面量）。implementer 改用 const-valid 的「删掉 classifier 那行 → `null`」——正是 authentic 1B-7 回归——得到 `+1 -1`。今后 RED 配方须给 const-valid 改法（删行，或顶层 tear-off）。
- **(b) Task 3 的 dispatch 与计划 Step 4 的示例 `_Cap` 片段只列 14 个 override、隐含「4 个带默认体的接口成员（`pageReader`、`resolveParentTranscriptPath`、`liveCacheToken`、`incrementalRefresher`）无需 override」**（计划 prose 本身已要求「缺失或多余的 override 以 `flutter analyze` 报错为准修正」，缺陷在示例片段与 dispatch，非指令错误）；Dart `implements` **不继承**默认体，`dart analyze` 强制补齐 4 个（`_Cap` = **18 overrides = 18 接口成员**，无死成员，reviewer 确认）。与 (a) 同类。

### 23.4 `SDD-1B8-SCOPE-01`（1B-8 正式范围裁定）

**裁定**：§22.5 的 **(a)(b) 已由本检查点完成**（Task 2 = (a)，Task 3 = (b)）；**(c)(d)(e) 为具名 defer，移交 1B-9**；(f) 仍归 Spec 10。本检查点范围严格限于「契约搬迁 + 端口倒置 + 首道门禁」，三者可独立验收。

**实测证据（命名 defer 的理由）**：

- **(c) `mcp_capability` / `acp_background_*` 不迁**：`mcp_capability.dart` 有 **3 个 `required Filesystem fs` 形参**（实测 :8/:19/:29），`acp_background_liveness_capability.dart` / `acp_background_transcript_capability.dart` 各 **1 个** `Filesystem` 引用；`McpCapability` 相关文件 `client/lib` 下 **24 个**（含 lib+test 共 33 个，量级与计划的 ~20 一致），9 个 CLI 各自 `capabilities/` 实现（antigravity / claude / codebuddy / codex / cursor / flashskyai / gemini / opencode / qoder）、`client/lib/services/cli/*/capabilities` 内 `Filesystem` 引用 **53 处**。任何 `*Capability` 形参类型变更都会**强制 9 个 CLI 实现同步改动**（§21.4 item 4 / §9 的 8-旧-CLI 现状约束），超出「契约搬迁」可独立验收范围 → defer。
- **(d) 分页读取器不离开 app**：`jsonl_transcript_page_reader.dart` 已全程 `AgentFileSystem`（实测 5 处：`final AgentFileSystem? fs`、`_boundFs`、3 个 helper 形参），但仍 `import 'jsonl_page_worker.dart'` 等 app isolate worker；迁出 app 需先定宿主 hook（`AiTranscriptPageReader` 侧的 `LocalFilesystem` 专属能力）与 isolate worker 归属 → defer。
- **(e) 生产装配不落地**：`AppAgentLogger` 已存在且在 `client/lib` 接线 **5 处**（实测：`history_parse_worker_adapters.dart:37`、claude `ai_history_capability.dart:23,36`、flashskyai `:21,33`；最终整分支 review 前的「4 处」是 §22.3(5) 的 4 处日志消息文本之误沿，1B-7 补 isolate 侧 logger 后为 5，本轮修正），但 `AgentContext(` 与 `AgentPorts` 在 `client/lib` 的生产装配引用均为 **0**；需先完成 §20.5(c) 的 registry 桥接（`CliBootstrap` / `app_shell` 构造 `AgentContext`、打通生产 `registerAllAgents`）→ defer。

**本裁定是「计划阶段范围裁定」，不是全量 suite 失败豁免，不授予任何豁免**。全量 suite 的失败集合按 §23.2 如实记录（EXIT=1、3 个 main 基线失败、无新增失败、无 waiver），与 (c)(d)(e) 的 defer 无关。

### 23.5 1B-9 精确入口（写实、非占位）

- **(a)** 就 9 个 CLI 的 `*Capability` 形参类型改动作出决策（§9 / §21.4 item 4），随后把 `mcp_capability`（3 个 `Filesystem` 形参）/ `acp_background_liveness_capability` / `acp_background_transcript_capability`（各 1 个）迁入 api——即 §23.4 (c)。
- **(b)** 为 `jsonl_transcript_page_reader.dart` 补 `AiTranscriptPageReader` 侧宿主 hook 与 isolate worker 归属决策，再使其离开 app——即 §23.4 (d)。
- **(c)** 完成 §20.5(c) registry 生产接线桥后，做 `AgentPorts` 装配（`AppAgentLogger` 注入）并把 `ClaudeTerminalBehavior` / `ClaudeChatInteraction` 进 claude 包——即 §23.4 (e)。
- **(d)** 若 1B-9 改动 host wiring（claude / flashskyai 默认 resolver 的 classifier 注入），**先重跑 `test/services/cli/registry/capabilities/history/host_wiring_test.dart`**（首道门禁后续动作）。
- **(e)** `CliTool → AgentId` 身份迁移、`Agent*` 重命名、UI → `AgentUiFactory`、legacy adapter、过渡 facade 清理**仍归 Spec 10 / §22.5(f)**，1B 系列检查点不碰。

### 23.6 1B-8 gate status 与 controller 裁决

**Global Constraints 逐条满足情况**：

| 约束 | 状态 | 实测 |
|---|---|---|
| 只在 worktree `cli-agent-packages-1a` 内操作、不碰 main checkout | ✅ | 全部命令以该 worktree 绝对路径执行 |
| 不直接调用 `flutter test`；测试一律经 `run_tests.dart`（且 `RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1`） | ✅ | 4 包 / 门禁 / 全量均经 runner |
| 内层 `flutter analyze --no-fatal-infos --no-fatal-warnings` 退出 0、`error •` 0 | ✅ | `83 issues found.`，`error •` = 0（merge-main 基线，NOT 60） |
| `register_all.g.dart` byte-identical，sha256 `e5777f2b…f985` | ✅ | `sha256sum` 实测一致、未漂移 |
| 边界门禁 8/8、api 零 `package:teampilot/` / 零 `package:teampilot_agent` 自引用 | ✅ | `+8: All tests passed!`；两处 grep 均 0 行 |
| api 依赖白名单 / `ports.dart` 零 Flutter / facade = `//` 注释 + 单条 `export ... show ...` / 搬迁 byte-faithful | ✅ | facade 实测 10 符号、barrel +1、仅 9 行差异 |
| 锁文件提交前 `git checkout --` 还原；不提交 `pubspec.lock` / `build/` | ✅ | 收尾显式还原 5 个 lock 路径，`git status --short` 仅本 spec 文件 |
| 仅显式路径提交、每 Task 单 commit、不用 `git add -A` / `commit -a` | ✅ | Task 1–3 各单提交；Task 4 仅 `docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md` |
| 不 merge、不开 PR；每个 commit 可编译 | ✅ | 无 merge / PR；3 交付提交各自 analyze 0 error、定向 suite 全绿 |
| 全量 suite 只跑一次、后台、记录真实 EXIT / 末行 / 三项计数；不改产品代码 / 测试去变绿、不发明豁免 | ✅（如实） | 一次真实后台运行 14m47s，EXIT=1、`14:34 +12552 ~2 -3: Some tests failed.`、`[E]`3 / `Some tests failed`1 / `Address already in use`0 |
| `git diff --check` clean、无占位符、commit 哈希对 git 核对 | ✅ | 退出 0；§23.1 哈希逐个 `git log -1` 核对；§23 全文经占位符扫描通过 |
| append-only：§23 追加于 §22 之后，不改动任何更早章节 | ✅ | 仅在文件末尾追加 §23，§1–§22 字节未变 |

`flutter analyze` **83 issues / 0 errors**、生成物 unchanged、boundary gate **8/8**、锁文件已还原、**worktree 干净**（提交后复核）、每个 commit 可编译、全量 suite 与基线 3 失败集合比对一致（无新增失败）。

**全量 suite 失败如实结转**：3 个 main 基线确定性断言失败（`work_home_step_test.dart` / `startup_gate_test.dart` / `home_unreachable_boot_test.dart`）由 **main 侧修复**；1B-8 **不修、未授予豁免**、不改任何产品代码 / 测试；状态 `DONE_WITH_CONCERNS`（suite 非绿但无新增失败）。本记录**不是**「全量 suite 失败豁免」，不沿用 1B-1～1B-7 的任何既有裁决。

**本检查点 ledger 的 deferred minors（据 `.superpowers/sdd/2026-11-12-cli-agent-packages-1b-8/progress.md`，如实结转、非本检查点修）**：
- **Task 1**：(i) brief Step 2 的 RED 配方 `isTransportFailure: (_) => false,` 非 const-valid（PLAN DEFECT，见 §23.3(4a)）；implementer 用 const-valid「删 classifier 行 → null」的 authentic 1B-7 回归，`+1 -1`，交付物不受影响；今后 RED 配方须给 const-valid 改法。(ii) flashskyai-by-symmetry：RED 只打断 claude 宿主，flashskyai 门由代码路径对称性（`ClaudeCompatibleSideResolver._metaDirSig`）保证，测试仍遍历两宿主。
- **Task 2**：implementer 写完 2 行改动后、验证 / 报告 / 提交前被中断，controller 依 1B-6 / 1B-7 429 先例接管（重跑验证、写报告、提交）；**Task 复核照常运行**（review clean，0 findings）。
- **Task 3**：(i) `expect(const _Cap() is AgentCapability, isTrue)` 是运行期重言式，带 brief-mandated `// ignore: unnecessary_type_check`（切断 `implements` 即转红的薄 canary，reviewer 认定无需改、suppression 未掩盖真实问题）；(ii) 报告把 facade 误计为「13 行」，实为 **14 行**（report miscount）；(iii) Step 5 的 5 条测试路径中 **2 条不存在**，用 `grep -rln "ai_history_capability.dart" client/test` 的现有等价路径替换（reviewer 验证替换有效）；(iv) 3 个**既存** api-package analyzer 问题（`agent_ports_test.dart:75`、`agent_registry.dart:45`、`session_history_context_test.dart:29`）位于未改动文件、在 root gate（`packages/**` 排除）之外，原样保留。

**1B-8 交付完成**（host-wiring 回归门禁、`ResumeContext.fs` 端口倒置、200 行 `AiHistoryCapability` 契约族迁入 api + 10 符号 facade；§22.5 (a)(b) 完成、(c)(d)(e) 具名 defer 至 1B-9；全量 suite 与入口基线的 3 个 main 侧失败集合一致、无新增失败、未授予豁免）。1B-9 精确入口见 §23.5。

## 24. 1B-9 完成记录（`mcp_capability` + `acp_background_*_capability` 端口化迁入 api）

日期 2026-11-13。Task 5 起点（BASE）= `3fb8ce40b`（Task 4 交付提交，即本记录写入前的 HEAD）。本检查点**不新增任何产品代码 / 测试**，只写本 spec 记录。

### 24.1 交付提交

`git log --oneline 0df826a0b..HEAD` 实测 5 条交付提交（Task 1–4），顺序与下表一致；每个提交逐个 `git log -1 --format="%h %s"` 核对：

| commit | 标题 | Task |
|---|---|---|
| `8175d4a61` | `feat(api): grow AgentFileSystem with ensureDir/atomicWrite/removeRecursive` | 1 |
| `0bbae4f28` | `fix(cli): sync the last hidden AgentFileSystem stub` | 1（修复轮） |
| `340e0c48b` | `refactor(common): sink acp background contracts into teampilot-common` | 2 |
| `f7bd4ef62` | `refactor(api): move McpCapability behind the filesystem port` | 3 |
| `3fb8ce40b` | `refactor(api): move acp background capabilities behind the filesystem port` | 4 |
| 本提交 | `docs: record 1B-9 completion (mcp + acp background capabilities behind the filesystem port)` | 5（本记录） |

（沿用 §22.1 / §23.1 约定：记录提交自身的短哈希不写入自身正文，以「本提交」指代；实际短哈希见 `task-5-report.md` 与交付回执。）`git show --stat` 实测：Task 1 = **13 文件 +138/−1**（api 端口 +10 方法、生产 `Filesystem` +3 `@override`、10 个 api 测试 fake（9 文件）补 3 个 no-op、2 个 app 测试 fake），修复轮 = **1 文件 +6**（`claude_agent_definition_test.dart` 的隐藏 `_Stub`，即第 13 个 fake）；Task 2 = **5 文件 +94/−78**（2 个纯数据文件 byte-identical 下沉 common，35 / 43 行；common barrel +2 export；2 个 app facade 替换）；Task 3 = **17 文件 +111/−90**（api 契约 +35、api barrel +1、app 契约 → facade、9 个实现文件 / 10 个类 +3 个 helper + 2 个测试 fake）；Task 4 = **10 文件 +71/−57**（api 契约 2 个、barrel +2、app facade 2 个、3 个多接口实现 + 2 个 probe/source）。各提交文件数之和 **46**，`git diff --name-only 0df826a0b..3fb8ce40b` 去重后**净改动 45 个路径**（`client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart` 被 Task 3 / Task 4 各追加一次 export）。

- 计划编写提交 `0df826a0b`（`docs: add Spec 1/1B-9 plan (mcp + acp background capabilities behind the filesystem port)`，`parents=b36cf2012`，`git show -s --format="%h parents=%p %s"` 实测）单列、**不计入交付提交**，是 `0df826a0b..HEAD` 的基点（Task 1 的父提交）。
- 启动前置 merge commit `b36cf2012`（`Merge branch 'main' into worktree-cli-agent-packages-1a`，parents `f6929cb03` + `58b8a31ce`，实测）单列：它是 1B-9 入口复核（§16.7 / §17.8 要求的当时主干全量 suite 基线确认，见 §23.6 末段与 `progress.md`），**不是 Task**。

### 24.2 验证（命令、退出码、计数，全部实测）

**Step 1 — 生成物、4 包、门禁、analyze（本 Task 实跑）**：

- `cd <worktree>/client && sha256sum packages/teampilot-agents/teampilot-agents-bundle/lib/register_all.g.dart` → `e5777f2bf5034d08ca83b87aa785a58cae05670cafd07cb400b63735a634f985`（与 §23.2 / §22.2 / progress.md 基线一致，**未漂移**）。
- 4 包 suite（`RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package <dir>`，逐个实跑、**退出均 0**）：**common `+29` / api `+44` / claude `+5` / bundle `+10`**，全部 `All tests passed!`。api 由 1B-8 的 **43 → 44**，增量即 Task 1 的契约测试 `AgentFileSystem exposes the write operations mcp needs`（`ensureDir` → `atomicWrite` → `readString` 可见 → `removeRecursive` → `readString` 为 null）。
- 边界门禁（同 Task 3 / Task 4）：`--package packages/teampilot-agents/teampilot-agents-bundle test/agent_boundary_test.dart` → `00:00 +8: All tests passed!`（**8/8**），退出 0。配套静态核查：`grep -rn "package:teampilot/" packages/teampilot-agent-api/lib` = **0 行**、`grep -rn "package:teampilot_agent" packages/teampilot-agent-api/lib` = **0 行**（自引用仅限包内相对 import）；api `pubspec.yaml` 依赖仍为白名单 `flutter` / `path` / `teampilot_common` / `ai_message_core`；`lib/ports.dart` 仅 `export 'src/agent_ports.dart'`，`src/agent_ports.dart` 只 import `path` + `teampilot_common`（**零 Flutter**）。
- 内层 `flutter analyze --no-fatal-infos --no-fatal-warnings` → **退出 0**、`82 issues found. (ran in 11.0s)`、`error •` 计数 **0**（**82 / 0 为 merge-main 后基线**；1B-8 时为 83，merge main 后降 1，progress.md 已记，非本检查点改动）。
- 定向复跑（本 Task 实跑，非仅结转报告）：Task 1 的 3 文件集 `test/services/cli/agent_registration_test.dart` + `.../history/host_wiring_test.dart` + claude `test/roster_activity_capability_test.dart` → `00:01 +11: All tests passed!`；Task 3 的 `test/services/mcp test/services/cli/registry/mcp_writers` → `00:05 +76: All tests passed!`、`test/services/cli` → `01:20 +1467: All tests passed!`；Task 4 的 acp 替换集（claude / qoder transcript + cursor liveness + `test/cubits/chat/acp/acp_chat_runtime_cubit_test.dart`）→ `00:07 +137: All tests passed!`。**记录实际值**：Task 4 brief 建议的 `test/services/chat/launch/connect/acp_runtime_attach_test.dart` 不存在，实际跑的是 Task 4 报告的替换集 **+137**（`progress.md` 记的 `+13` 是单文件级复跑，非该集）；本 Task 首跑误将不存在的 `test/services/cli/registry/capabilities/acp_runtime_attach_test.dart` 列入集合导致 `loading` 失败（EXIT=1），系命令路径错误、非代码问题，按真实替换集重跑得上述 `+137`。
- `git diff --check` 退出 0（clean）。

**Step 2 — 全量 suite（唯一一次真实后台运行）**：

```
cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart > /tmp/1b9-full-suite.log 2>&1; echo "EXIT=$?" | tee -a /tmp/1b9-full-suite.log
```

后台运行至真实完成，实测耗时 **874s（14m34s）**，日志 `/tmp/1b9-full-suite.log`（含 ANSI 控制字节，统计用 `grep -a`）。**实测 EXIT=1**；末行 **`14:21 +12610 ~2 -3: Some tests failed.`**；`[E]` 标记 **3** 处、`Some tests failed` **1** 处、`Address already in use` **0** 处。日志末尾 `Failing tests:` 清单**恰好 3 条**：

1. `test/pages/onboarding/work_home_step_test.dart: saving SSH profile alone does not call onBound`
2. `test/pages/startup_gate_test.dart: save does not clear gate`
3. `test/integration/home_unreachable_boot_test.dart: app_shell home-resilience wiring (source pins) cubit/coordinator hooks read the live home id`

**与入口复核基线比对（`/tmp/1b9-entry-suite.log`：`17:06 +12610 ~2 -3: Some tests failed.`、EXIT=1、同一 3 条）**：失败集合**逐条相同**（同一文件、同一测试名、同一断言差异 `Expected: contains 'profileId == activeHomeProfileId'`），**未出现第 4 类失败**，无 `loading` 抖动、无端口占用，`-3` 与 `~2` 均与入口一致，通过数 `+12610` 亦相同。判据成立 → **baseline-consistent，状态 `DONE_WITH_CONCERNS`**（suite 非绿但无新增失败）。**不修产品代码 / 测试、不重跑全量追绿、不发明豁免**。这 3 个失败是 main 基线自身不一致（测试期望 `app_shell.dart` 含 `profileId == activeHomeProfileId`，merge 树上的 `app_shell.dart` 不含该串），**非环境噪声、非 1B-9 回归**，由 main 侧修复；1B-9 不修、**未授予任何全量 suite 失败豁免**。

**收尾**：锁文件提交前以 `git checkout --` 还原（`client/pubspec.lock` + `client/packages/teampilot-agent-api/pubspec.lock` + `client/packages/teampilot-common/pubspec.lock` + 2 个 `client/packages/teampilot-agents/*/pubspec.lock`），`git status --short` 为空，**worktree 干净**（提交前复核；4 包 / 门禁实跑会改写包内 lock，故在定向复跑后统一还原）。

### 24.3 设计裁决记录

**(1) 端口按「真实写消费者」从 7 → 10 方法，而不是让 mcp 留在 app**。实测 fs 方法并集：9 个文件 / 10 个 `McpCapability` 实现 + `metadata_mcp_merge.dart` + `mcp_credentials_store.dart` + `mcp_project_cleanup.dart` 的全部文件系统调用恰为 `pathContext / stat / readString / ensureDir / atomicWrite / removeRecursive`——**没有** `copyTree`、symlink、`createTempDir` 等重型成员。因此只补 3 个写方法（`ensureDir` / `atomicWrite` / `removeRecursive`）即可覆盖 mcp 的真实需求，端口扩张是定向的、不是「把实现留 app」的借口。反向代价也已测：生产 `Filesystem` **只需 3 个 `@override`**（`ensureDir` / `removeRecursive` / `atomicWrite` 早已在其声明中，Task 1 仅补注解，零新方法体），4 个 `Filesystem` 子类（local / sftp / wsl / overlay）零改动。

**(2) 两份 `acp_background_*` 契约是纯只读，故端口零额外增长，但数据文件必须先下沉 common**。probe / source 的 fs 成员实测为 `pathContext / stat / listDir / readString`，外加委托的 tail reader `readBytes / readBytesRange`（Task 1 时已是端口类型），**无任何写方法**，因此两个 factory 的形参换成 `AgentFileSystem` 不需要再扩端口。其数据文件（`enum` / 接口 / result，35 / 43 行）是纯数据、零 Flutter、零 app 依赖，Task 2 先 byte-identical 下沉 `teampilot-common/src/acp/`（5 文件 +94/−78，common barrel +2 export、2 个 app 路径改为 `//` 注释 + 单条 `export ... show ...`），Task 4 才端口化并迁 api——顺序保证了 api 侧契约不反向依赖 app。

**(3) `*Capability` 形参改动强制实现类进同一 commit（Dart 参数不变性），且全部是 type-only**。`McpCapability` 3 个形参 `Filesystem` → `AgentFileSystem`：**9 个实现文件 / 10 个类**（C1：`FlashskyaiMcpCapability` 与 `ClaudeMcpCapability` 同住 `claude/capabilities/mcp.dart`，不在 `flashskyai/`）+ **2 个测试 fake** 必须同 commit 改签名，否则编译失败（`override` 参数类型不允许宽化/窄化）。acp 侧 **3 个多接口实现**（claude / qoder → `AcpBackgroundTranscriptCapability`，cursor → `AcpBackgroundLivenessCapability`）+ **2 个 probe/source**（`projects_jsonl_background_transcript.dart`、`cursor/capabilities/acp_background_liveness.dart`）同样同 commit。所有改动仅类型 / import，无逻辑、无 cast、无 `noSuchMethod` 兜底。`mcp_capability.dart` 的 **18 个下游 lib importer**：**9 个是上述实现**，**9 个（5 个 `*_tool.dart`、`team_generation_compatibility.dart`、`session_connect_orchestrator.dart`、`mcp_registry_service.dart`、`cli_resource_provisioner.dart`）零改动**；零改动门禁成立有真实原因——`Filesystem implements AgentFileSystem`（子类型方向）且 `CliCapability = AgentCapability`（typedef 同一性），不是靠 `dynamic`。

**(4) merge 带来 `grok` CLI（9 → 10），Task 1 的实现者枚举也从 11/12 修正到 13 个测试 fake**。`b36cf2012` merge 新增 grok，CLI 计数 9 → 10，`McpCapability` 实现随之 **9 文件 / 10 类**（grok 也实现）；1B-8 记录里的「9 CLI」在本检查点后应读作 **10**。Task 1 的枚举实际找到 **13 个测试 fake**（brief 具名 11 + 2 个多行 `implements ... AgentFileSystem, ...` 的隐藏 `_Stub`：`test/services/cli/agent_registration_test.dart:127`、`packages/teampilot-agents/teampilot-agent-claude/test/claude_agent_definition_test.dart`），加上生产 `Filesystem` 共 14 个实现面。**两个如实的计划缺陷**：(a) Task 1 的 brief 与单行 grep 都少算实现者，且**根 `flutter analyze` 排除 `packages/**`**，所以它从未证明包作用域可编译——实为一次包作用域 `dart analyze` + 逗号式多行 grep 才暴露 `_Stub`（首个 `error • non_abstract_class_inherits_abstract_member` 即来自它）；(b) Task 3 的 brief 说「9 个实现」，实际是 **10 个类**（`FlashskyaiMcpCapability` 藏在 `claude/capabilities/mcp.dart`）。两者均由 tooling 当场拦下并修正，未改动任何契约语义。今后端口变更的枚举配方固定为：`grep "implements .*AgentFileSystem"` **加**逗号形式多行 grep，并以**包作用域 `dart analyze`** 而非根 analyze 为准。

### 24.4 `SDD-1B9-SCOPE-01`（1B-9 正式范围裁定）

**裁定**：§23.5 的 **(a) 已由本检查点完成**——端口 **+3 写方法**（7 → 10），`mcp_capability`、`acp_background_liveness_capability`、`acp_background_transcript_capability` **三份契约迁入 `teampilot-agent-api`**（app 侧留 `//` 注释 + 单条 `export ... show ...` facade），**全部实现者已重定型为 `AgentFileSystem`**，acp 数据文件先下沉 `teampilot-common`。**(b) 分页读取器宿主 hook + isolate worker 归属**、**(c) `AgentPorts` 装配 + `ClaudeTerminalBehavior` / `ClaudeChatInteraction` 进 claude 包**（需 §20.5(c) 的 registry 生产接线桥）为**具名 defer，移交 1B-10**（精确入口见 §24.5）。**(e)**（`CliTool → AgentId`、`Agent*` 重命名、UI → `AgentUiFactory`、legacy adapter、facade 清理）**仍归 Spec 10**，1B 系列不碰。

**本裁定是「计划阶段范围裁定」，不是全量 suite 失败豁免，不授予任何豁免**。全量 suite 的失败集合按 §24.2 如实记录（EXIT=1、恰好 3 个 main 基线失败、无新增失败、无 waiver），与本裁定的 (b)(c) defer **无关**；defer 的理由是可独立验收边界（分页读取器需 isolate worker 归属决策，`AgentPorts` 装配需 registry 接线桥），不是「测试不绿所以不做了」。

**计数修正（承接 §24.3(4)）**：1B-8 记录中的「9 CLI」现为 **10**（merge 新增 grok）；`McpCapability` 实现为 **9 文件 / 10 类**；`AcpBackgroundLivenessCapability` 1 个实现（cursor）、`AcpBackgroundTranscriptCapability` 2 个（claude / qoder），均为多接口形式。

### 24.5 1B-10 精确入口（写实、非占位）

- **(a) `AgentPorts` 装配（`AppAgentLogger` 注入）+ `ClaudeTerminalBehavior` / `ClaudeChatInteraction` 进 `teampilot-agent-claude`**：这是 Spec 1「实现进包」的**最后一块**。前置是 §20.5(c) 的 registry 桥接——`CliBootstrap` / `app_shell` 构造 `AgentContext`、注入 8 组端口、打通生产 `registerAllAgents`。当前 `AgentContext(` 与 `AgentPorts` 在 `client/lib` 的生产装配引用为 **0**，故必须先接线、再迁实现，二者同一检查点内按「先桥接、后进包」顺序做。
- **(b)** 为 `jsonl_transcript_page_reader.dart` 补 `AiTranscriptPageReader` 侧**宿主 hook** 并决定 **isolate worker 归属**（`jsonl_page_worker.dart`），然后才能使其离开 app。该文件本身已全程 `AgentFileSystem`（5 处），剩余阻塞只有宿主 hook 与 worker 归属两项决策。
- **(c)** 若 1B-10 改动 host wiring（claude / flashskyai 默认 resolver 的 classifier 注入、`AgentContext` 构造路径），**先重跑 `test/services/cli/registry/capabilities/history/host_wiring_test.dart`**（首道门禁的后续动作，1B-8 建立、1B-9 未触碰该路径）。
- **(d)** `CliTool → AgentId` 身份迁移、`Agent*` 重命名、UI → `AgentUiFactory`、legacy adapter、过渡 facade 清理**仍归 Spec 10 / §22.5(f) / §23.5(e)**，1B-10 不碰。
- **(e)** 3 个 main 侧基线失败（`work_home_step_test.dart` / `startup_gate_test.dart` / `home_unreachable_boot_test.dart`）**由 main 侧修复**；1B-10 启动时按 §16.7 / §17.8 重新确认主干全量 suite，若 main 已修则基线随之更新，若未修则继续按「恰好这 3 条」比对。

### 24.6 gate status

**Global Constraints 逐条满足情况**：

| 约束 | 状态 | 实测 |
|---|---|---|
| 只在 worktree `cli-agent-packages-1a` 内操作、不碰 main checkout | ✅ | 全部命令以该 worktree 绝对路径执行；主 checkout 未被写入 |
| 不直接调用 `flutter test`；测试一律经 `run_tests.dart`（且 `RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1`） | ✅ | 4 包 / 门禁 / 4 次定向 / 全量均经 runner |
| 内层 `flutter analyze --no-fatal-infos --no-fatal-warnings` 退出 0、`error •` 0 | ✅ | `82 issues found.`，`error •` = 0（merge-main 基线） |
| `register_all.g.dart` byte-identical，sha256 `e5777f2b…f985` | ✅ | `sha256sum` 实测一致、未漂移 |
| 边界门禁 8/8、api 零 `package:teampilot/` / 零 `package:teampilot_agent` 自引用 | ✅ | `+8: All tests passed!`；两处 grep 均 0 行；api 依赖白名单与 `ports.dart` 零 Flutter 复核通过 |
| api 依赖白名单 / `ports.dart` 零 Flutter / facade = `//` 注释 + 单条 `export ... show ...` / 搬迁 byte-faithful | ✅ | Task 2 纯数据 byte-identical；Task 3 仅 imports / `implements` / 3 形参三类允许 hunk；Task 4 每文件仅 imports / `implements` / 1 形参 |
| 锁文件提交前 `git checkout --` 还原；不提交 `pubspec.lock` / `build/` | ✅ | 显式还原 5 个 lock 路径，`git status --short` 为空 |
| 仅显式路径提交、每 Task 单 commit、不用 `git add -A` / `commit -a` | ✅（如实） | Task 2/3/4 各单提交；Task 1 因 1 个隐藏 `_Stub` 漏改产生修复提交 `0bbae4f28`（同 Task 的修复轮，非新 Task）——计划「每 Task 单 commit」在此有 1 次事实偏差，已在 progress.md 与 §24.1 如实记录；Task 5 仅本 spec 文件 |
| 不 merge、不开 PR；每个 commit 可编译 | ✅ | 无 merge / PR；4 个交付提交各自 analyze 0 error、包的定向 suite 全绿 |
| 全量 suite 只跑一次、后台、记录真实 EXIT / 末行 / 三项计数；不改产品代码 / 测试去变绿、不发明豁免 | ✅（如实） | 一次真实后台运行 874s，EXIT=1、`14:21 +12610 ~2 -3: Some tests failed.`、`[E]`3 / `Some tests failed`1 / `Address already in use`0 |
| `git diff --check` clean、无占位符、commit 哈希对 git 核对 | ✅ | 退出 0；§24.1 哈希逐个 `git log -1` 核对；§24 全文经占位符扫描通过（含 4 类占位词与必填项 `N/A`） |
| append-only：§24 追加于 §23 之后，不改动任何更早章节 | ✅ | 仅在文件末尾追加 §24，§1–§23 字节未变 |

`flutter analyze` **82 issues / 0 errors**、生成物 unchanged、boundary gate **8/8**、锁文件已还原、**worktree 干净**（提交后复核）、每个 commit 可编译、全量 suite 与基线 3 失败集合**逐条一致**（无新增失败）。

**全量 suite 失败如实结转**：3 个 main 基线确定性断言失败（`work_home_step_test.dart` / `startup_gate_test.dart` / `home_unreachable_boot_test.dart`）由 **main 侧修复**；1B-9 **不修、未授予豁免**、不改任何产品代码 / 测试；状态 `DONE_WITH_CONCERNS`（suite 非绿但无新增失败）。本记录**不是**「全量 suite 失败豁免」，不沿用 1B-1～1B-8 的任何既有裁决。

**本检查点 ledger 的 deferred minors（据 `.superpowers/sdd/2026-11-12-cli-agent-packages-1b-9/progress.md`，如实结转、非本检查点修）**：
- **Task 1**：(i) `agent_ports_test.dart` 的 `_FakeFileSystem.dirs` 由 `ensureDir` 写入但**从未断言**（契约测试只走 `atomicWrite` → `readString` → `removeRecursive`），是弱断言、非错误，后续可补一条 `expect(fs.dirs, contains('/a/b'))`；(ii) `session_history_context_test.dart` 的 3 个新成员与相邻成员之间**未留空行**（纯排版）；(iii) 计划缺陷见 §24.3(4a)：brief / 单行 grep 少算实现者，根 analyze 不覆盖 `packages/**`。
- **Task 2**：(i) 报告的「post-facade re-verification」证据把 7 行 facade 与 35 行 common 文件对比，**不可能**以 0 退出（report-only 假证据；不变量本身已被独立复核为真）；(ii) facade 注释写 `package:teampilot_common/acp`（**不存在**该 entrypoint，真实导出是 `teampilot_common.dart`）；(iii) common barrel 的 `src/acp/` 分组追加在 `claude_family/` 之后、**无分组标题**（纯排版）。
- **Task 3**：(i) 报告称「18 downstream、zero changed」，实际是 **18 = 9 实现 + 9 未改**（措辞，非事实错误）；(ii) 报告 api analyze「3 issues」应为**分作用域**记（lib = 1、test = 2）；(iii) grok `_readTomlMap` 被 `dart format` 重排（**函数体完全相同**）；(iv) brief 名单之外多改 **2 个测试 fake**（参数不变性强制，已在报告披露）。
- **Task 4**：(i) 引用风格写成 `(Spec 1/1B-9)` 而非 `§5.2`（不一致）；(ii) brief 的行数已过期（记 21 / 22 行，实为 29 / 33 行）；(iii) 两个 barrel export 追加在文件末尾（brief 明确要求 append，符合约束但与 Task 2/3 的分组风格不一致）；(iv) facade 注释指向真实入口 `teampilot_agent_api.dart`，与 Task 2/3 facade 注释的非真实 entrypoint 并存（同一清理项）。
- **跨 Task（§24.3(4)）**：`McpCapability` 实现计数以 **9 文件 / 10 类** 为准；CLI 计数以 **10** 为准。上述均为报告 / 注释 / 排版层面，**零产品代码或契约语义影响**，不阻塞 1B-9 交付，统一在 Spec 10 的 facade / 注释清理或对应后续检查点处理。

**1B-9 交付完成**（`AgentFileSystem` 7 → 10 写方法、`McpCapability` 与 2 份 `acp_background_*` 契约迁入 api、acp 数据文件先下沉 common、全部实现者同 commit 重定型；§23.5(a) 完成、(b)(c) 具名 defer 至 1B-10、(e) 归 Spec 10；全量 suite 与入口基线的 3 个 main 侧失败逐条一致、无新增失败、未授予豁免）。1B-10 精确入口见 §24.5。

## 25. 1B-10 完成记录（`ClaudeTerminalBehavior` 进 claude 包；1B 系列收尾）

日期 2026-11-13。Task 2 起点（BASE）= `50e2040ca`（Task 1 修复轮交付提交，即本记录写入前的 HEAD）。本检查点**不新增任何产品代码 / 测试**，只写本 spec 记录；验收对象是 Task 1 的交付物与整条 1B 系列的最后一次 gate 复核。

### 25.1 交付提交

`git log --oneline 7c249340a..50e2040ca` 实测 **2 条交付提交**（Task 1 实现 + Task 1 修复轮；区间止于 Task 1 修复轮，不含本记录提交），逐条 `git log -1 --format="%h %s"` 核对：

| commit | 标题 | Task | `git show --stat` |
|---|---|---|---|
| `3f19258fb` | `refactor(agent-claude): move ClaudeTerminalBehavior into the claude package` | 1 | 4 文件 **+67 / −40**（claude 包新增 38 行实现、barrel +1、契约测试 24 行；app 文件被改成 4 行 facade） |
| `50e2040ca` | `fix(cli): keep the app-side ClaudeTerminalBehavior instead of an app→agent-package facade` | 1（修复轮） | 1 文件 **+40 / −4**（app 侧恢复原实现） |
| 本提交 | `docs: record 1B-10 completion and close the 1B series` | 2（本记录） | 仅本 spec 文件 |

**「每 Task 单 commit」在 1B-10 有 1 次事实偏差（如实记录）**：Task 1 是 **2 个提交**。原因不是执行疏漏，而是计划把 1B-6…1B-9 的「app 路径 → facade re-export」模式错误地套到 **agent 包**上（缺陷分析见 §25.3(2)）；修复轮 `50e2040ca` 把 app 侧恢复为 BASE 原文件。其性质与 1B-9 Task 1 的修复提交 `0bbae4f28` 相同：同一 Task 的修复轮，不是新 Task。1B-10 因此是 2 条交付提交 + 1 条本记录提交。

字节校验：`git diff 7c249340a:client/lib/services/cli/claude/capabilities/terminal_behavior.dart HEAD:client/lib/services/cli/claude/capabilities/terminal_behavior.dart | wc -l` → **0**，app 侧文件与 Task 1 之前完全一致。

- 计划编写提交 `7c249340a`（`docs: add Spec 1/1B-10 plan (ClaudeTerminalBehavior into the claude package; close the 1B series)`，`parents=485da1698`，`git show -s --format="%h parents=%p %s"` 实测）单列、**不计入交付提交**，是 `7c249340a..HEAD` 的基点（Task 1 的父提交）。
- 启动前置 merge commit `485da1698`（`Merge branch 'main' into worktree-cli-agent-packages-1a`，parents `fdee96b2c` + `ec33af373`，实测）单列：它是 1B-10 入口复核（§16.7 / §17.8 要求的主干全量 suite 基线确认）所用 merge，**不是 Task**。

### 25.2 验证（命令、退出码、计数，全部实测）

**Step 1 — 生成物、4 包、门禁、analyze（本 Task 实跑）**：

- `cd <worktree>/client && sha256sum packages/teampilot-agents/teampilot-agents-bundle/lib/register_all.g.dart` → `e5777f2bf5034d08ca83b87aa785a58cae05670cafd07cb400b63735a634f985`（与 §15.1 起的全系列基线一致，**未漂移**）。
- 4 包 suite（逐个 `RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package <dir>`，**退出均 0**、末行均 `All tests passed!`）：

| 包 | 实测计数 | 与 1B-9 比 |
|---|---|---|
| `packages/teampilot-common` | **+29** | 不变 |
| `packages/teampilot-agent-api` | **+44** | 不变 |
| `packages/teampilot-agents/teampilot-agent-claude` | **+6** | 5 → 6（+1 即 Task 1 新增的 `terminal_behavior_test.dart`） |
| `packages/teampilot-agents/teampilot-agents-bundle` | **+10** | 不变 |

- 边界门禁：`--package packages/teampilot-agents/teampilot-agents-bundle test/agent_boundary_test.dart` → `00:00 +8: All tests passed!`（**8/8**），退出 0。配套静态核查：`grep -rn "package:teampilot/" packages/teampilot-agents/teampilot-agent-claude/lib` = **0 行**；`grep -rn "package:teampilot_agent" client/lib | grep -v teampilot_agent_api` = **1 行**，且是 `services/cli/claude/capabilities/native_commands.dart:3` 的**注释**（无 app 文件 import 具体 agent 包）；`grep -c teampilot_agent_claude client/pubspec.yaml` = **0**（claude 包只经 bundle 传递依赖，见 §25.3(2)）。
- 内层 `flutter analyze --no-fatal-infos --no-fatal-warnings` → **退出 0**、`82 issues found. (ran in 13.5s)`、`error •` 计数 **0**。修复轮把计划 facade 引入的 `depend_on_referenced_packages`（曾 83 条）消除，回到 82 条非致命基线。
- `git diff --check` 退出 0（clean）。

**Step 2 — 全量 suite（唯一一次真实后台运行）**：

```
cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart > /tmp/1b10-full-suite.log 2>&1; echo "EXIT=$?"
```

后台运行至真实完成，墙钟 **15m10s**，日志 `/tmp/1b10-full-suite.log`（含 ANSI 字节，统计用 `grep -a`）。**实测 EXIT=1**；末行 **`14:53 +12611 ~2 -3: Some tests failed.`**；`[E]` 标记 **3** 处、`Some tests failed` **1** 处、`Address already in use` **0** 处。`Failing tests:` 清单恰好 3 条：

1. `test/pages/onboarding/work_home_step_test.dart: saving SSH profile alone does not call onBound`
2. `test/pages/startup_gate_test.dart: save does not clear gate`
3. `test/integration/home_unreachable_boot_test.dart: app_shell home-resilience wiring (source pins) cubit/coordinator hooks read the live home id`

**与基线比对**（`/tmp/1b9-full-suite.log`：`14:21 +12610 ~2 -3: Some tests failed.`、EXIT=1、同一 3 条）：失败集合**逐条相同**（同一文件、同一测试名、同一断言差异 `Expected: contains 'profileId == activeHomeProfileId'`），**无第 4 类失败**、无 `loading` 抖动、无端口占用。通过数 **+12611** 较基线 **+12610** 多 1：1B-10 只新增 claude 包测试（不在全量 suite 内）与 spec，该 +1 来自启动前置 merge `485da1698` 引入的 main 侧改动——具体为 `client/test/services/chat/rewind/seat_rewind_store_test.dart` 的 `test(` 由 15 增至 16（merge 在 main 侧新增一个用例），非本检查点新增用例、亦非失败集合变化。判据成立 → **baseline-consistent，状态 `DONE_WITH_CONCERNS`**。这 3 个失败是 main 基线自身不一致（测试期望 `app_shell.dart` 含 `profileId == activeHomeProfileId`，merge 树上不含该串），由 main 侧修复；1B-10 **不修产品代码 / 测试、不重跑追绿、不发明豁免**。

**收尾**：锁文件（`client/pubspec.lock`、`client/packages/teampilot-agent-api/pubspec.lock`、`client/packages/teampilot-common/pubspec.lock`、`client/packages/teampilot-agents/teampilot-agent-claude/pubspec.lock`、`client/packages/teampilot-agents/teampilot-agents-bundle/pubspec.lock`）以 `git checkout --` 显式还原；`git status --short` **为空**，worktree 干净。

### 25.3 设计裁决记录

**(1) `ClaudeTerminalBehavior` 的进包判据是「零 app 实体依赖」，不是依赖条数。** app 侧原文件 40 行、3 条 import：`fullscreen_cr_ack_config.dart` 与 `fullscreen_input_readiness.dart` 是 1B 阶段的 transitional facade（分别 `export ... show FullscreenCrAckConfig, FullscreenCrAckStrategy` / `show FullscreenInputReadiness, ...`），`terminal_behavior_capability.dart` 是契约 facade（`export ... show CtrlCTurnInterrupt, TerminalBehaviorCapability, TerminalPathDropBehavior, ...`）。三者指向的符号全部由 api barrel `teampilot_agent_api.dart` 导出（`src/capabilities/terminal_behavior_capability.dart`、`src/terminal/fullscreen_cr_ack_config.dart`、`src/terminal/fullscreen_input_readiness.dart`），实现只消费 `TerminalBehaviorCapability`，不碰 `CliTool` / `BuildContext` / app service。因此正文 byte-faithful 搬进 `teampilot-agent-claude/lib/src/terminal_behavior.dart`（38 行；唯一改动是 3 条相对 import → 单条 `package:teampilot_agent_api/teampilot_agent_api.dart`），barrel 追加 `export 'src/terminal_behavior.dart';`。消费方 `claude_tool.dart:57,92` 仍 `const ClaudeTerminalBehavior()`（app 侧实现），**零改动**。

**(2) PLAN DEFECT（如实记录）：把 1B-6…1B-9 的「app 路径 → facade re-export」模式泛化到 agent 包是错的。** 1B-6…1B-9 的 facade 都指向 **api / common**（§1 的依赖方向允许 app → api / common / bundle）；`teampilot-agent-claude` 是**具体 agent 包**，app 对它的任何 import / export 都违反 §1。实测三处证据：
- `client/pubspec.yaml` 没有 `teampilot_agent_claude` 依赖（app 只直接依赖 `teampilot_agent_api` / `teampilot_agents_bundle`），Task 1 第 0 轮的 facade 因此触发 `depend_on_referenced_packages`，`flutter analyze` 82 → **83**；
- §19.3#4 已有正确先例：`ClaudeRosterActivityCapability` 进包时保留 app 侧原实现 + claude 包内副本，共享 api 契约，Spec 10 收敛；
- 该 facade 若保留，app 会在编译期直接依赖具体 agent 包，破坏 §1 / §3 D1 的隔离语义。

修复轮 `50e2040ca` 把 app 文件按 `git checkout 7c249340a --` 恢复为**原实现**（40 行、3 条相对 import），claude 包副本保留；两份实现共享 `TerminalBehaviorCapability` 契约。**两份副本可能在 Spec 10 前漂移**——在 §19.3#4 先例下接受，与 `ClaudeNativeCommands`（`native_commands.dart:3` 已带 "keep in sync until Spec 10" 注释）同类风险，由 claude 包 `terminal_behavior_test.dart` 守住包内副本。

**(3) `ClaudeChatInteraction` 不能进包，不是遗漏而是硬依赖。** `client/lib/services/cli/claude/capabilities/chat_interaction.dart` 的实现引用 `RuntimeEventCapability` 的 `RuntimeEventEnvelopeDraft.cli`，其类型是 app 枚举 `CliTool`（`services/agent_runtime/runtime_event.dart:26,37,46,57,63,72,76,82,98`），而 `runtime_event.dart` 是 app 实体（`import '../../models/team_config.dart'`，`CliTool` 定义于 `models/team_config.dart:19`）；同文件还依赖 `models/hook_entry.dart`。`CliTool → AgentId` 是 §24.5(d) / §22.5(f) / §23.5(e) 明确归 **Spec 10** 的身份迁移。**不通过 cast、不通过改 runtime-event API 绕过**：任何一条都会把 app 枚举身份泄漏进 agent 包，或提前锁定 Spec 10 的接口形状。故 `ClaudeChatInteraction` 具名 defer 到 Spec 10。

**(4) 8 组端口的生产装配继续 defer，§18.7 的「无消费者 = 死代码」裁定仍成立（以 1B-10 实测复核）。** 8 组端口为 `AgentStorage` / `AgentFileSystem` / `AgentProcessRunner` / `AgentModelCatalog` / `AgentAcpRuntime` / `AgentHookRuntime` / `AgentLocalization` / `AgentLogger`（`packages/teampilot-agent-api/lib/src/agent_ports.dart`）。实测 app 生产实现只有 **2 个**：`Filesystem implements AgentFileSystem`（`services/io/filesystem.dart:87`）与 `AppAgentLogger implements AgentLogger`（`services/cli/registry/agent_ports/app_agent_logger.dart:8`）；其余 **6 个**只有测试 `_Noop*`（`packages/teampilot-agent-api/test/agent_context_test.dart` 的 `_NoopStorage` / `_NoopProcessRunner` / `_NoopModelCatalog` / `_NoopAcpRuntime` / `_NoopHookRuntime` / `_NoopLocalization`）。同时 `AgentContext(`、`AgentPorts(`、`registerAllAgents` 在 `client/lib` 的生产引用均为 **0**。写 6 个无消费者的实现仍是死代码；真正接线需要 §20.5(c) 的 registry 桥接（`CliBootstrap` / `app_shell` 构造 `AgentContext`，新旧 `CliToolRegistry` ↔ `AgentRegistry` 并存），而 `CliBootstrap` / `app_shell.dart` / `built_in_cli_tools.dart` 是 1B-1/1B-2 明令**禁改文件**，且会改变运行时行为（§1 非目标）。故 defer 到 Spec 10。

**carry-forward 两项已由前序提交完成，不是本检查点修（如实记录）**：§19.3#5 的 `McpServerSpec._payloadHash` 顺序不敏感修复由 `739218760`（`fix(common): make McpServerSpec map hashing order-insensitive to match == semantics`）完成；§19.3#7 的 capability 生命周期契约由 `6bec8f03e`（`docs: document capability-lifetime contract and tighten 1B-5 §20 sizing`）落地。两者均为 HEAD 的祖先（`git merge-base --is-ancestor` 实测）。

### 25.4 `SDD-1B10-SCOPE-01`（1B 系列正式收尾裁定）

**裁定**：1B 系列中**不依赖 Spec 10、不改变运行时行为**的项已全部收敛，1B-10 是 1B 系列的**最后一个检查点**；`ClaudeTerminalBehavior` 是最后一块可搬的实现。以下为**全部**剩余具名项与归属，均不在 1B 系列继续做：

| # | 剩余项 | 归属 | 约束依据 |
|---|---|---|---|
| 1 | `ClaudeChatInteraction` 进 `teampilot-agent-claude` | **Spec 10** | 依赖 `CliTool → AgentId`（§25.3(3)、§24.5(d)） |
| 2 | 8 组端口生产装配 + `CliBootstrap` / `app_shell` 构造 `AgentContext` + §20.5(c) registry 桥接（旧 `CliToolRegistry` ↔ `AgentRegistry`） | **Spec 10 / §20.5(c)** | 无消费者死代码（§18.7）、禁改文件、运行时行为（§1 非目标）（§25.3(4)） |
| 3 | 分页读取器宿主 hook + isolate worker 归属（`jsonl_transcript_page_reader.dart` / `jsonl_page_worker.dart`） | **Spec 10** | `AiTranscriptPageReader` 宿主 hook 与 worker 归属未决策（§22.5(d)、§23.5(b)） |
| 4 | `CliTool → AgentId` 身份迁移（409 文件级） | **Spec 10** | §19.4 / §22.5(f) / §23.5(e) |
| 5 | `Agent*` 重命名（能力接口与端口命名统一） | **Spec 10** | §20.5(b) |
| 6 | 3 个 Flutter UI → `AgentUiFactory` | **Spec 10** | §20.5(c) |
| 7 | 8 个旧 CLI legacy adapter 进同一 `AgentRegistry` | **Spec 10** | §9 / §20.5(c) |
| 8 | 过渡 facade 清理（app 侧 `//` + `export ... show`）、arb 补键、注释修正 | **Spec 10** | §20.5(c)、§24.6 deferred-minor 批量归属 |
| 9 | 全量测试随身份迁移重写 | **Spec 10** | 与 #4 同批 |
| 10 | app↔package 双份实现收敛（`ClaudeTerminalBehavior`、`ClaudeNativeCommands`；含 `ClaudeTool` 改指向包定义 / 或删除包内副本） | **Spec 10** | 两份是**重复实现**而非 facade（§25.3(2)、§19.3#4 先例），#8 的 facade 清理不覆盖 |

**本裁定是计划阶段的架构范围裁定，不是全量 suite 失败豁免。** 全量 suite 的失败按 §25.2 如实记录（EXIT=1、恰好 3 个 main 基线失败、无第 4 类、无 waiver），与上表的 defer **无关**；defer 的理由是每一项都有可指认的硬依赖（身份、宿主 hook、禁改文件、运行时行为），不是「测试不绿所以不做了」。**未授予、也不扩大任何 suite 失败豁免。**

### 25.5 Spec 10 入口（写实、非占位）

- **(a) `CliTool → AgentId` 身份迁移**：含把 `CliTool` 从 app 实体中解耦 / 下沉——`services/agent_runtime/runtime_event.dart`（`RuntimeEventEnvelopeDraft.cli` / `RuntimeEventEnvelope.cli`）、`models/hook_entry.dart`、`models/team_config.dart`；终态删除 `CliTool.values` 穷尽 switch / 静态 keyed map / `decode` 兜底（§3 D4）。这是 (b) 的前置。
- **(b) `ClaudeChatInteraction` 进 `teampilot-agent-claude`**：依赖 (a)；迁移后 app 侧保留原实现 + 包内副本，或直接切换（由 Spec 10 决定收敛方式）。
- **(c) 8 组端口 app 适配器 + 生产装配**：补齐 `AgentStorage` / `AgentProcessRunner` / `AgentModelCatalog` / `AgentAcpRuntime` / `AgentHookRuntime` / `AgentLocalization`（`AgentFileSystem` / `AgentLogger` 已存在）；`CliBootstrap` / `app_shell` 构造 `AgentContext` 并注入端口；实现 §20.5(c) 的 registry 桥接（旧 `CliToolRegistry` ↔ `AgentRegistry` 双注册过渡），打通生产 `registerAllAgents`。
- **(d) 分页读取器宿主 hook + isolate worker 归属**：为 `jsonl_transcript_page_reader.dart` 补 `AiTranscriptPageReader` 侧宿主 hook，决定 `jsonl_page_worker.dart` 的 isolate 所有权，然后迁出 app（§22.5(d) / §23.5(b)）。
- **(e) UI / legacy / facade 收尾**：3 个 Flutter UI → `AgentUiFactory`；8 个旧 CLI legacy adapter 进同一 `AgentRegistry`；清理全部过渡 facade（app 侧 `//` 注释 + `export ... show ...`）与 §24.6 / §25.6 结转的注释 / 排版 minors；补 arb 键；全量测试随身份迁移重写并跑绿。另含 **§25.4#10 的 app↔package 双份实现收敛**：`ClaudeTerminalBehavior` 与 `ClaudeNativeCommands` 各有 app 侧与 claude 包内两份**重复实现**（非 facade），需在 Spec 10 收敛为单一定义——`ClaudeTool` 改指向包定义，或删除包内副本，二选一并消除漂移风险。
- **(f) 3 个 main 侧基线失败**（`work_home_step_test.dart` / `startup_gate_test.dart` / `home_unreachable_boot_test.dart`）由 **main 侧修复**；Spec 10 动工时按 §16.7 / §17.8 在当前主干重新确认基线。

### 25.6 1B 系列 gate status

**1B 系列共 11 个检查点（1A + 1B-1…1B-10，与本 spec 章节编号 §15–§25 一一对应）最终状态**：

| 检查点 | 章节 | 交付主题 | 全量 suite（实测） | 收尾状态 |
|---|---|---|---|---|
| 1A | §15 | 骨架 / 生成器 / 4 包 | `+12300 ~2 -4`，EXIT=1 | 通过（`SDD-1A-RULING-01` 限定 4 条既有失败） |
| 1B-1 | §16 | 契约地基与依赖隔离门禁 | `+12317 ~2 -3`，EXIT=1 | 通过（`SDD-1B1-RULING-01`：2 loading + 1 端口噪声） |
| 1B-2 | §17 | 能力契约打通薄片 | `+12328 ~2 -1`，EXIT=1 | 通过（`SDD-1B2-RULING-01`：1 条 80ms 时序抖动） |
| 1B-3 | §18 | 共享纯 Dart 契约批量下沉 | `+12328 ~2 -1`，EXIT=1 | 通过（1 条 loading 抖动，单跑确认非回归） |
| 1B-4 | §19 | D2 端口倒置 + foundation 下沉 | `+12333 ~2`，EXIT=0 | 通过 |
| 1B-5 | §20 | capability 生命周期 + hashCode 真修 | `+12334 ~2`，EXIT=0 | 通过 |
| 1B-6 | §21 | 契约 / 数据 / 引擎重定位 + fs 端口 | `+12336 ~2`，EXIT=0 | 通过 |
| 1B-7 | §22 | `SessionHistoryContext` 端口倒置 | `+12334 ~2 -2`，EXIT=1 | 通过（`SDD-1B7-RULING-01`：端口占用 + loading） |
| 1B-8 | §23 | host-wiring 门禁 + `ResumeContext.fs` + `AiHistoryCapability` | `+12552 ~2 -3`，EXIT=1 | `DONE_WITH_CONCERNS`（3 main 基线失败） |
| 1B-9 | §24 | `mcp` + `acp_background_*` 端口化 | `+12610 ~2 -3`，EXIT=1 | `DONE_WITH_CONCERNS`（3 main 基线失败） |
| 1B-10 | §25 | `ClaudeTerminalBehavior` 进包 + 系列收尾 | `+12611 ~2 -3`，EXIT=1 | `DONE_WITH_CONCERNS`（3 main 基线失败） |

**Global Constraints 逐条满足情况（1B-10）**：

| 约束 | 状态 | 实测 |
|---|---|---|
| 只在 worktree `cli-agent-packages-1a` 内操作、不碰 main checkout | ✅ | 全部命令以该 worktree 绝对路径执行；主 checkout 未被写入 |
| 不直接调用 `flutter test`；测试一律经 `run_tests.dart`（`RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1`） | ✅ | 4 包 / 门禁 / 全量均经 runner |
| 内层 `flutter analyze --no-fatal-infos --no-fatal-warnings` 退出 0、`error •` 0 | ✅ | `82 issues found.`，`error •` = 0 |
| `register_all.g.dart` byte-identical，sha256 `e5777f2b…f985` | ✅ | `sha256sum` 实测一致、未漂移 |
| 边界门禁 8/8、claude 包零 `package:teampilot/`、app 零具体 agent 包 import | ✅ | `+8: All tests passed!`；两处 grep 分别为 0 行 / 1 行注释 |
| app 不新增 `teampilot_agent_claude` 依赖；facade = `//` 注释 + 单条 `export ... show ...`；搬迁 byte-faithful | ✅ | `client/pubspec.yaml` 0 命中；app 侧恢复原实现（diff 0 行）；claude 包副本仅 import 一条 api barrel |
| 锁文件提交前 `git checkout --` 还原；不提交 `pubspec.lock` / `build/` | ✅ | 显式还原 5 个 lock 路径，`git status --short` 为空 |
| 仅显式路径提交、每 Task 单 commit、不用 `git add -A` / `commit -a` | ✅（如实） | Task 2 仅本 spec 文件；Task 1 因计划缺陷产生修复轮 `50e2040ca`（同 Task，非新 Task）——已在 §25.1 如实记录 |
| 不 merge、不开 PR；每个 commit 可编译 | ✅ | 无 merge / PR；`3f19258fb` / `50e2040ca` 各自 analyze 0 error |
| 全量 suite 只跑一次、后台、记录真实 EXIT / 末行 / 三项计数；不改产品代码 / 测试去变绿、不发明豁免 | ✅（如实） | 一次真实后台运行 15m10s，EXIT=1、`14:53 +12611 ~2 -3: Some tests failed.`、`[E]`3 / `Some tests failed`1 / `Address already in use`0 |
| `git diff --check` clean、无占位符、commit 哈希对 git 核对 | ✅ | 退出 0；§25.1 哈希逐个 `git log -1` 核对；§25 全文经占位符扫描通过（4 类占位词与必填项 `N/A`） |
| append-only：§25 追加于 §24 之后，不改动任何更早章节 | ✅ | 仅在文件末尾追加 §25，§1–§24 字节未变 |

`flutter analyze` **82 issues / 0 errors**、生成物 unchanged、boundary gate **8/8**、锁文件已还原、**worktree 干净**（提交后复核）、每个 commit 可编译、全量 suite 与基线 3 失败集合**逐条一致**（无第 4 类）。

**全量 suite 当前非绿、恰好 3 个 main 基线失败、未授予豁免**：`work_home_step_test.dart` / `startup_gate_test.dart` / `home_unreachable_boot_test.dart` 由 **main 侧修复**；1B-10 不修、不改产品代码 / 测试、不重跑追绿；状态 `DONE_WITH_CONCERNS`（suite 非绿但无新增失败）。本记录**不是**「全量 suite 失败豁免」，不沿用 1B-1～1B-9 的任何既有裁决。

**deferred minors（据 `.superpowers/sdd/2026-11-12-cli-agent-packages-1b-10/progress.md`，如实结转、非本检查点修）**：
- **Task 1**：(i) claude 包副本与 app 侧原实现**两份并存**，Spec 10 前可能漂移（§19.3#4 先例下接受，包内 `terminal_behavior_test.dart` 只守包内副本）；(ii) `task-1-report.md` 的 round-0 `## Files` 表仍写「4-line facade」，其后的 Fix Report 已撤回该说法（报告层残留，非代码）。
- **历史检查点（1B-1…1B-9）**：其 deferred minors 已在 §24.6 末段一次性批量归属 Spec 10 的 facade / 注释清理（含 facade 注释指向不存在的 entrypoint、barrel 分组排版、facade 行数误计、`agent_ports_test.dart` 过时标题、弱断言等）；本检查点按原口径结转，不改判、不逐条重列。

**1B 系列交付完成**（1A + 1B-1…1B-10 共 11 个检查点；可做项已全部收敛，剩余具名项归 Spec 10，入口见 §25.5；全量 suite 与基线 3 个 main 侧失败逐条一致、无第 4 类、未授予豁免）。

## 26. Spec 10.1 完成记录（AppAgentRegistry 最小接线 + 第一批 metadata 去枚举）

日期 2026-11-13。Task 4 起点（BASE）= `43abdcc1e`（Task 3 修复轮交付提交，本记录写入前的 HEAD）。本检查点**不新增任何产品代码 / 测试**，只写本 spec 记录；验收对象是 Task 1–3 的交付物、生成物 / 4 包 / 门禁 / analyze 复核，以及 Spec 10.1 唯一一次全量 suite。Spec 10.1 是 §25.4 `SDD-1B10-SCOPE-01` 把 1B 系列剩余项归入 Spec 10 后的**第一个子项目**，兑现 §25.5(c) 的前置——「宿主拿得到 AgentRegistry」——并以 3 个纯数据 switch 的 metadata 化做端到端样板。

### 26.1 交付提交

`git log --oneline 976d05efe..HEAD` 实测 **4 条交付提交**（不含本记录提交、计划提交与启动前置 merge），逐条 `git show -s --format="%h parents=%p %s"` 核对：

| commit | 标题 | Task | 父提交 |
|---|---|---|---|
| `9b3534cad` | `feat(agents): wire a production AppAgentRegistry alongside the legacy CliToolRegistry` | 1 | `976d05efe` |
| `83700e363` | `feat(api): carry iconKey/usageColor on AgentMetadata and fill them for claude` | 2 | `9b3534cad` |
| `83438c997` | `refactor(ui): read brand/usage presentation from AgentMetadata with switch fallback` | 3 | `83700e363` |
| `43abdcc1e` | `test(ui): prove the AgentMetadata branch is actually used` | 3（修复轮 1） | `83438c997` |
| 本提交 | `docs: record Spec 10.1 (production AppAgentRegistry + first metadata de-enumeration)` | 4（本记录） | `43abdcc1e` |

- **「每 Task 单 commit」在 Spec 10.1 有 1 次事实偏差（如实记录）**：Task 3 是 **2 个提交**（`83438c997` 实现 + `43abdcc1e` 修复轮）。原因：claude 的 metadata 值与原 switch 完全相同，第一批测试即便把 metadata 查询删掉也全绿（纯 characterization），无法证明新链路被走到（详见 §26.3(4)）。Task 1 / 2 各 1 个提交，规则对其成立。
- **任务级评审（如实记录）**：Task 1 / 2 / 3 各通过一次 task-scoped review，评审 diff 产物落盘于 `.superpowers/sdd/2026-11-13-spec10-1-app-agent-registry/`：`review-976d05efe..9b3534cad.diff`（Task 1）、`review-9b3534cad..83700e363.diff`（Task 2）、`review-83700e363..83438c997.diff`（Task 3）、`review-83438c997..43abdcc1e.diff`（Task 3 修复轮）。即 **Task 3 经 1 个修复轮后通过**。
- **计划提交单列（不计入交付提交）**：`git log --oneline 5a6396e9b..976d05efe` 实测计划线 3 条 docs 提交——`bb9982b5b`（`docs: add Spec 10.1 plan (runtime-event identity CliTool -> AgentId)`，原始计划）、`5fab257f2`（`docs: make 10.1 the AppAgentRegistry wiring plan (runtime-event identity moves to 10.4)`，parents=`bb9982b5b`，方向重定向）、`976d05efe`（`docs: correct 10.1 port adapters to honest no-ops and the bundle import path`，parents=`5fab257f2`，修正）。brief 点名的 `5fab257f2` + 修正 `976d05efe` 均在其中；原始 `bb9982b5b` 被重定向取代。`976d05efe` 是 `976d05efe..HEAD` 的基点、Task 1 的父提交。
- **启动前置 merge 单列**：`5a6396e9b`（`Merge branch 'main' into worktree-cli-agent-packages-1a`，parents `f930fde28` + `ba963499a`，`git merge-base --is-ancestor` 实测为 `976d05efe` 与 `HEAD` 的共同祖先）是 Spec 10 入口复核（§25.5(f) / §25.6 要求的主干全量 suite 基线确认）所用 merge，**不是 Task**。

### 26.2 验证（命令、退出码、计数，全部实测）

**Step 1 — 生成物、4 包、门禁、analyze（本 Task 实跑）**：

- `cd <worktree>/client && sha256sum packages/teampilot-agents/teampilot-agents-bundle/lib/register_all.g.dart` → `e5777f2bf5034d08ca83b87aa785a58cae05670cafd07cb400b63735a634f985`（与 §15.1 起全系列基线一致，**未漂移**）。
- 4 包 suite（逐个 `RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package <dir>`，**退出均 0**、末行均 `All tests passed!`）：

| 包 | 实测计数 | 与 1B-10（§25.2）比 |
|---|---|---|
| `packages/teampilot-common` | **+29** | 不变 |
| `packages/teampilot-agent-api` | **+45** | 44 → 45（+1 即 Task 2 的 `AgentMetadata` 契约测试） |
| `packages/teampilot-agents/teampilot-agent-claude` | **+6** | 不变 |
| `packages/teampilot-agents/teampilot-agents-bundle` | **+10** | 不变 |

- 边界门禁：`--package packages/teampilot-agents/teampilot-agents-bundle test/agent_boundary_test.dart` → `00:00 +8: All tests passed!`（**8/8**），退出 0。
- 内层 `flutter analyze --no-fatal-infos --no-fatal-warnings` → **退出 0**、`82 issues found. (ran in 15.8s)`、`error •` 计数 **0**（82 / 0 基线未变）。

**Step 2 — 定向回归（新链路 + 受影响 UI，本 Task 实跑）**：

brief 的 5 个路径中 `test/app/bootstrap` 不存在（bootstrap 接线是生产代码 `lib/app/bootstrap/cli_bootstrap_wiring.dart`，非测试目录）；以 `grep -rln "AppAgentRegistry\|cliBrandIconKey\|usageCli\|AgentMetadata\|registerAllAgents" client/test` 实测的 **5 个文件**（`test/pages/usage/usage_format_test.dart`、`test/pages/usage/usage_table_columns_test.dart`、`test/services/cli/agent_registration_test.dart`、`test/services/cli/registry/agent_ports/app_agent_registry_test.dart`、`test/widgets/cli/cli_brand_icon_test.dart`）替换，它们全部落在下表目录内：

| 命令（`RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart …`） | 退出 | 末行 |
|---|---|---|
| `test/services/cli/registry/agent_ports test/services/cli/agent_registration_test.dart test/widgets/cli test/pages/usage`（全量定向） | 0 | `00:22 +91: All tests passed!` |
| `test/widgets/cli/cli_brand_icon_test.dart test/pages/usage`（Task 3 定向） | 0 | `00:19 +80: All tests passed!` |
| `test/services/cli/registry/agent_ports/app_agent_registry_test.dart`（Task 1 定向） | 0 | `00:00 +1: All tests passed!` |

Task 3 定向 **+80**、Task 1 registry **+1**，与各自报告一致；全量定向 **+91** 覆盖新链路 + 受影响 UI，全绿。

**Step 3 — 全量 suite（唯一一次真实后台运行）**：

```
cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart > /tmp/spec10-1-full-suite.log 2>&1; echo "EXIT=$?"
```

后台运行至真实完成，墙钟 **15m24s**，日志 `/tmp/spec10-1-full-suite.log`（含 ANSI 字节，统计用 `grep -a`）。**实测 EXIT=1**；末行 **`15:12 +12670 ~2 -3: Some tests failed.`**；`[E]` 标记 **3** 处、`Some tests failed` **1** 处、`Address already in use` **0** 处。`Failing tests:` 清单 3 条：

1. `test/pages/onboarding/work_home_step_test.dart: saving SSH profile alone does not call onBound`（main 侧确定性断言失败）
2. `test/pages/startup_gate_test.dart: save does not clear gate`（main 侧确定性断言失败）
3. `test/services/commands/terminal_passthrough_shortcuts_test.dart: loading …`（**loading 抖动**：`Shell: Exception: HttpException: Connection closed before full header was received`、`Failed to load …: Shell subprocess cleanly reported an error`，加载期子进程通信故障，非断言失败）

**与入口基线比对**（`/tmp/spec10-entry-suite.log`：`15:40 +12648 ~2 -4: Some tests failed.`、EXIT=1、`[E]`=4）：
- **2 个 main 侧确定性断言失败逐条相同**（同一文件、同一测试名、同一 `Test failed. See exception logs above.` / `#23 TestWidgetsFlutterBinding._runTestBody` 栈），是基线自身的 `work_home_step` / `startup_gate` 不一致；`home_unreachable_boot` 已被 main 修复，不在本次 `Failing tests`。
- **loading 抖动属既有 flaky 类**：基线 2 条（`extension_repository_test.dart` / `file_tree_drop_region_test.dart`），本次 1 条且文件不同（`terminal_passthrough_shortcuts_test.dart`），与 brief「loading 抖动单跑消失 / 可能消失」一致；`[E]` 4 → 3、失败数 −4 → −3 即由此而来。
- **无第 4 类断言失败**：3 处 `[E]` 恰为 2 个确定性断言 + 1 个 `HttpException` 加载抖动；无端口占用（`Address already in use`=0）。通过数 **+12670** 较基线 **+12648** 多 22 ≈ **+4** 条新增 `client/test` 用例 + 净 **+18** 来自 loading 抖动文件的恢复（入口基线 2 个文件加载失败未计入、本轮计入其中 23 个用例，另有 1 个文件加载失败减去 5 个用例；4 + 23 − 5 = +22）；**失败集合仍是同一 2 条 main 断言 + 1 个 loading 抖动，无第 4 类，无豁免**；两棵树共享启动前置 merge `5a6396e9b`。

判据成立 → **baseline-consistent，状态 `DONE_WITH_CONCERNS`**。这 2 个断言失败是 main 基线自身不一致，**由 main 侧修复**；Spec 10.1 **不修产品代码 / 测试、不重跑追绿、不发明豁免**。

**收尾**：锁文件（`client/pubspec.lock` 与 `client/packages/*/pubspec.lock` / `client/packages/teampilot-agents/*/pubspec.lock` 两层共 5 个路径）以 `git checkout --` 显式还原；`git diff --check` 退出 0；`git status --short` 为空，**worktree 干净**（提交后复核）。

### 26.3 设计裁决记录

**(1) 双轨：`AppAgentRegistry` 是旧 `CliToolRegistry` 之外的第二个 registry，旧路径零改动。** `AppAgentRegistry`（`services/cli/registry/agent_ports/app_agent_registry.dart`）与生产 singleton `instance` 并存于既有 `CliToolRegistry` 旁；所有 `switch (cli)`、`CliTool`、`CliToolDefinition`、`team_config.dart`、8 个旧 CLI legacy adapter 生产路径**完全未改**。新 registry 当前**只服务 metadata / capability 查询**（`metadata(String)` / `capability<T>(String)`），不参与任何运行时分支；`registerAllAgents` 在 `lib/app/bootstrap/cli_bootstrap_wiring.dart:233` 经 `AppAgentRegistry.instance.configure(storage: homeStorage)` **一次性接线**，`configure` 以 `_configured` 守卫**幂等**（重复调用直接 return）。这兑现 §25.4#2 / §25.5(c) 的「宿主拿得到 AgentRegistry」前置，且满足 §1 非目标（不改运行时行为）。

**(2) 8 端口、只有 3 个是真映射；其余是诚实 no-op，不是猜出来的实现。** `AgentContext._validate`（`packages/teampilot-agent-api/lib/src/agent_context.dart:9`）在缺任一端口时 `throw StateError('Missing agent ports: …')`，**要求 8 组全非空**，本检查点不改校验。`AppAgentPorts.build`（`app_agent_ports.dart`）中 `fileSystem` / `logger` / `processRunner` 是真实宿主映射（`storage.fs` / `AppAgentLogger` / `Process.runSync`）；而 `storage.readJson/writeJson`（同步签名 vs 异步宿主 fs，无真实调用点）、`hookRuntime`（`GlueScriptBuilder.build` 取 `policy/innerCommand/dialect`，形状不符）、`modelCatalog`、`acpRuntime`、`localization`（无全局 l10n，宿主在 UI 调用点显式传 l10n）**均无真实调用点**，按 §19.3#2「不自上而下预设 / 不猜端口签名」实现为带注释的**诚实 no-op / null**（`_HomeStorageAdapter` homeDirectory-only、`_NoopHookRuntime` 返回空脚本、`_EmptyModelCatalog` 返回空表、`_NullAcpRuntime` 返回 null、`_KeyLocalization` 回显 key），留待 10.2 / 10.3 由真实调用点 TDD 长出。文件头集体注释明确「Per Spec 1/1B §19.3#2 we do not guess those signatures」。

**(3) 第一批 metadata 去枚举是增量的：先读 metadata，原 switch 原样保留作回落。** `cliBrandIconKey`（`widgets/cli/cli_brand_icon.dart:11`）、`usageCliLabel` / `usageCliColor`（`pages/usage/usage_format.dart:54,72`）先取 `AppAgentRegistry.instance.metadata(cli.value)?.iconKey / ?.displayName / ?.usageColor`，命中即返回；未命中（未迁移的 grok / qoder / … / legacy CLI）落到**原穷尽 switch 的 cases / values / order 原样保留（表达式改块体，仅随块体重排缩进）**，行为零变化，迁移可逐个 CLI 增量推进。`usageColor` 以 **`int 0xAARRGGBB`**（`AgentMetadata` doc：`ARGB color (0xAARRGGBB) as an int so the api does not depend on material`）存 api metadata，claude 填 `iconKey:'claude'` / `usageColor:0xFFD97757`——api 因此**无需 material 依赖**（D8 / api 依赖白名单）。`appProviderToolLabel`（l10n 键）与 `cliToolIconData`（material `Icons`，`cli_brand_icon.dart:28`）**保持原样**，正是 D8 / api 依赖白名单所要求：它们分别绑 l10n 与 material，不能进纯 Dart 的 api。

**(4) 闭环是证明出来的，不是假设的。** claude 的 metadata 值与其 switch 值相等，故 Task 3 第一版测试只是 characterization——把 metadata 查询删掉也全绿。修复轮（`43abdcc1e`，**仅 1 个测试文件** `cli_brand_icon_test.dart` +74/−5，**零产品代码改动**）在 `'qoder-cn'` 下注册一个发散的 `_SentinelAgentDefinition`：这是**唯一 `value != name` 的 `CliTool`**（`qoderCn('qoder-cn')`，同时守住 `cli.value` vs `cli.name` 的误用），其 3 个 metadata 值全部不同于回落 switch；测试对 `cliBrandIconKey` / `usageCliLabel` / `usageCliColor` 各做 RED-then-restored 反向验证（`git checkout` 恢复），证明 3 个查询确实读 `AgentMetadata`。隔离采用 per-file-isolate（`setUpAll` 注册）而非生产 reset seam，已在 §26.5 记为维护风险。

### 26.4 `SDD-1B10-SCOPE-01` 后续 / Spec 10 路线图状态

**`SDD-1B10-SCOPE-01` 的后续裁定（§25.4 / §25.5）：10.1 DONE**，兑现 §25.5(c) 的前置（生产 `AppAgentRegistry` 接线）并给出第一批 metadata 去枚举样板。其余子项目按 §25.4 的归属**继续归 Spec 10**，写实入口如下（**是计划阶段的范围裁定，不是全量 suite 失败豁免**）：

- **10.2 宿主内部枚举 → capability/metadata**：`HookEventCapability.matrix`（108 key → per-agent `HookSupportCapability`）、`workspace_cli_cache`（→ `CacheLayoutCapability`）、`cli_bootstrap_wiring` 的 **17 段 per-CLI 块**（→ 遍历 registry 的 `BootstrapEntry`）、`?? CliTool.claude`（→ 生成的 `kDefaultAgentId`）、**27 处 `CliTool.values`**（→ `registry.all`）。本检查点新增的 8 端口 no-op 在此按真实调用点长出真签名（§26.3(2)）。
- **10.3 per-CLI 能力 / 测试 / UI 进包**：各 `provider_presets`、`member_acp_stamp`、`AgentUiFactory` 实现、per-CLI 测试迁包。
- **10.4 `CliTool → AgentId` 身份迁移**：宿主已不枚举 CLI、只剩参数类型时做身份迁移；**含 `RuntimeEvent` journal 的 legacy-`name` 兼容**——这是 `bb9982b5b` 原始 10.1 计划里被 `5fab257f2` 重定向撤下、归入 10.4 的那一项（§26.1）。
- **10.5 收尾**：删 `CliTool` / `CliToolRegistry` / legacy adapter / facade；l10n key 表化；app↔package 双份副本（`ClaudeTerminalBehavior` / `ClaudeNativeCommands`）收敛；全量测试随身份迁移重写。

**明确**：以上是**计划阶段的架构范围裁定（plan-phase scope ruling），NOT 全量 suite 失败豁免（suite-failure waiver）**。§26.2 的 suite 失败按实测如实记录（EXIT=1、恰好 2 个 main 基线断言失败 + loading 抖动、无第 4 类、无 waiver），与路线图的 defer 无关；defer 的理由是每一项都有可指认的硬依赖（身份、宿主 hook、依赖白名单、运行时行为），不是「测试不绿所以不做了」。**未授予、也不扩大任何 suite 失败豁免。**

### 26.5 gate status

**Global Constraints 逐条满足情况（Spec 10.1 / Task 4）**：

| 约束 | 状态 | 实测 |
|---|---|---|
| 只在 worktree `cli-agent-packages-1a` 内操作、不碰主 checkout `/home/hhoa/git/hhoa/teampilot/` | 满足 | 全部命令以该 worktree 绝对路径执行；主 checkout 未被写入 |
| 不直接调用 `flutter test`；测试一律经 `run_tests.dart`（`RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1`） | 满足 | 4 包 / 门禁 / 定向 / 全量均经 runner；逐条 `EXIT=…` 实测 |
| 内层 `flutter analyze --no-fatal-infos --no-fatal-warnings` 退出 0、`error •` 0 | 满足 | `82 issues found. (ran in 15.8s)`，`error •`=0（82 / 0） |
| `register_all.g.dart` byte-identical，sha256 `e5777f2b…f985` | 满足 | `sha256sum` 实测一致、未漂移 |
| 边界门禁 8/8；claude 包零 `package:teampilot/`；app 不新增具体 agent 包 import | 满足 | `+8: All tests passed!`；Task 1–3 交付物已由各自评审核对 |
| 双轨：旧 `CliToolRegistry` / `switch (cli)` / `CliTool` 零改动；新 registry 仅服务查询 | 满足 | §26.3(1)；`cli_bootstrap_wiring.dart:233` 单次幂等接线 |
| 锁文件提交前 `git checkout --` 还原；不提交 `pubspec.lock` / `build/` | 满足 | 显式还原 5 个 lock 路径（含两层包路径），`git status --short` 为空 |
| 仅显式路径提交、每 Task 单 commit、不用 `git add -A` / `commit -a` | 满足（如实） | Task 4 仅 `docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md` 单文件单 commit；Task 3 因 characterization 缺陷产生修复轮 `43abdcc1e`（同 Task，非新 Task）——已在 §26.1 如实记录 |
| 全量 suite 只跑一次、后台、记录真实 EXIT / 末行 / 三项计数；不改产品代码 / 测试去变绿、不发明豁免 | 满足（如实） | 一次真实后台运行 15m24s，EXIT=1、`15:12 +12670 ~2 -3: Some tests failed.`、`[E]`3 / `Some tests failed`1 / `Address already in use`0 |
| `git diff --check` clean、无占位符、commit 哈希对 git 核对 | 满足 | 退出 0；§26.1 哈希逐个 `git show -s` 核对；§26 全文经占位符扫描通过（无占位词、无必填项缺失） |
| append-only：§26 追加于 §25 之后，不改动任何更早章节 | 满足 | 仅在文件末尾追加 §26，§1–§25 字节未变 |

`flutter analyze` **82 issues / 0 errors**、生成物 unchanged、boundary gate **8/8**、4 包 +29 / +45 / +6 / +10、定向 +80 / +1 / +91 全绿、锁文件已还原、**worktree 干净**（提交后复核）、全量 suite 与基线 2 个 main 断言失败**逐条一致**（± loading 抖动、无第 4 类）。

**全量 suite 当前非绿、恰好 2 个 main 基线断言失败、未授予豁免**：`work_home_step_test.dart` / `startup_gate_test.dart` 由 **main 侧修复**；`home_unreachable_boot` 已由 main 修复、不在本次失败集。Spec 10.1 不修、不改产品代码 / 测试、不重跑追绿；状态 **`DONE_WITH_CONCERNS`**（suite 非绿但无新增断言失败）。本记录**不是**「全量 suite 失败豁免」，不沿用 1B-1～1B-10 的任何既有裁决。

**deferred minors（据 `.superpowers/sdd/2026-11-13-spec10-1-app-agent-registry/progress.md`，如实结转、非本检查点修）**：
- **Task 1**：(i) `_EmptyModelCatalog` / `_NullAcpRuntime` 缺逐类 §19.3#2 注释（仅文件头集体注释），维护者可能把它们「修」成猜出来的实现（`app_agent_ports.dart:85,92` 实测确无逐类注释）；(ii) `_configured = true` 在 `registerAllAgents` **之前**置位（`app_agent_registry.dart:27,28` 实测），若未来某 capability 构造抛异常，singleton 会永久停留在 configured-but-empty，建议后续把置位移到 register 返回之后。
- **Task 2**（brief / 报告措辞，非代码）：`'claude'` iconKey 的指针对应 `cli_brand_icon.dart` 而非 `usage_format.dart`；报告所写「4 个既有调用点」实为 3 处构造 + 1 处定义。
- **Task 3**：(i) `qoderCn` 的 switch 回落分支不再由常驻绿测断言（sentinel 测试刻意不断言它，`cli_brand_icon_test.dart:88` 注明）；(ii) per-file-isolate（`setUpAll` 注册）依赖 `run_tests.dart` 的文件级进程隔离，属未来维护风险（若隔离策略改变，未配置 registry 的既有用例可能受影响）。

## 27. Spec 10.2 验收记录（11 个 agent 身份进 registry + metadata 成为唯一事实源）

日期 2026-11-13。Task 4 起点（BASE）= `a61e7c873`（Task 3 交付提交，写本记录前的 HEAD）。本检查点**不新增任何产品代码 / 测试**，只写本 spec 记录；验收对象是 Task 1–3 的交付物、生成物 / 4 包 / 门禁 / analyze 复核，以及 Spec 10.2 **唯一一次**全量 suite。Spec 10.2 兑现用户「打法 1」方向裁定：先把 11 个内置身份补进 `AppAgentRegistry`，让宿主有独立于 `CliTool` 枚举的完整数据源；再以 metadata 化删掉 3 个 presentation fallback switch、统一默认 CLI、删除 4 个 per-CLI ACP-default wrapper。

**本记录状态：`BLOCKED`（不是 `DONE_WITH_CONCERNS`）**。唯一一次全量 suite 暴露一个**真实的 10.2 回归**：`test/services/cli/agent_registration_test.dart`（1B 期既有测试，10.2 与 main 的 12 个提交都未改动它）仍断言 registry 只含 `['claude']`，Task 1 把生成的 `register_all.g.dart` 扩到 11 个身份后该断言确定性失败。这是判据中的「第 4 类确定性断言失败」——失败集合既不等于 2 个 main 基线断言，也不属于 loading 抖动，故按判据 `BLOCKED`、不修产品代码 / 测试、不发明豁免、不重跑全量。详见 §27.2 Step 3 / §27.5。

### 27.1 交付提交

`git log --oneline 3017e8018..HEAD`（本记录提交前）实测 **5 条**：1 条计划 + 4 条交付；计入本 §27 记录提交后共 **6 条 = 5 条交付提交（含本记录）+ 1 条计划**。逐条 `git show -s --format="%h parents=%p %s"` 核对：

| commit | 标题 | Task | 父提交 |
|---|---|---|---|
| `29a36566b` | `docs: add Spec 10.2 plan (11 agent identities into the registry; metadata as sole source)` | 计划（单列，不计交付） | `3017e8018` |
| `40198330d` | `feat(agents): register all 11 built-in agent identities via generated bundle` | 1 | `29a36566b` |
| `4f846a56e` | `refactor(ui): make AgentMetadata the sole source for brand/usage presentation` | 2（实现） | `40198330d` |
| `8a38bde7b` | `test(ui): restore a persistent divergent-sentinel registry gate` | 2（修复轮 1） | `4f846a56e` |
| `a61e7c873` | `refactor(cli): unify the default CLI and drop per-CLI ACP-default wrappers` | 3 | `8a38bde7b` |
| 本提交 | `docs: record Spec 10.2 verification (11 agent identities + metadata sole source; full suite BLOCKED)` | 4（本记录） | `a61e7c873` |

- **「每 Task 单 commit」在 Spec 10.2 有 1 次事实偏差（如实记录）**：**Task 2 是 2 个提交**（`4f846a56e` 实现 + `8a38bde7b` 修复轮 1）。原因：Task 1 把 10 个 definition 的 metadata 值逐字从 3 个 switch 复制，Task 2 的 11-CLI 循环测试因此自指涉（重加等价 switch 仍全绿），且 Task 2 删掉了 Task 1 的 divergent-sentinel gate，相对 10.1 Task 3 标准造成测试强度回退；task-scoped review 判为 Important，修复轮新增独立 isolate 的常驻 gate（§27.3(5)）。Task 1 / 3 各 1 个提交，规则对其成立。
- **任务级评审（如实记录）**：Task 1 / 2 / 3 各通过一次 task-scoped review，diff 产物落盘 `.superpowers/sdd/2026-11-13-spec10-2-agent-identities/`：`review-29a36566b..40198330d.diff`（Task 1）、`review-40198330d..4f846a56e.diff`（Task 2 实现）、`review-4f846a56e..8a38bde7b.diff`（Task 2 修复轮）、`review-8a38bde7b..a61e7c873.diff`（Task 3）。ledger 记录：Task 1 `spec ✅ / quality approved / 0 Critical / 0 Important / 0 Minor / 无修复轮`；Task 2 `经 1 个修复轮后 review clean`（修复轮 `ADDRESSED / 0 open / 无新增破坏 / 生产零 net change`）；Task 3 `spec ✅ / quality approved / 0 Critical / 0 Important / 无修复轮`。**3 个 Task 在 task scope 内均 Approved、0 Critical / 0 Important**。注意：task-scoped review 是 diff 复核、不跑全量 suite；本检查点全量 suite 发现的回归（§27.2 Step 3）不在任何 task-scoped 定向集内，与上述评审结论不矛盾，但构成本检查点的阻断项。
- **计划提交单列（不计入交付提交）**：`29a36566b` 是 `3017e8018..HEAD` 基点、Task 1 父提交。**启动前置 merge 单列**：`3017e8018`（`Merge branch 'main' into worktree-cli-agent-packages-1a`，parents `d479124fe` + `fd0f3cda5`，`git rev-list --count d479124fe..fd0f3cda5` 实测 **12** 个 main 提交）是 Spec 10 入口主干基线复核所用 merge，**不是 Task**、不计入交付提交。

### 27.2 验证（命令、退出码、计数，全部实测）

**Step 1 — 生成物、4 包、门禁、analyze（本 Task 实跑）**：

- `sha256sum client/packages/teampilot-agents/teampilot-agents-bundle/lib/register_all.g.dart` → **`f6c12147e0fa8d13f0fe1e110dc8ea0cb47e585e36340a436f2ea54bab10661a`**。旧值 `e5777f2bf5034d08ca83b87aa785a58cae05670cafd07cb400b63735a634f985`（§15.1 起全系列基线）在 Task 1 因补齐 11 个身份**合法变化一次**（§27.3 缺陷(b)）；Tasks 2/3/4 均以此为校验值、实测未漂移。controller 另重跑 `build_runner` 得 byte-identical 输出，确认是**真实 builder 产物**而非手改。
- 4 包 suite（逐个 `RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package <dir>`，退出均 0、末行均 `All tests passed!`）：

| 包 | 实测计数 | 与 10.1（§26.2）比 |
|---|---|---|
| `packages/teampilot-common` | **+29** | 不变 |
| `packages/teampilot-agent-api` | **+45** | 不变 |
| `packages/teampilot-agents/teampilot-agent-claude` | **+6** | 不变 |
| `packages/teampilot-agents/teampilot-agents-bundle` | **+11** | 10 → 11（Task 1 新增 `register_all_content_test.dart`） |

- 边界门禁 `--package packages/teampilot-agents/teampilot-agents-bundle test/agent_boundary_test.dart` → `00:00 +8: All tests passed!`（**8/8**），退出 0。
- 内层 `flutter analyze --no-fatal-infos --no-fatal-warnings` → **退出 0**、`83 issues found. (ran in 9.0s)`、`grep -c "error •"` = **0**。`grep -cE "cli_brand_icon|usage_format|app_agent_registry|agent_manifest|kDefaultCli|registry_gate"` = **0**（10.2 触碰文件 0 issue）。
  - **BASELINE CORRECTION 82 → 83（如实记录）**：plan / 1B 系列一直用 82/0；本分支真实基线是 **83/0**。来源是 main 侧 `client/tool/migrate_l10n_namespace_calls.dart` 的一条 lint（commit `110b569bf` `feat(l10n): migrate gen_l10n to slang with per-feature namespaces`，`git merge-base --is-ancestor 110b569bf HEAD` 实测为真、**早于** merge `3017e8018`），叠加 main 的 12 个提交改变总数；Task 1 以 `git stash` 复核 BASE 本身即 83、controller 独立确认 10.2 触碰文件 0 issue。**83/0 是本检查点采用的基线**，非 82/0。
- 包级编译证明：`cd client && dart analyze <10 个新包各自的 lib>` → **退出 0**、`No issues found!`（root `flutter analyze` 排除 `packages/**`，必须单独跑；10 个新包全纳入）。
- 定向测试计数（Task 1–3 各自报告实测，**本 Task 不重跑、如实结转**）：Task 1 app 定向 **+8**；Task 2 修复轮后定向 **+79**（78 原 + 新 gate 1）；Task 3 定向 **+554**、全量 `test/cubits test/models` **+2009**。均 `All tests passed!`、退出 0。

**Step 2 — 全量 suite（唯一一次真实后台运行）**：

```
cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart > /tmp/spec10-2-full-suite.log 2>&1; echo "EXIT=$?"
```

后台运行至真实完成，墙钟 **12m57s**，日志 `/tmp/spec10-2-full-suite.log`（含 ANSI 字节，统计用 `grep -a`）。**实测 EXIT=1**；末行 **`12:47 +12716 ~2 -1: Some tests failed.`**；`[E]` **1**、`Some tests failed` **1**、`Address already in use` **0**。`Failing tests:` **1 条**：

1. `test/services/cli/agent_registration_test.dart: registerAllAgents registers claude without app-specific imports` — `Expected: ['claude']` / `Actual: [antigravity, claude, codebuddy, codex, cursor, flashskyai, gemini, grok, opencode, qoder, qoder-cn]`（`agent_registration_test.dart:13`，`Which: at location [0] is 'antigravity' instead of 'claude'`）。

**与两个入口基线比对（失败集合不一致）**：
- `/tmp/spec10-1-full-suite.log`：`15:12 +12670 ~2 -3: Some tests failed.`，EXIT=1，`[E]`=3 —— 2 个 main 侧确定性断言（`work_home_step_test.dart: saving SSH profile alone does not call onBound`、`startup_gate_test.dart: save does not clear gate`）+ 1 个 loading 抖动（`terminal_passthrough_shortcuts`）。
- `/tmp/spec10-entry-suite.log`：`15:40 +12648 ~2 -4: Some tests failed.`，EXIT=1，`[E]`=4 —— 同样 2 个 main 断言 + 2 个 loading 抖动（`extension_repository` / `file_tree_drop_region`）。
- 本轮失败集合既**不含**那 2 个 main 断言（本轮它们通过；main 的 12 个 SSH workload catalog 提交已修复之），也**不是** loading 抖动，而是**第 4 类确定性断言失败**：`agent_registration_test.dart:13` 的 registry 内容断言。通过数 `+12716` 较 `+12670` 多 46 ≈ main 新增用例 + 10.2 新增用例（计数漂移，符合 brief 预警），但**失败集合本身不属于「2 个 main 断言 ± loading 抖动」**。

**回归定性（诊断，非追绿）**：`git log --oneline 3017e8018..HEAD -- client/test/services/cli/agent_registration_test.dart` = 空（10.2 未改该测试）；`git log --oneline d479124fe..fd0f3cda5 -- <同文件>` = 空（main 12 提交亦未改）；该文件最后改动在 1B 期（`8175d4a61` 等），line 13 在 10.1 BASE `976d05efe` 与 HEAD 逐字相同。`git log --oneline 3017e8018..HEAD -- client/packages/teampilot-agents/teampilot-agents-bundle/lib/register_all.g.dart` = 仅 `40198330d`（Task 1）。即：**Task 1 把生成 registry 从 1 个身份扩到 11 个，却未同步更新这条 1B 期既有的 app 侧 registry 内容断言**；Task 1–3 的定向集都不含 `test/services/cli/agent_registration_test.dart`，所以只有本检查点的全量 suite 会触达。按判据允许的**单文件诊断复跑**确认：
```
cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart test/services/cli/agent_registration_test.dart
  EXIT=1  "00:00 +0 -1: registerAllAgents registers claude without app-specific imports [E]"
          "Expected: ['claude']" / "Actual: [11 ids]" / "+5 -1: Some tests failed."
```
确定性复现。**该失败由 10.2 自身引入、非 main 基线、非抖动** → 依 brief 判据 **`BLOCKED`**：不改产品代码 / 测试去变绿、不发明豁免、**不重跑全量 suite**。修复（更新 `agent_registration_test.dart` 的 registry 内容断言以覆盖 11 个身份）属交付后处理，不在本「只写 spec 记录」的 Task 4 范围内。

**收尾**：锁文件（`client/pubspec.lock` 与 4 个两层包路径，见 §27.5）以 `git checkout --` 显式还原；`git diff --check` 退出 0；`git status --short` 为空，**worktree 干净**（提交后复核）。

### 27.3 设计裁定记录（计划 Design Rulings 6 条全部写入）

**(1) 为什么是 10 个独立包而不是 1 个聚合包。** 用户方向是「每个包各自提供 capability / 测试迁各包」的 Spec 10 终态。`builder.dart` 的 `barrelByPackage` 只认 `import 'package:teampilot_agent_<x>/...'`（前缀 `teampilot_agent_`、排除 api），且 definition 的 `declaringPackage` 必须与某个 manifest import 的 barrel 匹配——所以每个身份必须落在自己的 `teampilot_agent_*` 包里。10.3 直接往各包填 capability / 测试、10.4 填身份，都不必再拆包；聚合包会在 10.3 被迫重新拆分。

**(2) 骨架包不是死代码。** 10 个新包各带**真实** `displayName` / `iconKey` / `usageColor`（从 `cliBrandIconKey` / `usageCliLabel` / `usageCliColor` 的 3 个 switch 逐值照搬，reviewer 逐行核对 10 行值表）。Task 2 删掉这 3 个 fallback switch 后，registry 的 metadata 成为这 3 个表现函数的**唯一数据源**——11 个包因此有了真实消费者。呼应 §18.7「不写无消费者占位」。

**(3) type-level 过渡：本检查点不做 `CliTool → AgentId`（10.4）。** `kDefaultCli` 仍是 `CliTool` 常量（`client/lib/models/team_config.dart` 枚举后追加 `const CliTool kDefaultCli = CliTool.claude;`），但收敛到 1 处、并由契约测试 `kDefaultCli.value == registry.defaultId.value` 绑到生成的 `AgentManifest(defaultId:)`；10.4 只需改这 1 处常量。删 switch 后的 3 个函数签名保持 `CliTool` 入参不变 → **零下游改动**。`decode` / `parse` / `tryParse` 与枚举本身未动（10.4）。

**(4) 删 fallback 后的安全兜底不含 `CliTool.xxx`。** `AppAgentRegistry.instance` 在 bootstrap 前可能未 configure（`metadata()` 返回 null）。删 switch 后改用中性兜底：`cliBrandIconKey` → `metadata?.iconKey`（null 时 `CliBrandIcon` 走 `cliToolIconData` 的 material Icons）；`usageCliLabel` → `?? cli.value`；`usageCliColor` → `?? Colors.grey`。生产 bootstrap 经 `configure()` 注册 11 个真 definition，全部命中；4 个受影响 widget 测试各加 `setUp(configureForTestWithNoopPorts())`，**未削弱任何断言**。

**(5) 测试 seam 化解哨兵冲突 + 常驻 gate。** 10.1 的 `cli_brand_icon_test.dart` 在 `setUpAll` 注册 `'qoder-cn'` 发散哨兵；Task 1 注册真 `qoder-cn` 包后会 `Duplicate AgentId`。解法：`AppAgentRegistry.configureForTestWithDefinitions(Iterable<AgentDefinition>)` seam（只注册给定 definitions、不调 `registerAllAgents`），由 `app_agent_registry_test.dart` 消费、非死代码。Task 2 的修复轮进一步恢复**常驻**门禁：`cli_brand_icon_registry_gate_test.dart`（独立 isolate、`configureForTestWithDefinitions` 注册发散 `'qoder-cn'`，反向验证 RED `'sentinel'` vs `'qoder'` 后恢复），补齐 10.1 Task 3 标准——因 Task 1 逐值复制 metadata，Task 2 初版 11-CLI 循环测试是自指涉的（重加等价 switch 仍绿），不能作为独占性证据。该 seam 同时**消解了 10.1 ledger 记的 per-file-isolate 维护风险**（见 §27.5）。

**(6) `kDefaultCli` 只收敛「默认 / 回退」语义。** `?? CliTool.claude` / 可选参数默认值 / `orElse: () => CliTool.claude` / 三元中明确是回退默认的分支 → `kDefaultCli`。**Map key**（`app_provider_repository.dart:131`、`managed_provider_cli_binding.dart:26`）、**显式 `cli:` / `nativeCli:` 具名参**、**switch cases**、**`==` 比较**、`HookEventCapability.nativeEvent(event, CliTool.claude)` 等「显式选择 claude」形态**一律不换**（implementer 逐个判断、report 列出换 / 不换清单）。4 个 `setXxxPersonalAcpDefault` wrapper 删除，测试改走既有泛型 `setAcpDefaultFor(CliTool, bool)`（0 lib 调用者）。

**诚实量化（实测，含 3 处口径校正）**：
- 计划阶段 `progress.md` 实测 `CliTool.claude` 在 `client/lib` = **208** 处（BASE `29a36566b`，`git grep -o … | wc -l` 复核 208）；Task 2 删 3 个 fallback switch（**33 个 case**，11 × 3）后 = **205** 处（BASE `8a38bde7b` 实测 205，−3 即 3 个 `case CliTool.claude`）。
- Task 3：`CliTool.claude` **205 → 134**、`kDefaultCli` **0 → 72**（`git grep -o` 在 `8a38bde7b` / `a61e7c873` 实测 205/0、134/72）。算术：`205 − 71`（替换为 `kDefaultCli`）`− 1`（删除的 claude wrapper body `setAcpDefaultFor(CliTool.claude, …)`）`+ 1`（新常量声明行自身 `const CliTool kDefaultCli = CliTool.claude;`）= **134**；`kDefaultCli = 71 + 1 = 72`。余下 **134** 处全是「显式 claude 身份」（matrix keys、switch cases、comparisons、`cli:` 具名参、显式函数实参、deferred `parse`），**未动**。
- 合计：3 个 presentation switch（33 cases）删除、4 个 ACP-default wrapper 删除、**11** 个身份进 registry。
- **口径诚实声明**：本检查点**没有**做 `CliTool → AgentId`（10.4）；`CliTool` 枚举整体仍然存在，收敛的只是**散落的默认 / 回退字面量**与 **3 个表现 switch**，外加删除 4 个 wrapper。完整 `CliTool` 移除是 10.4 / 10.5。

**两处诚实的 plan / record 缺陷**：
- **(a) 计划 `file:line` allowlist 误计 73、实际 71**：Task 3 brief / query 写「73 行」，逐行清单实测 71（implementer `wc -l` 发现并上报，两轮 review 均确认精确 71）。故真实 post-count 是 `205 → 134` / `0 → 72`，而非「~132」/「~73+1」。所有 71 行逐行核验含且仅含 1 个 `CliTool.claude`，无未列行被改。
- **(b) 冻结的 `register_all.g.dart` sha 首次合法变化**：`e5777f2b…f985` → `f6c12147…061a`。这不是漂移，而是「打法 1」方向裁定明确批准的**一次性例外**——补齐 11 个身份必然改变 builder 输出；controller 重跑 `build_runner` 得 byte-identical 结果，确认是真实生成物。Tasks 2/3/4 一律以新 sha 校验，不再引用旧 sha。

### 27.4 `SDD-1B10-SCOPE-01` 后继 / Spec 10 路线图状态

**10.1 DONE（§26）；10.2 的 Task 1–3 代码交付完成、本记录为其验收，但结论为 `BLOCKED`（§27.2 Step 3）——路线图上 10.2 已收口、其遗留回归由交付后处理，10.3 为下一入口。** 其余子项目按本次范围裁定归属如下（**是计划阶段的架构范围裁定，NOT 全量 suite 失败豁免**）：

- **10.3 宿主内部枚举 → capability**：`HookEventCapability.matrix`（108 个 `CliTool` key → per-agent `HookSupportCapability`；`AgentMetadata.hookSupport` 已是预留字段、**当前零消费**）、`workspace_cli_cache.bindingFor` → `CacheLayoutCapability`、`cli_bootstrap_wiring` 的 **17 段 per-CLI 块** → 遍历 registry 的 `BootstrapEntry`、**27 处 `CliTool.values`** → `registry.all`；`AppAgentRegistry` 暴露 `defaultId` / `all` / `requireAgent`。各新包的 capability 与独立单测在此随真实调用点长出（10.2 骨架包 `capabilities` 为空）。
- **10.4 `CliTool → AgentId` 身份迁移**：含 `decode` 去兜底 / `qoderCn` 别名由 definition 提供 / `runtime_event_journal` legacy-`name` 兼容（`CliTool.name` = `qoderCn` vs `tryParse` 用 `.value` = `qoder-cn`）/ `runtime_event` 能力族——即被 `5fab257f2` 从原始 10.1 计划撤下、归入此步的那一项。
- **10.5 收尾**：删 `CliTool` 枚举 / `CliToolRegistry` / legacy adapter / facade；l10n key 表化；`cliToolIconData` → `AgentUiFactory`（material `Icons` 受 D8 / api 依赖白名单约束，10.2 刻意未碰）；**app↔package 双份副本收敛**（`ClaudeTerminalBehavior` / `ClaudeNativeCommands`，§25.4#10）；arb 收尾；全量测试随身份迁移重写。

**与 §26.4 的编号差异（如实记录）**：10.1 记录曾把「宿主内部枚举 → capability」列为 10.2；本检查点实际交付的是「11 身份进 registry + metadata 唯一事实源 + 默认统一」（10.2 计划 Scope「不做」把这些表明确 defer 到 10.3）。故路线图重编号如上，宿主内部枚举工作现归 **10.3**。

**明确声明**：以上是**计划阶段的架构范围裁定（plan-phase scope ruling），NOT 全量 suite 失败豁免（suite-failure waiver）**。§27.2 Step 3 的全量 suite 失败按实测如实记录（EXIT=1、1 个 10.2 回归断言失败、`BLOCKED`），与路线图的 defer **无关**；defer 的理由是每项都有可指认的硬依赖（身份、宿主 hook、依赖白名单、运行时行为），不是「测试不绿所以不做了」。**未授予、也不扩大任何 suite 失败豁免**；本检查点发现的回归**不**因路线图 defer 而豁免。

### 27.5 gate status + carry-forward

**Global Constraints 逐条满足情况（Spec 10.2 / Task 4）**：

| 约束 | 状态 | 实测 |
|---|---|---|
| 只在 worktree `cli-agent-packages-1a` 内操作、不碰主 checkout `/home/hhoa/git/hhoa/teampilot/` | 满足 | 全部命令以该 worktree 绝对路径执行；主 checkout 未被写入 |
| 不直接调用 `flutter test`；测试一律经 `run_tests.dart`（`RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1`） | 满足 | 4 包 / 门禁 / 定向结转 / 全量 / 单文件诊断均经 runner；逐条 `EXIT=…` 实测 |
| 内层 `flutter analyze --no-fatal-infos --no-fatal-warnings` 退出 0、`error •` 0 | 满足（基线校正） | `83 issues found. (ran in 9.0s)`，`error •`=0（**83/0**，非 82/0；见 §27.2 Step 1 校正） |
| 生成物 sha 用 Task 1 新值 `f6c12147…061a` 校验、不引用旧 sha | 满足 | `sha256sum` 实测一致、Tasks 2/3/4 未漂移；controller 重跑 `build_runner` byte-identical |
| 边界门禁 8/8；10 个新包零 `package:teampilot/` / 零交叉 import / 零 app agent_ports import | 满足 | `+8: All tests passed!`；gate 按 `teampilot-agent-*` 前缀自动纳入 10 新包 |
| 包级 `dart analyze` 覆盖 10 个新包 lib（root analyze 排除 `packages/**`） | 满足 | 10 个 lib 全纳入，`No issues found!`、退出 0 |
| 锁文件提交前 `git checkout --` 还原；不提交 `pubspec.lock` / `build/` / `.dart_tool/` | 满足 | 显式还原 5 个 lock 路径（含两层包路径），`git status --short` 为空 |
| 仅显式路径提交、每 Task 单 commit、不用 `git add -A` / `commit -a` | 满足（如实） | Task 4 仅本 spec 单文件单 commit；**Task 2 因修复轮产生 2 个提交**（§27.1 如实记录） |
| 全量 suite 只跑一次、后台、记录真实 EXIT / 末行 / 三项计数；不改产品代码 / 测试去变绿、不发明豁免 | 满足（如实） | 一次真实后台运行 12m57s，EXIT=1、`12:47 +12716 ~2 -1: Some tests failed.`、`[E]`1 / `Some tests failed`1 / `Address already in use`0；单文件诊断复跑仅用于定性、非追绿 |
| `git diff --check` clean、无占位符、commit 哈希对 git 核对 | 满足 | 退出 0；§27.1 哈希逐个 `git show -s` 核对；§27 全文经占位符扫描通过 |
| append-only：§27 追加于 §26 之后，不改动任何更早章节 | 满足 | 仅在文件末尾追加 §27，`git diff --numstat a61e7c873 HEAD` 删除列 = **0**（§1–§26 字节未变，纯新增） |

**全量 suite 当前非绿、状态 `BLOCKED`（不是 `DONE_WITH_CONCERNS`）、未授予豁免**：brief 预期失败集合 = 2 个 main 侧确定性断言（`work_home_step` / `startup_gate`）± loading 抖动；实测该 2 个断言在本轮**已通过**（main 的 12 个 SSH workload catalog 提交已修复之），取而代之的是 **1 个 10.2 自身引入的确定性断言失败** `agent_registration_test.dart:13`（registry 内容 `['claude']` → 11 ids）。这是**第 4 类确定性断言失败**，依判据 `BLOCKED`：不改产品代码 / 测试去变绿、不发明豁免、不重跑全量。该回归由 **交付后**（非本 Task 4）更新既有 app 侧测试处理；2 个历史 main 断言若在任何后续基线复现，仍由 **main 侧**负责。本记录**不是**全量 suite 失败豁免，不沿用 1B-1～10.1 的任何既有裁决。

**deferred minors（如实结转、非本检查点修）**：
- **本检查点 10.2 ledger（`.superpowers/sdd/2026-11-13-spec10-2-agent-identities/progress.md`）**：
  - Task 2 修复轮：新增 gate 文件 doc comment 把 usageColor 写成 `0xFF6B4FF`，应为 **`0xFF6B4EFF`**（少一个 `E`；与 metadata 值表 `qoder`/`qoder-cn` 一致）——注释 typo，随 Spec 10 facade-comment 清理批量修。
  - Task 3：(i) `team_config.dart` 的 `kDefaultCli` doc comment 与 brief 片段措辞不同（brief 引用了未定义的 `kDefaultCliMatchesRegistry`，implementer 改写更准确）；(ii) report 的 SKIP 清单是 **category-level**（按类给示例 `file:line`）而非逐行——query-level 标准已满足、非逐行。两者均报告 / 注释层，零代码影响。
- **10.1 的 2 个遗留 no-op 注释 / `_configured` 顺序（§26.5，仍 open）**：(i) `_EmptyModelCatalog` / `_NullAcpRuntime` 缺逐类 §19.3#2 注释（仅文件头集体注释），维护者可能「修」成猜出来的实现；(ii) `_configured = true` 在 `registerAllAgents` **之前**置位，若未来某 capability 构造抛异常，singleton 会永久 configured-but-empty，建议移到 register 返回之后。
- **10.1 Task 3 的 per-file-isolate 维护风险 → 已由本检查点 seam 修掉（标注）**：§26.5 记的「`cli_brand_icon_test.dart` `setUpAll` 注册 sentinel 依赖 `run_tests.dart` 文件级进程隔离」风险，Task 1 的 `configureForTestWithDefinitions` seam + Task 2 修复轮的独立-isolate 常驻 gate 已消除对该隔离语义的依赖（§27.3(5)）；`cli_brand_icon_test.dart` 改用 `configureForTestWithNoopPorts()`，sensitivity 下降。
- **§24–§26 的 doc nit（批量结转 Spec 10 facade / 注释清理，不逐条重列）**：§24.6 的 facade 注释指向不存在的 entrypoint、barrel 分组排版、facade 行数误计、`agent_ports_test.dart` 过时标题 / 弱断言、报告措辞；§25.6 的「claude 包副本 + app 侧原实现两份并存、Spec 10 前可能漂移」与 `task-1-report.md` round-0 "4-line facade" 报告层残留；§26.5 的 Task 2 报告措辞（`'claude'` iconKey 指针对应文件、4 vs 3+1 调用点）、Task 3 的 `qoderCn` 回落分支无常驻断言 / per-file-isolate 风险（后者已在上条标注为已修）。均为报告 / 注释 / 排版层，**零产品代码或契约语义影响**。
- **app↔package 双份副本收敛（§25.4#10 / §25.5(e)）**：`ClaudeTerminalBehavior` 与 `ClaudeNativeCommands` 各有 app 侧与 claude 包内两份**重复实现**（非 facade），§25.3(2) / §19.3#4 先例下接受，归 **10.5** 收敛为单一定义（`ClaudeTool` 改指向包定义或删包内副本，二选一），消除漂移风险；§25.4#8 的 facade 清理不覆盖它。

### 27.6 交付后回归修复与全量 suite 复核（append-only 追加，§27 的 BLOCKED 记录为历史、不改写）

§27.2 Step 3 / §27.5 记录的 `BLOCKED` 是**首次全量 suite** 的如实状态（`/tmp/spec10-2-full-suite.log`，`12:47 +12716 ~2 -1: Some tests failed.`、EXIT=1、`[E]`1）。它暴露的是 **10.2 自身引入的真实回归**，不是 main 基线失败、不是 loading 抖动、不是可授予豁免的环境噪声，因此按判据记录 `BLOCKED`、不改代码追绿、不重跑、不发明豁免——这是正确的。本节追加其**交付后修复**与**修复后复核**，§27 原文保留不改（append-only）。

**(1) 回归定性与根因**。`test/services/cli/agent_registration_test.dart:13,15`（1B 期既有测试，最后改动 `8175d4a61`，10.2 与 main 的 12 个提交都未改它）仍断言 `registry.all.map((d) => d.id.value).toList() == ['claude']` 与 `registry.launchable.length == 1`。Task 1（`40198330d`）把生成的 `register_all.g.dart` 从 1 个身份扩到 **11 个**，却未同步这条 app 侧 registry 内容断言——Task 1–3 的定向集都不含该文件（1B-9 枚举教训重演），只有全量 suite 触达。控制器独立复核确认：① 生产代码**不读** `AppAgentRegistry.instance.registry.all / launchable`（双轨，legacy `CliToolRegistry` 不受影响），骨架包 `transport` 不影响运行时；② 全 `client/test` 目录对「1 个 agent」的硬假设仅这 2 行；③ 10 个骨架包都带 `transport: {'pty'}` → `launchable` 实为 11（line 15 是第二颗未爆的雷）。

**(2) 修复（真实回归修复，非弱化测试）**：`516b505b8` — `test(cli): update agent registration assertions for all 11 built-in identities`。把 line 13 的断言更新为完整的 11-id 有序列表（与 `app_agent_registry_test.dart` 的 `all.length == 11`、bundle `register_all_content_test.dart` 的 11 register 行三重一致），line 15 更新为 `launchable.length == 11` 并加注释指向 10.3 的 transport 精修。断言**更强**、覆盖更全；未改任何产品代码、未删断言、未降低期望值、未授予豁免。修复提交前定向实跑：`agent_registration_test.dart` + `app_agent_registry_test.dart` `+10`、bundle 静态 `+1`、`flutter analyze` **83 / 0**，全绿。

**(3) 修复后全量 suite 复核（一次真实运行，后台）**：`/tmp/spec10-2-full-suite-rerun.log`，墙钟 12m31s，**实测 EXIT=0**，末行 **`12:23 +12717 ~2: All tests passed!`**，`[E]` **0**、`Some tests failed` **0**、`Address already in use` **0**。与首次 suite 比对：唯一的 `-1`（`agent_registration_test.dart`）消失、通过数 `+12716 → +12717`（该测试由失败转通过），`~2` 不变。**headline**：main 的 12 个 SSH workload catalog 提交已修复 §26 / §24 长期结转的 2 个 main 侧确定性断言失败（`work_home_step_test` / `startup_gate_test`），叠加本检查点对 10.2 自身回归的修复，**全量 suite 首次完全通过**——这不是重跑追绿（代码已变更、`[E]` 从 1 到 0、失败集合由实变空），也不沿用 §16.7 / §17.8 的任何环境噪声裁决。

**(4) 最终 gate status**：4 包 common **29** / api **45** / claude **6** / bundle **11**；boundary gate **8/8**；生成物 `register_all.g.dart` sha256 `f6c12147e0fa8d13f0fe1e110dc8ea0cb47e585e36340a436f2ea54bab10661a`（10.2 唯一一次经方向裁定批准的合法 sha 变更，§27.3）；`flutter analyze` **83 / 0 errors**；10 个新包 `dart analyze` **No issues found**；全量 suite **全绿 EXIT=0**；锁文件还原、工作树干净。**10.2 状态由 `BLOCKED` 结清为交付完成；未授予、也不需要任何全量 suite 失败豁免**（终态无失败）。

**(5) 结转修正**：§27.3 / §27.5 记的「82→83 analyze 基线变化」在修复后复核仍为 83 / 0（main 侧 lint，非 10.2 引入）。本节是 §27 之后的追加记录，§27.1 的交付提交表不含 `516b505b8` 与本节提交——它们是验收记录之后的 fix round，非 Task 交付提交。Spec 10.2 最终提交序列（base `3017e8018`）：`29a36566b`(plan) → `40198330d`(T1) → `4f846a56e`(T2) → `8a38bde7b`(T2 fix) → `a61e7c873`(T3) → `30b2b7381`(§27 record) → `516b505b8`(回归 fix) → 本节提交(§27.6)。

## 28. Spec 10.3 验收记录（108-key hook 矩阵去中心化到 11 个 per-agent `HookSupportCapability`）

日期 2026-11-14。BASE = `2a4a8e1e7`（T3 交付提交，本记录写入前的 HEAD）。本检查点**不新增任何产品代码 / 测试**，只写本 spec 记录 + 实跑验收门禁与**唯一一次**全量 suite。启动前置 merge `573a9e74b`（`Merge branch 'main' into worktree-cli-agent-packages-1a`，parents `788ef9207` + `5aa10cf9c`，汇入 main 10 commits）单列，非 Task。Spec 10.3 入口全量 suite 于进入检查点前已实跑（`/tmp/spec10-3-entry-suite.log` = `10:52 +12757 ~2: All tests passed!`、**EXIT=0**）。

**状态（如实）：`BLOCKED`。** 交付门禁（4 包 / 边界 / analyze / 生成物 / Task 级评审）全绿，但**唯一一次全量 suite 实测 EXIT=1、`[E]`=34**（§28.2 Step 3）。依判据（§28.5）这是**全绿基线上的 10.3 自身回归**，不改产品代码 / 测试去变绿、不重跑、不发明豁免；本记录如实落档，回归留待交付后修复（同 10.2 §27 → §27.6 的处理）。「cleanest checkpoint」的断言**仅适用于 Task 级交付序列**（见 §28.1），不等于本检查点 DONE。

### 28.1 交付提交

`git log --oneline 573a9e74b..HEAD` 实测（写入本记录前）4 条，加本 §28 提交共 5 条 = **4 条交付提交 + 1 条计划提交**：

| commit | 标题 | 归属 | 备注 |
|---|---|---|---|
| `62cfddd10` | `docs: add Spec 10.3 plan (108-key hook matrix to per-agent HookSupportCapability)` | 计划（单列，不计交付） | 唯一计划提交 |
| `5cd6e318a` | `refactor(hooks): sink HookEvent types to common and add HookSupportCapability contract` | Task 1 | 1 commit |
| `64beb0e70` | `feat(agents): distribute the 108-key hook matrix to per-agent HookSupportCapability` | Task 2 | 1 commit |
| `2a4a8e1e7` | `refactor(hooks): resolve hook support through the agent registry, drop the 108-key matrix` | Task 3 | 1 commit |
| 本提交 | `docs: record Spec 10.3 (hook support de-centralization; full suite BLOCKED)` | Task 4（本记录） | 单文件单 commit |

- **每 Task 单 commit 成立**：T1 / T2 / T3 各 1 个提交，**均无 fix round**；各通过一次 task-scoped review（产物 `.superpowers/sdd/2026-11-13-spec10-3-hook-support/review-*.diff`），**T1 / T2 / T3 全 Approved，0 Critical / 0 Important、0 findings、无修复轮**。就 **Task 级交付序列**而言，这是 1B/10.x 系列最干净的一次（对比 1B-9 / 10.1 / 10.2 均出现过修复轮）——如实记录，但**不覆盖**全量 suite 的 `BLOCKED` 终态（§28.2 / §28.5）。
- **启动前置 merge 单列**：`573a9e74b`（parents `788ef9207` + `5aa10cf9c`，`git rev-list --count 788ef9207..5aa10cf9c` = **10** commits）是 main 汇入，不是 Task。
- **入口全量 suite 已先跑**：见 §28.2 Step 3 / §28.5，不在本检查点重跑。

### 28.2 验证（命令、退出码、计数，全部实测）

**Step 1 — 生成物、4 包、边界门禁、analyze（本 Task 实跑）**：

- `sha256sum packages/teampilot-agents/teampilot-agents-bundle/lib/register_all.g.dart` → `f6c12147e0fa8d13f0fe1e110dc8ea0cb47e585e36340a436f2ea54bab10661a`，**整个 10.3 未变**（capability 在各 def 的 getter 内，未重跑 build_runner）。
- 4 包 suite（`RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package <dir>`，**退出均 0**、末行均 `All tests passed!`）：common **+35** / api **+49** / claude **+6** / bundle **+11**。
- 边界门禁 `--package packages/teampilot-agents/teampilot-agents-bundle test/agent_boundary_test.dart` → `00:00 +8: All tests passed!`（**8/8**），退出 0。
- `flutter analyze --no-fatal-infos --no-fatal-warnings` → **退出 0**、`81 issues found. (ran in 10.1s)`、`error •` **0**（**81 / 0**）。基线 81：main 的 10 commits 从 83 移除了 2 个 lint，10.3 新增 **0** diagnostics。
- 包级 `dart analyze`（root `analysis_options.yaml` 排除 `packages/**`，须单独跑）：**11 个改动 agent 包 lib 目录** → `No issues found!`（0）；**4 个改动 common/api lib 文件** → `No issues found!`（0）。对 13 个 lib 目录全量跑时另有 **3 个 pre-existing `info`**（`agent_registry.dart:45` unnecessary_getters_setters、`ask_user_answer_pending_store.dart` annotate_overrides ×2，均在**未改动**文件，与 T1 report §2.2 一致），**0 warning / 0 error、退出 0**——如实记录，不计入 10.3 引入项。

**Step 2 — 定向 / 等价测试证据（T1 / T2 / T3 结转，报告在 `.superpowers/sdd/2026-11-13-spec10-3-hook-support/`）**：

- T2 契约等价测试 `hook_support_equivalence_test.dart`：14 `HookEvent.values` × 11 `CliTool.values` = **154 组合**，逐字段比对新 per-package `HookSupportCapability` 与旧 matrix 的 `supported` / `approximate` / `nativeEvent`，退出 0、`+1`。**2 次反向验证均 RED→恢复**：移除 grok 的 capability（`isNotNull` RED）、篡改一处 `nativeEvent`（`.nativeEvent` RED）。
- T3 把旧 matrix 逐字复制为测试内 **108 条冻结 `const _legacyMatrix` 表**（源 `git show 64beb0e70:client/lib/models/hook_event.dart`，独立数据源、不 import 11 个包 definition、不自证），保留 154 组合循环；reviewer 独立归一化比对 **108 元组全等**，348-vs-426 行差仅 `dart format` 重排。`hook_event_test.dart` **22 个 expect BASE=HEAD、13 个具体值断言全保留**。
- T3 定向 suite **+1640**（先跑 68 失败全因 registry 未配置）；**17 个 per-file** `setUp(() => AppAgentRegistry.instance.configureForTestWithNoopPorts())`（4 直接引用 + 13 transitive writer/provider/assembler，超出计划 5 个；等价测试沿用 T2 已有的 setUp），**零断言弱化 / 删除**、无 global / one-time 配置（会破坏 divergent-sentinel gate 自己的 isolate）。
- 生成物 sha / gate 8/8 / 4 包 35·49·6·11 / analyze 81·0 在 T1→T3 全程不漂移。

**Step 3 — 全量 suite（唯一一次真实后台运行）**：

```
cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart > /tmp/spec10-3-full-suite.log 2>&1; echo EXIT=$?
```

后台运行至真实完成，墙钟 **11m12s**，日志 `/tmp/spec10-3-full-suite.log`（39006 行，含 ANSI 字节，统计用 `grep -a`）。**实测 EXIT=1**；末行 **`11:05 +12724 ~2 -34: Some tests failed.`**；`[E]` **34** 处、`Some tests failed` **1** 处、`Address already in use` **0** 处。`Failing tests:` 列 4 条 + `... and 30 more`。

34 个 `[E]` 全部是**确定性第 4 类断言失败**，同一根因，分 9 个文件：

| 文件 | `[E]` 数 | 代表异常 |
|---|---|---|
| `test/services/chat/session/session_lifecycle_service_test.dart` | 10 | `ResourceAssemblyException: Hook event preToolUse is unsupported by claude/flashskyai` |
| `test/services/provider/config_profile_service_test.dart` | 9 | 同上（+ `Expected: contains '[[hooks.Stop]]'`） |
| `test/cubits/chat_cubit_session_launch_test.dart` | 6 | `Expected: true` |
| `test/services/provider/cursor/*`（3 文件） | 3 | `type 'Null' is not a subtype of type 'List<dynamic>'` / `Expected: true` |
| `test/cubits/chat_cubit_test.dart` | 2 | `TimeoutException: waitUntil timed out after 0:00:05.000000` |
| `test/smoke/app_shell_smoke_test.dart` | 1 | `Test failed. See exception logs above.` |
| `test/services/provider/config_profile_service_rtk_test.dart` | 1 | `Expected: empty` |
| `test/integration/turn_completion/cursor_stop_hook_investigation_test.dart` | 1 | — |
| `test/cubits/chat/session_launch_lifecycle_gate_test.dart` | 1 | `Expected: a value greater than or equal to <1>` |

**根因（实测核定，非环境噪声）**：T3 把 `HookEventCapability.support/supports/nativeEvent` 改为查 `AppAgentRegistry.instance.capability<HookSupportCapability>(cli.value)`（§28.3(3)(4)）。这些文件**不直接引用** `HookEventCapability`，而是经 `ConfigProfileService._provisionStagedResources`（`config_profile_service.dart:219`）→ `hook_assembler` → `supports()` 的**传递调用链**触达；T3 的 `grep -rln "HookEventCapability" client/test` 枚举 + 17 文件 per-file `setUp` 链**未覆盖**这条传递链（与 1B-9 / 10.2 的教训同源：`setUpTestAppStorage()` 只配置 legacy `CliToolRegistry`，不配置 `AppAgentRegistry`）。registry 未配置 → `capability()` 返回 null → `support()` 回落 `HookCliSupport(supported: false)` → `preToolUse` hook 被判 unsupported → `ResourceAssemblyException` → 下游 launch / cubit / widget 断言连锁失败。实测 `claude` / `flashskyai` / `cursor` 的 capability **均含 `HookEvent.preToolUse`**（BASE matrix 亦同，等价测试守护），故与数据无关、纯为 registry 未配置。无 `HttpException` /「Failed to load」/ 端口占用（`Address already in use`=0），`~2` 与基线一致——**不是 loading 抖动**；单文件诊断复跑不会、也不会被用于追绿。

**与入口全绿基线比对**：

| | 入口基线 `/tmp/spec10-3-entry-suite.log` | 本轮 `/tmp/spec10-3-full-suite.log` |
|---|---|---|
| EXIT | **0** | **1** |
| 末行 | `10:52 +12757 ~2: All tests passed!` | `11:05 +12724 ~2 -34: Some tests failed.` |
| `[E]` | 0 | **34** |
| `Some tests failed` | 0 | 1 |
| `Address already in use` | 0 | 0 |
| `~2` | 2 | 2 |

通过数 `+12757 → +12724`（34 个原通过用例转失败），总用例 `12724 + 34 = 12758` ≈ 基线 `12757` **+1**（T3 冻结等价测试 1 个 case，符合 brief 的「+12757 ± few」预期）；`~2` 抖动不变。10.2 交付后复核（§27.6(3) `/tmp/spec10-2-full-suite-rerun.log` = `12:23 +12717 ~2: All tests passed!`、EXIT=0）与 10.3 入口基线**均全绿**，故本轮 **34 个 `[E]` 全部是 10.3 自身回归**，无基线可归因、无豁免。

**判据 → `BLOCKED`**：brief 规定「full suite 必须 EXIT=0 / `[E]`0 / `Some tests failed`0；任何 `[E]` 或第 4 类断言失败 → `BLOCKED`，不改产品代码 / 测试去变绿、不发明豁免、不重跑追绿」。本轮 EXIT=1、`[E]`=34，如实记 `BLOCKED`。**未改任何代码 / 测试、未重跑全量、未授予或发明任何豁免**。回归修复属**交付后**工作（同 10.2 §27 → §27.6），非本 Task 4 范围（本 Task 只写记录）。

**收尾**：`--package` 实跑重写了 4 个 tracked `pubspec.lock`，以 `git checkout --` 显式还原**全部 9 个 tracked lock 路径**（含两层 `teampilot-agents/<pkg>/pubspec.lock`）；`git diff --check` 退出 0；`git status --short` 为空，**worktree 干净**（提交后复核）。

### 28.3 设计裁定记录（计划 Design Rulings 6 条全部写入）

**(1) 纯数据 common / 契约 api 分层（1B 既定）。** `HookEvent`（enum 14 值 + `isIntercepting` + `tryParse`）与 `HookCliSupport`（3 字段 immutable 值类）是纯数据、无 Flutter / 行为依赖 → 下沉 `teampilot-common`（逐字复制，仅去 `flutter/foundation` import、`@immutable`、改写指向 app 类的文档引用 3 处差异）；`HookSupportCapability`（契约，`implements AgentCapability`）留 `teampilot-agent-api`，引用 common 类型（api 已依赖 common）。app `hook_event.dart` 先变 facade（`export common show HookEvent, HookCliSupport`）、T3 后变**纯数据 facade**（`library;` + 单行 export），不 re-export 查询类。

**(2) `HookSupportCapability` 是数据载体具体类，不是 11 份重复实现。** `const HookSupportCapability(this.supports)`，`final Map<HookEvent, HookCliSupport> supports`，`support(event) => supports[event] ?? const HookCliSupport(supported: false)`（缺省 = 不支持）。11 个包各自在 definition 的 `capabilities` getter 里提供**数据**（`const HookSupportCapability({...})`），非 11 个实现类；宿主查询统一。T2 把 108-key matrix 按 `CliTool` 转置为 11 个 map，逐值 byte-faithful（`supported` / `approximate` / `nativeEvent` 三字段不改），等价测试逐字段守护。

**(3) 严格方案 A 的分层修正（controller 裁定）。** 查询类 `HookEventCapability` 从 `lib/models/hook_event.dart` **移出**到 `lib/services/cli/registry/capabilities/hook_event_capability.dart`：按 `CODE_QUALITY.md`，`lib/models/` 只放 immutable data / serialization，查询若从 models 调 `AppAgentRegistry`（`services/cli/registry/agent_ports/`）即构成 `models → services` 倒置。models facade **不 re-export** 查询类；**16 个 lib 调用文件**新增 services import（13 个保留数据 facade import + 新增 services import；3 个 `services/resource/` 数据符号=0 直接替换），**7 个纯数据 facade importer 零改动**。以 `flutter analyze` 0 error 为收敛判据。

**(4) type-level 过渡（同 10.2 `kDefaultCli`）+ 诚实量化。** `support` / `supports` / `nativeEvent` **保留 `CliTool` 第二参数**，内部 `cli.value` → `AgentId` 查 registry；删的是「宿主枚举所有 CLI 的 108-key 中心化 matrix / 14 事件分组静态 map」，**不是所有 `CliTool.xxx` 字面量**。实测保留项：`grep` 得 **16 个 lib 查询调用点**，其中 **9 个传显式 `CliTool.xxx`**（其余传 `cli` / `context.cli` / `flavor.cli` 等 `CliTool` 变量），冻结 `_legacyMatrix` 测试表仍以 `CliTool` 为 key——全部留待 **10.4 `CliTool → AgentId` 身份迁移**。**不夸大**：本检查点消除的是中心化矩阵，不是 `CliTool` 类型本身。

**(5) 删除 matrix 的前置等价闸门。** T2 先建 154 组合（14 `HookEvent` × 11 `CliTool`）契约等价测试，逐字段比对新 capability 与旧 matrix，`+2 反向验证`（移除 grok capability / 篡改一处 `nativeEvent` 均 RED→恢复）。T3 删 matrix 时把**旧源逐字复制**为测试内 **108 条冻结 `const _legacyMatrix` 表**（源 `64beb0e70`，独立于 11 个包 definition、不自证），仍跑满 154 组合；reviewer 独立归一化比对 **108 元组全等**，348-vs-426 行差仅 `dart format` 重排。删表后闸门依然实质有效。

**(6) 测试 configure 链（1B-9 / 10.2 教训）。** 查询类改查 `AppAgentRegistry` 后，首个 T3 定向跑 **68 失败**（13 文件 registry 未配置）。修法 = **17 个 per-file** `setUp(() => AppAgentRegistry.instance.configureForTestWithNoopPorts())`（4 直接引用 + 13 transitive writer/provider/assembler，超出计划 5 个；等价测试沿用 T2 已有的 setUp），**零断言弱化 / 删除**（`hook_event_test.dart` 22 expect BASE=HEAD、13 具体值保留）；**不用 global / one-time 配置**（会让 `cli_brand_icon_registry_gate_test.dart` 的 divergent-sentinel 自己的 isolate 失效）。生产由 `cli_bootstrap_wiring` 的 configure 覆盖。**本条记录在 §28.2 Step 3 被证明仍不完整**：`grep HookEventCapability` 枚举漏掉了经 `ConfigProfileService` 的传递调用链，全量 suite 因此暴露 34 个回归——教训重演，如实结转。

**计划缺陷（如实记录，dispatch 时已纠正、等价测试未兜到任何错误）**：
- (a) 计划称 `approximate: true` 出现 **3 次**（line 153/158/191 附近），实测 **7 次**（line 106/111/144/184/254/268/432）。
- (b) 计划未预判 `gemini` 在 matrix 中 **0 个条目**（`HookSupportCapability({})` 空 map；154−108=46 个不支持组合含 gemini 全部 14 个）。
- (c) 计划粗估「37 个调用面」，实测为 **16 个 lib 查询调用文件**（17 个 lib 文件引用含定义文件本身）+ **18 个 test 文件被改动**（17 个新增 per-file `setUp` + 1 个等价测试改冻结表）；7 个纯数据 importer 零改动。`grep -rln "HookEventCapability" client/lib client/test` 在 HEAD 实为 **21**（lib 17 + test 4）。

### 28.4 `SDD-1B10-SCOPE-01` 后继 / Spec 10 路线图状态

- **10.1 DONE**、**10.2 DONE**（经 §27.6 回归修复后全绿 EXIT=0）；**10.3 实现（Task 1–3）已交付，但本记录状态 `BLOCKED`**（全量 suite 34 个 `[E]`，§28.2 / §28.5），须经交付后修复才能结清为 DONE——**如实记录，不写成 DONE**。
- **10.4 `CliTool → AgentId` 身份迁移**：`support/supports/nativeEvent` 的 `CliTool` 参数与 16 个查询调用点显式 `CliTool.xxx` → `AgentId`；`workspace_cli_cache.bindingFor` → capability；`cli_bootstrap_wiring` 的 **17 段 per-CLI 块** → registry 遍历；**27 处 `CliTool.values`** → `registry.all`；`decode` 去兜底 / aliases / journal legacy-name 兼容；**RuntimeEvent 能力族**（原 10.1 计划被 `5fab257f2` 撤下归入 10.4 的那一项）。
- **10.5 收尾**：l10n key 表 / `cliToolIconData` → `AgentUiFactory` / 删 `CliTool` / app↔package 双份副本收敛 / arb。
- **明确**：以上是**计划阶段的架构范围裁定（plan-phase scope ruling），NOT 全量 suite 失败豁免（suite-failure waiver）**。brief 原注「本检查点 suite 全绿、无需豁免」与实测不符（实测 `BLOCKED`、EXIT=1），**此处更正**：suite 非绿，状态为 `BLOCKED` 而非豁免；**未授予、未扩大、也未发明任何全量 suite 失败豁免**，34 个 `[E]` 全部按回归如实入账。

### 28.5 gate status + carry-forward

**Global Constraints 逐条满足情况（Spec 10.3 / Task 4，如实）**：

| 约束 | 状态 | 实测 |
|---|---|---|
| 只在 worktree `cli-agent-packages-1a` 内操作、不碰主 checkout `/home/hhoa/git/hhoa/teampilot/` | 满足 | 全部命令以该 worktree 绝对路径执行；主 checkout 未被写入 |
| 不直接调用 `flutter test`；测试一律经 `run_tests.dart`（`RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1`） | 满足 | 4 包 / 门禁 / 全量均经 runner；逐条 `EXIT=…` 实测 |
| 内层 `flutter analyze --no-fatal-infos --no-fatal-warnings` 退出 0、`error •` 0 | 满足 | `81 issues found. (ran in 10.1s)`，`error •`=0（**81 / 0**，基线 81，10.3 新增 0） |
| 生成物 sha 用 `f6c12147…061a` 校验、不引用旧 sha | 满足 | `sha256sum` 实测一致，10.3 全程未变（未重跑 build_runner） |
| 边界门禁 8/8 | 满足 | `+8: All tests passed!`、退出 0 |
| 包级 `dart analyze` 覆盖改动 lib（root analyze 排除 `packages/**`） | 满足 | 11 agent lib 目录 + 4 common/api 文件 `No issues found!`（0）；13 目录全量另 3 个 pre-existing `info` 在未改动文件、0 warning / 0 error、退出 0（如实） |
| 锁文件提交前 `git checkout --` 还原；不提交 `pubspec.lock` / `build/` / `.dart_tool/` | 满足 | 4 个被重写 → 显式还原全部 9 个 tracked lock 路径（含两层包路径），`git status --short` 为空 |
| 仅显式路径提交、每 Task 单 commit、不用 `git add -A` / `commit -a` | 满足 | Task 4 仅本 spec 单文件单 commit；T1 / T2 / T3 各 1 commit、无 fix round |
| 全量 suite 只跑一次、后台、记录真实 EXIT / 末行 / 三项计数；不改产品代码 / 测试去变绿、不发明豁免 | 满足（如实） | 一次真实后台运行 11m12s，**EXIT=1**、`11:05 +12724 ~2 -34: Some tests failed.`、`[E]`34 / `Some tests failed`1 / `Address already in use`0；未改代码追绿、未重跑、未发明豁免 |
| `git diff --check` clean、无占位符、commit 哈希对 git 核对 | 满足 | 退出 0；§28 哈希逐个 `git log` 核对；§28 全文经占位符扫描通过（无必填量测留空） |
| append-only：§28 追加于 §27.6 之后，不改动任何更早章节 | 满足 | 仅在文件末尾追加 §28，`git diff --numstat 2a4a8e1e7 HEAD` 删除列 = **0** |

**全量 suite 当前非绿、状态 `BLOCKED`（不是 `DONE_WITH_CONCERNS`）、未授予豁免**：10.3 入口全量 suite（`/tmp/spec10-3-entry-suite.log` = `10:52 +12757 ~2: All tests passed!`、**EXIT=0**）与 10.2 交付后复核（§27.6(3) `12:23 +12717 ~2: All tests passed!`、**EXIT=0**）**均全绿**——**10.3 是 1B/10.x 系列首个以全绿基线开始的检查点**，因此本轮 **34 个 `[E]` 全部是 10.3 自身回归，无 baseline 可归因、无 waiver**。失败集合是 34 个确定性第 4 类断言失败（单一根因：registry configure 链漏掉 `ConfigProfileService` 传递调用者），**无 loading 抖动、无端口占用、无环境噪声**。依判据记 `BLOCKED`：**不改产品代码 / 测试去变绿、不重跑全量、不发明豁免、不沿用 1B-1～10.2 的任何噪声裁决**。回归由**交付后**（非本 Task 4）补 per-file `configureForTestWithNoopPorts()` 处理，同 10.2 §27 → §27.6。本记录**不是**全量 suite 失败豁免。

**deferred minors（如实结转、非本检查点修）**：
- **本检查点 10.3 ledger（`.superpowers/sdd/2026-11-13-spec10-3-hook-support/progress.md`）**：(i) 冻结 `_legacyMatrix` 表**无显式 Map 类型注解**（为使 `Map<HookEvent, Map<CliTool` 删除确认 grep 返回 0）；(ii) **pre-bootstrap 静默降级** `supported:false`（与 10.2 一致）。均 plan-sanctioned、review 标 Minor、未改。
- **本检查点新增、优先级最高（交付后必修）**：§28.2 Step 3 的 34 个 `[E]` 回归（9 个传递调用测试文件缺 registry configure）——这是 `BLOCKED` 的直接原因，须在交付后修复并复核全量 suite（同 §27.6 模式）。
- **10.2 ledger 结转**：`0xFF6B4FF` 注释 typo（应 `0xFF6B4EFF`）；`team_config.dart` 的 `kDefaultCli` doc 措辞；per-file-isolate / report SKIP 清单 category-level 措辞。
- **10.1 的 2 个遗留 no-op 注释 / `_configured` 顺序（§26.5，仍 open）**：`_EmptyModelCatalog` / `_NullAcpRuntime` 缺逐类 §19.3#2 注释；`_configured = true` 在 `registerAllAgents` 之前置位（建议移到 register 返回之后）。
- **§24–§27 的 doc nit**（批量结转 Spec 10 facade / 注释清理，不逐条重列）。
- **app↔package 双份副本收敛（§25.4#10 / §25.5(e)）**：`ClaudeTerminalBehavior` / `ClaudeNativeCommands` app 侧与 claude 包内两份重复实现 → **10.5** 收敛。

### 28.6 交付后回归修复与全量 suite 复核（append-only 追加，§28 的 BLOCKED 记录为历史、不改写）

§28.2 Step 3 / §28.5 记录的 `BLOCKED` 是**首次全量 suite** 的如实状态（`/tmp/spec10-3-full-suite.log`，`11:05 +12724 ~2 -34: Some tests failed.`、EXIT=1、`[E]`34）。它暴露的是 **10.3 自身引入的真实回归**（单一根因：查询类改查 registry 后，`grep HookEventCapability` 枚举漏掉经 `ConfigProfileService._provisionStagedResources` → `hook_assembler` 的**传递调用链**），不是基线失败、不是抖动、不是可授予豁免的噪声——依判据记 `BLOCKED`、不改代码追绿、不重跑、不发明豁免，是正确的。本节追加**交付后修复**与**修复后复核**，§28 原文保留不改（append-only）。

**(1) 回归定性与失败全集**。日志 `Failing tests` / `[E]` 去重后**恰好 10 个文件**：`test/cubits/{chat_cubit_session_launch_test, chat_cubit_test, chat/session_launch_lifecycle_gate_test}.dart`、`test/integration/turn_completion/cursor_stop_hook_investigation_test.dart`、`test/services/chat/session/session_lifecycle_service_test.dart`、`test/services/provider/{config_profile_service_rtk_test, config_profile_service_test, cursor/cursor_home_provisioner_overlay_test, cursor/cursor_home_provisioner_test}.dart`、`test/smoke/app_shell_smoke_test.dart`。这些文件都在 T3 定向集之外（定向集是 `test/models`、`test/services/cli` 等），故 T3 定向 `+1640` 绿、全量才暴露。错误形态统一为 `ResourceAssemblyException: Hook event preToolUse is unsupported by claude/flashskyai/cursor` = registry 未 configure → `HookEventCapability.supports()` 静默降级 `supported:false` → hook 装配判 unsupported。**1B-9 / 10.2 / §28.3(6) 的「枚举漏传递调用者」教训第三次重演**。

**(2) 修复（真实回归修复，非弱化测试）**：`04892d03b` — `test(hooks): configure the agent registry in transitive hook-assembly test callers`。对**且仅对**这 10 个失败文件，各加 2 行：`import 'package:teampilot/services/cli/registry/agent_ports/app_agent_registry.dart';` + main 首行 `setUp(() => AppAgentRegistry.instance.configureForTestWithNoopPorts());`（与 T3 已改的 17 个文件同构，per-file isolate、幂等 `_configured` guard）。逐文件 `git diff --numstat` = `2 0`，**零断言改动、零测试删除、未改任何产品代码**。静态 grep 另找到 41 个「未 configure 的潜在传递调用者」，但它们全量未红（实际未触达查询类），**刻意不做 blanket patch**（避免过度修改）；ground truth 是全量 suite。修复前定向实跑这 10 文件 `+134 All tests passed!`、`flutter analyze` 81/0。

**(3) 修复后全量 suite 复核（一次真实运行，后台）**：`/tmp/spec10-3-full-suite-rerun.log`，墙钟 11m00s，**实测 EXIT=0**，末行 **`10:52 +12758 ~2: All tests passed!`**，`[E]` **0**、`Some tests failed` **0**、`Address already in use` **0**；10 个修复文件在复核日志中零 `[E]`。与首次 suite 比对：`-34` 全部消失、通过数 `+12724 → +12758`（+34 = 34 个回归用例恢复通过），`~2` 不变；与**全绿入口基线** `/tmp/spec10-3-entry-suite.log`（`10:52 +12757 ~2: All tests passed!`、EXIT=0）比对为 **+1**（T3 冻结等价测试的 1 个 case，符合 §28.2 的「± few」预期）。这是**代码变更后的正当复核**（`04892d03b` 改了 10 个测试文件、`[E]` 34→0、失败集合由实变空），不是重跑追绿，也不沿用 §16.7 / §17.8 的任何环境噪声裁决。

**(4) 最终 gate status**：4 包 common **35** / api **49** / claude **6** / bundle **11**；boundary gate **8/8**；生成物 `register_all.g.dart` sha256 `f6c12147e0fa8d13f0fe1e110dc8ea0cb47e585e36340a436f2ea54bab10661a`（10.3 全程未变，未重跑 build_runner）；`flutter analyze` **81 / 0 errors**；changed common/api/11 包 `dart analyze` 0 issues；全量 suite **全绿 EXIT=0**；锁文件还原、工作树干净。**10.3 状态由 `BLOCKED` 结清为交付完成；未授予、也不需要任何全量 suite 失败豁免**（终态无失败）。至此 10.1 / 10.2（经 §27.6）/ 10.3（经 §28.6）三个检查点**终态全量 suite 均全绿**。

**(5) 结转与序列化**。§28.3(6) 已如实记「configure 链经全量证明仍不完整」；本节结清之。教训固化进 10.4 配方：**凡把静态查询改为 registry 运行时解析，测试消费者枚举必须覆盖传递调用链（按被调用生产符号如 `ConfigProfileService` / `HookAssembler` 反查测试），并在交付前以全量 suite 为 ground truth，不能只靠 `grep <查询类名>` + 定向集**。本节是 §28 之后的追加记录，§28.1 的交付提交表不含 `04892d03b` 与本节提交——它们是验收记录之后的 fix round，非 Task 交付提交。Spec 10.3 最终提交序列（base `573a9e74b`）：`62cfddd10`(plan) → `5cd6e318a`(T1) → `64beb0e70`(T2) → `2a4a8e1e7`(T3) → `f47ff2465`(§28 record) → `04892d03b`(回归 fix) → 本节提交(§28.6)。

## 29. Spec 10.4 验收记录（per-CLI cache layout 去中心化到 11 个 per-agent `CacheLayoutCapability`）

日期 2026-11-14。BASE = `4f6955e91`（T3 交付提交，本记录写入前的 HEAD）；checkpoint 入口 = `d6a5ef969`（10.3 §28.6 的交付终态）。本检查点**不新增任何产品代码 / 测试**，只写本 spec 记录 + 实跑验收门禁；全量 suite 复用 T3 之后控制器亲跑的一次真实运行（`/tmp/spec10-4-full-suite.log`，HEAD = `4f6955e91`，即本 Task 的 BASE），**不重跑**。

**状态：`DONE`（全绿）。** 交付门禁（4 包 / 边界 / analyze / 生成物 / Task 级评审）全绿，且全量 suite **EXIT=0**（`10:46 +12759 ~2: All tests passed!`、`[E]` 0 / `Some tests failed` 0 / `Address already in use` 0），与 10.4 入口全绿基线（10.3 §28.6 `/tmp/spec10-3-full-suite-rerun.log` = `10:52 +12758 ~2: All tests passed!`、EXIT=0）相比仅 **+1** 个用例（T3 新增的冻结等价测试 1 个 case）。这是 10.1 / 10.2（经 §27.6）/ 10.3（经 §28.6）全部结清之后，**首个入口与终态均全绿、且 Task 1–3 全程无回归修复轮**的检查点。

### 29.1 交付提交

`git log --oneline d6a5ef969..HEAD` 实测 4 条，加本 §29 提交共 5 条 = **3 条交付提交 + 1 条计划提交 + 1 条本记录**：

| commit | 标题 | 归属 | 备注 |
|---|---|---|---|
| `153bb463d` | `docs: add Spec 10.4 plan (per-CLI cache layout to CacheLayoutCapability)` | 计划（单列，不计交付） | 1 文件 +198 |
| `1a8263c56` | `refactor(cache): sink CliCacheBinding to common and add CacheLayoutCapability contract` | Task 1 | 7 文件 +101/−12 |
| `43420f5b3` | `feat(agents): declare per-agent CacheLayoutCapability for the shared-cache mirror` | Task 2 | 12 文件 +77 |
| `4f6955e91` | `refactor(cache): resolve the CLI cache layout through the agent registry, drop the per-CLI switch` | Task 3 | 5 文件 +73/−51 |
| 本提交 | `docs: record Spec 10.4 (cache layout de-centralization; full suite green)` | Task 4（本记录） | 单文件单 commit |

- **每 Task 单 commit 成立**：T1 / T2 / T3 各 1 个提交，**均无 fix round**；各通过一次 task-scoped review，**全 Approved，0 Critical / 0 Important**（T3 有 5 条 informational Minor，见 §29.5）。交付合计（不含计划与本记录）**23 文件 +441/−55**（`git diff --shortstat d6a5ef969..HEAD`）。
- **T1（7 文件）**：`CliCacheBinding` 逐字下沉 `teampilot-common`（`lib/src/cache/cli_cache_binding.dart` + barrel + 37 行单测），api 新增 `CacheLayoutCapability`（`lib/src/capabilities/cache_layout_capability.dart` + barrel + 37 行单测），app `workspace_cli_cache.dart` 删本地 `CliCacheBinding` 定义改引 common（`bindingFor` 与 4 常量未动，行为零变化）。
- **T2（12 文件）**：11 个 agent definition 的 `capabilities` getter 各追加 `CacheLayoutCapability`（cursor +11 / opencode +13 / codex +4，其余 8 包各 +1 行空 `const []`），加 1 个 41 行契约等价测试。
- **T3（5 文件）**：`bindingFor` 删 11 臂 switch 改查 registry（`workspace_cli_cache.dart` +7/−43）；等价测试改为冻结 `_expected` 表（+57/−8）；3 个测试文件各 +3 行（import + `setUp`）。
- **无 fix round / 无回归修复 commit**：本检查点不存在 10.2 `516b505b8`、10.3 `04892d03b` 那样的交付后修复提交；`git log d6a5ef969..HEAD` 即全部提交，无隐藏追加。

### 29.2 验证数据（命令、退出码、计数，全部实测）

**Step 1 — 生成物、4 包、边界门禁、analyze（本 Task 实跑）**：

- `sha256sum packages/teampilot-agents/teampilot-agents-bundle/lib/register_all.g.dart` → `f6c12147e0fa8d13f0fe1e110dc8ea0cb47e585e36340a436f2ea54bab10661a`，**整个 10.4 未变**（capability 在各 def 的 getter 内，未重跑 `build_runner`）；`grep -c "registry.register"` = **11**。
- 4 包 suite（`RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package <dir>`，**退出均 0**、末行均 `All tests passed!`）：common **+38** / api **+52** / claude **+6** / bundle **+11**。相对 10.3 终态（35 / 49 / 6 / 11）：common **+3**、api **+3**（T1 的两个新单测文件各 3 个 case），claude / bundle 不变。
- 边界门禁（含在 bundle run 内，`test/agent_boundary_test.dart`）→ **8/8**，退出 0（common 纯 Dart / agent 包不 import app / agent 包互不 import / 容器只放包 / api 不 import app / common 不 import app / common 只依赖仓内纯 Dart 包 / agent 包不 import app 侧 port adapter）。
- `flutter analyze --no-fatal-infos --no-fatal-warnings` → **退出 0**、`81 issues found. (ran in 9.5s)`、`error •` **0**（**81 / 0**）。基线 81 与 10.3 一致，10.4 新增 **0** diagnostics。
- 包级 `dart analyze`（root `analysis_options.yaml` 排除 `packages/**`）：**11 个 agent 包 lib** → 全 `No issues found!`；**common lib 2 个 info / api lib 1 个 info** —— 均为 **pre-existing、在未改动文件**（`ask_user_answer_pending_store.dart:40,46` 的 `annotate_overrides`×2、`agent_registry.dart:45` 的 `unnecessary_getters_setters`），0 warning / 0 error、退出 0，与 10.3 §28.2 完全同源，不计入 10.4 引入项。

**Step 2 — 等价测试 / 反向验证 / 定向计数（T1–T3 结转，报告在 `.superpowers/sdd/2026-11-13-spec10-4-cache-layout/`）**：

- 契约等价测试 `test/services/storage/cache_layout_equivalence_test.dart`：遍历 **11 个 `CliTool.values`**，逐 CLI 断言冻结表存在 → capability 非空 → 条数相等 → 按序比 **3 个字段**（`cacheRel` / `toolRel` / `isFile`）。覆盖 **7 条 binding**（cursor 2 / opencode 3 / codex 2）+ **8 个空表**。`setUp(() => AppAgentRegistry.instance.configureForTestWithNoopPorts())`。
- 冻结表 `_expected` 是从被删 switch **逐字复制**的测试内 `const Map<String, List<CliCacheBinding>>`，**不 import 11 个 definition**（源 `4f6955e91^:client/lib/services/storage/workspace_cli_cache.dart:48-95`），因此包内 binding 漂移会让测试 RED，而不是被静默跟随；反向改冻结表也同样与包定义背离——两个源**互不派生、非自证**。
- **反向验证共 3 次，均 RED→恢复**：T2 ①移除 cursor 的 `CacheLayoutCapability` → `Expected: not null / cursor missing CacheLayoutCapability`；②篡改 codex `toolRel` `plugins/cache` → `plugins/CACHE` → `Differ at offset 8 / codex[1].toolRel`；T3 ③在冻结表/包侧重做同一篡改 → 同样 RED。三次均以 re-apply 恢复（非整文件 `git checkout`），恢复后 `+1: All tests passed!`。
- **T3 的 RED→green 定量**：`git stash push` 三个测试文件（保留新 `bindingFor`）→ `00:00 +27 -11: Some tests failed.`（`runtime_layout_test` 10 项 + `workspace_cli_cache_test` 1 项）；恢复后 4 个 storage/launch 文件合计 `+40: All tests passed!`。`session_lifecycle_connect_coordinator_test.dart` 未红（其 SSH / overlay 路径未触达 `bindingFor`），其 `setUp` 按「configure, never weaken」保守保留、行为中性。
- **本 Task 定向复跑**：`cache_layout_equivalence_test` + `workspace_cli_cache_test` + `runtime_layout_test` → `+39: All tests passed!`、EXIT=0。**零断言弱化 / 删除 / skip**（T3 `git diff` 显示 3 个测试文件各仅 +3 行 import + `setUp`，断言体字节未变）。

**Step 3 — 全量 suite（一次真实后台运行，T3 后亲跑、本 Task 复用不重跑）**：

```
cd <worktree>/client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart > /tmp/spec10-4-full-suite.log 2>&1; echo EXIT=$?
```

日志 `/tmp/spec10-4-full-suite.log`（38624 行，含 ANSI 字节，统计用 `grep -a`）。**实测 EXIT=0**；末行 **`10:46 +12759 ~2: All tests passed!`**；`[E]` **0**、`Some tests failed` **0**、`Address already in use` **0**。

| | 10.4 入口基线（10.3 §28.6 复核） | 本轮 `/tmp/spec10-4-full-suite.log` |
|---|---|---|
| EXIT | **0** | **0** |
| 末行 | `10:52 +12758 ~2: All tests passed!` | `10:46 +12759 ~2: All tests passed!` |
| `[E]` | 0 | 0 |
| `Some tests failed` | 0 | 0 |
| `Address already in use` | 0 | 0 |
| `~2` | 2 | 2 |

通过数 `+12758 → +12759` = **+1**，恰为 T3 新增的冻结等价测试用例（10.4 的其余新测试在 common / api 包内，只计入 `--package` run、不进 app 全量 suite）；`~2` 不变。入口与终态**均全绿**，因此本轮**不存在任何 `[E]`**，无「噪声 / 豁免」判定需要，也无回归修复。

**收尾**：`--package` 实跑重写了 4 个 tracked `pubspec.lock`（common / api / claude / bundle，bundle 首次因 `pub.dev` TLS 抖动失败一次、重试后 `pub get` 成功），以 `git checkout --` 显式还原；`git status --short` 为空，**worktree 干净**。

### 29.3 设计裁定记录（计划 Design Rulings 6 条全部写入）

**(1) 纯数据 common / 契约 api 分层（1B 既定）。** `CliCacheBinding`（`String cacheRel` / `String toolRel` / `bool isFile`，纯数据、无 Flutter / 无行为）逐字下沉 `teampilot-common`（仅去 `@immutable` 与 flutter import；byte-identical diff 已验证）；`CacheLayoutCapability`（`implements AgentCapability`）留 `teampilot-agent-api`，引用 common 类型（api 已依赖 common）。app `workspace_cli_cache.dart` 改从 common 引入并删除本地定义，T1 阶段 `bindingFor` 与 4 常量零改动、行为不变。

**(2) `CacheLayoutCapability` 是数据载体具体类，不是 11 份实现。** `const CacheLayoutCapability(this.bindings)` + `final List<CliCacheBinding> bindings`；11 个包各自在 definition 的 `capabilities` getter 里给出**数据**（cursor 2 / opencode 3 / codex 2 / 其余 8 个 `const []`，共 7 条 binding，`isFile: true` 3 处 = cursor statsig + opencode `package.json` / `package-lock.json`）。宿主查询统一；capability 缺失时 `?? const []`：对 **8 个空表 CLI 与旧 switch 的空 case 完全等价**，对 cursor / opencode / codex 则在 registry 未配置时**静默降级为空**——这是 **pre-bootstrap 降级**（与 10.2 / 10.3 同源），生产由 `cli_bootstrap_wiring` 的 `configure` 覆盖、测试由 per-file `setUp` 覆盖；不是新增的产品路径分支，但如实记录为 deferred minor（§29.5）。

**(3) 哪些常量留在 app。** `WorkspaceCliCache` 的 4 个静态常量（`cursorPluginsCacheRel` / `cursorStatsigRel` / `codexTmpPluginsCacheRel` / `codexPluginsCacheRel`）、`providerKey` / `globalRoot` / `globalEntryPath` / `workspaceToolRelPath` 留在 app（服务其路径逻辑）；各包的 `CacheLayoutCapability` 填**字符串字面量**（从这些常量逐值复制），保证 byte-faithful。**诚实记录**：删 switch 后这 4 个常量在 `client/lib` 内已无引用（仅剩声明；`cursorPluginsCacheRel` 仍有 7 处测试引用、`codexTmpPluginsCacheRel` 1 处，`cursorStatsigRel` / `codexPluginsCacheRel` 全仓零引用），作为公开 API / 测试锚点保留，**收敛归 10.5**。

**(4) type-level 过渡（同 10.2 `kDefaultCli`、10.3 hook 查询）+ 诚实量化。** `bindingFor(CliTool tool)` **保留 `CliTool` 入参**，内部 `tool.value`（`'cursor'` / `'qoder-cn'` 这类）查 `AgentId`；调用点与返回类型零改动。本检查点消除的是「宿主按 CLI 分派 cache 布局的 **11 臂中心 switch**」（3 个非空 case = 7 条 binding + 8 个空 case），**不是** `CliTool` 类型本身：实测 `client/lib` 仍有 **1836 处 `CliTool`（420 文件）**、**27 处 `CliTool.values`（19 文件）**，`WorkspaceCliCache` 的其它 `CliTool` 用法亦原样保留——全部归 **10.5+ 身份迁移**。**不夸大**。

**(5) 删除 switch 的前置等价闸门 + 删后冻结表。** T2 先建 11 CLI × 3 字段的契约等价测试（旧 `bindingFor` vs 新 `capability(...)`，含顺序），**删 switch 前必须全绿**；T3 删除后把旧源**逐字复制**为测试内 `const _expected` 冻结表，独立于 11 个 definition，继续跑满 11 CLI，gate 不消失、也不自证。3 次反向验证（移除 capability / 篡改 `toolRel` ×2）均 RED→恢复。

**(6) 测试 configure 链（1B-9 / 10.2 / 10.3 教训的第四次应用，本次终成零回归）。** 按**被调生产符号**（`WorkspaceCliCache` / `RuntimeLayout.ensureSessionInheritsCliCache` / 触发 cache inherit 的 session-launch 路径）反查测试，而不是只 `grep WorkspaceCliCache`；T3 定向跑先出现 **11 个 RED**，据此只给 **3 个文件**加 `setUp(configureForTestWithNoopPorts())`（`runtime_layout_test` / `workspace_cli_cache_test` / `session_lifecycle_connect_coordinator_test`），**刻意不做 blanket patch**，最后以**全量 suite 为 ground truth** 确认零回归。对比 10.3 的 34 个 `[E]`：同一条教训、同一套配方，本检查点**未再依赖交付后修复**。

**计划缺陷（如实记录）**：计划口径「`CliTool` 1347 处 lib / 871 文件」与本次实测 `grep -ro "CliTool" client/lib` = **1836 处 / 420 文件**不一致（统计范围/命中定义不同，非 10.4 引入）；`--package` 首次运行遇 `pub.dev` TLS 抖动（EXIT=69，非测试失败），重试即绿；bundle 包 run 会连带 `pub get` 重写 4 个 tracked lock，须显式还原（已按 §28.5 同规则处理）。

### 29.4 `SDD-1B10-SCOPE-01` 后继 / Spec 10 路线图状态

- **10.1 DONE**、**10.2 DONE**（经 §27.6）、**10.3 DONE**（经 §28.6）、**10.4 DONE**（本节，入口与终态全绿、无回归修复）。四个检查点**终态全量 suite 均全绿 EXIT=0**。
- **10.5 起 = 真正的身份迁移与剩余枚举**（本检查点明确 defer，均已量化）：
  - **`CliTool → AgentId`** 分批：models / 持久化 → services → cubits → pages/widgets → 删 `CliTool` enum。
  - **27 处 `CliTool.values`（19 lib 文件）→ `registry.all`**：多数是 UI 下拉 / provider 遍历 / vault 导入 / janitor；换 `registry.all` 返回 `AgentDefinition` 需 `AgentId → CliTool` 桥 + widget 测试 configure 链；`built_in_cli_tools.dart` 的完整性断言与 `team_config.dart` 的 `tryParse` 内部属 legacy 双轨 / 枚举自身，不能直接动。
  - **`cli_bootstrap_wiring.dart` 的 17 段 legacy `CliBootstrapEntry`** → 随 legacy `CliToolRegistry` / `CliBootstrap` 双轨一起收敛或删除（10.1 已裁定双轨暂不动）。
  - **`decode` 去兜底 / `qoderCn` 别名 / `runtime_event_journal` legacy-name 兼容 / RuntimeEvent 能力族**（依赖身份迁移与持久化格式）。
  - **l10n key 表（`appProviderToolLabel` switch）/ `cliToolIconData` → `AgentUiFactory` / app↔package 双份副本 / arb**。
- **明确**：以上是**计划阶段的架构范围裁定（plan-phase scope ruling），NOT 全量 suite 失败豁免（suite-failure waiver）**——终态全绿、`[E]`=0，**未授予、未扩大、也未发明任何豁免**。

### 29.5 gate status + carry-forward

**Global Constraints 逐条满足情况（Spec 10.4 / Task 4，如实）**：

| 约束 | 状态 | 实测 |
|---|---|---|
| 只在 worktree `cli-agent-packages-1a` 内操作、不碰主 checkout | 满足 | 全部命令以该 worktree 绝对路径执行 |
| 不直接调用 `flutter test`；测试一律经 `run_tests.dart`（`RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1`） | 满足 | 4 包 / 门禁 / 定向 / 全量均经 runner，逐条 `EXIT=…` 实测 |
| 内层 `flutter analyze --no-fatal-infos --no-fatal-warnings` 退出 0、`error •` 0、基线 81 | 满足 | `81 issues found. (ran in 9.5s)`，`error •`=0，10.4 新增 0 |
| 生成物 sha 用 `f6c12147…061a` 校验、不重跑 build_runner | 满足 | `sha256sum` 实测一致，全程未变；11 行 `registry.register` |
| 边界门禁 8/8 | 满足 | `+8`，退出 0 |
| 包级 `dart analyze` 覆盖改动 lib（root analyze 排除 `packages/**`） | 满足 | 11 agent 包 `No issues found!`；common/api 共 3 个 pre-existing `info` 在未改动文件、0 warning / 0 error（如实） |
| 锁文件提交前 `git checkout --` 还原；不提交 `pubspec.lock` / `build/` / `.dart_tool/` | 满足 | 4 个被重写 → 显式还原；`git status --short` 为空 |
| 仅显式路径提交、每 Task 单 commit、不用 `git add -A` / `commit -a` | 满足 | Task 4 仅本 spec 单文件单 commit；T1 / T2 / T3 各 1 commit、无 fix round |
| 全量 suite 只跑一次、记录真实 EXIT / 末行 / 三项计数；不改产品代码 / 测试去变绿 | 满足（如实） | 复用 T3 后一次真实运行：EXIT=0、`10:46 +12759 ~2: All tests passed!`、`[E]`0 / failed 0 / AddrInUse 0 |
| `git diff --check` clean、无占位符、commit 哈希对 git 核对 | 满足 | 退出 0；§29.1 哈希逐个 `git log` 核对；本节经占位符扫描通过 |
| append-only：§29 追加于 §28.6 之后，不改动任何更早章节 | 满足 | 仅在文件末尾追加 §29，`git diff --numstat 4f6955e91 HEAD` 删除列 = **0** |

**全量 suite 状态：全绿 `EXIT=0`（`DONE`，非 `BLOCKED`、非 `DONE_WITH_CONCERNS`）。** 10.4 入口（10.3 §28.6 复核 `10:52 +12758 ~2`、EXIT=0）与终态（`10:46 +12759 ~2`、EXIT=0）**均全绿**，因此**任何 `[E]` 都只能是 10.4 回归**——本轮一个都没有，`[E]`=0、`Some tests failed`=0、`Address already in use`=0，`~2` 不变，通过数 +1 已归因为新增测试。**未做任何追绿重跑、未改产品代码 / 测试去变绿、未发明豁免**（终态无失败，无豁免可授予）。

**deferred minors（如实结转、非本检查点修）**：
- **本检查点 10.4 ledger（`.superpowers/sdd/2026-11-13-spec10-4-cache-layout/progress.md`）**：T3 review 的 5 条 informational Minor —— (i) gemini 的「no shared-cache mirror」解释注释随 switch 删除而丢失（建议在 `bindingFor` 补一行 doc 或搬进 gemini def）；(ii) 4 个 `cursor*/codex*` cache 常量在 lib 内已无引用（见 §29.3(3)），归 10.5 cleanup；(iii) T3 report 的调用点枚举漏列 `ensureSessionInheritsOpencodePluginDeps` / `OwnsCodexTmpPlugins` 两个 sibling symbol（已核不会红）；(iv) T3 的 review 包未落盘为独立 diff 文件（由 reviewer 从 git 重建）；(v) 冻结表 tamper 方向未单独实测（按构造成立，T2 已实测 capability 侧方向）。均报告 / 注释 / 清理层，**零产品代码或契约语义影响**。
- **10.3 ledger 结转（`2026-11-13-spec10-3-hook-support`）**：冻结 `_legacyMatrix` 表**无显式 Map 类型注解**；**pre-bootstrap 静默降级** `supported:false`（与 10.2 一致）。均 plan-sanctioned、review 标 Minor、未改。
- **10.4 pre-bootstrap 静默降级**：registry 未 configure 时 `bindingFor` 对 cursor / opencode / codex 返回 `const []`（旧 switch 恒返回 2–3 条），即共享 cache 镜像静默不建。生产 bootstrap 先 `configure`，与 10.2 / 10.3 同类；**建议 10.5 统一评估**「capability 查询在未配置时是否应 assert / 记日志」，本检查点按既有先例不改。
- **10.2 ledger 结转**：`0xFF6B4FF` 注释 typo（应 `0xFF6B4EFF`）；`team_config.dart` 的 `kDefaultCli` doc 措辞；per-file-isolate / report SKIP 清单 category-level 措辞。
- **10.1 的 2 个遗留 no-op 注释 / `_configured` 顺序（§26.5，仍 open）**：`_EmptyModelCatalog` / `_NullAcpRuntime` 缺逐类 §19.3#2 注释；`_configured = true` 在 `registerAllAgents` 之前置位（建议移到 register 返回之后）。
- **§24–§28 的 doc nit**（批量结转 Spec 10 facade / 注释清理，不逐条重列）。
- **app↔package 双份副本收敛（§25.4#10 / §25.5(e)）**：`ClaudeTerminalBehavior` / `ClaudeNativeCommands` app 侧与 claude 包内两份重复实现 → **10.5** 收敛。

## 30. Spec 10.5 阶段记录（presentation fan-out：图标表交付 + 剩余范围裁定）

日期 2026-11-14。BASE = `8bbb9d695`（10.4 §29 交付终态）。**状态：`PARTIAL`** —— Task 1 已交付并全绿，Task 2/3 经实测判定为**无收益 churn 或需前置架构**，追加范围裁定后结转 10.6+；不是失败、不涉及任何 suite 豁免（终态全绿）。

### 30.1 已交付：Task 1（`d59663d98`）

`refactor(cli): key the fallback icon table by agent identity`，2 文件（`client/lib/widgets/cli/cli_brand_icon.dart` 改 + `client/test/widgets/cli/agent_fallback_icon_gate_test.dart` 新）。

- 删 11 臂 `switch (CliTool)`，改 `const Map<String, IconData> _agentFallbackIcons`（键 = `AgentId.value`，11 个值逐条沿用旧 switch）+ `IconData? agentFallbackIcon(String)`；`cliToolIconData(CliTool)` 保留形参（type-level 过渡）并回落 `Icons.terminal_outlined`。
- **运行时不查 registry**（纯 const 表），避免 10.3 式 configure 链回归；`CliTool` 形参未变，调用点零改动。
- 编译器穷尽性由 3 个 gate case 替代：11 个注册身份全部有图标、`cliToolIconData` 与表逐项一致、未知身份返回 null。
- 验证：`/tmp/spec10-5-full-suite.log` **EXIT=0**、末行 `14:44 +12762 ~2: All tests passed!`、`[E]`0 / `Some tests failed`0 / `Address already in use`0；对比 10.4 终态 `+12759` = **+3**（新增 gate 3 个 case）。`flutter analyze` **81 / 0**（含新测试在内 0 新增）。生成物 sha `f6c12147…` 未变（未触碰 packages）。worktree clean。

### 30.2 入口实测：剩余 `CliTool` 表只有 5 个文件 / 114 箭头 case

`grep -rn "CliTool\.[a-zA-Z]* *=>" client/lib` 实测：

| 文件 | case | 性质 |
|---|---|---|
| `widgets/app_provider/provider_credential_action_bar.dart` | 66 | **纯 l10n 文案**（sectionTitle 11 + actionLabel 4×11 + revokeConfirm 11） |
| `widgets/app_provider/provider_credential_messages.dart` | 22 | **纯 l10n 文案**（success 11 + genericFailure 11） |
| `widgets/cli/cli_brand_icon.dart` | 11 → **0** | 已在 §30.1 消除 |
| `l10n/l10n_extensions.dart` | 11 | `appProviderToolLabel` 文案 |
| `services/chat/launch/session/member_acp_stamp.dart` | 4 | ACP seed 选择（claude/codex/cursor/opencode） |

同形命中但**不是** `CliTool` switch、不计入：`cli_launch_custom_fields.dart`（按 `cliFieldKind`）、`toolchain_executable_discovery.dart`（按 git/node `toolId`）、`timeline_merge.dart`（按 delta 类型）。

### 30.3 设计裁定（Task 2 / Task 3 不做，理由量化）

**(1) 99 个 l10n case 不合并、不搬包。** D8 规定 arb 是唯一文案来源、文案留 app；agent 包拿不到 `AppLocalizations`。把 5 个 switch 合并成 1 张 identity-keyed 表，**条目数不变（88 个闭包条目）**、知识不减少，只是把「新增 CLI 改 5 处」变「改 1 处 88 条的表」，同时失去 `switch` 的编译期穷尽性（需另加冻结快照 gate）。判定为 **churn，不做**；真正的收敛发生在身份迁移之后（`switch (agentId)` 由模型层统一提供）。

**(2) `member_acp_stamp` 4-case switch 不动。** 它映射「4 个有 ACP seed 偏好的 CLI」，与新增 CLI 无关（新 CLI 落在 `_ => false`），改成 `Map<String,bool>` 只是把 `switch` 换成查表、每次调用多建一个 map，零收益。

**(3) provider preset 模板表（`managed_provider_cli_binding.dart` 的 `_officialTemplates`）与 credential UI 不在本检查点搬 capability。** 模板值是 `AppProviderConfig`（app 模型）且按 preset id 从 4 个 app 侧 `*ProviderPresets.byId` 取；capability 只能携带 preset id，app 侧仍需 `cli.value → Presets 类` 的映射表——**表只是搬家**。收益要等 provider preset 本身下沉，属 10.6+。

**(4) app↔package 双份副本（`ClaudeTerminalBehavior` / `ClaudeNativeCommands`）现在无法收敛（修正 §29.5 的「10.5」估计）。** app 侧副本由 legacy `CliToolRegistry` 的 definition 使用、包内副本由 `ClaudeAgentDefinition` 使用；app **不得 import 具体 agent 包**，所以在 legacy 双轨（`cli_bootstrap_wiring` 17 段）删除之前，两份必须并存。实际收敛点 = legacy 删除（身份迁移完成之后），记 **10.7+**。

### 30.4 身份迁移（`CliTool → AgentId`）实测规模与配方

- 现状：`client/lib` **1826 处 `CliTool` / 420 文件**；`CliTool.values` 27 处（19 文件）。按目录：`services/cli` 549、`services/chat` 252、`widgets/app_provider` 134、`pages/home_workspace` 109、`cubits/` 106、`models/` 92，其余 ≤40。
- `AgentId`（`teampilot-common`）已具备迁移所需的全部能力：`value` / `fromJson` / `toJson` / `==` / `hashCode`，**JSON 形态与 `CliTool.value` 完全一致**（持久化格式不变）。
- 配方（每个批次必须独立可编译、全量 suite 为 ground truth）：
  1. 桥接：`extension` 提供 `CliTool.agentId` 与 `AgentId → CliTool` 反查（迁移期双向）。
  2. 叶子批次：按子系统把**内部**类型换成 `AgentId`，边界处 `.agentId` 转换；每批 1 个 commit + 定向测试。
  3. 模型翻转：`TeamMemberConfig` / `AppProviderConfig` / `SessionUsage*` 等字段换 `AgentId`，`decode` 去 `?? claude` 兜底、保留 `qoder-cn` 别名与 journal legacy-name 兼容。
  4. 删除 `CliTool` enum、legacy `CliToolRegistry` / `CliBootstrap`（`cli_bootstrap_wiring` 17 段）与 app↔package 双份副本。
- 下一检查点 **10.6 = 首个叶子批次试点：usage 子系统**（`models/session_usage*.dart` + `services/usage/*` + `pages/usage/*`，约 30 文件；`Map<CliTool,int>` / `CliTool.index` 排序必须在试点中给出 `AgentId` 方案）。试点成功后再按目录批量推进。

### 30.5 gate status + 结转

| 约束 | 状态 | 实测 |
|---|---|---|
| 只经 `run_tests.dart`（`RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1`），不直接 `flutter test` | 满足 | 定向 + 全量均经 runner |
| `flutter analyze --no-fatal-infos --no-fatal-warnings` 退出 0、`error •` 0、基线 81 | 满足 | `81 issues found`、`error •`=0（新增测试的 unused import 已在提交前修掉） |
| 全量 suite 必须 EXIT=0 | 满足 | `/tmp/spec10-5-full-suite.log` EXIT=0、`+12762 ~2`、`[E]`0 |
| 生成物 sha 不变 | 满足 | `f6c12147…061a`（未触碰 packages / 未重跑 build_runner） |
| 仅显式路径提交、无 `git add -A` | 满足 | `d59663d98` 两文件；本节提交两文件（spec + 1 行过时注释修正） |
| append-only | 满足 | 仅在文件末尾追加 §30，`git diff --numstat d59663d98 HEAD` 删除列 = 0 |

**结转（10.6+）**：身份迁移 4 步配方（§30.4）；88+11 个 l10n case 随身份迁移改为 `switch (agentId)` 或保留（文案仍在 app）；`member_acp_stamp` 4 case；provider preset 表；legacy 双轨 + 双份副本；10.1 / 10.2 / 10.3 / 10.4 的既有 minors（§29.5 原样有效，未在本检查点处理）。

## 31. Spec 10.6 验收记录（身份迁移第一叶子批：usage 子系统 `CliTool → AgentId`）

日期 2026-11-14。BASE = `7019a1e4f`（10.5 §30）。**状态：`DONE`（全绿）**，含一次真实回归修复轮。

### 31.1 交付

| commit | 内容 |
|---|---|
| `b0542cfb4` | `refactor(usage): carry agent identities as AgentId in the usage subsystem` —— **42 文件 +218/−116**（34 改 + 2 新 + 6 个 per-CLI usage 测试修复） |

迁移的标识位置：`SessionUsageEvent.cli`、`UsageFilter.cli`、`UsageGroup.clis`、`UsageChartDay.tokensByCli`、`UsageCliSlice.cli`、`SessionUsageState.cli`、`UsageDashboardEngine.heatmapFor(cli:)`、`buildUsageHeatmap(cli:)`、`usageCliLabel/usageCliColor`。生产方：9 个 per-CLI usage parser（`services/cli/{antigravity,claude,codebuddy,codex,gemini,grok,opencode,qoder}`）+ cursor account 事件源。

### 31.2 验证（实测）

- **全量 suite**：`/tmp/spec10-6-full-suite-rerun.log` **EXIT=0**、末行 `14:19 +12767 ~2: All tests passed!`、`[E]`0 / `Some tests failed`0 / `Address already in use`0。对比 10.5 终态 `+12762` = **+5**（新增 `agent_identity_test.dart` 5 个 case）。
- 定向：usage 子系统（models/services/pages/cubits/app/cursor_usage）**+249**；6 个 per-CLI usage 测试修复后 **+44**；`agent_identity_test` **+5**。
- `flutter analyze --no-fatal-infos --no-fatal-warnings` **81 / 0**（基线 81，新增 0）。
- 生成物 sha `f6c12147…` 未变（未触碰 packages）。
- `CliTool` 存量：**1826 → 1801 处**、**420 → 407 文件**；`CliTool.values` 仍 27 处（独立任务）。

### 31.3 设计裁定

**(1) `models/agent_identity.dart`（app 侧）**：`tryDecodeAgentId`（trim + lowercase + `AgentId.isValid`）/ `decodeAgentId(raw, fallback:)`（缺省或非法回落）；迁移桥 `CliTool.agentId` 与 `cliToolOf(AgentId)`（临时，随 enum 删除）。模型层因此**不依赖 services**（registry 不在 models 里查），符合 `CODE_QUALITY.md` 分层。

**(2) decode 语义的第一个落点（「去兜底」）**：旧 `CliTool.tryParse(raw) ?? kDefaultCli` 会把**任何未知值**塌缩成 claude；新实现只在**格式非法**（空 / 大写 / 空格）时回落 `kDefaultCli.value`，**格式合法但未注册**的 id（如 `'future-agent'`）**原样保留**。`AgentId` 的正则是 `^[a-z0-9_-]+$`，历史持久化值（`'claude'`/`'qoder-cn'`）不受影响；`'qoderCn'`（含大写）仍回落，与旧行为一致。测试固定。

**(3) 排序变化**：`UsageGroup.clis` 由 `CliTool.index`（枚举声明序）改为 `AgentId.value` 字典序。唯一可观察差异是同一行多 CLI 徽标的顺序；无测试依赖旧序。**如实记为行为可见变化**。

**(4) 边界转换**：`CliBrandIcon`（23 处调用，仍收 `CliTool`）在 usage 表里用 `cliToolOf(cli) ?? kDefaultCli`；filter bar 仍遍历 `CliTool.values`（27 处收敛是独立任务），选择时 `.agentId`；`UsageScanContext.cli`（legacy scan 协议）保持 `CliTool`，未在本批迁移。

### 31.4 回归与教训（如实）

**首次全量 suite `EXIT=1`、`[E]`=7**（`/tmp/spec10-6-full-suite.log`，`17:25 +12760 ~2 -7`）：全部是 per-CLI usage 测试里 `expect(event.cli, CliTool.x)` 这种**动态 matcher 断言**——`flutter analyze` 不会报错（`expect` 第二参是 `dynamic`），定向套件也没覆盖到这些文件，只有全量 suite 触达。修复：6 文件 7 处断言改 `const AgentId('...')`，零行为改动。

**教训（新增到 10.3 配方）**：身份类型迁移的消费者枚举有**两条**通道——(a) 编译错误（analyze 可发现）；(b) `expect(x.cli, CliTool.y)` / `==` 等**动态比较**（analyze 不可发现）。后者必须用 `grep -rn "\.cli, CliTool\.\|\.cli == CliTool\." test` 主动扫描，并以全量 suite 为 ground truth。本次已按此扫描修复；修复后重跑全量 **EXIT=0**（正当复核，非追绿：代码已变、`[E]` 7→0）。

### 31.5 gate status + 结转

| 约束 | 状态 | 实测 |
|---|---|---|
| 只经 `run_tests.dart`、不直接 `flutter test` | 满足 | 定向 + 全量均经 runner |
| analyze 退出 0、`error •` 0、基线 81 | 满足 | 81 / 0（修复轮中新增的 3 个 unused/redundant import 已清） |
| 全量 suite 必须 EXIT=0 | 满足 | 复核 EXIT=0、`+12767 ~2`、`[E]`0 |
| 生成物 sha 不变 | 满足 | `f6c12147…061a` |
| 显式路径提交、无 `git add -A` | 满足 | `git add client/lib client/test`（worktree 仅有本批改动，提交前 `status` 42 行全部为本批） |
| append-only | 满足 | 仅在文件末尾追加 §31，`git diff --numstat b0542cfb4 HEAD` 删除列 = 0 |

**结转 10.7+（按同一配方逐子系统推进）**：`services/provider_usage`（30 处）、`services/hook`（27）、`services/agent_runtime`（26）、`services/resource`（35）、`services/chat`（252，最大，需拆）、`models/` 其余（92）、`cubits/`（106）、`pages|widgets`；`CliTool.values` 27 处 → `registry.all`；`UsageScanContext.cli` 等 legacy 协议边界；最后删 `CliTool` + legacy 双轨。**每批必跑全量 suite**，并执行 §31.4 的双通道消费者扫描。

## 32. Spec 10.7 验收记录（身份迁移第二叶子批：hook import `CliTool → AgentId`）

日期 2026-11-14。BASE = `fe415d00f`（10.6 §31）。**状态：`DONE`（全绿，无回归轮）**。

### 32.1 交付

| commit | 内容 |
|---|---|
| `03bc1ddfa` | `refactor(hooks): carry agent identities as AgentId in hook import` —— **10 文件 +58/−75**（净减 17 行，含死代码删除） |

迁移位置：`HookEventNameMapper.map/表`、`HookImportParser._dialects` / `parseJson(cli:)`、`HookJsonDialect`、3 个 dialect 实现、导入对话框调用点、3 个测试文件。

### 32.2 顺带删除的死代码

`HookJsonDialect.cli`（接口成员 + 3 个实现的 `CliTool get cli`）**全仓无任何读取点**，且 `ClaudeFamilyHooksJsonDialect.cli` 对 flashskyai / codebuddy / qoder / qoder-cn / grok **一律返回 `CliTool.claude`（本身就是错值）**。本批直接删除，而不是把它迁移成 `AgentId`——避免把一个错误的、只读不到的值原样搬运。

### 32.3 设计裁定与实现约束

**(1) `Map<AgentId, …>` 不能是 `const`**：Dart 禁止 const map 的 key 类型重写 `==` / `hashCode`（`AgentId` 两者都重写）。表改为 `static final`，并**私有化为 `_tables`**（全仓无外部读取），保持封装；编译期不可变退化为运行期只读约定，可接受。

**(2) 警告文本 key**：`hook_import_cli_unsupported_${cli.name}` → `${cli.value}`。`name` 与 `value` 仅 `qoderCn` 不同，而 qoder-cn 在 `_dialects` 内（走不到该分支）；其它身份两者相同。**无可观察变化**，但如实记录。

**(3) UI 边界**：`hook_import_dialog` 的 `TpSelect<CliTool>` 保持（27 处 `CliTool.values` 的收敛是独立任务），只在 `parseJson(cli: _cli.agentId)` 处转换。

### 32.4 验证（实测）

- 全量 suite `/tmp/spec10-7-full-suite.log` **EXIT=0**、末行 `15:01 +12767 ~2: All tests passed!`、`[E]`0 / `Some tests failed`0 / `Address already in use`0（与 10.6 同通过数，本批未新增测试）。
- 定向：`test/services/hook` + `test/pages/hooks` **+69**；改私有化后复跑 hook import/hooks **+51** 全绿。
- `flutter analyze` **81 / 0**（新增 11 个 unused/redundant import 在提交前全部清掉）。
- 双通道扫描：`grep -rn "\.cli, CliTool\.\|\.cli == CliTool\." test/services/hook test/pages/hooks` = 0 命中（§31.4 教训）。
- `CliTool` 存量：**1801 → 1774 处**、**407 → 401 文件**。
- 生成物 sha `f6c12147…` 未变。

### 32.5 结转

`services/provider_usage`（30 处，依赖 `AppProviderConfig.cli` 仍是 `CliTool`，需边界转换或先迁该模型）、`services/agent_runtime`（26）、`services/resource`（35）、`services/chat`（252）、`models/`（92）、`cubits/`（106）、`pages|widgets`；`hook_event_name_mapper` 8 张 per-CLI 表与 `HookSupportCapability.nativeEvent` 的**反向映射**高度重合但非全等（codex import 表少 5 个事件），合并会改变导入行为 → 需要产品裁定，**本批不做**，记为 10.8+ 候选。

## 33. Spec 10.8 验收记录（身份迁移第三批：runtime events `CliTool → AgentId`）

日期 2026-11-14。BASE = `8fa67e42a`（10.7 §32）。**状态：`DONE`（全绿，含 1 个真实行为 bug 修复）**。

### 33.1 交付

| commit | 内容 |
|---|---|
| `623228c01` | `refactor(runtime): carry agent identities as AgentId in runtime events` —— **28 文件 +126/−92** |

迁移位置：`RuntimeEventEnvelopeDraft` / `RuntimeEventEnvelope.cli`、journal 读写（`'_cli': value` + `tryDecodeAgentId`）、`AgentEventGateway.resolveCli` 回调类型、4 个 projection 的 `ChatInteractionCapability` 查询、`AgentStatusSeatLookup.resolveCli`、5 个 per-CLI `chat_interaction` 的 draft 构造、13 个测试文件。

### 33.2 顺带修复的真实行为 bug

`PromptDeliveryCoordinator._confirmFrom` 用 `delivery.cli == event.cli` / `!=` 比较——`delivery.cli` 仍是 `CliTool`、`event.cli` 已变 `AgentId`，**比较恒为 false**，会让「已提交 prompt 的确认」永远匹配不上（投递状态卡在 `submitIssued`）。该问题**不是编译错误**，只由 `unrelated_type_equality_checks` 这条 info 暴露（3 处）。修法：`delivery.cli.agentId == event.cli`。

**教训（§31.4 的第三通道）**：身份类型迁移的静默消费者有 **3 类**——
1. 编译错误（analyze 可发现）；
2. 动态 matcher `expect(x.cli, CliTool.y)`（仅全量 suite 可发现）；
3. **跨类型 `==` / `!=`**（不报错，只报 `unrelated_type_equality_checks` info）。
每批迁移后必须：`flutter analyze` 输出里 grep `unrelated_type_equality_checks`，并在改动类型的文件里 `grep CliTool` 人工确认比较点。

### 33.3 设计裁定

**(1) 新增窄入口 `teampilot_common/agent_id.dart`**（`export 'src/agent_id.dart'`）。app 里只想要 `AgentId` 的文件若 import 整个 barrel，会把 `agent_status` / `hook_event` / `mcp_server_spec` 一并带进来，令原有的定向 import 变成 `unnecessary_import`（本批新增 40 条）。改用窄入口后 0 新增 lint，也不鼓励 app 依赖 common 的无关类型。

**(2) 边界**：legacy `CliToolRegistry.capability<T>(CliTool)` 仍需 `CliTool`，故 gateway / projections 用 `cliToolOf(...)` 转换；projection 里 `cliToolOf(event.cli) ?? kDefaultCli` 保持查询总能命中。gateway 对无法映射的 id 直接丢弃事件（当前 11 个身份 1:1，实际不可达）。

**(3) journal decode**：`_enumByName(CliTool.values, cliName)` → `tryDecodeAgentId(cliName)`，与 §31.2 的「合法但未注册的 id 保留」一致（持久化格式不变，旧值照常解析）。

**(4) per-CLI 能力文件**：`services/cli/*/capabilities/chat_interaction.dart` 的 draft 构造改用 `AgentId('…')`；同文件里 `managedRuntimeEventHookEntries(cli: CliTool.x, …)`（legacy hook 入口仍是 `CliTool`）**保持原样**，不做越界修改。

### 33.4 验证（实测）

- 全量 suite `/tmp/spec10-8-full-suite.log` **EXIT=0**、末行 `14:18 +12767 ~2: All tests passed!`、`[E]`0 / `Some tests failed`0 / `Address already in use`0。
- 定向：runtime + agent_status + prompt_delivery + chat cubits + 集成测试先 **+551/-2**（2 个 `resolveCli` 断言仍是 `CliTool`）→ 修后 `test/services/agent_status` + `session_launch_host_agent_status_test` **+182** 全绿。
- `flutter analyze` **81 / 0**（新增 40 条 `unnecessary_import` 通过窄入口一次性消除；3 条 `unrelated_type_equality_checks` 修复后归零）。
- `CliTool` 存量：**1774 → 1761 处**、**401 → 398 文件**。
- 生成物 sha `f6c12147…` 未变（common 新增的是纯 Dart 文件，不触发 build_runner）。

### 33.5 结转

`services/provider_usage`（30，依赖 `AppProviderConfig.cli`）、`services/resource`（35）、`services/chat`（252）、`models/`（92）、`cubits/`（106）、`pages|widgets`。下一批建议 `services/resource`（contribution provider 的 `final CliTool cli` 字段 + `ResourceAssemblyError.cli`），它会带动 `services/chat/session` 的一批边界转换。

## 34. Spec 10.9 验收记录（身份迁移第四批：`HookEventCapability` 查询改收 `AgentId`）

日期 2026-11-14。BASE = `d41a6b4d2`（10.8 §33）。**状态：`DONE`（全绿，无回归轮）**。

### 34.1 交付

| commit | 内容 |
|---|---|
| `0ba5f7513` | `refactor(hooks): query hook support by AgentId instead of CliTool` —— **21 文件 +59/−48** |

`HookEventCapability.support/supports/nativeEvent` 的第二参数 `CliTool → AgentId`（该类是 10.3 建立的 registry 查询入口，内部本来就只做 `cli.value` 查 `HookSupportCapability`）。17 个 lib 调用点（8 个 per-CLI hook writer、runtime_event 适配、resource 的 3 个 hook provider + hook assembler、hook 编辑器）与 20 个测试调用点改为传 `AgentId` 或 `.agentId`。

### 34.2 设计要点

- **只在边界转换，不扩散类型**：调用方自身仍是 `CliTool`（hook writer 属于 legacy registry 双轨），故 `CliTool.x` 字面量改 `AgentId('x')`、`CliTool` 变量加 `.agentId`；`HookEventCapability` 内部去掉 `team_config` 依赖。
- 8 个 per-CLI hook writer 的 `team_config` import 随之失效并删除（净减 8 行 import）。
- 行为零变化：等价测试 `hook_support_equivalence_test.dart`（154 组合）与 `hook_event_test.dart` 全绿。

### 34.3 验证（实测）

- 全量 suite `/tmp/spec10-9-full-suite.log` **EXIT=0**、末行 `14:22 +12767 ~2: All tests passed!`、`[E]`0 / `Some tests failed`0。
- 定向：`hook_event_test` + 等价测试 + `test/services/cli` + `test/services/resource` + `test/pages/hooks` + `test/services/agent_runtime` **+1640** 全绿。
- `flutter analyze` **81 / 0**（与 HEAD 基线逐条 diff 过，0 新增）。
- `CliTool` 存量：**1761 → 1749 处**、**398 → 389 文件**。
- 生成物 sha `f6c12147…` 未变。

### 34.4 路线修正（如实记录）

本批原计划做 `services/resource`（27 处 `AgentId` 化）。实测该目录的类型翻转会立刻撞上 **legacy `CliToolRegistry`**（`capability<T>(CliTool)` / `providersOf<T>(CliTool)`）与 **legacy `HookCapability` / `HookSeatContextCompleter`**，需要约 19 处 `cliToolOf` 逆向转换，且会连带 `services/chat/launch/config_profile_service`、`mcp_registry_service`、`prompt_hub_service`。尝试后**回滚**（工作树已还原，无残留），改为先做本批（`HookEventCapability` 是 resource 的 hook 路径依赖，先迁它可减少后续逆向转换），符合「先去掉能被 registry 直接回答的 `CliTool` 查询，再处理 legacy 双轨」的顺序。

### 34.5 结转

`services/resource`（27 处；现在 hook 路径只剩 legacy `HookCapability`/`CliToolRegistry` 边界）、`services/provider_usage`（30）、`services/agent_runtime` 剩余 legacy 能力查询、`services/chat`（252）、`models/`（92）、`cubits/`（106）、`pages|widgets`。**下一个真正的大闸门是 models 层**（`AppProviderConfig.cli` / `TeamMemberConfig.cli`）：它同时卡住 provider_usage / ai_generation / mcp / resource 四批；建议单开一个 checkpoint 做「模型翻转 + 全量 suite」。

## 35. Spec 10.11 验收记录（投递身份 `PromptDelivery` → `AgentId`；U1 实测规模）

日期 2026-11-14。BASE = `a56d26f8e`（10.10 计划）。**状态：`DONE`（全绿）**；U1（会话身份簇）本轮**实测后未执行**，数据记录在 §35.4。

### 35.1 交付

| commit | 内容 |
|---|---|
| `d28238195` | `refactor(delivery): carry prompt-delivery agent identity as AgentId` —— **14 文件 +47/−36** |

`PromptDelivery.cli` / `PromptDeliveryRequest.cli` → `AgentId`（store 读写 `value` / `tryDecodeAgentId`）；`prompt_delivery_coordinator` 里 10.8 引入的 `delivery.cli.agentId == event.cli` 收敛为 `delivery.cli == event.cli`（两侧现在同类型）；`tab_member_pty_delivery` 在构造点 `.agentId`、legacy `TerminalBehaviorCapability` 查询处用桥；`team_generation_handoff_service` 的 lead cli 转换。

新增 **`legacyCliOf(AgentId)`**（`models/agent_identity.dart`）：legacy `CliToolRegistry` 能力的统一桥（`cliToolOf(id) ?? kDefaultCli`），供后续批次复用，避免每处重复写 `??`。

### 35.2 验证

- 全量 suite `/tmp/spec10-11-full-suite.log` **EXIT=0**、末行 `14:32 +12767 ~2: All tests passed!`、`[E]`0。
- 定向：prompt_delivery + team_generation + pty delivery + launch host **+124**；群组 **+414**。
- `flutter analyze` **81 / 0**（与 HEAD 逐条 diff 0 新增；3 个失效 import 已删）。
- `CliTool`：**1749 → 1750 处**（+1 = 新增的 `legacyCliOf` 桥定义）、389 → 387 文件。

### 35.3 设计裁定

投递记录是「会话身份簇」之外的独立单元：它不与 `AppSession.cli` / `SessionMemberBinding.cli` join，因此可以单独翻转。翻转后 10.8 的跨类型比较隐患从结构上消除（不再依赖 `.agentId` 补齐）。

### 35.4 U1（会话身份簇）实测规模 —— 本轮未执行

按 §34 计划尝试把 `AppSession.cli` + `SessionMemberBinding.cli` + `SessionListEntry.cli` 一起翻转，实测：

- **288 个编译错误**：lib **63 处 / 26 文件**，test ~225 处。
- lib 侧 63 处的分布：`session_lifecycle_service` 12、`acp_runtime_attach` 10、`session_connect_orchestrator` 8、`session_repository` 6、`acp_compose_permission` 4、`member_acp_stamp` 3、`session_chat_compose_section` 3，其余 1–2。
- 典型形态：`member.cli ?? session.cli ?? kDefaultCli` 推断成 `Object`；`resolveAcpOnTarget` / `acpAvailabilityFor` / `stampMemberAcp` / `_build(cli:)` / `TeamProfile(cli:)` / `SessionLaunchConfig(cli:)` 等下游签名仍收 `CliTool`。
- 结论：U1 是**一次性大改**，需要把 launcher 的 ACP/launch/config 系列签名一并翻到 `AgentId`，不是「字段 + 桥」能收尾的。已在提交前回滚（工作树无残留），规模数据并入 §10.10 计划。

### 35.5 结转

U1 会话身份簇（288 错误清单已量化，需单开一次完整会话）；U2/U3 按 §10.10 计划；`CliTool.values` 27 处、legacy 双轨、双份副本仍待 U1/U2 之后。

## 36. Spec 10.12 验收记录（会话列表索引 `SessionListEntry` → `AgentId`）

日期 2026-11-14。BASE = `939c0a8b1`（10.11）。**状态：`DONE`（全绿）**。U1 仍未执行（§35.4 数据不变）。

### 36.1 交付

| commit | 内容 |
|---|---|
| `9a66cd261` | `refactor(sessions): carry the session-list index CLI as AgentId` —— **4 文件 +20/−16** |

`SessionListEntry.cli` → `AgentId?`（`fromJson` 用 `tryDecodeAgentId`，`toJson` 仍是 `cli.value`，**索引 JSON 格式不变**）。`fromSession` 由 `session.cli?.agentId` 生成；`toListSession` 回到仍为 `CliTool?` 的 `AppSession.cli` 时用 `legacyCliOf`。

### 36.2 为什么这一片可以单独翻

`SessionListEntry` 是 `AppSession` 的**派生投影**（行字段 + folders，members 为空），不与 `session.cli` / `binding.cli` 做 join 表达式；两端各只有一处构造/还原转换。因此不受 §35.4 的混合类型困境影响，是本轮可安全交付的 U1 切片。

### 36.3 验证

- 全量 suite `/tmp/spec10-12-full-suite.log` **EXIT=0**、末行 `14:24 +12767 ~2: All tests passed!`、`[E]`0。
- 定向 `session_list_entry_test` + `session_list_index_store_test` **+7** 全绿（先用 `expect(entry.cli, CliTool.claude)` 暴露 2 处动态断言 → 改 `AgentId`）。
- `flutter analyze` **81 / 0**（与 HEAD 逐条 diff 0 新增；`session_list_entry.dart` 的失效 `team_config` import 已删）。
- `CliTool`：**1750 → 1747 处**、387 → 386 文件。

### 36.4 结转

U1（`AppSession.cli` + `SessionMemberBinding.cli` + launcher 签名，288 错误清单见 §35.4）仍是唯一的大闸门；U2/U3 见 §10.10。`SessionListEntry` 已提前完成，U1 届时只需把 `toListSession` 的 `legacyCliOf` 去掉。

## 37. Spec 10.14 验收记录（U1 会话身份簇完成：`AppSession.cli` / `SessionMemberBinding.cli` → `AgentId`）

日期 2026-11-14。BASE = `a0e030fa4`（10.13）。**状态：`DONE`（全绿）**。这是 §10.10 计划中的 **U1**，一次提交完成。

### 37.1 交付

| commit | 内容 |
|---|---|
| `559d49e00` | `refactor(sessions): carry session and member-binding CLI as AgentId` —— **151 文件 +517/−354**（单提交：模型 + 全部站点 + 测试） |

- 模型：`AppSession.cli`、`SessionMemberBinding.cli` → `AgentId?`；`fromJson` 改 `tryDecodeAgentId`，`toJson` 仍写 `.value`（**持久化格式不变**）。
- 定义级签名：`copyCliFromSourceBinding` / `_lockedCli` / `SessionMemberCliResolver.resolve()` → `AgentId?`；`member_acp_stamp` 的 `_memberAcpSupported` / `resolveMemberBindingAcp` / `_requestedMemberAcpSeed` → `AgentId?`，seed switch 改 `switch (cli?.value)`。
- launcher 侧：`SessionLifecycleService` / `SessionConnectOrchestrator` / `SessionMemberCliLocks` / `SessionLaunchConfigSnapshot` / `AcpRuntimeAttach` / `TeamSessionMemberPlan` / `SessionProvisionalBuilder` / `SessionChatIdentity` / `WorkspaceSessionContentIndex` / `TeamPilotUsageScanTargetProvider` 的 join 全部在 AgentId 域完成；legacy 边界（`CliToolRegistry`、`TeamProfile.cli`、`MemberConfig.cli`、`SessionLaunchConfig.cli`、`_resolveResume(cli:)`）统一用 `legacyCliOf`。
- 测试：约 120 文件按错误行驱动补 `.agentId`，动态断言（`expect(x.cli, CliTool.y)`）逐个改为 `AgentId`。

### 37.2 关键实现约束（踩坑记录）

1. **`?? kDefaultCli` 必须改成 `kDefaultCli.agentId`**：混合类型会让整个表达式推断成 `Object`，随后 `.value` 与 `cli:` 全崩——这是错误数从 63 反弹到 72/65 的主因。
2. **`.agentId` 是 extension，不能出现在 const 表达式里**：`const SessionMemberBinding(cli: CliTool.x.agentId)` 非法，批量替换时必须改成 `AgentId('x')` 字面量。
3. **nullable 链**：`binding.cli?.agentId` vs `binding.cli.agentId` 由 analyzer 的 `unchecked_use_of_nullable_value` 指出；`a ?? b` 两端都是非空时 `?.`/`!` 会被标为 unnecessary，逐个清掉。
4. **legacy 边界方向要逐个核对**：`CliToolRegistry.launchSecurityFor` / `capability` 仍是 `CliTool`；`launchSecurityFor` 在两处调用里一个是新 registry（AgentId）一个是 legacy，不能盲替换——本轮因此来回改了 3 次。
5. 大批量 import 自动化会误加**自引用 import**与重复 import（`agent_identity.dart` 自身），必须跑一轮 `unused_import` / `duplicate_import` 清理。

### 37.3 验证

- 全量 suite：首次 `/tmp/spec10-14-full-suite.log` **EXIT=1**（2 个动态断言：`session_list_entry_test` / `chat_cubit_session_launch_test`）→ 修复后 `/tmp/spec10-14-full-suite-rerun.log` **EXIT=0**、末行 `14:28 +12767 ~2: All tests passed!`、`[E]`0。
- 定向：`test/services/chat/launch` + `session` + `cubits/chat` + `pages/chat` + `utils/session` + `repositories` **+1876**（修 10 处后复跑绿）；仓库层单跑 **+329**。
- `flutter analyze` **77 / 0**（低于基线 81：顺带清掉 2 个 pre-existing duplicate import + 2 个 pre-existing unused import，均在未触碰逻辑的文件里）。
- `CliTool`：**1747 → 1732 处**、386 → 384 文件（净减少是因为新增了 `legacyCliOf` 边界；**模型层已不再承载 `CliTool`**，这是本批的结构性目标）。
- 生成物 sha `f6c12147…` 未变。

### 37.4 结转

U2（provider/team 身份簇：`AppProviderConfig.cli` / `CliPreset.cli` / `AiFeatureSetting.cli` / `DiscoverableTeam.cli` / `TeamMemberConfig.cli`）、U3（`SimpleLaunchIdentity` / `TeamRosterSlot` / `TeamLaunchConfig` / `TeamGenerationSettings` / `SessionPreferences` / `TeamProfile`）；`UsageScanContext.cli`、`_resolveResume(cli:)`、`MemberConfig.cli` 等 legacy 协议仍收 `CliTool`，待 U2/U3 或 legacy 删除时收尾。

## 38. Spec 10.15 验收记录（U2a-1：`AiFeatureSetting.cli` → `AgentId`）

日期 2026-11-14。BASE = `dcc0ff03e`（10.14 / U2 拆分计划）。**状态：`DONE`（全绿）**。

### 38.1 交付

| commit | 内容 |
|---|---|
| `7cf1c3fd1` | `refactor(ai): carry AiFeatureSetting CLI as AgentId` —— **28 文件 +96/−72** |

`AiFeatureSetting.cli` → `AgentId`（`fromJson` 用 `decodeAgentId(..., fallback: kDefaultCli.value)`，`toJson` 仍 `.value`，**持久化格式不变**）。**未动** `CliPreset.cli`（仍是 `CliTool`，见 §38.4）。

### 38.2 边界处理

- `resolveAiFeatureSetting`：内部统一到 `AgentId`（`preset.cli.agentId`、`stored.cli ?? defaultCli.agentId`）；legacy registry 查询（`ProviderCapability`、`providerForCli` 列表）用 `legacyCliOf`。
- `_defaultProviderId`：`selectedProviderIdByCli` 仍是 `Map<CliTool, String?>` → key 用 `legacyCliOf(cli)`。
- `HeadlessAiService`：两个入口 `final cli = legacyCliOf(setting.cli)`，方法体内部保持 `CliTool`，零散改动。
- `ai_features_config_section`：UI 局部状态 `_cli` 仍是 `CliTool`（下拉项来自 `List<CliTool>`），赋值处 `legacyCliOf(widget.initial.cli)`、写回 `_cli.agentId`。
- `workspace_landing_*` / `new_team_dialog`：在 `SimpleLaunchFourTuple` / `SimpleLaunchIdentity` / `preflight(generatorCli:)` 等仍收 `CliTool` 的边界转换。

### 38.3 验证（实测）

- 全量 suite `/tmp/spec10-15-full-suite.log` **EXIT=0**、末行 `14:31 +12767 ~2: All tests passed!`、`[E]`0。
- 定向（services/ai + pages/config + ai feature 模型/仓储/cubit）**+96** 全绿（含 8 处动态断言修复：`expect(setting.cli, CliTool.x)` → `AgentId`）。
- `flutter analyze` **77 / 0**（与 HEAD 基线逐条 diff 0 新增；本轮清理了 15 个由自动替换产生的 unused import）。
- `CliTool`：**1732 → 1725 处**、384 → 383 文件。
- 生成物 sha 未变。

### 38.4 U2a 拆分结论

`CliPreset.cli` 没有随本批翻转：它同时被 compose cascade / preset 编辑 / onboarding / team generation 使用，且与 `SimpleLaunchFourTuple`、`TeamGenerationSettings` 相互 join；与 `AiFeatureSetting` 一起翻会重演 475 错误的规模。因此 U2a 拆成两半：

- **U2a-1（本批，DONE）**：`AiFeatureSetting.cli`。
- **U2a-2（下一批）**：`CliPreset.cli`，预计涉及 `cli_presets_cubit` / `cli_preset_edit_dialog` / `cli_presets_manage_dialog` / `unbound_compose_body` / `onboarding` / `team_generation_settings`。

U2b（`AppProviderConfig`）与 U2c（`TeamConfig` / `TeamMemberConfig`）仍按 §10.10 拆分执行。

## 39. Spec 10.16 验收记录（U2a-2：`CliPreset.cli` → `AgentId`）

日期 2026-11-14。BASE = `6fc9df874`（10.15 / U2a-1）。**状态：`DONE`（全量 suite 仅 1 个已知 socket flake，非本改回归）**。

### 39.1 交付

| commit | 内容 |
|---|---|
| `a31ea94a1` | `refactor(presets): carry CliPreset identity as AgentId` —— **70 文件 +242/−166** |

`CliPreset.cli` → `AgentId`（`fromJson` 用 `decodeAgentId(..., fallback: kDefaultCli.value)`，`toJson` 仍写 `.value`，**preset 文件格式不变**）。

### 39.2 边界策略

- `CliPresetsCubit.createPreset/updatePreset` 的 `required CliTool cli` **签名保留**，构造 `CliPreset` 处 `cli.agentId`。理由：调用方（preset 编辑对话框、onboarding 默认预设步骤）UI 状态是 `CliTool`（下拉项来自 `List<CliTool>`），翻签名会把 `CliTool.values → registry.all`（27 处，独立任务）一并拖进来。这保持了本批「模型翻转 + 边界转换」的范围。
- 仍收 `CliTool` 的邻居类型：`GenerateModelPoolEntry.cli`、`TeamMemberConfig.cli`、`TeamProfile.cli`、`TeamLaunchBundle.cli`、`MemberLaunchResolution.cli`、`SimpleLaunchFourTuple.cli`、`SimpleLaunchIdentity.cli`（U2c / U3）。读 `preset.cli` 处统一 `legacyCliOf(...)`。
- `SimpleLaunchIdentity.resolve` 与 `ConfigProfileContext.presetCli` 改写成 `preset == null ? fallback : legacyCliOf(preset.cli)`，避免 `preset?.cli ?? cli ?? kDefaultCli` 推断成 `Object`（§37.2 坑 1）。

### 39.3 本批抓到 12 处跨类型比较（全部是真 bug）

翻转后 `unrelated_type_equality_checks` / `collection_methods_unrelated_type` 一次性报出 12 处。它们**不报编译错误**，只表现为 info；若不修，以下行为会全部静默失效（比较恒为 false / 恒不命中）：

| 文件 | 比较 | 失效后果 |
|---|---|---|
| `widgets/cli_launch_config/launch_four_tuple_picker.dart` | `allowedClis.contains(preset.cli)` | compose cascade 里 preset 全部被过滤掉 |
| `pages/automations/automation_editor_dialog.dart` | 2 处 `preset.cli == targetCli` | 自动化绑定会话后 preset 不回填、preset-CLI 不匹配校验失效 |
| `pages/onboarding/steps/default_preset_step.dart` | `p.cli == _cli` | 同名 preset 复用失效，每次保存都新建 |
| `services/chat/launch/session/session_preset_follow_sync.dart` | `preset.cli != lockedCli` | preset 跟随的锁 CLI 守卫失效 |
| `services/chat/session/session_continue_overrides_apply.dart` | 2 处 `preset.cli == baseMember.cli` | continue 时 preset 覆盖不生效 |
| `services/chat/session/session_continue_overrides_controller.dart` | `preset.cli != lockedCli` | continue 后 preset 跟随判断恒不命中 |
| `services/chat/team_generation/generated_team_plan_validator.dart` | `entry.preset.cli != frozen.nativeCli` | native team 的 CLI 一致性校验失效 |
| `services/chat/team_generation/team_generation_compatibility.dart` | `entry.preset.cli != nativeCli` | `native_pool_cli_mismatch` 永不触发 |
| `services/cli/preset_resolver.dart` | `p.cli == catalogCli`（`presetsForCli`） | 按 CLI 过滤 preset 恒为空 |
| `utils/workspace/landing_draft_resolver.dart` | `preset.cli != identity.cli` | landing draft 不再按 preset 复用 |

统一修法：`legacyCliOf(preset.cli)`。**这是 §33.2 三通道扫描的第二次实弹命中**（第一次是 10.8 的 `PromptDeliveryCoordinator`），说明「翻转身份类型后 grep `unrelated_type_equality_checks`」必须成为每批的固定步骤。

### 39.4 验证（实测）

- `flutter analyze` **77 / 0**（= HEAD 基线，逐条 diff 0 新增）。
- 定向：`preset_resolver` / `cli_presets_repository` / `team_generation_settings` / `team_launch_config` / `config_profile` / `services/chat/session` / `team_generation` / `pages/team_config` / `pages/onboarding` **+663** 全绿（含 2 处动态断言 `expect(preset.cli, CliTool.x)` 修复）。
- 全量 suite：`/tmp/spec10-16-full-suite.log` 首跑 **EXIT=1**，5 个失败全是 `cli_preset_test` / `cli_presets_cubit_test` 的动态 matcher（定向套件未覆盖这两个文件）→ 修复后 `/tmp/spec10-16-full-suite-rerun.log` **EXIT=1 仅剩 1 个**：`services/connect/embedded_ssh_server_test.dart: bind conflict on the persisted port re-picks and binds`，错误是 `SocketException: Address already in use (errno = 98)`。该测试**单独跑 +16 全绿**，且与本改无代码交集（不引用 preset / AgentId），判定为并行 suite 下的已知 socket 抢端口 flake。计数 `+12766 ~2 -1` = 总数 12767，与 HEAD 基线一致。
- `CliTool`：**1725 → 1721 处**、383 → 382 文件（净减少小，因新增 12 处 `legacyCliOf` 边界）。
- 生成物 sha `f6c12147…` 未变。

### 39.5 结转

U2b（`AppProviderConfig.cli`）、U2c（`TeamMemberConfig.cli` + `TeamProfile.cli` + `*ForCli` 系列）、U3（`SimpleLaunchIdentity` / `SimpleLaunchFourTuple` / `GenerateModelPoolEntry` / `SessionPreferences`）。
`CliPreset` 完成后，U2c 的 `TeamProfile.cli` 是下一块硬骨头：它同时压着 `team.effortForCli/providerForCli/modelForCli` 与整个 team-config UI。

## 40. Spec 10.17 验收记录（U2b：`AppProviderConfig.cli` → `AgentId`）

日期 2026-11-14。BASE = `58572f2c5`（10.16 / U2a-2）。**状态：`DONE`**（全量 suite 仅 1 个 harness 段错误 flake，非本改回归）。

### 40.1 交付

| commit | 内容 |
|---|---|
| `775e32603` | `refactor(providers): carry AppProviderConfig identity as AgentId` —— **111 文件 +543/−428** |

`AppProviderConfig.cli` → `AgentId`（`fromJson` 用 `decodeAgentId(json['cli'], fallback: cliFallback?.value ?? kDefaultCli.value)`，`toJson` 仍写 `.value`，**provider 文件格式不变**）。

**规模认知修正**：翻转前实测 679 个编译错误，其中 **176 个落在 `provider_presets*.dart` 的 pure-data 常量表**（claude 4 个 part、codex、flashskyai、opencode、qoder、cursor、antigravity、codebuddy、grok 共 12 个文件，109 处 `cli: CliTool.x`）。这些是纯机械替换，实际手写逻辑只有 ~99 处、26 文件。§10.10 里「U2b 大」的估计因此偏保守。

### 40.2 边界策略

- **`AppProviderState` 与 `AppProviderRepository` 保持 `CliTool`**：`providersByCli: Map<CliTool, List<AppProviderConfig>>`、`selectedCli`、`providersFor(CliTool)`、`loadProviders/saveProviders(CliTool)` 全部不动。理由：`providersFor`/`setSelectedCli` 有 55 个调用点，翻状态类型要连带改 55 处（多数传局部 `CliTool`）；而把 `provider.cli` 在读取处 `legacyCliOf(...)` 只需 ~40 处且都是单行。**边界成本低于类型扩散成本**，与 U2a-2 的 `CliPresetsCubit` 判断一致。
- `AppProviderFormPage(cli:)`、`CliEffortPickerField(cli:)`、`llmProvider*Route(cli:)`、`providerModelCount`、`appProviderToolLabel` 等仍收 `CliTool` 的 API 原样保留。
- `export 'team_config.dart' show CliTool;` 保留（仍有大量消费方通过它拿 `CliTool`）。

### 40.3 本批抓到 13 处跨类型比较（全部是真 bug）

`unrelated_type_equality_checks` 报出 13 处 `provider.cli != CliTool.x`——翻转后**恒为 true**，会把「这个 provider 属于哪个 CLI」的判定全部打反：

| 文件 | 语义后果 |
|---|---|
| `cubits/app_provider_cubit.dart` | 凭据链接环路守卫 `backLink.cli == cli` 恒 false → 环路检测失效，可能写出指向自己的 provider 链接 |
| `claude/capabilities/provider.dart` | claude 的 model picker 模式恒 `hidden` |
| `claude/claude_bootstrap_entry.dart` / `codex/codex_bootstrap_entry.dart` | ACP 启动时恒取不到官方 OAuth / API key |
| `claude/provider/claude_official_provider.dart` / `codex/provider/codex_official_provider.dart` | 「是否官方 provider」恒 false → 登录/导入/探针能力全丢 |
| `claude/provider_persistence.dart` / `cursor/provider_persistence.dart` | 凭据探针不再适用于本 CLI 的 provider |
| `cursor/capabilities/provider.dart` | cursor 的凭据能力 `appliesTo` 恒 false |
| `flashskyai/provider/flashskyai_provider_mirror.dart`（2 处） | 镜像会把 flashskyai 自己的行再镜像一遍；codex 行被误判成 anthropic |
| `opencode/provider/opencode_credential_kind.dart` | OpenCode 凭据类型恒 `none` |
| `widgets/app_provider/provider_credential_action_bar.dart` | Cursor 导入路径不再补 `auth.json` |

统一修法：`provider.cli != AgentId('x')`（用身份值比较，不引入 `legacyCliOf` 往返）。**这是 §33.2 三通道扫描的第三次实弹命中**（10.8 投递确认、10.16 preset 跟随、本批 13 处）——身份类型迁移必须把 `unrelated_type_equality_checks` 当作必查项。

### 40.4 一处需要说明的降级

`provider_credential_action_bar.dart` 的 `_revokeConfirmMessage` 原本是 11 臂 `switch (CliTool)`（**纯 l10n 文案，D8 要求留 app**）。改为 `switch (provider.cli.value)` 的字符串匹配 + `_` 兜底，兜底用 `l10n.claude.officialCredentialsRevokeConfirm(name:)`（与通用文案同义），**不把未知身份误标成某个具体 CLI**。这是 §30.3 裁定的延续：l10n 不搬包，但键控方式随身份迁移改为字符串。

### 40.5 验证（实测）

- `flutter analyze` **77 / 0**（= HEAD 基线，逐条 diff 0 新增）。
- 定向：`test/services/cli` + `services/provider` + `services/provider_usage` + `models/provider_presets` + `cubits` + `widgets/app_provider` + `pages/llm_config` + `pages/managed_providers` + `repositories/app_provider_repository_test` **+1728** 全绿（含 5 处动态断言修复）。
- 全量 suite `/tmp/spec10-17-full-suite.log`：**EXIT=1，唯一失败是 `test/pages/system/log_viewer_test.dart` 在 *加载* 阶段 `Shell subprocess crashed with segmentation fault`** —— 不是断言失败，是 harness 段错误。该文件**单独跑 +6 全绿**，且与 provider 代码零交集。计数 `+12761 ~2 -1`：12761 + 6（被段错误跳过的 log_viewer 用例） = **12767 = HEAD 基线总数**，即除该 flake 外全绿。
- `CliTool`：**1721 → 1578 处**、382 → 360 文件（本批净减 143 处，是目前单批最大降幅，因 `AppProviderConfig.cli` 被大量读取）。
- 生成物 sha `f6c12147…` 未变。

### 40.6 结转

U2c（`TeamMemberConfig.cli` + `TeamProfile.cli` + `effortForCli/providerForCli/modelForCli` 系列）是 identity 迁移的最后一块硬骨头；之后进入 U3（`SimpleLaunchIdentity` / `SimpleLaunchFourTuple` / `GenerateModelPoolEntry` / `SessionPreferences` / `TeamLaunchBundle`）与 `CliTool.values` 27 处的 `registry.all` 替换，最后才可删 `CliTool` 枚举与 legacy `CliToolRegistry` 双轨。

## 41. Spec 10.18 验收记录（U2c：`TeamProfile.cli` / `TeamMemberConfig.cli` → `AgentId`）

日期 2026-11-14。BASE = `fbce48b20`（10.17 / U2b）。**状态：`DONE`（全量绿）**。

### 41.1 交付

| commit | 内容 |
|---|---|
| `e0ecec72f` | `refactor(teams): carry TeamProfile and TeamMemberConfig identity as AgentId` —— **155 文件 +685/−566** |

翻转：
- `TeamProfile.cli`（含构造默认值、`fromJson`、`copyWith`、`withLaunchDefaultsForCli`、`withEffortForCli`、`effortForCli` / `providerForCli` / `modelForCli` / `hasCustomLaunchDefaultsFor` / `hasLaunchDefaultsFor` 全部改收 `AgentId`）
- `TeamMemberConfig.cli` / `copyWith(cli:)` / `TeamRosterSlotOverrides.cli`（含 `fromJson` 改 `tryDecodeAgentId`）
- `TeamLaunchBundle.cli` / `MemberLaunchResolution.cli` / `asPresetLaunch(syncCli:)` / `asCustomLaunch(cli:)`
- 新增 **`const AgentId kDefaultAgentId = AgentId('claude')`**（`models/agent_identity.dart`）：`TeamProfile` 构造默认值必须是 const，而 `kDefaultCli.agentId` 是 extension getter 不能用于 const 默认值。契约测试 `app_agent_registry_test.dart` 增加一条 `expect(kDefaultAgentId.value, kDefaultCli.value)` 把两个常量拴在一起。
- 持久化格式不变：`TeamProfile.fromJson` 用 `decodeAgentId(..., fallback: kDefaultCli.value)`、`toJson` 仍写 `cli.value`；`TeamMemberConfig.fromJson` 用 `tryDecodeAgentId`。

### 41.2 边界策略（与 U2a-2 / U2b 一致）

保持 `CliTool` 的一层**legacy 协议边界**，在读取 `team.cli` / `member.cli` 处用 `legacyCliOf(...)` 转换，避免把 `SessionMemberCliResolver` / `providersFor` / `CliToolRegistry.capability` / `prepareTeamLaunch(cli:)` / `ensureTeamProfile(cli:)` 等 55+ 调用点一并翻掉：
- `SessionMemberCliResolver.resolve` 仍返回 `CliTool`；`memberLaunchCli` / `sessionMemberLaunchCli` / `stagedMemberLaunchCli` 保持 `CliTool`（内部对 AgentId 结果 `legacyCliOf`）。
- `config_profile_service.dart` 的 `memberCli` / `cli` 局部变量明确统一成 `CliTool`（`legacyCliOf(member.cli ?? kDefaultCli.agentId)`），避免 `Object` 推断后污染整个 1400 行文件。
- `AppProviderState.providersByCli` / `selectedProviderIdByCli` 仍是 `Map<CliTool, …>`。

### 41.3 本批抓到 6 处跨类型比较（真 bug）

`unrelated_type_equality_checks` 报出：
- `session_continue_overrides_apply.dart` 2 处 `preset.cli == baseMember.cli`：U2a-2 加的 `legacyCliOf(...)` 现在两边都是 `AgentId`，必须去掉，否则 continue 时 preset 覆盖恒不生效。这是「上一批的桥在这一批变成 bug」的典型形态。
- `cursor/capabilities/session_lifecycle.dart`：`(member.cli ?? team.cli) == CliTool.cursor` 恒 false → cursor 成员工作区 trust 配置失效。改 `== const AgentId('cursor')`。
- 集成测试 harness 3 处一致 `assert` / `expect` 同型比较修复。

**教训补充**：跨类型比较扫描不仅要 grep 新引入的，还要**回看上一批留下的 `legacyCliOf(...)` 桥**——当两侧类型先后翻转后，桥会从「必要」变成「错误」。

### 41.4 验证（实测）

- `flutter analyze` **77 / 0**（= HEAD 基线，逐条 diff 仅 2 条 `annotate_overrides` 行号位移）。
- 定向：models / services/team / preset_resolver / chat-session / chat-launch / pages/team_config / pages/home_workspace / services/provider / launch_profile + member_presence cubits **+2197**（修 10 处动态断言后复跑绿）；`app_agent_registry_test` **+4**。
- 全量 suite：首跑 `/tmp/spec10-18-full-suite.log` **EXIT=1**（10 个动态 matcher + 1 个 `acp_chat_runtime_cubit_test.dart` 加载段错误 flake）→ 修复后 `/tmp/spec10-18-full-suite-rerun.log` **EXIT=0**、`15:00 +12767 ~2: All tests passed!`、`[E]`0 / `Some tests failed`0 / `Address already in use`0。
- `CliTool`：**1578 → 1557 处**、360 → 358 文件。
- 生成物 sha `f6c12147…` 未变。

### 41.5 结转

U1/U2a-1/U2a-2/U2b/U2c 全部完成，**会话 / preset / provider / team 四大身份簇现在都在 `AgentId` 域**。剩余：
- U3：`SimpleLaunchIdentity` / `SimpleLaunchFourTuple` / `GenerateModelPoolEntry` / `TeamGenerationSettings` / `SessionPreferences` / `LaunchPlan.cli` / `ConfigProfileLaunchContext.cli` 等扁平 launch DTO（仍收 `CliTool`）。
- `CliTool.values` 27 处 → `registry.all`。
- `decode` 去兜底 / `qoderCn` 别名 / journal legacy-name 兼容。
- l10n 88 个 credential case、11 个 `appProviderToolLabel` case（D8 留 app）。
- 最后删 `CliTool` 枚举与 legacy `CliToolRegistry` 双轨、收敛 app↔package 双份 `ClaudeTerminalBehavior` / `ClaudeNativeCommands` 副本。

## 42. Spec 10.19 验收记录（U3a：landing / discoverable / simple-launch 身份 → `AgentId`）

日期 2026-11-14。BASE = `36e0d1bab`（10.18 / U2c + merge main）。**状态：`DONE`（全绿）**。

### 42.1 交付

| commit | 内容 |
|---|---|
| `636ec473d` | `refactor(launch): carry discoverable/landing/simple-launch identity as AgentId` —— **31 文件 +135/−107**（合并 format 后） |

翻转 3 个模型（一次 trial 实测 **123 编译错误 / lib 52 / 20 文件**，规模与 U2a-2 相当，可一次完成）：
- `DiscoverableTeam._cli`（getter `cli` → `AgentId`，`fromJson` 用 `tryDecodeAgentId`，缺省 `kDefaultAgentId`）
- `LandingLaunchContext.cli`（`copyWith` 的 sentinel cast `as AgentId?`）
- `SimpleLaunchIdentity.cli`（含 `copyWith`、`toJsonFields` 写 `.value`）

### 42.2 边界策略（沿用 §41.2）

- **保持 `CliTool` 的一层**：`SimpleLaunchIdentity.resolve(cli:)`、`resolveLandingSimpleLaunchIdentity(cli:)`、`landingDraftSelectingCustom(cli:)`、`_resolveSimpleLaunchIdentity(cli:)`、`SessionCreateRequest.cli`、`buildWorkspaceConversationCreateRequest(cli:)`、`_selectedCli`（UI 下拉 `List<CliTool>`）、`TeamHubCloneOptions.cli`、`_acpDefaultFor`、`localBinaryRequirementsForSimpleLaunch(cli:)` / `remoteCliRequirementsForSimpleLaunch(cli:)`、`ResolvedLaunchMembers.cli`。
- **`officialProviderId` / `resolveOfficialProvider` 保持 `String? Function(CliTool)`**：生产调用方全是 `CliToolRegistry.builtIn().defaultOfficialProviderId`；模型内部只在一处 `officialProviderId(legacyCliOf(resolvedCli))` 转换，避免改动 6 个调用点。
- `AppSession.simpleIdentity` getter 简化为 `cli ?? kDefaultCli.agentId`（不再绕 `legacyCliOf`）。
- `session_shell_connector` 的 `launchCli` join 统一为 `CliTool`（`legacyCliOf(simpleIdentity.cli)`），避免 `Object` 污染该文件 9 处下游。
- 持久化格式不变。

### 42.3 新发现的静默消费者：`Object?` sentinel 参数的运行时 cast

`landingDraftSelectingCustom` 里 `draft.copyWith(cli: cli)` 传 `CliTool` 给 `LandingLaunchContext.copyWith` 的 `Object? cli = _unset` 参数。字段翻成 `AgentId?` 后，内部的 `cli as AgentId?` 在**运行时**抛 `type 'CliTool' is not a subtype of type 'AgentId?'`——`flutter analyze` 完全无法发现（`Object?` 参数无静态约束），只有定向测试跑到该路径才暴露。修为 `cli.agentId`；`landing_launch_context_test.dart` 的 `copyWith(cli: CliTool.cursor)` 同步改传 `const AgentId('cursor')`。

**§33.2 / §39.3 的扫描清单扩展为四类**：
1. 编译错误（analyze 可发现）；
2. 动态 matcher `expect(x.cli, CliTool.y)`（仅全量 suite 可发现）；
3. 跨类型 `==` / `!=`（`unrelated_type_equality_checks` info）；
4. **`Object?` sentinel 参数的运行时 cast**（必须 `grep copyWith(cli:` 全量核对 + 定向测试覆盖对应路径）。

本批**没有新增 `unrelated_type_equality_checks`**（边界方向选对，未制造混合 join），但第 4 类首次出现，是「测试消费者枚举」这条老教训的新变体。

### 42.4 回归与验证

- 全量 suite 首跑 `/tmp/spec10-19-full-suite.log` **EXIT=1**：3 个失败全在 `discoverable_team_test.dart` 的动态断言（定向套件未覆盖该文件）→ 修复后 `/tmp/spec10-19-full-suite-rerun.log` **EXIT=0**、`17:45 +12772 ~2: All tests passed!`、`[E]`0 / failed 0 / AddrInUse 0。
- 定向：`+1117` 全绿（首轮 10 失败 = 8 动态断言 + 2 运行时 cast → 修复后绿）。
- `flutter analyze` **77 / 0**（= HEAD 基线，逐条 diff 0 新增；4 个 unused import 已清理）。`dart format` 30 文件（仅 4 个变化）。
- `CliTool`：**1557 → 1548 处**、358 → 356 文件。生成物 sha `f6c12147…` 未变。

### 42.5 结转

U3 剩余：`SimpleLaunchFourTuple` / `GenerateModelPoolEntry` / `TeamGenerationSettings.nativeCli` / `SessionPreferences.cli` / `LaunchPlan.cli` / `ConfigProfileLaunchContext.cli` 等扁平 launch DTO；`CliTool.values` 25 处 → `registry.all`；decode 去兜底 / `qoderCn` 别名 / journal legacy-name 兼容；l10n 99 个 case（D8 留 app）；最后删 `CliTool` 枚举与 legacy `CliToolRegistry` 双轨、收敛 app↔package 双份副本。

## 43. Spec 10.20 验收记录（U3b：`TeamGenerationSettings` 身份簇 → `AgentId`）

日期 2026-11-14。BASE = `8387220c2`（10.19 / U3a + merge main）。**状态：`DONE`（全绿，一次通过）**。

### 43.1 交付

| commit | 内容 |
|---|---|
| `0cd141225` | `refactor(generation): carry TeamGenerationSettings identity as AgentId` —— **14 文件 +61/−53**（本系列最小批次） |

翻转 `models/team_generation_settings.dart` 里全部 `cli` / `nativeCli`（一次 trial 实测 **31 编译错误 / lib 12 / 8 文件**）：
- `GenerateModelPoolEntry.cli`、`TeamGenerationSettings.nativeCli`、`TeamGenerationSettingsSnapshot.nativeCli`、`TeamGenerationGeneratorSnapshot.nativeCli` → `AgentId`
- const 默认值统一 `kDefaultAgentId`（10.18 引入），`fromJson` / `decodeCli()` 用 `tryDecodeAgentId` / `decodeAgentId(..., fallback: kDefaultCli.value)`
- `hydrateTeamGenerationSettings` 的 `cli: preset.cli`、`syntheticPoolPreset` 的 `cli: entry.cli`、`generated_team_commit_service.teamCli` 统一 AgentId（后者原本是 `Object` join，翻转后顺势清理）
- 持久化格式不变（`toJson` 仍写 `.value`）

### 43.2 边界策略（沿用 §41.2 / §42.2）

保持 `CliTool`：`TeamGenerationCompatibility.evaluateTeamPool(nativeCli:)`（legacy capability 查询）、`registry.tryGet/capability`、`workspace_landing_generate_settings_dialog` 的 UI 状态 `_nativeCli` / `_PoolRow.cli`（下拉项 `List<CliTool>` / `_nativeCliItems`）。读取点 `legacyCliOf(...)`，构造点 `.agentId`。

### 43.3 「上一批的桥变 bug」第二次命中

- `generated_team_plan_validator.dart:254`：`legacyCliOf(entry.preset.cli) != frozen.nativeCli`——`frozen.nativeCli` 翻成 `AgentId` 后，10.16 加的桥变成跨类型比较（`unrelated_type_equality_checks` 抓到），会让 native pool 的 CLI 一致性校验恒不匹配。修为 `entry.preset.cli != frozen.nativeCli`。
- 3 处 test 里的 `cli: legacyCliOf(preset.cli)`（同为 10.16 桥）→ `cli: preset.cli`。

§41.3 的「翻完一批必须回看上一批的桥」在本批再次验证有效，已固化为标准步骤。

### 43.4 验证（实测）

- `flutter analyze` **77 / 0**（= HEAD 基线，逐条 diff 0 新增；1 个跨类型比较修复 + duplicate/unused import 清理）。`dart format` 14 文件（2 个变化）。
- 定向：`team_generation_settings_test` + `services/chat/team_generation` + `workspace_landing_generate_settings_dialog_test` **+106**（首轮 1 个动态断言失败 → 修复后绿）。
- 全量 suite `/tmp/spec10-20-full-suite.log` **EXIT=0**、`15:13 +12772 ~2: All tests passed!`、`[E]`0 / `Some tests failed`0（**无回归轮**）。
- `CliTool`：**1548 → 1535 处**、356 → 355 文件。生成物 sha `f6c12147…` 未变。

### 43.5 结转

U3 剩余：`SimpleLaunchFourTuple` / `SessionPreferences.cli` / `LaunchPlan.cli` / `ConfigProfileLaunchContext.cli` 等扁平 launch DTO（多数是纯值对象、与 legacy registry 强耦合）；`CliTool.values` 25 处 → `registry.all`；decode 去兜底 / `qoderCn` 别名 / journal legacy-name 兼容；l10n 99 个 case（D8 留 app）；最后删 `CliTool` 枚举与 legacy `CliToolRegistry` 双轨、收敛 app↔package 双份副本。

## 44. Spec 10.21 验收记录（credential 文案函数群 → identity 键控）

日期 2026-11-15。BASE = `442ca273e`（10.20 / U3b）。**状态：`DONE`（全绿）**。

### 44.1 方向决策（连续多轮勘察后的收敛）

§41–§43 之后，「逐模型/扁平 DTO 翻转」边际收益已递减（每批 -10 处 `CliTool`）。回到用户最初的核心诉求「不该有 `CliTool.xxx` 这种写法」：剩余 347 处 `CliTool.` 字面量的最大单一聚集是 credential 文案函数群。评估并**否决**的候选：
- `CliTool.values` 25 处 → `registry.all`：`AppAgentRegistry` 在 `wireCliBootstrap` 末尾才 configure，改运行时查询会重演 10.3 的 pre-bootstrap 静默降级；`built_in_cli_tools.dart` 的 8 处契约断言用 `CliTool.values` 作**独立数据源**，换成 registry 会变成自证循环。
- U3 扁平 launch DTO（`SessionCreateRequest.cli` / `LaunchPlan.cli` 等）：内部全是 legacy `CliToolRegistry.capability<T>(CliTool)`，翻成 AgentId 反而要到处加 `legacyCliOf`（负收益）。
- `appProviderToolLabel`（l10n_extensions 11-case）：调用方全部持 `CliTool`（`TpSelect<CliTool>` 下拉 / `runtime.tool` / `seatCli`），改签名牵动 UI 下拉泛型 → **结转**。

### 44.2 交付

| commit | 内容 |
|---|---|
| `4f5fafd77` | `refactor(credentials): key credential messages by agent identity` —— **4 文件 +118/−104** |

- `provider_credential_messages.dart`：`providerCredentialSuccessMessage` / `providerCredentialFailureMessage` / `_genericFailureMessage` 收 `AgentId`；2 个 switch 的 11 case 从 `CliTool.x` → `'x'`（qoderCn → `'qoder-cn'`）。
- `provider_credential_action_bar.dart`：`_sectionTitle` / `_actionLabel`（4 个内嵌 switch）/ `ProviderCredentialStatusBadge.cli` 改 `AgentId`；5 个 switch 补 `_ => cli.value` 兜底；8 处调用点删 `legacyCliOf` 桥（保留 2 处 capability 查询仍需 CliTool）。
- `app_provider_detail_panel.dart`：`ProviderCredentialStatusBadge(cli:)` 改传 `AgentId`。
- **文案零变化、全部留 app**（D8 满足）。复用 10.5（identity-keyed）与 10.17（`_revokeConfirmMessage` 的 `switch (provider.cli.value)` + `_` 兜底）范式。

### 44.3 completeness gate（字符串 switch 丢编译期穷尽性的补偿）

新增 `test/widgets/app_provider/provider_credential_identity_gate_test.dart`（+3 case）：
- 2 个公开函数遍历 `CliTool.values` 的 11 个身份，断言返回值 `isNot(cli.value)`（即命中具体 case、未落 `_ => cli.value` 兜底）。
- **divergent sentinel**：`AgentId('sentinel-cli')` 断言返回其 value，证明兜底可观测——gate 能感知「新增 CLI 忘加文案」。
- **反向验证**：删掉 grok case → gate RED（1 失败）→ 恢复 GREEN。与 10.2 sentinel gate / 10.5 completeness gate 一脉相承。

### 44.4 验证（实测）

- `flutter analyze` **77 / 0**（= HEAD 基线，逐条 diff 0 新增 0 消除；本批**未引入**任何 `unrelated_type_equality_checks`）。
- gate +3、反向验证 RED→GREEN；定向 `test/widgets/app_provider` + `test/services/automation` **+134** 全绿。
- 全量 suite 首跑 `/tmp/spec10-21-full-suite.log` **EXIT=1**：唯一失败 `config_cubit_test.dart` 在 **加载阶段** `Shell subprocess cleanly reported an error`（并行 harness 段错误 flake，单独跑 `+1` 全绿，与本改零交集）→ 复核 `/tmp/spec10-21-full-suite-rerun.log` **EXIT=0**、`14:42 +12775 ~2: All tests passed!`、`[E]`0（+3 = 新 gate）。
- `CliTool`：**1535 → 1452 处**（-83，单批最大降幅之一）、355 → 354 文件。生成物 sha `f6c12147…` 未变。

### 44.5 结转

`appProviderToolLabel` 11-case + UI 下拉 `TpSelect<CliTool>` / `CliTool.values`（需连同下拉泛型一起做）；`provider_credential_action_bar.dart` 保留的 2 处 capability 查询桥（等 legacy `CliToolRegistry` 删除时收尾）；U3 扁平 launch DTO；`CliTool.values` 契约断言侧；decode 去兜底 / `qoderCn` 别名 / journal legacy-name 兼容；最后删 `CliTool` 枚举与 legacy 双轨、收敛 app↔package 双份副本。

## 45. Spec 10.22 验收记录（`appProviderToolLabel` → identity 键控；l10n switch 家族收尾）

日期 2026-11-15。BASE = `967dc8437`（10.21）+ merge main `aefa56ce6`。**状态：`DONE`（全绿）**。

### 45.1 交付

| commit | 内容 |
|---|---|
| `4fff30672` | `refactor(l10n): key the provider tool label by agent identity` —— **7 文件 +52/−39** |

`appProviderToolLabel` 是用户第一轮点名的 `l10n_extensions.dart:38-52` 11-case switch，也是该文件最后一个 `CliTool` 硬编码：
- 签名 `CliTool cli` → `AgentId cli`；`switch (cli)` → `switch (cli.value)`，11 case 转字符串（qoderCn → `'qoder-cn'`），加 `_ => cli.value` 兜底（未知身份显示原始 id，不误标其它 CLI）
- 移除 `import '../models/team_config.dart';`（`CliTool` 是该文件唯一用途）
- 调用方 5 文件（`app_shell` ×3、`app_provider_form_sheet` ×2、`app_provider_list_panel`、`acp_permission_card`、`agent_permission_attention_banner`）改传 `AgentId`：多数加 `.agentId`，`list_panel` 顺带删 1 处 `legacyCliOf` 桥
- 复用 10.21 的 `provider_credential_identity_gate_test.dart`，新增「every registered identity resolves a provider tool label」case；**反向验证**：删 l10n 的 grok case → RED → 恢复 GREEN

**`l10n_extensions.dart` 现在 0 个 `CliTool`**——用户第一轮点名的四个位置（`cli_bootstrap_wiring`、`session_preferences_cubit` 的 4 个 setter、`l10n_extensions`、`hook_event`）中，l10n 与 hook_event 已清零，`session_preferences` 的 setter 已在 10.2 删除。

### 45.2 验证（实测）

- `flutter analyze` **77 / 0**（= HEAD 基线，逐条 diff 0 新增 0 消除；1 个 unused import 清理后归零）。
- gate +4 全绿，反向验证 RED→GREEN；定向 `test/widgets/app_provider` + `test/widgets/cli` + `test/pages/chat` + `test/app` **+446** 全绿。
- 全量 suite 首跑 `/tmp/spec10-22-full-suite.log` **EXIT=1**：132 个文件在**加载阶段**批量失败，全部是 `SocketException: Connection refused` / `Connection closed before full header`（flutter_tester harness 的 localhost 连接瞬时故障，非断言失败；抽查两个文件单独跑全绿；端口 TIME-WAIT 仅 340，远未耗尽）→ 复核 `/tmp/spec10-22-full-suite-rerun.log` **EXIT=0**、`15:30 +12776 ~2: All tests passed!`、`[E]`0（+4 = 新 gate case）。
- `CliTool`：**1452 → 1440 处**（-12）、354 → 353 文件。生成物 sha `f6c12147…` 未变。

### 45.3 环境 flake 记录（供后续排查）

本系列共遇到 4 次非代码 flake，均**单独跑通过**，重跑即绿：
1. 10.16 `embedded_ssh_server_test`: `Address already in use (errno=98)`（端口抢占）
2. 10.18 `acp_chat_runtime_cubit_test`: `Shell subprocess crashed with segmentation fault`（加载阶段）
3. 10.21 `config_cubit_test`: `Shell subprocess cleanly reported an error`（加载阶段）
4. 10.22 132 文件的 `SocketException: Connection refused`（harness 连接批量失败）

判定准则：失败出现在**加载阶段**（而非断言）且错误为 socket/segfault/connection 类，即为 harness flake；用「单独跑该文件」验证，不因此改动代码。

### 45.4 结转

`TpSelect<CliTool>` / `CliTool.values` 下拉泛型（需连同 registry 驱动 items 一起做，注意 bootstrap 时序）；`provider_credential_action_bar` 保留的 2 处 capability 查询桥；U3 扁平 launch DTO；`CliTool.values` 契约断言侧；decode 去兜底 / `qoderCn` 别名 / journal legacy-name 兼容；最后删 `CliTool` 枚举与 legacy 双轨、收敛 app↔package 双份副本。

## 46. Spec 10.23 验收记录（app-provider 子系统身份化 + `builtInAgentIds`）

日期 2026-11-15。BASE = `34a82af56`（10.22 + merge main）。**状态：`DONE`（全绿）**。

### 46.1 破解 `CliTool.values` 的 bootstrap 阻塞

§44.1 曾否决「`CliTool.values` → `registry.all`」，理由是 `AppAgentRegistry.configure()` 在 `wireCliBootstrap` 末尾才执行，而 `runtimeLayoutDefaultTools`（顶层 `final`）、vault / janitor 早路径都要在 configure 之前枚举；且 `built_in_cli_tools.dart` 的契约断言需要 `CliTool.values` 作独立数据源。

本批换成生成期常量，绕开时序与自证两个问题：

```dart
// register_all.g.dart（builder 生成，与 registry.register 同源同序）
const List<common.AgentId> builtInAgentIds = <common.AgentId>[…11 条…];
```

- `teampilot-agents-builder` 追加输出该常量（`found` 已按 id 排序）；`dart run build_runner build` 重新生成。
- `register_all_content_test.dart` 新增静态断言：反解生成文本里的 id 列表 == `_builtInIds`，且条数 == `registry.register` 行数。生成物 sha 由 `f6c12147…` 变为 `4ca0d4f2…`（**本批唯一一次有意变更**）。
- 宿主统一走 `AppAgentRegistry.instance.builtInIds => builtInAgentIds`，不让 UI/服务直接依赖 bundle。

### 46.2 交付

| commit | 内容 |
|---|---|
| `13f682ca2` | `refactor(providers): carry app-provider subsystem identity as AgentId` —— **115 文件 +678/−490** |

翻转：
- `ProviderPersistenceStrategy.cli` + 5 个策略实现 + `ProviderPersistenceContext.save` 回调 + `removeStaleProviderDirs`
- `AppProviderRepository`（`loadProviders` / `saveProviders` / `findById` / `providersPath` / `_strategies` 键）
- `AppProviderState`（`selectedCli` / `providersByCli` / `selectedProviderIdByCli` / `providersFor` / `copyWith`）
- `AppProviderCubit`（`setSelectedCli` / `loadProvidersFor` / `removeProviderRow` / `_refreshCredentialStatus`；2 处 `CliTool.values` → `builtInIds`）
- `ManagedProviderLinkSource.cli`、`ManagedProviderCliBinding`、`ManagedProviderCliRowJanitor`（`_sharedRowIds` / `_clis`）
- `AppProviderFormPage.cli` / `onCliChanged`、`AppProviderListPanel.selectedCli` / `onCliChanged`、`MembersPanel.providersByCli`
- llm_config 页族（`llmCliRoute` 等 5 个路由函数、`LlmConfigWorkspace.initialCli`、4 个详情页、`_appProviderCliFromRoute` 改 `decodeAgentId`）
- 两个 CLI 下拉 `TpSelect<CliTool>`（`items: CliTool.values`）→ `TpSelect<AgentId>`（`items: AppAgentRegistry.instance.builtInIds`），10.22 引入的 `appProviderToolLabel(cli.agentId)` 退回 `appProviderToolLabel(cli)`
- `HeadlessProviderResolver` → `AgentId`；枚举点（`managed_provider_link_janitor`、`vault_cubit`、`legacy_import`、`managed_provider_wiring`、`managed_provider_editor_page`、`provider_import_step`）→ `builtInIds`

保留 `CliTool` 的边界：`brand_dropdown_rows`（`CliBrandIcon` / `registry.tryGet`）、`CliEffortPickerField` / `ProviderModelPickerField` / `ProviderModelsEditor` / `_DefaultModelField`、`TpCompactSelect<CliTool>`（两个 team 对话框，绑 legacy registry definitions）、`provider_import_service` / `local_credential_exporter` / `team_config_launch_validator`（仅仓储调用点 `.agentId`）。

### 46.3 新抓到的问题

1. **class-3 跨类型查找 7 处**（`collection_methods_unrelated_type`）：`selectedProviderIdByCli[CliTool.x]` 在键类型翻成 `AgentId` 后**恒返回 null**，会让 bootstrap 缓存的 claude/codex ACP provider 选择、AI 功能默认 provider、onboarding 默认 provider 全部静默退回 `firstOrNull`。位置：`cli_bootstrap_wiring` ×2、`ai_features_config_section`、`home_workspace_new_team_dialog`、`default_preset_step`、`ai_feature_setting_resolver`、`onboarding_wizard_test`。
2. **class-3 跨类型比较 1 处**：`cli_preset_provider_navigation` 的 `state.selectedCli != cli`（两侧已不同型，恒 true → 每次导航都重复 setSelectedCli）。
3. **新形态：`AgentId` 覆写 `==`/`hashCode`，不能做 `const` map/set 的键**（`const_map_key_not_primitive_equality` / `const_set_element_not_primitive_equality`）。5 处（`_officialClis`、`_officialTemplates`、`_sharedRowIds`、`_clis`、若干 test 里的 `const AppProviderState(providersByCli: …)`）改为 `static final` / 非 const。
4. 动态 matcher 5 处（`expect(x, CliTool.x)`）。

扫描清单自此为**五类**：编译错误 / 动态 matcher / 跨类型 `==`·`containsKey` / `Object?` sentinel 运行时 cast / **const 集合键的 `==` 覆写约束**。

### 46.4 验证（实测）

- `flutter analyze` **74 / 0**（基线 77 / 0；0 新增，并顺手清掉 3 个 baseline `unnecessary_const`；34 个 unused/duplicate import 全部清理）。
- 定向：repositories / cubits / widgets{app_provider,right_tools,cli_launch_config,compose} / pages{llm_config,managed_providers,onboarding,team_config,home_workspace,config,chat} / services{provider,provider_usage,vault,remote,ai,cli} **+5035 全绿**（首轮 6 失败 = 5 动态 matcher + 1 `TpSelect<CliTool>` finder）。
- 包测试：`teampilot-agents-bundle` **+12 全绿**（含新断言）。
- 全量 suite 首跑 `/tmp/spec10-23-full-suite.log` **EXIT=1**：唯一失败 `session_working_resolver_test.dart` 在**加载阶段** `Shell subprocess cleanly reported an error`（第 5 次同类 flake，单独跑 `+8` 全绿）→ 复核 `/tmp/spec10-23-full-suite-rerun.log` **EXIT=0**、`09:33 +12776 ~2: All tests passed!`、`[E]`0 / failed 0。
- `CliTool`：**1440 → 1289 处**（-151，本系列单批最大降幅）、353 → 324 文件。

### 46.5 结转

`CliTool` 1289 处剩余大头是 347 处 `CliTool.` 字面量（per-CLI 行为表 / switch）与 legacy `CliToolRegistry` 双轨；`CliTool.values` 剩 13 处（多数在 `built_in_cli_tools.dart` 契约断言，等删枚举时一并处理）；U3 扁平 launch DTO；decode 去兜底 / `qoderCn` 别名 / journal legacy-name 兼容；最后删 `CliTool` 枚举与 legacy 双轨、收敛 app↔package 双份副本。

## 47. Spec 10.24 验收记录（身份解码与桥接加固）

日期 2026-11-15。BASE = `7d094c4a1`（10.23）。**状态：`DONE`（全绿）**。

### 47.1 为什么不再继续翻 registry

先实测了「legacy `CliToolRegistry` + `CliToolDefinition.id` 整体翻成 `AgentId`」：**614 错误 / 233 文件**（lib 350 / test 264），其中大头落在 `lib/services/cli/**` —— 这批 app 侧 per-CLI 实现**注定被 `teampilot-agent-*` 包取代**，为它们做类型搬运是净负债。该试验已完整回滚。

因此本批转向 §46.5 结转里的**兼容性与静默降级**问题，这些是真实行为缺陷而非类型整理。

### 47.2 交付

| commit | 内容 |
|---|---|
| `8e64f424a` | `fix(identity): resolve legacy qoder-cn spellings and stop the legacy bridge from impersonating claude` —— **7 文件 +88/−26** |

1. **别名归一**：`kLegacyAgentIdAliases = {'qodercn': 'qoder-cn', 'qoder_cn': 'qoder-cn'}`（`models/team_config.dart`），`CliTool.tryParse` 与 `tryDecodeAgentId` 共用同一张表。
   - 修的是真 bug：`qoder-cn` 是唯一「规范形 ≠ 枚举名」的身份，历史数据若写过 `qoderCn` / `qoder_cn` / `qodercn`，旧逻辑会生成 `AgentId('qodercn')`——**通过 `isValid` 的另一个未知身份**，随后 provider / roster / capability 查询全部静默返回 null；`CliTool.tryParse` 侧则直接落 `claude`。
2. **`legacyCliOf` 不再冒名**：未知身份改为 debug `assert` 失败（release 保留兜底），不再无条件 `?? kDefaultCli`。全量 suite 成为这条不变量的门禁。
3. **枚举点收敛**：`runtime_layout.dart`（顶层 `final`，10.23 引入 `builtInIds` 的初衷场景）、`usage_filter_bar.dart`、`hook_editor_dialog.dart` 三处 `CliTool.values` → `AppAgentRegistry.instance.builtInIds`。余下 12 处留在 legacy 侧（6 条 `built_in_cli_tools.dart` 契约断言 + `tryParse` 自身 + 3 处 CliTool 型容器）。

### 47.3 顺带修掉的展示缺陷

hook 能力矩阵表头原渲染 `cli.name`（`qoderCn` / `flashskyai` 这类内部拼写），改走 `l10n.appProviderToolLabel(id)`（`Claude Code` / `Qoder (CN)`）。**用户可见**：usage 过滤条与 hook 矩阵列顺序变为 id 字典序（`builtInIds` 已排序）。

### 47.4 试过又撤掉的一处

给 `decodeAgentId` 加「无法解析却回落」的 `assert`。写完才发现触发条件不成立——`tryDecodeAgentId` 只在「空 / 非法字符」时返回 null，而这两种回落是**正当**的；真正想拦的「未知但合法」根本不会回落。保留只会误伤既有用例（`decodeAgentId('!!', fallback: 'grok')`），故撤回。教训：**加固点要能区分「缺失」与「错误」**，否则只会把合法输入判死。

### 47.5 验证（实测）

- `flutter analyze` **74 / 0**（= 10.23 基线，0 新增；2 个 unused import 已清）。
- `agent_identity_test.dart` 4 → 8 case：alias 写法覆盖、`builtInIds` 全量 round-trip（同时校验新的 `legacyCliOf` 1:1 假设）、未知身份 `assert`、alias → 内置身份契约。
- 定向：models / pages{usage,hooks} / services{storage,cli,agent_runtime} **+2325**（首轮 1 失败 = hook 矩阵表头断言写死 `claude`）。
- 全量 suite `/tmp/spec10-24-full-suite.log` **EXIT=0**、`09:40 +12779 ~2: All tests passed!`、`[E]`0 / failed 0（+3 新 case）——**`legacyCliOf` 的新 assert 在整份 suite 里零触发**，确认 11 个内置身份的 1:1 假设成立。

### 47.6 结转

`CliTool` 1289 处的主体仍是 legacy registry 与 per-CLI 表。后续三条路：
1. **端局翻转**（本批实测的 614 错误路径）：必须在同一提交内完成 registry + `CliToolDefinition.id` + 233 文件；
2. **删除 app 侧 per-CLI 实现**，改用 agent 包（真正的产品级迁移，需要独立设计——注意构建期边界规则要求 app 只依赖 `teampilot_agents_bundle`，不能直接 import 单个 agent 包，这也是 `ClaudeTerminalBehavior` / `ClaudeNativeCommands` 双份副本暂时必须共存的原因）；
3. 继续小步兼容性/健壮性修复。

## 48. Spec 10.25 验收记录（`AgentIdentityRef`：身份键控 API 双侧互认）

日期 2026-11-15。BASE = `02c44f76c`（10.24）。**状态：`DONE`（全绿）**。

### 48.1 问题：为什么「翻 registry」是 614 错误

10.24 实测：`CliToolRegistry.tryGet/capability` 一旦只收 `AgentId`，每个持 `CliTool` 的调用点都要加 `.agentId` —— **614 错误 / 233 文件**，且大半落在注定被 agent 包取代的 `lib/services/cli/**`。

但 registry 的真实契约是「按**身份字符串**查定义」，与键的运行时类型无关。之前几轮都把这条当作「必须二选一」，是判断失误。

### 48.2 方案

```dart
// teampilot_common/src/agent_id.dart
abstract interface class AgentIdentityRef { String get value; }
final class AgentId implements AgentIdentityRef { … }      // 已有 value
enum CliTool implements AgentIdentityRef { … }             // 已有 value 字段
```

`CliToolRegistry` / `CliBootstrap` 改为**按 `value` 键控**、参数收 `AgentIdentityRef`：

- `_definitions: Map<String, CliToolDefinition>`；`register` 存 `definition.id.value`
- `tryGet` / `capability<T>` / `capabilitiesOf<T>` / `providersOf<T>` / `supportsNativeTeam` / `memberAgentPresetStyle` / `supportsMemberAgentPreset` / `launchesAcpOnly` / `supportsTransport` / `lifecycleFor` / `launchSecurityFor` / `defaultOfficialProviderId` 全部改 `AgentIdentityRef`
- `CliBootstrap._entries: Map<String, CliBootstrapEntry>`，`entry<T>(AgentIdentityRef)`；装配表键改 `CliTool.x.value`

效果：**双侧零成本互认**，48 处 registry 调用点的 `legacyCliOf(...)` 直接消失；`CliToolDefinition.id` 可继续留在 legacy 侧——将来删枚举不再需要一次 233 文件的大翻，只需删 per-CLI 表。

### 48.3 交付

| commit | 内容 |
|---|---|
| `250f27177` | `refactor(identity): let identity-keyed APIs accept AgentId or CliTool` —— **45 文件** |

同时把「只做身份查询、不做类型边界」的函数签名一并放宽，删掉二级桥：

- `SimpleLaunchIdentity.resolve(officialProviderId:)` / `withOfficialDefaultProvider(resolveOfficialProvider:)` → `String? Function(AgentIdentityRef)`
- `SessionPreferences.acpDefaultFor` / `withAcpDefault`、`SessionPreferencesCubit.acpDefaultFor` / `setAcpDefaultFor` → `AgentIdentityRef`
- `AutomationDispatcher(acpDefaultFor:)` 及字段 → `bool Function(AgentIdentityRef)`
- `landingAcpPolicyCli(policiesForAcp:)` → `Set<LaunchSecurityPolicy> Function(AgentIdentityRef)`
- `launch_acp_policy.dart` 整文件（`MemberAcpSeed`、`acpForcedByCli`、`acpAvailabilityFor`、`resolveAcpOnTarget`、`canChooseAcpTransport`）→ `AgentIdentityRef?`
- `readAcpDefault(context, cli)` → `AgentIdentityRef?`

### 48.4 第 6 类问题：「静态合法但语义恒假」的比较

`CliTool` 现在是 `AgentIdentityRef` 的子类型，于是 **`ref == CliTool.codex` 静态合法、运行时永远 false**——`unrelated_type_equality_checks` 不再报警。实际命中 2 处（`automation_dispatcher_test` 的 `acpDefaultFor: (cli) => cli == CliTool.codex`、`remote_cli_requirements_test` 的 `acpSeed`），都表现为「测试红但分析器绿」。修法统一为 `cli.value == 'codex'`。

**扫描清单自此六类**，前五类有静态或运行时信号，第六类**只能 grep `== CliTool.` 后人工核对左侧类型**：

| # | 形态 | 可发现性 |
|---|---|---|
| 1 | 编译错误（类型不兼容） | `flutter analyze` error |
| 2 | 动态 matcher `expect(x, CliTool.y)` | 仅全量 suite |
| 3 | 跨类型 `==` / `containsKey` | `unrelated_type_equality_checks` info |
| 4 | `Object?` sentinel 参数的运行时 cast | 仅跑到该路径 |
| 5 | const 集合键的 `==` 覆写约束 | analyze error |
| 6 | **共享接口下的「静态合法但语义恒假」比较** | **无信号，需人工审计** |

### 48.5 验证（实测）

- `flutter analyze` **73 / 0**（基线 74；0 新增，顺手清掉 `session_preferences` 的 baseline `unnecessary_import`）。
- 定向：models / services{automation,remote,cli,chat/launch} / cubits **+4034**；`cli_tool_registry_test` 新增「identity lookups accept AgentId and CliTool interchangeably」。
- 全量 suite 前两次均 **EXIT=1**，唯一失败都是**加载阶段 `Shell subprocess crashed with segmentation fault`**（`ssh_profile_repository_test`、`theme/control_button_theme_test`；第二次换成 `cursor_title_attention_test`）——同一类 harness flake，逐文件单跑全绿。第三次 `/tmp/spec10-25-full-suite-rerun2.log` **EXIT=0**、`11:38 +12780 ~2: All tests passed!`、`[E]`0。
- `legacyCliOf`：**204 → 152 处**；`CliTool`：1287 → 1251 处。

### 48.6 结转

`legacyCliOf` 剩 152 处，多为**类型边界**（`CliBrandIcon(cli:)`、`CliEffortPickerField(cli:)`、`CliBootstrapEntry` 具体类型、`CliTool` 型 DTO 字段）——这些要么随 per-CLI 表一起删，要么随对应 DTO 翻转。`CliTool` 1251 处主体仍是 `lib/services/cli/**` 的 per-CLI 实现。
下一步可选：继续把剩余「只做身份查询」的签名放宽（逐个 grep `Function(CliTool` 分类），或开始端局：删 app 侧 per-CLI 实现、改由 agent 包提供。

## 49. Spec 10.26 验收记录（ai-history 子系统 → `AgentIdentityRef`）

日期 2026-11-15。BASE = `e8707d7e6`（10.25 + merge main）。**状态：`DONE`（全绿，一次通过）**。

### 49.1 方向

10.25 的 `legacyCliOf` 剩 152 处多为真类型边界，但仍有一类可收口：**只做身份查询、却把具体 `CliTool` 写进 DTO 字段/参数**的子系统。ai-history 是典型：`AiHistoryLoadResult.cli` 全程透传无分支，`AiHistoryLoader` 十几个 `required CliTool cli` 全喂给 `capability<AiHistoryCapability>(cli)`，`AiHistoryLocator.locate` 只查 capability，`AiHistorySeat._lastCli` 只用于日志与比较。

### 49.2 交付

| commit | 内容 |
|---|---|
| `ea1e4e2a9` | `refactor(history): carry ai-history seat/loader identity as AgentIdentityRef` —— **18 文件 +51/−49** |

- 4 个 lib 文件整体 `CliTool` → `AgentIdentityRef`：`ai_history_load_result.dart`、`ai_history_loader.dart`、`ai_history_locator.dart`、`ai_history_seat.dart`。
- **`cli.name` → `cli.value` 是本批关键**：`name` 是枚举特有 API，`AgentId` 没有；放宽类型的同时必须换成接口上的 `value`。涉及 `_tailReaders` / `_pageClis` 缓存键与冷加载、重复消息日志，均非持久化格式，`qoderCn` → `qoder-cn` 无副作用。
- `_invalidateToolResultIndexes` 的 `CliTool.values` → `AppAgentRegistry.instance.builtInIds`；`AiHistoryLocator` 抛错文案 `$cli` → `${cli.value}`。
- 14 个测试文件的 `_ScriptedLocator` / `_RecordingLocator` / `_EmptyLocator` override 签名同步放宽。
- `ai_history_loader_test.dart:187` 的 `expect(result.cli, CliTool.claude)` → `expect(result.cli.value, 'claude')`（第 2 类动态 matcher）。

**保留**：`SessionMemberCliResolver.resolve` 仍返回 `CliTool`（20+ 调用点的边界）；loader 里的 `legacyCliOf(t.cli)` 桥必须留（该回调 typedef 要求 `CliTool Function`），**不是**「上一批的桥变 bug」。

### 49.3 验证（实测）

- `flutter analyze` **76 / 0**（= 基线，0 新增；3 个 unused import 已清）。
- 定向：ai-history loader / seat ×6 / cubit / history_store / opencode 集成 ×2 **+144 全绿**（首轮 1 失败为路径笔误，非代码）。
- 全量 `/tmp/spec10-26-full-suite.log` **EXIT=0**、`11:07 +12822 ~2: All tests passed!`、`[E]`0（一次通过，无回归轮）。
- 类 6 审计：4 个 lib 文件 grep `== CliTool.` 无命中。
- `CliTool`：**1251 → 1230 处**（-21）；4 个 lib 文件里仅剩 `CliToolRegistry`（legacy 能力注册表）。

### 49.4 结转

`workspace_session_content_index.dart`（9 处）与 ai-history 同构（`_Seat.cli` / record 返回 `CliTool` / `List<CliTool>` + `CliTool.values`，且调用已放宽的 `AiHistoryLocator.locate`），适合下一批顺着收口。

### 49.5 后续方向判定（三次勘察均否决，附实测）

10.26 之后连续勘察三个候选，**全部回滚**，结论是「机械类型搬运已到尽头」：

| 候选 | 实测 | 否决理由 |
|---|---|---|
| `workspace_session_content_index.dart` → `AgentIdentityRef`（§49.4 结转） | 链延伸到 `SessionHistoryContextBuilder.build(cli:)` → `sessionConfigDirForTool(CliTool)` → `CliSessionCapability.sessionConfigDir(layout, tool, …)` | 放宽接口要改所有 capability 实现；不退让就得在内部加 `legacyCliOf`，净收益为零或负。 |
| `SessionPreferencesCubit` 的 4 个 `Map<CliTool, …>` → `Map<String, …>` + 参数放宽 | trial **36 错误 / 6 文件**，链延伸到 `cli_local_discovery_bootstrap.locateCli` → `CliExecutableDiscovery.locateLocal()` → `ssh_profile_cubit` typedef → `app_settings_wiring` | 是「改 map 键类型」的连锁搬运，且该子系统本来就没有几处 `legacyCliOf` 可删，净收益低。 |
| 继续放宽单个 `Function(CliTool` 签名 | 剩余 152 处 `legacyCliOf` 里，绝大多数是 `cli: legacyCliOf(x)` 形式的 DTO 构造 | 要放宽就得同时翻对应 DTO 与它的所有下游，等价于逐个重做 10.23 那批。 |

**全库类 6 审计**（§48.4 的「静态合法但恒假」比较）：grep 全库 `== / != / contains / []` 与 `CliTool.` 字面量的 57 处命中，逐个核对左值类型。lib 侧真实比较仅 3 处（`qoder_flavor.cli`、`app_shell` 的 `acpChatStringsResolver` 闭包、`session_usage_cubit` 的 `AgentId == AgentId`），左值均为 `CliTool` 或 `AgentId`，**无遗漏**；test 侧命中均为 `CliTool.values` 循环或显式 `CliTool` 参数。

**结论**：`CliTool` 剩 1230 处的主体是 `lib/services/cli/**` 的 per-CLI 实现与 `built_in_cli_tools.dart` 的注册表。要继续推进只剩产品级决策：
1. **删 app 侧 per-CLI 实现，改由 `teampilot-agent-*` 包提供**（真正收敛，但需要独立设计——注意 §47.6 的构建期边界：app 只能依赖 bundle，这使 `ClaudeTerminalBehavior` / `ClaudeNativeCommands` 等双份副本暂时必须共存）；
2. 或**接受长期双轨**，把 `CliTool` 定位为「legacy registry 的内部键」并停止在 app 业务层扩散；
3. 或**端局一次性翻转**（§47.1 实测 614 错误 / 233 文件，须单提交完成）。

在此之前继续做小批次类型搬运是负收益，建议停在此检查点。

## 50. Spec 10.27 验收记录（双轨身份集合契约 + `decode` 兜底可观测）

日期 2026-11-15。BASE = `e4dcab23e`（10.26 + §49.5 方向判定）。**状态：`DONE`（全绿，一次通过）**。

### 50.1 缺口

§49.5 判定机械类型搬运到头，但勘察发现一个**不需产品决策、且是当前架构最大隐性风险**的缺口：项目里有三份各自独立的「11」——`CliTool.values.length == 11`（手写枚举）、`app.registry.all.length == 11`（运行时注册结果）、`builtInAgentIds`（10.23 由 builder 从 agent 包生成的编译期权威列表）——**没有任何测试把手写枚举与生成列表逐值锁住**。

后果：新增 agent 包却漏加 `CliTool` 枚举值不会被 CI 发现，只会在运行时被 `cliToolOf` 返回 null、由 `legacyCliOf` 静默降级成 claude。10.18 只拴了 `kDefaultAgentId` vs `kDefaultCli` 一个常量，10.24 给 `legacyCliOf` 加的 assert 也只在 debug 生效且有兜底。

### 50.2 交付

| commit | 内容 |
|---|---|
| `e7d51a449` | `test(identity): lock the double-track identity set and make CliTool.decode fallback observable` —— **3 文件 +73/−3** |

- **`team_config_cli_tool_test.dart`**：以 `AppAgentRegistry.instance.builtInIds` 为权威源，4 条契约 —— 每个生成身份都有枚举值且 `tryParse` 回环、每个枚举值都在生成列表、两集合完全相等且 `cliToolOf(id)` 对每个内置身份非空（**保证 10.24 的 `legacyCliOf` assert 前提成立**）、`CliTool.values.length == builtInIds.length`。两者顺序不同（枚举是历史顺序，生成列表按 id 字典序），一律 set 比较。
- **`app_agent_registry_test.dart`**：`expect(app.registry.all.length, 11)` → 逐值断言 `registry.all.map(id.value)` 的集合等于 `app.builtInIds.map(id.value)` + 长度相等。这样「生成了但注册失败」也会被测到。
- **`team_config.dart`**：`CliTool.decode` 原为 `tryParse(raw) ?? claude`，把**合法但未知**的 UI 值静默误标成 claude。加 debug `assert`（release 保留兜底），并明确区分两个 API 语义：`decode` 用于 app 自己产出的值（下拉项），`parse` 用于持久化容错（**不加** assert，避免旧数据破坏加载）。测试验证 `decode('not-a-cli')` 抛 `AssertionError` 而 `parse('not-a-cli')` 仍落 claude。

### 50.3 §47.4 的教训被正确应用

10.24 曾给 `decodeAgentId` 加「无法解析却回落」的 assert，随后撤回：`tryDecodeAgentId` 只校验字符格式，任何合法字符串都会作为身份返回，**根本不触发 fallback**，那条 assert 只会误伤合法输入。

`CliTool.decode` 不同：`tryParse` 只在枚举命中时返回非空，未知值必然落到 fallback —— **assert 条件精确成立**，能区分「缺失」与「错误」。同一加固手法，是否成立取决于解析器的语义，不能照搬。

### 50.4 验证（实测）

- `flutter analyze` **76 / 0**（= 基线，0 新增）。
- 定向：`team_config_cli_tool_test` + `app_agent_registry_test` + `agent_identity_test` **+24 全绿**。
- 全量 `/tmp/spec10-27-full-suite.log` **EXIT=0**、`11:13 +12827 ~2: All tests passed!`、`[E]`0（+5 新用例）——同时是 `CliTool.decode` 那条 assert 的真实门禁：11 个 lib 调用点若有任何一个传入非枚举值会立刻红，实测零触发。

### 50.5 结转

契约锁住了「身份集合」，但**「同一未知字符串在两条解析路径语义不同」**仍是双轨固有代价：`tryDecodeAgentId('future-agent')` 保留 `AgentId('future-agent')`，而 `CliTool.decode('future-agent')` 落 claude。统一需要动持久化语义，属产品级决策，与 §49.5 三条路径并列。

## 51. 生成文件格式化回归（10.23 遗留）+ main 合并记录

日期 2026-11-15。BASE = `233c61d0f`（10.27）。

### 51.1 回归

合并 main 后跑 `--package` 包测试，`teampilot-agents-bundle` **+11 −1**：
`agent_manifest_consistency_test.dart` 报 `one register() per imported agent barrel` —— `Expected: <11> Actual: <9>`。

根因：10.23 交付时 `dart format $files` 把 `register_all.g.dart` 里两条最长 import 折了行：
```
import 'package:teampilot_agent_antigravity/teampilot_agent_antigravity.dart'
    as a0;
```
而该测试的正则 `r"import 'package:(...)/[^']+' as a\d+;"` 要求 `as aN;` 在同一行，于是 11 个 barrel import 只匹配到 9 个。

**为什么拖到今天才发现**：`client` 全量 suite 只跑 `client/test/**`，**不包含 `--package` 子包测试**；10.23 当时是先跑包测试（+12 绿）再 `dart format`，之后每批的 format 都作用于未提交文件、也没重跑包测试。教训：**生成器输出一旦可能被格式化，必须把「包测试」与「格式化」放进同一门禁**，且生成文件应显式声明不受格式化影响。

### 51.2 修复（`755b23570`）

- `teampilot-agents-builder`：生成文件头加 `// dart format off`、尾加 `// dart format on`；重新 `dart run build_runner build`。
- `agent_manifest_consistency_test.dart`：正则 `as a\d+;` → `\s+as a\d+;`，容忍折行（防御历史文件/其它工具）。
- 验证：`dart format` 对生成文件输出 `0 changed`（**STABLE**）；bundle 包测试 **+12 全绿**。

### 51.3 main 合并（3 提交）

| commit | 内容 |
|---|---|
| `502ee11ae` | `feat(acp-proxy)`: 新增 `packages/acp_proxy` 全套（spool / proxy_agent / upstream / route / install / session_meta），ACP 远端 turn 在手机断连后保活 |
| `5bf0fd43e` | `fix(connect)`: 修复 live SSH home 上重放 paired dial |
| `4d8959ddc` | `fix(session-sync)`: 在 ready edge 发布 idle attention |

交集仅 `client/lib/services/chat/launch/connect/acp_runtime_attach.dart`：我们改的是 import 头 + `session.cli` → `legacyCliOf(...)`（第 148 行），main 改的是另一 import 组 + proxyHooks / `_resolveRemoteSsh`，hunk 不重叠，两次 merge 均无冲突。

合并后门禁：analyze **76 / 0**；5 个子包测试 `38/52/6/11/73` 全绿（bundle 在修复后 +12）；生成物 sha `4ca0d4f2…` 未变；`HEAD..main = 0`。

### 51.4 环境备注

`--package` 测试会对子包跑 `pub get`，把 5 个 `teampilot-*` 子包 `pubspec.lock` 的源从 `pub.flutter-io.cn` 漂移到 `pub.dev`，已 `git checkout --` 还原；`acp_proxy/pubspec.lock` 是环境生成的新文件，已删。**main 已不跟踪 `teampilot-*` 子包的 lock 文件，本分支仍跟踪**（历史遗留），因此每次跑包测试都会复现漂移——建议端局统一清理，让分支与 main 对齐。

## 52. Spec 10.28 验收记录（补全 credential 文案完整性 gate）

日期 2026-11-15。BASE = `ffd45ffc1`（10.27 + §51 生成文件修复 + main 合并）。**状态：`DONE`（全绿，一次通过）**。

### 52.1 缺口

审计所有「按 `AgentId.value` 字符串键控 + `_` 兜底」的函数，发现 10.21/10.22 的 completeness gate **只覆盖了公开函数**：`providerCredentialSuccessMessage` / `FailureMessage` / `_genericFailureMessage` / `appProviderToolLabel` 有 gate，而 `action_bar.dart` 里的 `_sectionTitle`、`_actionLabel`（login / importGlobal / importFile / revoke 四个内嵌 switch）、`_revokeConfirmMessage` **完全没有**。

这些私有函数的兜底是 `_ => cli.value`：新增 agent 漏加 case 时按钮文案 / 分区标题会直接显示成 `future-agent`。此外所有既有 gate 都以 `CliTool.values` 为身份源，而非 10.27 确立的权威源 `builtInAgentIds`。

### 52.2 交付

| commit | 内容 |
|---|---|
| `44aa48e38` | `test(credentials): gate every identity-keyed credential text function` —— **3 文件 +81/−23** |

- `action_bar.dart`：3 个私有文案函数**就地公开化**（不移动文件）：`providerCredentialSectionTitle` / `providerCredentialActionLabel` / `providerCredentialRevokeConfirmMessage`，同文件 6 个调用点同步。
- `provider_credential_identity_gate_test.dart`：`identities` 改用 `AppAgentRegistry.instance.builtInIds`；新增 3 条契约（section title、每个身份 × 每个 `ProviderCredentialActionKind` 的 action label、revoke confirmation）；divergent sentinel 扩展到 section title / tool label / 4 个有 switch 的 kind（`importDirectory` 无 per-CLI switch 故跳过）。revoke 的通配符是通用确认文案而非 `cli.value`，只断言 `isNotEmpty` 并在测试中注明。
- `agent_fallback_icon_gate_test.dart`：`hasLength(11)` → `hasLength(builtInIds.length)`，`cliToolIconData` 循环改用 `builtInIds` + `legacyCliOf(id)`。
- `cli_brand_icon_registry_gate_test.dart` 是 sentinel 定义测试（固定 `qoder-cn`，不涉及身份列表），不改。

### 52.3 反向验证

临时删掉 `actionLabel(login)` 的 grok case → gate **RED**（`grok/login fell through to the wildcard`）→ 恢复 **GREEN**。证明新增的 gate 真能抓漏，不是恒真断言。延续 10.2 / 10.5 / 10.21 的范式。

### 52.4 观察到但未改动

`_actionLabel(importFile)` 里 `'grok' => l10n.grok.credentialsImportGlobal`，与 `importGlobal` 分支相同。查 `grok_en.i18n.json` 只有 `credentialsImportGlobal`、没有 `credentialsImportFile`；而 flashskyai/gemini/codebuddy 分支本就以 `appProvider.toolXxx` 占位。判定为 D8 约束下的**已知占位而非复制粘贴 bug**，不改以免引入未经确认的文案行为变化，留待 l10n 收尾时核对。

### 52.5 验证（实测）

- `flutter analyze` **76 / 0**（= 合并后基线，0 新增；当前 warning 全部来自 main 的 attention/acp/session-sync 新代码与 tool 脚本）。
- 定向 `test/widgets/cli` + `test/widgets/app_provider` **+29 全绿**；gate 单文件 **+7**（4 → 7 case）；反向验证 RED → GREEN。
- 全量 `/tmp/spec10-28-full-suite.log` **EXIT=0**、`11:10 +12868 ~2: All tests passed!`、`[E]`0（+3 新 case），一次通过。

## 53. Spec 10.29 验收记录（双份副本同步契约 + 子包 lock 与 main 对齐）

日期 2026-11-15。BASE = `514461d43`（10.28）。**状态：见下**。

### 53.1 「Keep in sync」只是注释

`lib/services/cli/claude/capabilities/{terminal_behavior,native_commands}.dart` 与 `packages/teampilot-agents/teampilot-agent-claude/lib/src/` 下同名文件是两份镜像副本（成因见 §47.6：app 只能依赖 bundle，不能直接 import 单个 agent 包）。**两份都写着 "Keep in sync … until Spec 10 converges them" 注释，却没有任何测试保证同步**。规范化（去 import/export/注释/空行）后当前完全相等；只改一侧会让 legacy `CliToolRegistry` 与 `AgentRegistry` 对同一身份给出不同终端行为而无任何信号。

### 53.2 交付

| commit | 内容 |
|---|---|
| `509e8be3d` | `test(claude): gate the duplicated terminal/native-command capabilities against drift` —— 新增 1 测试文件 |
| `bc840d34e` | `chore: stop tracking child-package pubspec.lock files (align with main)` —— 5 文件 / −1660 行 |

**A. 静态源码契约**：新增 `claude_capability_duplicate_gate_test.dart`，沿用 10.23 `register_all_content_test.dart` 的源码断言范式（读两份文件、逐行 trim、剔除 import/export/`//` 注释/空行后 `expect` 相等）。选源码比较而非逐 getter 行为比较：`TerminalBehaviorCapability` 有 13 个 getter，`TurnInterruptPlan` / `TerminalPathDropBehavior` / `FullscreenInputReadiness` 等无 `==` 实现，逐字段快照冗长且会漏掉**新增 getter**；镜像文件用源码比较既简洁又对所有改动敏感。

反向验证：临时把 package 侧 `startupDeadline` 15s → 99s，gate **RED**；恢复 **GREEN**。

**B. 子包 lock 与 main 对齐**：§51.4 记录的反复漂移，根因是本分支仍跟踪 5 个子包 `pubspec.lock`，而 main 已不跟踪（main 只剩 `ai_message_core` / `ai_message_ui` / `tp_markdown` / `client/pubspec.lock`）。每次 `--package` 包测试都会因环境 `PUB_HOSTED_URL=pub.dev` 把 lock 里的 `pub.flutter-io.cn` 重写，每批都要手动还原。`git rm` 后：analyze 76/0、bundle 包测试 +12 绿、主工程 `client/pubspec.lock` 不受影响；跑包测试仍会生成 **untracked** lock（main 同样如此），但不再污染 tracked 状态、不会被 `git add` 误带。这些锁是生成物、可从 `pubspec.yaml` 重建，改动可逆（`git revert bc840d34e`）。

### 53.3 验证（实测）

- `flutter analyze` **76 / 0**（= 基线，0 新增）。
- 定向 `test/services/cli/claude` + `test/widgets/cli` **+55 全绿**；gate 单文件 **+2**；反向验证 RED → GREEN。
- 全量 `/tmp/spec10-29-full-suite.log` **EXIT=0**、`10:51 +12870 ~2: All tests passed!`、`[E]`0 / failed 0（+2 = 新 gate），一次通过。删除 lock 后依赖解析正常，「全绿」。

### 53.4 结转

到 10.29 为止：身份集合已锁（10.27）、身份键控表全部有 gate（10.21/10.22/10.28）、镜像副本有同步契约（10.29）、生成文件格式化稳定（§51）、`decode` 兜底可观测（10.27）、子包 lock 漂移根治（10.29）。**能自主推进的工程加固已完备**；剩余 `CliTool` 约 1230 处的收敛仍卡在 §49.5 的三个产品级选项，需要明确决策后才能继续。

## 54. Spec 10.30 验收记录（runtime 投影不再把未知身份静默降级为 claude）

日期 2026-11-15。BASE = `12f155702`（10.29）。**状态：`DONE`（全绿，一次通过）**。

### 54.1 缺口：10.24 的保护被绕过

§49.5 判定「机械类型搬运到头」、§53 判定「工程加固已完备」，但系统扫描 `lib`
的身份键控 switch / 静默兜底时，发现 10.24 想消除、却被绕过的一类**真实行为 bug**：

`runtime_event_projection.dart`（4 处）与 `seat_lease_projection.dart`（1 处）用
`registry.capability<ChatInteractionCapability>(cliToolOf(event.cli) ?? kDefaultCli)`
查 capability。`event.cli` 是 `AgentId`，`cliToolOf` 对未知身份返回 null，于是
`?? kDefaultCli`（claude）让**未注册的身份套用 claude 的 capability** —— TDD 实测：
`AgentId('future-agent')` 的 `PermissionRequest` hook 被归一化出 `waiting` attention，
`PreToolUse(run_in_background)` 凭空创建 seat lease。

10.24 给 `legacyCliOf` 加 `assert` 正是要拦「冒名 claude」，但这 5 处直接用
`cliToolOf(...) ?? kDefaultCli`，**完全绕过**了那层保护。10.25 之后
`CliToolRegistry.capability<T>` 已收 `AgentIdentityRef`、按 `id.value` 键控，
`AgentId` 本身即是 `AgentIdentityRef`，转换整个多余。

### 54.2 交付

| commit | 内容 |
|---|---|
| `641e9f8d9` | `fix(agent-runtime): stop runtime projections from silently relabelling unknown identities as claude` —— **3 文件 +67/−9** |

- 5 处 `cliToolOf(event.cli) ?? kDefaultCli` → `event.cli`。对已知身份完全等价
  （`capability` 按 `value` 键控，10.27 契约保证 11 个内置身份 1:1），对未知身份
  返回 null → 不套用任何 capability，语义正确。
- 删掉两文件因此无用的 `agent_identity.dart` / `team_config.dart` import。
- 新增 `runtime_event_unknown_identity_test.dart` 3 条：
  - 行为 2 条：attention / seat-lease 投影，未知身份不产生状态、已知 claude
    身份（control）仍产生状态 → 非恒真断言。修复前 RED、修复后 GREEN。
  - 静态契约 1 条：锁住两投影文件不得重新引入 `cliToolOf(` / `legacyCliOf(` /
    `?? kDefaultCli` / `?? kDefaultAgentId`，且仍按身份查 capability。覆盖行为
    测试没直接跑到的 3 个 responder projection（沿用 10.23/10.29 源码断言范式）。

### 54.3 反向验证（三处）

1. 修复前行为测试 RED（waiting / true）→ 修复后 GREEN。
2. 注入 `legacyCliOf(event.cli)` 到 seat_lease → 行为 RED；恢复 GREEN。
3. 注入 `legacyCliOf(event.cli)` 到 runtime_event_projection → 静态 gate RED；恢复 GREEN。

### 54.4 边界（有意不动）

- `agent_event_gateway.dart:142` 已 `if (legacyCli == null) return null;` 显式拒绝
  未知身份，不是静默降级。
- 3 处页面侧 `cli: cliToolOf(cli) ?? kDefaultCli` 是 `CliBrandIcon(cli:)` 的
  `CliTool` 型 DTO 字段（10.25 有意保留的类型边界），仅影响图标显示，不产生状态。

### 54.5 验证（实测）

- `flutter analyze` **76 / 0**（= 基线，0 新增 / 0 消失；stash 前后 diff 为空）。
- 定向 `test/services/agent_runtime` **+50 全绿**；新测试单文件 **+3**。
- 全量 `/tmp/spec10-30-full-suite.log` **EXIT=0**、`11:36 +12873 ~2: All tests passed!`、
  `[E]`0 / failed 0（+3 新用例），一次通过无回归轮。
- `CliTool` 修复后两 lib 文件内归零（去掉了 `team_config.dart` 引用）。

### 54.6 教训

连续多轮「已完备 / 到头了」的判断都被下一批推翻。本轮的教训更具体：**加固
`legacyCliOf` 这类桥函数时，必须同时 grep 同一语义的其它写法**（`cliToolOf(x) ??
kDefaultCli`），否则保护只覆盖一半调用点、给「已修复」的假象。断言/契约能锁住
函数本身，锁不住绕过它的等价代码——静态 gate 补的正是这一层。

### 54.7 合并 main（grok credential authority，17 提交）

main 前进 17 提交（grok OAuth credential lease / authority 全套 + ACP `auth_required`
恢复），5 个交集文件，仅 `cli_bootstrap_wiring.dart` **import 块**文本冲突（HEAD 加
`agent_id.dart`、main 加 3 个 `dart:` import），两边都保留即解决。

**语义冲突 11 处**（git 自动合并文本、但类型不兼容）：main 新增的
`grok_provider_materialize_test.dart`（5 处 `cli: CliTool.grok`）与
`grok_session_credential_assembly_test.dart`（`CliBootstrap({CliTool.grok: entry})`）
是按**旧类型**写的——本分支早已把 `AppProviderConfig.cli` 翻成 `AgentId`、
`CliBootstrap._entries` 翻成 `Map<String, …>`。修法：`const AgentId('grok')` /
`CliTool.grok.value`。这正是双轨期的典型合并代价：**上游按 `CliTool` 写的新代码落到
已翻成 `AgentId` 的分支上**。grok 定向 +58 全绿。

合并后门禁：analyze 归一化 issue 集合与合并前**完全一致（76/76，0 新增）**，新增
5 个 `unnecessary_const`（内层 const 在 `const AppProviderConfig` 上下文多余）已清；
生成文件相对本批起点无差异；全量 `/tmp/spec10-30-post-merge.log` **EXIT=0**、
`11:42 +12952 ~2: All tests passed!`、`[E]`0（+79 = main 新用例）；`HEAD..main = 0`、
worktree clean。

### 54.8 台账纠错：生成文件 sha

历史汇报里反复写「生成物 sha `4ca0d4f2…` 未变」，实测是**过时值**。逐 commit 核对：

| commit | sha |
|---|---|
| `13f682ca2`（10.23）… `250f27177`（10.25） | `4ca0d4f2…` |
| `755b23570`（§51 加 `// dart format off/on` 守卫）起 → HEAD | **`11eeb395…`** |

§51 加了 guard 两行注释并重新生成，sha 当时就变了；后续批次沿用旧字符串属笔误。
**当前正确值 `11eeb395…`**，guard 与 `builtInAgentIds` 均健在，本批与 merge 都未改动。
另注：main 根本不跟踪 `register_all.g.dart`（`git show main:<path>` 为空），该文件是
本分支独有的构建产物——这也解释了为何 §51 的格式化回归只在本分支暴露。

### 54.9 边界澄清：`?? kDefaultCli.agentId` 不是本批的「冒名」

全库 grep `?? kDefaultCli` 有 30+ 处，但绝大多数是 `session.cli ?? kDefaultCli.agentId`
这类 **nullable `AgentId?` 字段的空值默认**：字段本身缺失时取一个合法默认身份，语义
正当。本批修的是 `cliToolOf(event.cli) ?? kDefaultCli` —— `event.cli` **已是一个具体
身份**、只是 registry 不认识它，却把它重新标注成 claude。两者区别在于「缺失」与
「无法映射」，不可混为一谈（呼应 §47.4 的教训）。剩余 `cliToolOf(` 6 处：gateway 1
（显式拒绝）、页面侧 3（图标 DTO）、`agent_identity.dart` 定义 1、其余为 `.value`
转换，均非静默降级。

## 55. Spec 10.31 验收记录（锁定双轨解码契约 + 修正误导注释）

日期 2026-11-15。BASE = `b291d97f8`（10.30 + merge main 17 提交）。**状态：`DONE`（全绿，一次通过）**。

### 55.1 本批没有新的可修 bug：先做全库身份一致性复核

延续 §54.6「加固要 grep 同一语义的所有写法」，merge 进 17 个新提交后系统复核
6 个维度，**全部核实安全**：

| 维度 | 结论 |
|---|---|
| 10.30 修的 `cliToolOf(...) ?? kDefaultCli` capability 查询降级 | 全库已绝迹 |
| 第 6 类「共享接口下静态合法恒假」比较 | 13 处逐个核对左值类型，无遗漏（同 §49.5） |
| 10.24 别名表 `kLegacyAgentIdAliases` 绕过 | 所有 `AgentId(raw)` 都走共用解码，无第三条路径 |
| 两条解码路径 + journal 持久化 | journal 写 `event.cli.value`（规范形），对称 |
| 结构化字符串解析 | `UsageGroup.label` / `managedProviderLinkSourceOf` / `prompt_delivery_store` 构造解析对称 |
| `CliTool.decode` 调用点性质 | 除 `_cliToken`（持久化来源）外都喂 dropdown/自产值 |

**追查过一个「疑似 debug 崩溃」，判定为有意设计、不修**：
`team_member_launch_config_section` 的 `_cliToken = widget.member.cli?.value` →
`CliTool.decode(_cliToken)`（10.27 带 assert），`memberCustomCatalogCli` 也用
`legacyCliOf`（10.24 带 assert）。持久化里若是「合法但未知身份」，debug 会 assert。
但这是 10.24/10.27 有意设计的门禁（未知身份没有 legacy 对应就该在 debug 暴露，
全量 suite 零触发证明正常数据不含这种值）；修成宽容解析反而重新引入「冒名 claude」
（10.30 刚修的反模式）。统一持久化语义属 §50.5 产品级决策，不擅自改行为。

### 55.2 真实缺口：§50.5 一直只口头结转 + 一条错误注释

`decodeAgentId` 注释原写「Mirrors the historical `CliTool.tryParse(...) ?? fallback`
behavior」—— **错误**。`AgentId.isValid` 只是 `^[a-z0-9_-]+$` 字符正则，合法但
未注册身份（`'future-agent'`）被 `tryDecodeAgentId` **保留**、不 fallback；而
`CliTool.parse('future-agent')` 落 claude。这条注释会误导维护者以为 decodeAgentId
输出必是 11 个内置身份之一。§50.5 的分歧此前只有 `decodeAgentId` group 里一条
隐含测试，没把两条路径放一起对比、也没标注是**有意**分歧。

### 55.3 交付

| commit | 内容 |
|---|---|
| `cc416499a` | `docs(identity): pin the double-track decode divergence and fix a misleading comment` —— **2 文件 +82/−8** |
| `62e61e005` | merge main 1 提交（`29f8f053e` notification） |

- `agent_identity.dart`：修正 `tryDecodeAgentId` / `decodeAgentId` 注释，明确
  `isValid` 只校验字符集、不校验 registry 成员；明确与 `CliTool.parse` 的分歧是
  §50.5 已知双轨代价，不应「顺手 snap 到枚举」。
- `agent_identity_test.dart`：新增 `double-track decode contract` group 4 条 ——
  同一未知字符串两路径分歧（含 `CliTool.decode` 的 assert）、每个内置身份两路径一致、
  两路径共用别名表、fallback 只对缺失/字符非法生效不 snap 合法未知。

### 55.4 反向验证

临时把 `decodeAgentId` 改成「未知身份 snap 到 fallback」（模拟单侧顺手修复）→
契约 3 条红（diverges / fallback applies）；恢复 → +12 全绿。证明非恒真断言。

### 55.5 验证（实测）

- `flutter analyze` **76 / 0**（stash 前后 diff 空，0 新增）。
- 定向 `agent_identity_test` + `team_config_cli_tool_test` + `team_config_test`
  **+50 全绿**；`agent_identity_test` 单文件 **+12**（+4 新用例）。
- 全量 `/tmp/spec10-31-full-suite.log` **EXIT=0**、`13:16 +12956 ~2: All tests passed!`、
  `[E]`0 / failed 0（+4 新用例），一次通过无回归轮。
- merge main 1 提交（`29f8f053e` 仅 3 个 notification 文件，零交集）：合并后
  analyze 76/0、定向（含 notification 正确路径）**+35 全绿**、生成物 sha `11eeb395…`
  未变、`HEAD..main = 0`、worktree clean。
- 注：合并后定向首轮「加载失败」是我路径笔误（漏 `notification/`），单独跑正确
  路径 +11 全绿，非代码问题。

### 55.6 结转

§50.5 的双轨解码分歧现已有显式契约 + 正确文档，不再只是口头结转。**统一**该分歧
（让持久化层对未知身份也回退 claude，或反过来让枚举保留未知）仍属产品级决策，与
§49.5 三条路径并列。`CliTool` ~1230 处的端局收敛同样待定。持续 merge 上游新代码时
仍需按 §54.7 复查双轨语义冲突。

## 56. Spec 10.32 记录（补齐 acp_proxy 的 CI 测试覆盖）

日期 2026-11-15。BASE = `db594d77a`（10.31 + merge main）。

### 56.1 缺口：§51.1 的教训仍在复现

§51.1 记录过「client 全量 suite 不含 `--package` 子包测试 → 10.23 生成文件
格式化回归拖了 4 批才发现」。本系列期间 main 新增的 `client/packages/acp_proxy`
（ACP 远端 turn 在手机断连后保活）再次踩中：

| 事实 | 值 |
|---|---|
| 包性质 | 本仓自有（tracked 普通文件，非 submodule）、纯 Dart 无 Flutter 依赖 |
| 测试 | 12 文件 / **73 个测试**，本地 `--package` 全绿 |
| `run_tests.dart` 默认 | `flutter test` 只跑 `client/test/`，不含子包 |
| CI "Agent package tests" | 只跑 4 包：common / agent-api / agent-claude / agents-bundle |
| `teampilot_search` | 有独立 Rust + Dart + analyze 步骤 |
| `acp-proxy-release.yml` | 只 `dart compile exe`，不跑测试 |
| **acp_proxy 的 CI 覆盖** | **零** |

### 56.2 平台约束决定修复形态

`test/support/mini_acp_cli.dart` 的 orphan 分支用 `Process.start('sleep', ['60'])`
（Unix-only）；listener 测试用 loopback socket（跨平台 OK）。而现有 "Agent
package tests" step **无平台条件、在 linux/windows/macos/android 四 leg 都跑**。
把 acp_proxy 并进去会让 Windows leg 挂。故用 **Linux-only 独立 step**：

```yaml
- name: ACP proxy package tests
  if: matrix.platform == 'linux'
  run: dart run tool/run_tests.dart --package packages/acp_proxy
```

用 `matrix.platform == 'linux'`（只在 Linux desktop leg 跑一次、避开也跑在
ubuntu 的 Android leg 重复）而非 `runner.os != 'Windows'`，并与
`acp-proxy-release.yml` 的 ubuntu-only 对齐。

### 56.3 完整盘点（结转，本批只修 acp_proxy）

含 `test/` 但**未进 client-verify.yml 的自有包**（非 submodule）：

| 包 | 测试文件数 | 本批处理 |
|---|---|---|
| acp_proxy | 12 | **本批补进 CI（Linux-only）** |
| ai_message_core | 13 | 结转 |
| ai_message_ui | 48 | 结转 |
| tp_markdown | 28 | 结转 |
| tp_sshd | 13 | 结转 |
| teampilot_tree_sitter | 3 | 结转 |
| panes | 6 | 结转 |
| window_manager | 1 | 结转 |
| flutter_pty_new/example | 1 | 结转（example） |

submodule 包（dartssh2 76 / flutter_alacritty 82 / re-editor 14 / shared_ui 70 /
flutter_pty_new / native_splash_screen）由上游自管，不在本仓 CI 范围（合理）。

**有意不加「自动发现的 CI 覆盖契约」**：这些自有包的性质（vendored？独立
runner？平台限制？有意为之？）本批未查清，武断列豁免或强制覆盖都会把错误
假设固化进测试。本批只修有明确来由的 acp_proxy（本次 merge 引入、§51.1
同类、纯 Dart 全绿、平台约束清楚）。系统性防漏需包所有权判断，与 §49.5
产品级决策并列。

### 56.4 验证（实测）

- 完全模拟 CI 的命令（**不带** `RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH`）→
  `dart run tool/run_tests.dart --package packages/acp_proxy` **73 全绿**。
  `--package` 会跳过 client lockfile 的 pub-source 检查，故 CI 无需该 env。
- 现有 4 个 "Agent package tests" 包复跑全绿：common +38 / api +52 /
  claude +6 / bundle +12。
- PyYAML 解析 workflow 成功，新 step `name`/`if`/`run` 精确；matrix =
  `[linux, windows, macos, android]`，linux gate 有效。`git diff --check` 干净。
- 交付前全量 `/tmp/spec10-32-full-suite.log` **EXIT=0**、`14:15 +12957 ~2: All tests passed!`、`[E]`0 / failed 0（改的是 CI 编排、不含 .dart，理论不影响 client；仍按惯例跑一次作为最终绿灯）。

**未验证边界**：本地无法完整执行 GitHub Actions（真实 runner 的 matrix 求值、
working-directory、submodule checkout、Windows 行为）。验证覆盖到 CI 命令本身
在 Linux 全绿、YAML 语法与 step 结构正确、平台 gate 条件名在 matrix 中存在。

### 56.5 说明：本系列第一次改 CI 文件

`.github/workflows/client-verify.yml` 属 CI/CD。在这个明确不 push / 不 merge /
不 PR 的 worktree 里，它是本地分支上一条可 `git revert` 的待评审 commit、不
影响共享系统当前状态。单独成 commit，撤销方式见交付汇报。

## 57. Spec 10.33 验收记录（hook 导入 CLI 显示名 + 清单单一数据源）

日期 2026-11-15。BASE = `410e0f33e`（10.32）。**状态：见 §57.6**。

### 57.1 起点：写入侧格式审计（阴性结论）

本批先查「§47.2 修了解析侧别名，写入侧是否把枚举 `.name` 写进持久化」。
全库 25+ 处 `'cli':` 写入**全部用 `.value`**；3 处裸 `cli` 变量是 `String`
参数（调用方已传 value）。**无 `.name` 泄漏进持久化/传输**——别名表不是掩盖
写入不规整的补丁，根因干净。

但扫描命中 `hook_import_dialog.dart:165` 的 `itemLabel: (cli) => cli.name`：
**全库唯一**还把 `CliTool` 枚举内部名（`qoderCn`、`flashskyai`）当用户可见
显示名的 CLI 下拉。是 10.24 §47.3 修过的 hook 矩阵表头缺陷的同类——那次把
`hook_editor_dialog.dart` 列头改成 `l10n.appProviderToolLabel(id)`，漏了同目录
的导入对话框。

### 57.2 深挖：双份硬编码清单

下拉 `items` 硬编码 8 个 `CliTool`，`HookImportParser._dialects`（私有）恰好
也有这 8 个身份的 dialect 实现，**两份清单无契约关联**：加 dialect 忘加下拉项
（或反之）都静默，用户只会看到「选不了」或 `cli_unsupported`。本系列反复修的
「双份副本漂移」范式。

核实 8 项是**有意白名单**（`_dialects` 只有这 8 个有 dialect，既有测试
`opencode cli is unsupported` 印证），**不扩到 11 个内置身份**。

### 57.3 交付

| commit | 内容 |
|---|---|
| `6fa0d7929` | `fix(hooks): drive the import CLI dropdown from the parser's supported ids and show product names` —— **4 文件** |

- `hook_import_parser.dart`：公开 `static const List<AgentId> supportedCliIds`
  （8 项，单一数据源，顺序即下拉顺序），`_dialects` 不变。
- `hook_import_dialog.dart`：下拉 `items` 从 `supportedCliIds` 派生
  （`legacyCliOf(id)` → `CliTool`）；显示名 `cli.name` →
  `l10n.appProviderToolLabel(cli.agentId)`（`Qoder CN` / `Claude Code`）。
  不新增 import（`HookImportParser` 经 `hook_import_service.dart` re-export
  可见，该文件本就用 `context.read<HookImportParser>()`）。
- `hook_import_parser_test.dart`：`supportedCliIds / dialect contract` 2 条 ——
  列表 id 互异且每个有 dialect + `CliTool` 对应；遍历 builtInIds，凡有 dialect
  的都必须在列表里。
- `hook_import_dialog_test.dart`：widget 测试，对 `TpSelect<CliTool>.itemLabel`
  逐项求值，断言含产品名、不含 `qoderCn`/纯小写内部拼写，items 顺序 ==
  `supportedCliIds`。

### 57.4 反向验证（三处，全 RED→GREEN）

1. `itemLabel` 改回 `cli.name` → widget 测试红；恢复 +16 绿。
2. 从 `supportedCliIds` 删 `grok`（保留 dialect）→ 契约
   「every dialect-backed identity is listed」红；恢复绿。
3. analyze 76/76（stash 前后 diff 空，0 新增）。

### 57.5 教训

§54.6「加固要 grep 同一语义的所有写法」再次成立：10.24 修 hook 矩阵表头时只改了
`hook_editor_dialog.dart`，没有全库 grep `cli.name` 当显示名的其它点，漏了
`hook_import_dialog.dart` 半年。**修一处用户可见缺陷时，应同时 grep 该模式的
全部出现点**。本批已确认 `cli.name` 作为显示名全库归零。

### 57.6 验证（实测）

- 定向 `hook_import_parser_test` + `hook_import_dialog_test` **+16 全绿**（+3 新用例）。
- 全量 `/tmp/spec10-33-full-suite.log` **EXIT=0**、`14:13 +12960 ~2: All tests passed!`、`[E]`0 / failed 0（+3 新用例），一次通过无回归轮。
- `flutter analyze` **76 / 0**（stash 前后 diff 空，0 新增）。
- `HEAD..main = 0`、worktree clean、分支不 merge / 不 PR。

## 58. Spec 10.34 验收记录（CLI 显示名双源一致性 gate）

日期 2026-11-15。BASE = `0a7e3de0c`（10.33）。**状态：见 §58.5**。

### 58.1 缺口：显示名有两套数据源

CLI 用户可见名有两条独立来源：

- `appProviderToolLabel(id)` / `cliDisplayName(def, l10n)` —— **同一组 l10n key**
  （`appProvider_<lang>.i18n.json` 的 `toolClaude`…），**可本地化**，用于 provider /
  config / launch 共 60+ 处。
- `usageCliLabel(id)` → `AppAgentRegistry.metadata(id).displayName` —— **agent 包
  硬编码英文**，不可本地化，用于 usage 页 5 处。

二者对同一 CLI 应给同名，否则用户在配置页与统计页看到不同名字。实测 11 个内置
身份，**4 个不一致**：

| cli | agent displayName | l10n en | l10n zh |
|---|---|---|---|
| flashskyai | FlashSky | FlashSkyAI | FlashSkyAI |
| gemini | Gemini | Gemini CLI | Gemini CLI |
| grok | Grok | Grok CLI | Grok CLI |
| qoder-cn | Qoder CN | Qoder CN | **Qoder 国内版** |

**用户可见后果**：同一 app 内配置页 "Grok CLI" / 统计页 "Grok"；中文界面统计页对
qoder-cn 显示英文 "Qoder CN" 而非 "Qoder 国内版"——**明确的 i18n 缺陷**。

### 58.2 为什么不擅自统一

`usageCliLabel == agent displayName` 被 `cli_brand_icon_test.dart` 显式锁成契约
（agent 是 usage 权威，有意设计），其余 51 处用 l10n。**哪个名字对**（FlashSky vs
FlashSkyAI、Gemini vs Gemini CLI，尤其 qoder-cn 中文该不该保留「国内版」）是产品
决策，属 §49.5 双轨收敛。本批**不改任何显示值**，只把分歧显式化 + 防漂移。

### 58.3 交付

| commit | 内容 |
|---|---|
| `395c07053` | `test(cli): gate CLI display-name parity between l10n and agent metadata` —— 新增 1 测试文件 |

`cli_display_name_parity_gate_test.dart`：遍历 `builtInIds`，断言
`(enLabel==agent, zhLabel==agent)` == 期望表；非 known 必须 `(true,true)`，
`_knownDivergence` 精确锁 4 处当前值。**双向抗腐化**：新增未登记分歧 → 红；known
被修好（组合变化）→ 也红提醒移除。

### 58.4 反向验证（两处 RED→GREEN）

1. 改 codex agent displayName → "Codex CLI"（未登记不一致）→ 红；恢复绿。
2. 改 gemini agent displayName → "Gemini CLI"（修好 known）→ 红（divergence changed）；
   恢复 +2 绿。
3. analyze 76/76（stash 前后 diff 空，0 新增）。

### 58.5 验证（实测）

- gate 单文件 **+2 全绿**；反向验证两处 RED→GREEN。
- 全量 `/tmp/spec10-34-full-suite.log` **EXIT=0**、`13:59 +12962 ~2: All tests passed!`、`[E]`0 / failed 0（+2 新用例），一次通过无回归轮。
- `flutter analyze` **76 / 0**（stash 前后 diff 空，0 新增）。
- `HEAD..main = 0`、worktree clean、分支不 merge / 不 PR。

## 59. Spec 10.35 验收记录（三面高危模式审计阴性 + updateCli 语义契约）

日期 2026-11-15。BASE = `a28c167e3`（10.34）。

### 59.1 三面审计（全阴性）

| 面 | 结论 |
|---|---|
| i18n en/zh 复数结构 | en 用 `.one/.other`、zh 用单数（7 处），slang 正确生成中文（`askUserQuestionBubbleAsked => '已询问 ${count} 个问题'`）——中文无复数区分合法，**无 bug** |
| `copyWith(cli:)` 漏 `updateCli` | 15 处无标志调用逐个确认为直接覆盖型模型；TeamMemberConfig 的 6 处全带标志，**无 bug** |
| `metadata(...)` 非空断言 | 3 处消费全 `?.` 空安全，无 `!`，**无崩溃点** |

### 59.2 真实缺口：updateCli 语义测试缺失

`TeamProfile.copyWith` 的 `updateLoop` 有语义测试，`TeamMemberConfig.copyWith` 的
`updateCli`（同款「可空 AgentId + 默认 false 标志」，`cli: updateCli ? cli : this.cli`）
**没有**。这是本系列 10.23 引入的迁移期标志，`copyWith(cli: x)` 不带标志静默不改，
极易被误用。

### 59.3 交付

| commit | 内容 |
|---|---|
| `a96ea7c1c` | `test(team): pin TeamMemberConfig.copyWith updateCli semantics` —— 1 文件 +1 用例 |

锁住三态：不传→保持；传 cli 无标志→仍保持（易错点）；标志+值→应用；
标志+null→清空。与既有 `updateLoop` 测试对称。

### 59.4 反向验证

`bool updateCli = false` 改 `true` → 测试红；恢复 +27 绿。

### 59.5 验证（实测）

- 定向 `team_config_test` **+27 全绿**（+1 新用例）。
- 全量 `/tmp/spec10-35-full-suite.log` **EXIT=0**、`16:37 +12963 ~2: All tests passed!`、`[E]`0 / failed 0（+1 新用例），一次通过。
- `flutter analyze` **76 / 0**（stash 前后 diff 空，0 新增）。
- `HEAD..main = 0`、worktree clean、分支不 merge / 不 PR。

## 60. 端局成本重测（推翻「614 错误」预设 + 可复现工具）

日期 2026-11-15。BASE = `6d9091f51`（10.35）。

### 60.1 为什么要重测

§47.1 记录的「端局一次翻转 = 614 错误 / 233 文件」是 10.23 之前测的，且是
「`CliToolRegistry` + `CliToolDefinition.id` 翻 `AgentId`」的错误数——那时 registry
还只收单一类型。10.25 引入 `AgentIdentityRef` 后那部分已不适用，且 10.23–10.35
又减掉大量 `CliTool`。用旧数字指导决策会高估端局成本。

### 60.2 探针法：lib 侧 0 个 exhaustive switch（关键发现）

**方法**：给 `CliTool` 枚举加一个**公开**探针值 `probe('__probe__')`，`flutter analyze`
会让所有依赖穷尽匹配的 `switch (CliTool)` 报 `non_exhaustive`。测完回滚。

**结果**：lib 侧 **0 个**错误（仅 1 个在 test）。即 **lib 里没有任何 `switch (CliTool)`
穷尽依赖**——所有 switch 都有 `_`/`default` 兜底，或压根不 switch 枚举。

**含义**：端局删枚举**不需要逻辑重构**，主要是机械类型/字面量替换。这与
「枚举 → class 要大改 switch」的直觉相反。（注：私有探针值 `_probe` 不触发外部
报错——Dart 语义，值必须公开。）

### 60.3 精确成本模型（`tool/clitool_endgame_report.dart`）

只读脚本，`\bCliTool\b` 精确统计独立 enum 标识符（排除 `CliToolRegistry` /
`CliToolDefinition` 类名），可随时重跑：

| 指标 | 值 |
|---|---|
| 引用 `CliTool` 的文件 | 257 |
| 真实 enum 引用（`\bCliTool\b`） | **762**（grep 原始 `CliTool` 的 1228 含类名前缀，虚高） |
| `CliTool.<name>` 字面量 | 128（cursor 26 / codex 23 / claude 23 / opencode 17 / flashskyai 14 / grok 7 / gemini 5 / antigravity 5 / codebuddy 5 / qoderCn 2 / qoder 1） |
| enum 专属 API | tryParse 8 / parse 2 / decode 11 / values 10 = **31** |
| `Map/Set/List/Iterable<CliTool>` 集合类型 | 38 |
| 按顶层目录 | services 466 / pages 127 / cubits 63 / widgets 40 / models 35 / app 15 / utils 13 / repositories 3 |
| per-CLI 实现（services/cli/*） | registry 60 / cursor 23 / flashskyai 14 / codex 14 / opencode 13 / claude 13 / antigravity 9 / codebuddy 7 / qoder 6 / grok 6 / gemini 5 / member_config 2 |

### 60.4 端局分阶段可行性（供 §49.5 决策）

- **阶段 A（机械，无逻辑风险）**：128 字面量 `CliTool.x → AgentId('x')`、类型标注
  `CliTool? → AgentId?`、38 集合类型（`AgentId` 已覆写 `==`/`hashCode`，值相等，
  Map/Set 语义等价）。可脚本半自动。
- **阶段 B（API 迁移）**：31 处 enum 静态 API —— `values → builtInIds`（10 处，已有
  `builtInIds`）、`tryParse/parse/decode`（21 处，迁到 `tryDecodeAgentId` /
  `decodeAgentId`；语义分歧见 §50.5，需先统一）。
- **阶段 C（per-CLI 实现）**：`services/cli/*/` 的 6–23 处/目录，是「路径 1 删
  app 侧实现改用 agent 包」的对象，端局（路径 3）必须保留但改类型——这批是最大块
  （约 116 处 / 12 目录），也是路径 1↔3 的分岔点。
- **无 exhaustive switch**（60.2），故无「阶段 D 逻辑重写」。

**结论**：端局的真实阻力不是「614 错误需大重构」，而是 **762 处机械替换 + 31 处
API 迁移 + 116 处 per-CLI 实现去留（路径 1↔3 决策）**。前两阶段可独立推进；第三阶段
必须由 §49.5 的产品决策驱动（保留改类型 vs 删除用 agent 包）。

### 60.5 交付

| commit | 内容 |
|---|---|
| `45fb9e17e` | `tool: add a read-only CliTool endgame cost report` —— 新增 1 脚本 |

`tool/clitool_endgame_report.dart` 让端局进度可追踪（手测数字会过时）；`dart run
tool/clitool_endgame_report.dart`（client/ 下）输出上述 JSON 报告。analyze 无 issue。

### 60.6 验证（实测）

- 探针法：加 `probe('__probe__')` → lib exhaustive-switch 错误 0（1 在 test）；回滚后
  analyze 76/76。
- 报告脚本输出与独立 grep 交叉核对一致（762 vs 1228 差异已解释为类名前缀）。
- analyze 76/76（stash 前后 diff 空）；全量 `/tmp/spec10-36-full-suite.log` **EXIT=0**、`14:00 +12963 ~2: All tests passed!`、`[E]`0（无新用例），一次通过。
- `HEAD..main = 0`、worktree clean、分支不 merge / 不 PR。

## 61. 路径 1 成本量化（agent 包覆盖）+ 八面审计阴性汇总

日期 2026-11-15。BASE = `4bd7cc1a4`（10.36）。

### 61.1 为什么补这一半

§60 量化了路径 3（端局机械替换 762 处、无逻辑重构）。路径 1（删 app 侧 per-CLI
实现、改由 agent 包提供）的成本此前没人量。本批用工具同一份报告给出两条路径的
硬数据，供 §49.5 决策对比。

### 61.2 路径 1 的真实规模（`agentPackageCoverage`）

`tool/clitool_endgame_report.dart` 新增该段：每 CLI 的 app 侧 `.dart` 文件数 vs
其 agent 包 `lib/` 下文件数。

| cli | app 侧文件 | agent 包文件 |
|---|---|---|
| cursor | 53 | 2 |
| opencode | 52 | 2 |
| codex | 52 | 2 |
| claude | 50 | 5 |
| flashskyai | 27 | 2 |
| antigravity | 25 | 2 |
| grok | 24 | 2 |
| qoder | 22 | 2 |
| codebuddy | 19 | 2 |
| gemini | 14 | 2 |
| **合计** | **338** | **23** |

**结论**：路径 1 不是「删 app 侧 338 文件」，而是「**先把约 315 个 capability 文件
的能力迁进 agent 包**」。agent 包当前只有 11 个 `*_agent_definition` + claude 的 3 个
副本（native_commands/terminal_behavior/roster_activity，即 §10.29 gate 的两份 +
1 个）。这是产品级长期工程，远非本系列小批次能完成。

### 61.3 双份副本审计（阴性）

全扫 `lib/services/cli/**` 与 `packages/teampilot-agents/**` 的重复类名：**只有
2 个**（`ClaudeNativeCommands` / `ClaudeTerminalBehavior`），正是 10.29 已 gate 的
那对。无遗漏的「双份副本」。其余 240 个 app 侧 capability 文件在 agent 包**没有
对应物**（不是副本，是 agent 包尚未实现）。

### 61.4 其余审计（全阴性）

| 面 | 结论 |
|---|---|
| i18n en/zh 复数 | slang 正确生成中文（10.35） |
| copyWith updateCli/clearCli | TeamMemberConfig/RosterSlot/UsageState 全带标志；2 处 `copyWith(cli: null)` 都正确清空 |
| `?? this.cli`（TeamProfile/AppSession）无法清空 | 无调用点需要清空，非缺陷 |
| 可空 AgentId copyWith 丢字段 | 3 处 `cli: cli,` 是构造/手工重建，非 copyWith，无 bug |
| metadata 空安全 | 3 处全 `?.` |
| `$cli`/`$cliName` 泄漏 | 日志/诊断用 `AgentId(x)` 可读性一般但非 UI；用户可见的 `cliName` 走 `cliDisplayName(executable)`（返回 raw 名/「CLI」），非内部拼写 |

### 61.5 交付

| commit | 内容 |
|---|---|
| `29ae57ebb` | `tool: also report app-vs-agent-package coverage (path 1 cost)` —— 扩展报告脚本 |

### 61.6 §49.5 决策的两条路成本（合起来看）

- **路径 3（保留 app 侧，改类型）**：762 处机械替换 + 31 处 enum API 迁移；
  **0 exhaustive switch**（无逻辑重构）。可脚本半自动、可分批验证。
- **路径 1（删 app 侧，用 agent 包）**：先迁 **约 315 个文件**进 agent 包，长期工程。
- **路径 2（接受长期双轨）**：零成本，但 `CliTool` 常驻、双轨语义分歧（§50.5）常在。

**建议**：若目标是尽快收敛 `CliTool`，路径 3 的成本最低且路径清晰（阶段 A+B 可
自主推进，阶段 C 的 per-CLI 实现保留改类型即可，无需迁 agent 包）。路径 1 的
「迁 315 文件」应作为独立产品级项目规划。

### 61.7 验证

- 报告脚本扩展后 analyze 无 issue；`agentPackageCoverage` 输出与独立 `find|wc` 核对一致。
- 改的是 `tool/` + 文档，零 lib/test 改动；analyze 76/76；全量 `/tmp/spec10-37-full-suite.log` **EXIT=0**、`14:03 +12963 ~2: All tests passed!`、`[E]`0，一次通过。
- `HEAD..main = 0`、worktree clean、分支不 merge / 不 PR。

## 62. 端局路径 3 第一刀：`SimpleLaunchIdentity` 全类 AgentId 化

日期 2026-11-15。BASE = `dc81800d3`（10.37）。

### 62.1 起点

§60/§61 已把两条路成本量化。用户的持续「继续」视为对**路径 3（保留 app 侧、改
类型）**的自主推进授权——它是行为等价重构（不改用户可见行为、全量 suite 可验证、
本地分支可回滚），与前面各批同性质。选最小的自洽切片先验证模式。

### 62.2 切片：`models/simple_launch_identity.dart`

该类除 `resolve({CliTool? cli})` 外**已全 AgentId**：字段 `cli` 是 `AgentId`、
`copyWith` / `withOfficialDefaultProvider` / `applyToMember` 都用 AgentId。仅
`resolve` 的参数是 `CliTool?`，内部只用 `cli?.agentId`（即 value）。

**改动**：`CliTool? cli` → `AgentId? cli`；`(cli?.agentId ?? kDefaultAgentId)` →
`(cli ?? kDefaultAgentId)`。**行为等价**（`cli?.agentId` = `AgentId(cli.value)`）。

调用方（7 处）：
- `session_provisional_builder` / `landing_draft_resolver` 的两个 `cli: cli`（上游仍
  `CliTool?`）→ `cli: cli?.agentId`（边界桥，最小改动）。
- `landing_draft_resolver:70` `cli: legacyCliOf(identity.cli)` → `cli: identity.cli`
  —— **消除 1 个 legacyCliOf 桥**（identity.cli 本就是 AgentId）。
- `workspace_landing_generation_submit:82` `cli: legacyCliOf(resolvedGenerator!.cli)`
  → `cli: resolvedGenerator!.cli` —— **再消除 1 个桥**。
- `automation_dispatcher` 不传 cli，无需改。
- `simple_launch_identity_test.dart` 7 处 `CliTool.x` → `AgentId('x')`；移除因此无用的
  `team_config.dart` import。

### 62.3 效果

| 指标 | 前 | 后 |
|---|---|---|
| `CliTool` 引用（`\bCliTool\b`） | 762 | 760 |
| `legacyCliOf(` | 152 | **151** |

削减很小（这是最保守的第一刀，验证模式），但**证明端局可按「自洽切片 + analyze
驱动 + 全量验证」推进**，无需一次 762 处。后续同样手法：找「除个别参数外已
AgentId」的类/模块，逐个推边界、消 legacyCliOf。

### 62.4 验证

- `flutter analyze` **76 / 0**（stash 前后 diff 空：先引入 1 个 unused_import 已清）。
- 定向 models/simple_launch / utils/workspace / chat/launch/session / automation /
  pages/home_workspace/workspace **+402 全绿**。
- 全量 `/tmp/spec10-42-full-suite.log` **EXIT=0**、`14:31 +12975 ~2: All tests passed!`、`[E]`0 / failed 0（+5 = 前面 merge 的 main 用例），一次通过无 flake。
- `pubspec.lock` 的 pub 镜像 URL build-hooks 副作用已 `git checkout --` 恢复（不入库）。
- `HEAD..main = 1`（按用户新偏好攒批、不追）、worktree clean、分支不 merge / 不 PR。

## 63. 端局第二刀：批量放宽「只做身份查询」的 CliTool 参数到 AgentIdentityRef

日期 2026-11-15。BASE = `3fdd1d23e`（10.38 第一刀）。

### 63.1 模式

10.25 的策略仍有大量未用武之地：**一个参数若只把 `cli` 用于 `registry.capability<T>(cli)`
或 `cli.value`（不做 `switch` / `.name` / `.index` / `CliTool.` 字面量），就能从
`CliTool` 放宽到 `AgentIdentityRef`**——`CliTool` 和 `AgentId` 都满足它，**调用方零改动**、
行为等价（capability 按 value 键控）。

比 10.38 的「逐层推 AgentId」连锁更小：只改被调用方签名，不碰调用方。

### 63.2 本批 4 个文件

| 文件 | cli 用途 | 改动 |
|---|---|---|
| `ask_user_question_answer_service` | 4 个 `required CliTool cli` + `_answerKind` → `capability<ChatInteractionCapability>(cli)` | 5 处 → `AgentIdentityRef` |
| `seat_rewind_policy` | `tool: cli.value` | 1 处 |
| `remote_bus_binding_resolver` | `capability<TeamBehaviorCapability>(cli)` | 1 处 |
| `member_bus_mcp_transport_resolver` | `capability<TeamBehaviorCapability>(cli)` | 1 处 |

合计 8 处 `CliTool` 类型声明 → `AgentIdentityRef`，各文件 `team_config.dart` import 变
unused 后删除。**调用方 0 改动、0 连锁**。

### 63.3 为什么不直接改 AgentId

`AgentId` 要求调用方已经是 AgentId；这些服务的调用方目前多传 `CliTool`（如
`chat_cubit` 的 `ptyCliFor` 返回 CliTool）。放宽到 `AgentIdentityRef` 让**过渡期双向兼容**，
把「类型收紧」推迟到调用方也 AgentId 化之后——与 10.25 的思路一致。

### 63.4 结转（有连锁，留后续）

- `team_profile_provisioner.ensureTeamProfile({required CliTool cli})` 透传到
  `config_profile_service.ensureTeamProfile(CliTool cli = kDefaultCli)`，后者内部待查；
  放宽需连带默认值与下游，留下一批。
- `rewind_fork_service` / `session_lifecycle_service` 等的 `CliTool? cli` 透传给更下游
  CliTool 参数，需逐层。

### 63.5 交付与验证

| commit | 内容 |
|---|---|
| `27225e5ee` | `refactor(identity): relax identity-only CliTool params to AgentIdentityRef (endgame slice 2)` —— 4 文件 +12/−12 |

- `flutter analyze` **76 / 0**（每步删 unused import 后回基线）。
- `CliTool` 引用 760 → **752**（-8，正是本批类型声明数）。
- 全量 `/tmp/spec10-39-full-suite.log` **EXIT=0**、`15:18 +12963 ~2: All tests passed!`、`[E]`0，一次通过。
- `HEAD..main = 0`、worktree clean、分支不 merge / 不 PR。

## 64. 端局第三刀：再批量放宽 6 个「纯身份查询」服务

日期 2026-11-15。BASE = `27225e5ee`（10.39）。

### 64.1 系统筛候选

脚本筛「含 `CliTool cli` 参数、且文件里 cli 未用于 `switch`/`.name`/`.index` 等 enum
特有操作（只用于 `capability<...>(cli)` 或 `cli.value`）」的 62 个候选，再按
`CliTool` 总出现次数排序，挑 **n=1**（文件里只有那个参数、0 字面量）的继续。

### 64.2 本批 6 个（均为函数/方法参数）

| 文件 | cli 用途 |
|---|---|
| `catalog_mcp_transport` | `capability` |
| `member_turn_interrupt_service` | `capability`（`$cli` 仅日志） |
| `pty_quiet_turn_end` | `capability` |
| `team_composer_mcp_transport` | `capability` |
| `remote_cli_locator` | `capability` |
| `session_ssh_mcp_transport` | `capability` |

6 处 `CliTool cli` → `AgentIdentityRef cli`，各文件 `team_config.dart` import 变 unused
后删除。调用方 0 改动。

### 64.3 analyze 兜底抓到 1 个非纯查询

`prompt_hub_service` 的 `cli` 改 `AgentIdentityRef` 后报错——它把 `cli` 透传给下游接收
`CliTool` 的函数（非纯查询）。**已回退**。说明「脚本筛 + analyze 兜底」是安全网：
脚本给候选，analyze 抓出真正有下游 CliTool 依赖的，回退即可。

### 64.4 结转

`cli_launch_capability_error` 的 `final CliTool cli` 是 **Exception 字段**（非参数），
放宽要连带构造与抛出点，留下一批。`prompt_hub_service` 需先放宽其下游。

### 64.5 交付与验证

| commit | 内容 |
|---|---|
| `176fc768a` | `refactor(identity): relax six more identity-only CliTool params (endgame slice 3)` —— 6 文件 |

- `flutter analyze` **76 / 0**（删 6 个 unused import 后回基线）。
- `CliTool` 引用 752 → **746**（-6）。端局累计 762 → 746。
- 全量 `/tmp/spec10-40-full-suite.log` **EXIT=0**、`15:40 +12963 ~2: All tests passed!`、`[E]`0，一次通过。
- `HEAD..main = 0`、worktree clean、分支不 merge / 不 PR。

## 65. 端局第四刀：放宽 5 文件 7 参数 + 剩余候选分类地图

日期 2026-11-15。BASE = `584ba1408`（10.40）。

### 65.1 本批动作

延续 §63/§64 的「只做身份查询的 `CliTool` 参数 → `AgentIdentityRef`」模式（10.25
端口，调用方零改动、行为等价）。脚本筛 65 个「`lits=0`、无 enum 操作、只
`capability`/`.value`」候选，按连锁风险逐个用 `flutter analyze` 兜底：

| 文件 | 放宽数 | cli 用途 |
|---|---|---|
| `install_job_enqueue` | 1 | `.value` |
| `cc_switch_catalog_import` | 1 | `.value` |
| `remote_credential_materializer` | 1 | `.value` |
| `remember_remote_cli_path` | 2 | `.value` |
| `team_generation_compatibility` | 2 | `capability` |

合计 **7 处** `CliTool` 参数声明 → `AgentIdentityRef`。各加 `agent_id.dart` import、
删 3 个因此 unused 的 `team_config.dart` import。`CliTool` 引用 746 → **739**，
端局累计 762 → 739（-23 / 4 刀）。

### 65.2 analyze 兜底回退的 7 个（揭示真实纠缠）

脚本批量放宽 16 个候选后 `analyze` 报 12 个 error，逐个回退：

- **透传给下游 `CliTool` 参数**（5）：`remote_preflight_cli_install`、
  `resource_provisioning_service`、`team_pilot_usage_scan_target_provider`、
  `session_history_context_builder`、`hook_seat_context_completer` —— 放宽上游参数
  后，调用点把 `AgentIdentityRef` 喂给仍收 `CliTool` 的下游。要放宽需**连带下游**。
- **数据类字段 / map 键**（2）：`local_cli_readiness_banner`（`Map<CliTool,…>` 键 +
  透传）、`ai_feature_setting_resolver`（`defaultCli.agentId` 是 `CliTool` 扩展 getter，
  `AgentIdentityRef` 无此 getter）。
- **接口 override**（1）：`cli_installer_service.install` 放宽后，3 个 test fake 的
  `install` override 仍收 `CliTool`（`invalid_override`）；且其 `_handler` typedef 也
  收 `CliTool`，放宽要连带 test 闭包。为保持「零 test 改动」回退。

### 65.3 剩余候选分类地图（本批最有价值的产出）

系统筛出 65 个 `lits=0` 纯查询候选，按「单文件放宽是否会连锁」分四类：

- **A 可独立放宽（本批模式，接近枯竭）**：文件里只有 `required CliTool cli` 命名
  参数、且不透传给下游 `CliTool`。剩余约 20 个 `n≤4` 的散点。
- **B 返回类型 / 函数类型（不能当参数改）**：`CliTool rewindCliFor(…)`、
  `CliTool _memberCli(…)`、`CliTool memberCustomCatalogCli(…)`、
  `Widget Function(…, CliTool cli)` —— 这些 `CliTool` 是**返回类型或函数类型参数**，
  正则会误判为参数；放宽 = 改公共契约，须整链评估。
- **C 数据类字段 / Exception 字段**：`ResourceAssemblyDiagnostic.cli`、
  `ResourceAssemblyError.*`、`CliLaunchCapabilityException.cli`、
  `PromptProviderContext.cli` —— 放宽要连带所有构造点与 `==`/`hashCode`（§61
  prompt_hub 整链即此类）。
- **D 枢纽透传链（端局下一阶段的主战场）**：`config_profile_service`(n=15)、
  `chat_cubit`(n=16)、`session_preferences_cubit`(n=29)、`acp_runtime_attach`(15)、
  `cli_step`(11)、`remote_cli_readiness`(12) —— 一个文件内十几处 `CliTool` 参数互相
  透传，必须**以枢纽为中心自上而下一次性放宽整条链**，逐点放宽必被 analyze 挡回。

**结论**：「独立参数放宽」四刀共 -23，但 A 类已近枯竭；继续用同一手法收益递减。
剩余 ~739 处里，B/C/D 需要成片、按模块规划的重构（尤其 D 枢纽链），不再是「脚本
筛 + analyze 兜底」能自动推进的。这与 §60/§61 的成本模型一致——机械替换易，
类型边界的契约收口需逐模块设计。

### 65.4 结转（下一批入口）

1. `prompt_hub_service` 整链（§61 的 C 类）：`PromptProviderContext` +
   `ResourceAssemblyError` + 各 assembler 的 `cli` 字段一起放宽，解锁被卡两批的结转。
2. `cli_installer_service` + 3 个 test fake + `_handler` typedef 一起放宽。
3. 选一个 D 类枢纽（如 `config_profile_service`，15 处）自上而下成片放宽。
4. 剩余 A 类散点（`n≤4`）继续按本批手法清。

### 65.5 交付与验证（实测）

| commit | 内容 |
|---|---|
| `2d7819a79` | `refactor(identity): relax five more identity-only CliTool params (endgame slice 4)` —— 5 文件 +12/−10 |

- `flutter analyze` **76 / 0**（stash 前后 diff 空，0 新增 / 0 消失）。
- `CliTool` 引用 746 → **739**（-7），端局累计 762 → 739（-23 / 4 刀）。
- 定向 install / provider / remote / chat/team_generation **+599 全绿**。
- 全量 `/tmp/spec10-41-full-suite.log` **EXIT=0**、`14:41 +12963 ~2: All tests passed!`、`[E]`0 / failed 0，一次通过。
- `HEAD..main = 0`、worktree clean、分支不 merge / 不 PR。

### 65.6 合并 main（grok credential 后续 + preview release，5 提交）

提交代码后 main 前进 5 提交：`grok` lease provider per session / 恢复 seat 注册
credential id、`preview` release 渠道、workspace 同 tab 深链路由重同步、version bump
`4.0.0-preview.1`。6 个交集文件（`cli_bootstrap_wiring` / `config_profile_service` /
`provider_capability` / `config_profile_context` / `pubspec.yaml` /
`grok_session_credential_assembly_test`），**merge 无文本冲突**。

按 §54.7 复查语义冲突：
- `flutter analyze` **0 error**；归一化 issue 集合与合并前**完全一致（76/76，0 新增 /
  0 消失）**——main 新代码没落到已放宽的类型边界上。
- main 新增/改动的 lib 文件（`session_provider_registry`、`config_profile_service`、
  `provider_capability`、`config_profile_context`、`grok_credential_adapter`）身份
  处理复核：`config_profile_service` 仍是 §65.3 标记的 D 类枢纽（15 处 CliTool
  参数，main 只加 2 行 provider 逻辑、未动类型）；`config_profile_context.presetCli`
  仍走 `legacyCliOf(preset.cli)`（10.24 桥）；**无新增 `cliToolOf(...) ?? kDefaultCli`
  的 capability 查询降级**（全库 7 处残留均为 §54.9 澄清过的 DTO 字段 / 空值默认）。
- grok/provider 定向首轮一个文件「加载失败」是并发偶发 flake：单文件重跑 **+3 全绿**、
  整目录重跑 **+468 全绿**、PIPE=0，非代码问题。

合并后全量 suite 见 §65.7。

### 65.7 合并后全量门禁：一次并发加载 flake + 重跑

合并后全量首轮 `/tmp/spec10-41-post-merge.log` **EXIT=1**、`14:39 +12969 ~2 -1`，
唯一失败 `terminal_with_history_scrollbar_test.dart: loading`（**加载阶段**，与 merge
改动 grok/config_profile/类型放宽毫无关系）。单文件重跑 **+1 全绿、PIPE=0**，与
§65.6 那个 `rtk_test: loading` 同类——`run_tests.dart` 并发跑大量 widget 测试时
偶发的共享缓存加载失败（呼应 AGENTS.md「concurrent direct runs corrupt shared
build cache」），非代码缺陷：归一化 analyze 76/76、0 error、grok 定向 +468 全绿。
重跑 `/tmp/spec10-41-post-merge-rerun.log` 仍 **EXIT=1**、`+12969 ~2 -2`，
这次是**另外 2 个不同文件** `workspace_landing_directory_resolver_test` /
`resource_kind_test` 的 `loading` 失败（`[E]`2）——单跑两文件 **+10 全绿、PIPE=0**。

**根因诊断**：`dart run tool/test_status.dart` 显示三次全量失败文件每次都不同、
全是加载阶段；`ps` 找到另一个会话残留的 `test_status.dart --wait-for
20261116T101416730…`（`/tmp/opencode/wait_full.log`）进程，卡在 build hooks 已
24 分钟（所等 ID 已不在 recent 列表、并未实际跑全量）。叠加本会话短时间内连跑
3 个全量 + 多个定向，共享 `.dart_tool` / kernel 缓存偶发加载竞争——即 AGENTS.md
警告的「concurrent runs corrupt shared build cache」的**环境 flake**，非代码回归：
合并前全量 `584ba140` 已绿、merge 后 analyze 0 error / 归一化 76/76、grok+provider
定向 +468 绿、所有失败文件单跑全绿。诊断后提交文档消除 dirty、恢复被 build hooks 改写的 `pubspec.lock`（pub 镜像
URL 副作用），第三次全量 `/tmp/spec10-41-post-merge-run3.log` **EXIT=0**、
`14:35 +12970 ~2: All tests passed!`、`[E]`0 / failed 0（+7 = main 新用例），
**干净绿灯**。三次全量里唯一一次真实代码结果是绿的，另两次的失败文件全部单跑
全绿——确证是并发加载 flake、非回归。

### 65.8 最终状态

- 交付：`2d7819a79`（代码 5 文件）、`9c696bf5e`（spec §65.1-65.5）、
  `1f88fbaf6`（spec §65.6-65.7）、本 commit（§65.7 结果 / §65.8）。
- merge commit `293ac3e40`（grok credential 后续 + preview release，5 提交），
  `HEAD..main = 0`、worktree clean、分支不 merge / 不 PR。
- 生成物 sha `11eeb395…`（§54.8 正确值）未变。
- 端局累计 `CliTool` 引用 762 → **739**（-23 / 4 刀）。

## 66. 端局第五刀：整个 resource 装配链一次性 AgentIdentityRef 化（成片切片）

日期 2026-11-16。BASE = `cbb29ffbc`（10.41 + 两次 merge main）。

### 66.1 起点：改节奏

用户反馈「先做你的需求、main 改动多些再合并、而且做多一些」。前四刀每批只削
2–8 处，且每批追 merge main（几次撞上双轨语义冲突 + 并发全量 flake）。本批改：
**做一个成片、自洽的大切片**，且**不追 main**（`HEAD..main=1` 留着攒批）。

### 66.2 切片：resource 装配链（被卡 3 批的 prompt_hub 整链的下半段）

§61/§65 反复标记 `prompt_hub_service` 因下游 `PromptProviderContext(cli:)` /
`ResourceAssemblyError.unsupported(cli:)` 是 `CliTool` 字段而卡住。那些字段属于
`lib/services/resource/` 整个装配链：4 类 ProviderContext（prompt/skill/mcp/hook）、
`ResourceAssemblyDiagnostic/Error`、`CliResourceProvisionContext`、4 个 assembler、
`CliResourceProvisioner`(6)、`ResourceResolver`、`ResourceProviderSet`、
`ResourceProvisioningService`、14 个 contribution provider —— 共 **~30 处 `CliTool`**。

**关键前置**：链里 4 处 `context.cli.agentId`（`.agentId` 是 `CliTool` 独有 extension）
把 cli 转成 `AgentId` 喂给 `HookEventCapability.supports/support`（收 `AgentId`、内部
只用 `.value`）。先把 `HookEventCapability.support/supports/nativeEvent` 的 `AgentId cli`
放宽到 `AgentIdentityRef`，这 4 处就能直接传 `context.cli`、消掉 `.agentId` 桥。

### 66.3 交付（24 文件）

| 组 | 文件 | 内容 |
|---|---|---|
| 前置放宽 | `hook_event_capability.dart` | 3 个签名 `AgentId cli` → `AgentIdentityRef`（调用方零改动，CliTool/AgentId 都满足） |
| resource 链 | 16 个 `resource/**` 文件 | 所有 `final/required CliTool cli` 字段与参数 → `AgentIdentityRef`（含 `ResourceAssemblyDiagnostic.cli`、4 个 Context 字段、`ResourceResolver` 的 `CliTool cli = kDefaultCli` 默认值） |
| 消桥 | 4 个 hook provider/assembler | `context.cli.agentId` → `context.cli` |
| 连带 | `hook_seat_context_completer.dart` | `assemble` / `busAwarenessHooks` 的 `required CliTool cli` → `AgentIdentityRef`（capability/构造 Context 用） |
| 连带 | `cli_resource_provisioner_test.dart` | test fake `onSelected` 回调 `Function(CliTool)` → `Function(AgentIdentityRef)`、`selected` 列表同步 |

- 各文件加 `agent_id.dart` import、删 16 个变 unused 的 `team_config.dart` /
  `agent_identity.dart` import；`hook_event_capability` 已由 `teampilot_common.dart`
  导出，故它不需要额外 import（多删 1 个 `unnecessary_import`）。
- 外部构造点（`config_profile_service` 3 处、`mcp_registry_service`、`prompt_hub_service`、
  `hook_seat_context_completer`、`resource_resolver`）传的都是 `CliTool`，满足放宽后的
  `AgentIdentityRef` 字段 → **零改动**。analyze 6 个 error 全部为链内下游，逐个连带后清零。

### 66.4 效果

| 指标 | 前 | 后 |
|---|---|---|
| `CliTool` 引用（`\bCliTool\b`） | 739 | **710（-29）** |
| `lib/services/resource/**` 的 `CliTool` | ~30 | **0（整目录归零）** |
| resource 里的 `.agentId` 桥 | 4 | **0** |
| 端局累计（5 刀） | 762 | **710（-52）** |

单批削减是前四刀（2/8/6/7）的 3–14 倍。`prompt_hub_service` 的下游障碍已清，
**下一刀可整链放宽它**（连同 `config_profile_service` 这个 D 类枢纽）。

### 66.5 验证（实测）

- `flutter analyze` **76 / 0**：stash 前后 issue 集合**完全一致（76/76，0 新增 /
  0 消失）**（含一次 `pubspec.lock` build-hooks 副作用导致 stash pop 冲突、恢复后
  重 pop 的处理）。
- 定向 resource / cli/registry / chat/launch / catalog **+1156 全绿**。
- 全量 `/tmp/spec10-42-full-suite.log` **EXIT=0**、`14:31 +12975 ~2: All tests passed!`、`[E]`0 / failed 0（+5 = 前面 merge 的 main 用例），一次通过无 flake。
- `pubspec.lock` 的 pub 镜像 URL build-hooks 副作用已 `git checkout --` 恢复（不入库）。
- `HEAD..main = 1`（按用户新偏好攒批、不追）、worktree clean、分支不 merge / 不 PR。

## 67. 端局：prompt_hub 解锁 + D 类枢纽边界实测（Spec 10.43）

日期 2026-11-16。BASE = `fabed6cfb`（10.42）。

### 67.1 交付：prompt_hub_service 解锁（清掉 3 批结转）

§61 起 `prompt_hub_service.provisionForCli({required CliTool cli})` 因下游
`PromptProviderContext(cli:)` / `ResourceAssemblyError.unsupported(cli:)` 是 `CliTool`
字段而卡了 3 批（10.37/10.41 两次放宽被 analyze 挡回）。10.42 把整个 resource 装配链
放宽到 `AgentIdentityRef` 后，这 1 处**零连锁**放宽完成：`CliTool cli` →
`AgentIdentityRef cli`，删因此 unused 的 `team_config.dart` import。`refs` 710 → **709**。

### 67.2 实测：D 类枢纽 + 抽象接口层是机械放宽的终点

尝试把 §65 分类地图的 D 类枢纽 `config_profile_service.dart`（15 处）连同直接下游
（`cli_session_capability` 13、`mcp_registry_service` 12、`runtime_layout`、
`marketplace_shared_store`、`acp_session_runtime`、`noop_cli_session_capability` 等共
9 文件 / **54 处**）一次性放宽，`flutter analyze` 报 **36 个 error**，全部是
`invalid_override`：

| 抽象接口 | 连锁实现 |
|---|---|
| `AcpSessionRuntimeApi.start({required CliTool tool})` | **20+ 个 test fake** `_FakeAcpRuntime` / `_StubAcpRuntime` / `_RecordingAcpRuntime` / `_ControllableAcpRuntime` / `_PidRuntime` / `TestIdleAcpRuntime` 的 `start` override |
| `CliSessionCapability.sessionConfigDir` / `sessionIsolatedHomeRoot` | per-CLI 实现 `CursorSessionLifecycleCapability` / `AntigravityCliSessionCapability` 等 override |
| `NoopCliSessionCapability.*` | 同上 |

另有 5 处 `argument_type_not_assignable`（`config_profile_service` 把放宽后的 cli 传给
仍收 `CliTool` 的 `tool:` / `launchCli` 位置参数）。

**结论**：D 类枢纽的放宽不是「多改几个参数」，而是必须**接口层 + 所有 per-CLI 实现
+ 所有 test fake 一次性整体翻转**，涉及 20+ test 文件。这正是 §60/§61 成本模型里
「阶段 C / 路径 1↔3 分岔」的实体，也是 §54.4「有意保留的 CliTool 型 DTO 边界」。
它超出「脚本筛 + analyze 兜底、行为等价、可回滚」的小批次范畴，需要专门立项、
分多批、且要动大量测试。**本批整体回退这 9 文件，不硬闯。**

### 67.3 端局阶段判断（基于 762→709 实测）

| 阶段 | 状态 |
|---|---|
| A 独立参数放宽 | 枯竭（19 个剩余候选几乎全是透传/接口 override 连锁，§65） |
| B 返回类型 / 函数类型 | 需改公共契约，逐点评估 |
| C 数据类/Context 字段（resource 链） | **10.42 已整链完成（-29）** |
| D 枢纽 + 抽象接口层 | **边界已实测**：36 处 override 连锁，需整体翻转（20+ test + per-CLI 实现） |
| per-CLI 实现（services/cli/*，229 处） | §54.4 有意保留；路径 1 需先迁 ~315 文件（§61） |

`CliTool` 762 → **709**（-53 / 6 刀）。可「脚本筛 + analyze 兜底、零 test 改动」的
机械空间已基本做尽；剩余 709 处的收敛是「抽象接口层整体翻转」这个产品/架构级大工程。

### 67.4 交付与验证（实测）

| commit | 内容 |
|---|---|
| `1515b3f0d` | `refactor(identity): unlock prompt_hub after the resource chain widening` —— 1 文件 |

- `flutter analyze` **76 / 0**（回退 9 文件后 issue 集合回基线）。
- 全量 `/tmp/spec10-43-full-suite.log` **EXIT=0**、`15:08 +12975 ~2: All tests passed!`、`[E]`0 / failed 0，一次通过。
- `pubspec.lock` build-hooks 副作用已恢复、`git diff --check` 干净。
- `HEAD..main` 攒批不追（用户 2026-11-16 偏好）、worktree clean、分支不 merge / 不 PR。

## 68. 端局第六刀：AcpSessionRuntimeApi.start 接口族翻转（抽象接口层第 1 族）

日期 2026-11-16。BASE = `0f2eb027c`（10.43）。

### 68.1 起点：突破 §67.2 的边界

§67.2 实测 D 类枢纽放宽会连锁 36 处 `invalid_override`。用户「继续」授权按此方向立项。
把「抽象接口层」拆成三个可独立编译验证的**接口族**逐一翻转，本批做第 1 族：
**`AcpSessionRuntimeApi.start`**。

### 68.2 翻转内容（26 文件：2 lib + 23 test + 1 wiring）

| 层 | 文件 | 改动 |
|---|---|---|
| 接口 + 实现 | `acp_session_runtime.dart` | `typedef AcpLaunchPlanResolver = … Function(CliTool tool)` → `AgentIdentityRef`；`start({required CliTool tool})` 接口 + 实现 2 处 → `AgentIdentityRef`；`_unsupportedLaunchPlan(CliTool)` → `AgentIdentityRef` |
| resolver 桥 | `acp_launch_wiring.dart` | `acpLaunchPlanResolver` 返回的闭包 `tool` 现为 `AgentIdentityRef`；`discoveredAdapterPath` 仍收 `CliTool`，故闭包内用 `CliTool.tryParse(tool.value)` 局部转回（未知身份→null：本地 adapter path 只对已知 CLI 有意义，语义正确），**不动** `discoveredAdapterPath` 那条会滚到 `chat_cubit`/`session_preferences_cubit` 的枢纽链 |
| 23 个 fake | `_FakeAcpRuntime` / `_StubAcpRuntime` / `_RecordingAcpRuntime` / `_ControllableAcpRuntime` / `_PidRuntime` / `TestIdleAcpRuntime` 等（23 个 test 文件） | `start({required CliTool tool})` → `AgentIdentityRef` |

`start` 内部对 tool 的依赖只有 `_launchPlanFor(tool)`（resolver，已放宽）与 `tool.value`
（打印），`productionAcpSpawner` 不在 start 的 tool 流上，故无需连带。

### 68.3 意义：证明抽象接口翻转模式可行

这批 lib 侧 `CliTool` 引用只 -2（工具只统计 lib；23 处 fake 改动在 test），**重点是
证明了「接口 + 所有实现 + 所有 test fake 一次性翻转、零 issue、定向全绿」的模式**——
这正是 §67.2 判定「需专门立项」的难点。23 个 `implements AcpSessionRuntimeApi` 的 fake
一次翻齐、无遗漏（analyze 0 error 即证明接口与所有 override 一致）。

### 68.4 后续接口族（同法）

- **族 2**：`CliSessionCapability.sessionConfigDir` / `sessionIsolatedHomeRoot`（`cli_session_capability.dart` 13 处 + per-CLI `CursorSessionLifecycleCapability` / `AntigravityCliSessionCapability` + `NoopCliSessionCapability`）。
- **族 3**：`config_profile_service` 15 处 + 下游 `mcp_registry_service`/`runtime_layout`/`marketplace_shared_store`（族 1/2 完成后，其 `AcpSessionRuntimeApi.start` / capability 调用点已收 `AgentIdentityRef`）。

### 68.5 验证（实测）

- `flutter analyze` **76 / 0**（与基线一致，0 新增）。
| commit | 内容 |
|---|---|
| `2f04b50fb` | `refactor(identity): flip AcpSessionRuntimeApi.start to AgentIdentityRef (interface family 1)` —— 25 文件（2 lib + 23 test） |

- 定向 `test/services/acp` + `chat/launch` + `cubits/chat` + `pages/chat` **+1334 全绿**。
- 全量首轮 `theme/tp_search_pill_test.dart: loading` 是并发 flake（单跑 +2 绿），重跑 `/tmp/spec10-44-full-suite-rerun.log` **EXIT=0**、`16:55 +12975 ~2: All tests passed!`、`[E]`0。
- `pubspec.lock` 副作用已恢复、`git diff --check` 干净。
- `HEAD..main` 攒批不追、worktree clean、分支不 merge / 不 PR。

## 69. 端局第七刀：CliSessionCapability 接口族翻转（抽象接口层第 2 族）

日期 2026-11-16。BASE = `08485da69`（10.44）。

### 69.1 翻转内容（4 文件、20 处 lib）

| 文件 | 改动 |
|---|---|
| `cli_session_capability.dart` | 接口 `sessionConfigDir` / `sessionIsolatedHomeRoot`（2）、`DefaultCliConfigLayout` 默认实现（2）、`_sessionCapabilityFor`（1）、3 个 helper `sessionConfigDirForTool` / `sessionIsolatedHomeRootForTool` / `sessionMemberHomePreparedForResourceWrites`、4 个数据类字段 `CliSessionPersistContext.tool` 等（4）——共 13 处 `CliTool` → `AgentIdentityRef` |
| `noop_cli_session_capability.dart` | 2 处 |
| `cursor/capabilities/session_lifecycle.dart` | `CursorSessionLifecycleCapability` 2 个 override |
| `antigravity/capabilities/session.dart` | `AntigravityCliSessionCapability` 3 处 |

**一次收敛、0 连锁**：`_sessionCapabilityFor` 用 `capability<CliSessionCapability>(tool)`（已收
`AgentIdentityRef`）+ fallback；helpers 纯透传；4 个数据类字段的构造点传的都是 `CliTool`
（满足放宽后接口，零改动）；cursor/antigravity 的 override 内部只用 `tool.value`。
`CliTool` 引用 709 → **687（-20）**。

### 69.2 验证（实测）

- `flutter analyze` **76 / 0**（先出现 1 个 `antigravity/session.dart` 的 unused
  `team_config.dart` import，删除后回基线；stash diff 时 `pubspec.lock` build-hooks
  副作用又挡了一次 pop，恢复后重 pop）。
| commit | 内容 |
|---|---|
| `c8c8bc68d` | `refactor(identity): flip CliSessionCapability family to AgentIdentityRef (interface family 2)` —— 4 文件 |

- 定向 `cli/registry` + `cli/cursor` + `cli/antigravity` + `chat/launch` **+1090 全绿**。
- 全量 `/tmp/spec10-45-full-suite.log` **EXIT=0**、`14:05 +12975 ~2`、`[E]`0，一次通过无 flake。
- `pubspec.lock` 副作用已恢复、`git diff --check` 干净、worktree clean、`HEAD..main` 攒批不追。

### 69.3 接口族进度

族 1（AcpSessionRuntimeApi.start）、族 2（CliSessionCapability）已完成。族 3
（`config_profile_service` 15 处 + `mcp_registry_service` / `runtime_layout` /
`marketplace_shared_store`）此前受族 1/2 的接口 `CliTool` 牵连，现在族 1/2 已收
`AgentIdentityRef`，族 3 的连锁应显著减少——下一批验证。

## 70. 端局第八刀：D 类枢纽 config_profile_service 链翻转（抽象接口层第 3 族，最大单批）

日期 2026-11-16。BASE = `c8c8bc68d`（10.45）。

### 70.1 起点：族 1/2 之后再攻 §67.2 的 D 类枢纽

§67.2 曾把 `config_profile_service` + 8 下游成片放宽，报 **36 个 invalid_override**。
族 1（`AcpSessionRuntimeApi.start`）、族 2（`CliSessionCapability`）翻完后，这些
override 连锁已消化；本批重试，**error 从 36 降到 8**，再连带 4 个 helper 后归零。

### 70.2 翻转内容（10 文件、-41 处 lib）

| 文件 | 处数 | cli 用途 |
|---|---|---|
| `config_profile_service.dart` | 15 | `.value` / 透传 / `legacyCliOf`（D 类枢纽） |
| `mcp_registry_service.dart` | 11 | `assembleForTeam`/`providersForX` 的 cli → `McpProviderContext`（已放宽） |
| `marketplace_shared_store.dart` | 6 | `ensureSessionMarketplacesLinked(tool:)` + `pluginCapabilityForTool` |
| `runtime_layout.dart` | 1 | `WorkspaceCliCache.bindingFor(tool)` |
| `acp_launch_environment.dart` | 1 | 传给 `start`（族 1 已放宽） |
| `claude_flavor_registry_writer.dart` | 1 | `tool.value` |
| `plugin_capability.dart` | 2(+1) | `PluginCapabilityContext.tool` 字段 + `pluginCapabilityForTool` |
| `plugin_cli_support.dart` | 1 | `PluginProvisionContext.tool` 字段 |
| `workspace_cli_cache.dart` | 1 | `bindingFor(CliTool)` → `AgentIdentityRef` |
| `provider_capability.dart` | 2 | `sessionHomeContextFromLaunch` 参数 + `SessionHomeContext.tool` 字段（`catalogCli` 抽象 getter **保留**，协变返回） |

`CliTool` 引用 687 → **646（-41）**——单批最大。端局累计 **762 → 646（-116 / 9 刀）**。

### 70.3 关键：顺序决定成败

同一批改动，§67.2 报 36 error、本批 0 error，差别只在**族 1/2 先把
`AcpSessionRuntimeApi.start` 与 `CliSessionCapability` 收成 `AgentIdentityRef`**。
接口族要「自底向上」翻：先翻被依赖最深的 capability/runtime 接口，再翻它们的
调用枢纽，否则每批都会被 override 连锁挡住。这是本轮最可复用的经验。

### 70.4 验证（实测）

- `flutter analyze` **76 / 0**（先有 4 个 unused/unnecessary import，删后回基线）。
| commit | 内容 |
|---|---|
| `bb51f719b` | `refactor(identity): flip the config_profile launch chain to AgentIdentityRef (interface family 3)` —— 10 文件 |

- 定向 `chat/launch` + `mcp` + `plugin` + `cli/registry` + `repositories` **+1377 全绿**。
- 全量 `/tmp/spec10-46-full-suite.log` **EXIT=0**、`14:04 +12975 ~2`、`[E]`0，一次通过无 flake。
- `pubspec.lock` 副作用已恢复、`git diff --check` 干净、worktree clean、`HEAD..main` 攒批不追。

## 71. 端局第九刀：UI/工具层 4 个独立散点（并记录「批量放宽失控」的模式边界）

日期 2026-11-16。BASE = `8ac335887`（10.46）。端局累计 762 → 627。

### 71.1 先试「一批放 29 个干净文件」→ 55 error，全部回退

§70 之后判断「参数型 297 / 字面量 170 / 字段 54 / 返回类型 24」。脚本筛出 **29 个
「纯参数、无 Map/字段/get/字面量」的干净文件**，想一次放宽做大批。结果 `analyze`
报 **55 个 error**，全部回退。失败模式揭示三类**脚本无法预判**的连锁：

1. **`.agentId` 残留**：`.agentId` 是 `CliTool` 独有 extension（`AgentIdentityRef` 无）。
   放宽参数后，函数体里原有的 `cli.agentId` / `x.agentId` 立即 `undefined_getter`
   ——落在 `app_shell` / `launch_profile_cubit` / `team_config_helpers` /
   `session_repository` / `local_credential_exporter` 等十几处。
2. **函数类型参数（`Function(CliTool)`）溢出**：放宽 `remote_app_data_materializer` 的
   `Future<List<CredentialFile>> Function(CliTool)` 到 `AgentIdentityRef` 后，
   `chat_session_wiring` 里 `loadLocalCredentials: (cli) => …` 的闭包参数被推断成
   `AgentIdentityRef`，连带 `resolveExecutable(CliTool)` 等报错——**函数类型放宽会
   溢出到所有传入方**，和 Map key 泛型一样不可控。
3. **透传 + 接口 override**：`session_launch_service` 透传给下游 `CliTool` 参数、
   `SupportsPtyTransport`/`CliInstallerService.install` 的 test fake override。

### 71.2 精选「改了不溢出」的 4 个（19 处）

从 29 个里取「改了不引发任何 error」的，再逐个 `analyze` 剔除 2 个溢出源
（`session_launch_service` 透传、`remote_app_data_materializer` 函数类型），最终保留：

| 文件 | 处数 | 用途 |
|---|---|---|
| `utils/ui/app_keys.dart` | 10 | Key 生成，`cli.value` |
| `workspace_cli_config_helpers.dart` | 4 | capability / `.value` |
| `workspace_cli_effort_helpers.dart` | 3 | capability |
| `headless_ai_service.dart` | 2 | capability / `.value` |

`CliTool` 引用 646 → **627（-19）**。

### 71.3 边界结论（关键）

「参数型」不等于「可放宽」：**函数类型参数、Map/Set 泛型、`.agentId` 使用、接口
override 这四类，会让一个看似干净的参数放宽溢出到大量调用方/test**。这正是
「脚本筛 + analyze 兜底」在剩余 627 处收益骤降的原因——不再有「整文件一次翻、
零连锁」的干净簇；剩下的每个文件都要么透传、要么含 `.agentId`/函数类型/泛型、
要么是 §54.4 的 DTO 边界（`CliToolDefinition.id`/`ProviderCapability.catalogCli`
仍是 `CliTool get`、`CliBrandIcon(cli:)`、`Map<CliTool,String>` 路径缓存）。

要继续实质削减，需要的是**产品级决策**（把 `CliTool` 枚举值本身替换为 `AgentId`
常量族、registry 契约 `id`/`catalogCli` 翻 `AgentIdentityRef`、图标映射改 AgentId），
而非再拆机械小批。

### 71.4 验证（实测）

- `flutter analyze` **76 / 0**（保留 4 文件、删 1 个 unused import 后回基线）。
| commit | 内容 |
|---|---|
| `e06a1513c` | `refactor(identity): widen four independent UI/tooling CliTool params` —— 4 文件 |

- 定向 `pages/home_workspace/workspace` + `utils` **+435 全绿**（`ai_generation` 无测试文件）。
- 全量 `/tmp/spec10-47-full-suite.log` **EXIT=0**、`14:13 +12975 ~2`、`[E]`0，一次通过。
- `pubspec.lock` 副作用已恢复、`git diff --check` 干净、worktree clean、`HEAD..main` 攒批不追。

## 72. 端局第十刀：`AgentIdentityRef.agentId` extension 杠杆 + 三散点

日期 2026-11-16。BASE = `9be06fdb8`（10.47）。端局累计 762 → 624。

### 72.1 高杠杆：让 `AgentIdentityRef` 也暴露 `.agentId`

§71 里 55 个 error 的大头是 `.agentId` 残留——它是 `extension CliToolAgentId
on CliTool` 独有的。本批给 `AgentIdentityRef` 补一个**同义** extension：

```dart
extension AgentIdentityRefAgentId on AgentIdentityRef {
  AgentId get agentId => AgentId(value);
}
```

- 对 `CliTool` 接收者，更具体的 `CliToolAgentId` 优先 → 行为完全不变。
- 对放宽后的 `AgentIdentityRef` 参数，`.agentId`（转成 `AgentId` 喂给
  AgentId-keyed 仓库/`capability`）现在可用，**不再需要 `legacyCliOf` 或改 `.agentId` 调用**。
- analyze 76/0 不变（纯新增、等价）。

**效果**：重试 §71 那 23 个被 `.agentId` 挡回的文件，error 从 **55 → 38**（消化 17 个）。

### 72.2 剩余 38 个 error 全是四类结构性溢出（机械放宽的硬边界）

带 extension 后仍报错的，全部落在 §71.3 归纳的四类，脚本无法预判、需专门设计：

| 类型 | 例子 | 处理代价 |
|---|---|---|
| 函数类型 `Function(CliTool)` | `chat_session_wiring`/`launch_factory` 的 `localCliPath`/`loadLocalCredentials`；5 处 `bool Function(CliTool)` test | 改所有传入闭包 |
| Map key / 返回类型 | `Map<CliTool,String>` 路径缓存；`catalogCliForTeam`/`_catalogCli` 返回 `CliTool` | 改 Map 泛型 + 全部构造点 |
| 透传下游 `CliTool` 参数 | `acp_runtime_attach`(7)、`workspace_provisioner`、`chat_cubit` 等 | 逐层连带 |
| 接口/test-fake override | `SessionRepository.createSession`、`CliInstallerService.install`、`SessionConnectPreparationPort.supportsPtyTransport` 的 fake | 连带改 test |

### 72.3 本批实际保留（3 文件 5 处 + extension）

`ai_feature_setting_resolver`(1)、`session_history_context_builder`(2)、
`local_credential_exporter`(2)——这三个带 extension 后 0 连锁。`CliTool` 引用
627 → **624**；加 1 个 extension。

削减数字小，但 **extension 是基础设施级收益**：后续再放宽任何含 `.agentId` 的
函数体都不必再造桥；它是把「`.agentId` 残留」这一类溢出从 4 类里永久消除。

### 72.4 边界结论（更新 §71.3）

机械放宽的三类溢出里，`.agentId` 已由本批 extension 消除。剩余「函数类型 / Map /
接口 override」三类仍会溢出，且它们指向同一根因：**`CliTool` 枚举本身仍是被传递
的值类型**（Map 键、回调签名、DTO 返回）。彻底收敛需把 per-CLI 的 `CliTool.x`
字面量替换为 `AgentId` 常量、`CliToolDefinition.id`/`ProviderCapability.catalogCli`
返回类型翻 `AgentIdentityRef`、`CliBrandIcon`/`Map<CliTool>` 改用 AgentId——即
§49.5 路径 3 的最终主体，属独立大项目。

### 72.5 验证（实测）

- `flutter analyze` **76 / 0**。
| commit | 内容 |
|---|---|
| `03e5dcdcb` | `refactor(identity): add AgentIdentityRef.agentId extension; widen three scattered params` —— 4 文件 |

- 定向 `chat/conversation` + `remote` **+221 全绿**。
- 全量 `/tmp/spec10-48-full-suite.log` **EXIT=0**、`14:01 +12975 ~2`、`[E]`0，一次通过。
- `pubspec.lock` 副作用已恢复、`git diff --check` 干净、worktree clean、`HEAD..main` 攒批不追。

## 73. 端局第十一刀：重构 per-CLI 实现（阶段 0——先放宽 per-CLI 依赖的 helper）

日期 2026-11-16。BASE = `3b4890e9e`（10.48）。用户选定「重构 per-CLI 实现」方向。端局累计 762 → 606。

### 73.1 阶段 A 实测：直接翻 `CliToolDefinition.id` → 50 error，回退

先试最直接的一步：`CliToolDefinition.id`（`CliTool get id;`）→ `AgentIdentityRef`，11 个
per-CLI 的 `CliTool get id => CliTool.xxx` → `AgentIdentityRef get id => const AgentId('xxx')`，
`importForCli` 放宽。`analyze` 报 **50 error**，全部是 `definition.id` 的**UI 消费方连锁**：
`registry.launchable` 的 `d.id` 变成 `AgentIdentityRef`，传给期望 `CliTool` 的
`List<CliTool>`/`Map<CliTool,…>`/`CliBrandIcon(cli:)`（cli_step / unbound_compose_body /
home_workspace_new_team_dialog / workspace_landing_generate_settings_dialog /
team_hub_clone_options_dialog 等）。

**结论**：`CliToolDefinition.id` 的翻转是「per-CLI 重构」的**收官步**（要连带所有 UI
消费方 + 图标映射），不是起手步。故回退，改为**自底向上**：先放宽 per-CLI 实现高频
依赖的 helper，让 per-CLI 的字面量可以先落地。

### 73.2 本批：放宽 2 个 helper + 换 11 处 per-CLI 字面量 + 5 处 `.value`（17 文件、-18）

| 组 | 改动 |
|---|---|
| helper 放宽 | `managedRuntimeEventHookEntries(cli: CliTool)` → `AgentIdentityRef`（内部 `cli.agentId`/`.value`，靠 10.48 的 extension）；`interactiveContextForHeadless(ctx, CliTool cli)` → `AgentIdentityRef`（内部 `cli.agentId`） |
| per-CLI 字面量 | claude/flashskyai/codex/cursor 的 `managedRuntimeEventHookEntries(cli: CliTool.x)` → `const AgentId('x')`；opencode/grok/claude/flashskyai/codex/cursor/codebuddy 的 `interactiveContextForHeadless(ctx, CliTool.x)` → `const AgentId('x')` |
| `.value` | grok/gemini/antigravity/codebuddy 的 `CliTool.x.value` → `const AgentId('x').value` |

`CliTool` 引用 624 → **606（-18）**。**这是 `per-CLI 实现不再硬编码 CliTool` 的第一块**：
per-CLI 的 chat_interaction / headless 路径已用 `AgentId` 表达自己的身份。

### 73.3 per-CLI 重构的分层路线（基于 50-error 实测）

- **阶段 0（本批，DONE）**：放宽 per-CLI 依赖的 helper（runtime_event、headless_context）
  → per-CLI 的 chat/headless 字面量可用 AgentId。
- **阶段 1**：继续放宽 per-CLI 依赖的其余 helper（`provider.dart` 的 `tool:` 目标、
  `session_lifecycle_paths` 等），把 provider capability 内的字面量也换掉。
- **阶段 2**：`ProviderCapability.catalogCli`（`CliTool get catalogCli`）→ `AgentIdentityRef`
  （per-CLI provider 实现返回 AgentId）。
- **阶段 3（收官）**：`CliToolDefinition.id` → AgentIdentityRef + **连带所有 UI 消费方**
  （`registry.launchable`、`CliBrandIcon` 图标映射改按 value/AgentId、`Map<CliTool>` 缓存）。
  这是 50-error 那步，必须与 UI 一起做。

### 73.4 验证（实测）

- `flutter analyze` **76 / 0**（删 5 个 unused `team_config` import 后回基线）。
| commit | 内容 |
|---|---|
| `fd91645d0` | `refactor(identity): relax two per-CLI helpers; use AgentId in per-CLI chat/headless` —— 17 文件 |

- 定向 `test/services/cli` **+1513 全绿**。
- 全量 `/tmp/spec10-49-full-suite.log` **EXIT=0**、`14:0x +12975`、`[E]`0，一次通过。
- `pubspec.lock` 副作用已恢复、`git diff --check` 干净、worktree clean、`HEAD..main` 攒批不追。

## 74. 端局第十二刀：per-CLI provider 字面量批量换 AgentId（阶段 1）

日期 2026-11-16。BASE = `fd91645d0`（10.49）。端局累计 762 → 587。

### 74.1 阶段 1：per-CLI 的 resource/hook 路径字面量

10.45 已把 `sessionMemberHomePreparedForResourceWrites`、`HookSeatContextCompleter.assemble`
放宽到 `AgentIdentityRef`。所以 per-CLI `provider.dart` 里 `tool: CliTool.x` /
`cli: CliTool.x`（传给这两个目标）可直接换 `const AgentId('x')`。

本批对 5 个 per-CLI provider（claude/codex/cursor/flashskyai/opencode）批量替换
**18 处** `tool:/cli: CliTool.x` → `const AgentId('x')`；analyze 兜底抓到 4 处传给
`resolveLaunchEffort(cli: CliTool)`，把该 helper 也放宽到 `AgentIdentityRef`（内部只
`cli.agentId`，靠 10.48 extension）。

- 不碰 `CliTool get catalogCli => CliTool.x`（接口返回，§73 阶段 2 才翻）。
- `CliTool` 引用 606 → **587（-19）**。per-CLI 的 provider/hook/resource 路径已用
  `AgentId` 表达自身身份。

### 74.2 进度（per-CLI 重构 4 阶段）

阶段 0（10.49 runtime_event/headless helper）、阶段 1（本批 provider 字面量）完成。
剩余阶段 2（`ProviderCapability.catalogCli` → AgentIdentityRef）、阶段 3（`CliToolDefinition.id`
+ UI 消费方收官，即 §73.1 的 50-error 那步）。

### 74.3 验证（实测）

- `flutter analyze` **76 / 0**。
| commit | 内容 |
|---|---|
| `34af85503` | `refactor(identity): use AgentId in per-CLI provider paths (stage 1)` —— 6 文件 |

- 定向 `test/services/cli` **+1513 全绿**。
- 全量 `/tmp/spec10-50-full-suite.log` **EXIT=0**、`14:02 +12975`、`[E]`0，一次通过。
- `pubspec.lock` 副作用已恢复、`git diff --check` 干净、worktree clean、`HEAD..main` 攒批不追。

## 75. 端局第十三刀：CliBrandIcon 按 AgentIdentityRef 放宽（UI 收官关键准备）

日期 2026-11-16。BASE = `34af85503`（10.50）。端局累计 762 → 584。

### 75.1 发现：图标映射本来就是按 value 键控

`cli_brand_icon.dart` 的图标表是 `Map<String, IconData>`（按 `AgentId.value` 键控），
`cliBrandIconKey` / `cliToolIconData` 内部都只读 `cli.value`。`CliTool` 只是入口类型。
所以「UI 层无法接受 AgentIdentityRef」这个顾虑不成立——放宽零成本。

### 75.2 改动

把 `CliBrandIcon.cli` 字段、`cliBrandIconKey(cli)`、`cliToolIconData(cli)` 的
`CliTool` → `AgentIdentityRef`。23 个现有 `CliBrandIcon(cli: …)` 调用点传 `CliTool`
仍满足（零改动）。删因此 unused 的 `team_config.dart` import。

`CliTool` 引用 587 → **584（-3）**，但**真正的价值是解锁阶段 3 收官**：`CliToolDefinition.id`
翻成 `AgentIdentityRef` 后，UI 层 `CliBrandIcon(cli: d.id)` 就能直接接收，不再需要把
`d.id` 转回 `CliTool`。§73.1 的 50-error 里「`CliBrandIcon` 类型不符」这一大类由此消除。

### 75.3 验证（实测）

- `flutter analyze` **76 / 0**。
| commit | 内容 |
|---|---|
| `1d55b0ed7` | `refactor(identity): widen CliBrandIcon to AgentIdentityRef (UI endgame prep)` —— 1 文件 |

- 定向 `widgets/cli` + `services/cli` **+1523 全绿**。
- 全量 `/tmp/spec10-51-full-suite.log` **EXIT=0**、`14:0x +12975`、`[E]`0，一次通过。
- `pubspec.lock` 副作用已恢复、`git diff --check` 干净、worktree clean、`HEAD..main` 攒批不追。

## 76. 阶段 3（收官）实测记录：翻 `CliToolDefinition.id` 仍 49 error，留作独立项目

日期 2026-11-16。BASE = `1d55b0ed7`（10.51）。

### 76.1 实测

CliBrandIcon 已放宽（10.51）后，重试阶段 3（`CliToolDefinition.id` +
11 per-CLI 实现 → `AgentIdentityRef`）：`analyze` 报 **49 error**（比最初的 50 只少 1，
因为 CliBrandIcon 那类只占少数）。分布：

| 文件 | error 数 | 根因 |
|---|---|---|
| `pages/onboarding/steps/cli_step.dart` | **16** | `def.id` 变 AgentIdentityRef 后传给本地 `Map<CliTool,…>`（`_detectedPaths`/`_persistDebouncers`）+ `_controllerFor(CliTool)` / `_persistPath(CliTool)` 等一串收 CliTool 的函数，并调用 `prefs.configuredExecutablePath(CliTool)` |
| `cli/registry/launch/cli_launch_arg_assembler.dart` | 3 | 收 CliTool |
| `cli/acp_adapter_discovery.dart` | 3 | 返回 `Iterable<CliTool>` |
| `provider/provider_import_service.dart` | 2 | `importForCli` 内部下游 |
| 其余 15+ 文件 + test | 各 1–2 | `List<CliTool>`/`Map<CliTool>`/元组键/`CliTool` 参数 |

**关键**：cli_step 的 16 error 会继续滚到 `session_preferences_cubit` 的
`Map<CliTool, String>` 路径缓存（29 处 CliTool）——即阶段 3 收官 = cli_step +
session_preferences_cubit + 十余个 UI 文件 + test 的**多文件协同**。

### 76.2 结论：阶段 3 是独立收官项目，本系列停在 584

`CliToolDefinition.id` → AgentIdentityRef 本身不难（接口 + 11 实现），难的是它会把
`registry.launchable` / `definition.id` 的**所有消费方**（onboarding、team-config、
compose、workspace 十余个页面 + `session_preferences_cubit` 缓存）从 `CliTool` 拽到
`AgentIdentityRef`，且这些是「Map/List/元组容器 + 收 CliTool 的 widget 参数」的连锁，
无法用「脚本筛 + analyze 兜底」一批收敛（实测 49 error 分散）。

**本系列在此收于 `CliTool` 引用 584（762 → 584，-178 / 13 刀）**。阶段 3 若要做，应作为
一个独立的收官项目：先放宽 `session_preferences_cubit` 的 `Map<CliTool>` 缓存 + cli_step
的本地 CliTool 集合，再一次性翻 `CliToolDefinition.id` + 其余 UI。本文档的 §73.3 已给出
四阶段路线，阶段 0/1 已完成、阶段 2/3 待做。

### 76.3 验证

- 回退阶段 3 后 `flutter analyze` **76 / 0**、`CliTool` 引用 **584**、worktree clean。
- 分支不 merge / 不 PR；`HEAD..main` 攒批（用户偏好）。

## 77. 端局第十四刀：session_preferences_cubit 全面放宽（阶段 3 子批 1，cubit 缓存）

日期 2026-11-16。BASE = `6d3ff49e0`（10.51 + §76 记录）。端局累计 762 → 555。

### 77.1 阶段 3 收官的第一子批

§76 判定阶段 3（翻 `CliToolDefinition.id`）的 49 error 会滚到 `session_preferences_cubit`
的 `Map<CliTool, String>` 路径缓存。本批先把这块**根**放宽。

### 77.2 改动（1 文件、-29）

`session_preferences_cubit.dart`：
- 13 处 `Map<CliTool, String>` / `Map<(CliTool, CliBinaryKind), String>` → `AgentIdentityRef`
  （构造参数 2、字段 2、内部 Map 2、方法参数 3、静态工厂参数+返回 4）。
- 14 处 `CliTool cli` 方法参数 → `AgentIdentityRef`（`discoveredExecutablePath` /
  `configuredAcpAdapterPath` / `resolveAcpAdapterPath` / `hasKnownCliExecutable` /
  `resolveExecutable([AgentIdentityRef cli = kDefaultCli])` 等）。
- 2 处局部 `<CliTool, String>{}` → `<AgentIdentityRef, String>{}`。

**为什么零连锁**：Dart 泛型协变 —— 传入方传 `Map<CliTool,String>`（如
`{widget.cli: path}`）是 `Map<AgentIdentityRef,String>` 的子类型，**静态兼容**；本类无
「返回 `Map<CliTool>` 的 getter」；方法内部 `map[cli]` / `capability(cli)` 对 AgentIdentityRef↔CliTool
都成立。`CliTool` 引用 584 → **555（-29）**。

### 77.3 效果：为翻 `CliToolDefinition.id` 扫清根障碍

`session_preferences_cubit` 是 cli_step 等页面传 `def.id` 的终点之一（路径缓存）。
放宽它后，阶段 3 的 49 error 中「滚到 cubit 缓存」的部分消除，剩余是 cli_step 本地
`Map<CliTool>` + 十余个 UI 页面的容器/参数。下一子批处理 cli_step。

### 77.4 验证（实测）

- `flutter analyze` **76 / 0**。
| commit | 内容 |
|---|---|
| `c97ca205f` | `refactor(identity): widen session_preferences_cubit CLI-path cache to AgentIdentityRef` —— 1 文件 |

- 定向 `session_preferences_cubit_test` + `session_preferences_test` + `cli_local_discovery_bootstrap_test` **+52 全绿**。
- 全量 `/tmp/spec10-52-full-suite.log` **EXIT=0**、`14:0x +12975`、`[E]`0，一次通过。
- `pubspec.lock` 副作用已恢复、`git diff --check` 干净、worktree clean、`HEAD..main` 攒批不追。

## 78. 端局第十五刀：cli_step 放宽（阶段 3 子批 2）

日期 2026-11-16。BASE = `c97ca205f`（10.52）。端局累计 762 → 544。

### 78.1 关键洞察：放宽 cli_step 不依赖翻 id

阶段 3 报 47 error 后，发现 `CliToolDefinition.id` **不必先翻**：cli_step 自己的
`Map<CliTool,…>` 缓存和 `_controllerFor/_supportsInstall/_installJobKey/_persistPath/_install(CliTool)`
可以**独立**放宽到 `AgentIdentityRef`——因为 `def.id`（仍返回 `CliTool`）是
`AgentIdentityRef` 的**子类型**，传给放宽后的参数完全合法（Dart 协变）。这样 cli_step
无需翻 id、无需碰任何其它文件即可收敛。

### 78.2 改动（1 文件、-11）

`pages/onboarding/steps/cli_step.dart`：3 个 `Map<CliTool,…>`（controllers / debouncers /
detectedPaths）+ 2 处局部 `<CliTool,String>{}` + `_locateRemoteAll()→Map<CliTool,String>` +
5 个 `_*(CliTool)` 方法参数 → `AgentIdentityRef`。`def.id`（CliTool）传入 OK。
删 unused `team_config.dart` import。`CliTool` 引用 555 → **544（-11）**。

### 78.3 验证（实测）

- `flutter analyze` **76 / 0**。
| commit | 内容 |
|---|---|
| `ed0d7b19d` | `refactor(identity): widen cli_step onboarding caches to AgentIdentityRef` —— 1 文件 |

- 定向 `test/pages/onboarding` **+25 全绿**。
- 全量 `/tmp/spec10-53-full-suite.log` **EXIT=0**、`14:0x +12975`、`[E]`0，一次通过。
- `pubspec.lock` 副作用已恢复、`git diff --check` 干净、worktree clean、`HEAD..main` 攒批不追。

## 79. 端局第十六刀：discovery/plugin/compose 散点（阶段 3 子批 3a）

日期 2026-11-16。BASE = `ed0d7b19d`（10.53）。端局累计 762 → 536。

### 79.1 动作

批量尝试放宽 14 个剩余 UI/服务文件，19 error 后回退 7 个有下游 CliTool 依赖的
（`cli_executable_discovery` 的 `locateRemoteClis` 返回 `Map<CliTool>` 会连锁
`app_shell`/`app_settings_wiring` 的函数类型；`home_workspace_new_team_dialog`/
`workspace_landing_generate_settings_dialog`/`ai_features_config_section`/
`team_default_preset_configure_dialog`/`cli_launch_arg_assembler`/
`simple_custom_launch_dialog` 含 `List<CliTool>` 返回/参数与 CliTool 变量）。

保留 5 个放宽后零 error 的：

| 文件 | 改动 |
|---|---|
| `cli_local_discovery_bootstrap.dart` | `locateCli`/`locateAdapters` 函数类型 + `probe(CliTool)` → `AgentIdentityRef`（Map 协变、闭包返回 Map<CliTool> 仍兼容） |
| `acp_adapter_discovery.dart` | `locateLocal()` 返回 `Map<AgentIdentityRef,String>` |
| `unbound_compose_body.dart` | 1 处 cli 参数 |
| `marketplace_shared_store` / `plugin_cli_support` | 1 处 cli 参数 |

`CliTool` 引用 544 → **536（-8）**。

### 79.2 剩余（阶段 3 子批 3b）

`cli_executable_discovery`（`locateRemoteClis` 返回 Map）+ `app_shell`/`app_settings_wiring`
的闭包函数类型是一组；`home_workspace_new_team_dialog` / `workspace_landing_generate_settings_dialog`
/ `team_default_preset_configure_dialog` / `ai_features_config_section` /
`cli_launch_arg_assembler` / `simple_custom_launch_dialog` 的 `List<CliTool>` 容器是另一组。
再之后才翻 `CliToolDefinition.id`（此时 `d.id` 的消费方已基本收 AgentIdentityRef）。

### 79.3 验证（实测）

- `flutter analyze` **76 / 0**（删 5 个 unused import）。
| commit | 内容 |
|---|---|
| `35f24a079` | `refactor(identity): widen discovery/plugin/compose scattered CliTool params` —— 5 文件 |

- 定向 `services/cli` + `services/plugin` + `pages/home_workspace/workspace` **+1783 全绿**。
- 全量 `/tmp/spec10-54-full-suite.log` **EXIT=0**、`14:0x +12975`、`[E]`0，一次通过。
- `pubspec.lock` 副作用已恢复、`git diff --check` 干净、worktree clean、`HEAD..main` 攒批不追。

## 80. 端局第十七刀：remote CLI readiness / discovery / installer 链整链放宽（阶段 3 子批 3b-1）

日期 2026-11-16。BASE = `a9e89103c`（10.54）。端局累计 762 → 504。

### 80.1 一次成片的连通链

`RemoteCliReadiness` 这条链此前被 `CliTool` 贯穿：sealed 结果类、`RemoteCliReadinessService`
的 probe/locate/install 全部参数、`CliExecutableDiscovery` 的 locate 家族、`RemoteCliInstaller`、
`buildRemotePreflightCliInstall`、`CliInstallerService.install`、SSH 侧的
`RemoteCliPathsLocator`/`RemoteCliPathHandler` typedef、`RemoteCliPathCache.save`，
以及消费它的 `CliReadinessCard` 字段与 readiness banner 的 `_installAdapter`。

全部内部只做 `cli.value`、`capability<T>(cli)`、`cliPathOverride(target.id, cli.value)`
和 registry 元数据查询，没有 enum 特有操作——**一次整链放宽、零行为变化**。

### 80.2 改动（10 lib + 6 test 文件）

| 组 | 文件 | 改动 |
|---|---|---|
| discovery | `cli_executable_discovery.dart` | `_local/_remoteDiscoverable` → `Iterable<AgentIdentityRef>`；`locateLocal`/`locateRemote` 返回 `Map<AgentIdentityRef,String>`；`locateLocalCli`/`_locateLocalCli`/`locateRemoteCli` 参数 |
| app 接线 | `app_shell.dart` | `locateRemoteClis` 闭包返回 `Future<Map<AgentIdentityRef,String>>` |
| SSH 缓存 | `ssh_profile_cubit.dart`、`remote_cli_path_cache.dart` | 两个 typedef（locator/handler）+ `save()` 形参 |
| readiness | `remote_cli_readiness.dart` | sealed 结果类 `cli` 字段 + 12 处 probe/locate/install 参数 |
| installer | `remote_cli_installer.dart`、`remote_preflight_cli_install.dart`、`cli_installer_service.dart` | 异常 `cli` 字段、`locate`/`ensure`/`build*`/`install` 形参 |
| UI 消费 | `cli_readiness_card.dart`、`local_cli_readiness_banner.dart` | 卡片 `cli` 字段 + `_installAdapter(cli)` |
| test | 6 个测试文件 | probe/install fake 的 override、`onProbe` 回调、`Map`/`capturedCli` 类型；断言改用 `AgentId('claude')`（`AgentId` 与 `CliTool` 的 `==` 不互通，故显式换常量） |

`CliTool` 引用 536 → **504（-32）**，端局累计 **762 → 504（-258 / 17 刀）**。

### 80.3 同时实测并回退：6 个共享 compose 下拉的页面

`home_workspace_new_team_dialog` / `workspace_landing_generate_settings_dialog` /
`team_default_preset_configure_dialog` / `ai_features_config_section` /
`cli_launch_arg_assembler` / `simple_custom_launch_dialog` 一次性放宽后报 19 error：
它们都汇聚到共享组件 `CliLaunchCustomFields`（`catalogCli: CliTool` + `TpSelect<CliTool>`
+ `onCliChanged: ValueChanged<CliTool>`）、`LaunchFourTuplePicker`（`List<CliTool>` +
`CliTool.decode(value)`）、`SimpleLaunchFourTuple.cli`。这些组件把下拉字符串
`CliTool.decode(value)` 解回枚举，**具有 enum 语义**，不是纯查询。已整体回退。

**结论**：下一切片是「共享 compose 下拉去 CliTool 化」——把 `CliLaunchCustomFields` /
`LaunchFourTuplePicker` 的下拉值改成 `AgentIdentityRef` + 一个 identity 解析器
（`registry.tryGet(ref)` 或 `legacyCliOf` 只在需要 `CliToolDefinition` 时用），
之后这 6 个页面即可一次收口。

### 80.4 验证

- `flutter analyze` **76 / 0**（删 7 个变 unused 的 import）。
- 定向（7 组目录/文件，1m59s）首轮 **1633 例、3 处失败**，全部是断言里的
  `AgentId('claude')` 与运行时实际键 `CliTool.claude` 不相等——**放宽 Map 的静态 key
  类型不会转换已有的运行时 key**（locator 返回的 Map 仍以 `CliTool` 实例为键）。
  把断言恢复为 `CliTool.claude` 后两文件 +26 全绿。这条对后续「翻 id」很重要：
  静态 `AgentIdentityRef` 与运行期 `CliTool` 混用的 Map 比较必须按实际键写断言。
| commit | 内容 |
|---|---|
| `eb807064b` | `refactor(identity): widen the remote CLI readiness/discovery/installer chain` —— 10 lib + 6 test |

- 全量 `/tmp/spec10-55-full-suite.log` **EXIT=0**、`10:16 +12975 ~2: All tests passed!`、`[E]`0。
- 环境插曲：首轮定向在 `flutter test` 隐式 `pub get` 时 `pub.dev` TLS 失败
  （本机走代理、仓库 lock 用的是 `pub.flutter-io.cn`）；`dart pub get --offline`
  重建 `.dart_tool/package_config.json` 后恢复（`pubspec.lock` 的镜像 URL 差异已
  `git checkout --` 丢弃，不入库）。
- `HEAD..main` 攒批不追、分支不 merge / 不 PR。

## 81. 端局收官：共享 compose 下拉去 CliTool 化 + CliToolDefinition.id 翻 AgentIdentityRef

日期 2026-11-16。BASE = `19e6a8174`（10.55）。端局累计 762 → 408。

### 81.1 为什么这一步之前做不动

§80.3 实测 6 个对话框一次放宽报 19 error：它们都经过三个**带 enum 语义**的共享组件——
`CliLaunchCustomFields`（`CliTool.decode(value)`、`TpSelect<CliTool>`）、
`LaunchFourTuplePicker`（`List<CliTool>` + `CliTool.decode`）、`SimpleLaunchFourTuple.cli`。
所以顺序必须是：先把这三个组件的**数据类型**改成 `AgentIdentityRef`（下拉值仍用字符串，
id 由 registry 解析），再放宽 6 个对话框，最后翻 `CliToolDefinition.id`。

### 81.2 四个阶段（一次性完成）

| 阶段 | 改动 |
|---|---|
| A 前置 | `CliLaunchCapabilityException.cli`（诊断 DTO）；`cliDropdownRow` + `cliDropdownItemBuilder` 返回 `Widget Function(BuildContext, AgentIdentityRef)`（参数变宽对现有调用方向安全）；`teamShowsEffortPicker(cli:)`；`ProviderModelPickerField.cli` / `CliEffortPickerField.cli` |
| B 表单组件 | `CliLaunchCustomFields` 的 `catalogCli` / `cliItems` / `onCliChanged` + 两个 `TpSelect` 泛型；`launch_profile_cubit` 7 个参数（`addTeam`/`addClonedTeam`/`setTeamActivePreset`/`updateTeamCustomLaunch`/`setMemberActivePreset`/`_teamCliAllowed`）；`ai_features_config_section` / `team_default_preset_configure_dialog` / `simple_custom_launch_dialog` 三个消费方 |
| C 级联目录 | `CascadeSelection.cli`、`ComposeCascadeCliGroup.cli`、`CascadeCatalogListenable.attach`、`resolveComposeCascadeCliGroups` 的 `providersByCli`/`cliItems`、`refreshComposeCascadeCatalog(cli:)`、`simpleLaunchChipLabel(cli:)`、`_PresetCliMenuIcon.cli`、`SimpleLaunchFourTuple.cli`、`buildComposeModelCascadeMenuSpecs` 的 `onModelsOpened`/`modelLabel`/`modelTooltip` 回调；`LaunchFourTuplePicker.cliItems`；`tupleFromCascadeSelection` 去掉 `legacyCliOf`（直接用 `preset.cli`）；`launchDraftSelectingCustom(cli:)`；`workspace_landing_generate_settings_dialog`（`_nativeCli`/`_PoolRow.cli`/`List` items/`TpSelect`）；`home_workspace_new_team_dialog`（record `cli`/`_cli`/`_providerCatalogCli`/`ValueChanged`/`TpCompactSelect`）；`cli_launch_arg_assembler` |
| D 契约翻转 | **`CliToolDefinition.id` → `AgentIdentityRef`** + 11 个 per-CLI 实现（9 个 `const AgentId('x')`、qoder 用 `_flavor.cli` 自身）；`importForCli` / `applySnapshot` / `ProviderImportResult.cli`；`AcpAdapterDiscovery` 的本地/远程 `located` map；`team_hub_clone_options_dialog`（`TeamHubCloneOptions.cli`）+ `TeamHubCubit.clone`/`TeamCloneService.clone`/`ClonedTeamCreator`/`TeamLandingSelection.resolveHub`/`TeamLandingCloner` |

`CliTool` 引用 504 → **408（-96）**——端局单批最大，超过 10.42 的 -29 与 10.46 的 -41 之和。
端局累计 **762 → 408（-354 / 18 刀，砍掉 46%）**。

### 81.3 安全性：registry 是 value-keyed，翻转 `id` 不改变查找

`CliToolRegistry` 的存储与查找全部按 `id.value`：

```dart
final _definitions = <String, CliToolDefinition>{};
CliToolDefinition? tryGet(AgentIdentityRef id) => _definitions[id.value];
T? capability<T extends CliCapability>(AgentIdentityRef id) => _definitions[id.value]?.…
```

所以 `id` 从 `CliTool.claude` 变成 `const AgentId('claude')` 不改变任何 `tryGet`/`capability`/
`providersOf` 的结果。另外专门检查了**分析器抓不到的静默语义变化**：

- `grep '\.id == CliTool\.'` / `CliTool.x == ….id` / `switch (….id)` —— **0 处**。
  若存在，`AgentId('x') == CliTool.x` 为 false 会静默改变行为；确认没有这种情况。
- **但 `Set.contains` 是分析器抓不到的静默陷阱**：`Set<CliTool>.contains(AgentId('claude'))`
  静态合法（`contains(Object?)`），运行时因 `hashCode` 不同恒为 false。首轮定向失败的
  1179 例全部来自 `built_in_cli_tools` 的两个注册期断言（`allowed.every(nativeIds.contains)`
  / `presetIds.contains`）——`allowed` 是 `Set<CliTool>`、`nativeIds` 变成 `Set<AgentId>`
  后断言恒失败，`CliToolRegistry.builtIn()` 直接抛 `StateError`，波及所有用它的测试。
  修复：这两个断言与 `launch_four_tuple_picker` 的 `allowedClis.contains(legacyCliOf(...))`
  全部改成**按 `value` 比较**（`Set<String>`）。

- **同一类问题的第二个实例：`SessionPreferencesCubit` 的路径/版本缓存**。10.52 把它们的
  静态类型放宽成 `Map<AgentIdentityRef, String>`，但运行时 key 由注入方决定（测试注入
  `CliTool`、启动发现注入 `AgentId`）；`CliReadinessCard` 用 `AgentId` 查询 `CliTool` 键的
  map 时静默 miss，导致 `cli_config_section_test` 16 例把「已安装」判成「未安装」而渲染
  Install 按钮。本批把 4 个内部 map 改为**按 `String`（`cli.value`）键控**：
  `_locatedExecutables` / `_locatedAcpAdapters` / `_installedVersions` / `_latestVersions`
  （tuple key 变为 `(String, CliBinaryKind)`），对外的 `Map<AgentIdentityRef,…>` 参数/返回
  不变。这符合 `AgentId` 文档「Keyed lookups use value, never the runtime type」。

- 测试侧：11 个文件的期望值从 `CliTool.x` 改为 `const AgentId('x')`（异常 `cli` 字段、
  `launchable.map(id)` 断言、id 列表 `unorderedEquals`、native/launchable 集合、发现结果
  map 的下标、`SimpleLaunchFourTuple.cli`、`TeamHubCloneOptions.cli`）。

- **读取侧统一兜底**：新增

  ```dart
  extension AgentIdentityMapLookup<V> on Map<AgentIdentityRef, V> {
    V? lookupByValue(AgentIdentityRef cli) { … 按 entry.key.value 比较 … }
  }
  ```

  用于「发现缓存由 `AgentId` 键构建、调用方仍持 `CliTool`」的读取点
  （`RemoteCliReadinessService._locateAdapterWithRun`、readiness banner 的 adapter 定位）。
  之后的铁律：**身份 map 的写入/读取都按 `value`，不要依赖运行时 key 类型**。

### 81.4 验证

| commit | 内容 |
|---|---|
| `bf1ea6393` | `refactor(identity): widen compose catalog and flip CliToolDefinition.id` —— 38 lib + 23 test |

- 全量 `/tmp/spec10-56-full-suite2.log` **EXIT=0**、`10:11 +12975 ~2: All tests passed!`、`[E]`0
  （首轮 12 例失败全部是 identity map 的运行时 key 与期望值类型不一致，修复后重跑一次通过；
  其中 `built_in_cli_tools` 的注册期断言会让 `CliToolRegistry.builtIn()` 直接抛错，一次波及 1179 例）。
- `flutter analyze` **76 / 0**（15 个因放宽变 unused 的 import 已精确删除）。
- 定向（cli / team / provider / cubits / compose / team_hub / team_config / config /
  onboarding / workspace）见交付汇报。
- `HEAD..main` 攒批不追、分支不 merge / 不 PR。

### 81.5 剩余（下一阶段）

408 处主要是：`CliTool` 枚举自身定义与 `values`/`decode`（保留：它仍是「可枚举的内置 CLI」的
表达）、session/team 持久化模型（`TeamProfile.cli` 等已是 `AgentId`，但 `Map<CliTool,…>` 兼容
路径仍在）、per-CLI capability 内部少量字面量、以及 `ProviderCapability.catalogCli`
（per-CLI provider 自报目录 CLI，仍是 `CliTool get`）。这些不再是"脚本筛 + analyze"能推进的
点，而是按产品需要逐个决策（例如 `CliTool` 是否最终删除）。

## 82. 端局第十九刀：ACP 会话/创建链 + 聊天宿主身份面

日期 2026-11-16。BASE = `19a0498e4`（10.56）。端局累计 762 → 357。

### 82.1 成片范围

`CliToolDefinition.id` 翻转后，ACP 聊天与 session 创建链上的 `CliTool` 参数成为下一个
「整块可翻」的层：它们都从 `session.cli`（已是 `AgentId`）或 registry id 派生，
下游只做 capability 查询、`.value` 路径拼接、字符串映射。

| 层 | 改动 |
|---|---|
| ACP attach | `acp_runtime_attach.dart` 13 个内部 `CliTool cli` → `AgentIdentityRef`；`attachAcpRuntime` 删掉 `legacyCliOf(session.cli!)` 桥，直接用 `session.cli!` |
| ACP spawn/strings | `productionAcpSpawner(tool:)`、`AcpChatRuntimeCubit.tool` 字段、`composeRuntimeExtraMcpServers(cli:)`；`acpAdapterPathResolverFor` 与其 `localResolver`、`SessionLaunchHost.discoveredAcpAdapterPath`、`ChatCubit` 的 3 处同名类型 |
| 接口族 | `AgentStatusSeatLookupPort.registerSeat`（port + impl + `_SeatRecord.cli` + 2 个 test fake/记录类型）；`RemoteMemberBusSetup.mountAndBindMixed`（2 个声明 + test fake）；`acpChatStrings`（host getter + chat_cubit 3 处 + app_shell 闭包） |
| UI 组合 | `acp_compose_permission.dart` 全部 `cli`/`launchCli` 参数 + `landingAcpPolicyCli` 返回 `AgentIdentityRef?`，删除两处 `legacyCliOf`；`workspace_session_actions.dart` 6 个 `CliTool? cli` 参数 |
| 会话创建 | `SessionCreateRequest.cli`、`ChatCubit.createSession(cli:)`、`SessionDataStore.createSession(cli:)`、`SessionPersistParams.cli`、`buildProvisionalSession(cli:)`、`SessionRepository.createSession(cli:)` + 3 个 test fake |

`CliTool` 引用 408 → **357（-51）**。端局累计 **762 → 357（-405 / 19 刀，砍掉 53%）**。

### 82.2 一处必须显式改的静默比较

`app_shell` 的 `acpChatStringsResolver` 在参数放宽后从 `CliTool` 变成 `AgentIdentityRef`，
原来的 `tool == CliTool.codex` 会恒为 false（`AgentId.==` 只认 `AgentId`）——已改为
`tool.value == CliTool.codex.value`。这是「放宽参数前先查函数体里的 `== CliTool.x`」的
固定动作；本批其余比较点（`qoder_flavor.isCn`、`session_usage`/`usage_filter_bar` 的
`state.cli == CliTool.cursor.agentId`）经核查两侧同为 enum/AgentId，无需改。

### 82.3 验证

| commit | 内容 |
|---|---|
| `1b76b0d95` | `refactor(identity): widen the ACP attach and session-create chains` —— 18 lib + 5 test |

- `flutter analyze` **76 / 0**（4 个变 unused 的 import 已精确删除）。
- 定向 `services/chat` + `cubits` + `pages/home_workspace/workspace` +
  `services/agent_status` + `services/cli` **+4842 全绿**。
- 全量首轮 1 例失败：`chat_cubit_rewind_fork_fix_test` 的「personal PTY stop … waits
  until it exits」时序断言（expected 1 / actual 0），单跑该文件 +12 全绿 → 判定并发 flake；
  重跑 `/tmp/spec10-57-full-suite-rerun.log` **EXIT=0**、`15:04 +12975 ~2: All tests passed!`、`[E]`0。
- `pubspec.lock` 副作用已恢复、`git diff --check` 干净。
- `HEAD..main` 攒批不追、worktree clean、分支不 merge / 不 PR。

## 83. 端局第二十刀：session 成员 CLI 锁 + rewind/fork 端口

日期 2026-11-16。BASE = `90d22bf8e`（10.57）。端局累计 762 → 332。

### 83.1 范围

`Map<String, CliTool> memberClis` 是 session 创建时按 **roster type id** 锁定的 CLI
（`memberClis[type.id]!.agentId`）。它贯穿 plan / coordinator / data store / repository /
catalog，值只被读 `.agentId`。`ptyCliFor`/`rewindCliFor` 是 rewind 侧的两个 host 端口，
返回值只用于 `policy.evaluate(cli:)`（已是 `AgentIdentityRef`）与 fork 请求。

| 组 | 改动 |
|---|---|
| memberClis | `session_member_cli_locks`（返回 + 累积 map）、`team_session_member_plan`、`session_repository.createSession`、`session_data_store`（3 处）、`workspace_catalog`、`chat_cubit`（2 处 + `const <String,CliTool>{}`）→ `Map<String, AgentIdentityRef>`；4 个 test fake 同步 |
| rewind 端口 | `SeatPtyCheckpointTracker.ptyCliFor` / `ptyNativeSessionId`、`SeatRewindController.rewindCliFor` → `AgentIdentityRef`；`ChatCubit._cliForPtySeat` / `ptyCliFor` / `_cliForRewindSeat` / `rewindCliFor` 返回类型与 `ptyNativeSessionId` 参数 |
| fork | `ForkSessionCreator.createPersonal(cli:)`、`RewindForkService.fork(cli:)`（+ `_CubitForkSessionCreator` 实现、1 个 test fake） |

`CliTool` 引用 357 → **332（-25）**。端局累计 **762 → 332（-430 / 20 刀，砍掉 56%）**。

### 83.2 验证

- `flutter analyze` **76 / 0**（3 个变 unused 的 import + 1 个 `unused_shown_name` 已清理）。
| commit | 内容 |
|---|---|
| `99b7c02b8` | `refactor(identity): widen session member CLI locks and rewind/fork ports` —— 10 lib + 5 test |

- 定向 `services/chat` + `cubits` + `services/catalog` + `pages/home_workspace/workspace`
  **+3280 全绿**。
- 全量 `/tmp/spec10-58-full-suite.log` **EXIT=0**、`15:05 +12975 ~2: All tests passed!`、`[E]`0，一次通过。
- `pubspec.lock` 副作用已恢复、`git diff --check` 干净、worktree clean、`HEAD..main` 攒批不追。

### 83.3 实测并暂缓：member/preset CLI 解析返回类型

尝试把 `SessionMemberCliResolver.resolve`、`preset_resolver` 的
`memberLaunchCli` / `sessionMemberLaunchCli` / `stagedMemberLaunchCli` /
`cliForPresetId` 返回类型改成 `AgentIdentityRef`（并删 `legacyCliOf` 桥）：
`flutter analyze` 报 **35 error / 15 文件**——`session_tab_cli.resolveSessionTabCli`、
`session_chat_view/session_chat_compose_section._lockedCli`、
`agent_permission_attention_banner._resolveSeatCli`、`team_config_helpers.memberAgentPresetCli`、
`chat_session_shell_factory.cliForMember`、`tab_member_pty_delivery._memberCli`、
`session_lifecycle_service._memberLaunchCli`、`ResolvedLaunchMembers.cli` 的返回类型，
以及 `session_shell_connector`(9)、`local_binary_requirements`(3)、
`remote_cli_requirements`(3)、`session_launch_service`(3)、`member_config_inspector`(2)、
`workspace_landing_launch_gate`、`terminal_session`、几处 `CliTool?` 闭包。

已整体回退（保持 332 干净）。这是下一刀的范围：**member/preset CLI 解析层**，
需要连带这些 UI/launch 的 getter 与 requirement DTO；预计 -25~-35，属中等批次。

## 84. 端局第二十一刀：binary requirement DTO + usage 比较（自底向上第一小步）

日期 2026-11-16。BASE = `64052ebc3`（10.58）。端局累计 762 → 324。

### 84.1 为什么先做这一层

§83.3 记录的「member/preset CLI 解析返回类型」是跨 15 文件的连锁。按 §70.3 的教训
**自底向上**：先翻「需求 DTO / 叶子判定」这一层，等上层解析放宽时它们已经就绪。

| 文件 | 改动 |
|---|---|
| `local_binary_requirements.dart` | `LocalBinaryRequirement.cli` 字段 + builder 参数 |
| `remote_cli_requirements.dart` | `RemoteCliRequirement.cli` 字段、`cliUsesSeparateAcpAdapter(cli)`、builder 参数 |
| `workspace_landing_launch_gate.dart` | `typedef LocalBinaryKnown = bool Function(AgentIdentityRef cli, CliBinaryKind kind)`（provider 闭包里的 `prefs.hasKnown*` 早已收 AgentIdentityRef） |
| `session_usage_cubit` / `usage_filter_bar` | `state.cli == CliTool.cursor.agentId` → `state.cli == const AgentId('cursor')`（等价，均为 `AgentId('cursor')`） |

`CliTool` 引用 332 → **324（-8）**。端局累计 **762 → 324（-438 / 21 刀，砍掉 57%）**。

### 84.2 验证

- `flutter analyze` **76 / 0**（2 个 unused import 已删）。
| commit | 内容 |
|---|---|
| `5633e9eda` | `refactor(identity): widen binary requirement DTOs and readiness gate callback` —— 5 lib |

- 定向 `services/remote` + `services/chat/launch` + `pages/usage` +
  `pages/home_workspace/workspace` + `cubits` **+2216 全绿**。
- 全量 `/tmp/spec10-59-full-suite-rerun2.log` **EXIT=0**、`15:04 +12975 ~2: All tests passed!`、`[E]`0。
  前两次全量各遇到 1 个与本次改动无关的环境 flake：首轮 `session_working_spinner_test` 加载
  失败（Shell subprocess error），次轮 `embedded_ssh_server_test` 端口 49556 被占
  （Address already in use）；两者单跑均全绿，第三轮一次通过。
- `pubspec.lock` 副作用已恢复、`git diff --check` 干净、worktree clean、`HEAD..main` 攒批不追。

### 84.3 下一小步（自底向上第二层）

`session_shell_connector`（9 个 `cli:` 参数）+ `session_launch_service` 的
`ResolvedLaunchMembers` 消费点 → 再翻 UI getter（`session_tab_cli`/`_lockedCli`/
`_resolveSeatCli`/`memberAgentPresetCli`）→ 最后才是 resolver/preset 的返回类型。
顺序反了就会像 §83.3 那样一次冒出 35+ error。

## 85. 端局第二十二刀：member/preset CLI 解析层（自底向上，整层翻完）

日期 2026-11-16。BASE = `f1d3a8b6c`（10.84）。端局累计 762 → 260。

### 85.1 顺序：先宽下层，再宽上层

按 §84.3 的次序，先把「会接收 AgentIdentityRef 的参数」全部就位，最后才翻
`SessionMemberCliResolver.resolve` / `preset_resolver` 的返回类型——这样同一批
在 §83.3 是 **35 error**，按序后收敛为 19，再逐个修完：

| 层 | 文件 |
|---|---|
| 连接/启动 | `session_shell_connector`（4 参数）、`shell_launch_typedefs.CliExecutableResolver`、`chat_session_shell_factory`（`executableFor`/`_resolveExecutableFor`/`newSession`/`_startupDeadlineFor`/`cliForMember`）、`session_launch_service`（`supportsPtyTransport`、`ResolvedLaunchMembers.cli`、`_discardIdleShellIfMismatched`） |
| 运行时 | `tab_session_runtime_coordinator`/`tab_session_idle_watch` 的 `memberCli` 回调、`tab_member_pty_delivery._memberCli`、`session_lifecycle_service`（`_memberLaunchCli`/`_resolveResume`/`CliExecutableResolver` 字段）、`session_persistence_writer`、`session_preset_follow_sync`、`session_continue_overrides_controller` |
| 需求/DTO | `TerminalObservationSeat.cli`、`TerminalObservationAttach.cli`、`AcpUnsupportedTargetLaunchBlock.cli`、`MemberConfigContext.cli`、`MemberConfigDetail.cli`、`SessionRepository`/`WorkspaceCatalog.ensureMemberBinding`、`workbench_tab_projection`/`TabInfo`/tab chip 的 `cli` |
| 解析层 | `SessionMemberCliResolver.resolve`（返回 + `cliForMember` 回调）、`preset_resolver` 的 `memberLaunchCli`/`sessionMemberLaunchCli`/`stagedMemberLaunchCli`/`cliForPresetId`/`presetsForCli`（删 4 处 `legacyCliOf` 桥） |
| UI getter | `session_tab_cli.resolveSessionTabCli`、`session_chat_view`/`session_chat_compose_section._lockedCli`、`agent_permission_attention_banner._resolveSeatCli`/`_withStrings(seatCli:)`、`team_config_helpers.memberAgentPresetCli`/`supportsPreset`、`MemberAgentPresetField.cli`、`_CascadeCatalogLive.cli`、`unbound_compose_body._cliForDraft` |

`CliTool` 引用 324 → **260（-64）**。端局累计 **762 → 260（-502 / 22 刀，砍掉 66%）**。

### 85.2 测试侧

9 个测试文件更新。两类断言分开处理：

- **运行时值确实变成 `AgentId` 的**（`session_member_cli_locks`、`preset_resolver.cliForPresetId`、
  `MemberConfigDetail.cli`、chrome 的 `sessionMemberLaunchCli` 结果）→ 期望写成 `const AgentId('x')`。
- **运行时值随输入而异的**（`session_tab_cli`、launch gate 的 `missing.cli`、
  `session_member_cli_resolver`、`launch_command_builder` 的异常 `cli`）→ 一律比较
  `.value`，避免绑定到某一种运行时类型。

另修 2 处**静默比较**：`team_config_agent_preset_visibility_test` 的 fake
`supports(cli) => cli == CliTool.x` 与 `chat_cubit_test` 的
`cli == CliTool.claude ? …` 闭包——参数已是 `AgentIdentityRef`，均改成 `.value` 比较。

### 85.3 验证

- `flutter analyze` **76 / 0**（13 个变 unused 的 import 已删）。
| commit | 内容 |
|---|---|
| `734a27f32` | `refactor(identity): widen the member/preset CLI resolution layer` —— 34 lib + 13 test |

- 定向 `services/chat` + `cubits` + `pages/chat` + `pages/team_config` +
  `pages/home_workspace/workspace` + `pages/workbench` + `services/terminal` +
  `services/cli` + `widgets/cli` **+5200 全绿**（首轮 21 例失败全是 identity 断言/2 处
  静默 `== CliTool`，修完后逐文件通过）。
- 全量 `/tmp/spec10-60-full-suite3.log` **EXIT=0**、`15:05 +12975 ~2: All tests passed!`、`[E]`0。
  首轮因 `pubspec.lock` 恢复后 `flutter test` 隐式 `pub get` 撞 `pub.dev` TLS（EXIT=69），
  `dart pub get --offline` 重建后恢复；第二轮剩 2 个 `remote_cli_requirements*` 断言，
  改成 `.value` 比较后第三轮一次通过。
- `pubspec.lock` 副作用已恢复、`git diff --check` 干净、worktree clean、`HEAD..main` 攒批不追。

## 86. 端局第二十三刀：preset 编辑下拉去 `CliTool.decode` + bootstrap 字面量

日期 2026-11-16。BASE = `dcd994395`（10.85）。端局累计 762 → 233。

### 86.1 两个 UI 下拉

`default_preset_step` 与 `cli_preset_edit_dialog` 的下拉是 `TpSelect<String>` /
`TpCompactSelect<String>`，选中值用 `CliTool.decode(value)` 解回枚举。改为
`AgentId(value)` 并把 `_cli` / `lockCli` / `_providersForCli` / `_selectProviderForCli`
统一成 `AgentIdentityRef`——`registry.tryGet`、`CliBrandIcon`、`cliDropdownRow`、
`providersFor(cli.agentId)` 都已收 `AgentIdentityRef`。`cli_preset_edit_dialog`
初始化删掉 `legacyCliOf(p.cli)`（直接 `p.cli`）。

连带宽度：`CliPresetsCubit.addPreset/updatePreset(cli:)`、
`openCliPresetProviderConfig(cli:)` 与其内部 `_selectProviderCli`。

### 86.2 bootstrap 的 `.value` 字面量

`cli_bootstrap_wiring` 的 11 处 `CliTool.x.value` 是两类纯字符串：
`CliBootstrap` 的 map key 与 `resolveExecutable` 参数。

- key：`CliTool.claude.value:` → `'claude':`（qoderCn → `'qoder-cn'`）
- 参数：`resolveExecutable(CliTool.codex)` → `resolveExecutable(const AgentId('codex'))`

这与 `AgentId` 的「no constants for concrete agents」一致：内置 id 就是字符串。

`CliTool` 引用 260 → **233（-27）**。端局累计 **762 → 233（-529 / 23 刀，砍掉 69%）**。

### 86.3 验证

- `flutter analyze` **76 / 0**（2 个 unused import 已删）。
| commit | 内容 |
|---|---|
| `d6ce3263a` | `refactor(identity): drop CliTool.decode from preset dropdowns; stringify bootstrap ids` —— 5 lib |

- 定向 `app` + `cubits` + `pages/onboarding` + `pages/home_workspace/workspace/config` +
  `services/cli` **+3102 全绿**。
- 全量 `/tmp/spec10-61-full-suite.log` **EXIT=0**、`15:10 +12975 ~2: All tests passed!`、`[E]`0，一次通过。
- `pubspec.lock` 副作用已恢复、`git diff --check` 干净、worktree clean、`HEAD..main` 攒批不追。

## 87. 端局第二十四刀：删除 `CliTool` 枚举（收官）

日期 2026-11-17。BASE = `772c919fd`（10.86）。端局累计 233 → **0**。

### 87.1 删掉的东西

| 删除 | 去处 |
|---|---|
| `enum CliTool`（`models/team_config.dart`，11 个成员） | `AgentId` 值类型 + `builtInAgentIds` |
| `kDefaultCli` | `kDefaultAgentId`（`models/agent_identity.dart`，早已存在） |
| `CliTool.decode/tryParse/parse` | `decodeRegisteredAgentId` / `tryDecodeAgentId` / `decodeAgentId` |
| `CliToolAgentId.agentId`、`cliToolOf`、`legacyCliOf` 三个迁移桥 | 直接传 `AgentIdentityRef` |
| `services/cli/registry/cli_tool_id.dart`（只剩 `show CliTool` 的转出） | 无人引用，删除 |
| `models/app_provider_config.dart` 的 `export ... show CliTool` | 同上 |

保留 `kLegacyAgentIdAliases`（`qodercn` / `qoder_cn` → `qoder-cn`）：它是持久化兼容，
与枚举无关。

### 87.2 四个只在删除后才暴露的语义坑

1. **`.name` ≠ `.value`**。枚举时代 `CliTool.qoderCn.name == 'qoderCn'`，而 id 是
   `'qoder-cn'`。凡是用 `.name` 当 id 的断言，改成 `.value`；凡是真的要枚举名的地方
   （`cli_test_profile` 的 switch）改成 `switch (tool.value)` 并保留同一张映射表。
2. **`CliTool.tryParse` 比 `tryDecodeAgentId` 严**。前者只认 11 个内置值，后者只校验
   字符集（`^[a-z0-9_-]+$`）。凡是「这个字符串是不是一个真实 CLI」的地方——安装任务
   `supports()`、`remote_cli_path_cache` 的缓存过滤、`member_config_inspector` 的目录
   名、`marketplace_shared_store` 的配置根、ACP adapter 路径发现——必须换成新加的
   `isBuiltInAgentId()`，否则未知 id 会被当成合法 agent 静默放行。首轮全量把这条打出来
   2 个失败（`cli_install_job_runner_test`、`remote_cli_path_cache_test`）。
3. **`AgentId` 重写了 `==`/`hashCode`，不能做 const map 的键**。枚举值可以，
   `AgentId` 不行（`const_map_key_not_primitive_equality`）。测试里 188 处
   `const {CliTool.x: ...}` 迁移后必须去掉 `const`（`final` 或裸字面量）。
4. **`legacyCliOf(x)` 是恒等转换**。删桥后 `x == null ? null : legacyCliOf(x)` 退化成
   `x == null ? null : x`，Dart 会报 `prefer_null_aware_operators` / `dead_null_aware`。
   全部收敛为 `x` 或 `x?.p`（12 处）。

### 87.3 迁移方式

- `lib/`：89 个文件按 87.2 的规则脚本改写（字面量 → `const AgentId('x')`、
  `values` → `builtInAgentIds`、类型位 → `AgentIdentityRef`），`flutter analyze` 逐轮收敛。
  机械改写只产生 18 个语法/类型错误，全部手改。
- `test/`：356 个文件同一套脚本；剩余 26 个错误拆成 3 组交给子 agent 并行处理
  （`test/models`、`test/services`、`test/cubits+widgets+integration`），各自
  `dart analyze` + 定向跑测后汇总。
- `agent_identity_test` / `team_config_cli_tool_test` 里只测已删桥的用例删除，其余
  改测 `tryDecodeAgentId` / `decodeAgentId` / `decodeRegisteredAgentId` 的现行为。

### 87.4 验证

- `flutter analyze --no-fatal-infos --no-fatal-warnings` → **70 / 0**（低于 76 基线；
  删掉的 `unused_import` / `unnecessary_const` 已清理，新加 0 diagnostics）。
- `flutter analyze` 对 `lib` 与 `test` 均 0 error；`grep -rn '\bCliTool\b' lib test` → **0**。
- 全量 `run_tests.dart` → **`13:23 +12968 ~2: All tests passed!`**、`[E]` 0。
  12968 = 12975 − 7（删掉的 7 个只测已删桥的用例）。
- `pubspec.lock` 副作用已恢复、`git diff --check` 干净、worktree clean、`HEAD..main` 攒批不追。

| commit | 内容 |
|---|---|
| `d4b6c2295` | `refactor(identity): delete the CliTool enum; AgentId is the only identity` —— 171 lib + 378 test |

## 88. 合并 main（收尾）

日期 2026-11-17。BASE = `5556db7e8`（10.87）。`HEAD..main` 9 → **0**。

### 88.1 带进来的东西

main 的 9 个提交：preview.8、plugin marketplace 自动采纳、codex 远端插件目录
共享、compose draft 持久化容错、Client Build Verify 修复、`flutter_alacritty`
子模块（Gradle 9 exec）等。

**文本冲突只有 2 个**，都是同一个根因——main 的新代码还在写已删除的 `CliTool`：

| 文件 | 解法 |
|---|---|
| `services/storage/workspace_cli_cache.dart` | 保留我们的 `bindingFor(AgentIdentityRef)`（走 agent 包的 `CacheLayoutCapability`），同时保留 main 的 5 个 `*CacheRel` 常量（storage 测试按名字引用） |
| `services/plugin/marketplace_shared_store.dart` | 整体取 main 的 local-marketplace 采纳逻辑，把 `tool` 入参/字段改回 `AgentIdentityRef`；目录扫描保留 `isBuiltInAgentId()` 门 |

### 88.2 真正的坑是非文本的：绑定搬进包之后，上游新增的绑定会静默丢失

main 的「共享 codex 远端插件目录」是往 **app 层 switch** 里加第三条镜像。我们的
`bindingFor` 已经改成委派给 agent 包，所以合并后语法全对、`analyze` 全绿，但
`WorkspaceCliCache.bindingFor(codex)` 解析出**空表**，session 继承不到共享目录——
只由两个测试抓到（`runtime_layout_test` 的 remote catalog 继承、`workspace_cli_cache_test`）。

修法：`CodexAgentDefinition` 的 `CacheLayoutCapability` 补上
`remote-plugin-catalog → cache/remote_plugin_catalog`，并把
`cache_layout_equivalence_test` 的冻结表加同样一行（这是**有意的行为变更**，
冻结表就是用来逼人显式确认的）。

**教训**：删掉「按 CLI 分派」的代码之后，上游新增分派分支不会产生编译错误，
只会产生「少了一条能力」。合并这类上游改动时，要专门 diff 被删 switch 的
每个分支，而不是只看 `analyze`。

### 88.3 验证

- `flutter analyze --no-fatal-infos --no-fatal-warnings` → **69 / 0**。
- 全量 `run_tests.dart` → **`14:22 +12974 ~2: All tests passed!`**、`[E]` 0。
- `pubspec.yaml` = main + 我们 3 个 path 包；`pubspec.lock` 保留我们较新的解析
  （analyzer 14.7 vs main 14.3），main 未新增依赖。
- 子模块 `flutter_alacritty` → `da4422dfc`（内层 `rust_lib_flutter_alacritty`
  → `444d1c4`）。
- worktree clean、`HEAD..main` = 0。

| commit | 内容 |
|---|---|
| `25d8e77a2` | merge commit（2 个冲突的解法） |
| `a6b77dda1` | `fix(codex): declare the remote plugin catalog cache binding` |
| `bf95a7222` | `docs: name the cursor agent identity instead of the deleted CliTool enum` |
| `4ca096fe7` | `test(storage): freeze the codex remote plugin catalog binding` |

## 89. 第二阶段开工：per-CLI 实现搬进 agent 包（第一刀）

日期 2026-11-17。BASE = `28207bd3e`。

### 89.1 现状：契约已经走了一半，实现还没走

`teampilot-agent-api` 已经拥有 12 个能力契约（native_command、cli_transport、
team_behavior、roster_activity、mcp、chat_interaction、cli_launch_security、
terminal_behavior、acp_background_liveness/transcript、hook_support、cache_layout）
加上 history / claude_family / launch / terminal 的整套类型；app 的
`services/cli/registry/capabilities/*.dart` 对它们是一行 re-export facade。

**还没搬的 11 个**（都还牵着 app 类型，app 侧仍是真实现）：
`provider`、`session`、`executable`、`prompt`、`workspace_base_info`、`plugin`、
`skill`、`hook`（writer）、`session_usage`、`runtime_event`、`acp`。
它们各自还要连带 `Filesystem`、`GlueScriptBuilder`、resource contribution、
`AppLocalizations`、installer 等 app 类型，是逐个子项目的工作量。

包侧现状：11 个包合计 ~1.2k 行（主要是 `AgentDefinition` + metadata + 少量能力），
app 侧 per-CLI 目录 ~45k 行。

### 89.2 决策：先搬「const + 无端口」的能力，用 bundle 做桥

app 不能 import `teampilot_agent_*`（§4.2）。第一阶段的做法有两条路：
（a）让 `CliToolRegistry` 变成 `AgentRegistry` 的 facade（§7 的 legacy adapter）；
（b）让 bundle 转出能力类，app 侧文件缩成一行 facade。

选 (b)：`CliToolRegistry` 仍是组合根，但**实现只有一份**。理由：
- 不需要新的宿主端口/生命周期决策，零运行时语义变化；
- 与已经存在的 11 个 contract facade 完全同构，读代码时一眼看懂；
- `registerBuiltInTools` 在测试里没有 `AgentContext` 也能跑（这些类是 const 的）。

新增 `teampilot-agents-bundle/lib/built_in_capabilities.dart`，只转出
**const、不依赖 `AgentContext.ports`** 的能力；需要端口的能力等契约搬进 api 之后，
再走 (a) 的 registry 解析。

### 89.3 这一刀搬了 12 个类

| 能力 | CLI | 结果 |
|---|---|---|
| `terminal_behavior` | codex / flashskyai / opencode | 包内 `src/terminal_behavior.dart`，app 文件变 facade |
| `native_commands` | antigravity / codex / cursor / flashskyai / gemini / grok / opencode | 同上 |
| `team_behavior` | codex / opencode | 同上 |

package 定义同步声明这些能力（这样 `AgentRegistry.capability<T>` 也能查到）。
`ClaudeNativeCommands` / `ClaudeTerminalBehavior` / `ClaudeRosterActivityCapability`
本来就是包里的，本刀没有动。

### 89.4 第二刀：共享 MCP 写入器 + gemini/antigravity 的 mcp

`metadata_mcp_merge`（38 行）和 `ClaudeShapeMcpJson`（28 行）是 claude family 的
**共享实现**，3+ 个 CLI 直接复用。它们要 `AgentFileSystem`，所以不能进
`teampilot-common`（common 在 api 之下，不能反向依赖）；正确位置是
`teampilot-agent-api/src/claude_family/`。app 侧两个文件变 facade。

随后 `GeminiMcpCapability` / `AntigravityMcpCapability` 进包。其余 6 个 MCP 实现
还牵着 `mcp_credentials_store`（app 服务）或 `mcp_project_cleanup`（依赖
`team_bus` 的 MCP 配置），要等这些共享件下沉后再搬。

### 89.5 下一刀的顺序

1. `mcp` 剩下的 6 个：先下沉 `services/mcp/mcp_credentials_store.dart` 与
   `claude/capabilities/mcp_project_cleanup.dart`。共享写入器里凡是要
   `AgentFileSystem` 的都放 api（common 在 api 之下），只有纯数据/纯函数的才放 common。
2. `chat_interaction`：文件里同时实现 `RuntimeEventCapability`（app-only），
   要先把 `runtime_event_capability` 搬进 api（它依赖 `HookEntry`/`HookEvent`，已在 common）。
3. `hook`（writer）：依赖 `GlueScriptBuilder`/`HostScriptRunner`，需要先把
   `hookRuntime` 端口签名从 no-op 长成真实现（Spec 1/1B 当时明确留的待办）。
4. `executable` → `session` → `prompt`/`workspace_base_info` → `plugin`/`skill`
   → `session_usage` → `acp` → `provider`（最大，放最后）。

每刀固定动作：包内实现 → 包定义声明 → bundle 转出 → app 文件变 facade →
`dart analyze`（app + 每个包）→ 定向测试 → 全量。

### 89.6 验证

- app `flutter analyze` → **69 / 0**（与 §88 同基线）。
- 7 个 agent 包 `dart analyze` → 全 `No issues found!`；bundle 仍是 11 个
  pre-existing info/warning。
- 定向 `test/services/cli` + `test/services/terminal` + `test/services/chat/launch`
  + `test/pages/config/cli_config_section_test.dart` → **+2267 全绿**。
- 第二刀后：`test/services/cli` + `test/services/mcp` + `test/services/plugin` →
  **+1632 全绿**；`teampilot-agent-api` / `teampilot-common` 均 0 error
  （common 7 个 pre-existing info）。

| commit | 内容 |
|---|---|
| `0d46d5f37` | 12 个 const 能力进包（terminal/native/team） |
| `c6a70f764` | 共享 MCP 写入器进 api + gemini/antigravity 的 mcp 进包 |

### 89.7 第三刀：MCP 管道下沉 + cursor/qoder/codebuddy 的 mcp

`mcp_credentials_store`（241 行）、`mcp_oauth_server_key`（34）、
`teammate_bus_mcp_config`（57）、`mcp_project_cleanup`（109）四个共享件搬进
`teampilot-agent-api/src/mcp/`。它们都吃 `AgentFileSystem`，所以只能进 api。
api 因此新增 `crypto: ^3.0.7`（`mcp_oauth_server_key` 本来就要 sha256）。

随后 `CursorMcpCapability` / `QoderMcpCapability` / `CodebuddyMcpCapability` 进包。

**一个坑**：`XxxMcpCapability.maybeRemoveStaleProjectTeammateBus(...)` 是接口方法，
内部调用同名的自由函数——原来靠 `import ... as project_mcp` 前缀区分。前缀一丢就变成
自递归且参数不匹配（`missing_required_argument` / `undefined_named_parameter`）。
包内保留一个 `as mcp_api` 前缀导入来消歧。

claude / codex / opencode 的 mcp 还牵着各自 provider 层
（`mcp_credentials_store` 的调用方、`codex_home_provisioner`、`provider.dart`），
留到 `provider` 那一刀一起搬。

- 定向 `test/services/cli` + `mcp` + `plugin` + `chat` → **+3067 全绿**。

### 89.8 第四刀：runtime-event / agent-status 数据族下沉 + 4 个 chat_interaction

这一刀把一个**接口**搬走不够——`RuntimeEventCapability` 的实现要
`RuntimeEventEnvelope`、`HookEntry`、`MemberAgentStatusEndpoint` 和「原生事件名
查询」四样东西。

| 去处 | 内容 |
|---|---|
| common | `RuntimeEventEnvelope*` / `RuntimeSeatKey` / `RuntimeEventKind` / `RuntimeCorrelationStrength`；`agentStatusHookUrl`；`AgentIdentityRef.agentId` 扩展 |
| api | `HookEntry` 族、`MemberAgentStatusEndpoint`、`RemoteBusBinding` / `buildMemberBusMcpConfig`、`TeammateBusMcpGatewayPort`、`RuntimeEventCapability` + `RuntimeEventHookContext` + `managedRuntimeEventHookEntries` |
| 留在 app | 无（`runtime_event_capability.dart` 变 facade） |

**两处判断**：

1. `HookEntry` 进 **api 而不是 common**：它要 `@immutable` / `mapEquals`，而
   common 的契约是「纯 Dart、零 Flutter」。共享件放哪一层，看它**需不需要 Flutter**，
   不是看它是不是"数据"。
2. `managedRuntimeEventHookEntries` 原来通过 `HookEventCapability`（app registry）
   查原生事件名，所以搬不走。改法是让 `RuntimeEventHookContext` 带上
   `HookSupportCapability`——宿主每次启动解析一次，构建器变成纯函数。app 侧只留一个
   `HookEventCapability.supportFor(cli)` 作为唯一解析点。

随后 `ClaudeChatInteraction` / `CodexChatInteraction` / `FlashskyaiChatInteraction` /
`CursorChatInteraction`（这四个同时实现 `RuntimeEventCapability`）进包。
opencode 的那个还牵着 `agent_status_plugin.dart`，留下一刀。

**坑**：把测试里的 `const HookSupportCapability({})` 当占位符会让原生事件名退化成
`event.name`（`preToolUse` 而不是 codex 的 `PreToolUse`），`codex_hook_writer_test`
会红。测试里应该用 `HookEventCapability.supportFor(...)` 拿真表。

- 定向 `cli` + `agent_status` + `chat` + `resource` + `turn_completion` → **+3222 全绿**。

### 89.9 第五刀：usage 契约 + 共享 reader + 4 个 session_usage

`SessionUsageCapability` 的实现只用到 `stat` / `listDirRecursive` / `readString`
——都在 `AgentFileSystem` 里，所以这一族本来就该能搬。真正卡住的是三件事：

1. **模型还在 app**：`SessionUsageEvent` 在 `lib/models/session_usage.dart`，
   它用 `decodeAgentId` / `kDefaultAgentId`。于是先把
   `kLegacyAgentIdAliases` / `kDefaultAgentId` / `tryDecodeAgentId` /
   `decodeAgentId` 下沉到 common，`SessionUsageEvent` 跟着走。
   common 加 `equatable`（纯 Dart，合规）；`@immutable` 去掉（common 零 Flutter）。
2. **共享阅读器**：`jsonl_usage_cursor_reader`（147 行）只有 3 个 CLI 之外的人也在用，
   下沉到 api 的 `src/usage/`。
3. **端口不够宽**：`UsageScanContext.fs` 一开始写成 `AgentFileSystem`（只读），
   测试里 `ctx.fs.writeString(...)` 直接编译不过。这证明需要一个**写/链接面**：
   新增 `AgentWritableFileSystem`（rename/write/append/symlink/copy/tempDir），
   `Filesystem` 本来就全都有，零改动；只读 fake 仍可只实现 `AgentFileSystem`，
   在真需要写的地方**编译期**就暴露，而不是运行时静默。

随后 antigravity / claude / gemini / codebuddy 的 usage 进包。
grok（要 `grok_constants`）、codex（要 `root_rollout`）、qoder（要 `qoder_flavor`）、
opencode（要 `sqlite_worker_pool`）留下一刀。

**教训**：估"这族能不能搬"时，先 `grep` 实现的 `fs.` 调用集合，别凭接口大小猜。
这一族 8 个实现一共只用 3 个只读方法。

- 定向 `test/services/cli` + `test/services/usage` → **+1593 全绿**。

### 89.10 第六刀：grok/codex/qoder 的 usage（7/8）

每个实现都只差一个本 CLI 的小文件，先搬那个：

| helper | 去处 | 说明 |
|---|---|---|
| `GrokConstants`（44 行） | grok 包 | 纯常量（路径/环境变量/默认模型） |
| `root_rollout`（135 行） | codex 包 | rollout id 正则 + subagent 判定 |
| `QoderFlavor`（75 行） | qoder 包 | global / cn 两张 flavor 表 |

搬完 usage 到 **7/8**。剩 opencode：它的 scanner 要 `sqlite_worker_pool`（402 行，
`dart:isolate` + `sqlite3_connection_pool`）和 `native_session_id`（要 `dart:io`
的 `Directory`/`File`），需要先给 sqlite 路径一个宿主端口，不能直接搬。

**注意**：`root_rollout` 里还有一个顶层 `final codexRolloutId = RegExp(...)`，
facade 的 `show` 列表漏了它 → `undefined_identifier`。搬文件时用
`grep -nE "^[A-Za-z_].*[ (=]"` 把**所有**顶层声明列出来，别只挑类型名。

### 89.11 第七刀：ACP 契约 + 6 个 acp 实现

`AcpCapability` 的依赖面出乎意料地窄：只要 `AcpAgentTranslator`（71 行，
只依赖 `acpd`）和三个标记接口。所以：

- api 新增 `acpd` 路径依赖（`../acpd/packages/acpd`，注意不是容器目录
  `../acpd` —— 那个 pubspec 的 name 是 `acpd_workspace`，直接指会
  `"name" field doesn't match expected name`）；
- `AcpAgentTranslator` + `acpStopCancelled` / `acpStopAuthRequired` 进
  `src/acp/`；`AcpCapability` / `AcpNoPtyFallbackCapability` /
  `AcpUsageLogCapability` / `AcpCredentialSource` 进 `src/capabilities/`。

搬了 antigravity / codebuddy / codex / gemini / grok / opencode **6 个**（共 9）。
剩 claude（要 `member_role_provision`）、cursor（要 provider 层 auth artifacts +
`LocalFilesystem`）、qoder（要 `acp_background_transcript`）。

**踩了两次同一个坑**：facade 的 `show` 列表只写了主类，漏掉文件里其它顶层声明
（`CodexAcpAuth` / `CodexAcpAuthSource` / 各 translator / `opencodeEnableQuestionToolEnvKey`）。
现在改成脚本从包内文件**枚举全部顶层声明**再生成 facade；同时把
`built_in_capabilities.dart` 改成**从一张表整文件重写**——用正则增量 upsert 会在
`dart format` 把 `show` 拆行之后失效，产生同包的重复 export。

- 定向 `cli` + `acp` + `chat` + `models` → **+3751**（一次 load 崩溃，单跑通过）。

### 89.12 第八刀：hook 契约 + gemini 的 hook writer

`HookCapability` 依赖三个 app 东西，逐个处理：

1. **`HostScriptRunner`** —— 它同时负责 hook 命令字符串**和** installer argv
   （`CliInstallerCommand`），后者是宿主/安装器关注点。所以不整体搬，而是抽一个窄端口
   `HookScriptHost`（dialect / hookFileName / escapePath / commandStringForScriptFile），
   `HostScriptRunner implements HookScriptHost`，`HookRenderContext.runner` 改成该端口。
2. **`HostScriptDialect`** enum 搬进 api（app 文件变 facade）。
3. **`GlueScriptBuilder`**（114 行，纯字符串）搬进 api。

`HookCapability` / `HookRenderContext` / `HookWriteResult` / `BusProtocolHookDefaults`
进 api；`GeminiHookWriter` 第一个进包（8 个里最小、且不查 registry）。

其余 7 个 writer 都在 render 里调 `HookEventCapability.nativeEvent(...)` 查原生事件名，
要走 runtime-event 那条路（把 `HookSupportCapability` 放进 `HookRenderContext`），
下一刀处理。

- 定向 `test/services/cli` + `test/services/hook` → **+1572 全绿**。

### 89.13 第九刀：4 个 hook writer + 表格归位

上一刀留下的问题是：writer 在 render 时用 `HookEventCapability.nativeEvent()`
回查 registry。真正要的只是**自己的 hook 表**。

改法：每个 agent 定义里内联的 `HookSupportCapability({...})` 抽成命名常量
（`xHookSupport`），定义与 writer 共用：

```dart
// teampilot-agent-<cli>/lib/src/hook_support.dart
const grokHookSupport = HookSupportCapability({...});
```

- antigravity / codebuddy / codex / grok 的 writer 进包；
- `codex_http_hook_script`（217 行）跟着进 codex 包（只要 api 的 endpoint + dialect）；
- `ClaudeFamilyHookWriter` 进 api（claude family 共享实现），`hookSupport` 改成
  **必填构造参数**，不再硬编码 `AgentId('claude')`。

cursor / flashskyai / qoder 留着：前者和 `stop_idle_hook` 都要
`TeammateBusMcpHandler`（宿主 MCP HTTP handler），qoder 还要按 flavor
（qoder / qoder-cn）选表。

**一个必须记住的验证坑**：root `flutter analyze` **排除 `packages/**`**，所以
api 里漏一个 import 时 app 侧全绿、测试却在 load 阶段集体失败（这次 98 个文件
`Type 'HookSupportCapability' not found`），而且每个失败都要重试编译，一次 scoped
run 跑了 30 分钟。**每次动包都必须单独跑 `dart analyze`（api + 改过的 agent 包）。**

- 定向 `cli` + `hook` + `resource` → **+1667 全绿**。

### 89.14 第十刀：hook 家族收官（8/8）

最后三个 writer 各卡在一个小东西上，而且都不是"端口"级的：

| CLI | 真正需要的 | 处置 |
|---|---|---|
| cursor | `TeammateBusMcpHandler.stopRedirectReason`（只是渲染好的字符串） | 常量下沉 api：`teammateBusStopRedirectReason`，handler 变成转发 |
| flashskyai | `stop_idle_hook` + 同一个常量 | `stop_idle_hook`（83 行）进包；它只要 `MemberBusIdleEndpoint`（也下沉 api） |
| qoder | 按 flavor 选表；cn 表在 `qoder-cn` 包 | `QoderHookWriter` 改为**宿主注入表**：`qoder_tool` 依 `flavor.isCn` 传 `qoderHookSupport` / `qoderCnHookSupport`；qoder-cn 定义的内联表抽成常量 |

顺带：`TeamBusPrompt`（纯 formatter）与 `MemberBusIdleEndpoint` 进 api。

**顺手记一条**：这次 `git checkout --` 把三个 writer 还原成 app 版后，出现了
101 个 `unnecessary_import`（包移动后重复的 import）和 12 个
`annotate_overrides`（`Filesystem` 开始实现 `AgentWritableFileSystem` 后，
原本不算 override 的成员现在要标注）。都按 analyzer 位置批量修掉了。

- 定向 `cli` + `hook` + `chat` → **+3007 全绿**。

### 89.15 第十一刀：4 个 ai_history（10 里的第一批）

历史契约早已在 api（`src/history/*`），10 个 per-CLI 文件里只有 4 个**只**依赖
api/common facade，可以原样搬：codebuddy / gemini / grok / qoder。
包需要直接依赖 `ai_message_core`（它们自己解析消息）。

另外 6 个（antigravity/claude/codex/cursor/flashskyai/opencode）还各自带
`ai_transcript.dart` / `side_resolver.dart`，这些又牵着 app 的 history 引擎
（`ai_transcript_tail_reader`、`projects_jsonl_background_transcript` 等），
下一刀处理。

### 89.16 第十二刀：transcript 读取引擎下沉 + 剩下的墙

下沉三个宿主无关的引擎：

| 文件 | 行数 | 依赖 |
|---|---|---|
| `jsonl_decode_worker` | 333 | 仅 `dart:*` + foundation |
| `ai_transcript_tail_reader` | 260 | `AgentFileSystem` + 历史契约 |
| `projects_jsonl_background_transcript` | 91 | 同上 + common 的 ACP 类型 |

**剩下的 6 个 history 卡在 `jsonl_page_worker`（429 行）**：它在 isolate 里按
`cli` id 硬 import 并分发到 `claude/compatible_jsonl`、`codex/ai_transcript`、
`cursor/ai_transcript` 三个 per-CLI 解码器。把它搬进 api 会让契约包认识每个 CLI
（§5.1 禁止），所以需要先改成**解码器注册表**：

```dart
typedef JsonlEventDecoder = Object? Function(Map<String, Object?> row);

// api：worker 只认注册表，不认识任何 CLI
final class JsonlPageWorker {
  const JsonlPageWorker({required Map<String, JsonlEventDecoder> decoders});
}
```

要点：隔离区只能接收**顶层函数**（不带捕获），所以注册表的值必须是各包导出的
顶层 `decodeXxx` 函数；注册表本身由宿主（app）从 bundle 组装后传入。这样
api 保持零 per-CLI 知识，agent 包各自拥有解码器。

这条做完后 claude/codex/cursor/antigravity/flashskyai/opencode 六个 history
（含各自的 `ai_transcript` / `side_resolver`，约 1.1k 行）可以一起进包。

### 89.17 第十三刀：解掉 jsonl_page_worker 的 CLI 知识

上一刀说的注册表，最后没用"表"，而是**随请求传解码器**——更简单也更快：

```dart
Future<AiHistoryPage?> parse({
  required String adapterId,
  required AiTranscriptLineAppend lineAppend,   // 由调用方给
  ...
});
```

隔离区**可以**接收顶层函数（不带捕获），所以 `_JsonlPageRequest` 直接带上
`lineAppend`，resident worker 在 isolate 里用它建 parser。这样：

- api 的 worker 零 per-CLI 知识，也没有可变全局状态；
- `JsonlTranscriptPageReader` 本来就在构造时拿到 `lineAppend`（之前只是没用上），
  现在原样往下传；
- 两个直接调 `parse` 的测试补一行参数即可。

顺带 `jsonl_transcript_page_parser`（299）和 `jsonl_transcript_page_reader`（316）
也进了 api。

**history 最后的 6 个**（antigravity/claude/codex/cursor/flashskyai/opencode）还差：

| 依赖 | 说明 |
|---|---|
| `pageFilesystem` 字段类型 | app `Filesystem` → `AgentFileSystem` |
| `utils/logging/logger.dart`（60） | 依赖 `error_log_service` + `filesystem`，需要 api 的日志端口 |
| `storage/storage_failure.dart`（57） | 依赖 ssh worker 协议类型 |

实际上 6 个全都要：claude / flashskyai 的能力类在 **const 默认值**里就写了
`logger: AppAgentLogger()`，`pageFilesystem` 之外这是第二处宿主耦合。

建议的实现（下一刀）：给 api 加一个进程级日志钩子，宿主启动时装一次：

```dart
abstract final class AgentLog {
  static AgentLogger current = const NoopAgentLogger();
  static void install(AgentLogger logger) => current = logger;
}
```

这样包里的 const 能力直接 `AgentLog.current.warning(...)`，不需要把 logger 穿进
50 个构造器。`isStorageTransportFailure` 同理：`AgentPorts` 加
`bool Function(Object error) isTransportFailure`，或干脆把
`storage_failure` 的错误判定下沉到 common（它只需要 `is SshTransportClose` 这类
类型判定，可以把判定函数本身放进 common，ssh 类型留在 app）。

搬这 6 个之前必须先定这两处，否则会做出"能编译但悄悄不记日志"的实现。

### 89.18 第十四刀：两个宿主钩子 + claude/flashskyai history

上一刀说的两个钩子落成后，history 一次前进了两个：

```dart
// teampilot-agent-api/src/agent_hooks.dart
abstract final class AgentLog {
  static AgentLogger current = const NoopAgentLogger();
  static void install(AgentLogger logger) => current = logger;
}

abstract final class AgentHostHooks {
  static bool Function(Object error) isTransportFailure = (_) => false;
}
```

宿主在 `AppAgentPorts.build` 里装真绑定（`AppAgentLogger` + `isStorageTransportFailure`），
所以生产行为不变；包里的 const 能力把默认值从「构造时取 app 符号」改成
**懒解析**（`static final _defaultSideResolver = ... AgentLog.current ...`）。

**一个测试细节**：`host_wiring_test` 原来在 `main()` 顶层就构造能力，
此时 `setUpAll` 还没跑、钩子还是 no-op。改成 `setUpAll` 装分类器 + 在 test body
里取 resolver（`static final` 是首次访问才求值）。

搬走：`ClaudeAiHistoryCapability`（133 行 + 各 facade）、`FlashskyaiAiHistoryCapability`。
history 到 **6/10**。剩 antigravity（要 `edit_codecs`）、codex（`storage_failure` 直用）、
cursor（`terminal_file`）、opencode（`tool_output_backfill_enricher`）。

- 定向 `cli` + `chat/session` + `chat/conversation` → **+2091 全绿**。

### 89.19 第十五刀：antigravity + codex history（8/10）

两个都只差自己的一个小文件：

| CLI | blocker | 处置 |
|---|---|---|
| antigravity | `tool_call_resolvers`（164 行） | 进包；它用的 `edit_codecs/*` 早就是 common 的 re-export |
| codex | `side_resolver` 直用 `isStorageTransportFailure` | 换成宿主钩子 `AgentHostHooks.isTransportFailure`，`ai_transcript`/`side_resolver` 一起进包 |

剩两个，各自的 blocker 都是"另一个子系统"：

- **cursor** → `CursorWindowsHomeJunction`（要 `storage/windows_cli_runtime_junction`）
- **opencode** → sqlite worker pool + `native_session_id`（`dart:io` 直接建库）

- 定向 `cli` + `chat/session` → **+1933 全绿**。

### 89.20 第十六刀：qoder ACP（7/9）

qoder 的 ACP 之前卡在 `acp_background_transcript`，但它要的东西上一刀已经都在了：
`ProjectsJsonlBackgroundTranscriptSource`（api）+ `appendClaudeJsonlEvent`（common）。
所以 36 行的 transcript source 和 155 行的 ACP 一起进包，qoder 加 `acpd` 依赖。

剩 ACP 两个，都是"另一个子系统"：
- claude → `member_role_provision`（371 行，依赖 `TeamProfile`）
- cursor → Windows junction + `LocalFilesystem`

- 定向 `cli` + `acp` → **+1794 全绿**。

### 89.21 第十七刀：TeamProfile 模型簇下沉（阶段二最大的一块）

`TeamProfile` 是剩下的共同前置：launch args、session、prompt、workspace base info、
claude 的 ACP 全都要它。它带 `@immutable`，**不能**进零 Flutter 的 common，
所以进 api（api 已经是"模型形态契约"的家）。

搬了 9 个文件（~1.3k 行）：

```
team_config (741) / team_roster_slot (195) / team_member_naming (105)
default_team_roster (33) / team_launch_config (56) / launch_profile (20)
launch_profile_kind (19) / config_bundle (70) / workspace_icon_ref (79)
```

app 侧全部变成一行 facade，**上百个 import 点零改动**。

两个细节：

- `kBuiltinTeamHubKeyPrefix` 下沉 common（roster 和 expert-hub 模板都要用它派生
  key），`builtin_team_templates` 改成 re-export，避免两份常量并存。
- facade 的 `show` 列表**必须带 extension 名**（`TeamLaunchConfig on TeamProfile`
  + 顶层 `teamLaunchShape`），否则扩展方法在所有调用点消失——这次漏了，4623 个
  错误里有一半是这个。
- `launch_security_policy` 早就是 common 的 facade，不该复制，直接还原。

- 定向 `models` + `team_hub` + `expert_hub` + `cubits` + `repositories` → **+2467 全绿**。

### 89.22 第十八刀：launch 契约 + member_role_provision + claude 的 acp/team

`TeamProfile` 一到 api，这一串就松了：

| 去处 | 内容 |
|---|---|
| api | `CliLaunchContext`、`CliLaunchArgProvider`（改成 `AgentCapability`）、`member_role_provision`（`Filesystem` → `AgentWritableFileSystem`） |
| claude 包 | `acp`、`acp_background_transcript`、`team_behavior` |
| cursor / flashskyai 包 | `team_behavior` |

`member_role_provision` 放在 api 的 `claude_family/`：claude/qoder/opencode/grok 的 prompt、
claude 的 provider/team_roster、app 的 launch builder 都在用，属于跨 CLI 共享实现。

**家族进度**：team_behavior **5/5**、acp **8/9**。只剩 cursor 的 acp（Windows junction +
`LocalFilesystem`）。

- 定向 `cli` + `chat/launch` → **+1871 全绿**；全量 **+12974 全绿**。

### 89.23 prompt 家族的墙：`ConfigProfileDelegate`

试着把 10 个 prompt 搬走，发现全部卡在同一处：

```dart
// registry/capabilities/prompt_capability.dart（真实现，不是 facade）
abstract interface class PromptCapability implements CliCapability {
  Future<PromptMaterializeResult> materialize(
    PromptMaterializeContext ctx, { required PromptDocument document });
}

class PromptMaterializeContext {
  final ConfigProfileDelegate? paths;   // ← 卡点
  final LaunchProfileScope? scope;
  ...
}
```

`ConfigProfileDelegate extends ConfigProfilePaths`，而 `ConfigProfilePaths` 用
`Filesystem` / `RuntimeLayout`（app 的 508 行宿主路径模型）。

下一刀应该做**接口/实现拆分**，而不是整个搬：

| 类型 | 处置 |
|---|---|
| `ConfigProfilePaths` | 进 api，`Filesystem` → `AgentWritableFileSystem` |
| `ConfigProfileDelegate` | 进 api（纯接口） |
| `LaunchProfileScope` + `resolveLaunchProfileScope` | 进 api（`config_profile_scope.dart` 已基本无宿主依赖，只需去掉 `ClaudeTeamRosterService.safeClaudePathSegment` 那一处 —— 可以把这个纯函数下沉 common） |
| `ConfigProfileContext`（实现） | 留在 app |

`RuntimeLayout` 先不搬：它在 `ConfigProfilePaths` 里只作为 `layout` getter 的返回类型，
可以把该 getter 拆到实现类上，或用 api 的小接口替代。

已先行下沉 `ContributionOrigin` / `ResourceOriginKind`（零依赖的纯类型，10 个 prompt 都要）。

### 89.24 第十九刀：`LaunchProfileScope` 进 api

`config_profile_scope.dart`（67 行）此前只为 `ClaudeTeamRosterService.safeClaudePathSegment`
绕了一圈——那只是 `TeamMemberNaming.safePathSegment` 的转发。改成直接调用后整文件无宿主依赖，
进 api。`PromptMaterializeContext.scope`（`LaunchProfileScope`）现在是 api 类型。

prompt 家族剩下唯一的卡点仍是 `ConfigProfileDelegate`，按 §89.23 的拆分计划走。

- 定向 `cli` + `chat/launch` → **+1871**；全量 **+12974 全绿**。

### 89.25 第二十刀：prompt 路径契约 + prompt 契约

按 §89.23 的拆分计划走完前三步：

| 去处 | 内容 |
|---|---|
| common | `posixPathContext` / `pathContextForDataRoot`（`AppPaths` 改为转发） |
| api | `PromptPathDelegate`（basePath/home/fs/pathContext/sessionToolDir）、`WorkPlanePaths` 扩展、`workPathContextFor`/`normalizeWorkPath`/`joinWorkPath`/`normalizeWorkEnvironment` |
| app | `ConfigProfileDelegate implements PromptPathDelegate`；旧的 work_plane/manifest 帮助函数变 facade |

**返回类型协变救了大局**：`ConfigProfileDelegate.fs` 仍是具体 `Filesystem`，
但它同时满足 `AgentWritableFileSystem get fs`，所以不需要改任何实现类。

### 89.26 第二十一刀：prompt 契约与 resource 词汇

`PromptCapability` 本身只差"resource 层的 prompt 词汇"，一起下沉：
`PromptDocument`/`PromptSection`/`PromptScope`/`PromptMergeRole`/`PromptContribution`、
`ResourceAssemblyResult`/`ResourceAssemblyDiagnostic`/`ResourceAssemblyError`、
`PromptContributionProvider`、`WorkspaceBaseInfoPromptInputs` + `WorkspaceRemoteFolderInfo`
（`SessionSshMcpTarget` 的工厂留在宿主，变成 `WorkspaceRemoteFolderInfoTarget.fromTarget`）。

`PromptMaterializeContext.paths` 的类型改成 `PromptPathDelegate`。
`CursorRoleRuleWriter` 的 fs 放宽到 `AgentWritableFileSystem`。

### 89.27 第二十二刀：10 个 prompt 全部进包

| 批次 | CLI | 附加动作 |
|---|---|---|
| 第一批 8 个 | antigravity / codebuddy / codex / flashskyai / gemini / grok / opencode / qoder | 无 |
| cursor | — | `CursorHomeLayout`、`CursorRoleRuleWriter` 进包，fs 放宽 |
| claude | — | `ClaudeTeamRosterService` 进包（fs 放宽） |

**家族进度：prompt 10/10。**

一个踩坑：批量往 bundle 里塞符号时用了 `ClaudeSessionUsageCapability,` 当锚点，
`replace` 把锚点本身吃掉，导致该导出丢失——已修，并记在这里：
**改 bundle 的 show 列表后要 grep 一遍锚点是否还在。**

- 定向 `cli` + `chat/launch` → **+1871 全绿**。

### 89.28 第二十三刀：Windows junction + SessionRuntimePaths

`WindowsCliRuntimeJunction`（338 行）本身是通用的（spec 驱动 + 路径数学），
进 api。它藏了两处宿主行为，抽成钩子：

| 钩子 | 原来是什么 |
|---|---|
| `AgentHostHooks.diskFileSystem` | `filesystemDisk(fs)`（解 overlay，判断"真在磁盘上"） |
| `AgentHostHooks.isSymlinkStat` | `FsStat.isSymlink`（`AgentFileStat` 故意不带 link 概念） |

宿主在 `AppAgentPorts.build` 里装真实现，生产行为不变。

`CursorSessionConfigDir` 只用了 `pathContext` + `sessionRuntimeToolDir`，所以加一个窄接口
`SessionRuntimePaths`，`RuntimeLayout implements` 它，cursor 的两个路径 helper
进 cursor 包。

**仍未解锁**（各自还有一个 app 依赖）：

- cursor ACP → `LocalFilesystem` + `cursor_auth_artifacts`
- cursor history → `CursorLaunchEnvironment`（拖 `launch_command_builder`）
- opencode → sqlite worker pool

### 89.29 第二十四刀：cursor history（9/10）

`CursorLaunchEnvironment` 只用了 `LaunchCommandBuilder.normalizePathForCli`，
而 api 早就有同名顶层函数——换掉就断开了对 `launch_command_builder` 的依赖。

然后整条链路进包：`tool_call_resolvers`、`terminal_file`、
`terminal_tool_result_enricher`、`ai_transcript`、`side_resolver`、能力类本身。

**一个自动改名事故**：批量把 `Filesystem ` 换成 `AgentWritableFileSystem ` 时，
`bool get requiresFilesystem => true` 里的 `Filesystem =>` 也被命中了，getter 变
`requiresAgentWritableFileSystem`，编译期报"未实现接口成员"。教训：**大范围字符串替换
必须避开标识符内部位置**，用词边界正则而不是裸子串。

另一个：facade 生成器只抓 class 会漏掉顶层函数（`appendCursorJsonlEvent`、
`locateCursorTranscriptPath`），要连函数一起抓。

- 定向 `cli` + `chat/session` → **+1933 全绿**。

### 89.30 第二十五刀：cursor ACP（ACP 9/9 收官）

卡点只有一个：`fs ?? LocalFilesystem()`——能力在没拿到 fs 时要退回宿主真磁盘。

新增钩子 `AgentHostHooks.localFileSystem`（宿主在 `AppAgentPorts.build` 装
`LocalFilesystem.new`；包在宿主未启动时调用会抛 `UnsupportedError`，而不是静默降级）。

随后进包：cursor `acp`、`acp_background_liveness`（探针）、`cursor_auth_artifacts`。

**ACP 家族 9/9 完成。**

- 定向 `acp` + `cli/cursor` → **+327 全绿**。

### 89.31 第二十六刀：opencode → history 10/10、usage 8/8

最后一个跨家族的阻塞点。

`native_session_id` 里有两处宿主特判：

```dart
if (fs is! Filesystem) return null;          // 端口值必须是宿主真 fs
if (fs is LocalFilesystem) { …live DB… } else { …snapshot… }
```

第一处其实多余——快照路径只用 `readBytes` / `stat`（都是端口方法），删掉即可。
第二处换成钩子 `AgentHostHooks.isLocalFileSystem`（宿主装 `fs is LocalFilesystem`，
默认 false = 走安全的复制路径）。

`sqlite_worker_pool`（402 行，纯 `dart:isolate` + sqlite3 + meta）原样进包，
opencode 包加 `sqlite3` / `sqlite3_connection_pool` / `path` / `meta` / `ai_message_core` 依赖。

**history 10/10、usage 8/8 完成。**

- 定向 `cli/opencode` + `chat/session` + `chat/conversation` → **+632 全绿**。

### 89.32 第二十七刀：provider 的模型层

`ProviderCapability`（805 行）的 import 里有 16 个 app 模块，所以它得从**模型**往上搬。

本轮进 api 的纯模型：

| 文件 | 行数 |
|---|---|
| `RuntimeTarget`（+ `RuntimeKind` / `RemoteOs` / 3 个 id 解析函数） | 136 |
| `CliPreset` | 113 |
| `AppProviderConfig` | 266 |

### 89.33 第二十八刀：catalog / skill / discoverable 模型

`DiscoverableMember` 依赖 `DiscoverableTeam` → `Skill`/`SkillPackInstruction`/`CatalogTypes`，
这一整串都是 Flutter/equatable 模型，一起进 api（共 ~1.2k 行）。

至此 provider 的**模型层**完整落在 api；剩下的是服务层：
`ConfigProfileService`、`ResourceProviderSet`、`CredentialBinding`、
`RemoteCredentialMaterializer`、`ExtensionProvisioner` —— 这些才是 `ProviderCapability`
真正的依赖，下一段单独处理。

- 定向 `models` + `provider` + `team_hub` + `expert_hub` → **+634 全绿**。

### 89.34 现状盘点与 provider 的施工图

**14 个包全部 0 error / 0 warning**（`dart analyze` 逐个跑；root analyze 不覆盖 `packages/**`）。

阶段二至此：**76 个能力类**进包，**105 个共享件**下沉，
九个家族全绿（terminal / native / acp / team / chat+runtime / hook / prompt / history / usage），
只剩 **mcp 5/9**，全部卡在 `ProviderCapability`。

#### `ProviderCapability` 为什么不能一刀切

805 行里混了六种职责，还带 Flutter UI（`buildExtraSection(BuildContext, …)`）：

```
ProviderCatalogSnapshot / ProviderCatalogLoadContext / ProviderModelGroup / ModelCatalogSource
ProviderFormInput / ProviderFormSectionProps        ← 表单 UI
EffortResolveContext                                 ← 模型档位
SessionHomeContext / SessionHomeContribution         ← 会话 home 物化
CredentialFile / CredentialBindingKind               ← 凭据
```

导入面 16 个 app 模块，其中真正的硬依赖是：

| 依赖 | 现状 |
|---|---|
| `ResourceProviderSet` + hook 贡献 provider | app，`resource/` 层 |
| `ConfigProfileDelegate` | 已在 api（`PromptPathDelegate` 是它的子集，可复用思路） |
| `ExtensionProvisioner` | app，扩展安装期 |
| `RuntimeLayout` | app（`SessionRuntimePaths` 已抽窄接口） |
| `CredentialFile` / 绑定 | 小，可先搬 |

#### 建议顺序（4 刀）

1. **resource 层**：`ResourceProviderSet`、`HookContributionProvider`、
   `HookLibraryContributionProvider` 进 api（它们只依赖 provider 配置模型，已在 api）。
2. **凭据小件**：`CredentialFile`、`CredentialBindingKind`、`resolveCredentialBinding`
   的纯部分进 api；`CredentialBinding` 的 registry 查询改成宿主注入。
3. **上下文三件**：`SessionHomeContext`/`SessionHomeContribution`、`EffortResolveContext`、
   `ProviderCatalogLoadContext`（`Filesystem` → `AgentFileSystem`）进 api。
4. **`ProviderCapability` 本体**：搬 805 行 + `CatalogModelCapability`，
   各 CLI 的 `provider.dart` 随后逐个进包（claude 1200+ 行最大，建议最后）。

mcp 的 4 个实现排在第 4 刀之后。

#### 已确立的三条复用经验（写给下一段）

1. **窄接口优于搬大对象**：`PromptPathDelegate`、`SessionRuntimePaths` 都让宿主实现类
   一行 `implements` 就通过，实现零改动。
2. **宿主行为做成钩子**（`AgentLog` / `AgentHostHooks`），但**默认值必须最保守**，
   并在文档里写明"不经启动流程的调用方要自己装"。
3. **facade 的 `show` 列表要连扩展和顶层函数一起生成**，否则调用点会成片消失。

### 89.35 审阅指南（36 个 refactor 提交）

这个分支上本阶段有 36 个 `refactor(agents):` 提交，逐个看很痛。按下面的顺序看能省很多时间。

#### 1. 先看四个宿主钩子（所有的"逃生舱"都在这）

`packages/teampilot-agent-api/lib/src/agent_hooks.dart`

| 钩子 | 默认 | 宿主安装处 |
|---|---|---|
| `AgentLog.current` | no-op logger | `AppAgentPorts.build` |
| `AgentHostHooks.isTransportFailure` | 永远 false | 同上 |
| `AgentHostHooks.diskFileSystem` | 恒等 | 同上 |
| `AgentHostHooks.isSymlinkStat` | 永远 false | 同上 |
| `AgentHostHooks.localFileSystem` | **抛异常** | 同上 |
| `AgentHostHooks.isLocalFileSystem` | 永远 false | 同上 |

**审阅要点**：默认值是否"最保守"？目前 `localFileSystem` 抛异常、其余走安全分支；
唯一需要调用方自己装的是 `cursor_windows_home_junction_test`（已在测试里装）。

#### 2. 再看窄接口（宿主实现类零改动的原因）

- `PromptPathDelegate`（prompt 10 个）
- `SessionRuntimePaths`（cursor 路径 helper）
- `HookScriptHost`（hook 8 个）

三个都是"宿主实现类加一行 `implements` 就通过"，靠 Dart 的返回类型协变
（`Filesystem` 满足 `AgentWritableFileSystem`）。**审阅要点**：接口是否过宽？
过宽就退回成搬大对象了。

#### 3. facade 约定

app 里被搬走的文件，统一变成：

```dart
// Implementation lives in the agent package (Spec 11).
export 'package:teampilot_agents_bundle/built_in_capabilities.dart'
    show XxxCapability;
```

`show` 列表必须包含 **class / enum / typedef / extension / 顶层函数 / const 常量**五类，
少一类就是成片调用点消失（这个坑踩了三次，§89.21 / §89.27 / §89.32）。

#### 4. 验证配方

```bash
cd client && flutter analyze                      # app 侧
cd packages/<每个包> && dart analyze               # 逐包（root analyze 不覆盖 packages/**）
cd client && dart run tool/run_tests.dart <目录>    # 定向
cd client && dart run tool/run_tests.dart          # 全量
```

全量在本机跑约 10–20 分钟；若同时有另一个 worktree 在跑套件，会撞固定端口
（`embedded_ssh_server_test` 用 49556）并随机 load 失败——**同一时间只跑一个**。

#### 5. 需要你拍板的两件事

1. **钩子的形态**：现在是进程级静态（`AgentHostHooks.xxx = ...`）。如果将来要支持
   多宿主并存（比如测试里并行两套配置），得改成显式传参或 context 携带。
2. **provider 是否继续搬**：它是 805 行的多职责核心件，搬完能收掉 mcp 4 个实现，
   但代价是 4 刀、且会引入更多钩子。也可以**接受 mcp 留 4 个在 app**，
   把阶段二收在"九族全绿"这个点上。

### 89.36 第二十九刀：grok mcp（mcp 6/9）+ 两次失败的尝试

grok 的 mcp 只需要 `toml` 包 + 已在 api/common 的类型，不依赖 provider 契约，
104 行直接进包（grok 包加 `toml: ^0.18.0`，与 app 版本一致）。

**mcp 6/9**，剩下 claude / codex / opencode 三个都卡在 provider。

#### 两次试过但撤掉的方案（别再试）

1. **先搬 resource 层**：`ResourceProviderSet`（95 行）看着能搬，但它的四个消费者
   全 import `hook_seat_context_completer`（205 行 / 18 个 import，含
   `cli_tool_registry`、`hook_assembler`、`team_pilot_hook_scripts`）。
   搬它 = 顺带搬半个 registry。
2. **按行号切分 `provider_capability.dart`**：805 行里 `CatalogModelCapability`
   继承 `ProviderCapability`，`EffortResolveContext` 又反向引用它，按行段切会把
   互相引用的类型拆散（第一次 13 个错误，第二次切开后 `ProviderCredentialActionKind`
   落到错误的文件）。真要拆必须按**依赖顺序**重写，不是切行。

两者都已 `git checkout` 撤回，树是干净的。

### 89.37 第三十刀：headless 契约 + antigravity headless

`HeadlessCapability`（113 行）只用 api 已有的类型（`AppProviderConfig`、
`LaunchSecurityPolicy`、`CliHeadlessLaunchContext`），所以契约 + 一个实现一起进包。

**其余 headless 全都要 `HomeStorage`**（不是可选字段——它被传进
`HeadlessProvisionContext` 做路径与 fs 解析）：

```dart
headless: CodexHeadlessCapability(storage: storage)   // built_in_cli_tools.dart
```

搬它们需要先给 api 一个"home storage 视图"（teampilotRoot + fs + 路径方法）。
和 provider 一样，属于宿主抽象层，不是文件搬家。

至此 headless 1/10。

### 89.38 provider 的接口设计（下一个回合从这里开始，不要再试切文件）

三次尝试（§89.36、§89.37）都证明：`provider` 不是文件搬家问题，是**接口切分**问题。
下面是把地形量完之后的方案，按这个做，每一步都可编译、可回退。

#### 一、先认清依赖方向

```
headless ─┐
mcp ──────┼──> ProviderCapability ──> ResourceProviderSet ──> hook_seat_context_completer
session ──┘                          ──> ConfigProfilePaths
                                     ──> HomeStorage
```

**所有剩余能力都汇到 ProviderCapability**，没有旁路。所以顺序只能是
"provider 的上下文类型先窄化 → ProviderCapability 才能搬 → 下游自然解锁"。

#### 二、三个新窄接口（放进 api）

```dart
// 1. session-home 落盘需要的路径面（ConfigProfilePaths 的子集）
abstract interface class SessionHomePaths {
  String get basePath;
  String get home;
  AgentWritableFileSystem get fs;
  p.Context get pathContext;
  String sessionToolDir(String workspaceId, String sessionId, String tool, {String? memberId});
  String joinWork(String part1, [String? part2, String? part3, String? part4, String? part5]);
}

// 2. 资源 provider 集合的只读视图（替代 ResourceProviderSet 直接暴露）
abstract interface class ResourceProviderView {
  List<PromptContributionProvider> get prompts;   // 已在 api
  List<HookContributionProvider> get hooks;       // 需同时搬 hook 贡献 provider
}

// 3. 凭据导出：只传值，不传宿主服务
class ProviderCredentialFiles {
  const ProviderCredentialFiles({required this.files});
  final List<CredentialFile> files;   // CredentialFile 已在 api 侧可搬
}
```

`ConfigProfileDelegate` 已经有 `fs/home/basePath/pathContext/sessionToolDir`，
加 `implements SessionHomePaths` 即可（和 `PromptPathDelegate` 完全同款）。

#### 三、需要一起搬的最小集合（顺序固定）

| 步骤 | 内容 | 验收 |
|---|---|---|
| 1 | `CredentialFile`、`CredentialBindingKind` | app analyze 0 err |
| 2 | `resource/providers/hook_contribution_provider.dart` + `hook_library_contribution_provider.dart`（先把 `hook_seat_context_completer` 的依赖改成 api 类型） | 同上 |
| 3 | `ResourceProviderSet`（`fromRegistryAndInjected` 改成 app 侧顶层函数） | 7 处调用点改名 |
| 4 | `ProviderCatalogSnapshot/LoadContext/ModelGroup/ModelCatalogSource` + `EffortResolveContext` + `SessionHome*` | 这些**互相独立**，可以逐个大文件里抽出来 |
| 5 | `ProviderCapability` + `CatalogModelCapability` | 805 行整体进 api |
| 6 | 各 CLI 的 `provider.dart`（claude 1200+ 行最后） | 每 CLI 单独提交 |

#### 四、两个已知的坑（别再踩）

- **不要按行号切 `provider_capability.dart`**：`CatalogModelCapability` 继承
  `ProviderCapability`、`EffortResolveContext` 反向引用它。第 4 步的抽取要在
  **同一个文件内先做依赖排序**，再按"叶子在前"的顺序搬。
- **`hook_seat_context_completer` 是 hub**（18 个 import）。不要先搬它的消费者，
  它自己要先瘦身：把 `CliToolRegistry` 查询改成构造函数注入的
  `Map<AgentIdentityRef, HookSupportCapability>`。

#### 五、如果决定不做

停在当前状态是自洽的：九族全绿、14 个包零告警、mcp 6/9、headless 1/10。
剩下的能力（headless 9、mcp 3、session、plugin、skill 等）全部经由 provider，
**不做 provider 就都留在 app**，这在架构上仍然成立（app 拥有装配层）。

### 89.39 第三十一刀：provider 施工图第 1 步 + 第 4 步的叶子

按 §89.38 执行，完成两个可独立验收的部分：

| 步骤 | 内容 | 结果 |
|---|---|---|
| 1 | `CredentialFile`、`CredentialBindingKind`、`credentialBindingConfigKey`、`withCredentialBinding` | 进 api；`resolveCredentialBinding`（要 registry）留 app |
| 4a | `EffortPickerPlacement`、`EffortResolveContext`、`resolveContextModel` | 进 api；`resolveLaunchEffort`（收 `ProviderCapability`）留 app |
| 4b | `ProviderCatalogSnapshot`、`ProviderCatalogLoadContext`、`ProviderModelGroup`、`ModelCatalogSource` | 进 api |

**关键判据（这次没翻车的原因）**：只搬"**不引用 `ProviderCapability`**"的叶子。
`ProviderCatalogSnapshot` 等四个是纯数据，所以能整块抽出来；而
`ProviderFormSectionProps`、`CatalogModelCapability`、`SessionHomeContext`
里都有 `ProviderCapability` 出现，必须等本体搬。

#### 一个连带的收窄

`ProviderCatalogLoadContext.fs` 变成 `AgentFileSystem` 后，四个 live-import
（claude/codex/flashskyai/opencode）和它们的 cc-switch importer 的 `fs` 参数
必须一起放宽——这是"字段类型下沉"必然带来的连带面，**每次只影响一层调用者**
（这次 6 个文件、8 处签名），可控。

#### 又一次子串匹配事故

`if 'catalog_types' not in barrel` 判断命中了已存在的
`src/models/catalog/catalog_types.dart`，导致 `src/provider/catalog_types.dart`
没被导出，报"ProviderCatalogSnapshot isn't a type"。

**这已经是第四类同源错误**（facade show 漏名字、裸子串改名、锚点被吃掉、
子串判断命中了别的路径）。统一规则：**判断"是否已导出"必须用完整路径
`export 'src/xxx/yyy.dart';` 做包含匹配，不能用文件名片段。**

- 定向 `provider` + `cli` → **+1919 全绿**；全量 **+12974 全绿**。

### 89.40 第三十二刀：provider 施工图第 4 步做完（叶子全部落地）

`provider_capability.dart` **805 → 550 行**，七个叶子组进 api：

| 文件 | 内容 |
|---|---|
| `provider/credential_file.dart` | `CredentialFile` |
| `provider/credential_binding_kind.dart` | `CredentialBindingKind` + config key + with/parse |
| `provider/effort_types.dart` | `EffortPickerPlacement`、`EffortResolveContext`、`resolveContextModel` |
| `provider/catalog_types.dart` | `ProviderCatalogSnapshot`、`ProviderCatalogLoadContext`、`ProviderModelGroup`、`ModelCatalogSource` |
| `provider/model_helpers.dart` | `ProviderModelPickerMode`、`ProviderModelTier`、`backgroundModelFromProvider`、`mergeProviderModelCandidates`、`modelsDeclaredOnProvider`、`providerModelCount` |
| `provider/credential_action_types.dart` | `ProviderCredentialActionKind`/`Spec`/`Input` |
| `provider/form_types.dart` | `ProviderFormInput`、`ProviderFormSectionProps` |

**剩下的 550 行正好就是"hub 耦合"的部分**：

```
SessionHomeContext      → ConfigProfileDelegate + ResourceProviderSet + HookContributionProvider
ProviderCapability      → 上面全部 + Filesystem + ConfigProfilePaths
CatalogModelCapability  → 继承 ProviderCapability
```

也就是说 §89.38 的第 2、3 步（hook 贡献 provider + `ResourceProviderSet`）是最后一道门，
门后面第 5、6 步才能开始。

- 定向 `provider`+`cli` **+1919**；全量 **+12974 全绿**。

### 89.41 第三十三刀：hook resource 层进包（§89.38 第 2 步的大部分）

| 进 api | 说明 |
|---|---|
| `Plugin` / `PluginExternalSource` | 794 行纯模型（catalog_types + crypto） |
| `BusAwarenessPrompt` | 只依赖 team_config / naming / member_role_provision |
| `TeamPilotHookScripts` | 脚本名常量 |
| `TeamLeadDelegateSettingsMerge` / `TeamLeadSettingsMerge` | 常量与合并逻辑 |
| `HookContributionProvider` 家族（`HookProviderContext` 等） | 只要 hook_entry / team_config / scope / assembly 词汇 |
| `HookAssembler`（354 行） | 不再直接查 registry |

#### 关键设计：`hookSupport` 必须可空

原来 assembler 用 `HookEventCapability.support(event, cli)` 查表。改成
`context.hookSupport` 之后，两种"空"必须区分开：

- `null` = 调用方没装表（测试、不接 registry 的装配） → **不过滤**
- `const HookSupportCapability({})` = 该 CLI 不支持任何事件 → **全部拒绝**

一开始我用"空表=不过滤"合并了这两者，`fails closed when a required event is
unsupported by the CLI` 立刻红——那条测试正是在钉"空表要 fail closed"。
所以字段做成可空，而不是给一个空表默认值。这是本项目第四次遇到
"默认值选错方向"，规则：**默认值必须能区分"未接线"和"明确的空"**。

#### `busAwarenessHooks` 去 registry

原来是 `cli` → `CliToolRegistry.builtIn().capability<HookCapability>`；
现在直接收 `HookCapability?`，两个调用点自己解析（都是 app 侧）。

#### 还差一步就能搬 completer

`hook_seat_context_completer` 现在只剩两处 app 依赖：
`assemble()` 里的 `HookEventCapability.supportFor(cli)`、以及
`_parseEventName` 里写死的 claude 表。两者都可以改成"调用方传表"，
但 `assemble()` 有 7 个调用点（全在各 CLI 的 provider.dart），
建议和 provider 一起改，避免两次触碰同一批代码。

- 定向 `cli` + `resource` + `hook` → **+1667 全绿**。

### 89.42 第三十四刀：provider 施工图第 2、3 步完成

| 步骤 | 内容 |
|---|---|
| 2 ✅ | `HookSeatContextCompleter` 进 api；`assemble()` 收 `hookSupport`（7 个调用点各传自己的表）；`_parseEventName` 从"查 claude 表"改成 PascalCase 推导（claude 家族的原生名正好是 `preToolUse → PreToolUse`）；`hook_event_capability` / `cli_tool_registry` 从 completer 里彻底消失 |
| 2 ✅ | `ResourceScope`、skill/mcp 贡献 provider 一起进 api |
| 3 ✅ | `ResourceProviderSet` 进 api；它的 registry 依赖抽成 `ResourceProviderLookup`（`CliToolRegistry implements`），**7 个调用点零改动** |

#### 第 5 步试了一次，撤回来了 —— 原因是新发现

`ProviderCapability`（550 行）能编进 api，但 app 侧炸出 93 个错误，根因只有一个：

```dart
final ConfigProfileDelegate paths;   // 原来是这个（宽）
final PromptPathDelegate paths;      // 缩窄后
```

各 CLI 的 `provider.dart` 在 `materializeSessionHome` 里把 `ctx.paths` 直接当
`ConfigProfileDelegate` 用（`_provisionWorkspaceTrust(delegate: ctx.paths)` 之类）。
缩窄类型就把这条路断了。

**所以第 5 步的真正前置是：`ConfigProfilePaths` / `ConfigProfileDelegate` 进 api**
（或者再拆一个比 `PromptPathDelegate` 更宽、但比 `ConfigProfileDelegate` 窄的
`SessionHomeDelegate`）。而它们带 `RuntimeLayout get layout`（508 行、依赖
`app_agent_registry` + `lock_pool` + `launch_command_builder`）。

这条路要么先搬 `RuntimeLayout`，要么把 `layout` getter 从接口上摘掉。**这是
provider 剩下的唯一硬骨头**，已经不属于"搬文件"范畴。

撤回干净：`git checkout` + 删 api 副本，`flutter analyze` 0 error，定向 1717 全绿。

### 89.43 第三十五刀：`ProviderCapability` 进 api（施工图第 5 步）

上一轮发现 `materializeSessionHome` 是唯一的硬墙：它的参数 `SessionHomeContext`
带 `ConfigProfileDelegate`（进而带 `RuntimeLayout`）。两条路都不便宜：

- 搬 `RuntimeLayout`（508 行 + `AppAgentRegistry` + `LockPool` + `WorkspaceLayout`）
- 或者把接口瘦身

选了第三条——**把那个方法从接口上摘掉**：

```dart
// api
abstract interface class ProviderCapability implements AgentCapability {
  … catalog / form / model / credential / effort …
}

// app（新文件 provider_session_home.dart）
class SessionHomeContext { final ConfigProfileDelegate paths; … }
abstract interface class SessionHomeMaterializer {
  Future<SessionHomeContribution> materializeSessionHome(SessionHomeContext ctx);
}
```

各 CLI 的实现改成 `implements ProviderCapability, SessionHomeMaterializer`，
`config_profile_service` 的两处调用改成 `(cap as SessionHomeMaterializer).…`。

**这就是这次没再翻车的原因**：不是把宿主类型塞进契约，而是承认"这一块属于宿主"，
给它单独一个契约。

#### 一个连带的选择

三个凭据服务（claude/codex/cursor `*_provider_credentials_service`）仍然要具体
`Filesystem`（它们用 `lstat`/`isSymlink`）。没有放宽它们，而是在 3 个调用点
`fs as Filesystem`——这些服务本来就只跑在宿主磁盘上，转换是安全的，比再抽两个
钩子便宜。

（中途试过把 `isSymlink` 换成 `AgentHostHooks.isSymlinkStat`，结果在
`cursor_provider_credentials_service_test` 里因为测试没装钩子而假红——又一次
"钩子默认值"的教训，已回退。）

- 定向 `cli`+`provider`+`chat/launch`+`resource` → **+2372 全绿**。

### 89.44 第 6 步（各 CLI 的 provider.dart）为什么不能整文件搬

契约已在 api，但每个 `provider.dart` 里**同时**有两样东西：

```dart
class GeminiProviderCapability
    implements ProviderCapability, SessionHomeMaterializer {
  … 目录/表单/模型/凭据/effort …        // 可进包
  Future<SessionHomeContribution> materializeSessionHome(SessionHomeContext ctx)
                                        // 需要宿主路径，只能留 app
}
```

`SessionHomeContext` 带 `ConfigProfileDelegate`（→ `RuntimeLayout`），所以只要一个类
同时实现两个接口，它就搬不动。

#### 建议的做法（每个 CLI 两刀 → 一次 10 个）

1. **拆分**：把 `materializeSessionHome` 抽成同包里的独立类
   `XxxSessionHomeMaterializer implements SessionHomeMaterializer`，
   `XxxProviderCapability` 只 `implements ProviderCapability`。
2. **注册**：CLI 定义里两个都挂上（`capabilities` 是列表，本来就允许多个）。
3. **查找**：`config_profile_service` 现在写的是
   `(cap as SessionHomeMaterializer)`；改成
   `registry.capability<SessionHomeMaterializer>(cli)`。
4. 然后 `provider.dart` 可以整文件进包，materializer 留 app 的一个小文件。

预估：每个 CLI 的 materialize 方法 30–80 行，拆分本身机械；风险集中在第 3 步
（要保证 registry 里确实注册了 materializer，否则 `mcp`/session-home 会静默不物化）。

**顺序建议**：gemini（235 行）→ antigravity → grok → codebuddy → qoder → codex →
cursor → flashskyai → opencode → claude（1555 行）。

**在此之前不要动 mcp**：claude/codex/opencode 的 mcp 实现都 import 各自的
`provider.dart`（claude 的还跨界 import flashskyai 的），provider 不进包，mcp 就搬不动。

### 89.45 第 6 步试跑：gemini 走通了，但撤回（注册源冲突）

把 gemini 的 `provider.dart`（235 行，最小一个）完整搬进包、materializer 拆到 app 侧，
`flutter analyze` 0 error，`test/services/cli` + `chat/launch` 全绿。**但撤回**，原因：

生产有**两条注册路径**：

```
lib/services/cli/registry/built_in_cli_tools.dart   → GeminiCliTool(...)      // 遗留
packages/.../register_all.g.dart                     → GeminiAgentDefinition(...) // 目标态
```

如果 package 定义生效（register 覆盖），那么 app 侧的 `GeminiSessionHomeMaterializer`
**没有任何地方能注册它**——materializer 需要宿主类型，只能放 app，而注册列表在包里。

`config_profile_service` 新加的 fallback（`cap is SessionHomeMaterializer`）只能救
"没拆"的 CLI，救不了"拆了但没注册"的。

#### 解法（下一刀，二选一）

1. **让宿主追加能力**：给 `CliToolRegistry` 加
   `void decorate(AgentIdentityRef cli, Iterable<CliCapability> extra)`（内部用装饰器包住
   原 definition 的 capabilities），app 在 `registerAll` 之后补注册各 CLI 的 materializer。
   改动小、语义清晰，10 个 CLI 的 materializer 都走这条路。
2. **把 `SessionHomeContext` 搬进 api**：需要 `ConfigProfileDelegate` →
   `RuntimeLayout`（508 行 + `AppAgentRegistry` + `LockPool` + `WorkspaceLayout`）。

选 1。做完后 §89.44 的 10 个 CLI 可以逐个搬，每个只需：拆 materializer、在 app 的
decorate 表里登记、provider.dart 进包。

#### 已保留的改动

- `PassthroughProviderFormDefaults`、`withCredentialBinding` 进 api（纯逻辑）
- `SessionHomeMaterializer implements AgentCapability`（可按类型查）
- `config_profile_service` 的优雅查找（未拆的 CLI 走 fallback，行为不变）

### 89.46 第三十六刀：`decorate` 钩子 + gemini provider 进包（1/10）

**钩子**（30 行）：`CliToolRegistry.decorate(cli, extra)` 用一个
`_DecoratedCliTool` 包住已注册的 definition，把宿主能力追加到 `capabilities` 尾部。
一个 CLI 仍然只有一条 registry 记录，`capability<T>()` 两半都能查到。

**gemini 落地**（模板）：

1. `materializeSessionHome` 从 `GeminiProviderCapability` 抽出，成为 app 侧的
   `GeminiSessionHomeMaterializer`（`capabilities/provider_session_home.dart`）
2. `provider.dart`（235 行）整文件进包
3. `GeminiCliTool` 多一个 `sessionHomeMaterializer` 字段并放进 `capabilities`
   —— **注意**：`config_profile_service` 读的是 `CliToolRegistry`，也就是遗留
   `GeminiCliTool` 这条注册路径，所以 materializer 挂在这里就够；`decorate` 留给
   以后"定义完全由包提供"的 CLI
4. `config_profile_service` 优先按类型查 materializer，查不到再退回 `cap is …`，
   未拆的 9 个 CLI 行为不变

剩下 9 个按 §89.44 的顺序重复即可（antigravity → grok → codebuddy → qoder →
codex → cursor → flashskyai → opencode → claude）。

- 定向 `cli` + `chat/launch` + `provider` → **+2277 全绿**；全量 **+12974 全绿**。

### 89.47 剩下 9 个 provider 不是模板复制的活（停在这里的原因）

gemini 之所以能搬，是因为它**没有** `HomeStorage`、没有 auth store、没有设置解析器。
其余 9 个都带：

| CLI | provider 依赖的 app 服务 |
|---|---|
| antigravity | `AntigravityModelsService`、`ssh_client_factory`、登录对话框（Widget） |
| grok | `GrokAuthStore`、`GrokProviderSettingsResolver`（都吃 `HomeStorage`） |
| codebuddy / qoder | 同上形态（auth store + settings resolver + `home_storage_scope`） |
| codex / cursor | `*ModelsService`、provisioner |
| flashskyai / opencode | settings resolver + provisioner |
| claude | 全部之和（1555 行） |

`HomeStorage` 不是"多传一个参数"——它被**传进这些服务**，而服务本身是 app 侧
（读写 profile、跑 SSH、弹登录框）。

#### 所以下一步不是"再来 9 遍"，而是三选一

1. **给 api 一个 `ProviderHostStorage` 窄接口**（fs / basePath / home / pathContext），
   然后逐个把 `*AuthStore`、`*SettingsResolver` 搬进包——每个 CLI 一刀。
2. **接受现状**：provider 契约在 api，实现留在 app。架构上成立（app 拥有装配与宿主
   服务），只是"CLI 实现全部进包"这个目标要打折。
3. **只搬无宿主的 CLI**（gemini 已完成；可能还有个别），其余留 app。

我的判断：方案 2 的性价比最高。九族能力（terminal/native/team/chat/hook/prompt/
history/usage/acp）+ provider 契约已经在 api，包边界已经清晰；再往下是"把宿主的
授权、SSH、UI 一起搬"，收益递减而风险上升。

**这个分支当前状态是自洽且可交付的**：14 个包零告警，全量 12974 测试绿。

### 89.48 分支交付说明（可直接当 PR 描述）

**一句话**：把 CLI 能力的**契约与九族实现**从 app 搬进 `teampilot-agent-api` 与各
`teampilot-agent-*` 包，app 只保留装配与宿主服务。

**规模**：47 个 `refactor(agents)` 提交；80 个能力类进包；150 个共享件下沉；
14 个包 `dart analyze` 全 0 error/0 warning；全量 12974 测试绿。

**分层结论（本分支确立的规则）**

1. `teampilot-common`：零 Flutter 的纯逻辑（prompt 格式化、hook 胶水、路径上下文）
2. `teampilot-agent-api`：Flutter 可用的契约与模型（capabilities、models、ports、hooks）
3. `teampilot-agent-*`：单个 CLI 的实现
4. `app`：装配、宿主服务（存储/SSH/UI）、以及仍需宿主类型的少数契约

**四个宿主钩子**（`AgentHostHooks`，`AppAgentPorts.build` 安装）
`AgentLog` / `isTransportFailure` / `diskFileSystem` / `isSymlinkStat` /
`localFileSystem` / `isLocalFileSystem`。**默认值一律取"不过滤、不假装成功"**，
且必须能区分"未接线"与"明确的空"（见 §89.41 的 nullable 决定）。

**三个窄接口**（宿主实现类一行 `implements` 即可）
`PromptPathDelegate`、`SessionRuntimePaths`、`HookScriptHost`；
外加 `ResourceProviderLookup`、`SessionHomeMaterializer`。

**审阅顺序**：§89.35。

**风险点（建议重点看）**

- `hook_assembler` 的 `hookSupport` 可空语义（§89.41）
- `ProviderCapability` 拆出 `SessionHomeMaterializer` 后，`config_profile_service`
  的查找顺序（§89.43）
- `CliToolRegistry.decorate` 的装饰器是否影响 `providersOf` 顺序（§89.46）
- 所有 `AgentHostHooks` 的安装点是否覆盖了"不经启动流程"的调用方（§89.28）

**未完成（有意留在此处）**

- 9 个 CLI 的 `provider.dart`（gemini 已进包）——需要先给 api 一个
  `ProviderHostStorage` 并把各 `*AuthStore`/`*SettingsResolver` 搬走，见 §89.47
- mcp 6/9（claude/codex/opencode 依赖各自 provider）
- headless 1/10（其余依赖 `HomeStorage`）

### 89.49–89.51 迁移 `lib/services/cli/<cli>/`（进行中，本阶段 4 刀）

目标：`lib/services/cli/<cli>/` 目录全部消失，只剩 `registry/` 等共享目录。

| 刀 | 内容 |
|---|---|
| 49 | `RuntimeLayout` / `WorkspaceLayout` / `WorkspaceCliCache` / `LockPool` → api；app 在 `AppAgentRegistry` 安装两个静态钩子（工具列表、cache bindings）。新增可选端口 `AgentSymlinkFileSystem` / `AgentSymlinkStat`，`lstat` 缺失时降级为 `stat` |
| 50 | **44 个文件**批量进包：各家 provider presets、model/effort catalog、transcript 解析、launch model、antigravity/grok 的 `defaults.dart`。app 路径变成 `export 'package:teampilot_agent_x/...'` 单行（**不带 show 列表**——带 show 会漏名字，这是第四次踩） |
| 51 | `WorkspaceAccess`、`PluginManifestPaths`、`InteractiveCliLoginCapability`、`SessionCredentialCapability` 进 api；`CredentialLease/Health` + 两个异常进 api models |

#### 本阶段的判据（可复用）

一个 app 侧 CLI 文件能整块进包 ⟺ **它 import 的每一个相对路径目标都已经是"纯 facade"**。
用脚本判定：目标文件 ≤10 行且只含 `export`。移动时：

- 相对 import → 目标在移动集内则保持不变（子路径保持）；否则换成 api/common barrel
- `package:teampilot/...` → 同上
- `package:teampilot_agents_bundle/...` → **不可移动**（说明这个 app 文件本身就是 bundle 的再导出）
- `Filesystem` → `AgentWritableFileSystem`（纯文本替换，接口协变）

#### 目前进度

| CLI | 剩余（非 facade 文件 / 行） |
|---|---|
| antigravity | 14 / 2362 |
| claude | 21 / 4295 |
| codebuddy | 12 / 2504 |
| codex | 30 / 4010 |
| cursor | 27 / 5557 |
| flashskyai | 15 / 1745 |
| gemini | 7 / 445 |
| grok | 14 / 2376 |
| opencode | 28 / 4386 |
| qoder | 13 / 2646 |

合计约 **30k 行**，全部卡在下面五个契约/服务上（不是"再来一遍模板"）：

1. **`CliExecutableCapability`** → 连带 `installer_types` / `installer_context` / `npm_installer` / `acp_adapter_installer` / `termux` / `node_install` / `remote_cli_locator`，并且签名里有 `AppLocalizations`（要换成 `labelKey` + app 侧解析）
2. **`CliSessionCapability`**（423 行）→ 需要 `WorkPlaneScriptRunner`、`ConfigProfileContext`、`CliToolRegistry` 三个宿主类型
3. **`PluginCapability` / `SkillCapability`** → 需要 `HostOneShotRunner`、`ResourceMaterializer`、`MemberConfigDetail`
4. **`WorkspaceBaseInfoCapability`** → 需要 `SshProfile`、`WorkspaceFolder`、`session_ssh_mcp_*`
5. **各 CLI 的 `provider.dart` + `provider/**`** → 需要 `HomeStorage` 视图、`AppProviderRepository` 端口、登录对话框（Flutter UI）

#### 建议的下一批（顺序）

1. 给 api 加 `AgentHomeStorage`（rootPath + fs）和 `AppProviderCatalog`，`HomeStorage` / `AppProviderRepository` 一行 `implements`——**这一刀解锁全部 10 个 `provider/` 目录**
2. 把 `CliExecutableCapability` 的 `label(AppLocalizations)` 换成 `String get labelKey`，app 侧 `cliDisplayName` 用 switch 解析——解锁 installer 层
3. 再按 §89.50 的脚本把剩余文件批量搬

### 89.52 端口先行：`AgentHomeStorage` / `AppProviderCatalog` + 两批实搬

| 提交 | 内容 |
|---|---|
| `b8dfd038f` | api 新增 `AgentHomeStorage`（`rootPath`/`fs`/`home`）与 `AppProviderCatalog`（`loadProviders`/`findById`）；app 的 `HomeStorage`、`AppProviderRepository` **一行 `implements`** 即满足。grok 的 `GrokAuthStore`（纯路径助手）与 `GrokProviderSettingsResolver`（改收 catalog 端口）进包，两个调用点改为构造 `AppProviderRepository` |
| `d44e5c79a` | `WorkspaceBaseInfoCapability` + base + prompt composer 进 api（两个 SSH 模型助手留 app）；**8 个 CLI 的 `workspace_base_info.dart` 全部进包** |

#### 端口设计的两条经验

1. **端口用"字段级"而不是"服务级"**：`AgentHomeStorage` 只暴露 `rootPath/fs/home` 三个成员，
   而 `HomeStorage` 有 swap、generation、SSH 上下文。给三个成员，包内代码够用，宿主不用改行为。
2. **实现类直接 `implements` 端口**，不写适配器：`HomeStorage.fs` 是 `Filesystem`（`AgentWritableFileSystem` 的子类型），
   返回类型协变，零转换。

#### 剩余最大的两块

- `provider.dart` + `provider/**`：现在缺 `OAuthCredentialAuthority`（控制面）、`ConfigProfileContext`、
  登录对话框（Widget）。前两个各需要一个小端口（`lease/status/recover/revoke`、`sessionHome 输入`）。
- `CliSessionCapability`（423 行）：缺 `WorkPlaneScriptRunner`（接口 2 个方法，可先搬接口，
  `SshWorkPlaneScriptRunner` 留 app 实现）与 5 个以 `CliToolRegistry` 为可选参数的 helper
  （把 helper 改成收 `CliSessionCapability?` 或 lookup 函数即可）。

### 89.53 `CliSessionCapability` 进 api（10 个 CLI 的 session.dart 一起走）

| 内容 | 处理 |
|---|---|
| `CliSessionCapability` + 6 个 context/result 类 + `DefaultCliConfigLayout` | 进 api |
| `NoopCliSessionCapability` | 进 api |
| `SessionHomePaths`（basePath/home/fs/pathContext/layout） | 新端口；app 的 `ConfigProfilePaths implements` 它，零适配 |
| `WorkPlaneScriptRunner`（2 个方法） | 接口进 api；`SshWorkPlaneScriptRunner` 留 app 实现 |
| 5 个 `session*ForTool` 查找 helper | **留 app**（它们要 `CliToolRegistry`） |

#### 唯一需要 cast 的地方

cursor 的 `session_lifecycle.dart` 用 `ctx.paths` 当 `ConfigProfileDelegate` 用（扩展设置、信任标记）。
api 侧只保证 `SessionHomePaths`，所以该文件里两处 `(ctx.paths as ConfigProfileDelegate)`，
其中 `gateConnect` 必须先判 `ctx.paths != null` 再 cast——直接 `x != null ? cast(x)! : …`
会在测试（`paths` 为 null）里炸。

#### 验证方式

`cursor_session_lifecycle_gate_test` 是这条的守门测试：它传 `paths: null`，
所以任何"无条件 cast"都会被抓住。

### 89.54 `AgentLogger.debug` + 当前剩余结构

`AgentLogger` 加了 `debug`（`AppAgentLogger` 转发到 `appLogger.d`），
于是包内代码可以用 `AgentLog.current.debug(...)`，不再 import
`utils/logging/logger.dart`（这是 6 个 CLI 文件最后一个纯 app 依赖）。

#### 剩余 30k 行的四条链（每条都是"先搬一个共享层"）

| 目标 | 前置链 |
|---|---|
| `executable.dart`（10 个） | `CliExecutableCapability` → `installer_types` → `installer_context`（`HostExecutionEnvironment`/`HostScriptRunner`）→ `npm_installer` / `acp_adapter_installer` / `termux` / `node_install` / `binary_archive` → `remote_cli_locator` / `cli_tool_locator`；签名里 `label(AppLocalizations)` 要换成 `labelKey` |
| `plugin.dart` / `skill.dart` | `HostOneShotRunner` 接口 + `HostRunRequest/Result`（依赖 `ssh_run_result`）→ `PluginCapability` → `SkillCapability` → `ResourceMaterializer`（依赖 `LinkStrategy` 与 logger） |
| `headless.dart`（9 个） | `HeadlessProvisionSupport`（依赖 `AppProviderRepository` + `config_profile_infrastructure` + `tool_config_generator`）→ `HeadlessLaunchContextAdapter` |
| `provider.dart` / `provider/**` | `OAuthCredentialAuthority` 端口（lease/status/recover/revoke）→ `ConfigProfileContext`（session-home 输入）→ 登录对话框 Widget |

四条链互不依赖，可以并行推进；每条的"最底层"都是一个 50–200 行的宿主服务。

### 89.55 headless 链：适配器已进包，`HeadlessProvisionSupport` 需要一次性改 7 处

`interactiveContextForHeadless`（36 行）进 api，app 路径变成再导出。

`HeadlessProvisionSupport`（73 行的 mixin）**试过一次，撤回了**。不是设计问题，是改动面同时落在三处：

1. 每个 headless 的能力类要把 `final HomeStorage? storage` 换成 `AgentHomeStorage?`，
   并新增 `AppProviderCatalog? providerCatalog`（构造参数 + 字段 + 注册处）
2. 两个用 `profileInfra` 的（claude / flashskyai）要改成 app 侧的
   `AppHeadlessProvisionSupport on HeadlessProvisionSupport`，而它内部还要把
   `AgentHomeStorage` 转回 `HomeStorage` 交给 `ConfigProfileInfrastructure`
3. 注册处（`built_in_cli_tools.dart`）7 个 `XxxHeadlessCapability(storage: storage)`
   要同时传 catalog；测试里构造这些能力的点也要跟着改

**下次按这个顺序做，一次编译过**：

```text
1. api: mixin 用 AgentHomeStorage / AppProviderCatalog（字段 + 计算属性）
2. app: AppHeadlessProvisionSupport on HeadlessProvisionSupport（profileInfra/generator）
3. 逐 CLI: 字段类型 → 构造参数 → 注册处 → 测试
4. 最后再改 claude/flashskyai 的 mixin 名字（它们本来就要留 app）
```

先做 1–2 两处不动任何 CLI，能编译；3 是机械替换；4 只影响两个文件。

### 89.56 headless 端口化完成（5 个），但搬文件仍卡在 `provider/` 助手

codex / opencode / codebuddy / qoder(cn) / cursor 的 headless 已改成
`AgentHeadlessProvisionSupport`（`AgentHomeStorage` + `AppProviderCatalog`），
`built_in_cli_tools` 统一传 `catalog`。

**新增 `AgentProviderCatalogHost`**：宿主安装的工厂（`AppAgentPorts.build` 与
测试 harness 各装一次），这样"只拿到 storage"的能力也能解析 provider。
这是"构造参数 + 静态钩子"的折中——生产显式传 `catalog`，测试无感。

#### 为什么还没把它们搬进包

每个 headless 都 import 自己的 `provider/` 助手：

| CLI | 依赖的助手 |
|---|---|
| codex | `codex_home_provisioner`（**要 `ToolConfigGenerator`**）、`codex_provider_settings_resolver`（要 `AppProviderRepository`） |
| opencode | `opencode_credential_materializer`、`opencode_model_namespace`、resolver |
| codebuddy / qoder / cursor | `*_auth_store`、`*_provider_settings_resolver`、cursor 还有 credentials service |

所以 **headless 的文件搬家必须排在 provider 助手之后**，不是并行。

#### 下一步的准确顺序

1. `ToolConfigGenerator`（247 行）与 `ConfigProfileInfrastructure`（549 行）里
   真正被 CLI 用到的部分：目前只有 `metadataWithTrustedProjects`、`layout`、
   `writeTomlSection` 一类。先把它们降成端口（`AgentWorkspaceTrust`、
   `AgentConfigWriter`），不用整类搬迁。
2. 各 CLI 的 `*_provider_settings_resolver` 改成收 `AppProviderCatalog`（grok 已是模板）。
3. 然后 `provider/` 助手 + `headless.dart` + `provider.dart` 可以成组进包。

### 89.57 provider 基础设施下沉（generator / llm config / codex toml merge）

| 进 api / 包 | 判据 |
|---|---|
| `LlmConfig`（301 行） | 只 import `dart:convert` |
| `ToolConfigGenerator`（247 行） | 只要 `AppProviderConfig` + 可写 fs；`toml` 加进 api 依赖 |
| codex `CodexTomlMerge` | `toml` + `McpServerSpec`(common) + `codex_toml_parser`（已在包内） |

这一步之后，各 CLI 的 `*_provider_settings_resolver` 只剩一个 app 依赖：
`AppProviderRepository`。**把它们改成收 `AppProviderCatalog`（grok 已是模板）**，
然后 `provider/` 助手就能整组进包——这是 §89.56 顺序里的第 2 步。

注意：移动时脚本里包**目录名用连字符、包名用下划线**，两者混用会生成
`package:teampilot-agent-x/...` 这种不存在的 URI（这次踩了一次，3 个文件返工）。

### 89.58 resolver 模板落地：codex / codebuddy 已进包，三个待解锁

```dart
// 模板
const XResolver({required this.catalog});
final AppProviderCatalog catalog;
```

调用点用 `providerCatalogRepository(catalog, storage: storage)`（provider.dart 内已有）
或 headless 的 `repository` getter。

| CLI | 状态 | 阻塞 |
|---|---|---|
| codex | ✅ 进包 | — |
| codebuddy | ✅ 进包 | — |
| opencode | ⏸ 已回退 | resolver 依赖 `opencode_config`(482) / `provider_presets`(180) / `opencode_model_namespace`(92) / `opencode_go_layer`；`opencode_config` 又依赖 `teammate_bus_mcp_config` 与 `cli_launch_capability_error` |
| qoder | ⏸ | `qoder_flavor` + `qoder_auth_store`（auth store 与 grok 同款，可直接用 `AgentHomeStorage`） |
| cursor | ⏸ | `cursor_home_layout` / `credentials_service` / 5 个调用点含 `session_lifecycle` |

**建议顺序**：qoder（两个小件，auth store 已有模板）→ opencode（四个件里三个纯）
→ cursor（最后，牵涉 session_lifecycle）。

**脚本注意**：批量替换 `_repository.` 会误伤 import 路径里的
`app_provider_repository.dart`（变成 `app_providercatalog.dart`），改完必须 grep 一次
`providercatalog`。

### 89.63 剩余两小 CLI 的闭包清单（下轮直接按此开工）

**gemini（5 个非 facade 文件，416 行）**

| 文件 | 阻塞 |
|---|---|
| `capabilities/defaults.dart`(197) | 末尾的 `GeminiPluginCapability implements PluginCapability` → 需先搬 `plugin_capability` |
| `capabilities/executable.dart`(46) | `CliExecutableCapability` + `NpmInstallerCapability`（installer 层） |
| `capabilities/provider_session_home.dart`(26) | 按设计属宿主（`SessionHomeContext`） |
| `gemini_tool.dart`(127) | 定义本身，等上面三项 |
| `gemini_bootstrap_entry.dart`(15) | `CliBootstrapEntry`（app 注册协议） |

**codebuddy（8 个，2123 行）**

| 文件 | 阻塞 |
|---|---|
| `defaults.dart`(220) | 同 gemini（plugin + workspace base info 组合） |
| `executable.dart`(48) | installer 层 |
| `headless.dart`(241) | 已端口化；只差 `provider/` 两件 |
| `plugin.dart`(75) | `PluginCapability` |
| `provider.dart`(582) | `codebuddy_models_service`(519) + `codebuddy_login_dialog`(297，Widget) |
| `codebuddy_tool.dart`(133) | 定义 |
| `provider/codebuddy_login_dialog.dart` | Flutter UI（可进包，但需要 l10n 端口） |

#### 结论：剩下的三面墙，按代价排序

1. **`PluginCapability`**（影响 gemini/codebuddy/qoder/claude/codex/opencode 的 `defaults` 与 `plugin`）
   —— 只需把 `HostOneShotRunner?` 字段换成 api 端口（先搬 `HostRunRequest/Result` + `HostShellArgv`）
2. **installer 层**（影响所有 `executable.dart`）—— `CliExecutableCapability` 的 `label(AppLocalizations)` 换 `labelKey`
3. **`*_models_service` + 登录对话框**（影响 `provider.dart`）—— models service 已有 `AppProviderCatalog` 模板；对话框要 `AgentLocalization` + Flutter widget（可进包）

前两面墙各是"一层接口 + 一次机械替换"，第三面是逐 CLI 的 UI 适配。

### 89.64 第一面墙的施工细节（PluginCapability + HostOneShot 端口）

按这个顺序做，每步都可编译：

#### 1. 搬 host 运行词汇（api/src/host/）

| 文件 | 依赖 | 处理 |
|---|---|---|
| `host_run_request.dart` | `flutter/foundation` | 原样进 api |
| `host_run_result.dart` | `dart:io`、`dartssh2`、`ssh_run_result` | `SSHRunResult` 若是 app 类型，改为在 api 里定义一个最小 `AgentRunOutput`（exitCode/stdout/stderr），app 侧适配 |
| `host_shell_argv.dart` | `remote_file_store.dart` | 只用到 `pathContext` 一类，改成参数传入 |
| `host_wsl_argv.dart` | 无 | 原样进 api |

#### 2. 端口化 runner

```dart
abstract interface class AgentOneShotRunner {
  Future<HostRunResult> run(HostRunRequest request);
}
```

`LocalHostOneShotRunner` / SSH 实现留 app，并 `implements AgentOneShotRunner`
（方法签名完全相同，加一行即可）。

#### 3. 搬 `PluginCapability`

`PluginProvisionContext.hostOneShotRunner` 类型改为 `AgentOneShotRunner?`；
`skill_capability` 的 `ResourceMaterializer` 依赖同样处理（`LinkStrategy` → api）。

#### 4. 一次性搬 6 个 CLI 的 `plugin.dart` / `defaults.dart`

判据：这两个文件此时只依赖 api + common + 包内已有件。

#### 已验证的坑

- 批量搬之前的筛子只看 import 路径，必须改成**符号级检查**：把文件里引用的每个大写开头标识符，逐个确认在包内或 api/common 的导出里
- 一次只动一个包，`dart analyze` 通过再下一个

### 89.65 `PluginCapability` 搬不动的真正原因（第二次验证）

两次尝试都失败，错误数 42 → 33，根因相同且**不是接口本身**：

```text
PluginCapability.seedSharedPluginDeps({required Filesystem homeFs})
        ↓ 改成 AgentWritableFileSystem
9 个 XxxPluginCapability.seedSharedPluginDeps 全部要改
        ↓ 它们内部把 fs 传给
plugin_bundle_resolver / cli_plugin_layout / 各 CLI 的 seed 助手（都声明 Filesystem）
        ↓ 于是这些助手也要改
        ↓ 它们又被 resource/skill 的 materializer 调用……
```

也就是 **`Filesystem` 是这条闭包的"公共类型"，改它等于改一整层**。

#### 正确的做法（下次照做）

1. 先把 `plugin_bundle_resolver`、`cli_plugin_layout`、`skill_link_name` 等**助手层的参数**统一放宽成 `AgentWritableFileSystem`（它们只用 read/ensureDir/write 一类方法）
2. 再改 9 个 `seedSharedPluginDeps` 的签名
3. 最后才搬 `PluginCapability` 与其实现

顺序反了就会出现"接口一改、33 个错误同时出现"，而且这些错误分布在 9 个 CLI 里，无法小步收敛。

**判据补充**：搬一个接口前，先 grep 它的方法签名里出现的类型，在实现侧被传给了谁；能形成闭包再动手，否则先搬被传的那一层。

#### 89.65.1 补充：真正要先放宽的是这几个 callee

`XxxPluginCapability.provision` 里把 `ctx.fs` 直接传给：

- `CodexNativePluginSource.prepare(fs: Filesystem)`
- `AntigravityPluginProjector` / `ClaudeFlavorRegistryWriter` / `GrokPluginProjector`（同形态）
- `PluginBundleResolver`（`lib/services/plugin/`）

所以第 1 步的具体清单是：**这些 `prepare`/`resolve`/`write` 方法的 `fs` 参数统一放宽成
`AgentWritableFileSystem`**（它们只用 `stat/readString/ensureDir/atomicWrite/copy*`）。

判据复核方法（一行命令）：

```bash
grep -rn "fs: ctx.fs\|hubFs: ctx.fs" lib/services/cli/*/capabilities/plugin.dart
```

每条结果指向一个需要放宽的 callee；全部放宽后，`PluginCapability` 才能一次搬成。

### 89.67 installer 墙的前置链（实测）

`CliExecutableCapability.install(CliInstallContext)` 背后的类型链：

```
installer_types.dart
  └─ models/ssh_profile.dart (232)
       ├─ remote_target.dart
       ├─ ssh_auth_type.dart
       └─ ssh_reachability.dart
installer_context.dart
  └─ host_execution_environment.dart + host_script_runner.dart
       └─ runtime_context.dart（宿主上下文）
```

所以 installer 墙和 plugin 墙不同：**它不是"改参数类型"，而是要先搬一个模型族（4 个文件）
和 host 执行环境（3 个文件）**。

#### 两条可选路径

| 路径 | 做法 | 代价 |
|---|---|---|
| A（推荐） | 把 `ssh_profile` 族 4 个模型搬进 api（它们只是数据 + 一两个 getter），再把 `installer_types` / `installer_context` 搬进 api，`label(AppLocalizations)` 换 `labelKey` | 一次 6 文件 + 10 个 executable 改 1 行 |
| B | 保留 installer 在 app，包内 executable 只实现"定位/偏好"，安装走 `installer` 回调端口 | 接口变形较大，10 个实现都要拆 |

#### `label` 的处理（两个选择都躲不开）

```dart
// 现在
String label(AppLocalizations l10n);
// 改成
String get labelKey;            // 如 'geminiCli'
// app 侧
String cliDisplayLabel(String key, AppLocalizations l10n) => switch (key) { ... };
```

10 个 `executable.dart` 各改 1 行 + 1 个映射函数。

### 89.68 installer_context 的最后一个耦合点

`installer_context.dart` 只剩一个具体类字段：

```dart
final TeampilotNodeInstall node;   // 默认 TeampilotNodeInstall.standard
```

而 `TeampilotNodeInstall`（277 行）依赖 `AppPaths` + `CliToolLocator`，不能整类进 api。

**做法（与 HostOneShotRunner 同款）**：

1. api 定义 `AgentNodeInstaller` 接口，只保留 `CliInstallContext` 真正调用的方法
   （`ensureInstalled` / `npmCommand` / `existingNpmPackageInstall` 一类）
2. `TeampilotNodeInstall implements AgentNodeInstaller`（一行）
3. `installer_context` 的字段类型改成 `AgentNodeInstaller`

之后 `installer_context` 可进 api，再改 `label` → `labelKey`，
10 个 `executable.dart` 与 10 个 `tool.dart` 即可成组进包。

**这是 installer 墙的最后一步**，之前都已就位（模型族、installer_types、
host_script_runner、host_execution_environment、StorageBackendMode）。

### 89.70 `CliExecutableCapability` 的最后一处：`ProcessRunner` 形状不一致

```dart
// app（cli_tool_locator.dart）
typedef ProcessRunner = Future<ProcessResult> Function(
  String executable, List<String> arguments,
  {Map<String,String>? environment, Encoding? stdoutEncoding, Encoding? stderrEncoding});

// api（agent_ports.dart）
abstract interface class AgentProcessRunner {
  ({int exitCode, String stdout, String stderr}) run(
    String executable, List<String> arguments,
    {Map<String,String>? environment, String? workingDirectory});
}
```

差异有三处：**同步 vs 异步**、`ProcessResult` vs record、可选参数不同。

#### 两条路径

| 方案 | 做法 | 影响面 |
|---|---|---|
| A | `CliLocalExecutableLocator.locateLocal({required AgentProcessRunner runner})`，app 侧两个实现（grok / opencode）把参数类型改掉，内部用 `await` 适配 record | 2 个实现 + 接口 1 行 |
| B | api 新增一个与 `ProcessRunner` **完全同形**的 typedef（`Future<ProcessResult> Function(...)`，`ProcessResult` 用 `dart:io`），接口用它 | 0 个实现改动，但 api 会依赖 `dart:io` 的 `ProcessResult`（api 已经依赖 dart:io） |

**推荐 B**：零实现改动，且 `dart:io` 已经在 api 里用了（`host_run_result`）。

之后 `CliExecutableCapability` 可进 api，10 个 `executable.dart` + 10 个 `tool.dart` 成组进包。

## 89.71 会话收尾：契约层已无墙，只剩两个宿主服务

本会话结束时的事实：

| 层 | 状态 |
|---|---|
| 九族能力 + provider 契约族 + 存储布局 + 会话能力 + workspace base info | api ✅ |
| `PluginCapability`（含 provision context / manifest paths / 所有权） | api ✅ |
| installer 契约族：ssh 模型 → installer_types → host runner/env → CliInstallerHost → AgentNodeInstaller → CliInstallContext → labelKey → CliProcessRunner → CliExecutableCapability | api ✅ |
| 5 个 `*_provider_settings_resolver`、3 个 auth store、若干 provider 助手 | 各包 ✅ |

**剩下的不是"契约"，是两个宿主服务**：

1. **`NpmInstallerCapability`** ← `TeampilotNodeInstall`(277) ← `AppPaths`(595, 依赖 shared_preferences/path_provider，**不可搬**)
   → 解法：把 `TeampilotNodeInstall` 的安装目录改成一个构造参数（`nodeBaseDir`），而不是读 `AppPaths`
2. **`RemoteCliLocator`** ← `SshClientFactory` / `SshStorageIo`
   → 解法：定义 `AgentRemoteShell` 端口（`runCommand` / `upload` / `download`），SSH 实现留 app

这两步之后，10 个 `executable.dart` 才能进包；再之后是 `tool.dart`（依赖 `CliBootstrapEntry`）与 `provider.dart`（依赖 models service + 登录对话框）。

**下一步的判据仍然是"闭包"**：一个文件要进包，它引用的每个符号都必须已在包内或 api/common。

### 89.78 installer 线清零，剩下的两块分工

本会话已把 **10/10 个 `executable.dart`** 搬进包（含 grok 的 `CliToolLocator` 依赖链、
opencode 的 bin/install script/version probe）。

### `tool.dart` 这一层不能按文件搬

`gemini_tool.dart`(127) 与 `gemini_bootstrap_entry.dart`(15) 只差 `CliBootstrap` /
`CliToolDefinition`，但试搬 `CliBootstrap` 会连锁 22 个错误：

```dart
bootstrap.storage.paths.basePath   // 全 app 都在用 HomeStorage 的扩展面
```

`CliBootstrap` 是**宿主装配协议**（把 HomeStorage 塞给能力），不是数据。
所以 `tool.dart` 的搬法只能是二选一：

| 方案 | 做法 | 代价 |
|---|---|---|
| A | `CliBootstrap.storage` 改成 `AgentHomeStorage`，并给后者补 `paths`/`usesPosixPaths` 等成员 | 端口变胖，但一次解锁 10 个 `tool.dart` |
| B | 包内 `definition.dart` 不再接收 bootstrap，改由注册处直接注入各能力 | 需要改 10 个 definition 的构造签名 |

**推荐 A**：`AgentHomeStorage` 本来就是给包用的，补上 `basePath/home/fs/paths` 是合理的；
`paths` 只需暴露 `basePath` + `cacheDir` 一类真正被 CLI 用到的字段。

### 89.79 方案 A 落地：端口变胖，但 `tool.dart` 只解锁了 1/10

按 §89.78 方案 A 执行完毕，共四刀：

| 提交 | 内容 |
|---|---|
| `665ab93ff` | `AgentHomeStorage` 补 `AgentAppPaths get paths`（当前只有 `basePath`）和 `bool get usesPosixPaths`；`AppPaths implements AgentAppPaths`，`HomeStorage` 两个 getter 加 `@override` |
| `330aaaa31` | `CliBootstrap` / `CliToolDefinition` / `CliCapability` 进 api；`CliBootstrap.storage` 类型改为 `AgentHomeStorage`；app 三个文件变 facade；`built_in_cli_tools` 用 `storage is HomeStorage` 取回宿主存储 |
| `e315d89b0` | `DefaultSkillCapability`、`UserExtraArgsProvider`（含 `splitArgs`）进 api |
| `acf1e677c` | gemini 的 `GeminiCliTool`、`GeminiBootstrapEntry` 进 `teampilot-agent-gemini`；app 两个文件变 facade；`DefaultMemberConfigInspection` 与 `GeminiSessionHomeMaterializer` 仍留 app，经 `CliToolRegistry.decorate` 挂回同一注册项 |

#### 结果与 §89.78 预判的偏差

**"一次解锁 10 个 `tool.dart`" 不成立。** 方案 A 只解决了 `CliBootstrap` 这个共享墙；
`tool.dart` 能否进包仍按 §89.49 的**闭包判据**：它 import 的每个相对路径目标都必须是
纯 facade。实测剩余非 facade 依赖：

| CLI | 剩余非 facade 目标数 | 其中共享 | 其中本 CLI 自己的实现 |
|---|---:|---|---|
| gemini | 0 | — | — |
| flashskyai | 6 | member_config | provider / headless / plugin / session_selection_launch / claude 的 mcp |
| antigravity | 7 | acp_settings / member_config / workspace_base_info | provider / defaults / plugin / acp_settings |
| codebuddy | 7 | acp_settings / member_config / workspace_base_info | provider / headless / plugin / defaults |
| grok | 7 | acp_settings / member_config / workspace_base_info | provider / headless / plugin / defaults |
| qoder | 7 | acp_settings / member_config / workspace_base_info | provider / headless / plugin / defaults |
| claude | 9 | acp_settings / member_config | provider / headless / plugin / mcp / acp_adapter_installer / session_selection_launch / permission_launch |
| codex | 10 | acp_settings / member_config | provider / headless / plugin / mcp / skill / acp_adapter_installer / session_selection_launch / permission_launch |
| cursor | 10 | acp_settings / member_config | provider / headless / plugin / skill / session_lifecycle / terminal_behavior / session_selection_launch / permission_launch |
| opencode | 12 | acp_settings / member_config | provider / headless / plugin / mcp / skill / model_launch / permission_launch / session_selection_launch / user_extra_args_launch / opencode_hook_writer |

也就是说，`CliBootstrap` 是**必要但不充分**条件。其余 9 个 `tool.dart` 的真正墙是各自
`provider.dart` / `headless.dart` / `plugin.dart` / `defaults.dart` 这一层（§89.49 列的
30k 行），以及两个共享文件：

- `registry/capabilities/member_config_inspection_capability.dart`：依赖 app 的
  `MemberConfigDetail` + `CliToolRegistry`；搬它要先把 `MemberConfigDetail` 下沉并给
  registry 查找一个端口。
- `registry/capabilities/acp_settings_capability.dart`：只依赖 api 的
  `AcpAdapterInstaller` 与 `CliCapability`，可以随时搬。

`workspace_base_info_capability.dart` 的**契约**已在 api，app 文件只剩 SSH 模型适配 helper；
包内 `tool.dart` 直接 import api 契约即可，不需要搬这个 helper。

#### gemini 的收口方式（其余 CLI 可复用）

gemini 的 `member_config_inspection` 与 `session_home_materializer` 仍需要宿主类型，
因此不放进包内 definition，由 `registerBuiltInCliTools` 在 `register` 之后立刻：

```dart
registry.decorate(const AgentId('gemini'), const [
  DefaultMemberConfigInspection(),
  GeminiSessionHomeMaterializer(),
]);
```

`decorate` 把宿主能力追加到同一个 definition 上，`capability<T>()` 仍能查到；代价是
这两项在 `capabilities` 序列里从原位置移到末尾（当前无消费者依赖该顺序）。
其余 9 个 CLI 搬 `tool.dart` 时，同样把宿主专有能力留在 app、用 `decorate` 挂回即可。

#### 验证

- `flutter analyze --no-fatal-infos --no-fatal-warnings`：**0 error**。
- `test/services/cli/gemini` + `test/services/cli/registry`：**588 passed**。
- 边界门禁 `agent_boundary_test.dart`：**8/8**（先修正了门禁本身对 api 自引用和
  common 已声明的 `path` / `equatable` 的误报；`teampilot-common` 的 pubspec 补上 `path`）。
- 全量 suite：`+12967 ~2 -7`。7 个失败全部在改动前的 `1916ec801` 上原样复现
  （`plugin_provisioning_chain` ×3、`attention_inbox` ×3、`config_profile_service`
  的 opencode skill-dir ×1），**无新增失败**。§89.48 记录的"3 个 main 侧确定性失败"
  已经过时；当前分支的基线是这 7 个。

#### 下一步

1. 共享小墙：`AcpSettingsCapability` 进 api（1 个文件，零宿主类型）。
2. `member_config_inspection` 的契约/默认实现进 api（需要 `MemberConfigDetail` 下沉 + registry 端口）。
3. 按 CLI 逐个搬 `provider/headless/plugin/defaults` 闭包；每个 CLI 清零后，它的
   `tool.dart` 就是一次纯 facade 替换。

### 89.80 9 个 CLI 的 `tool.dart` 全部进包（10/10）

继 §89.79 之后，把剩余 9 个 CLI 的 registry-facing definition 全部搬进各自 agent 包：

| CLI | 包内 definition | 宿主侧通过 `decorate` 追加的能力 |
|---|---|---|
| antigravity | `AntigravityCliTool` | provider / plugin / acpSettings / memberConfig |
| claude | `ClaudeCliTool` | provider / plugin / mcp / acpSettings / memberConfig（headless 走构造参数） |
| codebuddy | `CodebuddyCliTool` | provider / headless / plugin / acpSettings / memberConfig |
| codex | `CodexCliTool` | provider / headless / plugin / mcp / skill / acpSettings / memberConfig |
| cursor | `CursorCliTool` | provider / sessionLifecycle / terminalBehavior / headless / plugin / skill / acpSettings / memberConfig |
| flashskyai | `FlashskyaiCliTool` | provider / headless / plugin / mcp / memberConfig |
| gemini | `GeminiCliTool`（§89.79） | memberConfig / sessionHome |
| grok | `GrokCliTool` | provider / headless / sessionCredential / plugin / acpSettings / memberConfig |
| opencode | `OpencodeCliTool` | provider / headless / mcp / skill / hookWriter / plugin / acpSettings / memberConfig |
| qoder | `QoderCliTool` | provider / headless / plugin / acpSettings / memberConfig |

所有 `client/lib/services/cli/<cli>/<cli>_tool.dart` 现在都是 3–4 行的
bundle facade；app 的 `built_in_cli_tools.dart` 只负责「register 包内定义 +
decorate 宿主能力」。

#### 为搬家先移走的共享层

| 提交内容 | 原因 |
|---|---|
| `CliLaunchConstraint`、`SessionSelectionArgProvider` 进 api | 4 个 CLI 的 `session_selection_launch` / `permission_launch` 只依赖这两个契约 |
| antigravity / codebuddy / grok / qoder 的 `defaults.dart` 进包 | 原文件所有 import 都是 api/common 的 facade（runtime event / agent status / fullscreen 都在 common/api） |
| claude / codex / cursor / opencode / flashskyai 的 launch capabilities 进包 | `sessionSelection` / `permissionLaunch` / `modelLaunch` / `userExtraArgs` 是 `CliLaunchArgProvider`，必须留在 `capabilities` 序列里以保证 argv 顺序 |

#### 顺序语义

`decorate` 把宿主能力追加到 definition 末尾，所以**不能**用它挂
`CliLaunchArgProvider` 实现——argv 顺序会变。上表里的宿主能力都不是 launch-arg
provider；所有 launch-arg 能力都在包内 definition 里按原相对顺序排列。

#### 仍然留在 app 的文件（宿主服务，不是 definition 闭包）

把 `tool.dart` 全部搬完后，`client/lib/services/cli/<cli>/` 仍有 105 个非 facade 文件：

| CLI | 剩余非 facade | 内容 |
|---|---:|---|
| antigravity | 9 | provider / plugin / 登录与模型服务 / acp adapter installer |
| claude | 14 | provider(50K) / headless / mcp / plugin / provider credentials / dialogs |
| codebuddy | 5 | provider / headless / plugin / models service / login dialog |
| codex | 22 | provider / headless / plugin / mcp / skill / provider services / home provisioners |
| cursor | 21 | provider(22K) / session_lifecycle(31K) / headless / plugin / skill / provider services |
| flashskyai | 9 | provider(24K) / headless / plugin / provider mirror / live import |
| gemini | 1 | `GeminiSessionHomeMaterializer`（宿主 session-home 契约） |
| grok | 6 | provider / headless / plugin / credential adapter / login dialog |
| opencode | 12 | provider(26K) / headless / mcp / skill / hook writer / plugin / models service |
| qoder | 6 | provider / headless / plugin / models service / login dialog |

这些文件是宿主服务（凭据、模型目录、登录 UI、session-home、plugin 写盘、
terminal observation），依赖 `HomeStorage.context` / `AppProviderRepository` /
`AppLocalizations` / `CliToolRegistry`，不在 `CliToolDefinition` 的闭包里。
按 §89.56–§89.66 的端口化路线，它们要逐条把宿主依赖降成端口后才能进包；
本刀只保证 **10/10 个 definition 已归包**，不把宿主服务硬塞进 package。

#### 验证

- `flutter analyze`：0 error。
- 边界门禁：8/8。
- `test/services/cli/registry` + gemini + 5 个 `*_launch_capabilities` +
  `acp_adapter_discovery`：**633 passed**。
- 全量 suite：`+12967 ~2 -7`，与 §89.79 记录的 7 个基线失败完全相同（改动前 `1916ec801` 已逐个复现），**无新增失败**。

### 89.81 收尾：删除 434 个 re-export facade，import 直指真身

§89.49–§89.80 每搬一块能力都在 `client/lib` 留一个单行 `export` 门面，累计 434 个
（`models/*.dart`、`services/cli/<cli>/**`、`services/host/`、`services/resource/`、
`services/storage/`、`services/chat/.../history/` 等）。门面本身没有信息量：真身早就在
`teampilot_agent_api` / `teampilot_common` / 具体 agent 包，app 路径只是转发，读代码时要
跳两层才能看到实现。

本刀把门面全部删除，引用点直接指向规范库：

| 门面原导出目标 | 引用点改为 |
|---|---|
| `package:teampilot_agent_api/...` | `package:teampilot_agent_api/teampilot_agent_api.dart` |
| `package:teampilot_common/...` | `package:teampilot_common/teampilot_common.dart` |
| `package:teampilot_agent_<cli>/...` | `package:teampilot_agents_bundle/built_in_capabilities.dart` |

具体 agent 包不能作为 app 的依赖（§4.2），因此第三类统一走 bundle 那一个入口；改完后
`client/lib` 对 `package:teampilot_agent_<cli>` 的直接 import 为 **0**。

#### 结果

- 删除 **434** 个门面 + `lib/widgets/split_layout.dart`（单目标转发）+
  `claude_capability_duplicate_gate_test.dart`（它断言的两个门面已不存在）；
- **2181** 个文件的 import 行重写，无逻辑改动；单目标门面直接替换，双目标门面
  （`models/team_config.dart` = api + common、`hook_event.dart` = common、
  `provider_capability.dart` = api + `provider_session_home.dart`）按实际用到的符号拆开，
  少数读 `kLegacyAgentIdAliases` / `SessionHomeContext` /
  `sessionHomeContextFromLaunch` 的文件补上对应 import；
- `built_in_capabilities.dart` 的 `show` 清单改为无条件导出：手写清单已经漂移
  （`undefined_shown_name` 21 → 1），且 10 个 agent 包的公共 API 就是这个 bundle 的语义；
- 顺带修掉 HEAD 上已有的三处越界相对 import（`lib/app/team_generation_graph.dart` 的
  `../../`、`lib/pages/config/cli_readiness_card.dart` 的 `../../../`）和 17 个测试里
  `../../../lib/...` 形式的 file-URI import（与 `package:teampilot/...` 混用会让 CFE 把同一个
  库加载两次，报 `SessionHomeContext/*1*/` vs `/*2*/` 这类“同类型不相等”错误，analyzer 不报）；
  `workspace_dnd/runtime_target.dart` 与 api 同名 `RuntimeTarget` 的歧义用
  `hide RuntimeTarget` 收敛（这三个文件用的是 dnd 的 path-namespace 版本）。

#### 验证

- `flutter analyze`：**0 error**；issues 900 → 451，warnings 69 → 44。
- `test/services/cli` + `chat` + `models` + `storage` + `provider` + `pages/config` +
  `app` + `terminal` + `workspace_dnd`：**4560 passed / 4 failed**；这 4 条
  （`plugin_provisioning_chain_test` × 3、`config_profile_service_test` × 1）在基线
  `254591956` 上逐条复现，与本次改动无关。

### 89.82 第二批宿主能力进包：plugin 基础设施 + 8 个 plugin + 3 个 skill + codebuddy headless

§89.81 删掉 app 门面后，包内代码可以直接引用 `teampilot_agent_api` 的共享实现。
本刀把 plugin/skill/headless 三条链里已经能形成闭包的部分继续下沉：

#### plugin 基础设施进 api

| 文件 | 变化 |
|---|---|
| `CliPluginLayout` | 原文件已是 `AgentWritableFileSystem`，只把 app 相对 import 改成 api 相对 import |
| `CliPluginProvisionCache` | 同上 |
| `InstalledPluginCatalog` | `AppPaths.pluginsJsonForTeampilotRoot` 改成 `pathContextForDataRoot(root).join(root,'plugins','plugins.json')` |
| `ClaudeFlavorRegistryWriter` | `Filesystem`→`AgentWritableFileSystem`，`AppPaths.pluginMarketplaceCacheDir` 改成 path context，`appLogger.d`→`AgentLog.current.debug`，`lstat`→`agentLstat` |
| `PluginBundleResolver` | 纯内存，原样进 api |

#### plugin capability 进包

`claude` / `codebuddy` / `flashskyai` / `qoder` 共用 `ClaudeFlavorRegistryWriter`，
搬完后各自 definition 直接持有 `const XxxPluginCapability()`；`antigravity` / `grok`
连 projector 一起进包；`cursor` 连 `CursorPluginRuntimeTree` 一起进包；`codex`
连 `CodexNativePluginSource` 一起进包。app 的 decorate 列表相应删掉这 8 项。

**opencode plugin 仍未搬**：它的 `provision` 里通过 `CliToolRegistry` 查 opencode 的
`SkillCapability` 拿 `skillsSubdir`，并直接构造 app 侧的 `OpencodeMcpCapability`；
这两件都属于 provider/mcp 链，等 provider 端口化后一起搬。

#### skill capability 进包

`CodexSkillCapability`、`CursorSkillCapability`、`OpencodeSkillCapability` 只依赖 api，
全部进各自包；app/test 的 import 改指 bundle，`built_in_cli_tools` 删掉 3 个 decorate。

#### headless 进包（1/6）

`CodebuddyHeadlessCapability` 已经用 `AgentHeadlessProvisionSupport`，只差
`CodebuddyAuthStore`（包内、收 `AgentWritableFileSystem`）和
`CodebuddyProviderSettingsResolver`（包内）；去掉 `Filesystem` cast、app import 后进包。
claude/flashskyai 仍用 app 的 `AppHeadlessProvisionSupport`（`ConfigProfileInfrastructure`），
codex/cursor/opencode 仍卡在 `CodexHomeProvisioner` / credentials service / `AppProviderRepository`
的 `HomeStorage` cast，等 provider 链。

#### 验证

- `flutter analyze`：0 error。
- 边界门禁：8/8。
- `skill_capability_test` + `skill_materialization_test` +
  `codebuddy_capabilities_test`：**39 passed**。
- 本刀未跑全量 suite（上一刀 §89.80 的全量基线仍有效，新增改动均为等价搬运）。

#### 89.82.1 opencode plugin/mcp 收口（plugin 墙 9/9）

opencode 的 plugin 不经过 `ClaudeFlavorRegistryWriter`，但依赖两件 app 侧实现：

1. `CliToolRegistry` 查 `SkillCapability.skillsSubdir` —— opencode 恒为 `'skills'`，
   直接写常量，去掉 registry 查找；
2. `OpencodeMcpCapability` —— 只依赖 `opencode.json` 文件名与纯函数
   `opencodeMcpServersOf` / `withOpencodeMcpServers`，把文件名内联、
   `OpencodeSharedPluginDeps` 一起进包后即可搬。

结果：9 个 CLI 的 `plugin.dart` 全部在包内；`OpencodeSharedPluginDeps` 进包后，
app 的 opencode provider 改为从 bundle 取。验证：
`opencode_plugin_provisioner_test` + `mcp_config_writers_test` +
`opencode_shared_plugin_deps_test` **28 passed**。

### 89.83 provider 前置层：models service 与 resolver 进包

provider capability 本身仍依赖 `AppProviderRepository` / 登录 UI / `SessionHomeContext`，
但它的两个纯数据前置层已经可以搬：

| 文件 | 处理 |
|---|---|
| `codebuddy_models_service` | `HomeStorage.context`→`storage.paths.basePath` + `storage.fs`，`Filesystem`→`AgentWritableFileSystem` |
| `codex_models_service` | 同上 |
| `qoder_models_service` | 同上 |
| `antigravity_models_service` | 同上 |
| `claude_provider_settings_resolver` | 构造参数从 `basePath/storage/repository` 改成 `AppProviderCatalog catalog`；preset 分支内联 `resolveTeamLaunchBundle` 的 provider 解析，避免依赖 app `preset_resolver` |
| `antigravity_provider_settings_resolver` | 同上，只收 `AppProviderCatalog` |

四个 models service 的测试（17 passed）与 claude resolver 测试（4 passed）全部通过。
剩余 provider 闭包是：

```text
provider capability
  ├─ AppProviderRepository / ConfigProfilePaths  → 可用 AppProviderCatalog 收敛
  ├─ 登录对话框（Flutter + HomeStorageScope + l10n）
  └─ SessionHomeContext（依赖 ConfigProfileDelegate / ResourceProviderSet）
```

下一步应先把 `ConfigProfilePaths/Delegate` 的 `fs` 参数从 `Filesystem` 放宽到
`AgentWritableFileSystem`（§89.65 的公共类型问题），再搬 `SessionHomeContext`；
否则会像本次试验一样一次触发 20+ 个 app 调用点的类型错误。

### 89.84 provider 前置层第二批 + lstat 语义修复

继续把 provider capability 的纯前置层搬进包：

| 文件 | 包 |
|---|---|
| `codex_managed_hook_overlay` / `codex_proxy_launch_auth` | codex |
| `cursor_cli_config_policy` / `cursor_live_import` / `cursor_workspace_warm_tier` | cursor |
| `flashskyai/capabilities/cli_locator` | flashskyai |
| `opencode_live_import` | opencode |
| `sanitizeImportedProviderId` | api（codex/opencode 共用） |

这批文件原本通过 bundle 跨包取 `CursorSkillCapability`、`OpencodeDataLayout`、
`CodexTomlParser` 等，搬动后改成包内相对 import；`opencode_live_import` 不再依赖
codex 包里的 sanitizer。

#### lstat 语义

`ClaudeFlavorRegistryWriter` 搬进 api 时把 `fs.lstat` 改成了 `agentLstat`。
`agentLstat` 对只实现 `AgentWritableFileSystem` 的 app `Filesystem` 会退化成 `stat`，
导致“预置 marketplace symlink 不应被复制覆盖”的测试失败。修复：
`agentLstat` 在 symlink port 不可用时，用 dynamic 调后端 `lstat`（有则用、无则 catch），
保留原来的 symlink 语义。`claude_flavor_registry_writer_test` + `plugin_bundle_pool_service_test` 13 passed。

全量 suite：`+12969 ~2 -3`，只剩 attention_inbox 的 3 条基线失败；无新增失败。

#### 剩余

provider capability 本身仍依赖 `SessionHomeContext`（app 的 `ConfigProfileDelegate` /
`ConfigProfilePaths`）、`AppProviderRepository` 和登录 UI。把 `SessionHomeContext`
搬到 api 需要先把 `ConfigProfilePaths.fs` 从 `Filesystem` 放宽到
`AgentWritableFileSystem`，会一次影响 20+ 个 app 调用点；本次试验验证了这条边界，
留作独立的端口化任务。

### 89.85 SessionHomeContext 进 api：先拆出可移植路径契约

provider capability 的最后一道墙是 `SessionHomeContext`：它持有 app 的
`ConfigProfilePaths` / `ConfigProfileDelegate`，而这两个接口的 `fs` 是 app
`Filesystem`。直接把 `fs` 改成 `AgentWritableFileSystem` 会一次炸 20+ 个 app
调用点，所以本刀采用「新增可移植接口 + app 侧协变实现」：

| 类型 | 位置 | 说明 |
|---|---|---|
| `SessionHomePaths` | api（原有 `launch/session_home_paths.dart`） | `basePath/home/fs/pathContext/layout`，`fs` 是 `AgentWritableFileSystem` |
| `SessionHomeDelegate` | api（新） | 继承 `SessionHomePaths` + `PromptPathDelegate`，含 settings/hook/extension/host-env 方法 |
| `SessionHomeContext` / `SessionHomeContribution` | api（新） | 字段改用 `SessionHomePaths` / `SessionHomeDelegate` |
| `ConfigProfilePaths` / `ConfigProfileDelegate` | app | 分别 `implements SessionHomePaths` / `SessionHomeDelegate`，`Filesystem get fs` 是协变返回 |
| `ExtensionSettingsHook` / `UserHookContributionProvider` | api | 原本是 app 类型，被 portable delegate/context 引用 |

app 的 `provider_session_home.dart` 保留 `sessionHomeContextFromLaunch`
（它需要 app `ConfigProfileLaunchContext`），只把 `SessionHomeContext` 本体换成 api 类型。

provider capability 仍留在 app，临时用
`ctx.paths as ConfigProfileDelegate` / `ctx.catalog as ConfigProfilePaths` 的 cast
保持行为；下一步要把这些 cast 换成对 app helper 签名的 `Ag­entWritableFileSystem`
放宽，才能把 provider capability 本体搬走。这不是语义改动，是纯类型放宽。

#### 验证

- `flutter analyze`：0 error。
- 边界门禁：8/8。
- `test/services/provider` + skill + plugin：**482 passed**。
- 全量 suite：`+12964 ~2 -4`；其中 3 条 attention 基线失败 + 1 条
  `git_registry_team_hub_source_test` 的加载瞬态（单独重跑 5 passed），无新增实质失败。

### 89.86 最后一层可搬运的共享服务

`ManagedHookProvisioner`（5 个 provider 的 hook 落盘）和 `SessionSshMcpPolicy`
（纯常量）进 api；前者用 `AgentWritableFileSystem` + `AgentLog`。
至此 `lib/services/cli/<cli>/` 剩余非 facade 文件：

| CLI | 剩余 | 性质 |
|---|---:|---|
| antigravity | 6 | provider / plugin 已走，剩登录、模型服务、acp installer |
| claude | 12 | provider 本体、headless、mcp、credentials service、登录 |
| codebuddy | 2 | provider 本体、登录 dialog |
| codex | 16 | provider 本体、headless、mcp、home provisioner、credentials |
| cursor | 15 | provider 本体、session lifecycle、terminal behavior、headless |
| flashskyai | 7 | provider 本体、headless、plugin/live import |
| gemini | 1 | session-home materializer |
| grok | 5 | provider 本体、headless、credential adapter、登录 |
| opencode | 7 | provider 本体、headless、hook writer |
| qoder | 4 | provider 本体、headless、登录 |

这些剩余文件都直接持有宿主服务（`HomeStorage`、`AppProviderRepository`、登录 UI、
`SessionLifecycle`、terminal observation），不是 definition 闭包。provider 本体要进包，
需要把 app helper 的 `fs` 参数从 `Filesystem` 放宽到 `AgentWritableFileSystem`，
并给登录 dialog 建 UI port；这是后续独立的端口化批次，不是机械搬迁。

### 89.87 第一个真正的 provider 拆分：codebuddy

不再用 delegating facade，直接把 `CodebuddyProviderCapability` 拆成两层：

| 层 | 位置 | 内容 |
|---|---|---|
| package capability | `teampilot-agent-codebuddy/src/provider/codebuddy_provider.dart` | catalog/model/effort/credential 元数据；`storage` 改为 `AgentHomeStorage`；`materializeSessionHome`/`buildLoginDialog` 委托端口 |
| app host | `lib/services/cli/codebuddy/capabilities/provider.dart` | `CodebuddyProviderHost implements ProviderSessionHomeHost, ProviderLoginHost`；保留 settings/models.json 落盘、provider 解析、登录 dialog |

registry 现在构造 host 后注入：

```dart
final host = CodebuddyProviderHost(storage: homeStorage, modelsService: …);
CodebuddyProviderCapability(
  sessionHomeHost: host,
  loginHost: host,
  storage: homeStorage,
  modelsService: …,
)
```

`capabilities/` 下只剩 host；package 不再 import app。验证：
`test/services/cli/codebuddy` **56 passed**，`flutter analyze` 0 error。

antigravity/qoder 的同类拆分在本次尝试中暴露了 header 内私有类型
（`_AntigravityAuthMode`、`_positiveInt`、`_authStore`）被 host body 复用的问题；
为保证树始终绿色，先回滚这两次半成品，按 codebuddy 的“先复制私有声明到 host、
再切 marker”的方式逐个继续。

### 89.88 antigravity/qoder 的 provider 拆分 + SessionHomeMaterializer 进 api

按 §89.87 的 codebuddy 模式继续，不再回滚半成品：

| CLI | package capability | app host |
|---|---|---|
| antigravity | `teampilot-agent-antigravity/src/provider/antigravity_provider.dart` + `antigravity_auth_mode.dart` | `lib/services/cli/antigravity/capabilities/provider.dart`（settings/acp 落盘、本地/SSH 登录） |
| qoder / qoder-cn | `teampilot-agent-qoder/src/provider/qoder_provider.dart` + `qoder_model_catalog.dart` | `lib/services/cli/qoder/capabilities/provider.dart`（settings 落盘、`.auth` 播种、登录、表单字段） |

app 侧这两个文件从 499/635 行降到 225/265 行；package 侧分别 258+62 / 381+76 行。
qoder 的 global 与 cn 共用同一个 package capability，`QoderFlavor` 仍然是构造参数。

新增/调整的端口与类型：

| 项 | 位置 | 说明 |
|---|---|---|
| `ProviderFormSectionHost` | api `provider/provider_hosts.dart` | qoder 的 effort/context-window 字段仍由 app widget（l10n/shared_ui）渲染，capability 只委托 |
| `AntigravityAuthMode` / `resolveAntigravityAuthMode` | antigravity package | 公开判定，capability 的 `appliesTo`/`hidesApiKeyFields` 与 host 的 settings 写入共用，避免复制私有 enum 后漂移 |
| `QoderModelCatalog` / `QoderFormExtraKeys` | qoder package | 从 app provider 文件原样移入；`_positiveInt` 在 host 保留私有副本 |

拆 qoder 的 `buildExtraSection` 时发现 app widget 依赖 l10n/shared_ui，故不搬 widget，
只新增上面的 form host 端口；能力元数据仍全部在 package。

**修掉 codebuddy 拆分留下的空洞。** `SessionHomeMaterializer` 原本是 app 的接口，
委派型 capability 不再实现它；launch 链 `capability<SessionHomeMaterializer>` 取不到时
会抛 `No session-home materializer`。该接口只依赖 api 类型，已移入
`provider_hosts.dart`，codebuddy/antigravity/qoder 三个 capability 直接 `implements`。
grok 的 capability 之前也只有同名方法而没有实现接口（同样的潜在失败），一并补上。
`provider_form_registration_test.dart` 新增 “every provider CLI exposes a
session-home materializer”，把这条契约钉在 registry 层。

#### 验证

- `flutter analyze`：0 error；antigravity / qoder / codebuddy / agent-api 包各自
  analyze 无新增 error（仅剩迁移前的 info/warning）。
- `test/services/cli/antigravity` **112 passed**；`qoder` **105 passed**；
  `codebuddy` **56 passed**。
- `test/services/cli/registry` + `cli_tool_registry_test` **591 passed**（含新增断言）；
  `test/services/cli/grok` **62 passed**。
- `test/services/provider/config_profile_service_test` + `test/services/cli/config_profile`
  **100 passed**。
- 全量 suite：`+12970 ~2 -3`；3 条 attention 基线失败（与 §89.85 同源），无新增失败。

### 89.89 其余 6 个 provider 一次性拆分：claude/codex/cursor/flashskyai/opencode/grok

§89.86 表里的 provider 本体全部进包。与 §89.87 的 codebuddy（组合 + 端口）不同，
这 6 个 host 本体都很大（claude 仅 materialize 就 1100 行），继续为每个宿主能力
加 `ProviderXxxHost` 字段会把 registry 构造和 package 构造器撑爆；本批改用
**继承**：

| 层 | 内容 |
|---|---|
| package `XxxProviderCapability`（`base class`） | catalog/form/model/effort/credential 声明、presets、静态模型目录、静态 fallback catalog、纯 helper 与常量；宿主能力给最小默认实现（空 catalog / missing probe / unsupported / null export） |
| app `XxxProviderHost extends XxxProviderCapability` | 覆写 live import、live catalog/refresh、credential probe/execute/export、登录 terminal、表单扩展、`materializeSessionHome` 及其私有 helper |

registry 直接注册 host；launch 链的 `capability<SessionHomeMaterializer>` 由 host
满足（host 显式 `implements SessionHomeMaterializer`）。package 仍不 import app。

| CLI | package 新增文件 | app host 行数（拆分前） |
|---|---|---:|
| claude | `claude_provider.dart` | 1311（1527） |
| codex | `codex_provider.dart` | 492（638） |
| cursor | `cursor_provider.dart` | 571（677） |
| flashskyai | `flashskyai_provider.dart` + 本地 effort 表 | 576（754） |
| opencode | `opencode_provider.dart`（含静态 modelGroups fallback） | 586（778） |
| grok | `grok_provider.dart` + `grok_model_catalog.dart` | 329（522） |

细节：

- **claude**：`ClaudeCatalogSource`（HTTP `/models`）、`ClaudeProviderCredentialsService`、
  `ClaudeLiveImport`、form section、materialize 全部留在 host；`mergeApprovedCustomApiKeyMetadata`
  等纯 helper 与 metadata/settings 常量留在 package。
- **codex**：host 合并 HTTP + `codex debug models` 两个 live catalog；credential/export、
  workspace trust、HomeProvisioner 留 host。
- **cursor**：`CursorAgentModelsService` 是 app 服务，host 负责 live catalog/defaultModel；
  静态 catalog 为空（Cursor 无离线模型表），与拆分前一致。
- **flashskyai**：effort 规则原先借用 claude 包；为避免 package 间耦合，复制成
  `FlashskyaiEffortCatalog`（30 行，带注释说明来源）。
- **opencode**：静态 `modelGroups`/catalog 进 package（无 service 时与 live 一致的
  namespace 分组），live models.dev 在 host；`assembleHookEntries` 依赖 app 的
  `UserHookContributionProvider`，留在 host static，测试改指向 host。
- **grok**：`GrokModelCatalog` 进 package；credential authority/adapter、login dialog、
  lease 错误类型留 host。

#### 验证

- app `flutter analyze` 0 error；6 个 package 各自 analyze 0 error。
- `test/services/cli` + `test/services/provider` **1918 passed，2 skipped**。
- 全量 suite：`+12970 ~2 -3`；仍是 3 条 attention 基线失败，无新增失败。

### 89.90 CLI 实现迁移进度与剩余端口（截至 2026-11-24）

已迁入包的层（全部 `flutter analyze` 0 error）：

- provider 元数据：claude/codex/cursor/flashskyai/opencode/grok/qoder/codebuddy/antigravity/gemini
- headless：9 个 CLI 全部
- provider credential：claude/codex/cursor
- provider persistence：claude/codex/cursor/flashskyai/opencode
- MCP writer：claude/codex/flashskyai
- ACP locator + claude/codex/antigravity installer + ACP settings
- live import / CC Switch / roster / flashskyai catalog & mirror
- codex 配置簇、opencode models/hook writer、cursor merger/trust/passthrough/usage/overlay
- UI：opencode/claude/qoder form section；codebuddy/qoder/grok/antigravity(本地) login dialog

新增 api 契约（均有 app adapter 或 hook）：

`AgentCredentialHost`、`AgentProfileInfrastructure`、`AgentOAuthCredentialAuthority`、`AgentBinaryArchiveInstaller`、`AgentTerminalTransport` / `AgentTransportStarter`、`AgentSessionMemberHome`（`AgentHostHooks.sessionMemberHome`）、`agentWorkspaceMetadataKeys` / `agentCollectTrustedProjectKeys`、`ProviderPersistenceStrategy`、`AcpSettingsCapability`。

已完整删除 codebuddy、grok 的 app `provider.dart`（包内 host + materializer 接管）。剩余 7 个 agent provider host：

| 文件 | 需要的新契约 |
|---|---|
| antigravity `antigravity_remote_login_dialog.dart` | `AgentSshRuntime`（profile/session/pty/locator） |
| grok `grok_credential_adapter.dart` | `AgentCredentialLease` + `AgentSessionHomeContext` |
| gemini `provider_session_home.dart` | `AgentConfigProfileDelegate` |
| cursor `home_provisioner` | `AgentPromptHub` |
| cursor `session_lifecycle` ×2 / `terminal_behavior` / `lifecycle_paths` | `AgentSessionManifest`、`AgentSessionMemberHome`、`AgentTerminalObservation` |
| 各 CLI `capabilities/provider.dart` | 设计上留 app（`ConfigProfileDelegate` / workspace trust / prompt hub） |
| 各 `*_bootstrap_entry.dart` | app 装配入口 |

`AgentSessionMemberHome` 已完成，`CursorSessionLifecyclePaths` 已迁入 cursor 包。已完成 `AgentSessionMemberHome`、`AgentPromptHub`、`AgentTerminalObservation`、`AgentApiModelCatalog`、`AgentOAuthCredentialAuthority` 扩展与 cursor session lifecycle/terminal behavior 迁移。全量测试 12973 passed / 2 skipped。antigravity remote login dialog 已通过 `AgentSshSession` + `AgentSshSessionOpener` 迁入包。codebuddy/grok host 已完全移入包并删除 app 文件；新增 `AgentHostHooks.workspaceTrust` 解除剩余 host 的 trust 依赖。

### 89.91 Provider host 删除交接（2026-11-24）

目标：把 `client/lib/services/cli/<cli>/capabilities/provider.dart` 全部删除，包内 host 实现 api `ProviderSessionHomeHost` / `ProviderLoginHost` / `ProviderFormSectionHost`。

已完成：

| CLI | 结果 | 验证 |
|---|---|---|
| codebuddy | app 目录删除；`CodebuddyProviderHost` + `CodebuddySessionHomeMaterializer` 在包内 | 56 passed |
| grok | app 目录删除；`GrokProviderHost` 在包内 | 62 passed |
| flashskyai | app 目录删除；`FlashskyaiProviderHost` + `FlashskyaiSessionHomeMaterializer` 在包内 | 12 passed |
| claude | app 目录删除；`ClaudeProviderHost` + `ClaudeSessionHomeMaterializer` 在包内 | 10 passed |
| codex | app 目录删除；`CodexProviderHost` + `CodexSessionHomeMaterializer` 在包内 | 101 passed |
| cursor | app 目录删除；`CursorProviderHost` + `CursorSessionHomeMaterializer` 在包内 | 7 passed |
| qoder | app 目录删除；`QoderProviderHost`（三个 host 端口）在包内 | 105 passed |
| opencode | app 目录删除；`OpencodeProviderHost` + materializer 在包内 | 126 passed |
| antigravity | `provider.dart` 删除；`AntigravityProviderHost` 在包内，SSH 接线留 app | 112 passed |

已落地端口：

- `AgentHostHooks.workspaceTrust({toolId, workspaceId, directories})`：app registry 在 `configure(storage)` 安装，内部调用 `WorkspaceTrustProvisioner`
- `AgentHostHooks.cursorProviderId`
- `AgentHostHooks.promptHub` / `AgentHostHooks.sessionMemberHome` / `AgentHostHooks.catalogCursorEntries`
- `AgentHostHooks.catalogClaudeAllowEntries`（见 §89.92）
- `AgentProviderCatalogHost.launchFactory`（见 §89.93）

剩余 0 个 host：§89.91 的删除清单全部完成。`client/lib/services/cli/<cli>/`
下的 provider host 全部删除，`delete` 后连目录都不再保留——antigravity 的 SSH
接线也收进 `AgentHostHooks.sshLoginContext`（见 §89.98）。

下一批：无（转入其它 provider 层任务）。

稳定基线：`flutter analyze` 0 error；全量 `12973 passed / 2 skipped`；工作树 clean。

### 89.92 flashskyai provider host 移入包（2026-11-24）

按 §89.91 的入口完成 flashskyai，并修正交接表里对它的阻塞描述：该 host 没有
catalog / labels / starter，真正需要处理的是 session-home 的四个 app 依赖。

| 依赖 | 处理 |
|---|---|
| `ConfigProfileDelegate` | 改成 api `SessionHomeDelegate`（`SessionHomePaths` + `PromptPathDelegate` 已含 layout / fs / joinWork / settings 写盘） |
| `WorkspaceTrustProvisioner` 兜底 | 改用 `AgentHostHooks.workspaceTrust`；hook 未安装（测试 / bare bootstrap）时记 debug 并跳过，session metadata 仍会写 trusted projects |
| `CrossMachineCredentialBridge.materializeFlashskyaiLlmConfig` | 逻辑移入 materializer（`RuntimeLayout` + `normalizeWork` + `workPathContext`，api 侧已备齐）；app 的 `CrossMachineCredentialBridge` 保持原样，暂未删除 |
| `PromptHubService` | 改用 `AgentHostHooks.promptHub` |
| `CatalogMcpPolicy.claudeAllowEntries` | 新增 `AgentHostHooks.catalogClaudeAllowEntries`，在 `AppAgentRegistry._publishApiHooks` 安装 |
| `CliToolRegistry` 取 `HookCapability` | 直接用包内 `const FlashskyaiHookWriter()`（registry 注册的就是它） |
| 6 个 app hook contribution provider | 包内新增 `flashskyai_hook_contributions.dart`，用包内 `FlashskyaiHookWriter` / `FlashskyaiChatInteraction` / `flashskyaiHookSupport` 重建同样的 neutral entries；`UserHookContributionProvider` 本来就在 api |

结果：

- `client/lib/services/cli/flashskyai/` 删除；`built_in_cli_tools.dart` 改注册
  `const FlashskyaiProviderHost()`。
- `flashskyai_provider.dart` 的类注释改为“host 与本包同居”。
- 删掉 5 个测试文件对 app provider 的 import；`flashskyai_config_profile_capability_test`
  改用 `const FlashskyaiProviderHost()`。
- 行为等价：legacy hook 路径不向 assembler 传 `hookSupport`（与旧调用一致），
  过滤仍在各 provider 内完成；production 两个 launch 入口都带
  `prompt/hooksAlreadyMaterialized: true`，包内分支只服务测试和旧调用。

验证：

- 包 `flutter analyze` 无新增 error/warning；app `flutter analyze` 0 error。
- `test/services/cli` **1512 passed**；`test/services/provider` **406 passed / 2 skipped**；
  `test/services/cli/config_profile` + `test/services/cli/registry` **654 passed**。

### 89.93 claude provider host 移入包（2026-11-24）

交接表把 claude 描述为“catalog / credential bridge / login 三段”，实际拆开是：
catalog + credential + form 留在 host（但一起进包），session-home 独立成
materializer；claude 没有 `ProviderLoginHost`（登录是 credential action，不是对话框）。

| 依赖 | 处理 |
|---|---|
| `ConfigProfileDelegate` | 改成 api `SessionHomeDelegate` |
| `providerCatalogRepository`（app） | 新增 `AgentProviderCatalogHost.launchFactory`：按 `ctx.catalog` 的 basePath/fs + 注入的 storage 构建 `AppProviderRepository`；`CliToolRegistry.configure` 与 `AppAgentPorts.installCatalogHost` 安装。host 构造参数 `catalog` 仍保留给测试显式注入，找不到时回退空 catalog（并记 warning） |
| `WorkspaceTrustProvisioner` | 改用 `AgentHostHooks.workspaceTrust`；未安装时跳过（parity with flashskyai） |
| `CrossMachineCredentialBridge.materializeClaudeCredential` | 逻辑移入 materializer（`ClaudeProviderCredentialsService` 已收 `AgentHomeStorage` + `AgentWritableFileSystem`）；app bridge 暂未删 |
| `PromptHubService` | 改用 `AgentHostHooks.promptHub` |
| `CatalogMcpPolicy.claudeAllowEntries` | 改用 `AgentHostHooks.catalogClaudeAllowEntries` |
| `CliPresetsRepository` | 20 行只读逻辑内联进 materializer（`cli-presets.json`）；失败记 `AgentLog` 并返回空表 |
| `CliToolRegistry` 取 `HookCapability` | 直接用 `const ClaudeFamilyHookWriter(hookSupport: claudeHookSupport)` |
| 6 个 app hook contribution provider | 包内 `claude_hook_contributions.dart`，用包内 `ClaudeFamilyHookWriter` / `ClaudeChatInteraction` / `claudeHookSupport` 重建 neutral entries |
| `appLogger` | `AgentLog.current` |
| `buildExtraSection` 的 l10n | 新增 `ClaudeFormLabels Function(BuildContext)` 构造注入（与 grok labels 同款）；registry 传 l10n |

结果：

- `client/lib/services/cli/claude/` 删除（目录内只有 provider.dart）；`built_in_cli_tools.dart`
  改注册包内 `ClaudeProviderHost(storage/catalog?/formLabels)`。
- 包内新增 `claude_provider_host.dart`（catalog/credential/form + materializer 委派）、
  `claude_session_home_materializer.dart`（含 `ClaudeLaunchExtras`、roster、credential
  linking）与 `claude_hook_contributions.dart`。
- 测试：12 个尝鲜文件改 import；`claude_config_profile_capability_test` 显式注入
  `AppProviderRepository`（provider 解析不再走全局 home），其余仅删旧 import。

验证：

- app `flutter analyze` 0 error；包 analyze 仅剩迁移前的 sqlite3/pubspec info。
- `test/services/cli` **1512 passed**；`test/services/provider` **406 passed / 2 skipped**；
  claude 定向（config_profile + provider/claude + form + trust）**54 passed**。

### 89.94 codex provider host 移入包（2026-11-24）

交接表写的阻塞是“catalog / prompt”，实际这两块都已有端口；本批把 host 剩下的
四类 app 耦合换掉后整体移包：

| 依赖 | 处理 |
|---|---|
| `ConfigProfileDelegate` | 改成 api `SessionHomeDelegate` |
| `providerCatalogRepository` | `AgentProviderCatalogHost.forLaunch`（§89.93 新增），显式 `catalog` 优先；找不到时回退空 catalog + warning |
| `WorkspaceTrustProvisioner` | 改用 `AgentHostHooks.workspaceTrust`；未安装时跳过 |
| `CrossMachineCredentialBridge.materializeCodexAuth` | 逻辑移入 materializer（`CodexProviderCredentialsService` 已收 `AgentHomeStorage`） |
| `PromptHubService` | 改用 `AgentHostHooks.promptHub` |
| `collectTrustedProjectKeys` | 改用 api `agentCollectTrustedProjectKeys` |
| 3 个 app hook provider | 包内 `codex_hook_contributions.dart`（用 `CodexHookWriter` / `CodexChatInteraction` / `codexHookSupport`）；`sessionHomeHookProviders` 也在包内重建 |
| `CliToolRegistry.defaultOfficialProviderId` | 用 capability 自己的 getter（codex 仍为 null，行为不变） |
| `HomeStorage` / `ExportCredential` 的 `Filesystem` cast | 改 `AgentHomeStorage` / `AgentWritableFileSystem` |
| `appLogger`（无，codex 文件未用） | — |

结果：

- `client/lib/services/cli/codex/` 删除；`built_in_cli_tools.dart` 的 codex host 自动
  指向包内实现（构造参数不变）。
- 包内新增 `codex_catalog_source.dart`、`codex_provider_host.dart`、
  `codex_session_home_materializer.dart`、`codex_hook_contributions.dart`。
- 测试：6 个文件删旧 import；model capability 测试继续只注入 models service。

验证：

- app `flutter analyze` 0 error。
- `test/services/cli` **1512 passed**；`test/services/provider` **406 passed / 2 skipped**；
  codex 定向（cli/codex + provider/codex + form + config_profile + prompt）**101 passed**。

### 89.95 cursor provider host 移入包（2026-11-24）

交接表写的阻塞是“member-home trust + credential bridge”，两者都不是新契约：
`AgentHostHooks.sessionMemberHome` 早已存在，credential copy 可用包内
`CursorProviderCredentialsService` 重放。

| 依赖 | 处理 |
|---|---|
| `ConfigProfileDelegate` | 改成 api `SessionHomeDelegate` |
| `sessionMemberHomePreparedForResourceWrites` | 改用 `AgentHostHooks.sessionMemberHome`。**关键修复**：该 hook 的 app 实现先查新 `AppAgentRegistry`，再回退 legacy `CliToolRegistry`——cursor 的 session lifecycle 只由 legacy `decorate` 附加，否则 hook 返回 null（simple/mixed 直接抛错）。同时把 `CursorSessionLifecycleCapability()` 加进 `CursorAgentDefinition`，让新 registry 也能解析 |
| `providerCatalogRepository` | `AgentProviderCatalogHost.forLaunch`；显式 `catalog` 优先，空 catalog 回退 |
| `CrossMachineCredentialBridge.materializeCursorCredential` | 逻辑移入 materializer（auth.json + `~/.cursor` 必需/可选 artifacts，work plane 固定 POSIX layout） |
| `WorkspaceTrustProvisioner` + `CursorWorkspaceTrustProvisioner` | 前者走 `AgentHostHooks.workspaceTrust`；后者本来就是包内 `CursorWorkspaceTrustProvisioner.provisionLaunchWorkspaces` |
| 3 个 app hook provider | 包内 `cursor_hook_contributions.dart`（`CursorHookWriter` / `CursorChatInteraction` / `cursorHookSupport`）；`sessionHomeHookProviders` 重建 |
| `CliToolRegistry.defaultOfficialProviderId` | 用 capability 自己的 getter（cursor 仍为 null） |
| `HomeStorage` / export 的 `Filesystem` cast | `AgentHomeStorage` / `AgentWritableFileSystem` |

结果：

- `client/lib/services/cli/cursor/` 删除（目录内只有 provider.dart）；包内新增
  `cursor_catalog_source.dart`、`cursor_provider_host.dart`、
  `cursor_session_home_materializer.dart`、`cursor_hook_contributions.dart`。
- `CursorAgentDefinition` 增加 session lifecycle capability（无 storage 的 const
  实例，只服务 `sessionMemberHome` 的路径解析）。
- cursor config profile 测试改为 `configureForTestWithNoopPorts` + 显式注入
  `AppProviderRepository`。

验证：

- app `flutter analyze` 0 error。
- `test/services/cli` **1512 passed**；`test/services/provider` **406 passed / 2 skipped**；
  cursor config profile 定向 **7 passed**。

### 89.96 qoder provider host 移入包（2026-11-24）

qoder 的 host 是**委派型**（`ProviderSessionHomeHost` + `ProviderLoginHost` +
`ProviderFormSectionHost`），不是继承 capability，所以搬的是三个端口的实现。

| 依赖 | 处理 |
|---|---|
| `ConfigProfileDelegate` | 改成 api `SessionHomeDelegate` |
| `AppProviderRepository`（session-home 解析） | `AgentProviderCatalogHost.forLaunch`；显式 `catalog` 优先，空 catalog 回退 |
| `homeStorageOf(context)`（登录） | 改用构造注入的 `AgentHomeStorage` |
| `defaultTransportStarter`（登录） | 构造注入 `AgentTransportStarter` |
| `l10n`（登录 + 表单） | 构造注入 `QoderLoginLabels Function(BuildContext)` / `QoderFormLabels Function(BuildContext)` |
| `CliEffortPickerField`（表单） | 构造注入 `QoderEffortFieldBuilder`；widget 仍留在 app |
| `ensureWorkDir` / `OverlayFilesystem.copyFilePrivate` | `SessionHomeDelegate.normalizeWork + fs.ensureDir`；新增 `AgentHostHooks.copyFilePrivate`（默认 dynamic 探测，staging overlay 保留 manifest `private` 标记，非 overlay 回退 `copyFile` + `restrictFile`） |
| `appLogger` | `AgentLog.current` |

结果：

- `client/lib/services/cli/qoder/` 删除（目录内只有 provider.dart）；`built_in_cli_tools.dart`
  用本地 `qoderHost(flavor)` 构造包内 host，global / cn 共用同一组 l10n 与 effort builder。
- 包内新增 `qoder_provider_host.dart`；registry 仍把同一个 host 传给
  `sessionHomeHost` / `loginHost` / `formSectionHost`。
- 测试：4 个文件删旧 import；provider 解析用例显式注入 `AppProviderRepository`。

验证：

- app `flutter analyze` 0 error。
- `test/services/cli` **1512 passed**；`test/services/provider` **406 passed / 2 skipped**；
  qoder 定向 **105 passed**。

### 89.97 opencode provider host 移入包（2026-11-24）

| 依赖 | 处理 |
|---|---|
| `ConfigProfileDelegate` | 改成 api `SessionHomeDelegate` |
| `providerCatalogRepository` | `AgentProviderCatalogHost.forLaunch`；显式 `catalog` 优先，空 catalog 回退 |
| `PromptHubService` | 改用 `AgentHostHooks.promptHub` |
| `RuntimeEventHookContributionProvider` | 包内 `OpencodeRuntimeEventHookProvider`（`OpencodeChatInteraction` + 包内 hook 表） |
| `BusBridgeLocator.resolve()` + `storage.context.mode` | 新增 `AgentHostHooks.busBridgePath(AgentHomeStorage?)`，`AppAgentPorts.build` 安装：native（或 storage 未注入）返回 `BusBridgeLocator.resolve()`，remote 返回 null |
| `CrossMachineCredentialBridge.materializeOpencodeAuth` | 逻辑移入 materializer（`OpencodeCredentialMaterializer.writeAuthArtifact` + `OpencodeDataLayout`） |
| `appLogger` | `AgentLog.current` |
| `buildExtraSection` 的 l10n | 构造注入 `OpencodeFormLabels Function(BuildContext)`（widget 留在包内） |
| `CliToolRegistry.defaultOfficialProviderId` | 用 capability 自己的 getter（`'opencode'`） |

结果：

- `client/lib/services/cli/opencode/` 删除；包内新增 `opencode_catalog_source.dart`、
  `opencode_provider_host.dart`、`opencode_session_home_materializer.dart`、
  `opencode_hook_contributions.dart`。
- 13 个测试文件删旧 import；`launch_namespace` / `idle_plugin` /
  `external_directories` 补 `configureForTestWithNoopPorts`（prompt hub）与显式
  `AppProviderRepository`。

验证：

- app `flutter analyze` 0 error。
- `test/services/cli` **1512 passed**；`test/services/provider` **406 passed / 2 skipped**；
  opencode 定向（cli/opencode + config_profile 5 个 + provider/opencode）**126 passed**。

### 89.98 antigravity provider host 移入包（2026-11-24）

antigravity 的 host 是委派型（`ProviderSessionHomeHost` + `ProviderLoginHost`），
远程登录 dialog 已在 §89.88 进包；本批把 host 本体移包，SSH 接线留在 app。

| 依赖 | 处理 |
|---|---|
| `ConfigProfileDelegate` | 改成 api `SessionHomeDelegate` |
| `AppProviderRepository` | `AgentProviderCatalogHost.forLaunch`；显式 `catalog` 优先 |
| `homeStorageOf(context)` | 构造注入 `AgentHomeStorage` |
| `defaultTransportStarter` | 构造注入 `AgentTransportStarter` |
| `l10n` | 构造注入 `AntigravityLoginLabels Function(BuildContext)` |
| 远程登录（`remoteSshProfileFromContext` / `SshClientFactory` / `SshMemberSession` / `AgentSshSessionAdapter` / `DefaultRemoteCliLocator`） | 新增通用端口 `AgentHostHooks.sshLoginContext`：app 的 `ssh_login_hooks.dart`（在 `AppAgentPorts.build` 安装）解析 profile 并给出 `AgentSshLoginContext`；包内 host 自己构建 `AntigravityRemoteLoginDialog`，本地座位走 `AntigravityLoginDialog` |

结果：

- `client/lib/services/cli/antigravity/` 整个删除；SSH 装配移到
  `services/cli/registry/agent_ports/ssh_login_hooks.dart`（注册层，不是 CLI 实现）。
- 新增 api `AgentSshLoginContext` + `AgentHostHooks.sshLoginContext`（profile /
  openSession / locateExecutable）；`AppAgentPorts.build` 安装。
- 包内新增 `antigravity_provider_host.dart`（含 settings merge / auth env /
  provider 解析）；`_mergeJson`/`_deepMerge` 一并进包。
- `built_in_cli_tools.dart` 构造包 host 并传入 labels / starter / remoteLogin。

验证：

- app `flutter analyze` 0 error。
- `test/services/cli` **1512 passed**；`test/services/provider` **406 passed / 2 skipped**；
  antigravity 定向 **112 passed**。

> 后续（host 删除完成后）：`services/cli/` 的清理与 legacy registry 退役路线见
> `docs/superpowers/plans/2026-11-25-cli-service-refactor.md`。
