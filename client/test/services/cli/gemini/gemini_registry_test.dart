import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/cli/registry/built_in_cli_tools.dart';
import 'package:teampilot/services/cli/registry/capabilities/cli_executable_capability.dart';
import 'package:teampilot/services/cli/registry/capabilities/cli_transport_capability.dart';
import 'package:teampilot/services/cli/registry/cli_tool_registry.dart';
import 'package:teampilot_common/agent_id.dart';

void main() {
  test('gemini registers all required capabilities on the built-in registry', () {
    // registerBuiltInCliTools asserts every built-in identity (incl. gemini) registers
    // Provider / MemberConfigInspection / CliSession / TeamBehavior /
    // CliExecutable / TerminalBehavior / Plugin / ChatInteraction /
    // RuntimeEvent capabilities — reaching the expects below means they passed.
    final registry = CliToolRegistry();
    registerBuiltInCliTools(registry);
    final def = registry.tryGet(const AgentId('gemini'));
    expect(def, isNotNull, reason: 'gemini must be registered');
    expect(def!.isLaunchSupported, isTrue);

    final exe = registry.capability<CliExecutableCapability>(
      const AgentId('gemini'),
    );
    expect(exe, isNotNull);
    expect(exe!.defaultExecutableName, 'gemini');
    expect(exe.supportsInstaller, isTrue);
  });

  test('gemini launches only over ACP', () {
    final registry = CliToolRegistry();
    registerBuiltInCliTools(registry);
    final transport = registry.capability<CliTransportCapability>(
      const AgentId('gemini'),
    );
    expect(transport, isNotNull);
    expect(transport!.supported, {CliTransport.acp});
    expect(transport.defaultTransport, CliTransport.acp);
    expect(
      registry.supportsTransport(const AgentId('gemini'), CliTransport.pty),
      isFalse,
    );
    expect(registry.launchesAcpOnly(const AgentId('gemini')), isTrue);
  });

  test(
    'gemini stays out of native-team and member-agent-preset allowed sets',
    () {
      final registry = CliToolRegistry();
      registerBuiltInCliTools(registry);
      expect(registry.supportsNativeTeam(const AgentId('gemini')), isFalse);
      expect(
        registry.supportsMemberAgentPreset(const AgentId('gemini')),
        isFalse,
      );
    },
  );
}
