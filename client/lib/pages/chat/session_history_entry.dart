import 'dart:async';

import 'package:ai_message_core/ai_message_core.dart';
import 'package:ai_message_ui/ai_message_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/session_live_status.dart';
import '../../services/chat/rewind/edit/seat_edit_coordinator.dart';
import '../../services/chat/rewind/seat_branches.dart';
import '../../utils/chat/chat_timestamp_format.dart';
import 'chat_message_action_menu.dart';
import 'edit_retry_button.dart';
import 'session_history_live_chrome.dart';
import 'session_live_status_row.dart';
import 'transcript_block_registry.dart';

/// Whether [chrome] means a turn is actively producing output (as opposed to
/// idle history review or a background task that outlived the turn).
bool _liveTurnActive(SessionHistoryLiveChrome chrome) =>
    chrome == SessionHistoryLiveChrome.starting ||
    chrome == SessionHistoryLiveChrome.running;

/// True when the message still ends inside a thinking chain — reasoning or a
/// tool call. Once assistant prose follows, the chain is finished output and
/// folds back to its summary row.
bool _endsWithThinking(AiMessage message) {
  if (message.parts.isEmpty) return false;
  final last = message.parts.last;
  return last is AiReasoningPart || last is AiToolCallPart;
}

/// Editing replaces the message with text only, so attachments/structured
/// parts would be silently dropped on resend.
bool _isPureText(AiMessage message) =>
    message.parts.isNotEmpty &&
    message.parts.every((part) => part is AiTextPart);

/// Thread-level inputs one transcript entry needs to render.
///
/// The entry builder used to be a two-hundred-line closure inside the thread's
/// `build()`; every field here is what that closure captured. Values that are
/// per-entry (message, slice range) stay on [SessionHistoryEntry]; everything
/// that comes from the thread, the seat's edit transaction or the branch list
/// is bundled once per build and shared by every mounted entry.
@immutable
class SessionHistoryEntryConfig {
  const SessionHistoryEntryConfig({
    required this.blockRegistry,
    required this.branches,
    required this.liveChrome,
    required this.turnInFlight,
    required this.mobile,
    required this.aiTheme,
    required this.edit,
    required this.hoverEffectsEnabled,
    required this.lastEntryId,
    required this.lastMessageId,
    required this.realTipId,
    required this.liveStatusBlockLast,
    required this.highlightMessageId,
    required this.userAttachmentWorkspaceRoot,
    required this.userAttachmentUsesPosixPaths,
    required this.forkLabel,
    required this.editLabel,
    required this.editSendLabel,
    required this.editCancelLabel,
    required this.previousVersionLabel,
    required this.nextVersionLabel,
    required this.tightenedTipTheme,
    required this.openMobileEdit,
    required this.submitEdit,
    required this.cancelEdit,
    required this.retryEdit,
    this.onOpenUserImage,
    this.onForkFrom,
    this.onSwitchVersion,
    this.onEditUserMessage,
    this.onPickEditAttachments,
    this.liveStatusStartedAt,
    this.clock,
  });

  final TranscriptBlockRegistry blockRegistry;
  final SeatBranches branches;
  final SessionHistoryLiveChrome liveChrome;
  final bool turnInFlight;

  /// Mobile history policy: long-press menu instead of an inline action bar.
  final bool mobile;
  final AiMessageTheme aiTheme;
  final SeatEditCoordinator edit;
  final ValueNotifier<bool> hoverEffectsEnabled;

  /// Id of the last entry in the transcript (message or block).
  final String? lastEntryId;

  /// Id of the last message (blocks excluded).
  final String? lastMessageId;

  /// Last real message, excluding the running footer appended to the tip.
  final String? realTipId;

  /// Whether the transcript ends on the live-status block.
  final bool liveStatusBlockLast;
  final DateTime? liveStatusStartedAt;

  /// Test seam forwarded to the live-status row; production reads the wall
  /// clock.
  final DateTime Function()? clock;
  final String? highlightMessageId;
  final String userAttachmentWorkspaceRoot;
  final bool userAttachmentUsesPosixPaths;
  final String forkLabel;
  final String editLabel;
  final String editSendLabel;
  final String editCancelLabel;
  final String previousVersionLabel;
  final String nextVersionLabel;

  /// Tip theme with a tightened message gap while the running footer owns the
  /// turn's bottom chrome.
  final ThemeData Function(BuildContext context) tightenedTipTheme;
  final Future<void> Function(BuildContext context, AiMessage message)
  openMobileEdit;
  final Future<bool> Function(AiMessage message, String text) submitEdit;
  final VoidCallback cancelEdit;
  final VoidCallback retryEdit;
  final ValueChanged<AiUserMessageImage>? onOpenUserImage;
  final void Function(String commit)? onForkFrom;
  final void Function(String commit)? onSwitchVersion;
  final Future<bool> Function(
    String messageId,
    String text, {
    required bool reopenEditor,
  })?
  onEditUserMessage;
  final Future<List<String>> Function()? onPickEditAttachments;
}

/// One mounted transcript entry: a block, a whole message, or a node-aligned
/// slice of a message ([range] non-null).
class SessionHistoryEntry extends StatelessWidget {
  const SessionHistoryEntry({
    required this.entry,
    required this.config,
    this.range,
    super.key,
  });

  final TranscriptEntry entry;
  final AiPartRange? range;
  final SessionHistoryEntryConfig config;

  @override
  Widget build(BuildContext context) {
    if (entry is BlockEntry) {
      final block = entry as BlockEntry;
      if (block.kind == kTranscriptLiveStatusKind) {
        return SessionLiveStatusRow(
          status: block.payload as SessionLiveStatus,
          clock: config.clock,
          startedAt: config.liveStatusStartedAt,
        );
      }
      return config.blockRegistry.build(context, block);
    }
    final ai = (entry as MessageEntry).message;
    final isFirstSlice = range == null || range!.startsAtMessageStart;
    final isLastSlice =
        range == null ||
        (range!.end >= ai.parts.length && range!.endOffset < 0);
    // Whole messages keep their plain ids; only real slices are suffixed, so
    // the mobile dim/gesture wrappers never collide across slices.
    final sliceSuffix = isFirstSlice && isLastSlice
        ? ''
        : '@${range!.start}+${range!.startOffset}';
    // While a live status sits at the tail, keep the tip message's bottom gap
    // tight so the status reads as the turn's chrome.
    final tightenForRunning =
        config.liveStatusBlockLast && ai.id == config.lastMessageId;
    // Keep the live thinking tail expanded (reasoning followed by tool calls)
    // while the turn streams, so the newest reasoning line stays visible. Once
    // assistant prose starts, the turn ends, or history is opened cold, fold
    // back to the summary row.
    final liveThinkingTail =
        ai.id == config.realTipId &&
        _liveTurnActive(config.liveChrome) &&
        _endsWithThinking(ai) &&
        isLastSlice;
    // The live tip message: tool calls still marked incomplete read as running
    // (spinner + in-progress label) until their result lands.
    final liveTurn =
        ai.id == config.realTipId && _liveTurnActive(config.liveChrome);
    final version = ai.role == AiRole.user
        ? config.branches.turnOf(ai.id)
        : null;
    final editing =
        ai.role == AiRole.user && config.edit.editingMessageId == ai.id;
    final showsVersion = version != null && version.count > 1;
    final previous = version?.previous;
    final next = version?.next;
    final timestampText = formatChatTimestamp(
      ai.createdAt,
      locale: Localizations.localeOf(context).languageCode,
    );
    // A failed or stopped resend leaves one red retry at the left of the
    // bubble, centred on it. The transaction itself is not rendered. The
    // desktop inline editor keeps the draft, so it shows nothing.
    final editOperation = config.edit.operation;
    final showEditRetry =
        editOperation != null &&
        editOperation.messageId == ai.id &&
        editOperation.phase.allowsRetry &&
        config.edit.editingMessageId != ai.id;
    // A new editing session for this message must build a fresh editor State:
    // the old one latched itself as submitted and would ignore the retry. The
    // operation id changes on every submit, including a retry.
    final messageChild = AiMessageView(
      key: ValueKey(
        editing
            ? '${ai.id}:edit:${config.edit.operation?.id}$sliceSuffix'
            : '${ai.id}$sliceSuffix',
      ),
      message: ai,
      partRange: isFirstSlice && isLastSlice ? null : range,
      userAttachmentWorkspaceRoot: config.userAttachmentWorkspaceRoot,
      userAttachmentUsesPosixPaths: config.userAttachmentUsesPosixPaths,
      onOpenUserImage: config.onOpenUserImage,
      timestampText: timestampText,
      actionBarHoverEnabled: config.hoverEffectsEnabled,
      actionBarReveal: ai.id == config.lastEntryId || showsVersion
          ? AiActionBarReveal.always
          : AiActionBarReveal.hover,
      chainOfThoughtAutoExpand:
          liveThinkingTail && config.aiTheme.cotExpandLatestOnOpen,
      liveTurn: liveTurn,
      onFork: version == null || config.onForkFrom == null
          ? null
          : () => config.onForkFrom!(version.commit),
      forkLabel: config.forkLabel,
      editing: !config.mobile && editing,
      onEdit:
          version == null ||
              config.onEditUserMessage == null ||
              !_isPureText(ai)
          ? null
          : config.mobile
          ? () => unawaited(config.openMobileEdit(context, ai))
          : () => config.edit.openEditor(ai.id),
      editLabel: config.editLabel,
      onSubmitEdit: (text) => config.submitEdit(ai, text),
      onCancelEdit: config.cancelEdit,
      onPickEditAttachments: config.onPickEditAttachments,
      editSendLabel: config.editSendLabel,
      editCancelLabel: config.editCancelLabel,
      editInitialText: config.edit.editingMessageId == ai.id
          ? config.edit.draft
          : null,
      versionIndex: showsVersion ? version.index : null,
      versionCount: showsVersion ? version.count : null,
      onPreviousVersion:
          showsVersion && previous != null && config.onSwitchVersion != null
          ? () => config.onSwitchVersion!(previous)
          : null,
      onNextVersion:
          showsVersion && next != null && config.onSwitchVersion != null
          ? () => config.onSwitchVersion!(next)
          : null,
      previousVersionLabel: config.previousVersionLabel,
      nextVersionLabel: config.nextVersionLabel,
      rewindForkEnabled: !config.turnInFlight,
      leadingAction: showEditRetry
          ? EditRetryButton(onRetry: config.retryEdit)
          : null,
    );
    var result = tightenForRunning
        ? Theme(data: config.tightenedTipTheme(context), child: messageChild)
        : messageChild;
    // Chat find current match: ring the bubble so the jump target is obvious
    // even when it is off-center.
    if (isFirstSlice && ai.id == config.highlightMessageId) {
      final cs = Theme.of(context).colorScheme;
      result = Container(
        margin: const EdgeInsets.symmetric(vertical: 2),
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: cs.primary, width: 1.5),
        ),
        child: result,
      );
    }
    final mobileEditingId = config.mobile ? config.edit.editingMessageId : null;
    if (mobileEditingId != null) {
      if (mobileEditingId != ai.id) {
        result = IgnorePointer(
          key: ValueKey('chat-message-dim:${ai.id}$sliceSuffix'),
          ignoring: true,
          child: Opacity(opacity: 0.28, child: result),
        );
      }
      return result;
    }
    if (!config.mobile) return result;

    final canEdit =
        ai.role == AiRole.user &&
        _isPureText(ai) &&
        version != null &&
        config.onEditUserMessage != null;
    final handlers = ChatMessageActionHandlers(
      onEdit: canEdit
          ? () => unawaited(config.openMobileEdit(context, ai))
          : null,
      onFork: version != null && config.onForkFrom != null
          ? () => config.onForkFrom!(version.commit)
          : null,
      onPreviousVersion:
          showsVersion && previous != null && config.onSwitchVersion != null
          ? () => config.onSwitchVersion!(previous)
          : null,
      onNextVersion:
          showsVersion && next != null && config.onSwitchVersion != null
          ? () => config.onSwitchVersion!(next)
          : null,
    );
    result = SelectionContainer.disabled(
      child: GestureDetector(
        key: ValueKey('chat-message-gestures:${ai.id}$sliceSuffix'),
        behavior: HitTestBehavior.translucent,
        onLongPressStart: (details) {
          unawaited(
            showChatMessageActionMenu(
              context,
              globalPosition: details.globalPosition,
              message: ai,
              deliveryFailed: false,
              showsVersion: showsVersion,
              rewindEnabled:
                  AiMessageInteractionScope.maybeRewindEnabled(context) ??
                  !config.turnInFlight,
              handlers: handlers,
            ),
          );
        },
        onTap: canEdit
            ? () => unawaited(config.openMobileEdit(context, ai))
            : null,
        child: result,
      ),
    );
    return result;
  }
}
