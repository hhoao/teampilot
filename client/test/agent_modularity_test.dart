import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const _builtInAgentIds = {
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
};

const _compositionRoots = {
  'lib/app/app_shell.dart',
  'lib/app/bootstrap/cli_bootstrap_wiring.dart',
  'lib/app/bootstrap/managed_provider_control_plane.dart',
  'lib/app/bootstrap/session_usage_wiring.dart',
  'lib/services/cursor_usage/cursor_usage_event_source.dart',
  'lib/services/host/agent_execution_host_services.dart',
  'lib/services/host/app_host_capabilities.dart',
  'lib/services/team_hub/builtin_team_templates.dart',
};

void main() {
  test('app layers resolve built-in agents through capabilities', () {
    final violations = <String>[];
    final identityLiteral = RegExp('''AgentId\\(\\s*['"]([^'"]+)['"]\\s*\\)''');

    for (final file
        in Directory('lib')
            .listSync(recursive: true)
            .whereType<File>()
            .where((file) => file.path.endsWith('.dart'))) {
      final path = file.path.replaceFirst('${Directory.current.path}/', '');
      if (path.endsWith('.g.dart')) continue;
      final source = file.readAsStringSync();
      for (final match in identityLiteral.allMatches(source)) {
        if (_builtInAgentIds.contains(match.group(1)) &&
            !_compositionRoots.contains(path)) {
          final line =
              '\n'.allMatches(source.substring(0, match.start)).length + 1;
          violations.add('$path:$line ${match.group(0)}');
        }
      }
      if (RegExp(
        r"package:teampilot_agent_(?:antigravity|claude|codebuddy|codex|cursor|flashskyai|gemini|grok|opencode|qoder|qoder_cn)/",
      ).hasMatch(source)) {
        violations.add('$path imports a concrete agent package');
      }
    }

    expect(violations, isEmpty, reason: violations.join('\n'));
  });

  test('app localization resolves agent messages without namespace branches', () {
    final violations = <String>[];
    final namespacePattern = RegExp(
      r'l10n\s*\.\s*(?:antigravity|claude|codebuddy|codex|cursor|flashskyai|gemini|grok|opencode|qoder|qoderCn)\s*\.',
    );
    final qualifiedKeyPattern = RegExp(
      '''['"](?:antigravity|claude|codebuddy|codex|cursor|flashskyai|gemini|grok|opencode|qoder)\\.[A-Z][A-Za-z]''',
    );

    for (final file
        in Directory('lib')
            .listSync(recursive: true)
            .whereType<File>()
            .where((file) => file.path.endsWith('.dart'))) {
      if (file.path.endsWith('.g.dart')) continue;
      final path = file.path.replaceFirst('${Directory.current.path}/', '');
      final source = file.readAsStringSync();
      for (final pattern in [namespacePattern, qualifiedKeyPattern]) {
        for (final match in pattern.allMatches(source)) {
          final line =
              '\n'.allMatches(source.substring(0, match.start)).length + 1;
          violations.add('$path:$line ${match.group(0)}');
        }
      }
    }

    expect(violations, isEmpty, reason: violations.join('\n'));
  });

  test('shared provider assets do not own agent-specific copy', () {
    for (final locale in ['en', 'zh']) {
      final provider =
          jsonDecode(
                File(
                  'lib/i18n/appProvider_$locale.i18n.json',
                ).readAsStringSync(),
              )
              as Map<String, dynamic>;
      final forbidden = provider.keys.where(
        (key) =>
            key.startsWith('tool') ||
            key.startsWith('claude') ||
            key.startsWith('opencode'),
      );
      expect(forbidden, isEmpty, reason: forbidden.join(', '));

      final opencode =
          jsonDecode(
                File('lib/i18n/opencode_$locale.i18n.json').readAsStringSync(),
              )
              as Map<String, dynamic>;
      expect(
        opencode.keys.where((key) => key.startsWith('permission')),
        isEmpty,
      );
    }
  });
}
