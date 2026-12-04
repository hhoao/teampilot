/// Isolate worker primitives for TeamPilot.
///
/// This package owns only the *plumbing* of a long-lived worker isolate:
/// spawning, the ready handshake, the command/event ports, startup and
/// shutdown timeouts, and an in-process launcher for tests.
///
/// It deliberately does **not** provide request/response correlation,
/// batching, cancellation, backpressure, or logging bridges. Those are
/// protocol decisions that belong to the worker's owner, not to the
/// lifecycle primitive.
library;

export 'src/long_lived.dart';
export 'src/one_shot.dart';
