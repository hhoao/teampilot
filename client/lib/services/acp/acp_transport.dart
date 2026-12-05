import 'dart:async';
import 'dart:typed_data';

/// Byte-pipe abstraction over an ACP agent process.
///
/// Implementations deliver raw NDJSON bytes via [input], accept
/// newline-terminated JSON-RPC frames via [write], and keep the agent's
/// stderr fully separate from the protocol channel.
abstract class AcpTransport {
  /// Raw stdout of the agent process (NDJSON bytes, no PTY).
  Stream<Uint8List> get input;

  /// Writes one JSON-RPC frame as a single newline-terminated line.
  void write(String frame);

  /// Agent stderr, kept separate from [input] (never merged).
  Stream<List<int>> get stderr;

  /// Gracefully terminates the agent (SIGTERM → timeout → SIGKILL).
  Future<void> close();

  /// Whether [close] has been requested.
  bool get isClosed;
}
