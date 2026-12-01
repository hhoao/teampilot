import 'package:material_ui/material_ui.dart';

import 'package:shared_ui/shared_ui.dart';

const _apiKeyFields = ['ANTHROPIC_AUTH_TOKEN', 'ANTHROPIC_API_KEY'];

class ClaudeProviderFormSection extends StatelessWidget {
  const ClaudeProviderFormSection({
    required this.apiKeyField,
    required this.onApiKeyFieldChanged,
    required this.advancedOptionsLabel,
    required this.authFieldLabel,
    required this.optionLabel,
    required this.hint,
    super.key,
  });

  final String apiKeyField;
  final ValueChanged<String> onApiKeyFieldChanged;
  final String advancedOptionsLabel;
  final String authFieldLabel;
  final String Function(String) optionLabel;
  final String hint;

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
          _FieldLabel(authFieldLabel),
          const SizedBox(height: 6),
          TpSelect<String>(
            items: _apiKeyFields,
            initialItem: _effectiveItem(apiKeyField, _apiKeyFields),
            itemLabel: optionLabel,
            onChanged: (value) {
              if (value != null) onApiKeyFieldChanged(value);
            },
          ),
          const SizedBox(height: 6),
          Text(hint, style: styles.mutedSm),
        ],
      ),
    );
  }
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Text(text, style: TpTextStyles.of(context).mdSnug),
    );
  }
}

T _effectiveItem<T>(T value, List<T> items) {
  return items.contains(value) ? value : items.first;
}
