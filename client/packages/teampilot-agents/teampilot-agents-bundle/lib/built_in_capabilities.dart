/// App-facing facade over the built-in agent packages.
///
/// The app may only depend on `teampilot_common`, `teampilot_agent_api` and
/// `teampilot_agents_bundle` (design spec §4.2), so the bundle re-exports each
/// built-in agent package's public API here. Host code imports this library
/// directly instead of keeping a per-agent re-export shim under
/// `lib/services/cli/<cli>/`:
///
/// ```dart
/// import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
/// ```
///
/// The export list is deliberately unqualified: the previous hand-maintained
/// `show` lists drifted behind the packages and produced
/// `undefined_shown_name` warnings. Most exported symbols are const and
/// port-free, so they can be built before `AppAgentRegistry` is configured.
/// Capabilities that need `AgentContext.ports` must be resolved from the
/// registry instead.
library;

export 'package:teampilot_agent_antigravity/teampilot_agent_antigravity.dart';
export 'package:teampilot_agent_claude/teampilot_agent_claude.dart';
export 'package:teampilot_agent_codebuddy/teampilot_agent_codebuddy.dart';
export 'package:teampilot_agent_copilot/teampilot_agent_copilot.dart';
export 'package:teampilot_agent_codex/teampilot_agent_codex.dart';
export 'package:teampilot_agent_cursor/teampilot_agent_cursor.dart';
export 'package:teampilot_agent_doubao/teampilot_agent_doubao.dart';
export 'package:teampilot_agent_flashskyai/teampilot_agent_flashskyai.dart';
export 'package:teampilot_agent_gemini/teampilot_agent_gemini.dart';
export 'package:teampilot_agent_grok/teampilot_agent_grok.dart';
export 'package:teampilot_agent_opencode/teampilot_agent_opencode.dart';
export 'package:teampilot_agent_qoder/teampilot_agent_qoder.dart';
export 'package:teampilot_agent_qoder_cn/teampilot_agent_qoder_cn.dart';
