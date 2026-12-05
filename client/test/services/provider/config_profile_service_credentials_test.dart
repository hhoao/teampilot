import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/repositories/app_provider_repository.dart';
import 'package:teampilot/services/chat/launch/config_profile_service.dart';
import 'package:teampilot/services/host/agent_catalog.dart';

import '../../support/in_memory_filesystem.dart';
import '../../support/post_frame_test_harness.dart';
import 'package:teampilot/services/host/app_provider_repository_factory.dart';

void main() {
  late InMemoryFilesystem fs;
  late ConfigProfileService service;
  late AppProviderRepository repository;
  const base = '/data/tp';

  setUp(() {
    setUpTestAppStorage();
    AgentCatalog.instance.configure(storage: testHomeStorage);
    fs = InMemoryFilesystem();
    service = ConfigProfileService(
      cliRegistry: AgentCatalog.instance,
      basePath: base,
      fs: fs,
      storage: testHomeStorage,
    );
    repository = createAppProviderRepository(
      linkedCredentialLookup: null,
      basePath: base,
      fs: fs,
      storage: testHomeStorage,
    );
  });

  tearDown(() => tearDownTestAppStorage());

  TeamProfile teamWithProvider(String teamId, String providerId) => TeamProfile(
    id: teamId,
    name: teamId,
    cli: AgentId('claude'),
    providerIdsByTool: {'claude': providerId},
  );

  Future<void> seedOfficialProvider(String id) async {
    await repository.saveProviders(const AgentId('claude'), [
      AppProviderConfig(
        id: id,
        cli: AgentId('claude'),
        name: id,
        category: AppProviderCategory.official,
        config: const {'env': {}},
      ),
    ]);
  }

  test('official launch links provider credentials into session dir', () async {
    await repository.saveProviders(const AgentId('claude'), [
      AppProviderConfig(
        id: 'work',
        cli: AgentId('claude'),
        name: 'work',
        category: AppProviderCategory.official,
        config: withCredentialBinding({
          'env': {},
        }, CredentialBindingKind.isolated),
      ),
      AppProviderConfig(
        id: 'personal',
        cli: AgentId('claude'),
        name: 'personal',
        category: AppProviderCategory.official,
        config: withCredentialBinding({
          'env': {},
        }, CredentialBindingKind.isolated),
      ),
    ]);
    await fs.writeString(
      fs.pathContext.join(
        base,
        'providers',
        'claude',
        'work',
        '.credentials.json',
      ),
      '{"claudeAiOauth":{"accessToken":"work"}}',
    );
    await fs.writeString(
      fs.pathContext.join(
        base,
        'providers',
        'claude',
        'personal',
        '.credentials.json',
      ),
      '{"claudeAiOauth":{"accessToken":"personal"}}',
    );

    final workOutcome = await service.prepareTeamLaunch(
      teamId: 'team-a',
      workspaceId: 'workspace-1',
      sessionId: 'session-a',
      cliTeamName: 'session-a',
      cli: const AgentId('claude'),
      team: teamWithProvider('team-a', 'work'),
      runtimeBundle: const ConfigBundle(),
    );
    final personalOutcome = await service.prepareTeamLaunch(
      teamId: 'team-b',
      workspaceId: 'workspace-1',
      sessionId: 'session-b',
      cliTeamName: 'session-b',
      cli: const AgentId('claude'),
      team: teamWithProvider('team-b', 'personal'),
      runtimeBundle: const ConfigBundle(),
    );

    final workSessionDir = workOutcome.environment['CLAUDE_CONFIG_DIR']!;
    final personalSessionDir =
        personalOutcome.environment['CLAUDE_CONFIG_DIR']!;

    expect(
      fs.symlinks[fs.pathContext.join(workSessionDir, '.credentials.json')],
      fs.pathContext.join(
        base,
        'providers',
        'claude',
        'work',
        '.credentials.json',
      ),
    );
    expect(
      fs.symlinks[fs.pathContext.join(personalSessionDir, '.credentials.json')],
      fs.pathContext.join(
        base,
        'providers',
        'claude',
        'personal',
        '.credentials.json',
      ),
    );
  });

  test('missing credentials adds launch warning without failing', () async {
    await seedOfficialProvider('work');

    final outcome = await service.prepareTeamLaunch(
      teamId: 'team-a',
      workspaceId: 'workspace-1',
      sessionId: 'session-a',
      cliTeamName: 'session-a',
      cli: const AgentId('claude'),
      team: teamWithProvider('team-a', 'work'),
      runtimeBundle: const ConfigBundle(),
    );

    expect(
      outcome.warnings,
      contains(
        const SessionHomeWarning.credentialsMissing(
          diagnosticCode: 'claude_credentials_missing',
        ),
      ),
    );
    expect(outcome.environment['CLAUDE_CONFIG_DIR'], isNotEmpty);
  });

  test(
    'mixed launch links global credentials for official member provider',
    () async {
      const home = '/home/user';
      service = ConfigProfileService(
        cliRegistry: AgentCatalog.instance,
        basePath: base,
        fs: fs,
        home: home,
        storage: testHomeStorage,
      );
      await repository.saveProviders(const AgentId('claude'), [
        const AppProviderConfig(
          id: 'leaky',
          cli: AgentId('claude'),
          name: 'leaky',
          category: AppProviderCategory.thirdParty,
          config: {
            'env': {'ANTHROPIC_BASE_URL': 'https://api.example.com/anthropic'},
          },
        ),
        AppProviderConfig(
          id: 'official',
          cli: AgentId('claude'),
          name: 'official',
          category: AppProviderCategory.official,
          config: withCredentialBinding({
            'env': {},
          }, CredentialBindingKind.linked),
        ),
      ]);
      await fs.writeString(
        fs.pathContext.join(home, '.claude', '.credentials.json'),
        '{"claudeAiOauth":{"accessToken":"global"}}',
      );

      final outcome = await service.prepareTeamLaunch(
        teamId: 'team-a',
        workspaceId: 'workspace-1',
        sessionId: 'session-a',
        cliTeamName: 'session-a',
        cli: const AgentId('claude'),
        team: TeamProfile(
          id: 'team-a',
          name: 'team-a',
          cli: AgentId('claude'),
          teamMode: TeamMode.mixed,
          providerIdsByTool: const {'claude': 'leaky'},
        ),
        member: const TeamMemberConfig(
          id: 'member',
          name: 'Member',
          provider: 'official',
          model: 'sonnet',
        ),
        runtimeBundle: const ConfigBundle(),
      );

      final sessionDir = outcome.environment['CLAUDE_CONFIG_DIR']!;
      final sessionCred = fs.pathContext.join(sessionDir, '.credentials.json');
      // ApplyPlan copies out-of-plane global credentials onto the work
      // plane (symlink target is outside teampilot home). The session file
      // must still carry the official OAuth payload.
      expect(
        await fs.readString(sessionCred),
        contains('"accessToken":"global"'),
      );
      expect(
        outcome.warnings,
        isNot(
          contains(
            const SessionHomeWarning.credentialsMissing(
              diagnosticCode: 'claude_credentials_missing',
            ),
          ),
        ),
      );
    },
  );
}
