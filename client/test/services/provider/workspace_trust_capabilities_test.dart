import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot/services/provider/config_profile_infrastructure.dart';
import 'package:teampilot/services/host/agent_catalog.dart';

import '../../support/in_memory_filesystem.dart';

void main() {
  late InMemoryFilesystem fs;
  late ConfigProfileInfrastructure infrastructure;
  late RuntimeLayout layout;

  setUp(() {
    fs = InMemoryFilesystem();
    final storage = fakeHomeStorage(filesystem: fs);
    layout = RuntimeLayout(teampilotRoot: '/tp', fs: fs);
    infrastructure = ConfigProfileInfrastructure(
      basePath: '/tp',
      layout: layout,
      storage: storage,
      fs: fs,
    );
  });

  WorkspaceTrustContext context(String tool) => WorkspaceTrustContext(
    fs: fs,
    configRoot: layout.workspaceConfigToolDir('ws', tool),
    directories: const ['/work'],
    usesPosixPaths: false,
    profileInfrastructure: infrastructure,
  );

  test('all four built-in tools register package-owned trust capabilities', () {
    for (final tool in [
      ClaudeCliTool(),
      FlashskyaiCliTool(),
      CodexCliTool(),
      CursorCliTool(),
    ]) {
      expect(
        tool.capabilities.whereType<WorkspaceTrustCapability>(),
        hasLength(1),
        reason: tool.id.value,
      );
    }
    expect(
      CursorCliTool().capabilities.whereType<SessionCleanupCapability>(),
      hasLength(1),
    );
  });

  test('production descriptors register exactly the four trust providers', () {
    expect(
      AgentCatalog.instance.registry
          .withCapability<WorkspaceTrustCapability>()
          .map((definition) => definition.id.value),
      unorderedEquals(['claude', 'flashskyai', 'codex', 'cursor']),
    );
    expect(
      AgentCatalog.instance.registry
          .withCapability<SessionCleanupCapability>()
          .map((definition) => definition.id.value),
      unorderedEquals([
        'antigravity',
        'claude',
        'codebuddy',
        'codex',
        'cursor',
        'grok',
        'qoder',
        'qoder-cn',
      ]),
    );
  });

  test('Claude and FlashskyAI preserve their native trust metadata', () async {
    await const ClaudeWorkspaceTrustCapability().provisionWorkspace(
      context('claude'),
    );
    await const FlashskyaiWorkspaceTrustCapability().provisionWorkspace(
      context('flashskyai'),
    );

    for (final entry in {
      'claude': '.claude.json',
      'flashskyai': '.flashskyai.json',
    }.entries) {
      final raw = await fs.readString(
        '${layout.workspaceConfigToolDir('ws', entry.key)}/${entry.value}',
      );
      final metadata = jsonDecode(raw!) as Map<String, Object?>;
      expect(metadata['hasCompletedOnboarding'], isTrue);
      final project = (metadata['projects'] as Map)['/work'] as Map;
      expect(project['hasTrustDialogAccepted'], isTrue);
    }
  });

  test(
    'Codex writes config.toml trust and Cursor writes its home marker',
    () async {
      await const CodexWorkspaceTrustCapability().provisionWorkspace(
        context('codex'),
      );
      await const CursorWorkspaceTrustCapability().provisionWorkspace(
        context('cursor'),
      );

      final toml = await fs.readString(
        '${layout.workspaceConfigToolDir('ws', 'codex')}/config.toml',
      );
      expect(toml, contains('[projects."/work"]'));
      expect(toml, contains('trust_level = "trusted"'));

      final marker = await fs.readString(
        CursorWorkspaceTrust.trustMarkerPath(
          '${layout.workspaceConfigToolDir('ws', 'cursor')}/home',
          '/work',
          pathContext: fs.pathContext,
        ),
      );
      expect(jsonDecode(marker!)['workspacePath'], '/work');
    },
  );
}
