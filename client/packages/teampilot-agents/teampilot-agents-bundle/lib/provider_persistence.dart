import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_claude/teampilot_agent_claude.dart';
import 'package:teampilot_agent_codex/teampilot_agent_codex.dart';
import 'package:teampilot_agent_cursor/teampilot_agent_cursor.dart';
import 'package:teampilot_agent_flashskyai/teampilot_agent_flashskyai.dart';
import 'package:teampilot_agent_opencode/teampilot_agent_opencode.dart';
import 'package:teampilot_common/teampilot_common.dart';

final class BuiltInProviderPersistenceStrategyResolver
    implements ProviderPersistenceStrategyResolver {
  const BuiltInProviderPersistenceStrategyResolver();

  @override
  ProviderPersistenceStrategy? resolve(
    AgentId cli,
    ProviderPersistenceContext context,
  ) => switch (cli) {
    const AgentId('claude') => ClaudeProviderPersistence(
      credentials: ClaudeProviderCredentialsService(
        storage: context.storage,
        fs: context.fs,
        basePath: context.basePath,
        resolveHomeDirectory: context.resolveHome,
      ),
    ),
    const AgentId('cursor') => CursorProviderPersistence(
      credentials: CursorProviderCredentialsService(
        storage: context.storage,
        fs: context.fs,
        basePath: context.basePath,
      ),
    ),
    const AgentId('codex') => CodexProviderPersistence(
      credentials: CodexProviderCredentialsService(
        storage: context.storage,
        fs: context.fs,
        basePath: context.basePath,
      ),
    ),
    const AgentId('opencode') => const OpencodeProviderPersistence(),
    const AgentId('flashskyai') => const FlashskyaiProviderPersistence(),
    _ => null,
  };
}
