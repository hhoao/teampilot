import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import 'package:teampilot/services/host/agent_catalog.dart';

AgentCapabilityCatalog createTestCliRegistry() {
  final registry = AgentCatalog.instance;
  return registry;
}
