export 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show
        CredentialBindingKind,
        credentialBindingConfigKey,
        withCredentialBinding;

import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../cli/registry/capabilities/provider_capability.dart';
import '../cli/registry/cli_tool_registry.dart';

/// Resolves the binding for [provider]: an explicit config key wins; otherwise
/// the provider's CLI capability decides (Claude official → global link).
CredentialBindingKind resolveCredentialBinding(
  AppProviderConfig provider, {
  CliToolRegistry? registry,
}) {
  final raw = provider.config[credentialBindingConfigKey];
  if (raw != null) {
    return CredentialBindingKind.parse(raw);
  }
  final capability = (registry ?? CliToolRegistry.builtIn())
      .capability<ProviderCapability>(provider.cli);
  return capability?.defaultBinding(provider) ?? CredentialBindingKind.isolated;
}

Map<String, Object?> withCredentialBinding(
  Map<String, Object?> config,
  CredentialBindingKind binding,
) {
  return {...config, credentialBindingConfigKey: binding.value};
}

String globalClaudeCredentialPath(String homeDirectory, dynamic pathContext) {
  return pathContext.join(homeDirectory.trim(), '.claude', '.credentials.json');
}
