# 创建对话 Composer：专家/团队选择并入「更多选项」

## 背景

创建对话的 composer 目前是 `UnboundComposeBody`（`pages/home_workspace/workspace/unbound_compose_body.dart`，约 2014 行），底部工具栏由 `UnboundComposeChrome` 描述，`WorkspaceComposeCard` 负责渲染。当前从左到右有 5 组控件：

1. **模式 chip**：简单对话 / 团队（`conversationMode*`）
2. **自动 chip**：简单模式选模型预设（CLI/provider/model）；团队模式选团队（`autoChip*`）
3. **更多选项 chip**：推理力度 / 上下文窗口（仅简单模式）+ 安全模式（由卡片追加）
4. **团队设置**按钮（仅团队模式）
5. **专家 chip**：仅简单模式（`expertChip*`）

底层数据模型 `LandingLaunchContext` 中，`isPersonal=true`（简单对话）才能带 `expertKey`；团队会话用 `teamId`。二者天然互斥，`_currentDraft()` 也已经 `expertKey: isSimple ? _selectedExpertKey : null`。

## 目标

1. 移除工具栏的模式选择 chip 和专家选择 chip。
2. 在「更多选项」菜单内新增 **专家**、**团队** 两个多级（submenu）入口。
3. 选中专家 / 团队后在工具栏同一行显示对应 **tag**（可一键清除）。
4. 选择即自动切模式：选专家 → 专家模式（简单对话 + 专家）；选团队 → 团队模式；默认简单对话无专家。
5. 专家与团队**互斥**：选团队清空专家，选专家清空团队。

## 非目标

- 不新增「专家 + 团队」组合模式。
- 不改动会话启动 / 持久化 / 深链 / 启动 gate 的语义。
- 不改动 `session_chat_compose_section.dart`（会话内继续对话的 bound composer）。
- 不改动团队 Hub / 专家 Hub 的浏览与克隆流程。

## 交互设计

### 工具栏最终形态

卡片底部一行，从左到右：

- **简单对话**：`[模型预设 chip]` `[更多选项]` `[专家 tag（有专家时）]` … 附件 / 发送
- **团队模式**：`[更多选项]` `[团队设置（有团队时）]` `[团队 tag]` … 附件 / 发送

- 删除模式 chip、专家 chip。
- 团队模式隐藏自动 chip（原来的团队选择器随之移入「更多选项」）；简单模式仍显示模型预设 chip。
- tag 位于原专家 chip 的位置（leading chips 末尾、附件按钮之前）。
- tag 样式：图标 + 名称 + 右侧 `×`。
  - 专家：`Icons.psychology_outlined`
  - 团队：`Icons.groups_outlined`
  - 生成并启动：`Icons.auto_awesome_outlined`，label 为「生成并启动」
- 点击 tag 的 `×` 清除当前选择并回到「简单对话无专家」。

### 「更多选项」菜单结构

`tune` 图标，两种模式都展示：

```
更多选项 ▸
├─ 专家 ▸       未选择专家(✓) / 最近专家(≤5) / ─ / 浏览全部专家…
├─ 团队 ▸       最近团队(≤5) / ─ / 生成并启动(✓) / 浏览全部团队…
├─ 推理力度 ▸      （仅简单模式且模型可解析）
├─ 上下文窗口 ▸    （仅简单模式）
└─ 安全模式 ▸      （由卡片在 permissionControl 非空时追加）
```

- 专家 / 团队子菜单复用现有 `buildExpertLandingChipMenuSpecs`（`pages/expert_hub/expert_landing_chip_menu.dart`）与 `buildTeamLandingChipMenuSpecs`（`pages/team_hub/team_landing_chip_menu.dart`）。
- 由于专家 key 与团队 id 都是字符串，共用同一个 `onSelected` 时需要区分来源：叶子项的 `value` 包装成两个互相独立的类型 `LandingExpertPick` / `LandingTeamPick`，分发时按类型判断；`ExpertLandingChipAction` / `TeamLandingChipAction` 枚举本身可直接区分。
- 安全模式仍由 `WorkspaceComposeCard._moreOptionsChip` 追加，保持在最后。

### 选择与模式切换规则（互斥）

用 `landing_draft_resolver.dart` 中的纯函数表达，composer 只负责调用：

| 动作 | 结果 |
| --- | --- |
| 选专家 `key` | `isPersonal=true, expertKey=key, teamId=null, generateLaunch=false` |
| 选「未选择专家」 | 只清除 `expertKey`，不改变当前模式（简单仍简单、团队仍团队） |
| 选团队 `id` | `isPersonal=false, teamId=id, expertKey=null, generateLaunch=false` |
| 选「生成并启动」 | `isPersonal=false, generateLaunch=true, expertKey=null` |
| 专家 tag × | `expertKey=null` |
| 团队 tag × | `isPersonal=true, teamId=null, generateLaunch=false` |

选择专家仍走现有 `_selectExpertWithPreflight`（能力预检 + 失败 toast + 最近使用记录）；选团队仍走 `_selectTeam` + `_touchRecentTeam`；「浏览全部」仍打开现有 `showExpertLandingPickerSheet` / `showTeamLandingPickerSheet`。

### 持久化

保持现有草稿恢复行为（已确认走方案 A）：上次选过专家 / 团队，下次打开 composer 仍恢复；从未选择时才是「简单对话无专家」。

## 代码改动

- `client/lib/widgets/compose/compose_chrome.dart`
  - `UnboundComposeChrome` 删除 `conversationModeLabel`、`conversationModeSpecs`、`onConversationModeSelected`、`expertChipLabel`、`expertChipSpecs`、`onExpertChipSelected`。
  - `autoChipLabel` 改为 `String?`；为 `null` 时不渲染自动 chip（团队模式）。
  - 新增 `Widget? selectionTag`。
- `client/lib/widgets/compose/workspace_compose_card.dart`
  - `_unboundLeadingChips` 按新顺序渲染；`autoChipLabel == null` 跳过自动 chip；末尾渲染 `selectionTag`。
- `client/lib/widgets/compose/compose_selection_tag.dart`（新增）
  - `ComposeSelectionTag`：图标 + label + `×`，复用 `WorkspaceChatLandingPalette` 视觉。
- `client/lib/pages/home_workspace/workspace/landing_selection_menu.dart`（新增）
  - `LandingExpertPick` / `LandingTeamPick` 值包装。
  - `buildLandingExpertSubmenuSpecs` / `buildLandingTeamSubmenuSpecs`：包装现有 chip 菜单的 value 并把它们嵌进 `TpActionMenuSpec.submenu`。
- `client/lib/pages/home_workspace/workspace/unbound_compose_body.dart`
  - 构建 chrome 时：删除模式 / 专家 chip 参数；团队模式 `autoChipLabel=null`；新增 `selectionTag`；`moreOptions` 始终非空并包含专家 / 团队子菜单。
  - `moreOptions.onSelected` 扩展：按 `LandingExpertPick` / `LandingTeamPick` / 两个枚举分发，再落回原有 effort / context 逻辑。
  - 新增 tag 清除与专家 / 团队选择的处理，改用纯函数。
  - 该文件已超 800 行，新增 UI 与菜单构建拆到上面两个新文件，避免继续膨胀。
- `client/lib/utils/workspace/landing_draft_resolver.dart`
  - 新增 5 个纯函数：`landingDraftSelectingExpert`、`landingDraftSelectingTeam`、`landingDraftSelectingGenerate`、`landingDraftClearingExpert`、`landingDraftClearingTeam`。

## 测试

- `client/test/widgets/compose/compose_chrome_test.dart`：适配构造参数。
- `client/test/widgets/compose/workspace_compose_card_test.dart`：
  - 简单模式显示模型 chip；团队模式（`autoChipLabel=null`）不显示。
  - `selectionTag` 渲染在工具栏中。
- `client/test/pages/expert_hub/expert_landing_chip_test.dart`：改为「更多选项含专家子菜单 + 选中后出现专家 tag」。
- 新增 `client/test/widgets/compose/compose_selection_tag_test.dart`：label 与 `×` 清除回调。
- 新增 `client/test/pages/home_workspace/workspace/landing_selection_menu_test.dart`：子菜单结构、value 包装、选中态。
- 新增 `client/test/utils/workspace/landing_draft_resolver_test.dart`（或补充现有）：5 个互斥纯函数。
- l10n 复用现有 key：`moreOptions`、`securityMode`、`hub.publishKindExpert`、`workspace.chatLandingModeTeam`、`expert.hubNoneSelected`、`expert.hubBrowseAll`、`teamHub.browseAll`、`team.generateLaunch`、`selectTeam`；如确需新文案再补 `client/lib/i18n/*`。

## 风险与兼容

- `UnboundComposeChrome` 字段删除会影响测试与唯一生产调用点，二者同批更新。
- 团队模式不再有自动 chip，团队 Lead 的模型配置仍在团队设置中，功能不丢失。
- 互斥不变量集中在纯函数里，避免多处 `setState` 各自维护造成状态不一致。

## 决策记录

- 专家与团队互斥（用户选择 A）。
- tag 显示在工具栏同一行、原专家 chip 位置（用户选择 C）。
- 团队模式隐藏自动 chip（用户选择 A）。
- 保留草稿恢复，不强制每次重置（用户选择 A）。
- 「未选择专家」只清除 expertKey，不切换模式（最终审查修正：团队模式下点它不得丢掉团队）。
