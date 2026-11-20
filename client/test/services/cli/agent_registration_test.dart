import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agents_bundle/register_all.g.dart';
import 'package:teampilot_common/teampilot_common.dart';

void main() {
  test('registerAllAgents registers all 11 built-in identities', () {
    final registry = AgentRegistry();
    registerAllAgents(registry, AgentContext(ports: _allPorts));

    expect(registry.tryGet(const AgentId('claude')), isNotNull);
    // Spec 10.2 registers all 11 built-in identities; the generated bundle
    // emits them sorted by id. Kept in sync with register_all_content_test.
    expect(registry.all.map((d) => d.id.value).toList(), [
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
    ]);
    expect(registry.defaultId, const AgentId('claude'));
    // Every skeleton carries `transport: {'pty'}`; 10.3 refines the real sets.
    expect(registry.launchable.length, 11);
  });

  test('unknown agent ids do not silently fall back', () {
    final registry = AgentRegistry();
    registerAllAgents(registry, AgentContext(ports: _allPorts));

    expect(
      () => requireAgent(registry, const AgentId('ghost')),
      throwsA(isA<UnknownAgentException>()),
    );
  });

  test('registered claude exposes the api NativeCommandCapability', () {
    final registry = AgentRegistry();
    registerAllAgents(registry, AgentContext(ports: _allPorts));

    final nativeCommands = registry.capability<NativeCommandCapability>(
      const AgentId('claude'),
    );
    expect(nativeCommands?.commands.map((c) => c.name).toList(), [
      'goal',
      'compact',
      'plan',
      'help',
    ]);
  });

  test('registered claude exposes the api CliTransportCapability', () {
    final registry = AgentRegistry();
    registerAllAgents(registry, AgentContext(ports: _allPorts));

    final transport = registry.capability<CliTransportCapability>(
      const AgentId('claude'),
    );
    expect(transport?.supports(CliTransport.pty), isTrue);
    expect(transport?.supports(CliTransport.acp), isTrue);
    expect(transport?.acpOnly, isFalse);
  });

  test(
    'registered claude consumes the host port via RosterActivityCapability',
    () async {
      final registry = AgentRegistry();
      registerAllAgents(registry, AgentContext(ports: _allPorts));

      final roster = registry.capability<RosterActivityCapability>(
        const AgentId('claude'),
      );
      expect(roster, isNotNull);
      final working = await roster!.readMemberWorking(
        claudeConfigDir: '/cfg',
        cliTeamName: 'demo',
      );
      expect(working, {'alice': true, 'bob': false});
    },
  );

  test('registry materialization keeps the roster mtime cache alive', () async {
    final fs = _Stub();
    final registry = AgentRegistry();
    registerAllAgents(
      registry,
      AgentContext(
        ports: AgentPorts(
          storage: _Stub(),
          fileSystem: fs,
          processRunner: _Stub(),
          modelCatalog: _Stub(),
          acpRuntime: _Stub(),
          hookRuntime: _Stub(),
          localization: _Stub(),
          logger: _Stub(),
        ),
      ),
    );

    final r1 = registry.capability<RosterActivityCapability>(
      const AgentId('claude'),
    );
    final r2 = registry.capability<RosterActivityCapability>(
      const AgentId('claude'),
    );
    expect(
      identical(r1, r2),
      isTrue,
      reason: 'repeated lookups must return the same materialized capability',
    );

    await r1!.readMemberWorking(claudeConfigDir: '/cfg', cliTeamName: 'demo');
    await r2!.readMemberWorking(claudeConfigDir: '/cfg', cliTeamName: 'demo');
    expect(
      fs.readStringCount,
      1,
      reason:
          'second read must hit the mtime cache through the shared '
          'instance, not re-read config.json',
    );
  });
}

final AgentPorts _allPorts = AgentPorts(
  storage: _Stub(),
  fileSystem: _Stub(),
  processRunner: _Stub(),
  modelCatalog: _Stub(),
  acpRuntime: _Stub(),
  hookRuntime: _Stub(),
  localization: _Stub(),
  logger: _Stub(),
);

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
  int readStringCount = 0;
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
  Future<AgentFileStat> stat(String path) async => _StubStat(
    exists: path.endsWith('config.json'),
    mtime: DateTime.utc(2026),
  );
  @override
  Future<List<int>?> readBytes(String path) async => null;
  @override
  Future<List<int>?> readBytesRange(String path, int offset, int length) async =>
      null;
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
  Future<String?> readString(String path) async {
    readStringCount++;
    return '{"members":[{"name":"alice","isActive":true},{"name":"bob"}]}';
  }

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
  const _StubStat({required this.exists, this.mtime});

  @override
  final bool exists;
  @override
  bool get isFile => exists;
  @override
  bool get isDirectory => false;
  @override
  int? get size => null;
  @override
  final DateTime? mtime;
}
