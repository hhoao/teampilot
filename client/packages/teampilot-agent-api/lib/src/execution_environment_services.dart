import 'agent_host_environment.dart';
import 'agent_ports.dart';

abstract interface class AgentExecutionEnvironmentServices
    implements AgentHostEnvironmentServices {
  @override
  AgentHostEnvironment get hostEnvironment;

  AgentHomeStorage? get storage;
  AppProviderCatalog? get providerCatalog;
}