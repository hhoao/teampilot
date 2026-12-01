import 'package:material_ui/material_ui.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../qoder_flavor.dart';

/// Qoder-only provider fields: reasoning effort.
///
/// The context window moved to the per-model editor
/// (`provider_models_editor.dart`).
class QoderProviderFormSection extends StatelessWidget {
  const QoderProviderFormSection({
    required this.flavor,
    required this.effort,
    required this.defaultModel,
    required this.onEffortChanged,
    required this.effortField,
    required this.advancedOptionsLabel,
    required this.effortLabel,
    super.key,
  });

  final QoderFlavor flavor;
  final String effort;
  final String defaultModel;
  final ValueChanged<String> onEffortChanged;
  final Widget effortField;
  final String advancedOptionsLabel;
  final String effortLabel;

  @override
  Widget build(BuildContext context) {
    final styles = TpTextStyles.of(context);
    return Material(
      color: Colors.transparent,
      child: ExpansionTile(
        initiallyExpanded: true,
        tilePadding: EdgeInsets.zero,
        childrenPadding: EdgeInsets.zero,
        title: Text(
          advancedOptionsLabel,
          style: styles.mdSemiboldTightSnug,
        ),
        children: [
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(effortLabel, style: styles.mdSnug),
          ),
          const SizedBox(height: 6),
          effortField,
        ],
      ),
    );
  }
}
