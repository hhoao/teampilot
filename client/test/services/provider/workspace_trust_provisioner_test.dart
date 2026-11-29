import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot/services/provider/workspace_trust_provisioner.dart';

import '../../support/in_memory_filesystem.dart';
import '../../support/test_agent_catalog.dart';

void main() {
  late InMemoryFilesystem fs;
  late WorkspaceTrustProvisioner provisioner;
  late _RecordingTrust first;
  late _RecordingTrust second;

  setUp(() {
    fs = InMemoryFilesystem();
    first = _RecordingTrust();
    second = _RecordingTrust();
    final catalog = TestAgentCatalog()
      ..registerCapabilities(const AgentId('first'), [first])
      ..registerCapabilities(const AgentId('second'), [second])
      ..registerCapabilities(const AgentId('unsupported'), []);
    provisioner = WorkspaceTrustProvisioner(
      layout: RuntimeLayout(teampilotRoot: '/tp', fs: fs),
      fs: fs,
      storage: fakeHomeStorage(filesystem: fs),
      registry: catalog,
    );
  });

  test(
    'default tools are derived from registered trust capabilities',
    () async {
      await provisioner.provisionWorkspace(
        workspaceId: 'ws',
        directories: const ['/work', ' ', '/extra'],
      );

      expect(
        first.contexts.single.configRoot,
        '/tp/workspace/workspaces/ws/config/first',
      );
      expect(
        second.contexts.single.configRoot,
        '/tp/workspace/workspaces/ws/config/second',
      );
      expect(first.contexts.single.directories, ['/work', '/extra']);
    },
  );

  test(
    'explicit tools filter capabilities without built-in identities',
    () async {
      await provisioner.provisionWorkspace(
        workspaceId: 'ws',
        directories: const ['/work'],
        tools: const [' second ', 'missing'],
      );

      expect(first.contexts, isEmpty);
      expect(second.contexts, hasLength(1));
    },
  );

  test('empty directories or tools do not invoke capabilities', () async {
    await provisioner.provisionWorkspace(
      workspaceId: 'ws',
      directories: const ['', ' '],
    );
    await provisioner.provisionWorkspace(
      workspaceId: 'ws',
      directories: const ['/work'],
      tools: const [],
    );

    expect(first.contexts, isEmpty);
    expect(second.contexts, isEmpty);
  });
}

final class _RecordingTrust implements WorkspaceTrustCapability {
  final contexts = <WorkspaceTrustContext>[];

  @override
  Future<void> provisionWorkspace(WorkspaceTrustContext context) async {
    contexts.add(context);
  }
}
