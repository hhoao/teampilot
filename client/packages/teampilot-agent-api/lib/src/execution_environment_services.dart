import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

import 'agent_ports.dart';

abstract interface class AgentExecutionEnvironmentServices
    implements AgentHostServices {
  AgentHomeStorage? get storage;
  AppProviderCatalog? get providerCatalog;
}
