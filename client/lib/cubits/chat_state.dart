import 'package:equatable/equatable.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../models/workspace.dart';
import '../models/app_session.dart';
import '../models/session_activity.dart';
import '../models/worktree_launch_status.dart';
import '../services/chat/launch/session/team_config_launch_validator.dart';

export '../services/chat/launch/shell_launch_typedefs.dart';

/// Transient chat notification carrying typed session-home warning semantics.
class ChatSnackbarMessage extends Equatable {
  const ChatSnackbarMessage({required this.warning, required this.agentId});

  final SessionHomeWarning warning;
  final AgentId agentId;

  String get message => warning.diagnosticCode;

  @override
  List<Object?> get props => [warning, agentId];
}

class ChatState extends Equatable {
  const ChatState({
    this.workspaces = const [],
    this.sessions = const [],
    this.visibleWorkspaces = const [],
    this.visibleSessions = const [],
    this.provisionVersion = 0,
    this.podViewVersion = 0,
    this.memberSelectionVersion = 0,
    this.snackbarMessage,
    this.sessionLaunchError,
    this.teamConfigValidation,
    this.sessionActivities = const {},
    this.rewindForkInProgress = const {},
    this.rewindHistoryGenerations = const {},
    this.pendingLandingPrompts = const {},
    this.worktreeLaunches = const {},
  });

  final List<Workspace> workspaces;
  final List<AppSession> sessions;
  final List<Workspace> visibleWorkspaces;
  final List<AppSession> visibleSessions;

  /// Bumped on every remote provision progress update so the remote-provision UI
  /// (ChatWorkbench) rebuilds without a catch-all state version.
  final int provisionVersion;

  /// Bumped when [SessionPod.setView] changes the workbench view (chat↔terminal).
  /// Widgets that read [ChatTab.workbenchView] (or the equivalent pod view) use
  /// this to stay in sync without depending on the removed stateVersion.
  final int podViewVersion;

  /// Bumped when [ChatCubit.selectMember] / [ChatCubit.syncTeam] rewrite the
  /// active tab's selected member. Widgets that render the member highlight
  /// from [ChatTab.selectedMemberId] (right-tools members panel) use this to
  /// rebuild without a catch-all state version.
  final int memberSelectionVersion;

  final ChatSnackbarMessage? snackbarMessage;

  /// Launch error when connect fails before a tab exists (empty workbench).
  final String? sessionLaunchError;

  /// Set when a team session opens with incomplete provider/model/CLI config;
  /// the workbench surfaces a "go configure" dialog. Launch is not blocked.
  final TeamConfigValidation? teamConfigValidation;

  /// Per-open-session activity snapshot (reasons + turn disposition).
  /// Missing key means idle with no turn. Spinner consumers use [isBusy];
  /// idle-notify uses [SessionActivity.isReadyToChat].
  final Map<String, SessionActivity> sessionActivities;

  /// Sessions with a rewind/fork operation running.
  final Set<String> rewindForkInProgress;

  /// Bumped per session when a checkpoint, rewind, or fork finishes.
  /// History hosts reload actions only for their own session.
  final Map<String, int> rewindHistoryGenerations;

  /// sessionId → first prompt text of a landing create+send while it is still
  /// connecting / delivering.
  ///
  /// UI-only transport for the transient in-thread user bubble: never
  /// persisted and never written to the history store. Cleared once the
  /// delivery call settles — by then the real user turn lives in the runtime.
  final Map<String, String> pendingLandingPrompts;

  /// sessionId → in-memory auto worktree launch status.
  ///
  /// Not persisted. Independent of [pendingLandingPrompts]; clearing the
  /// pending prompt leaves this map unchanged.
  final Map<String, WorktreeLaunchStatus> worktreeLaunches;

  Set<String> get busySessionIds => {
    for (final e in sessionActivities.entries)
      if (e.value.isBusy) e.key,
  };

  bool isSessionBusy(String id) => sessionActivities[id]?.isBusy ?? false;

  ChatState copyWith({
    List<Workspace>? workspaces,
    List<AppSession>? sessions,
    List<Workspace>? visibleWorkspaces,
    List<AppSession>? visibleSessions,
    int? provisionVersion,
    int? podViewVersion,
    int? memberSelectionVersion,
    ChatSnackbarMessage? snackbarMessage,
    bool clearSnackbarMessage = false,
    String? sessionLaunchError,
    bool clearSessionLaunchError = false,
    TeamConfigValidation? teamConfigValidation,
    bool clearTeamConfigValidation = false,
    Map<String, SessionActivity>? sessionActivities,
    Set<String>? rewindForkInProgress,
    Map<String, int>? rewindHistoryGenerations,
    Map<String, String>? pendingLandingPrompts,
    Map<String, WorktreeLaunchStatus>? worktreeLaunches,
  }) {
    return ChatState(
      workspaces: workspaces ?? this.workspaces,
      sessions: sessions ?? this.sessions,
      visibleWorkspaces: visibleWorkspaces ?? this.visibleWorkspaces,
      visibleSessions: visibleSessions ?? this.visibleSessions,
      provisionVersion: provisionVersion ?? this.provisionVersion,
      podViewVersion: podViewVersion ?? this.podViewVersion,
      memberSelectionVersion:
          memberSelectionVersion ?? this.memberSelectionVersion,
      snackbarMessage: clearSnackbarMessage
          ? null
          : (snackbarMessage ?? this.snackbarMessage),
      sessionLaunchError: clearSessionLaunchError
          ? null
          : (sessionLaunchError ?? this.sessionLaunchError),
      teamConfigValidation: clearTeamConfigValidation
          ? null
          : (teamConfigValidation ?? this.teamConfigValidation),
      sessionActivities: sessionActivities ?? this.sessionActivities,
      rewindForkInProgress: rewindForkInProgress ?? this.rewindForkInProgress,
      rewindHistoryGenerations:
          rewindHistoryGenerations ?? this.rewindHistoryGenerations,
      pendingLandingPrompts:
          pendingLandingPrompts ?? this.pendingLandingPrompts,
      worktreeLaunches: worktreeLaunches ?? this.worktreeLaunches,
    );
  }

  @override
  List<Object?> get props => [
    workspaces,
    sessions,
    visibleWorkspaces,
    visibleSessions,
    provisionVersion,
    podViewVersion,
    memberSelectionVersion,
    snackbarMessage,
    sessionLaunchError,
    teamConfigValidation,
    sessionActivities,
    rewindForkInProgress,
    rewindHistoryGenerations,
    pendingLandingPrompts,
    worktreeLaunches,
  ];
}
