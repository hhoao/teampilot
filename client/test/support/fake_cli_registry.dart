import 'package:teampilot/services/cli/registry/agent_ports/agent_catalog.dart';

AgentCapabilityCatalog createTestCliRegistry() {
  final registry = AgentCatalog.instance;
  return registry;
}
