import 'package:flutter/foundation.dart';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Resolved argv/cwd for [TerminalSession.connectWorkspaceShell].
@immutable
class WorkspaceShellLaunchPlan {
  const WorkspaceShellLaunchPlan({
    required this.executable,
    required this.arguments,
    required this.workingDirectory,
    required this.dialect,
    required this.inheritHostEnvironment,
    required this.runtimeTarget,
    required this.usesRemoteTransport,
  });

  final String executable;
  final List<String> arguments;
  final String workingDirectory;

  /// How the shell process spells paths. `wsl` identifies a `wsl.exe` shell;
  /// the other dialects are native locals.
  final PathDialect dialect;
  final bool inheritHostEnvironment;
  final RuntimeTarget runtimeTarget;
  final bool usesRemoteTransport;
}
