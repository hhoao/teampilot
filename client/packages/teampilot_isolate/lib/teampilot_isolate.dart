/// Isolate worker primitives for TeamPilot.
///
/// This package owns the *plumbing* of a long-lived worker isolate: spawning,
/// the ready handshake, the command/event ports, startup and shutdown
/// timeouts, an in-process launcher for tests, and an optional request/response
/// layer ([WorkerRpcClient] / [WorkerRpcHost]) with correlation ids, timeouts,
/// and failure fan-out.
///
/// It deliberately does **not** provide batching, backpressure, routing by
/// domain key, or logging bridges. Those are protocol decisions that belong to
/// the worker's owner, not to the lifecycle primitive.
library;

export 'src/long_lived.dart';
export 'src/one_shot.dart';
export 'src/rpc.dart';
