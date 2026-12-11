# 提供商页 CLI 缺失安装引导（设计）

- 日期：2026-12-11
- 状态：已确认，待实现
- 相关页面：`/providers/:cli`（提供商配置，桌面分栏 + Android 全屏）

## 背景

提供商配置按 CLI 分组：左侧选 agent，右侧建/看供应商。官方供应商的“登录”依赖 home plane 上该 agent 的 CLI：凭证动作经 `ProviderCredentialHostRunner` 在 home runtime plane 执行——本地 home 是本地进程，SSH/Termux home 是远程 shell（`host_process_starter_for_context.dart` / `host_one_shot_runner_for_context.dart`）。CLI 没装时，用户仍能切到该 agent、打开表单，最后在登录时才收到 `credentialsCliNotFound` 的 toast，路径不清晰。

希望：切到未安装的 agent 时，右侧（Android 为对应页面）显示空白引导页和一个安装按钮，点击直接打开设置里的 CLI 分区。

## 目标

1. 未安装 CLI 且该 CLI 没有任何已保存供应商时，右侧显示空白引导页。
2. 未安装 CLI 时，“新增供应商”入口被门控，不再打开表单。
3. 已安装，或未安装但已有供应商时，保持现有行为（未安装 + 有供应商仍可查看/编辑/删除，符合“C”决定）。
4. 引导页按钮打开设置 CLI 分区，返回后自动重新判定。

## 非目标

- 不在提供商页内直接执行安装（沿用设置页的安装/定位流程）。
- 不改变登录对话框与凭证写入逻辑；只把交互式登录前的可执行文件预检改为按 home plane 判断（见“附带修复”）。
- 不处理“agent 未注册（无 `ProviderCapability`）”的异常路径；正常 UI 选不到这类 CLI。

## 判定口径

“没有 CLI”= 目标机器上找不到该 agent 的可执行文件。

| 连接模式 | 判定 |
|---|---|
| 本地 | `SessionPreferencesCubit.localDiscoveryCompleted == true` 且 `hasKnownCliExecutable(cli) == false` |
| SSH / Termux | `RemoteCliReadinessService.probe(target, cli)` 返回 `RemoteCliMissing` |
| 任一模式，发现未完成 / 探测中 / 探测异常 | `unknown`，**不门控**（按已安装处理，避免启动闪烁和误报） |

补充规则：

- 该 CLI 没有 `CliExecutableCapability` → 不门控。设置页的 CLI 列表只展示 `registry.launchable` 且有该能力的项，装了也没有入口。
- 只有 `missing` 才渲染引导页。

远程 target 解析复用 `remoteSshProfileFromContext(context)`：

- Termux：`RuntimeTarget.termux()`
- SSH：`RuntimeTarget.ssh(profile.id, label: profile.name)`

（与 `CliReadinessCard._remoteScope()` 一致。）

## 门控规则

| 状态 | 桌面右栏 | Android 列表 | Android 新增页 |
|---|---|---|---|
| 已安装 | 现状 | 现状 | 现状 |
| 未安装 + 无供应商 | 空白引导页 | 空态换成引导页（保留 CLI 下拉、添加、搜索头） | 引导页 |
| 未安装 + 有供应商 | 正常详情 | 正常列表/详情 | 引导页（未安装不能新建） |

桌面点“添加”时：未安装 → 右栏显示引导页，不打开表单。

## 组件

### `ProviderCliAvailability`（纯函数）

位置：`client/lib/services/provider/provider_cli_availability.dart`。

职责：给定 `BuildContext` + `AgentId`，解析一次可用性：

```dart
enum ProviderCliAvailability { installed, missing, unknown }

Future<ProviderCliAvailability> resolveProviderCliAvailability(
  BuildContext context,
  AgentId cli,
);
```

- 该 CLI 没有 `CliExecutableCapability` → `installed`（不门控）。
- 本地：`localDiscoveryCompleted == false` → `unknown`；否则 `hasKnownCliExecutable(cli) ? installed : missing`。
- 远程：`probe(target, cli, includeVersion: false)`；`RemoteCliMissing` → `missing`，`RemoteCliReady` → `installed`，其余 / 异常 → `unknown`。

无缓存：本地判定是同步的；远程 probe 每次 CLI 切换或页面进入各跑一次，SSH 命令本身很轻。后续确有性能问题再加缓存（YAGNI）。

测试 seam：`resolveProviderCliAvailability` 接受可选的 `probeOverride`，widget test 里不走真实 SSH。

### `ProviderCliInstallGate`（装饰器组件）

位置：`client/lib/widgets/app_provider/provider_cli_install_gate.dart`。

```dart
ProviderCliInstallGate({
  required AgentId cli,
  required Widget child,
  bool gateWhen = true,     // false 时直接返回 child
  Future<void> Function(BuildContext)? openSettings, // 测试 seam
})
```

- `gateWhen == false` 或可用性为 `installed` / `unknown` → 原样渲染 `child`。
- 可用性为 `missing` → 渲染引导页（居中、留白）：
  - `CliBrandIcon`（`cli`）
  - 标题：`appProvider.cliMissingTitle(cli: 显示名)`
  - 说明：`appProvider.cliMissingHint(cli: 显示名)`
  - 主按钮：`FilledButton`，`appProvider.cliInstallAction(cli: 显示名)`

点击：

- 桌面：`await showWorkspaceSettingsDialog(context, initialSection: ConfigSection.cli)`
- Android：`await context.push('/config/${ConfigSection.cli.routeSegment}')`
- 返回后重新解析一次（`setState`）；本地模式也会被 `SessionPreferencesCubit` 的变更驱动重建。

显示名用 `cliDisplayName(cli, l10n, registry: AgentCatalogScope.of(context))`。

## 接入点

统一用 `ProviderCliInstallGate` 包住原内容，调用方只负责算 `gateWhen`：

1. `client/lib/pages/llm_config/llm_providers_tab_content.dart` → `_LlmProvidersRightPanel`
   - `gateWhen = showAddProvider || providersFor(selectedCli).isEmpty`
   - gate 包住右栏内容；`showAddProvider` 时不再构建表单。
2. `client/lib/pages/llm_config/llm_providers_list_content.dart` → `AppProviderListPanel` 的空态
   - 仅 `hubStyle`（Android）且 `providers.isEmpty` 时 `gateWhen = true`
   - 只替换 `Center(Text(l10n.selectProvider))` 这段 body；CLI 下拉、添加、搜索头保留
3. `client/lib/pages/llm_config/llm_config_workspace.dart` → `LlmProviderAddPage`
   - `gateWhen = true`，gate 包住 `AppProviderFormPage`

`LlmProviderConfigPage`（Android 详情）不需要改：按“C”，未安装但有供应商时正常显示。

## 文案（l10n）

新增到 `client/lib/i18n/appProvider_en.i18n.json` / `appProvider_zh.i18n.json`，占位符 `cli`：

| key | en | zh |
|---|---|---|
| `cliMissingTitle` | `{cli: String} not found` | `未检测到 {cli: String}` |
| `cliMissingHint` | `Install {cli: String} in settings, then come back to sign in or add an API key.` | `请先在设置中安装 {cli: String}，再回来登录官方账号或添加 API Key。` |
| `cliInstallAction` | `Install {cli: String}` | `安装 {cli: String}` |

生成：`cd client && dart run tool/generate_l10n.dart`。文案保持 agent 中立，CLI 名由占位符注入。

## 测试

新增 `client/test/widgets/app_provider/provider_cli_install_gate_test.dart` 与 `client/test/pages/llm_config/` 下的页面测试：

1. 本地已安装 → 右栏正常（详情/空提示）。
2. 本地未安装且无供应商 → 右栏 gate，标题/按钮含 CLI 名。
3. 本地未安装但有供应商 → 右栏仍显示详情。
4. 未安装时点“添加” → gate，不出现表单。
5. 远程 probe：`RemoteCliReady` → 正常；`RemoteCliMissing` → gate；`RemoteCliFailed` / 抛错 → 正常（unknown 不门控）。
6. 发现未完成（`localDiscoveryCompleted == false`）→ 正常，不门控。
7. 无 `CliExecutableCapability` → 不门控。
8. 点按钮 → 打开 CLI 设置分区（注入 `openSettings` 断言）。

测试遵循仓库约定：不直接 `flutter test`，用 `cd client && dart run tool/run_tests.dart <paths>`。

## 风险与边界

- **远程探测延迟**：probe 期间按 `unknown` 显示正常内容，返回 missing 后再切到 gate，避免闪烁。
- **Android 本机无 CLI**：Android 走远程分支，不再误用本地发现结果。
- **设置里没有安装按钮**（`supportsInstaller == false`）：设置页仍提供定位/手填路径；gate 文案保持“安装”，因为入口统一指向 CLI 设置分区。
- **返回后刷新**：本地靠 cubit 通知；远程靠 gate 返回时主动重探。

## 附带修复：交互式登录的本地预检

`ProviderCredentialActionBar._runInteractiveLogin` 现在无条件用本机 `CliSpawnPath().tryResolve(intent.executable)` 预检，再决定是否弹登录终端。远程 home 下这检查的是手机，不是凭证动作实际执行的机器。

改为按 home plane 判断（`homeStorageOf(context).context.mode`）：

- `StorageBackendMode.native`：保持现有本地预检。
- `StorageBackendMode.ssh`：跳过本地预检；用 `RemoteCliReadinessService.probe(ctx.target, cli)` 做一次预检，`RemoteCliMissing` → 同样的 `provider.credentialsCliNotFound` toast；`RemoteCliReady` / 探测失败 → 继续打开登录对话框（远程登录对话框本身带 `locateExecutable`）。
- `StorageBackendMode.wsl`：跳过本地预检（`RemoteCliReadinessService` 只支持 SSH transport），直接交给登录对话框。

测试：native 缺失 → toast；ssh 缺失 → toast；ssh 就绪 → 打开对话框；ssh 探测抛错 → 仍打开对话框。

## 验证

```bash
cd client && flutter analyze
cd client && dart run tool/run_tests.dart test/pages/llm_config test/widgets/app_provider
```
