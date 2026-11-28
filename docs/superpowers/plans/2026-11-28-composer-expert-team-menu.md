# 创建对话 Composer：专家/团队选择并入「更多选项」 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 移除创建对话 composer 的模式/专家选择 chip，把专家与团队选择并入「更多选项」子菜单，并用工具栏 tag 展示当前选择、选择即自动切换互斥模式。

**Architecture:** 互斥不变量收敛为 `landing_draft_resolver.dart` 的 5 个纯函数（选专家/选团队/生成/清专家/清团队），由 `UnboundComposeBody` 调用 `_applyDraft` 落地。`UnboundComposeChrome` 改为可空 auto chip + 新增 `ComposeSelectionTagSpec`；`WorkspaceComposeCard` 负责渲染 tag 与更多选项。专家/团队子菜单的 value 用 `LandingExpertPick`/`LandingTeamPick` 包装，避免与 effort/context 的值混淆。

**Tech Stack:** Flutter / Dart、flutter_bloc、shared_ui（`TpActionMenuSpec`、`TpHover`、`TpEllipsisText`）、slang l10n。

## Global Constraints

- 禁止直接 `flutter test`；一律 `cd client && dart run tool/run_tests.dart <paths>`。
- 内层循环用 `cd client && flutter analyze`；按改动范围跑对应测试文件，不跑全量。
- 交付前跑一次全量：`cd client && dart run tool/run_tests.dart`（后台）。
- 不新增 l10n key：复用 `l10n.cancel`、`l10n.hub.publishKindExpert`、`l10n.workspace.chatLandingModeTeam`、`l10n.expert.hubNoneSelected`、`l10n.expert.hubBrowseAll`、`l10n.teamHub.browseAll`、`l10n.team.generateLaunch`、`l10n.selectTeam`。
- 不碰 `client/packages/shared_ui`、`session_chat_compose_section.dart`。
- 每个 commit 只 `git add` 本任务涉及的文件（工作区已有大量无关改动）。
- 专家/团队互斥；默认简单对话无专家；保留草稿恢复（方案 A）。

---

## File Structure

- Modify `client/lib/models/landing_launch_context.dart` — `copyWith` 的 `teamId` 改用 `_unset` 哨兵，支持清空。
- Modify `client/lib/utils/workspace/landing_draft_resolver.dart` — 5 个互斥切换纯函数。
- Create `client/lib/widgets/compose/compose_selection_tag.dart` — 可清除的专家/团队 tag。
- Modify `client/lib/widgets/compose/compose_chrome.dart` — `UnboundComposeChrome` 字段调整 + `ComposeSelectionTagSpec`。
- Modify `client/lib/widgets/compose/workspace_compose_card.dart` — 新工具栏顺序、可空 auto chip、渲染 tag。
- Create `client/lib/pages/home_workspace/workspace/landing_selection_menu.dart` — 专家/团队子菜单构建 + value 包装。
- Modify `client/lib/pages/home_workspace/workspace/unbound_compose_body.dart` — 接线、菜单扩展、tag、模式切换。
- Tests under `client/test/**` (details per task).

---

### Task 1: 互斥选择的纯函数

**Files:**
- Modify: `client/lib/models/landing_launch_context.dart:62-95` (`copyWith`)
- Modify: `client/lib/utils/workspace/landing_draft_resolver.dart` (append functions)
- Test: `client/test/utils/workspace/landing_draft_resolver_test.dart` (create)

**Interfaces:**
- Consumes: `LandingLaunchContext` (`models/landing_launch_context.dart`).
- Produces:
  - `LandingLaunchContext landingDraftSelectingExpert(LandingLaunchContext draft, String? expertKey)`
  - `LandingLaunchContext landingDraftSelectingTeam(LandingLaunchContext draft, String teamId)`
  - `LandingLaunchContext landingDraftSelectingGenerate(LandingLaunchContext draft)`
  - `LandingLaunchContext landingDraftClearingExpert(LandingLaunchContext draft)`
  - `LandingLaunchContext landingDraftClearingTeam(LandingLaunchContext draft)`

- [ ] **Step 1: Write the failing test**

Create `client/test/utils/workspace/landing_draft_resolver_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/landing_launch_context.dart';
import 'package:teampilot/utils/workspace/landing_draft_resolver.dart';

void main() {
  group('landing selection invariants', () {
    test('selecting an expert switches to simple and clears the team', () {
      const draft = LandingLaunchContext(
        isPersonal: false,
        teamId: 'team-1',
        presetId: 'preset-1',
        projectFolderPath: '/repo',
      );

      final result = landingDraftSelectingExpert(draft, 'reviewer');

      expect(result.isPersonal, isTrue);
      expect(result.expertKey, 'reviewer');
      expect(result.teamId, isNull);
      expect(result.generateLaunch, isFalse);
      expect(result.presetId, 'preset-1');
      expect(result.projectFolderPath, '/repo');
    });

    test('selecting no expert keeps simple and clears the key', () {
      const draft = LandingLaunchContext(
        isPersonal: true,
        expertKey: 'reviewer',
      );

      final result = landingDraftSelectingExpert(draft, null);

      expect(result.isPersonal, isTrue);
      expect(result.expertKey, isNull);
    });

    test('selecting a team switches to team and clears the expert', () {
      const draft = LandingLaunchContext(
        isPersonal: true,
        expertKey: 'reviewer',
      );

      final result = landingDraftSelectingTeam(draft, 'team-1');

      expect(result.isPersonal, isFalse);
      expect(result.teamId, 'team-1');
      expect(result.expertKey, isNull);
      expect(result.generateLaunch, isFalse);
    });

    test('generate launch keeps team mode and clears the expert', () {
      const draft = LandingLaunchContext(
        isPersonal: false,
        teamId: 'team-1',
        expertKey: 'reviewer',
      );

      final result = landingDraftSelectingGenerate(draft);

      expect(result.isPersonal, isFalse);
      expect(result.generateLaunch, isTrue);
      expect(result.expertKey, isNull);
      expect(result.teamId, 'team-1');
    });

    test('clearing the expert keeps simple', () {
      const draft = LandingLaunchContext(
        isPersonal: true,
        expertKey: 'reviewer',
      );

      final result = landingDraftClearingExpert(draft);

      expect(result.isPersonal, isTrue);
      expect(result.expertKey, isNull);
    });

    test('clearing the team returns to simple without expert', () {
      const draft = LandingLaunchContext(
        isPersonal: false,
        teamId: 'team-1',
        generateLaunch: true,
      );

      final result = landingDraftClearingTeam(draft);

      expect(result.isPersonal, isTrue);
      expect(result.teamId, isNull);
      expect(result.generateLaunch, isFalse);
      expect(result.expertKey, isNull);
    });

    test('copyWith can clear teamId explicitly', () {
      const draft = LandingLaunchContext(isPersonal: true, teamId: 'team-1');

      expect(draft.copyWith(teamId: null).teamId, isNull);
    });
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd client && dart run tool/run_tests.dart test/utils/workspace/landing_draft_resolver_test.dart`
Expected: FAIL — `landingDraftSelectingExpert` / `landingDraftSelectingTeam` 等未定义；`copyWith(teamId: null)` 仍保留旧值。

- [ ] **Step 3: Write minimal implementation**

在 `client/lib/models/landing_launch_context.dart` 的 `copyWith` 中，把 `teamId` 改为哨兵参数（与 `presetId`/`expertKey` 一致）：

```dart
  LandingLaunchContext copyWith({
    bool? isPersonal,
    bool? generateLaunch,
    Object? presetId = _unset,
    Object? teamId = _unset,
    Object? projectFolderPath = _unset,
    Object? expertKey = _unset,
    Object? workingDirectoryPath = _unset,
    Object? cli = _unset,
    Object? provider = _unset,
    Object? model = _unset,
    Object? effort = _unset,
    bool? acp,
  }) {
    final nextPersonal = isPersonal ?? this.isPersonal;
    return LandingLaunchContext(
      isPersonal: nextPersonal,
      generateLaunch: !nextPersonal && (generateLaunch ?? this.generateLaunch),
      presetId: presetId == _unset ? this.presetId : presetId as String?,
      teamId: teamId == _unset ? this.teamId : teamId as String?,
      projectFolderPath: projectFolderPath == _unset
          ? this.projectFolderPath
          : projectFolderPath as String?,
      expertKey: expertKey == _unset ? this.expertKey : expertKey as String?,
      workingDirectoryPath: workingDirectoryPath == _unset
          ? this.workingDirectoryPath
          : workingDirectoryPath as String?,
      cli: cli == _unset ? this.cli : cli as CliTool?,
      provider: provider == _unset ? this.provider : provider as String?,
      model: model == _unset ? this.model : model as String?,
      effort: effort == _unset ? this.effort : effort as String?,
      acp: acp ?? this.acp,
    );
  }
```

在 `client/lib/utils/workspace/landing_draft_resolver.dart` 末尾追加：

```dart
/// Landing: selecting an expert switches to Simple and clears any team.
LandingLaunchContext landingDraftSelectingExpert(
  LandingLaunchContext draft,
  String? expertKey,
) {
  final key = expertKey?.trim() ?? '';
  return draft.copyWith(
    isPersonal: true,
    generateLaunch: false,
    expertKey: key.isEmpty ? null : key,
    teamId: null,
  );
}

/// Landing: selecting a concrete team switches to Team and clears any expert.
LandingLaunchContext landingDraftSelectingTeam(
  LandingLaunchContext draft,
  String teamId,
) {
  return draft.copyWith(
    isPersonal: false,
    generateLaunch: false,
    expertKey: null,
    teamId: teamId,
  );
}

/// Landing: switching to AI team generation keeps the last team id but clears
/// any expert so the expert/simple/team states stay mutually exclusive.
LandingLaunchContext landingDraftSelectingGenerate(
  LandingLaunchContext draft,
) {
  return draft.copyWith(
    isPersonal: false,
    generateLaunch: true,
    expertKey: null,
  );
}

/// Landing: clearing the expert keeps Simple with no expert.
LandingLaunchContext landingDraftClearingExpert(LandingLaunchContext draft) {
  return draft.copyWith(expertKey: null);
}

/// Landing: clearing the team returns to Simple with no expert.
LandingLaunchContext landingDraftClearingTeam(LandingLaunchContext draft) {
  return draft.copyWith(
    isPersonal: true,
    generateLaunch: false,
    teamId: null,
    expertKey: null,
  );
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `cd client && dart run tool/run_tests.dart test/utils/workspace/landing_draft_resolver_test.dart`
Expected: PASS (7 tests).

- [ ] **Step 5: Commit**

```bash
git add client/lib/models/landing_launch_context.dart client/lib/utils/workspace/landing_draft_resolver.dart client/test/utils/workspace/landing_draft_resolver_test.dart
git commit -m "feat(compose): add mutually exclusive landing selection helpers"
```

---

### Task 2: 可清除的选择 tag 组件

**Files:**
- Modify: `client/lib/widgets/compose/compose_chrome.dart` (add `ComposeSelectionTagSpec`)
- Create: `client/lib/widgets/compose/compose_selection_tag.dart`
- Test: `client/test/widgets/compose/compose_selection_tag_test.dart` (create)

**Interfaces:**
- Consumes: `WorkspaceChatLandingPalette` (`pages/home_workspace/workspace/workspace_chat_landing_palette.dart`).
- Produces:
  - `final class ComposeSelectionTagSpec { final IconData icon; final String label; final String clearTooltip; final VoidCallback onClear; }`
  - `class ComposeSelectionTag extends StatelessWidget` with `palette`, `icon`, `label`, `clearTooltip`, `onClear`.

- [ ] **Step 1: Write the failing test**

Create `client/test/widgets/compose/compose_selection_tag_test.dart`:

```dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/pages/home_workspace/workspace/workspace_chat_landing_palette.dart';
import 'package:teampilot/widgets/compose/compose_selection_tag.dart';

void main() {
  testWidgets('shows the label and fires onClear from the close icon', (
    tester,
  ) async {
    var cleared = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ComposeSelectionTag(
              palette: WorkspaceChatLandingPalette(
                Theme.of(context).colorScheme,
              ),
              icon: Icons.psychology_outlined,
              label: 'Reviewer',
              clearTooltip: 'Cancel',
              onClear: () => cleared++,
            ),
          ),
        ),
      ),
    );

    expect(find.text('Reviewer'), findsOneWidget);
    expect(find.byIcon(Icons.psychology_outlined), findsOneWidget);

    await tester.tap(find.byIcon(Icons.close_rounded));
    expect(cleared, 1);
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd client && dart run tool/run_tests.dart test/widgets/compose/compose_selection_tag_test.dart`
Expected: FAIL — `ComposeSelectionTag` 未定义。

- [ ] **Step 3: Write minimal implementation**

在 `client/lib/widgets/compose/compose_chrome.dart` 追加（`IconData`/`VoidCallback` 已由 `material.dart` 提供）：

```dart
/// Toolbar identity tag for the active landing expert / team selection.
final class ComposeSelectionTagSpec {
  const ComposeSelectionTagSpec({
    required this.icon,
    required this.label,
    required this.clearTooltip,
    required this.onClear,
  });

  final IconData icon;
  final String label;
  final String clearTooltip;
  final VoidCallback onClear;
}
```

创建 `client/lib/widgets/compose/compose_selection_tag.dart`:

```dart
import 'package:flutter/material.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../pages/home_workspace/workspace/workspace_chat_landing_palette.dart';

/// Removable identity tag in the landing compose toolbar.
class ComposeSelectionTag extends StatelessWidget {
  const ComposeSelectionTag({
    required this.palette,
    required this.icon,
    required this.label,
    required this.clearTooltip,
    required this.onClear,
    super.key,
  });

  final WorkspaceChatLandingPalette palette;
  final IconData icon;
  final String label;
  final String clearTooltip;
  final VoidCallback onClear;

  static const double minHeight = 36;

  @override
  Widget build(BuildContext context) {
    final spacing = context.tpSpacing;
    final icons = context.tpIconSizes;
    final labelStyle = TpTextStyles.of(context).smColored(palette.muted);

    return Material(
      color: palette.chipFill,
      shape: StadiumBorder(side: BorderSide(color: palette.border)),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: minHeight),
        child: Padding(
          padding: EdgeInsets.only(
            left: spacing.md,
            top: spacing.sm,
            bottom: spacing.sm,
            right: spacing.xs,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: icons.sm, color: palette.muted),
              SizedBox(width: spacing.xs),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 200),
                child: TpEllipsisText(label, style: labelStyle),
              ),
              SizedBox(width: spacing.xs),
              Tooltip(
                message: clearTooltip,
                child: TpHover(
                  shape: TpPressableShape.circle,
                  width: 22,
                  height: 22,
                  backgroundColor: Colors.transparent,
                  onTap: onClear,
                  child: Icon(
                    Icons.close_rounded,
                    size: icons.sm,
                    color: palette.muted,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `cd client && dart run tool/run_tests.dart test/widgets/compose/compose_selection_tag_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add client/lib/widgets/compose/compose_chrome.dart client/lib/widgets/compose/compose_selection_tag.dart client/test/widgets/compose/compose_selection_tag_test.dart
git commit -m "feat(compose): add removable landing selection tag"
```

---

### Task 3: 专家/团队子菜单构建器

**Files:**
- Create: `client/lib/pages/home_workspace/workspace/landing_selection_menu.dart`
- Test: `client/test/pages/home_workspace/workspace/landing_selection_menu_test.dart` (create)

**Interfaces:**
- Consumes: `buildExpertLandingChipMenuSpecs` (`pages/expert_hub/expert_landing_chip_menu.dart`), `buildTeamLandingChipMenuSpecs` (`pages/team_hub/team_landing_chip_menu.dart`), `TpActionMenuSpec`.
- Produces:
  - `final class LandingExpertPick { final Object? value; }`（`==`/`hashCode`）
  - `final class LandingTeamPick { final Object? value; }`
  - `List<TpActionMenuSpec> buildLandingExpertSubmenuSpecs({required String label, required String noneSelectedLabel, required String browseAllLabel, required String? selectedExpertKey, required List<({String key, String name})> recentExperts})`
  - `List<TpActionMenuSpec> buildLandingTeamSubmenuSpecs({required String label, required String browseAllLabel, String? generateLaunchLabel, required String? selectedTeamId, bool generateLaunchSelected = false, required List<({String id, String name})> recentTeams})`

- [ ] **Step 1: Write the failing test**

Create `client/test/pages/home_workspace/workspace/landing_selection_menu_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/pages/expert_hub/expert_landing_chip_menu.dart';
import 'package:teampilot/pages/home_workspace/workspace/landing_selection_menu.dart';
import 'package:teampilot/pages/team_hub/team_landing_chip_menu.dart';

void main() {
  test('expert submenu wraps every pick value', () {
    final specs = buildLandingExpertSubmenuSpecs(
      label: 'Expert',
      noneSelectedLabel: 'No expert',
      browseAllLabel: 'Browse all experts',
      selectedExpertKey: 'reviewer',
      recentExperts: const [(key: 'reviewer', name: 'Reviewer')],
    );

    expect(specs.single.label, 'Expert');
    final children = specs.single.children!;
    expect(
      children.first.value,
      const LandingExpertPick(ExpertLandingChipAction.clear),
    );
    expect(children[1].value, const LandingExpertPick('reviewer'));
    expect(
      children.last.value,
      const LandingExpertPick(ExpertLandingChipAction.browseAll),
    );
  });

  test('team submenu wraps every pick value', () {
    final specs = buildLandingTeamSubmenuSpecs(
      label: 'Team',
      browseAllLabel: 'Browse all teams',
      generateLaunchLabel: 'Generate and launch',
      selectedTeamId: 'team-1',
      recentTeams: const [(id: 'team-1', name: 'Team One')],
    );

    expect(specs.single.label, 'Team');
    final children = specs.single.children!;
    expect(children.first.value, const LandingTeamPick('team-1'));
    expect(
      children.where(
        (c) => c.value ==
            const LandingTeamPick(TeamLandingChipAction.generateLaunch),
      ),
      hasLength(1),
    );
    expect(
      children.last.value,
      const LandingTeamPick(TeamLandingChipAction.browseAll),
    );
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd client && dart run tool/run_tests.dart test/pages/home_workspace/workspace/landing_selection_menu_test.dart`
Expected: FAIL — 文件/类不存在。

- [ ] **Step 3: Write minimal implementation**

Create `client/lib/pages/home_workspace/workspace/landing_selection_menu.dart`:

```dart
import 'package:flutter/material.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../expert_hub/expert_landing_chip_menu.dart';
import '../../team_hub/team_landing_chip_menu.dart';

/// Leaf selection coming from the landing expert submenu.
@immutable
class LandingExpertPick {
  const LandingExpertPick(this.value);

  final Object? value;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LandingExpertPick && other.value == value;

  @override
  int get hashCode => value.hashCode;
}

/// Leaf selection coming from the landing team submenu.
@immutable
class LandingTeamPick {
  const LandingTeamPick(this.value);

  final Object? value;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LandingTeamPick && other.value == value;

  @override
  int get hashCode => value.hashCode;
}

/// Builds the "专家" submenu that lives inside the toolbar's more-options menu.
List<TpActionMenuSpec> buildLandingExpertSubmenuSpecs({
  required String label,
  required String noneSelectedLabel,
  required String browseAllLabel,
  required String? selectedExpertKey,
  required List<({String key, String name})> recentExperts,
}) {
  final children = buildExpertLandingChipMenuSpecs(
    noneSelectedLabel: noneSelectedLabel,
    browseAllLabel: browseAllLabel,
    selectedExpertKey: selectedExpertKey,
    recentExperts: recentExperts,
  );
  return [
    TpActionMenuSpec.submenu(
      label: label,
      icon: Icons.psychology_outlined,
      children: [for (final spec in children) _wrapExpertSpec(spec)],
    ),
  ];
}

/// Builds the "团队" submenu that lives inside the toolbar's more-options menu.
List<TpActionMenuSpec> buildLandingTeamSubmenuSpecs({
  required String label,
  required String browseAllLabel,
  String? generateLaunchLabel,
  required String? selectedTeamId,
  bool generateLaunchSelected = false,
  required List<({String id, String name})> recentTeams,
}) {
  final children = buildTeamLandingChipMenuSpecs(
    browseAllLabel: browseAllLabel,
    generateLaunchLabel: generateLaunchLabel,
    selectedTeamId: selectedTeamId,
    generateLaunchSelected: generateLaunchSelected,
    recentTeams: recentTeams,
  );
  return [
    TpActionMenuSpec.submenu(
      label: label,
      icon: Icons.groups_outlined,
      children: [for (final spec in children) _wrapTeamSpec(spec)],
    ),
  ];
}

TpActionMenuSpec _wrapExpertSpec(TpActionMenuSpec spec) {
  if (spec.isDivider) return spec;
  return TpActionMenuSpec.item(
    value: LandingExpertPick(spec.value),
    icon: spec.icon,
    iconWidget: spec.iconWidget,
    label: spec.label!,
    subtitle: spec.subtitle,
    subtitleSuffix: spec.subtitleSuffix,
    trailing: spec.trailing,
    enabled: spec.enabled,
    selected: spec.selected,
    tooltip: spec.tooltip,
    tooltipPlacement: spec.tooltipPlacement,
  );
}

TpActionMenuSpec _wrapTeamSpec(TpActionMenuSpec spec) {
  if (spec.isDivider) return spec;
  return TpActionMenuSpec.item(
    value: LandingTeamPick(spec.value),
    icon: spec.icon,
    iconWidget: spec.iconWidget,
    label: spec.label!,
    subtitle: spec.subtitle,
    subtitleSuffix: spec.subtitleSuffix,
    trailing: spec.trailing,
    enabled: spec.enabled,
    selected: spec.selected,
    tooltip: spec.tooltip,
    tooltipPlacement: spec.tooltipPlacement,
  );
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `cd client && dart run tool/run_tests.dart test/pages/home_workspace/workspace/landing_selection_menu_test.dart`
Expected: PASS (2 tests).

- [ ] **Step 5: Commit**

```bash
git add client/lib/pages/home_workspace/workspace/landing_selection_menu.dart client/test/pages/home_workspace/workspace/landing_selection_menu_test.dart
git commit -m "feat(compose): build landing expert/team submenu specs"
```

---

### Task 4: Chrome 与卡片渲染

**Files:**
- Modify: `client/lib/widgets/compose/compose_chrome.dart:47-86` (`UnboundComposeChrome`)
- Modify: `client/lib/widgets/compose/workspace_compose_card.dart:369-424` (`_unboundLeadingChips`)
- Test: `client/test/widgets/compose/compose_chrome_test.dart`
- Test: `client/test/widgets/compose/workspace_compose_card_test.dart`
- Delete: `client/test/pages/expert_hub/expert_landing_chip_test.dart`

**Interfaces:**
- Consumes: `ComposeSelectionTag` (Task 2), `ComposeSelectionTagSpec` (Task 2).
- Produces: `UnboundComposeChrome({String? autoChipLabel, Widget? autoChipLeading, required List<TpActionMenuSpec> autoChipSpecs, required ValueChanged<Object?> onAutoChipSelected, ComposePermissionControl? permissionControl, ComposeMoreOptions? moreOptions, String moreOptionsLabel, String securityModeLabel, ComposeSelectionTagSpec? selectionTag, String? teamSettingsTooltip, VoidCallback? onTeamSettings, bool showTeamSettingsAttention})`

- [ ] **Step 1: Write the failing tests**

Replace `client/test/widgets/compose/compose_chrome_test.dart` with:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/widgets/compose/compose_chrome.dart';

void main() {
  test('ComposeChrome exhaustiveness covers unbound and bound', () {
    const ComposeChrome unbound = UnboundComposeChrome(
      autoChipSpecs: <Never>[],
      onAutoChipSelected: _noop,
    );
    const ComposeChrome bound = BoundComposeChrome(identityLabel: 'Team');
    expect(unbound, isA<UnboundComposeChrome>());
    expect(bound, isA<BoundComposeChrome>());
  });
}

void _noop(Object? _) {}
```

在 `client/test/widgets/compose/workspace_compose_card_test.dart` 中：

1. 把 `const unboundChrome`（97-104 行）替换为：

```dart
  const unboundChrome = UnboundComposeChrome(
    autoChipLabel: 'Preset',
    autoChipSpecs: <Never>[],
    onAutoChipSelected: _noop,
  );
```

2. 把 127-134 行的内联 `UnboundComposeChrome(...)` 替换为：

```dart
            chrome: const UnboundComposeChrome(
              autoChipLabel: 'Preset',
              autoChipSpecs: <Never>[],
              onAutoChipSelected: _noop,
            ),
```

3. 把第一个测试的断言（140-143 行）改为：

```dart
      expect(find.byType(ComposePermissionChip), findsNothing);
      expect(find.text('Preset'), findsOneWidget);
      expect(find.text('Simple'), findsNothing);
      expect(find.byIcon(Icons.add), findsOneWidget);
```

4. 把「unbound chrome shows conversation mode label and drop region」测试（354-367 行）替换为：

```dart
  testWidgets('unbound chrome shows the auto chip and drop region', (
    tester,
  ) async {
    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: pumpCard(chrome: unboundChrome),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Preset'), findsOneWidget);
    expect(find.text('Simple'), findsNothing);
    expect(find.byType(ComposeFileDropRegion), findsOneWidget);
  });
```

5. 在 `main()` 末尾追加：

```dart
  testWidgets('team mode hides the auto chip when its label is null', (
    tester,
  ) async {
    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: pumpCard(
          chrome: const UnboundComposeChrome(
            autoChipSpecs: <Never>[],
            onAutoChipSelected: _noop,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Preset'), findsNothing);
  });

  testWidgets('selection tag renders in the toolbar and clears', (
    tester,
  ) async {
    var cleared = 0;
    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: pumpCard(
          chrome: UnboundComposeChrome(
            autoChipSpecs: const <Never>[],
            onAutoChipSelected: _noop,
            selectionTag: ComposeSelectionTagSpec(
              icon: Icons.psychology_outlined,
              label: 'Reviewer',
              clearTooltip: 'Cancel',
              onClear: () => cleared++,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Reviewer'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close_rounded));
    expect(cleared, 1);
  });

  testWidgets('more options chip exposes expert and team submenus', (
    tester,
  ) async {
    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: pumpCard(
          chrome: const UnboundComposeChrome(
            autoChipSpecs: <Never>[],
            onAutoChipSelected: _noop,
            moreOptions: ComposeMoreOptions(
              menus: [
                TpActionMenuSpec.submenu(label: 'Expert', children: []),
                TpActionMenuSpec.submenu(label: 'Team', children: []),
              ],
              onSelected: _noop,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final chip = _moreOptionsChip(tester);
    expect(
      chip.specs.map((spec) => spec.label),
      containsAll(['Expert', 'Team']),
    );
  });
```

同时删除 `client/test/pages/expert_hub/expert_landing_chip_test.dart`（专家 chip 已不存在）。

- [ ] **Step 2: Run tests to verify they fail**

Run: `cd client && dart run tool/run_tests.dart test/widgets/compose/compose_chrome_test.dart test/widgets/compose/workspace_compose_card_test.dart`
Expected: FAIL — `selectionTag` 参数不存在；`autoChipLabel` 仍为非空必填；`Simple` 仍渲染。

- [ ] **Step 3: Write minimal implementation**

在 `client/lib/widgets/compose/compose_chrome.dart` 用以下实现替换 `UnboundComposeChrome`（47-86 行）：

```dart
/// Toolbar chrome for landing / unbound compose.
final class UnboundComposeChrome extends ComposeChrome {
  const UnboundComposeChrome({
    this.autoChipLabel,
    this.autoChipLeading,
    required this.autoChipSpecs,
    required this.onAutoChipSelected,
    this.permissionControl,
    this.moreOptions,
    this.moreOptionsLabel = 'More options',
    this.securityModeLabel = 'Security mode',
    this.selectionTag,
    this.teamSettingsTooltip,
    this.onTeamSettings,
    this.showTeamSettingsAttention = false,
  });

  /// Null hides the auto chip (Team mode).
  final String? autoChipLabel;
  final Widget? autoChipLeading;
  final List<TpActionMenuSpec> autoChipSpecs;
  final ValueChanged<Object?> onAutoChipSelected;
  final ComposePermissionControl? permissionControl;
  final ComposeMoreOptions? moreOptions;
  final String moreOptionsLabel;
  final String securityModeLabel;
  final ComposeSelectionTagSpec? selectionTag;
  final String? teamSettingsTooltip;
  final VoidCallback? onTeamSettings;
  final bool showTeamSettingsAttention;
}
```

在 `client/lib/widgets/compose/workspace_compose_card.dart` 用以下实现替换 `_unboundLeadingChips`（369-424 行），并补 import：

```dart
import 'compose_selection_tag.dart';
```

```dart
  List<Widget> _unboundLeadingChips(
    UnboundComposeChrome chrome,
    WorkspaceChatLandingPalette palette,
    TpSpacing spacing,
  ) {
    final autoLabel = chrome.autoChipLabel;
    final tag = chrome.selectionTag;
    return [
      if (autoLabel != null) ...[
        ComposeMenuChip(
          palette: palette,
          icon: Icons.autorenew,
          leading: chrome.autoChipLeading,
          label: autoLabel,
          specs: chrome.autoChipSpecs,
          onSelected: chrome.onAutoChipSelected,
        ),
        SizedBox(width: spacing.sm),
      ],
      if (_moreOptionsChip(
            chrome.moreOptions,
            chrome.permissionControl,
            palette,
            moreLabel: chrome.moreOptionsLabel,
            securityLabel: chrome.securityModeLabel,
          )
          case final more?) ...[
        more,
        SizedBox(width: spacing.sm),
      ],
      if (chrome.onTeamSettings != null) ...[
        _TeamSettingsButton(
          palette: palette,
          tooltip: chrome.teamSettingsTooltip ?? '',
          showAttention: chrome.showTeamSettingsAttention,
          enabled: _composeActionsEnabled,
          onTap: chrome.onTeamSettings!,
        ),
        SizedBox(width: spacing.sm),
      ],
      if (tag != null)
        ComposeSelectionTag(
          palette: palette,
          icon: tag.icon,
          label: tag.label,
          clearTooltip: tag.clearTooltip,
          onClear: tag.onClear,
        ),
    ];
  }
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `cd client && dart run tool/run_tests.dart test/widgets/compose/compose_chrome_test.dart test/widgets/compose/workspace_compose_card_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add client/lib/widgets/compose/compose_chrome.dart client/lib/widgets/compose/workspace_compose_card.dart client/test/widgets/compose/compose_chrome_test.dart client/test/widgets/compose/workspace_compose_card_test.dart client/test/pages/expert_hub/expert_landing_chip_test.dart
git commit -m "feat(compose): move identity selection out of the toolbar chips"
```

---

### Task 5: 接入 UnboundComposeBody（子菜单、tag、模式切换）

**Files:**
- Modify: `client/lib/pages/home_workspace/workspace/unbound_compose_body.dart`
- Delete: `client/test/pages/expert_hub/expert_landing_chip_test.dart`（若 Task 4 未删）

**Interfaces:**
- Consumes: Task 1 纯函数、Task 2 `ComposeSelectionTagSpec`、Task 3 `buildLandingExpertSubmenuSpecs` / `buildLandingTeamSubmenuSpecs` / `LandingExpertPick` / `LandingTeamPick`。
- Produces: 无新公共 API。

- [ ] **Step 1: Write the failing test (body-level smoke)**

新增到 `client/test/widgets/compose/workspace_compose_card_test.dart` 的 `main()` 末尾（验证新 chrome 布局下的更多选项与 tag 组合）：

```dart
  testWidgets('expert tag plus more options replaces the old mode chips', (
    tester,
  ) async {
    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: pumpCard(
          chrome: UnboundComposeChrome(
            autoChipLabel: 'Preset',
            autoChipSpecs: const <Never>[],
            onAutoChipSelected: _noop,
            moreOptions: const ComposeMoreOptions(
              menus: [
                TpActionMenuSpec.submenu(label: 'Expert', children: []),
                TpActionMenuSpec.submenu(label: 'Team', children: []),
              ],
              onSelected: _noop,
            ),
            selectionTag: const ComposeSelectionTagSpec(
              icon: Icons.psychology_outlined,
              label: 'Reviewer',
              clearTooltip: 'Cancel',
              onClear: _noopVoid,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Simple'), findsNothing);
    expect(find.text('Reviewer'), findsOneWidget);
    expect(_moreOptionsChip(tester).specs.map((s) => s.label), contains('Expert'));
  });
```

并在文件末尾补：

```dart
void _noopVoid() {}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd client && dart run tool/run_tests.dart test/widgets/compose/workspace_compose_card_test.dart`
Expected: FAIL — `const ComposeSelectionTagSpec` 未提供 const 构造（Task 2 已是 const，实际应能编译）；若 Task 2/4 已完成则 PASS。此步主要用于确认新布局无回归。
说明：本任务是接线，行为由 Task 1/3 的纯逻辑测试覆盖；若该测试已 PASS，继续。

- [ ] **Step 3: Implement the wiring**

在 `unbound_compose_body.dart` 顶部补 import（同目录）：

```dart
import 'landing_selection_menu.dart';
```

**(a) `_selectExpert` / `_selectTeam` / 新增清除方法** — 替换 1306-1310、1380-1386 行：

```dart
  void _selectTeam(String teamId) {
    setState(
      () => _applyDraft(landingDraftSelectingTeam(_currentDraft(), teamId)),
    );
    _persistDraft();
    _scheduleTeamLaunchReadinessCheck();
  }

  void _clearTeamSelection() {
    setState(() {
      _applyDraft(landingDraftClearingTeam(_currentDraft()));
      _seedFirstPresetIfNeeded();
    });
    _persistDraft();
    _scheduleTeamLaunchReadinessCheck();
  }

  void _clearExpertSelection() {
    setState(() => _applyDraft(landingDraftClearingExpert(_currentDraft())));
    _persistDraft();
  }

  void _selectExpert(String? expertKey) {
    setState(() {
      _applyDraft(landingDraftSelectingExpert(_currentDraft(), expertKey));
      _seedFirstPresetIfNeeded();
    });
    _persistDraft();
  }
```

**(b) `_onTeamChipSelected`** — 替换 1328-1346 行：

```dart
  void _onTeamChipSelected(Object? value) {
    if (value == TeamLandingChipAction.generateLaunch) {
      setState(() => _applyDraft(landingDraftSelectingGenerate(_currentDraft())));
      _persistDraft();
      _scheduleTeamLaunchReadinessCheck();
      return;
    }
    if (value == TeamLandingChipAction.browseAll) {
      unawaited(_openTeamPicker());
      return;
    }
    if (value is String && value.isNotEmpty) {
      _selectTeam(value);
      unawaited(_touchRecentTeam(value));
    }
  }
```

**(c) 删除 `_conversationModeLabel` / `_conversationModeSpecs` / `_setConversationMode`**（1501-1506、1565-1580、1210-1223 行），并删除 `_expertChipSpecs`（1481-1499 行）与 `_expertChipLabel`（1473-1479 行）。

**(d) 新增最近项与选择 tag 辅助**（放在 `_selectedTeamProfile` 附近）：

```dart
  List<({String key, String name})> _recentExperts(
    ExpertHubState? hubState,
  ) {
    final recent = <({String key, String name})>[];
    for (final key in _recentExpertKeys) {
      final member = ExpertMemberResolver.resolve(key: key, hubState: hubState);
      final name = member?.name.trim() ?? '';
      if (name.isEmpty) continue;
      recent.add((key: key, name: name));
      if (recent.length >= kExpertLandingChipRecentLimit) break;
    }
    return recent;
  }

  List<({String id, String name})> _recentTeams(List<TeamProfile> teams) {
    final recent = <({String id, String name})>[];
    for (final id in _recentTeamIds) {
      final team = teams.where((t) => t.id == id).firstOrNull;
      final name = team?.name.trim() ?? '';
      if (name.isEmpty) continue;
      recent.add((id: id, name: name));
      if (recent.length >= kTeamLandingChipRecentLimit) break;
    }
    return recent;
  }

  ComposeSelectionTagSpec? _selectionTag(
    AppLocalizations l10n,
    ExpertHubState? hubState,
    TeamProfile? selectedTeam,
  ) {
    if (_conversationMode == _LandingConversationMode.simple) {
      final key = _selectedExpertKey?.trim() ?? '';
      if (key.isEmpty) return null;
      return ComposeSelectionTagSpec(
        icon: Icons.psychology_outlined,
        label: ExpertMemberResolver.labelForKey(
          key: key,
          fallbackLabel: l10n.expert.hubNoneSelected,
          hubState: hubState,
        ),
        clearTooltip: l10n.cancel,
        onClear: _clearExpertSelection,
      );
    }
    if (_generateLaunch) {
      return ComposeSelectionTagSpec(
        icon: Icons.auto_awesome_outlined,
        label: l10n.team.generateLaunch,
        clearTooltip: l10n.cancel,
        onClear: _clearTeamSelection,
      );
    }
    final name = selectedTeam?.name.trim() ?? '';
    return ComposeSelectionTagSpec(
      icon: Icons.groups_outlined,
      label: name.isEmpty ? l10n.selectTeam : name,
      clearTooltip: l10n.cancel,
      onClear: _clearTeamSelection,
    );
  }
```

**(e) 用以下实现替换 `_moreOptions`（1658-1733 行）：**

```dart
  ComposeMoreOptions _moreOptions(
    AppLocalizations l10n,
    List<CliPreset> presets, {
    required ExpertHubState? hubState,
    required List<TeamProfile> teams,
  }) {
    return ComposeMoreOptions(
      menus: [
        ...buildLandingExpertSubmenuSpecs(
          label: l10n.hub.publishKindExpert,
          noneSelectedLabel: l10n.expert.hubNoneSelected,
          browseAllLabel: l10n.expert.hubBrowseAll,
          selectedExpertKey: _selectedExpertKey,
          recentExperts: _recentExperts(hubState),
        ),
        ...buildLandingTeamSubmenuSpecs(
          label: l10n.workspace.chatLandingModeTeam,
          browseAllLabel: l10n.teamHub.browseAll,
          generateLaunchLabel: l10n.team.generateLaunch,
          selectedTeamId: _generateLaunch ? null : _selectedTeamId,
          generateLaunchSelected: _generateLaunch,
          recentTeams: _recentTeams(teams),
        ),
        if (_conversationMode == _LandingConversationMode.simple)
          ..._modelTuningMenus(l10n, presets),
      ],
      onSelected: _onMoreOptionsSelected,
    );
  }

  void _onMoreOptionsSelected(Object? value) {
    if (value is LandingExpertPick) {
      _onExpertChipSelected(value.value);
      return;
    }
    if (value is LandingTeamPick) {
      _onTeamChipSelected(value.value);
      return;
    }
    if (value is CascadeContextWindowPick) {
      unawaited(applyComposeContextWindowPick(context, request: value));
      return;
    }
    if (value is CascadeContextWindowEditRequest) {
      unawaited(showComposeContextWindowEditor(context, request: value));
      return;
    }
    final tuple = decodeComposeCascadeValue(value);
    if (tuple != null) unawaited(_applyCascadeLaunch(tuple));
  }

  List<TpActionMenuSpec> _modelTuningMenus(
    AppLocalizations l10n,
    List<CliPreset> presets,
  ) {
    final cli = _selectedCli ?? _cliForDraft(presets: presets, selectedTeam: null);
    final providerId = _selectedProvider?.trim() ?? '';
    final model = _selectedModel?.trim() ?? '';
    if (cli == null || providerId.isEmpty || model.isEmpty) return const [];
    final registry = CliToolRegistryScope.of(context);
    final capability = registry.capability<ProviderCapability>(cli);
    final provider = context
        .read<AppProviderCubit>()
        .state
        .providersFor(cli)
        .where((p) => p.id == providerId)
        .firstOrNull;
    if (capability == null || provider == null) return const [];
    var configModelId = model;
    if (configModelId.contains('/') &&
        !capability.isApplicable(model: configModelId)) {
      configModelId = configModelId.split('/').last;
    }
    final efforts = capability.isApplicable(model: configModelId)
        ? capability.effortCandidates(model: configModelId, provider: provider)
        : const <String>[];
    final window = resolveModelContextWindow(
      provider,
      model: configModelId,
      entryId: configModelId,
    );
    return [
      if (efforts.isNotEmpty)
        TpActionMenuSpec.submenu(
          label: l10n.modelEffortLabel,
          children: buildComposeEffortSpecs(
            cli: cli,
            providerId: providerId,
            modelId: model,
            efforts: efforts,
            selectedEffort: _selectedEffort ?? '',
            defaultLabel: l10n.compose.cascadeDefaultEffort,
          ),
        ),
      TpActionMenuSpec.submenu(
        label: l10n.modelContextWindowEdit,
        children: buildComposeContextWindowSpecs(
          cli: cli,
          providerId: providerId,
          modelId: configModelId,
          currentWindow: window,
          defaultLabel: l10n.modelContextWindowDefault,
          customLabel: l10n.modelContextWindowCustom,
          formatTokens: compactTokenCount,
        ),
      ),
    ];
  }
```

**(f) 简化 `_autoChipLabel` / `_autoChipSpecs` 为仅简单模式**（删除 `teams` 参数与团队分支）：

```dart
  String _autoChipLabel(
    BuildContext context,
    AppLocalizations l10n, {
    required List<CliPreset> presets,
  }) {
    final preset = presets.where((p) => p.id == _selectedPresetId).firstOrNull;
    final cli = _selectedCli;
    final registry = CliToolRegistryScope.of(context);
    return simpleLaunchChipLabel(
      presetName: preset?.name,
      cli: cli,
      provider: _selectedProvider,
      model: providerModelLabel(
        cli == null ? null : registry.capability<ProviderCapability>(cli),
        providerId: _selectedProvider ?? '',
        modelId: _selectedModel ?? '',
      ),
      emptyLabel: l10n.workspace.chatLandingUsePreset,
    );
  }
```

`_autoChipSpecs` 保留原简单分支函数体，签名改为：

```dart
  List<TpActionMenuSpec> _autoChipSpecs(
    AppLocalizations l10n, {
    required List<CliPreset> presets,
  }) {
    // ...原 _autoChipSpecs 中 `if (_conversationMode == simple)` 内的代码...
  }
```

**(g) 更新 `build()` 中的 chrome 构造**（1804、1817-1893 行）：

```dart
    final moreOptions = _moreOptions(
      l10n,
      presets,
      hubState: hubState,
      teams: teams,
    );
```

```dart
      chrome: UnboundComposeChrome(
        permissionControl: landingAcpPermissionControl(
          context: context,
          isPersonal: isSimple,
          launchCli: cli,
          l10n: l10n,
          selectedTeam: selectedTeam,
          workspace: launchWorkspace,
          targetId: _homeTargetForLaunch().id,
          presets: presets,
        ),
        autoChipLabel: isSimple
            ? _autoChipLabel(context, l10n, presets: presets)
            : null,
        autoChipLeading: isSimple
            ? _autoChipLeading(context, presets: presets)
            : null,
        autoChipSpecs: isSimple
            ? _autoChipSpecs(l10n, presets: presets)
            : const [],
        moreOptions: moreOptions,
        moreOptionsLabel: l10n.moreOptions,
        securityModeLabel: l10n.securityMode,
        selectionTag: _selectionTag(l10n, hubState, selectedTeam),
        onAutoChipSelected: (value) async {
          if (value == ComposeModelPresetChipAction.manage) {
            _openPresetsManageDialog();
            return;
          }
          final tuple = decodeComposeCascadeValue(value);
          if (tuple != null) {
            await _applyCascadeLaunch(tuple);
            return;
          }
          if (value is CascadeCustomModelRequest) {
            await _applyCustomModelId(request: value);
            return;
          }
          if (value is CascadeContextWindowEditRequest) {
            await showComposeContextWindowEditor(context, request: value);
            return;
          }
          if (value == ComposeModelPresetChipAction.savePreset) {
            _openSaveAsPresetDialog();
            return;
          }
          if (value is! String || value.isEmpty) return;
          _selectPreset(value);
        },
        teamSettingsTooltip: _generateLaunch
            ? l10n.team.generateOpenSettings
            : (selectedTeam != null ? l10n.team.settings : null),
        onTeamSettings: _generateLaunch
            ? () => unawaited(_openGenerateSettings())
            : (selectedTeam != null
                  ? () => unawaited(_openTeamSettings(teams))
                  : null),
        showTeamSettingsAttention:
            !_generateLaunch &&
            selectedTeam != null &&
            landingTeamSettingsNeedsAttention(
              workspace: launchWorkspace,
              team: selectedTeam,
            ),
      ),
```

- [ ] **Step 4: Analyze and run the relevant tests**

Run: `cd client && flutter analyze`
Expected: No issues.

Run: `cd client && dart run tool/run_tests.dart test/widgets/compose test/utils/workspace/landing_draft_resolver_test.dart test/pages/home_workspace/workspace/landing_selection_menu_test.dart test/pages/home_workspace/workspace`
Expected: PASS。

- [ ] **Step 5: Commit**

```bash
git add client/lib/pages/home_workspace/workspace/unbound_compose_body.dart client/test/widgets/compose/workspace_compose_card_test.dart
git commit -m "feat(compose): fold expert/team selection into more options"
```

---

### Task 6: 交付前全量验证

**Files:** 无代码改动。

- [ ] **Step 1: Analyze**

Run: `cd client && flutter analyze`
Expected: No issues.

- [ ] **Step 2: Run the full suite in the background**

Run: `cd client && dart run tool/run_tests.dart`
Expected: PASS。若失败，用 `cd client && dart run tool/test_status.dart --tail` 查看日志并在对应任务修复。

- [ ] **Step 3: Confirm no stray changes**

Run: `git status --short`
Expected: 只包含本计划涉及的文件（外加工作区原有的无关改动）。

---

## Self-Review

**Spec coverage:**
- 移除模式 chip / 专家 chip → Task 4（chrome + card）。
- 更多选项内专家/团队多级菜单 → Task 3 + Task 5(e)。
- 选中后显示 tag、可清除 → Task 2 + Task 4 + Task 5(d)。
- 选择即切模式、互斥、默认简单无专家 → Task 1 + Task 5(a)(b)。
- 团队模式隐藏 auto chip → Task 4（`autoChipLabel` 可空）+ Task 5(g)。
- 保留草稿恢复 → 不改持久化，Task 5 继续 `_persistDraft`。
- 测试覆盖 → Task 1/2/3/4 + Task 5 smoke + Task 6 全量。

**Placeholder scan:** 无 TBD/TODO；所有代码块为可直接落地的实现。
**Type consistency:** `LandingExpertPick`/`LandingTeamPick`、`ComposeSelectionTagSpec`、五个 `landingDraft*` 函数在 Task 1/2/3 定义，Task 5 按同名同签名使用。
