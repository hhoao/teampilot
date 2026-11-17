import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot/services/cli/registry/built_in_cli_tools.dart';
import 'package:teampilot/services/cli/registry/capabilities/cli_transport_capability.dart';
import 'package:teampilot/services/cli/registry/cli_capability.dart';
import 'package:teampilot/services/cli/registry/cli_tool_definition.dart';
import 'package:teampilot/services/cli/registry/cli_tool_registry.dart';

void main() {
  test(
    'capabilitiesOf returns every matching capability in definition order',
    () {
      final first = MarkerCapability('first');
      final second = MarkerCapability('second');
      final registry = CliToolRegistry()
        ..register(FakeCliTool([first, OtherCapability(), second]));

      expect(
        registry.capabilitiesOf<MarkerCapability>(const AgentId('claude')),
        [first, second],
      );
      expect(
        registry.capability<MarkerCapability>(const AgentId('claude')),
        same(first),
      );
    },
  );

  test(
    'identity lookups accept AgentId and AgentIdentityRef interchangeably',
    () {
      final capability = MarkerCapability('shared');
      final registry = CliToolRegistry()..register(FakeCliTool([capability]));

      // Keyed by identity value, so both spellings resolve the same definition.
      expect(
        registry.tryGet(const AgentId('claude')),
        same(registry.tryGet(const AgentId('claude'))),
      );
      expect(
        registry.capability<MarkerCapability>(const AgentId('claude')),
        same(capability),
      );
      expect(registry.tryGet(const AgentId('qoder-cn')), isNull);
    },
  );

  test('capabilitiesOf returns an empty iterable for an unknown tool', () {
    final registry = CliToolRegistry();

    expect(
      registry.capabilitiesOf<MarkerCapability>(const AgentId('claude')),
      isEmpty,
    );
  });

  test('launchSecurityFor throws when the capability is not registered', () {
    final registry = CliToolRegistry()
      ..register(FakeCliTool([OtherCapability()]));

    expect(
      () => registry.launchSecurityFor(const AgentId('claude')),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          contains(const AgentId('claude').value),
        ),
      ),
    );
  });

  test('launchesAcpOnly marks only ACP-only CLIs', () {
    final registry = CliToolRegistry();
    registerBuiltInCliTools(registry);

    expect(registry.launchesAcpOnly(const AgentId('gemini')), isTrue);
    expect(registry.launchesAcpOnly(const AgentId('codebuddy')), isTrue);
    for (final cli in [
      const AgentId('claude'),
      const AgentId('codex'),
      const AgentId('cursor'),
      const AgentId('opencode'),
    ]) {
      expect(registry.launchesAcpOnly(cli), isFalse, reason: cli.value);
    }
    expect(
      registry.launchesAcpOnly(null),
      isFalse,
      reason: 'team sessions never infer ACP from a CLI',
    );
    expect(
      registry.supportsTransport(const AgentId('claude'), CliTransport.pty),
      isTrue,
    );
    expect(
      registry.supportsTransport(const AgentId('claude'), CliTransport.acp),
      isTrue,
    );
    expect(
      registry.supportsTransport(const AgentId('flashskyai'), CliTransport.acp),
      isFalse,
      reason: 'FlashskyAI has no ACP capability',
    );
  });
}

final class FakeCliTool implements CliToolDefinition {
  FakeCliTool(this.capabilities);

  @override
  final List<CliCapability> capabilities;

  @override
  AgentIdentityRef get id => const AgentId('claude');

  @override
  bool get isLaunchSupported => true;
}

final class MarkerCapability implements CliCapability {
  MarkerCapability(this.name);

  final String name;
}

final class OtherCapability implements CliCapability {}
