import 'package:teampilot/models/agent_identity.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/cli_preset.dart';
import 'package:teampilot/models/team_config.dart';
import 'package:teampilot/models/team_generation_settings.dart';
import 'package:teampilot/services/cli/registry/cli_capability.dart';
import 'package:teampilot/services/cli/registry/capabilities/cli_session_capability.dart';
import 'package:teampilot/services/cli/registry/capabilities/mcp_capability.dart';
import 'package:teampilot/services/cli/registry/capabilities/skill_capability.dart';
import 'package:teampilot/services/cli/registry/capabilities/team_behavior_capability.dart';
import 'package:teampilot/services/cli/registry/cli_tool_definition.dart';
import 'package:teampilot/services/cli/registry/cli_tool_registry.dart';
import 'package:teampilot/services/chat/team_generation/team_generation_compatibility.dart';

CliPreset preset(String id, AgentId cli) => CliPreset(
  id: id,
  name: id,
  cli: cli,
  provider: 'official',
  model: 'model',
  createdAt: 0,
  updatedAt: 0,
);

EffectiveGenerateModelPoolEntry poolEntry(String id, AgentIdentityRef cli) =>
    EffectiveGenerateModelPoolEntry(
      rank: 1,
      source: GenerateModelPoolEntry(
        id: id,
        cli: cli.agentId,
        provider: 'official',
        model: 'model',
      ),
      preset: preset(id, cli.agentId),
    );

/// Configurable fake definition so tests compose capabilities explicitly.
class _FakeDefinition implements CliToolDefinition {
  _FakeDefinition(this.id, {this.caps = const <CliCapability>[]});

  @override
  final AgentIdentityRef id;

  final List<CliCapability> caps;

  @override
  bool get isLaunchSupported => true;

  @override
  Iterable<CliCapability> get capabilities => caps;
}

class _SessionCap implements CliSessionCapability {
  const _SessionCap();

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _SkillCap implements SkillCapability {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _McpCap implements McpCapability {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _NativeCap implements TeamBehaviorCapability {
  const _NativeCap() : native = true;

  final bool native;

  @override
  bool get supportsNativeTeam => native;

  @override
  bool get longBlockingWaitForMessage => true;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

CliToolRegistry registryWith({
  bool session = true,
  bool skill = true,
  bool mcp = true,
  bool nativeTeam = false,
  bool launch = true,
}) {
  final registry = CliToolRegistry();
  final caps = <CliCapability>[
    if (session) const _SessionCap(),
    if (skill) _SkillCap(),
    if (mcp) _McpCap(),
    if (nativeTeam) const _NativeCap(),
  ];
  registry.register(_FakeDefinition(const AgentId('claude'), caps: caps));
  registry.register(
    _FakeDefinition(
      const AgentId('codex'),
      caps: launch ? caps : const <CliCapability>[],
    ),
  );
  return registry;
}

void main() {
  test('generator needs launch, session, skill, and mcp capabilities', () {
    final compatibility = TeamGenerationCompatibility(
      registry: registryWith(mcp: false),
    );
    final result = compatibility.evaluateGenerator(cli: const AgentId('codex'));
    expect(result.isCompatible, isFalse);
    expect(
      result.issues.map((issue) => issue.code),
      contains('generator_mcp_unsupported'),
    );
  });

  test('generator accepts a fully capable cli', () {
    final compatibility = TeamGenerationCompatibility(registry: registryWith());
    final result = compatibility.evaluateGenerator(cli: const AgentId('codex'));
    expect(result.isCompatible, isTrue);
    expect(result.issues, isEmpty);
  });

  test('native pool requires one native-team-capable cli', () {
    final compatibility = TeamGenerationCompatibility(
      registry: registryWith(nativeTeam: false),
    );
    final result = compatibility.evaluateTeamPool(
      mode: TeamMode.native,
      nativeCli: const AgentId('codex'),
      pool: [poolEntry('codex', const AgentId('codex'))],
    );
    expect(
      result.issues.map((issue) => issue.code),
      contains('native_team_unsupported'),
    );
  });

  test('mixed pool may span launchable clis', () {
    final compatibility = TeamGenerationCompatibility(
      registry: registryWith(nativeTeam: false),
    );
    final result = compatibility.evaluateTeamPool(
      mode: TeamMode.mixed,
      nativeCli: const AgentId('claude'),
      pool: [
        poolEntry('claude-strong', const AgentId('claude')),
        poolEntry('codex-fast', const AgentId('codex')),
      ],
    );
    expect(result.isCompatible, isTrue);
  });

  test('empty pool reports model_pool_empty', () {
    final compatibility = TeamGenerationCompatibility(registry: registryWith());
    final result = compatibility.evaluateTeamPool(
      mode: TeamMode.mixed,
      nativeCli: const AgentId('claude'),
      pool: const [],
    );
    expect(
      result.issues.map((issue) => issue.code),
      contains('model_pool_empty'),
    );
  });
}
