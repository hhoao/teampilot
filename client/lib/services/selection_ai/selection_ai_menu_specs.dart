import 'package:material_ui/material_ui.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../l10n/app_localizations.dart';

List<TpActionMenuSpec> selectionAiMenuSpecs({
  required AppLocalizations l10n,
  required bool copyEnabled,
  required bool askAiEnabled,
  required VoidCallback onCopyAsAiContext,
  required VoidCallback onAskAi,
}) {
  return [
    TpActionMenuSpec.item(
      icon: Icons.auto_awesome_outlined,
      label: l10n.editor.copyAsAiContext,
      enabled: copyEnabled,
      onAction: onCopyAsAiContext,
    ),
    TpActionMenuSpec.item(
      icon: Icons.chat_outlined,
      label: l10n.selectionAskAi,
      enabled: askAiEnabled,
      onAction: onAskAi,
    ),
  ];
}
