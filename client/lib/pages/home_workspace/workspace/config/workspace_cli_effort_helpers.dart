import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';

/// Show effort picker when the tool exposes any effort UI for [provider]/[model].
bool workspaceCliShowsEffortPicker({
  required AgentCapabilityCatalog registry,
  required AgentId cli,
  required AppProviderConfig? provider,
  required String model,
}) {
  final capability = registry.capability<ProviderCapability>(cli);
  if (capability == null || provider == null) return false;
  if (capability.teamPickerPlacement() == EffortPickerPlacement.hidden &&
      capability.memberPickerPlacement(provider: provider) ==
          EffortPickerPlacement.hidden &&
      capability.providerPickerPlacement(provider) ==
          EffortPickerPlacement.hidden) {
    return false;
  }
  return capability.isApplicable(model: model.trim());
}

List<String> workspaceCliEffortCandidates({
  required AgentCapabilityCatalog registry,
  required AgentId cli,
  required AppProviderConfig? provider,
  required String model,
}) {
  final capability = registry.capability<ProviderCapability>(cli);
  if (capability == null) return const [];
  return capability.effortCandidates(model: model, provider: provider);
}

String workspaceCliDefaultEffort({
  required AgentCapabilityCatalog registry,
  required AgentId cli,
  required AppProviderConfig? provider,
  required String model,
}) {
  final capability = registry.capability<ProviderCapability>(cli);
  if (capability == null) return '';
  return capability.defaultEffort(model: model, provider: provider);
}
