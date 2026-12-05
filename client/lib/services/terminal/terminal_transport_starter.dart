import 'dart:async';

import 'package:flutter_pty_new/flutter_pty_new.dart';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../utils/logging/logger.dart';
import '../chat/runtime/pty/local_pty_transport.dart';
import 'terminal_transport.dart';

typedef TransportStarter =
    Future<TerminalTransport> Function(
      String executable, {
      required List<String> arguments,
      required String workingDirectory,
      required int columns,
      required int rows,
      Map<String, String>? environment,
    });

Future<TerminalTransport> defaultTransportStarter(
  String executable, {
  required List<String> arguments,
  required String workingDirectory,
  required int columns,
  required int rows,
  Map<String, String>? environment,
}) async {
  // Windows cannot start a bare command name (no PATHEXT in CreateProcess), so
  // npm `.cmd` shims and vendor binaries outside PATH must be resolved here or
  // the PTY dies with an opaque `Win32 error 2`.
  final spawnExecutable = CliSpawnPath(
    environment: environment,
  ).resolve(executable);
  final pty = Pty.start(
    spawnExecutable,
    arguments: arguments,
    workingDirectory: workingDirectory,
    columns: columns,
    rows: rows,
    environment: environment,
  );
  appLogger.d('Pty started');
  return LocalPtyTransport(pty);
}
