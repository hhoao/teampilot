import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot/models/config_bundle.dart';
import 'package:teampilot/models/runtime_target.dart';
import 'package:teampilot/models/team_config.dart';
import 'package:teampilot/models/team_generation_settings.dart';
import 'package:teampilot/services/catalog/catalog_mcp_constants.dart';
import 'package:teampilot/services/cli/registry/cli_tool_registry.dart';
import 'package:teampilot/services/cli/registry/cli_bootstrap.dart';
import 'package:teampilot/services/chat/launch/staging/manifest/manifest_executor.dart';
import 'package:teampilot/services/chat/launch/connect/session_shell_connector.dart';
import 'package:teampilot/services/resource/contribution/resource_origin.dart';
import 'package:teampilot/services/resource/resource_provider_set.dart';
import 'package:teampilot/services/resource/providers/skill_contribution_provider.dart';
import 'package:teampilot/services/chat/session/session_lifecycle_service.dart';
import 'package:teampilot/services/chat/team_generation/mcp/team_composer_mcp_constants.dart';
import 'package:teampilot/services/chat/team_generation/providers/managed_team_builder_skill_provider.dart';
import 'package:teampilot/services/chat/team_generation/providers/team_builder_skill_md.dart';

import '../../../support/in_memory_filesystem.dart';
import '../../../support/post_frame_test_harness.dart';

/// Test-local stand-in for `TeamGenerationGraph.resourceProvidersForSession`
/// (now an instance member on the graph): injects the managed team-builder
/// skill for builder sessions only.
ResourceProviderSet _graphResourceProvidersForSession(
  AppSession session,
  ResourceProviderSet defaults,
) {
  if (session.purpose != SessionPurpose.teamGeneration) return defaults;
  if (defaults.skills.any(
    (provider) =>
        provider.providerId == ManagedTeamBuilderSkillProvider.skillId,
  )) {
    return defaults;
  }
  return ResourceProviderSet(
    prompts: defaults.prompts,
    skills: [
      ...defaults.skills,
      ManagedTeamBuilderSkillProvider(storage: buildTestHomeStorage()),
    ],
    mcp: defaults.mcp,
    hooks: defaults.hooks,
  );
}

void main() {
  setUp(() {
    setUpTestAppStorage();
    CliToolRegistry.builtIn().configure(
      CliBootstrap(const {}, storage: testHomeStorage),
    );
  });
  tearDown(tearDownTestAppStorage);

  test(
    'resolver injects the managed builder skill only for builder sessions',
    () async {
      final builderSession = AppSession(
        sessionId: 'builder',
        workspaceId: 'ws',
        purpose: SessionPurpose.teamGeneration,
        workflowId: 'wf',
        createdAt: 1,
      );
      final normalSession = AppSession(
        sessionId: 'normal',
        workspaceId: 'ws',
        createdAt: 1,
      );

      final lifecycle = SessionLifecycleService(
        storage: buildTestHomeStorage(),
        resourceProviderResolver: _graphResourceProvidersForSession,
      );
      final builderDefaults = lifecycle.resourceProvidersForSession(
        builderSession,
        ResourceProviderSet.empty,
      );
      final normalDefaults = lifecycle.resourceProvidersForSession(
        normalSession,
        ResourceProviderSet.empty,
      );

      expect(builderDefaults.skills, hasLength(1));
      expect(
        builderDefaults.skills.single.providerId,
        ManagedTeamBuilderSkillProvider.skillId,
      );
      expect(normalDefaults.skills, isEmpty);
      expect(resolveTeamGenerationSettingsSnapshot, isNotNull);
    },
  );

  test(
    'runtime composition materializes builder-only resources without leaking them to destination or ordinary sessions',
    () async {
      final builder = AppSession(
        sessionId: 'builder',
        workspaceId: 'ws',
        purpose: SessionPurpose.teamGeneration,
        workflowId: 'wf',
        createdAt: 1,
      );
      final destination = AppSession(
        sessionId: 'destination',
        workspaceId: 'ws',
        purpose: SessionPurpose.normal,
        sessionTeam: 'generated-team',
        createdAt: 1,
      );
      final ordinary = AppSession(
        sessionId: 'ordinary',
        workspaceId: 'ws',
        createdAt: 1,
      );
      final lifecycle = SessionLifecycleService(
        storage: buildTestHomeStorage(),
        resourceProviderResolver: _graphResourceProvidersForSession,
      );
      final providers = lifecycle.resourceProvidersForSession(
        builder,
        ResourceProviderSet.empty,
      );
      final fs = InMemoryFilesystem();
      final contribution = (await providers.skills.single.provide(
        SkillProviderContext(
          cli: const AgentId('claude'),
          filesystem: fs,
          targetConfigDir: '/builder/config',
        ),
      )).single;
      final skillDirectory =
          (contribution.artifact! as SkillDirectoryArtifact).sourceDirectory;

      Map<String, Map<String, Object?>> compose(AppSession session) =>
          composeRuntimeExtraMcpServers(
            extra: const {},
            session: session,
            memberId: session.sessionId,
            cli: const AgentId('claude'),
            launchKind: RuntimeKind.local,
            cliRegistry: CliToolRegistry.builtIn(),
            catalogEndpoint: Uri.parse('http://127.0.0.1:4312/catalog/mcp'),
            composerEndpoint: Uri.parse(
              'http://127.0.0.1:4312/team-composer/mcp',
            ),
            isLocalNative: true,
            teamGenerationTokenIssuer: (_) => 'workflow-token',
          );

      final builderMcp = compose(builder);
      final destinationMcp = compose(destination);
      final ordinaryMcp = compose(ordinary);

      expect(
        await fs.readString('$skillDirectory/SKILL.md'),
        teamBuilderSkillMd,
      );
      expect(contribution.origin.kind, ResourceOriginKind.managed);
      expect(builderMcp.keys, {
        catalogMcpServerName,
        TeamComposerMcpConstants.serverName,
      });
      expect(
        (builderMcp[TeamComposerMcpConstants.serverName]!['headers']
            as Map)[TeamComposerMcpConstants.tokenHeader],
        'workflow-token',
      );
      expect(destinationMcp, contains(catalogMcpServerName));
      expect(
        destinationMcp,
        isNot(contains(TeamComposerMcpConstants.serverName)),
      );
      expect(ordinaryMcp, contains(catalogMcpServerName));
      expect(ordinaryMcp, isNot(contains(TeamComposerMcpConstants.serverName)));
      expect(
        lifecycle
            .resourceProvidersForSession(destination, ResourceProviderSet.empty)
            .skills,
        isEmpty,
      );
      expect(
        lifecycle
            .resourceProvidersForSession(ordinary, ResourceProviderSet.empty)
            .skills,
        isEmpty,
      );
    },
  );

  test(
    'stageSimpleSessionLaunch with builder injection materializes team-builder '
    'into the Cursor skills dir',
    () async {
      final builder = AppSession(
        sessionId: 'builder-cursor',
        workspaceId: 'ws',
        purpose: SessionPurpose.teamGeneration,
        workflowId: 'wf',
        cli: AgentId('cursor'),
        createdAt: 1,
      );
      final lifecycle = SessionLifecycleService(
        storage: buildTestHomeStorage(),
        appDataBasePath: testHomeStorage.paths.basePath,
        resourceProviderResolver: _graphResourceProvidersForSession,
      );
      final roots = await lifecycle.resolveWorkContextForTargetId('local');
      final svc = await lifecycle.configProfileServiceFor(roots);
      final injected = lifecycle.resourceProvidersForSession(
        builder,
        ResourceProviderSet.empty,
      );
      expect(injected.skills, isNotEmpty);

      final staged = await svc.stageSimpleSessionLaunch(
        readDelegate: roots.fs,
        workTeampilotRoot: roots.appDataRoot,
        workspaceId: builder.workspaceId,
        sessionId: builder.sessionId,
        runtimeBundle: const ConfigBundle(),
        member: TeamMemberConfig(
          id: builder.sessionId,
          name: 'Team Builder',
          cli: AgentId('cursor'),
        ),
        injectedResourceProviders: injected,
      );
      await const ManifestExecutor().flush(
        manifest: staged.manifest,
        targetFs: roots.fs,
        sourceFs: roots.fs,
        symlinkProjectionRoot: roots.appDataRoot,
        homeRoot: roots.appDataRoot,
      );

      final managedSkill = roots.fs.pathContext.join(
        roots.appDataRoot,
        'workspace',
        'workspaces',
        builder.workspaceId,
        'sessions',
        builder.sessionId,
        'runtime',
        'cursor',
        'home',
        '.cursor',
        '.teampilot-managed',
        ManagedTeamBuilderSkillProvider.skillId,
        'SKILL.md',
      );
      final linkedSkill = roots.fs.pathContext.join(
        roots.appDataRoot,
        'workspace',
        'workspaces',
        builder.workspaceId,
        'sessions',
        builder.sessionId,
        'runtime',
        'cursor',
        'home',
        '.cursor',
        'skills-cursor',
        ManagedTeamBuilderSkillProvider.skillId,
      );
      expect(await roots.fs.readString(managedSkill), teamBuilderSkillMd);
      expect((await roots.fs.stat(linkedSkill)).exists, isTrue);
    },
  );
}
