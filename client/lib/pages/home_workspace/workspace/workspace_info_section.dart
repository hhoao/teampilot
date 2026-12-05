import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:shared_ui/shared_ui.dart';
import '../../../widgets/app_toast/app_toast.dart';

import '../../../cubits/chat_cubit.dart';
import '../../../l10n/l10n_extensions.dart';
import '../../../models/workspace.dart';
import '../../../repositories/session_repository.dart';
import '../../../models/workspace_topology.dart';
import '../../../services/ssh/mcp/session_ssh_mcp_transport.dart';
import '../../../widgets/workspace_topology_chip.dart';
import '../../../utils/workspace/workspace_display_name.dart';
import '../workspace_actions.dart';
import 'config/workspace_folders_section.dart';
import 'inject_session_ssh_mcp_tile.dart';
import 'root_sandbox_env_opt_in_tile.dart';
import 'workspace_icon_settings_row.dart';

/// Workspace basic settings + danger zone (same layout as [TeamInfoSection]).
class WorkspaceInfoSection extends StatelessWidget {
  const WorkspaceInfoSection({required this.workspace, super.key});

  final Workspace workspace;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final live = context.select<ChatCubit, Workspace>(
      (c) => c.state.workspaces.firstWhere(
        (p) => p.workspaceId == workspace.workspaceId,
        orElse: () => workspace,
      ),
    );
    final sessionCount = context.select<ChatCubit, int>(
      (c) => c.state.sessions
          .where((s) => s.workspaceId == live.workspaceId)
          .length,
    );

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TpCard.outlined(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TpSectionHeader(
                  title: l10n.homeWorkspace.workspaceSettingsBasicInfo,
                ),
                WorkspaceIconSettingsRow(workspace: live),
                _WorkspaceSettingsInlineRow(
                  label: l10n.workspace.displayName,
                  value: live.localizedName(l10n),
                  onEdit: () => showRenameWorkspaceDialog(
                    context,
                    live,
                    title: l10n.workspace.displayName,
                  ),
                ),
                _WorkspaceSettingsInlineRow(
                  label: l10n.homeWorkspace.workspaceId,
                  value: live.workspaceId,
                  valueEllipsis: true,
                  onCopy: () => _copyText(
                    context,
                    live.workspaceId,
                    toastMessage: l10n.ai.messageCopied,
                  ),
                ),
                _WorkspaceSettingsInlineRow(
                  label: l10n.homeWorkspace.workspacePath,
                  value: live.firstFolderPath.isNotEmpty
                      ? live.firstFolderPath
                      : l10n.workspace.primaryPathNotSelected,
                  valueEllipsis: true,
                  onCopy: live.firstFolderPath.isNotEmpty
                      ? () => _copyText(context, live.firstFolderPath)
                      : null,
                ),
                _WorkspaceSettingsInlineRow(
                  label: l10n.workspace.typeLabel,
                  valueWidget: Align(
                    alignment: Alignment.centerLeft,
                    child: WorkspaceTopologyChip(
                      topology: workspaceTopologyOf(live.folders),
                    ),
                  ),
                  showDividerBelow: true,
                ),
                _WorkspaceSettingsInlineRow(
                  label: l10n.workspace.sessionCount,
                  value: '$sessionCount',
                ),
                _WorkspaceSettingsInlineRow(
                  label: l10n.workspace.createdAt,
                  value: _formatTimestamp(live.createdAt),
                ),
                _WorkspaceSettingsInlineRow(
                  label: l10n.workspace.updatedAt,
                  value: _formatTimestamp(live.updatedAt),
                  showDividerBelow: false,
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          TpCard.outlined(
            child: WorkspaceRootSandboxEnvOptInCard(workspace: live),
          ),
          if (workspaceHasSshMcpFolder(live)) ...[
            const SizedBox(height: 12),
            TpCard.outlined(
              child: WorkspaceInjectSessionSshMcpCard(workspace: live),
            ),
          ],
          const SizedBox(height: 12),
          WorkspaceFoldersSection(workspace: live, lockTargets: false),
          const SizedBox(height: 12),
          WorkspaceConfigDangerZone(workspace: live),
        ],
      ),
    );
  }
}

class WorkspaceInjectSessionSshMcpCard extends StatelessWidget {
  const WorkspaceInjectSessionSshMcpCard({required this.workspace, super.key});

  final Workspace workspace;

  @override
  Widget build(BuildContext context) {
    final live = context.select<ChatCubit, Workspace>(
      (c) => c.state.workspaces.firstWhere(
        (p) => p.workspaceId == workspace.workspaceId,
        orElse: () => workspace,
      ),
    );
    return InjectSessionSshMcpTile(
      enabled: live.injectSessionSshMcp,
      showDividerBelow: false,
      onChanged: (next) async {
        await context.read<ChatCubit>().updateWorkspaceMetadata(
          context.read<SessionRepository>(),
          live.workspaceId,
          injectSessionSshMcp: next,
        );
      },
    );
  }
}

class WorkspaceRootSandboxEnvOptInCard extends StatelessWidget {
  const WorkspaceRootSandboxEnvOptInCard({required this.workspace, super.key});

  final Workspace workspace;

  @override
  Widget build(BuildContext context) {
    final live = context.select<ChatCubit, Workspace>(
      (c) => c.state.workspaces.firstWhere(
        (p) => p.workspaceId == workspace.workspaceId,
        orElse: () => workspace,
      ),
    );
    final l10n = context.l10n;
    return RootSandboxEnvOptInTile(
      workspaceLabel: live.localizedName(l10n),
      optedIn: live.rootSandboxEnvOptIn,
      showDividerBelow: false,
      onChanged: (next) async {
        await context.read<ChatCubit>().updateWorkspaceMetadata(
          context.read<SessionRepository>(),
          live.workspaceId,
          rootSandboxEnvOptIn: next,
        );
      },
    );
  }
}

class WorkspaceConfigDangerZone extends StatelessWidget {
  const WorkspaceConfigDangerZone({required this.workspace, super.key});

  final Workspace workspace;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final errorColor = Theme.of(context).colorScheme.error;

    return TpCard.outlined(
      child: TpPreferenceStack(
        title: l10n.dangerZone,
        subtitle: l10n.delete.workspaceSubtitle,
        body: Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            onPressed: () => confirmDeleteWorkspace(context, workspace),
            icon: Icon(
              Icons.delete_outline,
              size: context.tpIconSizes.md,
              color: errorColor,
            ),
            label: Text(
              l10n.delete.workspace,
              style: TpTextStyles.of(context).mdColored(errorColor),
            ),
            style: OutlinedButton.styleFrom(
              side: BorderSide(color: errorColor.withValues(alpha: 0.4)),
            ),
          ),
        ),
        showDividerBelow: false,
      ),
    );
  }
}

class _WorkspaceSettingsInlineRow extends StatelessWidget {
  const _WorkspaceSettingsInlineRow({
    required this.label,
    this.value = '',
    this.valueWidget,
    this.valueEllipsis = false,
    this.onEdit,
    this.onCopy,
    this.showDividerBelow = true,
  }) : trailing = null;

  final String label;
  final String value;
  final Widget? valueWidget;
  final bool valueEllipsis;
  final VoidCallback? onEdit;
  final VoidCallback? onCopy;
  final Widget? trailing;
  final bool showDividerBelow;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final cs = Theme.of(context).colorScheme;

    Widget? action;
    if (onEdit != null) {
      action = TextButton(onPressed: onEdit, child: Text(l10n.edit.edit));
    } else if (onCopy != null) {
      action = TextButton(onPressed: onCopy, child: Text(l10n.copy));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
          child: Row(
            crossAxisAlignment: valueEllipsis
                ? CrossAxisAlignment.center
                : CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 168,
                child: Text(
                  label,
                  style: TpTextStyles.of(
                    context,
                  ).mdMediumColored(cs.onSurfaceVariant),
                ),
              ),
              Expanded(
                child:
                    valueWidget ??
                    Text(
                      value,
                      style: TpTextStyles.of(context).mdMedium,
                      maxLines: valueEllipsis ? 1 : null,
                      overflow: valueEllipsis ? TextOverflow.ellipsis : null,
                    ),
              ),
              if (trailing != null) trailing!,
              if (action != null) action,
            ],
          ),
        ),
        if (showDividerBelow)
          Divider(
            height: 1,
            thickness: 1,
            color: cs.outlineVariant.withValues(alpha: 0.5),
          ),
      ],
    );
  }
}

String _formatTimestamp(int ms) {
  if (ms <= 0) return '—';
  final dt = DateTime.fromMillisecondsSinceEpoch(ms).toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${dt.year}-${two(dt.month)}-${two(dt.day)} '
      '${two(dt.hour)}:${two(dt.minute)}';
}

void _copyText(BuildContext context, String text, {String? toastMessage}) {
  Clipboard.setData(ClipboardData(text: text));
  AppToast.show(
    context,
    message: toastMessage ?? context.l10n.pathCopied(path: text),
    variant: TpToastVariant.success,
  );
}
