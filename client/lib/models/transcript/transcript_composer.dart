import 'package:ai_message_core/ai_message_core.dart';

import 'transcript_anchor.dart';
import 'transcript_overlay.dart';

/// Merges persisted history with ephemeral overlays into the single ordered
/// entry list the transcript renders.
///
/// Ordering is fully declarative:
/// * [TranscriptTopAnchor] entries stack above everything, in ascending
///   [TranscriptOverlay.order].
/// * [TranscriptTailAnchor] entries append below everything, in ascending
///   [TranscriptOverlay.order].
/// * [TranscriptBeforeAnchor] / [TranscriptAfterAnchor] resolve against the
///   current list; an unknown anchor id falls back to the tail.
class TranscriptComposer {
  const TranscriptComposer();

  List<TranscriptEntry> compose({
    required List<TranscriptEntry> history,
    required List<TranscriptOverlay> overlays,
  }) {
    if (overlays.isEmpty) return history;
    final result = [...history];
    final ordered = [...overlays]
      ..sort((a, b) => a.order.compareTo(b.order));

    var topInserted = 0;
    for (final overlay in ordered) {
      final index = switch (overlay.anchor) {
        TranscriptTopAnchor() => topInserted,
        TranscriptTailAnchor() => result.length,
        TranscriptBeforeAnchor(:final entryId) => _indexOf(result, entryId),
        TranscriptAfterAnchor(:final entryId) => _indexAfter(result, entryId),
      };
      final at = index.clamp(0, result.length);
      result.insert(at, overlay.entry);
      if (overlay.anchor is TranscriptTopAnchor) topInserted++;
    }
    return result;
  }

  int _indexOf(List<TranscriptEntry> entries, String id) {
    final index = entries.indexWhere((e) => e.id == id);
    return index < 0 ? entries.length : index;
  }

  int _indexAfter(List<TranscriptEntry> entries, String id) {
    final index = entries.indexWhere((e) => e.id == id);
    return index < 0 ? entries.length : index + 1;
  }
}
