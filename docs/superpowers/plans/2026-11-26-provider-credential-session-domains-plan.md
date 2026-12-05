# Provider / Credential / Session Domains Implementation Plan

- 日期：2026-11-26
- 状态：已完成
- 设计依据：`docs/superpowers/specs/2026-11-25-agent-execution-runtime-design.md` 第 13、14、17、20 节
- 依赖：Plan 1–6 已完成

## Goal

建立 provider/auth/model/UI/session-home/trust/security 的窄能力契约和纯 Dart 规划边界：

```text
ProviderDescriptor / ProviderConfigValue / ModelDescriptor
  → ProviderCatalogSource / ProviderConfigCodec / ModelCatalog
  → CredentialCapability / AuthFlow / CredentialLeaseProvider
  → ProviderPersistence

SessionLifecycle / SessionLayout / SessionHomePreparation
  → SessionResumeStrategy / PostApplyHook

LaunchPermissionPolicy + TrustPolicy + SecretRequirement
  → SecurityPlanBuilder
  → SecurityPlan（permission / trust / secret / network / workspace）
```

本阶段不切换 app 生产流量，不迁移 11 个具体 agent，不删除 `CliToolRegistry`。这些工作依赖 descriptor 能力对等，属于 Plan 9；legacy 复合接口、facade、全局 hook 和 fallback 的最终清零属于 Plan 10。

## Architecture

- `teampilot-agent-contracts` 拥有纯 Dart provider、credential、session、trust、security 值类型与窄端口。
- 新能力直接实现 kernel 的 `AgentCapability`；contracts → kernel，不形成反向依赖。
- `teampilot-agent-runtime` 拥有 `SecurityPlanBuilder` 与 package-owned `WorkspaceTrustProvisioner`。trust 通过只读 `AgentCanonicalFileSystem` 校验 canonical 根目录 containment，并携带读取时内容摘要的 `ApplyPlan` precondition；它不直接写盘。
- `teampilot-agent-ui` 是 interface-only Flutter 包，拥有 `ProviderUiContribution`、typed form props 和独立不可变 UI registry。它不进入 runtime 依赖闭包。
- secret 在 `SecurityPlan` 中只出现 opaque reference、目标 env key/相对路径、mode 与 TTL；实际 token 由注入的 `SecretMaterializer` 在 spawn 边界解析。计划、digest、journal、日志不包含 secret 字节或 secret digest。
- transport-specific permission 查询只接受 `(AgentProtocol, ExecutionTransport)`，新代码不出现 `acp: bool`。
- 不增加旧类型 alias、兼容 facade、fallback 或 required no-op。Plan 9 之前旧装配继续服务现有 app，但新核心不依赖它。

## Public Contracts

### Provider / Credential

- `ProviderDescriptor`：agent/provider id、展示名、typed config、credential reference、默认模型。
- sealed `ProviderConfigValue`：null/bool/int/double/string/list/fields；`ProviderConfigFields` 是有序 entry 列表，业务 API 不暴露 raw map。
- `ProviderConfigCodec`：typed value 与 JSON persistence boundary 的唯一转换处。
- `ProviderCatalogSource`、`ModelCatalog`、`CredentialCapability`、`AuthFlow`、`CredentialLeaseProvider`、`ProviderPersistence`。
- `ModelDescriptor`、`CredentialReference`、`CredentialLease`、`CredentialHealth`、`AuthChallenge`、`AuthResult`。
- optional capability 缺失返回 null；required capability 缺失抛 `AgentConfigurationException`。unsupported 与 empty 使用不同结果。

### Session

- `SessionLifecycle`：persist/initialize/finalize/connect gate。
- `SessionLayout`：config dir、isolated home、hook materialization paths。
- `SessionHomePreparation`：返回 typed `ConfigPlan`，不直接写目标文件。
- `SessionResumeStrategy`：close-time native handle capture；history locate/read 仍属 Plan 8。
- `PostApplyHook`：接收 `PlanApplier`，只执行注入 applier，不直接接触 host filesystem。
- `SessionStage` 声明固定阶段顺序；同阶段多个 contribution 沿用 manifest/capability 注册顺序。

### Trust / Security / UI

- `LaunchPermissionPolicy.policiesFor(protocol, transport)` 与 `supportsUserConfiguration(protocol, transport)`。
- `TrustPolicy`、`TrustPolicyDocument`、`TrustPolicyCodec`、`TrustPolicyFormat`。
- `NetworkPolicy`、`WorkspaceAccessPolicy`、`SecretRequirement`、`SecretMaterializer`。
- `SecurityPlan` 扩展为 permission/trust/secrets/network/workspace，并加入确定性 canonical digest payload；不含 secret 值。
- `ProviderUiContribution`、`ProviderFormSectionProps`、`ProviderLoginProps`、`ProviderUiLocalization`、`ProviderUiRegistry`。

## Tasks

### Task 1: Provider / Credential typed contracts

**Files:** contracts `lib/src/provider/`、`test/provider_contracts_test.dart`、barrel、purity gate。

- [x] 写 typed config round-trip、immutable snapshot、raw map 仅存在于 codec 边界的测试。
- [x] 实现 provider descriptor/config value/config codec/model descriptor。
- [x] 实现 catalog/model/credential/auth/lease/persistence 窄接口。
- [x] 覆盖 optional missing、unsupported、empty 三态与 secret 不进入 descriptor/digest 的测试。

**Acceptance:** contracts 无 Flutter/dart:io/agent-api/bundle 依赖；所有公共 value 不可变；能力可被 kernel `CapabilityKey` 匹配。

### Task 2: Session domain contracts

**Files:** contracts `lib/src/session/`、`test/session_contracts_test.dart`、barrel。

- [x] 写五个窄能力、阶段顺序、blocked/warning、layout/home plan、post-apply applier seam 测试。
- [x] 实现 session scope/phase/context/result/layout/path value types。
- [x] 实现五个接口和 `SessionStage`；required capability resolver fail closed。
- [x] 验证 session home preparation 返回 `ConfigPlan`，post-apply 不接收 raw filesystem。

**Acceptance:** 无 TeamProfile/ChatTab/Cubit/Flutter 类型；无 `promptAlreadyMaterialized` / `hooksAlreadyMaterialized` 标志；history reader 不提前混入。

### Task 3: Trust / Security contracts and runtime planners

**Files:** contracts `lib/src/security/`、`launch_plan.dart`；runtime `lib/src/security_plan_builder.dart`、`lib/src/workspace_trust_provisioner.dart`；对应测试。

- [x] 写 protocol/transport permission matrix、trust JSON/TOML merge、secret redaction、digest 稳定性测试。
- [x] 扩展 `SecurityPlan` 及 canonical payload。
- [x] 实现 `LaunchPermissionPolicy`、trust codec/document、network/workspace/secret requirement。
- [x] 实现 `SecurityPlanBuilder`：校验 permission、trust、secret destination/TTL，缺失 required policy 时失败。
- [x] 实现 `WorkspaceTrustProvisioner`：通过 canonical path containment 读取已有 document 后生成 `ApplyPlan`，以读取时 SHA-256/absence precondition 防止并发覆盖；缺 codec/root/trust directories 时 fail closed。
- [x] `LaunchPlanner` 注入 builder，更新现有 planner 测试。

**Acceptance:** localPipe/localPty/sshExec/sshPty/wsl/container 查询不使用 boolean；trust 操作可被 Plan 6 applier 执行；secret 值和 digest 不出现在 `LaunchPlan.toJson()`。

### Task 4: Flutter UI contribution package

**Files:** 新包 `client/packages/teampilot-agent-ui/`、测试、barrel。

- [x] 写 UI registry 重复 id/未知 id/flavor 隔离测试与 contribution 接口测试。
- [x] 实现 interface-only `ProviderUiContribution` 和 typed props/callback/localization port。
- [x] 实现不可变 `ProviderUiRegistry`，不依赖 app/shared_ui/具体 agent。
- [x] 将新包加入 client workspace/CI 适用的 analyze/test 清单（若仓库存在集中清单）。

**Acceptance:** UI 包可依赖 Flutter/contracts；contracts/runtime/agent 包不得依赖 UI 包；无 `BuildContext` 进入纯 Dart core。

### Task 5: Gates, docs and final verification

- [x] 更新 contracts/runtime purity 与 dependency-closure 门禁，禁止旧 API、bundle、app、Flutter UI 包进入 core。
- [x] 更新程序索引 Plan 7 文件链接和状态；本计划记录真实命令、退出码、测试数、限制。
- [x] format、contracts/runtime/UI analyze 与定向测试通过。
- [x] app analyze 运行一次。
- [x] 最终 app 全量测试运行一次并等待真实摘要。
- [x] 工作树审查、`git diff --check`；未经用户明确授权不创建 commit。

**Acceptance:** 所有定向摘要为 `All tests passed!`；app analyze 0 error；full suite 为 `All tests passed!`；未发生生产 app switch、具体 agent 迁移或 `CliToolRegistry` 删除。

## Out of Scope

- 11 个 agent descriptor/definition 与新旧能力对等：Plan 9。
- `AppProviderRepository` 五 agent persistence map、生产 trust 写盘、Grok lease/headless secret 的生产替换：Plan 9 host composition。
- `ProviderCapability`、`CliSessionCapability`、`CliLaunchSecurityCapability`、`AgentUiFactory` 的物理删除：Plan 9/10。
- `CliToolRegistry`、bootstrap、全局 host hooks、legacy launch 表示和并行 transport map 删除：Plan 10。
- Event/history reader、worker ownership 与 transcript projection：Plan 8。
- SFTP/SSH/WSL/container host adapter 与 remote secret channel：Plan 9。

## Execution Record

- 实施日期：2026-11-26。
- 实现范围：typed provider/credential/model 契约、五个 session 窄能力与固定阶段流水线、trust/security contracts 与 runtime planners、独立 Flutter UI contribution 包、purity/CI 门禁。
- 安全复核修正：拒绝 Windows trailing space/dot、ADS 与 reserved-device secret path alias；secret destination 按目标平台规范化；credential kind 进入 canonical security payload；trust 使用 canonical containment 与读取时 SHA-256/absence precondition；session pipeline 绑定 context agent identity。
- 格式化：`dart format`（本次变更 Dart 文件），退出码 0。
- 包分析：contracts/runtime/UI/ACP/TUI/headless 均 `No issues found!`，退出码 0。
- app 分析：`cd client && flutter analyze --no-fatal-infos --no-fatal-warnings`，退出码 0；0 error，528 条既有 warning/info。
- 定向测试（均退出码 0，摘要为 `All tests passed!`）：
  - `dart run tool/run_tests.dart --package packages/teampilot-agent-contracts`：66。
  - `dart run tool/run_tests.dart --package packages/teampilot-agent-runtime`：118。
  - `dart run tool/run_tests.dart --package packages/teampilot-agent-acp`：25。
  - `dart run tool/run_tests.dart --package packages/teampilot-agent-tui`：144。
  - `dart run tool/run_tests.dart --package packages/teampilot-agent-headless`：36。
  - `dart run tool/run_tests.dart --package packages/teampilot-agent-ui`：5。
- 最终 app 全量测试：`cd client && dart run tool/run_tests.dart`，退出码 0；`09:32 +12974 ~2: All tests passed!`（run `20261126T195815393-55305-b66b`）。
- 范围限制：未切换 app 生产流量，未迁移 11 个具体 agent，未删除 `CliToolRegistry` 或 legacy 复合接口；生产 trust/secret host composition 与 remote secret channel 仍属 Plan 9。
- 提交：未经用户明确授权，不创建 commit 或 push。
