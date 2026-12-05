import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import 'agent_node_installer.dart';
import 'cli_installer_host.dart';
import 'installer_types.dart';

class CliInstallContext {
  const CliInstallContext({
    required this.mode,
    required this.host,
    required this.hostEnvironment,
    this.sshProfile,
    this.node = const UnavailableNodeInstaller(),
  });

  final CliInstallMode mode;
  final CliInstallerHost host;
  final HostExecutionEnvironment hostEnvironment;
  final SshProfile? sshProfile;

  /// Shared Node/npm bootstrap (version, scripts, resolve-or-bootstrap).
  final AgentNodeInstaller node;
}
