import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const _builtInIds = [
  'antigravity',
  'claude',
  'codebuddy',
  'codex',
  'copilot',
  'cursor',
  'doubao',
  'flashskyai',
  'gemini',
  'grok',
  'opencode',
  'qoder',
  'qoder-cn',
];

const _expectedClasses = {
  'antigravity': 'AntigravityAgentDefinition',
  'claude': 'ClaudeAgentDefinition',
  'codebuddy': 'CodebuddyAgentDefinition',
  'codex': 'CodexAgentDefinition',
  'copilot': 'CopilotAgentDefinition',
  'cursor': 'CursorAgentDefinition',
  'doubao': 'DoubaoAgentDefinition',
  'flashskyai': 'FlashskyaiAgentDefinition',
  'gemini': 'GeminiAgentDefinition',
  'grok': 'GrokAgentDefinition',
  'opencode': 'OpencodeAgentDefinition',
  'qoder': 'QoderAgentDefinition',
  'qoder-cn': 'QodercnAgentDefinition',
};

void main() {
  final bundleDir = Directory.current.path.endsWith('teampilot-agents-bundle')
      ? Directory.current
      : Directory('packages/teampilot-agents/teampilot-agents-bundle');
  final generated = File(
    '${bundleDir.path}/lib/register_all.g.dart',
  ).readAsStringSync();
  final definitionLines = generated
      .split('\n')
      .where((line) => line.contains('(context),'))
      .toList();

  test('generated output separates imports from declarations', () {
    expect(
      generated,
      contains('\n\nconst common.AgentId builtInDefaultAgentId'),
    );
  });

  test('createAgentDefinitions emits all 13 built-in definitions', () {
    expect(
      generated,
      contains('List<api.AgentDefinition> createAgentDefinitions('),
    );
    expect(definitionLines, hasLength(13));
    expect(
      generated,
      contains(
        "const common.AgentId builtInDefaultAgentId = common.AgentId('claude');",
      ),
    );
    expect(generated, isNot(contains('registry.register(')));

    for (final id in _builtInIds) {
      final package = 'teampilot_agent_${id.replaceAll('-', '_')}';
      expect(
        generated,
        contains("import 'package:$package/"),
        reason: '$id barrel import missing from generated file',
      );
      final className = _expectedClasses[id]!;
      expect(
        definitionLines.any((line) => line.contains('$className(context)')),
        isTrue,
        reason: '$id ($className) is missing',
      );
    }
  });

  test('builtInAgentIds lists every definition identity in id order', () {
    final idLines = generated
        .split('\n')
        .where((line) => line.trimLeft().startsWith("common.AgentId('"))
        .toList();
    final ids = [
      for (final line in idLines)
        RegExp(r"common\.AgentId\('([^']+)'\)").firstMatch(line)!.group(1)!,
    ];

    expect(ids, _builtInIds);
    expect(definitionLines.length, ids.length);
  });
}
