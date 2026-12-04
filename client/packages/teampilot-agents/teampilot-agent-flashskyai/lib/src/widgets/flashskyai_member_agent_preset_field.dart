import 'package:material_ui/material_ui.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../agent_catalog_service.dart';

/// FlashskyAI catalog-backed member `--agent` field.
class FlashskyaiMemberAgentPresetField extends StatelessWidget {
  const FlashskyaiMemberAgentPresetField({super.key, required this.props});

  final MemberAgentPresetFieldProps props;

  @override
  Widget build(BuildContext context) {
    final showCustom =
        FlashskyaiAgentCatalog.activeDropdownValue(
          props.agent,
          userAgentIds: props.userAgentIds,
        ) ==
        FlashskyaiAgentCatalog.customDropdownValue;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TpSelect<String>(
          key: ValueKey(
            '${props.fieldKeyPrefix}-agent-dd-${props.agent}-${props.userAgentIds.join(",")}',
          ),
          items: FlashskyaiAgentCatalog.dropdownValues(
            userAgentIds: props.userAgentIds,
          ),
          initialItem: FlashskyaiAgentCatalog.activeDropdownValue(
            props.agent,
            userAgentIds: props.userAgentIds,
          ),
          hintText: props.selectHintText,
          decoration: TpSelectDecorations.themed(context),
          headerMaxLines: 2,
          listItemMaxLines: 2,
          itemLabel: (value) => _label(context, value),
          onChanged: (value) => _select(value),
        ),
        if (showCustom && props.customAgentController != null) ...[
          const SizedBox(height: 8),
          TextField(
            controller: props.customAgentController,
            decoration: InputDecoration(
              hintText: props.customIdHintText,
              floatingLabelBehavior: FloatingLabelBehavior.never,
            ),
            onChanged: props.onAgentChanged,
          ),
        ],
      ],
    );
  }

  String _label(BuildContext context, String value) {
    if (value == FlashskyaiAgentCatalog.noneDropdownValue) {
      return props.noneLabel;
    }
    if (value == FlashskyaiAgentCatalog.customDropdownValue) {
      return props.customLabel;
    }
    final entry = FlashskyaiAgentCatalog.tryParseBuiltinId(value);
    if (entry != null) {
      final zh = Localizations.localeOf(context).languageCode == 'zh';
      return '${entry.id} · ${zh ? entry.modelHintZh : entry.modelHintEn}';
    }
    return value;
  }

  void _select(String? value) {
    final selected = value ?? FlashskyaiAgentCatalog.noneDropdownValue;
    if (selected == FlashskyaiAgentCatalog.noneDropdownValue) {
      props.customAgentController?.clear();
      props.onAgentChanged('');
      return;
    }
    if (selected == FlashskyaiAgentCatalog.customDropdownValue) {
      final current = props.agent.trim();
      final next =
          FlashskyaiAgentCatalog.isKnownAgentId(
            current,
            userAgentIds: props.userAgentIds,
          )
          ? ''
          : current;
      props.customAgentController?.text = next;
      props.onAgentChanged(next);
      return;
    }
    props.customAgentController?.text = selected;
    props.onAgentChanged(selected);
  }
}

final class FlashskyaiMemberAgentPresetCapability
    implements MemberAgentPresetCapability {
  const FlashskyaiMemberAgentPresetCapability();

  @override
  String get subtitleKey => 'flashskyai.memberPresetSubtitle';

  @override
  String? get agentTypeHintKey => null;

  @override
  Widget buildField(MemberAgentPresetFieldProps props) =>
      FlashskyaiMemberAgentPresetField(props: props);

  @override
  Future<List<String>> loadUserAgentIds({
    required AgentHomeStorage storage,
    required AgentHostEnvironment environment,
  }) => FlashskyaiAgentCatalogService(
    storage: storage,
    environment: environment,
  ).listUserAgentIds();
}
