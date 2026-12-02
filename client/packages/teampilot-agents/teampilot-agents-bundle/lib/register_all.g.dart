// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
import 'package:teampilot_agent_api/teampilot_agent_api.dart' as api;
import 'package:teampilot_common/teampilot_common.dart' as common;
import 'package:teampilot_agent_antigravity/teampilot_agent_antigravity.dart' as a0;
import 'package:teampilot_agent_claude/teampilot_agent_claude.dart' as a1;
import 'package:teampilot_agent_codebuddy/teampilot_agent_codebuddy.dart' as a2;
import 'package:teampilot_agent_codex/teampilot_agent_codex.dart' as a3;
import 'package:teampilot_agent_copilot/teampilot_agent_copilot.dart' as a4;
import 'package:teampilot_agent_cursor/teampilot_agent_cursor.dart' as a5;
import 'package:teampilot_agent_doubao/teampilot_agent_doubao.dart' as a6;
import 'package:teampilot_agent_flashskyai/teampilot_agent_flashskyai.dart' as a7;
import 'package:teampilot_agent_gemini/teampilot_agent_gemini.dart' as a8;
import 'package:teampilot_agent_grok/teampilot_agent_grok.dart' as a9;
import 'package:teampilot_agent_opencode/teampilot_agent_opencode.dart' as a10;
import 'package:teampilot_agent_qoder/teampilot_agent_qoder.dart' as a11;
import 'package:teampilot_agent_qoder_cn/teampilot_agent_qoder_cn.dart' as a12;

const common.AgentId builtInDefaultAgentId = common.AgentId('claude');

List<api.AgentDefinition> createAgentDefinitions(api.AgentContext context) => [
  a0.AntigravityAgentDefinition(context),
  a1.ClaudeAgentDefinition(context),
  a2.CodebuddyAgentDefinition(context),
  a3.CodexAgentDefinition(context),
  a4.CopilotAgentDefinition(context),
  a5.CursorAgentDefinition(context),
  a6.DoubaoAgentDefinition(context),
  a7.FlashskyaiAgentDefinition(context),
  a8.GeminiAgentDefinition(context),
  a9.GrokAgentDefinition(context),
  a10.OpencodeAgentDefinition(context),
  a11.QoderAgentDefinition(context),
  a12.QodercnAgentDefinition(context),
];

/// Every agent identity emitted by [createAgentDefinitions],
/// in id order. Usable before the registry is configured.
const List<common.AgentId> builtInAgentIds = <common.AgentId>[
  common.AgentId('antigravity'),
  common.AgentId('claude'),
  common.AgentId('codebuddy'),
  common.AgentId('codex'),
  common.AgentId('copilot'),
  common.AgentId('cursor'),
  common.AgentId('doubao'),
  common.AgentId('flashskyai'),
  common.AgentId('gemini'),
  common.AgentId('grok'),
  common.AgentId('opencode'),
  common.AgentId('qoder'),
  common.AgentId('qoder-cn'),
];
// dart format on
