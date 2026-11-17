import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/cli/opencode/capabilities/terminal_behavior.dart';
import 'package:teampilot/services/cli/registry/capabilities/terminal_behavior_capability.dart';
import 'package:teampilot/services/cli/registry/cli_tool_registry.dart';
import 'package:teampilot_common/agent_id.dart';

void main() {
  group('OpencodeTerminalBehavior', () {
    test('uses full-screen inject like other TUI CLIs', () {
      const behavior = OpencodeTerminalBehavior();

      expect(behavior.usesFullScreenInput, isTrue);
      expect(behavior.usesGridPasteAck, isTrue);
      expect(
        behavior.pathDropBehavior.mode,
        TerminalPathDropMode.bracketedNoSubmit,
      );
    });

    test('CliToolRegistry exposes full-screen behavior for opencode', () {
      final behavior = CliToolRegistry.builtIn()
          .capability<TerminalBehaviorCapability>(const AgentId('opencode'));

      expect(behavior, isNotNull);
      expect(behavior!.usesFullScreenInput, isTrue);
    });

    test('input readiness waits past MCP boot repaints', () {
      const behavior = OpencodeTerminalBehavior();

      expect(behavior.inputReadiness.waitsForSurface, isTrue);
      // Composer prefix only — no boot-gate trust screens to nudge.
      expect(behavior.inputReadiness.bootGateNeedles, isEmpty);
      expect(behavior.inputReadiness.readyDwell, const Duration(seconds: 1));
      // Ready only when the live composer chrome is visible.
      expect(behavior.inputReadiness.isReady('\u2503'), isTrue);
      expect(behavior.inputReadiness.isReady(''), isFalse);
    });
  });
}
