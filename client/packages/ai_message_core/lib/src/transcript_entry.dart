import 'message.dart';

/// One renderable unit in a conversation transcript.
///
/// A transcript is an ordered `List<TranscriptEntry>`. Entries are either real
/// (or synthetic) [MessageEntry]s or non-message UI [BlockEntry]s. Renderers
/// dispatch on the runtime type; nothing needs to know every block kind.
///
/// Keeping blocks out of [AiMessage] avoids faking a chat role for process
/// chrome (worktree creation, provisioning, live indicators) while still letting
/// them share the single ordered, virtualized transcript.
sealed class TranscriptEntry {
  const TranscriptEntry();

  /// Stable identity used for turn grouping, height caching, and reveal.
  String get id;
}

/// A conversation message — persisted history or a synthetic optimistic bubble.
final class MessageEntry extends TranscriptEntry {
  const MessageEntry(this.message);

  final AiMessage message;

  @override
  String get id => message.id;
}

/// A non-message transcript block.
///
/// [kind] selects a host-registered renderer; [payload] is opaque to the view
/// layer so new block kinds never require touching the transcript renderer.
final class BlockEntry extends TranscriptEntry {
  const BlockEntry({
    required this.id,
    required this.kind,
    this.payload,
    this.identity,
  });

  @override
  final String id;

  /// Renderer key. Hosts map it to a widget builder.
  final String kind;

  /// Opaque, host-typed payload handed back to the renderer.
  final Object? payload;

  /// Content fingerprint for render/height cache invalidation. Hosts set a
  /// value that changes whenever the rendered result would; an empty value is
  /// treated as static for the entry's lifetime.
  final String? identity;
}
