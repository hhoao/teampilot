import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'claude_official_provider.dart';

/// CLI aliases accepted by `claude --model` (see Claude Code `MODEL_ALIASES`).
///
/// These are stable CLI contract names, not a model catalog: full ids come
/// from the account's live `/models` list. Keep them so a pre-configure picker
/// and manual entry still have the documented short names.
class ClaudeModelCatalog {
  const ClaudeModelCatalog._();

  static const aliases = <String>[
    'sonnet',
    'opus',
    'haiku',
    'best',
    'sonnet[1m]',
    'opus[1m]',
    'opusplan',
  ];

  static List<String> knownModelsForProvider(AppProviderConfig? provider) {
    if (provider != null && isOfficialClaudeProvider(provider)) {
      return aliases;
    }
    return const [];
  }

  static List<String> knownModelsForProviderId(
    String providerId, {
    AppProviderConfig? provider,
  }) {
    if (provider != null) {
      return knownModelsForProvider(provider);
    }
    if (providerId.trim() == 'claude-official') {
      return aliases;
    }
    return const [];
  }
}
