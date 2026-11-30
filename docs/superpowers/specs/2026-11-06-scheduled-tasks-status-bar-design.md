# 定时任务入口改版 + 底部状态栏全局菜单

## 背景

Workspace 左栏顶部的自动化入口（`pages/home_workspace/workspace/workspace_automations_section.dart`）
目前是一个带边框的容器：闪电图标 +「自动化 · 数量 · 下次运行时间」+ 右侧「新建自动化」
`+`。信息密度高，但入口本身只需要承担“打开定时任务面板”的职责。

底部状态栏（`widgets/workspace_status_bar/workspace_status_bar.dart`）已经承载
资源占用、SSH 主机、进行中任务等全局胶囊，由 `GlobalResourceManagerHost` 组装
（`pages/home_workspace/global_resource_manager_host.dart`）。它目前没有全局定时任务入口。

## 目标

- 左上角入口改成截图中的浅灰胶囊：闹钟图标 +「定时任务」，不显示数量、下次运行时间，
  也不显示新建按钮。
- 在桌面端底部状态栏新增全局定时任务菜单：
  - 折叠态显示“已启用任务数 + 最近一次下次运行时间”。
  - 点开后列出全局所有已启用且可运行的任务，点击进入编辑。
  - 菜单底部提供「管理全部定时任务」，进入全局范围面板；该面板不显示新建入口。
- 不做移动端入口（底部状态栏本身只在非移动端渲染）。

## 非目标

- 不改变定时任务的调度、派发、运行记录语义。
- 不新增任务创建入口；workspace 面板仍保留 `+`（见下文），会话右键「定时消息…」
  保持不变。
- 不改 `Automation` / `AutomationRun` 模型与持久化格式。
- 不做跨 workspace 的任务分组、搜索或筛选。

## 行为

### 1. 左上角入口

- 外观：`TpHover` 填充容器，背景 `cs.onSurface.withValues(alpha: 0.06)`，
  hover 背景 `alpha: 0.10`，圆角 10，无边框，内边距约 `12 × 10`。
- 内容：`Icons.alarm_rounded`（`tpIconSizes.md`）+ 8 间距 +「定时任务」，
  文字使用 `TpTextStyles.lg` 并加 `FontWeight.w600`。
- 移除数量、下次运行时间、`+` 新建按钮。
- 点击打开当前 workspace 范围的面板（`AutomationListScope.workspace`），
  关闭后重新 `loadForWorkspace`，维持会话列表“定时消息”角标的数据新鲜度。
- 组件仍需在挂载时调用 `loadForWorkspace`：`sidebar_session_tile.dart` 的
  `_refreshSessionAutomationCount` 直接读取 `state.automations`。
- `AutomationWorkspaceSummary` 只被该入口使用，删除该文件。

### 2. 底部状态栏胶囊

新增 `widgets/workspace_status_bar/scheduled_tasks_status_item.dart`：

- `id = 'scheduled-tasks'`，实现 `WorkspaceStatusBarItem`。
- 通过 `BlocBuilder<AutomationCubit, AutomationState>` 读取 `globalAutomations`。
- 可运行任务定义：`enabled && !isRunLimitReached`。
- 折叠态：
  - 非 compact：闹钟图标 + 数量 + 最近的下次运行时间，例：`3 · 14:30`。
  - 今天的时间显示 `HH:mm`；非今天显示 `yyyy-MM-dd HH:mm`。
  - 可运行任务数为 0 时只显示 `0`，胶囊保留，便于进入菜单。
  - compact：仅图标 + 数字。
  - 数量取可运行任务数；时间取其中最小的非空 `nextRunAtMs`。
- 点击用 `TpActionMenuAnchor` + `TpPopoverController` 向上弹层，
  anchor 为左下对齐（`childAlignment: bottomLeft` / `overlayAlignment: topLeft`，
  `offset: (0, -8)`），`fixedPanelWidth` 约 340。

### 3. 状态栏菜单内容

- 标题：「定时任务」。
- 列表：可运行任务，按 `nextRunAtMs` 升序，空值排最后，再按名称排序。
- 每行：任务名（单行省略）+ `automationsNextRun(time)`；没有下次运行时显示
  `automationsNextRunNone`。
- 点击行：关闭菜单，调用宿主注入的 `onEditAutomation(automation)`。
- 空态：居中显示图标 + `automationsStatusBarEmpty`。
- 底部固定项：「管理全部定时任务」，关闭菜单后调用宿主注入的 `onManage()`。
- 宿主 `GlobalResourceManagerHost`：
  - 在 `leadingItems` 最左侧加入该胶囊。
  - 首次挂载时调用一次 `AutomationCubit.loadGlobal()`（状态栏在首页也可见，
    不能依赖左栏或自动化管理页触发加载）。
  - `onManage` → `showAutomationsPanelDialog(listScope: AutomationListScope.all(), allowCreate: false)`。
  - `onEditAutomation` → `AutomationEditorDialog.show(initial: automation, ...)`，
    保存后 `reloadPreservingScope()`。

### 4. 新建入口调整

- `AutomationsDialog` 新增 `bool allowCreate = true`；为 false 时不渲染右上角 `+` 菜单。
- `showAutomationsPanelDialog` 透传 `allowCreate`，默认 `true`。
- 状态栏「管理全部定时任务」传 `false`。
- 左栏 workspace 面板保持 `true`：去掉左栏 `+` 后，它是 launch prompt /
  run command 的唯一 UI 创建入口。
- 会话右键「定时消息…」与全局 `AutomationManagementPage` 不变。

## 数据层

`AutomationState` 增加 `globalAutomations`（默认空列表），并加入 `copyWith` / `props`。

`AutomationCubit`：

- 新增 `loadGlobal()`：读取 `repository.listAll()`，只更新 `globalAutomations`，
  不改变 `automations` / `runsByAutomationId` / `status` / `listScope`；失败时
  `appLogger.w` 记录并保留旧值。
- `load()`：`automations` 与 `globalAutomations` 都设为全量。
- `loadForWorkspace()` / `loadForSession()`：一次 `listAll()`，用
  `filterAutomationsForScope(all, scope, sessionFilter)` 得到 scoped 列表写入
  `automations`，全量写入 `globalAutomations`；runs 仍只为 scoped 列表加载。
- 刷新触发沿用现有路径：调度器 tick、catalog 写入、保存/删除/开关/立即运行后的
  `reloadPreservingScope()` 都会刷新全量快照，状态栏最多 30 秒内自动更新。

## 数据流

```
AutomationRepository.listAll()
        ├─ filterAutomationsForScope(scope) → state.automations → 面板 / 会话角标
        └─ state.globalAutomations → 状态栏胶囊 / 菜单

调度器 tick / 编辑保存 / catalog 写入
        └─ reloadPreservingScope() → 上述两者同时刷新
```

## 文件清单

| 文件 | 改动 |
|---|---|
| `cubits/automation_state.dart` | 新增 `globalAutomations` + `copyWith` / `props` |
| `cubits/automation_cubit.dart` | 新增 `loadGlobal()`；三个 load 方法改用一次 `listAll()` 并写入全量快照 |
| `pages/home_workspace/workspace/workspace_automations_section.dart` | 改为闹钟胶囊；移除统计与 `+`；保留挂载加载 |
| `services/automation/automation_workspace_summary.dart` | 删除（不再使用） |
| `widgets/workspace_status_bar/scheduled_tasks_status_item.dart`（新） | 胶囊 + 菜单 + 空态 |
| `pages/home_workspace/global_resource_manager_host.dart` | leading 胶囊、首次 `loadGlobal()`、编辑/管理回调 |
| `pages/automations/automations_dialog.dart` | `allowCreate` 参数与条件渲染 |
| `l10n/app_en.arb` / `app_zh.arb` | 改 `automationsSidebarTitle` 文案；新增管理/空态文案；移除未用的计数/下次运行文案 |
| `test/cubits/automation_cubit_test.dart` | 全量快照与 scope 过滤 |
| `test/widgets/workspace_status_bar/scheduled_tasks_status_item_test.dart`（新） | 胶囊、菜单、回调 |
| `test/pages/home_workspace/workspace/workspace_automations_section_test.dart`（新） | 图标/文案/无 `+`/无计数 |

## l10n

- `automationsSidebarTitle`：中文「定时任务」，英文 `Scheduled tasks`。
- 新增 `automationsManageAll`：中文「管理全部定时任务」，
  英文 `Manage all scheduled tasks`。
- 新增 `automationsStatusBarEmpty`：中文「暂无启用的定时任务」，
  英文 `No active scheduled tasks`。
- 移除不再使用的 `automationsHeaderCount`、`automationsSidebarWithNextRun`。
- 只改 `app_en.arb` / `app_zh.arb`，生成文件由项目既有流程重建。

## 边界与错误处理

- 全局仓库读取失败：`loadGlobal()` 保留旧快照并记录日志，状态栏不闪空。
- 可运行任务为 0：胶囊显示 `0`，菜单为空态；「管理全部」仍可用。
- `nextRunAtMs` 为空但仍 enabled（历史脏数据）：计入数量，时间取其他任务；
  菜单行显示 `automationsNextRunNone`。
- 编辑弹窗保存失败/取消：不刷新，菜单关闭。
- 状态栏仅桌面端渲染；移动端无入口，行为不变。

## 测试与验证

- Cubit：两个 workspace 各一条任务，`loadForWorkspace(ws1)` 后
  `automations` 仅 ws1、`globalAutomations` 含两边；`loadGlobal()` 不改变 scoped 列表。
- 状态栏项：数量 + 最近时间；禁用任务被排除；菜单排序；点击行/底部项触发回调；
  空态文案。
- 左栏入口：显示闹钟图标与「定时任务」，不出现 `+` 与数量。
- 验证命令：
  - `cd client && flutter analyze --no-fatal-infos --no-fatal-warnings`
  - `cd client && dart run tool/run_tests.dart <相关测试文件>`
  - 收尾前后台跑一次 `cd client && dart run tool/run_tests.dart`
