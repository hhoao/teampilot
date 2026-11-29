import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/io/local_filesystem.dart';
import 'package:teampilot/services/mcp/mcp_registry_service.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/services/resource/config_plan_applier.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:path/path.dart' as p;

import '../../../../support/in_memory_filesystem.dart';
import 'package:teampilot/services/storage/home_storage.dart';
import 'package:teampilot/services/storage/app_paths.dart';

void main() {
  group('planRemoveClaudeProjectMcpServers', () {
    test('removes named servers and deletes empty project mcp file', () async {
      final fs = InMemoryFilesystem();
      const projectRoot = '/repo';
      await fs.writeString(
        '$projectRoot/.mcp.json',
        jsonEncode({
          'mcpServers': {
            teammateBusMcpServerName: {
              'command': 'sh',
              'args': ['-c', 'nc 127.0.0.1 1'],
            },
            'fetch': {'type': 'stdio', 'command': 'npx'},
          },
        }),
      );

      final plans = await planRemoveClaudeProjectMcpServers(
        fs: fs,
        projectRoots: const [projectRoot],
        serverNames: const [teammateBusMcpServerName],
      );
      expect(plans, hasLength(1));
      await ConfigPlanApplier(fs).apply(plans.single);

      final raw = await fs.readString('$projectRoot/.mcp.json');
      final decoded = jsonDecode(raw!) as Map<String, Object?>;
      final servers = (decoded['mcpServers'] as Map).cast<String, Object?>();
      expect(servers.containsKey(teammateBusMcpServerName), isFalse);
      expect(servers.containsKey('fetch'), isTrue);
    });

    test('no plans when project mcp file is missing', () async {
      final fs = InMemoryFilesystem();
      final plans = await planRemoveClaudeProjectMcpServers(
        fs: fs,
        projectRoots: const ['/missing'],
        serverNames: const [teammateBusMcpServerName],
      );
      expect(plans, isEmpty);
      expect((await fs.stat('/missing/.mcp.json')).exists, isFalse);
    });
  });

  group('McpRegistryService project cleanup', () {
    late Directory root;
    late RuntimeLayout layout;

    late HomeStorage storage;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('mcp_registry_cleanup_');
      layout = RuntimeLayout(teampilotRoot: root.path, fs: LocalFilesystem());
      storage = HomeStorage.forTesting(
        filesystem: LocalFilesystem(),
        paths: AppPaths(root.path),
        home: root.path,
        cwd: root.path,
      );
    });

    tearDown(() async {
      if (await root.exists()) await root.delete(recursive: true);
    });

    test(
      'writeForSession removes stale teammate-bus from project .mcp.json',
      () async {
        const teamId = 'team-a';
        const sessionId = 'sess-bus';
        final projectRoot = p.join(root.path, 'hhoa');
        final memberDir = layout.sessionRuntimeToolDir(
          'workspace-1',
          sessionId,
          'claude',
        );
        await Directory(memberDir).create(recursive: true);
        await Directory(projectRoot).create(recursive: true);

        await File(
          p.join(memberDir, ClaudeProviderCapability.metadataFileName),
        ).writeAsString(jsonEncode({'hasCompletedOnboarding': true}));

        await File(p.join(projectRoot, '.mcp.json')).writeAsString(
          jsonEncode({
            'mcpServers': {
              teammateBusMcpServerName: {
                'command': 'sh',
                'args': ['-c', 'nc 127.0.0.1 46669'],
              },
            },
          }),
        );

        await McpRegistryService(
          cliRegistry: AgentCatalog.instance,
          layout: layout,
          storage: storage,
        ).writeForSession(
          workspaceId: 'workspace-1',
          teamId: teamId,
          sessionId: sessionId,
          projectMcpRoots: [projectRoot],
          extraServers: {
            teammateBusMcpServerName: teammateBusMcpServerConfig(
              endpoint: Uri.parse('http://127.0.0.1:4242/mcp'),
              memberId: 'builder',
              sessionId: sessionId,
            ),
          },
        );

        expect(await File(p.join(projectRoot, '.mcp.json')).exists(), isFalse);
      },
    );
  });
}
