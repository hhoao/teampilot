import 'package:teampilot_agent_tui/teampilot_agent_tui.dart';
import 'package:test/test.dart';

void main() {
  test('composerMovesDown skips only when empty, visible, and not staged', () {
    expect(
      shouldSkipReinjectAfterCrStuck(
        strategy: TuiCrAckStrategy.composerMovesDown,
        composerChromeEmpty: true,
        needleStillVisible: true,
      ),
      isTrue,
    );
  });

  test('composerMovesDown does not skip a needle still staged in composer', () {
    expect(
      shouldSkipReinjectAfterCrStuck(
        strategy: TuiCrAckStrategy.composerMovesDown,
        composerChromeEmpty: true,
        needleStillVisible: true,
        needleStagedInComposer: true,
      ),
      isFalse,
    );
  });

  for (final value in [
    (empty: false, needle: true),
    (empty: true, needle: false),
    (empty: false, needle: false),
  ]) {
    test(
      'composerMovesDown does not skip empty=${value.empty} needle=${value.needle}',
      () {
        expect(
          shouldSkipReinjectAfterCrStuck(
            strategy: TuiCrAckStrategy.composerMovesDown,
            composerChromeEmpty: value.empty,
            needleStillVisible: value.needle,
          ),
          isFalse,
        );
      },
    );
  }

  for (final strategy in [
    TuiCrAckStrategy.anchorCellClears,
    TuiCrAckStrategy.timed,
  ]) {
    test('$strategy never skips even when empty and needle is visible', () {
      expect(
        shouldSkipReinjectAfterCrStuck(
          strategy: strategy,
          composerChromeEmpty: true,
          needleStillVisible: true,
        ),
        isFalse,
      );
    });
  }
}
