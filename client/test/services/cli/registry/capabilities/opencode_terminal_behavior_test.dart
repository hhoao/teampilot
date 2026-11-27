import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/cli/registry/agent_ports/agent_catalog.dart';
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

    test('AgentCapabilityCatalog exposes full-screen behavior for opencode', () {
      final behavior = AgentCatalog.instance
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
