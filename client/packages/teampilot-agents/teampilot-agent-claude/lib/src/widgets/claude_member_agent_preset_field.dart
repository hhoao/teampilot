import 'package:material_ui/material_ui.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Claude free-text roster agent-type field.
class ClaudeMemberAgentPresetField extends StatelessWidget {
  const ClaudeMemberAgentPresetField({super.key, required this.props});

  final MemberAgentPresetFieldProps props;

  @override
  Widget build(BuildContext context) {
    final controller = props.customAgentController;
    if (controller == null) return const SizedBox.shrink();
    return TextField(
      controller: controller,
      decoration: InputDecoration(
        hintText: props.agentTypeHintText,
        floatingLabelBehavior: FloatingLabelBehavior.never,
      ),
      onChanged: props.onAgentChanged,
    );
  }
}

final class ClaudeMemberAgentPresetCapability
    implements MemberAgentPresetCapability {
  const ClaudeMemberAgentPresetCapability();

  @override
  String get subtitleKey => 'claude.memberPresetSubtitle';

  @override
  String get agentTypeHintKey => 'claude.memberPresetAgentTypeHint';

  @override
  Widget buildField(MemberAgentPresetFieldProps props) =>
      ClaudeMemberAgentPresetField(props: props);

  @override
  Future<List<String>> loadUserAgentIds({
    required AgentHomeStorage storage,
    required AgentHostEnvironment environment,
  }) async => const [];
}
