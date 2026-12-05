# CLI Service Refactor Plan（host 删除之后）

> **SUPERSEDED（2026-11-25）**：本计划的兼容式双注册表/门面路线不再执行。
> 终态设计见 `docs/superpowers/specs/2026-11-25-single-agent-runtime-design.md`。
> 本文件仅保留为历史背景，不要从 Task A1 继续实施。

> **For agentic workers:** 按任务顺序执行；每个任务可独立编译、独立跑定向测试、独立提交。Batch C 需要多个 session，不要一次做完。

**Goal:** 把 `client/lib/services/cli/` 里仍然可移植的纯逻辑下沉到 `teampilot-agent-api`，把宿主装配留在 app，并最终合并/退役遗留的 `CliToolRegistry`。

**Spec:** `docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md`（§89.91–§89.98 是上一阶段的交接与结果）

**起点:** worktree `cli-agent-packages-1a`，HEAD `e3da98d67`。上一阶段已完成 10 个 CLI 的 provider host 移包，`client/lib/services/cli/<cli>/capabilities/provider.dart` 全部删除。

---

## Global Constraints

- **绝不直接运行 `flutter test`**：一律 `cd client && dart run tool/run_tests.dart <paths>`。
- 内层循环：`cd client && flutter analyze`（0 error 才算过）。定向测试只跑相关文件。
- 读测试摘要行，**不信 runner 退出码**（失败时也可能为 0）。
- 每个 Batch 收尾跑一次全量；当前基线 **`+12973 ~2`**（全绿）。
- `dart run tool/test_status.dart` 可看是否有全量在跑；`--tail` 跟日志不加锁。
- 在包目录跑 `flutter analyze` 可能改动 `pubspec.lock`（例如 sqlite3 解析）；**不要提交**，`git checkout -- <pkg>/pubspec.lock`。
- 既有测试是行为等价证据：Batch A/B 不应修改任何断言；只改 import / 文件位置。
- 不新增用户可见文案，不改 l10n。
- `api` 可以依赖 `dart:io`（host 目录已有先例：`acp_adapter_locator.dart`、`agent_ssh_session.dart`）。
- 文件大小软限：`services/` ~600 行；超过按职责拆分。

## 判断原则

| 层 | 放什么 | 例子 |
|---|---|---|
| `teampilot-agent-api` | 可移植契约、纯数据、只依赖 api/common 的逻辑 | launch arg 组装、可执行文件校验、ACP locator |
| app `services/cli/registry/` | composition root：注册、端口安装、l10n、UI 模型、存储/SSH/cubit 接线 | `AppAgentRegistry`、`AppAgentPorts`、`built_in_cli_tools`、`prompt_hub_service` |
| app `services/cli/` 其它 | 宿主服务（安装器、远程发现、任务板、preset） | `cli_installer_service`、`remote_cli_*`、`tasks/` |

**不要整目录搬 registry。** 真正的下一阶段是合并两个 registry（Batch C），不是把装配层塞进 api。

---

## 现状盘点

### 可直接进 api（Batch A）

| 文件 | 行数 | 依赖 | 处理 |
|---|---:|---|---|
| `client/lib/services/cli/registry/launch/cli_launch_arg_assembler.dart` | 158 | 仅 `agent_api` + `common` | 原样进 api |
| `client/lib/services/cli/cli_executable_validator.dart` | 201 | `dart:io` + api（app 的 `host_execution_environment` 只是 re-export） | 进 api |
| `client/lib/services/cli/acp_adapter_locator.dart` | 60 | 与 api `src/host/acp_adapter_locator.dart` 重复 | 删除 app 文件 |

### 纯 shim（可直接删、调用方改 import）

| shim | 引用数（lib+test） |
|---|---:|
| `registry/capabilities/acp_settings_capability.dart` | 10 |
| `registry/capabilities/plugin_capability.dart` | 17 |
| `registry/capabilities/workspace_base_info_capability.dart` | 16 |
| `registry/session_lifecycle/cli_session_manifest.dart` / `_store.dart` | 仅测试 |

`registry/capabilities/provider_session_home.dart` 和 `cli_session_capability.dart` **不是纯 shim**（含 app 辅助函数），Batch B 再拆。

### 依赖 legacy registry（Batch B）

| 文件 | 行数 | 依赖点 |
|---|---:|---|
| `registry/capabilities/hook_event_capability.dart` | 26 | `AppAgentRegistry`（已是新 registry，可保留） |
| `registry/capabilities/cli_session_capability.dart` | 116 | `CliToolRegistry.builtIn()` + app `Filesystem` |
| `cli_executable_discovery.dart` | 105 | `CliToolRegistry` + `RemoteCliLocator` + bundle |
| `acp_adapter_discovery.dart` | 76 | `CliToolRegistry` + bundle |

### 明确留 app

`registry/agent_ports/*`、`built_in_cli_tools.dart`、`cli_tool_registry*.dart`、`config_profile/`、`prompt/`、`headless/`、`installer/`、`member_config/`、`tasks/`、`preset_resolver.dart`、`cli_installer_service.dart`、`git_*`、`remote_cli_*`、`toolchain_executable_discovery.dart`、`member_config_inspection_capability.dart`、`terminal_observation_contributor.dart`、`cli_display_name.dart`。

---

# Batch A：纯逻辑进 api / 去重（建议 1 个 session）

### Task A1：删除重复的 `acp_adapter_locator.dart`

**Files:**
- Delete: `client/lib/services/cli/acp_adapter_locator.dart`
- Modify: `client/lib/services/cli/acp_adapter_discovery.dart`（同目录 import → api）
- Modify: `client/test/services/cli/acp_adapter_locator_test.dart`（import → api）

两边实现逐行相同；app 用的是 `AppPaths.teampilotAppDataDirName`，api 用 `agentAppDataDirName`，值都是 `com.hhoa.teampilot`。

- [ ] 在 `acp_adapter_discovery.dart` 加 `import 'package:teampilot_agent_api/teampilot_agent_api.dart';`，删 `import 'acp_adapter_locator.dart';`
- [ ] 测试 import 改 `package:teampilot_agent_api/teampilot_agent_api.dart`
- [ ] `git rm client/lib/services/cli/acp_adapter_locator.dart`
- [ ] `cd client && flutter analyze`
- [ ] `dart run tool/run_tests.dart test/services/cli/acp_adapter_locator_test.dart test/services/cli/acp_adapter_discovery_test.dart`

### Task A2：`cli_launch_arg_assembler` 进 api

**Files:**
- Move: `client/lib/services/cli/registry/launch/cli_launch_arg_assembler.dart` → `client/packages/teampilot-agent-api/lib/src/launch/cli_launch_arg_assembler.dart`
- Modify: `client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart`（export）
- Modify (import only): `client/lib/services/ai_generation/headless_ai_service.dart`、`client/lib/services/chat/launch/connect/launch_command_builder.dart`
- Modify (import only): 8 个 test（`grep -rl CliLaunchArgAssembler client/test`）

- [ ] 移动文件（内容不变；检查 `agent_id` / `common` import 是否多余）
- [ ] api barrel 加 `export 'src/launch/cli_launch_arg_assembler.dart';`
- [ ] 更新 lib/test import
- [ ] `rg "registry/launch/cli_launch_arg_assembler" client` 应为空
- [ ] `flutter analyze`
- [ ] `dart run tool/run_tests.dart test/services/cli/registry/launch`

### Task A3：`cli_executable_validator` 进 api

**Files:**
- Move: `client/lib/services/cli/cli_executable_validator.dart` → `client/packages/teampilot-agent-api/lib/src/host/cli_executable_validator.dart`
- Modify: api barrel（export）
- Modify (import only): `client/lib/services/chat/runtime/pty/terminal_launch_controller.dart`、`client/lib/services/terminal/terminal_session.dart`、`client/lib/services/terminal/terminal_startup_failure_detector.dart`
- Modify (import only): 3 个 test（`grep -rl CliExecutableValidator client/test`）

搬动时把 `import '../host/host_execution_environment.dart';` 删掉（api 文件已 import `teampilot_agent_api.dart`，`HostExecutionEnvironment` 就在其中）。

- [ ] 移动并修正 import，保持行为不变
- [ ] 更新调用方
- [ ] `flutter analyze`
- [ ] `dart run tool/run_tests.dart test/services/cli/cli_executable_validator_test.dart test/services/terminal/terminal_session_test.dart`

### Task A4：删除纯 shim（可选，独立提交）

按 shim 逐个处理，一次一个 commit，先用 `rg` 确认只是 re-export：

- [ ] `acp_settings_capability.dart` → 10 处 import 改 api
- [ ] `plugin_capability.dart` → 17 处
- [ ] `workspace_base_info_capability.dart` → 16 处
- [ ] `session_lifecycle/cli_session_manifest*.dart` → 测试改 api（测试文件较多，单独提交）
- [ ] 每个 shim 删除后跑 `flutter analyze` + 对应定向测试

**Batch A 验收：**
- `files` 移动后，`client/lib/services/cli/` 行数减少约 420 行
- `flutter analyze` 0 error
- 定向测试绿；收尾全量 `+12973 ~2`

---

# Batch B：去掉通用服务对 legacy registry 的依赖（建议 1–2 个 session）

目标：让 `cli_executable_discovery` / `acp_adapter_discovery` / session-home helper 只依赖 **新** `AppAgentRegistry`（或 api），为 Batch C 铺路。

### Task B1：`cli_session_capability` 辅助函数改新 registry

- [ ] 把 `_sessionCapabilityFor` 从 `CliToolRegistry.builtIn().capability<T>(tool)` 改为 `AppAgentRegistry.instance.capability<T>(toolId)`（新 registry 已包含各 CLI 的 session capability；缺的按 cursor 的方式补进 `AgentDefinition.capabilities`）
- [ ] `sessionMemberHomePreparedForResourceWrites` 可以直接改调 `AgentHostHooks.sessionMemberHome`，删除重复实现
- [ ] 定向：`test/services/cli/registry` + `test/services/provider/config_profile_service_test.dart`

### Task B2：discovery 服务改 `AgentRegistry`

- [ ] `CliExecutableDiscovery({AgentRegistry? registry})`，内部 `capability<CliExecutableCapability>` 不变
- [ ] `AcpAdapterDiscovery` 同理
- [ ] 更新 8 个调用点（`rg "CliExecutableDiscovery\(|AcpAdapterDiscovery\("`）
- [ ] 之后可评估把这两个服务搬 api（仍依赖 `RemoteCliLocator`；若搬，先把 locator 的纯路径部分抽到 api）

### Task B3：`hook_event_capability` 去留

当前实现查 `AppAgentRegistry`，不是 legacy。保留，或改为 `AgentHostHooks.hookSupport` 以便 api 侧复用。**不做也不阻塞 Batch C。**

---

# Batch C：合并 / 退役 legacy `CliToolRegistry`（多 session）

现状：`CliToolRegistry` 被 **144 个 lib 文件** 引用（UI picker、launch、provider、terminal、team generation…），`built_in_cli_tools.dart` 461 行。目标不是搬 api，而是让 app 只有一个 registry。

### Task C1：补齐新 registry 的能力覆盖（1 session）

- [ ] 逐 CLI 对比：legacy `built_in_cli_tools.dart` 的 `decorate` 列表 vs `*_agent_definition.dart` 的 capabilities
- [ ] 缺的（session lifecycle、terminal observation、member config inspection、plugin/mcp/headless 等）按类型补进 definition 或 `AppAgentPorts`
- [ ] 产出“legacy capability → 新位置”对照表，写回本计划

### Task C2：`CliAgentRuntime` 门面（1 session）

- [ ] 新增 app `services/cli/registry/cli_agent_runtime.dart`：`capability<T>(AgentIdentityRef)` 先查 `AppAgentRegistry`，缺失时回退 `CliToolRegistry`
- [ ] 只替换 **不关心具体注册表类型** 的调用点（先 `pages/` + `widgets/` 里的 picker/readiness），保持行为等价
- [ ] 每迁移一组跑对应 widget/service 测试

### Task C3：按领域迁移剩余调用点（多 session）

建议顺序（每组独立 commit + 定向测试）：

1. provider / credential / model picker
2. launch / config profile / preset
3. session lifecycle / terminal / presence
4. remote readiness / install / MCP / usage
5. cubits + app bootstrap wiring

### Task C4：删除 legacy（收尾 session）

- [ ] 删除 `cli_tool_registry.dart`、`cli_tool_registry_scope.dart`、`built_in_cli_tools.dart`
- [ ] 删除 `CliBootstrap` 的 decorate 用法（bootstrap entries 保留给 bootstrap 数据）
- [ ] `rg "CliToolRegistry|CliBootstrap" client/lib` 仅剩 api 类型/文档
- [ ] 全量绿；更新 `docs/ARCHITECTURE.md` 的 registry 段落与 spec 新章节

**Batch C 风险控制：**
- 每个 PR/commit 都能单独回滚；不要一次删除 legacy 再修编译错误。
- 新 registry 缺能力时先补，再切调用点；不要用 `null` 静默降级掩盖缺失。
- UI 行为等价以既有 widget 测试为准；改断言必须单独说明。

---

# 验证与交接

## 每个任务

```bash
cd client && flutter analyze
dart run tool/run_tests.dart <相关 test 路径>
```

## 每个 Batch 收尾

```bash
cd client && dart run tool/run_tests.dart        # 全量，后台
dart run tool/test_status.dart                   # 查看是否已有全量在跑
```

通过标准：摘要行 `All tests passed!`，且 `+12973 ~2`（若测试数有新增，记录新基线）。

## 新 session 起步清单

1. 读本计划 + spec §89.91–§89.98。
2. `git status` 确认工作树 clean；当前分支 `worktree-cli-agent-packages-1a`。
3. 从 **Task A1** 开始，一个 task 一个 commit。
4. 不要把 `pubspec.lock`、`.dart_tool` 提交进来。
5. 在本文件末尾的进度表打勾并记 commit hash。

## 进度表

| Batch | Task | 状态 | Commit |
|---|---|---|---|
| A | A1 删除重复 acp locator | ☐ | |
| A | A2 launch arg assembler → api | ☐ | |
| A | A3 executable validator → api | ☐ | |
| A | A4 删除纯 shim | ☐ | |
| B | B1 session helper 去 legacy | ☐ | |
| B | B2 discovery → AgentRegistry | ☐ | |
| C | C1 能力覆盖审计 | ☐ | |
| C | C2 CliAgentRuntime 门面 | ☐ | |
| C | C3 分领域迁移 | ☐ | |
| C | C4 删除 legacy | ☐ | |
