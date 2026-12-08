import 'dart:async';

import 'package:teampilot/models/agent_identity.dart';
import 'package:ai_message_core/ai_message_core.dart';
import 'package:ai_message_ui/ai_message_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:tp_markdown/tp_markdown.dart';

import '../../cubits/ai_history_cubit.dart';
import '../../cubits/chat_cubit.dart';
import '../../cubits/editor_cubit.dart';
import '../../cubits/layout_cubit.dart';
import '../../cubits/seat_lease_cubit.dart';
import '../../cubits/session/session_phase.dart';
import '../../l10n/l10n_extensions.dart';
import '../../models/app_session.dart';
import '../../models/member_remote_provision_progress.dart';
import '../../models/workspace.dart';
import '../../models/workspace_launch_context.dart';
import '../../widgets/home_storage_scope.dart';
import '../../services/ai_history/special_tool_resolvers.dart';
import '../../services/ai_history/workspace_edit_line_highlighter.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../services/cli/tasks/cli_task_board_controller.dart';
import '../../services/chat/conversation/compose/compose_at_file_refs.dart';
import '../../services/chat/conversation/history/chat_transcript_find_controller.dart';
import '../../services/chat/conversation/history/session_history_pagination.dart';
import '../../services/chat/send/send_state.dart';
import '../../services/chat/send/send_status_resolver.dart';
import '../../services/chat/send/send_transaction.dart';
import '../../services/chat/session/chat_tab.dart';
import '../../services/workbench/ai_tool_file_open_coordinator.dart';
import '../../services/workbench/session_member_filesystem.dart';
import '../../services/workbench/workbench_editor_opener.dart';
import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';
import '../../services/workspace/workspace_tools_scope.dart';
import '../../widgets/app_toast/app_toast.dart';
import '../../widgets/workbench/file_diff_surface_toggle.dart';
import 'ai_message_strings_from_l10n.dart';
import 'chat_find_bar.dart';
import 'chat_outline.dart';
import 'chat_outline_rail.dart';
import 'chat_reveal_controller.dart';
import 'session_chat_markdown_link_scope.dart';
import 'session_history_live_chrome.dart';
import 'session_seat_working.dart';
import 'session_history_review_messages.dart';
import 'transcript_block_registry.dart';
import 'worktree_launch_rows.dart';
import 'session_history_rewind_host.dart';
import 'send_failure_row.dart';
import 'subagent_preview_controller.dart';

/// Transcript blocks this host knows how to render. New process bubbles are
/// added here; the transcript renderer itself stays generic.
TranscriptBlockRegistry _sessionBlocks(void Function(String id) onRetrySend) =>
    TranscriptBlockRegistry({
      kTranscriptWorktreeStepKind: (context, entry) =>
          WorktreeLaunchRows(status: entry.payload as SendWorktreeStep),
      kTranscriptSendFailureKind: (context, entry) {
        final tx = entry.payload as SendTransaction;
        return SendFailureRow(tx: tx, onRetry: () => onRetrySend(tx.id));
      },
    });

/// The scrollable message thread area of a session chat view.
///
/// Displays [SessionHistoryReviewMessages], subagent preview overlay, task board
/// panel, and find bar overlay. The compose section is kept in the parent.
class SessionChatMessageArea extends StatelessWidget {
  const SessionChatMessageArea({
    required this.session,
    required this.workspace,
    required this.selectedMemberId,
    required this.shellMemberId,
    required this.isSubmitting,
    this.userStoppedTurn = false,
    this.remoteBusy = false,
    required this.state,
    required this.historySeat,
    required this.top,
    required this.previewTitle,
    required this.subagentPreview,
    required this.taskBoardController,
    required this.findVisible,
    required this.highlightMessageId,
    required this.visibleOwnerId,
    required this.onLocateOutline,
    required this.findController,
    required this.findQueryController,
    required this.findFocusNode,
    required this.revealController,
    required this.historyCap,
    required this.hasLoadedUserMessages,
    this.historyLoadDeferred = false,
    required this.onRetry,
    required this.onRetrySend,
    this.onPickEditAttachments,
    required this.onCloseFind,
    required this.onNavigateFind,
    required this.onFindRequested,
    required this.onJumpToUserRequested,
    super.key,
  });

  final AppSession session;
  final Workspace workspace;
  final String selectedMemberId;
  final String shellMemberId;
  final bool isSubmitting;
  final bool userStoppedTurn;
  final bool remoteBusy;
  final AiHistoryState state;
  final AiHistorySeat historySeat;
  final AiSubagentAttachment? top;
  final String previewTitle;
  final SubagentPreviewController subagentPreview;
  final CliTaskBoardController? taskBoardController;
  final bool findVisible;
  final String? highlightMessageId;
  final ValueNotifier<String?> visibleOwnerId;
  final ValueChanged<ChatOutlineEntry> onLocateOutline;
  final ChatTranscriptFindController findController;
  final TextEditingController findQueryController;
  final FocusNode findFocusNode;
  final ChatRevealController revealController;
  final AiHistoryCapability? historyCap;

  /// Whether the loaded transcript has any user message. Overrides the
  /// thread's runtime-window gate so menu visibility matches the dialog.
  final bool hasLoadedUserMessages;

  /// The seat is cold/offstage, so an unloaded empty state is not authoritative.
  final bool historyLoadDeferred;

  final VoidCallback onRetry;

  /// Re-runs a failed send transaction identified by id.
  final void Function(String id) onRetrySend;
  final Future<List<String>> Function()? onPickEditAttachments;
  final VoidCallback onCloseFind;
  final void Function(TranscriptHit) onNavigateFind;

  /// Opens the chat find bar (transcript right-click menu).
  final VoidCallback onFindRequested;

  /// Opens the user-message jump dialog (transcript right-click menu).
  final VoidCallback onJumpToUserRequested;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final cs = Theme.of(context).colorScheme;
    final lifecycle = context.read<ChatCubit>().lifecycle;
    final prefs =
        seatSelect<
          LayoutCubit,
          ({
            ContentDisplayMode userMessageMode,
            ContentDisplayMode chatCodeBlockMode,
          })
        >(
          context,
          (c) => (
            userMessageMode: c.state.preferences.chatUserMessageMode,
            chatCodeBlockMode: c.state.preferences.chatCodeBlockMode,
          ),
        );
    final foldCategories = seatSelect<LayoutCubit, Set<AiToolCallCategory>>(
      context,
      (c) => c.state.preferences.foldToolCallCategories,
    );

    final launchContext = WorkspaceLaunchContext(
      session: session,
      workspace: workspace,
      usesPosixPaths: homeStorageOf(context).usesPosixPaths,
    );

    final work = session.workDirsForMember(
      selectedMemberId,
      folders: launchContext.folderCatalog,
      usesPosixPaths: homeStorageOf(context).usesPosixPaths,
    );
    final workspaceRoot = work.workingDirectory.isNotEmpty
        ? work.workingDirectory
        : session.firstFolderPath;
    final sessionWorkingDirectory = workspaceRoot.isEmpty
        ? null
        : workspaceRoot;

    final workspaceFolderPaths = sessionMemberFolderPaths(
      lifecycle: lifecycle,
      launchContext: launchContext,
      memberId: selectedMemberId,
    );
    final hrefRoots = [
      if (sessionWorkingDirectory != null) sessionWorkingDirectory,
      ...workspaceFolderPaths,
    ];

    // Promote to local so the ternary below can promote to non-null.
    final cap = historyCap;

    final registry = AgentCatalogScope.of(context);
    final toolResolvers = registry.capability<AiHistoryCapability>(
      session.cli ?? kDefaultAgentId,
    );

    return Expanded(
      // Full-bleed scroll surface: margins beside the text
      // column still receive wheel / drag. Message width is
      // capped inside SessionHistoryThread.
      child: LayoutBuilder(
        builder: (context, paneConstraints) {
          return Stack(
            children: [
              Positioned.fill(
                child: SessionChatMarkdownLinkScope(
                  session: session,
                  workspace: workspace,
                  selectedMemberId: selectedMemberId,
                  hrefRoots: hrefRoots,
                  child: AiToolFileActionsScope(
                    scopeId: session.sessionId,
                    actions: AiToolFileActions(
                      fileResolver:
                          toolResolvers?.fileResolver ?? _noopFileResolver,
                      editResolver:
                          toolResolvers?.editResolver ?? _noopEditResolver,
                      shellResolver:
                          toolResolvers?.shellResolver ?? _noopShellResolver,
                      onOpenFile: (target) async {
                        final fs = await resolveSessionMemberFilesystem(
                          lifecycle: lifecycle,
                          launchContext: launchContext,
                          memberId: selectedMemberId,
                          toolsScope: WorkspaceToolsScope.maybeOf(context),
                        );
                        if (!context.mounted) return;
                        final coordinator = AiToolFileOpenCoordinator(
                          opener: context.read<WorkbenchEditorOpener>(),
                          editor: context.read<EditorCubit>(),
                        );
                        final result = await coordinator.openToolFile(
                          workspaceId: session.workspaceId,
                          target: target,
                          sessionWorkingDirectory: sessionWorkingDirectory,
                          workspaceFolderPaths: workspaceFolderPaths,
                          fs: fs,
                        );
                        if (!context.mounted) return;
                        if (result.isMissing) {
                          AppToast.show(
                            context,
                            message: l10n.ai.toolFileNotFound(
                              path: target.path,
                            ),
                            variant: TpToastVariant.warning,
                          );
                        }
                      },
                      // An edit card's title opens the file's uncommitted
                      // changes (diff), not the plain file. Unversioned paths
                      // fall back to the file view.
                      onOpenEditFile: (target) async {
                        final fs = await resolveSessionMemberFilesystem(
                          lifecycle: lifecycle,
                          launchContext: launchContext,
                          memberId: selectedMemberId,
                          toolsScope: WorkspaceToolsScope.maybeOf(context),
                        );
                        if (!context.mounted) return;
                        final coordinator = AiToolFileOpenCoordinator(
                          opener: context.read<WorkbenchEditorOpener>(),
                          editor: context.read<EditorCubit>(),
                        );
                        final resolved = await coordinator.locateToolFile(
                          target: target,
                          sessionWorkingDirectory: sessionWorkingDirectory,
                          workspaceFolderPaths: workspaceFolderPaths,
                          fs: fs,
                        );
                        if (!context.mounted) return;
                        if (resolved == null) {
                          AppToast.show(
                            context,
                            message: l10n.ai.toolFileNotFound(
                              path: target.path,
                            ),
                            variant: TpToastVariant.warning,
                          );
                          return;
                        }
                        final openedDiff = await switchFileDiffSurface(
                          context: context,
                          workspaceId: session.workspaceId,
                          absolutePath: resolved,
                          target: FileDiffSurfaceMode.diff,
                        );
                        if (!context.mounted || openedDiff) return;
                        await context.read<WorkbenchEditorOpener>().openFile(
                          session.workspaceId,
                          resolved,
                          fs: fs,
                        );
                      },
                      lineHighlighter: WorkspaceAiEditLineHighlighter(
                        brightness: Theme.of(context).brightness,
                      ),
                    ),
                    child: AiToolSubagentActionsScope(
                      actions: AiToolSubagentActions(
                        isSubagentTool: cap == null
                            ? null
                            : (name) => cap.subagentToolNames.contains(
                                name.trim().toLowerCase(),
                              ),
                        onOpenSubagent: (id) async {
                          final attachment = await historySeat
                              .loadSubagentAttachment(id);
                          if (!context.mounted) return;
                          if (attachment == null) {
                            AppToast.show(
                              context,
                              message: l10n.subagentPreviewUnavailable,
                              variant: TpToastVariant.warning,
                            );
                            return;
                          }
                          subagentPreview.push(id);
                        },
                      ),
                      child: AiSpecialToolActionsScope(
                        actions: AiSpecialToolActions(
                          taskResolver: TranscriptAiTaskToolResolver(
                            contentById:
                                taskBoardController?.board.contentById ??
                                const {},
                          ),
                          askUserResolver: const TranscriptAiAskUserResolver(),
                          workflowResolver: AttachmentAiWorkflowResolver(
                            attachments: historySeat.subagentAttachments,
                          ),
                        ),
                        child: AiMessageStringsScope(
                          strings: aiMessageStringsFromL10n(
                            l10n,
                            thinkingProcessToolCalls: isAcpChatSession(session),
                          ),
                          child: AiToolCallFoldScope(
                            shouldFold: (part) =>
                                foldCategories.contains(part.category),
                            child: Stack(
                              clipBehavior: Clip.none,
                              children: [
                                Builder(
                                  builder: (context) {
                                    final sid = session.sessionId;
                                    final activity =
                                        seatSelect<
                                          ChatCubit,
                                          ({
                                            bool isBusy,
                                            bool isDelivering,
                                            bool isInTurn,
                                            bool isAttention,
                                          })
                                        >(context, (c) {
                                          final a =
                                              c.state.sessionActivities[sid];
                                          return (
                                            isBusy: a?.isBusy ?? false,
                                            isDelivering:
                                                a?.isDelivering ?? false,
                                            isInTurn: a?.isInTurn ?? false,
                                            isAttention:
                                                a?.isAttention ?? false,
                                          );
                                        });
                                    final sessionConnecting =
                                        seatSelect<ChatCubit, bool>(
                                          context,
                                          (c) =>
                                              c
                                                  .podFor(sid)
                                                  ?.phase
                                                  .isLaunching ??
                                              false,
                                        );
                                    final memberRunning =
                                        seatSelect<ChatCubit, bool>(
                                          context,
                                          (c) => c.isMemberRunning(
                                            sessionId: sid,
                                            memberId: shellMemberId,
                                          ),
                                        );
                                    // Send transactions are the bubble source
                                    // from the first frame of a landing send.
                                    final sends =
                                        seatSelect<ChatCubit, SendState>(
                                          context,
                                          (c) =>
                                              c.podFor(sid)?.sends ??
                                              const SendState(),
                                        );
                                    final podPhase =
                                        seatSelect<ChatCubit, SessionPhase?>(
                                          context,
                                          (c) => c.podFor(sid)?.phase,
                                        );
                                    // Live remote-provision status for this
                                    // seat. Read independently of
                                    // chat_workbench.dart:429 — both Chat body
                                    // paths mount this widget, so the footer
                                    // works whether or not a shell exists yet.
                                    final remoteProvision =
                                        seatSelect<
                                          ChatCubit,
                                          MemberRemoteProvisionProgress?
                                        >(
                                          context,
                                          (c) => c.tabStore
                                              .getOpenTabBySessionId(sid)
                                              ?.memberRemoteProvision[shellMemberId],
                                        );
                                    final provisioningLabel =
                                        remoteProvisionFooterLabel(
                                          remoteProvision,
                                          l10n.session.remoteProvisionPreparing,
                                        );
                                    Widget buildChrome(
                                      bool sessionHasLeases, [
                                      String? backgroundLabel,
                                    ]) {
                                      final turnInFlight =
                                          historyTurnInFlight(
                                            isSubmitting: isSubmitting,
                                            awaitingAssistant:
                                                state.awaitingAssistant,
                                            sessionBusy: activity.isBusy,
                                            userStoppedTurn: userStoppedTurn,
                                          ) ||
                                          remoteBusy;
                                      final liveChrome =
                                          SessionHistoryLiveChromeX.resolve(
                                            turnInFlight: turnInFlight,
                                            memberRunning: memberRunning,
                                            sessionConnecting:
                                                sessionConnecting,
                                            isDelivering: activity.isDelivering,
                                            isInTurn: activity.isInTurn,
                                            isAttention: activity.isAttention,
                                            sessionHasLeases: sessionHasLeases,
                                          );
                                      // One resolver owns the footer: the send
                                      // projection wins when it has anything to
                                      // say, otherwise the thread falls back to
                                      // liveChrome / provisioningLabel.
                                      final sendStatus = resolveSendStatus(
                                        sends: sends,
                                        phase: sessionConnecting
                                            ? SessionPhase.connecting
                                            : (podPhase ?? SessionPhase.idle),
                                        provisioningLabel: provisioningLabel,
                                        turnInProgress: turnInFlight,
                                        sessionHasLeases: sessionHasLeases,
                                        backgroundLabel: backgroundLabel,
                                      );
                                      return MarkdownDisplayModeScope(
                                        userMessageMode: prefs.userMessageMode,
                                        codeBlockMode: prefs.chatCodeBlockMode,
                                        child: SessionHistoryRewindHost(
                                          session: session,
                                          workspace: workspace,
                                          memberId: shellMemberId,
                                          onPickEditAttachments:
                                              onPickEditAttachments,
                                          builder: (context, rewind) {
                                            return SessionHistoryReviewMessages(
                                              state: state,
                                              runtime: historySeat.runtime,
                                              historyLoadDeferred:
                                                  historyLoadDeferred,
                                              userAttachmentWorkspaceRoot:
                                                  workspaceRoot,
                                              userAttachmentUsesPosixPaths:
                                                  homeStorageOf(
                                                    context,
                                                  ).usesPosixPaths,
                                              onOpenUserImage: (image) async {
                                                final fs =
                                                    await resolveSessionMemberFilesystem(
                                                      lifecycle: lifecycle,
                                                      launchContext:
                                                          launchContext,
                                                      memberId:
                                                          selectedMemberId,
                                                      toolsScope:
                                                          WorkspaceToolsScope.maybeOf(
                                                            context,
                                                          ),
                                                    );
                                                if (!context.mounted) return;
                                                await context
                                                    .read<
                                                      WorkbenchEditorOpener
                                                    >()
                                                    .openFile(
                                                      session.workspaceId,
                                                      image.path,
                                                      fs: filesystemForComposeAtFileOpen(
                                                        image.path,
                                                        workspaceFilesystem: fs,
                                                      ),
                                                    );
                                              },
                                              onRetry: onRetry,
                                              onLoadOlder:
                                                  historySeat.loadOlder,
                                              sends: sends,
                                              sendStatus: sendStatus,
                                              liveChrome: liveChrome,
                                              backgroundLabel: backgroundLabel,
                                              provisioningLabel:
                                                  provisioningLabel,
                                              highlightMessageId:
                                                  highlightMessageId,
                                              revealRequest: revealController,
                                              visibleOwnerId: visibleOwnerId,
                                              scrollAnchorKey:
                                                  session.sessionId,
                                              scrollAnchors: context
                                                  .read<ChatCubit>()
                                                  .sessionScrollAnchors,
                                              blockRegistry: _sessionBlocks(
                                                onRetrySend,
                                              ),
                                              rewind: rewind,
                                              turnInFlight:
                                                  turnInFlight || rewind.busy,
                                              onFindRequested: onFindRequested,
                                              hasLoadedUserMessages:
                                                  hasLoadedUserMessages,
                                              onJumpToUserRequested:
                                                  onJumpToUserRequested,
                                            );
                                          },
                                        ),
                                      );
                                    }

                                    // Leases mean the seat's CLI is still
                                    // working on something that outlived the
                                    // turn (background shell task / subagent).
                                    // Read through [ChatCubit] so the view
                                    // works without a SeatLeaseCubit provider.
                                    final leaseCubit = context
                                        .read<ChatCubit>()
                                        .seatLeaseCubit;
                                    if (leaseCubit == null) {
                                      return buildChrome(false);
                                    }
                                    return BlocSelector<
                                      SeatLeaseCubit,
                                      SeatLeaseState,
                                      ({bool hasLeases, String? label})
                                    >(
                                      bloc: leaseCubit,
                                      selector: (s) => (
                                        hasLeases: s.sessionHasLeases(sid),
                                        label: s.sessionBackgroundLabel(sid),
                                      ),
                                      builder: (context, leases) => buildChrome(
                                        leases.hasLeases,
                                        leases.label,
                                      ),
                                    );
                                  },
                                ),
                                _ChatOutlineLayer(
                                  historySeat: historySeat,
                                  subagentPreviewOpen: top != null,
                                  visibleOwnerId: visibleOwnerId,
                                  onLocate: onLocateOutline,
                                  paneWidth: paneConstraints.maxWidth,
                                ),
                                if (top != null)
                                  Positioned.fill(
                                    child: Material(
                                      color: cs.surface,
                                      child: AiHistoryRenderScope(
                                        // History-review budget also
                                        // guards subagent messages: a
                                        // giant subagent turn collapses
                                        // instead of freezing the
                                        // preview open.
                                        child: SubagentPreviewScaffold(
                                          title: previewTitle,
                                          messages: top!.messages,
                                          emptyLabel: l10n.subagentPreviewEmpty,
                                          backTooltip: l10n.subagentPreviewBack,
                                          onBack:
                                              subagentPreview.popAndStopFollow,
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (findVisible)
                Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  child: ChatFindBar(
                    controller: findController,
                    queryController: findQueryController,
                    focusNode: findFocusNode,
                    onNavigate: onNavigateFind,
                    onClose: onCloseFind,
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

const _noopFileResolver = _NoopFileResolver();
const _noopEditResolver = _NoopEditResolver();
const _noopShellResolver = _NoopShellResolver();

class _NoopFileResolver implements AiToolFileTargetResolver {
  const _NoopFileResolver();

  @override
  AiToolFileTarget? resolve(AiToolCallPart part) => null;
}

class _NoopEditResolver implements AiEditToolTargetResolver {
  const _NoopEditResolver();

  @override
  AiEditToolTarget? resolve(AiToolCallPart part) => null;
}

class _NoopShellResolver implements AiShellToolTargetResolver {
  const _NoopShellResolver();

  @override
  AiShellToolTarget? resolve(AiToolCallPart part) => null;
}

class _ChatOutlineLayer extends StatefulWidget {
  const _ChatOutlineLayer({
    required this.historySeat,
    required this.subagentPreviewOpen,
    required this.visibleOwnerId,
    required this.onLocate,
    required this.paneWidth,
  });

  final AiHistorySeat historySeat;
  final bool subagentPreviewOpen;
  final ValueNotifier<String?> visibleOwnerId;
  final ValueChanged<ChatOutlineEntry> onLocate;
  final double paneWidth;

  @override
  State<_ChatOutlineLayer> createState() => _ChatOutlineLayerState();
}

class _ChatOutlineLayerState extends State<_ChatOutlineLayer> {
  List<ChatOutlineEntry> _outline = const [];
  StreamSubscription<void>? _runtimeSub;
  StreamSubscription<AiHistoryState>? _seatSub;

  /// True while a post-frame outline rebuild is already queued.
  var _refreshScheduled = false;

  @override
  void initState() {
    super.initState();
    _listen();
  }

  @override
  void didUpdateWidget(covariant _ChatOutlineLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.historySeat != widget.historySeat) {
      _unlisten();
      _outline = const [];
      _listen();
    }
  }

  @override
  void dispose() {
    _unlisten();
    super.dispose();
  }

  void _listen() {
    _runtimeSub = widget.historySeat.runtime.changes.listen((_) => _refresh());
    _seatSub = widget.historySeat.stream.listen((_) => _refresh());
  }

  void _unlisten() {
    unawaited(_runtimeSub?.cancel() ?? Future<void>.value());
    unawaited(_seatSub?.cancel() ?? Future<void>.value());
    _runtimeSub = null;
    _seatSub = null;
  }

  void _refresh() {
    if (!mounted || _refreshScheduled || _hiddenByLayout) return;
    _refreshScheduled = true;
    // The runtime change stream and the seat state stream both fire for one
    // streamed chunk; coalesce them into a single outline pass per frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _refreshScheduled = false;
      if (!mounted) return;
      final next = buildChatOutline(
        widget.historySeat.loadedMessages,
        emptyPreview: context.l10n.chat.userMessageRailEmptyPreview,
        previous: _outline,
      );
      if (identical(next, _outline)) return;
      setState(() => _outline = next);
    });
    // `addPostFrameCallback` does not schedule a frame by itself; a
    // chunk-driven update may arrive while the scheduler is idle.
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  /// True when the outline cannot paint: a subagent preview covers the thread,
  /// or the pane is too narrow for the rail. The whole-transcript outline pass
  /// is skipped then — nothing would render — and re-runs once it can show.
  bool get _hiddenByLayout =>
      widget.subagentPreviewOpen ||
      widget.paneWidth <= kSessionHistoryColumnMinWidth;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    if (!_hiddenByLayout) {
      _outline = buildChatOutline(
        widget.historySeat.loadedMessages,
        emptyPreview: l10n.chat.userMessageRailEmptyPreview,
        previous: _outline,
      );
    }
    return ChatOutlineHost(
      show: shouldShowChatOutline(
        threadVisible: true,
        subagentPreviewOpen: widget.subagentPreviewOpen,
        entries: _outline,
        paneWidth: widget.paneWidth,
      ),
      entries: _outline,
      activeId: widget.visibleOwnerId,
      onLocate: widget.onLocate,
      semanticLabelFor: (index, total) =>
          l10n.chat.userMessageRailSemanticLabel(index: index, total: total),
    );
  }
}
