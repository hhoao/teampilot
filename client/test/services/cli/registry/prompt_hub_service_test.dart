import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/resource/prompt_hub_service.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/services/io/local_filesystem.dart';
import 'package:teampilot/services/chat/launch/config_profile_service.dart';
import 'package:teampilot_common/agent_id.dart';

import '../../../support/in_memory_filesystem.dart';
import '../../../support/test_agent_catalog.dart';

void main() {
  test(
    'provisionForCli returns empty result when CLI has no PromptCapability',
    () async {
      final registry = TestAgentCatalog();
      final result = await PromptHubService(registry: registry).provisionForCli(
        cli: const AgentId('claude'),
        ctx: const PromptMaterializeContext(),
      );
      expect(result.written, isFalse);
      expect(result.environment, isEmpty);
    },
  );

  test('provisionForCli materializes via the CLI capability', () async {
    final base = await Directory.systemTemp.createTemp('prompt_hub_');
    addTearDown(() async {
      if (await base.exists()) await base.delete(recursive: true);
    });
    final fs = LocalFilesystem();
    final service = ConfigProfileService(
      cliRegistry: AgentCatalog.instance,
      basePath: base.path,
      fs: fs,
      layout: RuntimeLayout(teampilotRoot: base.path, fs: fs),
      storage: fakeHomeStorage(),
    );
    const member = TeamMemberConfig(
      id: 'm1',
      name: 'Member',
      model: 'test',
      responsibilities: 'You are the reviewer.',
    );
    final scope = resolveLaunchProfileScope(
      workspaceId: 'workspace-1',
      teamId: 'team-a',
      appSessionId: 'session-1',
      cliTeamName: 'session-1',
      memberId: 'm1',
    );

    final result = await PromptHubService(registry: AgentCatalog.instance)
        .provisionForCli(
          cli: const AgentId('claude'),
          ctx: PromptMaterializeContext(
            paths: service,
            scope: scope,
            member: member,
          ),
        );

    expect(result.written, isTrue);
    final path =
        result.environment[MemberRoleProvision.appendSystemPromptFileEnvKey]!;
    expect(await fs.stat(path), isNotNull);
    expect(await fs.readString(path), contains('You are the reviewer.'));
  });

  test('provisionForCli returns assembly diagnostics from providers', () async {
    final base = await Directory.systemTemp.createTemp('prompt_hub_diag_');
    addTearDown(() async {
      if (await base.exists()) await base.delete(recursive: true);
    });
    final fs = LocalFilesystem();
    final service = ConfigProfileService(
      cliRegistry: AgentCatalog.instance,
      basePath: base.path,
      fs: fs,
      layout: RuntimeLayout(teampilotRoot: base.path, fs: fs),
      storage: fakeHomeStorage(),
    );
    const member = TeamMemberConfig(
      id: 'm1',
      name: 'Member',
      model: 'test',
      responsibilities: 'You are the reviewer.',
    );
    final scope = resolveLaunchProfileScope(
      workspaceId: 'workspace-1',
      teamId: 'team-a',
      appSessionId: 'session-1',
      cliTeamName: 'session-1',
      memberId: 'm1',
    );

    final result = await PromptHubService(registry: AgentCatalog.instance)
        .provisionForCli(
          cli: const AgentId('claude'),
          ctx: PromptMaterializeContext(
            paths: service,
            scope: scope,
            member: member,
          ),
          providers: const [
            _HubProvider('first', 'source-first', 'one'),
            _HubProvider('second', 'source-second', 'two'),
          ],
        );

    expect(result.written, isTrue);
    expect(result.diagnostics, hasLength(1));
    expect(result.diagnostics.single.providerId, 'second');
    expect(result.diagnostics.single.message, contains('first'));
    expect(result.diagnostics.single.message, contains('source-first'));
  });
}

final class _HubProvider implements PromptContributionProvider {
  const _HubProvider(this.providerId, this.sourceId, this.content);

  @override
  final String providerId;
  final String sourceId;
  final String content;

  @override
  Iterable<PromptContribution> provide(PromptProviderContext context) => [
    PromptContribution(
      id: 'hub-shared',
      title: 'Hub shared',
      content: content,
      mergeRole: PromptMergeRole.section,
      origin: ContributionOrigin(
        providerId: providerId,
        sourceId: sourceId,
        kind: ResourceOriginKind.workspace,
      ),
    ),
  ];
}
