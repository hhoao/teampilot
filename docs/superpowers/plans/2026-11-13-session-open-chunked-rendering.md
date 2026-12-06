# Session 打开分段渲染 Implementation Plan

> **⚠️ 本文档已被实际实现取代,仅作历史记录。** 实现已交付并合入
> `worktree-session-open-chunked-rendering`,与下文描述有实质偏离。**不要按本文档
> 的接口/常量/验收表来 review 或修改代码** —— 以 `thread_turns.dart` /
> `virtual_thread_viewport.dart` / `ai_message_view.dart` 的现状为准。
>
> 主要偏离(截至 2026-12-06):
>
> | 本文档 | 实际实现 |
> |---|---|
> | `kChunkTargetNodes = 24` | `12`,另有 `kChunkTargetHeight = 800` 与 `kChunkTextFragmentHeight = 500` |
> | `buildMessageChunks(messages)` | `buildEntryChunks(entries)` + `MessageChunkCache`(按 message 实例复用) |
> | `ThreadChunk.messageIds` | `entryIds`(entries 模型,含 `BlockEntry`) |
> | `AiPartRange({start, end})` | 另有 `startOffset` / `endOffset`(切进超大 text part 内部) |
> | 无文本碎片化 | 完整 markdown 块级碎片器(`_computeTextFragments`) |
> | 无保留上限 | `kRetainJumpGap = 6`(远跳丢弃保留窗口) |
> | 补齐 = 500 ms 空闲**或**首次滚动 | 另需 `_scrollActive && !_pinnedAtEnd`;500 ms 武装后仍要真实滚动才推进 |
> | 切点用 `shouldFold: null` | 透传宿主的 `AiToolCallFoldScope` 谓词(与渲染器一致) |
> | 「视觉逐像素一致」 | 引用块 / setext 下划线 / 引用式定义已避开;表格与围栏代码块原已避开 |
>
> 后续 review 发现并已修复:切分器与渲染器折叠策略不一致(展开类目的 chain
> 估算固定 34px 且不可切)、引用块与引用式定义的切分、memo 的
> `length:hashCode` 摘要碰撞导致切点落在行中间。
>
> 历史合并过程见
> [2026-12-05-merge-chunked-rendering-into-main.md](2026-12-05-merge-chunked-rendering-into-main.md)。

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 让点击 session 打开时，首帧只构建视口附近的少量消息分段（chunk），把一条 1229-part 的超大 assistant 消息按渲染节点边界切成不可见的多段，消除 1–2 秒的整段 UI 阻塞。

**Architecture:** 在 `VirtualThreadViewport` 的虚拟项粒度上把「turn」升级为「turn 内按节点对齐的 chunk」：chunk 是 `ThreadTurn` 的子类，因此沿用现有 `TurnHeightCache` / keep-alive / offstage 全部机制。未提供 `chunkMessageBuilder` 时退化为「一 turn 一 chunk」，行为与今天逐字节一致（现有测试不改）。宿主 `SessionHistoryThread` 提供 chunk builder，把 `AiPartRange` 传给 `AiMessageView`，后者只渲染该段并抑制中间段的头像/时间/操作栏/段间距。

**Tech Stack:** Flutter 3.47 / Dart, vendored packages `client/packages/ai_message_ui` + `ai_message_core`, widget tests (`flutter_test`), 仓库测试入口 `client/tool/run_tests.dart`。

## Global Constraints

- 绝不直接 `flutter test`。统一：`cd /home/hhoa/git/hhoa/teampilot/client && dart run tool/run_tests.dart <path> [--plain-name "..."]`。
- 分段只发生在 **assistant 消息内部**；user/system 消息整条成段。
- 切点只落在 `groupMessageParts(parts, shouldFold: 宿主谓词)` 的节点边界上——必须与渲染器 `AiMessageParts` 用同一个折叠策略,否则展开类目(subagent/askUser/plan/task)会被当成一个不可切的 chain 且估算成 34px;chain-of-thought 永不切开。
- 不做折叠、不隐藏内容：分段是渲染粒度，视觉与今天逐像素一致（段间距、底部 messageSpacing 由首/末段承担）。
- 未提供 `chunkMessageBuilder` 时保持现有行为（legacy 路径），现有 viewport/host 测试不得修改断言。
- 首帧只挂载「视口 + 1 chunk」预算；后续补齐每帧 1 个 chunk；补齐只在窗口前台且 `allowFill` 开启后（首次用户滚动或打开约 500 ms 空闲）进行。
- `onVisibleRange` 必须继续上报 **逻辑 turn 索引**（宿主 `owningUserTurnId` 依赖它）。
- 不新增用户可见文案，无 l10n 改动；不 `print`（包内调试统计沿用 `debugPrint`）。
- 提交只 stage 本任务文件；仓库有其他未提交改动，禁止 `git add -A`。
- 单文件保持职责单一；新增纯逻辑放 `thread_turns.dart` / `part_range.dart` / `frame_budget.dart`，viewport 只做接线。

---

## File Structure

| 文件 | 动作 | 职责 |
|------|------|------|
| `client/packages/ai_message_ui/lib/src/part_range.dart` | 新建 | `AiPartRange`（半开区间值类型） |
| `client/packages/ai_message_ui/lib/src/part_grouping.dart` | 修改 | `AiRenderNode.partCount`（切段计算节点跨度） |
| `client/packages/ai_message_ui/lib/src/thread_turns.dart` | 修改 | `ThreadChunk`、`buildTurnChunks`、`buildMessageChunks`、`estimateNodeHeight` |
| `client/packages/ai_message_ui/lib/src/frame_budget.dart` | 新建 | `FrameBudget`（近 N 帧 p90 判定）+ `FrameTimingSampler` |
| `client/packages/ai_message_ui/lib/src/turn_height_cache.dart` | 修改 | 支持按 id 的估算高度回调 |
| `client/packages/ai_message_ui/lib/src/ai_message_view.dart` | 修改 | `partRange`：只渲染一段 + chrome 抑制 |
| `client/packages/ai_message_ui/lib/src/virtual_thread_viewport.dart` | 修改 | `_turns` → `_chunks`、`chunkMessageBuilder`、`allowFill`、帧预算退避 |
| `client/packages/ai_message_ui/lib/ai_message_ui.dart` | 修改 | 导出 `part_range.dart` |
| `client/lib/pages/chat/session_history_thread.dart` | 修改 | `_buildAiMessage(context, ai, range)`、chunk 接线、`_fillArmed` |
| `client/packages/ai_message_ui/test/part_range_test.dart` | 新建 | Task 1 测试 |
| `client/packages/ai_message_ui/test/thread_chunks_test.dart` | 新建 | Task 2 测试 |
| `client/packages/ai_message_ui/test/frame_budget_test.dart` | 新建 | Task 3 测试 |
| `client/packages/ai_message_ui/test/turn_height_cache_test.dart` | 修改 | Task 4 增加 `estimateFor` 测试 |
| `client/packages/ai_message_ui/test/ai_message_view_part_range_test.dart` | 新建 | Task 5 测试 |
| `client/packages/ai_message_ui/test/virtual_thread_viewport_chunks_test.dart` | 新建 | Task 6 测试 |
| `client/test/pages/chat/session_history_chunked_render_test.dart` | 新建 | Task 7 测试 |
| `client/packages/ai_message_ui/test/history_chunked_open_perf_test.dart` | 新建 | Task 8 验收测试（`@Tags(['performance'])`） |

---

### Task 1: `AiPartRange` + 节点跨度

**Files:**
- Create: `client/packages/ai_message_ui/lib/src/part_range.dart`
- Modify: `client/packages/ai_message_ui/lib/src/part_grouping.dart:6-32`
- Modify: `client/packages/ai_message_ui/lib/ai_message_ui.dart`
- Test: `client/packages/ai_message_ui/test/part_range_test.dart`

**Interfaces:**
- Produces: `AiPartRange({required int start, required int end})`，`length`/`isEmpty`/`==`/`hashCode`；`AiRenderNode.partCount`（`AiRenderPart` = 1，其余 = 列表长度）。

- [ ] **Step 1: 写失败测试**

```dart
// client/packages/ai_message_ui/test/part_range_test.dart
import 'package:ai_message_core/ai_message_core.dart';
import 'package:ai_message_ui/ai_message_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('AiPartRange is a value type with a half-open length', () {
    const a = AiPartRange(start: 2, end: 5);
    expect(a.length, 3);
    expect(a.isEmpty, isFalse);
    expect(a, const AiPartRange(start: 2, end: 5));
    expect(a.hashCode, const AiPartRange(start: 2, end: 5).hashCode);
    expect(a, isNot(const AiPartRange(start: 2, end: 6)));
  });

  test('grouped node part counts cover every part exactly once', () {
    final parts = <AiMessagePart>[
      const AiReasoningPart(text: 'r1'),
      const AiReasoningPart(text: 'r2'),
      const AiToolCallPart(toolCallId: 't1', toolName: 'Read'),
      const AiTextPart(text: 'answer'),
      const AiToolCallPart(toolCallId: 't2', toolName: 'Bash'),
    ];
    final nodes = groupMessageParts(parts);
    expect(nodes.fold<int>(0, (sum, n) => sum + n.partCount), parts.length);
    expect(nodes.first.partCount, 3); // reasoning + tool fold into one chain
    expect(nodes[1].partCount, 1); // text
    expect(nodes.last.partCount, 1); // single tool after text
  });
}
```

- [ ] **Step 2: 运行确认失败**

```bash
cd /home/hhoa/git/hhoa/teampilot/client && dart run tool/run_tests.dart packages/ai_message_ui/test/part_range_test.dart
```

Expected: 编译失败 `AiPartRange`/`partCount` 未定义。

- [ ] **Step 3: 最小实现**

```dart
// client/packages/ai_message_ui/lib/src/part_range.dart
import 'package:flutter/foundation.dart';

/// Half-open part range `[start, end)` inside a single [AiMessage.parts].
@immutable
class AiPartRange {
  const AiPartRange({required this.start, required this.end})
      : assert(start >= 0),
        assert(end >= start);

  final int start;
  final int end;

  int get length => end - start;
  bool get isEmpty => end <= start;

  @override
  bool operator ==(Object other) =>
      other is AiPartRange && other.start == start && other.end == end;

  @override
  int get hashCode => Object.hash(start, end);

  @override
  String toString() => 'AiPartRange($start, $end)';
}
```

`part_grouping.dart` 中给 sealed 基类与子类加跨度：

```dart
sealed class AiRenderNode {
  const AiRenderNode();
  int get partCount;
}

final class AiRenderPart extends AiRenderNode {
  const AiRenderPart(this.part);
  final AiMessagePart part;
  @override
  int get partCount => 1;
}

final class AiRenderToolGroup extends AiRenderNode {
  const AiRenderToolGroup(this.tools);
  final List<AiToolCallPart> tools;
  @override
  int get partCount => tools.length;
}

final class AiRenderReasoningGroup extends AiRenderNode {
  const AiRenderReasoningGroup(this.parts);
  final List<AiReasoningPart> parts;
  @override
  int get partCount => parts.length;
}

final class AiRenderChainOfThought extends AiRenderNode {
  const AiRenderChainOfThought(this.parts);
  final List<AiMessagePart> parts;
  @override
  int get partCount => parts.length;
}
```

`ai_message_ui.dart` 增加 `export 'src/part_range.dart';`（放在 `src/part_grouping.dart` 附近）。

- [ ] **Step 4: 运行确认通过**

```bash
cd /home/hhoa/git/hhoa/teampilot/client && dart run tool/run_tests.dart packages/ai_message_ui/test/part_range_test.dart packages/ai_message_ui/test/part_grouping_test.dart
```

Expected: PASS。

- [ ] **Step 5: Commit**

```bash
cd /home/hhoa/git/hhoa/teampilot && git add client/packages/ai_message_ui/lib/src/part_range.dart client/packages/ai_message_ui/lib/src/part_grouping.dart client/packages/ai_message_ui/lib/ai_message_ui.dart client/packages/ai_message_ui/test/part_range_test.dart && git commit -m "feat(ai_message_ui): add AiPartRange and node part spans"
```

---

### Task 2: `ThreadChunk` 与分段构建

**Files:**
- Modify: `client/packages/ai_message_ui/lib/src/thread_turns.dart`
- Test: `client/packages/ai_message_ui/test/thread_chunks_test.dart`

**Interfaces:**
- Consumes: `AiPartRange`、`groupMessageParts`、`AiRenderNode.partCount`、`buildTurns`。
- Produces:
  - `ThreadChunk extends ThreadTurn`，字段 `turnId`, `turnIndex`, `String? messageId`, `partStart`, `partEnd`, `estimate`，getter `partRange`.
  - `List<ThreadChunk> buildTurnChunks(List<ThreadTurn> turns)` — legacy：一 turn 一 chunk，`messageId == null`。
  - `List<ThreadChunk> buildMessageChunks(List<AiMessage> messages, {int targetNodes = kChunkTargetNodes})`。
  - `double estimateNodeHeight(AiRenderNode node)`；常量 `kChunkTargetNodes = 24`。

- [ ] **Step 1: 写失败测试**

```dart
// client/packages/ai_message_ui/test/thread_chunks_test.dart
import 'package:ai_message_core/ai_message_core.dart';
import 'package:ai_message_ui/ai_message_ui.dart';
import 'package:flutter_test/flutter_test.dart';

AiMessage _assistant(String id, List<AiMessagePart> parts) =>
    AiMessage(id: id, role: AiRole.assistant, parts: parts);

List<AiMessagePart> _cycleParts(int cycles) => [
      for (var i = 0; i < cycles; i++) ...[
        AiReasoningPart(text: 'r${i}a'),
        AiReasoningPart(text: 'r${i}b'),
        AiReasoningPart(text: 'r${i}c'),
        AiTextPart(text: 't$i'),
      ],
    ];

void main() {
  test('text-only assistant message splits every 24 nodes', () {
    final message = _assistant(
      'a0',
      [for (var i = 0; i < 60; i++) AiTextPart(text: 't$i')],
    );
    final chunks = buildMessageChunks([
      const AiMessage(id: 'u0', role: AiRole.user, parts: [AiTextPart(text: 'hi')]),
      message,
    ]);
    expect(chunks.length, 3);
    expect(
      [for (final c in chunks) (c.partStart, c.partEnd)],
      [(0, 24), (24, 48), (48, 60)],
    );
    expect(chunks.first.id, 'u0/a0');
    expect(chunks[1].id, 'u0/a0#24');
  });

  test('cuts only on grouping node boundaries and never inside a chain', () {
    final parts = _cycleParts(20); // 40 nodes: chain(3 reasoning) + text, ×20
    final chunks = buildMessageChunks([
      const AiMessage(id: 'u0', role: AiRole.user, parts: [AiTextPart(text: 'hi')]),
      _assistant('a0', parts),
    ]);
    expect(chunks.length, 2);
    for (final chunk in chunks) {
      final startsAtBoundary = chunk.partStart == 0 ||
          parts[chunk.partStart] is AiTextPart;
      expect(startsAtBoundary, isTrue, reason: 'chunk ${chunk.id} starts inside a chain');
    }
    var next = 0;
    for (final chunk in chunks) {
      expect(chunk.partStart, next);
      next = chunk.partEnd;
    }
    expect(next, parts.length);
  });

  test('turnIndex follows buildTurns grouping', () {
    final chunks = buildMessageChunks([
      const AiMessage(id: 'u0', role: AiRole.user, parts: [AiTextPart(text: 'a')]),
      _assistant('a0', [for (var i = 0; i < 60; i++) AiTextPart(text: 't$i')]),
      const AiMessage(id: 'u1', role: AiRole.user, parts: [AiTextPart(text: 'b')]),
    ]);
    expect(chunks.where((c) => c.messageId == 'a0').map((c) => c.turnIndex).toSet(), {0});
    expect(chunks.last.messageId, 'u1');
    expect(chunks.last.partStart, 0);
    expect(chunks.last.partEnd, 1);
  });

  test('user and short assistant messages are not sliced', () {
    final chunks = buildMessageChunks([
      const AiMessage(id: 'u0', role: AiRole.user, parts: [AiTextPart(text: 'a')]),
      _assistant('a0', [for (var i = 0; i < 10; i++) AiTextPart(text: 't$i')]),
    ]);
    expect(chunks.where((c) => c.messageId == 'a0').length, 1);
  });

  test('ids stay stable when the tip appends a part', () {
    List<AiMessage> build(int extra) => [
          const AiMessage(id: 'u0', role: AiRole.user, parts: [AiTextPart(text: 'hi')]),
          _assistant('a0', [for (var i = 0; i < 60 + extra; i++) AiTextPart(text: 't$i')]),
        ];
    final before = buildMessageChunks(build(0)).map((c) => c.id).toList();
    final after = buildMessageChunks(build(1)).map((c) => c.id).toList();
    expect(after, before);
  });

  test('legacy turn chunks preserve turn ids and message membership', () {
    final turns = buildTurns([
      const AiMessage(id: 'u0', role: AiRole.user, parts: [AiTextPart(text: 'a')]),
      _assistant('a0', [for (var i = 0; i < 60; i++) AiTextPart(text: 't$i')]),
    ]);
    final chunks = buildTurnChunks(turns);
    expect(chunks.single.id, turns.single.id);
    expect(chunks.single.messageIds, ['u0', 'a0']);
    expect(chunks.single.messageId, isNull);
    expect(chunks.single.turnIndex, 0);
  });

  test('estimateNodeHeight scales text and flattens chains', () {
    expect(estimateNodeHeight(const AiRenderChainOfThought([])), 34);
    expect(estimateNodeHeight(const AiRenderPart(AiTextPart(text: 'x'))), 60);
    final long = estimateNodeHeight(AiRenderPart(AiTextPart(text: 'x' * 2000)));
    expect(long, greaterThan(500));
  });
}
```

- [ ] **Step 2: 运行确认失败**

```bash
cd /home/hhoa/git/hhoa/teampilot/client && dart run tool/run_tests.dart packages/ai_message_ui/test/thread_chunks_test.dart
```

Expected: 编译失败（`ThreadChunk` 等未定义）。

- [ ] **Step 3: 实现**

在 `thread_turns.dart` 追加（`import 'part_grouping.dart'; import 'part_range.dart';`）：

```dart
const int kChunkTargetNodes = 24;

/// Virtual viewport item: a whole turn (legacy) or a node-aligned slice of one
/// assistant message. Extends [ThreadTurn] so height/keep-alive utilities keep
/// working on `List<ThreadChunk>` (Dart generic covariance).
final class ThreadChunk extends ThreadTurn {
  ThreadChunk({
    required String id,
    required List<String> messageIds,
    required this.turnId,
    required this.turnIndex,
    this.messageId,
    this.partStart = 0,
    this.partEnd = 0,
    this.estimate = 0,
  }) : super(id: id, messageIds: messageIds);

  final String turnId;
  final int turnIndex;

  /// Null in legacy mode (the chunk spans [messageIds]); set in chunked mode.
  final String? messageId;
  final int partStart;
  final int partEnd;

  /// Estimated height used until the chunk is measured (0 → host estimate).
  final double estimate;

  AiPartRange get partRange => AiPartRange(start: partStart, end: partEnd);
}

List<ThreadChunk> buildTurnChunks(List<ThreadTurn> turns) => [
      for (var i = 0; i < turns.length; i++)
        ThreadChunk(
          id: turns[i].id,
          messageIds: turns[i].messageIds,
          turnId: turns[i].id,
          turnIndex: i,
        ),
    ];

List<ThreadChunk> buildMessageChunks(
  List<AiMessage> messages, {
  int targetNodes = kChunkTargetNodes,
}) {
  final turns = buildTurns(messages);
  final byId = {for (final m in messages) m.id: m};
  final out = <ThreadChunk>[];
  for (var t = 0; t < turns.length; t++) {
    for (final id in turns[t].messageIds) {
      final message = byId[id];
      if (message == null) continue;
      out.addAll(_chunksForMessage(turns[t], t, message, targetNodes));
    }
  }
  return out;
}

List<ThreadChunk> _chunksForMessage(
  ThreadTurn turn,
  int turnIndex,
  AiMessage message,
  int targetNodes,
) {
  final parts = message.parts;
  ThreadChunk whole(AiPartRange range, double estimate) => ThreadChunk(
        id: range.start == 0 ? '${turn.id}/${message.id}' : '${turn.id}/${message.id}#${range.start}',
        messageIds: [message.id],
        turnId: turn.id,
        turnIndex: turnIndex,
        messageId: message.id,
        partStart: range.start,
        partEnd: range.end,
        estimate: estimate,
      );
  if (message.role != AiRole.assistant || parts.isEmpty) {
    return [whole(AiPartRange(start: 0, end: parts.length), 0)];
  }
  final nodes = groupMessageParts(parts);
  if (nodes.length <= 1) {
    final height = nodes.fold<double>(0, (sum, n) => sum + estimateNodeHeight(n));
    return [whole(AiPartRange(start: 0, end: parts.length), height)];
  }
  final target = targetNodes < 1 ? 1 : targetNodes;
  final chunks = <ThreadChunk>[];
  var start = 0;
  var nodeCount = 0;
  var height = 0.0;
  for (var n = 0; n < nodes.length; n++) {
    final node = nodes[n];
    nodeCount++;
    height += estimateNodeHeight(node);
    final end = start + node.partCount;
    final isLast = n == nodes.length - 1;
    if (!isLast && (nodeCount >= target || height >= 1400)) {
      chunks.add(whole(AiPartRange(start: start, end: end), height));
      start = end;
      nodeCount = 0;
      height = 0;
    }
  }
  if (start < parts.length) {
    chunks.add(whole(AiPartRange(start: start, end: parts.length), height));
  }
  return chunks;
}

double estimateNodeHeight(AiRenderNode node) => switch (node) {
      AiRenderChainOfThought() ||
      AiRenderToolGroup() ||
      AiRenderReasoningGroup() =>
        34,
      AiRenderPart(:final part) => switch (part) {
          AiTextPart(:final text) =>
            (30 + (text.length / 90).ceil() * 24).clamp(60, 900).toDouble(),
          _ => 34,
        },
    };
```

- [ ] **Step 4: 运行确认通过**

```bash
cd /home/hhoa/git/hhoa/teampilot/client && dart run tool/run_tests.dart packages/ai_message_ui/test/thread_chunks_test.dart packages/ai_message_ui/test/thread_turns_test.dart
```

Expected: PASS。

- [ ] **Step 5: Commit**

```bash
cd /home/hhoa/git/hhoa/teampilot && git add client/packages/ai_message_ui/lib/src/thread_turns.dart client/packages/ai_message_ui/test/thread_chunks_test.dart && git commit -m "feat(ai_message_ui): build node-aligned thread chunks"
```

---

### Task 3: `FrameBudget`

**Files:**
- Create: `client/packages/ai_message_ui/lib/src/frame_budget.dart`
- Test: `client/packages/ai_message_ui/test/frame_budget_test.dart`

**Interfaces:**
- Produces: `FrameBudget({Duration softBudget = 12ms, int window = 8})`，`record(Duration)`、`hasHeadroom`、`reset()`；`FrameTimingSampler(FrameBudget)`，`start()`/`dispose()`。

- [ ] **Step 1: 写失败测试**

```dart
// client/packages/ai_message_ui/test/frame_budget_test.dart
import 'package:ai_message_ui/src/frame_budget.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('has headroom until the recent p90 exceeds the soft budget', () {
    final budget = FrameBudget(softBudget: const Duration(milliseconds: 12));
    expect(budget.hasHeadroom, isTrue);
    for (var i = 0; i < 5; i++) {
      budget.record(const Duration(milliseconds: 4));
    }
    expect(budget.hasHeadroom, isTrue);
    for (var i = 0; i < 5; i++) {
      budget.record(const Duration(milliseconds: 40));
    }
    expect(budget.hasHeadroom, isFalse);
  });

  test('only the most recent window counts', () {
    final budget = FrameBudget(
      softBudget: const Duration(milliseconds: 12),
      window: 4,
    );
    for (var i = 0; i < 4; i++) {
      budget.record(const Duration(milliseconds: 40));
    }
    expect(budget.hasHeadroom, isFalse);
    for (var i = 0; i < 8; i++) {
      budget.record(const Duration(milliseconds: 3));
    }
    expect(budget.hasHeadroom, isTrue);
    budget.reset();
    expect(budget.hasHeadroom, isTrue);
  });
}
```

- [ ] **Step 2: 运行确认失败**

```bash
cd /home/hhoa/git/hhoa/teampilot/client && dart run tool/run_tests.dart packages/ai_message_ui/test/frame_budget_test.dart
```

Expected: 文件不存在 / 编译失败。

- [ ] **Step 3: 实现**

```dart
// client/packages/ai_message_ui/lib/src/frame_budget.dart
import 'dart:ui' show FrameTiming;

import 'package:flutter/scheduler.dart';

/// Rolling p90 frame cost used to back off viewport window growth.
class FrameBudget {
  FrameBudget({
    this.softBudget = const Duration(milliseconds: 12),
    this.window = 8,
  });

  final Duration softBudget;
  final int window;
  final List<int> _samplesMicros = [];

  void record(Duration duration) {
    _samplesMicros.add(duration.inMicroseconds);
    if (_samplesMicros.length > window) {
      _samplesMicros.removeRange(0, _samplesMicros.length - window);
    }
  }

  bool get hasHeadroom {
    if (_samplesMicros.length < 3) return true;
    final sorted = [..._samplesMicros]..sort();
    final index = ((sorted.length - 1) * 0.9).round();
    return sorted[index] <= softBudget.inMicroseconds;
  }

  void reset() => _samplesMicros.clear();
}

class FrameTimingSampler {
  FrameTimingSampler(this.budget);

  final FrameBudget budget;

  void _onTimings(List<FrameTiming> timings) {
    for (final timing in timings) {
      budget.record(timing.buildDuration + timing.rasterDuration);
    }
  }

  void start() => SchedulerBinding.instance.addTimingsCallback(_onTimings);

  void dispose() =>
      SchedulerBinding.instance.removeTimingsCallback(_onTimings);
}
```

- [ ] **Step 4: 运行确认通过**

```bash
cd /home/hhoa/git/hhoa/teampilot/client && dart run tool/run_tests.dart packages/ai_message_ui/test/frame_budget_test.dart
```

Expected: PASS。

- [ ] **Step 5: Commit**

```bash
cd /home/hhoa/git/hhoa/teampilot && git add client/packages/ai_message_ui/lib/src/frame_budget.dart client/packages/ai_message_ui/test/frame_budget_test.dart && git commit -m "feat(ai_message_ui): add rolling frame budget for fill backoff"
```

---

### Task 4: 高度缓存支持按 chunk 估算

**Files:**
- Modify: `client/packages/ai_message_ui/lib/src/turn_height_cache.dart:18-28`
- Test: `client/packages/ai_message_ui/test/turn_height_cache_test.dart`

**Interfaces:**
- Produces: `TurnHeightCache({double estimate = 200, double Function(String id)? estimateFor})`；`heightOf` 依次取 measured → `estimateFor(id)` → `estimate`。

- [ ] **Step 1: 写失败测试**（追加到现有 `main()` 内）

```dart
  test('estimateFor overrides the flat estimate until a height is measured', () {
    final cache = TurnHeightCache(
      estimate: 100,
      estimateFor: (id) => id == 'big' ? 640 : null,
    );
    expect(cache.heightOf('big'), 640);
    expect(cache.heightOf('small'), 100);
    cache.setMeasured('big', 500);
    expect(cache.heightOf('big'), 500);
  });
```

Implementer note: `estimateFor` is nullable, so `heightOf` falls back to `estimate` when the callback returns null.

- [ ] **Step 2: 运行确认失败**

```bash
cd /home/hhoa/git/hhoa/teampilot/client && dart run tool/run_tests.dart packages/ai_message_ui/test/turn_height_cache_test.dart
```

Expected: 编译失败（无名参数 `estimateFor`）。

- [ ] **Step 3: 实现**

```dart
class TurnHeightCache {
  TurnHeightCache({this.estimate = 200, this.estimateFor});

  final double estimate;
  final double Function(String turnId)? estimateFor;
  final Map<String, double> _measured = {};

  double heightOf(String turnId) =>
      _measured[turnId] ?? estimateFor?.call(turnId) ?? estimate;
```

- [ ] **Step 4: 运行确认通过**

```bash
cd /home/hhoa/git/hhoa/teampilot/client && dart run tool/run_tests.dart packages/ai_message_ui/test/turn_height_cache_test.dart
```

Expected: PASS。

- [ ] **Step 5: Commit**

```bash
cd /home/hhoa/git/hhoa/teampilot && git add client/packages/ai_message_ui/lib/src/turn_height_cache.dart client/packages/ai_message_ui/test/turn_height_cache_test.dart && git commit -m "feat(ai_message_ui): per-id height estimates in TurnHeightCache"
```

---

### Task 5: `AiMessageView.partRange`

**Files:**
- Modify: `client/packages/ai_message_ui/lib/src/ai_message_view.dart`（新增字段约在 `chainOfThoughtAutoExpand` 之后；build 在 `:136-175`；`_AssistantBlock` 构造在 `:528-620`）
- Test: `client/packages/ai_message_ui/test/ai_message_view_part_range_test.dart`

**Interfaces:**
- Consumes: `AiPartRange`。
- Produces: `AiMessageView({..., AiPartRange? partRange})`。语义：
  - 只渲染 `message.parts[start..end)`；
  - `start == 0` 才显示状态横幅、顶部 inset；
  - `end == parts.length` 才显示操作栏与底部 `messageSpacing`；
  - `start > 0` 时顶部补一个 `aiTheme.partSpacing`（等价于 `AiMessageParts` 的节点间距），保证视觉连续。

- [ ] **Step 1: 写失败测试**

```dart
// client/packages/ai_message_ui/test/ai_message_view_part_range_test.dart
import 'package:ai_message_core/ai_message_core.dart';
import 'package:ai_message_ui/ai_message_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _harness(AiMessage message, AiPartRange? range) {
  return MaterialApp(
    theme: ThemeData(extensions: [AiMessageTheme.test()]),
    home: Scaffold(
      body: SingleChildScrollView(
        child: AiMessageView(
          message: message,
          showActionBar: true,
          actionBarReveal: AiActionBarReveal.always,
          timestampText: '10:00',
          partRange: range,
        ),
      ),
    ),
  );
}

void main() {
  const message = AiMessage(
    id: 'a0',
    role: AiRole.assistant,
    parts: [AiTextPart(text: 'one'), AiTextPart(text: 'two'), AiTextPart(text: 'three')],
  );

  testWidgets('renders only the requested parts', (tester) async {
    await tester.pumpWidget(_harness(message, const AiPartRange(start: 1, end: 3)));
    await tester.pump();
    final parts = tester.widget<AiMessageParts>(find.byType(AiMessageParts));
    expect((parts.parts.first as AiTextPart).text, 'two');
    expect((parts.parts.last as AiTextPart).text, 'three');
    expect(find.text('one'), findsNothing);
  });

  testWidgets('action bar and bottom gap only on the last slice', (tester) async {
    await tester.pumpWidget(_harness(message, const AiPartRange(start: 0, end: 1)));
    await tester.pump();
    expect(find.text('10:00'), findsNothing);

    await tester.pumpWidget(_harness(message, const AiPartRange(start: 2, end: 3)));
    await tester.pump();
    expect(find.text('10:00'), findsOneWidget);
  });

  testWidgets('null and full ranges render the whole message with chrome', (tester) async {
    await tester.pumpWidget(_harness(message, null));
    await tester.pump();
    expect(find.text('one'), findsOneWidget);
    expect(find.text('10:00'), findsOneWidget);
  });
}
```

- [ ] **Step 2: 运行确认失败**

```bash
cd /home/hhoa/git/hhoa/teampilot/client && dart run tool/run_tests.dart packages/ai_message_ui/test/ai_message_view_part_range_test.dart
```

Expected: 编译失败（无 `partRange`）。

- [ ] **Step 3: 实现**

字段：

```dart
  /// Render only `message.parts[start..end)`. Used by the viewport to mount a
  /// node-aligned slice of an oversized message; null renders the whole message.
  final AiPartRange? partRange;
```

build 开头的替换（`child:` 以下原有结构完全不动）：

```dart
    final message = widget.message;
    final raw = widget.partRange;
    final start = (raw?.start ?? 0).clamp(0, message.parts.length);
    final end =
        (raw?.end ?? message.parts.length).clamp(start, message.parts.length);
    final isFirstSlice = start == 0;
    final isLastSlice = end >= message.parts.length;
    final visibleParts = isFirstSlice && isLastSlice
        ? message.parts
        : message.parts.sublist(start, end);
    final parts = AiMessageRoleScope(
      role: message.role,
      child: AiMessageStreamingScope(
        streaming: message.status == AiMessageStatus.incomplete,
        child: AiMessageParts(
          parts: visibleParts,
          registry: widget.registry,
          chainOfThoughtAutoExpand: widget.chainOfThoughtAutoExpand,
        ),
      ),
    );
```

Padding 与 chrome：

```dart
    final showActions = widget.showActionBar && isLastSlice;
    final actionsUnderBubble = isUser && showActions;
```

把原 `final actionsUnderBubble = isUser && widget.showActionBar;` 删除（由上两行替代），并把 `body` 的 `padding:` 参数整体替换为：

```dart
      padding: EdgeInsets.only(
        top: (isUser && isFirstSlice ? aiTheme.userMessageTopInset : 0) +
            (isFirstSlice ? 0 : aiTheme.partSpacing),
        bottom: (actionsUnderBubble || !isLastSlice)
            ? 0
            : aiTheme.messageSpacing,
      ),
```

传给 `_UserBubble` / `_AssistantBlock` 的 `showActionBar:` 全部改为 `showActions`；`_AssistantBlock` 增加参数 `required this.showHeader`（`bool`），并把它的 `build` 中无条件的 `_StatusBanner(message: message),` 改为：

```dart
            if (showHeader) _StatusBanner(message: message),
```

调用处传 `showHeader: isFirstSlice`。`_UserBubble` 不受影响（user 不切片；它只消费 `showActionBar`）。

- [ ] **Step 4: 运行确认通过**

```bash
cd /home/hhoa/git/hhoa/teampilot/client && dart run tool/run_tests.dart packages/ai_message_ui/test/ai_message_view_part_range_test.dart packages/ai_message_ui/test/ai_message_view_timestamp_test.dart packages/ai_message_ui/test/ai_message_view_rebuild_isolation_test.dart
```

Expected: PASS（后两个既有测试确保 chrome/时间戳行为未被破坏）。

- [ ] **Step 5: Commit**

```bash
cd /home/hhoa/git/hhoa/teampilot && git add client/packages/ai_message_ui/lib/src/ai_message_view.dart client/packages/ai_message_ui/test/ai_message_view_part_range_test.dart && git commit -m "feat(ai_message_ui): render a part range of a message"
```

---

### Task 6: Viewport 切换到 chunk（legacy 路径行为不变）

**Files:**
- Modify: `client/packages/ai_message_ui/lib/src/virtual_thread_viewport.dart`（全文结构见下）
- Test: `client/packages/ai_message_ui/test/virtual_thread_viewport_chunks_test.dart`（新建）
- 回归: `virtual_thread_viewport_test.dart`、`virtual_thread_viewport_visible_range_test.dart`、`virtual_thread_viewport_reveal_test.dart`、`turn_mount_keep_alive_test.dart`（**不改断言**）

**Interfaces:**
- Consumes: `ThreadChunk`、`buildTurnChunks`、`buildMessageChunks`、`kChunkTargetNodes`、`FrameBudget`、`FrameTimingSampler`、`AiPartRange`。
- Produces:
  - `typedef ChunkMessageBuilder = Widget Function(BuildContext context, AiMessage message, AiPartRange range);`
  - `VirtualThreadViewport({..., ChunkMessageBuilder? chunkMessageBuilder, bool allowFill = true, int chunkTargetNodes = kChunkTargetNodes})`。
  - `onVisibleRange` 上报逻辑 turn 索引（既有签名 `ValueChanged<TurnVisibleRange>`）。

**关键约束：** 当 `chunkMessageBuilder == null` 时 `_chunks = buildTurnChunks(_turns)`，chunk id == turn id，`_turnBody` 走 `messageBuilder` 循环 —— 与当前实现等价。

- [ ] **Step 1: 写失败测试**

```dart
// client/packages/ai_message_ui/test/virtual_thread_viewport_chunks_test.dart
import 'package:ai_message_core/ai_message_core.dart';
import 'package:ai_message_ui/ai_message_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

AiMessage _user(String id) =>
    AiMessage(id: id, role: AiRole.user, parts: [AiTextPart(text: id)]);

AiMessage _bigAssistant(String id, int parts) => AiMessage(
      id: id,
      role: AiRole.assistant,
      parts: [for (var i = 0; i < parts; i++) AiTextPart(text: 't$i')],
    );

class _ChunkLog {
  final List<String> built = [];
}

Widget _harness({
  required List<AiMessage> messages,
  required ScrollController controller,
  required _ChunkLog log,
  required ValueNotifier<bool> allowFill,
  bool anchorEnd = false,
  bool mountTurns = true,
  void Function(TurnVisibleRange)? onVisibleRange,
  String? revealMessageId,
  int revealEpoch = 0,
  void Function(double)? onRevealOffset,
}) {
  return MaterialApp(
    home: SizedBox(
      height: 400,
      child: SingleChildScrollView(
        controller: controller,
        child: ValueListenableBuilder<bool>(
          valueListenable: allowFill,
          builder: (_, allow, __) => VirtualThreadViewport(
            messages: messages,
            scrollController: controller,
            anchorEnd: anchorEnd,
            overscan: 5,
            estimateHeight: 100,
            mountTurns: mountTurns,
            fillDataWindow: true,
            allowFill: allow,
            // Same open regime as the host: keep the offset at the anchored end
            // until the first user scroll.
            suppressMeasureScrollCorrection: anchorEnd,
            revealMessageId: revealMessageId,
            revealEpoch: revealEpoch,
            onRevealOffset: onRevealOffset,
            onVisibleRange: onVisibleRange,
            messageBuilder: (_, m) =>
                SizedBox(height: 100, child: Text('whole-${m.id}')),
            chunkMessageBuilder: (_, m, range) {
              final key = '${m.id}#${range.start}';
              log.built.add(key);
              return SizedBox(
                height: 400,
                width: double.infinity,
                child: Text(key, key: ValueKey('chunk-$key')),
              );
            },
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('open mounts only the anchored tail chunks', (tester) async {
    final controller = ScrollController();
    final log = _ChunkLog();
    final allowFill = ValueNotifier(false);
    await tester.pumpWidget(_harness(
      messages: [_user('u0'), _bigAssistant('a0', 300), _user('u1')],
      controller: controller,
      log: log,
      allowFill: allowFill,
      anchorEnd: true,
    ));
    await tester.pump();

    expect(log.built.length, lessThanOrEqualTo(4));
    expect(find.byKey(const ValueKey('chunk-a0#0'), skipOffstage: false), findsNothing);
    expect(log.built.any((k) => k.startsWith('a0#')), isTrue);
  });

  testWidgets('allowFill stays closed, then fills one chunk per frame', (tester) async {
    final controller = ScrollController();
    final log = _ChunkLog();
    final allowFill = ValueNotifier(false);
    await tester.pumpWidget(_harness(
      messages: [_user('u0'), _bigAssistant('a0', 300), _user('u1')],
      controller: controller,
      log: log,
      allowFill: allowFill,
      anchorEnd: true,
    ));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    final closed = log.built.length;
    expect(closed, lessThanOrEqualTo(4));

    allowFill.value = true;
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(log.built.length, greaterThan(closed));
    expect(log.built.any((k) => k == 'a0#0'), isTrue);
  });

  testWidgets('visible range reports logical turn indices', (tester) async {
    final controller = ScrollController();
    final log = _ChunkLog();
    final allowFill = ValueNotifier(false);
    final ranges = <TurnVisibleRange>[];
    await tester.pumpWidget(_harness(
      messages: [_user('u0'), _bigAssistant('a0', 300), _user('u1')],
      controller: controller,
      log: log,
      allowFill: allowFill,
      anchorEnd: true,
      onVisibleRange: ranges.add,
    ));
    await tester.pump();
    expect(ranges, isNotEmpty);
    expect(ranges.last.firstIndex, 1);
    expect(ranges.last.lastIndex, 1);

    controller.jumpTo(0);
    await tester.pump();
    await tester.pump();
    expect(ranges.last.firstIndex, 0);
  });

  testWidgets('reveal targets the first chunk of the message', (tester) async {
    final controller = ScrollController();
    final log = _ChunkLog();
    final allowFill = ValueNotifier(false);
    final offsets = <double>[];
    Widget build(int epoch) => _harness(
          messages: [_user('u0'), _bigAssistant('a0', 300), _user('u1')],
          controller: controller,
          log: log,
          allowFill: allowFill,
          anchorEnd: true,
          revealMessageId: 'a0',
          revealEpoch: epoch,
          onRevealOffset: offsets.add,
        );
    await tester.pumpWidget(build(0));
    await tester.pump();
    await tester.pumpWidget(build(1));
    await tester.pump();
    expect(offsets, isNotEmpty);
    expect(offsets.last, greaterThan(0));
  });
}
```

- [ ] **Step 2: 运行确认失败**

```bash
cd /home/hhoa/git/hhoa/teampilot/client && dart run tool/run_tests.dart packages/ai_message_ui/test/virtual_thread_viewport_chunks_test.dart
```

Expected: 编译失败（无 `chunkMessageBuilder`/`allowFill`）。

- [ ] **Step 3: 实现（结构清单，逐条替换）**

3a. 导入与构造参数：

```dart
import 'frame_budget.dart';
import 'part_range.dart';
```

```dart
typedef ChunkMessageBuilder = Widget Function(
  BuildContext context,
  AiMessage message,
  AiPartRange range,
);
```

构造函数增加：

```dart
    this.chunkMessageBuilder,
    this.allowFill = true,
    this.chunkTargetNodes = kChunkTargetNodes,
```

字段：

```dart
  /// When set, oversized assistant messages are mounted as node-aligned slices
  /// and rendered through this builder instead of [messageBuilder].
  final ChunkMessageBuilder? chunkMessageBuilder;

  /// Fill gate: when false, only the visible/overscan window is mounted.
  final bool allowFill;
  final int chunkTargetNodes;
```

3b. State 字段替换：

```dart
  late List<ThreadTurn> _turns;
  late List<ThreadChunk> _chunks;
  Map<String, ThreadChunk> _chunkById = const {};
  Map<String, ThreadTurn> _turnById = const {};
  Map<String, double> _estimateByChunkId = const {};
  final FrameBudget _frameBudget = FrameBudget();
  FrameTimingSampler? _timingSampler;
  Timer? _fillRetryTimer;
```

`initState`：`_cache = TurnHeightCache(estimate: widget.estimateHeight, estimateFor: (id) => _estimateByChunkId[id]);`，`_rebuildTurns(previous: const [])` 之后 `_chunks` 已就绪；若 `widget.fillDataWindow` 则 `(_timingSampler = FrameTimingSampler(_frameBudget)).start();`。

`dispose`：`_fillRetryTimer?.cancel(); _timingSampler?.dispose();`。

`didUpdateWidget`：

```dart
    if (oldWidget.estimateHeight != widget.estimateHeight) {
      _cache = TurnHeightCache(
        estimate: widget.estimateHeight,
        estimateFor: (id) => _estimateByChunkId[id],
      );
    }
    final chunkModeChanged =
        (oldWidget.chunkMessageBuilder == null) !=
        (widget.chunkMessageBuilder == null);
    if (!identical(oldWidget.messages, widget.messages) || chunkModeChanged) {
      final previousChunks = _chunks;
      final previousTurns = _turns; // for _invalidateChangedTurnBodies
      final prevFirst = _firstIndex;
      final prevLast = _lastIndex;
      _rebuildTurns(previous: previousTurns, previousChunks: previousChunks);
      if ((widget.retainMountedTurns || widget.fillDataWindow) &&
          prevLast >= prevFirst &&
          previousChunks.isNotEmpty) {
        _remapRetainWindow(previousChunks: previousChunks, prevFirst: prevFirst, prevLast: prevLast);
      } else if (widget.retainMountedTurns || widget.fillDataWindow) {
        _firstIndex = 0;
        _lastIndex = -1;
        _fillScheduled = false;
      }
    }
```

3c. `_rebuildTurns` 的重排（签名增加 `List<ThreadChunk> previousChunks = const []`）。最终顺序必须是：

1. `_turns = reuseTurnsIfSameMembership(...)`（不变）
2. 原「snapshot `_messageById` + 身份循环」保留，但 `_cache.invalidate(turn.id)` 改为只收集 `staleTurnIds`（见 3d）
3. `_identityByTurnId.removeWhere((id, _) => !liveIds.contains(id));`（保留原有）
4. `_turnById = {for (final t in _turns) t.id: t}; _rebuildChunks();`
5. `if (!identical(_turns, previous)) _invalidateChangedTurnBodies(previous);`
6. 按 3d 失效 stale turn 的 chunk 高度

同时删除 `_rebuildTurns` 末尾原有的 `_keepAliveUntil.removeWhere(...)`、`_turnKeys.removeWhere(...)`、`_builtTurnBody.removeWhere(...)` 三行（已移入 `_rebuildChunks`）。

```dart
  void _rebuildChunks() {
    _chunks = widget.chunkMessageBuilder == null
        ? buildTurnChunks(_turns)
        : buildMessageChunks(
            widget.messages,
            targetNodes: widget.chunkTargetNodes,
          );
    _chunkById = {for (final c in _chunks) c.id: c};
    _estimateByChunkId = {
      for (final c in _chunks)
        if (c.estimate > 0) c.id: c.estimate,
    };
    final liveIds = _chunkById.keys.toSet();
    _keepAliveUntil.removeWhere((id, _) => !liveIds.contains(id));
    _turnKeys.removeWhere((id, _) => !liveIds.contains(id));
    _builtTurnBody.removeWhere((id, _) => !liveIds.contains(id));
  }
```

`initState` 调用保持 `_rebuildTurns(previous: const [])`；`didUpdateWidget` 调用 `_rebuildTurns(previous: previousTurns, previousChunks: previousChunks)`。

3d. 身份变化时失效 chunk 高度（只失效范围真正变化的 chunk；纯内容编辑由 `_MeasuredBox` 的 size-change 重新测量兜底，避免流式每次追加都清空整条消息的测量值）：

在 `_rebuildTurns` 内声明 `final staleTurnIds = <String>{};`，把现有

```dart
      if (previousIdentity != null && previousIdentity != identity) {
        _cache.invalidate(turn.id);
      }
```

替换为：

```dart
      if (previousIdentity != null && previousIdentity != identity) {
        staleTurnIds.add(turn.id);
      }
```

在 `_rebuildChunks()` 之后执行：

```dart
    final previousChunkById = {for (final c in previousChunks) c.id: c};
    for (final id in staleTurnIds) {
      for (final chunk in _chunks) {
        if (chunk.turnId != id) continue;
        final prev = previousChunkById[chunk.id];
        if (prev == null || prev.partEnd != chunk.partEnd) {
          _cache.invalidate(chunk.id);
        }
      }
    }
```

3e. `_invalidateChangedTurnBodies` 把 turn 级 stale 映射到 chunk id：

```dart
    _builtTurnBody.removeWhere((id, _) {
      final chunk = _chunkById[id];
      return chunk != null && stale.contains(chunk.turnId);
    });
```

3f. 机械替换 `_turns` → `_chunks`（保留 `_turns` 仅用于 `_notifyVisibleRange` 与 `_turnBody` 的 turn 身份）：

- `_idealIds`、`_syncVisibleRange` 的 `visibleRange/clampUnmeasuredMounts/totalExtent/offsetBefore`、`_retainUnion`、`_remapRetainWindow`（参数改名 `previousChunks`）、`_scheduleFillDataWindow`、`_syncOffstageCache`（`turns: _chunks`）、`_onTurnMeasured`、`build()`。
- `_syncOffstageCache` 里 `_idealIds(...)` 与 `_turnKeys` 均按 chunk id 工作。

3g. `_notifyVisibleRange` 映射逻辑 turn：

```dart
  void _notifyVisibleRange(TurnVisibleRange chunkRange) {
    final cb = widget.onVisibleRange;
    if (cb == null) return;
    final visible = _logicalTurnRange(chunkRange);
    final turnId =
        visible.lastIndex < visible.firstIndex ||
            visible.firstIndex < 0 ||
            visible.firstIndex >= _turns.length
        ? null
        : _turns[visible.firstIndex].id;
    if (visible.firstIndex == _notifiedVisibleFirst &&
        visible.lastIndex == _notifiedVisibleLast &&
        turnId == _notifiedVisibleTurnId) {
      return;
    }
    _notifiedVisibleFirst = visible.firstIndex;
    _notifiedVisibleLast = visible.lastIndex;
    _notifiedVisibleTurnId = turnId;
    cb(visible);
  }

  TurnVisibleRange _logicalTurnRange(TurnVisibleRange range) {
    if (range.lastIndex < range.firstIndex || _chunks.isEmpty) return range;
    final first = range.firstIndex.clamp(0, _chunks.length - 1);
    final last = range.lastIndex.clamp(0, _chunks.length - 1);
    return TurnVisibleRange(
      firstIndex: _chunks[first].turnIndex,
      lastIndex: _chunks[last].turnIndex,
      paddingTop: range.paddingTop,
      paddingBottom: range.paddingBottom,
    );
  }
```

3h. `_coldMountLimit`（chunk 模式更保守）：

```dart
  int get _coldMountLimit {
    if (widget.chunkMessageBuilder != null) return 2;
    return widget.overscan < 1 ? 1 : widget.overscan;
  }
```

3i. reveal 定位第一个 chunk：`didUpdateWidget` 中

```dart
          final turnIndex = _chunks.indexWhere(
            (c) => c.messageIds.contains(targetId),
          );
          if (turnIndex < 0) return;
          onOffset(_headerHeight + _cache.offsetBefore(_chunks, turnIndex));
```

3j. `_scheduleFillDataWindow`：

- 开头增加 `if (!widget.allowFill) return;`
- `_fillChunk` 改为 `static const _fillChunk = 1;`（每帧 1 个 chunk）。
- 在 `_fillScheduled = true;` 前加帧预算退避：

```dart
      if (!_frameBudget.hasHeadroom) {
        _fillRetryTimer?.cancel();
        _fillRetryTimer = Timer(const Duration(milliseconds: 48), () {
          if (!mounted) return;
          _syncVisibleRange();
        });
        return;
      }
```

3k. `_turnBody(ThreadChunk chunk)`：

```dart
  Widget _turnBody(ThreadChunk chunk) {
    final highlightInChunk =
        widget.buildKey != null && chunk.messageIds.contains(widget.buildKey);
    final turn = _turnById[chunk.turnId];
    final identity = Object.hash(
      _identityByTurnId[chunk.turnId] ??
          (turn == null ? '' : turnContentIdentity(turn, widget.messages)),
      highlightInChunk ? widget.buildKey : null,
      widget.bodyCacheKey,
      widget.bodyCacheKeyForTurn?.call(chunk),
    );
    final cached = _builtTurnBody[chunk.id];
    if (cached != null && cached.identity == identity) {
      return cached.child;
    }
    final children = <Widget>[];
    final slicedMessageId = chunk.messageId;
    final chunkBuilder = widget.chunkMessageBuilder;
    if (slicedMessageId != null && chunkBuilder != null) {
      final message = _messageById[slicedMessageId];
      if (message != null) {
        children.add(chunkBuilder(context, message, chunk.partRange));
      }
    } else {
      for (final id in chunk.messageIds) {
        if (_messageById[id] case final message?) {
          children.add(widget.messageBuilder(context, message));
        }
      }
    }
    final child = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
    _builtTurnBody[chunk.id] =
        _CachedTurnBody(identity: identity, child: child);
    return child;
  }
```

3l. `_buildTurn` → `_buildChunk({required ThreadChunk chunk, required bool frozen})`；高度 `final height = _cache.heightOf(chunk.id);`；`build()` 中所有 `_turns[i]` → `_chunks[i]`、`_buildTurn` → `_buildChunk`。

3m. `_onScroll`/`_syncVisibleRange` 不变（它们调用已改名的内部函数）。

- [ ] **Step 4: 运行回归 + 新测试**

```bash
cd /home/hhoa/git/hhoa/teampilot/client && dart run tool/run_tests.dart packages/ai_message_ui/test/virtual_thread_viewport_test.dart packages/ai_message_ui/test/virtual_thread_viewport_visible_range_test.dart packages/ai_message_ui/test/virtual_thread_viewport_reveal_test.dart packages/ai_message_ui/test/turn_mount_keep_alive_test.dart packages/ai_message_ui/test/virtual_thread_viewport_chunks_test.dart
```

Expected: 全部 PASS。若某个 legacy fill 测试因 `_fillChunk = 1` 需要更多帧，只把该测试的 pump 循环次数调大（例如 30 → 40），不改语义断言。

- [ ] **Step 5: Commit**

```bash
cd /home/hhoa/git/hhoa/teampilot && git add client/packages/ai_message_ui/lib/src/virtual_thread_viewport.dart client/packages/ai_message_ui/test/virtual_thread_viewport_chunks_test.dart && git commit -m "feat(ai_message_ui): mount thread turns as node-aligned chunks"
```

---

### Task 7: 宿主接线（`SessionHistoryThread`）

**Files:**
- Modify: `client/lib/pages/chat/session_history_thread.dart`
  - state 字段区（`:228-260`）、`initState`/`dispose`（`:527-540`）、`_onScrollNotification`（`:1051-1090`）、viewport 参数（`:1324-1400`）、messageBuilder（`:1428-1520`）
- Test: `client/test/pages/chat/session_history_chunked_render_test.dart`（新建）

**Interfaces:**
- Consumes: `VirtualThreadViewport.chunkMessageBuilder/allowFill`、`AiMessageView.partRange`、`AiPartRange`。
- Produces: 无新公共 API；宿主行为：打开 500 ms 后或首次用户滚动后 `allowFill` 变 true，并且仅前台 `_foreground` 时补齐。

- [ ] **Step 1: 写失败测试**

```dart
// client/test/pages/chat/session_history_chunked_render_test.dart
import 'package:ai_message_core/ai_message_core.dart';
import 'package:ai_message_ui/ai_message_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/pages/chat/session_history_live_chrome.dart';
import 'package:teampilot/pages/chat/session_history_thread.dart';
import 'package:teampilot/services/chat/rewind/seat_branches.dart';

Widget _harness(AiThreadRuntime runtime) => MaterialApp(
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: appLocalizationsSupportedLocales,
      locale: const Locale('en'),
      theme: ThemeData(extensions: [AiMessageTheme.test()]),
      home: Scaffold(
        body: SizedBox(
          width: 600,
          height: 400,
          child: SessionHistoryThread(
            runtime: runtime,
            hasOlder: false,
            isLoadingOlder: false,
            liveChrome: SessionHistoryLiveChrome.none,
            branches: const SeatBranches.empty(),
          ),
        ),
      ),
    );

List<AiMessage> _bigThread() => [
      const AiMessage(id: 'u0', role: AiRole.user, parts: [AiTextPart(text: 'hi')]),
      AiMessage(
        id: 'a0',
        role: AiRole.assistant,
        parts: [for (var i = 0; i < 120; i++) AiTextPart(text: 't$i')],
      ),
    ];

void _pumpOpen(WidgetTester tester) async {
  // Stay well under the 500 ms fill-arm window so the fill gate is still shut.
  await tester.pump();
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

void main() {
  testWidgets('oversized assistant message mounts as several chunks', (tester) async {
    final store = ExternalStoreAiThreadRuntime()..setMessages(_bigThread());
    await tester.pumpWidget(_harness(store));
    await _pumpOpen(tester);

    final viewport = tester.widget<VirtualThreadViewport>(
      find.byType(VirtualThreadViewport),
    );
    expect(viewport.chunkMessageBuilder, isNotNull);
    expect(find.byType(AiMessageView).evaluate().length, lessThanOrEqualTo(4));
  });

  testWidgets('fill arms after the open idle window', (tester) async {
    final store = ExternalStoreAiThreadRuntime()..setMessages(_bigThread());
    await tester.pumpWidget(_harness(store));
    await _pumpOpen(tester);

    var viewport = tester.widget<VirtualThreadViewport>(
      find.byType(VirtualThreadViewport),
    );
    expect(viewport.allowFill, isFalse);

    await tester.pump(const Duration(milliseconds: 600));
    viewport = tester.widget<VirtualThreadViewport>(
      find.byType(VirtualThreadViewport),
    );
    expect(viewport.allowFill, isTrue);
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(find.byType(AiMessageView).evaluate().length, greaterThan(4));
  });
}
```

- [ ] **Step 2: 运行确认失败**

```bash
cd /home/hhoa/git/hhoa/teampilot/client && dart run tool/run_tests.dart test/pages/chat/session_history_chunked_render_test.dart
```

Expected: FAIL（`chunkMessageBuilder` 为 null / `allowFill` 为 true）。

- [ ] **Step 3: 实现**

3a. 状态：

```dart
  /// Open fills the loaded window only after the first user scroll or a short
  /// idle window, so the first frame after mount stays cheap.
  var _fillArmed = false;
  Timer? _fillArmTimer;
```

`initState`（`:409`）末尾追加：

```dart
    _fillArmTimer = Timer(const Duration(milliseconds: 500), () {
      if (!mounted) return;
      setState(() => _fillArmed = true);
    });
```

`dispose` 追加 `_fillArmTimer?.cancel();`。

`_onScrollNotification` 的 `UserScrollNotification` 分支：

```dart
    if (notification is UserScrollNotification &&
        notification.direction != ScrollDirection.idle) {
      _setStickToEnd(false);
      _cancelAnchorRestore();
      _armFill();
    }
```

```dart
  void _armFill() {
    if (_fillArmed) return;
    _fillArmTimer?.cancel();
    setState(() => _fillArmed = true);
  }
```

3b. viewport 参数：

```dart
                        fillDataWindow: !mobile,
                        allowFill: _fillArmed && _foreground,
                        chunkMessageBuilder: _buildAiMessage,
                        messageBuilder: (context, ai) => _buildAiMessage(
                          context,
                          ai,
                          AiPartRange(start: 0, end: ai.parts.length),
                        ),
```

3c. 把现有 `messageBuilder: (context, ai) { ... }` 整块改成方法 `Widget _buildAiMessage(BuildContext context, AiMessage ai, AiPartRange range)`（函数体原样移动），然后在方法体内做这四处精确替换：

（1）在 `liveThinkingTail` 定义之前插入两个局部量，并给它追加 `isLastSlice`：

```dart
// 旧
                          final liveThinkingTail =
                              ai.id == realTipId &&
                              _liveTurnActive(widget.liveChrome) &&
                              _endsWithThinking(ai);
// 新
                          final isFirstSlice = range.start == 0;
                          final isLastSlice = range.end >= ai.parts.length;
                          final liveThinkingTail =
                              ai.id == realTipId &&
                              _liveTurnActive(widget.liveChrome) &&
                              _endsWithThinking(ai) &&
                              isLastSlice;
```

（2）`AiMessageView` 的 key 与 `partRange`：

```dart
// 旧
                            key: ValueKey(ai.id),
                            message: ai,
// 新
                            key: ValueKey('${ai.id}@${range.start}'),
                            message: ai,
                            partRange: isFirstSlice && isLastSlice
                                ? null
                                : range,
```

（3）chat find 高亮环只包第一个分段：

```dart
// 旧
                          if (ai.id == widget.highlightMessageId) {
// 新
                          if (isFirstSlice &&
                              ai.id == widget.highlightMessageId) {
```

（4）方法签名：原 `messageBuilder: (context, ai) {` 改为

```dart
  Widget _buildAiMessage(
    BuildContext context,
    AiMessage ai,
    AiPartRange range,
  ) {
```

并在原 `messageBuilder` 回调结束的同一位置用 `}` 收尾；该方法放在 `_publishVisibleOwner` 之后、`_isClampDrop` 之前。

`liveThinkingTail` 的 `isLastSlice` 不能省：否则同一消息的每个分段的最后一个 chain 都会 auto-expand。


- [ ] **Step 4: 运行**

```bash
cd /home/hhoa/git/hhoa/teampilot/client && dart run tool/run_tests.dart test/pages/chat/session_history_chunked_render_test.dart test/pages/chat/session_history_thread_test.dart test/pages/chat/session_history_live_chrome_test.dart
```

Expected: PASS（`session_history_thread_test.dart` 中 `fillDataWindow isTrue` 断言保持不变，因为 `allowFill` 是独立参数）。

- [ ] **Step 5: Commit**

```bash
cd /home/hhoa/git/hhoa/teampilot && git add client/lib/pages/chat/session_history_thread.dart client/test/pages/chat/session_history_chunked_render_test.dart && git commit -m "feat(chat): mount session history as chunks and gate cold fill"
```

---

### Task 8: 验收测试与整体验证

**Files:**
- Test: `client/packages/ai_message_ui/test/history_chunked_open_perf_test.dart`

**Interfaces:**
- Consumes: 全部前面的 API；只做结构断言，不做墙钟断言（墙钟走手动 profile）。

- [ ] **Step 1: 写验收测试（tagged performance）**

```dart
@Tags(['integration'])
library;

import 'package:ai_message_core/ai_message_core.dart';
import 'package:ai_message_ui/ai_message_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

AiMessage _realisticBigMessage() {
  final parts = <AiMessagePart>[];
  for (var i = 0; i < 399; i++) {
    parts.add(AiReasoningPart(text: 'reasoning $i ' * 40));
  }
  for (var i = 0; i < 572; i++) {
    parts.add(AiToolCallPart(toolCallId: 't$i', toolName: 'Read'));
  }
  for (var i = 0; i < 258; i++) {
    parts.add(AiTextPart(text: 'prose paragraph $i ' * 20));
  }
  return AiMessage(id: 'a0', role: AiRole.assistant, parts: parts);
}

void main() {
  testWidgets('1229-part turn opens without mounting it whole', (tester) async {
    final controller = ScrollController();
    final allowFill = ValueNotifier(false);
    var built = 0;
    await tester.pumpWidget(MaterialApp(
      home: SizedBox(
        height: 800,
        child: SingleChildScrollView(
          controller: controller,
          child: ValueListenableBuilder<bool>(
            valueListenable: allowFill,
            builder: (_, allow, __) => VirtualThreadViewport(
              messages: [
                const AiMessage(id: 'u0', role: AiRole.user, parts: [AiTextPart(text: 'hi')]),
                _realisticBigMessage(),
              ],
              scrollController: controller,
              anchorEnd: true,
              overscan: 5,
              estimateHeight: 100,
              mountTurns: true,
              fillDataWindow: true,
              allowFill: allow,
              suppressMeasureScrollCorrection: true,
              messageBuilder: (_, m) => SizedBox(height: 100, child: Text(m.id)),
              chunkMessageBuilder: (_, m, range) {
                built++;
                return SizedBox(height: 200, child: Text('${m.id}:${range.start}'));
              },
            ),
          ),
        ),
      ),
    ));
    await tester.pump();
    expect(built, lessThanOrEqualTo(4), reason: 'first frames are viewport + 1 chunk');
    expect(built, lessThan(10), reason: 'must not mount 1229 parts as one turn');

    allowFill.value = true;
    final chunks = buildMessageChunks([_realisticBigMessage()]);
    for (var i = 0; i < chunks.length + 10; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(built, greaterThanOrEqualTo(chunks.length - 1));
  });
}
```

- [ ] **Step 2: 运行**

```bash
cd /home/hhoa/git/hhoa/teampilot/client && dart run tool/run_tests.dart packages/ai_message_ui/test/history_chunked_open_perf_test.dart --tags integration
```

Expected: PASS。

- [ ] **Step 3: 手动 profile 验收（记录结果到提交说明）**

1. 关闭其他 session tab，打开包含超大 turn 的 session（369c4e16）。
2. `flutter run --profile --dart-define=PERF_DRIVER=true`，`dart run tool/dump_live_perf.dart` 抓 trace。
3. `dart run tool/analyze_performance_json.dart <json> --sections --tree-top 20` 确认：
   - 打开帧最大 build < 300 ms（目标；原 #252 为 1466 ms）；
   - 没有单帧新增挂载超过 1 个 chunk（看 `chunkMessageBuilder` 调用分布 / 帧内 mount 数）；
   - 首帧后 UI 可交互（滚动/点击不丢失输入）。

- [ ] **Step 4: 全量验证（交付前一次）**

```bash
cd /home/hhoa/git/hhoa/teampilot/client && flutter analyze
```

```bash
cd /home/hhoa/git/hhoa/teampilot/client && dart run tool/run_tests.dart
```

（后台运行；若超时用 `dart run tool/test_status.dart --tail` 跟踪。）

- [ ] **Step 5: Commit**

```bash
cd /home/hhoa/git/hhoa/teampilot && git add client/packages/ai_message_ui/test/history_chunked_open_perf_test.dart && git commit -m "test(ai_message_ui): acceptance test for chunked oversized turn open"
```

---

## 验收对照（spec → 覆盖任务）

| Spec 要求 | 任务 |
|-----------|------|
| `ThreadChunk` / `AiPartRange` / 节点边界切分 | 1, 2 |
| chain 永不切开、user/system 不切 | 2（测试断言） |
| 一 turn 一 chunk 的 legacy 等价路径 | 2, 6 |
| `AiMessageView.partRange` + chrome 抑制 + 段间距 | 5 |
| viewport `_turns → _chunks`、reveal、visible range 逻辑 turn 索引 | 6 |
| 首帧「视口 + 1 chunk」、每帧 1 chunk、帧预算 p90 退避 | 3, 6 |
| 首次滚动或 ~500 ms 后补齐、前台才补齐 | 7 |
| 流式 tip 只有最后一个 chunk 保持 thinking 展开 | 7 |
| 1229-part 验收 | 8 |

## 风险与回退

- **风险：** `_chunks` 全量替换引入回归 → 由 legacy 路径 + 不改断言的既有 viewport 测试兜底；若失败，先回退 `_coldMountLimit`/`_fillChunk` 改动定位。
- **风险：** 宿主 `_buildAiMessage` 抽取遗漏闭包变量 → `flutter analyze` 会直接报错，Task 7 Step 4 覆盖。
- **回退：** 宿主只需把 `chunkMessageBuilder` 置 null，即可回到今天的行为（viewport legacy 路径已测试）。
