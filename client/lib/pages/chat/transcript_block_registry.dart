import 'package:ai_message_core/ai_message_core.dart';
import 'package:flutter/widgets.dart';

/// Block kinds the chat transcript knows how to render.
const String kTranscriptWorktreeStepKind = 'transcript.worktreeStep';

/// A user send that failed before its turn landed; renders with a retry action.
const String kTranscriptSendFailureKind = 'transcript.sendFailure';

/// The single tail live-status block (rendered by the thread itself).
const String kTranscriptLiveStatusKind = 'transcript.liveStatus';

/// Renders one [BlockEntry] of a given [BlockEntry.kind].
typedef TranscriptBlockBuilder =
    Widget Function(BuildContext context, BlockEntry entry);

/// Host-supplied mapping from [BlockEntry.kind] to a renderer.
///
/// Adding a new transcript bubble (notice, approval prompt, provisioning step,
/// ...) is: create a [BlockEntry] with a new kind and register a builder. The
/// transcript renderer never changes.
class TranscriptBlockRegistry {
  const TranscriptBlockRegistry(this._builders);

  final Map<String, TranscriptBlockBuilder> _builders;

  Widget build(BuildContext context, BlockEntry entry) {
    final builder = _builders[entry.kind];
    if (builder == null) return const SizedBox.shrink();
    return builder(context, entry);
  }
}
