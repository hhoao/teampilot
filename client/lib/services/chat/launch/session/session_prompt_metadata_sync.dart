import 'dart:async';
import 'dart:io';

import '../chat_state_port.dart';
import '../session_launch_host.dart';
import '../../../../models/app_session.dart';
import '../../../../utils/session/session_display_title.dart';

/// Minimum gap between touch persists for one session.
const sessionActivityTouchDebounceMs = 5000;

/// Auto-rename and debounced `updatedAt` touches for user activity and turns.
class SessionPromptMetadataSync {
  SessionPromptMetadataSync({
    required SessionLaunchHost host,
    required ChatDataSnapshot Function() state,
    int Function()? nowMs,
  }) : _host = host,
       _state = state,
       _nowMs = nowMs ?? (() => DateTime.now().millisecondsSinceEpoch);

  final SessionLaunchHost _host;
  final ChatDataSnapshot Function() _state;
  final int Function() _nowMs;
  final _lastTouchTimes = <String, int>{};

  void Function(String line)? autoRenameOnFirstPrompt(String sessionId) {
    if (sessionId.startsWith('local-')) return null;
    if (_host.sessionRepository == null) return null;
    return (line) {
      unawaited(applyFirstPromptTitle(sessionId, line));
    };
  }

  /// Renames an untitled session from the first operator prompt.
  ///
  /// Used by keyboard capture and compose-landing PTY inject (which bypasses
  /// [FirstUserLineCapture]).
  Future<void> applyFirstPromptTitle(
    String sessionId,
    String firstPrompt, {
    bool allowTeamGeneration = false,
  }) async {
    if (sessionId.startsWith('local-')) return;
    await _maybeAutoRenameFromFirstPrompt(
      sessionId,
      firstPrompt,
      allowTeamGeneration: allowTeamGeneration,
    );
  }

  /// Renames [sessionId] to [title] only when it has no display title yet.
  ///
  /// Manual renames, reused sessions that already carry a title, and builder
  /// sessions with a persisted title are left untouched.
  Future<void> applySessionTitle(String sessionId, String title) async {
    if (sessionId.startsWith('local-')) return;
    if (_host.isClosed) return;
    final repo = _host.sessionRepository;
    if (repo == null) return;
    final trimmed = title.trim();
    if (trimmed.isEmpty) return;
    AppSession? session;
    for (final s in _state().sessions) {
      if (s.sessionId == sessionId) {
        session = s;
        break;
      }
    }
    if (session == null || session.display.trim().isNotEmpty) return;
    await _host.renameSession(repo, sessionId, trimmed);
  }

  /// Bumps [AppSession.updatedAt] for user activity (compose inject, mailbox,
  /// keyboard Enter). Debounced per session.
  void touchOnUserActivity(String sessionId) => _touch(sessionId);

  /// Bumps [AppSession.updatedAt] when a session stops running a turn, so an
  /// agent reply that lands after the operator looked away still makes the row
  /// read "just now" and sorts as recently updated. Shares the debounce window
  /// with [touchOnUserActivity] — a prompt and its short turn cost one write.
  void touchOnTurnEnded(String sessionId) => _touch(sessionId);

  void _touch(String sessionId) {
    if (sessionId.startsWith('local-')) return;
    final repo = _host.sessionRepository;
    if (repo == null) return;
    final now = _nowMs();
    final last = _lastTouchTimes[sessionId] ?? 0;
    if (now - last < sessionActivityTouchDebounceMs) return;
    _lastTouchTimes[sessionId] = now;
    // Best-effort. A turn can end as the test (or a closing workspace) drops
    // the session file; a sharing violation must not escape this unawaited
    // future.
    unawaited(
      repo.touchSession(sessionId).catchError((Object error, StackTrace stack) {
        if (error is FileSystemException) return null;
        Error.throwWithStackTrace(error, stack);
      }),
    );
    if (_host.isClosed) return;
    AppSession? current;
    for (final s in _state().sessions) {
      if (s.sessionId == sessionId) {
        current = s;
        break;
      }
    }
    if (current == null) return;
    _host.replaceSessionSnapshot(current.copyWith(updatedAt: now));
  }

  /// Keyboard path: [EveryUserLineCapture] already drops blank submits.
  void Function(String line)? autoTouchOnEveryPrompt(String sessionId) {
    if (sessionId.startsWith('local-')) return null;
    if (_host.sessionRepository == null) return null;
    return (_) => touchOnUserActivity(sessionId);
  }

  Future<void> _maybeAutoRenameFromFirstPrompt(
    String sessionId,
    String firstPrompt, {
    bool allowTeamGeneration = false,
  }) async {
    if (_host.isClosed) return;
    AppSession? session;
    for (final s in _state().sessions) {
      if (s.sessionId == sessionId) {
        session = s;
        break;
      }
    }
    if (session == null) return;
    // Builder kickoff is an app-owned envelope, not an operator title source.
    if (session.purpose == SessionPurpose.teamGeneration &&
        !allowTeamGeneration) {
      return;
    }
    final title = deriveSessionTitleFromFirstPrompt(firstPrompt);
    if (title.isEmpty) return;
    await applySessionTitle(sessionId, title);
  }
}
