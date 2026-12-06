import 'package:material_ui/material_ui.dart';
import 'package:shared_ui/shared_ui.dart';

import 'package:teampilot_common/teampilot_common.dart';

sealed class ComposeChrome {
  const ComposeChrome();
}

/// Extra selectors folded into the compose toolbar's "more options" chip.
///
/// [menus] are submenu specs (label + children); the toolbar appends the
/// security-mode submenu itself and dispatches policy values separately.
final class ComposeMoreOptions {
  const ComposeMoreOptions({required this.menus, required this.onSelected});

  final List<TpActionMenuSpec> menus;
  final ValueChanged<Object?> onSelected;
}

/// One live ACP config-option chip in the compose toolbar.
///
/// Agent options such as thought level or speed change per session, so the
/// chip carries its own label and menu instead of a fixed toolbar slot.
final class ComposeConfigChip {
  const ComposeConfigChip({
    required this.label,
    required this.specs,
    required this.onSelected,
    this.icon,
  });

  final String label;
  final IconData? icon;
  final List<TpActionMenuSpec> specs;
  final ValueChanged<Object?> onSelected;
}

/// Toolbar identity tag for the active landing expert / team selection.
final class ComposeSelectionTagSpec {
  const ComposeSelectionTagSpec({
    required this.icon,
    required this.label,
    required this.clearTooltip,
    required this.onClear,
  });

  final IconData icon;
  final String label;
  final String clearTooltip;
  final VoidCallback onClear;
}

final class ComposePermissionControl {
  const ComposePermissionControl({
    required this.launchSecurityPolicy,
    required this.supportedPolicies,
    required this.defaultLabel,
    required this.fullAccessLabel,
    required this.onSelected,
    this.askLabel,
    this.askReadOnlyLabel,
    this.autoApproveWorkspaceWriteLabel,
    this.customLabel,
  });

  final LaunchSecurityPolicy launchSecurityPolicy;

  /// Immutable policies exposed by the CLI capability for this control.
  final Set<LaunchSecurityPolicy> supportedPolicies;
  final String defaultLabel;
  final String fullAccessLabel;
  final String? askLabel;
  final String? askReadOnlyLabel;
  final String? autoApproveWorkspaceWriteLabel;
  final String? customLabel;
  final ValueChanged<LaunchSecurityPolicy> onSelected;
}

/// Toolbar chrome for landing / unbound compose.
final class UnboundComposeChrome extends ComposeChrome {
  const UnboundComposeChrome({
    this.autoChipLabel,
    this.autoChipLeading,
    required this.autoChipSpecs,
    required this.onAutoChipSelected,
    this.modeChipLabel,
    this.modeChipSpecs,
    this.onModeSelected,
    this.permissionControl,
    this.moreOptions,
    this.securityModeLabel = 'Security mode',
    this.selectionTag,
    this.teamSettingsTooltip,
    this.onTeamSettings,
    this.showTeamSettingsAttention = false,
  });

  /// Null hides the auto chip (Team mode).
  final String? autoChipLabel;
  final Widget? autoChipLeading;
  final List<TpActionMenuSpec> autoChipSpecs;
  final ValueChanged<Object?> onAutoChipSelected;

  /// ACP session mode the agent package declares for this CLI.
  ///
  /// Landing has no `session/new` yet, so the label comes from the package's
  /// static table; the runtime re-resolves the pick against the modes the
  /// agent actually advertises once the session opens.
  final String? modeChipLabel;
  final List<TpActionMenuSpec>? modeChipSpecs;
  final ValueChanged<Object?>? onModeSelected;
  final ComposePermissionControl? permissionControl;
  final ComposeMoreOptions? moreOptions;
  final String securityModeLabel;
  final ComposeSelectionTagSpec? selectionTag;
  final String? teamSettingsTooltip;
  final VoidCallback? onTeamSettings;
  final bool showTeamSettingsAttention;
}

/// Toolbar chrome for session continue compose (identity, preset, permissions).
final class BoundComposeChrome extends ComposeChrome {
  const BoundComposeChrome({
    this.composeEnabled = true,
    this.launchError,
    this.onRemapDeadTarget,
    this.onRetry,
    this.sessionConnectInProgress = false,
    this.floating = false,
    this.identityLabel,
    this.identityIcon,
    this.modelPresetLabel,
    this.modelChipLeading,
    this.modelCascadeSpecs,
    this.modeChipLabel,
    this.modeChipSpecs,
    this.onModeSelected,
    this.configChips = const [],
    this.moreOptions,
    this.securityModeLabel = 'Security mode',
    this.onModelCascadeSelected,
    this.permissionControl,
    this.teamSettingsTooltip,
    this.onTeamSettings,
    this.showTeamSettingsAttention = false,
    this.showStop = false,
    this.onStop,
  });

  /// When false, field and toolbar actions are locked (e.g. permission wait).
  final bool composeEnabled;
  final String? launchError;
  final VoidCallback? onRemapDeadTarget;
  final VoidCallback? onRetry;
  final bool sessionConnectInProgress;
  final bool floating;

  /// Read-only expert / team identity (no menu).
  final String? identityLabel;
  final IconData? identityIcon;

  final String? modelPresetLabel;
  final Widget? modelChipLeading;
  final List<TpActionMenuSpec>? modelCascadeSpecs;
  final String? modeChipLabel;
  final List<TpActionMenuSpec>? modeChipSpecs;
  final ValueChanged<Object?>? onModeSelected;

  /// Live ACP config-option chips (thought level, speed, toggles), rendered
  /// after the mode chip.
  final List<ComposeConfigChip> configChips;
  final ComposeMoreOptions? moreOptions;
  final String securityModeLabel;
  final ValueChanged<Object?>? onModelCascadeSelected;

  final ComposePermissionControl? permissionControl;

  final String? teamSettingsTooltip;
  final VoidCallback? onTeamSettings;
  final bool showTeamSettingsAttention;

  /// When true, the send button is replaced with a stop-generating control.
  final bool showStop;
  final VoidCallback? onStop;
}
