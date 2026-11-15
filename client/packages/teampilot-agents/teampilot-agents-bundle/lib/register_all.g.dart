// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
import 'package:teampilot_agent_api/teampilot_agent_api.dart' as api;
import 'package:teampilot_common/teampilot_common.dart' as common;
import 'package:teampilot_agent_antigravity/teampilot_agent_antigravity.dart' as a0;
import 'package:teampilot_agent_claude/teampilot_agent_claude.dart' as a1;
import 'package:teampilot_agent_codebuddy/teampilot_agent_codebuddy.dart' as a2;
import 'package:teampilot_agent_codex/teampilot_agent_codex.dart' as a3;
import 'package:teampilot_agent_cursor/teampilot_agent_cursor.dart' as a4;
import 'package:teampilot_agent_flashskyai/teampilot_agent_flashskyai.dart' as a5;
import 'package:teampilot_agent_gemini/teampilot_agent_gemini.dart' as a6;
import 'package:teampilot_agent_grok/teampilot_agent_grok.dart' as a7;
import 'package:teampilot_agent_opencode/teampilot_agent_opencode.dart' as a8;
import 'package:teampilot_agent_qoder/teampilot_agent_qoder.dart' as a9;
import 'package:teampilot_agent_qoder_cn/teampilot_agent_qoder_cn.dart' as a10;

void registerAllAgents(api.AgentRegistry registry, api.AgentContext context) {
  registry.defaultId = const common.AgentId('claude');
  registry.register(a0.AntigravityAgentDefinition(context));
  registry.register(a1.ClaudeAgentDefinition(context));
  registry.register(a2.CodebuddyAgentDefinition(context));
  registry.register(a3.CodexAgentDefinition(context));
  registry.register(a4.CursorAgentDefinition(context));
  registry.register(a5.FlashskyaiAgentDefinition(context));
  registry.register(a6.GeminiAgentDefinition(context));
  registry.register(a7.GrokAgentDefinition(context));
  registry.register(a8.OpencodeAgentDefinition(context));
  registry.register(a9.QoderAgentDefinition(context));
  registry.register(a10.QodercnAgentDefinition(context));
}

/// Every agent identity registered by [registerAllAgents],
/// in id order. Usable before the registry is configured.
const List<common.AgentId> builtInAgentIds = <common.AgentId>[
  common.AgentId('antigravity'),
  common.AgentId('claude'),
  common.AgentId('codebuddy'),
  common.AgentId('codex'),
  common.AgentId('cursor'),
  common.AgentId('flashskyai'),
  common.AgentId('gemini'),
  common.AgentId('grok'),
  common.AgentId('opencode'),
  common.AgentId('qoder'),
  common.AgentId('qoder-cn'),
];
// dart format on
