import 'package:teampilot_common/agent_id.dart';
import '../../session/chat_tab.dart';
import '../../session/session_continue_overrides_controller.dart';
import '../../session/session_data_store.dart';
import '../chat_state_port.dart';
import '../launch_environment_port.dart';
import '../../session/session_repository_port.dart';
import '../../session/tab_port.dart';
import '../session_launch_host.dart';
import '../../../../models/acp_session_selection.dart';
import '../../../../models/app_session.dart';
import '../../../../models/session_member_binding.dart';
import '../../../../repositories/session_repository.dart';
import '../../../../utils/logging/logger.dart';
import 'session_preset_follow_sync.dart';
import 'seat_launch_config.dart';

/// Session-row persistence for a seat's runtime lifecycle.
///
/// These operations — syncing a followed preset, recording the CLI's native
/// session id, marking a session launched, and storing the live ACP selection —
/// used to live on `SessionShellConnector`. They write repository rows, the
/// tab's cached session, and the cubit snapshot, none of which is the shell
/// connector's job. Keeping them here leaves the connector focused on spawning
/// the PTY.
class SessionPersistenceWriter {
  SessionPersistenceWriter({
    required SessionRepositoryPort repository,
    required SessionSnapshotPort snapshots,
    required ChatStatePort chatState,
    required TabPort tabs,
    required LaunchEnvironmentPort environment,
    required SessionDataStore dataStore,
  }) : _repository = repository,
       _snapshots = snapshots,
       _chatState = chatState,
       _tabs = tabs,
       _environment = environment,
       _dataStore = dataStore;

  final SessionRepositoryPort _repository;
  final SessionSnapshotPort _snapshots;
  final ChatStatePort _chatState;
  final TabPort _tabs;
  final LaunchEnvironmentPort _environment;
  final SessionDataStore _dataStore;

  /// Re-syncs a session whose preset changed while it was disconnected.
  ///
  /// Returns [session] unchanged when nothing is stale.
  Future<AppSession> syncFollowedPresetOnConnect({
    required AppSession session,
    required bool isPersonal,
    required String memberId,
    AgentId? lockedCli,
  }) async {
    final presets = _environment.lifecycle.globalPresets;
    final patched = isPersonal
        ? staleFollowingSimpleSession(
            session: session,
            presets: presets,
            registry: _environment.lifecycle.cliToolRegistry,
          )
        : staleFollowingTeamSession(
            session: session,
            memberId: memberId,
            presets: presets,
            lockedCli: lockedCli,
          );
    if (patched == null) return session;
    final repo = _repository.sessionRepository;
    if (repo != null) {
      await persistFollowedSession(
        repo: repo,
        patched: patched,
        isSimple: isPersonal,
      );
    }
    if (_chatState.isClosed) return patched;
    _snapshots.replaceSessionSnapshot(patched);
    final tab = _tabFor(patched.sessionId);
    final cached = tab?.persistedSession;
    if (tab != null &&
        cached != null &&
        cached.sessionId == patched.sessionId) {
      tab.persistedSession =
          SessionContinueOverridesController.mergeOntoTabCache(
            cached: cached,
            patched: patched,
          );
    }
    return patched;
  }

  /// Records the CLI-native session id from [plan] against the session row.
  ///
  /// No-op when there is nothing to persist (no repo, no native id, no tool, or
  /// a still-unsaved `local-` session).
  Future<void> persistNativeSessionId({
    required AppSession session,
    required SessionMemberBinding? binding,
    required SeatLaunchConfig plan,
    SessionRepository? repo,
  }) async {
    final id = plan.nativeSessionIdToPersist?.trim() ?? '';
    final tool = plan.toolValue?.trim() ?? '';
    final r = repo ?? _repository.sessionRepository;
    if (r == null ||
        id.isEmpty ||
        tool.isEmpty ||
        session.sessionId.startsWith('local-')) {
      return;
    }

    AppSession applyNative(AppSession s) {
      if (binding != null) {
        return s.copyWith(
          members: [
            for (final m in s.members)
              if (m.rosterMemberId == binding.rosterMemberId)
                m.withNativeSessionId(tool, id)
              else
                m,
          ],
        );
      }
      return s.withNativeSessionId(tool, id);
    }

    final tab = _tabFor(session.sessionId);
    final current = tab?.persistedSession ?? session;
    if (identical(applyNative(current), current)) return;

    try {
      await r.recordNativeSessionId(
        session.sessionId,
        tool: tool,
        nativeId: id,
        rosterMemberId: binding?.rosterMemberId,
      );
    } on Object catch (e, st) {
      appLogger.w(
        '[session] persist native session id failed: $e',
        error: e,
        stackTrace: st,
      );
      return;
    }
    if (_chatState.isClosed) return;

    if (tab != null) tab.persistedSession = applyNative(current);
    final state = _chatState.stateSnapshot();
    final sessions = state.sessions
        .map((s) => s.sessionId == session.sessionId ? applyNative(s) : s)
        .toList();
    _snapshots.emitSnapshot(
      _dataStore.deriveSnapshot(
        workspaces: state.workspaces,
        sessions: sessions,
      ),
    );
  }

  /// Marks [sessionId] launched in the repository and in memory.
  Future<void> persistSessionStarted(
    String sessionId, {
    SessionRepository? repo,
  }) async {
    final r = repo ?? _repository.sessionRepository;
    if (r == null) return;
    await r.markSessionLaunched(sessionId);
    if (_chatState.isClosed) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final state = _chatState.stateSnapshot();
    final sessions = state.sessions.map((s) {
      if (s.sessionId != sessionId) return s;
      return s.copyWith(
        launchState: AppSessionLaunchState.started,
        updatedAt: now,
      );
    }).toList();
    // Keep the open tab's cached session in sync — history-review reconnect
    // reads tab.persistedSession for previouslyLaunched / resume decisions.
    final tab = _tabFor(sessionId);
    final cached = tab?.persistedSession;
    if (tab != null && cached != null && cached.sessionId == sessionId) {
      tab.persistedSession = cached.copyWith(
        launchState: AppSessionLaunchState.started,
        updatedAt: now,
      );
    }
    _snapshots.emitSnapshot(
      _dataStore.deriveSnapshot(
        workspaces: state.workspaces,
        sessions: sessions,
      ),
    );
  }

  /// Persists the live ACP selection (mode + config options) for [sessionId].
  ///
  /// The runtime cubit calls this after the operator changes a control, so a
  /// restart restores the choice instead of the agent's own default. [memberId]
  /// targets one team member binding; null is the personal seat.
  Future<void> persistAcpSelection({
    required String sessionId,
    required AcpSessionSelection selection,
    String? memberId,
  }) async {
    final repo = _repository.sessionRepository;
    if (repo == null) return;
    final AppSession? updated;
    try {
      updated = await repo.updateAcpSelection(
        sessionId,
        selection,
        memberId: memberId,
      );
    } on Object catch (e, st) {
      appLogger.w(
        '[session] persist ACP selection failed: $e',
        error: e,
        stackTrace: st,
      );
      return;
    }
    if (updated == null || _chatState.isClosed) return;

    final state = _chatState.stateSnapshot();
    final sessions = [
      for (final s in state.sessions)
        if (s.sessionId == sessionId)
          s.withAcpSelection(selection, memberId: memberId)
        else
          s,
    ];
    // The restart path reads the tab cache, not the repository, so keep the
    // cached row in step with the disk write.
    final tab = _tabFor(sessionId);
    final cached = tab?.persistedSession;
    if (tab != null && cached != null && cached.sessionId == sessionId) {
      tab.persistedSession = cached.withAcpSelection(
        selection,
        memberId: memberId,
      );
    }
    _snapshots.emitSnapshot(
      _dataStore.deriveSnapshot(
        workspaces: state.workspaces,
        sessions: sessions,
      ),
    );
  }

  ChatTab? _tabFor(String sessionId) =>
      _tabs.tabStore.getOpenTabBySessionId(sessionId);
}
