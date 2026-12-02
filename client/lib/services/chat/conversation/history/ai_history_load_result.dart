import 'package:teampilot_common/agent_id.dart';
import 'package:ai_message_core/ai_message_core.dart';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Parsed History messages plus inflated subagent attachment index.
class AiHistoryLoadResult {
  const AiHistoryLoadResult({
    required this.messages,
    required this.cli,
    this.subagentAttachments = const {},
    this.hasOlder = false,
    this.cursor,
    this.isComplete = true,
    this.subagentSideIndexDirty = false,
    this.subagentRemovedToolCallIds = const {},
    this.subagentChangedToolCallIds = const {},
  });

  final List<AiMessage> messages;
  final AgentId cli;
  final Map<String, AiSubagentAttachment> subagentAttachments;

  /// True when the parent CLI token is unchanged but a sub-agent side
  /// fingerprint moved — seat-owned lazy previews must refresh on demand.
  final bool subagentSideIndexDirty;

  /// Task calls that dropped out of the transcript (rewind / truncation).
  /// Seats evict these attachments; every other materialized preview is kept
  /// across refreshes so an open subagent view never snaps back to the parent.
  final Set<String> subagentRemovedToolCallIds;

  /// Task calls whose side transcript actually moved (size/mtime) or whose
  /// call signature changed since the last inflate. Seats re-resolve only
  /// these materialized previews instead of every open child.
  final Set<String> subagentChangedToolCallIds;

  /// True when an older page (or an in-memory window) exists beyond [messages].
  final bool hasOlder;

  /// Cursor for [AiHistoryLoader.loadOlder]. Null when [hasOlder] is false.
  final AiHistoryCursor? cursor;

  /// True when [messages] is the full transcript, not only a recent page.
  final bool isComplete;
}
