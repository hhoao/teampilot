import 'package:ai_message_core/ai_message_core.dart';

import 'transcript_anchor.dart';

/// One ephemeral entry a feature wants rendered in the transcript, plus where it
/// belongs.
///
/// The composer resolves [anchor] against the history and returns a single
/// ordered list; the entry itself is already a [TranscriptEntry] (a synthetic
/// [MessageEntry] or a [BlockEntry]).
class TranscriptOverlay {
  const TranscriptOverlay({
    required this.entry,
    required this.anchor,
    this.order = 0,
  });

  final TranscriptEntry entry;
  final TranscriptAnchor anchor;

  /// Tiebreaker among overlays sharing an anchor (ascending).
  final int order;
}
