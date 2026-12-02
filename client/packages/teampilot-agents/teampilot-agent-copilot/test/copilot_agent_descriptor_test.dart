import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_copilot/teampilot_agent_copilot.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

void main() {
  test('manifest is ACP and headless with no PTY fallback', () {
    const descriptor = CopilotAgentDescriptor();
    final manifest = descriptor.manifest;
    expect(descriptor.id, const AgentId('copilot'));
    expect(identical(manifest, descriptor.manifest), isTrue);
    expect(manifest.engineId, 'copilot');
    expect(manifest.flavorId, 'default');
    expect(manifest.ptyFallback, isFalse);
    expect(manifest.supportedProtocols, {
      AgentProtocol.acp,
      AgentProtocol.headless,
    });
    expect(manifest.supportedProtocols.contains(AgentProtocol.tui), isFalse);
    expect(manifest.supportedTransports, {
      ExecutionTransport.localPipe,
      ExecutionTransport.sshExec,
    });
    expect(manifest.compatibleLaunches, {
      ProtocolTransportPair(
        protocol: AgentProtocol.acp,
        transport: ExecutionTransport.localPipe,
      ),
      ProtocolTransportPair(
        protocol: AgentProtocol.acp,
        transport: ExecutionTransport.sshExec,
      ),
      ProtocolTransportPair(
        protocol: AgentProtocol.headless,
        transport: ExecutionTransport.localPipe,
      ),
    });
    expect(manifest.metadata.displayName, 'GitHub Copilot');
    expect(
      manifest.metadata.icon,
      'packages/teampilot_agent_copilot/assets/copilot.svg',
    );
    expect(manifest.metadata.iconKey, 'copilot');
    expect(manifest.metadata.usageCategory, 'cli');
    expect(manifest.metadata.usageColor, 0xFF1F2328);

    final policy = descriptor.createExecutablePolicy();
    expect(policy.defaultExecutableName, 'copilot');
    expect(policy.preferencesPathKey, 'copilot');
    expect(policy.labelKey, 'copilot.displayName');
  });

  test('package capabilities include ACP and exclude the provider', () {
    const tool = CopilotCliTool();
    expect(tool.id, const AgentId('copilot'));
    expect(tool.isLaunchSupported, isTrue);
    final types = tool.capabilities
        .map((capability) => capability.runtimeType)
        .toSet();
    expect(types, contains(CopilotAcpCapability));
    expect(types, contains(CopilotAcpUsageLog));
    expect(types, contains(CopilotHookWriter));
    expect(types, contains(AcpAskFullAccessCliLaunchSecurityCapability));
    expect(types, contains(DefaultSkillCapability));
    expect(types, isNot(contains(CopilotProviderCapability)));
    expect(types, isNot(contains(StaticHookImportCapability)));
  });

  test('legacy definition keeps the pty transport bit', () {
    final definition = CopilotAgentDefinition(
      AgentContext(
        ports: AgentPorts(
          storage: _Stub(),
          fileSystem: _Stub(),
          processRunner: _Stub(),
          modelCatalog: _Stub(),
          acpRuntime: _Stub(),
          hookRuntime: _Stub(),
          localization: _Stub(),
          logger: _Stub(),
        ),
      ),
    );
    expect(definition.id, const AgentId('copilot'));
    expect(definition.metadata.displayName, 'GitHub Copilot');
    expect(definition.metadata.transport, {'pty'});
    expect(definition.metadata.iconKey, 'copilot');
    expect(definition.metadata.usageColor, 0xFF1F2328);
    expect(definition.metadata.usageCategory, 'cli');
  });
}

final class _Stub
    implements
        AgentStorage,
        AgentFileSystem,
        AgentProcessRunner,
        AgentModelCatalog,
        AgentAcpRuntime,
        AgentHookRuntime,
        AgentLocalization,
        AgentLogger {
  @override
  void debug(String message, {Object? error, StackTrace? stackTrace}) {}

  @override
  String homeDirectory() => '/tmp';
  @override
  Map<String, Object?>? readJson(String path) => null;
  @override
  void writeJson(String path, Map<String, Object?> value) {}
  @override
  p.Context get pathContext => p.posix;
  @override
  PathAddressing get addressing => PathAddressing.posix;
  @override
  Future<AgentFileStat> stat(String path) async => _StubStat();
  @override
  Future<String?> readString(String path) async => null;
  @override
  Future<List<int>?> readBytes(String path) async => null;
  @override
  Future<List<int>?> readBytesRange(
    String path,
    int offset,
    int length,
  ) async => null;
  @override
  Future<List<AgentDirEntry>> listDir(String path) async => const [];
  @override
  Future<List<AgentDirEntry>> listDirRecursive(String path) async => const [];
  @override
  Future<void> ensureDir(String path) async {}
  @override
  Future<void> atomicWrite(String path, String content) async {}
  @override
  Future<void> removeRecursive(String path) async {}
  @override
  ({int exitCode, String stdout, String stderr}) run(
    String executable,
    List<String> arguments, {
    Map<String, String>? environment,
    String? workingDirectory,
  }) => (exitCode: 0, stdout: '', stderr: '');
  @override
  List<Map<String, Object?>> providers(AgentId id) => const [];
  @override
  String? locateAdapter(AgentId id) => null;
  @override
  String renderGlueScript(String hookId, String event, String command) => '';
  @override
  String label(String key) => key;
  @override
  void info(String message, {Object? error, StackTrace? stackTrace}) {}
  @override
  void warning(String message, {Object? error, StackTrace? stackTrace}) {}
}

final class _StubStat implements AgentFileStat {
  @override
  bool get exists => false;
  @override
  bool get isFile => false;
  @override
  bool get isDirectory => false;
  @override
  int? get size => null;
  @override
  DateTime? get mtime => null;
}
