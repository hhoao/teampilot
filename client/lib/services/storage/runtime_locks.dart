import 'package:teampilot_agent_api/teampilot_agent_api.dart' show LockPool;

/// Cross-instance lock and helper tables owned by one home plane.
///
/// Services that are constructed per call (repositories, config profiles,
/// plugin pools) still need to serialize writes to the same path or key.
/// Those tables used to be process-global statics; they now live here, so a
/// plane swap retires them with its `HomeStorage` and tests get one isolated
/// registry per storage instead of sharing state process-wide.
final class RuntimeLocks {
  final Map<String, LockPool> _pools = {};
  final Map<Type, Object> _helpers = {};

  /// Returns the shared pool for [namespace] (created on first use).
  LockPool pool(String namespace) =>
      _pools.putIfAbsent(namespace, LockPool.new);

  /// Returns the single helper instance of [T] for this plane.
  ///
  /// Used for stateful cross-instance coordinators (e.g. deletion barriers).
  T helper<T extends Object>(T Function() create) =>
      (_helpers[T] ??= create()) as T;
}
