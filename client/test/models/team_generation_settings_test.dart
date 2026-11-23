import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/models/team_config.dart';
import 'package:teampilot/models/team_generation_settings.dart';
import 'package:teampilot/services/cli/registry/cli_tool_registry.dart';

void main() {
  test('defaults and normalizes the generated team minimum to three', () {
    expect(TeamGenerationSettings().minimumMemberCount, 3);
    expect(TeamGenerationSettings.fromJson({}).minimumMemberCount, 3);
    expect(
      TeamGenerationSettings.fromJson({
        'minimumMemberCount': 1,
      }).minimumMemberCount,
      3,
    );
    expect(
      TeamGenerationSettings.fromJson({
        'minimumMemberCount': 'invalid',
      }).minimumMemberCount,
      3,
    );
    expect(TeamGenerationSettings(minimumMemberCount: 2).minimumMemberCount, 3);
  });

  test('settings JSON rejects a fractional minimum without truncating it', () {
    expect(
      TeamGenerationSettings.fromJson({
        'minimumMemberCount': 8.9,
      }).minimumMemberCount,
      3,
    );
    expect(
      TeamGenerationSettings.fromJson({
        'minimumMemberCount': 8.0,
      }).minimumMemberCount,
      8,
    );
    expect(
      TeamGenerationSettings.fromJson({
        'minimumMemberCount': 8,
      }).minimumMemberCount,
      8,
    );
  });

  test('snapshot JSON rejects a fractional minimum without truncating it', () {
    expect(
      TeamGenerationSettingsSnapshot.fromJson({
        'minimumMemberCount': 8.9,
      }).minimumMemberCount,
      3,
    );
    expect(
      TeamGenerationSettingsSnapshot.fromJson({
        'minimumMemberCount': 8.0,
      }).minimumMemberCount,
      8,
    );
    expect(
      TeamGenerationSettingsSnapshot.fromJson({
        'minimumMemberCount': 8,
      }).minimumMemberCount,
      8,
    );
  });

  test('snapshot round-trip preserves and versions the minimum', () {
    final low = resolveTeamGenerationSettingsSnapshot(
      settings: TeamGenerationSettings(minimumMemberCount: 3),
      presets: const [],
      registry: CliToolRegistry.builtIn(),
      capturedAt: 42,
    );
    final high = resolveTeamGenerationSettingsSnapshot(
      settings: TeamGenerationSettings(minimumMemberCount: 8),
      presets: const [],
      registry: CliToolRegistry.builtIn(),
      capturedAt: 42,
    );

    expect(low.minimumMemberCount, 3);
    expect(high.minimumMemberCount, 8);
    expect(TeamGenerationSettingsSnapshot.fromJson(high.toJson()), high);
    expect(high.revision, isNot(low.revision));
  });

  test('retains Builder false by default and decodes legacy JSON safely', () {
    expect(TeamGenerationSettings().retainBuilderSession, isFalse);
    expect(
      TeamGenerationSettings.fromJson({
        'retainBuilderSession': true,
      }).retainBuilderSession,
      isTrue,
    );
    expect(TeamGenerationSettings.fromJson({}).retainBuilderSession, isFalse);
  });

  test('fromJson migrates legacy presetId into unresolved row', () {
    final entry = GenerateModelPoolEntry.fromJson({
      'presetId': 'claude-strong',
      'description': 'lead',
      'tags': ['strong'],
    });
    expect(entry.legacyPresetId, 'claude-strong');
    expect(entry.id, 'claude-strong');
    expect(entry.isInline, isFalse);
  });

  test('hydrate snapshots preset into inline four-tuple', () {
    final hydrated = hydrateTeamGenerationSettings(
      settings: TeamGenerationSettings(
        modelPool: [
          GenerateModelPoolEntry.fromJson({'presetId': 'claude-strong'}),
        ],
      ),
      presets: [
        CliPreset(
          id: 'claude-strong',
          name: 'Strong',
          cli: AgentId('claude'),
          provider: 'anthropic',
          model: 'opus',
          effort: 'high',
          createdAt: 1,
          updatedAt: 1,
        ),
      ],
    );
    final entry = hydrated.modelPool.single;
    expect(entry.isInline, isTrue);
    expect(entry.id, 'claude-strong');
    expect(entry.cli, const AgentId('claude'));
    expect(entry.provider, 'anthropic');
    expect(entry.model, 'opus');
    expect(entry.effort, 'high');
    expect(entry.toJson().containsKey('presetId'), isFalse);
    expect(entry.toJson()['id'], 'claude-strong');
  });

  test('native snapshot filters by native cli using inline entries', () {
    final snapshot = resolveTeamGenerationSettingsSnapshot(
      settings: TeamGenerationSettings(
        teamMode: TeamMode.native,
        nativeCli: AgentId('claude'),
        modelPool: [
          GenerateModelPoolEntry(
            id: 'codex-row',
            cli: AgentId('codex'),
            provider: 'o',
            model: 'm',
          ),
          GenerateModelPoolEntry(
            id: 'claude-row',
            cli: AgentId('claude'),
            provider: 'p',
            model: 'm',
            description: 'lead',
            tags: ['strong'],
          ),
        ],
      ),
      presets: const [],
      registry: CliToolRegistry.builtIn(),
      capturedAt: 42,
    );
    expect(snapshot.modelPool.single.rank, 1);
    expect(snapshot.modelPool.single.preset.id, 'claude-row');
    expect(snapshot.modelPool.single.preset.cli, const AgentId('claude'));
  });

  test('hydrate drops unknown legacy preset from effective pool', () {
    final snapshot = resolveTeamGenerationSettingsSnapshot(
      settings: TeamGenerationSettings(
        modelPool: [
          GenerateModelPoolEntry.fromJson({'presetId': 'missing'}),
        ],
      ),
      presets: const [],
      registry: CliToolRegistry.builtIn(),
      capturedAt: 1,
    );
    expect(snapshot.modelPool, isEmpty);
  });

  test('native snapshot excludes launchable but non-native-team clis', () {
    final snapshot = resolveTeamGenerationSettingsSnapshot(
      settings: TeamGenerationSettings(
        teamMode: TeamMode.native,
        nativeCli: AgentId('codex'),
        modelPool: [
          GenerateModelPoolEntry(
            id: 'codex-strong',
            cli: AgentId('codex'),
            provider: 'codex-provider',
            model: 'codex-strong-model',
            description: 'looks launchable',
            tags: ['reasoning'],
          ),
        ],
      ),
      presets: const [],
      registry: CliToolRegistry.builtIn(),
      capturedAt: 42,
    );

    expect(snapshot.modelPool, isEmpty);
  });

  test('caller tag mutations do not alter entry or snapshot revision', () {
    final sourceTags = ['reasoning'];
    final entry = GenerateModelPoolEntry(
      id: 'claude-strong',
      cli: AgentId('claude'),
      provider: 'claude-provider',
      model: 'claude-strong-model',
      description: 'lead',
      tags: sourceTags,
    );
    final settings = TeamGenerationSettings(modelPool: [entry]);

    final firstSnapshot = resolveTeamGenerationSettingsSnapshot(
      settings: settings,
      presets: const [],
      registry: CliToolRegistry.builtIn(),
      capturedAt: 42,
    );

    sourceTags.add('mutated');

    final secondSnapshot = resolveTeamGenerationSettingsSnapshot(
      settings: settings,
      presets: const [],
      registry: CliToolRegistry.builtIn(),
      capturedAt: 42,
    );

    expect(entry.tags, ['reasoning']);
    expect(firstSnapshot.modelPool.single.source.tags, ['reasoning']);
    expect(secondSnapshot.modelPool.single.source.tags, ['reasoning']);
    expect(secondSnapshot.revision, firstSnapshot.revision);
  });

  test('settings snapshot round-trip keeps nested preset ids', () {
    final snapshot = resolveTeamGenerationSettingsSnapshot(
      settings: TeamGenerationSettings(
        teamMode: TeamMode.mixed,
        modelPool: [
          GenerateModelPoolEntry(
            id: 'claude-strong',
            cli: AgentId('claude'),
            provider: 'claude-provider',
            model: 'claude-strong-model',
            description: 'lead',
            tags: ['strong'],
          ),
        ],
      ),
      presets: const [],
      registry: CliToolRegistry.builtIn(),
      capturedAt: 42,
    );

    final reloaded = TeamGenerationSettingsSnapshot.fromJson(snapshot.toJson());
    expect(reloaded.modelPool.single.preset.id, 'claude-strong');
    expect(reloaded.modelPool.single.source.id, 'claude-strong');
    expect(reloaded.teamMode, TeamMode.mixed);
  });

  test('snapshot round-trip preserves Builder retention policy', () {
    final snapshot = resolveTeamGenerationSettingsSnapshot(
      settings: TeamGenerationSettings(retainBuilderSession: true),
      presets: const [],
      registry: CliToolRegistry.builtIn(),
      capturedAt: 42,
    );

    final reloaded = TeamGenerationSettingsSnapshot.fromJson(snapshot.toJson());

    expect(snapshot.retainBuilderSession, isTrue);
    expect(reloaded.retainBuilderSession, isTrue);
    expect(reloaded, snapshot);
  });

  test('retention policy participates in the snapshot revision', () {
    TeamGenerationSettingsSnapshot snapshot(bool retain) {
      return resolveTeamGenerationSettingsSnapshot(
        settings: TeamGenerationSettings(retainBuilderSession: retain),
        presets: const [],
        registry: CliToolRegistry.builtIn(),
        capturedAt: 42,
      );
    }

    expect(snapshot(true).revision, isNot(snapshot(false).revision));
  });

  test(
    'settings snapshot recovers preset id from source when nested id empty',
    () {
      final reloaded = TeamGenerationSettingsSnapshot.fromJson({
        'revision': 'r1',
        'capturedAt': 1,
        'teamMode': 'mixed',
        'nativeCli': 'claude',
        'modelPool': [
          {
            'rank': 1,
            'source': {
              'presetId': 'claude-strong',
              'description': 'lead',
              'tags': <String>[],
            },
            'preset': {
              'id': '',
              'name': 'claude-strong',
              'cli': 'claude',
              'provider': 'p',
              'model': 'm',
              'effort': '',
            },
          },
        ],
      });

      expect(reloaded.modelPool.single.preset.id, 'claude-strong');
    },
  );
}
