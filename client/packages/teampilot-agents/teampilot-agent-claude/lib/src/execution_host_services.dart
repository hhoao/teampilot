import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

import 'acp.dart';

abstract interface class ClaudeExecutionHostServices
    implements AgentExecutionEnvironmentServices {
  ClaudeAcpAuthSource? get claudeAcpAuthSource;
  String Function(String cliExecutable)? get claudeLocateAdapter;

  /// Registry lookup shared by adapter installers; null until the app wires
  /// one, and in tests/fixtures.
  AcpAdapterReleaseSource? get acpAdapterReleases;
}
