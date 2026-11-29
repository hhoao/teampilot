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
    'CursorPromptCapability provides the member role contribution',
    () async {
      const member = TeamMemberConfig(
        id: 'm1',
        name: 'Member',
        model: 'test',
        responsibilities: 'You are the reviewer.',
      );
      final specs = await const CursorPromptCapability().provide(
        PromptProviderContext(cli: const AgentId('cursor'), member: member),
      );

      expect(specs, isNotEmpty);
      expect(specs.first.id, 'cursor-member-role');
      expect(specs.first.title, 'Member role');
      expect(specs.first.scope, PromptScope.member);
      expect(specs.first.content, contains('You are the reviewer.'));
    },
  );

  test('CursorPromptCapability writes role.mdc with frontmatter', () async {
    final base = await Directory.systemTemp.createTemp('cursor_prompt_');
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
    final memberHome = Directory('${base.path}/fake-home')..createSync();
    const member = TeamMemberConfig(
      id: 'm1',
      name: 'Member',
      model: 'test',
      responsibilities: 'You are the reviewer.',
    );

    final contribution = await materializePrompt(
      const CursorPromptCapability(),
      PromptMaterializeContext(
        paths: service,
        member: member,
        memberHome: memberHome.path,
        mixed: true,
        pushDelivery: true,
      ),
      document: await _document(member, mixed: true, pushDelivery: true),
    );

    expect(contribution.written, isTrue);
    expect(contribution.environment, isEmpty);
    final rolePath = '${memberHome.path}/.cursor/rules/role.mdc';
    expect(await fs.stat(rolePath), isNotNull);
    final content = await fs.readString(rolePath);
    expect(content, contains('alwaysApply: true'));
    expect(content, contains('You are the reviewer.'));
  });

  test('CursorPromptCapability skips without memberHome', () async {
    const member = TeamMemberConfig(id: 'm1', name: 'Member', model: 'test');
    final contribution = await materializePrompt(
      const CursorPromptCapability(),
      const PromptMaterializeContext(member: member),
      document: PromptDocument.empty(),
    );
    expect(contribution.written, isFalse);
  });
}

Future<PromptDocument> _document(
  TeamMemberConfig member, {
  bool mixed = false,
  bool pushDelivery = false,
}) async {
  return (await PromptAssembler().assemble(
    context: PromptProviderContext(
      cli: const AgentId('cursor'),
      member: member,
      mixed: mixed,
      pushDelivery: pushDelivery,
    ),
    providers: [const CursorPromptCapability()],
  )).document;
}
