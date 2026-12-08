# ACP × Zed 对齐（Phase 1）实施计划

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 让 ACP 工具调用的文件改动以结构化 diff 卡片呈现，并让不支持的 ACP 协议版本以可读错误失败，而不是抛 `FormatException`。

**Architecture:** ACP 的 `ToolCallContent::Diff` 目前被 `_toolContentText` 压平成纯文本。计划把 `path/oldText/newText` 沿 contracts → decoder → runtime → cubit 逐层带上来，在应用层用现有 Myers 引擎（`client/lib/services/diff/diff_engine.dart`）转成 `AiEditHunk`，复用现有 `EditToolCard` 渲染，最后持久化到 transcript。协议版本检查放在 `initialize` 的 `mapResult` 里，抛一个带版本号的类型化异常。

**Tech Stack:** Dart 3 / Flutter、`acpd`（ACP schema，git submodule）、`teampilot-agent-contracts`、`teampilot-agent-acp`、`teampilot-agent-runtime`、`teampilot-common`、`ai_message_core`、`ai_message_ui`。

## Global Constraints

- 禁止直接 `flutter test`；一律 `cd client && dart run tool/run_tests.dart <paths|--package …>`。
- 内环用 `flutter analyze`；每个任务只跑覆盖改动的测试，交付前才跑全量。
- `client/packages/teampilot-agent-acp/test/acp_purity_test.dart` 限制 ACP 包测试文件 ≤ 600 行；新测试优先放新文件。
- 用户可见文案走 l10n（`client/lib/i18n/*.i18n.json` + `dart run tool/generate_l10n.dart`）；诊断日志用 `AppLogger`，禁止 `print`。
- `client/packages/acpd` 是 git submodule：本计划不改它；若改动，先在子模块内提交，再更新父仓库指针。
- 所有改动保持向后兼容：`ToolCallSnapshot` / `AiToolCallPart` 的新字段一律可选且有默认值，旧 transcript 必须仍能解码。

## Scope

Phase 1 只做 P0 里可独立交付的两项：

1. 工具 diff 结构化渲染（Task 1–4）。
2. ACP 协议版本不匹配的可读失败（Task 5）。

图片/音频 prompt、通用 config options、mode 切换、elicitation、terminal、terminal auth、notices 不在本计划内，见文末“后续计划”。

## File Structure

| 文件 | 责任 |
|------|------|
| `client/packages/teampilot-agent-contracts/lib/src/events/agent_event.dart` | 新增 `ToolDiffSnapshot`；`ToolCallSnapshot.diffs` |
| `client/packages/teampilot-agent-acp/lib/src/acp_event_decoder.dart` | 把 `acpd.ToolCallDiff` 转成 `ToolDiffSnapshot`，并在 patch 合并时保留 |
| `client/packages/teampilot-agent-runtime/lib/src/projection/runtime_projection.dart` | 完成帧重建快照时保留 `diffs` / `subagentSessionId` |
| `client/packages/teampilot-agent-acp/lib/src/acp_protocol_version.dart` | 新增 `AcpUnsupportedProtocolVersion` |
| `client/packages/teampilot-agent-acp/lib/src/acp_protocol_driver.dart` | 握手时校验版本 |
| `client/lib/services/acp/acp_session.dart` | `AcpToolDiff` + `AcpToolCallUpdate.diffs` |
| `client/lib/services/acp/package_acp_session_runtime.dart` | 事件 → `AcpToolCallUpdate.diffs` |
| `client/lib/services/acp/acp_edit_hunk.dart` | 新增：`ToolDiffSnapshot` → `AiEditHunk` |
| `client/lib/cubits/session/acp/acp_chat_runtime_cubit.dart` | 把 hunk 写到 `AiToolCallPart.editHunk` |
| `client/lib/services/acp/acp_chat_transcript_replay.dart` | 持久化 `editHunk` |
| `client/packages/ai_message_core/lib/src/message.dart` | `AiToolCallPart.editHunk` |
| `client/packages/ai_message_core/lib/src/message_content_identity.dart` | 内容指纹与 cheap-equal 纳入 `editHunk` |
| `client/packages/teampilot-common/lib/src/ai_history/tool_call_resolvers.dart` | resolver 优先返回 `part.editHunk` |

---

### Task 1: contracts 与 decoder 携带工具 diff

**Files:**
- Modify: `client/packages/teampilot-agent-contracts/lib/src/events/agent_event.dart:13-46`
- Modify: `client/packages/teampilot-agent-acp/lib/src/acp_event_decoder.dart:246-330`
- Modify: `client/packages/teampilot-agent-runtime/lib/src/projection/runtime_projection.dart:205-225`
- Test: `client/packages/teampilot-agent-acp/test/acp_event_decoder_test.dart`（`group('tools')` 内）

**Interfaces:**
- Produces: `final class ToolDiffSnapshot`，字段 `String path`、`String newText`、`String? oldText`，`with Equatable`。
- Produces: `ToolCallSnapshot.diffs`，类型 `List<ToolDiffSnapshot>`，默认 `const []`。

- [ ] **Step 1: 写失败测试（diff 内容被带到 snapshot）**

在 `client/packages/teampilot-agent-acp/test/acp_event_decoder_test.dart` 的 `group('tools')` 内追加：

```dart
test('diff content is carried beside the display text', () {
  final event = decodeAcpSessionUpdate(
    _notification(
      acpd.ToolCallUpdateSession(
        toolCall: const acpd.ToolCall(
          toolCallId: 'edit-1',
          title: 'Edit a.txt',
          kind: acpd.ToolKind.edit,
          status: acpd.ToolCallStatus.completed,
          content: [
            acpd.ToolCallDiff(
              path: '/w/a.txt',
              oldText: 'one\ntwo',
              newText: 'one\nTWO',
            ),
          ],
        ),
      ),
    ),
  ).single;

  final tool = (event.payload as ToolStarted).tool;
  expect(tool.diffs, const [
    ToolDiffSnapshot(
      path: '/w/a.txt',
      oldText: 'one\ntwo',
      newText: 'one\nTWO',
    ),
  ]);
});
```

再追加一个合并测试：

```dart
test('a status-only patch keeps the previous diffs', () {
  const previous = ToolCallSnapshot(
    id: 'edit-1',
    name: 'edit',
    status: ToolCallStatus.running,
    diffs: [ToolDiffSnapshot(path: '/w/a.txt', newText: 'x')],
  );

  final merged = mergeAcpToolCallUpdate(
    const acpd.ToolCallUpdate(
      toolCallId: 'edit-1',
      status: acpd.ToolCallStatus.completed,
    ),
    previous: previous,
  );

  expect(merged.diffs, previous.diffs);
});
```

- [ ] **Step 2: 运行测试确认失败**

Run: `cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-acp test/acp_event_decoder_test.dart`
Expected: 编译失败，`ToolDiffSnapshot` 未定义。

- [ ] **Step 3: 在 contracts 增加模型与字段**

在 `agent_event.dart` 的 `ToolCallSnapshot` 之前插入：

```dart
/// One file replacement reported by a tool call (`ToolCallContent::Diff`).
///
/// ACP sends the pre-image ([oldText], absent when the tool created the file)
/// and the post-image ([newText]) rather than a unified patch.
final class ToolDiffSnapshot with Equatable {
  const ToolDiffSnapshot({
    required this.path,
    required this.newText,
    this.oldText,
  });

  final String path;
  final String newText;
  final String? oldText;

  @override
  List<Object?> get props => [path, oldText, newText];
}
```

在 `ToolCallSnapshot` 构造函数参数中加 `this.diffs = const [],`，在 `subagentSessionId` 字段后加：

```dart
  /// File replacements reported in the same tool call, in wire order.
  final List<ToolDiffSnapshot> diffs;
```

并把 `diffs` 加进 `props` 列表末尾。

- [ ] **Step 4: decoder 产出 diffs**

在 `acp_event_decoder.dart` 的 `_startedTool` 返回值中加：

```dart
      diffs: _toolDiffs(call.content),
```

在 `mergeAcpToolCallUpdate` 的返回值中加：

```dart
    diffs: update.content != null
        ? _toolDiffs(update.content!)
        : previous?.diffs ?? const [],
```

在 `_updatedTool` 的 `identityChanged` 条件里追加：

```dart
        !_sameDiffs(previous.diffs, tool.diffs);
```

在文件末尾（`_toolContentText` 附近）加两个私有函数：

```dart
List<ToolDiffSnapshot> _toolDiffs(List<acpd.ToolCallContent> content) => [
  for (final item in content)
    if (item is acpd.ToolCallDiff)
      ToolDiffSnapshot(
        path: item.path,
        oldText: item.oldText,
        newText: item.newText,
      ),
];

bool _sameDiffs(List<ToolDiffSnapshot> a, List<ToolDiffSnapshot> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
```

- [ ] **Step 5: 完成帧不丢 diffs（runtime projection）**

`_completeTool` 在 `snapshot == null` 时会重建 `ToolCallSnapshot`，当前只复制 name/title/input/output。在 `client/packages/teampilot-agent-runtime/lib/src/projection/runtime_projection.dart` 的重建里补上：

```dart
        subagentSessionId: previous.subagentSessionId,
        diffs: previous.diffs,
```

（`subagentSessionId` 的遗漏是同一处既有缺陷：完成帧会把子代理绑定清掉。两行都属于“重建时必须保留的字段”。）

- [ ] **Step 6: 运行测试确认通过**

Run: `cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-acp test/acp_event_decoder_test.dart`
Expected: PASS（含新增两个用例）。

Run: `cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-runtime`
Expected: PASS（确认完成帧重建的字段拷贝没有破坏现有投影测试）。

- [ ] **Step 7: 提交**

```bash
git add client/packages/teampilot-agent-contracts/lib/src/events/agent_event.dart \
  client/packages/teampilot-agent-acp/lib/src/acp_event_decoder.dart \
  client/packages/teampilot-agent-acp/test/acp_event_decoder_test.dart \
  client/packages/teampilot-agent-runtime/lib/src/projection/runtime_projection.dart
git commit -m "feat(acp): carry tool-call file diffs on the snapshot"
```

---

### Task 2: 应用层 hunk 构造与 cubit 接线

**Files:**
- Create: `client/lib/services/acp/acp_edit_hunk.dart`
- Modify: `client/packages/ai_message_core/lib/src/message.dart:31-92`
- Modify: `client/packages/ai_message_core/lib/src/message_content_identity.dart:65-114`
- Modify: `client/lib/services/acp/acp_session.dart:135-203`
- Modify: `client/lib/services/acp/package_acp_session_runtime.dart:576-591,737-752`
- Modify: `client/lib/cubits/session/acp/acp_chat_runtime_cubit.dart:1382-1440`
- Test: `client/test/services/acp/acp_edit_hunk_test.dart`（新建）
- Test: `client/test/cubits/chat/acp/acp_chat_runtime_cubit_test.dart`（追加一个用例）

**Interfaces:**
- Consumes: `ToolDiffSnapshot`（Task 1）。
- Produces: `AiEditHunk? acpEditHunkFromDiffs(List<ToolDiffSnapshot> diffs)`。
- Produces: `AiToolCallPart.editHunk`，类型 `AiEditHunk?`，默认 `null`。
- Produces: `AcpToolDiff`（`path`、`newText`、`oldText`）与 `AcpToolCallUpdate.diffs`。

- [ ] **Step 1: 写 hunk 构造的失败测试**

新建 `client/test/services/acp/acp_edit_hunk_test.dart`：

```dart
import 'package:ai_message_core/ai_message_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/acp/acp_edit_hunk.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

void main() {
  test('a single changed line becomes context + remove + add', () {
    final hunk = acpEditHunkFromDiffs(const [
      ToolDiffSnapshot(
        path: '/w/a.txt',
        oldText: 'one\ntwo\nthree',
        newText: 'one\nTWO\nthree',
      ),
    ]);

    expect(hunk, isNotNull);
    expect(hunk!.path, '/w/a.txt');
    expect(hunk.addedCount, 1);
    expect(hunk.removedCount, 1);
    expect(
      hunk.lines.map((line) => (line.kind, line.text)),
      [
        (AiEditLineKind.context, 'one'),
        (AiEditLineKind.remove, 'two'),
        (AiEditLineKind.add, 'TWO'),
        (AiEditLineKind.context, 'three'),
      ],
    );
  });

  test('a created file renders every line as an addition', () {
    final hunk = acpEditHunkFromDiffs(const [
      ToolDiffSnapshot(path: '/w/new.txt', newText: 'alpha\nbeta'),
    ]);

    expect(hunk!.addedCount, 2);
    expect(hunk.removedCount, 0);
    expect(hunk.lines.every((line) => line.kind == AiEditLineKind.add), isTrue);
  });

  test('identical content produces no edit card', () {
    final hunk = acpEditHunkFromDiffs(const [
      ToolDiffSnapshot(path: '/w/a.txt', oldText: 'same', newText: 'same'),
    ]);

    expect(hunk, isNull);
  });

  test('a change deep in a large file keeps a window around it', () {
    final oldLines = [for (var i = 0; i < 1200; i++) 'line $i'];
    final newLines = [...oldLines]..[1000] = 'changed';

    final hunk = acpEditHunkFromDiffs([
      ToolDiffSnapshot(
        path: '/w/big.txt',
        oldText: oldLines.join('\n'),
        newText: newLines.join('\n'),
      ),
    ]);

    expect(hunk!.lines.length, lessThanOrEqualTo(500));
    expect(hunk.lines.any((line) => line.text == 'changed'), isTrue);
    expect(hunk.lines.first.text, isNot('line 0'));
  });
}
```

- [ ] **Step 2: 运行确认失败**

Run: `cd client && dart run tool/run_tests.dart test/services/acp/acp_edit_hunk_test.dart`
Expected: 编译失败，`acp_edit_hunk.dart` 不存在。

- [ ] **Step 3: 新建 `acp_edit_hunk.dart`**

```dart
import 'package:ai_message_core/ai_message_core.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../diff/diff_engine.dart';
import '../diff/diff_model.dart';

/// Context lines kept on each side of the first change.
const _acpDiffContextLines = 3;

/// Turns the first ACP `ToolCallContent::Diff` into the edit card's hunk.
///
/// ACP sends the pre-image (`oldText`, absent for a new file) and the
/// post-image (`newText`), so the app's Myers engine computes the alignment.
/// Encoded lines start a few rows before the first change and stop at
/// [kAiEditHunkMaxEncodedLines]; the badges still count the whole file.
AiEditHunk? acpEditHunkFromDiffs(List<ToolDiffSnapshot> diffs) {
  if (diffs.isEmpty) return null;
  final diff = diffs.first;
  final path = diff.path.trim();
  if (path.isEmpty) return null;

  final oldText = diff.oldText;
  if (oldText == null) {
    final total = countSplitLines(diff.newText);
    final kept = takeSplitLines(diff.newText, kAiEditHunkMaxEncodedLines);
    if (kept.isEmpty) return null;
    return AiEditHunk(
      path: path,
      lines: [
        for (var i = 0; i < kept.length; i++)
          AiEditLine(
            kind: AiEditLineKind.add,
            text: kept[i],
            lineNumber: i + 1,
          ),
      ],
      addedCount: total,
      removedCount: 0,
      startLine: 1,
    );
  }

  final rows = computeLineDiff(oldText, diff.newText).rows;
  final firstChange = rows.indexWhere((row) => row.kind != DiffRowKind.equal);
  if (firstChange < 0) return null;

  var start = firstChange - _acpDiffContextLines;
  if (start < 0) start = 0;
  var end = start + kAiEditHunkMaxEncodedLines;
  if (end > rows.length) end = rows.length;

  var added = 0;
  var removed = 0;
  for (final row in rows) {
    switch (row.kind) {
      case DiffRowKind.equal:
        break;
      case DiffRowKind.insert:
        added++;
      case DiffRowKind.delete:
        removed++;
      case DiffRowKind.modify:
        added++;
        removed++;
    }
  }

  final lines = <AiEditLine>[];
  for (final row in rows.sublist(start, end)) {
    switch (row.kind) {
      case DiffRowKind.equal:
        lines.add(
          AiEditLine(
            kind: AiEditLineKind.context,
            text: row.leftText ?? '',
            lineNumber: row.leftLineNo,
          ),
        );
      case DiffRowKind.insert:
        lines.add(
          AiEditLine(
            kind: AiEditLineKind.add,
            text: row.rightText ?? '',
            lineNumber: row.rightLineNo,
          ),
        );
      case DiffRowKind.delete:
        lines.add(
          AiEditLine(
            kind: AiEditLineKind.remove,
            text: row.leftText ?? '',
            lineNumber: row.leftLineNo,
          ),
        );
      case DiffRowKind.modify:
        lines.add(
          AiEditLine(
            kind: AiEditLineKind.remove,
            text: row.leftText ?? '',
            lineNumber: row.leftLineNo,
          ),
        );
        lines.add(
          AiEditLine(
            kind: AiEditLineKind.add,
            text: row.rightText ?? '',
            lineNumber: row.rightLineNo,
          ),
        );
    }
  }

  return AiEditHunk(
    path: path,
    lines: lines,
    addedCount: added,
    removedCount: removed,
    startLine: rows[start].leftLineNo ?? rows[start].rightLineNo,
  );
}
```

- [ ] **Step 4: 运行测试确认通过**

Run: `cd client && dart run tool/run_tests.dart test/services/acp/acp_edit_hunk_test.dart`
Expected: PASS（4 个用例）。

- [ ] **Step 5: 给 `AiToolCallPart` 加 `editHunk`**

在 `client/packages/ai_message_core/lib/src/message.dart` 中：

构造函数加 `this.editHunk,`；字段区加：

```dart
  /// Edit card derived from an ACP `ToolCallContent::Diff`.
  ///
  /// Null for tools that do not report a file replacement; the UI then falls
  /// back to the flattened result text.
  final AiEditHunk? editHunk;
```

`copyWith` 参数加 `AiEditHunk? editHunk,`，构造调用加 `editHunk: editHunk ?? this.editHunk,`。

- [ ] **Step 6: 内容指纹与 cheap-equal 纳入 `editHunk`**

在 `message_content_identity.dart` 的 `AiToolCallPart(...)` 模式里加 `:final editHunk,`，并把整个 digest 表达式替换为：

```dart
    AiToolCallPart(
      :final toolCallId,
      :final toolName,
      :final args,
      :final argsText,
      :final status,
      :final isError,
      :final result,
      :final editHunk,
    ) =>
      'c:$toolCallId:$toolName:${_payloadDigest(argsText)}:${_argsDigest(args)}:'
          '${status.name}:$isError:${_payloadDigest(_toolResultText(result))}:'
          '${editHunk?.path}:${editHunk?.addedCount}:'
          '${editHunk?.removedCount}:${editHunk?.startLine}',
```

在 `_toolCallsCheapEqual` 的提前返回条件之后加：

```dart
  final aHunk = a.editHunk;
  final bHunk = b.editHunk;
  if ((aHunk == null) != (bHunk == null)) return false;
  if (aHunk != null &&
      bHunk != null &&
      (aHunk.path != bHunk.path ||
          aHunk.addedCount != bHunk.addedCount ||
          aHunk.removedCount != bHunk.removedCount ||
          aHunk.startLine != bHunk.startLine)) {
    return false;
  }
```

- [ ] **Step 7: 给 `AcpToolCallUpdate` 加 `diffs`**

在 `client/lib/services/acp/acp_session.dart` 的 `AcpToolCallUpdate` 之前加：

```dart
/// One file replacement reported by an ACP tool call.
final class AcpToolDiff {
  const AcpToolDiff({
    required this.path,
    required this.newText,
    this.oldText,
  });

  final String path;
  final String newText;
  final String? oldText;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AcpToolDiff &&
          path == other.path &&
          newText == other.newText &&
          oldText == other.oldText;

  @override
  int get hashCode => Object.hash(path, newText, oldText);
}
```

`AcpToolCallUpdate` 构造函数加 `this.diffs = const [],`，字段区加：

```dart
  /// File replacements in wire order; empty on status-only patches.
  final List<AcpToolDiff> diffs;
```

`==` 追加 `&& _sameDiffs(diffs, other.diffs)`，`hashCode` 追加 `Object.hashAll(diffs)`，并在类内加：

```dart
  static bool _sameDiffs(List<AcpToolDiff> a, List<AcpToolDiff> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
```

- [ ] **Step 8: runtime 映射 diffs**

在 `package_acp_session_runtime.dart` 的 `_toolUpdate` 返回值中加：

```dart
    diffs: [
      for (final diff in tool.diffs)
        AcpToolDiff(
          path: diff.path,
          newText: diff.newText,
          oldText: diff.oldText,
        ),
    ],
```

在 `ToolCompleted` 分支的 `AcpToolCallUpdate(...)` 中加：

```dart
        diffs: [
          for (final diff in snapshot?.diffs ?? const <ToolDiffSnapshot>[])
            AcpToolDiff(
              path: diff.path,
              newText: diff.newText,
              oldText: diff.oldText,
            ),
        ],
```

- [ ] **Step 9: cubit 写入 editHunk**

在 `acp_chat_runtime_cubit.dart` 顶部加 `import '../../../services/acp/acp_edit_hunk.dart';`（与同目录的 `acp_model_ref.dart` 等导入放在一起）。

`_applyToolCall` 的已匹配分支 `part.copyWith(...)` 中加：

```dart
            editHunk: update.diffs.isEmpty
                ? null
                : acpEditHunkFromDiffs(update.diffs),
```

两个新建 `AiToolCallPart(...)` 的分支中加：

```dart
        editHunk: acpEditHunkFromDiffs(update.diffs),
```

- [ ] **Step 10: 追加 cubit 测试**

在 `client/test/cubits/chat/acp/acp_chat_runtime_cubit_test.dart` 中，仿照 `cancelTurn marks running tool calls as cancelled` 的骨架追加：

```dart
test('ACP tool diffs become an edit hunk on the tool part', () async {
  final cubit = bootCubit();
  await cubit.start(
    executable: 'gemini',
    sessionToolDir: '/tmp/tool',
    workingDirectory: '/w',
  );
  expect(cubit.sendPrompt('hello'), isTrue);
  runtime.emit(
    const AcpToolCallUpdate(
      toolCallId: 't1',
      title: 'Edit a.txt',
      status: AcpToolCallStatus.completed,
      result: 'done',
      diffs: [
        AcpToolDiff(
          path: '/w/a.txt',
          oldText: 'one\ntwo',
          newText: 'one\nTWO',
        ),
      ],
    ),
  );
  await pumpEventQueue();

  final part = cubit.state.messages.last.parts.last as AiToolCallPart;
  expect(part.editHunk?.path, '/w/a.txt');
  expect(
    part.editHunk?.lines
        .where((line) => line.kind == AiEditLineKind.add)
        .single
        .text,
    'TWO',
  );
  await cubit.close();
});
```

- [ ] **Step 11: 运行两个测试文件**

Run: `cd client && dart run tool/run_tests.dart test/services/acp/acp_edit_hunk_test.dart test/cubits/chat/acp/acp_chat_runtime_cubit_test.dart`
Expected: 全部 PASS。

- [ ] **Step 12: 提交**

```bash
git add client/lib/services/acp/acp_edit_hunk.dart \
  client/lib/services/acp/acp_session.dart \
  client/lib/services/acp/package_acp_session_runtime.dart \
  client/lib/cubits/session/acp/acp_chat_runtime_cubit.dart \
  client/packages/ai_message_core/lib/src/message.dart \
  client/packages/ai_message_core/lib/src/message_content_identity.dart \
  client/test/services/acp/acp_edit_hunk_test.dart \
  client/test/cubits/chat/acp/acp_chat_runtime_cubit_test.dart
git commit -m "feat(acp): turn tool-call diffs into an edit hunk on the tool part"
```

---

### Task 3: resolver 优先使用 part 上的 hunk

**Files:**
- Modify: `client/packages/teampilot-common/lib/src/ai_history/tool_call_resolvers.dart:21-35`
- Test: `client/packages/teampilot-common/test/tool_call_resolvers_test.dart`（新建）

**Interfaces:**
- Consumes: `AiToolCallPart.editHunk`（Task 2）。
- Produces: 无新公开 API；行为变化：`ConfigurableAiEditToolTargetResolver.resolve` 对带 `editHunk` 的 part 直接返回目标。

- [ ] **Step 1: 写失败测试**

新建 `client/packages/teampilot-common/test/tool_call_resolvers_test.dart`：

```dart
import 'package:ai_message_core/ai_message_core.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'package:test/test.dart';

void main() {
  test('a part-carried edit hunk wins over tool-arg codecs', () {
    const hunk = AiEditHunk(
      path: '/w/a.txt',
      lines: [
        AiEditLine(kind: AiEditLineKind.add, text: 'x', lineNumber: 1),
      ],
      addedCount: 1,
      removedCount: 0,
      startLine: 1,
    );
    const resolver = ConfigurableAiEditToolTargetResolver(codecs: []);

    final target = resolver.resolve(
      const AiToolCallPart(
        toolCallId: 't1',
        toolName: 'edit',
        editHunk: hunk,
      ),
    );

    expect(target?.hunk, same(hunk));
  });
}
```

- [ ] **Step 2: 运行确认失败**

Run: `cd client && dart run tool/run_tests.dart --package packages/teampilot-common test/tool_call_resolvers_test.dart`
Expected: 断言失败（resolver 返回 null）。

- [ ] **Step 3: resolver 读取 `editHunk`**

在 `ConfigurableAiEditToolTargetResolver.resolve` 的最前面加：

```dart
    final direct = part.editHunk;
    if (direct != null) return AiEditToolTarget(hunk: direct);
```

- [ ] **Step 4: 运行确认通过**

Run: `cd client && dart run tool/run_tests.dart --package packages/teampilot-common test/tool_call_resolvers_test.dart`
Expected: PASS。

- [ ] **Step 5: 提交**

```bash
git add client/packages/teampilot-common/lib/src/ai_history/tool_call_resolvers.dart \
  client/packages/teampilot-common/test/tool_call_resolvers_test.dart
git commit -m "feat(chat): prefer an ACP-provided edit hunk in the edit resolver"
```

---

### Task 4: transcript 持久化 editHunk

**Files:**
- Modify: `client/lib/services/acp/acp_chat_transcript_replay.dart:604-624,706-720`
- Test: `client/test/services/acp/acp_chat_transcript_replay_test.dart`（追加）

**Interfaces:**
- Consumes: `AiToolCallPart.editHunk`（Task 2）。
- Produces: transcript JSON 的 tool part 新增可选键 `editHunk`：
  `{path, added, removed, startLine?, lines: [{kind, text, line?}]}`。

- [ ] **Step 1: 写失败测试**

在 `acp_chat_transcript_replay_test.dart` 中追加一个 round-trip 测试：

```dart
test('tool edit hunks survive a transcript round-trip', () async {
  final fs = InMemoryFilesystem();
  const path = '/tp/acp-transcript.jsonl';
  final writer = AcpChatTranscriptWriter(fs: fs, path: path);
  const hunk = AiEditHunk(
    path: '/w/a.txt',
    lines: [
      AiEditLine(kind: AiEditLineKind.context, text: 'one', lineNumber: 1),
      AiEditLine(kind: AiEditLineKind.remove, text: 'two', lineNumber: 2),
      AiEditLine(kind: AiEditLineKind.add, text: 'TWO', lineNumber: 2),
    ],
    addedCount: 1,
    removedCount: 1,
    startLine: 1,
  );

  await writer.saveMessages([
    const AiMessage(
      id: 'acp-a-1',
      role: AiRole.assistant,
      parts: [
        AiToolCallPart(toolCallId: 't1', toolName: 'edit', editHunk: hunk),
      ],
    ),
  ]);

  final loaded = await writer.loadMessages();
  final part = loaded.single.parts.single as AiToolCallPart;

  expect(part.editHunk?.path, '/w/a.txt');
  expect(part.editHunk?.addedCount, 1);
  expect(part.editHunk?.removedCount, 1);
  expect(part.editHunk?.startLine, 1);
  expect(part.editHunk?.lines.map((line) => line.text), ['one', 'two', 'TWO']);
});
```

> `AiMessage` 的 `createdAt` 有默认值（现有测试直接 `AiMessage(id: …, role: …, parts: …)`），所以上面的 `const` 构造成立。

- [ ] **Step 2: 运行确认失败**

Run: `cd client && dart run tool/run_tests.dart test/services/acp/acp_chat_transcript_replay_test.dart`
Expected: FAIL，`editHunk` 为 null。

- [ ] **Step 3: 编码 hunk**

在 `_encodePart` 的 `case AiToolCallPart():` 返回 map 中加：

```dart
        if (part.editHunk != null) 'editHunk': _encodeHunk(part.editHunk!),
```

并在 `_encodePart` 之后加：

```dart
Map<String, Object?> _encodeHunk(AiEditHunk hunk) => {
  'path': hunk.path,
  'added': hunk.addedCount,
  'removed': hunk.removedCount,
  if (hunk.startLine != null) 'startLine': hunk.startLine,
  'lines': [
    for (final line in hunk.lines)
      {
        'kind': line.kind.name,
        'text': line.text,
        if (line.lineNumber != null) 'line': line.lineNumber,
      },
  ],
};
```

- [ ] **Step 4: 解码 hunk**

在 `_decodePart` 的 `case 'tool':` 返回 `AiToolCallPart(...)` 中加：

```dart
        editHunk: _decodeHunk(entry['editHunk']),
```

并在 `_decodePart` 之后加：

```dart
AiEditHunk? _decodeHunk(Object? raw) {
  if (raw is! Map) return null;
  final path = raw['path'];
  if (path is! String || path.isEmpty) return null;
  final rawLines = raw['lines'];
  if (rawLines is! List) return null;
  final lines = <AiEditLine>[];
  for (final item in rawLines) {
    if (item is! Map) continue;
    final text = item['text'];
    if (text is! String) continue;
    lines.add(
      AiEditLine(
        kind: _editLineKind(item['kind']),
        text: text,
        lineNumber: item['line'] is int ? item['line'] as int : null,
      ),
    );
  }
  if (lines.isEmpty) return null;
  return AiEditHunk(
    path: path,
    lines: lines,
    addedCount: raw['added'] is int ? raw['added'] as int : 0,
    removedCount: raw['removed'] is int ? raw['removed'] as int : 0,
    startLine: raw['startLine'] is int ? raw['startLine'] as int : null,
  );
}

AiEditLineKind _editLineKind(Object? raw) => switch (raw) {
  'add' => AiEditLineKind.add,
  'remove' => AiEditLineKind.remove,
  _ => AiEditLineKind.context,
};
```

- [ ] **Step 5: 运行确认通过**

Run: `cd client && dart run tool/run_tests.dart test/services/acp/acp_chat_transcript_replay_test.dart`
Expected: PASS。

- [ ] **Step 6: 提交**

```bash
git add client/lib/services/acp/acp_chat_transcript_replay.dart \
  client/test/services/acp/acp_chat_transcript_replay_test.dart
git commit -m "feat(acp): persist tool edit hunks in the chat transcript"
```

---

### Task 5: 不支持的 ACP 版本以可读错误失败

**Files:**
- Create: `client/packages/teampilot-agent-acp/lib/src/acp_protocol_version.dart`
- Modify: `client/packages/teampilot-agent-acp/lib/teampilot_agent_acp.dart:1-6`
- Modify: `client/packages/teampilot-agent-acp/lib/src/acp_protocol_driver.dart:124-135`
- Test: `client/packages/teampilot-agent-acp/test/acp_protocol_driver_handshake_test.dart`（追加）

**Interfaces:**
- Produces: `final class AcpUnsupportedProtocolVersion implements Exception`，字段 `Object? version`，`toString()` 为
  `ACP protocol version <version> is not supported (client speaks 1)`。

- [ ] **Step 1: 写失败测试**

在 `acp_protocol_driver_handshake_test.dart` 末尾追加：

```dart
test('a v2 initialize response fails with a readable version error', () async {
  final agent = MockAgent();
  agent.connection.onRequest(
    'initialize',
    (params) async => {'protocolVersion': 2},
  );
  final channel = PairByteChannel(agent.clientTransport);

  await expectLater(
    AcpProtocolDriver(
      const AcpProtocolConfig(sessionCwd: '/work'),
    ).attach(channel, _context()),
    throwsA(
      isA<AcpUnsupportedProtocolVersion>().having(
        (error) => error.version,
        'version',
        2,
      ),
    ),
  );

  await agent.close();
});
```

- [ ] **Step 2: 运行确认失败**

Run: `cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-acp test/acp_protocol_driver_handshake_test.dart`
Expected: 编译失败，`AcpUnsupportedProtocolVersion` 未定义。

- [ ] **Step 3: 新建异常类型**

`client/packages/teampilot-agent-acp/lib/src/acp_protocol_version.dart`：

```dart
/// The agent answered `initialize` with an ACP version this client cannot speak.
///
/// ACP requires the client to close the connection when the agent selects an
/// unsupported version. Carrying the raw value keeps the failure diagnosable
/// instead of surfacing a schema `FormatException`.
final class AcpUnsupportedProtocolVersion implements Exception {
  const AcpUnsupportedProtocolVersion(this.version);

  final Object? version;

  @override
  String toString() =>
      'ACP protocol version $version is not supported (client speaks 1)';
}
```

在 `teampilot_agent_acp.dart` 加：

```dart
export 'src/acp_protocol_version.dart';
```

- [ ] **Step 4: 握手时校验版本**

在 `acp_protocol_driver.dart` 顶部加 `import 'acp_protocol_version.dart';`，然后把 `InitializeRequest` 的 `mapResult` 改为：

```dart
          mapResult: (result) {
            final json = acpd.asJsonObject(result);
            final version = json['protocolVersion'];
            if (version != 1) {
              throw AcpUnsupportedProtocolVersion(version);
            }
            return acpd.InitializeResponse.fromJson(json);
          },
```

- [ ] **Step 5: 运行确认通过**

Run: `cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-acp test/acp_protocol_driver_handshake_test.dart`
Expected: PASS。

- [ ] **Step 6: 提交**

```bash
git add client/packages/teampilot-agent-acp/lib/src/acp_protocol_version.dart \
  client/packages/teampilot-agent-acp/lib/teampilot_agent_acp.dart \
  client/packages/teampilot-agent-acp/lib/src/acp_protocol_driver.dart \
  client/packages/teampilot-agent-acp/test/acp_protocol_driver_handshake_test.dart
git commit -m "fix(acp): fail initialize with a readable unsupported-version error"
```

---

## 交付前验证

- [ ] `cd client && flutter analyze`：无 error / warning（仓库既有的 deprecation info 不算）。
- [ ] `cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-acp`
- [ ] `cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-contracts`
- [ ] `cd client && dart run tool/run_tests.dart --package packages/teampilot-common`
- [ ] `cd client && dart run tool/run_tests.dart --package packages/ai_message_core`
- [ ] `cd client && dart run tool/run_tests.dart test/services/acp/ test/cubits/chat/acp/`
- [ ] `cd client && dart run tool/run_tests.dart`（全量，后台；跨层改动交付前跑一次）
- [ ] 手工回归：让一个会发 `ToolCallContent::Diff` 的适配器（如 claude-agent-acp）编辑一个文件，确认聊天里出现可展开的 diff 卡片而不是整份文件正文；重启会话后卡片仍在。

## Self-Review

- **Spec coverage:** P0-1（结构化 diff）由 Task 1–4 覆盖；P0-3（v2 握手）由 Task 5 覆盖。P0-2（图片 prompt）与 P1/P2 明确列在“后续计划”，不在本计划内。
- **Placeholder scan:** 每个代码步骤都给了可粘贴的实现；transcript round-trip 测试直接使用现有的 `AcpChatTranscriptWriter(fs:, path:)` 与 `saveMessages/loadMessages`，不引入新辅助。
- **Type consistency:** `ToolDiffSnapshot`（contracts）→ `AcpToolDiff`（app）→ `AiEditHunk`（ai_message_core）三处命名一致；`acpEditHunkFromDiffs` 在 Task 2 定义、Task 2 Step 9 使用；`editHunk` 字段在 Task 2 定义、Task 3/4 消费。

## 后续计划（不在本计划内）

按优先级另开计划，每份独立可交付：

1. **Prompt 图片附件**：`SeatSubmission` 增加附件内容（或新增 `content` 字段），`AcpSeatChannel.submit` 按 `agentCapabilities.promptCapabilities.image` 发 `ImageContent`（base64）；compose 的图片 token 在提交时解析成字节。涉及 kernel 请求类型，需先确认 `PromptRequest` 的传递链。
2. **通用 config options + mode 切换**：把 `ConfigOptionSnapshot`（select/boolean）接到 composer 的能力栏，新增 `session/set_config_option` 与 `session/set_mode` 调用；消费现有 `CurrentModeUpdated`。
3. **Elicitation**：acpd 增加 `elicitation/create`（form schema + URL），seat 走现有 interaction 通道，UI 复用 ask-user 卡片。
4. **Terminal 能力**：`terminal: true` + `terminal/create|output|wait_for_exit|kill|release`，映射到 TeamPilot 终端面板（SSH 下映射远端终端）。
5. **Terminal auth / notices / `$/cancel_request`**：认证方式选择、`session/notice` 渲染、按请求取消。
6. **ACP v2**：状态快照式会话同步；先做版本协商与能力探测，再决定是否迁移。

## 本计划完成后的复审遗留（phase 2）

全分支复审（`b672d2134..0bc575681`，修复波 `7423f8746`）判定可合并；以下为判定为「可接受、phase 2 处理」的项，按影响排序：

1. ~~**性能**~~：已按 diffs 签名缓存 hunk（状态补丁不再重算，`2cc81f621`）、给 `computeLineDiff` 加 `inlineEdits: false` 的只算行路径（`2cc81f621`）；大 diff（old+new 合计 ≥32 KB）改为 `runCompute` 到 worker isolate，卡片先出、算完回填，重复状态补丁复用进行中的计算、被新 diff 取代的结果直接丢弃（`13a55685a`）。小 diff 与 history replay 仍在 UI isolate 内联（replay 本身就是阻塞重建，isolate 往返反而更贵）。
2. ~~**事件日志重复存文本**~~：已修（`e5a8600bc`），`_toolTextOnly` 不再把 diff 的新文本拷进 `outputText`。
3. ~~**多文件 diff**~~：已修（`8e4bfd1f3`）。每个 `ToolCallContent::Diff` 生成独立 hunk（`AiToolCallPart.editHunks`），卡片头部最多列三个文件名并汇总增删，展开后按文件堆叠；单文件仍是原样。transcript 持久化列表，旧记录回退到单个 `editHunk`。
4. ~~**hunk 窗口**~~：封顶按输出行（`ae8aaaccd`），尾部上下文也止于改动后 3 行（`30d87597b`）。
5. ~~**版本错误仅入日志**~~：已修（`1d305d972`），新增 `AcpChatErrorKind.unsupportedProtocolVersion` + l10n 文案，用户看到「请更新 TeamPilot」。
6. **小项**：Task 3 测试未真正覆盖「竞争 codec」；Task 4 round-trip 未断言 `kind`/`lineNumber`，也无畸形 `editHunk` 降级测试。~~Task 5 守卫硬编码 `1`~~：已改为 `_config.protocolVersion`（`1010b501e`）。


## Zed 对照：还没做的能力

对照 `zed` 的 `crates/acp_thread` + `crates/agent_ui` 逐项比对后的剩余项（不含本计划已完成的部分）：

1. ~~**Session modes**~~：已修。`session/new|load|resume` 的 `modes` 进入 channel，`current_mode_update` 刷新当前 id，`session/set_mode` 由 compose 的模式行（「更多选项」菜单，早期版本曾是输入框旁的 chip）调用；少于两个模式时该行隐藏。**与安全模式去重**：Claude 等 agent 把权限模式（Always Ask / Accept Edits / Bypass …）直接当 session modes 暴露，和 TeamPilot 的 `LaunchSecurityPolicy` 语义重叠。现在有 ≥2 个 mode 时会话内隐藏「安全模式」子菜单（`showAcpSecurityControl`），并让客户端权限 gate 停止自动放行非 host 请求（`setDeferToAgentModes`），mode 成为唯一权威；单 mode 或无 modes 的 agent 仍由安全模式控制（启动 flag + 自动放行）。
2. ~~**工具调用的 `kind` + `locations`**~~：已修。`ToolCallSnapshot` 新增 `kind`（`ToolCallKind`，未知值降级 `other`）与 `locations`，journal codec 往返、状态补丁保留上一份、显式空列表清空；`AcpToolCallUpdate` / `AiToolCallPart` 透传到卡片。mapper 没认出的工具按 `kind` 兜底分类（read/search→read、edit/delete/move→edit、execute→command、fetch→search），卡片用第一个 location 渲染「打开 basename L42」。多 location 目前只展示第一个。
3. **生成中排队 + Steer**：排队已实现（`0cf5f0eef`，2026-10-28）——`isMemberWorking` 读 ACP cubit 的 `inTurn`，生成中提交进 `followUpQueue`，队列条可编辑/删除/上移/暂停，回合结束由 drainer 投递到 `sendPrompt`，消息不会丢。**剩下的只有 Steer**：把队列里的一条立刻送进正在跑的回合。ACP v1 没有 mid-turn 注入帧（只有 `session/prompt` / `session/cancel`），所以只能 (a) 保持排队（现状），(b) cancel + 合并文本重发（打断当前回合），或 (c) 等 agent 提供注入通道。Zed 的 Steer 走它自己的 agent API，不是 ACP 能力。
4. ~~**model 之外的 config options**~~：已修。`AcpSeatChannel` 新增 `setConfigOption` / `setBooleanConfigOption`（走 `session/set_config_option` 的 `value_id` / `boolean` 两种请求）；`PackageAcpSessionRuntime` 实现 `AcpConfigOptionApi`，把 `ConfigOptionsUpdated` 里除 model selector 以外的选项映射成 `AcpConfigOption`（select 需至少两个 choice，boolean 原样），并新增 `AcpConfigOptionsUpdate` 事件。cubit 的 `configOptions` 随 start/update/set 刷新；composer 在 mode chip 之后按选项逐个渲染 chip（`session_config_menu.dart`，标签为「选项名: 当前值」），失败时 toast `acp.configSwitchFailed`。单 choice 的 select 不渲染。
5. **认证方式选择**：`acp_protocol_driver.dart` 只按 agent 配置的单个 method id 调 `authenticate`，id 不在 `authMethods` 里就静默跳过；terminal 类型的登录方式不支持。Zed 列出全部 method 并支持「起终端跑登录命令」。
6. **客户端 fs / terminal 能力**：我们 `initialize` 里 `fs` 和 `terminal` 都是 false，Zed 都实现并声明 true。注意 TeamPilot 的 SSH 场景下客户端文件系统与 agent 所在主机不一致，只能在本地执行时声明。
7. ~~**landing 上的真实模式（静态模式表）**~~：已修。`AcpModeCatalogCapability`（`teampilot-agent-api` 的 `acp_capability.dart`）让 agent 包声明 `AcpModeDescriptor{id, nameKey, descriptionKey?, requiresFullAccess}`；Claude 按 `claude-agent-acp` 0.90 的 `buildAvailableModes` 声明 `default / acceptEdits / plan / auto / bypassPermissions`（最后一个 `requiresFullAccess`，因为适配器只在带 bypass flag 时列出它，而该 flag 正是 fullAccess 策略传的），文案在 `claude_{en,zh}.i18n.json`。landing 侧 `landingAcpModes()` 取声明表并按策略过滤；模式控件做成「更多选项」菜单里的一行（`_landingModeMenuRow`），不再在输入框旁渲染 chip——探针未返回时用声明表做预览，返回后改用 agent 上报的 `modes.availableModes`（id 用包里的名字 / 提示 / `requiresFullAccess` 门控，未知 id 原样保留），从而与 CodeBuddy 的 config option 路径统一到同一个探针。选中值写进 `LandingLaunchContext.acpMode` → `LandingPrefs` → `SimpleLaunchIdentity.acpMode` → `AppSession.acpMode` → `acp_runtime_attach` → `AcpChatRuntimeCubit.sessionMode`。会话打开后、第一条 prompt 之前 `_applySessionMode()` 照 `_applyLaunchModel()` 的规则补一次 `set_mode`：`availableModes` 里没有就丢弃并保留 agent 自己的选择；每次 cubit 只跑一次；重连/恢复也会重新对齐（见下方「会话选择持久化」）。会话打开后模式行自动换成 `availableModes` 的真实文案。启动参数这条路仍然走不通（`ClaudePermissionLaunch` 只支持 fullAccess，其他 policy 直接抛），所以只能走 `set_mode`。
8. ~~**landing 上配置 session config options**~~：已修。ACP 的 `configOptions` 只出现在 `session/new` 响应里，所以 landing 原来对 Deep Thinking / Context / Sandbox 一律不可见。CodeBuddy 本来就有一次 `initialize` + `session/new` 的探针（取账号模型目录，内存 + 磁盘缓存 6 小时，stale-while-revalidate），现在把同一个响应里的 `configOptions` 一起解析进缓存（`CodebuddyConfigOptionSnapshot`，只留 boolean 和 ≥2 选项的 select），旧缓存条目读到的是 `null`（未知）而不是空列表。新增 `AcpConfigOptionCatalogCapability`,由 CodeBuddy 的 provider capability 返回缓存描述符；landing 用与 in-session 同一套 `buildAcpConfigSubmenu` 渲染，选中值随草稿持久化（`landing.acpConfig` → `SimpleLaunchIdentity` → `AppSession` → `attach`），会话打开后 `_applySessionConfig()` 在模型切换之后、首条 prompt 之前逐项 `session/set_config_option`，agent 没声明的 id / 值直接丢弃。缓存为空时每个 `cli|provider` 触发一次探针，下次 rebuild 出现。

   落地后的分组与替换：推理强度 / 上下文窗口 / 安全模式是同一块"会话选项"，`ComposeMoreOptions.securityContinuesMenus` 让工具栏追加的安全模式子菜单不再单独加分隔线；探针未返回时保留这三项，并在菜单**最底部**（安全模式之后，`ComposeMoreOptions.trailingMenus`）追加一行可点的「加载会话选项」（`acp.configLoad`，与模型菜单的刷新行同款：空闲时右侧是刷新图标，探针运行时换成 spinner 且禁用，`closeOnTap: false`）。这一行也是失败后的重试入口：agent 未登录或握手失败时不再显示无限 spinner，点一下会强制重跑探针。探针返回后，agent 声明的选项**整体替换**这块，应用自有的 effort / 上下文行全部让位，加载行保留在末尾作为刷新入口；若声明里含 ACP 保留类别 `mode`，则该行接管权限控制，静态模式预览行和两值安全模式子菜单一起隐藏（同一个设置只留一个控件）。

   `mode` 的控件与传输是分开的：一旦 agent 上报 `sessionModeState`（CodeBuddy 报 7 个模式），runtime 的 `configOptions` 就会丢掉 `mode` 这个副本（`package_acp_session_runtime.dart`），所以 `set_config_option(mode)` 必然被当成 not advertised 丢掉。landing 的 `mode` 行只负责选，值存进 `_selectedAcpMode`，由 `LandingLaunchContext.acpMode` 走 `session/set_mode`（`_applySessionMode`）；`_launchAcpConfig` 显式排除 mode id。in-session 侧同一规则：`acpConfigOptions` 非空时不再渲染应用自有的 effort / 上下文行，mode 只由「更多选项」里的模式行控制（`showAcpSecurityControl` 在 ≥2 个模式时隐藏安全模式子菜单）。

   包级默认值：`AcpConfigOptionDescriptor.defaultValue` 由 agent 包声明（按 ACP 保留类别匹配，不写在公共代码里）。CodeBuddy 目前给 `mode` → `bypassPermissions`、`thought_level` → `high`，且只在对应 choice 仍存在时才给。`AcpPreferenceDefaultsCapability` 的覆盖面（只影响「没有存量选择」的 seat，显式选过的一律优先）：Claude 与 Qoder / Qoder-CN 给 `mode` → `bypassPermissions`（三者的 ACP 适配器都上报同一套 camelCase 权限模式，默认是 `default` = 每次都问；Claude 另给 `thought_level` → `high`，因为它把 effort 作为 `thought_level` config option 上报，模型不支持该档位时会被丢弃）；Qoder / Qoder-CN 同时补齐 `AcpModeCatalogCapability`（`default / acceptEdits / auto / dontAsk / bypassPermissions`，只有最后一个 `requiresFullAccess`），landing 打开会话前就能选模式，文案在 `qoder_{en,zh}.i18n.json`；Doubao 由自带适配器读 `TEAMILOT_ACP_APPROVAL` 自行落到 `always_allow`，不需要这张表；Grok 实测 `session/new` 不返回 `modes`（权限模式是 `grok agent stdio --permission-mode/--always-approve` 启动参数，ACP 会话里由客户端的 `AcpSeatChannel` 按 `LaunchSecurityPolicy` 应答权限请求），所以不声明模式表、也不设默认，落地的安全控制仍走两值 `acpPermission`；Grok 的模型来自带登录态的 `session/new` 的 `models.availableModels`（`GrokModelsService` 用 authority 的 lease 生成一个临时 external-auth shim 写进隔离 `GROK_HOME`，探针走 `authenticate(grok.com)` 后读取；`grok agent stdio` 不接受 headless 那种 access-only `auth.json`），缓存模型名、上下文窗口、每模型 reasoning 档位和 `reasoning_effort` 等 config option，通过 `RefreshableProviderModelCapability` + `AcpConfigOptionCatalogCapability` 供 landing 与各模型选择器读取；Antigravity 给 `mode` → `yolo` 并声明 1.4.3 实测的 `default / auto_edit / yolo`；opencode 只把 `build/plan` 作为 `mode` config option 上报，保持自己的 `build` 默认；Cursor 的 ACP 模式是 `agent/plan/ask`，没有 bypass 变体，保持 `agent` 默认；opencode / Cursor 都自带 `mode` config option（含名称），所以不声明模式表、也不设默认，落地时直接读 agent 的描述符；其余 agent 不上报模式，安全模式两值菜单照旧由 `acpPermission` 控制。`test/services/host/acp_mode_catalog_defaults_test.dart` 把「有模式表就必须声明默认模式、默认模式必须是 `requiresFullAccess` 的那条、`ask` 下必须被抑制」固化成了不变量。landing 的 `acpConfigOptionFromDescriptor` 用 `pendingValue ?? visibleAcpDefaultValue(...) ?? currentValue` 决定选中项；`_launchAcpConfig` 用 `{defaults..., picks...}` 组装下发值（mode 除外），`_launchAcpMode` 用 `_selectedAcpMode ?? mode.defaultValue` 组装 `set_mode`，模式行也优先显示同一份包默认值，所以新会话不用打开菜单也从这个默认值起步；操作者显式选过的值优先。`visibleAcpDefaultValue` 是 landing 与 attach 共用的一条规则：`acpPermission == ask` 时不下发 `mode` 默认值（菜单同时改为显示 agent 自己的当前模式），避免把明确要求「每次都问」的启动静默变成 bypass；其他类别（如 `thought_level`）的默认值不受影响。choice 的描述不再塞进行内 `trailingSubtitle`（会把菜单撑到屏幕边），改成 hover tooltip。

   通用探针驱动（取代逐 agent 静态声明）：`teampilot-agent-api` 新增 `runAcpSessionProbe`（`acp_session_probe.dart`），只做 `initialize` → 可选 `authenticate` → `session/new`，不发 prompt、不花 token，把响应里的 `configOptions` / `modes` 原样解析出来（`parseAcpConfigOptions`：boolean 与 ≥2 choice 的 select，分组的 choice 展平）；进程起不来、鉴权失败或超时一律返回 `null`（未知），不写缓存。客户端 `AcpConfigOptionProbeService`（`lib/services/acp/`）按 `cli|provider` 调度，内存 + 磁盘缓存 6 小时，空结果也算新鲜（避免无选项的 agent 每次进 landing 都拉起进程），`isProbing` 驱动加载行。argv / env 默认取 `launchArgCandidates().first` 与 `buildEnvironment()` 指向一次性 home；需要不同握手入口的 agent 在同一个 capability 对象上额外实现可选的 `AcpProbeCapability`（`probeArgv` / `probeEnvironment`）。CodeBuddy 已经为模型目录跑同一套握手，仍由 `AcpConfigOptionCatalogCapability` 直接给出那次结果，避免第二次拉起进程。

   会话选择持久化（restore 不再回到 agent 默认值）：`AcpSessionSelection`（`mode` + `config`）是每个 seat 的耐久状态，落在 `AppSession.acpMode/acpConfig`（个人）或 `SessionMemberBinding.acpMode/acpConfig`（团队成员）。`AcpChatRuntimeCubit` 的 `setMode` / `setConfigOption` / `setBooleanConfigOption` 成功后把 runtime 实际接受的全量快照（排除 `model` 类别，模型有自己的字段）通过 `AcpSelectionPersister` 写回：`SessionPersistenceWriter.persistAcpSelection` → `SessionRepository.updateAcpSelection` → 仓库行 + tab 缓存 + cubit 快照一起更新。attach 时**不再**用 `launchState` 门控：每次重连/恢复都把行里的选择传给 cubit，`_applySessionConfig` / `_applySessionMode` 在 `session/new|load` 之后、首条 prompt 之前对齐 agent（`session/load` 切换分支后同样重新对齐）。取值优先级：行里存的有效值 → 包默认值（`AcpPreferenceDefaultsCapability`，按 ACP 保留类别给出，如 CodeBuddy 的 `mode=bypassPermissions`、`thought_level=high`）→ agent 自己的当前值；agent 不再提供的值直接丢弃。行里持久化的 `acpPermission == ask` 会抑制 `mode` 这一条默认值（其余默认值照常），避免把明确要求"每次都问"的旧会话静默升级成 bypass。对齐完成后写回一次解析后的快照，所以没有存量选择的旧会话（包括 `acpMode` 为空的行）首次打开就会落到包默认值并从此自描述，而操作者显式选过的值始终优先。

不适用：Zed 的 Keep/Reject 逐 hunk 审阅（其 agent 只发 diff、由客户端落盘；我们的 agent 直接写盘）、ACP v2 全套、`Notice`/`Retry`（acpd 的 v1 schema 里没有）。
