import 'dart:async';
import 'package:shared_ui/shared_ui.dart';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:re_editor/re_editor.dart';

import '../../l10n/l10n_extensions.dart';
import '../../services/diff/diff_engine.dart';
import '../../services/diff/diff_model.dart';
import '../../services/diff/diff_options.dart';
import '../../services/diff/unified_diff_parser.dart';
import '../../theme/workspace_surface_layers.dart';
import 'diff_git_actions.dart';
import 'diff_toolbar.dart';
import 'diff_view_controller.dart';
import 'side_by_side_diff_view.dart';
import 'unified_diff_view.dart';

/// Full diff viewer: a toolbar (layout switch, ignore-whitespace, change
/// navigation) over a side-by-side or unified diff body.
///
/// Owns the diff source. Construct with [DiffViewer.fromTexts] to compare two
/// strings (ignore-whitespace re-diffs locally), or [DiffViewer.fromUnifiedDiff]
/// to render a git unified diff (ignore-whitespace / full-context re-fetch via
/// `reloadDiff`, or toggles hidden when no reloader is given). Pass
/// [initialFullContext] true only together with already-expanded diff text;
/// the default is a limited-context diff (git's `-U3`).
class DiffViewer extends StatefulWidget {
  const DiffViewer._({
    required this.initialResult,
    required this.resolve,
    required this.supportsFullContext,
    this.filePath,
    this.initialMode = DiffViewMode.unified,
    this.initialFullContext = true,
    this.chrome = WorkspacePageChrome.workspace,
    this.onOpenSource,
    this.onSwitchToFile,
    this.title,
    this.writable = false,
    this.canonicalText = '',
    this.onCanonicalChanged,
    this.onApplyHunk,
    this.isDirty = false,
    this.onSave,
    this.gitActions = const DiffGitActions(),
    this.onSecondaryTapDown,
    super.key,
  });

  factory DiffViewer.fromTexts({
    required String oldText,
    required String newText,
    String? filePath,
    DiffViewMode initialMode = DiffViewMode.unified,
    WorkspacePageChrome chrome = WorkspacePageChrome.workspace,
    VoidCallback? onOpenSource,
    VoidCallback? onSwitchToFile,
    String? title,
    bool writable = false,
    String canonicalText = '',
    ValueChanged<String>? onCanonicalChanged,
    Future<void> Function(DiffResult result, DiffBlock block)? onApplyHunk,
    bool isDirty = false,
    VoidCallback? onSave,
    DiffGitActions gitActions = const DiffGitActions(),
    DiffSecondaryTapCallback? onSecondaryTapDown,
    Key? key,
  }) {
    return DiffViewer._(
      initialResult: computeLineDiff(oldText, newText),
      resolve: (ignoreWhitespace, fullContext) async => computeLineDiff(
        oldText,
        newText,
        options: DiffOptions(ignoreWhitespace: ignoreWhitespace),
      ),
      // Comparing full texts already shows every line.
      supportsFullContext: false,
      filePath: filePath,
      initialMode: initialMode,
      initialFullContext: false,
      chrome: chrome,
      onOpenSource: onOpenSource,
      onSwitchToFile: onSwitchToFile,
      title: title,
      writable: writable,
      canonicalText: canonicalText,
      onCanonicalChanged: onCanonicalChanged,
      onApplyHunk: onApplyHunk,
      isDirty: isDirty,
      onSave: onSave,
      gitActions: gitActions,
      onSecondaryTapDown: onSecondaryTapDown,
      key: key,
    );
  }

  factory DiffViewer.fromUnifiedDiff({
    required String diffText,
    String? filePath,
    Future<String?> Function(bool ignoreWhitespace, bool fullContext)?
    reloadDiff,
    DiffViewMode initialMode = DiffViewMode.unified,
    bool initialFullContext = false,
    WorkspacePageChrome chrome = WorkspacePageChrome.workspace,
    VoidCallback? onOpenSource,
    VoidCallback? onSwitchToFile,
    String? title,
    bool writable = false,
    String canonicalText = '',
    ValueChanged<String>? onCanonicalChanged,
    Future<void> Function(DiffResult result, DiffBlock block)? onApplyHunk,
    bool isDirty = false,
    VoidCallback? onSave,
    DiffGitActions gitActions = const DiffGitActions(),
    DiffSecondaryTapCallback? onSecondaryTapDown,
    Key? key,
  }) {
    return DiffViewer._(
      initialResult: parseUnifiedDiffToResult(diffText),
      resolve: reloadDiff == null
          ? null
          : (ignoreWhitespace, fullContext) async {
              final text = await reloadDiff(ignoreWhitespace, fullContext);
              return parseUnifiedDiffToResult(text ?? '');
            },
      // Expanding context needs re-fetching the diff with more `-U` lines.
      supportsFullContext: reloadDiff != null,
      filePath: filePath,
      initialMode: initialMode,
      initialFullContext: initialFullContext,
      chrome: chrome,
      onOpenSource: onOpenSource,
      onSwitchToFile: onSwitchToFile,
      title: title,
      writable: writable,
      canonicalText: canonicalText,
      onCanonicalChanged: onCanonicalChanged,
      onApplyHunk: onApplyHunk,
      isDirty: isDirty,
      onSave: onSave,
      gitActions: gitActions,
      onSecondaryTapDown: onSecondaryTapDown,
      key: key,
    );
  }

  final DiffResult initialResult;

  /// Recomputes the diff for the given options, or null when re-diffing is
  /// unavailable (ignore-whitespace / full-context toggles hidden).
  final Future<DiffResult> Function(bool ignoreWhitespace, bool fullContext)?
  resolve;

  /// Whether the "show all lines" toggle is meaningful for this source.
  final bool supportsFullContext;

  final String? filePath;
  final DiffViewMode initialMode;
  final bool initialFullContext;

  /// Workspace surface chrome for shell/editor backgrounds.
  final WorkspacePageChrome chrome;

  /// Opens the underlying file in the editor; shown as a toolbar button. Hidden
  /// when null.
  final VoidCallback? onOpenSource;

  /// When set, shows File|Diff pill and switches to the file surface.
  final VoidCallback? onSwitchToFile;

  /// Optional surface title shown on the left of the toolbar.
  final String? title;

  /// When true, side-by-side mode exposes an editable right pane and apply gutter.
  final bool writable;

  /// Working-tree text for the editable right pane.
  final String canonicalText;

  final ValueChanged<String>? onCanonicalChanged;

  final Future<void> Function(DiffResult result, DiffBlock block)? onApplyHunk;

  final bool isDirty;
  final VoidCallback? onSave;

  /// Git operations available for the current diff; forwarded to the toolbar
  /// and hunk gutter.
  final DiffGitActions gitActions;

  /// Right-click / secondary tap on the diff body. [DiffTextActions] lets the
  /// menu copy or select the visible pane without owning its editor.
  final DiffSecondaryTapCallback? onSecondaryTapDown;

  @override
  State<DiffViewer> createState() => _DiffViewerState();
}

/// Secondary-tap handler that also receives the diff body's text actions.
typedef DiffSecondaryTapCallback =
    void Function(TapDownDetails details, DiffTextActions actions);

/// Copy / select-all for the diff body the tap landed on.
class DiffTextActions {
  const DiffTextActions({required this.copy, required this.selectAll});

  final VoidCallback copy;
  final VoidCallback selectAll;
}

class _DiffViewerState extends State<DiffViewer> {
  final DiffViewController _controller = DiffViewController();
  late DiffViewMode _mode = widget.initialMode;
  late DiffResult _result = widget.initialResult;
  bool _ignoreWhitespace = false;
  late bool _fullContext =
      widget.supportsFullContext && widget.initialFullContext;

  /// Off by default: the diff opens showing every line, and long unchanged
  /// runs only collapse when the user asks for it.
  bool _foldUnchanged = false;
  var _bodyReady = false;

  @override
  void initState() {
    super.initState();
    // Callers that default [initialFullContext] must supply matching text
    // (e.g. git `-U1000000`). Do not auto-reload on mount — that doubled the
    // git/parse cost when opening from source control.
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _bodyReady = true);
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(DiffViewer oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Adopt externally supplied text (reload after a write, a refreshed git
    // diff) without remounting, so the toolbar toggles keep their state.
    // Compare rows, not identity: the factory re-parses on every build.
    if (!listEquals(oldWidget.initialResult.rows, widget.initialResult.rows)) {
      _result = widget.initialResult;
    }
    if (!widget.supportsFullContext && _fullContext) {
      _fullContext = false;
    }
  }

  Future<void> _reload() async {
    final resolve = widget.resolve;
    if (resolve == null) return;
    final result = await resolve(_ignoreWhitespace, _fullContext);
    if (!mounted) return;
    setState(() => _result = result);
  }

  void _setIgnoreWhitespace(bool value) {
    if (value == _ignoreWhitespace) return;
    setState(() => _ignoreWhitespace = value);
    unawaited(_reload());
  }

  void _setFullContext(bool value) {
    if (value == _fullContext) return;
    setState(() => _fullContext = value);
    unawaited(_reload());
  }

  /// Prefer a pane that actually has a selection, so a right-click copies what
  /// the user highlighted; otherwise fall back to the primary (new-side) pane.
  CodeLineEditingController? get _activeEditor {
    final secondary = _controller.secondaryEditor;
    if (secondary != null && secondary.selectedText.isNotEmpty) {
      return secondary;
    }
    return _controller.editor ?? secondary;
  }

  void _copySelection() {
    final editor = _activeEditor;
    if (editor == null) return;
    unawaited(editor.copy());
  }

  void _selectAll() => _activeEditor?.selectAll();

  Widget _buildBody(BuildContext context) {
    if (_result.rows.isEmpty) {
      return Center(
        child: Text(
          context.l10n.diff.noChanges,
          style: TpTextStyles.of(context).mutedMd,
        ),
      );
    }
    return switch (_mode) {
      DiffViewMode.sideBySide => SideBySideDiffView(
        result: _result,
        filePath: widget.filePath,
        controller: _controller,
        chrome: widget.chrome,
        writable: widget.writable,
        canonicalText: widget.canonicalText,
        showRightDecorations: !widget.isDirty,
        onCanonicalChanged: widget.onCanonicalChanged,
        onApplyHunk: widget.onApplyHunk,
      ),
      DiffViewMode.unified => UnifiedDiffView(
        result: _result,
        filePath: widget.filePath,
        controller: _controller,
        chrome: widget.chrome,
        foldUnchanged: _foldUnchanged,
        gitActions: widget.gitActions,
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DiffToolbar(
          controller: _controller,
          mode: _mode,
          chrome: widget.chrome,
          onModeChanged: (m) => setState(() => _mode = m),
          ignoreWhitespace: _ignoreWhitespace,
          onIgnoreWhitespaceChanged: _setIgnoreWhitespace,
          showIgnoreWhitespace: widget.resolve != null,
          fullContext: _fullContext,
          onFullContextChanged: _setFullContext,
          // The editable right pane shows the whole working-tree file, so a
          // context-limited diff could not line up with it.
          showFullContext: widget.supportsFullContext && !widget.writable,
          foldUnchanged: _foldUnchanged,
          onFoldUnchangedChanged: (v) => setState(() => _foldUnchanged = v),
          // Folding only exists in the single-column unified layout.
          showFoldUnchanged: _mode == DiffViewMode.unified,
          onOpenSource: widget.onOpenSource,
          onSwitchToFile: widget.onSwitchToFile,
          title: widget.title,
          isDirty: widget.isDirty,
          onSave: widget.onSave,
        ),
        Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onSecondaryTapDown: widget.onSecondaryTapDown == null
                ? null
                : (details) => widget.onSecondaryTapDown!(
                    details,
                    DiffTextActions(
                      copy: _copySelection,
                      selectAll: _selectAll,
                    ),
                  ),
            child: _bodyReady
                ? _buildBody(context)
                : const Center(
                    child: SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
          ),
        ),
      ],
    );
  }
}
