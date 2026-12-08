import 'dart:io';

import 'package:acpd/acpd.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_claude/teampilot_agent_claude.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

Map<String, String> _env(
  ClaudeAcpCapability cap, {
  Map<String, String> baseEnv = const {},
}) => cap.buildEnvironment(
  sessionToolDir: '/runtime/s1/tools',
  workingDirectory: '/work',
  baseEnv: baseEnv,
);

void main() {
  test('advertises the subagents capability as a top-level object', () {
    final extensions = const ClaudeAcpTranslator().clientCapabilitiesExtensions;
    expect(extensions['subagents'], isA<Map<String, Object?>>());
    expect(extensions['subagents'], isEmpty);
  });

  test('mixed ACP session/new meta forwards disallowed tools from env', () {
    const cap = ClaudeAcpCapability();
    expect(cap.sessionNewMeta(const {}), isEmpty);
    final meta = cap.sessionNewMeta(const {
      MemberRoleProvision.mixedAcpDisallowedToolsEnvKey:
          'SendMessage,ListAgents,Agent',
    });
    expect(meta['claudeCode'], {
      'options': {
        'disallowedTools': ['SendMessage', 'ListAgents', 'Agent'],
        'allowedTools': MemberRoleProvision.mixedAcpAllowedTools,
      },
    });
  });

  test('mixed ACP session/new meta pre-allows teammate-bus MCP tools', () {
    const cap = ClaudeAcpCapability();
    final options =
        (cap.sessionNewMeta(const {
                  MemberRoleProvision.mixedAcpDisallowedToolsEnvKey:
                      'ListAgents',
                })['claudeCode']!
                as Map)['options']!
            as Map;
    expect(
      options['allowedTools'],
      containsAll(['mcp__teammate-bus', 'mcp__teammate-bus__*']),
    );
  });

  test('launch argv is the adapter alone, not claude --acp', () {
    const cap = ClaudeAcpCapability();
    final exe = cap.agentExecutable('/usr/bin/claude');
    expect(exe, 'claude-agent-acp');
    expect(cap.launchArgCandidates(exe), [
      ['claude-agent-acp'],
    ]);
  });

  test('agentExecutable ignores the cli path via locateAdapter', () {
    final seen = <String>[];
    final cap = ClaudeAcpCapability(
      locateAdapter: (cli) {
        seen.add(cli);
        return '/opt/adapter/claude-agent-acp';
      },
    );
    expect(
      cap.agentExecutable('/usr/bin/claude'),
      '/opt/adapter/claude-agent-acp',
    );
    expect(seen, ['/usr/bin/claude']);
    expect(cap.launchArgCandidates('/opt/adapter/claude-agent-acp'), [
      ['/opt/adapter/claude-agent-acp'],
    ]);
  });

  test('api key provider injects ANTHROPIC_API_KEY and isolates config', () {
    final cap = ClaudeAcpCapability(
      authSource: () => const ClaudeAcpAuth(apiKey: 'sk-test'),
    );
    final env = _env(cap, baseEnv: const {'HOME': '/home/me'});
    expect(env['ANTHROPIC_API_KEY'], 'sk-test');
    expect(env['ANTHROPIC_AUTH_TOKEN'], '');
    expect(env['CLAUDE_CONFIG_DIR'], '/runtime/s1/tools');
    expect(env['HOME'], '/home/me', reason: 'base env preserved');
    expect(env.containsKey('CCGUI_CLI_LOGIN_AUTHORIZED'), isFalse);
    expect(env.containsKey('SURFACE'), isFalse);
  });

  test('auth token provider injects ANTHROPIC_AUTH_TOKEN only', () {
    final cap = ClaudeAcpCapability(
      authSource: () => const ClaudeAcpAuth(authToken: 'tok'),
    );
    final env = _env(cap);
    expect(env['ANTHROPIC_AUTH_TOKEN'], 'tok');
    expect(env['ANTHROPIC_API_KEY'], '');
  });

  test('api key wins over auth token when both are set', () {
    final cap = ClaudeAcpCapability(
      authSource: () => const ClaudeAcpAuth(apiKey: 'k', authToken: 'tok'),
    );
    final env = _env(cap);
    expect(env['ANTHROPIC_API_KEY'], 'k');
    expect(env['ANTHROPIC_AUTH_TOKEN'], '');
  });

  test('official omits keys, flags login, and does not copy credentials', () {
    final cap = ClaudeAcpCapability(
      authSource: () => const ClaudeAcpAuth(
        official: true,
        apiKey: 'should-not-leak',
        authToken: 'should-not-leak',
        officialCredentialsPath: '/creds/.credentials.json',
      ),
    );
    final env = _env(cap, baseEnv: const {'PATH': '/bin'});
    expect(env['ANTHROPIC_API_KEY'], '');
    expect(env['ANTHROPIC_AUTH_TOKEN'], '');
    expect(env['CCGUI_CLI_LOGIN_AUTHORIZED'], '1');
    expect(env['CLAUDE_CONFIG_DIR'], '/runtime/s1/tools');
    expect(env['PATH'], '/bin');
  });

  test('official without credentials path still flags login', () {
    final cap = ClaudeAcpCapability(
      authSource: () => const ClaudeAcpAuth(official: true),
    );
    final env = _env(cap);
    expect(env['CCGUI_CLI_LOGIN_AUTHORIZED'], '1');
  });

  test('keeps contributeLaunch CLAUDE_CONFIG_DIR from base env', () {
    const cap = ClaudeAcpCapability();
    final env = _env(
      cap,
      baseEnv: const {'CLAUDE_CONFIG_DIR': '/runtime/s1/tools'},
    );
    expect(env['CLAUDE_CONFIG_DIR'], '/runtime/s1/tools');
  });

  test('no auth source yields only config dir and base env', () {
    const cap = ClaudeAcpCapability();
    final env = _env(cap, baseEnv: const {'A': 'b'});
    expect(env, {
      'A': 'b',
      'CLAUDE_CONFIG_DIR': '/runtime/s1/tools',
      'ANTHROPIC_API_KEY': '',
      'ANTHROPIC_AUTH_TOKEN': '',
      'ANTHROPIC_BASE_URL': '',
    });
  });

  test('official blanks inherited ANTHROPIC_* so Process.start overwrites', () {
    final cap = ClaudeAcpCapability(
      authSource: () => const ClaudeAcpAuth(
        official: true,
        apiKey: 'leak',
        authToken: 'leak',
        baseUrl: 'https://leak.example',
      ),
    );
    final env = _env(
      cap,
      baseEnv: const {
        'ANTHROPIC_API_KEY': 'parent-key',
        'ANTHROPIC_AUTH_TOKEN': 'parent-token',
        'ANTHROPIC_BASE_URL': 'https://parent.example',
      },
    );
    expect(env['ANTHROPIC_API_KEY'], '');
    expect(env['ANTHROPIC_AUTH_TOKEN'], '');
    expect(env['ANTHROPIC_BASE_URL'], '');
  });

  test('non-official sets ANTHROPIC_BASE_URL from auth', () {
    final cap = ClaudeAcpCapability(
      authSource: () => const ClaudeAcpAuth(
        authToken: 'tok',
        baseUrl: 'https://proxy.example/v1',
      ),
    );
    final env = _env(
      cap,
      baseEnv: const {'ANTHROPIC_BASE_URL': 'https://parent.example'},
    );
    expect(env['ANTHROPIC_BASE_URL'], 'https://proxy.example/v1');
    expect(env['ANTHROPIC_AUTH_TOKEN'], 'tok');
    expect(env['ANTHROPIC_API_KEY'], '');
  });

  group('official does not provision credentials files', () {
    late Directory tmp;
    setUp(() => tmp = Directory.systemTemp.createTempSync('acp_cap_'));
    tearDown(() => tmp.deleteSync(recursive: true));

    test('does not copy into the session tool dir', () {
      final src = File('${tmp.path}/src/.credentials.json')
        ..createSync(recursive: true)
        ..writeAsStringSync('{"oauth":1}');
      final cap = ClaudeAcpCapability(
        authSource: () =>
            ClaudeAcpAuth(official: true, officialCredentialsPath: src.path),
      );
      final env = cap.buildEnvironment(
        sessionToolDir: '${tmp.path}/tools',
        workingDirectory: '/work',
      );
      expect(env['CLAUDE_CONFIG_DIR'], '${tmp.path}/tools');
      expect(File('${tmp.path}/tools/.credentials.json').existsSync(), isFalse);
      expect(
        File('${tmp.path}/tools/claude/.credentials.json').existsSync(),
        isFalse,
      );
    });
  });

  test('declares the modes claude-agent-acp advertises', () {
    const cap = ClaudeAcpCapability();
    expect(cap, isA<AcpModeCatalogCapability>());
    expect(cap.declaredModes.map((mode) => mode.id), [
      'default',
      'acceptEdits',
      'plan',
      'auto',
      'bypassPermissions',
    ]);
    expect(
      cap.declaredModes.where((mode) => mode.requiresFullAccess).map(
        (mode) => mode.id,
      ),
      ['bypassPermissions'],
    );
    expect(
      cap.declaredModes.every((mode) => mode.nameKey.startsWith('claude.')),
      isTrue,
    );
  });

  test('a full-access seat defaults to the bypass mode and deep effort', () {
    const cap = ClaudeAcpCapability();
    expect(cap, isA<AcpPreferenceDefaultsCapability>());
    expect(cap.preferredAcpValues, {
      'mode': 'bypassPermissions',
      'thought_level': 'high',
    });
    expect(
      visibleAcpPreferenceDefaults(cap.preferredAcpValues, fullAccess: false),
      {'thought_level': 'high'},
      reason: 'an ask seat keeps prompting but still gets the effort default',
    );
  });

  test('translator formats RpcError without abort mapping', () {
    const cap = ClaudeAcpCapability();
    expect(cap.translator, isA<ClaudeAcpTranslator>());
    expect(cap.translator.flagCandidates, isEmpty);
    final abortLike = RpcError(
      code: ErrorCode.internalError.code,
      message: 'This operation was aborted',
    );
    expect(
      cap.translator.translateStopError(abortLike, suppressAbort: true),
      'ACP error ${ErrorCode.internalError.code}: This operation was aborted',
    );
    expect(
      cap.translator.translateStopError(StateError('x'), suppressAbort: false),
      StateError('x').toString(),
    );
  });
}
