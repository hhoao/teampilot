import 'package:teampilot/services/host/agent_catalog.dart';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot/services/resource/assemblers/prompt_assembler.dart';
import 'package:teampilot/services/io/local_filesystem.dart';
import 'package:teampilot/services/chat/launch/config_profile_service.dart';
import 'package:teampilot_common/agent_id.dart';

import '../../../support/in_memory_filesystem.dart';
import '../../../support/config_plan_test_support.dart';

void main() {
  test(
    'ClaudePromptCapability provides the member role contribution',
    () async {
      const member = TeamMemberConfig(
        id: 'm1',
        name: 'Member',
        model: 'test',
        responsibilities: 'You are the reviewer.',
      );
      final specs = await const ClaudePromptCapability().provide(
        PromptProviderContext(cli: const AgentId('claude'), member: member),
      );

      expect(specs, isNotEmpty);
      expect(specs.first.id, 'claude-member-role');
      expect(specs.first.title, 'Member role');
      expect(specs.first.scope, PromptScope.member);
      expect(specs.first.content, contains('You are the reviewer.'));
    },
  );

  test('ClaudePromptCapability provider is empty for invalid member', () async {
    const member = TeamMemberConfig(id: 'x', name: '');
    final specs = await const ClaudePromptCapability().provide(
      PromptProviderContext(cli: const AgentId('claude'), member: member),
    );
    expect(specs, isEmpty);
  });

  test('ClaudePromptCapability virtualize content equals materialized role.md '
      'for default mode member', () async {
    final base = await Directory.systemTemp.createTemp('claude_prompt_');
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

    final contribution = await materializePrompt(
      const ClaudePromptCapability(),
      PromptMaterializeContext(paths: service, scope: scope, member: member),
      document: await _document(member: member, cli: const AgentId('claude')),
    );
    final written = await fs.readString(
      contribution.environment[MemberRoleProvision
          .appendSystemPromptFileEnvKey]!,
    );

    final specs = (await const ClaudePromptCapability().provide(
      PromptProviderContext(cli: const AgentId('claude'), member: member),
    ));
    final assembled = await _document(
      member: member,
      cli: const AgentId('claude'),
    );
    expect(assembled.contributions.single.content.trim(), written!.trim());
    expect(specs.single.content.trim(), written.trim());
  });

  test(
    'ClaudePromptCapability virtualize preserves lead/mixed/delegate addenda '
    'matching materialize',
    () async {
      final base = await Directory.systemTemp.createTemp('claude_prompt_');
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
        id: 'team-lead',
        name: 'Lead',
        model: 'test',
        responsibilities: 'You orchestrate.',
      );
      final scope = resolveLaunchProfileScope(
        workspaceId: 'workspace-1',
        teamId: 'team-a',
        appSessionId: 'session-1',
        cliTeamName: 'session-1',
        memberId: 'team-lead',
      );

      final contribution = await materializePrompt(
        const ClaudePromptCapability(),
        PromptMaterializeContext(
          paths: service,
          scope: scope,
          member: member,
          forceTeamLeadDelegateMode: true,
          mixed: true,
        ),
        document: await _document(
          member: member,
          cli: const AgentId('claude'),
          forceTeamLeadDelegateMode: true,
          mixed: true,
        ),
      );
      final written = await fs.readString(
        contribution.environment[MemberRoleProvision
            .appendSystemPromptFileEnvKey]!,
      );

      final specs = await const ClaudePromptCapability().provide(
        PromptProviderContext(
          cli: const AgentId('claude'),
          member: member,
          forceTeamLeadDelegateMode: true,
          mixed: true,
        ),
      );
      expect(written, contains('Team leader (mixed cross-CLI bus)'));
      expect(specs.single.content.trim(), written!.trim());
    },
  );

  test('ClaudePromptCapability writes role.md and returns env', () async {
    final base = await Directory.systemTemp.createTemp('claude_prompt_');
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

    final contribution = await materializePrompt(
      const ClaudePromptCapability(),
      PromptMaterializeContext(paths: service, scope: scope, member: member),
      document: await _document(member: member, cli: const AgentId('claude')),
    );

    expect(contribution.written, isTrue);
    expect(
      contribution.environment.keys,
      contains(MemberRoleProvision.appendSystemPromptFileEnvKey),
    );
    final path = contribution
        .environment[MemberRoleProvision.appendSystemPromptFileEnvKey]!;
    expect(await fs.stat(path), isNotNull);
    expect(await fs.readString(path), contains('You are the reviewer.'));
  });

  test('ClaudePromptCapability skips without scope', () async {
    const member = TeamMemberConfig(
      id: 'm1',
      name: 'Member',
      model: 'test',
      responsibilities: 'You are the reviewer.',
    );
    final contribution = await materializePrompt(
      const ClaudePromptCapability(),
      const PromptMaterializeContext(member: member),
      document: PromptDocument.empty(),
    );
    expect(contribution.written, isFalse);
    expect(contribution.environment, isEmpty);
  });
}

Future<PromptDocument> _document({
  required TeamMemberConfig member,
  required AgentId cli,
  bool forceTeamLeadDelegateMode = false,
  bool mixed = false,
}) async {
  return (await PromptAssembler().assemble(
    context: PromptProviderContext(
      cli: cli,
      member: member,
      forceTeamLeadDelegateMode: forceTeamLeadDelegateMode,
      mixed: mixed,
    ),
    providers: [const ClaudePromptCapability()],
  )).document;
}
