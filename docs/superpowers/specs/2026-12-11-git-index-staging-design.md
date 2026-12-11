# Git 索引级暂存 / 还原 / 编辑设计

日期：2026-12-11
状态：已确认方向，待审阅
范围：TeamPilot Flutter 客户端源代码管理面板与 diff 预览页

## 1. 目标

把 TeamPilot 当前“勾选 = 下次提交包含”的 IDEA 式选择模型，迁移为**真实 git index** 模型，并在 diff 预览页提供与 VS Code / Orca 对等的操作：

- 文件级：暂存、取消暂存、丢弃、编辑。
- 块级：暂存块、取消暂存块、还原块。
- diff 正文右键：普通文件编辑操作（打开、复制路径、重命名、删除等）加 git 操作。
- 源代码管理面板改为 Staged / Changes / Unversioned 三段，复选框直接映射 index。
- 提交只提交 index；AI 提交信息只基于已暂存内容。

非目标：

- 行/选区级部分暂存（只做 diff block 级）。
- 在“HEAD vs 工作区”的 File|Diff 切换视图里做块级暂存。
- 暂存操作撤销/重做历史。
- 重写 git 冲突解决 UI；冲突文件只提供文件级 stage/unstage。

## 2. 现状与差距

当前实现：

- `GitRepoStatus` 已经用 porcelain v2 解析出真实的 `staged` / `unstaged` 两个列表，并且同一路径可以同时出现在两侧。
- 但 `visibleGitChangesSections` 会按路径合并两侧，`GitState.selectedPaths` 是纯 UI 选择；`commitSelected` 提交时执行 `git add -- paths` 再 `git commit -- paths`。
- 源代码管理面板统一用 `ScmDiffMode.changes`（HEAD vs 工作区）打开 diff，因此无法可靠表达“index vs 工作区”的块级暂存。
- diff 页已有可写并排视图、`DiffHunkApplier.applyLeftToRight`、工作区写回与刷新链路，但只有“应用块”一个方向，且没有暂存块。

差距集中在：数据层缺少 index 读写原语、状态层把选择当 index、diff 页缺少 index 方向的块操作与文件菜单。

## 3. 总体架构

```text
源代码管理面板
  ├─ 三段列表（staged / changes / unversioned）
  ├─ 复选框 -> GitCubit.stage*/unstage*
  └─ 打开 diff -> ScmDiffIdentity(mode, repoRoot, targetId)
                        │
                        ▼
diff 预览页 (DiffEditorSurface / DiffViewer)
  ├─ 工具栏：文件级 stage / unstage / discard
  ├─ 块动作：side-by-side ribbon + unified action rail
  └─ 右键：文件编辑菜单 + git 操作
                        │
                        ▼
GitCubit
  ├─ stageFile / unstageFile / stageHunk / unstageHunk / discardPath
  ├─ indexTextFor / commit / generateCommitMessage
  └─ status refresh
                        │
                        ▼
GitService
  ├─ diffStaged / diffUnstaged / readIndexText
  ├─ stagePaths / unstagePaths / stageBlob / discardPath
  └─ commit / commitAmend / diffStagedPaths
```

分层保持不变：`services/git` 只做 git 原语与解析，`cubits/git_cubit.dart` 负责状态与操作编排，`widgets/git` 与 `widgets/diff` 只做展示和回调。

## 4. Git 数据层

### 4.1 新增 `GitService` API

所有方法沿用 `GitCommandRunner`，因此本地、WSL、SSH 行为一致。

```dart
Future<String> diffStaged(
  String dir,
  String relativePath, {
  bool ignoreWhitespace = false,
  bool fullContext = false,
});

Future<String> diffUnstaged(
  String dir,
  String relativePath, {
  bool ignoreWhitespace = false,
  bool fullContext = false,
  bool untracked = false,
});

Future<String> readIndexText(String dir, String relativePath);
Future<bool> hasHeadEntry(String dir, String relativePath);

Future<void> stagePaths(String dir, List<String> paths);
Future<void> unstagePaths(
  String dir,
  List<String> paths, {
  bool hasCommits = true,
});

Future<void> stageBlob(
  String dir,
  String relativePath,
  String text, {
  bool fileMissing = false,
  bool removeIndexEntryWhenEmpty = false,
});

Future<void> discardPath(
  String dir,
  String relativePath, {
  required bool untracked,
});

Future<String> diffStagedPaths(String dir, List<String> paths);
```

命令映射：

| 方法 | 命令 |
|---|---|
| `diffStaged` | `git diff --cached --no-color [-w] [-U1000000] -- <path>` |
| `diffUnstaged` 已跟踪 | `git diff --no-color [-w] [-U1000000] -- <path>` |
| `diffUnstaged` 未跟踪 | `git diff --no-index --no-color [-w] [-U1000000] /dev/null <path>` |
| `readIndexText` | `git show :<path>`；失败（未跟踪/不存在）返回 `''` |
| `hasHeadEntry` | `git ls-tree HEAD -- <path>`，stdout 非空即存在 |
| `stagePaths` | `git add -A -- <paths…>` |
| `unstagePaths` | `git restore --staged -- <paths…>`；`hasCommits == false` 时用 `git rm --cached -r -- <paths…>` |
| `stageBlob` 正常 | `git hash-object -w --stdin --path <path>`（取 stdout 的 hash），再 `git update-index --add --cacheinfo <mode>,<hash>,<path>` |
| `stageBlob` 文件已删除且内容为空 | `git update-index --force-remove -- <path>` |
| `stageBlob` 取消暂存后内容为空且 HEAD 无该路径 | `git update-index --force-remove -- <path>` |
| `discardPath` 已跟踪 | `git restore -- <path>` |
| `discardPath` 未跟踪 | `git clean -f -- <path>` |
| 提交 | `git commit -m <message>` |
| 修订 | `git commit --amend -m <message>` |
| 生成消息 diff | `git diff --cached --no-color -- <paths…>` |

`readIndexText` 只在 git 明确报告“路径不在 index”时返回 `''`（未跟踪、尚未暂存的新文件）；权限、仓库损坏等其它错误原样上抛。

`unstagePaths` 在 `hasCommits == false` 时直接使用 `git rm --cached -r`，避免对不存在的 HEAD 执行 `restore --staged`。`hasCommits` 来自 `GitRepoStatus.hasCommits`。旧版本 git 若同样不支持 `restore`，错误原样上抛，由现有错误提示展示。

### 4.2 `stageBlob` 的 mode 解析

`git update-index --cacheinfo` 必须带文件 mode。解析顺序：

1. 当前 index：`git ls-files -s -- <path>` 的第一列。
2. HEAD tree：`git ls-tree HEAD -- <path>` 的第一列（处理“staged 删除后取消暂存块”要恢复文件的情况）。
3. 新文件：`git add --intent-to-add -- <path>` 后重读 index（保留工作区可执行位）。
4. 兜底 `100644`。

`fileMissing == true && text.isEmpty` 时走 `--force-remove`，避免把“已删除文件”写成空 blob。

`removeIndexEntryWhenEmpty` 只由“取消暂存块”使用：当计算后的 index 内容为空，且该路径在 HEAD 中不存在（新文件被逐块取消暂存）时删除 index entry，使其回到未跟踪，而不是留下空 blob。HEAD 是否存在由 `git ls-tree HEAD -- <path>` 判断。

### 4.3 块级应用的数学

新增：

```dart
static String applyRightToLeft({
  required DiffResult result,
  required DiffBlock block,
  required String leftFileText,
});
```

语义：

- 从 `leftFileText`（index 全文）中，用 `block` 内左侧行的 `leftLineNo` 定位 `[startIdx, endIdx)`，替换为块内右侧行。
- 纯插入块（没有左侧行）：插入位置由块起始位置之前最近的左侧行号决定。
- 纯删除块（没有右侧行）：删除左侧行区间。
- 与 `applyLeftToRight` 一样做 CRLF 归一化，并保留原文件是否有末尾换行。

用途：

| 操作 | 输入全文 | 计算 |
|---|---|---|
| 暂存块（unstaged diff） | index 全文 | `applyRightToLeft(result, block, indexText)` |
| 取消暂存块（staged diff） | index 全文 | `applyLeftToRight(result, block, indexText)` |
| 还原块（unstaged diff） | 工作区全文 | 现有 `EditorCubit.applyDiffHunk` / `applyLeftToRight` |

diff 的默认上下文是有限的，但块内行号始终是源文件行号，因此可以安全地应用到全文。块操作不做行级部分暂存。

### 4.4 Diff 身份与模式

`ScmDiffIdentity` 增加可选字段：

```dart
const ScmDiffIdentity(
  this.absolutePath,
  this.mode, {
  this.repoRoot,
  this.targetId,
});
```

- `repoRoot`：该文件所属仓库根（含子模块根），用于定位 `GitCubit` 与计算相对路径。
- `targetId`：混合工作区里区分同名路径的机器/目标。
- 两个字段只存在于内存中的 identity，**不写进 storage key**：绝对路径本身已唯一标识 tab，避免为路径编码引入兼容问题。工作区快照恢复后 identity 从旧 key 解析，上下文由 `resolveScmDiffContext` 通过工作区 roots 与 active target 回退；无法解析出仓库时 diff 仍可查看，只是 git 动作不可用。
- `props` 包含新字段，确保不同 target 的同路径 tab 不会错误复用实例。

模式语义：

| 来源 | ScmDiffMode | 左侧 | 右侧 | 可编辑 | 块操作 |
|---|---|---|---|---|---|
| Staged 分区 | `staged` | HEAD | index | 否 | 取消暂存块 |
| Changes 分区 | `unstaged` | index | 工作区 | 是 | 暂存块、还原块 |
| Unversioned 分区 | `unstaged` | 空（无 index） | 工作区 | 是 | 暂存块、还原块 |
| File\|Diff 切换 | `changes` | HEAD | 工作区 | 否 | 无 |

未跟踪文件通过当前 `GitRepoStatus.unstaged` 中 `kind == untracked` 判断；不新增 identity 字段。

## 5. GitCubit 与状态

### 5.1 删除选择模型

删除：

- `GitState.selectedPaths`
- `selectPath` / `deselectPath` / `selectFolder` / `deselectFolder` / `selectAll` / `selectNone`
- `_reconcileSelectedPaths`
- `commitSelected` 与带 paths 的 `commitAmend` 调用路径

保留 `expandedFolderPaths`、`changesTreeView`、`unversionedTreeView` 等纯展示状态，但重命名为与新三段一致。

### 5.2 新增操作

```dart
Future<String?> indexTextFor(String relativePath);
Future<bool> stageFile(String relativePath);
Future<bool> unstageFile(String relativePath);
Future<bool> stageFolder(String folderPath);
Future<bool> unstageFolder(String folderPath);
Future<bool> stageSection(GitChangesSection section);
Future<bool> unstageSection(GitChangesSection section);
Future<bool> stageAll();
Future<bool> unstageAll();

Future<bool> stageHunk({
  required String relativePath,
  required DiffResult result,
  required DiffBlock block,
  required bool fileMissing,
});

Future<bool> unstageHunk({
  required String relativePath,
  required DiffResult result,
  required DiffBlock block,
});

Future<bool> discardPath(
  String relativePath, {
  required bool untracked,
});
```

所有写操作通过 `_mutate` 执行，添加 `GitOperation.stage` / `GitOperation.unstage`，沿用现有 busy spinner、错误状态与成功后 `refresh()`。

`stageHunk` 流程：

1. `indexText = await indexTextFor(path) ?? ''`
2. `next = DiffHunkApplier.applyRightToLeft(...)`
3. `stageBlob(dir, path, next, fileMissing: fileMissing)`
4. 刷新状态。

`unstageHunk` 流程：

1. `indexText = await indexTextFor(path) ?? ''`
2. `next = DiffHunkApplier.applyLeftToRight(...)`
3. `stageBlob(dir, path, next, removeIndexEntryWhenEmpty: !await hasHeadEntry(path))`
4. 刷新状态。

`stageSection` 只处理该分区的路径（`changes` 不含未跟踪，`unversioned` 只含未跟踪）；`stageAll` 覆盖全部未暂存项，供工具栏使用。分区头点击优先调用 `stageSection` / `unstageSection`。

`fileMissing` 由调用方（diff 页）通过当前目标的 `Filesystem.stat(absolutePath).exists` 判断并传入。

### 5.3 提交与生成消息

- `commit()`：
  - message 为空 → `false`。
  - amend：要求 `status.hasCommits`，调用 `commitAmend(dir, message)`；允许 index 为空（只改消息）。
  - 普通提交：要求 `status.staged.isNotEmpty`，调用 `commit(dir, message)`。
  - 成功后清空 `commitMessage`。
- `generateCommitMessage(setting)`：
  - 要求 `status.staged.isNotEmpty`。
  - 使用 `status.staged` 的路径调用 `diffStagedPaths`。
  - 未跟踪但未暂存的内容不再参与生成。

## 6. 源代码管理面板

### 6.1 三段数据

`GitChangesSection` 改为：

```dart
enum GitChangesSection { staged, changes, unversioned }

class GitChangesSections {
  const GitChangesSections({
    required this.staged,
    required this.changes,
    required this.unversioned,
  });

  final GitChangesTreeViewData staged;
  final GitChangesTreeViewData changes;
  final GitChangesTreeViewData unversioned;
}
```

`GitState` 对应保留 `stagedTreeView`、`changesTreeView`、`unversionedTreeView` 三个投影。

`visibleGitChangesSections` 不再调用 `mergeGitChangesByPath`：

- `staged`：来自 `status.staged`。
- `changes`：来自 `status.unstaged` 中 `kind != untracked` 的项。
- `unversioned`：来自 `status.unstaged` 中 `kind == untracked` 的项。

同一路径可以同时出现在 `staged` 与 `changes`，分别表示 index 与工作区状态。`visibleGitChangesTreeView` 不再接收 `selectedPaths`，复选框状态直接使用 `GitFileChange.staged`。

### 6.2 交互

- 行复选框：`true → unstageFile`，`false → stageFile`。
- 文件夹复选框：`stageFolder` / `unstageFolder`，作用于该分区内该目录下的路径。
- 分区头：
  - Staged：全选态，点击执行 `unstageSection(staged)`（只取消暂存，不改工作区）。
  - Changes：未选态，点击执行 `stageSection(changes)`（只暂存已跟踪未暂存项）。
  - Unversioned：未选态，点击执行 `stageSection(unversioned)`（只暂存未跟踪项）。
- 行点击：选中并打开该分区对应模式的 diff。
- 工具栏“丢弃选中”只在选中项属于 `changes` / `unversioned` 时可用；staged 行不直接丢弃。
- “丢弃全部未暂存”保持现有语义：`git restore .`，不影响 index，也不删除未跟踪文件。
- 右键菜单按分区增加 Stage / Unstage；原有 Open File、Show Diff、Copy Path 保留。

### 6.3 徽标与状态

staged 分区用 index 状态（porcelain 的 X），changes / unversioned 用工作区状态（porcelain 的 Y 或 `?`）。`GitFileChange.kind` 已按侧解析，无需额外映射。

## 7. Diff 预览页

### 7.1 工具栏

`DiffToolbar` 增加可选动作：

- `onStageFile`：unstaged 模式显示“暂存文件”。
- `onUnstageFile`：staged 模式显示“取消暂存文件”。
- `onDiscardFile`：unstaged 模式显示“丢弃更改”，需要确认。
- `busy`：操作进行中禁用并显示紧凑 spinner。
- 二进制、子模块、冲突文件只显示适用的文件级动作；块级动作隐藏。

File|Diff pill、保存、打开源文件、忽略空白、全量上下文、折叠、上下导航、布局切换保持不变。

### 7.2 块级动作

**并排模式**

扩展现有 `DiffHunkApplyGutter` 为动作组：

- unstaged：`+`（暂存块）、`>>`（还原块）。
- staged：`−`（取消暂存块）。
- 按钮 key：`diff-stage-hunk-<startRow>`、`diff-unstage-hunk-<startRow>`、`diff-revert-hunk-<startRow>`。
- ribbon 宽度按动作数量调整，保持两栏文本对齐。

**统一模式**

新增 `DiffHunkActionRail`，放在编辑器与 `DiffOverviewRuler` 之间：

- 使用 `pane.blocks`（已是统一行坐标）、`CodeScrollController` 偏移、行高与顶部 padding 定位。
- 只渲染视口内块；垂直居中；宽度固定约 32–40px，不遮挡文本。
- 与前一个/下一个变更导航共用块列表。

**执行与刷新**

- 任何块操作前若 writable diff 有未保存修改，先弹现有“放弃未保存修改并继续”确认；取消则中止。
- 成功后依次：`GitCubit` 内部 `refresh()` → diff 页调用 `EditorCubit.retryDiffReload(workspaceId, diffKey)` 重载 diff。
- 用本地 busy 标记串行化，避免连续点击导致 index 写竞争。
- 失败保留现有 cubit 错误提示，并在 diff 页用 `AppToast` 提示。

### 7.3 右键菜单

`DiffViewer` 增加可选 `onSecondaryTapDown`；`DiffEditorSurface` 仅在 `ScmDiffIdentity` 能解析出 git 上下文时绑定。菜单项：

1. 打开文件
2. 复制路径
3. 复制相对路径
4. 在文件管理器中打开
5. 在终端中打开
6. 重命名…
7. 删除（危险，需确认）
8. 分隔线
9. 暂存文件 / 取消暂存文件
10. 丢弃更改（危险，需确认）

实现细节：

- 从 `file_tree_context_menu.dart` 提取可复用帮助函数到 `client/lib/widgets/file_tree/file_path_operations.dart`：重命名输入框、删除确认、错误提示。文件树菜单与 diff 菜单共用。
- 重命名/删除通过 `WorkspaceFileTreeStore.cubitFor(workspaceId, targetId, fs)` 取得 `FileTreeCubit`。
- 操作成功后：关闭该路径的所有 diff 标签（新增 `EditorCubit.closeDiffsForPath`），刷新 `GitCubit`。文件树 cubit 自己会刷新。
- 重命名后不自动打开新路径，避免预览槽位被替换；用户可从文件树打开。
- 在可编辑的并排右栏内，re_editor 自带的文本右键菜单优先；文件菜单在只读区域与统一视图生效。

### 7.4 目标与仓库解析

新增帮助函数（放在 `services/workbench` 或 `widgets/workbench` 的现有解析文件旁）：

```dart
({GitCubit git, RuntimeContext workContext, String relativePath})?
resolveScmDiffContext(BuildContext context, ScmDiffIdentity identity);
```

解析顺序：

1. `identity.targetId` 在 `WorkspaceToolsScope.targetSlices` 中查找对应 `RuntimeContext`；找不到时回退当前 active `tools.context`。
2. `GitRepoStore.cubitFor(identity.repoRoot, workContext: ctx)`。
3. `relativePath = p.relative(identity.absolutePath, from: identity.repoRoot)`；为空或以 `..` 开头时返回 null。

`repoRoot`/`targetId` 缺失（旧 storage key）时，用 `WorkspaceToolsScope.roots` 中最长包含路径的 root 与 active context 回退，与现有 `gitCubitForAbsolutePath` 行为一致。

## 8. l10n

新增通用 git 文案（`client/lib/i18n/git_en.i18n.json` / `git_zh.i18n.json`）：

- `stage` / `unstage`
- `stageFile` / `unstageFile`
- `stageHunk` / `unstageHunk` / `revertHunk`
- `stageFolder` / `unstageFolder`
- `stageAll` / `unstageAll`
- `stageFailed` / `unstageFailed` / `discardFailed`
- `confirmDiscardFileTitle` / `confirmDiscardFileBody`
- `stagedChanges`、`changes`、`unversionedFiles` 复用现有键

要求 en/zh key 与占位符完全一致；生成命令：

```bash
cd client && dart run tool/generate_l10n.dart
```

不使用 `templates.json`，不新增 agent 专属文案。

## 9. 测试计划

### 9.1 服务层

`client/test/services/git/git_service_test.dart`：

- `diffStaged` / `diffUnstaged` 的参数（含 `-w`、`-U1000000`、未跟踪 `--no-index`）。
- `readIndexText` 成功与失败。
- `stagePaths` / `unstagePaths` 参数与 unborn 回退。
- `stageBlob`：hash-object stdin、update-index mode/hash/path、删除文件 `--force-remove`、mode 回退链。
- `commit` / `commitAmend` 不再带 paths。
- `diffStagedPaths` 只生成 `--cached` diff。

### 9.2 Diff 纯逻辑

`client/test/services/diff/diff_hunk_applier_test.dart`：

- `applyRightToLeft` 的插入、删除、修改、纯插入、纯删除。
- CRLF 输入、无末尾换行、空文件。
- 与 `applyLeftToRight` 的往返一致性。

### 9.3 Cubit

`git_cubit_test.dart` / `git_cubit_operation_test.dart`：

- stage/unstage 文件、目录、全部。
- `stageHunk` / `unstageHunk` 生成正确 index 内容并调用服务。
- 普通提交要求 index 非空；amend 允许空 index。
- 生成提交信息使用 staged 路径。
- 删除 `selectedPaths` 相关断言。

### 9.4 数据投影

`git_changes_visible_rows_test.dart`：

- 三段划分正确。
- 同一路径同时出现在 staged 与 changes。
- 复选框/计数来自 `GitFileChange.staged`。
- 文件夹折叠与计数。

### 9.5 Widget

- `git_source_control_panel_*_test.dart`：三段渲染、分区头勾选、按分区打开正确 mode、右键 Stage/Unstage、丢弃禁用规则。
- `git_changes_tree_list_test.dart`：复选框调用真实 stage/unstage 回调。
- diff 相关测试（新建或扩展）：
  - 工具栏文件级动作与 busy 态。
  - 并排 ribbon 与统一 rail 的块动作 key 与回调。
  - 右键菜单项及重命名/删除确认。
  - 脏 writable diff 操作前的确认。
  - staged diff 无还原块、unstaged diff 有暂存与还原块。

命令遵循仓库规则：

```bash
cd client && flutter analyze
cd client && dart run tool/run_tests.dart test/services/git/git_service_test.dart ...
```

交付前跑全量：`cd client && dart run tool/run_tests.dart`。

## 10. 边界与风险

- **CRLF / autocrlf**：index 内容通过 `git show` 读取为仓库归一化文本；`DiffHunkApplier` 统一归一化并保留末尾换行。需要 CRLF 用例覆盖。
- **二进制文件**：diff 无行级块，隐藏块动作；文件级 stage/discard 仍可用。
- **子模块**：`GitFileChange.isSubmodule` 为 true 时隐藏块动作；文件级 stage/unstage 走 gitlink。
- **冲突文件**：只提供文件级 stage（标记解决）/unstage；不做块级。
- **未跟踪文件块级暂存**：首次写入 index 时 mode 通过 `git add -N` 探测；失败兜底 `100644`。symlink/可执行位的极端情况建议使用文件级暂存。
- **旧 git**：`restore --staged` 需要 git ≥ 2.23。仓库现有丢弃逻辑已依赖 `restore`，不额外提高门槛；unborn 分支有 `git rm --cached` 回退。
- **未保存编辑**：writable diff 有未保存修改时，任何写 index 或写工作区的动作都先确认；取消则不做。
- **持久化标签恢复**：storage key 不含 `repoRoot`/`targetId`；恢复后由 `resolveScmDiffContext` 从工作区 roots 与 active target 回退解析，解析失败时 diff 只读展示、git 动作不可用。
- **混合工作区**：同名绝对路径可能存在于多个 target，运行期靠 identity 的 `targetId` 区分；缺失时回退 active target。

## 11. 实施顺序

1. **Git 原语与纯逻辑**：`GitService` 新方法、`DiffHunkApplier.applyRightToLeft`、`ScmDiffIdentity` 上下文；补服务与纯逻辑测试。
2. **状态迁移**：`GitCubit` 删除选择模型，新增 stage/unstage/hunk/commit；三段数据投影；更新 cubit 与投影测试。
3. **面板 UI**：三段渲染、复选框、右键、生成消息按钮状态；更新 widget 测试。
4. **Diff 页**：工具栏、ribbon、统一 rail、右键菜单、目标解析、l10n；更新/新增 widget 测试。
5. **验证**：`flutter analyze`、相关测试、手动跑 app 验证 staged/unstaged/untracked、部分暂存、丢弃、标签恢复，最后全量测试。

## 12. 备选方案与取舍

- **只加 diff 页动作，保留选择模型**：实现小，但复选框仍不代表 index，部分暂存后提交语义会互相打架；否决。
- **保留合并列表，再额外显示 staged 段**：合并列表无法表达同一路径两侧同时变化；否决。
- **完整 index 模型（本设计）**：改动面最大，但行为与 VS Code/Orca 一致，提交、丢弃、生成消息都能有唯一正确来源；采用。
