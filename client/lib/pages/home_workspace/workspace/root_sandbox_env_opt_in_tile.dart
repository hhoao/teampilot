import 'package:material_ui/material_ui.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../../../l10n/l10n_extensions.dart';
import '../../../widgets/cli/agent_catalog_scope.dart';
import 'package:shared_ui/shared_ui.dart';

/// Workspace-scoped opt-in to inject `IS_SANDBOX=1` when launching Claude as
/// root outside a detected container. Default **off**; enabling keeps
/// `--dangerously-skip-permissions` instead of dropping it at launch.
class RootSandboxEnvOptInTile extends StatelessWidget {
  const RootSandboxEnvOptInTile({
    required this.workspaceLabel,
    required this.optedIn,
    required this.onChanged,
    this.confirmTrustBoundary,
    this.showDividerBelow = true,
    super.key,
  });

  final String workspaceLabel;
  final bool optedIn;
  final ValueChanged<bool> onChanged;
  final bool showDividerBelow;

  /// Returns true when the user confirms root sandbox env on [workspaceLabel].
  final Future<bool> Function()? confirmTrustBoundary;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final copy = _rootSandboxCopy(context);
    return TpPreferenceRow(
      title: l10n.rootSandboxEnvOptInTitle,
      subtitle: copy == null
          ? ''
          : l10n.translationText(copy.rootSandboxEnvSubtitleKey),
      trailing: Switch(
        value: optedIn,
        onChanged: (next) {
          if (!next) {
            onChanged(false);
            return;
          }
          final confirm =
              confirmTrustBoundary ??
              () => showRootSandboxEnvConfirm(context, workspaceLabel);
          confirm().then((ok) {
            if (ok) onChanged(true);
          });
        },
      ),
      showDividerBelow: showDividerBelow,
    );
  }
}

Future<bool> showRootSandboxEnvConfirm(
  BuildContext context,
  String workspaceLabel,
) async {
  final l10n = context.l10n;
  final copy = _rootSandboxCopy(context);
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => TpDialog(
      maxWidth: 520,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TpDialogHeader(title: l10n.rootSandboxEnvConfirmTitle),
          const SizedBox(height: 12),
          Text(
            copy == null
                ? ''
                : l10n.translationText(
                    copy.rootSandboxEnvConfirmBodyKey,
                    namedArgs: {#host: workspaceLabel},
                  ),
          ),
          const SizedBox(height: 20),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: Text(l10n.cancel),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: Text(l10n.rootSandboxEnvConfirmAction),
              ),
            ],
          ),
        ],
      ),
    ),
  );
  return confirmed ?? false;
}

RootSandboxEnvCopyCapability? _rootSandboxCopy(BuildContext context) {
  final catalog = AgentCatalogScope.maybeOf(context);
  if (catalog == null) return null;
  for (final definition
      in catalog.withCapability<RootSandboxEnvCopyCapability>()) {
    for (final capability
        in definition.capabilities.whereType<RootSandboxEnvCopyCapability>()) {
      return capability;
    }
  }
  return null;
}
