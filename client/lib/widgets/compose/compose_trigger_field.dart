import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
// extended_text_field 17.x still imports `package:flutter/material.dart`, so its
// parameters are typed with the legacy Material classes. Keep the interop
// boundary here: build the decoration and selection theme from the legacy
// library, and let MaterialUiCompatibilityBridge supply the legacy Theme and
// localizations the field's internals assert on.
// ignore: deprecated_member_use
import 'package:flutter/material.dart'
    as legacy
    show
        InputBorder,
        InputDecoration,
        Material,
        MaterialType,
        TextSelectionTheme,
        TextSelectionThemeData;
import 'package:flutter/services.dart';
import 'package:extended_text_field/extended_text_field.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../l10n/l10n_extensions.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../services/commands/command_bus.dart';
import '../../services/commands/shortcut_focus.dart';
import '../home_storage_scope.dart';
import '../../services/chat/conversation/compose/compose_file_search.dart';
import '../../services/file_tree/workspace_file_index.dart';
import '../../services/search/workspace_search_indexes.dart';
import '../../services/chat/conversation/compose/compose_clip.dart';
import '../../services/chat/conversation/compose/compose_slash_catalog.dart';
import '../../services/chat/conversation/compose/compose_trigger_query.dart';
import '../../services/keyboard/compose_keyboard_shortcut_handler.dart';
import '../../services/chat/conversation/compose/compose_text_controller.dart';
import '../../services/chat/conversation/compose/compose_token_document.dart';
import '../../services/inline_token/inline_token_palette.dart';
import 'package:shared_ui/shared_ui.dart';

/// Line height of the compose input text.
///
/// Matches the chat body rhythm (`MarkdownTokens.body`, 1.7) so typed text keeps
/// the same line spacing as the transcript. It is also what separates stacked
/// `@` file token chips: each chip's line box is taller than the text line, so
/// a taller line height leaves visible air between wrapped chip rows.
const double kComposeInputLineHeight = 1.7;

/// Paste key pressed in the compose field. Re-routes Ctrl/Cmd+V out of
/// EditableText's default [PasteTextIntent] so a clipboard image can be
/// imported *without* the clipboard's text side (e.g. the file path GNOME
/// writes alongside copied image files) also being pasted as bare text.
class ComposePasteImageIntent extends Intent {
  const ComposePasteImageIntent();
}

sealed class ComposeTriggerSuggestion {}

final class ComposeTriggerFileSuggestion extends ComposeTriggerSuggestion {
  ComposeTriggerFileSuggestion(this.candidate);
  final ComposeFileCandidate candidate;
}

final class ComposeTriggerSlashSuggestion extends ComposeTriggerSuggestion {
  ComposeTriggerSlashSuggestion(this.candidate);
  final ComposeSlashCandidate candidate;
}

/// Multiline compose field with `@` file references and `/` skill/command picks.
class ComposeTriggerField extends StatefulWidget {
  /// Line threshold for collapsing an oversized paste into the clip. Typing
  /// adds at most one line per change, so only a large single insert (a paste)
  /// crosses this.
  static const kComposePasteCollapseLines = 25;

  const ComposeTriggerField({
    required this.controller,
    required this.focusNode,
    required this.hint,
    required this.enabled,
    required this.onChanged,
    required this.onSubmit,
    required this.canSubmit,
    required this.workspaceRoot,
    required this.skills,
    required this.plugins,
    required this.slashBundle,
    required this.mutedColor,
    required this.hintColor,
    this.skillSyntax,
    this.nativeCommands = const [],
    this.onPasteImage,
    this.clip,
    super.key,
  });

  final ComposeTextController controller;
  final FocusNode focusNode;
  final String hint;
  final bool enabled;
  final ValueChanged<String> onChanged;
  final VoidCallback onSubmit;
  final bool Function() canSubmit;
  final String workspaceRoot;
  final List<Skill> skills;
  final List<Plugin> plugins;
  final ConfigBundle slashBundle;
  final Color mutedColor;
  final Color hintColor;
  final SkillCapability? skillSyntax;
  final List<NativeCommand> nativeCommands;
  final Future<bool> Function()? onPasteImage;

  /// Optional paste-collapse buffer. When set and a single change pushes the
  /// line count past [kComposePasteCollapseLines], the whole draft moves into
  /// the clip and the visible controller is cleared.
  final ComposeClip? clip;

  @override
  State<ComposeTriggerField> createState() => _ComposeTriggerFieldState();
}

class _ComposeTriggerFieldState extends State<ComposeTriggerField> {
  late int _lastLineCount;

  /// Text at the previous controller change. Used to tell a bulk insert (a
  /// paste) apart from typing: a paste that introduces `@`/`/` must not open
  /// the suggestion overlay, or the pasted tail becomes a file chip on Enter.
  String _previousText = '';

  final _fieldKey = GlobalKey();
  ComposeTriggerQuery? _trigger;

  /// Trigger the currently displayed [_suggestions] were computed for. When
  /// the user keeps typing, [_trigger] moves on while the search is still
  /// pending; the old list must stay visible (no flicker) but must never be
  /// applied to the new trigger — that would replace the text typed after the
  /// query began.
  ComposeTriggerQuery? _suggestionsTrigger;
  List<ComposeTriggerSuggestion> _suggestions = const [];
  var _selectedIndex = 0;
  var _searchGeneration = 0;
  var _lastTokenSignature = '';
  Timer? _searchDebounce;
  Timer? _focusClearTimer;
  Offset _menuAnchor = Offset.zero;
  VoidCallback? _newlineDisposer;
  VoidCallback? _submitDisposer;
  FocusOnKeyEventCallback? _chainedKeyHandler;
  FocusNode? _keyHandlerNode;

  @override
  void initState() {
    super.initState();
    _lastLineCount = ComposeClip.countLines(widget.controller.text);
    _previousText = widget.controller.text;
    _lastTokenSignature = _tokenSignature();
    widget.controller.addListener(_handleControllerChanged);
    widget.focusNode.addListener(_handleFocusChanged);
    _attachKeyHandler();
    if (widget.focusNode.hasFocus) {
      _registerComposeCommands();
    }
  }

  @override
  void didUpdateWidget(covariant ComposeTriggerField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_handleControllerChanged);
      widget.controller.addListener(_handleControllerChanged);
      _lastLineCount = ComposeClip.countLines(widget.controller.text);
      _previousText = widget.controller.text;
      _lastTokenSignature = _tokenSignature();
    }
    if (oldWidget.focusNode != widget.focusNode) {
      oldWidget.focusNode.removeListener(_handleFocusChanged);
      widget.focusNode.addListener(_handleFocusChanged);
      _detachKeyHandler(oldWidget.focusNode);
      _attachKeyHandler();
    }
    if (widget.focusNode.hasFocus &&
        (oldWidget.controller != widget.controller ||
            oldWidget.onSubmit != widget.onSubmit ||
            oldWidget.canSubmit != widget.canSubmit)) {
      _registerComposeCommands();
    }
    if (oldWidget.workspaceRoot != widget.workspaceRoot ||
        oldWidget.skills != widget.skills ||
        oldWidget.plugins != widget.plugins ||
        oldWidget.slashBundle != widget.slashBundle ||
        oldWidget.skillSyntax != widget.skillSyntax ||
        oldWidget.nativeCommands != widget.nativeCommands) {
      _refreshSuggestions(immediate: true);
    }
  }

  @override
  void dispose() {
    _focusClearTimer?.cancel();
    _searchDebounce?.cancel();
    widget.controller.removeListener(_handleControllerChanged);
    widget.focusNode.removeListener(_handleFocusChanged);
    _detachKeyHandler(widget.focusNode);
    _unregisterComposeCommands();
    super.dispose();
  }

  void _attachKeyHandler() {
    final node = widget.focusNode;
    _keyHandlerNode = node;
    _chainedKeyHandler = node.onKeyEvent;
    node.onKeyEvent = _handleKeyWithChain;
  }

  void _detachKeyHandler(FocusNode node) {
    if (!identical(_keyHandlerNode, node)) return;
    if (node.onKeyEvent == _handleKeyWithChain) {
      node.onKeyEvent = _chainedKeyHandler;
    }
    _keyHandlerNode = null;
    _chainedKeyHandler = null;
  }

  KeyEventResult _handleKeyWithChain(FocusNode node, KeyEvent event) {
    final result = _handleComposeKey(node, event);
    if (result != KeyEventResult.ignored) return result;
    return _chainedKeyHandler?.call(node, event) ?? KeyEventResult.ignored;
  }

  void _registerComposeCommands() {
    _newlineDisposer?.call();
    _newlineDisposer = ComposeCommandBindings.registerNewline(
      bus: context.read<CommandBus>(),
      controller: widget.controller,
    );
    _syncSubmitRegistration();
  }

  void _unregisterComposeCommands() {
    _newlineDisposer?.call();
    _newlineDisposer = null;
    _submitDisposer?.call();
    _submitDisposer = null;
  }

  /// Keeps `compose.submit` registered only while focused and Enter is not
  /// claimed by a *fresh* suggestion overlay. While the overlay shows results
  /// for the current query, Enter must only pick the highlighted suggestion
  /// (handled locally in [_handleComposeKey]) — not also fire `compose.submit`
  /// via the root dispatcher, so submit is un-registered rather than made a
  /// no-op (a registered no-op would still mark the key "handled" on the bus
  /// without telling the dispatcher/focus chain anything changed).
  ///
  /// A pending search leaves the previous list visible but stale, so submit
  /// stays registered: Enter sends the draft instead of replacing it with a
  /// result that no longer matches what the user typed.
  void _syncSubmitRegistration() {
    _submitDisposer?.call();
    _submitDisposer = (widget.focusNode.hasFocus && !_overlayInteractive)
        ? ComposeCommandBindings.registerSubmit(
            bus: context.read<CommandBus>(),
            onSubmit: widget.onSubmit,
            canSubmit: widget.canSubmit,
          )
        : null;
  }

  void _handleFocusChanged() {
    if (widget.focusNode.hasFocus) {
      _focusClearTimer?.cancel();
      _registerComposeCommands();
      return;
    }
    _unregisterComposeCommands();
    // Defer closing so overlay pointer events can select an item first.
    _focusClearTimer?.cancel();
    _focusClearTimer = Timer(const Duration(milliseconds: 150), () {
      if (!mounted || widget.focusNode.hasFocus) return;
      _clearSuggestions();
    });
  }

  void _handleControllerChanged() {
    final change = _textChange();
    _previousText = widget.controller.text;
    _maybeCollapseOversizedPaste();
    _refreshSuggestions(change: change);
    _scheduleMenuAnchorUpdate();
    // Ranges are owned by the controller, but the mirror receives a snapshot
    // through this widget. Rebuild when they move (typing before a token)
    // without rebuilding on every caret move.
    final signature = _tokenSignature();
    if (signature != _lastTokenSignature) {
      _lastTokenSignature = signature;
      setState(() {});
    }
  }

  /// The single splice that turned [_previousText] into the current text, or
  /// null when the text did not change (a caret move).
  ///
  /// A paste arrives as one multi-character insert while typing adds a single
  /// character per change; [inserted] carries whichever slice arrived.
  ({int start, String inserted})? _textChange() {
    final oldText = _previousText;
    final newText = widget.controller.text;
    if (oldText == newText) return null;
    final maxPrefix = math.min(oldText.length, newText.length);
    var prefix = 0;
    while (prefix < maxPrefix &&
        oldText.codeUnitAt(prefix) == newText.codeUnitAt(prefix)) {
      prefix++;
    }
    var suffix = 0;
    while (suffix < maxPrefix - prefix &&
        oldText.codeUnitAt(oldText.length - 1 - suffix) ==
            newText.codeUnitAt(newText.length - 1 - suffix)) {
      suffix++;
    }
    return (
      start: prefix,
      inserted: newText.substring(prefix, newText.length - suffix),
    );
  }

  String _tokenSignature() {
    final ranges = widget.controller.tokenRanges;
    if (ranges.isEmpty) return '';
    return [for (final range in ranges) '${range.start}:${range.end}'].join();
  }

  /// Collapses a single oversized insert (a paste) into the clip. Typing adds
  /// at most one line per change, so only a large single insert crosses the
  /// threshold. Undo that restores the long text re-crosses it (self-heals).
  void _maybeCollapseOversizedPaste() {
    final clip = widget.clip;
    final count = ComposeClip.countLines(widget.controller.text);
    final crossed =
        _lastLineCount <= ComposeTriggerField.kComposePasteCollapseLines &&
        count > ComposeTriggerField.kComposePasteCollapseLines;
    // Update the running line count regardless of whether a clip is attached,
    // so an oversized paste is still detected if the clip appears later.
    _lastLineCount = count;
    if (clip == null || !crossed) return;
    clip.setPasted(widget.controller.text);
    widget.controller.clear();
    // Programmatic clear() does not fire TextField.onChanged, so ping the
    // parent's onComposeChanged (setState) so canSubmit recomputes.
    widget.onChanged(widget.controller.text);
  }

  void _scheduleMenuAnchorUpdate() {
    if (!_overlayVisible) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _updateMenuAnchor();
    });
  }

  void _updateMenuAnchor() {
    final caretGlobal = _caretBottomGlobal();
    if (caretGlobal == null) return;
    final overlayBox =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (overlayBox == null) return;
    final local = overlayBox.globalToLocal(caretGlobal);
    final anchor = Offset(local.dx, local.dy + 4);
    if (anchor == _menuAnchor) return;
    setState(() => _menuAnchor = anchor);
  }

  Offset? _caretBottomGlobal() {
    final fieldContext = _fieldKey.currentContext;
    if (fieldContext == null) return null;
    final state = _findEditableState(fieldContext);
    if (state == null) return null;
    final dynamic editable = state.renderEditable;
    if (editable is! RenderBox) return null;
    final selection = widget.controller.selection;
    final length = widget.controller.text.length;
    final offset = selection.isValid
        ? selection.extentOffset.clamp(0, length)
        : length;
    final Rect caret =
        (editable as dynamic).getLocalRectForCaret(TextPosition(offset: offset))
            as Rect;
    return editable.localToGlobal(caret.bottomLeft);
  }

  ExtendedEditableTextState? _findEditableState(BuildContext context) {
    ExtendedEditableTextState? found;
    void visit(Element element) {
      if (found != null) return;
      if (element is StatefulElement &&
          element.state is ExtendedEditableTextState) {
        found = element.state as ExtendedEditableTextState;
        return;
      }
      element.visitChildren(visit);
    }

    context.visitChildElements(visit);
    return found;
  }

  Widget _buildTokenChip(
    BuildContext context,
    ComposeToken token,
    TextStyle? style,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final palette = resolveSlashAtTokenPalette(token.payload, scheme);
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 1),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: palette.background,
        borderRadius: BorderRadius.circular(999),
      ),
      constraints: const BoxConstraints(maxWidth: 360),
      child: Tooltip(
        message: token.payload,
        waitDuration: const Duration(milliseconds: 500),
        child: Text(
          token.payload,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: (style ?? const TextStyle()).copyWith(
            color: palette.foreground,
            // Keep the chip's line box below [kComposeInputLineHeight] so the
            // row height comes from the text line, leaving a gap between
            // wrapped chips instead of stacking them edge to edge.
            height: 1.0,
          ),
        ),
      ),
    );
  }

  void _clearSuggestions() {
    if (_trigger == null &&
        _suggestionsTrigger == null &&
        _suggestions.isEmpty) {
      return;
    }
    // Invalidate any in-flight search for the overlay being closed.
    _searchGeneration++;
    setState(() {
      _trigger = null;
      _suggestionsTrigger = null;
      _suggestions = const [];
      _selectedIndex = 0;
    });
    _syncSubmitRegistration();
  }

  /// Extra chars that open the slash menu alongside `/` — e.g. `$` when the
  /// target CLI (Codex) invokes skills with `$`.
  Set<String> _skillSlashTriggers() {
    final prefix = widget.skillSyntax?.skillInvocationPrefix;
    if (prefix == null || prefix == '/') return const {};
    return {prefix};
  }

  /// Whether the overlay may open for [trigger].
  ///
  /// It opens when the list is already open for this same trigger, or when the
  /// user just typed one character at the caret (the normal way a trigger
  /// grows). A paste (a multi-character insert) that happens to end in
  /// `@path` / `/name`, or a caret move into existing `@text`, must not pop the
  /// menu: the text stays plain and editable, and Enter keeps submitting.
  bool _shouldShowTrigger(
    ComposeTriggerQuery trigger,
    int cursor,
    ({int start, String inserted})? change,
  ) {
    final continuing =
        _trigger != null &&
        _trigger!.kind == trigger.kind &&
        _trigger!.triggerStart == trigger.triggerStart;
    if (continuing) return true;
    return change != null &&
        change.inserted.length == 1 &&
        change.start + change.inserted.length == cursor;
  }

  void _refreshSuggestions({
    bool immediate = false,
    ({int start, String inserted})? change,
  }) {
    // Bump on every text change — not when the debounced search starts — so a
    // search that resolves after the user typed again is discarded instead of
    // re-publishing results (and its trigger) for the older query.
    final generation = ++_searchGeneration;
    final value = widget.controller.value;
    final cursor = value.selection.isValid
        ? value.selection.baseOffset
        : value.text.length;
    final trigger = detectComposeTrigger(
      value.text,
      cursor,
      additionalSlashTriggers: _skillSlashTriggers(),
    );
    if (trigger == null || !_shouldShowTrigger(trigger, cursor, change)) {
      _clearSuggestions();
      return;
    }

    _trigger = trigger;
    _searchDebounce?.cancel();
    // Slash candidates come from local catalogs — resolve them synchronously
    // so the visible list never lags the query (fast typists press Enter
    // before a debounce would fire).
    if (trigger.kind == ComposeTriggerKind.slashInvoke) {
      _applySuggestions(trigger, _slashSuggestions(trigger));
      return;
    }
    // The visible list (if any) now belongs to an older query: keep it on
    // screen but let Enter submit, and make sure submit is registered for the
    // dispatch that follows this text change.
    _syncSubmitRegistration();
    if (immediate) {
      unawaited(_runSearch(trigger, generation));
      return;
    }
    _searchDebounce = Timer(const Duration(milliseconds: 120), () {
      unawaited(_runSearch(trigger, generation));
    });
  }

  List<ComposeTriggerSuggestion> _slashSuggestions(
    ComposeTriggerQuery trigger,
  ) {
    return [
      for (final item in buildComposeSlashCandidates(
        skills: widget.skills,
        plugins: widget.plugins,
        enabledBundle: widget.slashBundle,
        query: trigger.query,
        syntax: widget.skillSyntax,
        nativeCommands: widget.nativeCommands,
      ))
        ComposeTriggerSlashSuggestion(item),
    ];
  }

  void _applySuggestions(
    ComposeTriggerQuery trigger,
    List<ComposeTriggerSuggestion> suggestions,
  ) {
    setState(() {
      _suggestionsTrigger = trigger;
      _suggestions = suggestions;
      _selectedIndex = suggestions.isEmpty
          ? 0
          : _selectedIndex.clamp(0, suggestions.length - 1);
    });
    _syncSubmitRegistration();
    _scheduleMenuAnchorUpdate();
  }

  Future<void> _runSearch(ComposeTriggerQuery trigger, int generation) async {
    List<ComposeTriggerSuggestion> suggestions;
    try {
      final files = await _searchComposeFiles(trigger.query);
      suggestions = [
        for (final file in files) ComposeTriggerFileSuggestion(file),
      ];
    } on Object {
      suggestions = const [];
    }

    if (!mounted || generation != _searchGeneration) return;
    _applySuggestions(trigger, suggestions);
  }

  /// Resolves `@`-mention file candidates. The bare `@` (empty query) and
  /// path-segment queries (containing `/`) list one directory directly (already
  /// cheap); plain name queries hit the shared [WorkspaceFileIndex] so the tree
  /// is walked once per root instead of on every keystroke. The index answers
  /// only non-empty names, so it cannot serve the empty query.
  Future<List<ComposeFileCandidate>> _searchComposeFiles(String query) async {
    if (query.isEmpty || query.contains('/')) {
      return searchComposeFiles(
        fs: homeStorageOf(context).fs,
        workspaceRoot: widget.workspaceRoot,
        query: query,
        usesPosixPaths: homeStorageOf(context).usesPosixPaths,
      );
    }
    final index = context.read<WorkspaceSearchIndexes>().fileIndexFor(
      widget.workspaceRoot,
    );
    await index.ensureFresh();
    final fileMatches = await index.query(
      query,
      mode: WorkspaceFileMatchMode.contains,
      limit: 40,
    );
    final dirs = await index.queryDirectories(query, limit: 20);
    return mergeComposeCandidates(
      fileMatches: fileMatches,
      directoryPaths: dirs,
    );
  }

  bool get _overlayVisible => _trigger != null && _suggestions.isNotEmpty;

  /// Whether the displayed list was produced for the trigger currently under
  /// the caret. False while a debounced / async search is still pending.
  bool get _suggestionsAreFresh {
    final trigger = _trigger;
    final resolved = _suggestionsTrigger;
    if (trigger == null || resolved == null) return false;
    return trigger.kind == resolved.kind &&
        trigger.triggerStart == resolved.triggerStart &&
        trigger.query == resolved.query;
  }

  /// Overlay owns Enter only when its results still match the typed query.
  bool get _overlayInteractive => _overlayVisible && _suggestionsAreFresh;

  void _selectSuggestion(ComposeTriggerSuggestion suggestion) {
    final trigger = _trigger;
    if (trigger == null || !_suggestionsAreFresh) return;

    late final String tokenText;
    late final String suffix;
    late final ComposeTokenKind kind;
    late final String payload;
    switch (suggestion) {
      case ComposeTriggerFileSuggestion(:final candidate):
        tokenText = candidate.insertText;
        // A directory ends in `/`: keep the caret right after it so typing the
        // next segment stays in the same `@path` token and drills in.
        suffix = candidate.isDirectory ? '' : ' ';
        kind = ComposeTokenKind.fileReference;
        payload = candidate.insertText;
      case ComposeTriggerSlashSuggestion(:final candidate):
        final raw = candidate.insertText;
        tokenText = raw.trimRight();
        suffix = raw.substring(tokenText.length) + candidate.insertionSuffix;
        kind = candidate.kind == ComposeSlashCandidateKind.skill
            ? ComposeTokenKind.skill
            : ComposeTokenKind.command;
        payload = tokenText;
    }
    widget.controller.insertToken(
      start: trigger.triggerStart,
      end: trigger.triggerEnd,
      tokenText: tokenText,
      suffix: suffix,
      kind: kind,
      payload: payload,
    );
    _focusClearTimer?.cancel();
    _clearSuggestions();
    widget.onChanged(widget.controller.text);
    widget.focusNode.requestFocus();
    setState(() {});
  }

  KeyEventResult _handleComposeKey(FocusNode node, KeyEvent event) {
    if (_overlayVisible && event is KeyDownEvent) {
      if (event.logicalKey == LogicalKeyboardKey.escape) {
        _clearSuggestions();
        return KeyEventResult.handled;
      }
      // A pending search means the list on screen predates the current query.
      // Do not steer the caret with it and never apply it: Enter/Tab fall
      // through to `compose.submit` so the draft is sent, not replaced by a
      // stale match (which could delete everything typed after the trigger).
      if (!_suggestionsAreFresh) return KeyEventResult.ignored;
      if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
        setState(() {
          _selectedIndex = (_selectedIndex + 1) % _suggestions.length;
        });
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
        setState(() {
          _selectedIndex =
              (_selectedIndex - 1 + _suggestions.length) % _suggestions.length;
        });
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.enter ||
          event.logicalKey == LogicalKeyboardKey.tab) {
        _selectSuggestion(_suggestions[_selectedIndex]);
        return KeyEventResult.handled;
      }
    }

    // With the inline-widget field, a token is one widget but its text may
    // still be followed by an inserted separator space. Treat token + one
    // separator as one navigation unit so Left/Right cross it in one press.
    if (!_overlayVisible &&
        event is KeyDownEvent &&
        (event.logicalKey == LogicalKeyboardKey.arrowLeft ||
            event.logicalKey == LogicalKeyboardKey.arrowRight)) {
      final keyboard = HardwareKeyboard.instance;
      final selection = widget.controller.selection;
      if (!keyboard.isControlPressed &&
          !keyboard.isMetaPressed &&
          !keyboard.isAltPressed &&
          !keyboard.isShiftPressed &&
          selection.isValid &&
          selection.isCollapsed) {
        final text = widget.controller.text;
        final offset = selection.extentOffset;
        for (final range in widget.controller.tokenRanges) {
          final separatorEnd = _separatorEnd(text, range.end);
          if (event.logicalKey == LogicalKeyboardKey.arrowLeft &&
              offset > range.start &&
              offset <= separatorEnd) {
            widget.controller.selection = TextSelection.collapsed(
              offset: range.start,
            );
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowRight &&
              offset >= range.start &&
              offset < separatorEnd) {
            widget.controller.selection = TextSelection.collapsed(
              offset: separatorEnd,
            );
            return KeyEventResult.handled;
          }
        }
      }
    }

    // Enter / Mod+Enter (compose.submit / compose.newline) are matched by
    // the root ShortcutDispatcher and dispatched to the handlers registered
    // in _registerComposeCommands — nothing left to do here.
    return KeyEventResult.ignored;
  }

  int _separatorEnd(String text, int tokenEnd) {
    if (tokenEnd < text.length) {
      final next = text[tokenEnd];
      if (next == ' ' || next == '\t') return tokenEnd + 1;
    }
    return tokenEnd;
  }

  /// Ctrl/Cmd+V handler from [_pasteImageShortcuts]. Tries the image import
  /// first; when an image is imported the key is fully swallowed so
  /// [EditableText]'s default paste cannot also insert the clipboard's text
  /// side (the file path a file manager writes next to copied image bytes).
  /// With no image on the clipboard, falls back to the default text paste.
  Future<Object?> _invokePasteImage(ComposePasteImageIntent intent) async {
    final onPasteImage = widget.onPasteImage;
    if (onPasteImage == null) {
      _fallbackPasteText();
      return null;
    }
    final pastedImage = await onPasteImage();
    if (pastedImage) {
      // Image imported: refresh attachments / token chips.
      widget.onChanged(widget.controller.text);
      if (mounted) setState(() {});
      return null;
    }
    _fallbackPasteText();
    return null;
  }

  void _fallbackPasteText() {
    if (!mounted) return;
    // The clipboard probe awaited; make sure focus is still inside this
    // field before re-dispatching, or the text would paste elsewhere.
    if (!widget.focusNode.hasFocus) return;
    final focusContext = widget.focusNode.context;
    if (focusContext == null) return;
    // Re-dispatch the default paste intent for the (still) focused field.
    Actions.maybeInvoke(
      focusContext,
      const PasteTextIntent(SelectionChangedCause.keyboard),
    );
  }

  Map<ShortcutActivator, Intent> get _pasteImageShortcuts =>
      <ShortcutActivator, Intent>{
        const SingleActivator(LogicalKeyboardKey.keyV, control: true):
            const ComposePasteImageIntent(),
        const SingleActivator(LogicalKeyboardKey.keyV, meta: true):
            const ComposePasteImageIntent(),
      };

  @override
  Widget build(BuildContext context) {
    final styles = TpTextStyles.of(context);
    final textStyle = styles
        .mdColored(widget.mutedColor)
        .copyWith(height: kComposeInputLineHeight);

    if (_overlayVisible) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _updateMenuAnchor();
      });
    }

    final lineHeight =
        (textStyle.fontSize ?? 14) *
        (textStyle.height ?? kComposeInputLineHeight);
    final minH = lineHeight * 3;
    final maxH = lineHeight * 6;

    return ShortcutFocus(
      kind: ShortcutFocusKind.compose,
      child: Shortcuts(
        // Inner Shortcuts wins over the app-level DefaultTextEditingShortcuts:
        // the paste chord resolves to ComposePasteImageIntent first, so an
        // image import can swallow the key entirely instead of racing the
        // default PasteTextIntent (which pasted the clipboard's text side —
        // the file path next to copied image bytes — a second time).
        debugLabel: '<Compose Image Paste Shortcuts>',
        shortcuts: _pasteImageShortcuts,
        child: Actions(
          actions: <Type, Action<Intent>>{
            ComposePasteImageIntent: CallbackAction<ComposePasteImageIntent>(
              onInvoke: _invokePasteImage,
            ),
          },
          child: TpTextareaShell(
            minHeight: minH,
            maxHeight: maxH,
            initialHeight: minH,
            resizable: true,
            textStyle: textStyle,
            focusNode: widget.focusNode,
            builder: (context, _) {
              final inlineField = KeyedSubtree(
                key: _fieldKey,
                // ignore: deprecated_member_use
                child: MaterialUiCompatibilityBridge(
                  child: legacy.Material(
                    type: legacy.MaterialType.transparency,
                    child: legacy.TextSelectionTheme(
                      data: legacy.TextSelectionThemeData(
                        selectionColor: Theme.of(
                          context,
                        ).colorScheme.primary.withValues(alpha: 0.25),
                        cursorColor: widget.mutedColor,
                      ),
                      child: ExtendedTextField(
                        controller: widget.controller,
                        focusNode: widget.focusNode,
                        specialTextSpanBuilder: _ComposeTokenSpanBuilder(
                          controller: widget.controller,
                          chipBuilder: (token, style) =>
                              _buildTokenChip(context, token, style),
                        ),
                        // Fill the shell so blank viewport areas remain tappable.
                        expands: true,
                        minLines: null,
                        maxLines: null,
                        enabled: widget.enabled,
                        style: textStyle,
                        cursorColor: widget.mutedColor,
                        textAlignVertical: TextAlignVertical.top,
                        // extended_text_field ships its own EditableText copy, so
                        // the stock `contextMenuBuilder` slot is unavailable; use
                        // the extended slot to surface the Tp action menu instead
                        // of the platform toolbar.
                        extendedContextMenuBuilder:
                            (context, editableTextState) =>
                                buildTpTextSelectionContextMenu(
                                  items:
                                      editableTextState.contextMenuButtonItems,
                                  anchor: editableTextState
                                      .contextMenuAnchors
                                      .primaryAnchor,
                                  hideToolbar: editableTextState.hideToolbar,
                                ),
                        decoration: legacy.InputDecoration(
                          filled: false,
                          hoverColor: Colors.transparent,
                          hintText: widget.hint,
                          hintStyle: styles
                              .mdColored(widget.hintColor)
                              .copyWith(height: kComposeInputLineHeight),
                          border: legacy.InputBorder.none,
                          enabledBorder: legacy.InputBorder.none,
                          focusedBorder: legacy.InputBorder.none,
                          disabledBorder: legacy.InputBorder.none,
                          contentPadding: EdgeInsets.zero,
                          isDense: true,
                        ),
                        onChanged: widget.onChanged,
                      ),
                    ),
                  ),
                ),
              );
              if (!_overlayVisible) return inlineField;
              return TpPortal(
                visible: true,
                anchor: TpGlobalAnchor(_menuAnchor),
                portalBuilder: (context) {
                  final box =
                      _fieldKey.currentContext?.findRenderObject()
                          as RenderBox?;
                  final width = (box != null && box.hasSize)
                      ? box.size.width
                      : 320.0;
                  return SizedBox(
                    width: width,
                    child: _ComposeTriggerSuggestionPanel(
                      suggestions: _suggestions,
                      selectedIndex: _selectedIndex,
                      onSelected: _selectSuggestion,
                      onHover: (index) =>
                          setState(() => _selectedIndex = index),
                    ),
                  );
                },
                child: inlineField,
              );
            },
          ),
        ),
      ),
    );
  }
}

class _ComposeTokenSpanBuilder extends SpecialTextSpanBuilder {
  _ComposeTokenSpanBuilder({
    required this.controller,
    required this.chipBuilder,
  });

  final ComposeTextController controller;
  final Widget Function(ComposeToken token, TextStyle? style) chipBuilder;

  @override
  TextSpan build(
    String data, {
    TextStyle? textStyle,
    SpecialTextGestureTapCallback? onTap,
  }) {
    // `extended_text_field` builds this span from the incoming editing value
    // *before* it writes that value to the controller (see
    // `ExtendedEditableText.updateEditingValue` → `_handleSpecialTextSpan`).
    // Reading `controller.tokenRanges` there would pair stale ranges with the
    // new text: the chip's `start` stays at the old offset, and the package's
    // `correctCaretOffset` then snaps the caret back to that old start — so a
    // character typed right before a token appears to jump past the caret.
    // Re-derive the ranges for [data] from the pending edit instead.
    final document = _documentFor(data);
    final spans = <InlineSpan>[];
    var start = 0;
    for (final token in document.tokens) {
      final range = token.range;
      if (range.start < start || range.end > data.length) continue;
      if (range.start > start) {
        spans.add(
          TextSpan(text: data.substring(start, range.start), style: textStyle),
        );
      }
      final label = data.substring(range.start, range.end);
      spans.add(
        ExtendedWidgetSpan(
          actualText: label,
          start: range.start,
          alignment: ui.PlaceholderAlignment.middle,
          child: chipBuilder(token, textStyle),
        ),
      );
      start = range.end;
    }
    if (start < data.length) {
      spans.add(TextSpan(text: data.substring(start), style: textStyle));
    }
    return TextSpan(children: spans, style: textStyle);
  }

  /// Token ranges that line up with [data].
  ///
  /// When [data] is the text the controller already holds, the live document
  /// is correct. Otherwise it is the pending edit the package is about to
  /// apply, so project the current document through the same splice logic.
  /// During IME composing the builder is called with the text *before/after*
  /// the composing region rather than the full text, so leave the ranges alone
  /// there (substring offsets cannot be projected).
  ComposeTokenDocument _documentFor(String data) {
    final currentText = controller.text;
    if (currentText == data || controller.value.composing.isValid) {
      return controller.document;
    }
    return controller.document.applyEdit(currentText, data);
  }

  @override
  SpecialText? createSpecialText(
    String flag, {
    TextStyle? textStyle,
    SpecialTextGestureTapCallback? onTap,
    required int index,
  }) => null;
}

class _ComposeTriggerSuggestionPanel extends StatelessWidget {
  const _ComposeTriggerSuggestionPanel({
    required this.suggestions,
    required this.selectedIndex,
    required this.onSelected,
    required this.onHover,
  });

  final List<ComposeTriggerSuggestion> suggestions;
  final int selectedIndex;
  final ValueChanged<ComposeTriggerSuggestion> onSelected;
  final ValueChanged<int> onHover;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final spacing = context.tpSpacing;
    final styles = TpTextStyles.of(context);

    return Material(
      elevation: 8,
      shadowColor: cs.shadow.withValues(alpha: 0.18),
      color: cs.surfaceContainerHighest,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.7)),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 280),
        child: ListView(
          shrinkWrap: true,
          padding: EdgeInsets.symmetric(vertical: spacing.xs),
          children: _buildPanelChildren(
            context: context,
            cs: cs,
            spacing: spacing,
            styles: styles,
          ),
        ),
      ),
    );
  }

  List<Widget> _buildPanelChildren({
    required BuildContext context,
    required ColorScheme cs,
    required TpSpacing spacing,
    required TpTextStyles styles,
  }) {
    final children = <Widget>[];
    ComposeSlashCandidateKind? slashSection;

    for (var index = 0; index < suggestions.length; index++) {
      final suggestion = suggestions[index];
      if (suggestion is ComposeTriggerSlashSuggestion) {
        final section = suggestion.candidate.kind;
        if (slashSection != section) {
          slashSection = section;
          children.add(
            _ComposeTriggerSectionHeader(
              label: section == ComposeSlashCandidateKind.skill
                  ? 'Skills'
                  : 'Commands',
              spacing: spacing,
              styles: styles,
              color: cs.onSurfaceVariant,
            ),
          );
        }
      }

      final selected = index == selectedIndex;
      final (icon, label, subtitle, experimental) = switch (suggestion) {
        ComposeTriggerFileSuggestion(:final candidate) => (
          candidate.isDirectory
              ? Icons.folder_outlined
              : Icons.description_outlined,
          candidate.insertText,
          candidate.relativePath,
          false,
        ),
        ComposeTriggerSlashSuggestion(:final candidate) => (
          candidate.kind == ComposeSlashCandidateKind.skill
              ? Icons.auto_awesome_outlined
              : Icons.terminal_outlined,
          candidate.insertText.trimRight(),
          candidate.kind == ComposeSlashCandidateKind.command
              ? _commandDetails(context, candidate)
              : candidate.subtitle,
          candidate.kind == ComposeSlashCandidateKind.command &&
              candidate.availability == NativeCommandAvailability.experimental,
        ),
      };

      children.add(
        TpHover(
          backgroundColor: selected
              ? cs.primary.withValues(alpha: 0.08)
              : Colors.transparent,
          onTapDown: (_) => onSelected(suggestion),
          onTap: () => onSelected(suggestion),
          onHoverChanged: (_) => onHover(index),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: spacing.md,
              vertical: spacing.sm,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: EdgeInsets.only(top: spacing.xs / 2),
                  child: Icon(icon, size: 18, color: cs.onSurfaceVariant),
                ),
                SizedBox(width: spacing.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(label, style: styles.smSemibold),
                      if ((subtitle != null && subtitle.trim().isNotEmpty) ||
                          experimental)
                        Wrap(
                          spacing: spacing.xs,
                          runSpacing: spacing.xs,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (subtitle != null && subtitle.trim().isNotEmpty)
                              Text(
                                subtitle,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: styles.smColored(cs.onSurfaceVariant),
                              ),
                            if (experimental)
                              TpStatusBadge(
                                label: context.l10n.compose.commandExperimental,
                                tone: TpStatusBadgeTone.warning,
                              ),
                          ],
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return children;
  }

  String? _commandDetails(
    BuildContext context,
    ComposeSlashCandidate candidate,
  ) {
    final l10n = context.l10n;
    final agentDescription = candidate.descriptionText?.trim();
    final descriptionDetail =
        agentDescription != null && agentDescription.isNotEmpty
        ? agentDescription
        : (candidate.description?.localized(context) ?? '');
    final details = <String>[
      switch (candidate.source) {
        ComposeSlashCandidateSource.native => l10n.compose.commandNative,
        ComposeSlashCandidateSource.plugin => l10n.compose.commandPlugin,
        null => '',
      },
      if (candidate.subtitle?.trim().isNotEmpty == true)
        candidate.subtitle!.trim(),
      if (descriptionDetail.isNotEmpty) descriptionDetail,
    ].where((detail) => detail.isNotEmpty).toList();
    return details.isEmpty ? null : details.join(' · ');
  }
}

extension _NativeCommandDescriptionL10n on NativeCommandDescription {
  String localized(BuildContext context) => switch (this) {
    NativeCommandDescription.goal => context.l10n.compose.nativeCommandGoal,
    NativeCommandDescription.compact =>
      context.l10n.compose.nativeCommandCompact,
    NativeCommandDescription.plan => context.l10n.compose.nativeCommandPlan,
    NativeCommandDescription.help => context.l10n.compose.nativeCommandHelp,
  };
}

class _ComposeTriggerSectionHeader extends StatelessWidget {
  const _ComposeTriggerSectionHeader({
    required this.label,
    required this.spacing,
    required this.styles,
    required this.color,
  });

  final String label;
  final TpSpacing spacing;
  final TpTextStyles styles;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        spacing.md,
        spacing.sm,
        spacing.md,
        spacing.xs,
      ),
      child: Text(label, style: styles.smSemiboldTrackColored(color)),
    );
  }
}
