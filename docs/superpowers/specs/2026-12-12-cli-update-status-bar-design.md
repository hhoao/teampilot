# CLI 更新状态栏

Date: 2026-12-12
Status: Approved for planning

## 背景

当前桌面端底部状态栏（`client/lib/widgets/workspace_status_bar/workspace_status_bar.dart`）
已承载定时任务、进行中任务、资源占用、SSH 主机等全局胶囊，由
`GlobalResourceManagerHost`（`client/lib/pages/home_workspace/global_resource_manager_host.dart`）
统一组装。

CLI 版本检测目前只在设置页的 `CliReadinessCard` 打开时发生：
`_refreshLatest()` 逐个拉取 `CliLatestVersionCapability.latestVersionSource`，
并把结果写进 `SessionPreferencesCubit` 的 `_latestVersions`。用户不进入设置页，
就不会知道 Claude Code、Codex、OpenCode 等 CLI 有新版本。

本设计新增一个状态栏胶囊：展示当前工作面「已安装 CLI 的可用更新数量」，
点击后弹出与截图一致的更新列表，并支持单个/全部升级。

## 目标

1. 状态栏新增 CLI 更新入口，显示当前工作面的可用更新数量。
2. 弹出面板列出 `CLI 名称`、`已安装版本 → 最新版本`、单行「更新」按钮，
   以及「全部更新」和「刷新」。
3. 复用现有能力：`CliLatestVersionCapability`、`CliVersionProbe`、
   `RemoteCliReadinessService`、`InstallJobRegistry.installCli`。
4. 检测结果可单测；新增一个 CLI 的版本来源仍只需 capability，不改检测代码。

## 非目标

- 不监测非当前工作面：本地模式只看本机，SSH/Termux 模式只看当前 home target。
- 不跟踪 ACP adapter 版本；adapter 更新继续留在设置页。
- 不在移动端提供入口（底部状态栏本身只在非移动端渲染）。
- 不做版本语义排序（semver）；沿用现有「归一化后 token 不相等即有更新」。
- 不改安装脚本、安装任务、启动策略或权限 chip。
- 不新增定时后台轮询。

## 行为

### 1. 检查时机

`CliUpdateCubit` 的检测由以下事件触发，全部调用同一个 `check(plane)`。
`CliUpdateCubit` 由 `GlobalResourceManagerHost` 在 `didChangeDependencies`
首次调用时创建，并通过 `BlocProvider.value` 提供给状态栏：

1. `GlobalResourceManagerHost` 首帧后一次（启动检查）。
2. 本地模式下，`SessionPreferencesCubit.localDiscoveryCompleted` 由 false 变 true
   时再检查一次（此前路径可能尚未就绪）。若挂载时已完成，只走第 1 条。
3. 打开更新面板时（每次打开都刷新）。
4. 面板内「刷新」按钮。
5. 当前平面 id 变化时（`RuntimeTarget.id`；在 host 的 `build` 中对比
   `state.planeId`，变化时投递 post-frame 检查）。

`CliUpdateCubit` 用 `isChecking` 去重：检测进行中再次触发直接复用当前 Future。
检测在后台进行，状态栏先显示旧结果或「正在检查」，不阻塞启动。

### 2. 检测算法

候选：`registry.launchable` 中同时具备 `CliExecutableCapability` 与
`CliLatestVersionCapability` 的 CLI。

本地平面（`LocalCliUpdatePlane`）：

- 路径：`SessionPreferencesCubit.configuredExecutablePath(cli)` 优先，
  否则 `discoveredExecutablePath(cli)`；为空则跳过。
- 已安装版本：`CliVersionProbe().installed(path)`。
- 最新版本：`source.latestVersion(probe)`。

远端平面（`RemoteCliUpdatePlane`）：

- 用 `RemoteCliReadinessService.probe(target, cli, includeVersion: true)`；
  只有 `RemoteCliReady` 且 `version != null` 才继续。
- 最新版本仍在 app 侧获取（沿用 `2026-12-09-cli-upgrade-version-source-design.md`
  的既定做法），不写回本地 `SessionPreferencesCubit`。

比对：两侧都用 `cliVersionToken` 归一化，token 不相等即为有更新。
结果只保留有更新的条目。

并发：按小批量并发（本地 4、远端 2），避免一次拉起十几个子进程或 SSH 命令。
单条探测/拉取失败记 `AppLogger.w` 后跳过，不中断整体检测。

### 3. 状态栏胶囊

新增 `CliUpdatesStatusItem implements WorkspaceStatusBarItem`：

- 插在 trailing 组：`ScheduledTasksStatusItem` 之后、
  `ProgressActivitiesStatusItem` 之前。
- 只要当前平面存在「已安装且可检测」的 CLI（`checkedCount > 0`）就显示；
  一个都没有时 `SizedBox.shrink()`。检测失败且没有历史结果时仍显示，便于重试。
- 有更新：`Icons.system_update_rounded` + `{count} 个 CLI 更新`，
  使用 `cs.primary`；compact 模式只显示数字。
- 无更新：同一图标 + `CLI 更新`，用 `cs.onSurfaceVariant` 弱化；
  胶囊保留，作为打开面板/手动刷新的入口。
- 检测中且尚无结果：显示 `CLI 更新`，不再额外显示 spinner。
- Key：`cli-updates-pill`；`TpActionMenuAnchor` 向上弹层
  （`childAlignment: bottomRight` / `overlayAlignment: topRight`，
  `offset: (0, -8)`），`fixedPanelWidth = 380`。

### 4. 更新面板

- 头部：`count > 0` 时为 `有 {count} 个 CLI 更新可用`，否则为
  `所有 CLI 已是最新`（与空态共用 `updatePanelEmpty`）。
  右侧为「全部更新」主按钮（0 时禁用）与刷新图标按钮。
- 列表：`CliBrandIcon` + `cliDisplayName` + `{installed} → {latest}`
  （`displayCliVersion` 归一化，未知显示 `—`）+ 行尾「更新」按钮。
- 行内进度：升级中显示 `安装中…` 并禁用该行按钮；详细进度由状态栏
  `ProgressActivitiesStatusItem` 统一展示。
- 空态：图标 + `所有 CLI 已是最新`。
- 整次检测失败：保留上一次 `entries`，面板顶部显示一条可重试的错误提示；
  不把列表清空。
- 面板列表最大高度 360，可滚动。
- Key：`cli-updates-panel`、`cli-update-all`、`cli-updates-refresh`、
  `cli-update-<agentId>`。

### 5. 升级

- 单条/全部均调用
  `InstallJobRegistry.installCli(cli:, scope: installJobScopeForContext(context), title: l10n.cli.installUpgrading)`。
- 「全部更新」按已确认的选择并行入队：遍历当前 `entries` 直接发起，
  不串行等待；相同 `InstallJobKey` 由 `InstallJobRegistry` 天然去重。
- 成功回调：重新探测该 CLI 的已安装版本（本地 `CliVersionProbe`，远端
  `RemoteCliReadinessService.probe`），交给 cubit 更新该条目的 `installed`；
  不再有差异时移除条目并刷新计数。
- 失败：`InstallJobRegistry` 已有的进度/历史记录负责展示，面板行恢复可点。

## 数据层与状态

### `CliUpdateEntry`

不可变值对象：`AgentId cli`、`String installed`、`String latest`、
`String? executablePath`；实现 `==` / `hashCode`。条目只在已安装版本已知时创建，
因此 `installed` 非空。

### `CliUpdateChecker`

```dart
sealed class CliUpdatePlane {
  String get id;
}

final class LocalCliUpdatePlane extends CliUpdatePlane {
  LocalCliUpdatePlane({
    required this.executablePathOf,
    required this.probe,
    this.installedVersionOf,
  });
}

final class RemoteCliUpdatePlane extends CliUpdatePlane {
  RemoteCliUpdatePlane({
    required this.target,
    required this.readiness,
    required this.probe,
  });
}

final class CliUpdateCheckResult {
  const CliUpdateCheckResult({required this.entries, required this.checkedCount});

  /// 只包含有更新的条目。
  final List<CliUpdateEntry> entries;

  /// 已安装、具备版本来源并完成比对的 CLI 数量（用于决定状态栏是否显示）。
  final int checkedCount;
}

class CliUpdateChecker {
  CliUpdateChecker({required AgentCapabilityCatalog registry});
  Future<CliUpdateCheckResult> check(CliUpdatePlane plane);
  Future<String?> probeInstalled(CliUpdatePlane plane, AgentId cli);
}
```

`LocalCliUpdatePlane.executablePathOf` 捕获 `SessionPreferencesCubit` 的读取；
`installedVersionOf` 可选，用于优先采用启动发现已缓存的已安装版本，
缺失时再调用 `probe.installed(path)`。

### `CliUpdateCubit`

状态字段：`phase`（`idle / checking / ready / failed`）、
`entries`、`checkedCount`、`planeId`、`lastCheckedAt`、`error`。

方法：

- `Future<void> check(CliUpdatePlane plane)`：去重、调用 checker、更新状态
  （同时记录 `checkedCount`）；本地模式把 `installed/latest` 通过
  `SessionPreferencesCubit.mergeBinaryVersion` 回写（远端不回写）。
- `void applyInstalledVersion(AgentId cli, String? version)`：升级成功后更新条目。
- `void clear()`：切换平面时清空旧条目。

## 文件清单

| 文件 | 改动 |
|---|---|
| `client/lib/models/cli_update_entry.dart`（新） | 更新条目值对象 |
| `client/lib/services/cli/cli_update_checker.dart`（新） | 平面抽象 + 批量检测 |
| `client/lib/services/cli/cli_version_display.dart`（新） | 从 `cli_readiness_card.dart` 搬出 `isVersionUpdateAvailable` / `displayCliVersion` |
| `client/lib/cubits/cli_update_cubit.dart`（新） | 状态、去重、升级后条目更新 |
| `client/lib/widgets/workspace_status_bar/cli_updates_status_item.dart`（新） | 胶囊 + 面板 + 行内升级进度 |
| `client/lib/pages/home_workspace/global_resource_manager_host.dart` | 创建/提供 cubit，首帧与平面变化触发检查，插入 trailing item |
| `client/lib/pages/config/cli_readiness_card.dart` | 改为引用共享版本比较函数 |
| `client/lib/i18n/cli_en.i18n.json` / `cli_zh.i18n.json` | 新增面板文案 |
| `client/test/services/cli/cli_update_checker_test.dart`（新） | 检测算法 |
| `client/test/cubits/cli_update_cubit_test.dart`（新） | 去重、失败保留、条目更新 |
| `client/test/widgets/workspace_status_bar/cli_updates_status_item_test.dart`（新） | 胶囊、面板、升级动作 |

## l10n

新增到 `cli` 命名空间（en/zh 同步，随后运行
`cd client && dart run tool/generate_l10n.dart`）：

| key | zh | en |
|---|---|---|
| `updatePillCount` | `{count: int} 个 CLI 更新` | `CLI updates: {count: int}` |
| `updatePillNone` | `CLI 更新` | `CLI updates` |
| `updatePanelTitle` | `有 {count: int} 个 CLI 更新可用` | `CLI updates available: {count: int}` |
| `updatePanelEmpty` | `所有 CLI 已是最新` | `All CLIs are up to date` |
| `updateAll` | `全部更新` | `Update all` |
| `updateSingle` | `更新` | `Update` |
| `updateRefresh` | `刷新` | `Refresh` |
| `updateChecking` | `正在检查…` | `Checking…` |
| `updateInstalling` | `安装中…` | `Installing…` |
| `updateFailed` | `检查更新失败` | `Failed to check for updates` |

`updateSingle` 与现有 `executablePathApply`（同为「更新」）不共用，
避免设置页文案变动影响状态栏语义。

## 边界与错误处理

- CLI 未安装 / 路径未知：不进入候选，不显示为更新。
- 最新版本未知（无 source、网络、超时、解析失败）：跳过该 CLI。
- 已安装版本未知：跳过，避免误报导致重复安装。
- 远端探测失败：当作该 CLI 本次未知；不影响其他 CLI。
- 整次检测失败（如远端不可达）：`phase = failed`，保留旧 `entries`，
  面板可重试；状态栏继续显示旧计数。
- 升级并发：`InstallJobRegistry` 按 key 去重；UI 以 job 状态为准，
  重复点击不会重复安装。
- 切换工作面：`clear()` 旧条目并立即按新平面检查，避免跨平面版本串台。
- 状态栏仅桌面端渲染；移动端行为不变。

## 测试与验证

- `CliUpdateChecker`：只返回有更新项；缺路径、无 source、已安装版本为空、
  单条异常均跳过；`v1.2.3` 与 `1.2.3` 视为相同；本地/远端两种平面各覆盖。
- `CliUpdateCubit`：并发 `check` 只执行一次；失败保留旧 `entries`；
  成功替换并记录 `lastCheckedAt` / `planeId`；`applyInstalledVersion` 移除已追平条目。
- 状态栏 item：有更新显示数字，0 显示 `CLI 更新`；无已安装 CLI 时隐藏；
  面板行版本文案；点「更新」调用 `installCli`；「全部更新」并行发起 N 个 job；
  刷新触发 `check`。
- 验证命令：
  - `cd client && flutter analyze`
  - `cd client && dart run tool/run_tests.dart test/services/cli/cli_update_checker_test.dart test/cubits/cli_update_cubit_test.dart test/widgets/workspace_status_bar/cli_updates_status_item_test.dart`
  - 收尾前按仓库规则运行一次全量 `cd client && dart run tool/run_tests.dart`

## 文档

- 在 `docs/cli-architecture.md` 的 capability 表中补充
  `CliLatestVersionCapability` 已在，新增说明「状态栏批量检测复用
  `LatestVersionSource`，不新增 capability」。
- 无需更新 `docs/ARCHITECTURE.md`：本功能不涉及 `services/chat/` 目录规则。
