import 'package:teampilot_common/agent_id.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n_extensions.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';

/// Agent preset field for team members and personal workspaces.
///
/// Rendered by the [MemberAgentPresetCapability] registered for [cli].
class MemberAgentPresetField extends StatelessWidget {
  const MemberAgentPresetField({
    super.key,
    required this.cli,
    required this.agent,
    required this.userAgentIds,
    required this.onAgentChanged,
    this.customAgentController,
    this.fieldKeyPrefix = 'member',
  });

  final AgentId cli;
  final String agent;
  final List<String> userAgentIds;
  final ValueChanged<String> onAgentChanged;
  final TextEditingController? customAgentController;
  final String fieldKeyPrefix;

  @override
  Widget build(BuildContext context) {
    final capability = AgentCatalogScope.of(context).memberAgentPreset(cli);
    if (capability == null) return const SizedBox.shrink();
    final l10n = context.l10n;
    return capability.buildField(
      MemberAgentPresetFieldProps(
        agent: agent,
        userAgentIds: userAgentIds,
        customAgentController: customAgentController,
        fieldKeyPrefix: fieldKeyPrefix,
        onAgentChanged: onAgentChanged,
        selectHintText: l10n.selectAgent,
        agentTypeHintText: capability.agentTypeHintKey == null
            ? ''
            : l10n.translationText(capability.agentTypeHintKey!),
        customIdHintText: l10n.agent.customIdHint,
        noneLabel: l10n.agent.builtInNone,
        customLabel: l10n.agent.builtInCustom,
      ),
    );
  }
}
