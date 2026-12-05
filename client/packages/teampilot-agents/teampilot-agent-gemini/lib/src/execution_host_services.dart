import 'package:teampilot_agent_api/teampilot_agent_api.dart';

abstract interface class GeminiExecutionHostServices
    implements AgentExecutionEnvironmentServices {
  AcpCredentialSource? get geminiCredentialSource;
}
