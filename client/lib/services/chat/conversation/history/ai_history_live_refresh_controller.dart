import 'dart:async';

import '../../../../cubits/ai_history_seat.dart';
import '../../../../utils/logging/logger.dart';
import '../../../io/filesystem.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'transcript_change_signal.dart';

/// Narrow start/stop surface for [TranscriptChangeSignal] (and test fakes).
abstract interface class TranscriptChangeSignalHandle {
  Future<void> start();
  Future<void> stop();
}

typedef AiHistoryLiveRefreshSignalFactory =
    TranscriptChangeSignalHandle Function({
      required Filesystem fs,
      required String? Function() watchRoot,
      required List<String> Function() cacheTokenPaths,
      required void Function() onChanged,
      required Duration pollInterval,
    });

/// Owns transcript watch/poll while History is visible; coalesces softReloads.
class AiHistoryLiveRefreshController {
  AiHistoryLiveRefreshController({
    required AiHistorySeat seat,
    required Filesystem Function() fs,
    required Future<AiHistoryWatchMeta?> Function() resolveWatchMeta,
    AiHistoryLiveRefreshSignalFactory? createSignal,
    Duration? metaRetryInterval,
    this.reloadMinInterval = const Duration(seconds: 1),
  }) : _seat = seat,
       _fs = fs,
       _resolveWatchMeta = resolveWatchMeta,
       _createSignal = createSignal ?? _defaultCreateSignal,
       _metaRetryIntervalOverride = metaRetryInterval;

  final AiHistorySeat _seat;
  final Filesystem Function() _fs;
  final Future<AiHistoryWatchMeta?> Function() _resolveWatchMeta;
  final AiHistoryLiveRefreshSignalFactory _createSignal;
  final Duration? _metaRetryIntervalOverride;

  /// 两次 reload 之间的最小间隔;持续输出时把高频变更合并为一次刷新。
  final Duration reloadMinInterval;

  AiHistoryWatchMeta? _meta;
  TranscriptChangeSignalHandle? _signal;
  Timer? _metaRetryTimer;
  DateTime? _lastReloadAt;
  Timer? _throttleTimer;
  bool _started = false;
  bool _reloadInFlight = false;
  bool _reloadQueued = false;

  /// Meta 重试的固定周期定时器与"探测已发出、等待返回"标志。
  bool _metaProbePending = false;

  /// True while [start] / [ensureStarted] has begun and [stop] has not finished.
  bool get isActive => _started;

  /// Starts watching transcript changes.
  ///
  /// When [skipInitialRefresh] is true, attaches the change signal without
  /// calling [refreshNow]. Use after the caller already soft-reloaded (e.g.
  /// [AiHistoryCubit.softReloadOrLoad] on History remount) so we do not stack
  /// a second softReload.
  Future<void> start({bool skipInitialRefresh = false}) async {
    if (_started) return;
    _started = true;
    appLogger.d(
      '[live-refresh-diag] controller start skip=$skipInitialRefresh',
    );
    if (!skipInitialRefresh) {
      await refreshNow();
      // Mount refresh is not a throttle baseline — throttling only coalesces
      // change/poll-driven reloads after the first live change.
      _lastReloadAt = null;
    }
    if (!_started) {
      appLogger.d(
        '[live-refresh-diag] start aborted during refreshNow '
        '(stopped mid-flight)',
      );
      return;
    }
    await _attachSignal();
    _syncMetaRetry();
    appLogger.d('[live-refresh-diag] start done (signal attached)');
  }

  /// Idempotent alias for [start] (History continue / remount callers).
  Future<void> ensureStarted({bool skipInitialRefresh = false}) =>
      start(skipInitialRefresh: skipInitialRefresh);

  Future<void> stop() async {
    if (!_started) return;
    _started = false;
    appLogger.d('[live-refresh-diag] controller stop');
    _reloadQueued = false;
    _throttleTimer?.cancel();
    _throttleTimer = null;
    _lastReloadAt = null;
    _cancelMetaRetry();
    final signal = _signal;
    _signal = null;
    await signal?.stop();
  }

  /// Force one softReload (e.g. return-to-History).
  Future<void> refreshNow() => _requestReload();

  Duration _pollIntervalFor(Filesystem filesystem) {
    return const Duration(milliseconds: 2000);
  }

  Future<void> _attachSignal() async {
    await _signal?.stop();
    if (!_started) return;

    final filesystem = _fs();
    final pollInterval = _pollIntervalFor(filesystem);

    _signal = _createSignal(
      fs: filesystem,
      watchRoot: () => _meta?.changeWatchRoot,
      cacheTokenPaths: () => _meta?.cacheTokenPaths ?? const [],
      onChanged: _onTranscriptChanged,
      pollInterval: pollInterval,
    );
    await _signal!.start();
  }

  void _onTranscriptChanged() {
    if (!_started) return;
    unawaited(_requestReload());
  }

  void _cancelMetaRetry() {
    _metaRetryTimer?.cancel();
    _metaRetryTimer = null;
    _metaProbePending = false;
  }

  void _syncMetaRetry() {
    if (!_started || _meta != null) {
      _cancelMetaRetry();
      return;
    }
    if (_metaRetryTimer != null || _metaProbePending) return;
    final interval = _metaRetryIntervalOverride ?? _pollIntervalFor(_fs());
    // 固定节奏重试 watch meta:只做轻量探测,不重跑 seat 软重载;meta
    // 出现后再走一次正常 reload 挂变化信号。
    _metaRetryTimer = Timer.periodic(interval, (_) {
      if (!_started || _meta != null) {
        _cancelMetaRetry();
        return;
      }
      _metaProbePending = true;
      unawaited(_probeMetaOnly());
    });
  }

  /// 仅重试 meta 探测,不重跑 seat 软重载;meta 出现后再走一次正常 reload
  /// (此时 attach 变化信号)。
  Future<void> _probeMetaOnly() async {
    try {
      final next = await _resolveWatchMeta();
      if (!_started) return;
      if (next != null) {
        // 不预置 _meta:交给 _requestReload 以 previous=null 语义 rearm 信号。
        await _requestReload(preResolvedMeta: next);
      }
    } on Object catch (e, st) {
      appLogger.w(
        '[ai-history-live-refresh] meta probe failed: $e',
        error: e,
        stackTrace: st,
      );
    } finally {
      _metaProbePending = false;
    }
  }

  bool _metaWatchChanged(
    AiHistoryWatchMeta? previous,
    AiHistoryWatchMeta next,
  ) {
    if (previous == null) return true;
    if (previous.changeWatchRoot != next.changeWatchRoot) return true;
    final a = previous.cacheTokenPaths;
    final b = next.cacheTokenPaths;
    if (a.length != b.length) return true;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return true;
    }
    return false;
  }

  Future<void> _requestReload({
    bool skipThrottle = false,
    AiHistoryWatchMeta? preResolvedMeta,
  }) async {
    if (!_started) return;
    if (!skipThrottle) {
      final now = DateTime.now();
      final last = _lastReloadAt;
      if (last != null && now.difference(last) < reloadMinInterval) {
        _reloadQueued = true;
        _throttleTimer ??= Timer(reloadMinInterval - now.difference(last), () {
          _throttleTimer = null;
          if (_started && _reloadQueued) {
            _reloadQueued = false;
            unawaited(_requestReload());
          }
        });
        return;
      }
      _lastReloadAt = now;
    }
    if (_reloadInFlight) {
      _reloadQueued = true;
      return;
    }
    _reloadInFlight = true;
    try {
      do {
        _reloadQueued = false;
        if (!_started) break;
        final previous = _meta;
        try {
          // Probe 已解析出 meta 时直接复用,避免同一轮查询链跑两遍;
          // 未预解析时照常自行解析(previous 保持 null → 触发 rearm)。
          final next = preResolvedMeta ?? await _resolveWatchMeta();
          if (!_started) break;
          appLogger.d(
            '[live-refresh-diag] meta '
            '${next == null ? 'null' : 'root=${next.changeWatchRoot} '
                      'tokens=${next.cacheTokenPaths.length}'} '
            'prevNull=${previous == null}',
          );
          if (next != null) {
            // Rearm only when a live signal already exists and watch targets
            // change (null→meta or root/paths). Start attaches after refreshNow.
            final shouldRearm =
                _signal != null && _metaWatchChanged(previous, next);
            _meta = next;
            await _seat.softReload();
            if (!_started) break;
            if (shouldRearm) {
              await _attachSignal();
            }
          } else {
            await _seat.softReload();
          }
        } on Object catch (e, st) {
          // Keep last [_meta]; softReload errors are already swallowed in seat.
          appLogger.w(
            '[ai-history-live-refresh] reload failed: $e',
            error: e,
            stackTrace: st,
          );
        }
        _syncMetaRetry();
      } while (_reloadQueued && _started);
    } finally {
      _reloadInFlight = false;
    }
    if (_reloadQueued && _started) {
      unawaited(_requestReload(skipThrottle: true));
    }
  }

  static TranscriptChangeSignalHandle _defaultCreateSignal({
    required Filesystem fs,
    required String? Function() watchRoot,
    required List<String> Function() cacheTokenPaths,
    required void Function() onChanged,
    required Duration pollInterval,
  }) {
    return _TranscriptChangeSignalAdapter(
      TranscriptChangeSignal(
        fs: fs,
        watchRoot: watchRoot,
        cacheTokenPaths: cacheTokenPaths,
        onChanged: onChanged,
        pollInterval: pollInterval,
      ),
    );
  }
}

final class _TranscriptChangeSignalAdapter
    implements TranscriptChangeSignalHandle {
  _TranscriptChangeSignalAdapter(this._inner);

  final TranscriptChangeSignal _inner;

  @override
  Future<void> start() => _inner.start();

  @override
  Future<void> stop() => _inner.stop();
}
