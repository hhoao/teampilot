import '../agent_capability.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

abstract interface class ManagedProviderCliBindingCapability
    implements AgentCapability {
  String? get sharedRowId;

  AppProviderConfig rowTemplate({
    required String managedProviderId,
    required String managedProviderName,
  });
}
