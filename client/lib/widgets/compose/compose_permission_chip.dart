import 'package:material_ui/material_ui.dart';

import '../../pages/home_workspace/workspace/workspace_chat_landing_palette.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'compose_menu_chip.dart';
import 'package:shared_ui/shared_ui.dart';

/// Policies the chrome can actually render for the current CLI.
List<LaunchSecurityPolicy> composeRenderablePolicies({
  required Set<LaunchSecurityPolicy> supportedPolicies,
  String? askLabel,
  String? askReadOnlyLabel,
  String? autoApproveWorkspaceWriteLabel,
}) => [
  if (supportedPolicies.contains(LaunchSecurityPolicy.cliDefault))
    LaunchSecurityPolicy.cliDefault,
  if (supportedPolicies.contains(LaunchSecurityPolicy.ask) && askLabel != null)
    LaunchSecurityPolicy.ask,
  if (supportedPolicies.contains(LaunchSecurityPolicy.askReadOnlyTrusted) &&
      askReadOnlyLabel != null)
    LaunchSecurityPolicy.askReadOnlyTrusted,
  if (supportedPolicies.contains(
        LaunchSecurityPolicy.autoApproveWorkspaceWriteTrusted,
      ) &&
      autoApproveWorkspaceWriteLabel != null)
    LaunchSecurityPolicy.autoApproveWorkspaceWriteTrusted,
  if (supportedPolicies.contains(LaunchSecurityPolicy.fullAccess))
    LaunchSecurityPolicy.fullAccess,
];

/// Menu specs for the security-mode selector. Shared by the standalone chip
/// and the "more options" submenu.
List<TpActionMenuSpec> buildComposePermissionSpecs({
  required Set<LaunchSecurityPolicy> supportedPolicies,
  required LaunchSecurityPolicy launchSecurityPolicy,
  required String defaultLabel,
  required String fullAccessLabel,
  String? askLabel,
  String? askReadOnlyLabel,
  String? autoApproveWorkspaceWriteLabel,
}) {
  final renderable = composeRenderablePolicies(
    supportedPolicies: supportedPolicies,
    askLabel: askLabel,
    askReadOnlyLabel: askReadOnlyLabel,
    autoApproveWorkspaceWriteLabel: autoApproveWorkspaceWriteLabel,
  );
  final selected = renderable.isEmpty
      ? null
      : (renderable.contains(launchSecurityPolicy)
            ? launchSecurityPolicy
            : renderable.first);
  return [
    if (renderable.contains(LaunchSecurityPolicy.cliDefault))
      TpActionMenuSpec.item(
        value: LaunchSecurityPolicy.cliDefault,
        icon: Icons.verified_outlined,
        label: defaultLabel,
        selected: selected == LaunchSecurityPolicy.cliDefault,
      ),
    if (renderable.contains(LaunchSecurityPolicy.ask))
      TpActionMenuSpec.item(
        value: LaunchSecurityPolicy.ask,
        icon: Icons.help_outline,
        label: askLabel!,
        selected: selected == LaunchSecurityPolicy.ask,
      ),
    if (renderable.contains(LaunchSecurityPolicy.askReadOnlyTrusted))
      TpActionMenuSpec.item(
        value: LaunchSecurityPolicy.askReadOnlyTrusted,
        icon: Icons.visibility_outlined,
        label: askReadOnlyLabel!,
        selected: selected == LaunchSecurityPolicy.askReadOnlyTrusted,
      ),
    if (renderable.contains(
      LaunchSecurityPolicy.autoApproveWorkspaceWriteTrusted,
    ))
      TpActionMenuSpec.item(
        value: LaunchSecurityPolicy.autoApproveWorkspaceWriteTrusted,
        icon: Icons.edit_note_outlined,
        label: autoApproveWorkspaceWriteLabel!,
        selected:
            selected == LaunchSecurityPolicy.autoApproveWorkspaceWriteTrusted,
      ),
    if (renderable.contains(LaunchSecurityPolicy.fullAccess))
      TpActionMenuSpec.item(
        value: LaunchSecurityPolicy.fullAccess,
        icon: Icons.lock_open_outlined,
        label: fullAccessLabel,
        selected: selected == LaunchSecurityPolicy.fullAccess,
      ),
  ];
}

/// Shared permission menu chip for Landing and History continue chrome.
///
/// The chip stores normalized policies and exposes named intermediate presets.
class ComposePermissionChip extends StatelessWidget {
  const ComposePermissionChip({
    required this.palette,
    required this.supportedPolicies,
    required this.launchSecurityPolicy,
    required this.defaultLabel,
    required this.fullAccessLabel,
    required this.onSelected,
    this.askLabel,
    this.askReadOnlyLabel,
    this.autoApproveWorkspaceWriteLabel,
    this.customLabel,
    super.key,
  });

  final WorkspaceChatLandingPalette palette;

  /// Immutable policies exposed by the CLI capability for this chip.
  final Set<LaunchSecurityPolicy> supportedPolicies;
  final LaunchSecurityPolicy launchSecurityPolicy;
  final String defaultLabel;
  final String fullAccessLabel;
  final String? askLabel;
  final String? askReadOnlyLabel;
  final String? autoApproveWorkspaceWriteLabel;
  final String? customLabel;
  final ValueChanged<LaunchSecurityPolicy> onSelected;

  List<LaunchSecurityPolicy> get _renderablePolicies =>
      composeRenderablePolicies(
        supportedPolicies: supportedPolicies,
        askLabel: askLabel,
        askReadOnlyLabel: askReadOnlyLabel,
        autoApproveWorkspaceWriteLabel: autoApproveWorkspaceWriteLabel,
      );

  LaunchSecurityPolicy? get _effectiveLaunchSecurityPolicy {
    final renderablePolicies = _renderablePolicies;
    if (renderablePolicies.isEmpty) return null;
    return renderablePolicies.contains(launchSecurityPolicy)
        ? launchSecurityPolicy
        : renderablePolicies.first;
  }

  String get _chipLabel {
    final policy = _effectiveLaunchSecurityPolicy;
    if (policy == LaunchSecurityPolicy.fullAccess) {
      return fullAccessLabel;
    }
    if (policy == LaunchSecurityPolicy.ask) {
      return askLabel!;
    }
    if (policy == LaunchSecurityPolicy.askReadOnlyTrusted) {
      return askReadOnlyLabel ?? customLabel ?? defaultLabel;
    }
    if (policy == LaunchSecurityPolicy.autoApproveWorkspaceWriteTrusted) {
      return autoApproveWorkspaceWriteLabel ?? customLabel ?? defaultLabel;
    }
    if (policy == LaunchSecurityPolicy.cliDefault) {
      return defaultLabel;
    }
    return customLabel ?? defaultLabel;
  }

  List<TpActionMenuSpec> _specs() => buildComposePermissionSpecs(
    supportedPolicies: supportedPolicies,
    launchSecurityPolicy:
        _effectiveLaunchSecurityPolicy ?? launchSecurityPolicy,
    defaultLabel: defaultLabel,
    fullAccessLabel: fullAccessLabel,
    askLabel: askLabel,
    askReadOnlyLabel: askReadOnlyLabel,
    autoApproveWorkspaceWriteLabel: autoApproveWorkspaceWriteLabel,
  );

  @override
  Widget build(BuildContext context) {
    final specs = _specs();
    if (specs.isEmpty) return const SizedBox.shrink();
    return ComposeMenuChip(
      palette: palette,
      icon: Icons.verified_outlined,
      label: _chipLabel,
      specs: specs,
      onSelected: (value) {
        if (value is LaunchSecurityPolicy) onSelected(value);
      },
    );
  }
}
