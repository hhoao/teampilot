import 'package:shared_ui/shared_ui.dart';

import '../../services/acp/acp_session.dart';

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
}) {
  return [
    for (final option in modeState.options)
      TpActionMenuSpec.item(
        value: AcpModePick(option.id),
        label: option.name,
        trailingSubtitle: option.description,
        selected: option.id == modeState.currentId,
      ),
  ];
}
