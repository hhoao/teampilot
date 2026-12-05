import 'dart:async';
import 'dart:isolate';

/// Runs a short-lived, CPU-bound computation on a fresh isolate.
///
/// The result is returned through `Isolate.exit`, so it is moved back rather
/// than copied. Captured inputs are still copied unless they are transferable
/// (for example a [TransferableTypedData] payload).
///
/// Use this for one-shot work. For a worker that stays alive across calls, use
/// [WorkerLauncher] instead.
///
/// On debug desktop/Android builds, a cold-start `Isolate.run` can hang while
/// the app is still booting. Boot-critical reads should stay on the calling
/// isolate (see the `preferIsolate` call sites).
Future<R> runCompute<R>(
  FutureOr<R> Function() computation, {
  String? debugName,
}) => Isolate.run(computation, debugName: debugName);
