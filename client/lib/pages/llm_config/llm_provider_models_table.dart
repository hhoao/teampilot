import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n_extensions.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../utils/ui/app_keys.dart';
import 'package:shared_ui/shared_ui.dart';
import 'llm_model_edit_dialog.dart';

class LlmProviderModelsTable extends StatelessWidget {
  const LlmProviderModelsTable({
    required this.models,
    required this.providers,
    required this.onUpdate,
    required this.onDelete,
    super.key,
  });

  final List<LlmModelConfig> models;
  final Map<String, LlmProviderConfig> providers;
  final void Function(String, LlmModelConfig) onUpdate;
  final ValueChanged<String> onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tx = TpTextStyles(theme);
    final l10n = context.l10n;
    final cs = theme.colorScheme;
    final textBase = cs.onSurface;
    final muted = textBase.withValues(alpha: 0.55);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final model in models)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        model.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: tx.mdSemiboldColored(textBase),
                      ),
                      if (model.model.isNotEmpty &&
                          model.model != model.name) ...[
                        const SizedBox(height: 2),
                        Text(
                          model.model,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: tx.xsColored(muted),
                        ),
                      ],
                    ],
                  ),
                ),
                SizedBox(
                  width: 50,
                  child: Switch(
                    key: AppKeys.modelEnabledToggle,
                    value: model.enabled,
                    onChanged: (value) {
                      onUpdate(model.id, model.copyWith(enabled: value));
                    },
                  ),
                ),
                TpIconButton(
                  icon: Icons.edit_outlined,
                  compact: true,
                  size: TpIconButton.kCompactSize,
                  tooltip: l10n.edit.edit,
                  onTap: () => _editModel(context, model),
                ),
                TpIconButton(
                  icon: Icons.delete_outline,
                  compact: true,
                  size: TpIconButton.kCompactSize,
                  tooltip: l10n.delete.delete,
                  onTap: () => onDelete(model.id),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Future<void> _editModel(BuildContext context, LlmModelConfig model) async {
    final l10n = context.l10n;
    final result = await showDialog<LlmModelConfig>(
      context: context,
      builder: (context) => LlmModelEditDialog(
        model: model,
        providers: providers,
        title: l10n.edit.modelTitle(name: model.name),
      ),
    );
    if (result != null) {
      onUpdate(model.id, result);
    }
  }
}
