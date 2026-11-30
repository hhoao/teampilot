import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot/services/chat/rewind/rewind_work_gate.dart';
import 'package:teampilot/services/chat/rewind/seat_rewind_paths.dart';
import 'package:teampilot/services/chat/rewind/seat_rewind_store.dart';

import '../../../utils/logging/logger.dart';

/// One local seat process that rewind can stop and relaunch.
abstract interface class SeatProcess {
  bool get turnInFlight;
  bool get localRuntime;
  Future<void> stopAndWait();
  Future<void> recordNativeSessionId(String? nativeSessionId);
  Future<void> relaunch();
}

/// Optional: a [SeatProcess] that can keep its agent process alive across a
/// rewind by loading the target session in place.
///
/// Separate from [SeatProcess] so PTY seats and existing fakes stay unchanged.
/// ACP seats implement it; a PTY has no session to reload.
abstract interface class SeatSessionSwitcher {
  /// Whether a rewind may try the in-place switch. Must be cheap and must not
  /// stop or launch anything.
  bool get canSwitchSession;

  /// Loads [nativeSessionId] on the live runtime. Returns false when the
  /// switch failed and the seat has to be stopped and relaunched.
  Future<bool> switchSession(String nativeSessionId);
}

/// Creates and deletes the personal session that a fork copies into.
abstract interface class ForkSessionCreator {
  Future<String> createPersonal({
    required String workspaceId,
    required AgentId cli,
    required String display,
    required String? workingDirectory,
    required String? nativeSessionId,
  });
  Future<void> deleteSession(String sessionId);
}

/// Restores the work tree around [SeatRewindStore.restore] and creates a
/// session around [SeatRewindStore.forkAt]. Does not shell out to Git.
final class RewindForkService {
  RewindForkService({RewindWorkGate? gate}) : gate = gate ?? RewindWorkGate();

  final RewindWorkGate gate;

  /// Restore [commit] into [store] and bring [seat] back onto it.
  ///
  /// [allowTurnInFlight] exists only for the edit rollback: the send already
  /// failed, so discarding whatever turn latched is correct and leaving the
  /// seat on the parent branch would strand the user with no way back.
  ///
  /// [reuseProcess] asks for the fast path: when the seat is a
  /// [SeatSessionSwitcher] that can switch, the agent process is kept (no
  /// `initialize`, no relaunch) and the target branch's session is loaded on
  /// it. Anything the fast path cannot do (a PTY seat, no recorded native
  /// session, a failed switch) falls back to stop + relaunch.
  Future<void> rewind({
    required SeatRewindStore store,
    required SeatProcess seat,
    required String commit,
    bool allowTurnInFlight = false,
    bool reuseProcess = false,
    List<RewindCheckpoint>? checkpoints,
    void Function()? onRestored,
  }) async {
    if (!allowTurnInFlight && seat.turnInFlight) {
      throw StateError('Cannot rewind while a turn is in flight');
    }
    await gate.waitForSnapshot(store.gitDir);
    if (!gate.begin(store.gitDir)) {
      throw StateError('Cannot rewind while another rewind is running');
    }
    try {
      final startedAt = DateTime.now();
      final lookupStartedAt = DateTime.now();
      // Callers that already read the graph pass it in: a second `git log` over
      // the seat repo costs as much as the checkout itself.
      final graph = checkpoints ?? await store.checkpoints();
      String? nativeSessionId;
      for (final checkpoint in graph) {
        if (checkpoint.commit == commit) {
          nativeSessionId = checkpoint.nativeSessionId;
          break;
        }
      }
      final lookupMs = DateTime.now()
          .difference(lookupStartedAt)
          .inMilliseconds;
      final switcher = reuseProcess && seat is SeatSessionSwitcher
          ? seat as SeatSessionSwitcher
          : null;
      final switchable = switcher != null && switcher.canSwitchSession;
      final canSwitch = switchable && (nativeSessionId ?? '').isNotEmpty;
      // The fast path restores the work tree under a live (idle) agent; the
      // fallback stops the agent first, as it always has.
      var stopMs = 0;
      if (!canSwitch) {
        stopMs = await _timed(
          () => seat.stopAndWait().timeout(const Duration(seconds: 20)),
        );
      }
      final restoreMs = await _timed(() => store.restore(commit));
      // The work tree is now on the target branch. Callers must treat a
      // failure after this point as "restore happened".
      onRestored?.call();
      final recordMs = await _timed(
        () => seat.recordNativeSessionId(nativeSessionId),
      );
      var switchMs = 0;
      var switched = false;
      if (canSwitch) {
        switchMs = await _timed(() async {
          switched = await switcher.switchSession(nativeSessionId!);
        });
        if (!switched) {
          // The switch failed and left nothing usable to prompt: stop whatever
          // survived, then relaunch the normal way. The restore ran under the
          // live agent, so redo it once the agent can no longer flush its own
          // shutdown state over the restored files.
          stopMs += await _timed(
            () => seat.stopAndWait().timeout(const Duration(seconds: 20)),
          );
          await store.restore(commit);
        }
      }
      var relaunchMs = 0;
      if (!switched) {
        relaunchMs = await _timed(seat.relaunch);
      }
      // Say *why* the fast path did not run: a silent `reuse=off` hides a
      // missing native session id, which makes every edit pay for a relaunch.
      String reuse;
      if (!reuseProcess) {
        reuse = 'off(not-requested)';
      } else if (!switchable) {
        reuse = switcher == null ? 'off(no-switcher)' : 'off(seat-declined)';
      } else if (!canSwitch) {
        reuse = 'off(no-native-session)';
      } else {
        reuse = switched ? 'switched' : 'failed';
      }
      appLogger.d(
        '[rewind] commit=${_shortCommit(commit)} '
        'reuse=$reuse '
        'lookupMs=$lookupMs stopMs=$stopMs restoreMs=$restoreMs '
        'recordMs=$recordMs switchMs=$switchMs relaunchMs=$relaunchMs '
        'totalMs=${DateTime.now().difference(startedAt).inMilliseconds}',
      );
    } finally {
      gate.end(store.gitDir);
    }
  }

  /// Runs [action] and returns how long it took, for the rewind stage log.
  static Future<int> _timed(Future<void> Function() action) async {
    final startedAt = DateTime.now();
    await action();
    return DateTime.now().difference(startedAt).inMilliseconds;
  }

  static String _shortCommit(String commit) =>
      commit.length <= 8 ? commit : commit.substring(0, 8);

  /// Create a personal session, then copy [commit] from [source] into it.
  Future<String> fork({
    required SeatRewindStore source,
    required String commit,
    required SeatRewindTarget destTarget,
    required String destGitDir,
    required String destWorkTree,
    required ForkSessionCreator sessions,
    required String workspaceId,
    required AgentId cli,
    required String display,
    required String? workingDirectory,
  }) async {
    // A fork only reads the source repo's objects. It must still wait for an
    // in-flight snapshot to settle, but it must not claim the work-tree lock:
    // otherwise the source's next turn checkpoint is silently dropped.
    await gate.waitForSnapshot(source.gitDir);
    String? nativeSessionId;
    for (final checkpoint in await source.checkpoints()) {
      if (checkpoint.commit == commit) {
        nativeSessionId = checkpoint.nativeSessionId;
        break;
      }
    }
    final sessionId = await sessions.createPersonal(
      workspaceId: workspaceId,
      cli: cli,
      display: display,
      workingDirectory: workingDirectory,
      nativeSessionId: nativeSessionId,
    );
    try {
      await source.forkAt(
        commit: commit,
        destGitDir: destGitDir,
        destWorkTree: destWorkTree,
        destTarget: destTarget,
      );
    } catch (_) {
      await sessions.deleteSession(sessionId);
      rethrow;
    }
    return sessionId;
  }
}
