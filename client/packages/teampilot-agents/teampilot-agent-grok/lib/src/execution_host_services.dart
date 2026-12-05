import 'package:teampilot_agent_api/teampilot_agent_api.dart';

abstract interface class GrokExecutionHostServices
    implements AgentExecutionEnvironmentServices {
  AcpCredentialSource? get grokCredentialSource;
  AgentOAuthCredentialAuthority? get grokOAuthAuthority;
}
