import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot_agents_bundle/register_all.g.dart';
import '../../support/test_agent_catalog.dart';

class _EchoCapability implements AgentCapability {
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
  bool get usesRosterActivity => false;
  @override
  bool get usesShellActivity => false;
}

class _FakeTool implements TestCliTool {
  const _FakeTool(this.id, this.isLaunchSupported, this.capabilities);
  @override
  final AgentId id;
  @override
  final bool isLaunchSupported;
  @override
  final Iterable<AgentCapability> capabilities;
}

void main() {
  test('capability returns registered implementation', () {
    final registry = TestAgentCatalog();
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
    final registry = TestAgentCatalog();
    registry.register(const _FakeTool(AgentId('claude'), true, []));
    registry.register(const _FakeTool(AgentId('codex'), false, []));
    expect(registry.launchable.map((d) => d.id), [const AgentId('claude')]);
  });

  test('nativeTeamLaunchable requires TeamBehaviorCapability', () {
    final registry = TestAgentCatalog();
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
    final registry = TestAgentCatalog();
    registerBuiltInCliTools(registry);
    expect(registry.supportsMemberAgentPreset(const AgentId('codex')), isFalse);
    expect(
      registry.all
          .where((d) => registry.supportsMemberAgentPreset(d.id))
          .map((d) => d.id)
          .toSet(),
      {const AgentId('claude'), const AgentId('flashskyai')},
    );
    expect(
      registry.memberAgentPreset(const AgentId('claude'))?.subtitleKey,
      'claude.memberPresetSubtitle',
    );
    expect(
      registry.memberAgentPreset(const AgentId('flashskyai'))?.subtitleKey,
      'flashskyai.memberPresetSubtitle',
    );
  });

  test('built-in native team CLIs are claude and flashskyai only', () {
    final registry = TestAgentCatalog();
    registerBuiltInCliTools(registry);
    expect(registry.nativeTeamLaunchable.map((d) => d.id).toSet(), {
      const AgentId('claude'),
      const AgentId('flashskyai'),
    });
    expect(registry.supportsNativeTeam(const AgentId('codex')), isFalse);

    expect(
      AgentCatalog.instance.nativeTeamLaunchable.map((d) => d.id).toSet(),
      {const AgentId('claude'), const AgentId('flashskyai')},
    );
  });

  test('every built-in CLI declares a session config locator', () {
    final registry = TestAgentCatalog();
    registerBuiltInCliTools(registry);
    for (final definition in registry.all) {
      final locator = registry.capability<SessionConfigLocatorCapability>(
        definition.id,
      );
      expect(locator, isNotNull, reason: definition.id.value);
      expect(
        locator!.configDirEnvKeys,
        isNotEmpty,
        reason: definition.id.value,
      );
    }
  });

  test('built-in registry covers every AgentId value', () {
    final registry = AgentCatalog.instance;
    expect(registry.all.length, builtInAgentIds.length);
    for (final cli in builtInAgentIds) {
      expect(registry.tryGet(cli), isNotNull, reason: cli.value);
    }
  });

  test('built-in launchable tools have CliSessionCapability', () {
    final registry = AgentCatalog.instance;
    for (final def in registry.launchable) {
      expect(registry.capability<CliSessionCapability>(def.id), isNotNull);
    }
  });

  test('claude built-in has CliExecutableCapability with install support', () {
    final registry = AgentCatalog.instance;
    final executable = registry.capability<CliExecutableCapability>(
      const AgentId('claude'),
    );
    expect(executable, isA<ClaudeExecutableCapability>());
    expect(executable!.supportsInstaller, isTrue);
  });

  test('codex built-in has npm executable with install support', () {
    final registry = AgentCatalog.instance;
    final executable = registry.capability<CliExecutableCapability>(
      const AgentId('codex'),
    );
    expect(executable, isA<CodexExecutableCapability>());
    expect(executable!.supportsInstaller, isTrue);
  });

  test('opencode built-in has curl executable with install support', () {
    final registry = AgentCatalog.instance;
    final executable = registry.capability<CliExecutableCapability>(
      const AgentId('opencode'),
    );
    expect(executable, isA<OpencodeExecutableCapability>());
    expect(executable!.supportsInstaller, isTrue);
  });

  test('cursor built-in has curl executable with install support', () {
    final registry = AgentCatalog.instance;
    final executable = registry.capability<CliExecutableCapability>(
      const AgentId('cursor'),
    );
    expect(executable, isA<CursorExecutableCapability>());
    expect(executable!.supportsInstaller, isTrue);
  });

  test('built-in launchable tools have CliSessionCapability', () {
    final registry = AgentCatalog.instance;
    for (final def in registry.launchable) {
      expect(registry.capability<CliSessionCapability>(def.id), isNotNull);
    }
  });

  test('opencode has a ProviderCatalogCapability', () {
    final registry = AgentCatalog.instance;
    expect(
      registry.capability<ProviderCapability>(const AgentId('opencode')),
      isNotNull,
    );
  });

  test('built-in launchable tools have ProviderModelCapability', () {
    final registry = AgentCatalog.instance;
    for (final def in registry.launchable) {
      expect(registry.capability<ProviderCapability>(def.id), isNotNull);
    }
  });

  test(
    'lifecycleFor returns no-op when tool registers no session capability',
    () {
      final registry = TestAgentCatalog();
      registry.register(const _FakeTool(AgentId('codex'), true, []));
      expect(
        registry.lifecycleFor(const AgentId('codex')),
        isA<NoopCliSessionCapability>(),
      );
    },
  );

  test('lifecycleFor returns registered session capability', () {
    const lifecycle = NoopCliSessionCapability();
    final registry = TestAgentCatalog();
    registry.register(const _FakeTool(AgentId('codex'), true, [lifecycle]));
    expect(
      identical(registry.lifecycleFor(const AgentId('codex')), lifecycle),
      isTrue,
    );
  });
}
