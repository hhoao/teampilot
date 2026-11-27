import 'dart:io';

import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/cli/registry/agent_ports/agent_catalog.dart';
import 'package:teampilot/services/io/local_filesystem.dart';
import 'package:teampilot/services/chat/launch/config_profile_service.dart';

import '../../support/in_memory_filesystem.dart';
import '../../support/test_agent_catalog.dart';

final class _RecordingLifecycle extends NoopCliSessionCapability {
  var ensurePersistedCalls = 0;
  CliSessionPersistContext? lastPersistContext;

  @override
  Future<CliSessionPersistResult> ensurePersisted(
    CliSessionPersistContext ctx,
  ) async {
    ensurePersistedCalls++;
    lastPersistContext = ctx;
    return const CliSessionPersistResult();
  }
}

AgentCapabilityCatalog _registryWithLifecycle(
  AgentIdentityRef cli,
  CliSessionCapability lifecycle,
) {
  final registry = TestAgentCatalog();
  registerBuiltInCliTools(registry);
  final existing = registry.capabilitiesOf<AgentCapability>(cli).toList();
  expect(existing, isNotEmpty);
  registry.registerCapabilities(cli, [
    for (final cap in existing)
      if (cap is! CliSessionCapability) cap,
    lifecycle,
  ]);
  return registry;
}

void main() {
  late Directory base;
  late _RecordingLifecycle recording;
  late ConfigProfileService service;

  setUp(() async {
    base = await Directory.systemTemp.createTemp('cfg_lifecycle_');
    recording = _RecordingLifecycle();
    final fs = LocalFilesystem();
    service = ConfigProfileService(
      basePath: base.path,
      fs: fs,
      layout: RuntimeLayout(teampilotRoot: base.path, fs: fs),
      hostEnvironment: HostExecutionEnvironment.resolve(
        isWindowsHost: false,
        storageMode: StorageBackendMode.native,
      ),
      cliRegistry: _registryWithLifecycle(const AgentId('cursor'), recording),
      storage: fakeHomeStorage(),
    );
  });

  tearDown(() async {
    if (await base.exists()) {
      await base.delete(recursive: true);
    }
  });

  test(
    'ensureSessionProfile invokes lifecycle ensurePersisted for cursor',
    () async {
      const workspaceId = 'workspace-1';
      const sessionId = 'session-1';
      const teamId = 'team-cursor';
      const memberId = 'team-lead';

      await service.ensureSessionProfile(
        workspaceId,
        sessionId,
        teamId,
        cli: const AgentId('cursor'),
        team: TeamProfile(
          id: teamId,
          name: 'Cursor Team',
          cli: AgentId('cursor'),
          teamMode: TeamMode.mixed,
          members: const [
            TeamMemberConfig(
              id: TeamMemberNaming.teamLeadName,
              name: 'Team Lead',
            ),
          ],
        ),
        memberId: memberId,
      );

      expect(recording.ensurePersistedCalls, 1);
      expect(recording.lastPersistContext?.workspaceId, workspaceId);
      expect(recording.lastPersistContext?.sessionId, sessionId);
      expect(recording.lastPersistContext?.memberId, memberId);
      expect(recording.lastPersistContext?.tool, const AgentId('cursor'));
    },
  );

  test(
    'ensureSessionProfile forwards additionalDirectories to persist',
    () async {
      const extra = '/workspace/extra';
      await service.ensureSessionProfile(
        'workspace-1',
        'session-1',
        'team-cursor',
        cli: const AgentId('cursor'),
        team: TeamProfile(
          id: 'team-cursor',
          name: 'Cursor Team',
          cli: AgentId('cursor'),
          teamMode: TeamMode.mixed,
          members: const [
            TeamMemberConfig(
              id: TeamMemberNaming.teamLeadName,
              name: 'Team Lead',
            ),
          ],
        ),
        memberId: 'team-lead',
        workingDirectory: '/workspace/cwd',
        additionalDirectories: const [extra],
      );

      expect(recording.lastPersistContext?.workingDirectory, '/workspace/cwd');
      expect(recording.lastPersistContext?.additionalDirectories, [extra]);
    },
  );
}
