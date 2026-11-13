import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/hook_event.dart'; // old matrix (removed in T3)
import 'package:teampilot/models/team_config.dart';
import 'package:teampilot/services/cli/registry/agent_ports/app_agent_registry.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  setUp(() => AppAgentRegistry.instance.configureForTestWithNoopPorts());
  test('every (event, cli) matches the legacy matrix', () {
    for (final event in HookEvent.values) {
      for (final cli in CliTool.values) {
        final legacy =
            HookEventCapability.matrix[event]?[cli] ??
            const HookCliSupport(supported: false);
        final cap = AppAgentRegistry.instance.capability<HookSupportCapability>(
          cli.value,
        );
        expect(
          cap,
          isNotNull,
          reason: '${cli.value} missing HookSupportCapability',
        );
        final actual = cap!.support(event);
        expect(
          actual.supported,
          legacy.supported,
          reason: '$event/${cli.value}.supported',
        );
        expect(
          actual.approximate,
          legacy.approximate,
          reason: '$event/${cli.value}.approximate',
        );
        expect(
          actual.nativeEvent,
          legacy.nativeEvent,
          reason: '$event/${cli.value}.nativeEvent',
        );
      }
    }
  });
}
