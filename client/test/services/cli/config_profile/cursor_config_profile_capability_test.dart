import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot/services/chat/launch/config_profile_service.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/services/host/app_host_environment.dart';

import '../../../support/in_memory_filesystem.dart';
import 'package:teampilot/services/chat/launch/session/provider_session_home.dart';
import 'package:teampilot/services/host/app_provider_repository_factory.dart';

void main() {
  Future<SessionHomeContribution> contribute(
    CursorProviderHost capability,
    ConfigProfileLaunchContext ctx,
  ) => capability.materializeSessionHome(
    sessionHomeContextFromLaunch(ctx, const AgentId('cursor')),
  );

  late CursorProviderHost capability;
  const base = '/data/tp';
  const member = TeamMemberConfig(
    id: 'planner',
    name: 'Planner',
    responsibilities: '只做代码审查',
  );

  late InMemoryFilesystem fs;
  late ConfigProfileService paths;
  late CursorHomeLayout layout;

  setUp(() {
    AgentCatalog.instance.configureForTestWithNoopPorts();
    final hostEnvironment = buildAppHostEnvironment(
      registry: AgentCatalog.instance,
      linkedCredentialLookup: null,
      storage: null,
      sessionCapability: (id) =>
          AgentCatalog.instance.capability<CliSessionCapability>(id) ??
          const DefaultCliConfigLayout(),
    );
    fs = InMemoryFilesystem();
    final storage = fakeHomeStorage(filesystem: fs);
    final repository = createAppProviderRepository(
      linkedCredentialLookup: null,
      basePath: base,
      fs: fs,
      storage: storage,
    );
    capability = CursorProviderHost(
      storage: storage,
      catalog: repository,
      environment: hostEnvironment,
    );
    layout = CursorHomeLayout(pathContext: fs.pathContext);
    paths = ConfigProfileService(
      cliRegistry: AgentCatalog.instance,
      basePath: base,
      home: '/fake/user/home',
      fs: fs,
      layout: RuntimeLayout(teampilotRoot: base, fs: fs),
      storage: fakeHomeStorage(filesystem: fs),
    );
  });

  LaunchProfileScope mixedScope() => resolveLaunchProfileScope(
    workspaceId: 'workspace-1',
    teamId: 'team-a',
    appSessionId: 'session-1',
    cliTeamName: 'session-1',
    memberId: ClaudeTeamRosterService.safeClaudePathSegment(member.id),
  );

  String memberHome(LaunchProfileScope scope) {
    final memberId = scope.memberId ?? '';
    final cursorDir = paths.layout.sessionRuntimeToolDir(
      scope.workspaceId,
      scope.sessionId,
      CursorProviderCapability.toolId,
      memberId: memberId,
    );
    return paths.pathContext.join(cursorDir, 'home');
  }

  group('CursorConfigProfileCapability', () {
    test('simple contributeLaunch writes role.mdc under fake HOME', () async {
      final scope = resolveLaunchProfileScope(
        workspaceId: 'workspace-1',
        teamId: '',
        appSessionId: 'session-1',
        cliTeamName: 'session-1',
      );
      final toolDir = paths.sessionToolDir(
        scope.workspaceId,
        scope.sessionId,
        CursorProviderCapability.toolId,
        memberId: scope.memberId,
      );
      final home = paths.pathContext.join(toolDir, 'home');

      final contribution = await contribute(
        capability,
        ConfigProfileLaunchContext(
          workspaceId: 'workspace-1',
          teamId: '',
          sessionId: scope.sessionId,
          scope: scope,
          member: member,
          members: const [member],
          paths: paths,
          catalog: paths,
        ),
      );

      expect(contribution.environment['HOME'], home);
      final roleRule = await fs.readString(layout.roleRule(home));
      expect(roleRule, startsWith('---\nalwaysApply: true\n---\n'));
      expect(roleRule, contains('只做代码审查'));
    });

    test(
      'mixed contributeLaunch sets HOME without provisioning overlay files',
      () async {
        const team = TeamProfile(
          id: 'team-a',
          name: 'agent',
          cli: AgentId('cursor'),
          teamMode: TeamMode.mixed,
        );
        final scope = mixedScope();
        final home = memberHome(scope);

        final contribution = await contribute(
          capability,
          ConfigProfileLaunchContext(
            workspaceId: 'workspace-1',
            teamId: scope.teamId,
            sessionId: scope.sessionId,
            scope: scope,
            team: team,
            member: member,
            members: const [member],
            paths: paths,
            catalog: paths,
            busIdle: MemberBusIdleEndpoint(url: 'http://127.0.0.1:4321/idle'),
          ),
        );

        expect(contribution.environment['HOME'], home);
        expect((await fs.stat(layout.roleRule(home))).exists, isFalse);
      },
    );

    test(
      'mixed contributes HOME and CURSOR_CONFIG_DIR pinned to isolated .cursor',
      () async {
        const team = TeamProfile(
          id: 'team-a',
          name: 'agent',
          cli: AgentId('cursor'),
          teamMode: TeamMode.mixed,
        );
        final scope = mixedScope();

        final contribution = await contribute(
          capability,
          ConfigProfileLaunchContext(
            workspaceId: 'workspace-1',
            teamId: scope.teamId,
            sessionId: scope.sessionId,
            scope: scope,
            team: team,
            member: member,
            members: const [member],
            paths: paths,
            catalog: paths,
            busIdle: MemberBusIdleEndpoint(url: 'http://127.0.0.1:5050/idle'),
          ),
        );

        final home = memberHome(scope);
        expect(contribution.environment['HOME'], home);
        expect(contribution.environment['USERPROFILE'], home);
        expect(
          contribution.environment['CURSOR_CONFIG_DIR'],
          fs.pathContext.join(home, '.cursor'),
        );
        expect(
          contribution.environment.keys,
          isNot(contains(startsWith('TEAMPILOT_'))),
        );
      },
    );

    test(
      'mixed warns when provider, credentials, and bus port are missing',
      () async {
        const team = TeamProfile(
          id: 'team-a',
          name: 'agent',
          cli: AgentId('cursor'),
          teamMode: TeamMode.mixed,
        );
        final scope = mixedScope();

        final contribution = await contribute(
          capability,
          ConfigProfileLaunchContext(
            workspaceId: 'workspace-1',
            teamId: scope.teamId,
            sessionId: scope.sessionId,
            scope: scope,
            team: team,
            member: member,
            members: const [member],
            paths: paths,
            catalog: paths,
          ),
        );

        expect(
          contribution.warnings,
          contains(
            const SessionHomeWarning.providerMissing(
              diagnosticCode: 'cursor_provider_missing',
            ),
          ),
        );
        expect(
          contribution.warnings,
          contains(
            const SessionHomeWarning.unavailable(
              diagnosticCode: 'cursor_bus_idle_missing',
            ),
          ),
        );
      },
    );

    test(
      'mixed warns cursor_credentials_missing when provider not ready',
      () async {
        final repository = createAppProviderRepository(
          linkedCredentialLookup: null,
          basePath: base,
          fs: fs,
          storage: fakeHomeStorage(filesystem: fs),
        );
        await repository.saveProviders(const AgentId('cursor'), [
          const AppProviderConfig(
            id: 'work',
            cli: AgentId('cursor'),
            name: 'work',
            category: AppProviderCategory.thirdParty,
            config: {},
          ),
        ]);
        const team = TeamProfile(
          id: 'team-a',
          name: 'agent',
          cli: AgentId('cursor'),
          teamMode: TeamMode.mixed,
          providerIdsByTool: {'cursor': 'work'},
        );
        final scope = mixedScope();

        final contribution = await contribute(
          capability,
          ConfigProfileLaunchContext(
            workspaceId: 'workspace-1',
            teamId: scope.teamId,
            sessionId: scope.sessionId,
            scope: scope,
            team: team,
            member: member,
            members: const [member],
            paths: paths,
            catalog: paths,
            busIdle: MemberBusIdleEndpoint(url: 'http://127.0.0.1:5050/idle'),
          ),
        );

        expect(
          contribution.warnings,
          isNot(
            contains(
              const SessionHomeWarning.providerMissing(
                diagnosticCode: 'cursor_provider_missing',
              ),
            ),
          ),
        );
        expect(
          contribution.warnings,
          contains(
            const SessionHomeWarning.credentialsMissing(
              diagnosticCode: 'cursor_credentials_missing',
            ),
          ),
        );
      },
    );

    test(
      'mixed overlay files are provisioned by session lifecycle, not contributeLaunch',
      () async {
        const team = TeamProfile(
          id: 'team-a',
          name: 'agent',
          cli: AgentId('cursor'),
          teamMode: TeamMode.mixed,
        );
        final scope = mixedScope();
        final home = memberHome(scope);

        await contribute(
          capability,
          ConfigProfileLaunchContext(
            workspaceId: 'workspace-1',
            teamId: scope.teamId,
            sessionId: scope.sessionId,
            scope: scope,
            team: team,
            member: member,
            members: const [member],
            paths: paths,
            catalog: paths,
            busIdle: MemberBusIdleEndpoint(url: 'http://127.0.0.1:4321/idle'),
          ),
        );

        expect((await fs.stat(layout.roleRule(home))).exists, isFalse);
        expect((await fs.stat(layout.mcpConfig(home))).exists, isFalse);
      },
    );

    test(
      'mixed contributeLaunch writes trust markers for additional directories',
      () async {
        const cwd = '/workspace/cwd';
        const extra = '/workspace/extra';
        const team = TeamProfile(
          id: 'team-a',
          name: 'agent',
          cli: AgentId('cursor'),
          teamMode: TeamMode.mixed,
        );
        final scope = mixedScope();
        final home = memberHome(scope);

        await contribute(
          capability,
          ConfigProfileLaunchContext(
            workspaceId: 'workspace-1',
            teamId: scope.teamId,
            sessionId: scope.sessionId,
            scope: scope,
            team: team,
            member: member,
            members: const [member],
            workingDirectory: cwd,
            additionalDirectories: const [extra],
            paths: paths,
            catalog: paths,
            busIdle: MemberBusIdleEndpoint(url: 'http://127.0.0.1:4321/idle'),
          ),
        );

        for (final directory in [cwd, extra]) {
          final trustPath = CursorWorkspaceTrust.trustMarkerPath(
            home,
            directory,
            pathContext: fs.pathContext,
          );
          expect((await fs.stat(trustPath)).isFile, isTrue);
        }
      },
    );
  });
}
