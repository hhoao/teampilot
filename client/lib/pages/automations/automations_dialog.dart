import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../cubits/automation_cubit.dart';
import '../../cubits/chat_cubit.dart';
import '../../l10n/l10n_extensions.dart';
import '../../models/automation_list_scope.dart';
import '../../services/workspace/workspace_pane_policy.dart';
import 'automation_editor_dialog.dart';
import 'automation_sort.dart';
import 'automations_list_body.dart';

/// Workspace-scoped automations list in a modal dialog.
class AutomationsDialog extends StatefulWidget {
  const AutomationsDialog({
    required this.listScope,
    this.allowCreate = true,
    super.key,
  });

  final AutomationListScope listScope;
  final bool allowCreate;

  @override
  State<AutomationsDialog> createState() => _AutomationsDialogState();
}

class _AutomationsDialogState extends State<AutomationsDialog> {
  AutomationEnabledFilter _enabledFilter = AutomationEnabledFilter.all;

  Future<void> _create(AutomationEditorKind kind) async {
    final scope = widget.listScope;
    final saved = await AutomationEditorDialog.show(
      context,
      kind: kind,
      workspaceId: scope.isWorkspace || scope.isSession
          ? scope.workspaceId
          : null,
      sessionId: kind == AutomationEditorKind.scheduledMessage
          ? scope.sessionId
          : null,
    );
    if (saved != null && mounted) {
      await _reload();
    }
  }

  Future<void> _reload() async {
    final cubit = context.read<AutomationCubit>();
    final scope = widget.listScope;
    if (scope.isWorkspace) {
      await cubit.loadForWorkspace(scope.workspaceId!);
      return;
    }
    if (scope.isSession) {
      final workspaceId = scope.workspaceId!;
      final sessionId = scope.sessionId!;
      final session = context
          .read<ChatCubit>()
          .state
          .sessions
          .where(
            (s) => s.sessionId == sessionId && s.workspaceId == workspaceId,
          )
          .firstOrNull;
      if (session != null) {
        await cubit.loadForSession(workspaceId, session);
      } else {
        await cubit.loadForWorkspace(workspaceId);
      }
      return;
    }
    await cubit.load();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final hostPad = _pageHostPadding(context);

    return TpDialogPageShell(
      title: l10n.automations.title,
      mobileBreakpoint: WorkspacePanePolicy.narrowBreakpointWidth,
      fillBody: true,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 132,
            child: TpSelect<AutomationEnabledFilter>(
              items: const [
                AutomationEnabledFilter.all,
                AutomationEnabledFilter.enabledOnly,
              ],
              initialItem: _enabledFilter,
              decoration: TpSelectDecorations.themed(context),
              itemLabel: (f) => switch (f) {
                AutomationEnabledFilter.all => l10n.automations.filterAll,
                AutomationEnabledFilter.enabledOnly =>
                  l10n.automations.filterEnabled,
                AutomationEnabledFilter.disabledOnly =>
                  l10n.automations.filterDisabled,
              },
              onChanged: (value) {
                if (value == null) return;
                setState(() => _enabledFilter = value);
              },
            ),
          ),
          if (widget.allowCreate) ...[
            const SizedBox(width: 8),
            TpActionMenuIconAnchor(
              triggerBuilder: (context, controller) => TpIconButton(
                icon: Icons.add_rounded,
                tooltip: l10n.automations.kNew,
                onTap: controller.isOpen ? controller.close : controller.open,
              ),
              buildMenuChildren: (ctx, controller) => [
                TpActionMenuItem(
                  icon: Icons.send_rounded,
                  label: l10n.automations.compactTitle,
                  menuController: controller,
                  onTap: () =>
                      unawaited(_create(AutomationEditorKind.scheduledMessage)),
                ),
                TpActionMenuItem(
                  icon: Icons.play_arrow_rounded,
                  label: l10n.automations.filterLaunchPrompt,
                  menuController: controller,
                  onTap: () =>
                      unawaited(_create(AutomationEditorKind.launchPrompt)),
                ),
                TpActionMenuItem(
                  icon: Icons.terminal_rounded,
                  label: l10n.automations.command,
                  menuController: controller,
                  onTap: () =>
                      unawaited(_create(AutomationEditorKind.runCommand)),
                ),
              ],
            ),
          ],
        ],
      ),
      child: Padding(
        padding: hostPad,
        child: AutomationsListBody(
          listScope: widget.listScope,
          enabledFilter: _enabledFilter,
          shrinkWrap: false,
        ),
      ),
    );
  }
}

EdgeInsets _pageHostPadding(BuildContext context) {
  final narrow =
      MediaQuery.sizeOf(context).width <
      WorkspacePanePolicy.narrowBreakpointWidth;
  return narrow ? const EdgeInsets.fromLTRB(16, 0, 16, 16) : EdgeInsets.zero;
}

/// Opens [AutomationsDialog] from the workspace sidebar or session menu.
Future<void> showAutomationsPanelDialog(
  BuildContext context, {
  required AutomationListScope listScope,
  bool allowCreate = true,
}) {
  return showTpDialog<void>(
    context: context,
    presentation: TpDialogPresentation.page,
    mobileBreakpoint: WorkspacePanePolicy.narrowBreakpointWidth,
    maxWidth: 720,
    builder: (_) =>
        AutomationsDialog(listScope: listScope, allowCreate: allowCreate),
  );
}
