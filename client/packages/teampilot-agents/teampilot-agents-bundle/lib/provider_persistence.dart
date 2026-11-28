import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_claude/teampilot_agent_claude.dart';
import 'package:teampilot_agent_codex/teampilot_agent_codex.dart';
import 'package:teampilot_agent_cursor/teampilot_agent_cursor.dart';
import 'package:teampilot_agent_flashskyai/teampilot_agent_flashskyai.dart';
import 'package:teampilot_agent_opencode/teampilot_agent_opencode.dart';
import 'package:teampilot_common/teampilot_common.dart';

Map<AgentId, ProviderPersistenceStrategy>
createBuiltInProviderPersistenceStrategies({
  required ClaudeProviderCredentialsService claudeCredentials,
  required CursorProviderCredentialsService cursorCredentials,
  required CodexProviderCredentialsService codexCredentials,
}) => {
  const AgentId('claude'): ClaudeProviderPersistence(
    credentials: claudeCredentials,
  ),
  const AgentId('cursor'): CursorProviderPersistence(
    credentials: cursorCredentials,
  ),
  const AgentId('codex'): CodexProviderPersistence(
    credentials: codexCredentials,
  ),
  const AgentId('opencode'): const OpencodeProviderPersistence(),
  const AgentId('flashskyai'): const FlashskyaiProviderPersistence(),
};
