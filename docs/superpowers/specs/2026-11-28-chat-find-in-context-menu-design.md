# Chat "Find in chat" context-menu action

Date: 2026-11-28
Status: approved

## Problem

The chat transcript already has an in-conversation find bar (`ChatFindBar`,
driven by `ChatTranscriptFindController`) opened with `Ctrl/Cmd+F`
(`session_chat_view.dart` `_toggleFind`). Right-clicking selected text in the
transcript only offers the generic `SelectionArea` items (Copy / Select All),
so the find bar is undiscoverable without knowing the shortcut.

The terminal view's right-click menu already has a `find` item; the chat
message area should have the equivalent.

## Scope

- Add a **Find in chat** item to the chat message-area right-click menu only.
- Do not change the per-message action menu (long-press / more button).
- Do not change the compose input's text-field context menu.
- Do not prefill the query with the current selection: `SelectableRegion`
  does not expose the selected text to `contextMenuBuilder`, and adding a
  selection-text listener is not worth the cost for this feature.

## Behavior

- The item appears after the default Copy / Select All items, with the
  `Icons.search` icon.
- Activating it opens the find bar if hidden and focuses its field; if the bar
  is already open it only focuses the field (does not toggle closed).
- `Ctrl/Cmd+F` keeps its current toggle behavior.
- When no `onFindRequested` callback is supplied (e.g. tests constructing the
  thread directly), the item is not shown and the menu is unchanged.
- Menu dismissal and `hideToolbar()` stay owned by the existing shared_ui
  builder; the item action only invokes the callback.

## Design

### shared_ui (git submodule `client/packages/shared_ui`)

Extend the selection context-menu builders with an optional extra-items list.
All parameters are optional, so existing callers
(`skill_detail_view.dart`, `run_session_page.dart`,
`markdown_preview_pane.dart`) are unaffected.

`lib/src/components/action_menu/tp_text_selection_context_menu.dart`:

- `buildTpSelectionAreaContextMenu(context, state, {List<TpActionMenuSpec> extraItems = const []})`
- `buildTpTextFieldContextMenu(context, state, {List<TpActionMenuSpec> extraItems = const []})`
- `buildTpTextSelectionContextMenu({required items, required anchor, required hideToolbar, List<TpActionMenuSpec> extraItems = const []})`
- `_TpTextSelectionContextMenu` stores `extraItems` and appends them after the
  default specs in `_openMenu`.

### Chat wiring

Callback chain (all new parameters optional except on
`SessionChatMessageArea`):

```
session_chat_view._openFind
  → SessionChatMessageArea(onFindRequested)
  → SessionHistoryReviewMessages(onFindRequested)
  → SessionHistoryThread(onFindRequested)
  → SelectionArea.contextMenuBuilder (extraItems: Find in chat)
```

- `session_chat_view.dart`: add `_openFind()` that sets `_findVisible = true`
  when hidden and focuses `_findFocusNode` when already visible; pass it to
  `SessionChatMessageArea`.
- `session_chat_message_area.dart`: accept `onFindRequested` and forward.
- `session_history_review_messages.dart`: accept optional `onFindRequested`
  and forward.
- `session_history_thread.dart`: accept `VoidCallback? onFindRequested`; when
  non-null, `contextMenuBuilder` calls
  `buildTpSelectionAreaContextMenu(context, state, extraItems: [...])` with a
  `TpActionMenuSpec.item(icon: Icons.search, label: l10n.chat.findInChat,
  onAction: onFindRequested)`; otherwise it uses the default builder.

### l10n

Add to the chat namespace and regenerate with `cd client && dart run slang`:

- `client/lib/i18n/chat_en.i18n.json`: `"findInChat": "Find in chat"`
- `client/lib/i18n/chat_zh.i18n.json`: `"findInChat": "在聊天中查找"`

## Testing

- shared_ui: extend
  `test/components/action_menu/tp_text_selection_context_menu_test.dart` to
  assert an `extraItems` entry appears in the opened menu and that tapping it
  invokes its `onAction`.
- chat: add a `session_history_thread_test.dart` case that supplies
  `onFindRequested`, right-clicks message text, asserts the menu contains
  **Find in chat**, taps it, and asserts the callback ran. Add a companion
  case asserting the item is absent when no callback is supplied.
- Verification: `cd client && flutter analyze` plus
  `cd client && dart run tool/run_tests.dart <touched test files>`.

## Out of scope

- Prefilling the find query from the selection.
- A chat-surface right-click menu on empty space.
- Any change to the mobile long-press message menu or the terminal menu.
