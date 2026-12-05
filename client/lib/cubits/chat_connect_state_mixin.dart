import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../services/chat/launch/session/team_config_launch_validator.dart';
import '../utils/logging/logger.dart';
import '../utils/session/session_launch_error.dart';
import '../models/member_remote_provision_progress.dart';
import 'session/session_phase.dart';
import 'session/session_pod.dart';
import '../services/chat/session/chat_tab_store.dart';
import 'chat_state.dart';

/// Launch-error / connecting state machine over ChatState. Mixed into ChatCubit
/// so it can call emit/state/isClosed directly (kept as the single emit owner).
mixin ChatConnectStateMixin on Cubit<ChatState> {
  ChatTabStore get tabStore;

  void onTabRunningChanged();

  // Pod registry (implemented by ChatCubit) so connect lifecycle drives the
  // per-session phase.
  SessionPod? podRuntime(String sessionId);
  SessionPod ensurePodRuntime(String sessionId);
  bool isSessionConnecting(String sessionId);
  bool get hasConnectingSession;
  void setMaterializingInFlight(bool value);

  void beginSessionConnect(String sessionId) {
    appLogger.d('[session-launch] connecting start session=$sessionId');
    // Keep any existing launchError so the compose failure card stays up during
    // Retry (with a spinner). Success clears via [finishSessionConnect]; a new
    // failure replaces the message via [failSessionConnect].
    if (sessionId == 'pending') {
      // Pre-session materialization (no real pod exists yet).
      setMaterializingInFlight(true);
      return;
    }
    ensurePodRuntime(sessionId).setPhase(SessionPhase.connecting);
  }

  void setLaunchError(String sessionId, String rawMessage) {
    final message = formatSessionLaunchError(rawMessage);
    if (message.isEmpty) return;
    final tab = tabStore.getOpenTabBySessionId(sessionId);
    if (tab != null) {
      tab.info = tab.info.copyWith(launchError: message);
      emit(state.copyWith(clearSessionLaunchError: true));
      return;
    }
    emit(state.copyWith(sessionLaunchError: message));
  }

  void clearLaunchError(String sessionId) {
    var tabChanged = false;
    final tab = tabStore.getOpenTabBySessionId(sessionId);
    if (tab != null && tab.info.launchError != null) {
      tab.info = tab.info.copyWith(clearLaunchError: true);
      tabChanged = true;
    }
    if (!tabChanged && state.sessionLaunchError == null) return;
    emit(state.copyWith(clearSessionLaunchError: true));
  }

  /// [error]/[stackTrace] carry the original failure when one exists — the
  /// user-facing [rawMessage] is a summary, and losing the cause here made a
  /// wiring bug look like a generic launch failure.
  void failSessionConnect(
    String sessionId,
    String rawMessage, {
    Object? error,
    StackTrace? stackTrace,
  }) {
    appLogger.e(
      '[session-launch] connecting failed session=$sessionId: $rawMessage',
      error: error,
      stackTrace: stackTrace,
    );
    setLaunchError(sessionId, rawMessage);
    if (sessionId == 'pending') {
      setMaterializingInFlight(false);
      updateTabRunning(sessionId);
      return;
    }
    final pod = podRuntime(sessionId);
    if (pod != null) {
      // Batch phase + launchError into one pod notify (single stateVersion bump).
      pod.update((p) {
        p.setPhase(SessionPhase.error);
        p.setLaunchError(rawMessage);
      });
    }
    updateTabRunning(sessionId);
  }

  void finishSessionConnect(String sessionId) {
    clearLaunchError(sessionId);
    updateTabRunning(sessionId);
    if (isClosed) return;
    if (sessionId == 'pending') {
      setMaterializingInFlight(false);
      return;
    }
    podRuntime(sessionId)?.setPhase(SessionPhase.running);
  }

  void updateTabRunning(String tabId) {
    final tab = tabStore.getOpenTabBySessionId(tabId);
    if (tab == null) return;
    tab.info = tab.info.copyWith(isRunning: tab.isRunning);
    // Terminal liveness (member shells) lives outside pod state; notify the
    // pod so workbench listeners re-read it instead of keeping a discarded /
    // disconnected shell mounted as an unresponsive surface.
    podRuntime(tab.sessionId)?.notifyExternalStateChanged();
    onTabRunningChanged();
  }

  void emitLaunchWarnings(
    List<SessionHomeWarning> warnings, {
    required AgentId agentId,
  }) {
    if (warnings.isEmpty || isClosed) return;
    for (final warning in warnings) {
      appLogger.d('[session-launch] ${warning.diagnosticCode}');
    }
    final first = warnings.first;
    emit(
      state.copyWith(
        snackbarMessage: ChatSnackbarMessage(warning: first, agentId: agentId),
      ),
    );
  }

  void clearSnackbarMessage() {
    if (isClosed || state.snackbarMessage == null) return;
    emit(state.copyWith(clearSnackbarMessage: true));
  }

  /// Surfaces incomplete team config (provider/model/CLI) found at session open.
  /// No-op when there are no issues — launch itself is never blocked.
  void emitTeamConfigValidation(TeamConfigValidation validation) {
    if (isClosed || !validation.hasIssues) return;
    emit(state.copyWith(teamConfigValidation: validation));
  }

  void setMemberRemoteProvisionProgress(
    String sessionId,
    String memberId,
    MemberRemoteProvisionProgress? progress,
  ) {
    if (isClosed) return;
    final tab = tabStore.getOpenTabBySessionId(sessionId);
    if (tab == null) return;
    final key = memberId.trim();
    if (key.isEmpty) return;
    if (progress == null) {
      if (!tab.memberRemoteProvision.containsKey(key)) return;
      tab.memberRemoteProvision.remove(key);
    } else {
      tab.memberRemoteProvision[key] = progress;
    }
    // Bump the provision version so remote-provision UI (ChatWorkbench) rebuilds.
    emit(state.copyWith(provisionVersion: state.provisionVersion + 1));
  }

  void clearTeamConfigValidation() {
    if (isClosed || state.teamConfigValidation == null) return;
    emit(state.copyWith(clearTeamConfigValidation: true));
  }
}
