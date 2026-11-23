import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'codex_project_trust_toml.dart';
import 'codex_team_bus_overlay.dart';

/// Builds the effective `config.toml` body for a Codex session `CODEX_HOME`.
final class CodexConfigTomlComposer {
  const CodexConfigTomlComposer({ToolConfigGenerator? generator})
    : _generator = generator ?? const ToolConfigGenerator();

  final ToolConfigGenerator _generator;

  String compose({
    required AppProviderConfig provider,
    String? busOverlayToml,
    Iterable<String> trustedProjectDirectories = const [],
    String? reasoningEffortOverride,
    bool usesPosixPaths = false,
  }) {
    var base = _generator.buildCodexConfigToml(provider).trim();
    final effortOverride = reasoningEffortOverride?.trim() ?? '';
    if (effortOverride.isNotEmpty) {
      base = CodexEffortToml.applyReasoningEffort(base, effortOverride);
    }
    final overlay = busOverlayToml?.trim() ?? '';
    final withOverlay = overlay.isEmpty
        ? base
        : base.isEmpty
        ? overlay
        : CodexTeamBusOverlay.containsOverlay(base)
        ? base
        : '$base\n\n$overlay';
    return CodexProjectTrustToml.applyTrustedDirectories(
      withOverlay,
      trustedProjectDirectories,
      usesPosixPaths: usesPosixPaths,
    );
  }
}
