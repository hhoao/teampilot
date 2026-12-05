import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:provider/provider.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../../../cubits/chat_cubit.dart';
import '../../../cubits/launch_profile_cubit.dart';
import '../../../cubits/workbench/workbench_cubit.dart';
import '../../../cubits/worktree_cubit.dart';
import '../../../models/git_worktree.dart';
import '../../../models/landing_launch_context.dart';
import '../../../models/workspace.dart';
import '../../../services/git/auto_worktree_plan.dart';
import '../../../services/storage/home_storage.dart';
import '../../../utils/ui/app_keys.dart';
import '../../../utils/workspace/landing_draft_resolver.dart';
import '../../../services/chat/conversation/compose/compose_draft_cache.dart';
import 'workspace_chat_landing.dart';
import 'workspace_landing_skeleton.dart';
import 'workspace_landing_generation_submit.dart';
import 'workspace_session_actions.dart';

typedef WorkspaceLandingMessageSubmitter =
    Future<bool> Function(
      BuildContext context,
      Workspace workspace, {
      required LandingLaunchContext launch,
      required String message,
      String? workingDirectory,
      String? expertKey,
      void Function(String sessionId)? onSessionOpened,
      AutoWorktreePlan? autoWorktree,
      bool autoCreateWorktree,
    });

typedef WorkspaceLandingDraftPersister =
    Future<void> Function(
      String workspaceId,
      LandingLaunchContext draft, {
      required HomeStorage storage,
    });

typedef WorkspaceLandingDraftCleaner =
    Future<void> Function(String workspaceId, {required HomeStorage storage});

AutoWorktreePlan? _planLandingAutoWorktree(
  BuildContext context, {
  required LandingLaunchContext draft,
  required Workspace workspace,
  required HomeStorage storage,
}) {
  List<GitWorktree> worktrees;
  try {
    worktrees = context.read<WorktreeCubit>().state.worktrees;
  } on ProviderNotFoundException {
    worktrees = const [];
  }
  final folder = draft.projectFolderPath?.trim();
  final repoPath = folder != null && folder.isNotEmpty
      ? folder
      : workspace.firstFolderPath;
  return planAutoWorktree(
    worktrees: worktrees,
    repoName: _landingRepoBasename(repoPath),
    layout: WorkspaceLayout(
      teampilotRoot: storage.paths.basePath,
      fs: storage.fs,
    ).worktreePathFor,
  );
}

/// Last non-empty path segment, matching the sidebar repo basename split.
String _landingRepoBasename(String path) {
  final parts = path.replaceAll(r'\', '/').split('/')
    ..removeWhere((part) => part.isEmpty);
  return parts.isEmpty ? path : parts.last;
}

Future<void> clearWorkspaceLandingDraft(
  String workspaceId, {
  required HomeStorage storage,
}) async {
  await composeDraftCache.clearLandingPersistent(workspaceId, storage: storage);
  composeDraftCache.clearLandingDraft(workspaceId);
}

/// Unbound Chat pane for a workspace — sibling to [ChatPage], not inside the shell.
class WorkspaceChatPane extends StatefulWidget {
  const WorkspaceChatPane({
    required this.workspace,
    this.initialText,
    this.initialTextRevision = 0,
    this.referencedSessionId,
    this.landingFocusRevision = 0,
    this.canExitLanding,
    this.onBack,
    this.submitter = submitWorkspaceLandingMessage,
    this.landingDraftPersister = persistLandingDraft,
    this.landingDraftCleaner = clearWorkspaceLandingDraft,
    super.key,
  });

  final Workspace workspace;
  final String? initialText;
  final int initialTextRevision;
  final String? referencedSessionId;

  /// Advances on explicit Landing entry; the landing compose focuses itself
  /// when this changes.
  final int landingFocusRevision;

  /// Whether the landing back control is shown. When null, resolved from the
  /// workbench cubit's focused center group (the workspace-level landing).
  /// Split-group hosts pass their own group's value instead.
  final bool? canExitLanding;

  /// Landing back control handler. When null, exits the workbench cubit's
  /// focused center group's landing. Split-group hosts pass their own group's
  /// exit instead.
  final VoidCallback? onBack;
  final WorkspaceLandingMessageSubmitter submitter;
  final WorkspaceLandingDraftPersister landingDraftPersister;
  final WorkspaceLandingDraftCleaner landingDraftCleaner;

  @override
  State<WorkspaceChatPane> createState() => _WorkspaceChatPaneState();
}

class _WorkspaceChatPaneState extends State<WorkspaceChatPane> {
  /// Re-entrancy guard only — never drives UI. Visible launch progress comes
  /// from the active pod's phase (session-scoped), not this pane-global bool.
  bool _submitInFlight = false;

  Workspace _workspaceForSubmit(BuildContext context) {
    final id = widget.workspace.workspaceId;
    return context.read<ChatCubit>().state.workspaces.firstWhere(
      (w) => w.workspaceId == id,
      orElse: () => widget.workspace,
    );
  }

  Future<void> _submit(String message, LandingLaunchContext draft) async {
    if (_submitInFlight) return;
    _submitInFlight = true;
    try {
      final workspace = _workspaceForSubmit(context);
      String? workingDirectory;
      final draftPath = draft.workingDirectoryPath?.trim();
      if (draftPath != null && draftPath.isNotEmpty) {
        workingDirectory = draftPath;
      } else {
        try {
          workingDirectory = context
              .read<WorktreeCubit>()
              .state
              .pathForNewSession;
        } on ProviderNotFoundException {
          workingDirectory = workspace.firstFolderPath;
        }
      }

      final launchProfiles = context.read<LaunchProfileCubit>();
      final storage = context.read<HomeStorage>();
      final autoPlan = draft.autoCreateWorktree
          ? _planLandingAutoWorktree(
              context,
              draft: draft,
              workspace: workspace,
              storage: storage,
            )
          : null;
      if (!draft.isPersonal && !draft.generateLaunch) {
        final teamId = draft.teamId?.trim() ?? '';
        if (teamId.isNotEmpty) {
          await launchProfiles.selectTeam(teamId, silent: true);
        }
      }
      if (!context.mounted) return;
      await widget.landingDraftPersister(
        workspace.workspaceId,
        draft.copyWith(autoCreateWorktree: false),
        storage: storage,
      );
      if (!context.mounted) return;

      Future<void> finishDelivered(bool delivered) async {
        if (!delivered) return;
        await widget.landingDraftCleaner(
          workspace.workspaceId,
          storage: storage,
        );
        if (autoPlan == null) return;
        await widget.landingDraftPersister(
          workspace.workspaceId,
          draft.copyWith(
            autoCreateWorktree: false,
            workingDirectoryPath: autoPlan.worktreePath,
          ),
          storage: storage,
        );
      }

      // Generation mode: branch before concrete-team submit. The exact
      // composed text becomes the workflow's original prompt.
      if (draft.generateLaunch && !draft.isPersonal) {
        if (!context.mounted) return;
        final delivered = await submitWorkspaceLandingGeneration(
          context, // ignore: use_build_context_synchronously
          workspace,
          launch: draft,
          message: message,
          workingDirectory: workingDirectory,
          autoWorktree: autoPlan,
          autoCreateWorktree: draft.autoCreateWorktree,
        );
        await finishDelivered(delivered);
        return;
      }

      if (!context.mounted) return;
      final delivered = await widget.submitter(
        context, // ignore: use_build_context_synchronously
        workspace,
        launch: draft,
        message: message,
        workingDirectory: workingDirectory,
        expertKey: draft.expertKey,
        autoWorktree: autoPlan,
        autoCreateWorktree: draft.autoCreateWorktree,
        // The conversation owns the message once its tab is staged — the
        // pending-record / terminal runtime is the retry vehicle, not the
        // landing draft. Clear immediately so the draft cannot resurrect the
        // sent text while the (possibly minutes-long) connect + deliver phase
        // is still in flight.
        onSessionOpened: (_) {
          unawaited(
            widget.landingDraftCleaner(workspace.workspaceId, storage: storage),
          );
        },
      );
      await finishDelivered(delivered);
    } finally {
      _submitInFlight = false;
    }
  }

  /// Whether the active session is still launching. Scoped to that session's
  /// pod — it never blocks the rest of the pane or other conversations.
  bool _launchInFlight(BuildContext context) => context.select<ChatCubit, bool>(
    (c) => c.activePod?.phase.isLaunching ?? false,
  );

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final workspace = context.select<ChatCubit, Workspace>(
      (c) => c.state.workspaces.firstWhere(
        (w) => w.workspaceId == widget.workspace.workspaceId,
        orElse: () => widget.workspace,
      ),
    );
    final launching = _launchInFlight(context);
    // The landing doubles as the workspace start page: the back control only
    // exists when the landing was entered over a restorable workbench tab.
    // Hosts that scope the landing to one split group pass their own
    // canExitLanding / onBack; otherwise both resolve from the focused group.
    final canExitLanding =
        widget.canExitLanding ??
        context.select<WorkbenchCubit, bool>(
          (w) => w.canExitLanding(workspace.workspaceId),
        );
    final onBack =
        widget.onBack ??
        () => context.read<WorkbenchCubit>().exitLanding(workspace.workspaceId);
    return SizedBox.expand(
      child: ColoredBox(
        color: cs.surface,
        key: AppKeys.chatWorkspace,
        // The landing always stays mounted and interactive; `launching` only
        // drives the scoped compose progress, never a full-pane replacement.
        child: TpDeferredMountShell(
          delayFrames: 2,
          awaitIdle: false,
          placeholder: const WorkspaceLandingSkeleton(),
          child: WorkspaceChatLanding(
            workspace: workspace,
            initialText: widget.initialText,
            initialTextRevision: widget.initialTextRevision,
            referencedSessionId: widget.referencedSessionId,
            landingFocusRevision: widget.landingFocusRevision,
            isSubmitting: launching,
            showBackButton: canExitLanding,
            onBack: onBack,
            onSubmit: (message, draft) => unawaited(_submit(message, draft)),
          ),
        ),
      ),
    );
  }
}
