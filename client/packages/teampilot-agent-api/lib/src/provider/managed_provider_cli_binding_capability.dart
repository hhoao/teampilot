import '../agent_capability.dart';
import '../models/app_provider_config.dart';

abstract interface class ManagedProviderCliBindingCapability
    implements AgentCapability {
  String? get sharedRowId;

  AppProviderConfig rowTemplate({
    required String managedProviderId,
    required String managedProviderName,
  });
}
