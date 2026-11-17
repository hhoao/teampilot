import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/cli/registry/capabilities/cli_executable_capability.dart';
import 'package:teampilot/services/cli/registry/capabilities/cli_session_capability.dart';
import 'package:teampilot/services/cli/registry/capabilities/provider_capability.dart';
import 'package:teampilot/services/cli/claude/capabilities/executable.dart';
import 'package:teampilot/services/cli/codex/capabilities/executable.dart';
import 'package:teampilot/services/cli/cursor/capabilities/executable.dart';
import 'package:teampilot/services/cli/opencode/capabilities/executable.dart';
import 'package:teampilot/services/cli/registry/built_in_cli_tools.dart';
import 'package:teampilot/services/cli/registry/capabilities/team_behavior_capability.dart';
import 'package:teampilot/services/cli/registry/capabilities/noop_cli_session_capability.dart';
import 'package:teampilot/services/cli/registry/cli_capability.dart';
import 'package:teampilot/services/cli/registry/cli_tool_definition.dart';
import 'package:teampilot/services/cli/registry/cli_tool_registry.dart';
import 'package:teampilot_agents_bundle/register_all.g.dart';

class _EchoCapability implements CliCapability {
  const _EchoCapability(this.value);
  final String value;
}

class _FakeTeamBehavior implements TeamBehaviorCapability {
  const _FakeTeamBehavior({this.supportsNativeTeam = false});
  @override
  final bool supportsNativeTeam;
  @override
  bool get longBlockingWaitForMessage => false;
  @override
  bool get supportsLocalStdioBridge => false;
  @override
  Set<String> get doneEventNames => const {};
  @override
  bool get requiresPtyFallback => false;
  @override
  bool get usesDoorbellPush => false;
  @override
  bool get defaultForceWaitBeforeStop => false;
  @override
  bool get usesClaudeRoster => false;
  @override
  bool get usesShellActivity => false;
  @override
  MemberAgentPresetStyle? get agentPresetStyle => null;
}

class _FakeTool implements CliToolDefinition {
  const _FakeTool(this.id, this.isLaunchSupported, this.capabilities);
  @override
  final AgentIdentityRef id;
  @override
  final bool isLaunchSupported;
  @override
  final Iterable<CliCapability> capabilities;
}

void main() {
  test('capability returns registered implementation', () {
    final registry = CliToolRegistry();
    registry.register(
      const _FakeTool(AgentId('flashskyai'), true, [_EchoCapability('ok')]),
    );
    expect(
      registry.capability<_EchoCapability>(const AgentId('flashskyai'))?.value,
      'ok',
    );
    expect(
      registry.capability<_EchoCapability>(const AgentId('claude')),
      isNull,
    );
  });

  test('launchable filters isLaunchSupported', () {
    final registry = CliToolRegistry();
    registry.register(const _FakeTool(AgentId('claude'), true, []));
    registry.register(const _FakeTool(AgentId('codex'), false, []));
    expect(registry.launchable.map((d) => d.id), [const AgentId('claude')]);
  });

  test('nativeTeamLaunchable requires TeamBehaviorCapability', () {
    final registry = CliToolRegistry();
    registry.register(
      const _FakeTool(AgentId('claude'), true, [
        _FakeTeamBehavior(supportsNativeTeam: true),
      ]),
    );
    registry.register(const _FakeTool(AgentId('codex'), true, []));
    registry.register(
      const _FakeTool(AgentId('flashskyai'), true, [
        _FakeTeamBehavior(supportsNativeTeam: true),
      ]),
    );
    expect(registry.nativeTeamLaunchable.map((d) => d.id), [
      const AgentId('claude'),
      const AgentId('flashskyai'),
    ]);
    expect(registry.supportsNativeTeam(const AgentId('codex')), isFalse);
    expect(registry.supportsNativeTeam(const AgentId('claude')), isTrue);
  });

  test('built-in member agent preset CLIs are claude and flashskyai only', () {
    final registry = CliToolRegistry();
    registerBuiltInCliTools(registry);
    expect(registry.supportsMemberAgentPreset(const AgentId('codex')), isFalse);
    expect(
      registry.all
          .where((d) => registry.memberAgentPresetStyle(d.id) != null)
          .map((d) => d.id)
          .toSet(),
      {const AgentId('claude'), const AgentId('flashskyai')},
    );
    expect(
      registry.memberAgentPresetStyle(const AgentId('claude')),
      MemberAgentPresetStyle.claudeAgentType,
    );
    expect(
      registry.memberAgentPresetStyle(const AgentId('flashskyai')),
      MemberAgentPresetStyle.flashskyaiCatalog,
    );
  });

  test('built-in native team CLIs are claude and flashskyai only', () {
    final registry = CliToolRegistry();
    registerBuiltInCliTools(registry);
    expect(registry.nativeTeamLaunchable.map((d) => d.id).toSet(), {
      const AgentId('claude'),
      const AgentId('flashskyai'),
    });
    expect(registry.supportsNativeTeam(const AgentId('codex')), isFalse);

    expect(
      CliToolRegistry.builtIn().nativeTeamLaunchable.map((d) => d.id).toSet(),
      {const AgentId('claude'), const AgentId('flashskyai')},
    );
  });

  test('built-in registry covers every AgentIdentityRef value', () {
    final registry = CliToolRegistry.builtIn();
    expect(registry.all.length, builtInAgentIds.length);
    for (final cli in builtInAgentIds) {
      expect(registry.tryGet(cli), isNotNull, reason: cli.value);
    }
  });

  test('built-in launchable tools have CliSessionCapability', () {
    final registry = CliToolRegistry.builtIn();
    for (final def in registry.launchable) {
      expect(registry.capability<CliSessionCapability>(def.id), isNotNull);
    }
  });

  test('claude built-in has CliExecutableCapability with install support', () {
    final registry = CliToolRegistry.builtIn();
    final executable = registry.capability<CliExecutableCapability>(
      const AgentId('claude'),
    );
    expect(executable, isA<ClaudeExecutableCapability>());
    expect(executable!.supportsInstaller, isTrue);
  });

  test('codex built-in has npm executable with install support', () {
    final registry = CliToolRegistry.builtIn();
    final executable = registry.capability<CliExecutableCapability>(
      const AgentId('codex'),
    );
    expect(executable, isA<CodexExecutableCapability>());
    expect(executable!.supportsInstaller, isTrue);
  });

  test('opencode built-in has curl executable with install support', () {
    final registry = CliToolRegistry.builtIn();
    final executable = registry.capability<CliExecutableCapability>(
      const AgentId('opencode'),
    );
    expect(executable, isA<OpencodeExecutableCapability>());
    expect(executable!.supportsInstaller, isTrue);
  });

  test('cursor built-in has curl executable with install support', () {
    final registry = CliToolRegistry.builtIn();
    final executable = registry.capability<CliExecutableCapability>(
      const AgentId('cursor'),
    );
    expect(executable, isA<CursorExecutableCapability>());
    expect(executable!.supportsInstaller, isTrue);
  });

  test('built-in launchable tools have CliSessionCapability', () {
    final registry = CliToolRegistry.builtIn();
    for (final def in registry.launchable) {
      expect(registry.capability<CliSessionCapability>(def.id), isNotNull);
    }
  });

  test('opencode has a ProviderCatalogCapability', () {
    final registry = CliToolRegistry.builtIn();
    expect(
      registry.capability<ProviderCapability>(const AgentId('opencode')),
      isNotNull,
    );
  });

  test('built-in launchable tools have ProviderModelCapability', () {
    final registry = CliToolRegistry.builtIn();
    for (final def in registry.launchable) {
      expect(registry.capability<ProviderCapability>(def.id), isNotNull);
    }
  });

  test(
    'lifecycleFor returns no-op when tool registers no session capability',
    () {
      final registry = CliToolRegistry();
      registry.register(const _FakeTool(AgentId('codex'), true, []));
      expect(
        registry.lifecycleFor(const AgentId('codex')),
        isA<NoopCliSessionCapability>(),
      );
    },
  );

  test('lifecycleFor returns registered session capability', () {
    const lifecycle = NoopCliSessionCapability();
    final registry = CliToolRegistry();
    registry.register(const _FakeTool(AgentId('codex'), true, [lifecycle]));
    expect(
      identical(registry.lifecycleFor(const AgentId('codex')), lifecycle),
      isTrue,
    );
  });
}
