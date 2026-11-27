import '../../../l10n/app_localizations.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'agent_ports/agent_catalog.dart';

/// UI display name via [CliExecutableCapability]; falls back to the raw
/// [AgentIdentityRef.value].
String cliDisplayName(
  AgentIdentityRef id,
  AppLocalizations l10n, {
  AgentCapabilityCatalog? registry,
}) {
  final cap = (registry ?? AgentCatalog.instance)
      .capability<CliExecutableCapability>(id);
  if (cap != null) return cliDisplayLabel(cap.labelKey, l10n);
  return id.value;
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
