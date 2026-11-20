import 'package:teampilot_common/teampilot_common.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_opencode/teampilot_agent_opencode.dart';
import 'package:teampilot_agent_opencode/teampilot_agent_opencode.dart';
import 'package:teampilot_agent_opencode/teampilot_agent_opencode.dart';
import 'provider/opencode_credential_kind.dart';

/// Built-in opencode provider presets.
///
/// The saved provider **id** (slugified from `name`) becomes opencode's
/// provider key — it is stamped as `opencode.json` `"model": "<id>/<model>"`
/// (TUI) and as `opencode run --model <id>/<model>` (headless), and the key
/// written under `providers.<id>` in opencode.json. So each
/// preset is named to slugify to a provider id opencode recognises natively
/// (`openai`, `anthropic`, `google`, `openrouter`, `deepseek`, `xai`, `groq`).
///
/// The last preset is a generic OpenAI-compatible template: it carries
/// `config.npm = "@ai-sdk/openai-compatible"` so a custom/proxy endpoint
/// resolves even though its id is not in opencode's catalog. Users fill in the
/// Base URL and API key.
///
/// The first preset is the **only** OpenCode row. The paid Go plan is not a
/// second row: it is a binding on that one row, and each model resolves to the
/// upstream namespace that actually serves it (see [OpencodeGoLayer] and
/// `OpencodeModelNamespace.forModel`).
class OpencodeProviderPresets {
  const OpencodeProviderPresets._();

  static const all = <AppProviderPreset>[
    AppProviderPreset(
      id: "opencode",
      label: "OpenCode (official)",
      template: AppProviderConfig(
        id: "opencode",
        cli: AgentId('opencode'),
        name: "OpenCode",
        websiteUrl: "https://opencode.ai",
        apiKeyUrl: "https://opencode.ai/console",
        category: AppProviderCategory.official,
        defaultModel: "deepseek-v4.1-flash-free",
        isOfficial: true,
        // Free Zen models need no credential at all; an API key only becomes
        // required once the provider holds one or binds the Go layer.
        config: {OpencodeCredentialConfigKeys.kind: 'none'},
      ),
    ),
    AppProviderPreset(
      id: "openai",
      label: "OpenAI",
      template: AppProviderConfig(
        id: "openai",
        cli: AgentId('opencode'),
        name: "OpenAI",
        websiteUrl: "https://openai.com",
        apiKeyUrl: "https://platform.openai.com/api-keys",
        category: AppProviderCategory.official,
        baseUrl: "https://api.openai.com/v1",
        defaultModel: "gpt-4o",
        icon: "openai",
        iconColor: "#00A67E",
        config: {OpencodeCredentialConfigKeys.kind: 'apiKey'},
      ),
    ),
    AppProviderPreset(
      id: "anthropic",
      label: "Anthropic (Claude)",
      template: AppProviderConfig(
        id: "anthropic",
        cli: AgentId('opencode'),
        name: "Anthropic",
        websiteUrl: "https://www.anthropic.com",
        apiKeyUrl: "https://console.anthropic.com/settings/keys",
        category: AppProviderCategory.official,
        defaultModel: "claude-sonnet-4-5",
        icon: "anthropic",
        iconColor: "#D4915D",
        config: {OpencodeCredentialConfigKeys.kind: 'apiKey'},
      ),
    ),
    AppProviderPreset(
      id: "google",
      label: "Google (Gemini)",
      template: AppProviderConfig(
        id: "google",
        cli: AgentId('opencode'),
        name: "Google",
        websiteUrl: "https://ai.google.dev",
        apiKeyUrl: "https://aistudio.google.com/apikey",
        category: AppProviderCategory.official,
        defaultModel: "gemini-2.0-flash",
        icon: "gemini",
        config: {OpencodeCredentialConfigKeys.kind: 'apiKey'},
      ),
    ),
    AppProviderPreset(
      id: "openrouter",
      label: "OpenRouter",
      template: AppProviderConfig(
        id: "openrouter",
        cli: AgentId('opencode'),
        name: "OpenRouter",
        websiteUrl: "https://openrouter.ai",
        apiKeyUrl: "https://openrouter.ai/keys",
        category: AppProviderCategory.aggregator,
        baseUrl: "https://openrouter.ai/api/v1",
        defaultModel: "anthropic/claude-sonnet-4",
        icon: "openrouter",
        config: {OpencodeCredentialConfigKeys.kind: 'apiKey'},
      ),
    ),
    AppProviderPreset(
      id: "deepseek",
      label: "DeepSeek",
      template: AppProviderConfig(
        id: "deepseek",
        cli: AgentId('opencode'),
        name: "DeepSeek",
        websiteUrl: "https://www.deepseek.com",
        apiKeyUrl: "https://platform.deepseek.com/api_keys",
        category: AppProviderCategory.cnOfficial,
        baseUrl: "https://api.deepseek.com",
        defaultModel: "deepseek-chat",
        icon: "deepseek",
        config: {OpencodeCredentialConfigKeys.kind: 'apiKey'},
      ),
    ),
    AppProviderPreset(
      id: "xai",
      label: "xAI (Grok)",
      template: AppProviderConfig(
        id: "xai",
        cli: AgentId('opencode'),
        name: "xAI",
        websiteUrl: "https://x.ai",
        apiKeyUrl: "https://console.x.ai",
        category: AppProviderCategory.official,
        baseUrl: "https://api.x.ai/v1",
        defaultModel: "grok-3",
        config: {OpencodeCredentialConfigKeys.kind: 'apiKey'},
      ),
    ),
    AppProviderPreset(
      id: "groq",
      label: "Groq",
      template: AppProviderConfig(
        id: "groq",
        cli: AgentId('opencode'),
        name: "Groq",
        websiteUrl: "https://groq.com",
        apiKeyUrl: "https://console.groq.com/keys",
        category: AppProviderCategory.thirdParty,
        baseUrl: "https://api.groq.com/openai/v1",
        defaultModel: "llama-3.3-70b-versatile",
        config: {OpencodeCredentialConfigKeys.kind: 'apiKey'},
      ),
    ),
    AppProviderPreset(
      id: "openai-compatible",
      label: "OpenAI Compatible (custom)",
      template: AppProviderConfig(
        id: "openai-compatible",
        cli: AgentId('opencode'),
        name: "OpenAI Compatible",
        category: AppProviderCategory.custom,
        config: {
          OpencodeCredentialConfigKeys.kind: 'apiKey',
          "npm": "@ai-sdk/openai-compatible",
        },
      ),
    ),
  ];

  static AppProviderPreset? byId(String id) {
    final key = id.trim();
    for (final preset in all) {
      if (preset.id == key) return preset;
    }
    // Rows saved before the Go/Zen merge carried their own `opencode-go` id.
    if (key == OpencodeGoLayer.namespace) return all.first;
    return null;
  }
}
