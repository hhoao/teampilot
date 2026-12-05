import '../../../services/chat/send/send_ports.dart';
import '../../../services/chat/send/send_transaction.dart';

/// `SendSessionPort` over the landing create/open + connect flow.
///
/// The two callbacks are built in `submitWorkspaceLandingMessage`; they capture
/// the workspace, launch draft, identity, and draft-cleaner so this class stays
/// free of BuildContext.
class LandingSendSessionPort implements SendSessionPort {
  LandingSendSessionPort({required this.createAndOpen, required this.connect});

  final Future<void> Function() createAndOpen;
  final Future<void> Function({required bool Function() cancelled}) connect;

  @override
  Future<void> ensureSession(SendTransaction tx) => createAndOpen();

  @override
  Future<void> ensureConnected(
    SendTransaction tx, {
    required bool Function() cancelled,
  }) => connect(cancelled: cancelled);
}

/// Optional worktree step. Runs after the journal is durable and before
/// connect; the entry supplies the callback so this class stays context-free.
class LandingWorktreePort implements SendWorktreePort {
  LandingWorktreePort(this.run);

  final Future<bool> Function(SendProgressSink progress) run;

  @override
  Future<bool> runWorktree(SendTransaction tx, SendProgressSink progress) =>
      run(progress);
}
