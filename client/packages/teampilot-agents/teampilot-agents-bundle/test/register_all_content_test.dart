import 'dart:io';

import 'package:test/test.dart';

const _builtInIds = [
  'antigravity',
  'claude',
  'codebuddy',
  'codex',
  'cursor',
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
  'cursor': 'CursorAgentDefinition',
  'flashskyai': 'FlashskyaiAgentDefinition',
  'gemini': 'GeminiAgentDefinition',
  'grok': 'GrokAgentDefinition',
  'opencode': 'OpencodeAgentDefinition',
  'qoder': 'QoderAgentDefinition',
  'qoder-cn': 'QodercnAgentDefinition',
};

void main() {
  // Static source assertion: no AgentContext / no import of the generated
  // library. This proves the builder emitted every built-in identity.
  final generated = File('lib/register_all.g.dart').readAsStringSync();
  final registerLines = generated
      .split('\n')
      .where((line) => line.contains('registry.register('))
      .toList();

  test('registerAllAgents registers all 11 built-in identities (static)', () {
    expect(
      registerLines.length,
      11,
      reason: 'expected exactly 11 registry.register( lines',
    );
    expect(
      generated,
      contains("registry.defaultId = const common.AgentId('claude');"),
    );
    for (final id in _builtInIds) {
      // The generated file carries no literal id tokens (only the claude
      // defaultId). Each identity appears as its barrel import plus its
      // definition class in a register() line; qoder-cn is normalized to
      // qoder_cn in the package name.
      final package = 'teampilot_agent_${id.replaceAll('-', '_')}';
      expect(
        generated,
        contains("import 'package:$package/"),
        reason: '$id barrel import missing from generated file',
      );
      final className = _expectedClasses[id]!;
      expect(
        registerLines.any((line) => line.contains('$className(context)')),
        isTrue,
        reason: '$id ($className) is not registered',
      );
    }
  });

  test('builtInAgentIds lists every registered identity in id order', () {
    // The const list is the pre-bootstrap enumeration source; it must stay in
    // lockstep with the register() calls above.
    final idLines = generated
        .split('\n')
        .where((line) => line.trimLeft().startsWith("common.AgentId('"))
        .toList();
    final ids = [
      for (final line in idLines)
        RegExp(r"common\.AgentId\('([^']+)'\)").firstMatch(line)!.group(1)!,
    ];
    expect(ids, _builtInIds);
    expect(registerLines.length, ids.length);
  });
}
