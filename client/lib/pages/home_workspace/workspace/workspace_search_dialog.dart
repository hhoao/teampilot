import 'dart:async';
import 'dart:io' show Platform;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../../cubits/chat_cubit.dart';
import '../../../cubits/workbench/workbench_cubit.dart';
import '../../../l10n/l10n_extensions.dart';
import '../../../models/workspace.dart';
import '../../../models/app_session.dart';
import '../../../services/file_tree/workspace_file_search.dart';
import '../../../services/search/multi_root_content_search.dart';
import '../../../services/search/workspace_search_indexes.dart';
import '../../../services/chat/session/workspace_session_content_index.dart';
import '../../../services/workbench/workbench_editor_opener.dart';
import '../../../services/workspace/workspace_pane_policy.dart';
import '../../../utils/debounce/debounce.dart';
import '../../../utils/session/session_archive_filter.dart';
import '../../../utils/session/session_display_title.dart';
import '../../../utils/session/workspace_sessions.dart';
import '../../../utils/session/workspace_tab_session_scope.dart';
import '../../../widgets/sidebar_session_tile.dart';
import 'workspace_search_content_section.dart';
import 'workspace_search_widgets.dart';
import 'workspace_session_actions.dart';

/// Result-count caps shown before the section's "查看更多结果" link appears.
const _maxConversationResults = 20;
const _maxFileResults = 50;
const _maxRecentSessions = 8;

/// Files are queried once with this cap so the "查看更多结果" link can reveal
/// more rows without a second pass. Deliberately small: the fuzzy query scores
/// and sorts every indexed file and copies the hits through FFI, so a bigger
/// cap multiplies work for rows the user never scrolls to.
const _maxFileResultsExpanded = 500;

/// Opens the workspace search dialog, which searches conversation sessions
/// (by title and by transcript content), workspace files by name, and — on the
/// `content` filter — file contents via the content-search engine. Reads the
/// current session list, CLI fallback title, and shared search indexes from
/// [context] up front; selecting a result pops the dialog and performs the
/// action against the still-mounted [context].
///
/// [slices] backs the content filter — one slice per searched root, resolved
/// by the caller from the entry point's workspace tools scope — never derived
/// here, so a shortcut host above the scope cannot silently fall back to a
/// local filesystem.
///
/// No-ops if a search dialog is already open (e.g. repeated shortcut presses).
Future<void> showWorkspaceSearchDialog(
  BuildContext context, {
  required Workspace workspace,
  required List<ContentSearchSlice> slices,
}) async {
  if (_workspaceSearchDialogOpen) return;
  _workspaceSearchDialogOpen = true;
  try {
    final chatCubit = context.read<ChatCubit>();
    final opener = context.read<WorkbenchEditorOpener>();
    final indexes = context.read<WorkspaceSearchIndexes>();
    final fallback = context.l10n.defaultNewChatSessionTitle;
    final sessions = activeSessions(
      sessionsForWorkspace(workspace, chatCubit.state.sessions),
    );

    await showTpDialog<void>(
      context: context,
      presentation: TpDialogPresentation.page,
      mobileBreakpoint: WorkspacePanePolicy.narrowBreakpointWidth,
      maxWidth: 680,
      maxHeight: 640,
      builder: (dialogContext) => WorkspaceSearchDialog(
        workspace: workspace,
        sessions: sessions,
        indexes: indexes,
        slices: slices,
        emptyTitleFallback: fallback,
        onOpenSession: (session) async {
          Navigator.of(dialogContext).pop();
          if (!context.mounted) return;
          // Awaited by SidebarSessionTile before a needs-you jump.
          await openWorkspaceSessionTab(context, workspace, session);
        },
        onOpenFile: (path) {
          Navigator.of(dialogContext).pop();
          unawaited(opener.openFile(workspace.workspaceId, path));
        },
      ),
    );
  } finally {
    _workspaceSearchDialogOpen = false;
  }
}

var _workspaceSearchDialogOpen = false;

/// Centered modal that filters sessions (title + transcript content), workspace
/// files for name matches, and — on the `content` filter — file contents,
/// styled after the search-panel mockup: a headerless rounded search field,
/// single-select filter chips (全部 / 任务 / 文件 / 内容), a merged 对话 group (title
/// hits + content hits deduped by session), a 文件 group, and per-section
/// "查看更多结果" links that expand the section to all matches. Pure UI: result
/// actions are delegated to callbacks, and searches hit the shared
/// [WorkspaceSearchIndexes] so files and transcripts are indexed once per
/// workspace instead of re-walking on every keystroke. The `content` filter is
/// an exclusive mode rendered by [WorkspaceSearchContentSection] and never
/// merges into the `all` view.
class WorkspaceSearchDialog extends StatefulWidget {
  const WorkspaceSearchDialog({
    required this.workspace,
    required this.sessions,
    required this.indexes,
    required this.slices,
    required this.emptyTitleFallback,
    required this.onOpenSession,
    required this.onOpenFile,
    super.key,
  });

  final Workspace workspace;
  final List<AppSession> sessions;
  final WorkspaceSearchIndexes indexes;

  /// Roots searched by the `content` filter, one slice per workspace folder
  /// (per resolved target); built by the caller from the workspace tools
  /// scope.
  final List<ContentSearchSlice> slices;
  final String emptyTitleFallback;
  final FutureOr<void> Function(AppSession session) onOpenSession;
  final ValueChanged<String> onOpenFile;

  @override
  State<WorkspaceSearchDialog> createState() => _WorkspaceSearchDialogState();
}

enum _SearchFilter { all, conversations, files, content }

/// One merged conversation result: a session plus, when it also matched by
/// transcript content, the snippet and member label to show under the title.
class _ConversationHit {
  const _ConversationHit({required this.session, this.snippet, this.source});

  final AppSession session;
  final String? snippet;

  /// Right-meta source label: the roster member type for team seats, the team
  /// name otherwise. Null when the session is unteamed and unmixed.
  final String? source;

  int get activityTimestampMs =>
      session.updatedAt != 0 ? session.updatedAt : session.createdAt;
}

/// One workspace folder's file-name matches, grouped under the folder's
/// basename when more than one folder has results.
class _FileFolderGroup {
  const _FileFolderGroup({required this.label, required this.matches});

  /// Folder basename shown as the group header.
  final String label;
  final List<WorkspaceFileMatch> matches;
}

class _WorkspaceSearchDialogState extends State<WorkspaceSearchDialog> {
  final _controller = TextEditingController();
  late final String _debounceTag =
      'workspace_search_${widget.workspace.workspaceId}_${identityHashCode(this)}';

  var _query = '';
  var _searchingFiles = false;
  var _activeFilter = _SearchFilter.all;
  var _conversationsExpanded = false;
  var _filesExpanded = false;

  /// All matching files per folder (queried with an effectively-unbounded
  /// limit) and all content matches; display slices them by the per-section
  /// caps unless the user expanded the section.
  List<_FileFolderGroup> _fileGroups = const [];
  List<WorkspaceSessionContentMatch> _contentMatches = const [];

  /// True while the transcript content index is warming (dialog open or first
  /// query after staleness). Set optimistically so the very first frame shows
  /// the indexing hint; cleared when the background warm completes.
  var _contentIndexing = true;

  /// Bumped per search; stale async results are discarded.
  var _searchSeq = 0;

  /// File-index revision notifiers this dialog listens to, so a background
  /// rebuild re-runs the active query without another keystroke.
  final List<ValueNotifier<int>> _watchedIndexes = [];
  late final String _refreshDebounceTag = '$_debounceTag#refresh';

  @override
  void initState() {
    super.initState();
    for (final folder in widget.workspace.folders) {
      if (folder.path.trim().isEmpty) continue;
      final revision = widget.indexes.fileIndexFor(folder.path).revision;
      revision.addListener(_onIndexRefreshed);
      _watchedIndexes.add(revision);
    }
    unawaited(_warmIndexes());
  }

  @override
  void dispose() {
    for (final revision in _watchedIndexes) {
      revision.removeListener(_onIndexRefreshed);
    }
    _watchedIndexes.clear();
    Debounces.cancel(_debounceTag);
    Debounces.cancel(_refreshDebounceTag);
    _controller.dispose();
    super.dispose();
  }

  /// A file index finished a background rebuild — re-run the active query so
  /// files that appeared after the warm show up without user input.
  void _onIndexRefreshed() {
    if (!mounted || _query.trim().isEmpty) return;
    Debounces.debounce(
      _refreshDebounceTag,
      const Duration(milliseconds: 120),
      () => unawaited(_runSearches(_query)),
    );
  }

  /// Warm the shared file + transcript content indexes in the background so the
  /// first query is served from memory. Every workspace folder's file index is
  /// warmed together; remote folders simply yield no local matches (the index
  /// walks [AppStorage.fs]) — content search covers them via its slices.
  Future<void> _warmIndexes() async {
    final indexes = widget.indexes;
    final workspaceId = widget.workspace.workspaceId;
    final contentWarm = indexes
        .contentIndexFor(workspaceId)
        .warm(sessions: widget.sessions);
    final fileWarms = <Future<void>>[
      for (final folder in widget.workspace.folders)
        if (folder.path.trim().isNotEmpty)
          indexes.fileIndexFor(folder.path).ensureFresh(),
    ];
    try {
      await Future.wait([contentWarm, ...fileWarms]);
      // Re-run the active query so matches that only surfaced once the warm
      // completed appear without the user needing another keystroke.
      if (mounted && _query.trim().isNotEmpty) {
        await _runSearches(_query);
      }
    } finally {
      if (mounted) setState(() => _contentIndexing = false);
    }
  }

  void _onQueryChanged(String value) {
    setState(() {
      _query = value;
      // A new query restarts the section expansion state.
      _conversationsExpanded = false;
      _filesExpanded = false;
    });
    Debounces.debounce(
      _debounceTag,
      const Duration(milliseconds: 180),
      () => unawaited(_runSearches(value)),
    );
  }

  Future<void> _runSearches(String value) async {
    final seq = ++_searchSeq;
    final query = value.trim();

    if (query.isEmpty) {
      if (!mounted) return;
      setState(() {
        _searchingFiles = false;
        _fileGroups = const [];
        _contentMatches = const [];
      });
      return;
    }

    // Transcript content: synchronous over the warmed docs. The background
    // warm fills in seats progressively, so partial results appear early.
    final content = widget.indexes
        .contentIndexFor(widget.workspace.workspaceId)
        .search(query, sessions: widget.sessions);
    if (mounted) setState(() => _contentMatches = content);

    // Files: cached per-root indexes, synchronous after the first build.
    // Remote folders yield no local matches (the index walks AppStorage.fs);
    // content search covers remote folders via its per-slice filesystems.
    final folders = [
      for (final f in widget.workspace.folders)
        if (f.path.trim().isNotEmpty) f,
    ];
    if (folders.isEmpty) {
      if (!mounted) return;
      setState(() {
        _searchingFiles = false;
        _fileGroups = const [];
      });
      return;
    }
    if (folders.any((f) => !widget.indexes.fileIndexFor(f.path).isReady) &&
        mounted) {
      setState(() => _searchingFiles = true);
    }
    await Future.wait([
      for (final f in folders)
        widget.indexes.fileIndexFor(f.path).ensureFresh(),
    ]);
    if (!mounted || seq != _searchSeq) return;
    // Queried in parallel: each folder's index answers from its own worker
    // isolate, so the dialog never does the fuzzy scoring itself.
    final matchesByFolder = await Future.wait([
      for (final f in folders)
        widget.indexes
            .fileIndexFor(f.path)
            .query(query, limit: _maxFileResultsExpanded),
    ]);
    if (!mounted || seq != _searchSeq) return;
    final groups = <_FileFolderGroup>[
      for (var i = 0; i < folders.length; i++)
        _FileFolderGroup(
          label: folders[i].path.split(Platform.pathSeparator).last,
          matches: matchesByFolder[i],
        ),
    ];
    setState(() {
      _searchingFiles = false;
      _fileGroups = [
        for (final g in groups)
          if (g.matches.isNotEmpty) g,
      ];
    });
  }

  /// Merged conversation hits for the active query: title-matched sessions
  /// first (in session order), then content-only matches, deduped by session id.
  /// A title hit that also has a content hit carries that snippet + source.
  List<_ConversationHit> _conversationHits() {
    final titleHits = filterSessionsByQuery(
      widget.sessions,
      query: _query,
      l10n: context.l10n,
    );
    final contentById = <String, WorkspaceSessionContentMatch>{};
    for (final match in _contentMatches) {
      contentById[match.session.sessionId] = match;
    }
    final out = <_ConversationHit>[];
    final seen = <String>{};
    for (final session in titleHits) {
      out.add(_hitFor(session, contentById[session.sessionId]));
      seen.add(session.sessionId);
    }
    for (final match in _contentMatches) {
      if (seen.contains(match.session.sessionId)) continue;
      out.add(_hitFor(match.session, match));
      seen.add(match.session.sessionId);
    }
    return out;
  }

  _ConversationHit _hitFor(
    AppSession session,
    WorkspaceSessionContentMatch? content,
  ) {
    final member = content?.memberLabel.trim() ?? '';
    final source = member.isNotEmpty
        ? member
        : (session.sessionTeam.trim().isNotEmpty
              ? session.sessionTeam.trim()
              : null);
    return _ConversationHit(
      session: session,
      snippet: content?.snippet,
      source: source,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final isNarrow =
        MediaQuery.sizeOf(context).width <
        WorkspacePanePolicy.narrowBreakpointWidth;

    // The content filter owns its query input (WorkspaceSearchContentSection),
    // so the dialog's own field is hidden in that mode.
    final Widget field = _activeFilter == _SearchFilter.content
        ? const SizedBox.shrink()
        : WorkspaceSearchField(
            controller: _controller,
            hint: l10n.workspace.searchHint,
            onChanged: _onQueryChanged,
            onClear: () {
              _controller.clear();
              _onQueryChanged('');
            },
          );
    final Widget chips = _FilterChips(
      active: _activeFilter,
      onChanged: (filter) => setState(() => _activeFilter = filter),
    );

    if (isNarrow) {
      // Fullscreen page: search + chips pinned, results fill and scroll.
      final body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          field,
          const SizedBox(height: 12),
          chips,
          const SizedBox(height: 10),
          Expanded(child: _buildResults(shrinkWrap: false)),
        ],
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TpDialogMobileNavBar(
            title: l10n.workspace.searchTitle,
            onLeading: () => Navigator.of(context).maybePop(),
          ),
          Expanded(child: SafeArea(top: false, child: body)),
        ],
      );
    }

    // Wide: the dialog height adapts to its content and only grows to the
    // showTpDialog maxHeight. The results area shrink-wraps (loose flex) so a
    // few matches yield a compact panel while a full list caps and scrolls.
    final body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        field,
        const SizedBox(height: 12),
        chips,
        const SizedBox(height: 10),
        Flexible(fit: FlexFit.loose, child: _buildResults(shrinkWrap: true)),
      ],
    );
    return SafeArea(
      child: Padding(padding: const EdgeInsets.all(16), child: body),
    );
  }

  /// Results body: recent sessions before any query, grouped search results after.
  /// [shrinkWrap] sizes the list to its content (wide adaptive height); when
  /// false the list fills its box and scrolls (narrow fullscreen).
  Widget _buildResults({bool shrinkWrap = false}) {
    return _query.trim().isEmpty
        ? _buildRecentResults(shrinkWrap: shrinkWrap)
        : _buildSearchResults(shrinkWrap: shrinkWrap);
  }

  /// No query: recent conversations (expandable to all sessions), a files
  /// hint when the 文件 filter is active, or the content section (which owns
  /// its own query input) when the 内容 filter is active.
  Widget _buildRecentResults({required bool shrinkWrap}) {
    final l10n = context.l10n;
    if (_activeFilter == _SearchFilter.content) {
      return _buildContentSection();
    }
    if (_activeFilter == _SearchFilter.files) {
      return ListView(
        shrinkWrap: shrinkWrap,
        children: [
          WorkspaceSearchSectionHeader(
            label: l10n.workspace.searchFilesSection,
          ),
          WorkspaceSearchStatusRow(label: l10n.workspace.searchFilesEmptyHint),
        ],
      );
    }
    final all = _recentSessions(widget.sessions);
    final shown = _conversationsExpanded
        ? all
        : all.take(_maxRecentSessions).toList();
    return ListView(
      shrinkWrap: shrinkWrap,
      children: [
        WorkspaceSearchSectionHeader(
          label: l10n.workspace.searchRecentSessions,
        ),
        for (final session in shown)
          SidebarSessionTile(
            session: session,
            highlightSessionId: scopedActiveSessionId(
              context.read<WorkbenchCubit>(),
              widget.workspace.workspaceId,
            ),
            tapThrottleKeyPrefix: 'workspace_search_recent',
            onTap: () => widget.onOpenSession(session),
          ),
        if (!_conversationsExpanded && all.length > _maxRecentSessions)
          WorkspaceSearchShowMore(
            label: l10n.workspace.searchShowMore,
            onTap: () => setState(() => _conversationsExpanded = true),
          ),
      ],
    );
  }

  /// Query results: 对话 (merged title + content) and 文件 sections, filtered by
  /// the active chip and expandable past their initial caps. The `content`
  /// filter is exclusive — it renders only [WorkspaceSearchContentSection] and
  /// never merges into the `all` view. Sections with no content are skipped so
  /// a truly empty query falls through to the empty state.
  Widget _buildSearchResults({required bool shrinkWrap}) {
    final l10n = context.l10n;
    if (_activeFilter == _SearchFilter.content) {
      return _buildContentSection();
    }
    final children = <Widget>[];

    if (_activeFilter != _SearchFilter.files) {
      children.addAll(_buildConversationsSection(l10n));
    }
    if (_activeFilter != _SearchFilter.conversations) {
      children.addAll(_buildFilesSection(l10n));
    }

    if (children.isEmpty) {
      return _EmptyResults(label: l10n.workspace.searchNoResults);
    }
    return ListView(shrinkWrap: shrinkWrap, children: children);
  }

  /// 对话 section: title-matched + content-matched sessions, merged and deduped.
  List<Widget> _buildConversationsSection(AppLocalizations l10n) {
    final out = <Widget>[];
    final hits = _conversationHits();
    if (hits.isEmpty && _contentIndexing) {
      out.add(
        WorkspaceSearchSectionHeader(
          label: l10n.homeWorkspace.conversationsSection,
        ),
      );
      out.add(WorkspaceSearchStatusRow(label: l10n.workspace.searchIndexing));
      return out;
    }
    if (hits.isEmpty) return out;
    out.add(
      WorkspaceSearchSectionHeader(
        label: l10n.homeWorkspace.conversationsSection,
      ),
    );
    final shown = _conversationsExpanded
        ? hits
        : hits.take(_maxConversationResults).toList();
    for (final hit in shown) {
      out.add(
        WorkspaceSearchConversationRow(
          title: sessionListDisplayTitle(hit.session, l10n),
          query: _query,
          snippet: hit.snippet,
          source: hit.source,
          activityTimestampMs: hit.activityTimestampMs,
          onTap: () => widget.onOpenSession(hit.session),
        ),
      );
    }
    if (!_conversationsExpanded && hits.length > _maxConversationResults) {
      out.add(
        WorkspaceSearchShowMore(
          label: l10n.workspace.searchShowMore,
          onTap: () => setState(() => _conversationsExpanded = true),
        ),
      );
    }
    return out;
  }

  /// 文件 section: file-name matches grouped per folder (headers only when
  /// more than one folder has results), expandable past [_maxFileResults].
  /// The cap applies to the total across groups and slices them in folder
  /// order; expanding shows every match from every folder.
  List<Widget> _buildFilesSection(AppLocalizations l10n) {
    final out = <Widget>[];
    if (_searchingFiles) {
      out.add(
        WorkspaceSearchSectionHeader(label: l10n.workspace.searchFilesSection),
      );
      out.add(WorkspaceSearchStatusRow(label: l10n.workspace.searchSearching));
      return out;
    }
    final total = _fileGroups.fold<int>(0, (n, g) => n + g.matches.length);
    if (total == 0) return out;
    out.add(
      WorkspaceSearchSectionHeader(label: l10n.workspace.searchFilesSection),
    );
    final showHeaders = _fileGroups.length > 1;
    var remaining = _filesExpanded ? total : _maxFileResults;
    for (final group in _fileGroups) {
      if (remaining <= 0) break;
      if (showHeaders) {
        out.add(WorkspaceSearchSectionHeader(label: group.label));
      }
      final shown = group.matches.take(remaining).toList();
      for (final match in shown) {
        out.add(
          WorkspaceSearchFileRow(
            name: match.name,
            query: _query,
            relativePath: match.relativePath,
            onTap: () => widget.onOpenFile(match.path),
          ),
        );
      }
      remaining -= shown.length;
    }
    if (!_filesExpanded && total > _maxFileResults) {
      out.add(
        WorkspaceSearchShowMore(
          label: l10n.workspace.searchShowMore,
          onTap: () => setState(() => _filesExpanded = true),
        ),
      );
    }
    return out;
  }

  /// 内容 section: the exclusive content-search mode with its own query input,
  /// regex/case chips, and streaming file:line results. It searches every
  /// slice in [WorkspaceSearchDialog.slices] — one per workspace folder of the
  /// dialog's injected roots, each on its own filesystem.
  Widget _buildContentSection() {
    return WorkspaceSearchContentSection(
      slices: widget.slices,
      onOpenFile: widget.onOpenFile,
    );
  }
}

/// Sessions sorted most-recent-first (updatedAt, else createdAt). Uncapped so
/// the recent section can expand past [_maxRecentSessions].
List<AppSession> _recentSessions(List<AppSession> all) {
  final sorted = [...all]
    ..sort((a, b) {
      final at = a.updatedAt != 0 ? a.updatedAt : a.createdAt;
      final bt = b.updatedAt != 0 ? b.updatedAt : b.createdAt;
      return bt.compareTo(at);
    });
  return sorted;
}

/// Single-select filter chips row: 全部 / 任务 / 文件 / 内容.
class _FilterChips extends StatelessWidget {
  const _FilterChips({required this.active, required this.onChanged});

  final _SearchFilter active;
  final ValueChanged<_SearchFilter> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Row(
      children: [
        WorkspaceSearchFilterChip(
          label: l10n.workspace.searchFilterAll,
          icon: Icons.format_list_bulleted_rounded,
          active: active == _SearchFilter.all,
          onTap: () => onChanged(_SearchFilter.all),
        ),
        const SizedBox(width: 6),
        WorkspaceSearchFilterChip(
          label: l10n.workspace.searchFilterConversations,
          icon: Icons.chat_bubble_outline_rounded,
          active: active == _SearchFilter.conversations,
          onTap: () => onChanged(_SearchFilter.conversations),
        ),
        const SizedBox(width: 6),
        WorkspaceSearchFilterChip(
          label: l10n.workspace.searchFilterFiles,
          icon: Icons.description_outlined,
          active: active == _SearchFilter.files,
          onTap: () => onChanged(_SearchFilter.files),
        ),
        const SizedBox(width: 6),
        WorkspaceSearchFilterChip(
          label: l10n.workspace.searchContent,
          icon: Icons.find_in_page_outlined,
          active: active == _SearchFilter.content,
          onTap: () => onChanged(_SearchFilter.content),
        ),
      ],
    );
  }
}

class _EmptyResults extends StatelessWidget {
  const _EmptyResults({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final styles = TpTextStyles.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.search_off_rounded,
              size: context.tpIconSizes.lg,
              color: cs.onSurfaceVariant.withValues(alpha: 0.5),
            ),
            const SizedBox(height: 10),
            Text(
              label,
              textAlign: TextAlign.center,
              style: styles.mdColored(cs.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}
