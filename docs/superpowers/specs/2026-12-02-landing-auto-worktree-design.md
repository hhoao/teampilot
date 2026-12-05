# 新建对话：发送时自动创建 worktree

- 日期：2026-12-02
- 状态：设计待审
- 目标：新建对话页的 worktree 下拉可以确认「这次对话自动创建工作树」。一点发送就进入聊天；聊天里先看到创建过程，创建成功后才启动任务。

## 背景

新建对话页顶部有两个选择器（`WorkspaceLandingHeaderRow`）：左边是项目文件夹，右边是 git worktree。右边每一项来自 `git worktree list`，标签是 `GitWorktree.shortBranch`（分支名；游离 HEAD 显示提交号前 7 位）。选中值是 worktree 的绝对路径，提交时作为新会话的工作目录。

侧栏已经有「新建 worktree」对话框（`showWorktreeCreateDialog`）：选基准分支、改分支名，确认后立刻 `git worktree add`。这次不做那条路径。

现有发送顺序（`WorkspaceChatPane._submit` → `submitWorkspaceLandingMessage`）：

1. 落地页上的启动门禁（本地 CLI、团队配置、远端 CLI）不过则留在落地页。
2. 创建会话并 `WorkbenchCubit.openSession`，落地页卸下，聊天界面出现。
3. `ChatCubit.beginPendingLandingPrompt` 立刻画出用户气泡。
4. 随后连接运行时并投递这条消息。连接期间会话处于 launching。

自动创建要插在第 3 步和第 4 步之间：气泡已经在，运行时还没启动。

## 目标与非目标

### 目标

1. git 仓库的 worktree 下拉第一项是「自动创建工作树」。点它只确认这次对话会自动建，不执行 git。
2. 再点一个已有 worktree，取消确认，恢复使用那个目录。
3. 确认后，现有启动门禁仍在落地页上执行。门禁通过后立刻进入聊天，用户消息在右侧。
4. 用户消息下方先出现「正在创建 worktree」。创建成功后这一行变成「已创建 worktree」，日志留在可展开区域。然后才出现「正在启动任务」，并沿用今天的连接与投递。
5. 创建失败时停在第一行并写出错误，不出现「正在启动任务」，不连接、不投递。
6. 新 worktree 从该项目主工作树的当前 HEAD 拉一个新分支，名字 `wt-` 加 6 位小写十六进制，目录用现有的 `WorkspaceLayout.worktreePathFor`。

### 非目标

- 不改侧栏「新建 worktree」对话框。
- 不在点下拉项时创建，也不在每次新建对话时无条件创建。
- 不用游离 HEAD，不从当前选中的链接 worktree 分叉。
- Ask AI（`showLocationHeader: false`）不出现这项，也不走自动创建。
- 不新增「已工作 N 秒」行。启动完成后，第二行消失，后面是现有的会话转录。
- 不把创建日志写入可回放的历史消息。离开应用再打开这条会话时，不重建这两行。
- 创建失败不自动重试，不自动 `git worktree remove`。
- 不要求 git 输出逐行流式刷新。进程结束前展开区域可以为空；转圈的那一行就是进行中的提示。进程结束后日志一次性写入。

## 设计

### A. 落地页：确认，不创建

`LandingLaunchContext` 与 `LandingPrefs` 增加 `autoCreateWorktree`，默认 `false`。为 `false` 时持久化省略该键，旧草稿照常加载。`resolveLandingDraft` / `persistLandingDraft` 带上它。

Worktree 菜单在现有路径项之前插入一项。该项的值是常量 `kLandingAutoCreateWorktree`，不是路径。`_selectWorktree` 见到这个值时：

- `autoCreateWorktree = true`
- 不调用 `WorktreeCubit.setCurrentWorktree`
- 芯片文案用「自动创建工作树」，不用分支名

点任何一个真实 worktree 路径时：`autoCreateWorktree = false`，选中路径与今天相同。切换项目（`_selectProject`）时清掉这个标志，并按今天的规则重新选中该项目的 worktree。

非 git 项目今天不显示 worktree 选择器（`showsWorktreeSelector == false`）。这种项目没有这一项，标志保持 `false`。

### B. 发送：先进入聊天，再创建，再启动

落地页现有门禁保持原位，在 `widget.onSubmit` 之前。门禁失败时不进入聊天，也不创建 worktree。

门禁通过且 `autoCreateWorktree` 为真时，`WorkspaceChatPane._submit` 忽略草稿里旧的 `workingDirectoryPath`。个人模式与团队模式都走这条路径；团队生成（`generateLaunch`）也走，生成流程同样要等创建成功才启动。

顺序：

1. 解析目标，此时还不执行 `git worktree add`。
   - 仓库：落地页当前选中的项目目录。
   - 主工作树：对该目录 `git worktree list` 的第一项（`GitWorktree.isMainWorktree`）。命令在主工作树路径上执行。
   - 基准提交：该项的 `head`。`head` 为空则视为创建失败，不启动。
   - 分支名：调用一次 `randomWorktreeBranchName`（函数内部避开已有 worktree 目录基名）。`git worktree add` 只执行一次，失败不换名重试。
   - 目录：`WorkspaceLayout.worktreePathFor(repoName: 项目目录基名, branch: 分支名)`，与侧栏创建使用同一布局：`<teampilotRoot>/worktrees/<repo>/<branch>`。
2. 用这个计划路径创建并打开会话，调用 `beginPendingLandingPrompt`。聊天界面此时已经显示用户气泡。运行时还没有 `connect`，也没有投递。
3. 同一会话上显示创建行，然后执行：

   ```text
   git worktree add --no-track -b <branch> <path> <baseOid>
   ```

   通过 `GitWorktreeService.forContext` 跑在该工作区的运行时上（本地、WSL、SSH 与侧栏一致）。收集 stdout 和 stderr；git 的进度在 stderr。
4. 成功：创建行进入完成态；`WorktreeCubit.load(repo, force: true)` 后 `setCurrentWorktree(新路径)`；落地草稿写回 `autoCreateWorktree: false` 且 `workingDirectoryPath` 为新路径。然后进入今天的连接与投递，界面出现启动行。
5. 失败：创建行进入失败态，函数返回。不连接、不投递。草稿的 `autoCreateWorktree` 置回 `false`，`workingDirectoryPath` 保持发送前那个真实 worktree，避免下次落地页指向一个不存在的目录。

会话记录从打开起就使用计划路径，这样创建完成后文件树和分组不用再改一次目录。打开 API 若拒绝尚不存在的目录，则先用项目主工作树路径打开会话，在 `connect` 之前把会话工作目录改成新路径。无论哪一种，CLI 都不得在主检出里启动。

操作者在创建行期间按停止：与今天的启动期停止相同，消息不得到达 CLI。不要求杀掉正在跑的 `git worktree add`。若停止发生在 add 成功之前，即使 add 随后成功，也不连接、不投递。

`submitWorkspaceLandingMessage` 与 `submitWorkspaceLandingGeneration` 共用上述「打开会话 → 创建 → 再启动」的插入点，避免两条发送路径各写一套 git 调用。

### C. 聊天里的两行

两行都在该会话用户气泡的下方、左侧，带尾部 chevron。默认收起。展开只影响日志区域，不改变阶段。

创建行，一个会话至多一行，阶段依次为：

| 阶段 | 标题 | 行首 | 展开内容 |
| --- | --- | --- | --- |
| 进行中 | 正在创建 worktree | 转圈 | 进程尚未结束时为空；结束后写入本次 stdout + stderr |
| 成功 | 已创建 worktree | 无转圈 | 同一次 git 输出 |
| 失败 | 正在创建 worktree | 无转圈 | git 错误文本 |

失败时标题保持「正在创建 worktree」，不改成「已创建 worktree」。错误写在展开区域。

启动行只在创建成功且该会话 pod 的 phase 仍是 launching 时出现：转圈加「正在启动任务 ›」。phase 离开 launching 后这一行去掉。其后是现有转录，不另加计时行。

这两行放在 `ChatState` 的会话级内存状态里（与 `pendingLandingPrompts` 同类），按 `sessionId` 索引。`clearPendingLandingPrompt` 不得清掉已完成的创建行。创建行保留到本次应用进程内再次查看该会话；启动行不单独存储，由「创建已成功且 pod 仍在 launching」推导。

### D. 文案

`workspace` 文案键：

| 键 | 中文 | English |
| --- | --- | --- |
| `chatLandingAutoCreateWorktree` | 自动创建工作树 | Auto-create worktree |
| `chatLandingCreatingWorktree` | 正在创建 worktree | Creating worktree |
| `chatLandingWorktreeCreated` | 已创建 worktree | Worktree created |
| `chatLandingStartingTask` | 正在启动任务 | Starting task |

菜单项、确认后的芯片，都用 `chatLandingAutoCreateWorktree`。

## 数据流

```text
下拉点「自动创建工作树」
  → draft.autoCreateWorktree = true（不调用 git）

发送
  → 落地页门禁
  → 门禁失败：留在落地页
  → 门禁通过：打开会话，画出用户气泡和「正在创建 worktree」
  → git worktree add
       → 失败：展开区写错误，停止
       → 成功：标题改为「已创建 worktree」，刷新 worktree 列表
            → 「正在启动任务」
            → 现有 connect + deliver
            → 去掉启动行，进入普通转录
```

## 错误处理

- git 不在 PATH、非零退出、主工作树没有 HEAD：创建行失败态，错误文本来自 git 的 stderr/stdout；没有输出时用现有的 `worktree.createFailed`。
- 会话在进入聊天前就打开失败：留在落地页，沿用今天的打开失败提示，不执行 add。
- add 成功但随后的 connect 失败：创建行保持成功态，启动失败沿用今天的投递失败路径（pending 可重试）。不回滚 worktree。
- 停止：见 B。不删除已经创建出来的目录。

## 测试

- 菜单第一项是自动创建；选中后芯片为「自动创建工作树」，且不调用 `setCurrentWorktree`。
- 再选一个真实路径会清掉 `autoCreateWorktree`。
- 非 git（worktree 列表为空且不在加载）不渲染该项。
- 草稿往返：`autoCreateWorktree: true` 能存能读；缺键时为 `false`。
- 发送且标志为真：`beginPendingLandingPrompt` 发生在 `git worktree add` 之前；add 的参数是 `--no-track -b wt-… <layout path> <主工作树 head>`。
- add 成功后才调用 connect；`WorktreeCubit` 选中新路径。
- add 失败：不调用 connect，失败文本可见，草稿不再指向计划路径。
- 创建完成前收到停止：不调用 connect。
- 团队生成提交使用同一等待点：add 失败时不启动生成流程。
