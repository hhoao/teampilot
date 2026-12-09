import 'dart:async';

import 'package:ai_message_core/ai_message_core.dart';
import 'package:flutter/widgets.dart';

import 'frame_budget.dart';
import 'frozen_size.dart';
import 'part_range.dart';
import 'thread_turns.dart';
import 'tool_call_fold_scope.dart';
import 'turn_height_cache.dart';
import 'turn_mount_keep_alive.dart';

/// Builds one node-aligned slice of [message] (parts `[range.start, range.end)`).
///
/// Only [VirtualThreadViewport.chunkMessageBuilder] callers receive sliced
/// messages; [VirtualThreadViewport.entryBuilder] always gets the whole entry.
typedef ChunkMessageBuilder =
    Widget Function(BuildContext context, AiMessage message, AiPartRange range);

/// How many chunks the ideal window may be separated from the retained window
/// and still keep it mounted.
///
/// Scrolling moves the window one chunk at a time, so retention only matters
/// for contiguous/near windows. A jump further than this (scrollbar drag,
/// chat-find reveal, anchor jump) drops retention: unioning the two windows
/// would mount every chunk in between in a single frame, which is exactly the
/// unbounded mount path chunking exists to remove. The fill and normal
/// mounting repopulate afterwards.
const int kRetainJumpGap = 6;

/// Debug-only counters for the viewport's per-frame measure / resync churn.
///
/// `measures` climbing on a rebuild that changed nothing means every mounted
/// slice is being re-measured again (the streaming regression this guards
/// against); `syncs` climbing faster than measures means the O(chunks) window
/// recompute is running more than once per batch of measurements.
class VirtualThreadViewportDebugStats {
  int measures = 0;
  int syncs = 0;

  /// Slice bodies rebuilt by `_turnBody` (the host builder ran). Climbing while
  /// only the streaming tail grows means earlier slices of the tip message are
  /// being rebuilt needlessly.
  int bodyBuilds = 0;

  /// Slices in the mounted window as of the last [VirtualThreadViewport.build].
  /// A value that keeps climbing while the reader scrolls one direction means
  /// retention (or fill) is growing without bound.
  int mountedSlices = 0;
}

final VirtualThreadViewportDebugStats virtualThreadViewportDebugStats =
    VirtualThreadViewportDebugStats();

class VirtualThreadViewport extends StatefulWidget {
  const VirtualThreadViewport({
    required this.entries,
    required this.scrollController,
    required this.entryBuilder,
    this.header,
    this.overscan = 3,
    this.estimateHeight = 200,

    /// When true, measurement must not request scroll corrections upward.
    this.suppressMeasureScrollCorrection = false,
    this.onMeasureScrollCorrection,

    /// Whether a document-start offset should be treated as "pinned to the
    /// end" (cold open / stick-to-end).
    ///
    /// Distinct from [suppressMeasureScrollCorrection]: the host also suppresses
    /// corrections while anchoring an older page at the *top*, where pixels ~ 0
    /// means "the reader is at the top", not "we want the suffix". Conflating
    /// the two remaps the top offset to the tail and mounts the wrong end.
    /// Null falls back to [suppressMeasureScrollCorrection] for callers that
    /// only carry the single signal.
    this.pinToEnd,

    /// History opens stick-to-end: cold / estimate windows prefer the suffix.
    this.anchorEnd = false,

    /// When false, only spacers (estimated extent) — no message widgets.
    /// Hosts set true after the first jump-to-end so open does not build the
    /// wrong end of the thread under [SingleChildScrollView].
    this.mountTurns = true,

    /// How long recently scrolled-off turns keep their Element in an offstage
    /// freeze cache (Claude DOM-like). [Duration.zero] disables.
    this.keepAliveDuration = Duration.zero,

    /// Cap on offstage cached turns (does not widen the scroll Column).
    this.keepAliveMaxExtra = 12,

  /// Keep recently scrolled-off turns mounted (Claude-like residency while
  /// scrolling), bounded to about one viewport either side of the visible
  /// window. [Duration.zero] disables the offstage freeze cache, not this.
  this.retainMountedTurns = false,

    /// After the first mount window, grow in chunks until every turn in
    /// [entries] is mounted (pagination already bounds the data window).
    ///
    /// Whole-turn mode only. Chunked mode keeps a bounded window instead (see
    /// [retainMountedTurns]) and prefetches at most one cold slice below the
    /// viewport per frame, so it never fills the whole data window.
    this.fillDataWindow = false,

    /// When set, oversized assistant messages are mounted as node-aligned slices
    /// and rendered through this builder instead of [entryBuilder].
    this.chunkMessageBuilder,

    /// When false, [fillDataWindow] stops growing the mount window. Hosts pass
    /// false while the viewport is offstage: it cannot lay out or paint there,
    /// so extra mounted turns are pure deferred work for the return frame.
    /// Growth resumes on the next build with `allowFill: true`. In chunked mode
    /// an open gate still only fills while the list is being scrolled and is not
    /// pinned to the end.
    this.allowFill = true,

    /// Cut point for [buildEntryChunks] — nodes per slice.
    this.chunkTargetNodes = kChunkTargetNodes,

    /// The host's [AiToolCallFoldScope] predicate. Slice boundaries, estimates
    /// and cuttability all follow from how the renderer groups parts, so this
    /// must be the same predicate the host puts in scope above the viewport.
    /// Null folds every tool call (the renderer's historical default).
    this.shouldFold,


    /// Injectable clock (tests); defaults to [DateTime.now].
    this.clock,

    /// When [revealEpoch] changes and [revealMessageId] is non-null and present
    /// in [entries], compute the pixel offset of its turn and call
    /// [onRevealOffset] post-frame (estimate-based until that turn is measured).
    /// Host jumps the scroll controller; the normal measurement-correction path
    /// then refines.
    this.revealMessageId,
    this.revealEpoch = 0,
    this.onRevealOffset,
    this.onVisibleRange,
    this.buildKey,
    this.bodyCacheKey,
    this.bodyCacheKeyForTurn,
    super.key,
  });

  final List<TranscriptEntry> entries;
  final ScrollController scrollController;
  final Widget Function(BuildContext context, TranscriptEntry entry) entryBuilder;
  final Widget? header;
  final int overscan;
  final double estimateHeight;
  final bool suppressMeasureScrollCorrection;
  final bool? pinToEnd;

  /// Optional: host applies pixel delta after height cache changes (load-older
  /// / expand). Must be called post-frame — never from a scroll listener body
  /// that re-enters via jumpTo.
  final void Function(double deltaPixels)? onMeasureScrollCorrection;

  final bool anchorEnd;
  final bool mountTurns;
  final Duration keepAliveDuration;
  final int keepAliveMaxExtra;
  final bool retainMountedTurns;
  final bool fillDataWindow;
  final ChunkMessageBuilder? chunkMessageBuilder;
  final bool allowFill;
  final int chunkTargetNodes;

  /// See constructor docs.
  final AiToolCallFoldPredicate? shouldFold;
  final DateTime Function()? clock;

  /// See constructor docs.
  final String? revealMessageId;
  final int revealEpoch;

  /// Delivered in viewport-space document pixels (header height included). The
  /// host must add its own outer scroll padding (e.g. SingleChildScrollView top
  /// padding) when jumping.
  final void Function(double offset)? onRevealOffset;

  /// Viewport-visible turn range (overscan 0), independent of the mount window.
  final ValueChanged<TurnVisibleRange>? onVisibleRange;

  /// Host-controlled cache key. When it changes (with the same message list
  /// instance), cached `entryBuilder` outputs are invalidated so the builder
  /// re-runs — needed when the host's builder depends on external state such as
  /// a highlight id.
  final Object? buildKey;

  /// Invalidates every cached turn body when it changes (e.g. rewind/fork
  /// busy), unlike [buildKey] which only refreshes the highlighted turn.
  final Object? bodyCacheKey;

  /// Per-turn cache key. Prefer this over [bodyCacheKey]: a version/editor
  /// change in one message should not discard every other turn's body.
  final Object? Function(ThreadTurn turn)? bodyCacheKeyForTurn;

  @override
  State<VirtualThreadViewport> createState() => _VirtualThreadViewportState();
}

class _VirtualThreadViewportState extends State<VirtualThreadViewport> {
  late List<ThreadTurn> _turns;
  List<ThreadChunk> _chunks = const [];
  late TurnHeightCache _cache;
  Map<String, ThreadChunk> _chunkById = const {};
  Map<String, int> _chunkIndexById = const {};
  Map<String, ThreadTurn> _turnById = const {};
  Map<String, double> _estimateByChunkId = const {};
  final Map<String, String> _identityByTurnId = {};
  Map<String, TranscriptEntry> _entryById = const {};

  int _firstIndex = 0;
  int _lastIndex = -1;
  double _paddingTop = 0;
  double _paddingBottom = 0;
  double _headerHeight = 0;

  bool _correctionScheduled = false;
  double _pendingCorrection = 0;

  final Map<String, DateTime> _keepAliveUntil = {};
  List<String> _offstageIds = const [];
  final Map<String, GlobalKey> _turnKeys = {};

  /// Cached message column per chunk — identical [Widget] instances skip
  /// Element rebuild when softReload only changes another turn's content.
  final Map<String, _CachedTurnBody> _builtTurnBody = {};
  final MessageChunkCache _messageChunks = MessageChunkCache();
  Timer? _keepAliveTimer;
  var _fillScheduled = false;

  /// Rolling frame cost of the app; fill growth pauses while it has no headroom.
  final FrameBudget _frameBudget = FrameBudget();
  FrameTimingSampler? _timingSampler;
  Timer? _fillRetryTimer;

  String? _lastRevealMessageId;
  int _lastRevealEpoch = 0;
  int _notifiedVisibleFirst = 0;
  int _notifiedVisibleLast = -1;
  String? _notifiedVisibleTurnId;

  /// Chunks mounted per fill frame — one slice keeps a single layout spike
  /// bounded now that slices are already small.
  static const _fillChunk = 1;

  /// Chunked rendering: oversized turns are sliced, so bodies can be mounted
  /// beyond the visible window. A legacy whole-turn mount cannot grow the
  /// document offscreen, so the guards below only apply in chunked mode.
  bool get _chunked => widget.chunkMessageBuilder != null;

  /// The host pins the offset to the end (stick-to-end / open anchor). While
  /// pinned, the host can only re-pin in a post-frame callback — one painted
  /// frame late — so mounting slices above the viewport would paint that frame
  /// at a shifted offset and snap back on the next one (visible bouncing).
  bool get _pinToEnd =>
      widget.pinToEnd ?? widget.suppressMeasureScrollCorrection;

  bool get _pinnedAtEnd => _chunked && _pinToEnd;

  /// Whether the whole data window may be filled in the background.
  ///
  /// Whole-turn mode only. Chunked mode never fills: its mount window is a
  /// bounded buffer around the visible one ([_retainUnion]) plus at most one
  /// cold slice of prefetch per frame ([_extendDownBudgeted]). Growing it to
  /// the whole data window is what made every frame pay for the distance the
  /// reader had travelled (measured: 3 ms → 10 ms per frame over a 300-frame
  /// upward scroll), and the overscan ring already covers "mount ahead".
  bool get _fillAllowed {
    if (!widget.allowFill) return false;
    if (!widget.fillDataWindow || !widget.mountTurns) return false;
    return !_chunked;
  }

  @override
  void initState() {
    super.initState();
    // Seed the last-seen reveal so the first build (which carries the host's
    // initial request) does not re-fire on the very first frame.
    _lastRevealMessageId = widget.revealMessageId;
    _lastRevealEpoch = widget.revealEpoch;
    _cache = TurnHeightCache(
      estimate: widget.estimateHeight,
      estimateFor: (id) => _estimateByChunkId[id],
    );
    _rebuildTurns(previous: const []);
    _syncVisibleRange();
    if (widget.fillDataWindow && !_chunked) {
      (_timingSampler = FrameTimingSampler(_frameBudget)).start();
    }
    widget.scrollController.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _syncVisibleRange();
    });
  }

  @override
  void didUpdateWidget(covariant VirtualThreadViewport oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scrollController != widget.scrollController) {
      oldWidget.scrollController.removeListener(_onScroll);
      widget.scrollController.addListener(_onScroll);
    }
    if (oldWidget.estimateHeight != widget.estimateHeight) {
      _cache = TurnHeightCache(
        estimate: widget.estimateHeight,
        estimateFor: (id) => _estimateByChunkId[id],
      );
    }
    if (widget.header == null) {
      _headerHeight = 0;
    }
    // A different fold policy moves node boundaries exactly like a different
    // node budget does, so it needs the same measured-height / cached-body drop.
    final granularityChanged =
        oldWidget.chunkTargetNodes != widget.chunkTargetNodes ||
        !identical(oldWidget.shouldFold, widget.shouldFold);
    final chunkModeChanged =
        (oldWidget.chunkMessageBuilder == null) !=
            (widget.chunkMessageBuilder == null) ||
        granularityChanged;
    if (!identical(oldWidget.entries, widget.entries) || chunkModeChanged) {
      final previousChunks = _chunks;
      final previousTurns = _turns;
      final prevFirst = _firstIndex;
      final prevLast = _lastIndex;
      _rebuildTurns(previous: previousTurns, previousChunks: previousChunks);
      // A new granularity moves ranges whose id stays the same (chunk 0 always
      // starts at part 0), so both the measured height and the cached body
      // would still describe the old slice. Drop them; the new ranges
      // re-measure and re-run the builder.
      if (granularityChanged) {
        _cache.invalidateAll();
        _builtTurnBody.clear();
      }
      if ((widget.retainMountedTurns || widget.fillDataWindow) &&
          prevLast >= prevFirst &&
          previousChunks.isNotEmpty) {
        _remapRetainWindow(
          previousChunks: previousChunks,
          prevFirst: prevFirst,
          prevLast: prevLast,
        );
      } else if (widget.retainMountedTurns || widget.fillDataWindow) {
        _firstIndex = 0;
        _lastIndex = -1;
        _fillScheduled = false;
      }
    }
    _syncVisibleRange();
    if (widget.revealMessageId != _lastRevealMessageId ||
        widget.revealEpoch != _lastRevealEpoch) {
      _lastRevealMessageId = widget.revealMessageId;
      _lastRevealEpoch = widget.revealEpoch;
      final targetId = widget.revealMessageId;
      final onOffset = widget.onRevealOffset;
      if (targetId != null && onOffset != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          final turnIndex = _chunks.indexWhere(
            (c) => c.entryIds.contains(targetId),
          );
          if (turnIndex < 0) return;
          onOffset(_headerHeight + _cache.offsetBefore(_chunks, turnIndex));
        });
      }
    }
  }

  @override
  void dispose() {
    _keepAliveTimer?.cancel();
    _fillRetryTimer?.cancel();
    _timingSampler?.dispose();
    widget.scrollController.removeListener(_onScroll);
    super.dispose();
  }

  void _rebuildTurns({
    required List<ThreadTurn> previous,
    List<ThreadChunk> previousChunks = const [],
  }) {
    _turns = reuseTurnsIfSameMembership(
      previous: previous,
      entries: widget.entries,
    );
    // Host builders often close over tip/lastId chrome. Membership changes
    // (append/prepend) can restyle neighbors without changing message content;
    // invalidate only the affected turns plus the tip boundary instead of the
    // whole cache (clearing every cached body re-ran entryBuilder for all
    // mounted turns on each appended message).
    if (!identical(_turns, previous)) {
      _invalidateChangedTurnBodies(previous);
    }
    // Snapshot the previous entry map BEFORE overwriting it so we can detect
    // which entry objects changed (reference-comparison — entries are immutable,
    // so a new object for the same id means content changed).
    final prevEntriesById = _entryById;
    _entryById = {for (final e in widget.entries) e.id: e};
    final liveIds = <String>{};
    // Turns whose content identity changed; their chunk heights are invalidated
    // once the new chunk list exists (only ranges that actually moved).
    final staleTurnIds = <String>{};
    // Build a quick lookup of previous turns by id so we can skip identity
    // recomputation for turns that are unchanged (identical object + unchanged
    // message references + not the streaming tip).
    final prevById = <String, ThreadTurn>{for (final t in previous) t.id: t};
    final tipId = _turns.isNotEmpty ? _turns.last.id : null;
    for (final turn in _turns) {
      liveIds.add(turn.id);
      // Identities only detect *changes*. Populating them on the first build
      // hashes every part payload of the whole transcript on the open frame;
      // `_turnBody` computes one lazily for chunks that have no recorded
      // identity yet.
      if (previous.isEmpty) continue;
      final prev = prevById[turn.id];
      // Unchanged turn object with all messages still the same objects: skip the
      // O(messages-in-turn) identity recomputation. Always recompute the tip
      // turn — streaming appends/edits create new message objects for the same
      // IDs. Also fall through to recompute when any message reference changed
      // (content edits replace the AiMessage object for a given id).
      if (identical(turn, prev) && turn.id != tipId) {
        var allEntriesSame = true;
        for (final id in turn.entryIds) {
          if (!identical(_entryById[id], prevEntriesById[id])) {
            allEntriesSame = false;
            break;
          }
        }
        if (allEntriesSame) continue;
      }
      final identity = turnContentIdentity(
        turn,
        widget.entries,
        entryById: _entryById,
      );
      final previousIdentity = _identityByTurnId[turn.id];
      if (previousIdentity != null && previousIdentity != identity) {
        staleTurnIds.add(turn.id);
      }
      _identityByTurnId[turn.id] = identity;
    }
    _identityByTurnId.removeWhere((id, _) => !liveIds.contains(id));
    _turnById = {for (final t in _turns) t.id: t};
    final chunksUnchanged = _rebuildChunks();
    if (staleTurnIds.isEmpty) return;
    // When the chunk list is instance-identical (the streaming tail reused its
    // partition), no chunk's range moved, so the range-move invalidation below
    // can only be a no-op — skip the O(all chunks) map build and scan it would
    // otherwise pay on every streamed token.
    if (chunksUnchanged) return;
    // Streaming appends grow the last slice's range but leave earlier slices
    // untouched. Invalidate only chunks whose range moved; pure content edits
    // re-measure through _MeasuredBox's size-change notification.
    final previousChunkById = {for (final c in previousChunks) c.id: c};
    for (final id in staleTurnIds) {
      for (final chunk in _chunks) {
        if (chunk.turnId != id) continue;
        final prev = previousChunkById[chunk.id];
        if (prev == null ||
            prev.partEnd != chunk.partEnd ||
            prev.endOffset != chunk.endOffset) {
          _cache.invalidate(chunk.id);
        }
      }
    }
  }

  /// Rebuilds the virtualized item list: one chunk per turn in legacy mode
  /// ([VirtualThreadViewport.chunkMessageBuilder] == null), otherwise
  /// node-aligned slices of every message.
  ///
  /// Returns true when the new list is instance-identical to the previous one
  /// (the streaming tail reused its partition), so callers can skip work that
  /// only depends on a chunk's range changing.
  bool _rebuildChunks() {
    final next = widget.chunkMessageBuilder == null
        ? buildTurnChunks(_turns)
        : buildEntryChunks(
            widget.entries,
            // Reuse the turns and entry map _rebuildTurns already built this
            // frame instead of re-running both O(entries) passes per token.
            turns: _turns,
            entryById: _entryById,
            targetNodes: widget.chunkTargetNodes,
            cache: _messageChunks,
            shouldFold: widget.shouldFold,
          );
    // Streaming reuses the tip message's chunks, so `next` often holds the same
    // chunk instances in the same order. Rebuilding the three lookup maps over
    // every chunk on every token is pure churn in that case; skip it.
    final same =
        _chunks.length == next.length &&
        _sameChunkInstances(_chunks, next);
    _chunks = next;
    if (same) return true;
    _chunkById = {for (final c in _chunks) c.id: c};
    // Measurement asks for a chunk's index on every laid-out slice; scanning
    // the list there is O(chunks) per slice, i.e. O(chunks²) over a full fill.
    _chunkIndexById = {
      for (var i = 0; i < _chunks.length; i++) _chunks[i].id: i,
    };
    _estimateByChunkId = {
      for (final c in _chunks)
        if (c.estimate > 0) c.id: c.estimate,
    };
    final liveIds = _chunkById.keys.toSet();
    _keepAliveUntil.removeWhere((id, _) => !liveIds.contains(id));
    _turnKeys.removeWhere((id, _) => !liveIds.contains(id));
    _builtTurnBody.removeWhere((id, _) => !liveIds.contains(id));
    return false;
  }

  static bool _sameChunkInstances(
    List<ThreadChunk> a,
    List<ThreadChunk> b,
  ) {
    for (var i = 0; i < a.length; i++) {
      if (!identical(a[i], b[i])) return false;
    }
    return true;
  }

  /// Removes cached chunk bodies whose turn membership changed, plus the tip
  /// boundary. Unchanged turns keep their cached [Widget]s and skip
  /// [VirtualThreadViewport.entryBuilder] entirely.
  void _invalidateChangedTurnBodies(List<ThreadTurn> previous) {
    final prevById = <String, ThreadTurn>{for (final t in previous) t.id: t};
    final stale = <String>{};
    for (final turn in _turns) {
      final prev = prevById[turn.id];
      if (prev == null || prev.entryIds.length != turn.entryIds.length) {
        stale.add(turn.id);
        continue;
      }
      for (var i = 0; i < turn.entryIds.length; i++) {
        if (prev.entryIds[i] != turn.entryIds[i]) {
          stale.add(turn.id);
          break;
        }
      }
    }
    if (_turns.isEmpty) return;
    // Tip boundary: the host's entryBuilder closes over tip/lastId chrome
    // (action bar reveal, tighten-for-running), so the last two turns restyle
    // even when their membership is unchanged — e.g. a new user turn appended
    // after the previous tip.
    stale.add(_turns.last.id);
    if (_turns.length >= 2) {
      stale.add(_turns[_turns.length - 2].id);
    }
    if (stale.isEmpty) return;
    _builtTurnBody.removeWhere((id, _) {
      final chunk = _chunkById[id];
      return chunk != null && stale.contains(chunk.turnId);
    });
  }

  void _onScroll() {
    // Never jumpTo here — only remount when the visible window changes.
    _syncVisibleRange();
  }

  void _notifyVisibleRange(TurnVisibleRange chunkRange) {
    final cb = widget.onVisibleRange;
    if (cb == null) return;
    final visible = _logicalTurnRange(chunkRange);
    final turnId =
        visible.lastIndex < visible.firstIndex ||
            visible.firstIndex < 0 ||
            visible.firstIndex >= _turns.length
        ? null
        : _turns[visible.firstIndex].id;
    if (visible.firstIndex == _notifiedVisibleFirst &&
        visible.lastIndex == _notifiedVisibleLast &&
        turnId == _notifiedVisibleTurnId) {
      return;
    }
    _notifiedVisibleFirst = visible.firstIndex;
    _notifiedVisibleLast = visible.lastIndex;
    _notifiedVisibleTurnId = turnId;
    cb(visible);
  }

  /// Maps a chunk-space range back to the logical turn indices hosts consume.
  TurnVisibleRange _logicalTurnRange(TurnVisibleRange range) {
    if (range.lastIndex < range.firstIndex || _chunks.isEmpty) return range;
    final first = range.firstIndex.clamp(0, _chunks.length - 1);
    final last = range.lastIndex.clamp(0, _chunks.length - 1);
    return TurnVisibleRange(
      firstIndex: _chunks[first].turnIndex,
      lastIndex: _chunks[last].turnIndex,
      paddingTop: range.paddingTop,
      paddingBottom: range.paddingBottom,
    );
  }

  /// Scroll offset in turn-space (turns start after the optional header).
  double _scrollPixelsInTurnSpace(double documentPixels) {
    final inTurn = documentPixels - _headerHeight;
    return inTurn < 0 ? 0.0 : inTurn;
  }

  void _onHeaderMeasured(double height) {
    if (!mounted) return;
    if (height <= 0) {
      if (_headerHeight == 0) return;
      _headerHeight = 0;
      _syncVisibleRange();
      return;
    }
    if ((height - _headerHeight).abs() < 0.5) return;
    _headerHeight = height;
    _syncVisibleRange();
  }

  Set<String> _idealIds(TurnVisibleRange range) {
    if (range.lastIndex < range.firstIndex || _chunks.isEmpty) {
      return {};
    }
    // Streamed turns are replaced (not only appended) between the frame that
    // computed [range] and this update, so a stale index can point past the
    // current list. Clamp before indexing: an exception here blanks the whole
    // message viewport (red error box) instead of showing the assistant reply.
    final first = range.firstIndex.clamp(0, _chunks.length - 1).toInt();
    final last = range.lastIndex.clamp(0, _chunks.length - 1).toInt();
    final ids = <String>{};
    for (var i = first; i <= last; i++) {
      ids.add(_chunks[i].id);
    }
    return ids;
  }

  /// Visible window derived from the document end instead of the document start.
  ///
  /// While the host pins the offset to the end, layout still reflects the
  /// previous frame's paddings, so walking forward from an estimated prefix can
  /// include one slice above the viewport. Walking back from the tail is exact
  /// because the end is aligned with the viewport bottom.
  TurnVisibleRange _tailVisibleRange(
    double viewportHeight, {
    int overscan = 0,
  }) {
    if (_chunks.isEmpty) {
      return const TurnVisibleRange(
        firstIndex: 0,
        lastIndex: -1,
        paddingTop: 0,
        paddingBottom: 0,
      );
    }
    final last = _chunks.length - 1;
    var first = last;
    var acc = 0.0;
    for (var i = last; i >= 0; i--) {
      first = i;
      acc += _cache.heightOf(_chunks[i].id);
      if (acc >= viewportHeight) break;
    }
    if (overscan > 0) {
      first = (first - overscan).clamp(0, last);
    }
    return TurnVisibleRange(
      firstIndex: first,
      lastIndex: last,
      paddingTop: _cache.offsetBefore(_chunks, first),
      paddingBottom: 0,
    );
  }

  void _syncVisibleRange() {
    if (!mounted) return;
    assert(() {
      virtualThreadViewportDebugStats.syncs++;
      return true;
    }());
    TurnVisibleRange range;
    final controller = widget.scrollController;
    var offstageChanged = false;

    if (!widget.mountTurns) {
      // Estimated full extent only — lets the host jumpTo end before mounting.
      _keepAliveUntil.clear();
      _offstageIds = const [];
      _keepAliveTimer?.cancel();
      _keepAliveTimer = null;
      range = TurnVisibleRange(
        firstIndex: 0,
        lastIndex: -1,
        paddingTop: 0,
        paddingBottom: _cache.totalExtent(_chunks),
      );
      _notifyVisibleRange(range);
      offstageChanged = true;
    } else if (controller.hasClients &&
        controller.position.hasViewportDimension) {
      final position = controller.position;
      var scrollPixels = position.pixels;
      // Only while stick-to-end: first layout may still be at 0 while we intend
      // the bottom. Do NOT remap pixels<=1 after the user scrolls to the top —
      // that mounts the suffix under a huge paddingTop and paints a blank frame.
      final stickToEnd = _pinToEnd;
      final pinnedToEnd =
          stickToEnd &&
          widget.anchorEnd &&
          position.maxScrollExtent > 0 &&
          scrollPixels <= 1.0;
      if (pinnedToEnd) {
        scrollPixels = position.maxScrollExtent;
      }
      // While fill is gated (cold open), mount only what the viewport shows. The
      // pre-layout window already carries the "viewport + 1 chunk" budget; any
      // overscan here would grow with every measured slice even though the fill
      // itself is blocked. While pinned at the end it stays off too: the
      // overscan ring above the viewport is exactly the offscreen growth the
      // post-paint re-pin cannot compensate.
      //
      // Slices above the viewport are never mounted ahead of the viewport in
      // chunked mode. A slice's pre-measure estimate is only a guess; mounting
      // it above the viewport replaces that guess with its real height, and the
      // document above the offset changes after the frame was painted — the
      // host can only compensate a frame later (a visible jump then snap). A
      // slice above the viewport is therefore only ever mounted once it is
      // actually visible; the tail side is safe because growth there never
      // moves the content on screen.
      final mountOverscan =
          widget.allowFill && !_pinnedAtEnd ? widget.overscan : 0;
      final aboveOverscan = _chunked ? 0 : mountOverscan;
      // Chunked mode with a retained buffer does not stack the host overscan on
      // top of it. The host overscan counts whole turns; a slice is a fraction
      // of one, so `overscan` slices below the window are several viewports of
      // live markdown that is neither visible nor about to be — and each mounted
      // slice costs layout and paint on every frame (measured: ~0.45 ms per
      // slice per frame in debug). [_retainUnion] already keeps a viewport of
      // measured slices on that side, and mounting a slice one frame before it
      // enters the viewport only moves the same build into an equally busy
      // frame (measured: no change in mount count, ~20% more total scroll cost).
      final belowOverscan =
          _chunked && widget.retainMountedTurns ? 0 : mountOverscan;
      // Viewport-visible range is independent of overscan / retain / fill.
      // Report it from current scroll pixels before widening the mount window.
      _notifyVisibleRange(
        pinnedToEnd
            // End-aligned: walk back from the tail. Estimates in the unmounted
            // prefix are much rougher than measured slices, and the layout is
            // still one frame behind the cache while the host pins the offset,
            // so a prefix walk reports a window one slice too wide.
            ? _tailVisibleRange(position.viewportDimension)
            : _cache.visibleRange(
                turns: _chunks,
                scrollPixels: _scrollPixelsInTurnSpace(scrollPixels),
                viewportHeight: position.viewportDimension,
                overscan: 0,
              ),
      );
      // The cold-open budget only limits how many unmeasured slices may layout
      // before the user is involved. Once fill is armed every visible slice has
      // to mount: trimming a slice inside the viewport paints its estimate as
      // blank padding instead, which shows as a jump when it later measures.
      range = pinnedToEnd
          ? _tailVisibleRange(
              position.viewportDimension,
              overscan: aboveOverscan,
            )
          : _cache.visibleRange(
              turns: _chunks,
              scrollPixels: _scrollPixelsInTurnSpace(scrollPixels),
              viewportHeight: position.viewportDimension,
              overscan: aboveOverscan,
            );
      if (!widget.allowFill || !_chunked) {
        range = _cache.clampUnmeasuredMounts(
          turns: _chunks,
          range: range,
          maxUnmeasured: _coldMountLimit,
          preferEnd: stickToEnd || _scrolledNearEnd(scrollPixels),
        );
      }
      range = _chunked && widget.allowFill
          ? _extendDownBudgeted(range, belowOverscan)
          : _extendDown(range, belowOverscan);
      if (widget.retainMountedTurns || widget.fillDataWindow) {
        range = _retainUnion(range);
      }
      // Offstage TTL is redundant when we retain/fill the data window.
      if (!widget.retainMountedTurns && !widget.fillDataWindow) {
        offstageChanged = _syncOffstageCache(range);
      } else if (_offstageIds.isNotEmpty || _keepAliveUntil.isNotEmpty) {
        _keepAliveUntil.clear();
        _offstageIds = const [];
        _keepAliveTimer?.cancel();
        _keepAliveTimer = null;
        offstageChanged = true;
      }
      if (widget.fillDataWindow) {
        _scheduleFillDataWindow();
      }
    } else if (_chunks.isEmpty) {
      range = const TurnVisibleRange(
        firstIndex: 0,
        lastIndex: -1,
        paddingTop: 0,
        paddingBottom: 0,
      );
      _notifyVisibleRange(range);
    } else {
      // Until first layout: mount a small window at the anchored end.
      final count = _coldMountLimit.clamp(1, _chunks.length);
      if (widget.anchorEnd) {
        final first = _chunks.length - count;
        range = TurnVisibleRange(
          firstIndex: first,
          lastIndex: _chunks.length - 1,
          paddingTop: _cache.offsetBefore(_chunks, first),
          paddingBottom: 0,
        );
      } else {
        final last = count - 1;
        range = TurnVisibleRange(
          firstIndex: 0,
          lastIndex: last,
          paddingTop: 0,
          paddingBottom:
              _cache.totalExtent(_chunks) -
              _cache.offsetBefore(_chunks, last + 1),
        );
      }
    }

    final rangeChanged =
        range.firstIndex != _firstIndex ||
        range.lastIndex != _lastIndex ||
        range.paddingTop != _paddingTop ||
        range.paddingBottom != _paddingBottom;
    if (!rangeChanged && !offstageChanged) return;

    setState(() {
      _firstIndex = range.firstIndex;
      _lastIndex = range.lastIndex;
      _paddingTop = range.paddingTop;
      _paddingBottom = range.paddingBottom;
    });
  }

  DateTime get _now => widget.clock?.call() ?? DateTime.now();

  /// Keep already-mounted chunks pinned across list membership changes (e.g.
  /// load-older prepend) by remapping chunk ids to the new index range.
  void _remapRetainWindow({
    required List<ThreadChunk> previousChunks,
    required int prevFirst,
    required int prevLast,
  }) {
    final pinnedIds = <String>{};
    for (var i = prevFirst; i <= prevLast; i++) {
      if (i >= 0 && i < previousChunks.length) {
        pinnedIds.add(previousChunks[i].id);
      }
    }
    if (pinnedIds.isEmpty || _chunks.isEmpty) {
      _firstIndex = 0;
      _lastIndex = -1;
      _fillScheduled = false;
      return;
    }

    var first = _chunks.length;
    var last = -1;
    for (var i = 0; i < _chunks.length; i++) {
      if (!pinnedIds.contains(_chunks[i].id)) continue;
      if (i < first) first = i;
      if (i > last) last = i;
    }
    if (last < first) {
      _firstIndex = 0;
      _lastIndex = -1;
    } else {
      _firstIndex = first;
      _lastIndex = last;
      _paddingTop = _cache.offsetBefore(_chunks, first);
      _paddingBottom =
          _cache.totalExtent(_chunks) - _cache.offsetBefore(_chunks, last + 1);
    }
    // Allow fill to grow into newly prepended turns only.
    _fillScheduled = false;
  }

  /// Widens [range] towards the document end only.
  ///
  /// Growth below the viewport never moves content that is already on screen,
  /// so prefetching in that direction is free; the opposite direction replaces
  /// estimates above the offset and shifts the viewport (see
  /// [_syncVisibleRange]).
  TurnVisibleRange _extendDown(TurnVisibleRange range, int extra) {
    if (extra <= 0 || _chunks.isEmpty) return range;
    if (range.lastIndex < range.firstIndex) return range;
    final last = (range.lastIndex + extra).clamp(
      range.lastIndex,
      _chunks.length - 1,
    );
    if (last == range.lastIndex) return range;
    return TurnVisibleRange(
      firstIndex: range.firstIndex,
      lastIndex: last,
      paddingTop: range.paddingTop,
      paddingBottom:
          _cache.totalExtent(_chunks) - _cache.offsetBefore(_chunks, last + 1),
    );
  }

  /// Extends [range] downward by measured slices plus at most one cold slice.
  ///
  /// While fill is armed the mount window reaches [overscan] slices below the
  /// viewport. Mounting every one of them cold in the same frame lays out
  /// several unmeasured slices at once — the single-frame spike this feature
  /// exists to avoid (it lands on the first scroll that arms the gate). Measured
  /// slices only reuse cached heights, so only cold ones are budgeted; the fill
  /// continues one slice per frame.
  TurnVisibleRange _extendDownBudgeted(TurnVisibleRange range, int extra) {
    if (extra <= 0 || _chunks.isEmpty) return range;
    if (range.lastIndex < range.firstIndex) return range;
    final stop = (range.lastIndex + extra).clamp(
      range.lastIndex,
      _chunks.length - 1,
    );
    var last = range.lastIndex;
    var cold = 0;
    while (last < stop) {
      final next = last + 1;
      if (!_cache.isMeasured(_chunks[next].id)) {
        if (cold >= 1) break;
        cold++;
      }
      last = next;
    }
    if (last == range.lastIndex) return range;
    return TurnVisibleRange(
      firstIndex: range.firstIndex,
      lastIndex: last,
      paddingTop: range.paddingTop,
      paddingBottom:
          _cache.totalExtent(_chunks) - _cache.offsetBefore(_chunks, last + 1),
    );
  }

  TurnVisibleRange _retainUnion(TurnVisibleRange ideal) {
    if (_lastIndex < _firstIndex || _chunks.isEmpty) return ideal;
    // A far jump is not adjacency: unioning the ideal window with the retained
    // one would mount every chunk in between in this frame (see
    // [kRetainJumpGap]). Drop retention and let fill / normal mounting
    // repopulate; contiguous and near ranges keep the current behavior.
    if (ideal.firstIndex - _lastIndex > kRetainJumpGap ||
        _firstIndex - ideal.lastIndex > kRetainJumpGap) {
      return ideal;
    }
    // Bounded residency. An unbounded union keeps every slice the reader has
    // passed mounted, so each frame pays for the whole distance travelled: a
    // 300-frame upward scroll grew from ~3 ms to ~10 ms per frame (measured),
    // and the retained set never shrinks again for the session. Extending only
    // within a pixel budget keeps the scroll-back hit rate without the growth.
    // Walk outward from the ideal window, not from the retained edge: that is
    // O(buffer), not O(distance scrolled).
    final extra = _retainExtraPixels;
    var first = ideal.firstIndex;
    var span = 0.0;
    while (first > _firstIndex) {
      final h = _cache.heightOf(_chunks[first - 1].id);
      if (span + h > extra) break;
      span += h;
      first--;
    }
    var last = ideal.lastIndex;
    span = 0.0;
    while (last < _lastIndex && last + 1 < _chunks.length) {
      final h = _cache.heightOf(_chunks[last + 1].id);
      if (span + h > extra) break;
      span += h;
      last++;
    }
    if (first == ideal.firstIndex && last == ideal.lastIndex) return ideal;
    return TurnVisibleRange(
      firstIndex: first,
      lastIndex: last,
      paddingTop: _cache.offsetBefore(_chunks, first),
      paddingBottom:
          _cache.totalExtent(_chunks) - _cache.offsetBefore(_chunks, last + 1),
    );
  }

  /// Pixels of already-mounted content retained outside the ideal window on
  /// each side (see [_retainUnion]).
  ///
  /// Only chunked mode bounds the buffer. There the retained slices are full
  /// markdown bodies that lay out per frame, so an unbounded union makes every
  /// frame pay for the whole distance travelled (measured: 3 ms → 10 ms per
  /// frame over a 300-frame upward scroll). Legacy whole-turn retention keeps
  /// the previous unbounded union: those hosts mount the pagination window
  /// deliberately and rely on it surviving a jump, and a whole turn is not
  /// sliced, so there is no per-frame slice layout to compound.
  double get _retainExtraPixels {
    if (!_chunked) return double.infinity;
    final controller = widget.scrollController;
    if (controller.hasClients && controller.position.hasViewportDimension) {
      return controller.position.viewportDimension;
    }
    return widget.estimateHeight * 4;
  }

  void _scheduleFillDataWindow() {
    if (!_fillAllowed) return;
    if (_chunks.isEmpty) return;
    if (_lastIndex >= _firstIndex &&
        _firstIndex <= 0 &&
        _lastIndex >= _chunks.length - 1) {
      return;
    }
    if (_fillScheduled) return;
    // No frame headroom: back off instead of compounding jank, then re-enter
    // through the normal sync once the rolling p90 has recovered.
    if (!_frameBudget.hasHeadroom) {
      _fillRetryTimer?.cancel();
      _fillRetryTimer = Timer(const Duration(milliseconds: 48), () {
        if (!mounted) return;
        _syncVisibleRange();
      });
      return;
    }
    _fillScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _fillScheduled = false;
      // The scroll may have ended between scheduling and this callback: a fill
      // step at rest is exactly the frame that paints displaced.
      if (!mounted || !_fillAllowed) return;
      if (_chunks.isEmpty) return;

      var first = _firstIndex;
      var last = _lastIndex;
      if (last < first) {
        // Seed from current pin emptiness — sync will have set a cold window.
        return;
      }
      final beforeFirst = first;
      final beforeLast = last;
      // One edge per frame keeps fill spikes smaller (test62). Chunked mode
      // grows the tail only: mounting slices above the viewport ahead of the
      // user replaces their estimates with real heights and shifts the frame.
      if (!_chunked && first > 0) {
        first = (first - _fillChunk).clamp(0, first);
      } else if (last < _chunks.length - 1) {
        last = (last + _fillChunk).clamp(last, _chunks.length - 1);
      }
      if (first == beforeFirst && last == beforeLast) return;

      setState(() {
        _firstIndex = first;
        _lastIndex = last;
        _paddingTop = _cache.offsetBefore(_chunks, first);
        _paddingBottom =
            _cache.totalExtent(_chunks) -
            _cache.offsetBefore(_chunks, last + 1);
      });
      if (first > 0 || last < _chunks.length - 1) {
        _scheduleFillDataWindow();
      }
    });
  }

  /// Parks departed chunks in an offstage freeze cache; does not widen [ideal].
  bool _syncOffstageCache(TurnVisibleRange ideal) {
    final previousIdeal = _idealIds(
      TurnVisibleRange(
        firstIndex: _firstIndex,
        lastIndex: _lastIndex,
        paddingTop: _paddingTop,
        paddingBottom: _paddingBottom,
      ),
    );
    final now = _now;
    final result = syncOffstageTurnCache(
      turns: _chunks,
      idealIds: _idealIds(ideal),
      previousIdealIds: previousIdeal,
      keepAliveUntil: _keepAliveUntil,
      now: now,
      ttl: widget.keepAliveDuration,
      maxCached: widget.keepAliveMaxExtra,
    );
    _scheduleKeepAliveTick(result.nextExpiry, now);
    final idsChanged =
        result.offstageIds.length != _offstageIds.length ||
        !_listEquals(result.offstageIds, _offstageIds);
    if (idsChanged) {
      // Drop keys for fully evicted chunks so Elements dispose.
      final live = {..._idealIds(ideal), ...result.offstageIds};
      _turnKeys.removeWhere((id, _) => !live.contains(id));
      _offstageIds = result.offstageIds;
    }
    return result.changed || idsChanged;
  }

  bool _listEquals(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  void _scheduleKeepAliveTick(DateTime? nextExpiry, DateTime now) {
    _keepAliveTimer?.cancel();
    _keepAliveTimer = null;
    if (nextExpiry == null) return;
    final delay = nextExpiry.difference(now);
    if (delay <= Duration.zero) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _syncVisibleRange();
      });
      return;
    }
    _keepAliveTimer = Timer(delay, () {
      if (!mounted) return;
      _syncVisibleRange();
    });
  }

  /// Max chunks mounted while heights are still estimates.
  ///
  /// Sliced chunks are cheaper to measure than whole turns, so cold opens keep
  /// the budget at "viewport + 1 chunk" instead of the overscan width.
  int get _coldMountLimit {
    if (widget.chunkMessageBuilder != null) return 2;
    return widget.overscan < 1 ? 1 : widget.overscan;
  }

  bool _scrolledNearEnd(double documentPixels) {
    final controller = widget.scrollController;
    if (!controller.hasClients) return widget.anchorEnd;
    final max = controller.position.maxScrollExtent;
    if (max <= 0) return widget.anchorEnd;
    return max - documentPixels <= controller.position.viewportDimension;
  }

  void _onTurnMeasured(String chunkId, double height) {
    if (!mounted) return;
    if (height <= 0) return;
    final wasMeasured = _cache.isMeasured(chunkId);
    final before = _cache.heightOf(chunkId);
    _cache.setMeasured(chunkId, height);
    final after = _cache.heightOf(chunkId);
    final delta = after - before;
    // A re-measure of an already-measured slice at (nearly) the same height
    // changes neither its height nor its measured flag, so the window the
    // O(chunks) resync would compute is identical — skip it.
    if (wasMeasured && delta.abs() < 0.5) return;

    if (delta.abs() >= 0.5) {
      final turnIndex = _chunkIndexById[chunkId] ?? -1;
      if (turnIndex >= 0) {
        // Start of this chunk (heights of chunks before it); own height excluded.
        final turnStart = _cache.offsetBefore(_chunks, turnIndex);
        final scrollInTurn = widget.scrollController.hasClients
            ? _scrollPixelsInTurnSpace(widget.scrollController.position.pixels)
            : 0.0;
        // Only correct when the turn really ends above the viewport top. Test
        // the measured height, not the previous estimate: an unmeasured turn
        // swallowed the tip and looked "fully above" while most of it was on
        // screen, so its growth dragged the reading position to the end.
        final fullyAbove = turnStart + after <= scrollInTurn;
        if (!widget.suppressMeasureScrollCorrection &&
            fullyAbove &&
            widget.onMeasureScrollCorrection != null) {
          _pendingCorrection += delta;
          _scheduleCorrection();
        }
      }
    }

    _syncVisibleRange();
  }

  void _scheduleCorrection() {
    if (_correctionScheduled) return;
    _correctionScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _correctionScheduled = false;
      final delta = _pendingCorrection;
      _pendingCorrection = 0;
      if (delta.abs() < 0.5) return;
      if (widget.suppressMeasureScrollCorrection) return;
      widget.onMeasureScrollCorrection?.call(delta);
    });
  }

  GlobalKey _keyFor(String turnId) =>
      _turnKeys.putIfAbsent(turnId, GlobalKey.new);

  Widget _turnBody(ThreadChunk chunk) {
    final highlightInChunk =
        widget.buildKey != null && chunk.entryIds.contains(widget.buildKey);
    final turnIdentity =
        _identityByTurnId[chunk.turnId] ?? _rememberTurnIdentity(chunk.turnId);
    final chrome = Object.hash(
      highlightInChunk ? widget.buildKey : null,
      widget.bodyCacheKey,
      widget.bodyCacheKeyForTurn?.call(chunk),
    );
    final cached = _builtTurnBody[chunk.id];
    // Fast path: the whole turn is unchanged, so every slice in it is too. This
    // keeps the non-tip turns O(1) per slice on every streamed token.
    if (cached != null &&
        cached.chrome == chrome &&
        cached.turnIdentity == turnIdentity) {
      return cached.child;
    }
    // The turn changed — normally the streaming tip. Rebuild only the slices
    // whose own rendered content changed: the earlier slices of a growing
    // message keep their parts, so their bodies stay cached. A slice that cuts
    // through the growing text part compares its sliced substring, not the whole
    // part, so its untouched fragments do not rebuild either.
    final identity = Object.hash(
      chrome,
      _chunkContentHash(chunk, turnIdentity),
    );
    if (cached != null && cached.identity == identity) {
      _builtTurnBody[chunk.id] = _CachedTurnBody(
        identity: identity,
        turnIdentity: turnIdentity,
        chrome: chrome,
        child: cached.child,
      );
      return cached.child;
    }
    final children = <Widget>[];
    final chunkBuilder = widget.chunkMessageBuilder;
    if (chunk.messageId != null && chunkBuilder != null) {
      final entry = _entryById[chunk.entryIds.first];
      if (entry is MessageEntry) {
        children.add(chunkBuilder(context, entry.message, chunk.partRange));
      }
    } else {
      for (final id in chunk.entryIds) {
        if (_entryById[id] case final entry?) {
          children.add(widget.entryBuilder(context, entry));
        }
      }
    }
    final child = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
    assert(() {
      virtualThreadViewportDebugStats.bodyBuilds++;
      return true;
    }());
    _builtTurnBody[chunk.id] = _CachedTurnBody(
      identity: identity,
      turnIdentity: turnIdentity,
      chrome: chrome,
      child: child,
    );
    return child;
  }

  /// Content hash of the parts a single chunk renders, plus the message
  /// metadata that styles them.
  ///
  /// Keying bodies per chunk (instead of per turn) is what lets the earlier
  /// slices of a streaming message keep their cached widget while only the
  /// growing tail slice rebuilds. A slice renders `parts[partStart..partEnd)`
  /// with the first/last part trimmed to `[startOffset, endOffset)`, so the hash
  /// covers exactly those parts — a trimmed text part hashes the sliced
  /// substring, so an earlier fragment of a long streaming text part stays
  /// stable when the tail grows.
  ///
  /// Falls back to the turn identity for whole-turn (legacy) chunks and block
  /// entries, whose body is not a single message slice.
  int _chunkContentHash(ThreadChunk chunk, String turnIdentity) {
    final messageId = chunk.messageId;
    if (messageId == null) return turnIdentity.hashCode;
    final entry = _entryById[messageId];
    if (entry is! MessageEntry) return turnIdentity.hashCode;
    final message = entry.message;
    final parts = message.parts;
    final start = chunk.partStart < parts.length ? chunk.partStart : parts.length;
    final end = chunk.partEnd < parts.length ? chunk.partEnd : parts.length;
    // A slice renders as a full message (action bar, bottom gap, `partRange`
    // dropped) only when it is the message's last slice; that flag flips when a
    // part is appended even though this chunk's own range is unchanged.
    final isLastSlice = chunk.partEnd >= parts.length && chunk.endOffset < 0;
    var hash = Object.hash(
      message.id,
      message.role,
      message.status,
      message.deliveryChannel,
      chunk.startOffset,
      chunk.endOffset,
      isLastSlice,
    );
    for (var i = start; i < end; i++) {
      final from = i == start ? chunk.startOffset : 0;
      final to = i == end - 1 && chunk.endOffset >= 0 ? chunk.endOffset : -1;
      hash = Object.hash(hash, _slicedPartDigest(parts[i], from, to));
    }
    return hash;
  }

  /// Digest of the part content a slice actually renders.
  ///
  /// Whole parts reuse [messagePartIdentity] (Expando-cached, so an unchanged
  /// instance is a map lookup). A text part trimmed by a slice offset hashes
  /// only its visible substring, so the untouched fragments of a text part that
  /// is still streaming keep a stable digest while only the growing tail moves.
  String _slicedPartDigest(AiMessagePart part, int from, int to) {
    if (part is AiTextPart && (from > 0 || to >= 0)) {
      final text = part.text;
      final start = from < 0 ? 0 : (from > text.length ? text.length : from);
      final stop = to < 0 ? text.length : (to > text.length ? text.length : to);
      final slice =
          start == 0 && stop == text.length ? text : text.substring(start, stop);
      return 't:${slice.length}:${slice.hashCode}';
    }
    return messagePartIdentity(part);
  }

  /// Records and returns a turn's content identity on first use.
  ///
  /// [_rebuildTurns] leaves identities empty for the first build (hashing a
  /// whole transcript on the open frame); a turn only needs one once one of its
  /// slices is actually built, and the stored value is what later rebuilds
  /// compare against to detect content changes.
  String _rememberTurnIdentity(String turnId) {
    final turn = _turnById[turnId];
    final identity = turn == null
        ? ''
        : turnContentIdentity(turn, widget.entries, entryById: _entryById);
    _identityByTurnId[turnId] = identity;
    return identity;
  }

  Widget _buildChunk({required ThreadChunk chunk, required bool frozen}) {
    final height = _cache.heightOf(chunk.id);
    // Each slice paints into its own layer: scrolling then translates layers
    // instead of re-recording every mounted slice, and a slice that appears
    // mid-scroll does not dirty its neighbours' raster. The layer sits inside
    // [FrozenSize] so the keyed widget stays the list-slot root: an unkeyed
    // wrapper around it loses the key match and re-parents (hence rebuilds)
    // the whole slot on every list change.
    return FrozenSize(
      key: _keyFor(chunk.id),
      frozen: frozen,
      frozenHeight: height,
      child: RepaintBoundary(
        child: _MeasuredBox(
          onMeasured: frozen ? (_) {} : (h) => _onTurnMeasured(chunk.id, h),
          child: _turnBody(chunk),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    assert(() {
      virtualThreadViewportDebugStats.mountedSlices = _lastIndex >= _firstIndex
          ? _lastIndex - _firstIndex + 1
          : 0;
      return true;
    }());
    final idealIds = <String>{};
    if (_lastIndex >= _firstIndex && _chunks.isNotEmpty) {
      for (var i = _firstIndex; i <= _lastIndex; i++) {
        idealIds.add(_chunks[i].id);
      }
    }

    final offstageTurns = <ThreadChunk>[];
    for (final id in _offstageIds) {
      if (idealIds.contains(id)) continue;
      final idx = _chunkIndexById[id] ?? -1;
      if (idx >= 0) offstageTurns.add(_chunks[idx]);
    }

    final children = <Widget>[
      if (widget.header != null)
        _MeasuredBox(onMeasured: _onHeaderMeasured, child: widget.header!),
      if (offstageTurns.isNotEmpty)
        Offstage(
          offstage: true,
          child: TickerMode(
            enabled: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final chunk in offstageTurns)
                  _buildChunk(chunk: chunk, frozen: true),
              ],
            ),
          ),
        ),
      SizedBox(height: _paddingTop),
    ];

    if (_lastIndex >= _firstIndex && _chunks.isNotEmpty) {
      for (var i = _firstIndex; i <= _lastIndex; i++) {
        children.add(_buildChunk(chunk: _chunks[i], frozen: false));
      }
    }

    children.add(SizedBox(height: _paddingBottom));

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }
}

class _CachedTurnBody {
  const _CachedTurnBody({
    required this.identity,
    required this.turnIdentity,
    required this.chrome,
    required this.child,
  });

  /// Full identity of the rendered body (chrome + the slice's own content).
  final Object identity;

  /// Content identity of the owning turn when this body was built. When it is
  /// still current, nothing in the turn changed, so every slice is unchanged and
  /// the body is reused without hashing the slice's parts.
  final String turnIdentity;

  /// Host chrome key (highlight, body cache key, per-turn key). A change here
  /// restyles the body even when its content is identical.
  final Object chrome;

  final Widget child;
}

class _MeasuredBox extends StatefulWidget {
  const _MeasuredBox({required this.onMeasured, required this.child});

  final void Function(double height) onMeasured;
  final Widget child;

  @override
  State<_MeasuredBox> createState() => _MeasuredBoxState();
}

class _MeasuredBoxState extends State<_MeasuredBox> {
  final GlobalKey _key = GlobalKey();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _measure();
    });
  }

  @override
  void didUpdateWidget(covariant _MeasuredBox oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The child is the cached body widget; when it is the same instance the
    // subtree cannot have changed size, so a re-measure would only re-run the
    // same `onMeasured` with the same height. Any real size change (window
    // resize, a slice growing) is reported by the SizeChangedLayoutNotifier
    // below, so skipping the redundant measure here is safe.
    if (identical(oldWidget.child, widget.child)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _measure();
    });
  }

  void _measure() {
    if (!mounted) return;
    assert(() {
      virtualThreadViewportDebugStats.measures++;
      return true;
    }());
    final box = _key.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    widget.onMeasured(box.size.height);
  }

  @override
  Widget build(BuildContext context) {
    return NotificationListener<SizeChangedLayoutNotification>(
      onNotification: (_) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _measure();
        });
        return true;
      },
      child: SizeChangedLayoutNotifier(
        child: KeyedSubtree(key: _key, child: widget.child),
      ),
    );
  }
}
