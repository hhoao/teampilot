import 'package:teampilot_common/agent_id.dart';
import 'package:flutter/material.dart';

import '../../services/cli/registry/agent_ports/agent_catalog.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart' as kernel;
import '../app_provider/provider_brand_icon.dart';
import '../app_provider/provider_icon_registry.dart';

/// Bundled provider icon id for a CLI, when not using the TeamPilot mark.
String? cliBrandIconKey(AgentIdentityRef cli) =>
    AgentCatalog.instance.metadata(cli)?.iconKey;

/// Fallback Material icon per agent identity (`AgentId.value`), used when no
/// bundled provider icon exists. Keyed by identity string so a new agent only
/// adds one entry here instead of editing a `switch (AgentIdentityRef)`.
const Map<String, IconData> _agentFallbackIcons = {
  'flashskyai': Icons.bolt_outlined,
  'claude': Icons.terminal_outlined,
  'codex': Icons.integration_instructions_outlined,
  'opencode': Icons.code_outlined,
  'cursor': Icons.mouse_outlined,
  'gemini': Icons.auto_awesome_outlined,
  'codebuddy': Icons.workspaces_outline,
  'antigravity': Icons.rocket_launch_outlined,
  'qoder': Icons.terminal,
  'qoder-cn': Icons.terminal,
  'grok': Icons.auto_awesome_motion_outlined,
};

/// Fallback icon for an agent identity, or `null` when none is declared.
/// [agentFallbackIcons] is the completeness gate's subject: every registered
/// identity must appear here.
IconData? agentFallbackIcon(String agentId) => _agentFallbackIcons[agentId];

IconData cliToolIconData(AgentIdentityRef cli) =>
    agentFallbackIcon(cli.value) ?? Icons.terminal_outlined;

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

  final AgentIdentityRef cli;
  final kernel.AgentDefinition? definition;
  final String? label;
  final double size;
  final double borderRadius;
  final bool showBorder;

  @override
  Widget build(BuildContext context) {
    final iconKey = cliBrandIconKey(cli);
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
        cliToolIconData(cli),
        size: size * 0.5,
        color: resolveProviderIconForeground(cs, isDark),
      ),
    );
  }
}
