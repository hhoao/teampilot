# 用户发送事务（SendTransaction）设计

- 日期：2026-12-02
- 状态：设计待审
- 目标：点击发送的同一刻会话进入「启动中」，聊天界面无论何时挂载都从同一份事务状态渲染用户气泡与状态；创建、连接、投递、重试、重启恢复只有一份真相。

## 背景

### 现象

工作区首页的新对话输入框（landing）发送后会自动打开该会话的 Chat 页。进入时会先看到「该成员暂无历史消息」，随后才出现用户气泡和「启动中…」——即空态闪一下。期望的是第一帧就是「用户气泡 + 启动中」，与参考产品一致。

### 根因

1. **发送意图不是域状态。** `requestCreateAndOpenSession` 的语义是「先挂载会话 tab，再异步持久化 + 连接」（`client/lib/services/chat/launch/session_launch_service.dart:267`）。Chat 页在 `submitWorkspaceLandingMessage` 返回之前就已 mount；而 `beginPendingLandingPrompt` 排在创建会话、读会话文档、写标题、解析 member 之后（`client/lib/pages/home_workspace/workspace/workspace_session_actions.dart:637`）。在这段时间里：
   - `ChatState.pendingLandingPrompts` 为空 → 没有气泡；
   - `SessionPod.phase` 仍是 `idle`（`SessionPhase.connecting` 直到连接阶段才设置，`client/lib/cubits/chat_connect_state_mixin.dart:39`）→ `suppressEmptyPane` 为 false；
   - `sessionActivities` 没有 `delivering`（投递标志在更晚的 `withCancellableOperatorDelivery` 里才置位）。
   于是 Chat 页只能落到空态。

2. **完成条件错了。** 投递 future 一返回就 `clearPendingLandingPrompt`（`workspace_session_actions.dart:919`），但「投递被接受」不等于「持久 transcript 已有这一回合」。两者之间仍可能空窗。

3. **同一件事有六个平行真相源。** `pendingLandingPrompts`、`sessionActivities`、`SessionPod.phase`、seat 的 `awaitingAssistant` / `pendingDeliveryStatuses`、widget 内的 `_submitBusy` / `_mailboxQueuedSeats`、`worktreeLaunches`。每个入口各写一部分，Chat 页再拼起来，时序漏洞不可枚举。

4. **`SessionPhase.provisioning` 从未被使用。** 枚举里已有这个阶段，但没有任何代码设置它；「发送即启动」缺的正是一个在点击同步栈里就能进入的启动阶段。

## 目标与非目标

### 目标

1. 点击发送的同步栈内创建事务并把会话置为「启动中」，早于建会话、落盘、worktree、连接、投递。
2. 事务是用户气泡、发送侧状态、失败重试、重启恢复的唯一真相；UI 只做投影。
3. 完成条件是「持久 transcript 出现同一回合」，不是「投递调用返回」。用户消息带稳定 `clientTurnId`，ACP 全链路透传，PTY 按角色 + 文本 + 时间窗兜底。
4. 事务写前持久化：开始投递前必须落盘；应用重启后按阶段恢复或转为可重试失败。
5. 新建对话的 worktree 创建步骤、mailbox 投递结果、启动错误并入同一事务投影，删除对应平行状态。
6. 所有发送入口（landing、历史输入框、Selection Ask AI、自动化、编辑重发）走同一个 `beginSend` API；入口只负责构造 `SendIntent`。
7. 冷打开会话时「尚未加载」不再画成「没有历史」；首次加载未完成前显示加载态。

### 非目标

- 不改 follow-up 队列本身的交互（编辑、重排、删除）。队列仍是用户可管理的列表；drain 时创建 `SendTransaction`。
- 不改团队生成（`team_generation`）的生成流程本身。生成器会话的首次投递在 `beforeRuntime` 处接入事务。
- 不改 TeamBus 协议、CLI 自己写出的 transcript 格式、连接层实现。ACP 应用侧 transcript 是应用自己的 JSON，允许把 `clientTurnId` 写进用户消息 id。
- 不为旧状态或旧磁盘格式保留兼容。`FailedMessageStore` 的旧文件不迁移。
- 不做跨设备事务同步。

## 核心模型

### SendIntent

一次发送的不可变输入，由入口构造：

```dart
final class SendIntent {
  final String workspaceId;
  final String sessionId;        // 客户端预生成的 plannedSessionId
  final String memberId;
  final String text;
  final List<SendAttachment> attachments;
  final SendOrigin origin;       // landing | history | selection | automation | edit
  final SendChannelKind? channelHint; // acp | pty | mailbox | auto
  final String workingDirectory;
  final AutoWorktreePlan? autoWorktree;
  final SessionPurpose purpose;  // 会话用途，建会话用
  final String workflowId;
  final String? replacesMessageId; // 编辑重发时指向被编辑的用户消息
}
```

`SendIntent` 只描述「用户要发什么、发到哪」，不描述怎么建会话、怎么连、怎么投。

### SendTransaction

```dart
final class SendTransaction {
  final String id;               // == clientTurnId，乐观消息 id 与去重键
  final SendIntent intent;
  final SendOrigin origin;
  final SendChannelKind channel;
  final SendPhase phase;
  final SendWorktreeStep worktree;   // 无自动 worktree 时为 none；阶段 none | creating | created | failed
  final DateTime createdAt;
  final DateTime updatedAt;
  final SendFailure? failure;    // code + 用户可读文案 key + 原始错误
  final String? mailId;          // mailbox 通道才有
}
```

### 事务阶段

| 阶段 | 含义 | 是否显示气泡 | 是否算「进行中」 |
| --- | --- | --- | --- |
| `submitted` | 点击已记录；会话可能尚未创建 | 是 | 是 |
| `launching` | 建会话 / worktree / 连接 / 远程 provisioning | 是 | 是 |
| `delivering` | 已交给通道，等待接受 | 是 | 是 |
| `accepted` | 通道已接受（PTY ack / ACP sendPrompt / mailbox 入队） | 是 | 是 |
| `landed` | 持久 transcript 已出现同一回合 | 否（真实消息接管） | 否 |
| `failed` | 可重试失败 | 是（失败气泡） | 否 |
| `cancelled` | 操作者 Stop，消息未到达 CLI | 否 | 否 |

`landed` 是终态，事务从内存与 journal 删除。`failed` 保留到用户重试或删除。`cancelled` 删除事务并把文本还给输入框草稿。

### 状态机

| 当前 | 事件 | 下一 | 副作用 |
| --- | --- | --- | --- |
| — | `beginSend(intent)` | `submitted` | 同步创建事务；`pod.setPhase(provisioning)`；插入乐观气泡 |
| `submitted` | 会话创建成功 | `submitted`（等待落盘） | 会话目录已存在，可写 journal |
| `submitted` | 会话创建失败 | `failed` | 气泡转失败；无 journal 可写 |
| `submitted` | journal 写入成功 | `launching` | 开始 worktree/连接 |
| `submitted` | journal 写入失败 | `failed(journalWrite)` | 气泡转失败，不连接 |
| `launching` | worktree 步骤推进 | `launching`（步骤更新） | worktree 行更新 |
| `launching` | 通道可投递 | `delivering` | 调用通道 |
| `launching` | worktree/连接失败 | `failed` | `pod.setLaunchError`；气泡转失败 |
| `delivering` | 通道接受 | `accepted` | 记录 `mailId` 等通道回执 |
| `delivering` | 通道拒绝/超时 | `failed` | 气泡转失败 |
| `delivering` | transcript 先出现同一回合（PTY 可能早于 ack） | `landed` | 删除 journal，移除气泡 |
| `accepted` | transcript 出现同一 id/文本 | `landed` | 删除 journal，移除气泡 |
| `accepted` | mailbox 被成员消费且时间线出现 | `landed` | 同上 |
| `submitted`/`launching`/`delivering` | Stop | `cancelled` | 取消连接/投递；删除 journal；文本回填草稿 |
| `failed` | 重试 | `submitted` | 复用同一 `id`；重新跑 ensureSession + journal，保留气泡位置 |
| `failed` | 用户删除 | —（删除） | 删除 journal 与气泡 |

非法迁移（例如 `landed → delivered`）是编程错误，直接 `assert`/日志拒绝，不静默改写。

### 两条正交轴

- **会话阶段**（`SessionPhase`）：传输生命周期。`beginSend` 同步置 `provisioning`，连接阶段置 `connecting`，成功置 `running`，失败置 `error`。
- **事务阶段**（`SendPhase`）：这条消息的投递生命周期。

两者不互相复制：会话阶段回答「这个会话的进程到了哪一步」，事务阶段回答「这条消息到了哪一步」。UI 状态由两者加 provisioning 进度合成。

## 归属与模块

### 归属

事务存储归 `SessionPod`，与 history / view / phase 同级：

- `SessionPodState` 增加 `SendState sends`；任何事务变更 bump `revision`。
- `SessionPod` 持有 `SendTransactionStore`（变更 + journal + 迁移）。
- `ChatCubit` 只暴露意图 API：`beginSend`、`retrySend`、`cancelSend`、`dismissSend`，不持有发送状态本身。
- `ensurePodRuntime(sessionId, {workspaceId})` 增加可选 workspaceId：发送早于会话文档时，用已知 workspace 建立临时 pod；会话创建成功后复用同一 pod。
- 建会话失败且没有 tab 引用该 pod 时，`discardPodRuntime` 清理临时 pod。

Chat 页通过既有的 pod 绑定读取（`wrapPodDependentBody` → `podFor`），不新增 `context.select<ChatCubit, String>` 之类的旁路。

### 目录

`client/lib/services/chat/send/` 是命名特性（与 `team_bus` 同级），因为它跨 launch 与 conversation 两个阶段：

| 文件 | 职责 |
| --- | --- |
| `send_intent.dart` | `SendIntent`、`SendOrigin`、`SendAttachment`、`SendChannelKind` |
| `send_transaction.dart` | `SendTransaction`、`SendPhase`、`SendWorktreeStep`、`SendFailure`，纯不可变模型 |
| `send_state.dart` | `SendState`：事务列表与查询（`active`、`byId`、`head`） |
| `send_transaction_store.dart` | 迁移、校验、内存列表；每个迁移一个方法 |
| `send_journal.dart` | 写前持久化、恢复、清理；原子写 + 会话级锁 |
| `send_pipeline.dart` | 建会话 → worktree → 连接 → 投递 → 等待 landed；只依赖端口 |
| `send_ports.dart` | `SendSessionPort`、`SendChannel`、`SendTranscriptPort`、`SendClock` |
| `send_channels.dart` | ACP / PTY / mailbox 三个通道实现，只上报阶段 |
| `send_status_resolver.dart` | 事务 + 会话阶段 + provisioning + lease → 唯一 UI 状态 |

规则遵守 `docs/ARCHITECTURE.md`：端口放拥有它的特性；`send/` 不 import `pages/`；不在 `services/chat/` 放气泡组件。

## 发送管线

`beginSend` 的同步段（无 await）：

1. 校验 intent；生成 `id`（UUID，同时是 `clientTurnId`）。
2. `ensurePodRuntime(sessionId, workspaceId)`；`pod.update` 里插入 `submitted` 事务并 `setPhase(provisioning)`。
3. 返回事务句柄，入口立即可以导航。

异步段（`SendPipeline.run`）：

1. `SendSessionPort.ensureSession` —— 建会话/持久化/打开 tab。会话目录存在后才能写 journal，所以这一步在落盘之前；失败转 `failed`。
2. `journal.save` —— 写前持久化，失败转 `failed(journalWrite)`。
3. 自动 worktree（若有）—— 推进 `worktree` 步骤；成功更新工作目录，失败停在 `failed`。
4. `SendSessionPort.ensureConnected` —— 等待 member 输入就绪；期间会话阶段 `connecting`。
5. `SendChannel.deliver` —— ACP `sendPrompt(clientTurnId: id)` / PTY 注入 / mailbox 投递；转 `delivering`，接受后 `accepted`。
6. `SendTranscriptPort.awaitLanded(id, text, createdAt)` —— 观察 seat/runtime 消息；命中转 `landed`。
7. 任一步失败：`failed`，保留 journal 与气泡，写 `failure`。

`submitted` 覆盖第 1–2 步：在 journal 落盘之前，事务只存在于内存；`ensureSession` 失败时没有可恢复的磁盘状态。

`accepted` 之后不设自动失败看门狗：消息可能已被 CLI 处理、只是 transcript 尚未写出，自动判失败会诱导重复发送。超过 `sendLandedDiagnosticAfter`（默认 90 秒）仍未 landed 时只记诊断日志并保留气泡，状态继续显示「启动中…」。

`SendPipeline` 由 host（`ChatCubit` 初始化）构造并注入端口；入口只调 `beginSend`，不构造管线。

管线不做 UI 决策；所有「显示什么」由投影决定。

### 通道契约

```dart
abstract interface class SendChannel {
  SendChannelKind get kind;
  Future<SendChannelResult> deliver(SendTransaction tx);
}
```

- **ACP**：`sendPrompt(text, clientTurnId: id)`；接受即 `accepted`。`clientTurnId` 写入用户消息 id 并持久化到 transcript，重放时精确去重。
- **PTY**：注入 + submit ack；接受即 `accepted`。没有 id 可用，靠文本去重。
- **Mailbox**：`TeamBus` 投递返回 `mailId`；接受即 `accepted`，消费并出现在时间线后 `landed`。

通道不修改 `phase`；只返回结果，由 store 迁移。

## 持久化与恢复

### 文件

`<sessionDir>/send_journal.json`（`WorkspaceLayout.sendJournalFile`），每个会话一个，原子写、会话级锁：

```json
{
  "version": 1,
  "transactions": [
    {
      "id": "…",
      "text": "hello",
      "attachments": [{"path": "...", "name": "...", "mime": "image/png"}],
      "origin": "landing",
      "channel": "acp",
      "phase": "accepted",
      "memberId": "team-lead",
      "createdAt": "2026-12-02T08:00:00.000Z",
      "updatedAt": "2026-12-02T08:00:03.000Z",
      "worktree": {"phase": "none"},
      "mailId": null,
      "failure": null
    }
  ]
}
```

### 重启恢复

会话打开时 `SendJournal.load`，在该 seat 首次历史加载完成后按阶段决定：

| 落盘阶段 | 恢复动作 |
| --- | --- |
| `submitted` / `launching` / `delivering` | 不自动重发；转 `failed(interrupted)`，显示可重试气泡 |
| `accepted` | 先查 transcript：有同一回合 → `landed` 并删；没有 → `failed(interrupted)` |
| `cancelled` | 删除条目（Stop 已生效） |
| `failed` | 保留 |
| `landed` | 不应落盘；发现即删 |

不自动重发是为了避免「其实已经到达 CLI，重启后又发一次」。用户看到失败气泡可手动重试。

### 写前约束

建会话先于 journal（需要会话目录），但 journal 写成功之前不 worktree、不连接、不投递。点击与 journal 落盘之间应用被杀会丢失这次发送：此时会话可能已创建但没有事务记录，用户重开会话看不到气泡。这需要同步磁盘写才能完全消除，接受该限制并在实现中用 `AppLogger` 记录。

## 去重与 landed 判定

1. **ACP**：`SendTranscriptPort` 比对 runtime/seat 消息的 id 与 `transaction.id`。`AcpChatRuntimeCubit.sendPrompt` 增加 `{String? clientTurnId}`，`_showUserMessage` 与 transcript 写入沿用该 id。
2. **PTY**：CLI transcript 没有 id。比对最后 N 个用户回合中「角色 = user、规范化文本相等、时间 >= `createdAt - 2s`」的消息。命中即 `landed`。文本相同但时间早于事务创建的不算。
3. **Mailbox**：mail 被消费并进入时间线后 `landed`。
4. 本地乐观气泡在 `landed` 前一直由事务渲染；`landed` 后同一帧换成真实消息，UI 不感知。

## UI 投影

### 唯一状态解析

`send_status_resolver.dart` 输入：`SendState`、`SessionPhase`、provisioning label、lease/background label、seat 的 `awaitingAssistant`。输出一个 `SessionLiveStatus`：

| 优先级 | 条件 | 输出 |
| --- | --- | --- |
| 1 | head（最新）事务 `failed` | 失败气泡（不显示 footer） |
| 2 | 远程 provisioning 进行中 | 「正在准备远程环境…」 |
| 3 | worktree `creating` / `failed` | worktree 行 |
| 4 | 会话 `running` 且 turn 正在进行（`awaitingAssistant` / `activity.inTurn`） | 「运行中…」 |
| 5 | head 事务未 `landed`（`submitted` / `launching` / `delivering` / `accepted`） | 「启动中…」 |
| 6 | 无事务，但 seat 持有 lease / 后台任务 | 后台任务行 |
| 7 | 会话 `launching` 且无事务（冷打开） | 「启动中…」 |
| 8 | 首次历史加载未完成 | 「正在加载历史…」 |
| 9 | 其余 | 无 footer |

### 气泡

`SessionHistoryThread` 的事务叠加层按创建顺序渲染未 `landed` / 未 `cancelled` 的事务：

- 正常阶段：普通用户气泡。
- `failed`：失败气泡 + 重试；错误码映射到 l10n，原始错误只进日志。
- mailbox `accepted`：气泡保留在尾部，同时 compose 上方显示「已排队」条（由同一事务驱动，不再有 widget 内列表）。
- `submitted` 且 Chat 页已挂载（tab 先于 journal 落盘）：显示普通气泡；landing 侧由按钮进度负责，不重复画。

`pendingUserText`、`suppressEmptyPane` 参数删除；`SessionHistoryReviewMessages._showThread` 改为「有事务 / 有 runtime 消息 / 有 worktree 步骤 / 有 pending edit」之一即走 thread。

### 首次加载未知态

`AiHistorySeat` 增加 `hasLoadedOnce`（session + member 维度）。hot 但尚未完成首次加载时，状态面板显示「正在加载历史…」，不显示空态；冷（offstage）不加载也不画空态。这是独立于事务的通用修正。

## 入口统一

| 入口 | 构造的 intent | 备注 |
| --- | --- | --- |
| landing 输入框 | `origin: landing` | 事务在建会话之前创建；`ensureSession` 用预生成 id |
| 顶部生成（team generate） | `origin: landing` + 生成器会话 | 生成流程在 `beforeRuntime` 调 `beginSend`；生成器会话的启动以该回调为界，不要求点击同步创建 |
| Selection Ask AI | `origin: selection` | 复用 landing intent，带预填文本 |
| 历史输入框 | `origin: history` | 会话已存在，直接 `launching → delivering` |
| 编辑重发 | `origin: edit` | 新建事务，`replacesMessageId` 指向被编辑的用户消息；原事务不复活 |
| 自动化 | `origin: automation` | headless；不要求 Chat 页打开 |
| follow-up drain | `origin: history` | 队列项出队时创建事务 |
| mailbox 重试 | `origin: history` | 通道为 mailbox |

`submitWorkspaceLandingMessage` 收缩为：门禁 → 构造 intent → `beginSend` → 导航。建会话/连接/投递的 await 链全部移入 `SendPipeline`。

## 竞态与边界

- **Stop**：`cancelSend` 同步转 `cancelled`，取消 pipeline 的取消令牌（沿用 `withCancellableOperatorDelivery` 的 generation 语义）；文本回填 compose 草稿；删除 journal。
- **重复点击**：同一入口的 `_submitInFlight` 仍保留为防抖，但不参与状态推导。
- **会话切换**：事务属于 pod，不随 tab 切换丢失；重进会话从 pod/journal 恢复。
- **先 landed 后 accepted**：PTY 可能在 ack 前就写出 transcript。`landed` 可从 `delivering` 直接到达；状态机允许 `delivering → landed`。
- **投递被拒**：`failed`，气泡可重试；若会话本身连接失败，同时设置 `pod.launchError`，由现有错误卡展示。
- **多 tab / 多会话并发**：每个 pod 独立，互不影响。
- **worktree 停止**：Stop 在 add 成功前到达则即使 add 成功也不连接、不投递；事务直接 `cancelled`，worktree 步骤保留日志到删除为止。

## 删除清单（不兼容）

- `ChatState.pendingLandingPrompts`、`ChatCubit.beginPendingLandingPrompt` / `clearPendingLandingPrompt`。
- `FailedMessageStore`、`FailedMessageRecord`、`FailedMessageStatus` 及其 29 个文件中的引用。
- `ChatState.worktreeLaunches`、`beginWorktreeLaunch` / `completeWorktreeLaunch` / `failWorktreeLaunch`；`SessionHistoryThread.worktreeLaunch` / `worktreeTaskLaunching` 参数改为读事务。
- `SessionChatView._mailboxQueuedSeats` / `_mailboxQueued` / `_mailboxQueuedClearToken`；`HistoryMailboxQueuedStrip` 的 `submissions` 流改为事务投影。
- `SessionHistoryReviewMessages.pendingUserText` / `suppressEmptyPane`。
- `SessionChatView._historyContinueInFlight` 作为 UI 状态源（保留为并发锁）；`_composeTurnStarting` 改为读 head 事务。
- 相关测试：`chat_cubit_pending_landing_prompt_test.dart`、`operator_history_send_test.dart` 中按旧模型断言的用例，改写为新事务用例。

## 测试矩阵

| 层 | 用例 |
| --- | --- |
| 模型 | 合法/非法迁移；重试复用 id；删除；序列化 round-trip |
| Journal | 原子写；锁；损坏文件按空处理；恢复矩阵五种阶段 |
| Pipeline（fake 端口） | 连接挂起；连接失败；投递拒绝；ack 前 landed；Stop 在每一步；journal 写失败 |
| 状态解析 | 九条优先级逐条；并发事务取 head；`failed` 不显示 footer |
| 去重 | ACP id 命中；PTY 同文本不同时间不误判；mailbox 消费 |
| Widget（回归） | landing 发送 → Chat 页在创建那一帧 mount → 首帧有气泡 + 「启动中」，**找不到** `historyEmpty` |
| Widget | 失败气泡重试；Stop 回填草稿；mailbox 已排队条；worktree 行；重启恢复 |
| 集成 | 新会话 ACP 全链路；新会话 PTY 全链路；历史继续；自动化 headless |

回归用例必须断言「首帧」，用 `pump()` 而非 `pumpAndSettle()`，否则会掩盖空态闪烁。

## 实施顺序

1. 模型 + `SendJournal` + `SendState`（纯单元测试，不接 UI）。
2. `SendPipeline` + 端口 + ACP/PTY 通道；landing 接入；删除 `pendingLandingPrompts`；投影与回归用例。
3. 历史输入框、失败重试、Stop、重启恢复接入；删除 `FailedMessageStore`。
4. worktree 步骤、mailbox 通道并入投影；删除 `worktreeLaunches` 与 widget 内队列。
5. Selection / 自动化 / 编辑重发接入；删除剩余旁路。
6. 首次加载未知态（`hasLoadedOnce`）与冷打开空态修正。

每一步独立可发布，但最终以第 6 步为完成定义。

## 风险

- **临时 pod 的 workspaceId**：发送早于会话文档时 pod 的 workspace 需要显式传入；漏传会让日志与文件路径落错。计划在 `ensurePodRuntime` 加断言与测试。
- **PTY 文本去重**：用户连续发相同文本时会误判 landed。用 `createdAt` 时间窗 + 只匹配「事务创建之后」的回合控制。
- **写前落盘延迟**：SSH 会话的 journal 写可能慢，会推迟连接开始。接受；状态已经是「启动中」，用户有反馈。
- **accepted 无 landed**：CLI 可能不写 transcript（崩溃、协议差异）。不做自动重发；诊断日志 + 保持气泡，用户可 Stop 后重发。
- **大规模删除**：`FailedMessageStore` 与 `pendingLandingPrompts` 被多处引用，需按实施顺序逐段替换，避免中间态双写。
- **l10n**：新增「排队中」「已取消」「发送未完成」等文案，放入 `client/lib/i18n/session_*.i18n.json`，跑 `dart run tool/generate_l10n.dart`。
