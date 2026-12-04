import 'dart:async';

import 'package:meta/meta.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:sqlite3_connection_pool/sqlite3_connection_pool.dart';
import 'package:teampilot_isolate/teampilot_isolate.dart';

/// opencode SQLite 查询函数签名。
///
/// 必须是**顶层或静态**函数(闭包不可跨 isolate 发送),[args] 为可发送参数。
typedef SqliteQueryFn = Object? Function(Database db, Object? args);

/// opencode SQLite 常驻 worker 池:每个 dbPath 一个长驻 isolate + 一个
/// 常驻只读连接,查询走消息队列。
///
/// 相比每次查询 `Isolate.run` + `sqlite3.open`:
///  - 消除每次 spawn(~1-5ms)与 40MB+ WAL 库的重复 open(最重的成本);
///  - 连接级页面缓存跨查询保持热,重复查询不再重新读页;
///  - isolate 单线程天然串行,同库查询永不并发。
///
/// worker 空闲 [idleTimeout] 后自动关闭连接退出,下一次查询按需重拉;
/// 也可在会话关闭时显式 [dispose]。
///
/// 防挂死:单条查询超过 [queryTimeout] 客户端强制失败并弃用该 worker
/// (下次查询按需重建);worker 空闲退出时所有在途查询立即失败。二者都
/// 保证一次瞬时卡顿只会表现为可重试的查询失败,绝不让 seat 的
/// `正在加载对话历史` 永久停在 loading。
class OpencodeSqliteWorkerPool {
  OpencodeSqliteWorkerPool._();

  static final OpencodeSqliteWorkerPool instance = OpencodeSqliteWorkerPool._();

  /// worker 空闲时长(超过则关闭连接退出,下次查询按需重拉)。
  /// 测试可缩短以验证空闲回收。
  Duration idleTimeout = const Duration(seconds: 30);

  /// 单条查询客户端超时:worker 不响应(原生池卡死 / FFI 阻塞 / 队列
  /// 堆积)时强制失败,而不是无限等待。90MB 级大库全量 locate 实测
  /// 百毫秒级,30s 对慢速磁盘/远程快照也足够宽裕。
  Duration queryTimeout = const Duration(seconds: 30);

  final Map<String, _SqliteWorker> _workers = {};

  Future<T?> run<T>({
    required String dbPath,
    required SqliteQueryFn query,
    Object? args,
  }) async {
    var worker = _workers[dbPath];
    if (worker == null || worker.isDead) {
      worker = _SqliteWorker(dbPath, idleTimeout, queryTimeout);
      _workers[dbPath] = worker;
    }
    return worker.run<T>(query, args);
  }

  /// 显式回收(会话关闭时调用)。
  void dispose(String dbPath) {
    _workers.remove(dbPath)?.close();
  }

  /// 显式回收并等待 worker 关闭原生连接后再返回(测试 tearDown 删除
  /// db 文件/目录用 — Windows 上打开的句柄会阻止删除,errno=32)。
  @visibleForTesting
  Future<void> disposeAndWait(String dbPath) async {
    final worker = _workers.remove(dbPath);
    if (worker == null) return;
    await worker.closeAndWait();
  }

  /// 回收所有 worker 并等待关闭(测试全局 tearDown 用)。
  @visibleForTesting
  Future<void> disposeAllAndWait() async {
    final workers = List<_SqliteWorker>.of(_workers.values);
    _workers.clear();
    for (final worker in workers) {
      await worker.closeAndWait();
    }
  }

  @visibleForTesting
  int get liveWorkerCount => _workers.length;
}

/// 单 dbPath 的 worker 客户端:负责 spawn 与请求/响应协议。
class _SqliteWorker {
  _SqliteWorker(this.dbPath, this.idleTimeout, this.queryTimeout) {
    _launch();
  }

  static const _readyTimeout = Duration(seconds: 10);

  final String dbPath;
  final Duration idleTimeout;
  final Duration queryTimeout;

  final _ready = Completer<WorkerRpcClient>();
  WorkerHandle? _handle;
  WorkerRpcClient? _rpc;
  var _failed = false;
  var _closed = false;

  /// worker 已死(空闲退出/spawn 失败/显式关闭/查询超时弃用)→ 池中条目下次 run 时替换。
  bool get isDead => _failed || _closed;

  Future<void> _launch() async {
    try {
      final handle = await IsolateWorkerLauncher(startupTimeout: _readyTimeout)
          .spawn<_SqliteStart>(
            debugName: 'opencode-sqlite-read',
            main: _sqliteWorkerMain,
            start: _SqliteStart(
              dbPath: dbPath,
              idleTimeoutMillis: idleTimeout.inMilliseconds,
            ),
          );
      if (isDead) {
        unawaited(handle.kill());
        return;
      }
      _handle = handle;
      final rpc = WorkerRpcClient(
        handle,
        requestTimeout: queryTimeout,
        onFailure: (error, stackTrace) =>
            _fail(error, stackTrace, killWorker: true),
        onEvent: _onWorkerEvent,
      );
      _rpc = rpc;
      if (!_ready.isCompleted) _ready.complete(rpc);
    } on Object catch (error, stackTrace) {
      _fail(error, stackTrace);
    }
  }

  Future<T?> run<T>(SqliteQueryFn query, Object? args) async {
    if (isDead) {
      throw StateError('opencode sqlite worker dead for $dbPath');
    }
    final WorkerRpcClient rpc;
    try {
      rpc = await _waitReady();
    } on TimeoutException {
      return null;
    } on WorkerStartupException {
      return null;
    } on StateError {
      // The worker died (idle exit / close) while this call was waiting.
      return null;
    }
    if (isDead) return null;
    return rpc.call<T?>(_SqliteQuery(query, args));
  }

  /// 等 ready 消息,限时避免永久等待。
  Future<WorkerRpcClient> _waitReady() {
    return _ready.future.timeout(
      _readyTimeout,
      onTimeout: () {
        final error = TimeoutException(
          'opencode sqlite worker not ready: $dbPath',
        );
        _fail(error, StackTrace.current, killWorker: true);
        throw error;
      },
    );
  }

  void _fail(Object error, StackTrace stackTrace, {bool killWorker = false}) {
    if (_failed) return;
    _failed = true;
    if (!_ready.isCompleted) _ready.completeError(error, stackTrace);
    if (!killWorker) return;
    final handle = _handle;
    _handle = null;
    if (handle == null) return;
    // 弃用 worker:尽力先让 worker 关掉原生池,再 kill(被 FFI 阻塞时
    // kill 是尽力而为,无法打断原生调用)。
    try {
      handle.commands.send(const _CloseRequest());
    } on Object {
      // best-effort
    }
    unawaited(handle.kill());
  }

  /// The worker announces its own idle exit before tearing down. A query still
  /// waiting on a busy lease would otherwise hang until the client timeout;
  /// fail it now and detach the dead worker.
  void _onWorkerEvent(Object? message) {
    if (message is! _WorkerExited) return;
    _fail(
      StateError('opencode sqlite worker exited: $dbPath'),
      StackTrace.current,
    );
    final handle = _handle;
    _handle = null;
    _rpc?.dispose();
    _rpc = null;
    if (handle != null) unawaited(handle.release());
  }

  void close() {
    final handle = _detachForClose();
    if (handle == null) return;
    handle.commands.send(const _CloseRequest());
    unawaited(handle.release());
  }

  /// 通知 worker 关闭并等待它确认已关闭原生连接(Windows 上删除 db
  /// 文件前必须等句柄释放;空闲超时路径也会让 isolate 自行退出)。
  Future<void> closeAndWait() async {
    final handle = _detachForClose();
    if (handle == null) return;
    handle.commands.send(const _CloseRequest());
    try {
      await handle.exited.timeout(const Duration(seconds: 10));
    } on TimeoutException {
      // Worker 未确认(可能卡在 FFI):尽力 kill,不阻塞测试。
      await handle.kill();
    }
    await handle.release();
  }

  WorkerHandle? _detachForClose() {
    if (_closed) return null;
    _closed = true;
    final rpc = _rpc;
    final handle = _handle;
    _rpc = null;
    _handle = null;
    rpc?.dispose();
    _fail(
      StateError('opencode sqlite worker closed: $dbPath'),
      StackTrace.current,
    );
    return handle;
  }
}

final class _SqliteStart {
  const _SqliteStart({required this.dbPath, required this.idleTimeoutMillis});

  final String dbPath;
  final int idleTimeoutMillis;
}

final class _SqliteQuery {
  const _SqliteQuery(this.query, this.args);

  final SqliteQueryFn query;
  final Object? args;
}

/// Worker 入口(顶层函数,可被 Isolate.spawn):连接由官方
/// [SqliteConnectionPool] 托管(每个 dbPath 一个 Rust 全局池,连接跨查询
/// 保持热、可并行读),本 worker 作为"非 UI isolate 宿主"执行查询块
/// (多 SELECT + 片段拼装)与租约管理,空闲超时后关池退出。
@pragma('vm:entry-point')
void _sqliteWorkerMain(WorkerBootstrap<_SqliteStart> bootstrap) {
  final start = bootstrap.start;
  final pool = SqliteConnectionPool.open(
    name: start.dbPath,
    openConnections: () {
      final writer = _openReadOnlyConnection(start.dbPath);
      final reader = _openReadOnlyConnection(start.dbPath);
      return PoolConnections(
        writer,
        [reader],
        // 指纹/计数查询重复执行,LRU 语句缓存避免重复 prepare。
        preparedStatementCacheSize: 16,
      );
    },
  );

  final host = WorkerHost.start(bootstrap.hostPort);
  Timer? idleTimer;
  var exited = false;

  void exit() {
    if (exited) return;
    exited = true;
    idleTimer?.cancel();
    // Announce before closing the port: a query blocked on a busy lease must
    // fail now instead of waiting for the isolate to finish tearing down.
    host.send(const _WorkerExited());
    host.dispose();
    pool.close();
  }

  void armIdleTimer() {
    idleTimer?.cancel();
    idleTimer = Timer(Duration(milliseconds: start.idleTimeoutMillis), exit);
  }

  armIdleTimer();
  WorkerRpcHost.start(
    host,
    handle: (Object? payload) async {
      final request = payload as _SqliteQuery;
      // Do not cancel the idle timer here: a query that blocks on a busy lease
      // must still be bounded by the idle window so it fails instead of
      // hanging. The timer is re-armed when the query completes.
      try {
        // 与旧 Isolate.run 语义一致:查询失败 → null,不抛出。
        Object? result;
        ConnectionLease? lease;
        try {
          lease = await pool.reader();
          result = await lease.unsafeAccess(
            (connection) => request.query(connection.database, request.args),
          );
        } on Object {
          result = null;
        } finally {
          lease?.returnLease();
        }
        return result;
      } finally {
        if (!exited) armIdleTimer();
      }
    },
    onControl: (Object? message) {
      if (message is _CloseRequest) exit();
    },
  );
}

Database _openReadOnlyConnection(String dbPath) {
  final db = sqlite3.open(dbPath, mode: OpenMode.readOnly);
  db.execute('PRAGMA query_only = true');
  return db;
}

/// 显式关池请求(客户端 dispose 时发送,worker 立即关池退出)。
final class _CloseRequest {
  const _CloseRequest();
}

/// Worker → host: the idle timer fired and the worker is closing its pool.
///
/// Sent explicitly so a query still waiting on a busy lease fails right away
/// instead of hanging until the client timeout.
final class _WorkerExited {
  const _WorkerExited();
}
