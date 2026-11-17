import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/cli/registry/agent_ports/app_agent_registry.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot/models/team_config.dart';
import 'package:teampilot/services/storage/runtime_layout.dart';
import 'package:teampilot/services/chat/team_bus/member_bus_idle_endpoint.dart';
import 'package:teampilot/services/cli/flashskyai/capabilities/provider.dart';
import 'package:teampilot/services/cli/registry/capabilities/provider_capability.dart';
import 'package:teampilot/services/io/local_filesystem.dart';
import 'package:teampilot/services/chat/launch/config_profile_service.dart';
import 'package:teampilot_common/agent_id.dart';

import '../../../support/in_memory_filesystem.dart';

void main() {
  setUp(() => AppAgentRegistry.instance.configureForTestWithNoopPorts());
  Future<SessionHomeContribution> contribute(
    FlashskyaiProviderCapability capability,
    ConfigProfileLaunchContext ctx,
  ) => capability.materializeSessionHome(
    sessionHomeContextFromLaunch(ctx, const AgentId('flashskyai')),
  );

  test(
    'contributeLaunch returns FLASHSKYAI_CONFIG_DIR for valid member',
    () async {
      final base = await Directory.systemTemp.createTemp('flashskyai_cap_');
      addTearDown(() async {
        if (await base.exists()) await base.delete(recursive: true);
      });

      final fs = LocalFilesystem();
      final service = ConfigProfileService(
        basePath: base.path,
        fs: fs,
        layout: RuntimeLayout(teampilotRoot: base.path, fs: fs),
        storage: fakeHomeStorage(),
      );
      final capability = FlashskyaiProviderCapability(
        storage: fakeHomeStorage(),
      );
      const member = TeamMemberConfig(id: 'm1', name: 'Member', model: 'test');

      final scope = resolveLaunchProfileScope(
        workspaceId: 'workspace-1',
        teamId: 'team-a',
        appSessionId: 'session-1',
        cliTeamName: 'session-1',
      );

      final contribution = await contribute(
        capability,
        ConfigProfileLaunchContext(
          workspaceId: 'workspace-1',
          teamId: 'team-a',
          sessionId: scope.sessionId,
          scope: scope,
          member: member,
          members: const [member],
          workingDirectory: '/workspace/workspace',
          paths: service,
          catalog: service,
        ),
      );

      final expectedDir = p.join(
        base.path,
        'workspace',
        'workspaces',
        'workspace-1',
        'sessions',
        'session-1',
        'runtime',
        'flashskyai',
      );
      expect(
        contribution.environment[FlashskyaiProviderCapability.configDirEnvKey],
        expectedDir,
      );
    },
  );

  test('mixed member gets a Stop /idle hook redirecting to the bus', () async {
    final base = await Directory.systemTemp.createTemp('flashskyai_cap_');
    addTearDown(() async {
      if (await base.exists()) await base.delete(recursive: true);
    });

    final fs = LocalFilesystem();
    final service = ConfigProfileService(
      basePath: base.path,
      fs: fs,
      layout: RuntimeLayout(teampilotRoot: base.path, fs: fs),
      storage: fakeHomeStorage(),
    );
    final capability = FlashskyaiProviderCapability(storage: fakeHomeStorage());
    const member = TeamMemberConfig(id: 'm1', name: 'Member');
    const team = TeamProfile(
      id: 'team-a',
      name: 'Team A',
      teamMode: TeamMode.mixed,
      members: [member],
    );

    final scope = resolveLaunchProfileScope(
      workspaceId: 'workspace-1',
      teamId: 'team-a',
      appSessionId: 'session-1',
      cliTeamName: 'session-1',
      memberId: 'm1',
    );

    await contribute(
      capability,
      ConfigProfileLaunchContext(
        workspaceId: 'workspace-1',
        teamId: 'team-a',
        sessionId: scope.sessionId,
        scope: scope,
        team: team,
        member: member,
        members: const [member],
        workingDirectory: '/workspace/workspace',
        paths: service,
        catalog: service,
        busIdle: MemberBusIdleEndpoint(url: 'http://127.0.0.1:54321/idle'),
      ),
    );

    final settingsPath = p.join(
      base.path,
      'workspace',
      'workspaces',
      'workspace-1',
      'sessions',
      'session-1',
      'runtime',
      'm1',
      'flashskyai',
      'settings.json',
    );
    final settings = jsonDecode(await File(settingsPath).readAsString()) as Map;
    final stop = (settings['hooks'] as Map)['Stop'] as List;
    final commands = [
      for (final entry in stop)
        for (final h in (entry as Map)['hooks'] as List)
          if ((h as Map)['type'] == 'command') h['command'],
    ];
    expect(
      [
        for (final entry in stop)
          for (final h in (entry as Map)['hooks'] as List)
            if ((h as Map)['type'] == 'http') h,
      ],
      isEmpty,
      reason: 'flashskyai must materialize bus idle as a command hook',
    );
    expect(
      commands.single,
      contains('teammate-bus-stop-idle.sh'),
      reason: 'flashskyai mixed Stop must use command exit-2 idle script',
    );
    final scriptPath = p.join(
      base.path,
      'workspace',
      'workspaces',
      'workspace-1',
      'sessions',
      'session-1',
      'runtime',
      'm1',
      'flashskyai',
      'teammate-bus-stop-idle.sh',
    );
    final script = await File(scriptPath).readAsString();
    expect(script, contains('http://127.0.0.1:54321/idle'));
    expect(script, contains('exit 2'));

    final sessionStart = (settings['hooks'] as Map)['SessionStart'] as List;
    expect(sessionStart, isNotEmpty);
    expect(
      jsonEncode(sessionStart),
      contains('teampilot-bus-awareness-sessionStart'),
    );
  });
}
