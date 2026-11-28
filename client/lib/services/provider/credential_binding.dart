export 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show
        CredentialBindingKind,
        credentialBindingConfigKey,
        withCredentialBinding;

import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import 'package:teampilot/services/host/agent_catalog.dart';

/// Resolves the binding for [provider]: an explicit config key wins; otherwise
/// the provider's CLI capability decides (Claude official → global link).
CredentialBindingKind resolveCredentialBinding(
  AppProviderConfig provider, {
  AgentCapabilityCatalog? registry,
}) {
  final raw = provider.config[credentialBindingConfigKey];
  if (raw != null) {
    return CredentialBindingKind.parse(raw);
  }
  final capability = (registry ?? AgentCatalog.instance)
      .capability<ProviderCapability>(provider.cli);
  return capability?.defaultBinding(provider) ?? CredentialBindingKind.isolated;
}

String globalClaudeCredentialPath(String homeDirectory, dynamic pathContext) {
  return pathContext.join(homeDirectory.trim(), '.claude', '.credentials.json');
}
