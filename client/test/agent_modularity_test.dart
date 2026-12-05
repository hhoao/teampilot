import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// Repo-relative, POSIX-spelled path for the scanner comparisons below.
String _relativePath(File file) => p.relative(file.path).replaceAll(r'\', '/');

const _builtInAgentIds = {
  'antigravity',
  'claude',
  'codebuddy',
  'copilot',
  'codex',
  'cursor',
  'doubao',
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
  'lib/services/host/agent_execution_host_services.dart',
  'lib/services/host/app_host_capabilities.dart',
  'lib/services/team_hub/builtin_team_templates.dart',
};

const _concreteDependencyRoots = {'lib/app/', 'lib/services/host/'};

bool _allowsConcreteAgentDependencies(String path) =>
    _concreteDependencyRoots.any(path.startsWith);

bool _ownsCatalogSingleton(String path) =>
    path == 'lib/main.dart' ||
    path.startsWith('lib/app/') ||
    path.startsWith('lib/services/host/');

void main() {
  test('app layers resolve built-in agents through capabilities', () {
    final violations = <String>[];
    final identityLiteral = RegExp('''AgentId\\(\\s*['"]([^'"]+)['"]\\s*\\)''');

    for (final file
        in Directory('lib')
            .listSync(recursive: true)
            .whereType<File>()
            .where((file) => file.path.endsWith('.dart'))) {
      final path = _relativePath(file);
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
        r"package:teampilot_agent_(?:antigravity|claude|codebuddy|codex|copilot|cursor|doubao|flashskyai|gemini|grok|opencode|qoder|qoder_cn)/",
      ).hasMatch(source)) {
        violations.add('$path imports a concrete agent package');
      }
      if (source.contains('package:teampilot_agents_bundle/') &&
          !_allowsConcreteAgentDependencies(path)) {
        violations.add('$path imports the concrete agent bundle');
      }
      if (!_allowsConcreteAgentDependencies(path) &&
          (source.contains(
                'services/host/app_provider_repository_factory.dart',
              ) ||
              source.contains('services/host/provider_usage/') ||
              source.contains(
                'services/host/claude_code_mcp_oauth_policy.dart',
              ))) {
        violations.add('$path imports a concrete host assembly');
      }
    }

    expect(violations, isEmpty, reason: violations.join('\n'));
  });

  test('generic features do not embed built-in runtime identity branches', () {
    final violations = <String>[];
    final agentIds = _builtInAgentIds.join('|');
    final identityComparison = RegExp(
      '''\\b(?:tool|cli|agentId)\\s*==\\s*['"](?:$agentIds)['"]''',
    );
    final identityCase = RegExp('''\\bcase\\s+['"](?:$agentIds)['"]''');
    final provisionWarning = RegExp(
      '''['"](?:$agentIds)_(?:credentials|provider)_missing['"]''',
    );
    final brandedRuntimePath = RegExp(
      '''(?:appToolRoot|identityToolDir|workspaceRuntimeToolDir|sessionRuntimeToolDir)\\(\\s*[^\\n]*['"](?:$agentIds)['"]''',
    );
    const forbiddenTokens = [
      'McpOAuthFlow.claudeAppConfigDir',
      'claude.ai/oauth/claude-code-client-metadata',
      'flashskyaiExecutablePath',
      'codexProviderDir',
      'globalClaudeCredentialPath',
      'usesClaudeRoster',
      'NativeClaudeRoster',
      'claudeRosterWorking',
      'claudeConfigDir:',
      "'/c', 'start', 'FlashskyAI'",
      '_credentials_missing',
      "contains('not logged in')",
      "contains('authentication required')",
    ];

    for (final file
        in Directory('lib')
            .listSync(recursive: true)
            .whereType<File>()
            .where((file) => file.path.endsWith('.dart'))) {
      final path = _relativePath(file);
      if (path.endsWith('.g.dart') || _allowsConcreteAgentDependencies(path)) {
        continue;
      }
      final source = file.readAsStringSync();
      for (final pattern in [
        identityComparison,
        identityCase,
        provisionWarning,
        brandedRuntimePath,
      ]) {
        for (final match in pattern.allMatches(source)) {
          final line =
              '\n'.allMatches(source.substring(0, match.start)).length + 1;
          violations.add('$path:$line ${match.group(0)}');
        }
      }
      for (final token in forbiddenTokens) {
        if (source.contains(token)) violations.add('$path contains $token');
      }
    }

    expect(violations, isEmpty, reason: violations.join('\n'));
  });

  test('feature code receives the catalog from its owner', () {
    final violations = <String>[];

    for (final file
        in Directory('lib')
            .listSync(recursive: true)
            .whereType<File>()
            .where((file) => file.path.endsWith('.dart'))) {
      final path = _relativePath(file);
      if (path.endsWith('.g.dart') || _ownsCatalogSingleton(path)) continue;
      final source = file.readAsStringSync();
      if (source.contains('AgentCatalog.instance') ||
          source.contains(
            'package:teampilot/services/host/agent_catalog.dart',
          ) ||
          source.contains('services/host/agent_catalog.dart')) {
        violations.add(path);
      }
    }

    expect(
      violations,
      isEmpty,
      reason:
          'Inject AgentCapabilityCatalog from app/host composition roots; '
          'feature services and widgets must not read the global catalog.',
    );
  });

  test('app localization resolves agent messages without namespace branches', () {
    final violations = <String>[];
    final namespacePattern = RegExp(
      r'l10n\s*\.\s*(?:antigravity|claude|codebuddy|codex|copilot|cursor|doubao|flashskyai|gemini|grok|opencode|qoder|qoderCn)\s*\.',
    );
    final qualifiedKeyPattern = RegExp(
      '''['"](?:antigravity|claude|codebuddy|codex|copilot|cursor|doubao|flashskyai|gemini|grok|opencode|qoder)\\.[A-Z][A-Za-z]''',
    );

    for (final file
        in Directory('lib')
            .listSync(recursive: true)
            .whereType<File>()
            .where((file) => file.path.endsWith('.dart'))) {
      if (file.path.endsWith('.g.dart')) continue;
      final path = _relativePath(file);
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

  test('shared feature translations stay agent-neutral', () {
    final agentName = RegExp(
      r'\b(?:antigravity|claude|codebuddy|codex|copilot|cursor|doubao|flashskyai|gemini|grok|opencode|qoder)\b',
      caseSensitive: false,
    );
    final violations = <String>[];

    for (final file in Directory('lib/i18n').listSync().whereType<File>().where(
      (file) => file.path.endsWith('.json'),
    )) {
      final source = file.readAsStringSync();
      for (final match in agentName.allMatches(source)) {
        final line =
            '\n'.allMatches(source.substring(0, match.start)).length + 1;
        violations.add('${file.path}:$line ${match.group(0)}');
      }
    }

    expect(violations, isEmpty, reason: violations.join('\n'));
  });

  test('agent translation sources are package-owned without templates', () {
    for (final locale in ['en', 'zh']) {
      expect(
        File(
          'packages/teampilot-agent-api/assets/i18n/'
          'templates_$locale.i18n.json',
        ).existsSync(),
        isFalse,
        reason: 'shared feature copy must live in lib/i18n',
      );
    }
    final manifests = Directory('packages/teampilot-agents')
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) => p.basename(file.path) == 'templates.json');
    expect(
      manifests,
      isEmpty,
      reason: 'agent translation templates.json manifests are not allowed',
    );

    for (final id in _builtInAgentIds) {
      final namespace = id == 'qoder-cn' ? 'qoder' : id;
      for (final locale in ['en', 'zh']) {
        final filename = '${namespace}_$locale.i18n.json';
        expect(
          File('lib/i18n/$filename').existsSync(),
          isFalse,
          reason: '$filename must not remain in the app i18n directory',
        );
        expect(
          File(
            'packages/teampilot-agents/teampilot-agent-$namespace/'
            'assets/i18n/$filename',
          ).existsSync(),
          isTrue,
          reason: '$filename is missing from its agent package',
        );
      }
    }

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
                File(
                  'packages/teampilot-agents/teampilot-agent-opencode/'
                  'assets/i18n/opencode_$locale.i18n.json',
                ).readAsStringSync(),
              )
              as Map<String, dynamic>;
      expect(
        opencode.keys.where((key) => key.startsWith('permission')),
        isEmpty,
      );
    }
  });
}
