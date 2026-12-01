import 'package:ai_message_core/ai_message_core.dart';
import 'package:ai_message_ui/ai_message_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../../cubits/session/acp/acp_chat_runtime_cubit.dart';
import '../../l10n/agent_localization.dart';
import '../../services/cli/cli_display_name.dart';
import '../../widgets/cli/agent_catalog_scope.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'ai_message_strings_from_l10n.dart';

/// Interactive permission card for a terminal-less ACP chat session
/// (gemini phase 1).
///
/// Renders [AcpChatRuntimeCubit.state.pendingPermission] through the shared
/// [AiPermissionCard] chrome: the agent's request description, its
/// always-allow options, and allow-once / always / reject replies routed to
/// [AcpChatRuntimeCubit.answerPermission]. The header's cancel action cancels
/// the whole turn ([AcpChatRuntimeCubit.cancelTurn]) — the ACP analogue of
/// dismissing the prompt and stopping the agent.
///
/// Rendered by [SessionChatComposeSection] in the same slot as
/// [AgentPermissionAttentionBanner] (above the compose card). ACP sessions
/// have no terminal to switch to, so [AiPermissionCard.onAnswerInTerminal]
/// cancels the turn instead of jumping views.
class AcpPermissionCard extends StatelessWidget {
  const AcpPermissionCard({
    required this.runtime,
    required this.pendingPermission,
    super.key,
  });

  /// The session's ACP runtime; receives the replies.
  final AcpChatRuntimeCubit runtime;

  /// The held permission request (the card's data source).
  final AgentPermissionRequest pendingPermission;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final alwaysOptions = [
      for (final option in pendingPermission.always)
        option.payload == null
            ? l10n.agent.permissionAllowAlways
            : l10n.agent.permissionAlwaysAllowRule(rule: option.label),
    ];
    return AiMessageStringsScope(
      strings: aiMessageStringsFromL10n(
        l10n,
        permissionCliName: cliDisplayName(
          runtime.tool,
          l10n,
          registry: AgentCatalogScope.of(context),
        ),
      ),
      child: AiPermissionCard(
        description: pendingPermission.description,
        alwaysOptions: alwaysOptions,
        onReply: (reply) async {
          final delivered = await runtime.answerPermission(
            switch (reply.kind) {
              AiPermissionReplyKind.allowOnce =>
                AgentPermissionReplyKind.allowOnce,
              AiPermissionReplyKind.always => AgentPermissionReplyKind.always,
              AiPermissionReplyKind.reject => AgentPermissionReplyKind.reject,
            },
            alwaysPayload: reply.alwaysOptionIndex == null
                ? null
                : pendingPermission.always[reply.alwaysOptionIndex!].payload,
          );
          return delivered
              ? const AiInteractiveOk()
              : AiInteractiveFailed(l10n.agent.permissionAnswerFailed);
        },
        onAnswerInTerminal: runtime.cancelTurn,
      ),
    );
  }
}
