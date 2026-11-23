import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Config key presets/forms use to pin the auth mode explicitly.
const antigravityAuthModeConfigKey = 'authMode';

/// How a provider row authenticates against the Antigravity ACP adapter.
///
/// The adapter reads `auth.type` from `settings.json`; only the API-key row
/// also needs `modelProvider: gemini` in the CLI settings.
enum AntigravityAuthMode {
  /// `oauth-personal`: the account signs in through `agy` and lives in the OS
  /// keyring (shared by every official row).
  official('oauth-personal'),

  /// `gemini-api-key`: `GEMINI_API_KEY` in the process env, never on disk.
  geminiApiKey('gemini-api-key'),

  /// `agent-platform`: Application Default Credentials from the host.
  adc('agent-platform');

  const AntigravityAuthMode(this.authType);

  final String authType;

  static AntigravityAuthMode? fromConfig(Object? raw) {
    final value = raw?.toString().trim().toLowerCase() ?? '';
    for (final mode in values) {
      if (value == mode.authType) return mode;
    }
    return switch (value) {
      'oauth' || 'google' => official,
      'gemini' || 'api-key' || 'api_key' => geminiApiKey,
      'adc' || 'vertex' => adc,
      _ => null,
    };
  }
}

/// Explicit `config.authMode` wins; otherwise the row shape decides:
/// official (flag or category) → Google account, cloud-provider rows → ADC,
/// the rest → API key.
AntigravityAuthMode resolveAntigravityAuthMode(AppProviderConfig? provider) {
  if (provider == null) return AntigravityAuthMode.official;
  final configured = AntigravityAuthMode.fromConfig(
    provider.config[antigravityAuthModeConfigKey],
  );
  if (configured != null) return configured;
  if (provider.isOfficial ||
      provider.category == AppProviderCategory.official) {
    return AntigravityAuthMode.official;
  }
  if (provider.category == AppProviderCategory.cloudProvider) {
    return AntigravityAuthMode.adc;
  }
  final id = provider.id.toLowerCase();
  if (id.contains('adc') ||
      id.contains('agent-platform') ||
      id.contains('vertex')) {
    return AntigravityAuthMode.adc;
  }
  return AntigravityAuthMode.geminiApiKey;
}
