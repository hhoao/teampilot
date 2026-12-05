import 'package:teampilot_common/teampilot_common.dart';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// PTY picker answer flow — flashskyai surfaces AskUserQuestion through the
/// embedded terminal, and holds the `PreToolUse` HTTP hook to reply with the
/// official `permissionDecision` for ExitPlanMode approval.
final class FlashskyaiChatInteraction
    implements ChatInteractionCapability, RuntimeEventCapability {
  const FlashskyaiChatInteraction();

  @override
  AgentStatusEvent? normalize(Map<String, Object?> body) =>
      const ClaudeFamilyAgentStatusNormalizer().normalize(body);

  @override
  RuntimeEventEnvelopeDraft? normalizeRuntimeEvent(
    Map<String, Object?> raw,
    RuntimeSeatKey seat,
    DateTime occurredAt,
  ) {
    if (raw['hook_event_name'] != 'UserPromptSubmit') return null;
    final prompt = raw['prompt']?.toString();
    if (prompt == null || prompt.isEmpty) return null;
    return RuntimeEventEnvelopeDraft.promptSubmitted(
      seat: seat,
      cli: AgentId('flashskyai'),
      prompt: prompt,
      occurredAt: occurredAt,
      correlationStrength: promptCorrelationStrength,
    );
  }

  @override
  RuntimeCorrelationStrength get promptCorrelationStrength =>
      RuntimeCorrelationStrength.serializedPromptEpoch;

  @override
  List<HookEntry> managedHookEntries(RuntimeEventHookContext context) =>
      managedRuntimeEventHookEntries(
        cli: const AgentId('flashskyai'),
        context: context,
      );

  @override
  bool get supportsStructuredAsk => true;

  @override
  bool get supportsInChatAnswer => true;

  @override
  bool get supportsMultiSelectInChat => true;

  @override
  bool get supportsMultiQuestionInChat => true;

  @override
  bool get supportsInChatPermissionReply => true;

  @override
  AskUserAnswerKind get answerKind => AskUserAnswerKind.ptyPicker;

  @override
  bool get supportsInChatApproval => true;

  @override
  ExitPlanApprovalKind get approvalKind => ExitPlanApprovalKind.hookReply;
}
