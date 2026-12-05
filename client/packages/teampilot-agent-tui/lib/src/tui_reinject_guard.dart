import 'tui_protocol_config.dart';

bool shouldSkipReinjectAfterCrStuck({
  required TuiCrAckStrategy strategy,
  required bool composerChromeEmpty,
  required bool needleStillVisible,
  bool needleStagedInComposer = false,
}) {
  if (strategy != TuiCrAckStrategy.composerMovesDown) return false;
  if (needleStagedInComposer) return false;
  return composerChromeEmpty && needleStillVisible;
}
