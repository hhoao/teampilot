# 合并计划：chunked rendering 分支并入 main

**Goal:** 把 `worktree-session-open-chunked-rendering`（13 个功能提交：turn 内部 chunk 渲染）落到最新 `main`（`f60f15151`），保留 main 的 entries 模型与 main 自己的 ACP 指纹方案，最后把 `main` 快进到合并结果。

**当前状态:** 合并已在进行中（`git merge --no-commit --no-ff main`，`MERGE_HEAD=f60f15151`）。5 个冲突文件已在工作区解完，全树已无冲突标记，但**尚未 `git add`、尚未提交**，编译与测试都还没验证。

## 已定决策（不再回退）

| 文件 | 取舍 |
|---|---|
| `client/lib/services/chat/conversation/history/acp_seat_transcript_reader.dart` | 整体取 main（`AcpTranscriptFingerprint` + `AcpSeatTranscriptSnapshot` + stat-before-read）。我们旧的 `sameAcpSnapshotStamp` / `stat()` 删除 |
| `client/lib/pages/chat/session_chat_view.dart` | 整体取 main（指纹轮询 + in-flight 合并 + `_refineAcpHistorySnapshot`） |
| `client/packages/ai_message_ui/lib/src/ai_message_view.dart` | 并集：main 的 `liveTurn` / 用户图片解析（`images` / `allParts`）+ 我们的 `partRange` 切片（对 `allParts` 做 `_sliceParts`），`showActionBar` 用切片感知的 `showActions` |
| `client/packages/ai_message_ui/lib/src/thread_turns.dart` | chunk API 改成 entries 语义：`ThreadChunk.entryIds`、`buildEntryChunks(entries)`（`MessageEntry` 按节点切片，`BlockEntry` 自成一个 chunk）、`MessageChunkCache.retainOnly(entryIds)` |
| `client/packages/ai_message_ui/lib/src/virtual_thread_viewport.dart` | entries + chunks 共存：`_rebuildChunks` 走 `buildEntryChunks(widget.entries)`；`_turnBody` 对切片消息走 `chunkMessageBuilder`，其余走 `entryBuilder`；reveal / highlight / `_rememberTurnIdentity` 全部改用 `entryIds` 与 `widget.entries` |
| `client/lib/pages/chat/session_history_thread.dart` | 取 main 的 entries 子树，再补回 `allowFill: _fillArmed && _foreground` 与 chunk builder |

## 剩余步骤

### 1. 收尾 host（`session_history_thread.dart`）

- 在 `build` 里把 main 内联的 `entryBuilder` 抽成局部闭包 `buildEntry(context, entry, {AiPartRange? range})`（保留它闭包里的 `displayEntries` / `lastId` / `liveStatusBlockLast` / `realTipId` / `mobile` / labels）。
- 传参：`entryBuilder: (c, e) => buildEntry(c, e)`，`chunkMessageBuilder: (c, message, range) => buildEntry(c, MessageEntry(message), range: range)`。
- `AiMessageView` 加 `partRange: range`（整条消息时传 `null`），`ValueKey` 加切片后缀（`'${ai.id}@${range.start}+${range.startOffset}'`，编辑态同理）。
- `allowFill` 改回 `_fillArmed && _foreground`。
- 删除已无引用的 `bool get _mobile`（main 已把 running placeholder 换成 `BlockEntry`）。
- 删除已删掉的 `_buildAiMessage`（已完成；它引用的 `pendingDeliveryStatuses` / `onRetryFailedMessage` / `kSessionHistoryRunningPlaceholder` 在 main 上已不存在）。

### 2. 让包与 host 通过分析

先解析依赖——合并带来了 main 的 `client/pubspec.yaml` / `pubspec.lock` 改动，而 `client/.dart_tool/package_config.json` 还是合并前的（15:50），所以 `flutter analyze --no-pub` 现在报 70879 个错，全是 `Target of URI doesn't exist: 'package:teampilot_agent_api/…'` 这类假错，不是真实代码问题。

```
cd client && flutter pub get
flutter analyze --no-pub
```

必须 0 error。预期要处理的已知点：`acp_seat_transcript_reader.dart` 可能残留未使用的 `filesystem.dart` import；我们另外几个非冲突 lib 改动（`ai_history_seat.dart`、`acp_chat_transcript.dart`、`acp_chat_transcript_replay.dart`、`part_grouping.dart`、`turn_height_cache.dart`）可能有 API 漂移，按分析器输出修。

`flutter pub get` 若改动 `client/pubspec.lock`（SDK 已是 3.50.1）：要么 `git restore client/pubspec.lock`，要么单独提交，不要夹带进合并提交。

### 3. 测试移植

- 删除 `client/test/services/chat/session/acp_snapshot_stamp_test.dart`（引用已删除的 `sameAcpSnapshotStamp`）。可选：补一个等价的 `AcpTranscriptFingerprint` 相等性测试，保住这块覆盖。
- 移植到 entries：`client/packages/ai_message_ui/test/thread_chunks_test.dart`、`history_chunked_open_perf_test.dart`、`virtual_thread_viewport_chunks_test.dart`、`client/test/pages/chat/session_history_chunked_render_test.dart`。
- 复核：`turn_height_cache_test.dart`、`session_history_thread_test.dart`、`ai_message_view_part_range_test.dart`、`part_range_test.dart`、`ai_history_seat_acp_adopt_test.dart`、`acp_chat_transcript_replay_test.dart`。

### 4. 验证门

```
cd client && dart run tool/run_tests.dart <上面这些测试文件>
```

全绿后，再后台跑一次全量 `dart run tool/run_tests.dart`（跨切面改动 + 交付前一次）。**不要**直接 `flutter test`。字符串没改，不需要 `tool/generate_l10n.dart`。

### 5. 提交合并

```
git add <5 个已解冲突文件 + 移植后的测试>
git commit   # 不用 --no-verify
```

### 6. 并入 main（当前被阻塞）

主检出 `/home/hhoa/git/hhoa/teampilot` 有约 59 个未提交改动，其中 `client/lib/pages/chat/session_chat_view.dart` 会被覆盖，`git merge --ff-only` 无法执行。三选一：

1. 你先提交或 stash 自己的 WIP，我再 `git merge --ff-only worktree-session-open-chunked-rendering`。
2. 授权我用**唯一命名**的 stash（`git stash push -u -m ...` → ff-merge → `git stash apply`），我保证不动你的改动内容。
3. 不动 `main`，直接从分支开 PR。

推荐 1 或 3。

### 7. 合并后复测（可选）

重新 `flutter build linux --profile` 并启动，让你在合并后的代码上再测一次大 session 打开。**不 kill 你正在运行的 teampilot 进程。**

## 风险与回滚

- 合并未提交：任何时候 `git merge --abort` 都能回到 `1a0a515ba`（但会丢掉已做的冲突解法）。
- chunk 语义变化点：`BlockEntry` 现在各自成 chunk；`_fillAllowed` / 冷挂载上限 / 测量纠正协议保持不变。
- `client/pubspec.lock`：SDK 已是 3.50.1，`flutter pub get` 可能改动 lockfile——要么 `git restore`，要么明确提交，不要夹带进合并提交。
- 全量测试尚未在合并树上绿过（之前一次后台运行异常退出），交付前必须补上。
