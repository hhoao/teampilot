# Chat "Jump to user message" Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a "Jump to user message" action to the chat transcript right-click menu that opens a filterable dialog of user messages and locates the chosen bubble.

**Architecture:** The dialog is a standalone widget opened by `SessionChatView` (which owns `_locator` and `_visibleOwnerId`). A callback is threaded down the same four layers as the existing find-in-chat action; `SessionHistoryThread` appends the menu item to the `SelectionArea` context menu. The dialog reuses `buildChatOutline` entries, so it matches the left-side outline rail exactly.

**Tech Stack:** Flutter, `shared_ui` (`TpDialog`, `showTpDialog`, `TpActionMenuSpec`), slang l10n, bloc/cubit, widget tests.

## Global Constraints

- Never run `flutter test` directly from `client/`. Use `cd client && dart run tool/run_tests.dart <paths>`.
- Fast inner loop is `cd client && flutter analyze --no-fatal-infos --no-fatal-warnings`.
- l10n: edit `client/lib/i18n/<ns>_en.i18n.json` / `_zh.i18n.json`, then regenerate with `cd client && dart run slang` (never build_runner).
- No `print`; all user-visible strings go through `context.l10n`.
- The working tree contains unrelated WIP (managed provider, diff, etc.). Never stage, revert, or reformat files outside the paths listed in each task. Never use `git add -A` or `git add .`.
- Never use interactive git flags (`git add -p`, `git rebase -i`) — they hang.
- Menu item order: "Find in chat" first, then "Jump to user message".
- Jump behavior: `_locator.locate(id:, index:, highlight: false, animate: true)`.
- List source: `AiHistorySeat.loadedMessages` only (no pending/optimistic bubbles).

---

### Task 1: User message jump dialog + l10n

**Files:**
- Modify: `client/lib/i18n/chat_en.i18n.json`
- Modify: `client/lib/i18n/chat_zh.i18n.json`
- Regenerate: `client/lib/l10n/translations.g.dart`, `translations_en.g.dart`, `translations_zh.g.dart`
- Create: `client/lib/pages/chat/chat_user_message_jump_dialog.dart`
- Test: `client/test/pages/chat/chat_user_message_jump_dialog_test.dart`

**Interfaces:**
- Consumes: `ChatOutlineEntry` from `client/lib/pages/chat/chat_outline.dart` (`id`, `messageIndex`, `preview`); `showTpDialog`, `TpDialog`, `TpDialogHeader`, `TpTextStyles` from `package:shared_ui/shared_ui.dart`.
- Produces:
  - `Future<ChatOutlineEntry?> showUserMessageJumpDialog({required BuildContext context, required List<ChatOutlineEntry> entries, String? initialId})`
  - `const double kUserMessageJumpItemExtent = 64;`
  - l10n keys `chat.jumpToUserMessage`, `chat.userMessageJumpTitle`, `chat.userMessageJumpFilterHint`, `chat.userMessageJumpEmpty`, `chat.userMessageJumpNoMatch`.
  - Row keys `ValueKey('user-message-jump-item-<entry.id>')`, filter key `Key('user-message-jump-filter')`.

- [ ] **Step 1: Add the l10n keys**

In `client/lib/i18n/chat_en.i18n.json`, insert after `"hintText"`:

```json
  "jumpToUserMessage": "Jump to user message",
```

After `"userMessageRailSemanticLabel"`, add a comma to that line and insert:

```json
  "userMessageJumpEmpty": "No user messages yet",
  "userMessageJumpFilterHint": "Filter user messages",
  "userMessageJumpNoMatch": "No matching messages",
  "userMessageJumpTitle": "User messages",
```

In `client/lib/i18n/chat_zh.i18n.json`, insert after `"hintText"`:

```json
  "jumpToUserMessage": "跳转到用户消息",
```

After `"userMessageRailSemanticLabel"`, add a comma and insert:

```json
  "userMessageJumpEmpty": "暂无用户消息",
  "userMessageJumpFilterHint": "过滤用户消息",
  "userMessageJumpNoMatch": "无匹配消息",
  "userMessageJumpTitle": "用户消息",
```

- [ ] **Step 2: Regenerate l10n without absorbing unrelated WIP**

The working tree may already contain regenerated `client/lib/l10n/*.g.dart` from unrelated WIP (managed providers). Temporarily set aside every modified i18n JSON that is not a chat file, regenerate, commit, then restore:

```bash
cd /home/hhoa/git/hhoa/teampilot
git status --short client/lib/i18n
# For each modified non-chat i18n JSON listed above, stash it. Example:
git stash push -m "sdd-jump-wip" -- \
  client/lib/i18n/managedProviders_en.i18n.json \
  client/lib/i18n/managedProviders_zh.i18n.json
cd client && dart run slang
cd .. && git status --short client/lib/i18n client/lib/l10n
```

Expected: `translations*.g.dart` show only the five new chat keys.

If `git stash push` reports "No local changes to save", skip the stash/pop steps (nothing unrelated to set aside).

- [ ] **Step 3: Write the failing dialog test**

Create `client/test/pages/chat/chat_user_message_jump_dialog_test.dart`:

```dart
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/pages/chat/chat_outline.dart';
import 'package:teampilot/pages/chat/chat_user_message_jump_dialog.dart';

ChatOutlineEntry _entry(int i) => ChatOutlineEntry(
  id: 'm$i',
  messageIndex: i * 2,
  preview: 'user message $i',
);

Widget _host({
  required List<ChatOutlineEntry> entries,
  String? initialId,
  required void Function(ChatOutlineEntry?) onResult,
}) {
  return MaterialApp(
    localizationsDelegates: appLocalizationsDelegates,
    supportedLocales: appLocalizationsSupportedLocales,
    locale: const Locale('en'),
    home: Scaffold(
      body: Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            onResult(
              await showUserMessageJumpDialog(
                context: context,
                entries: entries,
                initialId: initialId,
              ),
            );
          },
          child: const Text('open'),
        ),
      ),
    ),
  );
}

Future<void> _open(WidgetTester tester) async {
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('renders entries and highlights the initial entry', (
    tester,
  ) async {
    final entries = [_entry(0), _entry(1), _entry(2)];
    await tester.pumpWidget(
      _host(entries: entries, initialId: 'm1', onResult: (_) {}),
    );
    await _open(tester);

    expect(find.text('User messages'), findsOneWidget);
    expect(find.text('user message 0'), findsOneWidget);
    expect(find.text('user message 1'), findsOneWidget);
    expect(find.text('user message 2'), findsOneWidget);

    final selected = tester.widget<Container>(
      find.byKey(const ValueKey('user-message-jump-item-m1')),
    );
    expect(selected.decoration, isNotNull);

    final other = tester.widget<Container>(
      find.byKey(const ValueKey('user-message-jump-item-m0')),
    );
    expect(other.decoration, isNull);
  });

  testWidgets('filter narrows the list and clearing restores it', (
    tester,
  ) async {
    final entries = [_entry(0), _entry(1), _entry(2)];
    await tester.pumpWidget(_host(entries: entries, onResult: (_) {}));
    await _open(tester);

    await tester.enterText(
      find.byKey(const Key('user-message-jump-filter')),
      'message 2',
    );
    await tester.pump();

    expect(find.text('user message 2'), findsOneWidget);
    expect(find.text('user message 0'), findsNothing);

    await tester.enterText(
      find.byKey(const Key('user-message-jump-filter')),
      '',
    );
    await tester.pump();

    expect(find.text('user message 0'), findsOneWidget);
  });

  testWidgets('Enter returns the first filtered entry', (tester) async {
    ChatOutlineEntry? result;
    final entries = [_entry(0), _entry(1), _entry(2)];
    await tester.pumpWidget(
      _host(entries: entries, onResult: (picked) => result = picked),
    );
    await _open(tester);

    await tester.enterText(
      find.byKey(const Key('user-message-jump-filter')),
      'message 2',
    );
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    expect(result?.id, 'm2');
  });

  testWidgets('tapping a row returns that entry', (tester) async {
    ChatOutlineEntry? result;
    final entries = [_entry(0), _entry(1)];
    await tester.pumpWidget(
      _host(entries: entries, onResult: (picked) => result = picked),
    );
    await _open(tester);

    await tester.tap(find.text('user message 1'));
    await tester.pumpAndSettle();

    expect(result?.id, 'm1');
  });

  testWidgets('empty entries show the empty label', (tester) async {
    await tester.pumpWidget(_host(entries: const [], onResult: (_) {}));
    await _open(tester);

    expect(find.text('No user messages yet'), findsOneWidget);
  });

  testWidgets('no filter match shows the no-match label', (tester) async {
    await tester.pumpWidget(_host(entries: [_entry(0)], onResult: (_) {}));
    await _open(tester);

    await tester.enterText(
      find.byKey(const Key('user-message-jump-filter')),
      'zzz',
    );
    await tester.pump();

    expect(find.text('No matching messages'), findsOneWidget);
  });
}
```

- [ ] **Step 4: Run the test to verify it fails**

Run:

```bash
cd client && dart run tool/run_tests.dart test/pages/chat/chat_user_message_jump_dialog_test.dart
```

Expected: FAIL — `chat_user_message_jump_dialog.dart` does not exist (compile error).

- [ ] **Step 5: Implement the dialog**

Create `client/lib/pages/chat/chat_user_message_jump_dialog.dart`:

```dart
import 'package:flutter/material.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../l10n/l10n_extensions.dart';
import 'chat_outline.dart';

const double kUserMessageJumpDialogMaxWidth = 520;
const double kUserMessageJumpDialogMaxHeight = 620;

/// Fixed row height so the initial scroll offset can be derived from the
/// highlighted entry's index.
const double kUserMessageJumpItemExtent = 64;

const Key kUserMessageJumpFilterKey = Key('user-message-jump-filter');
const Key kUserMessageJumpListKey = Key('user-message-jump-list');

/// Shows the user-message picker. Returns the chosen entry, or null when the
/// dialog is dismissed.
Future<ChatOutlineEntry?> showUserMessageJumpDialog({
  required BuildContext context,
  required List<ChatOutlineEntry> entries,
  String? initialId,
}) {
  return showTpDialog<ChatOutlineEntry>(
    context: context,
    builder: (_) => _UserMessageJumpDialog(
      entries: entries,
      initialId: initialId,
    ),
  );
}

class _UserMessageJumpDialog extends StatefulWidget {
  const _UserMessageJumpDialog({required this.entries, this.initialId});

  final List<ChatOutlineEntry> entries;
  final String? initialId;

  @override
  State<_UserMessageJumpDialog> createState() => _UserMessageJumpDialogState();
}

class _UserMessageJumpDialogState extends State<_UserMessageJumpDialog> {
  final _filterController = TextEditingController();
  final _scroll = ScrollController();
  late final String? _selectedId = widget.initialId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToSelected());
  }

  @override
  void dispose() {
    _filterController.dispose();
    _scroll.dispose();
    super.dispose();
  }

  List<({int index, ChatOutlineEntry entry})> get _filtered {
    final query = _filterController.text.trim().toLowerCase();
    return [
      for (var i = 0; i < widget.entries.length; i++)
        if (query.isEmpty ||
            widget.entries[i].preview.toLowerCase().contains(query))
          (index: i, entry: widget.entries[i]),
    ];
  }

  void _scrollToSelected() {
    if (!mounted || !_scroll.hasClients) return;
    final index = widget.entries.indexWhere((e) => e.id == _selectedId);
    final position = _scroll.position;
    final target = index < 0
        ? position.maxScrollExtent
        : (index * kUserMessageJumpItemExtent -
                  2 * kUserMessageJumpItemExtent)
              .clamp(0.0, position.maxScrollExtent);
    _scroll.jumpTo(target);
  }

  void _pick(ChatOutlineEntry entry) {
    Navigator.of(context).pop(entry);
  }

  void _submitFilter() {
    final results = _filtered;
    if (results.isEmpty) return;
    _pick(results.first.entry);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final results = _filtered;
    return TpDialog(
      maxWidth: kUserMessageJumpDialogMaxWidth,
      maxHeight: kUserMessageJumpDialogMaxHeight,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TpDialogHeader(title: l10n.chat.userMessageJumpTitle),
          const SizedBox(height: 12),
          TextField(
            key: kUserMessageJumpFilterKey,
            controller: _filterController,
            autofocus: true,
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _submitFilter(),
            decoration: InputDecoration(
              hintText: l10n.chat.userMessageJumpFilterHint,
              prefixIcon: const Icon(Icons.search),
              isDense: true,
            ),
          ),
          const SizedBox(height: 12),
          if (widget.entries.isEmpty)
            _EmptyLabel(l10n.chat.userMessageJumpEmpty)
          else if (results.isEmpty)
            _EmptyLabel(l10n.chat.userMessageJumpNoMatch)
          else
            Flexible(
              child: ListView.builder(
                key: kUserMessageJumpListKey,
                controller: _scroll,
                itemExtent: kUserMessageJumpItemExtent,
                itemCount: results.length,
                itemBuilder: (context, i) => _row(context, results[i]),
              ),
            ),
        ],
      ),
    );
  }

  Widget _row(
    BuildContext context,
    ({int index, ChatOutlineEntry entry}) row,
  ) {
    final cs = Theme.of(context).colorScheme;
    final style = TpTextStyles.of(context).sm;
    final selected = row.entry.id == _selectedId;
    return Container(
      key: ValueKey('user-message-jump-item-${row.entry.id}'),
      decoration: selected
          ? BoxDecoration(
              color: cs.primaryContainer.withValues(alpha: 0.35),
              borderRadius: BorderRadius.circular(10),
            )
          : null,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => _pick(row.entry),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 28,
                child: Text(
                  '${row.index + 1}',
                  style: style.copyWith(color: cs.onSurfaceVariant),
                ),
              ),
              Expanded(
                child: Text(
                  row.entry.preview,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: style,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyLabel extends StatelessWidget {
  const _EmptyLabel(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 24),
      child: Center(
        child: Text(
          label,
          style: TpTextStyles.of(context).sm.copyWith(
            color: cs.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
```

- [ ] **Step 6: Run the test to verify it passes**

Run:

```bash
cd client && dart run tool/run_tests.dart test/pages/chat/chat_user_message_jump_dialog_test.dart
```

Expected: PASS (6 tests).

- [ ] **Step 7: Analyze**

Run:

```bash
cd client && flutter analyze --no-fatal-infos --no-fatal-warnings
```

Expected: no new issues attributable to the new file.

- [ ] **Step 8: Commit**

```bash
cd /home/hhoa/git/hhoa/teampilot
git add \
  client/lib/i18n/chat_en.i18n.json \
  client/lib/i18n/chat_zh.i18n.json \
  client/lib/l10n/translations.g.dart \
  client/lib/l10n/translations_en.g.dart \
  client/lib/l10n/translations_zh.g.dart \
  client/lib/pages/chat/chat_user_message_jump_dialog.dart \
  client/test/pages/chat/chat_user_message_jump_dialog_test.dart
git diff --cached --name-only
git commit -m "feat(chat): add user message jump dialog" -- \
  client/lib/i18n/chat_en.i18n.json \
  client/lib/i18n/chat_zh.i18n.json \
  client/lib/l10n/translations.g.dart \
  client/lib/l10n/translations_en.g.dart \
  client/lib/l10n/translations_zh.g.dart \
  client/lib/pages/chat/chat_user_message_jump_dialog.dart \
  client/test/pages/chat/chat_user_message_jump_dialog_test.dart
```

Verify `git diff --cached --name-only` lists exactly those seven paths before committing.

- [ ] **Step 9: Restore unrelated l10n WIP**

If Step 2 created a stash:

```bash
cd /home/hhoa/git/hhoa/teampilot
git stash pop
cd client && dart run slang
cd .. && git status --short client/lib/i18n client/lib/l10n
```

Expected: the unrelated i18n JSON changes are back in the working tree, and the generated files are dirty only with those unrelated strings. Do not commit them.

---

### Task 2: Callback chain and transcript menu item

**Files:**
- Modify: `client/lib/pages/chat/session_history_thread.dart` (constructor ~line 101, field ~line 135, build locals ~line 1288, `contextMenuBuilder` ~line 1356)
- Modify: `client/lib/pages/chat/session_history_review_messages.dart` (constructor ~line 47, field ~line 105, forwarding ~line 195)
- Modify: `client/lib/pages/chat/session_chat_message_area.dart` (constructor ~line 81, field ~line 114, forwarding ~line 465)
- Modify: `client/lib/pages/chat/session_chat_view.dart` (imports ~line 73, method after `_openFind` ~line 632, call site ~line 1876)
- Test: `client/test/pages/chat/session_history_thread_test.dart` (harness ~line 50, new tests after line 1425)

**Interfaces:**
- Consumes: `showUserMessageJumpDialog` and `buildChatOutline` from Task 1 / existing code; l10n `chat.jumpToUserMessage` from Task 1.
- Produces:
  - `SessionHistoryThread({..., VoidCallback? onJumpToUserRequested})`
  - `SessionHistoryReviewMessages({..., VoidCallback? onJumpToUserRequested})`
  - `SessionChatMessageArea({..., required VoidCallback onJumpToUserRequested})`

- [ ] **Step 1: Write the failing thread tests**

In `client/test/pages/chat/session_history_thread_test.dart`, add `VoidCallback? onJumpToUserRequested,` to `_harness` parameters (after `onFindRequested`) and forward it in the `SessionHistoryThread` constructor call (after `onFindRequested: onFindRequested,`):

```dart
          onFindRequested: onFindRequested,
          onJumpToUserRequested: onJumpToUserRequested,
```

Add these tests after the existing "desktop right-click menu omits Find in chat without callback" test (line ~1425):

```dart
  testWidgets('desktop right-click menu offers Jump to user message', (
    tester,
  ) async {
    final store = ExternalStoreAiThreadRuntime()
      ..setMessages(_soloUserMessages(3));
    var invoked = 0;

    await tester.pumpWidget(
      _harness(
        runtime: store,
        mobilePerformanceMode: false,
        onJumpToUserRequested: () => invoked++,
      ),
    );
    await pumpUntilSettled(tester);

    final text = find.text('msg 0');
    final gesture = await tester.startGesture(
      tester.getCenter(text),
      buttons: kSecondaryMouseButton,
    );
    await tester.pump();
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 300));

    expect(isTpActionMenuOpen, isTrue);
    expect(find.text('Jump to user message'), findsOneWidget);
    await tester.tap(find.text('Jump to user message'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(invoked, 1);
  });

  testWidgets('desktop right-click menu omits Jump without callback', (
    tester,
  ) async {
    final store = ExternalStoreAiThreadRuntime()
      ..setMessages(_soloUserMessages(3));

    await tester.pumpWidget(
      _harness(runtime: store, mobilePerformanceMode: false),
    );
    await pumpUntilSettled(tester);

    final text = find.text('msg 0');
    final gesture = await tester.startGesture(
      tester.getCenter(text),
      buttons: kSecondaryMouseButton,
    );
    await tester.pump();
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 300));

    expect(isTpActionMenuOpen, isTrue);
    expect(find.byType(TpActionMenuItem), findsWidgets);
    expect(find.text('Jump to user message'), findsNothing);
    dismissTpActionMenuIfOpen();
    await tester.pump(const Duration(milliseconds: 300));
  });

  testWidgets('desktop right-click menu omits Jump when no user messages', (
    tester,
  ) async {
    final store = ExternalStoreAiThreadRuntime()
      ..setMessages([
        AiMessage(
          id: 'a0',
          role: AiRole.assistant,
          parts: const [AiTextPart(text: 'assistant only')],
        ),
      ]);

    await tester.pumpWidget(
      _harness(
        runtime: store,
        mobilePerformanceMode: false,
        onJumpToUserRequested: () {},
      ),
    );
    await pumpUntilSettled(tester);

    final text = find.text('assistant only');
    final gesture = await tester.startGesture(
      tester.getCenter(text),
      buttons: kSecondaryMouseButton,
    );
    await tester.pump();
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 300));

    expect(isTpActionMenuOpen, isTrue);
    expect(find.byType(TpActionMenuItem), findsWidgets);
    expect(find.text('Jump to user message'), findsNothing);
    dismissTpActionMenuIfOpen();
    await tester.pump(const Duration(milliseconds: 300));
  });
```

- [ ] **Step 2: Run the thread tests to verify they fail**

Run:

```bash
cd client && dart run tool/run_tests.dart test/pages/chat/session_history_thread_test.dart
```

Expected: FAIL — `SessionHistoryThread` has no named parameter `onJumpToUserRequested` (compile error).

- [ ] **Step 3: Add the callback to `SessionHistoryThread`**

In `client/lib/pages/chat/session_history_thread.dart`:

Constructor, after `this.onFindRequested,`:

```dart
    this.onJumpToUserRequested,
```

Field, after the `onFindRequested` declaration:

```dart
  /// Opens the user-message jump dialog from the transcript right-click menu.
  /// Null hides the item.
  final VoidCallback? onJumpToUserRequested;
```

In `build`, after `final nextVersionLabel = context.l10n.branchNext;` (~line 1288):

```dart
    final menuExtras = <TpActionMenuSpec>[
      if (widget.onFindRequested != null)
        TpActionMenuSpec.item(
          icon: Icons.search,
          label: context.l10n.chat.findInChat,
          onAction: widget.onFindRequested,
        ),
      if (widget.onJumpToUserRequested != null &&
          widget.runtime.messages.any((m) => m.role == AiRole.user))
        TpActionMenuSpec.item(
          icon: Icons.format_list_bulleted,
          label: context.l10n.chat.jumpToUserMessage,
          onAction: widget.onJumpToUserRequested,
        ),
    ];
```

Replace the existing `contextMenuBuilder` ternary (~line 1357) with:

```dart
                      contextMenuBuilder: menuExtras.isEmpty
                          ? buildTpSelectionAreaContextMenu
                          : (context, selectableRegionState) =>
                                buildTpSelectionAreaContextMenu(
                                  context,
                                  selectableRegionState,
                                  extraItems: menuExtras,
                                ),
```

- [ ] **Step 4: Forward through `SessionHistoryReviewMessages`**

In `client/lib/pages/chat/session_history_review_messages.dart`:

Constructor, after `this.onFindRequested,`:

```dart
    this.onJumpToUserRequested,
```

Field, after `final VoidCallback? onFindRequested;`:

```dart
  /// Opens the user-message jump dialog from the transcript right-click menu.
  final VoidCallback? onJumpToUserRequested;
```

Forwarding, after `onFindRequested: onFindRequested,` (~line 195):

```dart
              onJumpToUserRequested: onJumpToUserRequested,
```

- [ ] **Step 5: Forward through `SessionChatMessageArea`**

In `client/lib/pages/chat/session_chat_message_area.dart`:

Constructor, after `required this.onFindRequested,`:

```dart
    required this.onJumpToUserRequested,
```

Field, after the `onFindRequested` declaration:

```dart
  /// Opens the user-message jump dialog (transcript right-click menu).
  final VoidCallback onJumpToUserRequested;
```

Forwarding, after `onFindRequested: onFindRequested,` (~line 465):

```dart
                                              onJumpToUserRequested:
                                                  onJumpToUserRequested,
```

- [ ] **Step 6: Wire `SessionChatView`**

In `client/lib/pages/chat/session_chat_view.dart`, add imports after `import 'chat_message_locator.dart';`:

```dart
import 'chat_outline.dart';
```

and after `import 'chat_reveal_controller.dart';`:

```dart
import 'chat_user_message_jump_dialog.dart';
```

Add the method after `_openFind()`:

```dart
  /// Opens the user-message jump dialog and locates the chosen bubble (the
  /// transcript right-click menu). Uses the same outline data as the rail.
  Future<void> _openUserMessageJump() async {
    final seat = _seat;
    if (seat == null) return;
    final entries = buildChatOutline(
      seat.loadedMessages,
      emptyPreview: context.l10n.chat.userMessageRailEmptyPreview,
    );
    final picked = await showUserMessageJumpDialog(
      context: context,
      entries: entries,
      initialId: _visibleOwnerId.value,
    );
    if (picked == null || !mounted) return;
    await _locator.locate(
      id: picked.id,
      index: picked.messageIndex,
      highlight: false,
      animate: true,
    );
  }
```

At the `SessionChatMessageArea(...)` call site, after `onFindRequested: _openFind,`:

```dart
                                              onJumpToUserRequested:
                                                  _openUserMessageJump,
```

- [ ] **Step 7: Run the thread tests to verify they pass**

Run:

```bash
cd client && dart run tool/run_tests.dart test/pages/chat/session_history_thread_test.dart
```

Expected: PASS (all tests, including the three new ones).

- [ ] **Step 8: Analyze**

Run:

```bash
cd client && flutter analyze --no-fatal-infos --no-fatal-warnings
```

Expected: no new issues.

- [ ] **Step 9: Commit**

```bash
cd /home/hhoa/git/hhoa/teampilot
git add \
  client/lib/pages/chat/session_chat_view.dart \
  client/lib/pages/chat/session_chat_message_area.dart \
  client/lib/pages/chat/session_history_review_messages.dart \
  client/lib/pages/chat/session_history_thread.dart \
  client/test/pages/chat/session_history_thread_test.dart
git diff --cached --name-only
git commit -m "feat(chat): add Jump to user message to transcript menu" -- \
  client/lib/pages/chat/session_chat_view.dart \
  client/lib/pages/chat/session_chat_message_area.dart \
  client/lib/pages/chat/session_history_review_messages.dart \
  client/lib/pages/chat/session_history_thread.dart \
  client/test/pages/chat/session_history_thread_test.dart
```

Verify `git diff --cached --name-only` lists exactly those five paths before committing.

---

### Task 3: View-level coverage and final verification

**Files:**
- Modify: `client/test/pages/chat/session_chat_view_find_test.dart` (group at line ~304, new test after line ~574)

**Interfaces:**
- Consumes: everything from Tasks 1–2.

**Deviation from spec:** the spec suggested a new `session_chat_view_jump_test.dart`. Extend the existing file instead — its `pumpSession` harness is ~370 lines and duplicating it would be worse. Rename the group from `'SessionChatView find-in-chat open path'` to `'SessionChatView transcript menu actions'`.

- [ ] **Step 1: Write the view-level test**

In `client/test/pages/chat/session_chat_view_find_test.dart`, rename the group description, then add this test after the existing find test inside the group:

```dart
    testWidgets('right-click Jump to user message opens the dialog', (
      tester,
    ) async {
      final messages = <AiMessage>[
        for (var i = 0; i < 3; i++)
          AiMessage(
            id: 'm$i',
            role: AiRole.user,
            parts: [AiTextPart(text: 'jump $i')],
          ),
      ];
      runtime.setMessages(messages);
      when(() => seat.loadedMessages).thenReturn(messages);

      await pumpSession(tester, session: _session('s-jump'));

      expect(find.text('jump 0'), findsOneWidget);

      // Use the newest message: the thread anchors to the bottom, so older
      // turns may sit above the viewport and not be hit-testable.
      await _openTranscriptMenu(tester, 'jump 2');
      expect(isTpActionMenuOpen, isTrue);
      expect(find.text('Jump to user message'), findsOneWidget);

      await tester.tap(find.text('Jump to user message'));
      await tester.pumpAndSettle();

      expect(find.text('User messages'), findsOneWidget);
      expect(find.text('Filter user messages'), findsOneWidget);
      expect(find.text('jump 1'), findsWidgets);
    });
```

- [ ] **Step 2: Run the view test**

Run:

```bash
cd client && dart run tool/run_tests.dart test/pages/chat/session_chat_view_find_test.dart
```

Expected: PASS (all tests in the file). This is a regression test for behavior already implemented in Task 2; it may pass on the first run. If it fails, treat the failure as a real wiring bug and fix it in this task rather than weakening the assertion.

- [ ] **Step 3: Analyze**

Run:

```bash
cd client && flutter analyze --no-fatal-infos --no-fatal-warnings
```

Expected: no new issues.

- [ ] **Step 4: Commit**

```bash
cd /home/hhoa/git/hhoa/teampilot
git add client/test/pages/chat/session_chat_view_find_test.dart
git commit -m "test(chat): cover jump-to-user-message menu path" -- \
  client/test/pages/chat/session_chat_view_find_test.dart
```

- [ ] **Step 5: Full suite (delivery gate)**

Run in the background:

```bash
cd client && dart run tool/run_tests.dart
```

Expected: all tests pass except known unrelated failures from concurrent WIP. The last full run had one failure in `managed_provider_usage_status_item_test.dart` (unrelated managed-provider WIP in the working tree). Record the actual result; do not "fix" unrelated failures.

- [ ] **Step 6: Report**

Report: commits created, targeted test results, full-suite result, any pre-existing unrelated failures, and any deferred minors.
