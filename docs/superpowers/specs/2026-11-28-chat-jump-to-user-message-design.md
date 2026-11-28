# Chat "Jump to user message" context-menu action

Date: 2026-11-28
Status: approved

## Problem

The chat transcript has a left-side outline rail (`ChatOutlineRail`) that shows
one tick per user message, with a hover preview and click-to-locate. The rail
only appears on wide panes (`shouldShowChatOutline` requires the pane width to
exceed `kSessionHistoryColumnMinWidth`), so on narrower layouts the user
messages cannot be navigated at all.

The transcript right-click menu (the `SelectionArea` menu) currently offers
Copy / Select All plus the "Find in chat" item added in
`2026-11-28-chat-find-in-context-menu-design.md`. Add a companion action that
lists the user messages in a dialog and jumps to the selected bubble, reusing
the same outline data and locate path as the rail.

## Scope

- Add a **Jump to user message** item to the chat message-area right-click
  menu only.
- The dialog lists user messages from the loaded history only, the same source
  as the outline rail (`AiHistorySeat.loadedMessages`).
- Do not change the per-message action menu, the compose input menu, or the
  terminal menu.
- Do not change the outline rail itself.

## Behavior

### Menu item

- Appears after the default Copy / Select All items and after "Find in chat",
  with the `Icons.format_list_bulleted` icon.
- Shown only when the thread has an `onJumpToUserRequested` callback **and**
  the rendered messages contain at least one `AiRole.user` message. With no
  user messages the item is hidden.
- Activating it opens the dialog; menu dismissal stays owned by the shared_ui
  builder.

### Dialog

- Title: "User messages". Modal card, `maxWidth: 520`, `maxHeight: 620`.
- A filter field at the top, autofocused, with a placeholder hint.
- Below it, a scrollable list of user messages ordered oldest → newest. Each
  row shows the ordinal (1-based), the preview text (max two lines, ellipsis),
  and is clickable.
- The entry matching the currently visible user turn is highlighted.
- On open, the list scrolls so the highlighted entry sits near the top with
  about two rows of context above it. When the first visible turn is an
  assistant message (no highlighted entry), the list starts at the bottom.
- Filtering is case-insensitive over the preview text and updates the list
  live. Clearing the filter restores the full list and keeps the highlight.
- `Enter` jumps to the first entry in the current filtered result. `Esc` and
  the barrier close the dialog.
- Empty states:
  - no user messages at all → "No user messages yet";
  - filter matches nothing → "No matching messages".
- Selecting an entry closes the dialog and smooth-scrolls to that bubble. No
  highlight ring is applied (same as the outline rail).

### Preview text

Reuse `ChatOutlineEntry.preview` from `buildChatOutline`, including
`kChatOutlinePreviewLimit` truncation and the localized empty placeholder
(`chat.userMessageRailEmptyPreview`).

## Design

### New file: `client/lib/pages/chat/chat_user_message_jump_dialog.dart`

```dart
Future<ChatOutlineEntry?> showUserMessageJumpDialog({
  required BuildContext context,
  required List<ChatOutlineEntry> entries,
  String? initialId,
})
```

- Uses `showTpDialog<ChatOutlineEntry>` with a `TpDialog` +
  `TpDialogPinnedLayout(header: TpDialogHeader(...), body: ...)`.
- Stateful content widget owns the filter `TextEditingController` and the
  selected highlight id (`initialId`).
- List is a `ListView.builder` with a fixed `itemExtent` so the initial
  scroll offset can be computed from the highlighted index:
  `max(0, index * itemExtent - 2 * itemExtent)`, clamped on first layout.
  With no highlighted entry the post-frame callback jumps to
  `maxScrollExtent`.
- `TextField.onSubmitted` pops with the first filtered entry when non-empty.
- Every row returns `Navigator.pop(context, entry)` on tap.
- All copy comes from `context.l10n.chat.*`; no hardcoded strings.

### `SessionChatView` (`session_chat_view.dart`)

```dart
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

Pass `onJumpToUserRequested: _openUserMessageJump` to
`SessionChatMessageArea`.

### Callback chain

Same shape as the find callback chain:

```
session_chat_view._openUserMessageJump
  → SessionChatMessageArea(onJumpToUserRequested)
  → SessionHistoryReviewMessages(onJumpToUserRequested)
  → SessionHistoryThread(onJumpToUserRequested)
  → SelectionArea.contextMenuBuilder (extraItems)
```

- `session_chat_message_area.dart`: new `required VoidCallback
  onJumpToUserRequested`.
- `session_history_review_messages.dart`: new optional `VoidCallback?
  onJumpToUserRequested`, forwarded.
- `session_history_thread.dart`: new optional `VoidCallback?
  onJumpToUserRequested`. The menu builder collects extra items conditionally:
  - both callbacks null → default `buildTpSelectionAreaContextMenu`;
  - otherwise → non-null items in order: find, then jump;
  - the jump item additionally requires
    `widget.runtime.messages.any((m) => m.role == AiRole.user)`. Use the
    runtime list, not `_displayMessages`, so synthetic pending bubbles do not
    make the item visible when the dialog would have no entries.

### l10n

Add to the chat namespace and regenerate with `cd client && dart run slang`:

| key | en | zh |
|---|---|---|
| `jumpToUserMessage` | Jump to user message | 跳转到用户消息 |
| `userMessageJumpTitle` | User messages | 用户消息 |
| `userMessageJumpFilterHint` | Filter user messages | 过滤用户消息 |
| `userMessageJumpEmpty` | No user messages yet | 暂无用户消息 |
| `userMessageJumpNoMatch` | No matching messages | 无匹配消息 |

## Edge cases and failure handling

- `_seat == null`: no-op, no dialog.
- Empty entries: the menu item is hidden; the dialog still shows the empty
  state defensively.
- `initialId` absent from entries: no highlight, list starts at the bottom.
- Filter with no matches: empty state, `Enter` does nothing.
- Dialog dismissed via barrier or `Esc`: returns `null`, no scroll.
- Re-selecting the same message: `ChatMessageLocator` increments its
  generation per call, so a repeated jump re-triggers.
- Pending / optimistic user bubbles are not listed (same as the rail).

## Testing

- New `client/test/pages/chat/chat_user_message_jump_dialog_test.dart`:
  - renders all entries and highlights `initialId`;
  - filter narrows the list and clearing restores it;
  - `Enter` returns the first filtered entry;
  - tapping a row returns that entry;
  - empty and no-match states.
- `client/test/pages/chat/session_history_thread_test.dart`:
  - with the callback and a user message, the right-click menu shows
    **Jump to user message** and tapping it invokes the callback;
  - without the callback the item is absent;
  - with the callback but no user messages the item is absent.
- New `client/test/pages/chat/session_chat_view_jump_test.dart`, reusing the
  harness from `session_chat_view_find_test.dart`:
  - right-click → tap **Jump to user message** → dialog appears and contains
    the user message preview.
- Verification: `cd client && flutter analyze --no-fatal-infos
  --no-fatal-warnings`, then
  `cd client && dart run tool/run_tests.dart <touched test files>`.

## Out of scope

- Changing the outline rail or its visibility rules.
- Loading older pages from the dialog.
- Listing assistant messages or pending optimistic bubbles.
- Keyboard arrow navigation inside the dialog beyond `Enter`.
