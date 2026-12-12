import 'dart:async';

import 'package:teampilot_isolate/teampilot_isolate.dart';

import 'storage_scan_worker.dart';

/// Host-side driver for [storageScanWorkerMain].
///
/// One run spawns one worker and closes it when the worker sends
/// [StorageScanWorkerDone] or the run fails.
final class StorageScanWorkerClient {
  StorageScanWorkerClient({WorkerLauncher? launcher})
    : _launcher = launcher ?? const IsolateWorkerLauncher();

  final WorkerLauncher _launcher;
  WorkerHandle? _handle;
  bool _cancelRequested = false;

  /// Spawns a worker for [start] and streams its progress, results, and the
  /// terminal done event. Errors surface on the stream.
  Stream<Object> run(StorageScanWorkerStart start) {
    final controller = StreamController<Object>();
    _cancelRequested = false;
    unawaited(_drive(start, controller));
    return controller.stream;
  }

  /// Best-effort cancellation. The worker finishes the session in flight and
  /// then sends [StorageScanWorkerDone].
  void cancel() {
    _cancelRequested = true;
    _handle?.commands.send(const StorageScanWorkerCancel());
  }

  Future<void> _drive(
    StorageScanWorkerStart start,
    StreamController<Object> controller,
  ) async {
    WorkerHandle? handle;
    try {
      handle = await _launcher.spawn<StorageScanWorkerStart>(
        debugName: 'storage-scan-worker',
        main: storageScanWorkerMain,
        start: start,
      );
      _handle = handle;
      if (_cancelRequested) {
        handle.commands.send(const StorageScanWorkerCancel());
      }
      await for (final message in handle.events) {
        if (message != null &&
            (message is StorageScanWorkerProgress ||
                message is StorageScanWorkerResult ||
                message is StorageScanWorkerDone)) {
          if (!controller.isClosed) controller.add(message);
        }
        if (message is StorageScanWorkerDone) break;
      }
    } on Object catch (error, stackTrace) {
      if (!controller.isClosed) controller.addError(error, stackTrace);
    } finally {
      _handle = null;
      if (handle != null) {
        try {
          await handle.close();
        } on Object {
          // The run already succeeded or failed; a teardown error must not
          // escape the unawaited driver.
        }
      }
      if (!controller.isClosed) await controller.close();
    }
  }
}
