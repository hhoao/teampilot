import 'package:teampilot_agent_api/teampilot_agent_api.dart';

abstract interface class AntigravityExecutionHostServices
    implements AgentExecutionEnvironmentServices {
  String? get antigravityModel;
  String? get antigravityAdapterPath;
  AcpAdapterInstaller? get antigravityAcpInstaller;
}
