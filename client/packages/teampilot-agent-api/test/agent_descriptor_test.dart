import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

void main() {
  test('descriptor exposes identity, metadata and portable executable', () {
    const descriptor = _FakeDescriptor();

    expect(descriptor.id, const AgentId('fake'));
    expect(descriptor.metadata.displayName, 'Fake');
    expect(
      descriptor.createExecutableCapability().defaultExecutableName,
      'fake-bin',
    );
  });

  test('descriptor creates a definition from the supplied context', () {
    const descriptor = _FakeDescriptor();
    final definition = descriptor.createDefinition(_context());

    expect(definition.id, descriptor.id);
    expect(definition.metadata, descriptor.metadata);
    expect(definition.capabilities, hasLength(1));
  });
}

AgentContext _context() => AgentContext(ports: _allPorts);

final _allPorts = AgentPorts(
  storage: _Stub(),
  fileSystem: _Stub(),
  processRunner: _Stub(),
  modelCatalog: _Stub(),
  acpRuntime: _Stub(),
  hookRuntime: _Stub(),
  localization: _Stub(),
  logger: _Stub(),
);

const _metadata = AgentMetadata(
  displayName: 'Fake',
  icon: 'fake.svg',
  hookSupport: {},
  providerPersistenceStrategy: 'default',
  usageCategory: 'cli',
  transport: {'pty'},
);

final class _FakeDescriptor implements AgentDescriptor {
  const _FakeDescriptor();

  @override
  AgentId get id => const AgentId('fake');

  @override
  AgentMetadata get metadata => _metadata;

  @override
  CliExecutableCapability createExecutableCapability() =>
      const _FakeExecutableCapability();

  @override
  AgentDefinition createDefinition(AgentContext context) =>
      _FakeDefinition(context);
}

final class _FakeDefinition implements AgentDefinition {
  const _FakeDefinition(this.context);

  final AgentContext context;

  @override
  AgentId get id => const AgentId('fake');

  @override
  AgentMetadata get metadata => _metadata;

  @override
  Iterable<AgentCapability> get capabilities => const [_FakeCapability()];

  @override
  AgentUiFactory get ui => const _FakeUiFactory();
}

final class _FakeCapability implements AgentCapability {
  const _FakeCapability();
}

final class _FakeUiFactory implements AgentUiFactory {
  const _FakeUiFactory();

  @override
  Widget buildProviderFormSection(BuildContext context) =>
      const SizedBox.shrink();

  @override
  Future<bool> showLoginDialog(
    BuildContext context, {
    required String executable,
  }) async =>
      false;
}

final class _FakeExecutableCapability implements CliExecutableCapability {
  const _FakeExecutableCapability();

  @override
  String get defaultExecutableName => 'fake-bin';

  @override
  CliExecutablePathRowSpec get executablePathRowSpec => const CliExecutablePathRowSpec(
    titleKey: null,
    subtitleKey: null,
    fieldKey: 'fake',
    browseKey: 'fakeBrowse',
    resetKey: 'fakeReset',
    debouncerTag: 'fake',
    installKey: 'fakeInstall',
  );

  @override
  Future<CliInstallResult> install(CliInstallContext context) async =>
      const CliInstallResult(success: false, message: 'unused');

  @override
  String get labelKey => 'fake';

  @override
  Future<String?> locateRemote(SshCommandRunner run) async => null;

  @override
  String get preferencesPathKey => 'fake';

  @override
  bool get supportsInstaller => false;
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
  void info(String message, {Object? error, StackTrace? stackTrace}) {}

  @override
  String label(String key) => key;

  @override
  Future<List<AgentDirEntry>> listDir(String path) async => const [];

  @override
  Future<List<AgentDirEntry>> listDirRecursive(String path) async => const [];

  @override
  p.Context get pathContext => p.posix;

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
  ) async =>
      null;

  @override
  Map<String, Object?>? readJson(String path) => null;

  @override
  String renderGlueScript(String hookId, String event, String command) => '';

  @override
  ({int exitCode, String stdout, String stderr}) run(
    String executable,
    List<String> arguments, {
    Map<String, String>? environment,
    String? workingDirectory,
  }) =>
      (exitCode: 0, stdout: '', stderr: '');

  @override
  List<Map<String, Object?>> providers(AgentId id) => const [];

  @override
  String? locateAdapter(AgentId id) => null;

  @override
  Future<void> ensureDir(String path) async {}

  @override
  Future<void> atomicWrite(String path, String content) async {}

  @override
  Future<void> removeRecursive(String path) async {}

  @override
  void warning(String message, {Object? error, StackTrace? stackTrace}) {}

  @override
  void writeJson(String path, Map<String, Object?> value) {}
}

final class _StubStat implements AgentFileStat {
  @override
  bool get exists => false;

  @override
  bool get isDirectory => false;

  @override
  bool get isFile => false;

  @override
  DateTime? get mtime => null;

  @override
  int? get size => null;
}
