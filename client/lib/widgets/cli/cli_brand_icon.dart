import 'package:teampilot_common/agent_id.dart';
import 'package:flutter/material.dart';

import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart' as kernel;
import 'agent_catalog_scope.dart';
import '../app_provider/provider_brand_icon.dart';
import '../app_provider/provider_icon_registry.dart';

/// Bundled provider icon id for a CLI, when not using the TeamPilot mark.
String? cliBrandIconKey(
  AgentId cli, {
  AgentCapabilityCatalog? registry,
  kernel.AgentDefinition? definition,
}) =>
    (definition?.manifest.metadata ??
            (registry ?? AgentCatalog.instance).metadata(cli))
        ?.iconKey;

/// Host icons for the fallback semantics declared by agent metadata.
const Map<String, IconData> _fallbackIcons = {
  'bolt': Icons.bolt_outlined,
  'terminal': Icons.terminal_outlined,
  'terminalFilled': Icons.terminal,
  'integrationInstructions': Icons.integration_instructions_outlined,
  'code': Icons.code_outlined,
  'pointer': Icons.mouse_outlined,
  'sparkle': Icons.auto_awesome_outlined,
  'workspace': Icons.workspaces_outline,
  'rocket': Icons.rocket_launch_outlined,
  'sparkleMotion': Icons.auto_awesome_motion_outlined,
};

IconData? agentFallbackIcon(
  AgentId cli, {
  AgentCapabilityCatalog? registry,
  kernel.AgentDefinition? definition,
}) {
  final key =
      (definition?.manifest.metadata ??
              (registry ?? AgentCatalog.instance).metadata(cli))
          ?.fallbackIconKey;
  return key == null ? null : _fallbackIcons[key];
}

IconData cliToolIconData(
  AgentId cli, {
  AgentCapabilityCatalog? registry,
  kernel.AgentDefinition? definition,
}) =>
    agentFallbackIcon(cli, registry: registry, definition: definition) ??
    Icons.terminal_outlined;

/// Renders a CLI brand mark (TeamPilot logo, bundled vendor icon, or fallback).
class CliBrandIcon extends StatelessWidget {
  const CliBrandIcon({
    required this.cli,
    this.definition,
    this.label,
    this.size = 32,
    this.borderRadius = 8,
    this.showBorder = true,
    super.key,
  });

  final AgentId cli;
  final kernel.AgentDefinition? definition;
  final String? label;
  final double size;
  final double borderRadius;
  final bool showBorder;

  @override
  Widget build(BuildContext context) {
    final registry = AgentCatalogScope.of(context);
    final iconKey = cliBrandIconKey(
      cli,
      registry: registry,
      definition: definition,
    );
    final displayLabel = label ?? definition?.id.value ?? cli.value;

    if (iconKey != null && providerIconExists(iconKey)) {
      return ProviderBrandIcon(
        icon: iconKey,
        name: displayLabel,
        size: size,
        borderRadius: borderRadius,
        showBorder: showBorder,
      );
    }

    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: resolveProviderIconTileBackground(cs, isDark),
        borderRadius: BorderRadius.circular(borderRadius),
        border: showBorder
            ? Border.all(color: resolveProviderIconBorderColor(cs, isDark))
            : null,
      ),
      alignment: Alignment.center,
      child: Icon(
        cliToolIconData(cli, registry: registry, definition: definition),
        size: size * 0.5,
        color: resolveProviderIconForeground(cs, isDark),
      ),
    );
  }
}
