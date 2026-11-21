// CliInstallerHost lives in teampilot-agent-api (Spec 11 §89.69).
export 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show CliInstallerHost, SshProfile;

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../../host/host_execution_environment.dart';
import '../../../host/host_script_runner.dart';
import '../../installer_types.dart';
import 'teampilot_node_install.dart';

class CliInstallContext {
  const CliInstallContext({
    required this.mode,
    required this.host,
    required this.hostEnvironment,
    this.sshProfile,
    this.node = TeampilotNodeInstall.standard,
  });

  final CliInstallMode mode;
  final CliInstallerHost host;
  final HostExecutionEnvironment hostEnvironment;
  final SshProfile? sshProfile;

  /// Shared Node/npm bootstrap (version, scripts, resolve-or-bootstrap).
  final TeampilotNodeInstall node;
}
