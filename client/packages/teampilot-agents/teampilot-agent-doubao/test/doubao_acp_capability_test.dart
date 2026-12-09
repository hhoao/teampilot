import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_doubao/teampilot_agent_doubao.dart';

void main() {
  test('declares localized labels for the adapter modes', () {
    const cap = DoubaoAcpCapability();
    expect(cap, isA<AcpModeCatalogCapability>());
    expect(cap.declaredModes.map((mode) => mode.id), [
      'ask_risky',
      'ask_always',
      'always_allow',
    ]);
    expect(
      cap.declaredModes.every((mode) => mode.nameKey.startsWith('doubao.')),
      isTrue,
    );
    // The mode table owns the fresh-seat default too: the full-access entry
    // starts there and the ask policy never pre-applies it.
    expect(cap, isA<AcpPreferenceDefaultsCapability>());
    expect(cap.preferredAcpValues, {'mode': 'always_allow'});
    expect(
      cap.declaredModes
          .firstWhere((mode) => mode.id == 'always_allow')
          .requiresFullAccess,
      isTrue,
    );
  });

  test('launch args are the adapter executable alone', () {
    const cap = DoubaoAcpCapability();
    expect(cap.launchArgCandidates('/usr/bin/doubao-acp'), [
      ['/usr/bin/doubao-acp'],
    ]);
    expect(cap.agentExecutable('/usr/bin/doubao'), 'doubao-acp');
    expect(
      DoubaoAcpCapability(
        locateAdapter: (cli) => '/opt/$cli-acp',
      ).agentExecutable('doubao'),
      '/opt/doubao-acp',
    );
  });

  test('buildEnvironment maps the launch CLI and approval', () {
    const cap = DoubaoAcpCapability();
    final env = cap.buildEnvironment(
      sessionToolDir: '/runtime/s1',
      workingDirectory: '/work',
      baseEnv: const {
        'HOME': '/home/me',
        'TEAMILOT_CLI_EXECUTABLE': '/opt/doubao',
        'TEAMILOT_ACP_APPROVAL': 'full_access',
      },
    );
    expect(env['HOME'], '/home/me');
    expect(env['DOUBAO_SESSION_DIR'], '/runtime/s1');
    expect(env['DOUBAO_BIN'], '/opt/doubao');
    expect(env['DOUBAO_PERMISSION_MODE'], 'always_allow');
  });

  test('an explicit permission mode wins over the approval chip', () {
    const cap = DoubaoAcpCapability();
    final env = cap.buildEnvironment(
      sessionToolDir: '/runtime/s1',
      workingDirectory: '/work',
      baseEnv: const {
        'DOUBAO_PERMISSION_MODE': 'ask_always',
        'TEAMILOT_ACP_APPROVAL': 'full_access',
      },
    );
    expect(env['DOUBAO_PERMISSION_MODE'], 'ask_always');
  });

  test('ask and a missing approval stay on ask_risky', () {
    expect(permissionModeForApproval('ask'), 'ask_risky');
    expect(permissionModeForApproval(null), 'ask_risky');
    expect(permissionModeForApproval('cliDefault'), 'ask_risky');
    expect(permissionModeForApproval('never'), 'always_allow');
    expect(permissionModeForApproval('autoApprove'), 'always_allow');
  });

  test('auth, load, and mcp flags match the adapter', () {
    const cap = DoubaoAcpCapability();
    expect(cap.authenticateMethodId, 'doubao-login');
    expect(cap.forwardSessionNewMcpServers, isFalse);
    expect(cap.supportsInPlaceSessionLoad, isTrue);
    expect(cap.agentStatusEnvironment, isEmpty);
    expect(cap.sessionNewMeta(const {}), isEmpty);
    expect(cap.translator, isA<DoubaoAcpTranslator>());
    expect(cap.translator.flagCandidates, isEmpty);
  });

  test('declares the shared service Resource Manager can stop', () {
    const cap = DoubaoAcpCapability();
    expect(cap.hostedTerminalResources, [doubaoSharedTerminalResource]);
    expect(doubaoSharedTerminalResource.arguments, ['--service-start']);
    expect(doubaoSharedTerminalResource.stopArguments, ['--service-stop']);
    expect(doubaoSharedTerminalResource.statusArguments, ['--service-status']);
    expect(parseDoubaoServicePid('服务任务状态：已开启（运行中）\n服务任务进程号：2275948'), 2275948);
    expect(parseDoubaoServicePid('service is not running'), isNull);
  });
}
