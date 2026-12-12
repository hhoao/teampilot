import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:re_editor/re_editor.dart';

import '../../l10n/l10n_extensions.dart';
import '../../services/diff/diff_decoration_mapper.dart';
import '../../services/diff/diff_folding.dart';
import '../../services/diff/diff_model.dart';
import '../../services/editor/file_editor_theme.dart';
import '../../services/editor_platform/document_session.dart';
import '../../services/editor_platform/document_session_token_provider.dart';
import '../../services/editor_platform/editor_platform.dart';
import '../../services/editor_platform/editor_viewport_token_binder.dart';
import '../../theme/workspace_surface_layers.dart';
import 'diff_git_actions.dart';
import 'diff_hunk_action_gutter.dart';
import 'diff_overview_ruler.dart';
import 'diff_palette.dart';
import 'diff_view_controller.dart';
import 'unified_diff_gutter.dart';

/// Single-column unified diff renderer: context lines plus, for each change
/// run, every removed line followed by every added line (git-hunk order), with
/// the same line bands and inline char highlights as the side-by-side view.
///
/// Pure renderer — takes a pre-computed [DiffResult].
class UnifiedDiffView extends StatefulWidget {
  const UnifiedDiffView({
    required this.result,
    this.filePath,
    this.controller,
    this.chrome = WorkspacePageChrome.workspace,
    this.foldUnchanged = false,
    this.gitActions = const DiffGitActions(),
    super.key,
  });

  final DiffResult result;
  final String? filePath;
  final DiffViewController? controller;
  final WorkspacePageChrome chrome;

  /// Collapse long unchanged runs into one placeholder line. Off by default.
  final bool foldUnchanged;

  /// Git operations available for the current diff; a per-hunk action rail is
  /// shown between the editor and the overview ruler when hunk callbacks exist.
  final DiffGitActions gitActions;

  @override
  State<UnifiedDiffView> createState() => _UnifiedDiffViewState();
}

class _UnifiedDiffViewState extends State<UnifiedDiffView> {
  late final CodeLineEditingController _controller;
  late final CodeScrollController _scroll;
  late List<DiffRow> _rows;
  late UnifiedPane _pane;
  double _lineHeightCache = 16;

  /// Fold regions currently rendered as a placeholder, in pane-line order.
  List<DiffFoldRegion> _visibleFolds = const [];

  /// Row indices ([DiffFoldRegion.startRow]) the user expanded.
  final Set<int> _expandedFolds = <int>{};

  /// Localized placeholder text; null until [didChangeDependencies] runs.
  String Function(int hiddenCount)? _foldLabel;

  DocumentSession? _session;
  DocumentSessionTokenProvider? _tokenProvider;

  /// Bumped on every reopen so a stale async [_openSession] call (superseded
  /// by a newer result before it finished opening) discards its session
  /// instead of publishing it.
  int _sessionGeneration = 0;

  @override
  void initState() {
    super.initState();
    _rows = widget.result.rows;
    // Text/lines/block starts are color-independent; decorations are rebuilt
    // with the real palette in build(). The localized fold label only arrives
    // in didChangeDependencies.
    _pane = buildUnifiedPane(_rows, _transparentColors);
    _controller = CodeLineEditingController.fromText(_pane.text);
    _scroll = CodeScrollController();
    widget.controller?.addListener(_onNavigate);
    widget.controller?.editor = _controller;
    _publishChangeCount();
    unawaited(_openSession());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _foldLabel = (count) => context.l10n.diff.foldedLines(count: count);
    if (_rebuildPane()) _applyText();
  }

  @override
  void didUpdateWidget(UnifiedDiffView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?.removeListener(_onNavigate);
      if (identical(oldWidget.controller?.editor, _controller)) {
        oldWidget.controller!.editor = null;
      }
      widget.controller?.addListener(_onNavigate);
      widget.controller?.editor = _controller;
    }
    if (!identical(oldWidget.result, widget.result)) {
      _rows = widget.result.rows;
      _expandedFolds.clear();
      _rebuildPane();
      _applyText();
      // The path may have changed while the text did not (two files with the
      // same content), so the tokenizer needs a fresh session either way.
      unawaited(_openSession());
    } else if (oldWidget.foldUnchanged != widget.foldUnchanged) {
      _rebuildPane();
      _applyText();
    }
  }

  /// Recomputes the pane for the current rows, fold label and expansion state.
  /// Returns true when the rendered text changed, i.e. the editor controller
  /// has to be reloaded.
  bool _rebuildPane() {
    _visibleFolds = widget.foldUnchanged
        ? [
            for (final region in computeFoldRegions(_rows))
              if (!_expandedFolds.contains(region.startRow)) region,
          ]
        : const [];
    final previous = _pane.text;
    _pane = buildUnifiedPane(
      _rows,
      _transparentColors,
      folds: _visibleFolds,
      foldLabel: _foldLabel,
    );
    return _pane.text != previous;
  }

  void _applyText() {
    if (_controller.text != _pane.text) {
      _controller.text = _pane.text;
      unawaited(_openSession());
    }
    _publishChangeCount();
  }

  /// Expands the fold region at [regionIndex] (an index into [_visibleFolds]).
  void _expandFold(int regionIndex) {
    if (regionIndex < 0 || regionIndex >= _visibleFolds.length) return;
    if (!_expandedFolds.add(_visibleFolds[regionIndex].startRow)) return;
    setState(() {
      _rebuildPane();
      _applyText();
    });
  }

  /// Opens a fresh read-only [DocumentSession] for the current unified pane
  /// text and swaps it in once viewport coloring is ready. Never awaited by
  /// callers — a bumped [_sessionGeneration] lets an in-flight call from a
  /// superseded result discard its session on completion instead of racing
  /// with a newer one.
  Future<void> _openSession() async {
    final generation = ++_sessionGeneration;
    final path = widget.filePath ?? 'untitled.txt';
    final text = _pane.text;

    final session = DocumentSession(
      registry: EditorPlatform.registry,
      pool: EditorPlatform.workerPool,
    );
    await session.open(path: path, text: text);
    if (generation != _sessionGeneration) {
      session.dispose();
      return;
    }

    await session.colorizeAfterOpen(
      viewportEndLine: math.min(80, session.lineCount - 1),
    );
    if (!mounted || generation != _sessionGeneration) {
      session.dispose();
      return;
    }

    final oldSession = _session;
    final oldProvider = _tokenProvider;
    setState(() {
      _session = session;
      _tokenProvider = DocumentSessionTokenProvider(session);
    });
    oldProvider?.dispose();
    oldSession?.dispose();
  }

  void _publishChangeCount() {
    final controller = widget.controller;
    if (controller == null) return;
    final count = _pane.blocks.length;
    // Defer so the sibling toolbar isn't marked dirty mid-build.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) controller.changeCount = count;
    });
  }

  void _onNavigate() {
    final controller = widget.controller;
    if (controller == null) return;
    final index = controller.current;
    if (index < 0 || index >= _pane.blocks.length) return;
    final scroller = _scroll.verticalScroller;
    if (!scroller.hasClients) return;
    final startLine = _pane.blocks[index].startRow;
    final target = (5 + (startLine - 2) * _lineHeightCache).clamp(
      0.0,
      scroller.position.maxScrollExtent,
    );
    scroller.animateTo(
      target,
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  void dispose() {
    widget.controller?.removeListener(_onNavigate);
    _controller.dispose();
    _scroll.dispose();
    // Invalidate any in-flight _openSession() so it discards rather than
    // setState()s on a disposed widget.
    _sessionGeneration++;
    _tokenProvider?.dispose();
    _session?.dispose();
    if (identical(widget.controller?.editor, _controller)) {
      widget.controller!.editor = null;
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final path = widget.filePath ?? 'untitled.txt';
    final shellSurface = cs.workspaceCardChrome(widget.chrome);
    final style = codeEditorStyleFor(
      context,
      path,
      backgroundColor: shellSurface,
      tokenProvider: _tokenProvider,
    );
    _lineHeightCache = _unifiedLineHeight(style);

    // Rebuild decorations with real theme colors against the cached structure.
    final pane = buildUnifiedPane(
      _rows,
      diffColorsFor(cs),
      folds: _visibleFolds,
      foldLabel: _foldLabel,
    );
    final gutterStyle = TextStyle(
      fontSize: style.fontSize,
      fontFamily: style.fontFamily,
      fontFamilyFallback: style.fontFamilyFallback,
      height: style.fontHeight,
      color: (style.textColor ?? cs.onSurface).withValues(alpha: 0.55),
    );

    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.gitActions.hasHunkActions)
          ListenableBuilder(
            listenable: _scroll.verticalScroller,
            builder: (context, _) {
              final scroller = _scroll.verticalScroller;
              final offset = scroller.hasClients ? scroller.offset : 0.0;
              return DiffHunkActionGutter(
                result: widget.result,
                blocks: pane.blocks,
                actionBlocks: widget.result.blocks,
                scrollOffset: offset,
                lineHeight: _lineHeightCache,
                topPadding: 5,
                actions: widget.gitActions,
              );
            },
          ),
        Expanded(
          child: CodeEditor(
            controller: _controller,
            scrollController: _scroll,
            readOnly: true,
            showCursorWhenReadOnly: false,
            wordWrap: false,
            style: style,
            lineDecorations: pane.decorations,
            indicatorBuilder:
                (context, editingController, chunkController, notifier) {
                  return _UnifiedLineNumbers(
                    controller: editingController,
                    notifier: notifier,
                    session: _session,
                    lines: pane.lines,
                    textStyle: gutterStyle,
                    focusedTextStyle: gutterStyle.copyWith(
                      color: style.textColor ?? cs.onSurface,
                    ),
                    onExpandFold: _expandFold,
                  );
                },
          ),
        ),
        DiffOverviewRuler(
          blocks: pane.blocks,
          totalRows: pane.lineCount,
          scroll: _scroll,
          lineHeight: _lineHeightCache,
          topPadding: 5,
          trackColor: cs.workspaceSubtleSurface,
        ),
      ],
    );
  }
}

/// Gutter for the unified pane; keeps an [EditorViewportTokenBinder] bound to
/// [session] so the visible line band stays colored as the user scrolls (same
/// pattern as `FileEditorSurface`'s indicator wrapper).
class _UnifiedLineNumbers extends StatefulWidget {
  const _UnifiedLineNumbers({
    required this.controller,
    required this.notifier,
    required this.session,
    required this.lines,
    required this.textStyle,
    required this.focusedTextStyle,
    required this.onExpandFold,
  });

  final CodeLineEditingController controller;
  final CodeIndicatorValueNotifier notifier;
  final DocumentSession? session;
  final List<UnifiedLineMeta> lines;
  final TextStyle textStyle;
  final TextStyle focusedTextStyle;
  final ValueChanged<int> onExpandFold;

  @override
  State<_UnifiedLineNumbers> createState() => _UnifiedLineNumbersState();
}

class _UnifiedLineNumbersState extends State<_UnifiedLineNumbers> {
  EditorViewportTokenBinder? _binder;

  @override
  void initState() {
    super.initState();
    _bind();
  }

  @override
  void didUpdateWidget(_UnifiedLineNumbers oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session != widget.session ||
        oldWidget.notifier != widget.notifier) {
      _bind();
    }
  }

  void _bind() {
    _binder?.dispose();
    final session = widget.session;
    _binder = session == null
        ? null
        : EditorViewportTokenBinder(
            session: session,
            notifier: widget.notifier,
          );
  }

  @override
  void dispose() {
    _binder?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return UnifiedDiffGutter(
      controller: widget.controller,
      notifier: widget.notifier,
      lines: widget.lines,
      textStyle: widget.textStyle,
      focusedTextStyle: widget.focusedTextStyle,
      onExpandFold: widget.onExpandFold,
    );
  }
}

double _unifiedLineHeight(CodeEditorStyle style) {
  final painter = TextPainter(
    text: TextSpan(
      text: '0',
      style: TextStyle(
        fontSize: style.fontSize,
        fontFamily: style.fontFamily,
        fontFamilyFallback: style.fontFamilyFallback,
        height: style.fontHeight,
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout();
  return painter.preferredLineHeight;
}

const DiffColors _transparentColors = DiffColors(
  addBand: Color(0x00000000),
  addInline: Color(0x00000000),
  removeBand: Color(0x00000000),
  removeInline: Color(0x00000000),
  fillerBand: Color(0x00000000),
  ribbonAdd: Color(0x00000000),
  ribbonRemove: Color(0x00000000),
  ribbonModify: Color(0x00000000),
);
