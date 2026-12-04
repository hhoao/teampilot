import 'dart:isolate';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_isolate/teampilot_isolate.dart';

import 'ssh_profile_worker.dart';

/// Serializable start payload for a profile worker isolate.
final class SshWorkerStart {
  const SshWorkerStart({required this.profileId});

  final String profileId;
}

/// Starts the worker actor inside the spawned profile isolate.
///
/// [SshProfileWorker.start] publishes its own ready handshake through [send],
/// which is the same host port the generic launcher watches for readiness.
@pragma('vm:entry-point')
void sshProfileWorkerMain(WorkerBootstrap<SshWorkerStart> bootstrap) {
  final worker = SshProfileWorker(
    bootstrap: SshWorkerBootstrap(
      profileId: bootstrap.start.profileId,
      uiPort: bootstrap.hostPort,
    ),
    send: bootstrap.hostPort.send,
  );
  worker.start();
}

/// One launched worker transport owned by a [SshWorkerLauncher].
class SshWorkerLaunch {
  const SshWorkerLaunch({
    required this.workerIdentity,
    required this.commands,
    required this.messages,
    required this.close,
  });

  /// Adapts the generic worker handle to the SSH worker's domain shape.
  factory SshWorkerLaunch.fromHandle(WorkerHandle handle) => SshWorkerLaunch(
    workerIdentity: handle.identity,
    commands: handle.commands,
    messages: handle.events,
    close: handle.close,
  );

  final Object workerIdentity;
  final SendPort commands;
  final Stream<Object?> messages;
  final Future<void> Function() close;
}

/// Starts a profile worker and exposes only its serializable message boundary.
abstract interface class SshWorkerLauncher {
  Future<SshWorkerLaunch> spawn({
    required SshProfile profile,
    required int generation,
    required String debugName,
  });
}

/// Production launcher that creates a dedicated named isolate per profile.
class IsolateSshWorkerLauncher implements SshWorkerLauncher {
  const IsolateSshWorkerLauncher({
    this.startupTimeout = const Duration(seconds: 5),
    this.shutdownTimeout = const Duration(seconds: 5),
  });

  final Duration startupTimeout;
  final Duration shutdownTimeout;

  @override
  Future<SshWorkerLaunch> spawn({
    required SshProfile profile,
    required int generation,
    required String debugName,
  }) async {
    final handle =
        await IsolateWorkerLauncher(
          startupTimeout: startupTimeout,
          shutdownTimeout: shutdownTimeout,
        ).spawn<SshWorkerStart>(
          debugName: debugName,
          main: sshProfileWorkerMain,
          start: SshWorkerStart(profileId: profile.id),
        );
    return SshWorkerLaunch.fromHandle(handle);
  }
}

/// In-process launcher used by tests and the explicit
/// `SSH_WORKER_CAPTURE_MODE=direct` capture mode.
class DirectSshWorkerLauncher implements SshWorkerLauncher {
  const DirectSshWorkerLauncher();

  @override
  Future<SshWorkerLaunch> spawn({
    required SshProfile profile,
    required int generation,
    required String debugName,
  }) async {
    final handle = await const DirectWorkerLauncher().spawn<SshWorkerStart>(
      debugName: debugName,
      main: sshProfileWorkerMain,
      start: SshWorkerStart(profileId: profile.id),
    );
    return SshWorkerLaunch.fromHandle(handle);
  }
}
