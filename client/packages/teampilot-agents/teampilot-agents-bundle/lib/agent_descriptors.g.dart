// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart' as kernel;
import 'package:teampilot_common/teampilot_common.dart' as common;
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart' as contracts;
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart' as runtime;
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

const common.AgentId builtInDescriptorDefaultAgentId = common.AgentId('claude');

/// Kernel descriptors in deterministic id order.
List<kernel.AgentDescriptor> createAgentDescriptors() => [
  a0.AntigravityAgentDescriptor(),
  a1.ClaudeAgentDescriptor(),
  a2.CodebuddyAgentDescriptor(),
  a3.CodexAgentDescriptor(),
  a4.CopilotAgentDescriptor(),
  a5.CursorAgentDescriptor(),
  a6.DoubaoAgentDescriptor(),
  a7.FlashskyaiAgentDescriptor(),
  a8.GeminiAgentDescriptor(),
  a9.GrokAgentDescriptor(),
  a10.OpencodeAgentDescriptor(),
  a11.QoderAgentDescriptor(),
  a12.QoderCnAgentDescriptor(),
];

/// Every identity emitted by [createAgentDescriptors], in id order.
const List<common.AgentId> builtInDescriptorAgentIds = <common.AgentId>[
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

/// Builds the immutable built-in registry for one host context.
kernel.AgentRegistry createAgentRegistry(kernel.AgentBuildContext context) =>
    kernel.AgentRegistry.fromDescriptors(
      createAgentDescriptors(),
      context: context,
      defaultId: builtInDescriptorDefaultAgentId,
    );

/// Creates one revision-scoped runtime over the built-in registry.
runtime.AgentRuntime createBuiltInAgentRuntime(kernel.AgentBuildContext context, {
  kernel.AgentRegistry? registry,
  required contracts.SeatConnector connector,
  required contracts.SeatRecoveryHandler recovery,
  required contracts.AgentRuntimeLogger logger,
  required contracts.RuntimeEventJournal journal,
  required contracts.EventPublisher publisher,
  required DateTime Function() clock,
  required String Function() idGenerator,
  List<runtime.RuntimeProjection> projections = const [],
  contracts.HistoryReader? historyReader,
}) => runtime.AgentRuntime(
  registry: registry ?? createAgentRegistry(context),
  services: context.services,
  environment: context.environment,
  connector: connector,
  recovery: recovery,
  logger: logger,
  journal: journal,
  publisher: publisher,
  clock: clock,
  idGenerator: idGenerator,
  projections: projections,
  historyReader: historyReader,
);
// dart format on
