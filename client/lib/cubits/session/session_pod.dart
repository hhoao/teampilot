import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../../services/chat/send/send_journal.dart';
import '../../services/chat/send/send_state.dart';
import '../../services/chat/send/send_transaction_store.dart';
import '../../services/chat/session/session_workbench_view.dart';
import 'history_store.dart';
import 'session_phase.dart';

/// Immutable projection of a session pod's observable state. Selectors bind to
/// [revision] so unchanged pods do not rebuild.
@immutable
class SessionPodState {
  const SessionPodState({
    required this.sessionId,
    required this.workspaceId,
    this.phase = SessionPhase.idle,
    this.launchError,
    this.selectedMemberId = '',
    this.view = SessionWorkbenchView.chat,
    this.sends = const SendState(),
    this.revision = 0,
  });

  final String sessionId;
  final String workspaceId;
  final SessionPhase phase;
  final String? launchError;
  final String selectedMemberId;
  final SessionWorkbenchView view;

  /// Send transactions projected into the chat surface (in-flight bubbles,
  /// retryable failures). Owned by [SessionPod.sendStore].
  final SendState sends;

  /// Bumped on every field change so selectors can cheaply skip rebuilds.
  final int revision;

  SessionPodState copyWith({
    SessionPhase? phase,
    String? launchError,
    bool clearLaunchError = false,
    String? selectedMemberId,
    SessionWorkbenchView? view,
    SendState? sends,
  }) {
    final nextPhase = phase ?? this.phase;
    final nextError = clearLaunchError
        ? null
        : (launchError ?? this.launchError);
    final nextMember = selectedMemberId ?? this.selectedMemberId;
    final nextView = view ?? this.view;
    final nextSends = sends ?? this.sends;
    final changed =
        nextPhase != this.phase ||
        nextError != this.launchError ||
        nextMember != this.selectedMemberId ||
        nextView != this.view ||
        nextSends != this.sends;
    return SessionPodState(
      sessionId: sessionId,
      workspaceId: workspaceId,
      phase: nextPhase,
      launchError: nextError,
      selectedMemberId: nextMember,
      view: nextView,
      sends: nextSends,
      revision: changed ? revision + 1 : revision,
    );
  }

  /// Same fields with [revision] bumped — for state that lives outside the
  /// pod (tab / member-shell liveness) so bound selectors re-evaluate.
  SessionPodState withRevisionBumped() => SessionPodState(
    sessionId: sessionId,
    workspaceId: workspaceId,
    phase: phase,
    launchError: launchError,
    selectedMemberId: selectedMemberId,
    view: view,
    sends: sends,
    revision: revision + 1,
  );

  @override
  bool operator ==(Object other) =>
      other is SessionPodState &&
      other.sessionId == sessionId &&
      other.revision == revision;

  @override
  int get hashCode => Object.hash(sessionId, revision);
}

/// Mutable runtime object for ONE open conversation. Owns the pod's observable
/// state and (Phase 2) its HistoryStore.
///
/// Extends [ChangeNotifier] so widgets can listen directly via
/// [ListenableBuilder] or `context.watch<SessionPod>()` — pod phase / view /
/// launchError changes no longer need to go through [ChatCubit]'s global emit.
class SessionPod extends ChangeNotifier {
  SessionPod({
    required this.sessionId,
    required this.workspaceId,
    this.history,
    SendJournal? journal,
    String Function()? newSendId,
    SessionPodState? initial,
  }) : _journal = journal,
       _newSendId = newSendId,
       _state =
           initial ??
           SessionPodState(sessionId: sessionId, workspaceId: workspaceId);

  static final _uuid = Uuid();

  final String sessionId;
  final String workspaceId;

  /// Per-session history store (member-partitioned). Null until the host wires
  /// a loader (bootstrap order); consumers fall back to the global cubit when
  /// null.
  final HistoryStore? history;

  final SendJournal? _journal;
  final String Function()? _newSendId;

  /// Send transaction store for this session. Null when the host did not wire
  /// a journal (tests / hosts that do not persist sends).
  late final SendTransactionStore? sendStore = _journal == null
      ? null
      : SendTransactionStore(
          journal: _journal,
          workspaceId: workspaceId,
          sessionId: sessionId,
          newId: _newSendId ?? _uuid.v4,
          onChanged: applySendState,
        );

  SessionPodState _state;
  SessionPodState get state => _state;

  /// Projects the store's authoritative [SendState] into pod state so chat
  /// surfaces rebuild on send progress.
  void applySendState(SendState sends) {
    if (_state.sends == sends) return;
    _state = _state.copyWith(sends: sends);
    if (!_inBatch) notifyListeners();
  }

  /// True while [update] runs; mutators suppress [notifyListeners] so one
  /// logical transition fires a single notify.
  bool _inBatch = false;

  /// Applies multiple mutations as one change: [mutate] may call several
  /// `setXxx`, but listeners fire at most once (and only if state changed).
  void update(void Function(SessionPod) mutate) {
    final before = _state.revision;
    _inBatch = true;
    try {
      mutate(this);
    } finally {
      _inBatch = false;
    }
    if (_state.revision != before) notifyListeners();
  }

  void setPhase(SessionPhase phase) {
    if (_state.phase == phase) return;
    _state = _state.copyWith(phase: phase);
    if (!_inBatch) notifyListeners();
  }

  void setLaunchError(String? error) {
    final next = error == null
        ? _state.copyWith(clearLaunchError: true)
        : _state.copyWith(launchError: error);
    if (next == _state) return;
    _state = next;
    if (!_inBatch) notifyListeners();
  }

  void selectMember(String memberId) {
    if (_state.selectedMemberId == memberId) return;
    _state = _state.copyWith(selectedMemberId: memberId);
    if (!_inBatch) notifyListeners();
  }

  void setView(SessionWorkbenchView view) {
    if (_state.view == view) return;
    _state = _state.copyWith(view: view);
    if (!_inBatch) notifyListeners();
  }

  /// Notifies listeners that state derived outside this pod changed (member
  /// shell liveness, tab running flags). Pod-owned fields are untouched —
  /// this only makes workbench listeners re-read terminal liveness so a
  /// discarded / disconnected shell does not linger as a dead surface.
  void notifyExternalStateChanged() {
    if (_inBatch) return;
    _state = _state.withRevisionBumped();
    notifyListeners();
  }
}
