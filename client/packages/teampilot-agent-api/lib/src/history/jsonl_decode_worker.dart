import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:teampilot_isolate/teampilot_isolate.dart';

/// JSONL 批解码的常驻 worker(全局共享一个实例)。
///
/// 替代每轮 live refresh 一次 `Isolate.run`(spawn + 销毁):JSONL CLI
/// (Claude/Codex/Cursor/FlashskyAI)的 tail 增量刷新每轮都解码新行,
/// 高频场景下消除每次 spawn 成本。worker 无状态(只做解码),
/// 空闲 [idleTimeout] 后退出,下次调用按需重拉。
///
/// Spawn / ready 失败时丢弃 worker 并回退到当前 isolate 同步解码,
/// 避免 Linux debug 下子 isolate 永不 resume 时留下「未 ready 又未 dead」
/// 的僵尸单例(此后所有 session 历史加载都会得到空事件列表)。
class JsonlDecodeWorker {
  JsonlDecodeWorker._();

  static final JsonlDecodeWorker instance = JsonlDecodeWorker._();

  /// worker 空闲时长(测试可缩短以验证空闲回收)。
  Duration idleTimeout = const Duration(seconds: 30);

  /// 等待 worker ready 的最长时间。超时后标死并回退本地解码。
  @visibleForTesting
  Duration readyTimeout = const Duration(seconds: 10);

  _JsonlWorker? _worker;

  Future<List<Map<String, dynamic>?>> decode(List<List<int>> lines) async {
    if (lines.isEmpty) return const [];

    // Large cold transcripts (Codex rollouts can be multi-MB) pay more to
    // copy into the resident worker than they save — decode in-place.
    var totalBytes = 0;
    for (final line in lines) {
      totalBytes += line.length;
      if (totalBytes >= _syncDecodeMinBytes) {
        return decodeJsonlLinesSync(lines);
      }
    }

    final sw = Stopwatch()..start();
    final neededSpawn = _worker == null || _worker!.isDead;
    try {
      final worker = _ensureWorker();
      final result = await worker.decode(lines);
      if (kDebugMode && sw.elapsedMilliseconds >= 50) {
        debugPrint(
          '[ai-history-timing] jsonl-decode lines=${lines.length} '
          'spawn=$neededSpawn ms=${sw.elapsedMilliseconds}',
        );
      }
      return result;
    } on TimeoutException {
      _discardWorker();
      return decodeJsonlLinesSync(lines);
    } on WorkerStartupException {
      _discardWorker();
      return decodeJsonlLinesSync(lines);
    } on StateError {
      _discardWorker();
      return decodeJsonlLinesSync(lines);
    }
  }

  static const _syncDecodeMinBytes = 64 * 1024;

  _JsonlWorker _ensureWorker() {
    final existing = _worker;
    if (existing != null && !existing.isDead) return existing;
    existing?.close();
    final worker = _JsonlWorker(
      idleTimeout: idleTimeout,
      readyTimeout: readyTimeout,
    );
    _worker = worker;
    return worker;
  }

  void _discardWorker() {
    final worker = _worker;
    _worker = null;
    worker?.close();
  }

  /// 安装一个永不 ready 的僵尸 worker,用于验证 ready 超时回退。
  @visibleForTesting
  void debugInstallZombieWorker() {
    _discardWorker();
    _worker = _JsonlWorker.zombie(readyTimeout: readyTimeout);
  }

  @visibleForTesting
  void dispose() {
    _discardWorker();
  }
}

/// 当前 isolate 上同步批解码(worker 不可用时的回退路径)。
List<Map<String, dynamic>?> decodeJsonlLinesSync(List<List<int>> lines) {
  if (lines.isEmpty) return const [];
  return [
    for (final line in lines)
      _tryDecode(utf8.decode(line, allowMalformed: true)),
  ];
}

/// 单 worker 客户端:spawn + 请求/响应协议。
class _JsonlWorker {
  _JsonlWorker({required this.idleTimeout, required this.readyTimeout}) {
    _launch();
  }

  /// 测试用:不 spawn,永远等不到 ready。
  _JsonlWorker.zombie({required this.readyTimeout})
    : idleTimeout = Duration.zero;

  final Duration idleTimeout;
  final Duration readyTimeout;

  final _ready = Completer<WorkerRpcClient>();
  WorkerHandle? _handle;
  WorkerRpcClient? _rpc;
  var _failed = false;
  var _closed = false;

  bool get isDead => _failed || _closed;

  Future<void> _launch() async {
    try {
      final handle = await IsolateWorkerLauncher(startupTimeout: readyTimeout)
          .spawn<_JsonlStart>(
            debugName: 'transcript-tail-decoder',
            main: _jsonlDecodeWorkerMain,
            start: _JsonlStart(idleTimeoutMillis: idleTimeout.inMilliseconds),
          );
      if (isDead) {
        unawaited(handle.kill());
        return;
      }
      _handle = handle;
      final rpc = WorkerRpcClient(handle, onFailure: _fail);
      _rpc = rpc;
      if (!_ready.isCompleted) _ready.complete(rpc);
    } on Object catch (error, stackTrace) {
      _fail(error, stackTrace);
    }
  }

  Future<List<Map<String, dynamic>?>> decode(List<List<int>> lines) async {
    if (isDead) {
      throw StateError('transcript-tail-decoder worker dead');
    }
    final rpc = await _waitReady();
    if (isDead) {
      throw StateError('transcript-tail-decoder worker dead');
    }
    return rpc.call<List<Map<String, dynamic>?>>(lines);
  }

  Future<WorkerRpcClient> _waitReady() {
    return _ready.future.timeout(
      readyTimeout,
      onTimeout: () {
        final error = TimeoutException(
          'transcript-tail-decoder worker not ready',
          readyTimeout,
        );
        _fail(error, StackTrace.current);
        throw error;
      },
    );
  }

  void _fail(Object error, StackTrace stackTrace) {
    if (_failed) return;
    _failed = true;
    if (!_ready.isCompleted) _ready.completeError(error, stackTrace);
  }

  void close() {
    if (_closed) return;
    _closed = true;
    final rpc = _rpc;
    final handle = _handle;
    _rpc = null;
    _handle = null;
    rpc?.dispose();
    _fail(
      StateError('transcript-tail-decoder worker closed'),
      StackTrace.current,
    );
    if (handle != null) unawaited(handle.kill());
  }
}

final class _JsonlStart {
  const _JsonlStart({required this.idleTimeoutMillis});

  final int idleTimeoutMillis;
}

/// Worker 入口:常驻解码(无状态),空闲超时后退出。
///
/// 空闲计时器只在响应发出后重新武装,避免大 transcript 全量解码期间
/// 被空闲退出打断。
@pragma('vm:entry-point')
void _jsonlDecodeWorkerMain(WorkerBootstrap<_JsonlStart> bootstrap) {
  final host = WorkerHost.start(bootstrap.hostPort);
  Timer? idleTimer;

  void exit() {
    idleTimer?.cancel();
    host.dispose();
  }

  void armIdleTimer() {
    idleTimer?.cancel();
    idleTimer = Timer(
      Duration(milliseconds: bootstrap.start.idleTimeoutMillis),
      exit,
    );
  }

  armIdleTimer();
  WorkerRpcHost.start(
    host,
    handle: (Object? payload) {
      idleTimer?.cancel();
      try {
        return decodeJsonlLinesSync(payload as List<List<int>>);
      } finally {
        armIdleTimer();
      }
    },
  );
}

Map<String, dynamic>? _tryDecode(String line) {
  try {
    final decoded = jsonDecode(line);
    if (decoded is Map<String, dynamic>) return decoded;
    if (decoded is Map) return Map<String, dynamic>.from(decoded);
  } on FormatException {
    return null;
  }
  return null;
}

/// 批解码入口(替代原 `Isolate.run` 实现):行 → 常驻 worker → 解码结果。
/// worker 不可用时回退 [decodeJsonlLinesSync]。
Future<List<Map<String, dynamic>?>> decodeJsonlLines(List<List<int>> lines) {
  if (lines.isEmpty) return Future.value(const []);
  return JsonlDecodeWorker.instance.decode(lines);
}
