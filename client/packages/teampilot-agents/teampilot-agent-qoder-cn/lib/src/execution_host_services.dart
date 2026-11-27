import 'package:teampilot_agent_api/teampilot_agent_api.dart';

typedef QoderCnSeedSessionAuth =
    Future<bool> Function({
      required String providerId,
      required String sessionConfigDir,
    });

abstract interface class QoderCnExecutionHostServices
    implements AgentExecutionEnvironmentServices {
  QoderCnSeedSessionAuth? get qoderCnSeedSessionAuth;
}
