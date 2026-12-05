import '../../../terminal/terminal_session.dart';

/// Returns the shell currently displayed for a personal session.
///
/// SSH reconnect can leave the shell in [shells] rather than in
/// [resumeSession]. Keep the same fallback order for request creation
/// and the executor's actual shell acquisition.
TerminalSession? displayedPersonalResumeShell({
  required String sessionId,
  TerminalSession? resumeSession,
  required Map<String, TerminalSession> shells,
}) {
  final candidates = <TerminalSession?>[
    resumeSession,
    shells[sessionId],
    if (shells.length == 1) shells.values.first,
  ];
  for (final shell in candidates) {
    if (shell != null && !shell.isDisposed) return shell;
  }
  return null;
}
