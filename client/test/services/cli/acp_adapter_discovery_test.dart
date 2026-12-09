import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/cli/acp_adapter_discovery.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import '../../support/test_agent_catalog.dart';

void main() {
  setUp(() => AgentCatalog.instance.configureForTestWithNoopPorts());

  test('locateLocal returns only absolute Claude/Codex adapter hits', () async {
    final discovery = AcpAdapterDiscovery(registry: AgentCatalog.instance);
    final located = await discovery.locateLocal(
      environment: const {'PATH': '/opt/bin', 'HOME': '/home/u'},
      fileExists: (p) => p == '/opt/bin/claude-agent-acp',
      isWindows: false,
    );
    expect(located[const AgentId('claude')], '/opt/bin/claude-agent-acp');
    expect(located.containsKey(const AgentId('codex')), isFalse);
    expect(located.containsKey(const AgentId('cursor')), isFalse);
  });

  test('locateLocal prefers a managed adapter installed path', () async {
    final registry = TestAgentCatalog()
      ..registerCapabilities(const AgentId('antigravity'), [
        ...const AntigravityCliTool().capabilities,
        AntigravityAcpSettings(
          installer: const _FakeAdapterInstaller(
            installedPath: '/data/toolchain/antigravity-acp/agy_acp_server.par',
          ),
        ),
      ]);
    final discovery = AcpAdapterDiscovery(registry: registry);
    final located = await discovery.locateLocal(
      environment: const {'PATH': '/opt/bin', 'HOME': '/home/u'},
      // PATH lookup succeeds too; the managed install must still win.
      fileExists: (p) => p == '/opt/bin/agy_acp_server.par',
      isWindows: false,
    );
    expect(
      located[const AgentId('antigravity')],
      '/data/toolchain/antigravity-acp/agy_acp_server.par',
    );
  });

  test('locateRemote maps only separate-adapter CLIs via the probe', () async {
    final discovery = AcpAdapterDiscovery(registry: AgentCatalog.instance);
    final located = await discovery.locateRemote(
      run: (command) async {
        if (command.contains('claude-agent-acp')) {
          return const SshCommandResult(
            exitCode: 0,
            stdout: '/home/u/.local/bin/claude-agent-acp\n',
          );
        }
        return const SshCommandResult(exitCode: 1, stdout: '');
      },
    );

    expect(
      located[const AgentId('claude')],
      '/home/u/.local/bin/claude-agent-acp',
    );
    expect(located.containsKey(const AgentId('codex')), isFalse);
    expect(located.containsKey(const AgentId('cursor')), isFalse);
  });
}

class _FakeAdapterInstaller implements AcpAdapterInstaller {
  const _FakeAdapterInstaller({required this.installedPath});

  final String? installedPath;

  @override
  String get adapterJobTarget => 'adapter:fake';

  @override
  String get executableName => 'agy_acp_server.par';

  @override
  String get displayName => 'Fake adapter';

  @override
  bool get supportsInstaller => false;

  @override
  Future<String?> resolveInstalledPath() async => installedPath;

  @override
  LatestVersionSource get latestVersionSource =>
      const FixedLatestVersionSource('1.0.0');

  @override
  Future<String?> installedVersion() async => null;

  @override
  Future<CliInstallResult> install(CliInstallContext context) async =>
      const CliInstallResult(success: false, message: 'unused');
}
