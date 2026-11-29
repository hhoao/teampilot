import 'dart:typed_data';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'agent_terminal_transport.dart';

final class AgentSshCommandResult {
  const AgentSshCommandResult({
    required this.exitCode,
    required this.stdout,
    required this.stderr,
  });

  final int? exitCode;
  final Uint8List stdout;
  final Uint8List stderr;
}

/// Remote shell session used by agent login dialogs.
abstract interface class AgentSshSession {
  Future<String> run(String command);

  Future<AgentSshCommandResult> runWithResult(String command);

  Future<AgentTerminalTransport> openPty({
    required String command,
    required int columns,
    required int rows,
  });

  Future<void> close();
}

/// Opens a shell session for [profile].
typedef AgentSshSessionOpener =
    Future<AgentSshSession> Function(SshProfile profile);
