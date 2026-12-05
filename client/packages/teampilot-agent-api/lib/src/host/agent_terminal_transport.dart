import 'dart:typed_data';

/// Host terminal transport used by agent login dialogs.
abstract interface class AgentTerminalTransport {
  Stream<Uint8List> get output;
  Future<int> get done;
  int? get pid;
  void write(Uint8List data);
  void resize(int rows, int columns);
  void close();
}

/// Starts a local/remote transport for an agent login TUI.
typedef AgentTransportStarter =
    Future<AgentTerminalTransport> Function(
      String executable, {
      required List<String> arguments,
      required String workingDirectory,
      required int columns,
      required int rows,
      Map<String, String>? environment,
    });
