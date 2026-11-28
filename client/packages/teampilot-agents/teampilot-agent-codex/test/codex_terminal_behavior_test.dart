import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_codex/teampilot_agent_codex.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  group('CodexTerminalBehavior', () {
    const behavior = CodexTerminalBehavior();

    test(
      'uses Cursor-length paste settle so CR is not swallowed into paste',
      () {
        expect(
          behavior.fullScreenPasteSettleDelay,
          const Duration(milliseconds: 150),
        );
        expect(
          behavior.fullscreenCrAckStrategy,
          FullscreenCrAckStrategy.composerMovesDown,
        );
      },
    );

    test('input surface is not ready on splash or trust screens', () {
      expect(
        behavior.inputReadiness.isReady(
          'Welcome to Codex\nPress enter to continue',
        ),
        isFalse,
      );
      expect(
        behavior.inputReadiness.isReady('Do you trust this directory?'),
        isFalse,
      );
    });

    test('input surface is ready when status footer or composer paints', () {
      expect(
        behavior.inputReadiness.isReady('gpt-5.6-luna default · /opt/dsd'),
        isTrue,
      );
      expect(behavior.inputReadiness.isReady('› '), isTrue);
    });

    test('composer chrome must dwell on a stable probe before submit', () {
      expect(behavior.inputReadiness.readyDwell, const Duration(seconds: 1));
    });

    test('boot-gate needles match Codex first-run screens', () {
      expect(
        behavior.inputReadiness.needsBootGateNudge('Press enter to continue'),
        isTrue,
      );
      expect(behavior.inputReadiness.needsBootGateNudge('› hello'), isFalse);
    });
  });
}
