import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/cli/registry/capabilities/chat_interaction_capability.dart';
import 'package:teampilot/services/cli/registry/cli_tool_registry.dart';
import 'package:teampilot_common/agent_id.dart';

void main() {
  final registry = CliToolRegistry.builtIn();

  test('claude + flashskyai support in-chat approval', () {
    for (final cli in [const AgentId('claude'), const AgentId('flashskyai')]) {
      final cap = registry.capability<ChatInteractionCapability>(cli);
      expect(cap, isNotNull);
      expect(cap!.supportsInChatApproval, isTrue);
      expect(cap.approvalKind, ExitPlanApprovalKind.hookReply);
    }
  });

  test('codex + opencode + cursor do not support in-chat approval', () {
    for (final cli in [
      const AgentId('codex'),
      const AgentId('opencode'),
      const AgentId('cursor'),
    ]) {
      final cap = registry.capability<ChatInteractionCapability>(cli);
      expect(cap, isNotNull);
      expect(cap!.supportsInChatApproval, isFalse);
      expect(cap.approvalKind, ExitPlanApprovalKind.none);
    }
  });
}
