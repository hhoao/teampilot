import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_claude/teampilot_agent_claude.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart'
    show AgentProtocol;
import 'package:teampilot_common/teampilot_common.dart';

void main() {
  test('ClaudeAgentDefinition exposes id, metadata and capability', () {
    final definition = ClaudeAgentDefinition(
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

    expect(definition.id, const AgentId('claude'));
    expect(definition.metadata.displayName, 'Claude Code');
    expect(
      definition.metadata.icon,
      'packages/teampilot_agent_claude/assets/claude.svg',
    );
    expect(definition.metadata.transport, containsAll(<String>['pty', 'acp']));
    expect(definition.capabilities, isNotEmpty);
    const descriptor = ClaudeAgentDescriptor();
    expect(descriptor.manifest.supportedProtocols, {
      AgentProtocol.acp,
      AgentProtocol.tui,
      AgentProtocol.headless,
    });
    expect(descriptor.manifest.ptyFallback, isTrue);
    expect(
      definition.capabilities
          .whereType<NativeCommandCapability>()
          .single
          .commands
          .map((c) => c.name)
          .toList(),
      ['goal', 'compact', 'plan', 'help'],
    );
    expect(
      definition.capabilities.whereType<RosterActivityCapability>(),
      hasLength(1),
    );
    expect(
      definition.capabilities.whereType<MemberAgentPresetCapability>(),
      hasLength(1),
    );
    expect(
      definition.capabilities.whereType<AgentAttentionPolicy>().single.id,
      const AgentId('claude'),
    );
    expect(
      definition.capabilities.whereType<TerminalBehaviorCapability>(),
      hasLength(1),
    );
  });
}

/// Satisfies every host port interface for the minimal definition test.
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
