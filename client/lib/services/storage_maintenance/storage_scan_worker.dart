import 'dart:async';

import 'package:path/path.dart' as p;
import 'package:teampilot_isolate/teampilot_isolate.dart';

import '../io/filesystem.dart';
import '../io/local_filesystem.dart';
import 'directory_sizer.dart';
import 'storage_path_rules.dart';
import 'storage_usage_models.dart';

/// Start payload for the local-plane scan worker.
///
/// Only sessions that need a fresh measurement are included; cursor reuse is
/// decided on the host before the worker is spawned.
final class StorageScanWorkerStart {
  const StorageScanWorkerStart({
    required this.root,
    required this.specs,
    required this.sessions,
  });

  final String root;

  /// Per-tool disposable/protected path specs, sent to the isolate so it can
  /// rebuild the same [StoragePathRules] as the host.
  final Map<String, ToolStorageSpec> specs;
  final List<StorageScanWorkerSession> sessions;
}

/// One session directory to walk.
final class StorageScanWorkerSession {
  const StorageScanWorkerSession({
    required this.workspaceId,
    required this.sessionId,
    required this.dir,
  });

  final String workspaceId;
  final String sessionId;
  final String dir;
}

/// Host-visible progress; [done] counts finished sessions in this run.
final class StorageScanWorkerProgress {
  const StorageScanWorkerProgress({
    required this.done,
    required this.total,
    required this.bytes,
  });

  final int done;
  final int total;

  /// Bytes accumulated across every session walked so far, including the
  /// in-flight session's partial total.
  final int bytes;
}

/// One fully measured session.
final class StorageScanWorkerResult {
  const StorageScanWorkerResult({
    required this.workspaceId,
    required this.sessionId,
    required this.bytes,
    required this.logBytes,
    required this.cacheBytes,
    required this.runtimeMtimeMs,
    required this.rewindMtimeMs,
  });

  final String workspaceId;
  final String sessionId;
  final int bytes;
  final int logBytes;
  final int cacheBytes;
  final int runtimeMtimeMs;
  final int rewindMtimeMs;
}

/// Terminal event. Progress and result events may still be in flight.
final class StorageScanWorkerDone {
  const StorageScanWorkerDone({this.errored = false});

  final bool errored;
}

/// Host → worker cancellation. The worker stops after the session in flight
/// and still sends [StorageScanWorkerDone].
final class StorageScanWorkerCancel {
  const StorageScanWorkerCancel();
}

/// Worker entry point. Walks sessions over a local [LocalFilesystem], reusing
/// the same [DirectorySizer] and [StoragePathRules] as the in-process path.
@pragma('vm:entry-point')
void storageScanWorkerMain(WorkerBootstrap<StorageScanWorkerStart> bootstrap) {
  final host = WorkerHost.start(bootstrap.hostPort);
  var cancelled = false;
  host.control.listen((message) {
    if (message is StorageScanWorkerCancel) cancelled = true;
  });
  unawaited(_runWorker(host, bootstrap.start, () => cancelled));
}

Future<void> _runWorker(
  WorkerHost host,
  StorageScanWorkerStart start,
  bool Function() isCancelled,
) async {
  final fs = LocalFilesystem(pathContext: p.context);
  final rules = StoragePathRules(tools: start.specs);
  const sizer = DirectorySizer();
  final total = start.sessions.length;
  var totalBytes = 0;
  var errored = false;
  try {
    for (var i = 0; i < total; i++) {
      if (isCancelled()) break;
      final session = start.sessions[i];
      final runtimeMtime = await _mtimeMs(fs, session.dir, 'runtime');
      final rewindMtime = await _mtimeMs(fs, session.dir, 'rewind');
      var bytes = 0;
      var logBytes = 0;
      var cacheBytes = 0;
      await sizer.measure(
        fs,
        session.dir,
        isCancelled: isCancelled,
        onProgress: (measure) => host.send(
          StorageScanWorkerProgress(
            done: i,
            total: total,
            bytes: totalBytes + measure.bytes,
          ),
        ),
        onFile: (relativePath, size) {
          bytes += size;
          switch (rules.classify(relativePath)) {
            case StorageCategory.runtimeLogs:
              logBytes += size;
            case StorageCategory.cliCaches:
              cacheBytes += size;
            case StorageCategory.oldSessions:
            case null:
              break;
          }
        },
      );
      // A cancelled walk returns a partial session; never publish it as a
      // finished result.
      if (isCancelled()) break;
      totalBytes += bytes;
      host.send(
        StorageScanWorkerResult(
          workspaceId: session.workspaceId,
          sessionId: session.sessionId,
          bytes: bytes,
          logBytes: logBytes,
          cacheBytes: cacheBytes,
          runtimeMtimeMs: runtimeMtime,
          rewindMtimeMs: rewindMtime,
        ),
      );
      host.send(
        StorageScanWorkerProgress(done: i + 1, total: total, bytes: totalBytes),
      );
      // Give a cancel sent after this result a turn to be observed before the
      // next session starts.
      await Future<void>.delayed(Duration.zero);
    }
  } on Object {
    errored = true;
  } finally {
    host.send(StorageScanWorkerDone(errored: errored));
    host.dispose();
  }
}

Future<int> _mtimeMs(Filesystem fs, String dir, String child) async {
  final stat = await fs.lstat(fs.pathContext.join(dir, child));
  return stat.mtime?.millisecondsSinceEpoch ?? 0;
}
