import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/chat/launch/staging/manifest/launch_manifest.dart';
import 'package:teampilot/services/chat/launch/staging/manifest/manifest_filesystem.dart';
import 'package:teampilot/services/resource/config_plan_applier.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    show ApplyStatus, PlanApplyException;
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../../support/in_memory_filesystem.dart';

void main() {
  test(
    'applies writes, environment and removals on the target plane',
    () async {
      final fs = InMemoryFilesystem();
      final write =
          AgentConfigPlanBuilder(
              fs: fs,
              workRoot: '/cfg',
              operationPrefix: 'test',
            )
            ..writeText('/cfg/a/b.txt', 'hello')
            ..addEnvironment('X_FILE', '/cfg/a/b.txt');
      final writePlan = write.build();

      final result = await ConfigPlanApplier(fs).apply(writePlan);

      expect(result.status, ApplyStatus.completed);
      expect(await fs.readString('/cfg/a/b.txt'), 'hello');
      expect(result.environment['X_FILE'], '/cfg/a/b.txt');
      expect(planWritesContent(writePlan), isTrue);

      final remove = AgentConfigPlanBuilder(
        fs: fs,
        workRoot: '/cfg',
        operationPrefix: 'test',
      )..removePath('/cfg/a/b.txt');
      final removePlan = remove.build();
      expect(planWritesContent(removePlan), isFalse);

      await ConfigPlanApplier(fs).apply(removePlan);

      expect((await fs.stat('/cfg/a/b.txt')).exists, isFalse);
    },
  );

  test('creates a missing workRoot before applying', () async {
    final fs = InMemoryFilesystem();
    final plan = AgentConfigPlanBuilder(
      fs: fs,
      workRoot: '/new/nested',
      operationPrefix: 'test',
    )..writeText('/new/nested/file.txt', 'x');

    await ConfigPlanApplier(fs).apply(plan.build());

    expect(await fs.readString('/new/nested/file.txt'), 'x');
  });

  test('rejects targets outside workRoot', () {
    final fs = InMemoryFilesystem();
    expect(
      () => AgentConfigPlanBuilder(
        fs: fs,
        workRoot: '/cfg',
      ).writeText('/other/file.txt', 'x'),
      throwsA(isA<PlanApplyException>()),
    );
  });

  test('materializes an external directory as a link under workRoot', () async {
    final fs = InMemoryFilesystem();
    await fs.ensureDir('/shared/skill');
    await fs.writeString('/shared/skill/SKILL.md', 'skill');
    final plan =
        (AgentConfigPlanBuilder(
              fs: fs,
              workRoot: '/cfg',
              operationPrefix: 'skills',
            )..materializeDirectory(
              '/cfg/skills/catalog',
              source: '/shared/skill',
            ))
            .build();

    final result = await ConfigPlanApplier(fs).apply(plan);

    expect(result.status, ApplyStatus.completed);
    expect(await fs.readSymlinkTarget('/cfg/skills/catalog'), '/shared/skill');
  });

  test('rejects a relative materialize source', () {
    final fs = InMemoryFilesystem();
    expect(
      () => AgentConfigPlanBuilder(
        fs: fs,
        workRoot: '/cfg',
      ).materializeDirectory('/cfg/skills/a', source: 'relative/skill'),
      throwsA(isA<PlanApplyException>()),
    );
  });

  test(
    'staging records the plan as manifest writes, not disk writes',
    () async {
      final readDelegate = InMemoryFilesystem();
      final manifest = LaunchManifest();
      final staging = ManifestFilesystem(
        manifest: manifest,
        readDelegate: readDelegate,
      );
      const configDir = '/remote/tp/sessions/s/claude';

      final plan = await const ClaudeMcpCapability().planConfig(
        fs: staging,
        configDir: configDir,
        servers: const [StdioMcpServer(name: 'fetch', command: 'npx')],
      );
      final result = await ConfigPlanApplier(staging).apply(plan);

      expect(result.status, ApplyStatus.completed);
      final recorded = manifest.files['$configDir/.claude.json'];
      expect(recorded, isNotNull);
      final servers = (jsonDecode(recorded!) as Map)['mcpServers'] as Map;
      expect((servers['fetch'] as Map)['command'], 'npx');
      expect(
        manifest.entries.whereType<ManifestEnsureDir>().map((e) => e.path),
        contains(configDir),
      );
      expect(await readDelegate.readString('$configDir/.claude.json'), isNull);
    },
  );

  test('staging records skill materialization as a manifest link', () async {
    final readDelegate = InMemoryFilesystem();
    await readDelegate.ensureDir('/home/skills/installed/catalog-skill');
    await readDelegate.writeString(
      '/home/skills/installed/catalog-skill/SKILL.md',
      'skill',
    );
    final manifest = LaunchManifest();
    final staging = ManifestFilesystem(
      manifest: manifest,
      readDelegate: readDelegate,
    );
    const configDir = '/remote/tp/sessions/s/claude';

    final planned = await const DefaultSkillCapability().planSkills(
      fs: staging,
      configDir: configDir,
      contributions: const [
        SkillContribution(
          id: 'catalog-skill',
          invocationName: 'catalog-skill',
          artifact: SkillDirectoryArtifact(
            '/home/skills/installed/catalog-skill',
          ),
          origin: ContributionOrigin(
            providerId: 'catalog',
            kind: ResourceOriginKind.catalog,
            sourceId: 'catalog-skill',
          ),
        ),
      ],
    );
    final result = await ConfigPlanApplier(staging).apply(planned.plan);

    expect(result.status, ApplyStatus.completed);
    final link = manifest.entries.whereType<ManifestSymlink>().single;
    expect(link.linkPath, '$configDir/skills/catalog-skill');
    expect(link.target, '/home/skills/installed/catalog-skill');
    expect(
      await readDelegate.readSymlinkTarget('$configDir/skills/catalog-skill'),
      isNull,
    );
  });
}
