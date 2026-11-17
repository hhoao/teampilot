import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot/models/config_bundle.dart';
import 'package:teampilot/models/plugin.dart';
import 'package:teampilot/models/skill.dart';
import 'package:teampilot/models/team_config.dart';
import 'package:teampilot/services/resource/contribution/resource_origin.dart';
import 'package:teampilot/services/resource/resource_kind.dart';
import 'package:teampilot/services/resource/resource_resolver.dart';
import 'package:teampilot/services/resource/resource_scope.dart';
import 'package:teampilot_common/agent_id.dart';

import '../../support/in_memory_filesystem.dart';

Skill _skill(String id, String dir, {bool enabled = true}) => Skill(
  id: id,
  name: id,
  description: '',
  directory: dir,
  enabled: enabled,
  installedAt: 0,
  updatedAt: 0,
);

void main() {
  final catalog = ResourceCatalog(
    skills: [_skill('a', 'skill-a'), _skill('b', 'skill-b')],
    skillsRoot: '/root/skills/installed',
    pathContext: p.posix,
  );
  final resolver = ResourceResolver(storage: fakeHomeStorage());

  test('simple scope resolves enabled skillIds to refs', () async {
    const scope = SimpleResourceScope(bundle: ConfigBundle(skillIds: ['a']));
    final set = await resolver.resolve(scope: scope, catalog: catalog);
    final refs = set.of(ResourceKind.skill);
    expect(refs.map((ref) => ref.id), ['teampilot-catalog', 'a']);
    expect(refs.map((ref) => ref.linkName), ['teampilot-catalog', 'skill-a']);
    expect(refs[1].sourceDir, '/root/skills/installed/skill-a');
  });

  test(
    'team scope resolves from team.skillIds; unknown ids are dropped',
    () async {
      final scope = TeamResourceScope(
        team: const TeamProfile(id: 't', name: 'T', skillIds: ['b', 'missing']),
      );
      final set = await resolver.resolve(scope: scope, catalog: catalog);
      expect(set.of(ResourceKind.skill).map((r) => r.linkName), [
        'teampilot-catalog',
        'skill-b',
      ]);
    },
  );

  test(
    'globally-disabled skills are dropped even if listed in skillIds',
    () async {
      final disabledCatalog = ResourceCatalog(
        skills: [
          _skill('a', 'skill-a', enabled: false),
          _skill('b', 'skill-b'),
        ],
        skillsRoot: '/root/skills/installed',
        pathContext: p.posix,
      );
      const scope = SimpleResourceScope(
        bundle: ConfigBundle(skillIds: ['a', 'b']),
      );
      final set = await resolver.resolve(
        scope: scope,
        catalog: disabledCatalog,
      );
      expect(set.of(ResourceKind.skill).map((r) => r.linkName), [
        'teampilot-catalog',
        'skill-b',
      ]);
    },
  );

  test('compatibility resolve delegates catalog and plugin assembly', () async {
    final pluginCatalog = ResourceCatalog(
      skills: [_skill('a', 'skill-a')],
      skillsRoot: '/root/skills/installed',
      pathContext: p.posix,
      pluginsRoot: '/root/plugins/installed',
      plugins: [
        Plugin(
          id: 'acme/plugin',
          name: 'Plugin',
          description: '',
          version: '1.0.0',
          directory: 'plugin-dir',
          capabilities: const PluginCapabilities(
            skills: [PluginSkillRef(name: 'plugin-skill')],
          ),
          installedAt: 0,
          updatedAt: 0,
        ),
      ],
    );
    final set = await resolver.resolve(
      scope: const SimpleResourceScope(
        bundle: ConfigBundle(skillIds: ['a'], pluginIds: ['acme/plugin']),
      ),
      catalog: pluginCatalog,
    );

    expect(set.of(ResourceKind.skill).map((ref) => ref.linkName), [
      'teampilot-catalog',
      'skill-a',
      'acme-plugin--plugin-skill',
    ]);
  });

  test(
    'assemble runs plugin provider for selected ids without a catalog',
    () async {
      final result = await resolver.assemble(
        scope: const SimpleResourceScope(
          bundle: ConfigBundle(pluginIds: ['missing/plugin']),
        ),
        cli: const AgentId('claude'),
        catalog: ResourceCatalog(
          skills: const [],
          skillsRoot: '/root/skills/installed',
          pathContext: p.posix,
        ),
      );

      expect(result.skills.map((skill) => skill.id), ['teampilot-catalog']);
      expect(result.diagnostics, hasLength(1));
      expect(result.diagnostics.single.providerId, 'plugin');
      expect(result.diagnostics.single.sourceId, 'missing/plugin');
    },
  );

  test(
    'assemble includes teampilot-catalog when scope.skillIds is empty',
    () async {
      final result = await resolver.assemble(
        scope: const SimpleResourceScope(bundle: ConfigBundle()),
        cli: const AgentId('claude'),
        catalog: catalog,
      );

      expect(result.skills, isNotEmpty);
      expect(result.skills.first.id, 'teampilot-catalog');
      expect(result.skills.first.invocationName, 'teampilot-catalog');
      expect(result.skills.first.origin.kind, ResourceOriginKind.managed);
      expect(result.skills.first.origin.providerId, 'teampilot-catalog');
    },
  );
}
