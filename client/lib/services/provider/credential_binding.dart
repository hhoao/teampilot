export 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show
        CredentialBindingKind,
        credentialBindingConfigKey,
        withCredentialBinding;

import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import 'package:teampilot/services/cli/agent_capability_catalog.dart';

/// Resolves the binding for [provider]: an explicit config key wins; otherwise
/// the provider's CLI capability decides.
CredentialBindingKind resolveCredentialBinding(
  AppProviderConfig provider, {
  required AgentCapabilityCatalog registry,
}) {
  final raw = provider.config[credentialBindingConfigKey];
  if (raw != null) {
    return CredentialBindingKind.parse(raw);
  }
  final capability = registry.capability<ProviderCapability>(provider.cli);
  return capability?.defaultBinding(provider) ?? CredentialBindingKind.isolated;
}
