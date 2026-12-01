import 'dart:async';
import 'package:shared_ui/shared_ui.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../cubits/layout_cubit.dart';
import '../../cubits/ssh_profile_cubit.dart';
import '../../l10n/l10n_extensions.dart';
import '../../models/workspace_folder.dart';
import '../../models/workspace_terminal_session_spec.dart';
import '../../pages/ssh_profiles/ssh_profile_form_dialog.dart';
import '../../repositories/ssh_profile_repository.dart';
import '../../services/terminal/workspace_shell_connector.dart';
import '../../services/terminal/workspace_terminal_launch_catalog.dart';

typedef WorkspaceTerminalSessionSelected =
    void Function(WorkspaceTerminalSessionSpec spec, String? launchCwd);

/// Shows the workspace shell launch catalog at [globalPosition] (Orca-style +).
///
/// Uses [showTpActionMenuFromSpecs] (root overlay) so PTY-driven rebuilds
/// cannot tear down an anchored popover mid-stream.
Future<void> showWorkspaceTerminalLaunchMenu({
  required BuildContext context,
  required Offset globalPosition,
  required List<WorkspaceFolder> folders,
  required WorkspaceShellConnector connector,
  required WorkspaceTerminalSessionSelected onSessionSelected,
}) async {
  final items = await WorkspaceTerminalLaunchCatalog.build(
    folders: folders,
    sshProfiles: context.read<SshProfileRepository>(),
    connector: connector,
  );
  if (!context.mounted) return;

  final selected =
      await showTpActionMenuFromSpecs<WorkspaceTerminalLaunchMenuItem>(
        context: context,
        globalPosition: globalPosition,
        specs: _launchMenuSpecs(context, items),
      );
  if (!context.mounted || selected == null) return;
  await _handleLaunchMenuSelection(
    context: context,
    selected: selected,
    onSessionSelected: onSessionSelected,
  );
}

List<TpActionMenuSpec> _launchMenuSpecs(
  BuildContext context,
  List<WorkspaceTerminalLaunchMenuItem> items,
) {
  final l10n = context.l10n;
  final specs = <TpActionMenuSpec>[];
  for (final item in items) {
    if (item.isDivider) {
      specs.add(const TpActionMenuSpec.divider());
      continue;
    }
    switch (item.action) {
      case WorkspaceTerminalLaunchAction.openSession:
        specs.add(
          TpActionMenuSpec.item(
            value: item,
            label: item.label,
            icon: Icons.terminal,
          ),
        );
      case WorkspaceTerminalLaunchAction.newSshProfile:
        specs.add(
          TpActionMenuSpec.item(
            value: item,
            label: l10n.workspace.terminalNewSshSession,
            icon: Icons.add_link,
          ),
        );
      case WorkspaceTerminalLaunchAction.settings:
        specs.add(
          TpActionMenuSpec.item(
            value: item,
            label: l10n.workspace.terminalSettings,
            icon: Icons.settings_outlined,
          ),
        );
    }
  }
  return specs;
}

Future<void> _handleLaunchMenuSelection({
  required BuildContext context,
  required WorkspaceTerminalLaunchMenuItem selected,
  required WorkspaceTerminalSessionSelected onSessionSelected,
}) async {
  switch (selected.action) {
    case WorkspaceTerminalLaunchAction.openSession:
      final spec = selected.spec;
      if (spec != null) onSessionSelected(spec, selected.launchCwd);
    case WorkspaceTerminalLaunchAction.newSshProfile:
      // The + catalog creates a device-local (A source) target, so state that
      // source explicitly rather than relying on an in-helper context lookup.
      final cubit = context.read<SshProfileCubit>();
      await showSshProfileFormDialog(
        context,
        repository: context.read<SshProfileRepository>(),
        profileCubit: cubit,
        onRefresh: () => cubit.load(),
      );
    case WorkspaceTerminalLaunchAction.settings:
      if (!context.mounted) return;
      await showWorkspaceTerminalSettingsSheet(context);
  }
}

/// Theme sheet for workspace shell (also reachable from the + catalog).
Future<void> showWorkspaceTerminalSettingsSheet(BuildContext context) async {
  final l10n = context.l10n;
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (ctx) {
      return BlocBuilder<LayoutCubit, LayoutState>(
        builder: (context, state) {
          final mode = state.preferences.terminalThemeMode;
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    context.l10n.workspace.terminalSettings,
                    style: TpTextStyles.of(context).mdSemiboldTightSnug,
                  ),
                  const SizedBox(height: 12),
                  TpCompactSelect<String>(
                    value: mode,
                    entries: [
                      ('adaptive', l10n.workspace.terminalThemeAdaptive),
                      ('classicDark', l10n.workspace.terminalThemeClassicDark),
                      (
                        'highContrast',
                        l10n.workspace.terminalThemeHighContrast,
                      ),
                    ],
                    onChanged: (value) {
                      if (value == null) return;
                      context.read<LayoutCubit>().setTerminalThemeMode(value);
                      Navigator.pop(ctx);
                    },
                  ),
                ],
              ),
            ),
          );
        },
      );
    },
  );
}
