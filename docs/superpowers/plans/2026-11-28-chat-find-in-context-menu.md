# Chat "Find in chat" context-menu action Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a "Find in chat" item to the chat transcript's `SelectionArea` right-click menu that opens the existing find bar.

**Architecture:** Extend shared_ui's selection context-menu builders with an optional `extraItems` list of `TpActionMenuSpec`. The chat thread passes one "Find in chat" spec whose action calls a new `onFindRequested` callback threaded from `SessionChatView` down to `SessionHistoryThread`.

**Tech Stack:** Flutter/Dart, `shared_ui` (git submodule at `client/packages/shared_ui`), slang l10n, `flutter_test`.

## Global Constraints

- Never invoke `flutter test` directly from `client/`. Use `cd client && dart run tool/run_tests.dart <paths>` for app tests.
- The `shared_ui` package has its own pubspec and build cache: run its tests with `cd client/packages/shared_ui && flutter test <path>`.
- Regenerate l10n with `cd client && dart run slang` (never build_runner).
- The working tree already contains unrelated uncommitted changes. Stage only the exact paths listed in each task; never `git add -A`.
- `client/packages/shared_ui` is a git submodule. Commit inside it first, then commit the pointer update in the parent repository.
- Diagnostics via `AppLogger`; user-visible strings via l10n; no `print`.
- Spec: `docs/superpowers/specs/2026-11-28-chat-find-in-context-menu-design.md`.

---

### Task 1: shared_ui `extraItems` support

**Files:**
- Modify: `client/packages/shared_ui/lib/src/components/action_menu/tp_text_selection_context_menu.dart`
- Test: `client/packages/shared_ui/test/components/action_menu/tp_text_selection_context_menu_test.dart`

**Interfaces:**
- Produces:
  - `Widget buildTpSelectionAreaContextMenu(BuildContext context, SelectableRegionState selectableRegionState, {List<TpActionMenuSpec> extraItems = const <TpActionMenuSpec>[]})`
  - `Widget buildTpTextFieldContextMenu(BuildContext context, EditableTextState editableTextState, {List<TpActionMenuSpec> extraItems = const <TpActionMenuSpec>[]})`
  - `Widget buildTpTextSelectionContextMenu({required List<ContextMenuButtonItem> items, required Offset anchor, required VoidCallback hideToolbar, List<TpActionMenuSpec> extraItems = const <TpActionMenuSpec>[]})`

- [ ] **Step 1: Write the failing test**

Append this test inside `main()` in `client/packages/shared_ui/test/components/action_menu/tp_text_selection_context_menu_test.dart`:

```dart
  testWidgets('SelectionArea context menu appends extraItems', (tester) async {
    var invoked = 0;
    await tester.pumpWidget(
      wrap(
        SelectionArea(
          contextMenuBuilder: (context, state) =>
              buildTpSelectionAreaContextMenu(
                context,
                state,
                extraItems: [
                  TpActionMenuSpec.item(
                    icon: Icons.search,
                    label: 'Find in chat',
                    onAction: () => invoked++,
                  ),
                ],
              ),
          child: const Padding(
            padding: EdgeInsets.all(24),
            child: Text('the quick brown fox jumps over the lazy dog'),
          ),
        ),
      ),
    );

    final text = find.text('the quick brown fox jumps over the lazy dog');
    await tester.longPress(text);
    await tester.pumpAndSettle();

    final center = tester.getCenter(text);
    final gesture = await tester.startGesture(
      center,
      buttons: kSecondaryMouseButton,
    );
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    expect(find.text('Find in chat'), findsOneWidget);
    await tester.tap(find.text('Find in chat'));
    await tester.pumpAndSettle();
    expect(invoked, 1);

    dismissTpActionMenuIfOpen();
    await tester.pumpAndSettle();
  });
```

- [ ] **Step 2: Run the test to verify it fails**

Run:

```bash
cd client/packages/shared_ui
flutter test test/components/action_menu/tp_text_selection_context_menu_test.dart --plain-name "appends extraItems"
```

Expected: FAIL — compile error, `No named parameter with the name 'extraItems'`.

- [ ] **Step 3: Add `extraItems` to the builders**

In `client/packages/shared_ui/lib/src/components/action_menu/tp_text_selection_context_menu.dart`, replace the three public builder functions with:

```dart
Widget buildTpTextFieldContextMenu(
  BuildContext context,
  EditableTextState editableTextState, {
  List<TpActionMenuSpec> extraItems = const <TpActionMenuSpec>[],
}) {
  return buildTpTextSelectionContextMenu(
    items: editableTextState.contextMenuButtonItems,
    anchor: editableTextState.contextMenuAnchors.primaryAnchor,
    hideToolbar: editableTextState.hideToolbar,
    extraItems: extraItems,
  );
}

Widget buildTpSelectionAreaContextMenu(
  BuildContext context,
  SelectableRegionState selectableRegionState, {
  List<TpActionMenuSpec> extraItems = const <TpActionMenuSpec>[],
}) {
  return buildTpTextSelectionContextMenu(
    items: selectableRegionState.contextMenuButtonItems,
    anchor: selectableRegionState.contextMenuAnchors.primaryAnchor,
    hideToolbar: selectableRegionState.hideToolbar,
    extraItems: extraItems,
  );
}

Widget buildTpTextSelectionContextMenu({
  required List<ContextMenuButtonItem> items,
  required Offset anchor,
  required VoidCallback hideToolbar,
  List<TpActionMenuSpec> extraItems = const <TpActionMenuSpec>[],
}) {
  return _TpTextSelectionContextMenu(
    items: items,
    anchor: anchor,
    hideToolbar: hideToolbar,
    extraItems: extraItems,
  );
}
```

Then update `_TpTextSelectionContextMenu`:

```dart
class _TpTextSelectionContextMenu extends StatefulWidget {
  const _TpTextSelectionContextMenu({
    required this.items,
    required this.anchor,
    required this.hideToolbar,
    required this.extraItems,
  });

  final List<ContextMenuButtonItem> items;
  final Offset anchor;
  final VoidCallback hideToolbar;
  final List<TpActionMenuSpec> extraItems;

  @override
  State<_TpTextSelectionContextMenu> createState() =>
      _TpTextSelectionContextMenuState();
}
```

And update `_openMenu` so the empty check and specs include `extraItems`:

```dart
  Future<void> _openMenu() async {
    final items = widget.items;
    if (items.isEmpty && widget.extraItems.isEmpty) {
      widget.hideToolbar();
      return;
    }

    final specs = <TpActionMenuSpec>[
      for (final item in items)
        TpActionMenuSpec.item(
          icon: _contextMenuIconFor(item.type),
          label: item.label ?? _contextMenuFallbackLabel(context, item.type),
          onAction: () => item.onPressed?.call(),
        ),
      ...widget.extraItems,
    ];

    await showTpActionMenuFromSpecs<void>(
      context: context,
      globalPosition: widget.anchor,
      specs: specs,
    );
    if (!mounted) return;
    widget.hideToolbar();
  }
```

- [ ] **Step 4: Run the test to verify it passes**

Run:

```bash
cd client/packages/shared_ui
flutter test test/components/action_menu/tp_text_selection_context_menu_test.dart
```

Expected: PASS (all tests in the file, including the two pre-existing ones).

- [ ] **Step 5: Analyze the package**

Run:

```bash
cd client/packages/shared_ui
flutter analyze
```

Expected: `No issues found!`

- [ ] **Step 6: Commit in the submodule**

```bash
cd client/packages/shared_ui
git add lib/src/components/action_menu/tp_text_selection_context_menu.dart \
        test/components/action_menu/tp_text_selection_context_menu_test.dart
git commit -m "feat(action-menu): allow extra items in selection context menus"
```

---

### Task 2: Chat wiring, l10n, and thread test

**Files:**
- Modify: `client/lib/i18n/chat_en.i18n.json`
- Modify: `client/lib/i18n/chat_zh.i18n.json`
- Modify (generated): `client/lib/l10n/translations.g.dart`, `client/lib/l10n/translations_en.g.dart`, `client/lib/l10n/translations_zh.g.dart`
- Modify: `client/lib/pages/chat/session_chat_view.dart`
- Modify: `client/lib/pages/chat/session_chat_message_area.dart`
- Modify: `client/lib/pages/chat/session_history_review_messages.dart`
- Modify: `client/lib/pages/chat/session_history_thread.dart`
- Test: `client/test/pages/chat/session_history_thread_test.dart`

**Interfaces:**
- Consumes: `buildTpSelectionAreaContextMenu(context, state, {extraItems})` from Task 1.
- Produces: `SessionHistoryThread({VoidCallback? onFindRequested, ...})`, `SessionHistoryReviewMessages({VoidCallback? onFindRequested, ...})`, `SessionChatMessageArea({required VoidCallback onFindRequested, ...})`.

- [ ] **Step 1: Add the l10n key**

In `client/lib/i18n/chat_en.i18n.json`, add after `"findHint"`:

```json
  "findInChat": "Find in chat",
```

In `client/lib/i18n/chat_zh.i18n.json`, add after `"findHint"`:

```json
  "findInChat": "在聊天中查找",
```

Regenerate:

```bash
cd client
dart run slang
```

Expected: the three `lib/l10n/translations*.g.dart` files are updated and the build succeeds.

- [ ] **Step 2: Write the failing chat tests**

First, update `_harness` in `client/test/pages/chat/session_history_thread_test.dart`:

1. Change the gestures import at the top from:

```dart
import 'package:flutter/gestures.dart' show PointerDeviceKind;
```

to:

```dart
import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kSecondaryMouseButton;
```

2. Add a parameter to `_harness`:

```dart
Widget _harness({
  required AiThreadRuntime runtime,
  bool hasOlder = false,
  bool isLoadingOlder = false,
  SessionHistoryLiveChrome liveChrome = SessionHistoryLiveChrome.none,
  String? backgroundLabel,
  String? provisioningLabel,
  Future<void> Function()? onLoadOlder,
  ValueNotifier<String?>? visibleOwnerId,
  bool? mobilePerformanceMode,
  Map<String, FailedMessageStatus> pendingDeliveryStatuses = const {},
  bool expandLatest = true,
  double width = 600,
  double height = 400,
  SeatBranches? branches,
  VoidCallback? onFindRequested,
  Future<bool> Function(
    String messageId,
    String text, {
    required bool reopenEditor,
  })?
  onEditUserMessage,
}) {
```

3. Pass it through in the `SessionHistoryThread` construction:

```dart
          branches: branches ?? const SeatBranches.empty(),
          onFindRequested: onFindRequested,
          onEditUserMessage: onEditUserMessage,
```

Then append these two tests after the existing `'long press opens the action menu, not the text selection toolbar'` test:

```dart
  testWidgets('desktop right-click menu offers Find in chat', (tester) async {
    final store = ExternalStoreAiThreadRuntime()
      ..setMessages(_soloUserMessages(3));
    var invoked = 0;

    await tester.pumpWidget(
      _harness(
        runtime: store,
        mobilePerformanceMode: false,
        onFindRequested: () => invoked++,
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

    expect(find.text('Find in chat'), findsOneWidget);
    await tester.tap(find.text('Find in chat'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(invoked, 1);
  });

  testWidgets('desktop right-click menu omits Find in chat without callback', (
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

    expect(find.text('Find in chat'), findsNothing);
    dismissTpActionMenuIfOpen();
    await tester.pump(const Duration(milliseconds: 300));
  });
```

- [ ] **Step 3: Run the tests to verify they fail**

Run:

```bash
cd client
dart run tool/run_tests.dart test/pages/chat/session_history_thread_test.dart --plain-name "Find in chat"
```

Expected: FAIL — compile error, `SessionHistoryThread` has no named parameter `onFindRequested`.

- [ ] **Step 4: Add the callback to `SessionHistoryThread`**

In `client/lib/pages/chat/session_history_thread.dart`:

1. Add a constructor parameter after `this.pendingUserText = '',`:

```dart
    this.onFindRequested,
```

2. Add the field after `final String pendingUserText;`:

```dart
  /// Opens the chat find bar from the transcript right-click menu. Null hides
  /// the "Find in chat" menu item.
  final VoidCallback? onFindRequested;
```

3. Replace `contextMenuBuilder: buildTpSelectionAreaContextMenu,` (around line 1352) with:

```dart
                      contextMenuBuilder: widget.onFindRequested == null
                          ? buildTpSelectionAreaContextMenu
                          : (context, selectableRegionState) =>
                                buildTpSelectionAreaContextMenu(
                                  context,
                                  selectableRegionState,
                                  extraItems: [
                                    TpActionMenuSpec.item(
                                      icon: Icons.search,
                                      label: context.l10n.chat.findInChat,
                                      onAction: widget.onFindRequested,
                                    ),
                                  ],
                                ),
```

- [ ] **Step 5: Forward the callback through the two intermediate widgets**

In `client/lib/pages/chat/session_history_review_messages.dart`:

1. Add `this.onFindRequested,` to the constructor parameter list (after `this.pendingUserText = '',`).
2. Add the field after `final String pendingUserText;`:

```dart
  /// Opens the chat find bar from the transcript right-click menu.
  final VoidCallback? onFindRequested;
```

3. Pass it to the thread:

```dart
              turnInFlight: turnInFlight,
              pendingUserText: pendingUserText,
              onFindRequested: onFindRequested,
```

In `client/lib/pages/chat/session_chat_message_area.dart`:

1. Add `required this.onFindRequested,` to the constructor (after `required this.onNavigateFind,`).
2. Add the field after `final void Function(TranscriptHit) onNavigateFind;`:

```dart
  /// Opens the chat find bar (transcript right-click menu).
  final VoidCallback onFindRequested;
```

3. Pass it to `SessionHistoryReviewMessages`:

```dart
                                              turnInFlight:
                                                  turnInFlight || rewind.busy,
                                              onFindRequested: onFindRequested,
```

- [ ] **Step 6: Add `_openFind` in `SessionChatView` and pass it down**

In `client/lib/pages/chat/session_chat_view.dart`, add after `_toggleFind`:

```dart
  /// Opens the find bar without toggling it closed (transcript right-click
  /// menu). The bar's field autofocuses when newly mounted.
  void _openFind() {
    if (!_findVisible) {
      setState(() => _findVisible = true);
    }
    _findFocusNode.requestFocus();
  }
```

Then add `onFindRequested: _openFind,` to the `SessionChatMessageArea(...)` construction, next to `onNavigateFind: _navigateFindTo,`:

```dart
                                              onCloseFind: _closeFind,
                                              onNavigateFind: _navigateFindTo,
                                              onFindRequested: _openFind,
```

- [ ] **Step 7: Run the tests to verify they pass**

Run:

```bash
cd client
dart run tool/run_tests.dart test/pages/chat/session_history_thread_test.dart --plain-name "Find in chat"
```

Expected: PASS for both new tests.

Then run the whole file to catch regressions:

```bash
cd client
dart run tool/run_tests.dart test/pages/chat/session_history_thread_test.dart
```

Expected: PASS.

- [ ] **Step 8: Analyze the app**

Run:

```bash
cd client
flutter analyze --no-fatal-infos --no-fatal-warnings
```

Expected: `No issues found!` (or only pre-existing infos unrelated to the touched files).

- [ ] **Step 9: Commit in the parent repository**

Stage only the touched files and the submodule pointer:

```bash
cd /home/hhoa/git/hhoa/teampilot
git add client/packages/shared_ui \
        client/lib/i18n/chat_en.i18n.json \
        client/lib/i18n/chat_zh.i18n.json \
        client/lib/l10n/translations.g.dart \
        client/lib/l10n/translations_en.g.dart \
        client/lib/l10n/translations_zh.g.dart \
        client/lib/pages/chat/session_chat_view.dart \
        client/lib/pages/chat/session_chat_message_area.dart \
        client/lib/pages/chat/session_history_review_messages.dart \
        client/lib/pages/chat/session_history_thread.dart \
        client/test/pages/chat/session_history_thread_test.dart
git commit -m "feat(chat): add Find in chat to transcript context menu"
```

Note: `session_chat_view.dart` already had unrelated uncommitted edits before this task. Staging the whole file would include them. Before committing, inspect `git diff --cached client/lib/pages/chat/session_chat_view.dart` and, if unrelated hunks are present, use `git add -p` to stage only the `_openFind` addition and the `onFindRequested: _openFind,` line.

---

### Task 3: Final verification

**Files:** none (verification only).

- [ ] **Step 1: Run the full suite once, in the background**

```bash
cd client
dart run tool/run_tests.dart
```

Expected: all non-integration tests pass. If a pre-existing failure appears in an unrelated area, record it and confirm it also fails on the pre-change HEAD; do not fix it in this change.

- [ ] **Step 2: Confirm the feature manually (desktop)**

1. Run the app (`cd client && flutter run -d linux` or the project's usual desktop run command).
2. Open a session with history in Chat view.
3. Right-click a message's text.
4. Confirm the menu shows **Find in chat** with a search icon.
5. Click it; confirm the find bar opens and its field is focused.
6. Press `Ctrl+F`; confirm it still toggles the bar closed and open.

- [ ] **Step 3: Report**

Summarize: shared_ui commit hash, parent commit hash, tests run, and any pre-existing failures.
