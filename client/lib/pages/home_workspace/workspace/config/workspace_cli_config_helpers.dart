import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../../../services/cli/registry/capabilities/provider_capability.dart';
import '../../../../services/cli/registry/cli_tool_registry.dart';

bool workspaceCliSupportsProviderCatalog(
  AgentIdentityRef cli,
  CliToolRegistry registry,
) => registry.capability<ProviderCapability>(cli) != null;

List<String> workspaceCliModelCandidates({
  required CliToolRegistry registry,
  required AgentIdentityRef cli,
  required String providerId,
  required AppProviderConfig? appProvider,
  required String currentModel,
}) {
  final capability = registry.capability<ProviderCapability>(cli);
  if (capability == null) return const [];
  return capability.modelCandidates(
    provider: appProvider,
    providerId: providerId,
    currentModel: currentModel,
  );
}

String workspaceCliDefaultModelForProvider(
  CliToolRegistry registry,
  AgentIdentityRef cli,
  AppProviderConfig? provider, {
  required String providerId,
}) {
  final capability = registry.capability<ProviderCapability>(cli);
  if (capability == null) return '';
  return capability.defaultModel(provider: provider, providerId: providerId);
}

bool workspaceCliHidesModelPicker(
  CliToolRegistry registry,
  AgentIdentityRef cli,
  AppProviderConfig? provider,
) {
  if (provider == null) return true;
  final capability = registry.capability<ProviderCapability>(cli);
  if (capability == null) return true;
  return capability.pickerMode(provider) == ProviderModelPickerMode.hidden;
}
