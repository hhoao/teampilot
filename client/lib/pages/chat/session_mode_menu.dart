import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../../l10n/l10n_extensions.dart';
import '../../services/acp/acp_session.dart';

/// Localized label for a live ACP mode.
///
/// ACP sends ids without labels, so the package's declared mode supplies the
/// key; an id the package does not know keeps the agent's own text.
String acpModeName(
  AppLocalizations l10n, {
  required AcpModeOption option,
  List<AcpModeDescriptor> declared = const [],
}) {
  for (final mode in declared) {
    if (mode.id == option.id) {
      return l10n.translationText(mode.nameKey, fallback: option.name);
    }
  }
  return option.name;
}

/// Localized one-line hint for a live ACP mode.
///
/// Mirrors [acpModeName]: the package's declared description wins, and an
/// undeclared id keeps the agent's own text.
String? acpModeDescription(
  AppLocalizations l10n, {
  required AcpModeOption option,
  List<AcpModeDescriptor> declared = const [],
}) {
  for (final mode in declared) {
    if (mode.id != option.id) continue;
    final key = mode.descriptionKey;
    if (key == null) return option.description;
    return l10n.translationText(key, fallback: option.description);
  }
  return option.description;
}

/// A menu pick that switches the live ACP agent mode.
///
/// Kept as a value object so [TpActionMenuSpec] routing cannot confuse a mode
/// id with a model id or a CLI preset id (all are plain strings on the wire).
final class AcpModePick {
  const AcpModePick(this.modeId);

  final String modeId;

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is AcpModePick && modeId == other.modeId;

  @override
  int get hashCode => modeId.hashCode;
}

/// Builds the session-mode menu: one row per advertised mode, current one
/// selected. The chip itself is hidden when fewer than two modes exist, so this
/// is only called for a real choice.
List<TpActionMenuSpec> buildSessionModeMenuSpecs({
  required AcpModeState modeState,
  String Function(AcpModeOption option)? label,
  String? Function(AcpModeOption option)? description,
}) {
  return [
    for (final option in modeState.options)
      TpActionMenuSpec.item(
        value: AcpModePick(option.id),
        label: label?.call(option) ?? option.name,
        tooltip: description?.call(option) ?? option.description,
        selected: option.id == modeState.currentId,
      ),
  ];
}
