# 定时任务入口改版 + 底部状态栏全局菜单 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 把左栏顶部自动化入口改成「定时任务」闹钟胶囊，并在桌面底部状态栏新增全局定时任务菜单（折叠显示数量 + 最近下次运行时间，展开列出已启用任务）。

**Architecture:** `AutomationCubit` 增加一份跨 workspace 的 `globalAutomations` 快照，状态栏项通过 `BlocBuilder` 读取；左栏入口只负责打开 workspace 范围面板。状态栏菜单是新的 `WorkspaceStatusBarItem`，弹层行为（编辑/管理）由 `GlobalResourceManagerHost` 注入。

**Tech Stack:** Flutter / Dart、flutter_bloc、`shared_ui`（TpHover / TpActionMenuAnchor / TpPopoverController / TpTextStyles）、AppLocalizations。

## Global Constraints

- 永远不要直接运行 `flutter test`；测试统一用 `cd client && dart run tool/run_tests.dart <paths>`。
- 内层循环只跑 `flutter analyze` + 单个测试文件；收尾时完整跑一次 `dart run tool/run_tests.dart`。
- l10n 只改 `client/lib/l10n/app_en.arb` 和 `app_zh.arb`，生成文件由 `flutter gen-l10n` 产出，不手改。
- 路径必须走注入的 `HomeStorage` / `Layout`，不要用 `Directory.current`。
- 日志用 `AppLogger`（`appLogger`），不要 `print`。
- 未经用户明确要求，不要创建 git commit；每个任务末尾只做检查点。
- UI 文案全部走 l10n；不要硬编码中英文。
- 文件改动后运行 `cd client && flutter analyze --no-fatal-infos --no-fatal-warnings`。

---

### Task 1: AutomationCubit 全局快照

**Files:**
- Modify: `client/lib/cubits/automation_state.dart`
- Modify: `client/lib/cubits/automation_cubit.dart`
- Test: `client/test/cubits/automation_cubit_test.dart`

**Interfaces:**
- Consumes: `AutomationRepository.listAll()`、`filterAutomationsForScope(...)`（已在 `automation_state.dart` 定义）。
- Produces:
  - `AutomationState.globalAutomations` → `List<Automation>`
  - `AutomationCubit.loadGlobal()` → `Future<void>`

- [ ] **Step 1: 写失败的测试**

在 `client/test/cubits/automation_cubit_test.dart` 中，把现有的 `_sampleAutomation` 改为支持 `workspaceId`：

```dart
Automation _sampleAutomation({
  required String id,
  String workspaceId = 'ws1',
  bool enabled = true,
  int? nextRunAtMs,
}) {
  return Automation(
    id: id,
    name: 'Test $id',
    action: AutomationAction.scheduledMessage,
    workspaceId: workspaceId,
    sessionId: 'sess-1',
    message: 'ping',
    preset: AutomationSchedulePreset.daily,
    hourMinute: '09:00',
    timezone: 'UTC',
    dtstartMs: 1_700_000_000_000,
    enabled: enabled,
    nextRunAtMs: nextRunAtMs,
    createdAtMs: 1,
    updatedAtMs: 1,
  );
}
```

在 `main()` 末尾追加两个测试：

```dart
  test('loadForWorkspace keeps every workspace in globalAutomations', () async {
    final setup = testAutomationSetup();
    addTearDown(setup.cubit.close);
    await setup.repo.upsert(_sampleAutomation(id: 'a1'));
    await setup.repo.upsert(
      _sampleAutomation(id: 'a2', workspaceId: 'ws2'),
    );

    await setup.cubit.loadForWorkspace('ws1');

    expect(setup.cubit.state.automations.map((a) => a.id), ['a1']);
    expect(
      setup.cubit.state.globalAutomations.map((a) => a.id).toSet(),
      {'a1', 'a2'},
    );
  });

  test('loadGlobal refreshes globals without touching scoped list', () async {
    final setup = testAutomationSetup();
    addTearDown(setup.cubit.close);
    await setup.repo.upsert(_sampleAutomation(id: 'a1'));
    await setup.cubit.loadForWorkspace('ws1');

    await setup.repo.upsert(
      _sampleAutomation(id: 'a2', workspaceId: 'ws2'),
    );
    await setup.cubit.loadGlobal();

    expect(setup.cubit.state.automations.map((a) => a.id), ['a1']);
    expect(
      setup.cubit.state.globalAutomations.map((a) => a.id).toSet(),
      {'a1', 'a2'},
    );
  });
```

- [ ] **Step 2: 运行测试确认失败**

Run: `cd client && dart run tool/run_tests.dart test/cubits/automation_cubit_test.dart`
Expected: 编译失败，提示 `globalAutomations` / `loadGlobal` 未定义。

- [ ] **Step 3: 给 AutomationState 增加 globalAutomations**

在 `client/lib/cubits/automation_state.dart` 中：

```dart
  const AutomationState({
    this.automations = const [],
    this.globalAutomations = const [],
    this.runsByAutomationId = const {},
    this.status = AutomationLoadStatus.idle,
    this.errorMessage,
    this.listScope,
    this.sessionFilter,
  });

  final List<Automation> automations;

  /// Every automation across workspaces, independent of [listScope].
  final List<Automation> globalAutomations;
```

在 `copyWith` 参数与构造中加入：

```dart
    List<Automation>? automations,
    List<Automation>? globalAutomations,
```

```dart
      automations: automations ?? this.automations,
      globalAutomations: globalAutomations ?? this.globalAutomations,
```

在 `props` 中加入 `globalAutomations`（放在 `automations` 之后）。

- [ ] **Step 4: 给 AutomationCubit 增加全量加载**

在 `client/lib/cubits/automation_cubit.dart` 顶部加入 logger 导入：

```dart
import '../utils/logging/logger.dart';
```

把 `load()` 改为：

```dart
  Future<void> load() async {
    emit(
      state.copyWith(
        status: AutomationLoadStatus.loading,
        listScope: const AutomationListScope.all(),
        clearSessionFilter: true,
        clearError: true,
      ),
    );
    try {
      final all = await _repository.listAll();
      final runsByAutomationId = await _loadRunsByAutomation(all);
      emit(
        state.copyWith(
          automations: all,
          globalAutomations: all,
          runsByAutomationId: runsByAutomationId,
          status: AutomationLoadStatus.ready,
        ),
      );
    } on Object catch (error) {
      emit(
        state.copyWith(
          status: AutomationLoadStatus.error,
          errorMessage: error.toString(),
        ),
      );
    }
  }
```

把 `loadForWorkspace` 改为：

```dart
  Future<void> loadForWorkspace(String workspaceId) async {
    final scope = AutomationListScope.workspace(workspaceId);
    emit(
      state.copyWith(
        status: AutomationLoadStatus.loading,
        listScope: scope,
        clearSessionFilter: true,
        clearError: true,
      ),
    );
    try {
      final all = await _repository.listAll();
      final scoped = filterAutomationsForScope(all, scope, null);
      final runsByAutomationId = await _loadRunsByAutomation(scoped);
      emit(
        state.copyWith(
          automations: scoped,
          globalAutomations: all,
          runsByAutomationId: runsByAutomationId,
          status: AutomationLoadStatus.ready,
        ),
      );
    } on Object catch (error) {
      emit(
        state.copyWith(
          status: AutomationLoadStatus.error,
          errorMessage: error.toString(),
        ),
      );
    }
  }
```

把 `loadForSession` 改为：

```dart
  Future<void> loadForSession(String workspaceId, AppSession session) async {
    final scope = AutomationListScope.session(
      workspaceId,
      sessionId: session.sessionId,
    );
    emit(
      state.copyWith(
        status: AutomationLoadStatus.loading,
        listScope: scope,
        sessionFilter: session,
        clearError: true,
      ),
    );
    try {
      final all = await _repository.listAll();
      final scoped = filterAutomationsForScope(all, scope, session);
      final runsByAutomationId = await _loadRunsByAutomation(scoped);
      emit(
        state.copyWith(
          automations: scoped,
          globalAutomations: all,
          runsByAutomationId: runsByAutomationId,
          status: AutomationLoadStatus.ready,
        ),
      );
    } on Object catch (error) {
      emit(
        state.copyWith(
          status: AutomationLoadStatus.error,
          errorMessage: error.toString(),
        ),
      );
    }
  }
```

在 `loadForSession` 之后加入：

```dart
  /// Refreshes the cross-workspace snapshot without changing the scoped list.
  Future<void> loadGlobal() async {
    try {
      final all = await _repository.listAll();
      if (isClosed) return;
      emit(state.copyWith(globalAutomations: all));
    } on Object catch (error) {
      appLogger.w('[automations] global load failed: $error');
    }
  }
```

- [ ] **Step 5: 运行测试确认通过**

Run: `cd client && dart run tool/run_tests.dart test/cubits/automation_cubit_test.dart`
Expected: 全部 PASS。

- [ ] **Step 6: 检查点**

Run: `cd client && flutter analyze --no-fatal-infos --no-fatal-warnings`
Expected: 无错误。不要提交（除非用户明确要求）。

---

### Task 2: 左栏入口改成「定时任务」闹钟胶囊

**Files:**
- Modify: `client/lib/l10n/app_en.arb`
- Modify: `client/lib/l10n/app_zh.arb`
- Modify: `client/lib/pages/home_workspace/workspace/workspace_automations_section.dart`
- Delete: `client/lib/services/automation/automation_workspace_summary.dart`
- Test: `client/test/pages/home_workspace/workspace/workspace_automations_section_test.dart`（新建）

**Interfaces:**
- Consumes: `AutomationCubit.loadForWorkspace(...)`、`showAutomationsPanelDialog(...)`、`l10n.automationsSidebarTitle`。
- Produces: 无新接口；左栏不再依赖 `AutomationWorkspaceSummary`。

- [ ] **Step 1: 更新 l10n**

在 `client/lib/l10n/app_zh.arb` 中：

```json
  "automationsSidebarTitle": "定时任务",
```

在 `client/lib/l10n/app_en.arb` 中：

```json
  "automationsSidebarTitle": "Scheduled tasks",
```

同时删除这两个已无引用的键及其 `@` 元数据块：

```json
  "automationsHeaderCount": "自动化 · {count}",
  "@automationsHeaderCount": { "placeholders": { "count": { "type": "int" } } },
  "automationsSidebarWithNextRun": "自动化 · {time}",
  "@automationsSidebarWithNextRun": { "placeholders": { "time": { "type": "String" } } },
```

（英文文件中对应删除 `"automationsHeaderCount": "Automations · {count}"` 与
`"automationsSidebarWithNextRun": "Automations · {time}"` 及其元数据。）

然后运行：

Run: `cd client && flutter gen-l10n`
Expected: `lib/l10n/app_localizations*.dart` 自动更新。

- [ ] **Step 2: 写失败的 widget 测试**

新建 `client/test/pages/home_workspace/workspace/workspace_automations_section_test.dart`：

```dart
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot/cubits/automation_cubit.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/models/automation.dart';
import 'package:teampilot/models/workspace.dart';
import 'package:teampilot/pages/home_workspace/workspace/workspace_automations_section.dart';

import '../../../support/post_frame_test_harness.dart';

Widget _wrap(AutomationCubit cubit, Widget child) {
  final scheme = ColorScheme.fromSeed(seedColor: Colors.indigo);
  return BlocProvider<AutomationCubit>.value(
    value: cubit,
    child: MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('en'),
      theme: ThemeData(colorScheme: scheme),
      home: TpTheme(
        data: TpThemeData.fromColorScheme(scheme, scale: 1),
        child: Scaffold(body: child),
      ),
    ),
  );
}

void main() {
  setUp(setUpTestAppStorage);
  tearDown(tearDownTestAppStorage);

  testWidgets('renders the scheduled-tasks pill without stats or add action', (
    tester,
  ) async {
    final setup = testAutomationSetup();
    addTearDown(setup.cubit.close);
    await setup.repo.upsert(
      Automation(
        id: 'a1',
        name: 'Morning ping',
        action: AutomationAction.scheduledMessage,
        workspaceId: 'ws1',
        sessionId: 'sess-1',
        message: 'ping',
        preset: AutomationSchedulePreset.daily,
        hourMinute: '09:00',
        timezone: 'UTC',
        dtstartMs: 1,
        createdAtMs: 1,
        updatedAtMs: 1,
      ),
    );

    await tester.pumpWidget(
      _wrap(
        setup.cubit,
        WorkspaceAutomationsSection(
          workspace: Workspace(workspaceId: 'ws1', createdAt: 1),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.alarm_rounded), findsOneWidget);
    expect(find.text('Scheduled tasks'), findsOneWidget);
    expect(find.byIcon(Icons.add_rounded), findsNothing);
  });
}
```

- [ ] **Step 3: 运行测试确认失败**

Run: `cd client && dart run tool/run_tests.dart test/pages/home_workspace/workspace/workspace_automations_section_test.dart`
Expected: FAIL — 仍显示 `bolt_rounded` / `Automations` / `add_rounded`。

- [ ] **Step 4: 重写入口组件**

把 `client/lib/pages/home_workspace/workspace/workspace_automations_section.dart`
替换为：

```dart
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../../cubits/automation_cubit.dart';
import '../../../l10n/l10n_extensions.dart';
import '../../../models/automation_list_scope.dart';
import '../../../models/workspace.dart';
import '../../../pages/automations/automations_dialog.dart';

/// Workspace sidebar entry for scheduled tasks — opens the workspace panel.
class WorkspaceAutomationsSection extends StatefulWidget {
  const WorkspaceAutomationsSection({required this.workspace, super.key});

  final Workspace workspace;

  @override
  State<WorkspaceAutomationsSection> createState() =>
      _WorkspaceAutomationsSectionState();
}

class _WorkspaceAutomationsSectionState
    extends State<WorkspaceAutomationsSection> {
  String? _loadedWorkspaceId;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ensureLoaded();
  }

  @override
  void didUpdateWidget(covariant WorkspaceAutomationsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.workspace.workspaceId != widget.workspace.workspaceId) {
      _loadedWorkspaceId = null;
      _ensureLoaded();
    }
  }

  void _ensureLoaded() {
    final workspaceId = widget.workspace.workspaceId;
    if (_loadedWorkspaceId == workspaceId) return;
    _loadedWorkspaceId = workspaceId;
    unawaited(context.read<AutomationCubit>().loadForWorkspace(workspaceId));
  }

  Future<void> _openPanel() async {
    final workspaceId = widget.workspace.workspaceId;
    await showAutomationsPanelDialog(
      context,
      listScope: AutomationListScope.workspace(workspaceId),
    );
    if (!mounted) return;
    await context.read<AutomationCubit>().loadForWorkspace(workspaceId);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final styles = TpTextStyles.of(context);
    return TpHover(
      onTap: () => unawaited(_openPanel()),
      hoverColor: cs.onSurface.withValues(alpha: 0.10),
      backgroundColor: cs.onSurface.withValues(alpha: 0.06),
      borderRadius: BorderRadius.circular(10),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        children: [
          Icon(
            Icons.alarm_rounded,
            size: context.tpIconSizes.md,
            color: cs.onSurface,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              context.l10n.automationsSidebarTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: styles.lg.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}
```

删除 `client/lib/services/automation/automation_workspace_summary.dart`。

- [ ] **Step 5: 运行测试确认通过**

Run: `cd client && dart run tool/run_tests.dart test/pages/home_workspace/workspace/workspace_automations_section_test.dart`
Expected: PASS。

- [ ] **Step 6: 检查点**

Run: `cd client && flutter analyze --no-fatal-infos --no-fatal-warnings`
Expected: 无错误。不要提交（除非用户明确要求）。

---

### Task 3: AutomationsDialog 支持隐藏新建入口

**Files:**
- Modify: `client/lib/pages/automations/automations_dialog.dart`
- Test: `client/test/pages/automations/automations_dialog_page_test.dart`

**Interfaces:**
- Produces:
  - `AutomationsDialog({required AutomationListScope listScope, bool allowCreate = true})`
  - `showAutomationsPanelDialog(context, {required AutomationListScope listScope, bool allowCreate = true})`

- [ ] **Step 1: 写失败的测试**

在 `client/test/pages/automations/automations_dialog_page_test.dart` 中：

给 `_openAutomations` 增加参数：

```dart
Future<void> _openAutomations(
  WidgetTester tester, {
  required Size viewport,
  required AutomationCubit automationCubit,
  required ChatCubit chatCubit,
  bool allowCreate = true,
}) async {
```

并把里面的调用改为：

```dart
              showAutomationsPanelDialog(
                context,
                listScope: AutomationListScope.workspace('ws1'),
                allowCreate: allowCreate,
              );
```

在 `void main()` 中追加：

```dart
  testWidgets('allowCreate false hides the new-automation action', (
    tester,
  ) async {
    final setup = testAutomationSetup();
    addTearDown(setup.cubit.close);
    final chatCubit = testChatCubit(executableResolver: () => 'claude');
    addTearDown(chatCubit.close);

    await _openAutomations(
      tester,
      viewport: const Size(1200, 800),
      automationCubit: setup.cubit,
      chatCubit: chatCubit,
      allowCreate: false,
    );

    final l10n = lookupAppLocalizations(const Locale('en'));
    expect(find.byTooltip(l10n.automationsNew), findsNothing);
    expect(find.byIcon(Icons.add_rounded), findsNothing);
  });
```

- [ ] **Step 2: 运行测试确认失败**

Run: `cd client && dart run tool/run_tests.dart test/pages/automations/automations_dialog_page_test.dart`
Expected: 编译失败（`allowCreate` 未定义）。

- [ ] **Step 3: 实现 allowCreate**

在 `client/lib/pages/automations/automations_dialog.dart` 中：

构造器与字段：

```dart
class AutomationsDialog extends StatefulWidget {
  const AutomationsDialog({
    required this.listScope,
    this.allowCreate = true,
    super.key,
  });

  final AutomationListScope listScope;
  final bool allowCreate;
```

把 `trailing` 的添加按钮包起来：

```dart
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 132,
            child: TpSelect<AutomationEnabledFilter>(
              // 保持原有 TpSelect 内容不变
            ),
          ),
          if (widget.allowCreate) ...[
            const SizedBox(width: 8),
            TpActionMenuIconAnchor(
              triggerBuilder: (context, controller) => TpIconButton(
                icon: Icons.add_rounded,
                tooltip: l10n.automationsNew,
                onTap: controller.isOpen ? controller.close : controller.open,
              ),
              buildMenuChildren: (ctx, controller) => [
                TpActionMenuItem(
                  icon: Icons.send_rounded,
                  label: l10n.automationsCompactTitle,
                  menuController: controller,
                  onTap: () =>
                      unawaited(_create(AutomationEditorKind.scheduledMessage)),
                ),
                TpActionMenuItem(
                  icon: Icons.play_arrow_rounded,
                  label: l10n.automationsFilterLaunchPrompt,
                  menuController: controller,
                  onTap: () =>
                      unawaited(_create(AutomationEditorKind.launchPrompt)),
                ),
                TpActionMenuItem(
                  icon: Icons.terminal_rounded,
                  label: l10n.automationsCommand,
                  menuController: controller,
                  onTap: () =>
                      unawaited(_create(AutomationEditorKind.runCommand)),
                ),
              ],
            ),
          ],
        ],
      ),
```

给 `showAutomationsPanelDialog` 增加参数并透传：

```dart
Future<void> showAutomationsPanelDialog(
  BuildContext context, {
  required AutomationListScope listScope,
  bool allowCreate = true,
}) {
  return showTpDialog<void>(
    context: context,
    presentation: TpDialogPresentation.page,
    mobileBreakpoint: WorkspacePanePolicy.narrowBreakpointWidth,
    maxWidth: 720,
    builder: (_) => AutomationsDialog(
      listScope: listScope,
      allowCreate: allowCreate,
    ),
  );
}
```

- [ ] **Step 4: 运行测试确认通过**

Run: `cd client && dart run tool/run_tests.dart test/pages/automations/automations_dialog_page_test.dart`
Expected: 原有 + 新测试全部 PASS。

- [ ] **Step 5: 检查点**

Run: `cd client && flutter analyze --no-fatal-infos --no-fatal-warnings`
Expected: 无错误。不要提交（除非用户明确要求）。

---

### Task 4: 状态栏定时任务胶囊 + 菜单

**Files:**
- Create: `client/lib/services/automation/scheduled_task_summary.dart`
- Create: `client/lib/widgets/workspace_status_bar/scheduled_tasks_status_item.dart`
- Modify: `client/lib/l10n/app_en.arb`
- Modify: `client/lib/l10n/app_zh.arb`
- Test: `client/test/services/automation/scheduled_task_summary_test.dart`（新建）
- Test: `client/test/widgets/workspace_status_bar/scheduled_tasks_status_item_test.dart`（新建）

**Interfaces:**
- Consumes: `AutomationCubit`、`AutomationState.globalAutomations`、`Automation.enabled`、`Automation.isRunLimitReached`、`Automation.nextRunAtMs`、`WorkspaceStatusBarItem`。
- Produces:
  - `ScheduledTaskSummary.fromAutomations(List<Automation>)` → `ScheduledTaskSummary`
  - `ScheduledTaskSummary.active` → `List<Automation>`（按下次运行升序，空值最后）
  - `ScheduledTaskSummary.nextRunAtMs` → `int?`
  - `String formatScheduledTaskNextRun(int ms, {DateTime? now})`
  - `ScheduledTasksStatusItem({ValueChanged<Automation>? onEditAutomation, VoidCallback? onManage})`

- [ ] **Step 1: 先写纯函数测试**

新建 `client/test/services/automation/scheduled_task_summary_test.dart`：

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/automation.dart';
import 'package:teampilot/services/automation/scheduled_task_summary.dart';

Automation _automation({
  required String id,
  required String name,
  bool enabled = true,
  int? nextRunAtMs,
  int? maxRunCount,
  int runCount = 0,
}) {
  return Automation(
    id: id,
    name: name,
    action: AutomationAction.launchPrompt,
    workspaceId: 'ws1',
    isPersonal: true,
    presetId: 'preset-1',
    message: 'ping',
    preset: AutomationSchedulePreset.daily,
    hourMinute: '09:00',
    timezone: 'UTC',
    dtstartMs: 1,
    enabled: enabled,
    nextRunAtMs: nextRunAtMs,
    maxRunCount: maxRunCount,
    runCount: runCount,
    createdAtMs: 1,
    updatedAtMs: 1,
  );
}

void main() {
  test('active tasks exclude disabled and run-limit-reached items', () {
    final summary = ScheduledTaskSummary.fromAutomations([
      _automation(id: 'a2', name: 'B', nextRunAtMs: 200),
      _automation(id: 'a1', name: 'A', nextRunAtMs: 100),
      _automation(id: 'off', name: 'Off', enabled: false, nextRunAtMs: 50),
      _automation(
        id: 'limited',
        name: 'Limited',
        nextRunAtMs: 10,
        maxRunCount: 1,
        runCount: 1,
      ),
    ]);

    expect(summary.active.map((a) => a.id), ['a1', 'a2']);
    expect(summary.nextRunAtMs, 100);
  });

  test('null next-run tasks sort last', () {
    final summary = ScheduledTaskSummary.fromAutomations([
      _automation(id: 'none', name: 'No next'),
      _automation(id: 'soon', name: 'Soon', nextRunAtMs: 300),
    ]);

    expect(summary.active.map((a) => a.id), ['soon', 'none']);
    expect(summary.nextRunAtMs, 300);
  });

  test('same-day next run renders HH:mm', () {
    final now = DateTime(2026, 11, 6, 9);
    final ms = DateTime(2026, 11, 6, 14, 5).millisecondsSinceEpoch;
    expect(formatScheduledTaskNextRun(ms, now: now), '14:05');
  });

  test('other-day next run includes the date', () {
    final now = DateTime(2026, 11, 6, 9);
    final ms = DateTime(2026, 11, 7, 14, 5).millisecondsSinceEpoch;
    expect(formatScheduledTaskNextRun(ms, now: now), '2026-11-07 14:05');
  });
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `cd client && dart run tool/run_tests.dart test/services/automation/scheduled_task_summary_test.dart`
Expected: FAIL — 找不到 `scheduled_task_summary.dart`。

- [ ] **Step 3: 实现纯函数**

新建 `client/lib/services/automation/scheduled_task_summary.dart`：

```dart
import '../../models/automation.dart';

/// Enabled, still-schedulable automations plus their nearest next run.
class ScheduledTaskSummary {
  const ScheduledTaskSummary._({
    required this.active,
    required this.nextRunAtMs,
  });

  /// Sorted by next run ascending; items without a next run come last.
  final List<Automation> active;
  final int? nextRunAtMs;

  static ScheduledTaskSummary fromAutomations(List<Automation> automations) {
    final active = automations
        .where((a) => a.enabled && !a.isRunLimitReached)
        .toList(growable: false);

    active.sort((a, b) {
      final an = a.nextRunAtMs;
      final bn = b.nextRunAtMs;
      if (an == null && bn == null) {
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      }
      if (an == null) return 1;
      if (bn == null) return -1;
      final byTime = an.compareTo(bn);
      if (byTime != 0) return byTime;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });

    int? nearest;
    for (final automation in active) {
      final next = automation.nextRunAtMs;
      if (next == null) continue;
      if (nearest == null || next < nearest) nearest = next;
    }

    return ScheduledTaskSummary._(
      active: List<Automation>.unmodifiable(active),
      nextRunAtMs: nearest,
    );
  }
}

/// `HH:mm` when [ms] falls on the same calendar day as [now], else
/// `yyyy-MM-dd HH:mm`.
String formatScheduledTaskNextRun(int ms, {DateTime? now}) {
  final next = DateTime.fromMillisecondsSinceEpoch(ms);
  final reference = now ?? DateTime.now();
  final hhmm =
      '${next.hour.toString().padLeft(2, '0')}:'
      '${next.minute.toString().padLeft(2, '0')}';
  final sameDay =
      next.year == reference.year &&
      next.month == reference.month &&
      next.day == reference.day;
  if (sameDay) return hhmm;
  return '${next.year.toString().padLeft(4, '0')}-'
      '${next.month.toString().padLeft(2, '0')}-'
      '${next.day.toString().padLeft(2, '0')} $hhmm';
}
```

- [ ] **Step 4: 运行纯函数测试确认通过**

Run: `cd client && dart run tool/run_tests.dart test/services/automation/scheduled_task_summary_test.dart`
Expected: PASS。

- [ ] **Step 5: 加 l10n**

在 `client/lib/l10n/app_zh.arb` 中加入：

```json
  "automationsManageAll": "管理全部定时任务",
  "automationsStatusBarEmpty": "暂无启用的定时任务",
```

在 `client/lib/l10n/app_en.arb` 中加入：

```json
  "automationsManageAll": "Manage all scheduled tasks",
  "automationsStatusBarEmpty": "No active scheduled tasks",
```

Run: `cd client && flutter gen-l10n`
Expected: 生成文件更新。

- [ ] **Step 6: 写失败的 widget 测试**

新建 `client/test/widgets/workspace_status_bar/scheduled_tasks_status_item_test.dart`：

```dart
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot/cubits/automation_cubit.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/models/automation.dart';
import 'package:teampilot/widgets/workspace_status_bar/scheduled_tasks_status_item.dart';
import 'package:teampilot/widgets/workspace_status_bar/workspace_status_bar.dart';

import '../../support/post_frame_test_harness.dart';

Widget _host({
  required AutomationCubit cubit,
  required Widget child,
}) {
  final scheme = ColorScheme.fromSeed(seedColor: Colors.indigo);
  return BlocProvider<AutomationCubit>.value(
    value: cubit,
    child: MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('en'),
      theme: ThemeData(colorScheme: scheme),
      home: TpTheme(
        data: TpThemeData.fromColorScheme(scheme, scale: 1),
        child: Scaffold(body: child),
      ),
    ),
  );
}

Automation _automation({
  required String id,
  required String name,
  String workspaceId = 'ws1',
  bool enabled = true,
  int? nextRunAtMs,
}) {
  return Automation(
    id: id,
    name: name,
    action: AutomationAction.launchPrompt,
    workspaceId: workspaceId,
    isPersonal: true,
    presetId: 'preset-1',
    message: 'ping',
    preset: AutomationSchedulePreset.daily,
    hourMinute: '09:00',
    timezone: 'UTC',
    dtstartMs: 1,
    enabled: enabled,
    nextRunAtMs: nextRunAtMs,
    createdAtMs: 1,
    updatedAtMs: 1,
  );
}

void main() {
  setUp(setUpTestAppStorage);
  tearDown(tearDownTestAppStorage);

  testWidgets('collapsed pill shows count and nearest next run', (
    tester,
  ) async {
    final setup = testAutomationSetup();
    addTearDown(setup.cubit.close);
    await setup.repo.upsert(
      _automation(
        id: 'a1',
        name: 'Morning',
        nextRunAtMs: DateTime(2026, 7, 30, 14, 30).millisecondsSinceEpoch,
      ),
    );
    await setup.repo.upsert(
      _automation(
        id: 'a2',
        name: 'Evening',
        workspaceId: 'ws2',
        nextRunAtMs: DateTime(2026, 7, 31, 9).millisecondsSinceEpoch,
      ),
    );
    await setup.repo.upsert(
      _automation(
        id: 'off',
        name: 'Disabled',
        enabled: false,
        nextRunAtMs: DateTime(2026, 7, 29).millisecondsSinceEpoch,
      ),
    );
    await setup.cubit.loadGlobal();

    await tester.pumpWidget(
      _host(
        cubit: setup.cubit,
        child: WorkspaceStatusBar(
          leadingItems: [ScheduledTasksStatusItem()],
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('scheduled-tasks-pill')), findsOneWidget);
    expect(find.text('2 · 2026-07-30 14:30'), findsOneWidget);
  });

  testWidgets('menu lists active tasks in next-run order and fires callbacks', (
    tester,
  ) async {
    final setup = testAutomationSetup();
    addTearDown(setup.cubit.close);
    await setup.repo.upsert(
      _automation(
        id: 'a2',
        name: 'Evening',
        workspaceId: 'ws2',
        nextRunAtMs: DateTime(2026, 7, 31, 9).millisecondsSinceEpoch,
      ),
    );
    await setup.repo.upsert(
      _automation(
        id: 'a1',
        name: 'Morning',
        nextRunAtMs: DateTime(2026, 7, 30, 14, 30).millisecondsSinceEpoch,
      ),
    );
    await setup.cubit.loadGlobal();

    Automation? edited;
    var managed = false;

    await tester.pumpWidget(
      _host(
        cubit: setup.cubit,
        child: WorkspaceStatusBar(
          leadingItems: [
            ScheduledTasksStatusItem(
              onEditAutomation: (automation) => edited = automation,
              onManage: () => managed = true,
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('scheduled-tasks-pill')));
    await tester.pump(const Duration(milliseconds: 300));

    final l10n = lookupAppLocalizations(const Locale('en'));
    expect(find.text(l10n.automationsSidebarTitle), findsOneWidget);
    expect(find.text('Morning'), findsOneWidget);
    expect(find.text('Evening'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Morning')).dy,
      lessThan(tester.getTopLeft(find.text('Evening')).dy),
    );

    await tester.tap(find.text('Morning'));
    await tester.pumpAndSettle();
    expect(edited?.id, 'a1');

    await tester.tap(find.byKey(const Key('scheduled-tasks-pill')));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const Key('scheduled-tasks-manage')));
    await tester.pumpAndSettle();
    expect(managed, isTrue);
  });

  testWidgets('empty state shows zero count and no-active copy', (tester) async {
    final setup = testAutomationSetup();
    addTearDown(setup.cubit.close);

    await tester.pumpWidget(
      _host(
        cubit: setup.cubit,
        child: WorkspaceStatusBar(
          leadingItems: [ScheduledTasksStatusItem()],
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('0'), findsOneWidget);

    await tester.tap(find.byKey(const Key('scheduled-tasks-pill')));
    await tester.pump(const Duration(milliseconds: 300));

    final l10n = lookupAppLocalizations(const Locale('en'));
    expect(find.text(l10n.automationsStatusBarEmpty), findsOneWidget);
  });
}
```

- [ ] **Step 7: 运行测试确认失败**

Run: `cd client && dart run tool/run_tests.dart test/widgets/workspace_status_bar/scheduled_tasks_status_item_test.dart`
Expected: FAIL — 找不到 `scheduled_tasks_status_item.dart`。

- [ ] **Step 8: 实现状态栏项**

新建 `client/lib/widgets/workspace_status_bar/scheduled_tasks_status_item.dart`：

```dart
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../cubits/automation_cubit.dart';
import '../../cubits/automation_state.dart';
import '../../l10n/l10n_extensions.dart';
import '../../models/automation.dart';
import '../../services/automation/scheduled_task_summary.dart';
import 'workspace_status_bar.dart';

/// Global scheduled-tasks pill + popover (`scheduled-tasks`).
class ScheduledTasksStatusItem implements WorkspaceStatusBarItem {
  ScheduledTasksStatusItem({this.onEditAutomation, this.onManage});

  final ValueChanged<Automation>? onEditAutomation;
  final VoidCallback? onManage;

  @override
  String get id => 'scheduled-tasks';

  @override
  Widget buildSegment(BuildContext context, {required bool compact}) {
    return _ScheduledTasksStatusSegment(
      compact: compact,
      onEditAutomation: onEditAutomation,
      onManage: onManage,
    );
  }
}

class _ScheduledTasksStatusSegment extends StatefulWidget {
  const _ScheduledTasksStatusSegment({
    required this.compact,
    this.onEditAutomation,
    this.onManage,
  });

  final bool compact;
  final ValueChanged<Automation>? onEditAutomation;
  final VoidCallback? onManage;

  @override
  State<_ScheduledTasksStatusSegment> createState() =>
      _ScheduledTasksStatusSegmentState();
}

class _ScheduledTasksStatusSegmentState
    extends State<_ScheduledTasksStatusSegment> {
  final _popover = TpPopoverController();

  @override
  void dispose() {
    _popover.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<AutomationCubit, AutomationState>(
      buildWhen: (previous, next) =>
          !listEquals(previous.globalAutomations, next.globalAutomations),
      builder: (context, state) {
        final summary = ScheduledTaskSummary.fromAutomations(
          state.globalAutomations,
        );
        final l10n = context.l10n;
        final cs = Theme.of(context).colorScheme;
        final styles = TpTextStyles.of(context);
        final nextLabel = summary.nextRunAtMs == null
            ? null
            : formatScheduledTaskNextRun(summary.nextRunAtMs!);
        final label = widget.compact
            ? '${summary.active.length}'
            : nextLabel == null
            ? '${summary.active.length}'
            : '${summary.active.length} · $nextLabel';

        return TpActionMenuAnchor(
          controller: _popover,
          fixedPanelWidth: _ScheduledTasksPanel.panelWidth,
          closeOnTapOutside: true,
          anchor: const TpAnchor(
            childAlignment: Alignment.bottomLeft,
            overlayAlignment: Alignment.topLeft,
            offset: Offset(0, -8),
          ),
          popoverBuilder: (context, menu) => _ScheduledTasksPanel(
            summary: summary,
            onEdit: (automation) {
              menu.close();
              widget.onEditAutomation?.call(automation);
            },
            onManage: () {
              menu.close();
              widget.onManage?.call();
            },
          ),
          child: Tooltip(
            message: l10n.automationsSidebarTitle,
            child: TpHover(
              key: const Key('scheduled-tasks-pill'),
              onTap: _popover.toggle,
              borderRadius: BorderRadius.circular(6),
              hoverColor: cs.onSurface.withValues(alpha: 0.07),
              padding: EdgeInsets.symmetric(horizontal: widget.compact ? 6 : 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Icon(
                    Icons.alarm_rounded,
                    size: 13,
                    color: cs.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    label,
                    style: styles.xs.copyWith(
                      color: cs.onSurfaceVariant,
                      height: 1.0,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ScheduledTasksPanel extends StatelessWidget {
  const _ScheduledTasksPanel({
    required this.summary,
    required this.onEdit,
    required this.onManage,
  });

  static const double panelWidth = 340;
  static const double _listMaxHeight = 320;

  final ScheduledTaskSummary summary;
  final ValueChanged<Automation> onEdit;
  final VoidCallback onManage;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final styles = TpTextStyles.of(context);
    final cs = Theme.of(context).colorScheme;

    return SizedBox(
      width: panelWidth,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
            child: Text(
              l10n.automationsSidebarTitle,
              style: styles.xs.copyWith(
                color: cs.onSurfaceVariant,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.8,
                height: 1.0,
              ),
            ),
          ),
          if (summary.active.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 18),
              child: Center(
                child: Text(
                  l10n.automationsStatusBarEmpty,
                  style: styles.smColored(cs.onSurfaceVariant),
                ),
              ),
            )
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: _listMaxHeight),
              child: ListView.separated(
                shrinkWrap: true,
                padding: EdgeInsets.zero,
                itemCount: summary.active.length,
                separatorBuilder: (_, _) => Divider(
                  height: 1,
                  color: cs.outlineVariant.withValues(alpha: 0.25),
                ),
                itemBuilder: (context, index) {
                  final automation = summary.active[index];
                  return _ScheduledTaskRow(
                    automation: automation,
                    onTap: () => onEdit(automation),
                  );
                },
              ),
            ),
          Divider(
            height: 1,
            color: cs.outlineVariant.withValues(alpha: 0.25),
          ),
          TpHover(
            key: const Key('scheduled-tasks-manage'),
            onTap: onManage,
            borderRadius: BorderRadius.circular(6),
            hoverColor: cs.onSurface.withValues(alpha: 0.06),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
            child: Row(
              children: [
                Icon(Icons.tune_rounded, size: 15, color: cs.onSurfaceVariant),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    l10n.automationsManageAll,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: styles.smMediumColored(cs.onSurfaceVariant),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ScheduledTaskRow extends StatelessWidget {
  const _ScheduledTaskRow({required this.automation, required this.onTap});

  final Automation automation;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final styles = TpTextStyles.of(context);
    final cs = Theme.of(context).colorScheme;
    final next = automation.nextRunAtMs;
    final timeLabel = next == null
        ? l10n.automationsNextRunNone
        : l10n.automationsNextRun(formatScheduledTaskNextRun(next));

    return TpHover(
      key: ValueKey('scheduled-task-${automation.id}'),
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      hoverColor: cs.onSurface.withValues(alpha: 0.06),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            automation.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: styles.smMediumColored(cs.onSurface),
          ),
          const SizedBox(height: 2),
          Text(
            timeLabel,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: styles.xs.copyWith(color: cs.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}
```

- [ ] **Step 9: 运行测试确认通过**

Run: `cd client && dart run tool/run_tests.dart test/services/automation/scheduled_task_summary_test.dart test/widgets/workspace_status_bar/scheduled_tasks_status_item_test.dart`
Expected: 全部 PASS。

- [ ] **Step 10: 检查点**

Run: `cd client && flutter analyze --no-fatal-infos --no-fatal-warnings`
Expected: 无错误。不要提交（除非用户明确要求）。

---

### Task 5: 接入底部状态栏宿主

**Files:**
- Modify: `client/lib/pages/home_workspace/global_resource_manager_host.dart`
- Test: `client/test/smoke/app_shell_smoke_test.dart`（仅运行，不修改）

**Interfaces:**
- Consumes: `ScheduledTasksStatusItem`、`AutomationCubit.loadGlobal()`、`AutomationCubit.reloadPreservingScope()`、`AutomationEditorDialog.show(...)`、`kindForAutomation(...)`、`showAutomationsPanelDialog(..., allowCreate: false)`。
- Produces: 桌面端底部状态栏左侧出现全局定时任务胶囊。

- [ ] **Step 1: 加宿主接线**

在 `client/lib/pages/home_workspace/global_resource_manager_host.dart` 中：

新增导入：

```dart
import '../../cubits/automation_cubit.dart';
import '../../models/automation.dart';
import '../../models/automation_list_scope.dart';
import '../../pages/automations/automation_editor_dialog.dart';
import '../../pages/automations/automations_dialog.dart';
import '../../widgets/workspace_status_bar/scheduled_tasks_status_item.dart';
```

在 state 中加字段：

```dart
  var _automationGlobalLoaded = false;
```

在 `didChangeDependencies` 中，`_bindChatListener()` 之前加入：

```dart
    if (!_automationGlobalLoaded) {
      _automationGlobalLoaded = true;
      unawaited(context.read<AutomationCubit>().loadGlobal());
    }
```

在 `_openSshHostTerminal` 之前加入编辑回调：

```dart
  Future<void> _editAutomation(Automation automation) async {
    final cubit = context.read<AutomationCubit>();
    final saved = await AutomationEditorDialog.show(
      context,
      initial: automation,
      kind: kindForAutomation(automation),
      workspaceId: automation.workspaceId,
      sessionId: automation.sessionId,
    );
    if (saved != null && mounted) {
      await cubit.reloadPreservingScope();
    }
  }
```

把 `leadingItems` 改为：

```dart
                  leadingItems: [
                    ScheduledTasksStatusItem(
                      onEditAutomation: (automation) =>
                          unawaited(_editAutomation(automation)),
                      onManage: () => unawaited(
                        showAutomationsPanelDialog(
                          context,
                          listScope: const AutomationListScope.all(),
                          allowCreate: false,
                        ),
                      ),
                    ),
                    ManagedProviderUsageStatusItem(
                      onManage: () => context.go(
                        HomeGlobalView.managedProviders.homeLocation,
                      ),
                    ),
                  ],
```

- [ ] **Step 2: 静态检查**

Run: `cd client && flutter analyze --no-fatal-infos --no-fatal-warnings`
Expected: 无错误。

- [ ] **Step 3: 运行相关测试**

Run:

```bash
cd client && dart run tool/run_tests.dart \
  test/services/automation/scheduled_task_summary_test.dart \
  test/widgets/workspace_status_bar/scheduled_tasks_status_item_test.dart \
  test/pages/home_workspace/workspace/workspace_automations_section_test.dart \
  test/pages/automations/automations_dialog_page_test.dart \
  test/cubits/automation_cubit_test.dart \
  test/smoke/app_shell_smoke_test.dart
```

Expected: 全部 PASS。

- [ ] **Step 4: 完整测试（后台）**

Run: `cd client && dart run tool/run_tests.dart`
Expected: 全部 PASS。完成后才能声称任务完成。

- [ ] **Step 5: 手动视觉检查（如有显示环境）**

启动应用，确认：

- 左栏顶部是浅灰胶囊 + 闹钟 +「定时任务」，没有数量、时间、`+`。
- 桌面底部状态栏左侧出现定时任务胶囊；有任务时显示 `数量 · 时间`。
- 点开后能看到已启用任务，点击进入编辑；底部「管理全部定时任务」打开全局面板且没有 `+`。
- 没有可运行任务时胶囊显示 `0`，菜单显示空态。

如果当前环境无法启动图形界面，在结论里明确说明“未做手动视觉验证”。

- [ ] **Step 6: 检查点**

检查 `git status`，确认只包含本计划涉及的文件。不要提交（除非用户明确要求）。

---

## Self-Review

**Spec coverage：**

- 左栏浅灰闹钟胶囊、去掉统计与 `+` → Task 2。
- 桌面状态栏胶囊：数量 + 最近下次运行时间、compact、0 值 → Task 4。
- 菜单：已启用且未达上限、按下次运行排序、点击编辑、空态、管理全部 → Task 4 + Task 5。
- 全局面板隐藏 `+`、workspace 面板保留 `+` → Task 3 + Task 5。
- `globalAutomations` 快照与刷新 → Task 1 + Task 5。
- 移动端不变 → 仅接入 `leadingItems`，状态栏本身已在移动端隐藏。
- l10n → Task 2 + Task 4。
- 测试 → Task 1/2/3/4 + Task 5 汇总运行。

**Placeholder scan：** 无 TBD / TODO；每个代码步骤都给出了实际代码。

**Type consistency：**

- `globalAutomations`（state 字段）在 Task 1 定义，Task 4 读取，名称一致。
- `loadGlobal()` 在 Task 1 定义，Task 5 调用。
- `ScheduledTaskSummary.active` / `nextRunAtMs` / `formatScheduledTaskNextRun` 在 Task 4 定义并在同任务中使用。
- `allowCreate` 在 Task 3 定义，Task 5 以 `false` 传入。
- `ScheduledTasksStatusItem` 的 `onEditAutomation` / `onManage` 在 Task 4 定义，Task 5 注入。
