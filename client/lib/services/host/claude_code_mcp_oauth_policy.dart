import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Preserves the Claude Code OAuth client identity and credential location.
class ClaudeCodeMcpOAuthPolicy implements McpOAuthPolicy {
  const ClaudeCodeMcpOAuthPolicy();

  @override
  String get clientMetadataUrl =>
      'https://claude.ai/oauth/claude-code-client-metadata';

  @override
  String credentialConfigDir(AgentHomeStorage storage) => RuntimeLayout(
    teampilotRoot: storage.rootPath,
    fs: storage.fs,
  ).appToolRoot('claude');
}
