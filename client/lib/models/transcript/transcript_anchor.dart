/// Where an overlay entry is inserted into the transcript.
///
/// Anchors are declarative data: a feature picks a position without knowing how
/// the transcript is rendered or virtualized.
sealed class TranscriptAnchor {
  const TranscriptAnchor();
}

/// Above every entry (a persistent prelude step such as worktree creation).
final class TranscriptTopAnchor extends TranscriptAnchor {
  const TranscriptTopAnchor();
}

/// After every entry (a live status pinned to the tip of the conversation).
final class TranscriptTailAnchor extends TranscriptAnchor {
  const TranscriptTailAnchor();
}

/// Immediately before the entry with [entryId]. Falls back to the tail when the
/// anchor entry is absent.
final class TranscriptBeforeAnchor extends TranscriptAnchor {
  const TranscriptBeforeAnchor(this.entryId);

  final String entryId;
}

/// Immediately after the entry with [entryId]. Falls back to the tail when the
/// anchor entry is absent.
final class TranscriptAfterAnchor extends TranscriptAnchor {
  const TranscriptAfterAnchor(this.entryId);

  final String entryId;
}
