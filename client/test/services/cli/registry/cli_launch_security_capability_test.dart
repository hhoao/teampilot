import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'package:teampilot/models/team_config.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/cli/registry/cli_tool_registry.dart';
import 'package:teampilot_agents_bundle/register_all.g.dart';

void main() {
  test('PTY security stays full-access-only for every CLI', () {
    final registry = CliToolRegistry.builtIn();
    for (final cli in builtInAgentIds) {
      final capability = registry.launchSecurityFor(cli);
      expect(capability.supportsUserConfiguration, isFalse);
      expect(capability.supportedPolicies, {LaunchSecurityPolicy.fullAccess});
      expect(capability.policiesFor(acp: false), {
        LaunchSecurityPolicy.fullAccess,
      });
      expect(capability.supportsUserConfigurationFor(acp: false), isFalse);
    }
  });

  test('ACP-capable CLIs expose ask+fullAccess; others stay fullAccess', () {
    final registry = CliToolRegistry.builtIn();
    for (final cli in builtInAgentIds) {
      final capability = registry.launchSecurityFor(cli);
      final hasAcp = registry.capability<AcpCapability>(cli) != null;
      if (hasAcp) {
        expect(capability, isA<AcpAskFullAccessCliLaunchSecurityCapability>());
        expect(capability.policiesFor(acp: true), {
          LaunchSecurityPolicy.ask,
          LaunchSecurityPolicy.fullAccess,
        });
        expect(capability.supportsUserConfigurationFor(acp: true), isTrue);
      } else {
        expect(capability.policiesFor(acp: true), {
          LaunchSecurityPolicy.fullAccess,
        });
        expect(capability.supportsUserConfigurationFor(acp: true), isFalse);
      }
    }
  });
}
