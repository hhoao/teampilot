import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

import 'acp.dart';
import 'provider/claude_official_provider.dart';
import 'provider/claude_provider.dart';
import 'provider/claude_provider_credentials_service.dart';

CredentialBindingKind _credentialBinding(AppProviderConfig provider) {
  final raw = provider.config[credentialBindingConfigKey];
  if (raw != null) return CredentialBindingKind.parse(raw);
  return const ClaudeProviderCapability().defaultBinding(provider);
}

final class ClaudeBootstrapEntry implements CliBootstrapEntry {
  const ClaudeBootstrapEntry({
    required this.credentialsService,
    this.modelsService,
    this.acpAuthSource,
  });

  final ClaudeProviderCredentialsService credentialsService;
  final AgentApiModelCatalog? modelsService;

  /// Sync closure invoked from `ClaudeAcpCapability.buildEnvironment` at spawn
  /// time. Null → the adapter env carries only `CLAUDE_CONFIG_DIR`.
  final ClaudeAcpAuthSource? acpAuthSource;
}

/// Picks the Claude provider row that matches [selectedId] (trimmed).
///
/// Empty / missing / unmatched ids fall back to the first Official Claude
/// row so ACP still links Official credentials via contributeLaunch /
/// `ensureLinked` when the settings picker has no selection yet.
AppProviderConfig? pickClaudeAcpProvider({
  required List<AppProviderConfig> providers,
  required String? selectedId,
}) {
  final id = selectedId?.trim() ?? '';
  if (id.isNotEmpty) {
    for (final provider in providers) {
      if (provider.id == id) return provider;
    }
  }
  for (final provider in providers) {
    if (isOfficialClaudeProvider(provider)) return provider;
  }
  return null;
}

/// Maps the current Claude provider row to the ACP launch auth.
///
/// - Official (OAuth) → `official: true` + the effective credential path; no
///   API key / auth token is ever returned.
/// - Key / token in the provider's settings env (or its `apiKey` field) →
///   [ClaudeAcpAuth.apiKey] / [ClaudeAcpAuth.authToken]; `ANTHROPIC_BASE_URL`
///   → [ClaudeAcpAuth.baseUrl].
/// - Otherwise (or a null provider) → empty [ClaudeAcpAuth].
ClaudeAcpAuth claudeAcpAuthForProvider(
  AppProviderConfig? provider,
  ClaudeProviderCredentialsService credentials,
) {
  if (provider == null || provider.cli != AgentId('claude')) {
    return const ClaudeAcpAuth();
  }
  if (isOfficialClaudeProvider(provider)) {
    return ClaudeAcpAuth(
      official: true,
      officialCredentialsPath: credentials.effectiveCredentialPath(
        provider.id,
        binding: _credentialBinding(provider),
      ),
    );
  }
  final rawEnv = provider.config['env'];
  String envValue(String key) =>
      rawEnv is Map ? '${rawEnv[key] ?? ''}'.trim() : '';
  String? nonEmpty(String v) => v.isEmpty ? null : v;

  var apiKey = nonEmpty(envValue('ANTHROPIC_API_KEY'));
  var authToken = nonEmpty(envValue('ANTHROPIC_AUTH_TOKEN'));
  final rowKey = nonEmpty(provider.apiKey.trim());
  if (apiKey == null && authToken == null && rowKey != null) {
    if (provider.apiKeyField == 'ANTHROPIC_API_KEY') {
      apiKey = rowKey;
    } else {
      authToken = rowKey;
    }
  }
  return ClaudeAcpAuth(
    apiKey: apiKey,
    authToken: authToken,
    baseUrl: nonEmpty(envValue('ANTHROPIC_BASE_URL')),
  );
}
