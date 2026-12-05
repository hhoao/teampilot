# Spec 10.10 — 模型层 `CliTool → AgentId` 翻转（计划）

日期 2026-11-14。BASE = `236f0a053`（10.9 §34）。状态：**计划**（本次只落盘，不动代码）。

## 为什么不是一个模型一个模型地翻

实测：把 `SessionMemberBinding.cli` 单独改成 `AgentId?`（1 个字段、12 个 importer）→ **112 个编译错误**，其中 lib 侧 17 个不是机械替换，而是**混合类型 join**：

| 位置 | 现象 |
|---|---|
| `workspace_session_content_index.dart:290` | `binding.cli ?? teamCli`（AgentId? ?? CliTool） |
| `team_pilot_usage_scan_target_provider.dart:80` | `binding.cli ?? rosterById[…].cli ?? session.cli`（AgentId? ?? CliTool?） |
| `session_member_cli_locks.dart:38/41` | `copyCliFromSourceBinding` 返回 `CliTool?`，源变 AgentId |
| `session_launch_config_snapshot.dart:208` | `_lockedCli` 返回 `CliTool?` |
| `session_member_cli_resolver.dart:32` | `resolve()` 返回 `CliTool`，内部取 `binding.cli` |
| `member_acp_stamp.dart:54/56/97` | `binding.cli` 传给 `CliTool?` 参数 |
| `acp_compose_permission.dart:117` | `landingAcpPolicyCli` 返回 `CliTool?` |

结论：**身份在 `AppSession.cli` 与 `SessionMemberBinding.cli` 之间被 join**，单翻一侧必然制造双向转换。翻转的最小正确单元是「会话身份簇」，不是单个模型。该次尝试已回滚（无残留）。

## 单元划分（每单元一次 checkpoint）

### U1 会话身份簇
- 字段：`AppSession.cli`、`SessionMemberBinding.cli`、`SessionListEntry.cli`。
- 随之调整的 join/派生函数（一次性改成 `AgentId`）：`session_member_cli_locks.copyCliFromSourceBinding`、`session_member_cli_resolver.resolve`、`session_launch_config_snapshot._lockedCli`、`landingAcpPolicyCli`、`workspace_session_content_index._Seat.cli`、`team_pilot_usage_scan_target_provider`、`team_session_member_plan` 的 `memberClis` map。
- 预期编译错误 ~150（95% 为测试构造字面量，可 `.agentId` 机械补全）。
- 风险点：`AppSession.copyWith` 的 `cli` 参数、`decode`/`toJson`（JSON 不变）、`kDefaultCli` 兜底（保留 `kDefaultCli.agentId`）。

### U2 provider / team 身份簇
- 字段：`AppProviderConfig.cli`、`CliPreset.cli`、`AiFeatureSetting.cli`、`DiscoverableTeam.cli`、`TeamMemberConfig.cli`。
- 依赖 U1（launch 配置里两者常同时出现）；翻完后 provider_usage / ai_generation / mcp / resource 四批的 `cliToolOf` 逆向转换可大幅减少。

### U3 剩余小模型
`LandingLaunchContext.cli`、`SimpleLaunchIdentity`（5 处）、`TeamRosterSlot`、`TeamLaunchConfig`、`TeamGenerationSettings`、`SessionPreferences`、`PromptDeliveryRequest`（delivery 记录仍 `CliTool`，随 U1 一起）。
- 这组之间互相嵌套，建议在 U1/U2 之后一次性收尾。

## 每单元的执行配方

1. 同单元所有 `cli` 字段**一次性**翻转（不要分批，否则就是本次的混合类型困境）。
2. `flutter analyze` 驱动：编译错误按「构造点（转 `.agentId`）」/「join 点（统一类型）」/「legacy 边界（`cliToolOf`）」三类修。
3. **三通道消费者扫描**（§31.4 + §33.2 的教训）：
   - `flutter analyze` 的 error；
   - `grep -rn "\.cli, CliTool\." test`（动态 matcher）；
   - `flutter analyze` 里的 `unrelated_type_equality_checks`（跨类型 `==`，10.8 的真实 bug 来源）。
4. 定向测试 → **全量 suite（EXIT=0 才提交）**；`CliTool` 计数记录在 spec。
5. 只删**确认零读取**的死代码（10.7 的 `HookJsonDialect.cli`、10.4 的 4 个 cache 常量先例）。

## 前置/并行可做的小项（不依赖翻转）

- `member_acp_stamp` 的 4-case seed switch（§30.3 判定不做，但 U1 会顺带把它变成 `switch (cli.value)` 或参数化）。
- `CliTool.values` 27 处 → `registry.all`：多数是 UI 下拉/遍历，**依赖 U1/U2 完成后才有意义**（否则每处都要 `AgentId → CliTool` 桥）。
- `cli_bootstrap_wiring` 17 段 legacy 双轨、`ClaudeTerminalBehavior` / `ClaudeNativeCommands` 双份副本：只能在 `CliTool` 删除前后收尾（10.11+）。

## 本次附带交付

10.4 §29.5 结转的两个 cache 侧 minor 已在本轮结清：
- 删除 `WorkspaceCliCache` 的 4 个零引用常量（`cursorPluginsCacheRel` / `cursorStatsigRel` / `codexTmpPluginsCacheRel` / `codexPluginsCacheRel`），8 处测试引用改为字面量；
- `gemini` 的 `CacheLayoutCapability([])` 补回「no shared-cache mirror」说明注释。

---

## 追加实测（2026-11-14，U1 完成后）

### U1 — 已完成（`559d49e00`）

见 spec §37：151 文件、288 错误全部收口、全量绿。耗时主要来自 join 类型（`?? kDefaultCli` 退化 `Object`）与 legacy 双向转换。

### U2 — 实测规模：**475 lib 错误 + 1353 test 错误**

一次翻转 `AppProviderConfig.cli` / `CliPreset.cli` / `AiFeatureSetting.cli` / `DiscoverableTeam.cli` / `TeamMemberConfig.cli` / `TeamConfig.cli` 的实测结果：**1828 个编译错误**，其中 lib **475 处**。已回滚（工作树无残留）。

原因：`AppProviderConfig` 是 provider 页面 / preset 编辑 / managed provider / ai features / team generation 的中枢，`TeamConfig` 又是 team/profile/roster 的中枢，两者叠加远超 U1 的 63 处。

**建议把 U2 拆成三个可独立完成的子单元**（各自一次会话）：

| 子单元 | 字段 | 预期规模 |
|---|---|---|
| U2a | `CliPreset.cli` + `AiFeatureSetting.cli` | 中（compose cascade / ai features 页面） |
| U2b | `AppProviderConfig.cli` | 大（provider 列表/表单/凭据/managed provider） |
| U2c | `TeamMemberConfig.cli` + `TeamConfig.cli` + `TeamProfile` 的 `*ForCli` 系列 | 大（team 编辑/生成/roster） |

每单元仍按 §37.2 的五条约束执行（`?? kDefaultCli.agentId`、const 不能带 extension、nullable 链、legacy 方向、import 清理）。
