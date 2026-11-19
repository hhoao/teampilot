import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

/// OpenAI ChatGPT OAuth via `codex login` (not API-key proxy presets).
///
/// Matched by category instead of a hard-coded id so duplicate rows created
/// from the official preset (e.g. `openai-official-2`) keep their login /
/// import / probe / launch-credential capabilities.
bool isOfficialCodexOAuthProvider(AppProviderConfig provider) {
  if (provider.cli != AgentId('codex') || !provider.isOfficial) return false;
  return provider.category == AppProviderCategory.official;
}
