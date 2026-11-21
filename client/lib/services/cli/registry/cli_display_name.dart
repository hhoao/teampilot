import '../../../l10n/app_localizations.dart';
import 'capabilities/cli_executable_capability.dart';
import 'cli_tool_definition.dart';
import 'cli_tool_registry.dart';

/// UI display name via [CliExecutableCapability]; falls back to the raw
/// [AgentIdentityRef.value].
String cliDisplayName(
  CliToolDefinition def,
  AppLocalizations l10n, {
  CliToolRegistry? registry,
}) {
  final cap = (registry ?? CliToolRegistry.builtIn())
      .capability<CliExecutableCapability>(def.id);
  if (cap != null) return cliDisplayLabel(cap.labelKey, l10n);
  return def.id.value;
}

/// Resolves a capability's `labelKey` to localized UI text.
///
/// The contract carries keys so packages stay l10n-free; the mapping lives here.
String cliDisplayLabel(String key, AppLocalizations l10n) {
  final p = l10n.appProvider;
  return switch (key) {
    'toolAntigravity' => p.toolAntigravity,
    'toolClaude' => p.toolClaude,
    'toolCodebuddy' => p.toolCodebuddy,
    'toolCodex' => p.toolCodex,
    'toolCursor' => p.toolCursor,
    'toolFlashskyai' => p.toolFlashskyai,
    'toolGemini' => p.toolGemini,
    'toolGrok' => p.toolGrok,
    'toolOpencode' => p.toolOpencode,
    'toolQoder' => p.toolQoder,
    'toolQoderCn' => p.toolQoderCn,
    _ => key,
  };
}
